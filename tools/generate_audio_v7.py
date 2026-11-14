"""Seventh batch: horror.
One-shots: jumpscare_sting, stalker_shriek, whisper_1, whisper_2, whisper_3,
music_box, knock, metal_scrape, glitch_burst.
Loops (seamless): breath_loop, static_loop, tinnitus_loop, dread_loop.

Run with: python tools/generate_audio_v7.py
"""
import numpy as np

from generate_audio import SR, save_wav
from generate_audio_v6 import fft_band, loopify, env, lowpass

rng = np.random.default_rng(707)


def _t(sec):
    return np.arange(int(sec * SR)) / SR


def jumpscare_sting():
    # Dissonant string cluster screech + sub impact + noise slam
    t = _t(2.4)
    n = len(t)
    x = np.zeros(n)
    for f in [440.0, 466.2, 493.9, 622.3, 659.3, 932.3, 987.8, 1318.5]:
        vib = 1 + 0.012 * np.sin(2 * np.pi * rng.uniform(5, 8) * t)
        ph = 2 * np.pi * np.cumsum(f * vib) / SR
        # sawtooth-ish bowed tone
        saw = sum(np.sin(k * ph) / k for k in range(1, 9))
        x += saw * rng.uniform(0.6, 1.0)
    bow = fft_band(rng.standard_normal(n), 2000, 7000) * 0.6
    x = (x / 8.0 + bow) * env(n, 0.004, 0.9)
    sub = np.sin(2 * np.pi * (60 * np.exp(-t * 3) + 28) * t) * env(n, 0.002, 0.5) * 1.6
    slam = fft_band(rng.standard_normal(n), 80, 4000) * env(n, 0.001, 0.08) * 2.0
    return x + sub + slam


def stalker_shriek():
    # Reversed, pitch-falling scream with metallic ring: the thing burning in light
    t = _t(1.8)
    n = len(t)
    f0 = 900 * np.exp(-t * 0.9) + 180
    ph = 2 * np.pi * np.cumsum(f0) / SR
    voice = np.sin(ph) + 0.6 * np.sin(2.01 * ph) + 0.4 * np.sin(3.03 * ph)
    voice *= 1 + 0.6 * np.sin(2 * np.pi * 31 * t)  # growl ring-mod
    rasp = fft_band(rng.standard_normal(n), 900, 5000)
    x = (voice * 0.6 + rasp * 0.5) * env(n, 0.01, 0.7)
    x = x[::-1] * 0.6 + x * 0.6  # half reversed, so it swells and dies at once
    return x * np.clip(np.sin(np.pi * t / t[-1]), 0, 1) ** 0.4


def whisper(seed, sec=2.2):
    r = np.random.default_rng(seed)
    t = _t(sec)
    n = len(t)
    noise = r.standard_normal(n)
    out = np.zeros(n)
    # syllables: breathy noise through moving formant bands
    pos = 0.1
    while pos < sec - 0.3:
        dur = r.uniform(0.12, 0.32)
        a, b = int(pos * SR), int((pos + dur) * SR)
        seg = noise[a:b]
        f1 = r.uniform(400, 900)
        f2 = r.uniform(1300, 2600)
        s = fft_band(seg, f1 * 0.8, f1 * 1.2) * 0.7 + fft_band(seg, f2 * 0.85, f2 * 1.15)
        s += fft_band(seg, 4500, 8000) * (0.9 if r.random() < 0.35 else 0.2)  # 's' / 'sh'
        out[a:b] += s * np.sin(np.linspace(0, np.pi, b - a)) ** 1.5
        pos += dur + r.uniform(0.02, 0.18)
    if r.random() < 0.5:
        out = out[::-1]
    return out


def music_box():
    # A slow, detuned, slightly broken lullaby in a minor key (original melody)
    notes = [69, 72, 76, 75, 72, 69, 68, 71, 74, 72, 69, 64, 65, 69, 68, 64, 63, 64]
    step = 0.42
    total = len(notes) * step + 3.0
    n = int(total * SR)
    out = np.zeros(n)
    for i, m in enumerate(notes):
        f = 440.0 * 2 ** ((m - 69) / 12) * (1 + rng.uniform(-0.012, 0.012))
        drag = step * (1 + 0.22 * (i / len(notes)) ** 2)  # winds down
        start = int(sum(step * (1 + 0.22 * (k / len(notes)) ** 2) for k in range(i)) * SR)
        ln = int(2.4 * SR)
        tt = np.arange(ln) / SR
        tone = (np.sin(2 * np.pi * f * tt) + 0.35 * np.sin(2 * np.pi * f * 2.76 * tt) * np.exp(-tt * 6)
                + 0.2 * np.sin(2 * np.pi * f * 5.4 * tt) * np.exp(-tt * 12))
        tone *= np.exp(-tt * 1.6) * (1 - np.exp(-tt * 900))
        end = min(n, start + ln)
        out[start:end] += tone[:end - start] * (0.9 if i % 4 else 1.0)
    # tin box ring
    out = out + 0.25 * np.roll(out, int(0.031 * SR)) + 0.15 * np.roll(out, int(0.067 * SR))
    hiss = fft_band(rng.standard_normal(n), 3000, 9000) * 0.012
    return out + hiss


def knock():
    out = np.zeros(int(2.2 * SR))
    for k, gap in enumerate([0.0, 0.32, 0.64]):
        n = int(0.25 * SR)
        t = np.arange(n) / SR
        thud = np.sin(2 * np.pi * (110 + 60 * np.exp(-t * 40)) * t) * env(n, 0.0008, 0.05)
        wood = fft_band(rng.standard_normal(n), 300, 2200) * env(n, 0.0005, 0.018) * 0.8
        p = int(gap * SR)
        out[p:p + n] += (thud + wood) * (1.0 if k < 2 else 1.25)
    return out


def metal_scrape():
    t = _t(2.6)
    n = len(t)
    f = 520 + 140 * np.sin(2 * np.pi * 0.6 * t) + rng.standard_normal(n).cumsum() * 0.02
    ph = 2 * np.pi * np.cumsum(f) / SR
    stick = (np.sin(ph * 0.5) > 0.2).astype(float)
    ring = np.sin(ph) * 0.5 + np.sin(ph * 2.41) * 0.35 + np.sin(ph * 3.9) * 0.2
    grit = fft_band(rng.standard_normal(n), 1500, 6000) * 0.5
    x = (ring * (0.4 + 0.6 * stick) + grit * stick)
    return x * np.clip(np.sin(np.pi * t / t[-1]), 0, 1) ** 0.6


def glitch_burst():
    t = _t(0.45)
    n = len(t)
    x = np.zeros(n)
    pos = 0
    while pos < n:
        ln = int(rng.uniform(0.008, 0.05) * SR)
        kind = rng.integers(0, 3)
        tt = np.arange(min(ln, n - pos)) / SR
        if kind == 0:
            seg = np.sign(np.sin(2 * np.pi * rng.uniform(80, 1800) * tt))
        elif kind == 1:
            seg = rng.standard_normal(len(tt))
        else:
            seg = np.zeros(len(tt))
        x[pos:pos + len(tt)] = seg * rng.uniform(0.3, 1.0)
        pos += len(tt)
    return x * env(n, 0.001, 0.3)


def breath_loop(seconds=4.8):
    # Panicked breathing: quick in / shaky out, 6 cycles (whole loop)
    t = _t(seconds + 0.6)
    n = len(t)
    noise = rng.standard_normal(n)
    breath = np.zeros(n)
    cyc = seconds / 6
    for k in range(7):
        a = int(k * cyc * SR)
        inn = int(cyc * 0.38 * SR)
        out = int(cyc * 0.55 * SR)
        if a + inn + out > n:
            break
        s_in = fft_band(noise[a:a + inn], 700, 4200) * np.sin(np.linspace(0, np.pi, inn)) ** 2
        b = a + inn
        shake = 1 + 0.45 * np.sin(2 * np.pi * 13 * np.arange(out) / SR)
        s_out = fft_band(noise[b:b + out], 300, 2200) * np.sin(np.linspace(0, np.pi, out)) ** 1.5 * shake
        breath[a:a + inn] += s_in * 0.8
        breath[b:b + out] += s_out
    return loopify(breath, 0.6)


def static_loop(seconds=3.0):
    t = _t(seconds + 0.4)
    n = len(t)
    hiss = fft_band(rng.standard_normal(n), 500, 9000)
    crackle = (rng.random(n) < 0.002) * rng.standard_normal(n) * 6
    hum = np.sin(2 * np.pi * 50 * t) * 0.3 + np.sign(np.sin(2 * np.pi * 100 * t)) * 0.08
    am = 0.6 + 0.4 * np.abs(np.sin(2 * np.pi * 3.3 * t))
    return loopify(hiss * am + crackle + hum, 0.4)


def tinnitus_loop(seconds=3.0):
    t = _t(seconds + 0.4)
    x = np.sin(2 * np.pi * 7400 * t) * (0.8 + 0.2 * np.sin(2 * np.pi * 0.5 * t))
    x += 0.15 * np.sin(2 * np.pi * 7433 * t)
    return loopify(x, 0.4)


def dread_loop(seconds=12.0):
    # Deep dissonant bed: sub pulse, tritone cluster, distant metal groans
    t = _t(seconds)
    x = np.zeros_like(t)
    for f, a in [(36.0, 1.0), (36.25, 0.8), (51.0, 0.5), (72.0, 0.35), (101.9, 0.22), (152.8, 0.12)]:
        x += a * np.sin(2 * np.pi * f * t)
    swell = 0.6 + 0.4 * np.sin(2 * np.pi * t / seconds) ** 2
    air = fft_band(rng.standard_normal(len(t)), 120, 700) * 0.12
    groan = np.zeros_like(t)
    for c in [2.0, 7.5]:
        a = int(c * SR)
        ln = int(2.5 * SR)
        tt = np.arange(ln) / SR
        f = 210 - 40 * tt
        groan[a:a + ln] += fft_band(np.sin(2 * np.pi * np.cumsum(f) / SR) + 0.4 * rng.standard_normal(ln), 120, 900) \
            * np.sin(np.pi * tt / tt[-1]) * 0.25
    return x * swell * 0.4 + air + groan


if __name__ == "__main__":
    save_wav("jumpscare_sting", jumpscare_sting(), 0.97)
    save_wav("stalker_shriek", stalker_shriek(), 0.92)
    save_wav("whisper_1", whisper(11), 0.7)
    save_wav("whisper_2", whisper(22, 2.8), 0.7)
    save_wav("whisper_3", whisper(33, 1.6), 0.7)
    save_wav("music_box", music_box(), 0.6)
    save_wav("knock", knock(), 0.85)
    save_wav("metal_scrape", metal_scrape(), 0.75)
    save_wav("glitch_burst", glitch_burst(), 0.8)
    save_wav("breath_loop", breath_loop(), 0.7)
    save_wav("static_loop", static_loop(), 0.6)
    save_wav("tinnitus_loop", tinnitus_loop(), 0.35)
    save_wav("dread_loop", dread_loop(), 0.75)
    print("Exported horror batch")
