// SPDX-License-Identifier: CERN-OHL-P-2.0
// Moves a bus between clock domains with a two-phase handshake. A transfer
// starts whenever 'send' is high and the previous one has finished.
module fjrx_cdc_bus #(
    parameter int WIDTH = 8,
    parameter logic [WIDTH-1:0] INIT = '0
) (
    input  logic             src_clk,
    input  logic             src_rst_n,
    input  logic [WIDTH-1:0] src_data,
    input  logic             send,
    output logic             taken,      // src_data was captured this clock
    input  logic             dst_clk,
    input  logic             dst_rst_n,
    output logic [WIDTH-1:0] dst_data,
    output logic             dst_update  // dst_data has just changed
);
    logic [WIDTH-1:0] hold;
    logic req, ack;
    (* ASYNC_REG = "TRUE" *) logic [1:0] req_s;
    (* ASYNC_REG = "TRUE" *) logic [1:0] ack_s;

    assign taken = send && req == ack_s[1];

    always_ff @(posedge src_clk) begin
        if (!src_rst_n) begin
            req <= 1'b0; ack_s <= 2'b00; hold <= INIT;
        end else begin
            ack_s <= {ack_s[0], ack};
            if (taken) begin
                hold <= src_data;
                req  <= !req;
            end
        end
    end

    always_ff @(posedge dst_clk) begin
        dst_update <= 1'b0;
        if (!dst_rst_n) begin
            ack <= 1'b0; req_s <= 2'b00; dst_data <= INIT;
        end else begin
            req_s <= {req_s[0], req};
            if (req_s[1] != ack) begin
                dst_data   <= hold;
                dst_update <= 1'b1;
                ack        <= req_s[1];
            end
        end
    end
endmodule
