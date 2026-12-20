// Top level: dual-SPI controlled int8 systolic matrix-multiply accelerator
// Computes Y (M x N) = clamp( (X (M x N) * W (N x N)) >>> shift ), M <= DEPTH
//
// Commands (first byte after CS falls, sent on IO0):
//   0x01 LOAD_W : N*N bytes, row-major, W[r][c]
//   0x02 LOAD_X : M*N bytes, vector-major, X[m][r] (one transaction, replaces old inputs)
//   0x03 RUN    : no payload, starts the multiply and drops unread results
//   0x04 READ   : chip returns M*N bytes, row-major, Y[m][c]
//   0x05 CFG    : one byte (single lane): [4:0] shift, [5] relu, [6] dual-lane enable
module systolic_top #(
    parameter N     = 4,    // array dimension (>= 2)
    parameter DW    = 8,    // data width (int8)
    parameter AW    = 2*DW + $clog2(N),   // accumulator width, exact worst case (19 at N=8)
    parameter DEPTH = 8     // FIFO depth, also the max number of input vectors per run
) (
    input  wire       clk,           // system clock (>= 8x SPI clock)
    input  wire       rst_n,         // active-low asynchronous reset
    input  wire       spi_sclk,      // SPI clock
    input  wire       spi_cs_n,      // SPI chip select, active low
    input  wire [1:0] spi_io_in,     // IO1/IO0 pad inputs
    output wire [1:0] spi_io_out,    // IO1/IO0 pad outputs
    output wire [1:0] spi_io_oe,     // IO1/IO0 pad output enables
    output wire       done,          // high when results are ready to read
    output wire       busy           // high while a run is in progress
);

    // Command code: load weights
    localparam [7:0] CMD_LOADW = 8'h01;

    // Command code: load input vectors
    localparam [7:0] CMD_LOADX = 8'h02;

    // Command code: start a run
    localparam [7:0] CMD_RUN   = 8'h03;

    // Command code: read results
    localparam [7:0] CMD_READ  = 8'h04;

    // Command code: write configuration
    localparam [7:0] CMD_CFG   = 8'h05;

    // FIFO count width
    localparam CW = $clog2(DEPTH+1);

    // Row/column index width
    localparam RW = $clog2(N);

    // Run timer width, large enough for 2*N + DEPTH
    localparam TW = $clog2(2*N+DEPTH+2) + 1;

    // Reset released synchronously to clk, used by the whole design
    wire          rst_sync_n;

    // SPI decoded command pulse and byte
    wire          cmd_valid;
    wire [7:0]    cmd_byte;

    // SPI received payload pulse and byte
    wire          rx_valid;
    wire [7:0]    rx_byte;

    // SPI transmit byte and pop request
    wire [7:0]    tx_data;
    wire          tx_pop;

    // Command currently being executed
    reg  [7:0]    cmd_q;

    // Configuration: right shift amount
    reg  [4:0]    cfg_shift;

    // Configuration: ReLU enable
    reg           cfg_relu;

    // Configuration: dual-lane data phase enable
    reg           cfg_dual;

    // Weight write position counters
    reg  [RW-1:0] w_row;
    reg  [RW-1:0] w_col;

    // Input FIFO (row) that receives the next LOAD_X byte
    reg  [RW-1:0] x_row;

    // Output FIFO (column) that supplies the next READ byte
    reg  [RW-1:0] rd_col;

    // Run state flags
    reg           busy_q;
    reg           done_q;

    // Run timer and number of input vectors in this run
    reg  [TW-1:0] t;
    reg  [CW-1:0] m_cnt;

    // Input FIFO signals, one bit or one word per row
    wire [N-1:0]    in_push;
    wire [N-1:0]    in_pop;
    wire [N-1:0]    in_empty;
    wire [N-1:0]    in_full;
    wire [N*DW-1:0] in_dout;
    wire [N*CW-1:0] in_cnt;

    // Output FIFO signals, one bit or one word per column
    wire [N-1:0]    out_pop;
    wire [N-1:0]    out_empty;
    wire [N-1:0]    out_full;
    wire [N*DW-1:0] out_dout;
    wire [N*CW-1:0] out_cnt;

    // Array interface buses
    wire [N*DW-1:0] a_flat;
    wire [N*AW-1:0] y_flat;

    // LOAD_X flushes the input FIFOs so an aborted load cannot leak into the next run
    wire in_clr  = cmd_valid && (cmd_byte == CMD_LOADX) && !busy_q;

    // RUN flushes the output FIFOs so unread results cannot leak into the next read
    wire out_clr = cmd_valid && (cmd_byte == CMD_RUN) && !busy_q;

    // Weight write strobe, only accepted while idle
    wire w_we    = rx_valid && (cmd_q == CMD_LOADW) && !busy_q;

    // Data lanes: two lanes in the data phase unless the command is CFG
    wire lane2   = cfg_dual && (cmd_q != CMD_CFG);

    // The chip drives the data phase only for READ
    wire rd_mode = (cmd_q == CMD_READ);

    // Next READ byte, zero if the selected column FIFO is empty
    assign tx_data = out_empty[rd_col] ? 8'h00 : out_dout[rd_col*DW +: DW];

    // Status pins
    assign done = done_q;
    assign busy = busy_q;

    // This contains the instantiation for the reset synchronizer
    reset_sync u_rst (
        .clk        (clk),
        .rst_n      (rst_n),
        .rst_sync_n (rst_sync_n)
    );

    // This contains the instantiation for the SPI front end
    spi_dual_slave u_spi (
        .clk       (clk),
        .rst_n     (rst_sync_n),
        .sclk      (spi_sclk),
        .cs_n      (spi_cs_n),
        .io_in     (spi_io_in),
        .io_out    (spi_io_out),
        .io_oe     (spi_io_oe),
        .lane2     (lane2),
        .rd_mode   (rd_mode),
        .cmd_valid (cmd_valid),
        .cmd_byte  (cmd_byte),
        .rx_valid  (rx_valid),
        .rx_byte   (rx_byte),
        .tx_data   (tx_data),
        .tx_pop    (tx_pop)
    );

    // This contains the instantiation for the systolic array
    systolic_array #(.N(N), .DW(DW), .AW(AW)) u_array (
        .clk       (clk),
        .w_we      (w_we),
        .w_row     (w_row),
        .w_col     (w_col),
        .w_data    (rx_byte),
        .a_in_flat (a_flat),
        .y_flat    (y_flat)
    );

    // Loop variables for the generate blocks
    genvar r, c;

    generate
        // One input FIFO and stagger gate per array row
        for (r = 0; r < N; r = r + 1) begin : g_in
            // Row r starts feeding r cycles late (the systolic stagger) and runs for m_cnt cycles
            wire feed = busy_q && !in_empty[r] && (t >= r) && (t < r + m_cnt);
            // LOAD_X bytes are dealt to the row FIFOs in turn
            assign in_push[r] = rx_valid && (cmd_q == CMD_LOADX) && !busy_q && (x_row == r);
            // Pop the FIFO exactly when its byte is fed to the array
            assign in_pop[r]  = feed;
            // Feed the FIFO head, or zero when this row is not feeding
            assign a_flat[r*DW +: DW] = feed ? in_dout[r*DW +: DW] : {DW{1'b0}};
            // This contains the instantiation for the input FIFO of row r
            sync_fifo #(.W(DW), .DEPTH(DEPTH)) u_fifo (
                .clk   (clk),
                .rst_n (rst_sync_n),
                .clr   (in_clr),
                .push  (in_push[r]),
                .din   (rx_byte),
                .pop   (in_pop[r]),
                .dout  (in_dout[r*DW +: DW]),
                .empty (in_empty[r]),
                .full  (in_full[r]),
                .count (in_cnt[r*CW +: CW])
            );
        end

        // One output stage and output FIFO per array column
        for (c = 0; c < N; c = c + 1) begin : g_out
            // Column c result for vector m is at the array bottom during cycle m + N + c
            wire vin = busy_q && (t >= N + c) && (t < N + c + m_cnt);
            // Registered valid and int8 result from the output stage
            wire vq;
            wire [DW-1:0] yq;
            // READ pops column FIFOs in turn
            assign out_pop[c] = tx_pop && (cmd_q == CMD_READ) && (rd_col == c);
            // This contains the instantiation for the requantizer of column c
            requant #(.DW(DW), .AW(AW)) u_rq (
                .clk       (clk),
                .rst_n     (rst_sync_n),
                .valid_in  (vin),
                .y_in      (y_flat[c*AW +: AW]),
                .shift     (cfg_shift),
                .relu      (cfg_relu),
                .valid_out (vq),
                .y_out     (yq)
            );
            // This contains the instantiation for the output FIFO of column c
            sync_fifo #(.W(DW), .DEPTH(DEPTH)) u_ofifo (
                .clk   (clk),
                .rst_n (rst_sync_n),
                .clr   (out_clr),
                .push  (vq),
                .din   (yq),
                .pop   (out_pop[c]),
                .dout  (out_dout[c*DW +: DW]),
                .empty (out_empty[c]),
                .full  (out_full[c]),
                .count (out_cnt[c*CW +: CW])
            );
        end
    endgenerate

    // Controller: command latch, payload counters, configuration and run sequencing
    always @(posedge clk or negedge rst_sync_n) begin
        // Reset everything to idle
        if (!rst_sync_n) begin
            // No command, default configuration
            cmd_q     <= 8'h00;
            cfg_shift <= 5'd0;
            cfg_relu  <= 1'b0;
            cfg_dual  <= 1'b0;
            // Payload counters to zero
            w_row     <= {RW{1'b0}};
            w_col     <= {RW{1'b0}};
            x_row     <= {RW{1'b0}};
            rd_col    <= {RW{1'b0}};
            // Not running, no results
            busy_q    <= 1'b0;
            done_q    <= 1'b0;
            t         <= {TW{1'b0}};
            m_cnt     <= {CW{1'b0}};
        end else begin
            // A new command byte arrived: latch it and restart the payload counters
            if (cmd_valid) begin
                // Remember which command the payload belongs to
                cmd_q <= cmd_byte;
                // Weight and input payloads start from the first position
                w_row <= {RW{1'b0}};
                w_col <= {RW{1'b0}};
                x_row <= {RW{1'b0}};
                // New inputs make any old done flag stale
                if (cmd_byte == CMD_LOADX && !busy_q) done_q <= 1'b0;
                // RUN starts the multiply if the array is idle
                if (cmd_byte == CMD_RUN && !busy_q) begin
                    // Results will be read from column 0 first
                    rd_col <= {RW{1'b0}};
                    // Nothing loaded: finish immediately
                    if (in_cnt[CW-1:0] == 0) begin
                        done_q <= 1'b1;
                    // Otherwise start the run timer
                    end else begin
                        // Result flag clears while running
                        done_q <= 1'b0;
                        busy_q <= 1'b1;
                        // Timer restarts
                        t      <= {TW{1'b0}};
                        // Number of vectors is the entry count of row 0
                        m_cnt  <= in_cnt[CW-1:0];
                    end
                end
            end
            // Weight payload byte: advance to the next cell, row-major
            if (w_we) begin
                // Last column wraps to the next row
                if (w_col == N-1) begin
                    w_col <= {RW{1'b0}};
                    w_row <= (w_row == N-1) ? {RW{1'b0}} : w_row + 1'b1;
                end else begin
                    // Otherwise move one column right
                    w_col <= w_col + 1'b1;
                end
            end
            // Input payload byte: deal to the next row FIFO
            if (rx_valid && cmd_q == CMD_LOADX && !busy_q) begin
                // Wrap after the last row
                x_row <= (x_row == N-1) ? {RW{1'b0}} : x_row + 1'b1;
            end
            // Read byte consumed: move to the next column FIFO
            if (tx_pop && cmd_q == CMD_READ) begin
                // Wrap after the last column
                rd_col <= (rd_col == N-1) ? {RW{1'b0}} : rd_col + 1'b1;
            end
            // Configuration byte: shift, ReLU and dual-lane enable
            if (rx_valid && cmd_q == CMD_CFG && !busy_q) begin
                // Right-shift amount
                cfg_shift <= rx_byte[4:0];
                // ReLU enable
                cfg_relu  <= rx_byte[5];
                // Dual-lane enable
                cfg_dual  <= rx_byte[6];
            end
            // Run sequencing: the last result is pushed on the edge that ends cycle 2N+M-1
            if (busy_q) begin
                // Final cycle: stop and flag the results as ready
                if (t == 2*N + m_cnt - 1) begin
                    busy_q <= 1'b0;
                    done_q <= 1'b1;
                end else begin
                    // Otherwise keep counting
                    t <= t + 1'b1;
                end
            end
        end
    end

endmodule
