# vortex Design Decisions

Per-platform notes for the `vortex` design (Vortex GPGPU, Verilog top `Vortex`).
See `CLAUDE.md` (root) for the canonical upstream-bug index.

Vortex is a SystemVerilog GPGPU synthesized through the **yosys-slang** frontend
(`SYNTH_HDL_FRONTEND = slang`). It instantiates 6 hard FakeRAM macros
(`128x64`, `21x256`, `21x64`, `32x1024`, `512x64`, `128x256`) plus several
sub-CACTI arrays that fall through to a behavioral reg-array stub. All three
platforms (asap7, nangate45, sky130hd) reach `_final`; see each platform's Status.

## FF-fallback policy (signed off 2026-11-16, Matt)

The sub-CACTI / unsizable arrays (depth-4 and depth-16 configs: `192x16`/`193x16`/
`85x16`/`87x16`/`560x4`/`654x4`) staying as behavioral reg-array FF fallback is
**accepted permanently** — those depths don't make sense as SRAM macros, so the
resulting cell-count growth on nangate45/sky130hd (+25–28 % at the yosys-0.64
upgrade) is the design's correct implementation, not a regression to recover.
Compare cell counts against post-fallback baselines only.

## Active workarounds

- **yosys-slang `#304`** (phantom `1'x` driver on interface-array modport bits) — fixed
  by pinning `yosys-slang` at `eabdfd1` in `yosys_slang.bzl`. Still required; the plugin
  builds and parses Vortex cleanly against **yosys 0.64** after the 2026-06-04 upgrade
  (`read_slang` runs without the multidriver/`1'x` error).

## 2026-11 toolchain upgrade (bazel-orfs 805ffd68 / OpenROAD 687848dd / yosys 0.68)

All three platforms re-validated 2026-11-16 on NRP (first jobs through the new
`_final_report` QoR publish path); per-platform results are in each platform's
Decisions under 2026-11-16.

## asap7

**Status**: finishing, −100 ps target met — 2027Q1 toolchain (`43e3f3d6`): setup WS +29.6 ps / hold WS +35.4 ps, period_min 1370.4 ps (729.7 MHz) at 1400 ps
**Last updated**: 2026-12-23 (commit `43e3f3d6`)

### Configuration
- `SYNTH_HDL_FRONTEND = slang`, `SYNTH_HIERARCHICAL = 0`
- `CORE_UTILIZATION = 56`, `PLACE_DENSITY_LB_ADDON = 0.46`, `RTLMP_MIN_CHANNEL_SIZE = 10 10`
- `TNS_END_PERCENT = 100`
- Clock: `1400 ps` (reg2reg floor × 1.10; period_min 1367 ps)

### Decisions
- **2026-06-04 toolchain upgrade (bazel-orfs 553c1c3 / OpenROAD 299f3015 / yosys 0.64)**:
  builds clean; slang frontend parses Vortex on yosys 0.64. Netlist essentially unchanged
  (211 921 logic cells vs 214 803 baseline, −1.3 %; instance area −1.1 %; die ±0 %; power +1.4 %).
  Timing regressed: WNS −55.96 → **−134.82 ps** on the 1100 ps clock (Fmax 0.87 → 0.81 GHz,
  −6.9 %). The worst path runs **from a dcache `fakeram_128x256` macro output through the
  cache response-queue logic to a capture flop** — an SRAM-read-bound, single-cycle path.
  Flow knobs (util / density / halo) can't shorten the SRAM's intrinsic access delay, and
  RTL/SDC are off-limits for this upgrade, so the path is not recoverable without a
  pipeline/clock change. Accepted as-is: the design was already setup-negative pre-upgrade
  (−56 ps), area/power are within ~1.4 %, and it reaches `_final` exactly as before.
  **Signed off 2026-11-16 (Matt): the SRAM-access-bound asap7 timing degradation is
  accepted** — the macro read path is intrinsic, not flow-recoverable; don't re-flag it
  in later validation passes (fixing it would be an RTL pipeline/clock change, out of
  scope for upgrades).
- **2026-11-06 toolchain upgrade (`1f836c9a`)**: `MACRO_PLACE_HALO = 5 5` replaced by
  `RTLMP_MIN_CHANNEL_SIZE = 10 10` (halo x,y ≈ channel 2x,2y).

#### 2026-11-16 — 2026-11 toolchain upgrade (bazel-orfs 805ffd68 / OpenROAD 687848dd / yosys 0.68)

- **asap7**: finishes; period_min 1260 ps (Fmax 0.79 GHz vs 0.96 BC-corner
  baseline, −17 % — covered by the accepted BC→TC corner switch), WS −160 ps on
  the 1100 ps clock (−135 at 2026-06), hold +28 ps, power 168 mW. The worst path
  is still the signed-off SRAM-access-bound dcache read.

#### 2026-12-05 — IO delays from the period

- **2026-12-05 — IO delays from the period.** The flat 10 ps input/output delays had no stated basis; they now use `[expr $clk_period * $clk_io_pct]` (the SDC's existing clk_io_pct 0.1, previously unused). Reruns from synthesis.
- **2026-12-05 — result on the clk_io_pct IO budget (NRP, e9022d3):** finishes; setup WS −171.6 ps at 1100 ps (period_min 1271.6 ps, 786 MHz), hold +18.3 ps. Worst path is reg-to-reg (issue dispatch buffer → muldiv pipe), not IO, so the IO change only moved it through resynthesis: −134.8 → −171.6 ps (+3 % period_min). Same SRAM/datapath-bound degradation signed off 2026-11-16; no clock change.

#### 2026-12-13 — −100 ps slack target met (`5b232d78`)

Clock 1100 → 1400 ps (reg2reg floor × 1.10; the 1100 ps build missed setup by −172 ps). NRP `_final`:

| metric | 1100 ps | 1400 ps |
|---|---|---|
| setup WS | −172 ps | **+32.6 ps** (TNS 0) |
| hold WS | — | **+25.7 ps** (TNS 0) |
| Fmax (1/period_min) | — | 731.3 MHz (1367 ps) |
| power | — | 143.5 mW |

period_min 1367 ps vs the 1400 ps target (ratio 1.02): converged; a tighter clock would re-open setup.

- **2026-12-23 `43e3f3d6` — 2027Q1 toolchain (bazel-orfs e6f9b6c6 / OpenROAD 19d21ae0 / yosys 0.72), k8s.** No config change. Setup WS **+29.6 ps**, hold WS **+35.4 ps**, period_min 1370.4 ps (729.7 MHz, −0.2 % vs 731.3 MHz), 205,220 logic cells. Within the ~5 % rule.

### Known issues / open questions
- None. (Setup met at 1400 ps since 2026-12-13; period_min/target ratio 1.02, so a tighter
  clock would re-open the SRAM/datapath-bound setup path.)

## nangate45

**Status**: finishing — 2027Q1 toolchain (2026-12-23, `69ced508`): setup WS +342.4 ps, hold WS +53.6 ps, period_min 2.12 ns (Fmax 0.472 GHz)
**Last updated**: 2026-11-16

### Configuration
- `SYNTH_HDL_FRONTEND = slang`, `SYNTH_HIERARCHICAL = 0`
- `CORE_UTILIZATION = 35`, `PLACE_DENSITY_LB_ADDON = 0.20`, `RTLMP_MIN_CHANNEL_SIZE = 80 80`
- `TNS_END_PERCENT = 100`
- Clock: `2.46 ns`

### Decisions
- **2026-06-04**: closes timing — WNS +661 → +626 ps, util 35.7 %. But yosys 0.64's slang
  frontend grows the netlist on this design's FF-fallback memories: **123 554 → 154 070
  logic cells (+24.7 %)**. multiple levers were tried — `ABC_AREA=1` (worse, +71%), `set_max_fanout` 32→64 (−0.1%, comb count
  identical → not SDC/fanout-driven), and `SYNTH_HIERARCHICAL=1` were all tried — none recover
  it; the growth is purely yosys-0.64 ABC combinational tech-mapping for the nangate45/sky130
  cell libraries (asap7's mapping is unaffected). The SDC is consistent across the regression
  (same constraints produced the leaner old-tools baseline). **Accepted/backed off**: area-only,
  designs still close (n45 +626 ps) / route (sky −172 ps).

  **Root cause (2026-06-10, confirmed):** the synth stat is dominated by **MUX2_X1 = 54 100
  cells** — the read-multiplexer trees of the FF-fallback memories (the depth-16 reg-arrays
  n45/sky cannot size as macros). yosys 0.64 lowers/shares those read muxes far less
  efficiently than 0.62, a **front-end memory-lowering change set before ABC**. That is why
  the count is **invariant to the clock period** (95 480 comb / 54 100 MUX2 at both 3.0 ns and
  4.0 ns — relaxing the period only grows WNS, leaving cells and achievable Fmax unchanged),
  to `set_max_fanout`, and to ABC area/speed mode. Not an SDC/clock issue. The only real
  remedies are structural — a yosys memory-mux-sharing option, or sizing the depth-16
  memories as macros — both beyond the flow-knob scope of this upgrade.

#### 2026-11-16 — 2026-11 toolchain upgrade (bazel-orfs 805ffd68 / OpenROAD 687848dd / yosys 0.68)

- **nangate45**: PASS — period_min 2232 ps (Fmax 0.448 vs 0.46, −2.6 %), WS
  +228 ps, hold +21 ps, power −2.4 %.

#### 2026-12-23 — 2027Q1 toolchain (`69ced508`)

- NRP `_final` on bazel-orfs e6f9b6c6 / OpenROAD 19d21ae0 / yosys 0.72, no config change: setup WS **+342.4 ps**, hold WS **+53.6 ps**, period_min **2.12 ns** (472 MHz, +5.3 % vs 2232 ps) at the 2.46 ns clock, 148,798 logic cells. Within the −100 ps target.

### Known issues / open questions
- None.

## sky130hd

**Status**: finishing — 2027Q1 toolchain at the 11.2 ns clock (2026-12-24, `6ca6ba52`): setup WS +891.8 ps, hold WS +75.4 ps, period_min 10.31 ns (97.0 MHz); meets the −100 ps target
**Last updated**: 2026-12-24 (commit `6ca6ba52`)

### Configuration
- `SYNTH_HDL_FRONTEND = slang`, `SYNTH_HIERARCHICAL = 0`
- `CORE_UTILIZATION = 48`, `PLACE_DENSITY_LB_ADDON = 0.30`, `RTLMP_MIN_CHANNEL_SIZE = 160 160`
- `TNS_END_PERCENT = 100`
- Clock: `11.2 ns` (2027Q1: period_min 10.19 ns × 1.10)

### Decisions
- **2026-06-04**: WNS +130 → **−172.6 ps** (SRAM-bound path, same as asap7) and **94 627 →
  121 621 logic cells (+28.5 %)** — same yosys-0.64 FF-fallback growth as nangate45;
  `ABC_AREA=1` reverted (made it 159 164). Reaches `_final`; flagged QoR regression (cells +
  setup), neither recoverable via flow knobs without RTL/SDC changes.

#### 2026-11-16 — 2026-11 toolchain upgrade (bazel-orfs 805ffd68 / OpenROAD 687848dd / yosys 0.68)

- **sky130hd**: PASS — period_min 10 ns (Fmax 0.100, exactly baseline), WS
  −0.4 ps (effectively closed; the old −162 ps marginal-setup flag has
  **resolved** on this pin), hold +59 ps, power +0.5 %.

#### 2026-11-25 — PPA: util 30 -> 48

Found by a one-parameter scout wave from the committed config (probes read at
global route, judged against a noise band measured from replicates of the
baseline: 9.5 % up to placement, 0.4 % after), a stepwise combination round,
and `_final` builds. Clock stays at 10 ns.

| at `_final` | before (util 30) | after (util 48) |
|---|---:|---:|
| Fmax | 100.0 MHz | 99.7 MHz |
| Core area | 29.55 mm2 | 18.48 mm2 (-37.5 %) |
| Power | 430.5 mW | 418.1 mW |
| Setup WS / TNS / endpoints | -0.4 ps / -0.4 ps / 1 | -34 ps / -81 ps / 6 |
| Hold WS / violations | +59 ps / 0 | +160 ps / 0 |
| Detailed-route violations | 0 | 0 |

- **Setup is 34 ps short on 6 endpoints** (the baseline is 0.4 ps short on 1).
  Tightening or relaxing the target does not close it at util 48: 9.5 ns gives
  104.3 MHz with WS -92 ps (9 endpoints), 9.25 ns 106.6 MHz with -135 ps (13),
  9.0 ns 109.3 MHz with -146 ps (26). The flow tracks the target and stays
  about 1 % short each time.
- **Util 54** routes clean but loses setup at `_final` (94.8 MHz, WS -553 ps
  at 10 ns; -281 ps at 9.5 ns; -508 ps at 9 ns) although it met setup at global
  route. **Util 60** fails global route (GRT-0116 congestion); **66 and 72**
  fail RTLMP (MPL-0065).
- Nothing else cleared the noise band. `GLOBAL_ROUTE_USE_CUGR=1` hurt (-17.8 %).

#### 2026-12-24 — 2027Q1 toolchain: setup miss at 10 ns, clock to 11.2 ns
- NRP `_final` (`03fe981f`), no config change: **setup WS −188.0 ps**, hold WS −51.6 ps, period_min **10.19 ns** (98.2 MHz, −1.5 % vs 99.7 MHz), 107,712 logic cells, 412.7 mW, 2302 max-slew / 156 max-cap violations.
- Worst setup path is reg2reg: issue-slice dispatch buffer `data_out[430]` -> `muldiv_unit.g_multiplier[3]` pipeline register. The 10 ns clock sat at period_min × 0.98, below its own floor, so a 1.5 % slowdown is a miss. Worst hold path is the `mem_rsp_data[83]` input into the mem-arbiter response buffer (−51.6 ps, within target).
- Clock 10.0 -> 11.2 ns (period_min × 1.10, the freq-push rule). Full rerun from synth.
- **Rerun at 11.2 ns (`6ca6ba52`)**: setup WS **+891.8 ps**, hold WS **+75.4 ps**, period_min **10.31 ns** (97.0 MHz, −2.7 % vs 99.7 MHz on the 2026-11 pin), 107,534 logic cells, 370.8 mW, 3976 max-slew / 129 max-cap violations. set/period_min = 1.086, converged under the freq-push rule. Meets the target.

### Known issues / open questions
- Setup 34 ps short on 6 endpoints at util 48 (within the −100 ps target); retargeting the
  clock (9.0–9.5 ns) does not close it — the flow stays about 1 % short of each target.
