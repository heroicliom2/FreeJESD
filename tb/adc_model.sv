// SPDX-License-Identifier: CERN-OHL-P-2.0
// ADC14X250 JESD204B transmitter model: L=1, M=1, F=2, S=1, N'=16.
// ILAS contents follow datasheet SLASE49B table 4, including its raw M value
// of 1 and N value of 15.
module adc_model #(
    parameter int LMFC_DELAY = 4
) (
    input  logic        clk,
    input  logic        sysref,
    input  logic        sync_n,
    input  logic [13:0] sample,      // two's complement
    input  logic [5:0]  k,
    input  logic        scr,
    input  logic [14:0] scr_seed,
    input  logic [7:0]  m_raw,
    input  logic        bad_fchk,
    input  logic        late_mf,     // start ILAS one multiframe late
    input  logic        force_k,
    input  logic [19:0] corrupt,     // XOR mask on the serial bits
    output logic [19:0] ser          // bit 0 is transmitted first
);
    import enc8b10b_pkg::*;
    typedef enum {CGS, WAIT_LMFC, ILAS, DATA} st_t;
    st_t         st = CGS;
    logic        sr_q = 1'b1, rd = 1'b0;
    logic [7:0]  sr_pipe = 0;
    int          cnt = 0, mf = 0, low = 0, skip = 0;
    int          n_repl = 0;         // characters replaced, for coverage
    logic [14:0] lfsr = 0;
    logic [7:0]  last = 0;
    logic        last_repl = 0;
    logic [7:0]  cfg [14];

    always_comb begin
        for (int i = 0; i < 14; i++) cfg[i] = 8'd0;
        cfg[3]  = {scr, 7'd0};
        cfg[4]  = 8'd1;
        cfg[5]  = 8'(k - 6'd1);
        cfg[6]  = m_raw;
        cfg[7]  = 8'd15;
        cfg[8]  = {3'd1, 5'd15};
        cfg[9]  = {3'd1, 5'd0};
        cfg[13] = 8'd33 + m_raw + 8'(k - 6'd1) + 8'(scr) + 8'(bad_fchk);
    end

    always @(posedge clk) begin : tx
        logic [7:0]  o [2];
        logic        kk [2];
        logic [10:0] e0, e1;
        logic [15:0] pay;
        logic        boundary, b;
        int          idx;

        sr_q    <= sysref;
        sr_pipe <= {sr_pipe[6:0], sysref && !sr_q};
        boundary = (cnt == k - 1) || sr_pipe[LMFC_DELAY-1];
        cnt      = boundary ? 0 : cnt + 1;
        low      = sync_n ? 0 : low + 1;

        if (low >= 4 || force_k) begin st = CGS; skip = 32'(late_mf); end
        else if (st == CGS && sync_n) st = WAIT_LMFC;
        if (boundary) begin
            if (st == WAIT_LMFC) begin
                if (skip > 0) skip--;
                else begin st = ILAS; mf = 0; end
            end else if (st == ILAS) begin
                mf++;
                if (mf == 4) begin st = DATA; lfsr = scr_seed; last_repl = 1; end
            end
        end

        kk[0] = 0; kk[1] = 0;
        case (st)
            ILAS: for (int i = 0; i < 2; i++) begin
                idx   = 2*cnt + i;
                o[i]  = 8'(idx + mf*2*k);
                if (idx == 0)            begin o[i] = 8'h1C; kk[i] = 1; end
                else if (idx == 2*k - 1) begin o[i] = 8'h7C; kk[i] = 1; end
                else if (mf == 1 && idx == 1)  begin o[i] = 8'h9C; kk[i] = 1; end
                else if (mf == 1 && idx <= 15) o[i] = cfg[idx-2];
            end
            DATA: begin
                pay = {sample, 2'b00};
                if (scr) for (int i = 15; i >= 0; i--) begin
                    b      = pay[i] ^ lfsr[13] ^ lfsr[14];
                    pay[i] = b;
                    lfsr   = {lfsr[13:0], b};
                end
                o[0] = pay[15:8]; o[1] = pay[7:0];
                if (scr) begin
                    kk[1] = (o[1] == 8'h7C && cnt == k-1) || (o[1] == 8'hFC && cnt != k-1);
                end else begin
                    if (o[1] == last && cnt == k-1) begin
                        o[1] = 8'h7C; kk[1] = 1;
                    end else if (o[1] == last && !last_repl) begin
                        o[1] = 8'hFC; kk[1] = 1;
                    end
                    last = pay[7:0];
                    last_repl = kk[1];
                end
                if (kk[1]) n_repl++;
            end
            default: begin o[0] = 8'hBC; o[1] = 8'hBC; kk[0] = 1; kk[1] = 1; end
        endcase
        e0 = encode(o[0], kk[0], rd);
        e1 = encode(o[1], kk[1], e0[10]);
        rd = e1[10];
        ser <= {e1[9:0], e0[9:0]} ^ corrupt;
    end
endmodule
