#!/usr/bin/env python3
"""Synthesises Fatal Contact's grenade sounds into assets/audio/: bounces and rolls per surface, the spoon leaving,
ringing ears and a burning pool. Generated, so no licence; run from the repository root after changing it."""
import subprocess
import wave
from pathlib import Path

import numpy as np

RATE = 44100
OUT = Path("assets/audio")


def times(seconds):
    return np.arange(int(round(RATE * seconds))) / RATE


def band(signal, low, high):
    spectrum = np.fft.rfft(signal)
    f = np.fft.rfftfreq(len(signal), 1 / RATE)
    shape = 1 / (1 + (low / np.maximum(f, 1)) ** 4) / (1 + (f / high) ** 4)
    return np.fft.irfft(spectrum * shape, len(signal))


def noise(rng, seconds, low, high):
    return band(rng.standard_normal(int(round(RATE * seconds))), low, high)


def modes(rng, seconds, rows, detune=0.04):
    """Decaying partials: (hertz, decay seconds, level)."""
    t = times(seconds)
    out = np.zeros_like(t)
    for hertz, decay, level in rows:
        hertz *= 1 + rng.uniform(-detune, detune)
        out += level * np.sin(2 * np.pi * hertz * t + rng.uniform(0, 6.28)) * np.exp(-t / decay)
    return out


def burst(rng, seconds, low, high, decay, level):
    return noise(rng, seconds, low, high) * np.exp(-times(seconds) / decay) * level


# The steel body itself, under every knock.
SHELL = [(1870, 0.018, 0.35), (3140, 0.012, 0.25), (4720, 0.008, 0.15)]


def bounce(rng, surface):
    if surface == "concrete":
        x = burst(rng, 0.35, 900, 9000, 0.006, 1.6) + modes(rng, 0.35, SHELL) + modes(rng, 0.35, [(170, 0.03, 0.7)])
        x += burst(rng, 0.35, 150, 1500, 0.03, 0.5)
    elif surface == "metal":
        x = burst(rng, 0.7, 1200, 11000, 0.004, 1.2) + modes(rng, 0.7, SHELL)
        x += modes(rng, 0.7, [(512, 0.16, 0.55), (1290, 0.13, 0.45), (2145, 0.09, 0.3), (3360, 0.06, 0.2)])
    elif surface == "wood":
        x = burst(rng, 0.35, 400, 4000, 0.008, 1.0) + modes(rng, 0.35, SHELL) * 0.45
        x += modes(rng, 0.35, [(236, 0.055, 0.9), (615, 0.035, 0.55), (1040, 0.02, 0.25)])
    elif surface == "dirt":
        x = burst(rng, 0.3, 70, 700, 0.035, 2.2) + modes(rng, 0.3, [(105, 0.035, 0.6)])
        x += burst(rng, 0.3, 900, 3500, 0.025, 0.25) + modes(rng, 0.3, SHELL) * 0.12
    else:  # snow, carpet
        x = burst(rng, 0.3, 50, 420, 0.04, 2.0) + burst(rng, 0.3, 1500, 4000, 0.05, 0.1)
    return x


def roll(rng, surface):
    seconds = 0.26
    low, high, ring = {
        "concrete": (500, 5000, [(1870, 0.02, 0.12)]),
        "metal": (600, 7000, [(512, 0.12, 0.3), (1290, 0.09, 0.2)]),
        "wood": (200, 2500, [(236, 0.05, 0.3), (615, 0.03, 0.15)]),
        "dirt": (80, 1400, []),
    }[surface]
    # Grains: the lever and the lugs tapping as the body turns over.
    envelope = np.full(int(round(RATE * seconds)), 0.18)
    taps = np.zeros_like(envelope)
    for at in rng.uniform(0, seconds - 0.03, 7):
        i = int(at * RATE)
        length = len(envelope) - i
        envelope[i:] += rng.uniform(0.3, 1.0) * np.exp(-np.arange(length) / (RATE * 0.008))
        if ring:
            taps[i:] += modes(rng, length / RATE, ring)[:length] * rng.uniform(0.3, 1.0)
    x = noise(rng, seconds, low, high)[: len(envelope)] * envelope + taps
    fade = np.minimum(1, np.minimum(times(seconds) / 0.02, (seconds - times(seconds)) / 0.06))
    return x * fade


def pin(rng):
    x = burst(rng, 0.45, 2500, 12000, 0.004, 1.0) + modes(rng, 0.45, [(2630, 0.09, 0.5), (4170, 0.06, 0.35), (6890, 0.03, 0.2)])
    # The spoon flipping clear a moment later.
    late = int(RATE * 0.11)
    spoon = burst(rng, 0.45, 1800, 9000, 0.006, 0.6) + modes(rng, 0.45, [(1980, 0.05, 0.4), (3570, 0.035, 0.25)])
    x[late:] += spoon[: len(x) - late]
    return x


def ring(rng):
    seconds = 3.2
    t = times(seconds)
    x = np.sin(2 * np.pi * 4180 * t) + 0.35 * np.sin(2 * np.pi * 5890 * t) + 0.08 * noise(rng, seconds, 3000, 8000)[: len(t)]
    return x * np.minimum(1, t / 0.03) * np.exp(-t / 1.1) * np.minimum(1, (seconds - t) / 0.3)


def fire(rng):
    seconds, overlap = 4.6, 0.6
    n = int(round(RATE * seconds))
    roar = noise(rng, seconds, 60, 520)[:n]
    roar /= np.std(roar)
    swell = band(rng.standard_normal(n), 0.5, 6)
    swell /= np.std(swell)
    hiss = noise(rng, seconds, 2500, 9000)[:n]
    hiss /= np.std(hiss)
    x = roar * np.clip(1 + 0.35 * swell, 0.2, 2) * 0.12 + hiss * 0.012
    for at in rng.integers(0, n - 2000, int(seconds * 22)):
        length = int(rng.integers(60, 700))
        snap = rng.standard_normal(length) * np.exp(-np.arange(length) / (length * 0.18))
        x[at : at + length] += band(np.concatenate([snap, np.zeros(length)]), 900, 9000)[:length] * rng.pareto(2.2) * 0.14
    # Seamless: the tail crossfades into the head.
    k = int(RATE * overlap)
    mix = np.linspace(0, 1, k)
    head = x[:k] * np.sqrt(mix) + x[-k:] * np.sqrt(1 - mix)
    return np.concatenate([head, x[k:-k]])


def write(name, x, peak):
    x = np.clip(x / max(np.max(np.abs(x)), 1e-9) * peak, -1, 1)
    wav = OUT / (name + ".wav")
    with wave.open(str(wav), "wb") as w:
        w.setnchannels(1)
        w.setsampwidth(2)
        w.setframerate(RATE)
        w.writeframes((x * 32767).astype("<i2").tobytes())
    subprocess.run(["ffmpeg", "-v", "error", "-y", "-i", str(wav), "-c:a", "libvorbis", "-q:a", "4",
                    "-fflags", "+bitexact", "-flags:a", "+bitexact", str(OUT / (name + ".ogg"))], check=True)
    wav.unlink()


def main():
    for i, surface in enumerate(["concrete", "metal", "wood", "dirt", "snow"]):
        for take in range(3):
            write(f"nade_bounce_{surface}_{take}", bounce(np.random.default_rng(100 * i + take + 1), surface), 0.75)
    for i, surface in enumerate(["concrete", "metal", "wood", "dirt"]):
        for take in range(2):
            write(f"nade_roll_{surface}_{take}", roll(np.random.default_rng(700 + 10 * i + take), surface), 0.5)
    write("nade_pin", pin(np.random.default_rng(900)), 0.7)
    write("ear_ring", ring(np.random.default_rng(901)), 0.5)
    write("fire_loop", fire(np.random.default_rng(902)), 0.8)


if __name__ == "__main__":
    main()
