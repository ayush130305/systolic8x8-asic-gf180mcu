`timescale 1ns/1ps
// Self-checking testbench: bit-bangs SPI (single and dual lane) and compares with a golden model
module tb_systolic_top;

    // Array dimension under test
    parameter N     = 4;

    // Data width
    localparam DW    = 8;

    // FIFO depth
    localparam DEPTH = 8;

    // SPI half period in ns (system clock is 10 ns: 100 gives clk/20, 40 gives the clk/8 limit)
    parameter HALF  = 100;

    // Testbench clock, reset and SPI drive signals
    reg        clk   = 1'b0;
    reg        rst_n = 1'b0;
    reg        sclk  = 1'b0;
    reg        cs_n  = 1'b1;
    reg  [1:0] drv   = 2'b00;

    // Host output enables for IO1/IO0, so both sides share the lines like on a board
    reg  [1:0] drv_oe = 2'b00;

    // Shared SPI data lines, a drive conflict shows up as X
    wire [1:0] io;

    // Host side drivers of the shared lines
    assign io[0] = drv_oe[0] ? drv[0] : 1'bz;
    assign io[1] = drv_oe[1] ? drv[1] : 1'bz;

    // DUT status outputs
    wire       done;
    wire       busy;

    // Weight matrix, input matrix and read-back buffer
    reg signed [7:0] W    [0:N*N-1];
    reg signed [7:0] X    [0:DEPTH*N-1];
    reg signed [7:0] Ygot [0:DEPTH*N-1];

    // Current configuration used by the golden model
    integer cur_shift;
    integer cur_relu;

    // Error and check counters
    integer errors = 0;
    integer checks = 0;

`ifdef CHIP_TOP
    // This contains the instantiation for the full chip with pads
    chip_dut dut (
        .clk   (clk),
        .rst_n (rst_n),
        .sclk  (sclk),
        .cs_n  (cs_n),
        .io    (io),
        .done  (done),
        .busy  (busy)
    );
`else
    // DUT output values and enables before the pads
    wire [1:0] io_out;
    wire [1:0] io_oe;

    // Simple pad model: the chip drives the lines only when enabled
    assign io[0] = io_oe[0] ? io_out[0] : 1'bz;
    assign io[1] = io_oe[1] ? io_out[1] : 1'bz;

    // Weak pull-downs, as enabled in the real pads
    pulldown (io[0]);
    pulldown (io[1]);

    // This contains the instantiation for the DUT
    systolic_top #(.N(N), .DW(DW), .DEPTH(DEPTH)) dut (
        .clk        (clk),
        .rst_n      (rst_n),
        .spi_sclk   (sclk),
        .spi_cs_n   (cs_n),
        .spi_io_in  (io),
        .spi_io_out (io_out),
        .spi_io_oe  (io_oe),
        .done       (done),
        .busy       (busy)
    );
`endif

    // 100 MHz system clock
    always #5 clk = ~clk;

    // One full SPI clock pulse (data must already be on the lines)
    task pulse;
        begin
            #HALF sclk = 1'b1;
            #HALF sclk = 1'b0;
        end
    endtask

    // Send one byte on IO0, MSB first
    task tx1(input [7:0] b);
        integer i;
        begin
            drv_oe = 2'b01;
            for (i = 7; i >= 0; i = i - 1) begin
                drv[0] = b[i];
                pulse;
            end
        end
    endtask

    // Send one byte on IO1/IO0, two bits per clock, IO1 is the higher bit
    task tx2(input [7:0] b);
        integer i;
        begin
            drv_oe = 2'b11;
            for (i = 3; i >= 0; i = i - 1) begin
                drv[1] = b[2*i+1];
                drv[0] = b[2*i];
                pulse;
            end
        end
    endtask

    // Receive one byte on IO1 (MISO), sampled on the rising edge
    task rx1(output [7:0] b);
        integer i;
        begin
            drv_oe = 2'b00;
            for (i = 7; i >= 0; i = i - 1) begin
                #HALF sclk = 1'b1;
                b[i] = io[1];
                #HALF sclk = 1'b0;
            end
        end
    endtask

    // Receive one byte on IO1/IO0, two bits per clock
    task rx2(output [7:0] b);
        integer i;
        begin
            drv_oe = 2'b00;
            for (i = 3; i >= 0; i = i - 1) begin
                #HALF sclk = 1'b1;
                b[2*i+1] = io[1];
                b[2*i]   = io[0];
                #HALF sclk = 1'b0;
            end
        end
    endtask

    // Pull chip select low and wait one half period
    task cs_low;
        begin
            cs_n = 1'b0;
            #HALF;
        end
    endtask

    // Release chip select with some idle time on both sides
    task cs_high;
        begin
            #HALF cs_n = 1'b1;
            drv_oe = 2'b00;
            #(HALF*2);
        end
    endtask

    // Configuration write (payload is always single lane)
    task cfg_write(input integer shift, input integer relu, input integer dual);
        begin
            cs_low;
            tx1(8'h05);
            tx1({1'b0, dual[0], relu[0], shift[4:0]});
            cs_high;
            cur_shift = shift;
            cur_relu  = relu;
        end
    endtask

    // Load the weight matrix
    task load_w(input integer dual);
        integer i;
        begin
            cs_low;
            tx1(8'h01);
            for (i = 0; i < N*N; i = i + 1) begin
                if (dual) tx2(W[i]); else tx1(W[i]);
            end
            cs_high;
        end
    endtask

    // Load m input vectors
    task load_x(input integer dual, input integer m);
        integer i;
        begin
            cs_low;
            tx1(8'h02);
            for (i = 0; i < m*N; i = i + 1) begin
                if (dual) tx2(X[i]); else tx1(X[i]);
            end
            cs_high;
        end
    endtask

    // Start a run and wait for the done flag
    task run_and_wait;
        integer guard;
        begin
            cs_low;
            tx1(8'h03);
            cs_high;
            guard = 0;
            while (!done && guard < 2000) begin
                #10;
                guard = guard + 1;
            end
            if (!done) begin
                $display("FAIL: done never asserted");
                errors = errors + 1;
            end
        end
    endtask

    // Read n result bytes in one transaction, stored from index first
    task read_part(input integer dual, input integer first, input integer n);
        integer i;
        reg [7:0] b;
        begin
            cs_low;
            tx1(8'h04);
            for (i = first; i < first + n; i = i + 1) begin
                if (dual) rx2(b); else rx1(b);
                Ygot[i] = b;
            end
            cs_high;
        end
    endtask

    // Read back m result vectors in one transaction
    task read_y(input integer dual, input integer m);
        begin
            read_part(dual, 0, m*N);
        end
    endtask

    // Start a command and drop chip select after n clocks of payload
    task abort_cmd(input [7:0] cmd, input integer n);
        integer i;
        begin
            cs_low;
            tx1(cmd);
            // Release the lines when the chip is the one sending
            drv_oe = (cmd == 8'h04) ? 2'b00 : 2'b11;
            for (i = 0; i < n; i = i + 1) begin
                drv = $urandom;
                pulse;
            end
            cs_high;
        end
    endtask

    // Golden model for one output element
    function integer ref_y(input integer m, input integer c);
        integer r;
        integer acc;
        begin
            acc = 0;
            for (r = 0; r < N; r = r + 1) acc = acc + X[m*N+r] * W[r*N+c];
            acc = acc >>> cur_shift;
            if (acc >  127) acc =  127;
            if (acc < -128) acc = -128;
            if (cur_relu != 0 && acc < 0) acc = 0;
            ref_y = acc;
        end
    endfunction

    // Compare the read-back buffer with the golden model
    task check(input integer m, input [255:0] name);
        integer i, e;
        begin
            e = 0;
            for (i = 0; i < m*N; i = i + 1) begin
                checks = checks + 1;
                if (Ygot[i] !== ref_y(i/N, i%N)) begin
                    e = e + 1;
                    errors = errors + 1;
                    $display("  MISMATCH %0s m=%0d c=%0d got=%0d exp=%0d", name, i/N, i%N, Ygot[i], ref_y(i/N, i%N));
                end
            end
            if (e == 0) $display("PASS: %0s (%0d outputs)", name, m*N);
        end
    endtask

    // Fill W and X with random int8 values
    task randomize_all;
        integer i;
        begin
            for (i = 0; i < N*N; i = i + 1) W[i] = $urandom;
            for (i = 0; i < DEPTH*N; i = i + 1) X[i] = $urandom;
        end
    endtask

    // Fill only X with random int8 values, keeping the weights
    task randomize_x;
        integer i;
        begin
            for (i = 0; i < DEPTH*N; i = i + 1) X[i] = $urandom;
        end
    endtask

    // Fill W and X with one fixed value
    task fill_all(input signed [7:0] wv, input signed [7:0] xv);
        integer i;
        begin
            for (i = 0; i < N*N; i = i + 1) W[i] = wv;
            for (i = 0; i < DEPTH*N; i = i + 1) X[i] = xv;
        end
    endtask

    // Watchdog against a hung simulation
    initial begin
        #50_000_000;
        $display("FAIL: timeout");
        $finish;
    end

    // Test sequence
    initial begin
        // Release reset after a few clocks
        #100 rst_n = 1'b1;
        #200;

        // Test A: single lane, shift 6, no ReLU, 6 vectors
        randomize_all;
        cfg_write(6, 0, 0);
        load_w(0);
        load_x(0, 6);
        run_and_wait;
        read_y(0, 6);
        check(6, "A single-lane M=6");

        // Test B: dual lane, ReLU, shift 7, new weights, full 8 vectors
        randomize_all;
        cfg_write(7, 1, 1);
        load_w(1);
        load_x(1, 8);
        run_and_wait;
        read_y(1, 8);
        check(8, "B dual-lane relu M=8");

        // Test C: reuse the weights, new inputs, back to shift 5, dual lane, M=3
        randomize_x;
        cfg_write(5, 0, 1);
        load_x(1, 3);
        run_and_wait;
        read_y(1, 3);
        check(3, "C weight reuse M=3");

        // Test D: positive saturation (all 127 x 127, shift 0)
        fill_all(127, 127);
        cfg_write(0, 0, 1);
        load_w(1);
        load_x(1, 2);
        run_and_wait;
        read_y(1, 2);
        check(2, "D clamp high");

        // Test E: negative saturation (127 x -128, shift 0)
        fill_all(127, -128);
        load_w(1);
        load_x(1, 2);
        run_and_wait;
        read_y(1, 2);
        check(2, "E clamp low");

        // Test F: back to single lane through the config write, minimum M=1
        randomize_all;
        cfg_write(6, 0, 0);
        load_w(0);
        load_x(0, 1);
        run_and_wait;
        read_y(0, 1);
        check(1, "F single-lane M=1");

        // Test G: largest possible sum (-128 x -128), shifted into range to expose overflow
        fill_all(-128, -128);
        cfg_write(11, 0, 1);
        load_w(1);
        load_x(1, 2);
        run_and_wait;
        read_y(1, 2);
        check(2, "G max accumulator");

        // Test H: results read in uneven chunks, single lane
        randomize_all;
        cfg_write(7, 0, 0);
        load_w(0);
        load_x(0, 3);
        run_and_wait;
        read_part(0, 0, 1);
        read_part(0, 1, N);
        read_part(0, N+1, 2*N-1);
        check(3, "H chunked read 1 lane");

        // Test I: results read in uneven chunks, dual lane
        randomize_x;
        cfg_write(7, 0, 1);
        load_x(1, 3);
        run_and_wait;
        read_part(1, 0, N+1);
        read_part(1, N+1, 2*N-1);
        check(3, "I chunked read 2 lanes");

        // Test J: a READ dropped in the middle of a byte does not consume that byte
        randomize_x;
        load_x(1, 2);
        run_and_wait;
        abort_cmd(8'h04, 2);
        read_y(1, 2);
        check(2, "J read cut mid-byte");

        // Test K: unread results from the previous run are dropped by the next RUN
        randomize_x;
        load_x(1, DEPTH);
        run_and_wait;
        read_part(1, 0, N+1);
        randomize_x;
        load_x(1, DEPTH);
        run_and_wait;
        read_y(1, DEPTH);
        check(DEPTH, "K run after partial read");

        // Test L: an aborted LOAD_X (one byte and a half) is dropped by the next LOAD_X
        abort_cmd(8'h02, 6);
        randomize_x;
        load_x(1, DEPTH);
        run_and_wait;
        read_y(1, DEPTH);
        check(DEPTH, "L load after aborted load");

        // Test M: reset in the middle of use, asserted and released away from clock edges
        abort_cmd(8'h02, 6);
        #3 rst_n = 1'b0;
        #24 rst_n = 1'b1;
        #200;
        randomize_all;
        cfg_write(6, 0, 1);
        load_w(1);
        load_x(1, 2);
        run_and_wait;
        read_y(1, 2);
        check(2, "M reset mid-use");

        // Summary
        $display("RESULT: %0d checks, %0d errors", checks, errors);
        if (errors == 0) $display("ALL TESTS PASSED");
        $finish;
    end

endmodule
