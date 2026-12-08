# floonoc Design Decisions

Per-platform notes on tuning, workarounds, and platform-specific quirks for `floonoc` (PULP Network-on-Chip mesh).  See `CLAUDE.md` (root) for the canonical upstream-bug index.

Network-on-chip with std-cell-only logic; the only physical-design knobs are clock period, util, and IO placement (the design has many ports).  An `io.tcl` is shared across platforms to spread the IO ring.

## Hermetic RTL sourcing (2026-07)

The mesh is assembled hermetically by Bazel — no `dev/repo` submodule, no bender, no `dev/setup.sh` venv:

- **Bender is bypassed** (the bazel-orfs/gallery cva6 idiom): FlooNoC + its seven PULP dependencies are pinned `http_archive`s (`@floonoc_src` + `@pulp_{apb,axi,axi_stream,common_cells,obi,register_interface,tech_cells_generic}_src`, each at its `Bender.lock` revision), and the exact source subset the mesh needs is curated in **`srcs.bzl`** (the retired `bender script -t rtl -t floo_synth` flist, 218 files). The seven deps share one injected build file (`pulp_dep.BUILD.bazel`).
- **FlooGen runs under Bazel**: `:floonoc_gen` (py_binary, floogen bundled in `@floonoc_src`) renders the mesh topology (`floo_floonoc_mesh_noc[_pkg].sv`) from `dev/mesh_config.yml`; its PyPI deps (pydantic/networkx/matplotlib/mako/ruamel.yaml/click + closure) come from the **`pip_floogen`** hub (`requirements_lock.txt`).
- `cluster_blackbox.sv` / `floonoc_mesh_top.sv` (the 16 black-box cluster endpoints around the mesh) are HighTide-authored wrappers, now committed at `designs/src/floonoc/` instead of emitted as `setup.sh` heredocs.
- The upstream `*.svh` include trees are staged into the synth sandbox via `:rtl_data` + the platform BUILDs' `stage_data` (they're `include`d, not compiled); `VERILOG_INCLUDE_DIRS` points at the `@*_src` include dirs.

**Verification**: floogen output is **byte-identical** to the previously-committed mesh RTL (deterministic on the pinned `pip_floogen` versions); the full hermetic RTL elaborates + synthesizes clean through yosys-slang; and **asap7 `_final` QoR is an exact match to the `results.html` baseline** (die 62500, cells 80073, seq 13748, slack 114.06 ps, Fmax 1.41 GHz, power 95.8 mW — every metric identical), confirming the bender-bypass reproduces the same netlist and layout. Removed the submodule, `setup.sh`, and the entire `dev/generated/` flattened-deps snapshot; kept `dev/mesh_config.yml` (floogen input).

## Upstream history

- **2026-05-30**: bumped `dev/repo` `ed3e41de` → `064df165` (11 commits, v0.7.x → v0.8.1). v0.8.0 introduced the Reduction Feature (`floo_alu.sv`, `floo_reduction_unit.sv`, `floo_reduction_arbiter.sv`, `floo_reduction_sync.sv`) which pulls in the full `fpnew` (cvfpu) tree as a dependency — a significant scope expansion. v0.8.1 adds collective check and an exclusion knob for floogen RDL gen. Tail commit `064df16` adds a floogen collective-model check. Closes #83.

## asap7

**Status**: finishing
**Last updated**: 2026-04-29 (commit `ec7be591`)

### Configuration
- `TNS_END_PERCENT = 100`
- `io.tcl` present — spreads NoC ports around the die perimeter to relieve IO-region congestion
- Clock: `2000 ps` (Fmax ~500 MHz)

### Decisions
- **2026-04-29 `ec7be591`**: closed at 2 ns clock; manual io.tcl was needed because the auto IO placer clustered ports along one edge and choked routing in that region.
- **2026-06-04 toolchain upgrade (bazel-orfs 553c1c3 / OpenROAD 299f3015 / yosys 0.64)**: closes clean, no change — WNS +1089 → +1114 ps on the 2 ns clock, util 20.4 %, 80 125 logic cells (slang frontend on yosys 0.64).
- **2026-12-05 — IO delays from the period.** The flat 10 ps input/output delays had no stated basis; they now use `[expr $clk_period * $clk_io_pct]` (0.2; the io_latency_shift base delay follows). Reruns from synthesis.

### Known issues / open questions
- None.

- **2026-11 toolchain upgrade (bazel-orfs 805ffd68 / OpenROAD 687848dd / yosys 0.68, asap7 BC→TC corner)**: still closes the pushed 821 ps clock on the slower TT libs — WS +36 ps (period_min 785 ps), zero violations. 92 610 logic cells (+15.7 % vs 80 073): corner-driven sizing, not synth growth — the resizer works harder to make 821 ps on TT than on the old FF libs. Expect it to deflate if the constraints pass relaxes the asap7 clocks.
- **2026-12-05 — restored mesh: IO shift and clock 821 -> 1650 ps.** The mesh-tiled floorplan (`39bf1054`) never published a restored-mesh result. Resubmitted with the self-measuring IO shift from nangate45 (`pre_cts.tcl`, 10 ps base delay) and a clock relaxed to 1650 ps, an estimate scaled from nangate45's period_min (old 821 ps / 1.98 ns ratio x 4.0 ns) until a real asap7 period_min exists.
- **2026-12-07 — IR-drop analysis skipped (`PWR_NETS_VOLTAGES`/`GND_NETS_VOLTAGES` empty).** The restored mesh routed on NRP (DRT 15 h 56 m at 16 threads, 73 GB peak), but `_final` died with make Error 245 right after `analyze_power_grid` started (PSM-0040), at 169 GB peak in a 192Gi pod (a 128Gi pod ran out of memory first). This is the PSM COLAMD SIGSEGV on very large power grids (OpenROAD#12336, the bp_quad-asap7 row in CLAUDE.md): this die is 2863 µm square, the size of that issue's 3000 µm repro. The skip is final-stage-scoped, so the cached route is reused. No IR-drop metrics for this design until the pin carries the fix (PR#12363).

## HighTide#254: the mesh was hollowed — stub rebuilt, all QoR invalid (2026-11-20)

- **Bug** (reported by renau): `cluster_blackbox` was an empty module with
  no `(* blackbox *)` attribute, so the slang frontend dissolved it, the 16
  clusters' AXI outputs became undriven, and synthesis constant-folded most
  of the mesh: asap7 netlist carried ~13.7K flops vs ~278K for the real
  mesh. **Every prior floonoc pass on every platform measured ~5% of the
  design**; all QoR rows invalid.
- **Fix**: instead of a pin-level blackbox (which would need a custom LEF),
  the stub is now a synthesizable macros.v-style wrapper (the bp/snitch
  pattern): a standard bsg_fakeram `fakeram_w64_l16384` (1 Mbit ≈ one
  snitch cluster's TCDM) per endpoint plus registered glue — every AXI
  input folds into the SRAM write stream, every AXI output is a registered
  function of the SRAM read data, so nothing is const-foldable and the
  mesh sees live traffic on all channels. Macros generated per platform
  via tools/regenerate_sram.sh (cfgs use the corrected camelCase snap
  keys): asap7 553x346, nangate45 1461x637, sky130hd 2739x4455 um.
- **Verified**: asap7 synth = 16 fakeram instances + ~278K flops (matches
  the reporter's ~301K expectation at his config).
- **Pitfalls hit**: slang's diagnostics are swallowed by the ORFS log —
  reproduce with a standalone `read_slang` to see them; the wrapper's fold
  vector must exceed the widest AXI struct (16384b used); fakeram clock
  pin is `rw0_clk`, not `clk`.
- **Open**: full PnR retune on all three platforms (old dies/io.tcl void;
  utilization-driven starting points committed, FOOTPRINT_TCL unwired).
  sky130hd's 1Mbit macro is 12.2M um^2 — 16 of them ≈ 195M um^2, so sky
  may need a smaller proxy RAM (e.g. w64_l4096) or a huge die; decide at
  retune. PSM-0069 edge_margin fix must be redone on the new sky
  floorplan.

## nangate45

**Status**: finishing
**Last updated**: 2026-04-29 (commit `ec7be591`)

### Configuration
- `TNS_END_PERCENT = 100`
- `io.tcl` present (same purpose as asap7)
- Clock: `5.0 ns` (Fmax ~200 MHz, ~311 MHz reported on results.html)

### Decisions
- **2026-04-29 `ec7be591`**: same shape as asap7 — io.tcl carried over with platform-appropriate metal-layer references.
- **2026-06-04 toolchain upgrade**: closes clean — WNS +1822 → +1838 ps on the 5 ns clock, util 18.2 %, 71 700 logic cells (+3.4 % vs baseline 69 332, within tolerance).

### Known issues / open questions
- None.

- **2026-11 toolchain upgrade**: passes — WS +0.18 ns at the pushed 1.98 ns clock (period_min 1.80 ns), 69 475 logic cells (−3.1 %), zero violations.
- **2026-12-05 — restored mesh: IO shift and clock 1.98 -> 4.0 ns.** The first restored-mesh run (`7fc1462`, util-40 6618 um die) finished with period_min 3.65 ns (274 MHz), setup WS -1.67 ns, hold WS -1.96 ns: the 1.98 ns clock was sized on the hollowed netlist, and the clock tree's insertion delay made every input->register path fail hold (the floonoc-gt2n IO-latency effect). The clock moves to period_min x 1.10 = 4.0 ns, and `pre_cts.tcl` shifts the IO delays by the clock-tree latency through the shared opt-in helper `designs/src/common/io_latency_shift.tcl` (also used on asap7 and sky130hd). Unlike gt2n's hard-coded probe values, it wraps `clock_tree_synthesis` and measures the latency from the tree it just built (latest capture of input-fed registers, earliest launch of output-driving registers), so it follows any floorplan change; the CTS log's `IO_LATENCY_SHIFT` line has the measured values.
- **2026-12-05 — cluster memory scaled down on older nodes.** The 1 Mbit fakeram (w64_l16384) is 0.14 / 0.19 / 0.93 / 12.2 mm2 on gt2n / asap7 / nangate45 / sky130hd; on sky130hd 16 of them need ~195 mm2 next to a few mm2 of NoC logic, and on nangate45 they still outweigh the logic. The memory model is consistent across nodes (sky130hd's ~6x periphery overhead over its 1.86 um2 OpenRAM bitcell matches asap7's), so the size is real node scaling, not a generator bug. Bits now drop 4x per node step: gt2n/asap7 keep 1 Mbit, nangate45 uses 256 Kbit (w64_l4096, 393.7 x 631.4 um, 0.25 mm2), sky130hd 64 Kbit (w64_l1024, 684.9 x 1115.2 um, 0.76 mm2). `designs/src/floonoc:rtl_l4096` / `rtl_l1024` swap in a genrule copy of `cluster_blackbox.sv` that changes only `MemDepth` and the macro name, so the shared `:rtl` (and the asap7/gt2n caches) is untouched. Both platforms move to a mesh-tiled `macros.tcl` that computes the 4x4 tile positions from the core at run time, so the die stays utilization-driven (nangate45 CORE_UTILIZATION 55, sky130hd 45; both count the macros). This voids the 2026-12-05 nangate45 4.0 ns resubmission above before it reached placement.
- **2026-12-06 — finishes on the scaled memory + mesh-tiled floorplan + io_latency_shift (NRP, ade6089):** fakeram 64×4096 (16 macros, 4×4 tiles), CORE_UTILIZATION 55, 4.0 ns clock. Die 11.95 mm², 1.19 M std cells, utilization 56.7 % (std cells 35.1 %). Setup WS +1.36 ns (period_min 2.64 ns, 378 MHz), TNS 0; hold WS −16 ps / TNS −0.20 ns, all reg-to-reg inside router output FIFOs (repair residual, not IO). Pod sizing: synth 2/16Gi (~4 Gi used), place..GRT 4/32Gi (16Gi thrashed), DRT 16/48Gi (~29 Gi). Next: clock → ~2.9 ns (period_min × 1.10).


## sky130hd

**Status**: finishing
**Last updated**: 2026-06-26 (commit `68afbcb7`)

### Configuration
- `TNS_END_PERCENT = 100`
- `io.tcl` present — `edge_margin = 4.37 µm` (see Decisions for why)
- Clock: `20.0 ns` (Fmax target ~50 MHz)

### Decisions
- **2026-04-29 `ec7be591`**: gave the same treatment as the working platforms (io.tcl + 20 ns clock) but synthesis still doesn't reach `_final` on sky130hd.  Stops at `1_synth` per `tools/summary.sh` "Incomplete builds" output.
- **2026-06-04 toolchain upgrade (bazel-orfs 553c1c3 / OpenROAD 299f3015 / yosys 0.64)**: big step forward — the old-tools synth stall is gone and the flow runs all the way to `6_final.odb`. **But the final report fails PSM-0069**: `Check connectivity failed on VSS` — many TAP/FILLER/stdcell `VGND` pins are left unconnected by the default sky130hd PDN under the new tools (PSM-0039 warnings precede it). So it produces a routed DB but not a clean signoff. **Flagged** — needs a PDN fix (followpin/strap coverage of VSS, likely a `pdn.tcl`) to close PSM; out of scope for the flow-knob upgrade. asap7 + nangate45 floonoc pass clean.
- **2026-06-26 `68afbcb7`** (committed 2026-07-03; the `bbc7fd0` SHA previously cited here was a stale pre-rebase SHA): PSM-0069 root cause found and fixed. The 1598 bottom-edge IO pins on met2 at `edge_margin=5.0 µm` had their spacing-expanded obstruction (obs_yMax=5381 nm) overlapping the row-0 VSS via area (y_min=5200 nm); `pdngen` silently dropped all row-0 met1×met4 via candidates with no PDN-0110 warning. Fix: reduced `edge_margin` to **4.37 µm** (nearest valid met2 y-track below the 4.82 µm threshold); obs_yMax drops to 4751 nm, clearing the via area. `_final` passes with `[INFO PSM-0040] All shapes on net VSS are connected.` See CLAUDE.md bugs table for the threshold formula.

### Known issues / open questions
- None.

- **2026-11 toolchain upgrade**: passes — WS +8.88 ns at the 20 ns clock (period_min 11.1 ns), 65 174 logic cells, zero violations. The 4.37 µm `edge_margin` PSM-0069 fix (68afbcb7) still holds under the new pdngen/PSM — `_final` connectivity clean.
- **2026-12-05 — restored mesh: 64 Kbit memory, mesh-tiled floorplan, IO shift.** First sky130hd build on the restored mesh (see the memory-scaling bullet under nangate45). RTLMP with 300 um channels is replaced by the computed mesh-tiled `macros.tcl`; the self-measuring IO shift (`pre_cts.tcl`, base delay 0.2 x period) is wired in. The old io.tcl and its PSM-0069 edge_margin fix stay unwired; revisit if PSM-0069 recurs on the new floorplan. Clock stays 20 ns until a restored-mesh period_min exists.
## gt2n

**Status**: re-closing on the restored mesh (HighTide#254) on a compact floorplan (2026-12-04)
**Last updated**: 2026-12-04

### Configuration
- Compact mesh-tiled floorplan (`MACRO_PLACEMENT_TCL = macros.tcl`): 4x4 SRAMs in mesh order with 40.026 um column gaps and 72 um row channels; `DIE_AREA = "0 0 2080.218 1535.328"` (3.19 mm², utilization ~72 % incl. the 2.20 mm² of SRAM); `PLACE_DENSITY = 0.12` (see Decisions: wider logic rings for routability)
- `MAX_ROUTING_LAYER = M11`, `MIN_CLK_ROUTING_LAYER = M6`, `CTS_BUF_DISTANCE = 100`
- `PRE_CTS_TCL = pre_cts.tcl`: `set_wire_rc -clock -layer M6` + IO delays shifted by the measured tree latency, inputs 2180 ps / outputs 1910 ps (stand-in for a PLL zero-delay-buffer clock; sized from a CTS probe on the 3.19 mm² die)
- `HOLD_SLACK_MARGIN = 10`, `TNS_END_PERCENT = 100`, `ENABLE_DPO = 0`
- Clock: `7000 ps` (relaxed probe clock; tighten to period_min x 1.10 once it finishes)

### Decisions
- **Custom io.tcl** (pre-#254, now void): was mandatory for 6,395 IO pins on the hollowed 80x80 die.
- **2026-12-03 — clock layer was silently M3.** gt2n's platform `config.mk` set `MIN_CLK_ROUTING_LAYER = M3` with a plain `=`, overriding the BUILD's M4/M6 (bazel-orfs passes BUILD args as `?=`). The 2.4 mm, 278K-sink tree routed on M3 (437.5 ohm/um vs M6 26.55): 2x routed clock latency and a -1.7 ns post-GRT hold gap that repair never closed (42 h and 17 h runs). Fixed at source by `patches/orfs-gt2n-routing-layer-overridable.patch` (`=` -> `?=`); `2_floorplan.odb` now stores clock min layer M6. With it, post-GRT hold repair started at -58 ps (1,876 endpoints, mostly `hbm_wide_out_req_o`) and closed with 2,082 buffers in 2.7 h; no setup violations.
- **2026-12-03 — CTS strands SRAM-edge registers (old floorplan).** After CTS the register tree is tight (median 2.21 ns, p95 2.26 ns) and the 16 SRAM clock pins match it (2.07-2.58 ns), but the cluster SRAM-interface registers (`addr_q`, `we_q`, ~137 sinks sitting on the macro pin edges) get leaf buffers hung off level-15 H-tree branch points 0.6-2 mm away near the die centre; long-wire repair turns each into a chain of up to 71 buffers, putting those sinks at up to 3.3 ns. This is the -509 ps SRAM->`addr_q` hold (CTS hold total -130.8 ns, 4,278 endpoints, fixed by 16,049 CTS hold buffers). The other CTS hold endpoints are reg->HBM output ports (`io_latency` 2500 overshoots the ~2.33 ns launch latency there by ~150 ps) and ordinary reg->reg skew. CTS-only probes on `3_place.odb` (~5 min each):

  | CTS option | leaves >200 um / >1 mm from parent | max reg latency | CTS hold WNS / TNS |
  |---|---|---|---|
  | default (unbalance 0.6, obstruction-aware on) | 81 / 11 | 3.17 ns | -542 ps / -167 ns |
  | `-obstruction_aware` (obsolete flag, already default) | 81 / 11 | 3.17 ns | identical |
  | `-clustering_unbalance_ratio 0.8` | 49 / 11 | 3.28 ns | -670 ps / -305 ns |
  | `-clustering_unbalance_ratio 0.95` | 45 / 8 | 3.01 ns | -396 ps / -240 ns |
  | `-clustering_unbalance_ratio 1.0` | 35 / 2 | 3.10 ns | -492 ps / -276 ns |
  | `-no_obstruction_aware` | 79 / 8 | 3.20 ns | -598 ps / -168 ns |
  | `-no_obstruction_aware -clustering_unbalance_ratio 1.0` | 32 / 2 | 3.10 ns | -510 ps / -282 ns |

  No CTS knob fixes it. **Root cause turned out to be the floorplan** (next bullet): the stranded sinks were the few cluster registers left at the SRAM pins, 1+ mm from the rest of the logic.
- **2026-12-04 — util-40 die replaced by a compact floorplan.** On the 2388 um die global placement packed all the NoC logic (79K um² movable, every router/NI/cluster) into one 1100 x 600 um blob left of centre, up to 1.5 mm from the SRAMs; `period_min` was 6476 ps, set by an SRAM -> off-tile logic -> `addr_q` round trip with ~5.5 ns of wire. The empty die also took 274.8M one-site fillers (~550M vdd/vss pins), and the final report / gallery then died with `ORD-2019 Database id exceeds capacity`: OpenSTA's constant propagation (`Sim::ensureConstantsPropagated` -> `NetworkConstantPinIterator`) walks every pin on VDD/VSS and `dbNetwork::getDbNwkObjectId` packs each id into 28 bits (max 268,435,455). Only an oversized, mostly-empty die reaches that; not filed upstream. The sized die (~43M fillers) is well under it, so the platform fill stays on. First compact try (v1): SRAMs on a 4x4 grid with 40 um / 72 um gaps, die 3.19 mm², `PLACE_DENSITY 0.12` to spread the logic, with fill disabled. Placement put each tile's logic at its own SRAM (median register-to-own-SRAM distance 966 -> 317 um; global placement 2 h 16 min -> 1 h 12 min) and the CTS probe dropped register clock latency median/max 2.18/3.17 -> 1.98/2.42 ns (`io_latency` 2500 -> 2000 ps). **v1 withdrawn** the same day: 0.12 density only papered over channels still ~4x larger than the logic needs, spreading each tile's NI/router logic over 300-440 um. **v2** (same day) sized the die by the SRAM grid instead — 16 um column gaps, 24 um row channels, 2.54 mm², the platform density 0.40 — and placed well (median register-to-own-SRAM 316 um, utilization 90.5 %), but GPL's routability pass still showed 6.6 % overflowing tiles and a global-route probe (clock net excluded) reached only extra congestion iteration 11/30 in 2 h, against ~20 min for the old blob die. At 0.40 each tile's logic packs into a ~8 um ring around its SRAM, and with M1-M4 blocked over the SRAMs (and gt2n's M2/M3 derated 50 %) nearly every net runs along that ring on M2-M4; the ring width, set by the density, is what matters. **v1 restored** as the final floorplan: 3.19 mm², `PLACE_DENSITY 0.12` (~3x wider rings). Platform fill stays on: fill mostly uses the 2-site decap (0.0122 um² per filler on the original die), so ~0.92 mm² of free area takes ~75M fillers, ~150M vdd/vss pins — under the ORD-2019 limit (268M).
- **2026-12-04 — final floorplan: 2.75 mm², density 0.25 (between v1 and v2).** 0.12 was too sparse for a benchmark and 0.40 congested, so the SRAM grid got 24 um column gaps / 40 um row channels (die 2000.208 x 1375.488 um) and `PLACE_DENSITY 0.25`. Placement: GPL routability 3,490 of 1.09M tiles overflowing (0.3 %, target reached; v1 16 tiles, v2 6.6 %), +1.9 % routability inflation, utilization 83.5 %, median register-to-own-SRAM 308 um, global placement 1 h 21 min. Global-route probe (clock net excluded): **0 overflow after 5 extra iterations, 50 min, 31 GB**; M2/M3/M4 usage 41/35/44 %. 14 % smaller than v1. The IO shifts in `pre_cts.tcl` were sized on v1 and are re-probed on this floorplan.
- **2026-12-05 — IO shift moved to the shared helper.** `pre_cts.tcl` keeps the M6 clock wire RC and now calls `designs/src/common/io_latency_shift.tcl` (measured at CTS time) instead of the probe constants (+2180 / -1900 ps), like the other three platforms. The reset is left out of the input shift (it is false-pathed).
- **2026-12-05 — IO delays from the period.** The flat 10 ps input/output delays had no stated basis; they now use `[expr $clk_period * $clk_io_pct]` (0.2; the io_latency_shift base delay follows). Reruns from synthesis.

### Known issues / open questions
- Possible refinement: separate output shift (~2330 ps) from the input shift (2500 ps) to remove the ~800 reg->HBM-output hold endpoints at CTS.
- Clock still at the 7000 ps probe value; tighten via `period_min` after `_final`.
