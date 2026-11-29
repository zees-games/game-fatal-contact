#!/usr/bin/env bash
# The map frames (the script is shared: gs-game/tools, the game-specific part is tools/qa.conf), then the first-person viewmodel
# frame of pistol, marksman and minigun (tools/viewmodel_real_check.sh, three frames averaged). A run for named maps or --update
# runs only the map part.
cd "$(dirname "$0")/.." || exit 1
../gs-game/tools/visual_check.sh "$@"
rc=$?
if [ $# -eq 0 ]; then
  tools/viewmodel_real_check.sh || rc=1
fi
exit $rc
