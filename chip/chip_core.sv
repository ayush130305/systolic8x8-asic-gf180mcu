// Chip core for the wafer.space padring: connects the 8x8 systolic accelerator to the pads
// Pad map: input[0]=spi_sclk, input[1]=spi_cs_n, bidir[0]=spi_io0, bidir[1]=spi_io1, bidir[2]=done, bidir[3]=busy

`default_nettype none

module chip_core #(
    parameter NUM_INPUT_PADS,    // number of input-only pads
    parameter NUM_BIDIR_PADS,    // number of bidirectional pads
    parameter NUM_ANALOG_PADS    // number of analog pads
) (
    `ifdef USE_POWER_PINS
    inout  wire VDD,                              // core supply
    inout  wire VSS,                              // core ground
    `endif
    input  wire clk,                              // system clock from the clk pad
    input  wire rst_n,                            // active-low asynchronous reset from the pad
    input  wire [NUM_INPUT_PADS-1:0] input_in,    // input pad values
    output wire [NUM_INPUT_PADS-1:0] input_pu,    // input pad pull-up enables
    output wire [NUM_INPUT_PADS-1:0] input_pd,    // input pad pull-down enables
    input  wire [NUM_BIDIR_PADS-1:0] bidir_in,    // bidirectional pad input values
    output wire [NUM_BIDIR_PADS-1:0] bidir_out,   // bidirectional pad output values
    output wire [NUM_BIDIR_PADS-1:0] bidir_oe,    // output enables
    output wire [NUM_BIDIR_PADS-1:0] bidir_cs,    // input type (1 = Schmitt trigger)
    output wire [NUM_BIDIR_PADS-1:0] bidir_sl,    // slew rate (1 = slow)
    output wire [NUM_BIDIR_PADS-1:0] bidir_ie,    // input enables
    output wire [NUM_BIDIR_PADS-1:0] bidir_pu,    // pull-up enables
    output wire [NUM_BIDIR_PADS-1:0] bidir_pd,    // pull-down enables
    inout  wire [NUM_ANALOG_PADS-1:0] analog      // analog pads, unused
);

    // Array dimension of the taped-out chip
    localparam N = 8;

    // Number of bidirectional pads used by the design
    localparam USED = 4;

    // SPI data output values from the accelerator
    wire [1:0] spi_io_out;

    // SPI data output enables from the accelerator
    wire [1:0] spi_io_oe;

    // Status flags from the accelerator
    wire done;
    wire busy;

    // Chip select idles high, so an unconnected chip stays deselected
    assign input_pu = {{(NUM_INPUT_PADS-2){1'b0}}, 2'b10};

    // Every other input idles low
    assign input_pd = {{(NUM_INPUT_PADS-2){1'b1}}, 2'b01};

    // Output values: busy, done, SPI data, zero on unused pads
    assign bidir_out = {{(NUM_BIDIR_PADS-USED){1'b0}}, busy, done, spi_io_out};

    // Status pads always drive, SPI pads drive on request, unused pads never drive
    assign bidir_oe = {{(NUM_BIDIR_PADS-USED){1'b0}}, 2'b11, spi_io_oe};

    // Only the SPI pads listen, and only while they are not driving
    assign bidir_ie = {{(NUM_BIDIR_PADS-2){1'b0}}, ~spi_io_oe};

    // Schmitt trigger inputs on the SPI pads
    assign bidir_cs = {{(NUM_BIDIR_PADS-2){1'b0}}, 2'b11};

    // Slow slew everywhere, the SPI clock is only a few MHz
    assign bidir_sl = {NUM_BIDIR_PADS{1'b1}};

    // No pull-ups on the bidirectional pads
    assign bidir_pu = {NUM_BIDIR_PADS{1'b0}};

    // Pull-downs keep the SPI data lines and the unused pads from floating
    assign bidir_pd = {{(NUM_BIDIR_PADS-USED){1'b1}}, 2'b00, 2'b11};

    // Sink for the pad inputs the design does not use
    wire unused = &{1'b0, input_in[NUM_INPUT_PADS-1:2], bidir_in[NUM_BIDIR_PADS-1:2]};

    // This contains the instantiation for the systolic accelerator
    systolic_top #(.N(N)) u_systolic (
        .clk        (clk),
        .rst_n      (rst_n),
        .spi_sclk   (input_in[0]),
        .spi_cs_n   (input_in[1]),
        .spi_io_in  (bidir_in[1:0]),
        .spi_io_out (spi_io_out),
        .spi_io_oe  (spi_io_oe),
        .done       (done),
        .busy       (busy)
    );

endmodule

`default_nettype wire
