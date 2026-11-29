#!/usr/bin/env python3
"""
RetroCRT monitor-case media builder (Monitor.lua): a black late-90s PC CRT seen from the front.

Usage:  python build_monitor_assets.py [--out DIR]      (numpy; TGA rules as in build_assets.py)

Shading: one light from above and in front (L), viewer straight on, satin black plastic
(ambient + Lambert + soft Blinn-Phong). Case / bezel textures are RELATIVE luminance (the flat
front face = FACE); Monitor.lua multiplies them with a vertical vertex-colour gradient, so the
whole case shares one continuous top-to-bottom light falloff across all 9-slice pieces.

Files (straight alpha, power of two, bottom-left origin):
  mon_room.tga    1024x512  BLEND opaque  dark room behind the monitor, mapped onto the whole screen
  mon_case.tga     256x256  BLEND         case front, 9-slice atlas (corner = CASE_C texels): rounded
                                          corners, top edge catching the light, darker underside
  mon_bezel.tga    256x256  BLEND         sloped ring around the tube, 9-slice atlas (corner =
                                          BEZEL_C texels), centre transparent
  mon_stand.tga    128x64   BLEND         stand neck under the chin (shadowed under the case)
  mon_spill.tga    256x256  ADD           light falloff quadrant (picture spill, room halo); corner at
                                          the bottom-right texel, last row/column = edge strips
  mon_grain.tga    256x256  ADD           static grain, 1 texel = 1 physical pixel
"""

import argparse
import math
import os
import sys

import numpy as np

HERE = os.path.dirname(os.path.abspath(__file__))
sys.path.insert(0, HERE)
from build_assets import write_tga, read_tga, smoothstep, grid, sd_rrect  # noqa: E402

DEFAULT_OUT = os.path.normpath(os.path.join(HERE, "..", "Media"))

# 9-slice atlas geometry (texels) - Monitor.lua mirrors these numbers
CASE_N, CASE_R, CASE_F, CASE_C = 256, 64, 12, 72          # radius, edge fillet, slice corner
BEZEL_N, BEZEL_B, BEZEL_RI, BEZEL_C = 256, 40, 36, 80     # ring width, inner radius, slice corner
FACE = 0.40                                               # texture value of the flat front face

LIGHT = np.array([0.0, -0.75, 0.66]); LIGHT /= np.linalg.norm(LIGHT)   # x right, y DOWN, z to viewer
HALF = LIGHT + np.array([0.0, 0.0, 1.0]); HALF /= np.linalg.norm(HALF)


def shade(nx, ny, nz, amb=0.18, kd=0.62, ks=0.55, p=26.0):
    ndl = np.clip(nx * LIGHT[0] + ny * LIGHT[1] + nz * LIGHT[2], 0, 1)
    ndh = np.clip(nx * HALF[0] + ny * HALF[1] + nz * HALF[2], 0, 1)
    return amb + kd * ndl + ks * ndh ** p


FACE_RAD = float(shade(np.array(0.0), np.array(0.0), np.array(1.0)))


def rel(rad):
    """radiance -> texture value with the flat face at FACE"""
    return rad * (FACE / FACE_RAD)


def u8(x, rng=None):
    v = np.asarray(x, dtype=np.float64) * 255.0
    if rng is not None:
        v = v + (rng.random(v.shape) - rng.random(v.shape))
    return np.clip(np.floor(v + 0.5), 0, 255).astype(np.uint8)


def pack(lum, a, tint=(1.0, 1.0, 1.0), rng=None):
    h, w = a.shape
    out = np.zeros((h, w, 4), np.uint8)
    rgb = np.clip(lum[..., None] * np.asarray(tint)[None, None, :], 0, 1)
    out[..., :3] = u8(rgb, rng)
    out[..., 3] = u8(a)
    return out


class SS:
    """supersampled grid: coordinates in output texels (x right, y down)"""
    def __init__(self, w, h, ss=6):
        self.w, self.h, self.ss = w, h, ss
        yy, xx = np.mgrid[0:h * ss, 0:w * ss].astype(np.float64)
        self.x, self.y = (xx + 0.5) / ss, (yy + 0.5) / ss

    def down(self, v):
        s = self.ss
        return v.reshape(self.h, s, self.w, s).mean(axis=(1, 3))


def sdf_grad(d, x, y):
    gy, gx = np.gradient(d)
    n = np.hypot(gx, gy) + 1e-12
    return gx / n, gy / n


# ---------------------------------------------------------------------------------------------
def tex_case():
    N, R, F = CASE_N, CASE_R, CASE_F
    g = SS(N, N)
    d = sd_rrect(g.x, g.y, N / 2, N / 2, N / 2 - 0.5, N / 2 - 0.5, R)       # <0 inside
    gx, gy = sdf_grad(d, g.x, g.y)                                         # outward
    t = np.clip(1.0 + d / F, 0.0, 1.0)                                     # 0 on the face .. 1 at silhouette
    th = t * (math.pi / 2) * 0.97
    nx, ny, nz = gx * np.sin(th), gy * np.sin(th), np.cos(th)
    lum = rel(shade(nx, ny, nz))
    lum = lum * (1.0 - 0.55 * smoothstep(0.80, 1.0, t))                    # edge-on side panels
    cover = np.clip(-d + 0.5, 0, 1)                                        # antialiased silhouette
    a = g.down(cover)
    lum = g.down(lum * cover) / np.maximum(a, 1e-6)
    lum = np.where(a > 1e-6, lum, FACE)
    return pack(lum, a, (0.97, 0.98, 1.02))


def tex_bezel():
    N, B, RI, C = BEZEL_N, BEZEL_B, BEZEL_RI, BEZEL_C
    RO = RI + B
    g = SS(N, N)
    dO = sd_rrect(g.x, g.y, N / 2, N / 2, N / 2 - 0.5, N / 2 - 0.5, RO)    # outer boundary (face edge)
    dI = sd_rrect(g.x, g.y, N / 2, N / 2, N / 2 - 0.5 - B, N / 2 - 0.5 - B, RI)
    ix, iy = sdf_grad(dO, g.x, g.y)
    ix, iy = -ix, -iy                                                      # inward
    q = np.clip(-dO / B, 0, 1)                                             # 0 at the face .. 1 at the glass
    phi = math.radians(48.0)
    # rounded outer rim: the normal swings from the face to the slope over the first 14%
    s = smoothstep(0.0, 0.14, q)
    nx, ny, nz = ix * math.sin(phi) * s, iy * math.sin(phi) * s, 1.0 - (1.0 - math.cos(phi)) * s
    nn = np.sqrt(nx * nx + ny * ny + nz * nz)
    nx, ny, nz = nx / nn, ny / nn, nz / nn
    lum = rel(shade(nx, ny, nz, ks=0.45))
    ao = 1.0 - 0.45 * smoothstep(0.55, 1.0, q)                             # occlusion toward the glass
    lum = lum * ao
    lum = lum * (0.08 + 0.92 * smoothstep(0.3, 2.4, dI))                   # dark lip right at the glass
    cover = np.clip(-dO + 0.5, 0, 1) * np.clip(dI + 0.5, 0, 1)
    a = g.down(cover)
    lum = g.down(lum * cover) / np.maximum(a, 1e-6)
    lum = np.where(a > 1e-6, lum, FACE)
    return pack(lum, a, (0.97, 0.98, 1.02))


def tex_stand(w=128, h=64):
    g = SS(w, h)
    yv = g.y / h
    half = (0.40 + 0.10 * yv) * w                                          # narrow under the chin, flaring
    xr = (g.x - w / 2) / half
    inside = np.clip((1.0 - np.abs(xr)) * half * 1.0 + 0.5, 0, 1)
    nx = np.clip(xr, -1, 1) * 0.85
    nz = np.sqrt(np.clip(1 - nx * nx, 0, 1))
    lum = rel(shade(nx, np.zeros_like(nx), nz, ks=0.3))
    lum = lum * (0.55 + 0.45 * smoothstep(0.0, 0.70, yv))                  # shadow under the case
    a = g.down(inside)
    lum = g.down(lum * inside) / np.maximum(a, 1e-6)
    lum = np.where(a > 1e-6, lum, FACE)
    return pack(lum, a, (0.97, 0.98, 1.02))


def tex_room(w=1024, h=512):
    rng = np.random.default_rng(7701)
    x, y = grid(w, h)
    sx, sy = x / w, y / h
    base = np.array([0.018, 0.019, 0.022])
    lift = np.exp(-0.5 * (((sx - 0.5) / 0.36) ** 2 + ((sy - 0.40) / 0.42) ** 2))   # wall lit by the screen
    ex, ey = (sx - 0.5) * 2, (sy - 0.5) * 2
    vig = np.clip(1.0 - 0.60 * (ex * ex * 0.8 + ey * ey) ** 1.2, 0.25, 1.0)
    rgb = (base[None, None, :] + lift[..., None] * np.array([0.012, 0.013, 0.017])) * vig[..., None]
    out = np.zeros((h, w, 4), np.uint8)
    out[..., :3] = u8(rgb, rng)
    out[..., 3] = 255
    return out


def spill_h(t):
    t = np.clip(t, 0.0, 1.0)
    v = 0.50 * np.exp(-t / 0.06) + 0.32 * np.exp(-t / 0.20) + 0.18 * np.exp(-t / 0.45)
    return v * (1.0 - smoothstep(0.70, 1.0, t))


def tex_spill(S=256):
    rng = np.random.default_rng(7702)
    x, y = grid(S, S)
    a = spill_h((S - x) / S) * spill_h((S - y) / S) / float(spill_h(np.array(0.0))) ** 2
    out = np.zeros((S, S, 4), np.uint8)
    out[..., :3] = 255
    out[..., 3] = u8(np.clip(a, 0, 1), rng)
    return out


def tex_grain(S=256):
    rng = np.random.default_rng(7703)
    n = rng.random((S, S))
    blur = n.copy()
    for ax in (0, 1):
        acc = np.zeros_like(blur)
        for dd in range(-2, 3):
            acc += np.roll(blur, dd, axis=ax)
        blur = acc / 5.0
    hp = n - blur
    hp = (hp - hp.min()) / (hp.max() - hp.min())
    out = np.zeros((S, S, 4), np.uint8)
    out[..., :3] = 255
    out[..., 3] = u8(np.clip((hp - 0.35) / 0.65, 0, 1) ** 1.3)
    return out


TEXTURES = [
    ("mon_room.tga", tex_room, (1024, 512)),
    ("mon_case.tga", tex_case, (256, 256)),
    ("mon_bezel.tga", tex_bezel, (256, 256)),
    ("mon_stand.tga", tex_stand, (128, 64)),
    ("mon_spill.tga", tex_spill, (256, 256)),
    ("mon_grain.tga", tex_grain, (256, 256)),
]


def main(argv=None):
    ap = argparse.ArgumentParser(description="build RetroCRT monitor-case textures")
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
        print(f"{'OK ' if ok else 'BAD'}  {name:16s} {w}x{h}")
    print(f"face texture value {FACE}, face radiance {FACE_RAD:.3f}")
    return 1 if bad else 0


if __name__ == "__main__":
    sys.exit(main())
