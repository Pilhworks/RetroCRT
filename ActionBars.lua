--[[ RetroCRT - ActionBars.lua  (owner: Agent E)   "Classic 2004" main menu bar, 1:1.

     Design (forever branch 1.60.1 = camelot game type on the 12.x engine):
     * The 1024-wide classic composition (classic_era FrameXML: MainMenuBar 1024x53, four 256x43
       UI-MainMenuBar-Dwarf strips, 36px slots at x=8+42n, page arrows at x=522, micro menu from
       x=552, bags from the right edge, XP strip y=40..53, bar 2 at y=57 left, bar 3 at y=57 right) is
       rebuilt in OUR frames with 14 main slots: two slot sockets of the art are spliced in after
       slot 12 (SPANS) and filled with MultiBarRightButton1-2, everything right of them moves 84
       units; the 1108-wide strip is scaled to UIParent's width (k = W/1108, ~8% smaller than 1024).
       No gryphon end caps (user preference).
     * The buttons are Blizzard's own (ActionButton1-12, MultiBarBottomLeft/RightButton1-12,
       StanceButtonN, PetActionButtonN, PossessButtonN) reparented into our holders. Blizzard created
       them securely, so their secret-value-safe update code, cooldowns, procs, range, flyouts, drag &
       drop and keybinds (ActionButtonDown -> _G["ActionButton"..id]) keep working untainted.
       Paging (stealth/bonus bars, forms, possess, vehicle, override, page up/down) also keeps
       working: SecureButton_GetModifiedAttribute resolves "useparent-actionpage" through
       frame.bar (= MainActionBar), whose "actionpage" Blizzard's ActionBarController sets securely.
     * Each holder is a child of the matching Blizzard bar frame (SetIgnoreParentScale) so it inherits
       Blizzard's secure visibility (vehicle/override bar, pet, stance, Options > Action Bars, Edit
       Mode visibility) - also in combat - while its position/scale are ours (anchored to UIParent).
       Blizzard may keep re-stacking its now-empty bar frames; that moves nothing we show.
     * Right-side bars: ns.db.rightBars false -> MultiBarRight/MultiBarLeft are parked under a hidden
       frame (Dominos-style, out of combat); true -> handed back to Blizzard.
     * Micro menu + bags: Blizzard's frames, placed into the classic slots with SetPointBase/SetScaleBase.
     * Everything that touches a protected frame runs out of combat only (queued for
       PLAYER_REGEN_ENABLED). Any error/invalid geometry -> FAIL SAFE: everything handed back to
       Blizzard (buttons back in their containers, art restored), one chat line.
]]

local ADDON, ns = ...

local AB = {}
ns.ActionBars = AB

local _G = _G
local type, pairs, ipairs, next, select, tostring, tonumber = type, pairs, ipairs, next, select, tostring, tonumber
local pcall, xpcall, unpack = pcall, xpcall, unpack
local floor, min, max, abs = math.floor, math.min, math.max, math.abs
local format = string.format

local MEDIA = ns.MEDIA or "Interface\\AddOns\\RetroCRT\\Media\\"

---------------------------------------------------------------------------------------------------
-- classic art (game files, verified present in the forever client) + our fallbacks
---------------------------------------------------------------------------------------------------
local B, MMB = "Interface\\Buttons\\", "Interface\\MainMenuBar\\"
local ART = {   -- key = { game file, FileDataID, fallback (our media or nil) }
    nightelf = { MMB .. "UI-MainMenuBar-NightElf", 136413, MEDIA .. "bar_panel" },  -- = original 2004 Dwarf pixels
    dwarf    = { MMB .. "UI-MainMenuBar-Dwarf", 136407, MEDIA .. "bar_panel" },     -- only for segment 2 (page socket)
    maxlvl   = { MMB .. "UI-MainMenuBar-MaxLevel", 136412, nil },
    fill     = { "Interface\\TargetingFrame\\UI-StatusBar", 137012, MEDIA .. "bar_xp_fill" },
    tick     = { MMB .. "UI-ExhaustionTickNormal", 136390, MEDIA .. "bar_xp_marker" },
    slot     = { B .. "UI-Quickslot", 130840, MEDIA .. "bar_slot" },
    normal   = { B .. "UI-Quickslot2", 130841, MEDIA .. "bar_btn_border" },
    pushed   = { B .. "UI-Quickslot-Depress", 130839, MEDIA .. "bar_btn_pushed" },
    hilight  = { B .. "ButtonHilight-Square", 130718, MEDIA .. "bar_btn_highlight" },
    checked  = { B .. "CheckButtonHilight", 130724, MEDIA .. "bar_btn_checked" },
    flash    = { B .. "UI-QuickslotRed", 130842, nil },
    border   = { B .. "UI-ActionButton-Border", 130739, nil },
    upU = { MMB .. "UI-MainMenu-ScrollUpButton-Up", 136406 }, upD = { MMB .. "UI-MainMenu-ScrollUpButton-Down", 136402 },
    upH = { MMB .. "UI-MainMenu-ScrollUpButton-Highlight", 136404 }, upX = { B .. "UI-ScrollBar-ScrollUpButton-Disabled", 130854 },
    dnU = { MMB .. "UI-MainMenu-ScrollDownButton-Up", 136398 }, dnD = { MMB .. "UI-MainMenu-ScrollDownButton-Down", 136394 },
    dnH = { MMB .. "UI-MainMenu-ScrollDownButton-Highlight", 136396 }, dnX = { B .. "UI-ScrollBar-ScrollDownButton-Disabled", 130850 },
    microHi  = { B .. "UI-MicroButton-Hilight", 130795 },
    backpack = { B .. "Button-Backpack-Up", 130716 },
    panel    = { MEDIA .. "bar_panel", nil, nil },
}
-- micro buttons (Blizzard's own buttons, classic art). Quest/Socials/MainMenu: Forever only ships the
-- retail icons at those paths (classic frame style) - the research spec's substitute.
local MICRO = {
    CharacterMicroButton = { B .. "UI-MicroButtonCharacter-Up", 130818, B .. "UI-MicroButtonCharacter-Down", 130817 },
    SpellbookMicroButton = { B .. "UI-MicroButton-Spellbook-Up", 130810, B .. "UI-MicroButton-Spellbook-Down", 130809, B .. "UI-MicroButton-Spellbook-Disabled", 130808 },
    TalentMicroButton    = { B .. "UI-MicroButton-Talents-Up", 130813, B .. "UI-MicroButton-Talents-Down", 130812, B .. "UI-MicroButton-Talents-Disabled", 130811 },
    QuestLogMicroButton  = { B .. "UI-MicroButton-Quest-Up", 130804, B .. "UI-MicroButton-Quest-Down", 130803, B .. "UI-MicroButton-Quest-Disabled", 130802 },
    GuildMicroButton     = { B .. "UI-MicroButton-Socials-Up", 130807, B .. "UI-MicroButton-Socials-Down", 130806, B .. "UI-MicroButton-Socials-Disabled", 130805 },
    LFDMicroButton       = { B .. "UI-MicroButton-LFG-Up", 130798, B .. "UI-MicroButton-LFG-Down", 130797, B .. "UI-MicroButton-LFG-Disabled", 130796 },
    MainMenuMicroButton  = { B .. "UI-MicroButton-MainMenu-Up", 130801, B .. "UI-MicroButton-MainMenu-Down", 130800, B .. "UI-MicroButton-MainMenu-Disabled", 130799 },
    HelpMicroButton      = { B .. "UI-MicroButton-Help-Up", 130794, B .. "UI-MicroButton-Help-Down", 130793, B .. "UI-MicroButton-Help-Disabled", 130792 },
}
-- classic fonts (FontStyles 1.14.2): Forever's same-named font objects render differently
local FONT = {
    hotkey = { "Fonts\\ARIALN.TTF", 12, "THICKOUTLINE, MONOCHROME" },
    count  = { "Fonts\\ARIALN.TTF", 14, "OUTLINE" },
    name   = { "Fonts\\FRIZQT__.TTF", 10, "" },
    xp     = { "Fonts\\ARIALN.TTF", 14, "OUTLINE" },
    page   = { "Fonts\\FRIZQT__.TTF", 10, "" },
}
-- 256x256 UI-MainMenuBar-Dwarf: main strips (256x43) and XP overlay strips (256x10), classic TexCoords
local BAR_TC = { { 0.83203125, 1.0 }, { 0.58203125, 0.75 }, { 0.33203125, 0.5 }, { 0.08203125, 0.25 } }
local XP_TC = { { 0.79296875, 0.83203125 }, { 0.54296875, 0.58203125 }, { 0.29296875, 0.33203125 }, { 0.04296875, 0.08203125 } }
local MAX_TC = { { 0, 0.21875 }, { 0.25, 0.46875 }, { 0.5, 0.71875 }, { 0.75, 0.96875 } }
local WATCH_TC = { { 0, 0.171875 }, { 0.171875, 0.34375 }, { 0.34375, 0.515625 }, { 0.515625, 0.6875 } }

-- geometry: the classic 1024-wide composition with 14 main slots instead of 12. Two slot sockets
-- (art x 425..509 = slots 11-12, the art repeats every 42 units) are spliced in after slot 12, so
-- everything right of x 509 (page arrows, micro menu, bags) moves 84 units right; the whole strip is
-- 1108 wide and scaled to the screen width, i.e. about 8% smaller than the 1024 original.
local EXTRA = 2                                            -- MultiBarRightButton1..2 = main slots 13-14
local INS, INS_SRC, INS_W = 509, 425, EXTRA * 42
local SPANS = { { 0, INS, 0 }, { INS_SRC, INS, INS }, { INS, 1024, INS + INS_W } }  -- art x0, x1, at x
local G = {
    W = 1024 + INS_W, H = 53, artH = 43,
    btn = 36, pitch = 42, x1 = 8, y1 = 4,                 -- ActionButton1 BOTTOMLEFT (8,4), +6 spacing
    upX = 522 + INS_W, upY = 31, dnX = 522 + INS_W, dnY = 11, pageX = 542 + INS_W, pageY = 21.5,
    microL = 552 + INS_W, microR = 813 + INS_W, microY = 2,
    bagsL = 816 + INS_W, bagsR = 1018 + INS_W, bagsY = 2, bagsH = 39,
    xpY = 40, xpH = 13, xpArtY = 43, xpArtH = 10, maxY = 42, maxH = 7,
    row2Y = 57, row2L = 8, row2R = 1016 + INS_W,
    stanceX = 30, stanceGap = 6, small = 30, smallPitch = 37,
}
local XP_COLOR = { 0.58, 0.0, 0.55 }
local RESTED_COLOR = { 0.0, 0.39, 0.88 }
local MIN_K, MAX_K = 0.3, 4

---------------------------------------------------------------------------------------------------
-- helpers
---------------------------------------------------------------------------------------------------
local function report(err)
    if ns.ReportError then ns.ReportError(err) else
        local h = geterrorhandler and geterrorhandler()
        if h then pcall(h, err) end
    end
    return err
end
local function inCombat() return (InCombatLockdown and InCombatLockdown()) and true or false end
local function isSecret(v) return (issecretvalue and v ~= nil and issecretvalue(v)) and true or false end
local function num(v)
    if v == nil or isSecret(v) then return nil end
    v = tonumber(v)
    if v ~= v then return nil end
    return v
end
local function finite(v) return type(v) == "number" and v == v and v > -1e6 and v < 1e6 end
local function F(name)
    local f = _G[name]
    if type(f) == "table" and type(f.GetObjectType) == "function" then return f end
end
local function say(...) if ns.Print then ns.Print(...) end end
local function shown(f)
    if not f then return false end
    local fn = f.IsShownBase or f.IsShown
    local ok, r = pcall(fn, f)
    return ok and r and true or false
end
local function frameName(f)
    if type(f) ~= "table" then return tostring(f) end
    local ok, n = pcall(f.GetName, f)
    return (ok and n) or "<anon>"
end
local function method(f, base, plain)
    local fn = f[base]
    if type(fn) ~= "function" then fn = f[plain] end
    return fn
end
local function setPoint(f, ...) return method(f, "SetPointBase", "SetPoint")(f, ...) end
local function clearPoints(f) return method(f, "ClearAllPointsBase", "ClearAllPoints")(f) end
local function setScale(f, s) return method(f, "SetScaleBase", "SetScale")(f, s) end
local function uiRect(f)
    if not f then return end
    local ok, l, b, w, h = pcall(f.GetRect, f)
    l, b, w, h = num(l), num(b), num(w), num(h)
    if not ok or not l or not b or not w or not h then return end
    local ue = num(UIParent:GetEffectiveScale()) or 1
    local fe = num(f:GetEffectiveScale()) or ue
    local k = fe / ue
    return l * k - (num(UIParent:GetLeft()) or 0), b * k - (num(UIParent:GetBottom()) or 0), w * k, h * k
end

local texOK = {}
local function resolve(path, id)
    if type(GetFileIDFromPath) ~= "function" then return path end
    local ok, got = pcall(GetFileIDFromPath, path)
    if ok and got and got ~= 0 then return (id and got == id) and id or got end
    return nil
end
local function tex(key)
    local e = ART[key]
    if not e then return nil end
    if texOK[key] == nil then
        if e[1]:find("^Interface\\AddOns") then texOK[key] = e[1]
        else texOK[key] = resolve(e[1], e[2]) or false end
    end
    if texOK[key] then return texOK[key], true end
    return e[3], false
end
local function setFont(fs, f, r, g, b)
    if type(fs) ~= "table" or type(fs.SetFont) ~= "function" then return end
    pcall(fs.SetFont, fs, f[1], f[2], f[3])
    if f[3] == "" then pcall(fs.SetShadowOffset, fs, 1, -1); pcall(fs.SetShadowColor, fs, 0, 0, 0, 1)
    else pcall(fs.SetShadowOffset, fs, 0, 0) end
    if r then pcall(fs.SetTextColor, fs, r, g, b) end
end

---------------------------------------------------------------------------------------------------
-- state
---------------------------------------------------------------------------------------------------
local S = { built = false, armed = false, managing = false, pending = false, scheduled = false,
            failed = nil, printedFail = false, printedOff = false, everManaged = false, applies = 0 }
local geo = {}
local applying = false
local hookedM = setmetatable({}, { __mode = "k" })
local hookedS = setmetatable({}, { __mode = "k" })
local hiddenArt = setmetatable({}, { __mode = "k" })
local moved = {}          -- button -> { parent = original parent } (restored by the fail safe)
local skinned = setmetatable({}, { __mode = "k" })
local scaledByUs = {}
local holders = {}
local hider
local art, filler, xp
local Schedule, Layout, UpdateXP, failSafe

local function hookOnce(obj, name, fn)
    if type(obj) ~= "table" or type(obj[name]) ~= "function" or not hooksecurefunc then return false end
    local t = hookedM[obj]
    if not t then t = {}; hookedM[obj] = t end
    if t[name] then return true end
    local ok = pcall(hooksecurefunc, obj, name, fn)
    if ok then t[name] = true end
    return ok
end
local function hookScriptOnce(f, script, fn)
    if type(f) ~= "table" or type(f.HookScript) ~= "function" then return false end
    local t = hookedS[f]
    if not t then t = {}; hookedS[f] = t end
    if t[script] then return true end
    local ok = pcall(f.HookScript, f, script, fn)
    if ok then t[script] = true end
    return ok
end
local function onBlizzardMoved() if not applying and S.managing then Schedule() end end

---------------------------------------------------------------------------------------------------
-- Blizzard art we hide (alpha only)
---------------------------------------------------------------------------------------------------
local function hideArt(r)
    if type(r) ~= "table" or type(r.SetAlpha) ~= "function" then return end
    if hiddenArt[r] == nil then
        local ok, a = pcall(r.GetAlpha, r)
        hiddenArt[r] = (ok and num(a)) or 1
    end
    pcall(r.SetAlpha, r, 0)
end
local function restoreArt()
    for r, a in pairs(hiddenArt) do pcall(r.SetAlpha, r, a); hiddenArt[r] = nil end
end
local function hideDividers(owner)
    if not S.managing or type(owner) ~= "table" then return end
    for _, key in ipairs({ "HorizontalDividersPool", "VerticalDividersPool" }) do
        local pool = owner[key]
        if type(pool) == "table" and type(pool.EnumerateActive) == "function" then
            local ok, it, st, ctl = pcall(pool.EnumerateActive, pool)
            if ok and it then for d in it, st, ctl do hideArt(d) end end
        end
    end
end
local function hideModernArt()
    local mb = F("MainActionBar") or F("MainMenuBar")
    if mb then
        hideArt(mb.BorderArt)
        local caps = mb.EndCaps
        if type(caps) == "table" then
            for _, c in ipairs({ caps.LeftEndCap, caps.RightEndCap }) do
                if type(c) == "table" then
                    local ok, t = pcall(c.GetObjectType, c)
                    if ok and t == "Texture" then hideArt(c) else hideArt(c.Texture) end
                end
            end
        end
        hideDividers(mb)
        hookOnce(mb, "UpdateDividers", hideDividers)
    end
    local micro = F("MicroMenu")
    if micro then hideArt(micro.BorderArt); hideArt(micro.BackgroundArt) end
    local bags = F("BagsBar")
    if bags then hideArt(bags.BorderArt); hideDividers(bags); hookOnce(bags, "UpdateDividers", hideDividers) end
    local mgr = F("StatusTrackingBarManager")
    if mgr then
        pcall(mgr.Hide, mgr)
        hookScriptOnce(mgr, "OnShow", function(self) if S.managing and not inCombat() then self:Hide() end end)
    end
end

---------------------------------------------------------------------------------------------------
-- classic button skin (regions only; anchoring out of combat)
---------------------------------------------------------------------------------------------------
local function region(b, key, getter)
    local r = b[key]
    if type(r) ~= "table" and type(b[getter]) == "function" then
        local ok, x = pcall(b[getter], b)
        if ok then r = x end
    end
    if type(r) == "table" then return r end
end
local function setTex(r, key, blend)
    if not r then return end
    local path = tex(key)
    if not path then return end
    pcall(r.SetTexture, r, path)
    pcall(r.SetTexCoord, r, 0, 1, 0, 1)
    if blend then pcall(r.SetBlendMode, r, blend) end
end
local KIND = setmetatable({}, { __mode = "k" })    -- button -> "main" | "multi" | "small" | "bag"
local function skinArt(b)
    if not skinned[b] then return end
    hideArt(b.SlotArt)
    hideArt(b.SlotBackground)
    local nt = region(b, "NormalTexture", "GetNormalTexture")
    if nt then setTex(nt, "normal"); pcall(nt.SetAlpha, nt, 1); hiddenArt[nt] = nil end
    setTex(region(b, "PushedTexture", "GetPushedTexture"), "pushed")
    setTex(region(b, "HighlightTexture", "GetHighlightTexture"), "hilight", "ADD")
    setTex(region(b, "CheckedTexture", "GetCheckedTexture"), "checked", "ADD")
    if type(b.Flash) == "table" then setTex(b.Flash, "flash") end
    if type(b.Border) == "table" and KIND[b] ~= "bag" then
        setTex(b.Border, "border", "ADD")
        pcall(b.Border.SetVertexColor, b.Border, 0, 1, 0, 0.35)
    end
    local icon = b.icon or b.Icon
    if type(icon) == "table" then
        for _, mk in ipairs({ "IconMask", "SquareMask", "CircleMask" }) do
            if type(b[mk]) == "table" and type(icon.RemoveMaskTexture) == "function" then
                pcall(icon.RemoveMaskTexture, icon, b[mk])
            end
        end
        pcall(icon.SetTexCoord, icon, 0, 1, 0, 1)
    end
    setFont(b.HotKey, FONT.hotkey)
    setFont(b.Count, FONT.count)
    setFont(b.Name, FONT.name)
end
-- classic sizes: 36px action buttons (66px border), 30px stance/pet (54px), 37px bag slots (64px)
local NORMAL_SIZE = { main = 66 / 36, multi = 66 / 36, small = 54 / 30, bag = 64 / 37 }
local function skinLayout(b)
    if not skinned[b] or inCombat() then return end
    local w = num(b:GetWidth()) or 36
    local kind = KIND[b] or "main"
    local unit = w / ((kind == "small") and 30 or (kind == "bag") and 37 or 36)
    local nt = region(b, "NormalTexture", "GetNormalTexture")
    if nt then
        local sz = NORMAL_SIZE[kind] * w
        nt:ClearAllPoints(); nt:SetSize(sz, sz); nt:SetPoint("CENTER", b, "CENTER", 0, -1 * unit)
    end
    for _, key in ipairs({ "PushedTexture", "HighlightTexture", "CheckedTexture", "Flash" }) do
        local r = b[key]
        if type(r) == "table" then r:ClearAllPoints(); r:SetAllPoints(b) end
    end
    if type(b.Border) == "table" and kind ~= "bag" then
        b.Border:ClearAllPoints(); b.Border:SetSize(62 * unit, 62 * unit); b.Border:SetPoint("CENTER", b, "CENTER", 0, 0)
    end
    if type(b.HotKey) == "table" then
        b.HotKey:ClearAllPoints(); b.HotKey:SetSize(36 * unit, 10 * unit)
        b.HotKey:SetPoint("TOPLEFT", b, "TOPLEFT", -2 * unit, -2 * unit)
        pcall(b.HotKey.SetJustifyH, b.HotKey, "RIGHT")
    end
    local d = skinned[b]
    if d.bg then
        d.bg:ClearAllPoints()
        d.bg:SetPoint("TOPLEFT", b, "TOPLEFT", -15 * unit, 15 * unit)
        d.bg:SetPoint("BOTTOMRIGHT", b, "BOTTOMRIGHT", 15 * unit, -15 * unit)
    end
end
local function onButtonArt(b)
    if not S.managing then return end
    skinArt(b)
    if inCombat() then S.pending = true else skinLayout(b) end
end
local function skinButton(b, kind)
    if type(b) ~= "table" or type(b.CreateTexture) ~= "function" then return end
    KIND[b] = kind or KIND[b] or "main"
    if not skinned[b] then
        local d = {}
        if KIND[b] == "multi" then     -- MultiBarButtonTemplate's FloatingBG: UI-Quickslot at alpha 0.4
            local ok = pcall(function()
                d.bg = b:CreateTexture(nil, "BACKGROUND", nil, -8)
                d.bg:SetTexture((tex("slot")))
                d.bg:SetAlpha(0.4)
            end)
            if not ok then return end
        end
        skinned[b] = d
        hookOnce(b, "UpdateButtonArt", onButtonArt)
        hookOnce(b, "UpdateHotkeys", onButtonArt)
        hookOnce(b, "UpdateTextures", onButtonArt)
    end
    if skinned[b].bg then skinned[b].bg:Show() end
    skinArt(b)
    skinLayout(b)
end

---------------------------------------------------------------------------------------------------
-- classic micro-button art on Blizzard's own micro buttons (their clicks stay Blizzard's)
---------------------------------------------------------------------------------------------------
local microSaved = setmetatable({}, { __mode = "k" })     -- button -> modern atlases (restored when off)
local MICRO_TC = { 0.03, 0.97, 0.375, 1.0 }               -- the classic 32x64 art onto the 32x40 modern button
local function microTex(path, id)
    local r = resolve(path, id)
    return r
end
local function skinMicro(b)
    local spec = MICRO[frameName(b)]
    if not spec or not S.managing then return end
    if not microSaved[b] then
        local function atlasOf(t) local ok, a = pcall(function() return t and t:GetAtlas() end); return ok and a or nil end
        microSaved[b] = { normal = atlasOf(b:GetNormalTexture()), pushed = atlasOf(b:GetPushedTexture()),
                          disabled = atlasOf(b.GetDisabledTexture and b:GetDisabledTexture()),
                          highlight = atlasOf(b:GetHighlightTexture()) }
    end
    local up = microTex(spec[1], spec[2])
    if not up then return end
    local down = microTex(spec[3], spec[4]) or up
    local dis = spec[5] and microTex(spec[5], spec[6]) or up
    pcall(b.SetNormalTexture, b, up)
    pcall(b.SetPushedTexture, b, down)
    pcall(b.SetDisabledTexture, b, dis)
    local hi = tex("microHi")
    pcall(b.SetHighlightTexture, b, hi, "ADD")
    for _, t in ipairs({ b:GetNormalTexture(), b:GetPushedTexture(), b.GetDisabledTexture and b:GetDisabledTexture(), b:GetHighlightTexture() }) do
        if type(t) == "table" then pcall(t.SetTexCoord, t, MICRO_TC[1], MICRO_TC[2], MICRO_TC[3], MICRO_TC[4]); pcall(t.SetAlpha, t, 1) end
    end
    for _, key in ipairs({ "Background", "PushedBackground", "FlashBorder", "Shadow", "PushedShadow" }) do hideArt(b[key]) end
    if type(b.Portrait) == "table" then
        if type(b.PortraitMask) == "table" then pcall(b.Portrait.RemoveMaskTexture, b.Portrait, b.PortraitMask) end
        pcall(b.Portrait.ClearAllPoints, b.Portrait)
        local w, h = num(b:GetWidth()) or 32, num(b:GetHeight()) or 40
        pcall(b.Portrait.SetSize, b.Portrait, w * 18 / 29, h * 25 / 40)
        pcall(b.Portrait.SetPoint, b.Portrait, "TOP", b, "TOP", 0, -h * 10 / 40)
        pcall(b.Portrait.SetTexCoord, b.Portrait, 0.2, 0.8, 0.0666, 0.9)
    end
end
local function skinAllMicro()
    for name in pairs(MICRO) do
        local b = F(name)
        if b then
            skinMicro(b)
            hookOnce(b, "SetNormal", skinMicro)
            hookOnce(b, "SetPushed", skinMicro)
        end
    end
end
local function restoreMicro()
    for b, sv in pairs(microSaved) do
        pcall(function()
            if sv.normal then b:SetNormalAtlas(sv.normal) end
            if sv.pushed then b:SetPushedAtlas(sv.pushed) end
            if sv.disabled and b.SetDisabledAtlas then b:SetDisabledAtlas(sv.disabled) end
            if sv.highlight then b:SetHighlightAtlas(sv.highlight) end
            for _, t in ipairs({ b:GetNormalTexture(), b:GetPushedTexture(), b:GetHighlightTexture() }) do
                if t then t:SetTexCoord(0, 1, 0, 1) end
            end
        end)
        microSaved[b] = nil
    end
end

---------------------------------------------------------------------------------------------------
-- frames
---------------------------------------------------------------------------------------------------
local BARS = {
    { key = "main",    bar = "MainActionBar", alt = "MainMenuBar", prefix = "ActionButton", n = 12 },
    { key = "bar2",    bar = "MultiBarBottomLeft",  prefix = "MultiBarBottomLeftButton", n = 12 },
    { key = "bar3",    bar = "MultiBarBottomRight", prefix = "MultiBarBottomRightButton", n = 12 },
    { key = "stance",  bar = "StanceBar",        prefix = "StanceButton", n = 10, small = true },
    { key = "pet",     bar = "PetActionBar",     prefix = "PetActionButton", n = 10, small = true },
    { key = "possess", bar = "PossessActionBar", prefix = "PossessButton", n = 2, small = true },
}
local function blizzBar(info) return F(info.bar) or (info.alt and F(info.alt)) end
local function buttonsOf(info)
    local list, bar = {}, blizzBar(info)
    local ab = bar and bar.actionButtons
    if type(ab) == "table" then for _, b in ipairs(ab) do list[#list + 1] = b end end
    if #list == 0 then
        for i = 1, info.n do local b = _G[info.prefix .. i]; if type(b) == "table" then list[#list + 1] = b end end
    end
    return list
end

local function newTex(parent, layer, sub, key)
    local t = parent:CreateTexture(nil, layer, nil, sub)
    if key then t:SetTexture((tex(key))) end
    return t
end

local function Build()
    if S.built then return true end
    hider = CreateFrame("Frame")
    hider:Hide()
    for _, info in ipairs(BARS) do
        local bar = blizzBar(info)
        if bar then
            local h = CreateFrame("Frame", nil, bar)
            h.ignoreInLayout = true        -- our frame: Blizzard's ResizeLayoutFrame must not size the bar around it
            if h.SetIgnoreParentScale then h:SetIgnoreParentScale(true) end
            h:SetFrameStrata("MEDIUM")
            h:SetFrameLevel(10)
            holders[info.key] = h
        end
    end
    local mh = holders.main
    if not mh then return false end
    -- full-width stone filler behind the classic art (only visible when the 1024 composition
    -- is narrower than UIParent: very wide aspects or BAR SIZE < 1)
    filler = CreateFrame("Frame", nil, mh)
    filler:SetFrameLevel(1)
    filler.t = newTex(filler, "BACKGROUND", -8)
    filler.t:SetTexture((tex("panel")), "REPEAT", "REPEAT")
    filler.t:SetAllPoints(filler)
    -- classic art
    art = CreateFrame("Frame", nil, mh)
    art:SetFrameLevel(2)
    art:SetAllPoints(mh)
    art.bar, art.xp, art.max = {}, {}, {}
    local _, classic = tex("nightelf")
    local dwarf = select(2, tex("dwarf"))
    for _, sp in ipairs(SPANS) do              -- the 4 art strips, cut at the splice (see SPANS)
        local a0, a1, at = sp[1], sp[2], sp[3]
        local x = a0
        while x < a1 - 1e-6 do
            local i = floor(x / 256) + 1
            local e = min(a1, i * 256)
            local t = newTex(art, "BACKGROUND", 0, (i == 3 and dwarf) and "dwarf" or "nightelf")
            t:SetSize(e - x, G.artH)
            t:SetPoint("BOTTOMLEFT", art, "BOTTOMLEFT", at + (x - a0), 0)
            local u0, u1 = (x - (i - 1) * 256) / 256, (e - (i - 1) * 256) / 256
            if classic then t:SetTexCoord(u0, u1, BAR_TC[i][1], BAR_TC[i][2]) else t:SetTexCoord(u0, u1, 0, 1) end
            art.bar[#art.bar + 1] = t
            x = e
        end
    end
    -- XP / reputation strip
    xp = CreateFrame("StatusBar", nil, art)
    xp:SetFrameLevel(art:GetFrameLevel() + 2)
    xp:SetPoint("BOTTOMLEFT", art, "BOTTOMLEFT", 0, G.xpY)
    xp:SetSize(G.W, G.xpH)
    xp:SetStatusBarTexture((tex("fill")))
    xp:SetStatusBarColor(XP_COLOR[1], XP_COLOR[2], XP_COLOR[3], 1)
    xp:SetMinMaxValues(0, 1); xp:SetValue(0)
    xp:EnableMouse(true)
    xp.bg = newTex(xp, "BACKGROUND", 0)
    xp.bg:SetColorTexture(0, 0, 0, 0.5)
    xp.bg:SetAllPoints(xp)
    xp.rest = CreateFrame("StatusBar", nil, xp)
    xp.rest:SetAllPoints(xp)
    xp.rest:SetFrameLevel(xp:GetFrameLevel())
    xp.rest:SetStatusBarTexture((tex("fill")))
    xp.rest:SetStatusBarColor(RESTED_COLOR[1], RESTED_COLOR[2], RESTED_COLOR[3], 0.15)
    xp.rest:SetMinMaxValues(0, 1); xp.rest:SetValue(0)
    xp.deco = CreateFrame("Frame", nil, xp)
    xp.deco:SetAllPoints(art)
    xp.deco:SetFrameLevel(xp:GetFrameLevel() + 2)
    local q = G.W / 4                          -- XP / max-level art: stretched to the wider strip
    for i = 1, 4 do
        local t = newTex(xp.deco, "OVERLAY", -1, "nightelf")
        t:SetSize(q, G.xpArtH)
        t:SetPoint("BOTTOMLEFT", art, "BOTTOMLEFT", (i - 1) * q, G.xpArtY)
        if classic then t:SetTexCoord(0, 1, XP_TC[i][1], XP_TC[i][2]) else t:SetAlpha(0) end
        art.xp[i] = t
        local m = newTex(xp.deco, "OVERLAY", 0, "maxlvl")
        m:SetSize(q, G.maxH)
        m:SetPoint("BOTTOMLEFT", art, "BOTTOMLEFT", (i - 1) * q, G.maxY)
        m:SetTexCoord(0, 1, MAX_TC[i][1], MAX_TC[i][2])
        m:Hide()
        art.max[i] = m
    end
    xp.tick = newTex(xp.deco, "OVERLAY", 3, "tick")
    xp.tick:SetSize(32, 32)
    xp.tick:Hide()
    xp.text = xp.deco:CreateFontString(nil, "OVERLAY")
    setFont(xp.text, FONT.xp, 1, 1, 1)
    xp.text:SetPoint("CENTER", xp, "CENTER", 0, 1)
    xp.text:Hide()
    xp:SetScript("OnEnter", function(self) self.hover = true; self.text:Show() end)
    xp:SetScript("OnLeave", function(self) self.hover = false; self.text:Hide() end)
    S.built = true
    return true
end

---------------------------------------------------------------------------------------------------
-- chat: keep ChatFrame1 (+ its edit box / buttons) above the strip stack with a one-button gap.
-- Shifts the chat's own anchors (SetPointBase, never saved); restored in Edit Mode and when off.
---------------------------------------------------------------------------------------------------
local chatRec = nil       -- { frame, pts, dyUnits, dy }
local function getPoints(f)
    local pts = {}
    local ok, n = pcall(f.GetNumPoints, f)
    for i = 1, (ok and n or 0) do
        local p, r, rp, x, y = f:GetPoint(i)
        pts[#pts + 1] = { p, r, rp, num(x) or 0, num(y) or 0 }
    end
    return pts
end
local function setPoints(f, pts, dy)
    clearPoints(f)
    for _, q in ipairs(pts) do setPoint(f, q[1], q[2], q[3], q[4], q[5] + (dy or 0)) end
end
local function pointsMatch(f, pts, dy)
    local cur = getPoints(f)
    if #cur ~= #pts then return false end
    for i, q in ipairs(pts) do
        local c = cur[i]
        if c[1] ~= q[1] or c[2] ~= q[2] or c[3] ~= q[3] or abs(c[4] - q[4]) > 0.01 or abs(c[5] - (q[5] + dy)) > 0.01 then
            return false
        end
    end
    return true
end
local function restoreChat()
    if not chatRec or inCombat() then return end
    local rec = chatRec
    chatRec = nil
    applying = true
    if pointsMatch(rec.frame, rec.pts, rec.dyUnits) then pcall(setPoints, rec.frame, rec.pts, 0) end
    applying = false
end
local function editModeActive()
    local em = F("EditModeManagerFrame")
    if not em or type(em.IsEditModeActive) ~= "function" then return false end
    local ok, r = pcall(em.IsEditModeActive, em)
    return ok and r and true or false
end
local function chatExtents(cf)
    local l, b, w, h = uiRect(cf)
    if not l then return end
    local L, B, R = l, b, l + w
    for _, r in ipairs({ cf.Background, cf.buttonFrame, cf.editBox }) do
        if type(r) == "table" then
            local ok, _, rel = pcall(r.GetPoint, r, 1)
            if r ~= cf.editBox or (ok and rel == cf) then
                local rl, rb, rw = uiRect(r)
                if rl then L = min(L, rl); B = min(B, rb); R = max(R, rl + rw) end
            end
        end
    end
    return L, B, R, b + h
end
local function applyChat(obstacles, gap)
    local cf = F("ChatFrame1")
    if not cf or editModeActive() then restoreChat(); return end
    if chatRec and (chatRec.frame ~= cf or not pointsMatch(cf, chatRec.pts, chatRec.dyUnits)) then chatRec = nil end
    local L, B, R, T = chatExtents(cf)
    if not L then return end
    local shift = chatRec and chatRec.dy or 0
    B, T = B - shift, T - shift                                 -- extents at the chat's own position
    local need = B
    for _, o in ipairs(obstacles) do
        if o[1] < R and o[1] + o[3] > L then need = max(need, o[2] + o[4] + gap) end
    end
    local H = num(UIParent:GetHeight()) or 0
    local dy = need - B
    if T + dy > H - 2 then dy = max(0, H - 2 - T) end
    if dy < 0.5 then restoreChat(); geo.chatDy = 0; return end
    geo.chatDy = dy
    if chatRec and abs(chatRec.dy - dy) < 0.5 then return end
    local pts = chatRec and chatRec.pts or getPoints(cf)
    local ue = num(UIParent:GetEffectiveScale()) or 1
    local dyUnits = dy * ue / (num(cf:GetEffectiveScale()) or ue)
    setPoints(cf, pts, dyUnits)
    chatRec = { frame = cf, pts = pts, dyUnits = dyUnits, dy = dy }
end

---------------------------------------------------------------------------------------------------
-- layout (out of combat)
---------------------------------------------------------------------------------------------------
local function place(f, parent, x, y)                      -- BOTTOMLEFT in classic units of parent
    clearPoints(f)
    setPoint(f, "BOTTOMLEFT", parent, "BOTTOMLEFT", x, y)
end

local function reparent(b, holder)
    if b:GetParent() ~= holder then
        if not moved[b] then moved[b] = { parent = b:GetParent(), scale = num(b:GetScale()) or 1 } end
        b:SetParent(holder)
    end
end

local function layoutRow(info, holder, x0, y0, size, pitch, vertical, kind)
    local btns = buttonsOf(info)
    for i, b in ipairs(btns) do
        reparent(b, holder)
        local w = num(b:GetWidth()) or size
        local sc = size / (w > 0 and w or size)
        if abs((num(b:GetScale()) or 1) - sc) > 1e-4 then b:SetScale(sc) end
        local x = (i - 1) * pitch
        clearPoints(b)
        b:SetPoint("BOTTOMLEFT", holder, "BOTTOMLEFT", x / sc, 0)
        skinButton(b, kind)
    end
    return #btns
end

local function layoutInner()
    if not Build() then return nil, "main action bar not found" end
    local ui = UIParent
    local W, H = num(ui:GetWidth()) or 0, num(ui:GetHeight()) or 0
    if W < 100 or H < 100 then return nil, "UIParent has no size yet" end
    local ue = num(ui:GetEffectiveScale()) or 1
    -- the 1024-wide strip spans the screen (no gryphon end caps); on very wide pictures don't grow
    -- taller than a 16:10 picture of the same height would allow
    local k = W / G.W
    local kMax = (H * 1.6) / G.W
    if k > kMax then k = kMax end
    local bs = num(ns.db and ns.db.barScale) or 1
    if bs < 0.5 then bs = 0.5 end
    if bs < 1 then k = k * bs end
    if not (finite(k) and k >= MIN_K and k <= MAX_K) then return nil, "invalid strip scale " .. tostring(k) end
    local X0 = (W - G.W * k) / 2
    geo.k, geo.X0, geo.W, geo.H = k, X0, W, H

    hideModernArt()

    -- holders (our frames, children of Blizzard's bar frames for secure visibility)
    for _, h in pairs(holders) do h:SetScale(ue * k) end
    local mh = holders.main
    mh:SetSize(G.W, G.H)
    place(mh, ui, X0 / k, 0)
    filler:ClearAllPoints()
    filler:SetPoint("BOTTOMLEFT", ui, "BOTTOMLEFT", 0, 0)
    filler:SetPoint("BOTTOMRIGHT", ui, "BOTTOMRIGHT", 0, 0)
    filler:SetHeight(G.artH)
    filler.t:SetTexCoord(0, W / k / 150, 0, G.artH / 150)
    filler:SetShown(X0 > 0.5)
    local mbar = F("MainActionBar") or F("MainMenuBar")
    if mbar and mbar.EnableMouse then mbar:EnableMouse(false) end

    -- main bar: 12 slots + slots 13-14 (Blizzard's Right Bar buttons 1-2: their own action slots and
    -- key bindings "Right Action Bar 1/2"; they do not page), page arrows + number after them
    layoutRow(BARS[1], mh, G.x1, G.y1, G.btn, G.pitch, nil, "main")
    local mainBtns = buttonsOf(BARS[1])
    for j = 1, EXTRA do
        local b = F("MultiBarRightButton" .. j)
        if b then
            reparent(b, mh)
            local w = num(b:GetWidth()) or G.btn
            local sc = G.btn / (w > 0 and w or G.btn)
            if abs((num(b:GetScale()) or 1) - sc) > 1e-4 then b:SetScale(sc) end
            skinButton(b, "main")
            mainBtns[#mainBtns + 1] = b
        end
    end
    for i, b in ipairs(mainBtns) do
        clearPoints(b)
        local sc = num(b:GetScale()) or 1
        b:SetPoint("BOTTOMLEFT", mh, "BOTTOMLEFT", (G.x1 + (i - 1) * G.pitch) / sc, G.y1 / sc)
    end
    local page = mbar and mbar.ActionBarPageNumber
    if type(page) == "table" then
        if page:GetParent() ~= mh then moved[page] = moved[page] or { parent = page:GetParent(), scale = num(page:GetScale()) or 1 }; page:SetParent(mh) end
        page:SetScale(1)
        page:SetFrameLevel(mh:GetFrameLevel() + 6)
        place(page, mh, 0, 0)
        page:SetSize(G.W, G.H)
        local up, dn, txt = page.UpButton, page.DownButton, page.Text
        for _, e in ipairs({ { up, G.upX, G.upY, "upU", "upD", "upH", "upX" }, { dn, G.dnX, G.dnY, "dnU", "dnD", "dnH", "dnX" } }) do
            local btn = e[1]
            if type(btn) == "table" then
                btn:ClearAllPoints()
                btn:SetSize(32, 32)
                btn:SetPoint("CENTER", page, "BOTTOMLEFT", e[2], e[3])
                local n, okN = tex(e[4])
                if okN then
                    pcall(btn.SetNormalTexture, btn, n)
                    pcall(btn.SetPushedTexture, btn, (tex(e[5])))
                    pcall(btn.SetHighlightTexture, btn, (tex(e[6])), "ADD")
                    pcall(btn.SetDisabledTexture, btn, (tex(e[7])))
                    pcall(btn.SetHitRectInsets, btn, 6, 6, 7, 7)
                end
            end
        end
        if type(txt) == "table" then
            txt:ClearAllPoints(); txt:SetPoint("CENTER", page, "BOTTOMLEFT", G.pageX, G.pageY)
            setFont(txt, FONT.page, 1, 0.82, 0)
        end
    end

    -- row 2: bar 2 at the left edge, bar 3 at the right edge (gap in the middle)
    local stackTop = G.H
    for _, key in ipairs({ "bar2", "bar3" }) do
        local info = (key == "bar2") and BARS[2] or BARS[3]
        local h, bar = holders[key], blizzBar(info)
        if h then
            local n = #buttonsOf(info)
            local w = n * G.pitch - (G.pitch - G.btn)
            h:SetSize(max(w, 1), G.btn)
            place(h, ui, (X0 + ((key == "bar2") and G.row2L or (G.row2R - w)) * k) / k, G.row2Y)
            layoutRow(info, h, 0, 0, G.btn, G.pitch, nil, "multi")
            if bar and shown(bar) then stackTop = max(stackTop, G.row2Y + G.btn) end
        end
    end
    -- stance / possess / pet above bar 2 on the left
    local rowY = stackTop + G.stanceGap
    local x = G.stanceX
    for _, key in ipairs({ "stance", "possess", "pet" }) do
        local info
        for _, i2 in ipairs(BARS) do if i2.key == key then info = i2 end end
        local h, bar = holders[key], blizzBar(info)
        if h then
            local cnt = 0
            for _, b in ipairs(buttonsOf(info)) do if shown(b) then cnt = cnt + 1 end end
            local n = #buttonsOf(info)
            h:SetSize(max(1, n * G.smallPitch), G.small)
            place(h, ui, (X0 + x * k) / k, rowY)
            layoutRow(info, h, 0, 0, G.small, G.smallPitch, nil, "small")
            if bar and shown(bar) and key ~= "possess" then
                x = x + max(cnt, 1) * G.smallPitch + 10
                stackTop = max(stackTop, rowY + G.small)
            end
        end
    end
    geo.stackTop = stackTop

    -- micro menu + bags into the classic slots
    local micro, bags = F("MicroMenuContainer") or F("MicroMenu"), F("BagsBar")
    local menu = F("MicroMenu")
    if micro and shown(micro) and (not menu or menu == micro or menu:GetParent() == micro) then
        local mw, mhh = num(micro:GetWidth()) or 0, num(micro:GetHeight()) or 0
        if mw > 2 then
            local sc = min((G.microR - G.microL) / mw, (G.artH - 4) / max(mhh, 1)) * k
            setScale(micro, sc); scaledByUs[micro] = true
            clearPoints(micro)
            setPoint(micro, "BOTTOMLEFT", ui, "BOTTOMLEFT", (X0 + G.microL * k) / sc, (G.microY * k) / sc)
        end
    end
    if bags and shown(bags) then
        local bw, bh = num(bags:GetWidth()) or 0, num(bags:GetHeight()) or 0
        if bw > 2 then
            local sc = min((G.bagsR - G.bagsL) / bw, G.bagsH / max(bh, 1)) * k
            setScale(bags, sc); scaledByUs[bags] = true
            clearPoints(bags)
            setPoint(bags, "BOTTOMRIGHT", ui, "BOTTOMLEFT", (X0 + G.bagsR * k) / sc, (G.bagsY * k) / sc)
            for _, n in ipairs({ "MainMenuBarBackpackButton", "CharacterBag0Slot", "CharacterBag1Slot", "CharacterBag2Slot",
                                 "CharacterBag3Slot", "CharacterReagentBag0Slot", "KeyRingButton" }) do
                local b = F(n)
                if b then
                    skinButton(b, "bag")
                    if n == "MainMenuBarBackpackButton" and b.icon then
                        local bp = tex("backpack")
                        if bp then pcall(b.icon.SetTexture, b.icon, bp) end
                    end
                end
            end
        end
    end

    skinAllMicro()

    -- right-side vertical bars: parked unless ns.db.rightBars
    local wantRight = ns.db and ns.db.rightBars and true or false
    for _, n in ipairs({ "MultiBarRight", "MultiBarLeft" }) do
        local bar = F(n)
        if bar then
            if not wantRight then
                if bar:GetParent() ~= hider then moved[bar] = moved[bar] or { parent = bar:GetParent() }; bar:SetParent(hider) end
            elseif moved[bar] and bar:GetParent() == hider then
                bar:SetParent(moved[bar].parent or UIParent)
                moved[bar] = nil
            end
        end
    end

    -- Blizzard's bottom-managed frames (cast bar, swing timer, extra action button) sit above its own
    -- (unscaled) idea of the bar stack: scale that container so it clears our strip stack
    local cont = F("BottomManagedFrameContainer")
    if cont then
        local okp, _, _, _, _, y = pcall(cont.GetPoint, cont, 1)
        local V = okp and num(y) or nil
        if V and V > 10 then
            local row2Top = G.row2Y + G.btn
            local want = (row2Top + 6) * k
            local kc = max(1, min(1.5, want / V))
            if abs((num(cont:GetScale()) or 1) - kc) > 1e-3 then cont:SetScale(kc) end
            scaledByUs[cont] = true
        end
    end

    -- chat above the whole stack with a one-button gap
    local obstacles = { { 0, 0, W, stackTop * k } }
    applyChat(obstacles, G.btn * k)

    if xp then UpdateXP() end
    S.applies = S.applies + 1
    S.everManaged = true
    return true
end

---------------------------------------------------------------------------------------------------
-- XP / reputation (classic colours, exhaustion tick, max-level art)
---------------------------------------------------------------------------------------------------
local function call(fn, ...)
    if type(fn) ~= "function" then return nil end
    local ok, a, b, c, d, e = pcall(fn, ...)
    if ok then return a, b, c, d, e end
end
local function atMaxLevel()
    if call(_G.IsXPUserDisabled) then return true end
    local gru = _G.GameRulesUtil
    local r = type(gru) == "table" and call(gru.IsPlayerAtEffectiveMaxLevel)
    if r ~= nil and r ~= false then return true end
    local lvl = num(call(_G.UnitLevel, "player"))
    local cap = num(call(_G.GetMaxLevelForPlayerExpansion)) or num(call(_G.GetMaxPlayerLevel))
    if lvl and cap then return lvl >= cap end
    return false
end
local function xpState()
    if not atMaxLevel() then
        local cur, mx = num(call(_G.UnitXP, "player")), num(call(_G.UnitXPMax, "player"))
        if cur and mx and mx > 0 then return "xp", cur, mx, num(call(_G.GetXPExhaustion)) or 0 end
    end
    local R = _G.C_Reputation
    if R and type(R.GetWatchedFactionData) == "function" then
        local d = call(R.GetWatchedFactionData)
        if type(d) == "table" and d.name then
            local lo, hi = num(d.currentReactionThreshold) or 0, num(d.nextReactionThreshold) or 1
            local st = num(d.currentStanding) or lo
            local maxv, val = hi - lo, st - lo
            if maxv <= 0 then maxv, val = 1, 1 end
            return "rep", val, maxv, 0, d.name, num(d.reaction)
        end
    end
    return nil
end
function UpdateXP()
    if not xp then return end
    local kind, cur, mx, rested, name, reaction = xpState()
    for i = 1, 4 do art.max[i]:SetShown(kind ~= "xp" and kind ~= "rep") end
    if not kind then xp:Hide(); return end
    cur = max(0, min(cur, mx))
    xp:SetMinMaxValues(0, mx)
    xp:SetValue(cur)
    xp.tick:Hide()
    if kind == "xp" then
        local on = rested > 0
        local c = on and RESTED_COLOR or XP_COLOR
        xp:SetStatusBarColor(c[1], c[2], c[3], 1)
        xp.rest:SetMinMaxValues(0, mx)
        xp.rest:SetValue(min(mx, cur + rested))
        xp.rest:SetShown(on)
        if on then
            xp.tick:ClearAllPoints()
            xp.tick:SetPoint("CENTER", xp, "LEFT", G.W * min(1, (cur + rested) / mx), 0)
            xp.tick:Show()
        end
        local txt = format("XP %d/%d (%d%%)", floor(cur + 0.5), floor(mx + 0.5), floor(cur / mx * 100 + 0.5))
        if on then txt = txt .. "  Rested " .. floor(rested + 0.5) end
        xp.text:SetText(txt)
    else
        local col = _G.FACTION_BAR_COLORS and reaction and _G.FACTION_BAR_COLORS[reaction]
        local r, g, b = 0, 0.6, 0.1
        if type(col) == "table" then r, g, b = num(col.r) or r, num(col.g) or g, num(col.b) or b end
        xp:SetStatusBarColor(r, g, b, 1)
        xp.rest:Hide()
        xp.text:SetText(format("%s %d/%d (%d%%)", tostring(name), floor(cur), floor(mx), floor(cur / mx * 100 + 0.5)))
    end
    xp.text:SetShown(xp.hover and true or false)
    xp:Show()
end

---------------------------------------------------------------------------------------------------
-- fail safe: hand everything back to Blizzard
---------------------------------------------------------------------------------------------------
local function restoreBlizzard()
    if inCombat() then S.restorePending = true; return end
    S.restorePending = false
    applying = true
    for f, rec in pairs(moved) do
        pcall(function()
            local p = rec.parent
            if p then f:SetParent(p) end
            if rec.scale then f:SetScale(rec.scale) end
            if f.container and p == f.container then f:ClearAllPoints(); f:SetPoint("CENTER", p, "CENTER") end
        end)
        moved[f] = nil
    end
    for f in pairs(scaledByUs) do pcall(setScale, f, 1); scaledByUs[f] = nil end
    for _, h in pairs(holders) do pcall(h.Hide, h) end
    local mbar = F("MainActionBar") or F("MainMenuBar")
    if mbar and mbar.EnableMouse then pcall(mbar.EnableMouse, mbar, true) end
    local page = mbar and mbar.ActionBarPageNumber
    if type(page) == "table" then
        pcall(function()
            page:ClearAllPoints(); page:SetPoint("BOTTOMRIGHT", mbar, "BOTTOMLEFT", -4, 9)
            for _, e in ipairs({ { page.UpButton, 10 }, { page.DownButton, -10 } }) do
                if e[1] then e[1]:ClearAllPoints(); e[1]:SetPoint("CENTER", page, "CENTER", 0, e[2]); e[1]:SetSize(17, 14) end
            end
            if page.Text then page.Text:ClearAllPoints(); page.Text:SetPoint("CENTER", page, "CENTER", -1, 0) end
        end)
    end
    local function rel(r) if type(r) == "string" then return _G[r] end return r end
    for _, f in ipairs({ F("MicroMenuContainer"), F("BagsBar") }) do
        local a = f and type(f.systemInfo) == "table" and f.systemInfo.anchorInfo
        if type(a) == "table" and rel(a.relativeTo) then
            pcall(function()
                clearPoints(f)
                setPoint(f, a.point, rel(a.relativeTo), a.relativePoint, (num(a.offsetX) or 0), (num(a.offsetY) or 0))
            end)
        end
    end
    restoreChat()
    pcall(restoreMicro)
    applying = false
end

local function cleanupOurs()
    for _, h in pairs(holders) do pcall(h.Hide, h) end
    pcall(restoreArt)
    local mgr = F("StatusTrackingBarManager")
    if mgr then pcall(mgr.Show, mgr) end
    for _, d in pairs(skinned) do if d.bg then pcall(d.bg.Hide, d.bg) end end
end

function failSafe(reason)
    S.failed = tostring(reason or "unknown error")
    S.managing = false
    pcall(cleanupOurs)
    pcall(restoreBlizzard)
    if not S.printedFail then
        S.printedFail = true
        say("the retro action bar ran into a problem and handed the bars back to Blizzard (" .. S.failed
            .. "). |cffffd100/crt bars|r for details; toggling RETRO ACTION BAR retries.")
    end
end

local function checkResult()
    local mh = holders.main
    local mbar = F("MainActionBar") or F("MainMenuBar")
    if not mh or not mbar or not shown(mbar) then return true end
    local W, H = geo.W or 0, geo.H or 0
    local l, b, w, h = uiRect(ActionButton1 or mh)
    if not l then return false, "main bar has no position" end
    if not (l >= -2 and b >= -2 and l + w <= W + 2 and b + h <= H + 2 and w > 4 and h > 4) then
        return false, format("main bar off screen (%.0f,%.0f %.0fx%.0f)", l, b, w, h)
    end
    return true
end

local function runApply()
    if not S.managing then return end
    if inCombat() then S.pending = true; return end
    if applying then return end
    applying = true
    for _, h in pairs(holders) do h:Show() end
    local ok, res, why = xpcall(layoutInner, function(m) report(m); return m end)
    applying = false
    S.pending = false
    if not ok then return failSafe(res) end
    if not res then return failSafe(why) end
    local good, err = checkResult()
    if not good then failSafe(err) end
end

function Schedule(delay)
    if not S.managing then return end
    if inCombat() then S.pending = true; return end
    if S.scheduled then return end
    S.scheduled = true
    local function go() S.scheduled = false; runApply() end
    if C_Timer and C_Timer.After then C_Timer.After(delay or 0, go) else go() end
end

local function wanted()
    local db = ns.db
    return (db and db.enabled ~= false and db.actionbar ~= false) and true or false
end

local function installHooks()
    local em = F("EditModeManagerFrame")
    if em then
        hookOnce(em, "UpdateLayoutInfo", onBlizzardMoved)
        hookOnce(em, "ExitEditMode", onBlizzardMoved)
        hookOnce(em, "EnterEditMode", function() if S.managing then restoreChat() end end)
    end
    for _, f in ipairs({ F("MicroMenuContainer"), F("BagsBar"), F("ChatFrame1") }) do
        if f then hookOnce(f, "SetPoint", onBlizzardMoved); hookOnce(f, "SetScale", onBlizzardMoved) end
    end
    local menu = F("MicroMenu")
    if menu then hookOnce(menu, "ResetMicroMenuPosition", onBlizzardMoved) end
    local bags = F("BagsBar")
    if bags then hookOnce(bags, "Layout", onBlizzardMoved) end
    local mbar = F("MainActionBar") or F("MainMenuBar")
    if mbar then hookOnce(mbar, "EditModeSetScale", onBlizzardMoved) end
    for _, info in ipairs(BARS) do
        local bar = blizzBar(info)
        if bar then
            hookScriptOnce(bar, "OnShow", onBlizzardMoved)
            hookScriptOnce(bar, "OnHide", onBlizzardMoved)
            hookOnce(bar, "UpdateGridLayout", onBlizzardMoved)    -- Blizzard re-anchoring its buttons
        end
    end
    local right = F("MultiBarRight")                             -- lends buttons 1-2 to main slots 13-14
    if right then hookOnce(right, "UpdateGridLayout", onBlizzardMoved) end
    if _G.FCF_StopDragging then pcall(hooksecurefunc, "FCF_StopDragging", onBlizzardMoved) end
    if type(_G.LoadMicroButtonTextures) == "function" and not S.hookedLMBT then
        S.hookedLMBT = pcall(hooksecurefunc, "LoadMicroButtonTextures", function(b) if S.managing then skinMicro(b) end end)
    end
end

local function startManaging()
    if not Build() then
        S.failed = "Blizzard's main action bar was not found"
        say("the retro action bar could not start (" .. S.failed .. ") - Blizzard's bars stay as they are.")
        return
    end
    S.managing = true
    installHooks()
    runApply()
end

local function stopManaging()
    S.managing = false
    pcall(cleanupOurs)
    pcall(restoreBlizzard)
    if S.everManaged and not S.printedOff then
        S.printedOff = true
        say("retro action bar off - type |cffffd100/reload|r to fully restore Blizzard's bar layout.")
    end
end

local function UpdateState()
    local want = wanted() and S.armed and not S.failed
    if want and not S.managing then startManaging()
    elseif not want and S.managing then stopManaging()
    elseif want then Schedule() end
end

---------------------------------------------------------------------------------------------------
-- public API
---------------------------------------------------------------------------------------------------
function AB:Refresh()
    S.failed = nil
    UpdateState()
    if S.managing then runApply() end
end
function AB:IsManaging() return S.managing end

function AB:Debug()
    local function line(...) say(...) end
    local mbar = F("MainActionBar") or F("MainMenuBar")
    line(format("action bars: mode=classic-14 managing=%s failed=%s combat=%s pending=%s applies=%d",
        tostring(S.managing), tostring(S.failed), tostring(inCombat()), tostring(S.pending), S.applies))
    line(format("UIParent %.1fx%.1f k=%.3f X0=%.1f stackTop=%.1f chatShift=%.1f page=%s",
        geo.W or -1, geo.H or -1, geo.k or -1, geo.X0 or -1, geo.stackTop or -1, geo.chatDy or 0,
        tostring(mbar and mbar:GetAttribute("actionpage"))))
    local artInfo = {}
    for _, key in ipairs({ "nightelf", "dwarf", "fill", "tick", "normal", "upU", "microHi", "backpack" }) do
        local _, ok = tex(key)
        artInfo[#artInfo + 1] = key .. "=" .. (ok and "classic" or "fallback")
    end
    line("art: " .. table.concat(artInfo, " "))
    for _, info in ipairs(BARS) do
        local bar, h = blizzBar(info), holders[info.key]
        local btns = buttonsOf(info)
        local inUs = 0
        for _, b in ipairs(btns) do if h and b:GetParent() == h then inUs = inUs + 1 end end
        local l, b2 = uiRect(h)
        line(format("  %s (%s): %s shown=%s buttons=%d in-strip=%d at %s", info.key, info.bar,
            bar and "found" or "MISSING", tostring(shown(bar)), #btns, inUs, l and format("%.0f,%.0f", l, b2) or "-"))
    end
    local ex = {}
    for j = 1, EXTRA do
        local b = F("MultiBarRightButton" .. j)
        ex[#ex + 1] = format("%d:%s", 12 + j, b and ((holders.main and b:GetParent() == holders.main) and "in-strip" or "elsewhere") or "MISSING")
    end
    line("  main slots 13-14 (MultiBarRightButton1-" .. EXTRA .. "): " .. table.concat(ex, " "))
    for _, n in ipairs({ "MultiBarRight", "MultiBarLeft", "MicroMenuContainer", "BagsBar", "ChatFrame1", "BottomManagedFrameContainer" }) do
        local f = F(n)
        local l, b, w, h = uiRect(f)
        line(format("  %s: %s parent=%s scale=%.2f rect=%s", n, f and "found" or "MISSING", f and frameName(f:GetParent()) or "-",
            f and (num(f:GetScale()) or -1) or -1, l and format("%.0f,%.0f %.0fx%.0f", l, b, w, h) or "-"))
    end
    local keys = {}
    for _, c in ipairs({ "ACTIONBUTTON1", "ACTIONBUTTON12", "MULTIACTIONBAR1BUTTON1", "MULTIACTIONBAR2BUTTON1" }) do
        local k1 = GetBindingKey and GetBindingKey(c)
        keys[#keys + 1] = c .. "=" .. tostring(k1)
    end
    line("bindings (drive Blizzard's own buttons, now in our strip): " .. table.concat(keys, " "))
end

---------------------------------------------------------------------------------------------------
-- events
---------------------------------------------------------------------------------------------------
local ev = CreateFrame("Frame")
local XP_EVENTS = { PLAYER_XP_UPDATE = true, UPDATE_EXHAUSTION = true, PLAYER_LEVEL_UP = true, PLAYER_LEVEL_CHANGED = true,
                    PLAYER_UPDATE_RESTING = true, UPDATE_FACTION = true, ENABLE_XP_GAIN = true, DISABLE_XP_GAIN = true }
for _, e in ipairs({ "PLAYER_ENTERING_WORLD", "PLAYER_REGEN_ENABLED", "PLAYER_REGEN_DISABLED", "UI_SCALE_CHANGED",
                     "DISPLAY_SIZE_CHANGED", "EDIT_MODE_LAYOUTS_UPDATED", "CVAR_UPDATE", "UPDATE_SHAPESHIFT_FORMS",
                     "PLAYER_XP_UPDATE", "UPDATE_EXHAUSTION", "PLAYER_LEVEL_UP", "PLAYER_LEVEL_CHANGED",
                     "PLAYER_UPDATE_RESTING", "UPDATE_FACTION", "ENABLE_XP_GAIN", "DISABLE_XP_GAIN" }) do
    pcall(ev.RegisterEvent, ev, e)
end
ev:SetScript("OnEvent", function(_, event, arg1)
    if XP_EVENTS[event] then
        if S.managing then pcall(UpdateXP) end
        if event == "PLAYER_LEVEL_UP" and C_Timer then C_Timer.After(0.3, function() if S.managing then pcall(UpdateXP) end end) end
        return
    end
    if event == "PLAYER_ENTERING_WORLD" then
        S.armed = true
        if C_Timer and C_Timer.After then
            C_Timer.After(0.1, function() pcall(UpdateState) end)
            C_Timer.After(1.0, function() if S.managing then Schedule() end end)
        else
            pcall(UpdateState)
        end
    elseif event == "PLAYER_REGEN_ENABLED" then
        if S.restorePending and not S.managing then pcall(restoreBlizzard) end
        if S.pending and S.managing then runApply() end
    elseif event == "PLAYER_REGEN_DISABLED" then
        if (S.pending or S.scheduled) and S.managing and not inCombat() then runApply() end
    elseif event == "CVAR_UPDATE" then
        local n = type(arg1) == "string" and arg1:lower() or ""
        if (n == "uiscale" or n == "useuiscale") and S.managing then Schedule() end
    elseif S.managing then
        Schedule()
    end
end)

ns.RegisterCallback("INIT", function() pcall(UpdateState) end)
ns.RegisterCallback("WORLD_READY", function() S.armed = true end)
ns.RegisterCallback("LAYOUT", function() if S.managing then Schedule() end end)
ns.RegisterCallback("SETTINGS", function(key)
    if key == nil or key == "actionbar" or key == "barScale" or key == "enabled" or key == "rightBars" then
        if key ~= nil then S.failed = nil end
        UpdateState()
    end
end)
ns.RegisterCallback("ENABLED", function() UpdateState() end)
