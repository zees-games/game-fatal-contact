#!/usr/bin/env bash
# The real-match review (docs/real-match-review.md): gs-game's shared driver with this game's tools/real_match.conf.
#   tools/real_match.sh --avatars [...]  the avatar mode: tools/real_match_avatars.sh (bots wearing fc_swat / fc_military)
[[ ${1:-} == --avatars ]] && { shift; exec bash "$(dirname "$0")/real_match_avatars.sh" "$@"; }
exec bash "$(dirname "$0")/../addons/gs_game/tools/gs_game_real_match.sh" "$@"
