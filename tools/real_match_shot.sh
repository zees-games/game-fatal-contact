#!/usr/bin/env bash
# One real-match capture on this machine (docs/real-match-review.md), on gs-game's visual QA shot tool: tools/real_match.gd plays the shipped
# client on real maps with bots and saves first person | behind-right | map overview frames per weapon. Normally started by tools/real_match.sh.
#   tools/real_match_shot.sh [--maps a,b] [--modes ffa,tdm] [--tiers default,low] [--weapons rifle,revolver] [--bots 4] [--out DIR]
exec bash "$(dirname "$0")/../addons/gs_game/tools/gs_game_visual_qa_shot.sh" --script tools/real_match.gd \
  --out screenshots/real_match --fps 5 --keep '^REALMATCH |real_match:' -- "$@"
