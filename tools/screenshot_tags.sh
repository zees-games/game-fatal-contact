#!/usr/bin/env bash
# Plays the offline client and saves the health bars and name tags to screenshots/tags_*.png.
# Needs xvfb-run: under --headless every frame it saves is empty. --forward-plus first draws with Vulkan, as a player
# sees it on a GPU box; the default is the browser's renderer.
set -euo pipefail
export GS_SHOT_FRAMES=${GS_SHOT_FRAMES:-8} GS_SHOT_SECS=${GS_SHOT_SECS:-1}
cd "$(dirname "$0")/.."
DRAW=(--rendering-method gl_compatibility --rendering-driver opengl3)
if [ "${1:-}" = --forward-plus ]; then
  shift
  DRAW=(--rendering-method forward_plus --rendering-driver vulkan)
fi
exec timeout 400 xvfb-run -a godot --path . "${DRAW[@]}" --resolution 1280x720 \
  --script res://tools/screenshot_tags.gd -- "$@"
