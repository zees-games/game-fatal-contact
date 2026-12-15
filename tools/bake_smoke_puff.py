#!/usr/bin/env python3
# Writes scenes/fx/smoke_puff.png: python3 tools/bake_smoke_puff.py scenes/fx/smoke_puff.png (needs numpy and Pillow).
# Bakes a 128 px smoke puff: fractal value noise under a radial falloff whose edge the noise breaks up.
import sys, numpy as np
from PIL import Image
N = 128
rng = np.random.default_rng(7)
def octave(cells):
    g = rng.random((cells + 1, cells + 1))
    g[-1, :] = g[0, :]; g[:, -1] = g[:, 0]
    x = np.linspace(0, cells, N, endpoint=False)
    i = x.astype(int); f = x - i; f = f * f * (3 - 2 * f)
    a = g[i][:, i]; b = g[i][:, i + 1]; c = g[i + 1][:, i]; d = g[i + 1][:, i + 1]
    fx = f[None, :]; fy = f[:, None]
    return (a * (1 - fx) + b * fx) * (1 - fy) + (c * (1 - fx) + d * fx) * fy
n = sum(octave(c) * w for c, w in ((4, 0.5), (8, 0.25), (16, 0.15), (32, 0.1)))
n = (n - n.min()) / (n.max() - n.min())
y, x = np.mgrid[0:N, 0:N]
r = np.hypot(x - (N - 1) / 2, y - (N - 1) / 2) / (N / 2)
edge = r + (n - 0.5) * 0.7
mask = np.clip((1.0 - edge) / 0.55, 0, 1) ** 1.4
alpha = mask * (0.45 + 0.55 * n)
lum = 0.72 + 0.28 * n
rgba = np.dstack([lum, lum, lum, alpha])
Image.fromarray((rgba * 255).astype(np.uint8), "RGBA").save(sys.argv[1])
