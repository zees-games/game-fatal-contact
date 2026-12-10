#!/usr/bin/env bash
# The frozen perf-budget case (client_bench on a map, 3 bots, 20 ms each way) under the xorg present, with the slowest frames
# named per system (--profile) and the frames around the cover's lift (--stall): where the first-use stall and the RSS come from.
#   tools/stall_probe.sh [map] [seconds]      run from a worktree root through hv local; the box is GPU_BOX (default staging)
cd "$(dirname "$0")/.." || exit 2
GAME=$(basename "$PWD")
export GPU_XORG=1
GPU_TIMEOUT=${GPU_TIMEOUT:-1500} exec timeout -k 10 1800 ../gpu.sh run "$GAME" res://tools/client_bench.tscn -- \
    --map "${1:-dm_pit}" --bots 3 --delay 20 --play --seconds "${2:-20}" ${PROBE_ARGS:---json --stall --profile}
