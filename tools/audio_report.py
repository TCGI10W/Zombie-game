"""Print duration / RMS / peak for every clip in assets/audio (loudness audit)."""
import os, sys, wave
import numpy as np

ROOT = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))
AUDIO = os.path.join(ROOT, "assets", "audio")


def active_rms(x):
    if len(x) == 0:
        return 0.0
    frame = 1024
    n = len(x) // frame
    if n == 0:
        return float(np.sqrt(np.mean(x ** 2)))
    f = x[: n * frame].reshape(n, frame)
    r = np.sqrt(np.mean(f ** 2, axis=1))
    loud = r[r > r.max() * 0.1]
    return float(np.sqrt(np.mean(loud ** 2))) if len(loud) else float(r.max())


def main():
    only = sys.argv[1:]
    rows = []
    for f in sorted(os.listdir(AUDIO)):
        if not f.endswith(".wav"):
            continue
        name = f[:-4]
        if only and not any(name.startswith(o) for o in only):
            continue
        with wave.open(os.path.join(AUDIO, f)) as w:
            sr = w.getframerate()
            ch = w.getnchannels()
            x = np.frombuffer(w.readframes(w.getnframes()), dtype=np.int16).astype(np.float64) / 32768.0
            if ch > 1:
                x = x.reshape(-1, ch).mean(axis=1)
        rms = active_rms(x)
        peak = float(np.max(np.abs(x))) if len(x) else 0.0
        rows.append((name, len(x) / sr, sr, ch, rms, 20 * np.log10(max(rms, 1e-9)), 20 * np.log10(max(peak, 1e-9))))
    print("%-26s %7s %6s %3s %8s %8s %8s" % ("clip", "dur_s", "sr", "ch", "rms", "rms_dB", "peak_dB"))
    for r in rows:
        print("%-26s %7.2f %6d %3d %8.4f %8.1f %8.1f" % r)
    print("\n%d clips" % len(rows))


if __name__ == "__main__":
    main()
