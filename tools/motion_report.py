#!/usr/bin/env python3
"""Reads a tools/motion_record.tscn log and prints what looks mechanical. Usage: python3 -I motion_report.py <log>"""

import base64
import gzip
import json
import math
import sys

DT = 1.0 / 60.0
SKIP = ("Pinky", "Middle", "Index", "Thumb", "Pole", "Root")


def load(path):
    text = "".join(line[5:].strip() for line in open(path) if line.startswith("MREC "))
    return json.loads(gzip.decompress(base64.b64decode(text)))


def quat(frame, b, world=False):
    at = 8 * b + (4 if world else 0)
    return frame["q"][at:at + 4]


def angle(a, b):
    dot = abs(sum(x * y for x, y in zip(a, b)))
    return math.degrees(2.0 * math.acos(min(1.0, dot)))


def rotate(q, v):
    x, y, z, w = q
    tx, ty, tz = 2 * (y * v[2] - z * v[1]), 2 * (z * v[0] - x * v[2]), 2 * (x * v[1] - y * v[0])
    return (v[0] + w * tx + y * tz - z * ty, v[1] + w * ty + z * tx - x * tz, v[2] + w * tz + x * ty - y * tx)


def pos(frame, b):
    return frame["p"][3 * b:3 * b + 3]


def local(frame, b):
    """A bone's position in the body's own frame: x right, y up, z back."""
    rx, ry, rz, yaw = frame["root"]
    x, y, z = pos(frame, b)
    x, y, z = x - rx, y - ry, z - rz
    c, s = math.cos(-yaw), math.sin(-yaw)
    return (c * x + s * z, y, -s * x + c * z)


class Clip:
    def __init__(self, data, body=0):
        self.bones = data["bones"]
        self.frames = data["bodies"][body]
        self.key = [i for i, n in enumerate(self.bones) if not n.startswith(SKIP)]

    def b(self, name):
        return self.bones.index(name)

    def span(self, t0, t1):
        return [f for f in self.frames if t0 <= f["t"] < t1]

    def lean(self, frame, name, axis):
        """Degrees the bone's own up axis is off vertical: axis 0 to the right, 2 forward."""
        up = rotate(quat(frame, self.b(name), True), (0, 1, 0))
        yaw = frame["root"][3]
        c, s = math.cos(-yaw), math.sin(-yaw)
        loc = (c * up[0] + s * up[2], up[1], -s * up[0] + c * up[2])
        along = loc[0] if axis == 0 else -loc[2]
        return math.degrees(math.atan2(along, loc[1]))

    def twist(self, frame, name):
        """Degrees of yaw the bone is turned from the body's facing, from the axis that lies flattest."""
        b = self.b(name)
        # One axis per bone for the whole clip (the flattest on the first frame): picked per frame it jumps 90 degrees.
        first = quat(self.frames[0], b, True)
        axis = max(((1, 0, 0), (0, 0, 1)), key=lambda a: rotate(first, a)[0] ** 2 + rotate(first, a)[2] ** 2)
        v = rotate(quat(frame, b, True), axis)
        return math.degrees(math.atan2(v[0], v[2]) - frame["root"][3])


def wrap(values):
    out = [values[0]]
    for v in values[1:]:
        out.append(out[-1] + (v - out[-1] + 180.0) % 360.0 - 180.0)
    return out


def p2p(values):
    return max(values) - min(values)


def mean(values):
    return sum(values) / len(values)


def pops(data):
    print("\n== SNAPS: a joint's turn rate changing by more than 8 degrees a frame ==")
    for name, clip_data in data.items():
        c = Clip(clip_data)
        found = []
        for b in c.key:
            steps = [angle(quat(c.frames[i - 1], b), quat(c.frames[i], b)) for i in range(1, len(c.frames))]
            for i in range(1, len(steps)):
                jerk = abs(steps[i] - steps[i - 1])
                if jerk > 8.0:
                    found.append((jerk, c.frames[i + 1]["t"], c.bones[b]))
        found.sort(reverse=True)
        top = ", ".join("%s %.0f at %.2fs" % (b, j, t) for j, t, b in found[:4])
        print("%-10s %3d  %s" % (name, len(found), top))


def feet(data):
    print("\n== FEET: how far a foot on the ground moves over the ground ==")
    print("%-10s %9s %14s %14s %12s" % ("scenario", "planted%", "slide m/s avg", "body m/s avg", "slide total"))
    for name, clip_data in data.items():
        c = Clip(clip_data)
        planted, slides, speeds, total, count = 0, [], [], 0.0, 0
        for foot in ("Foot.L", "Foot.R"):
            b = c.b(foot)
            floor = min(pos(f, b)[1] for f in c.frames if not f["air"])
            for a, f in zip(c.frames, c.frames[1:]):
                count += 1
                if a["air"] or f["air"] or pos(a, b)[1] > floor + 0.025 or pos(f, b)[1] > floor + 0.025:
                    continue
                d = math.hypot(pos(f, b)[0] - pos(a, b)[0], pos(f, b)[2] - pos(a, b)[2])
                planted += 1
                total += d
                slides.append(d / DT)
                speeds.append(f["speed"])
        if planted:
            print("%-10s %8.0f%% %14.2f %14.2f %10.2f m" % (name, 100.0 * planted / count, mean(slides), mean(speeds), total))


def turns(data):
    print("\n== TURNS: degrees behind the facing each part is, worst, and feet swung while planted ==")
    for name in ("turn_fast", "turn_slow", "run_turn"):
        c = Clip(data[name])
        rest = {n: c.twist(c.frames[0], n) for n in ("Hips", "Torso", "Head")}
        out = []
        for n in rest:
            series = wrap([c.twist(f, n) - rest[n] for f in c.frames])
            out.append("%s %.0f" % (n, max(abs(v) for v in series)))
        lifted = []
        for foot in ("Foot.L", "Foot.R"):
            b = c.b(foot)
            lifted.append(p2p([pos(f, b)[1] for f in c.frames]) * 100)
        print("%-10s lag: %s | foot lift L %.0f cm R %.0f cm" % (name, ", ".join(out), lifted[0], lifted[1]))


def upper(data):
    print("\n== BODY MOTION while moving steadily (peak to peak) ==")
    print("%-8s %6s %6s %7s %7s %7s %7s %7s %8s %8s %9s" % ("clip", "bob cm", "sway", "hipyaw", "chestyaw", "headyaw",
                                                      "chestpit", "headpit", "lean fwd", "lean rgt", "hand/chest"))
    for name, t0, t1 in (("idle", 0, 6), ("walk", 1.2, 3.0), ("run", 1.2, 3.0), ("sprint", 1.2, 3.0), ("strafe", 0.3, 0.8), ("crouch", 2.0, 3.0)):
        c = Clip(data[name])
        fr = c.span(t0, t1)
        hips, torso, hand = c.b("Hips"), c.b("Torso"), c.b("LowerArm.R")
        rel = []
        for f in fr:
            q = quat(f, torso, True)
            d = [a - b for a, b in zip(pos(f, hand), pos(f, torso))]
            rel.append(rotate((-q[0], -q[1], -q[2], q[3]), d))
        drift = math.sqrt(sum(p2p([r[i] for r in rel]) ** 2 for i in range(3))) * 100
        print("%-8s %6.1f %6.1f %7.1f %8.1f %7.1f %8.1f %7.1f %8.1f %8.1f %7.1fcm" % (
            name, p2p([local(f, hips)[1] for f in fr]) * 100, p2p([local(f, hips)[0] for f in fr]) * 100,
            p2p(wrap([c.twist(f, "Hips") for f in fr])), p2p(wrap([c.twist(f, "Torso") for f in fr])),
            p2p(wrap([c.twist(f, "Head") for f in fr])), p2p([c.lean(f, "Torso", 2) for f in fr]),
            p2p([c.lean(f, "Head", 2) for f in fr]), mean([c.lean(f, "Torso", 2) for f in fr]),
            mean([c.lean(f, "Torso", 0) for f in fr]), drift))


def timing(data):
    print("\n== TIMING: frames after the input until each part starts (2 deg) and is mostly there ==")
    for name, at, names in (("run", 0.5, ("Hips", "Abdomen", "Torso", "Neck", "Head", "UpperArm.R", "UpperLeg.L")),
                            ("run", 3.0, ("Hips", "Abdomen", "Torso", "Neck", "Head", "UpperArm.R", "UpperLeg.L")),
                            ("crouch", 0.5, ("Hips", "Abdomen", "Torso", "Head", "UpperLeg.L")),
                            ("aim", 0.5, ("Abdomen", "Torso", "Neck", "Head", "UpperArm.R")),
                            ("hit", 0.5, ("Abdomen", "Torso", "Neck", "Head", "UpperArm.R")),
                            ("reload", 0.5, ("Torso", "Head", "UpperArm.L", "LowerArm.L", "UpperArm.R"))):
        c = Clip(data[name])
        start = round(at / DT)
        out = []
        for n in names:
            b = c.b(n)
            base = quat(c.frames[start - 1], b, True)
            moved = [angle(base, quat(f, b, True)) for f in c.frames[start:start + 30]]
            peak = max(moved)
            if peak < 2.0:
                out.append("%s -" % n)
                continue
            onset = next(i for i, m in enumerate(moved) if m >= 2.0)
            most = next(i for i, m in enumerate(moved) if m >= 0.8 * peak)
            out.append("%s %d/%d (%.0fdeg)" % (n, onset, most, peak))
        print("%-7s @%.1fs  %s" % (name, at, ", ".join(out)))


def stops(data):
    print("\n== STOP: does anything carry on or overshoot after the body halts ==")
    c = Clip(data["run"])
    halt = next(f["t"] for f in c.frames if f["t"] > 3.0 and f["speed"] < 0.05)
    end = c.frames[-1]
    print("body halted %.2fs after release" % (halt - 3.0))
    for n in ("Hips", "Abdomen", "Torso", "Head"):
        series = [c.lean(f, n, 2) - c.lean(end, n, 2) for f in c.span(3.0, 4.5)]
        print("  %-8s forward lean from %.1f deg, lowest %.1f (below 0 = settles past and back)" % (n, series[0], min(series)))


def clones(data):
    print("\n== TWO BODIES, same inputs: average joint difference in degrees (0 = clones) ==")
    for name in ("pair_idle", "pair_run"):
        a, b = Clip(data[name], 0), Clip(data[name], 1)
        diff = [mean([angle(quat(x, i), quat(y, i)) for i in a.key]) for x, y in zip(a.frames, b.frames)]
        print("%-10s mean %.2f, max %.2f" % (name, mean(diff), max(diff)))


def main():
    data = load(sys.argv[1])
    pops(data)
    feet(data)
    turns(data)
    upper(data)
    timing(data)
    stops(data)
    clones(data)


if __name__ == "__main__":
    main()
