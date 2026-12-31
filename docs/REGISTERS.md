# Registers

AXI4-Lite, 32-bit, clocked by `s_axi_aclk`. Offsets 0x00 to 0x18 follow the
IP specification; the rest are additions. Unlisted addresses read 0.

Writing any writable register restarts the link. A new SYSREF edge is needed
only if K, `SYSREF_CTRL` or the soft reset changed. Status lags the core by
about ten clocks.

| Offset | Name | Access | Reset | Bits |
| :-- | :-- | :-- | :-- | :-- |
| 0x00 | CORE_ID | R | | [31:16] version (0x0200), [7:0] number of lanes |
| 0x04 | LINK_CTRL | R/W | 0x4 | [0] soft reset (level), [1] force SYNC~ low, [2] unified FMC mode, [3] restart on ILAS mismatch |
| 0x08 | JESD_PARAM | R/W | 0x100E1902 | [7:0] F, [15:8] K, [23:16] N (sample resolution), [31:24] N' |
| 0x0C | SYSREF_CTRL | R/W | 0 | [0] capture on falling edge, [1] one-shot, [12:8] LMFC count loaded by SYSREF |
| 0x10 | LANE_ENABLE | R/W | all | [7:0] lane mask: 0x0F one FMC, 0xFF two |
| 0x14 | LINK_STATUS | R | | see below |
| 0x18 | ERR_COUNT | R, clears | 0 | decode and alignment errors since the last read, all lanes |
| 0x1C | LINK_TIMING | R/W | 0 | [4:0] RBD, [12:8] SYNC~ release phase, [16] descrambler on |
| 0x20 | ILAS_EXPECT | R/W | 0x0F010000 | [7:0] DID, [11:8] BID, [23:16] raw M field, [28:24] raw N field |
| 0x24 | SYSREF_STATUS | R | | [15:0] link restarts, [16] SYSREF was already high half a clock before capture, [17] bit 16 has changed (sticky) |

The core is built for F = 2 and N' = 16. Other values, K outside 9 to 32, N
outside 8 to 16, or an RBD, release phase or LMFC offset of K or more set
`param invalid` and hold SYNC~ low.

**LINK_STATUS**: [7:0] code group sync, [15:8] ILAS complete, [23:16] lane
delivering data, [24] LMFC aligned, [25] samples streaming, [26] SYSREF edge
off the LMFC (sticky), [27] param invalid, [28] lane skew error (sticky),
[29] buffer overflow (sticky), [30] ILAS mismatch, [31] core clock running.
Healthy with eight lanes: `0x83FFFFFF`. Sticky bits clear on any
configuration write.

## Per lane, at 0x100 + 0x20 x lane

| Offset | Bits |
| :-- | :-- |
| +0x00 | [0] CGS, [1] ILAS done, [2] data, [3] overflow, [6:4] last failure cause, [12:8] arrival phase, [25:16] ILAS mismatch mask |
| +0x04 | [15:0] decode errors, [31:16] alignment errors (saturate, clear on configuration write) |
| +0x10 to +0x1C | the 14 received ILAS octets, octet 0 in the lowest byte |

Failure causes: 1 lost code group sync, 2 first character after /K/ was not
/R/, 3 ILAS markers in the wrong place (usually a different K), 4 ILAS
mismatch in strict mode, 5 frame alignment lost, 6 transmitter returned to
/K/, 7 transceiver not ready.

Mismatch mask: 0 DID, 1 BID, 2 SCR, 3 L, 4 F, 5 K, 6 M, 7 N, 8 N', 9 checksum.
