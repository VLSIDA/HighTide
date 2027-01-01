# bp_processor Design Decisions

Per-platform notes for Black-Parrot, an open-source RISC-V multicore from the BSG group at UW.

| Variant | Description |
|---|---|
| `bp_uno` | Single-core BP (`e_bp_unicore_cfg`) — minimal config for first-bring-up. |
| `bp_quad` | Four-core multicore (`e_bp_multicore_4_cfg`) — exercises the on-chip mesh + LLC + coherency. |

FakeRAM macros live at `designs/<platform>/bp_processor/sram/{lef,lib}/`. The wrapper `designs/<platform>/bp_processor/macros.v` swaps `bsg_mem_*_synth` instances for hard macros above a 1024-bit threshold and lets the rest synthesize as FF arrays.

## Hermetic RTL sourcing (2026-07)

The RTL is sourced hermetically by Bazel — no `dev/repo` submodule, no committed `release/repo` vendored tree, no `dev/setup.sh` flist parse:

- **Three pinned `http_archive`s** replace the ~500K-line vendored `release/repo` copy: `@bp_processor_src` (BlackParrot `05ef10db`) + its two vendored submodules `@bp_basejump_stl_src` (`b7788905`) and `@bp_hardfloat_src` (`5b7d5fe2`). `bedrock` is **not** fetched — its only `flist.vcs` hits are BP-own `bp_*bedrock*.sv` files (in `@bp_processor_src`), not the `external/bedrock` submodule. The three share one injected build file (`bp_dep.BUILD.bazel`).
- **`srcs.bzl`** carries the curated `bp_top/flist.vcs` subset (285 files → `VERILOG_FILES`) mapped to archive labels, plus `BP_INCLUDE_DIRS_STR` (14 include dirs → `external/+_repo_rules+...`). `bsg_mem_*_synth` are dropped (macros.v FakeRAM wrappers); `stubs.v` carries the small FF memories bsg_fakeram can't size.
- `:rtl_data` stages the full archive HDL trees into the synth sandbox (`stage_data`) for `` `include `` resolution; yosys-slang reads the SystemVerilog directly (`SYNTH_HDL_FRONTEND=slang`).

**Verification**: `:rtl` builds and bp_uno-asap7 elaborates + synthesizes clean through yosys-slang (all FakeRAM macros resolved); the **asap7 `_final` netlist matches the `results.html` baseline exactly on logic** — seq **39641** identical, comb within 0.06 %, die/core/util/macros/ios identical — with P&R within tool noise (bufinv +2.1 %, WNS −510 → **+145 ps** better, Fmax +25 %). Removed the submodule, `setup.sh`, `release/repo`, and `release_srcs.bzl`; kept `dev/gen_macros_v.py` / `dev/patch_mem.py`, the `dev/generated/fakeram_*.cfg` + `sram/` macros, and the sky130hd macro-grid.

## FakeRAM regeneration (2026-05-13)

- **Generator**: `bsg_fakeram` (VLSIDA fork @ `asap7-area-calib-v2`, with `write_granularity: 1` enabled for per-bit write masks). Run via `tools/regenerate_sram.sh bp_processor <platform>`.
- **Cfg**: `designs/src/bp_processor/dev/generated/fakeram_{asap7,nangate45,sky130hd}.cfg` — 6 macros each, `1rw + per-bit wmask`.
- **Macros.v generator**: `designs/src/bp_processor/dev/gen_macros_v.py` produces `designs/{asap7,nangate45,sky130hd}/bp_processor/macros.v` with bsg_fakeram's port-index pin names (`rw0_clk`, `rw0_ce_in`, `rw0_we_in`, `rw0_wmask_in`, `rw0_addr_in`, `rw0_wd_in`, `rw0_rd_out`).
- **Prior generator**: in-repo `designs/src/bp_processor/dev/gen_fakeram.py` (area_per_bit heuristic + macros.v emission, now deleted).

### Macro vs FF fallback

The original 8-size LARGE_CONFIGS list shrinks to 6; two sizes become FF arrays via the `else begin : nz` branch of `macros.v`:

| (D, W) | Bits | Status | Reason |
|---|---:|---|---|
| 512x64 | 32 768 | macro | |
| 64x184 | 11 776 | macro | |
| 512x8 | 4 096 | macro | |
| 64x50 | 3 200 | macro | |
| **32x66** | 2 112 | **FF** | depth-32 fails CACTI on nangate45 (the +8-bit retry can't recover) |
| 32x48 | 1 536 | macro | |
| **8x174** | 1 392 | **FF** | depth-8 fails CACTI on nangate45 |
| 128x8 | 1 024 | macro | |

Per-bit write masking is necessary for the `bsg_mem_1rw_sync_mask_write_bit_synth` flavour — bp_processor passes `w_mask_i[width_p-1:0]` straight through to `rw0_wmask_in`. The bsg_fakeram fork patch (`write_granularity: 1`) is what makes that legal LEF/LIB/.v emission.

## 2026-07 re-validation (bazel-orfs 6c1bbca / OpenROAD b65c274c) — bp_uno

All three platforms **PASS** on the newer pin (built locally; the batch initially failed with a
wrong Bazel target — the macro names targets `bp_processor_gallery`, from `top="bp_processor"`,
not `bp_uno_gallery`). Unlike cnn/litepci, bp_uno's reg2reg is met, so the new resizer's
post-GRT repair converges normally — no `SKIP_INCREMENTAL_REPAIR` needed here beyond the
existing config.

## 2026-11 toolchain upgrade (OpenROAD 687848dd): family-wide repair_clock_inverters strip hoist (2026-11-14)

asap7 bp_uno then crashed at the identical site (Signal 11 after setRC =
repair_clock_inverters), 2-for-2 across platforms, so the strip was
hoisted to a shared designs/src/bp_processor/pre_cts.tcl referenced by
all bp_uno and bp_quad BUILDs (the nangate45 per-design copy from
earlier today was replaced by the shared reference). Rationale: the bp
netlist family shares its clock-inverter structure, each un-stripped
CTS costs a multi-hour run, and a strip on an unaffected netlist is a
no-op (FLW-9902 = 0).

## bp_uno asap7 / nangate45: utilization-driven dies (2026-12-18)

Both still ran the fixed dies sized for the pre-rebind 560-macro netlist:
asap7 900 x 900 um at 22.5 % utilization, nangate45 3500 x 3500 um at 9.1 %
(26Q4 rows). The nangate45 die's tuning history (MPL-0040 at util 35/25,
MPL-0065 at a 2500 um die, PDN-0179 at halo 6) was all on 560 macros; the
netlist now has 22. Re-applied the 2026-11-17 experiment configs (7248a4be,
411f83f8), which 72c5cfa4 reverted untested so the upgrade validation could
finish first:

Both rerun from floorplan on NRP.

## 2027Q1 toolchain: repair_clock_inverters strip removed (2026-12-23)

The family-wide modnet strip (`designs/src/bp_processor/pre_cts.tcl`, hoisted 2026-11-14) worked around the `repair_clock_inverters` SEGV ([OpenROAD#12250](https://github.com/The-OpenROAD-Project/OpenROAD/issues/12250)). Its fix, PR#12267, is in the 2027Q1 OpenROAD pin 19d21ae0, and removing the same strip from NVDLA partition_p-asap7 left QoR bit-identical (`45d72828`). The shared file is deleted, `PRE_CTS_TCL` is dropped from bp_uno (all platforms) and bp_quad-nangate45, and bp_quad-asap7's own `pre_cts.tcl` keeps only the IO latency shift. These designs rerun from CTS in the 2027Q1 validation.

## asap7

**Status**: bp_uno finishing, within the −100 ps target (asap7 2027Q1, 2026-12-24: setup WS +17.1 ps, hold WS +6.0 ps); bp_quad finishing at 6000 ps but missing the target (setup WS −311.4 ps / hold WS −165.8 ps, `e7943dea`), GRT-only slack-margin rerun queued (2026-12-16).

### Configuration

- All variants: `BP_COMMON_ARGS` (`designs/src/bp_processor/defs.bzl`).
- bp_uno: `CORE_UTILIZATION` 40, `CORE_ASPECT_RATIO` 1, `PLACE_PINS_ARGS` `-min_distance 20 -min_distance_in_tracks`, `RTLMP_MIN_CHANNEL_SIZE` `12 12`, `PLACE_DENSITY_LB_ADDON` 0.10, `SKIP_INCREMENTAL_REPAIR` 1. Clock 3333 ps.
- bp_quad: `VERILOG_TOP_PARAMS` `bp_params_p 11`, `DIE_AREA` `0 0 3000 3000`, `CORE_AREA` `10 10 2990 2990`, `PLACE_PINS_ARGS` `-min_distance 30 -min_distance_in_tracks`, `PLACE_DENSITY_LB_ADDON` 0.10, `SETUP_MOVE_SEQUENCE` `unbuffer,sizeup,swap,buffer,clone`; own `pre_cts.tcl` (IO latency shift), `pre_global_route.tcl` (slack margins), `io.tcl`. Clock 6000 ps.

### Decisions

#### 2026-06 toolchain upgrade (bazel-orfs 553c1c3 / OpenROAD 299f3015 / yosys 0.64) — bp_uno

- **asap7**: **flagged regression.** WNS +78 → −459 ps (Fmax 0.31 → 0.26, −16 %), 452 k cells
  (−2 %). Re-enabling repair (removing `SKIP_INCREMENTAL_REPAIR`) was tried and converged
  without the old hang, but gave the same −467 ps — the slowdown is netlist/placement-bound
  on the new RTLMP/router, not repair-fixable (same class as cnn-asap7). Original config
  (skip kept) restored; not recoverable via flow knobs without RTL/SDC changes.

#### 2026-07 re-validation (bazel-orfs 6c1bbca / OpenROAD b65c274c) — bp_uno

- **asap7**: 451 474 logic cells (−0.1 %), WNS **−510 ps** (baseline was already −459; the small
  negative is the same netlist/placement-bound path noted for the 553c1c3 pin), Fmax 0.260 GHz
  (+0.1 %), power 271 mW.

#### 2026-12-09 — bp_quad: IO ports timed against the measured clock latency

The 2026-12-08 rebuild (NRP, `b88b81b9`) reached `_final` with setup WS **−2729.6 ps** /
TNS −13.6 µs and hold WS −2510.5 ps at the 3333 ps clock. Both worst paths are IO paths:
register → `dma_data_o[904]` (setup; the launching register sits behind ~3–3.6 ns of
clock-tree insertion delay that the output port, timed against an ideal clock, does not
see) and `mem_rev_header_i[3]` → register (hold, the mirror image). `period_min`
(6062.6 ps) is the same IO path, so it hides the reg2reg floor. bp_quad now has its own
`pre_cts.tcl`: it sources the shared `designs/src/bp_processor/pre_cts.tcl` (modnet strip)
and opts into `designs/src/common/io_latency_shift.tcl` (base delay = `clk_io_pct` 0.2).
bp_uno keeps the shared file unchanged, so its cached results stand. Reruns from CTS.
Expect the reg2reg path to remain: both repair passes are skipped here (structural memory
path, see BUILD), so the next step after this run is the clock, at `period_min` × 1.10.
`constraint.sdc` and `io.tcl` are still CRLF; convert them on the next full rerun.

**Result (2026-12-10, NRP, `9e714af3`)**: `_final` with setup WS **−3682.8 ps** (worse),
hold WS −152.9 ps, period_min 7015.8 ps. The shift worked on the register-facing ports,
but the worst path is now the combinational feedthrough `my_did_i[0]` →
`mem_rev_data_o[10]`: the helper moved the input by its registers' latency (667 + 3787 ps)
and left the output at the base 667 ps because no register launches it, so the feedthrough
lost the whole latency. The reg2reg floor is now visible: worst reg2reg setup −1571.9 ps
(icache `tv_stage_reg` → `data_mems[3]` fakeram), a 4905 ps floor at the 3333 ps clock.

**Next run (2026-12-10)**: `designs/src/common/io_latency_shift_ft.tcl` (new opt-in add-on)
shifts each register-less output by the largest latency among the inputs that feed it, so the
two shifts cancel on feedthroughs; clock 3333 → **5400 ps** (reg2reg floor × 1.10); the
CRLF `constraint.sdc` / `io.tcl` converted to LF since this reruns from synthesis anyway.

**Result of the 5400 ps run (2026-12-11, NRP, `f7d017bd`)**: setup WS −2787 ps, period_min
8187 ps. The add-on did nothing: in-flow the timing graph after CTS was stale (see the
"Stale timing graph after CTS" note in `io_latency_shift_ft.tcl`), and the one feedthrough
output that mattered, `mem_rev_data_o[22]`, is also launched by router registers, so the
add-on skipped it as register-launched.

**Fix and result (2026-12-12, NRP, `c57d8542`)**: the add-on now calls
`sta::network_changed_non_sdc` after CTS and shifts mixed outputs (registers + feedthrough
inputs) to the larger of the two latencies. CTS log: `IO_LATENCY_SHIFT clock CLK base 1080:
input capture 1449 ports, 3697..4240; output launch 1617 ports, 3704..4077`;
`feedthrough outputs: 258 ports, 3739..3739` (e.g. `mem_rev_data_o[22] 3739 (registers 3705)`).
`_final` at 5400 ps:

| metric | `f7d017bd` | `c57d8542` |
|---|---|---|
| setup WS | −2787.4 ps | **−476.7 ps** |
| setup TNS | −335.3 ns | −4.8 ns |
| hold WS | −216.3 ps | −215.3 ps |
| period_min / Fmax | 8187 ps / 122 MHz | **5448 ps / 183.6 MHz** |
| power | 356.7 mW | 356.7 mW |

period_min is within 0.9 % of the 5400 ps target, so the clock is converged. The worst
setup path is now `my_did_i[2]` → an early-clocked gearbox FIFO register: each input
gets one shift (the latest capture latency of its registers), which is pessimistic for
its earlier-clocked sinks. Worst reg2reg setup is −59 ps (`tv_stage_reg` →
`catchup_reservation_reg`). Hold WS −215 ps is reg2reg (cache `data_tl_r` → `data_v_r`)
and unchanged from before the IO work; both repair passes stay skipped (see BUILD).
Closed at 5400 ps; moving on.

**−100 ps target, 6000 ps run (2026-12-14, NRP, `e60cbd6`)**: clock 5400 -> 6000 ps
(reg2reg floor x 1.10) and CTS repair re-enabled with `split_load` dropped. `_final`: setup WS
**−317.5 ps** (TNS −64.2 ns), hold WS **−197.4 ps** (TNS −132.8 ns), period_min 5808.5 ps
(172 MHz), power 318.7 mW. Misses the target on both. CTS repair worked: 1398 setup and 703 hold
violators repaired, hold ended at +0.008 ns (2766 hold buffers, 50 min). The misses all come after
global routing, where repair is still skipped: worst setup is `my_did_i[1]` into a gearbox FIFO
register (−317 ps), worst reg2reg `tv_stage_reg` -> `catchup_reservation_reg` (−276 ps), worst hold
a cache `addr_tl_r` register into a `fakeram_128x256` address pin (−197 ps).

**Next run (2026-12-15)**: `SKIP_INCREMENTAL_REPAIR` removed. The non-convergence it worked around
was a −4.9 ns reg2reg path at the 3333 ps clock; the post-GRT violations are now ~−300 ps.
GRT-stage knob, so synth/place/CTS stay cached.

**Post-GRT repair result (2026-12-16, `e7943dea`)**: still misses: setup WS **−311.4 ps** (TNS
−71.0 ns), hold WS **−165.8 ps** (TNS −133.6 ns), period_min 5810 ps, 319 mW. Setup skew
666 ps. The GRT log shows the stage ended clean: `repair_timing` found no setup violations,
closed 38 hold endpoints with 60 buffers (`RSZ-0032`), and FLW-0009 reported slack 0.000. So
the whole miss appears between global-route parasitics and the routed RCX result. That is the
same swing partition_c-sky130hd showed (NVDLA DECISIONS.md), here on a ~3 ns clock tree (the
worst hold path launches at 2955 ps clock arrival and captures at 3266 ps). Worst paths:
setup `my_did_i[1]` -> gearbox FIFO register (−311 ps), reg2reg `tv_stage_reg` ->
`catchup_reservation_reg` (−293 ps), hold `sbuf/q0/el1_snoop_o[3]` -> `fakeram_128x256`
`rw0_wmask_in[23]` (−166 ps, 50 ps library hold time).

**Next run**: `SETUP_SLACK_MARGIN 350` / `HOLD_SLACK_MARGIN 250` (ps), sized just above the
measured swing, so CTS and GRT repair leave that much slack for detailed routing to eat.
CTS-stage knobs, so synth/place stay cached. Risk: the hold margin raises the hold-buffer
count; snitch_cluster-gt2n hit the `RSZ-0060` buffer cap at a 150 ps margin, but bp_quad's CTS
hold repair needed only 2766 buffers at margin 0.

**2026-12-16 — margin run failed in CTS; margins moved to a GRT-only hook.** `SETUP_SLACK_MARGIN`/`HOLD_SLACK_MARGIN` are scoped to floorplan, CTS and GRT in ORFS `variables.yaml`, so as BUILD arguments (1524b9ca) they invalidated the flow from floorplan. On NRP the floorplan and placement reran, then the CTS stage ran 14 h 52 min (peak 60 GB of the 128 Gi pod) and failed with exit 2; its stdout (6.1 MB) exceeded Bazel's display cap and the failed action left no log, so the error itself is not recorded (most likely the 350/250 ps margin-driven CTS repair on 4.2M instances: RSZ-0060 hold-buffer cap or ODB-1200). The automatic retry pod died in 1 min on an apt mirror failure (`curl: command not found`). Now the margins are set in `pre_global_route.tcl` (`PRE_GLOBAL_ROUTE_TCL`), which reaches only the post-GRT `repair_timing`; `bp_processor_cts` is a cache hit again (checked locally), so the requeued job reruns GRT only.

#### 2026-12-18 — bp_uno: utilization-driven die

- asap7: `CORE_UTILIZATION` 40, aspect 1, RTLMP channel 12 12 kept.

##### bp_uno-asap7 result (NRP, 2026-12-18)

`_final` on the utilization-40 die: 653 x 653 µm (0.427 mm²) vs 0.81 mm²
(−47 %), utilization 40.5 % (std cells 16.3 %). Setup WS −29.3 ps (was
+17.3), hold WS +2.4 ps, Fmax 302.7 MHz (was 310), power 61.5 mW (was 64.2).
Within the −100 ps target.

##### bp_uno-asap7: 2027Q1 toolchain (2026-12-24, `03fe981f`)

NRP `_final` on bazel-orfs e6f9b6c6 / OpenROAD 19d21ae0 / yosys 0.72, the
first run without the `repair_clock_inverters` modnet strip (`1b8d1c1b`):
setup WS **+17.1 ps**, hold WS **+6.0 ps**, period_min **3242.8 ps**
(308.4 MHz, +1.9 % vs 302.7 MHz) at the 3333 ps clock, 406,993 logic cells.
Within the −100 ps target; strip removal kept.

#### 2027-01-01 — bp_quad: IR-drop analysis re-enabled

- The PSM COLAMD fix (OpenROAD PR#12363) is in the 2027Q1 pin, so the empty `PWR_NETS_VOLTAGES`/`GND_NETS_VOLTAGES` skip is removed. Final-stage-scoped: the in-flight GRT job is unaffected and the full job picks it up. If the final stage runs out of memory in the 128Gi pod, rerun final-only with more memory.

### Known issues / open questions

- **bp_quad misses the −100 ps target** at 6000 ps: setup WS −311.4 ps / hold WS −165.8 ps
  (2026-12-16, `e7943dea`). GRT ends clean, so the miss is the global-route → routed-RCX
  parasitic swing; the GRT-only `SETUP_SLACK_MARGIN 350` / `HOLD_SLACK_MARGIN 250` rerun via
  `pre_global_route.tcl` is queued, result not yet recorded.

## nangate45

**Status**: bp_uno finishing, within the −100 ps target (2027Q1, 2026-12-23: setup WS +331.2 ps, hold WS +26.9 ps, Fmax 201.7 MHz, −5.8 %); bp_quad finishing within the −100 ps target on the 2027Q1 toolchain (2026-12-31, `574ac89c`: setup WS 0, hold WS −19.5 ps at 9.0 ns, period_min 6.00 ns, 166.6 MHz) after a hold false path from the CLINT divided-clock flop.

### Configuration

- All variants: `BP_COMMON_ARGS` (`designs/src/bp_processor/defs.bzl`).
- bp_uno: `CORE_UTILIZATION` 35, `CORE_ASPECT_RATIO` 1, `RTLMP_MIN_CHANNEL_SIZE` `50 50`, `PLACE_PINS_ARGS` `-min_distance 10 -min_distance_in_tracks`, `PLACE_DENSITY_LB_ADDON` 0.10. Clock 5.29 ns.
- bp_quad: `VERILOG_TOP_PARAMS` `bp_params_p 11`, `DIE_AREA` `0 0 5000 5000`, `CORE_AREA` `10 10 4990 4990`, `PLACE_DENSITY_LB_ADDON` 0.10, `PLACE_PINS_ARGS` `-min_distance 20 -min_distance_in_tracks`, `SKIP_CTS_REPAIR_TIMING` 1, `SKIP_INCREMENTAL_REPAIR` 1. Clock 9.0 ns.

### Decisions

#### 2026-06 toolchain upgrade (bazel-orfs 553c1c3 / OpenROAD 299f3015 / yosys 0.64) — bp_uno

- **nangate45**: clean pass, no change — WNS +1963 → **+1943 ps**, util 15.9 %, 439 607 logic
  cells (≈ baseline 439 722), Fmax 0.19 → 0.20 GHz. Workarounds kept.

#### 2026-07 re-validation (bazel-orfs 6c1bbca / OpenROAD b65c274c) — bp_uno

- **nangate45**: 442 511 logic cells (+0.7 %), WNS **+576 ps** (met; base +1943), Fmax 0.212 GHz
  (+6.1 %), power 523 mW.

#### 2026-11-14 — bp_uno: repair_clock_inverters SEGV strip (2026-11 toolchain upgrade, OpenROAD 687848dd)

First bp_uno-nangate45 CTS on the 2026-11 pin SEGV'd (Signal 11 right
after setRC, i.e. in repair_clock_inverters) — the known OpenROAD #12250
modnet crash. Added the standard PRE_CTS_TCL modnet strip (pre_cts.tcl,
same block as the NVDLA partitions; watch FLW-9902 for the stripped
count). Per-design on nangate45 only; asap7/sky130hd/gt2n bp_uno get the
strip if and when they show the same crash. Remove the strips once the
pin passes the upstream fix (PR #12251).

#### 2026-12-15 — bp_quad: −100 ps slack target

- The earlier run missed hold by −4.43 ns on a spurious gated-clock path through the CLINT timer clock mux. `7039425f` false-paths the mux select and `rt_clk_i` (both platforms' SDCs).
- NRP `_final` at the 9.0 ns clock (`c8dfe27`, includes `7039425f`) meets the target: setup WS 0 (TNS 0, 0 setup violators), hold WS **−85.4 ps** (TNS −3.15 ns, 141 violators), period_min 6.74 ns (Fmax 148 MHz), power 860 mW. Hold is within the target but has only 15 ps of margin. The report also lists 1944 max-cap and 146 max-slew violations, which are not part of the slack target.
- Not tightened yet: 9.0 / 6.74 = 1.34, so ~7.4 ns is the next step if the clock is pushed.

#### 2026-12-18 — bp_uno: utilization-driven die

- nangate45: `CORE_UTILIZATION` 35, aspect 1, RTLMP channel 50 50, pins at
  10 tracks (20 overflows the util-sized perimeter, PPL-0024).

##### bp_uno-nangate45 result (NRP, 2026-12-18)

`_final` on the utilization-35 die: 1763 x 1763 µm (3.11 mm²) vs 12.25 mm²
(−75 %), utilization 34.9 % (std cells 21.6 %). Setup WS +0.619 ns, hold WS
−5.3 ps, Fmax 214.1 MHz, power 211.8 mW. Within the −100 ps target.

##### bp_uno-nangate45: 2027Q1 toolchain (2026-12-23, `0a746956`)

NRP `_final` on bazel-orfs e6f9b6c6 / OpenROAD 19d21ae0 / yosys 0.72, no
config change: setup WS **+331.2 ps**, hold WS **+26.9 ps**, period_min
**4.96 ns** (201.7 MHz, **−5.8 %** vs 214.1 MHz) at the 5.29 ns clock,
415,562 logic cells. Within the −100 ps target; the Fmax drop is just past
the ~5 % rule (flagged, not attributed). The job cloned `0a746956`, before
the modnet strip was removed (`1b8d1c1b`); the strip is a no-op on this pin
(bit-identical QoR on partition_p-asap7 and partition_a-nangate45), so the
result stands for the current config.

Confirmed 2027-01-01: rerun on `811573c9` (strip removed, CTS onward) gives
the same QoR: setup **+331.2 ps**, hold **+26.9 ps**, period_min 4.96 ns,
415,562 logic cells, 216.1 mW, 0 max-slew / 105 max-cap (advisory).

#### 2026-12-31 — bp_quad (nangate45): 2027Q1 run, gated-clock hold artifact on the divided clock

- NRP `_final` at 9.0 ns (detailed route in a 8 CPU / 128Gi pod; the final report ran in a 1 CPU / 40Gi pod after an NRP usage warning): setup WS 0 (TNS 0), hold WS **−4339.6 ps**, period_min 6.00 ns (166.6 MHz, +12 % vs 6.74 ns), 2,654,772 logic cells, 88 macros, 905 mW. 2 max-slew / 1230 max-cap violations (advisory).
- The hold miss is one gating-check endpoint per tile: `clints/ds.clk_r_o` (the `bsg_counter_clock_downsample` output flop, the divided-clock input of the CLINT timer mux) feeds an OAI21 with `clk_i`, and STA checks it as an enable against the falling clk edge (arrival 1.69 ns, required 6.03 ns). yosys 0.72 maps the mux differently from the 2026-12-15 run, which had only the select and `rt_clk_i` paths that `7039425f` cut. The worst real reg2reg hold is −20 ps (`mtime_gray` synchronizer).
- Fix: `set_false_path -hold -from [get_cells *clints/ds.clk_r_o*]` in the nangate45 SDC. Hold only, so the setup gating check and the divider's own toggle path stay timed. SDC change, so the whole flow reruns (~14 h+ on NRP). asap7 bp_quad carries the same mux; its SDC is left alone until its in-flight GRT result is in.
- **Rerun passes (`574ac89c`, NRP, full run in 8 CPU / 128Gi, ~31 GB used)**: setup WS **0** (the worst max path is a `posedge_latch` endpoint that borrows 1.89 ns; reg2reg slack is positive), hold WS **−19.5 ps** (the `mtime_gray` synchronizer; the gating artifact is gone), period_min 6.00 ns (166.6 MHz, +12 % vs 6.74 ns), 2,654,772 logic cells, 905 mW, 2 max-slew / 1230 max-cap violations (advisory). Within the −100 ps target. 9.0 / 6.00 = 1.50: tightening toward ~6.6 ns is a PPA item.

### Known issues / open questions

- None.

## sky130hd

**Status**: bp_uno finishing within the −100 ps target on the 2027Q1 toolchain (2026-12-24, `69ced508`: setup WS +7529.1 ps, hold WS +221.4 ps, period_min 26.26 ns at the 36 ns clock). Earlier: pin-aware RTLMP channels (2026-11-19, `5defa597`: setup WS +5.80 ns, hold WS +0.205 ns).

### Configuration

- bp_uno: `BP_COMMON_ARGS` (`designs/src/bp_processor/defs.bzl`), `CORE_UTILIZATION` 25, `CORE_ASPECT_RATIO` 1, `RTLMP_MIN_CHANNEL_SIZE` `300 300`, `RTLMP_PIN_AWARE_CHANNELS` 1, `PLACE_PINS_ARGS` `-min_distance 10 -min_distance_in_tracks`, `PLACE_DENSITY_LB_ADDON` 0.10. Clock 36 ns.

### Decisions

#### 2026-05-26 — sky130hd port — bp_uno

| Knob | Value | Notes |
|---|---|---|
| `DIE_AREA` / `CORE_AREA` | `0 0 8000 8000` / `20 20 7980 7980` | Fixed, not `CORE_UTILIZATION` — the auto-sized 5887 µm core can't host the macro grid (needs ~7600 µm y for 10 rows + channels). |
| `PLACE_DENSITY_LB_ADDON` | `0.10` | Std-cell utilization ends at 18.6% — plenty of room for routing. |
| `clk_period` | 36 ns | 3.6× nangate45's 9 ns, in line with the litedram nangate45→sky130hd ratio. Closes at +4.4 ns WNS. |
| `MACRO_PLACEMENT_TCL` | `macro_placement.tcl` (140 macros, R0, FIRM) | RTLMP's pin-edge-blind clustering of the 64 icache/dcache `data_mems[*]` collided their met2 escape lanes → unroutable congestion (`GRT-0116` at halo=60, then `GRT-0229` overflow saturation at halo=80). Same failure shape as cnn-sky130hd / NVDLA partition_c. |

##### Macro grid regeneration

Dump the 140 macro instances from a freshly-floorplanned ODB, then run the grid generator:

```bash
bazel build //designs/sky130hd/bp_processor/bp_uno:bp_processor_floorplan
$OPENROAD -no_init tools/dump_macros.tcl >| \
    designs/src/bp_processor/dev/generated/bp_uno_sky130hd_macros.txt
python3 tools/gen_macro_grid.py \
    designs/src/bp_processor/dev/generated/bp_uno_sky130hd_macros.txt \
    designs/sky130hd/bp_processor/bp_uno/macro_placement.tcl \
    --gap-x 250 --chan 450
```

`--chan 450` mirrors NVDLA partition_c — gives every macro's bottom met2 pin edge a routing channel south of the row. `--gap-x 250` keeps adjacent macros' pin escape from colliding. The script sets every macro to R0 + FIRM at the end, so the post-source `rtl_macro_placer` leaves them alone.

##### QoR (cached locally — see CLAUDE.md Cloudflare 100 MB note)

| Metric | Value |
|---|---|
| Setup WNS / TNS | +4.375 ns / 0 |
| Hold WNS / TNS | +0.129 ns / 0 |
| Route DRC | 0 |
| Sequential cells | 39 641 |
| Combinational cells | 248 260 |
| Inverters | 35 155 |
| Clock buffers | 8 538 |
| Timing-repair buffers | 28 111 |
| Total power | 0.294 W |
| Core utilization | 18.6 % |

`6_final.odb` is ~2.9 GB — far past the Cloudflare-tunnel 100 MB ceiling, so the remote cache reports `NOT CACHED`. Build locally to populate `~/.cache/bazel-disk-cache`; the local-build list in CLAUDE.md tracks this.

#### 2026-06 toolchain upgrade (bazel-orfs 553c1c3 / OpenROAD 299f3015 / yosys 0.64) — bp_uno

- **sky130hd**: clean pass on the new tools — WNS **+4.14 ns** (≈ the +4.4 ns baseline), util
  18.6 %, 367 437 logic cells, 140 macros. 7.6 M-cell-class / local-only (over the Cloudflare
  ceiling); built + cached locally. Workarounds (MACRO_PLACEMENT_TCL hand-grid, repair skip) kept.

#### 2026-07 re-validation (bazel-orfs 6c1bbca / OpenROAD b65c274c) — bp_uno

- **sky130hd**: 368 735 logic cells (+0.4 %), WNS **+3489 ps** (met; base +4144), Fmax 0.035 GHz
  (+15.1 %), power 488 mW. Detail route converged cleanly (1307 → 154 → 27 → 0 violations).

#### 2026-11-19 — bp_uno: pin-aware RTLMP channels validated, grid retired (2026-11 toolchain upgrade)

- **bp_uno sky130hd — pin-aware RTLMP channels validated, grid retired
  (2026-11-19, NRP, config `5defa597`)**: clean `_final` on the 2026-11 pin
  with `RTLMP_MIN_CHANNEL_SIZE "300 300"` (enables the native
  `-pin_aware_channels` plumbing) at CORE_UTILIZATION 25, replacing the
  hand-generated fixed macro grid that this pin's GRT-0116 had disproven.
  QoR: setup WS +5.80 ns / TNS 0, hold WS +0.205 ns / TNS 0, 0 setup/hold
  violation endpoints, Fmax 37.4 MHz (period_min ≈ 26.8 ns vs the 2026-07
  grid baseline's +3.49 ns WS — comparable class), 826 809 std cells,
  22 macros (byte-mask rebind), util 27.2 %, power 146 mW. Advisories:
  6 716 slew / 87 cap DRVs, 17 834 antenna cells inserted. The CLAUDE.md
  RTLMP row now records pin-aware channels as the preferred fix on this
  pin; cnn-sky and partition_c-sky still run their grids (retry pin-aware
  there when next rebuilt).

##### bp_uno-sky130hd: 2027Q1 toolchain (2026-12-24, `69ced508`)

NRP `_final` on bazel-orfs e6f9b6c6 / OpenROAD 19d21ae0 / yosys 0.72, no
config change: setup WS **+7529.1 ps**, hold WS **+221.4 ps**, period_min
**26.26 ns** (38.1 MHz; the 2026-11-19 WS +5.80 ns at 36 ns implies
~30.2 ns, so about +15 %), 356,682 logic cells, 144.8 mW, 5607 max-slew /
120 max-cap violations (advisory). Within the −100 ps target. The job
cloned `69ced508`, before the modnet strip was removed (`1b8d1c1b`); the
strip is a no-op on this pin (bit-identical QoR on partition_p-asap7 and
partition_a-nangate45; bp_uno-asap7 passes without it), so the result
stands for the current config. The 36 ns clock is 1.37 × period_min:
candidate to tighten to ~28.9 ns.

Confirmed 2027-01-01: rerun on `811573c9` (strip removed, CTS onward) gives
identical QoR (setup +7529.1 ps, hold +221.4 ps, period_min 26.26 ns,
356,682 logic cells, 144.8 mW, 5607 / 120 advisory DRVs).

### Known issues / open questions

- bp_uno: 36 ns clock is 1.37 × the 2027Q1 period_min; tightening to ~28.9 ns is an open PPA item.

## gt2n

**Status**: bp_uno finishing, within the −100 ps target on the 2027Q1 toolchain (2026-12-24, `be73763c`, no modnet strip: GRT-report setup WS +225.9 ps, hold WS +4.9 ps; Fmax −8.0 % flagged).

### Configuration

- bp_uno: `BP_COMMON_ARGS` (`designs/src/bp_processor/defs.bzl`), `CORE_UTILIZATION` 45, `PLACE_PINS_ARGS` `-min_distance 20 -min_distance_in_tracks`, `RTLMP_MIN_CHANNEL_SIZE` `16 16`, `PLACE_DENSITY` 0.52, `MAX_ROUTING_LAYER` M11, `MIN_CLK_ROUTING_LAYER` M4, `TNS_END_PERCENT` 100. Clock 4628 ps.

### Decisions

#### 2026-09-25 — initial gt2n port (bp_uno)

**Status then**: finishing (not fully clean)
**Last updated then**: 2026-09-25

##### Configuration at port

- `CORE_UTILIZATION = 35` (`PLACE_DENSITY = 0.42`) — auto-sized via `CORE_UTILIZATION`, unlike the
  fixed `DIE_AREA` every other bp_uno port needed. RTLMP auto-placement handles the macros here with
  no hand-placed grid (unlike bp_uno-sky130hd / NVDLA partition_c-gt2n).
- `MAX_ROUTING_LAYER = M11`, `MIN_CLK_ROUTING_LAYER = M4` — `M6` (NVDLA partition_c's macro-heavy
  recommendation) was tried and made zero measurable difference; reverted to `M4`.
- Clock: `4628 ps` (Fmax 216.1 MHz, `period_min` 4620 ps)
- No `SKIP_INCREMENTAL_REPAIR` — unlike asap7/nangate45, gt2n needs incremental repair enabled to
  close (matches the snitch_cluster-gt2n finding); skipping it left 671 setup + 2329 hold violations.

##### Decisions at port

- **2026-09-25**: initial gt2n port. Setup nearly closes (WNS -16.84 ps, 1 violation). Hold
  violations remained irrespective of loosening/tightening the clock period. `HOLD_SLACK_MARGIN`
  was tried and reduced hold violations but severely impacted setup timing (WNS to -572.83 ps);
  not used.

##### Known issues at port

- Not fully clean: 1 setup violation (-16.84 ps), 17 hold violations (worst -9.06 ps). Root cause
  not isolated — further closure may need investigation beyond SDC/margin knobs.

#### 2026-12-18 — bp_uno: utilization 35 -> 45

PLACE_DENSITY 0.42 -> 0.52 to keep density ~7 points above utilization. BSPDN keeps M1/M2 free of followpins and stripes, so gt2n should route at a higher utilization than asap7 (bp_uno-asap7 moves to 40 the same day). 26Q4 baseline at 35: setup +75.7 ps, hold +3.0 ps (GRT report). Reruns from floorplan on NRP.

##### bp_uno-gt2n result (NRP, 2026-12-18)

`_final` at utilization 45: die 299 880 -> 233 468 µm² (−22 %). GRT-report
setup WS +78.2 ps (was +75.7), hold WS +0.85 ps, Fmax 246.6 MHz (was 240),
power 42.4 mW (was 46.3). Within the −100 ps target.

#### 2026-12-24 — bp_uno: 2027Q1 toolchain, no modnet strip

NRP `_final` on bazel-orfs e6f9b6c6 / OpenROAD 19d21ae0 / yosys 0.72 (`be73763c`;
the job cloned after `1b8d1c1b`, so the real `repair_clock_inverters` ran with
no strip and did not crash). GRT-report setup WS **+225.9 ps**, hold WS
**+4.9 ps**, period_min **4402.1 ps** (227.2 MHz, **−8.0 %** vs 246.6 MHz on
2026-12-18) at the 4628 ps clock, 498,124 logic cells. Meets the −100 ps
target. The Fmax drop is flagged, like bp_uno-nangate45 (−5.8 %) on the same
pin; not chased in the validation pass.

### Known issues / open questions

- None.
