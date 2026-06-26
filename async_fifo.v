module async_fifo #(
    parameter DATA_WIDTH = 8,
    parameter DEPTH      = 8   // must be power of 2
)(
    // Write port
    input                   clk_wr,
    input                   rst_wr,
    input                   wr_en,
    input  [DATA_WIDTH-1:0] wr_data,
    output                  full,

    // Read port
    input                   clk_rd,
    input                   rst_rd,
    input                   rd_en,
    output [DATA_WIDTH-1:0] rd_data,
    output                  empty
);

    localparam PTR_WIDTH = $clog2(DEPTH);  // address bits
    localparam GPTR_W    = PTR_WIDTH + 1;  // pointer = addr + 1 extra bit

    // ── MEMORY ───────────────────────────────────────────────
    reg [DATA_WIDTH-1:0] mem [0:DEPTH-1];

    // ── POINTERS (binary, in their own domains) ───────────────
    reg [GPTR_W-1:0] wr_ptr;   // in clk_wr domain
    reg [GPTR_W-1:0] rd_ptr;   // in clk_rd domain

    // ── GRAY CODE VERSIONS ────────────────────────────────────
    wire [GPTR_W-1:0] wr_ptr_gray;
    wire [GPTR_W-1:0] rd_ptr_gray;

    assign wr_ptr_gray = wr_ptr ^ (wr_ptr >> 1);
    assign rd_ptr_gray = rd_ptr ^ (rd_ptr >> 1);

    // ── 2-FLOP SYNCHRONIZERS ──────────────────────────────────
    // wr_ptr_gray → into read domain
    reg [GPTR_W-1:0] wr_gray_sync1, wr_gray_sync2;
    always @(posedge clk_rd or posedge rst_rd) begin
        if (rst_rd) begin
            wr_gray_sync1 <= 0;
            wr_gray_sync2 <= 0;
        end else begin
            wr_gray_sync1 <= wr_ptr_gray;
            wr_gray_sync2 <= wr_gray_sync1;
        end
    end

    // rd_ptr_gray → into write domain
    reg [GPTR_W-1:0] rd_gray_sync1, rd_gray_sync2;
    always @(posedge clk_wr or posedge rst_wr) begin
        if (rst_wr) begin
            rd_gray_sync1 <= 0;
            rd_gray_sync2 <= 0;
        end else begin
            rd_gray_sync1 <= rd_ptr_gray;
            rd_gray_sync2 <= rd_gray_sync1;
        end
    end

    // ── WRITE LOGIC (clk_wr domain) ──────────────────────────
    always @(posedge clk_wr or posedge rst_wr) begin
        if (rst_wr)
            wr_ptr <= 0;
        else if (wr_en && !full) begin
            mem[wr_ptr[PTR_WIDTH-1:0]] <= wr_data;
            wr_ptr <= wr_ptr + 1;
        end
    end

    // ── READ LOGIC (clk_rd domain) ───────────────────────────
    always @(posedge clk_rd or posedge rst_rd) begin
        if (rst_rd)
            rd_ptr <= 0;
        else if (rd_en && !empty)
            rd_ptr <= rd_ptr + 1;
    end

    // ── FULL FLAG (in write domain) ───────────────────────────
    // Full when wr_ptr is exactly one lap ahead of rd_ptr
    // In Gray code: MSB and MSB-1 differ, rest are equal
    assign full = (wr_ptr_gray == {~rd_gray_sync2[GPTR_W-1],
                                   ~rd_gray_sync2[GPTR_W-2],
                                    rd_gray_sync2[GPTR_W-3:0]});

    // ── EMPTY FLAG (in read domain) ───────────────────────────
    // Empty when both pointers are identical in Gray code
    assign empty = (rd_ptr_gray == wr_gray_sync2);

    // ── READ DATA (combinational) ─────────────────────────────
    assign rd_data = mem[rd_ptr[PTR_WIDTH-1:0]];

endmodule
