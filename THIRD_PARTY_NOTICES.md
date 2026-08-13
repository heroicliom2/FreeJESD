# Third-Party Notices

FreeJESD's RTL and testbenches are written from scratch against the
JESD204B (JEDEC JESD204B.01, Jul 2011) specification — no code from either
project below is copied or transcribed into this repository. Both are
credited here as **architectural and verification-methodology references**
only, per the provenance policy in
[instructions/README.md](instructions/README.md), which this project's
build process (an AI coding agent working from that spec pack) follows
throughout.

## enjoy-digital/litejesd204b

- **Repository**: https://github.com/enjoy-digital/litejesd204b
- **License**: BSD-2-Clause
- **What FreeJESD took from it (architecture/methodology, not code)**:
  the transport/link/PHY layering split (`transport.py` / `link.py` /
  PHY), the LMFC generator concept, skew-FIFO-based lane deskew, and the
  idea of a built-in STPL (Standard Test Pattern) self-test
  generator/checker (`LiteJESD204BSTPLGenerator`/`Checker`) — mirrored in
  this project's `stpl_gen.sv`/`stpl_checker.sv`, though FreeJESD's actual
  pattern construction and self-synchronizing checker design were written
  independently (see `stpl_checker.sv`'s own header) since the JEDEC Annex
  pattern itself wasn't available in this project's build environment.

## pulp-bio/ListenToJESD

- **Repository**: https://github.com/pulp-bio/ListenToJESD
- **License**: Solderpad Hardware License 0.51
- **Paper**: IWASI 2025 (arXiv:2508.14798)
- **What FreeJESD took from it (architecture/methodology, not code)**:
  the 5-state link bring-up FSM (RESET → WAIT_FOR_PHY → CGS → ILAS →
  SYNCED, mirrored in `link_fsm.sv`), and the per-lane `data_path` module
  concept encapsulating CGS/ILAS/descramble/elastic-buffer — mirrored in
  this project's `datapath_rx.sv`.

## Everything else

All other RTL (`rtl/`), testbenches (`tb/`), and documentation in this
repository is original work, written for this project against the JESD204B
specification and the `instructions/` spec pack, licensed under
[CERN-OHL-P v2](LICENSE) (RTL/testbenches) as stated in the repository
`LICENSE` file. See [docs/HANDOFF.md](docs/HANDOFF.md) for the specific
places this project's own conventions diverge from either reference core
(e.g. this project's own ILAS config-octet bit layout, its own
transport-layer octet<->sample mapping, and its own STPL pattern
construction — all resolved independently where the real JEDEC spec text
or either reference repo's exact behavior wasn't available in this
project's build environment).
