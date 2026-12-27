#!/usr/bin/env python3
"""Puts two motion course runs side by side: one before|after video per segment and view, and an index.html.

Usage: python3 -I side_by_side.py <before run dir> <after run dir> [--out <dir>]
       [--compare <compare.py>] [--jobs N]
A run directory holds motion.json, meta.json and <segment>_<view>.mp4 (live.sh). Output goes to --out, by default
<before>_vs_<after>/ beside the after run. Both halves start on the segment's first frame at 60 fps; the shorter one
holds its last frame, marked ENDED. A clip either run lacks is listed as missing. The numbers' verdicts come from
compare.py beside this file (or --compare), when it is there. Needs ffmpeg and ffprobe. Exit 1: a video failed or
there was no pair to make; 2: bad arguments.
"""

import argparse
import concurrent.futures
import html
import gzip
import json
import os
import re
import subprocess
import sys
import tempfile
import urllib.parse

FPS = 60
VIEWS = ("front", "side", "follow", "first")
SIDES = ("before", "after")
FONT = "/usr/share/fonts/truetype/dejavu/DejaVuSans-Bold.ttf"
TIMEOUT = 600
VERDICTS = ("worse", "gone", "better", "changed", "new", "noisy", "same")
ROW = re.compile(r"^(\S+)\s+(\S+)\s+(\S+)\s+(\S+)\s+(%s)$" % "|".join(VERDICTS))


def read_json(path):
    """The file's object, or {} with why it could not be read."""
    if not os.path.exists(path) and os.path.exists(path + ".gz"):  # a saved baseline is stored compressed
        path += ".gz"
    try:
        with (gzip.open(path, "rt") if path.endswith(".gz") else open(path, errors="replace")) as handle:
            data = json.load(handle)
        if isinstance(data, dict):
            return data, ""
        return {}, "%s: not a JSON object" % path
    except (OSError, ValueError) as error:
        return {}, "%s: %s" % (path, error)


def load_run(path):
    run = {"path": os.path.abspath(path), "name": os.path.basename(os.path.abspath(path)), "clips": {}, "notes": []}
    run["meta"], note = read_json(os.path.join(path, "meta.json"))
    if note:
        run["notes"].append(note)
    motion, note = read_json(os.path.join(path, "motion.json"))
    if note:
        run["notes"].append(note)
    # "<name>@2" is another bot's numbers, not a clip of its own.
    # A weapon run names a clip "rifle/idle"; its video is rifle-idle_first.mp4.
    run["segments"] = [name.replace("/", "-") for name in motion.get("clips", {}) if "@" not in name]
    for file in sorted(os.listdir(path)):
        stem, ext = os.path.splitext(file)
        if ext == ".mp4" and "_" in stem:
            segment, view = stem.rsplit("_", 1)
            run["clips"][(segment, view)] = os.path.join(run["path"], file)
    return run


def ordered(first, second):
    return list(dict.fromkeys(list(first) + list(second)))


def expected(runs):
    """Every (segment, view) either run filmed, recorded numbers for or asked a camera for, in course order."""
    segments = ordered(runs[0]["segments"], runs[1]["segments"])
    segments = ordered(segments, sorted(s for r in runs for s, _ in r["clips"]))
    views = [v for r in runs for v in r["meta"].get("views", [])] + [v for r in runs for _, v in r["clips"]]
    views = sorted(set(views), key=lambda v: (VIEWS.index(v) if v in VIEWS else len(VIEWS), v))
    return [(s, v) for s in segments for v in views]


def probe(path):
    """(width, height, length in 60 fps frames) of a clip."""
    out = subprocess.run(
        ["ffprobe", "-v", "error", "-select_streams", "v:0", "-count_packets",
         "-show_entries", "stream=width,height,avg_frame_rate,nb_read_packets", "-of", "json", path],
        capture_output=True, text=True, check=True, timeout=TIMEOUT).stdout
    stream = json.loads(out)["streams"][0]
    top, bottom = stream["avg_frame_rate"].split("/")
    frames = int(stream["nb_read_packets"])
    rate = float(top) / float(bottom)
    return stream["width"], stream["height"], max(1, round(frames * FPS / rate))


def render(segment, view, runs, output):
    """Writes the pair's video and returns each side's length in frames."""
    paths = [run["clips"][(segment, view)] for run in runs]
    infos = [probe(p) for p in paths]
    width = max(i[0] for i in infos) + max(i[0] for i in infos) % 2
    height = max(i[1] for i in infos) + max(i[1] for i in infos) % 2
    lengths = [i[2] for i in infos]
    total = max(lengths)
    size = max(14, height // 18)
    bar = size * 2 + size // 2
    font = "fontfile=%s" % FONT if os.path.exists(FONT) else "font=Sans"
    with tempfile.TemporaryDirectory() as work:
        def text(name, content, options):
            # From a file, so that no run or segment name has to be escaped for the filter.
            with open(os.path.join(work, name), "w") as handle:
                handle.write(content)
            return "drawtext=%s:textfile=%s:expansion=none:fontsize=%d:%s" % (font, name, size, options)

        chains = []
        for i, side in enumerate(SIDES):
            meta = runs[i]["meta"]
            title = "%s  %s %s" % (side.upper(), runs[i]["name"], meta.get("commit", ""))
            chain = [
                "setpts=PTS-STARTPTS", "fps=%d" % FPS,
                "scale=%d:%d:force_original_aspect_ratio=decrease" % (width, height),
                "pad=%d:%d:(ow-iw)/2:(oh-ih)/2" % (width, height),
                "setsar=1", "tpad=stop_mode=clone:stop=%d" % total,
                "pad=%d:%d:0:%d:color=0x141414" % (width, height + bar, bar),
                text("title%d" % i, title, "fontcolor=%s:x=8:y=%d" % ("0xffd060" if i == 0 else "0x60e0ff", size // 4)),
                text("what%d" % i, "%s / %s" % (segment, view), "fontcolor=white:x=8:y=%d" % (size * 5 // 4 + 2)),
                "drawtext=%s:text=frame %%{n}:fontsize=%d:fontcolor=0xb0b0b0:x=w-tw-8:y=%d" % (font, size, size * 5 // 4 + 2),
            ]
            if lengths[i] < total:
                chain.append(text("ended%d" % i, "ENDED at frame %d" % lengths[i],
                                  "fontcolor=white:box=1:boxcolor=red@0.8:boxborderw=6:x=(w-tw)/2:y=h-th-16:enable='gte(n,%d)'" % lengths[i]))
            chains.append("[%d:v]%s[s%d]" % (i, ",".join(chain), i))
        graph = ";".join(chains) + ";[s0]pad=iw+4:ih:0:0:color=white[l];[l][s1]hstack[v]"
        subprocess.run(
            ["ffmpeg", "-nostdin", "-loglevel", "error", "-y", "-i", paths[0], "-i", paths[1], "-filter_complex", graph,
             "-map", "[v]", "-frames:v", str(total), "-r", str(FPS), "-an", "-c:v", "libx264", "-crf", "20",
             "-pix_fmt", "yuv420p", "-movflags", "+faststart", output],
            cwd=work, capture_output=True, text=True, check=True, timeout=TIMEOUT)
    return lengths


def verdicts(script, runs, force=False):
    """({segment: [(number, before, after, verdict)]}, what to say when there are none)."""
    if not os.path.isfile(script):
        return {}, "No verdicts: %s is not there." % script
    try:
        done = subprocess.run([sys.executable, "-I", os.path.abspath(script), runs[0]["path"], runs[1]["path"], "--all"]
                              + (["--force"] if force else []),
                              capture_output=True, text=True, timeout=TIMEOUT)
    except subprocess.TimeoutExpired:
        return {}, "No verdicts: compare.py ran past %d s." % TIMEOUT
    rows = {}
    for line in done.stdout.splitlines():
        match = ROW.match(line.strip())
        if match:
            rows.setdefault(match[1].replace("/", "-"), []).append(match.groups()[1:])
    if done.returncode == 0 and rows:
        return rows, ""
    said = (done.stderr.strip() or done.stdout.strip()).splitlines()
    return {}, "No verdicts (compare.py exit %d): %s" % (done.returncode, said[-1] if said else "no output")


def table(head, rows):
    out = ["<table><tr>%s</tr>" % "".join("<th>%s</th>" % html.escape(str(c)) for c in head)]
    for row in rows:
        cls = ' class="%s"' % row[-1] if row[-1] in VERDICTS else ""
        out.append("<tr%s>%s</tr>" % (cls, "".join("<td>%s</td>" % html.escape(str(c)) for c in row)))
    return "".join(out) + "</table>"


def meta_value(meta, key):
    if key not in meta:
        return "-"
    value = meta[key]
    return json.dumps(value, sort_keys=True) if isinstance(value, (dict, list)) else str(value)


def page(runs, results, numbers, note):
    out = ['<!doctype html><meta charset="utf-8"><title>%s</title>' % html.escape("%s vs %s" % (runs[0]["name"], runs[1]["name"])),
           "<style>body{font:14px sans-serif;background:#181818;color:#ddd;margin:16px}a{color:#8cf}"
           "table{border-collapse:collapse;margin:8px 0}td,th{border:1px solid #444;padding:2px 8px;text-align:left}"
           "video{width:100%%;max-width:1284px;display:block}.worse,.gone{color:#f77}.better{color:#7e7}.same,.noisy{color:#888}"
           ".miss{color:#f77;font-weight:bold}</style>",
           "<h1>Before %s / after %s</h1>" % tuple(html.escape(r["name"]) for r in runs)]
    a, b = runs[0]["meta"], runs[1]["meta"]
    out.append(table(("meta", "before", "after"), [(k, meta_value(a, k), meta_value(b, k)) for k in ordered(a, b)]))
    if a.get("course_version") != b.get("course_version"):
        out.append('<p class="miss">The course versions differ: the runs are not comparable.</p>')
    for side, run in zip(SIDES, runs):
        out += ['<p class="miss">%s: %s</p>' % (side, html.escape(n)) for n in run["notes"]]
    if note:
        out.append('<p class="miss">%s</p>' % html.escape(note))
    missing = [(s, v, r["why"]) for (s, v), r in results.items() if r["why"]]
    out.append("<h2>Missing or failed (%d)</h2>" % len(missing))
    out.append(table(("segment", "view", "why"), missing) if missing else "<p>None.</p>")
    segments = ordered([s for s, _ in results], numbers)
    out.append("<p>%s</p>" % " ".join('<a href="#%s">%s</a>' % (html.escape(s, True), html.escape(s)) for s in segments))
    for segment in segments:
        out.append('<h2 id="%s">%s</h2>' % (html.escape(segment, True), html.escape(segment)))
        rows = sorted(numbers.get(segment, []), key=lambda r: VERDICTS.index(r[-1]))
        if rows:
            counts = ["%d %s" % (sum(r[-1] == v for r in rows), v) for v in VERDICTS if any(r[-1] == v for r in rows)]
            head = ("number", "before", "after", "verdict")
            changed = [r for r in rows if r[-1] not in ("same", "noisy")]
            out.append("<p>Numbers (all views): %s</p>" % ", ".join(counts))
            if changed:
                out.append(table(head, changed))
            if len(changed) < len(rows):
                out.append("<details><summary>unchanged</summary>%s</details>" % table(head, rows[len(changed):]))
        elif not note:
            out.append("<p>No numbers for this segment.</p>")
        for (s, view), result in results.items():
            if s != segment:
                continue
            out.append("<h3>%s / %s</h3>" % (html.escape(segment), html.escape(view)))
            if result["why"]:
                out.append('<p class="miss">%s</p>' % html.escape(result["why"]))
                continue
            source = html.escape(urllib.parse.quote(result["file"]), True)
            fps = ["%s: %d frames, drawn at %s fps" % (side, n, r["meta"].get("clip_fps", {}).get("%s_%s" % (s, view), "?"))
                   for side, n, r in zip(SIDES, result["lengths"], runs)]
            out.append('<video src="%s" controls loop muted preload="metadata"></video><p><a href="%s">%s</a>, %s</p>'
                       % (source, source, html.escape(result["file"]), html.escape("; ".join(fps))))
    return "\n".join(out) + "\n"


def main():
    args = argparse.ArgumentParser(description=__doc__.split("\n")[0])
    args.add_argument("before")
    args.add_argument("after")
    args.add_argument("--out", help="default: <before>_vs_<after> beside the after run")
    args.add_argument("--compare", default=os.path.join(os.path.dirname(os.path.abspath(__file__)), "compare.py"))
    args.add_argument("--force", action="store_true", help="numbers from runs compare.py refuses (software, slow)")
    args.add_argument("--jobs", type=int, default=2, help="ffmpeg runs at once")
    opts = args.parse_args()
    for path in (opts.before, opts.after):
        if not os.path.isdir(path):
            args.error("%s is not a run directory" % path)
    runs = [load_run(opts.before), load_run(opts.after)]
    out = os.path.abspath(opts.out or os.path.join(os.path.dirname(runs[1]["path"]),
                                                   "%s_vs_%s" % (runs[0]["name"], runs[1]["name"])))
    if os.path.realpath(out) in [os.path.realpath(r["path"]) for r in runs]:
        args.error("--out is one of the runs: its clips would be overwritten")
    os.makedirs(out, exist_ok=True)

    results, jobs = {}, {}
    with concurrent.futures.ThreadPoolExecutor(max(1, opts.jobs)) as pool:
        for segment, view in expected(runs):
            file = "%s_%s.mp4" % (segment, view)
            target = os.path.join(out, file)
            # A video from an earlier call must not stand in for one this call could not make.
            if os.path.exists(target):
                os.remove(target)
            lacking = [side for side, run in zip(SIDES, runs) if (segment, view) not in run["clips"]]
            results[(segment, view)] = {"file": file, "lengths": [], "why": "missing in " + " and ".join(lacking) if lacking else ""}
            if not lacking:
                jobs[pool.submit(render, segment, view, runs, target)] = (segment, view)
        failed = 0
        for job in concurrent.futures.as_completed(jobs):
            result = results[jobs[job]]
            try:
                result["lengths"] = job.result()
            except (subprocess.SubprocessError, OSError, ValueError, LookupError, ZeroDivisionError) as error:
                said = (getattr(error, "stderr", None) or str(error)).strip().splitlines()
                result["why"] = "failed: " + (said[-1] if said else type(error).__name__)
                failed += 1

    numbers, note = verdicts(opts.compare, runs, opts.force)
    with open(os.path.join(out, "index.html"), "w") as handle:
        handle.write(page(runs, results, numbers, note))
    for (segment, view), result in results.items():
        if result["why"]:
            print("%s / %s: %s" % (segment, view, result["why"]))
    for side, run in zip(SIDES, runs):
        for said in run["notes"]:
            print("%s: %s" % (side, said))
    if note:
        print(note)
    made = len(jobs) - failed
    print("side_by_side: %d videos, %d missing, %d failed: %s"
          % (made, len(results) - len(jobs), failed, os.path.join(out, "index.html")))
    return 1 if failed or not made else 0


if __name__ == "__main__":
    sys.exit(main())
