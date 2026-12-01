#!/usr/bin/env bash
# stamp_natives.sh [PROJECT_DIR] -- writes natives_id.json ({"<platform>": "<gs-sim tag>"}) from addons/gs_sim/bin/.natives-*.
#
# A dot-file never reaches an export's pack, so the profiler's `natives` line read "unknown" in every exported client. Run this
# beside the shared addons/gs_profiler/tools/build_stamp.sh before an export; game/fc_natives_stamp.gd reads the result
# (`*.json` is in the export preset's include_filter). natives_id.json is git-ignored.
set -euo pipefail
cd "${1:-.}"
[ -f project.godot ] || { echo "stamp_natives: no project.godot here" >&2; exit 2; }
out=""
for f in addons/gs_sim/bin/.natives-*; do
  [ -f "$f" ] || continue
  out="$out${out:+, }\"${f##*/.natives-}\": \"$(cut -d' ' -f1 "$f")\""
done
[ -n "$out" ] || { echo "stamp_natives: no addons/gs_sim/bin/.natives-* stamp (run bootstrap); the export would report unknown" >&2; exit 1; }
printf '{%s}\n' "$out" > natives_id.json
echo "stamp_natives: natives_id.json {$out}"
