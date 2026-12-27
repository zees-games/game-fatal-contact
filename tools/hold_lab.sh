#!/usr/bin/env bash
# Every weapon on any avatar in the real client. See docs/anim-review.md.
#   bash tools/hold_lab.sh                      the tuning window (needs a display)
#   bash tools/hold_lab.sh --sheets [...]       contact sheets in screenshots/hold_lab/sheets (GPU box when one is free)
# Options: --only a,b --avatars swat,trooper --clips idle,aim,... --views fp,front,side,behind --map <id>
set -euo pipefail
cd "$(dirname "$0")/.."
if [[ ${1:-} == --sheets ]]; then
	exec bash addons/gs_game/tools/gs_game_visual_qa.sh --shot tools/anim_review_shot.sh --out screenshots/hold_lab --fresh all --no-report -- --holdlab "$@"
fi
exec "${GODOT:-godot}" --path . --script tools/hold_lab.gd -- "$@"
