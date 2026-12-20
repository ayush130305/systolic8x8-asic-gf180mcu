#!/usr/bin/env python3
"""Live chip viewer: read-only local web server over the LibreLane run folders (runs inside WSL)."""
import array, glob, json, math, os, re, subprocess, sys, threading, time, zlib
from collections import Counter, defaultdict
from http.server import BaseHTTPRequestHandler, ThreadingHTTPServer
from urllib.parse import parse_qs, urlparse

HOME = os.path.expanduser("~/asic")
HERE = os.path.dirname(os.path.abspath(__file__))
CACHE = HOME + "/viewer_cache"
PORT = 8765
PROJECTS = {"chip3": ("systolic-chip-v3", "Your chip (final)"), "chip2": ("systolic-chip-v2", "Previous version"), "chip": ("systolic-chip", "First run (stopped)"), "example": ("gf180mcu-project-template", "Template example")}
PDK = HOME + "/gf180mcu-project-template/gf180mcu/gf180mcuD/libs.ref"
STEPS = [s.strip().lower().replace(".", "-") for s in open(HOME + "/steps.txt") if s.strip()]
ANSI = re.compile(r"\x1b\[[0-9;?]*[A-Za-z]")
PARSER_VERSION = 2

# ---------- layout parsing (runs in a child process) ----------

def lef_sizes():
    """Width and height in microns of every cell, from the LEF files"""
    out = {}
    files = glob.glob(PDK + "/gf180mcu_fd_io/lef/*.lef") + glob.glob(PDK + "/gf180mcu_fd_sc_mcu7t5v0/lef/*.lef")
    files += glob.glob(PDK + "/gf180mcu_fd_ip_sram/lef/*.lef") + glob.glob(HOME + "/gf180mcu-project-template/ip/*/lef/*.lef")
    for f in files:
        name = None
        for line in open(f, errors="ignore"):
            t = line.split()
            if len(t) == 2 and t[0] == "MACRO": name = t[1]
            elif len(t) >= 4 and t[0] == "SIZE" and name: out[name] = (float(t[1]), float(t[3]))
    return out

G_OTHER, G_PAD, G_MACRO, G_CLOCK, G_DIODE, G_SPI, G_INFIFO, G_REQUANT, G_OUTFIFO, G_CTRL = range(10)
G_PE = 16

def group_of(name, master):
    """Functional block of a cell from its instance name, or None when the name says nothing"""
    if "_io__" in master: return G_PAD
    if "_ws_ip__" in master or "sram" in master: return G_MACRO
    if name.startswith(("clkbuf", "clkload", "delaybuf")): return G_CLOCK
    if "antenna" in master: return G_DIODE
    m = re.search(r"g_row\\?\[(\d+)\\?\]\.g_col\\?\[(\d+)", name)
    if m: return G_PE + int(m[1]) * 8 + int(m[2])
    # Activation wires are numbered row*(N+1)+column, and column c+1 is driven by the MAC cell in column c
    m = re.search(r"u_array\.a_w\\?\[(\d+)", name)
    if m:
        row, col = divmod(int(m[1]), 9)
        return G_PE + row * 8 + col - 1 if col else G_INFIFO
    # The requantizer inputs are the sums leaving the bottom row, FIFO inputs are the requantizer outputs
    m = re.search(r"g_out\\?\[(\d+)\\?\]\.u_rq\.y_in", name)
    if m: return G_PE + 56 + int(m[1])
    if ".u_ofifo.din" in name: return G_REQUANT
    if ".a_flat" in name: return G_INFIFO
    if ".u_spi" in name: return G_SPI
    if ".g_in" in name: return G_INFIFO
    if ".u_rq" in name: return G_REQUANT
    if ".g_out" in name: return G_OUTFIFO
    if ".u_systolic." in name: return G_CTRL
    return None

def parse_def(path, out):
    """DEF to a compact binary: JSON header, then cell and wire arrays"""
    s = open(path, errors="ignore").read()
    dbu = int(re.search(r"UNITS DISTANCE MICRONS (\d+)", s)[1])
    die = [int(v) / dbu for v in re.search(r"DIEAREA \( (\d+) (\d+) \) \( (\d+) (\d+) \)", s).groups()]
    sizes = lef_sizes()
    def section(tag):
        a = re.search(rf"^{tag} \d+ ;", s, re.M)
        return s[a.end():s.index(f"END {tag}", a.end())] if a else ""
    names, masters, places, hidden, unplaced = [], [], [], 0, 0
    for m in re.finditer(r"- (\S+) (\S+)([^;]*);", section("COMPONENTS")):
        ms = m[2]
        if re.search(r"fill|endcap|tap", ms) and "_io__" not in ms:
            hidden += 1
            continue
        p = re.search(r"(?:PLACED|FIXED|COVER) \( (-?\d+) (-?\d+) \) (\w+)", m[3])
        if not p:
            unplaced += 1
            continue
        names.append(m[1]); masters.append(ms); places.append((int(p[1]) / dbu, int(p[2]) / dbu, p[3]))
    idx = {n: i for i, n in enumerate(names)}
    label = [group_of(n, ms) for n, ms in zip(names, masters)]
    # Logic gates lose their block name in synthesis: give them the block most of their neighbours belong to
    nets = []
    for m in re.finditer(r"^\s*- (\S+)((?:\s+\( \S+ \S+ \))+)", section("NETS"), re.M):
        conn = re.findall(r"\( (\S+) (\S+) \)", m[2])
        pins = [idx[a] for a, _ in conn if a in idx]
        # Synthesis renames the cells, but net names keep the block: name the cell that drives each net
        g = group_of(m[1], "")
        if g is not None:
            for a, pin in conn:
                if a in idx and label[idx[a]] is None and pin in ("Q", "QN", "Z", "ZN", "CO", "S"): label[idx[a]] = g
        if 2 <= len(pins) <= 14: nets.append(pins)
    for _ in range(12):
        votes = defaultdict(Counter)
        for pins in nets:
            ls = [label[i] for i in pins if label[i] is not None and label[i] >= G_SPI and label[i] != G_CTRL]
            if ls:
                for i in pins:
                    if label[i] is None: votes[i].update(ls)
        if not votes: break
        for i, c in votes.items(): label[i] = c.most_common(1)[0][0]
    mlist = sorted(set(masters)); mi = {m: i for i, m in enumerate(mlist)}
    cells, meta, ids = array.array("f"), array.array("H"), array.array("I")
    for n, ms, (x, y, o), g in zip(names, masters, places, label):
        w, h = sizes.get(ms, (2, 3.92))
        if o in ("E", "W", "FE", "FW"): w, h = h, w
        cells.extend((x, y, w, h)); meta.extend((G_OTHER if g is None else g, mi[ms])); ids.append(zlib.crc32(n.encode()))
    wires, wl = array.array("f"), array.array("B")
    seg = re.compile(r"(?:ROUTED|NEW) Metal(\d)( \d+)?(?: TAPER)?(?: \+ SHAPE (\w+))? \( (-?\d+) (-?\d+)(?: \d+)? \) \( (\*|-?\d+) (\*|-?\d+)")
    for tag, power in (("SPECIALNETS", 1), ("NETS", 0)):
        for m in seg.finditer(section(tag)):
            if power and m[3] not in ("STRIPE", "RING"): continue
            x, y = int(m[4]), int(m[5])
            x2 = x if m[6] == "*" else int(m[6]); y2 = y if m[7] == "*" else int(m[7])
            wires.extend((x / dbu, y / dbu, x2 / dbu, y2 / dbu)); wl.append(int(m[1]) + 10 * power)
    head = json.dumps({"die": die, "masters": mlist, "cells": len(names), "wires": len(wl), "hidden": hidden, "unplaced": unplaced}).encode()
    head += b" " * (-len(head) % 4)
    with open(out + ".tmp", "wb") as f:
        f.write(len(head).to_bytes(4, "big") + head)
        for a in (cells, meta, ids, wires, wl): f.write(a.tobytes())
    os.replace(out + ".tmp", out)

# ---------- run status ----------

def runs(key):
    return sorted(glob.glob(f"{HOME}/{PROJECTS[key][0]}/librelane/runs/RUN_*/"))

def flow_alive(run):
    root = run.split("/librelane/runs/")[0]
    for p in subprocess.run(["pgrep", "-f", "librelane.*--manual-pdk"], capture_output=True, text=True).stdout.split():
        try:
            if os.readlink(f"/proc/{p}/cwd").endswith(root): return True
        except OSError: pass
    return False

def tail(path, size=9000, lines=70):
    try:
        with open(path, "rb") as f:
            f.seek(max(0, os.path.getsize(path) - size)); t = f.read().decode("utf-8", "ignore")
    except OSError: return []
    return [ANSI.sub("", l).rstrip()[:220] for l in t.splitlines() if l.strip()][-lines:]

def clean(v):
    return None if isinstance(v, float) and not math.isfinite(v) else v

KEEP = ["design__instance__count__stdcell", "design__instance__area__stdcell", "design__instance__utilization", "timing__setup__ws", "timing__hold__ws",
        "timing__setup_vio__count", "timing__hold_vio__count", "power__total", "route__wirelength", "route__drc_errors", "antenna__violating__nets",
        "design__max_slew_violation__count", "design__max_cap_violation__count", "magic__drc_error__count", "klayout__drc_error__count", "design__lvs_error__count",
        "design__xor_difference__count", "ir__drop__worst"]
done_cache = {}

def step_info(d):
    """One step folder: name, state and run time (finished steps are cached)"""
    if d in done_cache: return done_cache[d]
    base = os.path.basename(d[:-1]); num, slug = base.split("-", 1)
    i = {"id": base, "num": int(num), "slug": slug, "done": os.path.exists(d + "state_out.json") and not os.path.exists(d + "NOT_A_RESULT.txt"), "layout": bool(glob.glob(d + "*.def")), "secs": None}
    try: i["start"] = os.path.getmtime(d + "config.json")
    except OSError: i["start"] = time.time()
    if i["done"]:
        try:
            h, m, s = open(d + "runtime.txt").read().strip().split(":")
            i["secs"] = int(h) * 3600 + int(m) * 60 + float(s)
            met = json.load(open(d + "state_out.json"))["metrics"]
        except (OSError, ValueError, KeyError): return i
        i["metrics"] = {k: clean(met[k]) for k in KEEP if k in met}
        done_cache[d] = i
    return i

cpu_prev = [0, 0]
def machine():
    v = [int(x) for x in open("/proc/stat").readline().split()[1:]]
    idle, total = v[3] + v[4], sum(v[:8]); di, dt = idle - cpu_prev[0], total - cpu_prev[1]; cpu_prev[:] = [idle, total]
    m = {l.split(":")[0]: int(l.split()[1]) for l in open("/proc/meminfo")}
    return {"cpu": round(100 * (1 - di / dt)) if dt else 0, "mem_used": (m["MemTotal"] - m["MemAvailable"]) / 1048576, "mem_total": m["MemTotal"] / 1048576}

machine_now = {}
def sample():
    while True:
        machine_now.update(machine()); time.sleep(2)

def busy_tools(root):
    """Lines naming the checking tools at work under a project, for tools that print nothing until they finish"""
    out = []
    for p in subprocess.run(["pgrep", "klayout|magic"], capture_output=True, text=True).stdout.split():
        try:
            if not os.readlink(f"/proc/{p}/cwd").endswith(root): continue
            name = "Magic" if "magic" in open(f"/proc/{p}/comm").read() else "KLayout"
            v = open(f"/proc/{p}/stat").read().rsplit(")", 1)[1].split()
            age = float(open("/proc/uptime").read().split()[0]) - int(v[19]) / 100
            out.append((age, f"{name:8} pid {p:>6}  started {int(age // 60):3}m {int(age % 60):02}s ago  used {(int(v[11]) + int(v[12])) / 6000:6.1f} min of CPU"))
        except (OSError, IndexError, ValueError): pass
    return [l for _, l in sorted(out)]

def status(want):
    avail = {k: bool(runs(k)) for k in PROJECTS}
    live = [k for k in PROJECTS if avail[k] and flow_alive(runs(k)[-1])]
    key = want if want in PROJECTS and avail[want] else (live[0] if live else next((k for k in PROJECTS if avail[k]), None))
    base = {"projects": {k: {"label": PROJECTS[k][1], "available": avail[k], "live": k in live} for k in PROJECTS}, "machine": machine_now, "now": time.time()}
    if not key: return base
    run = runs(key)[-1]; alive = key in live
    dirs = sorted(glob.glob(run + "[0-9]*-*/"), key=lambda p: int(os.path.basename(p[:-1]).split("-")[0]))
    steps = [step_info(d) for d in dirs]
    # Later checks started by hand in a separate run folder continue this run's step list
    extra = sorted(glob.glob(run[:-1].rsplit("/", 1)[0] + "/checks/[0-9]*-*/"), key=lambda p: int(os.path.basename(p[:-1]).split("-")[0]))
    if steps and extra and os.path.getmtime(extra[0] + "config.json") > steps[0]["start"]:
        base_num = steps[-1]["num"]
        steps += [step_info(d) | {"num": base_num + i + 1, "layout": False} for i, d in enumerate(extra)]
        dirs += extra
    cur = steps[-1] if steps else None
    pos = max([i + 1 for i, s in enumerate(STEPS) if cur and s == cur["slug"]] or [len(steps)])
    finished = bool(cur and not alive and cur["slug"] == "misc-reportmanufacturability")
    n = len(STEPS) if finished else max(0, min(pos - (0 if cur and cur["done"] else 1), len(STEPS) - 1))
    metrics = {}
    for s in steps: metrics.update(s.get("metrics") or {})
    logs = sorted(glob.glob(dirs[-1] + "**/*.log", recursive=True), key=os.path.getmtime) if dirs else []
    step_log = tail(logs[-1]) if logs else []
    if alive and not step_log:
        step_log = ["This tool prints nothing until it finishes. Programs working right now:", ""] + busy_tools(run.split("/librelane/runs/")[0])
    png = glob.glob(run + "*-klayout-render*/*.png")
    gl = [l for l in tail(f"{HOME}/{key}_gl.log", 6000, 40) if re.match(r"PASS|FAIL|RESULT|ALL|  MISM", l)] if key != "example" else []
    return base | {"project": key, "run": os.path.basename(run[:-1]), "alive": alive, "finished": finished, "done": n, "total": len(STEPS),
        "steps": [{k: v for k, v in s.items() if k != "metrics"} for s in steps], "metrics": metrics, "step_log": step_log,
        "flow_log": tail(run + "flow.log", 9000, 40), "image": bool(png), "gl": gl}

parse_lock = threading.Lock()
def layout(key, run, step):
    """Path of the parsed layout, parsing it first if needed"""
    if key not in PROJECTS or not re.fullmatch(r"RUN_[\w-]+", run) or not re.fullmatch(r"\d+-[\w-]+", step): return None
    d = f"{HOME}/{PROJECTS[key][0]}/librelane/runs/{run}/{step}/"
    defs = glob.glob(d + "*.def")
    if not defs or not os.path.exists(d + "state_out.json"): return None
    out = f"{CACHE}/{key}_{run}_{step}_v{PARSER_VERSION}.bin"
    with parse_lock:
        if not os.path.exists(out):
            subprocess.run(["nice", "-n", "10", sys.executable, os.path.abspath(__file__), "--parse", defs[0], out], check=True)
    return out

class Handler(BaseHTTPRequestHandler):
    def send(self, code, body, kind):
        self.send_response(code); self.send_header("Content-Type", kind); self.send_header("Content-Length", str(len(body)))
        self.send_header("Cache-Control", "no-store"); self.end_headers(); self.wfile.write(body)

    def do_GET(self):
        u = urlparse(self.path); q = {k: v[0] for k, v in parse_qs(u.query).items()}
        try:
            if u.path == "/": return self.send(200, open(HERE + "/index.html", "rb").read(), "text/html; charset=utf-8")
            if u.path == "/api/status": return self.send(200, json.dumps(status(q.get("project"))).encode(), "application/json")
            if u.path == "/api/layout":
                p = layout(q.get("project"), q.get("run", ""), q.get("step", ""))
                if p: return self.send(200, open(p, "rb").read(), "application/octet-stream")
            if u.path == "/api/image" and q.get("project") in PROJECTS:
                png = [p for r in runs(q["project"])[-1:] for p in glob.glob(r + "*-klayout-render*/*.png")]
                if png: return self.send(200, open(png[0], "rb").read(), "image/png")
            self.send(404, b"not found", "text/plain")
        except (BrokenPipeError, ConnectionResetError): pass
        except Exception as e:
            print("error", self.path, repr(e), flush=True); self.send(500, repr(e).encode(), "text/plain")

    def log_message(self, *a): pass

if __name__ == "__main__":
    if sys.argv[1:2] == ["--parse"]:
        parse_def(sys.argv[2], sys.argv[3]); sys.exit()
    os.makedirs(CACHE, exist_ok=True); threading.Thread(target=sample, daemon=True).start()
    print(f"Chip viewer on http://localhost:{PORT}", flush=True)
    ThreadingHTTPServer(("127.0.0.1", PORT), Handler).serve_forever()
