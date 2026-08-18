// ============================================================================
// uart_tx.v
// UART Transmitter: 8-N-1 framing (8 data bits, no parity, 1 stop bit)
// Configurable baud rate via a clock-divider parameter (BAUD_DIV).
// FSM: IDLE -> START -> DATA(x8) -> STOP -> IDLE
// ============================================================================
`timescale 1ns / 1ps

module uart_tx #(
    parameter CLK_FREQ  = 50_000_000,   // system clock frequency (Hz)
    parameter BAUD_RATE = 115200        // desired baud rate
)(
    input  wire       clk,
    input  wire       rst_n,
    input  wire        tx_start,        // pulse high for 1 cycle to start a transmission
    input  wire [7:0]  tx_data,
    output reg         tx,              // serial output line (idles high)
    output reg         tx_busy          // high while a transmission is in progress
);

    localparam BAUD_DIV = CLK_FREQ / BAUD_RATE;

    localparam S_IDLE  = 3'd0,
               S_START = 3'd1,
               S_DATA  = 3'd2,
               S_STOP  = 3'd3;

    reg [2:0]  state;
    reg [15:0] baud_cnt;
    reg [2:0]  bit_idx;
    reg [7:0]  shift_reg;

    always @(posedge clk or negedge rst_n) begin
        if (!rst_n) begin
            state     <= S_IDLE;
            tx        <= 1'b1;      // idle line is high
            tx_busy   <= 1'b0;
            baud_cnt  <= 16'd0;
            bit_idx   <= 3'd0;
            shift_reg <= 8'd0;
        end else begin
            case (state)
                S_IDLE: begin
                    tx <= 1'b1;
                    if (tx_start) begin
                        shift_reg <= tx_data;
                        tx_busy   <= 1'b1;
                        baud_cnt  <= 16'd0;
                        state     <= S_START;
                    end
                end

                S_START: begin
                    tx <= 1'b0;             // start bit
                    if (baud_cnt == BAUD_DIV - 1) begin
                        baud_cnt <= 16'd0;
                        bit_idx  <= 3'd0;
                        state    <= S_DATA;
                    end else
                        baud_cnt <= baud_cnt + 1'b1;
                end

                S_DATA: begin
                    tx <= shift_reg[bit_idx];
                    if (baud_cnt == BAUD_DIV - 1) begin
                        baud_cnt <= 16'd0;
                        if (bit_idx == 3'd7)
                            state <= S_STOP;
                        else
                            bit_idx <= bit_idx + 1'b1;
                    end else
                        baud_cnt <= baud_cnt + 1'b1;
                end

                S_STOP: begin
                    tx <= 1'b1;             // stop bit
                    if (baud_cnt == BAUD_DIV - 1) begin
                        baud_cnt <= 16'd0;
                        tx_busy  <= 1'b0;
                        state    <= S_IDLE;
                    end else
                        baud_cnt <= baud_cnt + 1'b1;
                end

                default: state <= S_IDLE;
            endcase
        end
    end

endmodule
