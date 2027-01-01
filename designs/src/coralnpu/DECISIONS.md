# coralnpu Design Decisions

Per-platform notes on tuning, workarounds, and platform-specific quirks for `coralnpu` (Google CoreMiniAxi NPU).  See `CLAUDE.md` (root) for the canonical upstream-bug index.

Mid-large NPU with several FakeRAM macros.  Hierarchical synthesis required for tractable build times.

## Hermetic RTL generation (2026-07, gallery-style Chisel 7)

coralnpu is the one design that could not preserve its exact prior RTL while
becoming hermetic (its old flow was a *nested* Bazel 7.4.1 Chisel-7 build +
sv2v + heavy perl, none of which is hermetic in the parent Bazel).  It was
therefore **ported to the bazel-orfs gallery's Chisel-7 flow**, which *does*
change the RTL/QoR (accepted trade-off) — see the flagged delta below.

- **Toolchain**: `rules_chisel` 0.3.1 elaborates the Chisel 7 sources to FIRRTL;
  `fir_library` + `verilog_directory` (bazel-orfs-verilog) run **firtool** to
  SystemVerilog.  Runs on **Scala 2.13.17** (the cross-build version), coexisting
  with the 2.13.12 used by the Chisel-3.6.1 designs (sha3/gemmini) via
  `scala_config.settings(scala_versions=[...])` + the `scala_version` attribute.
- **Source**: `@coralnpu` (google-coral) at the gallery's SHA `04c48f55` (the old
  submodule was `7731fd6e`), plus its Chisel-7 dep tree (`@rocket_chip`,
  `@diplomacy`, `@common_cells`, `@cvfpu`, `@fpu_div_sqrt_mvp`).  Patched with
  the gallery's `chisel7-compat.patch` + the two `cvfpu-*` patches.
- **Memory refactor as a declarative patch**: `patches/fakeram-memories.patch`
  replaces `hdl/verilog/Sram_512x128.v` / `Sram_2048x128.v` with FakeRAM-backed
  blackboxes (`module Sram_512x128 -> fakeram_512x128`, from `macros.v` →
  `fakeram_512x128_1rw` in `sram/` LEF+LIB).  Was a manual `cp` in the old
  `setup.sh`; now applied on `@coralnpu`.
- **Frontend**: the generated SystemVerilog is fed to **yosys-slang**
  (`SYNTH_HDL_FRONTEND=slang` + `SYNTH_SLANG_ARGS` with the common_cells include
  dir), matching the gallery — not the old sv2v/perl Verilog-2005 path.
- `:rtl` = `//designs/src/coralnpu/chisel:coralnpu_all_sv` + `macros.v`.  The
  submodule, `setup.sh`, `install/`, and `Sram_*_REPLACE.v` are removed;
  `macros.v`, `sram/` LEF+LIB, and `dev/generated/fakeram_*.cfg` are kept.

**QoR change (flagged regression)**: the new Chisel-7 RTL differs structurally
from the old sv2v/perl output, so QoR shifts from the results.html baseline
(die 112967 / core 111567 / util 40.5 / cells 156942 / Fmax 0.35 / power 71.4).
See the per-platform QoR captured after this port lands.

## Common to all platforms

- `SYNTH_HIERARCHICAL = 1` — flat synthesis runs out of memory / time on this design's hierarchy.
- `TNS_END_PERCENT = 100` — repair every violator (target Fmax is loose enough that this converges).

## asap7

**Status**: finishing — 2027Q1 toolchain (2026-12-24, `03fe981f`): setup WS +29.8 ps, hold WS +42.4 ps on the 4780 ps clock (Fmax 210.5 MHz); meets the −100 ps target
**Last updated**: 2026-12-13 (commit `5b232d78`)

### Configuration
- `CORE_UTILIZATION = 40`
- `PLACE_DENSITY_LB_ADDON = 0.20`
- `RTLMP_MIN_CHANNEL_SIZE = "12 12"` — channel equivalent of the old 6×6 halo (small, since asap7 cells are physically tiny)
- `SKIP_ANTENNA_REPAIR_POST_DRT = 1` — the post-DRT antenna-repair loop diverges on this design (39 h+ in `5_route`)
- Clock: `4780 ps` (reg2reg floor × 1.10)

### Decisions
- **2026-04-26 `643ba623`**: initial close.  Halo 6×6 chosen to keep std cells out of macro shadow but avoid wasting die area.
- **2026-06-04**: validated on the bazel-orfs 553c1c3 / OpenROAD 299f3015 / yosys 0.64 upgrade. Closes clean: WNS +123 ps on the 3000 ps clock, util 40.5%, 156858 logic cells, 2 macros. No change needed.
- **2026-11 toolchain upgrade (bazel-orfs 805ffd68 / OpenROAD 687848dd / yosys 0.68)**: reaches `_final` with no knob changes. WS −1347 ps @ 3000 ps on the new TC corner (advisory per the BC→TC corner policy), period_min 4347 ps → re-derive clock ≈ 4.8 ns in the later asap7 constraints pass. 187 079 logic cells (+19 % vs 156 858) — corner-driven upsizing (TC libs are slower, synth/repair compensate with drive strength), not a flow regression.
- **2026-11-06 `1f836c9a`**: `MACRO_PLACE_HALO "6 6"` migrated to `RTLMP_MIN_CHANNEL_SIZE "12 12"` (the pin deprecates RTLMP halos; halo x,y ≈ channel 2x,2y).
- **2026-11-20 `c52b5a00`**: `SKIP_ANTENNA_REPAIR_POST_DRT = 1` — the post-DRT antenna-repair loop diverged (39 h+ inside `5_route`); see the CLAUDE.md antenna-repair divergence row.
- **2026-12-13 — clock to 4780 ps for the −100 ps target (`5b232d78`).** 4780 ps is the reg2reg floor x 1.10. NRP `_final`: setup WS **+41.3 ps** (TNS 0), hold WS **+46.9 ps** (TNS 0), Fmax 211 MHz, power 14.4 mW. Meets the −100 ps target.
- **2026-12-24 — 2027Q1 toolchain (`03fe981f`).** NRP `_final` on bazel-orfs e6f9b6c6 / OpenROAD 19d21ae0 / yosys 0.72, no config change: setup WS **+29.8 ps**, hold WS **+42.4 ps**, period_min **4750.2 ps** (210.5 MHz, −0.2 % vs 211 MHz) at the 4780 ps clock, 168,398 logic cells (−10.0 % vs the 2026-11 187,079). Meets the −100 ps target.

### Known issues / open questions
- Post-DRT antenna repair is skipped (`SKIP_ANTENNA_REPAIR_POST_DRT`) to dodge the diverging loop; retry full repair on each pin bump.

## nangate45

**Status**: finishing — 2027Q1 toolchain with `io_latency_shift` (2026-12-24, `f5269518`): setup WS +486.7 ps, hold WS +67.6 ps on the 9 ns clock (period_min 8.51 ns, 117.5 MHz); meets the −100 ps target
**Last updated**: 2026-12-24

### Configuration
- `CORE_UTILIZATION = 40`
- `PLACE_DENSITY_LB_ADDON = 0.20`
- `RTLMP_MIN_CHANNEL_SIZE = "80 80"` — channel equivalent of the old 40×40 halo; much larger than asap7 because nangate45's cells are ~10× wider, so the equivalent stdcell-rows-of-clearance value scales up
- `PRE_CTS_TCL = pre_cts.tcl` — `io_latency_shift` (base 0.2 × period, `io_aresetn` excluded), as on sky130hd
- Clock: `9 ns`

### Decisions
- **2026-04-26 `643ba623`**: halo bumped to 40×40 (vs asap7's 6×6) — same number of stdcell tracks of macro clearance, just expressed in micrometers at nangate45's pitch.
- **2026-06-04**: validated on the bazel-orfs 553c1c3 / OpenROAD 299f3015 / yosys 0.64 upgrade. Closes clean: WNS +998 ps on the 9 ns clock, util 40.3%, 140663 logic cells, 2 macros. No change needed.
- **2026-11 toolchain upgrade (bazel-orfs 805ffd68 / OpenROAD 687848dd / yosys 0.68)**: reaches `_final` with no knob changes. WS −0.09 ns @ 9 ns, same async reset-removal check path as the sky130hd 2026-06 precedent below (accepted; fixing it would be a constraint change). period_min 9.09 ns. 149 845 logic cells (+6.5 % vs 140 663) — **flagged** (above the ~5 % guideline) but accepted: growth is in timing-repair buffering, no knob recovered it without hurting timing.
- **2026-11-06 `1f836c9a`**: `MACRO_PLACE_HALO "40 40"` migrated to `RTLMP_MIN_CHANNEL_SIZE "80 80"` (halo x,y ≈ channel 2x,2y).

#### 2026-12-24 — 2027Q1 toolchain: register -> output setup miss, IO latency helper
- NRP `_final` (`fd4399fe`), no config change: **setup WS −130.6 ps**, hold WS +68.8 ps, period_min 9.13 ns (109.5 MHz, −0.4 % vs 9.09 ns), 148,220 logic cells (−1.1 % vs 149,845), 50.0 mW, 0 max-slew / 306 max-cap violations.
- Worst setup path: `core.score/fetch.instructionBuffer.circularBuffer/deqPtr[0]` -> output `io_debug_rb_inst_0_bits_pc[26]`. The register is clocked 0.71 ns down the tree; the output port is timed against an ideal clock, so it loses the full insertion delay. The 2026-11 reset-removal path is no longer the worst. period_min follows the same path.
- Fix: `pre_cts.tcl` with `io_latency_shift io_aclk [0.2 × period] {io_aresetn}`, the sky130hd fix. Rerun from CTS.
- **Rerun with the helper (`f5269518`)**: setup WS **+486.7 ps**, hold WS **+67.6 ps**, io_aclk period_min **8.51 ns** (117.5 MHz, +6.8 % vs 9.09 ns), 148,236 logic cells, 50.0 mW, 1 max-slew / 305 max-cap. Measured shifts (`IO_LATENCY_SHIFT`, base 1.8 ns): 497 inputs capture 0.768–0.888 ns, 1778 outputs launch 0.730–0.788 ns. Meets the target; the 9 ns clock is 1.06 × period_min, so no tightening needed.

### Known issues / open questions
- Setup WS −0.09 ns on an async reset-removal check (2026-11; accepted). On 2027Q1 the worst path is register -> output instead (see 2026-12-24).
- Logic cells +6.5 % since the 2026-11 upgrade (timing-repair buffering), flagged but accepted.

## sky130hd

**Status**: finishing — 2027Q1 toolchain (2026-12-24, `63c32642`): setup WS +633.1 ps, hold WS +343.4 ps on the 31.5 ns clock (period_min 30.87 ns, 32.4 MHz); meets the −100 ps target
**Last updated**: 2026-12-24

### Configuration
- `CORE_UTILIZATION = 25` — much lower than asap7/nangate45; sky130hd's coarse pitches plus this design's macro count create heavy local-density hot spots
- `PLACE_DENSITY = 0.15` — explicit (not addon)
- `GLOBAL_PLACEMENT_ARGS = "-routability_max_inflation_ratio 4 -routability_inflation_ratio_coef 5 -routability_max_density 0.6"` — spreads the macro-pinched logic band (GRT-0116 ladder, 2026-11)
- `CELL_PAD_IN_SITES_GLOBAL_PLACEMENT = 3`, `CELL_PAD_IN_SITES_DETAIL_PLACEMENT = 1` — relieve met1/met2 pin-access crowding
- `ROUTING_LAYER_ADJUSTMENT = 0.4` — pushes routing demand up off met1/met2
- No macro halo / channel knob (RTLMP defaults)
- `PRE_CTS_TCL = pre_cts.tcl` — sources `io_latency_shift.tcl` (base 0.2 × period, `io_aresetn` excluded)
- Clock: `31.5 ns`

### Decisions
- **2026-04-26 `6d6f2dc2`**: util dropped to 20%, density set explicitly to 0.15 to relieve sky130hd routing congestion on this macro-heavy NPU.
- **2026-06-04 toolchain upgrade (bazel-orfs 553c1c3 / OpenROAD 299f3015 / yosys 0.64)**: reaches `_final`; 148 566 logic cells (−1.2 % vs baseline 150 363), util 23.1 %. Reported WNS +507 → −269 ps on the 30 ns clock — that is −0.9 % of the clock period (achievable Fmax change ~2.3 %, within tolerance) and the worst path is a **reset-removal check** (`csr/resetReg → mcycle[59]`), not a functional setup path. Accepted as-is; no SDC/RTL change (recovering it would require a reset-removal false-path = constraint change).

- **2026-11-15 `4b60cf51`**: clock relaxed 30 → 31.5 ns (5 %) as a first single-variable GRT-0116 attempt — less timing pressure, less repair buffering, less wire demand.
- **2026-11-15 `1de163e5`**: dropped `RTLMP_MIN_CHANNEL_SIZE "60 60"` (the 2026-11-06 migration of `MACRO_PLACE_HALO "30 30"`), believed a no-op on that ORFS pin; no halo/channel knob since.
- **2026-11 toolchain upgrade (bazel-orfs 805ffd68 / OpenROAD 687848dd / yosys 0.68): does NOT
  validate — deferred.** The new GRT reports GRT-0116 congestion on ~28.7k scattered
  capacity:0/usage:1 gcells (IO/macro-pin nets crossing fully-blocked met1/met2 gcells) that
  the old GRT did not count as overflow; overall usage is only ~21 % at util 20.
  Tried and failed: (a) `ROUTING_LAYER_ADJUSTMENT` 0.25 vs 0.15 — byte-identical congestion
  table, so it is not adjustment rounding; (b) `-allow_congestion` hand-off to detail route —
  DRT went 334 763 → ~2 300 violations but plateaued from ~iteration 35 of 64 (run stopped at
  54; partial log in session scratch). The old pin's detail route closed this same structure
  at 0 DRC, so this is a new-GRT/DRT behavior change, not a design change. Knobs reverted to
  the 2026-07 configuration. Candidate next steps (not yet tried): lower util 20→15 (more
  die), macro channel/halo rework, raising GRT min routing layer off met1/met2, or an
  upstream issue with the reduced congestion report.
- **2026-11-16 `688b4347`: CLOSED on the 2026-11 pin** via a 4-round GRT-0116 ladder (full
  record in BUILD.bazel comments). What worked, in order of leverage:
  (2) GPL routability inflation (`-routability_max_inflation_ratio 4 -routability_inflation_ratio_coef 5
  -routability_max_density 0.6`) — spread the macro-pinched logic band but left 25k overflow
  on met1/met2 (pin-access density, not capacity);
  (3) cell padding `CELL_PAD_IN_SITES_GLOBAL_PLACEMENT 2` / `DETAIL 1` — overflow 25k → 4.7k (−81 %),
  residual met1-resident;
  (4) GP pad 2→3 + `ROUTING_LAYER_ADJUSTMENT` 0.25→**0.4** — the design had been overriding
  *below* the ORFS default 0.5, concentrating demand on met1/met2 while met3/met4 sat at
  4.6 %/12.4 % usage; raising it pushed demand up the stack. Clean `_final` + gallery on NRP
  (~10.3 h), published at `688b434`. Lesson: scattered capacity:0/usage:1 GRT-0116 at low
  overall usage = **pin-access crowding**; padding + layer-adjustment are the levers, not
  utilization or inflation alone.

- **2026-12-09 — sky130hd: IO ports timed against the measured clock latency.** The
  2026-12-08 rebuild (NRP, `688b4347`) reached `_final` with setup WS **−2.53 ns** / TNS
  −683 ns at 31.5 ns; every violator is register → output (worst `io_debug_rb_inst_*`), and
  `period_min` (34.03 ns) is that IO path. The 26.9 mm² die's tree delivers the clock
  5–7 ns late (skew 1.72 ns); the 2026-11 14.0 mm² die closed at +114.6 ps. New
  `pre_cts.tcl` opts into `designs/src/common/io_latency_shift.tcl` (base delay 0.2 ×
  period; `io_aresetn` excluded, it is false-pathed). Reruns from CTS.
  **Result (NRP, `9e714af`, 2026-12-09): closes.** Setup WS **+0.06 ns**, TNS 0; hold WS
  +0.29 ns, 0 violations; `period_min` 31.44 ns (31.8 MHz) at the 31.5 ns clock, so
  set/period_min ≈ 1.002 (no guardband); skew 1.69 ns; power 80.9 mW. Worst path is now
  reg2reg (`fetch/instructionBuffer` deqPtr → `csr/minstret`). Measured shift:
  `IO_LATENCY_SHIFT clock io_aclk base 6.3: input capture 497 ports, 6.213..7.387; output
  launch 1781 ports, 6.077..6.527` (ns; per-port values in `4_cts.sdc`).
- **2026-12-24 — 2027Q1 toolchain (`63c32642`).** NRP `_final` on bazel-orfs e6f9b6c6 / OpenROAD 19d21ae0 / yosys 0.72, no config change: setup WS **+633.1 ps**, hold WS **+343.4 ps**, io_aclk period_min **30.87 ns** (32.4 MHz, +1.8 % vs 31.44 ns) at the 31.5 ns clock, 163,835 logic cells, 80.2 mW, 665 max-slew / 80 max-cap violations. Meets the −100 ps target; clock is 1.02 × period_min, no tightening.

#### 2027-01-01 — coralnpu: die shrink, CORE_UTILIZATION 20 -> 25
- The 2027Q1 run reached 22.5 % instance utilization on a 27.108 mm² die with positive setup slack, so the core is oversized. Raised `CORE_UTILIZATION` 20 -> 25 (~20 % smaller core); placement density settings unchanged. Reruns from floorplan; back off if global route congests or setup falls below −100 ps.

### Known issues / open questions
- Little guardband at 31.5 ns (set/period_min ≈ 1.02 on 2027Q1; 1.002 on the 2026-11 pin).
