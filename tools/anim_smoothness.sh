#!/usr/bin/env bash
# The animation smoothness check (docs/anim-review.md, "Smoothness"): gs-game's anim_smoothness rows (smooth_pop, smooth_snap,
# smooth_speed, smooth_bones) on every weapon clip (first person: arms and gun; third person: the player's body) and on every
# avatar body and monster clip. Writes screenshots/anim_smoothness/smoothness.md and prints the failing clips.
#   tools/anim_smoothness.sh <game-dir> [weapon[,weapon]|all] [--avatars-only|--weapons-only] [--items avatar_x,grunt] [--anims draw,holster] [--fps 60] [--soft]
# Both captures run through gs-game's visual QA driver (a GPU box through gpu.sh shot, heavy here when none takes it); run as gamedev.
set -euo pipefail
game=${1:?usage: anim_smoothness.sh <game-dir> [weapon|all] [--avatars-only|--weapons-only] [--soft]}
shift
weapons=all
[[ ${1:-} != "" && $1 != --* ]] && { weapons=$1; shift; }
do_w=1 do_a=1 fps=60 soft=() items=() anims=()
while (($#)); do
  case $1 in
    --avatars-only) do_w=0; shift ;;
    --weapons-only) do_a=0; shift ;;
    --items) items=(--only "$2"); shift 2 ;;
    --anims) anims=(--anims "$2"); shift 2 ;;
    --fps) fps=$2; shift 2 ;;
    --soft) soft=(--soft); shift ;;
    *) echo "anim_smoothness.sh: unknown argument $1" >&2; exit 2 ;;
  esac
done
cd "$game"
rc=0
pick=()
[[ $weapons == all ]] || pick=(--only "$weapons")
if ((do_w)); then
  bash addons/gs_game/tools/gs_game_visual_qa.sh --shot tools/anim_smoothness_shot.sh --out screenshots/anim_smoothness --fps "$fps" \
    --fresh "$weapons" --no-report "${soft[@]}" -- "${pick[@]}" "${anims[@]}" || rc=$?
fi
if ((do_a)); then
  bash addons/gs_game/tools/gs_game_visual_qa.sh --shot tools/anim_smoothness_avatars_shot.sh --out screenshots/anim_smoothness_avatars --fps "$fps" \
    --fresh all --no-report "${soft[@]}" -- "${items[@]}" || rc=$?
fi
python3 - "$( ((do_w)) && echo screenshots/anim_smoothness/capture.log || echo -)" "$( ((do_a)) && echo screenshots/anim_smoothness_avatars/capture.log || echo -)" screenshots/anim_smoothness/smoothness.md <<'PY' || rc=$?
import json, os, sys
wlog, alog, report = sys.argv[1:4]
rows = []  # (group, item, clip, view, pass, fails)
if os.path.exists(wlog):
    for l in open(wlog, errors="replace"):
        if l.startswith("ANIMSMOOTH {"):
            r = json.loads(l[len("ANIMSMOOTH "):])
            rows.append(("weapon", r["weapon"], r["anim"], r["view"], r["pass"], r["fail"]))
if os.path.exists(alog):
    for l in open(alog, errors="replace"):
        if l.startswith("VISUALQA {"):
            r = json.loads(l[len("VISUALQA "):])
            if "pass" in r:
                sm = [c for c in r.get("checks", []) if c["check"].startswith("smooth_")]
                bad = ["%s %s: %s" % (c["check"], c["value"], c["note"]) for c in sm if not c["pass"]]
                rows.append(("avatar" if r["item"].startswith("avatar_") else "monster", r["item"], r["clip"], "body", not bad, bad))
rows = sorted(set((g, i, c, v, p, tuple(f)) for g, i, c, v, p, f in rows))
fails = [r for r in rows if not r[4]]
lines = ["# Animation smoothness", "", "| group | item | clip | view | verdict | why |", "|---|---|---|---|---|---|"]
for g, i, c, v, p, f in rows:
    lines.append("| %s | %s | %s | %s | %s | %s |" % (g, i, c, v, "PASS" if p else "FAIL", "; ".join(f)))
lines += ["", "%d clips, %d FAIL" % (len(rows), len(fails))]
os.makedirs(os.path.dirname(report), exist_ok=True)
open(report, "w").write("\n".join(lines) + "\n")
for g, i, c, v, p, f in fails:
    print("FAIL %s %s %s %s: %s" % (g, i, c, v, "; ".join(f)))
print("anim_smoothness: %d clips, %d PASS, %d FAIL; report %s" % (len(rows), len(rows) - len(fails), len(fails), os.path.abspath(report)))
if not rows:
    sys.exit("anim_smoothness: nothing captured (see the capture.log files; llvmpipe crashes, so wait for a GPU box)")
PY
exit $rc
