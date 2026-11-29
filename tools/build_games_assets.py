#!/usr/bin/env python3
"""
RetroCRT accessories & games media builder (Accessories.lua, Games.lua).

Usage:  python build_games_assets.py [--out DIR] [--preview DIR]      (numpy + Pillow)

Builds into ../Media:
  mine_atlas.tga  1024x256  Minesweeper sprites, every 1x pixel drawn as 4x4 texels (nearest), so the
                            GPU's bilinear filter keeps the pixel art sharp at any XP scale k <= 4.
                            1x layout (multiply by 4 for texels):
                              y=0  16x16 tiles, x = i*16: 0 covered, 1 open (0 / pressed), 2..9 open 1..8,
                                   10 flag, 11 "?" covered, 12 "?" pressed, 13 mine, 14 exploded mine,
                                   15 wrong flag
                              y=16 13x23 LED digits, x = i*13: 0..9, 10 "-"
                              y=40 24x24 face buttons, x = i*24: 0 smile, 1 "o" (ohh), 2 dead, 3 cool,
                                   4 smile pushed
  sol_cards.tga   2048x1024 Solitaire cards (cards.dll art, 71x96) drawn 2x (nearest). Cell 146x194,
                            card c at (c%14*146, c//14*194), 142x192 texels. c = suit*13 + rank
                            (suits clubs, diamonds, hearts, spades; rank 0 = ace .. 12 = king),
                            52..63 the 12 card backs, 64 "O" redeal slot, 65 "X" empty-stock slot,
                            66 the empty pile outline.
  mine_tick.ogg / mine_boom.ogg / mine_win.ogg   Minesweeper's Game > Sound effects (synthesised here:
                            the timer tick, the explosion, the little win tune).
  acc_icons.tga   128x64    application icons: 32x32 at y=0: notepad x0, calculator x32, minesweeper x64,
                            solitaire x96; 16x16 at y=32: notepad x0, calculator x16, cmd x32,
                            minesweeper x48, solitaire x64; cmd 32x32 at (96,32).

Sources (tools/games_src, kept so this is re-runnable):
  mine/*.png   Windows XP Minesweeper sprites as shipped in the winXP web clone
               (github.com/ShizukuIchi/winXP, src/assets/minesweeper).
  icons/*.png  XP icons from the same clone (src/assets/windowsIcons): 327 notepad, 74 calculator,
               56 command prompt, solitaire.png; mine-icon.png is the Minesweeper icon.
  cards/*.png  the cards.dll card faces / backs (71x96) as extracted by github.com/DualBrain/Solitaire
               (Solitaire/Png).
  All of it is Microsoft art - personal use only, do not redistribute.
Fonts (copied by hand from C:\\Windows\\Fonts, same note): Media/acc_font/lucon.ttf (Lucida Console:
Notepad's and the console's font), cour.ttf (Courier New).
"""

import argparse
import os
import sys

import numpy as np
from PIL import Image

HERE = os.path.dirname(os.path.abspath(__file__))
SRC = os.path.join(HERE, "games_src")
sys.path.insert(0, HERE)
from build_assets import bleed_rgb, rgba_u8, write_tga, read_tga  # noqa: E402

DEFAULT_OUT = os.path.normpath(os.path.join(HERE, "..", "Media"))

WHITE = (1.0, 1.0, 1.0)
FACE = (192 / 255, 192 / 255, 192 / 255)
SHADOW = (128 / 255, 128 / 255, 128 / 255)


def load(*parts):
    return np.asarray(Image.open(os.path.join(SRC, *parts)).convert("RGBA")).astype(np.float64) / 255.0


def over(dst, src, x=0, y=0):
    """alpha-composite float RGBA src onto float RGBA dst at (x, y) (in place)"""
    h, w = src.shape[:2]
    d = dst[y:y + h, x:x + w]
    a = src[..., 3:4]
    out_a = a + d[..., 3:4] * (1 - a)
    rgb = (src[..., :3] * a + d[..., :3] * d[..., 3:4] * (1 - a)) / np.maximum(out_a, 1e-6)
    d[..., :3] = rgb
    d[..., 3:4] = out_a
    return dst


def solid(w, h, c):
    img = np.zeros((h, w, 4))
    img[..., :3] = c
    img[..., 3] = 1
    return img


def bevel(img, width, tl, br):
    """raised/sunken border: top-left colour tl, bottom-right colour br, diagonal split in the corners"""
    h, w = img.shape[:2]
    for i in range(width):
        img[i, 0:w - i, :3] = tl          # top rows
        img[0:h - i, i, :3] = tl          # left cols
        img[h - 1 - i, i:w, :3] = br      # bottom rows
        img[i:h, w - 1 - i, :3] = br      # right cols
    return img


# ---------------------------------------------------------------------------------------------
# Minesweeper
# ---------------------------------------------------------------------------------------------
def tile_covered():
    return bevel(solid(16, 16, FACE), 2, WHITE, SHADOW)


def tile_open():
    t = solid(16, 16, FACE)
    t[0, :, :3] = SHADOW
    t[:, 0, :3] = SHADOW
    return t


def centered(sprite, w, h, dx=0, dy=0):
    out = np.zeros((h, w, 4))
    sh, sw = sprite.shape[:2]
    over(out, sprite, (w - sw) // 2 + dx, (h - sh) // 2 + dy)
    return out


def face_button(name, pushed=False):
    b = solid(24, 24, FACE)
    if pushed:
        b[0, :, :3] = SHADOW
        b[:, 0, :3] = SHADOW
        b[-1, :, :3] = SHADOW
        b[:, -1, :3] = SHADOW
        over(b, centered(load("mine", name + ".png"), 24, 24, 1, 1))
    else:
        bevel(b, 2, WHITE, SHADOW)
        over(b, centered(load("mine", name + ".png"), 24, 24))
    return b


def tex_mine():
    S = 4
    canvas = np.zeros((64, 256, 4))
    tiles = [tile_covered(), tile_open()]
    for n in range(1, 9):
        t = tile_open()
        over(t, load("mine", "open%d.png" % n))
        tiles.append(t)
    t = tile_covered(); over(t, load("mine", "flag.png")); tiles.append(t)
    t = tile_covered(); over(t, load("mine", "question.png")); tiles.append(t)
    t = tile_open(); over(t, load("mine", "question.png")); tiles.append(t)
    t = tile_open(); over(t, load("mine", "mine-ceil.png")); tiles.append(t)
    t = tile_open(); over(t, load("mine", "mine-death.png"))
    t[0, :, :3] = SHADOW; t[:, 0, :3] = SHADOW
    tiles.append(t)
    t = tile_open(); over(t, load("mine", "misflagged.png")); tiles.append(t)
    assert len(tiles) == 16
    for i, t in enumerate(tiles):
        canvas[0:16, i * 16:(i + 1) * 16] = t
    for i, n in enumerate([str(d) for d in range(10)] + ["-"]):
        d = load("mine", "digit%s.png" % n)
        assert d.shape[:2] == (23, 13), d.shape
        canvas[16:39, i * 13:(i + 1) * 13] = d
    faces = [face_button("smile"), face_button("ohh"), face_button("dead"), face_button("win"),
             face_button("smile", pushed=True)]
    for i, f in enumerate(faces):
        canvas[40:64, i * 24:(i + 1) * 24] = f
    big = canvas.repeat(S, 0).repeat(S, 1)
    return rgba_u8(bleed_rgb(np.clip(big[..., :3], 0, 1), big[..., 3]), np.clip(big[..., 3], 0, 1))


# ---------------------------------------------------------------------------------------------
# Solitaire cards
# ---------------------------------------------------------------------------------------------
SUITS = ["Club", "Diamond", "Heart", "Spade"]
CELL_W, CELL_H, CARD_W, CARD_H = 146, 194, 142, 192


def card_outline():
    """the empty pile: a 1 px dark green rounded frame (XP draws it on the felt)"""
    img = np.zeros((96, 71, 4))
    c = np.array([0.0, 0.22, 0.0])
    img[0, 2:69, :3] = c; img[0, 2:69, 3] = 1
    img[95, 2:69, :3] = c; img[95, 2:69, 3] = 1
    img[2:94, 0, :3] = c; img[2:94, 0, 3] = 1
    img[2:94, 70, :3] = c; img[2:94, 70, 3] = 1
    for (y, x) in [(1, 1), (1, 69), (94, 1), (94, 69)]:
        img[y, x, :3] = c; img[y, x, 3] = 1
    return img


def fit71(img):
    """cards.dll art is 71x96; a few sources are 72 wide (one transparent column): crop / pad"""
    h, w = img.shape[:2]
    out = np.zeros((96, 71, 4))
    out[:min(h, 96), :min(w, 71)] = img[:96, :71]
    return out


def tex_cards():
    canvas = np.zeros((1024, 2048, 4))
    cards = []
    for s in SUITS:
        for r in range(13):
            cards.append(load("cards", "%s_%d.png" % (s, r)))
    for b in range(12):
        cards.append(load("cards", "CardBack_%d.png" % b))
    cards.append(load("cards", "CardSlot_0.png"))
    cards.append(load("cards", "CardSlot_1.png"))
    cards.append(card_outline())
    for c, img in enumerate(cards):
        img = fit71(img).repeat(2, 0).repeat(2, 1)
        x, y = (c % 14) * CELL_W, (c // 14) * CELL_H
        canvas[y:y + CARD_H, x:x + CARD_W] = img
    return rgba_u8(bleed_rgb(np.clip(canvas[..., :3], 0, 1), canvas[..., 3]), np.clip(canvas[..., 3], 0, 1))


# ---------------------------------------------------------------------------------------------
# icons
# ---------------------------------------------------------------------------------------------
def resized(img, s):
    im = Image.fromarray((np.clip(img, 0, 1) * 255 + 0.5).astype(np.uint8), "RGBA")
    # premultiplied resize so transparent texels do not darken the edges
    a = np.asarray(im).astype(np.float64) / 255
    pm = a.copy(); pm[..., :3] *= pm[..., 3:4]
    pim = Image.fromarray((pm * 255 + 0.5).astype(np.uint8), "RGBA").resize((s, s), Image.LANCZOS)
    r = np.asarray(pim).astype(np.float64) / 255
    rgb = r[..., :3] / np.maximum(r[..., 3:4], 1e-6)
    return np.concatenate([np.clip(rgb, 0, 1), r[..., 3:4]], -1)


def tex_icons():
    canvas = np.zeros((64, 128, 4))
    mine = load("mine", "mine-icon.png")          # 30x30
    mine32 = np.zeros((32, 32, 4)); mine32[1:31, 1:31] = mine
    sol = load("icons", "solitaire.png")
    items32 = [load("icons", "327(32x32).png"), load("icons", "74(32x32).png"), mine32, sol]
    for i, img in enumerate(items32):
        canvas[0:32, i * 32:(i + 1) * 32] = img
    cmd16 = load("icons", "56(16x16).png")
    items16 = [load("icons", "327(16x16).png"), load("icons", "74(16x16).png"), cmd16,
               resized(mine32, 16), resized(sol, 16)]
    for i, img in enumerate(items16):
        canvas[32:48, i * 16:(i + 1) * 16] = img
    canvas[32:64, 96:128] = cmd16.repeat(2, 0).repeat(2, 1)
    return rgba_u8(bleed_rgb(np.clip(canvas[..., :3], 0, 1), canvas[..., 3]), np.clip(canvas[..., 3], 0, 1))


# ---------------------------------------------------------------------------------------------
# Minesweeper sounds (synthesised, 22.05 kHz mono OGG Vorbis via soundfile)
# ---------------------------------------------------------------------------------------------
SR = 22050


def _env(n, attack, decay):
    t = np.arange(n) / SR
    return np.minimum(1, t / max(attack, 1e-4)) * np.exp(-t / decay)


def snd_tick():
    n = int(0.045 * SR)
    t = np.arange(n) / SR
    x = np.sin(2 * np.pi * 1850 * t) * 0.6 + np.sin(2 * np.pi * 3700 * t) * 0.25
    return x * _env(n, 0.0005, 0.006) * 0.55


def snd_boom():
    rng = np.random.default_rng(3)
    n = int(1.1 * SR)
    noise = rng.standard_normal(n)
    # low-pass by a running mean that widens over time (the blast darkens as it decays)
    out = np.zeros(n)
    acc = 0.0
    for i in range(n):
        a = 0.35 * np.exp(-i / (0.25 * SR)) + 0.03
        acc += a * (noise[i] - acc)
        out[i] = acc
    t = np.arange(n) / SR
    thump = np.sin(2 * np.pi * (70 - 30 * t) * t) * np.exp(-t / 0.18)
    x = out * 2.2 * _env(n, 0.002, 0.30) + thump * 0.8
    return x / max(1e-6, np.abs(x).max()) * 0.85


def snd_win():
    notes = [(523.25, 0.11), (659.25, 0.11), (783.99, 0.11), (1046.5, 0.32)]
    parts = []
    for f, d in notes:
        n = int(d * SR)
        t = np.arange(n) / SR
        sq = np.sign(np.sin(2 * np.pi * f * t)) * 0.35 + np.sin(2 * np.pi * f * t) * 0.3
        parts.append(sq * _env(n, 0.004, d * 0.9))
    x = np.concatenate(parts)
    return x / max(1e-6, np.abs(x).max()) * 0.6


SOUNDS = [("mine_tick.ogg", snd_tick), ("mine_boom.ogg", snd_boom), ("mine_win.ogg", snd_win)]


TEXTURES = [
    ("mine_atlas.tga", tex_mine, (1024, 256)),
    ("sol_cards.tga", tex_cards, (2048, 1024)),
    ("acc_icons.tga", tex_icons, (128, 64)),
]


def main(argv=None):
    ap = argparse.ArgumentParser(description="build RetroCRT accessories / games media")
    ap.add_argument("--out", default=DEFAULT_OUT)
    ap.add_argument("--preview", metavar="DIR")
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
        print(f"wrote {name:15s} {w:4d}x{h:<4d} {size:8d} bytes  {'OK' if ok else 'READBACK MISMATCH'}")
        if args.preview:
            os.makedirs(args.preview, exist_ok=True)
            f = img.astype(np.float64) / 255.0
            bg = np.array([0.0, 0.5, 0.0])
            out = f[..., :3] * f[..., 3:4] + bg * (1 - f[..., 3:4])
            Image.fromarray((out * 255 + 0.5).astype(np.uint8)).save(
                os.path.join(args.preview, name.replace(".tga", ".png")))
    try:
        import soundfile as sf
    except ImportError:
        sf = None
        print("soundfile not installed: sounds skipped")
    for name, build in SOUNDS:
        if sf is None or (args.files and name not in args.files):
            continue
        x = np.clip(build(), -1, 1).astype(np.float32)
        path = os.path.join(args.out, name)
        sf.write(path, x, SR, format="OGG", subtype="VORBIS")
        print(f"wrote {name:15s} {len(x) / SR:5.2f} s  {os.path.getsize(path):8d} bytes")
    return 1 if bad else 0


if __name__ == "__main__":
    sys.exit(main())
