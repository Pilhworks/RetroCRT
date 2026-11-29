--[[ RetroCRT - Effects.lua
  The cinematic CRT moments. Everything lives in ns.fx (above the picture, below the black bars) and is
  driven by ONE GetTime()-based OnUpdate state machine that only runs while something is animating.

  POWER-ON  (2.30 s, sound "poweron" at t=0)
    0.00-0.35  picture black (two shutters closed)
    0.35-0.45  a small bright dot blooms in the center
    0.45-0.60  the dot stretches into a thin full-width glowing line (ease-out)
    0.60-0.85  the picture opens vertically from the line (shutters retract, ease-out) under a white
               over-bright flash (0.85), the line fades (0.60-0.80), noise boost 0.35
    0.85-1.70  flash settles exponentially to 0, degauss rainbow wobble 0.35 -> 0 (two counter-rotating
               copies, breathing scale, slight shake), noise boost 0.35 -> 0, one KickRoll
    1.70-2.30  very subtle brightness "breathing", then everything off (overlay back to normal)
  POWER-OFF (1.10 s, sound "poweroff")
    0.00-0.10  brief brighten
    0.10-0.35  picture collapses vertically into a bright line (shutters close toward the center)
    0.35-0.55  the line shrinks horizontally into a dot
    0.55-1.10  the dot lingers and fades like phosphor afterglow -> black (stays black), onDone()
  STATIC(duration, strength)  noise spike decaying over `duration`, KickRoll, a 1-2 frame black then
                              bright/sync-slip jitter, sound "static". Re-triggers merge instead of stacking.
  DEGAUSS()                   1.5 s rainbow wobble over the visible picture, sound "degauss".
  BLACKOUT()                  instantly black, no sound.

  Interrupting a power animation with the opposite one starts the new one from the current visual
  state (open fraction / line / dot / flash), so nothing pops and no flash or noise boost is left behind.
]]

local ADDON, ns = ...

local CreateFrame, GetTime = CreateFrame, GetTime
local min, max, floor, sqrt = math.min, math.max, math.floor, math.sqrt
local sin, exp, random = math.sin, math.exp, math.random
local PI = math.pi
local TAU = PI * 2
local pcall, type, tonumber = pcall, type, tonumber

local MEDIA = ns.MEDIA or "Interface\\AddOns\\RetroCRT\\Media\\"

local Effects = {}
ns.Effects = Effects

---------------------------------------------------------------------------------------------------
-- Timeline / look constants
---------------------------------------------------------------------------------------------------
-- power-on phase marks (seconds)
local ON_DOT, ON_LINE, ON_OPEN, ON_OPENED, ON_SETTLED, ON_END = 0.35, 0.45, 0.60, 0.85, 1.70, 2.30
-- power-off phase marks
local OFF_BRIGHT, OFF_LINE, OFF_DOT, OFF_END = 0.10, 0.35, 0.55, 1.10
local DEG_DUR      = 1.50
local MAX_DT       = 0.10    -- hitch clamp: a long frame advances the animation at most this much

local DOT          = 0.075   -- dot glow diameter, fraction of picture height
local BEAM_OVER    = 1.15    -- the full line overshoots the picture so its tapered ends sit off-picture
local FLASH        = 0.85    -- over-bright flash when the picture opens
local ON_NOISE     = 0.35
local ON_DEGAUSS   = 0.35
local OFF_BRIGHTEN = 0.30
local DEG_ALPHA    = 0.45

---------------------------------------------------------------------------------------------------
-- Easing helpers
---------------------------------------------------------------------------------------------------
local function clamp01(x)
    if x ~= x or x < 0 then return 0 elseif x > 1 then return 1 end
    return x
end
local function lerp(a, b, t) return a + (b - a) * t end
local function seg(t, a, b) return clamp01((t - a) / (b - a)) end   -- local progress of t in [a,b]
local function easeInQuad(t) t = clamp01(t) return t * t end
local function easeOutQuad(t) t = clamp01(t) return t * (2 - t) end
local function easeInCubic(t) t = clamp01(t) return t * t * t end
local function easeOutCubic(t) t = clamp01(t) local u = 1 - t return 1 - u * u * u end
local function easeInOutQuad(t)
    t = clamp01(t)
    if t < 0.5 then return 2 * t * t end
    local u = 2 - 2 * t
    return 1 - u * u * 0.5
end
local function easeOutBack(t)          -- slight overshoot (dot "bloom")
    t = clamp01(t)
    local u = t - 1
    return 1 + 2.2 * u * u * u + 1.2 * u * u
end
-- exponential 1 -> 0 over [0, U] that reaches exactly 0 at U (phosphor settling / afterglow)
local function decay(u, U, k)
    if u <= 0 then return 1 elseif u >= U then return 0 end
    local e = exp(-k * U)
    return (exp(-k * u) - e) / (1 - e)
end

---------------------------------------------------------------------------------------------------
-- Frames
---------------------------------------------------------------------------------------------------
local anchor = ns.screen or ns.root

local fx = CreateFrame("Frame", nil, ns.root)
ns.fx = fx
fx:SetFrameStrata("TOOLTIP")
fx:SetFrameLevel(9600)
fx:SetAllPoints(anchor)
fx:SetClipsChildren(true)
fx:EnableMouse(false)

local function subFrame(level)
    local f = CreateFrame("Frame", nil, fx)
    f:SetFrameStrata("TOOLTIP")
    f:SetFrameLevel(level)
    f:SetAllPoints(fx)
    f:EnableMouse(false)
    return f
end
local picF  = subFrame(9601)   -- light that sits on the picture: flash, degauss, tube shape, dim
local shutF = subFrame(9602)   -- the black shutters
local glowF = subFrame(9603)   -- the beam line and the dot (drawn over the black)

local function newTex(parent, layer, sub, file, blend)
    local t = parent:CreateTexture(nil, layer, nil, sub)
    if file then t:SetTexture(MEDIA .. file) else t:SetColorTexture(1, 1, 1, 1) end
    t:SetBlendMode(blend)
    t:Hide()
    return t
end

-- picture light
local flash = newTex(picF, "BACKGROUND", 0, nil, "ADD")             -- white over-bright
flash:SetAllPoints(picF)
local deg1 = newTex(picF, "BACKGROUND", 1, "degauss", "ADD")
local deg2 = newTex(picF, "BACKGROUND", 2, "degauss", "ADD")
deg1:SetVertexColor(1.00, 0.88, 0.94)
deg2:SetVertexColor(0.82, 0.94, 1.00)
deg1:SetPoint("CENTER", picF, "CENTER", 0, 0)
deg2:SetPoint("CENTER", picF, "CENTER", 0, 0)
-- while the picture is lit up, re-shape the light like the tube (vignette + black rounded corners),
-- otherwise an ADD flash would light the overlay's dark edges/corners into a flat rectangle
local vig = newTex(picF, "BORDER", 0, "vignette", "BLEND")
vig:SetAllPoints(picF)
local corners = {}
do
    local pts = { "TOPLEFT", "TOPRIGHT", "BOTTOMLEFT", "BOTTOMRIGHT" }
    local tcs = { { 0, 1, 0, 1 }, { 1, 0, 0, 1 }, { 0, 1, 1, 0 }, { 1, 0, 1, 0 } }
    for i = 1, 4 do
        local c = newTex(picF, "BORDER", 1, "corner", "BLEND")
        local tc = tcs[i]
        c:SetTexCoord(tc[1], tc[2], tc[3], tc[4])
        c:SetPoint(pts[i], picF, pts[i], 0, 0)
        corners[i] = c
    end
end
local dim = newTex(picF, "ARTWORK", 0, nil, "BLEND")                 -- black dip (static / breathing)
dim:SetColorTexture(0, 0, 0, 1)
dim:SetAllPoints(picF)

-- shutters
local shutTop = newTex(shutF, "ARTWORK", 0, nil, "BLEND")
shutTop:SetColorTexture(0, 0, 0, 1)
shutTop:SetPoint("TOPLEFT", shutF, "TOPLEFT", 0, 0)
shutTop:SetPoint("TOPRIGHT", shutF, "TOPRIGHT", 0, 0)
local shutBot = newTex(shutF, "ARTWORK", 0, nil, "BLEND")
shutBot:SetColorTexture(0, 0, 0, 1)
shutBot:SetPoint("BOTTOMLEFT", shutF, "BOTTOMLEFT", 0, 0)
shutBot:SetPoint("BOTTOMRIGHT", shutF, "BOTTOMRIGHT", 0, 0)

-- beam + dot (beam.tga: core = rows 28..35 of 64, i.e. the middle 1/8; ends taper over ~1/8 width)
local beamHalo = newTex(glowF, "ARTWORK", 0, "beam", "ADD")
beamHalo:SetPoint("CENTER", glowF, "CENTER", 0, 0)
local beamCore = newTex(glowF, "ARTWORK", 1, "beam", "ADD")
beamCore:SetTexCoord(0, 1, 0.4375, 0.5625)                            -- just the hot core rows
beamCore:SetPoint("CENTER", glowF, "CENTER", 0, 0)
local dotGlow = newTex(glowF, "ARTWORK", 2, "dot", "ADD")
dotGlow:SetPoint("CENTER", glowF, "CENTER", 0, 0)
local dotCore = newTex(glowF, "ARTWORK", 3, "dot", "ADD")
dotCore:SetPoint("CENTER", glowF, "CENTER", 0, 0)

-- mouse blocker: only shown while the monitor is dark
local blocker = CreateFrame("Frame", nil, fx)
blocker:SetFrameStrata("TOOLTIP")
blocker:SetFrameLevel(9604)
blocker:SetAllPoints(fx)
blocker:EnableMouse(true)
blocker:EnableMouseWheel(true)
blocker:SetScript("OnMouseWheel", function() end)
blocker:Hide()

---------------------------------------------------------------------------------------------------
-- Helpers
---------------------------------------------------------------------------------------------------
local function dims()   -- picture size in root units + one physical pixel; re-read every tick
    local L = ns.layout
    local w, h, px, hPx
    if L and L.w and L.h and L.w > 0 and L.h > 0 then
        w, h, px, hPx = L.w, L.h, L.px, L.hPx
    else
        w, h = fx:GetWidth() or 0, fx:GetHeight() or 0
        if w <= 0 or h <= 0 then w, h = 1024, 768 end
    end
    if not px or px <= 0 then
        local ph
        if GetPhysicalScreenSize then
            local _, b = GetPhysicalScreenSize()
            ph = tonumber(b)
        end
        px = 768 / ((ph and ph > 0) and ph or 768)
    end
    if not hPx or hPx <= 0 then hPx = h / px end
    return w, h, px, hPx
end

-- width of the "dot" as a fraction of the full beam width (where the line ends / begins)
local function dotWidth(w, h)
    return (DOT * 0.55 * h) / (w * BEAM_OVER)
end

local function playSound(name)
    if ns.PlaySound then ns.PlaySound(name) end
end

local function kickRoll(strength)
    local O = ns.Overlay
    if O and O.KickRoll then O:KickRoll(strength) end
end

local lastBoost = 0
local function setBoost(b, force)
    if not b or b ~= b or b < 0.002 then b = 0 elseif b > 1 then b = 1 end
    if force or (b ~= lastBoost and (b == 0 or b - lastBoost > 0.002 or lastBoost - b > 0.002)) then
        lastBoost = b
        local O = ns.Overlay
        if O and O.SetNoiseBoost then O:SetNoiseBoost(b) end
    end
end

local blocked = false
local function setBlocker(on, force)
    on = on and true or false
    if force or on ~= blocked then
        blocked = on
        if on then blocker:Show() else blocker:Hide() end
    end
end

-- accept both ns.Effects:Fn(a, b) and ns.Effects.Fn(a, b)
local function args(first, ...)
    if first == Effects then return ... end
    return first, ...
end

---------------------------------------------------------------------------------------------------
-- State
---------------------------------------------------------------------------------------------------
local isOff = false        -- resting state when no power animation runs: true = dark
local main                 -- power animation track { kind="on"|"off", t, dur, skip, f, fn }
local stat                 -- static track
local dgs                  -- degauss track
local pendingDone = {}     -- PowerOff onDone callbacks
local cur = {}             -- the visual state composed for the current frame
local lastJitter, lastKick, lastStaticSound = -100, -100, -100

local function base(s)
    s.open  = isOff and 0 or 1         -- 0 = shutters closed, 1 = picture fully open
    s.block = isOff
    s.flash, s.dim, s.band, s.boost = 0, 0, 0, 0
    s.beamA, s.beamWf, s.beamGrow = 0, 1, 0
    s.dotA, s.dotS, s.dotR, s.dotG, s.dotB = 0, DOT, 1, 1, 1
    s.degA, s.degRot, s.degS1, s.degS2, s.degDX, s.degDY = 0, 0, 1, 1, 0, 0
end
base(cur)

---------------------------------------------------------------------------------------------------
-- Rendering: turn a visual state into texture sizes/alphas (uses the live layout)
---------------------------------------------------------------------------------------------------
local function render(s)
    local w, h, px, hPx = dims()

    -- over-bright flash and black dip
    local fl = s.flash
    if fl > 0.002 then flash:SetAlpha(min(fl, 1)); flash:Show() else flash:Hide() end
    if s.dim > 0.002 then dim:SetAlpha(min(s.dim, 1)); dim:Show() else dim:Hide() end

    -- degauss: two counter-rotating copies, big enough that rotation never exposes an edge
    local dA = s.degA
    if dA > 0.003 then
        local side = sqrt(w * w + h * h) * 1.12
        local s1, s2 = side * s.degS1, side * s.degS2
        deg1:SetSize(s1, s1)
        deg1:SetPoint("CENTER", picF, "CENTER", s.degDX * h, s.degDY * h)
        deg1:SetRotation(s.degRot)
        deg1:SetAlpha(min(dA, 1))
        deg1:Show()
        deg2:SetSize(s2, s2)
        deg2:SetPoint("CENTER", picF, "CENTER", -s.degDX * h * 0.8, s.degDY * h * 0.6)
        deg2:SetRotation(2.1 - s.degRot * 1.35)
        deg2:SetAlpha(min(dA * 0.7, 1))
        deg2:Show()
    else
        deg1:Hide()
        deg2:Hide()
    end

    -- tube shape over the lit picture
    local lit = min(1, fl * 1.2 + dA * 0.8)
    local db = ns.db
    if lit > 0.01 then
        local v = (db and tonumber(db.vignette)) or 0.55
        if v > 0 then vig:SetAlpha(min(1, v * lit)); vig:Show() else vig:Hide() end
        local cs = ((db and tonumber(db.corners)) or 0.04) * h
        for i = 1, 4 do
            local c = corners[i]
            if cs >= px then c:SetSize(cs, cs); c:Show() else c:Hide() end
        end
    else
        vig:Hide()
        for i = 1, 4 do corners[i]:Hide() end
    end

    -- shutters (+ optional sync-slip band at the top)
    local open = s.open
    local sh
    if open <= 0.001 then
        sh = h * 0.5 + px                   -- overlap by a pixel: no seam in the middle
    elseif open >= 0.999 then
        sh = 0
    else
        sh = (1 - open) * h * 0.5
    end
    if sh < px * 0.5 then sh = 0 end
    local top = max(sh, s.band * h)
    if top > 0 then shutTop:SetHeight(top); shutTop:Show() else shutTop:Hide() end
    if sh > 0 then shutBot:SetHeight(sh); shutBot:Show() else shutBot:Hide() end

    -- the line: a 2..4 physical px hot core plus a soft halo
    local bA = s.beamA
    if bA > 0.003 then
        local bw = max(s.beamWf * w * BEAM_OVER, px * 2)
        local corePx = floor(hPx * 0.0028 + 0.5)
        if corePx < 2 then corePx = 2 elseif corePx > 4 then corePx = 4 end
        local core = corePx * px
        local halo = core * 9 + s.beamGrow * h
        local cap = bw * 0.5 + core * 2     -- a short line keeps a compact glow
        if halo > cap then halo = cap end
        beamHalo:SetSize(bw, halo)
        beamHalo:SetAlpha(min(bA * 0.9, 1))
        beamHalo:Show()
        beamCore:SetSize(bw, core)
        beamCore:SetAlpha(min(bA, 1))
        beamCore:Show()
    else
        beamHalo:Hide()
        beamCore:Hide()
    end

    -- the dot
    local oA = s.dotA
    if oA > 0.003 then
        local d = max(s.dotS * h, px * 3)
        dotGlow:SetSize(d, d)
        dotGlow:SetVertexColor(s.dotR, s.dotG, s.dotB)
        dotGlow:SetAlpha(min(oA, 1))
        dotGlow:Show()
        local c = d * 0.30
        dotCore:SetSize(c, c)
        dotCore:SetAlpha(min(oA * 1.15, 1))
        dotCore:Show()
    else
        dotGlow:Hide()
        dotCore:Hide()
    end

    setBlocker(s.block)
    setBoost(s.boost)

    -- the monitor bezel catches the picture's light: dark when the tube is dark, flares with the flash
    local G = ns.Monitor
    if G and G.SetLight then
        local d = s.dim < 1 and s.dim or 1
        G:SetLight(open * (1 - d) + fl * 0.9 + bA * 0.30 + oA * 0.15)
    end
end

---------------------------------------------------------------------------------------------------
-- Track: POWER-ON
---------------------------------------------------------------------------------------------------
local function computeOn(a, t, s, w, h)
    local F = a.f
    s.open, s.block = 0, true

    -- dot: blooms 0.35-0.45, is absorbed into the line 0.45-0.60
    if t >= ON_DOT and t < ON_OPEN then
        local peakA, size
        if F.dotGrow then
            local e = seg(t, ON_DOT, ON_LINE)
            peakA = lerp(F.dotA0, 1, easeOutCubic(e))
            size = lerp(F.dotS0, DOT, easeOutBack(e))
        else
            peakA, size = F.dotA0, F.dotS0
        end
        local g = seg(t, ON_LINE, ON_OPEN)
        s.dotA = peakA * (1 - easeOutQuad(g))
        s.dotS = size * (1 - 0.35 * g)
    end

    -- line: stretches 0.45-0.60 (ease-out), fades while the picture opens 0.60-0.80
    if t >= ON_LINE and t < 0.80 then
        if t < ON_OPEN then
            s.beamWf = lerp(F.beamWf0 or dotWidth(w, h), 1, easeOutCubic(seg(t, ON_LINE, ON_OPEN)))
            s.beamA = lerp(F.beamA0, 1, easeOutQuad(seg(t, ON_LINE, ON_LINE + 0.04)))
        else
            s.beamWf = 1
            s.beamA = F.beamPeak * (1 - easeOutQuad(seg(t, ON_OPEN, 0.80)))
        end
    end

    -- picture opens from the line 0.60-0.85
    if t >= ON_OPEN then
        s.open = lerp(F.open, 1, easeOutCubic(seg(t, ON_OPEN, ON_OPENED)))
        s.block = s.open < 0.5
        s.beamGrow = s.open * 0.20
    end

    -- brightness: flash while opening, phosphor settling, then a tiny "breathing"
    if t >= ON_OPEN and t < ON_OPENED then
        s.flash = lerp(F.flash, FLASH, seg(t, ON_OPEN, ON_OPEN + 0.05))
    elseif t >= ON_OPENED and t < ON_SETTLED then
        s.flash = FLASH * decay(t - ON_OPENED, ON_SETTLED - ON_OPENED, 4.0)
    elseif t >= ON_SETTLED then
        local u = seg(t, ON_SETTLED, ON_END)
        local b = 0.045 * sin(3 * PI * u) * (1 - u) ^ 1.3
        if b > 0 then s.flash = b else s.dim = -b end
    end

    -- degauss wobble 0.85-1.70
    if t >= ON_OPENED and t < ON_SETTLED then
        local u = t - ON_OPENED
        local env = easeOutQuad(seg(t, ON_OPENED, ON_OPENED + 0.08))
                  * (1 - easeInOutQuad(seg(t, ON_OPENED + 0.05, ON_SETTLED)))
        s.degA = ON_DEGAUSS * env * (0.86 + 0.14 * sin(TAU * 7 * u))
        s.degRot = 0.3 + u * 0.9
        local br = sin(TAU * 2.4 * u) * env
        s.degS1 = 1 + 0.05 * br
        s.degS2 = 1 - 0.05 * br
        s.degDX = 0.006 * sin(TAU * 11 * u) * env
        s.degDY = 0.005 * sin(TAU * 8 * u + 1.3) * env
    end

    -- static noise while the tube warms up
    if t >= ON_OPEN and t < ON_OPENED then
        s.boost = ON_NOISE
    elseif t >= ON_OPENED and t < ON_SETTLED then
        local k = 1 - seg(t, ON_OPENED, ON_SETTLED)
        s.boost = ON_NOISE * k * k
    end

    if t >= ON_OPENED and not a.kicked then
        a.kicked = true
        kickRoll(1)
    end
end

---------------------------------------------------------------------------------------------------
-- Track: POWER-OFF
---------------------------------------------------------------------------------------------------
local function computeOff(a, t, s, w, h)
    local F = a.f
    s.open, s.block = 0, true

    -- leftovers of an interrupted power-on (degauss swirl) fade out quickly
    if F.degA > 0.003 then
        local k = 1 - seg(t - a.skip, 0, 0.15)
        if k > 0 then
            s.degA = F.degA * k
            s.degRot = F.degRot + (t - a.skip) * 0.9
            s.degS1, s.degS2 = F.degS1, F.degS2
        end
    end

    -- 0-0.10 brighten, 0.10-0.35 collapse into a line
    if t < OFF_LINE then
        if t < OFF_BRIGHT then
            s.open = F.open
            s.flash = lerp(F.flash, F.bright, easeOutQuad(seg(t, 0, OFF_BRIGHT)))
        else
            local g = seg(t, OFF_BRIGHT, OFF_LINE)
            s.open = F.open * (1 - easeInCubic(g))
            s.flash = lerp(F.bright, 0.75, g)
            s.beamWf = 1
            s.beamA = easeInQuad(seg(t, 0.16, 0.33))
            s.beamGrow = s.open * 0.20
        end
        s.boost = F.boostHi * (1 - seg(t, 0, OFF_LINE))
    end

    -- 0.35-0.55 the line shrinks into a dot
    if t >= OFF_LINE and t < 0.57 then
        s.beamWf = lerp(F.beamWf0, dotWidth(w, h), easeInQuad(seg(t, OFF_LINE, OFF_DOT)))
        s.beamA = F.beamA0 * (1 - easeInQuad(seg(t, 0.47, 0.57)))
    end

    -- dot appears 0.40-0.55, then afterglow 0.55-1.10
    if t >= OFF_LINE then
        if t < OFF_DOT then
            local rise = easeInQuad(seg(t, 0.40, OFF_DOT)) * F.glowPeak
            local old = F.dotA0 * (1 - seg(t, OFF_LINE, 0.42))
            s.dotA = max(rise, old)
            s.dotS = lerp(F.dotS0, F.glowS, seg(t, OFF_LINE, OFF_DOT))
        else
            local g = seg(t, OFF_DOT, OFF_END)
            s.dotA = F.glowPeak * decay(t - OFF_DOT, OFF_END - OFF_DOT, 4.5)
            s.dotS = F.glowS * (1 - 0.40 * g)
            s.dotR, s.dotG, s.dotB = 1 - 0.30 * g, 1 - 0.16 * g, 1
        end
    end
end

---------------------------------------------------------------------------------------------------
-- Track: STATIC (resync)
---------------------------------------------------------------------------------------------------
local function computeStatic(st, t, s)
    local k = 1 - clamp01(t / st.dur)
    s.boost = max(s.boost, st.s * 0.8 * k * k)
    if st.jit == 1 then                       -- near-black frame(s)
        s.dim = s.dim + 0.55 + 0.35 * st.s
    elseif st.jit == 2 then                   -- bright frame(s) with a vertical sync slip
        s.flash = s.flash + 0.05 + 0.22 * st.s
        s.band = max(s.band, st.bandH)
    elseif k > 0.4 then                       -- a bit of residual flicker while it settles
        s.dim = s.dim + random() * 0.10 * st.s * (k - 0.4)
    end
end

-- advances the black/bright jitter by one rendered frame (frame-count based, 1-2 frames each)
local function stepJitter(st, dt)
    if st.jit == 0 then return end
    if not st.jframes then
        st.jframes = (dt > 0.022) and 1 or 2
    end
    st.jn = st.jn + 1
    if st.jn >= st.jframes then
        st.jn = 0
        st.jit = (st.jit == 1) and 2 or 0
    end
end

---------------------------------------------------------------------------------------------------
-- Track: DEGAUSS
---------------------------------------------------------------------------------------------------
local function computeDegauss(d, t, s)
    local attack = easeOutQuad(seg(t, 0, 0.12))
    local env = attack * decay(t - 0.12, DEG_DUR - 0.12, 2.2)
    s.degA = max(s.degA, DEG_ALPHA * env * (0.84 + 0.16 * sin(TAU * 8.5 * t)))
    s.degRot = 0.4 + t * 1.2
    local br = sin(TAU * 2.1 * t) * env
    s.degS1 = 1 + 0.06 * br
    s.degS2 = 1 - 0.06 * br
    s.degDX = 0.010 * sin(TAU * 12.5 * t) * env
    s.degDY = 0.008 * sin(TAU * 9.5 * t + 1.3) * env
    s.flash = s.flash + 0.12 * attack * (1 - seg(t, 0.04, 0.30))   -- the "thunk"
    s.boost = max(s.boost, 0.10 * env)
end

---------------------------------------------------------------------------------------------------
-- The state machine
---------------------------------------------------------------------------------------------------
local function compose()
    base(cur)
    local w, h = dims()
    if main then main.fn(main, main.t, cur, w, h) end
    if stat then computeStatic(stat, stat.t, cur) end
    if dgs then computeDegauss(dgs, dgs.t, cur) end
    render(cur)
end

local function flushDone()
    if #pendingDone == 0 then return end
    local list = pendingDone
    pendingDone = {}
    for i = 1, #list do
        local ok, err = pcall(list[i])
        if not ok then
            local handler = geterrorhandler and geterrorhandler()
            if handler then pcall(handler, err) end
        end
    end
end

local running, lastTime = false, 0

local function stopLoop()
    if running then
        running = false
        fx:SetScript("OnUpdate", nil)
    end
end

local function tick(dt)
    local finishedOff = false
    if main then
        main.t = main.t + dt
        if main.t >= main.dur then
            isOff = (main.kind == "off")
            finishedOff = isOff
            main = nil
        end
    end
    if stat then
        stat.t = stat.t + dt
        if stat.t >= stat.dur then stat = nil end
    end
    if dgs then
        dgs.t = dgs.t + dt
        if dgs.t >= dgs.dur then dgs = nil end
    end
    compose()
    if stat then stepJitter(stat, dt) end
    if not (main or stat or dgs) then
        stopLoop()
        setBoost(0, true)     -- leave the overlay exactly as normal
    end
    if finishedOff then flushDone() end
end

local function onUpdate()
    local now = GetTime()
    local dt = now - lastTime
    lastTime = now
    if dt ~= dt or dt < 0 then dt = 0 elseif dt > MAX_DT then dt = MAX_DT end
    tick(dt)
end

local function startLoop()
    if not running then
        running = true
        lastTime = GetTime()
        fx:SetScript("OnUpdate", onUpdate)
    end
end

local function cancelAll()
    main, stat, dgs = nil, nil, nil
    stopLoop()
end

-- can we actually animate? (the OnUpdate only runs while ns.fx is visible)
local function canAnimate()
    local db = ns.db
    if db and db.enabled == false then return false end
    return fx:IsVisible() and true or false
end

local function setInstant(off)
    cancelAll()
    isOff = off
    compose()
    setBoost(0, true)
end

---------------------------------------------------------------------------------------------------
-- Public API
---------------------------------------------------------------------------------------------------
function Effects.PowerOn(...)
    local instant = args(...)
    if instant or not canAnimate() then
        pendingDone = {}                     -- an interrupted power-off never completes
        setInstant(false)
        return
    end
    if main and main.kind == "on" then return end

    local w, h = dims()
    local c = cur
    local skip = 0
    local F = { open = 0, flash = FLASH, dotGrow = true, dotA0 = 0, dotS0 = DOT * 0.15,
                beamA0 = 0, beamWf0 = nil, beamPeak = 1 }
    if main and main.kind == "off" then      -- reverse from wherever the power-off is
        if c.open > 0.01 then
            skip = ON_OPEN
            F.open, F.flash, F.beamPeak = c.open, c.flash, c.beamA
        elseif c.beamA > 0.02 then
            skip = ON_LINE
            F.beamA0, F.beamWf0 = c.beamA, max(c.beamWf, dotWidth(w, h))
            F.dotGrow, F.dotA0, F.dotS0 = false, c.dotA, c.dotS
        elseif c.dotA > 0.02 then
            skip = ON_DOT
            F.dotA0, F.dotS0 = c.dotA, c.dotS
        end
    end
    pendingDone = {}
    cancelAll()
    main = { kind = "on", fn = computeOn, t = skip, skip = skip, dur = ON_END, f = F }
    isOff = false
    playSound("poweron")
    compose()                                -- t=skip state right away (black for a fresh start)
    startLoop()
end

function Effects.PowerOff(...)
    local instant, onDone = args(...)
    if type(onDone) == "function" then pendingDone[#pendingDone + 1] = onDone end
    if instant or not canAnimate() then
        setInstant(true)
        flushDone()
        return
    end
    if main and main.kind == "off" then return end          -- already going down; onDone queued
    if not main and isOff then flushDone() return end       -- already dark

    local c = cur
    local skip = 0
    local F = { open = 1, flash = 0, bright = OFF_BRIGHTEN, boostHi = 0.20,
                beamA0 = 1, beamWf0 = 1, dotA0 = 0, dotS0 = DOT * 0.85, glowPeak = 1, glowS = DOT * 0.85,
                degA = c.degA, degRot = c.degRot, degS1 = c.degS1, degS2 = c.degS2 }
    if c.open > 0.01 then
        F.open, F.flash = c.open, c.flash
        F.bright = max(c.flash, OFF_BRIGHTEN)
        F.boostHi = max(c.boost, 0.20)
    elseif c.beamA > 0.02 then
        skip = OFF_LINE
        F.beamA0, F.beamWf0 = c.beamA, c.beamWf
        F.dotA0, F.dotS0 = c.dotA, (c.dotA > 0.003) and c.dotS or DOT * 0.85
    elseif c.dotA > 0.02 then
        skip = OFF_DOT
        F.beamA0, F.glowPeak, F.glowS = 0, c.dotA, c.dotS
    else
        -- nothing lit yet (power-on still in its black phase): the screen simply stays dark
        playSound("poweroff")
        setInstant(true)
        flushDone()
        return
    end
    cancelAll()
    main = { kind = "off", fn = computeOff, t = skip, skip = skip, dur = OFF_END, f = F }
    playSound("poweroff")
    compose()
    startLoop()
end

function Effects.Blackout()
    setInstant(true)
    flushDone()                              -- a pending power-off has reached its end state
end

function Effects.Static(...)
    local duration, strength = args(...)
    duration = tonumber(duration) or 0.45
    strength = tonumber(strength) or 0.6
    if duration ~= duration or duration < 0.1 then duration = 0.1 elseif duration > 3 then duration = 3 end
    strength = clamp01(strength)
    if strength <= 0 or isOff or main or ns.power == false or not canAnimate() then return end

    local now = GetTime()
    if stat then                             -- merge: keep the louder envelope, never add up
        local k = 1 - clamp01(stat.t / stat.dur)
        local remain = stat.dur - stat.t
        stat.s = max(stat.s * k * k, strength)
        stat.dur = max(duration, remain)
        stat.t = 0
    else
        stat = { t = 0, dur = duration, s = strength, jit = 0, jn = 0 }
    end
    if now - lastJitter > 0.25 then
        lastJitter = now
        stat.jit, stat.jn, stat.jframes = 1, 0, nil
        stat.bandH = (0.01 + random() * 0.03) * strength
    end
    if now - lastKick > 0.5 then
        lastKick = now
        kickRoll(0.5 + 0.5 * strength)
    end
    if now - lastStaticSound > 0.3 then
        lastStaticSound = now
        playSound("static")
    end
    startLoop()
end

function Effects.Degauss()
    if isOff or main or ns.power == false or not canAnimate() then return end
    if dgs then return end                   -- the coil is still hot: ignore re-triggers
    dgs = { t = 0, dur = DEG_DUR }
    playSound("degauss")
    startLoop()
end

function Effects.IsBusy()
    return (main or stat or dgs) and true or false
end

---------------------------------------------------------------------------------------------------
-- Login flow and messages
---------------------------------------------------------------------------------------------------
local loginGen, loginState, loginStart = 0, nil, 0   -- loginState: nil | "wait" | "delay"
local loading = false

local function loginPowerOn(gen)
    if gen ~= loginGen then return end
    loginState = nil
    local db = ns.db
    if not db or not db.enabled or ns.power == false then return end
    if isOff and not main then Effects.PowerOn() end    -- still in the login blackout
end

local function loginRelease(gen)
    if gen ~= loginGen or loginState ~= "wait" then return end
    loginState = "delay"
    C_Timer.After(0.3, function() loginPowerOn(gen) end)
end

local function loginFallback(gen)
    if gen ~= loginGen or loginState ~= "wait" then return end
    if loading and GetTime() - loginStart < 10 then        -- a loading screen is still up: wait a bit
        C_Timer.After(0.5, function() loginFallback(gen) end)
        return
    end
    loginRelease(gen)
end

local function cancelLogin()
    loginGen = loginGen + 1
    loginState = nil
end

ns.RegisterCallback("INIT", function()
    if ns.power == false and not isOff and not main then Effects.Blackout() else render(cur) end
end)

ns.RegisterCallback("LAYOUT", function()
    render(cur)
end)

ns.RegisterCallback("WORLD_READY", function(isInitialLogin, isReloadingUi)
    if not (isInitialLogin or isReloadingUi) then return end
    local db = ns.db
    if not (db and db.enabled and db.powerOnFx) or ns.power == false then return end
    cancelLogin()
    local gen = loginGen
    loginState, loginStart = "wait", GetTime()
    Effects.Blackout()
    C_Timer.After(2.5, function() loginFallback(gen) end)
end)

ns.RegisterCallback("LOADING_START", function()
    loading = true
end)

ns.RegisterCallback("LOADING_END", function()
    loading = false
    if loginState == "wait" then loginRelease(loginGen) return end
    if loginState == "delay" then return end            -- the power-on is about to start
    local db = ns.db
    if not db or not db.enabled then return end
    if ns.power == false then                            -- monitor is off: keep it black
        if not isOff and not (main and main.kind == "off") then Effects.Blackout() end
        return
    end
    if db.zoneFx and not isOff and not main then Effects.Static(0.45, 0.6) end
end)

ns.RegisterCallback("ENABLED", function(on)
    if on then
        if ns.power == false and not isOff then Effects.Blackout() end
        return
    end
    cancelLogin()
    pendingDone = {}
    setInstant(false)                         -- all effect layers hidden, boost 0
    setBlocker(false, true)
end)
