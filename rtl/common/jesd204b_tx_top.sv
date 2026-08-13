// SPDX-License-Identifier: CERN-OHL-P-2.0
// FreeJESD — JESD204B Open-Source IP Core
//
// Module: jesd204b_tx_top
// Implements: instructions/03-MODULE-SPECS.md "jesd204b_tx_top.sv" —
// instantiates L lanes of link_tx.sv + one shared transport_tx.sv (doc 01's
// TX block diagram, mirroring jesd204b_rx_top.sv's own per-lane wiring
// pattern — see its header).
//
// Deviations from doc 03's port list (documented, not accidental, both
// following the same open-loop-TX convention link_fsm.sv/link_tx.sv already
// establish — see link_fsm.sv's header: "this project's golden-model TX...
// is open-loop and sends CGS for a fixed length regardless"):
//   - No `sysref_i` / lmfc_gen instance: link_tx.sv's CGS->ILAS->SYNCED
//     bring-up is driven purely by `enable_i` and fixed counters (CGS_LEN,
//     then exactly 4*F*K octets of ILAS), not SYSREF-aligned LMFC timing.
//     Real subclass-1 deterministic-latency TX alignment is a v0.2 item —
//     this milestone's scope is protocol-correct framing + a bit-exact
//     converter-data round trip through the RX core, not latency
//     determinism (which isn't independently verifiable without a second,
//     separately-clocked RX core to compare skew against — not attempted
//     here).
//   - No `sync_n_i` input: a real JESD204B TX waits for the RX's SYNC~
//     request before starting ILAS; this project's TX (like the golden
//     model before it) is open-loop by design.
//   - `ready_o` is the AND-reduce of all lanes' `state_o == LINK_SYNCED`
//     (this module's own aggregation) rather than a `sync_n_o` per doc 03 —
//     there's no real SYNC~ semantics to expose from an open-loop TX.

`timescale 1ns/1ps

module jesd204b_tx_top #(
    parameter int DW_OCTETS = 4, // compile-time datapath width in octets (2/4/8), see scrambler.sv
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
    parameter int CGS_LEN         = 16,
    parameter int XPORT_BUF_DEPTH = 8
) (
    input  logic clk,
    input  logic rst_n,
    input  logic enable_i,

    input  logic [NP*8-1:0] converter_data_i [M],

    output logic ready_o,          // AND of all lanes' state_o == LINK_SYNCED
    output logic [L-1:0] lane_valid_o,
    output logic [7:0]   lane_data_o [L],
    output logic [L-1:0] lane_is_k_o
);

    logic [L-1:0]            xport_enable;
    logic [L-1:0]            xport_valid;
    logic [DW_OCTETS*8-1:0]  xport_data [0:L-1];
    logic [DW_OCTETS-1:0]    xport_ctrl [0:L-1];

    transport_tx #(.DW_OCTETS(DW_OCTETS), .L(L), .F(F), .M(M), .S(S), .NP(NP)) u_xport (
        .clk(clk), .rst_n(rst_n),
        .enable_i(xport_enable), .converter_data_i(converter_data_i),
        .lane_valid_o(xport_valid), .lane_data_o(xport_data), .lane_ctrl_o(xport_ctrl)
    );

    jesd_pkg::link_state_t lane_state [0:L-1];
    logic [L-1:0] lane_synced;

    genvar gl;
    generate
        for (gl = 0; gl < L; gl = gl + 1) begin : g_lane
            link_tx #(
                .DW_OCTETS(DW_OCTETS),
                .L(L), .F(F), .K(K), .M(M), .N(N), .NP(NP), .S(S),
                .SCR(SCR), .CS(CS), .HD(HD), .CF(CF),
                .DID(DID), .BID(BID), .LID(gl[7:0]),
                .CGS_LEN(CGS_LEN), .XPORT_BUF_DEPTH(XPORT_BUF_DEPTH)
            ) u_ltx (
                .clk(clk), .rst_n(rst_n), .enable_i(enable_i),
                .user_valid_i(xport_valid[gl]), .user_data_i(xport_data[gl]), .user_ctrl_i(xport_ctrl[gl]),
                .state_o(lane_state[gl]), .xport_enable_o(xport_enable[gl]),
                .valid_o(lane_valid_o[gl]), .data_o(lane_data_o[gl]), .is_k_o(lane_is_k_o[gl])
            );

            assign lane_synced[gl] = (lane_state[gl] == jesd_pkg::LINK_SYNCED);
        end
    endgenerate

    assign ready_o = &lane_synced;

endmodule
