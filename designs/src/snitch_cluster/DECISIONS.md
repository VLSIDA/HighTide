# snitch_cluster Design Decisions

Per-platform notes for `snitch_cluster` (PULP Snitch multi-core cluster, top
`snitch_cluster_wrapper`). See `CLAUDE.md` (root) for the canonical upstream-bug index.

Very large logic design (~1.5M std cells), no hard macros on asap7 beyond the 38 the
wrapper instantiates. Carries `SKIP_CTS_REPAIR_TIMING` + `SKIP_INCREMENTAL_REPAIR`
(repair non-convergence on the RTL-bounded endpoints) and, on asap7, a DPL-0036
`PRE_CTS_TCL`. asap7 / nangate45 / gt2n are in scope (no sky130hd port). gt2n does
**not** carry the incremental-repair workaround -- see its `## gt2n` section.

## Hermetic RTL sourcing (2026-07)

The cluster is assembled hermetically by Bazel — no `dev/repo` submodule, no bender, no `dev/setup.sh` venv:

- **Bender is bypassed** (the bazel-orfs/gallery cva6 idiom): `@snitch_cluster_src` (the cluster `hw/`) + **fourteen** PULP dependency `http_archive`s at their `Bender.lock` revisions — five reused from FlooNoC (apb/axi_stream/obi/tech_cells_generic/register_interface), the **`colluca/axi` fork** + a snitch-specific `common_cells` SHA (distinct `@snitch_*` names), and the six deps FlooNoC excludes but snitch uses (fpnew/idma/cluster_icache/axi_riscv_atomics/scm/fpu_div_sqrt_mvp). The exact source subset (377 files) is curated in **`srcs.bzl`** (the retired `bender script` flist). All PULP deps share `//designs/src/floonoc:pulp_dep.BUILD.bazel`.
- **clustergen runs under Bazel**: `:snitch_cluster_gen` (py_binary, clustergen bundled in `@snitch_cluster_src`) renders `snitch_cluster_wrapper.sv` + `_pkg.sv` from `dev/cluster_cfg.json` (two passes, one per template); its PyPI deps (json5/jsonref/jsonschema/mako) come from the **`pip_clustergen`** hub.
- **peakrdl is deliberately dropped**: the `snitch_cluster_peripheral_reg[_pkg].sv` files ship **pre-generated** in the upstream archive (setup.sh's peakrdl branch is `if [ ! -f ... ]`-guarded and never runs), so they are referenced from `@snitch_cluster_src` — avoiding peakrdl's systemrdl version fragility.
- `snitch_bootrom.sv` (combinational bootrom) and `tc_sram.sv` (fakeram-backed SRAM override) are committed HighTide files. The `*.svh` include trees (incl. iDMA's nested `src/include` + `target/rtl/include`) are staged via `:rtl_data` + the platform BUILDs' `stage_data`; `VERILOG_INCLUDE_DIRS` points at the `@*_src` include dirs.

**Verification**: clustergen output is **byte-identical** to the previously-committed wrapper/pkg (deterministic); the full hermetic 377-file RTL elaborates + synthesizes clean through yosys-slang (all 4 fakeram macros resolved); and the **asap7 `_final` netlist matches the `results.html` baseline exactly on logic** — seq **147658** and comb **1121472** identical, die/core/util/macros/ios identical — with P&R metrics within tool noise (bufinv −1.6%, WNS +174 ps *better*, Fmax +5%). Removed the submodule, `setup.sh`, `patches/`, and the `dev/generated/deps/` flattened snapshot; kept `dev/cluster_cfg.json` (clustergen input), `dev/generate_sram_mapping.py`, and the `dev/generated/sram/` fakeram macros + cfgs.

## SRAM macro rename to platform-neutral `fakeram_*` (2026-10)

The macro names in the shared `tc_sram.sv` mapping were `fakeram7_*` (asap7
naming) on every platform. Renamed to the platform-neutral `fakeram_*` prefix
suite-wide (tc_sram.sv + both cfgs + regenerated LEF/LIB), prompted by the gt2n
port (PR #240) inheriting the misleading `7`. In the same pass:

- **asap7 moved to the standard macro layout**: cfg now at
  `dev/generated/fakeram_asap7.cfg`, committed LEF/LIB at
  `designs/asap7/snitch_cluster/sram/{lef,lib}/` (was a hand-run
  `dev/generated/sram/fakeram.cfg` + tracked LEF/LIB under `dev/generated/sram/`,
  served via `//designs/src/snitch_cluster:sram_lefs`). `tools/regenerate_sram.sh
  snitch_cluster <platform>` now works for both platforms.
- **asap7 snap-grid key fix**: the old cfg used the buggy snake_case
  `snap_width_nm`/`snap_height_nm` keys (silently ignored → 1 nm grid; see the
  CLAUDE.md bug table). Now camelCase; macros land exactly on the 0.190/1.400 µm
  site grid. Size deltas are negligible (+0.06–0.5 % per side, e.g. 64x512
  138.240×43.200 → 138.320×43.400).
- **nangate45 LEF/LIB are byte-identical** apart from the names (cfg already had
  the correct camelCase keys).

The rename changes bazel inputs on both platforms, so cached `_final` results
invalidate and both rebuild (nangate45 ~14 h). gt2n (PR #240) must regenerate
its macros with the new names after this lands.

## asap7

**Status**: finishing, within the −100 ps target on the 2027Q1 toolchain (2026-12-31, `06126e0e`): setup WS −70.4 ps, hold WS −86.0 ps at 6860 ps, period_min 6930.4 ps (144.3 MHz). Earlier: setup −189 ps on the 1100 um die (2026-12-19).
**Last updated**: 2026-12-31 (`06126e0e`)

### Configuration
- `DIE_AREA = 0 0 1100 1100`, `CORE_AREA = 5 5 1095 1095`, `PLACE_DENSITY = 0.35`, `RTLMP_MIN_CHANNEL_SIZE = 4 4`
- `SKIP_CTS_REPAIR_TIMING = 1`, `SKIP_INCREMENTAL_REPAIR = 1`
- `SYNTH_HIERARCHICAL = 1`, `SYNTH_ARGS = -noshare`, `SYNTH_MEMORY_MAX_BITS = 8193`
- `PRE_CTS_TCL` (`io_latency_shift`), `io.tcl`
- Clock: `6860 ps`, `clk_io_pct 0.2`

### Decisions

**Status then**: finishing on bazel-orfs 553c1c3.

- **2026-06 toolchain upgrade (bazel-orfs 553c1c3 / OpenROAD 299f3015 / yosys 0.64)**:
  closes clean — WNS +407 → **+387 ps** (−5 %, within tolerance), util 16.0 %, 1 537 838
  logic cells (≈ baseline 1 530 612, +0.5 %), Fmax 0.18 GHz unchanged. The 1.5M-cell global
  placement is very slow (several hours under shared-machine contention) but converges
  (overflow 0.63 → <0.10). Workarounds kept. No SDC/RTL/flow change.

- **2026-07 re-validation (bazel-orfs 6c1bbca / OpenROAD b65c274c)**: **PASS** — 1 538 886
  logic cells (+0.1 %), WNS **+253 ps** (met; base +387), Fmax 0.174 GHz (−3.3 %, within
  tolerance), power 1033 mW. Very slow on the new resizer: detail route needed 5 ripup-reroute
  optimization passes (337 k → 53 k → 30 k → 973 → 41 → 0 violations) and the report/STA
  stage took ~3 h; the whole flow ~16 h and briefly overran a 16 h wall-clock cap mid-report
  (re-run from the cached route to finish). Workarounds kept, no SDC/RTL/flow change.
- **2026-12-05 — measured IO latency replaces the hand-picked -min input delay.** The 1500 ps `-min` input delay stood in for the capture-side clock-tree latency. `constraint.sdc` now uses the plain `clk_io_pct` budget on both sides (0.2) and `pre_cts.tcl` calls `designs/src/common/io_latency_shift.tcl`, which measures the latency after CTS. Reruns from synthesis.
- **2026-12-07 — result on the clk_io_pct + io_latency_shift constraint (NRP, b68522e): finishes, setup regressed.** 6000 ps: setup WS −234.7 ps / TNS −860.7 ns, hold WS −16.1 ps, period_min 6235 ps (160 MHz; was +253 ps in 2026-07). Worst path is reg-to-reg (core 0 FPU multi-format lane → FP regfile), not IO; hold is a DMA-xbar spill register. With `SKIP_CTS_REPAIR_TIMING` and `SKIP_INCREMENTAL_REPAIR` both set, the result is whatever synthesis gives, and the SDC change re-ran synthesis. Next: clock to ~6.9 ns (period_min × 1.10), or retry timing repair on this pin. Pod sizing: the final stage needs >96 Gi (killed at 96, finished at 128).
- **2026-12-16 — 6860 ps clock (period_min × 1.10): meets the −100 ps target.** NRP, a9a1802: setup WS **−52.0 ps** / TNS −2.67 ns, hold WS **+25.2 ps** / TNS 0, period_min 6912 ps (144.7 MHz). The final stage was OOM-killed at 96 Gi twice with route cached and finished at 160 Gi / 4 CPU (`k8s/design_resources.conf`; restore 16 CPU if route reruns). Open: 15 850 max-slew and 12 max-cap violations are reported; both repair passes are skipped, so nothing fixes them after CTS.

- **2026-12-18 — die 1500 -> 1100 um.** The 26Q4 result (setup -52 ps, hold +25 ps) used 16.3 % of a 2.22 mm2 core: 0.215 mm2 of std cells and 0.146 mm2 of macros. 1100 um gives ~30 % utilization, std-cell density ~18 %; RTLMP re-places the macros. Reruns from floorplan.

#### 2026-12-31 — 2027Q1 toolchain: passes
- NRP `_final` (`06126e0e`, no config change; full run in 4 CPU / 160Gi, ~23 h): setup WS **−70.4 ps** (was −189 on the 2026-11 pin), hold WS **−86.0 ps**, period_min 6930.4 ps (144.3 MHz), 1,527,845 logic cells, 113.7 mW. Within the −100 ps target on both checks, with 14–30 ps to spare.
- 26,320 max-slew / 54 max-cap violations (advisory, outside the slack target); the slew count is large and worth a look in the next PPA pass.

- **2026-12-31 — 2027Q1 toolchain: passes, Fmax +8.4 %.** NRP full run (`3b80df9e`, no config change; route + report in 16 CPU / 192Gi, ~3 h, used ~2–12 CPU and ≤29 GB; kept at that size by decision despite the NRP usage floor, given the >200 GB local DRT history). `snitch_cluster_grt_report.json`: setup WS **+902.5 ps** (was +473.9), hold WS **+48.6 ps** (was +18.5), period_min 5097.5 ps (196.2 MHz vs 181.0), 2,015,054 logic cells, 130.1 mW (GRT parasitics), 0 max-slew / 0 max-cap. Hold is GRT-parasitics only; it joins the fresh-CUGR check.
- The ≤29 GB DRT peak at 16 threads suggests 64Gi would be enough next time; the >200 GB figure was a local run at many more threads.

### Known issues / open questions
- **2026-12-19 — 1100 um misses the target (NRP, `43a89dd2`).** Die 1.21 mm², utilization 29.9 % (std cells 20.1 %). Setup WS **−189.4 ps** (26Q4 at 1500 um: −52 ps), hold WS +9.0 ps, Fmax 141.9 MHz. The smaller die cost ~137 ps of setup. Parked until the next release (user, 2026-12-23); options then: an intermediate die (~1300 um) or back to 1500.

## nangate45

**Status**: finishing within the −100 ps target on the 2027Q1 toolchain (2026-12-30, `75a1fd61`, NRP): setup WS +6103.9 ps, hold WS +41.9 ps at 18 ns, period_min 11.90 ns.
**Last updated**: 2026-12-30 (`75a1fd61`)

### Configuration
- `CORE_UTILIZATION = 36`, `PLACE_DENSITY_LB_ADDON = 0.15`, `RTLMP_MIN_CHANNEL_SIZE = 80 80`, `TNS_END_PERCENT = 100`
- `SKIP_CTS_REPAIR_TIMING = 1`, `SKIP_INCREMENTAL_REPAIR = 1`
- `SYNTH_HIERARCHICAL = 1`, `SYNTH_ARGS = -noshare`, `SYNTH_MEMORY_MAX_BITS = 8193`
- `PRE_CTS_TCL` (`io_latency_shift`), `io.tcl`
- Clock: `18.0 ns`, `clk_io_pct 0.2`

### Decisions

- **2026-06 toolchain upgrade (bazel-orfs 553c1c3)**: synth + floorplan complete, but the
  OpenROAD global placer **hung** on the 1.5M-cell nangate45 design — ran ~8 h, dropped to
  0 % CPU at ~iter 472 / overflow 0.63 (deadlocked), killed. Stopped at `2_floorplan`.
- **2026-07 re-validation (bazel-orfs 6c1bbca / OpenROAD b65c274c)**: **PASS** — the newer
  OpenROAD no longer hangs; global placement converges (overflow → <0.10) though it is slow:
  the new timing-driven `place_gp` runs **two** timing-driven iterations, each a full
  `repair_design` over ~1.3M nets (~295 k nets/hr), so placement alone took ~8 h and the whole
  flow ~14 h. Detail route converged cleanly (0 violations in 4 passes). Result: 1 333 473
  logic cells (+2.1 %), WNS **+5801 ps** (met; base +6035), Fmax 0.082 GHz (+2.5 %),
  power 368 mW. No SDC/RTL/flow change.
- **2026-12-05 — measured IO latency replaces the hand-picked -min input delay.** The 4.0 ns `-min` input delay stood in for the capture-side clock-tree latency. `constraint.sdc` now uses the plain `clk_io_pct` budget on both sides (0.2) and `pre_cts.tcl` calls `designs/src/common/io_latency_shift.tcl`, which measures the latency after CTS. Reruns from synthesis.
- **2026-12-06 — closes on io_latency_shift (NRP, 9c35ce0):** the hand-picked `-min 4.0` input delay is gone; the per-port helper times the IO against the measured clock latency. Finishes at 18 ns: setup WS +5.97 ns, hold WS +0.06 ns, TNS 0/0, period_min 12.03 ns (83 MHz). Synth on a 2-CPU/16Gi pod (~11 h), place..GRT 4/32Gi, DRT 16/48Gi. Fmax headroom: ~13.2 ns (period_min × 1.10) is the next PPA step.
- **2026-12-30 — 2027Q1 toolchain (`75a1fd61`, NRP)**: bazel-orfs e6f9b6c6 / OpenROAD 19d21ae0 / yosys 0.72, no config change. Setup WS **+6103.9 ps**, hold WS **+41.9 ps**, TNS 0/0, period_min **11.90 ns** (84.1 MHz, +1.1 % vs 12.03 ns), 1,274,788 logic cells, 227.5 mW. 4 max-slew / 2,339 max-cap violations (advisory). The run was deleted at the 2026-12-24 utilization pause after 8 h and resumed from cache on a 4 CPU / 48Gi pod. The 18 ns clock is 1.51 × period_min: PPA candidate ~13.1 ns.

#### 2027-01-01 — snitch_cluster: die shrink, CORE_UTILIZATION 30 -> 36
- The 2027Q1 run reached 30.5 % instance utilization on a 10.542 mm² die with positive setup slack, so the core is oversized. Raised `CORE_UTILIZATION` 30 -> 36 (~17 % smaller core); placement density settings unchanged. Reruns from floorplan; back off if global route congests or setup falls below −100 ps.

### Known issues / open questions
- None.

## gt2n

**Status**: finishing, within the −100 ps target on the 2027Q1 toolchain (2026-12-31, GRT-parasitics report): setup WS +902.5 ps, hold WS +48.6 ps at 6000 ps, period_min 5097.5 ps (196.2 MHz)
**Last updated**: 2026-12-31 (`3b80df9e`)

### Configuration
- `CORE_UTILIZATION = 55`, `PLACE_DENSITY = 0.67`, `RTLMP_MIN_CHANNEL_SIZE = 16 16`, `TNS_END_PERCENT = 100`
- `HOLD_SLACK_MARGIN = 50`
- `MIN_CLK_ROUTING_LAYER = M4`, `MAX_ROUTING_LAYER = M11`
- `SYNTH_HIERARCHICAL = 1`, `SYNTH_ARGS = -noshare`, `SYNTH_MEMORY_MAX_BITS = 8193`
- `PRE_CTS_TCL` (`io_latency_shift`), `io.tcl`
- Clock: `6000 ps`, `clk_io_pct 0.2`

### Decisions

- **2026-09-07**: initial gt2n port. `CORE_UTILIZATION = 55` (`PLACE_DENSITY = 0.67`,
  `MACRO_PLACE_HALO = 8 8`) is the practical ceiling on this platform for this design —
  57-65% failed in three different ways depending on the exact density/halo combo tried:
  a `DPL-0033` detailed-placement legalization failure, a one-time OpenROAD `SIGSEGV`
  crash inside timing-driven global placement (util=57/density=0.64/halo=6 -- not clearly
  tied to that specific value, cause unknown, may or may not recur), and multi-day
  (20-36 h) non-convergence in placement/GRT with zero progress and no useful QoR.
  `MACRO_PLACE_HALO` matters independently of utilization: `4` and `6` both failed at the
  same ~57% utilization that `8` later succeeded at.
- Clock period `6000 ps` (period_min 5990.98 ps, ratio 0.998). Input delay split
  `-max 10 / -min 1500`, same values as asap7's SDC, modeling external launch-side
  clock-tree latency.
- **Unlike asap7/nangate45, gt2n does not need `SKIP_INCREMENTAL_REPAIR`.** Leaving
  incremental repair enabled was the key to closing this design here: the post-GRT
  `repair_timing` pass ran to completion in ~3.2 h, inserted 1481 hold buffers, and took
  hold from an estimated -136 ps / 1301 violations down to +0.02 ps / 0 violations
  pre-route. Do not copy the asap7/nangate45 `SKIP_CTS_REPAIR_TIMING` /
  `SKIP_INCREMENTAL_REPAIR` pair onto gt2n by default -- it isn't needed and defeats the
  repair pass that actually closes this design.
- Setup closes fully clean: WNS +9.02 ps, 0 violations. Hold has 9 residual violations
  (worst -8.56 ps, TNS -25.89) that appear post-route -- real detail-route parasitics
  shifted a handful of paths slightly negative after the pre-route repair pass had
  already gotten them to ~0. A `HOLD_SLACK_MARGIN` retry to chase full closure was
  considered and not attempted: the residual is already smaller than what other
  "finishing" gt2n designs in this repo carry (e.g. gemmini's 15 violations / -9.83 ps),
  and each build attempt on this design costs 20+ hours with a real chance of the same
  non-monotonic side effects `HOLD_SLACK_MARGIN` produced on gemmini's tuning.
- **2026-12-05 — measured IO latency replaces the hand-picked -min input delay.** The 1500 ps `-min` input delay stood in for the capture-side clock-tree latency. `constraint.sdc` now uses the plain `clk_io_pct` budget on both sides (0.2) and `pre_cts.tcl` calls `designs/src/common/io_latency_shift.tcl`, which measures the latency after CTS. Reruns from synthesis.
- **2026-12-08 — reaches `_final` on the io_latency_shift constraint (NRP, `fac038b`).** From `snitch_cluster_grt_report.json` (GRT parasitics; no RCX on gt2n): 6000 ps clock, setup WS **+540.7 ps**, TNS 0, Fmax 183.2 MHz (`period_min` ≈ 5459 ps, set/period_min 1.10, already at the guardband); hold WS **−130.9 ps**, TNS −647 ps, 17 endpoints; skew 511 ps; power 133 mW. Die 0.309 mm², utilization 94.5 %. Logic cells 1,779,796 (147,251 sequential, 1,383,645 combinational, 248,900 buf/inv); 38 macros, 8,577 IOs. Detailed routing needed a 16-CPU / 192Gi pod (~94 GB resident at the start of DRT; a 96Gi pod thrashed). Setup closes, so per the move-on rule: note and move on. The 17 hold endpoints are a later cleanup.

#### 2026-12-15 — hold margin 150 -> 50 ps

- The `HOLD_SLACK_MARGIN 150` added for the −100 ps target (`5b232d78`) aborted CTS twice on NRP and once locally with `[ERROR RSZ-0060] Max buffer count reached`. CTS repair found 147 241 hold endpoints inside the 150 ps margin (WNS −419 ps incl. margin, TNS −30.7 ns) and inserted 424 240 buffers (+4.4 % area) in 4 h before hitting the cap, with TNS still −10.1 ns.
- The worst endpoint, an icache data SRAM `rw0_wd_in[102]` pin, stalled at −351 ps including margin (−201 ps true). The fakeram hold requirement is 7 ps, so the violation is clock skew, and the repair couldn't add delay on that path.
- Margin lowered to 50 ps. The run before the margin was added ended at −131 ps reg2reg hold with the default margin.
- **2026-12-17 — 50 ps hold margin passes the −100 ps target.** NRP full run (`d2489a7`, GRT 4 CPU, full 16 CPU / 192 Gi). From `snitch_cluster_grt_report.json` (gt2n has no RCX rules, so GRT parasitics): setup WS **+473.9 ps** / TNS 0, hold WS **+18.5 ps** / TNS 0, Fmax 181.0 MHz; 1 max-slew and 0 max-cap violations. The SRAM `wd_in` hold that stalled at −201 ps in CTS repair closed in the post-GRT repair, so no CTS-level clock fix is needed.

### Known issues / open questions
- None.
