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
- [x] 8B/10B encoding/decoding — codec itself is built and independently verified
      (`phy_8b10b_enc.sv`/`_dec.sv`), but **not yet wired into the top-level RX/TX modules**
      (`octet_align.sv` was built against already-decoded octets, per doc03's documented
      "alternate signature" — see docs/ARCHITECTURE.md's "Known gaps"); every integration test in
      this project, including the TX->RX loopback, drives/checks post-decode octets directly
- [x] ILAS (Initial Lane Alignment Sequence) generation and checking, both directions
      (`ilas_check.sv` RX-side, `link_tx.sv` TX-side — same `jesd_pkg` config-octet layout as the
      single source of truth for both)
- [x] Synchronization and alignment logic (`octet_align.sv`, `elastic_buffer.sv`, `buffer_release.sv`
      cross-lane deskew, verified under injected inter-lane skew)
- [x] Transport layer: deterministic lane<->converter octet mapping and `/F//A/` alignment-marker
      handling, both directions (`transport_rx.sv` strips positionally, `transport_tx.sv` inserts
      positionally — doc02 §7's own project-documented convention, see docs/HANDOFF.md, no literal
      JEDEC mapping table available in this environment)
- [x] Standard Test Pattern (STPL) self-test infrastructure (`stpl_gen.sv`/`stpl_checker.sv`,
      a self-synchronizing LFSR pattern generator/checker — same purpose as LiteJESD204B's built-in
      STPL feature, project-own pattern construction since the literal JEDEC Annex pattern isn't
      available in this environment)
- [ ] APB/AXI4-Lite register map for configuration and status (stretch goal, post-v0.1)
- [x] Simulation testbenches (unit-level infrastructure, codec/scrambler/STPL round-trip tests,
      golden-model TX generator, full RX-chain and multi-lane deskew integration tests, a real
      TX->RX loopback — `jesd204b_tx_top` feeding `jesd204b_rx_top` directly with no golden model
      on the check side — and directed fault-injection tests: a mid-bring-up CGS interruption, an
      ILAS checksum failure followed by a clean recovery pass, and an unrecoverable lane skew that
      must report a defined `overflow_o` fault rather than silently corrupting data)
- [x] `make lint` (Verilator) clean, every waived finding individually documented in
      `verilator_waivers.vlt`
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
│                           # top (transport_rx, buffer_release, jesd204b_rx_top), the TX side
│                           # (transport_tx, link_tx, jesd204b_tx_top), and STPL self-test
│                           # infra (stpl_gen, stpl_checker)
├── tb/
│   ├── common/             # Shared testbench macros (tb_pkg.sv) + the
│   │                        # independent golden-model TX octet-stream generator
│   ├── smoke/              # Toolchain smoke test
│   ├── unit/                # Per-module self-checking testbenches
│   └── integration/         # Full-chain tests: golden-model-driven RX, TX->RX loopback,
│                           # multi-lane deskew, fault injection
├── docs/                   # Toolchain status/bug log, agent handoff notes, ARCHITECTURE.md
├── Makefile                # make test / make test_<name> / make lint / make clean
├── verilator_waivers.vlt   # documented make-lint exceptions
└── LICENSE, CONTRIBUTING.md, THIRD_PARTY_NOTICES.md
```

## Getting Started

### Prerequisites

- Icarus Verilog (`iverilog`/`vvp`), `-g2012` mode — the only simulator this
  project targets/tests against (see
  [instructions/05-CODING-AND-TOOLING-GUIDELINES.md](instructions/05-CODING-AND-TOOLING-GUIDELINES.md)
  for exactly which SystemVerilog subset is used and why)
- (Optional) Verilator, for `make lint` — skipped cleanly if not installed; `make lint` is
  clean on this project when it is (see `verilator_waivers.vlt` for the documented exceptions)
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

> **v0.1 complete** — all 7 milestones in the build roadmap are implemented
> and passing under Icarus Verilog (18 testbenches, `make test`), and
> `make lint` (Verilator) is clean. This means: a single-clock-domain
> Subclass-1 RX and TX core, 1/2/4 lanes, 16/32/64-bit configurable internal
> datapath width, scrambled and unscrambled links, cross-lane deskew, a
> real TX→RX loopback with no golden model on the check side (the
> already-validated RX core checks the TX core directly), directed fault
> injection, and STPL self-test infrastructure — all built from a spec pack
> by an AI coding agent (Claude Code), with the development trail (real bugs
> found, design decisions made) left visible in commit history and code
> comments rather than cleaned up after the fact.
>
> **Two known, honestly-documented gaps remain** (not hidden, not silently
> assumed away — see
> [docs/ARCHITECTURE.md](docs/ARCHITECTURE.md#known-gaps-real-not-hidden)):
> the 8B/10B PHY codec is built and independently verified but not yet wired
> into the top-level RX/TX modules (every integration test currently drives
> post-decode octets directly), and there's no content-driven recovery path
> if CGS characters reappear mid-session after SYNCED. Neither blocks the
> v0.1 scope as defined in the spec pack, but both matter before trusting
> this for real hardware.
>
> See [instructions/06-BUILD-ROADMAP.md](instructions/06-BUILD-ROADMAP.md)
> for the full milestone list and exit criteria,
> [docs/ARCHITECTURE.md](docs/ARCHITECTURE.md) for the current-state
> architecture snapshot (layering, module inventory, every documented
> deviation from the spec pack),
> [docs/TOOLCHAIN.md](docs/TOOLCHAIN.md) for a running log of real bugs the
> testbenches have caught along the way, and
> [docs/HANDOFF.md](docs/HANDOFF.md) for the living "what a fresh session
> needs to know before continuing" notes — including every genuine design
> bug (not just toolchain quirks) that full-chain integration testing
> caught but no individual module's own unit test did, milestone by
> milestone.
> Contributions and feedback are welcome — including on the "AI wrote this"
> premise itself.

## Contributing

Contributions are welcome! Please open an issue or submit a pull request. See [CONTRIBUTING.md](CONTRIBUTING.md) for guidelines.

## License

This project is licensed under the **CERN Open Hardware Licence Version 2 – Permissive (CERN-OHL-P v2)**. See [LICENSE](LICENSE) for details. See [THIRD_PARTY_NOTICES.md](THIRD_PARTY_NOTICES.md) for the two architecturally-referenced open-source cores this project builds on the ideas of (not the code of).

## References

- [JEDEC JESD204B Standard](https://www.jedec.org/standards-documents/docs/jesd204b)
- [ADI JESD204B Resources](https://wiki.analog.com/resources/tools-software/linux-drivers/jesd204)
