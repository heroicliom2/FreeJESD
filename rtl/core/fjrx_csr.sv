// SPDX-License-Identifier: CERN-OHL-P-2.0
// AXI4-Lite registers. Runs on s_axi_aclk so the processor can still read
// status when the FMC clock is missing. See docs/REGISTERS.md for the map.
module fjrx_csr #(
    parameter int LANES = 8
) (
    input  logic        aclk,
    input  logic        aresetn,
    input  logic [9:0]  s_axi_awaddr,
    input  logic        s_axi_awvalid,
    output logic        s_axi_awready,
    input  logic [31:0] s_axi_wdata,
    input  logic [3:0]  s_axi_wstrb,
    input  logic        s_axi_wvalid,
    output logic        s_axi_wready,
    output logic [1:0]  s_axi_bresp,
    output logic        s_axi_bvalid,
    input  logic        s_axi_bready,
    input  logic [9:0]  s_axi_araddr,
    input  logic        s_axi_arvalid,
    output logic        s_axi_arready,
    output logic [31:0] s_axi_rdata,
    output logic [1:0]  s_axi_rresp,
    output logic        s_axi_rvalid,
    input  logic        s_axi_rready,

    input  logic        core_clk,
    input  logic        core_rst_n,
    output logic [$bits(fjrx_pkg::cfg_t)-1:0] core_cfg,
    output logic        core_cfg_update,
    input  logic [$bits(fjrx_pkg::link_status_t)-1:0]       core_link,
    input  logic [LANES*$bits(fjrx_pkg::lane_status_t)-1:0] core_lanes
);
    import fjrx_pkg::*;

    localparam int CW  = $bits(cfg_t);
    localparam int GW  = $bits(link_status_t);
    localparam int LW  = $bits(lane_status_t);
    localparam logic [7:0] ALL_LANES = 8'((1 << LANES) - 1);

    // Register images, in address order from 0x04
    localparam logic [31:0] D_CTRL   = 32'h0000_0004;            // unified
    localparam logic [31:0] D_PARAM  = {8'd16, 8'd14, 8'd25, 8'd2};
    localparam logic [31:0] D_SYSREF = 32'h0;
    localparam logic [31:0] D_LANES  = {24'd0, ALL_LANES};
    localparam logic [31:0] D_TIMING = 32'h0;
    localparam logic [31:0] D_EXPECT = {3'd0, 5'd15, 8'd1, 4'd0, 4'd0, 8'd0};

    function automatic logic [CW-1:0] pack_cfg(
        input logic [31:0] ctrl, param, sref, lanes, timing, expect_);
        cfg_t c;
        c.soft_reset     = ctrl[0];
        c.force_sync     = ctrl[1];
        c.unified        = ctrl[2];
        c.ilas_strict    = ctrl[3];
        c.f              = param[7:0];
        c.k              = param[15:8];
        c.n              = param[23:16];
        c.np             = param[31:24];
        c.sysref_negedge = sref[0];
        c.sysref_oneshot = sref[1];
        c.lmfc_offset    = sref[12:8];
        c.lane_enable    = lanes[7:0];
        c.rbd            = timing[4:0];
        c.sync_phase     = timing[12:8];
        c.scr            = timing[16];
        c.exp_did        = expect_[7:0];
        c.exp_bid        = expect_[11:8];
        c.exp_m_raw      = expect_[23:16];
        c.exp_n_raw      = expect_[28:24];
        return c;
    endfunction

    localparam logic [CW-1:0] CFG_INIT =
        pack_cfg(D_CTRL, D_PARAM, D_SYSREF, D_LANES, D_TIMING, D_EXPECT);

    logic [31:0] r_ctrl, r_param, r_sysref, r_lanes, r_timing, r_expect;
    logic        dirty, cfg_taken;

    fjrx_cdc_bus #(.WIDTH(CW), .INIT(CFG_INIT)) u_cfg (
        .src_clk(aclk), .src_rst_n(aresetn),
        .src_data(pack_cfg(r_ctrl, r_param, r_sysref, r_lanes, r_timing, r_expect)),
        .send(dirty), .taken(cfg_taken),
        .dst_clk(core_clk), .dst_rst_n(core_rst_n),
        .dst_data(core_cfg), .dst_update(core_cfg_update));

    // Status is copied continuously; a stalled copy means core_clk is stopped.
    logic [GW+LANES*LW-1:0] snap;
    logic                   snap_new, snap_taken;
    fjrx_cdc_bus #(.WIDTH(GW + LANES*LW)) u_stat (
        .src_clk(core_clk), .src_rst_n(core_rst_n),
        .src_data({core_link, core_lanes}), .send(1'b1), .taken(snap_taken),
        .dst_clk(aclk), .dst_rst_n(aresetn),
        .dst_data(snap), .dst_update(snap_new));

    link_status_t g;
    assign g = snap[LANES*LW +: GW];

    logic [7:0] alive_cnt;
    logic       clk_alive;
    assign clk_alive = alive_cnt != 8'd0;
    always_ff @(posedge aclk) begin
        if (!aresetn)       alive_cnt <= 8'd0;
        else if (snap_new)  alive_cnt <= 8'd255;
        else if (clk_alive) alive_cnt <= alive_cnt - 8'd1;
    end

    // -------------------------------------------------------------- write
    logic        aw_full, w_full, do_write;
    logic [9:0]  aw_q;
    logic [31:0] wd_q, wmask;
    logic [3:0]  ws_q;

    assign s_axi_awready = !aw_full;
    assign s_axi_wready  = !w_full;
    assign s_axi_bresp   = 2'b00;
    assign s_axi_rresp   = 2'b00;
    assign do_write      = aw_full && w_full && !s_axi_bvalid;
    assign wmask = {{8{ws_q[3]}}, {8{ws_q[2]}}, {8{ws_q[1]}}, {8{ws_q[0]}}};

    always_ff @(posedge aclk) begin
        if (!aresetn) begin
            aw_full <= 1'b0; w_full <= 1'b0; s_axi_bvalid <= 1'b0;
            aw_q <= '0; wd_q <= '0; ws_q <= '0;
            r_ctrl   <= D_CTRL;   r_param  <= D_PARAM;  r_sysref <= D_SYSREF;
            r_lanes  <= D_LANES;  r_timing <= D_TIMING; r_expect <= D_EXPECT;
            dirty    <= 1'b0;
        end else begin
            if (s_axi_awvalid && s_axi_awready) begin
                aw_full <= 1'b1; aw_q <= s_axi_awaddr;
            end
            if (s_axi_wvalid && s_axi_wready) begin
                w_full <= 1'b1; wd_q <= s_axi_wdata; ws_q <= s_axi_wstrb;
            end
            if (s_axi_bvalid && s_axi_bready) s_axi_bvalid <= 1'b0;
            if (cfg_taken) dirty <= 1'b0;
            if (do_write) begin
                aw_full <= 1'b0; w_full <= 1'b0; s_axi_bvalid <= 1'b1;
                dirty <= 1'b1;
                case (aw_q[9:2])
                    8'h01: r_ctrl   <= (r_ctrl   & ~wmask) | (wd_q & wmask);
                    8'h02: r_param  <= (r_param  & ~wmask) | (wd_q & wmask);
                    8'h03: r_sysref <= (r_sysref & ~wmask) | (wd_q & wmask);
                    8'h04: r_lanes  <= (r_lanes  & ~wmask) | (wd_q & wmask);
                    8'h07: r_timing <= (r_timing & ~wmask) | (wd_q & wmask);
                    8'h08: r_expect <= (r_expect & ~wmask) | (wd_q & wmask);
                    default: dirty <= dirty && !cfg_taken;
                endcase
            end
        end
    end

    // --------------------------------------------------------------- read
    logic [31:0]  err_base, rd_mux, lane_rd;
    logic [7:0]   v_cgs, v_ilas, v_data, v_ovf, v_mm;
    lane_status_t ls;

    always_comb begin
        v_cgs = '0; v_ilas = '0; v_data = '0; v_ovf = '0; v_mm = '0;
        lane_rd = 32'd0;
        for (int l = 0; l < LANES; l++) begin
            ls = snap[l*LW +: LW];
            v_cgs[l]  = ls.cgs;
            v_ilas[l] = ls.ilas_done;
            v_data[l] = ls.data;
            v_ovf[l]  = ls.overflow;
            v_mm[l]   = |ls.mismatch;
            if (s_axi_araddr[9:8] == 2'b01 && s_axi_araddr[7:5] == 3'(l)) begin
                case (s_axi_araddr[4:2])
                    3'd0: lane_rd = {6'd0, ls.mismatch, 3'd0, ls.arrival, 1'b0,
                                     ls.fail_cause, ls.overflow, ls.data,
                                     ls.ilas_done, ls.cgs};
                    3'd1: lane_rd = {ls.align_errs, ls.code_errs};
                    3'd4: lane_rd = ls.ilas[31:0];
                    3'd5: lane_rd = ls.ilas[63:32];
                    3'd6: lane_rd = ls.ilas[95:64];
                    3'd7: lane_rd = {16'd0, ls.ilas[111:96]};
                    default: lane_rd = 32'd0;
                endcase
            end
        end
        case (s_axi_araddr[9:2])
            8'h00: rd_mux = {CORE_VERSION, 8'd0, 8'(LANES)};
            8'h01: rd_mux = r_ctrl;
            8'h02: rd_mux = r_param;
            8'h03: rd_mux = r_sysref;
            8'h04: rd_mux = r_lanes;
            8'h05: rd_mux = {clk_alive, |v_mm, |v_ovf, g.skew_err, g.param_invalid,
                             g.sysref_misaligned, g.streaming, g.lmfc_aligned,
                             v_data, v_ilas, v_cgs};
            8'h06: rd_mux = g.err_total - err_base;
            8'h07: rd_mux = r_timing;
            8'h08: rd_mux = r_expect;
            8'h09: rd_mux = {14'd0, g.sysref_half_varied, g.sysref_half, g.resync_count};
            default: rd_mux = lane_rd;
        endcase
    end

    assign s_axi_arready = !s_axi_rvalid;
    always_ff @(posedge aclk) begin
        if (!aresetn) begin
            s_axi_rvalid <= 1'b0; s_axi_rdata <= 32'd0; err_base <= 32'd0;
        end else if (s_axi_arvalid && s_axi_arready) begin
            s_axi_rvalid <= 1'b1;
            s_axi_rdata  <= rd_mux;
            // Read-to-clear without losing errors that arrive meanwhile
            if (s_axi_araddr[9:2] == 8'h06) err_base <= g.err_total;
        end else if (s_axi_rready) begin
            s_axi_rvalid <= 1'b0;
        end
    end

    logic unused;
    assign unused = &{1'b0, snap_taken, s_axi_awaddr[1:0], s_axi_araddr[1:0], aw_q[1:0]};
endmodule
