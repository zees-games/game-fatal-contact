#!/usr/bin/env bash
# First-person luminance probe on a GPU box (tools/fp_light_probe.gd). Run through gpu.sh shot.
#   tools/fp_light_probe_shot.sh [-- --maps a,b --weapons rifle,pistol --modes tdm]
exec bash "$(dirname "$0")/../addons/gs_game/tools/gs_game_visual_qa_shot.sh" --script tools/fp_light_probe.gd \
  --out screenshots/fp_light_probe --keep '^FPPROBE |fp_light_probe' "$@"
