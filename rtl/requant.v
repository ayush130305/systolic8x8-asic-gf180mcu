// Output stage: arithmetic shift right, clamp to int8, optional ReLU, one register stage
module requant #(
    parameter DW = 8,    // output width (int8)
    parameter AW = 32    // accumulator width (must be > DW)
) (
    input  wire                 clk,         // system clock
    input  wire                 rst_n,       // active-low asynchronous reset
    input  wire                 valid_in,    // input sum is valid this cycle
    input  wire signed [AW-1:0] y_in,        // accumulator value
    input  wire [4:0]           shift,       // right-shift amount (rescale)
    input  wire                 relu,        // 1 = clamp negatives to zero
    output reg                  valid_out,   // output byte is valid this cycle
    output reg  [DW-1:0]        y_out        // requantized int8 result
);

    // Largest representable output value (+127 for int8)
    localparam [DW-1:0] OUT_MAX = {1'b0, {(DW-1){1'b1}}};

    // Smallest representable output value (-128 for int8)
    localparam [DW-1:0] OUT_MIN = {1'b1, {(DW-1){1'b0}}};

    // Same limits widened to the accumulator width for comparison
    wire signed [AW-1:0] lim_max = $signed({{(AW-DW){1'b0}}, OUT_MAX});
    wire signed [AW-1:0] lim_min = $signed({{(AW-DW){1'b1}}, OUT_MIN});

    // Accumulator after the arithmetic right shift
    wire signed [AW-1:0] shifted = y_in >>> shift;

    // Combinational result before the output register
    reg  [DW-1:0] y_next;

    // Clamp and ReLU logic
    always @* begin
        // Above the int8 range: saturate high
        if (shifted > lim_max)      y_next = OUT_MAX;
        // Below the int8 range: saturate low
        else if (shifted < lim_min) y_next = OUT_MIN;
        // Inside the range: keep the low bits
        else                        y_next = shifted[DW-1:0];
        // ReLU turns any negative result into zero
        if (relu && y_next[DW-1])   y_next = {DW{1'b0}};
    end

    // Valid flag follows the input valid by one cycle
    always @(posedge clk or negedge rst_n) begin
        // Clear on reset
        if (!rst_n) valid_out <= 1'b0;
        // Otherwise delay the valid flag with the data
        else        valid_out <= valid_in;
    end

    // Data register, no reset needed because valid_out qualifies it
    always @(posedge clk) begin
        // Register the requantized value
        y_out <= y_next;
    end

endmodule
