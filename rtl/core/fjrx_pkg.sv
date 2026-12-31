// SPDX-License-Identifier: CERN-OHL-P-2.0
// Shared constants and register bundles for the FreeJESD JESD204B receiver.
package fjrx_pkg;

    localparam logic [15:0] CORE_VERSION = 16'h0200;

    // 8b/10b control characters (decoded octet values, is_k = 1)
    localparam logic [7:0] CH_R = 8'h1C; // K28.0  start of ILAS multiframe
    localparam logic [7:0] CH_A = 8'h7C; // K28.3  end of multiframe
    localparam logic [7:0] CH_Q = 8'h9C; // K28.4  start of link configuration
    localparam logic [7:0] CH_K = 8'hBC; // K28.5  code group sync
    localparam logic [7:0] CH_F = 8'hFC; // K28.7  end of frame

    // This core processes exactly one two-octet frame per clock.
    localparam logic [7:0] FIXED_F  = 8'd2;
    localparam logic [7:0] FIXED_NP = 8'd16;
    // F*K >= 17 octets gives K >= 9 when F = 2.
    localparam logic [7:0] K_MIN = 8'd9;
    localparam logic [7:0] K_MAX = 8'd32;

    typedef struct packed {
        logic       soft_reset;
        logic       force_sync;
        logic       unified;        // all FMCs share SYNC~ and release point
        logic       ilas_strict;    // restart the link on an ILAS mismatch
        logic [7:0] f;
        logic [7:0] k;
        logic [7:0] n;              // converter resolution, not the ILAS N field
        logic [7:0] np;
        logic       sysref_negedge;
        logic       sysref_oneshot;
        logic [4:0] lmfc_offset;
        logic [7:0] lane_enable;
        logic [4:0] rbd;
        logic [4:0] sync_phase;
        logic       scr;
        logic [7:0] exp_did;
        logic [3:0] exp_bid;
        logic [7:0] exp_m_raw;      // raw ILAS M field
        logic [4:0] exp_n_raw;      // raw ILAS N field
    } cfg_t;

    // Bits of the per-lane ILAS mismatch mask
    localparam int MM_DID = 0;
    localparam int MM_BID = 1;
    localparam int MM_SCR = 2;
    localparam int MM_L   = 3;
    localparam int MM_F   = 4;
    localparam int MM_K   = 5;
    localparam int MM_M   = 6;
    localparam int MM_N   = 7;
    localparam int MM_NP  = 8;
    localparam int MM_CHK = 9;
    localparam int MM_W   = 10;

    typedef struct packed {
        logic            cgs;
        logic            ilas_done;
        logic            data;
        logic            overflow;      // sticky
        logic [2:0]      fail_cause;    // cause of the most recent lane failure
        logic [4:0]      arrival;       // LMFC phase at which data was ready
        logic [MM_W-1:0] mismatch;
        logic [15:0]     code_errs;
        logic [15:0]     align_errs;
        logic [111:0]    ilas;          // octet i at [8*i +: 8]
    } lane_status_t;

    typedef struct packed {
        logic        lmfc_aligned;
        logic        streaming;
        logic        sysref_misaligned; // sticky
        logic        param_invalid;
        logic        skew_err;          // sticky
        logic        sysref_half;
        logic        sysref_half_varied;// sticky
        logic [15:0] resync_count;
        logic [31:0] err_total;         // free running
    } link_status_t;

    // Lane failure causes
    localparam logic [2:0] FC_NONE    = 3'd0;
    localparam logic [2:0] FC_CODE    = 3'd1; // lost code group sync
    localparam logic [2:0] FC_NO_R    = 3'd2; // first character after /K/ was not /R/
    localparam logic [2:0] FC_ILAS    = 3'd3; // /R/, /Q/ or /A/ missing: usually wrong K
    localparam logic [2:0] FC_CONFIG  = 3'd4; // ILAS mismatch in strict mode
    localparam logic [2:0] FC_ALIGN   = 3'd5; // frame/multiframe alignment lost
    localparam logic [2:0] FC_REK     = 3'd6; // transmitter went back to /K/
    localparam logic [2:0] FC_GT      = 3'd7; // transceiver not ready

endpackage
