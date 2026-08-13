# FreeJESD Architecture

This reflects what was actually built (as of Milestone 7), not the
`instructions/` spec pack's plan — see `docs/HANDOFF.md` for the
chronological, per-milestone story (real bugs found, design decisions made,
and why); this document is the current-state snapshot. Where this project's
RTL deviates from `instructions/`, that's called out explicitly below rather
than silently — read the "Deviations from the spec pack" section before
assuming a spec doc describes the real behavior.

## Layering

```
            ┌─────────────────────────────────────────────────────────┐
            │                      TRANSPORT LAYER                     │
            │  transport_rx.sv / transport_tx.sv (shared, one per link)│
            │  converter <-> lane octet mapping, /F/ marker strip/ins  │
            └─────────────────────────────────────────────────────────┘
                                     │  per-lane DW_OCTETS-wide octet stream
            ┌─────────────────────────────────────────────────────────┐
            │                         LINK LAYER                       │
            │  RX per lane: octet_align, link_fsm, ilas_check,         │
            │    descrambler, elastic_buffer (wired in datapath_rx.sv) │
            │  TX per lane: link_tx.sv (CGS/ILAS gen, scrambler,       │
            │    pacing buffer, 1-octet/cycle serializer)              │
            │  shared: lmfc_gen.sv, buffer_release.sv (RX only)        │
            └─────────────────────────────────────────────────────────┘
                                     │  1-octet/cycle + is_k, per lane
            ┌─────────────────────────────────────────────────────────┐
            │              PHY ADAPTER (built, NOT wired in)           │
            │   phy_8b10b_enc.sv / _dec.sv — see "Known gaps" below    │
            └─────────────────────────────────────────────────────────┘
```

This matches `instructions/01-ARCHITECTURE.md`'s intended layering, with one
significant exception: the PHY adapter layer is fully built and
independently verified, but **not actually connected** to the link layer's
top-level modules. See "Known gaps."

## RX top level (`jesd204b_rx_top.sv`)

```
lane 0 octets ─▶ datapath_rx ──┐
lane 1 octets ─▶ datapath_rx ──┤   (each: octet_align → link_fsm ⇄       ┌──────────┐
     ...                       │    ilas_check → descrambler →          │transport_│──▶ converter
lane L-1 octets▶ datapath_rx ──┘    elastic_buffer)                     │   rx     │    samples
                    │                                                    └──────────┘
                    │ lane_ready (per lane)          ┌──────────┐             ▲
                    └────────────────────────────────▶  buffer  │────────────┘
                                                      │ release  │  release_i (per lane,
                    lmfc_zero ────────────────────────▶ (latch) │   = release_o && level>0)
                                                      └──────────┘
```

`buffer_release.sv`'s `release_o` is a **one-time latch** (sets on the first
`lmfc_zero_i` after all lanes report ready, stays latched, drops and
re-arms if a lane's ready drops) — not a recurring per-LMFC-period gate. See
its own header for why; this is the single most important non-obvious
design decision in the RX multi-lane path.

## TX top level (`jesd204b_tx_top.sv`)

```
converter samples ──▶ transport_tx (shared) ──┬──▶ link_tx (lane 0) ──▶ octets
                                               ├──▶ link_tx (lane 1) ──▶ octets
                                               └──▶ link_tx (lane L-1)─▶ octets
```

Each `link_tx.sv` instance: generates CGS then the 4-multiframe ILAS
sequence directly (1 octet/cycle, counter-driven — a synthesizable,
real-time version of `tb/common/jesd_golden_model.sv`'s `generate_stream()`
task), then during SYNCED runs `transport_tx`'s DW_OCTETS-wide stream
through its own `scrambler.sv` instance, a small internal pacing
`elastic_buffer.sv` (bridging DW_OCTETS/cycle down to link_fsm's native
1-octet/cycle), and a serializer. No SYSREF/LMFC alignment on the TX side —
open-loop by design, matching the golden model's own convention (see
`link_fsm.sv`'s header for why the RX side's CGS→ILAS transition is
already content-driven rather than handshake-driven, the same reasoning
applies here).

## Module inventory

| Module | Layer | File | Role |
|---|---|---|---|
| `jesd_pkg.sv` | — | `rtl/common/` | K-char constants, `link_state_t`, ILAS config-octet pack/unpack + checksum (single source of truth for both RX and TX) |
| `phy_8b10b_enc.sv` / `_dec.sv` | PHY (unconnected, see below) | `rtl/common/` | 8b/10b codec, project-specific K-char encoding (not textbook K28.x patterns — see header) |
| `octet_align.sv` | Link RX | `rtl/common/` | Comma search + alignment latch |
| `link_fsm.sv` | Link RX | `rtl/common/` | 5-state bring-up FSM, content-driven CGS→ILAS, fault re-entry |
| `ilas_check.sv` | Link RX | `rtl/common/` | ILAS config-octet capture, checksum/param validation |
| `scrambler.sv` / `descrambler.sv` | Link (both) | `rtl/common/` | Self-synchronous LFSR, `G(x)=x^15+x^14+1`, DW_OCTETS-wide |
| `elastic_buffer.sv` | Link (both) | `rtl/common/` | Circular FIFO, skew absorption (RX) / rate bridging (TX pacing) |
| `lmfc_gen.sv` | Link, shared | `rtl/common/` | SYSREF-synchronized LMFC counter |
| `buffer_release.sv` | Link, shared (RX) | `rtl/common/` | Cross-lane one-time release latch |
| `datapath_rx.sv` | Link RX, per-lane wrapper | `rtl/common/` | octet_align→link_fsm⇄ilas_check→descrambler→elastic_buffer |
| `link_tx.sv` | Link TX, per-lane | `rtl/common/` | CGS/ILAS generator + scrambler + pacing buffer + serializer |
| `transport_rx.sv` | Transport | `rtl/common/` | Lane→converter octet de-interleave, `/F/` marker stripping |
| `transport_tx.sv` | Transport | `rtl/common/` | Converter→lane octet interleave, `/F/` marker insertion |
| `jesd204b_rx_top.sv` | Top | `rtl/common/` | L lanes of `datapath_rx` + shared `lmfc_gen`/`buffer_release` + `transport_rx` |
| `jesd204b_tx_top.sv` | Top | `rtl/common/` | L lanes of `link_tx` + shared `transport_tx` |
| `stpl_gen.sv` / `stpl_checker.sv` | Self-test infra | `rtl/common/` | Standard-test-pattern generator + self-synchronizing checker |

## Parameter reference

Threaded consistently as compile-time `parameter`s across every module that
needs them (never a runtime register — see `docs/HANDOFF.md`'s
width-flexibility section for why):

| Parameter | Meaning | Typical range in this project's tests |
|---|---|---|
| `DW_OCTETS` | Internal datapath width, octets/cycle | 2 / 4 / 8 (16/32/64-bit) |
| `L` | Lanes per link | 1, 2, 4 |
| `F` | Octets/frame (per lane), must be a multiple of `DW_OCTETS` | 8 in most tests |
| `K` | Frames/multiframe (`F*K` = ILAS multiframe length) | 32 |
| `M` | Converters/link | 1, 2, 4 (often = `L`) |
| `S` | Samples/converter/frame | 1 |
| `NP` | Octets/sample (N') | 7 or 16 depending on test |
| `SCR` | Scrambling enable | both 0 and 1 swept everywhere it matters |
| `CS`, `HD`, `CF` | Control-bits/sample, high-density mode, control words/frame-clock | 0 / 1'b0 / 0 in all current tests (not independently exercised) |

Transport-layer constraint (project-derived, not independent — see
`transport_rx.sv`'s header): `(F-1)*L == M*S*NP`, because this project's
v0.1 marker convention (doc 02 §2's "always insert /F/, never only on
repeat" simplification) means exactly 1 of every `F` octets per lane is a
marker, not real sample data.

## Deviations from the spec pack (documented, not accidental)

Full reasoning for each lives in the named module's own header comment and
in `docs/HANDOFF.md`'s per-milestone resolution sections — this is an index,
not the reasoning itself:

- **Project name/license**: stays "FreeJESD" / CERN-OHL-P v2, not the spec
  pack's suggested "OpenJESD204B" / Apache-2.0 (predates the spec pack).
- **Reset convention**: active-low `rst_n`, synchronous — not doc 05's
  suggested active-high `rst`.
- **Configurable `DW_OCTETS`**: a project requirement added after
  Milestone 3, not in the original spec pack at all.
- **`link_fsm.sv`**: takes `F`/`K` directly (self-derives ILAS length)
  instead of an external `ilas_done_i`; CGS→ILAS transition is
  content-driven (reacts to seeing `/R/`) rather than a handshake, since
  this project's TX (golden model and `link_tx.sv` alike) is open-loop.
- **ILAS config-octet bit layout** (`jesd_pkg.sv`): a self-consistent,
  project-own layout, not literal JEDEC Table 12 positions (unavailable in
  this build environment) — single source of truth for both RX
  (`ilas_check.sv`) and TX (`link_tx.sv`).
- **Transport-layer octet↔sample mapping** (`transport_rx.sv`/`_tx.sv`): a
  documented, project-own `gidx` formula, not a literal JEDEC mapping table
  (also unavailable) — verified by directed table tests + TX↔RX round trip
  rather than an external reference.
- **`/F//A/` character handling**: this project always inserts `/F/` at
  every frame boundary (doc 02 §2's documented v0.1 simplification) and
  never emits `/A/` even at multiframe boundaries during user data — real
  character-replacement-on-repeat and the `/A/`-at-multiframe-boundary
  distinction are both out of scope for v0.1 (nothing downstream
  distinguishes them; see `transport_tx.sv`'s header).
- **`buffer_release.sv`**: `release_o` is a one-time cross-lane latch, not
  a recurring per-LMFC-period pulse — see its header for why the literal
  reading breaks `elastic_buffer.sv`'s own "sized for skew, not multiframe
  capacity" framing.
- **`stpl_gen.sv`/`stpl_checker.sv`**: a project-own LFSR construction and
  a self-synchronizing (search-to-relock) checker design, not the literal
  JEDEC Annex STPL pattern (also unavailable in this environment).

## Known gaps (real, not hidden)

- **The PHY adapter (8b/10b codec) is built and independently verified
  (`tb_phy_8b10b.sv`) but not wired into `jesd204b_rx_top.sv` /
  `jesd204b_tx_top.sv`.** `octet_align.sv` was built against doc 03's
  documented "alternate signature" — already-decoded `[7:0]` octet + `is_k`,
  not raw `[9:0]` PHY symbols — and `link_tx.sv` mirrors that on the TX
  side. Every integration test in this project, including the TX↔RX
  loopback, drives/checks already-8b10b-decoded octets directly. Connecting
  real 8b/10b symbols at the true top-level boundary would mean widening
  both top-level modules' ports and re-verifying every integration test
  against them — a real milestone's worth of work, not attempted here.
  Found and documented via `make lint`'s `MULTITOP` warning (`phy_8b10b_enc`/
  `_dec` show up as unreferenced library tops) — see
  `verilator_waivers.vlt` for the full note.
- **No content-driven recovery if CGS characters reappear mid-`SYNCED`.**
  `link_fsm.sv`'s `LINK_SYNCED` state has no content-driven transitions in
  v0.1; only the separate alignment-loss fault path (`aligned_i` dropping)
  could incidentally catch a mid-session resync signal. See
  `docs/HANDOFF.md`'s Milestone 6 section for the full reasoning.
- **`transport_rx.sv`/`transport_tx.sv` assume all lanes' internal word
  counters stay in lockstep** once data is flowing; a lane stalling
  independently *after* release/enable (not the initial-skew case, which
  `tb_multilane_skew.sv` does cover) isn't exercised. See
  `transport_rx.sv`'s header.
- **No CSR/register-file wrapper, no Subclass 0/2, no JESD204C** — all
  explicitly out of scope for v0.1 per `instructions/00-PROJECT-OVERVIEW.md`.

## Verification approach

Every module has its own self-checking unit testbench
(`` `CHECK ``/`` `TB_FINISH ``/`` `TB_WATCHDOG `` macros from
`tb/common/tb_pkg.sv`, see its header for the dangling-else gotcha with
`` `CHECK `` as a direct if/else arm). Above that, this project leans
heavily on **integration tests as the actual bug-finding tool** — nearly
every real design bug documented in `docs/HANDOFF.md` was found by an
integration test, not a unit test in isolation, because unit tests tend to
drive a module with idealized, hand-crafted timing that doesn't exercise
the real interactions between modules. The two highest-value tests in the
suite: `tb_datapath_rx.sv` (golden model → full RX chain, no RTL TX needed)
and `tb_link_tx_rx_loopback.sv` (`jesd204b_tx_top` → `jesd204b_rx_top`
directly, no golden model at all — the already-validated RX core is the
checker). Run everything with `make test`; see `docs/TOOLCHAIN.md` for the
verified `iverilog`/`vvp`/`verilator` versions and setup notes.
