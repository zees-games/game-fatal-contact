#!/usr/bin/env bash
# The frozen FC web bench, run inside `gpu.sh cdp-run` by gs_game_perf.sh (tools/perf.sh --platform web): the pinned prod web shell and the
# published FC pack in a real GPU Chrome, solo with 4 bots (the ledger's web row), a cold run then a warm run. The page is served
# cross-origin isolated (COOP/COEP) unless PERF_WEB_COI=0, so it can run the threaded engine; the report's tags and notes say what it ran:
# engine=threads|single, natives=native|script, isolated=true|false. Read them before the numbers.
# Env: PERF_OUT (report path), PERF_DURATION (steady seconds), PERF_WEB_RUNS (default 2), PERF_WEB_COI (default 1),
# PERF_WEB_CORES (default 0,2: two physical cores on staging, the owner's 2-core browser; all = no pinning), PERF_WEB_SSH (the box's ssh target),
# PERF_WEB_LOCAL / PERF_WEB_SHELL (an unpublished pack dir / a local shell export, see gs-server-deploy tools/web_bench.mjs), GS_SERVER_DEPLOY.
set -uo pipefail
here=$(cd "$(dirname "$0")/.." && pwd)
deploy=${GS_SERVER_DEPLOY:-/home/gamedev/godot/gs-server-deploy}
[[ -f $deploy/tools/web_bench.mjs ]] || { echo "perf web: no gs-server-deploy at $deploy (set GS_SERVER_DEPLOY)" >&2; exit 2; }
: "${PERF_OUT:?perf web: PERF_OUT is not set; run through tools/perf.sh --platform web}"
log="${PERF_OUT%.json}.web.log"
# gpu.sh cdp-run has no core limit, so pin the Chrome it started (every process; renderers forked later inherit it). Fail rather than
# report an unpinned number as the 2-core row.
cores=${PERF_WEB_CORES:-0,2}
if [[ $cores != all ]]; then
	box=${PERF_WEB_SSH:-gamedev@${GPU_BOX:-staging}.deacon.internal}
	timeout 30 ssh -o BatchMode=yes "$box" "n=0; for p in \$(pgrep -f '[g]pu-chrome-cdp'); do taskset -a -p -c $cores \$p >/dev/null && n=\$((n+1)); done; echo perf web: pinned \$n Chrome processes to cores $cores; test \$n -gt 0" >&2 ||
		{ echo "perf web: could not pin Chrome on $box to cores $cores (PERF_WEB_CORES=all to skip)" >&2; exit 2; }
fi
args=(--secs "${PERF_DURATION:-20}" --runs "${PERF_WEB_RUNS:-2}" --port 8431)
[[ -z ${PERF_WEB_LOCAL:-} ]] || args+=(--local "$PERF_WEB_LOCAL")
[[ -z ${PERF_WEB_SHELL:-} ]] || args+=(--shell "$PERF_WEB_SHELL")
export BENCH_COI=${PERF_WEB_COI:-1}
export PLAYWRIGHT_CORE=${PLAYWRIGHT_CORE:-/home/gamedev/pwcore/node_modules/playwright-core/index.js}
(cd "$deploy" && node tools/web_bench.mjs game-fatal-contact "${args[@]}") 2>&1 | tee "$log"
python3 -I "$here/tools/web_bench_to_perf.py" "$log" "$PERF_OUT" --commit "$(git -C "$here" rev-parse HEAD 2>/dev/null || echo unknown)" \
	--bots "${PERF_BOTS:-4}" --duration "${PERF_DURATION:-20}" --coi "$BENCH_COI" --cores "$cores"
