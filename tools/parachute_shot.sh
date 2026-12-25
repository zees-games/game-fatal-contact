#!/usr/bin/env bash
# The parachute canopy from outside, from the wearer's eye and after the landing (see parachute_shot.gd).
set -euo pipefail
cd "$(dirname "$0")/.."
exec timeout 300 xvfb-run -a godot --path . --fixed-fps 60 --resolution "${RESOLUTION:-1280x720}" \
  --script tools/parachute_shot.gd
