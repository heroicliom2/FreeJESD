// SPDX-License-Identifier: CERN-OHL-P-2.0
// Receiver with GTH transceivers for one or two 4-ADC FMC cards.
//
// NOT YET BUILT OR SIMULATED. Pin locations belong to the FMC card design and
// are left to the user's XDC (template: vivado/zcu102_template.xdc).
//
// The core clock always comes from FMC0's 250 MHz reference. FMC1 must be
// phase locked to it (shared 10 MHz, LMK0482x in zero-delay mode).
module open_jesd204b_rx_zcu102 #(
    parameter int FMCS = 2,
    localparam int LANES = 4 * FMCS
) (
    input  logic [FMCS-1:0]     refclk_p, refclk_n,     // GBTCLK0_M2C, 250 MHz
    input  logic                sysref_p, sysref_n,     // from FMC0, 10 MHz
    input  logic [LANES-1:0]    rx_p, rx_n,
    input  logic [LANES-1:0]    rx_polarity,
    output logic [FMCS-1:0]     sync_p, sync_n,

    output logic                core_clk,
    output logic [LANES*16-1:0] m_axis_tdata,
    output logic                m_axis_tvalid,
    output logic [LANES*4-1:0]  m_axis_tuser,

    input  logic                s_axi_aclk,             // 100 MHz, free running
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
    logic [FMCS-1:0]     refclk, refclk_div, sync_i;
    logic                sysref, clk_ok;
    logic [LANES-1:0]    rx_ready, rx_align_en;
    logic [LANES*16-1:0] rx_data;
    logic [LANES*2-1:0]  rx_charisk, rx_disperr, rx_notintable;

    for (genvar f = 0; f < FMCS; f++) begin : g_fmc
        // REFCLK_HROW_CK_SEL = 00: ODIV2 carries the undivided clock
        IBUFDS_GTE4 #(.REFCLK_EN_TX_PATH(1'b0), .REFCLK_HROW_CK_SEL(2'b00),
                      .REFCLK_ICNTL_RX(2'b00)) u_ref (
            .I(refclk_p[f]), .IB(refclk_n[f]), .CEB(1'b0),
            .O(refclk[f]), .ODIV2(refclk_div[f]));

        OBUFDS u_sync (.I(sync_i[f]), .O(sync_p[f]), .OB(sync_n[f]));

        fjrx_gth_quad #(.FMC(f)) u_quad (
            .refclk(refclk[f]), .core_clk, .core_clk_ready(clk_ok),
            .freerun_clk(s_axi_aclk), .reset(!s_axi_aresetn),
            .rx_p(rx_p[4*f +: 4]), .rx_n(rx_n[4*f +: 4]),
            .rx_align_en(rx_align_en[4*f +: 4]), .rx_polarity(rx_polarity[4*f +: 4]),
            .rx_ready(rx_ready[4*f +: 4]), .rx_data(rx_data[64*f +: 64]),
            .rx_charisk(rx_charisk[8*f +: 8]), .rx_disperr(rx_disperr[8*f +: 8]),
            .rx_notintable(rx_notintable[8*f +: 8]));
    end

    BUFG_GT u_bufg (.I(refclk_div[0]), .CE(1'b1), .CEMASK(1'b0), .CLR(1'b0),
                    .CLRMASK(1'b0), .DIV(3'b000), .O(core_clk));

    logic [3:0] clk_seen = '0;
    always_ff @(posedge core_clk) if (!clk_seen[3]) clk_seen <= clk_seen + 4'd1;
    assign clk_ok = clk_seen[3];

    IBUFDS u_sysref (.I(sysref_p), .IB(sysref_n), .O(sysref));

    open_jesd204b_rx #(.LANES(LANES), .LANES_PER_FMC(4)) u_core (
        .core_clk, .sysref, .rx_ready, .rx_data, .rx_charisk, .rx_disperr,
        .rx_notintable, .rx_align_en, .sync_n(sync_i),
        .m_axis_tdata, .m_axis_tvalid, .m_axis_tuser,
        .s_axi_aclk, .s_axi_aresetn, .s_axi_awaddr, .s_axi_awvalid, .s_axi_awready,
        .s_axi_wdata, .s_axi_wstrb, .s_axi_wvalid, .s_axi_wready, .s_axi_bresp,
        .s_axi_bvalid, .s_axi_bready, .s_axi_araddr, .s_axi_arvalid, .s_axi_arready,
        .s_axi_rdata, .s_axi_rresp, .s_axi_rvalid, .s_axi_rready);
endmodule
