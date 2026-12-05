#!/bin/bash
# usage: ded_matrix.sh <run-tag> <bots:sections:run,...>  -- a whole matrix as one exclusive staging02 job (children run by tools/ded_probe.gd --probe_matrix); log + box load.
set -u
tag=$1 spec=$2
here=$(cd "$(dirname "$0")/.." && pwd)
gpu=${GPU_SH:-$(dirname "$here")/gpu.sh}
. "$here/addons/gs_game/tools/gs_game_box_load.sh"
out=${DED_OUT:-$HOME/perf-bench/ded1204}; mkdir -p $out
log=$out/$tag.log
lb=$(box_load_sample staging02)
GODOT_ROOT=$(dirname "$here") GPU_BOX=staging02 GPU_RELEASE=1 GPU_XORG=0 GPU_TIMEOUT=2100 \
  "$gpu" run "$(basename "$here")" --headless res://scenes/ded_probe.tscn -- \
  --port 27411 --map cp-orange-x3 --mode ctf --probe_matrix "$spec" --probe_warm 20 --probe_secs 60 > "$log" 2>&1
rc=$?
la=$(box_load_sample staging02)
echo "DED_LOAD before=[$lb] after=[$la] rc=$rc" >> "$log"
