#!/usr/bin/env bash
# The map roam (docs/map-roam.md): gs-game's shared driver with this game's tools/map_roam.conf.
exec bash "$(dirname "$0")/../addons/gs_game/tools/gs_game_map_roam.sh" "$@"
