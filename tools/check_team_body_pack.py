#!/usr/bin/env python3
"""The team bodies Fatal Contact wears must carry what its code draws them with.

The bodies come from the fc-player-classes pack (content.lock.json, a store into assets/team_bodies; a packed or
native game fetches the same version at run time, FcTeamBodies.PACK_VERSION). The code moved on without the pack
twice (2026-12-16/17): main went back to the prod pin 0.1.1 (0c14ecb7) while the hand re-rig (gs-player-char
d6f9492) and the side markers (gpc 41f109f/4288b5a/690188c, FC db52b587) shipped only in dev packs. Both suites that
would notice (headless_figure_palm, the team-body checks) SKIP when the pack is not fetched, which CI never does, so
the owner found it in a native build: no armbands, helmet bands or back patches, and a palm folded 40-50 degrees.

Two things are read straight from each GLB (no Godot needed):

  side markers  gs-player-char's team shader marks a vertex whose COLOR_0 is pure green (smoothstep(0.3,0.7,g) times
                1-smoothstep(0.3,0.7,b)) and draws it the full side colour. Every LOD needs some.
  hand rig      the support-hand wrap curls Middle1; a body whose palm is skinned to Middle1 (the old Mixamo Hand
                mapping) folds the palm with it. Middle1's weight must stay a small share of LowerArm's.

Usage: tools/check_team_body_pack.py [DIR] [--fetch]
  DIR      the folder holding fc_swat.glb and fc_military.glb (default assets/team_bodies)
  --fetch  fetch the version content.lock.json pins into a temporary folder first (gs-bootstrap tools/fetch_lock.sh),
           so the check judges the pin itself, not whatever happens to be on disk
Exit 0 all good (or nothing fetched and no --fetch: SKIP), 1 a body lacks something, 2 could not read or fetch.
"""
import json
import os
import struct
import subprocess
import sys
import tempfile

ROOT = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))
PACK_ID = "gamemann/fc-player-classes"
BODIES = ("fc_swat", "fc_military")
## Fewest marker vertices per LOD (fc-player-classes 0.1.2-dev.35 has 336/320 on LOD0; 0.1.1 has none).
MIN_MARKERS = {"LOD0": 64, "LOD1": 16, "LOD2": 8}
## Most Middle1 may weigh against LowerArm, per side (dev.35: 0; 0.1.1: 5-9 times LowerArm).
MAX_MIDDLE1_SHARE = 0.25

_CT = {5126: ("f", 4), 5121: ("B", 1), 5123: ("H", 2)}
_NC = {"SCALAR": 1, "VEC2": 2, "VEC3": 3, "VEC4": 4}


def _smooth(e0: float, e1: float, x: float) -> float:
    t = min(max((x - e0) / (e1 - e0), 0.0), 1.0)
    return t * t * (3.0 - 2.0 * t)


def _read_glb(path: str) -> tuple:
    data = open(path, "rb").read()
    if data[:4] != b"glTF":
        raise ValueError("not a binary glTF")
    jlen = struct.unpack_from("<I", data, 12)[0]
    gltf = json.loads(data[20:20 + jlen])
    off = 20 + jlen
    blen = struct.unpack_from("<I", data, off)[0]
    return gltf, data[off + 8:off + 8 + blen]


def _accessor(gltf: dict, binary: bytes, index: int, normalise: bool = True) -> list:
    acc = gltf["accessors"][index]
    view = gltf["bufferViews"][acc["bufferView"]]
    fmt, size = _CT[acc["componentType"]]
    n = _NC[acc["type"]]
    stride = view.get("byteStride", size * n)
    base = view.get("byteOffset", 0) + acc.get("byteOffset", 0)
    # integer colours and weights are normalised; JOINTS_0 are indices and never are
    scale = (255.0 if fmt == "B" else 65535.0 if fmt == "H" else 1.0) if normalise else 1.0
    out = []
    for i in range(acc["count"]):
        v = struct.unpack_from("<" + fmt * n, binary, base + i * stride)
        out.append(v if scale == 1.0 else tuple(x / scale for x in v))
    return out


def check_body(path: str) -> list:
    """Problems with one GLB, empty when it carries the markers and the fixed hand rig."""
    problems = []
    gltf, binary = _read_glb(path)
    joints = [gltf["nodes"][j].get("name", "") for j in gltf["skins"][0]["joints"]] if gltf.get("skins") else []
    weight = {}
    for mesh in gltf.get("meshes", []):
        name = mesh.get("name", "")
        marked = 0
        for prim in mesh["primitives"]:
            attrs = prim["attributes"]
            if "COLOR_0" in attrs:
                for c in _accessor(gltf, binary, attrs["COLOR_0"]):
                    if _smooth(0.3, 0.7, c[1]) * (1.0 - _smooth(0.3, 0.7, c[2])) > 0.5:
                        marked += 1
            if name == "LOD0" and "JOINTS_0" in attrs and "WEIGHTS_0" in attrs:
                for js, ws in zip(_accessor(gltf, binary, attrs["JOINTS_0"], False), _accessor(gltf, binary, attrs["WEIGHTS_0"])):
                    for j, w in zip(js, ws):
                        if w > 0.0 and int(j) < len(joints):
                            weight[joints[int(j)]] = weight.get(joints[int(j)], 0.0) + w
        need = MIN_MARKERS.get(name, 0)
        if marked < need:
            problems.append("%s has %d side-marker vertices (pure green COLOR_0), needs %d: no armband, helmet band or back patch" % (name, marked, need))
    if not weight:
        problems.append("no skinned LOD0 to read the hand rig from")
    for side in ("L", "R"):
        mid, low = weight.get("Middle1." + side, 0.0), weight.get("LowerArm." + side, 0.0)
        if mid > MAX_MIDDLE1_SHARE * max(low, 1e-6):
            problems.append("the palm is skinned to Middle1.%s (%.0f vs LowerArm %.0f): the old Mixamo Hand mapping, the support wrap folds it (gs-player-char d6f9492)" % (side, mid, low))
    return problems


def _pinned_version() -> str:
    lock = json.load(open(os.path.join(ROOT, "content.lock.json")))
    for entry in lock.get("packs", []):
        if entry.get("id") == PACK_ID:
            return str(entry.get("version"))
    return ""


def _fetch(into: str) -> str:
    """Fetch the pinned pack under `into`; the folder holding the bodies."""
    tool = os.path.join(ROOT, "..", "gs-bootstrap", "tools", "fetch_lock.sh")
    if not os.path.exists(tool):
        # a git worktree sits elsewhere: gs-bootstrap is beside the checkout addons/gs_game links to (as game.sh finds it)
        gs_game = os.path.realpath(os.path.join(ROOT, "addons", "gs_game"))
        tool = os.path.join(gs_game.split("/gs-game/")[0], "gs-bootstrap", "tools", "fetch_lock.sh")
    if not os.path.exists(tool):
        raise FileNotFoundError("gs-bootstrap tools/fetch_lock.sh not found beside this checkout")
    subprocess.run([tool, os.path.join(ROOT, "content.lock.json"), "--root", into, "--only", PACK_ID],
                   check=True, stdout=subprocess.DEVNULL)
    return os.path.join(into, "assets", "team_bodies")


def main(argv: list) -> int:
    fetch = "--fetch" in argv
    args = [a for a in argv if not a.startswith("--")]
    version = _pinned_version()
    tmp = None
    try:
        if fetch:
            tmp = tempfile.TemporaryDirectory(prefix="fc-team-bodies-")
            folder = _fetch(tmp.name)
        else:
            folder = args[0] if args else os.path.join(ROOT, "assets", "team_bodies")
        if not os.path.exists(os.path.join(folder, BODIES[0] + ".glb")):
            print("SKIP team-body pack: %s is not fetched (run with --fetch to judge the pin %s)" % (folder, version))
            return 0
        failed = 0
        for body in BODIES:
            for suffix in (".glb", ".webp.glb"):
                path = os.path.join(folder, body + suffix)
                if suffix == ".webp.glb" and not os.path.exists(path):
                    continue
                problems = check_body(path)
                for p in problems:
                    print("FAIL %s%s: %s" % (body, suffix, p))
                failed += len(problems)
        if failed:
            print("%s lacks what the code draws the team bodies with (%d problems); pin a %s version that has it" % ("%s %s (the pin)" % (PACK_ID, version) if fetch else folder, failed, PACK_ID))
            return 1
        print("ok %s: every body has side markers and the LowerArm palm" % ("%s %s (the pin)" % (PACK_ID, version) if fetch else folder))
        return 0
    except (OSError, ValueError, KeyError, subprocess.CalledProcessError) as e:
        print("ERROR team-body pack check: %s" % e, file=sys.stderr)
        return 2
    finally:
        if tmp is not None:
            tmp.cleanup()


if __name__ == "__main__":
    sys.exit(main(sys.argv[1:]))
