// SPDX-License-Identifier: CERN-OHL-P-2.0
// Per-lane deskew buffer. Filling starts with the first ILAS frame; reading
// starts when the link controller releases all lanes together. Both sides run
// on the same clock, so the fill level is constant after release.
module fjrx_elastic_buffer #(
    parameter int WIDTH = 20,
    parameter int DEPTH = 64            // power of two, larger than the maximum K
) (
    input  logic             clk,
    input  logic             rst_n,
    input  logic             clear,
    input  logic             wr_valid,
    input  logic [WIDTH-1:0] wr_data,
    input  logic             rd_en,
    output logic             started,
    output logic             overflow,  // pulse
    output logic             rd_valid,
    output logic [WIDTH-1:0] rd_data
);
    localparam int AW = $clog2(DEPTH);
    (* ram_style = "distributed" *) logic [WIDTH-1:0] mem [DEPTH];
    logic [AW:0] wp, rp;
    logic        full;

    assign full = (wp ^ rp) == {1'b1, {AW{1'b0}}};

    always_ff @(posedge clk) if (wr_valid) mem[wp[AW-1:0]] <= wr_data;

    always_ff @(posedge clk) begin
        rd_data  <= mem[rp[AW-1:0]];
        if (!rst_n || clear) begin
            wp <= '0; rp <= '0;
            started <= 1'b0; overflow <= 1'b0; rd_valid <= 1'b0;
        end else begin
            overflow <= wr_valid && full && !rd_en;
            rd_valid <= rd_en;
            if (wr_valid) begin
                wp <= wp + 1'b1;
                started <= 1'b1;
            end
            if (rd_en) rp <= rp + 1'b1;
        end
    end
endmodule
