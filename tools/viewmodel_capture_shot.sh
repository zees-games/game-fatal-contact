#!/usr/bin/env bash
# The on-box half of tools/viewmodel_capture.sh (gpu.sh runs only a game's tools/*.sh).
exec bash "$(dirname "$0")/../addons/gs_game/tools/gs_game_viewmodel_shot.sh" --script tools/viewmodel_capture.gd --shards "${VM_SHARDS:-12}" -- --no-turntable --anims idle,draw,fire,ads,reload_empty,reload_tactical,bolt,melee,throw,sprint,inspect,holster "$@"
