// ============================================================================
// uart_rx.v
// UART Receiver: 8-N-1 framing (8 data bits, no parity, 1 stop bit)
// Samples each bit at the MIDPOINT of its baud period (standard technique --
// sampling right at a bit edge risks catching transition noise/jitter;
// midpoint sampling gives maximum margin against clock/baud mismatch).
// FSM: IDLE -> START -> DATA(x8) -> STOP -> IDLE
// ============================================================================
`timescale 1ns / 1ps

module uart_rx #(
    parameter CLK_FREQ  = 50_000_000,
    parameter BAUD_RATE = 115200
)(
    input  wire       clk,
    input  wire       rst_n,
    input  wire        rx,              // serial input line
    output reg  [7:0]  rx_data,
    output reg          rx_valid,       // pulses high for 1 cycle when a byte is ready
    output reg          frame_error     // high for 1 cycle if stop bit wasn't 1
);

    localparam BAUD_DIV      = CLK_FREQ / BAUD_RATE;
    localparam HALF_BAUD_DIV = BAUD_DIV / 2;

    localparam S_IDLE  = 3'd0,
               S_START = 3'd1,
               S_DATA  = 3'd2,
               S_STOP  = 3'd3;

    reg [2:0]  state;
    reg [15:0] baud_cnt;
    reg [2:0]  bit_idx;
    reg [7:0]  shift_reg;

    // 2-flop synchronizer on the async rx input — rx comes from an external
    // pin, not synchronized to this clock domain, so it needs the same
    // metastability protection discussed for the FIFO's CDC crossings.
    reg rx_sync1, rx_sync2;
    always @(posedge clk or negedge rst_n) begin
        if (!rst_n) begin
            rx_sync1 <= 1'b1;
            rx_sync2 <= 1'b1;
        end else begin
            rx_sync1 <= rx;
            rx_sync2 <= rx_sync1;
        end
    end

    always @(posedge clk or negedge rst_n) begin
        if (!rst_n) begin
            state       <= S_IDLE;
            rx_data     <= 8'd0;
            rx_valid    <= 1'b0;
            frame_error <= 1'b0;
            baud_cnt    <= 16'd0;
            bit_idx     <= 3'd0;
            shift_reg   <= 8'd0;
        end else begin
            rx_valid    <= 1'b0;   // default: single-cycle pulse
            frame_error <= 1'b0;

            case (state)
                S_IDLE: begin
                    baud_cnt <= 16'd0;
                    if (rx_sync2 == 1'b0) begin       // falling edge = start bit begins
                        state <= S_START;
                    end
                end

                S_START: begin
                    if (baud_cnt == HALF_BAUD_DIV) begin
                        // sample at midpoint of the start bit to confirm it's real
                        if (rx_sync2 == 1'b0) begin
                            baud_cnt <= 16'd0;
                            bit_idx  <= 3'd0;
                            state    <= S_DATA;
                        end else begin
                            state <= S_IDLE;            // glitch, not a real start bit
                        end
                    end else
                        baud_cnt <= baud_cnt + 1'b1;
                end

                S_DATA: begin
                    if (baud_cnt == BAUD_DIV - 1) begin
                        baud_cnt <= 16'd0;
                        shift_reg[bit_idx] <= rx_sync2; // sample at midpoint of each bit
                        if (bit_idx == 3'd7)
                            state <= S_STOP;
                        else
                            bit_idx <= bit_idx + 1'b1;
                    end else
                        baud_cnt <= baud_cnt + 1'b1;
                end

                S_STOP: begin
                    if (baud_cnt == HALF_BAUD_DIV) begin
                        rx_data  <= shift_reg;
                        rx_valid <= 1'b1;
                        if (rx_sync2 != 1'b1)
                            frame_error <= 1'b1;        // stop bit should be 1
                        state <= S_IDLE;
                    end else
                        baud_cnt <= baud_cnt + 1'b1;
                end

                default: state <= S_IDLE;
            endcase
        end
    end

endmodule
