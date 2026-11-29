--[[ RetroCRT - Monitor.lua
     The tube inside a black late-90s PC monitor, seen from the front (db.monitor + an aspect; the
     geometry is ns.layout.mon from Core.lua). Everything is drawn on / above Core's black bars,
     back to front:
       room   - dark wall behind the monitor (mon_room, mapped onto the whole screen, per bar)
       halo   - faint screen glow on the wall around the case (mon_spill, 8 pieces)
       stand  - the neck under the chin, down to the screen edge (mon_stand)
       case   - rounded black case front, top edge catching the light (mon_case, 9-slice)
       bezel  - the sloped ring right around the picture (no glass border); its rounded inner
                corners round off the picture's corners (mon_bezel, 9-slice without centre)
       spill  - picture light on the ring; follows the power state (mon_spill)
       grain  - plastic micro texture, 1 texel = 1 physical pixel, per bar
     One vertical light falloff (vertex-colour gradient) runs over every case piece, so the 9-slices
     join seamlessly. The bezel controls and the logo stay beside the case (OSD.lua centres them in
     the room left / right of ns.layout.mon.caseL / caseR). Textures: tools/build_monitor_assets.py
     (atlas numbers below must match). ]]

local ADDON, ns = ...

local Monitor = {}
ns.Monitor = Monitor

local MEDIA = ns.MEDIA or "Interface\\AddOns\\RetroCRT\\Media\\"
local floor, max, min = math.floor, math.max, math.min
local ipairs, pairs, tonumber, pcall = ipairs, pairs, tonumber, pcall

---------------------------------------------------------------------------------------------------
-- atlas geometry (texels, = build_monitor_assets.py) and look
---------------------------------------------------------------------------------------------------
local CASE_N, CASE_R, CASE_C = 256, 64, 72
local BEZEL_N, BEZEL_B, BEZEL_C = 256, 40, 80
local FACE_TEX   = 0.40                          -- texture value of the flat front face

local CASE_RADIUS = 0.010                        -- case corner radius, fraction of u
local FACE_TOP   = { 0.100, 0.102, 0.110 }       -- flat face colour at the top of the case
local FACE_BOT   = { 0.064, 0.065, 0.070 }       -- ... at the bottom of the chin
local STAND_W    = 0.30                          -- neck width / case width
local SPILL_R, SPILL_K = 0.022, 0.16             -- picture light on the bezel ring
local HALO_R, HALO_K   = 0.12, 0.045             -- screen glow on the wall around the case
local HALO_RGB   = { 0.78, 0.86, 1.00 }
local GRAIN_K    = 0.028
local TEMP_RGB   = { ["9300"] = { 0.81, 0.88, 1.00 }, ["6500"] = { 1, 1, 1 }, ["5000"] = { 1.00, 0.92, 0.80 } }

local SIDES = { "left", "right", "top", "bottom" }
local E = 1 - 0.5 / 256                          -- last texel row / column of mon_spill

---------------------------------------------------------------------------------------------------
-- frames
---------------------------------------------------------------------------------------------------
local root, bars = ns.root, ns.bars
local built = false
local frame                                      -- the monitor (child of root, above the bars)
local room, grain, grainF = {}, {}, {}
local halo, case, bezel, spill = {}, {}, {}, {}
local stand
local light = 1
local geo = {}

local function tex(parent, layer, sub, file, blend, wrap)
    local t = parent:CreateTexture(nil, layer, nil, sub)
    if wrap then
        t:SetTexture(MEDIA .. file, "REPEAT", "REPEAT")
    else
        t:SetTexture(MEDIA .. file, "CLAMP", "CLAMP")
    end
    t:SetBlendMode(blend or "BLEND")
    return t
end

local function Build()
    if built then return true end
    if not (root and bars and bars.left) then return false end
    built = true
    frame = CreateFrame("Frame", nil, root)
    frame:SetFrameStrata("TOOLTIP")
    frame:SetFrameLevel(9802)
    frame:SetAllPoints(root)
    frame:EnableMouse(false)
    for _, side in ipairs(SIDES) do
        local bar = bars[side]
        room[side] = tex(bar, "BACKGROUND", 1, "mon_room.tga")
        room[side]:SetAllPoints(bar)
        local g = CreateFrame("Frame", nil, bar)
        g:SetFrameStrata("TOOLTIP")
        g:SetFrameLevel(9806)
        g:SetAllPoints(bar)
        g:EnableMouse(false)
        grainF[side] = g
        grain[side] = tex(g, "OVERLAY", 0, "mon_grain.tga", "ADD", true)
        grain[side]:SetAllPoints(g)
        grain[side]:SetAlpha(GRAIN_K)
    end
    for i = 1, 8 do halo[i] = tex(frame, "BACKGROUND", 0, "mon_spill.tga", "ADD") end
    stand = tex(frame, "BORDER", 0, "mon_stand.tga")
    for i = 1, 13 do case[i] = tex(frame, "BORDER", 1, "mon_case.tga") end   -- 9-slice + 4 face panels
    for i = 1, 9 do bezel[i] = tex(frame, "ARTWORK", 2, "mon_bezel.tga") end
    for i = 1, 8 do spill[i] = tex(frame, "OVERLAY", 0, "mon_spill.tga", "ADD") end
    return true
end

---------------------------------------------------------------------------------------------------
-- helpers (physical pixels, y up; geo.px converts to root units)
---------------------------------------------------------------------------------------------------
local function place(t, x0, y0, x1, y1)
    t:ClearAllPoints()
    if x1 - x0 < 0.01 or y1 - y0 < 0.01 then t:Hide() return false end
    local px = geo.px
    t:SetPoint("BOTTOMLEFT", root, "BOTTOMLEFT", x0 * px, y0 * px)
    t:SetSize((x1 - x0) * px, (y1 - y0) * px)
    t:Show()
    return true
end

local function setGrad(t, r1, g1, b1, r2, g2, b2)          -- bottom colour, top colour
    if CreateColor and t.SetGradient then
        if pcall(t.SetGradient, t, "VERTICAL", CreateColor(r1, g1, b1, 1), CreateColor(r2, g2, b2, 1)) then return end
        if pcall(t.SetGradient, t, "VERTICAL", r1, g1, b1, r2, g2, b2) then return end
    end
    t:SetVertexColor((r1 + r2) / 2, (g1 + g2) / 2, (b1 + b2) / 2, 1)
end

-- vertical light falloff over the case, as a texture multiplier
local function faceMul(y)
    local m = geo.mon
    local f = (y - m.caseB) / max(1, m.caseT - m.caseB)
    if f < 0 then f = 0 elseif f > 1 then f = 1 end
    local k = 1 / FACE_TEX
    return (FACE_BOT[1] + (FACE_TOP[1] - FACE_BOT[1]) * f) * k,
           (FACE_BOT[2] + (FACE_TOP[2] - FACE_BOT[2]) * f) * k,
           (FACE_BOT[3] + (FACE_TOP[3] - FACE_BOT[3]) * f) * k
end
local function shadeFace(t, y0, y1)
    local r1, g1, b1 = faceMul(y0)
    local r2, g2, b2 = faceMul(y1)
    setGrad(t, r1, g1, b1, r2, g2, b2)
end

-- 9-slice: atlas corner = c/N of the texture, drawn cs px; pieces TL,T,TR,L,C,R,BL,B,BR
local function nine(list, x0, y0, x1, y1, cs, cfrac, noCenter)
    cs = min(cs, (x1 - x0) / 2, (y1 - y0) / 2)
    local xs = { x0, x0 + cs, x1 - cs, x1 }
    local ys = { y1, y1 - cs, y0 + cs, y0 }                    -- top -> bottom
    local tc = { 0, cfrac, 1 - cfrac, 1 }
    for row = 1, 3 do
        for col = 1, 3 do
            local t = list[(row - 1) * 3 + col]
            if row == 2 and col == 2 and noCenter then
                t:Hide()
            elseif place(t, xs[col], ys[row + 1], xs[col + 1], ys[row]) then
                t:SetTexCoord(tc[col], tc[col + 1], tc[row], tc[row + 1])
                shadeFace(t, ys[row + 1], ys[row])
            end
        end
    end
end

-- light falloff around a rect: 4 corner quadrants + 4 edge strips, reaching R px outward
local function ring(list, x0, y0, x1, y1, R)
    local function sp(i, a, b, c, d, ...)
        if place(list[i], a, b, c, d) then list[i]:SetTexCoord(...) end
    end
    sp(1, x0 - R, y1, x0, y1 + R, 0, 0, 0, 1, 1, 0, 1, 1)
    sp(2, x1, y1, x1 + R, y1 + R, 1, 0, 1, 1, 0, 0, 0, 1)
    sp(3, x0 - R, y0 - R, x0, y0, 0, 1, 0, 0, 1, 1, 1, 0)
    sp(4, x1, y0 - R, x1 + R, y0, 1, 1, 1, 0, 0, 1, 0, 0)
    sp(5, x0 - R, y0, x0, y1, 0, E, 0, E, 1, E, 1, E)
    sp(6, x1, y0, x1 + R, y1, 1, E, 1, E, 0, E, 0, E)
    sp(7, x0, y1, x1, y1 + R, E, 0, E, 1, E, 0, E, 1)
    sp(8, x0, y0 - R, x1, y0, E, 1, E, 0, E, 1, E, 0)
end

local function applySpill()
    if not built then return end
    local db = ns.db
    local tc = TEMP_RGB[db and db.colorTemp] or TEMP_RGB["9300"]
    local k = (db and tonumber(db.tint)) or 0.3
    local s = SPILL_K * light
    local r, g, b = min(1, (1 + (tc[1] - 1) * k) * s), min(1, (1 + (tc[2] - 1) * k) * s), min(1, (1 + (tc[3] - 1) * k) * s)
    for _, t in ipairs(spill) do t:SetVertexColor(r, g, b, 1) end
    local h = HALO_K * (0.35 + 0.65 * min(1, light))
    for _, t in ipairs(halo) do t:SetVertexColor(HALO_RGB[1] * h, HALO_RGB[2] * h, HALO_RGB[3] * h, 1) end
end

---------------------------------------------------------------------------------------------------
-- layout
---------------------------------------------------------------------------------------------------
function Monitor:Layout()
    if not Build() then return end
    local L = ns.layout
    local m = L and L.mon
    local on = m and ns.db and ns.db.enabled and true or false
    frame:SetShown(on)
    for _, side in ipairs(SIDES) do
        room[side]:SetShown(on)
        grainF[side]:SetShown(on)
    end
    if not on then return end

    local W, H, px = L.physW, L.physH, L.px
    geo.W, geo.H, geo.px, geo.mon = W, H, px, m
    local u = m.u

    -- room + grain, per bar (screen-mapped)
    local rects = {
        left = { 0, 0, L.leftPx, H }, right = { L.rightPx, 0, W, H },
        top = { L.leftPx, L.topPx, L.rightPx, H }, bottom = { L.leftPx, 0, L.rightPx, L.bottomPx },
    }
    for _, side in ipairs(SIDES) do
        local r = rects[side]
        local x0, x1, yT, yB = r[1], r[3], H - r[4], H - r[2]        -- y down for texcoords
        room[side]:SetTexCoord(x0 / W, yT / H, x0 / W, yB / H, x1 / W, yT / H, x1 / W, yB / H)
        grain[side]:SetTexCoord(x0 / 256, yT / 256, x0 / 256, yB / 256, x1 / 256, yT / 256, x1 / 256, yB / 256)
    end

    -- case + its glow on the wall. The case sits ABOVE the picture in the frame stack, so its 9-slice
    -- centre is not drawn; four flat face panels fill the case around the opening instead (they run
    -- under the bezel ring, which shows them through its rounded outer corners).
    local rc = floor(CASE_RADIUS * u + 0.5)
    local cL, cR, cB, cT = m.caseL, m.caseR, m.caseB, m.caseT
    local gL, gR, gB, gT = m.glassL, m.glassR, m.glassB, m.glassT
    ring(halo, cL + rc, cB + rc, cR - rc, cT - rc, floor(HALO_R * u + 0.5) + rc)
    local cs = min(CASE_C * rc / CASE_R, gL - cL, cR - gR, gB - cB, cT - gT)
    local cf = CASE_C / CASE_N
    nine(case, cL, cB, cR, cT, cs, cf, true)
    local panels = {
        { cL + cs, gT, cR - cs, cT - cs }, { cL + cs, cB + cs, cR - cs, gB },
        { cL + cs, gB, gL, gT }, { gR, gB, cR - cs, gT },
    }
    for i, p in ipairs(panels) do
        local t = case[9 + i]
        if place(t, p[1], p[2], p[3], p[4]) then
            t:SetTexCoord(0.5, 0.5, 0.5, 0.5)                    -- flat face texel
            shadeFace(t, p[2], p[4])
        end
    end

    -- stand neck: from under the chin down past the screen edge
    local sw = floor((cR - cL) * STAND_W + 0.5)
    local sx = floor((cL + cR - sw) / 2)
    if place(stand, sx, min(0, cB - 4), sx + sw, cB + 2) then
        local r, g, b = faceMul(cB)
        stand:SetVertexColor(r * 0.9, g * 0.9, b * 0.9, 1)
    end

    -- bezel ring right around the picture (ring width = m.bevel px = BEZEL_B texels); its rounded
    -- inner corners round off the picture's corners
    local Lp, Rp, Bp, Tp = L.leftPx, L.rightPx, L.bottomPx, L.topPx
    local bev = m.bevel
    nine(bezel, gL - bev, gB - bev, gR + bev, gT + bev, BEZEL_C * bev / BEZEL_B, BEZEL_C / BEZEL_N, true)

    -- picture light on the ring
    ring(spill, Lp, Bp, Rp, Tp, floor(SPILL_R * u + 0.5))
    applySpill()
end

-- picture light (Effects.lua): 0 = dark tube, 1 = normal, > 1 = power-on flash
function Monitor:SetLight(v)
    v = tonumber(v) or 1
    if v < 0 then v = 0 elseif v > 2.5 then v = 2.5 end
    if v == light or (v > light - 0.004 and v < light + 0.004 and v ~= 0 and v ~= 1) then return end
    light = v
    applySpill()
end

local function relayout() pcall(Monitor.Layout, Monitor) end
ns.RegisterCallback("INIT", relayout)
ns.RegisterCallback("LAYOUT", relayout)
ns.RegisterCallback("ENABLED", relayout)
ns.RegisterCallback("SETTINGS", function(key)
    if key == nil or key == "colorTemp" or key == "tint" then applySpill() end
end)
