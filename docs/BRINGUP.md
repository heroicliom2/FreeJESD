# Bring-up with the ADC14X250

Not yet tried on hardware. ADC details are from TI datasheet SLASE49B.

## Converter and clock settings

1. LMK0482x: 250 MHz device clocks and 10 MHz SYSREF from one VCO.
2. ADC K = 25. The ADC resets to K = 32. Write 0x60, then 0x61, to `JESD_CTRL1`
   (0x0060): the first clears JESD_EN, which is required before changing K, the
   second sets it again. For scrambling use 0xE0, 0xE1 and set
   `LINK_TIMING[16]`.
3. Wait for `JESD_STATUS` (0x006C) bit 1, CAL_DONE, then enable SYSREF
   detection: write 0x85 to OM1 (0x0012). It is off by default. Keep bit 7 as
   you need it: 1 is two's complement, which the core's sign extension expects.

### Continuous SYSREF and the ADC's PLL calibration

The datasheet forbids SYSREF events during the ADC's PLL calibration (section
8.3.11.2). An edge that moves the ADC's frame clock starts that calibration,
which takes about 153,000 sample clocks (0.6 ms at 250 MSPS). A continuous
10 MHz SYSREF keeps sending edges throughout. Unless TI confirms that already
aligned edges are harmless, use the LMK0482x SYSREF pulser: send one pulse to
the ADCs and the FPGA, wait 1 ms, and check PLL_LOCK (`JESD_STATUS` bit 2). The
core needs only one edge; set `SYSREF_CTRL[1]` for one-shot mode.

## Link

1. `LINK_STATUS[31]`: the core clock is running.
2. `LINK_STATUS[24]`: a SYSREF edge has been captured. SYNC~ stays low until then.
3. Choose RBD (below) and write `LINK_TIMING`.
4. `LINK_STATUS` reads 0x83FFFFFF (0x830F0F0F for one FMC).

SYNC~ stuck low means clock, SYSREF, lock or polarity; the per-lane CGS bits
separate these. If the restart counter climbs, read the lane failure causes.

## Choosing RBD

All lanes are released when the LMFC counter equals RBD. Each lane reports its
*arrival phase*, the earliest RBD that would work for it.

1. Let the link try with any RBD, then read the arrival phase of every lane. It
   is reported even while the link fails with a skew error.
2. The phases form a cluster on a circle of K. Set RBD a few frames (4 is a
   reasonable start) after the last lane of the cluster, modulo K.
3. Power cycle several times and check that no phase moves past RBD. Then fix
   the value in software; do not recompute it at each start, or latency will
   no longer be repeatable.

Arrival phases are known only modulo K. Total spread between lanes, including
FMC-to-FMC skew, must stay below half a multiframe: 12 frames or 50 ns at
K = 25. Beyond that the lanes can line up exactly K samples apart with nothing
in the protocol to reveal it. The 64-frame buffer does not extend this limit.

## SYNC~ release phase

Each ADC starts ILAS on its first LMFC boundary after SYNC~ rises. If SYNC~
arrives near that boundary, two ADCs can start one multiframe apart. The core
detects this (skew error, `LINK_STATUS[28]`) and restarts. If it recurs, move
`LINK_TIMING[12:8]` by about K/2.

## SYSREF timing

Vivado must report setup and hold met on the SYSREF input. In hardware,
`SYSREF_STATUS[17]` shows edges crossing the middle of the clock period and
`LINK_STATUS[26]` shows edges moving by whole clocks. Either one means the
capture point is marginal: change the LMK0482x SYSREF delay or the capture edge.
