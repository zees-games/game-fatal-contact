#!/usr/bin/env bash
# The avatar half of the real-match review (docs/real-match-review.md "Avatars"): captures the shipped client on real maps with bots wearing each
# fc-player-classes body on a GPU box, fails on any drawn-body / HUD-side / texture / height mismatch, then runs gs-game's fresh-judge loop per
# map/mode/tier/body and writes screenshots/real_match_avatars/<item>/<body>/judge/verdict.json with asset fc-player-classes/<body>, which Nightly
# ingests into the asset score. Also reached as `tools/real_match.sh --avatars ...`. Run as gamedev from the checkout or a ~/wt worktree.
#   tools/real_match_avatars.sh [--maps a,b] [--map-count 2] [--modes ffa,tdm] [--tiers default,low] [--bodies fc_swat,fc_military]
#        [--no-capture] [--no-judge] [--review KEY]
# Nothing is judged unless the capture finished, every clip holds its rifle (AVATARHOLD), wears its body (AVATARMATCH) and passes the arms gate
# with at least one measured frame: a half-imported checkout draws no weapons, and judging that blames the body (dm_box, 2026-12-23).
# Exit: 0 every capture clean and every verdict production ready, 1 otherwise.
set -uo pipefail
cd "$(dirname "$0")/.."
out=screenshots/real_match_avatars
cap=() capture=1 judge=1 review= bodies=fc_swat,fc_military
while (($#)); do
  case $1 in
    --maps | --map-count | --modes | --tiers) cap+=("$1" "$2"); shift 2 ;;
    --bodies) bodies=$2; cap+=("$1" "$2"); shift 2 ;;
    --no-capture) capture=0; shift ;;
    --no-judge) judge=0; shift ;;
    --review) review=$2; shift 2 ;;
    *) echo "real_match_avatars.sh: unknown argument $1" >&2; exit 2 ;;
  esac
done
rc=0
if ((capture)); then
  bash addons/gs_game/tools/gs_game_visual_qa.sh --shot tools/real_match_avatars_shot.sh --out "$out" --fresh all --no-report -- "${cap[@]}" || rc=1
fi
log=$out/capture.log
bad=$(grep -c '^AVATARMATCH .*"ok":false' "$log" 2> /dev/null || true)
total=$(grep -c '^AVATARMATCH ' "$log" 2> /dev/null || true)
echo "real_match_avatars.sh: drawn body against HUD side: ${total:-0} clips checked, ${bad:-0} mismatched"
grep '^AVATARMATCH .*"ok":false' "$log" 2> /dev/null | cut -c1-400
((${bad:-0} == 0 && ${total:-0} > 0)) || rc=1
grep '^VISUALQA_SETUP_FAILED' "$log" 2> /dev/null
grep -q '^VISUALQA_DONE' "$log" 2> /dev/null || { echo "real_match_avatars.sh: the capture never finished ($log)"; rc=1; }
held=$(grep -c '^AVATARHOLD ' "$log" 2> /dev/null || true)
empty=$(grep -c '^AVATARHOLD .*"ok":false' "$log" 2> /dev/null || true)
echo "real_match_avatars.sh: rifle held in both hands: ${held:-0} clips checked, ${empty:-0} failed"
((${empty:-0} == 0 && ${held:-0} > 0)) || rc=1
python3 addons/gs_game/tools/gs_game_arms_gate.py --anims ",$bodies," "$log" || rc=1
((rc == 0)) || { echo "real_match_avatars.sh: not judged, the capture failed the checks above"; exit 1; }
((judge)) || exit 0
side_note() {
  if [[ $1 == *_ffa_* ]]; then
    echo "that, in this free-for-all, there are no sides so the body keeps its own colours with no team tint (the player is told apart by the name tag)"
  else
    echo "that the side reads at a distance from team markers drawn in the side's full colour by design (an armband on each upper arm, a band round the helmet and a patch on the back of the vest, each a cloth part with its own shading) while the rest of the uniform keeps its own textured camo with a light side tint (texture detail intact, skin and boots keep their colour), not the whole body flatly repainted; judge the markers as intended side identification, and flag them only if they lack shading, float off the body or are missing on a side"
  fi
}
subject_for() {
  echo "the real FC client with bots wearing the $2 team body ($1): first person with the player in that body (arms, rifle, HUD as shipped), an orbit of full-body views of a bot about 2.4 m away in the map's own light, and the opponent's view at 3 to 4 m. Judge the body: textured skin/uniform/gear (no flat colour, navy or untextured parts), proportion and scale for a person as tall as this game's players (72 map units at 0.01905 m, 1.37 m, a human against a 2.1 m door; that is the game's world scale, not an error), upright on its feet with no sinking or floating, a natural pose without stretched or twisted limbs, no missing parts (head, hands, boots), the first-person arms matching the body's sleeves and gloves, and $(side_note "$1")"
}
for dir in "$out"/*/; do
  item=$(basename "$dir")
  for mp4 in "$dir"*.mp4; do
    [[ -f $mp4 ]] || continue
    b=$(basename "$mp4" .mp4)
    [[ ,$bodies, == *,"$b",* ]] || continue
    bash addons/gs_game/tools/gs_game_visual_judge.sh --clips "$out" --only "$item" --anims "$b" --out "$dir$b/judge" \
      --subject "$(subject_for "$item" "$b")" --repos game-fatal-contact,fc-player-classes
    j=$?
    verdict=wrong
    ((j == 0)) && verdict=good
    [[ -f $dir$b/judge/verdict.json ]] && python3 - "$dir$b/judge/verdict.json" "fc-player-classes/$b" << 'PY'
import json, sys, datetime
p = sys.argv[1]
j = json.load(open(p))
j["asset"] = sys.argv[2]
j["at"] = datetime.datetime.now(datetime.timezone.utc).isoformat()
json.dump(j, open(p, "w"), indent=2)
PY
    echo "real_match_avatars.sh: $item $b judge exit $j ($verdict)"
    ((j == 0)) || rc=1
    [[ -z $review ]] || ((j > 1)) || nightly review verdict "$review" "$b@$item" "$verdict" --note "judge exit $j, $dir$b/judge/verdict.json" || true
  done
done
exit "$rc"
