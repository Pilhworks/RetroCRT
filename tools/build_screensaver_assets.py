#!/usr/bin/env python3
"""
RetroCRT screensaver media builder (Screensaver.lua).

Usage:  python build_screensaver_assets.py [--out DIR]      (numpy; TGA rules as in build_assets.py)

All files are white RGB with straight alpha (Screensaver.lua tints them with SetVertexColor),
uncompressed 32-bit, power of two, bottom-left origin (write_tga from build_assets.py).

  ss_star.tga    32x32   ADD    starfield star: flat-topped round core (FWHM ~10.4 texels =
                                STAR_CORE 0.32 of the texture in Screensaver.lua) plus a faint wide
                                bloom, zero at the border. Soft enough to stay steady when drawn
                                small and moving by sub-pixels. Also the dotted-line fallback.
  ss_spark.tga   64x64   ADD    four-point twinkle (long horizontal / vertical rays, short diagonal
                                ones, hot core) for the logo's corner celebration
  ss_disc.tga   256x64   BLEND  flattened disc that sits under the logo lettering, with a thin
                                darker groove ring near the rim (original art)
"""

import argparse
import os
import sys

import numpy as np

HERE = os.path.dirname(os.path.abspath(__file__))
sys.path.insert(0, HERE)
from build_assets import write_tga, read_tga, smoothstep, to_u8  # noqa: E402

DEFAULT_OUT = os.path.normpath(os.path.join(HERE, "..", "Media"))


def ss_grid(w, h, ss):
    """supersampled pixel-centre coordinates in OUTPUT texels (x right, y down)"""
    yy, xx = np.mgrid[0:h * ss, 0:w * ss].astype(np.float64)
    return (xx + 0.5) / ss, (yy + 0.5) / ss


def down(v, w, h, ss):
    return v.reshape(h, ss, w, ss).mean(axis=(1, 3))


def white(alpha):
    h, w = alpha.shape
    out = np.zeros((h, w, 4), np.uint8)
    out[..., :3] = 255
    out[..., 3] = to_u8(np.clip(alpha, 0, 1))
    return out


# ---------------------------------------------------------------------------------------------
def tex_star(S=32, ss=8):
    x, y = ss_grid(S, S, ss)
    r = np.hypot(x - S / 2, y - S / 2)
    sigma = 3.4
    core = np.clip(1.6 * np.exp(-r * r / (2 * sigma * sigma)), 0, 1)          # flat top, soft skirt
    bloom = 0.10 * np.exp(-r * r / (2 * 7.5 * 7.5))
    a = core + bloom * (1 - core)
    a = a * (1 - smoothstep(S / 2 - 3.5, S / 2 - 0.5, r))                      # exactly 0 at the border
    return white(down(a, S, S, ss))


def tex_spark(S=64, ss=6):
    x, y = ss_grid(S, S, ss)
    dx, dy = x - S / 2, y - S / 2
    r = np.hypot(dx, dy)
    half = S / 2 - 1.0

    def ray(along, across, length, width):
        t = np.clip(np.abs(along) / length, 0, 1)
        return np.exp(-(across / width) ** 2) * (1 - t) ** 2.2

    long_rays = np.maximum(ray(dx, dy, half, 1.1), ray(dy, dx, half, 1.1))
    u, v = (dx + dy) / np.sqrt(2), (dx - dy) / np.sqrt(2)
    short_rays = 0.55 * np.maximum(ray(u, v, half * 0.45, 0.9), ray(v, u, half * 0.45, 0.9))
    core = np.clip(1.4 * np.exp(-r * r / (2 * 2.6 * 2.6)), 0, 1)
    glow = 0.22 * np.exp(-r * r / (2 * 8.0 * 8.0))
    a = np.maximum(np.maximum(long_rays, short_rays), np.maximum(core, glow))
    a = a * (1 - smoothstep(half - 2.0, half + 0.5, r))
    return white(down(a, S, S, ss))


def tex_disc(w=256, h=64, ss=6):
    x, y = ss_grid(w, h, ss)
    rx, ry = w / 2 - 2.0, h / 2 - 2.0
    dx, dy = x - w / 2, y - h / 2
    q = np.hypot(dx / rx, dy / ry)                             # 1 on the rim
    gq = np.hypot(dx / (rx * rx), dy / (ry * ry)) / np.maximum(q, 1e-9)
    edge = (1 - q) / np.maximum(gq, 1e-9)                      # ~signed distance to the rim in texels
    fill = np.clip(edge + 0.5, 0, 1)
    ring_q = 0.80                                              # groove ring near the rim
    ring_d = (q - ring_q) / np.maximum(gq, 1e-9)               # ~distance to the groove in texels
    groove = np.exp(-(ring_d / 0.9) ** 2)
    a = fill * (1 - 0.45 * groove)
    return white(down(a, w, h, ss))


TEXTURES = [
    ("ss_star.tga", tex_star, (32, 32)),
    ("ss_spark.tga", tex_spark, (64, 64)),
    ("ss_disc.tga", tex_disc, (256, 64)),
]


def main(argv=None):
    ap = argparse.ArgumentParser(description="build RetroCRT screensaver textures")
    ap.add_argument("--out", default=DEFAULT_OUT)
    args = ap.parse_args(argv)
    os.makedirs(args.out, exist_ok=True)
    bad = 0
    for name, fn, (w, h) in TEXTURES:
        img = fn()
        assert img.shape == (h, w, 4), (name, img.shape)
        path = os.path.join(args.out, name)
        write_tga(path, img)
        hdr, back, _ = read_tga(path)
        ok = hdr["w"] == w and hdr["h"] == h and np.array_equal(back, img)
        bad += 0 if ok else 1
        a = img[..., 3]
        print(f"{'OK ' if ok else 'BAD'}  {name:14s} {w}x{h}  alpha max {a.max()} border max "
              f"{max(a[0].max(), a[-1].max(), a[:, 0].max(), a[:, -1].max())}")
    return 1 if bad else 0


if __name__ == "__main__":
    sys.exit(main())
