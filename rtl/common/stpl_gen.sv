// SPDX-License-Identifier: CERN-OHL-P-2.0
// FreeJESD — JESD204B Open-Source IP Core
//
// Module: stpl_gen
// Implements: instructions/03-MODULE-SPECS.md "stpl_gen.sv" — a per-converter
// Standard Test Pattern generator (doc 03: "JESD204B Annex — a fixed
// LFSR-based per-converter pattern used for interop testing"). The literal
// JEDEC Annex pattern isn't available in this environment (same situation as
// the ILAS config-octet layout and the transport-layer octet mapping) —
// resolved the same way: a documented, project-own, self-consistent
// convention, verified by round trip against stpl_checker.sv rather than
// trusting an unavailable reference, acceptable since doc00 excludes
// third-party interop for v0.1.
//
// Construction: a single 32-bit LFSR (taps x^32+x^22+x^2+x^1+1, a commonly
// cited primitive/maximal-length polynomial — chosen for a long period with
// a small, fixed-width core, not copied from JEDEC) advances one bit per
// cycle; `data_o` is a sliding NP*8-bit window of that serial bitstream
// (shifted in one bit per cycle), so this module needs no per-width
// polynomial — any NP just changes how wide a window is kept, not the
// underlying generator. `enable_i` freezes both the LFSR and the window
// (matches scrambler.sv's own `enable_i` convention) — **important for any
// real integration**: leave `enable_i` low until whatever will actually
// consume `data_o` (e.g. transport_tx.sv, gated by that lane's own
// enable_i/xport_enable_o) is truly about to start, not from this module's
// own reset. stpl_checker.sv's bounded resync search (see its header) can
// only bridge a few dozen missed steps, not the thousands of cycles a full
// CGS+ILAS bring-up would add if this ran unconditionally from reset.

`timescale 1ns/1ps

module stpl_gen #(
    parameter int NP = 16,             // octets/sample — window width tracks this converter's sample size
    parameter logic [31:0] SEED = 32'h1 // must be nonzero (all-zero locks the LFSR at 0 forever)
) (
    input  logic clk,
    input  logic rst_n,
    input  logic enable_i,
    output logic [NP*8-1:0] data_o
);

    logic [31:0] lfsr;
    logic        fb;

    assign fb = lfsr[31] ^ lfsr[21] ^ lfsr[1] ^ lfsr[0];

    always_ff @(posedge clk) begin
        if (!rst_n) begin
            lfsr   <= (SEED == 32'h0) ? 32'h1 : SEED;
            data_o <= '0;
        end else if (enable_i) begin
            lfsr   <= {lfsr[30:0], fb};
            data_o <= {data_o[NP*8-2:0], fb};
        end
    end

endmodule
