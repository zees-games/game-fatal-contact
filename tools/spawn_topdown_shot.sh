#!/usr/bin/env bash
# Top-down frames of a map's own and baked spawns (spawn_topdown.gd) on a GPU box under xvfb; gpu.sh runs only tools/*.sh, so
# gs-game's visual QA driver hands this one over (it adds --clip-dir and --fps, which this ignores):
#   rm -rf local_packs && mkdir local_packs && cp -a STAGED/<id> local_packs/
#   bash addons/gs_game/tools/gs_game_visual_qa.sh --shot tools/spawn_topdown_shot.sh --out screenshots/spawn_topdown --no-report -- --local-packs local_packs
set -euo pipefail
cd "$(dirname "$0")/.."
out=screenshots/spawn_topdown
rest=()
while (($#)); do
  case $1 in
    --out) out=$2; shift 2 ;;
    --clip-dir | --fps) shift 2 ;;
    *) rest+=("$1"); shift ;;
  esac
done
mkdir -p "$out"
exec timeout 1200 xvfb-run -a godot --path . --resolution "${RESOLUTION:-1400x1400}" --script tools/spawn_topdown.gd -- --out "$out" "${rest[@]}"
