#!/usr/bin/env python3
"""
RetroCRT MSN Messenger media builder (MSN.lua / MSNChat.lua / MsnSound.lua).

Usage:  python build_msn_assets.py [--out DIR] [--preview DIR] [--lua]     (numpy + Pillow + soundfile)

Builds into ../Media:
  msn_ui.tga      512x256  UI atlas (status buddies, toolbar / format-bar icons, tray icons, logos,
                           toast pictures, display-picture frame); --lua prints the ATLAS table that
                           MSN.lua carries (MSN.ATLAS, texel rects x, y, w, h)
  msn_emo.tga     256x256  the 79 classic MSN emoticons, 19x19 on a 21 px grid, 12 per row, in the
                           order of msn_src/emoticons/map.json (index -> cell); MSNChat.lua EMOTICONS
  msn_signin.tga  256x256  the 32-frame "Signing in..." spinning buddies, 48x36 on a 49x36 grid, 5 per row
  msn_dp.tga      256x256  default display pictures 96x96 on a 128 grid: default buddy, chess pieces,
                           friendly dog, rubber ducky
  msn_swoosh.tga  256x256  MSN 7.5's white window swoosh (485x324 scaled to 256x171, top-left)
  msn_message.ogg / msn_online.ogg / msn_nudge.ogg / msn_mail.ogg
                           MSN's type.wav / online.wav / nudge.wav / newemail.wav:
                           mono, DC removed, -3 dBFS peak, 4 ms fades, OGG Vorbis

Sources (tools/msn_src, kept so this is re-runnable):
  ui/, emoticons/, signin/, dp/, swoosh.png: MSN Messenger 7.5.0322 (2005) artwork as extracted from
      msnmsgr.exe in github.com/anisayari/codex-messenger (public/msn-assets/msn75); a few status icons
      are the original buddies with MSN's own badges composited on (status/16 composed*).
  sounds/: the original MSN Messenger WAVs from the npm package nodebb-plugin-soundpack-vintage-im.
  All of it is Microsoft's art / sound: personal use only, do not redistribute.
"""

import argparse
import json
import os
import sys

import numpy as np
from PIL import Image

HERE = os.path.dirname(os.path.abspath(__file__))
SRC = os.path.join(HERE, "msn_src")
sys.path.insert(0, HERE)
from build_assets import bleed_rgb, rgba_u8, write_tga, read_tga  # noqa: E402

DEFAULT_OUT = os.path.normpath(os.path.join(HERE, "..", "Media"))


def load(rel, size=None):
    im = Image.open(os.path.join(SRC, rel)).convert("RGBA")
    if size and im.size != size:
        im = im.resize(size, Image.LANCZOS)
    return np.asarray(im).astype(np.float64) / 255.0


def compose(base, badge, x, y):
    """alpha-over a badge onto a copy of base at (x, y)"""
    out = base.copy()
    h, w = badge.shape[:2]
    dst = out[y:y + h, x:x + w]
    a = badge[..., 3:4]
    rgb = badge[..., :3] * a + dst[..., :3] * dst[..., 3:4] * (1 - a)
    al = a + dst[..., 3:4] * (1 - a)
    dst[..., :3] = np.where(al > 1e-6, rgb / np.maximum(al, 1e-6), 0)
    dst[..., 3:4] = al
    return out


def canvas(w, h):
    return np.zeros((h, w, 3)), np.zeros((h, w))


def put(rgb, a, img, x, y):
    h, w = img.shape[:2]
    rgb[y:y + h, x:x + w] = img[..., :3]
    a[y:y + h, x:x + w] = img[..., 3]


def finish(rgb, a):
    return rgba_u8(bleed_rgb(np.clip(rgb, 0, 1), a), np.clip(a, 0, 1))


# ------------------------------------------------------------------------------------------------
# msn_ui.tga: hand-placed rows (stable coordinates; MSN.lua ATLAS mirrors UI_ATLAS)
# ------------------------------------------------------------------------------------------------
def procedural(name):
    """small glyphs MSN drew with GDI: menu check / bullet, dropdown and scroll arrows"""
    g = np.zeros((16, 16, 4))
    ink = np.array([0.0, 0.0, 0.0])
    if name == "i_check":
        pts = [(4, 8), (5, 9), (6, 10), (7, 9), (8, 8), (9, 7), (10, 6), (11, 5)]
        for x, y in pts:
            for dy in range(3):
                g[y + dy - 1, x, :3] = ink; g[y + dy - 1, x, 3] = 1
    elif name == "i_dot":
        yy, xx = np.mgrid[0:16, 0:16] + 0.5
        d = np.sqrt((xx - 8) ** 2 + (yy - 8) ** 2)
        g[..., 3] = np.clip(3.0 - d, 0, 1)
    elif name in ("a_down", "a_up", "a_sdown", "a_right"):
        # 7-5-3-1 px triangle centred on (8, 8): dropdown arrows black, scrollbar arrows Luna navy
        col = np.array([0.30, 0.38, 0.55]) if name in ("a_up", "a_sdown") else np.array([0.0, 0.0, 0.0])
        for i, half in enumerate((3, 2, 1, 0)):
            for j in range(8 - half, 8 + half + 1):
                if name == "a_right":
                    y, x = j - 1, 6 + i
                elif name == "a_up":
                    y, x = 9 - i, j - 1
                else:
                    y, x = 6 + i, j - 1
                g[y, x, :3] = col
                g[y, x, 3] = 1
    return g


UI_ROWS = [
    # (y, [(name, source or callable, size or None)])  - each item placed left to right with 1 px gap
    (0, [("st_online", "ui/st_online.png"), ("st_offline", "ui/st_offline.png"), ("st_busy", "ui/st_busy.png"),
         ("st_away", "ui/st_away.png"), ("st_blocked", "ui/st_blocked.png"), ("st_blockedoff", "ui/st_blockedoff.png"),
         ("st_phone", "phone"), ("st_mobile", "ui/st_mobile.png"), ("w_conv", "ui/w_conv.png"),
         ("w_msn", "ui/w_msn.png"), ("tray_online", "ui/w_msn.png"), ("tray_offline", "ui/tray_offline.png"),
         ("tray_busy", "tray_busy"), ("tray_away", "tray_away"), ("i_butterfly", "ui/i_butterfly.png"),
         ("i_emo", "ui/i_emo.png"), ("i_wink", "ui/i_wink.png"), ("i_voice", "ui/i_voice.png"),
         ("i_bg", "ui/i_bg.png"), ("i_font", "ui/i_font.png"), ("i_gift", "ui/i_gift.png"),
         ("i_nudge", "ui/i_nudge.png"), ("i_add", "ui/i_add.png")]),
    (21, [("i_check", "@i_check"), ("i_dot", "@i_dot"), ("a_down", "@a_down"), ("a_right", "@a_right"),
          ("a_up", "@a_up"), ("a_sdown", "@a_sdown"), ("a_open", "ui/a_open.png"), ("a_closed", "ui/a_closed.png"),
          ("a_close", "ui/a_close.png"), ("a_close_hot", "ui/a_close_hot.png"), ("t_block", "ui/t_block.png"),
          ("x_expand_down", "ui/expand_down.png"), ("x_expand_up", "ui/expand_up.png"),
          ("i_im", "ui/w_conv.png"), ("i_mail", ("ui/t_mail.png", (16, 16))), ("i_file", ("ui/t_files.png", (17, 16))),
          ("i_today", "ui/i_butterfly.png"), ("i_contacts", "ui/st_online.png"),
          ("logo_small", "ui/logo_small.png")]),
    (44, [("t_invite", "ui/t_invite.png"), ("t_files", "ui/t_files.png"), ("t_webcam", "ui/t_webcam.png"),
          ("t_audio", "ui/t_audio.png"), ("t_activities", "ui/t_activities.png"), ("t_games", "ui/t_games.png"),
          ("t_mail", "ui/t_mail.png"), ("toast_online", "ui/toast_online.png"), ("toast_mail", "ui/toast_mail.png"),
          ("toast_bell", "ui/toast_bell.png"), ("dp_frame", "ui/dp_frame.png")]),
    (92, [("banner", "ui/banner.gif"), ("butterfly", "ui/butterfly75.gif"), ("send_normal", "ui/send_normal.png"),
          ("send_hot", "ui/send_hot.png")]),
]
UI_W, UI_H = 512, 256


def ui_item(src):
    if isinstance(src, tuple):
        return load(src[0], src[1])
    if src.startswith("@"):
        return procedural(src[1:])
    if src == "phone":
        return compose(load("ui/buddy16_green.png"), load("ui/badge_phone.png"), 10, 3)
    if src in ("tray_busy", "tray_away"):
        badge = load("ui/badge10_busy.png" if src == "tray_busy" else "ui/badge10_away.png")
        return compose(load("ui/w_msn.png"), badge, 6, 6)
    return load(src)


def tex_ui(atlas_out=None):
    rgb, a = canvas(UI_W, UI_H)
    atlas = {}
    for y, items in UI_ROWS:
        x = 0
        for name, src in items:
            img = ui_item(src)
            h, w = img.shape[:2]
            if x + w > UI_W:
                raise RuntimeError(f"msn_ui row y={y} overflows at {name}")
            put(rgb, a, img, x, y)
            atlas[name] = (x, y, w, h)
            x += w + 1
    if atlas_out is not None:
        atlas_out.update(atlas)
    return finish(rgb, a)


# ------------------------------------------------------------------------------------------------
# emoticons / sign-in frames / display pictures / swoosh
# ------------------------------------------------------------------------------------------------
EMO_STRIDE, EMO_COLS = 21, 12


def emoticon_list():
    with open(os.path.join(SRC, "emoticons", "map.json"), encoding="utf-8") as fh:
        data = json.load(fh)
    return sorted(data["emoticons"], key=lambda e: e["index"])


def tex_emo():
    rgb, a = canvas(256, 256)
    for e in emoticon_list():
        i = e["index"]
        img = load("emoticons/emoticon-%03d.png" % i)
        put(rgb, a, img, (i % EMO_COLS) * EMO_STRIDE, (i // EMO_COLS) * EMO_STRIDE)
    return finish(rgb, a)


def tex_signin():
    rgb, a = canvas(256, 256)
    for i in range(32):
        img = load("signin/signin_%02d.png" % i)
        put(rgb, a, img, (i % 5) * 49, (i // 5) * 36)   # 49 x 36 grid (frames are clear at top/bottom)
    return finish(rgb, a)


DP_FILES = ["dp/default.png", "dp/chess-pieces.png", "dp/friendly-dog.png", "dp/rubber-ducky.png"]


def tex_dp():
    rgb, a = canvas(256, 256)
    for i, f in enumerate(DP_FILES):
        img = load(f, (96, 96))
        img[..., 3] = 1.0                     # display pictures are opaque squares
        put(rgb, a, img, (i % 2) * 128, (i // 2) * 128)
    return finish(rgb, a)


def tex_swoosh():
    rgb, a = canvas(256, 256)
    put(rgb, a, load("swoosh.png", (256, 171)), 0, 0)
    return finish(rgb, a)


TEXTURES = [
    ("msn_ui.tga", tex_ui, (UI_W, UI_H)),
    ("msn_emo.tga", tex_emo, (256, 256)),
    ("msn_signin.tga", tex_signin, (256, 256)),
    ("msn_dp.tga", tex_dp, (256, 256)),
    ("msn_swoosh.tga", tex_swoosh, (256, 256)),
]

SOUNDS = [
    ("msn_message.ogg", "sounds/msn-type.wav"),
    ("msn_online.ogg", "sounds/msn-online.wav"),
    ("msn_nudge.ogg", "sounds/msn-nudge.wav"),
    ("msn_mail.ogg", "sounds/msn-newemail.wav"),
]


def build_sound(src, dst):
    import soundfile as sf
    y, sr = sf.read(os.path.join(SRC, src), dtype="float64")
    if y.ndim > 1:
        y = y.mean(axis=1)                   # mono like the rest of the MSN set
    y = y - np.mean(y)                       # 8-bit unsigned sources: drop any DC offset
    y = y * (10 ** (-3.0 / 20.0) / max(1e-9, np.abs(y).max()))   # -3 dBFS peak
    n = int(0.004 * sr)                      # 4 ms fades: no click at either end
    y[:n] *= np.linspace(0, 1, n)
    y[-n:] *= np.linspace(1, 0, n)
    sf.write(dst, y.astype(np.float32), sr, format="OGG", subtype="VORBIS")
    z, sr2 = sf.read(dst)
    return sr2, len(z) / sr2, float(np.abs(z).max())


def main(argv=None):
    ap = argparse.ArgumentParser(description="build RetroCRT MSN Messenger media")
    ap.add_argument("--out", default=DEFAULT_OUT)
    ap.add_argument("--preview", metavar="DIR")
    ap.add_argument("--lua", action="store_true", help="print the msn_ui ATLAS table for MSN.lua")
    ap.add_argument("--no-sounds", action="store_true")
    args = ap.parse_args(argv)
    os.makedirs(args.out, exist_ok=True)
    bad = 0
    atlas = {}
    for name, build, (w, h) in TEXTURES:
        img = build(atlas) if build is tex_ui else build()
        if img.shape[:2] != (h, w):
            raise RuntimeError(f"{name}: built {img.shape[1]}x{img.shape[0]}, want {w}x{h}")
        path = os.path.join(args.out, name)
        size = write_tga(path, img)
        _hdr, back, _n = read_tga(path)
        ok = np.array_equal(back, img)
        bad += not ok
        print(f"wrote {name:15s} {w:4d}x{h:<3d} {size:7d} bytes  {'OK' if ok else 'READBACK MISMATCH'}")
        if args.preview:
            os.makedirs(args.preview, exist_ok=True)
            f = img.astype(np.float64) / 255.0
            bg = np.array([0.95, 0.0, 0.95])
            out = f[..., :3] * f[..., 3:4] + bg * (1 - f[..., 3:4])
            k = 2
            Image.fromarray((out * 255 + 0.5).astype(np.uint8)).resize((w * k, h * k), Image.NEAREST).save(
                os.path.join(args.preview, name.replace(".tga", ".png")))
    if not args.no_sounds:
        for name, src in SOUNDS:
            sr, dur, peak = build_sound(src, os.path.join(args.out, name))
            print(f"wrote {name:15s} {sr} Hz {dur:.3f}s peak {peak:.2f}")
    if args.lua:
        print("local ATLAS_W, ATLAS_H = %d, %d" % (UI_W, UI_H))
        print("local ATLAS = {")
        for name, (x, y, w, h) in sorted(atlas.items(), key=lambda kv: (kv[1][1], kv[1][0])):
            print("    %s = { %d, %d, %d, %d }," % (name, x, y, w, h))
        print("}")
        print("-- emoticons (msn_emo.tga, 21 px grid, 12 per row): index, codes")
        for e in emoticon_list():
            print("    { %d, %s }," % (e["index"], ", ".join(json.dumps(c) for c in e["codes"])))
    return 1 if bad else 0


if __name__ == "__main__":
    sys.exit(main())
