"""เพลงและเอฟเฟกต์ที่สังเคราะห์ขึ้นเอง ใช้โพสต์ได้โดยไม่ติดลิขสิทธิ์ของใคร"""
import numpy as np
from .db import CACHE
from .media import SR

rng = np.random.default_rng(7)
TRACKS = {"soft": ("นุ่มๆ อบอุ่น", 82, [(57, 60, 64, 67), (53, 57, 60, 64), (48, 52, 55, 59), (55, 59, 62, 64)]),
          "bright": ("สดใส เดินเพลิน", 104, [(60, 64, 67, 71), (57, 60, 64, 67), (53, 57, 60, 64), (55, 59, 62, 65)]),
          "drive": ("เร็ว กระฉับกระเฉง", 126, [(57, 60, 64, 69), (53, 57, 60, 65), (60, 64, 67, 72), (55, 59, 62, 67)]),
          "cool": ("เท่ ไอที", 96, [(50, 53, 57, 60), (46, 50, 53, 57), (53, 57, 60, 64), (48, 52, 55, 58)])}


def hz(m):
    return 440 * 2 ** ((m - 69) / 12)


def t(d):
    return np.arange(int(d * SR)) / SR


def lowpass(x, k):
    return np.convolve(x, np.hanning(k) / np.hanning(k).sum(), "same")


def pluck(m, d, bright=0.5):
    x = t(d)
    return sum(np.sin(2 * np.pi * hz(m) * k * x) * bright ** (k - 1) * np.exp(-x * (3 + 2.5 * k)) for k in range(1, 6)) * np.minimum(1, x * 300)


def pad(notes, d):
    x = t(d)
    y = sum(np.sin(2 * np.pi * hz(n) * (1 + e) * x + i) * (1 + 0.3 * np.sin(2 * np.pi * 0.3 * x + i)) for i, n in enumerate(notes) for e in (-0.002, 0.002))
    return y * np.minimum(1, np.minimum(x * 3, (d - x) * 3)) / len(notes) / 2


def kick():
    x = t(0.3)
    return np.sin(2 * np.pi * (45 * x + 9 * (1 - np.exp(-x * 28)))) * np.exp(-x * 13)


def hat(d=0.05):
    x = t(d)
    n = rng.standard_normal(len(x))
    return (n - lowpass(n, 9)) * np.exp(-x * 80) * 0.5


def clap():
    x = t(0.18)
    n = rng.standard_normal(len(x))
    return (lowpass(n, 5) - lowpass(n, 41)) * np.exp(-x * 26) * 1.4


def music(key):
    f = CACHE / f"music1_{key}.npy"
    if f.exists():
        return np.load(f)
    _, bpm, chords = TRACKS[key]
    b = 60 / bpm
    n = int(b * 32 * SR)
    L, R = np.zeros(n + SR * 2), np.zeros(n + SR * 2)
    def put(y, at, g, pan=0.0):
        i = int(at * SR)
        L[i:i + len(y)] += y * g * (1 - pan)
        R[i:i + len(y)] += y * g * (1 + pan)
    for bar in range(8):
        ch, at = chords[bar % 4], bar * 4 * b
        put(pad([c - 12 for c in ch], 4 * b), at, 0.22 if key == "soft" else 0.13)
        root = ch[0] - 24 + (12 if ch[0] < 52 else 0)
        for s in ((0, 2.5) if key == "soft" else (0, 1.5, 2, 3.5) if key == "cool" else (0, 1, 2, 3)):
            put(pluck(root, 0.5, 0.35), at + s * b, 0.34)
        pat = {"soft": [0, 1, 2, 3, 2, 1, 2, 3], "bright": [0, 2, 1, 3, 2, 3, 1, 2], "drive": [0, 1, 2, 3, 0, 2, 3, 2], "cool": [0, None, 2, None, 3, 2, None, 1]}[key]
        for i, k in enumerate(pat):
            if k is not None:
                put(pluck(ch[k] + 12, 0.9), at + i * b / 2, 0.16, 0.25 if i % 2 else -0.25)
        if key != "soft":
            for s in range(4):
                if key in ("drive", "bright") or s in (0, 2):
                    put(kick(), at + s * b, 0.5)
                if s % 2:
                    put(clap(), at + s * b, 0.2)
                put(hat(), at + (s + 0.5) * b, 0.2, 0.2)
        else:
            for s in (1, 3):
                put(hat(0.03), at + s * b, 0.09)
    y = np.stack([L, R], 1)
    y[:2 * SR] += y[n:n + 2 * SR]
    y = y[:n]
    y = (y / np.abs(y).max() * 0.8).astype(np.float32)
    np.save(f, y)
    return y


def sfx(name):
    if name == "whoosh":
        x = t(0.42)
        n = rng.standard_normal(len(x))
        y = (lowpass(n, 15) - lowpass(n, 90)) * np.sin(np.pi * x / 0.42) ** 3 * 1.5
    elif name == "pop":
        x = t(0.12)
        y = np.sin(2 * np.pi * (380 * x + 1500 * x ** 2)) * np.exp(-x * 34)
    elif name == "ding":
        x = t(1.0)
        y = sum(np.sin(2 * np.pi * 1318 * k * x) * a * np.exp(-x * (4 + 3 * i)) for i, (k, a) in enumerate(((1, .6), (2.01, .25), (3.02, .12))))
    else:  # sparkle
        y = np.zeros(int(0.9 * SR))
        for i, m in enumerate((84, 88, 91, 96, 100)):
            p = pluck(m, 0.5, 0.3)
            s = int(i * 0.06 * SR)
            y[s:s + len(p)] += p * 0.4
    y = y / np.abs(y).max()
    return np.stack([y, y], 1).astype(np.float32)


def names():
    return [{"id": k, "name": v[0]} for k, v in TRACKS.items()]
