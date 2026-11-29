#!/usr/bin/env python3
"""
RetroCRT tray / balloon / security media builder (Balloon.lua, Tray.lua, Security.lua).

Usage:  python build_tray_assets.py [--out DIR] [--preview DIR]      (numpy + Pillow + soundfile)

Builds into ../Media:
  xp_balloon_parts.tga 128x64  XP balloon tip pieces + 16 px icons (layout: see ATLAS below)
      (0,0)   24x24  body 9-slice: rounded rect r=7, 1 px black border, #FFFFE1 fill (corners 8 px)
      (24,0)  28x28  shadow 9-slice: the same rounded rect, black, alpha .4, blurred 1 px (corners 10 px)
      (64,0) (80,0) (96,0)  16x16  close button normal / hot / pressed (14x14 at +1,+1)
      (0,32)  32x32  tail (CSS ::before/::after of the winXP clone balloon): see TAIL_* in Balloon.lua
      (32,32) 32x32  tail shadow
      16 px icons: (64,16) warning  (80,16) info  (96,16) error  (112,16) security (red shield)
                   (64,32) Windows shield (OK)  (80,32) speaker  (96,32) muted speaker  (112,32) usb
                   (64,48) help  (80,48) windows update  (96,48) internet explorer  (112,48) firewall
  sec_ui.tga 128x128     Security Center:
      (0,0)  64x64  shield (header)          (64,0) 32x32 warning   (96,0) 32x32 error
      (64,32) 32x32 firewall                 (96,32) 32x32 info
      (0,64) (24,64) (48,64) 24x24 status bar 9-slices green / red / yellow (corners 6 px)
      (72,64) 20x20 expand button (chevrons up)   (96,64) 20x20 (chevrons down)
      (0,96) 8x16 progress chunk (Luna green)     (16,96) 16x16 progress frame 9-slice (corners 4 px)
  xp_balloon_pop.ogg   "Windows XP Balloon.wav"
  xp_tray_ding.ogg     "Windows XP Default.wav" (the XP volume slider release beep)
  xp_tray_unplug.ogg   "Windows XP Hardware Remove.wav"
  sec_alert.ogg        "Windows XP Exclamation.wav"

Sources (tools/tray_src, kept so this is re-runnable) - Microsoft art / sounds, personal use only,
do not redistribute:
  NNN(16x16).png / NNN(32x32).png  real XP shell icons from github.com/ShizukuIchi/winXP
      (src/assets/windowsIcons): 690 speaker, 897 error, 229 security risk shield, 214 Windows shield,
      394 safely remove hardware, 747 help, 322 windows update, 896 internet explorer, 67 firewall
  info16.png, info32.png, nosign32.png  cut from the shell32 sheets WinIcons_16/32.png of
      github.com/bethkux/gamejam-mff-2526-summer (resources/WinXp/Icons)
  warning128.png, shield128.png, info128.png, error128.png  XP icons in high resolution from
      github.com/infofintech/redmond (redmond.<name>.webp, 640 px, downsized to 128)
  xp_*.wav  the original Windows XP sounds from github.com/bartekl1/windows-ui-assets
      (Sounds/Windows XP; byte sizes match the XP originals)
"""

import argparse
import math
import os
import sys

import numpy as np
from PIL import Image

HERE = os.path.dirname(os.path.abspath(__file__))
SRC = os.path.join(HERE, "tray_src")
sys.path.insert(0, HERE)
from build_assets import (Canvas, bleed_rgb, read_tga, rgba_u8, sd_circle, sd_rrect,  # noqa: E402
                          write_tga)

DEFAULT_OUT = os.path.normpath(os.path.join(HERE, "..", "Media"))

YELLOW = np.array([1.0, 1.0, 0xE1 / 255.0])


def hexrgb(h):
    h = h.lstrip("#")
    return np.array([int(h[i:i + 2], 16) for i in (0, 2, 4)], np.float64) / 255.0


def load(name, size=None):
    im = Image.open(os.path.join(SRC, name)).convert("RGBA")
    if size and im.size != (size, size):
        im = im.resize((size, size), Image.LANCZOS)
    return np.asarray(im).astype(np.float64) / 255.0


def premul_over(dst, src, x, y):
    """composite straight-alpha float src (h,w,4) over premultiplied float dst canvas at x,y"""
    h, w = src.shape[:2]
    d = dst[y:y + h, x:x + w]
    a = src[..., 3:4]
    d[..., :3] = src[..., :3] * a + d[..., :3] * (1 - a)
    d[..., 3:4] = a + d[..., 3:4] * (1 - a)


class Atlas:
    def __init__(self, w, h):
        self.w, self.h = w, h
        self.p = np.zeros((h, w, 4))       # premultiplied

    def put(self, img, x, y):
        """img: uint8 RGBA (straight) or float straight RGBA"""
        f = img.astype(np.float64) / 255.0 if img.dtype == np.uint8 else img
        premul_over(self.p, f, x, y)

    def u8(self):
        a = self.p[..., 3]
        rgb = np.where(a[..., None] > 1e-6, self.p[..., :3] / np.maximum(a, 1e-6)[..., None], 0)
        return rgba_u8(bleed_rgb(np.clip(rgb, 0, 1), a), np.clip(a, 0, 1))


def blur(a, sigma):
    if sigma <= 0:
        return a
    r = int(math.ceil(sigma * 3))
    k = np.exp(-0.5 * (np.arange(-r, r + 1) / sigma) ** 2)
    k /= k.sum()
    p = np.pad(a, r, mode="constant")
    p = np.apply_along_axis(lambda v: np.convolve(v, k, "valid"), 0, p)
    p = np.apply_along_axis(lambda v: np.convolve(v, k, "valid"), 1, p)
    return p


def sd_poly(x, y, pts):
    """signed distance to a convex polygon (pts clockwise in y-down screen space), negative inside"""
    d = np.full(x.shape, -1e9)
    n = len(pts)
    for i in range(n):
        ax, ay = pts[i]
        bx, by = pts[(i + 1) % n]
        ex, ey = bx - ax, by - ay
        L = math.hypot(ex, ey)
        nx, ny = ey / L, -ex / L            # outward normal for clockwise (y-down) order
        d = np.maximum(d, (x - ax) * nx + (y - ay) * ny)
    return d


# =============================================================================================
# balloon
# =============================================================================================

def balloon_body():
    cv = Canvas(24, 24, 8)
    outer = sd_rrect(cv.x, cv.y, 12, 12, 12, 12, 7)
    inner = sd_rrect(cv.x, cv.y, 12, 12, 11, 11, 6)
    cv.over((0, 0, 0), cv.cover(outer))
    cv.over(YELLOW, cv.cover(inner))
    return cv.resolve()


def balloon_shadow():
    # the drop shadow of the winXP clone: drop-shadow(2px 2px 1px rgba(0,0,0,.4)); shape inset 2 px
    cv = Canvas(28, 28, 8)
    cv.over((0, 0, 0), cv.cover(sd_rrect(cv.x, cv.y, 14, 14, 12, 12, 7)))
    img = cv.resolve()
    a = img[..., 3].astype(np.float64) / 255.0
    a = blur(a, 0.7) * 0.4
    return rgba_u8(np.zeros((28, 28, 3)), a)


def tail_geometry():
    # cell coords (see Balloon.lua TAIL_*): inner bottom of the body = row 2, inner right = x 34
    black = [(1, 2), (20, 2), (20, 21)]
    fill = [(1, 1), (19, 1), (19, 19)]
    return black, fill


def balloon_tail():
    black, fill = tail_geometry()
    cv = Canvas(32, 32, 8)
    cv.over((0, 0, 0), cv.cover(sd_poly(cv.x, cv.y, black)))
    cv.over(YELLOW, cv.cover(sd_poly(cv.x, cv.y, fill)))
    return cv.resolve()


def balloon_tail_shadow():
    black, _ = tail_geometry()
    cv = Canvas(32, 32, 8)
    sh = [(x + 2, y + 2) for x, y in black]
    cv.over((0, 0, 0), cv.cover(sd_poly(cv.x, cv.y, sh)))
    a = cv.resolve()[..., 3].astype(np.float64) / 255.0
    a = blur(a, 0.7) * 0.4
    a[:5] = 0          # the body's own shadow already covers the rows next to the body
    return rgba_u8(np.zeros((32, 32, 3)), a)


def close_button(state):
    cv = Canvas(16, 16, 8)
    box = sd_rrect(cv.x, cv.y, 8, 8, 7, 7, 3)          # 14x14 at (1,1)
    inner = sd_rrect(cv.x, cv.y, 8, 8, 6, 6, 2)
    if state == "normal":
        cv.over((0, 0, 0), cv.cover(box) * (1 - cv.cover(inner)) * 0.10)
        xcol = np.array([170, 170, 170]) / 255.0
    else:
        bg = hexrgb("ffa90c") if state == "hot" else hexrgb("e38a00")
        if state == "hot":   # box-shadow: 1px 1px rgba(0,0,0,.1)
            cv.over((0, 0, 0), cv.cover(sd_rrect(cv.x, cv.y, 9, 9, 7, 7, 3)) * 0.10)
        cv.over((1, 1, 1), cv.cover(box))
        cv.over(bg, cv.cover(inner))
        xcol = np.array([1.0, 1.0, 1.0])
    # two 2x8 bars rotated +-45 deg around (8, 8)
    for ang in (45, -45):
        t = math.radians(ang)
        dx, dy = math.sin(t) * 4, -math.cos(t) * 4
        from build_assets import sd_capsule
        d = sd_capsule(cv.x, cv.y, 8 - dx, 8 - dy, 8 + dx, 8 + dy, 0.0)
        cv.over(xcol, cv.cover(d - 1.0))
    return cv.resolve()


def muted_speaker():
    spk = load("690(16x16).png")
    no = load("nosign32.png", 10)
    out = np.zeros((16, 16, 4))
    premul_over(out, spk, 0, 0)
    premul_over(out, no, 6, 6)
    a = out[..., 3]
    rgb = np.where(a[..., None] > 1e-6, out[..., :3] / np.maximum(a, 1e-6)[..., None], 0)
    res = np.zeros((16, 16, 4))
    res[..., :3], res[..., 3] = rgb, a
    return res


def small(name):
    return load(name, 16)


def balloon_atlas():
    at = Atlas(128, 64)
    at.put(balloon_body(), 0, 0)
    at.put(balloon_shadow(), 24, 0)
    for i, s in enumerate(("normal", "hot", "pressed")):
        at.put(close_button(s), 64 + 16 * i, 0)
    at.put(balloon_tail(), 0, 32)
    at.put(balloon_tail_shadow(), 32, 32)
    icons = [(small("warning128.png"), 64, 16), (load("info16.png"), 80, 16), (load("897(16x16).png"), 96, 16),
             (load("229(16x16).png"), 112, 16), (load("214(16x16).png"), 64, 32), (load("690(16x16).png"), 80, 32),
             (muted_speaker(), 96, 32), (load("394(16x16).png"), 112, 32), (load("747(16x16).png"), 64, 48),
             (load("322(16x16).png"), 80, 48), (load("896(16x16).png"), 96, 48),
             (load("67(32x32).png", 16), 112, 48)]
    for img, x, y in icons:
        at.put(img, x, y)
    return at.u8()


# =============================================================================================
# Security Center
# =============================================================================================

def status_bar(col_top, col_bot, border):
    cv = Canvas(24, 24, 8)
    outer = sd_rrect(cv.x, cv.y, 12, 12, 12, 12, 5)
    inner = sd_rrect(cv.x, cv.y, 12, 12, 11, 11, 4)
    cv.over(border, cv.cover(outer))
    t = np.clip(cv.y / 24.0, 0, 1)[..., None]
    cv.over(col_top * (1 - t) + col_bot * t, cv.cover(inner))
    return cv.resolve()


def expand_button(up):
    cv = Canvas(20, 20, 8)
    circ = sd_circle(cv.x, cv.y, 10, 10, 8.5)
    cv.over(hexrgb("ffffff"), cv.cover(circ + 0.0))
    ring = cv.cover(circ) * (1 - cv.cover(sd_circle(cv.x, cv.y, 10, 10, 7.6)))
    cv.over(hexrgb("b5c4e6"), ring)
    from build_assets import sd_capsule
    col = hexrgb("215dc6")
    for oy in (-2.2, 2.2):
        s = -1 if up else 1
        a = sd_capsule(cv.x, cv.y, 7, 10 + oy - s * 1.6, 10, 10 + oy + s * 1.6, 0)
        b = sd_capsule(cv.x, cv.y, 10, 10 + oy + s * 1.6, 13, 10 + oy - s * 1.6, 0)
        cv.over(col, cv.cover(np.minimum(a, b) - 0.75))
    return cv.resolve()


def progress_chunk():
    # Luna progress block: light top, saturated middle, darker bottom (8 px wide, stretched in height)
    rows = np.array([hexrgb(c) for c in ("acedad", "7be47d", "4cda50", "2ed330", "2ed330", "30d633",
                                         "3fdb44", "4ddf50", "4ddf50", "3fdb44", "2fd032", "2ac62d",
                                         "26bd29", "22b225", "1ea620", "1b9a1d")])
    rgb = np.repeat(rows[:, None, :], 8, 1)
    return rgba_u8(rgb, np.ones((16, 8)))


def progress_frame():
    cv = Canvas(16, 16, 8)
    outer = sd_rrect(cv.x, cv.y, 8, 8, 8, 8, 3)
    inner = sd_rrect(cv.x, cv.y, 8, 8, 7, 7, 2)
    cv.over(hexrgb("686868"), cv.cover(outer))
    cv.over(np.array([1.0, 1.0, 1.0]), cv.cover(inner))
    return cv.resolve()


def sec_atlas():
    at = Atlas(128, 128)
    at.put(load("shield128.png", 64), 0, 0)
    at.put(load("warning128.png", 32), 64, 0)
    at.put(load("897(32x32).png"), 96, 0)
    at.put(load("67(32x32).png"), 64, 32)
    at.put(load("info128.png", 32), 96, 32)
    at.put(status_bar(hexrgb("ffffff"), hexrgb("cdeccb"), hexrgb("5fae5c")), 0, 64)
    at.put(status_bar(hexrgb("ffffff"), hexrgb("f6cfc8"), hexrgb("d2412f")), 24, 64)
    at.put(status_bar(hexrgb("ffffff"), hexrgb("f9ebb7"), hexrgb("d9a400")), 48, 64)
    at.put(expand_button(True), 72, 64)
    at.put(expand_button(False), 96, 64)
    at.put(progress_chunk(), 0, 96)
    at.put(progress_frame(), 16, 96)
    return at.u8()


TEXTURES = [
    ("xp_balloon_parts.tga", balloon_atlas, (128, 64)),
    ("sec_ui.tga", sec_atlas, (128, 128)),
]

SOUNDS = [
    ("xp_balloon_pop.ogg", "xp_balloon.wav"),
    ("xp_tray_ding.ogg", "xp_default.wav"),
    ("xp_tray_unplug.ogg", "xp_hardware_remove.wav"),
    ("sec_alert.ogg", "xp_exclamation.wav"),
]


def build_sound(dst, src):
    import soundfile as sf
    y, sr = sf.read(os.path.join(SRC, src), dtype="float64")
    if y.ndim > 1:
        y = y.mean(axis=1)
    y = y - np.mean(y)
    y = y * (10 ** (-3.0 / 20.0) / max(1e-9, np.abs(y).max()))   # -3 dBFS peak like the other RetroCRT sounds
    n = max(1, int(0.003 * sr))      # 3 ms fades: no click at either end
    y[:n] *= np.linspace(0, 1, n)
    y[-n:] *= np.linspace(1, 0, n)
    # pad to >= 0.25 s (very short Vorbis files can be dropped by some decoders)
    if len(y) < sr // 4:
        y = np.concatenate([y, np.zeros(sr // 4 - len(y))])
    sf.write(dst, y.astype(np.float32), sr, format="OGG", subtype="VORBIS")
    z, sr2 = sf.read(dst)
    return "%d Hz %.2fs peak %.2f" % (sr2, len(z) / sr2, np.abs(z).max())


def main(argv=None):
    ap = argparse.ArgumentParser(description="build RetroCRT tray / balloon / security media")
    ap.add_argument("--out", default=DEFAULT_OUT)
    ap.add_argument("--preview", metavar="DIR")
    ap.add_argument("--no-sound", action="store_true")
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
        print(f"wrote {name:22s} {w:4d}x{h:<3d} {size:7d} bytes  {'OK' if ok else 'READBACK MISMATCH'}")
        if args.preview:
            os.makedirs(args.preview, exist_ok=True)
            f = img.astype(np.float64) / 255.0
            bg = np.array([0.93, 0.91, 0.85])
            out = f[..., :3] * f[..., 3:4] + bg * (1 - f[..., 3:4])
            k = 6
            Image.fromarray((out * 255 + 0.5).astype(np.uint8)).resize((w * k, h * k), Image.NEAREST).save(
                os.path.join(args.preview, name.replace(".tga", ".png")))
    if not args.no_sound:
        for dst, src in SOUNDS:
            print(f"wrote {dst:22s} {build_sound(os.path.join(args.out, dst), src)}")
    return 1 if bad else 0


if __name__ == "__main__":
    sys.exit(main())
