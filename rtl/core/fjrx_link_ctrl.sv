// SPDX-License-Identifier: CERN-OHL-P-2.0
// SYNC~ and elastic-buffer release for one group of lanes (one FMC, or all
// lanes in unified mode).
//
// Release rule: every lane must arrive between two consecutive release points.
// If a release point passes with only some lanes present, at least one ADC
// started ILAS in a different multiframe (or RBD sits inside the arrival
// spread). Waiting for the late lanes would leave the early ones K samples
// off, so the link restarts and skew_err is raised instead.
module fjrx_link_ctrl #(
    parameter int LANES = 8
) (
    input  logic             clk,
    input  logic             rst_n,
    input  logic             hold,        // configuration, SYSREF or parameters not ready
    input  logic             restart,
    input  logic             force_sync,
    input  logic [LANES-1:0] mask,
    input  logic [4:0]       lmfc_cnt,
    input  logic [4:0]       cfg_rbd,
    input  logic [4:0]       cfg_sync_phase,
    input  logic [LANES-1:0] cgs_ok,
    input  logic [LANES-1:0] fail,
    input  logic [LANES-1:0] overflow,
    input  logic [LANES-1:0] started,
    output logic             sync_n,
    output logic             clear,
    output logic             released,
    output logic             skew_err,    // pulse
    output logic             resync       // pulse: an established SYNC~ was withdrawn
);
    typedef enum logic [2:0] {G_CLEAR, G_CGS, G_ILAS, G_SKEW, G_RUN} state_t;
    state_t     state;
    logic [1:0] low_ticks;
    logic [5:0] wait_ticks;
    logic       sync_tick, rel_tick, bad, skew_done;

    assign sync_tick = lmfc_cnt == cfg_sync_phase;
    assign rel_tick  = lmfc_cnt == cfg_rbd;
    assign bad       = restart || force_sync || |((fail | overflow) & mask);

    always_ff @(posedge clk) begin
        skew_err <= 1'b0;
        resync   <= 1'b0;
        skew_done <= 1'b0;
        if (!rst_n || hold || mask == '0) begin
            state      <= G_CLEAR;
            sync_n     <= 1'b0;
            clear      <= 1'b1;
            released   <= 1'b0;
            low_ticks  <= 2'd0;
            wait_ticks <= 6'd0;
        end else begin
            case (state)
                G_CLEAR: begin
                    sync_n     <= 1'b0;
                    released   <= 1'b0;
                    clear      <= 1'b0;
                    low_ticks  <= 2'd0;
                    wait_ticks <= 6'd0;
                    state      <= G_CGS;
                end
                G_CGS: begin
                    // Low for at least two multiframes, which also covers the
                    // standard's minimum of 5 frames + 9 octets at K >= 9.
                    if (sync_tick) begin
                        if (low_ticks != 2'd2) low_ticks <= low_ticks + 2'd1;
                        else if (!force_sync && (cgs_ok & mask) == mask) begin
                            sync_n <= 1'b1;
                            state  <= G_ILAS;
                        end
                    end
                end
                G_ILAS: begin
                    if (rel_tick) begin
                        wait_ticks <= wait_ticks + 6'd1;
                        if ((started & mask) == mask) begin
                            released <= 1'b1;
                            state    <= G_RUN;
                        end else if ((started & mask) != '0) begin
                            skew_err <= 1'b1;
                            state    <= G_SKEW;
                        end
                    end
                end
                // One more multiframe, so the late lanes also record their
                // arrival phase and software can pick a better RBD.
                G_SKEW: if (rel_tick) skew_done <= 1'b1;
                default: ;
            endcase
            if ((state == G_ILAS || state == G_RUN || state == G_SKEW)
                && (bad || skew_done || &wait_ticks)) begin
                state    <= G_CLEAR;
                sync_n   <= 1'b0;
                clear    <= 1'b1;
                released <= 1'b0;
                resync   <= 1'b1;
            end else if (state == G_CGS && restart) begin
                state <= G_CLEAR;
                clear <= 1'b1;
            end
        end
    end
endmodule
