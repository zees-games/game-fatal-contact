#!/usr/bin/env bash
# Thin wrapper: the script is shared (gs-game/tools), the game-specific part is tools/qa.conf.
cd "$(dirname "$0")/.." || exit 2
# The GPU box gets the tree without .git: stamp the commit first so the profiler report never says "unknown" (gs-profiler build_stamp.sh).
addons/gs_profiler/tools/build_stamp.sh . >/dev/null 2>&1 || true
exec ../gs-game/tools/perf_budget.sh "$@"
