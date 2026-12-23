#!/usr/bin/env bash
# Every weapon x attachment view model: hip, ADS and mid-reload frames (tools/render_vm_sheet.gd) into screenshots/vmsheet/.
# Run it on a GPU box, then lay the frames out locally:
#   gpu.sh shot <worktree> tools/render_vm_sheet.sh [--only a,b] [--part 0/2] [--bare]
#   tools/vm_sheet_pages.py screenshots/vmsheet <out_dir>
set -euo pipefail
cd "$(dirname "$0")/.."
rm -rf screenshots/vmsheet
mkdir -p screenshots/vmsheet
status=0
xvfb-run -a -s "-screen 0 1920x1080x24" timeout 840 godot --path . --resolution 1920x1080 \
  --script tools/render_vm_sheet.gd -- "$@" > screenshots/vmsheet/run.log 2>&1 || status=$?
grep -E '^vm|SCRIPT ERROR|Parse Error' screenshots/vmsheet/run.log | head -900 || true
grep -q '^vmsheet: ' screenshots/vmsheet/run.log || status=1
exit "$status"
