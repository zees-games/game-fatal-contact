#!/usr/bin/env bash
# Rain, wind, snow cover, a sniper bullet in flight and a tornado in the offline client: frames (see air_shot.gd).
set -euo pipefail
cd "$(dirname "$0")/.."
map="${1:-cp-orange-x3}"
shift || true
exec timeout "${SHOT_TIMEOUT:-900}" xvfb-run -a godot --path . --resolution "${RESOLUTION:-1280x720}" \
  --script tools/air_shot.gd -- --map "$map" "$@"
