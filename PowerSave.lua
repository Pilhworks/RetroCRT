--[[ RetroCRT - PowerSave.lua
     Monitor power saving while the player is AFK: the 90s "NO SIGNAL / POWER SAVING MODE" moment, then
     a dark tube and a slowly pulsing amber power LED. Contract: tools/SPEC.md "Extras" (IDLE / STANDBY
     messages, frame levels 8950-8999).

     IDLE true (Idle.lua) + db.powerSave, RetroCRT enabled, monitor powered:
       wait     db.powerSaveDelay minutes (0 = at once), counted from ns.Idle:Since(). Just a timer.
       signal   the PC stops sending a picture. The tube stays lit but shows black (the CRT overlays above
                keep their glow, scanlines and noise on it), the sync slips once (a roll), the mode relay
                ticks, and after T_BOX the monitor's own OSD box floats over the black, drifting slowly
                and bouncing off the picture edges like the no-signal box of a real monitor:
                    RetroCRT > ANALOG | NO SIGNAL | CHECK SIGNAL CABLE  -> ... POWER SAVING MODE (blinks)
       standby  at T_DARK the tube goes dark: ns.Effects.Blackout(), ns.standby = true,
                ns.Fire("STANDBY", true) (OSD.lua turns the power LED into the slow amber pulse and hides
                the menu). Relay click + glass discharge crackle.
     IDLE false (wake): waiting -> the timer is dropped; signal -> the box goes, the picture comes back
       with a quick resync (Effects.Static); standby -> ns.standby = false, STANDBY false,
       ns.Effects.PowerOn() (plays "poweron").
     Power saving switched off, RetroCRT disabled (/crt off), the monitor switched off by the user, a
     loading screen: back to normal at once - but no power-on while disabled or switched off. ns.power
     (the user's power button) is never touched. A /reload simply starts over (Idle re-arms after 60 s).

     Frames: one host at level 8950 over ns.screen (clipped; above the screensaver 8900-8949, under the
     CRT overlays 9100+, like the OSD menu at 8800), the box at 8951-8952. Built on first use. Its OnUpdate
     only runs while the box is up. Sounds: Media/ps_nosync.ogg, ps_standby.ogg
     (tools/build_powersave_assets.py), through ns.PlaySound (db.sound).
]]

local ADDON, ns = ...

local PowerSave = {}
ns.PowerSave = PowerSave
ns.standby = false

local CreateFrame, GetTime = CreateFrame, GetTime
local floor, abs, random = math.floor, math.abs, math.random
local sin, cos, rad = math.sin, math.cos, math.rad
local pcall, type, tonumber, ipairs = pcall, type, tonumber, ipairs

-- the signal-lost moment, seconds from the moment the picture drops
local T_BOX   = 0.8      -- black tube first, then the monitor puts its box up
local T_SAVE  = 4.0      -- CHECK SIGNAL CABLE -> POWER SAVING MODE
local T_DARK  = 7.2      -- the tube goes dark (standby)
local BLINK   = 1.1      -- POWER SAVING MODE blink period (lit 70 % of it)
local DRIFT   = 0.025    -- box drift speed, picture heights per second
local MARGIN  = 0.04     -- the box bounces this far (picture heights) inside the picture edges
local LIGHT   = 0.06     -- light the black-but-lit tube still throws on the bezel ring (Monitor:SetLight)
local LEVEL   = 8950

-- box metrics (root units) and look: the OSD menu's (OSD.lua)
local BOX_W, BOX_H, HEAD_H = 224, 92, 18
local FS_HEAD, FS_BIG, FS_ROW, FS_SMALL = 11, 18, 11, 9
local PIXEL_FONT  = "Fonts\\ARIALN.TTF"
local PIXEL_FLAGS = "OUTLINE, MONOCHROME"
local COL = {
    bg      = { 0.015, 0.03, 0.10, 0.88 },
    border  = { 0.55, 0.88, 1.00, 1 },
    border2 = { 0.18, 0.40, 0.66, 0.85 },
    header  = { 0.07, 0.22, 0.60, 0.95 },
    white   = { 1.00, 1.00, 1.00 },
    cyan    = { 0.35, 0.90, 1.00 },
    yellow  = { 1.00, 0.86, 0.22 },
    orange  = { 1.00, 0.62, 0.20 },
    dim     = { 0.36, 0.54, 0.72 },
}

---------------------------------------------------------------------------------------------------
-- Helpers
---------------------------------------------------------------------------------------------------
local function call(fn, ...)            -- run an outside function; report, never break our state
    if type(fn) ~= "function" then return end
    local ok, err = pcall(fn, ...)
    if not ok and ns.ReportError then ns.ReportError(err) end
end

local function setLight(v)              -- picture light on the monitor's bezel ring
    local M = ns.Monitor
    if M and M.SetLight then call(M.SetLight, M, v) end
end

local badFont = {}
local function SetFontSafe(fs, path, size, flags)   -- as OSD.lua: fall back to STANDARD_TEXT_FONT
    flags = flags or ""
    if not badFont[path] then
        local ok, res = pcall(fs.SetFont, fs, path, size, flags)
        if ok and res ~= false then
            if res then return true end
            local cur = fs:GetFont()
            if cur and cur:lower() == path:lower() then return true end
        end
        badFont[path] = true
    end
    local fallback = STANDARD_TEXT_FONT or "Fonts\\FRIZQT__.TTF"
    local ok, res = pcall(fs.SetFont, fs, fallback, size, flags)
    if not ok or res == false then pcall(fs.SetFont, fs, fallback, size, "") end
    return false
end

local function NewText(parent, size)
    local fs = parent:CreateFontString(nil, "OVERLAY")
    SetFontSafe(fs, PIXEL_FONT, size, PIXEL_FLAGS)
    fs:SetJustifyH("CENTER")
    fs:SetWordWrap(false)
    fs:SetShadowOffset(0, 0)
    return fs
end

local function NewTex(parent, layer, sub)
    local t = parent:CreateTexture(nil, layer, nil, sub or 0)
    t:SetColorTexture(1, 1, 1, 1)
    return t
end

local function Paint(t, c, a) t:SetVertexColor(c[1], c[2], c[3], a or c[4] or 1) end
local function Ink(fs, c) fs:SetTextColor(c[1], c[2], c[3], 1) end

local function Outline(parent, inset, c, a)
    local e = {}
    for i = 1, 4 do
        e[i] = NewTex(parent, "BORDER", 0)
        Paint(e[i], c, a)
    end
    e[1]:SetPoint("TOPLEFT", inset, -inset);   e[1]:SetPoint("TOPRIGHT", -inset, -inset);   e[1]:SetHeight(1)
    e[2]:SetPoint("BOTTOMLEFT", inset, inset); e[2]:SetPoint("BOTTOMRIGHT", -inset, inset); e[2]:SetHeight(1)
    e[3]:SetPoint("TOPLEFT", inset, -inset);   e[3]:SetPoint("BOTTOMLEFT", inset, inset);   e[3]:SetWidth(1)
    e[4]:SetPoint("TOPRIGHT", -inset, -inset); e[4]:SetPoint("BOTTOMRIGHT", -inset, inset); e[4]:SetWidth(1)
end

-- the OSD's crisp right-pointing triangle (columns 7,5,3,1 x colW)
local function PixelArrow(owner, colW, c)
    local n = 4
    local w = colW * n
    for i = 1, n do
        local t = NewTex(owner, "OVERLAY", 0)
        Paint(t, c)
        t:SetSize(colW, (2 * (n - i + 1) - 1) * colW)
        t:SetPoint("LEFT", owner, "CENTER", -w / 2 + (i - 1) * colW, 0)
    end
end

---------------------------------------------------------------------------------------------------
-- Frames (built on first use)
---------------------------------------------------------------------------------------------------
local host, box, msg, freq

local function Build()
    if host then return true end
    local root, screen = ns.root, ns.screen
    if not (root and screen) then return false end

    -- the black (but lit) picture while there is no signal
    host = CreateFrame("Frame", nil, root)
    host:Hide()
    host:SetFrameStrata("TOOLTIP")
    host:SetFrameLevel(LEVEL)
    host:SetAllPoints(screen)
    host:SetClipsChildren(true)
    host:EnableMouse(false)
    local black = host:CreateTexture(nil, "BACKGROUND")
    black:SetColorTexture(0, 0, 0, 1)
    black:SetAllPoints(host)

    -- the monitor's own message box
    box = CreateFrame("Frame", nil, host)
    box:Hide()
    box:SetFrameStrata("TOOLTIP")
    box:SetFrameLevel(LEVEL + 1)
    box:SetSize(BOX_W, BOX_H)
    box:EnableMouse(false)

    local bg = NewTex(box, "BACKGROUND", 0)
    bg:SetAllPoints(box)
    Paint(bg, COL.bg)
    Outline(box, 0, COL.border, 1)
    Outline(box, 3, COL.border2, 0.55)

    local head = NewTex(box, "BORDER", 1)
    head:SetPoint("TOPLEFT", 1, -1)
    head:SetPoint("TOPRIGHT", -1, -1)
    head:SetHeight(HEAD_H)
    Paint(head, COL.header)
    local headLine = NewTex(box, "BORDER", 2)
    headLine:SetPoint("TOPLEFT", head, "BOTTOMLEFT", 0, 0)
    headLine:SetPoint("TOPRIGHT", head, "BOTTOMRIGHT", 0, 0)
    headLine:SetHeight(1)
    Paint(headLine, COL.border)

    local title = NewText(box, FS_HEAD)
    title:SetJustifyH("LEFT")
    title:SetPoint("LEFT", head, "LEFT", 8, 0)
    title:SetText("RetroCRT")
    Ink(title, COL.white)
    local tri = CreateFrame("Frame", nil, box)
    tri:SetFrameLevel(LEVEL + 2)
    tri:SetSize(6, 10)
    tri:SetPoint("LEFT", title, "RIGHT", 6, 0)
    PixelArrow(tri, 1.3, COL.yellow)
    local input = NewText(box, FS_HEAD)
    input:SetJustifyH("LEFT")
    input:SetPoint("LEFT", tri, "RIGHT", 5, 0)
    input:SetText("ANALOG")
    Ink(input, COL.yellow)

    local big = NewText(box, FS_BIG)
    big:SetPoint("CENTER", box, "TOP", 0, -(HEAD_H + 20))
    big:SetText("NO SIGNAL")
    Ink(big, COL.white)

    msg = NewText(box, FS_ROW)
    msg:SetPoint("CENTER", box, "TOP", 0, -(HEAD_H + 41))

    local sep = NewTex(box, "BORDER", 2)
    sep:SetHeight(1)
    sep:SetPoint("BOTTOMLEFT", box, "BOTTOMLEFT", 10, 21)
    sep:SetPoint("BOTTOMRIGHT", box, "BOTTOMRIGHT", -10, 21)
    Paint(sep, COL.dim, 0.5)

    freq = NewText(box, FS_SMALL)
    freq:SetPoint("CENTER", box, "BOTTOM", 0, 11)
    freq:SetText("fH  0.0 kHz   \194\183   fV  0.0 Hz")
    Ink(freq, COL.dim)
    return true
end

---------------------------------------------------------------------------------------------------
-- Box drift: slow straight line, bounces off the picture edges, snapped to whole physical pixels
---------------------------------------------------------------------------------------------------
local bx, by, vx, vy = 0, 0, 0, 0
local lastX, lastY

local function bounds()
    local L = ns.layout
    local w, h = (L and L.w) or 1024, (L and L.h) or 768
    local m = h * MARGIN
    local x0, x1, y0, y1 = m, w - m - BOX_W, m, h - m - BOX_H
    if x1 < x0 then x0 = (w - BOX_W) * 0.5; x1 = x0 end
    if y1 < y0 then y0 = (h - BOX_H) * 0.5; y1 = y0 end
    return x0, x1, y0, y1, h
end

local function place(force)
    local L = ns.layout
    local px = (L and L.px and L.px > 0) and L.px or 1
    local x, y = floor(bx / px + 0.5) * px, floor(by / px + 0.5) * px
    if force or x ~= lastX or y ~= lastY then
        lastX, lastY = x, y
        box:ClearAllPoints()
        box:SetPoint("BOTTOMLEFT", host, "BOTTOMLEFT", x, y)
    end
end

local function drift(dt)
    local x0, x1, y0, y1 = bounds()
    bx, by = bx + vx * dt, by + vy * dt
    if bx < x0 then bx, vx = x0, abs(vx) elseif bx > x1 then bx, vx = x1, -abs(vx) end
    if by < y0 then by, vy = y0, abs(vy) elseif by > y1 then by, vy = y1, -abs(vy) end
    place()
end

local function startDrift()
    local x0, x1, y0, y1, h = bounds()
    bx = x0 + (x1 - x0) * (0.30 + 0.40 * random())         -- somewhere around the middle,
    by = y0 + (y1 - y0) * (0.30 + 0.40 * random())
    local a = rad(25 + 40 * random())                         -- heading off on a shallow diagonal
    local v = DRIFT * h
    vx = v * cos(a) * ((random() < 0.5) and -1 or 1)
    vy = v * sin(a) * ((random() < 0.5) and -1 or 1)
    place(true)
end

---------------------------------------------------------------------------------------------------
-- State machine:  off -> wait -> signal -> standby -> (wake) off
---------------------------------------------------------------------------------------------------
local state = "off"
local gen = 0                 -- bumping it cancels pending timers
local t0, lastT = 0, 0
local phase                   -- box text: nil | "cable" | "save"

local function canRun()
    local db, fx = ns.db, ns.Effects
    return (db and db.enabled and db.powerSave and ns.power ~= false and fx and fx.Blackout and fx.PowerOn)
           and true or false
end

local function isIdle()
    local I = ns.Idle
    return (I and I.IsIdle and I:IsIdle()) and true or false
end

local function stopBox()
    if not host then return end
    host:SetScript("OnUpdate", nil)
    host:Hide()
    box:Hide()
end

-- back to normal (wake / cancelled). The picture only comes back while enabled and powered.
local function leave()
    gen = gen + 1
    local was = state
    if was == "off" then return end
    state = "off"
    stopBox()
    local db = ns.db
    local live = db and db.enabled and ns.power ~= false
    local fx = ns.Effects
    if was == "signal" then
        if live then
            setLight(1)
            if fx then call(fx.Static, 0.35, 0.5) end         -- the picture resyncs
        end
    elseif was == "standby" then
        ns.standby = false
        ns.Fire("STANDBY", false)
        if live and fx then call(fx.PowerOn) end
    end
end

local function enterStandby()
    if state ~= "signal" then return end
    if not (canRun() and isIdle()) then leave() return end
    gen = gen + 1
    state = "standby"
    call(ns.Effects.Blackout)                                 -- the tube goes dark (shutters over all)
    stopBox()
    ns.standby = true
    ns.PlaySound("ps_standby")
    ns.Fire("STANDBY", true)
end

local function setPhase(p)
    phase = p
    if p == "save" then
        msg:SetText("POWER SAVING MODE")
        Ink(msg, COL.orange)
    else
        msg:SetText("CHECK SIGNAL CABLE")
        Ink(msg, COL.cyan)
    end
    msg:Show()
end

local function onUpdate()
    local now = GetTime()
    local dt = now - lastT
    lastT = now
    if dt ~= dt or dt < 0 then dt = 0 elseif dt > 0.1 then dt = 0.1 end
    local t = now - t0
    if t >= T_DARK then enterStandby() return end
    if t < T_BOX then return end
    if not box:IsShown() then
        startDrift()
        box:Show()
    else
        drift(dt)
    end
    local p = (t >= T_SAVE) and "save" or "cable"
    if p ~= phase then setPhase(p) end
    if p == "save" then
        local lit = ((t - T_SAVE) % BLINK) < BLINK * 0.7
        if lit ~= msg:IsShown() then msg:SetShown(lit) end
    end
end

local function beginSignal()
    if not Build() then return end
    gen = gen + 1
    local my = gen
    state = "signal"
    t0 = GetTime()
    lastT, phase = t0, nil
    box:Hide()
    host:Show()
    setLight(LIGHT)
    local O = ns.Overlay
    if O and O.KickRoll then call(O.KickRoll, O, 0.6) end    -- the sync slips as the signal drops
    ns.PlaySound("ps_nosync")
    host:SetScript("OnUpdate", onUpdate)
    -- safety net: standby even if the OnUpdate never runs (host hidden by something else)
    if C_Timer and C_Timer.After then
        C_Timer.After(T_DARK + 0.5, function()
            if my == gen and state == "signal" then enterStandby() end
        end)
    end
end

-- (re)start the delay, counted from the start of the idle period
local function schedule()
    gen = gen + 1
    local my = gen
    local I = ns.Idle
    local start = (I and I.Since and I:Since()) or GetTime()
    local mins = tonumber(ns.db and ns.db.powerSaveDelay) or 10
    if mins < 0 then mins = 0 end
    local left = mins * 60 - (GetTime() - start)
    if left <= 0 then beginSignal() return end
    state = "wait"
    if C_Timer and C_Timer.After then
        C_Timer.After(left, function()
            if my ~= gen or state ~= "wait" then return end
            if canRun() and isIdle() then schedule() else leave() end   -- re-checks the time left
        end)
    end
end

-- bring the state in line with the conditions (idle, settings, enabled, power)
local function evaluate()
    if not (canRun() and isIdle()) then
        leave()
    elseif state == "off" or state == "wait" then
        schedule()
    end
end

---------------------------------------------------------------------------------------------------
-- Messages
---------------------------------------------------------------------------------------------------
ns.RegisterCallback("IDLE", function(on)
    if on then evaluate() else leave() end
end)

ns.RegisterCallback("SETTINGS", function(key)
    if key == nil or key == "powerSave" or key == "powerSaveDelay" or key == "enabled" then evaluate() end
end)

ns.RegisterCallback("ENABLED", evaluate)
ns.RegisterCallback("POWER", evaluate)
ns.RegisterCallback("LOADING_START", evaluate)    -- Idle has woken by now

ns.RegisterCallback("LAYOUT", function()
    if state == "signal" then
        setLight(LIGHT)                           -- Effects re-renders (light 1) on LAYOUT
        if box and box:IsShown() then drift(0) end
    end
end)

---------------------------------------------------------------------------------------------------
-- API (read-only)
---------------------------------------------------------------------------------------------------
-- "off" | "wait" | "signal" | "standby"
function PowerSave:GetState() return state end
