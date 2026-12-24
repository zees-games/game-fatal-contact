#!/usr/bin/env python3
"""Numbers for the frames tools/gun_look_probe.gd saves: tools/gun_look_measure.py DIR.
One row per gun and variant over the gun's own pixels: mean luma, 5th/50th/95th percentile, share of pixels over 240, saturation, and
detail (mean absolute Laplacian of luma away from the outline, as a share of the mean luma)."""
import glob
import os
import sys

import numpy as np
from PIL import Image


def shrink(mask, by):
    for _ in range(by):
        mask = mask & np.roll(mask, 1, 0) & np.roll(mask, -1, 0) & np.roll(mask, 1, 1) & np.roll(mask, -1, 1)
    return mask


def main(folder):
    print(f"{'gun':34}{'variant':14}{'mean':>6}{'p5':>5}{'p50':>5}{'p95':>5}{'>240%':>7}{'sat':>6}{'detail':>8}")
    for path in sorted(glob.glob(os.path.join(folder, "*__mask.png"))):
        gun = os.path.basename(path)[: -len("__mask.png")]
        m = np.asarray(Image.open(path).convert("RGB")).astype(int)
        mask = shrink((m[..., 0] > 200) & (m[..., 1] < 70) & (m[..., 2] > 200), 2)
        for frame in sorted(glob.glob(os.path.join(folder, gun + "_*.png"))):
            if frame == path:
                continue
            rgb = np.asarray(Image.open(frame).convert("RGB")).astype(float)
            y = rgb @ [0.2126, 0.7152, 0.0722]
            edge = np.abs(4 * y - np.roll(y, 1, 0) - np.roll(y, -1, 0) - np.roll(y, 1, 1) - np.roll(y, -1, 1))
            v, top = y[mask], rgb[mask].max(1)
            sat = ((top - rgb[mask].min(1)) / np.maximum(top, 1)).mean()
            p = np.percentile(v, [5, 50, 95])
            print(f"{gun:34}{os.path.basename(frame)[len(gun) + 1:-4]:14}{v.mean():6.0f}{p[0]:5.0f}{p[1]:5.0f}{p[2]:5.0f}"
                  f"{(v > 240).mean() * 100:7.1f}{sat:6.2f}{edge[mask].mean() / max(v.mean(), 1):8.3f}")


if __name__ == "__main__":
    main(sys.argv[1])
