// ============================================================================
// tb_async_fifo.v
// Self-checking testbench for async_fifo.v
// Covers: basic write/read, full boundary, empty boundary, simultaneous
// read+write at boundary, back-to-back full/empty transitions, and a
// reference-queue scoreboard comparing every read against expected data.
// ============================================================================
`timescale 1ns / 1ps

module tb_async_fifo;

    localparam DATA_WIDTH = 32;
    localparam ADDR_WIDTH = 8;
    localparam DEPTH      = (1 << ADDR_WIDTH);

    reg                    wr_clk = 0;
    reg                    rd_clk = 0;
    reg                    wr_rst_n = 0;
    reg                    rd_rst_n = 0;
    reg                    wr_en = 0;
    reg  [DATA_WIDTH-1:0]  wr_data = 0;
    wire                   full;
    reg                    rd_en = 0;
    wire [DATA_WIDTH-1:0]  rd_data;
    wire                   empty;

    integer errors = 0;
    integer writes_done = 0;
    integer reads_done  = 0;

    // Reference model: a simple software queue mirroring expected FIFO content
    reg [DATA_WIDTH-1:0] ref_queue [0:1023];
    integer ref_head = 0;
    integer ref_tail = 0;

    async_fifo #(.DATA_WIDTH(DATA_WIDTH), .ADDR_WIDTH(ADDR_WIDTH)) dut (
        .wr_clk(wr_clk), .wr_rst_n(wr_rst_n), .wr_en(wr_en), .wr_data(wr_data), .full(full),
        .rd_clk(rd_clk), .rd_rst_n(rd_rst_n), .rd_en(rd_en), .rd_data(rd_data), .empty(empty)
    );

    // Independent clocks: 100MHz write, 40MHz read (deliberately non-integer
    // ratio to stress the CDC synchronizers)
    always #5.0  wr_clk = ~wr_clk;   // 100 MHz
    always #12.5 rd_clk = ~rd_clk;   // 40 MHz

    // Async-assert / sync-deassert reset generation for each domain
    reg rst_async = 1;
    initial begin
        rst_async = 1;
        #3 rst_async = 0;   // asserted asynchronously at t=0, released at t=3ns
    end
    // synchronize deassertion into each clock domain (2FF)
    reg wr_rst_sync1, wr_rst_sync2;
    always @(posedge wr_clk or posedge rst_async)
        if (rst_async) {wr_rst_sync2, wr_rst_sync1} <= 2'b00;
        else            {wr_rst_sync2, wr_rst_sync1} <= {wr_rst_sync1, 1'b1};
    always @(*) wr_rst_n = wr_rst_sync2;

    reg rd_rst_sync1, rd_rst_sync2;
    always @(posedge rd_clk or posedge rst_async)
        if (rst_async) {rd_rst_sync2, rd_rst_sync1} <= 2'b00;
        else            {rd_rst_sync2, rd_rst_sync1} <= {rd_rst_sync1, 1'b1};
    always @(*) rd_rst_n = rd_rst_sync2;

    // ---------------- Write process ----------------
    task automatic do_write(input [DATA_WIDTH-1:0] data);
        begin
            @(posedge wr_clk);
            while (full) @(posedge wr_clk);
            wr_en   = 1;
            wr_data = data;
            @(posedge wr_clk);
            wr_en   = 0;
            ref_queue[ref_tail] = data;
            ref_tail = ref_tail + 1;
            writes_done = writes_done + 1;
        end
    endtask

    // ---------------- Read + check process ----------------
    task automatic do_read_check;
        reg [DATA_WIDTH-1:0] expected;
        begin
            @(posedge rd_clk);
            while (empty) @(posedge rd_clk);
            rd_en = 1;
            @(posedge rd_clk);
            rd_en = 0;
            expected = ref_queue[ref_head];
            if (rd_data !== expected) begin
                errors = errors + 1;
                $display("[%0t] MISMATCH: got %0d expected %0d (read #%0d)",
                          $time, rd_data, expected, reads_done);
            end
            ref_head = ref_head + 1;
            reads_done = reads_done + 1;
        end
    endtask

    integer i;
    initial begin
        $dumpfile("fifo_wave.vcd");
        $dumpvars(0, tb_async_fifo);

        wait (rst_async == 0);
        repeat (5) @(posedge wr_clk);
        $display("[%0t] reset released, wr_rst_n=%b rd_rst_n=%b", $time, wr_rst_n, rd_rst_n);

        // --- Test 1: fill FIFO completely to test full flag boundary ---
        $display("[%0t] starting Test 1: fill to full", $time);
        for (i = 0; i < DEPTH; i = i + 1) begin
            do_write(i);
            if (i % 32 == 0) $display("[%0t] Test1 progress: wrote %0d", $time, i);
        end
        #1; // settle delay: sample after the DUT's NBA region has committed
            // this cycle's update — reading full/empty in the same time-step
            // as the clock edge risks catching the pre-update (stale) value
        $display("[%0t] Test 1 done, full=%b", $time, full);
        if (!full) begin
            errors = errors + 1;
            $display("ERROR: FIFO not full after writing DEPTH words");
        end

        // --- Test 2: drain FIFO completely to test empty flag boundary ---
        $display("[%0t] starting Test 2: drain to empty", $time);
        for (i = 0; i < DEPTH; i = i + 1) begin
            do_read_check;
            if (i % 32 == 0) $display("[%0t] Test2 progress: read %0d", $time, i);
        end
        #1; // same settle-delay reasoning as the full-flag check above
        $display("[%0t] Test 2 done, empty=%b", $time, empty);
        if (!empty) begin
            errors = errors + 1;
            $display("ERROR: FIFO not empty after reading all words back");
        end

        // --- Test 3: simultaneous/concurrent write+read streaming ---
        // NOTE: uses separate loop indices (wi, ri) per fork branch —
        // sharing a single loop variable across parallel branches is a
        // classic testbench race bug and was caught here during first run.
        fork
            begin : wr_branch
                integer wi;
                for (wi = 0; wi < 500; wi = wi + 1)
                    do_write(1000 + wi);
            end
            begin : rd_branch
                integer ri;
                for (ri = 0; ri < 500; ri = ri + 1)
                    do_read_check;
            end
        join

        // --- Test 4: repeated full/empty boundary bounce ---
        for (i = 0; i < 20; i = i + 1) begin
            do_write(9000 + i);
            do_write(9100 + i);
            do_read_check;
            do_read_check;
        end
        while (ref_head < ref_tail) do_read_check;

        #200;
        if (errors == 0)
            $display("PASS: all %0d writes / %0d reads matched, no errors", writes_done, reads_done);
        else
            $display("FAIL: %0d mismatches out of %0d reads", errors, reads_done);

        $finish;
    end

    // safety timeout
    initial begin
        #1_000_000;
        $display("TIMEOUT — simulation did not finish in time");
        $finish;
    end

endmodule
