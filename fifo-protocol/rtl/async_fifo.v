// ============================================================================
// async_fifo.v
// 32-bit wide, 256-deep Asynchronous (Dual-Clock) FIFO
// Gray-code pointers + 2-flop synchronizers for CDC-safe full/empty generation
// ============================================================================
`timescale 1ns / 1ps

module async_fifo #(
    parameter DATA_WIDTH = 32,
    parameter ADDR_WIDTH = 8              // 2^8 = 256 depth
)(
    // Write side
    input  wire                     wr_clk,
    input  wire                     wr_rst_n,
    input  wire                     wr_en,
    input  wire [DATA_WIDTH-1:0]    wr_data,
    output wire                     full,

    // Read side
    input  wire                     rd_clk,
    input  wire                     rd_rst_n,
    input  wire                     rd_en,
    output wire [DATA_WIDTH-1:0]    rd_data,
    output wire                     empty
);

    localparam DEPTH = (1 << ADDR_WIDTH);

    // ---------------------------------------------------------------
    // All declarations up front (both domains) — deliberately avoids
    // any forward reference, since Icarus versions differ in how
    // strictly they enforce declare-before-use inside always blocks.
    // ---------------------------------------------------------------
    reg [DATA_WIDTH-1:0] mem [0:DEPTH-1];

    // Write domain
    reg  [ADDR_WIDTH:0] wr_bin, wr_bin_next;
    reg  [ADDR_WIDTH:0] wr_gray, wr_gray_next;
    reg  [ADDR_WIDTH:0] rd_gray_sync1, rd_gray_sync2;
    reg                 full_r;

    // Read domain
    reg  [ADDR_WIDTH:0] rd_bin, rd_bin_next;
    reg  [ADDR_WIDTH:0] rd_gray, rd_gray_next;
    reg  [ADDR_WIDTH:0] wr_gray_sync1, wr_gray_sync2;
    reg                 empty_r;

    // IMPORTANT: wr_valid/rd_valid use the REGISTERED full_r/empty_r
    // (value as of the start of this cycle), never a same-cycle
    // recomputation. Using a same-cycle combinational full/empty here
    // would create a zero-delay feedback loop (full -> wr_valid ->
    // wr_gray_next -> full), which is exactly the bug found and fixed
    // during simulation of this design (it caused the fill test to
    // hang instead of completing at exactly DEPTH writes).
    wire wr_valid = wr_en && !full_r;
    wire rd_valid = rd_en && !empty_r;

    assign full  = full_r;
    assign empty = empty_r;
    assign rd_data = mem[rd_bin[ADDR_WIDTH-1:0]];

    // ---------------------------------------------------------------
    // Write-domain sequential logic
    // ---------------------------------------------------------------
    always @(posedge wr_clk or negedge wr_rst_n) begin
        if (!wr_rst_n) begin
            wr_bin  <= {(ADDR_WIDTH+1){1'b0}};
            wr_gray <= {(ADDR_WIDTH+1){1'b0}};
            full_r  <= 1'b0;
        end else begin
            wr_bin  <= wr_bin_next;
            wr_gray <= wr_gray_next;
            full_r  <= (wr_gray_next == {~rd_gray_sync2[ADDR_WIDTH:ADDR_WIDTH-1],
                                           rd_gray_sync2[ADDR_WIDTH-2:0]});
        end
    end

    always @(*) begin
        wr_bin_next  = wr_bin + (wr_valid ? 1'b1 : 1'b0);
        wr_gray_next = (wr_bin_next >> 1) ^ wr_bin_next;   // binary -> gray
    end

    always @(posedge wr_clk) begin
        if (wr_valid) mem[wr_bin[ADDR_WIDTH-1:0]] <= wr_data;
    end

    // 2-flop synchronizer: read gray pointer into write clock domain
    always @(posedge wr_clk or negedge wr_rst_n) begin
        if (!wr_rst_n) begin
            rd_gray_sync1 <= {(ADDR_WIDTH+1){1'b0}};
            rd_gray_sync2 <= {(ADDR_WIDTH+1){1'b0}};
        end else begin
            rd_gray_sync1 <= rd_gray;
            rd_gray_sync2 <= rd_gray_sync1;
        end
    end

    // ---------------------------------------------------------------
    // Read-domain sequential logic
    // ---------------------------------------------------------------
    always @(posedge rd_clk or negedge rd_rst_n) begin
        if (!rd_rst_n) begin
            rd_bin  <= {(ADDR_WIDTH+1){1'b0}};
            rd_gray <= {(ADDR_WIDTH+1){1'b0}};
            empty_r <= 1'b1;
        end else begin
            rd_bin  <= rd_bin_next;
            rd_gray <= rd_gray_next;
            empty_r <= (rd_gray_next == wr_gray_sync2);
        end
    end

    always @(*) begin
        rd_bin_next  = rd_bin + (rd_valid ? 1'b1 : 1'b0);
        rd_gray_next = (rd_bin_next >> 1) ^ rd_bin_next;
    end

    // 2-flop synchronizer: write gray pointer into read clock domain
    always @(posedge rd_clk or negedge rd_rst_n) begin
        if (!rd_rst_n) begin
            wr_gray_sync1 <= {(ADDR_WIDTH+1){1'b0}};
            wr_gray_sync2 <= {(ADDR_WIDTH+1){1'b0}};
        end else begin
            wr_gray_sync1 <= wr_gray;
            wr_gray_sync2 <= wr_gray_sync1;
        end
    end

endmodule
