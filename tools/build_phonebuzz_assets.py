#!/usr/bin/env python3
"""
RetroCRT phone-buzz media builder (PhoneBuzz.lua): GSM TDMA interference heard through cheap 90s
PC speakers ("dit-dit-dit ... dididit-dit") + the interference band texture for the picture.

Usage (numpy + soundfile; Pillow only for --preview):
    python build_phonebuzz_assets.py                 # build Media/phone_* , verify, check the Lua block
    python build_phonebuzz_assets.py --lua           # print the generated Lua timeline block
    python build_phonebuzz_assets.py --update-lua    # rewrite that block inside ../PhoneBuzz.lua
    python build_phonebuzz_assets.py --preview DIR   # waveform / spectrogram / texture PNGs
    python build_phonebuzz_assets.py --verify-only

The physics: a GSM handset transmits in one of the 8 timeslots of a TDMA frame, i.e. one RF burst of
576.9 us every 4.615 ms (= 216.7 Hz). Any audio amplifier near it demodulates the RF envelope at its
input, so the speakers play a 216.7 Hz train of rectangular pulses: a harsh buzz full of harmonics
(sinc envelope, nulls every 1.733 kHz). What you hear "before the phone rings" is the signalling:
  RACH   single random-access bursts                      -> "tk tk"
  SDCCH  4-burst blocks, one per 51-frame multiframe      -> "dit . dit . dit" (~4.25 per second)
         (+ its SACCH blocks at another offset, irregular gaps between transactions)
  dense  back-to-back signalling blocks                   -> "didididit"
  TCH    continuous traffic channel, every 26th frame idle -> "brrrrr" with an 8.3 Hz flutter
Every burst sits on the same frame grid (the phone keeps its timeslot), so every group onset is a
whole number of frames from the first one.

Chain: RF envelope (28 us power ramps, 8x oversampled) -> square-ish detector + RC -> AC coupling
-> overdriven pre-amp (tanh) -> small speaker (170 Hz .. 6 kHz, cone/box resonances, cone
asymmetry) + a little plastic "fizz" on the pulse edges -> -6 dBFS peak (it is harsh).

The burst-group schedule of every file is baked into PhoneBuzz.lua (block between the GENERATED
markers) so the picture disturbance runs on exactly the same timeline as the sound.

Files (Media/):
  phone_buzz1.ogg  ~2.2 s  "sms":  tk tk tk, dit . dit . dit (SACCH) dit, dididididiit, dit . dit
  phone_buzz2.ogg  ~2.5 s  "call": dit . dit . dit, tk tk, di-di-di-dit, brrrrrr (TCH), dit . dit . diit
  phone_buzz3.ogg  ~1.6 s  "short": di-di-dit, dit . dit, didididi-diit, dit . dit
  phone_band.tga   256x64  ADD   one interference band: sharp top edge, decaying tail, hot rows,
                                 horizontal streaks, faint diagonal RF herringbone; tiles in U
"""

import argparse
import math
import os
import re
import sys

import numpy as np

HERE = os.path.dirname(os.path.abspath(__file__))
sys.path.insert(0, HERE)
from build_assets import (SR, TAU, biquad, rbj, fft_filter, finish, write_ogg,  # noqa: E402
                          write_tga, read_tga, rgba_u8, smoothstep)

DEFAULT_OUT = os.path.normpath(os.path.join(HERE, "..", "Media"))
LUA_FILE = os.path.normpath(os.path.join(HERE, "..", "PhoneBuzz.lua"))

PEAK = 10 ** (-6.0 / 20.0)      # -6 dBFS: the buzz is all harmonics, it is loud enough at that
FRAME = 0.120 / 26.0            # GSM TDMA frame: 4.6154 ms  (216.67 Hz)
BURST = 0.015 / 26.0            # one timeslot:   576.9 us
RAMP = 28e-6                    # burst power ramp-up / ramp-down
LEAD = 0.012                    # silence before the first burst (keeps it out of the fade-in)
TAIL = 0.140                    # speaker ring-out + fade after the last burst
OS = 8                          # oversampling of the RF envelope

# group = (first frame, frames, amplitude, kind)  kind: "dit" = consecutive bursts,
#                                                        "tch" = continuous, every 26th frame idle
PATTERNS = {
    "phone_buzz1": [   # "sms"
        (0, 1, 1.00, "dit"), (7, 1, 0.94, "dit"), (19, 1, 1.00, "dit"),          # RACH: tk tk tk
        (45, 4, 0.92, "dit"), (96, 4, 0.92, "dit"), (147, 4, 0.90, "dit"),       # SDCCH: dit . dit . dit
        (172, 4, 0.80, "dit"), (198, 4, 0.92, "dit"),                            # + SACCH, dit
        (290, 4, 0.95, "dit"), (304, 4, 0.95, "dit"), (317, 5, 0.97, "dit"),     # didididi-
        (331, 4, 0.95, "dit"), (344, 4, 0.96, "dit"), (358, 6, 1.00, "dit"),     #   -diiit
        (402, 4, 0.90, "dit"), (453, 4, 0.88, "dit"),                            # dit . dit
    ],
    "phone_buzz2": [   # "call"
        (0, 4, 0.95, "dit"), (51, 4, 0.95, "dit"), (102, 4, 0.93, "dit"),        # dit . dit . dit
        (140, 1, 1.00, "dit"), (146, 1, 1.00, "dit"),                            # tk tk
        (190, 4, 0.90, "dit"), (204, 4, 0.90, "dit"), (218, 4, 0.92, "dit"),     # di-di-di-
        (232, 4, 0.92, "dit"),                                                   #   -dit
        (270, 78, 1.00, "tch"),                                                  # brrrrrr
        (400, 4, 0.90, "dit"), (451, 4, 0.90, "dit"), (502, 8, 0.95, "dit"),     # dit . dit . diit
    ],
    "phone_buzz3": [   # "short"
        (0, 4, 0.95, "dit"), (12, 4, 0.95, "dit"), (24, 4, 0.95, "dit"),         # di-di-dit
        (75, 4, 0.90, "dit"), (126, 4, 0.90, "dit"),                             # dit . dit
        (170, 4, 0.95, "dit"), (183, 4, 0.95, "dit"), (196, 4, 0.95, "dit"),     # di-di-di-
        (209, 4, 0.96, "dit"), (222, 4, 1.00, "dit"), (235, 6, 1.00, "dit"),     #   -di-diit
        (290, 4, 0.90, "dit"), (341, 4, 0.85, "dit"),                            # dit . dit
    ],
}
SEEDS = {"phone_buzz1": 0x47534D31, "phone_buzz2": 0x47534D32, "phone_buzz3": 0x47534D33}
ORDER = ["phone_buzz1", "phone_buzz2", "phone_buzz3"]


# =============================================================================================
# schedule
# =============================================================================================

def bursts_of(pattern, rng):
    """[(start time s, amplitude)] of every RF burst (on the frame grid)."""
    out = []
    for f0, n, amp, kind in pattern:
        for k in range(n):
            if kind == "tch" and k % 26 == 25:
                continue                                  # idle frame of the 26-multiframe
            a = amp * (1.0 + 0.035 * rng.standard_normal())   # power control / fading wobble
            out.append((LEAD + (f0 + k) * FRAME, float(np.clip(a, 0.5, 1.08))))
    return out


def groups_of(pattern):
    """[(t0, t1, amp)] per group, t1 = end of its last burst (what PhoneBuzz.lua animates)."""
    return [(LEAD + f0 * FRAME, LEAD + (f0 + n - 1) * FRAME + BURST, amp) for f0, n, amp, _k in pattern]


def duration_of(pattern):
    return round(groups_of(pattern)[-1][1] + TAIL, 3)


# =============================================================================================
# audio
# =============================================================================================

def peaking(f0, gain_db, q):
    """RBJ peaking EQ (same coefficient layout as build_assets.rbj)."""
    A = 10 ** (gain_db / 40.0)
    w0 = TAU * f0 / SR
    cw, sw = math.cos(w0), math.sin(w0)
    al = sw / (2.0 * q)
    a0 = 1 + al / A
    return [(1 + al * A) / a0, -2 * cw / a0, (1 - al * A) / a0], [-2 * cw / a0, (1 - al / A) / a0]


def rf_envelope(bursts, n):
    """Trapezoidal RF bursts (576.9 us flat, 28 us ramps), built 8x oversampled, box-decimated."""
    srh = SR * OS
    e = np.zeros(n * OS)
    ramp = RAMP * srh
    width = BURST * srh
    for t, a in bursts:
        i0 = t * srh
        idx = np.arange(int(math.floor(i0)), int(math.ceil(i0 + width + ramp)) + 1)
        idx = idx[(idx >= 0) & (idx < len(e))]
        x = idx + 0.5 - i0
        shape = np.clip(x / ramp, 0, 1) * np.clip((width + ramp - x) / ramp, 0, 1)
        e[idx] = np.maximum(e[idx], a * shape)
    return e.reshape(n, OS).mean(axis=1)


def snd_buzz(name):
    pattern = PATTERNS[name]
    rng = np.random.default_rng(SEEDS[name])
    dur = duration_of(pattern)
    n = int(round(dur * SR))
    env = rf_envelope(bursts_of(pattern, rng), n)

    # detector at the amplifier input: roughly square-law for this field strength, plus its RC
    d = env ** 1.6
    d = biquad(d, *rbj("lp", 9000.0, 0.70))
    # input coupling capacitor
    d = biquad(d, *rbj("hp", 35.0, 0.60))
    # cheap pre-amp, overdriven by the strong pulses
    d = d / (np.max(np.abs(d)) + 1e-12)
    y = np.tanh(2.4 * d) / math.tanh(2.4)

    # plastic "fizz": the box / cone rattle excited by every pulse edge
    edge = np.abs(np.diff(env, prepend=0.0))
    edge = np.convolve(edge, np.exp(-np.arange(int(0.0006 * SR)) / (0.00018 * SR)), mode="full")[:n]
    nz = fft_filter(rng.standard_normal(n), lo=2200.0, hi=7000.0)
    nz /= nz.std() + 1e-9
    y = y + 0.10 * nz * edge / (edge.max() + 1e-12)

    # small PC speaker: thin bass, cone + box resonances, rolled-off top
    y = biquad(y, *rbj("hp", 170.0, 0.85))
    y = biquad(y, *peaking(1150.0, 6.0, 1.6))
    y = biquad(y, *peaking(2900.0, 4.0, 2.0))
    y = biquad(y, *rbj("lp", 6000.0, 0.75))
    y = biquad(y, *rbj("lp", 9000.0, 0.60))
    y = y / (np.max(np.abs(y)) + 1e-12)
    y = y + 0.12 * y * y                               # cone asymmetry (even harmonics)
    return finish(y, fade_in=0.002, fade_out=0.040, peak=PEAK)


# =============================================================================================
# texture
# =============================================================================================

def tex_band(w=256, h=64):
    """One interference band for ADD: white RGB; alpha = sharp top edge (burst start), plateau,
    decaying tail, per-row gain with a few hot rows, horizontal streaks and a faint diagonal RF
    herringbone. Tiles horizontally (U REPEAT); first / last row exactly 0 (V CLAMP)."""
    rng = np.random.default_rng(0x50484E42)
    y = (np.arange(h) + 0.5) / h                          # 0 top .. 1 bottom
    prof = smoothstep(0.02, 0.10, y) * np.exp(-np.maximum(y - 0.30, 0.0) / 0.20)
    prof *= 1.0 - smoothstep(0.86, 0.985, y)
    row = 0.50 + 0.40 * rng.random(h)
    hot = rng.random(h) < 0.14
    row[hot] = 1.0
    row[3:6] = np.maximum(row[3:6], 0.95)                 # the edge line is always hot
    # horizontal streaks: per-row noise, circularly smoothed with a random run length
    st = np.empty((h, w))
    for r in range(h):
        L = int(rng.integers(5, 28))
        k = np.zeros(w)
        k[:L] = 1.0 / L
        v = np.real(np.fft.ifft(np.fft.fft(rng.random(w)) * np.fft.fft(k)))
        v = (v - v.min()) / (v.max() - v.min() + 1e-9)
        st[r] = 0.30 + 0.70 * v ** 1.4
    x = np.arange(w)[None, :] + 0.5
    yy = np.arange(h)[:, None] + 0.5
    herring = 1.0 + 0.20 * np.sin(TAU * (x / 8.0 + yy / 2.5))        # 32 periods across 256
    a = prof[:, None] * row[:, None] * st * herring
    a /= a.max()
    a[0, :] = 0.0
    a[-1, :] = 0.0
    return rgba_u8(np.ones(3), a)


TEXTURES = [("phone_band.tga", tex_band, (256, 64))]


# =============================================================================================
# Lua timeline block
# =============================================================================================

BEGIN = "-- BEGIN GENERATED by tools/build_phonebuzz_assets.py --update-lua (do not edit by hand)"
END = "-- END GENERATED"


def lua_block():
    lines = [BEGIN,
             "-- { file, duration, groups = { {t0, t1, amp}, ... } }: burst groups in seconds from the",
             "-- start of the sound file (t1 = end of the group's last 577 us burst)",
             "local BUZZES = {"]
    for name in ORDER:
        p = PATTERNS[name]
        lines.append(f'    {{ file = "{name}", dur = {duration_of(p):.3f}, groups = {{')
        g = groups_of(p)
        for i in range(0, len(g), 4):
            chunk = " ".join(f"{{ {t0:.4f}, {t1:.4f}, {a:.2f} }}," for t0, t1, a in g[i:i + 4])
            lines.append("        " + chunk)
        lines.append("    } },")
    lines.append("}")
    lines.append(END)
    return "\n".join(lines)


def lua_block_in_file(path=LUA_FILE):
    if not os.path.exists(path):
        return None
    src = open(path, encoding="utf-8").read()
    m = re.search(re.escape(BEGIN) + r".*?" + re.escape(END), src, re.S)
    return (src, m)


def update_lua(path=LUA_FILE):
    res = lua_block_in_file(path)
    if not res or not res[1]:
        raise SystemExit(f"{path}: no GENERATED block found")
    src, m = res
    new = src[:m.start()] + lua_block() + src[m.end():]
    if new != src:
        with open(path, "w", encoding="utf-8", newline="\n") as f:
            f.write(new)
        print(f"updated the timeline block in {path}")
    else:
        print(f"timeline block in {path} already up to date")


# =============================================================================================
# verification
# =============================================================================================

def detect_onsets(y, thr_rel=0.08, gap=0.0035):
    """Onsets of pulse activity: 0.25 ms peak envelope over a threshold, merged across gaps
    shorter than `gap` (so the 4.6 ms pulse train inside one group stays one group)."""
    hop = int(0.00025 * SR)
    m = len(y) // hop
    pk = np.abs(y[:m * hop]).reshape(m, hop).max(axis=1)
    act = pk > thr_rel * pk.max()
    on, last = [], -1e9
    for i in np.flatnonzero(act):
        t = i * hop / SR
        if t - last > FRAME + gap:
            on.append(t)
        last = t
    return on


def harmonic_ratio(y, f0=1.0 / FRAME):
    """Energy at the first 20 harmonics of 216.7 Hz vs the bins halfway between them."""
    n = 1 << int(math.ceil(math.log2(len(y))))
    Y = np.abs(np.fft.rfft(y * np.hanning(len(y)), n)) ** 2
    f = np.fft.rfftfreq(n, 1.0 / SR)
    on = sum(Y[np.argmin(np.abs(f - k * f0))] for k in range(1, 21))
    off = sum(Y[np.argmin(np.abs(f - (k + 0.5) * f0))] for k in range(1, 21))
    return 10 * math.log10(on / (off + 1e-20))


def verify(out_dir):
    import soundfile as sf
    problems, lines = [], []
    for name in ORDER:
        path = os.path.join(out_dir, name + ".ogg")
        if not os.path.exists(path):
            problems.append(f"{name}.ogg missing")
            continue
        y, sr = sf.read(path, dtype="float64")
        if y.ndim > 1:
            y = y.mean(axis=1)
        dur = len(y) / sr
        pk = 20 * math.log10(np.max(np.abs(y)) + 1e-12)
        dc = float(np.mean(y))
        want = duration_of(PATTERNS[name])
        on = detect_onsets(y)
        exp_on = [g[0] for g in groups_of(PATTERNS[name])]
        # group onsets: every expected onset must be found within 3 ms (speaker delay ~1 ms)
        miss = [t for t in exp_on if not any(abs(t - o) < 0.003 for o in on)]
        extra = [o for o in on if not any(abs(t - o) < 0.003 for t in exp_on)]
        hr = harmonic_ratio(y)
        lines.append(f"  {name}.ogg  {dur:.3f}s (want {want:.3f})  peak {pk:+.2f} dBFS  dc {dc:+.5f}  "
                     f"groups {len(on)}/{len(exp_on)}  217Hz-harmonics +{hr:.1f} dB")
        if sr != SR or abs(dur - want) > 0.02 or not (-6.8 < pk < -5.2) or abs(dc) > 0.002:
            problems.append(f"{name}: sr={sr} dur={dur:.3f} peak={pk:.2f} dc={dc:.4f}")
        if miss or extra:
            problems.append(f"{name}: onsets missing {[round(t, 4) for t in miss]} "
                            f"extra {[round(t, 4) for t in extra]}")
        if hr < 15:
            problems.append(f"{name}: weak 216.7 Hz harmonic structure ({hr:.1f} dB)")
    for name, _b, (w, h) in TEXTURES:
        path = os.path.join(out_dir, name)
        if not os.path.exists(path):
            problems.append(f"{name} missing")
            continue
        hdr, img, size = read_tga(path)
        A = img[..., 3]
        lines.append(f"  {name}  {hdr['w']}x{hdr['h']}  alpha peak {A.max()} mean {A.mean():.1f}  "
                     f"edge rows max {max(A[0].max(), A[-1].max())}")
        if (hdr["w"], hdr["h"]) != (w, h) or A[0].max() or A[-1].max():
            problems.append(f"{name}: bad size / edge rows")
    res = lua_block_in_file()
    if res is None or res[1] is None:
        problems.append("PhoneBuzz.lua: GENERATED timeline block missing")
    elif res[1].group(0) != lua_block():
        problems.append("PhoneBuzz.lua: timeline block out of date (run --update-lua)")
    else:
        lines.append("  PhoneBuzz.lua timeline block matches the patterns")
    return problems, lines


# =============================================================================================
# previews
# =============================================================================================

def write_previews(out_dir, pdir):
    from PIL import Image, ImageDraw
    import soundfile as sf
    os.makedirs(pdir, exist_ok=True)
    for name in ORDER:
        y, _ = sf.read(os.path.join(out_dir, name + ".ogg"), dtype="float64")
        W, Hw, Hs = 1600, 220, 360
        img = Image.new("RGB", (W, Hw + Hs + 240), (16, 16, 20))
        dr = ImageDraw.Draw(img)
        # waveform (min/max per column) + expected group spans
        n = len(y)
        cols = np.array_split(y, W)
        for g0, g1, _a in groups_of(PATTERNS[name]):
            x0, x1 = int(g0 * SR / n * W), max(int(g0 * SR / n * W) + 1, int(g1 * SR / n * W))
            dr.rectangle([x0, 0, x1, 8], fill=(255, 170, 40))
        for x, c in enumerate(cols):
            lo, hi = c.min(), c.max()
            dr.line([x, Hw / 2 - hi * Hw / 2, x, Hw / 2 - lo * Hw / 2], fill=(120, 230, 140))
        # spectrogram 0..6 kHz (46 ms window)
        N, hop = 2048, 256
        win = np.hanning(N)
        frames = [y[i:i + N] * win for i in range(0, n - N, hop)]
        S = 20 * np.log10(np.abs(np.fft.rfft(np.array(frames), axis=1)) + 1e-9)
        fmax = 6000
        kmax = int(fmax / (SR / N))
        S = S[:, :kmax].T[::-1]
        S = np.clip((S - (S.max() - 70)) / 70, 0, 1)
        sp = Image.fromarray((S * 255).astype(np.uint8)).resize((W, Hs), Image.BILINEAR)
        sp = Image.merge("RGB", (sp, sp.point(lambda v: int(v * 0.8)), sp.point(lambda v: int(v * 0.4))))
        img.paste(sp, (0, Hw))
        # zoom: the first 30 ms of the densest group, showing the 4.6 ms pulse train
        g = max(groups_of(PATTERNS[name]), key=lambda g: g[1] - g[0])
        i0 = int((g[0] - 0.002) * SR)
        seg = y[i0:i0 + int(0.030 * SR)]
        z0 = Hw + Hs + 10
        for x in range(W):
            j = int(x / W * len(seg))
            j1 = max(j + 1, int((x + 1) / W * len(seg)))
            c = seg[j:j1]
            dr.line([x, z0 + 110 - c.max() * 110, x, z0 + 110 - c.min() * 110], fill=(140, 200, 255))
        for k in range(7):
            xx = int((0.002 + k * FRAME) / 0.030 * W)
            dr.line([xx, z0, xx, z0 + 220], fill=(90, 60, 30))
        img.save(os.path.join(pdir, name + ".png"))
    for name, build, _s in TEXTURES:
        _h, im, _sz = read_tga(os.path.join(out_dir, name))
        a = im[..., 3:4].astype(np.float64) / 255.0
        vis = (im[..., :3] * a).astype(np.uint8)
        Image.fromarray(vis).resize((im.shape[1] * 4, im.shape[0] * 4), Image.NEAREST) \
            .save(os.path.join(pdir, name.replace(".tga", ".png")))


# =============================================================================================

def main(argv=None):
    ap = argparse.ArgumentParser(description=__doc__.split("\n\n")[0])
    ap.add_argument("--out", default=DEFAULT_OUT, help="output Media directory")
    ap.add_argument("--lua", action="store_true", help="print the generated Lua timeline block")
    ap.add_argument("--update-lua", action="store_true", help="rewrite the block inside PhoneBuzz.lua")
    ap.add_argument("--preview", metavar="DIR", help="write PNG previews into DIR")
    ap.add_argument("--verify-only", action="store_true")
    args = ap.parse_args(argv)

    if args.lua:
        print(lua_block())
        return 0
    if args.update_lua:
        update_lua()

    out = os.path.abspath(args.out)
    os.makedirs(out, exist_ok=True)
    if not args.verify_only:
        for name in ORDER:
            y = snd_buzz(name)
            size = write_ogg(os.path.join(out, name + ".ogg"), y)
            print(f"wrote {name + '.ogg':16s} {len(y) / SR:6.3f}s  {size:9d} bytes")
        for name, build, (w, h) in TEXTURES:
            img = build(w, h)
            size = write_tga(os.path.join(out, name), img)
            print(f"wrote {name:16s} {w}x{h}  {size:9d} bytes")

    problems, lines = verify(out)
    print("verify:")
    for ln in lines:
        print(ln)
    if args.preview:
        write_previews(out, args.preview)
        print(f"previews -> {args.preview}")
    if problems:
        print("PROBLEMS:")
        for p in problems:
            print("  " + p)
        return 1
    print("all phone-buzz assets OK")
    return 0


if __name__ == "__main__":
    sys.exit(main())
