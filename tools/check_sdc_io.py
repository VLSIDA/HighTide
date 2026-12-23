#!/usr/bin/env python3
"""Lint IO-delay constraints in every design's constraint.sdc.

CLAUDE.md "IO delays: no unjustified literals": every set_input_delay /
set_output_delay derives from a clock period, and the IO budget stays a
plausible fraction of the cycle. Two checks, grep-level, no toolchain:

  1. clk_io_pct, where set, lies in [MIN_IO_PCT, MAX_IO_PCT]. A larger
     fraction leaves the design less of the period on IO paths, so it
     never "accounts for" clock insertion delay (asap7 lfsr ran at 0.8
     from 2026-04-08 to 2026-12-23 on that misreading; use
     designs/src/common/io_latency_shift.tcl for insertion delay).
  2. The delay value of set_input_delay / set_output_delay references a
     Tcl variable and carries no numeric literal above 1 (a ratio such as
     0.5 is fine; a hard-coded period such as `expr 1500 * $clk_io_pct`
     is not -- asap7 NVDLA partition_a kept 1500 after its clock moved to
     1265 ps).

A deliberate exception is allowed when the line itself, or the comment
line directly above it, contains `sdc-lint: allow` followed by the reason.

Exit status 1 if any violation is found.
"""

import pathlib
import re
import sys

MIN_IO_PCT = 0.05
MAX_IO_PCT = 0.30
ALLOW = "sdc-lint: allow"

IO_PCT_RE = re.compile(r"^\s*set\s+clk_io_pct\s+([0-9.]+)")
DELAY_RE = re.compile(r"^\s*set_(input|output)_delay\s+(.*)$")
NUMBER_RE = re.compile(r"(?<![\w.$])(\d+(?:\.\d+)?)(?![\w.])")


def delay_value(args):
    """Return the delay-value word of a set_*_delay argument string."""
    words = []
    depth = 0
    cur = ""
    for ch in args:
        if ch in "[{":
            depth += 1
        elif ch in "]}":
            depth -= 1
        if ch.isspace() and depth == 0:
            if cur:
                words.append(cur)
                cur = ""
            continue
        cur += ch
    if cur:
        words.append(cur)
    # Skip options (and the argument of options that take one).
    takes_arg = {"-clock", "-reference_pin"}
    i = 0
    while i < len(words):
        w = words[i]
        if w.startswith("-") and not re.match(r"-\d", w):
            i += 2 if w in takes_arg else 1
            continue
        return w
    return None


def check(path, root):
    problems = []
    lines = (root / path).read_text().splitlines()
    for n, line in enumerate(lines, 1):
        code = line.split("#", 1)[0]
        allowed = ALLOW in line or (n > 1 and ALLOW in lines[n - 2])
        m = IO_PCT_RE.match(code)
        if m and not allowed:
            pct = float(m.group(1))
            if not MIN_IO_PCT <= pct <= MAX_IO_PCT:
                problems.append(
                    f"{path}:{n}: clk_io_pct {pct} outside "
                    f"[{MIN_IO_PCT}, {MAX_IO_PCT}]"
                )
        m = DELAY_RE.match(code)
        if m and not allowed:
            value = delay_value(m.group(2))
            if value is None:
                continue
            if "$" not in value:
                problems.append(
                    f"{path}:{n}: set_{m.group(1)}_delay value {value!r} "
                    "is a literal; derive it from a clock period"
                )
                continue
            big = [x for x in NUMBER_RE.findall(value) if float(x) > 1]
            if big:
                problems.append(
                    f"{path}:{n}: set_{m.group(1)}_delay value {value!r} "
                    f"hard-codes {', '.join(big)}; use $clk_period"
                )
    return problems


def main():
    root = pathlib.Path(__file__).resolve().parent.parent
    files = sorted(root.glob("designs/*/**/constraint.sdc"))
    files = [f for f in files if "/src/" not in str(f.relative_to(root))]
    problems = []
    for f in files:
        problems += check(f.relative_to(root), root)
    for p in problems:
        print(p)
    print(f"checked {len(files)} SDC files, {len(problems)} problem(s)")
    return 1 if problems else 0


if __name__ == "__main__":
    sys.exit(main())
