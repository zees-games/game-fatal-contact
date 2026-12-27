#!/usr/bin/env python3
"""Generate Fatal Contact's announcer, medal and objective lines into assets/audio/.

    python tools/make_announcer.py [name ...]   (no names: every line; needs kokoro-onnx, soundfile, numpy, scipy, ffmpeg)

Voice: Kokoro-82M `am_michael` (Apache 2.0 weights), run locally; KOKORO_MODEL names the folder with
kokoro-v1.0.onnx and voices-v1.0.bin. Pitched down, compressed, a short arena reverb and a low hit.
"""
import os, subprocess, sys, tempfile
from pathlib import Path
import numpy as np
import soundfile as sf
from kokoro_onnx import Kokoro
from scipy.signal import butter, fftconvolve, sosfilt

MODEL = Path(os.environ.get("KOKORO_MODEL") or Path.home() / "claude/tools/kokoro-model")
OUT = Path(__file__).resolve().parent.parent / "assets/audio"
RATE = 44100

LINES = {  # file name -> spoken text
    # kill and streak lines (in the game as announce_*)
    "first_blood": "First blood!", "double_kill": "Double kill!", "multi_kill": "Multi kill!",
    "mega_kill": "Mega kill!", "ultra_kill": "Ultra kill!", "monster_kill": "Monster kill!",
    "killing_spree": "Killing spree!", "rampage": "Rampage!", "dominating": "Dominating!",
    "unstoppable": "Unstoppable!", "godlike": "Godlike!", "headshot": "Headshot!",
    "humiliation": "Humiliation!", "flawless_victory": "Flawless victory!", "loser": "Loser!",
    "prepare_to_fight": "Prepare to fight!", "last_man_standing": "Last man standing!",
    "round_over": "Round over!",
    # medals
    "medal_triple_kill": "Triple kill!", "medal_revenge": "Revenge!", "medal_shutdown": "Shut down!",
    "medal_point_blank": "Point blank!", "medal_no_scope": "No scope!", "medal_long_shot": "Long shot!",
    "medal_nemesis": "Nemesis!",
    # objectives
    "flag_taken_by_me": "You have the flag!", "flag_taken": "Enemy flag taken!",
    "flag_lost": "Your flag has been taken!", "flag_dropped_by_me": "Flag dropped!",
    "flag_captured": "Flag captured!", "point_captured": "Point captured!", "point_lost": "Point lost!",
}

VOICE, LANG, SPEED, PITCH = "am_michael", "en-us", 0.92, 0.86


def ffmpeg_filter(x, rate, chain, channels=1):
    with tempfile.TemporaryDirectory() as d:
        a, b = Path(d) / "a.wav", Path(d) / "b.wav"
        sf.write(a, x, rate, subtype="FLOAT")
        subprocess.run(["ffmpeg", "-v", "error", "-i", str(a), "-af", chain, "-ar", str(RATE),
                        "-ac", str(channels), "-c:a", "pcm_f32le", str(b)], check=True)
        return sf.read(b)[0]


def trim(x, floor=0.004):
    loud = np.flatnonzero(np.abs(x) > floor * np.max(np.abs(x)))
    return x[loud[0]:loud[-1] + 1]


def arena(seed=11):
    """A stereo tail: a few early slaps, then darkening noise."""
    rng = np.random.default_rng(seed)
    n = int(1.1 * RATE)
    t = np.arange(n) / RATE
    ir = rng.standard_normal((n, 2)) * np.exp(-t / 0.22)[:, None]
    ir[: int(0.025 * RATE)] = 0.0
    ir = sosfilt(butter(2, [220, 4200], "bandpass", fs=RATE, output="sos"), ir, axis=0)
    ir /= np.sqrt(np.sum(ir ** 2, axis=0))
    for delay, gain, side in ((0.043, 0.35, 0), (0.061, 0.3, 1), (0.097, 0.2, 0)):
        ir[int(delay * RATE), side] += gain
    return ir


def hit():
    t = np.arange(int(0.5 * RATE)) / RATE
    freq = 44 + 70 * np.exp(-t / 0.05)
    boom = np.sin(2 * np.pi * np.cumsum(freq) / RATE) * np.exp(-t / 0.13)
    boom[:100] *= np.linspace(0, 1, 100)
    return boom


def treat(voice, rate, pitch):
    x = trim(voice)
    x = ffmpeg_filter(x, rate, ",".join([
        "aresample=%d" % RATE,
        "rubberband=pitch=%f:formant=shifted:pitchq=quality" % pitch,
        "highpass=f=70",
        "bass=g=4:f=160",
        "equalizer=f=2800:t=q:w=1:g=3",
        "acompressor=threshold=0.09:ratio=4:attack=4:release=90:makeup=2.5",
    ]))
    x = x / np.max(np.abs(x))
    x = np.tanh(1.7 * x) / np.tanh(1.7)
    tail = int(0.7 * RATE)
    dry = np.concatenate([x, np.zeros(tail)])
    wet = fftconvolve(dry[:, None], arena(), axes=0)[: len(dry)]
    out = np.repeat(dry[:, None], 2, axis=1) + wet * 0.2
    boom = hit()[: len(out)]
    out[: len(boom)] += boom[:, None] * 0.28
    fade = int(0.25 * RATE)
    out[-fade:] *= np.linspace(1, 0, fade)[:, None]
    # Takes the edge off the sibilants: every line stays under tools/audio_check.py's centroid ceiling.
    return ffmpeg_filter(out, RATE, "lowpass=f=5000,lowpass=f=5000,highshelf=f=2500:g=-4", 2)


def level(x, rms_db=-13.5, peak_db=-1.8):
    active = x[np.abs(x).max(axis=1) > 0.05 * np.abs(x).max()]
    x = x * 10 ** (rms_db / 20) / np.sqrt(np.mean(active ** 2))
    ceiling = 10 ** (peak_db / 20)
    return np.tanh(x / ceiling) * ceiling


def echo_down(line, length=3.0, step=0.48, drop=0.86, decay=0.66):
    """The lost-match line: said, then echoed away, each repeat lower and quieter, `length` seconds in all."""
    out = np.zeros((int(length * RATE), 2))
    for k in range(int(length / step)):
        e = line if k == 0 else ffmpeg_filter(line, RATE, "rubberband=pitch=%f:pitchq=quality" % drop ** k, 2)
        at = int(k * step * RATE)
        e = e[: len(out) - at]
        out[at : at + len(e)] += e * decay ** k
    fade = int(0.35 * RATE)
    out[-fade:] *= np.linspace(1, 0, fade)[:, None]
    return out


def main():
    tts = Kokoro(str(MODEL / "kokoro-v1.0.onnx"), str(MODEL / "voices-v1.0.bin"))
    names = sys.argv[1:] or list(LINES)
    for name in names:
        text = LINES[name]
        samples, rate = tts.create(text, voice=VOICE, speed=SPEED, lang=LANG)
        sf.write(OUT / (name + ".ogg"), level(echo_down(treat(samples, rate, PITCH)), peak_db=-2.3) if name == "loser" else level(treat(samples, rate, PITCH)), RATE, format="OGG", subtype="VORBIS")
    print(len(names), "lines ->", OUT)


if __name__ == "__main__":
    main()
