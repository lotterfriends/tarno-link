"""Erzeugt sounds/pling.wav, den Ton beim Abhaken: python3 tool/pling.py"""
import math
import struct
import wave
from pathlib import Path

RATE = 44100
LENGTH = 0.7
# Obertöne wie bei einem kleinen Glöckchen: Vielfaches, Lautstärke, Abklingen (s)
PARTIALS = [(1, 1.0, 0.16), (2, 0.35, 0.09), (3.01, 0.18, 0.05), (5.4, 0.08, 0.02)]
# Zwei kurz aufeinanderfolgende Töne: Beginn (s), Frequenz (Hz), Lautstärke
NOTES = [(0.0, 1318.5, 0.6), (0.07, 1975.5, 1.0)]


def sample(t):
    value = 0.0
    for start, freq, gain in NOTES:
        s = t - start
        if s < 0:
            continue
        attack = min(1, s / 0.002)
        value += gain * attack * sum(
            a * math.exp(-s / d) * math.sin(2 * math.pi * freq * m * s)
            for m, a, d in PARTIALS)
    # Am Ende ganz auf null, sonst knackt es.
    return value * min(1, (LENGTH - t) / 0.05)


samples = [sample(i / RATE) for i in range(int(RATE * LENGTH))]
scale = 0.5 * 32767 / max(map(abs, samples))
path = Path(__file__).resolve().parent.parent / 'sounds' / 'pling.wav'
with wave.open(str(path), 'wb') as f:
    f.setparams((1, 2, RATE, 0, 'NONE', ''))
    f.writeframes(b''.join(struct.pack('<h', round(s * scale)) for s in samples))
