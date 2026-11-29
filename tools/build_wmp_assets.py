#!/usr/bin/env python3
"""
RetroCRT - Windows Media Player 10 media builder (WMP.lua).

Usage:  python build_wmp_assets.py [--out DIR] [--preview DIR] [--music DIR]   (numpy + Pillow + soundfile)

Builds into ../Media (32-bit uncompressed TGA, power-of-two, straight alpha, bled RGB):
  wmp_ui.tga         512x256  skin atlas, drawn at 2x XP pixels (cells in UI below; WMP.lua mirrors them):
                              big glossy Play / Pause orbs, small glass transport button, white glyphs,
                              Luna tab pill, seek / volume thumbs, album-art note, WMP + My Music icons
  wmp_tabbar.tga       8x32   feature taskbar gradient (navy Luna gloss)
  wmp_ctrlbar.tga      8x64   transport bar gradient
  wmp_header.tga       8x32   list pane header gradient (silver-blue)
  wmp_vis_glow.tga    64x64   soft particle (white, alpha falloff)            -- visualizations, ADD
  wmp_vis_line.tga    64x32   sharp glowing line profile for Line regions (core passes)
  wmp_vis_beam.tga    64x32   wide soft profile for Line regions (glow passes)
  wmp_vis_ring.tga   256x256  thin glowing ring
  wmp_vis_swirl.tga  256x256  5-arm log-spiral swirl
  wmp_vis_petal.tga  256x256  flame / petal from the centre upwards (kaleidoscope wedge)
  wmp_vis_star.tga   256x256  12-ray starburst
  wmp_vis_cloud1.tga 256x256  nebula cloud (fbm), round window
  wmp_vis_cloud2.tga 256x256  second nebula cloud
  wmp_vis_mandala.tga 256x256 colour kaleidoscope (hues baked in)
  wmp_vis_bar.tga     16x64   spectrum bar (glossy cylinder, white, tinted in Lua)
  wmp_silence.ogg     1 s     silent loop: PlayMusic() of it mutes the zone music while WMP plays

--music DIR: a folder of the game's classic music MP3s named <FileDataID>.mp3 (downloaded from
wago.tools for analysis only, never shipped). For each track of WMPLibrary.lua's soundtrack list the
builder measures a 4-band loudness envelope (bass / low-mid / high-mid / treble, 10 frames per
second, base64 0..63) and writes them into WMP.lua between "-- BEGIN GENERATED ENVELOPES" and
"-- END GENERATED ENVELOPES", so the visualizations follow the real music.

Sources (tools/wmp_src): wmp32.png / wmp16.png (icon 846) and mymusic32.png (icon 550) from the
winXP web clone (github.com/ShizukuIchi/winXP, src/assets/windowsIcons) - Microsoft art, personal
use only, do not redistribute. Everything else is drawn here (supersampled SDF canvas).
"""

import argparse
import math
import os
import re
import sys

import numpy as np
from PIL import Image, ImageFilter

HERE = os.path.dirname(os.path.abspath(__file__))
SRC = os.path.join(HERE, "wmp_src")
ADDON = os.path.normpath(os.path.join(HERE, ".."))
sys.path.insert(0, HERE)
from build_assets import (Canvas, bleed_rgb, rgba_u8, write_tga, read_tga, sd_circle,  # noqa: E402
                          sd_rrect, sd_capsule, smoothstep, grid)

DEFAULT_OUT = os.path.join(ADDON, "Media")


def hexrgb(h):
    return np.array([int(h[i:i + 2], 16) for i in (0, 2, 4)], np.float64) / 255.0


def stops_at(t, stops):
    """t: array 0..1 -> rgb array via (pos, hex) stops"""
    pos = np.array([p for p, _ in stops], np.float64)
    cols = np.array([hexrgb(c) for _, c in stops])
    t = np.clip(t, 0, 1)
    return np.stack([np.interp(t, pos, cols[:, k]) for k in range(3)], -1)


def strip(stops, rows, w=8):
    t = (np.arange(rows) + 0.5) / rows
    g = stops_at(t, stops)
    rgb = np.broadcast_to(g[:, None, :], (rows, w, 3))
    return rgba_u8(rgb, np.ones((rows, w)))


# ------------------------------------------------------------------------------------------------
# SDF helpers
# ------------------------------------------------------------------------------------------------
def sd_poly(x, y, pts):
    """exact signed distance to a polygon (negative inside), pts = [(x, y), ...]"""
    pts = [(float(a), float(b)) for a, b in pts]
    d = (x - pts[0][0]) ** 2 + (y - pts[0][1]) ** 2
    s = np.ones_like(x)
    n = len(pts)
    j = n - 1
    for i in range(n):
        vix, viy = pts[i]
        vjx, vjy = pts[j]
        ex, ey = vjx - vix, vjy - viy
        wx, wy = x - vix, y - viy
        t = np.clip((wx * ex + wy * ey) / (ex * ex + ey * ey), 0, 1)
        bx, by = wx - ex * t, wy - ey * t
        d = np.minimum(d, bx * bx + by * by)
        c1 = y >= viy
        c2 = y < vjy
        c3 = ex * wy > ey * wx
        flip = (c1 & c2 & c3) | (~c1 & ~c2 & ~c3)
        s = np.where(flip, -s, s)
        j = i
    return s * np.sqrt(d)


def sd_ellipse_approx(x, y, cx, cy, rx, ry):
    k = np.hypot((x - cx) / rx, (y - cy) / ry)
    return (k - 1.0) * min(rx, ry)


def sd_ring(x, y, cx, cy, r, th):
    return np.abs(np.hypot(x - cx, y - cy) - r) - th


def union(*ds):
    d = ds[0]
    for e in ds[1:]:
        d = np.minimum(d, e)
    return d


def subtract(a, b):
    return np.maximum(a, -b)


class Atlas:
    def __init__(self, w, h):
        self.w, self.h = w, h
        self.rgb = np.zeros((h, w, 3))
        self.a = np.zeros((h, w))

    def put(self, img_u8, x, y):
        f = img_u8.astype(np.float64) / 255.0
        h, w = f.shape[:2]
        self.rgb[y:y + h, x:x + w] = f[..., :3]
        self.a[y:y + h, x:x + w] = f[..., 3]

    def result(self):
        return rgba_u8(bleed_rgb(np.clip(self.rgb, 0, 1), self.a), np.clip(self.a, 0, 1))


def load_png(name):
    return (np.asarray(Image.open(os.path.join(SRC, name)).convert("RGBA")).astype(np.float64))


# ------------------------------------------------------------------------------------------------
# skin pieces (all at 2x XP pixels)
# ------------------------------------------------------------------------------------------------
def glyph_layer(cv, d, shadow=True, col=(1, 1, 1)):
    if shadow:
        # soft drop shadow 1 XP px down-right: re-evaluate by shifting the coverage
        sh = np.roll(np.roll(cv.cover(d - 0.6), int(cv.ss * 1.6), 0), int(cv.ss * 1.0), 1)
        cv.over((0.02, 0.05, 0.18), sh * 0.55)
    cv.over(col, cv.cover(d))


def orb(S, glyph=None):
    cv = Canvas(S, S, ss=6)
    x, y = cv.x, cv.y
    c = S / 2.0
    R = S / 2.0 - 1.5
    # dark outline + silver rim
    d_out = sd_circle(x, y, c, c, R)
    cv.over((0.04, 0.10, 0.28), cv.cover(d_out))
    d_rim = sd_circle(x, y, c, c, R - 1.2)
    t = (y - (c - R)) / (2 * R)
    rim = stops_at(t, [(0, "ffffff"), (0.35, "dfe7f4"), (0.6, "9eadc8"), (1, "56688e")])
    cv.over(rim, cv.cover(d_rim))
    # blue orb
    Ri = R * 0.84
    d_in = sd_circle(x, y, c, c, Ri)
    ti = (y - (c - Ri)) / (2 * Ri)
    body = stops_at(ti, [(0, "9fd2ff"), (0.30, "3d8df5"), (0.62, "0c48c4"), (0.82, "0a3aa8"), (1, "2a8cf0")])
    # bottom glow
    glow = np.exp(-(((x - c) / (Ri * 0.75)) ** 2 + ((y - (c + Ri * 0.78)) / (Ri * 0.45)) ** 2))
    body = body * (1 - glow[..., None] * 0.7) + hexrgb("6fe0ff") * (glow[..., None] * 0.7)
    cin = cv.cover(d_in)
    cv.over(body, cin)
    # inner shade ring (depth)
    rr = np.hypot(x - c, y - c) / Ri
    cv.over((0.0, 0.05, 0.25), cin * smoothstep(0.78, 1.0, rr) * 0.45)
    # gloss
    d_g = sd_ellipse_approx(x, y, c, c - Ri * 0.42, Ri * 0.74, Ri * 0.50)
    tg = (y - (c - Ri * 0.92)) / (Ri * 1.0)
    galpha = np.clip(0.88 - tg * 0.85, 0, 1)
    cv.over((1, 1, 1), np.clip(0.5 - d_g / 2.0, 0, 1) * galpha * cin)
    if glyph == "play":
        g = S / 96.0
        d = sd_poly(x, y, [(c - 12 * g, c - 19 * g), (c - 12 * g, c + 19 * g), (c + 20 * g, c)]) - 2.0 * g
        glyph_layer(cv, d)
    elif glyph == "pause":
        g = S / 96.0
        d = union(sd_rrect(x, y, c - 9 * g, c, 5.5 * g, 17 * g, 2 * g),
                  sd_rrect(x, y, c + 9 * g, c, 5.5 * g, 17 * g, 2 * g))
        glyph_layer(cv, d)
    return cv.resolve()


def small_button(S):
    cv = Canvas(S, S, ss=6)
    x, y = cv.x, cv.y
    c = S / 2.0
    R = S / 2.0 - 1.5
    cv.over((0.03, 0.08, 0.22), cv.cover(sd_circle(x, y, c, c, R)))
    t = (y - (c - R)) / (2 * R)
    rim = stops_at(t, [(0, "f4f7fd"), (0.45, "b7c4da"), (1, "4d5f85")])
    cv.over(rim, cv.cover(sd_circle(x, y, c, c, R - 1.2)))
    Ri = R * 0.80
    din = sd_circle(x, y, c, c, Ri)
    ti = (y - (c - Ri)) / (2 * Ri)
    body = stops_at(ti, [(0, "5a82c8"), (0.45, "1a3a86"), (0.75, "0b1f58"), (1, "2456b0")])
    cin = cv.cover(din)
    cv.over(body, cin)
    d_g = sd_ellipse_approx(x, y, c, c - Ri * 0.45, Ri * 0.72, Ri * 0.45)
    tg = (y - (c - Ri)) / Ri
    cv.over((1, 1, 1), np.clip(0.5 - d_g / 2.0, 0, 1) * np.clip(0.55 - tg * 0.6, 0, 1) * cin)
    return cv.resolve()


def glyph(S, kind):
    cv = Canvas(S, S, ss=6)
    x, y = cv.x, cv.y
    c = S / 2.0
    g = S / 40.0
    if kind == "stop":
        d = sd_rrect(x, y, c, c, 8 * g, 8 * g, 1.5 * g)
    elif kind == "next":
        d = union(sd_poly(x, y, [(c - 11 * g, c - 9 * g), (c - 11 * g, c + 9 * g), (c, c)]),
                  sd_poly(x, y, [(c - 1 * g, c - 9 * g), (c - 1 * g, c + 9 * g), (c + 9 * g, c)]),
                  sd_rrect(x, y, c + 11 * g, c, 1.6 * g, 9 * g, 0.5 * g))
    elif kind in ("vol", "mute"):
        body = union(sd_rrect(x, y, c - 9 * g, c, 3.5 * g, 4.5 * g, 0.8 * g),
                     sd_poly(x, y, [(c - 7 * g, c - 4.5 * g), (c + 1 * g, c - 11 * g),
                                    (c + 1 * g, c + 11 * g), (c - 7 * g, c + 4.5 * g)]))
        if kind == "vol":
            ang = np.arctan2(y - c, x - (c + 1 * g))
            wedge = np.abs(ang) < 0.95
            w1 = np.where(wedge, sd_ring(x, y, c + 1 * g, c, 6.5 * g, 1.4 * g), 1e3)
            w2 = np.where(wedge, sd_ring(x, y, c + 1 * g, c, 12 * g, 1.4 * g), 1e3)
            d = union(body, w1, w2)
        else:
            d = union(body, sd_capsule(x, y, c + 6 * g, c - 5 * g, c + 15 * g, c + 5 * g, 1.6 * g),
                      sd_capsule(x, y, c + 6 * g, c + 5 * g, c + 15 * g, c - 5 * g, 1.6 * g))
    elif kind == "shuffle":
        d = union(sd_capsule(x, y, c - 13 * g, c - 7 * g, c + 7 * g, c + 7 * g, 1.6 * g),
                  sd_capsule(x, y, c - 13 * g, c + 7 * g, c + 7 * g, c - 7 * g, 1.6 * g),
                  sd_poly(x, y, [(c + 5 * g, c - 12 * g), (c + 15 * g, c - 7 * g), (c + 5 * g, c - 2 * g)]),
                  sd_poly(x, y, [(c + 5 * g, c + 2 * g), (c + 15 * g, c + 7 * g), (c + 5 * g, c + 12 * g)]))
    elif kind == "repeat":
        ring = sd_rrect(x, y, c, c, 12 * g, 7.5 * g, 7 * g)
        ann = np.maximum(ring, -(ring + 3.0 * g))
        gap = sd_rrect(x, y, c + 4 * g, c - 7.5 * g, 4 * g, 3 * g, 0)
        ann = np.maximum(ann, -gap)
        d = union(ann, sd_poly(x, y, [(c - 1 * g, c - 13 * g), (c + 7 * g, c - 7.5 * g), (c - 1 * g, c - 2 * g)]))
    elif kind == "full":
        parts = []
        for sx in (-1, 1):
            for sy in (-1, 1):
                cx, cy = c + sx * 10 * g, c + sy * 8 * g
                parts.append(sd_capsule(x, y, cx, cy, cx - sx * 6 * g, cy, 1.4 * g))
                parts.append(sd_capsule(x, y, cx, cy, cx, cy - sy * 5 * g, 1.4 * g))
        d = union(*parts)
    elif kind == "visnext":
        d = sd_poly(x, y, [(c - 4 * g, c - 7 * g), (c - 4 * g, c + 7 * g), (c + 5 * g, c)]) - 0.6 * g
    elif kind == "down":
        d = sd_poly(x, y, [(c - 7 * g, c - 3 * g), (c + 7 * g, c - 3 * g), (c, c + 5 * g)]) - 0.4 * g
    else:
        raise ValueError(kind)
    glyph_layer(cv, d, shadow=kind not in ("visnext", "down"))
    return cv.resolve()


def pill(w, h):
    cv = Canvas(w, h, ss=4)
    x, y = cv.x, cv.y
    r = h * 0.30
    d = sd_rrect(x, y, w / 2, h / 2, w / 2 - 1, h / 2 - 1, r)
    t = (y - 1) / (h - 2)
    cv.over(hexrgb("bcd6ff"), cv.cover(d))
    din = sd_rrect(x, y, w / 2, h / 2, w / 2 - 2.6, h / 2 - 2.6, r - 1.6)
    body = stops_at(t, [(0, "8fbdf8"), (0.48, "4a86e4"), (0.52, "2e66cf"), (1, "3f86e8")])
    cin = cv.cover(din)
    cv.over(body, cin)
    cv.over((1, 1, 1), cin * np.clip(0.42 - t * 0.8, 0, 1))
    return cv.resolve()


def thumb(S, blue=False):
    cv = Canvas(S, S, ss=6)
    x, y = cv.x, cv.y
    c = S / 2.0
    R = S / 2.0 - 2
    cv.over((0.05, 0.10, 0.25), cv.cover(sd_circle(x, y, c, c, R)) * 0.9)
    t = (y - (c - R)) / (2 * R)
    body = stops_at(t, [(0, "ffffff"), (0.5, "c7d3e8"), (1, "6f84ac")]) if not blue else \
        stops_at(t, [(0, "c8e6ff"), (0.5, "3e8cf0"), (1, "1650c0")])
    cin = cv.cover(sd_circle(x, y, c, c, R - 1.3))
    cv.over(body, cin)
    d_g = sd_ellipse_approx(x, y, c, c - R * 0.4, R * 0.6, R * 0.38)
    cv.over((1, 1, 1), np.clip(0.5 - d_g / 2.0, 0, 1) * 0.6 * cin)
    return cv.resolve()


def art_note(S):
    """album-art placeholder: blue gradient tile with a beamed pair of eighth notes"""
    cv = Canvas(S, S, ss=4)
    x, y = cv.x, cv.y
    t = y / S
    cv.over(stops_at(t, [(0, "3b6fc8"), (0.6, "143a8c"), (1, "0b2460")]), np.ones_like(x))
    rr = np.hypot(x - S * 0.3, y - S * 0.25) / S
    cv.over((0.6, 0.8, 1.0), np.clip(0.35 - rr, 0, 1) * 0.9)
    g = S / 96.0
    note = union(sd_ellipse_approx(x, y, 34 * g, 66 * g, 9 * g, 6.5 * g),
                 sd_ellipse_approx(x, y, 64 * g, 60 * g, 9 * g, 6.5 * g),
                 sd_rrect(x, y, 42 * g, 44 * g, 1.6 * g, 22 * g, 0.5 * g),
                 sd_rrect(x, y, 72 * g, 38 * g, 1.6 * g, 22 * g, 0.5 * g),
                 sd_poly(x, y, [(40.4 * g, 22 * g), (73.6 * g, 16 * g), (73.6 * g, 25 * g), (40.4 * g, 31 * g)]))
    sh = np.roll(np.roll(cv.cover(note), int(2 * g * cv.ss), 0), int(2 * g * cv.ss), 1)
    cv.over((0, 0.05, 0.2), sh * 0.5)
    cv.over(stops_at(y / S, [(0, "ffffff"), (1, "a8c8f0")]), cv.cover(note))
    return cv.resolve()


# atlas cells (x, y, w, h) in wmp_ui.tga - WMP.lua's UI table uses the same numbers
UI = {
    "play": (0, 0, 96, 96), "pause": (96, 0, 96, 96), "btn": (192, 0, 64, 64),
    "stop": (256, 0, 40, 40), "prev": (296, 0, 40, 40), "next": (336, 0, 40, 40),
    "vol": (376, 0, 40, 40), "mute": (416, 0, 40, 40), "shuffle": (456, 0, 40, 40),
    "repeat": (256, 40, 40, 40), "full": (296, 40, 40, 40), "visprev": (336, 40, 40, 40),
    "visnext": (376, 40, 40, 40), "down": (416, 40, 40, 40),
    "pill": (0, 96, 128, 48), "thumb": (128, 96, 32, 32), "vthumb": (160, 96, 32, 32),
    "art": (192, 96, 96, 96), "wmp32": (292, 96, 32, 32), "wmp16": (328, 96, 16, 16),
    "music32": (348, 96, 32, 32),                    # 4 px gutter after the opaque art tile
}


def tex_ui():
    at = Atlas(512, 256)
    at.put(orb(96, "play"), 0, 0)
    at.put(orb(96, "pause"), 96, 0)
    at.put(small_button(64), 192, 0)
    for k in ("stop", "next", "vol", "mute", "shuffle", "repeat", "full", "visnext", "down"):
        x, y, w, h = UI[k]
        at.put(glyph(40, k), x, y)
    for k, src in (("prev", "next"), ("visprev", "visnext")):      # mirrored twins
        x, y, w, h = UI[k]
        at.put(np.ascontiguousarray(glyph(40, src)[:, ::-1]), x, y)
    at.put(pill(128, 48), 0, 96)
    at.put(thumb(32), 128, 96)
    at.put(thumb(32, blue=True), 160, 96)
    at.put(art_note(96), 192, 96)
    for key, name in (("wmp32", "wmp32.png"), ("wmp16", "wmp16.png"), ("music32", "mymusic32.png")):
        x, y, w, h = UI[key]
        img = load_png(name)
        assert img.shape[:2] == (h, w), (name, img.shape)
        at.rgb[y:y + h, x:x + w] = img[..., :3] / 255.0
        at.a[y:y + h, x:x + w] = img[..., 3] / 255.0
    return at.result()


# ------------------------------------------------------------------------------------------------
# visualization textures (white RGB, shape in alpha, for ADD) - all fade to 0 inside the inscribed
# circle so SetRotation never shows a clamped edge
# ------------------------------------------------------------------------------------------------
def polar(S):
    x, y = grid(S, S)
    u = (x - S / 2) / (S / 2)
    v = (y - S / 2) / (S / 2)
    return u, v, np.hypot(u, v), np.arctan2(v, u)


def white(a):
    a = np.clip(a, 0, 1)
    return rgba_u8(np.ones(a.shape + (3,)), a)


def tex_glow(S=64):
    _, _, r, _ = polar(S)
    return white(np.exp(-5.0 * r * r) * (1 - smoothstep(0.82, 1.0, r)))


def tex_line(w=64, h=32):
    _, y = grid(w, h)
    v = (y / h - 0.5) * 2
    a = np.exp(-(v / 0.22) ** 2) * 0.85 + np.exp(-(v / 0.55) ** 2) * 0.30
    a = a * (1 - smoothstep(0.85, 1.0, np.abs(v)))
    return white(a)


def tex_beam(w=64, h=32):
    """wide soft glow across the thickness (glow passes of Line regions)"""
    _, y = grid(w, h)
    v = (y / h - 0.5) * 2
    a = np.exp(-(v / 0.45) ** 2) * (1 - smoothstep(0.80, 1.0, np.abs(v)))
    return white(a)


def tex_ring(S=256):
    _, _, r, _ = polar(S)
    a = np.exp(-((r - 0.80) / 0.035) ** 2) + 0.35 * np.exp(-((r - 0.80) / 0.12) ** 2)
    return white(a * (1 - smoothstep(0.93, 1.0, r)))


def tex_swirl(S=256):
    _, _, r, th = polar(S)
    arms = 0.5 + 0.5 * np.cos(5 * th + 7.0 * np.log(r + 0.05))
    a = arms ** 3 * smoothstep(0.0, 0.25, r) * (1 - smoothstep(0.6, 0.98, r))
    a += np.exp(-(r / 0.18) ** 2) * 0.6
    return white(a)


def tex_petal(S=256):
    u, v, r, th = polar(S)
    # petal along -v (up): width grows then closes at r~0.95
    t = np.clip(-v, 0, 1)
    width = 0.33 * np.sin(np.pi * np.clip(t / 0.95, 0, 1)) ** 0.8 + 1e-3
    core = np.exp(-(u / width) ** 2 * 2.2) * (v < 0.02) * (1 - smoothstep(0.80, 0.97, t))
    vein = np.exp(-(u / (width * 0.25)) ** 2) * 0.5 * (v < 0)
    a = (core * (0.45 + 0.55 * t) + vein * (1 - t)) * (1 - smoothstep(0.92, 1.0, r))
    a = a * smoothstep(0.05, 0.40, t)          # hollow centre: 12-24 petals overlap there (ADD)
    return white(a)


def tex_star(S=256):
    _, _, r, th = polar(S)
    rays = (0.5 + 0.5 * np.cos(12 * th)) ** 10 + 0.6 * (0.5 + 0.5 * np.cos(6 * th + 0.26)) ** 16
    a = rays * np.exp(-r * 2.2) * (1 - smoothstep(0.85, 0.99, r)) + np.exp(-(r / 0.12) ** 2)
    return white(a)


def fbm(S, seed, octaves=6):
    rng = np.random.default_rng(seed)
    acc = np.zeros((S, S))
    amp, tot = 1.0, 0.0
    for o in range(octaves):
        n = 2 ** (o + 2)
        g = rng.random((n + 1, n + 1))
        im = Image.fromarray((g * 255).astype(np.uint8)).resize((S, S), Image.BICUBIC)
        acc += np.asarray(im).astype(np.float64) / 255.0 * amp
        tot += amp
        amp *= 0.55
    acc /= tot
    return (acc - acc.min()) / (acc.max() - acc.min())


def tex_cloud(seed, S=256):
    _, _, r, _ = polar(S)
    n = fbm(S, seed, octaves=5)
    n = np.asarray(Image.fromarray((n * 255).astype(np.uint8)).filter(ImageFilter.GaussianBlur(3))) / 255.0
    n = (n - n.min()) / (n.max() - n.min())
    a = smoothstep(0.25, 0.9, n) ** 1.2 * (1 - smoothstep(0.35, 0.97, r)) * 1.2
    return white(a)


def tex_mandala(S=256):
    _, _, r, th = polar(S)
    k = 8
    thm = np.abs(((th / (2 * np.pi) * k) % 1.0) - 0.5) * 2      # mirrored wedge 0..1
    hue = (thm * 0.35 + r * 1.6) % 1.0
    h6 = hue * 6
    rgb = np.stack([np.clip(np.abs(h6 - 3) - 1, 0, 1), np.clip(2 - np.abs(h6 - 2), 0, 1),
                    np.clip(2 - np.abs(h6 - 4), 0, 1)], -1)
    petals = (0.5 + 0.5 * np.cos(thm * np.pi * 3 + r * 18)) ** 2
    rings = 0.5 + 0.5 * np.cos(r * 30)
    a = (0.25 + 0.75 * petals * rings) * (1 - smoothstep(0.75, 0.98, r)) * smoothstep(0.0, 0.08, r)
    a = np.clip(a, 0, 1)
    return rgba_u8(bleed_rgb(rgb, a), a)


def tex_bar(w=16, h=64):
    x, y = grid(w, h)
    u = x / w
    shade = 0.62 + 0.38 * np.sin(np.pi * u) ** 0.7
    rgb = np.broadcast_to(shade[..., None], (h, w, 3))
    return rgba_u8(rgb, np.ones((h, w)))


TAB_STOPS = [(0, "4a7fdb"), (0.08, "2b61c6"), (0.45, "123f9d"), (0.55, "0d3488"), (1, "0a2a74")]
CTRL_STOPS = [(0, "5b86d6"), (0.04, "2c58b0"), (0.30, "143a88"), (0.52, "0b2a6e"), (0.54, "08225e"),
              (1, "0f3784")]
HEAD_STOPS = [(0, "ffffff"), (0.5, "e3ebf8"), (0.52, "d3dff3"), (1, "c2d3ee")]

TEXTURES = [
    ("wmp_ui.tga", tex_ui, (512, 256)),
    ("wmp_tabbar.tga", lambda: strip(TAB_STOPS, 32), (8, 32)),
    ("wmp_ctrlbar.tga", lambda: strip(CTRL_STOPS, 64), (8, 64)),
    ("wmp_header.tga", lambda: strip(HEAD_STOPS, 32), (8, 32)),
    ("wmp_vis_glow.tga", tex_glow, (64, 64)),
    ("wmp_vis_line.tga", tex_line, (64, 32)),
    ("wmp_vis_beam.tga", tex_beam, (64, 32)),
    ("wmp_vis_ring.tga", tex_ring, (256, 256)),
    ("wmp_vis_swirl.tga", tex_swirl, (256, 256)),
    ("wmp_vis_petal.tga", tex_petal, (256, 256)),
    ("wmp_vis_star.tga", tex_star, (256, 256)),
    ("wmp_vis_cloud1.tga", lambda: tex_cloud(7), (256, 256)),
    ("wmp_vis_cloud2.tga", lambda: tex_cloud(23), (256, 256)),
    ("wmp_vis_mandala.tga", tex_mandala, (256, 256)),
    ("wmp_vis_bar.tga", tex_bar, (16, 64)),
]


# ------------------------------------------------------------------------------------------------
# audio: silence loop + loudness envelopes of the soundtrack
# ------------------------------------------------------------------------------------------------
def write_silence(path):
    import soundfile as sf
    sf.write(path, np.zeros(22050, np.float32), 22050, format="OGG", subtype="VORBIS")
    return os.path.getsize(path)


B64 = "0123456789ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz+/"
BANDS = [(20, 160), (160, 700), (700, 3000), (3000, 11000)]
FPS = 10


def envelope(path):
    import soundfile as sf
    y, sr = sf.read(path, dtype="float32", always_2d=True)
    y = y.mean(axis=1)
    hop = sr // FPS
    win = hop * 2
    n = max(1, (len(y) - win) // hop + 1)
    w = np.hanning(win)
    freqs = np.fft.rfftfreq(win, 1.0 / sr)
    out = np.zeros((n, len(BANDS)))
    for i in range(n):
        seg = y[i * hop:i * hop + win]
        if len(seg) < win:
            seg = np.pad(seg, (0, win - len(seg)))
        sp = np.abs(np.fft.rfft(seg * w)) ** 2
        for b, (lo, hi) in enumerate(BANDS):
            m = (freqs >= lo) & (freqs < hi)
            out[i, b] = sp[m].sum()
    db = 10 * np.log10(out + 1e-12)
    res = np.zeros_like(db)
    for b in range(len(BANDS)):
        top = np.percentile(db[:, b], 99)
        res[:, b] = np.clip((db[:, b] - (top - 30.0)) / 30.0, 0, 1)    # 30 dB window under the peak
    q = np.clip(np.round(res * 63), 0, 63).astype(int)
    return "".join(B64[v] for row in q for v in row), n


def write_envelopes(music_dir):
    lib = open(os.path.join(ADDON, "WMPLibrary.lua"), encoding="utf-8").read()
    fids = [int(m) for m in re.findall(r"fid\s*=\s*(\d+)", lib)]
    lines = []
    for fid in fids:
        p = os.path.join(music_dir, f"{fid}.mp3")
        if not os.path.exists(p):
            print("  no mp3 for", fid)
            continue
        s, n = envelope(p)
        lines.append(f'ENV[{fid}] = "{s}"')
        print(f"  envelope {fid}: {n} frames")
    wmp = os.path.join(ADDON, "WMP.lua")
    src = open(wmp, encoding="utf-8").read()
    a = src.index("-- BEGIN GENERATED ENVELOPES")
    b = src.index("-- END GENERATED ENVELOPES")
    a = src.index("\n", a) + 1
    src = src[:a] + "\n".join(lines) + "\n" + src[b:]
    with open(wmp, "w", encoding="utf-8", newline="\n") as f:
        f.write(src)
    print(f"wrote {len(lines)} envelopes into WMP.lua")


def main(argv=None):
    ap = argparse.ArgumentParser(description="build RetroCRT Windows Media Player media")
    ap.add_argument("--out", default=DEFAULT_OUT)
    ap.add_argument("--preview", metavar="DIR")
    ap.add_argument("--music", metavar="DIR", help="folder of <FileDataID>.mp3 to analyse")
    ap.add_argument("--files", nargs="*")
    args = ap.parse_args(argv)
    os.makedirs(args.out, exist_ok=True)
    bad = 0
    for name, build, (w, h) in TEXTURES:
        if args.files and name not in args.files:
            continue
        img = build()
        if img.shape[:2] != (h, w):
            raise RuntimeError(f"{name}: built {img.shape[1]}x{img.shape[0]}, want {w}x{h}")
        path = os.path.join(args.out, name)
        size = write_tga(path, img)
        _hdr, back, _n = read_tga(path)
        ok = np.array_equal(back, img)
        bad += not ok
        print(f"wrote {name:20s} {w:4d}x{h:<4d} {size:7d} bytes  {'OK' if ok else 'READBACK MISMATCH'}")
        if args.preview:
            os.makedirs(args.preview, exist_ok=True)
            f = img.astype(np.float64) / 255.0
            yy, xx = np.mgrid[0:h, 0:w]
            chk = np.where(((xx // 8 + yy // 8) % 2)[..., None] == 0, 0.25, 0.32)
            out = f[..., :3] * f[..., 3:4] + chk * (1 - f[..., 3:4])
            k = max(1, 512 // max(w, h))
            Image.fromarray((np.clip(out, 0, 1) * 255 + 0.5).astype(np.uint8)).resize(
                (w * k, h * k), Image.NEAREST).save(os.path.join(args.preview, name.replace(".tga", ".png")))
    if not args.files or "wmp_silence.ogg" in args.files:
        print("wrote wmp_silence.ogg", write_silence(os.path.join(args.out, "wmp_silence.ogg")), "bytes")
    if args.music:
        write_envelopes(args.music)
    return 1 if bad else 0


if __name__ == "__main__":
    sys.exit(main())
