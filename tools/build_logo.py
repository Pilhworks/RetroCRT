#!/usr/bin/env python3
"""
RetroCRT logo (CurseForge / GitHub avatar): a black late-90s CRT monitor whose curved, scanlined
screen glows with "Retro" (RetroCRT green #8cff9a) over "CRT" as phosphor dot-matrix text.
Original artwork - no third-party art. Text rasterised from Arial Black (Windows) as dot pixels.

Usage:  python build_logo.py [--out DIR]          (numpy + Pillow)
Writes  <out>/retrocrt_logo_1024.png, retrocrt_logo_400.png, retrocrt_logo_preview.png (sizes 400/128/64)
Default out = ../branding
"""

import argparse
import os

import numpy as np
from PIL import Image, ImageDraw, ImageFilter, ImageFont

HERE = os.path.dirname(os.path.abspath(__file__))
N = 2048                                   # working resolution (downsampled for anti-aliasing)
FONT = r"C:\Windows\Fonts\ariblk.ttf"


def sd_rrect(x, y, cx, cy, hw, hh, r):
    qx = np.abs(x - cx) - (hw - r)
    qy = np.abs(y - cy) - (hh - r)
    return (np.hypot(np.maximum(qx, 0), np.maximum(qy, 0)) + np.minimum(np.maximum(qx, qy), 0) - r)


def cover(d, soft=1.0):
    return np.clip(0.5 - d / soft, 0.0, 1.0)


def smooth(e0, e1, x):
    t = np.clip((x - e0) / (e1 - e0), 0, 1)
    return t * t * (3 - 2 * t)


def blur(a, radius):
    """gaussian blur of a float HxW or HxWx3 array (0..1+) via Pillow, per channel"""
    if a.ndim == 2:
        a = a[..., None]
    out = np.empty_like(a)
    for c in range(a.shape[2]):
        m = max(float(a[..., c].max()), 1e-6)
        im = Image.fromarray(np.clip(a[..., c] / m * 255, 0, 255).astype(np.uint8))
        out[..., c] = np.asarray(im.filter(ImageFilter.GaussianBlur(radius)), np.float64) / 255 * m
    return out[..., 0] if out.shape[2] == 1 else out


def over(dst, rgb, alpha):
    a = alpha[..., None]
    return dst * (1 - a) + np.asarray(rgb) * a


def sample(img, sx, sy):
    """bilinear sample img (H,W,C) at float pixel coords; outside = 0"""
    h, w = img.shape[:2]
    x0 = np.floor(sx).astype(int)
    y0 = np.floor(sy).astype(int)
    fx = (sx - x0)[..., None]
    fy = (sy - y0)[..., None]
    out = np.zeros(sx.shape + (img.shape[2],))
    for dy, wy in ((0, 1 - fy), (1, fy)):
        for dx, wx in ((0, 1 - fx), (1, fx)):
            xi, yi = x0 + dx, y0 + dy
            ok = (xi >= 0) & (xi < w) & (yi >= 0) & (yi < h)
            v = img[np.clip(yi, 0, h - 1), np.clip(xi, 0, w - 1)] * ok[..., None]
            out += v * wx * wy
    return out


# ------------------------------------------------------------------------------------------------
# screen content: phosphor dot-matrix text, flat, then curved
# ------------------------------------------------------------------------------------------------
GW, GH = 1300, 980          # glass size (working px)
CELL = 16                   # one phosphor "pixel"


def text_mask(text, cell_h, cols, rows):
    """text rasterised to a cols x rows boolean grid, glyphs cell_h cells tall (cap height)"""
    ss = 6
    font = ImageFont.truetype(FONT, int(cell_h * ss * 1.38))
    l, t, r, b = font.getbbox(text)
    im = Image.new("L", (r - l + ss * 4, b - t + ss * 4), 0)
    ImageDraw.Draw(im).text((ss * 2 - l, ss * 2 - t), text, font=font, fill=255)
    w = int(np.ceil(im.width / ss))
    h = int(np.ceil(im.height / ss))
    im = im.resize((w, h), Image.BOX)
    return np.asarray(im, np.float64) / 255 > 0.45


def screen_content():
    cols, rows = GW // CELL, GH // CELL                  # 81 x 61
    grid = np.zeros((rows, cols, 3))
    green = np.array([0.22, 1.00, 0.36])
    white = np.array([0.93, 1.00, 0.95])
    m1 = text_mask("Retro", 14, cols, rows)
    m2 = text_mask("CRT", 22, cols, rows)
    gap = 2
    total = m1.shape[0] + gap + m2.shape[0]
    y1 = (rows - total) // 2 - 1
    x1 = (cols - m1.shape[1]) // 2
    y2 = y1 + m1.shape[0] + gap
    cur = 6                                              # terminal cursor "_" after "CRT"
    x2 = (cols - (m2.shape[1] + cur + 1)) // 2
    grid[y1:y1 + m1.shape[0], x1:x1 + m1.shape[1]][m1] = green
    grid[y2:y2 + m2.shape[0], x2:x2 + m2.shape[1]][m2] = white
    # cursor: a block on the baseline of "CRT"
    cb = y2 + m2.shape[0] - 3
    grid[cb - 2:cb, x2 + m2.shape[1] + 1:x2 + m2.shape[1] + 1 + cur] = green

    # each cell -> a soft rounded phosphor dot
    yy, xx = np.mgrid[0:CELL, 0:CELL].astype(np.float64) + 0.5
    dot = cover(sd_rrect(xx, yy, CELL / 2, CELL / 2, CELL * 0.46, CELL * 0.46, CELL * 0.22), 1.2)
    img = np.kron(grid, np.ones((CELL, CELL, 1))) * np.tile(dot, (rows, cols))[..., None]
    pad = np.zeros((GH, GW, 3))
    pad[:img.shape[0], :img.shape[1]] = img
    img = pad

    # bloom (two radii), dim phosphor background, chromatic aberration, scanlines
    glow = blur(img, 14) * 0.9 + blur(img, 60) * 0.55 + blur(img, 140) * 0.25
    bg = np.array([0.010, 0.030, 0.020])
    yy, xx = np.mgrid[0:GH, 0:GW].astype(np.float64)
    u, v = (xx - GW / 2) / (GW / 2), (yy - GH / 2) / (GH / 2)
    bgl = bg * (1.0 + 0.8 * np.exp(-(u * u + v * v) * 1.5))[..., None]
    out = bgl + img + glow
    shifted = out.copy()
    shifted[..., 0] = np.roll(out[..., 0], 3, axis=1)
    shifted[..., 2] = np.roll(out[..., 2], -3, axis=1)
    out = shifted
    period = 12
    row = yy % period
    scan = np.where(row < 4, 0.50, 1.0) * (1 - 0.06 * np.cos(row / period * 2 * np.pi))
    out *= scan[..., None]
    return out


def curve(content, k=0.085):
    """barrel distortion: output pixel -> sample the flat content further out"""
    h, w = content.shape[:2]
    yy, xx = np.mgrid[0:h, 0:w].astype(np.float64) + 0.5
    u, v = (xx - w / 2) / (w / 2), (yy - h / 2) / (h / 2)
    r2 = u * u + v * v
    s = 1 + k * r2
    su, sv = u * s, v * s
    out = sample(content, su * (w / 2) + w / 2 - 0.5, sv * (h / 2) + h / 2 - 0.5)
    vig = 1 - 0.55 * smooth(0.55, 1.35, np.sqrt(su * su * 0.9 + sv * sv))
    return out * vig[..., None]


# ------------------------------------------------------------------------------------------------
# the monitor
# ------------------------------------------------------------------------------------------------
def build():
    yy, xx = np.mgrid[0:N, 0:N].astype(np.float64) + 0.5
    cx = N / 2

    # room: deep blue-black, green light from the screen
    r = np.hypot(xx - cx, yy - 900) / N
    img = (np.array([0.012, 0.020, 0.034]) * (1 - 0.6 * r)[..., None]
           + np.array([0.05, 0.14, 0.09]) * np.exp(-(r / 0.42) ** 2)[..., None])

    # shadow on the desk
    sh = np.exp(-(((xx - cx) / 640) ** 2 + ((yy - 1800) / 46) ** 2))
    img = img * (1 - 0.75 * sh)[..., None]

    # stand: foot + neck
    d_foot = sd_rrect(xx, yy, cx, 1742, 420, 46, 44)
    t = np.clip((yy - 1696) / 92, 0, 1)[..., None]
    foot = np.array([0.20, 0.21, 0.23]) * (1 - t) + np.array([0.06, 0.065, 0.075]) * t
    foot = foot + (0.10 * (1 - smooth(0, 6, -d_foot)) * (yy < 1742))[..., None]
    img = over(img, foot, cover(d_foot))
    neck_hw = 150 + (yy - 1560) / 140 * 60
    d_neck = np.maximum(np.abs(xx - cx) - neck_hw, np.abs(yy - 1640) - 60)
    neck = np.array([0.075, 0.08, 0.09]) * (0.7 + 0.3 * np.clip((1640 - yy) / 60, 0, 1))[..., None]
    img = over(img, neck, cover(d_neck))

    # case
    C_CX, C_CY, C_HW, C_HH, C_R = cx, 910, 820, 650, 120
    d_case = sd_rrect(xx, yy, C_CX, C_CY, C_HW, C_HH, C_R)
    t = np.clip((yy - (C_CY - C_HH)) / (2 * C_HH), 0, 1)[..., None]
    case = np.array([0.150, 0.158, 0.175]) * (1 - t) + np.array([0.045, 0.048, 0.055]) * t
    rim = 1 - smooth(0, 26, -d_case)
    top = np.clip((C_CY - yy) / C_HH, -1, 1)
    case = case + (rim * (0.20 * np.maximum(top, 0) - 0.04 * np.maximum(-top, 0)))[..., None]
    sheen = np.exp(-(((xx - (cx - 380)) / 520) ** 2 + ((yy - (C_CY - 560)) / 90) ** 2)) * 0.08
    case = case + sheen[..., None]
    img = over(img, np.clip(case, 0, 1), cover(d_case))

    # bezel recess around the tube (inset: dark top, light bottom lip)
    G_CX, G_CY = cx, 850
    d_bez = sd_rrect(xx, yy, G_CX, G_CY, GW / 2 + 56, GH / 2 + 56, 96)
    lip = 1 - smooth(0, 22, -d_bez)
    vert = np.clip((yy - G_CY) / (GH / 2), -1, 1)
    bez = 0.055 + lip * (0.10 * np.maximum(vert, 0) - 0.04 * np.maximum(-vert, 0))
    img = over(img, (bez[..., None] * np.array([1.0, 1.0, 1.08])), cover(d_bez))

    # the tube
    content = curve(screen_content())
    d_gl = sd_rrect(xx, yy, G_CX, G_CY, GW / 2, GH / 2, 150)
    gx0, gy0 = int(G_CX - GW / 2), int(G_CY - GH / 2)
    full = np.zeros((N, N, 3))
    full[gy0:gy0 + GH, gx0:gx0 + GW] = content
    inner = smooth(0, 40, -d_gl)                          # glass edge falls into shadow
    full = full * (0.35 + 0.65 * inner)[..., None]
    # glass: soft glare top-left + a thin highlight along the top edge
    glare = np.exp(-(((xx - (G_CX - 360)) / 420) ** 2 + ((yy - (G_CY - 330)) / 170) ** 2)) * 0.10
    edge = np.exp(-((-d_gl - 14) / 6) ** 2) * np.clip((G_CY - yy) / (GH / 2), 0, 1) * 0.10
    full = full + (glare + edge)[..., None]
    img = over(img, np.clip(full, 0, 4), cover(d_gl))

    # screen light spilling onto the bezel / case
    lum = np.zeros((N, N, 3))
    lum[gy0:gy0 + GH, gx0:gx0 + GW] = content
    spill = blur(lum, 70) * 0.35
    ring = cover(d_bez + 0) * (1 - cover(d_gl - 2))
    img = img + spill * (ring * 0.9 + cover(d_case) * (1 - cover(d_bez)) * 0.25)[..., None]

    # chin: power button + green LED
    pb = np.hypot(xx - (cx + 640), yy - 1452)
    d_btn = pb - 34
    btn = np.array([0.13, 0.135, 0.15]) + (0.10 * np.clip((1452 - yy) / 34, -1, 1))[..., None] * 0.5
    img = over(img, np.clip(btn, 0, 1), cover(d_btn + 6) * 0.9)
    img = over(img, np.array([0.03, 0.03, 0.035]), cover(np.abs(d_btn) - 3) * 0.8)
    led = np.hypot(xx - (cx + 540), yy - 1452)
    img = over(img, np.array([0.55, 1.0, 0.6]), cover(led - 11))
    img = img + np.array([0.25, 1.0, 0.35]) * (np.exp(-(led / 34) ** 2) * 0.55)[..., None]

    # final tone: soft clip so the bloom saturates gracefully
    # tone-map luminance only, so the green stays saturated where the bloom is bright
    lum = img @ np.array([0.30, 0.59, 0.11])
    mapped = (1 - np.exp(-lum * 1.25)) / (1 - np.exp(-1.25))
    img = img * (mapped / np.maximum(lum, 1e-6))[..., None]
    over_ = np.clip(img.max(axis=2, keepdims=True) - 1, 0, None)
    img = img + over_ * 0.6                              # hot spots bleed toward white
    return np.clip(img, 0, 1)


def main():
    ap = argparse.ArgumentParser(description="build the RetroCRT logo")
    ap.add_argument("--out", default=os.path.normpath(os.path.join(HERE, "..", "branding")))
    args = ap.parse_args()
    os.makedirs(args.out, exist_ok=True)
    img = Image.fromarray((build() * 255 + 0.5).astype(np.uint8))
    big = img.resize((1024, 1024), Image.LANCZOS)
    big.save(os.path.join(args.out, "retrocrt_logo_1024.png"))
    small = img.resize((400, 400), Image.LANCZOS)
    small.save(os.path.join(args.out, "retrocrt_logo_400.png"))
    sheet = Image.new("RGB", (400 + 128 + 64 + 40, 400), (32, 34, 38))
    sheet.paste(small, (0, 0))
    sheet.paste(img.resize((128, 128), Image.LANCZOS), (420, 0))
    sheet.paste(img.resize((64, 64), Image.LANCZOS), (568, 0))
    sheet.save(os.path.join(args.out, "retrocrt_logo_preview.png"))
    print("wrote", args.out)


if __name__ == "__main__":
    main()
