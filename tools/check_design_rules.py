#!/usr/bin/env python3
"""Static checks that every design's configuration follows the suite rules.

Grep-level, no toolchain, no bazel: runs in seconds on every PR
(.github/workflows/lint-designs.yml). Each rule below came from a real
failure; the docstring of each check says which.

Usage:
  tools/check_design_rules.py              # whole tree
  tools/check_design_rules.py --base REF   # also the diff-based rules
                                           # (routing layers never lowered,
                                           # no CRLF in changed files)

A deliberate exception carries `design-lint: allow <rule> <reason>` on the
offending line or the line above it. Exit status 1 on any violation.

IO-delay rules live in tools/check_sdc_io.py; FakeRAM rules in
tools/check_sram_lef.sh / check_sram_cfg.py.
"""

import argparse
import pathlib
import re
import subprocess
import sys

ROOT = pathlib.Path(__file__).resolve().parent.parent
PLATFORMS = ("asap7", "gt2n", "nangate45", "sky130hd")

# Platform default MAX_ROUTING_LAYER (ORFS flow/platforms/<p>/config.mk).
# A design may raise it, never lower it (user rule: never reduce routing
# layers to save DRT memory). gt2n has no platform default: each design
# sets it, and the --base rule keeps it from going down.
ROUTING_LAYERS = {
    "asap7": ["M1", "M2", "M3", "M4", "M5", "M6", "M7", "M8", "M9"],
    "nangate45": [f"metal{i}" for i in range(1, 11)],
    "sky130hd": ["li1", "met1", "met2", "met3", "met4", "met5"],
    "gt2n": [f"M{i}" for i in range(1, 14)],
}
ROUTING_DEFAULT = {"asap7": "M7", "nangate45": "metal10", "sky130hd": "met5"}

# Knobs that disable part of the flow. Each needs a comment saying why,
# next to it, so the reason survives the next toolchain bump (when the
# workaround may be removable).
WORKAROUND_KNOBS = re.compile(
    r'"(SKIP_[A-Z_]+|SETUP_MOVE_SEQUENCE|PWR_NETS_VOLTAGES|GND_NETS_VOLTAGES'
    r'|MAX_REPAIR_ANTENNAS_ITER_DRT)"\s*:'
)


class Report:
    def __init__(self):
        self.problems = []

    def add(self, rule, path, line, msg, lines=None):
        if lines is not None and line:
            here = lines[line - 1]
            above = lines[line - 2] if line > 1 else ""
            tag = f"design-lint: allow {rule}"
            if tag in here or tag in above:
                return
        loc = f"{path}:{line}" if line else str(path)
        self.problems.append(f"{loc}: [{rule}] {msg}")


def design_builds():
    """Yield (platform, design_path, BUILD path) for each hightide_design."""
    for plat in PLATFORMS:
        for build in sorted((ROOT / "designs" / plat).glob("**/BUILD.bazel")):
            text = build.read_text()
            if "hightide_design(" not in text:
                continue
            rel = build.parent.relative_to(ROOT / "designs" / plat)
            yield plat, str(rel), build


def arg_value(text, key):
    m = re.search(r'"%s"\s*:\s*"([^"]*)"' % key, text)
    return m.group(1) if m else None


def line_of(lines, pattern):
    for i, l in enumerate(lines, 1):
        if re.search(pattern, l):
            return i
    return 0


def check_fill_cells(rep, plat, dpath, build, text, lines):
    """FILL_CELLS is never overridden: oversized dies are fixed by sizing
    the die, not by dropping filler (gt2n, 2026-12)."""
    n = line_of(lines, r'"FILL_CELLS"\s*:')
    if n:
        rep.add("fill-cells", build.relative_to(ROOT), n,
                "FILL_CELLS override; keep the platform fill and fix the die size",
                lines)


def check_routing_floor(rep, plat, dpath, build, text, lines):
    """MAX_ROUTING_LAYER never below the platform default."""
    val = arg_value(text, "MAX_ROUTING_LAYER")
    n = line_of(lines, r'"MAX_ROUTING_LAYER"\s*:')
    if plat == "gt2n":
        if val is None:
            rep.add("routing-layers", build.relative_to(ROOT), 0,
                    "gt2n design without MAX_ROUTING_LAYER (no platform default)")
        return
    if val is None:
        return
    order = ROUTING_LAYERS[plat]
    if val not in order:
        rep.add("routing-layers", build.relative_to(ROOT), n,
                f"unknown {plat} layer {val!r}", lines)
    elif order.index(val) < order.index(ROUTING_DEFAULT[plat]):
        rep.add("routing-layers", build.relative_to(ROOT), n,
                f"MAX_ROUTING_LAYER {val} below the {plat} default "
                f"{ROUTING_DEFAULT[plat]}; never reduce routing layers", lines)


def check_workaround_comments(rep, plat, dpath, build, text, lines):
    """Flow-disabling knobs carry a reason (a comment on the line or within
    the four lines above), so the next toolchain bump can tell whether the
    workaround is still needed (CLAUDE.md workaround table)."""
    for i, l in enumerate(lines, 1):
        m = WORKAROUND_KNOBS.search(l.split("#", 1)[0])
        if not m:
            continue
        window = lines[max(0, i - 5):i]
        if any("#" in w for w in window):
            continue
        rep.add("workaround-reason", build.relative_to(ROOT), i,
                f"{m.group(1)} without a comment saying why (and which "
                "CLAUDE.md workaround row it belongs to)", lines)


PLATFORM_ORDER = ("asap7", "nangate45", "sky130hd", "gt2n")
SECTION_PARTS = ("### Configuration", "### Decisions",
                 "### Known issues / open questions")


def check_decisions_files(rep, targets):
    """designs/src/<design>/DECISIONS.md follows one regular layout (the
    template is designs/src/gemmini/DECISIONS.md):

      # <design> Design Decisions
      ## <design-wide topics>          (any number, all before platforms)
      ## asap7 / ## nangate45 / ## sky130hd / ## gt2n
                                       (one per targeted platform, in that
                                        order, nothing else at ## after)
        **Status**: ...
        ### Configuration
        ### Decisions                  (dated entries live here)
        ### Known issues / open questions

    Entries appended as new top-level sections after the platform sections
    (2026-12 audit: cnn, floonoc, gemmini, litedram, vortex, bp_processor)
    made the per-platform history impossible to read in one place."""
    for family, plats in sorted(targets.items()):
        dec = ROOT / "designs" / "src" / family / "DECISIONS.md"
        rel = dec.relative_to(ROOT)
        if not dec.exists():
            rep.add("decisions", rel, 0,
                    f"missing (needed by {', '.join(sorted(plats))})")
            continue
        lines = dec.read_text().splitlines()
        heads = [(i, l) for i, l in enumerate(lines, 1)
                 if l.startswith("## ")]
        seen = []
        for i, l in heads:
            name = l[3:].strip()
            if name in PLATFORM_ORDER:
                if name in seen:
                    rep.add("decisions", rel, i, f"second '## {name}' section")
                seen.append(name)
            elif seen:
                rep.add("decisions", rel, i,
                        f"'{l}' after the platform sections; move it into "
                        "its platform's ### Decisions (or before the "
                        "platform sections if design-wide)")
        for plat in sorted(plats, key=PLATFORM_ORDER.index):
            if plat not in seen:
                rep.add("decisions", rel, 0, f"no '## {plat}' section")
        order = [p for p in PLATFORM_ORDER if p in seen]
        firsts = list(dict.fromkeys(seen))
        if firsts != order:
            rep.add("decisions", rel, 0,
                    f"platform sections in order {firsts}; expected {order}")
        # Body of each platform section: Status + the three subsections.
        bounds = [i for i, _ in heads] + [len(lines) + 1]
        for k, (i, l) in enumerate(heads):
            name = l[3:].strip()
            if name not in PLATFORM_ORDER:
                continue
            body = lines[i:bounds[k + 1] - 1]
            status = [b for b in body if b.startswith("**Status**:")]
            if len(status) != 1:
                rep.add("decisions", rel, i,
                        f"'## {name}' has {len(status)} **Status**: lines; "
                        "keep one current line (history goes in Decisions)")
            for part in SECTION_PARTS:
                if part not in (b.rstrip() for b in body):
                    rep.add("decisions", rel, i, f"'## {name}' has no '{part}'")


KNOB_RE = re.compile(r"`([A-Z][A-Z0-9_]{3,})\s*=\s*([^`]*)`"
                     r"|^\|\s*`([A-Z][A-Z0-9_]{3,})`\s*\|\s*`?([^|`]*?)`?\s*\|")
CLOCK_RE = re.compile(r"^- Clock:\s*`([0-9.]+)\s*(ps|ns)`")


def build_facts(family, plat):
    """Knob values and clock periods of every variant of a family on a
    platform: {KNOB: set(values)}, set(clock periods)."""
    knobs, clocks = {}, set()
    base = ROOT / "designs" / plat
    dirs = [d for d in [base / family] if d.is_dir()]
    srcs = [build for build in
            (sorted(dirs[0].glob("**/BUILD.bazel")) if dirs else [])]
    # Family-wide argument dicts loaded by the BUILDs (bp_processor's
    # BP_COMMON_ARGS lives in designs/src/<family>/defs.bzl).
    shared = ROOT / "designs" / "src" / family / "defs.bzl"
    texts = [b.read_text() for b in srcs]
    if shared.exists():
        texts.append(shared.read_text())
    for text in texts:
        for k, v in re.findall(r'"([A-Z][A-Z0-9_]+)"\s*:\s*"([^"]*)"', text):
            knobs.setdefault(k, set()).add(v.strip())
        # sources = {"PRE_CTS_TCL": [":pre_cts.tcl"], ...}: the file name.
        for k, v in re.findall(
                r'"([A-Z][A-Z0-9_]+)"\s*:\s*\[\s*"[^"]*:([^"]+)"', text):
            knobs.setdefault(k, set()).add(v.strip())
    for build in srcs:
        sdc = build.parent / "constraint.sdc"
        if sdc.exists():
            for v in re.findall(r"^set\s+clk_period\s+([0-9.]+)",
                                sdc.read_text(), re.M):
                clocks.add(float(v))
            for v in re.findall(r"create_clock\b.*-period\s+([0-9.]+)",
                                sdc.read_text()):
                clocks.add(float(v))
    return knobs, clocks


def check_decisions_config(rep, targets):
    """### Configuration states what the BUILD and SDC hold *now*: every
    `KNOB = value` / `| `KNOB` | value |` it names must equal the knob in
    the platform's BUILD.bazel (any variant), and `- Clock: `N ps|ns`` must
    be a clock period in its constraint.sdc. History goes in ### Decisions.
    (2026-12 audit: vortex-asap7 still said 1100 ps / MACRO_PLACE_HALO 5 5,
    gemmini-gt2n a +67 ps input delay removed on 2026-12-06.)"""
    for family, plats in sorted(targets.items()):
        dec = ROOT / "designs" / "src" / family / "DECISIONS.md"
        if not dec.exists():
            continue
        rel = dec.relative_to(ROOT)
        lines = dec.read_text().splitlines()
        plat = None
        in_cfg = False
        for i, l in enumerate(lines, 1):
            if l.startswith("## "):
                name = l[3:].strip()
                plat = name if name in plats else None
                in_cfg = False
                continue
            if l.startswith("### "):
                in_cfg = plat is not None and l.strip() == "### Configuration"
                if in_cfg:
                    knobs, clocks = build_facts(family, plat)
                continue
            if not in_cfg or l.startswith("####"):
                if l.startswith("####"):
                    in_cfg = False
                continue
            for m in KNOB_RE.finditer(l):
                k = m.group(1) or m.group(3)
                v = (m.group(2) if m.group(1) else m.group(4)).strip()
                v = v.strip('"')
                if k not in knobs:
                    rep.add("decisions-config", rel, i,
                            f"{plat}: Configuration names {k} = {v!r}, "
                            "which the BUILD does not set")
                elif v not in knobs[k]:
                    rep.add("decisions-config", rel, i,
                            f"{plat}: Configuration says {k} = {v!r}; BUILD "
                            f"has {' / '.join(sorted(knobs[k]))}")
            m = CLOCK_RE.match(l)
            sdc_ps = plat in ("asap7", "gt2n")
            if m:
                val = float(m.group(1))
                if m.group(2) == "ns" and sdc_ps:
                    val *= 1000
                elif m.group(2) == "ps" and not sdc_ps:
                    val /= 1000
            if m and not any(abs(val - c) < 1e-6 for c in clocks):
                rep.add("decisions-config", rel, i,
                        f"{plat}: Configuration clock {m.group(1)} {m.group(2)}"
                        f" not in constraint.sdc ({sorted(clocks)})")


def check_helper_inputs(rep, plat, dpath, build, text, lines):
    """A design Tcl script that sources a shared helper must list it as a
    bazel input of that stage, or the sandbox (and every k8s pod) lacks
    the file: io_latency_shift users need it in stage_data."""
    for tcl in sorted(build.parent.glob("*.tcl")):
        for i, l in enumerate(tcl.read_text().splitlines(), 1):
            code = l.split("#", 1)[0]
            m = re.search(r"\bsource\s+(designs/src/\S+\.tcl)", code)
            if not m:
                continue
            helper = m.group(1)
            pkg, name = helper.rsplit("/", 1)
            label = f"//{pkg}:{name}"
            if label not in text and f'"{helper}"' not in text:
                rep.add("helper-input", tcl.relative_to(ROOT), i,
                        f"sources {helper} but {build.relative_to(ROOT)} "
                        f"does not list {label}")


def changed_files(base):
    out = subprocess.run(
        ["git", "diff", "--name-only", "--diff-filter=AM", f"{base}...HEAD"],
        cwd=ROOT, capture_output=True, text=True, check=True).stdout
    return [p for p in out.split() if p]


def file_at(base, path):
    r = subprocess.run(["git", "show", f"{base}:{path}"], cwd=ROOT,
                       capture_output=True, text=True)
    return r.stdout if r.returncode == 0 else None


def check_diff_rules(rep, base):
    """Diff-based rules against the PR base:
    - routing-layers: no design's MAX_ROUTING_LAYER goes down (covers gt2n,
      which has no platform default to compare against);
    - crlf: files a change touches are LF (CRLF is converted when a design
      is rerun anyway; unchanged files keep their cache keys)."""
    for path in changed_files(base):
        p = ROOT / path
        if not p.is_file():
            continue
        if path.startswith("designs/") and path.endswith("BUILD.bazel"):
            plat = path.split("/")[1]
            new = arg_value(p.read_text(), "MAX_ROUTING_LAYER")
            old_text = file_at(base, path)
            old = arg_value(old_text, "MAX_ROUTING_LAYER") if old_text else None
            order = ROUTING_LAYERS.get(plat)
            if order and old in order and new in order and \
                    order.index(new) < order.index(old):
                rep.add("routing-layers", path, 0,
                        f"MAX_ROUTING_LAYER lowered {old} -> {new}")
        if path.startswith(("designs/", "tools/", "defs.bzl")):
            data = p.read_bytes()
            if b"\0" not in data[:8192] and b"\r\n" in data:
                rep.add("crlf", path, 0, "CRLF line endings in a changed file")


CHECKS = [check_fill_cells, check_routing_floor, check_workaround_comments,
          check_helper_inputs]


def main():
    ap = argparse.ArgumentParser(description=__doc__.split("\n")[0])
    ap.add_argument("--base", help="git ref of the PR base for diff rules")
    args = ap.parse_args()
    rep = Report()
    n = 0
    targets = {}
    for plat, dpath, build in design_builds():
        n += 1
        text = build.read_text()
        lines = text.splitlines()
        for chk in CHECKS:
            chk(rep, plat, dpath, build, text, lines)
        targets.setdefault(dpath.split("/")[0], set()).add(plat)
    check_decisions_files(rep, targets)
    check_decisions_config(rep, targets)
    if args.base:
        check_diff_rules(rep, args.base)
    for p in rep.problems:
        print(p)
    print(f"checked {n} designs, {len(rep.problems)} problem(s)")
    return 1 if rep.problems else 0


if __name__ == "__main__":
    sys.exit(main())
