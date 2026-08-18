// ============================================================================
// tb_fifo_uart_bridge.v
// System-level test: pushes bytes into the FIFO's write side (fast core
// clock), lets the bridge drain them through the UART transmitter, and
// decodes the serial output with a uart_rx (looped back) to verify every
// byte arrives correctly and in order. Exercises the full chain: async
// FIFO CDC -> drain FSM -> UART framing -> UART decode.
// ============================================================================
`timescale 1ns / 1ps

module tb_fifo_uart_bridge;

    localparam CLK_FREQ  = 1_000_000;
    localparam BAUD_RATE = 100_000;

    reg wr_clk = 0;      // fast "core" clock
    reg uart_clk = 0;    // UART-side clock
    reg wr_rst_n = 0;
    reg uart_rst_n = 0;

    reg       wr_en = 0;
    reg [7:0] wr_data = 0;
    wire      fifo_full;
    wire      tx_line;

    fifo_uart_tx_bridge #(.CLK_FREQ(CLK_FREQ), .BAUD_RATE(BAUD_RATE)) DUT (
        .wr_clk(wr_clk), .wr_rst_n(wr_rst_n), .wr_en(wr_en), .wr_data(wr_data), .fifo_full(fifo_full),
        .uart_clk(uart_clk), .uart_rst_n(uart_rst_n), .tx_line(tx_line)
    );

    // Decoder: independent uart_rx listening to the bridge's serial output
    wire [7:0] rx_data;
    wire       rx_valid;
    wire       frame_error;
    uart_rx #(.CLK_FREQ(CLK_FREQ), .BAUD_RATE(BAUD_RATE)) DECODER (
        .clk(uart_clk), .rst_n(uart_rst_n),
        .rx(tx_line),
        .rx_data(rx_data), .rx_valid(rx_valid), .frame_error(frame_error)
    );

    always #2  wr_clk   = ~wr_clk;    // faster "core" clock (period 4)
    always #5  uart_clk = ~uart_clk;  // slower UART-side clock (period 10) -- deliberately different, real CDC

    integer errors = 0, sent = 0, recv = 0;
    reg [7:0] expected [0:255];
    integer eh = 0, et = 0;

    task automatic push_byte(input [7:0] data);
        begin
            @(posedge wr_clk);
            while (fifo_full) @(posedge wr_clk);
            wr_en   = 1;
            wr_data = data;
            @(posedge wr_clk);
            wr_en = 0;
            expected[et] = data;
            et = et + 1;
            sent = sent + 1;
        end
    endtask

    always @(posedge uart_clk) begin
        if (rx_valid) begin
            if (rx_data !== expected[eh]) begin
                errors = errors + 1;
                $display("[%0t] MISMATCH: got %02h expected %02h (byte #%0d)",
                          $time, rx_data, expected[eh], recv);
            end
            if (frame_error) begin
                errors = errors + 1;
                $display("[%0t] FRAME ERROR on byte #%0d", $time, recv);
            end
            eh = eh + 1;
            recv = recv + 1;
        end
    end

    integer i;
    initial begin
        wr_rst_n = 0; uart_rst_n = 0;
        repeat (5) @(posedge wr_clk);
        wr_rst_n = 1; uart_rst_n = 1;
        repeat (5) @(posedge uart_clk);

        push_byte(8'h00);
        push_byte(8'hFF);
        for (i = 0; i < 40; i = i + 1)
            push_byte($random);

        wait (recv == sent);
        repeat (50) @(posedge uart_clk);

        if (errors == 0)
            $display("PASS: full system (FIFO CDC -> drain FSM -> UART TX -> UART RX decode) — %0d/%0d bytes correct, no frame errors",
                      recv, sent);
        else
            $display("FAIL: %0d errors out of %0d bytes", errors, sent);

        $finish;
    end

    initial begin
        #2_000_000;
        $display("TIMEOUT");
        $finish;
    end

endmodule
