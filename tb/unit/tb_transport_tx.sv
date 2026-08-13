// SPDX-License-Identifier: CERN-OHL-P-2.0
// FreeJESD — JESD204B Open-Source IP Core
//
// Testbench: tb_transport_tx
// Implements: instructions/06-BUILD-ROADMAP.md Milestone 5 unit test for
// rtl/common/transport_tx.sv. Rather than hand-computing expected octet
// placement again (transport_tx.sv uses the exact same documented gidx
// mapping tb_transport_rx.sv already verified independently), this test
// wires transport_tx directly into the already-verified transport_rx.sv and
// checks the round trip: known per-converter sample sequences in, the same
// values back out. transport_rx.sv doesn't need transport_tx's lane_ctrl_o
// at all (it strips markers positionally, see its header), so only
// lane_valid_o/lane_data_o are connected.
//
// Because the pipeline (transport_tx's own 1-cycle latency, then
// transport_rx's own 1-cycle latency) delays converter_valid_o pulses by a
// couple of cycles relative to when a given frame's samples were driven into
// converter_data_i, this test doesn't correlate a pulse to "whichever frame
// the driver loop currently thinks it's on" — it precomputes every frame's
// expected sample values up front and checks each converter's pulses
// in-order against its own per-converter expected-value queue (a fixed-size
// array + pop index, since each converter completes exactly one sample/frame
// at S=1, avoiding any dependency on iverilog's queue-type support).
//
// Swept across L in {1,2,4} x DW_OCTETS in {2,4,8}, same F=8/NP=7/S=1/M=L
// configuration tb_transport_rx.sv uses (so (F-1)*L == M*S*NP holds
// uniformly across the sweep).

`timescale 1ns/1ps

module tb_transport_tx;

    integer error_count = 0;
    `TB_WATCHDOG(2000000)

    localparam int F       = 8;
    localparam int S       = 1;
    localparam int NP      = 7;
    localparam int NFRAMES = 3;

    logic clk = 1'b0;
    always #5 clk = ~clk;

    function automatic logic [7:0] expected_byte(input int conv, input int frame, input int byte_idx);
        expected_byte = 8'((conv * 23 + frame * 11 + byte_idx * 5 + 3) & 32'h000000FF);
    endfunction

    function automatic logic [NP*8-1:0] expected_sample(input int conv, input int frame);
        logic [NP*8-1:0] w;
        for (int b = 0; b < NP; b = b + 1) begin
            w[NP*8-1-b*8 -: 8] = expected_byte(conv, frame, b);
        end
        expected_sample = w;
    endfunction

    genvar gL, gdw;
    generate
        for (gL = 0; gL < 3; gL = gL + 1) begin : g_L
            localparam int L = (gL == 0) ? 1 : (gL == 1) ? 2 : 4;
            localparam int M = L;

            for (gdw = 0; gdw < 3; gdw = gdw + 1) begin : g_dw
                localparam int DW = (gdw == 0) ? 2 : (gdw == 1) ? 4 : 8;
                localparam int WORDS_PER_FRAME = F / DW;

                logic             rst_n;
                logic [L-1:0]     tx_enable_i;
                logic [NP*8-1:0]  converter_data_i [M];
                logic [L-1:0]     tx_lane_valid_o;
                logic [DW*8-1:0]  tx_lane_data_o [L];
                logic [DW-1:0]    tx_lane_ctrl_o [L];

                transport_tx #(.DW_OCTETS(DW), .L(L), .F(F), .M(M), .S(S), .NP(NP)) u_tx (
                    .clk(clk), .rst_n(rst_n),
                    .enable_i(tx_enable_i), .converter_data_i(converter_data_i),
                    .lane_valid_o(tx_lane_valid_o), .lane_data_o(tx_lane_data_o), .lane_ctrl_o(tx_lane_ctrl_o)
                );

                logic [M-1:0]     rx_converter_valid_o;
                logic [NP*8-1:0]  rx_converter_data_o [M];

                transport_rx #(.DW_OCTETS(DW), .L(L), .F(F), .M(M), .S(S), .NP(NP)) u_rx (
                    .clk(clk), .rst_n(rst_n),
                    .lane_valid_i(tx_lane_valid_o), .lane_data_i(tx_lane_data_o),
                    .converter_valid_o(rx_converter_valid_o), .converter_data_o(rx_converter_data_o)
                );

                logic [NP*8-1:0] exp_val [0:M-1][0:NFRAMES-1];
                integer          pop_idx [0:M-1];
                integer          fr, wc, m, b;
                logic            done;

                initial begin
                    rst_n       = 1'b0;
                    tx_enable_i = '0;
                    for (m = 0; m < M; m = m + 1) begin
                        converter_data_i[m] = '0;
                        pop_idx[m] = 0;
                        for (fr = 0; fr < NFRAMES; fr = fr + 1)
                            exp_val[m][fr] = expected_sample(m, fr);
                    end
                    done = 1'b0;
                    repeat (3) @(posedge clk);
                    rst_n <= 1'b1;
                    #1;

                    for (fr = 0; fr < NFRAMES; fr = fr + 1) begin
                        for (m = 0; m < M; m = m + 1) converter_data_i[m] <= exp_val[m][fr];

                        for (wc = 0; wc < WORDS_PER_FRAME; wc = wc + 1) begin
                            tx_enable_i <= {L{1'b1}};
                            @(posedge clk);
                            #1;

                            for (m = 0; m < M; m = m + 1) begin
                                if (rx_converter_valid_o[m]) begin
                                    `CHECK(pop_idx[m] < NFRAMES, "more converter_valid_o pulses than frames streamed")
                                    if (pop_idx[m] < NFRAMES) begin
                                        `CHECK(rx_converter_data_o[m] === exp_val[m][pop_idx[m]],
                                               "transport_tx->transport_rx round-trip sample mismatch")
                                    end
                                    pop_idx[m] = pop_idx[m] + 1;
                                end
                            end
                        end
                    end

                    tx_enable_i <= '0;
                    repeat (6) begin
                        @(posedge clk);
                        #1;
                        for (m = 0; m < M; m = m + 1) begin
                            if (rx_converter_valid_o[m]) begin
                                `CHECK(pop_idx[m] < NFRAMES, "stray converter_valid_o pulse after streaming ended")
                                if (pop_idx[m] < NFRAMES) begin
                                    `CHECK(rx_converter_data_o[m] === exp_val[m][pop_idx[m]],
                                           "transport_tx->transport_rx round-trip sample mismatch (drain)")
                                end
                                pop_idx[m] = pop_idx[m] + 1;
                            end
                        end
                    end

                    for (m = 0; m < M; m = m + 1) begin
                        `CHECK(pop_idx[m] == NFRAMES, "each converter must have completed exactly NFRAMES samples")
                    end

                    done = 1'b1;
                end
            end
        end
    endgenerate

    initial begin
        wait (g_L[0].g_dw[0].done && g_L[0].g_dw[1].done && g_L[0].g_dw[2].done &&
              g_L[1].g_dw[0].done && g_L[1].g_dw[1].done && g_L[1].g_dw[2].done &&
              g_L[2].g_dw[0].done && g_L[2].g_dw[1].done && g_L[2].g_dw[2].done);
        `TB_FINISH("tb_transport_tx")
    end

endmodule
