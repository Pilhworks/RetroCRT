--[[ RetroCRT - Balloon.lua
     The Windows XP notification-area balloon tip, 1:1: pale yellow (#FFFFE1) rounded box with a
     1 px black frame and a soft drop shadow, a tail pointing down at the tray icon, a 16 px icon
     with a bold Tahoma title, the gray close X (orange when hot), the text body; fades in, stays
     10 s (the timer pauses while the mouse is over it), fades out. Click = onClick + close.
     Geometry and colors follow the XP balloon of github.com/ShizukuIchi/winXP (components/Balloon).

       ns.Balloon:Show{ anchor = "security"|"usb"|"msn"|"volume" (tray key) | a Frame | nil,
                        title = "...", text = "line\nline", icon = "warning"|"info"|"error"|"security"|
                        "shield"|"volume"|"muted"|"usb"|"msn"|{ file, l, r, t, b } | nil,
                        timeout = 10, onClick = fn, sound = nil (XP balloon pop) | false | "<media name>",
                        id = any (a Show with the id of the balloon on screen updates it in place) }
       ns.Balloon:Hide(instant)   ns.Balloon:IsShown()   ns.Balloon:Current() -> the opts table shown

     A Show while another balloon is up queues it (the current one then leaves within ~4 s), like XP.
     Strata TOOLTIP, levels 8730-8749 (under menus 8750+, the OSD 8800 and every CRT layer 9100+).
     Media: Media/xp_balloon_parts.tga + Media/xp_balloon_pop.ogg (tools/build_tray_assets.py;
     Microsoft art / sound, personal use).

     Also hosts ns.XPKit: the few XP drawing helpers Tray.lua and Security.lua share (fonts with a
     safe fallback, 9-slices, word wrap / fit, icons, secret-value guards).
     In combat the balloon is click-through and leaves after ~2.5 s (it overlaps the action bars). ]]

local ADDON, ns = ...

local Balloon = {}
ns.Balloon = Balloon

local floor, max, min, abs = math.floor, math.max, math.min, math.abs
local type, pcall, tostring, ipairs = type, pcall, tostring, ipairs

local MEDIA = ns.MEDIA or "Interface\\AddOns\\RetroCRT\\Media\\"
local PARTS = MEDIA .. "xp_balloon_parts"
local LEVEL = 8730

---------------------------------------------------------------------------------------------------
-- XPKit (shared with Tray.lua / Security.lua)
---------------------------------------------------------------------------------------------------
local Kit = {}
ns.XPKit = Kit

Kit.MEDIA = MEDIA
Kit.FONT = MEDIA .. "xp_font\\tahoma.ttf"
Kit.FONT_BOLD = MEDIA .. "xp_font\\tahomabd.ttf"
Kit.FONT_TITLE = MEDIA .. "xp_font\\trebucbd.ttf"

-- secret values (12.x): never compare / concatenate / index them
local issecret = issecretvalue
function Kit.IsSecret(v)
    if v == nil or not issecret then return false end
    local ok, res = pcall(issecret, v)
    return (not ok) or res and true or false
end
-- the value, or nil if it is a secret
function Kit.Clean(v)
    if Kit.IsSecret(v) then return nil end
    return v
end

-- SetFont with a fallback chain; a FontString always ends up with a font (SetText without one errors)
local badFile = {}
function Kit.SetFont(fs, size, style)
    local file = (style == "bold" and Kit.FONT_BOLD) or (style == "title" and Kit.FONT_TITLE) or Kit.FONT
    size = (size and size > 0) and size or 10
    if not badFile[file] then
        local ok, res = pcall(fs.SetFont, fs, file, size, "")
        if ok and res ~= false and fs:GetFont() then return end
        badFile[file] = true      -- media not loaded yet (added without a client restart)
    end
    if file ~= Kit.FONT and not badFile[Kit.FONT] then
        local ok, res = pcall(fs.SetFont, fs, Kit.FONT, size, "")
        if ok and res ~= false and fs:GetFont() then return end
    end
    local ok, res = pcall(fs.SetFont, fs, "Fonts\\ARIALN.TTF", size, "")
    if not (ok and res ~= false and fs:GetFont()) then
        pcall(fs.SetFont, fs, STANDARD_TEXT_FONT or "Fonts\\FRIZQT__.TTF", size, "")
    end
end

-- a FontString that already has a font
function Kit.Text(parent, layer, size, style, r, g, b)
    local fs = parent:CreateFontString(nil, layer or "OVERLAY")
    Kit.SetFont(fs, size or 11, style)
    fs:SetShadowOffset(0, 0)
    fs:SetTextColor(r or 0, g or 0, b or 0, 1)
    fs:SetJustifyH("LEFT")
    if fs.SetJustifyV then fs:SetJustifyV("TOP") end
    fs:SetText("")
    return fs
end

-- SetText that never errors (font first, secrets -> "")
function Kit.SetText(fs, text, size, style)
    if not fs:GetFont() then Kit.SetFont(fs, size or 11, style) end
    if Kit.IsSecret(text) then text = "" end
    fs:SetText(text ~= nil and tostring(text) or "")
end

function Kit.Rect(parent, layer, sub, r, g, b, a)
    local t = parent:CreateTexture(nil, layer or "ARTWORK", nil, sub or 0)
    t:SetColorTexture(r or 0, g or 0, b or 0, a or 1)
    return t
end

-- vertical gradient (top color, bottom color), new SetGradient API with a flat fallback
function Kit.Gradient(t, top, bot, horizontal)
    t:SetColorTexture(1, 1, 1, 1)
    local ok = false
    if CreateColor and t.SetGradient then
        ok = pcall(function()
            if horizontal then
                t:SetGradient("HORIZONTAL", CreateColor(top[1], top[2], top[3], top[4] or 1),
                    CreateColor(bot[1], bot[2], bot[3], bot[4] or 1))
            else   -- VERTICAL goes from the bottom (min) to the top (max)
                t:SetGradient("VERTICAL", CreateColor(bot[1], bot[2], bot[3], bot[4] or 1),
                    CreateColor(top[1], top[2], top[3], top[4] or 1))
            end
        end)
    end
    if not ok then
        t:SetColorTexture((top[1] + bot[1]) / 2, (top[2] + bot[2]) / 2, (top[3] + bot[3]) / 2, 1)
    end
end

-- 1-unit frame around a rect: edges = { top, bottom, left, right }
function Kit.Frame4(edges, owner, th)
    local t, b, l, r = edges[1], edges[2], edges[3], edges[4]
    t:ClearAllPoints(); t:SetPoint("TOPLEFT", owner); t:SetPoint("TOPRIGHT", owner); t:SetHeight(th)
    b:ClearAllPoints(); b:SetPoint("BOTTOMLEFT", owner); b:SetPoint("BOTTOMRIGHT", owner); b:SetHeight(th)
    l:ClearAllPoints(); l:SetPoint("TOPLEFT", owner); l:SetPoint("BOTTOMLEFT", owner); l:SetWidth(th)
    r:ClearAllPoints(); r:SetPoint("TOPRIGHT", owner); r:SetPoint("BOTTOMRIGHT", owner); r:SetWidth(th)
end

function Kit.Edges(parent, layer, sub, r, g, b, a)
    local e = {}
    for i = 1, 4 do e[i] = Kit.Rect(parent, layer, sub, r, g, b, a) end
    return e
end

-- 9-slice from a square atlas cell (x, y, size s, corner c texels)
function Kit.Nine(parent, layer, sub, file, aw, ah, x, y, s, c)
    local n = { parts = {} }
    local us = { { x, x + c }, { x + c, x + s - c }, { x + s - c, x + s } }
    local vs = { { y, y + c }, { y + c, y + s - c }, { y + s - c, y + s } }
    for r = 1, 3 do
        for col = 1, 3 do
            local t = parent:CreateTexture(nil, layer or "BACKGROUND", nil, sub or 0)
            t:SetTexture(file)
            t:SetTexCoord(us[col][1] / aw, us[col][2] / aw, vs[r][1] / ah, vs[r][2] / ah)
            n.parts[(r - 1) * 3 + col] = t
        end
    end
    return n
end

-- lay a 9-slice over owner (cs = corner size in root units; inset = grow (+) / shrink (-) all sides)
function Kit.LayoutNine(n, owner, cs, grow, dx, dy)
    local p = n.parts
    grow, dx, dy = grow or 0, dx or 0, dy or 0
    local L, R, T, B = -grow + dx, grow + dx, grow + dy, -grow + dy
    for i = 1, 9 do p[i]:ClearAllPoints() end
    p[1]:SetPoint("TOPLEFT", owner, "TOPLEFT", L, T); p[1]:SetSize(cs, cs)
    p[3]:SetPoint("TOPRIGHT", owner, "TOPRIGHT", R, T); p[3]:SetSize(cs, cs)
    p[7]:SetPoint("BOTTOMLEFT", owner, "BOTTOMLEFT", L, B); p[7]:SetSize(cs, cs)
    p[9]:SetPoint("BOTTOMRIGHT", owner, "BOTTOMRIGHT", R, B); p[9]:SetSize(cs, cs)
    p[2]:SetPoint("TOPLEFT", p[1], "TOPRIGHT"); p[2]:SetPoint("BOTTOMRIGHT", p[3], "BOTTOMLEFT")
    p[8]:SetPoint("TOPLEFT", p[7], "TOPRIGHT"); p[8]:SetPoint("BOTTOMRIGHT", p[9], "BOTTOMLEFT")
    p[4]:SetPoint("TOPLEFT", p[1], "BOTTOMLEFT"); p[4]:SetPoint("BOTTOMRIGHT", p[7], "TOPRIGHT")
    p[6]:SetPoint("TOPLEFT", p[3], "BOTTOMLEFT"); p[6]:SetPoint("BOTTOMRIGHT", p[9], "TOPRIGHT")
    p[5]:SetPoint("TOPLEFT", p[1], "BOTTOMRIGHT"); p[5]:SetPoint("BOTTOMRIGHT", p[9], "TOPLEFT")
end

function Kit.ShowNine(n, on)
    for i = 1, 9 do n.parts[i]:SetShown(on) end
end

function Kit.After(sec, fn)
    if C_Timer and C_Timer.After then
        C_Timer.After(sec, function()
            local ok, err = pcall(fn)
            if not ok and ns.ReportError then ns.ReportError(err) end
        end)
    end
end

---------------------------------------------------------------------------------------------------
-- balloon geometry (XP px): CSS padding 6 28 10 10, radius 7, tail 19x19 14 px from the right
---------------------------------------------------------------------------------------------------
local PAD_T, PAD_R, PAD_B, PAD_L = 6, 28, 10, 10
local ICON, ICON_GAP = 16, 6
local FONT_PX, LINE_H = 11, 13
local TEXT_GAP = 5             -- header -> text
local MAX_TEXT_W = 290
local MIN_W = 160
local CLOSE, CLOSE_IN = 14, 4
-- tail cell (32x32 at (0,32)): its top-left sits 35 px left of the body's right edge and 3 px
-- above the body's bottom edge; the tip is 15 px left of the right edge, 18 px under the bottom
local TAIL_X, TAIL_Y, TIP_X, TIP_Y = 35, 3, 15, 18

local ICONS = {
    warning  = { PARTS, 64 / 128, 80 / 128, 16 / 64, 32 / 64 },
    info     = { PARTS, 80 / 128, 96 / 128, 16 / 64, 32 / 64 },
    error    = { PARTS, 96 / 128, 112 / 128, 16 / 64, 32 / 64 },
    security = { PARTS, 112 / 128, 1, 16 / 64, 32 / 64 },
    shield   = { PARTS, 64 / 128, 80 / 128, 32 / 64, 48 / 64 },
    volume   = { PARTS, 80 / 128, 96 / 128, 32 / 64, 48 / 64 },
    muted    = { PARTS, 96 / 128, 112 / 128, 32 / 64, 48 / 64 },
    usb      = { PARTS, 112 / 128, 1, 32 / 64, 48 / 64 },
    help     = { PARTS, 64 / 128, 80 / 128, 48 / 64, 1 },
    update   = { PARTS, 80 / 128, 96 / 128, 48 / 64, 1 },
    ie       = { PARTS, 96 / 128, 112 / 128, 48 / 64, 1 },
    firewall = { PARTS, 112 / 128, 1, 48 / 64, 1 },
    msn      = { MEDIA .. "xp_icons", 0, 32 / 128, 0, 1 },
}
Kit.ICONS = ICONS
Balloon.ICONS = ICONS

-- set a texture from an icon key / spec; returns true if it found one
function Kit.SetIcon(tex, icon)
    local spec = type(icon) == "string" and ICONS[icon] or (type(icon) == "table" and icon) or nil
    if not spec or type(spec[1]) ~= "string" then return false end
    tex:SetTexture(spec[1])
    tex:SetTexCoord(spec[2] or 0, spec[3] or 1, spec[4] or 0, spec[5] or 1)
    return true
end

local f            -- the balloon frame
local k = 1
local cur          -- opts shown now
local queue = {}
local state = { phase = "hidden", alpha = 0, t = 0, left = 0 }

local FADE_IN, FADE_OUT = 0.25, 0.6

local function K()
    local tk = ns.Taskbar and ns.Taskbar.K and ns.Taskbar:K()
    if type(tk) == "number" and tk > 0 then return tk end
    local L = ns.layout
    if L and L.h and L.h > 0 then return L.h / 768 end
    return 1
end

-- word wrap with a measuring FontString m (same font as the target; explicit lines = deterministic
-- height). Returns the lines and the widest line's width.
function Kit.Wrap(m, text, maxW)
    local out = {}
    for para in (tostring(text) .. "\n"):gmatch("(.-)\n") do
        if para == "" then
            out[#out + 1] = ""
        else
            local line = nil
            for word in para:gmatch("%S+") do
                local try = line and (line .. " " .. word) or word
                m:SetText(try)
                if line and m:GetStringWidth() > maxW then
                    out[#out + 1] = line
                    line = word
                else
                    line = try
                end
            end
            out[#out + 1] = line or ""
        end
    end
    local w = 0
    for _, l in ipairs(out) do
        m:SetText(l)
        w = max(w, m:GetStringWidth())
    end
    return out, w
end
local function Wrap(text, maxW) return Kit.Wrap(f.measure, text, maxW) end

-- set text, cut with "..." so it fits maxW (root units); the FontString needs its font already
function Kit.Fit(fs, text, maxW)
    text = (text ~= nil and not Kit.IsSecret(text)) and tostring(text) or ""
    fs:SetText(text)
    if maxW <= 0 or (fs:GetStringWidth() or 0) <= maxW then return end
    local n = #text
    while n > 1 do
        n = n - 1
        local t = text:sub(1, n):gsub("[\192-\255][\128-\191]*$", "")   -- never split a UTF-8 char
        t = t:gsub("[%s,]+$", "") .. "..."
        fs:SetText(t)
        if (fs:GetStringWidth() or 0) <= maxW then return end
    end
end

local function Build()
    if f then return true end
    if not ns.root then return false end
    f = CreateFrame("Frame", nil, ns.root)
    f:SetFrameStrata("TOOLTIP")
    f:SetFrameLevel(LEVEL)
    f:EnableMouse(true)
    f:Hide()
    -- clicking the balloon never counts as "clicking the game" for the window manager
    if ns.WM and ns.WM.RegisterShellFrame then pcall(ns.WM.RegisterShellFrame, ns.WM, f) end

    f.shadow = Kit.Nine(f, "BACKGROUND", 0, PARTS, 128, 64, 24, 0, 28, 10)
    f.tailShadow = f:CreateTexture(nil, "BACKGROUND", nil, 1)
    f.tailShadow:SetTexture(PARTS)
    f.tailShadow:SetTexCoord(32 / 128, 64 / 128, 32 / 64, 1)
    f.body = Kit.Nine(f, "BORDER", 0, PARTS, 128, 64, 0, 0, 24, 8)
    f.tail = f:CreateTexture(nil, "BORDER", nil, 2)
    f.tail:SetTexture(PARTS)
    f.tail:SetTexCoord(0, 32 / 128, 32 / 64, 1)

    f.icon = f:CreateTexture(nil, "ARTWORK")
    f.title = Kit.Text(f, "OVERLAY", FONT_PX, "bold")
    f.title:SetWordWrap(false)
    f.text = Kit.Text(f, "OVERLAY", FONT_PX)
    f.text:SetWordWrap(false)
    if f.text.SetSpacing then f.text:SetSpacing(0) end
    f.measure = Kit.Text(f, "OVERLAY", FONT_PX)
    f.measure:SetWordWrap(false)
    f.measure:Hide()

    local c = CreateFrame("Button", nil, f)
    c:SetFrameLevel(LEVEL + 2)
    c:RegisterForClicks("LeftButtonUp")
    c.tex = c:CreateTexture(nil, "ARTWORK")
    c.tex:SetTexture(PARTS)
    c.tex:SetAllPoints(c)
    local function paint(self)
        local i = (self.down and self:IsMouseOver()) and 2 or (self.over and 1 or 0)
        -- 14x14 button at +1,+1 of a 16x16 cell
        local x = 64 + 16 * i
        self.tex:SetTexCoord((x + 1) / 128, (x + 15) / 128, 1 / 64, 15 / 64)
    end
    c.Paint = paint
    c:SetScript("OnEnter", function(self) self.over = true; paint(self) end)
    c:SetScript("OnLeave", function(self) self.over = false; paint(self) end)
    c:SetScript("OnMouseDown", function(self) self.down = true; paint(self) end)
    c:SetScript("OnMouseUp", function(self) self.down = false; paint(self) end)
    c:SetScript("OnClick", function() Balloon:Hide() end)
    paint(c)
    f.close = c

    f:SetScript("OnMouseUp", function(self, button)
        if not cur or state.phase == "out" or not self:IsMouseOver() then return end
        -- a click that was meant for what was under it a moment ago doesn't count
        if GetTime and state.shownAt and GetTime() - state.shownAt < 0.4 then return end
        local fn = cur.onClick
        Balloon:Hide()
        if type(fn) == "function" then
            local ok, err = pcall(fn, button)
            if not ok and ns.ReportError then ns.ReportError(err) end
        end
    end)

    f:SetScript("OnUpdate", function(self, elapsed)
        local s = state
        if s.phase == "in" then
            s.alpha = min(1, s.alpha + elapsed / FADE_IN)
            if s.alpha >= 1 then s.phase = "show" end
        elseif s.phase == "show" then
            if not (self:IsMouseEnabled() and self:IsMouseOver()) then s.left = s.left - elapsed end
            if s.left <= 0 then s.phase = "out" end
        elseif s.phase == "out" then
            s.alpha = max(0, s.alpha - elapsed / FADE_OUT)
            if s.alpha <= 0 then
                s.phase = "hidden"
                self:Hide()
                cur = nil
                Balloon:Next()
                return
            end
        end
        self:SetAlpha(s.alpha)
    end)
    return true
end

-- the frame the tail points at (nil = bottom-right corner of the picture, above the taskbar)
local function ResolveAnchor(a)
    if type(a) == "string" then
        local tb = ns.Taskbar
        local icon = tb and tb.GetTrayIcon and tb:GetTrayIcon(a)
        if icon and icon:IsVisible() then return icon end
        return nil
    end
    if type(a) == "table" and a.IsVisible and a:IsVisible() then return a end
    return nil
end

local function num(v) return type(v) == "number" and v == v and v or nil end

local function Layout()
    local o = cur
    if not o or not f then return end
    k = K()
    local one = k

    -- title / icon
    local hasIcon = Kit.SetIcon(f.icon, o.icon)
    f.icon:SetShown(hasIcon)
    Kit.SetFont(f.title, FONT_PX * k, "bold")
    Kit.SetText(f.title, o.title or "", FONT_PX * k, "bold")
    local titleW = f.title:GetStringWidth() or 0
    local headW = titleW + (hasIcon and (ICON + ICON_GAP) * k or 0)
    local headH = max(hasIcon and ICON or 0, LINE_H) * k

    -- body text: our own wrap (explicit lines)
    Kit.SetFont(f.text, FONT_PX * k)
    Kit.SetFont(f.measure, FONT_PX * k)
    local text = o.text
    if Kit.IsSecret(text) or text == nil then text = "" end
    local lines, textW = {}, 0
    if text ~= "" then lines, textW = Wrap(text, MAX_TEXT_W * k) end
    f.text:SetText(table.concat(lines, "\n"))
    local textH = #lines * LINE_H * k

    local innerW = max(headW, textW, (MIN_W - PAD_L - PAD_R) * k)
    local w = floor(innerW / k + 0.999) * k + (PAD_L + PAD_R) * k
    local h = (PAD_T * k) + headH + ((#lines > 0) and (TEXT_GAP * k + textH) or 0) + PAD_B * k
    f:SetSize(w, h)

    Kit.LayoutNine(f.body, f, 8 * k)
    Kit.LayoutNine(f.shadow, f, 10 * k, 2 * k, 2 * k, -2 * k)

    f.icon:ClearAllPoints()
    f.icon:SetSize(ICON * k, ICON * k)
    f.icon:SetPoint("TOPLEFT", f, "TOPLEFT", PAD_L * k, -PAD_T * k)
    f.title:ClearAllPoints()
    f.title:SetPoint("LEFT", f.icon, "LEFT", hasIcon and (ICON + ICON_GAP) * k or 0, 0)
    if not hasIcon then
        f.title:ClearAllPoints()
        f.title:SetPoint("TOPLEFT", f, "TOPLEFT", PAD_L * k, -PAD_T * k - 1.5 * k)
    end
    f.text:ClearAllPoints()
    f.text:SetPoint("TOPLEFT", f, "TOPLEFT", PAD_L * k, -(PAD_T * k + headH + TEXT_GAP * k))
    f.text:SetJustifyH("LEFT")
    f.text:SetShown(#lines > 0)

    f.close:SetSize(CLOSE * k, CLOSE * k)
    f.close:ClearAllPoints()
    f.close:SetPoint("TOPRIGHT", f, "TOPRIGHT", -CLOSE_IN * k, -CLOSE_IN * k)

    -- position: tail tip on the anchor's top centre, body kept inside the picture
    local anchor = ResolveAnchor(o.anchor)
    local shift = 0                     -- XP px the body moves right of its default spot
    if anchor then
        local ax = num(select(1, anchor:GetCenter()))
        local sl, sr = ns.screen and num(ns.screen:GetLeft()), ns.screen and num(ns.screen:GetRight())
        if ax and sl and sr and sr > sl then
            local right = ax + TIP_X * k
            local left = right - w
            if left < sl + 4 * k then shift = (sl + 4 * k - left) / k end
            if right + shift * k > sr - 2 * k then shift = (sr - 2 * k - right) / k end
            shift = max(-6, min(shift, w / k - TAIL_X - 10))
        end
        f:ClearAllPoints()
        f:SetPoint("BOTTOMRIGHT", anchor, "TOP", (TIP_X + shift) * k, (TIP_Y + 1) * k)
    else
        local tbH = (ns.layout and ns.layout.taskbarPx and ns.layout.px) and ns.layout.taskbarPx * ns.layout.px or 0
        f:ClearAllPoints()
        f:SetPoint("BOTTOMRIGHT", ns.screen or ns.root, "BOTTOMRIGHT", -40 * k, tbH + (TIP_Y + 4) * k)
    end
    f.tail:ClearAllPoints()
    f.tail:SetSize(32 * k, 32 * k)
    f.tail:SetPoint("TOPLEFT", f, "BOTTOMRIGHT", -(TAIL_X + shift) * k, TAIL_Y * k)
    f.tailShadow:ClearAllPoints()
    f.tailShadow:SetSize(32 * k, 32 * k)
    f.tailShadow:SetPoint("TOPLEFT", f.tail, "TOPLEFT", 0, 0)
    local _ = one
end

-- in combat the balloon is click-through (it sits over the right end of the action bars) and
-- leaves quickly; out of combat it is the normal clickable XP balloon
local function InCombat() return InCombatLockdown and InCombatLockdown() and true or false end
local function ApplyCombat(fight)
    if not f then return end
    f:EnableMouse(not fight)
    f.close:EnableMouse(not fight)
    if fight and cur and state.phase ~= "hidden" and state.phase ~= "out" then
        state.left = min(state.left, 2.5)
    end
end

local function Present(o, restart)
    cur = o
    Layout()
    state.left = tonumber(o.timeout) or 10
    state.shownAt = GetTime and GetTime() or 0
    ApplyCombat(InCombat())
    if restart or state.phase == "hidden" or state.phase == "out" then
        if state.phase == "hidden" then state.alpha = 0 end
        state.phase = "in"
        f:SetAlpha(state.alpha)
        if o.sound ~= false and ns.PlaySound then
            ns.PlaySound(type(o.sound) == "string" and o.sound or "xp_balloon_pop")
        end
    end
    f:Show()
end

function Balloon:Show(o)
    if type(o) ~= "table" then return end
    if not Build() then return end
    -- same id as the one on screen: update it in place (no new sound)
    if cur and o.id ~= nil and cur.id == o.id and state.phase ~= "hidden" then
        cur = o
        Layout()
        state.left = tonumber(o.timeout) or 10
        if state.phase == "out" then state.phase = "in" end
        return
    end
    if cur and state.phase ~= "hidden" then
        -- replace a queued balloon with the same id, else queue (max 4)
        for i, q in ipairs(queue) do
            if o.id ~= nil and q.id == o.id then queue[i] = o; return end
        end
        if #queue >= 4 then table.remove(queue, 1) end
        queue[#queue + 1] = o
        if state.phase == "show" then state.left = min(state.left, 4) end
        return
    end
    Present(o, true)
end

function Balloon:Next()
    local o = table.remove(queue, 1)
    if o then Present(o, true) end
end

function Balloon:Hide(instant)
    if not f or not cur then return end
    if instant then
        state.phase, state.alpha = "hidden", 0
        f:Hide()
        cur = nil
        Balloon:Next()
    elseif state.phase ~= "hidden" then
        state.phase = "out"
    end
end

-- drop queued balloons (e.g. a module turned off) - by id or all
function Balloon:Clear(id)
    for i = #queue, 1, -1 do
        if id == nil or queue[i].id == id then table.remove(queue, i) end
    end
    if cur and (id == nil or cur.id == id) then Balloon:Hide() end
end

function Balloon:IsShown() return f ~= nil and cur ~= nil and state.phase ~= "hidden" end
function Balloon:Current() return cur end

ns.RegisterCallback("LAYOUT", function() if cur and f and f:IsShown() then Layout() end end)
ns.RegisterCallback("ENABLED", function(on) if not on then Balloon:Hide(true) end end)
ns.RegisterCallback("POWER", function(on) if not on then Balloon:Hide(true) end end)

local ev = CreateFrame("Frame")
pcall(ev.RegisterEvent, ev, "PLAYER_REGEN_DISABLED")
pcall(ev.RegisterEvent, ev, "PLAYER_REGEN_ENABLED")
ev:SetScript("OnEvent", function(_, event)
    local ok, err = pcall(ApplyCombat, event == "PLAYER_REGEN_DISABLED")
    if not ok and ns.ReportError then ns.ReportError(err) end
end)
