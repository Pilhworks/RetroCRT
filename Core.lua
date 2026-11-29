--[[ RetroCRT - Core.lua
     Namespace, settings (defaults / presets / meta), internal message bus, event translation,
     layout math (integer physical pixels), black bars, WorldFrame + UIParent fitting.
     Contract: tools/SPEC.md ("Core API", "Layout", "Settings"). ]]

local ADDON, ns = ...

local type, tostring, tonumber, pairs, ipairs, select = type, tostring, tonumber, pairs, ipairs, select
local pcall, xpcall, unpack = pcall, xpcall, unpack
local floor, min, abs = math.floor, math.min, math.abs
local concat = table.concat

ns.ADDON = ADDON or "RetroCRT"
ns.MEDIA = "Interface\\AddOns\\RetroCRT\\Media\\"

do
    local v
    if C_AddOns and C_AddOns.GetAddOnMetadata then
        local ok, res = pcall(C_AddOns.GetAddOnMetadata, ns.ADDON, "Version")
        if ok and type(res) == "string" and res ~= "" then v = res end
    end
    ns.VERSION = v or "1.0.0"
end

---------------------------------------------------------------------------------------------------
-- Chat / sound helpers
---------------------------------------------------------------------------------------------------
local PREFIX = "|cff8cff9aRetroCRT:|r "

function ns.Print(...)
    local n = select("#", ...)
    local parts = {}
    for i = 1, n do parts[i] = tostring((select(i, ...))) end
    local msg = PREFIX .. concat(parts, " ")
    local cf = DEFAULT_CHAT_FRAME
    if cf and cf.AddMessage then
        cf:AddMessage(msg)
    elseif print then
        print(msg)
    end
end

function ns.PlaySound(name)
    if ns.db and ns.db.sound and type(name) == "string" and PlaySoundFile then
        return PlaySoundFile(ns.MEDIA .. name .. ".ogg", "Master")
    end
end

---------------------------------------------------------------------------------------------------
-- Message bus. Lists are copy-on-write, so (un)registering during a dispatch never disturbs the
-- iteration in progress. Every callback runs under xpcall: one erroring listener reports through
-- the normal error handler and the remaining listeners still run.
---------------------------------------------------------------------------------------------------
local callbacks = {}

local function reportError(err)
    local handler = geterrorhandler and geterrorhandler()
    if handler then
        pcall(handler, err)
    end
    return err
end
ns.ReportError = reportError

function ns.RegisterCallback(event, fn)
    if type(event) ~= "string" or type(fn) ~= "function" then return false end
    local old = callbacks[event]
    local list = {}
    if old then
        for i = 1, #old do
            if old[i] == fn then return true end   -- already registered
            list[i] = old[i]
        end
    end
    list[#list + 1] = fn
    callbacks[event] = list
    return true
end

function ns.UnregisterCallback(event, fn)
    local old = callbacks[event]
    if not old then return end
    local list = {}
    for i = 1, #old do
        if old[i] ~= fn then list[#list + 1] = old[i] end
    end
    callbacks[event] = (#list > 0) and list or nil
end

function ns.Fire(event, ...)
    local list = callbacks[event]
    if not list then return end
    local n = select("#", ...)
    if n == 0 then
        for i = 1, #list do
            xpcall(list[i], reportError)
        end
    else
        local args = { ... }
        for i = 1, #list do
            local fn = list[i]
            xpcall(function() return fn(unpack(args, 1, n)) end, reportError)
        end
    end
end

---------------------------------------------------------------------------------------------------
-- Settings
---------------------------------------------------------------------------------------------------
-- Defaults: the picture keys are the DEFAULT preset (a gentle 9300 K look: faint scanlines, no mask,
-- barely any flicker / noise / roll, full-resolution 3D); geometry, brightness and bloom are the
-- user's chosen setup (3:2 tube in the black monitor case, overscan 3%, brightness 40, bloom on).
-- The user's full screenshot look is the CLASSIC preset. (Background on the numbers: late-90s 17"
-- monitor, VGA scan lines were barely visible, a monitor at 75-85 Hz shows little flicker.)
ns.DEFAULTS = {
    enabled   = true,
    aspect    = "3:2",   -- "4:3","5:4","3:2","16:10","off" (the bezel monitor button picks it)
    overscan  = 0.03,    -- 0..0.06   fraction of screen height
    monitor   = true,    -- show the tube inside a black PC monitor case (Monitor.lua); needs an aspect
    fitUI     = true,    -- squeeze UIParent into the picture
    viewport  = true,    -- crop WorldFrame (3D render) to the picture
    retroRes  = "off",   -- "off","768","600","480": 3D world drawn at that many lines (RenderScale + bilinear)
    brightness = 0.40,   -- 0..1  game gamma + brightness*0.60 while enabled (restored at logout)
    colorTemp = "9300",  -- "9300","6500","5000"  white point of the tube
    tint      = 0.20,    -- 0..1  how far the white point moves toward colorTemp
    glow      = 0.30,    -- 0..1  phosphor glow: soft haze + faint raster in dark areas (ADD)
    bloom     = true,    -- the game's full-screen glow (ffxGlow) while enabled
    scanlines = 0.06,    -- 0..1  darkness of the scanline gaps
    scanSize  = 2,       -- 2,3,4 (scanline period in physical pixels)
    maskType  = "shadow",-- "shadow","slot","grille"  phosphor mask type
    mask      = "off",   -- "off","low","med","high"  phosphor mask strength
    vignette  = 0.30,    -- 0..1  tube brightness falloff
    corners   = 0,       -- 0..0.12  rounded-corner radius as fraction of picture height (0 = square, user preference)
    glare     = 0.05,    -- 0..1  glass reflection
    flicker   = 0.03,    -- 0..1
    noise     = 0.04,    -- 0..1
    roll      = 0.05,    -- 0..1  rolling refresh bar
    powerOnFx = true,    -- power-on sequence at login / reload
    zoneFx    = true,    -- quick static/resync after loading screens
    sound     = true,
    bezel     = true,    -- power button / LED / menu buttons on the side bar
    phoneBuzz = true,    -- GSM phone interference (buzz + picture disturbance) on incoming whispers (PhoneBuzz.lua)
    msnSound  = true,    -- the old MSN Messenger "new message" sound on incoming whispers (MsnSound.lua)
    screensaver = "starfield", -- "off","starfield","mystify","logo": shown while AFK (Screensaver.lua)
    powerSave = true,    -- monitor goes into power saving (NO SIGNAL, black, amber LED) while AFK (PowerSave.lua)
    powerSaveDelay = 10, -- 0..30 minutes of AFK before power saving (0 = at once)
    taskbar   = true,    -- Windows XP taskbar along the bottom of the picture; the UI / 3D view end above it (Taskbar.lua)
    msnWhispers = true,  -- whispers move out of the chat frame into MSN Messenger conversations (MSNChat.lua)
    msnFriends = true,   -- the social key (O) / micro button open MSN Messenger instead of the friends list (MSN.lua)
    enemyAlert = true,   -- the XP security tray icon pops a balloon when an enemy-faction player is near (Security.lua)
    actionbar = true,    -- classic 2004-style action bar strip (ActionBars.lua)
    barScale  = 1.3,     -- 0.7..1.3 extra scale for the action bar strip
    rightBars = false,   -- show the two vertical right-side bars (MultiBarRight / MultiBarLeft)? user: skip them
}

ns.PRESET_ORDER = { "default", "classic", "arcade", "tube" }
-- visual keys only (brightness and bloom are the user's, the other presets leave them alone).
-- DEFAULT is the starting look (its values are in DEFAULTS). CLASSIC is the user's own look (OSD
-- screenshot 2026-11-28): every PICTURE and GEOMETRY setting, brightness and bloom included;
-- SYSTEM / INTERFACE toggles are not part of a look.
ns.PRESETS = {
    default = { scanlines=.06, scanSize=2, maskType="shadow", mask="off",  vignette=.30, corners=0,   glare=.05,
                colorTemp="9300", tint=.20, glow=.30, flicker=.03, noise=.04, roll=.05, retroRes="off" },
    classic = { brightness=.40, colorTemp="6500", tint=.55, glow=.35, bloom=true, scanlines=.10, scanSize=2,
                maskType="shadow", mask="off", vignette=.30, corners=0, glare=0, flicker=.03, noise=.10, roll=.35,
                aspect="5:4", retroRes="off", overscan=.03, fitUI=true, viewport=true },
    arcade  = { scanlines=.35, scanSize=3, maskType="slot",   mask="med",  vignette=.50, corners=0,   glare=.15,
                colorTemp="6500", tint=.30, glow=.65, flicker=.15, noise=.15, roll=.15, retroRes="480" },
    tube    = { scanlines=.30, scanSize=3, maskType="slot",   mask="high", vignette=.65, corners=0,   glare=.25,
                colorTemp="5000", tint=.35, glow=.75, flicker=.35, noise=.35, roll=.45, retroRes="480", overscan=.03 },
}
ns.PRESET_LABELS = { default="DEFAULT", classic="CLASSIC", arcade="ARCADE", tube="OLD TV" }

-- Ordered metadata the OSD builds its rows from (and ns:Set validates against):
ns.SETTINGS_META = {
    { group="PICTURE" },
    { key="brightness",label="BRIGHTNESS",    type="range",  min=0, max=1,    step=0.05 },
    { key="colorTemp", label="COLOR TEMP",    type="choice", choices={"9300","6500","5000"}, labels={"9300K","6500K","5000K"} },
    { key="tint",      label="TINT LEVEL",    type="range",  min=0, max=1,    step=0.05 },
    { key="glow",      label="PHOSPHOR GLOW", type="range",  min=0, max=1,    step=0.05 },
    { key="bloom",     label="BLOOM",         type="toggle" },
    { key="scanlines", label="SCANLINES",     type="range",  min=0, max=1,    step=0.05 },
    { key="scanSize",  label="LINE SIZE",     type="choice", choices={2,3,4}, labels={"FINE","NORMAL","THICK"} },
    { key="maskType",  label="MASK TYPE",     type="choice", choices={"shadow","slot","grille"}, labels={"SHADOW","SLOT","GRILLE"} },
    { key="mask",      label="PHOSPHOR MASK", type="choice", choices={"off","low","med","high"}, labels={"OFF","LOW","MED","HIGH"} },
    { key="vignette",  label="VIGNETTE",      type="range",  min=0, max=1,    step=0.05 },
    { key="corners",   label="CURVATURE",     type="range",  min=0, max=0.12, step=0.01 },
    { key="glare",     label="GLASS GLARE",   type="range",  min=0, max=1,    step=0.05 },
    { key="flicker",   label="FLICKER",       type="range",  min=0, max=1,    step=0.05 },
    { key="noise",     label="NOISE",         type="range",  min=0, max=1,    step=0.05 },
    { key="roll",      label="ROLL BAR",      type="range",  min=0, max=1,    step=0.05 },
    { group="GEOMETRY" },
    { key="aspect",    label="ASPECT",        type="choice", choices={"4:3","5:4","3:2","16:10","off"}, labels={"4:3","5:4","3:2","16:10","FULL"} },
    { key="monitor",   label="MONITOR CASE",  type="toggle" },
    { key="retroRes",  label="RETRO RES",     type="choice", choices={"off","768","600","480"}, labels={"OFF","1024x768","800x600","640x480"} },
    { key="overscan",  label="OVERSCAN",      type="range",  min=0, max=0.06, step=0.005 },
    { key="fitUI",     label="FIT UI TO TUBE",type="toggle" },
    { key="viewport",  label="CROP 3D VIEW",  type="toggle" },
    { group="SYSTEM" },
    { key="powerOnFx", label="POWER-ON FX",   type="toggle" },
    { key="zoneFx",    label="LOADING FX",    type="toggle" },
    { key="sound",     label="SOUND",         type="toggle" },
    { key="bezel",     label="BEZEL BUTTONS", type="toggle" },
    { key="phoneBuzz", label="PHONE BUZZ",    type="toggle" },
    { key="msnSound",  label="MSN WHISPER",   type="toggle" },
    { group="AWAY" },
    { key="screensaver", label="SCREENSAVER", type="choice", choices={"off","starfield","mystify","logo"}, labels={"OFF","STARFIELD","MYSTIFY","LOGO"} },
    { key="powerSave", label="POWER SAVING",  type="toggle" },
    { key="powerSaveDelay", label="POWER SAVE MIN", type="range", min=0, max=30, step=1 },
    { group="INTERFACE" },
    { key="taskbar",   label="WINDOWS XP BAR", type="toggle" },
    { key="msnWhispers", label="MSN CHATS",    type="toggle" },
    { key="msnFriends", label="MSN FRIENDS LIST", type="toggle" },
    { key="enemyAlert", label="HORDE ALERT",   type="toggle" },
    { key="actionbar", label="RETRO ACTION BAR", type="toggle" },
    { key="barScale",  label="BAR SIZE",      type="range",  min=0.7, max=1.3, step=0.05 },
    { key="rightBars", label="RIGHT SIDE BARS", type="toggle" },
}

-- key -> meta row (convenience lookup; same row tables as SETTINGS_META)
local META = {}
for _, m in ipairs(ns.SETTINGS_META) do
    if m.key then META[m.key] = m end
end
ns.SETTINGS_BY_KEY = META

-- keys whose change has to re-run the layout (enabled goes through ns:Enable)
local LAYOUT_KEYS = { aspect = true, overscan = true, fitUI = true, viewport = true, corners = true, monitor = true,
                      taskbar = true }

local function toBool(v)
    local t = type(v)
    if t == "string" then
        local s = v:lower()
        return not (s == "" or s == "0" or s == "off" or s == "false" or s == "no" or s == "nil"
                    or s == "disable" or s == "disabled")
    elseif t == "number" then
        return v ~= 0
    end
    return v and true or false
end

local function decimalsOf(step)
    for d = 0, 8 do
        local s = step * 10 ^ d
        if abs(s - floor(s + 0.5)) < 1e-7 then return d end
    end
    return 8
end

local function roundTo(v, d)
    local m = 10 ^ d
    return floor(v * m + 0.5) / m
end

-- Normalizes a value for a META row. Returns ok, value.
-- snap=true (ns:Set): ranges snap to the step grid (min + k*step); the stored default is accepted
-- as-is even when it is off-grid (DEFAULTS.overscan = 0.012 with step 0.005).
local function normalize(m, value, snap)
    local t = m.type
    if t == "range" then
        local v = tonumber(value)
        if not v or v ~= v then return false end
        local lo, hi, step = m.min, m.max, m.step
        if v < lo then v = lo elseif v > hi then v = hi end
        local d = decimalsOf(step)
        local def = ns.DEFAULTS[m.key]
        local isDefault = type(def) == "number" and abs(v - def) < 1e-9
        if isDefault then
            v = def
        else
            if snap then
                v = lo + floor((v - lo) / step + 0.5) * step
            end
            v = roundTo(v, d)
            if v < lo then v = lo elseif v > hi then v = hi end
        end
        return true, v
    elseif t == "choice" then
        local choices = m.choices
        for i = 1, #choices do
            if choices[i] == value then return true, value end
        end
        if value == nil then return false end
        for i = 1, #choices do
            local c = choices[i]
            if type(c) == "number" then
                local n = tonumber(value)
                if n and n == c then return true, c end
            elseif type(c) == "string" then
                if tostring(value):lower() == c:lower() then return true, c end
            end
        end
        return false
    elseif t == "toggle" then
        return true, toBool(value)
    end
    return false
end

-- saved-variable schema version (db._v).
--   2/3: lighter picture (scanlines 0.40/0.25 -> 0.20, vignette 0.55 -> 0.35) when still on the old defaults
--   4:   realism pass - values still on the v3 defaults move to the new ones; a customised WARMTH
--        (old meaning: warm tint) keeps its look via colorTemp 5000 K. Values the user changed stay.
local SCHEMA = 6

local function near(a, b) return type(a) == "number" and abs(a - b) < 1e-6 end

local function migrate(db)
    local v = tonumber(db._v) or 1
    local D = ns.DEFAULTS
    if v < 3 then
        if near(db.scanlines, 0.40) or near(db.scanlines, 0.25) then db.scanlines = 0.20 end
        if near(db.vignette, 0.55) then db.vignette = 0.35 end
    end
    if v < 4 then
        if near(db.scanlines, 0.20) then db.scanlines = D.scanlines end
        if db.scanSize == 3 then db.scanSize = D.scanSize end
        if near(db.vignette, 0.35) then db.vignette = D.vignette end
        if near(db.glow, 0.25) then db.glow = D.glow end
        if near(db.flicker, 0.20) then db.flicker = D.flicker end
        if near(db.noise, 0.15) then db.noise = D.noise end
        if near(db.roll, 0.25) then db.roll = D.roll end
        if near(db.tint, 0.20) then
            db.tint = D.tint
        elseif type(db.tint) == "number" and db.colorTemp == nil then
            db.colorTemp = "5000"
        end
    end
    if v < 5 then
        db.corners = 0          -- user asked for square tube corners (no rounded edges)
    end
    if v < 6 then
        db.aspect = "3:2"       -- user asked for 3:2 as the default size (2026-11-29)
    end
    db.notes = nil              -- sticky notes were removed
    db._v = SCHEMA
end

-- fill missing keys from DEFAULTS and sanitize stored values against META
local function mergeSettings()
    local db = RetroCRTDB
    if type(db) ~= "table" then
        db = {}
        RetroCRTDB = db
    end
    migrate(db)
    for k, def in pairs(ns.DEFAULTS) do
        local v = db[k]
        local m = META[k]
        if v == nil then
            db[k] = def
        elseif m then
            local ok, nv = normalize(m, v, false)
            if ok then db[k] = nv else db[k] = def end
        elseif type(def) == "boolean" and type(v) ~= "boolean" then
            db[k] = toBool(v)
        end
    end
    ns.db = db
end

---------------------------------------------------------------------------------------------------
-- Frames (created at file load so later files can parent to them while loading)
---------------------------------------------------------------------------------------------------
local root = CreateFrame("Frame", "RetroCRT_Root", nil)
root:SetFrameStrata("TOOLTIP")
root:SetFrameLevel(1)
root:SetScale(1)
root:SetPoint("TOPLEFT", 0, 0)
root:SetPoint("BOTTOMRIGHT", 0, 0)
root:EnableMouse(false)
ns.root = root

local screen = CreateFrame("Frame", nil, root)
screen:SetFrameStrata("TOOLTIP")
screen:SetFrameLevel(9100)
screen:SetClipsChildren(true)
screen:EnableMouse(false)
ns.screen = screen

ns.bars = {}
for _, side in ipairs({ "left", "right", "top", "bottom" }) do
    local bar = CreateFrame("Frame", nil, root)
    bar:SetFrameStrata("TOOLTIP")
    bar:SetFrameLevel(9800)
    bar:EnableMouse(false)
    local tex = bar:CreateTexture(nil, "BACKGROUND")
    tex:SetColorTexture(0, 0, 0, 1)
    tex:SetAllPoints(bar)
    bar.tex = tex
    ns.bars[side] = bar
end

ns.power = true

---------------------------------------------------------------------------------------------------
-- Layout
---------------------------------------------------------------------------------------------------
local RATIOS = { ["4:3"] = 4 / 3, ["5:4"] = 5 / 4, ["3:2"] = 3 / 2, ["16:10"] = 16 / 10 }

ns.layout = {}            -- updated in place; other modules may keep a reference
local L = ns.layout

local function getPhysicalSize()
    local w, h
    if GetPhysicalScreenSize then
        local ok, a, b = pcall(GetPhysicalScreenSize)
        if ok then w, h = tonumber(a), tonumber(b) end
    end
    if not w or not h or w < 1 or h < 1 then
        -- fallback: derive the aspect from the UI and assume a 768-line screen
        local sw = GetScreenWidth and GetScreenWidth()
        local sh = GetScreenHeight and GetScreenHeight()
        if sw and sh and sw > 0 and sh > 0 then
            w, h = 768 * sw / sh, 768
        else
            w, h = 1024, 768
        end
    end
    return floor(w + 0.5), floor(h + 0.5)
end

-- Monitor case (db.monitor with an aspect): the tube sits inside a thin black PC monitor seen from
-- the front - room above, a slim top bezel, a sloped bezel ring that frames the picture directly
-- (no dark glass border: overscan does not apply here), a slightly deeper chin and the stand neck
-- down to the screen edge. Fractions of u (= physical height, smaller when the case would not fit
-- the width). Monitor.lua draws it; the controls / logo stay beside the case.
local MON = {
    top = 0.003, face = 0.007, bevel = 0.010, chin = 0.012, stand = 0.006,
    side = 0.008,      -- case face left / right of the bezel ring
    margin = 0.012,    -- minimum room left / right of the case
}
MON.tube = 1 - MON.top - MON.face - 2 * MON.bevel - MON.chin - MON.stand
ns.MONITOR = MON

local function computeLayout(db)
    local physW, physH = getPhysicalSize()
    local px = 768 / physH
    local ratio = RATIOS[db.aspect]
    local os = floor((tonumber(db.overscan) or 0) * physH + 0.5)
    local tubeW, tubeX, leftPx, rightPx, bottomPx, topPx
    if ratio and db.monitor then
        local u = physH
        local span = MON.tube * ratio + 2 * (MON.bevel + MON.side + MON.margin)
        if u * span > physW then u = physW / span end
        local function P(f) return floor(f * u + 0.5) end
        local y0 = floor((physH - u) / 2)
        local glassH = P(MON.tube)
        tubeW = floor(glassH * ratio + 0.5)
        tubeX = floor((physW - tubeW) / 2)
        local glassB = y0 + P(MON.stand + MON.chin + MON.bevel)
        leftPx, rightPx = tubeX, tubeX + tubeW
        bottomPx, topPx = glassB, glassB + glassH
        local bev, side = P(MON.bevel), P(MON.side)
        local m = L.mon or {}
        m.u, m.bevel = u, bev
        m.glassL, m.glassR, m.glassB, m.glassT = tubeX, tubeX + tubeW, glassB, glassB + glassH
        m.caseL, m.caseR = tubeX - bev - side, tubeX + tubeW + bev + side
        m.caseB, m.caseT = y0 + P(MON.stand), glassB + glassH + bev + P(MON.face)
        L.mon = m
    else
        L.mon = nil
        tubeW = (ratio and min(physW, floor(physH * ratio + 0.5))) or physW
        tubeX = floor((physW - tubeW) / 2)
        leftPx, rightPx = tubeX + os, tubeX + tubeW - os
        bottomPx, topPx = os, physH - os
    end
    local wPx, hPx = rightPx - leftPx, topPx - bottomPx

    L.physW, L.physH, L.px = physW, physH, px
    L.leftPx, L.rightPx, L.bottomPx, L.topPx = leftPx, rightPx, bottomPx, topPx
    L.wPx, L.hPx = wPx, hPx
    L.w, L.h = wPx * px, hPx * px
    L.screenW, L.screenH = physW * px, 768
    L.barPx, L.barW = leftPx, leftPx * px
    -- extras (not in the spec table, informational)
    L.barRightPx, L.barRightW = physW - rightPx, (physW - rightPx) * px
    L.tubeX, L.tubeW, L.overscanPx = tubeX, tubeW, os
    L.aspect = db.aspect
    -- Windows XP taskbar (Taskbar.lua): 30 px of a 768-line desktop, 1:1 with the 2004 UI above it
    L.taskbarPx = (db.enabled and db.taskbar) and floor(hPx * 30 / 768 + 0.5) or 0
end

local function positionFrames()
    local px = L.px
    local leftX, rightX = L.leftPx * px, L.rightPx * px
    local bottomY, topY = L.bottomPx * px, L.topPx * px

    screen:ClearAllPoints()
    screen:SetPoint("BOTTOMLEFT", root, "BOTTOMLEFT", leftX, bottomY)
    screen:SetSize(L.w, L.h)

    local bars = ns.bars
    local b = bars.left        -- x [0, leftPx], full height
    b:ClearAllPoints()
    b:SetPoint("TOPLEFT", root, "TOPLEFT", 0, 0)
    b:SetPoint("BOTTOMRIGHT", root, "BOTTOMLEFT", leftX, 0)
    b:SetShown(L.leftPx > 0)

    b = bars.right             -- x [rightPx, physW], full height
    b:ClearAllPoints()
    b:SetPoint("TOPLEFT", root, "TOPLEFT", rightX, 0)
    b:SetPoint("BOTTOMRIGHT", root, "BOTTOMRIGHT", 0, 0)
    b:SetShown(L.physW - L.rightPx > 0)

    b = bars.top               -- x [leftPx, rightPx], y [topPx, physH]
    b:ClearAllPoints()
    b:SetPoint("BOTTOMLEFT", root, "BOTTOMLEFT", leftX, topY)
    b:SetPoint("TOPRIGHT", root, "TOPLEFT", rightX, 0)
    b:SetShown(L.physH - L.topPx > 0)

    b = bars.bottom            -- x [leftPx, rightPx], y [0, bottomPx]
    b:ClearAllPoints()
    b:SetPoint("BOTTOMLEFT", root, "BOTTOMLEFT", leftX, 0)
    b:SetPoint("TOPRIGHT", root, "BOTTOMLEFT", rightX, bottomY)
    b:SetShown(L.bottomPx > 0)
end

---------------------------------------------------------------------------------------------------
-- WorldFrame / UIParent fitting (out of combat only; never leave a frame half-anchored)
---------------------------------------------------------------------------------------------------
local EPS = 1e-3
local applied = {}        -- applied[key] = { x1, y1, x2, y2 } while we hold the frame, nil otherwise
local warned = {}
local pendingFit = false

local function setFullScreen(frame)
    frame:ClearAllPoints()
    frame:SetPoint("TOPLEFT", 0, 0)
    frame:SetPoint("BOTTOMRIGHT", 0, 0)
end

local function anchorsMatch(frame, x1, y1, x2, y2)
    local ok, res = pcall(function()
        if frame:GetNumPoints() ~= 2 then return false end
        local tl, br = false, false
        for i = 1, 2 do
            local p, _, _, x, y = frame:GetPoint(i)
            x, y = tonumber(x) or 0, tonumber(y) or 0
            if p == "TOPLEFT" then
                tl = abs(x - x1) < EPS and abs(y - y1) < EPS
            elseif p == "BOTTOMRIGHT" then
                br = abs(x - x2) < EPS and abs(y - y2) < EPS
            end
        end
        return tl and br
    end)
    return ok and res
end

local function warnOnce(key, label, err)
    if warned[key] then return end
    warned[key] = true
    ns.Print(("could not fit %s to the tube (%s) - left it full screen."):format(label, tostring(err)))
end

local function fitFrame(frame, key, label, want, x1, y1, x2, y2)
    local st = applied[key]
    if want then
        if st and abs(st[1] - x1) < EPS and abs(st[2] - y1) < EPS and abs(st[3] - x2) < EPS
           and abs(st[4] - y2) < EPS and anchorsMatch(frame, x1, y1, x2, y2) then
            return   -- already where it should be: no ClearAllPoints churn
        end
        local ok, err = pcall(function()
            frame:ClearAllPoints()
            frame:SetPoint("TOPLEFT", x1, y1)
            frame:SetPoint("BOTTOMRIGHT", x2, y2)
        end)
        if ok then
            if st then
                st[1], st[2], st[3], st[4] = x1, y1, x2, y2
            else
                applied[key] = { x1, y1, x2, y2 }
            end
        else
            applied[key] = nil
            pcall(setFullScreen, frame)
            warnOnce(key, label, err)
        end
    elseif st then
        applied[key] = nil
        local ok, err = pcall(setFullScreen, frame)
        if not ok then warnOnce(key, label, err) end
    end
end

local function effectiveScale(frame)
    local ok, s = pcall(frame.GetEffectiveScale, frame)
    s = ok and tonumber(s) or 1
    if not s or s <= 0 then s = 1 end
    return s
end

local function applyFitting()
    local db = ns.db
    if not db then return end
    if InCombatLockdown and InCombatLockdown() then
        pendingFit = true
        return
    end
    pendingFit = false
    local on = db.enabled
    local px = L.px
    local left, top = L.leftPx, L.physH - L.topPx
    local right, bottom = L.physW - L.rightPx, L.bottomPx

    local wf = WorldFrame
    if wf then
        local want = (on and db.viewport) and true or false
        local x1, y1, x2, y2
        if want then
            local s = effectiveScale(wf)
            x1, y1 = left * px / s, -top * px / s
            x2, y2 = -right * px / s, (bottom + (L.taskbarPx or 0)) * px / s
        end
        fitFrame(wf, "world", "the 3D view", want, x1, y1, x2, y2)
    end

    -- The UI runs flush to the glass on the left, right and bottom (like a 2004 UI on a 4:3 tube: the
    -- action bar strip sits on the bottom edge, the tube's rounded corners may nick its outer corners).
    -- With the XP taskbar on, the UI and the 3D view end on top of it, like a game window above it.
    -- Only the top keeps a small margin so the minimap / clock / player frame clear the corner curve.
    local m = floor(L.hPx * (0.004 + (tonumber(db.corners) or 0) * 0.3))
    L.uiMarginPx = m
    L.uiMarginTopPx, L.uiMarginSidePx, L.uiMarginBottomPx = m, 0, L.taskbarPx or 0
    local ui = UIParent
    if ui then
        local want = (on and db.fitUI) and true or false
        local x1, y1, x2, y2
        if want then
            local s = effectiveScale(ui)
            x1, y1 = left * px / s, -(top + m) * px / s
            x2, y2 = -right * px / s, (bottom + L.uiMarginBottomPx) * px / s
        end
        fitFrame(ui, "ui", "the UI", want, x1, y1, x2, y2)
    end
end

local layoutBusy, layoutAgain = false, false

function ns:ApplyLayout()
    if layoutBusy then          -- re-entered from a LAYOUT listener: run once more afterwards
        layoutAgain = true
        return
    end
    layoutBusy = true
    local passes = 0
    repeat
        layoutAgain = false
        passes = passes + 1
        xpcall(function()
            computeLayout(ns.db or ns.DEFAULTS)
            positionFrames()
        end, reportError)
        xpcall(applyFitting, reportError)
        ns.Fire("LAYOUT", L)
    until not layoutAgain or passes >= 3
    layoutBusy = false
end

-- coalesced, deferred re-layout (one pending timer per delay)
local queued = {}
function ns:QueueLayout(delay)
    delay = tonumber(delay) or 0
    if queued[delay] then return end
    if not (C_Timer and C_Timer.After) then
        ns:ApplyLayout()
        return
    end
    queued[delay] = true
    C_Timer.After(delay, function()
        queued[delay] = nil
        ns:ApplyLayout()
    end)
end

---------------------------------------------------------------------------------------------------
-- Public setters
---------------------------------------------------------------------------------------------------
function ns:Enable(on)
    on = toBool(on)
    if ns.db then ns.db.enabled = on end
    if on then root:Show() else root:Hide() end
    ns:ApplyLayout()            -- fits (on) or restores (off) WorldFrame / UIParent
    ns.Fire("ENABLED", on)
end

function ns:Set(key, value)
    if key == "enabled" then
        if not ns.db then
            ns.Print("settings are not loaded yet.")
            return false
        end
        local on = toBool(value)
        ns:Enable(on)
        ns.Fire("SETTINGS", "enabled", on)
        return true
    end
    local m = META[key]
    if not m then
        ns.Print(("unknown setting '%s'."):format(tostring(key)))
        return false
    end
    if not ns.db then
        ns.Print("settings are not loaded yet.")
        return false
    end
    local ok, v = normalize(m, value, true)
    if not ok then
        ns.Print(("invalid value '%s' for %s."):format(tostring(value), key))
        return false
    end
    ns.db[key] = v
    if LAYOUT_KEYS[key] then ns:ApplyLayout() end
    ns.Fire("SETTINGS", key, v)
    return true
end

function ns:ApplyPreset(name)
    local p = ns.PRESETS[name] or (type(name) == "string" and ns.PRESETS[name:lower()])
    if not p then
        ns.Print(("unknown preset '%s'."):format(tostring(name)))
        return false
    end
    if not ns.db then return false end
    for k, v in pairs(p) do
        local m = META[k]
        if m then
            local ok, nv = normalize(m, v, false)
            if ok then ns.db[k] = nv end
        end
    end
    ns:ApplyLayout()
    ns.Fire("SETTINGS", nil)
    return true
end

function ns:ResetDefaults()
    local db = ns.db
    if not db then return false end
    local wasEnabled = db.enabled
    for k in pairs(db) do db[k] = nil end
    for k, v in pairs(ns.DEFAULTS) do db[k] = v end
    db._v = SCHEMA
    if db.enabled ~= wasEnabled then
        ns:Enable(db.enabled)   -- shows the root and applies the layout
    else
        ns:ApplyLayout()
    end
    ns.Fire("SETTINGS", nil)
    return true
end

function ns:SetPower(on)
    on = on and true or false
    if on == ns.power then return end
    ns.power = on
    local fx = ns.Effects
    if fx then
        local fn = on and fx.PowerOn or fx.PowerOff
        if fn then xpcall(function() fn(fx) end, reportError) end
    end
    ns.Fire("POWER", on)
end

---------------------------------------------------------------------------------------------------
-- Events
---------------------------------------------------------------------------------------------------
local events = CreateFrame("Frame")
for _, e in ipairs({ "ADDON_LOADED", "PLAYER_LOGIN", "PLAYER_ENTERING_WORLD", "DISPLAY_SIZE_CHANGED",
                     "UI_SCALE_CHANGED", "PLAYER_REGEN_ENABLED", "LOADING_SCREEN_ENABLED",
                     "LOADING_SCREEN_DISABLED" }) do
    pcall(events.RegisterEvent, events, e)
end

events:SetScript("OnEvent", function(self, event, ...)
    if event == "ADDON_LOADED" then
        if (...) ~= ADDON then return end
        self:UnregisterEvent("ADDON_LOADED")
        mergeSettings()
        if ns.db.enabled then root:Show() else root:Hide() end
        ns:ApplyLayout()
        ns:QueueLayout(0)
        if not ns.initialized then
            ns.initialized = true
            ns.Fire("INIT")
            ns.Print(("v%s loaded - |cffffd100/crt|r for the monitor menu."):format(ns.VERSION))
        end
    elseif event == "PLAYER_LOGIN" then
        ns:QueueLayout(0)
    elseif event == "PLAYER_ENTERING_WORLD" then
        local isInitialLogin, isReloadingUi = ...
        ns:QueueLayout(0)
        ns.Fire("WORLD_READY", isInitialLogin, isReloadingUi)
    elseif event == "DISPLAY_SIZE_CHANGED" or event == "UI_SCALE_CHANGED" then
        ns:QueueLayout(0)       -- after Blizzard's own handlers
        ns:QueueLayout(0.3)     -- and once more after the resize/scale has settled
    elseif event == "PLAYER_REGEN_ENABLED" then
        if pendingFit then xpcall(applyFitting, reportError) end
    elseif event == "LOADING_SCREEN_ENABLED" then
        ns.Fire("LOADING_START")
    elseif event == "LOADING_SCREEN_DISABLED" then
        ns:QueueLayout(0)
        ns.Fire("LOADING_END")
    end
end)

-- initial geometry from DEFAULTS (fitting is skipped until the db exists)
ns:ApplyLayout()
