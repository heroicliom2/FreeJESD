// SPDX-License-Identifier: CERN-OHL-P-2.0
// FreeJESD — JESD204B Open-Source IP Core
//
// Module: transport_tx
// Implements: instructions/03-MODULE-SPECS.md "transport_tx.sv" — mirror of
// transport_rx.sv: interleaves M converters' samples into L lanes' octet
// streams (doc 02 §7), using the exact same documented gidx mapping
// transport_rx.sv defined (gidx = local_pos*L + lane, converter = gidx/(S*NP),
// byte_idx = gidx%NP, byte 0 = MSB) — see transport_rx.sv's header for the
// full derivation; not re-derived here, this module just runs it in reverse.
//
// Marker insertion (the TX-side mirror of transport_rx.sv's marker-stripping
// gap): every frame's last octet (local_pos == F-1) is always K_F, matching
// doc 02 §2's v0.1 "always insert" simplification transport_rx.sv already
// relies on. **Simplification, documented not accidental**: this always
// emits K_F (K28.7), never K_A (K28.3), even at multiframe boundaries during
// user data — a real JESD204B TX would emit K_A there. Nothing downstream in
// this project currently distinguishes them: transport_rx.sv strips by
// position only, regardless of content (doc 03 gives elastic_buffer.sv no
// ctrl port, so content-based handling wasn't possible there either), and
// link_fsm.sv doesn't inspect user-data-phase content at all. Distinguishing
// K_A/K_F here would add real complexity (this module would need a K
// parameter and multiframe-boundary tracking it doesn't otherwise need) for
// no verifiable benefit until something downstream actually cares — flagged
// as a v0.2 item, same as the doc02 §2 character-replacement-on-repeat
// simplification.
//
// Per-converter sample interface: `converter_data_i[m]` is expected to be
// driven with the CURRENT desired sample value continuously (not a pulsed
// handshake) — this module reads it directly, once, at the exact cycle it
// needs converter m's byte 0 (byte_idx==0), and latches the whole NP-octet
// word internally for that sample's remaining bytes. The caller must ensure
// converter_data_i[m] holds the correct *next* sample by then (deterministic
// per this module's own gidx schedule, given L/F/M/S/NP) — no separate
// valid/ready handshake, matching doc 01's "no backpressure, continuous
// production/consumption assumed" convention applied to the TX direction.
//
// Per-lane pacing: `enable_i[lane]` gates when that lane's word_cnt advances
// (and therefore when a new DW_OCTETS-octet word is produced) — held high
// continuously once a lane wants data (this project's link_tx.sv gates it
// further with its own internal buffer-fullness backpressure; see its
// header). word_cnt free-runs from 0 at reset and only advances while
// enable_i[lane] is high, so the *first* enabled cycle for a given lane is
// always that lane's frame-position 0 — same reasoning transport_rx.sv uses
// for its own reset-only counter.

`timescale 1ns/1ps

module transport_tx #(
    parameter int DW_OCTETS = 4, // compile-time datapath width in octets (2/4/8), see scrambler.sv
    parameter int L  = 1,  // lanes
    parameter int F  = 8,  // octets/frame per lane, including the one marker octet (position F-1)
    parameter int M  = 1,  // converters
    parameter int S  = 1,  // samples/converter/frame
    parameter int NP = 7   // N', octets/sample
) (
    input  logic                    clk,
    input  logic                    rst_n,

    input  logic [L-1:0]            enable_i,
    input  logic [NP*8-1:0]         converter_data_i [M],

    output logic [L-1:0]            lane_valid_o,
    output logic [DW_OCTETS*8-1:0]  lane_data_o [L],
    output logic [DW_OCTETS-1:0]    lane_ctrl_o [L]
);

    import jesd_pkg::*;

    localparam int WORDS_PER_FRAME = F / DW_OCTETS;
    localparam int WCNT_BITS = (WORDS_PER_FRAME > 1) ? $clog2(WORDS_PER_FRAME) : 1;

    logic [WCNT_BITS-1:0] word_cnt [0:L-1];
    logic [NP*8-1:0]      samp_hold      [0:M-1];
    logic [NP*8-1:0]      samp_hold_next [0:M-1];

    logic [DW_OCTETS*8-1:0] word_data [0:L-1];
    logic [DW_OCTETS-1:0]   word_ctrl [0:L-1];

    integer ln, oi, m;
    integer local_pos, gidx, converter_idx, byte_idx;

    always_ff @(posedge clk) begin
        if (!rst_n) begin
            for (ln = 0; ln < L; ln = ln + 1) word_cnt[ln] <= '0;
            for (m = 0; m < M; m = m + 1) samp_hold[m] <= '0;
            lane_valid_o <= '0;
            for (ln = 0; ln < L; ln = ln + 1) begin
                lane_data_o[ln] <= '0;
                lane_ctrl_o[ln] <= '0;
            end
        end else begin
            for (m = 0; m < M; m = m + 1) samp_hold_next[m] = samp_hold[m];
            for (ln = 0; ln < L; ln = ln + 1) begin
                word_data[ln] = '0;
                word_ctrl[ln] = '0;
            end

            // oi outer, lane inner: for a fixed octet-in-word position, gidx
            // increases consecutively across lanes (gidx = local_pos*L+lane);
            // matches transport_rx.sv's documented gidx ordering requirement
            // (see its header) — a same-cycle sample completion (byte_idx==0
            // through NP-1 landing in one word) needs byte_idx processed in
            // increasing order for samp_hold_next's blocking-write-then-read
            // to see the fresh value, which lane-outer/oi-inner does NOT
            // guarantee (gidx jumps backward switching lanes) but this order
            // does, as long as all lanes' word_cnt stay in lockstep.
            for (oi = 0; oi < DW_OCTETS; oi = oi + 1) begin
                for (ln = 0; ln < L; ln = ln + 1) begin
                    if (enable_i[ln]) begin
                        local_pos = word_cnt[ln] * DW_OCTETS + oi;
                        if (local_pos == F - 1) begin
                            word_data[ln][8*oi +: 8] = K_F;
                            word_ctrl[ln][oi]        = 1'b1;
                        end else begin
                            gidx          = local_pos * L + ln;
                            converter_idx = gidx / (S * NP);
                            byte_idx      = gidx % NP;
                            // A fresh sample (byte_idx==0) is captured into
                            // samp_hold_next via a BLOCKING assign so later
                            // byte_idx>0 iterations *this same cycle* (e.g.
                            // DW_OCTETS large enough that a whole NP-octet
                            // sample lands in one word) see the fresh value
                            // instead of the pre-edge samp_hold register —
                            // same same-cycle-NBA-read trap transport_rx.sv's
                            // samp_acc_next works around, mirrored here.
                            if (byte_idx == 0)
                                samp_hold_next[converter_idx] = converter_data_i[converter_idx];
                            word_data[ln][8*oi +: 8] = samp_hold_next[converter_idx][NP*8-1-byte_idx*8 -: 8];
                        end
                    end
                end
            end

            for (ln = 0; ln < L; ln = ln + 1) begin
                lane_valid_o[ln] <= enable_i[ln];
                if (enable_i[ln]) begin
                    lane_data_o[ln] <= word_data[ln];
                    lane_ctrl_o[ln] <= word_ctrl[ln];
                    word_cnt[ln] <= (word_cnt[ln] == WCNT_BITS'(WORDS_PER_FRAME - 1))
                                    ? '0 : word_cnt[ln] + 1'b1;
                end
            end

            for (m = 0; m < M; m = m + 1) samp_hold[m] <= samp_hold_next[m];
        end
    end

endmodule
