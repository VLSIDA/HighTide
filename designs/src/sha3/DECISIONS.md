# sha3 Design Decisions

Per-platform notes on tuning, workarounds, and platform-specific quirks for `sha3` (SHA3 hash engine, Verilog).  See `CLAUDE.md` (root) for the canonical upstream-bug index.

## Hermetic RTL generation (2026-07, gallery-style)

`sha3.v` is generated hermetically by Bazel from **Chisel 3.6.1** run under
`rules_scala`, replacing `dev/setup.sh`'s sbt-from-curl + Haskell-installed JDK.
The upstream ucb-bar/sha3 Chisel sources (`@sha3_src`) plus the checked-in
`Sha3Top.scala` / `DpathModule.scala` / emitter are compiled by a `scala_binary`
(`:sha3_emitter`) and run by the `:gen_sha3` genrule; no `dev/repo` submodule.

- **Toolchain (shared with gemmini)**: `rules_scala` 7.1.5 + `rules_jvm_external`
  Maven, pinning `chisel3 3.6.1` + `chisel3-plugin 3.6.1` + `firrtl 1.6.0`,
  Scala **2.13.12**. rules_scala's default 2.13 toolchain is 2.13.17, but
  chisel3-plugin 3.6.1 is only published for Scala ≤ 2.13.14 and is built
  against 2.13.12's scalac internals — so the scala compiler/library/reflect
  artifacts are overridden to 2.13.12 (`scala_deps.overridden_artifact`).
  A hermetic `remotejdk_17` runs scalac (`.bazelrc`).
- **Reproducibility**: Chisel embeds absolute compile-time `.scala` paths (incl.
  the bazel cache hash) in `// @[...]` source-locator comments; the genrule
  `sed`-normalizes those to a stable `src/main/scala/...` path. Chisel emit is
  otherwise deterministic.
- **Equivalence**: asap7 `_final` QoR is **byte-identical to the results.html
  baseline** (area, cells, slack, Fmax, power). The only source diff vs the old
  committed `.v` is the `sha3/` subdir in the `@[...]` comment paths (the old
  flow copied upstream files under `src/main/scala/sha3/`).

Mid-size combinational-heavy core (~20k stdcells, no macros).

## asap7

**Status**: finishing — 2027Q1 toolchain (`6a910b87`): setup WS +8.7 ps, hold WS +68.9 ps on the 1040 ps clock, period_min 1031.3 ps (970 MHz)
**Last updated**: 2026-12-23 (commit `6a910b87`)

### Configuration
- `CORE_UTILIZATION = 65` — from the 2026-11-19 bazeltuner sweep
- `PLACE_DENSITY = 0.72`
- Clock: `1040 ps` (IO delays `clk_period * clk_io_pct`, 0.2)

### Decisions
- None recorded — initial port closed at these values.
- **2026-06-04**: validated on the bazel-orfs 553c1c3 / OpenROAD 299f3015 / yosys 0.64 upgrade. Closes clean: WNS +136 ps on the 1000 ps clock (Fmax 1.16 GHz), util 72.5%, 18245 logic cells. No change needed.
- **2026-06-11/12 freq-push (`a5a9f887`, `b3c87801`)**: clock 1000 → 950 → 929 ps (last step: `report_clock_min_period` × 1.10). Util 70 ("combinational logic packs tight") / density 0.75 unchanged.
- **2026-11 toolchain upgrade (bazel-orfs 805ffd68 / OpenROAD 687848dd / yosys 0.68.bcr.2; Bazel 9.1.1; asap7 corner BC->TC)**: **setup-positive even at TC** -- WNS +73.28 ps, period_min 855.72 ps (Fmax 1.17 GHz), 17994 logic cells. No change needed.
- **bazeltuner sweep → 850 ps / util 65 / density 0.72 (2026-11-19)**: a
  12-trial CLK×UTIL×DENSITY campaign (VLSIDA/bazeltuner, spec
  `suites/hightide/specs/sha3_asap7.json`, seed 1) found the knob point
  65/0.72; the raw best (750 ps target) reaches period_min 772.7 ps but
  violates its own SDC (WS −23 ps), and the 800 ps iteration also misses
  (WS −13 ps). The fastest clean-closing config is **850 ps / 65 / 0.72**:
  final fmax 1.207 GHz (period_min 828.7 ps), WS +21 ps / TNS 0 — **+3.3 %
  Fmax** over the prior 929 ps / 70 / 0.75 baseline (1.169 GHz, WS +73) at
  +7.7 % core area (3534.8 vs 3282.6 µm²) and +10.6 % power (10.0 vs
  9.1 mW). Committed. Target-chasing note: period_min follows the synth
  target (772.7 @750 → 813.1 @800 → 828.7 @850), so the floor quoted is
  per-target, not absolute.
- **2026-12-05 — IO delays from the period.** The flat 10 ps input/output delays had no stated basis; they now use `[expr $clk_period * $clk_io_pct]` (0.2). Reruns from synthesis. Result: period_min 947.6 ps (1.055 GHz, −12.6 % vs 828.7 ps), setup WS −97.6 ps / TNS −112 ns at 850 ps, hold +82 ps — sha3's critical paths touch the ports, so the 170 ps per-side budget costs Fmax directly. Clock loosened 850 -> 1040 ps (2026-12-05), period_min x 1.10 per the suite's freq-push rule. Closes at 1040 ps: setup WS +25.5 ps / TNS 0, hold WS +81.8 ps, period_min 1014.5 ps (986 MHz, -18 % vs the 10 ps-budget 1.207 GHz). period_min rose with the looser target (947.6 @ 850 -> 1014.5 @ 1040), so the x1.10 rule doesn't converge here; accepted as closed.
- **2026-12-23 `6a910b87` — 2027Q1 toolchain (bazel-orfs e6f9b6c6 / OpenROAD 19d21ae0 / yosys 0.72), k8s.** No config change. Setup WS **+8.7 ps** (was +25.5), hold WS +68.9 ps, period_min 1031.3 ps (970 MHz, −1.6 % vs 1014.5 ps), 19,024 logic cells. Within the ~5 % QoR rule; set/period_min = 1.01.

### Known issues / open questions
- None.

## nangate45

**Status**: finishing — 2027Q1 toolchain (`3aa9c6cf`): setup WS +328.2 ps, hold WS +117.3 ps on the 2.09 ns clock, period_min 1.76 ns (568 MHz); logic cells +16.2 % (flagged)
**Last updated**: 2026-12-23 (commit `3aa9c6cf`)

### Configuration
- `CORE_UTILIZATION = 45`
- `PLACE_DENSITY_LB_ADDON = 0.20`
- Clock: `2.09 ns`

### Decisions
- None recorded.
- **2026-06-04**: validated on the bazel-orfs 553c1c3 / OpenROAD 299f3015 / yosys 0.64 upgrade. Closes clean: WNS +487 ps on the 2.5 ns clock, util 45.4%, 20181 logic cells. No change needed.
- **2026-06-11/12 freq-push (`a5a9f887`, `b3c87801`)**: clock 2.5 → 2.22 → 2.09 ns (last step: `report_clock_min_period` × 1.10).
- **2026-11 toolchain upgrade (bazel-orfs 805ffd68 / OpenROAD 687848dd / yosys 0.68.bcr.2; Bazel 9.1.1; asap7 corner BC->TC)**: clean, WNS +0.33 ns, period_min 1.76 ns (Fmax 568 MHz), 16932 logic cells.

- **2026-12-23 `3aa9c6cf` — 2027Q1 toolchain (bazel-orfs e6f9b6c6 / OpenROAD 19d21ae0 / yosys 0.72), k8s.** No config change. Timing unchanged: setup WS +328.2 ps, hold WS +117.3 ps, period_min 1.76 ns (568 MHz). **19,670 logic cells, +16.2 % vs 16,932 — FLAGGED** (15,525 combinational, 1,600 sequential, 1,386 timing-repair buffers, 630 inverters, 529 clock buffers/inverters). The 2026-11 per-class split was not recorded, so the growth is not yet attributed to synthesis vs repair; compare `1_synth` stats against the 2026-11 build.

### Known issues / open questions
- Logic cells +16.2 % on the 2027Q1 toolchain with timing unchanged; source (yosys 0.72 mapping vs resizer) not yet attributed.


## sky130hd

**Status**: finishing — 2027Q1 toolchain (`43e3f3d6`): setup WS +0.70 ns, hold WS +0.48 ns on the 10 ns clock, period_min 9.30 ns (107.6 MHz)
**Last updated**: 2026-12-23 (commit `43e3f3d6`)

### Configuration
- `CORE_UTILIZATION = 35`, `CORE_ASPECT_RATIO = 0.6` (wide die balances H/V routing demand), `PLACE_DENSITY = 0.42`, `TNS_END_PERCENT = 100`
- Clock: `10 ns`

### Decisions
- **PPA area optimization (2026-05-18):** old `CORE_UTILIZATION = 25`
  (commit `caba4c83`) was over-conservative — sha3 is pure std-cell
  logic (no macros) so the coarse-macro-pitch rationale didn't apply.
  Util sweep on sky130hd (clock fixed at 10 ns):
  - `25` (baseline): 33.6% achieved, die 519 372 µm², WNS +0.823 ns
  - `55`: **unroutable** — GRT met2 105 % usage, ~9 000 total overflow
  - `35`: **clean** — 44.6 % achieved, die **371 356 µm² (−28.5 %)**,
    power −7 %, GRT 0 overflow, 0 DRC, WNS +0.079 ns (still met)
  Settled at `35`: the practical ceiling at the 10 ns clock. Denser
  packing spends nearly all the timing slack (WNS +0.823 → +0.079), so
  util can't go higher without WNS going negative and the clock can't be
  tightened (no slack left) — the 28.5 % die / 7 % power cut at
  iso-frequency is the right trade. Still far below asap7's util 70 /
  nangate45's 45 for the same RTL: sky130hd's 5-metal stack, not cell
  packing, is the wall here. `PLACE_DENSITY = 0.42` tracks the target;
  `TNS_END_PERCENT = 100` gives repair_timing full budget for the thin
  positive slack.
- **2026-06-04**: validated on the bazel-orfs 553c1c3 / OpenROAD 299f3015 / yosys 0.64 upgrade. Closes clean with markedly more slack than before — WNS +0.079 → +0.636 ns at the 10 ns clock (the new synth/place leaves the thin-slack design more headroom), util 45.1%, die 387 780 µm² (+4.4% vs the 2026-05-18 number, within tolerance). Left as-is; a future util sweep could reclaim the new slack as area.
- **2026-11 toolchain upgrade (bazel-orfs 805ffd68 / OpenROAD 687848dd / yosys 0.68.bcr.2; Bazel 9.1.1; asap7 corner BC->TC)**: the new global router tips util 35 into GRT-0116 (42 overflow violations, capacity 15 vs usage 17) -- same routability-trade class as litedram-sky130hd in the 2026-06 upgrade. Relaxed CORE_UTILIZATION 35->30: routes clean, WNS +0.86 ns, period_min 9.14 ns (Fmax 109 MHz), 16870 logic cells.
- **2026-12-10 die-aspect experiment (GRT only, util 35, density 0.42, local)**: sky130hd has ~4.7 horizontal tracks/µm (met1/met3/met5) vs ~3.3 vertical (met2/met4), and met2 was the busiest layer in 15 of 16 finishing sky designs. Varying `CORE_ASPECT_RATIO` (height/width) at the util that overflows on a square die:

  | aspect | H usage % | V usage % | met2 % | overflow viols | wirelength (µm) |
  |---|---|---|---|---|---|
  | 1.6 (tall) | 81.8 | 94.8 | 98.9 | 6649 | 2 163 543 |
  | 1.0 (square) | 75.5 | 84.2 | 89.5 | 43 | 1 837 442 |
  | **0.6 (wide)** | 76.7 | 75.1 | 81.4 | **0** | **1 725 579** |

  A wide die balances H and V demand, routes util 35 clean, and shortens wire 6 %. Candidate for a sky130hd-wide default on std-cell-dominated designs (not yet applied to sha3's committed config, which is util 30 on a square die; adopt at the next sha3-sky rerun).

- **2026-12-18: util 30 -> 35 on the wide die (aspect 0.6), applied.** Local `_final`: die 417 723 -> 358 301 µm² (−14 %), utilization 38.1 -> 43.3 %, setup WS +0.63 ns (was +0.86), hold WS +0.52 ns, Fmax 106.7 MHz (was 110, −3 %), power 32.7 mW (was 33.8). Detailed route took most of the 6.8 h run.

- **2026-12-23 `43e3f3d6` — 2027Q1 toolchain (bazel-orfs e6f9b6c6 / OpenROAD 19d21ae0 / yosys 0.72), k8s.** No config change (util 35 on the wide die still routes). Setup WS **+704 ps**, hold WS **+482 ps**, period_min 9.30 ns (107.6 MHz, +0.8 % vs 106.7 MHz), 17,449 logic cells. Within the ~5 % rule.

### Known issues / open questions
- None.

## gt2n

**Status**: finishing — 2027Q1 toolchain (`2f5c84eb`): setup WS +81.5 ps, hold WS +9.6 ps on the 425 ps clock (GRT timing), period_min 343.5 ps (2.91 GHz)
**Last updated**: 2026-12-23 (commit `2f5c84eb`)

### Configuration
- `CORE_UTILIZATION = 85`, `PLACE_DENSITY = 0.90`
- `MAX_ROUTING_LAYER = M11`, `MIN_CLK_ROUTING_LAYER = M4`
- `HOLD_SLACK_MARGIN = 3`, `TNS_END_PERCENT = 100`
- Clock: `425 ps`

### Decisions
- Reaches `_final` with 0 DRC/timing violations.
- **`HOLD_SLACK_MARGIN = 3`**: needed to clear small IO-input-path hold violations at this clock target without paying a clock-period cost.
- **2026-11-16 utilization push (75 → 85)**: BSPDN-headroom probe swept
  util {85, 90, 95} × {stock, CELL_PAD 1/1, ROUTING_LAYER_ADJUSTMENT
  0.65}. util 85 = **96.2% actual GPL utilization** (post-floorplan
  growth ≈ +13%) and closes clean on stock knobs: 0 DRT violations,
  0 antenna, +0.86 ns clock slack. util ≥ 90 is infeasible outright
  (GPL-0301 > 100% actual) — every knob variant fails identically, so
  the ceiling is area accounting, not routing. Neither padding nor
  layer adjustment was needed: gt2n local routing capacity is not the
  limiter at full occupancy. Die area −21%.
- **2026-12-05 — IO delays from the period.** The flat 10 ps input/output delays had no stated basis; they now use `[expr $clk_period * $clk_io_pct]` (0.2). Reruns from synthesis. Result (global-route timing): closes at 425 ps — setup WS +67.5 ps / TNS 0, hold WS +5.5 ps, period_min 357.5 ps (2.80 GHz; was 423.2 ps). Room to tighten (period_min × 1.10 ≈ 393 ps).

- **2026-12-23 `2f5c84eb` — 2027Q1 toolchain (bazel-orfs e6f9b6c6 / OpenROAD 19d21ae0 / yosys 0.72), k8s.** No config change. `_grt_report`: setup WS **+81.5 ps**, hold WS **+9.6 ps**, period_min 343.5 ps (2.91 GHz, **+4.1 %** vs 357.5 ps), 20,699 logic cells. set/period_min = 1.24.

### Known issues / open questions
- Knob ceiling ~85–88 before GPL-0301; a 87/88 bracket run could shave
  a few more % if ever needed.
- Clock has room to tighten (2027Q1 period_min 343.5 ps × 1.10 ≈ 378 ps).
