#!/usr/bin/env python3
"""Prints a motion course weapons run's weapon and hand numbers, and compares two runs.

Usage: python3 -I weapon_report.py <weapons.json> [before.json]

The input is what weapons.gd's judge_run() leaves: {"course_version", "fps", "planned": [segment],
"clips": {segment: {"weapon", "action", "frames", "verdict": {"worst", "counts", "fail"}}}}. The verdicts are
tools/anim_review_judge.gd's (docs/anim-review.md). Exit 1: a clip fails or a planned one was not recorded;
exit 2: unreadable input, or runs of different course versions.
"""

import json
import sys

COLUMNS = [("hand_error", "hand"), ("support_off", "offhand"), ("intersect", "inside"), ("cut", "cut"),
           ("pop_m", "pop m"), ("pop_deg", "pop deg"), ("muzzle_off", "muzzle")]
# A change smaller than this is run-to-run noise (metres; degrees for pop_deg).
NOISE = 0.005
NOISE_DEG = 1.0


def load(path):
    try:
        with open(path) as handle:
            run = json.load(handle)
        run["planned"], run["clips"], run["course_version"]
    except (OSError, ValueError, KeyError) as error:
        print(f"weapon_report: cannot read {path}: {error!r}", file=sys.stderr)
        sys.exit(2)
    return run


def recorded(run):
    return {name: clip for name, clip in run["clips"].items() if clip.get("frames") and "verdict" in clip}


def table(run):
    clips = recorded(run)
    print(f"== weapons and hands, course v{run['course_version']}, {len(clips)}/{len(run['planned'])} clips ==")
    print(f"{'clip':<36}{'frames':>7}" + "".join(f"{head:>9}" for _, head in COLUMNS) + "  fails")
    for name in run["planned"]:
        if name not in clips:
            print(f"{name:<36}  NOT RECORDED")
            continue
        worst = clips[name]["verdict"]["worst"]
        cells = "".join(f"{worst[key]:>9.3f}" if key in worst else f"{'-':>9}" for key, _ in COLUMNS)
        print(f"{name:<36}{len(clips[name]['frames']):>7}{cells}{len(clips[name]['verdict']['fail']):>7}")
    failed = {name: clips[name]["verdict"]["fail"] for name in run["planned"]
              if name in clips and clips[name]["verdict"]["fail"]}
    print("== fails ==")
    for name, reasons in failed.items():
        for reason in reasons:
            print(f"{name}: {reason}")
    missing = len(run["planned"]) - sum(name in clips for name in run["planned"])
    print(f"== total: {len(failed)} clips fail, {missing} not recorded ==")
    return bool(failed) or missing > 0


def compare(run, before):
    now, then = recorded(run), recorded(before)
    print("== changed since before ==")
    changed = 0
    for name in run["planned"]:
        if name not in now or name not in then:
            continue
        new, old = now[name]["verdict"], then[name]["verdict"]
        parts = []
        for key, head in COLUMNS:
            if key not in new["worst"] or key not in old["worst"]:
                continue
            delta = new["worst"][key] - old["worst"][key]
            if abs(delta) > (NOISE_DEG if key == "pop_deg" else NOISE):
                parts.append(f"{head} {old['worst'][key]:.3f}->{new['worst'][key]:.3f} {'worse' if delta > 0 else 'better'}")
        if len(new["fail"]) != len(old["fail"]):
            parts.append(f"fails {len(old['fail'])}->{len(new['fail'])}")
        if parts:
            changed += 1
            print(f"{name}: " + ", ".join(parts))
    print(f"== {changed} clips changed ==")


def main(args):
    if len(args) not in (1, 2):
        print(__doc__, file=sys.stderr)
        return 2
    run = load(args[0])
    bad = table(run)
    if len(args) == 2:
        before = load(args[1])
        if before["course_version"] != run["course_version"]:
            print("weapon_report: the runs are of different course versions", file=sys.stderr)
            return 2
        compare(run, before)
    return 1 if bad else 0


if __name__ == "__main__":
    sys.exit(main(sys.argv[1:]))
