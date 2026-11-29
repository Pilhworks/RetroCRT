#!/usr/bin/env python3
"""
RetroCRT media builder (owner: Agent A).

Generates every texture (.tga) and sound (.ogg) listed in tools/SPEC.md ("Media contract")
into ../Media, then re-reads and verifies all of them.

Deterministic: every random source uses a fixed seed, so re-running gives identical TGAs and
identical audio (the OGG container's stream serial number may differ, the decoded audio does not).

Usage (any Python 3.9+ with numpy + soundfile; Pillow only for --preview):
    python build_assets.py                    # build into ../Media and verify
    python build_assets.py --out DIR          # build somewhere else
    python build_assets.py --preview DIR      # also write PNG previews (alpha over checker / black)
    python build_assets.py --only tex|snd     # build just one half
    python build_assets.py --verify-only      # just re-check what is in the output dir

Texture format rules (WoW is picky):
  * TGA image type 2 (uncompressed true-color), 32 bpp BGRA, no color map, no image ID,
    descriptor 0x08 (8 alpha bits, BOTTOM-LEFT origin -> rows are written bottom-to-top).
  * Every dimension is a power of two.
  * Images are designed "as displayed" (row 0 = top) and flipped on write.
  * Straight (non-premultiplied) alpha.  Textures meant for ADD blending keep bright color and
    put the shape in alpha (the game adds color * alpha); transparent texels get their color
    bled in from neighbours so bilinear filtering never produces dark fringes.
"""

import argparse
import math
import os
import struct
import sys

import numpy as np

HERE = os.path.dirname(os.path.abspath(__file__))
DEFAULT_OUT = os.path.normpath(os.path.join(HERE, "..", "Media"))

SR = 44100                       # audio sample rate
PEAK = 10 ** (-3.0 / 20.0)       # -3 dBFS peak target
TAU = 2.0 * math.pi


# =============================================================================================
# generic helpers
# =============================================================================================

def smoothstep(e0, e1, x):
    t = np.clip((np.asarray(x, dtype=np.float64) - e0) / (e1 - e0), 0.0, 1.0)
    return t * t * (3.0 - 2.0 * t)


def is_pow2(n):
    return n > 0 and (n & (n - 1)) == 0


def grid(w, h):
    """Pixel-centre coordinates in pixels (x right, y DOWN = displayed orientation)."""
    y, x = np.mgrid[0:h, 0:w].astype(np.float64)
    return x + 0.5, y + 0.5


def to_u8(x, rng=None, lsb=1.0):
    """float 0..1 -> uint8 with optional TPDF dither (never dithers exact zeros)."""
    v = np.asarray(x, dtype=np.float64) * 255.0
    if rng is not None:
        d = (rng.random(v.shape) - rng.random(v.shape)) * lsb
        v = np.where(v > 0.75, v + d, v)
    return np.clip(np.floor(v + 0.5), 0, 255).astype(np.uint8)


def rgba_u8(rgb, alpha, rng=None, dither_alpha=False):
    h, w = alpha.shape
    out = np.zeros((h, w, 4), np.uint8)
    out[..., :3] = to_u8(np.broadcast_to(rgb, (h, w, 3)))
    out[..., 3] = to_u8(alpha, rng if dither_alpha else None)
    return out


def additive_rgba(C, window=None, hue_eps=1e-4):
    """C: desired additive contribution (premultiplied RGB >= 0), shape (h, w, 3).
    Returns straight (rgb, alpha) with rgb*alpha == C*window: alpha carries the shape, rgb stays
    bright (max channel 1).  Hue is taken from the un-windowed C so it is defined everywhere."""
    m = C.max(axis=-1)
    rgb = (C + hue_eps) / (m[..., None] + hue_eps)
    a = m if window is None else m * window
    return np.clip(rgb, 0, 1), np.clip(a, 0, 1)


def bleed_rgb(rgb, a, iters=12):
    """Fill the color of fully transparent texels from their neighbours (straight-alpha safety)."""
    rgb = rgb.copy()
    known = a > (0.5 / 255.0)
    if known.all() or not known.any():
        return rgb
    acc = rgb * known[..., None]
    wts = known.astype(np.float64)
    for _ in range(iters):
        s_acc = np.zeros_like(acc)
        s_w = np.zeros_like(wts)
        for dy in (-1, 0, 1):
            for dx in (-1, 0, 1):
                s_acc += np.roll(np.roll(acc, dy, 0), dx, 1)
                s_w += np.roll(np.roll(wts, dy, 0), dx, 1)
        newly = (~known) & (s_w > 0)
        acc[newly] = s_acc[newly] / s_w[newly][:, None]
        wts[newly] = 1.0
        known = known | newly
        if known.all():
            break
    rgb[~(a > (0.5 / 255.0))] = acc[~(a > (0.5 / 255.0))]
    if not known.all():
        rgb[~known] = rgb[known].mean(axis=0)
    return rgb


# =============================================================================================
# TGA I/O
# =============================================================================================

TGA_HEADER = "<BBBHHBHHHHBB"   # 18 bytes


def write_tga(path, img):
    """img: uint8 (h, w, 4) RGBA, row 0 = TOP as displayed, straight alpha."""
    h, w, c = img.shape
    assert c == 4 and img.dtype == np.uint8, "need uint8 RGBA"
    if not (is_pow2(w) and is_pow2(h)):
        raise ValueError(f"{path}: {w}x{h} is not power-of-two")
    header = struct.pack(TGA_HEADER,
                         0,        # ID length
                         0,        # color-map type: none
                         2,        # image type: uncompressed true-color
                         0, 0, 0,  # color-map spec (first index, length, entry size)
                         0, 0,     # x / y origin
                         w, h,
                         32,       # bits per pixel
                         0x08)     # descriptor: 8 alpha bits, bottom-left origin
    body = np.ascontiguousarray(img[::-1, :, [2, 1, 0, 3]]).tobytes()   # bottom row first, BGRA
    with open(path, "wb") as f:
        f.write(header)
        f.write(body)
    return len(header) + len(body)


def read_tga(path):
    """Independent reader. Returns (header dict, RGBA uint8 in displayed orientation, file size)."""
    with open(path, "rb") as f:
        data = f.read()
    (idlen, cmtype, itype, cmfirst, cmlen, cmbits, xo, yo, w, h, bpp, desc) = \
        struct.unpack_from(TGA_HEADER, data, 0)
    hdr = dict(idlen=idlen, cmtype=cmtype, itype=itype, cmfirst=cmfirst, cmlen=cmlen,
               cmbits=cmbits, xo=xo, yo=yo, w=w, h=h, bpp=bpp, desc=desc)
    if itype != 2 or bpp != 32:
        raise ValueError(f"{path}: unsupported TGA type {itype}/{bpp}bpp")
    off = 18 + idlen + (cmlen * ((cmbits + 7) // 8) if cmtype else 0)
    px = np.frombuffer(data, np.uint8, count=w * h * 4, offset=off).reshape(h, w, 4)
    rgba = px[:, :, [2, 1, 0, 3]]
    if not (desc & 0x20):      # bottom-left origin: first stored row is the bottom row
        rgba = rgba[::-1]
    if desc & 0x10:            # right-to-left
        rgba = rgba[:, ::-1]
    return hdr, np.ascontiguousarray(rgba), len(data)


# =============================================================================================
# supersampled vector canvas (buttons, icon)
# =============================================================================================

class Canvas:
    """Premultiplied RGBA canvas rendered at `ss`x supersampling; coordinates are in OUTPUT pixels
    (x right, y down).  Shapes are signed-distance fields (negative inside)."""

    def __init__(self, w, h, ss=8):
        self.w, self.h, self.ss = w, h, ss
        H, W = h * ss, w * ss
        yy, xx = np.mgrid[0:H, 0:W].astype(np.float64)
        self.x = (xx + 0.5) / ss
        self.y = (yy + 0.5) / ss
        self.pix = 1.0 / ss
        self.rgb = np.zeros((H, W, 3))
        self.a = np.zeros((H, W))

    def cover(self, d):
        return np.clip(0.5 - d / self.pix, 0.0, 1.0)

    def normal(self, d):
        gy, gx = np.gradient(d)
        n = np.hypot(gx, gy) + 1e-12
        return gx / n, gy / n

    def over(self, rgb, alpha):
        rgb = np.broadcast_to(np.asarray(rgb, dtype=np.float64), self.rgb.shape)
        al = alpha[..., None]
        self.rgb = rgb * al + self.rgb * (1.0 - al)
        self.a = alpha + self.a * (1.0 - alpha)

    def resolve(self):
        s = self.ss
        H, W = self.h, self.w
        prgb = self.rgb.reshape(H, s, W, s, 3).mean(axis=(1, 3))
        a = self.a.reshape(H, s, W, s).mean(axis=(1, 3))
        rgb = np.where(a[..., None] > 1e-6, prgb / np.maximum(a, 1e-6)[..., None], 0.0)
        rgb = bleed_rgb(np.clip(rgb, 0, 1), a)
        return rgba_u8(rgb, np.clip(a, 0, 1))


def sd_circle(x, y, cx, cy, r):
    return np.hypot(x - cx, y - cy) - r


def sd_rrect(x, y, cx, cy, hw, hh, r):
    qx = np.abs(x - cx) - (hw - r)
    qy = np.abs(y - cy) - (hh - r)
    return (np.hypot(np.maximum(qx, 0), np.maximum(qy, 0))
            + np.minimum(np.maximum(qx, qy), 0) - r)


def sd_capsule(x, y, ax, ay, bx, by, r):
    px, py = x - ax, y - ay
    vx, vy = bx - ax, by - ay
    t = np.clip((px * vx + py * vy) / (vx * vx + vy * vy), 0, 1)
    return np.hypot(px - vx * t, py - vy * t) - r


LIGHT = np.array([-1.0, -1.0]) / math.sqrt(2.0)   # light from the top-left (y down)


def lit(cv, d):
    """n . L for the outward normal of SDF d: +1 on edges facing the top-left light."""
    nx, ny = cv.normal(d)
    return nx * LIGHT[0] + ny * LIGHT[1]


# =============================================================================================
# textures
# =============================================================================================

# Scanline darkness per row, top row of each period first.  Mostly-lit periods with one thin dark
# gap (in-game feedback: the earlier gaussian profiles [0,255,255] / [0,128,255,128] left far too
# much of the picture dark).  Row 0 of every period is lit, the darkest row is 255.
SCAN_PROFILES = {
    2: (0, 255),
    3: (0, 0, 255),
    4: (0, 0, 96, 255),
}


def tex_scan(period, w=8, h=4096):
    """Scanlines: black RGB, alpha = SCAN_PROFILES[period] repeated from the top row down."""
    prof = np.array(SCAN_PROFILES[period], dtype=np.uint8)
    img = np.zeros((h, w, 4), np.uint8)
    img[..., 3] = prof[np.arange(h) % period][:, None]
    return img


# ---------------------------------------------------------------------------------------------
# CRT realism pass (Agent F).  Numbers behind the designs below:
#  * The reference monitor (Samsung SyncMaster 793s, 17" shadow-mask/dot-trio tube) has a
#    0.23 mm horizontal dot pitch -> ~1400 triads across the ~32 cm picture, i.e. about one
#    triad per pixel of a 1440p panel.  At viewing distance the mask is a faint colour grain,
#    never a visible pattern, so the masks stay weak and as fine as the pixel grid allows.
#  * At 1024x768 on that tube a scan line is ~0.31 mm tall while the beam spot (estimate) is ~0.3-0.5 mm and
#    grows with beam current: bright areas show no gaps at all, dark areas show thin lines.
#    MOD/BLEND overlays cannot see the picture, so that is split into a weak multiplicative gap
#    (scanN.tga, BLEND) plus an ADD "raster" glow (rasterN.tga) that only lights the beam rows:
#    added light saturates in bright areas (no visible lines) and draws faint lines on black.
#  * Faceplate halation (light trapped in the ~10 mm glass, halo ~3.5x the glass thickness) and
#    room light on the glass lift the black level; the low-frequency average of that is a soft,
#    centre-weighted haze (haze.tga, ADD).
#  * Luminance uniformity of 90s monitor tubes (estimate): ~88-92% at the edge centres, ~75-80% in the
#    corners, plus a thin darker rim where the raster meets the edge of the phosphor screen.
# ---------------------------------------------------------------------------------------------

# MOD masks: active phosphor 255, inactive phosphors k*255 per strength level.  Mean light kept
# at white = (1 + 2k) / 3: lo 93%, med 87%, hi 79% (slot mask a little less, see tex_slot).
MASK_K = {"lo": 0.92, "med": 0.82, "hi": 0.70}


def _mask_rgba(chan, k, row_factor=None):
    """chan: int array (h, w) with the lit phosphor (0=R, 1=G, 2=B) of every texel."""
    h, w = chan.shape
    f = np.full((h, w, 3), float(k))
    for c in range(3):
        f[..., c][chan == c] = 1.0
    if row_factor is not None:
        f = f * row_factor[..., None]
    img = np.zeros((h, w, 4), np.uint8)
    img[..., :3] = to_u8(f)
    img[..., 3] = 255
    return img


def tex_mask(k, w=4096, h=8):
    """Aperture grille (Trinitron / Diamondtron) for MOD: 1-px R,G,B stripes, 3-px period."""
    x = np.broadcast_to(np.arange(w)[None, :], (h, w))
    return _mask_rgba(x % 3, k)


def tex_shadow(k, w=4096, h=8):
    """Delta shadow mask (dot trio, e.g. Samsung SyncMaster 793s) for MOD: 2x2-px phosphor dots,
    R,G,B in a 6-px period; every other dot row (2 px tall) is offset by half a period, so the
    dots form the staggered triangle pattern of a real shadow mask.  Vertical period 4 rows."""
    y, x = np.mgrid[0:h, 0:w]
    xs = x + 3 * ((y // 2) % 2)
    return _mask_rgba((xs % 6) // 2, k)


def tex_slot(k, w=4096, h=8):
    """Slot mask for MOD: 1-px R,G,B stripes broken into 3-row slots by a 1-row bridge;
    neighbouring triads are offset by 2 rows (brick pattern).  Vertical period 4 rows."""
    y, x = np.mgrid[0:h, 0:w]
    triad = (x // 3) % 2
    bridge = ((y + 2 * triad) % 4) == 3
    rows = np.where(bridge, 0.5 + 0.5 * k, 1.0)
    return _mask_rgba(x % 3, k, rows)


# ADD raster: lit beam rows of the scanline period; gap rows keep RASTER_GAP of the glow.
RASTER_GAP = 0.15


def tex_raster(period, w=8, h=4096):
    """White; alpha = beam rows of SCAN_PROFILES[period] (lit row 255, darkest gap RASTER_GAP)."""
    prof = np.array(SCAN_PROFILES[period], dtype=np.float64) / 255.0
    lit = 1.0 - (1.0 - RASTER_GAP) * prof
    a = np.repeat(lit[np.arange(h) % period][:, None], w, axis=1)
    return rgba_u8(np.ones(3), a)


def tex_haze(S=256):
    """White; soft centre-weighted glow for ADD (faceplate halation + room light on the glass):
    alpha 255 in the centre, ~68% at the edge centres, ~45% in the corners.  Stretched."""
    x, y = grid(S, S)
    u = x / S * 2.0 - 1.0
    v = y / S * 2.0 - 1.0
    rn = np.hypot(u, v) / math.sqrt(2.0)                 # 0 centre .. 1 corner
    a = 1.0 - 0.55 * rn ** 1.6
    rng = np.random.default_rng(0x48415A)
    return rgba_u8(np.ones(3), np.clip(a, 0, 1), rng=rng, dither_alpha=True)


def tex_vignette(S=512, aspect=4.0 / 3.0):
    """Tube luminance falloff for BLEND (black, alpha = darkening), stretched to the picture.
    At alpha 1: smooth radial falloff reaching 0.55 in the corners (0.26 at the edge centres)
    -> with the default strength 0.40 that is ~78% corner / ~90% edge brightness like a real
    tube; plus a thin rim (last ~2.5% of the picture height) where the raster meets the edge."""
    x, y = grid(S, S)
    u = x / S * 2.0 - 1.0
    v = y / S * 2.0 - 1.0
    rn = np.hypot(u, v) / math.sqrt(2.0)                 # 0 centre .. 1 corner
    tube = 0.55 * rn ** 2.2
    X = np.abs(u) * aspect                               # half-height units
    Y = np.abs(v)
    e = -sd_rrect(X, Y, 0.0, 0.0, aspect, 1.0, 0.30)     # inside distance from the picture edge
    rim = (1.0 - smoothstep(0.0, 0.05, e)) ** 2
    a = 1.0 - (1.0 - tube) * (1.0 - 0.9 * rim)
    rng = np.random.default_rng(0x56494E)
    return rgba_u8(np.zeros(3), np.clip(a, 0, 1), rng=rng, dither_alpha=True)


def tex_corner(S=256):
    """TOP-LEFT corner piece: opaque black outside a quarter circle of radius S centred at the
    image's bottom-right corner; 2px antialiased edge; soft inner shadow (~8% of radius) that
    fades out toward the piece's right/bottom borders so it joins the picture seamlessly."""
    x, y = grid(S, S)
    R = float(S)
    dist = np.hypot(x - S, y - S)
    outside = smoothstep(R - 1.0, R + 1.0, dist)              # 2px AA edge
    depth = np.clip(R - dist, 0.0, None)                       # px inside the curve
    sh_w = 0.08 * R
    shadow = 0.62 * (1.0 - smoothstep(0.0, sh_w, depth)) ** 1.6
    seam = smoothstep(0.0, 0.30, np.minimum(S - x, S - y) / S)
    a = outside + (1.0 - outside) * shadow * seam
    return rgba_u8(np.zeros(3), np.clip(a, 0, 1))


def tex_glare(S=512):
    """White; soft curved diagonal glass reflection (upper-left), alpha peak 255, zero at borders."""
    x, y = grid(S, S)
    x /= S
    y /= S
    # main reflection: a soft arc that follows the curvature of the glass
    cx, cy, R = 1.20, 1.24, 1.00
    r = np.hypot(x - cx, y - cy)
    ang = np.arctan2(y - cy, x - cx)
    dang = (ang - math.radians(-134.0) + math.pi) % TAU - math.pi
    wid = np.where(r < R, 0.080, 0.036)                      # soft inside, crisper outer edge
    arc = np.exp(-0.5 * ((r - R) / wid) ** 2) * np.exp(-0.5 * (dang / math.radians(14.5)) ** 2)
    # thin secondary streak
    R2 = 0.82
    arc2 = 0.30 * np.exp(-0.5 * ((r - R2) / 0.015) ** 2) * \
        np.exp(-0.5 * ((dang + math.radians(2.0)) / math.radians(10.0)) ** 2)
    # broad haze
    haze = 0.20 * np.exp(-0.5 * (((x - 0.40) / 0.17) ** 2 + ((y - 0.37) / 0.15) ** 2))
    a = 1.0 - (1.0 - arc) * (1.0 - arc2) * (1.0 - haze)
    se = ((np.abs(x - 0.5) / 0.5) ** 6 + (np.abs(y - 0.5) / 0.5) ** 6) ** (1.0 / 6.0)
    win = 1.0 - smoothstep(0.72, 0.97, se)                 # rounded window, no box edges
    a = a * win
    a = a / a.max()
    rng = np.random.default_rng(0x474C52)
    return rgba_u8(np.ones(3), a, rng=rng, dither_alpha=True)


def tex_noise(S=256):
    """White RGB; per-pixel random alpha, mostly dim (u^2.5) with occasional bright specks.
    Independent per texel, so it tiles with REPEAT wrapping."""
    rng = np.random.default_rng(0x4E4F4953)
    a = rng.random((S, S)) ** 2.5
    specks = rng.random((S, S)) < 0.0045
    a = np.where(specks, np.maximum(a, 0.72 + 0.28 * rng.random((S, S))), a)
    return rgba_u8(np.ones(3), a)


def tex_roll(w=8, h=256):
    """White; alpha = soft gaussian band centred vertically, exactly 0 at both ends."""
    y = (np.arange(h) + 0.5) / h - 0.5
    g = np.exp(-0.5 * (y / 0.17) ** 2)
    g0 = math.exp(-0.5 * (0.5 / 0.17) ** 2)
    g = np.clip((g - g0) / (1 - g0), 0, 1)
    a = np.repeat(g[:, None], w, axis=1)
    return rgba_u8(np.ones(3), a)


def tex_beam(w=512, h=64):
    """Horizontal glowing line: white core, blue-white halo, tapered ends; for ADD."""
    x, y = grid(w, h)
    xn = x / w
    dy = y - h / 2.0
    taper = smoothstep(0.0, 0.24, xn) * smoothstep(0.0, 0.24, 1.0 - xn)
    core_sig = 1.3 + 1.1 * taper
    core = np.exp(-0.5 * (dy / core_sig) ** 2) * (0.12 + 0.88 * taper) * 1.25
    halo = np.exp(-0.5 * (dy / 6.5) ** 2) * 0.55 * taper
    outer = np.exp(-0.5 * (dy / 14.0) ** 2) * 0.20 * taper ** 0.8
    C = (core[..., None] * np.array([1.0, 1.0, 1.0]) +
         halo[..., None] * np.array([0.62, 0.80, 1.0]) +
         outer[..., None] * np.array([0.38, 0.58, 1.0]))
    win = (1.0 - smoothstep(h / 2.0 - 12.0, h / 2.0 - 0.5, np.abs(dy))) * \
        smoothstep(0.0, 0.05, xn) * smoothstep(0.0, 0.05, 1.0 - xn)
    rgb, a = additive_rgba(C, win)
    return rgba_u8(rgb, a)


def tex_dot(S=128):
    """Radial glow: white core, blue-white halo; zero at the borders; for ADD."""
    x, y = grid(S, S)
    r = np.hypot(x - S / 2.0, y - S / 2.0)
    core = np.exp(-0.5 * (r / 4.0) ** 2) * 1.3
    halo = np.exp(-r / 11.0) * 0.55
    outer = np.exp(-0.5 * (r / 26.0) ** 2) * 0.16
    C = (core[..., None] * np.array([1.0, 1.0, 1.0]) +
         halo[..., None] * np.array([0.66, 0.82, 1.0]) +
         outer[..., None] * np.array([0.40, 0.60, 1.0]))
    win = 1.0 - smoothstep(S / 2.0 - 20.0, S / 2.0 - 0.5, r)
    rgb, a = additive_rgba(C, win)
    return rgba_u8(rgb, a)


def tex_degauss(S=512):
    """Overlapping soft rainbow blobs/rings (magenta, green, cyan, yellow, blue), domain-warped
    so they look magnetic/organic; zero at the borders; for ADD."""
    x, y = grid(S, S)
    x /= S
    y /= S
    xw = x + 0.035 * np.sin(TAU * (1.7 * y + 0.13)) + 0.018 * np.sin(TAU * (3.1 * x + 2.3 * y + 0.4))
    yw = y + 0.035 * np.sin(TAU * (1.3 * x + 0.71)) + 0.018 * np.sin(TAU * (2.7 * y - 1.9 * x + 0.2))
    MAG, GRN, CYN, YEL, BLU = ((1.0, 0.22, 0.95), (0.25, 1.0, 0.32), (0.18, 0.92, 1.0),
                               (1.0, 0.90, 0.18), (0.30, 0.38, 1.0))
    elems = [  # kind, cx, cy, radius, width, color, amp
        ("ring", 0.37, 0.41, 0.25, 0.050, MAG, 0.95),
        ("blob", 0.64, 0.33, 0.13, 0.0, GRN, 0.80),
        ("ring", 0.61, 0.62, 0.19, 0.042, CYN, 0.90),
        ("blob", 0.30, 0.70, 0.12, 0.0, YEL, 0.75),
        ("ring", 0.50, 0.50, 0.37, 0.055, BLU, 0.85),
        ("blob", 0.76, 0.75, 0.10, 0.0, MAG, 0.60),
        ("ring", 0.24, 0.25, 0.11, 0.032, GRN, 0.65),
        ("blob", 0.49, 0.50, 0.09, 0.0, CYN, 0.45),
        ("ring", 0.70, 0.24, 0.08, 0.025, YEL, 0.55),
        ("ring", 0.47, 0.48, 0.52, 0.045, MAG, 0.45),
    ]
    C = np.zeros((S, S, 3))
    k = 0.86                                   # pull everything toward the centre
    for kind, cx, cy, rad, wid, col, amp in elems:
        cx, cy, rad, wid = 0.5 + (cx - 0.5) * k, 0.5 + (cy - 0.5) * k, rad * k, wid * k
        d = np.hypot(xw - cx, yw - cy)
        if kind == "ring":
            sh = np.exp(-0.5 * ((d - rad) / wid) ** 2)
        else:
            sh = np.exp(-0.5 * (d / rad) ** 2)
        C += sh[..., None] * np.array(col) * amp
    C /= C.max()
    rc = np.hypot(xw - 0.5, yw - 0.5)             # warped radial window: soft, round, wobbly
    win = (1.0 - smoothstep(0.30, 0.47, rc)) * (1.0 - smoothstep(0.44, 0.5, np.hypot(x - 0.5, y - 0.5)))
    rgb, a = additive_rgba(C, win)
    a = np.clip(a * 1.08, 0, 1)
    return rgba_u8(rgb, a)


def _bezel_button(cv, d_outer, d_face, d_symbols=()):
    """Shared look: recessed ring in the bezel + convex charcoal face (+ optional symbol)."""
    # recess ring: inset, so the bottom-right lip catches the light
    L = lit(cv, d_outer)
    ring_col = (0.085 - 0.050 * L)[..., None] * np.array([1.0, 1.0, 1.03])
    cv.over(ring_col, cv.cover(d_outer))
    # face: charcoal, lighter toward the top-left, convex bevel rim
    nL = lit(cv, d_face)
    depth = -d_face
    bevel = 1.0 - smoothstep(0.0, 3.2, depth)
    gx = (cv.x - cv.w / 2.0) / (cv.w / 2.0)
    gy = (cv.y - cv.h / 2.0) / (cv.h / 2.0)
    grad = gx * LIGHT[0] + gy * LIGHT[1]                # +1 toward the top-left
    base = 0.170 + 0.040 * grad
    face = base + 0.11 * nL * bevel
    face = face + 0.035 * np.exp(-0.5 * (((cv.x - cv.w * 0.36) / (cv.w * 0.16)) ** 2 +
                                         ((cv.y - cv.h * 0.30) / (cv.h * 0.14)) ** 2))
    cv.over(np.clip(face, 0, 1)[..., None] * np.array([1.0, 1.0, 1.04]), cv.cover(d_face))
    for d_sym, col in d_symbols:
        # engraved look: dark shadow below-right, then the light symbol
        cv.over(np.array([0.0, 0.0, 0.0]), 0.55 * cv.cover(d_sym(0.7, 0.8)))
        cv.over(np.array(col), cv.cover(d_sym(0.0, 0.0)))


def tex_btn_power(S=64):
    cv = Canvas(S, S, ss=8)
    c = S / 2.0
    d_outer = sd_circle(cv.x, cv.y, c, c, 30.5)
    d_face = sd_circle(cv.x, cv.y, c, c, 26.6)

    def power_symbol(ox, oy):
        X, Y = cv.x - ox, cv.y - oy
        acx, acy, r_s, hw = c, c + 1.6, 10.6, 1.95
        rr = np.hypot(X - acx, Y - acy)
        ang = np.arctan2(X - acx, -(Y - acy))       # 0 = straight up, +/- = right/left
        gap = math.radians(42.0)
        ring = np.abs(rr - r_s) - hw
        ex, ey = math.sin(gap) * r_s, -math.cos(gap) * r_s
        cap = np.minimum(np.hypot(X - (acx + ex), Y - (acy + ey)),
                         np.hypot(X - (acx - ex), Y - (acy + ey))) - hw
        arc = np.where(np.abs(ang) < gap, cap, ring)
        bar = sd_capsule(X, Y, c, acy - r_s - 2.6, c, acy - 1.2, hw)
        return np.minimum(arc, bar)

    _bezel_button(cv, d_outer, d_face, [(power_symbol, (0.80, 0.80, 0.78))])
    return cv.resolve()


def tex_btn_small(w=64, h=32):
    cv = Canvas(w, h, ss=8)
    cx, cy = w / 2.0, h / 2.0
    d_outer = sd_rrect(cv.x, cv.y, cx, cy, 31.0, 14.6, 14.6)
    d_face = sd_rrect(cv.x, cv.y, cx, cy, 27.8, 11.4, 11.4)
    _bezel_button(cv, d_outer, d_face)
    return cv.resolve()


def tex_btn_monitor(w=64, h=32):
    """btn_small pill with an engraved CRT monitor (case + screen + stand): the screen-size button
    (OSD.lua opens the aspect dropdown from it)."""
    cv = Canvas(w, h, ss=8)
    cx, cy = w / 2.0, h / 2.0
    d_outer = sd_rrect(cv.x, cv.y, cx, cy, 31.0, 14.6, 14.6)
    d_face = sd_rrect(cv.x, cv.y, cx, cy, 27.8, 11.4, 11.4)

    def body(ox, oy):
        X, Y = cv.x - ox, cv.y - oy
        case = np.abs(sd_rrect(X, Y, cx, 14.0, 8.6, 6.2, 1.9)) - 0.85
        neck = sd_rrect(X, Y, cx, 21.3, 1.7, 1.2, 0.3)
        foot = sd_capsule(X, Y, cx - 4.8, 23.0, cx + 4.8, 23.0, 0.9)
        return np.minimum(np.minimum(case, neck), foot)

    def screen(ox, oy):
        return sd_rrect(cv.x - ox, cv.y - oy, cx, 13.4, 5.5, 3.7, 1.5)

    _bezel_button(cv, d_outer, d_face, [(body, (0.80, 0.80, 0.78)), (screen, (0.46, 0.48, 0.49))])
    return cv.resolve()


def tex_icon(S=64):
    """Tiny beige CRT monitor, front view, glowing green-blue screen; readable at 16-32 px."""
    cv = Canvas(S, S, ss=8)
    X, Y = cv.x, cv.y
    OUTLINE = np.array([0.20, 0.17, 0.13])
    BEIGE_T = np.array([0.93, 0.89, 0.78])
    BEIGE_B = np.array([0.79, 0.74, 0.62])

    def beige_fill(d, top, bot, bevel_w=2.2, hi=0.08, lo=0.14):
        t = np.clip((Y - top) / (bot - top), 0, 1)[..., None]
        col = BEIGE_T * (1 - t) + BEIGE_B * t
        nL = lit(cv, d)
        bevel = 1.0 - smoothstep(0.0, bevel_w, -d)
        shade = np.where(nL > 0, hi * nL, lo * nL) * bevel
        return np.clip(col + shade[..., None], 0, 1)

    # stand: foot + neck
    d_foot = sd_rrect(X, Y, 32.0, 57.0, 15.5, 3.2, 2.6)
    d_neck = sd_rrect(X, Y, 32.0, 51.8, 8.5, 3.0, 1.0)
    d_body = sd_rrect(X, Y, 32.0, 27.5, 28.5, 23.0, 6.5)
    for d in (d_foot, d_neck, d_body):
        cv.over(OUTLINE, cv.cover(d - 1.15))
    cv.over(beige_fill(d_foot, 53.8, 60.2) * 0.92, cv.cover(d_foot))
    cv.over(beige_fill(d_neck, 48.8, 54.8) * 0.78, cv.cover(d_neck))
    cv.over(beige_fill(d_body, 4.5, 50.5, bevel_w=2.6), cv.cover(d_body))

    # screen recess (inset: shadow top-left, light bottom-right)
    scx, scy = 32.0, 25.2
    d_rec = sd_rrect(X, Y, scx, scy, 22.6, 17.4, 5.0)
    Lr = lit(cv, d_rec)
    rec_col = (0.36 - 0.10 * Lr)[..., None] * np.array([1.0, 0.95, 0.85])
    cv.over(rec_col, cv.cover(d_rec))
    # glass
    d_gl = sd_rrect(X, Y, scx, scy, 20.6, 15.5, 4.2)
    ex = (X - scx) / 20.6
    ey = (Y - scy) / 15.5
    rr = np.sqrt(ex ** 2 + ey ** 2)
    glow = 1.0 - smoothstep(0.0, 1.25, rr) ** 0.85
    c_edge = np.array([0.02, 0.24, 0.18])
    c_mid = np.array([0.10, 0.72, 0.46])
    c_hot = np.array([0.62, 1.00, 0.76])
    g = glow[..., None]
    col = np.where(g < 0.55, c_edge + (c_mid - c_edge) * (g / 0.55),
                   c_mid + (c_hot - c_mid) * ((g - 0.55) / 0.45))
    rows = np.floor(Y) % 2
    col = col * np.where(rows == 1, 0.90, 1.0)[..., None]
    edge_dark = 1.0 - 0.35 * (1.0 - smoothstep(0.0, 2.0, -d_gl))
    cv.over(np.clip(col * edge_dark[..., None], 0, 1), cv.cover(d_gl))
    # glass glare
    gl = np.exp(-0.5 * (((X - 22.5) / 6.5) ** 2 + ((Y - 15.5) / 3.2) ** 2)) * cv.cover(d_gl + 1.0)
    cv.over(np.array([1.0, 1.0, 1.0]), 0.28 * gl)

    # front panel details: brand slot, power button, green LED
    cv.over(np.array([0.55, 0.51, 0.42]), cv.cover(sd_rrect(X, Y, 25.0, 46.6, 6.0, 0.75, 0.75)))
    cv.over(np.array([0.62, 0.58, 0.48]), cv.cover(sd_rrect(X, Y, 45.5, 46.6, 2.6, 1.4, 1.0)))
    led = sd_circle(X, Y, 52.0, 46.6, 1.45)
    ledglow = np.exp(-0.5 * (np.hypot(X - 52.0, Y - 46.6) / 2.2) ** 2) * cv.cover(d_body)
    cv.over(np.array([0.45, 1.0, 0.50]), 0.35 * ledglow)
    cv.over(np.array([0.35, 1.0, 0.42]), cv.cover(led))
    return cv.resolve()


TEXTURES = [
    # (file, builder, expected (w, h), blend hint for previews)
    ("scan2.tga", lambda: tex_scan(2), (8, 4096), "blend"),
    ("scan3.tga", lambda: tex_scan(3), (8, 4096), "blend"),
    ("scan4.tga", lambda: tex_scan(4), (8, 4096), "blend"),
    ("raster2.tga", lambda: tex_raster(2), (8, 4096), "add"),
    ("raster3.tga", lambda: tex_raster(3), (8, 4096), "add"),
    ("raster4.tga", lambda: tex_raster(4), (8, 4096), "add"),
    ("mask_lo.tga", lambda: tex_mask(MASK_K["lo"]), (4096, 8), "mod"),
    ("mask_med.tga", lambda: tex_mask(MASK_K["med"]), (4096, 8), "mod"),
    ("mask_hi.tga", lambda: tex_mask(MASK_K["hi"]), (4096, 8), "mod"),
    ("shadow_lo.tga", lambda: tex_shadow(MASK_K["lo"]), (4096, 8), "mod"),
    ("shadow_med.tga", lambda: tex_shadow(MASK_K["med"]), (4096, 8), "mod"),
    ("shadow_hi.tga", lambda: tex_shadow(MASK_K["hi"]), (4096, 8), "mod"),
    ("slot_lo.tga", lambda: tex_slot(MASK_K["lo"]), (4096, 8), "mod"),
    ("slot_med.tga", lambda: tex_slot(MASK_K["med"]), (4096, 8), "mod"),
    ("slot_hi.tga", lambda: tex_slot(MASK_K["hi"]), (4096, 8), "mod"),
    ("haze.tga", tex_haze, (256, 256), "add"),
    ("vignette.tga", tex_vignette, (512, 512), "blend"),
    ("corner.tga", tex_corner, (256, 256), "blend"),
    ("glare.tga", tex_glare, (512, 512), "add"),
    ("noise.tga", tex_noise, (256, 256), "add"),
    ("roll.tga", tex_roll, (8, 256), "add"),
    ("beam.tga", tex_beam, (512, 64), "add"),
    ("dot.tga", tex_dot, (128, 128), "add"),
    ("degauss.tga", tex_degauss, (512, 512), "add"),
    ("btn_power.tga", tex_btn_power, (64, 64), "blend"),
    ("btn_small.tga", tex_btn_small, (64, 32), "blend"),
    ("btn_monitor.tga", tex_btn_monitor, (64, 32), "blend"),
    ("icon.tga", tex_icon, (64, 64), "blend"),
]


# =============================================================================================
# audio helpers
# =============================================================================================

def t_axis(dur):
    return np.arange(int(round(dur * SR))) / SR


def biquad(x, b, a):
    b0, b1, b2 = b
    a1, a2 = a
    out = [0.0] * len(x)
    x1 = x2 = y1 = y2 = 0.0
    for i, xi in enumerate(x.tolist()):
        yi = b0 * xi + b1 * x1 + b2 * x2 - a1 * y1 - a2 * y2
        x2, x1, y2, y1 = x1, xi, y1, yi
        out[i] = yi
    return np.array(out)


def rbj(kind, f0, q=0.7071):
    w0 = TAU * f0 / SR
    cw, sw = math.cos(w0), math.sin(w0)
    al = sw / (2.0 * q)
    if kind == "lp":
        b = [(1 - cw) / 2, 1 - cw, (1 - cw) / 2]
    elif kind == "hp":
        b = [(1 + cw) / 2, -(1 + cw), (1 + cw) / 2]
    elif kind == "bp":
        b = [al, 0.0, -al]
    else:
        raise ValueError(kind)
    a0 = 1 + al
    return [v / a0 for v in b], [-2 * cw / a0, (1 - al) / a0]


def fft_filter(x, lo=None, hi=None, order=2):
    """Zero-phase Butterworth-magnitude band filter (for noise beds)."""
    n = len(x)
    nfft = 1 << (2 * n - 1).bit_length()
    X = np.fft.rfft(x, nfft)
    f = np.maximum(np.fft.rfftfreq(nfft, 1.0 / SR), 1e-3)
    H = np.ones_like(f)
    if lo:
        H /= np.sqrt(1 + (lo / f) ** (2 * order))
    if hi:
        H /= np.sqrt(1 + (f / hi) ** (2 * order))
    return np.fft.irfft(X * H, nfft)[:n]


def svf_bandpass_tv(x, fc, q):
    """Time-varying TPT state-variable band-pass (cutoff array fc)."""
    k = 1.0 / q
    g = np.tan(np.pi * np.clip(fc, 20, SR * 0.45) / SR)
    a1 = 1.0 / (1.0 + g * (g + k))
    a2 = g * a1
    a3 = g * a2
    ic1 = ic2 = 0.0
    out = [0.0] * len(x)
    for i, (v0, A1, A2, A3) in enumerate(zip(x.tolist(), a1.tolist(), a2.tolist(), a3.tolist())):
        v3 = v0 - ic2
        v1 = A1 * ic1 + A2 * v3
        v2 = ic2 + A2 * ic1 + A3 * v3
        ic1 = 2 * v1 - ic1
        ic2 = 2 * v2 - ic2
        out[i] = v1
    return np.array(out)


def moving_avg(x, n):
    if n <= 1:
        return x
    k = np.ones(n) / n
    return np.convolve(x, k, mode="same")


def ping(t, t0, f, tau, amp):
    """Damped sinusoid starting at t0 (zero phase -> no step)."""
    y = np.zeros_like(t)
    m = t >= t0
    tt = t[m] - t0
    y[m] = amp * np.exp(-tt / tau) * np.sin(TAU * f * tt)
    return y


def exp_env(t, t0, tau):
    e = np.zeros_like(t)
    m = t >= t0
    e[m] = np.exp(-(t[m] - t0) / tau)
    return e


def finish(y, fade_in=0.002, fade_out=0.010, peak=PEAK):
    """Remove DC / subsonics, click-free fades, peak-normalise."""
    b, a = rbj("hp", 18.0, 0.7071)
    y = biquad(y - y.mean(), b, a)
    n = len(y)
    ni = max(1, int(fade_in * SR))
    no = max(1, int(fade_out * SR))
    y[:ni] *= np.sin(np.linspace(0, np.pi / 2, ni)) ** 2
    y[n - no:] *= np.cos(np.linspace(0, np.pi / 2, no)) ** 2
    return y / np.max(np.abs(y)) * peak


# =============================================================================================
# sound building blocks
# =============================================================================================

def relay_click(t, t0, amp, rng, bright=1.0):
    """Mechanical relay: sharp metallic tick + body thock + two contact bounces."""
    y = np.zeros_like(t)
    for dt, sc in ((0.0, 1.0), (0.0062, 0.40), (0.0109, 0.17)):
        y += ping(t, t0 + dt, 2900.0, 0.0040, 0.90 * sc)
        y += ping(t, t0 + dt, 4750.0, 0.0024, 0.55 * sc * bright)
        y += ping(t, t0 + dt, 7400.0, 0.0013, 0.30 * sc * bright)
        y += ping(t, t0 + dt, 1260.0, 0.0080, 0.45 * sc)
    y += ping(t, t0, 185.0, 0.020, 0.55)
    nz = fft_filter(rng.standard_normal(len(t)), lo=2500.0)
    y += 0.45 * bright * nz / (nz.std() + 1e-9) * exp_env(t, t0, 0.0010)
    return amp * y


def degauss_thunk(t, t0, amp, rng):
    """The big low 'thunk' of the degauss coil's first current surge."""
    on = (t >= t0).astype(np.float64)
    tt = np.maximum(t - t0, 0.0)
    f = 52.0 + 88.0 * np.exp(-tt / 0.030)
    ph = TAU * np.cumsum(f * on) / SR
    body = np.sin(ph) * (1 - np.exp(-tt / 0.0025)) * np.exp(-tt / 0.090)
    sub2 = 0.40 * np.sin(2 * ph + 0.3) * (1 - np.exp(-tt / 0.0025)) * np.exp(-tt / 0.055)
    nz = fft_filter(rng.standard_normal(len(t)), lo=40.0, hi=420.0)
    nz = nz / (nz.std() + 1e-9) * 0.35 * np.exp(-tt / 0.028)
    return amp * on * (body + sub2 + nz)


def degauss_hum(t, t0, amp, decay=0.62, wobble=1.0):
    """'BWOMMM': 50 Hz mains hum with strong even harmonics (magnetostriction), slight wobble,
    higher harmonics dying faster (bright 'BWO' mellowing into 'MMM')."""
    on = (t >= t0).astype(np.float64)
    tt = np.maximum(t - t0, 0.0)
    f0 = 50.0 * (1.0 + 0.0035 * wobble * np.sin(TAU * 2.1 * tt) +
                 0.0018 * wobble * np.sin(TAU * 0.63 * tt + 1.0))
    ph = TAU * np.cumsum(f0 * on) / SR
    rng = np.random.default_rng(0x48554D)
    y = np.zeros_like(t)
    for k in range(1, 37):
        w = k ** -0.85 * (1.5 if k % 2 == 0 else 0.85)
        if k == 1:
            w *= 0.7
        tau = decay / (1.0 + 0.085 * (k - 1))
        y += w * np.sin(k * ph + rng.uniform(0, TAU)) * np.exp(-tt / tau)
    y *= on * (1.0 - np.exp(-tt / 0.008))
    y *= 1.0 + 0.10 * wobble * np.sin(TAU * 4.7 * tt + 0.5) * np.exp(-tt / 0.8)
    y /= np.max(np.abs(y)) + 1e-12
    y = np.tanh(1.8 * y) / math.tanh(1.8)
    return amp * y


def static_burst(t, t_on, t_full, t_hold, t_end, amp, rng, lo=1200.0, hi=7000.0,
                 crackle_rate=110.0, hiss=0.30, crackle=1.0):
    """Band-passed hiss with grainy amplitude + random crackles inside an envelope."""
    n = len(t)
    nz = fft_filter(rng.standard_normal(n), lo=lo, hi=hi)
    nz /= nz.std() + 1e-9
    am = np.empty(n)
    i = 0
    while i < n:
        L = int(rng.integers(int(0.004 * SR), int(0.014 * SR)))
        am[i:i + L] = 0.35 + 0.65 * rng.random()
        i += L
    am = moving_avg(am, int(0.0015 * SR))
    env = np.zeros(n)
    rise = (t >= t_on) & (t < t_full)
    env[rise] = np.sin(0.5 * np.pi * (t[rise] - t_on) / (t_full - t_on)) ** 2
    env[(t >= t_full) & (t < t_hold)] = 1.0
    dec = t >= t_hold
    td = (t[dec] - t_hold) / (t_end - t_hold)
    env[dec] = np.exp(-td * 3.2) * np.cos(0.5 * np.pi * np.clip(td, 0, 1)) ** 2
    y = hiss * nz * am * env
    # crackles: thinned Poisson process following the envelope
    cr = np.zeros(n)
    tt = t_on
    while tt < t_end:
        tt += rng.exponential(1.0 / crackle_rate)
        if tt >= t_end:
            break
        e = float(np.interp(tt, t, env))
        if rng.random() > e:
            continue
        a = (0.25 + 0.75 * rng.random() ** 2) * crackle
        f = rng.uniform(1800.0, 6500.0)
        cr += ping(t, tt, f, rng.uniform(0.0004, 0.0018), a)
        if rng.random() < 0.5:
            cr += ping(t, tt + 0.0003, rng.uniform(700.0, 1500.0), 0.0025, 0.4 * a)
    return amp * (y + cr)


def flyback_whine(t, env, f=15734.0, fdrop=None):
    """15.734 kHz horizontal-deflection whine (pure, as on a real set)."""
    freq = np.full_like(t, f) if fdrop is None else fdrop
    return env * np.sin(TAU * np.cumsum(freq) / SR)


# =============================================================================================
# sounds
# =============================================================================================

def snd_poweron():
    t = t_axis(2.2)
    rng = np.random.default_rng(0x504F4E)
    main = (relay_click(t, 0.004, 0.55, rng) +
            degauss_thunk(t, 0.022, 0.95, rng) +
            degauss_hum(t, 0.030, 0.62, decay=0.60) +
            static_burst(t, 0.36, 0.46, 0.60, 0.84, 0.34, rng))
    # a very soft low 'fwump' as the picture opens (0.6-0.85 s)
    tt = np.maximum(t - 0.60, 0.0)
    main += 0.10 * np.sin(TAU * (70.0 * tt + 40.0 * tt * tt)) * \
        (t >= 0.60) * (1 - np.exp(-tt / 0.04)) * np.exp(-tt / 0.18)
    main = finish(main, fade_out=0.25)
    # whine: fades in over 0.3 s from ~0.35 s, overshoots a hair, settles quiet
    env = np.zeros_like(t)
    m = t >= 0.35
    x = t[m] - 0.35
    env[m] = smoothstep(0.0, 0.30, x) * (0.75 + 0.25 * np.exp(-x / 0.35))
    env *= 1.0 - smoothstep(1.85, 2.2, t)
    level = PEAK * 10 ** (-23.0 / 20.0)
    y = main + level * flyback_whine(t, env)
    return y / np.max(np.abs(y)) * PEAK


def snd_poweroff():
    t = t_axis(1.0)
    rng = np.random.default_rng(0x504F46)
    y = relay_click(t, 0.004, 0.55, rng)
    # descending zip: exponential glide 2.6 kHz -> ~90 Hz
    t0 = 0.012
    on = (t >= t0).astype(np.float64)
    tt = np.maximum(t - t0, 0.0)
    f = 85.0 + 2500.0 * np.exp(-tt / 0.065)
    ph = TAU * np.cumsum(f * on) / SR
    tone = (np.sin(ph) + 0.30 * np.sin(2 * ph) + 0.12 * np.sin(3 * ph))
    tone_env = on * (1 - np.exp(-tt / 0.003)) * np.exp(-tt / 0.13)
    y += 0.42 * tone * tone_env
    # whoosh: noise through a band-pass that follows the glide
    nz = rng.standard_normal(len(t))
    wh = svf_bandpass_tv(nz, f * 1.6 + 150.0, 1.6)
    wh /= np.max(np.abs(wh)) + 1e-9
    y += 0.55 * wh * on * (1 - np.exp(-tt / 0.006)) * np.exp(-tt / 0.10)
    # soft collapse thump and static ticks
    y += ping(t, 0.19, 68.0, 0.07, 0.30)
    y += static_burst(t, 0.09, 0.10, 0.13, 0.30, 0.30, rng, crackle_rate=70.0, hiss=0.10)
    y = finish(y, fade_out=0.20)
    # whine: present at power-off, falls in pitch and fades over ~0.6 s
    env = np.exp(-t / 0.20) * (1.0 - smoothstep(0.55, 0.75, t))
    env *= smoothstep(0.0, 0.004, t)
    fd = 15734.0 - 900.0 * (1 - np.exp(-t / 0.25))
    level = PEAK * 10 ** (-24.0 / 20.0)
    y = y + level * flyback_whine(t, env, fdrop=fd)
    return y / np.max(np.abs(y)) * PEAK


def snd_static():
    t = t_axis(0.5)
    rng = np.random.default_rng(0x535441)
    y = static_burst(t, 0.002, 0.010, 0.22, 0.49, 1.0, rng, lo=700.0, hi=8000.0,
                     crackle_rate=160.0, hiss=0.42, crackle=0.9)
    # a little low-mid body so it is not all fizz
    body = fft_filter(rng.standard_normal(len(t)), lo=200.0, hi=900.0)
    body /= body.std()
    env = smoothstep(0.0, 0.01, t) * np.exp(-np.maximum(t - 0.2, 0) / 0.08)
    y += 0.08 * body * env
    return finish(y, fade_in=0.003, fade_out=0.03)


def snd_degauss():
    t = t_axis(1.6)
    rng = np.random.default_rng(0x444547)
    y = (relay_click(t, 0.004, 0.25, rng, bright=0.6) +
         degauss_thunk(t, 0.018, 0.95, rng) +
         degauss_hum(t, 0.026, 0.62, decay=0.50))
    return finish(y, fade_out=0.22)


def snd_click():
    t = t_axis(0.06)
    rng = np.random.default_rng(0x434C4B)
    t0 = 0.002
    y = (ping(t, t0, 3400.0, 0.0018, 1.0) + ping(t, t0, 5900.0, 0.0010, 0.55) +
         ping(t, t0, 1700.0, 0.0035, 0.55) + ping(t, t0, 820.0, 0.0060, 0.45))
    nz = fft_filter(rng.standard_normal(len(t)), lo=2000.0)
    y += 0.5 * nz / nz.std() * exp_env(t, t0, 0.0006)
    t1 = t0 + 0.018            # switch bottoming out: softer, lower 'tock'
    y += ping(t, t1, 1100.0, 0.0040, 0.35) + ping(t, t1, 2600.0, 0.0020, 0.28)
    return finish(y, fade_in=0.001, fade_out=0.012)


def snd_blip():
    t = t_axis(0.05)
    f = 1000.0 + 40.0 * np.exp(-t / 0.008)
    ph = TAU * np.cumsum(f) / SR
    y = np.sin(ph) + 0.12 * np.sin(2 * ph) + 0.03 * np.sin(3 * ph)
    att = np.sin(0.5 * np.pi * np.clip(t / 0.004, 0, 1)) ** 2
    env = att * np.exp(-t / 0.030)
    return finish(y * env, fade_in=0.001, fade_out=0.015)


SOUNDS = [
    # (file, builder, nominal duration)
    ("poweron.ogg", snd_poweron, 2.2),
    ("poweroff.ogg", snd_poweroff, 1.0),
    ("static.ogg", snd_static, 0.5),
    ("degauss.ogg", snd_degauss, 1.6),
    ("click.ogg", snd_click, 0.06),
    ("blip.ogg", snd_blip, 0.05),
]


def write_ogg(path, y):
    import soundfile as sf
    y = np.asarray(y, dtype=np.float32)
    try:
        sf.write(path, y, SR, format="OGG", subtype="VORBIS", compression_level=0.25)
    except TypeError:          # older soundfile without compression_level
        sf.write(path, y, SR, format="OGG", subtype="VORBIS")
    return os.path.getsize(path)


# =============================================================================================
# verification
# =============================================================================================

def verify(out_dir, do_tex=True, do_snd=True):
    problems = []
    lines = []
    if do_tex:
        for name, _b, (ew, eh), _k in TEXTURES:
            p = os.path.join(out_dir, name)
            if not os.path.exists(p):
                problems.append(f"{name}: missing")
                continue
            hdr, img, size = read_tga(p)
            ok = (hdr["idlen"] == 0 and hdr["cmtype"] == 0 and hdr["itype"] == 2 and
                  hdr["bpp"] == 32 and hdr["desc"] == 0x08 and hdr["w"] == ew and hdr["h"] == eh and
                  is_pow2(hdr["w"]) and is_pow2(hdr["h"]) and size == 18 + ew * eh * 4)
            if not ok:
                problems.append(f"{name}: bad header {hdr} size {size}")
            A = img[..., 3]
            # content checks per texture
            if name.startswith("scan"):
                per = int(name[4])
                col = A[:, 0].astype(int)
                if not (col[0] == 0 and col.max() == 255 and
                        np.all(col == np.tile(col[:per], eh // per + 1)[:eh]) and
                        np.all(A == A[:, :1]) and img[..., :3].max() == 0):
                    problems.append(f"{name}: scan pattern wrong")
                lines.append(f"  {name}: period {per} alpha {col[:per].tolist()}")
            elif name.startswith("raster"):
                per = int(name[6])
                col = A[:, 0].astype(int)
                if not (col[0] == 255 and col.min() < 60 and img[..., :3].min() == 255 and
                        np.all(col == np.tile(col[:per], eh // per + 1)[:eh]) and np.all(A == A[:, :1])):
                    problems.append(f"{name}: raster pattern wrong")
                lines.append(f"  {name}: period {per} alpha {col[:per].tolist()}")
            elif name.startswith(("mask", "shadow", "slot")):
                rgb = img[..., :3].astype(int)
                period_ok = np.all(rgb[:, 6:] == rgb[:, :-6]) and np.all(rgb[4:] == rgb[:-4])
                # every texel has one lit phosphor (slot-mask bridge rows are dimmed to >= 50%)
                lit_min = 128 if name.startswith("slot") else 255
                lit_ok = np.all(rgb.max(-1) >= lit_min)
                mean = rgb.mean() / 255.0
                if not (A.min() == 255 and period_ok and lit_ok and 0.70 < mean < 0.97):
                    problems.append(f"{name}: mask wrong (mean {mean:.3f})")
                lines.append(f"  {name}: mean {mean:.3f}, row0 {rgb[0, :6].tolist()}, row2 {rgb[2, :6].tolist()}")
            elif name == "haze.tga":
                c = A[eh // 2, ew // 2]
                if not (c >= 250 and A[0, 0] < c and 90 <= A[0, 0] <= 140):
                    problems.append("haze.tga: falloff wrong")
                lines.append(f"  haze.tga: centre {c}, mid-left {A[eh // 2, 0]}, corner {A[0, 0]}")
            elif name == "corner.tga":
                if not (A[0, 0] == 255 and A[-1, -1] == 0 and img[..., :3].max() == 0):
                    problems.append("corner.tga: orientation/opacity wrong")
                lines.append(f"  corner.tga: TL alpha {A[0, 0]}, BR alpha {A[-1, -1]}, "
                             f"TR alpha {A[0, -1]}, BL alpha {A[-1, 0]}, diag-mid alpha {A[75, 75]}")
            elif name == "vignette.tga":
                c = A[eh // 2 - 8:eh // 2 + 8, ew // 2 - 8:ew // 2 + 8]
                if not (c.max() <= 1 and 200 <= A[eh // 2, 0] <= 245 and 30 <= A[eh // 4, ew // 8] <= 90):
                    problems.append("vignette.tga: centre/edge wrong")
                lines.append(f"  vignette.tga: centre max {c.max()}, mid-left {A[eh // 2, 0]}, "
                             f"mid-top {A[0, ew // 2]}, corner {A[0, 0]}, inner-corner {A[eh // 4, ew // 8]}")
            elif name == "roll.tga":
                if not (A[0, 0] == 0 and A[-1, 0] == 0 and A[eh // 2, 0] >= 250):
                    problems.append("roll.tga: band wrong")
            elif name in ("glare.tga", "beam.tga", "dot.tga", "degauss.tga"):
                border = max(A[0].max(), A[-1].max(), A[:, 0].max(), A[:, -1].max())
                if border > 2 or A.max() < 240:
                    problems.append(f"{name}: border alpha {border} / peak {A.max()}")
                lines.append(f"  {name}: peak alpha {A.max()}, border max {border}")
            elif name in ("btn_power.tga", "btn_small.tga", "btn_monitor.tga", "icon.tga"):
                if not (A[0, 0] == 0 and A[eh // 2, ew // 2] == 255):
                    problems.append(f"{name}: transparency wrong")
            elif name == "noise.tga":
                lines.append(f"  noise.tga: mean alpha {A.mean():.1f}, >180: {(A > 180).mean() * 100:.2f}%")
    if do_snd:
        import soundfile as sf
        for name, _b, dur in SOUNDS:
            p = os.path.join(out_dir, name)
            if not os.path.exists(p):
                problems.append(f"{name}: missing")
                continue
            y, sr = sf.read(p, dtype="float64")
            info = sf.info(p)
            d = len(y) / sr
            pk = 20 * math.log10(np.max(np.abs(y)) + 1e-12)
            dc = float(np.mean(y))
            lines.append(f"  {name}: {d:.3f}s {sr} Hz ch={info.channels} {info.format}/{info.subtype} "
                         f"peak {pk:.2f} dBFS dc {dc:+.5f}")
            if sr != SR or info.channels != 1 or abs(d - dur) > 0.02 or pk > -0.5 or abs(dc) > 0.002:
                problems.append(f"{name}: sr={sr} ch={info.channels} dur={d:.3f} peak={pk:.2f} dc={dc:.4f}")
    return problems, lines


# =============================================================================================
# previews (optional, needs Pillow)
# =============================================================================================

def write_previews(media_dir, pdir):
    from PIL import Image
    os.makedirs(pdir, exist_ok=True)

    def checker(h, w, s=8):
        yy, xx = np.mgrid[0:h, 0:w]
        c = ((yy // s + xx // s) % 2).astype(np.float64)
        return (0.45 + 0.25 * c)[..., None] * np.ones(3)

    for name, _b, (w, h), kind in TEXTURES:
        _hdr, img, _s = read_tga(os.path.join(media_dir, name))
        f = img.astype(np.float64) / 255.0
        if name.startswith("scan"):
            f = f[:24]                                       # top 24 rows
            f = np.repeat(np.repeat(f, 12, 0), 12, 1)
        elif name.startswith("mask"):
            f = f[:, :24]
            f = np.repeat(np.repeat(f, 12, 0), 12, 1)
        elif name == "roll.tga":
            f = np.repeat(f, 16, 1)
        elif w <= 64 and h <= 64:
            f = np.repeat(np.repeat(f, 4, 0), 4, 1)
        rgb, a = f[..., :3], f[..., 3:4]
        H, W = a.shape[:2]
        panels = []
        if kind == "mod":
            panels.append(rgb)
        else:
            panels.append(rgb * a + checker(H, W) * (1 - a))           # BLEND over checker
            if kind == "add":
                panels.append(np.clip(rgb * a + 0.04, 0, 1))            # ADD over near-black
            else:
                panels.append(rgb * a + np.array([0.0, 0.0, 0.0]) * (1 - a))   # over black
            panels.append(np.repeat(a, 3, 2))                           # alpha as gray
        gap = np.ones((H, 6, 3)) * 1.0
        row = panels[0]
        for p in panels[1:]:
            row = np.concatenate([row, gap, p], 1)
        Image.fromarray(np.clip(row * 255 + 0.5, 0, 255).astype(np.uint8)).save(
            os.path.join(pdir, name.replace(".tga", ".png")))


# =============================================================================================
# main
# =============================================================================================

def main(argv=None):
    ap = argparse.ArgumentParser(description=__doc__.split("\n\n")[0])
    ap.add_argument("--out", default=DEFAULT_OUT, help="output Media directory")
    ap.add_argument("--only", choices=("tex", "snd"))
    ap.add_argument("--preview", metavar="DIR", help="write PNG previews into DIR")
    ap.add_argument("--verify-only", action="store_true")
    ap.add_argument("--files", nargs="+", metavar="NAME",
                    help="only (re)build these texture/sound files, e.g. --files haze.tga vignette.tga")
    args = ap.parse_args(argv)

    out = os.path.abspath(args.out)
    os.makedirs(out, exist_ok=True)
    do_tex = args.only in (None, "tex")
    do_snd = args.only in (None, "snd")

    if not args.verify_only:
        if do_tex:
            for name, build, (w, h), _k in TEXTURES:
                if args.files and name not in args.files:
                    continue
                img = build()
                if img.shape[:2] != (h, w):
                    raise RuntimeError(f"{name}: built {img.shape[1]}x{img.shape[0]}, want {w}x{h}")
                size = write_tga(os.path.join(out, name), img)
                print(f"wrote {name:15s} {w:4d}x{h:<4d} {size:9d} bytes")
        if do_snd:
            for name, build, _dur in SOUNDS:
                if args.files and name not in args.files:
                    continue
                y = build()
                size = write_ogg(os.path.join(out, name), y)
                print(f"wrote {name:15s} {len(y) / SR:6.3f}s  {size:9d} bytes")

    problems, lines = verify(out, do_tex, do_snd)
    print("verify:")
    for ln in lines:
        print(ln)
    if args.preview and do_tex:
        write_previews(out, args.preview)
        print(f"previews -> {args.preview}")
    if problems:
        print("PROBLEMS:")
        for p in problems:
            print("  " + p)
        return 1
    print("all assets OK")
    return 0


if __name__ == "__main__":
    sys.exit(main())
