// N by N weight-stationary systolic array (activations flow right, sums flow down)
module systolic_array #(
    parameter N  = 4,   // array dimension (>= 2)
    parameter DW = 8,   // activation and weight width
    parameter AW = 32   // partial-sum width
) (
    input  wire                 clk,         // system clock
    input  wire                 w_we,        // weight write strobe
    input  wire [$clog2(N)-1:0] w_row,       // row of the cell to write
    input  wire [$clog2(N)-1:0] w_col,       // column of the cell to write
    input  wire [DW-1:0]        w_data,      // weight value to write
    input  wire [N*DW-1:0]      a_in_flat,   // one activation per row, already staggered
    output wire [N*AW-1:0]      y_flat       // one partial sum per column, bottom edge
);

    // Activation wires between cells: index = row*(N+1) + column
    wire [DW-1:0] a_w [0:N*(N+1)-1];

    // Partial-sum wires between cells: index = row*N + column, row N is the bottom edge
    wire [AW-1:0] p_w [0:(N+1)*N-1];

    // Loop variables for the generate blocks
    genvar r, c;

    generate
        // One row of cells at a time
        for (r = 0; r < N; r = r + 1) begin : g_row
            // Left edge of this row takes its activation from the input bus
            assign a_w[r*(N+1)] = a_in_flat[r*DW +: DW];
            // One cell per column
            for (c = 0; c < N; c = c + 1) begin : g_col
                // Weight strobe for this single cell
                wire pe_we = w_we && (w_row == r) && (w_col == c);
                // This contains the instantiation for the processing element at (r,c)
                pe #(.DW(DW), .AW(AW)) u_pe (
                    .clk      (clk),
                    .w_we     (pe_we),
                    .w_data   (w_data),
                    .a_in     (a_w[r*(N+1) + c]),
                    .psum_in  (p_w[r*N + c]),
                    .a_out    (a_w[r*(N+1) + c + 1]),
                    .psum_out (p_w[(r+1)*N + c])
                );
            end
        end
        // Top edge sums start at zero and bottom edge sums leave the array
        for (c = 0; c < N; c = c + 1) begin : g_edge
            // Zero partial sum enters the top of each column
            assign p_w[c] = {AW{1'b0}};
            // Bottom row partial sum is the column result
            assign y_flat[c*AW +: AW] = p_w[N*N + c];
        end
    endgenerate

endmodule
