// SPDX-License-Identifier: CERN-OHL-P-2.0
// FreeJESD — JESD204B Open-Source IP Core
//
// Module: stpl_checker
// Implements: instructions/03-MODULE-SPECS.md "stpl_checker.sv" — the
// checker half of the Standard Test Pattern self-test (see stpl_gen.sv's
// header for the pattern construction and why the literal JEDEC Annex
// pattern isn't used here).
//
// **Self-synchronizing by design, not time-synchronized** — the real reason
// this is a *useful* self-test rather than a fragile one. This checker does
// NOT assume it knows which cycle a given sample was transmitted on, or how
// many stpl_gen.sv steps happened between two received samples (that
// depends on the link's own timing — CGS/ILAS length, transport-layer frame
// cadence, scrambler/buffer latency — none of which this module should need
// to know). Instead, every time a new sample arrives (`valid_i`), it runs a
// bounded forward search (`MAX_RESYNC_STEPS`) from its own last-known LFSR
// state, advancing its shadow copy of stpl_gen.sv's construction one step
// at a time, looking for a match against `data_i`:
//   - A match at step 1 means "exactly the expected next sample" (steady
//     in-lock operation, the common case once running).
//   - A match at a later step means "some samples between the last one and
//     this one were never delivered to this checker" (expected right after
//     reset, when the checker starts from a state that's behind wherever
//     the generator actually is — genuinely no different from a bit-error
//     recovery from this module's point of view, both are just "catch up
//     to where the sequence actually is").
//   - No match within the bound means real pattern loss: `error_o` pulses
//     and `locked_o` drops until the next valid_i re-attempts the search
//     from the same (unadvanced) state.
// This is the same principle real PRBS/BERT checkers use (search-to-relock,
// then verify each subsequent symbol against the now-locked sequence) — not
// specific to JESD204B, but the right tool for "check a known pattern
// arrived correctly without needing to track exact timing," which is
// exactly doc 03's stated purpose for this module.

`timescale 1ns/1ps

module stpl_checker #(
    parameter int NP = 16,
    parameter logic [31:0] SEED = 32'h1,
    parameter int MAX_RESYNC_STEPS = 4096 // generous: must comfortably exceed the longest realistic
                                           // gap between stpl_gen.sv starting and this module's first
                                           // valid_i (e.g. a full CGS+ILAS bring-up if wired into a
                                           // real link) plus normal steady-state inter-sample gaps
) (
    input  logic             clk,
    input  logic             rst_n,
    input  logic             valid_i,
    input  logic [NP*8-1:0]  data_i,
    output logic             locked_o,
    output logic             error_o    // pulses for 1 cycle when a search fails to find a match
);

    function automatic logic lfsr_fb(input logic [31:0] st);
        lfsr_fb = st[31] ^ st[21] ^ st[1] ^ st[0];
    endfunction

    logic [31:0]      lfsr;
    logic [NP*8-1:0]  shadow;

    logic [31:0]     cand_lfsr;
    logic [NP*8-1:0] cand_shadow;
    logic            fbit;
    logic            found;
    logic [31:0]     found_lfsr;
    logic [NP*8-1:0] found_shadow;
    integer          step;

    always_ff @(posedge clk) begin
        if (!rst_n) begin
            lfsr     <= (SEED == 32'h0) ? 32'h1 : SEED;
            shadow   <= '0;
            locked_o <= 1'b0;
            error_o  <= 1'b0;
        end else begin
            error_o <= 1'b0;

            if (valid_i) begin
                cand_lfsr   = lfsr;
                cand_shadow = shadow;
                found       = 1'b0;
                found_lfsr   = lfsr;
                found_shadow = shadow;

                for (step = 0; step < MAX_RESYNC_STEPS; step = step + 1) begin
                    if (!found) begin
                        fbit        = lfsr_fb(cand_lfsr);
                        cand_lfsr   = {cand_lfsr[30:0], fbit};
                        cand_shadow = {cand_shadow[NP*8-2:0], fbit};
                        if (cand_shadow === data_i) begin
                            found        = 1'b1;
                            found_lfsr   = cand_lfsr;
                            found_shadow = cand_shadow;
                        end
                    end
                end

                if (found) begin
                    lfsr     <= found_lfsr;
                    shadow   <= found_shadow;
                    locked_o <= 1'b1;
                end else begin
                    locked_o <= 1'b0;
                    error_o  <= 1'b1;
                end
            end
        end
    end

endmodule
