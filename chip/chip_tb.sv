`timescale 1ns/1ps
// cocotb top: host-side SPI drivers around the full chip
module chip_tb;

    // Host-driven signals
    reg       clk, rst_n, sclk, cs_n;

    // Host data values and output enables for IO1/IO0
    reg [1:0] host_io, host_oe;

    // Shared SPI data lines
    wire [1:0] io;

    // Chip status outputs
    wire done, busy;

    // Data line the host reads in single-lane mode
    wire miso = io[1];

    // Host side drivers of the shared lines
    assign io[0] = host_oe[0] ? host_io[0] : 1'bz;
    assign io[1] = host_oe[1] ? host_io[1] : 1'bz;

    // This contains the instantiation for the full chip
    chip_dut u_dut (.clk(clk), .rst_n(rst_n), .sclk(sclk), .cs_n(cs_n), .io(io), .done(done), .busy(busy));

endmodule
