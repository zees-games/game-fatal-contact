#!/usr/bin/env bash
# One avatar and monster smoothness capture: tools/anim_smoothness_avatars.gd is visual_qa.gd with the smoothness rows.
# Started by tools/anim_smoothness.sh; gpu.sh runs only tools/*.sh.
exec bash "$(dirname "$0")/../addons/gs_game/tools/gs_game_visual_qa_shot.sh" --script tools/anim_smoothness_avatars.gd \
  --out screenshots/anim_smoothness_avatars -- "$@"
