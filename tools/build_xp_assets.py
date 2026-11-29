#!/usr/bin/env python3
"""
RetroCRT Windows XP taskbar media builder (Taskbar.lua).

Usage:  python build_xp_assets.py [--out DIR] [--preview DIR]      (numpy + Pillow)

Builds into ../Media:
  xp_bar.tga     8x32    Luna (blue) taskbar background: the 30 rows of the XP taskbar gradient
                         (rows 30-31 repeat row 29; Lua maps v 0..30/32)
  xp_tray.tga    8x32    notification area background, same framing
  xp_start.tga   128x64  the real XP "start" button (xp_src/start.png, 106x34, at the top-left;
                         row 34 / column 106 repeat the edge so bilinear never pulls in black;
                         Lua maps 0..106/128 x 0..34/64)
  xp_icons.tga   128x32  tray icon atlas: msn32 at (0,0) 32x32, volume16 at (40,8),
                         safely_remove16 at (72,8), security16 at (104,8) (Taskbar.lua ICONS)
  xp_wow.tga     32x32   the World of Warcraft application icon (taskbar button)

Sources (tools/xp_src, kept so this is re-runnable):
  start.png, volume16.png (690), safely_remove16.png (394), security16.png (229), msn32.png:
      Windows XP / MSN Messenger artwork as shipped in the winXP web clone
      (github.com/ShizukuIchi/winXP, src/assets/windowsIcons). Microsoft's art - personal use,
      do not redistribute.
  wow32.png: the icon resource of _forever_/Wow.exe (ExtractIconEx, 32x32).
  Gradients: the Luna taskbar / tray stops as used by the same clone (Footer/index.js).
The font is Windows' own Tahoma (Media/xp_font/tahoma.ttf, copied from C:\\Windows\\Fonts; same
personal-use note).
"""

import argparse
import os
import sys

import numpy as np
from PIL import Image

HERE = os.path.dirname(os.path.abspath(__file__))
SRC = os.path.join(HERE, "xp_src")
sys.path.insert(0, HERE)
from build_assets import bleed_rgb, rgba_u8, write_tga, read_tga  # noqa: E402

DEFAULT_OUT = os.path.normpath(os.path.join(HERE, "..", "Media"))

# (percent, hex) - CSS linear-gradient(to bottom, ...) of a 30 px tall bar
BAR_STOPS = [(0, "1f2f86"), (3, "3165c4"), (6, "3682e5"), (10, "4490e6"), (12, "3883e5"),
             (15, "2b71e0"), (18, "2663da"), (20, "235bd6"), (23, "2258d5"), (38, "2157d6"),
             (54, "245ddb"), (86, "2562df"), (89, "245fdc"), (92, "2158d4"), (95, "1d4ec0"),
             (98, "1941a5")]
TRAY_STOPS = [(1, "0c59b9"), (6, "139ee9"), (10, "18b5f2"), (14, "139beb"), (19, "1290e8"),
              (63, "0d8dea"), (81, "0d9ff1"), (88, "0f9eed"), (91, "119be9"), (94, "1392e2"),
              (97, "137ed7"), (100, "095bc9")]


def hexrgb(h):
    return np.array([int(h[i:i + 2], 16) for i in (0, 2, 4)], np.float64) / 255.0


def gradient_rows(stops, rows=30):
    pos = np.array([p for p, _ in stops], np.float64)
    cols = np.array([hexrgb(c) for _, c in stops])
    t = (np.arange(rows) + 0.5) / rows * 100.0
    return np.stack([np.interp(t, pos, cols[:, k]) for k in range(3)], 1)   # (rows, 3)


def tex_strip(stops):
    g = gradient_rows(stops, 30)
    rgb = np.zeros((32, 8, 3))
    rgb[:30] = g[:, None, :]
    rgb[30:] = g[29]
    return rgba_u8(rgb, np.ones((32, 8)))


def load(name):
    return np.asarray(Image.open(os.path.join(SRC, name)).convert("RGBA")).astype(np.float64) / 255.0


def place(canvas_w, canvas_h, items, pad_edges=False):
    """items: [(rgba float array, x, y)] -> uint8 RGBA with bled color in transparent texels"""
    rgb = np.zeros((canvas_h, canvas_w, 3))
    a = np.zeros((canvas_h, canvas_w))
    for img, x, y in items:
        h, w = img.shape[:2]
        rgb[y:y + h, x:x + w] = img[..., :3]
        a[y:y + h, x:x + w] = img[..., 3]
        if pad_edges:   # repeat the last row / column once (clamp for bilinear at the edge)
            if y + h < canvas_h:
                rgb[y + h, x:x + w] = img[-1, :, :3]
                a[y + h, x:x + w] = img[-1, :, 3]
            if x + w < canvas_w:
                rgb[y:y + h, x + w] = img[:, -1, :3]
                a[y:y + h, x + w] = img[:, -1, 3]
    return rgba_u8(bleed_rgb(np.clip(rgb, 0, 1), a), np.clip(a, 0, 1))


def tex_start():
    img = load("start.png")
    assert img.shape[:2] == (34, 106), img.shape
    return place(128, 64, [(img, 0, 0)], pad_edges=True)


def tex_icons():
    return place(128, 32, [(load("msn32.png"), 0, 0), (load("volume16.png"), 40, 8),
                           (load("safely_remove16.png"), 72, 8), (load("security16.png"), 104, 8)])


def tex_wow():
    img = load("wow32.png")
    assert img.shape[:2] == (32, 32), img.shape
    return place(32, 32, [(img, 0, 0)])


TEXTURES = [
    ("xp_bar.tga", lambda: tex_strip(BAR_STOPS), (8, 32)),
    ("xp_tray.tga", lambda: tex_strip(TRAY_STOPS), (8, 32)),
    ("xp_start.tga", tex_start, (128, 64)),
    ("xp_icons.tga", tex_icons, (128, 32)),
    ("xp_wow.tga", tex_wow, (32, 32)),
]


def main(argv=None):
    ap = argparse.ArgumentParser(description="build RetroCRT Windows XP taskbar media")
    ap.add_argument("--out", default=DEFAULT_OUT)
    ap.add_argument("--preview", metavar="DIR")
    args = ap.parse_args(argv)
    os.makedirs(args.out, exist_ok=True)
    bad = 0
    for name, build, (w, h) in TEXTURES:
        img = build()
        if img.shape[:2] != (h, w):
            raise RuntimeError(f"{name}: built {img.shape[1]}x{img.shape[0]}, want {w}x{h}")
        path = os.path.join(args.out, name)
        size = write_tga(path, img)
        _hdr, back, _n = read_tga(path)
        ok = np.array_equal(back, img)
        bad += not ok
        print(f"wrote {name:13s} {w:4d}x{h:<3d} {size:7d} bytes  {'OK' if ok else 'READBACK MISMATCH'}")
        if args.preview:
            os.makedirs(args.preview, exist_ok=True)
            f = img.astype(np.float64) / 255.0
            bg = np.array([0.95, 0.0, 0.95])
            out = f[..., :3] * f[..., 3:4] + bg * (1 - f[..., 3:4])
            k = max(1, 256 // max(w, h))
            Image.fromarray((out * 255 + 0.5).astype(np.uint8)).resize((w * k, h * k), Image.NEAREST).save(
                os.path.join(args.preview, name.replace(".tga", ".png")))
    return 1 if bad else 0


if __name__ == "__main__":
    sys.exit(main())
