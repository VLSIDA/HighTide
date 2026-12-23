#!/usr/bin/env python3
"""Check every (design, platform) pair against the suite's goals, from the
published results index (no bazel, no credentials).

Goals (memory: slack target, 2026-12-13): each pair reaches _final and has
setup and hold worst slack >= -100 ps.

For each pair the index (results/<platform>/<design-path>/latest ->
<sha>/) must hold a timing report:
  - <name>_final_report.json  (finish__timing__{setup,hold}__ws)
  - gt2n: <name>_grt_report.json (globalroute__...; no RCX rules, so the
    final report has no parasitics)
asap7/gt2n report ps, nangate45/sky130hd ns.

Status per pair:
  FAIL   no published result, no timing report, or a slack below target
  STALE  the design's inputs (its BUILD dir, designs/src/<design>, the
         toolchain pins, defs.bzl) changed since the published sha, so the
         numbers describe a configuration that no longer exists
  PASS   otherwise

Usage: tools/check_goals.py [--platform P] [--strict] [--markdown FILE]
Exit 1 on any FAIL (with --strict also on STALE).
"""

import argparse
import concurrent.futures
import json
import os
import pathlib
import re
import subprocess
import sys
import urllib.error
import urllib.request

ROOT = pathlib.Path(__file__).resolve().parent.parent
BASE = os.environ.get("RESULTS_BASE", "https://cache.hightide-benchmarks.dev")
PLATFORMS = ("asap7", "gt2n", "nangate45", "sky130hd")
TARGET_PS = -100.0
PS_SCALE = {"asap7": 1.0, "gt2n": 1.0, "nangate45": 1000.0, "sky130hd": 1000.0}
TOOLCHAIN_INPUTS = ["MODULE.bazel", "bazel-orfs", "defs.bzl", "patches"]


def designs():
    for plat in PLATFORMS:
        for build in sorted((ROOT / "designs" / plat).glob("**/BUILD.bazel")):
            text = build.read_text()
            if "hightide_design(" not in text:
                continue
            call = text[text.index("hightide_design("):]
            m = re.search(r'\bname\s*=\s*"([^"]+)"', call)
            dpath = str(build.parent.relative_to(ROOT / "designs" / plat))
            name = m.group(1) if m else dpath.rsplit("/", 1)[-1]
            yield plat, dpath, name


def fetch(url):
    try:
        # Cloudflare rejects Python's default User-Agent (403).
        req = urllib.request.Request(
            url, headers={"User-Agent": "hightide-check-goals"})
        with urllib.request.urlopen(req, timeout=30) as r:
            return r.read().decode()
    except (urllib.error.URLError, TimeoutError):
        return None


def stale(sha, plat, dpath):
    family = dpath.split("/")[0]
    paths = [f"designs/{plat}/{dpath}", f"designs/src/{family}"]
    paths += TOOLCHAIN_INPUTS
    if subprocess.run(["git", "cat-file", "-e", f"{sha}^{{commit}}"],
                      cwd=ROOT, capture_output=True).returncode:
        return "published sha not in local history"
    r = subprocess.run(["git", "diff", "--name-only", sha, "HEAD", "--"]
                       + paths, cwd=ROOT, capture_output=True, text=True)
    changed = [l for l in r.stdout.split() if l]
    if not changed:
        return None
    tool = [c for c in changed if c.split("/")[0] in TOOLCHAIN_INPUTS]
    return ("toolchain changed" if tool else
            f"{len(changed)} design file(s) changed")


def check(plat, dpath, name):
    row = {"platform": plat, "design": dpath, "sha": "", "setup": None,
           "hold": None, "status": "FAIL", "note": ""}
    sha = (fetch(f"{BASE}/results/{plat}/{dpath}/latest") or "").strip()
    if not sha:
        row["note"] = "no published result"
        return row
    row["sha"] = sha
    if plat == "gt2n":
        rep, prefix = f"{name}_grt_report.json", "globalroute"
    else:
        rep, prefix = f"{name}_final_report.json", "finish"
    raw = fetch(f"{BASE}/results/{plat}/{dpath}/{sha}/{rep}")
    if raw is None:
        row["note"] = f"no {rep} in the published result"
        return row
    try:
        d = json.loads(raw)
    except json.JSONDecodeError:
        row["note"] = f"unreadable {rep}"
        return row
    scale = PS_SCALE[plat]
    for kind in ("setup", "hold"):
        v = d.get(f"{prefix}__timing__{kind}__ws")
        row[kind] = None if v is None else float(v) * scale
    missing = [k for k in ("setup", "hold") if row[k] is None]
    low = [k for k in ("setup", "hold")
           if row[k] is not None and row[k] < TARGET_PS]
    if missing:
        row["note"] = "no " + "/".join(missing) + " slack in report"
    elif low:
        row["note"] = " ".join(f"{k} {row[k]:.1f} ps < {TARGET_PS:.0f}"
                               for k in low)
    else:
        why = stale(sha, plat, dpath)
        row["status"] = "STALE" if why else "PASS"
        row["note"] = why or ""
    return row


def fmt(v):
    return "" if v is None else f"{v:+.1f}"


def main():
    ap = argparse.ArgumentParser(description=__doc__.split("\n")[0])
    ap.add_argument("--platform", choices=PLATFORMS)
    ap.add_argument("--strict", action="store_true",
                    help="also fail on STALE results")
    ap.add_argument("--markdown", help="write a markdown table here")
    args = ap.parse_args()
    pairs = [p for p in designs()
             if not args.platform or p[0] == args.platform]
    with concurrent.futures.ThreadPoolExecutor(16) as ex:
        rows = list(ex.map(lambda p: check(*p), pairs))
    order = {"FAIL": 0, "STALE": 1, "PASS": 2}
    rows.sort(key=lambda r: (order[r["status"]], r["platform"], r["design"]))
    lines = ["| status | platform | design | setup ps | hold ps | result sha | note |",
             "|---|---|---|---:|---:|---|---|"]
    for r in rows:
        lines.append(f"| {r['status']} | {r['platform']} | {r['design']} | "
                     f"{fmt(r['setup'])} | {fmt(r['hold'])} | {r['sha']} | "
                     f"{r['note']} |")
    counts = {s: sum(r["status"] == s for r in rows) for s in order}
    summary = (f"{len(rows)} pairs: {counts['PASS']} pass, "
               f"{counts['STALE']} stale, {counts['FAIL']} fail "
               f"(target: setup and hold >= {TARGET_PS:.0f} ps)")
    text = "\n".join([f"# Design goals", "", summary, ""] + lines) + "\n"
    print(text)
    if args.markdown:
        pathlib.Path(args.markdown).write_text(text)
    bad = counts["FAIL"] + (counts["STALE"] if args.strict else 0)
    return 1 if bad else 0


if __name__ == "__main__":
    sys.exit(main())
