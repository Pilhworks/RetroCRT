# RetroCRT — shared build spec (the contract every part is built against)

Goal: a World of Warcraft add-on that makes the game look and feel like it is running on a late-90s
CRT monitor (think Samsung SyncMaster 17" shadow-mask tube, Classic WoW at 1024x768): the picture
is a 4:3 tube centered on the display with **black bars on the sides**, the **whole UI is squeezed
into that 4:3 picture** ("very tight UI"), and the picture has fine scanlines, a shadow-mask phosphor
grain, rounded corners / measured tube brightness falloff, a 9300 K white point, a lifted glowing
black level, the soft 1024x768-era 3D image, bloom, faint flicker, noise and a slow rolling refresh bar.
User feedback so far: lines too strong -> too dark -> "more light, make it feel real" (realism pass,
see "Realism notes" at the end). When the game starts (login or /reload) the monitor
does a real **CRT power-on sequence** (black -> bright dot -> horizontal line -> picture opens
vertically with an over-bright flash + degauss rainbow wobble + static + the power-on "thunk/hum/whine"
sound). It can also power off (collapse to a line, then a dot, then afterglow).

Reference look: photos of WoW Classic on real CRT monitors (beige bezel, scanline close-ups) and
in-game screenshots from the target client.

## Target client

- Folder: `C:\Program Files (x86)\World of Warcraft\_forever_\` ("WoW Forever", build 1.60.1, `## Interface: 16001`).
- It runs on the **modern retail engine (Midnight / 12.x era API)** with classic content. Use modern retail
  API only. Known present: `C_Timer.After/NewTicker`, `GetPhysicalScreenSize`, `C_AddOns.*`,
  `CreateFrame(..., "BackdropTemplate")`, AnimationGroups, `Texture:SetTexture(path, wrapH, wrapV, filterMode)`,
  `SetColorTexture`, `SetBlendMode("BLEND"|"ADD"|"MOD")`, `SetTexCoord`, `SetRotation`, `SetVertexColor`,
  `Frame:SetClipsChildren`, `PlaySoundFile(path, channel)`, `UISpecialFrames`, `GameTooltip`, `InCombatLockdown`.
- DO NOT use (removed/deprecated/risky on this engine): `GetAddOnMetadata` (global), `InterfaceOptions_AddCategory`,
  `OptionsSliderTemplate`, `UIDropDownMenu*`, `SetGradientAlpha`, the old 4-number `SetGradient`,
  `SetPropagateKeyboardInput`, keyboard capture, `hooksecurefunc` on secure code, `this`/`arg1` globals.
  Security.lua and MSN/MSNChat.lua read unit and chat data: guard Midnight "secret values" (issecretvalue).
- Lua 5.1. Syntax-check every Lua file you write with:
  `python tools\luasyntax.py <file.lua>` in a Python 3 venv with `pip install lupa numpy pillow soundfile`
  (lupa = lua51 runtime; the asset builders need numpy, pillow and soundfile for OGG Vorbis).

## Files and owners

Add-on root: `C:\Program Files (x86)\World of Warcraft\_forever_\Interface\AddOns\RetroCRT\`

| File | Owner | Purpose |
|---|---|---|
| `RetroCRT.toc` | lead (done) | loads Core.lua, Overlay.lua, Effects.lua, OSD.lua in that order; SavedVariables `RetroCRTDB` |
| `Core.lua` | Agent B | namespace, settings/defaults/presets/meta, events, layout math, black bars, WorldFrame + UIParent fitting |
| `Overlay.lua` | Agent B | the always-on CRT picture layers |
| `Effects.lua` | Agent C | power-on / power-off / static / degauss animations |
| `OSD.lua` + `Bindings.xml` | Agent D | monitor-style on-screen menu, bezel buttons (power, LED, menu, screen-size dropdown), slash commands, key bindings |
| `tools/build_assets.py` -> `Media/*` | Agent A | all textures (.tga) and sounds (.ogg) |

Only edit your own files. Every Lua file starts with `local ADDON, ns = ...` and shares the table `ns`.
No globals except: `RetroCRTDB` (saved vars), `SLASH_RETROCRT1/2` + `SlashCmdList.RETROCRT`, binding globals
(`BINDING_HEADER_RETROCRT`, `BINDING_NAME_RETROCRT_POWER`, `BINDING_NAME_RETROCRT_MENU`, `RetroCRT_TogglePower`,
`RetroCRT_ToggleMenu`), and frame names `RetroCRT_Root`, `RetroCRT_OSD`.

## Coordinate system and frame stack

- `ns.root` = `CreateFrame("Frame", "RetroCRT_Root", nil)` — **nil parent** (so it ignores UI scale, survives
  Alt+Z / hidden UI and covers loading screens), anchored `SetPoint("TOPLEFT",0,0)` + `SetPoint("BOTTOMRIGHT",0,0)`,
  scale 1, strata `"TOOLTIP"`, frame level 1, mouse disabled. Created at Core.lua file load time (top level),
  so later files can parent to it while loading.
- Root units: with scale 1 the screen is always **768 units tall**. One physical pixel = `768 / physH` units
  (`physW, physH = GetPhysicalScreenSize()`), stored as `ns.layout.px`.
- Everything below lives in strata TOOLTIP under `ns.root` with explicit frame levels:

| Level | Frame | Owner |
|---|---|---|
| 8700-8720 | Taskbar.lua: Windows XP taskbar on the bottom `L.taskbarPx` of the picture (+ its XP tooltip), under the OSD and the CRT layers | Taskbar |
| 8800 | `RetroCRT_OSD` (on-screen menu; sits *under* the scanlines on purpose, like a real OSD) | D |
| 9100 | `ns.screen` — the picture rectangle, all overlay layers (SetClipsChildren(true)) | B |
| 9600 | `ns.fx` — effect frame, SetAllPoints(ns.screen), SetClipsChildren(true) | C |
| 9800 | `ns.bars.left/right/top/bottom` — opaque black (+ `mon_room` wall when the monitor case is on) | B |
| 9802 | Monitor.lua (db.monitor + an aspect; geometry `ns.layout.mon`; overscan ignored): room halo, stand, black case, bezel ring (its rounded inner corners overlap the picture corners), picture light spill | Monitor |
| 9806 | Monitor.lua, one per bar: plastic grain | Monitor |
| 9850+ | bezel buttons, children of `ns.bars.right` / `ns.bars.left`; 9860-9861 the screen-size dropdown (`RetroCRT_SizeMenu`) | D |

## Layout (Core.lua, `ns:ApplyLayout()`)

All math in physical pixels first, then converted to root units, so scanlines are pixel-exact.
```
physW, physH = GetPhysicalScreenSize()
px = 768 / physH
ratio = ({["4:3"]=4/3, ["5:4"]=5/4, ["3:2"]=3/2, ["16:10"]=16/10})[db.aspect]  -- "off" => full width
tubeW = (ratio and min(physW, floor(physH*ratio + 0.5))) or physW
tubeX = floor((physW - tubeW) / 2)
os    = floor(db.overscan * physH + 0.5)          -- black border inside the tube, all 4 sides
leftPx, rightPx = tubeX + os, tubeX + tubeW - os  -- measured from screen left
bottomPx, topPx = os, physH - os                  -- measured from screen bottom
wPx, hPx = rightPx - leftPx, topPx - bottomPx
```
`ns.layout = { physW, physH, px, leftPx, rightPx, bottomPx, topPx, wPx, hPx,
               w = wPx*px, h = hPx*px, screenW = physW*px, screenH = 768, barPx = leftPx, barW = leftPx*px }`
- `ns.screen`: `SetPoint("BOTTOMLEFT", ns.root, "BOTTOMLEFT", leftPx*px, bottomPx*px)`, `SetSize(w, h)`.
- Bars: left = x [0,leftPx], right = x [rightPx,physW] (full height); top = x [leftPx,rightPx] y [topPx,physH];
  bottom = x [leftPx,rightPx] y [0,bottomPx]. Hide a bar whose size is 0. Mouse disabled.
- **WorldFrame fitting** (`db.viewport`): crop the 3D render to the picture rect.
  `s = WorldFrame:GetEffectiveScale()`; `WorldFrame:ClearAllPoints()`;
  `WorldFrame:SetPoint("TOPLEFT", leftPx*px/s, -(physH-topPx)*px/s)`;
  `WorldFrame:SetPoint("BOTTOMRIGHT", -(physW-rightPx)*px/s, bottomPx*px/s)` (no relativeTo = screen).
  Restore = ClearAllPoints + `SetPoint("TOPLEFT",0,0)` + `SetPoint("BOTTOMRIGHT",0,0)`.
- **UIParent fitting** (`db.fitUI`): same idea with `s = UIParent:GetEffectiveScale()` and an extra margin
  `m = floor(hPx * (0.004 + db.corners * 0.3))` px on every side so rounded corners never clip UI.
  Restore the same way as WorldFrame.
- Both only out of combat (`InCombatLockdown()` -> remember pending, apply on `PLAYER_REGEN_ENABLED`), each wrapped
  in `pcall`; on failure restore that frame, print one warning, and continue (the black bars still cover the edges).
  Re-apply after `ADDON_LOADED`, `PLAYER_LOGIN`, `PLAYER_ENTERING_WORLD`, `DISPLAY_SIZE_CHANGED`, `UI_SCALE_CHANGED`
  (use `C_Timer.After(0, ...)` / small delay so Blizzard code settles first). When `db.enabled` is false, restore both
  and hide `ns.root`.

## Settings (owned by Core.lua)

`RetroCRTDB` is merged with defaults at `ADDON_LOADED` (fill missing keys only); `ns.db = RetroCRTDB`.
Core.lua is the source of truth; this is a copy of SCHEMA 4 (`db._v`). Migrations only move values that are
still equal to the previous defaults (v3->v4: scanlines .20->.10, scanSize 3->2, vignette .35->.40,
glow .25->.50, flicker .20->.10, noise .15->.10, roll .25->.15, tint .20->.30; a customised tint keeps its
old warm meaning via colorTemp "5000").
```lua
ns.DEFAULTS = {
  enabled   = true,
  aspect    = "3:2",    -- "4:3","5:4","3:2","16:10","off"
  overscan  = 0.012,    -- 0..0.06   fraction of screen height
  fitUI     = true,     -- squeeze UIParent into the picture
  viewport  = true,     -- crop WorldFrame (3D render) to the picture
  retroRes  = "768",    -- "off","768","600","480": 3D world rendered at that many lines (CVar manager)
  brightness = 0.50,    -- 0..1  Gamma CVar = user's gamma + brightness*0.60 while enabled
  colorTemp = "9300",   -- "9300","6500","5000"  white point
  tint      = 0.30,     -- 0..1  how far the white moves toward colorTemp
  glow      = 0.50,     -- 0..1  ADD haze + raster (lifted, line-structured black level)
  bloom     = true,     -- ffxGlow (the game's full-screen glow) = 1 while enabled
  scanlines = 0.10,     -- 0..1  darkness of the scanline gap rows (BLEND)
  scanSize  = 2,        -- 2,3,4 (scanline period in physical pixels)
  maskType  = "shadow", -- "shadow","slot","grille"
  mask      = "low",    -- "off","low","med","high"  mask strength
  vignette  = 0.40,     -- 0..1  tube falloff (0.40 = ~90% at edge centres, ~78% in the corners)
  corners   = 0.04,     -- 0..0.12  rounded-corner radius as fraction of picture height
  glare     = 0.10,     -- 0..1  glass reflection
  flicker   = 0.10,     -- 0..1
  noise     = 0.10,     -- 0..1
  roll      = 0.15,     -- 0..1  rolling refresh bar
  powerOnFx = true, zoneFx = true, sound = true, bezel = true,
  taskbar   = true,     -- Windows XP taskbar under the UI (Taskbar.lua; layout key: L.taskbarPx = round(hPx*30/768),
                        --   UIParent and the cropped WorldFrame end that much higher)
  actionbar = true,     -- classic action bar strip (ActionBars.lua)
  barScale  = 1.0,      -- 0.7..1.3
}
ns.PRESET_ORDER = { "default", "classic", "arcade", "tube" }
ns.PRESETS = {  -- visual keys only; brightness and bloom are left alone. classic == DEFAULTS.
  default = { scanlines=.06, scanSize=2, maskType="shadow", mask="off",  vignette=.30, corners=.03, glare=.05, colorTemp="9300", tint=.20, glow=.30, flicker=.03, noise=.04, roll=.05, retroRes="off" },
  classic = { scanlines=.10, scanSize=2, maskType="shadow", mask="low",  vignette=.40, corners=.04, glare=.10, colorTemp="9300", tint=.30, glow=.50, flicker=.10, noise=.10, roll=.15, retroRes="768" },
  arcade  = { scanlines=.35, scanSize=3, maskType="slot",   mask="med",  vignette=.50, corners=.06, glare=.15, colorTemp="6500", tint=.30, glow=.65, flicker=.15, noise=.15, roll=.15, retroRes="480" },
  tube    = { scanlines=.30, scanSize=3, maskType="slot",   mask="high", vignette=.65, corners=.09, glare=.25, colorTemp="5000", tint=.35, glow=.75, flicker=.35, noise=.35, roll=.45, retroRes="480", overscan=.03 },
}
ns.PRESET_LABELS = { default="DEFAULT", classic="CLASSIC", arcade="ARCADE", tube="OLD TV" }
```
`ns.SETTINGS_META` (ordered; the OSD builds its rows from it - see Core.lua for the exact rows):
- PICTURE: brightness BRIGHTNESS (range 0..1 step .05), colorTemp COLOR TEMP (9300K/6500K/5000K), tint TINT LEVEL,
  glow PHOSPHOR GLOW, bloom BLOOM (toggle), scanlines SCANLINES, scanSize LINE SIZE (FINE/NORMAL/THICK),
  maskType MASK TYPE (SHADOW/SLOT/GRILLE), mask PHOSPHOR MASK (OFF/LOW/MED/HIGH), vignette VIGNETTE,
  corners CURVATURE (0..0.12), glare GLASS GLARE, flicker FLICKER, noise NOISE, roll ROLL BAR
- GEOMETRY: aspect ASPECT, retroRes RETRO RES (OFF/1024x768/800x600/640x480), overscan OVERSCAN,
  fitUI FIT UI TO TUBE, viewport CROP 3D VIEW
- SYSTEM: powerOnFx, zoneFx, sound, bezel
- INTERFACE: taskbar WINDOWS XP BAR, actionbar RETRO ACTION BAR, barScale BAR SIZE

Private db keys (not settings): `_v` (schema), `_cvars` (CVar manager records, see below).

## Core API (Core.lua) — other files may rely on exactly this

- `ns.ADDON = "RetroCRT"`, `ns.VERSION` (from `C_AddOns.GetAddOnMetadata(ADDON,"Version")`, fallback "1.0.0"),
  `ns.MEDIA = "Interface\\AddOns\\RetroCRT\\Media\\"`.
- `ns.Print(...)` — chat print with a colored `RetroCRT:` prefix (`DEFAULT_CHAT_FRAME:AddMessage`).
- `ns.RegisterCallback(event, fn)` / `ns.Fire(event, ...)` — tiny internal message bus. Callbacks are called as `fn(...)`.
- `ns.PlaySound(name)` — `if ns.db and ns.db.sound then PlaySoundFile(ns.MEDIA..name..".ogg", "Master") end`.
- `ns:Set(key, value)` — validate/clamp using `SETTINGS_META` (ranges snap to step, choices must be valid,
  toggles coerce to boolean), store, apply (layout keys: aspect/overscan/fitUI/viewport/corners/enabled re-run
  `ns:ApplyLayout()`), then `ns.Fire("SETTINGS", key, value)`.
- `ns:ApplyPreset(name)` — apply preset keys, then `ns:ApplyLayout()` and `ns.Fire("SETTINGS", nil)`.
- `ns:ResetDefaults()` — wipe db to defaults (keeping the same table), apply layout, `ns.Fire("SETTINGS", nil)`.
- `ns:Enable(on)` — set db.enabled, show/hide `ns.root`, apply/restore fitting, `ns.Fire("ENABLED", on)`.
- `ns.power` (boolean, starts true). `ns:SetPower(on)` — if unchanged return; set `ns.power`;
  call `ns.Effects:PowerOn()` or `ns.Effects:PowerOff()` (if `ns.Effects` exists); `ns.Fire("POWER", on)`.
- `ns:ApplyLayout()` — as above; then `ns.Fire("LAYOUT", ns.layout)`.
- Frames: `ns.root`, `ns.screen`, `ns.bars = {left=,right=,top=,bottom=}` — all created at file load (top level).
- Messages fired by Core:
  - `"INIT"` — once, after ADDON_LOADED: db ready, first layout applied. (Other modules build/refresh here.)
  - `"LAYOUT"` (layout) · `"SETTINGS"` (key|nil, value) · `"ENABLED"` (on) · `"POWER"` (on)
  - `"WORLD_READY"` (isInitialLogin, isReloadingUi) — from PLAYER_ENTERING_WORLD
  - `"LOADING_START"` / `"LOADING_END"` — from LOADING_SCREEN_ENABLED / LOADING_SCREEN_DISABLED

## Overlay API (Overlay.lua, Agent B) — `ns.Overlay`

Registers for INIT/LAYOUT/SETTINGS/ENABLED itself and calls `ns.Overlay:Refresh()`. Also exposes
`ns.Overlay:SetNoiseBoost(a)` (extra noise alpha 0..1 added on top of the setting, used by Effects),
`ns.Overlay:KickRoll(strength)` (send a fast, strong roll bar through the picture once).
Layers inside `ns.screen` (draw layer, sublevel, blend) - in light-path order:
- roll: child frame one level below ns.screen, `roll.tga` + `ADD`, band 30% of the picture, top->bottom every ~7 s,
  alpha = roll*0.07 (KickRoll: fast band, alpha 0.35*strength)
- tint (colour temperature): BACKGROUND,0 `SetColorTexture` + `MOD`, color = lerp(white, TEMP[colorTemp], tint) with
  TEMP 9300=(0.81,0.88,1.00), 6500=(1,1,1), 5000=(1.00,0.92,0.80); hidden at 6500 or tint 0
- glow 1 (haze): BACKGROUND,1 `haze.tga` stretched, LINEAR, `ADD`, alpha = glow*0.05
- glow 2 (raster): BACKGROUND,2 `raster2|3|4.tga` (period = scanSize), `ADD`, NEAREST, V = 0..hPx/4096, alpha = glow*0.05
- mask: BORDER,0 `<shadow|slot|mask>_<lo|med|hi>.tga` (`mask_*` = grille) + `MOD`, NEAREST,
  U = 0..wPx/4096 (CLAMP, REPEAT if wider), V = 0..hPx/8 with REPEAT (1 texel = 1 px both ways); hidden if "off"
  (MOD ignores alpha: strength is chosen by texture, not SetAlpha)
- scanlines: ARTWORK,0 `scan2|3|4.tga` + `BLEND`, NEAREST, V = 0..hPx/4096, alpha = scanlines
- noise: OVERLAY,0 `noise.tga` wrap REPEAT/REPEAT + `ADD`, 2 px per texel, random UV offset ~30 times/s,
  alpha = noise*0.20 + boost
- flicker: OVERLAY,2 black `BLEND`, alpha re-rolled ~30 times/s in [0, flicker*0.035]
- vignette: OVERLAY,3 `vignette.tga` stretched to the picture, `BLEND`, alpha = vignette
- glare: OVERLAY,4 `glare.tga` + `ADD`, top-left 60% x 60% of the picture, alpha = glare*0.60
- corners: OVERLAY,5 four `corner.tga` (TL as authored; flip TexCoords for the others), size = corners*h, hidden at 0
One throttled OnUpdate drives noise/flicker/roll; turn it off when all three are 0 and no boost is active.

## CVar manager (Overlay.lua) — `ns.CVars`

Client settings that change the real rendered image (all exist on the retail/Midnight engine per Blizzard's
`Blizzard_SettingsDefinitions_Shared/Graphics.lua` and the CVar dump; none is "secure"):

| CVar | While RetroCRT is enabled | Setting |
|---|---|---|
| `Gamma` (0.3-2.8, default 1) | user's value + brightness*0.60 (max 2.8) | BRIGHTNESS (0 = untouched) |
| `RenderScale` ("resolution for rendering the 3D World"; UI unaffected) | `max(lines/hPx, GetMinRenderScale(), .25)`, only if below the user's own value | RETRO RES |
| `ResampleQuality` (0 point, 1 bilinear, 2 bicubic, 3 FSR) | 1 (bilinear = soft beam) while RETRO RES scales down | RETRO RES |
| `ResampleAlwaysSharpen` | 0 while RETRO RES scales down | RETRO RES |
| `ffxGlow` ("full screen glow effect") | 1 | BLOOM |

`CV:Apply()` runs on INIT/LAYOUT/SETTINGS/ENABLED; in combat it only sets `pending` and runs on PLAYER_REGEN_ENABLED.
Per CVar: `db._cvars[name] = { base = "<user value>", set = "<value we left in effect>" }` while we hold it, nil otherwise.
- first look in a session: if the current value equals the stored `set` (crash / logout restore never ran), the base is
  the stored `base` (no ratchet); otherwise the current value is the base.
- later: if the value differs from what we set, the user changed it in the game options -> that is the new base.
- target = want(db, base) or base (disabled / setting off -> base); written via `C_CVar.SetCVar` (pcall), then read back
  (the client may snap values) and the read-back value is stored as `set`.
- `CV:RestoreAll()` on PLAYER_LOGOUT (logout, quit, /reload): writes every base back (no combat check - nothing protected).
- A CVar for which `GetCVar` returns nil is marked unsupported for the session and never touched.
- Legacy `db._gammaBase/_gammaSet` (pre-pass) are converted to `_cvars.Gamma` and removed.

## Effects API (Effects.lua, Agent C) — `ns.Effects`

`PowerOn(instant)`, `PowerOff(instant, onDone)`, `Blackout()` (instantly black, no anim), `Static(duration, strength)`,
`Degauss()`, `IsBusy()`. Effects plays its own sounds via `ns.PlaySound` ("poweron", "poweroff", "static", "degauss").
Effects never changes `ns.power` itself (Core's `ns:SetPower` does). While the monitor is off, the picture stays
black and a mouse-enabled blocker over `ns.screen` stops clicks reaching the hidden UI.
Login flow: on `WORLD_READY` with isInitialLogin or isReloadingUi and `db.powerOnFx` -> `Blackout()` at once,
then on the next `LOADING_END` (fallback timer 2.5 s) wait ~0.3 s and `PowerOn()`.
On a normal `LOADING_END` with `db.zoneFx` -> `Static(0.45, 0.6)` (quick resync).

## OSD API (OSD.lua, Agent D) — `ns.OSD`

`ns.OSD:Toggle()`, `:Show()`, `:Hide()`. Slash `/crt` and `/retrocrt`. Bezel buttons live in the black side bars.

## Media contract (Agent A) — `Media\` (all 32-bit uncompressed TGA, power-of-two sizes)

Rebuild only some files with `python tools/build_assets.py --files haze.tga vignette.tga ...` (other files untouched).

| File | Size (w x h) | Content |
|---|---|---|
| `scan2.tga` `scan3.tga` `scan4.tga` | 8 x 4096 | black RGB; alpha = gap darkness per row: (0,255) / (0,0,255) / (0,0,96,255) |
| `raster2.tga` `raster3.tga` `raster4.tga` | 8 x 4096 | white RGB for ADD; alpha = lit beam rows of the same period: 255 on beam rows, 38 on the darkest gap row |
| `mask_lo/med/hi.tga` | 4096 x 8 | aperture grille for MOD: 1-px R,G,B columns; active 255, others k*255 with k = 0.92/0.82/0.70; alpha 255 |
| `shadow_lo/med/hi.tga` | 4096 x 8 | delta shadow mask for MOD: 2x2-px R,G,B dots, 6-px period, dot rows (2 px) offset by 3 px; same k |
| `slot_lo/med/hi.tga` | 4096 x 8 | slot mask for MOD: 1-px R,G,B stripes cut into 3-row slots by a bridge row (x(0.5+0.5k)), neighbouring triads offset 2 rows |
| `haze.tga` | 256 x 256 | white; alpha 255 centre -> ~175 edge centres -> ~115 corners (smooth radial) |
| `vignette.tga` | 512 x 512 | black; alpha = 1-(1-0.55*r^2.2)(1-0.9*rim): 0 centre, ~0.26 edge centres, 0.55 corners, plus a thin rim (last ~2.5% of picture height) |
| `corner.tga` | 256 x 256 | TOP-LEFT corner piece: black, opaque outside a quarter circle of radius 256 centered at the image's bottom-right; antialiased, plus a soft inner falloff |
| `glare.tga` | 512 x 512 | white; soft diagonal glass reflection highlight, alpha peak ~255 |
| `noise.tga` | 256 x 256 | white RGB; alpha = random per pixel (mostly dim) — tileable |
| `roll.tga` | 8 x 256 | white; alpha = soft gaussian band centered vertically |
| `beam.tga` | 512 x 64 | horizontal glowing line: white core, blue-white halo, ends taper |
| `dot.tga` | 128 x 128 | radial glow: white core, blue-white halo |
| `degauss.tga` | 512 x 512 | rainbow magnetic color blotches/rings for ADD (degauss wobble) |
| `btn_power.tga` | 64 x 64 | beveled round dark-gray bezel button with a light-gray power symbol, transparent outside |
| `btn_small.tga` | 64 x 32 | beveled dark-gray pill button (no text) |
| `btn_monitor.tga` | 64 x 32 | the same pill with an engraved CRT monitor (screen-size button) |
| `icon.tga` | 64 x 64 | add-on icon: tiny beige CRT monitor with a green-lit screen |
| `poweron.ogg` | ~2.2 s | relay click + degauss "thunk/BWOMMM" hum + static crackle + faint 15.7 kHz flyback whine |
| `poweroff.ogg` | ~1.0 s | click + descending "zip" + static tick + whine fading out |
| `static.ogg` | ~0.5 s | channel-change static burst |
| `degauss.ogg` | ~1.6 s | degauss thunk + decaying hum |
| `click.ogg` | ~0.06 s | tactile bezel-button click |
| `blip.ogg` | ~0.05 s | soft OSD navigation blip |

## Realism notes (Agent F pass) — why the defaults are what they are

- Reference monitor: Samsung SyncMaster 793s, 17" shadow-mask (dot-trio) tube, 0.23 mm horizontal dot pitch, typical
  use 1024x768 @ 75-85 Hz. ~1400 triads across the picture = about one triad per pixel of a 1440p panel: the mask was
  a faint colour grain at viewing distance, never a visible pattern -> weak masks (low = 95% light at white).
- Factory white of 90s PC monitors was usually 9300 K ("computer white", x=0.283 y=0.297), bluish next to D65/6500 K.
- Scan lines on a VGA monitor at 768 lines (~0.31 mm per line on a 17") were far less visible than on a 240p/480i TV:
  the spot (estimated ~0.3-0.5 mm) grows with beam current, so bright areas show no gaps, dark areas show thin lines.
  Overlays cannot see the picture, so this is approximated by weak BLEND gaps + an ADD raster that lights the beam rows
  (saturates away in bright areas, draws faint lines on black). Shader references: crt-guest-advanced beam_min 1.30 /
  beam_max 1.00 (dark pixels get thinner beams); crt-lottes maskDark 0.5 / maskLight 1.5 + brightBoost;
  CRT-Royale crt_gamma 2.5, beam sigma 0.02..0.30, diffusion 0.075 (glass).
- CRT transfer gamma ~2.5 (Poynton); halation = light trapped in the faceplate glass (halo ~3.5x glass thickness);
  tube luminance roughly 88-92% at edge centres, 75-80% in the corners (estimate; no datasheet figure found).
- MOD can never exceed 1, so peak white can only stay close to the panel's white (centre white ~0.89 of the panel with
  the defaults); midtones are lifted with the Gamma CVar and the black level with the ADD glow. On a 75-85 Hz PC monitor
  flicker and a rolling bar are invisible to the eye (the bar is a camera artefact), hence their low defaults.
- QA: scratchpad `qa_realism.py` (old vs new stack on the in-game screenshot + a daytime frame, luminance stats,
  reference photo side by side) and `qa_retrores.py` (native vs 768/600-line 3D at 1:1).

## Extras: away mode, phone buzz (integration contract)

Files (TOC order, after ActionBars.lua): `Idle.lua`, `PowerSave.lua`, `Screensaver.lua`, `PhoneBuzz.lua`,
`MsnSound.lua`, `Taskbar.lua` (media: `Media/xp_*.tga` from `tools/build_xp_assets.py` + `tools/xp_src/`,
`Media/xp_font/tahoma.ttf`, `Media/msn_message.ogg` - Microsoft art / sound / font, personal use only).
Each owns only its own file, its own `Media/<prefix>_*` files and its own
`tools/build_<feature>_assets.py`. Core.lua (settings), OSD.lua, the TOC and other modules' files are
shared - changes there go through the coordinator.

Settings (already in Core `DEFAULTS` / `SETTINGS_META`; the OSD rows are generated from META):
| key | type | default | meaning |
|---|---|---|---|
| `screensaver` | choice `off`/`starfield`/`mystify`/`logo` | `starfield` | screensaver while idle |
| `powerSave` | toggle | true | power saving while AFK |
| `powerSaveDelay` | range 0..30 (minutes) | 10 | AFK minutes before power saving (0 = at once) |
| `phoneBuzz` | toggle | true | GSM interference on incoming whispers |
| `msnSound` | toggle | true | MSN Messenger "new message" sound on incoming whispers (MsnSound.lua, Media/msn_message.ogg) |

Messages (ns.Fire / ns.RegisterCallback):
- `IDLE` (bool) - Idle.lua. `true`: the player is AFK (`UnitIsAFK("player")`) and has not touched mouse /
  keyboard since (or is still AFK and was idle again for the re-arm time after a wake). `false`: wake -
  mouse moved / button / key, AFK flag cleared, entering combat, a loading screen, RetroCRT disabled or
  powered off. `ns.Idle:IsIdle()`, `ns.Idle:Since()` (GetTime() the idle period started).
- `STANDBY` (bool) - PowerSave.lua, monitor entering / leaving power saving; `ns.standby` mirrors it.
  OSD.lua already turns the power LED into the slow amber pulse while `ns.standby` and hides the menu.
- Existing: `INIT`, `WORLD_READY`, `LAYOUT`, `SETTINGS(key, value)`, `ENABLED(on)`, `POWER(on)`,
  `LOADING_START`, `LOADING_END`.

Frame levels (all strata TOOLTIP, children of `ns.root` unless noted):
| level | owner | what |
|---|---|---|
| 8900-8949 | Screensaver | screensaver picture, `SetAllPoints(ns.screen)` + `SetClipsChildren(true)`: under the CRT overlays (9100+), so scanlines / mask / vignette apply to it like to any picture |
| 8950-8999 | PowerSave | the monitor's own "NO SIGNAL / POWER SAVING" box (like the OSD menu at 8800, under the glass) |
| 9580-9599 | PhoneBuzz | picture disturbance inside the tube, clipped to `ns.screen` |
Power saving blanks the tube with `ns.Effects.Blackout()` and wakes with `ns.Effects.PowerOn()`; it never
changes `ns.power` (that is the user's power button).

## XP shell (2026-11-29, seven-agent build)

Files (TOC order after Taskbar.lua): `WM.lua` (window manager + XP widgets, `ns.WM`), `Desktop.lua`
(Bliss desktop while the game is "minimized"), `StartMenu.lua`, `Balloon.lua` (`ns.Balloon`), `Tray.lua`
(volume mute / Volume Control, `ns.Tray`), `Security.lua` (enemy-faction alert + Security Center,
`ns.Security`), `MSN.lua` / `MSNChat.lua` (`ns.MSN`, `ns.MSNChat`: contact list replaces the friends list,
whispers move into conversations), `IE.lua` / `Web.lua` / `Web2.lua` (`ns.IE`, `ns.Web`), `Paint.lua`,
`Accessories.lua` (Notepad, Calculator, Command Prompt), `Games.lua` (Minesweeper, Solitaire), `WMP.lua` /
`WMPLibrary.lua` (Windows Media Player; user songs listed in WMPLibrary.lua, files in `My Music/`).
Each file's header documents its API. Apps register with `ns.WM:RegisterApp{ id, ... }` and open with
`ns.WM:Launch(id, arg)`; ids: iexplore, msnmsgr, mspaint, notepad, calc, cmd, winmine, sol, wmplayer,
sndvol32, wscui, control, desk.cpl, explorer, winver.

Frame levels (strata TOOLTIP): desktop 6900-6999 (icons 6910); app windows 7000-8599 (100 per window,
restacked on focus; MSN emoticon grid 8649-8651 incl. a click catcher; WMP menus 8650); taskbar 8700-8720;
WMP full screen 8722-8729; balloons / MSN toasts 8730-8749; start menu & popup menus 8750-8790 (shutdown
dim 8780, dialog 8784; WMP full-screen menus 8760); OSD 8800; screensaver 8900+; CRT layers 9100+.

Global names: `RetroCRT_SizeMenu`, `RetroCRT_ShellMenu`, `RetroCRT_StartMenu`, `RetroCRT_ShutdownDialog`
(UISpecialFrames, Esc closes), `RetroCRT_MSNToggle` (override-binding target for the TOGGLESOCIAL keys).
Addon message prefix `RCRTMSN` (MSN typing indicator between RetroCRT users).
Saved state (sub-tables of RetroCRTDB, outside DEFAULTS, wiped by /crt reset): shell, msn, web, paint,
notepad, games, wmp, tray, security.
Settings: taskbar, msnWhispers, msnFriends, enemyAlert, msnSound (now mutes every MSN sound).
Shell events (ns.Fire): SHELL_DESKTOP(on), SHELL_FOCUS(win), SHELL_APPS(id), SHELL_LAUNCH(id, arg),
SHELL_LAYOUT(k).
Media: Microsoft / Blizzard art, sounds and fonts (XP, MSN 7.5, Windows fonts) - personal use only; each
builder in tools/ names its sources. The dial-up sound is public domain (Wikimedia Commons).
Offline test: an integration mock with every module loads and launches all 15 apps with 0 Lua errors.
