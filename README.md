# RetroCRT

Makes World of Warcraft look and feel like it's running on a late-90s PC: a curved CRT tube inside a
black monitor case, scanlines, phosphor mask, glow, a real power-on "thunk", and a full Windows XP
desktop around the game — MSN Messenger, Internet Explorer with a 2004 web, Paint, Minesweeper,
Solitaire, Windows Media Player and more.

Type **`/crt`** in game for the monitor's on-screen menu.

## Features

**The monitor**
- 4:3 / 5:4 / 3:2 / 16:10 picture (default 3:2) with black bars, or the whole black PC monitor case
- Scanlines, shadow / slot / aperture-grille phosphor mask, curvature, vignette, glass glare, flicker,
  noise, rolling refresh bar, phosphor glow, colour temperature (9300 K / 6500 K / 5000 K)
- Power button + LED, degauss, power-on / power-off animations, static after loading screens
- Presets: DEFAULT, CLASSIC, ARCADE, OLD TV
- Bezel buttons: MENU and a screen-size button (monitor icon) with a dropdown of every aspect ratio

**The 2004 PC**
- Classic 2004-style action bar strip
- AFK screensaver (Starfield, Mystify, logo) and monitor power saving ("NO SIGNAL")
- GSM phone buzz on incoming whispers

**Windows XP**
- Luna taskbar with Start button, task buttons, tray and clock; the game and its UI sit above it
- Click "World of Warcraft" on the taskbar to minimize the game to the XP desktop (Bliss wallpaper,
  desktop icons, Display Properties with 20 wallpapers)
- Start menu with your character's portrait and name, All Programs, Run..., Control Panel, Log Off and
  Turn Off Computer (Stand By = monitor off, Restart = reload UI)
- Windows that drag, resize, minimize, maximize and stack like XP's
- **MSN Messenger 7.5**: your real friends list (also on the O key), and whispers become MSN
  conversations with nudges, emoticons and sign-in pop-ups
- **Internet Explorer 6** with dial-up sound and a fake 2004-2006 web built from your character:
  MSN.com news about you, your MySpace profile (Tom in your Top 8), Google, Thottbot, Hotmail, eBay,
  the WoW forums and a GeoCities guild page
- **Windows Media Player 10** with psychedelic visualizations, playing the WoW soundtrack and your own music
- Paint, Notepad, Calculator, Command Prompt, Minesweeper and Solitaire
- Tray: click the speaker to mute the game, right-click for the Volume Control mixer; the security
  shield warns you when a Horde (enemy-faction) player is nearby and opens Windows Security Center

## Install

1. Download: **Code → Download ZIP** (or `git clone https://github.com/Pilhworks/RetroCRT.git`).
2. Put the folder in `World of Warcraft\_<your client>_\Interface\AddOns\` and make sure it is named
   exactly `RetroCRT` (a ZIP extracts as `RetroCRT-main` — rename it).
3. Fully restart the game (not just `/reload`) so the textures, sounds and fonts load.

Built and tested for the WoW "Forever" client (`## Interface: 16001`, modern engine with classic
content). Other clients are untested.

## Usage

- `/crt` — on-screen menu (also on the bezel MENU button); `/crt help` lists every command
- `/crt preset classic`, `/crt set aspect 4:3`, `/crt power`, `/crt degauss`, `/crt reset`
- Key bindings (Key Bindings → AddOns): toggle monitor power, toggle the on-screen menu
- Turn parts on and off in `/crt` → INTERFACE: WINDOWS XP BAR, MSN CHATS, MSN FRIENDS LIST, HORDE ALERT,
  RETRO ACTION BAR

### Your own music in Windows Media Player

Copy MP3 / OGG files into `My Music\` and list them at the bottom of `WMPLibrary.lua` (examples are in
the file). Restart the game client after adding new files. WoW add-ons can't access the internet or
other programs, so streaming services such as Spotify can't be connected.

## Development

- `tools/SPEC.md` — the add-on's internal contract: modules, frame levels, settings, APIs
- `tools/build_*.py` — the asset builders (Python 3 with `numpy`, `pillow`, `soundfile`)
- `tools/luasyntax.py` — Lua 5.1 syntax check (`pip install lupa`)

## License

RetroCRT's code is released under the [MIT License](LICENSE). The bundled Microsoft and Blizzard
assets are not covered by it — see [NOTICE.md](NOTICE.md).
