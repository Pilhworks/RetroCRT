--[[ RetroCRT - Screensaver.lua
     Late-90s screensavers while the player is away (db.screensaver). The PC behind the tube
     "starts its screensaver": an opaque black picture over the game inside ns.screen (strata
     TOOLTIP, levels 8900-8949, under the CRT overlays at 9100+, so scanlines / mask / glow /
     vignette apply to it like to any picture). Never takes the mouse.
       starfield - white stars stream out of the centre toward the viewer, accelerating and
                   growing / brightening as they near the glass (perspective 1/z, 200 stars)
       mystify   - two bouncing four-point polygons with fading echo trails, their colours slowly
                   cycling (Line objects + a faint wide halo line; dotted fallback without
                   CreateLine). Vertex motion is analytic (a triangle wave per axis), so every
                   echo is exact and smooth at any frame rate.
       logo      - the RetroCRT logo drifts corner to corner and changes colour on every edge
                   hit; an exact corner hit sets off a small celebration (rainbow logo, sparks,
                   a glow in the corner). Near misses are nudged by at most a few % of speed.
     Shown on IDLE true (Idle.lua), gone the same frame on IDLE false (mouse / key). Hidden on
     STANDBY (power saving takes over), ENABLED false, POWER false, LOADING_START and when the
     setting goes to off; never shown while RetroCRT is disabled, powered off or in standby.
     One OnUpdate (capped at 60 fps) runs only while the screensaver is visible; every region is
     pooled and built on first use; no tables are created per frame.
     ns.Screensaver:Preview(mode, seconds) shows a mode now (ends on timeout / mouse move).
     Contract: tools/SPEC.md ("Extras"). Textures: tools/build_screensaver_assets.py (ss_*.tga). ]]

local ADDON, ns = ...

local CreateFrame, GetTime = CreateFrame, GetTime
local floor, min, max, abs, sqrt = math.floor, math.min, math.max, math.abs, math.sqrt
local sin, cos, random = math.sin, math.cos, math.random
local pcall, type, tonumber, pairs = pcall, type, tonumber, pairs
local HALF_PI, TAU = math.pi * 0.5, math.pi * 2

local MEDIA = ns.MEDIA or "Interface\\AddOns\\RetroCRT\\Media\\"

local Screensaver = {}
ns.Screensaver = Screensaver

---------------------------------------------------------------------------------------------------
-- Constants
---------------------------------------------------------------------------------------------------
local LEVEL        = 8900    -- the black picture
local LEVEL_MODE   = 8902    -- the running screensaver
local LEVEL_LOGO   = 8903    -- the logo box (child of the logo layer)
local LEVEL_PARTY  = 8906    -- corner celebration
local MIN_DT       = 1 / 60 * 0.92   -- update cap ~60 fps (a 144 Hz client updates every 3rd frame)
local MAX_DT       = 0.10    -- hitch clamp
local VGA_LINES    = 600     -- one "VGA pixel" = picture height / 600 (an 800x600 desktop)
local PREVIEW_TIME = 10
local WATCH_EVERY  = 1.0     -- seconds between ns.Idle:IsIdle() sanity checks while shown

-- starfield (z: 1 = far .. STAR_ZNEAR = at the glass; offsets are fractions of h at z = 1)
local STARS        = 200
local STAR_SPEED   = 0.32    -- depth units per second (a star flies from far to the glass in ~3 s)
local STAR_ZNEAR   = 0.03
local STAR_FOCAL   = 0.085   -- screen offset = (x / z) * STAR_FOCAL * h
local STAR_SPREAD  = 1.25    -- spawn disc radius (x, y at z = 1)
local STAR_CORE    = 0.32    -- visible core width / texture size of ss_star.tga
local STAR_MAXPX   = 4.5     -- biggest star (VGA pixels)

-- mystify
local POLYS, VERTS = 2, 4
local ECHOES       = 10      -- outlines per polygon (head + trail)
local ECHO_DT      = 0.085   -- seconds between two echoes
local FB_ECHOES    = 5       -- dotted fallback: fewer echoes over the same trail length
local FB_DOTS      = 12      -- dotted fallback: dots per edge
local M_SPEED_LO, M_SPEED_HI = 0.17, 0.36   -- vertex speed, spans per second (per axis)
local M_HUE_SPEED  = { 1 / 37, 1 / 46 }     -- colour cycles per second, per polygon
local M_THICK      = 1.25    -- line thickness (VGA pixels)
local M_GLOW       = 3.4     -- halo line thickness / line thickness
local M_GLOW_A     = 0.16    -- halo line alpha
local M_WHITE      = 0.12    -- a little white in every colour (phosphor, never pure primaries)

-- logo
local LOGO_TEXT    = "RetroCRT"
local LOGO_SUB     = "SUPER VGA"
local LOGO_FONT    = "Fonts\\FRIZQT__.TTF"
local LOGO_SUBFONT = "Fonts\\ARIALN.TTF"
local LOGO_SIZE    = 0.075   -- title font height / picture height
local LOGO_DISC_H  = 0.40    -- disc height / title font height
local LOGO_SPEED   = 0.16    -- picture heights per second, per axis
local LOGO_JITTER  = 0.06    -- +-3% speed change on each bounce (keeps the path from repeating)
local LOGO_TOL     = 0.010   -- next hits this close (fraction of h) become an exact corner ...
local LOGO_NUDGE   = 1.08    -- ... if that needs at most +8% speed on one axis
local PARTY_TIME   = 3.0
local SPARKS       = 44
local LOGO_COLORS  = {
    { 1.00, 0.28, 0.28 }, { 1.00, 0.62, 0.18 }, { 1.00, 0.95, 0.28 }, { 0.38, 1.00, 0.38 },
    { 0.28, 0.95, 1.00 }, { 0.40, 0.52, 1.00 }, { 0.80, 0.42, 1.00 }, { 1.00, 0.42, 0.80 },
    { 0.95, 0.95, 0.95 },
}

---------------------------------------------------------------------------------------------------
-- Helpers
---------------------------------------------------------------------------------------------------
local function report(err)
    if ns.ReportError then ns.ReportError(err) end
end

-- fully saturated colour for hue h (any real number, wraps)
local function hueRGB(h)
    h = (h % 1) * 6
    local i = floor(h)
    local f = h - i
    if i == 0 then return 1, f, 0
    elseif i == 1 then return 1 - f, 1, 0
    elseif i == 2 then return 0, 1, f
    elseif i == 3 then return 0, 1 - f, 1
    elseif i == 4 then return f, 0, 1
    end
    return 1, 0, 1 - f
end

-- triangle wave: any real -> [0, 1] (a point bouncing between two walls)
local function tri(u)
    u = u % 2
    if u > 1 then return 2 - u end
    return u
end

local function cursor()
    if GetCursorPosition then
        local ok, x, y = pcall(GetCursorPosition)
        if ok and type(x) == "number" and type(y) == "number" then return x, y end
    end
    return nil, nil
end

---------------------------------------------------------------------------------------------------
-- Frames: the black picture (created now, cheap) and one layer per mode (built on first use)
---------------------------------------------------------------------------------------------------
local anchor = ns.screen or ns.root

local frame = CreateFrame("Frame", nil, ns.root)
frame:SetFrameStrata("TOOLTIP")
frame:SetFrameLevel(LEVEL)
frame:SetAllPoints(anchor)
frame:SetClipsChildren(true)
frame:EnableMouse(false)
frame:Hide()

local black = frame:CreateTexture(nil, "BACKGROUND")
black:SetColorTexture(0, 0, 0, 1)
black:SetAllPoints(frame)

local function layer(level)
    local f = CreateFrame("Frame", nil, frame)
    f:SetFrameStrata("TOOLTIP")
    f:SetFrameLevel(level)
    f:SetAllPoints(frame)
    f:EnableMouse(false)
    f:Hide()
    return f
end

local function newTex(parent, file, blend, layerName, sub)
    local t = parent:CreateTexture(nil, layerName or "ARTWORK", nil, sub or 0)
    t:SetTexture(MEDIA .. file)
    t:SetBlendMode(blend)
    return t
end

-- picture size in root units, one physical pixel, one VGA pixel (re-read on start and LAYOUT)
local W, H, PX, VPX = 1024, 768, 1, 1.28

local function readDims()
    local L = ns.layout
    local w, h, px = L and L.w, L and L.h, L and L.px
    if not (w and h and w > 0 and h > 0) then
        w, h = frame:GetWidth(), frame:GetHeight()
        if not (w and h and w > 0 and h > 0) then w, h = 1024, 768 end
    end
    if not px or px <= 0 then px = 768 / 1080 end
    W, H, PX = w, h, px
    VPX = max(h / VGA_LINES, px)
end

local clock = 0              -- seconds since the screensaver started (drives every mode)

---------------------------------------------------------------------------------------------------
-- STARFIELD
---------------------------------------------------------------------------------------------------
local Star = {}
local starF
local starTex, starX, starY, starZ, starSize = {}, {}, {}, {}, {}

local function starSpawn(i, z)
    local r = sqrt(random()) * STAR_SPREAD     -- uniform over a disc: a round tunnel of stars
    local a = random() * TAU
    starX[i] = r * cos(a)
    starY[i] = r * sin(a)
    starZ[i] = z
end

function Star.Start()
    if not starF then
        starF = layer(LEVEL_MODE)
        for i = 1, STARS do
            starTex[i] = newTex(starF, "ss_star", "ADD")
        end
    end
    for i = 1, STARS do
        starSpawn(i, STAR_ZNEAR + random() * (1 - STAR_ZNEAR))   -- steady state at once
        starSize[i] = -1
    end
    return starF
end

function Star.Step(dt)
    local F = STAR_FOCAL * H
    local dz = STAR_SPEED * dt
    local unit = VPX / STAR_CORE                      -- texture size of a 1 VGA px star
    local limX = W * 0.5 + unit * 2                   -- respawn once the glow has left the picture
    local limY = H * 0.5 + unit * 2
    for i = 1, STARS do
        local z = starZ[i] - dz
        local ox, oy
        if z > STAR_ZNEAR then
            ox, oy = starX[i] / z * F, starY[i] / z * F
        end
        if not ox or ox > limX or ox < -limX or oy > limY or oy < -limY then
            starSpawn(i, 1 - random() * 0.05)
            z = starZ[i]
            ox, oy = starX[i] / z * F, starY[i] / z * F
        end
        starZ[i] = z
        -- far stars are faint 1 px points; near the glass they are big and white
        local b = (1 - z) * 1.35
        if b > 1 then b = 1 end
        b = b * b
        local fade = (z - STAR_ZNEAR) * 25            -- the last stretch of stars flying straight at you
        if fade < 1 then b = b * fade end
        local vp = 0.8 + 0.25 / z
        if vp > STAR_MAXPX then vp = STAR_MAXPX end
        local s = vp * unit
        local t = starTex[i]
        t:SetPoint("CENTER", starF, "CENTER", ox, oy)
        local old = starSize[i]
        if s > old * 1.02 or s < old * 0.98 then
            starSize[i] = s
            t:SetSize(s, s)
        end
        t:SetAlpha(b)
    end
end

---------------------------------------------------------------------------------------------------
-- MYSTIFY
---------------------------------------------------------------------------------------------------
local Myst = {}
local mystF
local useLines               -- true: Line objects; false: dotted fallback
local echoes = ECHOES
local lineCore, lineGlow, dots = {}, {}, {}
local mX0, mY0, mDX, mDY = {}, {}, {}, {}      -- per vertex: start (0..1) and speed (spans / s)
local mHue = {}
local echoA = {}                               -- alpha per echo (1 = head)
local VX, VY = {}, {}                          -- scratch: one outline

local function newLine(sub)
    local ok, l = pcall(mystF.CreateLine, mystF, nil, "ARTWORK", nil, sub)
    if not ok or type(l) ~= "table" then return nil end
    local ok2 = pcall(function()
        l:SetColorTexture(1, 1, 1, 1)
        l:SetBlendMode("ADD")
        l:SetThickness(1)
        l:SetStartPoint("BOTTOMLEFT", mystF, 0, 0)
        l:SetEndPoint("BOTTOMLEFT", mystF, 1, 1)
    end)
    if not ok2 then
        pcall(l.Hide, l)
        return nil
    end
    return l
end

local function buildMystify()
    mystF = layer(LEVEL_MODE)
    local n = POLYS * ECHOES * VERTS
    useLines = true
    for i = 1, n do
        local c = newLine(1)
        local g = c and newLine(0)
        if not g then
            if c then c:Hide() end
            useLines = false
            break
        end
        lineCore[i], lineGlow[i] = c, g
    end
    if not useLines then
        for i = 1, #lineCore do lineCore[i]:Hide(); lineGlow[i]:Hide() end
        echoes = FB_ECHOES
        for i = 1, POLYS * echoes * VERTS * FB_DOTS do
            dots[i] = newTex(mystF, "ss_star", "ADD")
        end
    end
    for e = 0, echoes - 1 do
        local k = 1 - e / echoes
        echoA[e] = 0.10 + 0.90 * k ^ 1.6
    end
end

local function mystFit()
    local th = max(PX, M_THICK * VPX)
    if useLines then
        for i = 1, #lineCore do
            lineCore[i]:SetThickness(th)
            lineGlow[i]:SetThickness(th * M_GLOW)
        end
    else
        local s = th * 1.6 / STAR_CORE
        for i = 1, #dots do dots[i]:SetSize(s, s) end
    end
end

local function setSeg(i, x1, y1, x2, y2, r, g, b, a)
    if useLines then
        local l = lineCore[i]
        l:SetStartPoint("BOTTOMLEFT", mystF, x1, y1)
        l:SetEndPoint("BOTTOMLEFT", mystF, x2, y2)
        l:SetVertexColor(r, g, b, a)
        l = lineGlow[i]
        l:SetStartPoint("BOTTOMLEFT", mystF, x1, y1)
        l:SetEndPoint("BOTTOMLEFT", mystF, x2, y2)
        l:SetVertexColor(r, g, b, a * M_GLOW_A)
    else
        local base = (i - 1) * FB_DOTS
        local dx, dy = x2 - x1, y2 - y1
        for k = 1, FB_DOTS do
            local f = (k - 0.5) / FB_DOTS
            local t = dots[base + k]
            t:SetPoint("CENTER", mystF, "BOTTOMLEFT", x1 + dx * f, y1 + dy * f)
            t:SetVertexColor(r, g, b, a)
        end
    end
end

function Myst.Start()
    if not mystF then buildMystify() end
    for k = 1, POLYS * VERTS do
        mX0[k], mY0[k] = random(), random()
        local sx = M_SPEED_LO + random() * (M_SPEED_HI - M_SPEED_LO)
        local sy = M_SPEED_LO + random() * (M_SPEED_HI - M_SPEED_LO)
        mDX[k] = (random() < 0.5) and -sx or sx
        mDY[k] = (random() < 0.5) and -sy or sy
    end
    local h0 = random()
    for p = 1, POLYS do mHue[p] = h0 + (p - 1) / POLYS end
    mystFit()
    return mystF
end

Myst.Fit = mystFit

function Myst.Step()
    local th = max(PX, M_THICK * VPX)
    local m = th * M_GLOW * 0.5 + PX                 -- keeps the halo inside the picture
    local sw, sh = W - 2 * m, H - 2 * m
    local step = ECHO_DT * ECHOES / echoes
    local idx = 0
    for p = 1, POLYS do
        local v0 = (p - 1) * VERTS
        local hs = M_HUE_SPEED[p] or M_HUE_SPEED[1]
        for e = 0, echoes - 1 do
            local t = clock - e * step
            local r, g, b = hueRGB(mHue[p] + t * hs)
            r, g, b = M_WHITE + (1 - M_WHITE) * r, M_WHITE + (1 - M_WHITE) * g, M_WHITE + (1 - M_WHITE) * b
            local a = echoA[e]
            for v = 1, VERTS do
                local k = v0 + v
                VX[v] = m + tri(mX0[k] + mDX[k] * t) * sw
                VY[v] = m + tri(mY0[k] + mDY[k] * t) * sh
            end
            for v = 1, VERTS do
                local n = (v < VERTS) and v + 1 or 1
                idx = idx + 1
                setSeg(idx, VX[v], VY[v], VX[n], VY[n], r, g, b, a)
            end
        end
    end
end

---------------------------------------------------------------------------------------------------
-- LOGO
---------------------------------------------------------------------------------------------------
local Logo = {}
local logoF, logoBox, logoTitle, logoBold, logoDisc, logoSub
local partyF, bloom
local sparkTex, spX, spY, spVX, spVY, spAge, spLife, spSize = {}, {}, {}, {}, {}, {}, {}, {}
local spR, spG, spB = {}, {}, {}
local lx, ly, lvx, lvy, lw, lh, lspeed = 0, 0, 0, 0, 1, 1, 1
local colorIdx = 1
local party, bloomAge = 0, 99

local function setFont(fs, path, size)
    local ok, res = pcall(fs.SetFont, fs, path, size, "")
    if ok and res ~= false and fs:GetFont() then return end
    if STANDARD_TEXT_FONT then
        ok, res = pcall(fs.SetFont, fs, STANDARD_TEXT_FONT, size, "")
        if ok and res ~= false and fs:GetFont() then return end
    end
    if GameFontNormalHuge then pcall(fs.SetFontObject, fs, GameFontNormalHuge) end
end

local function textWidth(fs, fallback)
    local ok, w = pcall(fs.GetStringWidth, fs)
    if ok and type(w) == "number" and w > 1 then return w end
    return fallback
end

local function logoColor(r, g, b)
    logoTitle:SetTextColor(r, g, b, 1)
    logoBold:SetTextColor(r, g, b, 1)
    logoDisc:SetVertexColor(r, g, b, 1)
end

local function nextColor()
    local n = #LOGO_COLORS
    local i = random(1, n - 1)
    if i >= colorIdx then i = i + 1 end      -- never the same colour twice in a row
    colorIdx = i
    local c = LOGO_COLORS[i]
    logoColor(c[1], c[2], c[3])
end

local function buildLogo()
    logoF = layer(LEVEL_MODE)
    logoBox = CreateFrame("Frame", nil, logoF)
    logoBox:SetFrameStrata("TOOLTIP")
    logoBox:SetFrameLevel(LEVEL_LOGO)
    logoBox:EnableMouse(false)
    logoTitle = logoBox:CreateFontString(nil, "ARTWORK")
    logoTitle:SetPoint("TOP", logoBox, "TOP", 0, 0)
    logoTitle:SetShadowOffset(0, 0)
    logoTitle:SetJustifyH("CENTER")
    logoBold = logoBox:CreateFontString(nil, "ARTWORK")      -- faux bold: same text, a hair to the right
    logoBold:SetShadowOffset(0, 0)
    logoBold:SetJustifyH("CENTER")
    logoDisc = newTex(logoBox, "ss_disc", "BLEND", "ARTWORK", 0)
    logoDisc:SetPoint("BOTTOM", logoBox, "BOTTOM", 0, 0)
    logoSub = logoBox:CreateFontString(nil, "OVERLAY")
    logoSub:SetPoint("CENTER", logoDisc, "CENTER", 0, 0)
    logoSub:SetShadowOffset(0, 0)
    logoSub:SetTextColor(0, 0, 0, 1)

    partyF = layer(LEVEL_PARTY)
    bloom = newTex(partyF, "dot", "ADD", "BACKGROUND", 0)
    bloom:Hide()
    for i = 1, SPARKS do
        local t = newTex(partyF, "ss_spark", "ADD")
        t:Hide()
        sparkTex[i] = t
    end
end

local function logoFit()
    local size = max(8, LOGO_SIZE * H)
    setFont(logoTitle, LOGO_FONT, size)
    logoTitle:SetText(LOGO_TEXT)
    setFont(logoBold, LOGO_FONT, size)
    logoBold:SetText(LOGO_TEXT)
    logoBold:SetPoint("TOP", logoBox, "TOP", max(PX, size * 0.022), 0)
    local tw = textWidth(logoTitle, size * 0.62 * #LOGO_TEXT) + max(PX, size * 0.022)
    local dw, dh = tw * 0.94, size * LOGO_DISC_H
    logoDisc:SetSize(dw, dh)
    setFont(logoSub, LOGO_SUBFONT, dh * 0.56)
    logoSub:SetText(LOGO_SUB)
    lw = max(tw, dw) + 2 * PX
    lh = size + size * 0.05 + dh
    logoBox:SetSize(lw, lh)
    lspeed = LOGO_SPEED * H
    local mx, my = max(0, W - lw), max(0, H - lh)
    if lx > mx then lx = mx end
    if ly > my then ly = my end
    logoBox:SetPoint("BOTTOMLEFT", logoF, "BOTTOMLEFT", lx, ly)
end

-- after a bounce: a little speed jitter on the bounced axis, then the corner "magnet": if the
-- next hits on both axes nearly coincide, make them coincide exactly (one axis +8% at most)
local function logoSteer(hitX, hitY)
    local lo, hi = lspeed * 0.85, lspeed * 1.15
    if hitX then
        local s = min(hi, max(lo, abs(lvx) * (1 + (random() - 0.5) * LOGO_JITTER)))
        lvx = (lvx < 0) and -s or s
    end
    if hitY then
        local s = min(hi, max(lo, abs(lvy) * (1 + (random() - 0.5) * LOGO_JITTER)))
        lvy = (lvy < 0) and -s or s
    end
    local mx, my = max(0, W - lw), max(0, H - lh)
    local tx = (lvx > 0) and (mx - lx) / lvx or lx / -lvx
    local ty = (lvy > 0) and (my - ly) / lvy or ly / -lvy
    if tx < 0.05 or ty < 0.05 then return end
    local tol = LOGO_TOL * H
    if tx <= ty then
        if (ty - tx) * abs(lvy) < tol and ty / tx <= LOGO_NUDGE then lvy = lvy * ty / tx end
    else
        if (tx - ty) * abs(lvx) < tol and tx / ty <= LOGO_NUDGE then lvx = lvx * tx / ty end
    end
end

local function celebrate(cx, cy, dirX, dirY)
    party, bloomAge = PARTY_TIME, 0
    bloom:SetPoint("CENTER", partyF, "BOTTOMLEFT", cx, cy)
    bloom:SetSize(H * 0.9, H * 0.9)
    bloom:Show()
    for i = 1, SPARKS do
        local ang = (0.04 + random() * 0.92) * HALF_PI           -- fan out into the picture
        local spd = (0.22 + random() * 0.85) * H
        spX[i], spY[i] = cx, cy
        spVX[i], spVY[i] = cos(ang) * spd * dirX, sin(ang) * spd * dirY
        spAge[i], spLife[i] = 0, 1.1 + random() * 1.1
        spSize[i] = (0.045 + random() * 0.070) * H
        local r, g, b = hueRGB(random())
        spR[i], spG[i], spB[i] = 0.35 + 0.65 * r, 0.35 + 0.65 * g, 0.35 + 0.65 * b
        local t = sparkTex[i]
        t:SetSize(spSize[i], spSize[i])
        t:SetVertexColor(spR[i], spG[i], spB[i], 1)
        t:Show()
    end
end

local function stepParty(dt)
    if party > 0 then
        party = party - dt
        if party <= 0 then
            party = 0
            local c = LOGO_COLORS[colorIdx]
            logoColor(c[1], c[2], c[3])
        else
            local r, g, b = hueRGB(clock * 1.4)
            logoColor(0.3 + 0.7 * r, 0.3 + 0.7 * g, 0.3 + 0.7 * b)
        end
    end
    if bloomAge < 1.2 then
        bloomAge = bloomAge + dt
        local k = 1 - bloomAge / 1.2
        if k > 0 then
            local r, g, b = hueRGB(clock * 1.4)
            bloom:SetVertexColor(0.6 + 0.4 * r, 0.6 + 0.4 * g, 0.6 + 0.4 * b, 1)
            bloom:SetAlpha(0.90 * k * k)
        else
            bloom:Hide()
        end
    end
    local drag = 1 - 1.6 * dt
    if drag < 0 then drag = 0 end
    local grav = 0.30 * H * dt
    for i = 1, SPARKS do
        local age = spAge[i]
        if age < spLife[i] then
            age = age + dt
            spAge[i] = age
            local t = sparkTex[i]
            local k = 1 - age / spLife[i]
            if k <= 0 then
                t:Hide()
            else
                spVX[i] = spVX[i] * drag
                spVY[i] = spVY[i] * drag - grav
                spX[i], spY[i] = spX[i] + spVX[i] * dt, spY[i] + spVY[i] * dt
                t:SetPoint("CENTER", partyF, "BOTTOMLEFT", spX[i], spY[i])
                -- twinkle while fading
                t:SetAlpha(k * (0.75 + 0.25 * sin(age * 31 + i)))
            end
        end
    end
end

function Logo.Start()
    if not logoF then buildLogo() end
    party, bloomAge = 0, 99
    bloom:Hide()
    for i = 1, SPARKS do spAge[i], spLife[i] = 0, 0; sparkTex[i]:Hide() end
    lx, ly = 0, 0
    logoFit()
    lx = random() * max(0, W - lw)
    ly = random() * max(0, H - lh)
    lvx = (random() < 0.5) and -lspeed or lspeed
    lvy = (random() < 0.5) and -lspeed or lspeed
    colorIdx = random(1, #LOGO_COLORS)
    local c = LOGO_COLORS[colorIdx]
    logoColor(c[1], c[2], c[3])
    logoSteer(false, false)
    logoBox:SetPoint("BOTTOMLEFT", logoF, "BOTTOMLEFT", lx, ly)
    partyF:Show()
    return logoF
end

function Logo.Stop()
    if partyF then partyF:Hide() end
    party, bloomAge = 0, 99
end

Logo.Fit = logoFit

function Logo.Step(dt)
    local mx, my = max(0, W - lw), max(0, H - lh)
    lx, ly = lx + lvx * dt, ly + lvy * dt
    local hitX, hitY = false, false
    if lx <= 0 then
        lx, lvx, hitX = -lx, abs(lvx), true
    elseif lx >= mx then
        lx, lvx, hitX = 2 * mx - lx, -abs(lvx), true
    end
    if ly <= 0 then
        ly, lvy, hitY = -ly, abs(lvy), true
    elseif ly >= my then
        ly, lvy, hitY = 2 * my - ly, -abs(lvy), true
    end
    if lx < 0 then lx = 0 elseif lx > mx then lx = mx end
    if ly < 0 then ly = 0 elseif ly > my then ly = my end
    if hitX or hitY then
        -- the other axis within one frame of motion of its edge: that IS a corner hit
        if hitX and not hitY then
            local slack = abs(lvy) * dt + PX
            if ly <= slack then ly, lvy, hitY = 0, abs(lvy), true
            elseif ly >= my - slack then ly, lvy, hitY = my, -abs(lvy), true end
        elseif hitY and not hitX then
            local slack = abs(lvx) * dt + PX
            if lx <= slack then lx, lvx, hitX = 0, abs(lvx), true
            elseif lx >= mx - slack then lx, lvx, hitX = mx, -abs(lvx), true end
        end
        if hitX and hitY then
            local cx = (lvx > 0) and 0 or W                  -- moving away from the corner it hit
            local cy = (lvy > 0) and 0 or H
            nextColor()
            celebrate(cx, cy, (lvx > 0) and 1 or -1, (lvy > 0) and 1 or -1)
        elseif party <= 0 then
            nextColor()
        end
        logoSteer(hitX, hitY)
    end
    logoBox:SetPoint("BOTTOMLEFT", logoF, "BOTTOMLEFT", lx, ly)
    stepParty(dt)
end

---------------------------------------------------------------------------------------------------
-- State machine
---------------------------------------------------------------------------------------------------
local MODES = { starfield = Star, mystify = Myst, logo = Logo }
local modeLayer = {}         -- mode name -> its layer frame (once built)

local current                -- running mode name, nil when hidden
local idle = false           -- last IDLE message
local loading = false
local standbyMsg = false     -- last STANDBY message (ns.standby may be set after the Fire)
local preview                -- mode name while a preview runs
local previewEnd, previewArm, pcx, pcy = 0, 0, nil, nil
local acc, watch = 0, 0

-- periodic sanity check only (the IDLE message itself is trusted: Idle.lua may update its own
-- state after firing): false when ns.Idle exists and says the player is no longer idle
local function idleConfirmed()
    local I = ns.Idle
    if I and type(I.IsIdle) == "function" then
        local ok, v = pcall(I.IsIdle, I)
        if ok and not v then return false end
    end
    return true
end

local function wanted()
    local db = ns.db
    if not db or not db.enabled or ns.power == false or ns.standby or standbyMsg or loading then return nil end
    if preview then return preview end
    if not idle then return nil end
    local m = db.screensaver
    if MODES[m] then return m end
    return nil
end

local onUpdate
local refresh

local function stop()
    frame:SetScript("OnUpdate", nil)
    frame:Hide()
    local M = MODES[current]
    current = nil
    if M and M.Stop then
        local ok, err = pcall(M.Stop)
        if not ok then report(err) end
    end
end

local function start(name)
    local M = MODES[name]
    readDims()
    clock, acc, watch = 0, 0, 0
    local ok, res = pcall(M.Start)
    if not ok then
        report(res)
        return
    end
    if res then modeLayer[name] = res end
    for n, f in pairs(modeLayer) do f:SetShown(n == name) end
    current = name
    ok, res = pcall(M.Step, 0)                  -- first picture right away (no empty black frame)
    if not ok then
        report(res)
        current = nil
        return
    end
    frame:Show()
    frame:SetScript("OnUpdate", onUpdate)
end

refresh = function()
    local m = wanted()
    if m == current then return end
    if current then stop() end
    if m then start(m) end
end

onUpdate = function(self, elapsed)
    acc = acc + (elapsed or 0)
    if acc < MIN_DT then return end
    local dt = acc
    acc = 0
    if dt > MAX_DT then dt = MAX_DT end
    clock = clock + dt
    if preview then
        local now = GetTime()
        local x, y = cursor()
        if now >= previewEnd then
            preview = nil
        elseif now < previewArm then
            pcx, pcy = x, y                      -- grace period: the click that started it
        elseif x and pcx and abs(x - pcx) + abs(y - pcy) > 4 then
            preview = nil
        end
        if not preview then refresh() return end
    else
        watch = watch + dt
        if watch >= WATCH_EVERY then             -- missed wake-up message? (Idle says not idle)
            watch = 0
            if not idleConfirmed() then
                idle = false
                refresh()
                return
            end
        end
    end
    local M = MODES[current]
    if not M then return end
    local ok, err = pcall(M.Step, dt)
    if not ok then                               -- never leave a broken black screen up
        report(err)
        preview, idle = nil, false
        stop()
    end
end

---------------------------------------------------------------------------------------------------
-- Public API
---------------------------------------------------------------------------------------------------
function Screensaver:IsShown()
    return current ~= nil
end

function Screensaver:GetMode()
    return current
end

-- show a mode now (default: the setting, or starfield when off) for `seconds` (default 10);
-- ends early on IDLE false, a mouse move, standby, power off or a loading screen
function Screensaver:Preview(mode, seconds)
    if not MODES[mode] then
        mode = ns.db and ns.db.screensaver
        if not MODES[mode] then mode = "starfield" end
    end
    local now = GetTime()
    preview = mode
    previewEnd = now + (tonumber(seconds) or PREVIEW_TIME)
    previewArm = now + 0.6
    pcx, pcy = cursor()
    if current == mode then return true end
    if current then stop() end
    refresh()
    return current == mode
end

function Screensaver:Hide()
    preview = nil
    idle = false
    refresh()
end

---------------------------------------------------------------------------------------------------
-- Messages
---------------------------------------------------------------------------------------------------
ns.RegisterCallback("IDLE", function(on)
    idle = on and true or false
    if not idle then
        preview = nil
        standbyMsg = false                       -- a wake always ends power saving
    end
    refresh()
end)

ns.RegisterCallback("STANDBY", function(on)
    standbyMsg = on and true or false
    if standbyMsg then preview = nil end
    refresh()
end)

-- switching RetroCRT / the monitor on or off is user input: forget any idle state from before
-- (Idle.lua fires IDLE true again once the player has really been away)
ns.RegisterCallback("ENABLED", function()
    idle, preview = false, nil
    refresh()
end)

ns.RegisterCallback("POWER", function()
    idle, preview = false, nil
    refresh()
end)

ns.RegisterCallback("LOADING_START", function()
    loading = true
    idle, preview = false, nil
    refresh()
end)

ns.RegisterCallback("LOADING_END", function()
    loading = false
    refresh()
end)

ns.RegisterCallback("SETTINGS", function(key)
    if key == nil or key == "screensaver" or key == "enabled" then refresh() end
end)

ns.RegisterCallback("LAYOUT", function()
    readDims()
    if not current then return end
    local M = MODES[current]
    if M.Fit then
        local ok, err = pcall(M.Fit)
        if not ok then report(err) end
    end
    local ok, err = pcall(M.Step, 0)
    if not ok then report(err) end
end)
