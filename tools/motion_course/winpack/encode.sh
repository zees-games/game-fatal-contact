#!/usr/bin/env bash
# The clips of a station run, as live.sh makes them: encode.sh <out.zip> <new dir>
set -euo pipefail

here="$(cd "$(dirname "$0")" && pwd)"
zip="${1:?out.zip}" out="${2:?new dir}"
[ -e "$out" ] && { echo "encode: $out exists" >&2; exit 2; }
mkdir -p "$out"
unzip -q "$zip" -d "$out"
status=0
for list in "$out"/_frames/*/frames.txt; do
	[ -f "$list" ] || continue
	clip="$(basename "$(dirname "$list")")"
	ffmpeg -nostdin -loglevel error -y -f concat -i "$list" -vf "fps=60,crop=trunc(iw/2)*2:trunc(ih/2)*2" \
		-c:v libx264 -crf 18 -pix_fmt yuv420p "$out/$clip.mp4" || status=1
done
[ -f "$out/meta.json" ] && echo "motion_course: $(python3 -I "$here/../compare.py" --check "$out")"
echo "motion_course: $out ($(find "$out" -maxdepth 1 -name '*.mp4' | wc -l) clips, exit $status)"
exit "$status"
