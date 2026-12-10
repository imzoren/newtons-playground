#!/usr/bin/env python
"""Bake Newton's Playground's original physics sound effects.

These are synthesized in-house from noise, modal resonators and envelopes.
No downloaded or third-party material is used. Deterministic: the same script
produces the same files, so the shipped assets can be audited and rebuilt.

Outputs (44.1 kHz, 16-bit mono PCM WAV):
  assets/audio/sfx/phys_roll.wav          seamless tyre/road loop
  assets/audio/sfx/phys_slide.wav         seamless friction/slide loop
  assets/audio/sfx/phys_wind.wav          seamless air/wind loop
  assets/audio/sfx/phys_impact_soft.wav   light contact
  assets/audio/sfx/phys_impact_medium.wav moderate contact
  assets/audio/sfx/phys_impact_hard.wav   strong contact
  assets/audio/sfx/phys_push.wav          hand/motor push whoosh
  assets/audio/sfx/phys_brake.wav         brake squeal + grind
  assets/audio/sfx/phys_spring.wav        spring release twang
  assets/audio/sfx/phys_land.wav          soft landing thud
  assets/audio/sfx/phys_stop.wav          rolling stop / tyre chirp
  assets/audio/sfx/phys_slip.wav          short surface slip
  assets/audio/sfx/phys_rope.wav          rope strain creak
  assets/audio/sfx/phys_engine_idle.wav   seamless bus engine idle loop
  assets/audio/sfx/phys_engine_start.wav  starter crank and engine catch
  assets/audio/sfx/phys_engine_rev.wav    engine rev under acceleration
  assets/audio/sfx/phys_coin_spin.wav     coin flicked, spinning ring
  assets/audio/sfx/phys_coin_bounce.wav   coin striking the glass
  assets/audio/sfx/phys_coin_roll.wav     coin rolling on its rim
  assets/audio/sfx/phys_coin_rest.wav     coin settling flat

Run from the project root:
  python tools/bake_sim_sfx.py
"""
from __future__ import annotations

import os

import numpy as np
import soundfile as sf
from scipy.signal import butter, sosfilt

SR = 44100
OUT = os.path.join("assets", "audio", "sfx")
RNG = np.random.default_rng(20261124)


def t_axis(dur: float) -> np.ndarray:
    return np.arange(int(round(dur * SR)), dtype=np.float64) / SR


def white(n: int) -> np.ndarray:
    return RNG.standard_normal(n)


def band(x: np.ndarray, lo: float, hi: float, order: int = 2) -> np.ndarray:
    sos = butter(order, [max(20.0, lo) / (SR / 2), min(SR / 2 - 100, hi) / (SR / 2)],
                 btype="band", output="sos")
    return sosfilt(sos, x)


def lowpass(x: np.ndarray, cut: float, order: int = 2) -> np.ndarray:
    sos = butter(order, min(SR / 2 - 100, cut) / (SR / 2), btype="low", output="sos")
    return sosfilt(sos, x)


def highpass(x: np.ndarray, cut: float, order: int = 2) -> np.ndarray:
    sos = butter(order, max(20.0, cut) / (SR / 2), btype="high", output="sos")
    return sosfilt(sos, x)


def env_ad(n: int, attack: float, decay: float, power: float = 2.0) -> np.ndarray:
    t = np.arange(n) / SR
    a = np.clip(t / max(attack, 1e-4), 0.0, 1.0)
    d = np.exp(-np.maximum(0.0, t - attack) / max(decay, 1e-4))
    return (a * d) ** power


def fade_edges(x: np.ndarray, in_ms: float = 1.5, out_ms: float = 12.0) -> np.ndarray:
    n_in = min(len(x), int(SR * in_ms / 1000))
    n_out = min(len(x), int(SR * out_ms / 1000))
    if n_in > 0:
        x[:n_in] *= np.linspace(0.0, 1.0, n_in) ** 2
    if n_out > 0:
        x[-n_out:] *= np.linspace(1.0, 0.0, n_out) ** 2
    return x


def loopify(x: np.ndarray, xfade_ms: float = 80.0) -> np.ndarray:
    """Fold the tail into the head so the wrap point is continuous.

    The returned signal is the first L-n samples with its first n samples
    replaced by a crossfade of head and tail. At the wrap, the last sample is
    adjacent to the first in the ORIGINAL signal, so the join is seamless.
    """
    n = min(int(SR * xfade_ms / 1000), len(x) // 3)
    if n <= 1:
        return x
    head = x[:n].copy()
    tail = x[-n:].copy()
    fade_in = np.linspace(0.0, 1.0, n) ** 0.5
    fade_out = np.linspace(1.0, 0.0, n) ** 0.5
    y = x[: len(x) - n].copy()
    y[:n] = head * fade_in + tail * fade_out
    return y


def peak_normalise(x: np.ndarray, peak_dbfs: float) -> np.ndarray:
    peak = float(np.max(np.abs(x)))
    if peak < 1e-9:
        return x
    return x * (10.0 ** (peak_dbfs / 20.0) / peak)


def rms_normalise(x: np.ndarray, rms_dbfs: float, ceiling_dbfs: float) -> np.ndarray:
    rms = float(np.sqrt(np.mean(x * x)))
    if rms > 1e-9:
        x = x * (10.0 ** (rms_dbfs / 20.0) / rms)
    peak = float(np.max(np.abs(x)))
    ceiling = 10.0 ** (ceiling_dbfs / 20.0)
    if peak > ceiling:
        x = x * (ceiling / peak)
    return x


def soft_clip(x: np.ndarray) -> np.ndarray:
    return np.tanh(x * 1.15) / np.tanh(1.15)


def save(name: str, x: np.ndarray) -> None:
    os.makedirs(OUT, exist_ok=True)
    path = os.path.join(OUT, name)
    sf.write(path, np.clip(x, -1.0, 1.0), SR, subtype="PCM_16")
    info = sf.info(path)
    print(f"{name:26s} {info.duration:5.2f}s  {os.path.getsize(path):6d} bytes")


# --------------------------------------------------------------------------
# Loops
# --------------------------------------------------------------------------

def roll_loop() -> np.ndarray:
    dur = 2.0
    t = t_axis(dur)
    n = len(t)
    # Low road rumble: brown-ish noise plus a tyre cavity resonance.
    brown = lowpass(white(n), 260.0, order=2)
    brown = highpass(brown, 35.0)
    brown /= max(1e-9, float(np.max(np.abs(brown))))
    body = 0.55 * brown
    body += 0.30 * np.sin(2 * np.pi * 52.0 * t) * (0.7 + 0.3 * np.sin(2 * np.pi * 3.0 * t))
    body += 0.12 * np.sin(2 * np.pi * 104.0 * t + 0.4)
    # Tread pattern: 18 thumps in 2 s (9 per second), periodic by construction.
    for k in range(18):
        t0 = k / 9.0
        m = (t >= t0) & (t < t0 + 0.09)
        tt = t[m] - t0
        body[m] += 0.28 * np.sin(2 * np.pi * 78.0 * tt) * np.exp(-tt / 0.022)
    # Asphalt hiss, deliberately quiet and band-limited.
    hiss = band(white(n), 1400.0, 5200.0)
    hiss /= max(1e-9, float(np.max(np.abs(hiss))))
    hiss *= 0.12 * (0.8 + 0.2 * np.sin(2 * np.pi * 4.0 * t))
    return soft_clip(body + hiss)


def slide_loop() -> np.ndarray:
    dur = 1.2
    t = t_axis(dur)
    n = len(t)
    # Stick-slip friction: band noise chopped by a fast irregular-looking but
    # periodic modulation (24 cycles in 1.2 s = 20 Hz).
    noise = band(white(n), 1800.0, 6500.0)
    noise /= max(1e-9, float(np.max(np.abs(noise))))
    mod = 0.45 + 0.55 * (0.5 + 0.5 * np.sin(2 * np.pi * 20.0 * t)) ** 3
    body = 0.72 * noise * mod
    rumble = lowpass(white(n), 180.0)
    rumble /= max(1e-9, float(np.max(np.abs(rumble))))
    body += 0.30 * rumble * (0.7 + 0.3 * np.sin(2 * np.pi * 5.0 * t))
    body += 0.10 * np.sin(2 * np.pi * 118.0 * t)
    return soft_clip(body)


def wind_loop() -> np.ndarray:
    dur = 2.4
    t = t_axis(dur)
    n = len(t)
    air = lowpass(white(n), 520.0, order=2)
    air /= max(1e-9, float(np.max(np.abs(air))))
    body = 0.75 * air * (0.65 + 0.35 * np.sin(2 * np.pi * 0.625 * t))
    whistle = band(white(n), 700.0, 1800.0)
    whistle /= max(1e-9, float(np.max(np.abs(whistle))))
    body += 0.18 * whistle * (0.5 + 0.5 * np.sin(2 * np.pi * 0.3125 * t + 1.2))
    body += 0.06 * np.sin(2 * np.pi * 44.0 * t)
    return soft_clip(body)


# --------------------------------------------------------------------------
# One-shots
# --------------------------------------------------------------------------

def modal(dur: float, modes: list[tuple[float, float, float]], noise_amp: float,
          noise_lo: float, noise_hi: float, click: float = 0.0) -> np.ndarray:
    t = t_axis(dur)
    out = np.zeros_like(t)
    for freq, amp, decay in modes:
        out += amp * np.sin(2 * np.pi * freq * t + RNG.uniform(0, 2 * np.pi)) * np.exp(-t / decay)
    if noise_amp > 0:
        nz = band(white(len(t)), noise_lo, noise_hi)
        nz /= max(1e-9, float(np.max(np.abs(nz))))
        out += noise_amp * nz * np.exp(-t / max(0.004, dur * 0.18))
    if click > 0:
        out[: int(0.006 * SR)] += click * white(int(0.006 * SR))
    return fade_edges(out)


def impact_soft() -> np.ndarray:
    return peak_normalise(modal(0.22, [(135.0, 0.65, 0.055), (238.0, 0.42, 0.040),
                                       (430.0, 0.22, 0.028)], 0.35, 180.0, 1800.0, 0.08), -4.5)


def impact_medium() -> np.ndarray:
    return peak_normalise(modal(0.34, [(102.0, 0.70, 0.085), (205.0, 0.50, 0.055),
                                       (560.0, 0.34, 0.038), (910.0, 0.20, 0.022)],
                                0.55, 200.0, 3200.0, 0.16), -4.0)


def impact_hard() -> np.ndarray:
    return peak_normalise(modal(0.50, [(78.0, 0.72, 0.14), (162.0, 0.55, 0.09),
                                       (410.0, 0.40, 0.065), (1180.0, 0.30, 0.040),
                                       (1870.0, 0.20, 0.025)],
                                0.70, 250.0, 6500.0, 0.25), -3.5)


def push() -> np.ndarray:
    dur = 0.36
    t = t_axis(dur)
    n = len(t)
    shape = np.clip(t / 0.05, 0.0, 1.0) * np.exp(-np.maximum(0.0, t - 0.05) / 0.13)
    nz = band(white(n), 380.0, 2100.0)
    nz /= max(1e-9, float(np.max(np.abs(nz))))
    whoosh = nz * shape
    thump = 0.55 * np.sin(2 * np.pi * 72.0 * t) * np.exp(-t / 0.045)
    return peak_normalise(fade_edges(whoosh + thump, 2.0, 30.0), -5.0)


def brake() -> np.ndarray:
    dur = 0.70
    t = t_axis(dur)
    n = len(t)
    vib = 1.0 + 0.010 * np.sin(2 * np.pi * 17.0 * t)
    squeal = (0.55 * np.sin(2 * np.pi * 1900.0 * t * vib)
              + 0.22 * np.sin(2 * np.pi * 2850.0 * t * vib)
              + 0.12 * np.sin(2 * np.pi * 3800.0 * t * vib))
    env = np.clip(t / 0.035, 0.0, 1.0) * np.exp(-np.maximum(0.0, t - 0.05) / 0.28)
    grind = lowpass(white(n), 220.0)
    grind /= max(1e-9, float(np.max(np.abs(grind))))
    grind *= 0.30 * np.exp(-t / 0.22)
    hiss = highpass(white(n), 2500.0)
    hiss /= max(1e-9, float(np.max(np.abs(hiss))))
    out = squeal * env + grind + 0.10 * hiss * env
    return peak_normalise(fade_edges(out, 2.0, 60.0), -5.5)


def spring() -> np.ndarray:
    dur = 0.62
    t = t_axis(dur)
    # Inharmonic metallic modes with a downward glide: a released coil.
    glide = 1.0 - 0.055 * (t / dur)
    out = np.zeros_like(t)
    for freq, amp, decay in [(196.0, 0.62, 0.22), (327.0, 0.42, 0.16),
                             (511.0, 0.28, 0.12), (803.0, 0.18, 0.08),
                             (1240.0, 0.10, 0.05)]:
        out += amp * np.sin(2 * np.pi * freq * glide * t + 0.2) * np.exp(-t / decay)
    nz = band(white(len(t)), 800.0, 6000.0)
    nz /= max(1e-9, float(np.max(np.abs(nz))))
    out += 0.22 * nz * np.exp(-t / 0.012)
    return peak_normalise(fade_edges(out, 1.0, 40.0), -4.5)


def land() -> np.ndarray:
    return peak_normalise(modal(0.28, [(62.0, 0.75, 0.075), (118.0, 0.45, 0.050),
                                       (210.0, 0.22, 0.030)], 0.45, 120.0, 1600.0, 0.10), -4.5)


def stop() -> np.ndarray:
    dur = 0.34
    t = t_axis(dur)
    n = len(t)
    chirp = np.sin(2 * np.pi * (820.0 - 240.0 * t / dur) * t) * np.exp(-t / 0.055)
    thud = np.sin(2 * np.pi * 68.0 * t) * np.exp(-t / 0.06)
    nz = band(white(n), 900.0, 3500.0)
    nz /= max(1e-9, float(np.max(np.abs(nz))))
    out = 0.42 * chirp + 0.55 * thud + 0.18 * nz * np.exp(-t / 0.04)
    return peak_normalise(fade_edges(out, 1.0, 25.0), -5.0)


def slip() -> np.ndarray:
    dur = 0.20
    t = t_axis(dur)
    n = len(t)
    nz = band(white(n), 2200.0, 7000.0)
    nz /= max(1e-9, float(np.max(np.abs(nz))))
    out = nz * (0.5 + 0.5 * np.sin(2 * np.pi * 38.0 * t)) ** 2 * np.exp(-t / 0.075)
    out += 0.25 * np.sin(2 * np.pi * 130.0 * t) * np.exp(-t / 0.05)
    return peak_normalise(fade_edges(out, 1.0, 18.0), -5.5)


def rope() -> np.ndarray:
    dur = 0.50
    t = t_axis(dur)
    n = len(t)
    creak = np.zeros_like(t)
    for k, (t0, amp) in enumerate([(0.02, 0.6), (0.16, 0.9), (0.31, 0.5)]):
        m = (t >= t0) & (t < t0 + 0.10)
        tt = t[m] - t0
        creak[m] += amp * np.sin(2 * np.pi * (95.0 + 14.0 * k) * tt) * np.exp(-tt / 0.018)
    nz = band(white(n), 400.0, 2200.0)
    nz /= max(1e-9, float(np.max(np.abs(nz))))
    out = creak + 0.20 * nz * np.exp(-t / 0.20)
    return peak_normalise(fade_edges(out, 1.0, 40.0), -6.0)


# --------------------------------------------------------------------------
# Bus engine (First Law laboratory)
# --------------------------------------------------------------------------
#
# The lab's bus is a RigidBody2D driven by real forces; these three files are
# the sound of the powerplant that supplies them. The idle is a LOOP and is
# played even at 0 m/s, which is why it cannot use the rolling-speed path: a
# stationary bus with the engine running still idles. The start is a one-shot
# fired once per run, and the rev is a short one-shot on an acceleration edge.
#
# All three are periodic by construction so the loop wraps without a seam.

def engine_idle_loop() -> np.ndarray:
    dur = 2.0
    t = t_axis(dur)
    n = len(t)
    # Four-stroke four-cylinder idle at ~600 rpm: 20 firings per second.
    # Every partial below is an integer number of cycles in 2 s, and the 2.5 Hz
    # lope is 5 cycles, so the waveform is exactly periodic.
    fire = 20.0
    body = 0.52 * np.sin(2 * np.pi * fire * t)
    body += 0.26 * np.sin(2 * np.pi * fire * 2.0 * t + 0.55)
    body += 0.14 * np.sin(2 * np.pi * fire * 3.0 * t + 1.10)
    body += 0.09 * np.sin(2 * np.pi * fire * 5.0 * t + 0.20)
    body *= 0.80 + 0.20 * np.sin(2 * np.pi * 2.5 * t)
    # Block rumble and injector rattle.
    rumble = lowpass(white(n), 130.0, order=2)
    rumble = highpass(rumble, 28.0)
    rumble /= max(1e-9, float(np.max(np.abs(rumble))))
    body += 0.34 * rumble
    rattle = band(white(n), 320.0, 1500.0)
    rattle /= max(1e-9, float(np.max(np.abs(rattle))))
    body += 0.14 * rattle * (0.55 + 0.45 * np.sin(2 * np.pi * fire * t) ** 2)
    return soft_clip(body)


def engine_start() -> np.ndarray:
    dur = 1.05
    t = t_axis(dur)
    n = len(t)
    out = np.zeros_like(t)
    # Starter motor: four crank pulses before the engine catches.
    for k in range(4):
        t0 = 0.02 + float(k) * 0.105
        m = (t >= t0) & (t < t0 + 0.09)
        tt = t[m] - t0
        nz = band(white(len(tt)), 300.0, 2400.0)
        nz /= max(1e-9, float(np.max(np.abs(nz))))
        out[m] += (0.46 * np.sin(2 * np.pi * 58.0 * tt)
                   + 0.20 * nz) * np.exp(-tt / 0.025)
    # The catch: a rising diesel drone from 0.44 s.
    m = t >= 0.44
    tt = t[m] - 0.44
    freq = 44.0 + 26.0 * np.clip(tt / 0.24, 0.0, 1.0)
    phase = 2.0 * np.pi * np.cumsum(freq) / SR
    drone = (0.50 * np.sin(phase) + 0.24 * np.sin(2.0 * phase + 0.4)
             + 0.12 * np.sin(3.0 * phase + 0.9))
    env = np.clip(tt / 0.07, 0.0, 1.0) * np.exp(-tt / 0.55)
    nz2 = band(white(len(tt)), 120.0, 1400.0)
    nz2 /= max(1e-9, float(np.max(np.abs(nz2))))
    out[m] += drone * env + 0.18 * nz2 * env
    return peak_normalise(fade_edges(out, 1.0, 40.0), -4.6)


def engine_rev() -> np.ndarray:
    dur = 0.58
    t = t_axis(dur)
    n = len(t)
    # Rise then settle: an engine pulling against the bus's inertia.
    rise = np.clip(t / 0.16, 0.0, 1.0)
    fall = np.clip((t - 0.30) / 0.22, 0.0, 1.0)
    pitch = 1.0 + 0.42 * rise - 0.22 * fall
    phase = 2.0 * np.pi * np.cumsum(52.0 * pitch) / SR
    body = (0.50 * np.sin(phase) + 0.26 * np.sin(2.0 * phase + 0.3)
            + 0.13 * np.sin(3.0 * phase + 0.8))
    env = np.clip(t / 0.05, 0.0, 1.0) * np.exp(-np.maximum(0.0, t - 0.22) / 0.18)
    nz = band(white(n), 180.0, 1600.0)
    nz /= max(1e-9, float(np.max(np.abs(nz))))
    out = body * env + 0.16 * nz * env
    return peak_normalise(fade_edges(out, 1.5, 45.0), -5.0)


# --------------------------------------------------------------------------
# Coin (First Law coin-drop bench)
# --------------------------------------------------------------------------
#
# A 3 cm coin on a card. The events are: the flick leaves it spinning, it
# rings when it strikes the glass, it chatters as it rolls on its rim, and it
# ticks twice as it settles flat. All are small, bright and short - a coin is
# not a cart, and the mix has to leave the card's slide audible underneath.

def coin_spin() -> np.ndarray:
    dur = 0.68
    t = t_axis(dur)
    n = len(t)
    # Wobbling metallic ring: a spinning disc's face sweeps past the ear.
    wob = 1.0 + 0.030 * np.sin(2 * np.pi * 9.0 * t)
    out = (0.50 * np.sin(2 * np.pi * 2320.0 * wob * t)
           + 0.30 * np.sin(2 * np.pi * 3710.0 * wob * t + 0.7)
           + 0.18 * np.sin(2 * np.pi * 5240.0 * wob * t + 1.4))
    env = np.clip(t / 0.004, 0.0, 1.0) * np.exp(-t / 0.20)
    tick = band(white(n), 2500.0, 8000.0)
    tick /= max(1e-9, float(np.max(np.abs(tick))))
    out = out * env + 0.30 * tick * np.exp(-t / 0.010)
    return peak_normalise(fade_edges(out, 0.8, 30.0), -7.5)


def coin_bounce() -> np.ndarray:
    return peak_normalise(modal(
        0.24, [(2620.0, 0.62, 0.040), (4090.0, 0.36, 0.026),
               (5870.0, 0.20, 0.016)], 0.22, 2200.0, 8000.0, 0.10), -6.8)


def coin_roll() -> np.ndarray:
    dur = 0.58
    t = t_axis(dur)
    n = len(t)
    # A coin on its rim: bright flutter, faster and louder at first.
    flutter = band(white(n), 900.0, 3400.0)
    flutter /= max(1e-9, float(np.max(np.abs(flutter))))
    mod = 0.35 + 0.65 * (0.5 + 0.5 * np.sin(2 * np.pi * 42.0 * t)) ** 2
    env = np.clip(t / 0.008, 0.0, 1.0) * np.exp(-t / 0.19)
    ring = 0.22 * np.sin(2 * np.pi * 1580.0 * t) * np.exp(-t / 0.12)
    out = 0.62 * flutter * mod * env + ring
    return peak_normalise(fade_edges(out, 0.8, 30.0), -7.2)


def coin_rest() -> np.ndarray:
    dur = 0.34
    t = t_axis(dur)
    n = len(t)
    out = np.zeros_like(t)
    # Two tiny ticks as the rim settles, then a soft flat contact.
    for k, (t0, amp) in enumerate([(0.015, 0.55), (0.105, 0.32)]):
        m = (t >= t0) & (t < t0 + 0.06)
        tt = t[m] - t0
        out[m] += amp * np.sin(2 * np.pi * (2380.0 + 240.0 * k) * tt) \
            * np.exp(-tt / 0.012)
    thud = np.sin(2 * np.pi * 210.0 * t) * np.exp(-t / 0.055)
    out += 0.28 * thud
    return peak_normalise(fade_edges(out, 0.8, 25.0), -7.0)


def main() -> None:
    loops = {
        "phys_roll.wav": (roll_loop(), -19.0, -6.0),
        "phys_slide.wav": (slide_loop(), -20.0, -7.0),
        "phys_wind.wav": (wind_loop(), -21.0, -8.0),
    }
    for name, (x, rms, ceiling) in loops.items():
        save(name, rms_normalise(loopify(x), rms, ceiling))
    # Distinct peaks are part of the design: a hard impact must be audibly
    # stronger than a light one before any volume automation is applied.
    oneshots = {
        "phys_impact_soft.wav": (impact_soft(), -6.0),
        "phys_impact_medium.wav": (impact_medium(), -4.2),
        "phys_impact_hard.wav": (impact_hard(), -3.2),
        "phys_push.wav": (push(), -4.5),
        "phys_brake.wav": (brake(), -5.0),
        "phys_spring.wav": (spring(), -4.0),
        "phys_land.wav": (land(), -4.5),
        "phys_stop.wav": (stop(), -5.0),
        "phys_slip.wav": (slip(), -5.5),
        "phys_rope.wav": (rope(), -6.0),
    }
    for name, (x, target) in oneshots.items():
        save(name, peak_normalise(fade_edges(x, 1.0, 18.0), target))

    # ---- additions for the bus and coin labs -----------------------------
    # Generated AFTER the original thirteen so the shared deterministic RNG
    # leaves every pre-existing file byte-identical when this script is rerun.
    extra_loops = {
        "phys_engine_idle.wav": (engine_idle_loop(), -21.0, -9.0),
    }
    for name, (x, rms, ceiling) in extra_loops.items():
        save(name, rms_normalise(loopify(x), rms, ceiling))
    extra_oneshots = {
        "phys_engine_start.wav": (engine_start(), -4.6),
        "phys_engine_rev.wav": (engine_rev(), -5.0),
        "phys_coin_spin.wav": (coin_spin(), -7.5),
        "phys_coin_bounce.wav": (coin_bounce(), -6.8),
        "phys_coin_roll.wav": (coin_roll(), -7.2),
        "phys_coin_rest.wav": (coin_rest(), -7.0),
    }
    for name, (x, target) in extra_oneshots.items():
        save(name, peak_normalise(fade_edges(x, 1.0, 18.0), target))


if __name__ == "__main__":
    main()
