// Synchronous first-word-fall-through FIFO built from flip-flops (no memory macro)
module sync_fifo #(
    parameter W     = 8,   // data width in bits
    parameter DEPTH = 8    // number of entries (>= 2)
) (
    input  wire                       clk,     // system clock
    input  wire                       rst_n,   // active-low asynchronous reset
    input  wire                       clr,     // synchronous flush, overrides push and pop
    input  wire                       push,    // write request (ignored when full)
    input  wire [W-1:0]               din,     // data to write
    input  wire                       pop,     // read request (ignored when empty)
    output wire [W-1:0]               dout,    // head entry, valid whenever !empty
    output wire                       empty,   // high when no entries are stored
    output wire                       full,    // high when no space is left
    output wire [$clog2(DEPTH+1)-1:0] count    // number of stored entries
);

    // Pointer width
    localparam PW = $clog2(DEPTH);

    // Counter width
    localparam CW = $clog2(DEPTH+1);

    // Storage array, mapped to flip-flops by synthesis
    reg [W-1:0]  mem [0:DEPTH-1];

    // Write pointer
    reg [PW-1:0] wr_ptr;

    // Read pointer
    reg [PW-1:0] rd_ptr;

    // Entry counter
    reg [CW-1:0] cnt;

    // Status flag: no entries stored
    assign empty = (cnt == 0);

    // Status flag: all entries used
    assign full  = (cnt == DEPTH);

    // Entry count exported to the controller
    assign count = cnt;

    // Head entry is always visible (first-word-fall-through)
    assign dout  = mem[rd_ptr];

    // Qualified push, blocked when full
    wire do_push = push && !full;

    // Qualified pop, blocked when empty
    wire do_pop  = pop && !empty;

    // Data storage: written on a push, never reset (saves area)
    always @(posedge clk) begin
        // Store the incoming word at the write pointer
        if (do_push) mem[wr_ptr] <= din;
    end

    // Pointer and counter control
    always @(posedge clk or negedge rst_n) begin
        // Clear all control state on reset
        if (!rst_n) begin
            // Pointers back to the first entry
            wr_ptr <= {PW{1'b0}};
            rd_ptr <= {PW{1'b0}};
            // FIFO starts empty
            cnt    <= {CW{1'b0}};
        end else if (clr) begin
            // Flush: pointers back to the first entry
            wr_ptr <= {PW{1'b0}};
            rd_ptr <= {PW{1'b0}};
            // Flush: drop every stored entry
            cnt    <= {CW{1'b0}};
        end else begin
            // Advance the write pointer with wrap-around on a push
            if (do_push) wr_ptr <= (wr_ptr == DEPTH-1) ? {PW{1'b0}} : wr_ptr + 1'b1;
            // Advance the read pointer with wrap-around on a pop
            if (do_pop)  rd_ptr <= (rd_ptr == DEPTH-1) ? {PW{1'b0}} : rd_ptr + 1'b1;
            // Push without pop grows the count
            if (do_push && !do_pop) cnt <= cnt + 1'b1;
            // Pop without push shrinks the count
            if (do_pop && !do_push) cnt <= cnt - 1'b1;
        end
    end

endmodule
