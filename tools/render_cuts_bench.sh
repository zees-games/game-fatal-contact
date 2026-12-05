#!/usr/bin/env bash
# One queued staging02 slot for the render cuts (game/fc_render_cuts.gd; nightly perf-fc-render-prop-lead): the 63-bot census scene,
# cuts off (A) against all cuts on (B), interleaved A,B,A,B,A,B on a release export, then one parity pass (six fixed stops, time frozen,
# a shot cuts off and one cuts on, pixel-diffed in the bench: CUTS_PARITY lines) whose PNGs are pulled to ./screenshots/cuts_parity.
# Run as gamedev:  heavy -- tools/render_cuts_bench.sh [GUN_RANGE SMALL_SHADOW]
set -euo pipefail
cd "$(dirname "$0")/.."
gun=${1:-45} small=${2:-0.5}
common=(--bots 63 --map cp-orange-x3 --mode ctf --sim-host 1 --pilot-view fixed --seconds 30)
cuts="--cut-gun-range $gun --cut-small-shadow $small --cut-idle-quads 1"
tools/perf_bench.sh --release --ab . ".::$cuts" -n 3 -- "${common[@]}"
out=screenshots/cuts_parity
mkdir -p "$out"
tools/perf_bench.sh --release --tag cutsparity -- "${common[@]}" --seconds 6 --res 1280x720 $cuts --cuts-parity 1 --cuts-dir /tmp/cuts_parity \
	> /dev/null
grep -a -h CUTS_PARITY "$(ls -t /home/gamedev/perf-bench/*cutsparity*.log | head -1)" || echo "no CUTS_PARITY lines"
GPU_BOX=staging02 /home/gamedev/godot/gs-bootstrap/tools/gpu.sh exec "tar -C /tmp -cf - cuts_parity" | tar -C "$out" -xf - --strip-components=1
ls "$out"
