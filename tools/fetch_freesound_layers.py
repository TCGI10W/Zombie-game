"""Fetch real CC0 recordings for the layered / positional audio overhaul.

The original tools/fetch_freesound.py replaced every *existing* game sound with a
real recording.  This script adds the *new* material the layered gun fire,
positional playback and surface-aware footsteps need:

  * 3-5 real variations per gun class (body layer)
  * outdoor / indoor gunshot tails (tail layer)
  * mechanical action layers (bolt, slide, trigger, charging handle, hammer)
  * per-class reload foley (mag out / mag in / bolt release / pump / shell / cylinder)
  * zombie vocals: extra groans, roars, attack snarls, deaths and the NEW pain set
  * player foley: footsteps per surface, jump, land, gear rustle, breath, hurt, death
  * real replacements for sounds that were synthesized (suppressed gun, headshot
    crunch, panic breath, metal scrape, fluorescent buzz, flashlight click, ...)

Every clip is trimmed, reduced to its FIRST sound event (so multi-shot recordings
become usable one-shots), capped, and loudness-matched to the reference clip it
replaces or extends.  Picks are cached in tools/freesound_cache/picks.json next to
the original picks, so re-runs are stable and SOUND_CREDITS.md stays complete.

Needs: tools/.freesound_key, numpy, miniaudio.
Run:   python tools/fetch_freesound_layers.py                 (everything, cached)
       python tools/fetch_freesound_layers.py gun_rifle_2     (re-pick these)
       python tools/fetch_freesound_layers.py --list           (show the plan)
"""
import json
import os
import sys
import time

import numpy as np

sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))
import fetch_freesound as ff  # noqa: E402  (shares the API, decoder, trimmer and credits writer)

SR = ff.SR
CACHE = ff.CACHE
AUDIO = ff.AUDIO

# ---------------------------------------------------------------------------
# Group table.
#   ref    - clip whose loudness the new files are matched to (None -> rms value)
#   rms    - explicit target active-RMS when there is no reference clip
#   cap    - max kept length in seconds
#   single - keep only the first sound event (drops the rest of a multi-shot file)
#   queries- one search per query; results are pooled in order, ids already used
#            by another pick are skipped, so variations are genuinely different
# ---------------------------------------------------------------------------
G = {
    # ---- gun bodies: one more layer of real variation per class ------------
    "gun_pistol": dict(names=["gun_pistol_2", "gun_pistol_3", "gun_pistol_4", "gun_pistol_5"], ref="gun_pistol",
                       queries=["pistol gunshot", "9mm pistol shot single"], lo=0.2, hi=2.2, cap=1.1, single=True),
    "gun_rifle": dict(names=["gun_rifle_2", "gun_rifle_3", "gun_rifle_4", "gun_rifle_5"], ref="gun_rifle",
                      queries=["m4a1 shot", "ar15 gunshot", "5.56 rifle shot", "assault rifle shot"], lo=0.2, hi=2.6, cap=1.2, single=True),
    "gun_smg": dict(names=["gun_smg_2", "gun_smg_3", "gun_smg_4", "gun_smg_5"], ref="gun_smg",
                    queries=["submachine gun shot", "smg gunshot single"], lo=0.15, hi=2.0, cap=1.0, single=True),
    "gun_shotgun": dict(names=["gun_shotgun_2", "gun_shotgun_3", "gun_shotgun_4", "gun_shotgun_5"], ref="gun_shotgun",
                        queries=["shotgun blast", "12 gauge shotgun shot", "shotgun shot single"], lo=0.3, hi=3.0, cap=1.5, single=True),
    "gun_lmg": dict(names=["gun_lmg_2", "gun_lmg_3", "gun_lmg_4", "gun_lmg_5"], ref="gun_lmg",
                    queries=["machine gun shot", "heavy machine gun single shot"], lo=0.2, hi=2.4, cap=1.2, single=True),
    "gun_sniper": dict(names=["gun_sniper_2", "gun_sniper_3", "gun_sniper_4"], ref="gun_sniper",
                       queries=["sniper rifle shot", "bolt action rifle shot"], lo=0.4, hi=4.0, cap=1.8, single=True),
    "gun_revolver": dict(names=["gun_revolver_2", "gun_revolver_3", "gun_revolver_4"], ref="gun_revolver",
                         queries=["revolver shot", "357 magnum gunshot", "magnum revolver shot"], lo=0.3, hi=3.5, cap=1.5, single=True),
    "gun_suppressed": dict(names=["gun_suppressed", "gun_suppressed_2", "gun_suppressed_3"], ref="gun_suppressed",
                           queries=["suppressed gunshot", "silenced pistol shot"], lo=0.15, hi=2.2, cap=0.9, single=True),

    # ---- tail / echo layer -------------------------------------------------
    "gun_tail_out": dict(names=["gun_tail_out_1", "gun_tail_out_2", "gun_tail_out_3"], ref="gun_rifle", gain=0.55,
                         queries=["distant gunshot echo", "gunshot far away", "rifle shot echo mountain"], lo=1.0, hi=12.0, cap=2.6, single=False),
    "gun_tail_in": dict(names=["gun_tail_in_1"], ref="gun_rifle", gain=0.5,
                        queries=["gunshot reverb tail", "impulse response gunshot", "gunshot hall echo"], lo=0.8, hi=10.0, cap=2.2, single=False),

    # ---- mechanical action layer ------------------------------------------
    "mech_bolt": dict(names=["mech_bolt_1", "mech_bolt_2", "mech_bolt_3"], ref="bolt_cycle", gain=0.8,
                      queries=["rifle bolt action", "bolt carrier cycle"], lo=0.1, hi=1.8, cap=0.5, single=True),
    "mech_slide": dict(names=["mech_slide_1", "mech_slide_2", "mech_slide_3"], ref="bolt_cycle", gain=0.8,
                       queries=["pistol slide rack", "pistol slide cycle"], lo=0.1, hi=1.8, cap=0.45, single=True),
    "mech_trigger": dict(names=["mech_trigger_1", "mech_trigger_2", "mech_trigger_3"], ref="dry_fire", gain=0.8,
                         queries=["gun trigger click", "firearm hammer click"], lo=0.03, hi=1.2, cap=0.3, single=True),
    "mech_charge": dict(names=["mech_charge_1", "mech_charge_2", "mech_charge_3"], ref="bolt_cycle", gain=0.85,
                        queries=["charging handle", "ar15 charging handle pull"], lo=0.15, hi=2.0, cap=0.6, single=True),
    "mech_hammer": dict(names=["mech_hammer_1", "mech_hammer_2"], ref="dry_fire", gain=0.8,
                        queries=["revolver hammer cock", "revolver cocking"], lo=0.05, hi=1.5, cap=0.4, single=True),

    # ---- reload foley per weapon class ------------------------------------
    "reload_magout": dict(names=["reload_magout_1", "reload_magout_2", "reload_magout_3"], ref="mag_out",
                          queries=["magazine release", "magazine eject gun"], lo=0.1, hi=1.6, cap=0.7, single=True),
    "reload_magin": dict(names=["reload_magin_1", "reload_magin_2", "reload_magin_3"], ref="mag_in",
                         queries=["magazine insert", "magazine load gun"], lo=0.1, hi=1.6, cap=0.7, single=True),
    "reload_bolt": dict(names=["reload_bolt_1", "reload_bolt_2", "reload_bolt_3"], ref="bolt_cycle",
                        queries=["bolt release", "bolt catch gun"], lo=0.1, hi=1.6, cap=0.5, single=True),
    "reload_pump": dict(names=["reload_pump_1", "reload_pump_2", "reload_pump_3"], ref="pump_rack",
                        queries=["shotgun pump action", "shotgun pump"], lo=0.2, hi=2.2, cap=0.7, single=True),
    "reload_shell": dict(names=["reload_shell_1", "reload_shell_2", "reload_shell_3"], ref="shell_insert",
                         queries=["shotgun shell load", "shell loading", "shotgun reloading"], lo=0.1, hi=2.0, cap=0.6, single=True),
    "reload_cyl": dict(names=["reload_cyl_1", "reload_cyl_2"], ref="mag_out",
                       queries=["revolver cylinder open", "revolver reload"], lo=0.15, hi=2.5, cap=0.9, single=True),
    "reload_cloth": dict(names=["reload_cloth_1", "reload_cloth_2"], ref="weapon_swap", gain=0.7,
                         queries=["gun handling foley", "rifle handling cloth"], lo=0.2, hi=2.0, cap=0.8, single=True),

    # ---- zombie vocals -----------------------------------------------------
    "zombie_groan": dict(names=["zombie_groan_2", "zombie_groan_3", "zombie_groan_4", "zombie_groan_5"], ref="zombie_groan",
                         queries=["zombie moan", "zombie groan"], lo=0.8, hi=6.0, cap=2.8, single=False),
    "zombie_roar": dict(names=["zombie_roar_3", "zombie_roar_4", "zombie_roar_5"], ref="zombie_roar_1",
                        queries=["zombie roar", "zombie growl", "undead growl"], lo=0.6, hi=4.5, cap=2.4, single=False),
    "zombie_attack": dict(names=["zombie_attack_roar_2", "zombie_attack_roar_3", "zombie_attack_roar_4"],
                          ref="zombie_attack_roar", queries=["zombie attack growl", "monster snarl attack", "zombie growl"], lo=0.4, hi=3.0,
                          cap=1.6, single=False),
    "zombie_pain": dict(names=["zombie_pain_1", "zombie_pain_2", "zombie_pain_3", "zombie_pain_4", "zombie_pain_5"],
                        ref="zombie_roar_1", gain=0.9, queries=["zombie pain", "zombie hurt scream", "monster pain grunt"],
                        lo=0.25, hi=2.5, cap=1.2, single=False),
    "zombie_death": dict(names=["zombie_death_2", "zombie_death_3", "zombie_death_4"], ref="zombie_death",
                         queries=["zombie death", "monster death gurgle"], lo=0.5, hi=4.5, cap=2.4, single=False),
    "zombie_step": dict(names=["zombie_step_3", "zombie_step_4", "zombie_step_5"], ref="zombie_step_1", gain=1.0,
                        queries=["footstep drag", "shuffling footsteps"], lo=0.15, hi=1.5, cap=0.32, single=True),

    # ---- player footsteps per surface -------------------------------------
    "step_concrete": dict(names=["step_concrete_1", "step_concrete_2", "step_concrete_3", "step_concrete_4"],
                          ref="player_step_1", queries=["footstep concrete", "footsteps hard surface single"],
                          lo=0.1, hi=1.2, cap=0.35, single=True),
    "step_metal": dict(names=["step_metal_1", "step_metal_2", "step_metal_3", "step_metal_4"],
                       ref="player_step_1", queries=["footstep metal", "footsteps metal grate"],
                       lo=0.1, hi=1.4, cap=0.4, single=True),
    "step_wood": dict(names=["step_wood_1", "step_wood_2", "step_wood_3", "step_wood_4"],
                      ref="player_step_1", queries=["footstep wood", "footsteps wooden floor"],
                      lo=0.1, hi=1.4, cap=0.4, single=True),
    "step_gravel": dict(names=["step_gravel_1", "step_gravel_2", "step_gravel_3", "step_gravel_4"],
                        ref="player_step_1", queries=["footstep gravel", "footsteps gravel"],
                        lo=0.15, hi=1.6, cap=0.45, single=True),
    "step_dirt": dict(names=["step_dirt_1", "step_dirt_2", "step_dirt_3", "step_dirt_4"],
                      ref="player_step_1", queries=["footstep dirt", "footsteps soil mud"],
                      lo=0.15, hi=1.6, cap=0.45, single=True),

    # ---- player foley ------------------------------------------------------
    "player_jump": dict(names=["player_jump_1", "player_jump_2"], ref="player_step_1", gain=0.9,
                        queries=["jump whoosh", "cloth rustle movement", "body movement foley"], lo=0.15, hi=1.8, cap=0.45, single=True),
    "player_land": dict(names=["player_land_1", "player_land_2", "player_land_3"], ref="player_step_1", gain=1.5,
                        queries=["jump landing thud", "body landing impact"], lo=0.15, hi=1.6, cap=0.55, single=True),
    "gear_rustle": dict(names=["gear_rustle_1", "gear_rustle_2", "gear_rustle_3"], ref="weapon_swap", gain=0.6,
                        queries=["clothing rustle", "gear rattle movement"], lo=0.2, hi=2.0, cap=0.7, single=True),
    "player_breath": dict(names=["player_breath_1", "player_breath_2", "player_breath_3"], ref="breath_panic", gain=0.8,
                          queries=["heavy breathing", "tired breathing male"], lo=1.0, hi=6.0, cap=2.6, single=False),
    "player_hurt": dict(names=["player_hurt_2", "player_hurt_3", "player_hurt_4"], ref="player_hurt",
                        queries=["male grunt pain", "hurt grunt male"], lo=0.15, hi=1.8, cap=1.0, single=False),
    "player_death": dict(names=["player_death_1", "player_death_2"], ref="player_downed",
                         queries=["male death groan", "death scream male"], lo=0.6, hi=4.0, cap=2.4, single=False),

    # ---- real replacements for synthesized clips ---------------------------
    "headshot_crunch": dict(names=["headshot_crunch"], ref="headshot_crunch",
                            queries=["bone crack crunch", "skull crack"], lo=0.15, hi=2.0, cap=0.8, single=True),
    "breath_panic": dict(names=["breath_panic"], ref="breath_panic",
                         queries=["breathing", "heavy breathing fast", "out of breath"], lo=1.0, hi=8.0, cap=2.6, single=False),
    "metal_scrape": dict(names=["metal_scrape"], ref="metal_scrape",
                         queries=["metal scrape", "metal dragging scrape"], lo=0.4, hi=5.0, cap=2.4, single=False),
    "fluorescent_buzz": dict(names=["fluorescent_buzz"], ref="fluorescent_buzz",
                             queries=["fluorescent light buzz", "neon tube hum"], lo=1.0, hi=30.0, cap=4.0, single=False),
    "flashlight_click": dict(names=["flashlight_click"], ref="flashlight_click",
                             queries=["flashlight click", "switch click button"], lo=0.03, hi=1.2, cap=0.3, single=True),
    "boss_blackout": dict(names=["boss_blackout"], ref="boss_blackout",
                          queries=["horror stinger dark", "horror drone hit"], lo=1.5, hi=9.0, cap=4.0, single=False),
    "whisper_eerie": dict(names=["whisper_eerie"], ref="whisper_eerie",
                          queries=["creepy whisper", "whispering voice dark"], lo=1.0, hi=8.0, cap=3.5, single=False),
}


# Result names that mean "this is not the sound we asked for".
AVOID = {
    "gun": ["arrow", "door", "object fall", "cock", "rack", "reload", "loop", "triple", "burst", "cartoon",
            "toy", "music", "whoosh", "synth", "8bit", "click", "ricochet", "riccochet", "shell", "casing",
            "scope", "zoom", "aim", "sight", "holster", "draw", "knife", "melee"],
    "tail": ["arrow", "door", "cock", "rack", "reload", "cartoon", "toy", "music", "synth", "8bit",
             "loop", "machinegun", "machine gun", "automatic"],
    "shell": ["rack", "pump", "arrow", "door", "cock", "reload"],
    "roar": ["ouch", "arrow", "door", "music", "synth", "cartoon", "toy"],
}
AVOID["tail_in"] = AVOID["tail"]
AVOID["tail_out"] = AVOID["tail"]
AVOID["rifle"] = AVOID["gun"]
AVOID["pistol"] = AVOID["gun"]
AVOID["smg"] = AVOID["gun"]
AVOID["shotgun"] = AVOID["gun"]
AVOID["lmg"] = AVOID["gun"]
AVOID["sniper"] = AVOID["gun"]
AVOID["revolver"] = AVOID["gun"]
AVOID["suppressed"] = AVOID["gun"]


def search_many(query, lo, hi, page=20):
    flt = 'license:"Creative Commons 0" duration:[%s TO %s]' % (lo, hi)
    res = ff.api("search/text/", {"query": query, "filter": flt, "sort": os.environ.get("FS_SORT", "downloads_desc"),
                                  "page_size": page,
                                  "fields": "id,name,username,license,duration,previews,url,num_downloads,avg_rating"})
    return res.get("results", [])


def first_event(x, min_gap=0.20, thresh_db=-26.0, pre=0.004, post=0.07):
    """Keep only the first sound event of a recording.

    Freesound is full of "5 pistol shots in one file"; layered gun fire needs one
    clean event per clip, so walk the envelope and cut at the first silence gap
    longer than min_gap seconds.
    """
    if len(x) < SR // 20:
        return x
    peak = np.max(np.abs(x)) + 1e-9
    th = peak * 10 ** (thresh_db / 20.0)
    win = max(1, int(0.005 * SR))
    n = len(x) // win
    if n < 4:
        return x
    env = np.max(np.abs(x[: n * win]).reshape(n, win), axis=1)
    loud = env > th
    idx = np.where(loud)[0]
    if len(idx) == 0:
        return x
    gap_frames = max(2, int(min_gap / (win / SR)))
    start = int(idx[0])
    end = start
    gap = 0
    for i in range(start, n):
        if loud[i]:
            end = i
            gap = 0
        else:
            gap += 1
            if gap >= gap_frames:
                break
    a = max(0, start * win - int(pre * SR))
    b = min(len(x), (end + 1) * win + int(post * SR))
    return x[a:b]


def rms_of(name):
    p = os.path.join(AUDIO, name + ".wav")
    if not os.path.exists(p):
        return None
    import wave
    with wave.open(p) as w:
        x = np.frombuffer(w.readframes(w.getnframes()), dtype=np.int16).astype(np.float64) / 32768.0
    return ff.active_rms(x)


def write_loud(name, x, target_rms, iters=4):
    """Loudness-match to target_rms with a soft-clip limiter.

    ff.write() normalizes once and then tanh-clips, which leaves very transient
    recordings (footsteps, clicks) several dB quieter than sustained ones.  This
    boosts and re-clips a few times so every variation in a group lands on the
    same RMS, which is what makes a randomized group sound consistent.
    """
    peak0 = np.max(np.abs(x))
    if peak0 <= 0:
        return
    x = x / peak0 * 0.5
    for _ in range(iters):
        r = ff.active_rms(x)
        if r <= 0:
            break
        x = x * (target_rms / r)
        peak = np.max(np.abs(x))
        if peak > 0.97:
            x = np.tanh(x / peak * 1.6) / np.tanh(1.6) * 0.97
    pcm = (np.clip(x, -1, 1) * 32767).astype(np.int16)
    import wave
    with wave.open(os.path.join(AUDIO, name + ".wav"), "wb") as w:
        w.setnchannels(1)
        w.setsampwidth(2)
        w.setframerate(SR)
        w.writeframes(pcm.tobytes())


def main():
    os.makedirs(CACHE, exist_ok=True)
    picks_path = os.path.join(CACHE, "picks.json")
    picks = json.load(open(picks_path)) if os.path.exists(picks_path) else {}
    only = [a for a in sys.argv[1:] if not a.startswith("--")]
    if "--list" in sys.argv:
        for g, cfg in G.items():
            print("%-18s %-2d  %s" % (g, len(cfg["names"]), ", ".join(cfg["names"])))
        print("total new files:", sum(len(c["names"]) for c in G.values()))
        return

    # ids already taken by OTHER clips (re-picked names may reuse their own id)
    used_ids = set(p["id"] for n, p in picks.items() if n not in only)
    failed = []
    for g, cfg in G.items():
        want = [n for n in cfg["names"] if not only or n in only]
        # already picked AND already on disk -> nothing to do
        todo = [n for n in want if n in only or n not in picks
                or not os.path.exists(os.path.join(AUDIO, n + ".wav"))]
        if not todo:
            continue
        # only search when something actually needs a (new) pick
        need = [n for n in todo if n not in picks or n in only]
        uniq = []
        if need:
            pool = []
            for q in cfg["queries"]:
                try:
                    pool.extend(search_many(q, cfg["lo"], cfg["hi"]))
                    time.sleep(1.0)
                except Exception as e:
                    print("SEARCH FAIL", g, q, repr(e)[:120])
            seen = set()
            bad = AVOID.get(g.split("_", 1)[-1], AVOID.get(g, []))
            for r in pool:
                if r["id"] in seen or r["id"] in used_ids:
                    continue
                low = r["name"].lower()
                if any(k in low for k in bad):
                    continue
                seen.add(r["id"])
                uniq.append(r)
            if not uniq:
                print("NO RESULT", g, cfg["queries"])
                failed.extend(need)
                todo = [n for n in todo if n not in need]
                if not todo:
                    continue
        ref_rms = (rms_of(cfg["ref"]) if cfg.get("ref") else None) or cfg.get("rms", 0.16)
        target = ref_rms * cfg.get("gain", 1.0)
        for i, name in enumerate(todo):
            try:
                if name not in picks or name in only:
                    r = uniq[i % len(uniq)]
                    if i >= len(uniq):
                        print("  (only %d distinct results for %s; %s reuses a pick)" % (len(uniq), g, name))
                    picks[name] = {"id": r["id"], "name": r["name"], "user": r["username"], "license": r["license"],
                                   "url": r["url"], "preview": r["previews"]["preview-hq-mp3"], "duration": r["duration"],
                                   "group": g}
                    used_ids.add(r["id"])
                    json.dump(picks, open(picks_path, "w"), indent=1)
                p = picks[name]
                mp3 = os.path.join(CACHE, "%s_%d.mp3" % (name, p["id"]))
                if not os.path.exists(mp3):
                    ff.download(p["preview"], mp3)
                    time.sleep(0.35)
                x = ff.decode(mp3)
                x = ff.trim(x)
                if cfg.get("single", False):
                    x = first_event(x)
                x = x[: int(cfg["cap"] * SR)]
                x = ff.fade(x)
                write_loud(name, x, target)
                print("ok %-22s <- #%-7d %-46s (%s)" % (name, p["id"], p["name"][:46], p["user"]))
            except Exception as e:
                print("FAIL", name, repr(e)[:160])
                failed.append(name)
    ff.write_credits(picks)
    print("\n%d picks cached, %d failed: %s" % (len(picks), len(failed), " ".join(failed)))


if __name__ == "__main__":
    main()
