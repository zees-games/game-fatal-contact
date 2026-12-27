#!/usr/bin/env python3
"""Compares two motion course recordings number by number: better, worse, changed or the same.

Usage: python3 -I compare.py <before> <after> [--all] [--fail-on-worse] [--force]
       python3 -I compare.py --noise <run> <run> [<run>...]
       python3 -I compare.py --check <run>
<before> and <after> are run directories, motion.json files or lab logs.
"changed" is a number with no better direction (report.py METRICS). Both must record the same course_version. A run whose meta.json says it rendered on software or drew under MIN_FPS
is refused (exit 3) unless --force: there the frame rate, not the game, decides what was recorded (semi-auto taps merge).
--check prints that verdict for one run (exit 0 valid, 3 invalid).

Two live runs of one build differ, by very different amounts per segment: noise.json holds, per segment and number, the change below which
two live runs cannot be told apart (never less than report.py's floor), or null for a number a same-build run does not even always have or
that moves too much to judge: those print "noisy" (with --all). --noise rewrites it from runs of one unchanged build (clean and lagged).
Lab logs repeat exactly and are judged by the floors alone.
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
NOISE = os.path.join(os.path.dirname(os.path.abspath(__file__)), "noise.json")
# Four runs understate the spread of a fifth.
MARGIN = 1.5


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


def measure(paths):
    """noise.json's table from runs of one build: {segment: {number: threshold or None}}, only where the floor is not enough."""
    runs = [report.numbers(report.load(path))[0] for path in paths]
    table = {}
    for segment in sorted({s for run in runs for s in run}):
        for metric, (_better, floor) in report.METRICS.items():
            values = [run.get(segment, {}).get(metric) for run in runs]
            have = [v for v in values if v is not None]
            if not have:
                continue
            spread = max(have) - min(have)
            if len(have) < len(values):
                table.setdefault(segment, {})[metric] = None
            elif spread * MARGIN > floor:
                table.setdefault(segment, {})[metric] = round(spread * MARGIN + 0.005, 2)
    return table


def verdict(metric, before, after, noise):
    better = report.METRICS[metric][0]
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
    args.add_argument("more", nargs="*", help="further runs, for --noise")
    args.add_argument("--noise", action="store_true", help="rewrite noise.json from runs of one build")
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
    if opts.more and not opts.noise:
        args.error("two runs are compared; more are only for --noise")
    refused = False
    paths = [opts.before, opts.after] + opts.more
    for side, path in zip(("before", "after") + ("further",) * len(opts.more), paths):
        why = invalid(path)[1]
        if why:
            print("%s run %s is invalid for comparison: %s" % (side, path, why), file=sys.stderr)
            refused = True
    if refused and not opts.force:
        print("not compared: record on a GPU box, or pass --force", file=sys.stderr)
        return 3
    if opts.noise:
        with open(NOISE, "w") as handle:
            json.dump(measure(paths), handle, indent=1, sort_keys=True)
            handle.write("\n")
        print("wrote %s from %d runs" % (NOISE, len(paths)))
        return 0
    live = all(invalid(path)[0] is not None for path in paths)
    noise = {}
    if live and os.path.isfile(NOISE):
        with open(NOISE) as handle:
            noise = json.load(handle)
    before, after = report.load(opts.before), report.load(opts.after)
    if before["course_version"] != after["course_version"]:
        print("not comparable: course_version %s and %s" % (before["course_version"], after["course_version"]), file=sys.stderr)
        return 2
    a, b = report.numbers(before)[0], report.numbers(after)[0]
    counts = dict.fromkeys(("better", "worse", "changed", "same", "noisy", "gone", "new"), 0)
    print("%-12s %-22s %9s %9s  %s" % ("segment", "number", "before", "after", "verdict"))
    for segment in list(a) + [s for s in b if s not in a]:
        for metric in report.METRICS:
            x, y = a.get(segment, {}).get(metric), b.get(segment, {}).get(metric)
            if x is None and y is None:
                continue
            floor = report.METRICS[metric][1]
            limit = noise.get(segment, {}).get(metric, floor)
            result = "noisy" if limit is None else "new" if x is None else "gone" if y is None else verdict(metric, x, y, limit)
            counts[result] += 1
            if result not in ("same", "noisy") or opts.all:
                print("%-12s %-22s %9s %9s  %s" % (segment, metric, "-" if x is None else "%.2f" % x, "-" if y is None else "%.2f" % y, result))
    total = sum(counts.values())
    if counts["same"] + counts["noisy"] == total:
        print("no change: %d numbers over %d segments (%d of them too noisy to judge)" % (total, len(a), counts["noisy"]))
    else:
        print(", ".join("%d %s" % (n, k) for k, n in counts.items()) + " (%d numbers)" % total)
    return 1 if opts.fail_on_worse and (counts["worse"] or counts["gone"]) else 0


if __name__ == "__main__":
    sys.exit(main())
