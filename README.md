# FreeJESD

An open-source JESD204B Subclass 1 receiver in SystemVerilog, built for four or
eight TI ADC14X250 converters (250 MSPS, one 5 Gbps lane each) on a ZCU102. It
accepts a 10 MHz SYSREF directly by running K = 25 on a single 250 MHz clock.

Version 2 is a rewrite. Version 1, which included a transmitter, is in the
history before it. It used its own 8b/10b control codes and ILAS layout, so it
could not link with a real converter.

## Status

| Part | State |
| :-- | :-- |
| Core RTL (`rtl/core`) | simulated with Icarus Verilog, linted with Verilator, mapped to UltraScale+ cells with Yosys |
| GTH wrapper, ZCU102 top (`rtl/xilinx`) | written, **not built or simulated** |
| Vivado scripts (`vivado`) | written, **not run**; 250 MHz timing is unproven |
| QuestaSim script (`sim/questa`) | written, **not run** |
| Hardware | **not tested** |

## Simulate

```
make test     # Icarus Verilog 12: 4 and 8 lanes, about 90 s
make lint     # Verilator
make synth    # trial synthesis, needs a Yosys with the slang frontend
```

The testbench sends real 8b/10b symbols from an ADC model through a per-lane
bit delay and a behavioural transceiver. All ADCs sample one time counter, so
each output sample proves which instant it came from. It covers:

- ten restarts with varying transceiver latency, always giving the same total latency
- skew of ±16 UI and up to 240 UI between FMC cards with zero sample offset
- scrambling, character replacement, bit errors, bursts and loss of lock
- wrong K, wrong ILAS contents, and an ADC starting one multiframe late
- SYSREF one-shot, continuous, displaced and falling-edge capture
- one or two FMC cards, shared or separate SYNC~, and K = 9, 16, 25, 31, 32

`gth_model.sv` is not `GTHE4_CHANNEL`. The specification's `secureip` simulation
still has to be done in QuestaSim.

## Use

Instantiate `open_jesd204b_rx` with your own transceiver, or
`open_jesd204b_rx_zcu102` with the GTH wrapper. The output has no `tready`:
samples arrive every clock and cannot be stalled.

[Registers](docs/REGISTERS.md) · [Bring-up](docs/BRINGUP.md) · [Design notes and differences from the specification](docs/DESIGN.md)

## License

[CERN-OHL-P v2](LICENSE). Written by an AI agent (Claude Code), like version 1.
