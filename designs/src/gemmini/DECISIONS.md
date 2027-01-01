# gemmini Design Decisions

Per-platform notes on tuning, workarounds, and platform-specific quirks for `gemmini` (Berkeley ML systolic array accelerator, Chisel/Scala).  See `CLAUDE.md` (root) for the canonical upstream-bug index.

## Hermetic RTL generation (2026-07, gallery-style)

`gemmini.v` is generated hermetically by Bazel from **Chisel 3.6.1** run under
`rules_scala` (the same toolchain as sha3 — see `designs/src/sha3/DECISIONS.md`
for the Maven/Scala-2.13.12 override details), replacing `dev/setup.sh`'s
sbt-from-curl. The upstream ucb-bar/gemmini Chisel sources (`@gemmini_src`) plus
the checked-in `GemminiMeshTop.scala` / `Arithmetic.scala` / emitter are compiled
by `:gemmini_emitter` and run by the `:gen_gemmini` genrule; no `dev/repo`
submodule. These designs are chisel3-only (no rocket-chip/chipyard), so a plain
`scala_binary` suffices — no rules_chisel / CIRCT / firtool.

- **Reproducibility**: same `@[...]` source-path normalization as sha3.
- **Equivalence**: the generated `gemmini.v` is **byte-identical to the
  previously-committed RTL modulo the `@[...]` source-locator comments** (the
  logic is unchanged), so QoR tracks the results.html baseline.

Large macro-heavy ML accelerator with FakeRAM black-boxes for the accumulator and scratchpad SRAMs.

## Active workarounds (all platforms)

- ~~**ODB-1200** in CTS-time `repair_timing` — `SETUP_MOVE_SEQUENCE = "unbuffer,sizeup,swap,buffer,clone"` (drop `split_load`).~~ **Removed 2026-06-04** on the bazel-orfs 553c1c3 / OpenROAD 299f3015 upgrade — the resizer bug is fixed, so the default move sequence (with `split_load`) is restored and all three platforms close cleanly with no ODB-1200. See [HighTide#75](https://github.com/VLSIDA/HighTide/issues/75).

## asap7

**Status**: finishing — 2027Q1 toolchain (2026-12-24, `d44150f7`): setup WS +102.7 ps, hold WS +17.1 ps on the 1500 ps clock (period_min 1397.3 ps, Fmax 715.7 MHz); meets the −100 ps target
**Last updated**: 2026-12-13 (commit `5b232d78`)

### Configuration
- `CORE_UTILIZATION = 43` — macro-heavy; kept moderate so the router can get around macro pin clusters
- `io.tcl` (`IO_CONSTRAINTS` + `FOOTPRINT_TCL`), `pdn.tcl` (`PDN_TCL`) — manual IO placement + power grid
- `PRE_CTS_TCL = pre_cts.tcl` — `io_latency_shift` + `io_latency_shift_ft` (base 0.2 × period)
- Clock: `1500 ps`

### Decisions
- **2026-03-19 (initial)**: `CORE_UTILIZATION = 35` — macro-heavy; lower std-cell density helps router around macro pin clusters.
- **2026-05-03 `45b54bd1`**: closed timing in PR #114 by combining the SETUP_MOVE_SEQUENCE workaround for ODB-1200 with appropriate clock period.
- **2026-05-20 `25d55d07`**: PPA campaign #2 promoted `CORE_UTILIZATION` 35 → 43 (closed-flow optimum).
- **2026-06-04 toolchain upgrade**: removed the SETUP_MOVE_SEQUENCE workaround (ODB-1200 fixed in OpenROAD 299f3015). Closes clean on the 1.5 ns clock: WNS +70.5 ps (Fmax 0.70 GHz), util 44.8%, 675388 logic cells. No SDC/RTL change.
- **2026-11 toolchain upgrade (bazel-orfs 805ffd68 / OpenROAD 687848dd / yosys 0.68, asap7 BC→TC corner)**: finishes clean (zero DRC/slew/cap violations), 660 386 logic cells (−2.2 % vs 675 388). Timing shows the corner swap: WS −205 ps on the 1.5 ns clock, period_min 1705 ps — advisory per the TC-corner policy; re-derive the clock to ~1.9 ns (period_min × 1.10) in the constraints pass.

#### 2026-12-13 — −100 ps slack target met (`5b232d78`)

The −205 ps setup miss was register→output paths timed against an ideal clock. `pre_cts.tcl` now sources `io_latency_shift.tcl` + `io_latency_shift_ft.tcl` (`io_latency_shift clk [0.2 × period]`); clock unchanged at 1500 ps. NRP `_final`: setup WS **+84.3 ps** (TNS 0), hold WS **+14.4 ps** (TNS 0), Fmax 706.4 MHz (period_min 1416 ps, set/period_min 1.06), power 175.2 mW.

#### 2026-12-24 — 2027Q1 toolchain (`d44150f7`)
- NRP `_final` on bazel-orfs e6f9b6c6 / OpenROAD 19d21ae0 / yosys 0.72, no config change: setup WS **+102.7 ps**, hold WS **+17.1 ps**, period_min **1397.3 ps** (715.7 MHz, +1.3 % vs 1416 ps; set/period_min 1.07), 606,884 logic cells (−8.1 % vs the 2026-11 660,386), 168.1 mW (−4.1 %). 151 max-slew violations, 0 max-cap (advisory).

### Known issues / open questions
- None.

## nangate45

**Status**: finishing — 2027Q1 toolchain (2026-12-24, `6ca6ba52`): setup WS +133.0 ps, hold WS +54.8 ps on the 2.94 ns clock (period_min 2.81 ns); meets the −100 ps target
**Last updated**: 2026-12-24 (commit `6ca6ba52`)

### Configuration
- `CORE_UTILIZATION = 43`
- Clock: `2.94 ns`

### Decisions
- **2026-03-21 (initial port)**: `CORE_UTILIZATION = 35`, clock 2.5 ns.
- **2026-05-03 `45b54bd1`**: closed timing in PR #114, same workaround as asap7; clock 2.5 → 3.0 ns.
- **2026-05-20 `25d55d07`**: PPA campaign #2 promoted `CORE_UTILIZATION` 35 → 43 and the clock 3.0 → 2.94 ns.
- **2026-06-04 toolchain upgrade**: removed SETUP_MOVE_SEQUENCE (ODB-1200 fixed). Closes clean: WNS +115.7 ps on the 3.0 ns clock, util 43.7%, 376009 cells.
- **2026-11 toolchain upgrade**: passes unchanged — WS +0.10 ns at the pushed 2.94 ns clock (period_min 2.84 ns), 368 041 logic cells (−2.1 %), zero violations.
- **2026-12-24 — 2027Q1 toolchain (`6ca6ba52`)**: NRP `_final` on bazel-orfs e6f9b6c6 / OpenROAD 19d21ae0 / yosys 0.72, no config change: setup WS **+133.0 ps**, hold WS **+54.8 ps**, period_min **2.81 ns** (356.3 MHz, +1.1 % vs 2.84 ns), 352,806 logic cells (−4.1 % vs 368,041), 331.4 mW. 0 max-slew / 1 max-cap violation (advisory).

### Known issues / open questions
- None.

## sky130hd

**Status**: finishing — 2027Q1 toolchain (2026-12-24, `3f4942f5`): setup WS +466.8 ps, hold WS +294.7 ps on the 13 ns clock (period_min 12.53 ns, 79.8 MHz); meets the −100 ps target
**Last updated**: 2026-12-24 (commit `3f4942f5`)

### Configuration
- `CORE_UTILIZATION = 36` — lowest util across the platforms; sky130hd macro-pin congestion is worst here
- Clock: `13 ns`

### Decisions
- **2026-05-03 `45b54bd1`**: closed timing in PR #114.  Util had to drop further than asap7/nangate45 to keep GP overflow under control on the macro-heavy floorplan.
- **2026-06-04 toolchain upgrade**: removed SETUP_MOVE_SEQUENCE (ODB-1200 fixed). Closes clean: WNS +338.5 ps on the 13 ns clock, util 33.8%, 323582 cells.
- **2026-11 toolchain upgrade**: passes unchanged — WS +0.40 ns at the 13 ns clock (period_min 12.6 ns), 319 293 logic cells (−1.3 %), zero violations. (Also restored the `## sky130hd` header lost in an earlier edit — this section had been orphaned inside gt2n.)

- **2026-12-24 — 2027Q1 toolchain (`3f4942f5`)**: NRP `_final` on bazel-orfs e6f9b6c6 / OpenROAD 19d21ae0 / yosys 0.72, no config change: setup WS **+466.8 ps**, hold WS **+294.7 ps**, period_min **12.53 ns** (79.8 MHz, +0.6 % vs 12.6 ns), 305,346 logic cells (−4.4 % vs 319,293), 484.2 mW, 28 max-slew / 1 max-cap violations. Meets the −100 ps target; the 13 ns clock is 1.04 × period_min.

#### 2027-01-01 — gemmini: die shrink, CORE_UTILIZATION 30 -> 36
- The 2027Q1 run reached 33.3 % instance utilization on a 13.803 mm² die with positive setup slack, so the core is oversized. Raised `CORE_UTILIZATION` 30 -> 36 (~17 % smaller core); placement density settings unchanged. Reruns from floorplan; back off if global route congests or setup falls below −100 ps.

### Known issues / open questions
- None.

## gt2n

**Status**: passes on the 2027Q1 toolchain — 2026-12-30 (NRP, `29d75e5`, GRT-parasitics report): setup WS +456.3 ps, hold WS +3.3 ps on the 1450 ps clock (Fmax 1006 MHz)
**Last updated**: 2026-12-30

### Configuration
- `CORE_UTILIZATION = 87` (`PLACE_DENSITY = 0.94`) — much higher than the other platforms' 30-35%; unlike asap7/nangate45/sky130hd, gt2n handles this design's macro pin density well at high utilization. 40% was tried and performed far worse (timing-repair non-convergence, 3.3x cell-count blowup); 90% failed outright (GPL-0301, real GP utilization hit 103% against the 90% nominal target).
- `MAX_ROUTING_LAYER = M11`, `MIN_CLK_ROUTING_LAYER = M4`
- `TNS_END_PERCENT = 100`
- `io.tcl` (`FOOTPRINT_TCL`)
- `PRE_CTS_TCL = pre_cts.tcl` — `io_latency_shift` (base 0.2 × period); IO delays in `constraint.sdc` are plain `clk_io_pct * period`
- Clock: `1450 ps`

### Decisions
- **2026-08-30 `369d583` (initial configuration)**: clock 1450 ps (Fmax 689.7 MHz); input delay set to `clk_io_pct * period` + 67 ps (357 ps vs 290 ps) to relieve hold at the IO boundary — the worst hold violations were on input-port feedthrough paths, not reg2reg (which closed clean). Replaced by `io_latency_shift` on 2026-12-06.
- **2026-08-30 `369d583`**: initial gt2n port. Setup closes cleanly (WNS +2.38 ps, 0 violations). Hold has 15 residual violations (worst -9.83 ps, TNS -31.85 ps). `HOLD_SLACK_MARGIN` was evaluated as an alternative to the input-delay bump but any value large enough to help (e.g. 67) caused CTS-time repair to insert tens of thousands of hold buffers, congesting detailed placement to a hard failure (DPL-0036); smaller values (5, 10) avoided the crash but didn't reliably improve on the input-delay-only result.
- **2026-12-05 (local, 2026-11 pin)**: full flow at 1450 ps finishes with 0 DRC. GRT-parasitics report (gt2n has no `_final_report`): setup WS +41.7 ps (Fmax 710 MHz), hold WS/TNS −10.05 ps. Detailed route peaked at 220 GB (16 threads), so gemmini-gt2n stays a local build (the 128Gi NRP pod OOM-killed).
- **2026-12-06 (local, ac3508a0)**: the `+ 67` ps input-delay literal is gone; `pre_cts.tcl` opts in to `io_latency_shift` (base 0.2 × period). Measured: inputs 373.8–409.4 ps (1120 ports), outputs 373.8–409.6 ps (1632 ports). Closes at 1450 ps with 0 DRC; GRT report setup WS +431.2 ps, hold WS +2.9 ps, TNS 0/0, Fmax 982 MHz (was +41.7 / −10.05 ps, 710 MHz with the literal). The old hold violators were IO paths timed against an ideal clock. Fmax headroom: a tighter clock (period_min ~1019 ps → ~1120 ps target) is the next PPA step.
- **2026-12-30 — 2027Q1 toolchain (bazel-orfs e6f9b6c6 / OpenROAD 19d21ae0 / yosys 0.72): passes, no config change (NRP, `29d75e5`).** GRT report: setup WS **+456.3 ps**, hold WS **+3.3 ps** at 1450 ps; period_min 993.7 ps (Fmax 1006 MHz, +2.5 % vs 982 MHz), 871,250 logic cells, power 126 mW, skew 19 ps. The full flow, detailed route included, finished on a 16 CPU / 128Gi NRP pod, which OOM-killed on the 2026-11 pin.

### Known issues / open questions
- No `_final_report` timing on gt2n (no OpenRCX rules); QoR is from the GRT-parasitics report.
- Detailed route peaked ~220 GB (16 threads) on the 2026-11 pin; on 2027Q1 it fit a 16 CPU / 128Gi NRP pod.
