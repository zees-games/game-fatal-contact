#!/usr/bin/env bash
# The capture half of tools/hold_lab.sh --sheets, run where the GPU is.
cd "$(dirname "$0")/.." || exit 1
exec bash addons/gs_game/tools/gs_game_visual_qa_shot.sh --script tools/hold_lab.gd --out screenshots/hold_lab \
	--keep '^HOLDLAB|SCRIPT ERROR|ERROR: ' -- "$@"
