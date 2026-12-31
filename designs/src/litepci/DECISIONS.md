# litepci Design Decisions

litepci is the [enjoy-digital/litepcie](https://github.com/enjoy-digital/litepcie)
LitePCIe controller (TLP + DMA + MSI + Wishbone), generated from
`examples/kcu105.yml` (UltraScale+ `USPCIEPHY`, x4 Gen3, 128-bit data path,
2 DMA channels with monitoring).

The Verilog (`litepcie_core.v` + `pcie_us_stub.v`) is generated hermetically by
Bazel from the pinned `@litepci_src` archive run under the shared LiteX toolchain
with the checked-in `kcu105.yml` config; see `designs/src/litepci/BUILD.bazel`
(the `:gen_litepci` pipeline that replaced the retired `dev/gen.sh`).

## Top-level wrapper

The top module is `litepcie_core` (litex's emitted top name). All non-PHY
boundaries — DMA AXI-Stream channels (`dma0/1_reader/writer_axi_*`), MMAP
master/slave AXI-Lite, MSI IRQs — appear as real top-level ports. PHY-side
signals are the four PCIe lanes (`pcie_rx_p/n`, `pcie_tx_p/n`) plus the
differential refclk (`pcie_clk_p/n`) and async `pcie_rst_n`.

## Xilinx primitives in the generated Verilog

`gen.py` emits three non-portable cells regardless of the target SoC flow:

| Cell | Role | Treatment |
|------|------|-----------|
| `FDPE` | D flip-flop with async preset, 20 instances | Reuse liteeth's synthesizable stub at `designs/src/liteeth/libraries/xilinx/FDPE.v` |
| `IBUFDS_GTE3` | High-speed differential clock buffer feeding the GT block | Synthesizable stub at `designs/src/litepci/libraries/xilinx/IBUFDS_GTE3.v` that passes the (already single-ended in our ASIC build) refclk straight through to `O` and `ODIV2` — mapped via `USE_<PLATFORM>_CELLS` to a tech-specific BUFx2 |
| `pcie_us` | Xilinx UltraScale+ PCIe hard IP (134 ports) | True `(* blackbox *)` — treated as an off-chip macro with a generated placeholder LEF/LIB pair |

Both stubs and the blackbox are auto-derived from the freshly generated
`litepcie_core.v` by `dev/gen_phy_stub.py` (port list) and
`dev/gen_phy_lef.py` (per-platform LEF + dummy timing library). The LEF pin
layer is chosen per platform to match a horizontal-routing layer (M4 on
asap7, metal3 on nangate45, met3 on sky130hd) so the global router can find
access points on the macro's left/right edges.

## `$readmemh` inlining

`gen.py` emits a `$readmemh("litepcie_core_mem.init", mem)` for the LiteX CSR
identification string (~45 bytes of ASCII). Yosys is invoked from a Bazel
sandbox that doesn't have the `.init` file alongside the `.v`, so the read
fails at synthesis time. `dev/inline_readmemh.py` rewrites the call into
explicit `mem[i] = 8'hXX;` initial assignments — no runtime file IO needed.

## Memories — FakeRAM-mapped via the generic LiteX patcher

`gen.sh` runs `dev/inline_fakeram.py` over the freshly-generated
`litepcie_core.v`, which finds each LiteX-emitted memory block
(`// Memory <name>: <D>-words x <W>-bit` … through the closing
`assign <sig>_rdport_dat_r = …;`) and — if `W × D ≥ 4096` — replaces
the `reg` array + two `always` blocks with a `(* keep *)`
`fakeram_1rw1r_<W>w<D>d_sram` instantiation.  Liteeth does the same
job with hand-written per-variant `.patch` files; litepci has 20 such
memories across 5 geometries, so a regex over the always-the-same
block template is more maintainable than 20 hunks of unified diff.

| Width × depth | Bits | Instances | Subsystem |
|--------------:|-----:|----------:|-----------|
| 92  × 256     | 23 552  | 4 | DMA channel 0/1 writer + reader **descriptor tables** |
| 130 × 128     | 16 640  | 2 | DMA channel 0/1 writer **data FIFO** |
| 130 × 512     | 66 560  | 4 | DMA channel 0/1 buffering **syncfifo** 0–3 |
| 130 × 1024    | 133 120 | 2 | DMA channel 0/1 reader **data FIFO** |
| 230 × 128     | 29 440  | 8 | TLP packetizer/depacketizer **fragment FIFOs** |

Each platform's `designs/<platform>/litepci/sram/` carries the matching
bsg_fakeram LEF/LIB pair (configs at `dev/generated/fakeram_<platform>.cfg`).
The 8 smaller-than-4 Kb memories — the four 16×146 AXI-Stream CDC FIFOs,
the 4×10 MSI CDC FIFO, and three TLP sub-fragment FIFOs — stay as inferred
`reg` arrays and synthesize to flop arrays naturally.

**SRAM macro naming is not uniform across platforms** (post-#143 state).
The `inline_fakeram.py` patcher emits the original unified
`fakeram_1rw1r_<W>w<D>d_sram` name.  asap7's committed SRAM macros still
use that name, so the patcher matches them directly.  The repo-wide
bsg_fakeram wd_in LEF-pin-direction fix (`94296798` / `657bb977`) also
**renamed** nangate45's macros to `fakeram45_1rw1r_<W>w<D>d` and
sky130hd's to `fakeram130_1rw1r_<W>w<D>d`, and relocated the `pcie_us`
placeholder out of `sram/` into a dedicated `phy/{lef,lib}/` tree
(globbed by `phy_lefs`/`phy_libs` filegroups).  Consequence: **only
asap7 is currently consistent**.  nangate45 / sky130hd still need their
patcher cell names (or their renamed macros) reconciled before they will
synthesize against real FakeRAM — see the per-platform status below.

### Async-read → sync-read latency caveat

LiteX declares `Port 1 | Read: Async` for the four DMA descriptor
tables (`storage_5`, `storage_7`, `storage_11`, `storage_13` — the
writer/reader self tables for channels 0/1).  The committed FakeRAM
only exposes a sync read port, so the patcher routes
`<sig>_rdport_dat_r` through the FakeRAM's registered `r0_rd_out`,
adding one cycle of latency.  For the *benchmarking* flow we
target — synthesis, P&R, STA — that's harmless: yosys-slang and
OpenROAD see a clean memory cell, and STA now finds the
register-to-register paths through the DMA datapath that mocked
memories used to hide.  Functional simulation of the patched netlist
against the original RTL **would** show a 1-cycle skew on the
descriptor read path; we don't run that.

## pcie_us LEF sizing (PPA tune)

The pcie_us LEF is a placeholder, but its size dominates die area because
it contributes the only non-stdcell instance. The committed sizes are the
smallest tested values that pass GRT pin-access and DRT:

| Platform | LEF size | Pin layer | Stride | Pin column needed |
|----------|----------|-----------|--------|-------------------|
| asap7    | 80×80 µm  | M4 (horiz)     | 2 | ~62 µm  |
| nangate45| 280×280 µm| metal3 (horiz) | 2 | ~247 µm |
| sky130hd | 1000×1000 µm | met3 (horiz)| 2 | ~885 µm |

Trying `pin_stride = 1` on nangate45 hit `DRT-0419` warnings (no track
through pin center) followed by `repair_timing` non-convergence; on
sky130hd it hit `[ERROR DRT-0073] No access point for pcie_us/...`
because pin pitch matched the track pitch and the access-point algorithm
couldn't drop a via.

## pcie_us LIB: clock-output modeling (floorplan SIG11)

`gen_phy_lef.py`'s stub liberty must tag the pcie_us clock-source
outputs `clock : true`, **never** `function : "0"`.  The set
`{user_clk, int_qpll1outclk_out, int_qpll1outrefclk_out}` drives real
clock nets inside litepcie_core.  An earlier generator gave every output
`function : "0"`, which constant-folds `pcie_us/user_clk` to 0: STA then
finds no register-to-register paths, and — once the SDC hangs a
`create_clock` on that constant-tied pin — the floorplan-time metrics STA
**segfaults (signal 11)**.  The generator special-cases those three
scalar outputs with `clock : true`; the committed
`designs/<plat>/litepci/phy/lib/pcie_us.lib` are regenerated from it.

**2026-12-23: no constant outputs at all.** The 2026-05 fix (`5e606b6e`) only changed the three clock outputs; the other 734 outputs (data, `user_reset`, all `cfg_*` status/config bits) kept `function : "0"`, so STA treated every one as tie-low. The resizer skips constant drivers (`RepairDesign.cc`: "Exclude tie hi/low cells"), so `rst` (`pcie_us/user_reset`, 505 loads) was never buffered (asap7: 1129 max-slew violations up to 8.8 ns), and constant propagation stopped timing through the logic those outputs feed. The generator now emits functionless outputs (as its docstring always claimed) and the three committed `pcie_us.lib` files drop all 734 `function : "0"` lines; no output carries a function. All three platforms rerun from synthesis. Each data output is now registered on `user_clk`, as in the real hard IP: the generator copies the clock-to-output arc, transition tables and `max_capacitance` of the platform's smallest flop at the corner the flow times (asap7 `DFFHQNx1_ASAP7_75t_R` CLK->QN, RVT TT; nangate45 `DFF_X1` CK->Q, typical; sky130hd `dfxtp_1` CLK->Q, tt 1.8 V), and the library adopts that cell library's units so the tables copy verbatim (`--platforms-dir` points the generator at ORFS `flow/platforms`). Outputs therefore launch timed paths with a real drive, so the resizer sizes `rst` against it. Inputs keep only a 1 fF capacitance (no setup/hold checks). OpenSTA warns `STA-1212 timing group from output port` once per output (the related pin `user_clk` is itself an output); the arcs are built and time correctly (checked on a two-cell test: the macro launches as a flop clocked by `user_clk`). Because `user_clk` is the clock source pin, these registers launch at the root of the tree with zero latency while the core registers they feed are clocked through the whole tree, so every macro -> register path failed hold by about the tree latency (asap7 7975 hold endpoints, nangate45 hold WS −557 ps). All three platforms now time the outputs with `designs/src/common/macro_latency_shift.tcl` at CTS (see the per-platform 2026-12-23 entries).

## SDC topology — one clock + the forwarded-clock feedthrough

litepcie_core exposes `clk` as an *output* port — it's a fanout of
`pcie_us/user_clk`, not the clock source.  Earlier drafts wrote
`create_clock -name sys_clk [get_ports clk]`, which STA silently accepted
but never propagated, producing `No launch/capture paths found` under
sys_clk.  The SDC creates the single user clock on `pcie_us/user_clk`
(the actual driver of the `sys_clk = pcie_clk = clk` chain inside
litepcie_core), so STA times all DMA / TLP register-to-register paths
through the FakeRAMs.

`clk` is the user clock *forwarded off-chip* — a buffered fanout of
pcie_us/user_clk, not a data output.  With `set_output_delay` on
`[all_outputs]` it gets timed as a ~4.9 ns *data* path that walks the
entire CTS clock-distribution buffer tree, producing a spurious ~−2 ns
WNS that dominates the report and that `repair_timing` cannot fix (the
buffers are existing clock buffers).  Fix: model `clk` as a generated
clock —

```tcl
create_generated_clock -name clk_fwd -source [get_pins pcie_us/user_clk] \
    -divide_by 1 [get_ports clk]
```

so the feedthrough is a clock network with launch/capture edges aligned.
Same workaround as `designs/asap7/litedram/constraint.sdc` (LiteX
`user_clk` output port) — a recurring LiteX-family pattern.

## Per-platform PPA + the structural hold-skew limit

### Important: earlier numbers were fictitious

A prior revision of this file tabulated asap7 closing at 3.6 ns with
−0.44 ns TNS.  Those numbers were measured with (a) the **pre-wd_in-fix**
FakeRAM LEFs — per the bsg_fakeram wd_in bug, upper-half `wd_in` pins
were mislabeled OUTPUT, so **half the register→FakeRAM write-data paths
were never timed** — and/or (b) a broken SDC that reported *no paths at
all*.  With the corrected wd_in-fixed LEFs and the working single-clock +
generated-clock SDC, the real timing is substantially harder.  The
numbers below are the honest, measured ones.

Commit `24bbf831` ("Design & flow fixes enabled by the macro recovery")
silently reverted PR #143's entire litepci real-FakeRAM + SDC work back
to mocked memories.  The current state restores #143's logic while
keeping the post-#143 wd_in-fixed SRAM macros and the `phy/` relocation.

### nangate45 / sky130hd — NOT rebuilt; needs reconciliation

These were **not** re-verified in the real-FakeRAM restore.  Their
`constraint.sdc` and `BUILD.bazel` are still the regressed (`24bbf831`)
mocked-memory versions, and their SRAM macros were renamed
(`fakeram45_*` / `fakeram130_*`) by the wd_in-fix reorg so the patcher's
`fakeram_1rw1r_<W>w<D>d_sram` cell names will not resolve until
reconciled (rename the macros back, or teach `inline_fakeram.py` /
`fakeram_<plat>.cfg` the platform-prefixed names).  Until then only
asap7 carries the real-FakeRAM build.

## 2026-06 toolchain upgrade (bazel-orfs 553c1c3 / OpenROAD 299f3015 / yosys 0.64)

The **CTS-0122 fix is now in the OpenROAD pin** (the local patch was dropped), so the
clock tree is built normally — the ~2.2/9.3 ns structural CTS skew that dominated litepci
is gone. **asap7** now closes with a real clock tree: WNS −883 → **+944 ps** (cells +29.7 %,
the cost of a proper clock + repair vs the prior skew-broken state); both ODB-1200
workarounds (`SETUP_MOVE_SEQUENCE`, `SKIP_INCREMENTAL_REPAIR`) **removed** — the resizer bug
is fixed. **nangate45**: both removed, reaches `_final` (its WNS is still dominated by the
pre-existing forwarded-clock SDC quirk — Fmax≈0, unchanged from baseline; not a regression).

## 2026-07 re-validation (bazel-orfs 6c1bbca / OpenROAD b65c274c) — `SKIP_INCREMENTAL_REPAIR` re-added on asap7 + nangate45

Two new-tools issues surfaced (both k8s-verified fixes):

1. **New-resizer `repair_timing` non-convergence → `SKIP_INCREMENTAL_REPAIR = 1` re-added on
   asap7 *and* nangate45.** The 553c1c3 upgrade above removed the skip (ODB-1200 was fixed in
   299f3015). But the b65c274c resizer's post-GRT `repair_timing` **does not converge** on
   litepci's forwarded-clock reg2reg feedthrough: the worst reg2reg path is the LiteX `user_clk`
   off-chip forward (WNS ≈ −898 ps), which is structural (io-feedthrough, not silicon) and
   unrepairable. The pass keeps buffering (~1450 iters/hr, TNS decaying asymptotically) and never
   terminates (killed at ~2 h / iter ~2200 with TNS still hugely negative). With the skip, both
   platforms reach `_final`. NOTE: the asap7 arg had long been *described* in a BUILD.bazel
   comment ("Skip the whole post-GRT repair block") but the argument was never actually set, so
   the flow had been running the (now non-converging) repair the whole time — now set for real.
   Result **asap7 PASS**: 71 328 logic cells (−26.6 % — the omitted repair no longer sprays
   buffers), WNS **+927 ps** (reg2reg met, setup TNS = 0; the +slack is the io-feedthrough),
   Fmax 0.374 GHz.

## Bug workarounds in the real-FakeRAM build

| Knob | Reason |
|------|--------|
| ~~`SETUP_MOVE_SEQUENCE` / `SKIP_INCREMENTAL_REPAIR`~~ | ODB-1200 fixed in OpenROAD 299f3015. Removed on asap7 + nangate45; sky130hd keeps `SETUP_MOVE_SEQUENCE` (split_load-drop) for repair convergence only — see the upgrade section above. |

Note `SKIP_INCREMENTAL_REPAIR = 1` also disables post-GRT hold repair.
That is *not* the cause of the asap7 hold story above — a ~2.2 ns
structural CTS skew is far beyond what data-side hold buffering could
absorb anyway — but it does mean the ~11 k count is fully unrepaired.

## `GDS_ALLOW_EMPTY`

`hightide_design()` defaults to `fakeram.*`. Each platform extends that to
`fakeram.*|pcie_us` so OpenROAD doesn't insist on a GDS body for the PCIe
hard-IP blackbox.

## asap7

**Status**: finishing within the −100 ps target on the 2027Q1 toolchain (2026-12-24, `d44150f7`, registered `pcie_us` outputs + `macro_latency_shift`): setup WS +1189.7 ps, hold WS −60.0 ps, period_min 2410.4 ps.
**Last updated**: 2026-12-23

### Configuration

- `VERILOG_DEFINES` `-D USE_ASAP7_CELLS`, `CORE_UTILIZATION` 75, `PLACE_DENSITY` 0.80, `RTLMP_MIN_CHANNEL_SIZE` `10 10`, `GDS_ALLOW_EMPTY` `fakeram.*|pcie_us`, `CTS_BUF_DISTANCE` 100; `PRE_CTS_TCL` `pre_cts.tcl` (`io_latency_shift` + `_ft`, then `macro_latency_shift sys_clk pcie_us`). Clock 3600 ps on `pcie_us/user_clk`.

### Decisions

#### Real-FakeRAM restore — measured (real FakeRAM, wd_in-fixed, util 75)

| Metric | Value |
|--------|------:|
| Target clk | 3.6 ns |
| Reg-to-reg **setup** | **MET, +0.758 ns** (closes) |
| Setup TNS / violations | −2.39 ns / 3 endpoints |
| Worst setup endpoint | FakeRAM → `mmap_slave_axi_lite_arready` (output-delay-bound I/O port, not a reg path) |
| **Hold** WNS / violations | **−2.22 ns / ~11 300** |
| Clock skew | ~2.2 ns |
| Die area | 0.653 mm² |
| Inst util | 75.3 % |
| Power | 55.4 mW |

**Setup closes; hold is structurally skew-bound.** The fixed LiteX RTL
clocks 20 large DMA/TLP FakeRAMs from a single small clock source —
the `pcie_us/user_clk` blackbox-macro pin.  Those 20 sink macros are
59 % (util 60) – 74 % (util 75) of the core area, so CTS must snake a
deep buffer chain (observed: 3-buffer / 0.21 ns to one macro vs.
25-buffer / 2.94 ns to another) → ~2.2–2.7 ns launch/capture skew →
~11 k hold violations.  This was shown unfixable by every in-scope
lever:

- **Utilization** (60 → 75): die −20 %, setup TNS −75 %, but skew only
  2.7 → 2.2 ns and hold-violation count flat — skew is ~die-size-
  independent.
- **Macro placement** — one tight block (overflows die height),
  balanced perimeter ring (overflows usable edge length), and two-band
  + central clock stripe (bands consume the full die, no stripe) all
  fail the same area/perimeter wall: the macros are too dense to
  co-locate compactly with the single clock-source pin *and* leave room
  for a balanced central clock spine at any util that meets the area
  goal.
- **SDC** — single-clock + generated-clock-feedthrough fixes removed the
  spurious −2 ns WNS but do not touch the physical skew.

So asap7's deliverable is: the design **closes setup** at 3.6 ns and is
**characterized as hold-skew-bound** — a legitimate benchmark result for
this fixed RTL.  Closing hold would require modifying the RTL (a clock
buffer/tree the SoC integrator would normally add), which the benchmark
charter forbids.

##### Knob summary (asap7)

| Platform  | CORE_UTILIZATION | PLACE_DENSITY | MACRO_PLACE_HALO |
|-----------|------------------|---------------|------------------|
| asap7     | 75               | 0.80          | 5 5              |

util 75 is the measured best PPA point; the hold limit is structural and
util-independent, so there is no benefit to trading area for a lower util.

#### 2026-11 toolchain upgrade (bazel-orfs 805ffd68 / OpenROAD 687848dd / yosys 0.68)

- **asap7 PASS** (TC corner now, timing advisory): WS +1097 ps at the 3600 ps clock (io-feedthrough-dominated as always; reg2reg met, TNS 0), 71 916 logic cells (+0.8 % vs 71 328), zero violations. `SKIP_INCREMENTAL_REPAIR` kept (forwarded-clock path remains structural).

#### 2026-12-13 — asap7: input hold fixed with the IO latency helper (`5b232d78`)

The −412 ps hold was input ports timed against an ideal clock. `pre_cts.tcl` now sources `io_latency_shift.tcl` + `io_latency_shift_ft.tcl` (`io_latency_shift sys_clk [0.2 × period] {pcie_clk_p pcie_clk_n}`). NRP `_final`: setup WS **+1547 ps** (TNS 0), hold WS **−27.4 ps** (TNS −121 ps), Fmax 487.1 MHz, power 48.1 mW. Within the −100 ps target.

#### 2026-12-23 — 2027Q1 toolchain: hold miss, `SKIP_INCREMENTAL_REPAIR` removed
- NRP `_final` on bazel-orfs e6f9b6c6 / OpenROAD 19d21ae0 / yosys 0.72 (`63a7b579`, no config change): setup WS +1276.3 ps, **hold WS −184.3 ps** (47 hold violators), sys_clk period_min 2323.7 ps (430 MHz), 76,578 logic cells (+6.5 % vs 71,916), clock skew 550 ps setup / 499 ps hold, **1496 max-slew violations** (the 2026-11 pin had none).
- Worst hold path: `u_storage_9` fakeram → `dma0_reader_axi_tdata[67]` reg. The capture clock passes leaf net `clknet_10_336__leaf_net1208_regs` with 90.6 fF and **820 ps slew** (259 ps of wire delay into `clkbuf_leaf_313`), so the capture clock is ~1.18 ns late; hold repair already chained ~30 `hold*` buffers on the neighbouring input path.
- `SKIP_INCREMENTAL_REPAIR` also skips the post-GRT `repair_design`, which is why the slew violations survive to `_final`. Its two reasons no longer hold: ODB-1200 went away with the resizer rewrite, and the forwarded-clock path that made `repair_timing` spin now has a generated clock (setup +1276 ps). Removed; rerun on NRP. If repair_timing spins again, restore the skip and look at CTS for the long leaf.

- **Rerun without the skip (`cc2cec95`)**: setup WS +1291.3 ps, **hold WS −153.0 ps** (49 violators), sys_clk period_min 2308.7 ps, 76,823 logic cells, 1129 max-slew violations. Post-GRT repair did not clear it.
- **Diagnosis from the `cc2cec95` `6_final.odb`** (PVC artifacts):
  - The slew violators (up to 8.8 ns) are the loads of net `rst`: the `pcie_us` blackbox output `user_reset` drives 505 pins plus the `rst` output port unbuffered. Its placeholder liberty pin has `function : "0"` and no timing or drive data, so the resizer does not buffer it. nangate45 has the same net and liberty and reports 2 slew violations, so this is not what breaks hold.
  - The hold miss is the clock tree. `clkbuf_10_336__f` at (247, 494) µm drives two leaf buffers at y = 804 µm through one unbuffered ~460 µm wire (800 ps slew, 252 ps wire delay), so those leaves' registers get their clock ~1.18 ns after the macro that launches into them. The macro clock leaf `clknet_leaf_2` likewise spans `u_storage_9` (6, 655) and `u_storage_10` (563, 477) from one buffer at (404, 804).
- **Next try**: `CTS_BUF_DISTANCE = 100` (µm) so CTS repeats long clock wires (sky130hd litepci uses 60). If hold still misses, try `CTS_CLUSTER_DIAMETER`.

#### 2026-12-23 — registered `pcie_us` outputs: hold storm, fixed with `macro_latency_shift`
- First run with the `pcie_us` outputs registered on `user_clk` (`d1bae0ff`, plus `CTS_BUF_DISTANCE` 100) **failed in `5_1_grt`**: CTS repair found 7975 hold endpoints (`RSZ-0046`) and inserted 19,842 hold buffers (`RSZ-0032`); GRT then ended with 38 congested gcells (M6 21, M4 10) at 6.31 % total usage (`GRT-0116`).
- Cause: the macro's output registers launch at the clock source pin (0 latency); the registers they feed are clocked ~1 ns later through the tree, so the hold check charges the full tree latency to every macro -> register path. nangate45 shows the same paths (hold WS −557 ps, `pcie_us/user_reset` -> async-set pins).
- Fix (chosen by the user over lowering utilization or dropping the arcs): new helper `designs/src/common/macro_latency_shift.tcl`, run right after `io_latency_shift` at CTS. Per `pcie_us` output it measures the CK->Q arrival and the latest clock latency of the registers it feeds, disables the macro arcs and sets `set_input_delay -max/-min` = CK->Q + latency on the pin (in `4_cts.sdc`). Outputs stay timed as registers on `user_clk`, launched with the core's clock alignment.
- **First version did not work (nangate45 `f7270215`: hold WS −351 ps, setup +6208.5 ps, period_min 3.79 ns, 62,412 cells).** The shift was applied (`pcie_us/user_reset` input delay 0.50 ns), but with the macro arcs disabled OpenSTA computes no delays downstream of the pins: every hold buffer on `user_reset` timed at 0 ps, so hold repair stacked buffers that did nothing. Reproduced on a toy netlist; also confirmed there that an internal-pin input delay adds a launch rather than replacing the arc's. Fixed: keep the arcs, `set_false_path -from pcie_us/user_clk` (the arcs' startpoint) removes the macro's own launches, and the input delays carry the timing; the helper logs a check that no path through a pin still starts at the arc. asap7 and nangate45 resubmitted.
- **asap7 result (`d44150f7`)**: `_final`, **setup WS +1189.7 ps** (TNS 0), **hold WS −60.0 ps** (TNS −0.59 ns), within the −100 ps target. sys_clk period_min 2410.4 ps (414.9 MHz, −4.2 % vs `cc2cec95`'s 2308.7 ps), 76,663 logic cells, 48.4 mW. CTS log: `MACRO_LATENCY_SHIFT ... 734 pins (248 with register loads), latency 0..1471` ps, check `0 pins still launched by the macro arc`; CTS hold repair 798 endpoints / 4784 buffers (was 7975 / 19,842), GRT repair 16 / 16. Max-slew violations 948, worst 2.2 ps over the limit (was 1129, up to 8.8 ns on `rst`): the `rst` net is buffered now. Worst hold: `pcie_us/user_reset` -> `FDPE_10` removal check. Clock skew is still ~1.1 ns. Open: clock 3600 ps vs period_min 2410 ps (ratio 1.49), a PPA candidate.
- **nangate45 result (`d44150f7`)**: `_final`, setup WS **+6200.7 ps**, **hold WS +25.9 ps** (TNS 0; was −351 ps with the disabled arcs, −557 ps unshifted), sys_clk period_min 3.80 ns, 62,333 logic cells, 243.7 mW. CTS log: `MACRO_LATENCY_SHIFT ... 734 pins (248 with register loads), latency 0..0.4064` ns, check 0; CTS hold repair 2716 endpoints / 1910 buffers. 6 max-slew and **267 max-cap** violations (worst 0.70 fF over); nangate45 still has `SKIP_INCREMENTAL_REPAIR`, which also skips the post-GRT `repair_design` (the same cause asap7's 1496 slew violations had). Open: retry without the skip, as on asap7.

### Known issues / open questions

- None.

## nangate45

**Status**: finishing within the −100 ps target at the relaxed 10 ns probe clock (2026-12-24, `d44150f7`, registered `pcie_us` outputs + `macro_latency_shift`): setup WS +6.20 ns, hold WS +25.9 ps, period_min 3.80 ns. Clock not yet tightened to `period_min × 1.10` (~4.2 ns).

### Configuration

- `VERILOG_DEFINES` `-D USE_NANGATE45_CELLS`, `CORE_UTILIZATION` 60, `PLACE_DENSITY` 0.70, `RTLMP_MIN_CHANNEL_SIZE` `30 30`, `GDS_ALLOW_EMPTY` `fakeram.*|pcie_us`, `SKIP_INCREMENTAL_REPAIR` 1; `PRE_CTS_TCL` `pre_cts.tcl` (`macro_latency_shift sys_clk pcie_us`). Clock 10 ns on `pcie_us/user_clk`.

### Decisions

#### 2026-07 re-validation (bazel-orfs 6c1bbca / OpenROAD b65c274c) — nangate45 synth fixed

2. **nangate45 synth was build-broken by an SDC clock-period sed poisoning → `constraint.sdc`
   comment reworded.** ORFS derives the ABC target clock period by grepping the SDC with a naive
   sed (`variables.mk`) that takes the first `-period <n>` / `set clk_period <n>` token in the
   file. The n45 SDC comment quoted a backtick example (`` `-period 10000` ``); the sed captured
   `10000` *with the trailing backtick*, and `echo 10000\` > clock_period.txt` triggered
   unterminated shell command-substitution → make **Error 2**, killing synth before floorplan.
   Reworded the comment (no hyphen-period token, no backtick) so the sed cleanly extracts
   `set clk_period 10`. Result **nangate45 PASS**: 68 910 logic cells (−2.3 %), WNS **+4266 ps**
   (reg2reg met), Fmax 0.174 GHz. (The old baseline's +3 197 480 ps was the 1000× ns/ps
   unit-error artifact.) **Follow-up**: the 10 ns clock is a never-tightened probe value — the
   huge +slack is not meaningful; tighten to `period_min × 1.10` from a routed measurement to get
   a real Fmax.

#### 2026-11 toolchain upgrade (bazel-orfs 805ffd68 / OpenROAD 687848dd / yosys 0.68)

- **nangate45 PASS**: WS +5.87 ns at the relaxed 10 ns probe clock (vs +4.27 ns), **61 140 logic cells (−11.3 % vs 68 910 — a real synth-side improvement from yosys/abc 0.68 + slang; opposite sign to the minimax-n45 +12.3 % growth, so the new synth is a mixed bag per-design)**, zero violations. The `period_min × 1.10` tightening follow-up from 2026-07 still stands.

#### 2026-12-23 — 2027Q1 toolchain (`45d72828`)
- NRP `_final` on bazel-orfs e6f9b6c6 / OpenROAD 19d21ae0 / yosys 0.72, no config change: setup WS **+6.19 ns**, hold WS **+32.3 ps**, sys_clk period_min **3.81 ns** (262 MHz, +8.4 % vs the ~4.13 ns implied by the 2026-11 WS +5.87 ns), 61,242 logic cells, clock skew 277 ps, 2 max-slew violations. Unlike asap7 (hold −153 ps, 1129 slew violations on the same toolchain) nangate45 is clean.

#### 2026-12-23 — registered `pcie_us` outputs (`d1bae0ff`)
- NRP `_final` with the outputs registered on `user_clk`: setup WS +6191.5 ps and period_min 3.81 ns (unchanged), 60,423 logic cells, **hold WS −557.1 ps**. Worst hold path: `pcie_us/user_clk` -> `user_reset` (CK->Q 100 ps) -> buffer tree -> `FDPE_9.Q$_DFF_PP1_/SN` (removal check), while the capture clock reaches that flop ~0.6 ns down the tree. Same cause as asap7; `pre_cts.tcl` (new) applies `macro_latency_shift sys_clk pcie_us` (result under asap7's 2026-12-23 entry).

### Known issues / open questions

- Runs at the relaxed 10 ns probe clock (never tightened; the large positive slack is not a
  meaningful Fmax). Open: tighten to `period_min × 1.10` from a routed measurement.

## sky130hd

**Status**: finishing, within the −100 ps target on the 2027Q1 toolchain with the hand floorplan and `HOLD_SLACK_MARGIN` 0.6 (2026-12-31, `3b80df9e`): setup WS +4808.5 ps, hold WS +363.7 ps at 20 ns, period_min 15.19 ns (65.8 MHz).

### Configuration

- `HOLD_SLACK_MARGIN` 0.6, `VERILOG_DEFINES` `-D USE_SKY130HD_CELLS`, `DIE_AREA` `0 0 7061.04 5059.2`, `CORE_AREA` `5.52 5.44 7055.52 5053.76`, `PLACE_DENSITY` 0.40, `GDS_ALLOW_EMPTY` `fakeram.*|pcie_us`, `SETUP_MOVE_SEQUENCE` `unbuffer,sizeup,swap,buffer,clone`, `CTS_BUF_DISTANCE` 60, `SKIP_ANTENNA_REPAIR_POST_DRT` 1; `PRE_CTS_TCL` `pre_cts.tcl` (`io_latency_shift` + `_ft`, then `macro_latency_shift sys_clk pcie_us`, 2026-12-23), `MACRO_PLACEMENT_TCL` `macros.tcl`, `POST_MACRO_PLACE_TCL` `post_macro_place.tcl`. Clock 20 ns on `pcie_us/user_clk`.

### Decisions

#### 2026-06 toolchain upgrade (bazel-orfs 553c1c3 / OpenROAD 299f3015 / yosys 0.64) — does not route

**sky130hd**: **flagged — does not route on the new tools.** It is the hardest of the three
ports (1000×1000 `pcie_us` + 20 large FakeRAMs on sky130's coarse pitch). The new OpenROAD
299f3015 global router cannot resolve its congestion: at util 30 GRT loops its 30 congestion
iterations indefinitely (~23 h CPU, no convergence); dropping util 30→24 instead hard-fails
with **GRT-0116** after the iteration budget. `SETUP_MOVE_SEQUENCE` (split_load-drop) +
`SKIP_INCREMENTAL_REPAIR` are kept but the blocker is GRT routability, not repair. Recovering
this needs dedicated congestion work (macro re-floorplan, routing-layer adjustment, or a
larger die) beyond the upgrade's flow-knob scope. asap7 + nangate45 litepci both pass.

#### 2026-07 re-validation (bazel-orfs 6c1bbca / OpenROAD b65c274c)

**sky130hd**: still **flagged — does not route** (GRT congestion, unchanged from the 553c1c3
section above; its stage ODBs also bust the Cloudflare cache cap). asap7 + nangate45 pass.

#### 2026-09: sky130hd clock-period parser regression

The sky130hd SDC placed a historical reference-clock example before the real 20 ns
clock-period assignment. The extraction expression in the pinned ORFS revision therefore
returned `10000` with a trailing backtick instead of `20`, stopping the synthesis rule
while generating `clock_period.txt` ([HighTide#238](https://github.com/VLSIDA/HighTide/issues/238)).
The real assignment now precedes the historical note, and the note no longer contains the
parser's conflicting token. This restores synthesis startup only; the later sky130hd GRT
congestion tracked in [HighTide#204](https://github.com/VLSIDA/HighTide/issues/204) is unchanged.

#### 2026-11 toolchain upgrade (bazel-orfs 805ffd68 / OpenROAD 687848dd / yosys 0.68)

- sky130hd remains non-finishing (GRT congestion, pre-existing) — not retried this rung.

#### 2026-11-19 — sky130hd finishes for the first time (2026-11 toolchain upgrade)

- **sky130hd reaches `_final` on the 2026-11 pin** (OpenROAD 687848dd, NRP
  k8s, config `10f3a0c`): the GRT congestion that blocked every close since
  the 2026-06 upgrade no longer manifests — the design routes and finishes
  with no congestion-retune knobs. QoR: 1 030 916 std cells, util 25.6 %,
  Fmax 41.1 MHz (period_min ≈ 24.3 ns), power 209 mW. **Flagged**: setup
  WS −4.33 ns / TNS −19.9 ns over 20 endpoints, hold WS −8.16 ns /
  TNS −4 719 ns over 991 endpoints (advisory per the 2026-11 gate policy;
  the forwarded-clock/hold-skew structural limit documented above is the
  suspected driver — follow up in the PPA pass with the probe-clock and
  `create_generated_clock` treatment that fixed nangate45).

#### 2026-12-09 — sky130hd: IO ports timed against the measured clock latency

- The 2026-11-19 finish failed setup only on register -> output paths
  (worst `u_storage_20` fakeram -> `mmap_slave_axi_lite_arready`, WS
  −4.33 ns) and hold by up to 8.16 ns over 991 endpoints. That is the
  ideal-clock IO trap (coralnpu-sky130hd and partition_c-sky130hd showed
  the same pattern and closed setup once fixed): `constraint.sdc` times the
  ports against a `sys_clk` edge that the clock tree delivers several ns
  later. `pre_cts.tcl` now calls the shared `io_latency_shift` helper
  (base delay 0.2 × period; `pcie_clk_p/n` excluded). Rerun from CTS on
  NRP; record the `IO_LATENCY_SHIFT` summary here when it lands.
- 2026-12-10: also sources `io_latency_shift_ft.tcl` before the first run
  lands. bp_quad-asap7 showed that the base helper leaves register-less
  (feedthrough) outputs unshifted while their inputs move, so every
  input -> output feedthrough loses the latency; LiteX designs carry such
  feedthroughs. The CTS-onward run restarts with the add-on.
- 2026-12-11 (`f7d017bd` run): the helper shifted **0 ports**. sys_clk is
  created on the macro pin `pcie_us/user_clk`; after `clock_tree_synthesis`
  OpenROAD's incremental graph update left the new tree unclocked (every
  register CLK arrival INF), so no latency could be measured. CTS repair saw
  the same unclocked tree. Fixed in `c57d8542`: the ft add-on calls
  `sta::network_changed_non_sdc` after CTS (details in
  `io_latency_shift_ft.tcl`). Candidate upstream bug, not yet filed.
- 2026-12-13 (`c57d8542`, NRP): CTS log `IO_LATENCY_SHIFT clock sys_clk
  base 4: input capture 288 ports, 12.97..14.74; output launch 248 ports,
  11.07..14.74`; feedthrough outputs: 0 ports (litepci has none). Detailed
  route ended at 9 DRC after 64 iterations (~32 h); post-DRT antenna repair
  then resumed from markers, reported 0 DRC / ANT 0 and left nets unrouted
  (`Design has unrouted nets`) — the marker-resume net-dropping bug in
  CLAUDE.md's table. `9da5e0b9` sets `SKIP_ANTENNA_REPAIR_POST_DRT = 1`.
- 2026-12-13 (`9da5e0b9`, NRP): **`_final`**, detailed route converged to
  0 DRC in 2 h 13 min this time. 20 ns clock:

  | metric | 2026-11-19 | `9da5e0b9` |
  |---|---|---|
  | setup WS | −4.33 ns | **+6.20 ns** (TNS 0) |
  | hold WS | −8.16 ns (991 endpoints) | −0.38 ns (TNS −9.99 ns) |
  | period_min / Fmax | — | 13.80 ns / 72.5 MHz |
  | power | — | 209.4 mW |

  Worst setup is now `dma0_reader_axi_tready` (input) -> `u_storage_9`
  fakeram, met. Worst hold is fakeram `u_storage_15` -> register
  `dma1_reader_axi_tdata[18]`, an internal path, not IO. Closes setup;
  the −0.38 ns hold is in the accepted band. Moving on; the clock can
  tighten toward period_min × 1.10 (≈15.2 ns) in the PPA pass.

#### 2026-12-13 — sky130hd: hold margin for the −100 ps target (`5b232d78`)

The previous `_final` closed setup but ended at hold −0.38 ns (TNS −9.99 ns). `HOLD_SLACK_MARGIN 0.4` (ns). NRP `_final`: setup WS **+6.01 ns** (TNS 0), hold WS **−16.6 ps** (one endpoint, TNS −16.6 ps), Fmax 71.5 MHz, power 209.5 mW. Within the −100 ps target.

#### 2026-12-18 — sky130hd: hand macro floorplan, die 95 -> 35.7 mm²

`CORE_UTILIZATION 24` sized a 9737 µm square die (94.8 mm²) for 22.2 mm² of
macros and 2.0 mm² of std cells; RTLMP piled the macros into one corner band
and left most of the die empty. `macros.tcl` now places the 21 macros
(20 fakeram + `pcie_us`) in four R0 rows on a 7061 x 5059 µm die (35.7 mm²):
300 µm channels between rows, 150 µm margin to the core edge, at least 100 µm
between macros in a row, the two 130w1024d macros spanning two rows.
fakeram pins sit on all four edges (mostly N/S), so every channel faces pins
on both sides; `pcie_us` has all 1303 pins on its N edge. `post_macro_place.tcl`
cuts rows 10 µm around each macro (`cut_rows -halo_width_x/y 10`).
`RTLMP_MIN_CHANNEL_SIZE` dropped (macros arrive placed).

Local run through `_grt`: GRT converges (no GRT-0116), final usage 17.5 %
(met1 21.9 %, met2 21.5 %), 21217 congested gcells reported, nearly all on
met1/met2. GRT took 2 h 18 min. Detailed route on NRP.

NRP route stage (`e63f8e55` config, 2026-12-18): **failed** `GRT-0116 Global routing
finished with congestion` at the start of `5_2_route`, which reruns global routing
and gets the same result as the local `_grt` (21217 congested gcells, max overflow
3-4 per gcell on met1/met2, usage 17.5 %). The local `_grt` stage had accepted that
result; the route stage does not. The overflow is local, so the floorplan needs
wider channels or keepouts where it occurs. Not yet retuned.

#### 2026-12-24 — 2027Q1 toolchain: hand floorplan routes, hold miss

- NRP `_final` on bazel-orfs e6f9b6c6 / OpenROAD 19d21ae0 (`05c6af3a`, first sky run with `macro_latency_shift`): setup WS +4817.0 ps (TNS 0), **hold WS −818.7 ps** (298 violators, TNS −84.1 ns), sys_clk period_min 15.18 ns (65.9 MHz), 56,227 logic cells, 190.0 mW, 8465 max-slew / 468 max-cap violations. The hand floorplan now routes: GRT still ends with congestion (GRT-0128, accepted on this pin) but detailed route converges to 0 DRC; 738 antenna nets remain with post-DRT repair skipped.
- Worst hold path: fakeram `u_storage_11` (`r0_clk` at 5.28 ns, clk→Q 1.40 ns) -> `litepciedma1_..._sink_payload_adr[46]`, whose clock arrives at 10.36 ns. CTS built the macro tree 33 buffers deep and the register tree 55–57 (CTS_BUF_DISTANCE 60 µm repeats every long wire on the 7 mm die), and `CTS-0036` reports **0 delay buffers** inserted by macro/register latency balancing, so the fakerams are clocked ~5 ns before the registers they feed (hold skew 10.77 ns).
- CTS hold repair (`-hold_margin 0.4`) inserted 3984 hold buffers and ended at +0.401 ns; the routed result is 1.22 ns worse, and with `SKIP_INCREMENTAL_REPAIR` nothing repairs hold after CTS.
- Fix: `HOLD_SLACK_MARGIN` 0.4 -> 1.5 (ns). Setup has 4.8 ns of reg2reg headroom at the 20 ns clock. Rerun from CTS on NRP. Why the balancer inserts nothing is open; removing `SKIP_INCREMENTAL_REPAIR` (done on asap7) is the next lever if the margin falls short.

- **Margin 1.5 rerun (`75f5bc9d`)**: worse. CTS hold repair could not reach the 1.5 ns margin (`RSZ-0064`, stuck at −1.729 ns on `litepciedma0_writer_table_self_fifo_in_last`) after inserting 16,233 hold buffers (was 3984); routed setup WS +3091.8 ps, **hold WS −1312.3 ps** (128 violators, TNS −102.5 ns), period_min 16.91 ns, 68,476 logic cells. Worst hold: fakeram `u_storage_15` -> `dma1_reader_axi_tdata[0]`, same ~5 ns tree mismatch. Margin reverted to 0.4.
- **Root cause of the 0 delay buffers** (OpenROAD 19d21ae0 `cts/src/LatencyBalancer.cpp`): `buildGraph` starts at the clock net's driver iterm (`pcie_us/user_clk`) and descends through `driverInst->getFirstOutput()->getNet()`. For a multi-output macro that returns the first output in master (LEF) order, which was `cfg_current_speed[0]`, so the walk follows a data net, never reaches the macro and register tree builders, and `CTS-0036` reports 0 delay buffers. Balancing only works when the clock root's cell has the clock as its first output; fakeram has no LIB insertion delay, so nothing else delays the macro tree.
- **Fix**: `gen_phy_lef.py` now moves `PIN user_clk` ahead of every other pin (`clock_pin_first`; geometry unchanged), applied to the committed sky130hd `pcie_us.lef`. The asap7 / nangate45 LEFs have the same order but pass the target, so they stay as they are until their next rerun. Full rerun from synthesis (the LEF feeds the synth ODB). Upstream fix: walk `rootOutputITerm`'s own net for the root node instead of `getFirstOutput()`; not filed yet.

#### 2026-12-29 — sky130hd: LEF reorder changed nothing; `SKIP_INCREMENTAL_REPAIR` removed

- NRP `_final` with `user_clk` first in `pcie_us.lef` (`dc791d6e` config, built before the 2026-12-24 pause and served from cache on the resume): setup WS +4817.0 ps, hold WS −818.7 ps, 56,227 logic cells. Identical to the `05c6af3a` run to 0.1 ps.
- OpenDB keeps LEF pin order (a `read_lef` test lists `user_clk` as the first output now), so the balancer's walk does reach the trees. It still inserts 0 delay buffers: the CTS log prints `CTS-0179 No paths found for pin` for every fakeram `rw0_clk`/`r0_clk` and the register CLK pins it checks (1000-message limit), then `CTS-0036 inserted 0 delay buffers`. STA has no clocked paths to the sinks at that point. This looks like the stale timing graph after CTS on a clock created at a macro output pin, the same thing `io_latency_shift_ft.tcl` fixes with `sta::network_changed_non_sdc` (2026-12-11), but inside `clock_tree_synthesis`, where a wrapper cannot reach. The `getFirstOutput` walk was real but was not the only cause.
- Fix: drop `SKIP_INCREMENTAL_REPAIR` so post-GRT `repair_timing` repairs hold, as asap7 did on this pin (2026-12-23, closed). Its 2026-06 reason was a ~23 h GRT spin on the old RTLMP floorplan. CTS stays cached; rerun from GRT on NRP. If GRT spins, restore the skip.

#### 2026-12-31 — sky130hd: misses hold by 21.6 ps without `SKIP_INCREMENTAL_REPAIR`; margin 0.4 → 0.6

- NRP `_final` (`a3ff0740` config; GRT 47 min with no spin, route ~1.7 h in a 4 CPU / 16Gi pod): setup WS +4818.0 ps, hold WS −121.6 ps, period_min 15.18 ns (65.9 MHz), 57,500 logic cells, 190.7 mW. Max-slew / max-cap violations 4,540 / 167.
- Post-GRT `repair_timing -hold_margin 0.4` found 793 hold endpoints, inserted 879 buffers and finished with hold slack at the margin and no violators. The extracted-RC report then loses ~0.52 ns. The worst path (`litepciedma1_writer_monitor_count[7]` → `..._count_latched[7]`) has launch and capture clocks running down separate ~10.6 ns chains of `clkbuf_16` with zero CRPR, so a few percent of RC difference on either chain shows up as hold.
- Fix: `HOLD_SLACK_MARGIN` 0.4 → 0.6 to cover the measured gap. 1.5 failed on 2026-12-24, but that was before the LEF pin reorder and with `SKIP_INCREMENTAL_REPAIR` still set.

- **Result with margin 0.6 (`3b80df9e`, NRP: GRT 2 CPU / 24Gi, full 4 CPU / 16Gi)**: setup WS **+4808.5 ps**, hold WS **+363.7 ps** (was −121.6 at 0.4), period_min 15.19 ns (65.8 MHz, unchanged), 60,098 logic cells (+4.5 %, hold buffers), 190.6 mW. 4,691 max-slew / 186 max-cap violations (advisory). Passes; the extra 0.2 ns of repair margin bought ~0.49 ns of routed hold.

### Known issues / open questions

- Clock headroom (2026-12-31): period_min 15.19 ns at the 20 ns clock (ratio 1.32). Reported setup WS +4.8 ns is the `pcie_us/user_reset` -> `rst` IO path, whose slack is 0.8 x period − 11.19 ns (fixed 10.54 ns macro latency), so it binds only near 14.0 ns; reg2reg binds at 15.19 ns. Next step is ~16.7 ns (period_min x 1.10), deferred by decision to the post-validation PPA pass.

- CTS latency balancing walks the wrong net when the clock root is a multi-output macro pin that is not the master's first output (OpenROAD 19d21ae0, `LatencyBalancer::buildGraph`); the sky130hd `pcie_us.lef` declares `user_clk` first, but balancing still inserts 0 buffers because STA finds no paths to the sinks (`CTS-0179`, 2026-12-29). Upstream issue not filed.
