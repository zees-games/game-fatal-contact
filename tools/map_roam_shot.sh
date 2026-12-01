#!/usr/bin/env bash
# The shot wrapper gs_game_visual_qa.sh hands to a GPU box (gpu.sh runs only tools/*.sh): map_roam.gd under xvfb.
cd "$(dirname "$0")/.." || exit 2
exec bash addons/gs_game/tools/gs_game_visual_qa_shot.sh --script tools/map_roam.gd --out screenshots/map_roam --fps 5 \
  --keep '^ROAM|map_roam:' -- "$@"
