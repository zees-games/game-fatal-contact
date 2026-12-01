#!/usr/bin/env bash
# Thin wrapper: the script is shared (gs-game/tools), the game-specific part is tools/qa.conf.
# gs-game is found through the linked addon, so a worktree under ~/wt works as well as a checkout beside gs-game.
cd "$(dirname "$0")/.." || exit 2
# The GPU box gets the tree without .git: stamp the commit first so the profiler report never says "unknown" (gs-profiler build_stamp.sh).
addons/gs_profiler/tools/build_stamp.sh . >/dev/null 2>&1 || true
gsgame=$(dirname "$(dirname "$(readlink -f addons/gs_game)")")
[ -x "$gsgame/tools/perf_budget.sh" ] || gsgame=../gs-game
exec "$gsgame/tools/perf_budget.sh" "$@"
