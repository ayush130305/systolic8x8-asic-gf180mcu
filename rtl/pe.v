// Weight-stationary processing element: one MAC cell of the systolic array
module pe #(
    parameter DW = 8,   // activation and weight width in bits
    parameter AW = 32   // partial-sum width in bits
) (
    input  wire                 clk,       // system clock
    input  wire                 w_we,      // load strobe for the stored weight
    input  wire signed [DW-1:0] w_data,    // weight value to store
    input  wire signed [DW-1:0] a_in,      // activation arriving from the left
    input  wire signed [AW-1:0] psum_in,   // partial sum arriving from above
    output reg  signed [DW-1:0] a_out,     // activation passed to the right
    output reg  signed [AW-1:0] psum_out   // partial sum passed downwards
);

    // Stored weight, one per cell (weight stationary)
    reg  signed [DW-1:0]   w_q;

    // Signed product of the incoming activation and the stored weight
    wire signed [2*DW-1:0] prod     = a_in * w_q;

    // Product sign-extended up to the accumulator width
    wire signed [AW-1:0]   prod_ext = prod;

    // Weight register: holds its value until the host loads a new one
    always @(posedge clk) begin
        // Capture the new weight only when the load strobe is high
        if (w_we) w_q <= w_data;
    end

    // MAC pipeline: forwards the activation and accumulates the partial sum
    // No reset on purpose: zero activations flush these registers (saves area)
    always @(posedge clk) begin
        // Pass the activation one cell to the right
        a_out    <= a_in;
        // Add this cell's product to the sum from above and pass it down
        psum_out <= psum_in + prod_ext;
    end

endmodule
