#!/usr/bin/env bash
# One real-match avatar capture on this machine (docs/real-match-review.md "Avatars"): tools/real_match_avatars.gd plays the shipped client on real maps
# with bots wearing each team body and saves first person | orbit | opponent-view frames per body, on gs-game's visual QA shot tool.
# Normally started by tools/real_match_avatars.sh.
#   tools/real_match_avatars_shot.sh [--maps a,b] [--modes ffa,tdm] [--tiers default,low] [--bodies fc_swat,fc_military] [--bots 4] [--out DIR]
# A stale extracted atlas (Godot never overwrites it) puts the old atlas under a newer pack's UVs: drop it before the import.
bash "$(dirname "$0")/clean_team_body_atlas.sh"
exec bash "$(dirname "$0")/../addons/gs_game/tools/gs_game_visual_qa_shot.sh" --script tools/real_match_avatars.gd \
  --out screenshots/real_match_avatars --fps 12 --keep '^AVATARMATCH |^AVATARSUP |^AVATARLEG |^AVATARHOLD |^AVATARMESH |^AVATARFLASH |^AVATARPOP |real_match' -- "$@"
