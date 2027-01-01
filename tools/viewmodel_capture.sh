#!/usr/bin/env bash
# First-person view captures, with sound, of the weapons Fatal Contact plays: screenshots/viewmodel/<weapon>/<clip>.mp4 and
# manifest.json (gs-game docs/viewmodel-capture.md). Run as gamedev; --only a,b captures just those weapons.
set -euo pipefail
cd "$(dirname "$0")/.."
exec bash addons/gs_game/tools/gs_game_viewmodel_capture.sh --shot tools/viewmodel_capture_shot.sh --game fatal-contact "$@"
