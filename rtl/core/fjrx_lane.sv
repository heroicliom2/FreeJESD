// SPDX-License-Identifier: CERN-OHL-P-2.0
// Link layer for one lane: code group sync, ILAS tracking, alignment
// monitoring, character replacement and descrambling.
//
// Two octets (one F=2 frame) per clock. rx_data[7:0] is the octet received
// first, as on UltraScale+ GTH with 8b/10b decoding enabled.
module fjrx_lane (
    input  logic         clk,
    input  logic         rst_n,
    input  logic         clear,          // return to code group sync
    input  logic         sync_released,  // SYNC~ is high for this lane's group
    input  logic         cfg_scr,
    input  logic [4:0]   cfg_k_m1,
    input  logic         cfg_strict,
    input  logic [7:0]   exp_did,
    input  logic [3:0]   exp_bid,
    input  logic [7:0]   exp_m_raw,
    input  logic [4:0]   exp_n_raw,

    input  logic         rx_ready,
    input  logic [15:0]  rx_data,
    input  logic [1:0]   rx_charisk,
    input  logic [1:0]   rx_disperr,
    input  logic [1:0]   rx_notintable,
    output logic         rx_align_en,    // allow the transceiver to move its comma alignment

    output logic         cgs_ok,
    output logic         ilas_done,
    output logic         in_data,
    output logic         fail,           // level, held until clear
    output logic [2:0]   fail_cause,     // survives clear
    output logic [fjrx_pkg::MM_W-1:0] mismatch,
    output logic [111:0] ilas_cfg,
    output logic [1:0]   code_err_n,     // octets with a decode error this clock
    output logic         align_err,

    output logic         wr_valid,
    output logic         wr_user,        // sample data, not ILAS
    output logic [15:0]  wr_data,        // {first octet, second octet}
    output logic [2:0]   wr_err          // {alignment, not-in-table, disparity}
);
    import fjrx_pkg::*;

    typedef enum logic [2:0] {S_CGS, S_WAIT, S_ILAS, S_DATA, S_FAIL} state_t;
    state_t state;

    // Two pipeline stages: r is newest, p is one clock older.
    logic [15:0] r_d, p_d;
    logic [1:0]  r_k, p_k, r_de, p_de, r_ni, p_ni;
    logic        r_rdy;

    always_ff @(posedge clk) begin
        r_d  <= rx_data;       p_d  <= r_d;
        r_k  <= rx_charisk;    p_k  <= r_k;
        r_de <= rx_disperr;    p_de <= r_de;
        r_ni <= rx_notintable; p_ni <= r_ni;
        r_rdy <= rx_ready && rst_n;
    end

    // ---------------------------------------------------------------- CGS
    logic [1:0] r_bad, r_is_k, r_is_r;
    always_comb begin
        for (int i = 0; i < 2; i++) begin
            r_bad[i]  = r_de[i] || r_ni[i];
            r_is_k[i] = !r_bad[i] && r_k[i] && r_d[8*i +: 8] == CH_K;
            r_is_r[i] = !r_bad[i] && r_k[i] && r_d[8*i +: 8] == CH_R;
        end
    end

    logic [2:0] k_run;
    assign cgs_ok = k_run[2] || state == S_WAIT || state == S_ILAS || state == S_DATA;
    assign rx_align_en = state == S_CGS && !k_run[2];

    // ------------------------------------------------- frame-aligned word
    logic        phase;     // 1: frames start on the second octet of a word
    logic [15:0] w_d;       // [7:0] is the first octet of the frame
    logic [1:0]  w_k, w_de, w_ni, w_bad;
    always_comb begin
        w_d  = phase ? {r_d[7:0], p_d[15:8]} : p_d;
        w_k  = phase ? {r_k[0],  p_k[1]}  : p_k;
        w_de = phase ? {r_de[0], p_de[1]} : p_de;
        w_ni = phase ? {r_ni[0], p_ni[1]} : p_ni;
        w_bad = w_de | w_ni;
    end

    logic [4:0] fc;         // frame within multiframe
    logic [1:0] mf;         // ILAS multiframe
    logic       fc_last, active;
    assign fc_last = fc == cfg_k_m1;
    assign active  = state == S_ILAS || state == S_DATA;

    // Loss of code group sync: three invalid octets without four consecutive
    // valid ones in between.
    logic [1:0] inv_cnt, good_cnt, inv_nx, good_nx;
    logic       code_lost;
    always_comb begin
        inv_nx = inv_cnt; good_nx = good_cnt; code_lost = 1'b0;
        for (int i = 0; i < 2; i++) begin
            if (w_bad[i]) begin
                good_nx = 2'd0;
                if (inv_nx == 2'd2) code_lost = 1'b1;
                else inv_nx = inv_nx + 2'd1;
            end else if (inv_nx != 2'd0) begin
                if (good_nx == 2'd3) begin
                    inv_nx = 2'd0; good_nx = 2'd0;
                end else good_nx = good_nx + 2'd1;
            end
        end
    end

    // ILAS structure. A corrupted marker is not by itself a structure error.
    logic ilas_bad;
    always_comb begin
        ilas_bad = 1'b0;
        if (fc == 5'd0 && !w_bad[0] && !(w_k[0] && w_d[7:0] == CH_R)) ilas_bad = 1'b1;
        if (fc != 5'd0 && !w_bad[0] && w_k[0]) ilas_bad = 1'b1;
        if (fc_last && !w_bad[1] && !(w_k[1] && w_d[15:8] == CH_A)) ilas_bad = 1'b1;
        if (!fc_last && !w_bad[1] && w_k[1]
            && !(mf == 2'd1 && fc == 5'd0 && w_d[15:8] == CH_Q)) ilas_bad = 1'b1;
        if (mf == 2'd1 && fc == 5'd0 && !w_bad[1]
            && !(w_k[1] && w_d[15:8] == CH_Q)) ilas_bad = 1'b1;
    end

    // Alignment characters in user data. Valid places are the last octet of a
    // frame (/F/) and the last octet of a multiframe (/A/).
    logic al_good, al_bad, k_pair;
    always_comb begin
        al_good = !w_bad[1] && w_k[1]
                  && (w_d[15:8] == CH_F || (w_d[15:8] == CH_A && fc_last));
        al_bad  = (!w_bad[0] && w_k[0])
                  || (!w_bad[1] && w_k[1] && !al_good);
        k_pair  = !w_bad[0] && !w_bad[1] && w_k == 2'b11 && w_d == {CH_K, CH_K};
    end

    // Undo character replacement. With scrambling the replaced octet had the
    // same value as the control character, so only the flag is dropped.
    logic [7:0]  last_oct, oct1;
    logic [14:0] lfsr;
    logic [30:0] hist;
    logic [15:0] plain;
    always_comb begin
        oct1 = (al_good && !cfg_scr) ? last_oct : w_d[15:8];
        hist = {lfsr, w_d[7:0], oct1};
        // 1 + x^14 + x^15, most significant bit first, self-synchronising
        for (int i = 0; i < 16; i++)
            plain[i] = cfg_scr ? hist[i] ^ hist[i+14] ^ hist[i+15] : hist[i];
    end

    logic [1:0] al_bad_cnt;
    logic       k_pair_q, first_user;

    // ------------------------------------------------- configuration check
    logic [MM_W-1:0] mm;
    logic [7:0]      sum;
    logic [7:0]      o [14];
    always_comb begin
        for (int i = 0; i < 14; i++) o[i] = ilas_cfg[8*i +: 8];
        // FCHK is the sum of the fields, not of the packed octets
        sum = o[0] + {4'd0, o[1][7:4]} + {4'd0, o[1][3:0]}
            + {7'd0, o[2][6]} + {7'd0, o[2][5]} + {3'd0, o[2][4:0]}
            + {7'd0, o[3][7]} + {3'd0, o[3][4:0]}
            + o[4] + {3'd0, o[5][4:0]} + o[6]
            + {6'd0, o[7][7:6]} + {3'd0, o[7][4:0]}
            + {5'd0, o[8][7:5]} + {3'd0, o[8][4:0]}
            + {5'd0, o[9][7:5]} + {3'd0, o[9][4:0]}
            + {7'd0, o[10][7]} + {3'd0, o[10][4:0]} + o[11] + o[12];
        mm = '0;
        mm[MM_DID] = o[0]      != exp_did;
        mm[MM_BID] = o[1][3:0] != exp_bid;
        mm[MM_SCR] = o[3][7]   != cfg_scr;
        mm[MM_L]   = o[3][4:0] != 5'd0;
        mm[MM_F]   = o[4]      != FIXED_F - 8'd1;
        mm[MM_K]   = o[5][4:0] != cfg_k_m1;
        mm[MM_M]   = o[6]      != exp_m_raw;
        mm[MM_N]   = o[7][4:0] != exp_n_raw;
        mm[MM_NP]  = {3'd0, o[8][4:0]} != FIXED_NP - 8'd1;
        mm[MM_CHK] = o[13]     != sum;
    end

    always_ff @(posedge clk) begin
        wr_valid   <= 1'b0;
        wr_user    <= 1'b0;
        code_err_n <= 2'd0;
        align_err  <= 1'b0;
        wr_data    <= state == S_DATA ? plain : {w_d[7:0], w_d[15:8]};
        wr_err     <= {state == S_DATA && al_bad, |w_ni, |w_de};

        if (!rst_n) begin
            state      <= S_CGS;
            k_run      <= 3'd0;
            fail_cause <= FC_NONE;
            mismatch   <= '0;
            ilas_cfg   <= '0;
            phase      <= 1'b0;
            fc         <= 5'd0;
            mf         <= 2'd0;
            inv_cnt    <= 2'd0;
            good_cnt   <= 2'd0;
            al_bad_cnt <= 2'd0;
            k_pair_q   <= 1'b0;
            first_user <= 1'b0;
            last_oct   <= 8'd0;
            lfsr       <= 15'h7F80;
        end else if (clear) begin
            state <= S_CGS;
            k_run <= 3'd0;
        end else begin
            case (state)
                S_CGS: begin
                    if (&r_is_k)        k_run <= k_run[2] ? 3'd4 : k_run + 3'd2;
                    else if (r_is_k[1]) k_run <= 3'd1;
                    else                k_run <= 3'd0;
                    // 1 + 2 + 2 = 5 also has bit 2 set, so "4 or more" is k_run[2]
                    if (sync_released) state <= S_WAIT;
                end

                S_WAIT: begin
                    fc <= 5'd0; mf <= 2'd0;
                    inv_cnt <= 2'd0; good_cnt <= 2'd0;
                    al_bad_cnt <= 2'd0; k_pair_q <= 1'b0;
                    lfsr <= 15'h7F80;
                    code_err_n <= {1'b0, r_bad[0]} + {1'b0, r_bad[1]};
                    if (r_is_r[0]) begin
                        phase <= 1'b0; state <= S_ILAS;
                    end else if (!r_bad[0] && !r_is_k[0]) begin
                        state <= S_FAIL; fail_cause <= FC_NO_R;
                    end else if (r_is_r[1]) begin
                        phase <= 1'b1; state <= S_ILAS;
                    end else if (!r_bad[1] && !r_is_k[1]) begin
                        state <= S_FAIL; fail_cause <= FC_NO_R;
                    end
                end

                S_ILAS: begin
                    wr_valid <= 1'b1;
                    if (mf == 2'd1 && fc >= 5'd1 && fc <= 5'd7)
                        ilas_cfg[16*(fc-5'd1) +: 16] <= w_d;
                    if (mf == 2'd2 && fc == 5'd0) mismatch <= mm;
                    if (fc_last) begin
                        mf <= mf + 2'd1;
                        if (mf == 2'd3) begin
                            state <= S_DATA;
                            first_user <= 1'b1;
                        end
                    end
                    if (ilas_bad) begin
                        state <= S_FAIL; fail_cause <= FC_ILAS;
                    end else if (cfg_strict && mf == 2'd3 && |mismatch) begin
                        state <= S_FAIL; fail_cause <= FC_CONFIG;
                    end
                end

                S_DATA: begin
                    wr_valid   <= 1'b1;
                    first_user <= 1'b0;
                    // The first scrambled frame depends on the transmitter's
                    // seed, so it is dropped on every lane alike.
                    wr_user    <= !(cfg_scr && first_user);
                    lfsr       <= hist[14:0];
                    align_err  <= al_bad;
                    k_pair_q   <= k_pair;
                    if (al_bad)       al_bad_cnt <= al_bad_cnt + 2'd1;
                    else if (al_good) al_bad_cnt <= 2'd0;
                    if (k_pair && k_pair_q) begin
                        state <= S_FAIL; fail_cause <= FC_REK;
                    end else if (al_bad && al_bad_cnt == 2'd3) begin
                        state <= S_FAIL; fail_cause <= FC_ALIGN;
                    end
                end

                default: ;
            endcase

            if (active) begin
                fc         <= fc_last ? 5'd0 : fc + 5'd1;
                last_oct   <= oct1;
                inv_cnt    <= inv_nx;
                good_cnt   <= good_nx;
                code_err_n <= {1'b0, w_bad[0]} + {1'b0, w_bad[1]};
                if (code_lost) begin
                    state <= S_FAIL; fail_cause <= FC_CODE;
                end
            end
            if (!r_rdy) begin
                k_run <= 3'd0;
                if (state != S_CGS && state != S_FAIL) begin
                    state <= S_FAIL; fail_cause <= FC_GT;
                end
            end
        end
    end

    assign fail      = state == S_FAIL;
    assign in_data   = state == S_DATA;
    assign ilas_done = state == S_DATA;
endmodule
