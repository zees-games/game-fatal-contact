#!/usr/bin/env bash
# FC's Avatar QA shot tool (gs-game docs/visual-qa.md, gs_game_qa_nightly.sh --shot tools/avatar_qa_shot.sh): the avatar bodies and
# horde monsters through tools/visual_qa.gd, whose figures are procedural (GSHumanoidFigure, no AnimationPlayer), so the clips are
# driven by ground speed and judged by the shared smoothness rows. gpu.sh runs only tools/*.sh.
exec bash "$(dirname "$0")/../addons/gs_game/tools/gs_game_visual_qa_shot.sh" --script tools/visual_qa.gd -- "$@"
