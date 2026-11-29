#!/usr/bin/env python3
"""
RetroCRT - Microsoft Paint (Windows XP) media builder (Paint.lua).

Usage:  python build_paint_assets.py [--out DIR] [--preview DIR]          (numpy + Pillow)

Builds into ../Media (32-bit uncompressed TGA, power-of-two, straight alpha, bled RGB):

  paint_ui.tga    256x256  atlas (coordinates in pixels, Paint.lua ATLAS table):
      (0,0)     16 tool icons 16x16, toolbox order: free-form select, select, eraser, fill,
                pick color, magnifier, pencil, brush, airbrush, text, line, curve, rectangle,
                polygon, ellipse, rounded rectangle (tool i at x = i*16)
      (0,16)    airbrush size options 72x24 (3 cells of 24x24)       WHITE + alpha (tinted in Lua)
      (80,16)   selection "opaque" option 34x21, (80,40) "transparent" option 34x21 (colour art)
      (120,16)  magnification options "1x 2x 6x 8x" 92x9           WHITE + alpha
      (216,16)  folder 16x16, (236,16) Paint 16x16, (216,40) Paint 32x32
      (0,64)    disc 64x64 (white, antialiased) - brush dots, small ellipse fills, round corners
      (0,128)   disc 128x128 - large ellipse fills
      (128,64)  airbrush spray stamps: 3 rows (diameter 9 / 16 / 24) x 4 variants, 32x32 cells,
                single white pixels (alpha 1) inside the circle, drawn NEAREST, tinted in Lua
  paint_dash.tga  8x8      selection marquee: 4 dark / 4 light texels along x (REPEAT)
  paint_dither.tga 8x8     pressed tool button face: 1-px checkerboard white / XP face #ECE9D8

Sources (tools/paint_src, kept so this is re-runnable):
  tools.png, options-airbrush-size.png, options-transparency.png, options-magnification.png:
      MS Paint toolbox art as recreated in jspaint (github.com/1j01/jspaint, images/classic, MIT
      code license; the pictures are Microsoft's Paint artwork) - Microsoft art, personal use.
  paint16.png, paint32.png, folder.png: Windows XP icons from the winXP web clone
      (github.com/ShizukuIchi/winXP, src/assets/windowsIcons 680 / folder) - Microsoft art,
      personal use, do not redistribute.
"""

import argparse
import os
import sys

import numpy as np
from PIL import Image

HERE = os.path.dirname(os.path.abspath(__file__))
SRC = os.path.join(HERE, "paint_src")
sys.path.insert(0, HERE)
from build_assets import bleed_rgb, write_tga, read_tga  # noqa: E402

DEFAULT_OUT = os.path.normpath(os.path.join(HERE, "..", "Media"))


def load(name):
    return np.asarray(Image.open(os.path.join(SRC, name)).convert("RGBA")).astype(np.float64) / 255.0


def to_rgba_u8(rgb, a):
    rgb = bleed_rgb(rgb, a)
    out = np.zeros(a.shape + (4,), np.uint8)
    out[..., :3] = np.clip(np.floor(rgb * 255 + 0.5), 0, 255)
    out[..., 3] = np.clip(np.floor(a * 255 + 0.5), 0, 255)
    return out


def whiten(img):
    """black-on-transparent art -> white RGB, alpha = darkness * alpha (tinted with SetVertexColor)"""
    a = img[..., 3] * (1.0 - img[..., :3].mean(axis=-1))
    return np.dstack([np.ones(a.shape + (3,)), a[..., None]])


def disc(S=64):
    y, x = np.mgrid[0:S, 0:S].astype(np.float64) + 0.5
    r = np.hypot(x - S / 2, y - S / 2)
    a = np.clip(S / 2 - r + 0.5, 0, 1)
    return np.dstack([np.ones((S, S, 3)), a[..., None]])


def spray(d, seed, cell=32):
    """single white pixels scattered inside a circle of diameter d, centred in the cell"""
    rng = np.random.default_rng(seed)
    out = np.zeros((cell, cell, 4))
    out[..., :3] = 1.0
    n = {9: 12, 16: 24, 24: 40}[d]
    c = cell / 2.0
    placed = 0
    while placed < n:
        x = rng.uniform(-d / 2, d / 2)
        y = rng.uniform(-d / 2, d / 2)
        if x * x + y * y > (d / 2) ** 2:
            continue
        px, py = int(np.floor(c + x)), int(np.floor(c + y))
        if out[py, px, 3] > 0:
            continue
        out[py, px, 3] = 1.0
        placed += 1
    return out


def build_ui():
    W = H = 256
    rgb = np.zeros((H, W, 3))
    a = np.zeros((H, W))

    def put(img, x, y):
        h, w = img.shape[:2]
        rgb[y:y + h, x:x + w] = img[..., :3]
        a[y:y + h, x:x + w] = img[..., 3]

    tools = load("tools.png")                 # 256x16
    put(tools, 0, 0)
    put(whiten(load("options-airbrush-size.png")), 0, 16)
    tr = load("options-transparency.png")     # 35x45: two framed yellow boxes
    yellow = (tr[..., 0] > 0.9) & (tr[..., 1] > 0.9) & (tr[..., 2] < 0.1)
    tr[yellow, 3] = 0.0
    for row in (1, 2, 19, 20, 21, 23, 24, 41, 42, 43):   # the yellow box's right frame column
        tr[row, 27, 3] = 0.0
    put(tr[1:22, 1:35], 80, 16)
    put(tr[23:44, 1:35], 80, 40)
    put(whiten(load("options-magnification.png")), 120, 16)
    put(load("folder.png"), 216, 16)
    put(load("paint16.png"), 236, 16)
    put(load("paint32.png"), 216, 40)
    put(disc(64), 0, 64)
    put(disc(128), 0, 128)
    for row, d in enumerate((9, 16, 24)):
        for v in range(4):
            put(spray(d, 1000 + row * 10 + v), 128 + v * 32, 64 + row * 32)
    return to_rgba_u8(rgb, a)


def build_dash():
    rgb = np.zeros((8, 8, 3))
    rgb[:, 4:] = 1.0
    return to_rgba_u8(rgb, np.ones((8, 8)))


def build_dither():
    y, x = np.mgrid[0:8, 0:8]
    face = np.array([0xEC, 0xE9, 0xD8]) / 255.0
    rgb = np.where(((x + y) % 2 == 0)[..., None], np.ones(3), face)
    return to_rgba_u8(rgb, np.ones((8, 8)))


FILES = {
    "paint_ui.tga": build_ui,
    "paint_dash.tga": build_dash,
    "paint_dither.tga": build_dither,
}


def main(argv=None):
    ap = argparse.ArgumentParser()
    ap.add_argument("--out", default=DEFAULT_OUT)
    ap.add_argument("--preview", default=None)
    args = ap.parse_args(argv)
    os.makedirs(args.out, exist_ok=True)
    for name, fn in FILES.items():
        img = fn()
        path = os.path.join(args.out, name)
        n = write_tga(path, img)
        _, back, _ = read_tga(path)
        assert back.shape == img.shape and (back == img).all(), name
        print(f"{name:18s} {img.shape[1]}x{img.shape[0]}  {n} bytes")
        if args.preview:
            os.makedirs(args.preview, exist_ok=True)
            im = Image.fromarray(img, "RGBA")
            bg = Image.new("RGBA", im.size, (255, 0, 255, 255))
            bg.alpha_composite(im)
            s = 3 if img.shape[0] > 8 else 16
            bg.resize((im.width * s, im.height * s), Image.NEAREST).save(
                os.path.join(args.preview, name.replace(".tga", ".png")))


if __name__ == "__main__":
    main()
