#!/usr/bin/env python3
"""Turn the BROWSER_BENCH lines of gs-server-deploy's tools/web_bench.mjs into one perf report v1 (platform web).

usage: web_bench_to_perf.py LOG OUT [--commit SHA] [--bots N] [--duration S] [--coi 0|1] [--cores 0,2|all]

The last run with frames is the warm run and is the report (run 1 is cold). The page's engine, natives and isolation go in `tags`
and in a notes line, which is the web "profile header": a page that did not run the threaded engine is said out loud.
Exit 1 when no run had frames.
"""
import argparse, json, re, sys, datetime

ap = argparse.ArgumentParser()
ap.add_argument("log"); ap.add_argument("out")
ap.add_argument("--commit", default="unknown"); ap.add_argument("--bots", type=int, default=4)
ap.add_argument("--duration", type=int, default=20); ap.add_argument("--coi", default="1")
ap.add_argument("--cores", default="all")
a = ap.parse_args()
runs = []
for line in open(a.log, errors="replace"):
    m = re.match(r"\s*BROWSER_BENCH (\{.*\})", line)
    if m:
        runs.append(json.loads(m.group(1)))
good = [r for r in runs if r.get("frames")]
if not good:
    print("web_bench_to_perf: no BROWSER_BENCH run had frames", file=sys.stderr); sys.exit(1)
r = good[-1]
engine, natives, isolated = r.get("engine"), r.get("natives"), r.get("isolated")
avg = 1000.0 / r["fps"] if r.get("fps") else r["p50_ms"]
notes = [f"web header: engine={engine} natives={natives} crossOriginIsolated={isolated} (page served with COOP/COEP: {a.coi == '1'}) chrome_cores={a.cores}",
         f"run {r.get('run')} of {len(runs)} (the last, warm); p99 {r.get('p99_ms')} ms, worst {r.get('worst_ms')} ms",
         "requestAnimationFrame deltas on a real GPU Chrome, solo with bots; vsync caps fps at the display rate"]
if a.coi == "1" and (engine != "threads" or not isolated):
    notes.append("WARNING: isolation was requested but the page did not run the threaded engine")
rep = {"schema": "gamespice.perf-report", "schema_version": 1, "schema_minor": 1,
       "made_utc": datetime.datetime.now(datetime.timezone.utc).strftime("%Y-%m-%dT%H:%M:%SZ"), "game_id": "fc",
       "build": {"commit": a.commit, "source": "git" if a.commit != "unknown" else "unknown"},
       "platform": "web", "role": "client", "scene": "embed.html", "map": "", "bots": a.bots, "renderer": "webgl2", "duration_s": a.duration,
       "tags": {"engine": str(engine), "natives": str(natives), "isolated": str(isolated).lower(), "coi_served": "true" if a.coi == "1" else "false", "cores": a.cores},
       "frame": {"count": r["frames"], "ms": {"min": r["p50_ms"], "avg": round(avg, 3), "p50": r["p50_ms"], "p95": r["p95_ms"], "p99": r["p99_ms"], "max": r["worst_ms"]},
                 "fps_avg": r["fps"], "budget_ms": 16.7},
       "notes": notes}
json.dump(rep, open(a.out, "w"), indent=1)
print(a.out)
