#!/usr/bin/env bash
# The motion course in a live match: server + real client, filmed; then one clip per segment and view.
# --emotes[=id,id] runs emotes.gd instead: a performer client emotes, an observer films it (--size 640x720).
#   tools/motion_course/live.sh [--run NAME] [any live.gd argument: --lag 60 --loss 0.02 --segments idle,walk ...]
# --weapons[=rifle,knife] runs weapons.gd instead of the course and adds weapons.json, weapons.txt and timing.json.
# GPU capture (as gamedev): gs-bootstrap tools/gpu.sh shot --pull screenshots/motion_course <project> tools/motion_course/live.sh
# Out: screenshots/motion_course/<run>/{motion.json,meta.json,<segment>_<view>.mp4}
set -uo pipefail
cd "$(dirname "$0")/../.."
run="$(date -u +%Y%m%d-%H%M%S)"
if [ "${1:-}" = "--run" ]; then run="$2"; shift 2; fi
out="$PWD/screenshots/motion_course/$run"
rm -rf "$out"; mkdir -p "$out"
export MOTION_COMMIT="${MOTION_COMMIT:-$(git rev-parse --short HEAD 2>/dev/null || true)}"
godot="${GODOT:-godot}"
limit="${MOTION_TIMEOUT:-900}"
scene=res://tools/motion_course/live.tscn
# --weapons[=a,b]: the client is a SceneTree script, so it can sample with anim_review.gd's own _sample().
client=("$scene")
weapons=""
emotes=""
for arg in "$@"; do
	case "$arg" in
		--weapons*) weapons=1; client=(-s res://tools/motion_course/live_lab.gd) ;;
		# emotes.gd: a second client performs, this one watches.
		--emotes*) emotes=1; scene=res://tools/motion_course/emotes.tscn; client=("$scene") ;;
	esac
done
# A fresh worktree has no import cache; without it neither process can load the game.
# .godot/imported alone is not enough: an import that was killed leaves it half filled.
if [ ! -f .godot/motion_imported ]; then
	timeout 900 "$godot" --headless --path . --import >"$out/import.log" 2>&1 && : >.godot/motion_imported
fi

# A scene whose script does not parse never quits: check first.
for script in live.gd live_lab.gd emotes.gd; do
	if ! timeout 300 "$godot" --headless --path . --check-only --script "res://tools/motion_course/$script" >"$out/check.log" 2>&1; then
		grep -A1 -E "SCRIPT ERROR|Parse Error" "$out/check.log" | head -20
		echo "motion_course: $script does not parse ($out/check.log)"
		exit 2
	fi
done

timeout "$limit" "$godot" --headless --path . "$scene" -- --role server --out "$out" "$@" >"$out/server.log" 2>&1 &
server=$!
trap 'kill "$server" 2>/dev/null' EXIT

# Without a hardware Vulkan GPU, Forward+ on lavapipe segfaults compiling the first 3D material (tools/screenshot.sh,
# fc-windowed-client-crash-1): draw with gl_compatibility there unless RENDERER is set (RENDERER= keeps the default).
if [ -z "${RENDERER+x}" ] && ! vulkaninfo --summary 2>/dev/null | grep -qE 'PHYSICAL_DEVICE_TYPE_(DISCRETE|INTEGRATED)_GPU'; then
	RENDERER=gl_compatibility
	echo "motion_course: no Vulkan GPU, drawing with gl_compatibility: the clips are not the shipped renderer" >&2
fi
wrap=()
[ -z "${DISPLAY:-}" ] && wrap=(xvfb-run -a -s "-screen 0 1280x720x24")
if [ -n "$emotes" ]; then
	timeout "$limit" "${wrap[@]}" "$godot" --path . --audio-driver Dummy --resolution "${MOTION_WINDOW:-640x360}" --max-fps 60 ${RENDERER:+--rendering-method "$RENDERER"} \
		"$scene" -- --role performer --out "$out" "$@" >"$out/performer.log" 2>&1 &
	trap 'kill "$server" $! 2>/dev/null' EXIT
fi
timeout "$limit" "${wrap[@]}" "$godot" --path . --audio-driver Dummy --resolution "${MOTION_WINDOW:-640x360}" --max-fps 60 ${RENDERER:+--rendering-method "$RENDERER"} \
	"${client[@]}" -- --role client --out "$out" "$@" >"$out/client.log" 2>&1
status=$?
# The performer writes its clips after its last frame.
[ -n "$emotes" ] && { wait $! 2>/dev/null || status=1; }

for list in "$out"/_frames/*/frames.txt; do
	[ -f "$list" ] || continue
	clip="$(basename "$(dirname "$list")")"
	ffmpeg -nostdin -loglevel error -y -f concat -safe 0 -i "$list" -vf "fps=60,crop=trunc(iw/2)*2:trunc(ih/2)*2" \
		-c:v libx264 -crf 18 -pix_fmt yuv420p "$out/$clip.mp4" || status=1
done
[ -z "${MOTION_KEEP_FRAMES:-}" ] && [ "$status" = 0 ] && rm -rf "$out/_frames"

if [ -n "$weapons" ] && [ -f "$out/weapons.json" ]; then
	python3 -I tools/motion_course/weapon_report.py "$out/weapons.json" >"$out/weapons.txt" || echo "motion_course: weapon_report fails (see $out/weapons.txt)"
fi
grep -hE "^motion_course|SCRIPT ERROR|Parse Error" "$out"/*.log | head -60
# The achieved frame rate, and whether compare.py will take this run (it refuses software and slow ones).
[ -f "$out/meta.json" ] && echo "motion_course: $(python3 -I tools/motion_course/compare.py --check "$out")"
echo "motion_course: $out ($(ls "$out"/*.mp4 2>/dev/null | wc -l) clips, exit $status)"
exit "$status"
