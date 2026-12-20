# 8x8 int8 systolic array on GF180MCU

A matrix-multiply accelerator for small neural networks, taken from Verilog to a checked GDSII layout on the
**GlobalFoundries 180 nm open PDK** (GF180MCU). It has 64 multiply-accumulate (MAC) cells, takes int8 data, and is
controlled over dual SPI. It is built for a wafer.space half slot.

**Status: the layout is finished and passes wafer.space's precheck. It has not been submitted or made yet.
I'm looking for a way to get it fabricated. If you can help, please open an issue.**

<p align="center">
  <img src="renders/blocks.png" alt="Placed chip coloured by block: MAC array in blue, input FIFOs in green, output stage in orange, pads around the edge" width="760">
</p>

| | |
|---|---|
| Process | GF180MCU (`gf180mcuD`), 5 metal layers, 5 V |
| Die | 3.93 x 2.53 mm, 72 pads, wafer.space half slot (`1x0p5`) |
| Array | 8 x 8 weight-stationary, int8 in, 19-bit sums, int8 out |
| Clock | 25 MHz, met in all 9 timing corners (worst setup slack +1.83 ns, hold +0.28 ns) |
| Peak rate | 1.6 billion MACs per second (64 x 25 MHz), limited in practice by SPI loading |
| Power | About 77 mW (tool estimate, not measured) |
| Size | 86,773 standard cells including tap cells, 3,475 sequential cells |

## What it computes

`Y = clamp((X * W) >> shift)`, with optional ReLU. `W` is 8 x 8, `X` is up to 8 rows of 8, and everything in and out
is signed 8-bit. There is no bias term.

```
SPI --> control --> LOAD_W --> weights held in the 64 MAC cells
                --> LOAD_X --> input FIFOs --> 8x8 MAC array --> shift, clamp, ReLU --> output FIFOs --> SPI
```

| Command | Byte | Payload |
|---|---|---|
| LOAD_W | `0x01` | 64 weights, row by row |
| LOAD_X | `0x02` | Up to 8 input rows of 8 bytes, in one transaction |
| RUN | `0x03` | None. `busy` goes high, then `done` |
| READ | `0x04` | The chip returns the results, row by row |
| CFG | `0x05` | One byte: `[4:0]` shift, `[5]` ReLU, `[6]` dual-lane data |

A full 8-row run takes about 24 clocks, roughly 1 us at 25 MHz.

## Checks

| Check | Result |
|---|---|
| KLayout design rules | 0 violations |
| LVS (Netgen) | Match, with foundry cells and pads as black boxes |
| Antenna, density, router design rules, XOR | 0 |
| Testbench on RTL and on the final gates, through the pads | 400 of 400 each (gates without wire delays) |
| wafer.space precheck | Passed |
| Magic design rules | One rule flagged (`MSLOTMT.1`, wide metal), only on the 72 foundry bond pads. The precheck treats it as a warning |

Not done yet: no FPGA or silicon test. [REPORT.md](REPORT.md) has the full numbers, open items, pinout and rebuild steps.

<p align="center">
  <img src="renders/gates_dark.png" alt="Close-up of the layout, 40 x 22 um: transistor gates in red, wires in blue, purple, green and orange" width="760">
</p>

## Files

| Folder | What's in it |
|---|---|
| `rtl/` | The design in Verilog. `systolic_top.v` is the top |
| `tb/` | Self-checking testbench |
| `chip/` | Pad-level wrapper and tests, and `flow/template.patch` with the changes to wafer.space's template |
| `final/` | The layout, `chip_top.gds.gz`. Unpack with `gunzip -k final/chip_top.gds.gz` |
| `renders/` | Layout pictures |
| `viewer/` | Web page that shows a LibreLane run live. Written for my own folder layout, so paths need changing |

SHA-256 of the unpacked GDS: `37701dbae0cf4cb327ff455169032131d5e3f82c33cbc801767af2cf583463fc`

## Built with

[LibreLane](https://github.com/librelane/librelane), OpenROAD, Yosys, KLayout, Magic and Netgen, on
[wafer.space's GF180MCU project template](https://github.com/wafer-space/gf180mcu-project-template).
The build flow, layout debugging and documentation were done with help from Claude Code.
