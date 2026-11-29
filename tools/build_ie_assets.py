#!/usr/bin/env python3
"""
RetroCRT Internet Explorer 6 + fake 2004-2006 web media builder (IE.lua, Web.lua, Web2.lua).

Usage:  python build_ie_assets.py [--out DIR] [--preview DIR] [--only tex|snd]   (numpy, Pillow, soundfile)

Textures (../Media, 32-bit uncompressed TGA, power-of-two, straight alpha, bled RGB):
  ie_icons.tga     256x128  IE toolbar / status bar icons (ICONS below; Lua: IE.lua ICON table)
  ie_throbber.tga  256x64   the Windows-flag throbber: frame 0 = idle, 1..11 = waving flag (42x24 cells)
  ie_scroll.tga    64x64    XP Luna scroll bar parts (17 px): up / down buttons, thumb, grip, track
  web_atlas.tga    1024x512 page images (logos, badges, Tom, icons; Lua: Web.lua IMG table)
  web_glitter1.tga 128x128  tileable pink glitter (two phases, cross-faded = twinkle)
  web_glitter2.tga 128x128
  web_stars.tga    128x128  tileable night sky (GeoCities background)
Sounds:
  web_dialup.ogg   ~12 s    dial-up modem connect (cut from Wikimedia Commons "Dial up modem noises.ogg",
                            William Termini, released into the PUBLIC DOMAIN)
  ie_click.ogg              IE "Start Navigation" click   (Windows "Windows Navigation Start.wav")
  ie_popup.ogg              IE "Pop-up Blocked" sound     (Windows "Windows Pop-up Blocked.wav")

Sources (tools/ie_src, kept so this is re-runnable):
  *.png toolbar / status icons: Windows XP / IE6 artwork as shipped in the winXP web clone
      (github.com/ShizukuIchi/winXP, src/assets/windowsIcons). Microsoft art - personal use only.
  google_logo.gif (Google 2004), ms_logo.gif / ms_bloglogo.gif / nopic.gif / onlinenow.gif (MySpace 2005),
  msft.gif + msn_bullet.gif (MSN.com 2004), thottbot.jpg (Thottbot 2005), ebay_logo.gif (eBay 2004):
      fetched from the Internet Archive's Wayback Machine. Trademarks / art of their owners - personal use only.
  nav_start.wav, popup_blocked.wav: C:\\Windows\\Media (Microsoft sounds - personal use only).
  dialup_commons_pd.ogg: https://commons.wikimedia.org/wiki/File:Dial_up_modem_noises.ogg (public domain).
Generated here: throbber wave frames, scroll bar, Tom's photo, badges, sparkles, glitter, stars, envelopes.
Fonts (Media/web_font: Times New Roman, Verdana, Arial, Comic Sans MS, Courier New) are copied from
C:\\Windows\\Fonts (Microsoft fonts - personal use only).
"""

import argparse
import math
import os
import sys

import numpy as np
from PIL import Image, ImageDraw, ImageFont

HERE = os.path.dirname(os.path.abspath(__file__))
SRC = os.path.join(HERE, "ie_src")
sys.path.insert(0, HERE)
from build_assets import bleed_rgb, rgba_u8, write_tga, read_tga  # noqa: E402

DEFAULT_OUT = os.path.normpath(os.path.join(HERE, "..", "Media"))
FONTS = r"C:\Windows\Fonts"


def load(name):
    return np.asarray(Image.open(os.path.join(SRC, name)).convert("RGBA")).astype(np.float64) / 255.0


def pil_to_f(im):
    return np.asarray(im.convert("RGBA")).astype(np.float64) / 255.0


def place(canvas_w, canvas_h, items, pad=True):
    """items: [(rgba float array, x, y)] -> uint8 RGBA, edges repeated once (bilinear safety), RGB bled"""
    rgb = np.zeros((canvas_h, canvas_w, 3))
    a = np.zeros((canvas_h, canvas_w))
    for img, x, y in items:
        h, w = img.shape[:2]
        rgb[y:y + h, x:x + w] = img[..., :3]
        a[y:y + h, x:x + w] = img[..., 3]
    rgb = bleed_rgb(np.clip(rgb, 0, 1), a)
    return rgba_u8(rgb, np.clip(a, 0, 1))


def font(name, size):
    return ImageFont.truetype(os.path.join(FONTS, name), size)


# ------------------------------------------------------------------------------------------------
# ie_icons.tga
# ------------------------------------------------------------------------------------------------
ICONS = [  # name, file, x, y (cell origin; image drawn at its native size)
    ("back", "back.png", 0, 0), ("forward", "forward.png", 32, 0), ("stop", "stop.png", 64, 0),
    ("refresh", "refresh.png", 96, 0), ("home", "home.png", 128, 0), ("search", "299(32x32).png", 160, 0),
    ("favorites", "744(32x32).png", 192, 0), ("history", "history.png", 224, 0),
    ("mail", "mail.png", 0, 32), ("print", "17(32x32).png", 32, 32), ("edit", "edit.png", 64, 32),
    ("messenger", "msn.png", 96, 32), ("ie", "ie.png", 128, 32), ("msnfly", "853(32x32).png", 160, 32),
    ("redx32", "897(32x32).png", 192, 32),
    ("page", "ie-paper.png", 0, 64), ("earth", "earth.png", 16, 64), ("ie16", "896(16x16).png", 32, 64),
    ("info", "505(16x16).png", 48, 64), ("redx", "897(16x16).png", 64, 64), ("go", "290.png", 80, 64),
    ("dropdown", "dropdown.png", 96, 64), ("links", "links.png", 112, 64), ("folder", "folder.png", 128, 64),
    ("help", "747(16x16).png", 144, 64), ("folder2", "318(16x16).png", 160, 64), ("pc", "74(16x16).png", 176, 64),
]


def tex_icons():
    items = []
    for name, f, x, y in ICONS:
        img = load(f)
        items.append((img, x, y))
    # 16x16 lock (status bar, unused) / popup-blocked shield at (192,64): drawn
    items.append((draw_shield(), 192, 64))
    items.append((draw_envelope(False), 208, 64))
    items.append((draw_envelope(True), 224, 64))
    items.append((draw_check(), 240, 64))
    return place(256, 128, items)


def ss_draw(w, h, fn, ss=4):
    im = Image.new("RGBA", (w * ss, h * ss), (0, 0, 0, 0))
    fn(ImageDraw.Draw(im), ss)
    return pil_to_f(im.resize((w, h), Image.LANCZOS))


def draw_shield():
    def f(d, s):
        d.polygon([(2 * s, 2 * s), (8 * s, 0), (14 * s, 2 * s), (14 * s, 8 * s), (8 * s, 15 * s), (2 * s, 8 * s)],
                  fill=(214, 40, 30, 255), outline=(120, 10, 10, 255))
        d.rectangle([7 * s, 4 * s, 9 * s, 9 * s], fill=(255, 255, 255, 255))
        d.rectangle([7 * s, 10 * s, 9 * s, 12 * s], fill=(255, 255, 255, 255))
    return ss_draw(16, 16, f)


def draw_envelope(opened):
    def f(d, s):
        if opened:
            d.polygon([(1 * s, 7 * s), (8 * s, 2 * s), (15 * s, 7 * s), (15 * s, 14 * s), (1 * s, 14 * s)],
                      fill=(250, 246, 222, 255), outline=(110, 100, 60, 255))
            d.line([(1 * s, 7 * s), (8 * s, 11 * s), (15 * s, 7 * s)], fill=(110, 100, 60, 255), width=s)
        else:
            d.rectangle([1 * s, 3 * s, 15 * s, 13 * s], fill=(255, 236, 140, 255), outline=(130, 100, 20, 255))
            d.line([(1 * s, 3 * s), (8 * s, 9 * s), (15 * s, 3 * s)], fill=(130, 100, 20, 255), width=s)
    return ss_draw(16, 16, f)


def draw_check():
    def f(d, s):
        d.line([(3 * s, 8 * s), (6 * s, 12 * s), (13 * s, 3 * s)], fill=(20, 140, 20, 255), width=2 * s)
    return ss_draw(16, 16, f)


# ------------------------------------------------------------------------------------------------
# ie_throbber.tga: frame 0 = the static flag (windows.png 39x22), 1..11 = the flag waving
# ------------------------------------------------------------------------------------------------
TH_W, TH_H, TH_COLS = 42, 24, 6


def tex_throbber():
    src = load("windows.png")                 # 39x22, opaque light background with the flag
    h, w = src.shape[:2]
    bg = src[0, 0, :3].copy()
    items = []
    # isolate the flag: pixels far from the background colour
    diff = np.abs(src[..., :3] - bg).sum(-1)
    flag_a = np.clip((diff - 0.05) / 0.25, 0, 1)
    for i in range(12):
        frame = np.zeros((TH_H, TH_W, 4))
        frame[..., :3] = bg
        frame[..., 3] = 1
        if i == 0:
            frame[1:1 + h, 1:1 + w] = src
            # pad the extra column/row with the background
        else:
            ph = (i - 1) / 11.0 * 2 * math.pi
            yy, xx = np.mgrid[0:h, 0:w].astype(np.float64)
            # flag waves: vertical offset travelling left->right, stronger at the fly end
            cx = w / 2.0
            amp = 2.4 * np.clip((xx - 8) / (w - 8), 0, 1)
            dy = amp * np.sin(xx / 6.0 - ph)
            shade = 1.0 + 0.22 * np.cos(xx / 6.0 - ph) * np.clip((xx - 8) / (w - 8), 0, 1)
            sy = np.clip(yy - dy, 0, h - 1)
            y0 = np.floor(sy).astype(int)
            y1 = np.clip(y0 + 1, 0, h - 1)
            fy = (sy - y0)[..., None]
            xi = xx.astype(int)
            col = src[y0, xi] * (1 - fy) + src[y1, xi] * fy
            fa = (flag_a[y0, xi] * (1 - fy[..., 0]) + flag_a[y1, xi] * fy[..., 0])[..., None]
            rgb = bg * (1 - fa) + np.clip(col[..., :3] * shade[..., None], 0, 1) * fa
            frame[1:1 + h, 1:1 + w, :3] = rgb
        frame[1 + h:, :, :3] = bg
        frame[:, 1 + w:, :3] = bg
        cx, cy = (i % TH_COLS) * TH_W, (i // TH_COLS) * TH_H
        items.append((frame, cx, cy))
    return place(256, 64, items)


# ------------------------------------------------------------------------------------------------
# ie_scroll.tga: XP Luna scroll bar (17 px wide)
#   (0,0) up button 17x17, (17,0) down button 17x17, (34,0) thumb 17x32 (rows 0-3 top cap, 4-27 body,
#   28-31 bottom cap), (51,0) grip 8x8, (0,17) track 17x1 (stretched), (0,20) left/right buttons 17x17
# ------------------------------------------------------------------------------------------------
def rrect_alpha(w, h, r, ss=4):
    im = Image.new("L", (w * ss, h * ss), 0)
    ImageDraw.Draw(im).rounded_rectangle([0, 0, w * ss - 1, h * ss - 1], radius=r * ss, fill=255)
    return np.asarray(im.resize((w, h), Image.LANCZOS)).astype(np.float64) / 255.0


def luna_button(w, h, arrow=None):
    """XP Luna scroll button / thumb face: white rim, soft blue gradient, rounded 2 px"""
    out = np.zeros((h, w, 4))
    yy, xx = np.mgrid[0:h, 0:w].astype(np.float64)
    t = xx / max(1, w - 1)
    top = np.array([0xC8, 0xD6, 0xFB]) / 255.0
    bot = np.array([0xB4, 0xC8, 0xF6]) / 255.0
    face = top * (1 - t[..., None]) + bot * t[..., None]
    out[..., :3] = face
    a_outer = rrect_alpha(w, h, 3)
    a_inner = np.zeros((h, w))
    a_inner[1:h - 1, 1:w - 1] = rrect_alpha(w - 2, h - 2, 2)
    rim = np.array([1.0, 1.0, 1.0])
    edge = np.array([0xA6, 0xB8, 0xE4]) / 255.0
    out[..., :3] = face * a_inner[..., None] + edge * (1 - a_inner[..., None])
    # inner white highlight on the top/left
    hl = np.zeros((h, w))
    hl[1, 2:w - 2] = 0.6
    hl[2:h - 2, 1] = 0.6
    out[..., :3] = out[..., :3] * (1 - hl[..., None]) + rim * hl[..., None]
    out[..., 3] = a_outer
    if arrow:
        im = Image.new("L", (w * 4, h * 4), 0)
        d = ImageDraw.Draw(im)
        cx, cy = w * 2, h * 2
        s = 4
        if arrow == "up":
            pts = [(cx - 4 * s, cy + 2 * s), (cx, cy - 2 * s), (cx + 4 * s, cy + 2 * s)]
        elif arrow == "down":
            pts = [(cx - 4 * s, cy - 2 * s), (cx, cy + 2 * s), (cx + 4 * s, cy - 2 * s)]
        elif arrow == "left":
            pts = [(cx + 2 * s, cy - 4 * s), (cx - 2 * s, cy), (cx + 2 * s, cy + 4 * s)]
        else:
            pts = [(cx - 2 * s, cy - 4 * s), (cx + 2 * s, cy), (cx - 2 * s, cy + 4 * s)]
        d.line(pts, fill=255, width=int(2.2 * s), joint="curve")
        am = np.asarray(im.resize((w, h), Image.LANCZOS)).astype(np.float64)[..., None] / 255.0
        ac = np.array([0x4D, 0x61, 0x85]) / 255.0
        out[..., :3] = out[..., :3] * (1 - am) + ac * am
    return out


def tex_scroll():
    up = luna_button(17, 17, "up")
    down = luna_button(17, 17, "down")
    left = luna_button(17, 17, "left")
    right = luna_button(17, 17, "right")
    thumb_full = luna_button(17, 64)
    thumb = np.concatenate([thumb_full[:4], thumb_full[20:44], thumb_full[60:]], 0)   # 4 + 24 + 4
    grip = np.zeros((8, 8, 4))
    for r in range(0, 8, 2):
        grip[r, 0:7, :3] = np.array([0xEE, 0xF4, 0xFE]) / 255.0
        grip[r, 0:7, 3] = 1
        grip[r + 1, 1:8, :3] = np.array([0x8C, 0xB0, 0xF8]) / 255.0
        grip[r + 1, 1:8, 3] = 1
    track = np.zeros((1, 17, 4))
    t = np.linspace(0, 1, 17)
    a = np.array([0xF3, 0xF1, 0xEC]) / 255.0
    b = np.array([0xFE, 0xFE, 0xFB]) / 255.0
    track[0, :, :3] = a * (1 - t[:, None]) + b * t[:, None]
    track[0, :, 3] = 1
    track3 = np.repeat(track, 3, 0)
    return place(64, 64, [(up, 0, 0), (down, 17, 0), (thumb, 34, 0), (grip, 51, 0), (track3, 0, 17),
                          (left, 0, 20), (right, 17, 20)])


# ------------------------------------------------------------------------------------------------
# web_atlas.tga (1024x512): page images. Rects printed as Lua (Web.lua IMG)
# ------------------------------------------------------------------------------------------------
def gif(name):
    return load(name)


def draw_tom():
    """A stand-in for Tom's famous profile photo: a guy in a white T-shirt turning back to the camera
    in front of a whiteboard (drawn, not a photo)."""
    S = 4
    W = H = 96
    im = Image.new("RGBA", (W * S, H * S), (238, 238, 232, 255))
    d = ImageDraw.Draw(im)
    # whiteboard scribbles
    for i, (x0, y0, x1, y1, c) in enumerate([(8, 10, 40, 14, (60, 90, 200)), (10, 20, 34, 23, (200, 40, 40)),
                                             (60, 8, 90, 12, (60, 90, 200)), (66, 18, 88, 20, (40, 140, 60))]):
        d.line([(x0 * S, y0 * S), ((x0 + x1) / 2 * S, (y0 - 2) * S), (x1 * S, y1 * S)], fill=c + (255,), width=S)
    d.rectangle([0, 0, W * S, 3 * S], fill=(170, 170, 170, 255))
    # body: white T-shirt, shoulders turned
    d.ellipse([10 * S, 62 * S, 92 * S, 140 * S], fill=(252, 252, 252, 255), outline=(200, 200, 200, 255), width=S)
    d.polygon([(40 * S, 64 * S), (56 * S, 64 * S), (50 * S, 72 * S)], fill=(214, 170, 140, 255))
    # neck + head (turned 3/4 toward the camera)
    d.rectangle([40 * S, 52 * S, 56 * S, 66 * S], fill=(222, 178, 146, 255))
    d.ellipse([30 * S, 22 * S, 64 * S, 60 * S], fill=(232, 190, 158, 255))
    d.ellipse([56 * S, 36 * S, 64 * S, 46 * S], fill=(222, 178, 146, 255))       # ear
    d.chord([28 * S, 16 * S, 66 * S, 44 * S], 180, 360, fill=(70, 46, 30, 255))  # hair
    d.rectangle([28 * S, 28 * S, 34 * S, 40 * S], fill=(70, 46, 30, 255))
    # face: eyes + big grin
    for ex in (38, 49):
        d.ellipse([ex * S, 36 * S, (ex + 4) * S, 39 * S], fill=(50, 40, 40, 255))
    d.chord([37 * S, 44 * S, 55 * S, 54 * S], 0, 180, fill=(255, 255, 255, 255), outline=(150, 80, 70, 255), width=S)
    return pil_to_f(im.resize((W, H), Image.LANCZOS))


def draw_badge(w, h, bg, lines, fg=(255, 255, 255), border=(0, 0, 0), icon=None):
    S = 4
    im = Image.new("RGBA", (w * S, h * S), bg + (255,))
    d = ImageDraw.Draw(im)
    d.rectangle([0, 0, w * S - 1, h * S - 1], outline=border + (255,), width=S)
    x0 = 3
    if icon == "e":
        d.ellipse([3 * S, 5 * S, 24 * S, 26 * S], fill=(255, 255, 255, 255))
        fe = font("timesbd.ttf", 26 * S)
        d.text((6 * S, 1 * S), "e", font=fe, fill=(30, 100, 210, 255))
        d.arc([1 * S, 9 * S, 27 * S, 21 * S], 200, 340, fill=(240, 190, 30, 255), width=2 * S)
        x0 = 28
    elif icon == "n":
        d.rectangle([3 * S, 4 * S, 25 * S, 26 * S], fill=(0, 40, 90, 255))
        fe = font("arialbd.ttf", 22 * S)
        d.text((7 * S, 3 * S), "N", font=fe, fill=(255, 255, 255, 255))
        x0 = 28
    y = 3
    for text, size, bold in lines:
        f = font("verdanab.ttf" if bold else "verdana.ttf", size * S)
        d.text((x0 * S, y * S), text, font=f, fill=fg + (255,))
        y += size + (1 if len(lines) > 2 else 2)
    return pil_to_f(im.resize((w, h), Image.LANCZOS))


def draw_construction():
    S = 4
    w, h = 128, 40
    im = Image.new("RGBA", (w * S, h * S), (255, 214, 0, 255))
    d = ImageDraw.Draw(im)
    # diagonal hazard stripes top and bottom
    for band in ((0, 7), (33, 40)):
        for x in range(-40, w + 40, 10):
            d.polygon([(x * S, band[1] * S), ((x + 5) * S, band[1] * S), ((x + 5 + 7) * S, band[0] * S),
                       ((x + 7) * S, band[0] * S)], fill=(0, 0, 0, 255))
    f = font("arialbd.ttf", 10 * S)
    t = "UNDER CONSTRUCTION"
    tw = d.textlength(t, font=f)
    d.text(((w * S - tw) / 2, 13 * S), t, font=f, fill=(0, 0, 0, 255))
    d.rectangle([0, 0, w * S - 1, h * S - 1], outline=(0, 0, 0, 255), width=S)
    return pil_to_f(im.resize((w, h), Image.LANCZOS))


def draw_digger():
    """little construction worker with a shovel, 32x32 (2 frames side by side -> 64x32)"""
    frames = []
    for fr in range(2):
        S = 4
        im = Image.new("RGBA", (32 * S, 32 * S), (0, 0, 0, 0))
        d = ImageDraw.Draw(im)
        dy = 1 if fr else 0
        d.ellipse([11 * S, (3 + dy) * S, 19 * S, (11 + dy) * S], fill=(240, 196, 150, 255))
        d.chord([10 * S, (1 + dy) * S, 20 * S, (9 + dy) * S], 180, 360, fill=(255, 210, 0, 255))
        d.rectangle([10 * S, (11 + dy) * S, 20 * S, (21 + dy) * S], fill=(230, 100, 20, 255))
        d.rectangle([11 * S, 21 * S, 14 * S, 30 * S], fill=(40, 60, 140, 255))
        d.rectangle([16 * S, 21 * S, 19 * S, 30 * S], fill=(40, 60, 140, 255))
        ang = (-0.6 if fr else 0.2)
        x0, y0 = 20 * S, (14 + dy) * S
        x1, y1 = x0 + int(12 * S * math.cos(ang)), y0 + int(12 * S * math.sin(ang) + 8 * S)
        d.line([(x0, y0), (x1, y1)], fill=(120, 80, 40, 255), width=2 * S)
        d.ellipse([x1 - 3 * S, y1 - 2 * S, x1 + 3 * S, y1 + 3 * S], fill=(150, 150, 160, 255))
        frames.append(pil_to_f(im.resize((32, 32), Image.LANCZOS)))
    return np.concatenate(frames, 1)


def draw_sparkle(n=16, color=(255, 255, 255)):
    S = 4
    im = Image.new("RGBA", (n * S, n * S), (0, 0, 0, 0))
    d = ImageDraw.Draw(im)
    c = n * S / 2
    r = n * S / 2 - S
    d.polygon([(c, c - r), (c + r * 0.18, c - r * 0.18), (c + r, c), (c + r * 0.18, c + r * 0.18), (c, c + r),
               (c - r * 0.18, c + r * 0.18), (c - r, c), (c - r * 0.18, c - r * 0.18)], fill=color + (255,))
    im2 = im.resize((n, n), Image.LANCZOS)
    f = pil_to_f(im2)
    yy, xx = np.mgrid[0:n, 0:n]
    rr = np.hypot(xx - (n - 1) / 2, yy - (n - 1) / 2) / (n / 2)
    glow = np.clip(1 - rr, 0, 1) ** 2 * 0.6
    f[..., 3] = np.clip(np.maximum(f[..., 3], glow), 0, 1)
    f[..., :3] = np.array(color) / 255.0
    return f


def draw_new():
    S = 4
    im = Image.new("RGBA", (28 * S, 12 * S), (0, 0, 0, 0))
    d = ImageDraw.Draw(im)
    d.rounded_rectangle([0, 0, 28 * S - 1, 12 * S - 1], radius=3 * S, fill=(230, 0, 0, 255))
    f = font("verdanab.ttf", 9 * S)
    d.text((3 * S, 0), "NEW!", font=f, fill=(255, 255, 0, 255))
    return pil_to_f(im.resize((28, 12), Image.LANCZOS))


def draw_email_bar():
    """MSN Hotmail header strip 4x32 (blue gradient), stretched horizontally"""
    out = np.zeros((32, 4, 4))
    t = np.linspace(0, 1, 32)[:, None]
    a = np.array([0x5A, 0x8C, 0xDE]) / 255.0
    b = np.array([0x1C, 0x4E, 0xB2]) / 255.0
    out[..., :3] = (a * (1 - t) + b * t)[:, None, :]
    out[..., 3] = 1
    return out


ATLAS = [  # name, builder -> float RGBA
    ("google", lambda: gif("google_logo.gif")),
    ("myspace", lambda: gif("ms_logo.gif")),
    ("myspacesmall", lambda: gif("ms_bloglogo.gif")),
    ("thottbot", lambda: gif("thottbot.jpg")),
    ("ebay", lambda: gif("ebay_logo.gif")),
    ("msn", lambda: gif("msft.gif")),
    ("nopic", lambda: gif("nopic.gif")),
    ("onlinenow", lambda: gif("onlinenow.gif")),
    ("bullet", lambda: gif("msn_bullet.gif")),
    ("tom", draw_tom),
    ("construction", draw_construction),
    ("digger", draw_digger),
    ("badge_ie", lambda: draw_badge(88, 31, (0, 0, 120), [("Microsoft", 7, False), ("Internet", 8, True), ("Explorer", 8, True)],
                                     icon="e")),
    ("badge_ns", lambda: draw_badge(88, 31, (0, 0, 0), [("Netscape", 9, True), ("Now!", 9, True)],
                                     fg=(255, 255, 0), icon="n")),
    ("badge_800", lambda: draw_badge(88, 31, (192, 192, 192), [("Best viewed", 8, True), ("800 x 600", 9, True)],
                                      fg=(0, 0, 0))),
    ("badge_notepad", lambda: draw_badge(88, 31, (255, 255, 255), [("Made with", 8, False), ("NOTEPAD", 10, True)],
                                          fg=(0, 0, 128))),
    ("sparkle", lambda: draw_sparkle(16)),
    ("sparklepink", lambda: draw_sparkle(16, (255, 120, 220))),
    ("new", draw_new),
    ("hmbar", draw_email_bar),
]


def tex_atlas():
    W, H = 1024, 512
    x = y = 0
    rowh = 0
    items, rects = [], []
    for name, fn in ATLAS:
        img = fn()
        h, w = img.shape[:2]
        if x + w + 2 > W:
            x = 0
            y += rowh + 2
            rowh = 0
        items.append((img, x, y))
        rects.append((name, x, y, w, h))
        x += w + 2
        rowh = max(rowh, h)
    assert y + rowh <= H, "atlas overflow"
    tex_atlas.rects = rects
    return place(W, H, items)


def tex_glitter(seed):
    rng = np.random.default_rng(seed)
    n = 128
    rgb = np.zeros((n, n, 3))
    base = np.array([0.06, 0.0, 0.05])
    rgb[:] = base
    for _ in range(260):
        cx, cy = rng.integers(0, n, 2)
        r = rng.choice([0.6, 1.0, 1.4, 2.2], p=[0.45, 0.3, 0.17, 0.08])
        col = [np.array([1.0, 0.35, 0.8]), np.array([1, 0.8, 1]), np.array([0.85, 0.2, 1.0]),
               np.array([1, 1, 1])][rng.integers(0, 4)]
        bright = rng.uniform(0.4, 1.0)
        yy, xx = np.mgrid[0:n, 0:n]
        dx = (xx - cx + n / 2) % n - n / 2
        dy = (yy - cy + n / 2) % n - n / 2
        d = np.hypot(dx, dy)
        star = np.exp(-(d / r) ** 2) + 0.5 * np.exp(-(np.abs(dx) / (r * 3.5)) ** 2 - (np.abs(dy) / 0.5) ** 2) * (r > 1.3) \
            + 0.5 * np.exp(-(np.abs(dy) / (r * 3.5)) ** 2 - (np.abs(dx) / 0.5) ** 2) * (r > 1.3)
        rgb += star[..., None] * col * bright
    return rgba_u8(np.clip(rgb, 0, 1), np.ones((n, n)))


def tex_stars():
    rng = np.random.default_rng(7)
    n = 128
    rgb = np.zeros((n, n, 3))
    rgb[:] = np.array([0.0, 0.0, 0.03])
    for _ in range(70):
        cx, cy = rng.integers(0, n, 2)
        b = rng.uniform(0.35, 1.0)
        rgb[cy, cx] = b
        if rng.random() < 0.15:
            for dx, dy in ((1, 0), (-1, 0), (0, 1), (0, -1)):
                rgb[(cy + dy) % n, (cx + dx) % n] = b * 0.45
    return rgba_u8(np.clip(rgb, 0, 1), np.ones((n, n)))


TEXTURES = [
    ("ie_icons.tga", tex_icons, (256, 128)),
    ("ie_throbber.tga", tex_throbber, (256, 64)),
    ("ie_scroll.tga", tex_scroll, (64, 64)),
    ("web_atlas.tga", tex_atlas, (1024, 512)),
    ("web_glitter1.tga", lambda: tex_glitter(11), (128, 128)),
    ("web_glitter2.tga", lambda: tex_glitter(12), (128, 128)),
    ("web_stars.tga", tex_stars, (128, 128)),
]


# ------------------------------------------------------------------------------------------------
# sounds
# ------------------------------------------------------------------------------------------------
def snd_read(name):
    import soundfile as sf
    y, sr = sf.read(os.path.join(SRC, name), dtype="float64")
    if y.ndim > 1:
        y = y.mean(1)
    return y, sr


def fade(y, sr, fin=0.01, fout=0.01):
    n1, n2 = int(fin * sr), int(fout * sr)
    if n1:
        y[:n1] *= np.linspace(0, 1, n1)
    if n2:
        y[-n2:] *= np.linspace(1, 0, n2)
    return y


def norm(y, peak):
    m = np.max(np.abs(y)) + 1e-12
    return y * (peak / m)


def snd_dialup():
    y, sr = snd_read("dialup_commons_pd.ogg")
    parts = [(1.0, 4.2, 0.02, 0.05), (6.3, 9.6, 0.05, 0.05), (14.8, 21.5, 0.05, 1.6)]
    out = [fade(y[int(a * sr):int(b * sr)].copy(), sr, fi, fo) for a, b, fi, fo in parts]
    gap = np.zeros(int(0.25 * sr))
    z = np.concatenate([out[0], gap, out[1], gap, out[2]])
    return norm(z, 0.45), sr


def snd_click():
    y, sr = snd_read("nav_start.wav")
    return norm(fade(y.copy(), sr, 0.0, 0.005), 0.30), sr


def snd_popup():
    y, sr = snd_read("popup_blocked.wav")
    return norm(fade(y.copy(), sr, 0.0, 0.02), 0.40), sr


SOUNDS = [("web_dialup.ogg", snd_dialup), ("ie_click.ogg", snd_click), ("ie_popup.ogg", snd_popup)]


def write_ogg(path, y, sr):
    import soundfile as sf
    y = np.asarray(y, dtype=np.float32)
    try:
        sf.write(path, y, sr, format="OGG", subtype="VORBIS", compression_level=0.3)
    except TypeError:
        sf.write(path, y, sr, format="OGG", subtype="VORBIS")
    return os.path.getsize(path)


def main(argv=None):
    ap = argparse.ArgumentParser(description="build RetroCRT Internet Explorer / web media")
    ap.add_argument("--out", default=DEFAULT_OUT)
    ap.add_argument("--preview", metavar="DIR")
    ap.add_argument("--only", choices=["tex", "snd"])
    ap.add_argument("--files", nargs="*")
    args = ap.parse_args(argv)
    os.makedirs(args.out, exist_ok=True)
    bad = 0
    if args.only != "snd":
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
            print(f"wrote {name:17s} {w:4d}x{h:<4d} {size:8d} bytes  {'OK' if ok else 'READBACK MISMATCH'}")
            if args.preview:
                os.makedirs(args.preview, exist_ok=True)
                f = img.astype(np.float64) / 255.0
                bg = np.array([0.95, 0.0, 0.95])
                out = f[..., :3] * f[..., 3:4] + bg * (1 - f[..., 3:4])
                k = max(1, 512 // max(w, h))
                Image.fromarray((out * 255 + 0.5).astype(np.uint8)).resize((w * k, h * k), Image.NEAREST).save(
                    os.path.join(args.preview, name.replace(".tga", ".png")))
            if name == "web_atlas.tga":
                print("-- Web.lua IMG (atlas 1024x512): name = { x, y, w, h }")
                for r in tex_atlas.rects:
                    print("    %s = { %d, %d, %d, %d }," % r)
    if args.only != "tex":
        for name, fn in SOUNDS:
            if args.files and name not in args.files:
                continue
            y, sr = fn()
            size = write_ogg(os.path.join(args.out, name), y, sr)
            print(f"wrote {name:17s} {len(y) / sr:6.2f} s {size:8d} bytes")
    return 1 if bad else 0


if __name__ == "__main__":
    sys.exit(main())
