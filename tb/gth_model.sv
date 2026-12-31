// SPDX-License-Identifier: CERN-OHL-P-2.0
// Behavioural stand-in for a GTH receiver: a delay in unit intervals, comma
// alignment to a 10-bit boundary and 8b/10b decoding. It is not a model of
// GTHE4_CHANNEL; analogue behaviour, CDR and reset sequencing are absent.
module gth_model (
    input  logic        clk,
    input  logic [19:0] ser,
    input  int          delay_ui,     // 0 to 1900
    input  logic        align_en,
    output logic [15:0] data,
    output logic [1:0]  charisk, disperr, notintable
);
    import enc8b10b_pkg::*;
    localparam int H = 2000;
    logic [H-1:0] hist = '0;          // higher index is later on the wire
    int           slip = 0;
    logic         rd = 0;
    logic [9:0]   tab [1024];         // {in RD+ column, in RD- column, octet}
    logic         tab_k [1024];

    initial begin : build
        logic [10:0] e;
        for (int i = 0; i < 1024; i++) begin tab[i] = '0; tab_k[i] = 0; end
        for (int kk = 0; kk < 2; kk++)
            for (int i = 0; i < 256; i++)
                if (kk == 0 || i[4:0] == 5'd28)
                    for (int r = 0; r < 2; r++) begin
                        e = encode(8'(i), kk[0], r[0]);
                        tab[e[9:0]][7:0] = 8'(i);
                        tab[e[9:0]][8+r] = 1'b1;
                        tab_k[e[9:0]]    = kk[0];
                    end
        slip = $urandom_range(9);
    end

    always @(posedge clk) begin : rx
        int         base;
        logic [6:0] c;
        logic [9:0] s;
        hist = {ser, hist[H-1:20]};
        base = H - 40 - delay_ui;
        if (align_en)
            for (int p = 0; p < 20; p++) begin
                c = hist[base+p +: 7];
                if (c == 7'b1111100 || c == 7'b0000011) slip = p % 10;
            end
        for (int i = 0; i < 2; i++) begin
            s = hist[base + slip + 10*i +: 10];
            data[8*i +: 8] <= tab[s][7:0];
            charisk[i]     <= tab_k[s];
            notintable[i]  <= tab[s][9:8] == 2'b00;
            disperr[i]     <= tab[s][9:8] != 2'b00 && !tab[s][8+rd];
            // Running disparity follows each sub-block, so it recovers from a
            // bit error at the next unbalanced one (IEEE 802.3 36.2.4.4).
            // Bit 0 is 'a': 6'b111000 below is abcdei = 000111.
            if ($countones(s[5:0]) > 3 || s[5:0] == 6'b111000) rd = 1;
            else if ($countones(s[5:0]) < 3 || s[5:0] == 6'b000111) rd = 0;
            if ($countones(s[9:6]) > 2 || s[9:6] == 4'b1100) rd = 1;
            else if ($countones(s[9:6]) < 2 || s[9:6] == 4'b0011) rd = 0;
        end
    end
endmodule
