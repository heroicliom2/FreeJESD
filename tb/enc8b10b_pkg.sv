// SPDX-License-Identifier: CERN-OHL-P-2.0
// IEEE 802.3 clause 36 8b/10b encoder for simulation. Bit 0 of the symbol is
// 'a', the first bit on the wire.
package enc8b10b_pkg;
    function automatic logic [5:0] rev6(input logic [5:0] v);
        return {v[0], v[1], v[2], v[3], v[4], v[5]};
    endfunction
    function automatic logic [3:0] rev4(input logic [3:0] v);
        return {v[0], v[1], v[2], v[3]};
    endfunction

    // Returns {next running disparity, symbol[9:0]}; rd = 1 means positive.
    function automatic logic [10:0] encode(input logic [7:0] d, input logic k, input logic rd);
        logic [5:0] s6;   // abcdei, a leftmost, for negative disparity
        logic [3:0] s4;   // fghj
        logic       r, alt;
        logic [4:0] x;
        logic [2:0] y;
        x = d[4:0]; y = d[7:5];
        case (x)
            0: s6=6'b100111;  1: s6=6'b011101;  2: s6=6'b101101;  3: s6=6'b110001;
            4: s6=6'b110101;  5: s6=6'b101001;  6: s6=6'b011001;  7: s6=6'b111000;
            8: s6=6'b111001;  9: s6=6'b100101; 10: s6=6'b010101; 11: s6=6'b110100;
           12: s6=6'b001101; 13: s6=6'b101100; 14: s6=6'b011100; 15: s6=6'b010111;
           16: s6=6'b011011; 17: s6=6'b100011; 18: s6=6'b010011; 19: s6=6'b110010;
           20: s6=6'b001011; 21: s6=6'b101010; 22: s6=6'b011010; 23: s6=6'b111010;
           24: s6=6'b110011; 25: s6=6'b100110; 26: s6=6'b010110; 27: s6=6'b110110;
           28: s6=6'b001110; 29: s6=6'b101110; 30: s6=6'b011110; default: s6=6'b101011;
        endcase
        if (k) s6 = 6'b001111; // only K28.x is modelled
        r = rd;
        if ($countones(s6) != 3) begin
            if (rd) s6 = ~s6;
            r = !rd;
        end else if (x == 7 && !k && rd) s6 = 6'b000111;
        alt = !r ? (x == 17 || x == 18 || x == 20) : (x == 11 || x == 13 || x == 14);
        if (k) begin
            case (y)          // fghj following 001111
                0: s4=4'b0100; 1: s4=4'b1001; 2: s4=4'b0101; 3: s4=4'b0011;
                4: s4=4'b0010; 5: s4=4'b1010; 6: s4=4'b0110; default: s4=4'b1000;
            endcase
            if (rd) s4 = ~s4;
        end else begin
            case (y)          // negative disparity column
                0: s4=4'b1011; 1: s4=4'b1001; 2: s4=4'b0101; 3: s4=4'b1100;
                4: s4=4'b1101; 5: s4=4'b1010; 6: s4=4'b0110;
                default: s4 = alt ? 4'b0111 : 4'b1110;
            endcase
            if (r && ($countones(s4) != 2 || y == 3)) s4 = ~s4;
        end
        if ($countones(s4) != 2) r = !r;
        return {r, rev4(s4), rev6(s6)};
    endfunction
endpackage
