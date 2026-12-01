#!/usr/bin/env bash
# The real-match review (docs/real-match-review.md): captures the shipped client on real maps with bots on a GPU box, fails on any
# HUD-name-vs-drawn-model mismatch, then runs gs-game's fresh-judge loop per map/mode/tier/weapon and writes
# screenshots/real_match/<item>/<weapon>/judge/verdict.json for each. Run as gamedev from the checkout or a ~/wt worktree.
#   tools/real_match.sh [--maps a,b] [--map-count 2] [--modes ffa,tdm] [--tiers default,low] [--weapons rifle,revolver]
#        [--local-packs DIR] [--no-capture] [--no-judge] [--review KEY]   (--review posts each verdict: nightly review verdict KEY <weapon>@<item> good|wrong)
# --local-packs DIR: mount the packs staged in DIR (fc-dm-maps `GS_PY="python3 -P" GS_MAP_CONVERT=dot-map-convert tools/stage_packs.sh DIR ids...`) as delivered
# content instead of the CDN's: DIR is copied to ./local_packs (gitignored, so the GPU box's sync carries it) and tools/real_match.gd mounts each
# <id>/ with FcImportedMaps.add_mounted; with no --maps the capture plays those ids.
# Exit: 0 every capture clean and every verdict production ready, 1 otherwise.
set -uo pipefail
cd "$(dirname "$0")/.."
out=screenshots/real_match
cap=() capture=1 judge=1 review= weapons=pistol,revolver,smg,rifle,shotgun,sniper,minigun,knife
while (($#)); do
  case $1 in
    --maps | --map-count | --modes | --tiers | --poi) cap+=("$1" "$2"); shift 2 ;;
    --weapons) weapons=$2; cap+=("$1" "$2"); shift 2 ;;
    --local-packs)
      [[ -d $2 ]] || { echo "real_match.sh: --local-packs $2 is not a directory" >&2; exit 2; }
      rm -rf local_packs && mkdir local_packs && cp -a "$2"/. local_packs/ || exit 2
      cap+=("$1" local_packs); shift 2 ;;
    --no-capture) capture=0; shift ;;
    --no-judge) judge=0; shift ;;
    --review) review=$2; shift 2 ;;
    *) echo "real_match.sh: unknown argument $1" >&2; exit 2 ;;
  esac
done
rc=0
if ((capture)); then
  # gs-game's driver routes it to staging02 / the laptop (gpu.sh), heavy here only when no box takes it.
  bash addons/gs_game/tools/gs_game_visual_qa.sh --shot tools/real_match_shot.sh --out "$out" --fresh all --no-report -- "${cap[@]}" || rc=1
fi
log=$out/capture.log
bad=$(grep -c '^REALMATCH .*"ok":false' "$log" 2> /dev/null || true)
total=$(grep -c '^REALMATCH ' "$log" 2> /dev/null || true)
echo "real_match.sh: HUD name against drawn model: ${total:-0} weapons checked, ${bad:-0} mismatched"
grep '^REALMATCH .*"ok":false' "$log" 2> /dev/null | cut -c1-300
((${bad:-0} == 0 && ${total:-0} > 0)) || rc=1
((judge)) || exit "$rc"
for dir in "$out"/*/; do
  item=$(basename "$dir")
  for mp4 in "$dir"*.mp4; do
    [[ -f $mp4 ]] || continue
    w=$(basename "$mp4" .mp4)
    [[ ,$weapons, == *,"$w",* ]] || continue
    bash addons/gs_game/tools/gs_game_visual_judge.sh --clips "$out" --only "$item" --anims "$w" --out "$dir$w/judge" \
      --subject "the real FC client playing $item with the $w drawn: first person (HUD as shipped), behind-right, map overview" --repos game-fatal-contact,fc-weapons
    j=$?
    verdict=wrong
    ((j == 0)) && verdict=good
    # Nightly ingests <auditDir>/verdict.json and needs the asset it is about ("pack/weapon_id") plus a time.
    [[ -f $dir$w/judge/verdict.json ]] && python3 - "$dir$w/judge/verdict.json" "fc-weapons/$w" << 'PY'
import json, sys, datetime
p = sys.argv[1]
j = json.load(open(p))
j["asset"] = sys.argv[2]
j["at"] = datetime.datetime.now(datetime.timezone.utc).isoformat()
json.dump(j, open(p, "w"), indent=2)
PY
    echo "real_match.sh: $item $w judge exit $j ($verdict)"
    ((j == 0)) || rc=1
    [[ -z $review ]] || ((j > 1)) || nightly review verdict "$review" "$w@$item" "$verdict" --note "judge exit $j, $dir$w/judge/verdict.json" || true
  done
done
exit "$rc"
