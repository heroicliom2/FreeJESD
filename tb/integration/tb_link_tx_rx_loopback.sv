// SPDX-License-Identifier: CERN-OHL-P-2.0
// FreeJESD — JESD204B Open-Source IP Core
//
// Testbench: tb_link_tx_rx_loopback
// Implements: instructions/06-BUILD-ROADMAP.md Milestone 5's real test —
// "link_tx feeding straight into Milestone 3/4's datapath_rx/jesd204b_rx_top
// in the same process, no golden model needed on the RX-check side since
// the RX core itself, already validated, is now the checker." Wires
// jesd204b_tx_top.sv directly into jesd204b_rx_top.sv (no intervening
// golden model, no PHY) and drives real converter sample data end to end.
//
// Checking strategy: rather than precisely correlating each RX-observed
// sample to "which cycle it was driven" (the full TX->RX path here is a
// long pipeline — CGS/ILAS/scrambler/pacing-buffer/serializer on the TX
// side, then octet_align/link_fsm/ilas_check/descrambler/elastic_buffer/
// buffer_release/transport_rx on the RX side — and, unlike
// tb_transport_tx.sv's direct round trip, a *variable* number of grabs can
// happen per driven value depending on exact timing), each converter's
// samples are driven as a per-cycle free-running counter with the converter
// index embedded in the top octet: `{converter_id_byte, 48-bit counter}`.
// The checker doesn't need to know exactly which counter value to expect —
// it just verifies, for every converter_valid_o pulse: the top octet
// matches that converter's own identity (catches cross-lane/cross-converter
// mixups) and the 48-bit counter is strictly greater than the last one seen
// for that converter (catches corruption, reordering, and duplication —
// the counter only moves forward in time, so a real received sample can
// never repeat or go backward). This is a weaker property than
// tb_transport_tx.sv's exact-value round trip, deliberately — that test
// already owns bit-exact transport-layer verification; this one's job is
// proving the *whole* chain (CGS/ILAS bring-up, scrambler<->descrambler
// synchronization, cross-lane deskew via buffer_release) doesn't corrupt
// data in transit end to end.
//
// DW_OCTETS is fixed at 4 here (the width-flexibility sweep is already
// covered thoroughly by the unit-level tests on both TX and RX sides —
// tb_transport_tx.sv, tb_transport_rx.sv, tb_scrambler.sv, etc.); this test
// sweeps L in {1,2,4} x SCR in {0,1}, the roadmap's stated exit criterion.
// ELASTIC_DEPTH=256 mirrors Milestone 4's sizing conclusion (each RX lane's
// elastic_buffer must survive up to one full LMFC period, F*K=256 octets
// here, between reaching SYNCED and buffer_release's first release).

`timescale 1ns/1ps

module tb_link_tx_rx_loopback;
    import jesd_pkg::*;

    integer error_count = 0;
    `TB_WATCHDOG(8000000)

    localparam int F_CFG = 8, K_CFG = 32, N_CFG = 16, NP_CFG = 7, S_CFG = 1;
    localparam int CS_CFG = 0;
    localparam bit HD_CFG = 1'b0;
    localparam int CF_CFG = 0;
    localparam logic [7:0] DID_CFG = 8'hA5, BID_CFG = 8'h03;
    localparam int CGS_LEN_CFG      = 16;
    localparam int XPORT_BUF_DEPTH  = 8;
    localparam int ELASTIC_DEPTH    = 256;
    localparam int DW               = 4;
    localparam int RUN_CYCLES       = 6000;

    logic clk = 1'b0;
    always #5 clk = ~clk;

    genvar gL, gscr;
    generate
        for (gL = 0; gL < 3; gL = gL + 1) begin : g_L
            localparam int L     = (gL == 0) ? 1 : (gL == 1) ? 2 : 4;
            localparam int M_CFG = L;

            for (gscr = 0; gscr < 2; gscr = gscr + 1) begin : g_scr
                localparam bit SCR_CFG = (gscr == 1);

                logic rst_n, enable_i;
                logic [NP_CFG*8-1:0] converter_data_i [M_CFG];
                logic                 tx_ready_o;
                logic [L-1:0]         tx_lane_valid_o;
                logic [7:0]           tx_lane_data_o [L];
                logic [L-1:0]         tx_lane_is_k_o;

                jesd204b_tx_top #(
                    .DW_OCTETS(DW), .L(L), .F(F_CFG), .K(K_CFG), .M(M_CFG), .N(N_CFG), .NP(NP_CFG), .S(S_CFG),
                    .SCR(SCR_CFG), .CS(CS_CFG), .HD(HD_CFG), .CF(CF_CFG), .DID(DID_CFG), .BID(BID_CFG),
                    .CGS_LEN(CGS_LEN_CFG), .XPORT_BUF_DEPTH(XPORT_BUF_DEPTH)
                ) u_tx (
                    .clk(clk), .rst_n(rst_n), .enable_i(enable_i),
                    .converter_data_i(converter_data_i),
                    .ready_o(tx_ready_o), .lane_valid_o(tx_lane_valid_o),
                    .lane_data_o(tx_lane_data_o), .lane_is_k_o(tx_lane_is_k_o)
                );

                logic                 rx_ready_o;
                logic [L-1:0]         rx_sync_n_o, rx_checksum_err_o, rx_param_mismatch_o, rx_overflow_o, rx_underflow_o;
                logic [M_CFG-1:0]     rx_converter_valid_o;
                logic [NP_CFG*8-1:0]  rx_converter_data_o [M_CFG];

                jesd204b_rx_top #(
                    .DW_OCTETS(DW), .L(L), .F(F_CFG), .K(K_CFG), .M(M_CFG), .N(N_CFG), .NP(NP_CFG), .S(S_CFG),
                    .SCR(SCR_CFG), .CS(CS_CFG), .HD(HD_CFG), .CF(CF_CFG), .ELASTIC_DEPTH(ELASTIC_DEPTH)
                ) u_rx (
                    .clk(clk), .rst_n(rst_n), .sysref_i(1'b0), .ilas_check_en_i(1'b1),
                    .lane_valid_i(tx_lane_valid_o), .lane_data_i(tx_lane_data_o), .lane_is_k_i(tx_lane_is_k_o),
                    .ready_o(rx_ready_o), .sync_n_o(rx_sync_n_o),
                    .checksum_err_o(rx_checksum_err_o), .param_mismatch_o(rx_param_mismatch_o),
                    .overflow_o(rx_overflow_o), .underflow_o(rx_underflow_o),
                    .converter_valid_o(rx_converter_valid_o), .converter_data_o(rx_converter_data_o)
                );

                integer          m, i;
                logic [47:0]     cyc_cnt;
                logic [47:0]     last_val [0:M_CFG-1];
                logic            first_seen [0:M_CFG-1];
                integer          pulse_count [0:M_CFG-1];
                logic            done;

                initial begin
                    rst_n    = 1'b0;
                    enable_i = 1'b0;
                    for (m = 0; m < M_CFG; m = m + 1) begin
                        converter_data_i[m] = '0;
                        last_val[m]          = 48'd0;
                        first_seen[m]        = 1'b0;
                        pulse_count[m]        = 0;
                    end
                    cyc_cnt = 48'd0;
                    done    = 1'b0;
                    repeat (3) @(posedge clk);
                    rst_n <= 1'b1;
                    #1;
                    enable_i <= 1'b1;

                    for (i = 0; i < RUN_CYCLES; i = i + 1) begin
                        cyc_cnt = cyc_cnt + 48'd1;
                        for (m = 0; m < M_CFG; m = m + 1)
                            converter_data_i[m] <= {8'(8'hA0 + m), cyc_cnt};
                        @(posedge clk);
                        #1;

                        `CHECK(rx_checksum_err_o === '0, "unexpected ILAS checksum error")
                        `CHECK(rx_param_mismatch_o === '0, "unexpected ILAS param mismatch")
                        `CHECK(rx_overflow_o === '0, "unexpected elastic_buffer overflow")
                        `CHECK(rx_underflow_o === '0, "unexpected elastic_buffer underflow")

                        for (m = 0; m < M_CFG; m = m + 1) begin
                            if (rx_converter_valid_o[m]) begin
                                `CHECK(rx_converter_data_o[m][55:48] === 8'(8'hA0 + m),
                                       "wrong converter identity byte in received sample")
                                if (first_seen[m]) begin
                                    `CHECK(rx_converter_data_o[m][47:0] > last_val[m],
                                           "received sample counter did not strictly increase (corruption/reorder/duplicate)")
                                end
                                last_val[m]   = rx_converter_data_o[m][47:0];
                                first_seen[m] = 1'b1;
                                pulse_count[m] = pulse_count[m] + 1;
                            end
                        end
                    end

                    `CHECK(tx_ready_o, "TX link never reached SYNCED on all lanes")
                    `CHECK(rx_ready_o, "RX buffer_release never latched (link never fully synced+released)")
                    for (m = 0; m < M_CFG; m = m + 1) begin
                        `CHECK(pulse_count[m] > 0, "a converter never produced a sample on the RX side")
                    end

                    done = 1'b1;
                end
            end
        end
    endgenerate

    initial begin
        wait (g_L[0].g_scr[0].done && g_L[0].g_scr[1].done &&
              g_L[1].g_scr[0].done && g_L[1].g_scr[1].done &&
              g_L[2].g_scr[0].done && g_L[2].g_scr[1].done);
        `TB_FINISH("tb_link_tx_rx_loopback")
    end

endmodule
