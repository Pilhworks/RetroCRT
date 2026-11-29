#!/usr/bin/env python3
"""
RetroCRT XP shell media builder (WM.lua / Desktop.lua / StartMenu.lua / Taskbar.lua task buttons).

Usage:  python build_shell_assets.py [--out DIR] [--preview DIR] [--skip-walls] [--skip-sounds]
        (numpy + Pillow; soundfile for the .ogg files)

Microsoft art / sounds - personal use only, do not redistribute. Sources (tools/shell_src, kept
so this is re-runnable):
  xpcss/*.svg      pixel-exact captures of the Luna controls (caption buttons, scroll bar, check
                   mark, track bar thumb, combo arrow) from botoxparty/XP.css (npm xp.css 0.2.6,
                   themes/XP/icon, MIT licensed CSS; the pixels are Microsoft's Luna art).
  icons/wxp_*      Windows XP icons as shipped in the winXP web clone
                   (github.com/ShizukuIchi/winXP, src/assets/windowsIcons).
  icons/s32_<n>.ico  shell32.dll icon resources of Windows XP (github.com/bartekl1/windows-ui-assets,
                   Icons/Windows XP/ico/shell32.dll/ICON<n>_1.ico).
  icons/dlg_*      XP dialog icons (B00merang-Artwork/Windows-XP: important.png, dialog-information.png).
  wall/*           the Windows XP desktop wallpapers (bartekl1/windows-ui-assets, Wallpapers/Windows XP).
  sounds/*.wav     the Windows XP sound scheme (bartekl1/windows-ui-assets, Sounds/Windows XP).
  Luna caption / start menu gradients: the stops used by the winXP clone (WinXP/Windows/index.js,
  Footer/FooterMenu.js) and XP.css (_window.scss, _buttons.scss, _forms.scss).

Builds into ../Media:
  xp_win.tga        256x256  Luna chrome + widget atlas (WM.lua; coordinates documented in ATLAS below)
  xp_win_icons.tga  128x64   message box icons 32x32 (info, warning, error, question) at y=0;
                             16x16 small icons at y=32/48 (SMALL below)
  xp_desk_icons.tga 256x256  desktop icons, 48x48 cells, 5 per row (DESK below)
  xp_sm_icons.tga   256x256  start menu icons: 32x32 cells rows 0-5 (SM32 below), 16x16 cells at y>=192 (SM16)
  xp_sm_user.tga    64x64    the XP user tile frame (white rounded 2 px border) for the portrait
  xp_desk_wall_<name>.tga 1024x512  XP wallpapers (stretched to the desktop in Lua)
  xp_win_ding/asterisk/exclam/critical.ogg, xp_sm_logoff/shutdown/logon.ogg, xp_desk_recycle.ogg,
  xp_desk_navigate.ogg (XP "Start Navigation" click)
"""

import argparse
import os
import re
import sys

import numpy as np
from PIL import Image, ImageDraw, ImageFont

HERE = os.path.dirname(os.path.abspath(__file__))
SRC = os.path.join(HERE, "shell_src")
sys.path.insert(0, HERE)
from build_assets import bleed_rgb, write_tga  # noqa: E402

DEFAULT_OUT = os.path.normpath(os.path.join(HERE, "..", "Media"))


# ------------------------------------------------------------------------------------------------
# helpers
# ------------------------------------------------------------------------------------------------
def hexrgb(h):
    h = h.lstrip("#")
    return np.array([int(h[i:i + 2], 16) for i in (0, 2, 4)], np.float64) / 255.0


class Canvas:
    """Straight-alpha float RGBA canvas (row 0 = top)."""

    def __init__(self, w, h):
        self.w, self.h = w, h
        self.rgb = np.zeros((h, w, 3))
        self.a = np.zeros((h, w))

    def paste(self, x, y, rgba):
        """rgba: float (h, w, 4) straight alpha; composited OVER, clipped."""
        h, w = rgba.shape[:2]
        x0, y0, x1, y1 = max(0, x), max(0, y), min(self.w, x + w), min(self.h, y + h)
        if x1 <= x0 or y1 <= y0:
            return
        s = rgba[y0 - y:y1 - y, x0 - x:x1 - x]
        sa = s[..., 3:4]
        da = self.a[y0:y1, x0:x1][..., None]
        oa = sa + da * (1 - sa)
        num = s[..., :3] * sa + self.rgb[y0:y1, x0:x1] * da * (1 - sa)
        self.rgb[y0:y1, x0:x1] = np.where(oa > 0, num / np.maximum(oa, 1e-9), 0)
        self.a[y0:y1, x0:x1] = oa[..., 0]

    def put(self, x, y, rgba):
        """copy (no compositing)."""
        h, w = rgba.shape[:2]
        self.rgb[y:y + h, x:x + w] = rgba[..., :3]
        self.a[y:y + h, x:x + w] = rgba[..., 3]

    def to_u8(self):
        rgb = bleed_rgb(self.rgb, self.a)
        out = np.zeros((self.h, self.w, 4), np.uint8)
        out[..., :3] = np.clip(rgb * 255 + 0.5, 0, 255).astype(np.uint8)
        out[..., 3] = np.clip(self.a * 255 + 0.5, 0, 255).astype(np.uint8)
        return out


def img_rgba(im):
    return np.asarray(im.convert("RGBA")).astype(np.float64) / 255.0


def load_icon(name, size):
    """Load icons/<name> at `size` px (ICO frames picked by size, else resampled)."""
    path = os.path.join(SRC, "icons", name)
    im = Image.open(path)
    if path.lower().endswith(".ico"):
        # the smallest frame >= size with the deepest colour (XP icons carry 4/8/32-bit frames)
        entries = list(getattr(im.ico, "entry", []))
        best, bkey = None, None
        for i, e in enumerate(entries):
            w = getattr(e, "width", None) or (e["width"] if isinstance(e, dict) else 0)
            bpp = getattr(e, "bpp", None) or (e.get("bpp", 0) if isinstance(e, dict) else 0)
            key = (0 if w >= size else 1, w if w >= size else -w, -(bpp or 0))
            if bkey is None or key < bkey:
                best, bkey = i, key
        if best is not None:
            im = im.ico.frame(best)
        else:
            sizes = sorted(im.info.get("sizes") or set())
            if sizes:
                im.size = next((s for s in sizes if s[0] >= size), sizes[-1])
    im = im.convert("RGBA")
    if im.size != (size, size):
        # premultiplied resample
        a = np.asarray(im).astype(np.float64) / 255.0
        pm = a.copy()
        pm[..., :3] *= pm[..., 3:4]
        pim = Image.fromarray((pm * 255 + 0.5).astype(np.uint8), "RGBA")
        pim = pim.resize((size, size), Image.LANCZOS)
        p = np.asarray(pim).astype(np.float64) / 255.0
        out = p.copy()
        out[..., :3] = np.where(p[..., 3:4] > 0, p[..., :3] / np.maximum(p[..., 3:4], 1e-9), 0)
        return np.clip(out, 0, 1)
    return img_rgba(im)


SVG_PATH = re.compile(r'<path\s+stroke="(#[0-9a-fA-F]{3,6})"(?:\s+stroke-opacity="([0-9.]+)")?\s+d="([^"]+)"')
SVG_TOK = re.compile(r"([MmHhVv])|(-?\d+(?:\.\d+)?)")


def load_svg(name):
    """XP.css pixel SVGs: <path stroke="#rgb|#rrggbb" d="M x y h n m dx dy ..."/> on a viewBox
    0 -0.5 w h (every 'h n' paints n pixels of row y starting at x)."""
    src = open(os.path.join(SRC, "xpcss", name), encoding="utf-8").read()
    vb = re.search(r'viewBox="0 -0\.5 (\d+) (\d+)"', src)
    w, h = int(vb.group(1)), int(vb.group(2))
    out = np.zeros((h, w, 4))
    for col, op, d in SVG_PATH.findall(src):
        col = col.lstrip("#")
        if len(col) == 3:
            col = "".join(ch * 2 for ch in col)
        c = hexrgb(col)
        a = float(op) if op else 1.0
        toks = [(m.group(1), m.group(2)) for m in SVG_TOK.finditer(d)]
        i, x, y, cmd = 0, 0, 0, None
        while i < len(toks):
            t, num = toks[i]
            if t:
                cmd = t
                i += 1
                continue
            if cmd in ("M", "m"):
                nx, ny = float(toks[i][1]), float(toks[i + 1][1])
                if cmd == "M":
                    x, y = nx, ny
                else:
                    x, y = x + nx, y + ny
                i += 2
                cmd = "l" if cmd == "m" else "L"
            elif cmd in ("h", "H"):
                n = float(num)
                x1 = (x + n) if cmd == "h" else n
                a0, a1 = int(round(min(x, x1))), int(round(max(x, x1)))
                yy = int(round(y))
                if 0 <= yy < h:
                    out[yy, max(0, a0):min(w, a1), :3] = c
                    out[yy, max(0, a0):min(w, a1), 3] = a
                x = x1
                i += 1
            elif cmd in ("v", "V"):
                n = float(num)
                y1 = (y + n) if cmd == "v" else n
                xx = int(round(x))
                for yy in range(int(round(min(y, y1))), int(round(max(y, y1))) + 1):
                    if 0 <= yy < h and 0 <= xx < w:
                        out[yy, xx, :3] = c
                        out[yy, xx, 3] = a
                y = y1
                i += 1
            else:
                i += 1
    return out


def grad_rows(stops, rows):
    """CSS linear-gradient(to bottom, stops) sampled at pixel centres; stops = [(pct, hex)]."""
    pos = np.array([p for p, _ in stops], np.float64)
    cols = np.array([hexrgb(c) for _, c in stops])
    t = (np.arange(rows) + 0.5) / rows * 100.0
    return np.stack([np.interp(t, pos, cols[:, i]) for i in range(3)], axis=-1)


def rrect_cov(w, h, r, inset=0.0, ss=8, corners=(True, True, True, True)):
    """coverage of a rounded rect (w x h px, radius r) shrunk by `inset`; corners TL, TR, BR, BL."""
    ys, xs = np.mgrid[0:h * ss, 0:w * ss]
    x = (xs + 0.5) / ss
    y = (ys + 0.5) / ss
    x0, y0, x1, y1 = inset, inset, w - inset, h - inset
    rr = max(r - inset, 0.0)
    inside = (x >= x0) & (x <= x1) & (y >= y0) & (y <= y1)
    for (on, cx, cy, sx, sy) in ((corners[0], x0 + rr, y0 + rr, -1, -1), (corners[1], x1 - rr, y0 + rr, 1, -1),
                                 (corners[2], x1 - rr, y1 - rr, 1, 1), (corners[3], x0 + rr, y1 - rr, -1, 1)):
        if not on or rr <= 0:
            continue
        m = ((x - cx) * sx > 0) & ((y - cy) * sy > 0)
        inside &= ~(m & ((x - cx) ** 2 + (y - cy) ** 2 > rr * rr))
    return inside.reshape(h, ss, w, ss).mean(axis=(1, 3))


def solid(w, h, c, a=1.0):
    out = np.zeros((h, w, 4))
    out[..., :3] = hexrgb(c) if isinstance(c, str) else c
    out[..., 3] = a
    return out


def over(dst, src):
    """composite straight-alpha float RGBA src over dst (same shape)."""
    sa = src[..., 3:4]
    da = dst[..., 3:4]
    oa = sa + da * (1 - sa)
    rgb = np.where(oa > 0, (src[..., :3] * sa + dst[..., :3] * da * (1 - sa)) / np.maximum(oa, 1e-9), 0)
    return np.concatenate([rgb, oa], axis=-1)


# ------------------------------------------------------------------------------------------------
# xp_win.tga - chrome + widget atlas (coordinates must match WM.lua)
# ------------------------------------------------------------------------------------------------
ATLAS = """
  caption 29 rows at y=0: active  x0-15 left cap | x16-23 middle | x24-39 right cap
                          inactive x40-55 | x56-63 | x64-79
  caption buttons 21x21: x = glyph*24 (0 min, 1 max, 2 restore, 3 close, 4 help),
                         y = 32 + state*24 (0 normal, 1 hover, 2 pressed, 3 inactive window)
  push button 24x23 at y=128: x = state*24 (0 normal, 1 hover, 2 pressed, 3 default/focused, 4 disabled)
  check box 13x13 at y=152: x = state*16 (normal, hover, pressed, disabled); check mark 11x11 x=64
      (disabled x=80); radio 13x13 x = 96 + state*16; radio dot 5x5 x=160 (disabled x=168)
  scroll arrows 17x17: x = dir*20 (0 up, 1 down, 2 left, 3 right), y = 176 + state*20 (normal, hover, pressed)
  scroll thumb vertical 17x24: x=80 (hover x=100), y=176; horizontal 24x17 x=80/104, y=204;
  grip 7x8 x=132 y=176, horizontal grip 8x7 x=132 y=188
  track vertical 17x6 x=144 y=177; track horizontal 6x17 x=164 y=176
  combo arrow 15x17 x = 176 + state*16 (normal, hover, pressed) y=176
  track bar thumb 11x21 x=228 (hover x=240) y=176
  menu glyphs 8x8 at y=200: submenu arrow x=176 (white x=184), check x=192 (white 200), radio x=208 (white 216)
"""

TITLE_H = 29
CAP_ACTIVE = [(0, "0058ee"), (4, "3593ff"), (6, "288eff"), (8, "127dff"), (10, "036ffc"), (14, "0262ee"),
              (20, "0057e5"), (24, "0054e3"), (56, "0055eb"), (66, "005bf5"), (76, "026afe"), (86, "0062ef"),
              (92, "0052d6"), (94, "0040ab"), (100, "003092")]
CAP_INACTIVE = [(0, "7697e7"), (3, "7e9ee3"), (6, "94afe8"), (8, "97b4e9"), (14, "82a5e4"), (17, "7c9fe2"),
                (25, "7996de"), (56, "7b99e1"), (81, "82a9e9"), (89, "80a5e7"), (94, "7b96e1"), (97, "7a93df"),
                (100, "abbae3")]


def caption(active):
    """40 x 29 caption: gradient, 15 px darker side bands, rounded top corners (r 8), outer lines."""
    w, h = 40, TITLE_H
    g = grad_rows(CAP_ACTIVE if active else CAP_INACTIVE, h)
    rgb = np.repeat(g[:, None, :], w, axis=1)
    edge = hexrgb("1638e6")
    xs = (np.arange(w) + 0.5)
    lw = np.clip(1 - xs / 15.0, 0, 1) * (1.0 if active else 0.3)
    rw = np.clip(1 - (w - xs) / 15.0, 0, 1) * (1.0 if active else 0.4)
    for wgt in (lw, rw):
        rgb = rgb * (1 - wgt[None, :, None]) + edge[None, None, :] * wgt[None, :, None]
    # outer frame lines continue up the caption sides (left light, right dark)
    lcol = hexrgb("0831d9" if active else "7187e3")
    rcol = hexrgb("00138c" if active else "6a7fd6")
    rgb[:, 0] = rgb[:, 0] * 0.35 + lcol * 0.65
    rgb[:, w - 1] = rgb[:, w - 1] * 0.35 + rcol * 0.65
    # top highlight row (the light rim of the Luna caption)
    top = hexrgb("3c8cff" if active else "a9bfee")
    rgb[0] = rgb[0] * 0.5 + top * 0.5
    cov = rrect_cov(w, h + 8, 8, corners=(True, True, False, False))[:h]
    # darker rim along the rounded corners
    inner = rrect_cov(w, h + 8, 8, inset=1.0, corners=(True, True, False, False))[:h]
    rim = np.clip(cov - inner, 0, 1)
    rimc = hexrgb("0a2fc4" if active else "6d86d8")
    rgb = rgb * (1 - rim[..., None] * 0.6) + rimc * (rim[..., None] * 0.6)
    out = np.concatenate([rgb, cov[..., None]], axis=-1)
    return out


def inactive_button(norm):
    """XP draws inactive-window caption buttons washed out: the Luna face blended into the pale caption."""
    rgb, a = norm[..., :3], norm[..., 3:4]
    lum = (rgb * np.array([0.3, 0.59, 0.11])).sum(-1, keepdims=True)
    base = hexrgb("7d9ee6")
    white = np.ones(3)
    t = np.clip((lum - 0.25) / 0.75, 0, 1)
    col = base * (1 - t) + white * t
    col = col * 0.55 + (base * 0.6 + white * 0.4) * 0.45
    # keep the white glyph / border bright
    glyph = (lum > 0.9).astype(np.float64)
    col = col * (1 - glyph) + white * glyph * 0.95 + col * glyph * 0.05
    return np.concatenate([col, a], axis=-1)


def push_button(state):
    """24x23 XP push button (XP.css _buttons.scss), radius 3."""
    w, h = 24, 23
    outer = rrect_cov(w, h, 3)
    inner = rrect_cov(w, h, 3, inset=1.0)
    border = np.clip(outer - inner, 0, 1)
    if state == 2:
        face = grad_rows([(0, "cdcac3"), (8, "e3e3db"), (94, "e5e5de"), (100, "f2f2f1")], h)
    elif state == 4:
        face = grad_rows([(0, "f5f4ea"), (100, "f5f4ea")], h)
    else:
        face = grad_rows([(0, "ffffff"), (86, "ecebe5"), (100, "d8d0c4")], h)
    rgb = np.repeat(face[:, None, :], w, axis=1)
    # inset glows inside the border (painted last-listed first, CSS order)
    def band(col, dx, dy):
        m = np.zeros((h, w))
        # the band lives inside the 1 px border
        if dx > 0:
            m[1:h - 1, 1:1 + dx] = 1
        elif dx < 0:
            m[1:h - 1, w - 1 + dx:w - 1] = 1
        if dy > 0:
            m[1:1 + dy, 1:w - 1] = 1
        elif dy < 0:
            m[h - 1 + dy:h - 1, 1:w - 1] = 1
        m *= inner
        return m, hexrgb(col)
    glows = []
    if state == 1:
        glows = [("e5a01a", 2, -2), ("fbc761", -2, 2), ("fdd889", 1, 2), ("fff0cf", -1, 1)]
    elif state == 3:
        glows = [("89ade4", 2, -2), ("89ade4", 1, -1), ("bcd4f6", -2, 2), ("98b8ea", 1, 2), ("cee7ff", -1, 1)]
    for col, dx, dy in glows:
        m, c = band(col, dx, dy)
        rgb = rgb * (1 - m[..., None]) + c * m[..., None]
    bc = hexrgb("c9c7ba" if state == 4 else "003c74")
    rgb = rgb * (1 - border[..., None]) + bc * border[..., None]
    return np.concatenate([rgb, outer[..., None]], axis=-1)


def check_box(state, radio=False):
    w = h = 13
    if radio:
        ys, xs = np.mgrid[0:h * 8, 0:w * 8]
        d = np.hypot((xs + 0.5) / 8 - 6.5, (ys + 0.5) / 8 - 6.5)
        outer = (d <= 6.5).reshape(h, 8, w, 8).mean(axis=(1, 3))
        inner = (d <= 5.5).reshape(h, 8, w, 8).mean(axis=(1, 3))
    else:
        outer = np.ones((h, w))
        inner = np.zeros((h, w))
        inner[1:-1, 1:-1] = 1
    border = np.clip(outer - inner, 0, 1)
    ys, xs = np.mgrid[0:h, 0:w]
    t = ((xs + 0.5) + (ys + 0.5)) / (w + h)          # 135deg gradient
    if state == 2:
        a, b = hexrgb("b0b0a7"), hexrgb("e3e1d2")
    elif state == 3:
        a = b = hexrgb("ffffff")
    else:
        a, b = hexrgb("dcdcd7"), hexrgb("ffffff")
    rgb = a * (1 - t[..., None]) + b * t[..., None]
    if state == 1:
        # inset -2px -2px #f8b636, inset 2px 2px #fedf9c
        m1 = np.zeros((h, w)); m1[1:3, 1:-1] = 1; m1[1:-1, 1:3] = 1
        m2 = np.zeros((h, w)); m2[-3:-1, 1:-1] = 1; m2[1:-1, -3:-1] = 1
        m1 *= inner; m2 *= inner
        rgb = rgb * (1 - m2[..., None]) + hexrgb("f8b636") * m2[..., None]
        rgb = rgb * (1 - m1[..., None]) + hexrgb("fedf9c") * m1[..., None]
    bc = hexrgb("cac8bb" if state == 3 else "1d5281")
    rgb = rgb * (1 - border[..., None]) + bc * border[..., None]
    return np.concatenate([rgb, outer[..., None]], axis=-1)


def brighten(img, f):
    out = img.copy()
    out[..., :3] = np.clip(img[..., :3] + (1 - img[..., :3]) * f, 0, 1)
    return out


def darken(img, f):
    out = img.copy()
    out[..., :3] = np.clip(img[..., :3] * (1 - f), 0, 1)
    return out


def scroll_thumb(w, h, hover=False, horizontal=False):
    """XP.css ::-webkit-scrollbar-thumb: #c8d6fb, 1 px white border r 2, inset -3px 0 #bad1fc,
    inset 1px 1px #b7caf5 (the real Luna thumb)."""
    outer = rrect_cov(w, h, 2)
    inner = rrect_cov(w, h, 2, inset=1.0)
    border = np.clip(outer - inner, 0, 1)
    face = hexrgb("d8e4fd" if hover else "c8d6fb")
    rgb = np.ones((h, w, 3)) * face
    m = np.zeros((h, w))
    if horizontal:
        m[h - 4:h - 1, 1:w - 1] = 1
    else:
        m[1:h - 1, w - 4:w - 1] = 1
    rgb = rgb * (1 - m[..., None]) + hexrgb("c6dafd" if hover else "bad1fc") * m[..., None]
    m2 = np.zeros((h, w)); m2[1, 1:w - 1] = 1; m2[1:h - 1, 1] = 1
    rgb = rgb * (1 - m2[..., None]) + hexrgb("c5d6fa" if hover else "b7caf5") * m2[..., None]
    rgb = rgb * (1 - border[..., None]) + np.ones(3) * border[..., None]
    return np.concatenate([rgb, outer[..., None]], axis=-1)


def menu_glyphs():
    """8x8 glyphs: submenu arrow, menu check mark, menu radio bullet (black)."""
    arrow = np.zeros((8, 8, 4))
    # right-pointing triangle, 4 wide x 7 tall, centred
    for i, n in enumerate([1, 2, 3, 4, 3, 2, 1]):
        arrow[i, 2:2 + n] = [0, 0, 0, 1]
    check = np.zeros((8, 8, 4))
    pts = [(1, 3), (1, 4), (1, 5), (2, 4), (2, 5), (2, 6), (3, 5), (3, 6), (3, 7), (4, 4), (4, 5), (4, 6),
           (5, 3), (5, 4), (5, 5), (6, 2), (6, 3), (6, 4), (7, 1), (7, 2), (7, 3)]
    for x, y in pts:
        if 0 <= y - 1 < 8:
            check[y - 1, x] = [0, 0, 0, 1]
    radio = np.zeros((8, 8, 4))
    ys, xs = np.mgrid[0:64, 0:64]
    d = np.hypot((xs + 0.5) / 8 - 4, (ys + 0.5) / 8 - 4)
    cov = (d <= 2.6).reshape(8, 8, 8, 8).mean(axis=(1, 3))
    radio[..., 3] = cov
    return arrow, check, radio


def white(g):
    o = g.copy()
    o[..., :3] = 1
    return o


def build_win_atlas():
    cv = Canvas(256, 256)
    for i, act in enumerate((True, False)):
        cap = caption(act)
        cv.put(i * 40, 0, cap)
    # caption buttons
    glyphs = ["minimize", "maximize", "restore", "close", "help"]
    for g, name in enumerate(glyphs):
        norm = load_svg(name + ".svg")
        hov = load_svg(name + "-hover.svg")
        act = load_svg(name + "-active.svg")
        ina = inactive_button(norm)
        for s, im in enumerate((norm, hov, act, ina)):
            cv.put(g * 24, 32 + s * 24, im)
    # push buttons
    for s in range(5):
        cv.put(s * 24, 128, push_button(s))
    # check boxes / radios
    for s in range(4):
        cv.put(s * 16, 152, check_box(s))
        cv.put(96 + s * 16, 152, check_box(s, radio=True))
    cv.put(64, 152, load_svg("checkmark.svg"))
    cv.put(80, 152, load_svg("checkmark-disabled.svg"))
    cv.put(160, 152, load_svg("radio-dot.svg"))
    cv.put(168, 152, load_svg("radio-dot-disabled.svg"))
    # scroll bar
    for d, name in enumerate(("up", "down", "left", "right")):
        a = load_svg("scroll-arrow-%s.svg" % name)
        cv.put(d * 20, 176, a)
        cv.put(d * 20, 196, brighten(a, 0.30))
        cv.put(d * 20, 216, darken(a, 0.12))
    cv.put(80, 176, scroll_thumb(17, 24))
    cv.put(100, 176, scroll_thumb(17, 24, hover=True))
    cv.put(80, 204, scroll_thumb(24, 17, horizontal=True))
    cv.put(104, 204, scroll_thumb(24, 17, hover=True, horizontal=True))
    cv.put(132, 176, load_svg("scroll-thumb.svg"))
    cv.put(132, 188, load_svg("scroll-thumb-horizontal.svg"))
    tv = load_svg("scroll-background.svg")             # 17 x 1
    cv.put(144, 176, np.repeat(tv, 8, axis=0))
    th = load_svg("scroll-background-horizontal.svg")  # 1 x 17
    cv.put(164, 176, np.repeat(th, 8, axis=1))
    for s, name in enumerate(("dropdown", "dropdown-hover", "dropdown-active")):
        cv.put(176 + s * 16, 176, load_svg(name + ".svg"))
    thumb = load_svg("indicator-horizontal.svg")
    cv.put(228, 176, thumb)
    cv.put(240, 176, brighten(thumb, 0.18))
    arrow, check, radio = menu_glyphs()
    cv.put(176, 200, arrow)
    cv.put(184, 200, white(arrow))
    cv.put(192, 200, check)
    cv.put(200, 200, white(check))
    cv.put(208, 200, radio)
    cv.put(216, 200, white(radio))
    return cv


# ------------------------------------------------------------------------------------------------
# icons
# ------------------------------------------------------------------------------------------------
def question_icon(size=32):
    """XP's MB_ICONQUESTION: the information speech bubble with a blue '?' instead of the 'i'."""
    info = load_icon("dlg_info48.png", 48)
    rgb, a = info[..., :3], info[..., 3]
    # erase the blue glyph: blue-dominant opaque pixels inside the bubble -> bubble white-blue fill
    blue = (rgb[..., 2] - rgb[..., 0] > 0.35) & (a > 0.5)
    ys, xs = np.mgrid[0:48, 0:48]
    inside = blue & (xs > 10) & (xs < 38) & (ys > 4) & (ys < 36)
    fill = rgb.copy()
    for y in range(48):
        row = inside[y]
        if not row.any():
            continue
        good = (~row) & (a[y] > 0.9) & (rgb[y, :, 2] - rgb[y, :, 0] < 0.25)
        idx = np.nonzero(good)[0]
        if len(idx) == 0:
            continue
        for x in np.nonzero(row)[0]:
            j = idx[np.argmin(np.abs(idx - x))]
            fill[y, x] = rgb[y, j]
    out = np.concatenate([fill, a[..., None]], axis=-1)
    im = Image.fromarray((np.clip(out, 0, 1) * 255 + 0.5).astype(np.uint8), "RGBA")
    d = ImageDraw.Draw(im)
    font = None
    for f in (os.path.join(HERE, "..", "Media", "xp_font", "tahomabd.ttf"), r"C:\Windows\Fonts\tahomabd.ttf"):
        if os.path.exists(f):
            font = ImageFont.truetype(f, 30)
            break
    if font is None:
        font = ImageFont.load_default()
    # shadowed blue glyph like the 'i'
    d.text((24, 19), "?", font=font, fill=(10, 45, 160, 255), anchor="mm")
    d.text((23, 18), "?", font=font, fill=(36, 92, 220, 255), anchor="mm")
    im = im.resize((size, size), Image.LANCZOS)
    return img_rgba(im)


SMALL = [  # xp_win_icons.tga 16x16 cells at (x, y)
    ("app", "s32_3.ico", 0, 32), ("folder", "s32_4.ico", 16, 32), ("computer", "wxp_676(16x16).png", 32, 32),
    ("drive", "s32_8.ico", 48, 32), ("cdrom", "s32_12.ico", 64, 32), ("network", "s32_18.ico", 80, 32),
    ("recycle", "s32_32.ico", 96, 32), ("docs", "wxp_308(16x16).png", 112, 32),
    ("control", "wxp_300(16x16).png", 0, 48), ("help", "wxp_747(16x16).png", 16, 48),
    ("error", "wxp_897(16x16).png", 32, 48), ("display", "s32_137.ico", 48, 48),
    ("info", "s32_1001.ico", 64, 48), ("shutdown", "s32_28.ico", 80, 48), ("run", "s32_25.ico", 96, 48),
    ("search", "s32_23.ico", 112, 48),
]


def build_win_icons():
    cv = Canvas(128, 64)
    cv.put(0, 0, load_icon("dlg_info48.png", 32))      # info: speech bubble "i"
    cv.put(32, 0, load_icon("dlg_warning32.png", 32))  # warning: yellow triangle '!'
    cv.put(64, 0, load_icon("wxp_897(32x32).png", 32))  # error: red circle 'x'
    cv.put(96, 0, question_icon(32))
    for _, f, x, y in SMALL:
        cv.put(x, y, load_icon(f, 16))
    return cv


DESK = [  # xp_desk_icons.tga: index -> source (48x48 cells, 5 per row)
    ("mydocs", "wxp_308(32x32).png"), ("mycomputer", "s32_16.ico"), ("network", "s32_18.ico"),
    ("recycle", "s32_32.ico"), ("recyclefull", "s32_33.ico"),
    ("iexplore", "wxp_ie.png"), ("msn", "wxp_msn.png"), ("folder", "s32_4.ico"), ("drive", "s32_8.ico"),
    ("cdrom", "wxp_111(48x48).png"),
    ("control", "wxp_300(32x32).png"), ("textfile", "s32_152.ico"), ("shortcut", "s32_30.ico"),
    ("app", "s32_3.ico"), ("display", "s32_137.ico"),
    ("mypictures", "wxp_307(32x32).png"), ("mymusic", "wxp_550(32x32).png"), ("printer", "s32_17.ico"),
    ("help", "wxp_747(32x32).png"), ("search", "wxp_299(32x32).png"),
    ("wmplayer", "wxp_846(32x32).png"), ("mspaint", "wxp_680(32x32).png"), ("notepad", "wxp_327(32x32).png"),
    ("sound", "s32_222.ico"), ("floppy", "s32_5.ico"),
]


def build_desk_icons():
    cv = Canvas(256, 256)
    for i, (_, f) in enumerate(DESK):
        im = load_icon(f, 48)
        if f == "s32_30.ico":
            im = load_icon(f, 16)
            pad = np.zeros((48, 48, 4))
            pad[48 - 16:, 0:16] = im
            im = pad
        cv.put((i % 5) * 48, (i // 5) * 48, im)
    return cv


SM32 = [  # xp_sm_icons.tga 32x32 cells, 8 per row, rows 0..5
    ("iexplore", "wxp_ie.png"), ("msnmsgr", "wxp_msn.png"), ("outlook", "wxp_887(32x32).png"),
    ("wmplayer", "wxp_846(32x32).png"), ("mspaint", "wxp_680(32x32).png"), ("notepad", "wxp_327(32x32).png"),
    ("calc", "wxp_74(32x32).png"), ("cmd", "wxp_56(16x16).png"),
    ("winmine", "wxp_mine-icon.png"), ("sol", "wxp_solitaire.png"), ("mydocs", "wxp_308(32x32).png"),
    ("recent", "wxp_301(32x32).png"), ("mypictures", "wxp_307(32x32).png"), ("mymusic", "wxp_550(32x32).png"),
    ("mycomputer", "wxp_676(32x32).png"), ("control", "wxp_300(32x32).png"),
    ("connect", "wxp_309(32x32).png"), ("printers", "wxp_549(32x32).png"), ("help", "wxp_747(32x32).png"),
    ("search", "wxp_299(32x32).png"), ("run", "wxp_743(32x32).png"), ("logoff", "wxp_546(32x32).png"),
    ("turnoff", "wxp_310(32x32).png"), ("allprograms", "wxp_all-programs.ico"),
    ("user", "wxp_user.png"), ("tour", "wxp_853(32x32).png"), ("access", "wxp_227(32x32).png"),
    ("restart", "wxp_restart.ico"), ("standby", None), ("switchuser", None), ("windows", "wxp_windows-off.png"),
    ("security", "s32_47.ico"),
    ("network", "s32_18.ico"), ("display", "s32_137.ico"), ("sound", "s32_222.ico"), ("folder", "s32_4.ico"),
    ("app", "s32_3.ico"), ("drive", "s32_8.ico"), ("recycle", "s32_32.ico"), ("crt", None),
]
SM16 = [  # 16x16 cells at y = 192 + row*16, 16 per row
    ("iexplore", "wxp_896(16x16).png"), ("msnmsgr", "wxp_159(16x16).png"), ("outlook", "wxp_887(16x16).png"),
    ("wmplayer", "wxp_846(16x16).png"), ("mspaint", "wxp_680(16x16).png"), ("notepad", "wxp_327(16x16).png"),
    ("calc", "wxp_74(16x16).png"), ("cmd", "wxp_56(16x16).png"), ("winmine", "wxp_mine-icon.png"),
    ("sol", "wxp_solitaire.png"), ("group", "wxp_358(16x16).png"), ("charmap", "wxp_127(16x16).png"),
    ("wordpad", "wxp_153(16x16).png"), ("explorer", "wxp_156(16x16).png"), ("sndvol32", "wxp_690(16x16).png"),
    ("security", "wxp_214(16x16).png"),
    ("folder", "wxp_318(16x16).png"), ("help", "wxp_747(16x16).png"), ("recent", "wxp_716(16x16).png"),
    ("freecell", "wxp_freecell.png"), ("spider", "wxp_spider.png"), ("hearts", "wxp_heart.png"),
    ("pinball", "wxp_pinball.png"), ("access", "wxp_227(16x16).png"), ("accessibility", "wxp_238(16x16).png"),
    ("backup", "wxp_23(16x16).png"), ("mycomputer", "wxp_676(16x16).png"), ("control", "wxp_300(16x16).png"),
    ("empty", None), ("crt", None), ("mydocs", "wxp_308(16x16).png"), ("internetgames", "wxp_889(16x16).png"),
]


def tint_power(img, hue_rgb):
    """recolour the red XP power button (310) into the yellow Stand By / green Restart tiles."""
    rgb, a = img[..., :3], img[..., 3:4]
    lum = (rgb * np.array([0.3, 0.59, 0.11])).sum(-1, keepdims=True)
    sat = rgb.max(-1, keepdims=True) - rgb.min(-1, keepdims=True)
    tgt = np.clip(lum * 1.9 * hue_rgb, 0, 1)
    out = rgb * (1 - np.clip(sat * 2, 0, 1)) + tgt * np.clip(sat * 2, 0, 1)
    return np.concatenate([out, a], axis=-1)


def crt_icon(size):
    """the RetroCRT add-on icon (Media/icon.tga) as a 'RetroCRT Monitor' control panel item."""
    p = os.path.join(HERE, "..", "Media", "icon.tga")
    from build_assets import read_tga
    _, img, _ = read_tga(p)
    im = Image.fromarray(img, "RGBA").resize((size, size), Image.LANCZOS)
    return img_rgba(im)


def build_sm_icons():
    cv = Canvas(256, 256)
    red = load_icon("wxp_310(32x32).png", 32)
    for i, (name, f) in enumerate(SM32):
        x, y = (i % 8) * 32, (i // 8) * 32
        if name == "standby":
            im = tint_power(red, np.array([1.0, 0.78, 0.18]))
        elif name == "switchuser":
            im = load_icon("wxp_user.png", 32)
        elif name == "crt":
            im = crt_icon(32)
        else:
            im = load_icon(f, 32)
        cv.put(x, y, im)
    for i, (name, f) in enumerate(SM16):
        x, y = (i % 16) * 16, 192 + (i // 16) * 16
        if f is None:
            if name == "crt":
                cv.put(x, y, crt_icon(16))
            continue
        cv.put(x, y, load_icon(f, 16))
    return cv


def build_sm_user():
    """the XP user picture frame: 2 px rgba(222,222,222,.8) rounded border (FooterMenu .header__img)."""
    s = 64
    outer = rrect_cov(s, s, 6)
    inner = rrect_cov(s, s, 6, inset=3.0)
    ring = np.clip(outer - inner, 0, 1)
    cv = Canvas(s, s)
    img = np.zeros((s, s, 4))
    img[..., :3] = hexrgb("dedede")
    img[..., 3] = ring * 0.9
    cv.put(0, 0, img)
    return cv


# ------------------------------------------------------------------------------------------------
# wallpapers / sounds
# ------------------------------------------------------------------------------------------------
WALLS = [("bliss", "Bliss.bmp"), ("autumn", "Autumn.jpg"), ("azul", "Azul.jpg"), ("ascent", "Ascent.jpg"),
         ("crystal", "Crystal.jpg"), ("follow", "Follow.jpg"), ("friend", "Friend.jpg"), ("home", "Home.jpg"),
         ("moonflower", "Moon flower.jpg"), ("peace", "Peace.jpg"), ("power", "Power.jpg"),
         ("purpleflower", "Purple flower.jpg"), ("radiance", "Radiance.jpg"), ("redmoon", "Red moon desert.jpg"),
         ("ripple", "Ripple.jpg"), ("stonehenge", "Stonehenge.jpg"), ("tulips", "Tulips.jpg"),
         ("vortec", "Vortec space.jpg"), ("wind", "Wind.jpg"), ("windowsxp", "Windows XP.jpg")]


def build_wall(src):
    im = Image.open(os.path.join(SRC, "wall", src)).convert("RGB").resize((1024, 512), Image.LANCZOS)
    out = np.zeros((512, 1024, 4), np.uint8)
    out[..., :3] = np.asarray(im)
    out[..., 3] = 255
    return out


SOUNDS = [("xp_win_ding.ogg", "Windows XP Ding.wav"),            # Default Beep
          ("xp_win_asterisk.ogg", "Windows XP Error.wav"),       # Asterisk (MB_ICONINFORMATION)
          ("xp_win_exclam.ogg", "Windows XP Exclamation.wav"),   # Exclamation (MB_ICONWARNING)
          ("xp_win_critical.ogg", "Windows XP Critical Stop.wav"),  # Critical Stop (MB_ICONERROR)
          ("xp_sm_logoff.ogg", "Windows XP Logoff Sound.wav"),
          ("xp_sm_logon.ogg", "Windows XP Logon Sound.wav"),
          ("xp_sm_shutdown.ogg", "Windows XP Shutdown.wav"),
          ("xp_desk_recycle.ogg", "Windows XP Recycle.wav"),     # Empty Recycle Bin
          ("xp_desk_navigate.ogg", "Windows XP Start.wav")]      # Start Navigation (Explorer click)


def convert_sound(src, dst):
    import soundfile as sf
    path = os.path.join(SRC, "sounds", src)
    try:
        y, sr = sf.read(path, dtype="float32", always_2d=False)
    except Exception:
        import wave
        with wave.open(path) as w:
            sr, n, ch, sw = w.getframerate(), w.getnframes(), w.getnchannels(), w.getsampwidth()
            raw = w.readframes(n)
        dt = {1: np.uint8, 2: np.int16, 4: np.int32}[sw]
        y = np.frombuffer(raw, dt).astype(np.float32)
        y = (y - 128) / 128 if sw == 1 else y / float(2 ** (8 * sw - 1))
        if ch > 1:
            y = y.reshape(-1, ch)
    try:
        sf.write(dst, y, sr, format="OGG", subtype="VORBIS", compression_level=0.3)
    except TypeError:
        sf.write(dst, y, sr, format="OGG", subtype="VORBIS")
    return os.path.getsize(dst)


# ------------------------------------------------------------------------------------------------
def save(cv_or_arr, out_dir, name, preview):
    arr = cv_or_arr.to_u8() if isinstance(cv_or_arr, Canvas) else cv_or_arr
    n = write_tga(os.path.join(out_dir, name), arr)
    if preview:
        os.makedirs(preview, exist_ok=True)
        Image.fromarray(arr, "RGBA").save(os.path.join(preview, name.replace(".tga", ".png")))
    print("%-28s %4dx%-4d %8d bytes" % (name, arr.shape[1], arr.shape[0], n))


def main():
    ap = argparse.ArgumentParser(description=__doc__, formatter_class=argparse.RawDescriptionHelpFormatter)
    ap.add_argument("--out", default=DEFAULT_OUT)
    ap.add_argument("--preview", default=None)
    ap.add_argument("--skip-walls", action="store_true")
    ap.add_argument("--skip-sounds", action="store_true")
    args = ap.parse_args()
    os.makedirs(args.out, exist_ok=True)
    save(build_win_atlas(), args.out, "xp_win.tga", args.preview)
    save(build_win_icons(), args.out, "xp_win_icons.tga", args.preview)
    save(build_desk_icons(), args.out, "xp_desk_icons.tga", args.preview)
    save(build_sm_icons(), args.out, "xp_sm_icons.tga", args.preview)
    save(build_sm_user(), args.out, "xp_sm_user.tga", args.preview)
    if not args.skip_walls:
        for key, src in WALLS:
            arr = build_wall(src)
            write_tga(os.path.join(args.out, "xp_desk_wall_%s.tga" % key), arr)
            print("xp_desk_wall_%s.tga" % key)
            if args.preview and key == "bliss":
                Image.fromarray(arr, "RGBA").save(os.path.join(args.preview, "xp_desk_wall_bliss.png"))
    if not args.skip_sounds:
        for dst, src in SOUNDS:
            n = convert_sound(src, os.path.join(args.out, dst))
            print("%-28s %8d bytes" % (dst, n))


if __name__ == "__main__":
    main()
