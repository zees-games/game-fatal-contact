#!/usr/bin/env bash
# The soak: a dedicated sim server with N bots on cp-orange-x3 for --seconds (default 660), then the tick-cost curve per 30 s window
# and a flat-or-fail verdict (gs-game's gs_game_soak.sh / gs_game_soak_curve.py: exit 0 flat, 1 grew, 2 too short).
# tools/soak_curve.sh [--bots 63] [--box staging02] [--seconds 660] [--out LOG] [--nodes 8] [--depth 3] [--client] [--overlay-old]
# --client runs the real client hosting the sim (perf_bench --sim-host 1) with the client-side sampler (tools/soak_sampler.gd):
# SOAK_CLIENT / SOAK_CLASSES / SOAK_TREE lines every 30 s, and the verdict on the host's tick curve. Needs the bench's box (hv).
# --nodes N adds the SOAK_NODES class histogram line per window. A dedicated server never builds the client's bodies, arms or UI,
# so this covers the sim's growth only; a client that hosts the sim logs the same lines when its bench passes --soak_nodes.
set -uo pipefail
here=$(cd "$(dirname "$0")" && pwd)
bots=63 box=${GPU_BOX:-staging02} seconds=660 out="" nodes=0 client=0 depth=0 old=""
while [[ $# -gt 0 ]]; do
	case $1 in
		--bots) bots=$2; shift 2 ;;
		--box) box=$2; shift 2 ;;
		--seconds) seconds=$2; shift 2 ;;
		--out) out=$2; shift 2 ;;
		--nodes) nodes=$2; shift 2 ;;
		--depth) depth=$2; shift 2 ;;
		--client) client=1; shift ;;
		--overlay-old) old="--overlay-old 1"; shift ;;  # the view-overlay levers off (fc_weapons 70's before), with --client
		*) echo "soak_curve: unknown $1" >&2; exit 64 ;;
	esac
done
if [[ $client == 1 ]]; then
	# The bench's box timeout defaults to 900 s, which ended a 1200 s ask at ~812 s (exit 124): give it the run plus startup and warmup.
	export GPU_TIMEOUT=${GPU_TIMEOUT:-$((seconds + 600))}
	PERF_SOAK_ARGS_BEFORE="--box $box --tag soak" PERF_SOAK_ARGS="--map cp-orange-x3 --mode ffa --bots $((bots - 1)) --pilot-view sweep --sim-host 1 --soak-every 30 --soak-nodes $((nodes > 0 ? nodes : 12)) --soak-orphans 1 --soak-owners ${SOAK_OWNERS:-8} $([ "$depth" -gt 0 ] && echo "--soak-depth $depth") $old" \
		exec bash "$here/../addons/gs_game/tools/gs_game_soak.sh" --seconds "$seconds" --warmup 60
fi
[[ -n $out ]] || out=$HOME/logs/perf/fc/soak-$(date +%Y%m%d-%H%M)-$bots-$box.log
mkdir -p "$(dirname "$out")"
gpu=${GS_GPU_SH:-$HOME/godot/gs-bootstrap/tools/gpu.sh}
[[ -f $gpu ]] || gpu=/home/gamedev/godot/gs-bootstrap/tools/gpu.sh
GODOT_ROOT=$(dirname "$(readlink -f "$here/..")") GPU_BOX=$box GPU_XORG=0 GPU_TIMEOUT=$((seconds + 1140)) \
	bash "$gpu" run "$(basename "$(readlink -f "$here/..")")" --headless -- --sim_server 1 --port $((27000 + RANDOM % 900)) \
	--bots "$bots" --map cp-orange-x3 --mode ctf --sim_bench_sec "$seconds" --sim_grow_sec 0 --soak_nodes "$nodes" > "$out" 2>&1
exec bash "$here/../addons/gs_game/tools/gs_game_soak.sh" --log "$out" --warmup 60
