#!/usr/bin/env bash
# Every dropped weapon on a floor, every projectile and thrown item in flight and every pickup, one frame each (render_dropfx.gd).
set -euo pipefail
cd "$(dirname "$0")/.."
# A shot workspace keeps an earlier import: a model added since is not in it.
timeout 900 godot --headless --path . --import >/dev/null 2>&1 || echo "render_dropfx: import exited $?" >&2
exec timeout 600 xvfb-run -a godot --path . --resolution "${RESOLUTION:-640x360}" \
  --script tools/render_dropfx.gd -- "$@"
