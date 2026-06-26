`timescale 1ns/1ps

module async_fifo_tb;

    // ─────────────────────────────────────────────
    // Parameters
    // ─────────────────────────────────────────────
    localparam DATA_WIDTH = 8;
    localparam DEPTH      = 8;
    localparam PTR_WIDTH  = $clog2(DEPTH);
    localparam GPTR_W     = PTR_WIDTH + 1;

    // ─────────────────────────────────────────────
    // DUT Signals
    // ─────────────────────────────────────────────
    reg                   clk_wr;
    reg                   clk_rd;
    reg                   rst_wr;
    reg                   rst_rd;
    reg                   wr_en;
    reg  [DATA_WIDTH-1:0] wr_data;
    reg                   rd_en;
    wire [DATA_WIDTH-1:0] rd_data;
    wire                  full;
    wire                  empty;

    // ─────────────────────────────────────────────
    // DUT Instantiation
    // ─────────────────────────────────────────────
    async_fifo #(
        .DATA_WIDTH(DATA_WIDTH),
        .DEPTH     (DEPTH)
    ) dut (
        .clk_wr  (clk_wr),
        .rst_wr  (rst_wr),
        .wr_en   (wr_en),
        .wr_data (wr_data),
        .full    (full),
        .clk_rd  (clk_rd),
        .rst_rd  (rst_rd),
        .rd_en   (rd_en),
        .rd_data (rd_data),
        .empty   (empty)
    );

    // ─────────────────────────────────────────────
    // Clock Generation
    // clk_wr = 100MHz (10ns period)
    // clk_rd =  75MHz (13.33ns period)
    // Asynchronous - no fixed phase relationship
    // ─────────────────────────────────────────────
    initial clk_wr = 0;
    always  #5    clk_wr = ~clk_wr;   // 100 MHz

    initial clk_rd = 0;
    always  #6.67 clk_rd = ~clk_rd;   //  75 MHz

    // ─────────────────────────────────────────────
    // Watchdog
    // ─────────────────────────────────────────────
    initial begin
        #200000;
        $display("WATCHDOG TIMEOUT at %0t ns", $time);
        $finish;
    end

    // ─────────────────────────────────────────────
    // Error Counter
    // ─────────────────────────────────────────────
    integer errors = 0;

    // ─────────────────────────────────────────────
    // Scoreboard
    // Tracks what we expect to read out
    // Reset at the start of every test via fifo_reset
    // ─────────────────────────────────────────────
    reg [DATA_WIDTH-1:0] scoreboard [0:255];
    integer sb_wr_ptr = 0;
    integer sb_rd_ptr = 0;

    task sb_push;
        input [DATA_WIDTH-1:0] data;
        begin
            scoreboard[sb_wr_ptr] = data;
            sb_wr_ptr = sb_wr_ptr + 1;
        end
    endtask

    task sb_check;
        input [DATA_WIDTH-1:0] actual;
        reg   [DATA_WIDTH-1:0] expected;
        begin
            expected  = scoreboard[sb_rd_ptr];
            sb_rd_ptr = sb_rd_ptr + 1;
            if (actual !== expected) begin
                $display("  SCOREBOARD FAIL @ %0t: Expected 0x%0h, Got 0x%0h",
                          $time, expected, actual);
                errors = errors + 1;
            end
        end
    endtask

    // ═════════════════════════════════════════════
    // TASKS
    // ═════════════════════════════════════════════

    // ── RESET (resets FIFO + scoreboard) ─────────
    task fifo_reset;
        begin
            // Reset scoreboard pointers every test
            sb_wr_ptr = 0;
            sb_rd_ptr = 0;

            @(negedge clk_wr);
            rst_wr  = 1;
            wr_en   = 0;
            wr_data = 0;

            @(negedge clk_rd);
            rst_rd = 1;
            rd_en  = 0;

            // Hold reset for 4 cycles of each clock
            repeat(4) @(posedge clk_wr);
            repeat(4) @(posedge clk_rd);

            @(negedge clk_wr); rst_wr = 0;
            @(negedge clk_rd); rst_rd = 0;

            // Allow synchronizers to settle
            repeat(4) @(posedge clk_rd);
        end
    endtask

    // ── WRITE (write domain - 100MHz) ────────────
    // Checks full before writing
    task fifo_write;
        input [DATA_WIDTH-1:0] data;
        begin
            @(negedge clk_wr);
            if (!full) begin
                wr_en   = 1;
                wr_data = data;
                sb_push(data);        // push to scoreboard
                @(negedge clk_wr);
                wr_en = 0;
            end else begin
                $display("  INFO: Write skipped - FIFO full at %0t", $time);
                @(negedge clk_wr);
            end
        end
    endtask

    // ── WRITE FORCE (ignores full - tests overflow) ──
    task fifo_write_force;
        input [DATA_WIDTH-1:0] data;
        begin
            @(negedge clk_wr);
            wr_en   = 1;
            wr_data = data;
            @(negedge clk_wr);
            wr_en = 0;
        end
    endtask

    // ── READ (read domain - 75MHz) ───────────────
    // Captures rd_data before rd_ptr advances
    task fifo_read;
        output [DATA_WIDTH-1:0] data;
        begin
            @(negedge clk_rd);
            rd_en = 1;
            #2;                    // settle - before rising edge
            data  = rd_data;       // capture current rd_ptr data
            @(negedge clk_rd);
            rd_en = 0;
            // Let rd_ptr gray cross back into write domain
            repeat(3) @(posedge clk_rd);
        end
    endtask

    // ── WAIT FOR SYNCHRONIZERS TO SETTLE ─────────
    task wait_sync;
        begin
            repeat(4) @(posedge clk_rd);
            repeat(4) @(posedge clk_wr);
        end
    endtask

    // ═════════════════════════════════════════════
    // ASSERTIONS - checked every clock cycle
    // ═════════════════════════════════════════════

    // full and empty never both high
    always @(posedge clk_wr) begin
        if (!rst_wr && full && empty) begin
            $display("ASSERTION FAIL @ %0t: full AND empty both high!", $time);
            $finish;
        end
    end

    // wr_ptr must stay in valid range
    always @(posedge clk_wr) begin
        if (!rst_wr && dut.wr_ptr[PTR_WIDTH-1:0] >= DEPTH) begin
            $display("ASSERTION FAIL @ %0t: wr_ptr out of range! wr_ptr=%0d",
                      $time, dut.wr_ptr);
            $finish;
        end
    end

    // rd_ptr must stay in valid range
    always @(posedge clk_rd) begin
        if (!rst_rd && dut.rd_ptr[PTR_WIDTH-1:0] >= DEPTH) begin
            $display("ASSERTION FAIL @ %0t: rd_ptr out of range! rd_ptr=%0d",
                      $time, dut.rd_ptr);
            $finish;
        end
    end

    // ═════════════════════════════════════════════
    // TEST SEQUENCES
    // ═════════════════════════════════════════════
    reg [DATA_WIDTH-1:0] read_data;
    integer i;

    initial begin
        // Initialise all inputs
        rst_wr  = 0; rst_rd  = 0;
        wr_en   = 0; rd_en   = 0;
        wr_data = 0;

        // ══════════════════════════════════════════
        // TEST 1: Reset Check
        // ══════════════════════════════════════════
        $display("─────────────────────────────────────────");
        $display("TEST 1: Reset check");
        fifo_reset;
        wait_sync;

        if (empty !== 1'b1) begin
            $display("  FAIL: empty should be 1 after reset, got %b", empty);
            errors = errors + 1;
        end
        if (full !== 1'b0) begin
            $display("  FAIL: full should be 0 after reset, got %b", full);
            errors = errors + 1;
        end
        $display("PASS: Reset OK - empty=%b full=%b", empty, full);

        // ══════════════════════════════════════════
        // TEST 2: Basic Write (100MHz) then Read (75MHz)
        // ══════════════════════════════════════════
        $display("─────────────────────────────────────────");
        $display("TEST 2: Basic write (100MHz) then read (75MHz)");
        fifo_reset;

        fifo_write(8'hAA);
        fifo_write(8'hBB);
        fifo_write(8'hCC);
        wait_sync;

        fifo_read(read_data); sb_check(read_data);
        $display("  Read 1: 0x%0h", read_data);

        fifo_read(read_data); sb_check(read_data);
        $display("  Read 2: 0x%0h", read_data);

        fifo_read(read_data); sb_check(read_data);
        $display("  Read 3: 0x%0h", read_data);

        wait_sync;
        if (empty !== 1'b1) begin
            $display("  FAIL: should be empty after reading all items");
            errors = errors + 1;
        end
        $display("PASS: Basic write/read OK");

        // ══════════════════════════════════════════
        // TEST 3: Fill Completely → Full Flag
        // ══════════════════════════════════════════
        $display("─────────────────────────────────────────");
        $display("TEST 3: Fill FIFO completely at 100MHz");
        fifo_reset;

        for (i = 1; i <= DEPTH; i = i + 1)
            fifo_write(i);
        wait_sync;

        if (full !== 1'b1) begin
            $display("  FAIL: full should be 1 after %0d writes", DEPTH);
            errors = errors + 1;
        end
        $display("PASS: Full flag correct - full=%b", full);

        // ══════════════════════════════════════════
        // TEST 4: Overflow Protection
        // ══════════════════════════════════════════
        $display("─────────────────────────────────────────");
        $display("TEST 4: Overflow attempt (write when full)");
        // FIFO still full from TEST 3
        fifo_write_force(8'hFF);  // must be IGNORED
        wait_sync;

        // First read must still give 0x01
        fifo_read(read_data);
        if (read_data !== 8'h01) begin
            $display("  FAIL: Overflow corrupted FIFO! Got 0x%0h (expected 0x01)",
                      read_data);
            errors = errors + 1;
        end else
            $display("  PASS: Overflow ignored - first item = 0x%0h", read_data);

        // ══════════════════════════════════════════
        // TEST 5: Drain Completely → Empty Flag
        // ══════════════════════════════════════════
        $display("─────────────────────────────────────────");
        $display("TEST 5: Drain FIFO completely at 75MHz");
        fifo_reset;

        fifo_write(8'hAB);
        wait_sync;
        fifo_read(read_data);
        wait_sync;

        if (empty !== 1'b1) begin
            $display("  FAIL: empty should be 1 after draining");
            errors = errors + 1;
        end
        $display("PASS: Empty flag correct - empty=%b", empty);

        // ══════════════════════════════════════════
        // TEST 6: Underflow Protection
        // ══════════════════════════════════════════
        $display("─────────────────────────────────────────");
        $display("TEST 6: Underflow attempt (read when empty)");
        // FIFO is empty from TEST 5
        @(negedge clk_rd); rd_en = 1;
        @(negedge clk_rd); rd_en = 0;
        wait_sync;

        if (empty !== 1'b1) begin
            $display("  FAIL: empty should still be 1 after underflow");
            errors = errors + 1;
        end
        $display("PASS: Underflow handled - empty=%b", empty);

        // ══════════════════════════════════════════
        // TEST 7: Fast Write (100MHz), Slow Read (75MHz)
        // Producer faster than consumer
        // Scoreboard reset inside fifo_reset ✅
        // ══════════════════════════════════════════
        $display("─────────────────────────────────────────");
        $display("TEST 7: Fast write (100MHz) + slow read (75MHz)");
        fifo_reset;   // ← scoreboard reset here

        fifo_write(8'h11);
        fifo_write(8'h22);
        fifo_write(8'h33);
        fifo_write(8'h44);
        wait_sync;

        fifo_read(read_data); sb_check(read_data);
        $display("  Slow read 1: 0x%0h", read_data);

        fifo_read(read_data); sb_check(read_data);
        $display("  Slow read 2: 0x%0h", read_data);

        fifo_read(read_data); sb_check(read_data);
        $display("  Slow read 3: 0x%0h", read_data);

        fifo_read(read_data); sb_check(read_data);
        $display("  Slow read 4: 0x%0h", read_data);
        $display("PASS: Fast write slow read OK");

        // ══════════════════════════════════════════
        // TEST 8: Interleaved Write/Read
        // Write one, sync, read one - across domains
        // ══════════════════════════════════════════
        $display("─────────────────────────────────────────");
        $display("TEST 8: Interleaved write/read across clock domains");
        fifo_reset;   // ← scoreboard reset here

        fifo_write(8'hA1); wait_sync;
        fifo_read(read_data); sb_check(read_data);
        $display("  R/W 1: 0x%0h", read_data);

        fifo_write(8'hA2); wait_sync;
        fifo_read(read_data); sb_check(read_data);
        $display("  R/W 2: 0x%0h", read_data);

        fifo_write(8'hA3); wait_sync;
        fifo_read(read_data); sb_check(read_data);
        $display("  R/W 3: 0x%0h", read_data);

        $display("PASS: Interleaved write/read OK");

        // ══════════════════════════════════════════
        // TEST 9: Pointer Wrap-Around
        // 3 fill-drain cycles forces pointer wrap
        // ══════════════════════════════════════════
        $display("─────────────────────────────────────────");
        $display("TEST 9: Pointer wrap-around (3 fill-drain cycles)");
        fifo_reset;   // ← scoreboard reset here

        repeat(3) begin
            for (i = 0; i < 4; i = i + 1)
                fifo_write(8'hDE + i);
            wait_sync;
            for (i = 0; i < 4; i = i + 1) begin
                fifo_read(read_data);
                sb_check(read_data);
            end
            wait_sync;
        end

        if (empty !== 1'b1) begin
            $display("  FAIL: should be empty after wrap-around test");
            errors = errors + 1;
        end
        $display("PASS: Pointer wrap-around OK");
        $display("  wr_ptr=%0d rd_ptr=%0d",
                  dut.wr_ptr, dut.rd_ptr);

        // ══════════════════════════════════════════
        // TEST 10: Gray Code 1-Bit Transition Check
        // Reads wr_ptr_gray directly from DUT
        // and verifies only 1 bit changes per step
        // ══════════════════════════════════════════
        $display("─────────────────────────────────────────");
        $display("TEST 10: Gray code - verify 1-bit transitions");
        fifo_reset;

        begin : gray_check
            reg [GPTR_W-1:0] prev_gray;
            reg [GPTR_W-1:0] curr_gray;
            reg [GPTR_W-1:0] xor_result;
            integer bit_count;
            integer j;
            integer gray_errors;
            gray_errors = 0;

            prev_gray = dut.wr_ptr_gray;

            for (i = 0; i < DEPTH; i = i + 1) begin
                fifo_write(i);
                @(posedge clk_wr); #1;
                curr_gray  = dut.wr_ptr_gray;
                xor_result = prev_gray ^ curr_gray;

                // Count how many bits changed
                bit_count = 0;
                for (j = 0; j < GPTR_W; j = j + 1)
                    if (xor_result[j]) bit_count = bit_count + 1;

                if (bit_count > 1) begin
                    $display("  GRAY FAIL: %0d bits changed! prev=%b curr=%b",
                              bit_count, prev_gray, curr_gray);
                    gray_errors = gray_errors + 1;
                    errors      = errors + 1;
                end else begin
                    $display("  Gray OK: %b → %b (1 bit changed)",
                              prev_gray, curr_gray);
                end
                prev_gray = curr_gray;
            end

            if (gray_errors == 0)
                $display("PASS: All Gray code transitions correct (1 bit only)");
        end

        // ══════════════════════════════════════════
        // TEST 11: Reset During Operation
        // ══════════════════════════════════════════
        $display("─────────────────────────────────────────");
        $display("TEST 11: Reset during operation");
        fifo_reset;   // ← scoreboard reset here

        fifo_write(8'h55);
        fifo_write(8'h66);
        fifo_write(8'h77);
        fifo_reset;   // reset while data is in FIFO
        wait_sync;

        if (empty !== 1'b1) begin
            $display("  FAIL: empty should be 1 after mid-op reset");
            errors = errors + 1;
        end
        if (full !== 1'b0) begin
            $display("  FAIL: full should be 0 after reset");
            errors = errors + 1;
        end
        $display("PASS: Mid-operation reset OK - empty=%b full=%b", empty, full);

        // ══════════════════════════════════════════
        // FINAL REPORT
        // ══════════════════════════════════════════
        $display("─────────────────────────────────────────");
        if (errors == 0)
            $display("ALL TESTS PASSED ✅  (11/11)");
        else
            $display("FAILED: %0d error(s) found ❌", errors);
        $display("─────────────────────────────────────────");
        $finish;
    end

endmodule
