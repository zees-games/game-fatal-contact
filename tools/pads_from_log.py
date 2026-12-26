#!/usr/bin/env python3
"""Writes <worlds>/<id>/<id>.pads.json from place_pads log lines, for runs on a box that cannot write back.
usage: pads_from_log.py WORLDS_DIR LOG... ; prints "id pads area reason" per map."""
import json, os, sys

worlds, pads, maps = sys.argv[1], {}, {}
for log in sys.argv[2:]:
    for line in open(log, errors="replace"):
        if line.startswith("PADS "):
            row = json.loads(line[5:])
            pads[row["id"]] = row["pads"]
        elif line.startswith("MAP "):
            row = json.loads(line[4:])
            maps[row["id"]] = row
for mid in sorted(maps):
    row, out = maps[mid], pads[mid]
    path = os.path.join(worlds, mid, mid + ".pads.json")
    # A probe that could not run says nothing about the map: leave its file alone.
    if row.get("reason") not in ("no manifest", "no drawn world"):
        if out:
            body = ",\n".join("\t\t" + json.dumps(p, separators=(",", ":")) for p in out)
            open(path, "w").write('{\n\t"format": "gs-vehicle-pads",\n\t"version": 1,\n\t"vehicle_pads": [\n%s\n\t]\n}\n' % body)
        elif os.path.exists(path):
            os.remove(path)
    print(mid, len(out), row.get("area", "-"), row.get("reason", ""), sep="\t")
