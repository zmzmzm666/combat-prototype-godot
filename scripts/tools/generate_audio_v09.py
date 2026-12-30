#!/usr/bin/env python3
"""Generate v0.9 combat sounds from the original v0.8 waves and Kenney CC0 sounds.
Usage: python3 generate_audio_v09.py --project /path/to/game --kenney /path/to/kenney-audio --originals /path/to/v0.8/assets/audio
"""
import argparse, os, subprocess, wave
import numpy as np

ap = argparse.ArgumentParser()
ap.add_argument("--project", default=".")
ap.add_argument("--kenney", required=True)
ap.add_argument("--originals", required=True, help="Directory containing the original v0.8 WAV files")
args = ap.parse_args()
SR = 44100
rng = np.random.default_rng(202609)

def load(path):
    raw = subprocess.check_output(["ffmpeg", "-v", "error", "-i", path, "-f", "f32le", "-ac", "1", "-ar", str(SR), "-"])
    return np.frombuffer(raw, dtype="<f4").astype(np.float64)

def norm(x):
    p = np.max(np.abs(x))
    return x / p if p > 0 else x

def old(name):
    return norm(load(os.path.join(args.originals, name + ".wav")))

def ken(pack, name):
    return norm(load(os.path.join(args.kenney, pack, "Audio", name + ".ogg")))

def axis(d):
    return np.arange(int(round(d * SR))) / SR

def filt(x, lo=0, hi=22050):
    n = len(x)
    f = np.fft.rfftfreq(n, 1 / SR)
    s = np.fft.rfft(x)
    g = np.ones_like(f)
    if lo:
        g *= 1 / np.sqrt(1 + (lo / np.maximum(f, 1)) ** 4)
    if hi < 22050:
        g *= 1 / np.sqrt(1 + (f / hi) ** 4)
    return np.fft.irfft(s * g, n)

def seg(x, start, dur, rate=1.0):
    n = int(round(dur * SR))
    pos = start * SR + np.arange(n) * rate
    return np.interp(pos, np.arange(len(x)), x, left=0, right=0)

def env(x, attack=.001, decay=.08, fade=.03):
    t = np.arange(len(x)) / SR
    e = np.minimum(1, t / max(attack, 1 / SR)) * np.exp(-t / decay)
    k = min(len(x), int(fade * SR))
    if k:
        e[-k:] *= np.linspace(1, 0, k)
    return x * e

def fade(x, attack=.003, out=.05):
    y = x.copy()
    a = min(len(y), int(attack * SR))
    b = min(len(y), int(out * SR))
    if a: y[:a] *= np.linspace(0, 1, a)
    if b: y[-b:] *= np.linspace(1, 0, b)
    return y

def noise(d, lo, hi):
    return norm(filt(rng.normal(0, 1, len(axis(d))), lo, hi))

def chirp(d, f0, f1):
    t = axis(d)
    f = f0 * (f1 / f0) ** (t / d)
    return np.sin(2 * np.pi * np.cumsum(f) / SR)

def bell(d, base, partials, decay):
    t = axis(d)
    y = np.zeros_like(t)
    for ratio, amp, life in partials:
        y += amp * np.sin(2 * np.pi * base * ratio * t) * np.exp(-t / (decay * life))
    return fade(norm(y), .001, .04)

def arc(d, peak=.4):
    u = axis(d) / d
    rise = np.maximum(0, np.sin(.5 * np.pi * np.clip(u / peak, 0, 1))) ** 1.5
    fall = np.maximum(0, np.cos(.5 * np.pi * np.clip((u - peak) / (1 - peak), 0, 1))) ** 1.5
    return np.where(u < peak, rise, fall)

def save(name, x, peak_db=-3):
    x = fade(norm(x), .0005, .015)
    x = norm(x) * 10 ** (peak_db / 20)
    path = os.path.join(args.project, "assets", "audio", name + ".wav")
    with wave.open(path, "wb") as w:
        w.setnchannels(1)
        w.setsampwidth(2)
        w.setframerate(SR)
        w.writeframes(np.round(np.clip(x, -1, 1) * 32767).astype("<i2").tobytes())

# Player swing: remove leading delay and compress into the short windup.
d = .23
save("swing_v09", .75 * norm(seg(old("swing"), .065, d, 1.25)) * arc(d, .30)
     + .45 * noise(d, 700, 4500) * arc(d, .30), -4)

# Player hit: immediate blade crack over a short low body.
d = .22
t = axis(d)
save("hit_v09",
     .85 * env(seg(old("hit"), .006, d), .001, .055)
     + .55 * env(seg(ken("rpg-audio", "chop"), .045, d), .0005, .025)
     + .40 * env(noise(d, 1800, 8500), .0005, .012)
     + .35 * env(chirp(d, 150, 65), .001, .045), -2)

# Parry: bright, inharmonic steel ring.
d = .38
save("parry_v09",
     .70 * env(seg(ken("impact-sounds", "impactMetal_light_000"), 0, d), .0005, .10)
     + .25 * env(seg(old("parry"), 0, d), .001, .035)
     + .65 * bell(d, 1180, [(1, 1, 1), (1.483, .65, .8), (2.137, .45, .55), (2.91, .25, .35)], .13), -2)

# Blocked contact: dull wooden shield knock with a short muted metal layer.
d = .20
save("block_v09",
     .90 * env(seg(ken("impact-sounds", "impactWood_medium_000"), 0, d, .9), .001, .12)
     + .45 * env(norm(filt(seg(old("block"), 0, d), 150, 1800)), .001, .045)
     + .20 * env(noise(d, 300, 1200), .001, .02), -3)

# Raising the shield: quiet cloth movement, separate from an actual block.
d = .16
save("shield_raise_v09", norm(seg(ken("rpg-audio", "cloth4"), .025, d, 1.2)) * arc(d, .25), -5)

# Dodge: cloth swish aligned with the beginning of the roll.
d = .32
cloth = norm(filt(seg(ken("rpg-audio", "cloth2"), .055, d), 180, 3000))
save("dodge_v09", .8 * cloth * arc(d, .25) + .55 * noise(d, 350, 1800) * arc(d, .28), -4)

# Perfect dodge: light rising air and a short ascending tone.
d = .28
save("perfect_dodge_v09",
     .75 * noise(d, 1200, 6000) * arc(d, .25)
     + .35 * fade(chirp(d, 620, 1250), .008, .16) * np.exp(-axis(d) / .18), -4)

# Player hurt: low, rough impact, distinct from hitting the boss.
d = .27
t = axis(d)
rough = chirp(d, 210, 95)
save("player_hurt_v09",
     .75 * env(seg(old("player_hurt"), .014, d), .001, .09)
     + .45 * env(norm(filt(seg(ken("rpg-audio", "dropLeather"), .10, d), 150, 1600)), .001, .10)
     + .35 * env(np.tanh(2.2 * rough), .002, .085)
     + .25 * env(noise(d, 250, 1400), .001, .06), -2)

# Boss heavy contact: add weight while retaining the original metallic strike.
d = .38
save("boss_slam_v09",
     1.0 * env(seg(old("boss_slam"), 0, d), .001, .14)
     + .50 * env(chirp(d, 130, 55), .001, .12)
     + .40 * env(noise(d, 80, 900), .001, .10), -2)

# Mark / healing: retain the bell but shorten its long tail.
d = .55
save("mark_v09", env(seg(old("mark"), 0, d), .001, .20, .18), -4)

# Boss fast windup: short, high metallic scrape.
d = .20
save("boss_fast_v09",
     .65 * norm(filt(seg(ken("rpg-audio", "drawKnife3"), .075, d, 1.25), 900, 9000)) * arc(d, .20)
     + .30 * bell(d, 1560, [(1, 1, 1), (1.51, .4, .7)], .055)
     + .35 * noise(d, 1800, 6500) * arc(d, .3), -4)

# Boss slow windup: low, drawn-out scrape that ends before the downward strike.
d = .95
t = axis(d)
slow_tone = chirp(d, 150, 105)
save("boss_slow_v09",
     fade((.65 * noise(d, 120, 1100) + .35 * slow_tone + .18 * np.sin(2*np.pi*220*t)
           + .35 * norm(filt(seg(ken("rpg-audio", "drawKnife1"), .05, d, .38), 300, 2200)))
          * (arc(d, .15) * .55 + arc(d, .38) * .45), .01, .18), -3)

# Boss downward strike begins.
d = .30
save("boss_slow_dash_v09",
     (.75 * noise(d, 180, 1800) + .35 * chirp(d, 190, 80)) * arc(d, .30), -3)

# Boss charge: rising, pulsing hum for the five-second charge.
d = 5.0
t = axis(d)
u = t / d
base = chirp(d, 110, 196)
phase = 2 * np.pi * np.cumsum(110 * (196/110) ** u) / SR
harm = np.sin(phase) + .45*np.sin(2*phase) + .25*np.sin(3.01*phase) + .15*np.sin(4.98*phase)
pulse = .78 + .22 * np.sin(2*np.pi*4*t)
save("boss_charge_v09",
     fade((.65*harm + .30*noise(d, 250, 1600)) * pulse * (.65 + .35*u), .04, .08), -5)

# Charge successfully interrupted: descending tone and glassy break.
d = .36
save("boss_interrupt_v09",
     .65 * env(seg(ken("impact-sounds", "impactGlass_light_000"), 0, d, .8), .001, .09)
     + .65 * env(chirp(d, 520, 130), .001, .12)
     + .35 * env(noise(d, 800, 5000), .001, .06), -3)
