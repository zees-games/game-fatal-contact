#!/usr/bin/env bash
# The gs-game visual judge on a motion-course run: one verdict.json per segment. A wrapper only; the judge, its rubric,
# the GPU gate, the three fresh passes and the audit are gs-game's gs_game_visual_judge.sh. Run it as gamedev (the judge
# refuses a transcript owned by the pack's author):
#   tools/motion_course/judge.sh screenshots/motion_course/<run> [--segments a,b] [--log CAPTURE.log] [judge args...]
# In: <run>/meta.json and <run>/<segment>_<view>.mp4 (the views meta.json names; live.sh).
# Each segment becomes <run>/judge_clips/<segment>/course.mp4 (the views side by side, first person leftmost) with
# a filmstrip sheet of the side and front views (of the first person on a weapons run). Out: <run>/judge/<segment>/verdict.json.
# The GPU proof is the run's client.log (Godot's "Using Device" line) or --log (gpu.sh's "takes this frame" output).
# Other arguments go to the judge (--no-judge builds the packs only, --model, --give-up ...).
# Judge spend: one judge for a segment that fails, three for one that passes. --segments limits it.
# Exit: the highest of the judge's exits (0 all ready, 1 not ready, 3 filed, 5 no valid verdict); 2 usage; 4 no GPU/clips.
set -uo pipefail
root=$(cd "$(dirname "$0")/../.." && pwd)
die() { echo "motion_course/judge.sh: $2" >&2; exit "$1"; }
(($#)) && [[ $1 != -* ]] || die 2 "usage: judge.sh <run dir> [--segments a,b] [--log FILE] [judge args...]"
run=$(readlink -f "$1"); shift
[[ -d $run ]] || die 2 "no run directory $run"
segments= extra=() logs=()
while (($#)); do
  case $1 in
    --segments) segments=,${2:?--segments needs a list},; shift 2 ;;
    --log) logs+=("$(readlink -f "${2:?--log needs a file}")"); shift 2 ;;
    *) extra+=("$1"); shift ;;
  esac
done

# A software-rendered run is not evidence, whatever its logs say.
renderer=$(python3 -I -c 'import json,sys; print(json.load(open(sys.argv[1])).get("renderer") or "")' "$run/meta.json" 2> /dev/null)
[[ -n $renderer ]] || die 4 "$run/meta.json is missing or names no renderer: not judged"
! grep -qiE 'llvmpipe|softpipe|lavapipe|swiftshader|software' <<< "$renderer" || die 4 "the run rendered on software ($renderer): record it on a GPU box"

judge=${GS_GAME_JUDGE:-}
for j in "$root/addons/gs_game/tools" "$root/../gs-game/addons/gs_game/tools" /home/gamedev/godot/gs-game/addons/gs_game/tools; do
  [[ -n $judge ]] || { [[ -f $j/gs_game_visual_judge.sh ]] && judge=$j/gs_game_visual_judge.sh; }
done
[[ -f $judge ]] || die 2 "no gs_game_visual_judge.sh (link the gs-game addon, or set GS_GAME_JUDGE)"
game=$(basename "$(git -C "$root" remote get-url origin 2> /dev/null)" .git)

# The judge's rubric covers pops, floating, clipping and floaty timing; this names the motion rules of the course. It goes
# in as --subject, the judge's only per-run text. No double quotes: the judge's prompt quotes the subject.

clips=$run/judge_clips
rm -rf "$clips"; mkdir -p "$clips" || die 2 "cannot write $clips"
# Only real capture logs: the judge reads the GPU line from them.
for f in "$run"/client.log "$run"/capture*.log "${logs[@]}"; do [[ -f $f ]] && cp "$f" "$clips/"; done

# The course films four views, a weapons run only the first person: the run's meta.json names them.
named=$(python3 -I -c 'import json,sys; print(" ".join(json.load(open(sys.argv[1])).get("views") or []))' "$run/meta.json")
views=()
for v in first side front follow; do [[ " $named " == *" $v "* ]] && views+=("$v"); done
((${#views[@]})) || die 4 "$run/meta.json names no views"
shown='four views of the same moment side by side, left to right: first person, side, front, follow camera'
strips='the side and front views'
((${#views[@]} > 1)) || { shown='the first person view alone'; strips='that view'; }
rules="a character motion course filmed in a live match. The clip is $shown (this overrides the camera names and count in pack.txt). The *_burst*_sheet.png files are filmstrips of $strips, every 3rd frame at 60 fps from the middle of the segment (not a weapon press). Report as a defect, naming view and time: robotic or rigid movement (stiff torso, arms or head; no weight shift, anticipation or follow-through; linear starts and stops); skating or sliding feet (a planted foot moving over the ground, step rate not matching travel speed, legs still while the body moves); pops, snaps, flips or jitter of a limb, weapon, body or facing between frames; floating or sinking (feet above or in the floor); both feet off the floor outside a jump or fall. Segment"
sheets=()
for v in side front; do [[ " ${views[*]} " == *" $v "* ]] && sheets+=("$v"); done
((${#sheets[@]})) || sheets=("${views[0]}")
font=/usr/share/fonts/truetype/dejavu/DejaVuSans-Bold.ttf
shopt -s nullglob
declare -A found=()
for f in "$run"/*.mp4; do
  n=$(basename "$f" .mp4); v=${n##*_}; s=${n%_*}
  [[ " ${views[*]} " == *" $v "* && $s != "$n" ]] && found[$s]=1
done
((${#found[@]})) || die 4 "no <segment>_<view>.mp4 in $run"
if [[ -n $segments ]]; then
  for s in ${segments//,/ }; do [[ -n ${found[$s]:-} ]] || die 4 "--segments $s: no clips for it in $run"; done
fi

# Combine one segment: every view must be there, a missing camera is never silently left out.
combine() {
  local s=$1 dir=$clips/$1 in=() graph= v h n i=0 first
  mkdir -p "$dir"
  for v in "${views[@]}"; do [[ -f $run/${s}_$v.mp4 ]] || { echo "motion_course/judge.sh: $s has no $v view" >&2; return 1; }; done
  h=$(ffprobe -v error -select_streams v:0 -show_entries stream=height -of csv=p=0 "$run/${s}_${views[0]}.mp4") || return 1
  for v in "${views[@]}"; do
    in+=(-i "$run/${s}_$v.mp4"); graph+="[$i:v]scale=-2:$h,setsar=1[v$i];"; i=$((i + 1))
  done
  if ((i > 1)); then
    for ((n = 0; n < i; n++)); do graph+="[v$n]"; done
    graph+="hstack=inputs=$i:shortest=1"
  else
    graph="[0:v]scale=-2:$h,setsar=1"
  fi
  ffmpeg -nostdin -v error -y "${in[@]}" -filter_complex "$graph" \
    -r 60 -c:v libx264 -crf 14 -pix_fmt yuv420p "$dir/course.mp4" || return 1
  # Filmstrips: 24 cells, every 3rd frame (1.2 s), centred, labelled with the ms from the segment's start.
  for v in "${sheets[@]}"; do
    n=$(ffprobe -v error -count_frames -select_streams v:0 -show_entries stream=nb_read_frames -of csv=p=0 "$run/${s}_$v.mp4") || return 1
    first=$((n > 72 ? (n - 72) / 2 : 0))
    ffmpeg -nostdin -v error -y -i "$run/${s}_$v.mp4" -vf "scale=320:-2,drawtext=fontfile=$font:text='$v %{eif\\:n*1000/60\\:d} ms':x=4:y=4:fontsize=14:fontcolor=white:box=1:boxcolor=black,select=gte(n\\,$first)*not(mod(n-$first\\,3)),tile=6x4" \
      -frames:v 1 "$dir/course_${v}_burst1_sheet.png" || return 1
  done
}

status=0
# A list, not a while-read pipe: the ffmpeg calls inside the judge read stdin.
mapfile -t names < <(printf '%s\n' "${!found[@]}" | sort)
for s in "${names[@]}"; do
  [[ -z $segments || $segments == *",$s,"* ]] || continue
  if combine "$s"; then
    # --lab: judge these clips, never re-capture with real_match.sh. --only keeps it to this segment.
    bash "$judge" --lab --clips "$clips" --only "$s" --out "$run/judge/$s" --cameras "${#views[@]}" --subject "$rules" \
      ${game:+--repos "$game"} "${extra[@]}"
    rc=$?
  else rc=4; fi
  echo "motion_course/judge.sh: $s: judge exit $rc$([[ -f $run/judge/$s/verdict.json ]] && echo ", $run/judge/$s/verdict.json")"
  ((rc > status)) && status=$rc
  ((rc != 2)) || break
done
exit "$status"
