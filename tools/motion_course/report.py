#!/usr/bin/env python3
"""Reads a motion course recording and prints its numbers.

Usage: python3 -I report.py <run dir | motion.json | lab log> [--save <run dir>] [--json <numbers.json>]

A lab log is tools/motion_course/lab.tscn's output (MREC lines); --save writes its motion.json into <run dir>.
Bodies are read in their own frame (x right, y up, -z forward); every angle is measured from the rest pose.
compare.py uses numbers() and METRICS.
"""

import argparse
import base64
import gzip
import json
import math
import os

FPS = 60.0
SKIP = ("Pinky", "Middle", "Index", "Thumb", "Pole", "Root")
FEET = ("Foot.L", "Foot.R")
LEAN_PARTS = ("Hips", "Abdomen", "Torso", "Head")
TIMED_PARTS = ("Hips", "Abdomen", "Torso", "Neck", "Head", "UpperArm.L", "UpperArm.R", "UpperLeg.L")
SPINE = ("Hips", "Abdomen", "Torso", "Neck", "Head")

SNAP_DEG = 8.0  # a joint's turn rate changing by more than this in one frame
ROLL_DEG = 45.0  # a bone rolling about its own length by more than this in one frame
PLANT_M = 0.025  # a foot this close to its rest height is on the floor
PLANT_FRAMES = 3  # and stays there this long, or it only brushed it
OFF_M = 0.04  # a foot this far above its rest height is off the floor
AFTER_FRAMES = 60  # how long after a stop or a landing the feet are watched
MOVING = 0.5  # m/s
STILL = 0.05  # m/s

# name: (which way is better: -1 lower, 1 higher, 0 neither; change below this is noise: the floor, which
# compare.py raises per segment for live runs from noise.json, measured on a GTX 1660 Ti with two clean and two lagged runs)
METRICS = {
    "snaps": (-1, 0),
    "snap_worst_deg": (-1, 1.0),
    "flips": (-1, 0),
    "roll_worst_deg": (-1, 2.0),
    "slide_mps": (-1, 0.05),
    "slide_step_cm": (-1, 0.5),
    "slide_step_worst_cm": (-1, 1.0),
    "slide_still_cm": (-1, 1.0),
    "planted_pct": (0, 2.0),
    "feet_off_frames": (-1, 1),
    "feet_off_peak_cm": (-1, 0.5),
    "lag_hips_deg": (0, 1.0),
    "lag_torso_deg": (0, 1.0),
    "lag_head_deg": (0, 1.0),
    "turn_foot_lift_cm": (0, 1.0),
    "bob_cm": (0, 0.3),
    "sway_cm": (0, 0.3),
    "hip_yaw_deg": (0, 1.0),
    "chest_yaw_deg": (0, 1.0),
    "head_yaw_deg": (0, 1.0),
    "chest_pitch_deg": (0, 1.0),
    "head_pitch_deg": (0, 1.0),
    "lean_fwd_deg": (0, 1.0),
    "lean_right_deg": (0, 1.0),
    "hand_drift_cm": (0, 0.5),
    "onset_spread_frames": (0, 1),
    "settle_spread_frames": (0, 1),
    "overshoot_deg": (0, 1.0),
    "clone_diff_deg": (1, 0.05),
}


def load(path):
    """A recording from a run directory, a motion.json or a lab log."""
    if os.path.isdir(path):
        path = os.path.join(path, "motion.json")
        if not os.path.exists(path) and os.path.exists(path + ".gz"):  # a saved baseline is stored compressed
            path += ".gz"
    with (gzip.open(path, "rt") if path.endswith(".gz") else open(path, errors="replace")) as handle:
        if handle.read(1) == "{":
            handle.seek(0)
            return json.load(handle)
        handle.seek(0)
        text, ended = [], None
        for line in handle:
            if line.startswith("MREC "):
                text.append(line[5:].strip())
            elif line.startswith("MREC_END "):
                ended = int(line.split()[1])
    packed = "".join(text)
    if ended is None or len(packed) != ended:
        raise SystemExit("%s: not a complete recording (%d characters, MREC_END %s)" % (path, len(packed), ended))
    return json.loads(gzip.decompress(base64.b64decode(packed)))


# Quaternions are (x, y, z, w).

def mul(a, b):
    ax, ay, az, aw = a
    bx, by, bz, bw = b
    return (aw * bx + ax * bw + ay * bz - az * by, aw * by - ax * bz + ay * bw + az * bx,
            aw * bz + ax * by - ay * bx + az * bw, aw * bw - ax * bx - ay * by - az * bz)


def conj(q):
    return (-q[0], -q[1], -q[2], q[3])


def angle(a, b):
    dot = abs(sum(x * y for x, y in zip(a, b)))
    return math.degrees(2.0 * math.acos(min(1.0, dot)))


def rotate(q, v):
    x, y, z, w = q
    tx, ty, tz = 2 * (y * v[2] - z * v[1]), 2 * (z * v[0] - x * v[2]), 2 * (x * v[1] - y * v[0])
    return (v[0] + w * tx + y * tz - z * ty, v[1] + w * ty + z * tx - x * tz, v[2] + w * tz + x * ty - y * tx)


def signed(degrees):
    return (degrees + 180.0) % 360.0 - 180.0


def twist(q, axis):
    """Degrees of q that are a turn about axis, or None when q is a half turn across it and has none."""
    along = q[0] * axis[0] + q[1] * axis[1] + q[2] * axis[2]
    if math.hypot(along, q[3]) < 0.2:
        return None
    return signed(math.degrees(2.0 * math.atan2(along, q[3])))


def wrap(values):
    out = values[:1]
    for v in values[1:]:
        out.append(out[-1] + signed(v - out[-1]))
    return out


def p2p(values):
    return max(values) - min(values)


def mean(values):
    return sum(values) / len(values)


def runs(flags):
    """[start, end) of every unbroken stretch of true."""
    start = None
    for i, flag in enumerate(list(flags) + [False]):
        if flag and start is None:
            start = i
        elif not flag and start is not None:
            yield start, i
            start = None


class Clip:
    def __init__(self, name, data):
        self.name = name
        self.bones = data["bones"]
        self.frames = data["frames"]
        if not data.get("rest_q"):
            raise SystemExit("%s: no rest pose; record it again with recorder.gd" % name)
        self.rest_q = [tuple(data["rest_q"][4 * b:4 * b + 4]) for b in range(len(self.bones))]
        self.rest_p = [data["rest_p"][3 * b:3 * b + 3] for b in range(len(self.bones))]
        self.key = [i for i, n in enumerate(self.bones) if not n.startswith(SKIP)]
        self.axis = [self._axis(b, data["parents"]) for b in range(len(self.bones))]
        self.speed = [f["speed"] for f in self.frames]
        self.air = [f["air"] for f in self.frames]
        self.events = self._events(data.get("events", []))

    def _axis(self, b, parents):
        """The bone's own length, in its own frame: toward its first child."""
        for child, parent in enumerate(parents):
            if parent != b or self.bones[child].startswith("Pole"):
                continue
            d = [c - a for a, c in zip(self.rest_p[b], self.rest_p[child])]
            length = math.sqrt(sum(x * x for x in d))
            if length > 0.01:
                return rotate(conj(self.rest_q[b]), [x / length for x in d])
        return (0.0, 1.0, 0.0)

    def _events(self, marked):
        """{name: first frame}. Starting and stopping come from the speed when the driver marked nothing."""
        out = {}
        for frame, name in marked:
            out.setdefault(name, int(frame))
        moved = False
        for i in range(1, len(self.speed)):
            if "move" not in out and self.speed[i - 1] < STILL <= self.speed[i]:
                out["move"] = i
            moved = moved or self.speed[i] > MOVING
            if moved and "release" not in out and self.speed[i] < self.speed[i - 1] - 0.05 and self.speed[i] < 0.9 * max(self.speed[:i]):
                if all(s <= self.speed[i] + 0.05 for s in self.speed[i:i + 6]):
                    out["release"] = i
        return {n: i for n, i in out.items() if 0 < i < len(self.frames)}

    def b(self, name):
        return self.bones.index(name)

    def local_q(self, i, b):
        return self.frames[i]["q"][8 * b:8 * b + 4]

    def body_q(self, i, b):
        half = -self.frames[i]["root"][3] * 0.5
        return mul((0.0, math.sin(half), 0.0, math.cos(half)), self.frames[i]["q"][8 * b + 4:8 * b + 8])

    def body_p(self, i, b):
        rx, ry, rz, yaw = self.frames[i]["root"]
        x, y, z = self.frames[i]["p"][3 * b:3 * b + 3]
        x, y, z = x - rx, y - ry, z - rz
        c, s = math.cos(-yaw), math.sin(-yaw)
        return (c * x + s * z, y, -s * x + c * z)

    def from_rest(self, i, b):
        """The turn that takes the rest pose's bone to this frame's, in the body's frame."""
        return mul(self.body_q(i, b), conj(self.rest_q[b]))

    def lean(self, i, name):
        """(forward, right) degrees the bone has tipped from how it stands at rest."""
        up = rotate(self.from_rest(i, self.b(name)), (0.0, 1.0, 0.0))
        return math.degrees(math.atan2(-up[2], up[1])), math.degrees(math.atan2(up[0], up[1]))

    def yaw(self, i, name):
        """Degrees the bone is turned from the body's facing, from how it sits at rest."""
        t = twist(self.from_rest(i, self.b(name)), (0.0, 1.0, 0.0))
        return 0.0 if t is None else t

    def height(self, i, b):
        """How far a foot is above where it stands at rest."""
        return self.frames[i]["p"][3 * b + 1] - self.frames[i]["root"][1] - self.rest_p[b][1]

    def dt(self, i):
        return max(self.frames[i]["t"] - self.frames[i - 1]["t"], 0.5 / FPS)


def pops(c, out, notes):
    snaps, rolls = [], []
    for b in c.key:
        before = None
        for i in range(1, len(c.frames)):
            a, z = c.local_q(i - 1, b), c.local_q(i, b)
            step = angle(a, z)
            if before is not None and abs(step - before) > SNAP_DEG:
                snaps.append((abs(step - before), c.frames[i]["t"], c.bones[b]))
            before = step
            roll = twist(mul(conj(a), z), c.axis[b])
            if roll is not None:
                rolls.append((abs(roll), c.frames[i]["t"], c.bones[b]))
    for key, worst, found, limit in (("snaps", "snap_worst_deg", snaps, SNAP_DEG), ("flips", "roll_worst_deg", rolls, ROLL_DEG)):
        found.sort(reverse=True)
        out[key] = sum(1 for v in found if v[0] > limit)
        out[worst] = found[0][0] if out[key] else 0.0
        if out[key]:
            notes[key] = ", ".join("%s %.0f at %.2fs" % (n, v, t) for v, t, n in found[:3] if v > limit)


def feet(c, out, notes):
    moving_speed, moving_dist, moving_time, steps, still = [], 0.0, 0.0, [], 0.0
    planted_count, moving_count = 0, 0
    for name in FEET:
        b = c.b(name)
        down = [not c.air[i] and c.height(i, b) <= PLANT_M for i in range(len(c.frames))]
        moving_count += sum(1 for i in range(len(c.frames)) if c.speed[i] > MOVING and not c.air[i])
        for start, end in runs(down):
            if end - start < PLANT_FRAMES:
                continue
            planted_count += sum(1 for i in range(start, end) if c.speed[i] > MOVING)
            step = 0.0
            # The first and last frame of a stance are the foot landing and leaving; neither is a planted foot.
            for i in range(start + 2, end - 1):
                p, q = c.frames[i - 1]["p"], c.frames[i]["p"]
                d = math.hypot(q[3 * b] - p[3 * b], q[3 * b + 2] - p[3 * b + 2])
                if c.speed[i] > MOVING:
                    moving_dist += d
                    moving_time += c.dt(i)
                    moving_speed.append(c.speed[i])
                    step += d
                elif c.speed[i] < STILL:
                    still += d
            if any(c.speed[i] > MOVING for i in range(start + 2, end - 1)):
                steps.append(step * 100.0)
    if moving_count:
        out["planted_pct"] = 100.0 * planted_count / moving_count
    if moving_time:
        out["slide_mps"] = moving_dist / moving_time
        out["slide_step_cm"] = mean(steps)
        out["slide_step_worst_cm"] = max(steps)
        notes["slide_mps"] = "%d stances, body %.2f m/s while planted" % (len(steps), mean(moving_speed))
    if any(s < STILL for s in c.speed):
        out["slide_still_cm"] = still * 100.0


def feet_off(c, out, notes):
    """Both feet off the floor in the second after the body stopped or landed."""
    after = [(i, "landed") for i in range(1, len(c.frames)) if c.air[i - 1] and not c.air[i]]
    moved = False
    for i in range(1, len(c.frames)):
        moved = moved or c.speed[i] > MOVING
        if moved and c.speed[i] < STILL <= c.speed[i - 1]:
            after.append((i, "stopped"))
            moved = False
    if not after:
        return
    left, right = c.b(FEET[0]), c.b(FEET[1])
    off = {}
    for at, what in after:
        for i in range(at, min(at + AFTER_FRAMES, len(c.frames))):
            low = min(c.height(i, left), c.height(i, right))
            if not c.air[i] and (what == "landed" or c.speed[i] < MOVING) and low > OFF_M:
                off[i] = (low * 100.0, what)
    out["feet_off_frames"] = len(off)
    out["feet_off_peak_cm"] = max((v for v, _ in off.values()), default=0.0)
    if off:
        first = min(off)
        notes["feet_off_frames"] = "%s, from %.2fs" % (off[first][1], c.frames[first]["t"])


def turns(c, out):
    facing = wrap([math.degrees(f["root"][3]) for f in c.frames])
    if p2p(facing) <= 30.0:
        return
    for part in ("Hips", "Torso", "Head"):
        series = wrap([c.yaw(i, part) for i in range(len(c.frames))])
        out["lag_%s_deg" % part.lower()] = max(abs(v - series[0]) for v in series)
    out["turn_foot_lift_cm"] = max(p2p([c.height(i, c.b(f)) for i in range(len(c.frames))]) for f in FEET) * 100.0


def steady(c):
    """The frames of steady movement, or all of them for a body that only stands."""
    top = max(c.speed)
    if top < STILL:
        return [] if any(c.air) else list(range(len(c.frames)))
    if top < MOVING:
        return []
    going = [c.speed[i] >= 0.8 * top and not c.air[i] for i in range(len(c.frames))]
    return [i for start, end in runs(going) for i in range(start + 24, end)]


def body_motion(c, out):
    frames = steady(c)
    if len(frames) < 18:
        return
    hips, torso, hand = c.b("Hips"), c.b("Torso"), c.b("LowerArm.R")
    at = [c.body_p(i, hips) for i in frames]
    out["bob_cm"] = p2p([p[1] for p in at]) * 100.0
    out["sway_cm"] = p2p([p[0] for p in at]) * 100.0
    for key, part in (("hip_yaw_deg", "Hips"), ("chest_yaw_deg", "Torso"), ("head_yaw_deg", "Head")):
        out[key] = p2p(wrap([c.yaw(i, part) for i in frames]))
    chest = [c.lean(i, "Torso") for i in frames]
    out["chest_pitch_deg"] = p2p([v[0] for v in chest])
    out["head_pitch_deg"] = p2p([c.lean(i, "Head")[0] for i in frames])
    out["lean_fwd_deg"] = mean([v[0] for v in chest])
    out["lean_right_deg"] = mean([v[1] for v in chest])
    rel = [rotate(conj(c.body_q(i, torso)), [a - b for a, b in zip(c.body_p(i, hand), c.body_p(i, torso))]) for i in frames]
    out["hand_drift_cm"] = math.sqrt(sum(p2p([r[k] for r in rel]) ** 2 for k in range(3))) * 100.0


def timing(c, out, notes):
    """Frames after each input until a part starts (2 degrees) and is mostly there."""
    onset_spread, settle_spread, rows = [], [], []
    for event, start in sorted(c.events.items(), key=lambda e: e[1]):
        parts, onsets, mosts = [], [], []
        for name in TIMED_PARTS:
            b = c.b(name)
            base = c.body_q(start - 1, b)
            moved = [angle(base, c.body_q(i, b)) for i in range(start, min(start + 30, len(c.frames)))]
            peak = max(moved)
            if peak < 2.0:
                parts.append("%s -" % name)
                continue
            onset = next(i for i, m in enumerate(moved) if m >= 2.0)
            most = next(i for i, m in enumerate(moved) if m >= 0.8 * peak)
            parts.append("%s %d/%d (%.0fdeg)" % (name, onset, most, peak))
            if name in SPINE:
                onsets.append(onset)
                mosts.append(most)
        rows.append("%s @%.2fs  %s" % (event, c.frames[start]["t"], ", ".join(parts)))
        if len(onsets) > 1:
            onset_spread.append(p2p(onsets))
            settle_spread.append(p2p(mosts))
    if onset_spread:
        out["onset_spread_frames"] = mean(onset_spread)
        out["settle_spread_frames"] = mean(settle_spread)
    if rows:
        notes["timing"] = rows


def overshoot(c, out, notes):
    """How far the spine's lean goes past where it settles after the movement key is let go."""
    if "release" not in c.events:
        return
    start = c.events["release"]
    end = min(start + 90, len(c.frames))
    past = {}
    for name in LEAN_PARTS:
        series = [c.lean(i, name)[0] for i in range(start, end)]
        series = [v - series[-1] for v in series]
        side = 1.0 if series[0] >= 0 else -1.0
        past[name] = max(0.0, max(-v * side for v in series))
    out["overshoot_deg"] = max(past.values())
    notes["overshoot_deg"] = ", ".join("%s %.1f" % p for p in past.items())


def clones(a, b, out):
    out["clone_diff_deg"] = mean([mean([angle(a.local_q(i, k), b.local_q(i, k)) for k in a.key])
                                  for i in range(min(len(a.frames), len(b.frames)))])


def numbers(motion):
    """({segment: {metric: value}}, {segment: {metric: text}})."""
    clips = {name: Clip(name, data) for name, data in motion["clips"].items() if data["frames"]}
    values, notes = {}, {}
    for name, c in clips.items():
        if "@" in name:
            continue
        out, note = values.setdefault(name, {}), notes.setdefault(name, {})
        pops(c, out, note)
        feet(c, out, note)
        feet_off(c, out, note)
        turns(c, out)
        body_motion(c, out)
        timing(c, out, note)
        overshoot(c, out, note)
        if name + "@2" in clips:
            clones(c, clips[name + "@2"], out)
    return values, notes


TABLES = (
    ("SNAPS AND FLIPS (snap: turn rate jumps over %d deg a frame; flip: a bone rolls over %d deg about itself in a frame)" % (SNAP_DEG, ROLL_DEG),
     ("snaps", "snap_worst_deg", "flips", "roll_worst_deg"), ("snaps", "flips")),
    ("FEET: planted stances only (slide is over the ground; off: both feet up within 1 s of a stop or landing)",
     ("planted_pct", "slide_mps", "slide_step_cm", "slide_step_worst_cm", "slide_still_cm", "feet_off_frames", "feet_off_peak_cm"),
     ("slide_mps", "feet_off_frames")),
    ("TURNS: worst degrees a part is turned from the facing", ("lag_hips_deg", "lag_torso_deg", "lag_head_deg", "turn_foot_lift_cm"), ()),
    ("BODY while moving steadily or standing (peak to peak; lean is the mean, from the rest pose, + forward / right)",
     ("bob_cm", "sway_cm", "hip_yaw_deg", "chest_yaw_deg", "head_yaw_deg", "chest_pitch_deg", "head_pitch_deg", "lean_fwd_deg",
      "lean_right_deg", "hand_drift_cm"), ()),
    ("TOGETHERNESS", ("onset_spread_frames", "settle_spread_frames", "overshoot_deg", "clone_diff_deg"), ("overshoot_deg",)),
)


def print_tables(values, notes):
    for title, columns, noted in TABLES:
        rows = [n for n, v in values.items() if any(k in v for k in columns)]
        if not rows:
            continue
        heads = [k.rsplit("_", 1)[0] if k.endswith(("_deg", "_cm", "_frames")) else k for k in columns]
        widths = [max(7, len(h)) for h in heads]
        print("\n== %s ==" % title)
        print("%-12s %s" % ("segment", " ".join("%*s" % (w, h) for w, h in zip(widths, heads))))
        for name in rows:
            cells = []
            for width, key in zip(widths, columns):
                v = values[name].get(key)
                cells.append("%*s" % (width, "-" if v is None else "%.2f" % v if key in ("slide_mps", "clone_diff_deg") else "%d" % v if isinstance(v, int) else "%.1f" % v))
            print("%-12s %s" % (name, " ".join(cells)))
        for name in rows:
            for key in noted:
                if key in notes[name]:
                    print("  %s %s: %s" % (name, key, notes[name][key]))
    print("\n== TIMING: frames after an input until each part starts (2 deg) / is mostly there ==")
    for name, note in notes.items():
        for row in note.get("timing", []):
            print("%-10s %s" % (name, row))


def main():
    args = argparse.ArgumentParser(description=__doc__.split("\n")[0])
    args.add_argument("recording")
    args.add_argument("--save", help="write the recording's motion.json into this run directory")
    args.add_argument("--json", help="write the numbers to this file")
    opts = args.parse_args()
    motion = load(opts.recording)
    if opts.save:
        os.makedirs(opts.save, exist_ok=True)
        with open(os.path.join(opts.save, "motion.json"), "w") as handle:
            json.dump(motion, handle)
    values, notes = numbers(motion)
    print("course_version %s, %d segments" % (motion["course_version"], len(values)))
    print_tables(values, notes)
    if opts.json:
        with open(opts.json, "w") as handle:
            json.dump({"course_version": motion["course_version"], "numbers": values}, handle, indent=1)


if __name__ == "__main__":
    main()
