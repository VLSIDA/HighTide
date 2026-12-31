# nyuzi (upstream jbush001/NyuziProcessor) Design Decisions

Per-platform notes for `NyuziProcessor` (Jeff Bush) — an open-source GPGPU written in SystemVerilog, with a 4-thread × 16-lane vector ISA. The HighTide port uses 8 vector lanes (halved from upstream 16 to reach a tractable cache-line width) and 2 L2 cache ways (halved from upstream 4) to fit asap7/nangate45/sky130hd floorplans.

## Hermetic RTL sourcing (2026-07, gallery-style)

`NyuziProcessor.v` is generated hermetically by Bazel — upstream SystemVerilog
(`jbush001/NyuziProcessor @ ed5c1a50`, via `@nyuzi_src`) lowered to Verilog-2005
by **sv2v pinned to the v0.0.13 prebuilt release** (`@sv2v`), replacing the
`dev/setup.sh` that built sv2v from an unpinned Haskell Stack checkout of
`master`. No `dev/repo` submodule.

- **FakeRAM swap is now a declarative patch**: `patches/fakeram-swap.patch`
  (rewritten from the old `dev/patch-all.patch` to be archive-root-relative) is
  applied on `@nyuzi_src` and rewrites the generic `sram_1r1w` / `sram_2r1w` /
  `cache_lru` instantiations to FakeRAM macros. Those three source modules are
  excluded from the sv2v input (`external.BUILD.bazel` `core_sv` filegroup) and
  provided instead by the checked-in `cache_lru.v` (`cache_lru_4x64`) and
  `macros.v` (the fakerams). `nyuziTop.sv` (HighTide top wrapper, moved out of
  `dev/` to the design root; its include fixed to `defines.svh` resolved via
  sv2v `-I`) and those two `.v` files stay checked in.
- **`patch_tool = "patch"`** is set on the `@nyuzi_src` `http_archive`: Bazel's
  native patcher rejected a couple of hunks (`CONTENT_DOES_NOT_MATCH_TARGET` on
  `tlb.sv`) that GNU `patch` applies fine with fuzz.
- The sv2v v0.0.13 output differs structurally from the previously-committed
  `NyuziProcessor.v` (the old file was made with a different sv2v `master`
  revision — same line count, ~28 % of lines differ in lowering detail) but is
  functionally equivalent: **asap7 synthesis yields 40 908 sequential cells vs
  the results.html post-route baseline's 40 906** (a 2-cell synth-vs-route
  delta — the register structure is identical).
- **Synth-time note**: asap7 yosys synthesis of the v0.0.13 output is slow
  (~21 min, ~2 GB peak) — 41 % of the time is in `extract_fa` (full-adder
  extraction) and 32 % in abc. This is a property of how sv2v v0.0.13 lowers
  the vector-ALU arithmetic (different from the old sv2v-master output); it
  converges to the same design. If synth wall-time becomes a problem, pin a
  newer sv2v release or set `SYNTH_MINIMUM_KEEP_SIZE` / disable `extract_fa`.

FakeRAM macros live at `designs/<platform>/nyuzi/sram/{lef,lib}/` and are wrapped by `designs/src/nyuzi/macros.v`.

## asap7

**Status**: finishing, within the −100 ps target — 2027Q1 toolchain with `HOLD_SLACK_MARGIN 25` (2026-12-31, `06126e0e`): setup WS +658.8 ps, hold WS −43.7 ps at 3530 ps, period_min 2871 ps (348 MHz)
**Last updated**: 2026-12-30

### Configuration

| Knob | Value | Notes |
|---|---|---|
| `SYNTH_HIERARCHICAL` | 1 | |
| `SYNTH_MEMORY_MAX_BITS` | 8192 | yosys 0.68 FF-maps the 8-deep interface FIFOs again (see 2026-11 entry). |
| `CORE_UTILIZATION` | 65 | 55 macros are 52% of core, std cells pack the rest. |
| `PLACE_DENSITY_LB_ADDON` | 0.22 | Spread cells slightly given the large macro count. |
| `RTLMP_MIN_CHANNEL_SIZE` | `12 12` | Replaces the old `MACRO_PLACE_HALO 6 6` (channel ≈ 2 × halo). |
| `TNS_END_PERCENT` | 100 | |
| `PDN_TCL` | `pdn.tcl` (copy of gemmini's) | Required; default platform PDN was too sparse — see PSM-0069 note below. |

- Clock: `3530 ps` (reg2reg floor × 1.10). No `SKIP_*` / `PRE_CTS_TCL` workarounds (removed 2026-06-04).

### Decisions

- **2026-05-25 (PR #185)** — initial close after the long-running port effort failed at PSM-0069 with 18 000+ unconnected filler VDD pins. Root cause: default asap7 platform PDN was too sparse for this design's macro density; PDN-gen removed 983 M2→M5 vias near macro pin obstructions, leaving M1 followpin shapes disconnected. Fix: copied `designs/asap7/gemmini/pdn.tcl` as a denser starting grid (M1/M2 followpins + M5/M6/M7 cross-stripes + macro grids).

- **2026-05-27 (PR #185, second commit)** — 3-step disciplined PPA sweep from the post-PDN-fix baseline:

  | iter | util | SDC (ps) | Fmax (MHz) | core (µm²) | DRC/PSM/IR |
  |---|---:|---:|---:|---:|---|
  | baseline | 55 | 3800 | 215.67 | 1383 k | 0 / 0 / 0 |
  | iter 1 | 65 | 3800 | 241.41 | 1170 k | 0 / 0 / 0 |
  | **iter 2 (landed)** | **65** | **3000** | **273.76** | **1170 k** | **0 / 0 / 0** |
  | iter 3 abort | 65 | 2500 | — | — | host died mid-build |

  Net vs baseline: **+27% Fmax, −15% area**, all checks clean.

  - **Util 55 → 65**: at baseline, std-cell utilization in the available (non-macro) space was only 7.9% — massive packing headroom. Die shrunk without hitting routing or congestion limits. Macros are now 52% of core; that's the floor without repacking the macros themselves.
  - **SDC 3800 → 3000 ps**: looser 3800 ps targets left synth/repair_timing under-motivated; tightening pushed both to pick faster cells and to optimize the wire-bound L2-cache critical path (`sram_l2_data → l2_response[307]`) harder.

- **2026-05-27** — at util 65 the denser placement exposed **ODB-0445** in post-GRT `repair_timing` (`[CRITICAL] No undo_updateField support for type dbTechNonDefaultRule`). The resizer's `Journal::undo` can't unroll changes to non-default routing rules made during repair, so the slack-spiral retry on a single endpoint crashes out. Same workaround family as snitch_cluster/litedram: `SKIP_INCREMENTAL_REPAIR = 1`. Detailed-route hold-repair still runs and DRC stays clean. Documented in CLAUDE.md's bug-workaround table.
- **2026-05-27 QoR snapshot (util 65, 3000 ps, all three workarounds on)** — Fmax 273.76 MHz (period_min 3652.77 ps), core 1170 k µm² (1084 × 1084 µm), 0 route DRC / 0 PSM / 0 IR-drop violations, 55 macros / 40 906 sequential / 209 621 combinational, 162 mW. Reported WNS was −653 ps against the 3000 ps target: the gap between the SDC target and the achievable period, not a real failure (relaxing the SDC to 3653 ps would let synth slack off).
- **2026-06-04 toolchain upgrade (bazel-orfs 553c1c3 / OpenROAD 299f3015 / yosys 0.64)** — removed **all three** workarounds: `PRE_CTS_TCL` (CTS-0105 #10177, fixed), `SKIP_CTS_REPAIR_TIMING` (ODB-1200, fixed), `SKIP_INCREMENTAL_REPAIR` (ODB-0445, fixed). CTS and full post-GRT `repair_timing` now run without skip or crash, and timing actually improves — reported WNS +417 ps (vs the prior −653 ps SDC-tightness artifact), util 65.7 %, 370 761 logic cells, 55 macros. `pre_cts.tcl` deleted.
- **2026-06-11/12 freq-push (`a5a9f887`, `fe462783`, `b3c87801`)** — clock 3000 → 2850 → 3000 → 2841 ps (last step: `report_clock_min_period` × 1.10).
- **2026-11-06 toolchain upgrade (`1f836c9a`)** — `MACRO_PLACE_HALO 6 6` ("aggressive; cells are small on asap7") replaced by `RTLMP_MIN_CHANNEL_SIZE 12 12` (halo x,y ≈ channel 2x,2y; upstream deprecated the halo flags).

#### 2026-11 — SYNTH_MEMORY_MAX_BITS 8192 (2026-11 pin, yosys 0.68)

yosys 0.68 keeps the HighTide wrapper's 8-deep interface FIFOs (8x613 =
4,904 bits and 8x545 = 4,360 bits, module NyuziProcessor) as inferred
memories where 0.64 FF-mapped them implicitly, so ORFS's mem_dump gate
(default SYNTH_MEMORY_MAX_BITS = 4096, unchanged across pins) newly
fails synth. Raised to 8192 on asap7 + nangate45 so yosys FF-maps them
again — depth 8 is in the suite's sub-CACTI FF-fallback class, so no
fakeram macro is warranted. ~5k extra FFs on a 934k-instance design.

- **2026-12-13 — clock to 3530 ps for the −100 ps target (`5b232d78`).** 3530 ps is the reg2reg floor x 1.10. NRP `_final`: setup WS **+465 ps** (TNS 0), hold WS **−30.8 ps** (TNS −215 ps), Fmax 326 MHz, power 161 mW. Within the −100 ps target.
- **2026-12-30 — 2027Q1 toolchain (bazel-orfs e6f9b6c6 / OpenROAD 19d21ae0 / yosys 0.72): hold misses by 1.8 ps; `HOLD_SLACK_MARGIN 25`.** The first full run failed twice in detailed route at the 48Gi pod size (~21 h; job deleted before the log was read); at 96Gi detailed route took 2.8 h. NRP `_final` (`a02a5a9`): setup WS **+675.6 ps**, hold WS **−101.8 ps** (85 endpoints, TNS −3.83 ns), period_min 2854 ps (Fmax 350 MHz, +7.5 % vs 326), 386,500 logic cells, power 162 mW, hold skew 507 ps. Worst hold path: flop to flop in `fp_execute_stage3` → `stage4`, already carrying a hold-buffer chain. Post-GRT repair saw only 8 hold violators (39 buffers) on GRT parasitics, so the miss is the GRT-to-extracted RC gap. `HOLD_SLACK_MARGIN 25` (ps) makes CTS and post-GRT hold repair overshoot by that much; reruns from CTS.

#### 2026-12-31 — 2027Q1 rerun with `HOLD_SLACK_MARGIN 25`: passes
- NRP `_final` (`06126e0e`, CTS onward rerun in a 4 CPU / 96Gi pod, ~9 h): setup WS **+658.8 ps** (was +675.6), hold WS **−43.7 ps** (was −101.8), period_min 2871.2 ps (348 MHz, −0.6 % vs the margin-free run), 388,248 logic cells (+0.5 %), 161.9 mW, 3,782 max-slew / 3 max-cap violations (advisory). Floorplan unchanged; the before/after layouts differ only in hold buffers.
- Detailed route peaked well under 96Gi this time (~14 GB seen 3 h in); the earlier 48Gi failure left no logs, so 96Gi stays until a run shows the real peak.

### Known issues / open questions

- None.

## nangate45

**Status**: finishing — 2027Q1 toolchain (`45d72828`): setup WS +471.1 ps, hold WS −5.5 ps on the 4.5 ns clock, period_min 3.31 ns (302 MHz)
**Last updated**: 2026-12-23 (commit `45d72828`)

### Configuration

| Knob | Value | Notes |
|---|---|---|
| `SYNTH_HIERARCHICAL` | 1 | |
| `SYNTH_MEMORY_MAX_BITS` | 8192 | yosys 0.68 FF-maps the 8-deep interface FIFOs again (see 2026-11 entry). |
| `ABC_AREA` | 1 | |
| `CORE_UTILIZATION` | 57 | |
| `PLACE_DENSITY_LB_ADDON` | 0.1 | |
| `RTLMP_MIN_CHANNEL_SIZE` | `80 80` | Replaces the old `MACRO_PLACE_HALO 40 40` (channel ≈ 2 × halo; larger metal pitch needs more keep-out). |
| `TNS_END_PERCENT` | 100 | |
| `FASTROUTE_TCL` | `fastroute.tcl` | Per-layer routing adjustments. |

- Clock: `4.5 ns`. No `PRE_CTS_TCL` (CTS-0105 workaround removed 2026-06-04).

### Decisions

- None active. **2026-06-04 toolchain upgrade**: removed the `PRE_CTS_TCL` CTS-0105 workaround (fixed upstream, #10177). Closes clean — WNS +68.8 ps, util 57.6 %, 377 350 logic cells (≈ baseline 386 497). `pre_cts.tcl` deleted.
- **2026-11-06 toolchain upgrade (`1f836c9a`)** — `MACRO_PLACE_HALO 40 40` ("larger metal pitch needs more keep-out") replaced by `RTLMP_MIN_CHANNEL_SIZE 80 80` (halo x,y ≈ channel 2x,2y).

#### 2026-11 — SYNTH_MEMORY_MAX_BITS 8192 (2026-11 pin, yosys 0.68)

yosys 0.68 keeps the HighTide wrapper's 8-deep interface FIFOs (8x613 =
4,904 bits and 8x545 = 4,360 bits, module NyuziProcessor) as inferred
memories where 0.64 FF-mapped them implicitly, so ORFS's mem_dump gate
(default SYNTH_MEMORY_MAX_BITS = 4096, unchanged across pins) newly
fails synth. Raised to 8192 on asap7 + nangate45 so yosys FF-maps them
again — depth 8 is in the suite's sub-CACTI FF-fallback class, so no
fakeram macro is warranted. ~5k extra FFs on a 934k-instance design.

- **2026-12-23 `45d72828` — 2027Q1 toolchain (bazel-orfs e6f9b6c6 / OpenROAD 19d21ae0 / yosys 0.72), k8s.** No config change. Setup WS **+471.1 ps**, hold WS **−5.5 ps**, period_min **3.31 ns** (302 MHz; the last recorded result, 2026-06 WNS +68.8 ps at 4.5 ns, implies ~4.43 ns, so Fmax is up ~34 %; the 2026-11 pin's period_min was not recorded), 367,873 logic cells (−2.5 % vs 377,350). Meets the −100 ps target. The 4.5 ns clock is 1.36x period_min: PPA-pass candidate (~3.65 ns).

### Known issues / open questions

- None.
