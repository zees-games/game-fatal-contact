#!/usr/bin/env python3
"""Compares two motion course recordings number by number: better, worse, changed or the same.

Usage: python3 -I compare.py <before> <after> [--all] [--fail-on-worse]
<before> and <after> are run directories, motion.json files or lab logs.
"changed" is a number with no better direction (report.py METRICS). Both must record the same course_version.
"""

import argparse
import os
import sys

sys.path.append(os.path.dirname(os.path.abspath(__file__)))  # -I leaves the script's own directory off
import report  # noqa: E402


def verdict(metric, before, after):
    better, noise = report.METRICS[metric]
    delta = after - before
    if abs(delta) <= noise + 1e-9:
        return "same"
    if better == 0:
        return "changed"
    return "better" if delta * better > 0 else "worse"


def main():
    args = argparse.ArgumentParser(description=__doc__.split("\n")[0])
    args.add_argument("before")
    args.add_argument("after")
    args.add_argument("--all", action="store_true", help="print the unchanged numbers too")
    args.add_argument("--fail-on-worse", action="store_true", help="exit 1 when a number is worse or gone")
    opts = args.parse_args()
    before, after = report.load(opts.before), report.load(opts.after)
    if before["course_version"] != after["course_version"]:
        print("not comparable: course_version %s and %s" % (before["course_version"], after["course_version"]))
        return 2
    a, b = report.numbers(before)[0], report.numbers(after)[0]
    counts = dict.fromkeys(("better", "worse", "changed", "same", "gone", "new"), 0)
    print("%-12s %-22s %9s %9s  %s" % ("segment", "number", "before", "after", "verdict"))
    for segment in list(a) + [s for s in b if s not in a]:
        for metric in report.METRICS:
            x, y = a.get(segment, {}).get(metric), b.get(segment, {}).get(metric)
            if x is None and y is None:
                continue
            result = "new" if x is None else "gone" if y is None else verdict(metric, x, y)
            counts[result] += 1
            if result != "same" or opts.all:
                print("%-12s %-22s %9s %9s  %s" % (segment, metric, "-" if x is None else "%.2f" % x, "-" if y is None else "%.2f" % y, result))
    total = sum(counts.values())
    if counts["same"] == total:
        print("no change: %d numbers over %d segments" % (total, len(a)))
    else:
        print(", ".join("%d %s" % (n, k) for k, n in counts.items()) + " (%d numbers)" % total)
    return 1 if opts.fail_on_worse and (counts["worse"] or counts["gone"]) else 0


if __name__ == "__main__":
    sys.exit(main())
