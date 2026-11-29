#!/usr/bin/env python3
"""
RetroCRT power-saving sounds (PowerSave.lua), made from the sound building blocks of build_assets.py.

Usage:  python build_powersave_assets.py [--out DIR]      (numpy + soundfile)

  ps_nosync.ogg   ~0.20 s  the PC stops sending a picture: the monitor's mode relay ticks once (softer and
                           duller than the power relay) and the deflection gives a faint tick as it loses
                           sync. Quiet (-14 dBFS peak): it happens while nobody is at the desk.
  ps_standby.ogg  ~1.10 s  the tube goes dark: relay click, the high voltage collapsing (soft low 'thup'),
                           a trace of the flyback whine falling away and the dry crackle of the glass
                           discharging. -8 dBFS peak (power-on is -3).
"""

import argparse
import os
import sys

import numpy as np

HERE = os.path.dirname(os.path.abspath(__file__))
sys.path.insert(0, HERE)
from build_assets import (SR, t_axis, ping, finish, relay_click, static_burst,  # noqa: E402
                          flyback_whine, smoothstep, write_ogg)

DEFAULT_OUT = os.path.normpath(os.path.join(HERE, "..", "Media"))


def db(x):
    return 10 ** (x / 20.0)


def snd_nosync():
    t = t_axis(0.20)
    rng = np.random.default_rng(0x50534E)
    y = relay_click(t, 0.003, 1.0, rng, bright=0.45)
    y += ping(t, 0.048, 1900.0, 0.0020, 0.22)          # deflection losing lock
    y += ping(t, 0.048, 640.0, 0.0050, 0.12)
    return finish(y, fade_in=0.001, fade_out=0.04, peak=db(-14.0))


def snd_standby():
    t = t_axis(1.10)
    rng = np.random.default_rng(0x505353)
    y = relay_click(t, 0.004, 0.55, rng, bright=0.8)
    y += ping(t, 0.030, 58.0, 0.070, 0.30)              # EHT collapsing: soft low 'thup'
    y += static_burst(t, 0.05, 0.06, 0.16, 1.00, 0.55, rng, lo=1500.0, hi=9000.0,
                      crackle_rate=40.0, hiss=0.035, crackle=0.65)   # glass discharge crackle
    y = finish(y, fade_in=0.001, fade_out=0.18, peak=db(-8.0))
    # a trace of the whine, dropping in pitch as the deflection stops
    env = np.exp(-t / 0.10) * smoothstep(0.0, 0.004, t) * (1.0 - smoothstep(0.30, 0.45, t))
    fd = 15734.0 - 1100.0 * (1 - np.exp(-t / 0.12))
    y = y + db(-34.0) * flyback_whine(t, env, fdrop=fd)
    return y / np.max(np.abs(y)) * db(-8.0)


SOUNDS = [
    ("ps_nosync.ogg", snd_nosync),
    ("ps_standby.ogg", snd_standby),
]


def main(argv=None):
    ap = argparse.ArgumentParser(description=__doc__, formatter_class=argparse.RawDescriptionHelpFormatter)
    ap.add_argument("--out", default=DEFAULT_OUT, help="output folder (default: ../Media)")
    args = ap.parse_args(argv)
    os.makedirs(args.out, exist_ok=True)
    for name, fn in SOUNDS:
        y = fn()
        path = os.path.join(args.out, name)
        size = write_ogg(path, y)
        peak = 20 * np.log10(np.max(np.abs(y)) + 1e-12)
        print(f"{name:16s} {len(y) / SR:5.2f} s  peak {peak:6.1f} dBFS  {size:6d} bytes")


if __name__ == "__main__":
    main()
