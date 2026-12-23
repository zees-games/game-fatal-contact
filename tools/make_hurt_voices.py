#!/usr/bin/env python3
"""Cuts the hurt voices in assets/audio/hurt from three CC0 recordings on OpenGameArt: mono, trimmed, high and
low cut, faded and level matched (-24 dBFS RMS, peaks under -6 dBFS) so they sit under the gunfire.

Needs ffmpeg and numpy. Downloads into a new temporary directory: python3 -I tools/make_hurt_voices.py
"""
import io, pathlib, subprocess, tempfile, urllib.request, zipfile
import numpy as np

BASE = "https://opengameart.org/sites/default/files/"
RATE = 44100
OUT = pathlib.Path(__file__).resolve().parent.parent / "assets/audio/hurt"
# (voice, [(source, start, end)], playback rate: below 1 is deeper)
VOICES = [
    # "Man hurt sounds" by Aharabada: four cries in one file, cut at its silences.
    ("man", [("ManHurt.ogg", None, 1), ("ManHurt.ogg", None, 3), ("ManHurt.ogg", None, 0)], 0.94),
    # "Male Grunt/Yelling sounds" by HaelDB.
    ("gruff", [("3grunt1.wav", None, None), ("3grunt4.wav", None, None), ("3grunt5.wav", None, None)], 0.82),
    # "Hurt Sound Effects" by EZduzziteh.
    ("light", [("hurt_03.mp3", None, None), ("hurt_05.mp3", None, None), ("hurt_06.mp3", None, None)], 1.0),
]


def fetch(name, into):
    path = into / name
    if path.exists():
        return path
    if name.endswith(".wav"):
        with urllib.request.urlopen(BASE + "yelling%20sounds.zip") as got:
            zipfile.ZipFile(io.BytesIO(got.read())).extract("yelling sounds/" + name, into)
        (into / "yelling sounds" / name).rename(path)
    else:
        urllib.request.urlretrieve(BASE + name, path)
    return path


def samples(path, rate):
    raw = subprocess.run(["ffmpeg", "-v", "error", "-i", str(path), "-af",
        f"asetrate={int(RATE * rate)},aresample={RATE},highpass=f=90,lowpass=f=5000", "-ac", "1", "-ar", str(RATE),
        "-f", "f32le", "-"], capture_output=True, check=True).stdout
    return np.frombuffer(raw, np.float32).copy()


def cries(a):
    """The stretches of sound between 150 ms or more of near silence."""
    loud = np.where(np.abs(a) > 10 ** (-38 / 20))[0]
    cuts = np.where(np.diff(loud) > int(0.15 * RATE))[0]
    starts = [loud[0]] + [loud[i + 1] for i in cuts]
    ends = [loud[i] for i in cuts] + [loud[-1]]
    return [a[s:e + 1] for s, e in zip(starts, ends)]


def main():
    OUT.mkdir(parents=True, exist_ok=True)
    with tempfile.TemporaryDirectory() as tmp:
        for voice, takes, rate in VOICES:
            for i, (name, _, cry) in enumerate(takes):
                a = samples(fetch(name, pathlib.Path(tmp)), rate)
                if cry is not None:
                    a = cries(a)[cry]
                live = np.where(np.abs(a) > 0.04 * np.abs(a).max())[0]
                a = a[live[0]:live[-1] + 1][:int(0.45 * RATE)]
                head, tail = int(0.004 * RATE), min(len(a), int(0.08 * RATE))
                a[:head] *= np.linspace(0.0, 1.0, head)
                a[-tail:] *= np.linspace(1.0, 0.0, tail)
                a *= 10 ** (-24 / 20) / np.sqrt(np.mean(a * a))
                a = np.tanh(a / 0.5) * 0.5
                out = OUT / f"{voice}_{i}.ogg"
                subprocess.run(["ffmpeg", "-v", "error", "-y", "-f", "f32le", "-ar", str(RATE), "-ac", "1", "-i", "-",
                    "-c:a", "libvorbis", "-q:a", "4", str(out)], input=a.tobytes(), check=True)
                print(f"{out.name}: {len(a) / RATE:.2f}s peak {20 * np.log10(np.abs(a).max()):.1f} dBFS")


if __name__ == "__main__":
    main()
