#!/usr/bin/env bash
# The Nightly Performance tab's contract for this game: tools/perf.sh --platform native|web --role client|server [--bots N] [--map M]
# [--duration S] [--out report.json]; one perf report v1 out. See addons/gs_game/tools/gs_game_perf.sh for the modes and exit codes.
export PERF_GAME=fc
export PERF_SERVER_SCENE=res://tools/soak.tscn
export PERF_SERVER_BOTS_ARG='--bots %d'
export PERF_SERVER_MAP_ARG='--map %s'
# tools/hotpath_capture.py (gs-profiler): the owner's map, warmed until the bots fight.
export HOTPATH_MAP=omaha-v2
export HOTPATH_WARMUP=40
# The frozen client bench is the owner's match, not the old in-process one (which read 7.7/9.2 ms against the owner's 16.5/22.5):
# the bots think in a loopback sim host, on omaha-v2, at 2560x1440, with the fixed camera (draws repeat run to run). `--bots 31` is 32 players,
# `--bots 63` is 64. PERF_PRESET=legacy is the old row (cp-orange-x3, in-process bots, 1152x648), kept as the secondary.
if [[ ${PERF_PRESET:-owner} == owner ]]; then
	export PERF_BENCH_ARGS="--sim-host 1 --res 2560x1440 --pilot-view fixed ${PERF_BENCH_ARGS:-}"
	has_map=0
	for a in "$@"; do [[ $a == --map ]] && has_map=1; [[ $a == -- ]] && break; done
	[[ $has_map == 1 ]] || set -- "$@" --map omaha-v2
fi
# The box: --box beats PERF_BOX beats GPU_BOX (the fleet's "use staging" switch, which this preset ignored: a run told GPU_BOX=staging
# still queued on staging02, behind a release smoke's Chrome holding the shared lock for up to 2 h, and ended at heavy's 100 min cap).
[[ -n ${PERF_BOX:-} || -z ${GPU_BOX:-} ]] || export PERF_BOX=$GPU_BOX
# PERF_RELEASE=1 benches a release export (the binary players run, tools/perf_bench_release.sh), not the editor binary. A --functions-run
# needs -d, which is editor-only: it keeps the editor binary whatever this says.
if [[ ${PERF_RELEASE:-0} == 1 ]]; then
	fn=0
	for a in "$@"; do [[ $a == --functions || $a == --functions-run ]] && fn=1; [[ $a == -- ]] && break; done
	[[ $fn == 1 ]] || export PERF_BENCH=$(dirname "$0")/perf_bench_release.sh
fi
# --platform web: the frozen web bench (tools/perf_web.sh: pinned prod shell, solo with 4 bots, Chrome on 2 cores, cross-origin isolated so the threaded engine can
# run; the report's tags and notes carry engine/natives/isolated). The page is tunnelled from port 8431.
prev=""
for a in "$@"; do
	[[ $a == -- ]] && break
	[[ $prev == --platform && $a == web ]] && export PERF_WEB_CMD=${PERF_WEB_CMD:-"bash '$(cd "$(dirname "$0")" && pwd)/perf_web.sh'"} PERF_WEB_SERVE=${PERF_WEB_SERVE:-8431}
	prev=$a
done
# A bench on world bins that do not match their manifests measures the legacy-mesh fallback, not the map: refuse it.
_gsg="$(readlink -f "$(dirname "$0")/../addons/gs_game" 2>/dev/null)"
_wchk="${_gsg%/gs-game/*}/gs-bootstrap/tools/check_world_bins.py"
[[ ! -f $_wchk ]] || python3 "$_wchk" "$(dirname "$0")/.." || exit 2
exec bash "$(dirname "$0")/../addons/gs_game/tools/gs_game_perf.sh" "$@"
