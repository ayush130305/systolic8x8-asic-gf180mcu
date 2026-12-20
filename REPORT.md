# Systolic accelerator tapeout report

8x8 int8 systolic array, GF180MCU (`gf180mcuD`, `gf180mcu_fd_sc_mcu7t5v0`, 5 V), wafer.space half slot (`1x0p5`).
Built 2026-12-19. Nothing has been submitted.

**Final clock: 25 MHz (40 ns).** Timing, KLayout design rules, LVS, antenna, density and the gate-level tests pass.
wafer.space's precheck passes. Its Magic step was run separately and flags only the foundry bond pads, as a warning (see Open items).

## Final files

| What | Where |
|---|---|
| GDS | `final/chip_top.gds`, stored here as `chip_top.gds.gz` (SHA-256 `37701dbae0cf4cb327ff455169032131d5e3f82c33cbc801767af2cf583463fc`) |
| Full die picture | `renders/full_die.png` |
| Array pictures | `renders/array_zoom.png` (400 x 300 um), `renders/array_closeup.png` (60 x 45 um) |
| Flow changes | `chip/flow/template.patch` |

## Numbers

| | |
|---|---|
| Die | 3932 x 2531 um (9.95 mm2) |
| Core | 3047.5 x 1642.5 um (5.01 mm2) |
| Standard cells | 86,773, tap cells included (1.89 mm2) |
| Flip-flops and other sequential cells | 3,475 |
| Utilisation | 40.1% |
| Power | 76.8 mW (tool estimate, typical corner, 25 MHz, not from simulated activity) |
| Routed wire length | 3.01 m |
| Max fanout violations | 1 (drives 11 inputs against a limit of 10) |
| Max slew violations | 9 (worst 3.63 ns against a 3 ns limit) |
| Max capacitance violations | 99, of which 98 are pad pins and 1 is the clock input (0.27 pF against 0.2 pF) |

### Timing by corner (post-route, extracted wires)

| Corner | Worst setup slack (ns) | Worst hold slack (ns) |
|---|---|---|
| nom, typical, 25C, 5.0 V | 19.66 | 0.61 |
| nom, slow, 125C, 4.5 V | 2.93 | 1.34 |
| nom, fast, -40C, 5.5 V | 27.07 | 0.28 |
| min, typical, 25C, 5.0 V | 20.20 | 0.60 |
| min, slow, 125C, 4.5 V | 3.87 | 1.32 |
| min, fast, -40C, 5.5 V | 27.20 | **0.28** |
| max, typical, 25C, 5.0 V | 19.03 | 0.63 |
| **max, slow, 125C, 4.5 V** | **1.83** | 1.37 |
| max, fast, -40C, 5.5 V | 26.64 | 0.28 |

No setup or hold violations in any corner.

### Checks

| Check | Result |
|---|---|
| KLayout design rules | 0 violations |
| LVS (Netgen) | Circuits match uniquely. Foundry cells and pads are compared as black boxes |
| Antenna (router and KLayout) | 0 |
| Metal density | 0 |
| Router design rules, GDS XOR | 0, 0 |
| Magic design rules | 28,629 errors, one rule, all on the 72 foundry bond pads. None in the core |
| Testbench, RTL through the pads | 400 of 400 |
| Testbench, final gates through the pads | 400 of 400 (logic only, no wire delays) |
| wafer.space precheck (commit `f4fd988`, its own PDK version `1851992`, `--slot 1x0p5 --cob`) | Passed, in two runs: everything except Magic, then Magic alone |

## Open items

1. **Magic bond pad warning.** Magic took 1 h 19 min and reported 28,629 errors, all from one rule: Metal5 wider than 30 um without slots (`MSLOTMT.1`). They merge into 72 areas, one on each bond pad, and none are in the core. The pads are the foundry's own cell (`Bondpad_5LM`). The precheck reports this as a warning and still passes. Ask wafer.space to confirm it is expected. Magic's log also has 171 "Error while reading cell" lines: each is a duplicate via inside a foundry pad cell, which Magic skips.
2. **Slow edges.** 9 pins exceed the 3 ns limit, only in the slow corners. Timing already includes them.
3. **Clock input load.** The clock pad's output is over its 0.2 pF limit (0.27 pF). Timing already includes it.
4. **40 MHz was not tried.** The slowest path (weights and control through a MAC cell's multiply and add) uses about 38 of the 40 ns in the slow corner. 40 MHz would need a pipeline register in `pe.v`.

## Pinout

Pads are numbered counter-clockwise from the bottom-left `clk` pad. All 72 match wafer.space's own half-slot board design
(`run-2/1x0p5-cob/mezzanine-1x0p5.kicad_pcb` in [chip-on-board-wire-bonded-pcbs](https://github.com/wafer-space/chip-on-board-wire-bonded-pcbs), commit `8572b30`).
The last column is the pin on that board's 70-pin connector. Their pinouts are per run, so check it again for the run you join.

**Power:** the board has separate VDD_CORE, VDD_IO and PWR_AUX supplies, but on this chip every VDD pad is the same net. Feed them all from one supply.
Unused bidirectional pads never drive and are pulled down.

| Pad | Side | Signal | Board connector pin or supply |
|---|---|---|---|
| 1 | Bottom, left to right | clk | 8 |
| 2 | Bottom, left to right | rst_n (active low) | 7 |
| 3 | Bottom, left to right | bidir[0] = **spi_io0** | 6 |
| 4 | Bottom, left to right | bidir[1] = **spi_io1** | 5 |
| 5 | Bottom, left to right | VSS | GND |
| 6 | Bottom, left to right | VDD | VDD_CORE_1 |
| 7 | Bottom, left to right | bidir[2] = **done** | 4 |
| 8 | Bottom, left to right | bidir[3] = **busy** | 3 |
| 9 | Bottom, left to right | bidir[4], unused | 2 |
| 10 | Bottom, left to right | bidir[5], unused | 1 |
| 11 | Bottom, left to right | bidir[6], unused | 70 |
| 12 | Bottom, left to right | bidir[7], unused | 69 |
| 13 | Bottom, left to right | bidir[8], unused | 68 |
| 14 | Bottom, left to right | bidir[9], unused | 67 |
| 15 | Bottom, left to right | bidir[10], unused | 66 |
| 16 | Bottom, left to right | bidir[11], unused | 65 |
| 17 | Bottom, left to right | bidir[12], unused | 64 |
| 18 | Bottom, left to right | bidir[13], unused | 63 |
| 19 | Bottom, left to right | VSS | GND |
| 20 | Bottom, left to right | VDD | VDD_IO_0 |
| 21 | Bottom, left to right | bidir[14], unused | 60 |
| 22 | Bottom, left to right | bidir[15], unused | 59 |
| 23 | Bottom, left to right | bidir[16], unused | 58 |
| 24 | Bottom, left to right | bidir[17], unused | 57 |
| 25 | Right, bottom to top | VSS | GND |
| 26 | Right, bottom to top | VDD | PWR_AUX_0 |
| 27 | Right, bottom to top | bidir[18], unused | 56 |
| 28 | Right, bottom to top | bidir[19], unused | 55 |
| 29 | Right, bottom to top | bidir[20], unused | 52 |
| 30 | Right, bottom to top | bidir[21], unused | 51 |
| 31 | Right, bottom to top | bidir[22], unused | 50 |
| 32 | Right, bottom to top | bidir[23], unused | 49 |
| 33 | Right, bottom to top | bidir[24], unused | 48 |
| 34 | Right, bottom to top | bidir[25], unused | 47 |
| 35 | Right, bottom to top | VSS | GND |
| 36 | Right, bottom to top | VDD | VDD_IO_1 |
| 37 | Top, right to left | bidir[26], unused | 43 |
| 38 | Top, right to left | bidir[27], unused | 42 |
| 39 | Top, right to left | bidir[28], unused | 41 |
| 40 | Top, right to left | bidir[29], unused | 40 |
| 41 | Top, right to left | VDD | VDD_CORE_0 |
| 42 | Top, right to left | VSS | GND |
| 43 | Top, right to left | bidir[30], unused | 39 |
| 44 | Top, right to left | bidir[31], unused | 38 |
| 45 | Top, right to left | bidir[32], unused | 37 |
| 46 | Top, right to left | bidir[33], unused | 36 |
| 47 | Top, right to left | bidir[34], unused | 35 |
| 48 | Top, right to left | bidir[35], unused | 34 |
| 49 | Top, right to left | bidir[36], unused | 33 |
| 50 | Top, right to left | bidir[37], unused | 32 |
| 51 | Top, right to left | bidir[38], unused | 31 |
| 52 | Top, right to left | bidir[39], unused | 30 |
| 53 | Top, right to left | bidir[40], unused | 29 |
| 54 | Top, right to left | bidir[41], unused | 28 |
| 55 | Top, right to left | VDD | VDD_IO_2 |
| 56 | Top, right to left | VSS | GND |
| 57 | Top, right to left | bidir[42], unused | 27 |
| 58 | Top, right to left | bidir[43], unused | 26 |
| 59 | Top, right to left | bidir[44], unused | 23 |
| 60 | Top, right to left | bidir[45], unused | 22 |
| 61 | Left, top to bottom | VDD | PWR_AUX_1 |
| 62 | Left, top to bottom | VSS | GND |
| 63 | Left, top to bottom | analog[0], unused | 21 |
| 64 | Left, top to bottom | analog[1], unused | 20 |
| 65 | Left, top to bottom | analog[2], unused | 17 |
| 66 | Left, top to bottom | analog[3], unused | 16 |
| 67 | Left, top to bottom | input[0] = **spi_sclk** | 15 |
| 68 | Left, top to bottom | input[1] = **spi_cs_n** (pull-up) | 14 |
| 69 | Left, top to bottom | input[2], unused | 13 |
| 70 | Left, top to bottom | input[3], unused | 12 |
| 71 | Left, top to bottom | VDD | VDD_IO_3 |
| 72 | Left, top to bottom | VSS | GND |

## What changed and why

RTL:

| Change | Why |
|---|---|
| `spi_dual_slave.v`: a byte is popped when it has been sent, not when it starts | A READ split over two transactions lost a byte |
| `sync_fifo.v`, `systolic_top.v`: input FIFOs clear on LOAD_X, output FIFO clears on RUN | An aborted load or partial read corrupted later runs |
| `reset_sync.v`: reset is released in step with the clock | Reset could be released at an unsafe moment |
| `AW` is `2*DW + $clog2(N)` (19 bits for N=8) | Narrowest accumulator that cannot overflow, saves area |

Flow (all in `template.patch`):

| Change | Why |
|---|---|
| Half slot by default, SRAM macros and their power grid removed | The design uses no SRAM |
| Delay cells excluded (`EXTRA_EXCLUDED_CELLS`) | They were used as plain buffers at about 2.4 ns each on the slowest paths |
| `PNR_CORNERS` with typical, slow and fast | Layout was optimised for the typical corner only and missed the slow corner by 2.11 ns |
| Interim timing reports (`STAMidPNR`) removed | They crash with several corners. Final timing still runs at all nine |
| `RUN_POST_GRT_DESIGN_REPAIR`, `RUN_POST_GRT_RESIZER_TIMING`, setup margin targets of 1.5 ns after placement and 3 ns after global routing | Fewer slow edges without losing timing. With 1.5 ns at both points the routed chip missed by 0.26 ns |
| `GRT_DESIGN_REPAIR_MAX_SLEW_PCT` and `_CAP_PCT` at 30 | Repairs with extra margin: slow edges went from 256 to 9 |
| KLayout `workers: 4` | Keeps memory use within 16 GB |

## Rebuild from a fresh clone

On Linux or WSL with Nix, `SRC` set to this project folder. The patch, sources and RTL simulation were verified on a fresh copy; the full flow was not repeated from one.
This build was made in two parts: the first run up to antenna repair, then timing repair onwards with the 3 ns target. A single run from scratch may differ slightly, so check its timing.

```bash
git clone https://github.com/wafer-space/gf180mcu-project-template systolic-chip
cd systolic-chip
git checkout 64d27127cdd64d12468e866a831aa6714f2be50a
git apply --whitespace=nowarn "$SRC/chip/flow/template.patch"
cp "$SRC"/rtl/*.v src/
mkdir -p tb && cp "$SRC/tb/tb_systolic_top.v" "$SRC/chip/chip_dut.sv" "$SRC/chip/chip_tb.sv" tb/
export PDK_ROOT=$PWD/gf180mcu
nix develop --command make clone-pdk
nix develop --command make sim-spi               # RTL tests through the pads
nix develop --command make librelane-klayoutdrc  # full flow without Magic design rules, about 1 hour
nix develop --command make sim-spi-gl            # the same tests on the final gates
```

Precheck:

```bash
git clone https://github.com/wafer-space/gf180mcu-precheck
cd gf180mcu-precheck
git checkout f4fd988132611075e1ddb874bc0feefbf37a0baf
nix develop --command make clone-pdk
export PDK_ROOT=$PWD/gf180mcu PDK=gf180mcuD
nix develop --command python3 precheck.py --input "$SRC/final/chip_top.gds" --top chip_top --slot 1x0p5 --cob --threads 1 --workers 4 --skip Magic.DRC Checker.MagicDRC
```

Leave out `--skip ...` to include Magic, which adds about 1.5 hours and prints nothing while it works.
