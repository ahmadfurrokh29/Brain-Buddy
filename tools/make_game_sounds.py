"""Renders Scroll Stopper's sounds to .wav files in assets/sounds/game/.

The original game made every sound live with Web Audio oscillators. This script plays the same notes,
waveforms, pitch sweeps and envelopes offline, so the Flutter game can ship them as small files.
Standard library only:  python tools/make_game_sounds.py
"""

import math
import os
import random
import struct
import wave

RATE = 22050
OUT = os.path.join(os.path.dirname(__file__), '..', 'assets', 'sounds', 'game')


def osc(kind, phase):
    """One sample of a waveform at `phase` (in cycles)."""
    p = phase % 1.0
    if kind == 'sine':
        return math.sin(2 * math.pi * p)
    if kind == 'triangle':
        return 4 * abs(p - 0.5) - 1
    if kind == 'sawtooth':
        return 2 * p - 1
    raise ValueError(kind)


def exp_ramp(a, b, t, length):
    """Web Audio's exponentialRampToValueAtTime: from a to b over `length` seconds."""
    if t >= length:
        return b
    return a * (b / a) ** (t / length)


def tone(buf, start, kind, f0, f1, sweep, gain, dur, attack=0.005, lowpass=None):
    """Adds one oscillator note into buf (a list of floats), starting at `start` seconds.

    The pitch glides from f0 to f1 over `sweep` seconds; the volume rises over `attack` and then decays
    exponentially to silence at `dur`. `lowpass` is an optional (from_hz, to_hz) cutoff sweep over `dur`.
    """
    n = int(dur * RATE)
    s0 = int(start * RATE)
    phase = 0.0
    lp = 0.0
    for i in range(n):
        t = i / RATE
        f = exp_ramp(f0, f1, t, sweep) if sweep > 0 and f1 != f0 else f0
        phase += f / RATE
        v = osc(kind, phase)
        if lowpass:
            cutoff = exp_ramp(lowpass[0], lowpass[1], t, dur)
            k = 1 - math.exp(-2 * math.pi * cutoff / RATE)
            lp += k * (v - lp)
            v = lp
        if t < attack:
            env = gain * t / attack
        else:
            env = exp_ramp(gain, 0.0001, t - attack, max(dur - attack, 1e-4))
        j = s0 + i
        if j >= len(buf):
            buf.extend([0.0] * (j - len(buf) + 1))
        buf[j] += v * env


def write(name, buf, peak=0.85, loop_len=None):
    """Normalises to `peak` and writes 16-bit mono. With loop_len, the tail wraps to the start so it loops cleanly."""
    if loop_len is not None:
        n = int(loop_len * RATE)
        out = [0.0] * n
        for i, v in enumerate(buf):
            out[i % n] += v
        buf = out
    top = max(1e-9, max(abs(v) for v in buf))
    scale = peak / top
    os.makedirs(OUT, exist_ok=True)
    with wave.open(os.path.join(OUT, name), 'wb') as w:
        w.setnchannels(1)
        w.setsampwidth(2)
        w.setframerate(RATE)
        w.writeframes(b''.join(struct.pack('<h', int(max(-1, min(1, v * scale)) * 32767)) for v in buf))
    print(f'{name}: {len(buf) / RATE:.2f}s')


MELODY = [523.25, 0, 659.25, 783.99, 659.25, 0, 880, 783.99,
          698.46, 0, 659.25, 587.33, 523.25, 0, 587.33, 659.25,
          523.25, 0, 659.25, 783.99, 987.77, 0, 880, 783.99,
          698.46, 659.25, 587.33, 0, 523.25, 0, 0, 0]
BASS = [261.63, 0, 0, 0, 196, 0, 0, 0,
        174.61, 0, 0, 0, 196, 0, 0, 0,
        261.63, 0, 0, 0, 220, 0, 0, 0,
        174.61, 0, 196, 0, 261.63, 0, 0, 0]


def music(step):
    buf = []
    for i in range(32):
        t = i * step
        if MELODY[i]:
            tone(buf, t, 'triangle', MELODY[i], MELODY[i], 0, 0.26, step * 0.92, attack=0.012)
        if BASS[i]:
            tone(buf, t, 'sine', BASS[i], BASS[i], 0, 0.28, step * 2, attack=0.01)
        if i % 2 == 1:
            hi = 1350 if i % 4 == 3 else 980
            tone(buf, t, 'sine', hi, 420, 0.028, 0.055, 0.04, attack=0.002)
    return buf


def main():
    random.seed(1)
    write('music.wav', music(0.185), peak=0.8, loop_len=32 * 0.185)
    write('music_rush.wav', music(0.155), peak=0.8, loop_len=32 * 0.155)

    buf = []
    tone(buf, 0, 'triangle', 560, 840, 0.06, 0.24, 0.075, attack=0.004)
    write('click.wav', buf)

    # Eating a reel sounds lower the more tired the brain is.
    for stage in range(5):
        base = max(240, 440 - stage * 42)
        buf = []
        tone(buf, 0, 'triangle', base * 1.25, base * 0.72, 0.11, 0.32, 0.13, attack=0.004)
        tone(buf, 0, 'sine', base * 1.9, base * 1.1, 0.06, 0.16, 0.06, attack=0.002)
        write(f'eat_{stage}.wav', buf)

    buf = []
    for i, f in enumerate([587.33, 739.99, 880, 1174.66]):
        tone(buf, i * 0.048, 'sine', f, f, 0, 0.24, 0.22, attack=0.006)
    write('healthy.wav', buf)

    buf = []
    tone(buf, 0, 'sawtooth', 380, 95, 0.65, 0.26, 0.68, attack=0.01, lowpass=(950, 220))
    write('melt.wav', buf)

    buf = []
    for i, f in enumerate([523.25, 659.25, 783.99, 1046.5]):
        tone(buf, i * 0.075, 'triangle', f, f, 0, 0.28, 0.34, attack=0.008)
    write('round_complete.wav', buf)


if __name__ == '__main__':
    main()
