"""Replace the horror clips that were still synthesized with real CC0 recordings.

tools/fetch_freesound.py replaced the *existing* game sounds and
tools/fetch_freesound_layers.py added the layered / positional material, but the
13 clips that tools/generate_audio_v7.py and tools/generate_audio_v7_horror.py
synthesized were left alone (twelve here + tinnitus_loop, see below).

Every clip keeps its exact filename - nothing is ever removed.  Each one is
decoded from the Freesound HQ preview, trimmed, optionally high-passed (several
whisper / scream recordings carry sub-sonic rumble that would eat the headroom),
made seamless for the five loop names, capped for the one-shots, and then
loudness-matched to the active RMS of the synthesized clip it replaces so the
in-game volumes stay tuned.  Picks are cached in tools/freesound_cache/picks.json
and SOUND_CREDITS.md is regenerated.

tinnitus_loop is deliberately NOT touched: tinnitus is a phantom sound, so there
is no real recording of it.  The CC0 candidates are all synthesized tones
(419748, 455304, 210533, 231655, ...), a 15.5 kHz CRT whine that is effectively
inaudible (693863), or glass rings an octave or two too low (758149, 444166).
The existing 7.4 kHz tone is a more faithful "ears ringing" than any of them.

Needs: tools/.freesound_key, numpy, miniaudio.
Run:   python tools/fetch_freesound_horror.py            (all clips, cached)
       python tools/fetch_freesound_horror.py knock      (re-fetch just these)
"""
import json
import os
import sys
import time

import numpy as np

sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))
import fetch_freesound as ff  # noqa: E402  (API, decoder, trimmer, credits writer)
import fetch_freesound_layers as fl  # noqa: E402  (iterative loudness writer)

SR = ff.SR
CACHE = ff.CACHE
AUDIO = ff.AUDIO

# Active RMS of the synthesized clip each replacement has to match.  Frozen here
# so a re-run cannot silently chain ("match the file I wrote last time").
BASELINE = {
    "breath_loop": 0.1420,
    "dread_loop": 0.2894,
    "static_loop": 0.0370,
    "music_box": 0.2144,
    "glitch_burst": 0.1897,
    "holo_static": 0.1370,
    "jumpscare_sting": 0.2231,
    "stalker_shriek": 0.3247,
    "knock": 0.2185,
    "whisper_1": 0.1398,
    "whisper_2": 0.1752,
    "whisper_3": 0.1353,
}

# name: Freesound id + how to turn the recording into the game's clip.
#   kind   - "loop" (seamless, `dur` seconds) or "shot" (trimmed, capped, faded)
#   hpf    - high-pass cutoff in Hz, applied twice (12 dB/oct) to drop rumble
#   fout   - fade-out length in seconds (default ff.fade's 0.08)
H = {
    "breath_loop": dict(id=554906, kind="loop", dur=4.8),      # scared male breath, Rode NT4
    "dread_loop": dict(id=691481, kind="loop", dur=12.0),      # air-vent drone, pitched down
    "static_loop": dict(id=329673, kind="loop", dur=3.0),      # real film static, dialog removed
    "music_box": dict(id=414490, kind="loop", dur=10.56),      # old music box, slowed + reverb
    "glitch_burst": dict(id=58929, kind="shot", cap=0.45),     # static interference glitch
    "holo_static": dict(id=47646, kind="shot", cap=0.32),      # walkie-talkie squelch burst
    "jumpscare_sting": dict(id=467289, kind="shot", cap=2.4, fout=0.30),  # ugly piano chord, SM58
    "stalker_shriek": dict(id=673427, kind="shot", cap=1.8, fout=0.35, hpf=60.0),  # distorted scream
    "knock": dict(id=268500, kind="shot", cap=2.2),            # knuckles on a wooden door
    "whisper_1": dict(id=223412, kind="shot", cap=3.0, hpf=90.0),  # "behind you"
    "whisper_2": dict(id=438989, kind="shot", cap=3.2, hpf=90.0),  # demonic whisper
    "whisper_3": dict(id=234044, kind="shot", cap=3.0, hpf=90.0),  # creepy whispering
}


def highpass(x, cutoff):
    """One-pole high-pass; call twice for a 12 dB/oct skirt."""
    a = np.exp(-2 * np.pi * cutoff / SR)
    y = np.empty_like(x)
    acc = 0.0
    for i in range(len(x)):
        acc = a * acc + (1 - a) * x[i]
        y[i] = x[i] - acc
    return y


def sound_info(sid):
    return ff.api("sounds/%d/" % sid,
                  {"fields": "id,name,username,license,duration,previews,url"})


def main():
    os.makedirs(CACHE, exist_ok=True)
    picks_path = os.path.join(CACHE, "picks.json")
    picks = json.load(open(picks_path)) if os.path.exists(picks_path) else {}
    only = [a for a in sys.argv[1:] if not a.startswith("--")]
    names = [n for n in H if not only or n in only]
    failed = []
    for name in names:
        cfg = H[name]
        dst = os.path.join(AUDIO, name + ".wav")
        try:
            if not os.path.exists(dst):
                print("SKIP %-16s (no existing clip - refusing to create one)" % name)
                continue
            p = picks.get(name)
            if not p or p.get("id") != cfg["id"]:
                time.sleep(0.4)
                r = sound_info(cfg["id"])
                p = {"id": r["id"], "name": r["name"], "user": r["username"], "license": r["license"],
                     "url": r["url"], "preview": r["previews"]["preview-hq-mp3"], "duration": r["duration"],
                     "group": "horror"}
                picks[name] = p
                json.dump(picks, open(picks_path, "w"), indent=1)
            mp3 = os.path.join(CACHE, "%s_%d.mp3" % (name, p["id"]))
            if not os.path.exists(mp3):
                ff.download(p["preview"], mp3)
                time.sleep(0.35)
            x = ff.decode(mp3)
            if cfg.get("hpf"):
                x = highpass(highpass(x, cfg["hpf"]), cfg["hpf"])
            if cfg["kind"] == "loop":
                x = ff.loopify(ff.trim(x, -60.0), cfg["dur"])
            else:
                x = ff.trim(x)
                x = x[: int(cfg["cap"] * SR)]
                x = ff.fade(x, 0.003, cfg.get("fout", 0.08))
            fl.write_loud(name, x, BASELINE[name])
            print("ok %-16s <- #%-7d %-46s (%s)" % (name, p["id"], p["name"][:46], p["user"]))
        except Exception as e:  # keep going; never leave a clip missing
            print("FAIL %-16s %r" % (name, e))
            failed.append(name)
    ff.write_credits(picks)
    print("\n%d picks cached, %d failed: %s" % (len(picks), len(failed), " ".join(failed) or "-"))


if __name__ == "__main__":
    main()
