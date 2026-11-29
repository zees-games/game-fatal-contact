#!/usr/bin/env bash
# Regression check: renders the game's own first-person frame (game camera, viewmodel_fov, real arms) on a GPU box for pistol, marksman and minigun
# marksman (or --weapon=a,b) and fails on a hands/sleeve-to-gun size ratio or a stretched (torn) arm triangle. anim_review measures
# the lab scene, never this frame. Run as gamedev from a checkout or ~/wt worktree; screenshots/viewmodel_real_<id>.png come back.
#   tools/viewmodel_real_check.sh [--weapon=pistol,marksman,minigun|all]
set -uo pipefail
cd "$(dirname "$0")/.."
proj=$(basename "$PWD")
log=$(mktemp)
GPU_SHOT_BOXES=${GPU_SHOT_BOXES:-${GPU_BOX:-staging02}} ../gpu.sh shot "$proj" tools/viewmodel_real.sh "$@" 2>&1 | tee "$log"
grep -E '^VMREAL ' "$log"
! grep -qE '^VMREAL .*(FAIL|MISSING)' "$log" && grep -q '^VMREAL ' "$log"
