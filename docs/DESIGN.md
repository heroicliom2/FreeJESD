# Design notes

```
GTH ---> lane: octet align, CGS, ILAS, ---> elastic ---> sample ---> AXI-Stream
x N      character restore, descramble      buffer       unpack
                     |                         ^
SYSREF -> LMFC ----> link control (SYNC~, release)
AXI-Lite -> registers (own clock, handshake crossings)
```

Everything from the transceiver output to AXI-Stream runs on `core_clk`, the
250 MHz device clock. One clock is one frame (F = 2), so any K from 9 to 32
works, including 25. `s_axi_aclk` serves only the registers, so software can
report a missing FMC clock instead of hanging the bus.

## Where this differs from the specification v1.2.0

| Specification | Implementation | Reason |
| :-- | :-- | :-- |
| ILAS N validated as 14 | expects raw N = 15 (16 bits); resolution is a separate setting | the ADC14X250 advertises N = N' = 16 (datasheet table 4) |
| M = 1 | expects a raw M field of 1 | JESD204B encodes M as M-1, so one converter should read 0. The datasheet lists 1, and its checksum formula, 34 + (K-1) + SCR, only adds up with 1. To be confirmed on hardware; `ILAS_EXPECT` changes it |
| K from 1 to 32 | 9 to 32 | the standard needs F x K >= 17, and the ADC accepts 9 to 32 |
| Runtime F and N' | writable, but only 2 and 16 are accepted | the datapath is one two-octet frame per clock |
| 16 or 32-bit transceiver width | 16-bit only | 32 bits would split the K = 25 multiframe across words, the problem this core exists to avoid |
| 64-frame buffer absorbs skew | spread must stay below K/2 frames | phases are only known modulo K, see BRINGUP.md |
| Release on the next LMFC boundary | release at LMFC + RBD | a fixed boundary could fall inside the arrival spread |
| ILAS mismatch action not stated | reported; restarts the link only if `LINK_CTRL[3]` is set | lets the M question above be seen without blocking bring-up |

The divider argument for removing the 62.5 MHz clock holds for the LMK04826 and
LMK04828: from a 2500 MHz VCO it needs /40 and the device clock dividers stop at
/32. An LMK04821 with VCO1 / 2 = 1500 MHz could make it (/24).

Also worth knowing:

- The ILAS octet packing and checksum follow JESD204B's published field layout
  from general knowledge; the JEDEC text itself was not available.
- The sample is assumed left-justified, two zero bits last. The datasheet text
  says the frame is zero padded; the bit positions in its figure 35 could not
  be read and should be confirmed with the ADC's ramp pattern.
- Comma alignment is enabled only during code group sync. In user data, /F/
  (K28.7) followed by some characters contains a false comma.
- With scrambling, the first frame of user data is dropped on all lanes because
  it depends on the transmitter's scrambler seed.
