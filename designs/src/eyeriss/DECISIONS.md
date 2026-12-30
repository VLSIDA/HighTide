# eyeriss Design Decisions

Per-platform notes for the `eyeriss` design (Eyeriss-v2 CNN accelerator, top `TOP`).
See `CLAUDE.md` (root) for the canonical upstream-bug index.

Macro-heavy (GLB iact/Psum SRAM spads). Uses RTLMP for macro placement.

## Active workarounds (all platforms)

- **`SKIP_INCREMENTAL_REPAIR` + `SKIP_LAST_GASP`** — post-GRT `repair_timing` makes only
  ~5 ps/iteration progress on the Psum spad/SRAM write paths and never converges in
  reasonable time. These are **convergence pragmatics, not a fixed-bug workaround**, so they
  are kept after the 2026-06 upgrade.
- ~~`SETUP_MOVE_SEQUENCE` (split_load-drop, ODB-1200)~~ **removed 2026-06-04** — ODB-1200 is
  fixed in OpenROAD 299f3015; the default move sequence is restored and CTS repair runs clean.

## 2026-08 FakeRAM regeneration (HighTide#234)

eyeriss was the **only** design whose FakeRAM cfgs lived at
`designs/<platform>/eyeriss/sram/fakeram_<platform>.cfg` instead of the standard
`designs/src/<design>/dev/generated/` path that `tools/regenerate_sram.sh` reads. The mass
regeneration in `94296798` — the bump to bsg_fakeram `c83ecb4` that fixed the **`wd_in` LEF
pin-direction bug** — therefore skipped eyeriss silently, and its committed LEFs kept
declaring the upper half of every `rw*/w*_wd_in` bus as `DIRECTION OUTPUT` while Liberty said
`input`. Reported from a downstream gate-level sim where those bits read as floating.

Cfgs moved to the standard path and LEF/LIB regenerated on all three platforms. Beyond the
direction fix the macros were stale on a second axis — they predate the asap7 area calibration
and the sky130hd analytical path:

| platform | Δ macro area | cause |
|---|---|---|
| nangate45 | **0.0 %, byte-identical** | CACTI path unchanged; direction fix only |
| asap7 | **+80 % … +389 %** | 2.5× periphery overhead + dynamic column mux calibration |
| sky130hd | **−16 % … −55 %** | analytical bitcell (1.07×1.74 µm, OpenRAM) replaces scaled CACTI |

Re-validated on bazel-orfs `6c1bbca` / OpenROAD `b65c274c`. **All three still reach `6_final`
with 0 DRC and 0 setup violations.** Baseline column is `fde02b5d` (results.html, toolchain
`553c1c3`), so it carries toolchain drift as well as the macro change — nangate45 is the clean
control for separating the two, since its geometry did not move.

| | asap7 base → new | nangate45 base → new | sky130hd base → new |
|---|---|---|---|
| die area µm² | 226 900 → **421 713** (+86 %) | 8 406 380 → 8 407 450 (+0.0 %) | 53 040 900 → **37 526 200** (−29 %) |
| util % | 30.8 → 30.7 | 38.5 → 38.5 | 31.9 → 32.3 |
| logic cells | 301 728 → 307 541 (+1.9 %) | 307 758 → 307 635 (−0.0 %) | 222 577 → 224 313 (+0.8 %) |
| setup WNS | +138.4 → **+141.3 ps** | +102.8 → **+247.5 ps** | +1348.4 → **+147.2 ps** |
| Fmax GHz | 0.42 → 0.42 | 0.23 → 0.24 | 0.04 → 0.04 |

- **Hold**: asap7 clean (+23.1 ps). nangate45 −16.3 ps / 3 violations and sky130hd −374.2 ps /
  52 violations. These run with `SKIP_INCREMENTAL_REPAIR` + `SKIP_LAST_GASP`, which suppress the
  post-GRT repair passes, and the `fde02b5d` baseline did not record hold, so they are **not
  attributed** — an A/B against a pre-change build on this same toolchain pin would be needed
  to say whether the macro change caused them.

A grep-only guard (`tools/check_sram_lef.sh`, wired to a PR workflow) now fails any commit that
reintroduces a `wd_in` pin declared `DIRECTION OUTPUT`.

## 2026-11 toolchain upgrade (bazel-orfs 805ffd68 / OpenROAD 687848dd / yosys 0.68)

- **Slang elaboration fixups in the RTL generator (all 3 platforms)**: the new bazel-orfs
  defaults `SYNTH_HDL_FRONTEND` to slang, which rejects two legacy (pre-2001-style)
  constructs in `SCNN_shape_info_compiler`: a trailing comma after the last port, and
  uses of undeclared identifiers (`layer0..4_flag`, `psum_acc_times`) that older
  standards/tools treat as implicit 1-bit nets. These are legal-under-older-practice
  Verilog, not RTL defects — slang has no flag to allow the undeclared-identifier form
  (even with `--compat=vcs`), so the `gen_eyeriss` genrule seds the assembled
  `eyeriss.v`: drops the trailing comma and declares the six nets as plain wires, scoped
  to that one file section. The nets feed only the unused `psum_acc_done` wire there
  (implicit 1-bit and undriven under old yosys too), so the optimized netlist is
  identical to the baseline semantics; eyeriss stays on the default slang frontend.
  (An earlier interim fix had kept the yosys frontend via `yosys_frontend_reason` —
  reverted in favor of this generator-level fix.)
- QoR below is the final slang-frontend validation (the interim yosys-frontend build
  closed slightly worse on every platform — asap7 WS −246 ps / pm 2746, nangate45
  WS +0.32 ns / pm 4.18, sky130hd WS −1.68 ns / pm 26.68 flagged marginal — all
  superseded by the generator-level slang fix).

## asap7

**Status**: finishing — 2027Q1 toolchain (2026-12-24, `13d595d8`): setup WS +15.8 ps, hold WS +27.8 ps on the 2890 ps clock (period_min 2874.2 ps, 347.9 MHz); meets the −100 ps target.

### Configuration
- `CORE_UTILIZATION = 30` (MPL-0040), `PLACE_DENSITY_LB_ADDON = 0.20`, `RTLMP_MIN_CHANNEL_SIZE = 10 10`, `TNS_END_PERCENT = 100`
- `SKIP_INCREMENTAL_REPAIR = 1`, `SKIP_LAST_GASP = 1`, `SYNTH_HIERARCHICAL = 1`
- Clock: `2890 ps`, `clk_io_pct 0.2`

### Decisions

#### 2026-06 toolchain upgrade (bazel-orfs 553c1c3 / OpenROAD 299f3015 / yosys 0.64)

- **asap7**: the new RTLMP fails **MPL-0040** annealing on `ClusterGroup_array.ClusterGroup_0_1`
  at util 40 (where the old RTLMP succeeded). Lowered `CORE_UTILIZATION` 40 → 30 to enlarge
  each cluster's macro sub-region so annealing converges (flow knob; costs die area). See the
  asap7 section for the result.

#### 2026-08 FakeRAM regeneration (HighTide#234)

- **asap7** trades die area for correctness exactly as expected: the calibrated macros are
  ~2–4× larger, so at an unchanged util target the die nearly doubles. Timing, util and cell
  count are all flat. The `CORE_UTILIZATION` 40→30 MPL-0040 workaround is still in place and
  still needed.

**Status then**: finishing — util 40→30 clears the new-RTLMP MPL-0040. On regenerated FakeRAMs
(`6c1bbca`): WNS +141.3 ps, hold +23.1 ps, util 30.7 %, 307 541 logic cells, Fmax 0.42 GHz,
die 421 713 µm², 0 DRC. Die area is ~1.9× the pre-regeneration figure because the calibrated
asap7 macros are 2–4× larger.

#### 2026-11 toolchain upgrade (bazel-orfs 805ffd68 / OpenROAD 687848dd / yosys 0.68)

- **asap7**: finishes clean on the new TC corner (BC→TC policy). WS −127 ps @ 2500 ps
  (advisory per corner policy), TNS −3.5 ns, period_min 2627 ps → re-derive clock
  ≈ 2.9 ns in the later asap7 constraints pass. 308 897 logic cells (+1.1 % vs
  305 514), 193 macros. Pass (timing advisory).

#### 2026-12-24 — 2027Q1 toolchain (bazel-orfs e6f9b6c6 / OpenROAD 19d21ae0 / yosys 0.72)

- **asap7** (`13d595d8`, NRP 8 CPU / 96 Gi, no config change): setup WS **+15.8 ps**, hold WS
  **+27.8 ps**, period_min **2874.2 ps** (347.9 MHz) at the 2890 ps clock (set/period_min
  1.005), 307,385 logic cells (−0.5 % vs 308,897), 365.6 mW, 5152 max-slew / 0 max-cap.
  Meets the −100 ps target. period_min is 9.4 % above the 2026-11 run's 2627 ps, which
  synthesized against a 2500 ps target; synthesis optimizes to the clock, so the two are
  not directly comparable.

### Known issues / open questions
- None.

## nangate45

**Status**: finishing within the −100 ps target on the 2027Q1 toolchain (2026-12-30): setup WS +293.6 ps, hold WS +40.5 ps at 4.5 ns, period_min 4.21 ns.

### Configuration
- `CORE_UTILIZATION = 38`, `PLACE_DENSITY_LB_ADDON = 0.15`, `RTLMP_MIN_CHANNEL_SIZE = 30 30`, `TNS_END_PERCENT = 100`
- `SKIP_INCREMENTAL_REPAIR = 1`, `SKIP_LAST_GASP = 1`, `SYNTH_HIERARCHICAL = 1`
- Clock: `4.5 ns`, `clk_io_pct 0.2`

### Decisions

#### 2026-06 toolchain upgrade (bazel-orfs 553c1c3 / OpenROAD 299f3015 / yosys 0.64)

- **nangate45**: builds unchanged (minus the removed SETUP_MOVE_SEQUENCE) — WNS +340.8 →
  +133.4 ps (still positive), util 38.5 %, 307 701 logic cells (≈ baseline 307 085), Fmax
  0.24 → 0.23 GHz. Pass.

#### 2026-08 FakeRAM regeneration (HighTide#234)

- **nangate45** reproduces the baseline to within 0.05 % on every area/cell figure, confirming
  the CACTI geometry is untouched. Its +145 ps setup gain is therefore **pure toolchain drift**
  (`553c1c3` → `6c1bbca`), not a consequence of this change — useful as the scale of drift to
  discount elsewhere.

**Status then**: finishing — WNS +247.5 ps, hold −16.3 ps (3 violations), util 38.5 %,
307 635 logic cells, Fmax 0.24 GHz, 0 DRC. Geometry byte-identical across the regeneration.

#### 2026-11 toolchain upgrade (bazel-orfs 805ffd68 / OpenROAD 687848dd / yosys 0.68)

- **nangate45**: WS +0.22 ns @ 4.5 ns, period_min 4.28 ns (baseline floor 4.18 ns,
  +2.4 %). 300 951 logic cells (−2.1 %). Pass.

#### 2026-12-30 — 2027Q1 toolchain (bazel-orfs e6f9b6c6 / OpenROAD 19d21ae0 / yosys 0.72)

- **nangate45**: NRP `_final` (`29d75e50` checkout), no config change: setup WS **+293.6 ps**, hold WS **+40.5 ps** at 4.5 ns, period_min 4.21 ns (237.7 MHz, +1.7 % vs 4.28 ns), 296,626 logic cells (−1.4 %), 630.1 mW. Within the −100 ps target. Pass.

### Known issues / open questions
- None.

## sky130hd

**Status**: passes on the 2027Q1 toolchain — 2026-12-30 (NRP, `29d75e5`): setup WS +2.34 ns, hold WS +208.6 ps at 25 ns (period_min 22.66 ns).
**Last updated**: 2026-12-30

### Configuration
- `CORE_UTILIZATION = 30`, `PLACE_DENSITY_LB_ADDON = 0.15`, `RTLMP_MIN_CHANNEL_SIZE = 60 60`, `TNS_END_PERCENT = 100`
- `SKIP_INCREMENTAL_REPAIR = 1`, `SKIP_LAST_GASP = 1`, `SYNTH_HIERARCHICAL = 1`
- Clock: `25 ns`, `clk_io_pct 0.2`

### Decisions

#### 2026-06 toolchain upgrade (bazel-orfs 553c1c3 / OpenROAD 299f3015 / yosys 0.64)

- **sky130hd**: WNS ≈ +1.9 ns (positive), 221 703 logic cells (≈ baseline 222 731). Pass.

#### 2026-08 FakeRAM regeneration (HighTide#234)

- **sky130hd** shrinks 29 % (smaller macros), but setup margin falls from +1348 ps to +147 ps
  against an unchanged 25 ns clock. `report_clock_min_period` now gives `period_min` 24.85 ns,
  i.e. **set/period_min ≈ 1.006** versus the 1.10 guardband the repo's freq-push method targets.
  The nangate45 control (+145 ps of *favourable* drift) does not explain a −1201 ps swing, so
  this is attributable to the new macro geometry — the aspect ratios moved enough (e.g.
  `fakeram_7x512_1r1w` 2.11 → 1.07) that RTLMP produces a materially different floorplan.
  It closes cleanly, but with almost no headroom: relaxing the sky130hd clock toward
  `period_min × 1.10` ≈ 27.5 ns would restore the guardband at the cost of reported Fmax.
  **Left at 25 ns for now** — that is a PPA call, not a correctness one.

**Status then**: finishing — WNS +147.2 ps, hold −374.2 ps (52 violations), util 32.3 %,
224 313 logic cells, Fmax 0.04 GHz, die 37 526 200 µm², 0 DRC. Setup headroom is now thin
(`period_min` 24.85 ns against a 25 ns clock); see the 2026-08 section above.

#### 2026-11 toolchain upgrade (bazel-orfs 805ffd68 / OpenROAD 687848dd / yosys 0.68)

- **sky130hd**: WS +1.13 ns @ 25 ns, TNS 0, period_min 23.87 ns — **better than the
  25.0 ns baseline floor** (Fmax +4.7 %). 219 481 logic cells (−2.0 %). Pass; the
  yosys-frontend marginal flag is gone.

#### 2026-12-08 — `CORE_UTILIZATION` 50 → 30

- **2026-12-08 — `CORE_UTILIZATION` 50 → 30.** The results-page rebuild (NRP, 2026-11 pin)
  failed `5_2_route` twice with GRT-0116 at util 50: 22.5 mm² die, GRT overflow 51 447
  (met1 8 145 / met2 39 181), routed wirelength 34.5M µm. The util-50 win in `4788abf4`
  (WL 22.7M → 19.2M µm) was measured on the pre-upgrade toolchain; with the new RTLMP and
  `RTLMP_MIN_CHANNEL_SIZE "60 60"` the denser die no longer routes. Util 30 reproduces the
  37.5 mm² die that reached `_final` in the 2026-11-08 validation (GRT overflow 0, met2
  usage 24.5 %). Re-trying a tighter die (util 40, ~28 mm²) is a later PPA step.
  **Result (NRP, `6e62e8b`, 2026-12-08):** reaches `_final` clean — setup WS +1.13 ns, TNS 0, hold WS +0.21 ns, 0 setup/hold violations, Fmax 41.9 MHz (`period_min` 23.87 ns at the 25 ns clock), skew 0.92 ns, power 601 mW; die 37.53 mm², util 32.1 %; 219,481 logic cells (48,036 sequential, 141,444 combinational, 30,001 buf/inv). Global route ~1 h 08 min (the util-50 try spent 5.2 h in GRT before failing).

#### 2026-12-30 — 2027Q1 toolchain (bazel-orfs e6f9b6c6 / OpenROAD 19d21ae0 / yosys 0.72)

- **sky130hd**: passes, no config change (NRP, `29d75e5`). Setup WS **+2.344 ns**, hold WS **+208.6 ps** at 25 ns; period_min 22.66 ns (44.1 MHz, Fmax +5.3 % vs 23.87 ns), 217,879 logic cells (−0.7 %), power 607 mW (+1 %), die 37.54 mm².

### Known issues / open questions
- None.
