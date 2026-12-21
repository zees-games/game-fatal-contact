#!/usr/bin/env bash
# F9 and `;` as real key events in an offline match, a frame each, into screenshots/fc_keys_*.png (tools/workbench_keys_shot.gd).
# `-- --sim_host 1` plays it as a desktop launch does: a server process beside the client, joined over loopback.
set -euo pipefail
cd "$(dirname "$0")/.."
exec timeout 300 xvfb-run -a -s "-screen 0 1600x900x24" godot --path . --resolution 1600x900 res://tools/workbench_keys_shot.tscn "$@"
