# minimax Design Decisions

Per-platform notes on tuning, workarounds, and platform-specific quirks for `minimax` (RV32I core, SystemVerilog → sv2v).  See `CLAUDE.md` (root) for the canonical upstream-bug index.

## Hermetic RTL sourcing (2026-07, gallery-style)

`minimax.v` is generated hermetically by Bazel — upstream SystemVerilog
(`gsmecher/minimax @ cb62251`, via `@minimax_src`) lowered to Verilog-2005 by
**sv2v pinned to the v0.0.13 prebuilt release binary** (`@sv2v`), instead of
building sv2v from an unpinned Haskell Stack checkout of `master` in
`dev/setup.sh`. The `:gen_minimax` genrule + `:rtl` alias replace the
submodule + `setup.sh`; consumers keep the stable `//designs/src/minimax:rtl`
label. sv2v is deterministic, so the output is byte-reproducible. The only
diff vs the previously-committed `minimax.v` is sv2v's internal stream-lowering
temp names (`_sv2v_strm_<hash>`), which differ across sv2v versions but do not
affect synthesis: **asap7 `_final` QoR is byte-identical to the results.html
baseline** (area, cells, slack, Fmax, power).

A small RISC-V core (~10–20k stdcells, no macros).  Used as a real-RTL smoke test on every platform.

## asap7

**Status**: finishing — 2026-12-23 2027Q1 toolchain (`6a910b87`): setup WS +9.8 ps, hold WS +51.7 ps on the 1140 ps clock (period_min 1130 ps, 885 MHz); meets the −100 ps slack target
**Last updated**: 2026-12-23 (commit `6a910b87`)

### Configuration
- `CORE_UTILIZATION = 65` — packs std cells tight; design fits at higher util than typical for asap7
- `PLACE_DENSITY = 0.7`
- `CORE_ASPECT_RATIO = 1.0`, `CORE_MARGIN = 4`
- Clock: `1140 ps` (TC period_min 1034 ps × 1.10)

### Decisions
- **2026-05-01 `49c7aee5`**: clock relaxed from 400 ps → 900 ps in PR #108.  Old 400 ps was ~50% of the design's actual capability; period_min after FP was ~750 ps and the resizer chased 2000+ violators on every build.  900 ps (vs naive 800 ps) chosen because synthesis becomes less aggressive at relaxed targets, drifting period_min upward — 900 ps is the first round number that closes cleanly.
- **2026-06-04**: validated on the bazel-orfs 553c1c3 / OpenROAD 299f3015 / yosys 0.64 upgrade. WNS +4.8 → −1.49 ps on the 900 ps clock (achievable-period +0.7%, i.e. Fmax change <1% — within the ~5% tolerance); 16799 logic cells, util 66.3%. The new resizer leaves a single endpoint ~1.5 ps short; not re-tuned since clawing it back via lower util would cost more die area than the sub-1% Fmax gain is worth. No SDC/RTL change.
- **2026-11 toolchain upgrade (bazel-orfs 805ffd68 / OpenROAD 687848dd / yosys 0.68.bcr.2; Bazel 9.1.1; asap7 corner BC->TC)**: finishes at TC; 17628 logic cells (+4.9% vs 16799 -- borderline, the resizer works harder at the slow corner). period_min 1034 ps (Fmax 967 MHz), WNS -134 ps vs the BC-era 900 ps SDC -- advisory; constraint re-derivation at TC pending.
- **2026-11-19 bazeltuner sweep — null result, baseline kept**: a
  12-trial CLK(650–1050)×UTIL(50–80)×DENSITY(0.60–0.82) campaign landed
  every trial within 2.5 % of the same fmax; the best (750/50/0.66,
  verified at final) and the committed baseline (900/65/0.70) are
  *identical* at 0.9670 GHz (period_min ≈ 1034 ps), with the "winner"
  +30 % area / +23 % power. minimax is RTL-bound (bit-serial critical
  loop) — placement/clock knobs cannot move its fmax, so the baseline
  config is already optimal. Flag: the committed 900 ps SDC is 134 ps
  below the real floor (final WS −134 ps on the 2026-11 pin); a clean
  close would need the clock retargeted to ~1140 ps (period_min × 1.10)
  — left for the PPA pass since timing gates are advisory this upgrade.
- **2026-12-18 `88f02be2` — clock 900 -> 1140 ps for the -100 ps target.** 1140 ps = TC period_min (1034 ps) x 1.10. Local `_final`: setup WS **-15.0 ps** (TNS -1.17 ns), hold WS **+50.5 ps**, period_min 1155 ps (866 MHz; synthesis eases off at the relaxed target, as the 2026-05 note predicted), 16,523 logic cells, 0 slew/cap violations.
- **2026-12-23 `6a910b87` — 2027Q1 toolchain (bazel-orfs e6f9b6c6 / OpenROAD 19d21ae0 / yosys 0.72), k8s.** No config change. Setup WS **+9.8 ps** (was −15.0), hold WS **+51.7 ps**, period_min 1130 ps (885 MHz, +2.2 % vs 1155 ps), 16,448 logic cells (−0.5 %). Within the ~5 % QoR rule.

### Known issues / open questions
- None.


## nangate45

**Status**: finishing — 2027Q1 toolchain (`3aa9c6cf`): setup WS −3.0 ps, hold WS +104.9 ps on the 1.6 ns clock (period_min 1.60 ns, 624 MHz)
**Last updated**: 2026-12-23 (commit `3aa9c6cf`)

### Configuration
- `CORE_UTILIZATION = 60`
- `PLACE_DENSITY = 0.7`
- `CORE_ASPECT_RATIO = 1.0`, `CORE_MARGIN = 6`
- Clock: `1.6 ns`

### Decisions
- **2026-05-01 `49c7aee5`**: clock relaxed from 0.8 ns → 1.6 ns in PR #108.  Same shape as asap7 — original constraint was ~50% of achievable Fmax.
- **2026-06-04**: validated on the bazel-orfs 553c1c3 / OpenROAD 299f3015 / yosys 0.64 upgrade. WNS +9.9 → −1.51 ps on the 1.6 ns clock (achievable-period +0.07%, Fmax change <1% — within tolerance); 13795 logic cells, util 62.5%. Single endpoint ~1.5 ps short; not re-tuned (same rationale as asap7). No SDC/RTL change.
- **2026-11 toolchain upgrade (bazel-orfs 805ffd68 / OpenROAD 687848dd / yosys 0.68.bcr.2; Bazel 9.1.1; asap7 corner BC->TC)**: finishes, timing flat (WNS +0.01 ns, period_min 1.59 ns) but **15487 logic cells, +12.3% vs 13795 -- FLAGGED**. Growth is synthesis-side (15372 cells already at 1_synth), i.e. yosys/abc 0.68 mapping, same class as the yosys-0.64 vortex growth; post-synth stages add <1%. Not knob-chased on this small design; watch whether it is systematic across nangate45 as the validation ladder climbs.

- **2026-12-23 `3aa9c6cf` — 2027Q1 toolchain (bazel-orfs e6f9b6c6 / OpenROAD 19d21ae0 / yosys 0.72), k8s.** No config change. Setup WS **−3.0 ps**, hold WS +104.9 ps, period_min 1.60 ns (624 MHz, −0.6 % vs 1.59 ns). **13,866 logic cells**, −10.5 % vs the flagged 15,487 and +0.5 % vs the pre-0.68 13,795, so yosys 0.72 removed the 0.68 mapping growth. Within the ~5 % QoR rule; the flag is cleared.

### Known issues / open questions
- None. (The yosys 0.68 logic-cell growth is gone on 0.72: 13,866 cells.)


## sky130hd

**Status**: finishing — 2027Q1 toolchain (`35290ef1`): setup WS +219.4 ps, hold WS +445.0 ps on the 8.9 ns clock, period_min 8.68 ns (115 MHz); meets the −100 ps target
**Last updated**: 2026-12-23 (commit `35290ef1`)

### Configuration
- `CORE_UTILIZATION = 40`
- `PLACE_DENSITY = 0.6`
- `CORE_ASPECT_RATIO = 1.0`, `CORE_MARGIN = 12`
- Clock: `8.9 ns` (period_min 8.13 ns x 1.10)

### Decisions
- **2026-05-01 `49c7aee5`**: clock relaxed from 4 ns → 8 ns in PR #108.  sky130hd's coarse pitches and slower std cells push period_min above the original target by ~2×.
- **2026-06-04**: validated on the bazel-orfs 553c1c3 / OpenROAD 299f3015 / yosys 0.64 upgrade. WNS +310 → +263 ps on the 8 ns clock (still comfortably positive; achievable-period change <1%); 6760 logic cells, util 46.5%. No change needed.
- **2026-11 toolchain upgrade (bazel-orfs 805ffd68 / OpenROAD 687848dd / yosys 0.68.bcr.2; Bazel 9.1.1; asap7 corner BC->TC)**: clean, 6915 logic cells (+2.3%), WNS -0.01 ns (the known marginal single endpoint), period_min 8.01 ns (Fmax 125 MHz).

- **2026-12-23 `651d3c78` — 2027Q1 toolchain (bazel-orfs e6f9b6c6 / OpenROAD 19d21ae0 / yosys 0.72), k8s.** No config change. Setup WS **−133.9 ps**, hold WS +447.8 ps, period_min 8.13 ns (123 MHz, −1.5 % vs 8.01 ns), 6,969 logic cells (+0.8 %). QoR is within the ~5 % rule, but the 8 ns clock had no guardband (it sat at period_min since the 2026-11 pin), so the small drift misses the −100 ps target.
- **2026-12-23 — clock 8 -> 8.9 ns** (period_min 8.13 ns x 1.10, the suite's freq-push recipe; same fix as asap7's 900 -> 1140 ps on 2026-12-18).
- **2026-12-23 8.9 ns result (NRP, `35290ef1`)**: setup WS **+219.4 ps**, hold WS +445.0 ps, period_min **8.68 ns** (115 MHz), 6,915 logic cells. Synthesis eased off at the looser target (period_min 8.13 -> 8.68 ns, as on asap7 and sha3-asap7), so the ×1.10 rule does not converge downward here; accepted as closed at set/period_min = 1.03.

### Known issues / open questions
- None.


## gt2n

**Status**: finishing
**Last updated**: 2026-08-17 (commit `934f62f7`)

### Configuration
- `CORE_UTILIZATION = 60`, `PLACE_DENSITY = 0.7`
- `CORE_ASPECT_RATIO = 1.0`, `CORE_MARGIN = 4`
- `MAX_ROUTING_LAYER = M11`, `MIN_CLK_ROUTING_LAYER = M4`
- `TNS_END_PERCENT = 100`
- Clock: `780 ps` (Fmax 1.28 GHz)

### Decisions
- Reaches `_final` with 0 DRC violations.

### Known issues / open questions
- None.
