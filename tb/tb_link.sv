// SPDX-License-Identifier: CERN-OHL-P-2.0
// Full-link test: ADC models -> skewed serial bits -> transceiver model -> core.
//
// Every ADC samples a common time counter, so each output sample states when it
// was taken. That gives a direct check of lane alignment (all lanes agree) and
// of deterministic latency (output time minus sample time never changes).
`timescale 1ns/1ps
module tb_link;
    parameter int LANES = 8;
    localparam int FMCS = (LANES + 3) / 4;
    localparam int ALL  = (1 << LANES) - 1;

    logic clk = 0, aclk = 0, clk_run = 1, aresetn = 0;
    always #2 if (clk_run) clk = !clk;
    always #5 aclk = !aclk;

    // ------------------------------------------------------------ stimulus
    int   now = 0;
    int   sr_period = 25, sr_phase = 0, sr_limit = 0; // limit: pulses left, <0 endless
    logic sysref = 0;
    real  sr_dly = 1.0;
    int   k = 25;
    logic scr = 0, slow = 0, bad_fchk = 0;
    logic [14:0]      seed = 15'h7F80;
    logic [7:0]       m_raw = 1;
    logic [LANES-1:0] late_mf = 0, force_k = 0, ready = '1;
    logic [19:0]      corrupt [LANES];
    int               delay_ui [LANES];
    logic [19:0]      ser [LANES];
    int               repl [LANES];

    always @(posedge clk) begin
        now <= now + 1;
        if ((now + sr_phase) % sr_period == 0 && sr_limit != 0) begin
            sysref <= #(sr_dly) 1'b1;
            if (sr_limit > 0) sr_limit--;
        end else if ((now + sr_phase) % sr_period == 4) sysref <= #(sr_dly) 1'b0;
    end

    function automatic logic [13:0] wave(input int t, input int l);
        return slow ? 14'((t >>> 4) * 7 + 1000*l) : 14'(t + 1000*l);
    endfunction

    // ----------------------------------------------------------------- DUT
    logic [LANES*16-1:0] rxd, tdata;
    logic [LANES*2-1:0]  rxk, rxde, rxni;
    logic [LANES-1:0]    align_en;
    logic [FMCS-1:0]     sync_n;
    logic                tvalid;
    logic [LANES*4-1:0]  tuser;
    logic [9:0]  awaddr = 0, araddr = 0;
    logic [31:0] wdata = 0, rdata;
    logic [3:0]  wstrb = 4'hF;
    logic awvalid = 0, awready, wvalid = 0, wready, bvalid, bready = 1;
    logic arvalid = 0, arready, rvalid, rready = 1;
    logic [1:0] bresp, rresp;

    genvar gl;
    generate for (gl = 0; gl < LANES; gl = gl + 1) begin : g
        logic [19:0] cor;
        int          dly;
        assign cor = corrupt[gl];
        assign dly = delay_ui[gl];
        adc_model u_adc (.clk, .sysref, .sync_n(sync_n[gl/4]), .sample(wave(now, gl)),
            .k(6'(k)), .scr, .scr_seed(seed), .m_raw, .bad_fchk, .late_mf(late_mf[gl]),
            .force_k(force_k[gl]), .corrupt(cor), .ser(ser[gl]));
        assign repl[gl] = u_adc.n_repl;
        gth_model u_gt (.clk, .ser(ser[gl]), .delay_ui(dly), .align_en(align_en[gl]),
            .data(rxd[16*gl +: 16]), .charisk(rxk[2*gl +: 2]),
            .disperr(rxde[2*gl +: 2]), .notintable(rxni[2*gl +: 2]));
    end endgenerate

    open_jesd204b_rx #(.LANES(LANES)) dut (
        .core_clk(clk), .sysref, .rx_ready(ready), .rx_data(rxd), .rx_charisk(rxk),
        .rx_disperr(rxde), .rx_notintable(rxni), .rx_align_en(align_en), .sync_n,
        .m_axis_tdata(tdata), .m_axis_tvalid(tvalid), .m_axis_tuser(tuser),
        .s_axi_aclk(aclk), .s_axi_aresetn(aresetn),
        .s_axi_awaddr(awaddr), .s_axi_awvalid(awvalid), .s_axi_awready(awready),
        .s_axi_wdata(wdata), .s_axi_wstrb(wstrb), .s_axi_wvalid(wvalid), .s_axi_wready(wready),
        .s_axi_bresp(bresp), .s_axi_bvalid(bvalid), .s_axi_bready(bready),
        .s_axi_araddr(araddr), .s_axi_arvalid(arvalid), .s_axi_arready(arready),
        .s_axi_rdata(rdata), .s_axi_rresp(rresp), .s_axi_rvalid(rvalid), .s_axi_rready(rready));

    // ------------------------------------------------------------- checker
    int errors = 0, checks = 0, good = 0, latency = -1, flagged = 0, unflagged = 0;
    logic [LANES-1:0] en = '1;
    logic expect_bad = 0;       // corrupted samples allowed if tuser flags them

    task automatic check(input logic ok, input string what);
        checks++;
        if (ok !== 1'b1) begin
            errors++;
            $display("FAIL @%0t: %s", $time, what);
        end
    endtask

    always @(negedge clk) if (tvalid === 1'b1) begin : mon
        logic [15:0] got;
        logic [13:0] want;
        if (latency < 0 && !slow) begin
            for (int l = LANES-1; l >= 0; l--) if (en[l])
                latency = (now - (32'(tdata[16*l +: 14]) - 1000*l)) & 'h3FFF;
        end
        for (int l = 0; l < LANES; l++) begin
            got  = tdata[16*l +: 16];
            want = wave(now - latency, l);
            if (!en[l]) begin
                if (got !== 16'd0) begin errors++; $display("FAIL disabled lane %0d not zero", l); end
            end else if (tuser[4*l +: 4] !== 4'd0) begin
                flagged++;
                if (!expect_bad) begin errors++; $display("FAIL @%0t: lane %0d tuser %b", $time, l, tuser[4*l +: 4]); end
            end else if (got !== {{2{want[13]}}, want}) begin
                if (expect_bad) unflagged++;
                else begin
                    errors++;
                    if (errors < 20) $display("FAIL @%0t: lane %0d got %h want %h", $time, l, got, want);
                end
            end else good++;
        end
    end

    // ---------------------------------------------------------- AXI access
    task automatic wr(input int a, input logic [31:0] d);
        @(posedge aclk); #1 awaddr = 10'(a); wdata = d; awvalid = 1; wvalid = 1;
        @(posedge aclk); while (!(awready && wready)) @(posedge aclk);
        #1 awvalid = 0; wvalid = 0;
        while (!bvalid) @(posedge aclk);
        repeat (12) @(posedge aclk);
    endtask
    logic [31:0] rv;
    task automatic rdreg(input int a);
        repeat (12) @(posedge aclk);     // let the status copy catch up
        #1 araddr = 10'(a); arvalid = 1;
        @(posedge aclk); while (!arready) @(posedge aclk);
        #1 arvalid = 0;
        while (!rvalid) @(negedge aclk);
        rv = rdata;
        @(posedge aclk);
    endtask

    localparam int CTRL='h04, PARAM='h08, SYSR='h0C, LEN='h10, STAT='h14, ERRC='h18,
                   TIMING='h1C, EXPCT='h20, SRSTAT='h24;
    int rbd = 0;
    logic neg = 0;

    task automatic wait_frames(input int n); repeat (n) @(posedge clk); endtask

    // Expect streaming with correct samples for a while
    task automatic streams(input string what);
        int g0, n;
        n = 0;
        while (tvalid !== 1'b1 && n < 6000) begin @(posedge clk); n++; end
        g0 = good;
        wait_frames(400);
        check(tvalid === 1'b1 && good - g0 >= 390 * $countones(en), {what, ": stream runs"});
    endtask
    task automatic silent(input string what);
        logic seen;
        wait_frames(50);
        seen = 0;
        repeat (3000) begin @(posedge clk); if (tvalid !== 1'b0) seen = 1; end
        check(!seen, {what, ": no samples"});
    endtask

    // The RBD procedure from docs/BRINGUP.md: read arrival phases, find the
    // widest gap between them and release a few frames after the last arrival.
    task automatic tune();
        int a [LANES];
        int best, gap, g_, nx;
        wait_frames(3000);
        for (int l = 0; l < LANES; l++) if (en[l]) begin rdreg('h100 + 'h20*l); a[l] = 32'(rv[12:8]); end
        gap = -1; best = 0;
        for (int l = 0; l < LANES; l++) if (en[l]) begin
            nx = k;
            for (int m = 0; m < LANES; m++) if (en[m]) begin
                g_ = (a[m] - a[l] + k) % k;
                if (g_ != 0 && g_ < nx) nx = g_;
            end
            if (nx > gap) begin gap = nx; best = a[l]; end
        end
        rbd = (best + (gap > 8 ? 4 : gap/2)) % k;
        wr(TIMING, {15'd0, scr, 11'd0, 5'(rbd)});
        latency = -1; // the old stream has stopped by now
    endtask

    int lat0, jit, r0;
    int ks [4];
    initial begin : main
        for (int l = 0; l < LANES; l++) begin corrupt[l] = 0; delay_ui[l] = 100; end
        repeat (5) @(posedge aclk);
        #1 aresetn = 1;

        $display("-- registers");
        rdreg('h00); check(rv === {16'h0200, 16'(LANES)}, "CORE_ID");
        rdreg(PARAM); check(rv === 32'h100E1902, "JESD_PARAM default F=2 K=25 N=14 N'=16");
        wr(EXPCT, 32'hFFFF_FFFF); wstrb = 4'b0100; wr(EXPCT, 32'h0001_0000); wstrb = 4'hF;
        rdreg(EXPCT); check(rv === 32'hFF01_FFFF, "write strobes");
        wr(EXPCT, 32'h0F01_0000);

        $display("-- no SYSREF: SYNC~ stays asserted");
        wait_frames(500);
        check(sync_n === '0 && tvalid === 1'b0, "link held before SYSREF");
        rdreg(STAT); check(!rv[24] && rv[31], "LMFC not aligned, clock alive");

        $display("-- bring-up, K=25, SYSREF 10 MHz");
        sr_limit = -1;
        tune(); streams("bring-up");
        lat0 = latency;
        $display("   sample-to-output latency in this model: %0d frames, RBD %0d", lat0, rbd);
        rdreg(STAT);
        check(rv === {8'b1000_0011, 8'(ALL), 8'(ALL), 8'(ALL)}, "LINK_STATUS healthy");
        for (int l = 0; l < LANES; l++) begin
            rdreg('h100 + 'h20*l); check(rv[25:16] === 10'd0, "ILAS matches");
            rdreg('h114 + 'h20*l); check(rv === 32'h0F011801, "ILAS octets 4-7");
        end
        rdreg(ERRC); check(rv === 0, "no errors counted");

        $display("-- 10 power cycles with varying transceiver latency");
        for (int c = 0; c < 10; c++) begin
            aresetn = 0; sr_limit = 0;
            for (int l = 0; l < LANES; l++) delay_ui[l] = 100 + $urandom_range(40);
            wait_frames(20 + $urandom_range(60));
            aresetn = 1; sr_limit = -1;
            wr(TIMING, 32'(rbd));
            streams("power cycle");
        end
        check(latency == lat0, "latency unchanged");

        // Arrival phases are known only modulo K, so skew has to stay below
        // half a multiframe (250 UI at K=25) for the RBD choice to be unique.
        $display("-- skew between FMCs / lanes");
        for (int c = 0; c < 5; c++) begin
            case (c) 0: jit = 16; 1: jit = -16; 2: jit = 7; 3: jit = 210; default: jit = 240; endcase
            wr(CTRL, 5);
            for (int l = 0; l < LANES; l++) delay_ui[l] = 100 + ((l >= LANES/2) ? jit : 0);
            wr(CTRL, 4);
            tune(); streams($sformatf("skew %0d UI", jit));
        end
        wr(CTRL, 5);
        for (int l = 0; l < LANES; l++) delay_ui[l] = 100;
        wr(CTRL, 4); tune(); streams("skew removed");
        check(latency == lat0, "latency back to first value");

        $display("-- character replacement");
        wr(CTRL, 5); r0 = repl[0]; slow = 1; wr(CTRL, 4);
        streams("replacement, unscrambled");
        check(repl[0] > r0 + 5, "replacement was exercised");
        wr(CTRL, 5); slow = 0;

        $display("-- scrambling, matching and foreign transmitter seed");
        scr = 1;
        for (int c = 0; c < 2; c++) begin
            seed = c == 0 ? 15'h7F80 : 15'h1234;
            wr(CTRL, 5); wr(TIMING, 32'h10000 | 32'(rbd)); wr(CTRL, 4);
            r0 = repl[0];
            streams("scrambled"); wait_frames(3000);
            check(repl[0] > r0, "scrambled replacement was exercised");
        end
        check(latency == lat0, "latency same with scrambling");
        rdreg('h100); check(rv[25:16] === 0, "ILAS matches with SCR=1");
        expect_bad = 1; wr(TIMING, 32'(rbd));
        rdreg('h100); wait_frames(600); rdreg('h100);
        check(rv[18], "SCR mismatch reported");
        scr = 0;
        wr(CTRL, 5); expect_bad = 0; wr(CTRL, 4); streams("scrambling off");

        $display("-- single bit errors are flagged and survived");
        rdreg(ERRC); rdreg(ERRC); check(rv === 0, "ERR_COUNT read-to-clear");
        rdreg(SRSTAT); r0 = 32'(rv[15:0]);
        expect_bad = 1; flagged = 0;
        for (int c = 0; c < 5; c++) begin
            wait_frames(200); @(negedge clk) corrupt[LANES-1] = 20'h1 << (3*c);
            @(negedge clk) corrupt[LANES-1] = 0;
        end
        wait_frames(300); expect_bad = 0;
        check(flagged >= 5, "tuser marks bit errors");
        streams("after bit errors");
        rdreg(ERRC); check(rv >= 5 && rv < 30, "bit errors counted");
        rdreg(SRSTAT); check(32'(rv[15:0]) == r0, $sformatf("no resync for isolated errors (%0d, was %0d)", rv[15:0], r0));

        $display("-- burst error forces resync and recovers with the same latency");
        expect_bad = 1; @(negedge clk) corrupt[0] = 20'h5A5A5; wait_frames(12); corrupt[0] = 0;
        wait_frames(300); expect_bad = 0;
        streams("after burst");
        rdreg(SRSTAT); check(32'(rv[15:0]) > r0, "resync counted");
        check(latency == lat0, "latency same after resync");

        $display("-- transmitter drops back to /K/");
        expect_bad = 1; force_k[0] = 1; wait_frames(60); force_k[0] = 0; wait_frames(100); expect_bad = 0;
        streams("after /K/");
        rdreg('h100); check(rv[6:4] === 3'd6, "cause: back to /K/");

        $display("-- transceiver loses lock");
        ready[0] = 0; silent("GT not ready"); check(sync_n[0] === 0, "SYNC~ asserted");
        ready[0] = 1; streams("GT ready again");

        $display("-- one ADC starts ILAS a multiframe late");
        late_mf[LANES-1] = 1; wr(CTRL, 5); wr(CTRL, 4);
        silent("late ILAS");
        rdreg(STAT); check(rv[28], "skew error flagged");
        late_mf = 0; streams("ILAS on time again");

        $display("-- ADC set to a different K");
        wr(CTRL, 5); k = 24; sr_period = 600; wr(CTRL, 4);
        silent("K mismatch");
        rdreg('h100); check(rv[6:4] === 3'd3, "cause: ILAS structure");
        k = 25; sr_period = 25; streams("K restored");

        $display("-- ILAS configuration mismatch");
        m_raw = 0; wr(CTRL, 5); wr(CTRL, 4); streams("report only");
        rdreg('h100); check(rv[25:16] === 10'h040, "only M reported");
        wr(CTRL, 32'hC); silent("strict mode");
        rdreg('h100); check(rv[6:4] === 3'd4, "cause: configuration");
        m_raw = 1; bad_fchk = 1; wr(CTRL, 4); wait_frames(1500);
        wr(CTRL, 5); wr(CTRL, 4); streams("bad checksum");
        rdreg('h100); check(rv[25:16] === 10'h200, "only checksum reported");
        bad_fchk = 0;

        $display("-- SYSREF moves: one-shot reports, continuous realigns");
        wr(SYSR, 2); streams("one-shot mode");
        sr_phase = 3; wait_frames(200);
        rdreg(STAT); check(rv[26], "misaligned SYSREF flagged");
        check(tvalid === 1'b1, "one-shot keeps streaming");
        sr_phase = 0; wait_frames(100); wr(SYSR, 0); streams("continuous mode");
        expect_bad = 1; sr_phase = 5; wait_frames(400); expect_bad = 0;
        rdreg(SRSTAT); check(rv[15:0] != 0, "continuous mode restarted the link");
        rdreg(STAT); check(rv[26], "misalignment flagged");
        sr_phase = 0; wait_frames(200); streams("SYSREF restored");
        check(latency == lat0, "latency same after SYSREF disturbance");

        $display("-- one-shot SYSREF: a single pulse is enough, RBD can change");
        sr_limit = 0; wait_frames(60); wr(SYSR, 2);
        silent("waiting for pulse"); sr_limit = 1; streams("single pulse");
        rbd = (rbd + 2) % k; wr(TIMING, 32'(rbd)); latency = -1; streams("RBD moved");
        check(latency == lat0 + 2, "RBD + 2 adds exactly 2 frames");
        rbd = (rbd + k - 2) % k; sr_limit = -1; wr(TIMING, 32'(rbd)); latency = lat0;

        $display("-- falling-edge SYSREF capture");
        sr_dly = 3.0; wr(SYSR, 0); streams("rising edge"); r0 = latency;
        rdreg(SRSTAT); check(rv[17:16] === 2'b00, "SYSREF rose in second half");
        sr_dly = 1.0; wait_frames(100); rdreg(SRSTAT);
        check(rv[17:16] === 2'b11, "half change reported");
        wr(SYSR, 1); latency = -1; tune(); streams("falling edge");
        wr(SYSR, 0); latency = -1; tune(); streams("rising edge again");
        check(latency == lat0, "latency restored");

        if (FMCS == 2) begin
            $display("-- single FMC on dual hardware");
            wr(CTRL, 5); ready = LANES'('h0F); wr(LEN, 32'h0F);
            en = LANES'('h0F); wr(CTRL, 4); streams("one FMC");
            rdreg(STAT); check(rv[23:0] === 24'h0F0F0F, "only four lanes up");
            wr(CTRL, 5); en = '1; ready = '1; wr(LEN, ALL); wr(CTRL, 4); streams("both FMCs");

            $display("-- independent SYNC~ per FMC");
            wr(CTRL, 0); streams("independent");
            expect_bad = 1; ready[LANES-1] = 0; wait_frames(300);
            check(sync_n === 2'b01, "only FMC1 resyncs");
            check(tvalid === 1'b0, "tvalid needs all lanes");
            ready[LANES-1] = 1; expect_bad = 0;
            streams("FMC1 back"); check(latency == lat0, "still sample aligned");
            wr(CTRL, 4); streams("unified");
            expect_bad = 1; ready[LANES-1] = 0; wait_frames(300);
            check(sync_n === 2'b00, "unified: both FMCs resync");
            ready[LANES-1] = 1; expect_bad = 0; streams("unified back");
        end

        $display("-- force SYNC~");
        wr(CTRL, 6); wait_frames(300); check(sync_n === '0, "SYNC~ forced low");
        rdreg(STAT); check(rv[7:0] === 8'(ALL), "CGS visible while forced");
        wr(CTRL, 4); streams("released");

        $display("-- other K values");
        ks[0] = 9; ks[1] = 16; ks[2] = 31; ks[3] = 32;
        for (int c = 0; c < 4; c++) begin
            wr(CTRL, 5); k = ks[c]; sr_period = k * (c == 0 ? 3 : 1);
            wr(TIMING, 0); wr(PARAM, 32'h100E0002 | (32'(k) << 8)); wait_frames(400); latency = -1; wr(CTRL, 4);
            tune(); streams($sformatf("K=%0d", k));
        end

        $display("-- invalid parameters hold the link");
        wr(PARAM, 32'h100E0802); rdreg(STAT); check(rv[27] && sync_n === '0, "K=8 rejected");
        wr(PARAM, 32'h100E1904); rdreg(STAT); check(rv[27] && sync_n === '0, "F=4 rejected");

        $display("-- registers answer without the FMC clock");
        @(negedge clk) clk_run = 0; repeat (400) @(posedge aclk);
        rdreg(STAT); check(!rv[31], "stopped clock reported");

        if (errors != 0) $fatal(1, "tb_link LANES=%0d: %0d errors", LANES, errors);
        $display("PASS tb_link LANES=%0d: %0d checks, %0d samples verified", LANES, checks, good);
        $finish;
    end

    initial begin #20ms; $fatal(1, "tb_link: timeout"); end
endmodule
