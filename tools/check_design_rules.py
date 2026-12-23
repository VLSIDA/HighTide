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


def check_decisions(rep, plat, dpath, build, text, lines):
    """Every (design, platform) pair has its section in
    designs/src/<design>/DECISIONS.md (CLAUDE.md "Build status")."""
    family = dpath.split("/")[0]
    dec = ROOT / "designs" / "src" / family / "DECISIONS.md"
    if not dec.exists():
        rep.add("decisions", dec.relative_to(ROOT), 0,
                f"missing (needed by {plat}/{dpath})")
        return
    # A heading (## to ####) that starts with the platform, alone or in a
    # list such as "### nangate45 / sky130hd -- ...".
    heading = r"^#{2,4} +(?:[\w]+ */ *)*%s\b" % re.escape(plat)
    if not re.search(heading, dec.read_text(), re.M):
        rep.add("decisions", dec.relative_to(ROOT), 0,
                f"no '## {plat}' heading for {plat}/{dpath}")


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
          check_decisions, check_helper_inputs]


def main():
    ap = argparse.ArgumentParser(description=__doc__.split("\n")[0])
    ap.add_argument("--base", help="git ref of the PR base for diff rules")
    args = ap.parse_args()
    rep = Report()
    n = 0
    for plat, dpath, build in design_builds():
        n += 1
        text = build.read_text()
        lines = text.splitlines()
        for chk in CHECKS:
            chk(rep, plat, dpath, build, text, lines)
    if args.base:
        check_diff_rules(rep, args.base)
    for p in rep.problems:
        print(p)
    print(f"checked {n} designs, {len(rep.problems)} problem(s)")
    return 1 if rep.problems else 0


if __name__ == "__main__":
    sys.exit(main())
