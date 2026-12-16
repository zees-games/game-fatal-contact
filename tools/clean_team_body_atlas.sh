#!/usr/bin/env bash
# Drops the extracted atlases of the fc-player-classes bodies (Nightly #22152). The pack's glbs import with embedded images extracted
# (assets/team_bodies/<id>__atlas_tmp.*), and Godot extracts once and never overwrites: a checkout that held an older pack kept its
# old atlas under the new mesh's UVs (neon-green thighs on fc_swat, a thigh sampling the NVG lens cell). Run before any import of
# the bodies (real_match_avatars_shot.sh does); Godot extracts the current atlas again on the next import.
#   tools/clean_team_body_atlas.sh [project dir]
set -euo pipefail
cd "${1:-$(dirname "$0")/..}"
shopt -s nullglob
n=0
for f in assets/team_bodies/*atlas_tmp* assets/team_bodies/*.glb.import .godot/imported/fc_*.glb-* .godot/imported/*atlas_tmp*; do
  rm -f -- "$f"
  n=$((n + 1))
done
echo "clean_team_body_atlas.sh: removed $n stale extracted file(s)"
