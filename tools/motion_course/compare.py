#!/usr/bin/env python3
"""Compares two motion course recordings number by number: better, worse, changed or the same.

Usage: python3 -I compare.py <before> <after> [--all] [--fail-on-worse] [--force]
       python3 -I compare.py --check <run>
<before> and <after> are run directories, motion.json files or lab logs.
"changed" is a number with no better direction (report.py METRICS). Both must record the same course_version. A run whose meta.json says it rendered on software or drew under MIN_FPS
is refused (exit 3) unless --force: there the frame rate, not the game, decides what was recorded (semi-auto taps merge).
--check prints that verdict for one run (exit 0 valid, 3 invalid).
"""

import argparse
import json
import os
import re
import statistics
import sys

sys.path.append(os.path.dirname(os.path.abspath(__file__)))  # -I leaves the script's own directory off
import report  # noqa: E402


# The client is capped at 60 fps; a clip's clip_fps is the rate its frames were drawn at.
MIN_FPS = 50.0
SOFTWARE = re.compile("llvmpipe|softpipe|lavapipe|swiftshader|software", re.IGNORECASE)


def invalid(path):
    """(achieved fps, why the run cannot be compared) from the meta.json beside a run directory or motion.json.
    A lab log or a lone motion.json has no frame rate to judge: (None, "")."""
    meta_path = os.path.join(path if os.path.isdir(path) else os.path.dirname(os.path.abspath(path)), "meta.json")
    if not os.path.isdir(path) and os.path.basename(path) != "motion.json":
        return None, ""
    try:
        with open(meta_path, errors="replace") as handle:
            meta = json.load(handle)
    except FileNotFoundError:
        return None, "no meta.json: the run did not finish" if os.path.isdir(path) else ""
    except (OSError, ValueError) as error:
        return None, "%s: %s" % (meta_path, error)
    rates = list(meta.get("clip_fps", {}).values())
    fps = statistics.median(rates) if rates else 0.0
    why = []
    renderer = str(meta.get("renderer", ""))
    if not renderer or SOFTWARE.search(renderer):
        why.append("software rendered (%s)" % (renderer or "no renderer named"))
    if fps < MIN_FPS:
        why.append("drew %.1f fps, under %g" % (fps, MIN_FPS))
    return fps, ", ".join(why)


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
    args.add_argument("after", nargs="?")
    args.add_argument("--check", action="store_true", help="only say whether <before> can be compared")
    args.add_argument("--force", action="store_true", help="compare runs that are invalid for comparison")
    args.add_argument("--all", action="store_true", help="print the unchanged numbers too")
    args.add_argument("--fail-on-worse", action="store_true", help="exit 1 when a number is worse or gone")
    opts = args.parse_args()
    if opts.check:
        fps, why = invalid(opts.before)
        rate = "no frame rate" if fps is None else "%.1f fps achieved" % fps
        print("%s: %s" % (rate, "INVALID for comparison: " + why if why else "valid for comparison"))
        return 3 if why else 0
    if opts.after is None:
        args.error("the after run is required")
    refused = False
    for side, path in (("before", opts.before), ("after", opts.after)):
        why = invalid(path)[1]
        if why:
            print("%s run %s is invalid for comparison: %s" % (side, path, why), file=sys.stderr)
            refused = True
    if refused and not opts.force:
        print("not compared: record on a GPU box, or pass --force", file=sys.stderr)
        return 3
    before, after = report.load(opts.before), report.load(opts.after)
    if before["course_version"] != after["course_version"]:
        print("not comparable: course_version %s and %s" % (before["course_version"], after["course_version"]), file=sys.stderr)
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
