#!/usr/bin/env bash
# On-box half of tools/viewmodel_real_check.sh: the real offline game frame of the first-person weapon (tools/render_viewmodel_real.gd).
#   tools/viewmodel_real.sh [--weapon=pistol,marksman,minigun|all]
set -euo pipefail
cd "$(dirname "$0")/.."
exec timeout "${SHOT_TIMEOUT:-900}" xvfb-run -a godot --path . --resolution "${RESOLUTION:-1280x720}" \
  --script tools/render_viewmodel_real.gd -- "$@"
