# RetroCRT

**Remember playing WoW in 2004 on a chunky CRT monitor, with MSN Messenger blinking on the taskbar?**
RetroCRT brings it all back. Your game runs on a curved, scanlined tube inside a black PC monitor, sitting on a full Windows XP desktop.

Type **/crt** in game to open the monitor's on-screen menu.

---

## The monitor

- Picture in 4:3, 5:4, **3:2** (default), 16:10 or full width, framed by a black late-90s monitor case with stand
- Scanlines (fine, normal or thick), shadow, slot or aperture-grille phosphor mask, curvature, vignette, glass glare, phosphor glow and bloom
- Flicker, noise, a rolling refresh bar, and colour temperature 9300 K / 6500 K / 5000 K
- A real power-on sequence with the "thunk" and hum, power-off that collapses to a dot, degauss wobble, and static after loading screens
- Bezel buttons: power with LED, MENU, and a screen-size button with a dropdown of every aspect ratio
- Presets: Default, Classic, Arcade and Old TV
- Optional retro resolution: draw the 3D world at 1024x768, 800x600 or 640x480

## A real 2004 PC

- A classic 2004-style main action bar
- AFK screensaver (Starfield, Mystify or logo) and monitor power saving with "NO SIGNAL"
- A GSM phone "dit-dit-dit" buzz through the speakers when someone whispers you

## Windows XP, around your game

- Luna taskbar with Start button, task buttons, tray icons and clock. The game and its UI sit above it, like a window
- Click **World of Warcraft** on the taskbar to minimize the game to the XP desktop: Bliss wallpaper, desktop icons, and 20 classic wallpapers in Display Properties
- Start menu with your character's portrait and name, All Programs, Run..., Control Panel, Log Off and Turn Off Computer (Stand By turns the monitor off, Restart reloads your UI)
- Windows that drag, resize, minimize, maximize and stack, just like XP

### MSN Messenger 7.5

- Your real WoW and Battle.net friends list, on the **O** key, the tray icon or the micro menu
- Whispers become MSN conversations: "Thrall says:", emoticons, item links, nudges that shake the window, and the original sounds
- "has just signed in" pop-ups, your status (Busy sets /dnd, Away sets /afk), a personal message, and add / remove / invite / block

### Internet Explorer 6 and a 2004 web about you

- The dial-up modem sound on your first page
- An MSN.com front page with news about your character
- Your own MySpace: glitter, Comic Sans, Tom in your Top 8, comments from your friends and a profile song
- Google 2004 with working search, Thottbot with your gear, a Hotmail inbox, eBay, the WoW forums and a GeoCities guild page

### Windows Media Player 10

- Psychedelic visualizations: Alchemy, Battery, Bars and Waves, Ambience and Musical Colors (14 presets), plus full-screen mode
- Plays 52 tracks of the classic WoW soundtrack, and your own MP3 / OGG files

### Accessories and games

- Paint that really draws: 16 tools, undo, and saved pictures
- Notepad, Calculator and Command Prompt (try typing `wow`)
- Minesweeper and Solitaire, with the bouncing cards when you win

### The tray

- Click the speaker to mute the game, or right-click it for the XP Volume Control mixer
- The security shield pops a balloon when a Horde (enemy-faction) player is nearby. Click it to open Windows Security Center

---

## Installation

1. Extract into `World of Warcraft\_<your client>_\Interface\AddOns\`. The folder must be named exactly `RetroCRT`.
2. **Fully restart the game** (not just /reload) so the textures, sounds and fonts load.

## Commands

- `/crt` opens or closes the on-screen menu (also on the bezel MENU button)
- `/crt on` or `/crt off` enables or disables RetroCRT
- `/crt power` switches the monitor on or off; `/crt poweron` replays the power-on
- `/crt degauss` degausses the tube
- `/crt preset default | classic | arcade | tube`
- `/crt set <setting> <value>`, for example `/crt set aspect 4:3` or `/crt set scanlines 60`
- `/crt status` shows your settings; `/crt reset` restores the defaults
- `/crt away test` previews the screensaver
- Key bindings (Key Bindings > AddOns): toggle monitor power, toggle the on-screen menu

## Settings

Everything is in the `/crt` menu, in five groups:

- **Picture:** brightness, colour temperature, tint, glow, bloom, scanlines, mask, vignette, curvature, glare, flicker, noise, roll bar
- **Geometry:** aspect, monitor case, retro resolution, overscan, fit UI to tube, crop 3D view
- **System:** power-on effect, loading effect, sound, bezel buttons, phone buzz, MSN whisper sound
- **Away:** screensaver, power saving, minutes before power saving
- **Interface:** Windows XP bar, MSN chats, MSN friends list, Horde alert, retro action bar, bar size, right side bars

Don't want MSN to take over your whispers or the O key? Switch off **MSN CHATS** or **MSN FRIENDS LIST**.

## Your own music in Windows Media Player

Copy MP3 or OGG files into the `RetroCRT\My Music\` folder and list them at the bottom of `WMPLibrary.lua` (examples are in the file). Restart the game after adding new files.

## Good to know

- Built for the WoW "Forever" client (modern engine with classic content). Other clients are untested.
- Windows Media Player can't connect to Spotify or the internet, because WoW add-ons have no network access.
- Pressing Play after Pause restarts the song, because the game can't resume a paused sound.
- Whispers shown in MSN don't change the target of the R (reply) key. Reply in the MSN window or with /w.
- Entering combat brings the game back from the desktop automatically.

## Source, license and credits

- Source code: https://github.com/Pilhworks/RetroCRT
- RetroCRT's code is MIT licensed.
- The bundled Windows XP, MSN Messenger and World of Warcraft artwork, sounds and fonts belong to Microsoft and Blizzard Entertainment and are not covered by that license (see NOTICE.md in the download).
- Paint toolbox icons are from jspaint (MIT). The dial-up recording is public domain (Wikimedia Commons).
- RetroCRT is a fan project, not affiliated with or endorsed by Blizzard Entertainment or Microsoft.
