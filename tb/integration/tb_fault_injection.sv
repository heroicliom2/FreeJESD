// SPDX-License-Identifier: CERN-OHL-P-2.0
// FreeJESD — JESD204B Open-Source IP Core
//
// Testbench: tb_fault_injection
// Implements: instructions/06-BUILD-ROADMAP.md Milestone 6 /
// instructions/04-VERIFICATION-PLAN.md §5 item 5's three named scenarios.
// Unlike this project's other fault-adjacent checks (link_fsm.sv's own
// MAX_FAULT_CNT re-entry path, ilas_check.sv's checksum/param captures,
// elastic_buffer.sv's overflow/underflow flags — all already covered by
// their own unit tests in isolation), this test's job is confirming the
// fault *propagates correctly end to end* through the full integrated
// chain, not just that the owning module reports it correctly in a
// hand-crafted unit test.
//
// (a) "drop CGS mid-link, confirm re-sync": doc 04's phrasing is brief:
//     interpreted here as a transient dropout *during initial bring-up*
//     (a burst of non-comma noise interrupting an otherwise-clean CGS
//     run), not a resync request injected after SYNCED — link_fsm.sv's
//     SYNCED state has no content-driven transitions in v0.1 (see its own
//     header), so there is no defined "TX sent /K/ again mid-SYNCED"
//     recovery path to test yet; that's a real gap, flagged here rather
//     than silently assumed away, not exercised by this test. "confirm
//     re-sync" is read as "confirm the link still reaches SYNCED despite
//     the interruption" — the practically meaningful guarantee for a real
//     noisy-startup scenario.
// (b) ILAS config-octet bit flip: confirms the checksum fault propagates
//     through the full chain (not just ilas_check.sv in isolation) and
//     that link_fsm.sv genuinely re-enters CGS rather than SYNCED — then
//     goes one step further than doc 04's literal ask and drives a second,
//     clean CGS/ILAS/user-data pass right after, confirming the *whole
//     recovery loop* (not just "it correctly refuses to sync") actually
//     works: a real link that glitches once and then behaves should still
//     come up cleanly.
// (c) lane skew exceeding elastic_buffer.sv's DEPTH: the RX-side extreme
//     case of Milestone 4's `tb_multilane_skew.sv` — that test proved
//     *recoverable* skew (absorbed by ELASTIC_DEPTH, deskew still
//     succeeds); this one proves the *unrecoverable* case reports a
//     defined fault (overflow_o) instead of silently corrupting or
//     misattributing data. Lane 1 simply never sends anything for the
//     whole test (infinite skew) — the simplest, most unambiguous way to
//     guarantee lane 0's buffer must eventually overflow while waiting for
//     a partner that never arrives.

`timescale 1ns/1ps

module tb_fault_injection;
    import jesd_pkg::*;

    integer error_count = 0;
    `TB_WATCHDOG(8000000)

    localparam int DW = 4;
    localparam int F_CFG = 8, K_CFG = 32, N_CFG = 16, NP_CFG = 16, S_CFG = 1, M_CFG = 2;
    localparam bit SCR_CFG = 1'b1;
    localparam int CS_CFG = 0;
    localparam bit HD_CFG = 1'b0;
    localparam int CF_CFG = 0;
    localparam logic [7:0] DID_CFG = 8'hA5, BID_CFG = 8'h03;
    localparam int USER_MF_CFG = 2;

    logic clk = 1'b0;
    always #5 clk = ~clk;

    // =====================================================================
    // (a) CGS interruption during bring-up — confirm eventual SYNCED
    // =====================================================================
    localparam int CGS_LEN_A = 32; // longer than usual, room for an interruption either side

    jesd_golden_model #(
        .L(1), .F(F_CFG), .K(K_CFG), .M(M_CFG), .N(N_CFG), .NP(NP_CFG), .S(S_CFG),
        .SCR(SCR_CFG), .CS(CS_CFG), .HD(HD_CFG), .CF(CF_CFG),
        .DID(DID_CFG), .BID(BID_CFG), .LID(8'h00),
        .CGS_LEN(CGS_LEN_A), .USER_MULTIFRAMES(USER_MF_CFG)
    ) u_gm_a ();

    logic       a_rst_n, a_valid_i, a_is_k_i;
    logic [7:0] a_data_i;
    link_state_t a_state_o;
    logic [1:0] a_mf_index_o;
    logic a_sync_n_o, a_lane_ready_o;
    logic a_cfg_valid_o, a_checksum_err_o, a_param_mismatch_o;
    logic [111:0] a_cfg_octets_o;
    logic [DW*8-1:0] a_rd_data_o;
    logic a_rd_valid_o;
    logic [$clog2(8):0] a_level_o;
    logic a_overflow_o, a_underflow_o;
    logic a_descr_valid_o;
    logic [DW*8-1:0] a_descr_data_o;
    logic [DW-1:0]   a_descr_ctrl_o;

    datapath_rx #(
        .DW_OCTETS(DW),
        .L_EXP(1), .F_EXP(F_CFG), .K_EXP(K_CFG), .M_EXP(M_CFG), .N_EXP(N_CFG), .NP_EXP(NP_CFG), .S_EXP(S_CFG),
        .SCR_EXP(SCR_CFG), .CS_EXP(CS_CFG), .HD_EXP(HD_CFG), .CF_EXP(CF_CFG),
        .ELASTIC_DEPTH(8)
    ) u_dut_a (
        .clk(clk), .rst_n(a_rst_n),
        .valid_i(a_valid_i), .data_i(a_data_i), .is_k_i(a_is_k_i),
        .ilas_check_en_i(1'b1), .release_i(a_lane_ready_o && (a_level_o > 0)),
        .state_o(a_state_o), .mf_index_o(a_mf_index_o), .sync_n_o(a_sync_n_o), .lane_ready_o(a_lane_ready_o),
        .cfg_valid_o(a_cfg_valid_o), .cfg_octets_o(a_cfg_octets_o),
        .checksum_err_o(a_checksum_err_o), .param_mismatch_o(a_param_mismatch_o),
        .rd_data_o(a_rd_data_o), .rd_valid_o(a_rd_valid_o), .level_o(a_level_o),
        .overflow_o(a_overflow_o), .underflow_o(a_underflow_o),
        .descr_valid_o(a_descr_valid_o), .descr_data_o(a_descr_data_o), .descr_ctrl_o(a_descr_ctrl_o)
    );

    integer a_i, a_oi;
    logic [7:0] a_exp_counter;
    logic a_saw_wait_phy, a_saw_cgs, a_saw_ilas, a_saw_synced, a_cfg_valid_seen;
    logic a_done;

    initial begin
        a_rst_n = 1'b0;
        a_valid_i = 1'b0; a_data_i = 8'h00; a_is_k_i = 1'b0;
        a_saw_wait_phy = 1'b0; a_saw_cgs = 1'b0; a_saw_ilas = 1'b0; a_saw_synced = 1'b0;
        a_cfg_valid_seen = 1'b0;
        a_exp_counter = 8'h00;
        a_done = 1'b0;
        repeat (3) @(posedge clk);
        a_rst_n <= 1'b1;
        #1;

        u_gm_a.generate_stream();
        // Interrupt the CGS run with 4 octets of non-comma noise, well clear
        // of both ends (plenty of clean commas before and after).
        for (a_i = 10; a_i < 14; a_i = a_i + 1) begin
            u_gm_a.data[a_i] = 8'h00;
            u_gm_a.is_k[a_i] = 1'b0;
        end

        for (a_i = u_gm_a.cgs_start; a_i < u_gm_a.user_end; a_i = a_i + 1) begin
            a_data_i <= u_gm_a.data[a_i];
            a_is_k_i <= u_gm_a.is_k[a_i];
            a_valid_i <= 1'b1;
            @(posedge clk);
            #1;

            case (a_state_o)
                LINK_WAIT_FOR_PHY: a_saw_wait_phy = 1'b1;
                LINK_CGS:          a_saw_cgs      = 1'b1;
                LINK_ILAS:         a_saw_ilas     = 1'b1;
                LINK_SYNCED:       a_saw_synced   = 1'b1;
                default: ;
            endcase

            if (a_cfg_valid_o) begin
                a_cfg_valid_seen = 1'b1;
                `CHECK(a_checksum_err_o === 1'b0, "(a) unexpected ILAS checksum error despite only a CGS-phase interruption")
                `CHECK(a_param_mismatch_o === 1'b0, "(a) unexpected ILAS param mismatch despite only a CGS-phase interruption")
            end
            `CHECK(a_overflow_o === 1'b0, "(a) unexpected elastic_buffer overflow")
            `CHECK(a_underflow_o === 1'b0, "(a) unexpected elastic_buffer underflow")

            if (a_descr_valid_o) begin
                for (a_oi = 0; a_oi < DW; a_oi = a_oi + 1) begin
                    if (!a_descr_ctrl_o[a_oi]) begin
                        `CHECK(((a_descr_data_o >> (8*a_oi)) & 8'hFF) === a_exp_counter,
                               "(a) descrambled payload mismatch after recovering from the CGS interruption")
                        a_exp_counter = a_exp_counter + 8'd1;
                    end
                end
            end
        end
        a_valid_i <= 1'b0;

        `CHECK(a_saw_wait_phy, "(a) FSM must have visited WAIT_FOR_PHY")
        `CHECK(a_saw_cgs, "(a) FSM must have visited CGS")
        `CHECK(a_saw_ilas, "(a) FSM must have visited ILAS")
        `CHECK(a_saw_synced, "(a) FSM must still reach SYNCED despite the mid-CGS interruption")
        `CHECK(a_cfg_valid_seen, "(a) ilas_check must still report a valid capture")

        a_done = 1'b1;
    end

    // =====================================================================
    // (b) ILAS config-octet bit flip — confirm fault detected, no false
    // SYNCED, then confirm a clean second pass actually recovers
    // =====================================================================
    localparam int CGS_LEN_B = 16;

    jesd_golden_model #(
        .L(1), .F(F_CFG), .K(K_CFG), .M(M_CFG), .N(N_CFG), .NP(NP_CFG), .S(S_CFG),
        .SCR(SCR_CFG), .CS(CS_CFG), .HD(HD_CFG), .CF(CF_CFG),
        .DID(DID_CFG), .BID(BID_CFG), .LID(8'h00),
        .CGS_LEN(CGS_LEN_B), .USER_MULTIFRAMES(USER_MF_CFG)
    ) u_gm_b ();

    logic       b_rst_n, b_valid_i, b_is_k_i;
    logic [7:0] b_data_i;
    link_state_t b_state_o;
    logic [1:0] b_mf_index_o;
    logic b_sync_n_o, b_lane_ready_o;
    logic b_cfg_valid_o, b_checksum_err_o, b_param_mismatch_o;
    logic [111:0] b_cfg_octets_o;
    logic [DW*8-1:0] b_rd_data_o;
    logic b_rd_valid_o;
    logic [$clog2(8):0] b_level_o;
    logic b_overflow_o, b_underflow_o;
    logic b_descr_valid_o;
    logic [DW*8-1:0] b_descr_data_o;
    logic [DW-1:0]   b_descr_ctrl_o;

    datapath_rx #(
        .DW_OCTETS(DW),
        .L_EXP(1), .F_EXP(F_CFG), .K_EXP(K_CFG), .M_EXP(M_CFG), .N_EXP(N_CFG), .NP_EXP(NP_CFG), .S_EXP(S_CFG),
        .SCR_EXP(SCR_CFG), .CS_EXP(CS_CFG), .HD_EXP(HD_CFG), .CF_EXP(CF_CFG),
        .ELASTIC_DEPTH(8)
    ) u_dut_b (
        .clk(clk), .rst_n(b_rst_n),
        .valid_i(b_valid_i), .data_i(b_data_i), .is_k_i(b_is_k_i),
        .ilas_check_en_i(1'b1), .release_i(b_lane_ready_o && (b_level_o > 0)),
        .state_o(b_state_o), .mf_index_o(b_mf_index_o), .sync_n_o(b_sync_n_o), .lane_ready_o(b_lane_ready_o),
        .cfg_valid_o(b_cfg_valid_o), .cfg_octets_o(b_cfg_octets_o),
        .checksum_err_o(b_checksum_err_o), .param_mismatch_o(b_param_mismatch_o),
        .rd_data_o(b_rd_data_o), .rd_valid_o(b_rd_valid_o), .level_o(b_level_o),
        .overflow_o(b_overflow_o), .underflow_o(b_underflow_o),
        .descr_valid_o(b_descr_valid_o), .descr_data_o(b_descr_data_o), .descr_ctrl_o(b_descr_ctrl_o)
    );

    integer b_i, b_oi;
    logic [7:0] b_exp_counter;
    logic b_fault_seen;
    logic b_saw_synced_phase1, b_saw_synced_phase2, b_cfg_valid_seen_phase2;
    logic b_done;

    initial begin
        b_rst_n = 1'b0;
        b_valid_i = 1'b0; b_data_i = 8'h00; b_is_k_i = 1'b0;
        b_fault_seen = 1'b0;
        b_saw_synced_phase1 = 1'b0;
        b_saw_synced_phase2 = 1'b0;
        b_cfg_valid_seen_phase2 = 1'b0;
        b_exp_counter = 8'h00;
        b_done = 1'b0;
        repeat (3) @(posedge clk);
        b_rst_n <= 1'b1;
        #1;

        // --- phase 1: corrupted ILAS, drive only through the end of ILAS
        // (link_fsm.sv re-enters CGS right there on a checksum/param
        // failure — no point streaming phase 1's own user-data octets,
        // they'd never be interpreted as user data on this pass anyway) ---
        u_gm_b.generate_stream();
        u_gm_b.data[u_gm_b.mf_start[1] + 2] = u_gm_b.data[u_gm_b.mf_start[1] + 2] ^ 8'h01; // flip a bit in the DID octet

        for (b_i = u_gm_b.cgs_start; b_i < u_gm_b.ilas_end; b_i = b_i + 1) begin
            b_data_i <= u_gm_b.data[b_i];
            b_is_k_i <= u_gm_b.is_k[b_i];
            b_valid_i <= 1'b1;
            @(posedge clk);
            #1;

            if (b_state_o == LINK_SYNCED) b_saw_synced_phase1 = 1'b1;
            // cfg_valid_o is deliberately LOW when there's a checksum/param
            // error (ilas_check.sv: `cfg_valid_o <= settings_match &&
            // checksum_match` when enable_i=1) — check the error flags
            // directly, not gated on cfg_valid_o.
            if (b_checksum_err_o || b_param_mismatch_o) b_fault_seen = 1'b1;
        end

        `CHECK(!b_saw_synced_phase1, "(b) FSM must NOT reach SYNCED off a corrupted ILAS config octet")
        `CHECK(b_fault_seen, "(b) checksum_err_o or param_mismatch_o must have fired for the corrupted octet")

        // --- phase 2: fresh, clean CGS/ILAS/user-data pass right after ---
        u_gm_b.generate_stream();

        for (b_i = u_gm_b.cgs_start; b_i < u_gm_b.user_end; b_i = b_i + 1) begin
            b_data_i <= u_gm_b.data[b_i];
            b_is_k_i <= u_gm_b.is_k[b_i];
            b_valid_i <= 1'b1;
            @(posedge clk);
            #1;

            if (b_state_o == LINK_SYNCED) b_saw_synced_phase2 = 1'b1;
            if (b_cfg_valid_o) begin
                b_cfg_valid_seen_phase2 = 1'b1;
                `CHECK(b_checksum_err_o === 1'b0, "(b) phase 2 (clean) must not report a checksum error")
                `CHECK(b_param_mismatch_o === 1'b0, "(b) phase 2 (clean) must not report a param mismatch")
            end
            `CHECK(b_overflow_o === 1'b0, "(b) unexpected elastic_buffer overflow")
            `CHECK(b_underflow_o === 1'b0, "(b) unexpected elastic_buffer underflow")

            if (b_descr_valid_o) begin
                for (b_oi = 0; b_oi < DW; b_oi = b_oi + 1) begin
                    if (!b_descr_ctrl_o[b_oi]) begin
                        `CHECK(((b_descr_data_o >> (8*b_oi)) & 8'hFF) === b_exp_counter,
                               "(b) descrambled payload mismatch on the clean recovery pass")
                        b_exp_counter = b_exp_counter + 8'd1;
                    end
                end
            end
        end
        b_valid_i <= 1'b0;

        `CHECK(b_saw_synced_phase2, "(b) FSM must reach SYNCED on the clean recovery pass")
        `CHECK(b_cfg_valid_seen_phase2, "(b) ilas_check must report a valid capture on the clean recovery pass")

        b_done = 1'b1;
    end

    // =====================================================================
    // (c) lane skew exceeding elastic_buffer.sv's DEPTH — confirm
    // overflow_o asserts rather than silent corruption
    // =====================================================================
    localparam int NP_C = 7, M_C = 2, L_C = 2;
    localparam int ELASTIC_DEPTH_C = 8; // deliberately small/easy to overflow
    localparam int CGS_LEN_C = 16;

    jesd_golden_model #(
        .L(L_C), .F(F_CFG), .K(K_CFG), .M(M_C), .N(N_CFG), .NP(NP_C), .S(S_CFG),
        .SCR(SCR_CFG), .CS(CS_CFG), .HD(HD_CFG), .CF(CF_CFG),
        .DID(DID_CFG), .BID(BID_CFG), .LID(8'h00),
        .CGS_LEN(CGS_LEN_C), .USER_MULTIFRAMES(USER_MF_CFG)
    ) u_gm_c ();

    logic         c_rst_n;
    logic [L_C-1:0] c_lane_valid_i, c_lane_is_k_i;
    logic [7:0]     c_lane_data_i [L_C];
    logic           c_ready_o;
    logic [L_C-1:0] c_sync_n_o, c_checksum_err_o, c_param_mismatch_o, c_overflow_o, c_underflow_o;
    logic [M_C-1:0] c_converter_valid_o;
    logic [NP_C*8-1:0] c_converter_data_o [M_C];

    jesd204b_rx_top #(
        .DW_OCTETS(DW), .L(L_C), .F(F_CFG), .K(K_CFG), .M(M_C), .N(N_CFG), .NP(NP_C), .S(S_CFG),
        .SCR(SCR_CFG), .CS(CS_CFG), .HD(HD_CFG), .CF(CF_CFG), .ELASTIC_DEPTH(ELASTIC_DEPTH_C)
    ) u_dut_c (
        .clk(clk), .rst_n(c_rst_n), .sysref_i(1'b0), .ilas_check_en_i(1'b1),
        .lane_valid_i(c_lane_valid_i), .lane_data_i(c_lane_data_i), .lane_is_k_i(c_lane_is_k_i),
        .ready_o(c_ready_o), .sync_n_o(c_sync_n_o),
        .checksum_err_o(c_checksum_err_o), .param_mismatch_o(c_param_mismatch_o),
        .overflow_o(c_overflow_o), .underflow_o(c_underflow_o),
        .converter_valid_o(c_converter_valid_o), .converter_data_o(c_converter_data_o)
    );

    integer c_i;
    logic c_saw_overflow_lane0;
    logic c_done;

    initial begin
        c_rst_n = 1'b0;
        c_lane_valid_i = '0; c_lane_is_k_i = '0;
        c_lane_data_i[0] = 8'h00; c_lane_data_i[1] = 8'h00;
        c_saw_overflow_lane0 = 1'b0;
        c_done = 1'b0;
        repeat (3) @(posedge clk);
        c_rst_n <= 1'b1;
        #1;

        u_gm_c.generate_stream();

        // Lane 1 never sends anything (infinite skew) — lane 0 alone must
        // eventually overflow its (deliberately shallow) elastic_buffer
        // while waiting forever for lane 1 to become ready.
        for (c_i = u_gm_c.cgs_start; c_i < u_gm_c.user_end; c_i = c_i + 1) begin
            c_lane_data_i[0] <= u_gm_c.data[c_i];
            c_lane_is_k_i[0] <= u_gm_c.is_k[c_i];
            c_lane_valid_i   <= 2'b01;
            @(posedge clk);
            #1;

            `CHECK(c_underflow_o === '0, "(c) unexpected elastic_buffer underflow (buffer_release should never fire, lane 1 never ready)")
            `CHECK(!c_ready_o, "(c) buffer_release must never latch: lane 1 never becomes ready")
            if (c_overflow_o[0]) c_saw_overflow_lane0 = 1'b1;
        end
        c_lane_valid_i <= '0;

        `CHECK(c_saw_overflow_lane0, "(c) lane 0's elastic_buffer must report overflow_o given unrecoverable lane-1 skew")

        c_done = 1'b1;
    end

    initial begin
        wait (a_done && b_done && c_done);
        `TB_FINISH("tb_fault_injection")
    end

endmodule
