#!/usr/bin/env python3
"""Generate Fatal Contact's own hit sounds into assets/audio/ (original, no samples).

    python3 -I tools/make_ui_audio.py

Synthesised from the shared dot-audio foley primitives (noise bursts and low thuds). Spoken lines are
tools/make_announcer.py. Needs numpy, scipy, ffmpeg; foley.py comes from FOLEY_DIR or ~/godot.
"""
import os, sys
from pathlib import Path
import numpy as np

FOLEY = os.environ.get("FOLEY_DIR") or str(Path.home().parent / "gamedev/godot/dot-audio/tools")
sys.path.insert(0, FOLEY)
import foley as F  # noqa: E402

OUT = Path(__file__).resolve().parent.parent / "assets/audio"
RATE = F.RATE

def hits():
    rng = np.random.default_rng(7)
    out = {}
    for i in range(3):
        body = F.thud(rng, 150 - 12 * i, 62, 0.16, 0.035, 1.0, 0.2)
        crack = F.noise_burst(rng, 0.03, 700, 2600, 0.008, 0.55)
        out["hit_body_%d" % i] = F.mix([(0, body, 0), (0, crack, -4)], 0.16)
    # The draws the old head sound made, so the armour and kill sounds below stay as shipped.
    for sec in (0.2, 0.05, 0.04):
        rng.standard_normal(F.n_samples(sec))
    clank = F.noise_burst(rng, 0.07, 500, 3400, 0.02, 0.8)
    out["hit_armor"] = F.mix([(0, F.thud(rng, 130, 70, 0.12, 0.03, 0.9, 0.3), 0), (0, clank, -3),
                              (0.018, F.noise_burst(rng, 0.05, 800, 2800, 0.014, 0.5), -8)], 0.14)
    big = F.thud(rng, 95, 40, 0.34, 0.09, 1.0, 0.3)
    out["hit_kill"] = F.mix([(0, big, 0), (0, F.noise_burst(rng, 0.06, 300, 2200, 0.02, 0.9), -2),
                             (0.02, F.thud(rng, 70, 38, 0.3, 0.1, 0.8, 0.2), -4)], 0.36)
    out = {k: F.finish(F.lowpass(v, 5200), -3.0, 12.0) for k, v in out.items()}
    return out | helmet()


def ring(rng, dur, partials, attack=0.0002):
    """Damped inharmonic partials (Hz, decay seconds, level): a struck steel shell."""
    n = F.n_samples(dur)
    t = np.arange(n) / RATE
    x = sum(a * np.sin(2 * np.pi * f * (1 + rng.uniform(-0.006, 0.006)) * t + rng.uniform(0, 6.28)) * np.exp(-t / d)
            for f, d, a in partials)
    fade = max(1, int(attack * RATE))
    x[:fade] *= np.linspace(0, 1, fade)
    return x / max(np.max(np.abs(x)), 1e-9)


def helmet():
    """A round striking a steel helmet: the supersonic crack, the shell's ring over a dull blow to the skull.
    `hit_head` is what the shooter hears; `helmet_death` is the victim's, louder, with the ring hanging on."""
    out = {}
    for name, dur, stretch, lows, peak in (("hit_head", 0.3, 1.0, -4, -3.0), ("helmet_death", 1.1, 3.2, 0, -1.5)):
        rng = np.random.default_rng(23)
        crack = F.noise_burst(rng, 0.03, 1800, 9000, 0.004, 1.0)
        shell = ring(rng, dur, [(1180, 0.040 * stretch, 0.55), (2140, 0.065 * stretch, 1.0),
                                (3420, 0.045 * stretch, 0.7), (5230, 0.022 * stretch, 0.45),
                                (2175, 0.060 * stretch, 0.5)])
        blow = F.thud(rng, 160, 58, 0.18, 0.038, 1.0, 0.35)
        scrape = F.noise_burst(rng, 0.09, 2500, 7000, 0.025, 0.5)
        x = F.mix([(0, crack, 0), (0.001, shell, -3), (0.002, blow, lows), (0.006, scrape, -12)], dur)
        out[name] = F.finish(F.lowpass(x, 9500), peak, 40.0 if stretch > 1.0 else 12.0)
    return out


def main():
    OUT.mkdir(parents=True, exist_ok=True)
    for k, x in hits().items():
        F.to_ogg(x, OUT / (k + ".ogg"), 4)


if __name__ == "__main__":
    main()
