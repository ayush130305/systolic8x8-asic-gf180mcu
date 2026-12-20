// SPI mode-0 slave, single or dual lane data phase, oversampled by the system clock
// Byte 0 after CS falls is always the command, sent on IO0 (MOSI), MSB first
// Single lane: host to chip on IO0, chip to host on IO1 (MISO)
// Dual lane: both lines carry data, IO1 holds the higher bit of each pair
// Requirement: clk must be at least 8x faster than sclk
module spi_dual_slave (
    input  wire       clk,         // system clock
    input  wire       rst_n,       // active-low asynchronous reset
    input  wire       sclk,        // SPI clock from the host
    input  wire       cs_n,        // SPI chip select, active low
    input  wire [1:0] io_in,       // IO1/IO0 pad inputs
    output reg  [1:0] io_out,      // IO1/IO0 pad outputs
    output reg  [1:0] io_oe,       // IO1/IO0 pad output enables
    input  wire       lane2,       // 1 = data phase uses two lanes
    input  wire       rd_mode,     // 1 = chip drives the data phase
    output reg        cmd_valid,   // one-cycle pulse, cmd_byte is valid
    output reg  [7:0] cmd_byte,    // received command byte
    output reg        rx_valid,    // one-cycle pulse, rx_byte is valid
    output reg  [7:0] rx_byte,     // received payload byte
    input  wire [7:0] tx_data,     // next byte to send (head of output FIFO)
    output reg        tx_pop       // one-cycle pulse, tx_data was fully sent
);

    // Synchronizer chain for sclk (bit 2 is the previous value for edge detection)
    reg [2:0] sclk_q;

    // Synchronizer chain for cs_n
    reg [1:0] cs_q;

    // First synchronizer stage for the data lines
    reg [1:0] io_q0;

    // Second synchronizer stage for the data lines
    reg [1:0] io_q1;

    // 0 = command byte phase, 1 = data phase
    reg       phase;

    // Number of bits already sampled in the current byte
    reg [2:0] bitcnt;

    // Receive shift register
    reg [7:0] rx_sh;

    // Transmit shift register
    reg [7:0] tx_sh;

    // Transaction is active while chip select is low
    wire       active    = ~cs_q[1];

    // One-cycle pulse on a rising SPI clock edge
    wire       sclk_rise =  sclk_q[1] & ~sclk_q[2];

    // One-cycle pulse on a falling SPI clock edge
    wire       sclk_fall = ~sclk_q[1] &  sclk_q[2];

    // Byte being sent: fresh from the FIFO at a byte boundary, otherwise the shifter
    wire [7:0] tx_src    = (bitcnt == 3'd0) ? tx_data : tx_sh;

    // Receive byte after shifting in one bit
    wire [7:0] rx_nxt1   = {rx_sh[6:0], io_q1[0]};

    // Receive byte after shifting in two bits
    wire [7:0] rx_nxt2   = {rx_sh[5:0], io_q1[1], io_q1[0]};

    // Input synchronizers, aligned in time with each other
    always @(posedge clk or negedge rst_n) begin
        // Idle values on reset
        if (!rst_n) begin
            // Clock idles low in mode 0
            sclk_q <= 3'b000;
            // Chip select idles high
            cs_q   <= 2'b11;
            // Data lines clear
            io_q0  <= 2'b00;
            io_q1  <= 2'b00;
        end else begin
            // Shift the SPI clock through the chain
            sclk_q <= {sclk_q[1:0], sclk};
            // Shift chip select through the chain
            cs_q   <= {cs_q[0], cs_n};
            // First stage of the data synchronizer
            io_q0  <= io_in;
            // Second stage, same latency as sclk_q[1]
            io_q1  <= io_q0;
        end
    end

    // Main shifter: samples on rising edges and drives on falling edges
    always @(posedge clk or negedge rst_n) begin
        // Clear everything on reset
        if (!rst_n) begin
            // Back to the command phase
            phase     <= 1'b0;
            bitcnt    <= 3'd0;
            // Shifters and outputs cleared
            rx_sh     <= 8'h00;
            tx_sh     <= 8'h00;
            io_out    <= 2'b00;
            io_oe     <= 2'b00;
            // No pulses pending
            cmd_valid <= 1'b0;
            cmd_byte  <= 8'h00;
            rx_valid  <= 1'b0;
            rx_byte   <= 8'h00;
            tx_pop    <= 1'b0;
        end else begin
            // Pulses last one cycle unless set again below
            cmd_valid <= 1'b0;
            rx_valid  <= 1'b0;
            tx_pop    <= 1'b0;
            // Chip select high: reset the transaction state and release the pads
            if (!active) begin
                // Next transaction starts with a command byte
                phase  <= 1'b0;
                bitcnt <= 3'd0;
                // Stop driving the data lines
                io_oe  <= 2'b00;
            end else begin
                // Host samples and changes data on the SPI clock; we sample on the rising edge
                if (sclk_rise) begin
                    // Command phase: always one bit per clock on IO0
                    if (!phase) begin
                        // Shift in one command bit
                        rx_sh <= rx_nxt1;
                        // Eighth bit completes the command byte
                        if (bitcnt == 3'd7) begin
                            // Publish the command byte
                            cmd_byte  <= rx_nxt1;
                            // Tell the core the command is valid
                            cmd_valid <= 1'b1;
                            // Move to the data phase
                            phase     <= 1'b1;
                            // Restart the bit counter
                            bitcnt    <= 3'd0;
                        end else begin
                            // Count the sampled bit
                            bitcnt <= bitcnt + 3'd1;
                        end
                    // Data phase with two lanes: two bits per clock
                    end else if (lane2) begin
                        // Shift in two bits
                        rx_sh <= rx_nxt2;
                        // Fourth pair completes the byte
                        if (bitcnt == 3'd6) begin
                            // Publish the received byte
                            rx_byte  <= rx_nxt2;
                            // Tell the core a byte is ready
                            rx_valid <= 1'b1;
                            // Host has sampled the whole transmit byte, so the core can drop it
                            tx_pop   <= rd_mode;
                            // Restart the bit counter
                            bitcnt   <= 3'd0;
                        end else begin
                            // Count two sampled bits
                            bitcnt <= bitcnt + 3'd2;
                        end
                    // Data phase with one lane: one bit per clock
                    end else begin
                        // Shift in one bit
                        rx_sh <= rx_nxt1;
                        // Eighth bit completes the byte
                        if (bitcnt == 3'd7) begin
                            // Publish the received byte
                            rx_byte  <= rx_nxt1;
                            // Tell the core a byte is ready
                            rx_valid <= 1'b1;
                            // Host has sampled the whole transmit byte, so the core can drop it
                            tx_pop   <= rd_mode;
                            // Restart the bit counter
                            bitcnt   <= 3'd0;
                        end else begin
                            // Count the sampled bit
                            bitcnt <= bitcnt + 3'd1;
                        end
                    end
                end
                // Falling edge in a read data phase: put the next bit(s) on the pads
                if (sclk_fall && phase && rd_mode) begin
                    // Drive IO1 only for one lane, both lines for two lanes
                    io_oe <= lane2 ? 2'b11 : 2'b10;
                    // Two lanes: send the top two bits and shift the rest up
                    if (lane2) begin
                        // IO1 gets the higher bit of the pair
                        io_out <= {tx_src[7], tx_src[6]};
                        // Keep the remaining six bits
                        tx_sh  <= {tx_src[5:0], 2'b00};
                    // One lane: send the top bit on IO1 (MISO)
                    end else begin
                        // IO1 carries the data, IO0 is unused
                        io_out <= {tx_src[7], 1'b0};
                        // Keep the remaining seven bits
                        tx_sh  <= {tx_src[6:0], 1'b0};
                    end
                end
            end
        end
    end

endmodule
