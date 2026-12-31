// SPDX-License-Identifier: CERN-OHL-P-2.0
// SYSREF capture and local multiframe clock (LMFC) counter.
//
// SYSREF must be source synchronous to clk and meet setup/hold at the selected
// capture edge; the registers here cannot make a timing violation deterministic.
// Falling-edge capture samples half a clock later than rising-edge capture.
module fjrx_lmfc (
    input  logic       clk,
    input  logic       rst_n,
    input  logic       restart,       // forget alignment, wait for a new SYSREF edge
    input  logic       sysref,
    input  logic       cfg_negedge,
    input  logic       cfg_oneshot,   // 1: align once, then only monitor
    input  logic [4:0] cfg_offset,    // LMFC count loaded by a SYSREF edge
    input  logic [4:0] cfg_k_m1,
    output logic [4:0] lmfc_cnt,
    output logic       aligned,
    output logic       realigned,     // pulse: a later edge moved the LMFC
    output logic       misaligned,    // pulse: a later edge disagreed with the LMFC
    output logic       half,          // SYSREF was already high half a clock before capture
    output logic       half_varied    // sticky: 'half' changed between edges
);
    (* ASYNC_REG = "TRUE" *) logic cap_p = 1'b1;
    (* ASYNC_REG = "TRUE" *) logic cap_n = 1'b1;
    logic cap_p_r = 1'b1;
    logic cap_n_r = 1'b1;
    logic cap_n_rr = 1'b1;
    logic s1, s2;

    always_ff @(posedge clk) cap_p <= sysref;
    always_ff @(negedge clk) cap_n <= sysref;

    always_ff @(posedge clk) begin
        cap_p_r  <= cap_p;
        cap_n_r  <= cap_n;
        cap_n_rr <= cap_n_r;
    end

    logic       edge_det, half_now;
    logic [4:0] cnt_inc;
    logic       half_seen;

    assign edge_det = s1 && !s2;
    assign cnt_inc  = (lmfc_cnt >= cfg_k_m1) ? 5'd0 : lmfc_cnt + 5'd1;

    always_ff @(posedge clk) begin
        if (!rst_n) begin
            s1 <= 1'b1; // a SYSREF that is already high is not an edge
            s2 <= 1'b1;
            half_now <= 1'b0;
        end else begin
            s1 <= cfg_negedge ? cap_n_r : cap_p_r;
            s2 <= s1;
            // Opposite-edge sample taken half a clock before the selected one
            half_now <= cfg_negedge ? cap_p_r : cap_n_rr;
        end
    end

    always_ff @(posedge clk) begin
        realigned  <= 1'b0;
        misaligned <= 1'b0;
        if (!rst_n || restart) begin
            lmfc_cnt    <= 5'd0;
            aligned     <= 1'b0;
            half        <= 1'b0;
            half_seen   <= 1'b0;
            half_varied <= 1'b0;
        end else begin
            lmfc_cnt <= cnt_inc;
            if (edge_det) begin
                aligned   <= 1'b1;
                half      <= half_now;
                half_seen <= 1'b1;
                if (half_seen && half != half_now) half_varied <= 1'b1;
                if (!aligned) begin
                    lmfc_cnt <= cfg_offset;
                end else if (cnt_inc != cfg_offset) begin
                    misaligned <= 1'b1;
                    if (!cfg_oneshot) begin
                        lmfc_cnt  <= cfg_offset;
                        realigned <= 1'b1;
                    end
                end
            end
        end
    end
endmodule
