// Reset synchronizer: asserts asynchronously, releases on a clock edge two cycles later
module reset_sync (
    input  wire clk,          // system clock
    input  wire rst_n,        // raw active-low asynchronous reset from the pad
    output wire rst_sync_n    // active-low reset, safe to release in the clk domain
);

    // Synchronizer chain, bit 1 drives the design
    reg [1:0] rst_q;

    // Synchronized reset output
    assign rst_sync_n = rst_q[1];

    // Reset chain: cleared at once by the pad, then shifts ones in
    always @(posedge clk or negedge rst_n) begin
        // Assert the internal reset immediately
        if (!rst_n) rst_q <= 2'b00;
        // Release it after two clean clock edges
        else        rst_q <= {rst_q[0], 1'b1};
    end

endmodule
