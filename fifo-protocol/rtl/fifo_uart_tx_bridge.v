// ============================================================================
// fifo_uart_tx_bridge.v
// Integrates the async dual-clock FIFO with uart_tx: the system side pushes
// bytes into the FIFO (wr_clk domain, e.g. a fast core clock); this bridge
// drains the FIFO one byte at a time into the UART transmitter whenever the
// FIFO has data and the UART isn't busy. This is the standard real-world
// pattern for buffering data into a UART peripheral running at a much
// slower, independent baud-rate-derived clock.
// ============================================================================
`timescale 1ns / 1ps

module fifo_uart_tx_bridge #(
    parameter CLK_FREQ  = 1_000_000,
    parameter BAUD_RATE = 100_000,
    parameter FIFO_ADDR_WIDTH = 4        // depth 16, plenty for a byte-stream bridge
)(
    // System (write) side — fast core clock domain
    input  wire       wr_clk,
    input  wire       wr_rst_n,
    input  wire       wr_en,
    input  wire [7:0] wr_data,
    output wire        fifo_full,

    // UART (read/output) side — baud-rate clock domain
    input  wire       uart_clk,
    input  wire       uart_rst_n,
    output wire         tx_line
);

    wire        fifo_empty;
    wire [7:0]  fifo_rd_data;
    reg         fifo_rd_en;

    wire        tx_busy;
    reg         tx_start;
    reg  [7:0]  tx_data_reg;

    async_fifo #(.DATA_WIDTH(8), .ADDR_WIDTH(FIFO_ADDR_WIDTH)) u_fifo (
        .wr_clk(wr_clk), .wr_rst_n(wr_rst_n), .wr_en(wr_en), .wr_data(wr_data), .full(fifo_full),
        .rd_clk(uart_clk), .rd_rst_n(uart_rst_n), .rd_en(fifo_rd_en), .rd_data(fifo_rd_data), .empty(fifo_empty)
    );

    uart_tx #(.CLK_FREQ(CLK_FREQ), .BAUD_RATE(BAUD_RATE)) u_uart_tx (
        .clk(uart_clk), .rst_n(uart_rst_n),
        .tx_start(tx_start), .tx_data(tx_data_reg),
        .tx(tx_line), .tx_busy(tx_busy)
    );

    // Drain FSM: WAIT for data+idle UART -> ISSUE one-cycle rd_en (captures
    // the byte at this same edge, since fifo_rd_data reflects the PRE-edge
    // read pointer at the moment this always block evaluates — standard
    // synchronous-logic semantics) -> START pulses tx_start for the
    // captured byte -> WAIT_ACK loops until tx_busy is actually observed
    // high, confirming uart_tx has registered the start pulse, before
    // returning to WAIT. Without this handshake wait, the bridge can issue
    // a second tx_start before uart_tx (whose tx_busy itself only updates
    // one cycle after tx_start, being a registered signal) has reacted to
    // the first — uart_tx only accepts tx_start while idle, so the
    // overlapping pulse gets silently dropped. This was found and fixed
    // during simulation: bytes were progressively going missing under
    // back-to-back transmission exactly because of this race.
    localparam S_WAIT = 2'd0, S_ISSUE = 2'd1, S_START = 2'd2, S_WAIT_ACK = 2'd3;
    reg [1:0] state;

    always @(posedge uart_clk or negedge uart_rst_n) begin
        if (!uart_rst_n) begin
            state       <= S_WAIT;
            fifo_rd_en  <= 1'b0;
            tx_start    <= 1'b0;
            tx_data_reg <= 8'd0;
        end else begin
            fifo_rd_en <= 1'b0;   // defaults each cycle
            tx_start   <= 1'b0;

            case (state)
                S_WAIT: begin
                    if (!fifo_empty && !tx_busy) begin
                        fifo_rd_en <= 1'b1;
                        state      <= S_ISSUE;
                    end
                end
                S_ISSUE: begin
                    tx_data_reg <= fifo_rd_data;   // captured at this edge, pre-advance value
                    state       <= S_START;
                end
                S_START: begin
                    tx_start <= 1'b1;
                    state    <= S_WAIT_ACK;
                end
                S_WAIT_ACK: begin
                    if (tx_busy)
                        state <= S_WAIT;   // handshake confirmed, safe to return
                    // else stay here — keep waiting for uart_tx to register the start
                end
                default: state <= S_WAIT;
            endcase
        end
    end

endmodule
