// SPDX-License-Identifier: CERN-OHL-P-2.0
// FreeJESD — JESD204B Open-Source IP Core
//
// Testbench: tb_stpl
// Implements: instructions/06-BUILD-ROADMAP.md Milestone 7 unit test for
// rtl/common/stpl_gen.sv / stpl_checker.sv. Three scenarios, matching the
// self-synchronizing design stpl_checker.sv's header describes:
//   1. Tight grabs (every cycle): checker locks almost immediately and
//      stays locked, no errors.
//   2. Variable/large gaps between grabs (including gaps far bigger than
//      any single-step advance): checker still locks every time within its
//      bounded resync search — this is the property that actually matters
//      for real use (arbitrary, timing-dependent grab cadence).
//   3. A deliberately corrupted sample: error_o must pulse and locked_o
//      must drop, then the very next correct grab must re-lock — proving
//      the checker recovers rather than staying stuck after one bad symbol.

`timescale 1ns/1ps

module tb_stpl;

    integer error_count = 0;
    `TB_WATCHDOG(4000000)

    localparam int NP = 4;
    localparam logic [31:0] SEED = 32'hACE1ACE1;

    logic clk = 1'b0;
    always #5 clk = ~clk;

    logic rst_n, gen_enable_i;
    logic [NP*8-1:0] gen_data_o;

    stpl_gen #(.NP(NP), .SEED(SEED)) u_gen (
        .clk(clk), .rst_n(rst_n), .enable_i(gen_enable_i), .data_o(gen_data_o)
    );

    logic chk_valid_i;
    logic [NP*8-1:0] chk_data_i;
    logic chk_locked_o, chk_error_o;

    stpl_checker #(.NP(NP), .SEED(SEED), .MAX_RESYNC_STEPS(4096)) u_chk (
        .clk(clk), .rst_n(rst_n),
        .valid_i(chk_valid_i), .data_i(chk_data_i),
        .locked_o(chk_locked_o), .error_o(chk_error_o)
    );

    integer i, gap;
    integer errors_seen;

    task automatic grab_now();
        chk_data_i  <= gen_data_o;
        chk_valid_i <= 1'b1;
        @(posedge clk);
        #1;
        chk_valid_i <= 1'b0;
    endtask

    task automatic idle_cycles(input int n);
        integer k;
        for (k = 0; k < n; k = k + 1) begin
            chk_valid_i <= 1'b0;
            @(posedge clk);
            #1;
        end
    endtask

    initial begin
        rst_n = 1'b0;
        gen_enable_i = 1'b0;
        chk_valid_i = 1'b0;
        chk_data_i  = '0;
        errors_seen = 0;
        repeat (3) @(posedge clk);
        rst_n <= 1'b1;
        #1;
        gen_enable_i <= 1'b1;

        // Let stpl_gen.sv's output window fill with real LFSR content before
        // the first grab — data_o is a shift register reset to all zeros, so
        // grabbing before NP*8 cycles have passed would hand the checker a
        // still-zero-padded value it can never actually reach via its search
        // (an all-zero window generally isn't reachable at all from a
        // maximal-length LFSR's cycle). This is a testbench bootstrap
        // concern, not something stpl_checker.sv itself needs to solve.
        repeat (NP*8 + 8) @(posedge clk);
        #1;

        // --- scenario 1: tight grabs, every cycle ---
        for (i = 0; i < 300; i = i + 1) begin
            grab_now();
            `CHECK(chk_error_o === 1'b0, "scenario 1: unexpected error_o on a clean, tightly-grabbed stream")
        end
        `CHECK(chk_locked_o === 1'b1, "scenario 1: checker must be locked after 300 clean tight grabs")

        // --- scenario 2: variable/large gaps between grabs ---
        for (i = 0; i < 40; i = i + 1) begin
            gap = (i * 37 + 5) % 500; // pseudo-varied, deterministic gap sizes 0..499
            idle_cycles(gap);
            grab_now();
            `CHECK(chk_error_o === 1'b0, "scenario 2: unexpected error_o despite a gap within the resync bound")
        end
        `CHECK(chk_locked_o === 1'b1, "scenario 2: checker must be locked after a run of variable-gap grabs")

        // --- scenario 3: a deliberately corrupted sample, then recovery ---
        idle_cycles(3);
        chk_data_i  <= gen_data_o ^ {(NP*8){1'b1}}; // guaranteed wrong (bitwise inverse)
        chk_valid_i <= 1'b1;
        @(posedge clk);
        #1;
        chk_valid_i <= 1'b0;
        `CHECK(chk_error_o === 1'b1, "scenario 3: error_o must pulse on a deliberately corrupted sample")
        `CHECK(chk_locked_o === 1'b0, "scenario 3: locked_o must drop after a failed search")

        idle_cycles(2);
        grab_now();
        `CHECK(chk_error_o === 1'b0, "scenario 3: the next correct grab must not itself report an error")
        `CHECK(chk_locked_o === 1'b1, "scenario 3: checker must re-lock on the next correct grab")

        // a few more clean grabs to confirm steady-state recovery, not just a one-off re-lock
        for (i = 0; i < 20; i = i + 1) begin
            grab_now();
            `CHECK(chk_error_o === 1'b0, "scenario 3: unexpected error_o after recovering lock")
        end
        `CHECK(chk_locked_o === 1'b1, "scenario 3: checker must remain locked after recovery")

        `TB_FINISH("tb_stpl")
    end

endmodule
