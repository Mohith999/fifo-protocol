// ============================================================================
// tb_uart.v
// Loopback testbench: uart_tx's serial output wired directly to uart_rx's
// serial input. Sends a sequence of bytes (including edge values 0x00 and
// 0xFF) and checks every received byte matches what was sent, with no
// framing errors, using small clock/baud values scaled down for fast
// simulation (same ratio behavior as real CLK_FREQ/BAUD_RATE values).
// ============================================================================
`timescale 1ns / 1ps

module tb_uart;

    localparam CLK_FREQ  = 1_000_000;   // scaled down for simulation speed
    localparam BAUD_RATE = 100_000;     // 10 clocks/bit — small but exercises the same FSM logic

    reg clk = 0;
    reg rst_n = 0;

    reg        tx_start = 0;
    reg  [7:0] tx_data  = 0;
    wire       tx_line;
    wire       tx_busy;

    wire [7:0] rx_data;
    wire       rx_valid;
    wire       frame_error;

    uart_tx #(.CLK_FREQ(CLK_FREQ), .BAUD_RATE(BAUD_RATE)) TX (
        .clk(clk), .rst_n(rst_n),
        .tx_start(tx_start), .tx_data(tx_data),
        .tx(tx_line), .tx_busy(tx_busy)
    );

    uart_rx #(.CLK_FREQ(CLK_FREQ), .BAUD_RATE(BAUD_RATE)) RX (
        .clk(clk), .rst_n(rst_n),
        .rx(tx_line),                 // loopback: TX output directly drives RX input
        .rx_data(rx_data), .rx_valid(rx_valid), .frame_error(frame_error)
    );

    always #5 clk = ~clk;   // 1MHz-equivalent clock period in sim units

    integer errors = 0;
    integer sent_count = 0;
    integer recv_count = 0;
    reg [7:0] expected_queue [0:255];
    integer exp_head = 0, exp_tail = 0;

    task automatic send_byte(input [7:0] data);
        begin
            @(posedge clk);
            while (tx_busy) @(posedge clk);
            tx_data  = data;
            tx_start = 1;
            @(posedge clk);
            tx_start = 0;
            expected_queue[exp_tail] = data;
            exp_tail = exp_tail + 1;
            sent_count = sent_count + 1;
        end
    endtask

    // Monitor: whenever rx_valid pulses, check against expected queue
    always @(posedge clk) begin
        if (rx_valid) begin
            if (rx_data !== expected_queue[exp_head]) begin
                errors = errors + 1;
                $display("[%0t] MISMATCH: got %02h expected %02h (byte #%0d)",
                          $time, rx_data, expected_queue[exp_head], recv_count);
            end
            if (frame_error) begin
                errors = errors + 1;
                $display("[%0t] FRAME ERROR on byte #%0d", $time, recv_count);
            end
            exp_head   = exp_head + 1;
            recv_count = recv_count + 1;
        end
    end

    integer i;
    initial begin
        $dumpfile("uart_wave.vcd");
        $dumpvars(0, tb_uart);

        rst_n = 0;
        repeat (5) @(posedge clk);
        rst_n = 1;
        repeat (5) @(posedge clk);

        // Edge-value bytes first: all-zeros and all-ones
        send_byte(8'h00);
        send_byte(8'hFF);

        // Randomized byte stream, sent back-to-back (stresses IDLE->START
        // re-entry timing, not just isolated single transmissions)
        for (i = 0; i < 50; i = i + 1)
            send_byte($random);

        // Wait for the last byte to fully drain through TX+RX before checking
        wait (recv_count == sent_count);
        repeat (20) @(posedge clk);

        if (errors == 0)
            $display("PASS: %0d/%0d bytes round-tripped correctly, no frame errors",
                      recv_count, sent_count);
        else
            $display("FAIL: %0d errors out of %0d bytes", errors, sent_count);

        $finish;
    end

    initial begin
        #500_000;
        $display("TIMEOUT");
        $finish;
    end

endmodule
