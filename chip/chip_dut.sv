`timescale 1ns/1ps
// Testbench adapter: puts the full chip with its pads behind simple named signals (RTL or gate level)
`include "slot_defines.svh"
module chip_dut (
    input  wire       clk,      // system clock
    input  wire       rst_n,    // active-low reset
    input  wire       sclk,     // SPI clock
    input  wire       cs_n,     // SPI chip select
    inout  wire [1:0] io,       // SPI data lines
    output wire       done,     // results ready
    output wire       busy      // run in progress
);

    // Input pad bus, unused pads left open
    wire [`NUM_INPUT_PADS-1:0]  in_pad;

    // Bidirectional pad bus, unused pads left open
    wire [`NUM_BIDIR_PADS-1:0]  bi_pad;

    // Analog pad bus, left open
    wire [`NUM_ANALOG_PADS-1:0] an_pad;

    // SPI control pins
    assign in_pad[0] = sclk;
    assign in_pad[1] = cs_n;

    // Status pins
    assign done = bi_pad[2];
    assign busy = bi_pad[3];

    // SPI data pins joined in both directions
    tran t0 (io[0], bi_pad[0]);
    tran t1 (io[1], bi_pad[1]);

    `ifdef USE_POWER_PINS
    // Supplies for the powered netlist
    supply1 vdd;
    supply0 vss;
    `endif

    // This contains the instantiation for the full chip
    chip_top u_chip (
        `ifdef USE_POWER_PINS
        .VDD        (vdd),
        .VSS        (vss),
        `endif
        .clk_PAD    (clk),
        .rst_n_PAD  (rst_n),
        .input_PAD  (in_pad),
        .bidir_PAD  (bi_pad),
        .analog_PAD (an_pad)
    );

endmodule
