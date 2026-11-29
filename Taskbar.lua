--[[ RetroCRT - Taskbar.lua
     A 1:1 Windows XP (Luna blue) taskbar along the bottom of the picture: the game is a window on
     an XP desktop. Core reserves L.taskbarPx (30 px of a 768-line desktop, scaled to the tube)
     under UIParent and the cropped 3D view, so the UI and the world end on top of the taskbar.

       [start] [ (W) World of Warcraft ]  . . .  | (!) (^) (MSN) (vol)  21:26 |

     * start: the real XP start bitmap; hover brightens, press darkens (and stays pressed while the
       Start menu is open); click = the XP Start menu (StartMenu.lua; falls back to the RetroCRT
       on-screen menu /crt). Tooltip "Click here to begin".
     * task buttons: the game (WoW's own icon from Wow.exe + title) and every open WM.lua window,
       XP Luna states (active = sunken dark blue, inactive = raised, hover, pressed, orange flashing
       for win:Flash), shrinking when many; click = activate / minimize / restore (the game's
       minimize shows the XP desktop), right-click = the window menu.
     * notification area: security alert, safely remove hardware, MSN Messenger, volume, and the
       clock (local PC time; 24 h when the game clock is set to 24 h). Hover = XP tooltip (pale yellow,
       Tahoma, after 0.5 s); the clock's tooltip is the long date.
     Drawn "on the tube": strata TOOLTIP, levels 8700-8720 - under the OSD (8800), screensaver
     (8900), power saving (8950) and every CRT layer (ns.screen 9100+), so scanlines, mask, glare and
     the power-off blackout apply to it like to the rest of the picture.
     Setting db.taskbar (WINDOWS XP BAR, INTERFACE group, a layout key). Media: Media/xp_*.tga
     (tools/build_xp_assets.py) and Media/xp_font/tahoma.ttf. ]]

local ADDON, ns = ...

local Taskbar = {}
ns.Taskbar = Taskbar

local floor, max, min = math.floor, math.max, math.min
local tonumber, pcall = tonumber, pcall

local MEDIA = ns.MEDIA or "Interface\\AddOns\\RetroCRT\\Media\\"
local FONT = MEDIA .. "xp_font\\tahoma.ttf"
local LEVEL = 8700

-- XP geometry, in pixels of the XP desktop (k converts them to root units)
local BAR_H = 30
local START_W = 106 * BAR_H / 34          -- the start bitmap is 106x34, drawn 30 high
local BTN_X = START_W + 6                 -- first task button
local BTN_W, BTN_H, BTN_Y = 160, 22, 4    -- y = from the top of the bar
local BTN_ICON_X, BTN_TEXT_X, BTN_PAD_R = 8, 27, 8
local ICON = 16
local FONT_PX = 11
local TRAY_PAD_L, TRAY_GAP, TRAY_CLOCK_GAP, TRAY_PAD_R = 11, 6, 9, 9
local TIP_PAD_X, TIP_H = 4, 19

local C = {
    focus      = { 0x1e / 255, 0x52 / 255, 0xb7 / 255 },
    focusHover = { 0x35 / 255, 0x76 / 255, 0xf3 / 255 },
    trayEdge   = { 0x10 / 255, 0x42 / 255, 0xaf / 255 },
    trayLight  = { 0x18 / 255, 0xbb / 255, 0xff / 255 },
    tipBg      = { 1, 1, 0xe1 / 255 },
}

-- tray icons: atlas cell in xp_icons.tga (128x32) and tooltip, left to right
local ICONS = {
    { key = "security", x = 104, y = 8, s = 16, tip = "Your computer might be at risk" },
    { key = "usb",      x = 72,  y = 8, s = 16, tip = "Safely Remove Hardware" },
    { key = "msn",      x = 0,   y = 0, s = 32, tip = "MSN Messenger" },
    { key = "volume",   x = 40,  y = 8, s = 16, tip = "Volume" },
}

local bar, start, btn, tray, clock, tip
local built = false
local pendingTray = {}   -- key -> { click = fn, tip = text|fn, tex = { file, l, r, t, b } } (API below)
local applyPending        -- defined with the API below
local k = 1

---------------------------------------------------------------------------------------------------
-- helpers
---------------------------------------------------------------------------------------------------
-- Tahoma, else the game's Arial Narrow / standard font; always leaves the FontString with a font
-- (SetText on a FontString without one is a Lua error)
local badFont = false
local function SetFont(fs, size)
    if not badFont then
        local ok, res = pcall(fs.SetFont, fs, FONT, size, "")
        if ok and res ~= false and fs:GetFont() then return end
        badFont = true        -- font file not loaded (e.g. added without a client restart): fall back
    end
    local ok, res = pcall(fs.SetFont, fs, "Fonts\\ARIALN.TTF", size, "")
    if not (ok and res ~= false and fs:GetFont()) then
        pcall(fs.SetFont, fs, STANDARD_TEXT_FONT or "Fonts\\FRIZQT__.TTF", size, "")
    end
end

local function Color(t, c, a)
    t:SetColorTexture(c[1], c[2], c[3], a or 1)
end

local function Rect(parent, layer, sub, c, a)
    local t = parent:CreateTexture(nil, layer, nil, sub or 0)
    Color(t, c, a)
    return t
end

local function ClockText()
    local ok, mil = false, false
    if GetCVarBool then ok, mil = pcall(GetCVarBool, "timeMgrUseMilitaryTime") end
    if ok and mil then return date("%H:%M") end
    local h = tonumber(date("%H")) or 0
    local suffix = (h >= 12) and "PM" or "AM"
    h = h % 12
    if h == 0 then h = 12 end
    return h .. ":" .. date("%M") .. " " .. suffix
end

local function LongDate()
    return date("%A, %B ") .. (tonumber(date("%d")) or 1) .. date(", %Y")
end

---------------------------------------------------------------------------------------------------
-- XP tooltip: pale yellow box, 1 px black frame, Tahoma, shown after 0.5 s over the item
---------------------------------------------------------------------------------------------------
local tipOwner, tipToken = nil, 0

local function HideTip()
    tipOwner = nil
    tipToken = tipToken + 1
    if tip then tip:Hide() end
end

local function ShowTipNow(owner)
    local text = owner.tip
    if type(text) == "function" then text = text() end
    if not text then return end
    SetFont(tip.text, FONT_PX * k)
    tip.text:SetText(text)
    local w = tip.text:GetStringWidth() + 2 * TIP_PAD_X * k
    tip:SetSize(w, TIP_H * k)
    tip:ClearAllPoints()
    -- above the item, kept inside the picture (right-aligned for the tray)
    if owner.tipRight then
        tip:SetPoint("BOTTOMRIGHT", owner, "TOPRIGHT", 0, 3 * k)
    else
        tip:SetPoint("BOTTOMLEFT", owner, "TOPLEFT", 0, 3 * k)
    end
    tip:Show()
end

local function OnEnterTip(owner)
    tipOwner = owner
    tipToken = tipToken + 1
    local my = tipToken
    if C_Timer and C_Timer.After then
        C_Timer.After(0.5, function()
            if my == tipToken and tipOwner == owner and owner:IsVisible() then ShowTipNow(owner) end
        end)
    else
        ShowTipNow(owner)
    end
end

---------------------------------------------------------------------------------------------------
-- task buttons (the game + every open WM window): XP Luna states as in the winXP clone's
-- Footer (.footer__window): unfocused #3C81F3 raised, hover #53A3FF, focused / pressed #1E52B7
-- sunken, flashing orange (FlashWindowEx: blinks, then stays orange until activated)
---------------------------------------------------------------------------------------------------
local TB = {
    cover      = { 0x3c / 255, 0x81 / 255, 0xf3 / 255 },
    coverHover = { 0x53 / 255, 0xa3 / 255, 0xff / 255 },
    focus      = C.focus,
    focusHover = C.focusHover,
    flash      = { 0xf2 / 255, 0x9e / 255, 0x29 / 255 },
    flashHover = { 0xfb / 255, 0xb4 / 255, 0x4c / 255 },
}

local function NewTaskButton(parent)
    local b = CreateFrame("Button", nil, parent)
    b:SetFrameLevel(LEVEL + 2)
    b:RegisterForClicks("LeftButtonUp", "RightButtonUp")
    b.bg = Rect(b, "BACKGROUND", 0, TB.cover)
    b.bg:SetAllPoints(b)
    b.edges = {}
    for i = 1, 4 do b.edges[i] = Rect(b, "BORDER", 0, { 0, 0, 0 }, 0.22) end
    b.shade = Rect(b, "BORDER", 1, { 0, 0, 0 }, 0.45)           -- focused: dark left edge
    b.lightT = Rect(b, "BORDER", 1, { 1, 1, 1 }, 0.22)          -- raised: light top / left
    b.lightL = Rect(b, "BORDER", 1, { 1, 1, 1 }, 0.16)
    b.darkR = Rect(b, "BORDER", 1, { 0, 0, 0 }, 0.30)           -- raised: dark right edge
    b.glint = Rect(b, "BORDER", 2, { 1, 1, 1 }, 0.35)           -- the little top-left highlight
    b.icon = b:CreateTexture(nil, "ARTWORK")
    b.text = b:CreateFontString(nil, "OVERLAY")
    SetFont(b.text, FONT_PX)                 -- a FontString needs a font before SetText
    b.text:SetJustifyH("LEFT")
    b.text:SetWordWrap(false)
    b.text:SetShadowOffset(0, 0)
    b.text:SetTextColor(1, 1, 1, 1)
    b.text:SetText("")
    b.tipRight = false
    b:SetScript("OnEnter", function(self) self.over = true; self:Paint(); OnEnterTip(self) end)
    b:SetScript("OnLeave", function(self) self.over = false; self.down = false; self:Paint(); HideTip() end)
    b:SetScript("OnMouseDown", function(self, mouse) if mouse == "LeftButton" then self.down = true; self:Paint() end end)
    b:SetScript("OnMouseUp", function(self) self.down = false; self:Paint() end)
    -- state: "focus" | "cover" | "flash" | "flashOff"
    function b:Paint()
        local s = self.state or "cover"
        local sunk = (s == "focus") or (self.down and self.over)
        local col
        if self.down and self.over then col = TB.focus
        elseif s == "focus" then col = self.over and TB.focusHover or TB.focus
        elseif s == "flash" then col = self.over and TB.flashHover or TB.flash
        else col = self.over and TB.coverHover or TB.cover end
        Color(self.bg, col)
        for i = 1, 4 do self.edges[i]:SetShown(sunk) end
        self.shade:SetShown(sunk)
        self.lightT:SetShown(not sunk)
        self.lightL:SetShown(not sunk)
        self.darkR:SetShown(not sunk)
        self.glint:SetShown(not sunk)
    end
    return b
end

local function LayoutTaskButton(b, w)
    local one = max((ns.layout and ns.layout.px) or 1, k * 0.5)
    b:SetSize(w, BTN_H * k)
    local e = b.edges
    e[1]:ClearAllPoints(); e[1]:SetPoint("TOPLEFT", b); e[1]:SetPoint("TOPRIGHT", b); e[1]:SetHeight(one)
    e[2]:ClearAllPoints(); e[2]:SetPoint("BOTTOMLEFT", b); e[2]:SetPoint("BOTTOMRIGHT", b); e[2]:SetHeight(one)
    e[3]:ClearAllPoints(); e[3]:SetPoint("TOPLEFT", b); e[3]:SetPoint("BOTTOMLEFT", b); e[3]:SetWidth(one)
    e[4]:ClearAllPoints(); e[4]:SetPoint("TOPRIGHT", b); e[4]:SetPoint("BOTTOMRIGHT", b); e[4]:SetWidth(one)
    b.shade:ClearAllPoints()
    b.shade:SetPoint("TOPLEFT", b, "TOPLEFT", one, -one)
    b.shade:SetPoint("BOTTOMLEFT", b, "BOTTOMLEFT", one, one)
    b.shade:SetWidth(one)
    b.lightT:ClearAllPoints()
    b.lightT:SetPoint("TOPLEFT", b, "TOPLEFT", 0, 0)
    b.lightT:SetPoint("TOPRIGHT", b, "TOPRIGHT", -one, 0)
    b.lightT:SetHeight(one)
    b.lightL:ClearAllPoints()
    b.lightL:SetPoint("TOPLEFT", b, "TOPLEFT", 0, -one)
    b.lightL:SetPoint("BOTTOMLEFT", b, "BOTTOMLEFT", 0, 0)
    b.lightL:SetWidth(one)
    b.darkR:ClearAllPoints()
    b.darkR:SetPoint("TOPRIGHT", b, "TOPRIGHT", 0, 0)
    b.darkR:SetPoint("BOTTOMRIGHT", b, "BOTTOMRIGHT", 0, 0)
    b.darkR:SetWidth(one)
    b.glint:ClearAllPoints()
    b.glint:SetPoint("TOPLEFT", b, "TOPLEFT", one, -one)
    b.glint:SetSize(8 * k, one)
    b.icon:SetSize(ICON * k, ICON * k)
    b.icon:ClearAllPoints()
    b.icon:SetPoint("LEFT", b, "LEFT", BTN_ICON_X * k, 0)
    SetFont(b.text, FONT_PX * k)
    b.text:ClearAllPoints()
    b.text:SetPoint("LEFT", b, "LEFT", BTN_TEXT_X * k, 0)
    b.text:SetPoint("RIGHT", b, "RIGHT", -BTN_PAD_R * k, 0)
    local narrow = w < (BTN_TEXT_X + 12) * k
    b.text:SetShown(not narrow)
    if narrow then
        b.icon:ClearAllPoints()
        b.icon:SetPoint("CENTER", b, "CENTER", 0, 0)
    end
    local tw = b.text:GetStringWidth() or 0
    b.truncated = narrow or tw > (w - (BTN_TEXT_X + BTN_PAD_R) * k)
    b:Paint()
end

---------------------------------------------------------------------------------------------------
-- build
---------------------------------------------------------------------------------------------------
local function Build()
    if bar then return true end
    if not ns.root or not ns.screen then return false end

    bar = CreateFrame("Frame", nil, ns.root)
    bar:SetFrameStrata("TOOLTIP")
    bar:SetFrameLevel(LEVEL)
    bar:EnableMouse(false)
    bar:Hide()
    bar.bg = bar:CreateTexture(nil, "BACKGROUND")
    bar.bg:SetTexture(MEDIA .. "xp_bar")
    bar.bg:SetTexCoord(0, 1, 0, 30 / 32)
    bar.bg:SetAllPoints(bar)
    -- clicks on the taskbar never deactivate the focused XP window; right-click = the XP taskbar menu
    if ns.WM and ns.WM.RegisterShellFrame then ns.WM:RegisterShellFrame(bar) end
    bar:EnableMouse(true)
    bar:SetScript("OnMouseUp", function(_, mouse)
        if mouse == "RightButton" then Taskbar:BarMenu() end
    end)

    -- start button
    start = CreateFrame("Button", nil, bar)
    start:SetFrameLevel(LEVEL + 2)
    start:RegisterForClicks("LeftButtonUp")
    start.tex = start:CreateTexture(nil, "ARTWORK")
    start.tex:SetTexture(MEDIA .. "xp_start")
    start.tex:SetTexCoord(0, 106 / 128, 0, 34 / 64)
    start.tex:SetAllPoints(start)
    start.hl = start:CreateTexture(nil, "HIGHLIGHT")
    start.hl:SetTexture(MEDIA .. "xp_start")
    start.hl:SetTexCoord(0, 106 / 128, 0, 34 / 64)
    start.hl:SetAllPoints(start)
    start.hl:SetBlendMode("ADD")
    start.hl:SetAlpha(0.12)
    start.tip = "Click here to begin"
    local function StartTint(self)
        local down = self.down or Taskbar.startPressed
        self.tex:SetVertexColor(down and 0.80 or 1, down and 0.80 or 1, down and 0.80 or 1)
    end
    start:SetScript("OnMouseDown", function(self) self.down = true; StartTint(self) end)
    start:SetScript("OnMouseUp", function(self) self.down = false; StartTint(self) end)
    start:SetScript("OnEnter", OnEnterTip)
    start:SetScript("OnLeave", function(self) self.down = false; StartTint(self); HideTip() end)
    start:SetScript("OnClick", function()
        HideTip()
        -- the XP Start menu (StartMenu.lua); the RetroCRT menu is its Control Panel item
        local SM = ns.StartMenu
        if SM and SM.Toggle then
            local ok, err = pcall(SM.Toggle, SM)
            if ok then return end
            if ns.ReportError then ns.ReportError(err) end
        end
        if ns.OSD and ns.OSD.Toggle then ns.OSD:Toggle(true) end
    end)
    start.Tint = StartTint

    -- the game's own task button (the "World of Warcraft" window); window buttons follow it
    btn = NewTaskButton(bar)
    btn.icon:SetTexture(MEDIA .. "xp_wow")
    btn.icon:SetTexCoord(0, 1, 0, 1)
    btn.text:SetText("World of Warcraft")
    btn.isGame = true
    btn.tip = function() return btn.truncated and "World of Warcraft" or nil end
    btn:SetScript("OnClick", function(self, mouse)
        HideTip()
        local WM = ns.WM
        if not WM then return end
        if mouse == "RightButton" then
            Taskbar:GameMenu()
            return
        end
        if WM:IsDesktopShown() then
            WM:ShowDesktop(false)          -- restore (and activate) the game
        else
            WM:ShowDesktop(true)           -- minimize the game: the XP desktop shows ("go home")
        end
        Taskbar:RefreshTasks()
    end)

    -- notification area
    tray = CreateFrame("Frame", nil, bar)
    tray:SetFrameLevel(LEVEL + 1)
    tray.bg = tray:CreateTexture(nil, "BACKGROUND")
    tray.bg:SetTexture(MEDIA .. "xp_tray")
    tray.bg:SetTexCoord(0, 1, 0, 30 / 32)
    tray.bg:SetAllPoints(tray)
    tray.edge = Rect(tray, "BORDER", 0, C.trayEdge)
    tray.light = Rect(tray, "BORDER", 1, C.trayLight, 0.8)
    tray.icons, tray.byKey = {}, {}
    for i, d in ipairs(ICONS) do
        local f = CreateFrame("Frame", nil, tray)
        f:SetFrameLevel(LEVEL + 3)
        f:EnableMouse(true)
        f.tex = f:CreateTexture(nil, "ARTWORK")
        f.tex:SetTexture(MEDIA .. "xp_icons")
        f.tex:SetTexCoord(d.x / 128, (d.x + d.s) / 128, d.y / 32, (d.y + d.s) / 32)
        f.tex:SetAllPoints(f)
        f.key, f.tip, f.tipRight = d.key, d.tip, true
        f:SetScript("OnEnter", OnEnterTip)
        f:SetScript("OnLeave", HideTip)
        -- clicks go to whatever module registered for this icon (Taskbar:SetTrayIconClick)
        f:SetScript("OnMouseUp", function(self, button)
            if self.onClick and self:IsMouseOver() then
                HideTip()
                local ok, err = pcall(self.onClick, self, button)
                if not ok and ns.ReportError then ns.ReportError(err) end
            end
        end)
        tray.icons[i] = f
        tray.byKey[d.key] = f
    end
    clock = CreateFrame("Frame", nil, tray)
    clock:SetFrameLevel(LEVEL + 3)
    clock:EnableMouse(true)
    clock.text = clock:CreateFontString(nil, "OVERLAY")
    SetFont(clock.text, FONT_PX)
    clock.text:SetPoint("CENTER", clock, "CENTER", 0, 0)
    clock.text:SetJustifyH("CENTER")
    clock.text:SetWordWrap(false)
    clock.text:SetShadowOffset(0, 0)
    clock.text:SetTextColor(1, 1, 1, 1)
    clock.tip, clock.tipRight = LongDate, true
    clock:SetScript("OnEnter", OnEnterTip)
    clock:SetScript("OnLeave", HideTip)

    -- tooltip
    tip = CreateFrame("Frame", nil, ns.root)
    tip:SetFrameStrata("TOOLTIP")
    tip:SetFrameLevel(LEVEL + 20)
    tip:Hide()
    tip.bg = Rect(tip, "BACKGROUND", 0, C.tipBg)
    tip.bg:SetAllPoints(tip)
    tip.edges = {}
    for i = 1, 4 do tip.edges[i] = Rect(tip, "BORDER", 0, { 0, 0, 0 }) end
    tip.text = tip:CreateFontString(nil, "OVERLAY")
    SetFont(tip.text, FONT_PX)
    tip.text:SetPoint("CENTER", tip, "CENTER", 0, 0)
    tip.text:SetJustifyH("CENTER")
    tip.text:SetWordWrap(false)
    tip.text:SetShadowOffset(0, 0)
    tip.text:SetTextColor(0, 0, 0, 1)

    -- clock: re-read once a second while the bar is shown
    local acc = 1
    bar:SetScript("OnUpdate", function(_, elapsed)
        acc = acc + elapsed
        if acc < 1 then return end
        acc = 0
        local t = ClockText()
        if t ~= clock.text:GetText() then
            clock.text:SetText(t)
            Taskbar:LayoutTray()
        end
    end)
    bar:SetScript("OnHide", HideTip)
    built = true
    return true
end

-- 1-unit frame around a rect: top, bottom, left, right
local function Frame4(edges, owner, th)
    local t, b, l, r = edges[1], edges[2], edges[3], edges[4]
    t:ClearAllPoints(); t:SetPoint("TOPLEFT", owner); t:SetPoint("TOPRIGHT", owner); t:SetHeight(th)
    b:ClearAllPoints(); b:SetPoint("BOTTOMLEFT", owner); b:SetPoint("BOTTOMRIGHT", owner); b:SetHeight(th)
    l:ClearAllPoints(); l:SetPoint("TOPLEFT", owner); l:SetPoint("BOTTOMLEFT", owner); l:SetWidth(th)
    r:ClearAllPoints(); r:SetPoint("TOPRIGHT", owner); r:SetPoint("BOTTOMRIGHT", owner); r:SetWidth(th)
end

---------------------------------------------------------------------------------------------------
-- layout
---------------------------------------------------------------------------------------------------
function Taskbar:LayoutTray()
    if not tray then return end
    SetFont(clock.text, FONT_PX * k)
    clock.text:SetText(clock.text:GetText() or ClockText())
    local cw = max(clock.text:GetStringWidth(), 20 * k)
    local x = TRAY_PAD_L * k
    for _, f in ipairs(tray.icons) do
        f:SetSize(ICON * k, ICON * k)
        f:ClearAllPoints()
        f:SetPoint("LEFT", tray, "LEFT", x, 0)
        x = x + (ICON + TRAY_GAP) * k
    end
    x = x - TRAY_GAP * k + TRAY_CLOCK_GAP * k
    clock:SetSize(cw, BAR_H * k)
    clock:ClearAllPoints()
    clock:SetPoint("LEFT", tray, "LEFT", x, 0)
    local w = x + cw + TRAY_PAD_R * k
    tray:SetSize(w, BAR_H * k)
    tray:ClearAllPoints()
    tray:SetPoint("BOTTOMRIGHT", bar, "BOTTOMRIGHT", 0, 0)
    -- the task buttons never run under the tray
    Taskbar:RefreshTasks()
end

function Taskbar:Layout()
    local L, db = ns.layout, ns.db
    local tb = L and L.taskbarPx or 0
    if not db or not db.enabled or tb <= 0 then
        if bar then bar:Hide() end
        return
    end
    if not Build() then return end
    local h = tb * L.px
    k = h / BAR_H
    local one = max(L.px, k * 0.5)           -- one XP pixel, never below one physical pixel

    bar:ClearAllPoints()
    bar:SetPoint("BOTTOMLEFT", ns.screen, "BOTTOMLEFT", 0, 0)
    bar:SetPoint("BOTTOMRIGHT", ns.screen, "BOTTOMRIGHT", 0, 0)
    bar:SetHeight(h)
    bar:SetWidth(L.w)

    start:SetSize(START_W * k, h)
    start:ClearAllPoints()
    start:SetPoint("BOTTOMLEFT", bar, "BOTTOMLEFT", 0, 0)

    btn:ClearAllPoints()
    btn:SetPoint("TOPLEFT", bar, "TOPLEFT", BTN_X * k, -BTN_Y * k)
    LayoutTaskButton(btn, BTN_W * k)

    tray.edge:ClearAllPoints()
    tray.edge:SetPoint("TOPLEFT", tray, "TOPLEFT", 0, 0)
    tray.edge:SetPoint("BOTTOMLEFT", tray, "BOTTOMLEFT", 0, 0)
    tray.edge:SetWidth(one)
    tray.light:ClearAllPoints()
    tray.light:SetPoint("TOPLEFT", tray, "TOPLEFT", one, 0)
    tray.light:SetPoint("BOTTOMLEFT", tray, "BOTTOMLEFT", one, 0)
    tray.light:SetWidth(one)
    clock.text:SetText(ClockText())
    self:LayoutTray()

    Frame4(tip.edges, tip, one)
    HideTip()
    for key in pairs(pendingTray) do applyPending(key) end
    bar:Show()
end

---------------------------------------------------------------------------------------------------
-- public API (other modules: Tray / Security / MSN / WM). Icon keys: "security", "usb", "msn",
-- "volume". Every call is safe before the bar exists (it is built on first Layout); calls made
-- earlier are kept and applied when it is built.
---------------------------------------------------------------------------------------------------
applyPending = function(key)
    local f = tray and tray.byKey[key]
    local p = pendingTray[key]
    if not f or not p then return end
    if p.click ~= nil then f.onClick = p.click or nil end
    if p.tip ~= nil then f.tip = p.tip end
    if p.tex then
        f.tex:SetTexture(p.tex[1])
        f.tex:SetTexCoord(p.tex[2] or 0, p.tex[3] or 1, p.tex[4] or 0, p.tex[5] or 1)
    end
end

local function pend(key)
    pendingTray[key] = pendingTray[key] or {}
    return pendingTray[key]
end

-- root units per XP pixel of the taskbar (1 before the first layout)
function Taskbar:K() return k end

-- the tray icon Frame (nil until built); f.tex is its Texture, f.key its key
function Taskbar:GetTrayIcon(key) return tray and tray.byKey[key] or nil end

-- fn(iconFrame, mouseButton) on mouse-up over the icon; nil removes it
function Taskbar:SetTrayIconClick(key, fn)
    pend(key).click = fn or false
    applyPending(key)
end

-- tooltip text (or a function returning it)
function Taskbar:SetTrayIconTip(key, text)
    pend(key).tip = text
    applyPending(key)
end

-- swap the icon art (e.g. the muted speaker): file path and optional texcoords l, r, t, b
function Taskbar:SetTrayIcon(key, file, l, r, t, b)
    pend(key).tex = { file, l, r, t, b }
    applyPending(key)
end

-- the taskbar frame and its parts (nil until built) for the shell (WM.lua / StartMenu.lua)
function Taskbar:GetParts()
    return { bar = bar, start = start, gameButton = btn, tray = tray, clock = clock }
end

-- shows the XP tooltip for any frame with .tip (text or function) / .tipRight
Taskbar.ShowTipFor = function(owner) OnEnterTip(owner) end
Taskbar.HideTip = function() HideTip() end

---------------------------------------------------------------------------------------------------
-- window task buttons (WM.lua windows), start button state, the game's system menu
---------------------------------------------------------------------------------------------------
local taskPool, taskByWin = {}, {}
local flashTicker
local FLASH_STEP, FLASH_BLINKS = 0.5, 6         -- 3 orange blinks, then it stays orange

local function FlashState(w)
    local t0 = w.flashStart or 0
    local el = (GetTime and GetTime() or 0) - t0
    if el >= FLASH_STEP * FLASH_BLINKS then return "flash", false end
    return (floor(el / FLASH_STEP) % 2 == 0) and "flash" or "cover", true
end

local function TaskClick(self, mouse)
    HideTip()
    local w = self.win
    if not w then return end
    if mouse == "RightButton" then
        if w.SystemMenu then w:SystemMenu() end
        return
    end
    if w:IsMinimized() then
        w:Restore()
    elseif w:IsFocused() then
        w:Minimize()
    else
        w:Focus()
    end
end

local function PaintStates()
    local blinking = false
    local WM = ns.WM
    if btn then
        btn.state = ((not WM) or WM:IsGameFocused()) and "focus" or "cover"
        btn:Paint()
    end
    for w, b in pairs(taskByWin) do
        if b:IsShown() then
            if w.IsFlashing and w:IsFlashing() then
                local s, blink = FlashState(w)
                b.state = s
                blinking = blinking or blink
            elseif w:IsFocused() and not w:IsMinimized() then
                b.state = "focus"
            else
                b.state = "cover"
            end
            b:Paint()
        end
    end
    if blinking and not flashTicker and C_Timer and C_Timer.NewTicker then
        flashTicker = C_Timer.NewTicker(0.25, function()
            local ok, err = pcall(PaintStates)
            if not ok and ns.ReportError then ns.ReportError(err) end
        end)
    elseif not blinking and flashTicker then
        flashTicker:Cancel()
        flashTicker = nil
    end
end

-- rebuild the task buttons from ns.WM:TaskList() (called by WM.lua on every window change)
function Taskbar:RefreshTasks()
    if not bar or not btn then return end
    local WM = ns.WM
    local list = (WM and WM.TaskList) and WM:TaskList() or {}
    for key in pairs(taskByWin) do taskByWin[key] = nil end
    for i, w in ipairs(list) do
        local b = taskPool[i]
        if not b then
            b = NewTaskButton(bar)
            b:SetScript("OnClick", TaskClick)
            b.tip = function(self) end
            taskPool[i] = b
        end
        b.win = w
        b.tip = function()
            return (b.truncated and b.win and b.win.GetTitle) and b.win:GetTitle() or nil
        end
        taskByWin[w] = b
        local ic = w.GetIcon and w:GetIcon()
        if WM.SetIconTexture then
            WM.SetIconTexture(b.icon, ic)
        elseif type(ic) == "table" and ic[1] then
            b.icon:SetTexture(ic[1])
            b.icon:SetTexCoord(ic[2] or 0, ic[3] or 1, ic[4] or 0, ic[5] or 1)
        end
        b.text:SetText((w.GetTitle and w:GetTitle()) or "")
        b:Show()
    end
    for i = #list + 1, #taskPool do
        taskPool[i]:Hide()
        taskPool[i].win = nil
    end
    -- widths: up to 160 XP px each, shrinking together when they don't fit before the tray
    local barW = ns.layout and ns.layout.w or 0
    local trayW = (tray and tray:GetWidth()) or 0
    local n = #list + 1
    local gap = 3 * k
    local room = barW - trayW - BTN_X * k - 6 * k
    local w = min(BTN_W * k, (room - (n - 1) * gap) / n)
    w = max(w, 26 * k)
    LayoutTaskButton(btn, w)
    local x = BTN_X * k + w + gap
    local limit = barW - trayW - 2 * k
    for i = 1, #list do
        local b = taskPool[i]
        if x + w > limit then
            b:Hide()
            taskByWin[b.win] = nil
        else
            b:ClearAllPoints()
            b:SetPoint("TOPLEFT", bar, "TOPLEFT", x, -BTN_Y * k)
            LayoutTaskButton(b, w)
        end
        x = x + w + gap
    end
    PaintStates()
end

-- the task button of a WM window (nil when it has none / it doesn't fit)
function Taskbar:GetTaskButton(win)
    local b = taskByWin[win]
    if b and b:IsShown() then return b end
end

-- the Start button stays pressed while the Start menu is open
function Taskbar:SetStartPressed(on)
    Taskbar.startPressed = on and true or false
    if start and start.Tint then start:Tint() end
end

-- right-click on an empty part of the taskbar
function Taskbar:BarMenu()
    local WM = ns.WM
    if not WM then return end
    local function Osd() if ns.OSD and ns.OSD.Toggle then ns.OSD:Toggle(true) end end
    WM:PopupMenu({
        { "Toolbars", { { "Address", nil, disabled = true }, { "Links", nil, disabled = true },
                        { "Desktop", nil, disabled = true }, { "Quick Launch", nil, disabled = true } } },
        "-",
        { "Cascade Windows", function() WM:CascadeWindows() end },
        { "Tile Windows Horizontally", function() WM:TileWindows(false) end },
        { "Tile Windows Vertically", function() WM:TileWindows(true) end },
        { "Show the Desktop", function() WM:MinimizeAll(); WM:ShowDesktop(true) end },
        "-",
        { "Task Manager", function()
            WM:MessageBox("Windows Task Manager", "World of Warcraft is responding.", "info", { "OK" })
        end },
        "-",
        { "Lock the Taskbar", nil, checked = true, disabled = true },
        { "Properties", Osd },
    })
end

-- right-click on the game's task button: its window menu
function Taskbar:GameMenu()
    local WM = ns.WM
    if not WM then return end
    local minimized = WM:IsDesktopShown()
    WM:PopupMenu({
        { "Restore", function() WM:ShowDesktop(false) end, disabled = not minimized },
        { "Move", nil, disabled = true },
        { "Size", nil, disabled = true },
        { "Minimize", function() WM:ShowDesktop(true) end, disabled = minimized },
        { "Maximize", nil, disabled = true },
        "-",
        { "Close", function()
            WM:MessageBox("World of Warcraft", "Are you sure you want to exit World of Warcraft?", "question",
                { "Yes", "No" }, function(label)
                    if label == "Yes" and Quit then pcall(Quit) end
                end)
        end, bold = true, shortcut = "Alt+F4" },
    })
end

ns.RegisterCallback("INIT", function() Taskbar:Layout() end)
ns.RegisterCallback("LAYOUT", function() Taskbar:Layout() end)
ns.RegisterCallback("ENABLED", function() Taskbar:Layout() end)
