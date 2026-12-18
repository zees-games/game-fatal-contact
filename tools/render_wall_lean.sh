#!/usr/bin/env bash
# Renders the view model against a wall (see tools/render_wall_lean.gd) to screenshots/wall_lean/, and a contact sheet if PIL is there.
set -euo pipefail
# A short frame sequence beside each still (GSShotSeq), so Nightly -> Review can play and scrub it.
export GS_SHOT_FRAMES=${GS_SHOT_FRAMES:-8} GS_SHOT_SECS=${GS_SHOT_SECS:-1}
cd "$(dirname "$0")/.."
case " $* " in *" --old "*) rm -f screenshots/wall_lean_old/*.png ;; *) rm -f screenshots/wall_lean/*.png ;; esac
timeout 500 xvfb-run -a godot --path . --resolution 480x270 --script res://tools/render_wall_lean.gd -- "$@"
python3 - <<'PY' || true
from PIL import Image
import glob
fs = sorted(glob.glob("screenshots/wall_lean/d*.png"))
if fs:
    ims = [Image.open(f) for f in fs]
    w, h = ims[0].size
    sheet = Image.new("RGB", (w * 5, h * 3))
    for i, im in enumerate(ims):
        sheet.paste(im, ((i % 5) * w, (i // 5) * h))
    sheet.save("screenshots/wall_lean/sheet.png")
PY
