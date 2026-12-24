#!/usr/bin/env bash
# One real-match avatar capture on this machine (docs/real-match-review.md "Avatars"): tools/real_match_avatars.gd plays the shipped client on real maps
# with bots wearing each team body and saves first person | orbit | opponent-view frames per body, on gs-game's visual QA shot tool.
# Normally started by tools/real_match_avatars.sh.
#   tools/real_match_avatars_shot.sh [--maps a,b] [--modes ffa,tdm] [--tiers default,low] [--bodies fc_swat,fc_military] [--bots 4] [--out DIR]
# With --reloads it films other players' reloads instead (tools/real_match_reloads.gd: --maps, --modes, --bots, --weapons), started on a GPU box by
#   bash addons/gs_game/tools/gs_game_visual_qa.sh --shot tools/real_match_avatars_shot.sh --out screenshots/real_match_reloads --fps 20 --require-gpu \
#     --no-report -- --reloads --maps dm_box --modes ffa --bots 30 --weapons launcher,grenade_launcher,quad_launcher
# With --deaths it films bots dying (tools/real_match_deaths.gd: --maps, --modes, --bots, --cases, --takes), started the same way.
# A stale extracted atlas (Godot never overwrites it) puts the old atlas under a newer pack's UVs: drop it before the import.
bash "$(dirname "$0")/clean_team_body_atlas.sh"
args=()
reloads=0
deaths=0
for arg in "$@"; do
  if [ "$arg" = --reloads ]; then reloads=1; elif [ "$arg" = --deaths ]; then deaths=1; else args+=("$arg"); fi
done
if [ "$reloads" = 1 ]; then
  exec bash "$(dirname "$0")/../addons/gs_game/tools/gs_game_visual_qa_shot.sh" --script tools/real_match_reloads.gd \
    --out screenshots/real_match_reloads --fps 20 --sheet-rate 5 --cell 320 --cols 5 --keep '^RELOADMATCH |real_match' -- "${args[@]}"
fi
if [ "$deaths" = 1 ]; then
  exec bash "$(dirname "$0")/../addons/gs_game/tools/gs_game_visual_qa_shot.sh" --script tools/real_match_deaths.gd \
    --out screenshots/real_match_deaths --fps 20 --sheet-rate 10 --cell 320 --cols 5 --keep '^DEATHMATCH |real_match' -- "${args[@]}"
fi
exec bash "$(dirname "$0")/../addons/gs_game/tools/gs_game_visual_qa_shot.sh" --script tools/real_match_avatars.gd \
  --out screenshots/real_match_avatars --fps 12 --keep '^AVATARMATCH |^AVATARSUP |^AVATARLEG |^AVATARHOLD |^AVATARMESH |^AVATARFLASH |^AVATARPOP |real_match' -- "$@"
