#!/usr/bin/env bash
# tools/screenshot.sh must run `godot --import` before it renders anything: in a checkout without
# .godot/imported the gs_map sky panorama (addons/gs_map/sky/*.jpg) loads as null and every map shot
# gets a black or grey backdrop (fc-footage-2026-12-05). Source-only.
#   tools/check_shot_import.sh        exit 0 = the import line comes before the first render
set -uo pipefail
cd "$(dirname "${BASH_SOURCE[0]}")/.." || exit 2
f=tools/screenshot.sh
imp=$(grep -n -m1 -- '--import' "$f" | cut -d: -f1)
run=$(grep -n -v -E '^[0-9]*:?[[:space:]]*#' "$f" | grep -m1 -E 'xvfb-run' | cut -d: -f1 | cut -d: -f1)
if [ -z "$imp" ]; then echo "$f: no godot --import before rendering (the sky panorama loads as null in a fresh checkout)"; exit 1; fi
if [ -n "$run" ] && [ "$imp" -gt "$run" ]; then echo "$f:$imp: --import comes after the first render at line $run"; exit 1; fi
exit 0
