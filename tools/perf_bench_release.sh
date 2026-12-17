#!/usr/bin/env bash
# tools/perf_bench.sh as a release export (what players run, ~27% faster than the editor binary): tools/perf.sh PERF_RELEASE=1 uses this
# as its PERF_BENCH. A run with --functions (-d) is editor-only and gs-game refuses -d with --release, so that run stays on perf_bench.sh.
exec bash "$(dirname "$0")/perf_bench.sh" --release "$@"
