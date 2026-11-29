#!/usr/bin/env python3
"""
RetroCRT action-bar art builder (owner: Agent E, ActionBars.lua).

Generates the ORIGINAL "2004 strip" art used by ActionBars.lua into ../Media/bar_*.tga:

    bar_panel.tga        256 x 256  tileable (both axes) dark weathered stone body of the strip
    bar_rim.tga          256 x 16   tileable (horizontal) top molding of the strip, with rivets
    bar_cap.tga           64 x 256  left end piece (mirrored with TexCoords for the right end)
    bar_slot.tga          64 x 64   inset square slot with a beveled rim (behind every button)
    bar_inset.tga         64 x 32   3-slice (16|32|16) recessed backdrop for the micro menu
    bar_btn_border.tga    64 x 64   crisp dark iron bevel frame drawn over the button icon
    bar_btn_highlight.tga 64 x 64   mouse-over glow (ADD)
    bar_btn_checked.tga   64 x 64   gold "active/checked" frame (BLEND)
    bar_btn_pushed.tga    64 x 64   pressed-in bevel + darkening (BLEND)
    bar_xp.tga           256 x 32   3-slice (16|224|16) XP bar groove rim, transparent interior
    bar_xp_fill.tga       64 x 16   glossy grayscale fill (tinted purple / blue in Lua)
    bar_xp_tick.tga        8 x 32   segment divider notch (20 segments like 2004)
    bar_xp_marker.tga     32 x 32   rested-XP marker gem

Format rules (same as tools/build_assets.py): TGA type 2, 32 bpp BGRA, descriptor 0x08
(bottom-left origin, rows written bottom-to-top), power-of-two sizes, straight alpha.
Everything is deterministic (fixed seeds).

Usage:
    python build_bar_assets.py                  # write ../Media/bar_*.tga and verify
    python build_bar_assets.py --preview DIR    # also write PNG previews + a full-size strip mock
"""

import argparse
import os
import struct
import sys

import numpy as np

HERE = os.path.dirname(os.path.abspath(__file__))
DEFAULT_OUT = os.path.normpath(os.path.join(HERE, "..", "Media"))
TGA_HEADER = "<BBBHHBHHHHBB"


# ---------------------------------------------------------------------------------------------
# TGA I/O
# ---------------------------------------------------------------------------------------------

def is_pow2(n):
    return n > 0 and (n & (n - 1)) == 0


def to_u8(img):
    return np.clip(np.floor(np.asarray(img, dtype=np.float64) * 255.0 + 0.5), 0, 255).astype(np.uint8)


def write_tga(path, rgba):
    """rgba: float (h, w, 4) 0..1, row 0 = TOP as displayed, straight alpha."""
    img = to_u8(rgba)
    h, w, c = img.shape
    assert c == 4
    if not (is_pow2(w) and is_pow2(h)):
        raise ValueError(f"{path}: {w}x{h} is not power-of-two")
    header = struct.pack(TGA_HEADER, 0, 0, 2, 0, 0, 0, 0, 0, w, h, 32, 0x08)
    body = np.ascontiguousarray(img[::-1, :, [2, 1, 0, 3]]).tobytes()   # bottom row first, BGRA
    with open(path, "wb") as f:
        f.write(header)
        f.write(body)
    return img


def read_tga(path):
    with open(path, "rb") as f:
        data = f.read()
    (idlen, cmtype, itype, _cf, _cl, _cb, _xo, _yo, w, h, bpp, desc) = struct.unpack_from(TGA_HEADER, data, 0)
    assert itype == 2 and bpp == 32 and cmtype == 0 and idlen == 0, path
    assert desc == 0x08, f"{path}: descriptor {desc:#x}"
    px = np.frombuffer(data, np.uint8, w * h * 4, 18).reshape(h, w, 4)
    return px[::-1, :, [2, 1, 0, 3]], w, h, len(data)


# ---------------------------------------------------------------------------------------------
# helpers
# ---------------------------------------------------------------------------------------------

def smoothstep(e0, e1, x):
    t = np.clip((np.asarray(x, dtype=np.float64) - e0) / (e1 - e0), 0.0, 1.0)
    return t * t * (3.0 - 2.0 * t)


def periodic_noise(h, w, beta, seed, aniso=1.0):
    """Tileable fractal noise (FFT filtered), normalized to [-1, 1]. aniso>1 stretches it along x."""
    rng = np.random.default_rng(seed)
    white = rng.standard_normal((h, w))
    fy = np.fft.fftfreq(h)[:, None]
    fx = np.fft.fftfreq(w)[None, :]
    f = np.sqrt((fx * aniso) ** 2 + fy ** 2)
    f[0, 0] = 1.0
    spec = np.fft.fft2(white) / f ** (beta / 2.0)
    spec[0, 0] = 0
    n = np.real(np.fft.ifft2(spec))
    n -= n.mean()
    n /= max(1e-9, np.abs(n).max())
    return n


def grid(w, h):
    y, x = np.mgrid[0:h, 0:w].astype(np.float64)
    return x + 0.5, y + 0.5


def rgba(h, w, rgb=(0, 0, 0), a=0.0):
    out = np.zeros((h, w, 4))
    out[..., 0], out[..., 1], out[..., 2], out[..., 3] = rgb[0], rgb[1], rgb[2], a
    return out


def over(dst, src_rgb, src_a):
    """Composite src (rgb (h,w,3) or tuple, alpha (h,w)) OVER dst (straight alpha) in place."""
    src_rgb = np.broadcast_to(np.asarray(src_rgb, dtype=np.float64), dst[..., :3].shape)
    sa = np.clip(src_a, 0, 1)[..., None]
    da = dst[..., 3:4]
    oa = sa + da * (1 - sa)
    num = src_rgb * sa + dst[..., :3] * da * (1 - sa)
    dst[..., :3] = np.where(oa > 1e-6, num / np.maximum(oa, 1e-6), dst[..., :3])
    dst[..., 3:4] = oa
    return dst


def rect_mask(x, y, x0, y0, x1, y1, aa=0.75):
    """Antialiased box coverage for pixel centres (x,y) inside [x0,x1]x[y0,y1]."""
    cx = np.clip(np.minimum(x - x0, x1 - x) / aa + 0.5, 0, 1)
    cy = np.clip(np.minimum(y - y0, y1 - y) / aa + 0.5, 0, 1)
    return cx * cy


def frame_band(x, y, size, inner, outer):
    """Coverage of the square ring between inset `outer` and inset `inner` (inner > outer)."""
    return rect_mask(x, y, outer, outer, size - outer, size - outer) - \
        rect_mask(x, y, inner, inner, size - inner, size - inner)


def bevel_sides(x, y, w, h):
    """Return per-pixel 'which side is nearest' weights: top/left light, bottom/right dark.
    Values: +1 near top/left edges, -1 near bottom/right edges (diagonal split)."""
    dl, dr, dt, db = x, w - x, y, h - y
    m = np.minimum(np.minimum(dl, dr), np.minimum(dt, db))
    light = (dl == m) | (dt == m)
    return np.where(light, 1.0, -1.0)


def bleed_rgb(img, iterations=6):
    """Bleed color into fully transparent texels so bilinear filtering has no dark fringes."""
    out = img.copy()
    a = out[..., 3]
    known = a > 0.004
    for _ in range(iterations):
        if known.all():
            break
        acc = np.zeros(out[..., :3].shape)
        cnt = np.zeros(a.shape)
        for dy in (-1, 0, 1):
            for dx in (-1, 0, 1):
                if dx == 0 and dy == 0:
                    continue
                sh_k = np.roll(np.roll(known, dy, 0), dx, 1)
                sh_c = np.roll(np.roll(out[..., :3], dy, 0), dx, 1)
                acc += sh_c * sh_k[..., None]
                cnt += sh_k
        fill = (~known) & (cnt > 0)
        out[..., :3][fill] = acc[fill] / cnt[fill][..., None]
        known = known | fill
    return out


# palette (linear-ish 0..1 sRGB values, chosen by eye)
STONE = np.array([0.205, 0.188, 0.168])
STONE_DARK = np.array([0.070, 0.062, 0.055])
IRON_LIGHT = np.array([0.62, 0.58, 0.50])
IRON_MID = np.array([0.36, 0.33, 0.29])
IRON_DARK = np.array([0.12, 0.105, 0.09])
GOLD = np.array([1.00, 0.82, 0.22])


# ---------------------------------------------------------------------------------------------
# textures
# ---------------------------------------------------------------------------------------------

def make_panel():
    """256x256 tileable weathered stone: mottling + horizontal grain + pits + faint cracks."""
    S = 256
    lo = periodic_noise(S, S, 2.6, 11)
    grain = periodic_noise(S, S, 1.4, 12, aniso=4.0)
    fine = periodic_noise(S, S, 0.6, 13)
    v = 1.0 + 0.10 * lo + 0.05 * grain + 0.035 * fine
    # pits: sparse dark speckles (periodic positions)
    rng = np.random.default_rng(14)
    x, y = grid(S, S)
    pits = np.zeros((S, S))
    for _ in range(70):
        px, py, r = rng.uniform(0, S), rng.uniform(0, S), rng.uniform(0.6, 1.8)
        dx = np.minimum(np.abs(x - px), S - np.abs(x - px))
        dy = np.minimum(np.abs(y - py), S - np.abs(y - py))
        pits = np.maximum(pits, smoothstep(r + 0.8, r * 0.3, np.sqrt(dx * dx + dy * dy)) * rng.uniform(0.35, 0.8))
    # faint cracks: periodic random walks
    cracks = np.zeros((S, S))
    for k in range(5):
        cx, cy = rng.uniform(0, S), rng.uniform(0, S)
        ang = rng.uniform(-0.6, 0.6) + (np.pi if k % 2 else 0)
        for _ in range(int(rng.uniform(40, 90))):
            ang += rng.normal(0, 0.35)
            cx, cy = (cx + np.cos(ang)) % S, (cy + np.sin(ang) * 0.6) % S
            ix, iy = int(cx), int(cy)
            cracks[iy, ix] = max(cracks[iy, ix], 0.5)
            cracks[iy, (ix + 1) % S] = max(cracks[iy, (ix + 1) % S], 0.18)
    v = v * (1 - 0.45 * pits) * (1 - 0.35 * cracks)
    # crack highlight just below each crack line (light catching the lower lip)
    v = v + 0.04 * np.roll(cracks, 1, 0)
    rgb = STONE[None, None, :] * v[..., None]
    # slight warm/cool variation
    tint = periodic_noise(S, S, 3.0, 15)
    rgb[..., 0] *= 1 + 0.03 * tint
    rgb[..., 2] *= 1 - 0.03 * tint
    out = np.ones((S, S, 4))
    out[..., :3] = np.clip(rgb, 0, 1)
    return out


def make_rim():
    """256x16 horizontally tileable molding along the top edge of the strip."""
    W, H = 256, 16
    x, y = grid(W, H)
    n = periodic_noise(H, W, 1.2, 21, aniso=6.0)
    prof = np.zeros(H)
    col = np.zeros((H, 3))
    alpha = np.ones(H)
    # row profile (top -> bottom)
    rows = [
        (IRON_DARK * 0.45, 1.0),   # 0 outer outline
        (IRON_LIGHT * 1.05, 1.0),  # 1 highlight
        (IRON_LIGHT * 0.88, 1.0),  # 2
        (IRON_MID * 1.10, 1.0),    # 3
        (IRON_MID * 1.00, 1.0),    # 4
        (IRON_MID * 0.92, 1.0),    # 5
        (IRON_MID * 0.82, 1.0),    # 6
        (IRON_DARK * 1.00, 1.0),   # 7 groove
        (IRON_DARK * 0.70, 1.0),   # 8 groove
        (IRON_MID * 0.95, 1.0),    # 9 lower lip highlight
        (IRON_MID * 0.75, 1.0),    # 10
        (IRON_DARK * 1.10, 1.0),   # 11 shadow line
        (STONE_DARK * 1.3, 0.80),  # 12 cast shadow on the stone
        (STONE_DARK * 1.6, 0.55),  # 13
        (STONE_DARK * 1.9, 0.30),  # 14
        (STONE_DARK * 2.2, 0.12),  # 15
    ]
    for i, (c, a) in enumerate(rows):
        col[i] = c
        alpha[i] = a
    rgb = col[:, None, :] * (1 + 0.06 * n[..., None])
    out = np.zeros((H, W, 4))
    out[..., :3] = rgb
    out[..., 3] = alpha[:, None]
    # rivets every 128 px (tileable): domed bolt head centred on rows 3..6
    for cx in (64.0, 192.0):
        dx = x - cx
        dy = y - 4.6
        d = np.sqrt(dx * dx + dy * dy * 1.0)
        m = smoothstep(3.3, 2.5, d)
        shade = np.clip(0.75 - 0.22 * dx - 0.30 * dy, 0.2, 1.3)
        bolt = IRON_LIGHT[None, None, :] * shade[..., None]
        out = over(out, bolt, m)
        # small dark ring
        ring = smoothstep(3.9, 3.3, d) * (1 - m)
        out = over(out, IRON_DARK * 0.6, ring * 0.8)
    out[..., :3] = np.clip(out[..., :3], 0, 1)
    return out


def make_cap():
    """64x256 left end piece: carved stone pillar with bevels, groove and two bolts + a diamond."""
    W, H = 64, 256
    x, y = grid(W, H)
    n = periodic_noise(H, W, 2.0, 31)
    base = STONE * 1.15 * (1 + 0.10 * n)[..., None]
    out = np.ones((H, W, 4))
    out[..., :3] = base
    # outer bevel: 4 px light on left/top, dark on right/bottom
    edge = np.minimum(np.minimum(x, W - x), np.minimum(y, H - y))
    side = bevel_sides(x, y, W, H)
    bev = smoothstep(5.0, 1.0, edge)
    shade = np.where(side[..., None] > 0, IRON_LIGHT * 0.95, IRON_DARK * 0.9)
    out = over(out, shade, bev * 0.9)
    # 1px black outline
    out = over(out, (0.02, 0.02, 0.02), smoothstep(1.4, 0.6, edge))
    # inner carved panel (recessed): light on bottom/right, dark on top/left
    ix0, iy0, ix1, iy1 = 14.0, 18.0, W - 14.0, H - 18.0
    inner = rect_mask(x, y, ix0, iy0, ix1, iy1)
    out = over(out, STONE * 0.62 * (1 + 0.12 * n)[..., None], inner)
    d_in = np.minimum(np.minimum(x - ix0, ix1 - x), np.minimum(y - iy0, iy1 - y))
    side_in = bevel_sides(x - ix0, y - iy0, ix1 - ix0, iy1 - iy0)
    rim_in = smoothstep(3.0, 0.5, d_in) * inner
    out = over(out, np.where(side_in[..., None] > 0, IRON_DARK * 0.5, IRON_LIGHT * 0.75), rim_in * 0.85)
    # vertical groove in the middle of the inner panel
    g = smoothstep(2.2, 0.8, np.abs(x - W / 2)) * rect_mask(x, y, 0, iy0 + 26, W, iy1 - 26)
    out = over(out, IRON_DARK * 0.45, g * 0.9)
    gl = smoothstep(1.2, 0.3, np.abs(x - (W / 2 + 2.0))) * rect_mask(x, y, 0, iy0 + 26, W, iy1 - 26)
    out = over(out, IRON_LIGHT * 0.6, gl * 0.5)
    # diamond ornament in the middle
    cy = H / 2
    dd = np.abs(x - W / 2) + np.abs(y - cy) * 0.75
    dia = smoothstep(15.0, 13.5, dd)
    dshade = np.clip(0.9 - 0.035 * (x - W / 2) - 0.03 * (y - cy), 0.25, 1.4)
    out = over(out, GOLD * 0.55 * dshade[..., None], dia)
    out = over(out, (0.03, 0.025, 0.02), smoothstep(15.8, 15.0, dd) * (1 - dia))
    core = smoothstep(6.0, 4.8, dd)
    out = over(out, (0.30, 0.06, 0.04), core)
    out = over(out, (1.0, 0.65, 0.45), smoothstep(2.2, 0.5, np.hypot(x - W / 2 - 1.5, y - cy - 2.0)) * 0.7)
    # bolts near top and bottom
    for by in (9.0, H - 9.0):
        d = np.hypot(x - W / 2, y - by)
        m = smoothstep(4.6, 3.6, d)
        sh = np.clip(0.8 - 0.18 * (x - W / 2) - 0.18 * (y - by), 0.2, 1.3)
        out = over(out, (0.02, 0.02, 0.02), smoothstep(5.4, 4.6, d) * (1 - m) * 0.9)
        out = over(out, IRON_LIGHT * sh[..., None], m)
    out[..., :3] = np.clip(out[..., :3], 0, 1)
    out[..., 3] = 1.0
    return out


def make_slot():
    """64x64 inset slot: thin outer lip (light bottom/right), dark recess with inner shadow top/left."""
    S = 64
    x, y = grid(S, S)
    n = periodic_noise(S, S, 1.5, 41)
    out = rgba(S, S)
    edge = np.minimum(np.minimum(x, S - x), np.minimum(y, S - y))
    side = bevel_sides(x, y, S, S)
    whole = rect_mask(x, y, 0.5, 0.5, S - 0.5, S - 0.5)
    # recess floor: very dark with slight vertical gradient + texture
    floor = (np.array([0.092, 0.086, 0.080])[None, None, :] *
             (1 + 0.28 * n)[..., None] * (0.80 + 0.40 * (y / S))[..., None])
    out = over(out, floor, whole)
    # outer lip (2 px): inset look -> top/left of lip is dark, bottom/right is light
    lip = smoothstep(3.2, 1.2, edge) * whole
    out = over(out, np.where(side[..., None] > 0, IRON_DARK * 0.55, IRON_LIGHT * 0.55), lip * 0.95)
    # inner shadow falling from top/left into the recess
    sh = smoothstep(10.0, 2.5, np.minimum(x, y)) * smoothstep(2.5, 4.0, edge)
    out = over(out, (0.0, 0.0, 0.0), sh * 0.55)
    # outermost 1px black line
    out = over(out, (0.01, 0.01, 0.01), smoothstep(1.3, 0.4, edge) * whole)
    out[..., :3] = np.clip(out[..., :3], 0, 1)
    return out


def make_inset():
    """64x32 recessed backdrop, used as a 3-slice 16|32|16 behind the micro menu."""
    W, H = 64, 32
    x, y = grid(W, H)
    n = periodic_noise(H, W, 1.2, 51, aniso=3.0)
    out = rgba(H, W)
    r = 5.0
    # rounded rect sdf
    qx = np.maximum(np.abs(x - W / 2) - (W / 2 - r - 0.5), 0)
    qy = np.maximum(np.abs(y - H / 2) - (H / 2 - r - 0.5), 0)
    d = np.sqrt(qx * qx + qy * qy) - r          # <0 inside
    inside = smoothstep(0.6, -0.6, d)
    floor = np.array([0.075, 0.068, 0.062])[None, None, :] * (1 + 0.15 * n)[..., None]
    out = over(out, floor, inside)
    # inner lip: dark at top, light at bottom (inset)
    lip = smoothstep(-3.0, -0.8, d) * inside
    top = y < H / 2
    out = over(out, np.where(top[..., None], IRON_DARK * 0.4, IRON_LIGHT * 0.45), lip * 0.9)
    out = over(out, (0, 0, 0), smoothstep(-8.0, -2.0, d) * smoothstep(H * 0.55, H * 0.15, y) * inside * 0.35)
    out = over(out, (0.01, 0.01, 0.01), smoothstep(-0.9, -0.2, d) * inside)
    out[..., :3] = np.clip(out[..., :3], 0, 1)
    return bleed_rgb(out)


def make_btn_border():
    """64x64 bevel frame drawn over the icon: 1px black, 3px iron bevel, 1px dark inner line.
    Transparent centre (from 5 px inset)."""
    S = 64
    x, y = grid(S, S)
    out = rgba(S, S)
    edge = np.minimum(np.minimum(x, S - x), np.minimum(y, S - y))
    side = bevel_sides(x, y, S, S)
    ring = smoothstep(5.6, 4.9, edge)                      # whole frame coverage (0..5 px)
    # bevel body colour: light top/left, dark bottom/right, mid in between, with a small gradient
    t = np.clip((edge - 1.0) / 3.0, 0, 1)                  # 0 at outer, 1 at inner edge of bevel
    light = IRON_LIGHT * (1.05 - 0.25 * t)[..., None]
    dark = IRON_DARK * (1.4 - 0.3 * t)[..., None]
    body = np.where(side[..., None] > 0, light, dark)
    out = over(out, body, ring)
    # corner mitre: blend along the diagonal for a crisp 45 degree join
    # outer black outline
    out = over(out, (0.015, 0.015, 0.015), smoothstep(1.35, 0.65, edge))
    # inner dark line (separates the frame from the icon)
    inner_line = smoothstep(4.0, 4.6, edge) * smoothstep(5.6, 4.9, edge)
    out = over(out, (0.02, 0.02, 0.02), inner_line * 0.95)
    out[..., :3] = np.clip(out[..., :3], 0, 1)
    return bleed_rgb(out)


def make_btn_highlight():
    """64x64 ADD texture: bright inner rim glow + faint centre wash. Colour carries the shape too."""
    S = 64
    x, y = grid(S, S)
    edge = np.minimum(np.minimum(x, S - x), np.minimum(y, S - y))
    glow = 0.95 * np.exp(-np.maximum(edge - 5.0, 0) / 4.0) * smoothstep(3.5, 5.0, edge)
    glow = glow + 0.18 * smoothstep(5.0, 7.0, edge)
    a = np.clip(glow, 0, 1)
    out = np.zeros((S, S, 4))
    out[..., 0] = 1.0
    out[..., 1] = 0.94
    out[..., 2] = 0.78
    out[..., 3] = a
    return out


def make_btn_checked():
    """64x64 BLEND: gold 2-px frame just inside the bevel with a soft inward glow."""
    S = 64
    x, y = grid(S, S)
    edge = np.minimum(np.minimum(x, S - x), np.minimum(y, S - y))
    out = rgba(S, S, GOLD, 0.0)
    band = smoothstep(4.0, 4.8, edge) * smoothstep(8.2, 7.4, edge)
    glow = 0.45 * np.exp(-np.maximum(edge - 7.5, 0) / 3.0) * smoothstep(7.0, 8.0, edge)
    a = np.clip(band + glow, 0, 1)
    out[..., 3] = a
    # darker gold on the outer side of the band for definition
    out[..., :3] = np.where((edge < 5.2)[..., None], GOLD * 0.75, GOLD)
    return out


def make_btn_pushed():
    """64x64 BLEND: pressed-in look: dark top/left inner edge, light bottom/right, centre darkened."""
    S = 64
    x, y = grid(S, S)
    out = rgba(S, S)
    edge = np.minimum(np.minimum(x, S - x), np.minimum(y, S - y))
    inside = smoothstep(4.5, 5.2, edge)
    out = over(out, (0, 0, 0), inside * 0.30)
    side = bevel_sides(x, y, S, S)
    band = smoothstep(4.6, 5.3, edge) * smoothstep(9.5, 8.0, edge)
    out = over(out, np.where(side[..., None] > 0, (0.0, 0.0, 0.0), (0.85, 0.80, 0.70)),
               band * np.where(side > 0, 0.70, 0.35))
    out[..., :3] = np.clip(out[..., :3], 0, 1)
    return bleed_rgb(out)


def make_xp_frame():
    """256x32 groove rim: 3-slice 16|224|16; centre band is uniform horizontally (stretches cleanly).
    Interior transparent; the bar's dark floor is a colour texture in Lua."""
    W, H = 256, 32
    x, y = grid(W, H)
    out = rgba(H, W)
    r = 6.0
    qx = np.maximum(np.abs(x - W / 2) - (W / 2 - r - 0.5), 0)
    qy = np.maximum(np.abs(y - H / 2) - (H / 2 - r - 0.5), 0)
    d = np.sqrt(qx * qx + qy * qy) - r       # <0 inside
    outer = smoothstep(0.7, -0.7, d)
    hole = smoothstep(-5.2, -6.2, d)         # interior (transparent)
    rim = outer * (1 - hole)
    t = np.clip((-d) / 5.5, 0, 1)            # 0 at outer edge, 1 at inner edge
    top = (y < H / 2)[..., None]
    # metal rim: light on top outer, dark at bottom outer; inner edge inverted (groove)
    c_out = np.where(top, IRON_LIGHT * 0.95, IRON_DARK * 1.3)
    c_in = np.where(top, IRON_DARK * 0.7, IRON_LIGHT * 0.65)
    col = c_out * (1 - t[..., None]) + c_in * t[..., None]
    mid = (t > 0.35) & (t < 0.65)
    col = np.where(mid[..., None], IRON_MID, col)
    out = over(out, col, rim)
    out = over(out, (0.01, 0.01, 0.01), smoothstep(-0.9, -0.1, d) * outer)            # outline
    out = over(out, (0.0, 0.0, 0.0), smoothstep(-5.0, -5.6, d) * smoothstep(-6.4, -5.6, d) * 0.9)  # inner line
    out[..., :3] = np.clip(out[..., :3], 0, 1)
    return bleed_rgb(out)


def make_xp_fill():
    """64x16 grayscale glossy fill (tinted via SetStatusBarColor)."""
    W, H = 64, 16
    v = np.zeros(H)
    for i in range(H):
        t = (i + 0.5) / H
        v[i] = 0.93 + 0.30 * np.exp(-((t - 0.22) / 0.10) ** 2) - 0.24 * smoothstep(0.55, 1.0, t)
    out = np.ones((H, W, 4))
    out[..., :3] = np.clip(v, 0, 1)[:, None, None]
    return out


def make_xp_tick():
    """8x32 segment divider: 2 px dark notch + 1 px light edge to its right."""
    W, H = 8, 32
    x, y = grid(W, H)
    out = rgba(H, W)
    dark = smoothstep(1.6, 0.9, np.abs(x - 3.5))
    out = over(out, (0.02, 0.02, 0.025), dark * 0.95)
    light = smoothstep(0.9, 0.3, np.abs(x - 5.5))
    out = over(out, IRON_LIGHT * 0.9, light * 0.55)
    return bleed_rgb(out)


def make_xp_marker():
    """32x32 rested marker: small faceted gem diamond with a dark outline."""
    S = 32
    x, y = grid(S, S)
    out = rgba(S, S)
    dd = np.abs(x - S / 2) + np.abs(y - S / 2) * 0.80
    outline = smoothstep(11.5, 10.5, dd)
    gem = smoothstep(9.8, 8.8, dd)
    out = over(out, (0.02, 0.02, 0.04), outline)
    facet = np.where((x < S / 2) == (y < S / 2), 1.0, 0.72)
    base = np.array([0.55, 0.80, 1.00]) * (0.75 + 0.25 * (1 - y / S))[..., None] * facet[..., None]
    out = over(out, base, gem)
    spark = smoothstep(3.0, 1.0, np.hypot(x - S / 2 + 2.5, y - S / 2 + 3.0))
    out = over(out, (1, 1, 1), spark * 0.85)
    out[..., :3] = np.clip(out[..., :3], 0, 1)
    return bleed_rgb(out)


ASSETS = [
    ("bar_panel", 256, 256, make_panel),
    ("bar_rim", 256, 16, make_rim),
    ("bar_cap", 64, 256, make_cap),
    ("bar_slot", 64, 64, make_slot),
    ("bar_inset", 64, 32, make_inset),
    ("bar_btn_border", 64, 64, make_btn_border),
    ("bar_btn_highlight", 64, 64, make_btn_highlight),
    ("bar_btn_checked", 64, 64, make_btn_checked),
    ("bar_btn_pushed", 64, 64, make_btn_pushed),
    ("bar_xp", 256, 32, make_xp_frame),
    ("bar_xp_fill", 64, 16, make_xp_fill),
    ("bar_xp_tick", 8, 32, make_xp_tick),
    ("bar_xp_marker", 32, 32, make_xp_marker),
]


# ---------------------------------------------------------------------------------------------
# previews + full-size strip mock
# ---------------------------------------------------------------------------------------------

def checker(h, w, cell=8):
    y, x = np.mgrid[0:h, 0:w]
    c = ((x // cell + y // cell) % 2).astype(np.float64)
    return 0.55 + 0.25 * c


def preview_png(img_u8, path, scale=1):
    from PIL import Image
    a = img_u8[..., 3:4] / 255.0
    bg = checker(img_u8.shape[0], img_u8.shape[1])[..., None]
    rgb = img_u8[..., :3] / 255.0 * a + bg * (1 - a)
    im = Image.fromarray(to_u8(rgb), "RGB")
    if scale != 1:
        im = im.resize((im.width * scale, im.height * scale), Image.NEAREST)
    im.save(path)


class Canvas:
    """Tiny compositor that mimics WoW texture drawing (bilinear sample, BLEND/ADD) for the mock."""

    def __init__(self, w, h, bg):
        self.w, self.h = w, h
        self.rgb = np.zeros((h, w, 3))
        self.rgb[:] = bg

    def draw(self, tex, x0, y0, w, h, tc=(0, 1, 0, 1), blend="BLEND", tint=(1, 1, 1), alpha=1.0, wrap=False):
        """Draw float RGBA `tex` into rect (x0,y0,w,h) in canvas pixels (y down). tc = (l, r, t, b)."""
        from PIL import Image
        x0i, y0i = int(round(x0)), int(round(y0))
        wi, hi = max(1, int(round(w))), max(1, int(round(h)))
        th, tw = tex.shape[:2]
        l, r, t, b = tc
        us = l + (np.arange(wi) + 0.5) / wi * (r - l)
        vs = t + (np.arange(hi) + 0.5) / hi * (b - t)
        fx = us * tw - 0.5
        fy = vs * th - 0.5
        if wrap:
            ix0 = np.floor(fx).astype(int)
            ax = fx - ix0
            ix0m = ix0 % tw
            ix1m = (ix0 + 1) % tw
        else:
            fx = np.clip(fx, 0, tw - 1)
            ix0m = np.floor(fx).astype(int)
            ix1m = np.minimum(ix0m + 1, tw - 1)
            ax = fx - ix0m
        fy = np.clip(fy, 0, th - 1)
        iy0 = np.floor(fy).astype(int)
        iy1 = np.minimum(iy0 + 1, th - 1)
        ay = fy - iy0
        # premultiply for correct filtering
        pm = tex.copy()
        pm[..., :3] *= pm[..., 3:4]
        s00 = pm[iy0][:, ix0m]
        s01 = pm[iy0][:, ix1m]
        s10 = pm[iy1][:, ix0m]
        s11 = pm[iy1][:, ix1m]
        ax_ = ax[None, :, None]
        ay_ = ay[:, None, None]
        s = (s00 * (1 - ax_) + s01 * ax_) * (1 - ay_) + (s10 * (1 - ax_) + s11 * ax_) * ay_
        # clip to canvas
        cx0, cy0 = max(0, x0i), max(0, y0i)
        cx1, cy1 = min(self.w, x0i + wi), min(self.h, y0i + hi)
        if cx1 <= cx0 or cy1 <= cy0:
            return
        s = s[cy0 - y0i:cy1 - y0i, cx0 - x0i:cx1 - x0i]
        a = s[..., 3:4] * alpha
        col = s[..., :3] * alpha * np.asarray(tint)[None, None, :]
        dst = self.rgb[cy0:cy1, cx0:cx1]
        if blend == "ADD":
            dst += col
        else:
            dst[:] = col + dst * (1 - a)
        np.clip(dst, 0, 1, out=dst)

    def fill(self, x0, y0, w, h, color, alpha=1.0):
        x0i, y0i = int(round(x0)), int(round(y0))
        x1i, y1i = int(round(x0 + w)), int(round(y0 + h))
        x0i, y0i, x1i, y1i = max(0, x0i), max(0, y0i), min(self.w, x1i), min(self.h, y1i)
        if x1i > x0i and y1i > y0i:
            d = self.rgb[y0i:y1i, x0i:x1i]
            d[:] = np.asarray(color) * alpha + d * (1 - alpha)


def fake_icon(seed, size=64):
    rng = np.random.default_rng(seed)
    x, y = grid(size, size)
    c1 = rng.uniform(0.2, 1.0, 3)
    c2 = rng.uniform(0.0, 0.5, 3)
    t = np.clip((x + y) / (2 * size) + 0.15 * np.sin(x / 5.0 + seed) * np.cos(y / 7.0), 0, 1)
    img = np.ones((size, size, 4))
    img[..., :3] = c1 * (1 - t[..., None]) + c2 * t[..., None]
    d = np.hypot(x - size * 0.55, y - size * 0.45)
    img[..., :3] = img[..., :3] * (1 - smoothstep(size * 0.28, size * 0.18, d)[..., None] * 0.5) + \
        smoothstep(size * 0.28, size * 0.18, d)[..., None] * 0.5 * rng.uniform(0.6, 1.0, 3)
    return img


def strip_mock(tex, path, scanlines=True):
    """Composite a full-width strip like ActionBars.lua lays it out, at a realistic size:
    4:3 tube on a 1369-px tall window, UI scale 0.63 => 1 UI unit ~ 1.13 px, strip scale ~1.08."""
    k = 1.13           # px per UIParent unit
    s = 1.08           # strip scale chosen by the fit (see ActionBars.lua)
    Wu = 1560.0        # UIParent width in units (4:3 tube minus corner margin)
    W = int(Wu * k)
    H = int(205 * k)
    can = Canvas(W, H, np.array([0.10, 0.16, 0.12]))
    # fake world behind (dim green gradient noise)
    n = periodic_noise(256, 256, 2.0, 99)
    world = np.ones((256, 256, 4))
    world[..., 0] = 0.20 + 0.08 * n
    world[..., 1] = 0.26 + 0.10 * n
    world[..., 2] = 0.14 + 0.05 * n
    can.draw(world, 0, 0, W, H, wrap=True, tc=(0, W / 256, 0, H / 256))
    U = lambda v: v * k                      # units -> px
    Y = lambda yu: H - U(yu)                 # bottom-up units -> canvas y (top-down px)

    mainW, mainH = 12 * 45 + 11 * 2, 45
    pageW = 23
    microW, microH = 11 * 27 + 5, 40
    bagsW, bagsH = 6 * 45 + 33 + 6 * 2, 45
    row1 = pageW + mainW + 4.5 + microW + 6 + bagsW
    row2 = pageW + 606 + mainW
    span = max(row1, row2)
    m = 6
    xStart = m + (Wu - 2 * m - span * s) / 2
    x0 = xStart + pageW * s
    y0 = 5
    xpY0 = y0 + (mainH + 4) * s
    xpH = 17 * s
    panelTop = xpY0 + xpH + 3
    # panel body + rim + caps
    can.draw(tex["bar_panel"], 0, Y(panelTop), W, U(panelTop), wrap=True,
             tc=(0, W / (256 * 0.75), 0, U(panelTop) / (256 * 0.75)))
    rimH = 9
    can.draw(tex["bar_rim"], 0, Y(panelTop) - U(rimH * 0.35), W, U(rimH), wrap=True,
             tc=(0, W / (256 * U(rimH) / 16), 0, 1))
    capH = panelTop + rimH * 0.35
    capW = capH * 0.25
    can.draw(tex["bar_cap"], 0, Y(capH), U(capW), U(capH))
    can.draw(tex["bar_cap"], W - U(capW), Y(capH), U(capW), U(capH), tc=(1, 0, 0, 1))
    # main bar slots + buttons
    icons = [fake_icon(i) for i in range(40)]
    pad = 2

    def button(xu, yu, size, icon, hot, empty=False):
        o = 2.5 * s
        can.draw(tex["bar_slot"], U(xu - o), Y(yu + size + o), U(size + 2 * o), U(size + 2 * o))
        if not empty:
            can.draw(icon, U(xu), Y(yu + size), U(size), U(size), tc=(0.07, 0.93, 0.07, 0.93))
            can.draw(tex["bar_btn_border"], U(xu), Y(yu + size), U(size), U(size))
        else:
            can.draw(tex["bar_slot"], U(xu), Y(yu + size), U(size), U(size))
            can.draw(tex["bar_btn_border"], U(xu), Y(yu + size), U(size), U(size))

    for i in range(12):
        bx = x0 + i * (45 + pad) * s
        button(bx, y0, 45 * s, icons[i], str(i + 1), empty=(i in (5, 6, 7)))
    # checked + highlight + pushed demo on buttons 2,3,4
    for j, (name, blend) in enumerate((("bar_btn_checked", "BLEND"), ("bar_btn_highlight", "ADD"),
                                       ("bar_btn_pushed", "BLEND"))):
        bx = x0 + (j + 1) * (45 + pad) * s
        can.draw(tex[name], U(bx), Y(y0 + 45 * s), U(45 * s), U(45 * s), blend=blend)
    # page arrows placeholder
    can.fill(U(x0 - 19 * s), Y(y0 + 34 * s), U(15 * s), U(24 * s), (0.75, 0.62, 0.15), 0.8)
    # micro menu inset + buttons
    mx = x0 + (mainW + 4.5) * s
    my = y0 + 4 * s
    iw, ih = microW * s + 8, microH * s + 6
    ix, iy = mx - 4, my - 3
    sl = U(10)
    can.draw(tex["bar_inset"], U(ix), Y(iy + ih), sl, U(ih), tc=(0, 0.25, 0, 1))
    can.draw(tex["bar_inset"], U(ix) + sl, Y(iy + ih), U(iw) - 2 * sl, U(ih), tc=(0.25, 0.75, 0, 1))
    can.draw(tex["bar_inset"], U(ix + iw) - sl, Y(iy + ih), sl, U(ih), tc=(0.75, 1, 0, 1))
    for i in range(11):
        bx = mx + (2.5 + i * 27) * s
        can.draw(icons[20 + i], U(bx), Y(my + 36 * s), U(26 * s), U(34 * s))
    # bags
    bx0 = mx + (microW + 6) * s
    for i in range(7):
        w = 33 if i == 0 else 45
        bxx = bx0 + (sum(33 if j == 0 else 45 for j in range(i)) + i * 2) * s
        button(bxx, y0, w * s if w == 45 else 45 * s, icons[30 + i], "")
    # XP bar: floor + fill + rested + ticks + frame
    xL = xStart
    xR = xStart + row1 * s
    xpPad = 2.5 * s
    gy0, gh = xpY0 + 1 * s, xpH - 2 * s
    can.fill(U(xL), Y(gy0 + gh), U(xR - xL), U(gh), (0.035, 0.03, 0.04), 0.92)
    frac, rest = 0.62, 0.15
    fy0, fh = gy0 + xpPad * 0.6, gh - xpPad * 1.2
    fillw = (xR - xL - 2 * xpPad)
    can.draw(tex["bar_xp_fill"], U(xL + xpPad), Y(fy0 + fh), U(fillw * (frac + rest)), U(fh),
             tint=(0.0, 0.39, 0.88), alpha=0.35)
    can.draw(tex["bar_xp_fill"], U(xL + xpPad), Y(fy0 + fh), U(fillw * frac), U(fh), tint=(0.0, 0.39, 0.88))
    for i in range(1, 20):
        tx = xL + xpPad + fillw * i / 20
        can.draw(tex["bar_xp_tick"], U(tx - 3 * s * 0.5), Y(gy0 + gh), U(3 * s), U(gh))
    sl = U(gh * 0.5)
    can.draw(tex["bar_xp"], U(xL), Y(gy0 + gh), sl, U(gh), tc=(0, 16 / 256, 0, 1))
    can.draw(tex["bar_xp"], U(xL) + sl, Y(gy0 + gh), U(xR - xL) - 2 * sl, U(gh), tc=(16 / 256, 240 / 256, 0, 1))
    can.draw(tex["bar_xp"], U(xR) - sl, Y(gy0 + gh), sl, U(gh), tc=(240 / 256, 1, 0, 1))
    mxp = xL + xpPad + fillw * (frac + rest)
    can.draw(tex["bar_xp_marker"], U(mxp - 7 * s), Y(gy0 + gh / 2 + 7 * s), U(14 * s), U(14 * s))
    # row 2 (floating) bars 2 + 3
    r2y = y0 + (mainH + 4 + 17 + 4) * s
    for i in range(12):
        bx = x0 + (22 + i * 47) * s
        button(bx, r2y, 45 * s, icons[(i * 7) % 40], "", empty=(i in (3, 9)))
    for i in range(12):
        bx = x0 + (606 + i * 47) * s
        button(bx, r2y, 45 * s, icons[(i * 5 + 3) % 40], "", empty=(i in (0, 1, 2, 7)))
    out = can.rgb
    if scanlines:
        rows = np.arange(H)
        dark = np.where(rows % 3 == 2, 0.80, 1.0)
        out = out * dark[:, None, None]
    from PIL import Image
    Image.fromarray(to_u8(out), "RGB").save(path)
    return path


# ---------------------------------------------------------------------------------------------

def build(out_dir, preview_dir=None):
    os.makedirs(out_dir, exist_ok=True)
    made = {}
    for name, w, h, fn in ASSETS:
        img = fn()
        assert img.shape == (h, w, 4), (name, img.shape)
        path = os.path.join(out_dir, name + ".tga")
        write_tga(path, img)
        made[name] = img
    # verify
    ok = True
    for name, w, h, _ in ASSETS:
        path = os.path.join(out_dir, name + ".tga")
        px, rw, rh, size = read_tga(path)
        good = (rw == w and rh == h and size == 18 + w * h * 4 and is_pow2(rw) and is_pow2(rh))
        ref = to_u8(made[name])
        good = good and np.array_equal(px, ref)
        print(f"{'OK  ' if good else 'FAIL'} {name}.tga {rw}x{rh} {size} bytes")
        ok = ok and good
    if preview_dir:
        os.makedirs(preview_dir, exist_ok=True)
        for name, w, h, _ in ASSETS:
            px, _, _, _ = read_tga(os.path.join(out_dir, name + ".tga"))
            sc = 4 if max(w, h) <= 64 else (2 if max(w, h) <= 256 else 1)
            preview_png(px, os.path.join(preview_dir, name + ".png"), scale=sc)
        tex = {}
        for name, w, h, _ in ASSETS:
            px, _, _, _ = read_tga(os.path.join(out_dir, name + ".tga"))
            tex[name] = px.astype(np.float64) / 255.0
        p1 = strip_mock(tex, os.path.join(preview_dir, "strip_mock.png"), scanlines=False)
        p2 = strip_mock(tex, os.path.join(preview_dir, "strip_mock_scan.png"), scanlines=True)
        print("previews:", preview_dir)
        print("mock:", p1)
        print("mock:", p2)
    return ok


def main(argv=None):
    ap = argparse.ArgumentParser(description=__doc__, formatter_class=argparse.RawDescriptionHelpFormatter)
    ap.add_argument("--out", default=DEFAULT_OUT)
    ap.add_argument("--preview", default=None)
    args = ap.parse_args(argv)
    ok = build(args.out, args.preview)
    return 0 if ok else 1


if __name__ == "__main__":
    sys.exit(main())
