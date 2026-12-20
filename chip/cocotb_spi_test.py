@cocotb.test()
async def test_matmul(dut):
    """Load one weight and one input matrix over SPI and compare with a Python golden model"""
    n, m, shift = 8, 8, 7
    rng = random.Random(1)
    half = 200  # ns, SPI half period: clk/20 at 50 MHz

    def s8(v):
        return v - 256 if v > 127 else v

    async def byte(tx=None):
        """Shift one byte, single lane: host sends on IO0 or reads IO1"""
        rx = 0
        dut.host_oe.value = 0 if tx is None else 1
        for i in range(7, -1, -1):
            if tx is not None:
                dut.host_io.value = (tx >> i) & 1
            await Timer(half, "ns")
            dut.sclk.value = 1
            if tx is None:
                rx = (rx << 1) | int(dut.miso.value)
            await Timer(half, "ns")
            dut.sclk.value = 0
        return rx

    async def xfer(cmd, payload=(), read=0):
        """One SPI transaction: command byte, then payload or read-back"""
        dut.cs_n.value = 0
        await Timer(half, "ns")
        await byte(cmd)
        for b in payload:
            await byte(b & 0xFF)
        out = [s8(await byte()) for _ in range(read)]
        await Timer(half, "ns")
        dut.cs_n.value = 1
        dut.host_oe.value = 0
        await Timer(2 * half, "ns")
        return out

    # Idle lines, power and clock up, then reset
    dut.sclk.value = 0
    dut.cs_n.value = 1
    dut.host_io.value = 0
    dut.host_oe.value = 0
    await start_clock(dut.clk)
    await reset(dut.rst_n)
    await Timer(200, "ns")

    w = [[rng.randint(-128, 127) for _ in range(n)] for _ in range(n)]
    x = [[rng.randint(-128, 127) for _ in range(n)] for _ in range(m)]
    golden = [max(-128, min(127, sum(x[i][r] * w[r][c] for r in range(n)) >> shift))
              for i in range(m) for c in range(n)]

    await xfer(0x05, [shift])
    await xfer(0x01, [v for row in w for v in row])
    await xfer(0x02, [v for row in x for v in row])
    await xfer(0x03)
    await Timer(2000, "ns")
    assert dut.done.value == 1, "done never rose"
    got = await xfer(0x04, read=m * n)
    assert got == golden, f"got {got}\nexpected {golden}"


