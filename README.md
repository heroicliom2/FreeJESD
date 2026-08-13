# FreeJESD

An open-source implementation of the **JESD204B** high-speed serial interface standard, written in synthesizable RTL (SystemVerilog/Verilog).

## Overview

JESD204B is a high-speed serial interface standard defined by JEDEC, widely used to connect data converters (ADCs/DACs) to FPGAs and ASICs. FreeJESD provides a fully open, portable, and vendor-agnostic implementation of the JESD204B link layer.

## A second goal: built entirely with AI

FreeJESD has two goals running in parallel, and the second is as much the point as the first:

1. Produce a genuinely open-source, from-scratch JESD204B core — not a
   transcription of any existing repo, licensed permissively, with its own
   iverilog-runnable self-checking testbench suite (see
   [instructions/README.md](instructions/README.md) for the provenance
   policy and architectural references).
2. Do it **entirely through AI-driven development** — every line of RTL,
   every testbench, every design decision written and verified by an AI
   coding agent (Claude Code) working from a spec pack, not hand-written and
   then cleaned up afterward. The [instructions/](instructions/) folder is
   the spec the agent works from; commit history and code comments are left
   as an honest trail of what the agent got right, what it got wrong on
   first pass, and what a locally-run testbench caught and fixed — including
   real bugs, not just style nits. The point isn't to hide the seams; it's
   to see how far "spec pack in, verified hardware IP out" can actually go.

If you're reading this to evaluate FreeJESD for real use: check the doc 06
build roadmap and the milestone status below before trusting any given
module, and don't assume a file is correct just because it exists — read
its header comment for verification status first.

## Features

- [ ] JESD204B subclass 0, 1, and 2 support (subclass 1 targeted for v0.1)
- [x] Configurable number of lanes (L) and converters (M) — both directions, L=1/2/4
      (`jesd204b_rx_top.sv`: per-lane `datapath_rx` + shared `lmfc_gen`/`buffer_release` +
      `transport_rx`; `jesd204b_tx_top.sv`: per-lane `link_tx` + shared `transport_tx`)
- [x] Configurable internal datapath width — 16/32/64-bit (`DW_OCTETS` = 2/4/8), compile-time
      parameter threaded through the scrambler/descrambler/elastic buffer/transport layer on both
      RX and TX, so the core isn't locked to one converter bit width (e.g. 8/16/32-bit ADCs, F
      constrained to a multiple of the chosen width)
- [x] RX link layer state machine, single lane (`link_fsm.sv`: RESET->WAIT_FOR_PHY->CGS->ILAS->SYNCED, with fault re-entry)
- [x] TX link layer state machine (`link_tx.sv`: CGS->ILAS->SYNCED generator, open-loop by design
      — see docs/HANDOFF.md for why, same convention the golden model already established)
- [x] SYSREF handling for deterministic latency (subclass 1) (`lmfc_gen.sv` + `buffer_release.sv`'s
      cross-lane, LMFC-aligned one-time release latch, wired into `jesd204b_rx_top.sv`)
- [x] 8B/10B encoding/decoding
- [x] ILAS (Initial Lane Alignment Sequence) generation and checking, both directions
      (`ilas_check.sv` RX-side, `link_tx.sv` TX-side — same `jesd_pkg` config-octet layout as the
      single source of truth for both)
- [x] Synchronization and alignment logic (`octet_align.sv`, `elastic_buffer.sv`, `buffer_release.sv`
      cross-lane deskew, verified under injected inter-lane skew)
- [x] Transport layer: deterministic lane<->converter octet mapping and `/F//A/` alignment-marker
      handling, both directions (`transport_rx.sv` strips positionally, `transport_tx.sv` inserts
      positionally — doc02 §7's own project-documented convention, see docs/HANDOFF.md, no literal
      JEDEC mapping table available in this environment)
- [ ] APB/AXI4-Lite register map for configuration and status (stretch goal, post-v0.1)
- [x] Simulation testbenches (unit-level infrastructure, codec/scrambler tests, golden-model TX
      generator, full RX-chain and multi-lane deskew integration tests, a real TX->RX loopback
      — `jesd204b_tx_top` feeding `jesd204b_rx_top` directly with no golden model on the check side
      — and directed fault-injection tests: a mid-bring-up CGS interruption, an ILAS checksum
      failure followed by a clean recovery pass, and an unrecoverable lane skew that must report a
      defined `overflow_o` fault rather than silently corrupting data)
- [ ] FPGA reference designs (Xilinx / Intel)

## Repository Structure

```
FreeJESD/
├── instructions/          # Spec pack the AI agent builds from (architecture,
│                           # protocol reference, module specs, verification
│                           # plan, coding guidelines, build roadmap)
├── rtl/
│   └── common/             # Shared modules: jesd_pkg, 8b/10b codec, scrambler/descrambler,
│                           # single-lane RX link layer (octet_align, link_fsm, ilas_check,
│                           # elastic_buffer, lmfc_gen, datapath_rx), RX transport + multi-lane
│                           # top (transport_rx, buffer_release, jesd204b_rx_top), and the TX
│                           # side (transport_tx, link_tx, jesd204b_tx_top)
├── tb/
│   ├── common/             # Shared testbench macros (tb_pkg.sv) + the
│   │                        # independent golden-model TX octet-stream generator
│   ├── smoke/              # Toolchain smoke test
│   ├── unit/                # Per-module self-checking testbenches
│   └── integration/         # Full-chain tests driven by the golden model (e.g. tb_datapath_rx.sv)
├── docs/                   # Toolchain status/bug log, agent handoff notes,
│                           # generated architecture notes
├── Makefile                # make test / make test_<name> / make lint / make clean
└── LICENSE, CONTRIBUTING.md
```

## Getting Started

### Prerequisites

- Icarus Verilog (`iverilog`/`vvp`), `-g2012` mode — the only simulator this
  project targets/tests against (see
  [instructions/05-CODING-AND-TOOLING-GUIDELINES.md](instructions/05-CODING-AND-TOOLING-GUIDELINES.md)
  for exactly which SystemVerilog subset is used and why)
- (Optional) Verilator, for `make lint` — skipped cleanly if not installed
- (Optional) Xilinx Vivado or Intel Quartus for FPGA synthesis, later

### Simulation

```bash
make test              # run the full testbench suite
make test_smoke        # run a single testbench, e.g. the toolchain smoke test
make clean
```

`iverilog`/`vvp`/`make` are on `PATH` on the primary dev machine already; see
[docs/TOOLCHAIN.md](docs/TOOLCHAIN.md) for the exact verified toolchain
version and machine-specific setup notes if you're setting up fresh.

## Status

> **Early development, actively built milestone-by-milestone by an AI coding
> agent.** Milestones 0–6 are implemented and passing under Icarus Verilog
> (17 testbenches, `make test`): toolchain smoke test, shared package
> (`jesd_pkg`, including the ILAS config-octet layout), 8b/10b codec,
> scrambler/descrambler, an independent golden-model TX octet-stream
> generator (CGS → 4-multiframe ILAS → scrambled user data), a
> single-lane RX link layer (`octet_align`, `link_fsm`, `ilas_check`,
> `elastic_buffer`, `lmfc_gen`, wired together in `datapath_rx`) — verified
> end-to-end by driving the real RX chain with the golden model for both
> unscrambled and scrambled links, at all three supported datapath widths
> (16/32/64-bit) — the RX transport layer + multi-lane top level
> (`transport_rx`, `buffer_release`, `jesd204b_rx_top`) — verified for
> L=1/2/4 lanes x all three datapath widths, plus a dedicated multi-lane
> deskew test that injects real inter-lane skew and confirms
> `buffer_release` still waits for every lane before releasing — a
> full TX side (`transport_tx`, `link_tx`, `jesd204b_tx_top`), verified by
> wiring it directly into the RX core with no golden model involved at all:
> the already-validated RX core is the checker, for L=1/2/4 lanes x both
> scrambled and unscrambled links — and now directed fault injection proving
> those faults are handled *end to end* (defined error flags, successful
> re-sync, no silent corruption), not just correctly reported by the owning
> module in isolation. See
> [instructions/06-BUILD-ROADMAP.md](instructions/06-BUILD-ROADMAP.md) for
> the full milestone list and exit criteria,
> [docs/TOOLCHAIN.md](docs/TOOLCHAIN.md) for a running log of real bugs the
> testbenches have caught along the way, and
> [docs/HANDOFF.md](docs/HANDOFF.md) for the living "what a fresh session
> needs to know before continuing" notes — including several genuine design
> bugs (not just toolchain quirks) that full-chain integration testing
> caught but no individual module's own unit test did.
> Contributions and feedback are welcome — including on the "AI wrote this"
> premise itself.

## Contributing

Contributions are welcome! Please open an issue or submit a pull request. See [CONTRIBUTING.md](CONTRIBUTING.md) for guidelines.

## License

This project is licensed under the **CERN Open Hardware Licence Version 2 – Permissive (CERN-OHL-P v2)**. See [LICENSE](LICENSE) for details.

## References

- [JEDEC JESD204B Standard](https://www.jedec.org/standards-documents/docs/jesd204b)
- [ADI JESD204B Resources](https://wiki.analog.com/resources/tools-software/linux-drivers/jesd204)
