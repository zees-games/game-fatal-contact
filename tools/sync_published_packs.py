#!/usr/bin/env python3
"""Regenerate game/fc_published_packs.json (the solo picker's list of delivered map packs).

The registry of what is published, and at which version, is each maps repository's content.lock.json
(fc-dm-maps, fc-surf-dm-maps). Run this after a republish and commit the result; `--check` exits 1
when the file is stale (a suite runs the same comparison when the sibling repositories are present).
"""
import json, os, sys

HERE = os.path.dirname(os.path.abspath(__file__))
GAME = os.path.dirname(HERE)
OUT = os.path.join(GAME, "game", "fc_published_packs.json")
REPOS = ["fc-dm-maps", "fc-surf-dm-maps"]
LEGACY_MODES = ["snipers"]  # FcModes.LEGACY_IDS: played as another mode now


def build(root):
    packs = []
    aliases = {}
    modes = {}
    for repo in REPOS:
        path = os.path.join(root, repo, "content.lock.json")
        if not os.path.exists(path):
            sys.exit("missing %s (clone %s beside this repository)" % (path, repo))
        for p in json.load(open(path))["packs"]:
            packs.append("%s@%s" % (p["id"], p["version"]))
            # A pack id cannot always spell the map id (surf_ny__resist is published as ...-surf-ny-resist): the map keeps
            # its own id, which names the files inside the pack, so the list records it.
            tail = p["id"].split("/")[1]
            tail = tail[len("fc-surf-dm-maps-"):] if tail.startswith("fc-surf-dm-maps-") else tail
            into = os.path.basename(p["into"])
            if tail != into:
                aliases[tail] = into
            # The game modes the start menu offers the map for, before its pack is here to ask.
            zones = os.path.join(root, repo, "zones", into + ".json")
            if os.path.exists(zones):
                named = [m for m in json.load(open(zones)).get("modes", []) if m not in LEGACY_MODES]
                if named:
                    modes[into] = ",".join(named)
    old = {}
    if os.path.exists(OUT):
        old = json.load(open(OUT))
    return {"schema": 1, "from": REPOS, "exclude": old.get("exclude", []), "aliases": aliases, "modes": modes, "packs": packs}


def main():
    root = os.path.dirname(GAME)
    if "--root" in sys.argv:  # a directory holding fc-dm-maps/ and fc-surf-dm-maps/ (a worktree has no siblings)
        root = sys.argv[sys.argv.index("--root") + 1]
    doc = build(root)
    text = json.dumps(doc, indent=1) + "\n"
    if "--check" in sys.argv:
        if not os.path.exists(OUT) or open(OUT).read() != text:
            sys.exit("game/fc_published_packs.json is stale: run tools/sync_published_packs.py")
        return
    open(OUT, "w").write(text)
    print("%d packs" % len(doc["packs"]))


main()
