#!/bin/bash
# usage: ded_run.sh <bots> <run-tag> [sections 0|1]  -- one client-less FC server run on staging02 (release export), log + box load. Overrides: GPU_SH, DED_OUT.
set -u
bots=$1 tag=$2 sec=${3:-1}
here=$(cd "$(dirname "$0")/.." && pwd)
gpu=${GPU_SH:-$(dirname "$here")/gpu.sh}
. "$here/addons/gs_game/tools/gs_game_box_load.sh"
out=${DED_OUT:-$HOME/perf-bench/ded1204}; mkdir -p $out
log=$out/$tag.log
lb=$(box_load_sample staging02)
GODOT_ROOT=$(dirname "$here") GPU_BOX=staging02 GPU_RELEASE=1 GPU_XORG=0 GPU_TIMEOUT=600 \
  "$gpu" run "$(basename "$here")" --headless res://scenes/ded_probe.tscn -- \
  --port 27411 --bots "$bots" --map cp-orange-x3 --mode ctf --sim_sections "$sec" --probe_warm 20 --probe_secs 60 > "$log" 2>&1
rc=$?
la=$(box_load_sample staging02)
echo "DED_LOAD before=[$lb] after=[$la] rc=$rc" >> "$log"
