// SPDX-License-Identifier: CERN-OHL-P-2.0
// JESD204B Subclass 1 receiver core, vendor independent. Takes decoded 8b/10b
// octets (two per lane per clock) and outputs aligned samples.
//
// core_clk must be the ADC frame clock (250 MHz at 250 MSPS), taken from the
// same clock generator as SYSREF, never a recovered clock.
module open_jesd204b_rx #(
    parameter int LANES         = 8,    // 1 to 8, one ADC per lane
    parameter int LANES_PER_FMC = 4,
    parameter int FMCS          = (LANES + LANES_PER_FMC - 1) / LANES_PER_FMC
) (
    input  logic                core_clk,
    input  logic                sysref,

    input  logic [LANES-1:0]    rx_ready,
    input  logic [LANES*16-1:0] rx_data,        // [7:0] of each lane received first
    input  logic [LANES*2-1:0]  rx_charisk,
    input  logic [LANES*2-1:0]  rx_disperr,
    input  logic [LANES*2-1:0]  rx_notintable,
    output logic [LANES-1:0]    rx_align_en,

    output logic [FMCS-1:0]     sync_n,

    // Samples cannot be stalled, so there is no tready.
    output logic [LANES*16-1:0] m_axis_tdata,   // right-justified, sign-extended
    output logic                m_axis_tvalid,
    output logic [LANES*4-1:0]  m_axis_tuser,   // {alignment, overflow, not-in-table, disparity}

    input  logic                s_axi_aclk,
    input  logic                s_axi_aresetn,
    input  logic [9:0]          s_axi_awaddr,
    input  logic                s_axi_awvalid,
    output logic                s_axi_awready,
    input  logic [31:0]         s_axi_wdata,
    input  logic [3:0]          s_axi_wstrb,
    input  logic                s_axi_wvalid,
    output logic                s_axi_wready,
    output logic [1:0]          s_axi_bresp,
    output logic                s_axi_bvalid,
    input  logic                s_axi_bready,
    input  logic [9:0]          s_axi_araddr,
    input  logic                s_axi_arvalid,
    output logic                s_axi_arready,
    output logic [31:0]         s_axi_rdata,
    output logic [1:0]          s_axi_rresp,
    output logic                s_axi_rvalid,
    input  logic                s_axi_rready
);
    import fjrx_pkg::*;
    localparam int LW = $bits(lane_status_t);

    // Core reset follows the AXI reset and is released on core_clk.
    (* ASYNC_REG = "TRUE" *) logic [2:0] rst_s;
    logic rst_n;
    always_ff @(posedge core_clk or negedge s_axi_aresetn)
        if (!s_axi_aresetn) rst_s <= 3'b000;
        else                rst_s <= {rst_s[1:0], 1'b1};
    assign rst_n = rst_s[2];

    // ------------------------------------------------------ configuration
    logic [$bits(cfg_t)-1:0] cfg_bits;
    cfg_t        cfg, cfg_q;
    logic        cfg_update, cfg_update_q, param_bad, lmfc_restart;
    logic [4:0]  k_m1;
    logic [LANES-1:0] lane_en;

    assign cfg     = cfg_bits;
    assign k_m1    = 5'(cfg_q.k - 8'd1);
    assign lane_en = cfg_q.lane_enable[LANES-1:0];

    always_ff @(posedge core_clk) begin
        cfg_q        <= cfg;
        cfg_update_q <= cfg_update;
        param_bad    <= cfg.f != FIXED_F || cfg.np != FIXED_NP
                     || cfg.k < K_MIN || cfg.k > K_MAX
                     || cfg.n < 8'd8 || cfg.n > 8'd16
                     || {3'd0, cfg.lmfc_offset} >= cfg.k
                     || {3'd0, cfg.rbd}         >= cfg.k
                     || {3'd0, cfg.sync_phase}  >= cfg.k
                     || cfg.lane_enable == 8'd0
                     || (cfg.lane_enable & ~8'((1 << LANES) - 1)) != 8'd0;
        // Changing RBD or the lane mask must not need a fresh SYSREF edge,
        // because SYSREF may be one-shot.
        lmfc_restart <= !rst_n || cfg.soft_reset
                     || cfg.k != cfg_q.k
                     || cfg.sysref_negedge != cfg_q.sysref_negedge
                     || cfg.sysref_oneshot != cfg_q.sysref_oneshot
                     || cfg.lmfc_offset != cfg_q.lmfc_offset;
    end

    // --------------------------------------------------------------- LMFC
    logic [4:0] lmfc_cnt;
    logic lmfc_aligned, lmfc_realigned, lmfc_misaligned, sr_half, sr_half_var;

    fjrx_lmfc u_lmfc (
        .clk(core_clk), .rst_n, .restart(lmfc_restart), .sysref,
        .cfg_negedge(cfg_q.sysref_negedge), .cfg_oneshot(cfg_q.sysref_oneshot),
        .cfg_offset(cfg_q.lmfc_offset), .cfg_k_m1(k_m1),
        .lmfc_cnt, .aligned(lmfc_aligned), .realigned(lmfc_realigned),
        .misaligned(lmfc_misaligned), .half(sr_half), .half_varied(sr_half_var));

    // -------------------------------------------------------------- lanes
    logic [LANES-1:0] cgs_ok, ilas_done, in_data, fail, overflow, started;
    logic [LANES-1:0] rd_valid, rd_user, l_align_err, ovf_sticky, l_clear, l_rel, l_sync;
    logic [LANES*2-1:0]  l_code_n;
    logic [LANES*16-1:0] rd_data;
    logic [LANES*3-1:0]  rd_err;
    logic [LANES*LW-1:0] lane_status;

    for (genvar l = 0; l < LANES; l++) begin : g_lane
        logic            wr_valid, wr_user;
        logic [15:0]     wr_data;
        logic [2:0]      wr_err, fail_cause;
        logic [MM_W-1:0] mismatch;
        logic [111:0]    ilas_cfg;
        logic            started_q;
        logic [4:0]      arrival;
        logic [15:0]     code_errs, align_errs;
        lane_status_t    st;

        fjrx_lane u_lane (
            .clk(core_clk), .rst_n, .clear(l_clear[l] || !lane_en[l]),
            .sync_released(l_sync[l]), .cfg_scr(cfg_q.scr), .cfg_k_m1(k_m1),
            .cfg_strict(cfg_q.ilas_strict), .exp_did(cfg_q.exp_did),
            .exp_bid(cfg_q.exp_bid), .exp_m_raw(cfg_q.exp_m_raw),
            .exp_n_raw(cfg_q.exp_n_raw),
            .rx_ready(rx_ready[l]), .rx_data(rx_data[16*l +: 16]),
            .rx_charisk(rx_charisk[2*l +: 2]), .rx_disperr(rx_disperr[2*l +: 2]),
            .rx_notintable(rx_notintable[2*l +: 2]), .rx_align_en(rx_align_en[l]),
            .cgs_ok(cgs_ok[l]), .ilas_done(ilas_done[l]), .in_data(in_data[l]),
            .fail(fail[l]), .fail_cause, .mismatch, .ilas_cfg,
            .code_err_n(l_code_n[2*l +: 2]), .align_err(l_align_err[l]),
            .wr_valid, .wr_user, .wr_data, .wr_err);

        fjrx_elastic_buffer #(.WIDTH(20), .DEPTH(64)) u_buf (
            .clk(core_clk), .rst_n, .clear(l_clear[l] || !lane_en[l]),
            .wr_valid, .wr_data({wr_user, wr_err, wr_data}), .rd_en(l_rel[l]),
            .started(started[l]), .overflow(overflow[l]), .rd_valid(rd_valid[l]),
            .rd_data({rd_user[l], rd_err[3*l +: 3], rd_data[16*l +: 16]}));

        always_ff @(posedge core_clk) begin
            started_q <= started[l];
            // RBD may be set to this value or later (modulo K)
            if (started[l] && !started_q) arrival <= lmfc_cnt;
            if (overflow[l] && !l_clear[l]) ovf_sticky[l] <= 1'b1;
            if (code_errs[15:1] != '1) code_errs <= code_errs + 16'(l_code_n[2*l +: 2]);
            if (align_errs != '1)      align_errs <= align_errs + 16'(l_align_err[l]);
            if (!rst_n || cfg_update_q) begin
                ovf_sticky[l] <= 1'b0;
                code_errs     <= '0;
                align_errs    <= '0;
            end
            if (!rst_n) begin
                started_q <= 1'b0;
                arrival   <= '0;
            end
        end

        always_comb begin
            st.cgs        = cgs_ok[l];
            st.ilas_done  = ilas_done[l];
            st.data       = in_data[l] && l_rel[l];
            st.overflow   = ovf_sticky[l];
            st.fail_cause = fail_cause;
            st.arrival    = arrival;
            st.mismatch   = mismatch;
            st.code_errs  = code_errs;
            st.align_errs = align_errs;
            st.ilas       = ilas_cfg;
        end
        assign lane_status[l*LW +: LW] = st;
    end

    // -------------------------------------------------------- link control
    logic [FMCS-1:0] g_clear, g_rel, g_skew, g_resync;
    logic            hold;
    assign hold = cfg_q.soft_reset || param_bad || !lmfc_aligned || cfg_update_q
               || lmfc_restart;

    for (genvar g = 0; g < FMCS; g++) begin : g_fmc
        logic [LANES-1:0] mask;
        always_comb
            for (int l = 0; l < LANES; l++)
                mask[l] = lane_en[l] && (cfg_q.unified || l / LANES_PER_FMC == g);

        // In unified mode every controller sees the same inputs and so they
        // all move together.
        fjrx_link_ctrl #(.LANES(LANES)) u_ctrl (
            .clk(core_clk), .rst_n, .hold, .restart(lmfc_realigned),
            .force_sync(cfg_q.force_sync), .mask, .lmfc_cnt,
            .cfg_rbd(cfg_q.rbd), .cfg_sync_phase(cfg_q.sync_phase),
            .cgs_ok, .fail, .overflow, .started,
            .sync_n(sync_n[g]), .clear(g_clear[g]), .released(g_rel[g]),
            .skew_err(g_skew[g]), .resync(g_resync[g]));
    end

    for (genvar l = 0; l < LANES; l++) begin : g_map
        assign l_clear[l] = g_clear[l / LANES_PER_FMC];
        assign l_rel[l]   = g_rel[l / LANES_PER_FMC] && lane_en[l];
        assign l_sync[l]  = sync_n[l / LANES_PER_FMC];
    end

    // ------------------------------------------------------------- output
    // N-bit samples are left-justified in the 16-bit word, tail bits last.
    logic all_user;
    logic [4:0] shamt;
    assign all_user = &((rd_valid & rd_user & l_rel) | ~lane_en) && !hold;
    assign shamt    = 5'(8'd16 - cfg_q.n);

    always_ff @(posedge core_clk) begin
        m_axis_tvalid <= rst_n && all_user;
        for (int l = 0; l < LANES; l++) begin
            m_axis_tdata[16*l +: 16] <= lane_en[l]
                ? 16'($signed(rd_data[16*l +: 16]) >>> shamt) : 16'd0;
            m_axis_tuser[4*l +: 4]   <= lane_en[l]
                ? {rd_err[3*l+2], ovf_sticky[l], rd_err[3*l +: 2]} : 4'd0;
        end
    end

    // ------------------------------------------------------------- status
    link_status_t gs;
    logic [5:0]   err_now;
    always_comb begin
        err_now = '0;
        for (int l = 0; l < LANES; l++)
            err_now = err_now + 6'(l_code_n[2*l +: 2]) + 6'(l_align_err[l]);
    end

    logic [5:0]  err_q;
    logic [31:0] err_total;
    logic [15:0] resync_count;
    logic        misalign_sticky, skew_sticky;
    always_ff @(posedge core_clk) begin
        err_q     <= err_now;
        err_total <= err_total + 32'(err_q);
        if (|g_resync && resync_count != '1) resync_count <= resync_count + 16'd1;
        if (lmfc_misaligned) misalign_sticky <= 1'b1;
        if (|g_skew)         skew_sticky     <= 1'b1;
        if (!rst_n || cfg_update_q) begin
            resync_count    <= '0;
            misalign_sticky <= 1'b0;
            skew_sticky     <= 1'b0;
        end
        if (!rst_n) begin
            err_q     <= '0;
            err_total <= '0;
        end
    end

    always_comb begin
        gs.lmfc_aligned       = lmfc_aligned;
        gs.streaming          = m_axis_tvalid;
        gs.sysref_misaligned  = misalign_sticky;
        gs.param_invalid      = param_bad;
        gs.skew_err           = skew_sticky;
        gs.sysref_half        = sr_half;
        gs.sysref_half_varied = sr_half_var;
        gs.resync_count       = resync_count;
        gs.err_total          = err_total;
    end

    fjrx_csr #(.LANES(LANES)) u_csr (
        .aclk(s_axi_aclk), .aresetn(s_axi_aresetn),
        .s_axi_awaddr, .s_axi_awvalid, .s_axi_awready,
        .s_axi_wdata, .s_axi_wstrb, .s_axi_wvalid, .s_axi_wready,
        .s_axi_bresp, .s_axi_bvalid, .s_axi_bready,
        .s_axi_araddr, .s_axi_arvalid, .s_axi_arready,
        .s_axi_rdata, .s_axi_rresp, .s_axi_rvalid, .s_axi_rready,
        .core_clk, .core_rst_n(rst_n), .core_cfg(cfg_bits),
        .core_cfg_update(cfg_update), .core_link(gs), .core_lanes(lane_status));
endmodule
