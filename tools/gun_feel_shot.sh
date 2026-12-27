#!/usr/bin/env bash
# Barrel smoke and gun kick, hip, aimed and on a bot: films them on a GPU box and makes a contact sheet a gun and view here
# (screenshots/gun_feel/sheet_<gun>_<view>.jpg; what is filmed and what fails: gun_feel_shot.gd).
#   tools/gun_feel_shot.sh [rifle,sniper,...]
set -euo pipefail
cd "$(dirname "$0")/.."
guns="${1:-pistol,revolver,smg,rifle,lmg,shotgun,sniper}"
out=screenshots/gun_feel
gpu_sh=${GPU_SH:-/home/gamedev/godot/gs-bootstrap/tools/gpu.sh}
rc=0
"$gpu_sh" shot --timeout "${SHOT_TIMEOUT:-1500}" "$(basename "$PWD")" \
  xvfb-run -a godot --path . --resolution "${RESOLUTION:-1280x720}" --fixed-fps 60 --script tools/gun_feel_shot.gd -- "$guns" || rc=$?
for gun in ${guns//,/ }; do
  for view in hip ads bot; do
    frames=("$out/${gun}_${view}"_*.png)
    [[ -f ${frames[0]} ]] || continue
    ffmpeg -loglevel error -y -pattern_type glob -i "$out/${gun}_${view}_*.png" \
      -vf "scale=640:-1,tile=4x$(((${#frames[@]} + 3) / 4))" -frames:v 1 "$out/sheet_${gun}_${view}.jpg" || true
  done
done
exit "$rc"
