// SPDX-License-Identifier: CERN-OHL-P-2.0
// FreeJESD — JESD204B Open-Source IP Core
//
// Module: link_tx
// Implements: instructions/03-MODULE-SPECS.md "link_tx.sv" (per lane): CGS
// generation, the 4-multiframe ILAS sequence (config octets via
// jesd_pkg::ilas_pack_config/ilas_checksum — the single source of truth
// ilas_check.sv already validates against, doc 03's stated goal), then
// scrambled (if SCR) user data with /F/ alignment-marker insertion. This is
// effectively a synthesizable, real-time version of
// tb/common/jesd_golden_model.sv's generate_stream() task (same CGS/ILAS
// layout, same field-of-14-config-octets convention) — a counter-driven FSM
// instead of an array-precompute loop, since real RTL has to produce the
// sequence cycle by cycle, not all at once. Deliberately reuses the exact
// same layout rather than re-deriving it, so link_tx and the golden model
// can't silently disagree (and per Milestone 4's resolution, transport_rx.sv
// already agrees on the /F/-only, position-based marker convention too).
//
// **Architectural note: link_tx runs 1 octet/cycle at its output, not
// DW_OCTETS/cycle**, unlike the SYNCED-phase pipeline internally. This is
// the TX-side mirror of datapath_rx.sv's own width-mismatch bridge (see its
// header): octet_align.sv/link_fsm.sv/ilas_check.sv are 1-octet/cycle by
// spec, and on TX there's no equivalent "PHY word-alignment discovery" step
// forcing anything faster (that's inherently an RX-only concept — the
// receiver doesn't know its own word boundary until it finds one; the
// transmitter always does, by construction). So instead of RX's
// octet-to-word *packer*, this module needs a word-to-octet *unpacker*
// during SYNCED, bridging transport_tx.sv/scrambler.sv's DW_OCTETS/cycle
// pipeline down to link_fsm.sv's native 1-octet/cycle rate. CGS/ILAS content
// is generated directly at 1 octet/cycle (no transport_tx/scrambler
// involvement at all in those phases), so no bridging is needed there.
//
// SYNCED-phase pipeline (per lane): transport_tx (shared, external) ->
// scrambler.sv (encode direction, this module's own instance — reusing
// descrambler.sv here would be wrong, see its header: encode/decode use
// different LFSR feedback taps) -> a small pacing elastic_buffer.sv instance
// -> a 1-octet/cycle serializer. Two independent flow-control mechanisms,
// deliberately kept separate:
//   1. WRITE side: `xport_enable_o` (fed back to transport_tx.enable_i for
//      this lane) is gated off once the pacing buffer is nearly full
//      (`level_o >= XPORT_BUF_DEPTH-1`) — simple level-based backpressure,
//      purely internal to this module (doesn't violate doc 01's "no
//      backpressure" convention, which is about the module-to-module
//      streaming ports, not a module's own internal implementation).
//      Asserted from the moment `enable_i` (this lane's overall start
//      signal) goes high, well before SYNCED even begins — the buffer
//      pre-fills during the (always much longer) CGS+ILAS phases, so it's
//      never actually empty by the time SYNCED starts draining it, for any
//      config where CGS_LEN + 4*F*K (always true; ILAS alone is at least
//      4*17 octets per doc 03's K range) exceeds XPORT_BUF_DEPTH.
//   2. READ side: the serializer requests one new DW_OCTETS-word exactly
//      when `sub_idx == DW_OCTETS-2` (one octet before it would otherwise
//      run out, not DW_OCTETS-1) — elastic_buffer.sv's release_i->rd_valid_o
//      has exactly 1 cycle of latency, so requesting at DW_OCTETS-1 would
//      arrive one cycle too late and stall/repeat an octet. A request is
//      gated off (via `req_outstanding`) if the previous one hasn't been
//      answered yet, so a single in-flight request is enough at any
//      DW_OCTETS >= 2 -- verified directly (not just reasoned about) by
//      tb_link_tx.sv driving DW_OCTETS in {2,4,8} through this exact path.
//   Marker (/F/) placement on the *output* side is reconstructed positionally
//   (own free-running `out_frame_pos` counter, 0..F-1) rather than carried
//   through the pacing buffer's ctrl — elastic_buffer.sv has no ctrl port
//   (doc 03), same reasoning transport_rx.sv/transport_tx.sv already use.
//   A brief (1-2 cycle) `valid_o` gap right at the SYNCED transition (before
//   the very first word has been popped) is expected and harmless — nothing
//   downstream (octet_align.sv/link_fsm.sv) assumes gap-free input, they
//   simply do nothing on a `valid_i=0` cycle.

`timescale 1ns/1ps

module link_tx #(
    parameter int DW_OCTETS = 4, // compile-time datapath width in octets (2/4/8), see scrambler.sv
    // link settings encoded into the ILAS config octets (doc 02 §3) —
    // same field set as jesd_golden_model.sv, not the ilas_check.sv "_EXP"
    // naming, since this module *generates* rather than checks them
    parameter int L  = 1,
    parameter int F  = 8,
    parameter int K  = 32,
    parameter int M  = 1,
    parameter int N  = 16,
    parameter int NP = 16,
    parameter int S  = 1,
    parameter bit SCR = 1'b1,
    parameter int CS  = 0,
    parameter bit HD  = 1'b0,
    parameter int CF  = 0,
    parameter logic [7:0] DID = 8'h00,
    parameter logic [7:0] BID = 8'h00,
    parameter logic [7:0] LID = 8'h00,
    parameter int CGS_LEN        = 16, // octets of CGS (/K/) before ILAS begins, this project's own TX convention (matches jesd_golden_model.sv)
    parameter int XPORT_BUF_DEPTH = 8  // pacing buffer depth (power of 2, see elastic_buffer.sv)
) (
    input  logic clk,
    input  logic rst_n,
    input  logic enable_i,        // start CGS->ILAS->SYNCED; held high for the rest of this lane's life

    // from the shared transport_tx.sv instance (this lane's slice)
    input  logic                   user_valid_i,
    input  logic [DW_OCTETS*8-1:0] user_data_i,
    input  logic [DW_OCTETS-1:0]   user_ctrl_i,

    output jesd_pkg::link_state_t state_o,
    output logic                  xport_enable_o, // -> transport_tx.enable_i[this lane]

    output logic       valid_o,   // 1 octet/cycle, matches octet_align.sv/link_fsm.sv's own granularity
    output logic [7:0] data_o,
    output logic       is_k_o
);

    import jesd_pkg::*;

    // --- ILAS config octets: computed once at elaboration (all inputs are
    // module parameters, i.e. compile-time constants) — no runtime logic
    // needed at all, just an indexed read of this localparam. ---
    localparam logic [103:0] CFG_PACKED = ilas_pack_config(
        DID, BID, LID, SCR, L[7:0], F[7:0], K[7:0], M[7:0], CS[1:0], N[7:0], NP[7:0], S[7:0], HD, CF[4:0]);
    localparam logic [7:0]   CFG_CHECKSUM  = ilas_checksum(CFG_PACKED);
    localparam logic [111:0] CFG_WITH_CKSUM = {CFG_CHECKSUM, CFG_PACKED};

    localparam int FRAME_LEN    = F * K;
    localparam int CGS_CNT_BITS = $clog2(CGS_LEN);
    localparam int POS_BITS     = $clog2(FRAME_LEN);
    localparam int FPOS_BITS    = $clog2(F);

    link_state_t state;
    logic [CGS_CNT_BITS-1:0] cgs_cnt;
    logic [1:0]              mf_idx;
    logic [POS_BITS-1:0]     pos_in_mf;
    logic [FPOS_BITS-1:0]    frame_pos;   // 0..F-1 within the current ILAS frame
    logic [3:0]               cfg_idx;     // 0..13

    logic is_r, is_q, is_a;
    assign is_r = (pos_in_mf == '0);
    assign is_q = (mf_idx == 2'd1) && (pos_in_mf == POS_BITS'(1));
    assign is_a = (frame_pos == FPOS_BITS'(F - 1));

    // ================= SYNCED-phase pipeline =================
    logic scr_valid_o;
    logic [DW_OCTETS*8-1:0] scr_data_o;
    logic [DW_OCTETS-1:0]   scr_ctrl_o;

    scrambler #(.DW_OCTETS(DW_OCTETS)) u_scr (
        .clk(clk), .rst_n(rst_n),
        .valid_i(user_valid_i), .data_i(user_data_i), .ctrl_i(user_ctrl_i), .enable_i(SCR),
        .valid_o(scr_valid_o), .data_o(scr_data_o), .ctrl_o(scr_ctrl_o)
    );

    localparam int LEVEL_BITS = $clog2(XPORT_BUF_DEPTH) + 1;

    logic [LEVEL_BITS-1:0] buf_level;
    logic buf_overflow, buf_underflow;
    logic buf_rd_valid;
    logic [DW_OCTETS*8-1:0] buf_rd_data;
    logic buf_release_pulse;

    elastic_buffer #(.DW_OCTETS(DW_OCTETS), .DEPTH(XPORT_BUF_DEPTH)) u_xbuf (
        .clk(clk), .rst_n(rst_n),
        .wr_valid_i(scr_valid_o), .wr_data_i(scr_data_o), .lane_ready_i(1'b1),
        .release_i(buf_release_pulse),
        .rd_data_o(buf_rd_data), .rd_valid_o(buf_rd_valid), .level_o(buf_level),
        .overflow_o(buf_overflow), .underflow_o(buf_underflow)
    );

    // Gate off well before the buffer is actually full, not just short of
    // it: transport_tx.sv -> scrambler.sv is a 2-stage registered pipeline,
    // so up to 2 more words already "in flight" can still land here after
    // xport_enable_o drops this cycle. A DEPTH-1 threshold left no margin
    // for that and let the buffer genuinely overflow (found by
    // tb_link_tx_rx_loopback.sv corrupting/misaligning after a few correct
    // samples) — half-capacity leaves a comfortable margin for any
    // reasonable pipeline depth without needing to track it exactly.
    assign xport_enable_o = enable_i && (buf_level < LEVEL_BITS'(XPORT_BUF_DEPTH / 2));

    localparam int SUBIDX_BITS = (DW_OCTETS > 1) ? $clog2(DW_OCTETS) : 1;

    logic [SUBIDX_BITS-1:0] sub_idx;
    logic [DW_OCTETS*8-1:0] held_word;
    logic                   held_valid;
    logic                   req_outstanding;
    logic [FPOS_BITS-1:0]   out_frame_pos;
    logic                   is_a_out;

    assign buf_release_pulse = (state == LINK_SYNCED) && !req_outstanding &&
                                (!held_valid || (sub_idx == SUBIDX_BITS'(DW_OCTETS >= 2 ? DW_OCTETS - 2 : 0)));

    assign is_a_out = (out_frame_pos == FPOS_BITS'(F - 1));

    logic [7:0] ser_data;
    logic       ser_is_k;
    logic       ser_valid;
    assign ser_data  = held_word[8*sub_idx +: 8];
    assign ser_is_k  = is_a_out;
    assign ser_valid = held_valid;

    always_ff @(posedge clk) begin
        if (!rst_n) begin
            sub_idx         <= '0;
            held_word       <= '0;
            held_valid      <= 1'b0;
            req_outstanding <= 1'b0;
            out_frame_pos   <= '0;
        end else begin
            if (buf_release_pulse)
                req_outstanding <= 1'b1;
            else if (buf_rd_valid)
                req_outstanding <= 1'b0;

            if (buf_rd_valid) begin
                held_word  <= buf_rd_data;
                held_valid <= 1'b1;
                sub_idx    <= '0;
            end else if (state == LINK_SYNCED && held_valid) begin
                sub_idx <= sub_idx + 1'b1;
            end

            // Must gate on held_valid alone, not (held_valid || buf_rd_valid):
            // at the cold-start refill (buf_rd_valid=1 but held_valid still
            // 0 this cycle, so ser_valid/gen_valid is 0 — nothing is
            // actually output yet), the || form advanced this counter one
            // extra time with no corresponding valid octet, permanently
            // offsetting every later marker-position check by one octet —
            // found by tb_link_tx_rx_loopback.sv's SCR=1 sweep: a real K_F
            // byte later in the stream showed up with is_k_o=0 because of
            // this one-cycle phase drift.
            if (state == LINK_SYNCED && held_valid) begin
                out_frame_pos <= (out_frame_pos == FPOS_BITS'(F - 1)) ? '0 : out_frame_pos + 1'b1;
            end
        end
    end

    // ================= CGS / ILAS / output-select FSM =================
    logic [7:0] gen_data;
    logic       gen_is_k;
    logic       gen_valid;

    always_comb begin
        case (state)
            LINK_CGS: begin
                gen_data  = K_K;
                gen_is_k  = 1'b1;
                gen_valid = 1'b1;
            end
            LINK_ILAS: begin
                gen_valid = 1'b1;
                if (is_r) begin
                    gen_data = K_R; gen_is_k = 1'b1;
                end else if (is_q) begin
                    gen_data = K_Q; gen_is_k = 1'b1;
                end else if (is_a) begin
                    gen_data = K_A; gen_is_k = 1'b1;
                end else if (mf_idx == 2'd1 && cfg_idx < 4'd14) begin
                    gen_data = CFG_WITH_CKSUM[8*cfg_idx +: 8];
                    gen_is_k = 1'b0;
                end else begin
                    gen_data = 8'h00; gen_is_k = 1'b0;
                end
            end
            LINK_SYNCED: begin
                gen_data  = ser_data;
                gen_is_k  = ser_is_k;
                gen_valid = ser_valid;
            end
            default: begin
                gen_data = 8'h00; gen_is_k = 1'b0; gen_valid = 1'b0;
            end
        endcase
    end

    always_ff @(posedge clk) begin
        if (!rst_n) begin
            state     <= LINK_RESET;
            cgs_cnt   <= '0;
            mf_idx    <= '0;
            pos_in_mf <= '0;
            frame_pos <= '0;
            cfg_idx   <= '0;
            valid_o   <= 1'b0;
            data_o    <= 8'h00;
            is_k_o    <= 1'b0;
        end else begin
            valid_o <= gen_valid;
            data_o  <= gen_data;
            is_k_o  <= gen_is_k;

            case (state)
                LINK_RESET: begin
                    if (enable_i) begin
                        state   <= LINK_CGS;
                        cgs_cnt <= '0;
                    end
                end

                LINK_CGS: begin
                    if (cgs_cnt == CGS_CNT_BITS'(CGS_LEN - 1)) begin
                        state     <= LINK_ILAS;
                        mf_idx    <= 2'd0;
                        pos_in_mf <= '0;
                        frame_pos <= '0;
                        cfg_idx   <= '0;
                    end else begin
                        cgs_cnt <= cgs_cnt + 1'b1;
                    end
                end

                LINK_ILAS: begin
                    if (!is_r && !is_q && !is_a && mf_idx == 2'd1 && cfg_idx < 4'd14)
                        cfg_idx <= cfg_idx + 1'b1;

                    frame_pos <= is_a ? '0 : frame_pos + 1'b1;

                    if (pos_in_mf == POS_BITS'(FRAME_LEN - 1)) begin
                        pos_in_mf <= '0;
                        if (mf_idx == 2'd3) begin
                            state <= LINK_SYNCED;
                        end else begin
                            mf_idx  <= mf_idx + 1'b1;
                            cfg_idx <= '0;
                        end
                    end else begin
                        pos_in_mf <= pos_in_mf + 1'b1;
                    end
                end

                LINK_SYNCED: begin
                    // no content-driven transitions (mirrors link_fsm.sv's own LINK_SYNCED, v0.1)
                end

                default: state <= LINK_RESET;
            endcase
        end
    end

    assign state_o = state;

endmodule
