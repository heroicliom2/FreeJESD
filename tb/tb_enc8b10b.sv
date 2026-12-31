// SPDX-License-Identifier: CERN-OHL-P-2.0
// Checks the simulation encoder: published code words, uniqueness, disparity.
`timescale 1ns/1ps
module tb_enc8b10b;
    import enc8b10b_pkg::*;
    int errors = 0;
    logic [9:0] owner [1024];
    logic       used  [1024];

    task automatic known(input logic [7:0] d, input logic k, rd, input logic [9:0] abcdeifghj);
        logic [10:0] e;
        logic [9:0]  w;
        e = encode(d, k, rd);
        for (int i = 0; i < 10; i++) w[9-i] = e[i];
        if (w !== abcdeifghj) begin
            errors++; $display("FAIL %h k=%b rd=%b: %b expected %b", d, k, rd, w, abcdeifghj);
        end
    endtask

    initial begin : t
        logic [10:0] e;
        int ones;
        known(8'hBC, 1, 0, 10'b0011111010); known(8'hBC, 1, 1, 10'b1100000101);
        known(8'h1C, 1, 0, 10'b0011110100); known(8'h7C, 1, 0, 10'b0011110011);
        known(8'h9C, 1, 0, 10'b0011110010); known(8'hFC, 1, 0, 10'b0011111000);
        known(8'hB5, 0, 0, 10'b1010101010); known(8'h4A, 0, 0, 10'b0101010101);
        known(8'h00, 0, 0, 10'b1001110100); known(8'hF1, 0, 0, 10'b1000110111);
        known(8'hEB, 0, 1, 10'b1101001000);
        for (int i = 0; i < 1024; i++) used[i] = 0;
        for (int k = 0; k < 2; k++) for (int d = 0; d < 256; d++)
            if (k == 0 || d % 32 == 28) for (int r = 0; r < 2; r++) begin
                e = encode(8'(d), k[0], r[0]);
                ones = $countones(e[9:0]);
                if (!((ones == 5 && e[10] == r[0]) || (ones == 6 && !r[0] && e[10])
                      || (ones == 4 && r[0] && !e[10]))) begin
                    errors++; $display("FAIL disparity %h k=%0d rd=%0d", d, k, r);
                end
                if (used[e[9:0]] && owner[e[9:0]] != 10'(k*256 + d)) begin
                    errors++; $display("FAIL collision %h k=%0d", d, k);
                end
                used[e[9:0]] = 1; owner[e[9:0]] = 10'(k*256 + d);
            end
        if (errors != 0) $fatal(1, "tb_enc8b10b: %0d errors", errors);
        $display("PASS tb_enc8b10b");
        $finish;
    end
endmodule
