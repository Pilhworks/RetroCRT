--[[ RetroCRT - WMP.lua
     Windows Media Player 10 (2004, Luna blue) inside the XP desktop:

       [ Now Playing | Library | Rip | Burn | Sync | Guide ]                 (o) Windows Media Player
       +--------------------------------------------+ +---------------------+
       |                                            | | WoW Soundtrack    v |
       |        visualization (Alchemy, Battery,    | | [art] title/artist  |
       |        Bars and Waves, Ambience, Musical   | | 1 Legends of ... 2:41|
       |        Colors - real loudness envelopes)   | | 2 Stormwind ...  1:06|
       +--------------------------------------------+ |  ...                |
       | < >  Battery : event horizon               | | Total Time: 52:41   |
       ==================( seek )==================================================
       Playing  01:23  [shuffle][repeat]  [stop][|<]( PLAY )[>|]  [mute]-----o---  [full]

     Audio: an add-on has no network, no IPC and cannot hear the PC, so Spotify is impossible.
     WMP plays (1) the game's own classic soundtrack by FileDataID and (2) the user's MP3/OGG files
     listed in WMPLibrary.lua (copied into "My Music"). Songs play with PlaySoundFile(...,"Music")
     (a handle we can stop); a silent PlayMusic() loop (Media/wmp_silence.ogg) holds the zone music
     off while WMP plays, StopMusic() lets it resume. Music sound disabled -> "Master" channel.
     End of song: C_Sound.IsPlaying(handle) when the client has it, else the known length.
     The game cannot seek or pause a sound: Pause stops it and Play starts the song again.
     Volume / mute move the game's Music volume (Sound_MusicVolume; mute is undone at logout).

     Visualizations run (OnUpdate, ~40 fps) only while their canvas is visible: the window is open,
     not minimized and on Now Playing, or the full-screen view is up (double-click the picture;
     right-click = visualization menu). The soundtrack drives them with real 4-band loudness
     envelopes measured from the game's files (generated block at the end of this file, see
     tools/build_wmp_assets.py --music); user songs get a tempo-based beat (entry.bpm).

     Window via ns.WM (WM.lua); levels: window 7000-8599 (WM), menus 8650 (8760 in full screen),
     full screen 8722-8729 (over the taskbar, under balloons 8730, the OSD 8800 and the CRT 9100+). State: ns.db.wmp.
     Art: Media/wmp_*.tga (tools/build_wmp_assets.py; the WMP / My Music icons are Microsoft art from
     the winXP web clone - personal use only). Fonts: Media/xp_font (Tahoma, Trebuchet). ]]

local ADDON, ns = ...

local WMP = {}
ns.WMP = WMP
ns.WMPLibrary = ns.WMPLibrary or {}

local floor, ceil, min, max, abs = math.floor, math.ceil, math.min, math.max, math.abs
local sin, cos, exp, sqrt, pi = math.sin, math.cos, math.exp, math.sqrt, math.pi
local random = math.random
local format, byte = string.format, string.byte
local pairs, ipairs, type, tostring, pcall = pairs, ipairs, type, tostring, pcall
local tinsert, tsort = table.insert, table.sort
local TWO_PI = 2 * pi

local MEDIA = ns.MEDIA or "Interface\\AddOns\\RetroCRT\\Media\\"
local MUSIC_DIR = "Interface\\AddOns\\RetroCRT\\My Music\\"
local FONT = MEDIA .. "xp_font\\tahoma.ttf"
local FONT_B = MEDIA .. "xp_font\\tahomabd.ttf"
local FONT_T = MEDIA .. "xp_font\\trebucbd.ttf"
local TEX = MEDIA .. "wmp_ui"
local SILENCE = MEDIA .. "wmp_silence.ogg"

local ENV = {}        -- [fileDataID] = loudness envelope (generated block at the end of the file)

-- menus above every WM window (like MSN's), full screen over the taskbar (8700-8720) but under the
-- balloons / toasts (8730+); its menu then goes to the WM menu band
local LEVEL_MENU, LEVEL_FS, LEVEL_FS_MENU = 8650, 8722, 8760

-- XP-pixel geometry
local WIN_W, WIN_H = 680, 520
local TAB_H, CTRL_H, SEEK_H = 32, 64, 14
local PAD, LIST_W, STRIP_H = 4, 224, 22
local ROW_H = 17

-- colors
local C = {
    navy   = { 0x0a / 255, 0x2a / 255, 0x74 / 255 },
    navy2  = { 0x06 / 255, 0x1c / 255, 0x52 / 255 },
    pane   = { 0xf4 / 255, 0xf7 / 255, 0xfc / 255 },
    paneLn = { 0x7f / 255, 0x9d / 255, 0xd8 / 255 },
    sel    = { 0x31 / 255, 0x6a / 255, 0xc5 / 255 },
    hover  = { 0xd6 / 255, 0xe5 / 255, 0xfb / 255 },
    text   = { 0, 0, 0 },
    play   = { 0x00 / 255, 0x3c / 255, 0xb4 / 255 },
    dim    = { 0x55 / 255, 0x60 / 255, 0x78 / 255 },
    cyan   = { 0x9f / 255, 0xe0 / 255, 1 },
    stripT = { 0x18 / 255, 0x22 / 255, 0x3e / 255 },
}

-- atlas cells of wmp_ui.tga (512x256; tools/build_wmp_assets.py UI table)
local UI = {
    play = { 0, 0, 96, 96 }, pause = { 96, 0, 96, 96 }, btn = { 192, 0, 64, 64 },
    stop = { 256, 0, 40, 40 }, prev = { 296, 0, 40, 40 }, next = { 336, 0, 40, 40 },
    vol = { 376, 0, 40, 40 }, mute = { 416, 0, 40, 40 }, shuffle = { 456, 0, 40, 40 },
    loop = { 256, 40, 40, 40 }, full = { 296, 40, 40, 40 }, visprev = { 336, 40, 40, 40 },
    visnext = { 376, 40, 40, 40 }, down = { 416, 40, 40, 40 },
    pill = { 0, 96, 128, 48 }, thumb = { 128, 96, 32, 32 }, vthumb = { 160, 96, 32, 32 },
    art = { 192, 96, 96, 96 }, wmp32 = { 292, 96, 32, 32 }, wmp16 = { 328, 96, 16, 16 },
    music32 = { 348, 96, 32, 32 },
}

---------------------------------------------------------------------------------------------------
-- small helpers
---------------------------------------------------------------------------------------------------
local k = 1                       -- root units per XP pixel (ns.WM:K())

local function Report(err)
    if ns.ReportError then ns.ReportError(err) end
end

local function Safe(fn, ...)
    if type(fn) ~= "function" then return end
    local ok, err = pcall(fn, ...)
    if not ok then Report(err) end
    return ok
end

local function Plain(v)            -- Midnight "secret values": never compare / store one
    if issecretvalue then
        local ok, secret = pcall(issecretvalue, v)
        if ok and secret then return nil end
    end
    return v
end

local function Now()
    return (GetTime and GetTime()) or 0
end

local function UpdateK()
    local nk
    if ns.WM and ns.WM.K then
        local ok, v = pcall(ns.WM.K, ns.WM)
        if ok and type(v) == "number" and v > 0 then nk = v end
    end
    if not nk and ns.Taskbar and ns.Taskbar.K then
        local ok, v = pcall(ns.Taskbar.K, ns.Taskbar)
        if ok and type(v) == "number" and v > 0 then nk = v end
    end
    k = nk or 1
    return k
end

local function Cell(t, name, x0, x1)
    local c = UI[name]
    local l, r = c[1], c[1] + c[3]
    if x0 then l, r = c[1] + x0, c[1] + x1 end
    t:SetTexture(TEX)
    t:SetTexCoord(l / 512, r / 512, c[2] / 256, (c[2] + c[4]) / 256)
end

local function Color(t, c, a)
    t:SetColorTexture(c[1], c[2], c[3], a or 1)
end

local function Rect(parent, layer, sub, c, a)
    local t = parent:CreateTexture(nil, layer or "BACKGROUND", nil, sub or 0)
    Color(t, c, a)
    return t
end

local function MMSS(s)
    if type(s) ~= "number" or s < 0 then return "--:--" end
    s = floor(s)
    if s >= 3600 then
        return format("%d:%02d:%02d", floor(s / 3600), floor(s / 60) % 60, s % 60)
    end
    return format("%02d:%02d", floor(s / 60), s % 60)
end

local function Clamp(v, a, b)
    if v < a then return a elseif v > b then return b end
    return v
end

-- fonts: Tahoma / Tahoma Bold / Trebuchet Bold from Media/xp_font, fallback to the game's fonts;
-- every FontString gets a font before its first SetText (SetText without one is a Lua error)
local fontOf = setmetatable({}, { __mode = "k" })
local badFont = {}
local function SetFont(fs, size, style)
    fontOf[fs] = { size, style }
    local path = (style == "bold" and FONT_B) or (style == "title" and FONT_T) or FONT
    local px = max(1, size * k)
    if not badFont[path] then
        local ok, res = pcall(fs.SetFont, fs, path, px, "")
        if ok and res ~= false and fs:GetFont() then return end
        badFont[path] = true
    end
    local ok, res = pcall(fs.SetFont, fs, "Fonts\\ARIALN.TTF", px, "")
    if not (ok and res ~= false and fs:GetFont()) then
        pcall(fs.SetFont, fs, STANDARD_TEXT_FONT or "Fonts\\FRIZQT__.TTF", px, "")
    end
end

local function RefreshFonts()
    for fs, d in pairs(fontOf) do SetFont(fs, d[1], d[2]) end
end

local function Text(parent, size, style, col, justify, layer)
    local fs = parent:CreateFontString(nil, layer or "OVERLAY")
    SetFont(fs, size, style)
    col = col or C.text
    fs:SetTextColor(col[1], col[2], col[3], 1)
    fs:SetJustifyH(justify or "LEFT")
    fs:SetWordWrap(false)
    fs:SetShadowOffset(0, 0)
    fs:SetText("")
    return fs
end

local function SetTip(f, text)
    f.tip = text
    f:HookScript("OnEnter", function(self)
        if ns.Taskbar and ns.Taskbar.ShowTipFor and self.tip then pcall(ns.Taskbar.ShowTipFor, self) end
    end)
    f:HookScript("OnLeave", function()
        if ns.Taskbar and ns.Taskbar.HideTip then pcall(ns.Taskbar.HideTip) end
    end)
end

local function CursorX(f)
    if not GetCursorPosition then return nil end
    local x = GetCursorPosition()
    local s = f:GetEffectiveScale() or 1
    local l = f:GetLeft()
    if not x or not l then return nil end
    return x / s - l
end

---------------------------------------------------------------------------------------------------
-- state (ns.db.wmp)
---------------------------------------------------------------------------------------------------
local STATE_DEFAULTS = { vis = 2, preset = 1, list = "soundtrack", index = 1, shuffle = false, loop = true,
                         muted = false }
local fallbackState = {}

local function S()
    local db = ns.db
    local st
    if type(db) == "table" then
        if type(db.wmp) ~= "table" then db.wmp = {} end
        st = db.wmp
    else
        st = fallbackState
    end
    for key, v in pairs(STATE_DEFAULTS) do
        if st[key] == nil then st[key] = v end
    end
    if type(st.learned) ~= "table" then st.learned = {} end
    return st
end

---------------------------------------------------------------------------------------------------
-- library (WMPLibrary.lua appends to ns.WMPLibrary; read lazily)
---------------------------------------------------------------------------------------------------
local Lib = { all = {}, lists = {}, built = false }

local function Norm(e, kind)
    if type(e) ~= "table" then return nil end
    local t = {
        title = tostring(e.title or e.file or e.fid or "Unknown"),
        artist = tostring(e.artist or "Unknown Artist"),
        album = tostring(e.album or "Unknown Album"),
        genre = tostring(e.genre or "Unknown Genre"),
        length = tonumber(e.length),
        bpm = tonumber(e.bpm),
        kind = kind,
    }
    if kind == "game" then
        t.fid = tonumber(e.fid)
        if not t.fid then return nil end
        t.key = "fid:" .. t.fid
    else
        local f = e.file and tostring(e.file)
        if not f or f == "" then return nil end
        if not f:find("[\\/]") then f = MUSIC_DIR .. f end
        t.path = f:gsub("/", "\\")
        t.key = "file:" .. t.path:lower()
    end
    if not t.bpm then
        local h = 0
        for i = 1, #t.title do h = (h * 31 + byte(t.title, i)) % 997 end
        t.bpm = 88 + h % 48
    end
    return t
end

function Lib:Build()
    if self.built then return end
    self.built = true
    local src = ns.WMPLibrary or {}
    local sound, music = {}, {}
    if type(src.soundtrack) == "table" then
        for _, e in ipairs(src.soundtrack) do
            local t = Norm(e, "game")
            if t then sound[#sound + 1] = t end
        end
    end
    if type(src.music) == "table" then
        for _, e in ipairs(src.music) do
            local t = Norm(e, "file")
            if t then music[#music + 1] = t end
        end
    end
    local all = {}
    for _, t in ipairs(music) do all[#all + 1] = t end
    for _, t in ipairs(sound) do all[#all + 1] = t end
    self.lists = {
        soundtrack = { name = "WoW Soundtrack", items = sound },
        music = { name = "My Music", items = music },
        all = { name = "All Music", items = all },
    }
    self.all = all
    local learned = S().learned
    for _, t in ipairs(all) do
        if not t.length and type(learned[t.key]) == "number" then t.length = learned[t.key] end
    end
end

function Lib:List(id)
    self:Build()
    return self.lists[id] or self.lists.soundtrack
end

---------------------------------------------------------------------------------------------------
-- audio engine
---------------------------------------------------------------------------------------------------
local cur = { listId = "soundtrack", list = nil, idx = 0, track = nil, handle = nil, start = 0,
              playing = false, paused = false, fails = 0, token = 0 }
local ticker
local holdingMusic = false

local function CVar(name)
    local v
    if C_CVar and C_CVar.GetCVar then
        local ok, r = pcall(C_CVar.GetCVar, name)
        if ok then v = Plain(r) end
    end
    if v == nil and GetCVar then
        local ok, r = pcall(GetCVar, name)
        if ok then v = Plain(r) end
    end
    return v
end

local function SetCVarSafe(name, value)
    if C_CVar and C_CVar.SetCVar then
        if pcall(C_CVar.SetCVar, name, tostring(value)) then return true end
    end
    if SetCVar then return (pcall(SetCVar, name, tostring(value))) end
end

local function MusicChannel()
    return CVar("Sound_EnableMusic") ~= "0" and "Music" or "Master"
end

local function HoldZoneMusic()
    if holdingMusic or not PlayMusic then return end
    holdingMusic = pcall(PlayMusic, SILENCE) and true or false
end

local function ReleaseZoneMusic()
    if holdingMusic and StopMusic then pcall(StopMusic) end
    holdingMusic = false
end

local function StopHandle()
    if cur.handle and StopSound then pcall(StopSound, cur.handle, 150) end
    cur.handle = nil
end

local function Elapsed()
    if cur.playing and not cur.paused and cur.handle then return Now() - cur.start end
    return 0
end
WMP.Elapsed = Elapsed

local Refresh                   -- UI refresh (defined with the UI)
local StatusMsg                 -- transient status line
local ShowTrackInfo             -- overlay on the visualization

local function StopTicker()
    if ticker then ticker:Cancel() end
    ticker = nil
end

local Tick
local function StartTicker()
    if ticker or not (C_Timer and C_Timer.NewTicker) then return end
    ticker = C_Timer.NewTicker(0.2, function() Safe(Tick) end)
end

function WMP:Stop(keepMsg)
    cur.token = cur.token + 1
    StopHandle()
    ReleaseZoneMusic()
    cur.playing, cur.paused = false, false
    StopTicker()
    if not keepMsg and StatusMsg then StatusMsg(nil) end
    if Refresh then Refresh() end
end

local function PickNext(dir)
    local list = cur.list
    local n = list and #list or 0
    if n == 0 then return nil end
    local st = S()
    if st.shuffle and n > 1 then
        local i = cur.idx
        while i == cur.idx do i = random(1, n) end
        return i
    end
    local i = (cur.idx or 0) + (dir or 1)
    if i > n then return st.loop and 1 or nil end
    if i < 1 then return st.loop and n or 1 end
    return i
end

function WMP:PlayIndex(i)
    local list = cur.list
    if not list or #list == 0 then
        if StatusMsg then StatusMsg("No items in the playlist", 4) end
        return
    end
    i = Clamp(floor(i or 1), 1, #list)
    local t = list[i]
    cur.token = cur.token + 1
    local token = cur.token
    StopHandle()
    cur.idx, cur.track = i, t
    local st = S()
    st.list, st.index = cur.listId, i
    local channel = MusicChannel()
    if channel == "Music" then HoldZoneMusic() end
    local ok, willPlay, handle = pcall(PlaySoundFile, t.fid or t.path, channel)
    willPlay, handle = Plain(willPlay), Plain(handle)
    cur.playing, cur.paused = true, false
    if not ok or not willPlay then
        -- WMP: "Windows Media Player cannot play the file..." then the next item
        cur.fails = cur.fails + 1
        if StatusMsg then StatusMsg("Cannot play the file: " .. t.title, 3) end
        if Refresh then Refresh() end
        if cur.fails >= min(#list, 5) then
            WMP:Stop(true)
            if StatusMsg then StatusMsg("Windows Media Player cannot play the files. Is the game sound on?", 8) end
            return
        end
        if C_Timer and C_Timer.After then
            C_Timer.After(1.2, function()
                if cur.token == token and cur.playing and not cur.handle then
                    local nx = PickNext(1)
                    if nx then WMP:PlayIndex(nx) else WMP:Stop(true) end
                end
            end)
        end
        return
    end
    cur.fails = 0
    cur.handle = handle
    cur.seen = false
    cur.start = Now()
    StartTicker()
    if StatusMsg then
        if channel == "Music" and not st.muted and (tonumber(CVar("Sound_MusicVolume")) or 1) <= 0 then
            StatusMsg("The game's Music volume is 0: drag the volume slider up", 8)
        else
            StatusMsg(nil)
        end
    end
    if ShowTrackInfo then ShowTrackInfo(t) end
    if Refresh then Refresh() end
end

function WMP:SetList(id, items)
    Lib:Build()
    if not items and not Lib.lists[id] then id = "soundtrack" end   -- e.g. a saved "view" list
    cur.listId = id
    cur.list = items or Lib:List(id).items
end

function WMP:Play()
    Lib:Build()
    if not cur.list then
        local st = S()
        WMP:SetList(st.list)
        cur.idx = st.index or 1
    end
    if cur.playing and not cur.paused then return end
    local resumed = cur.paused
    WMP:PlayIndex(cur.idx > 0 and cur.idx or 1)
    if resumed and cur.handle and StatusMsg then
        StatusMsg("Playing from the start (the game cannot resume a song)", 3)
    end
end

function WMP:Pause()
    if not cur.playing or cur.paused then return end
    cur.token = cur.token + 1
    StopHandle()
    cur.paused = true
    StopTicker()
    if Refresh then Refresh() end
end

function WMP:TogglePlay()
    if cur.playing and not cur.paused then WMP:Pause() else WMP:Play() end
end

function WMP:Next(dir)
    Lib:Build()
    if not cur.list then WMP:Play() return end
    local st = S()
    local n = #cur.list
    if n == 0 then return end
    local i
    if st.shuffle and n > 1 then i = PickNext(dir) else i = ((cur.idx - 1 + (dir or 1)) % n) + 1 end
    WMP:PlayIndex(i)
end

function WMP:Prev()
    -- like WMP: past the first seconds "previous" restarts the song
    if cur.playing and not cur.paused and Elapsed() > 4 then
        WMP:PlayIndex(cur.idx)
    else
        WMP:Next(-1)
    end
end

Tick = function()
    if not cur.playing or cur.paused then StopTicker() return end
    if not cur.handle then return end
    local t = cur.track
    local e = Elapsed()
    local ended = false
    local len = t and t.length
    local api = C_Sound and C_Sound.IsPlaying
    if api then
        -- trust "not playing" only after the handle was seen playing (a client that answers false
        -- for every handle must not skip through the list); otherwise fall back to the length
        local ok, isPlaying = pcall(api, cur.handle)
        isPlaying = ok and Plain(isPlaying)
        if isPlaying == true then cur.seen = true end
        if cur.seen and isPlaying == false and e > 1 then ended = true end
        if not cur.seen and e >= (len and (len + 0.3) or 240) then ended = true end
        if len and e > len + 10 then ended = true end           -- never hang on a stuck handle
    elseif len then
        ended = e >= len + 0.3
    else
        ended = e >= 240
    end
    if ended then
        if t and not t.length and api and e > 2 then        -- learn the length of a user song
            t.length = floor(e * 10 + 0.5) / 10
            S().learned[t.key] = t.length
        end
        cur.handle = nil
        local nx = PickNext(1)
        if nx then WMP:PlayIndex(nx) else WMP:Stop() end
        return
    end
    if WMP.OnTick then Safe(WMP.OnTick, e) end
end

-- volume = the game's Music volume (what the songs play on)
function WMP:GetVolume()
    local st = S()
    if st.muted then return tonumber(st.muteFrom) or 0.5 end
    return Clamp(tonumber(CVar("Sound_MusicVolume")) or 0.5, 0, 1)
end

function WMP:SetVolume(v)
    v = Clamp(v, 0, 1)
    local st = S()
    if st.muted then st.muted = false end
    SetCVarSafe("Sound_MusicVolume", format("%.2f", v))
    if Refresh then Refresh() end
end

function WMP:ToggleMute()
    local st = S()
    if st.muted then
        st.muted = false
        SetCVarSafe("Sound_MusicVolume", tostring(st.muteFrom or 0.5))
    else
        st.muteFrom = Clamp(tonumber(CVar("Sound_MusicVolume")) or 0.5, 0, 1)
        st.muted = true
        SetCVarSafe("Sound_MusicVolume", "0")
    end
    if Refresh then Refresh() end
end

---------------------------------------------------------------------------------------------------
-- audio "analysis": real envelopes for the soundtrack, a tempo beat for user songs, a slow
-- breathing when stopped. A.b[1..4] = bass, low-mid, high-mid, treble (0..1, smoothed),
-- A.kick = beat envelope (1 at a detected beat, decays), A.level, A.t = music time
---------------------------------------------------------------------------------------------------
local B64 = "0123456789ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz+/"
local DEC = {}
for i = 1, #B64 do DEC[byte(B64, i)] = (i - 1) / 63 end

local A = { b = { 0, 0, 0, 0 }, raw = { 0, 0, 0, 0 }, avg = { 0.5, 0.5, 0.5, 0.5 }, x = { 0, 0, 0, 0 },
            kick = 0, level = 0, t = 0, lastBeat = 0, beats = 0, clock = 0 }

local function EnvAt(env, fi, b)
    local n = floor(#env / 4)
    if fi < 0 then fi = 0 elseif fi >= n then fi = n - 1 end
    return DEC[byte(env, fi * 4 + b) or 48] or 0
end

function A:Update(dt)
    self.clock = self.clock + dt
    local raw = self.raw
    local playing = cur.playing and not cur.paused and cur.handle
    local e = playing and Elapsed() or 0
    local tr = cur.track
    local env = playing and tr and tr.fid and ENV[tr.fid]
    if env and #env >= 8 then
        local f = e * 10
        local i = floor(f)
        local fr = f - i
        for b = 1, 4 do raw[b] = EnvAt(env, i, b) * (1 - fr) + EnvAt(env, i + 1, b) * fr end
    elseif playing then
        local ph = e * (tr and tr.bpm or 110) / 60
        local beat = exp(-(ph % 1) * 5)
        local off = exp(-((ph + 0.5) % 1) * 8)
        raw[1] = 0.30 + 0.62 * beat
        raw[2] = 0.45 + 0.20 * sin(e * 1.3) + 0.25 * beat
        raw[3] = 0.40 + 0.18 * sin(e * 2.1 + 1) + 0.30 * off
        raw[4] = 0.30 + 0.25 * off + 0.15 * abs(sin(e * 0.7))
    else
        local c = self.clock
        for b = 1, 4 do raw[b] = 0.22 + 0.10 * sin(c * (0.5 + b * 0.17) + b * 1.7) end
    end
    local level = 0
    for b = 1, 4 do
        local v, r = self.b[b], raw[b]
        if r > v then v = v + (r - v) * min(1, dt * 22) else v = v + (r - v) * min(1, dt * 7) end
        self.b[b] = v
        self.avg[b] = self.avg[b] + (v - self.avg[b]) * min(1, dt * 0.8)
        self.x[b] = Clamp(0.5 + (v - self.avg[b]) * 2.6, 0, 1)    -- "excitement" around the average
        level = level + v
    end
    self.level = level / 4
    local flux = self.b[1] - self.avg[1]
    local now = self.clock
    if flux > 0.07 and now - self.lastBeat > 0.26 then
        self.kick = 1
        self.lastBeat = now
        self.beats = self.beats + 1
    end
    self.kick = self.kick * exp(-dt * 4.5)
    self.t = self.t + dt * (0.55 + self.level * 0.9 + self.kick * 0.6)
end

-- spectrum value at x (0 = bass .. 1 = treble)
function A:Spec(x)
    local p = Clamp(x, 0, 1) * 3
    local i = floor(p)
    local fr = p - i
    local a = self.b[min(4, i + 1)] * 0.55 + self.x[min(4, i + 1)] * 0.45
    local b = self.b[min(4, i + 2)] * 0.55 + self.x[min(4, i + 2)] * 0.45
    return a * (1 - fr) + b * fr
end

---------------------------------------------------------------------------------------------------
-- visualizations
---------------------------------------------------------------------------------------------------
local canvas, stage                -- canvas clips; stage holds the family frames
local VW, VH = 100, 100            -- stage size (root units)
local hasLines

local function HSV(h, s, v)
    h = (h % 1) * 6
    local i = floor(h)
    local f = h - i
    local p, q, t = v * (1 - s), v * (1 - s * f), v * (1 - s * (1 - f))
    if i == 0 then return v, t, p elseif i == 1 then return q, v, p elseif i == 2 then return p, v, t
    elseif i == 3 then return p, q, v elseif i == 4 then return t, p, v end
    return v, p, q
end

local function VTex(f, file, layer, sub)
    local t = f:CreateTexture(nil, layer or "ARTWORK", nil, sub or 0)
    t:SetTexture(MEDIA .. file)
    t:SetBlendMode("ADD")
    return t
end

local function VLine(f, sub, soft)
    if hasLines == false or not f.CreateLine then hasLines = false return nil end
    local ok, l = pcall(f.CreateLine, f, nil, "ARTWORK", nil, sub or 0)
    if not ok or not l then hasLines = false return nil end
    hasLines = true
    l:SetTexture(MEDIA .. (soft and "wmp_vis_beam" or "wmp_vis_line"))
    l:SetBlendMode("ADD")
    return l
end

local function Place(t, x, y, w, h)
    t:SetPoint("CENTER", stage, "BOTTOMLEFT", x, y)
    t:SetSize(w, h or w)
end

local function Seg(l, x1, y1, x2, y2, th)
    l:SetStartPoint("BOTTOMLEFT", stage, x1, y1)
    l:SetEndPoint("BOTTOMLEFT", stage, x2, y2)
    l:SetThickness(th)
end

local function NewFamilyFrame()
    local f = CreateFrame("Frame", nil, stage)
    f:SetAllPoints(stage)
    f:Hide()
    return f
end

-- full-canvas color wash on beats
local function Wash(f)
    local t = VTex(f, "wmp_vis_glow", "BACKGROUND", 0)
    return t
end

local function UpdateWash(t, hue, amt)
    local D = max(VW, VH) * 1.7
    Place(t, VW / 2, VH / 2, D, D)
    local r, g, b = HSV(hue, 0.8, 1)
    t:SetVertexColor(r, g, b, Clamp(amt, 0, 1))
end

---------------------------------------------------------------------------------------------------
-- layer engine (Battery, Ambience, Musical Colors): textures arranged k-fold around the centre,
-- spun with SetRotation, tinted through the hue wheel, scaled / lit by one band each
---------------------------------------------------------------------------------------------------
local function BuildLayers(f, spec)
    local layers = {}
    for li, L in ipairs(spec) do
        local o = { L = L, tex = {} }
        local n = L.n or 1
        for j = 1, n do
            o.tex[j] = VTex(f, L.tex, L.layer or "ARTWORK", L.sub or 0)
        end
        layers[li] = o
    end
    return layers
end

local function UpdateLayers(layers, t)
    local D = min(VW, VH)
    local cx, cy = VW / 2, VH / 2
    local kick = A.kick
    for _, o in ipairs(layers) do
        local L = o.L
        local n = #o.tex
        local band = L.band or 1
        local bv = A.b[band] * 0.5 + A.x[band] * 0.5
        local base = L.base or 0.35
        local hue0
        if L.hueSwing then      -- stay in one color family (Ambience): swing around the base hue
            hue0 = (L.hue or 0) + L.hueSwing * sin(t * (L.hueRate or 0.05) * TWO_PI)
        else
            hue0 = (L.hue or 0) + t * (L.hueRate or 0.05)
        end
        local sat = L.sat or 0.85
        local alpha = L.alpha or 0.7
        if L.kind == "tunnel" then
            local s0, s1 = (L.size0 or 0.05) * D, (L.size1 or 2.0) * D
            for j = 1, n do
                local tex = o.tex[j]
                local fz = (t * (L.speed or 0.2) + (j - 1) / n) % 1
                local s = s0 + (s1 - s0) * fz * fz * (1 + (L.pulse or 0) * bv)
                Place(tex, cx, cy, s, s)
                tex:SetRotation(t * (L.spin or 0) + j * 0.7)
                local r, g, b = HSV(hue0 + j * (L.hueStep or 0.1), sat, 1)
                tex:SetVertexColor(r, g, b, Clamp(sin(pi * fz) * alpha * (base + (1 - base) * bv) + (L.kickA or 0) * kick, 0, 1))
            end
        elseif L.kind == "rise" then
            for j = 1, n do
                local tex = o.tex[j]
                local g1 = (j * 0.618034) % 1
                local g2 = (j * 0.371) % 1
                local yy = ((t * (L.speed or 0.1) * (0.5 + g2) + j * 0.137) % 1.25) - 0.12
                local x = VW * (0.05 + 0.9 * g1) + D * 0.04 * sin(t * 1.7 + j)
                local s = D * ((L.size or 0.06) * (0.6 + g2)) * (1 + (L.pulse or 0.5) * bv)
                Place(tex, x, VH * yy, s, s)
                local r, g, b = HSV(hue0 + j * (L.hueStep or 0.07), sat, 1)
                tex:SetVertexColor(r, g, b, Clamp(alpha * (base + (1 - base) * bv), 0, 1))
            end
        else
            local rad = (L.rad or 0) * D * (1 + (L.radPulse or 0) * bv + (L.radKick or 0) * kick)
            local size = (L.size or 0.5) * D * (1 + (L.pulse or 0) * bv + (L.kickS or 0) * kick)
            local wob = (L.wob or 0) * D
            local orbit = t * (L.orbit or 0) + (L.ang0 or 0)
            local spin = t * (L.spin or 0)
            for j = 1, n do
                local tex = o.tex[j]
                local ang = orbit + (j - 1) * TWO_PI / n
                local x, y = cx + rad * cos(ang), cy + rad * sin(ang)
                if wob > 0 then
                    x = x + wob * sin(t * 0.23 + j * 1.7)
                    y = y + wob * cos(t * 0.19 + j * 2.3)
                end
                Place(tex, x, y, size, size)
                tex:SetRotation((L.follow and (ang - pi / 2) or 0) + spin)
                local r, g, b = HSV(hue0 + j * (L.hueStep or 0), sat, 1)
                tex:SetVertexColor(r, g, b, Clamp(alpha * (base + (1 - base) * bv) + (L.kickA or 0) * kick, 0, 1))
            end
        end
    end
end

local function LayerFamily(presets)
    return {
        build = function(fam)
            fam.sub = {}
        end,
        update = function(fam, dt, preset)
            local spec = presets[preset] or presets[1]
            local sub = fam.sub[preset]
            if not sub then
                sub = CreateFrame("Frame", nil, fam.frame)
                sub:SetAllPoints(fam.frame)
                sub.layers = BuildLayers(sub, spec.layers)
                if spec.wash then sub.wash = Wash(sub) end
                fam.sub[preset] = sub
            end
            for p, f in pairs(fam.sub) do
                if p == preset then f:Show() else f:Hide() end
            end
            local t = A.t
            UpdateLayers(sub.layers, t)
            if sub.wash then UpdateWash(sub.wash, t * 0.05 + (spec.washHue or 0), A.kick * (spec.wash or 0.2)) end
        end,
    }
end

local BATTERY = {
    { name = "event horizon", wash = 0.22, layers = {
        { kind = "tunnel", tex = "wmp_vis_ring", n = 9, speed = 0.22, size0 = 0.02, size1 = 2.4, hueStep = 0.11, hueRate = 0.07, alpha = 0.95, band = 2, base = 0.45 },
        { tex = "wmp_vis_swirl", size = 1.30, spin = 0.8, hue = 0.75, hueRate = 0.05, alpha = 0.55, band = 2, pulse = 0.15 },
        { tex = "wmp_vis_swirl", size = 0.85, spin = -1.3, hue = 0.45, hueRate = 0.06, alpha = 0.5, band = 3, pulse = 0.2 },
        { tex = "wmp_vis_star", size = 0.55, spin = 0.3, hue = 0.12, hueRate = 0.03, alpha = 0.7, band = 1, pulse = 0.6, kickS = 0.4 },
    } },
    { name = "dandelion", wash = 0.15, washHue = 0.3, layers = {
        { tex = "wmp_vis_petal", n = 12, size = 1.05, follow = true, orbit = 0.15, hueStep = 1 / 12, hueRate = 0.04, alpha = 0.6, band = 1, pulse = 0.22, kickS = 0.15 },
        { tex = "wmp_vis_petal", n = 12, size = 0.62, follow = true, orbit = -0.28, ang0 = pi / 12, hue = 0.5, hueStep = 1 / 12, hueRate = 0.05, alpha = 0.5, band = 3, pulse = 0.3 },
        { tex = "wmp_vis_glow", n = 12, rad = 0.45, size = 0.10, orbit = 0.15, hueStep = 1 / 12, hueRate = 0.04, alpha = 0.9, band = 4, pulse = 1.0, radPulse = 0.1 },
        { tex = "wmp_vis_ring", size = 0.95, hue = 0.6, alpha = 0.35, band = 1, pulse = 0.25, kickS = 0.2, kickA = 0.3 },
        { tex = "wmp_vis_star", size = 0.45, spin = 0.2, hue = 0.15, sat = 0.5, alpha = 0.6, band = 1, pulse = 0.8 },
    } },
    { name = "kaleidoscope", wash = 0.18, layers = {
        { tex = "wmp_vis_mandala", size = 1.40, spin = 0.22, sat = 0, alpha = 0.8, band = 2, pulse = 0.12, base = 0.55 },
        { tex = "wmp_vis_mandala", size = 0.90, spin = -0.37, sat = 0, alpha = 0.6, band = 3, pulse = 0.18, kickS = 0.15 },
        { tex = "wmp_vis_cloud1", n = 6, rad = 0.28, size = 0.55, follow = true, orbit = 0.2, hueStep = 1 / 6, hueRate = 0.06, alpha = 0.55, band = 1 },
        { tex = "wmp_vis_star", size = 0.6, spin = -0.2, hue = 0.55, alpha = 0.6, band = 4, pulse = 0.5, kickA = 0.3 },
    } },
    { name = "cottonstar", wash = 0.2, washHue = 0.6, layers = {
        { tex = "wmp_vis_cloud2", size = 1.5, spin = 0.08, hue = 0.65, hueRate = 0.02, alpha = 0.35, band = 2 },
        { kind = "tunnel", tex = "wmp_vis_ring", n = 5, speed = 0.33, size0 = 0.05, size1 = 2.0, hue = 0.55, hueStep = 0.2, alpha = 0.6, band = 1 },
        { tex = "wmp_vis_star", n = 5, rad = 0.30, size = 0.55, orbit = 0.35, spin = 0.9, hueStep = 0.2, hueRate = 0.08, alpha = 0.8, band = 3, pulse = 0.3 },
        { tex = "wmp_vis_star", n = 5, rad = 0.15, size = 0.35, orbit = -0.5, spin = -1.2, hue = 0.5, hueStep = 0.2, alpha = 0.7, band = 4, pulse = 0.4 },
        { tex = "wmp_vis_glow", n = 10, rad = 0.42, size = 0.08, orbit = 0.6, hueStep = 0.1, alpha = 0.9, band = 4, pulse = 1.5, radPulse = 0.15 },
    } },
}

local AMBIENCE = {
    { name = "Water", layers = {
        { tex = "wmp_vis_swirl", size = 1.6, spin = 0.06, hue = 0.55, hueSwing = 0.04, hueRate = 0.03, alpha = 0.25, band = 2 },
        { tex = "wmp_vis_cloud1", n = 4, rad = 0.22, size = 0.95, orbit = 0.07, spin = 0.1, wob = 0.08, hue = 0.53, hueSwing = 0.05, hueStep = 0.03, hueRate = 0.04, alpha = 0.55, band = 1, pulse = 0.1 },
        { tex = "wmp_vis_cloud2", n = 4, rad = 0.32, size = 0.85, orbit = -0.09, spin = -0.12, wob = 0.1, hue = 0.60, hueSwing = 0.05, hueStep = 0.04, hueRate = 0.03, alpha = 0.5, band = 2, pulse = 0.12 },
        { tex = "wmp_vis_glow", n = 8, rad = 0.3, size = 0.05, orbit = 0.3, wob = 0.15, hue = 0.5, hueSwing = 0.02, sat = 0.3, alpha = 0.8, band = 4, pulse = 1.2 },
    } },
    { name = "Swirl", layers = {
        { tex = "wmp_vis_swirl", n = 3, rad = 0.1, size = 1.25, orbit = 0.1, spin = 0.3, hue = 0.80, hueSwing = 0.07, hueStep = 0.06, hueRate = 0.03, alpha = 0.4, band = 2, pulse = 0.1 },
        { tex = "wmp_vis_cloud1", n = 4, rad = 0.25, size = 0.8, orbit = 0.12, spin = 0.2, wob = 0.06, hue = 0.88, hueSwing = 0.06, hueStep = 0.04, hueRate = 0.03, alpha = 0.45, band = 1, pulse = 0.12 },
        { tex = "wmp_vis_cloud2", n = 3, rad = 0.12, size = 0.7, orbit = -0.15, spin = -0.25, hue = 0.72, hueSwing = 0.05, hueStep = 0.05, hueRate = 0.03, alpha = 0.4, band = 3 },
        { tex = "wmp_vis_glow", size = 0.5, hue = 0.92, hueSwing = 0.04, sat = 0.5, alpha = 0.45, band = 1, pulse = 0.6 },
    } },
    { name = "Falloff", layers = {
        { kind = "tunnel", tex = "wmp_vis_cloud1", n = 6, speed = 0.08, size0 = 0.2, size1 = 2.6, spin = 0.15, hue = 0.04, hueSwing = 0.05, hueStep = 0.03, hueRate = 0.03, alpha = 0.7, band = 1 },
        { kind = "tunnel", tex = "wmp_vis_cloud2", n = 4, speed = 0.06, size0 = 0.3, size1 = 2.2, spin = -0.1, hue = 0.93, hueSwing = 0.04, hueStep = 0.03, hueRate = 0.03, alpha = 0.55, band = 2 },
        { kind = "tunnel", tex = "wmp_vis_ring", n = 4, speed = 0.12, size0 = 0.05, size1 = 1.8, hue = 0.1, hueSwing = 0.04, hueStep = 0.05, alpha = 0.25, band = 3 },
    } },
}

local MUSICAL = {
    { name = "Blossom", wash = 0.12, layers = {
        { tex = "wmp_vis_petal", n = 8, size = 0.62, follow = true, orbit = 0.3, hueStep = 1 / 8, hueRate = 0.06, alpha = 0.55, band = 1, pulse = 0.3 },
        { tex = "wmp_vis_glow", n = 8, rad = 0.16, size = 0.22, orbit = 0.3, hueStep = 1 / 8, hueRate = 0.06, alpha = 0.8, band = 1, pulse = 0.8, radPulse = 0.4 },
        { tex = "wmp_vis_glow", n = 12, rad = 0.30, size = 0.15, orbit = -0.2, hue = 0.33, hueStep = 1 / 12, hueRate = 0.05, alpha = 0.8, band = 2, pulse = 0.9, radPulse = 0.3 },
        { tex = "wmp_vis_glow", n = 16, rad = 0.44, size = 0.10, orbit = 0.15, hue = 0.66, hueStep = 1 / 16, hueRate = 0.05, alpha = 0.85, band = 4, pulse = 1.3, radPulse = 0.2 },
    } },
    { name = "Bubbles", wash = 0.08, washHue = 0.55, layers = {
        { kind = "rise", tex = "wmp_vis_ring", n = 22, speed = 0.09, size = 0.10, hue = 0.5, hueStep = 0.045, hueRate = 0.03, alpha = 0.8, band = 2, pulse = 0.6 },
        { kind = "rise", tex = "wmp_vis_glow", n = 22, speed = 0.09, size = 0.07, hue = 0.5, hueStep = 0.045, hueRate = 0.03, alpha = 0.5, band = 4, pulse = 0.8 },
    } },
}

-- Alchemy: a morphing 3-D ribbon (Lissajous <-> torus knot), perspective-projected, drawn as glow +
-- core lines with a mirrored twin (symmetry), fading motion trails and sparks running along it;
-- re-targeted every few seconds and on big beats
local ALC_N, ALC_TR, ALC_TRN, ALC_SPARK = 48, 3, 24, 18
local KNOTS = { { 2, 3 }, { 3, 2 }, { 2, 5 }, { 3, 4 }, { 3, 5 }, { 5, 2 }, { 4, 3 }, { 2, 1 } }

local function AlcRetarget(s)
    s.ta, s.tb, s.tc = random(1, 4), random(1, 4), random(1, 3)
    local kn = KNOTS[random(1, #KNOTS)]
    s.tp, s.tq = kn[1], kn[2]
    s.tw = random() < 0.5 and 0 or 1
    s.mirror = random() < 0.7
    s.timer = 4 + random() * 5
end

local ALCHEMY = {
    build = function(fam)
        local f = fam.frame
        fam.glow, fam.core, fam.mir, fam.trail, fam.spark = {}, {}, {}, {}, {}
        for i = 1, ALC_N do fam.glow[i] = VLine(f, 1, true) end
        for i = 1, ALC_N do fam.core[i] = VLine(f, 3) end
        for i = 1, ALC_N do fam.mir[i] = VLine(f, 2, true) end
        for h = 1, ALC_TR do
            fam.trail[h] = {}
            for i = 1, ALC_TRN do fam.trail[h][i] = VLine(f, 0, true) end
        end
        for i = 1, ALC_SPARK do fam.spark[i] = VTex(f, "wmp_vis_glow", "ARTWORK", 4) end
        fam.wash = Wash(f)
        local s = { a = 3, b = 2, c = 5, p = 2, q = 3, w = 0, hue = random(), yaw = 0, pitch = 0,
                    px = {}, py = {}, pz = {}, hist = {}, histT = 0 }
        for h = 1, ALC_TR do s.hist[h] = { x = {}, y = {}, ok = false } end
        AlcRetarget(s)
        fam.s = s
    end,
    update = function(fam, dt, preset)
        local s = fam.s
        local t = A.t
        s.timer = s.timer - dt
        if s.timer <= 0 or (A.kick > 0.97 and s.timer < 2.5) then AlcRetarget(s) end
        local m = min(1, dt * 0.6)
        s.a = s.a + (s.ta - s.a) * m
        s.b = s.b + (s.tb - s.b) * m
        s.c = s.c + (s.tc - s.c) * m
        s.p = s.p + (s.tp - s.p) * m
        s.q = s.q + (s.tq - s.q) * m
        s.w = s.w + (s.tw - s.w) * min(1, dt * 0.35)
        s.yaw = s.yaw + dt * (0.35 + A.kick * 1.4 + A.b[2] * 0.3)
        s.pitch = s.pitch + dt * (0.21 + A.b[3] * 0.3)
        s.hue = s.hue + dt * (0.03 + A.kick * 0.05)
        local D = min(VW, VH)
        local cx, cy = VW / 2, VH / 2
        local R = D * 0.40 * (0.88 + 0.16 * A.b[1] + 0.22 * A.kick)
        local cyw, syw, cpt, spt = cos(s.yaw), sin(s.yaw), cos(s.pitch), sin(s.pitch)
        local px, py, pz = s.px, s.py, s.pz
        local w, a, b, c, p, q = s.w, s.a, s.b, s.c, s.p, s.q
        local ph = t * 0.4
        for i = 0, ALC_N do
            local u = i / ALC_N * TWO_PI
            local lx, ly, lz = sin(a * u + ph), sin(b * u + ph * 1.3 + 1.0), sin(c * u + ph * 0.7 + 2.0)
            local rr = (2 + cos(q * u + ph)) / 3
            local kx, ky, kz = rr * cos(p * u), rr * sin(p * u), sin(q * u + ph) / 3 * 1.4
            local x, y, z = lx + (kx - lx) * w, ly + (ky - ly) * w, lz + (kz - lz) * w
            local x1 = x * cyw + z * syw
            local z1 = -x * syw + z * cyw
            local y1 = y * cpt - z1 * spt
            local z2 = y * spt + z1 * cpt
            local persp = 2.6 / (2.6 - z2 * 0.9)
            px[i], py[i], pz[i] = cx + x1 * R * persp, cy + y1 * R * persp, z2
        end
        -- motion trails: snapshots of the curve (every 2nd point) a few frames apart
        s.histT = s.histT + dt
        if s.histT > 0.06 then
            s.histT = 0
            local last = s.hist[ALC_TR]
            for h = ALC_TR, 2, -1 do s.hist[h] = s.hist[h - 1] end
            s.hist[1] = last
            for i = 0, ALC_TRN do last.x[i], last.y[i] = px[i * 2], py[i * 2] end
            last.ok = true
        end
        local thin = D * (0.007 + 0.007 * A.b[4])
        local thick = D * (0.06 + 0.04 * A.b[3] + 0.04 * A.kick)
        local mirror = s.mirror
        for i = 1, ALC_N do
            local depth = 0.45 + 0.55 * (pz[i] + 1) * 0.5
            local r, g, bl = HSV(s.hue + i / ALC_N * 0.45, 0.85, 1)
            local cl, gl, ml = fam.core[i], fam.glow[i], fam.mir[i]
            if cl then
                Seg(cl, px[i - 1], py[i - 1], px[i], py[i], thin * (0.6 + depth))
                cl:SetVertexColor(min(1, r + 0.4), min(1, g + 0.4), min(1, bl + 0.4), Clamp(depth, 0, 1))
            end
            if gl then
                Seg(gl, px[i - 1], py[i - 1], px[i], py[i], thick * depth)
                gl:SetVertexColor(r, g, bl, Clamp(0.50 * depth + 0.25 * A.b[2], 0, 1))
            end
            if ml then
                ml:SetShown(mirror)
                if mirror then
                    local r2, g2, b2 = HSV(s.hue + 0.5 + i / ALC_N * 0.45, 0.8, 1)
                    Seg(ml, 2 * cx - px[i - 1], py[i - 1], 2 * cx - px[i], py[i], thick * 0.45 * depth)
                    ml:SetVertexColor(r2, g2, b2, Clamp(0.45 * depth + 0.2 * A.b[3], 0, 1))
                end
            end
        end
        for h = 1, ALC_TR do
            local hs = s.hist[h]
            local alpha = 0.42 * (1 - h / (ALC_TR + 1)) * (0.6 + A.b[2] * 0.6)
            for i = 1, ALC_TRN do
                local l = fam.trail[h][i]
                if l then
                    l:SetShown(hs.ok)
                    if hs.ok then
                        Seg(l, hs.x[i - 1], hs.y[i - 1], hs.x[i], hs.y[i], thick * (0.5 + h * 0.25))
                        local r, g, bl = HSV(s.hue + 0.08 * h + i / ALC_TRN * 0.45, 0.9, 1)
                        l:SetVertexColor(r, g, bl, Clamp(alpha, 0, 1))
                    end
                end
            end
        end
        for j = 1, ALC_SPARK do
            local f = ((j - 1) / ALC_SPARK + t * 0.05) % 1
            local i = floor(f * ALC_N)
            local tx = fam.spark[j]
            local depth = 0.4 + 0.6 * (pz[i] + 1) * 0.5
            local x = (mirror and j % 2 == 0) and (2 * cx - px[i]) or px[i]
            Place(tx, x, py[i], D * (0.035 + 0.08 * A.b[4] + 0.06 * A.kick) * depth)
            local r, g, bl = HSV(s.hue + 0.25 + j * 0.03, 0.45, 1)
            tx:SetVertexColor(r, g, bl, Clamp(0.55 + 0.45 * depth, 0, 1))
        end
        UpdateWash(fam.wash, s.hue, A.kick * 0.16)
        if hasLines == false then        -- no Line regions on this client: sparks carry the show
            for j = 1, ALC_SPARK do
                local i = floor(((j - 1) / ALC_SPARK) * ALC_N)
                Place(fam.spark[j], px[i], py[i], D * 0.08)
            end
        end
    end,
}

-- Bars and Waves
local NBARS = 40
local NWAVE = 48

local function Wave(x, t, seed)
    local b = A.b
    return (b[1] * 0.50 * sin(TWO_PI * (1.5 * x + t * 0.7) + seed)
        + b[2] * 0.30 * sin(TWO_PI * (4 * x - t * 1.3) + seed * 2)
        + b[3] * 0.16 * sin(TWO_PI * (9 * x + t * 2.1) + seed * 3)
        + b[4] * 0.09 * sin(TWO_PI * (23 * x - t * 3.7))) * (0.6 + A.kick * 0.8)
end

-- vertical gradient (bottom -> top) via the modern SetGradient(orientation, ColorMixin, ColorMixin);
-- the two color objects live on the texture and are reused every frame (no garbage)
local gradOK
local function Grad(tex, r1, g1, b1, a1, r2, g2, b2, a2)
    if gradOK ~= false and CreateColor and tex.SetGradient then
        local c1, c2 = tex.wmpC1, tex.wmpC2
        if not c1 then
            c1, c2 = CreateColor(r1, g1, b1, a1), CreateColor(r2, g2, b2, a2)
            tex.wmpC1, tex.wmpC2 = c1, c2
        end
        c1.r, c1.g, c1.b, c1.a = r1, g1, b1, a1
        c2.r, c2.g, c2.b, c2.a = r2, g2, b2, a2
        local ok = pcall(tex.SetGradient, tex, "VERTICAL", c1, c2)
        if ok then gradOK = true return end
        gradOK = false
    end
    tex:SetVertexColor((r1 + r2) / 2, (g1 + g2) / 2, (b1 + b2) / 2, (a1 + a2) / 2)
end

local BARS = {
    build = function(fam)
        local f = fam.frame
        fam.bars, fam.peaks, fam.mirror, fam.lines = {}, {}, {}, {}
        for i = 1, NBARS do
            fam.bars[i] = VTex(f, "wmp_vis_bar", "ARTWORK", 1)
            fam.bars[i]:SetBlendMode("BLEND")
            fam.mirror[i] = VTex(f, "wmp_vis_bar", "ARTWORK", 0)
            fam.peaks[i] = f:CreateTexture(nil, "ARTWORK", nil, 2)
            fam.peaks[i]:SetColorTexture(1, 1, 1, 1)
        end
        for i = 1, NWAVE * 4 do fam.lines[i] = VLine(f, 1, (floor((i - 1) / NWAVE) % 2) == 0) end
        fam.wash = Wash(f)
        fam.peakV, fam.vals, fam.hold = {}, {}, {}
        for i = 1, NBARS do fam.peakV[i], fam.vals[i], fam.hold[i] = 0, 0, 0 end
    end,
    update = function(fam, dt, preset)
        local t = A.t
        local clock = A.clock
        local showBars = preset == 1 or preset == 3
        if fam.shownFor ~= preset then           -- (re)arrange the region sets once per preset
            fam.shownFor = preset
            for i = 1, NBARS do
                fam.bars[i]:SetShown(showBars)
                fam.peaks[i]:SetShown(preset == 1)
                fam.mirror[i]:SetShown(preset == 3)
            end
            local used = showBars and 0 or ((preset == 2 and 4 or 2) * NWAVE)
            for i = 1, #fam.lines do
                local l = fam.lines[i]
                if l then l:SetShown(i <= used) end
            end
        end
        if showBars then
            local gap = VW / NBARS
            local bw = gap * 0.72
            for i = 1, NBARS do
                local x = (i - 1) / (NBARS - 1)
                local v = A:Spec(x) * (0.74 + 0.26 * sin(clock * 9.7 + i * 2.7) * cos(clock * 4.3 + i * 1.3)) + x * 0.12
                v = v + A.kick * 0.25 * (1 - x) * (1 - x)
                v = Clamp((v - 0.22) * 1.5, 0.02, 1)
                local cv = fam.vals[i]
                cv = cv + (v - cv) * min(1, dt * 18)
                fam.vals[i] = cv
                local bar = fam.bars[i]
                local cxp = gap * (i - 0.5)
                if preset == 1 then
                    local h = max(1, cv * VH * 0.88)
                    bar:ClearAllPoints()
                    bar:SetPoint("BOTTOM", stage, "BOTTOMLEFT", cxp, VH * 0.04)
                    bar:SetSize(bw, h)
                    Grad(bar, 0.05, 0.22, 0.85, 1, 0.35 + 0.6 * cv, 0.85, 1, 1)
                    local pk = fam.peakV[i]
                    if cv > pk then
                        pk = cv
                        fam.hold[i] = 0.25
                    else
                        fam.hold[i] = fam.hold[i] - dt
                        if fam.hold[i] < 0 then pk = max(0, pk - dt * 0.6) end
                    end
                    fam.peakV[i] = pk
                    local p = fam.peaks[i]
                    p:ClearAllPoints()
                    p:SetPoint("BOTTOM", stage, "BOTTOMLEFT", cxp, VH * 0.04 + pk * VH * 0.88 + 2 * k)
                    p:SetSize(bw, max(1, 2 * k))
                else  -- Fire Storm: mirrored around the middle, fire colors
                    local h = max(1, cv * VH * 0.46)
                    bar:ClearAllPoints()
                    bar:SetPoint("BOTTOM", stage, "BOTTOMLEFT", cxp, VH / 2)
                    bar:SetSize(bw * 1.25, h)
                    Grad(bar, 0.9, 0.15, 0.02, 1, 1, 0.55 + 0.45 * cv, 0.1, 1)
                    local m = fam.mirror[i]
                    m:ClearAllPoints()
                    m:SetPoint("TOP", stage, "BOTTOMLEFT", cxp, VH / 2)
                    m:SetSize(bw * 1.25, h * 0.8)
                    Grad(m, 1, 0.75, 0.2, 0.05, 0.9, 0.2, 0.02, 0.55)
                end
            end
            UpdateWash(fam.wash, preset == 3 and 0.04 or 0.6, A.kick * (preset == 3 and 0.3 or 0.12))
            return
        end
        -- waves: each trace = a wide soft glow pass + a sharp core pass
        local lines = fam.lines
        local passes = preset == 2 and 4 or 2
        for pass = 1, passes do
            local wv = (pass > 2) and 2 or 1
            local core = (pass % 2 == 0)
            local thick, r, g, b, a, amp, seed, speed
            if preset == 2 then          -- Ocean Mist: two sea-blue swells wrapped in mist
                seed = wv * 1.9
                amp = VH * (0.20 + wv * 0.06)
                r, g, b = HSV(0.52 + wv * 0.06 + sin(t * 0.13) * 0.04, core and 0.55 or 0.8, 1)
                thick = core and VH * 0.010 * (1 + A.b[4]) or VH * (0.10 + 0.06 * A.b[2])
                a = core and 0.95 or 0.5
                speed = 0.6
            else                         -- Scope: a sharp green trace + its glow
                seed = 0.3
                amp = VH * 0.36
                r, g, b = 0.25, 1, 0.35
                thick = core and VH * 0.008 or VH * 0.06
                a = core and 1 or 0.55
                speed = 1.6
            end
            local prevX, prevY
            for i = 0, NWAVE do
                local x = i / NWAVE
                local y = VH / 2 + Wave(x, t * speed, seed) * amp
                local X = x * VW
                if i > 0 then
                    local l = lines[(pass - 1) * NWAVE + i]
                    if l then
                        Seg(l, prevX, prevY, X, y, thick)
                        l:SetVertexColor(r, g, b, a)
                    end
                end
                prevX, prevY = X, y
            end
        end
        UpdateWash(fam.wash, preset == 2 and 0.55 or 0.33, A.kick * 0.12)
    end,
}

local VIS = {
    { name = "Alchemy", presets = { "Random" }, impl = ALCHEMY },
    { name = "Battery", presets = {}, impl = LayerFamily(BATTERY) },
    { name = "Bars and Waves", presets = { "Bars", "Ocean Mist", "Fire Storm", "Scope" }, impl = BARS },
    { name = "Ambience", presets = {}, impl = LayerFamily(AMBIENCE) },
    { name = "Musical Colors", presets = {}, impl = LayerFamily(MUSICAL) },
}
for _, p in ipairs(BATTERY) do tinsert(VIS[2].presets, p.name) end
for _, p in ipairs(AMBIENCE) do tinsert(VIS[4].presets, p.name) end
for _, p in ipairs(MUSICAL) do tinsert(VIS[5].presets, p.name) end

local fams = {}
local visAcc = 0
local visLabel                    -- strip label (set by the UI)

local function VisName()
    local st = S()
    local v = VIS[st.vis] or VIS[1]
    return v.name .. " : " .. (v.presets[st.preset] or v.presets[1])
end

local function VisFrame()
    if not (canvas and stage) then return end
    local st = S()
    if not VIS[st.vis] then st.vis = 1 end
    if not VIS[st.vis].presets[st.preset] then st.preset = 1 end
    local fam = fams[st.vis]
    if not fam then
        fam = { frame = NewFamilyFrame() }
        local ok = Safe(VIS[st.vis].impl.build, fam)
        if not ok then fam.broken = true end
        fams[st.vis] = fam
    end
    for i, f in pairs(fams) do
        if i == st.vis then f.frame:Show() else f.frame:Hide() end
    end
    return fam
end

function WMP:SetVis(vis, preset)
    local st = S()
    st.vis = Clamp(vis or 1, 1, #VIS)
    st.preset = Clamp(preset or 1, 1, #VIS[st.vis].presets)
    VisFrame()
    if visLabel then visLabel:SetText(VisName()) end
end

function WMP:StepVis(dir)
    local st = S()
    local v, p = st.vis, st.preset + dir
    if p > #VIS[v].presets then
        v = v % #VIS + 1
        p = 1
    elseif p < 1 then
        v = (v - 2) % #VIS + 1
        p = #VIS[v].presets
    end
    WMP:SetVis(v, p)
end

local function VisOnUpdate(_, elapsed)
    visAcc = visAcc + (elapsed or 0)
    if visAcc < 0.022 then return end              -- ~40 fps is plenty for the tube
    local dt = min(visAcc, 0.1)
    visAcc = 0
    if ns.power == false or ns.standby then return end
    A:Update(dt)
    local w, h = stage:GetWidth(), stage:GetHeight()
    if w and h and w > 1 and h > 1 then VW, VH = w, h end
    local st = S()
    local fam = VisFrame()
    if fam and not fam.broken then
        local ok, err = pcall(VIS[st.vis].impl.update, fam, dt, st.preset)
        if not ok then
            fam.broken = true                       -- report once, don't spam 40 errors a second
            Report(err)
        end
    end
    if WMP.OnVisFrame then WMP.OnVisFrame(dt) end
end

---------------------------------------------------------------------------------------------------
-- XP-style popup menu (own: white box, blue highlight, Tahoma)
---------------------------------------------------------------------------------------------------
local menu, catcher
local fullscreen = false

local function CloseMenu()
    if menu then menu:Hide() end
    if catcher then catcher:Hide() end
end

local function MenuRow(i)
    local r = menu.rows[i]
    if r then return r end
    r = CreateFrame("Button", nil, menu)
    r:RegisterForClicks("LeftButtonUp")
    r.hl = Rect(r, "BACKGROUND", 0, C.sel)
    r.hl:SetAllPoints(r)
    r.hl:Hide()
    r.check = Text(r, 11, "bold", C.text, "CENTER")
    r.text = Text(r, 11, nil, C.text, "LEFT")
    r.sep = Rect(r, "ARTWORK", 0, { 0.67, 0.67, 0.67 })
    r:SetScript("OnEnter", function(self)
        if self.item and not self.item.disabled and not self.item.sep then
            self.hl:Show()
            self.text:SetTextColor(1, 1, 1, 1)
            self.check:SetTextColor(1, 1, 1, 1)
        end
    end)
    r:SetScript("OnLeave", function(self)
        self.hl:Hide()
        local d = self.item and self.item.disabled
        local c = d and (self.item.header and C.text or { 0.55, 0.55, 0.55 }) or C.text
        self.text:SetTextColor(c[1], c[2], c[3], 1)
        self.check:SetTextColor(0, 0, 0, 1)
    end)
    r:SetScript("OnClick", function(self)
        local it = self.item
        if not it or it.disabled or it.sep then return end
        CloseMenu()
        Safe(it.func)
    end)
    menu.rows[i] = r
    return r
end

-- items: { text=, func=, checked=, disabled=, header=, sep= }
local function OpenMenu(items, x, y)
    if not ns.root then return end
    if not menu then
        catcher = CreateFrame("Button", nil, ns.root)
        catcher:SetAllPoints(ns.root)
        catcher:RegisterForClicks("LeftButtonUp", "RightButtonUp")
        catcher:SetScript("OnClick", CloseMenu)
        catcher:Hide()
        menu = CreateFrame("Frame", nil, ns.root)
        menu:SetFrameStrata("TOOLTIP")
        menu:EnableMouse(true)
        menu.bg = Rect(menu, "BACKGROUND", 0, { 1, 1, 1 })
        menu.bg:SetAllPoints(menu)
        menu.edge = {}
        for i = 1, 4 do menu.edge[i] = Rect(menu, "BORDER", 0, { 0.67, 0.67, 0.67 }) end
        menu.rows = {}
        menu:Hide()
        if ns.WM and ns.WM.RegisterShellFrame then
            pcall(ns.WM.RegisterShellFrame, ns.WM, menu)
            pcall(ns.WM.RegisterShellFrame, ns.WM, catcher)
        end
    end
    UpdateK()
    local lvl = fullscreen and LEVEL_FS_MENU or LEVEL_MENU
    catcher:SetFrameStrata("TOOLTIP")
    catcher:SetFrameLevel(lvl - 1)
    menu:SetFrameLevel(lvl)
    local rowH, sepH, wMax = 18, 7, 120
    local hTot = 0
    for i, it in ipairs(items) do
        local r = MenuRow(i)
        r.item = it
        r:SetFrameLevel(lvl + 1)
        r:Show()
        SetFont(r.text, 11, it.header and "bold" or nil)
        SetFont(r.check, 11, "bold")
        r.text:SetText(it.text or "")
        r.check:SetText(it.checked and "\226\128\162" or "")      -- bullet
        local c = it.disabled and not it.header and { 0.55, 0.55, 0.55 } or C.text
        r.text:SetTextColor(c[1], c[2], c[3], 1)
        r.check:SetTextColor(0, 0, 0, 1)
        r.hl:Hide()
        r.sep:SetShown(it.sep and true or false)
        r.text:SetShown(not it.sep)
        local tw = (r.text:GetStringWidth() or 0) / k + (it.indent and 12 or 0)
        if tw + 46 > wMax then wMax = tw + 46 end
        hTot = hTot + (it.sep and sepH or rowH)
    end
    for i = #items + 1, #menu.rows do menu.rows[i]:Hide() end
    local y0 = 3
    for i, it in ipairs(items) do
        local r = menu.rows[i]
        local h = it.sep and sepH or rowH
        r:ClearAllPoints()
        r:SetPoint("TOPLEFT", menu, "TOPLEFT", 3 * k, -y0 * k)
        r:SetSize((wMax - 6) * k, h * k)
        r.check:ClearAllPoints()
        r.check:SetPoint("LEFT", r, "LEFT", 4 * k, 0)
        r.check:SetSize(14 * k, h * k)
        r.text:ClearAllPoints()
        r.text:SetPoint("LEFT", r, "LEFT", (22 + (it.indent and 12 or 0)) * k, 0)
        r.sep:ClearAllPoints()
        r.sep:SetPoint("LEFT", r, "LEFT", 22 * k, 0)
        r.sep:SetPoint("RIGHT", r, "RIGHT", -2 * k, 0)
        r.sep:SetHeight(max(1, k * 0.8))
        y0 = y0 + h
    end
    local W, H = wMax * k, (hTot + 6) * k
    menu:SetSize(W, H)
    local e, one = menu.edge, max(1, k * 0.8)
    e[1]:ClearAllPoints(); e[1]:SetPoint("TOPLEFT"); e[1]:SetPoint("TOPRIGHT"); e[1]:SetHeight(one)
    e[2]:ClearAllPoints(); e[2]:SetPoint("BOTTOMLEFT"); e[2]:SetPoint("BOTTOMRIGHT"); e[2]:SetHeight(one)
    e[3]:ClearAllPoints(); e[3]:SetPoint("TOPLEFT"); e[3]:SetPoint("BOTTOMLEFT"); e[3]:SetWidth(one)
    e[4]:ClearAllPoints(); e[4]:SetPoint("TOPRIGHT"); e[4]:SetPoint("BOTTOMRIGHT"); e[4]:SetWidth(one)
    -- position: at the cursor (or the given point), kept on the screen
    local rw, rh = ns.root:GetWidth() or 1000, ns.root:GetHeight() or 768
    if not x and GetCursorPosition then
        local cx, cy = GetCursorPosition()
        local s = ns.root:GetEffectiveScale() or 1
        if cx and cy then x, y = cx / s, cy / s end
    end
    x, y = x or rw / 2, y or rh / 2
    if x + W > rw then x = rw - W end
    if y - H < 0 then y = H end
    menu:ClearAllPoints()
    menu:SetPoint("TOPLEFT", ns.root, "BOTTOMLEFT", x, y)
    catcher:Show()
    menu:Show()
end

local function VisMenuItems()
    local st = S()
    local items = {}
    for vi, v in ipairs(VIS) do
        items[#items + 1] = { text = v.name, header = true, disabled = true }
        for pi_, p in ipairs(v.presets) do
            items[#items + 1] = { text = p, indent = true, checked = (st.vis == vi and st.preset == pi_),
                                  func = function() WMP:SetVis(vi, pi_) end }
        end
    end
    items[#items + 1] = { sep = true, disabled = true }
    items[#items + 1] = { text = fullscreen and "Exit Full Screen" or "Full Screen", func = function() WMP:ToggleFullscreen() end }
    return items
end

---------------------------------------------------------------------------------------------------
-- buttons, sliders, list view
---------------------------------------------------------------------------------------------------
local function GlassButton(parent, cell, glyph, tip, onClick)
    local b = CreateFrame("Button", nil, parent)
    b:RegisterForClicks("LeftButtonUp")
    b.bg = b:CreateTexture(nil, "ARTWORK")
    Cell(b.bg, cell)
    b.bg:SetAllPoints(b)
    b.hl = b:CreateTexture(nil, "HIGHLIGHT")
    Cell(b.hl, cell)
    b.hl:SetAllPoints(b)
    b.hl:SetBlendMode("ADD")
    b.hl:SetAlpha(0.35)
    if glyph then
        b.glyph = b:CreateTexture(nil, "OVERLAY")
        Cell(b.glyph, glyph)
        b.glyph:SetPoint("CENTER", b, "CENTER", 0, 0)
    end
    b:SetScript("OnMouseDown", function(self)
        self.bg:SetVertexColor(0.72, 0.76, 0.86)
        if self.glyph then self.glyph:SetPoint("CENTER", self, "CENTER", 0.6 * k, -0.6 * k) end
    end)
    b:SetScript("OnMouseUp", function(self)
        self.bg:SetVertexColor(1, 1, 1)
        if self.glyph then self.glyph:SetPoint("CENTER", self, "CENTER", 0, 0) end
    end)
    b:SetScript("OnClick", function(self, button) Safe(onClick, self, button) end)
    SetTip(b, tip)
    return b
end

local function SizeButton(b, size, glyphSize)
    b:SetSize(size * k, size * k)
    if b.glyph then b.glyph:SetSize((glyphSize or 20) * k, (glyphSize or 20) * k) end
end

local function SetToggled(b, on)
    if b.glyph then
        if on then b.glyph:SetVertexColor(0.45, 0.95, 1) else b.glyph:SetVertexColor(1, 1, 1) end
    end
    b.on = on
end

-- horizontal slider: track + fill + thumb; onChange(v 0..1) while dragging
local function Slider(parent, thumbCell, onChange)
    local s = CreateFrame("Frame", nil, parent)
    s:EnableMouse(true)
    s.track = Rect(s, "ARTWORK", 0, { 0.02, 0.06, 0.18 })
    s.trackHi = Rect(s, "ARTWORK", 1, { 0.35, 0.48, 0.75 }, 0.6)
    s.fill = Rect(s, "ARTWORK", 2, { 0.25, 0.62, 1 })
    s.thumb = s:CreateTexture(nil, "OVERLAY")
    Cell(s.thumb, thumbCell)
    s.value = 0
    function s:SetValue(v)
        self.value = Clamp(v or 0, 0, 1)
        self:LayoutParts()
    end
    function s:LayoutParts()
        local w, h = self:GetWidth() or 0, self:GetHeight() or 0
        local th = max(1, 3 * k)
        self.track:ClearAllPoints()
        self.track:SetPoint("LEFT", self, "LEFT", 0, 0)
        self.track:SetSize(max(1, w), th)
        self.trackHi:ClearAllPoints()
        self.trackHi:SetPoint("TOPLEFT", self.track, "BOTTOMLEFT", 0, 0)
        self.trackHi:SetSize(max(1, w), max(1, k * 0.8))
        self.fill:ClearAllPoints()
        self.fill:SetPoint("LEFT", self, "LEFT", 0, 0)
        self.fill:SetSize(max(0.01, w * self.value), th)
        local ts = 14 * k
        self.thumb:SetSize(ts, ts)
        self.thumb:ClearAllPoints()
        self.thumb:SetPoint("CENTER", self, "LEFT", w * self.value, 0)
    end
    local function fromCursor(self)
        local x = CursorX(self)
        local w = self:GetWidth() or 0
        if x and w > 0 then
            self:SetValue(x / w)
            Safe(onChange, self.value, self)
        end
    end
    local function drag(self) fromCursor(self) end
    s:SetScript("OnMouseDown", function(self)
        fromCursor(self)
        self:SetScript("OnUpdate", drag)          -- follow the mouse only while the button is down
    end)
    s:SetScript("OnMouseUp", function(self) self:SetScript("OnUpdate", nil) end)
    s:SetScript("OnHide", function(self) self:SetScript("OnUpdate", nil) end)
    return s
end

-- virtual list view: cfg = { rowH, cols = { {w = px|nil(flex), justify} }, count = fn,
--   cell = fn(i, col) -> text, style = fn(i) -> "playing"|nil, onDouble = fn(i), onClick = fn(i, btn),
--   dark = bool }
local function ListView(parent, cfg)
    local L = CreateFrame("Frame", nil, parent)
    L:SetClipsChildren(true)
    L:EnableMouseWheel(true)
    L.cfg, L.rows, L.offset, L.sel = cfg, {}, 0, nil
    L.sbTrack = Rect(L, "ARTWORK", 0, { 0.86, 0.9, 0.97 })
    L.sbThumb = Rect(L, "ARTWORK", 1, { 0.55, 0.68, 0.9 })
    function L:Visible()
        return max(1, floor(((self:GetHeight() or 0) / k) / cfg.rowH))
    end
    function L:Scroll(d)
        local n = cfg.count() or 0
        self.offset = Clamp(self.offset + d, 0, max(0, n - self:Visible()))
        self:Refresh()
    end
    function L:EnsureVisible(i)
        local vis = self:Visible()
        if i <= self.offset then self.offset = i - 1
        elseif i > self.offset + vis then self.offset = i - vis end
        self:Scroll(0)
    end
    L:SetScript("OnMouseWheel", function(self, delta) self:Scroll(-(delta or 0) * 3) end)
    local function Row(i)
        local r = L.rows[i]
        if r then return r end
        r = CreateFrame("Button", nil, L)
        r:RegisterForClicks("LeftButtonUp", "RightButtonUp")
        r.bg = Rect(r, "BACKGROUND", 0, C.sel)
        r.bg:SetAllPoints(r)
        r.bg:Hide()
        r.hov = Rect(r, "BACKGROUND", 1, C.hover)
        r.hov:SetAllPoints(r)
        r.hov:Hide()
        r.cols = {}
        for c, col in ipairs(cfg.cols) do r.cols[c] = Text(r, 11, nil, C.text, col.justify or "LEFT") end
        r:SetScript("OnEnter", function(self) if not self.selected then self.hov:Show() end end)
        r:SetScript("OnLeave", function(self) self.hov:Hide() end)
        r:SetScript("OnClick", function(self, button)
            if not self.index then return end
            L.sel = self.index
            L:Refresh()
            if cfg.onClick then Safe(cfg.onClick, self.index, button, self) end
        end)
        r:SetScript("OnDoubleClick", function(self)
            if self.index and cfg.onDouble then Safe(cfg.onDouble, self.index) end
        end)
        L.rows[i] = r
        return r
    end
    function L:Layout()
        local w = (self:GetWidth() or 0)
        local h = (self:GetHeight() or 0)
        local n = (cfg.count() or 0)
        local vis = max(1, floor(h / k / cfg.rowH))
        local need = vis + 1
        local sbw = (n > vis) and 10 or 0
        self.hasSB = sbw > 0
        local rowW = w - sbw * k
        for i = 1, need do
            local r = Row(i)
            r:ClearAllPoints()
            r:SetPoint("TOPLEFT", self, "TOPLEFT", 0, -(i - 1) * cfg.rowH * k)
            r:SetSize(max(1, rowW), cfg.rowH * k)
            -- columns: fixed widths from the right, the flexible one takes the rest
            local fixed = 0
            for _, col in ipairs(cfg.cols) do fixed = fixed + (col.w or 0) end
            local x = 4
            for c, col in ipairs(cfg.cols) do
                local cw = col.w or max(10, rowW / k - fixed - 8)
                local fs = r.cols[c]
                fs:ClearAllPoints()
                fs:SetPoint("LEFT", r, "LEFT", x * k, 0)
                fs:SetWidth(max(1, (cw - 6) * k))
                fs:SetHeight(cfg.rowH * k)
                x = x + cw
            end
        end
        for i = need + 1, #self.rows do self.rows[i]:Hide() end
        self.need = need
        self.sbTrack:SetShown(sbw > 0)
        self.sbThumb:SetShown(sbw > 0)
        if sbw > 0 then
            self.sbTrack:ClearAllPoints()
            self.sbTrack:SetPoint("TOPRIGHT", self, "TOPRIGHT", 0, 0)
            self.sbTrack:SetPoint("BOTTOMRIGHT", self, "BOTTOMRIGHT", 0, 0)
            self.sbTrack:SetWidth(sbw * k)
        end
        self:Scroll(0)
    end
    function L:Refresh()
        local n = cfg.count() or 0
        if self.need and ((n > self:Visible()) ~= (self.hasSB or false)) then
            return self:Layout()                 -- the list grew / shrank past one page
        end
        local need = self.need or 0
        for i = 1, need do
            local r = Row(i)
            local idx = self.offset + i
            if idx <= n then
                r.index = idx
                r:Show()
                local style = cfg.style and cfg.style(idx)
                local selected = (self.sel == idx)
                r.selected = selected
                r.bg:SetShown(selected)
                if selected then r.hov:Hide() end
                for c, fs in ipairs(r.cols) do
                    local bold = (style == "playing") or (style == "header")
                    SetFont(fs, 11, bold and "bold" or nil)
                    local col = selected and { 1, 1, 1 } or (style == "playing" and C.play) or
                        (style == "dim" and C.dim) or C.text
                    fs:SetTextColor(col[1], col[2], col[3], 1)
                    fs:SetText(cfg.cell(idx, c) or "")
                end
            else
                r.index = nil
                r:Hide()
            end
        end
        if self.sbThumb:IsShown() then
            local vis = self:Visible()
            local h = self:GetHeight() or 0
            local th = max(12 * k, h * vis / max(1, n))
            local y = (h - th) * (self.offset / max(1, n - vis))
            self.sbThumb:ClearAllPoints()
            self.sbThumb:SetPoint("TOPRIGHT", self, "TOPRIGHT", -1 * k, -y)
            self.sbThumb:SetSize(8 * k, th)
        end
    end
    return L
end

---------------------------------------------------------------------------------------------------
-- the window
---------------------------------------------------------------------------------------------------
local win
local ui = {}
local page = "now"
local TABS = {
    { id = "now", text = "Now Playing", arrow = true },
    { id = "lib", text = "Library", arrow = true },
    { id = "rip", text = "Rip", arrow = true },
    { id = "burn", text = "Burn", arrow = true },
    { id = "sync", text = "Sync", arrow = true },
    { id = "guide", text = "Guide" },
}
local NA = {
    rip = { "Rip", "Insert an audio CD into drive D: to copy (rip) its songs to your library.",
            "Drive D: is busy: \"World of Warcraft - Disc 4 of 4\" is still in it." },
    burn = { "Burn", "No CD burner was found. Burn List is empty.",
             "Drag items from the Library here to make an audio CD. (Have you tried Nero?)" },
    sync = { "Sync", "No portable device is connected.",
             "Connect your MP3 player to sync. A Hearthstone is not a supported device." },
    guide = { "Media Guide", "WindowsMedia.com cannot be reached.",
              "Azeroth has no Internet connection. Try again after the next patch." },
}

local LibView = { items = {}, filter = nil, sortKey = nil, tree = {} }

local function TrackAt(list, i) return list and list[i] end

local function TotalTime(list)
    local s, unknown = 0, false
    for _, t in ipairs(list or {}) do
        if t.length then s = s + t.length else unknown = true end
    end
    return MMSS(s) .. (unknown and "+" or "")
end

-- library tree rows: { text, indent, header, filter = {field, value} | list = id }
local function BuildTree()
    Lib:Build()
    local tree = {}
    tree[#tree + 1] = { text = "All Music", list = "all" }
    local function group(label, field)
        tree[#tree + 1] = { text = label, header = true }
        local seen, vals = {}, {}
        for _, t in ipairs(Lib.all) do
            local v = t[field]
            if v and not seen[v] then seen[v] = true vals[#vals + 1] = v end
        end
        tsort(vals)
        for _, v in ipairs(vals) do tree[#tree + 1] = { text = v, indent = 1, filter = { field, v } } end
    end
    group("Artist", "artist")
    group("Album", "album")
    group("Genre", "genre")
    tree[#tree + 1] = { text = "My Playlists", header = true }
    tree[#tree + 1] = { text = "WoW Soundtrack", indent = 1, list = "soundtrack" }
    tree[#tree + 1] = { text = "My Music", indent = 1, list = "music" }
    LibView.tree = tree
end

local function ApplyLibFilter(node)
    Lib:Build()
    local items = {}
    if node and node.filter then
        for _, t in ipairs(Lib.all) do
            if t[node.filter[1]] == node.filter[2] then items[#items + 1] = t end
        end
    else
        local src = Lib:List(node and node.list or "all").items
        for i, t in ipairs(src) do items[i] = t end
    end
    local key = LibView.sortKey
    if key then
        tsort(items, function(a, b)
            local x, y = a[key], b[key]
            if key == "length" then return (x or 0) < (y or 0) end
            return tostring(x):lower() < tostring(y):lower()
        end)
    end
    LibView.items = items
    LibView.node = node
    LibView.title = node and node.text or "All Music"
end

function WMP:Refresh() if Refresh then Refresh() end end

local function SetPage(id)
    page = id
    CloseMenu()
    if not ui.tabs then return end
    for _, tb in ipairs(ui.tabs) do
        local on = tb.id == id
        for _, p in ipairs(tb.pill) do p:SetShown(on) end
        SetFont(tb.text, 11, on and "bold" or nil)
        tb.text:SetText(tb.label)
    end
    ui.now:SetShown(id == "now")
    ui.lib:SetShown(id == "lib")
    ui.na:SetShown(NA[id] ~= nil)
    if NA[id] then
        local d = NA[id]
        ui.na.title:SetText(d[1])
        ui.na.line1:SetText(d[2])
        ui.na.line2:SetText(d[3])
    end
    if id == "lib" then
        if not LibView.node then BuildTree() ApplyLibFilter(LibView.tree[1]) end
        ui.tree:Layout()
        ui.table:Layout()
    end
    if WMP.Layout then WMP:Layout() end
end

local function BuildUI(content)
    UpdateK()
    Lib:Build()
    local st = S()
    if not cur.list then
        WMP:SetList(st.list)
        cur.idx = Clamp(st.index or 1, 1, max(1, #cur.list))
        cur.track = cur.list[cur.idx]
    end

    ui.root = content
    ui.bg = Rect(content, "BACKGROUND", 0, C.navy)
    ui.bg:SetAllPoints(content)

    -- feature taskbar
    local tabs = CreateFrame("Frame", nil, content)
    ui.tabbar = tabs
    tabs.bg = tabs:CreateTexture(nil, "BACKGROUND")
    tabs.bg:SetTexture(MEDIA .. "wmp_tabbar")
    tabs.bg:SetTexCoord(0, 1, 0, 1)
    tabs.bg:SetAllPoints(tabs)
    tabs.line = Rect(tabs, "BORDER", 0, { 0.02, 0.08, 0.25 })
    ui.tabs = {}
    for i, d in ipairs(TABS) do
        local b = CreateFrame("Button", nil, tabs)
        b:RegisterForClicks("LeftButtonUp")
        b.id, b.label = d.id, d.text
        b.pill = {}
        for j = 1, 3 do
            local p = b:CreateTexture(nil, "BACKGROUND", nil, 1)
            b.pill[j] = p
        end
        Cell(b.pill[1], "pill", 0, 24)
        Cell(b.pill[2], "pill", 24, 104)
        Cell(b.pill[3], "pill", 104, 128)
        b.hov = {}
        for j = 1, 3 do
            local p = b:CreateTexture(nil, "BACKGROUND", nil, 2)
            p:SetBlendMode("ADD")
            p:SetAlpha(0.25)
            p:Hide()
            b.hov[j] = p
        end
        Cell(b.hov[1], "pill", 0, 24)
        Cell(b.hov[2], "pill", 24, 104)
        Cell(b.hov[3], "pill", 104, 128)
        b.text = Text(b, 11, nil, { 1, 1, 1 }, "LEFT")
        if d.arrow then
            b.arrow = b:CreateTexture(nil, "OVERLAY")
            Cell(b.arrow, "down")
        end
        b:SetScript("OnEnter", function(self)
            if page ~= self.id then for _, p in ipairs(self.hov) do p:Show() end end
        end)
        b:SetScript("OnLeave", function(self) for _, p in ipairs(self.hov) do p:Hide() end end)
        b:SetScript("OnClick", function(self)
            for _, p in ipairs(self.hov) do p:Hide() end
            SetPage(self.id)
        end)
        ui.tabs[i] = b
    end
    tabs.logo = tabs:CreateTexture(nil, "ARTWORK")
    Cell(tabs.logo, "wmp32")
    tabs.brand = Text(tabs, 13, "title", { 1, 1, 1 }, "RIGHT")
    tabs.brand:SetText("Windows Media Player")
    tabs.brand:SetAlpha(0.92)

    -------------------------------------------------------------------------------- Now Playing
    local now = CreateFrame("Frame", nil, content)
    ui.now = now
    -- visualization canvas (clips) -> stage (family frames)
    local vis = CreateFrame("Frame", nil, now)
    ui.visHolder = vis
    vis.bg = Rect(vis, "BACKGROUND", 0, { 0, 0, 0 })
    vis.bg:SetAllPoints(vis)
    vis.edge = Rect(vis, "BACKGROUND", 1, { 0.03, 0.08, 0.2 })
    canvas = CreateFrame("Button", nil, vis)
    canvas:SetAllPoints(vis)
    canvas:SetClipsChildren(true)
    canvas:RegisterForClicks("LeftButtonUp", "RightButtonUp")
    canvas.black = Rect(canvas, "BACKGROUND", 0, { 0, 0, 0 })
    canvas.black:SetAllPoints(canvas)
    stage = CreateFrame("Frame", nil, canvas)
    stage:SetAllPoints(canvas)
    canvas:SetScript("OnUpdate", VisOnUpdate)
    canvas:SetScript("OnClick", function(_, button)
        if button == "RightButton" then OpenMenu(VisMenuItems()) end
    end)
    canvas:SetScript("OnDoubleClick", function(_, button)
        if button ~= "RightButton" then WMP:ToggleFullscreen() end
    end)
    -- track info overlay (fades after a few seconds, like WMP's info center)
    local info = CreateFrame("Frame", nil, canvas)
    ui.info = info
    info:SetAllPoints(canvas)
    info.title = Text(info, 15, "bold", { 1, 1, 1 }, "LEFT")
    info.artist = Text(info, 12, nil, { 0.75, 0.88, 1 }, "LEFT")
    info.album = Text(info, 11, nil, { 0.6, 0.7, 0.9 }, "LEFT")
    info.title:SetShadowOffset(1, -1)
    info.title:SetShadowColor(0, 0, 0, 1)
    info:SetAlpha(0)
    info.until_ = 0
    -- strip under the picture: [<][>] Battery : event horizon
    local strip = CreateFrame("Frame", nil, now)
    ui.strip = strip
    strip.bg = Rect(strip, "BACKGROUND", 0, C.stripT)
    strip.bg:SetAllPoints(strip)
    strip.prev = GlassButton(strip, "btn", "visprev", "Previous visualization", function() WMP:StepVis(-1) end)
    strip.next = GlassButton(strip, "btn", "visnext", "Next visualization", function() WMP:StepVis(1) end)
    strip.label = CreateFrame("Button", nil, strip)
    strip.label:RegisterForClicks("LeftButtonUp", "RightButtonUp")
    strip.label.text = Text(strip.label, 11, nil, { 0.85, 0.92, 1 }, "LEFT")
    strip.label:SetScript("OnClick", function() OpenMenu(VisMenuItems()) end)
    visLabel = strip.label.text
    strip.full = GlassButton(strip, "btn", "full", "View full screen", function() WMP:ToggleFullscreen() end)

    -- list pane
    local pane = CreateFrame("Frame", nil, now)
    ui.pane = pane
    pane.bg = Rect(pane, "BACKGROUND", 0, C.pane)
    pane.bg:SetAllPoints(pane)
    pane.edge = {}
    for i = 1, 4 do pane.edge[i] = Rect(pane, "BORDER", 0, C.paneLn) end
    pane.head = CreateFrame("Button", nil, pane)
    pane.head:RegisterForClicks("LeftButtonUp")
    pane.head.bg = pane.head:CreateTexture(nil, "BACKGROUND")
    pane.head.bg:SetTexture(MEDIA .. "wmp_header")
    pane.head.bg:SetAllPoints(pane.head)
    pane.head.text = Text(pane.head, 11, "bold", { 0.05, 0.15, 0.4 }, "LEFT")
    pane.head.arrow = pane.head:CreateTexture(nil, "OVERLAY")
    Cell(pane.head.arrow, "down")
    pane.head.arrow:SetVertexColor(0.1, 0.2, 0.5)
    pane.head:SetScript("OnClick", function()
        local items = {}
        for _, id in ipairs({ "soundtrack", "music", "all" }) do
            local l = Lib:List(id)
            items[#items + 1] = { text = l.name .. "  (" .. #l.items .. ")", checked = cur.listId == id,
                                  func = function()
                                      WMP:SetList(id)
                                      cur.idx = 0
                                      if ui.list then ui.list.offset = 0 ui.list:Layout() end
                                      Refresh()
                                  end }
        end
        items[#items + 1] = { sep = true, disabled = true }
        items[#items + 1] = { text = "Shuffle", checked = S().shuffle, func = function() S().shuffle = not S().shuffle Refresh() end }
        items[#items + 1] = { text = "Repeat", checked = S().loop, func = function() S().loop = not S().loop Refresh() end }
        local l, b = pane.head:GetLeft(), pane.head:GetBottom()
        if l and b then OpenMenu(items, l, b) else OpenMenu(items) end
    end)
    pane.art = pane:CreateTexture(nil, "ARTWORK")
    pane.artEdge = Rect(pane, "BORDER", 1, { 0.55, 0.65, 0.85 })
    pane.title = Text(pane, 11, "bold", C.text, "LEFT")
    pane.artist = Text(pane, 11, nil, C.dim, "LEFT")
    pane.album = Text(pane, 11, nil, C.dim, "LEFT")
    pane.sep = Rect(pane, "BORDER", 2, C.paneLn, 0.6)
    ui.list = ListView(pane, {
        rowH = ROW_H,
        cols = { { justify = "LEFT" }, { w = 40, justify = "RIGHT" } },
        count = function() return cur.list and #cur.list or 0 end,
        cell = function(i, c)
            local t = TrackAt(cur.list, i)
            if not t then return "" end
            if c == 1 then return t.title end
            return t.length and MMSS(t.length) or ""
        end,
        style = function(i) return (i == cur.idx and cur.playing) and "playing" or nil end,
        onDouble = function(i) WMP:PlayIndex(i) end,
    })
    pane.foot = Rect(pane, "BORDER", 3, { 0.88, 0.92, 0.98 })
    pane.total = Text(pane, 11, nil, C.dim, "RIGHT")

    -------------------------------------------------------------------------------- Library
    local lib = CreateFrame("Frame", nil, content)
    ui.lib = lib
    lib:Hide()
    lib.treeBg = Rect(lib, "BACKGROUND", 0, C.pane)
    lib.tableBg = Rect(lib, "BACKGROUND", 0, { 1, 1, 1 })
    lib.split = Rect(lib, "BORDER", 0, C.paneLn)
    lib.head = CreateFrame("Frame", nil, lib)
    lib.head.bg = lib.head:CreateTexture(nil, "BACKGROUND")
    lib.head.bg:SetTexture(MEDIA .. "wmp_header")
    lib.head.bg:SetAllPoints(lib.head)
    lib.heading = Text(lib, 13, "bold", { 1, 1, 1 }, "LEFT")
    lib.cols = {}
    local COLS = { { "Title", "title" }, { "Artist", "artist", 130 }, { "Album", "album", 150 }, { "Length", "length", 50 } }
    for i, d in ipairs(COLS) do
        local b = CreateFrame("Button", nil, lib.head)
        b:RegisterForClicks("LeftButtonUp")
        b.text = Text(b, 11, nil, { 0.05, 0.12, 0.35 }, "LEFT")
        b.text:SetText(d[1])
        b.sep = Rect(b, "BORDER", 0, { 0.6, 0.68, 0.82 })
        b.key, b.w = d[2], d[3]
        b:SetScript("OnClick", function(self)
            LibView.sortKey = (LibView.sortKey ~= self.key) and self.key or nil
            ApplyLibFilter(LibView.node)
            WMP:Layout()
        end)
        lib.cols[i] = b
    end
    ui.tree = ListView(lib, {
        rowH = ROW_H,
        cols = { {} },
        count = function() return #LibView.tree end,
        cell = function(i)
            local n = LibView.tree[i]
            if not n then return "" end
            return (n.indent and "      " or "") .. n.text
        end,
        style = function(i) local n = LibView.tree[i] return n and n.header and "header" or nil end,
        onClick = function(i)
            local n = LibView.tree[i]
            if n and not n.header then
                ApplyLibFilter(n)
                ui.table.offset, ui.table.sel = 0, nil
                ui.table:Layout()
                Refresh()
            end
        end,
    })
    ui.table = ListView(lib, {
        rowH = ROW_H,
        cols = { { justify = "LEFT" }, { w = 130 }, { w = 150 }, { w = 50, justify = "RIGHT" } },
        count = function() return #LibView.items end,
        cell = function(i, c)
            local t = LibView.items[i]
            if not t then return "" end
            if c == 1 then return t.title elseif c == 2 then return t.artist elseif c == 3 then return t.album end
            return t.length and MMSS(t.length) or ""
        end,
        style = function(i) return (cur.playing and LibView.items[i] == cur.track) and "playing" or nil end,
        onDouble = function(i)
            local items = {}
            for j, t in ipairs(LibView.items) do items[j] = t end
            WMP:SetList("view", items)
            WMP:PlayIndex(i)
        end,
    })
    lib.count = Text(lib, 11, nil, { 0.85, 0.92, 1 }, "RIGHT")

    -------------------------------------------------------------------------------- not available
    local na = CreateFrame("Frame", nil, content)
    ui.na = na
    na:Hide()
    na.bg = Rect(na, "BACKGROUND", 0, { 1, 1, 1 })
    na.bg:SetAllPoints(na)
    na.band = na:CreateTexture(nil, "BORDER")
    na.band:SetTexture(MEDIA .. "wmp_header")
    na.icon = na:CreateTexture(nil, "ARTWORK")
    Cell(na.icon, "wmp32")
    na.title = Text(na, 18, "title", { 0.05, 0.18, 0.5 }, "LEFT")
    na.line1 = Text(na, 11, "bold", C.text, "LEFT")
    na.line2 = Text(na, 11, nil, C.dim, "LEFT")
    na.line2:SetWordWrap(true)


    -------------------------------------------------------------------------------- transport
    local ctrl = CreateFrame("Frame", nil, content)
    ui.ctrl = ctrl
    ctrl.bg = ctrl:CreateTexture(nil, "BACKGROUND")
    ctrl.bg:SetTexture(MEDIA .. "wmp_ctrlbar")
    ctrl.bg:SetAllPoints(ctrl)
    ctrl.seek = CreateFrame("Frame", nil, ctrl)
    ctrl.seek:EnableMouse(true)
    ctrl.seek.track = Rect(ctrl.seek, "ARTWORK", 0, { 0.01, 0.04, 0.14 })
    ctrl.seek.hi = Rect(ctrl.seek, "ARTWORK", 1, { 0.4, 0.55, 0.85 }, 0.5)
    ctrl.seek.fill = Rect(ctrl.seek, "ARTWORK", 2, { 0.22, 0.62, 1 })
    ctrl.seek.glow = ctrl.seek:CreateTexture(nil, "ARTWORK", nil, 3)
    ctrl.seek.glow:SetTexture(MEDIA .. "wmp_vis_line")
    ctrl.seek.glow:SetBlendMode("ADD")
    ctrl.seek.glow:SetVertexColor(0.3, 0.7, 1, 0.7)
    ctrl.seek.thumb = ctrl.seek:CreateTexture(nil, "OVERLAY")
    Cell(ctrl.seek.thumb, "thumb")
    ctrl.seek:SetScript("OnMouseDown", function(self)
        local x = CursorX(self)
        local w = self:GetWidth() or 0
        if cur.playing and x and w > 0 and x / w < 0.04 then
            WMP:PlayIndex(cur.idx)            -- back to the start: the one "seek" a sound can do
        elseif StatusMsg then
            StatusMsg("Seeking is not available for this media", 3)
        end
    end)
    SetTip(ctrl.seek, "Seek")

    ctrl.status = Text(ctrl, 11, nil, { 0.85, 0.92, 1 }, "LEFT")
    ctrl.time = Text(ctrl, 13, "title", C.cyan, "LEFT")
    ctrl.shuffle = GlassButton(ctrl, "btn", "shuffle", "Turn shuffle on", function()
        local st = S()
        st.shuffle = not st.shuffle
        Refresh()
    end)
    ctrl.loop = GlassButton(ctrl, "btn", "loop", "Turn repeat on", function()
        local st = S()
        st.loop = not st.loop
        Refresh()
    end)
    ctrl.stop = GlassButton(ctrl, "btn", "stop", "Stop", function() WMP:Stop() end)
    ctrl.prev = GlassButton(ctrl, "btn", "prev", "Previous", function() WMP:Prev() end)
    ctrl.play = GlassButton(ctrl, "play", nil, "Play", function() WMP:TogglePlay() end)
    ctrl.next = GlassButton(ctrl, "btn", "next", "Next", function() WMP:Next(1) end)
    ctrl.mute = GlassButton(ctrl, "btn", "vol", "Mute", function() WMP:ToggleMute() end)
    ctrl.vol = Slider(ctrl, "vthumb", function(v) WMP:SetVolume(v) end)
    SetTip(ctrl.vol, "Volume")
    ctrl.full = GlassButton(ctrl, "btn", "full", "View full screen", function() WMP:ToggleFullscreen() end)
    ctrl.sep1 = Rect(ctrl, "BORDER", 0, { 0.02, 0.07, 0.2 }, 0.8)
    ctrl.sep2 = Rect(ctrl, "BORDER", 0, { 0.02, 0.07, 0.2 }, 0.8)

    SetPage(page)
end

local function Frame4(edges, owner, th)
    local t, b, l, r = edges[1], edges[2], edges[3], edges[4]
    t:ClearAllPoints(); t:SetPoint("TOPLEFT", owner); t:SetPoint("TOPRIGHT", owner); t:SetHeight(th)
    b:ClearAllPoints(); b:SetPoint("BOTTOMLEFT", owner); b:SetPoint("BOTTOMRIGHT", owner); b:SetHeight(th)
    l:ClearAllPoints(); l:SetPoint("TOPLEFT", owner); l:SetPoint("BOTTOMLEFT", owner); l:SetWidth(th)
    r:ClearAllPoints(); r:SetPoint("TOPRIGHT", owner); r:SetPoint("BOTTOMRIGHT", owner); r:SetWidth(th)
end

local function ClientSize()
    -- WM reports the client area in XP pixels (outer size minus caption / frame / menu bar)
    if win and win.GetClientSize then
        local ok, a, b = pcall(win.GetClientSize, win)
        if ok and type(a) == "number" and type(b) == "number" and a > 1 and b > 1 then return a, b end
    end
    local c = ui.root
    local w, h = c:GetWidth(), c:GetHeight()
    if not w or w < 2 or not h or h < 2 then return WIN_W - 8, WIN_H - 33 end
    return w / k, h / k
end

function WMP:Layout()
    if not ui.root then return end
    UpdateK()
    RefreshFonts()
    local cw, ch = ClientSize()
    local function P(f, point, rel, rp, x, y) f:ClearAllPoints() f:SetPoint(point, rel, rp, x * k, y * k) end

    -- tab bar
    local tabs = ui.tabbar
    P(tabs, "TOPLEFT", ui.root, "TOPLEFT", 0, 0)
    tabs:SetSize(cw * k, TAB_H * k)
    tabs.line:ClearAllPoints()
    tabs.line:SetPoint("BOTTOMLEFT", tabs, "BOTTOMLEFT", 0, 0)
    tabs.line:SetPoint("BOTTOMRIGHT", tabs, "BOTTOMRIGHT", 0, 0)
    tabs.line:SetHeight(max(1, k))
    local x = 6
    local th = 22
    for _, b in ipairs(ui.tabs) do
        b.text:SetText(b.label)
        local tw = (b.text:GetStringWidth() or 0) / k
        local w = tw + 20 + (b.arrow and 10 or 0)
        P(b, "LEFT", tabs, "LEFT", x, 0)
        b:SetSize(w * k, th * k)
        local cap = th / 2
        for _, set in ipairs({ b.pill, b.hov }) do
            set[1]:ClearAllPoints(); set[1]:SetPoint("TOPLEFT", b); set[1]:SetPoint("BOTTOMLEFT", b); set[1]:SetWidth(cap * k)
            set[3]:ClearAllPoints(); set[3]:SetPoint("TOPRIGHT", b); set[3]:SetPoint("BOTTOMRIGHT", b); set[3]:SetWidth(cap * k)
            set[2]:ClearAllPoints(); set[2]:SetPoint("TOPLEFT", set[1], "TOPRIGHT"); set[2]:SetPoint("BOTTOMRIGHT", set[3], "BOTTOMLEFT")
        end
        P(b.text, "LEFT", b, "LEFT", 10, 0)
        if b.arrow then
            b.arrow:SetSize(10 * k, 10 * k)
            P(b.arrow, "LEFT", b, "LEFT", 10 + tw + 2, -1)
        end
        x = x + w + 4
    end
    local brandRoom = cw - x
    tabs.brand:SetShown(brandRoom > 190)
    tabs.logo:SetShown(brandRoom > 40)
    tabs.logo:SetSize(24 * k, 24 * k)
    P(tabs.logo, "RIGHT", tabs, "RIGHT", -8, 0)
    P(tabs.brand, "RIGHT", tabs.logo, "LEFT", -6, 0)

    -- transport
    local ctrl = ui.ctrl
    P(ctrl, "BOTTOMLEFT", ui.root, "BOTTOMLEFT", 0, 0)
    ctrl:SetSize(cw * k, CTRL_H * k)
    local seek = ctrl.seek
    P(seek, "TOPLEFT", ctrl, "TOPLEFT", 10, -2)
    seek:SetSize((cw - 20) * k, (SEEK_H - 2) * k)
    seek.track:ClearAllPoints()
    seek.track:SetPoint("LEFT", seek, "LEFT", 0, 0)
    seek.track:SetSize((cw - 20) * k, 4 * k)
    seek.hi:ClearAllPoints()
    seek.hi:SetPoint("TOPLEFT", seek.track, "BOTTOMLEFT", 0, 0)
    seek.hi:SetSize((cw - 20) * k, max(1, 0.8 * k))
    seek.thumb:SetSize(14 * k, 14 * k)

    local cy = -(SEEK_H + (CTRL_H - SEEK_H) / 2)      -- centre line of the buttons
    local small, big, gap = 28, 46, 3
    local cluster = { { ctrl.stop, small }, { ctrl.prev, small }, { ctrl.play, big }, { ctrl.next, small } }
    local totalW = small * 3 + big + gap * 3
    local cx = cw / 2 - totalW / 2
    for _, e in ipairs(cluster) do
        local b, s = e[1], e[2]
        SizeButton(b, s, s == big and 0 or 20)
        P(b, "CENTER", ctrl, "TOPLEFT", cx + s / 2, cy)
        cx = cx + s + gap
    end
    SizeButton(ctrl.shuffle, small, 20)
    SizeButton(ctrl.loop, small, 20)
    P(ctrl.loop, "CENTER", ctrl, "TOPLEFT", cw / 2 - totalW / 2 - 14 - small / 2, cy)
    P(ctrl.shuffle, "CENTER", ctrl, "TOPLEFT", cw / 2 - totalW / 2 - 14 - small * 1.5 - gap, cy)
    SizeButton(ctrl.mute, small, 20)
    local mx = cw / 2 + totalW / 2 + 14
    P(ctrl.mute, "CENTER", ctrl, "TOPLEFT", mx + small / 2, cy)
    local volW = Clamp(cw / 2 - totalW / 2 - 14 - small - 70, 40, 90)
    P(ctrl.vol, "LEFT", ctrl, "TOPLEFT", mx + small + 6, cy)
    ctrl.vol:SetSize(volW * k, 16 * k)
    ctrl.vol:SetValue(WMP:GetVolume())
    SizeButton(ctrl.full, small - 4, 18)
    P(ctrl.full, "RIGHT", ctrl, "TOPRIGHT", -8, cy)
    for i, s in ipairs({ ctrl.sep1, ctrl.sep2 }) do
        s:SetSize(max(1, k), 26 * k)
        local sx = (i == 1) and (cw / 2 - totalW / 2 - 7) or (cw / 2 + totalW / 2 + 7)
        P(s, "CENTER", ctrl, "TOPLEFT", sx, cy)
    end
    local leftRoom = cw / 2 - totalW / 2 - 14 - small * 2 - gap - 16
    local narrow = leftRoom < 110
    ctrl.shuffle:SetShown(not narrow)
    ctrl.loop:SetShown(not narrow)
    ctrl.sep1:SetShown(not narrow)
    if narrow then leftRoom = cw / 2 - totalW / 2 - 16 end
    ctrl.shortTime = leftRoom < 110
    ctrl.status:SetShown(leftRoom > 40)
    ctrl.time:SetShown(leftRoom > 40)
    P(ctrl.status, "TOPLEFT", ctrl, "TOPLEFT", 10, -(SEEK_H + 8))
    ctrl.status:SetWidth(max(1, leftRoom) * k)
    P(ctrl.time, "TOPLEFT", ctrl, "TOPLEFT", 10, -(SEEK_H + 24))

    -- pages
    local top, bottom = TAB_H + PAD, CTRL_H + PAD
    local ph = ch - top - bottom
    for _, p in ipairs({ ui.now, ui.lib, ui.na }) do
        P(p, "TOPLEFT", ui.root, "TOPLEFT", PAD, -top)
        p:SetSize((cw - 2 * PAD) * k, max(1, ph) * k)
    end
    local pw = cw - 2 * PAD

    -- now playing
    local listW = (pw > 520) and LIST_W or max(150, pw * 0.36)
    local visW = pw - listW - PAD
    local vis = ui.visHolder
    P(vis, "TOPLEFT", ui.now, "TOPLEFT", 0, 0)
    vis:SetSize(visW * k, (ph - STRIP_H) * k)
    local strip = ui.strip
    P(strip, "TOPLEFT", vis, "BOTTOMLEFT", 0, 0)
    strip:SetSize(visW * k, STRIP_H * k)
    SizeButton(strip.prev, 18, 14)
    SizeButton(strip.next, 18, 14)
    P(strip.prev, "LEFT", strip, "LEFT", 4, 0)
    P(strip.next, "LEFT", strip, "LEFT", 24, 0)
    P(strip.label, "LEFT", strip, "LEFT", 48, 0)
    strip.label:SetSize(max(10, visW - 80) * k, STRIP_H * k)
    P(strip.label.text, "LEFT", strip.label, "LEFT", 0, 0)
    strip.label.text:SetText(VisName())
    SizeButton(strip.full, 18, 14)
    P(strip.full, "RIGHT", strip, "RIGHT", -4, 0)
    if not fullscreen then
        canvas:ClearAllPoints()
        canvas:SetAllPoints(vis)
    end
    local info = ui.info
    P(info.title, "TOPLEFT", canvas, "TOPLEFT", 12, -10)
    info.title:SetWidth(max(10, visW - 24) * k)
    P(info.artist, "TOPLEFT", info.title, "BOTTOMLEFT", 0, -3)
    info.artist:SetWidth(max(10, visW - 24) * k)
    P(info.album, "TOPLEFT", info.artist, "BOTTOMLEFT", 0, -2)
    info.album:SetWidth(max(10, visW - 24) * k)

    local pane = ui.pane
    P(pane, "TOPRIGHT", ui.now, "TOPRIGHT", 0, 0)
    pane:SetSize(listW * k, ph * k)
    Frame4(pane.edge, pane, max(1, 0.8 * k))
    P(pane.head, "TOPLEFT", pane, "TOPLEFT", 1, -1)
    pane.head:SetSize((listW - 2) * k, 22 * k)
    P(pane.head.text, "LEFT", pane.head, "LEFT", 8, 0)
    pane.head.text:SetWidth((listW - 34) * k)
    pane.head.arrow:SetSize(12 * k, 12 * k)
    P(pane.head.arrow, "RIGHT", pane.head, "RIGHT", -6, 0)
    local art = 56
    pane.art:SetSize(art * k, art * k)
    P(pane.art, "TOPLEFT", pane, "TOPLEFT", 8, -30)
    pane.artEdge:ClearAllPoints()
    pane.artEdge:SetPoint("TOPLEFT", pane.art, "TOPLEFT", -k, k)
    pane.artEdge:SetPoint("BOTTOMRIGHT", pane.art, "BOTTOMRIGHT", k, -k)
    local tx = 8 + art + 8
    for i, fs in ipairs({ pane.title, pane.artist, pane.album }) do
        P(fs, "TOPLEFT", pane, "TOPLEFT", tx, -(32 + (i - 1) * 15))
        fs:SetWidth(max(10, listW - tx - 8) * k)
    end
    local listTop = 30 + art + 8
    pane.sep:ClearAllPoints()
    pane.sep:SetPoint("TOPLEFT", pane, "TOPLEFT", 6 * k, -(listTop - 3) * k)
    pane.sep:SetPoint("TOPRIGHT", pane, "TOPRIGHT", -6 * k, -(listTop - 3) * k)
    pane.sep:SetHeight(max(1, 0.8 * k))
    P(ui.list, "TOPLEFT", pane, "TOPLEFT", 2, -listTop)
    ui.list:SetSize((listW - 4) * k, max(ROW_H, ph - listTop - 24) * k)
    pane.foot:ClearAllPoints()
    pane.foot:SetPoint("BOTTOMLEFT", pane, "BOTTOMLEFT", k, k)
    pane.foot:SetPoint("BOTTOMRIGHT", pane, "BOTTOMRIGHT", -k, k)
    pane.foot:SetHeight(21 * k)
    P(pane.total, "BOTTOMRIGHT", pane, "BOTTOMRIGHT", -8, 5)
    ui.list:Layout()

    -- library
    local lib = ui.lib
    local treeW = Clamp(pw * 0.27, 120, 190)
    P(lib.heading, "TOPLEFT", lib, "TOPLEFT", 2, -1)
    lib.heading:SetWidth((pw - 120) * k)
    P(lib.count, "TOPRIGHT", lib, "TOPRIGHT", -2, -2)
    local libTop = 20
    lib.treeBg:ClearAllPoints()
    lib.treeBg:SetPoint("TOPLEFT", lib, "TOPLEFT", 0, -libTop * k)
    lib.treeBg:SetPoint("BOTTOMLEFT", lib, "BOTTOMLEFT", 0, 0)
    lib.treeBg:SetWidth(treeW * k)
    lib.split:ClearAllPoints()
    lib.split:SetPoint("TOPLEFT", lib.treeBg, "TOPRIGHT", 0, 0)
    lib.split:SetPoint("BOTTOMLEFT", lib.treeBg, "BOTTOMRIGHT", 0, 0)
    lib.split:SetWidth(max(1, k))
    lib.tableBg:ClearAllPoints()
    lib.tableBg:SetPoint("TOPLEFT", lib, "TOPLEFT", (treeW + 1) * k, -libTop * k)
    lib.tableBg:SetPoint("BOTTOMRIGHT", lib, "BOTTOMRIGHT", 0, 0)
    P(ui.tree, "TOPLEFT", lib, "TOPLEFT", 2, -(libTop + 4))
    ui.tree:SetSize((treeW - 4) * k, max(ROW_H, ph - libTop - 6) * k)
    local tw = pw - treeW - 1
    P(lib.head, "TOPLEFT", lib, "TOPLEFT", treeW + 1, -libTop)
    lib.head:SetSize(tw * k, 20 * k)
    local hx = 0
    local fixed = 130 + 150 + 50
    for i, b in ipairs(lib.cols) do
        local w = b.w or max(40, tw - fixed - 10)
        P(b, "TOPLEFT", lib.head, "TOPLEFT", hx, 0)
        b:SetSize(w * k, 20 * k)
        P(b.text, "LEFT", b, "LEFT", 6, 0)
        b.text:SetText(({ "Title", "Artist", "Album", "Length" })[i] .. ((LibView.sortKey == b.key) and "  ^" or ""))
        b.sep:ClearAllPoints()
        b.sep:SetPoint("TOPRIGHT", b, "TOPRIGHT", 0, -3 * k)
        b.sep:SetPoint("BOTTOMRIGHT", b, "BOTTOMRIGHT", 0, 3 * k)
        b.sep:SetWidth(max(1, k * 0.8))
        hx = hx + w
    end
    P(ui.table, "TOPLEFT", lib, "TOPLEFT", treeW + 1, -(libTop + 20))
    ui.table:SetSize(tw * k, max(ROW_H, ph - libTop - 20) * k)
    if ui.lib:IsShown() then
        ui.tree:Layout()
        ui.table:Layout()
    end

    -- not available
    local na = ui.na
    na.band:ClearAllPoints()
    na.band:SetPoint("TOPLEFT", na, "TOPLEFT", 0, 0)
    na.band:SetPoint("TOPRIGHT", na, "TOPRIGHT", 0, 0)
    na.band:SetHeight(64 * k)
    na.icon:SetSize(40 * k, 40 * k)
    P(na.icon, "TOPLEFT", na, "TOPLEFT", 18, -12)
    P(na.title, "LEFT", na.icon, "RIGHT", 12, 0)
    P(na.line1, "TOPLEFT", na, "TOPLEFT", 28, -86)
    na.line1:SetWidth(max(10, pw - 56) * k)
    P(na.line2, "TOPLEFT", na.line1, "BOTTOMLEFT", 0, -10)
    na.line2:SetWidth(max(10, pw - 56) * k)

    if fullscreen and WMP.LayoutFullscreen then WMP:LayoutFullscreen() end
    Refresh()
end

---------------------------------------------------------------------------------------------------
-- refresh (texts / states) and the per-tick time display
---------------------------------------------------------------------------------------------------
local statusMsg, statusUntil = nil, 0

StatusMsg = function(msg, secs)
    statusMsg = msg
    statusUntil = msg and (Now() + (secs or 4)) or 0
    if Refresh then Refresh() end
end

local function StatusText()
    if statusMsg and Now() < statusUntil then return statusMsg end
    statusMsg = nil
    if cur.playing and not cur.paused then
        if not cur.handle then return "Opening media..." end
        return "Playing: " .. (cur.track and cur.track.title or "")
    elseif cur.paused then
        return "Paused"
    elseif cur.track then
        return "Stopped"
    end
    return "Ready"
end

ShowTrackInfo = function(t)
    if not ui.info or not t then return end
    ui.info.title:SetText(t.title)
    ui.info.artist:SetText(t.artist)
    ui.info.album:SetText(t.album)
    ui.info.until_ = Now() + 6
    ui.info:SetAlpha(1)
end

local function UpdateTime()
    if not ui.ctrl then return end
    local ctrl = ui.ctrl
    local e = Elapsed()
    local t = cur.track
    local len = t and t.length
    local total = (len and not ctrl.shortTime) and ("  /  " .. MMSS(len)) or ""
    if cur.playing and not cur.paused and cur.handle then
        ctrl.time:SetText(MMSS(e) .. total)
    else
        ctrl.time:SetText("00:00" .. total)
    end
    local frac = (len and len > 0) and Clamp(e / len, 0, 1) or 0
    local w = ctrl.seek:GetWidth() or 0
    ctrl.seek.fill:ClearAllPoints()
    ctrl.seek.fill:SetPoint("LEFT", ctrl.seek, "LEFT", 0, 0)
    ctrl.seek.fill:SetSize(max(0.01, w * frac), 4 * k)
    ctrl.seek.glow:ClearAllPoints()
    ctrl.seek.glow:SetPoint("LEFT", ctrl.seek, "LEFT", 0, 0)
    ctrl.seek.glow:SetSize(max(0.01, w * frac), 12 * k)
    ctrl.seek.glow:SetShown(frac > 0)
    ctrl.seek.thumb:ClearAllPoints()
    ctrl.seek.thumb:SetPoint("CENTER", ctrl.seek, "LEFT", w * frac, 0)
    ctrl.status:SetText(StatusText())
end
WMP.OnTick = function() UpdateTime() end

Refresh = function()
    if not ui.root then return end
    local st = S()
    local ctrl = ui.ctrl
    local playingNow = cur.playing and not cur.paused
    Cell(ctrl.play.bg, playingNow and "pause" or "play")
    Cell(ctrl.play.hl, playingNow and "pause" or "play")
    ctrl.play.tip = playingNow and "Pause" or "Play"
    SetToggled(ctrl.shuffle, st.shuffle)
    ctrl.shuffle.tip = st.shuffle and "Turn shuffle off" or "Turn shuffle on"
    SetToggled(ctrl.loop, st.loop)
    ctrl.loop.tip = st.loop and "Turn repeat off" or "Turn repeat on"
    Cell(ctrl.mute.glyph, st.muted and "mute" or "vol")
    ctrl.mute.tip = st.muted and "Sound" or "Mute"
    ctrl.vol:SetValue(st.muted and 0 or WMP:GetVolume())
    -- list pane
    local pane = ui.pane
    local listName = (cur.listId == "view") and "Library selection" or Lib:List(cur.listId).name
    pane.head.text:SetText(listName)
    local t = cur.track
    if t then
        pane.title:SetText(t.title)
        pane.artist:SetText(t.artist)
        pane.album:SetText(t.album)
        if t.kind == "game" then
            pane.art:SetTexture(MEDIA .. "xp_wow")
            pane.art:SetTexCoord(0, 1, 0, 1)
        else
            Cell(pane.art, "art")
        end
    else
        pane.title:SetText("Windows Media Player")
        pane.artist:SetText(cur.list and #cur.list > 0 and "Ready" or "No items")
        pane.album:SetText("")
        Cell(pane.art, "art")
    end
    pane.total:SetText("Total Time: " .. TotalTime(cur.list))
    ui.list:Refresh()
    -- library
    if ui.lib:IsShown() then
        ui.lib.heading:SetText(LibView.title or "All Music")
        ui.lib.count:SetText(#LibView.items .. " item(s)")
        ui.tree:Refresh()
        ui.table:Refresh()
    end
    if visLabel then visLabel:SetText(VisName()) end
    if WMP.RefreshFullscreen then WMP:RefreshFullscreen() end
    UpdateTime()
end

-- info overlay fade + time display while the picture runs
WMP.OnVisFrame = function()
    local info = ui.info
    if info then
        local left = (info.until_ or 0) - Now()
        info:SetAlpha(Clamp(left / 1.5, 0, 1))
    end
end

---------------------------------------------------------------------------------------------------
-- full screen: the picture fills the desktop (over the taskbar), controls fade in on mouse move
---------------------------------------------------------------------------------------------------
local fs

local function BuildFullscreen()
    if fs or not ns.root then return fs end
    fs = CreateFrame("Button", nil, ns.root)
    fs:SetFrameStrata("TOOLTIP")
    fs:SetFrameLevel(LEVEL_FS)
    fs:RegisterForClicks("LeftButtonUp", "RightButtonUp")
    fs.bg = Rect(fs, "BACKGROUND", 0, { 0, 0, 0 })
    fs.bg:SetAllPoints(fs)
    fs:Hide()
    if ns.WM and ns.WM.RegisterShellFrame then pcall(ns.WM.RegisterShellFrame, ns.WM, fs) end
    local bar = CreateFrame("Frame", nil, fs)
    fs.bar = bar
    bar:SetFrameLevel(LEVEL_FS + 20)
    bar.bg = bar:CreateTexture(nil, "BACKGROUND")
    bar.bg:SetTexture(MEDIA .. "wmp_ctrlbar")
    bar.bg:SetAllPoints(bar)
    bar.bg:SetAlpha(0.92)
    bar.title = Text(bar, 12, "bold", { 1, 1, 1 }, "LEFT")
    bar.sub = Text(bar, 11, nil, C.cyan, "LEFT")
    bar.stop = GlassButton(bar, "btn", "stop", "Stop", function() WMP:Stop() end)
    bar.prev = GlassButton(bar, "btn", "prev", "Previous", function() WMP:Prev() end)
    bar.play = GlassButton(bar, "play", nil, "Play", function() WMP:TogglePlay() end)
    bar.next = GlassButton(bar, "btn", "next", "Next", function() WMP:Next(1) end)
    bar.vis = GlassButton(bar, "btn", "visnext", "Next visualization", function() WMP:StepVis(1) end)
    bar.exit = GlassButton(bar, "btn", "full", "Exit full screen", function() WMP:ToggleFullscreen(false) end)
    fs.lastX, fs.lastY, fs.showUntil = 0, 0, 0
    fs:SetScript("OnUpdate", function(self)
        local x, y = 0, 0
        if GetCursorPosition then x, y = GetCursorPosition() end
        if x ~= self.lastX or y ~= self.lastY then
            self.lastX, self.lastY = x, y
            self.showUntil = Now() + 3
        end
        local a = Clamp((self.showUntil - Now()) / 0.5, 0, 1)
        self.bar:SetAlpha(a)
        self.bar:SetShown(a > 0)
    end)
    fs:SetScript("OnDoubleClick", function() WMP:ToggleFullscreen(false) end)
    fs:SetScript("OnHide", function()         -- hidden from outside (add-on disabled...): come back
        if fullscreen then WMP:ToggleFullscreen(false) end
    end)
    fs:SetScript("OnClick", function(_, button)
        if button == "RightButton" then OpenMenu(VisMenuItems()) end
    end)
    return fs
end

function WMP:LayoutFullscreen()
    if not fs then return end
    UpdateK()
    fs:ClearAllPoints()
    fs:SetAllPoints(ns.screen or ns.root)
    local bar = fs.bar
    bar:ClearAllPoints()
    bar:SetPoint("BOTTOMLEFT", fs, "BOTTOMLEFT", 0, 0)
    bar:SetPoint("BOTTOMRIGHT", fs, "BOTTOMRIGHT", 0, 0)
    bar:SetHeight(56 * k)
    bar.title:ClearAllPoints()
    bar.title:SetPoint("TOPLEFT", bar, "TOPLEFT", 16 * k, -12 * k)
    bar.title:SetWidth(300 * k)
    bar.sub:ClearAllPoints()
    bar.sub:SetPoint("TOPLEFT", bar.title, "BOTTOMLEFT", 0, -4 * k)
    bar.sub:SetWidth(300 * k)
    local list = { { bar.stop, 28 }, { bar.prev, 28 }, { bar.play, 44 }, { bar.next, 28 } }
    local x = -(28 * 3 + 44 + 9) / 2
    for _, e in ipairs(list) do
        SizeButton(e[1], e[2], e[2] == 44 and 0 or 20)
        e[1]:ClearAllPoints()
        e[1]:SetPoint("CENTER", bar, "CENTER", (x + e[2] / 2) * k, 0)
        x = x + e[2] + 3
    end
    SizeButton(bar.exit, 28, 20)
    bar.exit:ClearAllPoints()
    bar.exit:SetPoint("RIGHT", bar, "RIGHT", -14 * k, 0)
    SizeButton(bar.vis, 28, 20)
    bar.vis:ClearAllPoints()
    bar.vis:SetPoint("RIGHT", bar.exit, "LEFT", -6 * k, 0)
end

function WMP:RefreshFullscreen()
    if not fs or not fullscreen then return end
    local playingNow = cur.playing and not cur.paused
    Cell(fs.bar.play.bg, playingNow and "pause" or "play")
    Cell(fs.bar.play.hl, playingNow and "pause" or "play")
    local t = cur.track
    fs.bar.title:SetText(t and t.title or "Windows Media Player")
    fs.bar.sub:SetText((t and t.artist or "") .. "   -   " .. VisName())
end

local function SetCanvasLevels(base)
    if not canvas then return end
    canvas:SetFrameStrata("TOOLTIP")
    canvas:SetFrameLevel(base)
    stage:SetFrameLevel(base + 1)
    for _, fam in pairs(fams) do
        fam.frame:SetFrameLevel(base + 2)
        if fam.sub then for _, f in pairs(fam.sub) do f:SetFrameLevel(base + 3) end end
    end
    if ui.info then ui.info:SetFrameLevel(base + 8) end
end

function WMP:ToggleFullscreen(on)
    if on == nil then on = not fullscreen end
    if not canvas then return end
    CloseMenu()
    if on then
        if not BuildFullscreen() then return end
        fullscreen = true
        WMP:LayoutFullscreen()
        canvas:SetParent(fs)
        canvas:ClearAllPoints()
        canvas:SetAllPoints(fs)
        SetCanvasLevels(LEVEL_FS + 1)
        fs.showUntil = Now() + 3
        fs:Show()
        WMP:RefreshFullscreen()
    else
        fullscreen = false
        if fs then fs:Hide() end
        if ui.visHolder then
            canvas:SetParent(ui.visHolder)
            canvas:ClearAllPoints()
            canvas:SetAllPoints(ui.visHolder)
            SetCanvasLevels((ui.visHolder:GetFrameLevel() or 1) + 1)
        end
    end
end

---------------------------------------------------------------------------------------------------
-- window / app registration
---------------------------------------------------------------------------------------------------
local function IconSpec()
    local c = UI.wmp16
    return { TEX, c[1] / 512, (c[1] + c[3]) / 512, c[2] / 256, (c[2] + c[4]) / 256 }
end

local function EnsureWindow()
    if win then return win end
    if not (ns.WM and ns.WM.CreateWindow) then return nil end
    local ok, w = pcall(ns.WM.CreateWindow, ns.WM, {
        id = "wmplayer",
        title = "Windows Media Player",
        icon = IconSpec(),
        w = WIN_W, h = WIN_H,
        minW = 460, minH = 360,
        resizable = true, maximizable = true, taskbar = true,
        onClose = function()
            WMP:ToggleFullscreen(false)
            CloseMenu()
            WMP:Stop()
        end,
        onResize = function() Safe(WMP.Layout, WMP) end,
        onShow = function() Safe(WMP.Layout, WMP) end,
        onHide = function()
            CloseMenu()
            if fullscreen then WMP:ToggleFullscreen(false) end
        end,
    })
    if not ok or type(w) ~= "table" or not w.content then
        if not ok then Report(w) end
        return nil
    end
    win = w
    local built = Safe(BuildUI, win.content)
    if not built then return nil end
    SetCanvasLevels((ui.visHolder:GetFrameLevel() or 1) + 1)
    Safe(WMP.Layout, WMP)
    return win
end

-- launch: opens / restores the window; arg "play" (or any title) starts the music
function WMP:Open(arg)
    local w = EnsureWindow()
    if not w then return end
    if w.Open then Safe(w.Open, w) end
    if w.IsMinimized and w:IsMinimized() and w.Restore then Safe(w.Restore, w) end
    if w.Focus then Safe(w.Focus, w) end
    Safe(WMP.Layout, WMP)
    if type(arg) == "string" and arg ~= "" then
        Lib:Build()
        if arg ~= "play" then
            for id, l in pairs(Lib.lists) do
                for i, t in ipairs(l.items) do
                    if t.title:lower():find(arg:lower(), 1, true) then
                        WMP:SetList(id)
                        WMP:PlayIndex(i)
                        return
                    end
                end
            end
        end
        WMP:Play()
    end
end

local function Register()
    if not (ns.WM and ns.WM.RegisterApp) then return end
    local ok, err = pcall(ns.WM.RegisterApp, ns.WM, {
        id = "wmplayer",
        name = "Windows Media Player",
        icon = IconSpec(),
        largeIcon = { TEX, UI.wmp32[1] / 512, (UI.wmp32[1] + 32) / 512, UI.wmp32[2] / 256, (UI.wmp32[2] + 32) / 256 },
        launch = function(arg) WMP:Open(arg) end,
        startMenu = "programs",
        desktop = true,
        order = 30,
    })
    if not ok then Report(err) end
end
Register()

ns.RegisterCallback("LAYOUT", function()
    if ui.root then Safe(WMP.Layout, WMP) end
end)
ns.RegisterCallback("ENABLED", function(on)
    if not on then
        WMP:ToggleFullscreen(false)
        if cur.playing then WMP:Stop() end
    end
end)
ns.RegisterCallback("INIT", function() S() end)

do  -- never leave the game's music volume at 0 after a mute
    local ev = CreateFrame("Frame")
    ev:RegisterEvent("PLAYER_LOGOUT")
    ev:SetScript("OnEvent", function()
        local st = S()
        if st.muted then
            st.muted = false
            SetCVarSafe("Sound_MusicVolume", tostring(st.muteFrom or 0.5))
        end
        StopHandle()                       -- (also on /reload: never leave a song or the silence loop behind)
        if holdingMusic then ReleaseZoneMusic() end
    end)
end

---------------------------------------------------------------------------------------------------
-- loudness envelopes of the soundtrack: 4 bands x 10 frames/s, base64 0..63 per value
-- (generated by tools/build_wmp_assets.py --music <folder of FileDataID.mp3>; do not edit)
---------------------------------------------------------------------------------------------------
-- BEGIN GENERATED ENVELOPES
ENV[53223] = "0000000000000000000000000E206VNNKehlWrt/ky//++//+xy/xrv/qpt/vpv/omv/jjvwkoutxuuuxlrrmgpnYhpjWlohZgoiaglertvgztobwnkXomiTqlnSqiiMtniMpkdNjkeKjhcDZjZ8vqqX/xpWxsjIwnf8smcCmgY1icS0jgeEtmiIqgX0gZU0fcS7jaP6aTK0RUK0qmlNvlaCrfU0gdQ0kcT6eUN0XYQ0TTJ1LWO2FRJ0JRL0umhPyumT/ngJolgDqifEmid8igf9jdc8sqpPxniGpfZ1gfc8jleEjjb8cid5dijMtrmPzndEwpc3plfGtmfBoldBtjZ6ogdDihV4jka8ljeK/snY/udQxhUFwhVBsbR8iZL0hWG0uijKriYBpZS0eYP0faQ8jVJ0ZQC0daVDrlgKvgU2lZS0ibO0iWL0gUM0YVG0RUK3PUH0UZT0jedY/zyw/yws/rslvsskrrvkktzheswhhsyexrvbvlqXtmpShfoSaikPdjnOfhmNitvaxsqStsrTrpqMpoqMromLvrlOrnlPnmnToqwagpufxtve/uyewotWmrqNkppPjpqJcgpFjiiHpomNhjeBYggDYifHhhcFbaV8MYU8jkkNpkfIkaZBheZCVdYFXbUBUWPAQVK7GUPDLRL9IVLCijeO/snUwkdMvfVDhdcKemiLiotUcomOvvtTvokJkjhKehdGWgeIZgbFVgeKZmjPwqnT/pnRvlmPproMppoKrokKuphKqjiNmnpVnqwbnrwg/swc/stVxnqPopoKdkkIYjhCWhcAqolNvqdHrkbAcgdBkjdImgWBYWQ8efdHtnlMvkaCjeaDhfaCggXCecS9ZaQ8TWQEQXMCbdZAekdImwqkrsohkopgeorfhqugdswjdpyfgrvbgouXhnsVcnrURmqTXloQdkqRdgpMkqsUflpSfpnSjqnOnrqNommLvllQsnjJlmkMjrpPdnnQputZvtrZlsqQeqnLdppLesmHZthBbwfDhtkLariDanhHWqcHXqaGUnaBShW9lmkKjffHhdZHcabGXfbIbeSDRgUAWgS8SZOEKSKCHTQJijfM/tpVyjcHwfYEmgbJmliKjpuUfonWswvUwtnLsneJoneGnigJohfFeigIjllPtqpT/slQwlkOomjKqkjJsojMunhJrliOljmKmpqPqpsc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FXo5OfkNSqhMMdfAEcd7Icc8Iac5Pdf3OZhDRhmBQYf6MXe7Qef9TkfHXjh8Qcd2Tbg5NdaATicQSjfMRZY8KbZAFabFIhZ6HZbDRlhXSjgPNeaAKbcHAbeGBeb9IdaLWllZZohSYcgUXfhSXplTbkjWSjkTfvrcbqnSPjkKZjiGVgjCOgjAVnnagprcatnQRkhJMjgJMhfMDgiOYmqdesrcVopeRnpfbrphUpoiRjnjgmmnjxoodqilTidhRgcdLYeYIZXXdniYguhVbjaRTZbSPaZQOZWNSYYOglkcgzkYcmhXYthWXplXXokXcskWdrjYcrlWYtlVbsmXhxnTSrnMTlpQUkpTPgoTXgpUXopWXnoSPgnRPhlRQgkQOflLZimTYnnaVskXUlkVUoiSNghRVkkYYmkWSliVdrjYdmnXuqpfssnXrmhNokjMnggKmZgGnkkVonpglojVgijKfjkKghjHdghJbkncjnuglrsZiopZlksYeoqWdmpcaqqaYorbestWdqrUdtrfatocZijZVjgSXfgQSbcVXfeUasmePojVWheNSkeRSgcLJedNZjhbWrndbvkWWpgWdtpXfonXatnbcxnbYrmXctnUbvhUaoohcsmaRqhQTkdRSgcNMgeOUedOYojUTqePOhdNLkaOMddJFgfOSliZWmndRllWWjmXPnjaUlmXbkmXSpkeNjlbPjiVbpfTsvmgspnYiieRmdiSngfNihgPifbOhmmbgpoWcmjQZmlUclkRZlmWZlpcirpjdrodXoqdcuoedstgbrveewuegnrecrtbdsqaguqjfoncVimfWhkaNcibQchdblndZrpgVrlbPikXUkjZVghXIikWVikeWvngaxndTulbapleemmfdspfetojYorgdlmZbrpYarsjhsnfTmjaViiZRkiWOegYahkWXlmaXqiXQliWNilUOklTLkiTVlmcYlpjSomaVlncSloaUjmaVmpcSpqhPkpgXmmbeoiWtqriprrgmkodmglcolnbkkkcimjdlnrkempfdlmZalmdbmkcYoqfeptljwunhythbrriYrtjfuwjeuwidwvlimuugsv/gxu/f/y/fvw/Xqv/bqw/Xvw+UqwwfnwrZzyudswpcmsmVnwoWltkOjrdjswmqwvnkwrfWsqeasqdgppdewpdbxriYwoeiyofcsqchvrmhtsgYslaOlojQmrjJklcYmncfsumjrqhXnkZXktiWptjQmoWZkolYqtjfpodbqqbaqphWkpbWnqifsogUnoaSnlZjqmasvsmputfqplXlnrijptepnmTloohpswmuqtcrmpXumulnqsigknVnqvkorykgvvihpsdkptgprxolrujnstdkuwekrwdozvjk/xkmyudbrwbXuxkWrygSowddrykey/octwgUnsbMovoZmujTjrafpuklxvjgwphWuqfctqecmqfburfgwphZxqeezqdipqchwrlisugWnmZRjogSouiOjnbbnpcdsumiuqgVqlYYnrkUnujSlnWclqjbquihqqeYlocYnphQkndYmphlupdUnobZpmaosrctzymwyxepytZssylxvzhqwvXpvzjkx+nquwdlptZorynmswiporWqrxmtvxjpuvffushmwvlhzuffvsckrraqqsXpuqdryrhqyskpqufjqnceturdwwpc/riP/vmY/yuhz/mdwxkk/woj/wiY+xha+woewwnbqxnbrzndwzpm+zqev/ljw/orx/vo//znw/yj//rd/udZzoTUokNPdmHRiY7VpX5WuV0Xqh0Umh5Poh8HrlMRjqfTnunMqxmUvzkSoubEqdBTne3Snb0Qtc1Ruf0RtY0Ytf0Yqd0fqb0krh3kujAmwjAczoJctsJayoHhzqBhxrFY+xNQ/vRQ/xVQ/vUa/xTb/xWr/wWo//cx//d///i///hz/+buxyXowuaptuYltvXdlsZeqrVemsUfipXansYaqpWZlpXWmpWaeqVYlpWbhqVdinYZioUdhqXdeoXfipVifnXehoUffnYedjRfZgNbaeLeYcGjXcGgacEacfIdehIgigJYjiLYdfIfefIdecKWbeHZefJVccIVcaFOZZEQceDKYYDMYZEMdaESdYDIcZBUeZDIYVBMaUBJXX9NaXAKYV7LYS6IYS8OVT7KXQ5LYR5OWU3NXV4TWP6RTS5RST4RPS3TON1QQO1QNO1NMO1JIO0FMI0DMM08LI04KG00EC00FH01BA017804750483076603230200000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000"
ENV[53211] = "000000009E00MS00XgH0ekbHmvjPo/pV//sb/xqU/wpY/woc/ypezzreuypg+vsjwtsqswq/sws/tuw/swy/sxzznxxxlxxug/xud+wtf+xsn+zrnwzvrwzsvuvvvxuryxvqzyxszwyq+uys/vxp/uzo/vzm/vxpssvlxzxn+xxpzu+rrxyrqy+rnzzuhzxsgwzsryxtxx+trw/vjyxvb+/uozytvwxrwyuppuzrat/shyxsryzwrrzsvtyulxvrhwvpd/voZ/uqSyysP+zrQz/qVs+qctxnWvsmnyxshyw/Wzz/hw+/kyy+rxyviyxubyytbxxujv/vgv/ynzztw+yqvx+urxypjutjazwknwxppyzrgz+tlvyrfx+pKvypTyslIyxnbzyrbv/rg/yrqxvoiuymZvvlewsimvtjetzuSvysi+vpksyoew+oZxzqUzynXxzndxwoctwogyzmjuyoduwniv/nhxuqbwwpdxulTzvnYywoNvwqcxwrbwypevwobxspWwvriwypjrwpktvqjzssouusqtwtntxshqrudnlxZol+Zkd+NhayWhawQcWqMlWnAmXiEhPfNhNdIkLbNkWXPfVRRdPPWgVPXfaMPjaNOecMIjXOEmeMMfcPafjRglhThtbPgsePishQhrlVgqjVhmiTjngRiteRfngSbihPTkeMVidLOgcNalaPjqbSopfSonfNyodMnpeMtmfNogeaqlXimlSaojTPoqUMdvTMb+VPl/WOo/YNmyaMgpXJiqdIipWHfpSHcsYITscENoXDRqWGOlXDLlXDOjaDRmY8Imc6SnW9dkQ8anUAQqW9WfT9cgSBdeXCXiWBYicGVkYISjVDRfVDUeYCKeUHOiRJhhSAeZZ9ehP6UfL6bYN5bhI0cgK5QfI2caL6bdL9efL3efGDfiIDenO8dkSDbhSIaqUPVnZMWjdPdphSfogVgnjXhokVgqhYephbYombSsmbRqlbPrmZTspZVrraVttcTpofXrmcWppbWmnZUnmZSojaOpqaSrjZSvmaRvoWWuoZgsgWRriTSsgSTtjTVnjairfmftegiuhYjqcTilgOhsgNdsjTaohPesfQetkMYtfKYwfKZsYJZrgHcteJWobEXoXFcoSFdhRCeXSAgiS9dkQ5hiU6dmU7ZlTBToXBGcUANYT9PhaDVlWFUjaDccaBhYVCfbVDdiVEbdWFfcXGpfXBjZQ9bgP8iXM4gWK0leK0meD0ih80bjC0OjI1LlL0OiOCGqOGRpWJToXNHmXSFmdZJlXZTpYaSpceVojkZlenTjeqOfgsUhgtYigtXgkvehjpihhoijhqYlgoHhht8jhq2fgt0ljoFlis6mhqKmhpUoipdkjslrmulrivlmithkfpjmdpgrfsYqmqgpipgogpbomnbojqfsitdojvanruYrqsSqotQllvanrxdojobmklXleeXocdVlbdOgfgWkacfjccdjdeefZdhaaZabYZHfZZPiYZUeXbRbgYVhfaThfcTdhdVhieKdffVdihZdjhVjggboekhjhipkjfwhjruhmrmilynktwmpu/lpp+moovkqoxjqoyiqozjxnzmzmyhxqxewowgumwdvmxexlogvimdsgkfrhmfphoXlkldoipdlhlboiodqimTrijYlilXjfiahhjgkejajdhXnbfNpegWshibsefZmffbmehamcfdlhdZlfdOnghJnffTmieOgjcbhidiojbljkajnkallgbknhWklgZjdfcaljXamnbYkjbUoibXeiaahkYcflacjgWdsidSrmcQikeYohdgmibgjhedllfesjhbqjhStlbcukddskccslcerjaYriUkogDkdY4gWU1eUQ0hTQ0fWS0gZN0eVK0hRI0ePG0hTV6hbW5ZUI0cUD0ZQB0VTE0WSF0ZN50bM50XK30eZR2mgSCoeI5cRD0ZS90bTD0meH0cVA0ZSD0eV60bZL5iiX7ZcI0XQ80XM80YMD0kcG0hY80gJ10dM00eUD0hcVAabJ4WVD0ZR60XP80naK1ndB0YXA0ZS90bXC0gjSAplI0VVA0RO90RM50aSD0ZQ60dN00RA00bN40lZX0jTH0ZP00dK00eM30eOF0gUB0dH00bD00X700mYP0ibM0cO20ZA00bK10XSJCdTEOVH0OTH0MUE0CgXLGmaPAhS90ZK30ZK40bRG0jgK2fX70gR30bQ00dXNAjkZFceR6QQL0QTJ0JWL0OTE0SX90aU70bTB0YgL1lpcLnnWLfdNAWVN2YaN4jfXGfeMCfeUBgaQFidOAnqcMhjZBbbK0ZWJ0bWL0hhOBliJ7iVB0eX90dXG0qldLrnYKjhN9gWJ0gXI0idWHlhSGifODjfRGbdG1ohWIokSCiaI0cXD0ZQ80aQC0aK90YL00WG00QG00TMJ0YOG0OK00HG00JK00MI00BN002J00GH00DH00NJB0DJ805H003E003F000E003E000C0054003600AD00KA00EB00E600D400E200B2009000C00030002000240000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000"
ENV[53202] = "A000U903cPCPkYQjojavtpj+zup//ws//tt/zvrxuvrvxvtwqutnqsqmotsoqtqmsmqfsjpeoinakfnahgjWchhUeijXplkU+rhQwphNfpiMVngKUibDRibHUpkWvmgS+rmYqqmXVkhVRlnURircRkrXpkjZqnmZkjkcjnmhamiaRmibKmjfijkisjjfnhjfflfgUpjiMbchGacfQqifjzmbsskcmnibihfZhiaaXfbXQkdcWolfsvmforhjltfejucclsddflXjUrekipjcZhjfbifecodhloehfhZhOibdaxjbgrkYgliVhnhYdhiXhkeVbqmYYpjcmlkX+ogYzqeborgeTjaWNdWVIeXTamcbukhQ/icNvkaNdkaNQiZNQniRPkidmrnc/nfZzpeYoohcSjgWTjgWIkjYclnawopX/nqXsrsZZnobMhrfCgndQgqfnosd+nobxrpbcoqXbirXUmrYEesWbnwhwqre+onamnubehqabeqaRXrYYegfrmpeqmnifjombpjlVjlfTlqfPlsejmplupscslzclexbhjuXWmxUPlsTOlqanntX/psTxppRhrnSVrwTSrwXHlxZYqvbvq/a/p+fwpvegmwcUnzcLlvgSmugropcqlmcnlkgjonkbjjdTlneNnqhhlojslqhriuimksfYrpgLdneFdkdVsidiypauroZrjkXmehXnejXfeqZXmqbVnqfvwthrxqlltmjhvpijutkchjmTrmngnrnfeqkYfqkcgqlbmpkYhvnWywmbzvphx/odx+qfwzocz/neoxpXmuoansnlrtnjpxkbqrlasvnYizlWrvkPrrlhpzpettlZnzjhm/kctyjVstlOjwnVrsom+sn//yp+yvrr/rlfzsqVuunIxuqW/wsvqzo/r/ks/+kY/wmWwzncsvlRrypu/+nzy+pvuvpkxyobkxsbqzsVs/pVn+quuyt+sxupzzwfvvyWmv/Ugt/Tbn/KZo+GZd/NbaxUZYuRTZsRYYqWgcrRgbtPjasRihoNgfsKndnTldmTkflTeipSehmUbhnNckrNclpJjlhQlilUhllNkknKkimOejqHfhkJjbhPkdeVgjiOhcmJccjKiggKjdiNkagTlcfSeaeUfgfWkglXjepOgjlMljqWjivVgkvRkjsejmtcgimQhhmRjgqRgfoflepYkflbifgcjhjIeehKfieJiffIhfdQcigZfjfVhdbRifaPhcYIibWOibWKkcXOkfPJifUImdRRpgLOlcBNdhBEejOHbiZIijjJjikIllkKkppJliqLjimQikrJgjrIljtHhjmOiihQakcKdkdIfgcJelb4fkeFZkiFbkcAjhcCifeHecjDchfHdcjPZieOYfiGcgiDegc5geeBhieKingMghcNgfcSedYNdfaJheYEgeUJifSThfTKfdPKagPJdfQ5bZO3ZWP5YXLEcXBMXU4JYT4HWX2JSZ6Gbc1BZZ39akC4Zl9AaoI1amQ2apODhsW4lvVBcsYHfvWFaoUGgqUCepUFdpWDdoUEltT1ipS9lsU9kuVAkpU9hvbMdxXJh+W9kvaDpsXIruZPvuSaztSb+rTYqrURjvVNhyULi/VIk+QBlvIHmwLPjwKLfxLNjyJOpwKIlrICtzNEtuIBozPGgwFGfvKEm+GFosHFmqD3dtE6gtF4ZoJAbpKFawJHd/IBf/NFe/EIhqDNoqFQmnEHmqGCipJIfpGIjjE0pmB7qkC8poB5snDFpjB9rgC1wjAAwmAHthGEriGJpdBJlf7JfiGLej9QlfDLkhBGmiBOkf9Pif8Mge7Ieh6Lch3Eie5Bjd1Jda2Sec4QjZ2JiZ2EeZ20fa16bX03cZ00eY00ZX00ZU00bQ04XT09RQ09TR07VR06PN00SL00VI00PG00QJ00MD00KF00KD00EA00FB00HA00C10092006100400040000000000000001000200000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000"
ENV[53203] = "000000000000000000000000C000J400PD00ZI00gc90iffh//v//xv/ytuwvystryqtrvqqosrnrwrqoxwzpvxropvlnmshlwoejypdhypej/rwl/urj+w+nszuiyzwfz+se/zrdywsiwzyi/+rewwmfxqiZxpeXomaUflbelmxhkmkadfcdXjUbafORadPTYgOWcgghqnxiutmXrogZokWVjeQSjdOabdTtlimqrsn/vzspuysqvzupu/qnuzpps+urz/rdx+tqt/rtsvmhqugikse+wrp/vy/zvu+ussrxtspyxnmssqjolojoqrvpywtmy+pktslmopjlooehwocgukekztumyvsmxy+kxyuhs/xgs+sVtxrasyrjv+zfszqYsvmbvpgXuqbTrmcMgiabejuejllhkmdeglbbdeTUZWURVcQQahpdpruhvynbkrjdiobSclWMbgSRfeaihjmxnpp+wvrruxrht+vov+tfw+osuytyv/pkz/oZswkllnlimormli+dgezyhj+wmf/wmfvpmcsohboodZoigconjlvltnqoommlfghgeghgccjbhZlljhmyopspsrtzvysrtymkv+nfyymTwzogvxrnvytlu/qdsypaoqnXjnjMkmlOljklpnvtqejlmakaeaiRfbgWWXjSbXgZdfplnqtnrusfjppVgloaZhkRggnKfimirqvcuqtirtxfuwtTyxwKtwvFmsuZxqvltwxjqwtQoutQostblrrannpgknlvsmv/tntwldmsnaltsYoqqZlnZZommmtoxuxqrqsiukmgmlpbnhmaygkYvendvnuhwvvesy/et+zgz+ye/+sc/vpYyxsfz/+dvwsWvrnZtpnOnlkHkikLnfiesjugrlrYkgnVgeiPhWlDYckIVYiSddmfqr+gpsrYpoocmknUiglPkekQgdjgqqydpvsQuzuNqyuGpywHq+q4jwpTiurYluxWgpoQblkLafjCTbg3IUg2LSfjXXmoYXkjRObcIIYbGHUZCGUWBJWTLRbWcZfXUYWQLSURLLRMFJOI9FNF5COGGLXHUVVEUXbGRWXFPXWDNUQAPRN4MQNCLUVAGOM2BIE39HD06AD0089005A469K468J000B00060004000300040003047G04B700330000000000000000000800320572008200530040002000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000"
ENV[53204] = "000000004000L000Z000R000T000c100g000g700kD00vB00zB00+N00zI00zF00vKA0tIA0yCE0pHI0oLK0hOL0fSR0fXT0bST3YOU5SQUBSVV9PXb9TWZAUYdISccJPbePLcbPSbdMUbdIBaaKDYhLSdgOXdjMujnQuchQoafKdbjKRceIJbaLPeiOafiOfhlSZdlSNgoVIhmVKlqTHliT9itQOfpPJZkOPgmSVdrUMipVJYnYLjqZAhmcDfoYXcicYekcbakduhrUsikUnjpRgopRZopWPmlaLmtaKiudQltfatviVpwiLnvgNnsfWoxgZntdRlsccnyeUowiRnoiSjuiNltdXnmbgpmdfjodclndclldopkbrkkYnijTjjkTakiXYijbUgidUkfWPdeXHkhZDjjdLildbilildngkeibibkYkfjVoejXnfiYchibTmmdgmofdiqggendnipkncnknfpj+fqh/hum/grkvislwgxlvmrlsiqnqmqiqmrlpnvmknukoqsmjotjnkqmtkrkzmxkwllksiqlmfsmikumcprodrrkmqnlumqnvrrokqssgvrsfvrpkrqnislpmqpoiptpnurqwstr/uvszqyrvp/urq/xkt/yLw/uepyumtpppqsoZorlYkpmrjomvoom/srmtpmmopmoYoqqpoprkqowhrqtksppqlmmmklklekgkihhkkhhlggigiropgqmlksgikulgookilpklnukrorifmyjbsqmgoskphtklnsmiltmmknkbnvkhuxliqpnjqvoZnwlijunjkolhmomimpmjptmgnqpimwotqunrrwpotvqqowohrwnpqyoalxobqzogoxrmswnriumvrvmwr/mtpvplkwkkmslanrjgnxgrptgwcsdgoncackbgfgjhbklWhplciokVhopRkwogjxniqqmYoqofjtrnjrpxkrjyopivlskrqommlsohlroamqjemojkmnirhnipkmjfmrhVsqlVjmkXdnjdlkmgklqjhnqigosljrukpxtqmzumlwwloxvip/wgpzxoowxnnzxZj+zkpwumouxhjswamsxjoyxkqxxPtvwdrryepvufrxwdmvtnktsjfxrdftoehupZfpqVmqqXmurgksrqozrsfxrqiusjrupkpvrhrtsbnvmWtpiZhnomntpqnrpopuoquunnqqoimvljqzonmtlirwphowilorkioolilmohmmpifrptcqszgprthrn/gwl/iultetpoesmdjumursnxtqppsqporoqplnlzrtrpynlgroqelppoooolorrolsufprwsmnnjsmnhuhsplmsqkmnuopmxzusrzqruutopoxplxuoqoopuqvttqrromrprsqqkpqqmnssppwtllswnqmrwrrsuorruopsyqssusvtuospmprmroommhophjqqnjtorkwqrjvpomwqsrwrtrtrso/rilvrepvtdvxuhsvuesyrlswrrs/txnxu/mws/n/szivq/m+qyhurrousXpysiovrfpyrcvwtbyxqivxqkxvtqxwrstzpusxqivyqepxpnn+nkr+srvwqx+yqq/yrd/vqextpmttos/yqp/soy/tpq/rpb+upcyvpovvqhrtoxspoupkrsioqsnlupliwpcishthor/cnovlmoheomcenjefhijegdohhfrhfelkgjfienhffnjgeohhhmefjmlgmroetsplzspiuopluklhugqevctktXlgtepfvgnhpcfmqlgiuojltojnyogmyqhmornlsllpvmhmxllpyolpxpllpgmlwWvrxeqpwffoverluohnplgmqgjppdsmrgxjnhyijlyiklyklfzllexkmasmqcjqqhuuvg/pvj/oul/muosltoppznnq/kor/jqn+hmqzbnq/VgnzgiostklttiitrlmsrpmvlpkviqfvjlfvhhhslmlpjqnpeqqoapmoUoinYpgnXokkXnjnllknnjkohfmmhinogjllenjnenknkpnlkoljogkmlgokfgjmklimZpnnRumkfsqgoslknommnnkotjloshirokipinnvimn/jrv/pum/qyg/ogozoyo/hvnybilubkgpashohkdrlffpnfgkmafdiXcedlcfYlceQhclYkbjihbicmiicojlWfhkRhfigceigdejdcgjaiciXqbibnbjinagfpdgUoddXhbXcWZaeOdaaccZglXZdnWdflZdfkYaghXcdbacfXdihWoidbqkWYpgUWigUcedYbfcUZjbVdieScYcQdYbQcXZMZUdZTUdcVVhaUZhTTZdXQZeRQXXOKSWFLVSGOTSPHPVJNTTKOPUPTPUQSPVPOMUQSSSPXTTNYRTLUNRJOSVNKQULMSWJKQXNJRYMETSMENUKCNOMFTORIPOSGNLPGMKMEKJMCKIJAMIKEJHFFLH4KKFCKMHAMJECJIC8HFA2DCH8D9BA7C6G9AAHADAJ9D5B8F803AA08D919C70AA84DF56ED31B963D96AED6DDF379G44BB27AC3D781F040A471A49021400450004020008000F000G111E005D00180018001504200340000003200310001000200200000000000000020000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000"
ENV[53205] = "00000000B8AYJCHhWOLkeQJhgUNlmcMjurPe/+bj//qwsymavyfPvvaNqtXGprS9nnQ3moYXpnXRnnO7kmJ0imH5elB0ck60chILeocoenLQaiFEXfEAUZA9UY82WU50WdPSZhQJYeQ0WcQ0ThO6NhL0KjO0KjXZqupwuqbTmqUMmpWMjmUFimR8cjQ3dmaWbnWQehU7bgW3blV6bjZ0Zeb0YhZbfmgrejbNajZIWjXJWlcBTjX5WiY0dnhsgogzkkexmlesmkjspmdosrjg++qj+//x+wqYtukPtweKuxdHoubBssa4tqcVmqdRohb6phZ1iha7gjT0fkV0ekSGkpdpijTVZhRGVcQERjQARfN5QeR0UdXPQiWLOZY0PbV0VfRXcmLBamN0WkVXwvmtxseXztYKsiXJriUEqlQ9imP3jmaWlhcSkcd7gcc3hca6ecW0dgZ0fiZejkjnheaMfgbHYgZFVha7Qgc1WjU0emgnjojznleynlbuombpomZqtsUhz+bi+/suvwkcwzfOtxeJuwbHmufEmtdAnqoXlsoRkqnEkonEglsGdonEclvIbpnNbwvrgqoVbp/NYkqOVjnKWmuLXipIWqqVYkoPWjsIScrHPlpqQjjQRhpMRjmgswwrvnnUnmgMjkeKjmhInggFghhJdmkXhkjUeelMWfpScioTbfpUVesQXfqWhmrracjVTakORdjPUfmNQcvPYcvWdk/eiizfkh/enf/hokxqql/nppro+zvoz///ywufuxqeqwoauumUptmSpmkMsjr/pjuZogoYnflWihvUhgqPfcpMeaudagtzaakVZZrXYZjUWdnPUXiMRXkOTZmzYUpXVTnSTTsbVhuybeqyYcswUeywuvt+usvdxnpXrkmVpgkOphfIkdhClinXigqQidpCebjDfaoEfYtDeWsIdakViltofgwSdgtKWdpJWbmGWWmDXOqBeflZiinTmgqCmgmAklpAonm9trn9+zoU/+uvuvqWsvrNswnLrwfGprfAlke9mndZnpfSkmaClfdGjkXFeiZKdidLajdPapiqbhdTVfbOXcgMUekNScnEOdoKMfpVTgsRNhvLNevSIfwRKfyVHc/UJg+eruywwquVmpmNiihKeibEggW8dgQ1ekXXfiTOdiK4beB0acB3Xb60UY40SZJWfjcsceNMbfHIZdEEWeEBSZ64YY00ahftkldymiZyneVsmgUroiRorpPgzybk//tx/wmXttjOsvfNtvdJmudCpqYCmkdWiqgUiieKgjfNcfaOchaUcfcVbgdYglkrdflbWeoXUdrTTjrWTgoQTelUUjpXVkqXQbrVLcuZTkugZmwdXlwfUkuhttzvwrzlxszhslyklmxipovhijshkjskhjrfifthgcscieqeffqcdepbbenihfppgenbcbmbZemYYglaShjWYfjTegkniglzmgjxndfuqkbqqkZqvsYg//ej+/rtuyjbuziOtwdLrwYHmuT9noR3poZWsmWQpjN5mfI2kkH5gjB0gg60ihEKhmaqfgISdhDEbfDFahA7ae31bg00bgURYeZRVaegSYglNjjxLikvKfmtMdhtstntumhZkrihhfnkfeoleZpmeVpkdepqhfppgbpqcXnqZXpoURlqSFnmRTomejgrbaidXcioRYjwPck/PWo/YWq/ego+kghdkdmgndpinjowplvvqmu+zyvz/+wvzvoduvqdsxriuuokimrkjlomjmpqfgqqfdqphcrodgqpfgrqfgqpegrlgjutfdtpWetpRhrnQhoqMhupMivqSiurWkwsRlypKlxtRnx/Znv/Vmu/Tnzxvxy+vuxoyswqrovprnwrskwrijwvmnvtnmxwjmxwhlyvgl+velztdl/sbmxrgqzuentlZnwmSkrlTiskShqkVepldloxjjp/njn+ninvminypmmutrin+ziq/+swwxmcv+iTrxbPryYJosUBliP5noXXnmUOlfL5ldG0hhD2be80Zd20Vb8CUjViVcEIRb77QW03KY00EU00DO00GOBFJR95GN00EO00AP007P004N004N9GabUfdXJCVU94XQ60VO20PJ00JG00JP9BJL51CG00BF008G007E0019000A05CI8Q9C004A0029000900020032007B5MCD6SEC2PEA0JEB0IE90FIG05OP29PRILOKA0HJ60BK00AJ007G00690044004700110000000000000000000000010200000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000"
ENV[53191] = "0000000000000930MU80WdJ0edP0kdO0ilO0ciQ0afT0ikS0hnQ0khS0gmR0dkR0ZoU0iqZ0nkd0lnb2kmd4gmfAgrh6ltjAkojElnkEgtlHmskKmrjNgtnRhxlQgtpPctpPjtuQiuqSlysTg/qXj+tWjxtbk+tejzrfl/vhj+ukk/wmp/xon/yok+ypnuxnnywlt+zntyyqhyzsfwyqfwurnywpqxwmlvvklxrhpwuhrwqenzrekzqdh+ndlymbq+iaozjYpwnWpwkVnviUgskTkskSdsgRcriRktgPjsePdseOftePkteJfsbLfodJfpbIgsaHfuaIkpYJinbGemYHcqZHaqXFQrYDYnUEUrXDZqXCbnWCbkVCckSCZlSDViRDZdSBWiRDVmRBegVDfdT9dfNAaiPBbfODadNCahPASfM9TbNCbWNBXdMCZcLDWZKGUXQCRXPESbRDMdQEJaPGHcPHCeNGGZKHPYQGFYPIIcSIJaOJMWNIXfPFdhYHehcJmgbKojdIpkdJjjhKdleLZrgKlmbMmmeMpkhNpogLnmcPppgOqpiPqplQnqfPkmjRprhRopmTknnSlpnTksmSkslVnvqUmwoXlwqXiuqYktrZntpanxsZiypbkzselxsgqwuhoxviozvknzxni/wpkxunryzqyzytt+/vvz/ul+zsn/ysp/xqovznktykityfrxudsvsdouvclytbh+sWj+sUqqtTppqVporSqvtRprtSisrRlnpQhotPapsPjrpSkpnMfqmPhqlNhpjMhmoLhriJftjLcqiLgpkIjpkKiphKenfKhnhJcnjIZnlHaliIZgjIcghHZefJYifJZndGbjfHWgdHXfbGUkcJXhbHabZIcebGYiWFXjXGSjWFTgVGTjUFQlTGRkUFPjVHNjXJSkYGKkYGOjaFQcUFJicFImfFKhcEHeZCJcdDMYVGDbTAMfVBJbgABda8KfhAFig9Dih9IjnCBjmCFhhCCfdCIdVBAZdFBdcCEfZE8dXF8cVEEaZJBYUJCXXKEXXJHZVKKUXJJUfKOSdKFVcNLXZPEWgNFYeNAUWPLUVPOWPPOQSMSVTNLQWLORTNERTKGNRK9KLIHLJGHGLFNJLFJGIEGMED2MEA3HACDFB7BDA7H9789E58BB886DA729B609962C67496A4H9D3EEH4KHO4RJXCXLhHdPlHiWotvnvqnruojprrkpnlnnliqnkjmphgomfhmqehmphkltaijrVgppUfpmTZpoSWonQVmnTlprgptoemtlWnsqVhutSfsoWgooXbooYduoYltsegllVigjQfgiTmgkYsehYqelWqgoXnrqoostvpvuprrtoqotllqujirsfjrqcippYrrofnrsiknrgjptihppkhqpienqdjqqUmtueyvvpvwqnsvtnqsslnpslnrvikrtjhrwioswmotrilssgkrocinslmnphjmjXfkngXmmgwrvwsrxsruupqtvnoswmoqvkmswimptjjqxilwxhkxuejtveirvdeqwedougfnufdnxjwuuspwwmqz+mlwyjivvjirtehruefpuglprgtwxlsywlst+ontsllvqhltoimwrhlvrhtvw+vux+sw+wkm/xqryvlt+srswqstuoppsowruqouxpoywnpuskhrujlrvhltufiptdrswpwswqsxuovtvnoryllqxnnqvkduuofztluxurq/ooosylmsuimtunqxtkiwtjjptjwwtxxwv/xtwyxtvxyxwwxtzunvxqmwtrkvvpvwypuxvpquymnsypmyxmpwzlpwtojyxphzxvuvxysqywsq/uqs/uowxqpyxspwxrstuqus+vrs/uru+wnxxtlxyrmsxoltwohqqnkvtpxvx/ttxzpuzwnyxwlu+vlvzsiuzteouqttvtkuwtrvxurwvve/wsotwthuvnhvsrfsqq/vw/+tzy/v+v+xyuxx/wu/uspz+qmwvmtzytzvzuzuyvyu/wtvwvssywpvzvotysisxq/xy//ty/xp/yyqyxrxxuuuvtruttrvuusxu//xv++vuyvruxusxu/tyrxuwpwuxoputpusv/srx/vvv+ssy+osxyurzwsrxulszsptxxyuw++swy+syxyrywwuvvoxxtpyytnwxpouw/vtw/sr/ystyxqrzvlr/uitzrhyzriptrusy/utyxvwxwuuxvspwxsrwtppusmqpqmrqxuotyuuvvtqsvtsuuouxrnsvpnusohsumjtuohtwlhrukivulkwwlltrhfuuicrqgpsrzvrx/vn+xupyvsq/stuwqrutklwwmiruovuzvtsxrqryrqqvonsvqiosodpvrhq/skrtuuwtxqvsssuvpovxnmrrnhrvlnrwmltvmttsttstppqtloqvkmrsrpswrppvnjrumhqtowsvyupxssqtprt+nmqxkkpxlhtwjkrykvtvuwqyutuwpxvvnyvunwpulovujh/ukdvqm/ws//rs+/ssv/wrv/sutussolrsmkrrlmonjllrhhrsgfordgqqcjnmajvlWfulVdqkUvrkhsoojqpueqotamimZjrqZivwXjzqZcvlXhnmfhtsafnuWfqxWgptWhssWmtnWiopVrtpfqooitmtftttdswrbossahtvagvqXhtoYfsnYdorWctwWcruUhqlVgviXgnoajztc+uoivsrettuctvpcmspabppblsrckssckruffpwgjqrenqqcptmckqncfqnclrncknpZronhmsrhlordippchnncgqpbirtammugtspeyvmjwpnixrsevuoerqycllsbjkrXippXorrgnqolpmrknjrfmotfoqseqosdjqtdhuxcwvrjqsrksssfquqdpvucktubisqaftpbusueutoistpgsqrdqkrblpraerqbippbiruZnsrhjulgozscpvrbo/qbnzlajrnbhprbltsduuslssumsvtipvuglpsgkryfhwugjwwgltsrjttokyuljvujgqqijupmlurjjtuhptqgvuqstsrtrsvpnpupimrnfsvkjyvjkysijyoiivrihxpihuwfksxhlsuhivujlurkhvqmrsowpussptqomsqljrpjesmjeqniiqjghokdhnkbhnkZgkjZheiZhdiYjggViffUhiYUefdQegeOcgcMZdVMYaVIXWSIXTPEXWMCWVOBVYL9UVS6TQM5SOH2TLG1QLI1PML0QMJ0QJJ0PHH0KGC0IE60GF70GA70DA00882048402360002001000400050004000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000"
ENV[53192] = "000000006300CA00HD00SK00WP10TT50TW70OVB0VXG0VaK0WbN0bgQ0hjW0jiX5umgB/okJ/qkL/siJvohGuqeB/qeG+qaGxrYBvsX5rrT8woWK/pVL/oVLxoWMpoYNxlZJvocFnoeCtmbBsmZBqnbIrlaPmmYCpkR0flW0mhT1qkSBmmUKnlTOjjVKhiWFqgUDngR9meP5kiM7klR9mlP7oiO0kkM0ffL0lgK0ogM0jfQ0ngL0neO0idN0neQ0neP0sgM2ogO6niM2miO0leL0gcH0ddN0kcO0faM0fYM0jaK0iZK0haI0faL0qgM1pkO6mkO1miM0nhL0ifM0lcKAieNJdfL7eaK0icK0hZL0jYM4iaPBjhPHiiQ8dgQ2eeN1cbI4cYJAgbLKdeMMebJ3fbI0eZG0XYH0YZG0ZdJ0VjM6elM5fkJ0YnH0YfG0gbH6haGGadGFZfE0ccD0aZC0UYD0YcH0XeH0bkN6XlP8bjN6WgJBWiI9hgIHmgMNkjEHdfD5gcG1eeH2jjK2jeLBnjOJngRDmkS9pmOAliMAhjN4nfKEoeNMhiSIjjN1kkM0diP0kfN0kfQ0jmP6joS9jmQ8krPChpPIijTLnhPMliUPjhRDgjS0dhQ0dhQ0chP0diT0gnV4gnW8jmT0hjT0ilW0ehR5hiRFikTMgkQ5kmR0jmR0ejR0jjN0ijT4nkWCkqWDmoSHnnRQhoRUjjTXejSTllTSfnQFjlSBklPFjhOBfgPCriTLjlUOpnXCloUBkqSIhkQChkNDhlVMnlVPgiR8iiP0ehO0bgK0ekQ7gmUHgqXMbpW9hpZ0clZ0ckW6efSFdhSNdnVRdmWIalV9ajT0bhS0ccR0ZiU3XmW6XmU1bgJ0VfN0ReO0YdP0TeS0PdR0XZO0PYM0RRK0NWB0MYF0HZE0RZF0LZH0HbE0KZJ0GUJ0ETB1FUB3LS90OQ90RQA0VTE0QXF0TXD0PXC0TXG0TZJ0VaM0ZeP0fhU0ihW4skeA/qmP/yuj/zsizrlbyphfzpohuwqmwuonrwtlmstjqtsnuwsntuqjqwogouqbizlbevoYnvmSlwoRmwlTjrsijurcgtkOZueJatnYgstllurgdqhSdrfIspmWtqvlrtwiqrwimrofjnpigpsffvpaitsQgsqRdqkdfskThvkOjzpKiwhLfulcdvoNfriLcmrakpob/vspwsnmvpqkunrjxqtktvpksqogppodiwmXktmbotlRpvkVoslSduiNcpiebpgOiqgGkpjDnnfJ/wmgttgZwqcSwqeNxofQsohYslkJpngFklfGkqkUpslWnqdHmreGgqfIbpcSdhcMemdNcjdUfkdP/wliwrggtoZdvkabvpXfvpbgsnbdsjcgkjekkkdlmmeoofUllgSpidQrdiZrXicsgdTuhXQvdWPx+yqzxvvxuokxumevunbuwvtssxvoosonjpwmjsrityxnuy/msy/hq+ygn/nghzpmbzoek+rfgypei+snp+qok+sjmvohjorehxunkuxoespgfomfhopepxtorvslrtrjrrpikqmjfywshurogyynexwjhvvkovwqmovmnsvlp+vjlwykn+zni/qlizwiey/lswxnnyuom/yoiypnfuqrxvyxwx//rv/+uq/wtt/uwv/upuxsmsxqiytljtqkvvsqrrsnuwsktvripspjmtshiqqhepvggysgrvspnvtpowlnnrpkqsrjnqspjrwjnvvkmrwmnutktwwusvtuwvyvuxvtnuvuoytwlysuqxvvjvuxsxzwvyy+qu++twy/ruy/puy/s///px+/qw//lsy///z/+vy//ts/+ss//qrztnqxrnpvmnnvnkmshjjnmjijmiigolhekidahibYajcTXjbQcjcLcgcIcibFdfbCdgc9bhc6Yec3Wia3Wkc4Xnb3Yld3Wkc3Wkb8VjaBVlZDVkaGTjcMSmkSRmlZPombNmhcLhhdLjgeFhjcJkicLneXJkbV9qhU8meT7riQ4jfU6ugV3kZU2eeT0qdQ0ofO9qiOBkdPDgdLTgbLLhcRChaT2gZMDjcIEhiGEecJCedK0deG0rgL0jgK0teR0ieR0ddPBpgL0hfJ5edI7adG0dcHPhfJKaeKPheYIibMMhbJShdJQeeJFheN7hfM4rgP1mcP0mgU0peX0ldV3scT0idW9odWFkfU5giTRjeUQhcSGida8hdS7fcSPfjRKkeTIgdQBdeP5mgQ0odP0icT0nda0ceX0pcS0jdO9eWNEceO1bfLHagKKXkIHcbTHlcK7iaCLlaANih8GlhG5ffF8lgH0rhI0ngG0uga0qea0ocY0meT0kfR2nhS0pgR7rgSGmfT6lfYDkjX2jdYSleWRmfXMjdXAglV0giV0tdX0mhU0rkX0nfT0ncT4nbT0ifU0nfV0hgW8jhU7fiU3jfVKmgU6ocPGmcRNdfSMoeS9oeU2nfT1udX0qbV0ufb0rcd0tbY0uTU0pdQ1neP0nfP5pbOOoeQHjZLHmdQ1naF5nUEKhZ8FlZ90pbE0qWD5zTI0xWJ0uXT0rZe0oWa0qWZ0kbY0kbY0oZa0mcc9mghPoYhdqclZldkTnlmQljmWmgnVnhlXqehVsedYuhbZqfabthbdkgbZpgbYngcYifbTpgaQnhZYsfZWnjXbrhdZsgXRqeVZpiWYmgYYsiWToeRRohVQofYNkkYHtfdIljcLpkaOqgaRnfXYnfZZkfXZmfXZnfZepgeZpgdXmgcOpfeLjgfOpfiWmhhWrggYtfhcpifcwfgcthcYodbXpdYZocYZrgdXrgXYteYbohZUpgbWoicUpgZVngXWqhXYniXVrhWOqeVPxZULtgXHufbGtebDqeZJscZTnhYZtiZbseXYnfYWpfbWmiZesidYpbYVlcVNkZSPobRSrcVVlcUXpfZcncYcwbddugcaqeaWvfaYmgZaoibYpjXVpeWcnfbbmecUrifQpgfQpjfVtifVqldTtkiQtjePpmfLpjd9omeFqhfLohcLtlcMukcUwncaxmgZsnfYtneXsmhfrlfXrkfWlhcLjhcMohZQpfcWogaXqkcbqhbdmgcdukgbnfdXqhbXmiaalhcZrgfXqkcWuleWnhgSrkiUsgjUsihdtiibvkiXygmVuloVxflQycpItgqMzgrQwjrUuftUxkuUxkviukxksfwiqnxapmueqotrvwtgvvtiwxumwwsm+wqlzuqi+xoi/zoi/tnf/upiyulj/olj/smf/slfvspWxqnWxtpissoltppjvuqjzrpizupgwwrdwusixttn+wtpytrgwvsiyvrrxtwmvtxruwupvttqztsnusriwxrkytqkxvoiwtpjyuoiwuokxsnnytmnzsml+soj+rnhxsphvvje+tjfvwjewskexulfvuldyqif/sjd/oiVwtjrysqnyrxivqvnsrsnwsrnrqrmwrqpsrsowsplynooxqrrysop/rqm/rtlystfynrdzpshxqrlqsqmsstlxvthzstjxrtfxstczsudwvwfurzkutzgsqzovszkts/lusznuuznqtxkvswetvwjtuwhwsvgsruottrlutphvvtjxtse+qrdxsudyuue+sqdwtsY/trdztpfvvtjuurl+xnm+vqezsrfwsngzpsjwtqszuvozt+nxwzo/tynzxxix/wbzwveyzuew+ueyutezuti+tsiyvsfvwtiwushyyvcyxuavvujuqtovvvpyuwpzvxnxxvk+uwlyvwnuwxmyuykxvzkytzpzv/nwx/mu//hs/+jv/+kz+ymxwyiv/wZwywey+wlz+unu+umv+tiqwsiuuriuvtluwskwyslxuruvuunyuwrvyutwyrrqyrpxyqsxxrovusgsusltqrn/s+kzt+izvvkyvwpvvvoxwwkwuxhtzwgxxuhyutlxtul/ttp+uutytwuwwsqxytoxuqrwuoquwrr+vxnzuzoyxyqy+yryvvrutvovtuluvulxrpqzqsoxw+pwv+ntuymtwypuwxovyxmxzvjxxsWyssg/wuj/zum+ysm+ysh+yuhwvtgwyumutomtunrwyrtzswszuyttyvnuvtnvzshuyriwvroswrmztqnysuowu/oww+nutvnvutqwxsnxtrnttqovwpitungxvokzwoktwpfttnkyvnmsunjstnjvujnvumpwuwozxyowtuqwxvoqwvmvsshswthvupgstpnspuowsyewrxfxwvmvsvpwwvkrtulsvvivusiuqrcvpoVttpg/vrg/ypbxxnlnwnnuznlwynkxulkwtmqwuwgtqxkqsvmtstnsxtiqqshrvsjnrqeqppewondvmqcstncnmobopnXklrTonlTmilOjkkPjjiRkijVkiiXgjhUldgYkdhWjbdUldcTjccVdbaTdaVabWbZbXVabYUXdXSVbVVRZWTORQPLSNLEQMK9QIJ2REH7LFF3MCC5HD84C7B4CB90F750613050004020200000000000000000000000000000000006000100010000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000"
ENV[53194] = "00000000000000000000000000000000000001000600050008000D000C000E000B000C100H300H100E503G301B702G304H602H108K403NA02OB01PB02NB05PE0HSG0RbK0UcI0RXH0NcK0OgQ0QiU0XjX0Zid0akX2Ylb3Tne3Zoe6bmj2glf9gjc9flaCflfCfmeBgukGiqgGkoeEmkfGklkKjmkOhsmMfqiMaoiNZpgPbpmOhnnSgskXdrmWismcjvkenwjdhtsegtoejvpehwremxocovtdtusfpwnauuubmuseqsvhouqikvqklzvnfwtrkvsqjususwwvsw+uptzw/us+yyrzx/vzw//wqy/tvx/pry+o+w+lwvzlwu/hry+kpx+gtvydtxxdvyvdtxvdtxuarutautxauwsZxwtZxssZwuqWuxtXswtYptsWkuoYfuqWdsvUlsoUmrpSmsnQesnScslVTuoSYspRYqlQWrqRauoOZtkOZqjQZnnOZnlMarlLXrjMaoiNZpeLVmjJWmkJTmgGUkfEOlfEQlbDQkcBVgbDTbWDZaPFWeRAZjUHWhXJXifMWofOUofRepjRcomTbnjVWqlVWqjVcomXepmYhqnZhsmZitmYhsiXkroZltmZorlcpolboqocotlbmrrdlqrejtqghsqgdvphlssimsukmtuikzriptvipvukqwuliwvlkywlowylkxymsxvlrxwkuzulvxyosxxosvyoouvopuyojxxrjvzsmvxxkxvypxy/sxy/syw//vu/uxu/t///q///r///u/+zs+zyy/+ww/yuw/yrrz/rr++otzzmtyxlv/yjt/tisvwhrzvfuwscuvybxxyaxsvcvrwXtwtarxsVowuXiqsUerpUdspUlunUlrtSkroQatjUbplSYqgPUneMSmgOVldNWmbRToePVldMVnbOVjcNbecOWhYLXdZMSaXMMbYJJcYLFYTMLdaGGbSLFZVKDYWKBVWJAPWGGWSIBVVI4RQL5SVN1RUL0NVV0LWM0MWU0OZJ0GeU2MbS0LbU0JeP0DgX0McS0IgL0GhH0GhK0EmH0ApP09pK0AmK0BrL04sO05tQ04pS0OoO0SoE0SrE0HuF0PxI0HwI0WxN0KsK0QuL0HqM0VxP0PuM0DxH00zG03vS00yQ00+T00+M00+R00zW00/U00vX05/U0G+Z0P/Y0Qyb0S+a0Rvd0avd0VxZ0Kwg0Tsb0Trk0Qsh0Oph0Zlg0Yqe0Rqc0Nte0Rqj0Qrd0Sod0Wni0Zre0Xtc0Ytd0fwX0htW0etW0auVhgvWyrzYup+XnlxRekuXfhyUhksSgfsReipUcgsTaZrSacqQecoSdblRjZhRmcjRobjTphkUtdjWvhfYygfZzfgbzgheygffxeegthehtpekwvmq/wskzrkSzncK/opd/sqXvmfJrpdIuvlNnkZFngbKsqvXputIkidAlufMnqlMllTGjofYhstbhppNjqjXoxmimpiUleUKiaNQeZJ8aTF0mdOWmcFKeVC2jUF4hYC5gXF6dZJ6WgGAXeGDSiKCSiPGSfPGTiMIVhSHamOHZmPIUoVIWlYORlSMQmTHtlagomUVjnVcjlZZfjROhaMDilUWuuhcrkgMscPDmnldhtnVjgbHtncesrlUooeHmkbIqoqWisoNglhQtpmdommPoneHnrkclutbjrpOkplalulXisjNdnmPrtuikurfnmncttmgppmUpmdLmhXFjdNAfdMAdbLCchKCeiKEchOFZfPHZiMIZfQKchPPckQOXlVQWmcTWmWTTkVUhlYbqnYcmmXalhXYlmZgjgTXgfWX+yqnwqobvmfWvneXvstcspnSkgaTqsifpqjVqibUxrmfvtqUnnkHrpjfrqkVoleJmlfQmtwcesqNbkeIipfMjojHgmeEgqpcdutXbpkQrphfqskUqodVvqgetvvbkssOtpgcuphYrqgLqoYNnppdltoagnkXyxsruvjappiQtojYuuvbtrpSrpePprhQkphOjofOmtsdlwsYkijbnrijlrhUmreVpsjfourYlslSmrjinthZopdVnphbjwvgcurdankdjphfjuifjrhdewrflysfmtne/tmjwupjwrphwqpkosqilwqituqpwwtlttrhuurhtxwnkvvkgspjtwugqyrjnxqhkwqijzxmgwuo+xqrwstqstumo+tqmyyonwtqqyttu+trtzwtq+wulywwnzsulsmmzutottsetjiUruupltqgnniVxtmtthjdpkgUoqpSqusUlnkPwtnmttyhrsuVqnlSjliRdlhUingVtmeYqljRpojUnpmdjqmWiriZzzvqwwvitoma/trnxrrhppkavvomywvmsuqbttjYptialpjYlnnZmnmYkskYcvncXsjXUriYapladsiZaqgZXpjYYsmiWrofYrldwxrnxt+jrqrepvqifwvjkspdpuskztrprsqistpgqvtklxvjgvqll+xuowxkosshlqtkjsukfrvjruusrotnmsqoortkirtmgrtmfwxnov+ngrrkkrietphmmmZUnncP/+xw+txyzqxv/qwr/rrq+rrrrnpoolppjnqphmpqqorppprrquttkvtudpsubmvuaowvWpxuXuxxsxxynrvnjrujmxutowvhjrqX/tolzupftqsavqsastubosoUlqlSnuoTpnoOjqoShyufdtsVfrlNkslRmpiIjpeFenpeZvuZbrnTorkgsupRqqhKltojnxublrmWsunovtjZvleKvphSsvxalwpKtskhtulbtphMopjNlrtihuugispinumnmsnamriUwvtmoxugnqoVowppvwoamtmQouobmzvcjwrizxroywqcvspUturdpxxkhvwYvvpjwvsfuvsZusqco+xki/vtozswwusqtuunttvjwwzrsyvolurjpvrrsutjsuseouzsoywlstshuwrvuvwmptsiluwmjzylfsskmtsklyrkkvulktxpnyxqpvzrxwtwyxtvxwsyxxx+xw++ywz///z/+zz/yrqzwnipwidcofYTjZUNkZRFnWN8eSK1bNF0VKE0RHA0SJ60PD30P900L800K300D000D000F0009000100000000000000000000000000000000000000000000000000000000000000000000000000000000000"
ENV[53195] = "0000000000000000000000000000000000003000B000C000E000N000G000Q210J040M2A2HB86AHDBFFJCMMHGNSKKKXHIPbSKQcNRSdWRYeTWdeZUXdUWXecXWbhYVdfZXgjejlfeceedecccgeijchoigdemgekfemfcenZahpcegjffdlbgjnjiunpkqnkhpjngnoqhlqkhinkihkgiftklfsnmetomctonhtolsoiropiqmontihjpegkqXhelbhglkhlnikplihelhkhkgjpmxtmostqjsspjrnnlrttqqttsqrrsqrxoqtsrqusrpuorosprmqrqnqqqmpopmoppmnlokmnnlpnnjtplhtomdujlZtkkXuolavnifumkerjkcsilWqohYumkYqoiWojhdmqfaingafphZfngXgjeWhlfSgleRilcRijdVmhdXnkcVkgaVejbWhgbWijaUfaXWfZTspaOppZKlpaRipbVcphadohcenjabigadhjdejheeejfafkckklhhlcffoecYoiiSodhNmfjmifhkkihkmjlmlmknonjmqoo/ynpxrmpwqmkwrpktppprnstqoptkuliksnijwojjwolhxqjszsn/vqmyvplxvoouvkqsunnptornvmrnrrslomukqlokkkpjpplsslmrpqjrpkisojirohdrmfhyjdiviYcuiVgsjWapjYaniZatrsqzrtpvqtltsujtptmqoqjplpionplonojlprnlnsmjnojglpoikrlelqlhnrihprkiqplgqojgpnhjpskkqqijqriipriostmmtqhltplkrpljtokgwqnawvmYrvrYmrqViqpUlopYpqnYsooVsnmZsmjTtnkWtofWpmjZlmgbmlmXpijXpllarghXmjiaohffnefatgeZteePmgaQjcZRlcYYrhXTrcVXsbZYqcZTliZUmhZTojZcpeWYpaWXqbdZogiZodfaodbZnebWmccYqZYVrdaaqdcUocZToeXKnbTOlZUHhYVLgdSFdbVJeWXIXZYHVcWGeeYGfaYFecXEbeVYoaYXqcXVreWSmaWMhZURjWWRndUQnZWTocWRoaWMkYVJgaVLjZWJiaUJedTLhcZNdacJZcbMfafKkXeKmWgMnbeKlfjTpbfXqfabpYbYoWdXlZgVkWfVqbdWtXfViWaXjddWkVgVjaeeqgkXufjWrdeXnXXViXbYkZcUjZdalXcaqdeZqbfdmWhbkeeZiZeZjalaiatcimtakovZmjvapgwflfuddhtaYkuWhowWkqvSguuRwluLzhvJtivSxgsMwizOretXvmuWymuUznsSvowRunoVtqofwlqh+psjvnqkxoqmuolmunqmynsm+nqnzoqnyoonyqqmusomtwqnwyqmwpplwtokupqjrxrjrsqdsktgtvnerrqdqpnenvqhnpofu/+j+xzbzryVztzUuyzLrsxcslwbsxxfuuygrzxfqwwtuvwvt//swv+u/vztztyruxzqxx+oxuwn+qvm+vylvrxm+szj/uxf+xzeztvaypsT/rsU/rsT/qvS+tsU/wsU/vpW/usY/tqazspbywvexpwb+msdvmscsksbtjpfpor/ptp+rrpztppyrnpwvqoursty/x/+yrzyzwwyt/vvuptvqzwtxrrr+prqxrpprxpnroomwvqkrxwipuvjo+pfn/ocj/odkupcntqdqqnfqrphq/qho/pgpvqgrtqfwvmguongjrlhuyjfsqiepoidxkhcxjiZwuiWvpjVsniitrjwxwjrtshqqxgln/ekkvjgpwigmugdsxecsxebsxhbuwecttiXtjiYvmlXuljYvsnXtwlctupmuynjrzmjovqlwuojwzrrtzpvvnnsyiqnvfmjtikivlkirhofohlemnsbonoZoimYjinYjjpXokmgqkmdmcpeldpZjemakdnRmdsSlgmNiipKiZpFdci0SXn9TVfjgRbjkZfindkksdkgrchfobkbndlbocjXmejYoilPjeoNngkWnhmbqijUmdkOjcjOjakQjdfNjcgQjbfOgbhQlddPjYeOiZhScWdXYRfYbWeWbbdWcTZTaTbSZPbTcRXQbQZObRZPZUUNZUYNZQaQaRYPaRXQcNVQcMUKaNUGXPUDVMXASLWAOKTAPFRCKJXDOMXGQKVTONWULLVTJNXSHPYREMYPJOaNILdKGRbJFTfGGUaEJWcDMYeRRRdPSZbNLUdMORdLPVXMGPcLBOdLEVaLCRcLKVbLBUXTZZZddVdifbgjfYgjeWjkfemhZdmhdZmiidphiipgihrgjirgjhqflfremmrYljtbkftaajqaeisWelsWgmsXnluUlgsWlfuSnltTjltTljwRklvQljvRljuRgivSjgxQlhrQqktPnhuSohsTqdtOoeuOkfuNngrOkdpRlgqKedrLfgpKjdnKjbqNpdnLndoOmblMkbhNkghLlfjSochSkcfRiggVphjTrkgQmfiPmejPmefRmdhVpahQnegMkceIebeEbZaEfbfCZYfFdZiFYYoCaX+DbY/EVX//qb//nW//gS//eS//fQuybRstXKooWMlrUJhlSGcfRJVgNGSjKDOlQ9JiSEJcSAEcN8CcK7BYF54XJ21WJ01WK00UI00PE00OG00K600I200G000C100A4007600120000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000"
ENV[53189] = "0B000G000H000H000H000H000K000L000P200P100R300R200S600S600R600U500S900VA00SF00TF00SN00SL00PQ00SS00SS00UU30VS40VX60ZVA0ZWD0bUD0bWE0jVE0kUG0kTO0ecO0dhY0aeL0ibR0pik0mjk0kke0ooq0jmh0gdV0cbS0efO0ecK0aeJ0YYD0WXA0aV80aU80VR30TP10SP00QH00PI00OB00QF00SD00VC00V900V700U500T90NR40SQ80SR50TQ40UQ00UN00UP00UH00VH00WE00WA00WB00XD00XC00YD20YE30YD40YO90ZfV0ZeW0ZgdRZScSZNcTaVXNaigYammnbeaZbighbllpbhiebcUObZRMbfVGccSCcWSAcZT8cUS2cbWOccYLcPS7dQU1dRU6dPV5dRW3eSX6eQXCeSX8eTYCeQYBeTY9eTZChYaP/vhi/wjXztgRrqfYonbUrnbismaTqkbRrhZXumcVvndmvkbWskeRreZkplaaqjbquiZarlhbofdrodWcujaotdUZrdWSmbTZjgSVreSjniVhojgqida/ikl/nlg/oljynnhxpiZxpeY/oeW/pbYzneVwjYMoigUgpkWllfQXhjWSlcNYcdXUecQikeTTZjdUggXXdbKUjjQnmeLVehLPu/Md/yda+scqztriyuoeyspvwutqsrlqoqYanqhXntibnreirpfomnsqingacmWiemgampfpoumwlmigmjcenumpnojspplinskeirmkispmosrtlvttgttwmzvve/uxgxuvkr/zao/uht+tdu/wju+wmuxodqpekpglgpbchjarpkkgipbhjpixhsinnrjtnlacnlaUjobagrgYmqelvxnj//vpx/wwvzzqvxsvuspwuupqusvpupljvrhsvqsttnpkqhTjnkZfvnYlqmZXnodTrikghrieoogsmqgmjiYdliLXggRUmnZmooiohojmmrrxhntvjmx/ro/tktxvlmz/jsyzony+optwnhhsjafnigajnncmkjpmfllieolsanhdmjkqopetlohonrjoorjinqhwproqmoiliqqullchz/wn/vsazvoUuskOxtmMwskKrqhIhpkJYnbGfsjQimeIjhbHjgbGegaHWeZGVeZFbeYDdaZEbXYEWbYCSYYDTQXDXVWEXXVDVQVCRVVAQaVBTaV9UTU8UcV8RWS3QXV3PYW2QUQ0QXW1PSP0PcU4PhS9PaP1OUK0NYK0NZJ0NZI0MaI0MaH0MaH0LaG0KaG0KZG0JaF0IaH0IbH0HcJ0u/Sd/yfa+veqzxqiyuoeysqvwvtqsskqorganrlYnslcnriirqlomnurinnbclhieplbmrkpovowlnlhmmgenunqnqhspqiinuidishliunmouotlvrtgnswnvtve/sxfxuvkt/yam/thq/tes/xjr+xmrypdomeknflgjYbhkYqpjjginZgjohxhqinnqitnhVbnkXTkmZZfqdYmnclvwnj/+vpx/wwvyyqvxsvusowutpqurvpuoljvqhsvpsttnpkqgTjnkZfvmYlqlZWnndTrhkghqieongsmqgmjiYdkiLXggRTmnZmooiohojmmrrxhntvjmx/ro/uktxulmz/jsyzony+optwnhhsjafnigajnncmkjpnflljeolsanhemjkqopetlohonrjooqjinqhwpqoqmoikiqqullchz/wn/vsazvoUuskOxtmMwskKrqhHhpkJYnbGfsjQimeIjhbHjhbGegaHWeZGVeZFbeYDdaZEbXYDWbYBSYYDTQXDXVWEXXVDVQVCSQUARWVASUU9TOT7TUS5SVR3QQR5PlkiQmnlQkiePYbNPWWFOTSCOVNCOiYANgX9NhfSNhYJMicOMdPGMldbLpllKjdeKkggJhcfIiZZIdQMHbKGGaJDDbI5BbH58cL36dJ15eN42eO40eS70gUA0gY90kXC0lcD0maG0neF0oeH0mfJ0pgL0pgK0pfO0rgM0rgM0pjM0riO0ojL0piP0mgM0oiM0kgH0mfJ0iiH0miI0iiG0iiH0ekI0fgI0eeE0ohd0jnd0onc0lic0lko0gch8mhoEnllJnkgNjfaNdXRNdSMOfSJPfRDPdMAPbK2QdJ1QcD0RdG0RdD0ScD0Sa90SYA0SVA0SQ70TQ80TM80TJ90TKA0UIB0UIC0UJE0UIF0UJG0VKH0VHH0VJI0VKJ0VIJ0VKK0VLL0VJM0WLM0WMN0WKO0WMP0XNQ0XLR0XOR0XOS2XMS5YPT3YOT6YNT6YQU5YOU7YNU6YQV8YOU7YOV7YQU7YNU6YOU6YPT3XNT4XNT2XPT4XMT3XNS4XOS4WLR2WNR1WMQ0WKP1VMP0VLP0VJO0VLN0VKM0UJM0UKL0UIK0UIJ0TJJ0THI0THG0SHF0SFD0RGC0RGB0RDA0QE90QE80PB60NA20K600H100D000A000400000000000000000000000000000000000000000000000000000000000000000000000"
ENV[53183] = "00007700HH00NP40TTA0TXF0VbG0YbJ0bWL0fgQB+upeyvvtuxvzrtx/qnx/ptv/rxs+uxszlosyjtssnsnpdoomnqondposenpyckovgknphomhhofdYrkdapkjbqfdcucZcshedxhnfwgrdsksYrirTskwQkmtUrhaarhjdtknbulsetprgtqsiut/pvpomvjrjtjmnwkutqfhsthtmsjqrvgwrtihzyrz/upsvxmqzznqyuklyxlmpykluyllsupplwpmmunilsoinwogiukhfxihfmojdunncrljetnjYwjedxoegundbpsectpdetqdgpoceppjgpodjsnlgspedppfdqmieqnhesocbswfZqvcapvcamqcaknbejvWiosZlkwZlmsZppqWpntbqnvbopwp/sys+wum/xsmtvslwvskuuuixytkwrokupqkousjnvoloznjpvukmqtljuonkwxqiwpndvulixwlauvmfqwneyslhxwheuwhgrtngsvmhtyphtxpgv+qgo+misunhvxnbutleuxlcutrfwsodwsqgxsobwupdtsoZtrmctxjlxtsovtfmtsqlrwewry/zrqltvviyxqistrhnvvhvxtjttslmsrkorsioxrnjrumlstjZvtmgzzncwtoeutobrzoevrnctrsaqwngqrncvsocuvodttlXqtrgvqoaxrnftvqYnutWurpRsrqUnspZowpVtspesuveqsroxsxoursjvwtjxqustturtoooutopsosqrshmrot/uoowxonwuuluwupsvwlwtqnuvslnqtomqqqppxppqttioyqjq/nfmsqkj/tji/tgjqugswsfr+uekwtbo/uctzwcmwncmvmcmvlcqureruqcqslasvrctspfrsngqqjftslgyoohuoqdsnvdtpwhtpyquv+surtousxotqopvstpstnjvtkptpgysrvyupmtuoltvslsqsnstpnqroltupjqvrkjyzkis+jdwulgv/hkzxmfwvlhvvlftsgfuuhawuiYxmjbvriausicwmffyuZa+sid+rletsodwsocwrobsppdzxnivtohvuobwtoYzsndzvmivopfvvnayund/umjzumjyrkezunZztlj/tvqxqpovux/upqwzposrvoxzrqt+tpxy+pr/vnv+unwuwnvv/nws/nvs/lvv+luvvlstznq+tjqtzjkuyiluvjerqkjvynmwvmnzsloxuimtwhootjnutgmvwjntyjmruljx/kk/zjj/+je/whgzuhj+ueoztjoxrjjuoiqungzutzuurkxuwoqpvhsr/wjyyjuytymttdkwmXnwlTntmQjsjPkwlOirnNllmNbolOjplOkmjOmqhRmnfNmigQjfeQhjhRgihPfheSedhQfecObnfOYgcNXfdQWdbJVcZNUeXJUcSETbTCSYP8OXP9PUM1PSK1TVI0TRH0RNF0SWE0SVC0OSM0NMJ0GJK0EJO05GL04KL05MH06HK098G056904A908B805640483020000000000000000000000000000000000000000000"
ENV[53184] = "00008800IH00MI40MLD0OO50PPB4QTJAQVQDQVQESVTERUQFSVQSSUPDTSOCUQNCUPPVWQLZUTMeUTPOWTIFVPIEWOIDULFEXKDTWOEFYQJFYQKFaRKFZSKOZTLIaVLHbVQIbWOOcXLJcXLPcXQPcaSIccVLbeWNadVQbbRKbZOUaZPHZZPFabTKbcUNabQRabLAZcOKZcRNZaPKcYRDcbULdbYVfYVWhrVofjYSewemdecRfYYQevZqfkYXj/UuioeveZZSgkhsiVeSkVgUhSgTfdgoccZcgoeqhadah/iohkmWkZqVmisrnfqhkkqelboYlfdfktigitjogolYhfqUgjohgypfgylzivlfhojtjnjuldoZiXtUiXtLeasVgmswfjnhgooiiystjszUkiqQkkmqghjXgtssndxdmYqUpwrsompZqztqlh/kgXyee+wsapqjh/twhrz+gdwekmttkWrVlXtZkXsWijptjfkbgslsZmlda/qlfpyecj/egi/tgi/wgj/xib/wjj/zht/zhw/zln/rgdwnfnuqbwpke/l/ZsinajjscmiwdTbXeQeTeNaSeLZXehhufgblfhbcj/YtepZGbdXHakjsbbVQdsZrcbURaYTIZySqZkNccyWkefPKfTQJd/VrgnTpg/QpfqgzeaUfgidqgXQTdWRMcYPQbjhvbaXYbqdrdkQje/XhbgRRdaVbhggphlZohdUWiTTXjmUnkqOYmyWsjkRWfeOTfrOpbuKYe/W/fraqcjamcnexeZSVeSSTfTPRgTPdifgrhkYmhjQXl/RsjmNPhbMQfhfsfTIVgqXnfWQViaVXivZmklTfltYjlgOQjZISiyOmjmQnhuPefkbtccXfZeZgdeYZefbXffVTgiXmhdMWfhPeffKaglSShZTPhcVUgeXaeiObdaEKcaDKedEXdeHGimVghfRJfdQHfgRVefOAejEbfbGUgVAQhVGXhS36iVIVjU09lU6GlSFSkVEMiYHEifNMigT7jgP4kgRTmfRDnkRHmqaAmsbIpqcUlmdOnrgTkteGlpgBmnfHnqfNlreCineRjkcHgiZGZiXOXdQ8WcRAXbOKWaPGVaMGUXP9TWO7QVMERTMJUSOJWQMEZRK7aPH9iVNLhTKAseaclaQHhZKCcRG9aPD6aODFXQBDWQBMVQBEUOEFTP98UQ9EVQBBWQENXUAFXWG6XW88XW6CZW64ZUASaU8AaW87aZ4CdbB8neGLoeOUrjVYlcLLhaDJfa9MhZ3MlZ5KiZ0Tfa0GeZ0MdZ1KdY0DdU0GcQ0JdO0LdO4JfN0GeO0GfO0IhR0JoU3VkS0KjR0LjQ8LjSFNlWKRvgXbpdQRlbHOfWAKbZ7MkZ6RjY3RgX0NcV0NZW0HWY0FWZ0IXY0FYX0RZT09ZS0EYT0AYU0DaV00nX0UlW0CiU0DhR07gP08gP55hZUZjXPLfVIHfP92dP75hR3LlW3JfV0TYX0LVZ0QXb6WZa0TZa0Uaa0XaZ0Tba3ada2Xeb0Wga0VlZ5ZqaDYnbGZjbMdjbKaibKZjcMclhaglYQbkbLaiXEVhYGcrXHamTFbiUEmfVCfdVCYbcEcZhEkXiFoXgAnXdCkZdCsab9ebZ8abY7auVEioQCckMDciNGiiPKfiQKeiUQhnjdjnbWmieSimZQipZOmscNiofKimfJgkdJiibKjgWMheVRidYRhdZRgfaPgfZPhgULigUGhmUFivYMksaPipcWgqfVgmjVgnfXjnmiommajjnWkkhQpjjNotjLtpiJnmfGhkfKgkdQjjePgjdOhjeOgjZMdiaMdiYKcjaIckaGZleFYwgIfshFcnhFbjjBagkBbgiMblldlqnhipmaemlWgjhUevgTjpgUhgiUhegSkZgQhZdNfbeLecfKddfMgdcNecaKacmPddeOWeaKUleRgubMXqeSbqZUTmaRRmjUalhXcpqlkqicQqlVOolQangMhsoHWneTkjYJajbLYjbHVjXENiUDNjbTjjYFTkhOckkLdkoMUkjMWkfQcrfUfnkSjmjReogQeppUkpqWevwrswvgduwcbtvZjqtUarySpnsXmmnTcjqWmhsNYhsKWjuKZjtPfjpThjrRimqMdlwPimsPYmsJZptXktsYartdevqgcrscZuweeptjltwqovuhaurabsrVeopQoorPcjjVnoiSjmgObjgHagfFYjfHYliXolXJZjgNejoMikmFWhfHXhfQhlZOfjhQkiVNdqhYcpqfnxqjiv+uuvoketpdctsXmoiVbiyPrjlXrgbPalfXpgVKbgWIddUIfbZVneXTjdjVodSPjYwSmcaPdaUNdlhdpxlcirokh+pkgushhyvhhwuorvvrpxsjjwodnttaqswXzorarkkdunlbuljWphhUpidSljWUojheujcUomhWpjuaujmVsibaqlhcrpdTpopXslbTnwhelptjszsmqx/tu+slnwqgpvvbwsnattybuupcxtgUqrlaurYTmrbXpqaUpqfbtobVrnkbwqcXwmwavigWnlbUqsfbvqfVslfTomcXpxndrrujqyxqxzyss+qmtvqeuqudtqwg/prbyqlhzroh/phburjbsnqYurocrnphylrYskrcrmzXunqeojeXokjfuleUpqpbvqdYqnffu/wkxzspx/+ww/vmo/ujq/xduyqeuw+bsrpgytjYppmeupnXqmocrooWsqnf+okbuptgzmoexpygzpnfvrnetzrlx/tmw/vqv/vou/xouzvqvzzw//tqs/vls/sgw+rdwx/i/wti/wpi+vol/tdh/qilyngfxmdfxqjg+rlgypgfvr+hyrqgtsmevtjk+ueawwtdztgcysehzpvj/tnm/yzy/yvp/ytl+yogzxlgzqierncTophVkngPkncOjlWKgjSGgiQFddQGegSHahSHYhRGZhQCUkTBPlT8MjV1ImU0FjV0BgW06fa01ec00gf00ih00id00li00ns00iZ00gh00ik00kf00gb00fc00ga00fc00de00cX00de00cX00ab00df00ce00de00ec00de00dj00dU00bg00cW00hW00dR00bP00aJ00ZK00cJ00bH00bS00bX00Yb00aZ00ZY00XV00UW00WY00XU00WJ00VP00YN00SM00MB00Q800F700K000Q200F000400065007E002300L000I0006100G000A000F0006000J0007000B000B000E0008000B00070009000000040000000900050006000700030000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000"
ENV[53185] = "0000000000000000000000004000B000H000G000J000P000a000m000m000n000t000w000v000s000r000v000x000w000v000v000y000/A01/503x000y000w000rSQclZfeebifQdmmKYdgOjkcRjfZSldbTlaZTo/kTlrfZhpecaqfaj+tai/uYm/qWo/rVl/uXj//Zm/xcmzyhgiujdhqiUpphXpqlVlnrKpnqEwnoHznwFpovGnpqNxogVwqXbsqLdxsAdssNWmoJTjsFNmsMCmqJ9jlVGikaIadTEWaYDTUd0ROc4RPb7NPb3QOh6QTq6MMv3H8v1H7tMhNtTdPyUgV/VpesdyhVZtlRbkrCbjrQatkUZxlIVqiBWee9TcaCTlZELjY4EdU6HiSC0gU80iUC7NEK9MJQQmtUQdbXMfffLlohSnqaKirhLZrmLnsoRnsnQipoLajsSjltNjkqPamqDgjr4fjuFgi+5TcwMgcjMdUbHdTdASJaCUNY9PEY6SGWBWHa8aThGhZlOmfhQmhjPfloRmhqSmnoUlfgOZfgAgZm0lXp2gWpEQXqJhUuLjXuNeWdPeXkPcZhNeaYLhZcLheZEbgfCadoFfZmEZcpEVWuHd+wLamvOZdrWcWrRUYvCYYwPcrzEOctdZyxEUc+AQO/EOH/BC9w9A6x664w265q201l000c000O000KJfXOHiWQLgNRLcMTIXNTCSWUHbTaJZYcGYZaHVdaKhhYOgjVPhfUIeeVFmdXKpcdRZRiRHNjVNOiVROibOSnUGKsUHLoSDKpQNJwQKGvOJHqPLGgMPGXJPDLHLA8IG8KIH7EHJ5EC73N210J010V000Z000S000a000d000c000bPgwc498iUr/rFTcuMelvGVixIUftbZbycaW/cVTufTVvgRTwjWTnjZTcjdRaidSOfcQ7ecOIZaQEUYJ2UXJ6VWMCVYKEUcPOYfWUbdYjcdXocjYlcjVrdbXvbXRwXZOtXYOrUXLtTWJwSVLxSSLwTUOvWYQxXaS+YYR/ZVRyddTxcbWxddVtZaToTRMhDE9U090608090B0C6608B006E009D00FQ00Ok00Zn00Yu00Wz00Vu00Pp00Ew00Gy00Dx00F+KGH/XHOtSJF/SES+aIdsYLfiZVdoOIepOGibSGnYNEpgH7oa84lPH4jZG3lYF5pQA4rU41qe61oj83ok54ot85qn78tnDAvpECupEErkKHpaNLpfNNndPNkcS/gdTzekSmVjSqXiRgaeaveecndqm/cwVpSub/YubqR/fpHrenF+hkEzgnNrjnShinQiktOmlsNfnqMcmpMcmpGiopBkno4nkn1yfm7+bkMrhjWobfcxaddzgbdxfcd/fdcycecufca/abdxeheqkjkhogoppfpoqcnakTlbkQfhoPWYtPKTmODbmNCYkIAOa64TB02fN03jN0Al20DuQzGkSrTqGUUtGOduguajVWYbWRXhZwbdepjXZhacauciccXkYvfeTNidVLneLHprEEovGBnsLAnwK9o/BAsmC7pv32nsB4oo97qfFBpjHCllKDgbKGZZGGUaIHPgLFNkFDJpBBHz9BFz58Dp77Dq25Hy07Fz15Dx55D/06Lw04My00L/00Yx00fm00fi00dq00gl00kR00oa00pg00nQ00kT00jZ00nT00qO00rX00pg00oj00nn00pu00rg00up00vo00tn00qb00oT00oX00lS0MmPChfY1SYgV/SiSxVfTZRdOREgSfKtknCxze2tibHyouY/vkTqseG/ggIwXeQoqlSeraOloX8klV5YcYCZddFZkcEaefFXZhWPddlUjnlVjinTfjtJjftKsfoPulpSeluVppuZxmpctnMdrmLdqmPWgbLMXMNKLFMDNHP4M7Z9C9k93BgJYOeJgVlFZSpFbOoIcVoYcStYXOwaPOuaROsbSLtbOJvXQD/QN4/LD6+LK3uHL6oGH5cJK3hKG3fMF5cNJ6aPLHWQSGSORFSSTKUSSGbdaJllmOlZsPijqQmZ+RqpyOtptamjwyhgt/idttpZ/qmgzzsturptkmwjkpxqoztokppehkqkfeqlgm+icg/ifn/meovmgtWjkpWlixdkkuTkivXjfwTljuNpotRlptYmmtRlqvSlhuanjvZijuYihuTlfuQhbsOfesLcarNVZrPTYqRYalWbVrdYVmeYbRbXYNXXRHRYOHcXUFWaPGSgXDTjYCLfS9PiRANlR9WqR8jtP7lpP7khM5qrN5usL2urK0qvL2ptK5rmM2rsM2tpR0tmTeseRwuiTk+dWeydb/wYeiuYWTvUYopcxwlYVMdWTKUYXIPQWFSVSCXcQBYdP9ZmR9ZdO8YhM7ckL5ckH4abK4aTL5bUP5cXo/fSXdeQXWfbVUeZUShZPPiXQMiXPKhjNKknNKpkNJonMHmtHItfHGsqGEppBAgg31XU00NZ009b00IP00GJ00CL00KV00KZ00Sf00Zq00Sq00Vf00ah00ap00Yq00Xo00ct00mo00qq00rv00qp00qe00vY00zh00ud00rJ00vR00oX00cI00ZK00TQ005K00ED00FN008X003a00Ad00Bl00KY00Ni00dk00mi00jU00nN00sR00pH00LB0018002E004F007500540003001600000000001000000000000000000000000000000000000000000000000000000000000000"
ENV[53198] = "00000000000000000000000000000000000000000000D300D21190009030B140D030902070107110AD009G2088206A204A20EC20DA208H506H60FH605K607K707K80ERC0BQH0BOL0ISOBWYTMRNI6TIH0OED0SB90P540J100M100UP02WI4AYL00YH00XC00aD00X700V600U900S600QA00H400A100Q608VK59YH00SB00T800VE00T900OA00N900ZLA3UN70TI73QG30jcIJmYMJmZKKiMJTmMPTnPVTkONTgRUUdZTThcWZmbSTlYRQkPSQoUXSmTTNjRSQhRWPfgSNgnRMbgTLZmTPTfSPgkaWjjZMdkaJakZJipWQjqbKXnZOfrZIhwdRkviPcwqOnvrMt/xm+vzn/pmUxjjMzihH+eZGwZU5tZQ9qUL0xqUerjSSyfNDzhF3/eFC/bIEzWB2xVD7uW50uWDCsT70oQHAkT80rZNYrhKNucB7pX40pRDCmUF7hW86hSF8raFCvcJFvXC3vcQJvoYO/+qg+usbwwsostvstvuusmxunmvwmmtu/wtvxpsv+orsunrqwiqn/nqp+mrtvkomriljpvkinukoikntfomrhqjpnojnoqjokskliqnrnqnpjsjohrnohtnqlzotgyvuf+usnyvwz/+/xqrpxllXriiRpjdNphXGeZSBcbQ9rmMNzkUcxkKMsiH8qcB2ueJIsZB5mbB9mZ70nT7ApYA4mT73gRD5nVALsgPVvdEGrX72nW60mbGFkW90cWFEbX70qdPJldO7jdOHgVMAtqRTwmcaxndhqjdorgfqwchqteaprbkosghouniqxlgntidjsacjvhfkvllupjlqocgijkfgkuhjdohparimYikjgngjolfelogdipjeltjinrmifpljgslghwlimvrqdyuplxttr/zx////+rpkwpmXvoiTxkeQrhaGmbREkXN6soTdwmWUyjMFuhH4vjH9yjJFwgA2taD8qa30qVCCob80jcHBfX90qbKXokMPtfDApe60pVA8ocHCkX95kZFBsgH9wiRIudJ4tfSLpkWD//mh/trbyuskorvspruvsovvrmwxplvwussvystuxrstsorqrmppynppxlrtvhnpsiljqvkiowmnjllriqlqhsgontljrsjhmvjfirjjprlmfrkjdqqkhsooixquiyuxc/x/o+//u///uu+yvmrkoioaphjVsbdPpcWIocTClgQHvoYdtmRRxkMItfLHtgMLseJEqcIEqfF9pZBBnaJJhaGFaaLHdWHLqhRYrhLKraF9oVA3pbMPncKLfaLKeYJHofUMlfUHhbOFfaQHutRQypeb/rdeykdkxieoyhdnufhopbinoffntrjqvmeovjcitceiufbjumkstjltrdchnhafqseilqjodrjpZkmigojjnofelpedbojdetjhlsqjZqqjcqpjewurjw/wbz/+l+//m///////ztzvznrfskmYshiXqieMqeWIsaTCsoSYvoXZ/nQNzmOJwjOGwiNLveHBudJGtcB6uYIMsgHHkfMLabKGqdOXqnSSuiPHuiUEufWBsiaNnjaJjieLmjeJxoiQtlhKsmjRngiProjZpmkWjgjVbcmVhcjVidkUYbiTYYgSZffTpmfenmgRaibIeegEgddKbfhJXghTYbdWXgdUdlcWVgdQQbgQSbbTgibYmeXOcdVGfUdIgdfMbbaEOZUKQVTGWTXQXSXOLTZQMTVOgfWWnmZWniVGaeQ6eaT2jdP9edI0ccR8TXM6nkPenkPSicRJcaPHhbNLkaLGifGBcaF9aWF9lfNJihJFckNIeaIIvgSZuhNMnbJAjXE5lbMOlaLLioLJdaMHkeFJnZKHhqGDYcPJdcFHrfPWucHIpbB3jR30iQABfL60ZL97YI50mhMcsmRXrgHGjdF7iUJEkVVGeUTIZYXLTXRMaYIJWdYEQbbKJTSEafaYmkaPjhXAXiV1XfU7bdZ7YXQ0MWO6NSO5ZTOIUUM1QWUAQWV1phZZtjTOodL8iXH0gVH8iVH3ddE0ZUF0fVERmfNYmfLMhaHHgWGCgbIGgTE5ebE8WT91ZVCFdUBBbhDAYQD9hUCKhYHLfW86XT50ZL20dPBBXT65PW97NM53UR8AUN20TcB7NH40bV5GcS9CYQ20OM00SJ00PD00KB00EA00FB00ZUAMZS26TM00PH00PF00OA00E500C600B000G300900010003000GB3AMA00E200000070008000000000005000A000000000009400JH13J90093009000D000800051000000D404D500B10062006000A0006100000000008000600007000000E300B100700000003000300005000000000000000200000000000000100000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000"
ENV[53200] = "0000000000000000000000000000000000000110DBA0E970A980FB909860FB809850BCA09AB0GMJ0MIM0IIH0MLE0LIC0MHC0KHC0JRM0KPN0HMJ0IMI0IJG0MOL0HMI0MNM0JMM0LNL0JOO0PQN0Ybd0VZa0SVf0ZXd0XTb0aTc0SVZ0SXa0RVX0fdf0gZd0baZ0gbX0bXV0bXT0aWU0YWT0WXS0Vea0iii0eec0fhb0jdY0dbW0gaV0cic0eji0dgc0bhZ0bdV0hgY0dfW0gfW0ehd0ega0hki0deb0twuIrruBotn4xrl0qpm0upp0uno0psq0gmm0y+yI+wzCwsv3+wq0uqp0xqk0yoj0sqk0mom0mvq7+wxDvuo1twr0zrp0wtm0+ps0vytLuzwIn/u9opr0rmo0sys8pss3mvo0nsp0pln0osv2lrp0z+wJ+++Avu/7zw/9vq+Dzr/IupxFrswCmpv8svwF/wzHvxw9xyt2zqp0ytn1xrq0rrn0qon0kto3/vwBvsq1uvm0/pk0vmk0xqn0vwoAstsAotp0oom0sje0s+vHtst9kwo3nqm0rmj0nsl0jmg6x/wOuxyKrurIzwnFrum5wpn3sme0pph0jlg0wwwLxuyKtutCzuq6tom2wqm5vpi0pmg0ini0sspEzuxFwwr5yso0zql0vtl0vmj0uyqNvxxMpztAqrp3rll0sxuGntuBnur8nwq5qoq0ptt8gtrAw+wOwyxLtssJzurFtqoExsoAupl6qtl5lom1ltnA/xzHztt7xvp1yuq0rqk0wqi0pnb0orj0gmi0y+yLxuu9rwq4xvm0qrl0wqi0rof0rzuHqvs5mql2npi0ond0pqi0hnc0opi5mmj0oqk2hnk4ltpGyy+OuvwLuwqFzsn7wql5xol0qrf0lmj0iql4/zyOysuDvwo9+sk2vmh2yqh0tlb0qmh0hkd0z+vJyst8sxo0yrm0sqh0+sp4xpn6x/wNq/tEnwp8qkp0spk0twv9mto3mwo4nrn2prl5ktsBmurJ/+yNyxtHwuqIzslItplGzooIsrjLnqnLeqlJ/+yRzuuPtyoR/toSuslTyqrZtrlYpolcdokhyzvixttjsuql+rlktnjoxqmqwoktvwrtotrukqmvqjlxqrlzsww/pps/kwp/non/oqm/hoq/ssr/yuy/tu++vs/vuq/stq+qwqznoowkmpvefnucjotdemrYfpqSdmoQfknNjimNbglJZloIbjlFewoIippDcpjAgjj8egl7kln4eik0gpm5clk0aik0dgj0Xqj0apn0ahn0loq4hkn2Zno5amrDnsuIyy+OvvxDvtu8yuq1wqm0wpq0qtk0prm0ipl0/+yK/vu9vto4+ul0tqg0wph0qmZ0rod0jme0oxrFxvxFttr5uvm0wqk0uof0toc0rxqGrvt9orm3nqh0nmc0qqj0loc0ppf4lnj0mnh0lqn0hig0+++NwvxFswq9/sk3spk1xpl3uqh0prj0dph0//xLzuuCuvr4+um0tok0xpk0xnf0rnf0ine0qxpDzuvDuvn3uum0xqk0ytk4zoq0wztNtyvHl+sAplo4rkk0tyrAorp3lvk0nqj0pkf0nrp3hol0/zyK+yw9utt3+tp0ton0+rq1sqq0rqp0gnq0wywH/xyEuws4xwq0xrn0yts2vsp0rqo0hpn0mur8zvuBuvq0uvn0zpo0wnm0xpo0vyqCqtt9nsr0ooo0rlm0t+xIrsx7jyq5mrq0qon0jsq0gpkBy/yOuuqDsso8ytl2ssk1vrl2nqd0nrk0moi0zzzOyswFtuqB+up5som0xpn3soh0poj0jni0xwuJzuwCuxq7+qn1wok0xrq3uoi0v+vQuxwHoys9qpo3slk0rxwInqt8pvp7pup0qnm0qsr2gqp0+/+Mv/+Fuu/D+w/Ctt/Fwr/JrtzGqvyDnrx9vyzI/v+GxuwAyvt2wtr0rrr0uqp0pqr0nqs0hsq0z+/Lwsu7swt2zsp0pqp0vpp0qsq6ryyEovs3krp1mpm0qqp0oqp0kpn0mrr3lmk0pso0imi0u+wLww+Hsus9wum3vqj0upj1ume0npd0gid0osnDwssFsmm5rqh0rkd0qgZ0rhX0jeS0fcT0ZeT0qnl7mid0hlZ0oeX0gfR0ocd0hga2hlh6ane0ZbZ0bSV0cdT0bca0UbT0VZP0VTM0VWR0QVR0ZcX0eca0ZZV0bVN0ZPI0XPL0VMJ0QNE0KLH0HOK0YUU0TQN0QTI0WLF0QNC0RIG0LJA0IG907G80SPN0MKH0IKB0RD60HB40LE80IE40GFD0AEA06940A2009F80ACC0285017203100040000008840453000003000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000"
ENV[53212] = "00000000000000000000000000000000000000000100020003000A000B0009000500050009000I0IphMYniVDgjYKmhaLjjXTpgdUjggVjchgibidihceihcegffXbafpadeabZihXcidYbkZXikPdpsVdsoOarpRYopXaptVZlrdTktbPhvcMknfJdleIdmlBdlbGclYIakVEerXChmSGdoRRknXgprqputfgtpZevoUiqpVjpnXhkkZajmXZmmYWlmYRimYOoqWQplTOolbPrleSoidWqiZTpjZRpoedwnhevmXctlVcopUdsmUfpnWdjlVclmRbghRcnkSZngSblgRakgOZmePajaNWjXKVjZNThVJhkbfjlVQdkZLdkUJTiYKUgYMNfVKOfTMKdQHKdQKYhMKPePDXeODTfQDjhUNXfOCYZOEUaLBPbNGddSKbdMEfePJedJIccGLZeJPUZKRVZLQSZKVbbQWaZOYOcQaIcOdJkRhDkUiCgXoAlft5sm+kys/xyu/vxr+vqmrssomrvnjjnkienklhlliWikjfrlgZtiiZuhjRqjnerppfxodivoYkrpWWssYXrqYOqpZPssdSplgQsviOorkNkwkHnupJmyoWqtrYsxpMvxpLvwpQuwpf+/rVwylcrtkWumnrwlsyxmemwhZhxtfjupfiumghrniavphbupgZumhUmmhWkuhVoxhUpqhmuqunqohtoqfeqrgarxdeuvggqtgeplcYqndSmqbTpndMkmdGkkbKmneQngfXkiaPmkbHqjbNpjfZomgjiiYkilYVleZlnhnwqgglljYjkkYgllabnleVicZUjaZTiYXPihWencZafgVcjZRaibQrobWfncQfhaNfifLXgbLendUdkaQblaVQlbWOjZSSiYLFgZICfZHFgXFTfWPadYIWeYGJfbHYdYdjdbbWXQPfYKOZQSPw+k//tYj/nYa/kXasjWefjVkdcZjajdlbgdlckhoglpmXkomWqnlMusmeutpftojmwqimyrjZuqnWtsjMtsjRvvnTwyoRuotQtusOuztJwvtPyvwfuvwepyvYr+wWsyvft/zkr/vdz/wfs/wmw////xz//xos//nk/yplzvsk/rslwttgyxrgw+sczxtexvsewtsZyrsZwus/+w+v/uvz+vqi/wse/zsmupqmqspitqqZqrqVqrrTuoqSsrqKsyrXtzqZpppdsqjWsunTrxmcuxxquwuvrvqqyyrbxws/yu+vynltxqkmwqlcrqkfpqlapqmdtskWuykfssmivjhcuoefrqhgvqiyxpllrtjmqshotsjfxtjnwshitvflrvhYpvfVrqkRkvmPnrkPiwkSrvigsqklomeaspeXrqetuu/lqqmwouishnihfkm/ut+yroftppYnnlWfpmaetobenpYkqlXipgTgreciqoYfqlTkkjTkokaxrigpjhZjigTcagTenkx/xlxzscbupaWsiYVofWWdeWUZgUUYeVRRaVVTVWTTRVNQXPHLTOJgYScXVNPUPPFSRQEKQQDFLOAAPM6BHL3AII28FG30EE009B009A0075038100600020002004007000041030000B50D7000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000"
ENV[53213] = "0000000000000000000000000000000005000800020004000E00050005000B001N00mo00sh00yo5Dzl10yh00xc02/a00vT00nW00qb00vU03wZ06la07tU0Cta0GoQ0FpS0CpZ0Jra0GsY0FnQ2MkO5MkU9ReN9RoK8OjP8PgQ6NhODQhMHNkKIMiPLMgSQPlZWNlXSOhWWPmTaRmXZSjVcUoOXPnScRgZeRkWmQlWhQkVhUcXjXfXkYaUlaZUpaaPhSZQdQhUhTgXoWVVrUjWpbabmbcaqgaYpafVgXZWlVYYhUdWlSZWnTcUgPbOhTjQhSUMhSWNwWdPsReSpPWUlQXZuTdRmYaZsXdakYfatYeXrWVUvaUZnZaXnVVVnWXWrWUUwXWUuYZVuXVR/XUTxeZUvlWQneZUmYXWlWPWpSWWlVXZnXTXscYZtfQetlQiokUbynUcxnFcwnRdxqYdwoNYwkNbxjOetgTgolQeujUd+kTYnlQXjkPYrmHcnoLenoPYnjWbmiLgpkQaojIgkkGmjkOenlPcggMdgaDdcbJVeaKZdeHghfKeegAeghBaic3YcU0WbS6UXS0TWW0TaV0RZW0OXV0TbY0XXW0VYV0QXP0MUO0GXO0EQM0ERK0DPI07NI07NF09MF09OE04KC00N900H500M500A40JM6qmRA/adUzcdYrXecnegftdogqdhhscmjscmkqZniocjhnXpendoigdmfmfvhldqindsnieqmkhqmkeqnjYnjgdoiqgqfmhoikj+iklpljjwpelroieuslfuplgrnidplmgnnggpolftpjgrmbgtnliqojesoeizodjsiiksjfbwpjewnijxokkxscm/sok/rcl+uYlxsgmvpdksoakwqgjyqYmxnYjzoYkwpZh/pglzofkwlbfrjZdohafogZmphWlskXmtnbhojTjriTiqkUhrlgkwnbmokalnkcktmclvkcgsjahskZiribfwgdfqiZgofUgmeYeheYaigXbfeValhZcokXeohcdmfcjncbknbbjmZTllaNjkbMhkYTgmZXemXZgnUahqWbenTThpTYeqSddqTfbgRdapQeglQehrOdcpMacsPXZhMWWfLSZfKSYlJOYhFLZeEGQfBASfCANaC9OZ9CNa8HOa7EPY7EJT2DMJ3HLP0HKM0EKF0BGD0FK80aV50nfF0gdH0cXR0aTO4SRM5QQQDPOJINLVHdXQQgaNOXZNQZUNSWVRSskZXieYVdYZWcYgTqkcTlggPhcfRbdaTaZhPTdcUYchPVedUUSkQYRbRWWfSWaVRQbXTQceQObcSPbeORdbSRcbTVidTTRXSWafPZhYPblbTbkaRcoeVclfUZnaVXchXWhdWTceWShgYSfiYPrlZLtkYezkZswjZnricmpkegdecfjlfYqhaWphZSmfYtrjWlpeUiofRgigSkhYQnhcQiXbMiUiLmjfKupfNmrdLnhcJiddLiWUKdZgKbbZIYgiLXhgLXggMWhbNWhcKUhdLUedLVjdKWhfLVmfOSlfQSldURdeXQggYQinQOeiSKchVKbnZvriNopmPkinQjfsSZhuWRfuWVdoYPgqcRcpY+ymTrsjQnplUnikVbfkaafjeXdkgTfmihgeUqjfThhcSfehVbecXTZcbUgjeQckfPdggvrghnpekjofkioflcncfYlddZjicVklZZdiXvreTlobTilfSfgbTpoaRgmZWgkcVckZVtreSopjYjolaijlaajobUlqeXjufTjuhThwiMpzlQkyhNbwVOf+UNjvWNkvdOjsZShrmWfsgWj/aVl/bUgycUh/hTe/eSa/hUb/nTbyhScsgQgtiSlrjRkufQjteRksdSkxeUhxdtsyawu/aqqucnjodggrdbbrfXhodUfpgUdvfvtritnzfogzcnfzdcgsfcfvgXf/iTgymkkxkwpxnnlzkmisnfiolvrrmlmnokgpmjezkyuviqqvjnlsilkxhaktiWhtnVfulTjvpRjrhQjqdQiqfQitYMjvbLhzZLk+WIm/XJixZvr/Xsp/QmlwQkgtPdhtPVgmUWduSPetWbfsYuqocpinZlgjYjclaZelZYfidVkmZSjmYqpfYqolWjnfTijjUhihQsmcSlhhRiceWdafP/xbZ/mbd/jbf+hddwlbZyhiXyeeXzikU+meX/pdcuokbylaXrleZqjfZroiaroiatjhczrkesnngrpmdppnetrskwutkvovjttvkvtsdsvwkstreqoiYiloTrigPmmjNnbfNhedZtpkgnkjmhkoljkomajmlagokVeofVbpgTepeslseliqagmlZfjtWVmtURjnRMjoWKkmQmpjUnnhehkgZfjfYXleZSfeaPedVMbfVJdfT/zic+uiaoqgYmmgVfmhTaldXbloYVhwlegwksqrfjskagskbcuiXqondjteZhyiYd/dUw/aZnvgWkyjUjsiRXohOTqKJRiOGNjhfoxok/zv//xuy+vsxvtvysqrvumywwlvqtmtrynqquprtqmnoolortokoupsnsmmnqkplpmnjvrpnsnirpmnuqjvrnjisokmtpkoqpkmr+vpsyurqrqimrnumomphmkpimiojiflklhoh/+up/trtqqoxqnwvjjxxeklzfknsfhqpiiuqtoqsompngjwlejqmurmknmimlkkjloontoklronnokmokkimekllffknffhncfimgjjksrgokogolmgoiehodgekgghlelhmeiekz+pr/wqu/truytwrurovvsnustpsttvqsupr+vtrsuttpqorooppytpotqnqnqnnumnovqehtwkjvvfeqsjblwecn/gXr/iYj/iWsweWzzabxyecrwgYqvfZpugXjklbpknejgphtrqmvrtqpqspljpmjipnqhvnkgskdfrlcdqh+uqmsroppmppmmorcknnchmmZjnoXhnmgiqmtmllljngihrfgbneacmfbcqddcrcadqZswnfxvpt/zoxswmwsxgym+c+ryavsyWqrsXqxtWupvTqqtSphuUorqWllvWinpUgkwTfovUer+XfnxYcjxSbivRYhqTZftWbajZYenXbuvnu+si/vvf/nng/hpg/pnl+mwhzmukvsslvotntlwlqiympnzlngynmjwnkmumj+umm+rmlutpiprqmfonnmrrrrpprmotrupmmortkmwoljxqlnurjfvojjxolotoplrrtermrinqqfmllirskdsslevsko/qijzliexjjY+nifylkdtliXmokVpjkm+upjtzndzumautjdssjZqujUsnhNurhlutdgsodarocZonderqfXkpdTpmdYqqbutkhlsjghrleerlcmuncbxkab+ocb/lbu/ndm/hak/kbg/mcX/kfP/ieVumifrpiuzrlnsmflrkbplfdwpicmnnbjnoaknodtqkblrlekrkdeqjecsqhZplfTrnfbmnjuxsqoyroqxrkt/tjrwtio/nipxohpymeyxoj/rjhtrtfvopcqyofpxldrwmbvxniypnhwtqgpvojlsolnrqqjrmotppoqpmmmtsllunmouoklskjjsjierikmqijpqtooszqjrroqnvnqopiosqgprqihvmgwymlr/kjr/kiozijqzhhjsnghvqhivrgwzxoxyxjvurhqtrissqipwuhnsuglsxfpspfitlZgupahvteavtjbtshcutggsugmxvjfuphhtqgawpeVtreTvleWtodXtlcowlehurdcvpdcvmfmwlieunedrmbovndrvromsj/iqi/ikhtkkhtfljqcjgnkmhmkkgmdmhhbkgfijkhfnigaihcYjgcnokemmkbfmiZbihZXkgZSjgaOiiWNjfaoqgfpqgfiohdhlmbokheghkddfibXedbtvu/zrs/wqo/mmk/mmj/ohk/nij/lkjwoihxmhjwjhgshjishiosgghodikkcefgjhkjffihfghgcjhfbjeeamhggiegdifedfkfZimcbhcZWldbSgghZfafcZecaYeeljelreeisgYfgidcifbcncZcjccbjfdegaXbfWWbaXVYaXUXgaYWlZVVkfVXkbTUjZTVecXXXXUXaaWWcSWVdRWTdSUSdRSTZKVObLVOXOTKaPQJRGRIULRIWIQIZPPIeNPCdNODfIODfEN9dNJ6cPI5cGI8bHH7SJG4WPE1YOE1QGD0SAF1T8H0U2D0Y8E0Y4B0S1B0M080L060K050F020G000G000A0007000700090006000000010004000000020003000300060006000300000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000"
ENV[53214] = "00000000000000000100/yRW+s60vm30qa00snA0te00me10rd00ka00fT00lT00lS20gS50bJ90ZKD2YOB0THE3NKB3IND1HJC0CME2BLG18II1AKF5AME8DUGFAULJCRLJGWMJCWMI7ZNG8ZNP7XOLAVSJ8YPJ9ZNMBaNJBYQM8ZTHAYRKDZTI3aXJ1iWK4iXH4gVL5lXP6mWP5kcRiufV/yZWvsaTwqaVqtaVvpbUprbYrpaanwdVtvfYpsdZrqhblrfbjniZdjbafnebuygdnyfcguedevfgcwcgdueceugcisgaeyjectfXcykXdrgbdtgeZqgfbrggcschaslmboekambkanclbrcmdqamcvcncpZnctZqcsdqdrbodsitfqcxetf+esh/dvf/dsdvdvfxctfxdsfxeqeweqcvereuduhrcuesbsfsbukvbwbsbsdqavgratbsavbrZvcuYubpXubqXsVqWsVmWrZmWtXoUrVozziq+/RosxSkosRjlsWkspQdlpQXrqRYprQaqkUbjkKZmrRYihOUdbMSiYLTuuPVtnHTniDRiaDQjdLKfYFTeWDPjYELhaBIUWDLYTFDXPCHVRAAUNBDRRECRMECOOGGIMCDKKFDGLEDCLC7CKBDBJD79JA86GD77JHC4JAA3IB92G9D1I8H0HFC0IBE0H8F0H5G0K5E0I4D0H8A0GDC0J4D0E4A0H160I570G370GA30G600H410E720E300E402A601H600H824C930GC22E742HB41OE34NF49MC7AOIACQJ8FRIACUJAGXNDZiYczxXSprUMlmWLinbQnoZQdrcSmrdTyzdTrvgUmtgWjxgXkvbQcogTZodSqyeTmueUjshae+feiwefbsihgykn+ztw/xinwwmosujsrsmrqvlqoukrpxnsuzmsnymsoxmqmwkoqtjpiulnkrjoqtjpnyipluipgvgoeuiqZxhqVxhsbzgpXrdrPrjqRpjoYphpWoirTnjsYoitWoiwWnjxWjj/Pnd+Spg+Qme/Plg/PmezQidxPhkvRgetRdhsPhbrRbdqRccvQaYrSWXoQVVnPSSpPUTkMPSiNSQiNPQkMQPcNPMZMPRZMROZLNPYMQRYMQSVLOQVMNSULLLRKJRPKPKPJNKOIKMMIPMMKPHLGMKLHKMMIJMHHNKFHMNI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KhkVMilZOiugMhvdNkzfNlrfNelaIjhXFkkZJjsbOjpdMiraGkxZEjueFnsdGmsgDhvdIjtcIlnbDgwc7g/Y6f/ZAl/a4k/b7k/j8jwiCnsjAooe6jte5nhWDkgTBfgTAggPBklVEkmWGloVGgoSFenTFkqVHoqQGgpTDg/X9kvSEj/TGfrSBgwb6fud5ene3hrg1duk6fphGemgJgshFetdAfpgAhug9hpZ8fmb5fsdCbmaEgfUEhdQGdeVLbkVNgjQKfnMDXlO5ZmQ8ZkGAblL4atK0cnL0YpI0exM0gpN2gtR5hwM1hsQ0doR0hrP0cpN4gxMAfrPAbhQAdZU8YmR4coR9chNDeeQAXYPAbgR8bbPCZZMCVaK8YZJ8XaGAWVFDZaGFZTDEURBFWTFJVSHNYPJMYeKHYYOHXcOJcYMKeXPLYcQNePPRbVQRbSRNfeRJgYNIcbSJdbTNbiUNdbSQebUSebYWciZYhZWbjdTdgWLfjfP//tdz+gQxtgUqnYUxvcTwsXPqoZKqoWRllRHihZJqecIredHkbWJgcWNeZUMbYQAYUKEUULDVXPEQYMKGRLAJNKEKOMAORKKOSFELSCAKOFBLSHDLPE8MND4JQJ0CPA18L808O805M507I909KA04J904E60VbG7/wMCskC0sd90leA0rf70lW40lW30iW10cW00bP01iK02gN10YL02VD00SD00QD12L900K800G500E6006400740041001000000000000000000000000000000000000000000000000000000000000000eeD7qk30fZ00fM00cX00gP00ZP00dP00XL00PF00QA00WD00SA00K500I000H000B00060003000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000"
ENV[53219] = "000000000000000000000000000000000000000009000E005L005J402N70DmE0KgH0SeL0MaM0FZR6TaU7QbXEMfYCYkbJYndGVmgIWpgKTxiLKskJIrnJErnKIqnJSvmGavpdw/x/w/vrz/vpvzzpsz+dt/zpyy+lwwyeuuzuwuyjwuzhs+/zn+yrmuxostxmqrtcnrttrrtjwrrdyyyw/vuowwrmurrltnndqtpnroniolivtvpspvnhmrlVkmhQohfMmjdJuojKuldFtidBxhXDvfW9wcW7veV8tcW8uYU7sWQ9trp+yywyzvqmyxopvvljqrhXqrmnxmjZxphjurqsyohZyuouyupsxskhxsor+qhexodYyspuyvog+wpl+/us+zqeyytjvwtiswsesuwovtwgwvycywxa/wzY/tvV/stSzqtPxxvWxwtSvvuJvurEwspDuqmBsll8smg8plZ8siX7plhyvyw/zxsq+uspuxpmsskhsqkiuqgZxncVxqksvqjf+mbbw/wxsyvortpirumjsrfvrrk/vuwsvsxhv+/xuy+quxymzuvkytxgzuwjzvxkuuwfqw/gtxzgqwucvwxWwvxVtwsSt/uatyvQsxpHtsoFspjAtpgIsngTsjbFujXDuhShtiZ/uz+zxy+pwvyqyuwnurvcstxsyttkxrtjytvvypoj/smlzywtywriwvolyrnivnhbvtnzytnwvukoxyutywqjvxpizyrmwwqaxywovvxfqsxdv+/hwzxev+yWzyxbzyuazxybwx+zyz/tzvzgxu+bvszZvryZmrzbkpxZqsvXhqyWknwVjnuRkquQdmrOhlrPinqOjmpOoloNnmlPoomamjlbmlmZpjkXiokXhniZnmkZhjkbgpjahrgapohanmhbmqgbkrgaqofXmmeVmjcRhhbQgiZNkjaMcdVJfcUGgbTFaZPBaZP8dXP5VTN4URL0aQH0XNH0UKH0YNG0TIE0ZFC0SF90MC90K990F840E640H6305B30B700A30031004000B000700070002000100000000000000000000000000000000000000000000000000000000000000000000000000000000000"
ENV[53216] = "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07LM08IM07JL00GF03DF00EB03B800B800A4009500810070006000400030000000200000001000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000"
ENV[53217] = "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te4Urh7Wke3Wpd6Yng4Wph4aob4Zta0XsX3brW4bsY3bwX4avc3bud4bnZ4dra6cnf5blf4ajf4cjf2Zib3chc2cha2bmX4cpX2apT3bkR1dhJ0dbI0deH0fcD0gbA0fX70fQ70gQ50eU40fO51iW91fc80hP60jW60iQ91iSB2hZ70jT71iY63jV73nX92lqZ6kZa3ldW5jha8jgV5ljV3ngV2ohM3mkK2loe5mnc5ond5nhm7ohe7ofi6rmh8qrZ5ung9rlfAqdhAuggBsghBtlgAuodBsohBsohBtqcDtiZCrhXCplYCrmX9tgZBvhZAvjVAnkZAnnV9ojP9kiQ9gkHAhdIBcbDAbi9AYeBBWf8BWf9DSa8FSh8FSb9EQlBGPXDJQcBJOe9INWCHPcEHTdDJSW9KQdSKSmfHVhYGTldITdbKUnTNTmRLWgQFWWTGYmNIVmOKUjUJTgTFRqTCJqXAHjbBIlZ9HrZ8Fkc4Hmd5Fkb6Coh4Bje3Cgb4Amb39na57oY25nW25iX25jV03hV00jU00cS00ZS00eQ00cQ00OS00dV00MQ00RW00ST00TW00Zb00hh10Ui00mk50cl00ae00cf00Yd20Rf20WZ10Xa20Zb40bc70lh70ocB0ieD0jhD0ijG0ifF0ikE0ihF0jlH0hkG0ghJ0ejJ0ijM0kiM0hiN0ihN0giO1aeP4UfQ9QfOAKfRFJcRLCaTO6bTP0ZRT0XTX0WUY0RNY0OIa0CCQ0A7A08760672055304700530036000300340011000100020000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000"
ENV[53492] = "00000000000000000000000K000k006u003s002n003k002g006e009c00FY00AW00EU00GS00EQ00LR00ER00GQ00NU00HP00JQ00ET00DS00HT02dQ07gS08oS06iU0DrU0LdY0QfW0PfW0HkX0HhV0IiU0EcS0KgU0RfU0UcU0IgW0JhU0QiW0Uqa0Yna0cse0cmh0iso0hwr0dyp0bqn0Wro0apo0Xul0Rpi0Qte0RnW0MjZ0KkY0IgX0HfU0IiW0LkY0Joc0Sia0Lxc0Rrc0Qgd0Rsf0T/i0K/j0Pvf0Esh0Pti0Nsd0HscCSvc8TvZ9UpbGalXMcpZGWtZ8Znd8god1Xnh9dsj0jll0dnn7fsoAhpm8gopBmqp7frqEets5entortpzopp/iqo/nopzlvrzjuryjtsxlquvouwqnwvmowsjmwunnwxkpxwjnsxhlt+fnuygkuxcoxxgmuvdnvzbmvyYfwyZhw/Xgv+Scw+QiwzQfszPhvxXfwwQkuwTlwxJjwxIhxvNivwFiswKivuBkwsLjwvFkntIjtsLiltJglpFilrAjis0fim8fip9cet7afy0YZv0Wgs0TYp3OXn6OYl7MVj2PXi0LXh0MVf0OSf0QQb0eQY0jbW0piV0niU0khU0gbX0YhT0emT0fpS0hjO0qcU0+gT0/eS0/jS0/pQ0vhS0jnR0eqU0stU0tnU0quS0u/W0qwW0szT0tzV0t+R0+uT0xtX0/wT0ymR0tnR0rqQ0qrR0njP0jnW0bmU0bXR0ZhS0SgU0UjU0XiU0QZV0NaU0WWT0TgT0VYW0YkW0ZkX0dlX0RjW0apW0SsY0TkW0TlY6hsT6clYCZsbDeldRmtfQmsgQeciPlnpMrkoKnmqImquCsrvDqxyJtxxMwt/Ltz/Ouv+LsvzPswyYwv/XtzzYpuxytrt/vys/rsrztsrzrtsyvtuztzwxuxuuvuvsswzsty+tsvyputzovvzovyznuxzkpvyirt/gxw/bw/xctv/bqv+cswzdv//dsw/gtz+et/yeuwziu/ygsz/dq/+WszzWsyzUw/+Rv/+QwyzOuwyKtwzEovxAqts9stv6mqtDlpwGnor9mnnBgqoGipmDjmnKmooIilkNilkNgkkHiliHckg6ghj5cce4ecg6Zfd6XaZ7TWW7PST8NUP9GPR5JQP0ERR0CKR0ARN09IS05MO01NS02KL00OO03MS00EO00NP00MU00MR00RR00OS00OQ00KP00OR00OM00JQ00SP00LP06KP6PRMCYKQMeNOLgMSNhPLRhTOOhVPXlOL/rdX/nRQzlTRvkQOxlXQriTUvhUNnfcRidSOhiXSajXRcjVPRdVQQePORfbcLbUOJdWPOlXOOegNKiUMHfdMGXVKFfaKGZZQFdUGEcTKEcXLEhTJCeaH8XMF2cZC0hNF0fSD0ZNI0XQE0VOC0jNI0pMF0mPF0mQD0pHC0/OJ0/KF0nJE0eEI0mFH0sJG0sHH0nFH0fHH0nHH0hJG0eAH0XEF0UCK0fBI0jIE0dGK0dGC0kIG0dFD0RCD0MII0B9E0PEH0lEJ0bEF0PDH0PDH0KGJ0J7H0KDH0BAH05EI0QDH0pIK0eJH0XKH0RHM0XGH0bEN0UAG0MEG0K8I0D6D0EAF096F0c9I4fEG9Y9EJdBGKfBGGdMGLfODKgQEPfMFOfJENbGIwcYQ/sNIxpOEyjNFulTBfnSBulUEjiWDkedDagZFflWMWkcGTgSHOeYJRZSOQYXIQfRJOYWIKkSIIhWHCihICgXGBffHEgYGCjYFAfXJ9mXF9hVI6rZH2fbE0jXG0nPH0ddG0cOH0cXH0mTT0rah0oTO0iNN0uaV0/LN0sMK0kHJ0kGI0uEI0rFH0gAG0gBG0kDF0l7I0g5F0SAC0Q8E0N5B0f9C0jCA0fCA0K890PGA0FAA0R9B0LBC0K7E0G4E099B087F0W7B0l8F0b4D0T7D0W2G0R4E082E096F0I5E0I3C0G7C065E003D027C092A054B0529000700260006000400020002000000020000000200000001000100040000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000"
ENV[53493] = "000000000000000000000000000200010009000A000D000H000N000O000S000R000Z006b00Bc0E8a0ACg0FFg0LAl0CDl0HFq0BMr01Fr0IPv0CRu0KPu0KPq0Bbr0GRw0QRs0RVs0Cer0Ibs0EWt00br09Xo04Zq0HZq0UVt0SRq0KUv0OUr0KVs0MVr0QWq0Ncr0ddv0bfs0Uaw0Ugv0Rbr0Rjs0LXr0OYt0OWs0Dbt0Jcy0Nbv0PVv0ERx0KWx0DWw0GXr0Bav0DXu0GZt0IZu03Xr0MZy0AUu0OYu0MWv0MYv0IWt0NXw0IWw0HXx0WVz0RYt0OTx0MXs0NRw0OUq0LPr0eRw0aMs0TMt0TKt0PNt0NNt09Qs0JYu0EZt0GZv0Kbs0Gas0EXz04Xu07Yu0Nbs0SZu0MZu0Ndy09dw08c+0GZy0JXw0Aay03Xu0KWw0FZt0LWs0HWy0KWu0MYu0EXs09Zt07Wt09Yq00Xs02Vt0ETr0MVt06Sp0ERv08Rt0GVr0JTq0HUq0JSr0OTs03Uo01Ot00Tt0ANrfOSteDSneMPpaCRmYCSrTCSsCPVp7QTq3TVq1YUq0XQp1YYn0aTo0Vbn0cdl0dTk0hPi0iUo0fUj0fXk0iXg0laj0oaj0nak0mgl0oen0sem0rik0ngm0njl0lhl0pim0ocm0nhq0nYp0nhq0maq0keq0oju0tis0qfw0rat0piu0qgu0vit0xgt0+iu0/jr0/fs0+kq0ygp0xhp0xkq0ygn0+en0/hm0/cn0/Zm0/Ym0/bm0/cm0pep0ldl0lVm0lck0mal0nZl0qck0vYk0sZj0qUk0kXk0eYk0qck0mbk0qbg0meh0rXj0ubi0obj0sYh0sYj0sXl0ubj0pgj0lgi0jmi0lhi0oki0mgk0qji0ueh0tdi0vmj0slj0qmj0png0qli0ogj0pei0vci0qci0tjm0xlk0ukm0uij0wik0vik0/hl0zfm0xgo0zgm0/cp0+iq0/Rm0ycs0+ap0zVp0yUr0wer0tXm0tXr0sdr0mTn0mYm0mYo0kWm0nam0qej0lbj0qlg0phe0nce0jdZ0mWW0jiW0gbS0acP0aoT0ajM0fmP0hqR0hiK0hpR0boN0aVM0agS0PaJ0YkP0RqR0QhI0YlR0RkM0TbL0ZiR0YSK0SXK0aiS0ZjT0hkR0eYO0gfW0fbS0eXS0lZO0hSL0fST0XUX0XUV0aca0jZZ0ged0YWd0bde0dZc0mcf0lce0Uad0Vfd0Sba0Ogb0RZd0kib0bZc0cfa0WZa0bbX0Tda0kZa0Zhd0LXX0Qce0Sea0bda0jZc0ibU0fPV0fSR0dNR0PFN0XLM0fFK0JBJ0G9I0K4F0M0G0K0C0O070C04040004000000000000000I0F0V2N0Z5P0ZDU0YIc0VOS0lOX0ZNZ0SXU0TSc0gTU0dVb0iYk0jbp0ncl0kiq0oal0mbi0iei0ibe1sij0oef0nom0ihi0mrm0njk0tlm0ndo0mcn0lhj0jgl0sii0lgi0kii0ofh0jji0ljk0dbj0aYk0atn0Vim0aWk0Srn0Unl0Qek0Iqo0Rcg0Nnj0Grm0Ofg0Rln0Pql0Xig0Nim0Wvl0Lig0Iqn0Psm0FWg0ksm0klg0fmh0emm0snh0vni0rso0r/m0rtm0tpm0rml0tom0usn0skm0utp0urp0urn0vqn0tvn0muk0ozm0ryn0svn0v+r0tsm0ltj0pni0kqj0jnl0xwl0x/h0u/k0w+o0wtk0/wm0/ql0+tp0yvn0xuu0xwv0nuh0ruf0qnd0uka0tre0trU0sqf0spe0nsS0krT0noS0ovO0rzR0ruP0pqS0niW0qsS0szN0qzO0ouS0jsW0jsR0nrY0jfY0loS0knV0hgU0brW0YlY0YpW0bsb0Wrd0knX0niR0lsO0lrU0lkS0jhV0ila0kiY0ktg0jzg0d/g0Z/h0awg0f+k0kuf0mhe0kpg0k+k0ozk0s+l0t/l0vku0wrs0u/v0uyy0uzu0vyy0rzv0o/u0prv0r/u0svt0zvr0zvm0v+f0twi0vza0svZ0lwX0isQ0dpP0flP0dlL0gaN0cjN0elO0moR0ngP0iuM0jqX0oiP0ojU0hhS0lsP0opc0nmS0ouc0rpZ0tqZ0xpc0unZ0uug0rvk0mwg0kzl0kre0onb0liV0diY0rtV0rvT0q/T0uze0qnc0rpf0rqe0qwm0rtl0uur0pph0qsg0kqf0iuY0ryd0ota0psa0psg0krS0isS0joV0etN0iyL0d+K0bsQ0jqJ0l+M0klK0hmS0hxP0juX0hoQ0jud0fqY0frX0chU0WsX0ZyX0YoW0RsW0OjW0LqWmWlX/ZqZyUpa/TkgeTpfhTlmWSonbQhqeLorsMkurTnstYmxmXgvuXaxtZkyrZjwuZo+sae/tZqxpauxgan/bboyWbxzRZtyRag+Yadz/bl+xZe/vUsykLl+fKp+iOq/bOhzUNm/cPq+RaizechzcclzRgn/Yik/clkxUjfzKgkzNas+Jim/EWpzCdryBhk+2cjvIkm/Hjhy7lhyHmg+qgf+/lgz/Zb//fd+/YbxufWxxjXztnVxvoVu/iTzqbPyoaNxobPvkeOveYNrbYMsZeHtUYFnQeJpHWIrCRCp0KEr0PFn6OHo9LHjiFFlkEDkZ8ClTOEiQODiJOElKEEkI8BiCCDgDEBc6F4a2E5e0E7b0F5b0E4a0E2Z094a070Y0F5W063V040V044V003W010T010S000U000Q000R000M000M000J000N000L000J000I000E000F000E000C000A00060005000400000000000000000000000000000000"
ENV[53494] = "000000000000C000900210053D081B0B5D0G530J380I5F0I2I0E1L0N0M2O0T3Q2S7Q2T3T0X9U2P8W4aEY9cFYIYGdAZJf0ZQg5aMlLhMhKgNmKcJmDZQkPVLjVZPjQaJfSZJkSfOlOdOjVeMkUfMiNVKjHPIlKQIkJPIk7vLh6qIhHhLl8cFgLmHgJmGg7eGeGYAhHSFiKwKbH/qbBvuaGvubHtyb3u/a0kwX0izTAq/VCq/V2n/U0l/T0ozR0txS0stS0vrP0wsT0vjP0vfO0woN3ynK0wgI0qaG3obH1zaF0/WD0wQD0xQE0vRD0vXD0taB0vYD0rgE0mo80oq60op60ns70l/90iz70btA0e/50go50fy20e/10Xw20bu00Zn20ck50dm70kr50ks00lp00or00nl00nm00lo10lo50onA0qnC0pqB0ptC0xt80ml00ng00lX00nX00jR00kK00iJ00dJ00fJ00kC00o000o500mC00qB00q000s200sB00lJG0iHN0gSX0nNZ0sTf0pOe0jNi0iUh0eUi0hOY0kTf0oQu0pTv0kTv0iUx0oTv0nTz0mPk0kQg0gOh0gSm0oTo0nVm0fUr0iSs0oVn0jQf0kOb0pNT0sSY0rRa0hTY0kNZ0jQc0sQd0vUf0sVe0eOd0nVf0sQk0xXa0uYW0mSe0jUe0eRd0aQg0kTd0WSg0lOg0pSh0eRd0SQV0bNV0fMQ0cKL0WOR0MNX0UPZ0TOf0TNg0GUh0CUY0AVo0Cb/0Id/0Mh/07k/05f/0Cbr0JYt0PUm0JWq0EYv0MWz0MY/0SZyMLYvzVU//MRo+MKkzPTouNVnyQUiwRajtKWnqQXnmNXoqNgqrYanmXaqfRhtbUgnWTcqVWcqWVcpTTWsQQcpTXbqSYctVXdoVYjqRYXnQUepNTZqNVXpLZSpKbcoHYcqHUUoHcapMfWqUfYmUgXmOgZlSeZkWcVhXdVlbcSjbdPmYbQkliPj/iMi/gNiyfOiqbLgvePkuiSkqgOpkfNlegPoReTlLaQnXXPldYPkZXUmSXToPVVpNTTqJXSsNZUsOZSuPeUrWaSsSYRpOVQnGZRn0YRnBTOl1bPjBcPmGRSj2hOk3YPi0cPjBXOjGZLm3PPpEKSoGKTqORWpZRSubRZrcOUtdPToaROnrMUokPOpjPQpeNPoVSOnQORoSONnYUOobSRpVORqLMSoIJTtJOUqHQRo9MVsBJPoDPPtGRTuIRTs5STqAOQq3OVqBOQqENToFLVrHQSoMUWrGLQrARVrNOXuVQYtUQXtTNYpNObvLVYuOPZuTVWsSVQtIUWnDURoOOSmMUPlUVOk/VSn/UOm/WQmwWOlyVNlzYNnyYMn/ZQo+gMozfRmyePqvbOqsgUoscNwxkQnmbQrhbQsgdQukdOqxfJrujOoqiPpeiOobkOoccQmbmPobmNtXfRnUoSoVmMqSsRsTxRtOuOpRvSnWzPnfySqezQsVuPqOtSqNxTuMwSsO/SyS+UsVwRupuTujwXwpzUxXxVzUsVxonW+bqXzgqWzfrUzhtXyamT/fpXzemXxdiR+khVymdVyhaWzZWV+bdUyYdZyfWXwcZXxBZXz8XYxQhVtX+ZwKxXuPqVuJqSsHzWrHrWpNjXpNpXrHcZrLobpQrZrYhcrUsepTncqogYqksZpigbpibgtkceshqdpsoZtufcphjcsTgbuipbshkZvWkdsWyhqMnduDjeseuapbubsWteoZwZuGsZpF+cpJ/aoE/arF/XtSzWrQ/XtA/UnB/UpN+StUxSqkxTuhoVnbrUqfuUrc/VpeyQrluQrrqRqmdTpOkRrSmSsnbQkoaLmyhPqciNmTbLkebNmZYNkONKhQPKggXJfreGfshFckgJiceFcMfEbZgFcaYEacgEYUYDYPT9Tse6T/ZAN+c6Lxi3Mxe4Fxg2Ewl37td27rY48pUB6liI6kWA4jgC1jkF2haC2khC1thL1qgK4mnN1ejK6ciK6qnF6mlE5rpJ3aqM6WqI5XtK4cuJ6erI6ewI1qt85ntD2lvA0evF3UvA0es80NrF0VsA0Hu40Lw40Lu80Dr00Ao004m203a900a900X00ZS00pd00pZ00ia00ZW00na00WZ00kZ00kP00eU00ZQ00eJ00jO00VC00IE00NC0009004C00AQ000S000Y000Z000a000g000e000g00Sg40qf00gl20hf00Zd00Ql00ub00vh20+k00ob10dY20Ze80bi90ic20ciD0dcC0tYB0og80uhA0ijG0NoK0ajF0goF0hl21cj90LpB0XoB0psM5lt20tsH2koF1Vs60bsH0ct80fs70ao80Yp60Om10Ak005m00Ai402j007k000Y000a000T600I000S400J000J000J000O000T000S000U000S000M000N000L000B000B0008000600020000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000"
ENV[53495] = "00000000000000000L0C0O010K0007020g0H0o5C0O2C0P4I0h8M0k6R0Z5O0X7N0P7Q0X8b0V8U0VDV0WCV0ZEZ0aCY0cFZ0YEb0dHc0wMf0tOc0fQd0jQdhkUfcnQfajUhTiSfUjWfShWhRoWnPoXgmoVilpWjjoWkYmblWnZjWnclYkXlWmXmUycmQrXoNncmNoZmMnbmMrfpNqin/pjp/pgmvqmmwrnn/rorpunutvoxhviwdrkwbpx+Twm/cqmyZqmxToiuVvmuHrtuAqmqCtpp6uho8wio2+hs1smp3spp4jks5niu4ojv2ln/6oiy8ml/9liz9kl+8njw9nsw8lk/0mhn0heo0fcn0eYk0dOg0ZVd0fOf0hOb0hNa0hOb0eJbjdJbujJZqjGZhhFafdGZddEaZgFbbhGatoFZlpDYglFYYlCYbhCZZfDXWiCWShAWPf8UWfBUYfAUWgBUXd9TZh9TWi9RTl8SSq9URqETSjDRSeDTScCSSsHTQuFSMmBRLl9OLo9ULtETJd9aGaFeBdNiAoPsAkQv9jPw7eQ/5gV+1nS+0mR+0gW/0dUy0rVw0sY/0faz0aX+0fXz0mYz0rbz0pZz0kb/0iXz0eZ/0hd/0fXy0dVv0eWq0cXp0WSm0ZZ/0ZQn0cUn0ZWp0YZ/0eavAgZupmZuklYtgkXtViXuWfZvZeZuZfavmkYvpkZummcugkbuclfudkavcjfqbgZqWedqXfcpafaqbecmadcmacalZgZoVfaqOfXoIaboFaWoEdXnChdo7jdn3dgm3dfm6hel7Zem6Znk5crl1jtk0eqk0Zcj0QYh0Vii0Wli0Wng0Rrg0Zph0fkg0fhg0ede0ehf0che0Waf0aeg0VWd0WVd0XadFbecjbdchddahhcbhgcahjhZakdaTliamlkWjjhWhgjXbcgXZblTXZaVXXdUVVdUTTbUQScPNYiTNaiRPakPPVgSRRhTSRePOTbQJVcRDVZSAUXT7WTR5UQT1SVS0GaO0NKR0KIP0KGS0FFR0KES0DBN0BBQ07DM0EDO01BN0CCO00BM07BO02CM0BDM0CBH0TCN0HEJ0JBK0CAI0rFQ0gDK/cEQ/jENvhJVtgERrdFSrYERkVFZiYEWcVLWflbXgWKXZbLYTYMZOaLZOkihJeUbDzQdVqUcgnSddfUgdnTgZpRdZhZiYgVfWfXgjnbmophnohaimjaifkcveiZjbnZlZoYkaqblVorxSrgnNwflPocmPlejKjfqHsdoDxinFxekHvijJyhiJ/olM/sxEzph6vpk7yli9zli9zrh6/ug2/wf0/sg0/ue0yqh0uqj0vfi0tof0oyg0bxg0gtg0jzg0rkg0jqh0pvg0jxg0h+h0hwg0nzi0f/e0iwf0h/f0j/f0g/e0f/d0ktd0hxd0ptb0Tvd0d+c0Qwd0S/b0gmcFehaxkdbsheaoepZodqZoYmalXmaiVjZsZZZscXYuXfZsYaZpWhYrVdVqTTXmTVViRdVaSYUTSlTNUmTTTbVXRTUZQWTXOgUUNcSTMsSTKhSSVhVRVmTNTkQHPkRFPpQFvmVFipQEclPBiiQ8nSW5feN6YdM7SUM7YOhQdLdugHPnfOYsjEPvoDarkrblfbRkWhRqaWW/wslzndV/naWyjbYipgndxWicqTebhkkeiQekbgoldgqjeUihcRgbUUgRcShEVPgAZRh6ZTf0YSh9ZQg7WRhldTjlgRhjkRqajWkcgVmggSkbgWlWeVlqdVjmfWkifVkdfWjdeTiccTgcZShVaQeNZQdHZPcGZOZIXNaMaPaNZOcNYNZOTOWMSLXKSLYHNLZDKJX8LIV4RGW0NEV0SDT0SCS0K8S0H9Q0SJP0A8O0H6O0SPS0MEM093J086I098O086G050G044J000B000B0F4D040B0509020500070009008b9009500B100900060001004Z000500059003700000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000"
ENV[53486] = "0000000000003000A000H000O000S500Q300V600Q400K500ND00J800TJ00aL00ZO00bV00eO00cJ00bE00cN00cQ00cM00aJ00RU00IZ00KY00OW00SW00VM00VN00TS00MW00GR00LM00VQ00cN00ea00cR00eV00eM00cX00XZ00TR00VX00RM00LP00NS00WP00ZQ07bU0BdI1BbR09ZR48WR7AVR29WS5AaP5BcO5BdT5BfT4BgU5BiV4AlW4ApW7DsT8Ftb8Epb9FjW6Gdd5Fab8GZY8HdY7IjcAHmYAGpYBEsd9CuZAGtcCLrTCKoTCIkPBEhVAAfQ9BeT8CdM7DdM6AdP7CcT6CcM6CWMAPgS8DaU9EiV9EjR6EjR9KgUDQiODHkWEKmNBKhNLfnJEPnLCSmNERnIEToNDTjOEXlYIbnUGZjTMZlTHaiUMcgRNcgSQcrRMfvURjvWSipUTkcbWlfXdolZakncamiZbocYVmcWbobXYnYaZoUeZoViWqUhZpVdcsbeYsfedqdefsZabsUbbtQYasRYbsYWVtbXcscaercbdsdZcuaWetWXdxaXctbWfwbWcwXUixUUfxOQcxORevTTfxYTexZTcyaUdwaWczbZfvbWdybXgxaYawZddyacb+bYdwcXdxeZcsfdftecZudcbrabbwVmbsTmeuSjfsRldpUjcpVnzqTm/rQl/pPl+rPl/mXi/oYr/mci/ofl/qij/mieypjjvnkiskkhpljjflflcjggflcmficjckijbjhoYjfgWkkdUikjThgnQigdNfdnOierNdfrKdajOcVrKaUqNZSkLZWhFYXlTZXgnYXfmZWkgbXlaZZfcWYjeWMpgVYngWchhTYedSYkYRUfTRbeKOaYHOaXBPhcCNdgAQeb7MeX6Mcc6Lde7JcW7JgV4JdY1Jbf3HYd1DUb5GTZ2CQa6DSa1CZZ0Cbd0BZb0AaU09aY07Vb07OV04NX01LZ01PW00Qb00JY00Ib00KX00Pc00UX00Va00XT00bX00bZMVbecWYgcKVifITihFSggEQihBNkf8Til6Yjj3Xji1ZiiVblkVbliIbjeHYggDXibCXgX8YeY5ahb3XeX4Uaa4UbXBSeaQTeaNWecJWdbKVgfMVggPXfgOdiePgggThfdUgdjUbffaYfgaYchXZdjccegYffbdhabahbceeZVfbdajYabgYbdibbdhaYahZYekaYfidYemgbgihbfifcijdcgkbdjlZeioUbllKdjoGdimIbkoNdinQbhnObisIagpCafoJcjrPYkqRcirTdjsSehpQbkrQbhrQZfsOVhtKShuGTgvBSjuBVfsJUevNTi+SWhwVTdxXQgzXQeuWOlyWUgzVLkzvlkz/mky/hl/xekzxfnxyho/wim+vhmzvhn+shlzpdn+ocs/oepyoctyjblxhZjxfZoyfcu+dXszfWr+cWpzaVn+WUkzVSh+XVt+VTu/WUo/TRj/RUl/POoxPMq/QOizQKizOPjxJMi+GNj/ENl/DRi+GRh/KVizKUfzLRdxDWdx7Vb+5Xav8QgvERdsKVbsPTbrQSZrPQZtNObsIWfrBZcoCcbpKYYpOZaqQZXpQZXpPbXlRcajTeYlVdVjVdTlWcVnXfSnYcSmYdVgYeSkXhNjUdPgPhOjJiLfHdMgGhLcHlNcOiMcSgIZWbNZYfFWXYFXWbFWVYIYWZHVWaESXdAPYc5MYf6JVf3HUb0IUY0BVW06YV00ZS00bW00bW00aU00ad00ZW00ba00cb00cZ00bX00twJ2ypR0vdQ0vhM0keQ0hdR0YVH0raP7paR0gcQ0jbP0tlV6tYR0scO0uhVDslc2lgd9kidExtgO/jhLzcgPshlR/kkUzgfOqgTEheREidODifMDjgMDklKAjdJCdbHFdhKGfeJDfhJEedKHdeLEdhKFeZKEeeJEclKEcnLIafKIYfPHZkSHccQHeiNHilPGliPFrhPGqgQEsdPEscOEsfPEtYRDraTFqaREpZPEoVPDoYOEpaMFqcMGqZOFpaPGnTQGlVRIlYSHmbRFoWOFpePIpZRGohNKpgOJneLJneLKkhNIjdOHhdOFkcOFheNEkjPHliOHlhLGnjLIhiMGngMGldNFmlMFknLGliKDnhOCgmPImpPGoeQOmnOInkOGllSJhlVIcrYIijXHfmYHifWHlsWZhoVHcmSHYkTHbqSIZqUGYlVGdpWGkjXEkvYVhyYNjsXInpWGjrVHiqSLtpSGrtQGkoPHr/Vhi/TOhxRHmwPGmvJGewMPqvJFzrKEymKBvsOb+/PR//SIzvPGzyQC/xQH/wQE/uQC/wREztSUv/RJx+RCx/QAruR8gvQ8hvPCrvN9vwLBuvKGsxIKlwKDfyKFcsKHluMJstLGpkKEloK9kqKFevLGTtLDcoMBZzLAcyMDmsLArtC2pm50o/6Bw/KCer70mm20an00jr03an00Zi00Va00efIIkg32Xj00hZ00dY00sd80iZ00iX00gO00bV00iZ00YW00RQ00TR00QR00UO00KV00KS00KS00AT00EQ008G004J001C000D0004000D0044004B00220003000600060000000000000000000000XB00W200O000L0008300F3000000000000000000800000000300000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000"
ENV[53487] = "0001000B000G001J003S001Q006V086U078V068X0CDY0HCY0DFZ079W5CFa6DAV679Y6ADa8BEZABHbBHEXDH9VFLBUGO9SFR8SEL6RHJ3PKI3IOK1ERJ5GTN3AVR47WO77XZ57YY97adA7cZB7bf67bWNI/zjQtkoKtdlLqehLjfmMfYjMaWeQtcmTmblLgdnLohnZshnNqYoLpakNyiwcqkyUgm+ckgyi/t/owc/puf/sti/v/j/twfsjokohhenejdjehgieihgdklfbgedgdZdfdjfhfdfefhfhddghdhgfdgfhedfddieebnghbkhjZchiYmmjZhnjcZjiggkijjlhmhlhqflgrgmerbkfsdkgshmgsYoeqVpfpcmfoblfoVkfobigpaiipbjhpZkhoZmglWljlXnjlWnimcmgoZkipbmipcmjogkmoijknfglleikjhjiibjhidkgidifhgkhkjkijljgmihhklinikhhnbiijiigmkigijghnjhekhkfgnliolmkmlknnkkimklijmpkhptjenukilujeitikirsjurtfnphYlohYloiaupjZmqiYnrjgnshkitmjzuufxsmmstilpsggrqmnroiupnhlumhovm+o/q/e/olkylinviijufigyhouufgzpgevlefw/o///ll/yniywmf+yne/wli/sof/zme/rmhyyowv/mhyzmdv/mcnrmaezlblsjctxibvwgbuwgqpxehizgfevfjetgjpwhjsofhmpgdkkfbiuhkZthfWuhdbohcZ+gafwifpyfZroWTqsQPs/bkv/dVhpUMnoPKkrNTlyOTfvOJfiJKaiXconhnqsUSnoSNojLMvlWM/ncNtnMJvfMIpcGLqqNRqlHJkjCHjeDHgjDHjhCIjjAHXpBGfj9HYkALWl7IXkAISg6IRg6IKe7ICa3JIZ4KTd0JWW5GVX3JUZ5IPV4KRb5LTY5LPV3L6V4LES5KIR3IpfbI/fPH/ZHHxWIHtYGHifPHniOHYaBGddBHTbAHhdRSldULgcEIanEIdeCIdWBHffBHXX7HTW9IQd9FXVPPnWUMcjFIYcEIZdBIaUMIsVUHgbEIlXEHjbDHieFIvqLKflCIjZBHhWBHghCHjbCHZb9HfY8HWTAHYY9HbaBISX7JRc8IRZ5JTa4IWV7HaV8EUU7BQb7ATT89NR6AIO68MQ79SQ78TQ77SW77RV68ST77RU67QX99PTA8NVSKPdeVXdhNceeLZecIfdeGabZFeYcGZYaFdbYFbXZFVYXFdcaFWfUFXeWEbhVFThUFdZSFakTEfhSFZcSGVgRFZiQFTgTFUjPEQjNFWhPFRdPFYeNFWeMFWeLFXiNGQmNFQmNERmMFUiKFQgGGMgKFPXIGRcMGUdGFSiHFKaIGRdHGSeHFbbIFbaEGYbGBUgG9RiI8SkI8RoH7SmI7SkF7MhG7SmD8VlE9XhG9WcDBQeDFNdHPUfKVZmRbckVXeieUdeelbal/Ycm/XZl/Yak/bbi/dWfyfXfueUdreXbodZYmbbWlaZSjYgSeZbQdbURdcZRYdXSVddQUeYQQdaQQbaOPZePMigWWcfVNWcKLhaOPrcWMjYOJgePKqeSKdcMIgbMJndWLhcMHdeJKqcSLmdKGfZMHlaUQiXLHaeKJenPMhnSPelMLfaRWfgUSZiMJYiJIThRRSmQSYfOOXhIHVgKNSgOSPZJVRcLRVeTXYcQZZcSfZaWfYcTfUaUhQfdlQkgmViZhXacmadbnaefpZdgmZYgnXdepWffrXonuVpluVgltXgksXpnuUhqtTfnsXaquahnybwyzctsvZmrvToquNjqvPjsvTdtuYfuwbbpwauy/Yv/zat+zau/+aq/zakz/YhyuTlurSgptTqwyYppucmmqeplpeniocehnZghqVpfoSjgpTinsUhfqVfdqUgeoSheqTmbpXmerbfdodbcodffpaiZpYiZpVhapVkdpYfXpWeYoVmcnXiYoYlmraibsbaanaccmbdaqagcpabdobeepaVboacdqYgZpXfYoYbaqaZXoacerYZYrWbbmVfYqUcYpZdZpcdXpddZnfbbrgaYnhaWohdXphYbqgbYqgdcofbZqecXobecoXeZnWcZmZdZpdXZpbYaqYebnWdcsUcXpTecqYhdodbdnjhcrldYmledqqoarnieqmeepvhgosdcpqeZpwgdrlmWpjearmkcokfbpfdZriaXosWgpsfXokgXptifoohboenapjjdppoareldpngasfibonifnikfqhfTmkhShggXiikRhinQhgnOfglLeioKhjrLfkpLfjqKbhqKVeoJQcjKPdwKLdtIGeuIDgoLBivH8kyK8lwJ8lqF7htH7cwF6XoK7Tpe8Ulj7Tnp7Vjt9Zhv7djrBgpq8gmrBhiv9jsqBimvBjmsAhxtCe+tCcvs9drqBbgvGbovBefyEikwEjhwEkowEjiuDkkzCkcyCkiyCjrsAkrzCmrwCnp+FnoyEmsvCkpuFklxElmnDimyDchyCVhyCNfzBNh/AUhtAaks9Zfq6ahl6Zho6ZZq6YXs5Xbv3Ueq3PRo1JXn3JTm1JSi2KUk0LSh0OXm0QXk0RLo0POg0JMf0DMa09La09Pb09JY09KX0AIR05EI01IN00FG01GD01D300A700810060007100A0008000G000A00090007000A000000040000000000000000000200000000000000000000000000000000000000000000000000000300040005000200000000000000000000000000000000000000000000000000000000"
ENV[53577] = "Z+Y0VwY0VrW0RcS0ThS0O/T08zS09/T05vQ00uM00xD00q700d500e000n000y200t000n000f000V000b000d000d000Y000T000U000P300KB00BD00HM00HN00QV30UT80SR8Onf8Vyh4Sre0Sjh0Peh0N/s35/r22/v73ysD0yyH0/yM0x/P0l/P0o/S0/+Q0zxH0vwG0oxC0krF0msE0ju90br80guA0wwF0wpK0wqN0vqT0rxS0vsF0wlF0rfE0kd80ec90aa80XZA0ciATujDV+k6Usg0Tgj0Rdf5J/i34yf94zdB5ueF2zcJ0uUK0mQI0XZI0fRH0zUL0uTK0peF0iPF0YYE0dU80dY70dW20bR10Va10VQ00Sb00RR00Mb00OU00JZ00JW00CW00FY00CU00FZ00MP0Xze0RtY0Sod0PZW0Ptb0C/X03/Z05+Z01vW00/Z20zS00na00eM00mY00vO00zX00wQ00nU00hT00bR00eV00hN00fW00YK00DW00DL00EU00FN009S009P005O008R003L007S000E0H4B0lUD0taE1xXD1rWA0gdG0UdE0VfM0SgI0YeQ2fcSBeeU8ddU8cdXBZiVGYlYHZkgKbemPajpUWimTVWkWUalYUniXSjfQPZjROYmSdmjT/tiU/tlWnuobfvrdfwrcSqmfUnoiYqkkmulk/plh/pkdzoggzepktimiipnkdtohdqqpkssro/unmyurkswqivuujtwrkrulkptsituvexxyfrpmfsohcnthemweglrefpvdfsqhdyskuxuf/sxjwtvksrvnrxystv/rvoysux/snvytwv/s/uvpsrsnwvpkpvrilvmhlysfo/mis/uhvyqhq+qiqrtgptwkosqjorukkytiixwiksrilpsjmpugnlqhikqfekriftrjjkqg/ttj+yukrlrn/xyoystltvrnrwynrozo/vwr/utqzruvyvwxrvvvkowzpsu/rxw/ovz/lqy/ju+/mr//nu//ns//lpv+eux+euy/is/ylrwxmvytnr/wnwzvktxwcs/vMuyxNp/+ys/+/puu/qupzrwrwpwprntpmltoknsmiiqqoiunzfvm/hmcmhjfnjjerihhogdfmgfenifhmhckjgfniifkeefocningjdphihnljjnjmkneikoelfmgpjlgskojolqkjjqmkjomukrltnolshskommklorkoqqgnmoenkpbjkubjnwmmporlopxkorookrRilqfhmqkopnfmnkYiosSkhodelsjlkrimlqhhjrhblohfjukijojfkrlekpkffoleiphciufeivXbgiJeagtgdcqbZdwgcbzddYwhZSwjYRsjZNlefNZcZLilbL/hWK/iWGvcbGwoYGrsXFgqbCehcEefZGYsbGVpSBbnVAeiU9brT9apT8alT8dhVCcpUBbwWDamZGeeZHepWIcucHXpYKLuaFQtcIVufIWwZITtYHQwdFWraJatXGfrbGhrcJhjZGhsYKhoaJfrbJVoXHSkcJWqbLUkaLYzcJdycLbxbLUueJVthKcxbKcvcJdtdGdqeKguYIgscIhveJfmaGgoZGdrdJcqdKagXGZcVDZnP7ZkJ3ZdQ1XVJ0XRI0VbF0VcG0XcD0WbC0XP80YZF1ccN6iYJ0aYD0WfG0XjF0XfF1ahB0afD0acR6gbPBjXO1hRH0jSF0hRE0dLB0bLF0bPB0aRE7fYJ5eP80dWC0jgC0jbD0fYC1cZ70XX70ZWD5iTN5dSF0WYD0bbC0aU80dQ70gW60dP80XM90RJ60PI20RI40ON50NO20MM30NM10LH00PA00Q500N400K400I100K000I000G100E000aFDFjWTCbL41QHC1bcA3abC0UT50TX00PQ00PMPEnTWElLN4RMH3ROG1ZHA0YBC0bAD0a790bEMJeXPBZO71RPC3XhA2RcB0MV71OZ20RS00YQUJaRL3RIF4JaC8MVB0IK80MT80TSB0TF50NH00GF00CA10JE00OB00O000G2007300000010004000300000000000000006000WOK0NN20A900fP60eM00YR50XJC0XX90VYK0TfL0RYK0HaN0SWR0PRP09RQ0DhT0McQ0ddS0UdJ0NWE0jZE0gU80WV60bQD0VV70RWL0ScI0QVJ0RWN0PXR0KiN0RXQ0UbN0JVN0FXM0BVO09PH0JKI0GND04KB04N405G600K601K300F103C300L300F200J100E100J30GFA0UVI0LH00FC00hG40eE00W930Z100U000NVJ0MW80GL00HN00DT00CW00Dc50AcA04N10ZWK0SQ10PP00kU50fX00Wb80cgD0VfE0RiO0PiK0LiN0aoM0WfN0MfK0WdI0WeF0HeF0KX30Ie10FY00GY00GX00DT20FT90JX90GZE0GYI0DZL0EVQ0QVO0JPT00TP0BhU0IZO0FcQ09ZO0aZP0PcF0MYB0bPC0gOB0ZQ70aVD0VJ60OR70RXM0NZ80JN80NP40EL70DQ20EM707Q208M90ZUJ0WL90NH00jH70hJ00U910XM70TK50KQ40TYM0NWK0HUF0gSM0iTE0bVK0QUH0VYG0HXB0JTB0JJ20LJ00FH00JH00BF006F001M000G002N000O000O000RB06Q00EX30EV10IY10IZ60ReK0MV90EO70XN50YM50SK80YOA0UPA0SQC0YZL0UZF0RYF0HeE0CYG0KdG0LfH0MZG0KZK0VfM0PaG0UVG0dQH0YRE3VQF5PWG6QVE0SSL0QZH0PRE0dSG0XUE0TWF4ZRF4QXE3MRF0PRE0KRE0GVF0QUD1PWD6MRF9LU89DP49DF7AIKC8RMKBOPIAMTO8WUSBXXV4VWW4dZXCfdWHfWRIgXNHjTNIeVNIrXNGnXOJbYPKbfUKfbTKceQJfaSJaZRFgbUHjbTGfcTHbaTHidWGgYSHlbUKnfUHieSGfZRFiaUDfYTIeeVLhfTLhaTKodRJjbRIddUJgfSOgXRPcZROaaSKZcTGdZTHibSGeYRIbZRNYYQNdbPOcbMMbYQFdbRLgbSKjbUJdfXMedYKebYLcaVEeZW7eZPCgYOHjaPLmdRKhaQKjdXFkdVAmgW9kjZ9jhWHjjYUejZUZkYWikaXnlXSmjYNhibDdjYCjkaEolZInoaKolbLhiaMnkbLqlcIpjdIllbIokcFpicDnld9noeGsmdQqmbLjldGrlfApld6qoeHspfOpkeOkofJqnd7rqh4vqg0smgAuohKqofPpoiGmogJkndQpmbSmncNmodGulgIwmh9ork8quj1urnAxvpJuvnQsuqTyumTuwpMrzpKrupF+xqCxwnMvxmUpqlXqrlYtvjXttkYyrlV+rnTttmSpuoRorlSptlPvtjLwunKyrlLyroLzsnJyumCttoLrsnMwypQ/uqO/xq8/uqKyxqQxxqRtxoKnto9myoEtupKswoLuupMxomJ/tn8vrl8uqiLtqjPtogSuqeUuuiTrtlQuvnQztnOuvpNttlJwunFywmFuxmDqyqFtvnLwxmJrtnLtukQvsnTuqkXwwoYvvqUquoLqvp8sqoDtqmLstlItslPntnRstnQqwpTrvrVrvtTvvuVwytQqzqOpwtLuztNqvtRwwrV+usVqsvQrtsJtxsFrwr7rysBsus5r+t7uurEpssGnwtMouuPpvrRiusSsvvQsurQu/uOsstP+ysGzuwCrxtHvtwFvytFxytDxxxIr+uJrurMmtpQtstUyuvZvttbuxtWrxuRpvyQnuwPnwvQnrsSpuqSnrvRnsuStuyTvvwVvvyUsxxUuwwRqxyNovzPov/Jmu/LquzNrw+OrwyQkz/Tpx/Wsx+VvwyUxv+Qvw/Hop+Dmmm9gdj7cZe2UVg0RTb0NVc0HUc0DZa0CWY08Yc06de03Ye00Zd00cc00Yh00af00Zh00Wc00cZ00Ye00Wf00Ub00TY00Rd00Qc00Ud00Rb00Xe00Vd00Xb00Xa00Ua00ae00Vg00Sa00TZ00Vc00Sc00Va00We00Yc00ae00Zd00Wc00ad00Yd00bd00Zd00af00eb00Ub00Yb00SZ00RY00Sc00Te00Sb00Wb00Uc00Yd00Yf00Yb00Zg00bd00bd00cb00bc00Zd00cd00dc00bh00ah00dg00eb00ae00Vd00Xh00Ub00Pg00Ub00Tg00Yh00Xg00Xd00Yi00Zg01Xk00al00Yg00fh00Xk00bf00dj00dk00Zg00aj00aj00bg00bj00ek00Xi00Yn00ak02Yj00gg00ak00Wc00Zf00Yh00Tf00Re00Rd00Re00Tb00Pd01Od00Qb00Rb00Tg02Rd00Ta00Pe00Rc00Qd00Uf00Tb03Qe00Sg00Sd00Od00RZ00Qc00Tc00Re00Td00Sc00Sf00Tf00Sb00Rc00Td00Sf00Sb00Ua00Qc00SZ00Sf00Tb00PY03Ta00Qf00Tc00Ve00Pb00Sc00Pc00PX00Lc00LX00KV00MV00HR00GS00IS00GP00IU00DU00FS00HS00FR00IO00CN008L00BQ008Q00BN00AM00BJ009I008K006H006G004G003F005I001B001C001B000A000A00040007000700050001000200030003000000000000000000000000000000000000000000000000000000000000"
ENV[53578] = "0000000000090007000E000E000F004I001J004M007Q008T01CR0BHV0IDX0QBY0XDX0bHa0cMa0dPZ0iSg0kNd0kQe0aOf0dQh0fTk0gYi0dTj0cVi0mVm0iWk0pek0odn0tdp0uao0raq0tfr0veq8ugrSwgtFphuJuiyLuisAoerAwhsHtds7pjs0gdt4mgt0mbt0jeu0ldv0qeu2qdv0uqs0yrr0xet0ynw0yix0/my0tky0qgw0thv0sey0rcw0lfw0jgr0iht0mjr0lds0lbq0iZr0bXs0ecs0can0abm0YZp0Sak0ZWk0bZg0cRj0gYg0jZh0iRh0aQd0XMb0ULc0UKc0TJe0TId0TOZ0TIa0QFX0NIV0DGV06FW0BGYRZJbmiJZnXDYXbEYXSFaYWGbOLMbOXKdLUQfMXRjHQRlVNRifPPnkTTkhXVpgXYmgZVpYbUnhaapmeYsjeZrkfcrqkgtspfvsqfuvjgtugfxwifvxifxutjwvtoxvrxytnzypny/mv/+msr/qgy/rl//uqz/sxx/uur/swx/yzz//yswwtxxo/zxml/xxuzyxp/xjp/ytz/xt//+q/xzq+txw/vx//xvv/yxk/sxr/mty/pv/yjtwtiunzststut+wuuuyusmrqwwznvvsksosmwhkorrikrtpornilsfhqspgyrujsqtftsmjuslownqgyqtixntbforinkunqnwgvpuftnrmqmoUhkkpokoolionqjsTrjreqitksmgmtltZvjxcpi/hfiumpj/Zwj/fwgvq+jqixksr/mqs+nnmpnoooozuoq/wrp/qrs/pnsxXpqtbpqtcsqwhpnuWlmiikifQiioWcineZhpXagnSbigVbgRRdhUXZgSIdgJPejeZYgjdaehTYggaWeeVWeaXbgUUVfVVbeVVegRPagRTYecTSfZOXcZEbeaYZeUbZeIebfOebfRaZjNWbgEeagRcZfSUafTMVgTWXgKgUe4iYg6lfhAkZi9jah7hXeLgVdKWVfIZRgLdVgFhVfGiWgEbVgIRVfeaWfadVeUgVfMgWdLeTdUbVgedZfegefWedeMlVeHkUeDfbfEmdfPhchFfdeEdfgHeedDhdfFjigEfcfEcbgGXSeKVScKYbgFWadCXXbFXVcIZXeLfaiKdXfKZWdJjZfHiUgHkUdEjZeNjUeKnTcPiUePdOeOYPfRVRdPXReTWRaPVPdIUReXMchaMWehSTdgKVdbTRcfcWfVXTdVaVaceYcfdXcWeWeXbVdbVWclYXcbRSbaOVefQSafdTdkeXbcYUfPdRfQXPdafXeUeQefYQeiYQdoVQcvXPbzeMb+ePezcNYvbKYxYLXuWPWqORXqMUZrMPbrNRZnNLdpPLcuQOatTLZnLOaiVOchTJbjVMcobKboYHZmOKepMNZkMKdfHIbjKLbnSLesZMbtWScrPVdjVadhYZgpWRdrVQcpWTcnVQhcOPdTQLcgQLaqMIcrMFcpKKblIKejVNdcULasRLcuWPclQRcnWRZqUQdjVNdnYMcxaQatbMejbLeSbMedZYdkTbbkSXbVaRaobNbtfXbjhXadWYblbaetXXcreXfnfagmhahqfbfrZadsdafpiagsdZgqXWdpUQajSNapTRXuSUbqWWarbXbjcVcRcYecaPbmRSbrZQYqaPcXZJddbMbjYLckVNcsVOfzQLb+NKcwHLdsDLbrEKftHIcsEHci5KbfCFbgDLabHGcfHHasBJbvIIauGLZoFGYoDGZrDFarGFbiFHclDNdjIJYcIIdaIMaqDHatOJcrSKdsQFevMGcoREbvQHayKFbwOFYmNFajMGYiOJcgMQacNPbcTQcZWTfcaWgiRSggcWfkYVflRRdYOUdcQTbfXUfcSNcXPOchRNdnKLcbINdVGMeiHJcpEMcpHQdkKRgeMWcdWWdXWUeeVUbgVSfjcRghYXeeNXeZQYefYYfkVUdeTZfRVYeTTUdWPXidUdekZagnaeitcdhnXbhgXZggfYhqgdgrbefaWdiiacgoTYcoSWasUWZrTVZmaUaqVVbvaXcscYedbaeUZYdRIUeZTOccTTcdPRaVNPbTRSabVQbeUSabbVegbQdhQQcbIOeXLOfbMMedMOcZENdVGPeiHObhFNfd9NfbFMbZFNcCBLdP9MceBLaXFIaLELcYCKgmFNesUQancMbhcPbfXNZgTObfaOaeaJZbYVfbYRcaXTcbYTeWVOcXgJcTcJbQUOdbXJbdWJcbWKccXQbfXOdeWSddVKbgZLfcjKbUcOecbKcbWOacZOdbXObdXNcdWKbbaSbYXPfVXObSYPeSePgVfRdahRdZfNdaaNedZLbbXKaWRMfRRPeUMNagIOenRNbqWLdgSPcaVLYiZMcmTNZnUKdlQKcoPKZtSIWuVJVuUGUrSGUmUEXlSCRqQERqPCQoLEOlJANjEALlC4KkI5LkI2IoF0HqF2MsD0LuF0NxL4IyK8IzA1Ky64MwE3KsL1HlK1LcC6Kg82LlF2IsK2KvM0MxJ0JzC0Kz42IyB0LxG0FwJ0HuI0GsC0Fo10GiE0DbF09cA0Bi20Dm707m907l607i306d305W004M105710500030004200000010002000100000001000000000000"
ENV[53299] = "00000000000000000000000B000I000U000V000a000s000/000/000u000z000/000/000/000/000/005+009y00Cs00Go00Mh00Nj04Se00Oi00Va02aV00jb00hW08lb09nQ0EpX0CrS0HvX0DyY0CsP02dS06dU08gR0CoZ0ErY0Ipe0Hvd0IuZ0Gzc0G+X0Bxb08ya08tb08yb0DxZ0D+c0FpZ0Gvc0Isj09nV07ka09lW0BoX1DsiEGrVJKufMNvaNSyitnzf/m/hnk/fpi/iwu/ory+mlxxkkw/ny/xol/eijxffjsfbfrjfgqhgeljdinjekrkj/ymg/wmd/tmcysnf//kn//pk//liy/re+/mnu+lhrvihssngtufkxolksnfhookhppemwpeimmgisjlermdertgetuccmyfcl+cbq/fhhxaamtbcgpYaoxahjmSgbiQbXiPYpnOZ/nRYyjLU/kFVymDayqAYyo5Utq3Rpq0QfqIUWqDUfn7NZl6OYj3OZg0MWd0Mdi0QRg0VOX0NLW0JGS0CAO0A0M090H080G080G050D030B04080304000200000000000000PH00aH00RG00WH00aU0DSd0HWc09Ne00Xn0MTl0NWm0GKl0EYl0IMj0OQh0KCg0RNgLpzmPrvhBbqeEdocEerrChpqHhkpe/lsMmtrLiotHllrFflpFheqNtenX+IhLh5gGlaiFesdEjhYAdkTAcmcHchqEjimGfWlChdmDfjsIeVqEiYqEdYq8gixCjcoIjKhDhBgEbrk9gziCcogFZndCgqlEcmpAfhmBdgiFbfoBfgsCaVo7bUn8XbrAZSq8fYg7YJe2Ych5Wvi6Toc4TnX1Kjf0Tjp5Xjm2Qgk0Olq0Raq1Xgo0Qam0Mak0Mcm0VRc0QNZ0KAX0Fte0Iud0Cna0Epb0Ghl3Vhm5Sek1Jcm3Fnu2Rkt7Tgp8Nio6Jgl6Nlk5Ufc7Mgf9Gij9FxlCBpiEBsgB7skDOpsDTsuHKrvEGruDCrxEQruHMotKGksHFhuIUfnIUgiFMhdDIqiFEwlD8skB8piC5nfBKkgCIkjPIdjH3gmBJUj7HXi78Ye71bg3Gdf3KaX0BZZ03dY00mY00dT00aQ00YS57Wc7EXYD4WbF0dfD9VeEETeI5RcK0NeL0MhPBBcV5EhX0BeY0WoT0Uab0NZc0LYe0Jbg4Lak3DZk0Bdl2Gfk98gkC4ch80UY02RY01QW00OS00JL09LT0OLP0FMV0FMa08MY07MU03LH03KJ00JQ06KT00GU00DV00BW02Ga007b003P000I0A3Q0D0Q030D000R025Q017M048J02BL09CQ00JV00IO00HM01IH00KC00K500JA04JB0HIE03JD00OC00PF00PC00RF00Q107S000Q000NXV0LaT0I900JJ20G9007500840IF40GB00AE001E001E000E000F000I008N000L020J000H000H010C040804050003020004000600040008000703050005000B000800050009000E0008000C002A008907D802K800PB00W600cC00dF00cD00dB00ZB00gA08g509h70ArC0ByH0BuI0GpM0GnI0Gu50Dv90Aw806w90A/D07/E0PtI0VmX0QhD0Lqg0LeO0PcD0NgF0OgI0RhC0KiE0LbI0DdF0HbD0DYF0McH0GXE0NRI0HWH0HjI0NjF0DdI07fM0CjI0AiI00fM06eP00WM0CYR02XR0JaOG8gQJ4XSFCYOCAfNDGcRGIjSFCjQD5mWD9kRHKlSIWgRGReWYOgWXQoTVOeSaRaVbUfXeTlTdWjVcUbXeVgRcYfVUTXWEaaTGcdRDbNUBeNX2fIT0gJW0gHT0jLW0jPT0iHU0gOY0dPV0eMT0cOY0bOb0fVW0hPZ0iTZ0kSU0iTW0kRa0jXW0lTU0mZX0mVZ0mZZ0maZ0kZY0jVZ0iVX0lXY4mZcGkZZUkUYaeOYdUNahXPVhaHYjXGYjbKUhaFViYLYgYKVfXLUiYNXhcKYlbOVncRXmeQWpeRYofUTmfUUocaanceYndffnbgklbYemZannZdfkZd/kWeekWcajZcbjYaahVcZgVZXhSRWfSPUdRUWcNTVaORWYQQTVOQTQRSXKEMVFHNSAFLXAEPZA8MSAFNXC9JVCMKTBTHSDRIWDAIVCBDV87FV5DFX56GW50IW80AW84GW8PBQ9HAR58CZ048T057R00AS007U00BM079P00AM0CdW0A3G09AI00FG006E001C000F000D000C000B000B05050005000B0005000300060007000000030000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000"
ENV[53300] = "00000000000000000000000000000000000000000000000000000000000000002000700030006015F011A0016224F368N085E67ALC67Q797UF9AOFBCYFIEhHEDcGFFZGIKjPLLmLPKiULMgWNNmTPIsTNNqZORhZOLqZPLlbLNraPPnaRLqiQMrkQKpmWMnrXJqvVJvlWMytUIrvVIwxZLtzVNpxXIyzVM/yXIxvXGsrVIywYL/sWG+sVFuxVJx/YJx+XIqwWMmtSHwqWHqsWExsQHyuSJ+uRKyvQF/wRK/tPK/uQHyrQLuqQKwsPF+vOIzxSJp/QEp/QDpwQGj/SJk/UHs/WKm/TGg/YFp+XHrvVEsubJjvbFnugornUSkmWZltafotWnoqUmmsaijsYeptfjkraXjubRkrgQfvaPhucNhrePktbUnraOtrSJnqZKopUNnoZIinWGenTMmqZQqoaKkrVLgtUImtSIltdHnsZMopTHipSKpruQnqSIcrXGYraLkpYIhpQJgoSFfiQHgbNNdPLIjSKIkOONdLQLaLSKcQzdeJsWhOgKdLfLWJgLeIfEcMXIaIuRgLUJdKUJcQVJfIULeKUKbGOFZKIHVJKMZFJEWIHFUFILOMJMVIJGTJGNaKKIUEHHPIKKPGIIUBIFTDDFWBHEYBEIYFHFWEHGWEFGTFJHPHEDZAITVBGMTCGGLGIFTQVMKNTWJYiVGVbbAelmJYeRBlth1ileAqxn0lld0iqq0lth0coY0jy/0drg0ovn0duc0ptm0euc0rrm0drb0qrn0dpc0gkg0aec0Whc0dgh0ahb0hmi0Wid0hkf0Zke0ild0Zjg0hjb0dji0cga0SWT0Vka0Xla0Zok0UmY0Sje0TQY0ZWT0aXU0WSV0XTT0UIK0UUO0QLJ0NQJ0MLJ0JHH0INL0JHE0KNK0IOH0ITI0KYL0JaR0GaL0MaR0LaM0NYS0MYK0GYS0FbJ0KcR0QYI0JaP0GXK0HXQ0JYK0FXO0HYK0HWP0JbK0KbP0NbI0IXO0JdK0JVeFVm/0Whj0Sje0Zco0Xnf0Whj0Udt0Uaq0Reu0NW/0TWW0RVU0QVM0NOM0PWH0RXK0NZD0MPI0ISB0HNG0HQA0GMH0FSA0DLF0BQ509LC05H0001000000000000000000000000D0IED0RcR0TgT0Slf0Und0Toc0KaS0TVY0UXW0abfCUfi0ehd0ZaW0ZYV0cgg0ZjW0gliIb/p0irh0anb0jnd0gqe0fnY0hnf0YfZ0RuW0N/g0K/X0L/e6IzVFD/cMA+WQ6/YU4wVb5zTf7xWh5xPi7+Wk7vMjDxWgMlGeTfIhNdAkTfOnPeHrTdPuOaJvVcPvPWIvUbPwPXGxWaPvTYGuWbOsTZEvVbMxRXF+RZN/PUE/WVN/VVF+XXOzQVGyTUNvPQJuRSNrRQMqQKQrHIXtEEbwICivI9fsH8dpK4hnH7omH5slG1plE1qlH3tiF0uh91+k70/m80/l60zh30/h90/iB0/iEKzhAGwlAEwm9QzpESypFyvsEGpwHNnwF/+vCdnuEdrwKciuQVfuOVluNSnxLMkvHYbxJLawJDfwKEiwBBitB9bp87Ym75ZlF1ajE3ahC4XjC4Ni93Qi61MkA0XkA0Mj50Jg10Hd00Lb00Oa00IX00FW00FV00HU00MU00IU00FS009S007N00EJ00CG0036000800080007000C000H000J000K000F00080000000000000000000000000000000000N000M000c000Z000c000m000h000k000s001r000k000p020m000d200c500lA00i400UB00bF10dG00VG10c440d250X520YF50ZE20ME80O540WJ10X760R040JA60WD90JIB0NSGGShEgOrHhNrEEKnDW2lKX0XJH0qKR0qGE0kLE0oKB0oD40nI60nK90mL10lH50kF30mD10jI70mL50ZK30fI90pM10kO20VP20cO50PP50cP50cO70WN90aRB0hO80dQE0cWH0fWF0eWH0iYJ0aVE1dVE2lPG1kQF0oUH1jXK1mWJ0iUN0nSM0qVL0pXK0iaK0pXL0fSH0mSJ0hSI0hVD0iSF0WMF0bSC0lNC0hMA0cO60dN70aK90dNB0dLA0eO80fN80YN50ZO50aL60eL80dM90cM70bK60gI30bK50fJ70VL30VK20WI80PI40NK50QF50M900SC00HE209E00J900N900EG00KE00KE00MG00DE00LD00CB00I900J400D100B0008400F100H300E10040003300500000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000"
ENV[53680] = "000000000000000000000000000000000000000000050004000A000B003E086G0H4F0I5G0N9J0SGM0SGK0XFK0aDM0PJN0LKP0OGO0WKK0aGO0YFQ0VHV0SJP0XIU0cLU0eNU0oYR0scU0tfW0ubX0ohX0bWY0dbZ0kiZ0weX0skW0moV0wgW0jxR0twW0ckW0lpW0ssT0+yS0u+b0miY0loX0geX0ORX0SYV0akV0efU0gZX0YXX0UYX0MVV09NW0BKY09JX0IMY0RLU0UKU0WJV0XOX0aSV0cRX0gOW0WSa0MPT0ZOU0gWV0kbW0jRV0kUU0hSY0cTa0gSX0fYY0nZb0veb0/gb0/qf0/mf0uec0qfc0ojX0piZ0+hY0sla0thX0+ja0t+X0tyV0nqV0gwX0mva0+/X0tyX1qgW4rwX4boZ4UzY3auW3llX0ngW0ifY0hfX0YcZ5amS7fgW6iaWBpeaDpbW9onW9lpUKclZKNcaFLZYAIbbGIZdLJYcMJXaKMZbKKZdNFYePIYfIKZgDPYeELYjBHbiINWkMIamLJXnPGZnSIWoUJVoVKXrXKZuZKZsaQZuaUZtZRfuaSbuaQbvbXbvZacwWWbyTYdxVWe+aYf/bZg/aZe/YZf/Zaf+ebd/ged/ecfzZhdzXfbzagbzfgeydgbycihyejgyglayejcyjjgzikfzhgcyedbyffbxdiexfgdyfccwfdYvYcZuabZtXXZtScZsVYZsVZXqUZYsQXVpMXXpPWUqMVUpJTWpMRSoNNTmOPTnOOUoQNWnQMUmQOWjPQViKNVjKOUhNPZgOKUgRKTiNMVfLJWhPNZiNMTfOHWfOKWfSLXfVKUeTLYfUOVbRLSdNIXcLOUdLJXbKJZdQIUcNKSaOLUaNNSbNNZaNPZbLTUaNWWVRZVYTaYWSaUVYPZXQNOXKJRVLMWTGTQXIZOVJaQVNYUSNbQbLaTXMbVZJmcVIpfXIskXHxhTIvkWJlZWLkdXLkiYJvgWGthYFhrZEunXFlxaFz/UDlvXDm+THj+YJxxWIzwVKmrYKnkZJZhWHbgUJdiWFieVEfgYAgdTIeYXMYZVNRVWNRVTMKXXNIaSOMaUJRYZGTWaEZZYGbaYIebXMiXaKmYYNfcbJWYWFYVcKdbXFieZFidQHiYZGeYXKYZaLfUWIgeYIqbVKwkZN/jWS/saQ/nXUshYRvgXVrjYWqiaXwkWdqlXbriWayibSt/WR+/ZSlsRZk/ZWmzZZ//bZz/WYtpbVq+aYbrZZStXXXtZTenXUinYOjoXQjrSTflRWglSPjrQTjiSSfZRMhgQMljQNipTNXrPKMhPIHTMMARSLCQRDBUQEKUMBJSPBFOP9GNKDBOOFFSKHJRPGGQMNFSMTHTLSJSLNIQLOISLOKPIONTKVQTGXKSJaHSJdOTIeRTKkOTLtYaLzZdG/ceI/gfK/ggL/geJ/khJ+mfJykiK/mnJ+orKtpuMopxNtkvNsnpNmnlKkqqMlrlKnnkMqhuKtjnMvilLxilNvjjLumiKtqfFrodKpibGmhbJlecFkbZHlaZDkXcGlWaFhVXHeUcEaTbFbNbDcNcGdReGXPbBYMY4cQV0hSZ0hTZ0gRY0gQW0gOa0hPY0eRY0bQV0aJU0eKT0bJR0YJR0UGJ0SILLVHMKYGHPUAJNWAFRQHGTSMHVfMFXqPEWvXHctOBcmRDfdREcYPGghXGgcPBjcLCjcCCjfKDkmWDnpLDluKCm+NAo/NBn/GCnzWHoxVBrwNCouPDpwRCmxMDlxIBkv9Fju7Bht7AgtJ9fsRDZsP9ZtF8WtA6Ut87PsC6OpA3KlA3HmH1DnH08p707q602q430p240n200l420i200iF30hA00jG00iC00f600cD00X400W000X800U400P100E0003000C000800010003000C000J000N000N000O000O000M000G00000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000"
ENV[53681] = "00000000000000000000A000H000L000P000R000S000O000700010004000A000E000I000L000L000Q000P000P000O000P300G0007000O300b500f400h600h400d700S800S800WF00QL00HL30WM50WOF0WQD0UVH0IVM0HYM0UbO0cbQ0edJ0fbQ0gfQ0ciS0YiV0ViV0VkW0Wjb0Znh0apj0frp0kqq0mpq0lir0mpp0lwl0iuo0hqn0kul0hyg0hzc0hwc0eua0cpX0ZmV0akb0bkg0emZ0drY0hvk0lqV0qsi0trj0woj0/mW0/hV0/hU0/gZ0/kU0zib0udd0qgd0nhe0ljb0jhf0dig0gqh4fri3ite3ipjBhko7eio0ekhEfmlNfnjMfknJknoHnprGnrqIltrChtv9fvs9gtpBgxn7izn6hwo6jwr8jxn8iwkAhrjFfrkHfnkJgmiMjmiSkna6jnb0jmf5lniBlojAlmj3mjb0ole0uld4ymb5+lc8yiYAwfW3+bZCvcWPqbVQrcTSqfRXmjYWbjZTeidZdeaTeiZZhhaTggcXejfRiihZjebRlkRVnmbUjkeUinaVeoVNglfQhllRhjeRtidM/iiV/ohI/ljTqpfOiinQnoqSqrqPptrUnqrMlqnMiop9dovBbrwHclu0fmt4hltGittLjstMhvuNiysPlxxRhsxRfsxTbr+ScoxRcjtQmmhD/sjE/mjJzngJxleLzjeMridOjibOpkiMnkhNljfNmleLmnfLrmdFtkcGxjbJukVEpnVGmlTIniZFpgbGoeZGoZbFlWZ9ocYApdRCmdQBkaO9lcP7hbO7abP4XfQ6ieL1ldI1lfI0qfG0thK0teJ0udG0seA0scF0qcL0peI1qcI0pZF1oYA0lZ72ia73hS73kQ73jN63iC52kE44kH64hD37c688X78AS9BCUEHCWOHHcNHHhMMKiHQIiDPMhMONgRUOgPVRfNUPeKRShLXXfRhadVecZPncYNedWQhgRVkhQPqlTRmoQWrnKWlnKVqlQWqlUNjnXUmkVTkiRSjjOFhkMMkjLTbjRNglWIajYNdgbJbfcQhfcUfjcGZdaDXbWHdbTHffONgbHOabKKbdOCkdQJddPOheLIefKNfeLHbfLEjgLMkdJToiKKkkNMrlOFvmLGjlJMilHQlnISooITspKNztIVxvHbzyHgyuKX/uJcytJSprHTppFbxmFXwlFTrlDTqlBCniAKuk8Jkf6Jnh5Kng8HqhBJgb9EmfCHiZ9Idb4JffBMehFPejHOchHRgjFLfhCQZlBJlgCJlgDMkkAMij9Qkm9PnlDTnnHXoqIZkqIZqtIepsIhuuHgsuFopvDhovCluz8hvz8k//Av+/Brx/Csz+Cpx+Bo//Ckx/Cly/Fp//Il//Igw/HasyIjxzHp/yGks+Hn/+IcoxIkvzIkurGgxpGfroFfvoAcum8Ynl7cli4Ypi2Yrh2dtl5Xml3aoj3Tok3Ynj4Ykj6bqk9Ulj8Yhj7bni5Ypk0dnk0bkm0dno0dnp0iuo0dsq2Xqm2fsn0Zok0dni0Zmh0Qpg3Vhf8Rkh8Ylc9amb7Sib3Sia0GaW0HUT09SM0HPQ0JTR1IXV3Lba4RbY6UbZ0Sid2YccHRfcMZhfKdjf8ZmgLWiiYdmjXhjhagllTmloOeqoJeuoNYrpKdlqAgquEiwqDjssJmurEkrrMmrqQfwpQfstShqqRenpYispWgspQeopRkloXjmkfkllXimpTbqpVXlpUaooYRknVUhpTZimSbhoPannMWimAYglFVkmESmnLVipPbgqZZpnaeinVhmnVhlmciknpelosiomrclocfspdklnYjkqXjmpXjpoYhqrdcooUdlsNdopPfjoZklsghltgfpvflpqaemsbhnuiglvlitshklvgjpugfktdflsgajmhajnjepplakqpcmppcnrnelqnWmroUnppXnqpUmoiOnjZWklYagdWZgcZXcacXfdgXgegefchZebhXffaYidWYdebYgbYZedUcgdZbcdcndcZtZdhqebiredishdihecgmibktfbnujdqviastjdsjhcqkhblrkafolcejmedkmbelmcdmkaanqbZmhaYgiaXjlbUkmcToqaVqrbUsoXTtqZVsnaXsqaavoaevpehutdeosbgqtbmyrbnpxanhrbnuvfosvdnuvdmsthlpwijtxhnvugowqfquqftvudtvrdswtfru/duvveuwueovtfmqvgou/hotufowzgny/gpwxgmrziiovhitwhfvwiXirhWdrhVmuabhsZbvrYgyrYf+wXkwsXntqWrqpVromUoxnTiymWbvqVhypXksvYm+nYm/sVjyvWfzrXd/yad+rdc/wZY/uaavqbfuthhyvkmynmpvroqxpnpzson/ton+qns/tiuyvgvxviy/zlz/wmx/zpxuvpytyny/zlz/ukyxxjwovhuovgootcgmndchnbbgpcdemaZdmXbfmXbjlYfkoXjmmYnliWopjXpqlYoklYojlZokpXnmtWoloUpogVrrnVqorRpljVnjnUojgUpiiSokjSongSoslToogQokfOqhgQqciQobjOmjpPnonQnmgSqlkUoopSmplRirlPirfNipiMinhLfokJdsdIdobIcjfIcjgHhijGnmfHqnjIrlmFumjFwneEznfGzliDzngDymaDvkYCumcCumZAuhe9sha7okY8lkc8hiX7feb6Ybb7TbX8VXZ8WSb5YTX8XZZ6VWY6XYX5VaT5VdQ5ZdU3aaS3aXW3bSN2aQP6YUN4VWQ6TYQ2ScO3TcM0XYP0aMI0ZOI0VOJ0UOK0SIC0PHE0ROB0TQA0UKD0SHJ0QAA0NAB0LE70IG50FD50GC70I580H5C0G470D010A21080607000810087008400400030001000000000000000000000000000000000000000000000000000000000000000000000000000000000000000"
ENV[53453] = "00000000000000000040052008200J710I750F930HB20G900IC00GA30IB40KD7ENI9ALJ83UH26UF57WH04WI44YD02ZFA5XC09WC39MF09QH5ASI0CUA2CYD0RaRPleTLabOPOfQLOfSUIhUQDfSNJiTGNoSYPjVXLhVYMgdcNiXfOhacPfSXRfUWXpeinogcfkdiZqeeZshibtigXugfVxkZRwkjOvjfMvgjMukjHpioEmnmGjlrDkoqlqps/nklponmRppmVrsoTqrmLpplEpuoFxuuEwxw5sty0swx5msv0mpq7pmp0rimhpmjynrpcptqTttqZtsqdwsqZysoTxrmR+voR/zoUt/nYp/mZp/qZt/tZt+nYu/imt/m/txrpuxrXrvpYuuqevurdusrcuvne+vqd/socvusdrxtepytequraqurVsvqatwtnuysftxtZqxsXsvvYsssSorsTpxtQsysSvypVnupWjroWmsoVrslWoolVprlnsqq/nrrprtpZuspctuqYtvpVqwnXxriUvpmTwtjSzrlSyqlUqsiVrqiUorfWtqeWuwjlsnegrmiWppfYsqkauvgWuvhWtrdVxpiWxpfVprfVktbSpsgUpkdToifRsieXtpmkttkitrndtxkbtunXtvoOuwmNttjJvrmBq+f7rsg5rpj9mvi6muj9ntd5qvglpte/nlYorobSopTVkmZRrnTIvpjAxpn8xtp6vqo0ypm0/sl1xso0umm4olr0posVqnwjprrkopoPotrYoooRltk0urpHyssExuy0uww0pw/0oy/7rx/0uy/0qz/0qy/gpw+xosvapotOrqpXrrqbunpYtsqRsvvMyutJvqrIutrArqoAtpp4wqm3qpp0rsoksop+tpknuokQwljUsolQqokHtnnBxol9/sq8yrp6oqx3dsx7jqw3opvDqvw8tvwdts/gtx+ZoszUnt+ToszSqtzKqsy8nuxEvtvAxuvDmqu9jpq6qnr0pjnCqjn9shjmsom/qplnommRsmhUttpQurmHsoi9pqhByjn7vpj0url0tml5qpk0qli7rqh0vhdLoqlkpigdumjRxlgUvklUzifJwgiHtid6zlj5xjf9xggAuhb8rhh0qfdCqch4qdeNnginqojfqokUqnhXpqnYptqNtokKsqm5zrm4usm9lqpDjsr9pvq1qss7rtv0ovxXotw/qqqzqrnhwqknqonorojcrmkTsliV+qkR+rmGyqkExsmBrpl5rslAqrn5rrlJsqqlvsojspscprpbyrsWyuqJ/ssL/rqF/rw1usu0vqr0msq0urn0vvn0ryn0rzjgqzpwtwoYvsnPtqhVyqmbzrgYxsmRsshLxpoJtspHtqqAsrn6+tq0utk0wto0utnkuqqzorqkprqOtsqSstpStsqOttoMtsnO+upPvsoQuxsPtusOtuvMsuqNqttHprrcsyvdsvqaowvVpwtTrtuTsssNqvtIqrtK+qrIxvqLmssKcolJkpnImlmMpnoMrlklpqpzopklpunSrrlVrtmRqljQvogNvpeO+ojNuwhLutmKtspLsslJsqlNqvpKlxvorut/pusxjvohovoWntnaovkXqpfWtncQxngLxljQpjfVqkaUlfVUmhURibUOibTNfaTZkeVUecSNnZLNkWLNnXGJjVHHlQAEjQKEiNBHeKAGVL8ETL9EWM3EUC3DZD0KXNMjbSLXWIJJZLHGWILBZNI0UEC5VH47XAH7TFH1L8C0KGG0J8G0JCE0F060E342K8DIKD88D5A3J881J893LB90K650OA00L870K940I360I870B490898035B058A087BM845842206510451045000000030031003330001000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000"
ENV[53454] = "00006000B0004000A000K000M000M000G100K200R100T300S600P700N500M700I300G102F00AJ30AE908AF09AI0AIH0GRH0PWH0PZM0QbM0OaJ0LYH0JRD0JK90IIA0IH90MFD0LJI0KSL0GTN0HLJ3JLE0JO90OQC1RRK0RUN2RYR3VZT6aWM7fT97jVC7oXD8vXD7wVL9yVI6zTG8yOC5+KJ4zHG3rGH1pGM6nBH5o5G5j5E2h6B2e6E0b4I3c8J1YCH4YDG5ZED3ZEJ6XEF9YCG7bED7gEF9jBJBk9PAjBRDeHRFaPNAbWQBcXUCXMV9WIRFYJQGaMNEdQQEfUOEdWPDcUTKhSVKkPdNhMgUkIfTlIcVlFbRkDbVo7WRj2VUk0ZWh0fee3ifdEiWfIdVZ/hbYsjmWrkndpttdhmmflmjbomdeolXehfYgZhXdfeafdifgckbfdjZiOgOgTeefXbdfNcOePeUeTgTfZZSZSYNaMYLb6YKeSYHcRULcfgPgdnKenbPdafIceZSfeeUbgnXchmVbUrUeUrSdblOddjRbbjOaToPfWiOfPiOfdaMbWeMdVcFeMbPedhGZcoJgaoJebmLgQlMhTnHgamMeflJhemEfhlEjmhFkpgHepdHklXGlpVIlraFitbDhsdFgseFludCjvaHkvVFkqPGmiTFleSHidVHkfVHkaYHleWFkgZHqlaJrodNtsdNtsdLmpgKlmdNilYJhlZPhmcQlpdQjsYLjrVLkpYOijZMdkgRgkkWjimanineiooagqqfjorRnknZjdpajbnhlfmdhjkffxkah/pgctspf/upfvwvlsxjkuueiuphhoqgjgpiifgnicViiZcdhUefiPiZhQiOjUjRhOdWfLePhJfIiMfVgIfSgGiOeJiQgEgPhDkJiTkGdmjMaoiJfliKeVeChfaHiiXJhhaPdcYJfbVJebZGgfaJiXbHgGZFfVaIiebHkXXHgbQFfbYFjaYFiTbNeVRGfWSJgVSDiUQHfWRDcRQIWcRPYkQPfqUSpsaTjpVSooWMskSOtnRXtoUQonYUsnYXtlZaunZZvpXZvpUVrqVZpoaasrbZsqbcroebrqZYplVcrjccrmfeokgfoicmpdgnsoinqjfoqYejsgbmtdbhsdcgsfbnuljnncmmqdlmoglonkmkqipflirmmnuqkrw/jpv/fnu/gnszfkt/hkwwelxqhgusgQrmfepeemjehokfgnqffmqngnpjgsmiiwmfhwmgiymekxkUjrkfinkjkknkhhmihenhjPqhqYpakboZlgmhgZmdhXlaiWlfkholffqmkWkqmjoklinqnjqopiwkpbxppiwwsluyuqwrwrxuxpzp/n+n/d+z/K/u/V/uyh/xvh+rxjzpzm/oyo/i+p/pwoxsvkxqtjzfta/ftYvr/SpyzWrysavrtXwuwfszuju/sdpzrjs/ugu/uax/uh+/uj/xoo/suq/qso/uso+xtmsvtnmjtqljtrkjspfirncgrkfgrflkvilXwleZwkfcvieYwjhWxlfavmeawlccvigdzjhg+gfexgaeydcj+bhqzagrydgpxifkwkfluidq/cdn/Ygnzdjlxegougeqtieosfdqseefsebm+gaowhfjshhgugejvbhgrbmmrZqmtUlnsWoqtbouuenqxcnfvYqlveppsjqgsdrqvmuuukt+tonxugm/vclzudkupjmpslsmuivnwjxqxptowomkukktxiplyhsivfvltguovbpv/Zkw+flwxnms/riqzughzudevvfwwvd/wtd+vqhuxlhtybhkuajmwdimzdYjvZWmxbeZzgfexihkukeltnghwogfwqfhwnbfvhanvbccubcbrmiZtkjYqijZsdlSudkPreiWppjWpreanodSnoeXoneanliakjjZmkhakpfYktiglzihkykhj/hcn+jck/oejvofhxoZkyqfiwrgiwtcfttdesqffuobdrmhcpkZbnjbaqiZfueXcwlWZyrVayqYbyocd+mdZ/odcwnWX+qRW+nMZ+mNW/iJT/iJY/fFRxeAXqkFWlh6RkfGXrf9Qrj7Tnf5RgdDQcc9PXd5PSY8PQW2RRW3PUa4PTa3MUd0NQa0KmY0JpX0JpV0IjV0KUO0HpS0FsS0DtX0GoW0AeZ0BdZ0BYW08VV27VY05aX56ZU03MU00EM000T007K00DL008K007T004Q00EQ000Q00ZP00bM00dK00WK00PD00aE00ZD00QF00FA00JJ00RH00OF00QG00QM00OK00LK00OH00OE00MB00GF008E000B000A00030008000600M500L200N200H000A000Q100U200T500Q500L500J200F00030000100000000000000100030000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000"
ENV[53541] = "000000000000E50B+XcnyedozZWnzcSh+VTJ+mdD/lqd/opcyrbW+qe/ysf/ztco+rVcyqWUtqQPqpMMspKKqrIJpqGNolEOmgHRkdLRhcHRdaIVbXKUYUNWVSOcRPRaLOObJNOeHMTkFNNjIPNg6NLe8MMe8IY/6IQkODPgUCZnS5dsTChuD2SlF0i+DBVmHAUlL0TiN0TxI0VqB0Tg60Od0El+03Sf20Pb00QZ00Qq00Nd00MY0FKZ0AHT04NX50FSV1EY+fZdzVaTxZVTyOPRzVcg/ngW/kgT/ncR+qUSzqYdyrksxtbrxriqwpdpshganhevnjhbjojUfndUokiYljaoqpeXspaUwmlXydaRwecpvpgctqeOpnaLqkaMpjmknjghmmiNjpbKjnRPjjUXfeWqebVZbYlQYVaIUPRLQOUlKOVVGNKJDMSGALSP4NSgCRQK4TMFCVWaGTJH5RRpJOXXFLTRIJVVE9QI04Op44ThECaiF6SP44OK74Wp34Pg90WS30SO00ct0ZYi0jcT0eVt0jVrMjWZwqrcvqnassw/uvfqmujrlqggxrotntqurskajslchqjeevpnfukkirqiXrotfvlfQwjfTohZQnhtQpqgUvpZKtnrJwklBvieCypnWwjhfyslkznjlwnllxvjXzrqP/mpU/prP/mqQ/prP/zmK/uoH+slHzpkDzrnDxrpCxqp8w/o7tsm7nom0kwm0oym0pxn0psq0qjm0rgm0qin0mem0mZm0jal0gXm0dck0ZXj0YWh0UZg0QZh0OWe0PTe0QRa0SOZ0RMY0QPY0NQW0JSU0FPT0DRT0CTQ09ZS00SN00TL00YP00UG00bH00VG00cN00UA00R8B2Y5E0S5E0fTD0U6J0U8S7hZL6MJJ6cUO8fccGmgeDZZfEXPeCROe8YOf4mif0VMd0VNa0ffY0RQV0YUT0PUS0cYQ0OQN0HHK1ILI1KJF0Zb90EV40UQ00TZ00MM09Xh0DFK06VX00GK01AM008c00JN0CPj0E9S06LQ0TEM0PLJ0SUL0YVI0XYe0XZg0ZZU0YZX0VaO0YWR0UVW0cQO0WWJ0ePa0bOc0ZRe0YQf0TRO0d/y0U/gsb///n+u/etczimdwZoUvfpYvbontcgfkXdRqTaLjQXPlOTrcOQbgMKSjLGOiGEXdDEnPEFfQ84Oa61Qd60Na41iP12kH8IhPC0eQ00WV00eM10hI00Z600XD4CdI38nG00d900f090fCPFoLZUwLUNwVVKtMFBcII8lF96hDJBtBH3lCB0b930e300Y010m100b000d000j000a002q000h000c000W000Y000f000k000n000c000f000i005q000f000b000d000b000q000k0H//0CzpGP///k+n/irg/gpiyZqf+WlgragqtXgfoTenrOYinQXfjKRcYKMdeJMfdGEZf8Bmf36cT22bP04gO00XVBFgXD0TN80VF00T800cH00dK00TG00f900S008c000P700T200P100Q000g000T010a000U000O000M000I000J000H000a000N000J000T000E000J0006000E0008000N000O000A000O000B000D0004000D00050006000R000C000J000H000E000A000400040000000E000700000004000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000"
ENV[53542] = "00000000000000000000000000000000000000000000000000000010004B000400B40C930KTM0JZB0EY80GTG0CQG0Obb0LWP0IUT09OS08SM0GNO0GRR0NbT0NkI0MeD0SdH0DaH0FVQ0IWQ0EVP0GWT0FTT0DUY0DUZ09Xc0ASe06Vd0BZc0Sdb0SbZ0LUc0TVd0rXg0oZiZxbiSyckZwZkewblipclluYlgzlkiybljzhndzaldydld/Zld/glGzbkS/nmP/gmJ/YpEtjrEygpBwhpC/do2/Un1vfp0/in0xZn0/Zo0uXn0qWp0kVo0dWn0nUm0mXm0gRm0hVm0bUl0dQl0ZUm0dQn0hUn0XQm0iao0rdovkWn//dn/vUn/wWnykVnxlSmumRnqqOnmiXnofamndZnffandfWnfcd/irs/llkuggmqQkkpUflnaihngbeobdd/Ved/MbaoTfcoUbimXbjlSbplNbnkDbukDXkiOgmjHajiLfshEfhhBbpgAemeHXof9ikdCbnfHfgbNdjcObkaSekZTagXTfpXShjUQdoURfhRVcuVZjoQbhuRbemKbelPbgfHbgdLaeaHbbjLcgcFbgZFaeaBWhaEQgZATbdFSeX9QZiGOba9OcZDOZbERadFWcaCZeVFbYaBcZWFbaVCZbXEWZV6UXcDWbc9bbcxecd/eymkdrYXktcXgylbisaJlqZKpsWEptYIhuaIkscLkodVgnhMhmkGbhmOdpsUOtpcYpqVRpoYXmnVWonVbosYZnpWcloZYnsQXmtaShsPUmtWXhqObivPclrPceqIbekGbinGZhdBZgkAalXGadi7ZfVDWouoTldOPhkHRjbJPdkDNfdIKiiEKffILdmEOhkLTgnKWgnPYeoLZfjLYfnPWenKTcrSRZpOTfpUYdmUberVbi+sbeyfZeybZgvfXhtcYgpeYikbYkokWmuqTghmPginOefqPefqNddoLgcpJbXnKbcmKcZmRddnVfWoXeVpYhZsYcVtWhbuUdYuRhbvSfcxVicwZkgybgfxbjnyaalxZdrxYbpxYdyxYaoxYdyxXenxVduwQflwMcnwQgkwObpxMflyJar/Kbk/Jbv/Naj+Sev+Wbm+XYwzYZnyXax+VdoyTduzRZizUfnzYhh+bZo+cek/bip+Zim+ZhnzZdgyaimyagmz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268c459b50Aa501b206b005c006b000c000c002c000b000c000d000c000c000c000b000c000b000b000b000a000a000Y000Y000X000W000W000W000W000T000T000T000S000R000R000O000O000M000K000J000I000E000C000A00080006000300020000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000"
ENV[53432] = "00000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000001000000000005000500040028203420553067407B609E40BF62FE97FI78HEA6HC77JC79LD86OLA3MKD4NDD7LMDBNPF7QPFAQUGDRPEATSGFVUIDVUEAWVCDWRDDVOHDbWDEcZFEbYFBcWFAcXHBdaF9hbFGfZFEhdDDhfFEjjE9lhGDjeGBmgEFliFDneGGnfDGoeCBqfEFrdDGudDGxfEHwdDGxdFDxhECyhECzgFEzfFGzhHFyjJHziGIzkHI+kJIzdGHzbGJziIJzgGIzeHI+hHM/gJM+dIH+iIIzjIJ+eLIzgJIzeKKxfLLuhLKslLRrgONqfPMolMPlpNPlkMNihMShnNRfsMObrNPhsPPlrOPbqJOboKUdtNReuOOhuRQisPRltRPkqQRftQScoTWdnOYdoQcmvRVgzRUcxWTYzRTa/STdwOWcxUWf/SYe/TTmxTUnuSWiwUbb/Tbb/VZkyVYitXUatVUcuTYbvSXd+QVYwRTa+PTduNWazPUb/OPV+OYc+OdXxOde/MXc/NVY/MYW/NdYxNUXxRWawPXWxOSY+ORVzQQWtRSUwRSVwRTVsRRUoaUSppaUssbWurhbuykdwwndp+neszobvujeunldrpqXqwuapxubozqemurYm/jcmvdfk/dZmzdXm+jOlriQhreMgjqNjcsUjgtTgmqKenpJasfIRtbHRuWESmVEQqYETdVDRgQ6MXZ8Qbe5RZg4MVf4Gfd2GiW3DaK0EZJ1KRO1JVQ0BSG0DKMAFUR9NTRDZeQNpjSRknLRhpLRknLUdqIWa/YcZqUherPnhpTontXqjnUrbxcbe+dJduXJgoT8XoS6gtV4WmR0UkP0ooT0mwV0owU0lvc8mxYQovfLnxjFk/nRp+mJd/kRj+lVeyoMZxkQgzlPmtgSiubWktbbopZYgoZWcmXbXqQpTrYlVrXpatVqdsUrhqXtenUtatTrfqQsisTuhmTuiqQvgoQtelPtdlKsklMqgeHsdlGwVdKsWbGtWhGrQaMsSbQsZeWqTidsLmluIosyQox/Pm+/Ki//Ne//Eb//Mc/zOc/wIW/uHS/s9PxtINvt8RvvDRvsFNwvEKwxILwv9Gvx4Etw8Gsy3Grw48pv19ow7Dmy06ly07jx03g/02e+01c+02Z/00X/00U/00Q+00N/00Ky00Gx00Cy008y004v010t000u000t000n500k400j000h000f000e600eL00aK90WOH0TLJ0RPN0MVS0HYS0GTQ0DaY07ig03nj01jf00lm60gvA0vwB0qsC0zzG0zzO0y+P0zzO0q/R0s/U0tyV0u/Q0qyX0pzS0oxS0qtR0trT0nxQ0kuK0gpK0goH0ikI0ajK0eiK0cfH0XaE0YVC0UVB0RaD0Jb60UW00IU00KY00RT00NR30LaD0EfPEKiZINffPNmiRGhbVNijSMikUQhcVXmhVVhoUOUfZWisZSdqZOisdGutbRlrZNZoZSgsXUmpWWitVQoqVKqmSRtwRPoySKkrRPorRNoqQGrnPHtqNJsoMFrkO6piR1liS6cmS5IfM8UbIGZVPOVYXUTeYWYlcYdnfUjmgUemiUfmkcgjjXYimdYmpdXquZaorZalqcdprecppebmmeYpofeqobZmpZUhnbUknZYgkeaesfZdwfVdseZcpaWbtdUZteQYnfRZoaSXrdUaoeUXleUUobUQnYQRjWQOlTQQlSUSjUMQhSRQlSUSkXNSlbQTlWOYkYOUmcOTlaNaliPWnjXXomWZpfXYrfUbshTdribesdafshWhslWepkcfqeWfslYcrlcYupberobhtodcrqcZomdalmeblqYYkrXalrYdmrYdkpZeolWbloVclpUaioYYgrXVgmXWhjWWfjVXekSXgiXWbiWZcjWUenTYamVVXoRVcnUSbkQSXgTSXnPUZoUYdiTbenXfejTgpnRhonRislVlrpVjsnViqsTgnoSeoqVdmpXdktXcilWbjmVZjgZZhjXYidVZgiVXhgWXghZWjgXVijaTgnWSffWSdfWQejYNenVMdiYMdhZKbidMdeYKddcJahaKdjYIchUHahVIWhTIWgRFYiTIZjSFZiTGXiTFYeNFUcOETbOFVdRJTXPFSZNFTeLETcKEPbL8PaKDTbIESdFENaIBQaIESYHEMXKBNVFIPcCDNaFBOZEGNXECRYHBTZGCQXEBSXDBUSCEQUAIQWEDSV5EPV7CQVC7OU77PR7BNX6AOV89NU1BLR78MQ22QQ33NP03OP02NQ01OK23PO04MN83PM45OM7BMJ9FMGAHPF5JSD2LSD0MQD0OL90MJC0KFB0FC807EB04D90498078B06BA0557023A0068005A0017000700380019001900180015002600070006002600040003002300200033003300100000000000000000000000000000000000000000000000000000000000000000000"
ENV[53433] = "00000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000010102020303040006030703080409060B08080C0A060908090A0A0D0A0C0B480E5F0G5A0C9B0DFG0FHG0IFG0HEN0IDN0KIQ0LGT0GHQ0EMQ0IKW0FKS0DKW0EKX2FKb2EOX3FNW3EQb2HPZ5INb2KOa3LXe3MRa1NWc0PTf1QVe1PYi5RXiBUVk9UYh8YWn7ZTkAYXdDaTdBbUeHbYcJaZdLcUgFdUjDeViGgRjEfXdJfafJgYgNhZiOiXgTiZeTfaeRgYeUgbeOfaiPhbcNgdcOfZdOfbhJhbgPgWcNgaeKfQfOgYlUiUaPgYgMhagLiXhNibgRgYgKgahJhbhJiXiKjbkKhVhMhYfMeXiLgWeHgTdJeXeIeUfIdWeGiUeJgXgFgUeDgSXIjVcIeSgIdUhLdVaHfXgRd+jTe/dMX+hYarhYfxibe/cdb+hce/iad/jZYykfexcke/kff/okb+nqdwgihwmlgsspjvqmgurtfpiidwlrfjiofdnucuoiaviobxpoc/lrdsmqcdjrampnexrlaqpnYftnWhpoXjwdWatgUPuiWWsiUQrhWVogWTpabZtgaZrbZXucXbubWbrXXaqZWYoWWUnZWWpZWXqYXVoaYQnSZRpPXTmUYUoXVZrRXbnSYZnRaVjOZdjWcaiRdYiRegmSdhkPddnSbcmPcbjPcelPbgmTbelPccgUdgkScmiQakhTakkScioPZdpQbgoPYmpOYjoPZemOXbhPXfhQYeiRXgjMXbmPXXkOVXgNVahLVciOWbiNWkkLXijQWafLWekMUWkMWaiLUckMWblMVZiNVjmMWyrJV+sGQ+tJRwlDUkkHUjfKTbdHSabFTacFVZeFTefCTzi9VvjEUmfDWjeCUjbBTddBSZYBSXZAQVV7PXY9QXa9QTU9PfU7PXS5PUV7OWV6QWU6PUT7NQS5NPS6NOU6QTS3NQV5MRW3LPZ3JMT4HLS4KKQ2HMR0GPO1HOQ2GQO2JUN1ITP3JRO4LOQ4MMN1MLL0NLO0NKM1PJL0PGK0PKM1RNP3SOT1SNQ3RNN6TLQ3TLS0WKN4WCQ1WKR4YJR9XKR9aLT6YIQ6bLQ9cOQ9cLP6fKR5dLVAcLXCeJSBdHTBdMU8cJXBdKUDaLWAbJQ8YHS9VKR7UKU5TLX8TPWBRPS5PST5QTX1QRZ3RJY5SPW3UPZ5VLV9WRR9ZOR5aNW8fRXDcOSDfNaIhQaHiQeDjPjCjOiEkKY7kJV7kOc9mVcBnTcBpRbCmPiDjQmJmVYCiPcFlVnJlYjHhThHlVhImSiDnTYEnRgCjVeCoZXCoXZBnXcBmUfBpXc7mYfCjXZDjZcCiaYGfXW9fZbDgacEhYlBgagDgYjFfbfHjWeHiXgKkYcMmaZJndZFpceJpdgKoeeJoebPsfcUuccRrdhOvclQtdlSudpYwfjVwglewgmcxnldykkYzjgY+kpb+loazkqh+nug/jqk/hrj/lvp/orj/iwnykzlymzdwo+ixktcvpteukvaukzZvnqdtpoZtmrYsnsctmsftpnZtqnUsrmZsnlcsooWqtlRoznTqvnQotnSomkQnxmVnrnUptpVowkPpumQlpnSmrlOovlPpsjTpugMnpgLpqfQnphRktlSkukRmwiKjtiUjthRirkOisjLmpjLiojJgpeKipiNjqmMkriIipcNfqkNeplNeibVclXcdkbohjbumjXtlgWmohYskhbzlhZstib/ukV/vjd/rnX//mVy+jXu+hU//iP//kU//eS//jUx/hWrzgYu+hYuyiUzveVwsXZzleb/maUypeQvmgU+mfXzjfQzjdYwkeUtnbSxldKzhXHykaNyoZKzjYKvkWMxpYK/jbNyhZNqgaNieXLrbWQscRNlUSGiVVIZYROfXWKfYWOfYURfYSJdYMTZXRZgWPUiXHQeVJOfTKYnTKUlTNWgTNbmUOZsTJatSNQdVPVhTMccTJdnTFdcSOkZRPogTQdbSOnjSMnlTQXiVMdhTNkoVOigUOhnTKohTIorUQknURjeUMskUNkpWLdqWNleXTiZZXehXTjhZSqWaUmSaXiWZZkZaXfabYedbadVfcjXfajcgejegcjWhambhbiYgYlWgclXhfhYgglZghqXhfpYgkqYiiqWfepYghpWginXfhnWfipWfosRfqrTfmoVgqtTfo+Ues+TcmxTcq/Ras/NZr/Par/PZo/NXn/LWo/PWp/OWo/RXn/PWozPXsvNYruPXk+OXhxLXftNYesKeeoMbhmNbnoOY/mJT/kHTsnISrkMT/jGRyhGR/gIRxhISsiHTtfFSpbHPsfGPjbGPjdEPfdHPhbLPkeIPmcIQpaFRucBQscIOhaJPbbCPscGNnbJOgdENcbFMhaDMbaEOYYBOcWDMXX9MTYAKRWBLWV9JSY8ILV7HNV8IOU7JQU6KNQ1LNS5LIU6JFR4ILS5ENP2DFN2DJL0CEJ1CGL0BDI0BDJ0BML09LK19NL49JM08IL06IL07JJ06GN06HN06IN08PI08RL07KL09DO09NR07EP06GN07KP08LR06LZ07Qc06KT09Mb04GY05OY03LU03FR05HT05AW02BS00DT02IT00NR01KU00KS00HV00KV00Qb00Tb00Ka00Ie00Gd00Ie00Je00Md00Pd00Je00Fh00Jf00Lg00Ib00GX00JY00JZ00Ja00Ha00Gb00Ec005X00AX00FV008S00FW00CT00AR00ES009T008O004F001I004I003M001G007F005I008E000G002H000G006D008A003C000B000900080005000500230011003300020004000300000002000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000"
ENV[53695] = "0000000000000000000000000000000000000000000000000000000000003000630053006000C500BA003C01AB02IH05JF05GH08GI0CLF0BPD0FQJ0HNM0GNK1JRM1HWR0HWT1JWS3JZR6LfV5UpV5TqT5SnV6RfW8SbZ6Sna8Spa8Tnc9Tne9SidARgX8RhZ8Rhb6Qhe8Qfe5Rje5Whb6Uhd7Sff6Zac5Sca6Rfc9Sac8TbZBThaAWkbCWeYFTdVFYbXFTZWGUaZDSbaDRbWCSdZERaZCQXaDPcbDPfhDQbcDPWdDRWbGTcWHRfVCUeYDUaXBSZVCUegNRhjZQflTRehWRhmaSllTZtoSWrsYVosmUdqpUdkoTnjkTokeUooiUnqgVjqiUipoUgrlVcqnThnpUaqnVjqkZeriYgnfVWhcbZihVYloUcnmVamiValgVcofZeoYYanMWZmOZYhNVZkSVdkRUYeWUVeRTbiTSbhRRUhLPOgHPahKQefKQbjMRXkPTebORhgQUfhRUbnVSZlTUblYQepZQioRQejVPekVRmlTZulTVrlbUpnVSdoUTdtaSoscSoqeUlpgSmtgRjunRerqQerlRfsrQcqsSfrjTgpkXlqmXhwpTezuYXtrTbypTiypUbwmVbupVdvkXhpgXhlaUekYXcdZTcgWUffWRehQTfdZSdgZRTfTQLcQPaaOPfeORcdPQYbTSYaTTbaSRcVUVbZSUWYPSbYOTfdIRgfNRemYRalYRgjcVjjeatkXWupcVnuUUiqYUhufVsvlVrwmXmuhYkvfVmukVitnVfthUcwcVcybWizeXbzldfxoadxmXfwsbYvrXYueXatfbatlaUrkYXqpecrsbbryaWsyabtsYcviXdxeWZxjZbyeUayXSSyVRLxhQZwiQesWQaqNPXqUTVqdTbocRemWVeoUUamXTclOTelSQfnWReoRQbnXPhnVTlmSaqnVVtmUTjnWSenYTepbSnsYSnrWTirZSirZRiraQerdQgtdRftiQfsmRirkTjrkXiupYhunUfulWTsoUWvsTavsTVsrVVtrVZtpZeplXbohVYiaWbgWTZfYTbeYSYeWTfeQScfWRUjUQVjTPclQQglORciOQgkYbrkdoviaiujWgthSdpiRaxjahvjacxhXcwkh+wjfruganxgZlzcVhuaUcsZVZmaYWvefixeelycYi/rq/ypj/qle/xmYynjSsriRnqmTjolLfkmQckmQaimRXfoVWblXTfpWSfqWTdnVTdoWUcqUXdqVXaoXWZrbUalWUclSUctfScugUhtkVgxjSZxlSf/pjx/r+v+rrsyvnsxrjnxsgpxldmyrai/sZo/yfq+um+/tiw/qgt+ocsxqZ+wv//wtvzvqqztwvstnqpovuvr//wowwxozstq+ottyjwtzmursq/otkzln/+rnzzpmrykmnqqjlwsggomgbuldXomWWksYVitjXjpqVfoqZikmYiigZdmjWfqhXlthgxps/vsrrsunovtrjjuqgmuncjukYqsgXoofctolo+mrjwkpgwmkesojarphZoodXqsPXrsbvunempociyokvzsirytho/oYjvpWfvmckynclupaiynbsxlfswnakulWgukYdunfhvpntrqforldjspcgopZempXblnWXmogWiriUhtiUgthUktjixvw/tupxoojrqncmklchrmbhuhegtfZfujaeyjk/xhisvffoogeirfdfpgedogadodVYqaaqweboogYhxdbjtgYfqjRcrfQYmhPWxgVdvhYcyiRexjblyjenwjajmcWcneTbtiReujgmnhbflhYcqcTZgcUXhcTThcQSidNTgcKVjYHUlXIXofaitngnwlbiwmYewoVbqlUZulhtvpkprqjnzoguvlhrrjglmucgkzgdswcftufetxfctxlmxyrwoymm/zprz+po/zol/xrhuupcvyshwxtvovuls+qkvyqpvuxmv/vizzxfrzvg/+xpxxzpxuwosy/osx/mtuxjwvtixvqbsqpXsovWqruWmrvZnupW+vtpyrzl/nxk/m+iunrgxpnkyurypo/prptoxw/qrwvkqqqgpnzeqq+coonesmndtqrbrotmnromtrnhupoqurtmtskikumfjunarsrapppakmmZvmknqpkmrulimvmdjrpbkplZkonWglpUjroVjulViviatrbZsqeWsqhVlqpWfqmUoocWopfTttpzuzu/pyksqvhqqujqntemrrhggscdutZanteewqioxpdkwqffpshcqrgaxtncsslaorlaxusqpwokruokstqhqvsdsvsbuttYtrsYyvtgxpndwsjbxmdm/ofuxmfknkefmgcdjgVaqhfvtihsohflocdgkcZbpdTZfdSWkcfUkaWUldVYudRXsYQVoaTVufkpxfelsfYk/lj/ykjuwhbpxkYkocThudTe/ikvvggpwidmxcbirZUeycZiwhYk+aRbubTbthVZukehxokssrplsptlqsnfnupetwqhsrsgzusgyw///urs+upotprljqxmrqwksqylos/lkrziiuykgtphlp+cgo/egqxdjqwYlosViryVlrvfss/sstyqxvvmzy+iyvufvx+eqy/dptwdxwtowqzvstynsoriokofniuetksgnlofusufww/htt/hxo/nwu+wtvnnvzrjpyqfu+nhp/moq/kmm/jjo/pml/tlgtmhpmhckiiamjhZlhfVjkeVpicTlihRjlgQoodPrpdRmneQilcSknWTknXRjpcpvtw/quiusrhsuqemrpdhpnYdkqXZotdXwuii+sfdwrbcvpbasqdXlraWsmbZtmdYupbazqfcqpcavofbrocblldYoogXqpZWopiYpsinnsejqrgktsnqmsnjktjfjsoalqkZzsrxqvpqquskqrpfnrmacurWdutQeusMfqsJZutJXolFVpiAXfb9UeX7RcY6Sca6QffBQogCPqfBSjrEUdpBUkxDVpoDVspBVqpBUpi9UpcDWsrIVquEXmdEYpdLYjdHXnZAVpa6UmX7Tkb9TogISvbKQ+hMTzmGUxcEUwgDWwhFWtd8Vrg4VsfARucAQpaGPla4MlS4KrV9MrgCNppBLlqDHgl9EffFFmfD9rdKBqfLHrmGFqmJ8qkK4poH0pnI0pjK0qgO0qdG0lWJ1jcE5kmLAlmDBleHCleBBmg66nc10oQ71oS53mT10kT23jV51gY00ga00hX01gW00fZ00bg00aZ00XZ00XX00XZ00YX20WZ30Xb10dW00eS10dN30bE10ZI00YU30aS20aY50ZV50aW30XT30SJ00RM00SI00SF00SN00RR00PI00NA00MD00KB00NA00L600HA00IB00QB00WB00WI00TC00S900SE00Q800MD00NA00RA00L400J700G000K000N500KH00HJ00BG009900E800J700I600ID00HF00HB00GF00GG00HB00I600H200D000A000CA00DD00B500B000C100D300D000D000A0008000500040003000200000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000"
ENV[53812] = "000000000000000000000000XG11icRDlcM0laT0kcW1jbT0kYY0lcR0kXL0icTFeZVDfYY5dXY7bab7Zgc4Yik4Wcb4ZYY9eha9kgbElieKnjeIjhoHejoIbknMdkmOknnTkryUjrtVjqwZjszYmuzequyhksyktjtenuwcksteotwfkrvejpsckpzekrwfksudlowigusekumdlupbioqdfjpdbfmcZmnaYqnYXtqbgtqXhqiUgpmTjpmRjpjPiikQmjjQmhkSoklRqllStjiStegVshjYqqmYlssOhqsPkouQgptQfmuOfowNdnuTfqoadlnbbjujilpsikqydls/bpo/emm/hfoyefqveguudfosdjmwZnq+cmezZjbyVgYrZfanaedmdciphbfmjegnlcgnmbemibcmhdbkebekYYYlUXWnUWXoUUanTRXkVQRhXSUeVSReYOTfaSRfbSTgcVUfbRQgYSNbWKOZSQPZPQNaQPRZOROTRSOTVSLTUQPWMQPRKQPPIREMJODOUPCKYcIMicMOiYRIhkVIigSFifSEjfNJkcRFmZNGngKJpfTOpZMAlaP5gbM3ZZW1ZZY3Ydd1Wgk3Vfj6ZcfAZfi9YgfBagmAaknEcmkIclmKemlRgknShknYlnuYmouZopsZnqoYnvnbpxtTuuvPotxTptvXnwzbq+/im/xil//mm/ypn/+sk//vg//xnv/wmtxum+/vnv/qhkyiim+pmoyrls/nouwkks/dklwZoptZorxTpt/TjtzRuqyPwlrNupxMuprL+lqUyrmVwvnQtvpSrxoRn/qUo/rUn/tVl/tZkzufrvtjqtrpnqswilr/gsr/iqp/gsq/kwpyoxnxmrmxlpnwork+ppi/qqj/ppl/npjsppjmqnklpngljohfpkghrldhrlbbmkYYkjZhpjWesiVgofUgmfVkicUlgdRlcbRgfbVgfcRgedSjefRkmhQdlfNfjeMhgdMdhbPahdMcpdMcsgJaqbJapWIWoYKWrZIUrcGYvgCXsbCZtSAWqXARpcBQqg9Nnd5Rna7PoZ0MkW0NjW0KgU0JiS2OjR3MkS2JiK0JeG0JbL0LYK0NaH0IXM0PYN0KYL0BaN08aO04iQ00lO00nM00rT00uX00wT00wO00vL00uM00qM00nP00lQ00nP00pN00rO00rP00pJ00oL00lP00iM05vW8J/dEF/eG9vaLAxZOBxbSEwcSGybXHvaXKwdYJqfZLqhbKqZbJngYLmgaLjaVIkbQBkZO8gUK5iTK0hWD1kb90ja70nU20oL00qI00qM00pK00nH00lH00lS00mU00pQ00qW05zY0I+Z0BuX14wV63rXB5rTF3rSJ8pXL8jcPDhXSClbQCkbUFfZTGleXEjaVGldWGlfXGlbXIlfVFheVDggP8jZQ4pbP2tZL1uYM0tXJ0saF0pVH0mXI0jXI0iUJ0iTE0gUK0eUO0jWK0kWI0jaO0kcQ0mdP0kbR0lbb2ofl5skm7vks8wkxAxlv7yorB+qmC/qtC+pvEypvEvovIsnxGrn/ForxHgnwGgkvEhiwEimwDkksBkho7khp5khn4nfp4igm4ied2hdc4dae1dZd1eWZ0fRU0kST0kRQ0jQK0mPK0mRI0lNH0mMF0oQA0pS60oR40kN60eM40vZ9I/eFHzbJAzcK9xbPBwYSFtaXHscYJsebMpfcLrheOohdOqheOoffOmkdPllePkfbKgcXGgfVEgcS9eXN5fbL3icH0kXC0jR70mO40oP00pM00pG00pE00qL00sT00tV00tS00rR00/Z1J/e8F/dC7+bF5yaK6zaP9wZSCvZTDyfVDqcVGtfYKmhZJofaImdbIkgZIlfZKkdZJleYIkeWEhdTAjZQ9kXN5mYJ2qXH0rSC0rUC0qVA0pXC0pYB0paD0qYF0oUD0nVH0oRG0nUD0nUI0oUC0oQ90lTE0jSC0iQD0hSD0eUH0hUO0kVP0jTQ0iTY2kWe3oZf3oac5pcY5pha6njg7kld9iii7lloAmnwEnozHoluGskwFsmxEtpyFsotEtmqBtip7vhl6vjj6thl5tbg3qab3qZc1nYY2oWV1nVT1kWP0hWX1fXV0jWM0jSG0lRE0mSL0lQI0jOG0hQE0hRC0jRG0oPC0qSB0tP80uQ60uP80uO80rP60oQ50jP50jM30kN40kR20iQ30fO20cL30eN10eQ40lUDJ/dKI/bPDxdRDvZWHvaYIucaLwccNxefPtifRueiTxggUrciQvggQpjjPtefPobbHmeYGocWBlaT9lVM3kUJ1nVH0oSA0pOA0mR30jQ00iN00jM00lO00mH00lL00jO00fL00yZ0HyZ0GwZ65sWD5pQJ6sTL6oROCsYREvZVGvdXHrdZJkfbJjbdKgdcNibeKlddJnfeMlbfNoicKodcHqeaEseXBteV7ubS6ubQ2sWI0qVH0oVF0nSA0jQ60fT80dS60aR80cSB0dS40dN40fT80gW90eXA0faD0hYJ0kYX0nda3rhc3shi5whl6whn9xjmCymoBynsCxprBxnrGvmvGuo/Gtp+GsovGsnuFrmtDpkwCpis9men6hej3gej2efk1dbi0gWY0gVY0gRY0hQT0jPO0gML0eK90dHA0aHC0eM9CkM4BcD00cI00XF00YG00WE00WD00O900XG00aI0AXB00X500R400U200M300S200M000M200RA00S100O000P000S000N000M000L000G000C000B000C000500080004000400000000000900070006000000000000000000000000000000000000000000000000000000000000000000000000000000000000000"
ENV[53426] = "00000000000000000000000000000000000005100C940GDD0FGI0JKF0LOK0JMM0JQP0OQN0PTP0SQR2TWV8XXZ9bYeAeceAfafBfgaAehbBdkcBblhDbqfCaseCbuiFbrgGdriFfpgDeukDdwjCdukEdxnFdumDbxmBYvmAYylDcxlEhyoCizr9lyq9lznDk/oEh/nDk/rAh/u8j/sBf/lCh+gAc+YBeySDbzMEdzGEgzEEgzBDgyAEkx8Ehw7Ehv7Dnt6Bqs4Cmq8BlpAGlo9Cgo8Ecm6CZl7CXk5Afk89ilA7Ye8Agd6Acl86cd8AUd99Zi78dc6Kci7Saf7Ydj6dbf6hRd6jfa7moXBopaCqjkEpmeCprVBnmVEikSCkqWGizcKkreIkmdHisVIhiWJhiWJlmXNsrcNusePwjeQxjdUwbfXvedYsffbslgbokjeqhfjtelirgmnoekpnenppimqnrirjvpsnrquntqthxosixpwlsqwgtr+mwswqutvsvsytxuxwzswxusyxtrvxquuvnqtupttuumutrrqtpqsykstzjoryhnrylrqxnprvlqqteposgmptmmppvloq/ont/kmtvkltsjkvvhivvjgsyjhn/ifg/habzlYgodVqieSupYO+tWQ/rgN/+bM+wVIxqYFvgUGsWOEndNClbNCkcPDgiMBliJ9saI9rXI8rXJ9ulOBxuKBx/M9y/I7wvN9uxJ8xpM8ylL9ytXDwsZCxrT9+vZB+xT9zvQ8zhK5yoTBvqiFsnjDroe8pmVBmjUEjdQKleQRheRUlbQZmeUbneXdreYhtibmrhdoqifrqifthlisdkixeimydko/bno/Yip/Upp+Qkr/Nms/ItuyDvu/Awu/7xt/7us/0yt/1rw/0ouw3ttw1luv0juv6puv6mvv8nuu9ntvCmvy8lsx4jtu0nru0jut0kux0drw0ktw0ksv0mru0etv0esx0equ0guw0htx0jvv2guv0iqy0ksx1mtw0psx0ptv0rtt0ktv0jtv0nvw0oxv0nuw0jtu0mrv0mrs0jqw0Yoq0Tmt0Qor0bnr0bms0emv0Yms0Zjr0Sjr0Tlq0Rit0Sjm0Ikk0Mgn0Min0Vdq0Sho0Reo0Bfm0Ccj5HekKPekSEdoWPcmbTbngZajihbgjmcimjbjpeecptWfqsccruXappaanpYWnnVQpgVPpjUKsmSIukOHtnOEtrRJtvQGshOCulN9ukM9vfI6thI5tjIBuhH7wcH7vZG6rYG3uVD1wWE2vYD2viT5xkP3xjL2vgI3voI5toK6rqJ5mnPDioWEigQFcaQEeeMEjnMCooKEpmLGsjQLrnRLsfOLsgLJriMKsgLJqiJKtdJLvaKMxcHM+fMJ/eIM+dLO/ZJM/cJMzkSRznUQzjVMyiOLxsNKvpSIwuPIzsSL/uSN/xVMykTNvjUQtoVRtlTQtpUUrwXYr/ZYssbYqdZcpoZeojghncdipdhkujdlugijsfkltckpujmttmlsumlttrnrqsnuqnnvqmpystoyurp+ssnxtrpyxtuzwusxunvyust+uwq/sus/spsztut+szvzsstypntxnpswknrwilpyonuyqlqxrorzsnrytrsxpnpvmqq+hhtydjr+ZhsxXku+WnvyUkuzTfxxRevzQlwzLsx+LrvzFlvzFcwzCgvx8kswBjrx2gvv5ctx0fvv2kvu0msw2nww0fvv0dwt0fxt0gvu3ext2dxq5gwp7fwj9cwm9axm9Zwk9Ywi9Yvi7Xvg7Zti6bsc5fqh6eoc6bnf6QlZ7Okd7Qha7NgX7LeV6KdR4MbO3NbK1MYM1MYG2HWF2GV83FUA3GT84ES64EQ22CQ00BO00AO00BN00BN009M007L007K006J006J005I003H003G003F002F001E000D000D000B000B000A0009000800080007000500060004000200020001000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000"
ENV[53737] = "000000000000000003070A030330000A000E407HA06G47FS002F00065IA90Q500800OCeUE9cTLBXaNQRTVeWgGZPP6RIBLVISAbNK6TQGSNKeOMLVFNJVRGRfKGUaIGNbJIIXSeUg9dIR5ZCIMVFGDMFB9FC4ggdacscdJlUQMhRQOmVjFlPWGXORNTRjTVUgRTZfcTjnUPbeHKMRKINeThVfAkKKISRNjTvuVTpoKRchiqnxeulpIpXZYiacZnYZknnncjbXNfRHfhclcdZcqnnsaekgPYYMXeWgRuYgCpNKFTMCVXPOKUPI8NKChkosf/msWvfdVmXhetgrZqmfUgbWZgYsdddqbZgnpZnwbTdrRPUccYUVgrbZUmSKNVYKld/xaVztcYquq+tzhxouWodfOmZbUsZjTqpdTgbVjgdxafbmVcYghWmwWUciTUXoejdsSweoJjTcKoORZZSRKUQLdRNL/xv/vqpvjhgaooeuhyfoWmcbhTZrkZl/cagiZQXYpcuyZOalSSQZdccsarWfXiZiZWZlZlejMaZZYZXdqyrqfrfdcnYMalYROtVNNjmYGXUE4aI0PbRQUQOJaToZNJREJEG1cmVcUwSPJiKBLSEBSUNJCRNHSMRQryqvqycmksVajqYVevdYkkngmjVTicZXjdfjmehjsdnqlQdhaNmkhkuijtsnjgnblb/imZ/nhW/ghhtau/zwnvvkfnughovmguocnlwjjgkZfbvVfenkmZzjwbyimUpdfShbjofqgthekofmmnbkmfiqjlYqrpnpv/mplvdedrYbfvecixaXojWblaYXhYdahbZerdoqpYmkjZehdUtmiknqlqwnodeZqZ+imVsenWvfsppqpxzmcspaYo+gdrpcmtpqwmeimdhWfVxfjbojpYyprZzlmWwdlZ/lgtvmgryolcubkcyiiYzcuZzlpeypq/rwixgifobdhtgfhslhlhgiieZbiagelffiremqsehimYgllXugfqrminuinarjse/qkY+lkaznpvxqrwysernccnyhdrskerxknnsmiiwcibvfqasmvX+oqYuokWijjhcofvektndkusfippZqmefkllWqvvusnoysgfsqblxobyphmoiokbsojXofibmfkTVcmYvrmVohlWwenclskpohtmujqXlnuVvloTkdobbeqyttotjfhokidqseetrlrnsqllpkgdjbneuqmZnglhyvjWhjiXujjmjrgxpmhnmgfVlfhblahVhZiVlbpqtyquppmqedjmmfivccyoswoggqociklbhnpXdloYnvmSenlVehmidhhtjgljafgWZYeSbbmUTYoWSg//v//zhw/rcnypenpwcfvrosljdqaefwrejngZaqter/gfgqWXberqp/jvkpmlfsmmgwqgetZcTheggpr/u/fxkuVoehrvhpeyapijdtcefsVcfpbbbmZWfpbdmwQZYlOQaYaabmRjQUcXMQhRTXURJNDPKNmYWa/nkl/dYXrZKJnaQRfdVViVVUbaVdMZVWYPOSUMQeUSZcGUMSBPIQPaQZGbKMKNCIPJNaHLIRLD9LPRQZEbTc4UFN2MBB8QBERRGLG9DF7EBLBE9JI06EF5LPB8IO003D007B0FFGCEBD0088E07B82006000X6FOcNENbF4AN400G900DC526103100B20062000203K000A00000000230B00000000000600000000020B0308000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000"
ENV[53738] = "0000000000000000000008000260000000000031026134GD007600D80CR80PND1GP627U879fI35dD1AV3HcbSCYbK4PXF5RdK6YUDDScJBNVD7Ic87LYMDHfMQJkNJEcI99TFFVQWCfUKEXRSJZQQJUUZIVOWLYXXUoeaNjUOCfNKFiUNHnRIObPMNRNJJNVKJSTRQUcaTQjZMRXVHLkZMahgNkrcTZbQUSuWRPoUSQrWWejdWsvgKmmSElvYKkpUPpkfekfeVaZPMQwSQYocWVufbWxgVVvXUQ/bQoujNsziVdrYUb+dSXwUeZ/iaXwfc+wtSxigQpdZSrgbSujbWilfTecXSagYXehebdlkefkfXZffXUwdQnpgRqygZcpedd/lVY/hVZ/kYrwidx+qRtqZNnycNpuiOtvcXoxkUiuYRbzWaarjfW/hdYylWWkfUddhStfjZofegsgebpakXfhhWlXngtumZqypRhvmMgwjMwveWqjiVcqlUXrcSaoaVUYYWWumYUreWWxaWanlVnpfbougdWofeVxjYSoaZZdYbvsoavmdTpjdNpuaPsqeanvnXlqfRfpbWctkYarcXgxrUZlgTWvfTikkSwskSpkaQXpdRajVTVlWSVkVZlusavpnYsiaUknbSteWiourcihoablfVaghZZhhaXosXUijXTddXfebTtkcWldZRXaUPRdXVSUUXUOQwzw/z/jtstejknfjYvccisqnXmelPdhtaekkMZafgdt+SfinJYcbboqwWwmoWjinVnfochisLcVeKXYcd/w/SxnsGngedvklM+dhWnisPggnMfmqRghnLbejSivzIfioFXfbTemrJrbZXiYYaadbTcXWBcYWaebaz++v/sqitobTnohccugbkmoidplnOqnlcijhTdeoalvtMmjiFjZcVsorNxieSmcbUeiqPiinXcagVkkoP+wzHuilBodXNpfdZuggZflhLfehJlfidVgjUZnmWgutHYfjDOdeJntnTrkhSenibalkWfaVXaVZqdot//x+/unormdalphefukcallkWefnVegodghgYenzVerxNbfjLYedfsryVqklYnejaljuQfbmWZVbYssxd+t/QtllMpfbOwiiTvhrPnhoWhmtOgilNebmkcutYjpxIVdmJXigPnmnTpdgWbZhQacaFdVTEVVVqwwxw/ww/rigqrebltjhlsrrghipenosdnpkefifdhv+YepuadYicfimcugiiqhpcnimjmotcjfqPiXkowyygtssMphfVnjiMthcSprpJcffNYgnHajmGRcjTbxwGflp6aXZZdrlRsriimheRTXcfeggRcXTBTROvoyxwzrttwlfgmhbeufYkrsebkjaakjtfgimafigjbu+WdioVZdcempscxmramkgcodjejjtZecgWcbik/z/bxpvUoihivhihzfncsmqbklqZhnpdekoXjbhaix/bbhpWcbfYfqrXsdbbkceffebbghbYdZYZdZb//zv/xqlvsfampkdjwkbgosjgnjlbrpmglgiagihipuucmmjVmjZWopqW+oeYneeegjpeijoigceahekY+v/UvloQpeeZokgbvddflpiXggfVljkicfkZZmjblwsZhgiUUbWWnvpVtjdZjmlbckjZgdXYgWYmZkhz/z//vkotogZqsmciwlcgpskZljkWhhobgejbcgpbeqvVaeiWXXYZkmtMmedVcVcTcbkQZUfSSRVSfhnTphpJjXbEbTPDgVVJjRdJXSZLSVbHOQTIQOVPNYcJPacDNNQEFKNEPVUATLN6CEOBHIOAEEO8D8CSPPSZcUWbQJONMFGKOGHELGG87BGBCHVDEGKC6AA85FL3AIJ012736557F544D170706176E0304060009770904000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000"
ENV[53744] = "000000000000000000000100010607080007010D010F0HOL26AFGD0DHJ0IJK1KJG0ILE4NWH6NWA0LSP8QTM5NRK5QQVCUOY9PSb8RGR8M7UDUCP7QAXCSGG3RDF1P5CDR2YgfFGRPK2FPF17NFL6NQPBRkJFPaYgeaYccTYaVGKMQHWbdPchiOZbTSHJJLcIOOdKWDZCHBkQWHYA9HR38DS13FiqnRTcQOILCEJE6FhQXNN3BQF04pULTw912ngMVTcEGTV20NlShOeDGHQ15DfIMKiNWGfIOMnWcUaFEQYJPTSJKMqxsUUgTIJOERLFCOjLUFT7DGL0AtZSczD0AsgOcegINTN27x/mwsnWXmlJRopenyrlrtobe+yrvqnfrkiXgmiXZv///morelYjVlZjMjklnhcZfjjdj+wrv/fhozooqsqkkjjjuwqmpunbXmeVNdpZbolekrodjyzq+pkkjieXZfjXcw+//klocdbbPfbQHhkbpfhXholSWttszqpswqtprxxpnomiosshotrddikSKgldonjcjtpejyxsypnfojfWXhnXhsyz/lvvlhfeThYTLgfbidcVYbhbpzwsv/gYf+eemzunsjjeqlicjyrehmgPKblUYfgVWvrkruxq+nnggkccahoajruz+psskbehQdcXHfgamffSZloYfuroypnnropqp//vwpmhmjjWbipajabTmWfUmYaSmZlXnZqatVgTnVZPoVgWpWotuWglrgdXlmnVllpWrlhRomiTpohYtxbRnqYQpoqXqojTqijSojtZqlsUrhrUmRXOmOoZqVpTnWhPmUVLnKYLiIirvQemlYRXhXJQiSQJdVPIeogRfwhnqocmgjrssWcdbHehqXWecVqvsYZcZSUOUYgJSUnUeJlPZGlSSQZCDNeFKJbefSlrlRSfPDOLF9cMTNcNRLU8HXRHSxQGJrE16kpUbafABJT7ORnTeUeADOaCIIX9EJnSWJpUgRfOOVU9AVdNSWipmFfpfMUaLGMHERdJPEXCHDTAHYUMYyPGOqA08enVhgY8EUYNXx+lttkRQomXksoZb/wmsyunuxrjkrgbilpcmnklst//zlfsYjXkRlbjVmikkkggqvrpq+pik/gkr/vswpmfdkiio/voqqkZUmeYSmlaXxrmtophrsvjpnhliimakkhjmwz/ylhnXhcdJhbVahkZgimblukaonsqqkswx+/wzqqegmkdg+yntpoXRjjVXjkaixslsondjyxoqqkeplkakihVav///knocjbTQhaOKglhofdXlllgi+unt/edr/rptqncekkiuxslrqlUSkaPJgpXbuniponbgvzoymimkkfaekiVXw+//minbddfMfeWIekcnegbktmQbuusxqru+twswvwknpnhtwhnxzOTosFNma3Hhj1Pqh7OlG0JkA0PsABdr60Yq00Ss44cp00XrD7Xp20Tt48gr00cn10Tt00Oo07cq00bt00TmpIPr+2Pqu0Lmi0Nol0KkYGOkG0Ml30Hh59gl10giD0Ue6Bgo34TjG7Oj50Hd3Aan41Yij7JcsEDWt55Pv85UpSHlgKMj/BKpr00RkHTKf1K7jFTaU05EHMQK3FUQDKhm00GQ03MQ3DbYFFZd0DSK06OJAFkh00NH0GKE0NZO3GfM00I07193uDMQk000S0C0W090S8JD70000EI901J607YO00D000AA00MK00BS0024003000KS4004S032P0C1V070G009F002P70RM001A0002500600010000000000000050000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000"
ENV[53745] = "0000000030003000ED68860965039500LUWXDGJ6E2E0G5F0FHJLFB8EJJEIaXSVdHKRcSSUVUONNOPacXTVaUIDTLD4KXIKYVPUZYNSikbkZVXUTQJMRVJNjnsrWZcPRPQCTQF5WZSeUXOXfbIMjkkqhhkoimhkopgfgfbhlmbillXWbeNEagYiifYenkZdttotkjblfbSUdkUepwx/hssheccQfWRJeebhbaUWagbnxwsu+fYgzffmyuosjkgrmjekysfgmhQKbnWZghXYvslsvyr/noihkddZhpbjsw//pstkbfiSedZIfiboggTalpZfutqzpopsoqrp//wxqniojlYcipajacUnWhVmYbTmZmYoZsbuVhUoVaQqVhWqWpvvXgmsgeZmmpWnlqWsliTomjVqpiauxcSnqaSpoqZqokVrilTpjubrltVshrWnRYPnPparVpUoXiRnTWNnKZMiHktwQfnmYSYiXKRjSRLeVPJfphSgxiprodnhjsttWdecIgjrXXfdVrwuZadaSWPVZhKTUoVfKmQaGlTSQZDENfHLJdgiSmslQTgQDPMH9ePUOcORLV9HZTKUxRGJsG37kqVbagCBJVARRoUeUfBEOcEJIXAFJnTWJqWhRgPPVUAAVePTWkroFgqfMVbMGNJEReLREXDHDUAIZWOayPGOqB19eoWggYAFWbQay+mttlSRonZltpac/xntyvpvxsklrhcilrdnonout//zlftYkYlSlckWmjlkkihrwsrr/qjl/hlr/wtxpnhfkjjp/vpqrlaUmfZTnlbXysnuprjssvjpnimiinbkkjmowz/ylhoWhdeJhdXdikahjndluldqnsrqltxx+/y+qrghnldg+zouqpYRjkXZjlbixtntooflyypqqlfpllckiiWcv///lnpcjcUQibPKhmiofeZmnnik+uot/eer/truqodekljuxunsqmWSkbQJgpZbvpkroochv+pymjolkgbgkiWYx///mjobdegNfeYLeldofhcltmRduuuyqsw+uyuyvxlnqnitxiozzQUprFOna4Iij2Rrh8PmG0KmA0QsBDfs50Zr00Tt45er03YsC7Xq30Uu59hs00do10Vu00Qp09er00dt00TnqJQs+3Qru0Mmi0Pol0MlYGQlG0Nm30Ih6Bjm10hjE0Vf6Cip46VkG7Pk60Ie4Bcp31Yik7LcsEFXu77Qu86UqTIlhMOl/CMpr01RkIVLf3L8jGUaU07EHOSL3FWSDLim00IR05PS4DcYFGbe0FUL07QLAGkh00OH0ING0MaN3HgN00J0A4B6uDMQk000S1E0W0A0S9KD60000FLB01K608ZO00E000CD00MK00CS0044003100LS5015S253P0D1W082G00AF002Q90SM002A0002600600010000000000000050000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000"
ENV[53256] = "00000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000020000000C900F3007000F0000000J000F0009000UI00F000PD00NF00N300TE00PA00KK0043000000LT00MJ00eP00ef00bZ00XM00WI00bO00K1005000YI00SI00fe00XD06WC0e860gN70MgK0EeH00Y800kV00VH00lT0fmQ0oEM0oCA0m300m730pCD0i540kGK0c340k9B0tGU0elv0Fv/2f//ZofwclLebkIXcoakklmpmloxnexxggoibkqnNcqoPvvydtYiljUfnhvylimsml/+klilnqilfxORYqYaL/rtFzWiIlLeQiphSqlhUmxtSvxmPvoaIxucA+cTSx+yfsupcpqgYlhfgqnhmnsinjzkkfvbfgveSdsaGtlxUtYrdmLfdkiqXpilWkynfkxzjhutkfohjfncavrodwcnkrQgnnlgmnfimqrqksiWnvgdgvQQavWaosmtsxlhrvggqopklsdjiupki+pin/Uil/UmywSh/uSd/xSh+wPd+uQg/qOc/pMa/qJYzqgsuts/mp++w/euwxMfwwDbspXjqmlnmrnwknxwirogivqmjzrnqvuxyrXQ+vSLwsvyvjlpvn/+woikymihzsLKyrYVxqqkrqPDlnB5hlpcmhlfnlwtpkxlqnoYsruatkdLrcvZqipXqhiOrg+pshjVtcsgtdpgshnTpnrcimmWchffbaOLff95ggbjhebXiZrdkVprjamkhZgVgTeQhWhViYP6kY90kWaKjXSHheecdeUAXaS8Re41UdF1WSYCWPU8XQO0ZQYJZLH2YKWDWTVAWY05Wa00XY00ZU00ZW00XW00VV00PR00IQ00FU04IJJUIDUiA5bbQLBORP00OP00MO1AIGEGEBGOCGNN9IE57NEA6MEBBGHJJE00KD00F3DFC316B5JGA100B000A50080005000000000000000000000000000000000000000000000000000000000000000000000000000"
ENV[53224] = "00000000000A000B000G000H000M000P000Q000P000U0Y9X0pDV0p9a0mFY0eEZ0dHe0nMf0dPj0dOl0fRm0iNn0cQm0dRo0WOm0jQo0dTn0fSn0hNm0YVp0San0cWm0ddl0Yco0cfn0ehn0Zsp0afn0cdo0eas0cdq0fdo0bZo0fXr0cTo0hYp0pVp0jTn0nVn0qUq0sWo0qVn0mWn0nTn0pXo0kVo0gTp0lTo0gWo0kWn0lTp0jSk0hQn0iQl0cRl0eSm0fXm0cTm0aPo0ZPo0RSl0YSs0bPo0XNm0ZSn0fMn0aOp0YSm0aPm0fOm0eTm0jWk0jdq0jbm0jks0hhm0jlt0gYl0fbp0kkt0ehq0lqs0das0oWr0odu0lfu0jfu0sjs0rju0rpu0lds0ulv0uXr0oYr0lau0key0pey0lgy0jkw0iky0lyt0e/y0h+t0e/z0c/y0e+w0gyx0c/y0e/w0hzt0jvr0ftu0gwu0ius0bqs6muu6msrAhnoAjlsGjktHuiqBlhu2lfs6qgtDydqNqetOnbpOsdsarYqYibramancnYqTmaqOkXsWmboQdbtTmbrHnaoKneqSlYnIhZoImaqZjasenepfnbpfkZremXsUjcrUmdqVjdsTictTictTshuUngvWlexTlguWwhvRseuasjvaohwYrixcieuapjvYoevgnkvSoitMoruWpt+RltyatvyXkvzUmqySkvxUiqwWnxyUjpyXlv+bbs+Ufr/Nhs/KiqzPmi+NokzQnk+SqjyRvl/YwlzZpmzRqlyRphxatlycphwjqnztvjyrymynxiygxmyevmwcnmwbykwozmuw/hxu+iut+jvsrgvppjxvpjvymkzvvmxuqiwu/lxx/m+t/jws/kxuwdxtwcytteuxsfxxxgxr/jzrwfxrwgzqucypuf+opfxqth/olg/onfzlrh/npf+msjyloj+kmk+fpo+anjzbopzSln+Ukl/XmlzYmm+bhkzVim+Rih/Uji+Ynf/Vrfzipixmrbynkcywngzpoixmljxitlydqlufkjwgroxksqwklvvhmmsgumxgukuhrxtcmqygpo+glpvamrxjntxrsovroruiltsojrtrfqulgmtpgpuwgorthorhglphiluhfpqdesskdtssfrqkbnqZenncZrqacroefipjbmmmdqpeclrsfjqnftqphsqgoqqkhmmsknrzjnopnoponipmskrdulsqqnqtnsqs+pqsxko/xjosttpyxqp/wlq/vir/uoqsqtolhnqoimqmorquqssylpo/hopzhpp/jos/jlqtohtylkoynklwmmkznskuhnknegkugikjhomiYoljdjmmgekqkmjvafgnbaeufldwemdvckezdhdwhigsiidsilcujgcxdgbuYfavceatnkeslkctihctncdurjdmojcnqcdpnZaksfckpibkkdamgbanqjalkiZjhfZficbcjcadlbYekbVcfXXZcaWdebVcfcXaagVbSaUdSVTdSSSbSbRZTYPWXUQTKTPeGYPiEUMbJMNZLUMcKRNaKSLYGOMgFLLgCPLUEQKSDKJRAIIRDIFOAKGW9LGd7KFXAIEWGEFZAFBV6GBRFDBZC8Af7CAV2FAV9A8X578UCH8cBE7e5B9d445X876RA57S654MA14F002E042I843N2A2N352M111F000N030Q030U000R000L020N010R000N000O000N000L000R000L000J000J000L000N000L000H000E000C000E000D000A0005000100010000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000"
ENV[53234] = "00001000H000D400O703K705QD0DPG0EYD0EiN0MgJ3MbG5KcF8LZIJLeOLMfJJPfPQPeNUQjMPSaKYUbUWWMUdXTRhVeNaXcTUXlQTWuVZY/WcZ/SYZ/TecoRabxOfa/QeZ/PeazVga/Rnb+SiasOddxQcgwTYgoQWjqSdlwTjmxcilsWqrnfqulcptpewyrdvtjfsrqiqnsfsjqimjwingtohf+lbepnhfvogiwqf/sfd+shWtsjZrirdrohatticqtketqlfupjfqpehqnngtvloqvoZptpbrkfXqqeVqlmTqZjSrpgWpzeYoohfqugbpnhfnwZhoxhglshfnpdgorZYnsigoqgZorjTolnSqolUopgUlefSmZeRklbSkpcXkqeXlndZjhbbhkccidYchZddhfaffgekglfkhphnkneunleypoezqklzpfi/qjl/qoj/pmkzooj/qplypmlwoaiumYiunlfpkmgqjnbkjgYglTeilZfnpUhquhcqspfwxsltusjsslhpqmnppolnmmhmldgikZmiiclakjlbjnkbrqnb/ojayjoevdkivYmlxppwyqsw+pmy+npy/llzyfoqxSoowTvvuhvswlxrvfpsvasrvjuqsltmvhso/btl+gsixnqexlsiziqfxlpgwpqkxltjygmi/Ysg/Suf/Zqf+dwaxfncxgmZwblXwSnVvRkTvPmUwdkUvijVuhrTuhlYsejSrRiUsUjRrVjMsZhOqagMrYdKtOpNqanKsmlLtniKsclMsaoLsfkMsYkMrZkKsahMpZiLsdkKrflOtdnLtgpRspgOrsjOsqeQrmdOscmQrZkNsWkMsQlKnUeKkWhIjlcGgqcJdpXFbgTEXaZGWMXHUhXGVnbIShbGTVTKSPWISbbHSaZHSVSJTdXISiWFReZKRYZMScWIWjbMYlebbmeafnknkhbomXUorkdqqndrrjjwqjirookulsepnplnmaftkXtmlXhhmZdhshgkoihnsifhpijjnhfmnejquZfpxdhsvehuwelp+bkv+aux/ckuxPgwuIlyrRswufp/tkuzrovuqorttdstwQoxsZxvsftmrkrrrguqreulrisoqknlxjtruTzowhxtvmqwwgjzwSv/zTu/zQp+yct/zlszxpuxwu+rv+xrv/wswzxsvtyqvhwpwizuzmxixjqkxYujvWuswfyrxivmwgxpzYytzb/tyTtqzWyxzi/vyl/uylykyhvpuj/guntiwn+itoyfwsxevkxhvVsgwgwgtmwhulufwhwgvbwgtV+csbxguh/iuhziwg/fwfxfvmzdxl/kwa/gvb+iuj/jupwpvnxptjwkucxwtcssrYxqrcsrobqvqdnukYtvkZsojjsigjivjatqkQulhQppjVtpfjpwgpk+jpjnjjrmhemegZgieTjhePiffHggeZgfcYjbeXdahZfZckeZdndddjhYedmbggfXfgiXfegYeWcYdbdUdZfUedbZfcfbciaUdrbXduhbftaZcmbgeffdgfefdYffgNfieZgkefelikqnkokqjokskfmrndrtmblujclqkdmpkhkqkejokXgqhdjogjgmhodmipenijdkiUhihbilhiglimhlhkgkhggkhdgkhXfnjXjnibgniehildhmihgnjogliphnjjelkeephfjlllhmkheliidklfhnlZfjmZghnmaonmgjmfdmoiehojcimkYhnnhkomajoeehnXXenUbboXZdpdabneeZkabbjTVajXZZlXZakTSYmRYXkfbVkibYlgYXklcZnoWXnpXYmeZZnZhbomeZoogbolafnaeeocbbldiYlXfbmfdalbZgjWcUjhgekkWglieYlcfYkfdckhcaiWbdhTgbhajYjekbjlgahpkagkfYhbkeeZlfggiYfhhTflfZfhdYfWjZeciWcjlWckYbbhgZZbdiZbcZYmebasgbZtbZWrZYXnYgXiaYVfhgVkfdVhdeUcdbSfcfTelfViehYoeifqllllmitgolxpmmsnnosfooqapovQorvTnqtglpvljrwcjqtZottiistjituklrqhpvpWpurJj+rPitpairraispaj+sUhxrSiqqWcooZgzpcjpqXhqqekwrhjspclvpfgtplcqqsgvpsiypnnvojltqjjqllZrmablhOanhaaobkboZnYiagcjZabiYicgbqXjdpZhejbjeeajadXhYaVeYebeVdajYaWcXbXfVaQaQQTVMPQWJQNRGLNPDWJLBaGK9YCG8NBC7LEH6QFG5RGG4Q9E4TAI3VBK4VGJ3XAM4aAK2d6E4c8G2YCJ2PAK1LFG1K880ICD0G9I0H5F0J0B0L1F0P360L200C000C000H000E0005000300050006000200030004000000000000000000000000000000000000000000000000000"
ENV[53240] = "0000000000020214012700B8054B0C7C0BJF0EDH0HKI0JKI0KKL0PIM0NOQ0MQR0VOU0UVV0WUY0bVY0XXb0badVcYeWbdfSdjgXhjiTklkUkpmRjonQjqpQlorLrptOqtvIwswKqtxFsuyHow+Fw/+E+//Gw//Aqt/Eml/9vu/Br//Ar//8ix/Amyz5trz9tqx5pww7l/w6opw4omw6wmw2olw5npw2lov3mou2qqu0ntv0mpv0ktu0nqu0rsu0tmu0vut7qxu0rxvAu/u4wzu6mxtBsstGnvsQntrRkqsGhnrMrpsNmtsMsrrMtsrNrvsLoxsMovtLlvtOksrTpmtXqvtYjrtXqrtctvudoxuggstasuuXouuYlvuYrzuevyvVouuam/wdn+vYwyvgp+wXtyvinxvbwxvdwtvamvvdpzuclxvaxxucpxuYuvvbtvvgvvvloqxarvueqqvQruudnvtbtqtXxptYnutXpusfjvtbjqtkoxrgvysluurclosZqpqinqrcmppZmqrjhnqeimqloprfooqknprejssikqtcottcjrtcipvgnmunhrvbjrtYgqsceqrijnqhiknidlmeXcliddkaWbjbachfXZhcVbfgXYfiSVeiSVdcRVcoNWcdPWadPUZkLUamNTZgETXeLSYdMRXmLUZjPRWjSVYfHRWhHUXgHRXcLSWdRSWgKRXnJSZjLTYiSSVeQTXjRTYWSTYfTTYpSSZqVUZoVVZhYVblXVclfUakbWdrcVerbVdjgWdhlYfdhXfiiWhmmYflpYhlmXjjnajfnYjdpZkVscjeobmkqbnqvenowdoexfpmtfonxerqvgqqsholwjsovfqkshqu/irkxhrg+fqm/fslvfrmxermwfrtogst/htpxgqv/iss+frxxhsuthqvqisxsgqnzksywktwwoq/wqtxunt/rnq/q+p/t/s/zys/xxq/rwp/vqo/rnq+qnpytspxsrnzvpqy+mpuriqyriovuhoppgptviovqkpquipqsfpsrdnmpeqqmemhqbphncoiucpgucnlscpd+cnjzdogtbqenaoivcojtdon/bmp/bniobncscmhvdlZrcncofmWqakfndmgkckcmakWtdjaqblbqfngtflbwemZxcletgpawgmkljmdrjmeufndmfmjofoepeqftepktgngshnckfpgshoXwgqdthqdrdpdnepflcpbwdoeuenppfnpogmmugootflmzjnmwgojpookogoookpstnoh+nriwqptqmogyknhrgpkphpdyhmewfng/enlrfpiofnksfpfpfnlydps/gpmscnenfqo+fnpvipfzhodvmqcrksexhqhvfpitiriwjqiwhskohsgyhrXxgrV/iscwkueqhrctdrfrfscmfsXqesdpfpesfoSshnTvdlYveibkbiZnehdtbekmYfhjbecmXcbkYcagXbecVcZeXadmWYkkWZjlYZkqaYgkbWlkcWiieWgccWfhgVhWjVaZeUnilVakkURhiTbgiVaeeVghmWWdkXeajXjUpWgVgVUahUSflVXYiVakmVbetUbgrVWRxVibqWnhsXqdoZravYlfzaqixZucratdtbjjpYmmwYokrYjbsXoYwYtauYxawZrdwYugwarh/ZmXuamZ+claycrYydjgvegfvcgf+biZvbfaqaldvZrZzZrWwZkcoapalYkdtZlYrYiaqYglqZdcoYegnZfcpYfZqajenZdgnZgeoYfmpaoimZlklYkcpYhXjZeamZfalYacmYcamZaXladcqaebpahbrbiZqcgaraoVpcmYsdoXrenirclZqckbqcibsbbetbcjsaidsaihrZkgqZgcoYZkqYgTnXaZoWYaoVkerVkXpVoUuUmXoVfZsUmSpWlbmWpYtYifkYPflXdVnWMUhWTXjTafjSWffSXehTSZfRObeQNYhRPTfPVWgRUedQTXcOUecNQahOHTfNGVbOIZbLGbXKKTYJHfYJHbZHCXcH4WXH2RRHBSUH0TSF7RWG9ZSFEbVG1aUE0ZRF1QTECUVF8VRE0RSF0UXF0QXG7WXJ3aUK0VUK0aXL0UcN0QaN0GWO0UcO0QYO0JXN0NRM0SVL4SRJ4STI0LVJ0DUI0NTJ0TOI0LOI0ONH0QLG0JLE0EJE07KB0LIA09E80EE90BB80FB90EA90ECA08HB09DB0HDB0C9D0E8D0LAD0AAF09AE038D084E088D078B006B005C018C032A033A054906070B2606280507060600060006000600040004000300030002000100000000000000000000000000000000000000000000000000000000000000000000000000000000"
ENV[53254] = "ZN00gO00iE00Z300Q600X600dE00ZF00bD00T400P300UD00ec00ja00lV00kR00fM00UE00M400G500QA00aQ00kI00gG00V200P200V003db6Ahd20oZ00lW00kQ00bD00O700N800D000D0007000200000000000H108XR07jH00hB00V400O700U305ZK4IkQ00lG00jF00Y600XC0Gia5Akg00da00eT00cO00a400U000P000K00EbS2FhQ00lK00Y500T700WK4Pgf15mf00aR00dS00YB00X100Q300M000E00080003000000000000000SE8ScU5FnK00gE00W700QD00dMJdncFPtc79qN00eP00WM0HhhRenkGNrd99oc30nT00eI00S800OC00PJFWla9DqZ10jP00cS00RO9TlpPcrnJPqjJOpaOPkYUNbRhXUSraPSnjLbsqNXuwQc//Ty//j///s/v/zto//ql/wkj/sdi/wkk+yncwuiYsrdXqpefrvzqyxuZkyqTguiSdufTdpeXidiTXytnsuoZdxcMUphMbseJPtnbmtnXk+rRWrobjtrXSpiKJngHHnZENfcVifYONpkVdkkWfodflwxqr/sVX+rWWypPRxhSc+pdluvbTtlMJumIKvigkszpspsPNumPQxnQLugKTepSdqrZSxtqttpbWtkKOonOZjhNOwneonhRTuqdftpdipmSQmhRTnfIMniaaeudjhpOQrnVcmmVdphbovvkrxpTW+rnmwmKHwhLZ+pfmvoaSreJKtgGHtiUZrvyuxpyfqmybqmxZogvYioqgejoawtsovnsZyptjnruekmwW+txqsywguvwYkx/hntyagtzZetybbuybfwvjmstYuvzjfpvarrzsztyovsta+lraxmudtkrgynsqxppexqrbujtbtluiwrtrzvugvvxmqtvlqrsfnutjqtrgz/wututgyspaqtnautsjvursqrghwwlhuwfgxvsjmqolinbJgjgmgngjcuqlmuonikfMjontuwlwywqcypbRzmYTslgixrir+oTXwrYYsoPQpmhnvygswvYbyvYWspSVviJQohScnbHKvuotktdnrsTVvpSewkPNurdmtqbmyuUXtumpuxfbnublmooimleWjkeklgXPvpacerabmodjxvmq/pYYzwhaxxectzllxwhkrviSsyeSnubRo+ihp/tur/cYr/dNtxhMrrePgtdgfwiaw+opsshZunUPokWbmlldwyrunvfYquWKtqWZvojglvpkjufdlqUQmsfjeuebvulkqubTssblwwltyuZZzsRPzpPKyokj/qjmwzbStuTJvnVOvogivtjwsqpdquhatrYXsoZTlmbdprbQqwpsutec/tVQlsWanrQJxqdnqrUSsnVWlpchjoVPininlnnimmfWdsejdpaTrqhikmafprcnttioyqUS/kHEyeHGteRZxsdpxqYXwhHJthFIskbcqyrwwqVZvnUSujVQthKSjnSeeiQPyrqusoZYxnIOnnKbmiPLuqgpusaiyxTVsvfhuqQNolXXgfNQcaTZgnvlognapqpjgjulnihlxqwt+rgb+koexmyrsowrxo+x/ozturzsskyrrkxsyz/+/vztxuzsupxqukypro/sqrwpwy/wrwztvjyrrnyqtgwotrzwqt+uyu/ouv+sznznpoyrjlvqheyrhmxsfizppp/qinzrnj+txrrv/psd+mhYviaQvkcc+pfmvmSRqqOMroJJrgafsqkopqWSpsihsmOLokKTdgSemfIJxxpvqtgcpmOPsqSZtpVOwsdmmqXVsqhjvtjkq/eSkxdSnqZPnlcRltijotdUrvkhisigmqmowvnoxqcW+uhhxrYKxoVZ/ukovweZruWNtoXItmdbtwswzxiaqwgRrsiUnogRkojfeukVx/vtwy/eyuzeooxgmpyc+sxoowvjqxvdltwjsqxdiuybjrvYknvdltxvgwwdvutiqssXxrprxxwtxsuZztrlzplRwnodyoonyslWxnpSwolWwnldtvopsnkXwrqeupnfwkmOlplctrnV+srsurqexlsPnqsUqrujux+xuuqhyurVsurjtzwlpuxqnqpZnkqievuhhrsgopvnjnpUnlmqwwqvutfeypUPyiRNtrptswkrzwbYwqhfupRSrmcgu/p++xbhxvWUvpYTvmQTnpZihnWXrwuvupZYxjRVnnYfoiUTwrglutZkztZbsvhmvtVWqunoiqUUgjcchohkomTVmtrmglPLjqru/ztxyucaztoosuoixmhftrkotuWXrvnfonUOppjqtuuvtwvfqqoeqsqhmlumkuxrqoubus+qsorcvntjroyithvfiu+tmtudpvxjsszltoxglpzgfq+mcksnhlxjglwhesyoqrwjpnwnwwxqwmlZxmjVxhiVsijivlomujiZtliXkikZjjnkqsvytrmikxojnnnclnkbjlnmmklduvtutvjmywbZnqZcupZUttiknqNLspgflshlksbTjnWimllhojiekjgiohXSlutodqcZjsmr+xqvwsqbzrbYtsoixnmlttipusZUvwpitmUKtqhntulqtrUXvtlhuujfulaemkeihqbRswtorpYXvnbksummssZVjschotcjuufgqtmjvtidkrgbkorlimqmmquljnumev//tz//u//wt/wy/xqhzugc/rabzlbcxpgn+sXYxnRRvjHMydJNwxdoxsRZxsOMvkGDwdCDonYZmnVQidYfplcdscDErg74lT00hlhmrqZkytNQqnGEtiD8mX80fY00bT00UYIbXO3FUT67WO00WN00ba9QfX05iN00YH00UJ00XV00aWF1WL00cN00VN00PZ50WO00ZY30fV00iS00eO00ZO00QE00PH00OC00IN00TK00cL00ZG00RF00IR00ML00RR11VR00cM00YM00YK00OK00GE00FB00K8003F000100590065000000C500FE00O900N400G800F500CA00A800K600J100M30087000000E600GD00B70044002000000022004000020000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000"
-- END GENERATED ENVELOPES
