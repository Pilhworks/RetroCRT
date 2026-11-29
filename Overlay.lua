--[[ RetroCRT - Overlay.lua
     The always-on CRT picture layers inside ns.screen: colour temperature, glow (haze + raster),
     phosphor mask, scanlines, noise, roll bar, flicker, vignette, glass glare and rounded corners;
     plus the CVar manager for the client settings that change the real rendered image
     (Gamma brightness, RenderScale/ResampleQuality "retro resolution", ffxGlow bloom).
     Contract: tools/SPEC.md ("Overlay API", "CVar manager"). ]]

local ADDON, ns = ...

local random, floor, min, max, abs = math.random, math.floor, math.min, math.max, math.abs
local type, tostring, tonumber, pairs, ipairs, pcall = type, tostring, tonumber, pairs, ipairs, pcall
local GetTime = GetTime

local Overlay = {}
ns.Overlay = Overlay

local screen = ns.screen
local MEDIA = ns.MEDIA

local TEX_SIZE     = 4096       -- scanline/raster (8 x 4096) and mask (4096 x 8) textures
local MASK_ROWS    = 8          -- mask textures repeat vertically every 8 rows (V wraps)
local NOISE_SIZE   = 256        -- noise.tga is 256 x 256, drawn at 2 physical px per texel
local NOISE_PX     = 2
local TICK         = 1 / 30     -- animation update rate
local ROLL_PERIOD  = 7          -- seconds for one top->bottom pass
local ROLL_BAND    = 0.30       -- band height as a fraction of the picture
local KICK_TIME    = 0.35       -- KickRoll: one fast pass
local KICK_BAND    = 0.45
local KICK_ALPHA   = 0.35       -- at strength 1

-- glow = faceplate halation / room light on the glass (soft centre-weighted haze) plus the faint
-- raster a real tube shows in black areas (only the beam rows light up). Both ADD, so they add
-- light instead of taking it away; in bright areas the added light saturates and disappears.
local HAZE_K       = 0.05       -- haze alpha at glow 1 (picture centre; ~45% of that in corners)
local RASTER_K     = 0.05       -- raster alpha at glow 1 (beam rows)
local NOISE_K      = 0.20
local FLICKER_K    = 0.035
local ROLL_K       = 0.07
local GLARE_K      = 0.60

-- phosphor mask files: <type>_<level>.tga, MOD, 1 texel = 1 physical pixel
local MASK_TYPE_FILES = { shadow = "shadow", slot = "slot", grille = "mask" }
local MASK_LEVELS = { low = "_lo", med = "_med", high = "_hi" }

-- colour temperature of the white point, as a MOD multiplier at full "tint" strength
-- (9300 K = the factory default of most 90s PC monitors: x=0.283 y=0.297 -> sRGB (0.81,0.88,1.00);
--  6500 K = sRGB / D65 neutral; 5000 K = warm, TV/paper white -> (1.00,0.92,0.80))
local TEMP_RGB = {
    ["9300"] = { 0.81, 0.88, 1.00 },
    ["6500"] = { 1.00, 1.00, 1.00 },
    ["5000"] = { 1.00, 0.92, 0.80 },
}

---------------------------------------------------------------------------------------------------
-- Layers
---------------------------------------------------------------------------------------------------
local texSig = {}     -- texture -> "path|wrapH|wrapV|filter" currently set (avoid reloading)
local texBlend = {}   -- texture -> blend mode (re-applied after SetTexture)

local function newLayer(parent, layer, sublevel, blend)
    local t = parent:CreateTexture(nil, layer, nil, sublevel)
    texBlend[t] = blend
    t:SetBlendMode(blend)
    t:Hide()
    return t
end

local function setTex(t, path, wrapH, wrapV, filter)
    local sig = path .. "|" .. (wrapH or "") .. "|" .. (wrapV or "") .. "|" .. (filter or "")
    if texSig[t] == sig then return end
    texSig[t] = sig
    t:SetTexture(path, wrapH, wrapV, filter)
    t:SetBlendMode(texBlend[t])
end

local function setColor(t, r, g, b)
    texSig[t] = nil
    t:SetColorTexture(r, g, b, 1)
    t:SetBlendMode(texBlend[t])
end

-- tint: colour temperature of the white point, multiplies the picture
local tint = newLayer(screen, "BACKGROUND", 0, "MOD")
tint:SetAllPoints(screen)
setColor(tint, 1, 1, 1)

-- glow 1/2: soft centre-weighted haze (lifted black level), stretched
local glow = newLayer(screen, "BACKGROUND", 1, "ADD")
glow:SetAllPoints(screen)
setTex(glow, MEDIA .. "haze.tga", "CLAMP", "CLAMP", "LINEAR")

-- glow 2/2: raster (beam rows of the scanline period), 1 texel = 1 physical pixel vertically.
-- Drawn before the mask and the scanline gaps, like real phosphor light.
local raster = newLayer(screen, "BACKGROUND", 2, "ADD")
raster:SetAllPoints(screen)

-- phosphor mask (shadow / slot / grille; strength chosen by texture; MOD ignores alpha)
local mask = newLayer(screen, "BORDER", 0, "MOD")
mask:SetAllPoints(screen)

-- scanlines
local scan = newLayer(screen, "ARTWORK", 0, "BLEND")
scan:SetAllPoints(screen)

-- noise
local noise = newLayer(screen, "OVERLAY", 0, "ADD")
noise:SetAllPoints(screen)
setTex(noise, MEDIA .. "noise.tga", "REPEAT", "REPEAT", "NEAREST")

-- flicker
local flick = newLayer(screen, "OVERLAY", 2, "BLEND")
flick:SetAllPoints(screen)
setColor(flick, 0, 0, 0)

-- vignette (tube edge darkening), stretched over the picture
local vignette = newLayer(screen, "OVERLAY", 3, "BLEND")
vignette:SetAllPoints(screen)
setTex(vignette, MEDIA .. "vignette.tga", "CLAMP", "CLAMP", "LINEAR")

-- glass glare, top-left region
local glare = newLayer(screen, "OVERLAY", 4, "ADD")
glare:SetPoint("TOPLEFT", screen, "TOPLEFT", 0, 0)
setTex(glare, MEDIA .. "glare.tga", "CLAMP", "CLAMP", "LINEAR")

-- rounded corners: TL as authored, the others mirrored by texcoords
local corners = {}
do
    local spec = {
        { "TOPLEFT",     0, 1, 0, 1 },
        { "TOPRIGHT",    1, 0, 0, 1 },
        { "BOTTOMLEFT",  0, 1, 1, 0 },
        { "BOTTOMRIGHT", 1, 0, 1, 0 },
    }
    for i, s in ipairs(spec) do
        local c = newLayer(screen, "OVERLAY", 5, "BLEND")
        c:SetPoint(s[1], screen, s[1], 0, 0)
        setTex(c, MEDIA .. "corner.tga", "CLAMP", "CLAMP", "LINEAR")
        c:SetTexCoord(s[2], s[3], s[4], s[5])
        corners[i] = c
    end
end

-- roll bar: own child frame of ns.screen (clipped by ns.screen:SetClipsChildren). It sits one
-- level *below* ns.screen so the band is drawn under the mask/scanlines/vignette/corners (it is
-- beam brightness, not a glass effect). The band is additionally clipped by texcoords, so it never
-- draws outside the picture even if clipping were unavailable.
local rollFrame = CreateFrame("Frame", nil, screen)
rollFrame:SetAllPoints(screen)
rollFrame:SetFrameStrata("TOOLTIP")
rollFrame:SetFrameLevel(max(1, screen:GetFrameLevel() - 1))
rollFrame:EnableMouse(false)
rollFrame:SetClipsChildren(true)

local rollTex = newLayer(rollFrame, "ARTWORK", 0, "ADD")
setTex(rollTex, MEDIA .. "roll.tga", "CLAMP", "CLAMP", "LINEAR")
local kickTex = newLayer(rollFrame, "ARTWORK", 1, "ADD")
setTex(kickTex, MEDIA .. "roll.tga", "CLAMP", "CLAMP", "LINEAR")

-- small driver frame for the single throttled OnUpdate (child of ns.screen, so it also stops
-- automatically whenever ns.root is hidden)
local driver = CreateFrame("Frame", nil, screen)
driver:SetSize(1, 1)
driver:SetPoint("TOPLEFT", screen, "TOPLEFT", 0, 0)
driver:EnableMouse(false)

Overlay.layers = {
    tint = tint, glow = glow, haze = glow, raster = raster, mask = mask, scanlines = scan, noise = noise, flicker = flick,
    vignette = vignette, glare = glare, corners = corners, roll = rollTex, kick = kickTex,
    rollFrame = rollFrame, driver = driver,
}

---------------------------------------------------------------------------------------------------
-- State used by the animation tick (all upvalues)
---------------------------------------------------------------------------------------------------
local picH = 0                    -- picture height in root units
local noiseUS, noiseVS = 1, 1     -- noise texcoord spans
local noiseBase, boost = 0, 0
local noiseOn = false
local flickerMax = 0
local rollAlpha, rollBandH = 0, 0
local kickStart, kickBandH = nil, 0
local running = false
local acc = 0

-- place a band texture whose top edge is `top` units below the picture top; clipped to [0, picH]
local function placeBand(t, top, bandH)
    local visTop = top > 0 and top or 0
    local bottom = top + bandH
    local visBot = bottom < picH and bottom or picH
    local hgt = visBot - visTop
    if hgt < 0.05 then
        t:Hide()
        return
    end
    t:SetPoint("TOPLEFT", rollFrame, "TOPLEFT", 0, -visTop)
    t:SetPoint("TOPRIGHT", rollFrame, "TOPRIGHT", 0, -visTop)
    t:SetHeight(hgt)
    t:SetTexCoord(0, 1, (visTop - top) / bandH, (visBot - top) / bandH)
    t:Show()
end

local function placeRoll(now)
    local phase = (now % ROLL_PERIOD) / ROLL_PERIOD
    placeBand(rollTex, -rollBandH + phase * (picH + rollBandH), rollBandH)
end

local updateDriver

local function onUpdate(_, elapsed)
    acc = acc + elapsed
    if acc < TICK then return end
    acc = acc - TICK
    if acc > TICK then acc = 0 end

    if noiseOn then
        local u = random(0, NOISE_SIZE - 1) / NOISE_SIZE    -- whole-texel jumps keep the grain crisp
        local v = random(0, NOISE_SIZE - 1) / NOISE_SIZE
        noise:SetTexCoord(u, u + noiseUS, v, v + noiseVS)
    end
    if flickerMax > 0 then
        flick:SetAlpha(random() * flickerMax)
    end
    if rollAlpha > 0 or kickStart then
        local now = GetTime()
        if rollAlpha > 0 then placeRoll(now) end
        if kickStart then
            local t = (now - kickStart) / KICK_TIME
            if t >= 1 or t < 0 then
                kickStart = nil
                kickTex:Hide()
                updateDriver()
            else
                placeBand(kickTex, -kickBandH + t * (picH + kickBandH), kickBandH)
            end
        end
    end
end

function updateDriver()
    local need = (noiseOn or flickerMax > 0 or rollAlpha > 0 or kickStart ~= nil)
                 and ns.root:IsShown() and not (ns.db and not ns.db.enabled)
    if need then
        if not running then
            running = true
            acc = TICK      -- update on the very next frame
            driver:SetScript("OnUpdate", onUpdate)
        end
    elseif running then
        running = false
        driver:SetScript("OnUpdate", nil)
    end
end

local function applyNoise()
    local a = noiseBase + boost
    if a > 1 then a = 1 end
    if a > 0 then
        noise:SetAlpha(a)
        if not noiseOn then
            noise:SetTexCoord(0, noiseUS, 0, noiseVS)
            noise:Show()
        end
        noiseOn = true
    else
        noise:Hide()
        noiseOn = false
    end
end

---------------------------------------------------------------------------------------------------
-- Refresh: rebuild every layer from ns.db + ns.layout
---------------------------------------------------------------------------------------------------
local function geometry()
    local L = ns.layout
    local wPx, hPx, px = L.wPx or 0, L.hPx or 0, L.px or 1
    picH = L.h or 0
    noiseUS = wPx / (NOISE_SIZE * NOISE_PX)
    noiseVS = hPx / (NOISE_SIZE * NOISE_PX)
    return wPx, hPx, px, L.w or 0, picH
end

function Overlay:Refresh()
    local wPx, hPx, px, w, h = geometry()
    local db = ns.db
    if not db or wPx <= 0 or hPx <= 0 then
        applyNoise()
        updateDriver()
        return
    end

    -- colour temperature: lerp(white, TEMP_RGB[colorTemp], tint)
    local a = tonumber(db.tint) or 0
    local tc = TEMP_RGB[db.colorTemp] or TEMP_RGB["9300"]
    local r, g, b = 1 + (tc[1] - 1) * a, 1 + (tc[2] - 1) * a, 1 + (tc[3] - 1) * a
    if a > 0 and (r < 0.999 or g < 0.999 or b < 0.999) then
        setColor(tint, r, g, b)
        tint:Show()
    else
        tint:Hide()
    end

    local size = tonumber(db.scanSize) or 2
    if size ~= 2 and size ~= 3 and size ~= 4 then size = 2 end
    local wrapV = hPx > TEX_SIZE and "REPEAT" or "CLAMP"

    -- glow: haze (stretched) + raster (beam rows, same period as the scanlines)
    local gl = tonumber(db.glow) or 0
    if gl > 0 then
        glow:SetAlpha(min(1, gl * HAZE_K))
        glow:Show()
        setTex(raster, MEDIA .. "raster" .. size .. ".tga", "CLAMP", wrapV, "NEAREST")
        raster:SetTexCoord(0, 1, 0, hPx / TEX_SIZE)
        raster:SetAlpha(min(1, gl * RASTER_K))
        raster:Show()
    else
        glow:Hide()
        raster:Hide()
    end

    -- phosphor mask: 1 texel = 1 physical pixel in both directions (V repeats every MASK_ROWS)
    local lvl = MASK_LEVELS[db.mask]
    if lvl then
        local file = (MASK_TYPE_FILES[db.maskType] or "shadow") .. lvl
        setTex(mask, MEDIA .. file .. ".tga", wPx > TEX_SIZE and "REPEAT" or "CLAMP", "REPEAT", "NEAREST")
        mask:SetTexCoord(0, wPx / TEX_SIZE, 0, hPx / MASK_ROWS)
        mask:Show()
    else
        mask:Hide()
    end

    -- scanline gaps: 1 texel = 1 physical pixel vertically
    a = tonumber(db.scanlines) or 0
    if a > 0 then
        setTex(scan, MEDIA .. "scan" .. size .. ".tga", "CLAMP", wrapV, "NEAREST")
        scan:SetTexCoord(0, 1, 0, hPx / TEX_SIZE)
        scan:SetAlpha(a > 1 and 1 or a)
        scan:Show()
    else
        scan:Hide()
    end

    -- noise (alpha = setting + boost)
    noiseBase = (tonumber(db.noise) or 0) * NOISE_K
    if noiseOn then noise:SetTexCoord(0, noiseUS, 0, noiseVS) end
    applyNoise()

    -- flicker
    flickerMax = (tonumber(db.flicker) or 0) * FLICKER_K
    if flickerMax > 0 then
        flick:SetAlpha(random() * flickerMax)
        flick:Show()
    else
        flick:Hide()
    end

    -- roll bar
    rollAlpha = (tonumber(db.roll) or 0) * ROLL_K
    rollBandH = h * ROLL_BAND
    kickBandH = h * KICK_BAND
    if rollAlpha > 0 then
        rollTex:SetAlpha(rollAlpha)
        placeRoll(GetTime())
    else
        rollTex:Hide()
    end

    -- vignette
    a = tonumber(db.vignette) or 0
    vignette:SetAlpha(a > 1 and 1 or a)
    vignette:SetShown(a > 0)

    -- glare (top-left region)
    a = (tonumber(db.glare) or 0) * GLARE_K
    glare:SetSize(w * 0.6, h * 0.6)
    glare:SetAlpha(a)
    glare:SetShown(a > 0)

    -- corners: radius = corners * picture height, whole physical pixels
    local cPx = floor((tonumber(db.corners) or 0) * hPx + 0.5)
    local cs = cPx * px
    for i = 1, 4 do
        local c = corners[i]
        if cPx > 0 then
            c:SetSize(cs, cs)
            c:Show()
        else
            c:Hide()
        end
    end

    updateDriver()
end

---------------------------------------------------------------------------------------------------
-- Effects hooks
---------------------------------------------------------------------------------------------------
function Overlay:SetNoiseBoost(a)
    a = tonumber(a) or 0
    if a ~= a or a < 0 then a = 0 elseif a > 1 then a = 1 end
    if a == boost then return end
    boost = a
    geometry()
    applyNoise()
    updateDriver()
end

function Overlay:KickRoll(strength)
    strength = tonumber(strength) or 1
    if strength ~= strength or strength <= 0 then return end
    if strength > 1 then strength = 1 end
    geometry()
    if picH <= 0 then return end
    kickBandH = picH * KICK_BAND
    kickStart = GetTime()
    kickTex:SetAlpha(KICK_ALPHA * strength)
    placeBand(kickTex, -kickBandH, kickBandH)   -- starts just above the picture
    updateDriver()
end

---------------------------------------------------------------------------------------------------
-- CVar manager (ns.CVars). Overlays can only darken (MOD/BLEND) or add haze (ADD) and cannot see
-- the picture, so the parts of a real tube that depend on the image go through the client's own
-- settings while RetroCRT is enabled:
--   Gamma            = the user's gamma + brightness * GAMMA_RANGE   (BRIGHTNESS; 0 = untouched)
--   RenderScale      = <lines> / picture height, never above the user's own value   (RETRO RES:
--                      the 3D world is drawn at ~768/600/480 lines like a 90s PC; the UI stays sharp)
--   ResampleQuality  = 1 (bilinear: soft like a CRT beam; FSR would sharpen)  } while RETRO RES
--   ResampleAlwaysSharpen = 0                                                 } scales down
--   ffxGlow          = 1 (the 2004 full-screen glow / bloom)              (BLOOM)
-- Every value is relative to the user's own setting ("base"), which is remembered per CVar in
-- db._cvars[name] = { base = "<user value>", set = "<value we left in effect>" } and written back
-- at PLAYER_LOGOUT (logout, quit and /reload), when the add-on is disabled and when a setting is
-- turned off - so a modified value never stays in Config.wtf. If the client crashed while our value
-- was in effect, the next session finds exactly that value and takes the remembered base instead
-- of stacking a second boost on top. If the user changes a value in the game options meanwhile,
-- that becomes the new base. Changes are made out of combat only (queued for PLAYER_REGEN_ENABLED);
-- every call is pcall'ed, and a CVar the client does not know is left alone for the session.
---------------------------------------------------------------------------------------------------
local GAMMA_RANGE  = 0.60       -- BRIGHTNESS 1.0 => user's gamma + 0.60 (0.50 => +0.30)
local GAMMA_MAX    = 2.8        -- client range [0.3 - 2.8]
local RETRO_LINES  = { ["768"] = 768, ["600"] = 600, ["480"] = 480 }
local SCALE_FLOOR  = 0.25       -- never below this, whatever GetMinRenderScale() says

local getCVar = (C_CVar and C_CVar.GetCVar) or GetCVar
local setCVar = (C_CVar and C_CVar.SetCVar) or SetCVar

local CV = { base = {}, held = {}, unsupported = {}, pending = false }
ns.CVars = CV

local function readCVar(name)
    if not getCVar then return nil end
    local ok, v = pcall(getCVar, name)
    if ok and v ~= nil and v ~= "" then return tostring(v) end
    return nil
end

local function writeCVar(name, value)
    if not setCVar then return false end
    local ok = pcall(setCVar, name, value)
    return ok
end

local function same(a, b)
    if a == nil or b == nil then return a == b end
    local x, y = tonumber(a), tonumber(b)
    if x and y then return abs(x - y) < 1e-3 end
    return tostring(a) == tostring(b)
end

local function fmt(v)
    if type(v) == "number" then
        local s = ("%.3f"):format(v):gsub("0+$", ""):gsub("%.$", "")
        return s
    end
    return tostring(v)
end

local function minRenderScale()
    local m
    if GetMinRenderScale then
        local ok, v = pcall(GetMinRenderScale)
        if ok then m = tonumber(v) end
    end
    return max(m or 0.33, SCALE_FLOOR)
end

-- render scale RETRO RES asks for (nil = leave the user's value), given the user's own value
local function retroScale(db, base)
    local lines = RETRO_LINES[db.retroRes]
    local b = tonumber(base)
    local hPx = ns.layout and tonumber(ns.layout.hPx)
    if not (lines and b and hPx and hPx > 0) then return nil end
    local s = max(lines / hPx, minRenderScale())
    s = floor(s * 1000 + 0.5) / 1000
    if s >= b - 0.005 then return nil end      -- the user already renders at (or below) that
    return s
end

-- in apply order; want(db, base, ctx) returns the value to hold, or nil to give the CVar back
local SPECS = {
    { name = "Gamma", want = function(db, base)
        local b = tonumber(base)
        local boost = (tonumber(db.brightness) or 0) * GAMMA_RANGE
        if not b or boost <= 0 then return nil end
        return min(GAMMA_MAX, b + boost)
    end },
    { name = "RenderScale", want = function(db, base, ctx)
        local s = retroScale(db, base)
        ctx.retro = s ~= nil
        return s
    end },
    { name = "ResampleQuality", want = function(db, base, ctx)
        if ctx.retro then return 1 end
    end },
    { name = "ResampleAlwaysSharpen", want = function(db, base, ctx)
        if ctx.retro then return 0 end
    end },
    { name = "ffxGlow", want = function(db)
        if db.bloom then return 1 end
    end },
}
CV.specs = SPECS

local function store(db)
    local s = db._cvars
    if type(s) ~= "table" then
        s = {}
        db._cvars = s
    end
    -- pre-realism-pass saves kept the gamma record in two plain keys
    if db._gammaSet ~= nil or db._gammaBase ~= nil then
        local b, set = tonumber(db._gammaBase), tonumber(db._gammaSet)
        if b and set and not same(b, set) and s.Gamma == nil then
            s.Gamma = { base = fmt(b), set = fmt(set) }
        end
        db._gammaBase, db._gammaSet = nil, nil
    end
    return s
end

-- the user's own value of `name` right now (cur = current value), and our record
local function resolveBase(name, cur, rec)
    local held = CV.held[name]
    if CV.base[name] == nil then
        -- first look this session: is the value we left behind last time still in effect?
        if rec and rec.base ~= nil and rec.set ~= nil and same(cur, rec.set) then
            CV.held[name] = tostring(rec.set)
            return tostring(rec.base)
        end
        CV.held[name] = nil
        return cur
    end
    if held ~= nil then
        if same(cur, held) then return CV.base[name] end
        CV.held[name] = nil          -- changed in the game options while we held it: new base
    end
    return cur
end

function CV:Apply()
    local db = ns.db
    if not db then return end
    if InCombatLockdown and InCombatLockdown() then
        self.pending = true
        return
    end
    self.pending = false
    local recs = store(db)
    local on = db.enabled and true or false
    local ctx = {}
    for _, spec in ipairs(SPECS) do
        local name = spec.name
        if not self.unsupported[name] then
            local cur = readCVar(name)
            if cur == nil then
                self.unsupported[name] = true          -- unknown on this client: never touch it
                recs[name] = nil
            else
                local rec = recs[name]
                if type(rec) ~= "table" then rec = nil end
                local base = resolveBase(name, cur, rec)
                self.base[name] = base
                local want
                if on then
                    local ok, v = pcall(spec.want, db, base, ctx)
                    if ok then want = v end
                end
                local target = (want ~= nil) and fmt(want) or base
                if not same(target, cur) then
                    writeCVar(name, target)
                    cur = readCVar(name) or cur          -- what the client actually kept
                end
                if same(cur, base) then
                    self.held[name] = nil
                    recs[name] = nil
                else
                    self.held[name] = cur
                    recs[name] = { base = base, set = cur }
                end
            end
        end
    end
end

-- give every held CVar back (logout / reload / quit). Runs even in combat: nothing here is
-- protected, and if a write fails the record stays so the next session can still restore.
function CV:RestoreAll()
    local db = ns.db
    local recs = db and store(db)
    for name, held in pairs(self.held) do
        local base = self.base[name]
        local cur = readCVar(name)
        if base ~= nil and cur ~= nil then
            if same(cur, held) then
                writeCVar(name, base)
                cur = readCVar(name)
            end
            if not same(cur, held) then              -- restored, or the user changed it: not ours
                self.held[name] = nil
                if recs then recs[name] = nil end
            end
        end
    end
    self.pending = false
end

local cvarEvents = CreateFrame("Frame")
cvarEvents:RegisterEvent("PLAYER_LOGOUT")
cvarEvents:RegisterEvent("PLAYER_REGEN_ENABLED")
cvarEvents:SetScript("OnEvent", function(_, event)
    if event == "PLAYER_LOGOUT" then
        CV:RestoreAll()
    elseif CV.pending then
        CV:Apply()
    end
end)

---------------------------------------------------------------------------------------------------
local function refreshAll() Overlay:Refresh(); CV:Apply() end
ns.RegisterCallback("INIT", refreshAll)
ns.RegisterCallback("LAYOUT", refreshAll)       -- RETRO RES depends on the picture height
ns.RegisterCallback("SETTINGS", refreshAll)
ns.RegisterCallback("ENABLED", refreshAll)
