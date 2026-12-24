# lfsr Design Decisions

Per-platform notes on tuning, workarounds, and platform-specific quirks for `lfsr` (LFSR / PRBS generator, top-level module `lfsr_prbs_gen`).  See `CLAUDE.md` (root) for the canonical upstream-bug index.

This is a small std-cell-only design (~200 cells, no macros) used as a smoke test for the flow on every platform.

## Hermetic RTL sourcing (2026-07, gallery-style)

The three RTL files are no longer a git submodule + checked-in vendored copy. They are fetched by Bazel from a pinned `http_archive` (`@lfsr_src`, `alexforencich/verilog-lfsr` in the root `MODULE.bazel`), exposed as a `filegroup` via `external.BUILD.bazel`. `designs/src/lfsr/BUILD.bazel` is a thin `alias(name = "rtl", actual = "@lfsr_src//:rtl")`, so the consumer label `//designs/src/lfsr:rtl` is unchanged. No `dev/repo` submodule, no `dev/setup.sh`, no `//:update_rtl` select. Upstream RTL is byte-identical to the previously-vendored files.

## asap7

**Status**: finishing — 2027Q1 toolchain: setup WS +30.5 ps, hold WS +44.5 ps on the 260 ps clock; period_min 229.5 ps (4.36 GHz) (k8s, `67befb10`); freq-push converged
**Last updated**: 2026-12-23 (commit `67befb10`)

### Configuration
- `CORE_UTILIZATION = 55` — std-cell-only, fits comfortably tight
- `TNS_END_PERCENT = 100` — repair every violator (small design, cheap to fix all)
- Clock: `260 ps` (period_min 236.6 ps at the 275 ps target x 1.10; IO delays at clk_io_pct 0.2 of the period)

### Decisions
- **2026-05-01 `6511fb56`**: clock relaxed from 200 ps → 700 ps in PR #109 to match achievable Fmax — at the prior aggressive target the resizer inserted dozens of buffers chasing an unreachable bound.
- **2026-06-04**: validated on the bazel-orfs 553c1c3 / OpenROAD 299f3015 / yosys 0.64 upgrade. QoR essentially unchanged (WNS 12.38 → 13.22 ps, Fmax 1.45 → 1.46 GHz, 154 cells). No workarounds; no changes needed.
- **2026-11 toolchain upgrade (bazel-orfs 805ffd68 / OpenROAD 687848dd / yosys 0.68.bcr.2; Bazel 9.1.1; asap7 corner BC->TC)**: clean to GDS at the new TC corner. period_min 735.56 ps (Fmax 1.36 GHz), 159 logic cells. WNS -35.56 ps against the BC-era SDC -- advisory only; asap7 clock constraints get re-derived at TC after the upgrade settles.
- **2026-12-23 `a453a5a0` (2027Q1 upgrade branch)**: `clk_io_pct` 0.8 -> 0.2. `76d19b21` (2026-04-08, PR #44) had raised it to 0.8 "to account for clock tree insertion delay", which runs the wrong way: a larger IO delay leaves less of the period. `6511fb56` relaxed the clock to 700 ps without restoring it, so a 560 ps output delay left 140 ps for reg -> XNOR -> buffer -> `data_out`. That path is the -35.5 ps WNS seen on the 2026-11 *and* 2027Q1 toolchains (the 2026-11 note above misattributed it to the BC->TC corner); reg2reg had +563 ps. The 700 ps clock was picked under the 0.8 constraint and is a candidate to tighten. Now guarded by `tools/check_sdc_io.py`.
- **2026-12-23 result (NRP, 2027Q1 toolchain, `a453a5a0`)**: setup WS **+382.0 ps**, hold WS +52.8 ps, period_min **318.0 ps** (3.14 GHz) on the unchanged 700 ps clock. With the IO budget restored the limit is reg2reg (+557.6 ps slack on the worst reg2reg path at 700 ps), matching the 2026-11 pin's 0.31 ns: the "6.5x Fmax regression" `6511fb56` reported was the 0.8 IO constraint, not the tool stack.
- **2026-12-23 — clock 700 -> 350 ps** (period_min 318 ps x 1.10, the suite's freq-push recipe). Synthesis re-optimizes to the new target, so period_min may move; iterate until set/period_min ~ 1.10.
- **2026-12-23 350 ps result (NRP, `6a910b87`)**: setup WS **+101.4 ps**, hold WS +52.4 ps, period_min **248.6 ps** (4.02 GHz, +28 % over 318 ps: synthesis tightened with the target), 137 logic cells. set/period_min = 1.41, not converged.
- **2026-12-23 — clock 350 -> 275 ps** (248.6 ps x 1.10). Next freq-push iteration.
- **2026-12-23 275 ps result (NRP, `7e1d5e36`)**: setup WS **+38.4 ps**, hold WS +45.4 ps, period_min **236.6 ps** (4.23 GHz, −4.8 % vs 248.6 ps), 139 logic cells. set/period_min = 1.16.
- **2026-12-23 — clock 275 -> 260 ps** (236.6 ps x 1.10). period_min moved only 4.8 % this round, so this should be the last iteration.
- **2026-12-23 260 ps result (NRP, `67befb10`) — converged.** Setup WS **+30.5 ps**, hold WS +44.5 ps, period_min **229.5 ps** (4.36 GHz, −3.0 % vs 236.6 ps), 137 logic cells. set/period_min = 1.13 and period_min now moves ~3 % per round, so the push stops here. Net over the 700 ps / clk_io_pct 0.8 starting point: Fmax 1.36 -> 4.36 GHz (3.2x).

### Known issues / open questions
- None.


## nangate45

**Status**: finishing — 2027Q1 toolchain (`6a910b87`): setup WS +40.2 ps, hold WS +75.5 ps on the 0.35 ns clock, period_min 0.31 ns (Fmax 3.23 GHz)
**Last updated**: 2026-12-23 (commit `6a910b87`)

### Configuration
- `CORE_UTILIZATION = 20` — design is so small (~200 cells) that lower util just gives breathing room for IO placement
- `PLACE_DENSITY_LB_ADDON = 0.20`
- `TNS_END_PERCENT = 100`
- Clock: `0.35 ns`

### Decisions
- **2026-03-21 (initial)**: clock 0.46 ns (Fmax ~2.17 GHz) — initial port closed cleanly with these values.
- **2026-06-04**: validated on the bazel-orfs 553c1c3 / OpenROAD 299f3015 / yosys 0.64 upgrade. QoR within tolerance (WNS 127.61 → 125.49 ps, Fmax 3.01 → 2.99 GHz, 121 → 126 cells). No changes needed.
- **2026-06-11 `a5a9f887`**: freq-push, clock 0.46 → 0.37 ns (10 % guardband over the measured floor).
- **2026-06-12 `b3c87801`**: freq-push round 4, clock 0.37 → 0.35 ns (`report_clock_min_period` × 1.10).
- **2026-11 toolchain upgrade (bazel-orfs 805ffd68 / OpenROAD 687848dd / yosys 0.68.bcr.2; Bazel 9.1.1; asap7 corner BC->TC)**: clean, WNS +0.04 ns, period_min 0.31 ns (Fmax 3.22 GHz), 123 logic cells. No change needed.
- **2026-12-23 `6a910b87` — 2027Q1 toolchain (bazel-orfs e6f9b6c6 / OpenROAD 19d21ae0 / yosys 0.72), k8s.** No config change. Setup WS +40.2 ps, hold WS +75.5 ps, period_min 0.31 ns (3.23 GHz, unchanged), 124 logic cells (+1). set/period_min = 1.13, converged.

### Known issues / open questions
- None.


## sky130hd

**Status**: finishing — 2027Q1 toolchain (`3aa9c6cf`): setup WS +101.0 ps, hold WS +291.5 ps on the 1.4 ns clock, period_min 1.30 ns (770 MHz)
**Last updated**: 2026-12-23 (commit `3aa9c6cf`)

### Configuration
- `CORE_UTILIZATION = 40`
- `TNS_END_PERCENT = 100`
- Clock: `1.4 ns`

### Decisions
- **2026-05-01 `6511fb56`**: clock relaxed in PR #109 (same shape as asap7) to match achievable Fmax on sky130hd's coarser cells.
- **2026-06-04**: validated on the bazel-orfs 553c1c3 / OpenROAD 299f3015 / yosys 0.64 upgrade. QoR within tolerance (WNS 10.95 → 22.01 ps, Fmax 0.72 → 0.73 GHz, 139 → 135 cells). No changes needed.
- **2026-11 toolchain upgrade (bazel-orfs 805ffd68 / OpenROAD 687848dd / yosys 0.68.bcr.2; Bazel 9.1.1; asap7 corner BC->TC)**: clean, WNS +0.09 ns, period_min 1.31 ns (Fmax 766 MHz), 124 logic cells. No change needed.

- **2026-12-23 `3aa9c6cf` — 2027Q1 toolchain (bazel-orfs e6f9b6c6 / OpenROAD 19d21ae0 / yosys 0.72), k8s.** No config change. Setup WS +101.0 ps, hold WS +291.5 ps, period_min 1.30 ns (770 MHz, +0.8 %), 117 logic cells (−7). set/period_min = 1.08, converged.

### Known issues / open questions
- None.


## gt2n

**Status**: finishing — 2027Q1 toolchain (`9744cae1`): GRT-parasitics setup WS +29.3 ps, hold WS +11.0 ps on the 160 ps clock, period_min 130.7 ps (7.65 GHz)
**Last updated**: 2026-12-23 (commit `9744cae1`)

### Configuration
- `CORE_UTILIZATION = 80`, `PLACE_DENSITY = 0.85`
- `MAX_ROUTING_LAYER = M11`, `MIN_CLK_ROUTING_LAYER = M4`
- `TNS_END_PERCENT = 100`
- Clock: `160 ps` (period_min 139.38 ps; ratio 1.15)

### Decisions
- **Platform bringup**: lfsr was the first gt2n design ported; two ORFS-side patches and a bsg_fakeram bump were required before any gt2n build could complete, and apply to every subsequent gt2n design (see the infra commit):
  - **`orfs-gt2n-flow-build.patch`**: ORFS `flow/BUILD` hardcodes a per-platform allowlist for its Bazel glob/file-type rules; omitted gt2n.
  - **`orfs-no-rcx-spef-stub.patch`**: gt2n has no OpenRCX rules file, so ORFS never writes a SPEF; Bazel's declared-output contract requires `6_final.spef` to exist. Patch writes an empty SPEF when RCX isn't enabled.
  - **bsg_fakeram bump**: gt2n analytical bitcell/timing/pin-layer support.
- Reaches `_final` with WNS = 0, 0 DRC violations. Congestion never exceeded ~25% usage on any layer.
- **No antenna cells**: gt2n PDK ships no antenna filler cells. GRT-0246 ("no antenna cell found in the design library") fires on every gt2n build — benign; the router uses wire-jumping to resolve antenna violations, reaching 0 antenna DRC violations in the final report.
- **Backside PDN**: gt2n uses BSPDN (BPR followpins → BM1 → BM2 stripes, entirely on the backside stack). Signal layers M1–M13 carry no power. No `pdn.tcl` override is needed for std-cell-only designs — `platforms/gt2n/pdn.tcl` handles BSPDN correctly out of the box.

- **2026-12-23 `9744cae1` — 2027Q1 toolchain (bazel-orfs e6f9b6c6 / OpenROAD 19d21ae0 / yosys 0.72), k8s.** No config change. `_grt_report` (gt2n has no RCX rules): setup WS **+29.3 ps**, hold WS **+11.0 ps**, period_min 130.7 ps (7.65 GHz, **+6.6 %** vs 139.38 ps), 207 logic cells. Matches the local bring-up build of the same pin. set/period_min = 1.22: PPA-pass candidate (~145 ps).

### Known issues / open questions
- None.
