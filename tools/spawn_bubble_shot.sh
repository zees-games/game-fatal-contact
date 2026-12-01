#!/usr/bin/env bash
# Spawn-protection bubble beside an unprotected body (see spawn_bubble_shot.gd); routed to a GPU box by name.
set -euo pipefail
cd "$(dirname "$0")/.."
exec timeout 300 xvfb-run -a godot --path . --resolution "${RESOLUTION:-1280x720}" \
  --script tools/spawn_bubble_shot.gd -- "${1:-screenshots/spawn_bubble.png}"
