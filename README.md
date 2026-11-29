<div align="center">

<img src="branding/retrocrt_logo_400.png" alt="RetroCRT logo" width="200">

# RetroCRT

**World of Warcraft, the way it looked in 2004.**<br>
A curved CRT tube in a black PC monitor, scanlines and phosphor glow,<br>
and a full Windows XP desktop around your game.

[![License: MIT](https://img.shields.io/badge/license-MIT-8cff9a?style=flat-square)](LICENSE)
[![Version](https://img.shields.io/badge/version-1.0.0-2b71e0?style=flat-square)](RetroCRT.toc)
[![WoW Forever](https://img.shields.io/badge/WoW-Forever%20client-f0b400?style=flat-square)](#-install)
[![Interface](https://img.shields.io/badge/interface-16001-555555?style=flat-square)](RetroCRT.toc)

[Features](#-features) · [Screenshots](#-screenshots) · [Install](#-install) · [Commands](#%EF%B8%8F-commands) · [Your music](#-your-own-music) · [Good to know](#-good-to-know)

<br>

<img src="branding/screenshots/01_start_menu.jpg" alt="The game on a CRT with the Windows XP Start menu open" width="100%">

</div>

---

## ✨ Features

### 📺 The monitor

- **Any tube shape:** 4:3, 5:4, **3:2** (default), 16:10 or full width, framed by a black late-90s monitor case with its stand
- **The real CRT look:** scanlines, shadow / slot / aperture-grille phosphor mask, curvature, vignette, glass glare, phosphor glow and bloom
- **Imperfections included:** flicker, noise, a rolling refresh bar, colour temperature 9300 K / 6500 K / 5000 K
- **Power it on:** the "thunk", the hum and the picture blooming open; power-off collapses to a dot; degauss wobble; static after loading screens
- **Bezel buttons:** power with LED, MENU, and a screen-size button with a dropdown of every aspect ratio
- **Presets:** Default, Classic, Arcade and Old TV, plus retro resolution (draw the world at 1024×768, 800×600 or 640×480)

### 🪟 Windows XP, around your game

- **Luna taskbar** with Start button, task buttons, tray and clock. The game and its UI sit above it, like a window
- **Minimize the game.** Click *World of Warcraft* on the taskbar and you're on the XP desktop: Bliss, desktop icons, and 20 classic wallpapers in Display Properties
- **Start menu** with your character's portrait and name, All Programs, Run…, Control Panel, Log Off and Turn Off Computer (Stand By turns the monitor off, Restart reloads your UI)
- **Real windows** that drag, resize, minimize, maximize and stack

| | App | What it does |
|:-:|---|---|
| 💬 | **MSN Messenger 7.5** | Your real WoW and Battle.net friends list on the **O** key. Whispers become MSN conversations with emoticons, item links, nudges, sign-in pop-ups and the original sounds |
| 🌐 | **Internet Explorer 6** | Dial-up modem sound, then a 2004 web about *you*: MSN.com news about your character, your MySpace (Tom in your Top 8), Google, Thottbot with your gear, Hotmail, eBay, the WoW forums and a GeoCities guild page |
| 🎵 | **Windows Media Player 10** | 14 psychedelic visualizations and full-screen mode, playing the classic WoW soundtrack and your own MP3s |
| 🎨 | **Paint** | It really draws: 16 tools, colours, undo, save and open your pictures |
| 💣 | **Minesweeper** & **Solitaire** | Fully playable, with best times, and the bouncing cards when you win |
| 📝 | **Notepad**, **Calculator**, **Command Prompt** | Write raid notes, do the DKP maths, type `wow` at the prompt |
| 🛡️ | **Security Center** | The tray shield warns you when a Horde (enemy-faction) player is nearby |
| 🔊 | **Volume Control** | Click the tray speaker to mute the game, right-click for the XP mixer |

### 🖥️ A real 2004 PC

- A classic **2004-style action bar**
- **AFK screensaver** (Starfield, Mystify or logo) and monitor **power saving** with "NO SIGNAL"
- A **GSM phone buzz** through the speakers when someone whispers you

---

## 📸 Screenshots

<table>
  <tr>
    <td width="50%"><img src="branding/screenshots/02_msn_messenger.jpg" alt="MSN Messenger conversation and contact list"></td>
    <td width="50%"><img src="branding/screenshots/03_paint_and_msn.jpg" alt="Paint next to MSN Messenger"></td>
  </tr>
  <tr>
    <td align="center"><b>MSN Messenger</b>: whispers become conversations</td>
    <td align="center"><b>Paint</b> that really draws</td>
  </tr>
  <tr>
    <td colspan="2"><img src="branding/screenshots/04_xp_desktop.jpg" alt="The Windows XP desktop with Bliss wallpaper"></td>
  </tr>
  <tr>
    <td colspan="2" align="center"><b>Minimize the game</b> and you're on the XP desktop</td>
  </tr>
</table>

---

## 📦 Install

1. **Download** the latest ZIP (**Code → Download ZIP**) or clone it:
   ```
   git clone https://github.com/Pilhworks/RetroCRT.git
   ```
2. **Put it in** `World of Warcraft\_<your client>_\Interface\AddOns\` and make sure the folder is named exactly **`RetroCRT`**. A GitHub ZIP extracts as `RetroCRT-main`, so rename it.
3. **Fully restart the game** (not just `/reload`) so the textures, sounds and fonts load.

> Built and tested for the WoW **Forever** client (`## Interface: 16001`, modern engine with classic content). Other clients are untested.

---

## ⌨️ Commands

| Command | What it does |
|---|---|
| `/crt` | Open or close the on-screen menu (also the bezel **MENU** button) |
| `/crt on` · `/crt off` | Enable or disable RetroCRT |
| `/crt power` · `/crt poweron` | Switch the monitor on or off · replay the power-on |
| `/crt degauss` | Degauss the tube |
| `/crt preset default \| classic \| arcade \| tube` | Apply a preset |
| `/crt set <setting> <value>` | For example `/crt set aspect 4:3` or `/crt set scanlines 60` |
| `/crt status` · `/crt reset` | Show your settings · restore the defaults |
| `/crt away test` | Preview the screensaver |
| `/crt help` | List every command |

Key bindings (**Key Bindings → AddOns**): toggle monitor power, toggle the on-screen menu.

<details>
<summary><b>⚙️ All settings in the /crt menu</b></summary>

| Group | Settings |
|---|---|
| **Picture** | brightness, colour temperature, tint, phosphor glow, bloom, scanlines, line size, mask type, phosphor mask, vignette, curvature, glass glare, flicker, noise, roll bar |
| **Geometry** | aspect, monitor case, retro resolution, overscan, fit UI to tube, crop 3D view |
| **System** | power-on effect, loading effect, sound, bezel buttons, phone buzz, MSN whisper sound |
| **Away** | screensaver, power saving, minutes before power saving |
| **Interface** | Windows XP bar, MSN chats, MSN friends list, Horde alert, retro action bar, bar size, right side bars |

Don't want MSN to take over your whispers or the **O** key? Switch off **MSN CHATS** or **MSN FRIENDS LIST**.

</details>

---

## 🎶 Your own music

Copy MP3 or OGG files into `RetroCRT\My Music\` and list them at the bottom of [`WMPLibrary.lua`](WMPLibrary.lua) (there are examples in the file). Restart the game after adding new files, and they show up in Windows Media Player next to the WoW soundtrack.

---

## 💡 Good to know

- **No Spotify.** WoW add-ons have no internet access, so Media Player can't stream; it plays the game's music and your own files.
- **Pause restarts the song.** The game can't resume a paused sound, so Play after Pause starts the track over.
- **The R key** doesn't follow whispers shown in MSN. Reply in the MSN window or with `/w`.
- **Combat comes first.** Entering combat brings the game back from the desktop automatically.
- **Everything can be switched off** in `/crt` → INTERFACE.

---

## 🛠️ Development

```
RetroCRT/
├── RetroCRT.toc                  load order
├── Core.lua                      settings, layout, message bus
├── Overlay / Effects / Monitor   the CRT picture, power effects, the monitor case
├── OSD.lua                       on-screen menu, bezel buttons, /crt
├── ActionBars.lua                the 2004 action bar
├── Idle / PowerSave / Screensaver / PhoneBuzz
├── Taskbar / WM / Desktop / StartMenu        the Windows XP shell
├── Balloon / Tray / Security                 tray icons and balloons
├── MSN* / IE / Web* / WMP* / Paint / Accessories / Games   the apps
├── Media/                        textures, sounds, fonts
├── My Music/                     your songs (listed in WMPLibrary.lua)
├── branding/                     logo, screenshots, CurseForge page
└── tools/                        asset builders, SPEC.md, luasyntax.py
```

- [`tools/SPEC.md`](tools/SPEC.md) is the internal contract: modules, frame levels, settings and APIs
- `tools/build_*.py` rebuild every texture and sound (Python 3 with `numpy`, `pillow` and `soundfile`)
- `tools/luasyntax.py` syntax-checks Lua 5.1 (`pip install lupa`)

---

## 📜 License & credits

RetroCRT's code is released under the [MIT License](LICENSE).

The bundled Windows XP, MSN Messenger and World of Warcraft artwork, sounds and fonts belong to Microsoft and Blizzard Entertainment and are **not** covered by that license; see [NOTICE.md](NOTICE.md). Paint's toolbox icons come from [jspaint](https://github.com/1j01/jspaint) (MIT), and the dial-up recording is public domain.

<sub>RetroCRT is a fan project and is not affiliated with or endorsed by Blizzard Entertainment or Microsoft.</sub>
