#!/usr/bin/env bash
# One weapon smoothness capture on gs-game's visual QA shot tool: tools/anim_smoothness.gd is anim_review.gd with the smoothness
# rows (docs/anim-review.md, "Smoothness"). Started by tools/anim_smoothness.sh; gpu.sh runs only tools/*.sh.
exec bash "$(dirname "$0")/../addons/gs_game/tools/gs_game_visual_qa_shot.sh" --script tools/anim_smoothness.gd \
  --out screenshots/anim_smoothness --keep '^ANIM(REVIEW|SMOOTH) |ERROR: .*(anim_smoothness|anim_review|weapon_lab)' -- --no-turntable "$@"
