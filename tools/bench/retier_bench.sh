#!/usr/bin/env bash
# The live re-tier bench (docs/netcode.md, FcTickRetier): the sim host alone, headless, CTF on cp-orange-x3, started at 3 bots and
# grown to N (the owner's 32 and 64) after --grow-sec, on one pinned GPU box (default staging02, fallback staging). Every run's log goes
# to gs-profiler's tools/sim_host_to_perf.py, which prints the per-rate phases (ticks/s, tick p50/p95/max against the budget, over
# counts, rewind fallbacks, stranded bots) and, with --ingest, writes a perf report v1.1 and runs `nightly perf ingest` (the ledger row).
#
#   tools/bench/retier_bench.sh [--box staging02] [--bots 64] [--start-bots 3] [--grow-sec 30] [--seconds 150] [--label L]
#                               [--retier 1|0] [--ingest] [--functions|--fine] [--logs DIR] [--cvar name=value]...
# One run per call; run it once before and once after a batch (label before/after), never an A/B per change.
set -euo pipefail
here=$(cd "$(dirname "$0")/../.." && pwd)
gpu=${GPU_SH:-/home/gamedev/godot/gs-bootstrap/tools/gpu.sh}
conv=${SIM_HOST_TO_PERF:-/home/gamedev/godot/gs-profiler/tools/sim_host_to_perf.py}
box=${PERF_BOX:-staging02} bots=64 start=3 grow=30 seconds=150 label="" retier=1 ingest=0 fn=0 map=cp-orange-x3 mode=ctf
logs=${RETIER_BENCH_LOGS:-/home/gamedev/perf-bench/retier}
cvars=()
while (($#)); do
	case $1 in
	--box) box=$2; shift 2 ;;
	--bots) bots=$2; shift 2 ;;
	--start-bots) start=$2; shift 2 ;;
	--grow-sec) grow=$2; shift 2 ;;
	--seconds) seconds=$2; shift 2 ;;
	--label) label=$2; shift 2 ;;
	--retier) retier=$2; shift 2 ;;
	--map) map=$2; shift 2 ;;
	--ingest) ingest=1; shift ;;
	--functions) fn=1; shift ;;
	--fine) fn=2; shift ;;
	--logs) logs=$2; shift 2 ;;
	--cvar) cvars+=(--cvar "$2"); shift 2 ;;
	-h | --help) sed -n '2,10p' "$0"; exit 0 ;;
	*) echo "retier_bench: unknown argument $1" >&2; exit 2 ;;
	esac
done
[[ -x $gpu ]] || { echo "retier_bench: need gpu.sh ($gpu)" >&2; exit 2; }
mkdir -p "$logs"
rev=$(git -C "$here" rev-parse --short HEAD 2>/dev/null || echo unknown)
log="$logs/$(date +%Y%m%d-%H%M%S)-$box-$map-$bots-retier$retier-$rev.log"
echo "retier_bench: $start -> $bots bots at ${grow}s, sv_retier=$retier on $box ($map, ${seconds}s, $rev) -> $log" >&2
GODOT_ROOT=$(dirname "$here") GPU_BOX=$box GPU_XORG=0 GPU_TIMEOUT=${GPU_TIMEOUT:-$((seconds + 900))} \
	"$gpu" run "$(basename "$here")" --headless -- --sim_server 1 --port $((27300 + RANDOM % 500)) --bots "$start" \
	--map "$map" --mode "$mode" --sim_bench_sec "$seconds" --sim_grow_bots "$bots" --sim_grow_sec "$grow" \
	--sim_tick_raw 1 --sim_sections "$fn" --cvar "sv_retier=$retier" "${cvars[@]}" > "$log" 2>&1 \
	|| echo "retier_bench: run exited $? (see $log)" >&2
args=(--game fc --map "$map" --bots "$bots" --box "$box" --commit "$rev" --label "${label:-retier$retier}")
((ingest)) && args+=(--ingest)
[[ -f $conv ]] || { echo "retier_bench: no converter $conv (log kept: $log)" >&2; exit 2; }
python3 -B "$conv" "$log" "${args[@]}"
