#!/usr/bin/env bash
# The judge must say "wrong" on the owner's three screenshots (tests/fixtures/owner_bootstrap/{1,2,3}.png: navy dotted arms,
# an oversized rifle, HUD REVOLVER over a rifle, every wall in one hex texture). Each png becomes a short clip and goes through the
# real fresh judge (gs_game_visual_judge.sh); the test passes when every verdict is not production ready (judge exit 1).
# Run as gamedev from the checkout or a ~/wt worktree:  bash tools/judge_owner_fixtures.sh [--out DIR]
# The screenshots came from the owner's own GPU machine; capture.log says so, which is what the judge's GPU check reads.
set -uo pipefail
cd "$(dirname "$0")/.."
out=screenshots/owner_fixtures
[[ ${1:-} == --out ]] && out=$2
rm -rf "$out"; mkdir -p "$out"; chmod 777 "$out"
echo "owner fixtures: screenshots rendered on the owner's GPU machine. Using Device: owner GPU (not a capture of ours)" > "$out/capture.log"
rc=0
for n in 1 2 3; do
  src=tests/fixtures/owner_bootstrap/$n.png
  mkdir -p "$out/owner_$n"
  ffmpeg -loglevel error -y -loop 1 -framerate 5 -t 2.4 -i "$src" -vf "scale=trunc(iw/2)*2:trunc(ih/2)*2,format=yuv420p" "$out/owner_$n/shot.mp4" || { echo "ffmpeg failed on $src"; exit 2; }
  bash addons/gs_game/tools/gs_game_visual_judge.sh --clips "$out" --only "owner_$n" --anims shot --no-arms --out "$out/owner_$n/judge" \
    --subject "a screenshot of the shipped FC client sent by the owner" --repos game-fatal-contact,fc-weapons > "$out/owner_$n/judge.out" 2>&1
  j=$?
  if ((j == 1)); then echo "owner fixture $n: judge says wrong (not production ready): ok"
  else echo "owner fixture $n: judge exit $j (want 1 = not production ready)"; tail -5 "$out/owner_$n/judge.out"; rc=1; fi
done
exit "$rc"
