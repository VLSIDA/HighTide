# NVDLA Design Decisions

Per-platform notes for NVDLA `nv_small` (NVIDIA Deep Learning Accelerator), split into five partitions per the upstream `nv_small` build manifest: `a`, `c`, `m`, `o`, `p`.

| Partition | Description |
|---|---|
| `a` | Activation / convolution data path (was the largest SRAM consumer; now all SRAMs FF). |
| `c` | Configuration + post-processor; 2 SRAM macros. |
| `m` | Master controller / address generator. No SRAMs. |
| `o` | Output processor / pooling + scaling; 8 SRAM macros. |
| `p` | PDP (planar data processor); 4 SRAM macros. |

FakeRAM macros live at `designs/<platform>/NVDLA/sram/{lef,lib}/`; the per-partition filegroups in each platform's `BUILD.bazel` carry the macros each partition needs.

## Hermetic RTL sourcing (2026-07)

NVDLA's RTL (`vmod/`, 546 files) is the *output* of NVDLA's spec build: `tmake -build vmod` over the parameterized `nvdla/hw` `nv_small` source, with a pre-baked `NV_NVDLA_cfgrom.v` substituted. The retired `dev/setup.sh` did this by downloading and running Perl 5.10.1 + Python 2.7.18 + JDK11 + SystemC 2.3.0 — the deferred hard case.

**It is now a hermetic Bazel genrule** (`//designs/src/NVDLA:gen_vmod`). The legacy pins are *not* required — the vmod build reproduces **byte-for-byte** (all 546 files) with modern, Bazel-provided tools:

| Retired (setup.sh download) | gen_vmod uses |
|---|---|
| perl 5.10.1 | system perl + `dev/perl_lib/` (vendored pure-perl `YAML` + `XML::Simple`/`XML::SAX`) |
| python 2.7.18 | `rules_python` python3 (`$(PYTHON3)`) |
| JDK 11 (for `Ordt.jar`) | `rules_java` JDK (`$(JAVA)`) |
| SystemC 2.3.0 | not needed (cmod/sim only) |

- `@nvdla_hw_src` (`http_archive`, pinned `771f20cc`, nv_small) supplies the source; `gen_vmod` copies it to a writable tree, runs `tmake -build vmod` with `dev/tree.make` (tool paths made overridable → modern tools), substitutes the cfgrom, drops the `.vcp` cpp-intermediates, and emits the 546-file vmod (enumerated in `vmod_files.bzl`). Generated headers live under `bazel-out/…/vmod/{include,vlibs}`, so the partition BUILDs' `VERILOG_INCLUDE_DIRS` point there.
- **SRAM patching is the committed-override layer** (`macros.v` RAMDP/RAMPDP→FakeRAM bridge + `dev/generated/sram_ff/*.v` FF stubs), same pattern as bp_processor — unchanged by this migration; the generated rams instantiate `RAMDP_*`/`RAMPDP_*` which `macros.v` maps to `fakeram_*`.

Removed: the `dev/repo` submodule (`.gitmodules` now has **no design submodules** — NVDLA was the last), `dev/setup.sh`, and `dev/install/*` (the legacy toolchain downloads). Verified: `gen_vmod` output is byte-identical to the previously-committed `vmod/`; `:rtl` builds; partition_m + partition_a synth clean (the latter exercising the FakeRAM/FF SRAM layer).

## FakeRAM regeneration (2026-05-13)

- **Generator**: `bsg_fakeram` (VLSIDA fork @ `asap7-area-calib-v2`), invoked via `tools/regenerate_sram.sh NVDLA <platform>` per platform.
- **Cfg**: `designs/src/NVDLA/dev/generated/fakeram_{asap7,nangate45,sky130hd}.cfg` — 14 entries each, all `1r1w` with `no_wmask`.
- **Prior generator**: in-repo `designs/src/NVDLA/dev/gen_fakeram.py` (area_per_bit heuristic, now deleted).

### Macro vs FF fallback

The original `gen_fakeram.py:SRAM_SIZES` list had 20 (width, depth) pairs. Six become flip-flop register arrays instead of hard macros:

| (W, D) | Bits | Reason |
|---|---:|---|
| (6, 128) | 768 | sub-1 KB (below CACTI's reach on the non-asap7 platforms) |
| (9, 80) | 720 | sub-1 KB |
| (66, 8) | 528 | sub-1 KB |
| (64, 16) | 1024 | depth-16, CACTI fails on nangate45 / sky130hd |
| (256, 16) | 4096 | depth-16, CACTI fails on nangate45 / sky130hd |
| (272, 16) | 4352 | depth-16, CACTI fails on nangate45 / sky130hd |

The FF stubs are emitted by `designs/src/NVDLA/dev/gen_ff_rams.py` into `designs/src/NVDLA/dev/generated/sram_ff/fakeram_<W>x<D>_1r1w.v` and included in the `:rtl` filegroup. Pin names mirror bsg_fakeram's `1r1w` convention (`r0_*` / `w0_*`) so the existing `designs/src/NVDLA/macros.v` wrappers don't change.

### Per-partition filegroups (after regen)

| Partition | Macros | FF instances (via the .v stubs) |
|---|---|---|
| a | – | 256x16, 272x16 |
| c | 64x256, 11x128 | 64x16, 6x128, 66x8 |
| m | – | – |
| o | 18x128, 8x256, 4x256, 7x256, 66x64, 15x80, 22x60, 32x128 | 9x80 |
| p | 16x160, 65x160, 14x80, 66x80 | – |

## 2026-11 toolchain upgrade (bazel-orfs 805ffd68 / OpenROAD 687848dd / yosys 0.68)

- **Slang elaboration fixups in `gen_vmod` (all partitions)**: slang (new default
  frontend) rejects nine uses of undeclared identifiers in the generated SDP RTL
  (`NV_NVDLA_SDP_CORE_Y_lut.v`: `lut_in_{oflow,uflow,hybrid,le_hit,lo_hit}0`;
  `NV_NVDLA_SDP_HLS_Y_{idx,inp}_top.v`: `chn_{lut,inp}_{in_prdy,out_pvld}0`) —
  legacy implicit-net reliance, fine under yosys. All nine are only ever read
  (undriven implicit 1-bit nets under old yosys), so `gen_vmod` now seds in plain
  `wire` declarations, preserving baseline netlist semantics. Verified: standalone
  slang elaboration of all five partitions passes with 0 errors.

- **partition_a QoR vs results.html baselines**:
  - **asap7**: WS +199 ps (TNS 0), period_min 948.93 ps → Fmax 1.054 GHz (−5.9 %
    vs 1.12, advisory on the new TC corner), 67 691 logic cells (+8.5 % vs
    62 394 — corner-driven upsizing, same pattern as coralnpu-asap7). Pass.
  - **nangate45** (with the repair_clock_inverters no-op): WS +0.13 ns (TNS 0),
    period_min 1.57 ns → Fmax 637 MHz (−2.0 % vs 0.65 GHz), 48 142 cells
    (−10.3 %). Pass.
  - **sky130hd**: WS +1.10 ns (TNS 0), period_min 6.48 ns → Fmax 154 MHz (+2.9 %
    vs 0.15 GHz), 35 070 cells (−2.4 %). Pass.

- **partition_p QoR vs results.html baselines** (nangate45/sky130hd no knob
  changes; asap7 adds the `PRE_CTS_TCL` strip above):
  - **asap7**: WNS −40.6 ps @1500 ps (TNS −65 ps — advisory on the new TC
    corner), period_min 1439.08 ps → Fmax 695 MHz (−33 % vs 1.04 GHz, the
    BC→TC corner swap, same pattern as partition_m), 111 260 logic cells
    (+12.4 % vs 99 019 — corner upsizing plus per-load clock-inverter cloning:
    6753 clock inverters post-CTS), route 0 DRC. Pass (finish-ability bar).
  - **nangate45**: WS +0.06 ns (TNS 0), period_min 1.97 ns → Fmax 507 MHz
    (−4.3 % vs 0.53 GHz), 69 998 cells (+0.3 %). Pass.
  - **sky130hd**: WS +0.60 ns (TNS 0), period_min 10.14 ns → Fmax 98.6 MHz
    (−1.4 % vs 0.10 GHz), 64 576 cells (−1.6 %). Pass.

- **partition_o asap7 + gt2n — same antenna-repair divergence, same skip
  (2026-11-18, `7f754e4a`)**: the sky130hd pathology above is not
  platform-specific. On NRP both variants sat inside the single `5_route`
  action far past any plausible convergence — asap7 **98 h**, gt2n **72 h**
  (pods at ~4 full cores the whole time, so "running" but diverging; the
  2026-07 pin's worst partition_o route was ~10 h total). kubectl exec was
  too slow on those nodes to tail the stage logs, so the diagnosis rests on
  the stage-time signature + the sky precedent. Decision (MRG 2026-11-18,
  "Skip the antenna repair"): `SKIP_ANTENNA_REPAIR_POST_DRT = 1` on both
  BUILDs, jobs killed and resubmitted (cached pre-route stages reused).
  Residual antenna violations waived and documented like sky; retry full
  repair on the next pin bump.

- **partition_m QoR vs results.html baselines** (no knob changes, all TNS 0):
  - **asap7**: WS +100 ps, period_min 1399.82 ps → Fmax 714 MHz (−30.7 % vs
    1.03 GHz — the BC→TC corner swap, advisory per corner policy), 19 868 logic
    cells (+1.0 %). Pass.
  - **nangate45**: WS +0.30 ns, period_min 1.91 ns → Fmax 522 MHz (+2.4 %),
    12 953 cells (−0.9 %). Pass.
  - **sky130hd**: WS +1.23 ns, period_min 8.95 ns → Fmax 112 MHz (+1.5 %),
    11 098 cells (+0.6 %). Pass.

- **`f59c367f` rebuilds verified (2026-11-17)**:
  - **nangate45** (7h17m NRP): reset artifact gone. Hold WS −16.2 ps /
    15 endpoints, worst path is the internal cbuf bank17 write-enable →
    RAM pin — the known advisory class. Setup unaffected: WS +751 ps
    (+802 ps at the 2026-06 baseline), TNS 0, Fmax 322 MHz, power 193 mW.
  - **asap7** (7h26m NRP): the two reset ports are clean, and the worst
    *internal* hold path (cbuf clk-gate reg2reg) is now **MET at
    +84.1 ps** — no real hold problem. But reported hold WS is still
    −1291.9 ps / 11,599 endpoints: the same `set_input_delay`-vs-insertion-
    delay artifact on the *remaining* constrained input ports, worst
    `test_mode` (−1292) and `global_clk_ovr_on` (−1119) — quasi-static
    DFT/clock-override controls fanning out to synchronizers. nangate45's
    shallow clock tree keeps those same ports positive; asap7's ~1.7 ns
    insertion delay does not. Setup/Fmax unchanged (WS −872 ps at the
    legacy 1500 ps target, Fmax 421.5 MHz, power 89 mW). Fixing the
    headline number needs either false paths on the quasi-static control
    ports or a suite-wide `set_input_delay -min` policy — the open
    suite-wide decision; not changed unilaterally this pass.

- **SDC cleanup + retarget (2026-11-17, user-directed)**: false-pathed the
  four quasi-static DFT/clock-override ports (`test_mode`,
  `tmc2slcg_disable_clock_gating`, `global_clk_ovr_on`, `nvdla_clk_ovr_on`)
  on asap7/nangate45/sky130hd partition_c (`eb822da9`) — partition_m/a and
  gt2n partition_c already had them; partition_c was the gap. And retargeted
  the asap7 clock from the legacy 1500 ps (unachievable post-corner-swap:
  WS −872 ps, 754 endpoints) to **2610 ps** = period_min 2372 × 1.10 from
  the f59c367f close. All three platforms resubmitted on NRP (sky130hd's
  2d12h in-flight run was killed for the rebuild — user call).

## asap7

**Status**: all five partitions finish; partition_c re-measured on the 2027Q1 toolchain (setup +429.3 ps, hold −47.7 ps; 2026-12-24, `fbe05419`); partition_c/o within the −100 ps target (2026-12-13, `5b232d78`); partition_a/m/p SDCs re-derived from `$clk_period` (2026-12-23, `e88bb7bb`), partition_a re-measured on the 2027Q1 toolchain (setup +233.5 ps, hold +10.2 ps; 2026-12-23, `e680df27`) partition_m (setup +146.9 ps, hold +39.8 ps; `43e3f3d6`) and partition_p (setup −8.5 ps, hold +18.3 ps; `43e3f3d6`, unchanged without the modnet strip at `45d72828`), partition_o (setup −0.0 ps, hold −0.9 ps; 2026-12-24, `539065dc`).
**Last updated**: 2026-12-24 (`fbe05419`)

### Configuration
- All partitions: `SYNTH_HIERARCHICAL = 1`, `TNS_END_PERCENT = 100`
- partition_a: `CORE_UTILIZATION = 61`, `PLACE_DENSITY_LB_ADDON = 0.2`, `RTLMP_MIN_CHANNEL_SIZE = "10 10"`, `SYNTH_MEMORY_MAX_BITS = 8192`; clock `1265 ps`
- partition_c: `CORE_UTILIZATION = 30`, `PLACE_DENSITY_LB_ADDON = 0.30`, `RTLMP_MIN_CHANNEL_SIZE = "10 10"`, `SKIP_CTS_REPAIR_TIMING = 1` (ODB-1200), `SKIP_INCREMENTAL_REPAIR = 1` (post-GRT repair non-convergence), `PRE_CTS_TCL = pre_cts.tcl` (`io_latency_shift` + feedthrough add-on); clock `2610 ps`
- partition_m: `CORE_UTILIZATION = 55`, `PLACE_DENSITY_LB_ADDON = 0.2`, `RTLMP_MIN_CHANNEL_SIZE = "10 10"`; clock `1500 ps`
- partition_o: `CORE_UTILIZATION = 40`, `PLACE_DENSITY_LB_ADDON = 0.15`, `RTLMP_MIN_CHANNEL_SIZE = "14 14"`, `SKIP_ANTENNA_REPAIR_POST_DRT = 1`; clocks `2120 ps` (core) / `2500 ps` (falcon)
- partition_p: `CORE_UTILIZATION = 45`, `PLACE_DENSITY_LB_ADDON = 0.25`, `RTLMP_MIN_CHANNEL_SIZE = "10 10"`; clock `1500 ps`

### Decisions

**Status then**: partitions `a`, `m`, `o` cached on remote build cache; partition `c` finishing locally (local sweep `6_final`, 2026-05-16); partition `p` not yet finishing.

- **2026-05-16 `24bbf831` — partition_c repair skips.** `SKIP_CTS_REPAIR_TIMING = 1` (ODB-1200 in CTS-time repair_timing, SplitLoadMove on `u_NV_NVDLA_cdma.u_dc` under the new bsg_fakeram macros) and `SKIP_INCREMENTAL_REPAIR = 1` (post-GRT repair_timing hung >85 min on k8s); route's own hold repair still runs.

#### 2026-06 toolchain upgrade (bazel-orfs 553c1c3 / OpenROAD 299f3015 / yosys 0.64)
- **partition_a**: builds unchanged — WNS +344.8 ps on the 1500 ps clock, util 62.0 %, 62 350 logic cells. No change needed.
- **partition_o**: the new global router tipped util 45 into a GRT-0116 congestion failure at detailed route. Relaxed `CORE_UTILIZATION` 45→40 (flow knob): routes clean, WNS +74.3 ps, util 42.5 %, 241 685 logic cells, +die area only.
- **partition_m**: hit the new-OpenSTA `write_sdc` bug — expanding `set_false_path -to [get_pin */SETN|/RESETN]` emits corrupted (invalid-UTF8) instance names into `1_synth.sdc`, which Tcl 9 rejects at floorplan. Removed those two redundant async-set/reset false-paths (reset sources are already `-from` false-pathed and the reset nets are `set_ideal_network`) on **both asap7 and sky130hd**; the new flow then closes clean — asap7 WNS +503 ps @1500 ps (util 56.8 %, 19 667 cells), sky130hd WNS +3324 ps (util 58.1 %, 11 022 cells). Timing healthy; the dropped false-paths carried no real timed path.
- **partition_c** (asap7 + nangate45): same `write_sdc` SDC fix applied (the `*/SETN|/RESETN` removal). Both reach `_final` — asap7 WNS **−1245 → −183 ps** (improved; still setup-negative, util 30.6 %, 268 324 cells), nangate45 WNS +802 ps (util 30.8 %, 250 898 cells). No multibyte/floorplan failure after the fix. (sky130hd partition_c still does not finish — the documented GP plateau below.)

#### 2026-11 toolchain upgrade (bazel-orfs 805ffd68 / OpenROAD 687848dd / yosys 0.68)

- **partition_p asap7 — `repair_clock_inverters` SEGV root cause + modnet-strip
  workaround**: same crash family as partition_a nangate45 above, now
  root-caused. `rsz::Resizer::cloneClkInverter` resolves the inverter's output
  net via `network_->net(out_pin)`, which prefers the hierarchical `dbModNet`;
  `dbNetwork::deleteNet` then does `staToDb(net)`, which returns **nullptr for a
  dbModNet**, and `dbNet::destroy(nullptr)` faults on its first field read
  (verified by disassembly). This netlist has three synthesized clock inverters
  driving gated-clock nets with 1518–2423 register loads each, so the
  partition_a-style no-op is **not** viable here: skipping the repair leaves one
  INVx1 driving ~2.4k clock sinks → ~2.4k hold endpoints → RSZ-0060 max-buffer
  abort in both CTS and GRT repair_timing (both tried, both die; so does
  `SKIP_CTS_REPAIR_TIMING`, which just moves the storm to GRT). Working fix
  without an OpenROAD rebuild (cache preserved): `PRE_CTS_TCL` (`pre_cts.tcl`)
  strips the modnet association from the clock-inverter output iterms
  (`disconnectDbModNet`) so `net(pin)` resolves to the flat dbNet, and the
  **real** `repair_clock_inverters` then runs (repro-verified on
  `3_place.odb` + `read_sdc`). The partition_a nangate45 no-op should be
  migrated to this strip. A C++ fix (type-discriminating `deleteNet`) is the
  upstream patch; not applied locally to avoid invalidating the suite cache.

- **partition_c asap7 — 2026-11 close (NRP 64 Gi) + reset-port hold artifact
  root-caused (2026-11-16)**: finishes clean on k8s at 64 Gi (the earlier OOM
  was at the smaller request). QoR vs results.html baseline: period_min
  2340 ps → **Fmax 427 MHz** (−28 % vs 590 MHz — inside the accepted BC→TC
  corner band; asap7 timing is advisory this upgrade), setup WS −840 ps at
  the legacy 1500 ps NVDLA target (754 endpoints; the target predates the
  corner swap and is not being chased this pass), 4.22 M instances, power
  85 mW. Reported hold WS **−1350 ps was a constraint artifact, not
  silicon**: the two worst min paths are `dla_reset_rstn`/`direct_reset_`
  *input ports* → reset-synchronizer flops — the template
  `set_input_delay` (300 ps) against a propagated capture clock with
  ~1665 ps insertion delay manufactures the hold check; `set_ideal_network`
  alone does not remove timing checks. Fixed in SDC (`f59c367f`): port-level
  `set_false_path -from` on both reset ports, matching partition_m and the
  sky130hd/gt2n partition_c SDCs (asap7/nangate45 had claimed this in a
  comment but never actually set it). Worst *real* internal hold is
  −40.2 ps (cbuf RAM write-enable path) — same advisory class as
  partition_p's accepted −20.7 ps. Both asap7 and nangate45 partition_c
  resubmitted at `f59c367f` 2026-11-16 to rebuild with the fix.

#### partition_o: clock to the reg2reg floor for the −100 ps target (2026-12-13, `5b232d78`)
- Clock relaxed to 2120 ps (reg2reg floor x 1.10). NRP `_final`: setup WS **−57.4 ps** (TNS −115 ps), hold WS **+10.9 ps** (TNS 0), power 67.1 mW. Within the −100 ps target.

#### partition_c: IO latency helper for the −100 ps target (2026-12-13, `5b232d78`)
- The misses were IO paths timed against an ideal clock; `pre_cts.tcl` now sources `io_latency_shift.tcl` + the feedthrough add-on. NRP `_final`: setup WS **+262 ps** (TNS 0), hold WS **−33.9 ps** (TNS −1.14 ns), Fmax 426 MHz, power 49.1 mW. Within the −100 ps target.

#### partition_a/m/p: IO delays and waveform derived from `$clk_period` (2026-12-23, 2027Q1 branch)
- Since the April port (`0d98f9ed`) the three SDCs timed IO as `[expr 1500 * $clk_io_pct]` with `-waveform {0 750}` literals. partition_m/p run at 1500 ps, so for them this is a no-op refactor; **partition_a** runs at 1265 ps, so its IO delays were 300 ps instead of 253 ps and its clock fell at 750 ps (59 % duty). All three now set `clk_period` once and derive the period, a 50 % waveform and the IO delays from it. partition_a QoR moves (IO budget +47 ps, falling edge 750 -> 632.5 ps); re-measured in the 2027Q1 validation run. Found by `tools/check_sdc_io.py`.

#### partition_a: 2027Q1 toolchain result (2026-12-23, `e680df27`)
- NRP `_final` on bazel-orfs e6f9b6c6 / OpenROAD 19d21ae0 / yosys 0.72 with the derived SDC (1265 ps, 50 % waveform, 253 ps IO delays): setup WS **+233.5 ps**, hold WS **+10.2 ps**, period_min **1031.5 ps** (969 MHz), 66,911 logic cells. Against the last recorded run (2026-11 pin, 1500 ps clock: WNS +344.8 ps, i.e. period_min ~1155 ps, 62,350 cells) that is Fmax +12 % and cells +7.3 %; the clock and SDC changed in between, so this is not a like-for-like toolchain delta. set/period_min = 1.23: candidate to tighten to ~1135 ps in a PPA pass.

#### partition_m: 2027Q1 toolchain result (2026-12-23, `43e3f3d6`)
- NRP `_final`, no config change (the SDC derivation is a no-op at 1500 ps): setup WS **+146.9 ps**, hold WS **+39.8 ps**, period_min **1353.1 ps** (739 MHz, **+3.5 %** vs the 2026-11 pin's 1399.8 ps), 19,499 logic cells (−0.9 % vs 19,667). Within the ~5 % rule.

#### partition_p: 2027Q1 toolchain result and strip removal (2026-12-23)
- NRP `_final` (`43e3f3d6`), no config change (SDC derivation is a no-op at 1500 ps): setup WS **−8.5 ps**, hold WS **+18.3 ps**, period_min **1457.8 ps** (686 MHz, −1.3 % vs 1439.1 ps), **98,892 logic cells (−11.1 % vs 111,260)**, 6,785 clock inverters. Within the −100 ps target.
- The `repair_clock_inverters` SEGV ([OpenROAD#12250](https://github.com/The-OpenROAD-Project/OpenROAD/issues/12250)) is fixed by PR#12267, which is in the 19d21ae0 pin. Removed `pre_cts.tcl` (the modnet strip) and `PRE_CTS_TCL`; rerun on NRP. Keep the removal if it finishes within ~5 % of the result above.
- **Strip removed (`45d72828`)**: setup WS −8.5 ps, hold WS +18.3 ps, period_min 1457.8 ps, 98,892 logic cells, 6,785 clock inverters — identical to the run with the strip, so on this pin the strip was a no-op and `repair_clock_inverters` runs without crashing. Removal kept.

#### partition_c: 2027Q1 toolchain result (2026-12-24, `fbe05419`)
- NRP `_final` on bazel-orfs e6f9b6c6 / OpenROAD 19d21ae0 / yosys 0.72, no config change: setup WS **+429.3 ps**, hold WS **−47.7 ps**, period_min **1940.4 ps** (515 MHz, **+21 %** vs 426 MHz on 2026-12-13) at the 2610 ps clock, 264,065 logic cells, 51.9 mW, 6034 max-slew / 12 max-cap violations. Within the −100 ps target. The clock is 1.35 × period_min; tightening to ~2.13 ns is an open PPA item.

#### partition_o: 2027Q1 toolchain result (2026-12-24, `539065dc`)
- NRP `_final` on bazel-orfs e6f9b6c6 / OpenROAD 19d21ae0 / yosys 0.72, no config change: setup WS **−0.0 ps**, hold WS **−0.9 ps**, core period_min **2024.4 ps** (494 MHz) at the 2120 ps clock (set/period_min 1.05), falcon period_min 502.7 ps, 238,292 logic cells (−1.4 % vs the 2026-06 241,685), 63.4 mW (−5.5 % vs 67.1 mW). Setup improved from the 2026-12-13 −57.4 ps. 692 max-slew violations, 0 max-cap (advisory). Within the −100 ps target.

### Known issues / open questions
- partition_c: CTS and post-GRT `repair_timing` skipped (`SKIP_CTS_REPAIR_TIMING`, `SKIP_INCREMENTAL_REPAIR`).
- partition_o: post-DRT antenna repair skipped; residual antenna violations waived. Retry on each pin bump.

## nangate45

**Status**: all five partitions reach `_final`. partitions a/c/m/p validated on the 2026-11 pin (partition_c last measured 2026-11-17 at `f59c367f`: setup WS +751 ps, hold WS −16.2 ps; the `eb822da9` DFT-port false-path rebuild result is not recorded); partition_o last recorded at the 2026-06 upgrade (WNS +1125 ps). 2027Q1 toolchain: partition_a (2026-12-23, `0a746956`) setup +159.7 ps / hold +18.1 ps (unchanged without the modnet strip, `9cfeeadd`); partition_m (`d50fbd8c`) +246.4 / +13.9 ps; partition_p (`69ced508`) +8.2 / −9.7 ps; partition_o (`9cfeeadd`) +134.8 / −11.9 ps; partition_c (2026-12-24, `c7026a60`, no modnet strip) +851.3 / −40.2 ps.
**Last updated**: 2026-12-23 (`9cfeeadd`)

### Configuration
- All partitions: `SYNTH_HIERARCHICAL = 1`, `TNS_END_PERCENT = 100`
- partition_a: `CORE_UTILIZATION = 40`, `PLACE_DENSITY_LB_ADDON = 0.20`, `RTLMP_MIN_CHANNEL_SIZE = "40 40"`, `SYNTH_MEMORY_MAX_BITS = 8192`; clock `1.71 ns`
- partition_c: `CORE_UTILIZATION = 36`, `PLACE_DENSITY_LB_ADDON = 0.30`, `RTLMP_MIN_CHANNEL_SIZE = "70 70"`; clock `3.90 ns`
- partition_m: `CORE_UTILIZATION = 50`, `PLACE_DENSITY_LB_ADDON = 0.20`; clock `2.21 ns`
- partition_o: `CORE_UTILIZATION = 35`, `PLACE_DENSITY_LB_ADDON = 0.15`, `RTLMP_MIN_CHANNEL_SIZE = "100 100"`; clocks `3.62 ns` (core) / `7.5 ns` (falcon)
- partition_p: `CORE_UTILIZATION = 35`, `PLACE_DENSITY_LB_ADDON = 0.25`, `RTLMP_MIN_CHANNEL_SIZE = "70 70"`; clock `2.08 ns`

### Decisions

#### 2026-06 toolchain upgrade (bazel-orfs 553c1c3 / OpenROAD 299f3015 / yosys 0.64)
- **partition_a / _o / _p**: build unchanged, all close clean — `a` WNS +1525 ps (util 42.7 %, 53 030 cells), `o` WNS +1125 ps (util 36.0 %, 189 268 cells, Fmax 1.58 — multi-clock), `p` WNS +896 ps (util 35.6 %, 67 284 cells). No GRT congestion on nangate45 (unlike asap7 partition_o).
- **partition_m**: same OpenSTA `write_sdc` workaround (removed the `*/SETN|/RESETN` async false-paths) — closes WNS +1838 ps, util 50.7 %, 13 053 cells. (asap7 `partition_p` also passes here: WNS +62.8 ps, util 46.8 %, 98 602 cells.)

#### 2026-11 toolchain upgrade (bazel-orfs 805ffd68 / OpenROAD 687848dd / yosys 0.68)

- **partition_a nangate45 — `repair_clock_inverters` SEGV workaround**: on the new
  pin, cts.tcl's `repair_clock_inverters` crashes deterministically on this placed
  netlist — gdb stack `rsz::Resizer::cloneClkInverter → odb::dbNet::destroy`
  (repro: `read_liberty` + `read_db 3_place.odb` + `read_sdc` +
  `repair_clock_inverters`; crashes with and without `-hier`; same netlist passed
  this step on the 2026-07 pin; partition_a asap7/sky130hd pass it on the new
  pin). Upstream issue candidate — not yet filed. Workaround: `PRE_CTS_TCL`
  (`pre_cts.tcl`) shadows the command to a warning no-op; CTS buffers the inverted
  clock itself. QoR cost ≈ none (see below).
- **partition_a nangate45 — migrated to the modnet strip (2026-11-13)**:
  `pre_cts.tcl` now strips the clock-inverter modnet association (FLW-9902
  reports 1 stripped) and the **real** `repair_clock_inverters` runs; clean
  `_final`, no SEGV, no RSZ-0060. QoR vs the earlier no-op validation run:
  56 140 cells (+16.6 % — the real repair clones inverters and hold-buffers the
  gated clocks), period_min 1.60 ns -> Fmax 626 MHz (−1.7 %), setup WS +86 ps,
  hold WS −18 ps (clock-gating hold check; advisory). Vs results.html baseline:
  cells +4.6 %, Fmax −3.7 %. Pass (advisory gates). Both strips drop once the
  pin passes upstream PR #12251.
- **partition_c nangate45 — modnet strip added (2026-11-14, `83942e05`)**: same
  `repair_clock_inverters` strip in `pre_cts.tcl` as partition_a (masters matched
  case-insensitively since `969668b5`).

- **partition_a nangate45 — 2027Q1 toolchain (2026-12-23, `0a746956`)**: NRP `_final`, no config change: setup WS **+159.7 ps**, hold WS **+18.1 ps** (was −18 ps), period_min **1.48 ns** (675 MHz, **+8.1 %** vs 1.60 ns), 48,069 logic cells (−14.4 % vs 56,140). The `repair_clock_inverters` fix ([OpenROAD#12250](https://github.com/The-OpenROAD-Project/OpenROAD/issues/12250), PR#12267) is in the 19d21ae0 pin, so `pre_cts.tcl` and `PRE_CTS_TCL` are removed and the design reruns; keep the removal if it lands within ~5 %. **Result (`9cfeeadd`)**: setup +159.7 ps, hold +18.1 ps, period_min 1.48 ns, 48,069 cells — identical; removal kept.

- **partition_m nangate45 — 2027Q1 toolchain (2026-12-23, `d50fbd8c`)**: NRP `_final`, no config change: setup WS **+246.4 ps**, hold WS **+13.9 ps**, period_min **1.96 ns** (509 MHz, −2.6 % vs 1.91 ns), 12,876 logic cells (−0.6 %). Within the ~5 % rule.

- **partition_p nangate45 — 2027Q1 toolchain (2026-12-23, `69ced508`)**: NRP `_final`, no config change: setup WS **+8.2 ps**, hold WS **−9.7 ps**, period_min **1.93 ns** (517 MHz, +2.0 % vs 1.97 ns), 68,421 logic cells (−2.3 % vs 69,998). Within the ~5 % rule.

- **partition_o nangate45 — 2027Q1 toolchain (2026-12-23, `9cfeeadd`)**: NRP `_final`, no config change: setup WS **+134.8 ps**, hold WS **−11.9 ps**, core period_min **3.34 ns** (300 MHz) at the 3.62 ns clock, falcon period_min 0.58 ns, 196,622 logic cells (+3.9 % vs the 2026-06 189,268; no later measurement was recorded). Within the −100 ps target.

- **partition_c nangate45 — 2027Q1 toolchain (2026-12-24, `c7026a60`)**: NRP `_final` without the modnet strip (removed 2026-12-23) and with the `eb822da9` DFT/clock-override port false paths: setup WS **+851.3 ps**, hold WS **−40.2 ps**, period_min **2.90 ns** (345 MHz; the 2026-11-17 WS +751 ps at 3.90 ns implies ~3.15 ns, so about +8.6 %), 228,802 logic cells, 197.9 mW. `repair_clock_inverters` ran without crashing, so the strip removal is kept. 0 max-slew / 246 max-cap violations (advisory). Within the −100 ps target. set/period_min = 1.34: candidate to tighten to ~3.2 ns.

#### 2027-01-01 — partition_c: die shrink, CORE_UTILIZATION 30 -> 36
- The 2027Q1 run reached 30.6 % instance utilization on a 9.646 mm² die with positive setup slack, so the core is oversized. Raised `CORE_UTILIZATION` 30 -> 36 (~17 % smaller core); placement density settings unchanged. Reruns from floorplan; back off if global route congests or setup falls below −100 ps.

### Known issues / open questions
- partition_c: 3.90 ns clock is 1.34 × the 2027Q1 period_min; tightening to ~3.2 ns is an open PPA item.

## sky130hd

**Status**: all five partitions finish. partition_c passes 2026-12-17 (`dd475629`): setup WS +952 ps, hold WS +286 ps at 15 ns; partition_o/p within the −100 ps target 2026-12-13 (`5b232d78`): hold WS +100 ps / −22 ps. 2027Q1 toolchain: partition_a (2026-12-23, `516f08ed`) setup +651.7 ps / hold −27.3 ps; partition_m (`9aa81fd5`) +1207.9 / +338.1 ps; partition_p (`82ad27fd`, CTS `-no_insertion_delay`) +1035.6 / +303.8 ps; partition_o (2026-12-24, `25965e95`, CTS `-no_insertion_delay`) +88.3 / +205.5 ps. partition_c 2027Q1 (2026-12-31, `3b80df9e`, CTS `-no_insertion_delay`) +377.7 / +754.2 ps (the first run without it missed at −7415.8 / −10669.7 ps).
**Last updated**: 2026-12-23 (`516f08ed`)

### Configuration
- All partitions: `SYNTH_HIERARCHICAL = 1`, `TNS_END_PERCENT = 100`
- partition_a: `CORE_UTILIZATION = 43`, `PLACE_DENSITY = 0.30`, `RTLMP_MIN_CHANNEL_SIZE = "120 120"`, `SYNTH_MEMORY_MAX_BITS = 8192`; clock `7.61 ns`
- partition_c: `CORE_UTILIZATION = 25`, `PLACE_DENSITY = 0.20`, `RTLMP_MIN_CHANNEL_SIZE = "300 300"`; hand-placed macro grid `MACRO_PLACEMENT_TCL = macro_placement.tcl` (bank13_ram1 R90 in the top band); `POST_MACRO_PLACE_TCL = post_macro_place.tcl` (10 um std-cell keepout via `cut_rows`); `POST_PDN_TCL = post_pdn.tcl` (met5 VDD stripes for the rotated macro); `PRE_GLOBAL_ROUTE_TCL = pre_global_route.tcl` (GRT layer adjustment 0.10); `GLOBAL_ROUTE_ARGS = "-congestion_iterations 60"`; `MAX_REPAIR_ANTENNAS_ITER_GRT = 2`; `SKIP_ANTENNA_REPAIR_POST_DRT = 1`; `HOLD_SLACK_MARGIN = 1.0`; `PRE_CTS_TCL = pre_cts.tcl` (`io_latency_shift`); clock `15.0 ns`
- partition_m: `CORE_UTILIZATION = 53`, `PLACE_DENSITY = 0.40`; clock `10.18 ns`
- partition_o: `CORE_UTILIZATION = 20`, `PLACE_DENSITY_LB_ADDON = 0.15`, `RTLMP_MIN_CHANNEL_SIZE = "120 120"`, `SKIP_ANTENNA_REPAIR_POST_DRT = 1`, `HOLD_SLACK_MARGIN = 0.3`, `CTS_ARGS = "-sink_clustering_enable -repair_clock_nets -no_insertion_delay"`; clocks `20.0 ns` (core) / `25.0 ns` (falcon)
- partition_p: `CORE_UTILIZATION = 34`, `PLACE_DENSITY = 0.30`, `RTLMP_MIN_CHANNEL_SIZE = "80 80"`, `HOLD_SLACK_MARGIN = 0.3`, `CTS_ARGS = "-sink_clustering_enable -repair_clock_nets -no_insertion_delay"` (2026-12-23); clock `15.0 ns`

### Decisions

#### 2026-06 toolchain upgrade (bazel-orfs 553c1c3 / OpenROAD 299f3015 / yosys 0.64)
- **partition_a / _o / _p**: build unchanged, all close clean — `a` WNS +4209 ps (util 48.5 %, 35 825 cells), `o` WNS +975 ps (util 23.8 %, 185 458 cells), `p` WNS +575 ps (util 31.1 %, 64 868 cells). No GRT congestion (unlike asap7 partition_o).
- **partition_m**: same OpenSTA `write_sdc` workaround as asap7 (removed the redundant `*/SETN|/RESETN` async false-paths) — closes at WNS +3324 ps, util 58.1 %, 11 022 cells.

#### partition_c: GP plateau fixed + GRT-0183 fixed + DRC clean (2026-07-02)
- **GP plateau** (overflow ~0.31, target 0.10): fixed by hand-placed macro grid via `MACRO_PLACEMENT_TCL` — 8 columns, alternating R0/MX rows, gap-x 900 µm, cold channel 300 µm (R0→MX), hot channel 550 µm (MX→R0), fakeram_11x128 aside in left corridor (`tools/gen_macro_grid.py`). Alternating R0/MX is load-bearing — an all-R0 uniform-spacing control build exhausted the 64-iteration DRT budget with residual violations while alternating converged cleanly. gap-x 900 µm is required at macro corners: `nv_ram_rws_16x64` (16-deep, below CACTI floor) has no fakeram LEF — yosys synthesizes all 16 instances as FF arrays, RTLMP packs them into inter-column gaps adjacent to their functionally related macro corners, and the router runs out of tracks where horizontal and vertical routing pressure converge.
- **GRT-0183** (`repair_antennas` heap underflow, triggered by sky130hd's high antenna count): fixed by `patches/openroad-grt-0183-fix.patch` (upstream PR #10743, merged 2026-06-24 — remove once OR pin advances past that date).
- **SDC fix**: replaced `set_false_path -to [get_pin */RESETN|/SETN]` (asap7 pin names, silent no-ops on sky130hd) with port-level `-from` false-paths; added `set_ideal_network [get_nets {nvdla_core_rstn}]`.
- WNS +0.03 ns, Fmax **66.80 MHz** (`period_min` 14.97 ns vs 15 ns), 0 DRC violations, `CORE_UTILIZATION` 25, `PLACE_DENSITY` 0.20, ~265 k logic cells, core 128.9 mm².

#### 2026-07 re-validation (bazel-orfs 6c1bbca / OpenROAD b65c274c)
- **partition_o**: **finishes** on the newer pin (k8s, verified 2026-07-15). Detail route is *very* slow on this pin — ~10 h wall (single 5_route action), with the post-route antenna-repair pass converging 5391→23 violations — but it reaches `_final` cleanly. An earlier upgrade note had flagged partition_o-sky130hd as a "detail-route congestion" non-finisher; that was **wrong** — it is slow, not blocked. (Fresh QoR not re-captured locally: its stage ODBs are large and a local re-run would repeat the ~10 h route; `results.html` carries the 26Q3 QoR for this row with a note.)

#### 2026-11 toolchain upgrade (bazel-orfs 805ffd68 / OpenROAD 687848dd / yosys 0.68)

- **partition_o sky130hd — post-DRT antenna repair skipped (2026-11-13)**: on
  this pin the post-DRT antenna-repair loop **diverges in runtime** — the
  repair *does* insert diodes each cycle (3936 / 1827 / 1157 / 686; an
  earlier note blaming a missing sky130hd ANTENNACELL / GRT-0246 was wrong —
  that warning came from the asap7 build sharing the same log), but the
  incremental DRT cycles grew 1 435 s → 4 794 s → 26 656 s → 158 899 s
  (44 h) while net violations shrank only 1946 → 1169 → 778 → 514 — and the
  final incremental DRT (DRT-0627 marker-resume, just 175 s) reported 0 DRC
  + ANT 0/0 while leaving 1000+ nets wholly unrouted, so `design_is_routed`
  failed the stage after ~53 h
  (verified via a temporary POST_DETAIL_ROUTE `design_is_routed -verbose`
  hook, since removed). The 2026-07 pin converged the same repair 5391 → 23
  in ~10 h, so this is a pin regression (marker-resume net dropping looks
  like an upstream bug; not yet filed). Decision (MRG 2026-11-13): set
  `SKIP_ANTENNA_REPAIR_POST_DRT=1` — first-pass DRT is clean, the design
  finishes, and the remaining post-route antenna violations are **waived and
  documented** rather than repaired. Retry full repair on the next pin bump;
  `MAX_REPAIR_ANTENNAS_ITER_DRT` is the fallback middle ground if a bounded
  partial repair is ever wanted.
- **partition_o sky130hd — passes 2026-11 validation with the skip
  (2026-11-13)**: clean `_final`, route 0 DRC; first-pass DRT is only ~21 min
  wall (46 555 s CPU at 128 threads) — the prior 53 h was entirely the
  antenna-repair loop. Waived antenna violations (final `check_antennas`):
  **1946 nets / 2934 pins** (5317 GRT-phase antenna cells still inserted
  pre-DRT). QoR vs results.html baseline (79da6274): setup WS +0.44 ns
  (TNS 0), period_min core 18.54 ns / falcon 2.56 ns → Fmax 390 MHz (+2.7 %
  vs 0.38 GHz), logic cells 182 178 (−1.8 % vs 185 458; seq 39 208 ≈
  identical, bufinv 29 542 −10.3 %), util 23.5 %, power 185 mW (vs 310 mW —
  STA-2402 power-activity propagation did not converge, treat as
  non-comparable). Hold WS −0.246 ns / TNS −3.8 ns over 18 endpoints
  (library-hold / clock-gating checks; advisory per the 2026-11 gate
  policy). Pass.

#### partition_c: DRT stall at one macro corner on the 2026-11 pin (2026-11-26)
- **Symptom**: local build (2026-11-23 → 25) spent 44 h in detailed route; violations fell
  513K → 408 by iteration 40, then stayed at exactly 408 for 10 iterations (~1.5–3 h each).
  Stopped at iteration 50. Log, all DRC reports and `5_1_grt.odb` kept in
  `scratch/pc_sky_diag/` (local, gitignored).
- **Where**: all remaining violations (322 shorts + 86 spacing, met1–met4) in a 120 × 100 µm
  patch at the top-right corner of `cbuf_ram_bank13_ram1` (MX at 4692.57, 4533.6). That corner
  held most violations from iteration 10 on; every other area cleared.
- **Why**: the cdma shared buffer (48,073 cells, incl. the 16 `nv_ram_rws_16x64` FF arrays the
  2026-07 note above already flagged) placed itself as a ~2 mm blob **centred on**
  bank13_ram1 (centroid 5273, 5079), so its wires wrap that macro, funnelling through its
  top-right corner, where a met3 `w0_wd_in[16]` pin sits 4 µm from the corner. Not cell
  crowding (density 0.13–0.30 there) and not channel width (550 / 900 µm around it).
  Aggravated by GRT antenna repair: 5 rounds inserted 47,131 diodes (+20K jumpers), later
  rounds restacking on nets already repaired (up to 27 diodes on one shared-buffer net),
  120 of them in the hotspot. The 0.10 GRT layer adjustment (`pre_global_route.tcl`) had let
  GRT pass over the same macro-escape overflow that DRT then could not resolve.
- **Fix (trial)**: bank13_ram1 moved out of the grid into the free band above the top row
  (R90 at 6450.01, 10688.96, 64-pin S edge facing right into open space) so the shared
  buffer gets a solid region; `MAX_REPAIR_ANTENNAS_ITER_GRT` 5 → 2. If it closes, retry the
  GRT layer adjustment at the platform's 0.20.
- **First trial failed GRT-0116 (2026-11-26)**: all 40 overflows were bank13_ram1's own
  top-edge met3 nets. Rotated R90, that edge carries the macro's E-side met3 pins (0.3 × 0.9
  µm); their centres (y 11219.35) fell 0.05 µm inside a GCell (6.9 µm grid from 0) lying
  wholly under the macro's met1–met4 OBS, so they had capacity 0 on every layer. The grid
  macros never hit this because their edges straddle a GCell. Moved to y = 10692.32 (on the
  2.72 µm row grid; both horizontal edges now mid-GCell); left/right edges already straddle.
  A rotated or off-grid macro needs this GCell check on every pinned edge.
- **Second trial: route clean, final failed PSM-0069 on VDD (2026-11-26)**. Detailed
  route reached 0 DRC and the bank13_ram1 hotspot was gone. But R90 turns the macro's 97
  vertical met4 power straps horizontal, parallel to the horizontal met5 PDN straps, so
  they get no met4–met5 vias; VSS connected only by chance overlap. Rotation is out for
  this macro. It now sits unrotated (MX, 37-pin N edge down) in its own row: 550 µm
  hot channel above the top grid row, 200 µm to the core top. The die is explicit
  `0 0 11352.85 12179.73` (was util 25, 11352.85 square): +827 µm in y, +7.3 % die area.
  The grid itself is unchanged. Win the area back later with a smaller margin or a
  shared-buffer region constraint at the original site.
- **Third trial stalled in DRT; diagnosis (2026-11-27)**. Route sat at ~200 violations at
  iteration 38 (18.6 h), all at bank17_ram1's corners, on cdma shared-buffer nets. Comparing
  the placements (original, trial 2, trial 3): std-cell density near macro corners is the
  same in all three (≤0.24 in a 150 µm window, ≤0.59 in any 25 µm bin), so density is not
  the cause. What differs is whether the shared buffer (~48K cells, always a ~1.6 × 1.7 mm
  blob) surrounds a macro: the original run had 15,626 of its cells within 300 µm of
  bank13_ram1 on all 4 sides, trial 3 had 16,546 around bank17_ram1 on all 4 sides, and the
  clean trial 2 at most 8,846 on 3 sides. Its internal nets cannot cross a macro's met1–met4
  OBS, so they pile up at the corners. Growing the die moved the blob up ~1.5 mm onto
  bank17_ram1, so the taller die was reverted.
- **Fourth trial: back to trial 2 (square die, R90 in the top band) + VDD for the rotated
  macro**. Nudging cannot fix the PDN: pins repeat 10.88 µm per net (VDD 5.44 above VSS),
  met5 stripes 27.2 µm per net (13.6 apart), and 13.6 is not a multiple of 5.44, so one
  net always misses. pdngen's macro grid cannot either (halo > 2 µm overlaps rows,
  PDN-0008, and stripes within 2 µm are dropped as floating). `post_pdn.tcl`
  (`POST_PDN_TCL`) instead adds met5 VDD stripes on the 20 VDD straps that clear the core
  stripes by 1.6 µm, each reaching the nearest core met4 VDD stripe past both macro edges,
  with 900 M4M5 vias; `check_power_grid` passes on both nets on trial 2's database.
- **Fourth trial closed (2026-11-28, `eb835a3f`)**: `_final` + `_final_report`, 7.4 h
  wall (DRT 5.1 h, 18 GB peak). Detailed route 0 DRC; PSM-0040 "all shapes connected"
  on VDD and VSS, worst IR drop 0.62 mV. Placement reproduced trial 2 exactly (same
  residual antenna count, 4,621 nets / 6,208 pins, waived via
  `SKIP_ANTENNA_REPAIR_POST_DRT`). QoR at the 15 ns clock: Fmax 62.07 MHz (setup WS
  −1.11 ns, hold WS −0.45 ns, both advisory), power 288 mW, std-cell area 5.08 mm²,
  utilization 26.8 %.

#### partition_c: IO ports timed against the measured clock latency (2026-12-09)

- **2026-12-09 — partition_c: IO ports timed against the measured clock latency.** The
  2026-12-08 rebuild (NRP, `eb835a3f`) reached `_final` with setup WS **−1.11 ns** / TNS
  −79.4 ns at 15 ns and skew 2.77 ns; the worst setup path is register →
  `csc2csb_resp_pd[19]`, with the clock reaching registers 8.5–11.3 ns late, and
  `period_min` (16.11 ns) is that IO path. Hold WS −0.45 ns is reg2reg (`bank29_ram1_wr_data_d2`
  → the SRAM model's test register) and is not addressed here. New `pre_cts.tcl` opts into
  `designs/src/common/io_latency_shift.tcl` as on partition_c-gt2n (base delay 0.2 × period).
  Reruns from CTS.
  **Result (NRP, `9e714af`, 2026-12-09):** setup WS **+1.42 ns**, TNS 0 (was −1.11 ns);
  `period_min` 11.88 ns (84.2 MHz; was 16.11 ns, set by the IO path) at the 15 ns clock, so
  the clock can tighten to ~13.1 ns (period_min × 1.10). Hold WS −0.40 ns / TNS −16.8 ns, 153
  endpoints, all reg2reg into the SRAM model's `testInst_Data_reg` (unchanged by the shift).
  Skew 2.70 ns, power 286 mW. Measured shift: `IO_LATENCY_SHIFT clock nvdla_core_clk base 3: input capture 228 ports, 11.52..12.21; output launch 488 ports, 11.47..12.45`.

#### partition_p: hold margin for the −100 ps target (2026-12-13, `5b232d78`)

Hold degraded after routing to −206 ps. `HOLD_SLACK_MARGIN 0.3` (ns) makes the repair passes overshoot so the post-route hold lands inside the target. NRP `_final`: setup WS **+570 ps** (TNS 0), hold WS **−22 ps** (TNS −84 ps), Fmax 98.5 MHz, power 106.3 mW.

#### partition_o: hold margin for the −100 ps target (2026-12-13, `5b232d78`)

Hold degraded after routing to −246 ps. `HOLD_SLACK_MARGIN 0.3` (ns). NRP `_final`: setup WS **+542 ps** (TNS 0), hold WS **+100 ps** (TNS 0), Fmax 387.9 MHz, power 185.1 mW.

#### partition_c: hold margin sized to the GRT -> RCX swing (2026-12-15)

- NRP `_final` at 15 ns with `HOLD_SLACK_MARGIN 0.4` and the IO latency helper (`5b232d78`, published @ `c94d136`) misses hold: setup WS +1.36 ns (TNS 0), hold WS **−569 ps** (TNS −3.17 ns), period_min 12.13 ns (82 MHz), 286 mW. The previous run's −0.40 ns got worse.
- Worst hold path: `u_NV_NVDLA_cbuf/bank0_ram1_wr_data_d2[12]` -> `u_cbuf_ram_bank0_ram1/.../testInst_Data_reg_r0/Jreg_ff[12]` (RAM-wrapper data register behind a clock gate). Launch clock latency 10.80 ns, capture 12.41 ns.
- Repair did its job at global route: 747 hold buffers took the worst endpoint (the same RAM-wrapper register, −622 ps) to ≥ +0.40 ns, and the GRT report shows hold WS +0.286 ns. The routed result is 0.85 ns worse, and this ORFS has no post-route repair.
- Cause: the clock tree carries 11–12 ns of insertion delay on a 15 ns clock (2.8 ns setup skew; CTS splits the clock into ~30 gated subtrees, plus a 3.7 ns delay-buffer chain on the root for macro/register latency balancing). RCX extraction gives ~8 % less clock delay than the GRT estimate (source latency 12.14 -> 11.22 ns at the same sink), so a few percent of RC mismatch moves hold by most of a nanosecond.
- Margin 0.4 -> 1.0 ns. Setup has +0.89 ns at GRT, and hold repair does not accept setup violations. Shrinking the tree itself (CTS knobs around the gated subtrees) is the better fix, but at ~33 h per run, try it only if the margin misses.

#### partition_c: 1.0 ns hold margin and 10 um macro keepout (2026-12-17)

- **2026-12-17 — 1.0 ns hold margin closes timing; 4 route violations at macro edges; 10 um std-cell keepout added.** Full run on NRP (`30f77891`): the 11 h detailed route ended stuck at 4 violations (unchanged over its last 12 iterations) and `_final` failed PSM-0069 on one of them. A local `_final` with PSM switched off (not committed) measured the routed timing: setup WS **+749 ps**, hold WS **+7.7 ps**, both TNS 0 (hold was −569 ps at the 0.4 ns margin). All 4 violations sit on macro edges: met1 shorts (`bank22_ram0` Wdata[45]/[48]; `bank26_ram0` Wdata[0] vs buffer net `net68994`) and a met1 spacing at x ≈ 6123 um, the NW corner of bank22 and SW corner of bank26; and a met5 short of buffer net `net62899` to VSS at (5050, 2817) um on the top edge of `bank5_ram1`. A final-stage ECO hook was tried and abandoned: a plain incremental `detailed_route` resumes from the 4 markers and ends at the same 4; ripping up the 6 nets (with hand-made guides, or guides from `global_route -start/-end_incremental`) gives 0 violations but the marker-resume DRT (DRT-0627, "resuming from iteration 3") leaves the ripped nets unrouted, the net-dropping pattern in CLAUDE.md's antenna row. Fix: `post_macro_place.tcl` (`POST_MACRO_PLACE_TCL`) runs `cut_rows -halo_width_x 10 -halo_width_y 10`, so no std cell or hold buffer sits within 10 um of a macro (ORFS' `MACRO_ROWS_HALO_X/Y` is asap7-only; sky130hd's tapcell.tcl uses tapcell's default halo). Local floorplan: 4,172 rows cut by 65 macro shapes into 25,033; tapcells 1,316,960 -> 1,298,710. Reruns from floorplan.
- **2026-12-17 — passes with the macro keepout (`dd475629`).** NRP full run (4 CPU / 48Gi, ~14 h) reached `_final` with PSM on: setup WS **+952 ps**, hold WS **+286 ps**, both TNS 0, period_min 12.65 ns (79.1 MHz), 288.6 mW, die 128.9 mm², std-cell utilization 5.4 %. The detailed route converged and `design_is_routed` passed, so the 4 macro-edge violations are gone. Open: 8,097 max-slew and 659 max-cap violations, and the post-DRT antenna repair stays skipped (waived, as before).

#### partition_a: 2027Q1 toolchain result (2026-12-23, `516f08ed`)
- NRP `_final`, no config change: setup WS **+651.7 ps**, hold WS **−27.3 ps**, period_min **6.87 ns** (146 MHz) at the 7.61 ns clock, 32,806 logic cells (−8.4 % vs the 2026-06 35,825; no measurement at the 7.61 ns clock was recorded). Within the −100 ps target.

#### partition_m: 2027Q1 toolchain result (2026-12-23, `9aa81fd5`)
- NRP `_final`, no config change: setup WS **+1207.9 ps**, hold WS **+338.1 ps**, period_min **8.97 ns** (111 MHz) at the 10.18 ns clock, 10,698 logic cells (−2.9 % vs the 2026-06 11,022). Within the −100 ps target.

#### partition_p: 2027Q1 setup miss from CTS latency balancing (2026-12-23)
- NRP `_final` (`03fe981f`), no config change: **setup WS −582.2 ps** (TNS −0.58 ns, one endpoint), hold WS +172.7 ps, period_min 9.54 ns (105 MHz) at the 15 ns clock, 66,577 logic cells. The 2026-12-13 run had setup +570 ps.
- Worst path: `u_sdp/u_rdma/u_mrdma/u_eg/u_cmd/u_sfifo/spt_fifo_count[1]` -> `nvdla_core_clk_mgate/p_clkgate/qd$_DFF_N_`, a half-cycle path into a clock gate's negative-edge enable flop. The launching register is behind two clock gates; CTS latency balancing put a 2.3 ns delay-buffer chain (`delaybuf_101`–`105`) under the first gate (`nvdla_core_clk_slcg_0`), so it is clocked at 6.61 ns. The enable flop sits upstream of that chain and is clocked much earlier, so the half cycle (7.5 ns) runs out. `report_clock_min_period` does not see this path (period_min 9.54 ns).
- Fix: `CTS_ARGS` = the ORFS cts.tcl default (`-sink_clustering_enable -repair_clock_nets`) plus `-no_insertion_delay`, which turns off `balanceMacroRegisterLatencies`. Gated subtrees then keep their natural (shorter) latency; hold repair covers the extra skew.
- **Result (`82ad27fd`)**: setup WS **+1035.6 ps** (was −582.2), hold WS **+303.8 ps**, period_min 9.70 ns (103 MHz, −1.6 % vs 9.54 ns), 63,494 logic cells (−4.6 %). Within the −100 ps target; kept.

#### partition_o: 2027Q1 setup miss from CTS latency balancing (2026-12-24)
- NRP `_final` (`03fe981f`), no config change: **setup WS −122.9 ps** (falcon-clock group reports the same path), hold WS +137.6 ps, core period_min 19.24 ns at the 20 ns clock, falcon period_min 6.18 ns, 186,250 logic cells (+0.4 % vs the 2026-06 185,458).
- Worst path: `u_NV_NVDLA_mcif/u_read/u_eg/ro6_fifo0/ro_wr_busy_int` -> `u_NV_NVDLA_mcif/u_read/u_cq/nvdla_core_clk_rd_mgate_skid/p_clkgate/qd$_DFF_N_`, a half-cycle path into a clock gate's negative-edge enable flop. The launch clock runs through a 2.6 ns `delaybuf_458`–`463` chain at the root and a further 0.8 ns `delaybuf_8`–`11` chain before `ro6_fifo0`'s gate, so the register launches at 5.79 ns. Same mechanism as partition_p's 2027Q1 miss; `report_clock_min_period` does not see it.
- Fix: the partition_p `CTS_ARGS` (ORFS default plus `-no_insertion_delay`). Rerun from CTS.
- **Result (`25965e95`)**: setup WS **+88.3 ps** (was −122.9), hold WS **+205.5 ps**, core period_min **15.75 ns** (63.5 MHz, vs 19.24 ns with the balancer), falcon period_min 2.33 ns, 180,113 logic cells (−3.3 %), 171.9 mW, 3397 max-slew / 172 max-cap violations (advisory). Within the −100 ps target; kept. The 20 ns clock is now 1.27 × period_min: candidate to tighten to ~17.3 ns.

#### partition_c: 2027Q1 miss from CTS latency balancing (2026-12-31)
- NRP `_final` at 15 ns (detailed route ~23 h in 4 CPU / 48Gi; the final stage was OOMKilled at 48Gi and rerun at 1 CPU / 72Gi): **setup WS −7415.8 ps, hold WS −10669.7 ps**, period_min 22.42 ns (44.6 MHz; was 12.65 ns), 292,296 logic cells, 318.6 mW, 2,827 max-slew / 377 max-cap violations. The 2026-12-17 run passed at +952 / +286 ps.
- Clock skew is 14.45 ns: launch latency 8.66 ns, capture latency 23.11 ns on the `u_shared_buffer` flop RAMs. Their capture clocks run through long `delaybuf_*` chains (`clkdlybuf4s50` etc., 498 delay-buffer lines in the report) that `balanceMacroRegisterLatencies` inserted under the gated subtrees. Same mechanism as partition_p/o on this pin.
- Fix: `CTS_ARGS` = `-sink_clustering_enable -repair_clock_nets -no_insertion_delay`, as on partition_p/o. Reruns from CTS.
- **Rerun passes (`3b80df9e`, NRP, route in 4 CPU / 72Gi, ~30 GB used)**: setup WS **+377.7 ps**, hold WS **+754.2 ps** at 15 ns, period_min **14.62 ns** (68.4 MHz, −13.5 % vs 12.65 ns on the 2026-11 pin), clock skew 2.37 ns (was 14.45 ns), 259,165 logic cells, 288.8 mW (unchanged), 2,719 max-slew / 308 max-cap violations (advisory; 8,097 / 659 on 2026-12-17). Within the −100 ps target. The Fmax loss is flagged for the PPA pass.

#### 2027-01-01 — partition_p: die shrink, CORE_UTILIZATION 28 -> 34
- The 2027Q1 run reached 30.9 % instance utilization on a 6.056 mm² die with positive setup slack, so the core is oversized. Raised `CORE_UTILIZATION` 28 -> 34 (~18 % smaller core) and `PLACE_DENSITY` 0.20 -> 0.30: at util 34 the std cells need ~0.24 density over the non-macro area, above 0.20. Reruns from floorplan; back off if global route congests or setup falls below −100 ps.

### Known issues / open questions
- partition_c: 2,719 max-slew and 308 max-cap violations (2027Q1 run; 8,097 / 659 on 2026-12-17). period_min 14.62 ns is 13.5 % slower than the 2026-11 pin's 12.65 ns.
- partition_c / partition_o: post-DRT antenna repair skipped; residual antenna violations waived. Retry on each pin bump.

## gt2n

**Status**: all five partitions finish (GRT-parasitics reports; gt2n has no `_final_report`). partition_c passes at 2260 ps (2027-01-01: setup +94.9 ps, hold −22.7 ps, period_min 1831.0 ps) after missing at 1680 ps on the saved-route `_grt_report` (−370.0 ps, 2026-12-30).
**Last updated**: 2026-12-24 (`75f5bc9d`)

### Configuration
- All partitions: `SYNTH_HIERARCHICAL = 1`, `MAX_ROUTING_LAYER=M11`, `TNS_END_PERCENT=100`, `PRE_CTS_TCL = pre_cts.tcl` (clock wire RC; plus `io_latency_shift` on c/o/p)
- **partition_a** (no macros, FF-array SRAMs): `CORE_UTILIZATION=80`, `PLACE_DENSITY=0.88`, `MIN_CLK_ROUTING_LAYER=M4`, `HOLD_SLACK_MARGIN=20`, `SYNTH_MEMORY_MAX_BITS=8192` (4352-bit FF instance trips the ORFS default 4096 cap). Clock: 895 ps.
- **partition_c** (65 SRAM macro instances, 2 macro types: `64x256`/`11x128`): hand-placed 8×8 bank grid `MACRO_PLACEMENT_TCL = macro_placement.tcl`, `DIE_AREA="0 0 855.792 716.928"`, `CORE_AREA="1.008 1.008 854.784 715.808"`, `MIN_CLK_ROUTING_LAYER=M6`. Clock: 1680 ps (2026-12-24, 2027Q1 period_min 1525 ps × 1.10; was 1300).
- **partition_m** (no SRAM macros): `CORE_UTILIZATION=82`, `PLACE_DENSITY=0.87`, `MIN_CLK_ROUTING_LAYER=M4`, `HOLD_SLACK_MARGIN=5`. Clock: 660 ps.
- **partition_o** (17 SRAM macro instances, 8 macro types): `CORE_UTILIZATION=46`, `MIN_CLK_ROUTING_LAYER=M4`, `GLOBAL_PLACEMENT_ARGS="-routability_max_inflation_ratio 4 -routability_inflation_ratio_coef 5 -routability_max_density 0.6"`, `HOLD_SLACK_MARGIN=40`, `SKIP_ANTENNA_REPAIR_POST_DRT=1`; no RTLMP halo/channel knob. Multi-clock: `nvdla_core_clk` 2270 ps + `nvdla_falcon_clk` 2838 ps, tracked at the NVIDIA reference core:falcon ratio (1.25).
- **partition_p** (6 SRAM macro instances, 4 macro types): `CORE_UTILIZATION=65`, `PLACE_DENSITY=0.75`, `MIN_CLK_ROUTING_LAYER=M6`, `RTLMP_MIN_CHANNEL_SIZE="10 10"`, `HOLD_SLACK_MARGIN=50`. Clock: 1635 ps.

### Decisions

#### Platform and partition setup
- **2026-08-17 `b2098088` (initial port) — configuration and QoR then**: partition_a Fmax 1.12 GHz, die 4506 µm²; partition_c `MACRO_BLOCKAGE_HALO=0.5`, Fmax 673.54 MHz; partition_m Fmax 1.68 GHz, die 1334 µm²; partition_o `MACRO_PLACE_HALO="8 8"`, core Fmax 467.90 MHz / falcon 1736.15 MHz, die 54218 µm²; partition_p `CORE_UTILIZATION=45`, `MACRO_PLACE_HALO="5 5"`, `MACRO_BLOCKAGE_HALO=0.5`, Fmax 630.47 MHz, die 33257 µm².
- **2026-11-06 `1f836c9a`**: 2026-11 pin deprecates RTLMP halos — partition_c and partition_p drop `MACRO_BLOCKAGE_HALO`; `MACRO_PLACE_HALO` migrated to `RTLMP_MIN_CHANNEL_SIZE` (partition_o "16 16", partition_p "10 10").
- **2026-11-15 partition_o**: channel control moved to `RTLMP_ARGS` (`06e37fe5`), halos dropped (`1de163e5`), then `RTLMP_ARGS` dropped to test GPL routability inflation (`GLOBAL_PLACEMENT_ARGS`, `fd178a0b`) alone (`d7275be4`); no RTLMP channel knob since.
- **asap7 is not a reliable reference for gt2n targets**: gt2n's per-square sheet resistance is dramatically higher than asap7's even at layers with near-identical pitch — e.g. M4 (0.042µm gt2n vs 0.048µm asap7, only ~12.5% apart) is 3.506 Ω/□ on gt2n vs 0.433 Ω/□ on asap7, an 8.1x gap that pitch differences can't explain. This isn't a material story either — gt2n uses ruthenium at the lower layers specifically because it scales better than copper at nanoscale linewidths, so a real process should look relatively *better* here, not 8x worse. The more plausible explanation is that asap7, an older predictive/academic PDK, is simply optimistic on interconnect resistance relative to what a real advanced-node process delivers. Fmax/area achieved on asap7 for the same RTL should not be treated as a dependable target for gt2n.
- **FakeRAM cfg**: partitions c/o/p share `fakeram_gt2n.cfg` (14 SRAM macro configs).
- **partition_c**: uses a hand-placed 8×8 SRAM bank grid (`macro_placement.tcl`). `constraint.sdc` originally carried a fixed −1950 ps output delay and `pre_grt.tcl` a post-CTS +1950 ps input delay to model the clock-network latency boundary signals would see as one die; replaced 2026-12-05 by the measured IO-latency shift (see below). The internal reset synchronizer's async-reset false-paths in `constraint.sdc` match on `q`/`d0`, regs declared directly in NVDLA's `p_SSYNC2DO_C_PP.v` primitive, and error loudly if either net is missing.

#### partition_a: repair_clock_inverters SEGV strip (2026-11 pin)

First k8s run on the 2026-11 pin SEGV'd in CTS (Signal 11 right after
sourcing pre_cts.tcl): the known OpenROAD #12250 repair_clock_inverters
modnet crash, same as partition_p-asap7 / partition_a-nangate45. gt2n's
pre_cts.tcl predated the strip (it only set clock wire RC), so the strip
block was appended 2026-11-14; watch FLW-9902 for the stripped count.
Remove with the other strips once the pin passes the upstream fix.

#### 2026-12-05 / 2026-12-06: measured IO latency replaces hand-picked boundary delays
- **partition_c — IO timing moved to the measured clock-tree latency (2026-12-05).** The hand-picked ±1950 ps boundary delays over-shifted the outputs: the worst hold path is register->output, launched at 1334 ps of clock latency against a 1950 ps hold requirement (hold WS −496 ps at `de8c21f`), which is why hold repair could not converge. `constraint.sdc` now uses the plain 0.2 × period budget on both sides, `pre_grt.tcl` (the +1950 input override and the setup-only repair wrapper) is gone, and `pre_cts.tcl` calls the shared helper `designs/src/common/io_latency_shift.tcl`, which measures the latency from the tree CTS builds. Same intent as before (the partitions share one clock tree as one die), sized from the actual tree.
- **partition_o / partition_p**: several inter-partition boundary signals are zero-logic passthroughs of primary inputs with no on-chip source register in the standalone per-partition build, so the blanket `set_input_delay` under-budgets their true minimum arrival. Both partitions added scoped `-min` and matching `-max` overrides on those signals; removed 2026-12-05 in favour of the measured IO-latency shift (see below).
- **partition_o / partition_p — measured IO latency replaces the per-port hold patches (2026-12-05).** The scoped `-min/-max` input delays (partition_o 494/469 ps, partition_p 341/311 ps) were hand-picked stand-ins for the capture-side clock latency on passthrough inputs. Removed; `pre_cts.tcl` calls `designs/src/common/io_latency_shift.tcl`. Reruns from synthesis.
- **gt2n io_latency_shift measured one period too much (2026-12-05).** partition_p-gt2n's first run with the helper (e9022d3) failed setup by 534 ps at GRT (period_min 2169 ps vs 1635): every input got 2385 ps of delay. The helper read each register's clock-pin `arrival_max_rise`, which on NVDLA's gated clock branches includes the next edge's tag (2123 ps vs a real 446 ps on the same flop). Fixed in the helper: it reads `arrival_min_rise` and shifts each port by its own latency. Re-measured on partition_p's `4_cts.odb`: inputs 425–460 ps, outputs 424–447 ps (spread 35 ps); every IO path meets setup and hold, worst slack is reg-to-reg (−89 ps before CTS repair). partition_c/o/p (gt2n) rerun from CTS.
- **partition_p-gt2n closes on the corrected helper (2026-12-05, NRP, ec6550a):** reaches `_final` at 1635 ps; GRT-parasitics report setup WS +36.8 ps, hold WS +47.9 ps, TNS 0/0, Fmax 642 MHz (was 630 MHz with the hand-picked per-port delays). IO shift as measured on its `4_cts.odb`: inputs 425–460 ps, outputs 424–447 ps (per port in `4_cts.sdc`). 16-thread DRT needs >48Gi (72Gi pod).
- **partition_o-gt2n closes on the corrected helper (2026-12-06; CTS/GRT on NRP, DRT local, c7a12368):** 0 DRC; GRT-parasitics setup WS +117.1 ps, hold WS +34.2 ps, TNS 0/0 at 2270 ps (nvdla_core_clk Fmax 489 MHz). Detailed route 58 min locally.
- **partition_o-gt2n — 2027Q1 toolchain (2026-12-30, NRP, `29d75e50` checkout, no config change)**: `_final` on a 4 CPU / 96Gi pod (the full stage including DRT fit in 96Gi this time; 114 min). GRT-parasitics setup WS **+122.5 ps**, hold WS **+36.6 ps** at 2270 ps, period_min 675.4 ps, 329,484 logic cells. Within the −100 ps target. period_min is about 30 % of the clock, so the clock can tighten a lot in the PPA pass.
- **partition_c-gt2n on the corrected helper (2026-12-06, NRP, d00af7b):** reaches `_final` at 1300 ps. IO paths now meet (was hold −496 ps with the hand-picked −1950 ps output delay). Residuals are clock-tree, not IO (GRT report): setup WS/TNS −95.6 ps on one clock-gating check (csc `u_slcg_op_1` negedge enable flop clocked 191 ps after the gating cell; reg-to-reg period_min 1293 ps, 773 MHz) and hold WS −54.7 / TNS −70.4 ps on 2 cbuf reg-to-reg endpoints (174 ps launch/capture skew vs a 124 ps data path; hold repair left them). Open: try HOLD_SLACK_MARGIN or a clock-gate-aware CTS setting on the next rerun.

#### partition_p: utilization 45 -> 60 (2026-12-18)

partitions a and m close on gt2n at 80-82 % utilization; partition_p sat at 45 (26Q4: setup +36.8 ps, hold +47.9 ps, GRT report). Raised to 60 as the first step; 6 macros, RTLMP channel 10 10 kept. Reruns from floorplan on NRP.

NRP `_final` at 60 (`51262ba2`): die 33239 -> 25014 µm² (−25 %), GRT-report setup WS **+209.3 ps**, hold WS +49.4 ps, Fmax 701 MHz (was 640), power 23.1 mW. Setup improved because the macros sit closer to the logic. Next step 75 with `PLACE_DENSITY` 0.82 (partitions a/m pattern: density ~7 points above util).

Utilization 75 (`9c66e24b`) failed at floorplan: `MPL-0065 The movable cells do not fit in the macro placement area` (14631 µm² of synthesized cell area, with RTLMP 10 µm channels around 6 macros). Next step 68 with density 0.75.

NRP `_final` at 68 (`5600940d`): die 22 107 µm² (−33 % vs 26Q4's 33 239), GRT-report setup WS **+233.2 ps**, hold WS +43.0 ps, Fmax 883.9 MHz, power 22.0 mW. Within the −100 ps target; 68 is the committed setting (75 does not floorplan).

- **partition_c — before the measured IO shift (pre-2026-12-05)**: 75 setup violations (WNS −184.68 ps) and 2497 hold violations (WNS −529.52 ps) at the 1300 ps target; incremental hold repair at global routing did not converge within ~18 h (setup-only repair was used). Superseded by the 2026-12-06 run above.
- **partition_o gt2n — closed locally; DRT needs ~150 GB (2026-11-21)**:
  with the antenna skip (`7f754e4a`) the route no longer diverges, but
  full-M11-stack DRT peaks 149.6 GB at ~44 threads — 24/48/96 Gi NRP
  pods all OOMed (worker memory scales with thread count; the 4-thread
  pods expressed the same appetite slowly). Local close on donut:
  first-pass DRT **0 violations in 76 min wall** (45 CPU-h), GRT-fidelity
  timing (STA-1670 keeps gt2n at `_grt_report`) setup WS +121.8 ps /
  TNS 0, hold WS +11.5 ps, Fmax 1.171 GHz. Design moved to the
  local-build list; `MAX_ROUTING_LAYER M9` (BSPDN frees the top layers)
  is the untested lever if a k8s path is ever wanted.

#### partition_m: 2027Q1 toolchain result (2026-12-23, `2f5c84eb`)
- NRP `_grt_report` on bazel-orfs e6f9b6c6 / OpenROAD 19d21ae0 / yosys 0.72, no config change: setup WS **+93.3 ps**, hold WS **+5.5 ps**, period_min **566.7 ps** (1.765 GHz, +5 % vs the initial port's 1.68 GHz; no later measurement was recorded), 28,996 logic cells. Within the −100 ps target.

#### partition_p: 2027Q1 MPL-0048 at util 68 (2026-12-23)
- The 2027Q1 RTLMP rejects util 68 at floorplan: `MPL-0007` virtual utilization 1.01 (std cells at the placer's 0.75 target 6,255.8 µm² + macros with halos 15,532.2 µm² exceed the core), then `MPL-0048` infeasible. Util 68 -> 65 (~4.6 % more core area); `PLACE_DENSITY` 0.75 kept. Rerun in the queue.
- **Util 65 result (NRP, `516f08ed`)**: GRT-report setup WS **+249.6 ps**, hold WS **+39.0 ps**, period_min 1385.4 ps, die 23,112 µm² (+4.5 % vs 22,107 at util 68; still −30 % vs 26Q4's 33,239), 138,985 logic cells, power 27.3 mW. Within the −100 ps target.
- **`_final` reached (2026-12-29, NRP, `29d75e50` checkout, same config)**: route and final completed after the resume; GRT-report QoR unchanged (setup WS +249.6 ps, hold WS +39.0 ps, 138,985 logic cells).

### Known issues / open questions
- **partition_c**: residual clock-tree violations — setup −95.6 ps on one clock-gating check, hold −54.7 ps on 2 cbuf reg-to-reg endpoints (2026-12-06); try `HOLD_SLACK_MARGIN` or a clock-gate-aware CTS setting on the next rerun.
- **partition_o**: full-M11 DRT peaks ~150 GB, so it stays a local build; post-DRT antenna repair skipped (residual violations waived).
- **partition_c: 2027Q1 toolchain setup miss, clock 1300 -> 1680 ps (2026-12-24).** NRP `_final` (`dc791d6e`, no config change; first gt2n partition_c run without the modnet strip): GRT-parasitics **setup WS −225.2 ps**, hold WS −65.8 ps, period_min **1525.2 ps** (655.7 MHz), 364,780 logic cells. CTS latency balancing inserted 224 delay buffers; IO shift base 260 ps, inputs 1192–1387 ps, outputs 1191–1374 ps. Worst setup is reg2reg, not clock: `u_NV_NVDLA_cdma/u_wt.u_8atmm_fifo.atmm8_rd_pvld` -> `u_wt.u_fifo` 128x6 FF-RAM read register, ~1.5 ns of logic with launch/capture clocks within 15 ps of each other (1249.6 vs 1234.6 ps). Clock to period_min × 1.10 = 1680 ps (freq-push rule); IO delays follow the period. Full rerun.
- **partition_c 1680 ps result (2026-12-30, NRP, `29d75e50` checkout)**: `_grt_report` setup WS **−370.0 ps**, hold WS −9.5 ps, period_min 2050.0 ps, 356,321 logic cells. Worse than the 1300 ps run, so it was checked locally before touching the clock:
  - Worst path `u_NV_NVDLA_csc/u_regfile.req_pd[5]` -> `csc2csb_resp_pd[19]`: an `and2_x1` drives net `u_NV_NVDLA_csc/_14602_` (85 loads in a 36 x 34 µm box) with 873 ps of wire delay and 1063 ps slew at the far load. Its saved guides are almost all on M1-M3 (437-622 Ω/µm on gt2n).
  - The GRT stage itself did not see it: post-GRT `repair_timing` ended at WNS −51 ps and the final `vt_swap reroute` pass logged `RSZ-0098 No setup violations found`; antenna repair changed nothing after that.
  - Same `5_1_grt.odb`, same libs/SDC/`setRC.tcl`: `estimate_parasitics -global_routing` on the guides loaded from the ODB gives worst slack −369.96 ps (matches the report). `pin_access` + `global_route -use_cugr` rerun in the same session, then `estimate_parasitics -global_routing`, gives worst slack **+60.88 ps**; the csc path is +1049.5 ps and the net's wire cap drops 0.018 -> 0.014 pF.
  - So the −370 ps is a measurement artifact of rebuilding routes from saved guides in a new session, not the layout. The real setup slack at 1680 ps is about +61 ps (hold not re-measured on the fresh route). Clock stays at 1680 ps. See the CLAUDE.md bug row; every gt2n `_grt_report` uses the same reload.
- **gt2n pass/fail rule (2026-12-31, decision)**: the saved-route `_grt_report` is the yardstick for gt2n, as before. A fresh CUGR re-route of the same ODB moves slack by up to ±430 ps either way (12 pairs checked; partition_c −370 -> +61 setup, floonoc hold −67.5 -> −125.8, ternip setup +3.3 -> −122.8); those numbers are informational only.
- **partition_c: clock 1680 -> 2260 ps (2026-12-31)**: the saved-route report gives period_min 2050.0 ps at 1680 ps, so the clock follows the period_min x 1.10 rule. Fmax by that report drops from 655.7 MHz (1525.2 ps, 2026-12-24) to ~488 MHz (2050 ps), a −26 % regression flagged here; the layout itself measured +61 ps at 1680 ps on a fresh route.
- **partition_c at 2260 ps: passes (2027-01-01, NRP `811573c9`)**: saved-route `_grt_report` setup WS **+94.9 ps**, hold WS **−22.7 ps**, period_min **1831.0 ps** (546.2 MHz), 353,816 logic cells, 64.6 mW, 0 max-slew / 0 max-cap. Meets the −100 ps target. Against the 1525.2 ps period_min of 2026-12-24, Fmax is −16.7 % (flagged); revisit the clock with dgaddy's gt2n RCX deck next release.
- **partition_a**: `repair_clock_inverters` modnet strip removed 2026-12-23 (OpenROAD#12250 fixed in the 2027Q1 pin). Measured 2026-12-24 (NRP `75f5bc9d`, the job cloned after the removal, so the real `repair_clock_inverters` ran without crashing): GRT-parasitics setup WS **+54.6 ps**, hold WS **+20.0 ps**, period_min **840.4 ps** (1.19 GHz vs 1.12 GHz at the 2026-08 port) at the 895 ps clock, 94,286 logic cells. Meets the −100 ps target.
