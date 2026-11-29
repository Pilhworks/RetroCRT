--[[ RetroCRT - IE.lua
     Microsoft Internet Explorer 6 (Windows XP SP2) as a window of the RetroCRT shell (WM.lua):

       [File Edit View Favorites Tools Help ...........................................][flag]
       [(<) Back v][(>) v][x][@][home] | [Search][Favorites][history] | [mail v][print][edit][msn]
       [Address [e| http://www.msn.com/                                     |v] [-> Go] | Links >>]
       [ (pop-up blocked information bar)                                                       ]
       [ page (Web.lua view) .................................................................. ^]
       [(e) Done                                        |progress|  |  |  | (globe) Internet  ...]

     Navigation is fake but feels real: "Finding site / Website found / Opening page" stages, a
     progressive reveal + pictures popping in ("(3 items remaining) Downloading picture ..."),
     the throbber waves while loading, the dial-up modem connects once per session, the IE click,
     Back / Forward (with history dropdowns), Stop, Refresh, Home (www.msn.com), Favorites, typed
     URL dropdown, View > Text Size, the 1:1 "The page cannot be displayed" page, the XP SP2
     pop-up blocker Information Bar and pop-up windows.
     API: ns.IE:Open(url [, opts]) / ns.WM:Launch("iexplore", url); ns.IE:Popup(url, w, h).
     Media: Media/ie_*.tga + ie_click.ogg / ie_popup.ogg / web_dialup.ogg (tools/build_ie_assets.py;
     Microsoft art / sounds - personal use; the modem recording is public domain). ]]

local ADDON, ns = ...

local IE = ns.IE or {}
ns.IE = IE
ns.Web = ns.Web or {}
local Web = ns.Web

local floor, max, min = math.floor, math.max, math.min
local pcall, type, tostring, ipairs, pairs = pcall, type, tostring, ipairs, pairs
local random = math.random

local MEDIA = ns.MEDIA or "Interface\\AddOns\\RetroCRT\\Media\\"
local ICONS = MEDIA .. "ie_icons"
local THROB = MEDIA .. "ie_throbber"
local HOME = "http://www.msn.com/"
local TITLE_SUFFIX = " - Microsoft Internet Explorer"

-- chrome geometry (XP px)
local MENU_H, TB_H, ADDR_H, STATUS_H, INFO_H = 22, 38, 24, 22, 22
local THROB_W = 40

-- toolbar icon cells in ie_icons.tga (x, y, 32x32)
local IC = {
    back = { 0, 0 }, forward = { 32, 0 }, stop = { 64, 0 }, refresh = { 96, 0 }, home = { 128, 0 },
    search = { 160, 0 }, favorites = { 192, 0 }, history = { 224, 0 }, mail = { 0, 32 }, print = { 32, 32 },
    edit = { 64, 32 }, messenger = { 96, 32 }, ie = { 128, 32 },
}
local SMALL = { page = { 0, 64, 16, 16 }, earth = { 16, 64, 16, 16 }, go = { 80, 64, 14, 14 },
                dropdown = { 96, 64, 15, 18 }, links = { 112, 64, 8, 5 }, shield = { 192, 64, 16, 16 } }

local REBAR1 = { 0xED / 255, 0xED / 255, 0xE5 / 255 }
local REBAR2 = { 0xED / 255, 0xE8 / 255, 0xCD / 255 }

---------------------------------------------------------------------------------------------------
-- helpers
---------------------------------------------------------------------------------------------------
local function K()
    if ns.WM and ns.WM.K then
        local ok, k = pcall(ns.WM.K, ns.WM)
        if ok and type(k) == "number" and k > 0 then return k end
    end
    local L = ns.layout
    if L and L.h and L.h > 0 then return L.h / 768 end
    return 1
end

local function Font(fs, size, style)
    if ns.WM and ns.WM.SetFont then
        local ok = pcall(ns.WM.SetFont, ns.WM, fs, size, style)
        if ok and fs:GetFont() then return end
    end
    Web.SetFont(fs, "tahoma", size * K(), style == "bold" or style == "title")
end

local function Text(parent, layer, size, color, style)
    local fs = parent:CreateFontString(nil, layer or "OVERLAY")
    Font(fs, size or 11, style)
    fs:SetJustifyH("LEFT")
    fs:SetWordWrap(false)
    fs:SetShadowOffset(0, 0)
    local c = color or { 0, 0, 0 }
    fs:SetTextColor(c[1], c[2], c[3], c[4] or 1)
    return fs
end

local function Rect(parent, layer, sub, r, g, b, a)
    local t = parent:CreateTexture(nil, layer or "ARTWORK", nil, sub or 0)
    t:SetColorTexture(r, g, b, a or 1)
    return t
end

local function IconTex(t, name, small)
    if small then
        local r = SMALL[name]
        t:SetTexture(ICONS)
        t:SetTexCoord(r[1] / 256, (r[1] + r[3]) / 256, r[2] / 128, (r[2] + r[4]) / 128)
    else
        local c = IC[name]
        t:SetTexture(ICONS)
        t:SetTexCoord(c[1] / 256, (c[1] + 32) / 256, c[2] / 128, (c[2] + 32) / 128)
    end
end

local function Grad(t, horiz, a, b)
    t:SetColorTexture(1, 1, 1, 1)
    if CreateColor and t.SetGradient then
        pcall(t.SetGradient, t, horiz and "HORIZONTAL" or "VERTICAL",
            CreateColor(a[1], a[2], a[3], a[4] or 1), CreateColor(b[1], b[2], b[3], b[4] or 1))
    end
end

local function Play(name)
    if ns.PlaySound then pcall(ns.PlaySound, name) end
end

local function Report(err) if ns.ReportError then ns.ReportError(err) end end

local function Safe(fn, ...)
    local ok, err = pcall(fn, ...)
    if not ok then Report(err) end
    return ok
end

-- WM menu items: "-" | { text, fn | subItems, disabled=, checked=, radio=, shortcut= }; no fn = greyed
local function Norm(items)
    for _, it in ipairs(items) do
        if type(it) == "table" then
            if it[2] == nil and not it.sub then it.disabled = true end
            if type(it[2]) == "table" then Norm(it[2]) end
        end
    end
    return items
end

local function Popup(items, anchor)
    Norm(items)
    if ns.WM and ns.WM.PopupMenu then
        local ok, err = pcall(ns.WM.PopupMenu, ns.WM, items, anchor)
        if ok then return end
        Report(err)
    end
end

-- small black triangle (dropdown arrow) made of 3 rows
local function Arrow(parent, layer)
    local a = {}
    for i = 1, 3 do a[i] = Rect(parent, layer or "OVERLAY", 0, 0, 0, 0, 1) end
    return a
end

local function PlaceArrow(a, anchor, x, y, k)
    for i = 1, 3 do
        local w = (7 - 2 * i) * k
        a[i]:ClearAllPoints()
        a[i]:SetSize(w, k)
        a[i]:SetPoint("TOP", anchor, "TOPLEFT", x * k, -(y + i - 1) * k)
    end
end

local function SetShownList(list, on) for _, t in ipairs(list) do t:SetShown(on) end end

---------------------------------------------------------------------------------------------------
-- a browser window instance
---------------------------------------------------------------------------------------------------
local Win = {}
Win.__index = Win
IE.windows = IE.windows or {}
local session = { dialed = false, popupShown = false }

local function DB() return Web.DB and Web:DB() or {} end

function Win:K() return K() end

-- toolbar button: { icon, label, arrow, disabled, onClick, onArrow, size = 30|22 }
function Win:ToolButton(parent, spec)
    local b = CreateFrame("Button", nil, parent)
    b.spec = spec
    b:RegisterForClicks("LeftButtonUp")
    b.edges = {}
    for i = 1, 4 do b.edges[i] = Rect(b, "BORDER", 0, 0, 0, 0, 0.16) end
    b.press = Rect(b, "BACKGROUND", 0, 0xDE / 255, 0xDE / 255, 0xDE / 255, 1)
    b.press:Hide()
    b.icon = b:CreateTexture(nil, "ARTWORK")
    IconTex(b.icon, spec.icon)
    if spec.label then b.text = Text(b, "OVERLAY", 11) end
    if spec.arrow then
        b.arrow = Arrow(b)
        b.arrowHit = CreateFrame("Button", nil, b)
        b.arrowHit:SetScript("OnClick", function()
            if b.disabled then return end
            if spec.onArrow then Safe(spec.onArrow, self, b) end
        end)
        b.arrowHit:SetScript("OnEnter", function() b:GetScript("OnEnter")(b) end)
        b.arrowHit:SetScript("OnLeave", function() b:GetScript("OnLeave")(b) end)
    end
    local function Hover(on)
        for _, e in ipairs(b.edges) do e:SetShown(on and not b.disabled) end
    end
    Hover(false)
    b:SetScript("OnEnter", function() Hover(true); if spec.tip then self:SetStatus(spec.tip, true) end end)
    b:SetScript("OnLeave", function() Hover(false); b.press:Hide(); self:SetStatus(nil, true) end)
    b:SetScript("OnMouseDown", function() if not b.disabled then b.press:Show() end end)
    b:SetScript("OnMouseUp", function() b.press:Hide() end)
    b:SetScript("OnClick", function()
        if b.disabled then return end
        if spec.onClick then Safe(spec.onClick, self, b) end
    end)
    return b
end

function Win:LayoutToolButton(b, x, k)
    local s = b.spec
    local isz = s.size or 30
    local w = isz + 4
    if b.text then
        Font(b.text, 11)
        b.text:SetText(s.label)
        w = w + floor(b.text:GetStringWidth() / k + 0.5) + 4
    end
    if s.arrow then w = w + 12 end
    local h = TB_H - 4
    b:SetSize(w * k, h * k)
    b:ClearAllPoints()
    b:SetPoint("TOPLEFT", self.tb, "TOPLEFT", x * k, -2 * k)
    local E = b.edges
    E[1]:ClearAllPoints(); E[1]:SetPoint("TOPLEFT", 1 * k, 0); E[1]:SetPoint("TOPRIGHT", -1 * k, 0); E[1]:SetHeight(k)
    E[2]:ClearAllPoints(); E[2]:SetPoint("BOTTOMLEFT", 1 * k, 0); E[2]:SetPoint("BOTTOMRIGHT", -1 * k, 0); E[2]:SetHeight(k)
    E[3]:ClearAllPoints(); E[3]:SetPoint("TOPLEFT", 0, -1 * k); E[3]:SetPoint("BOTTOMLEFT", 0, 1 * k); E[3]:SetWidth(k)
    E[4]:ClearAllPoints(); E[4]:SetPoint("TOPRIGHT", 0, -1 * k); E[4]:SetPoint("BOTTOMRIGHT", 0, 1 * k); E[4]:SetWidth(k)
    b.press:ClearAllPoints(); b.press:SetPoint("TOPLEFT", k, -k); b.press:SetPoint("BOTTOMRIGHT", -k, k)
    b.icon:SetSize(isz * k, isz * k)
    b.icon:ClearAllPoints()
    b.icon:SetPoint("LEFT", b, "LEFT", 2 * k, 0)
    local tx = isz + 4
    if b.text then
        b.text:ClearAllPoints()
        b.text:SetPoint("LEFT", b, "LEFT", (tx) * k, 0)
        tx = tx + floor(b.text:GetStringWidth() / k + 0.5) + 4
    end
    if b.arrow then
        PlaceArrow(b.arrow, b, tx + 5, floor(h / 2) - 1, k)
        b.arrowHit:ClearAllPoints()
        b.arrowHit:SetPoint("TOPLEFT", b, "TOPLEFT", (tx - 1) * k, 0)
        b.arrowHit:SetPoint("BOTTOMRIGHT", b, "BOTTOMRIGHT", 0, 0)
        b.arrowHit:SetFrameLevel(b:GetFrameLevel() + 1)
    end
    return w
end

function Win:SetButtonEnabled(b, on)
    b.disabled = not on
    b.icon:SetDesaturated(not on)
    b.icon:SetAlpha(on and 1 or 0.45)
    if b.text then b.text:SetTextColor(on and 0 or 0.55, on and 0 or 0.55, on and 0 or 0.55, 1) end
    if b.arrow then for _, t in ipairs(b.arrow) do t:SetAlpha(on and 1 or 0.4) end end
end

function Win:Build()
    local win = self.win
    local c = win.content
    self.c = c
    local popup = self.popup

    -- rebar (menu + toolbar + address), gradient like Luna
    self.rebar = CreateFrame("Frame", nil, c)
    self.rebar.bg = self.rebar:CreateTexture(nil, "BACKGROUND")
    Grad(self.rebar.bg, true, REBAR1, REBAR2)
    self.rebar.bg:SetAllPoints(self.rebar)
    self.rebar:EnableMouse(true)

    if not popup then
        -- menu band
        self.menu = CreateFrame("Frame", nil, self.rebar)
        self.menu.items = {}
        local names = { "File", "Edit", "View", "Favorites", "Tools", "Help" }
        for i, name in ipairs(names) do
            local m = CreateFrame("Button", nil, self.menu)
            m.hl = Rect(m, "BACKGROUND", 0, 0x31 / 255, 0x6A / 255, 0xC5 / 255, 1)
            m.hl:SetAllPoints(m)
            m.hl:Hide()
            m.text = Text(m, "OVERLAY", 11)
            m.name = name
            m:SetScript("OnEnter", function() m.hl:Show(); m.text:SetTextColor(1, 1, 1, 1) end)
            m:SetScript("OnLeave", function() m.hl:Hide(); m.text:SetTextColor(0, 0, 0, 1) end)
            m:SetScript("OnClick", function() Safe(self.OpenMenu, self, name, m) end)
            self.menu.items[i] = m
        end
        self.menu.line1 = Rect(self.menu, "BORDER", 0, 0, 0, 0, 0.12)
        self.menu.line2 = Rect(self.menu, "BORDER", 0, 1, 1, 1, 0.7)
        -- throbber
        self.throb = CreateFrame("Frame", nil, self.rebar)
        self.throb.bg = Rect(self.throb, "BACKGROUND", 0, 1, 1, 1, 1)
        self.throb.bg:SetAllPoints(self.throb)
        self.throb.tex = self.throb:CreateTexture(nil, "ARTWORK")
        self.throb.tex:SetTexture(THROB)
        self.throb.edge = Rect(self.throb, "BORDER", 0, 1, 1, 1, 1)
        self.throb.edge2 = Rect(self.throb, "BORDER", 1, 0, 0, 0, 0.12)
        self:SetThrobFrame(0)

        -- standard buttons band
        self.tb = CreateFrame("Frame", nil, self.rebar)
        self.tb.line = Rect(self.tb, "BORDER", 0, 0, 0, 0, 0.1)
        self.tb.line2 = Rect(self.tb, "BORDER", 0, 1, 1, 1, 0.7)
        local me = self
        self.btn = {
            back = self:ToolButton(self.tb, { icon = "back", label = "Back", arrow = true, tip = "Back",
                onClick = function() me:Back() end, onArrow = function(_, b) me:HistoryMenu(-1, b) end }),
            forward = self:ToolButton(self.tb, { icon = "forward", arrow = true, tip = "Forward",
                onClick = function() me:Forward() end, onArrow = function(_, b) me:HistoryMenu(1, b) end }),
            stop = self:ToolButton(self.tb, { icon = "stop", tip = "Stop", onClick = function() me:Stop() end }),
            refresh = self:ToolButton(self.tb, { icon = "refresh", tip = "Refresh", onClick = function() me:Refresh() end }),
            home = self:ToolButton(self.tb, { icon = "home", tip = "Home", onClick = function() me:Navigate(me:HomeURL()) end }),
            search = self:ToolButton(self.tb, { icon = "search", label = "Search", size = 22, tip = "Search",
                onClick = function() me:Navigate("http://www.google.com/") end }),
            favorites = self:ToolButton(self.tb, { icon = "favorites", label = "Favorites", size = 22, tip = "Favorites",
                onClick = function(_, b) me:FavoritesMenu(b) end }),
            history = self:ToolButton(self.tb, { icon = "history", tip = "History", onClick = function(_, b) me:HistoryMenu(-1, b, true) end }),
            mail = self:ToolButton(self.tb, { icon = "mail", arrow = true, tip = "Mail",
                onClick = function() me:Navigate("http://www.hotmail.com/") end,
                onArrow = function(_, b) me:MailMenu(b) end }),
            print = self:ToolButton(self.tb, { icon = "print", size = 22, tip = "Print", onClick = function() me:Print() end }),
            edit = self:ToolButton(self.tb, { icon = "edit", tip = "Edit with Notepad" }),
            messenger = self:ToolButton(self.tb, { icon = "messenger", size = 22, tip = "Windows Messenger",
                onClick = function() if ns.WM and ns.WM.Launch then pcall(ns.WM.Launch, ns.WM, "msnmsgr") end end }),
        }
        self.order = { "back", "forward", "stop", "refresh", "home", "|", "search", "favorites", "history", "|",
                       "mail", "print", "edit", "messenger" }
        self.seps = { Rect(self.tb, "ARTWORK", 0, 0, 0, 0, 0.2), Rect(self.tb, "ARTWORK", 0, 0, 0, 0, 0.2) }
        self:SetButtonEnabled(self.btn.edit, false)
        self:UpdateButtons()

        -- address band
        self.ab = CreateFrame("Frame", nil, self.rebar)
        self.ab.line = Rect(self.ab, "BORDER", 0, 1, 1, 1, 0.7)
        self.ab.label = Text(self.ab, "OVERLAY", 11, { 0, 0, 0, 0.5 })
        self.ab.box = CreateFrame("Frame", nil, self.ab)
        self.ab.box.bg = Rect(self.ab.box, "BACKGROUND", 0, 1, 1, 1, 1)
        self.ab.box.bg:SetAllPoints(self.ab.box)
        self.ab.box.edges = {}
        for i = 1, 4 do self.ab.box.edges[i] = Rect(self.ab.box, "BORDER", 0, 0x7F / 255, 0x9D / 255, 0xB9 / 255, 1) end
        self.ab.icon = self.ab.box:CreateTexture(nil, "ARTWORK")
        IconTex(self.ab.icon, "page", true)
        self.addr = CreateFrame("EditBox", nil, self.ab.box)
        self.addr:SetAutoFocus(false)
        Font(self.addr, 11)
        self.addr:SetTextColor(0, 0, 0, 1)
        self.addr:SetMaxLetters(255)
        self.addr:SetScript("OnEnterPressed", function(e)
            local t = e:GetText()
            e:ClearFocus()
            self:Navigate(t, { typed = true })
        end)
        self.addr:SetScript("OnEscapePressed", function(e)
            e:ClearFocus()
            e:SetText(self.u and self.u.url or "")
        end)
        self.addr:SetScript("OnEditFocusGained", function(e) e:HighlightText(); Web.focusEdit = e end)
        self.addr:SetScript("OnEditFocusLost", function(e) if Web.focusEdit == e then Web.focusEdit = nil end end)
        self.addr:SetScript("OnHide", function(e) e:ClearFocus() end)
        self.ab.drop = CreateFrame("Button", nil, self.ab.box)
        self.ab.drop.tex = self.ab.drop:CreateTexture(nil, "ARTWORK")
        IconTex(self.ab.drop.tex, "dropdown", true)
        self.ab.drop.tex:SetAllPoints(self.ab.drop)
        self.ab.drop.hl = self.ab.drop:CreateTexture(nil, "HIGHLIGHT")
        self.ab.drop.hl:SetColorTexture(1, 1, 1, 0.25)
        self.ab.drop.hl:SetAllPoints(self.ab.drop)
        self.ab.drop:SetScript("OnClick", function(b) Safe(self.TypedMenu, self, b) end)
        self.ab.go = CreateFrame("Button", nil, self.ab)
        self.ab.go.icon = self.ab.go:CreateTexture(nil, "ARTWORK")
        IconTex(self.ab.go.icon, "go", true)
        self.ab.go.text = Text(self.ab.go, "OVERLAY", 11)
        self.ab.go.hl = Rect(self.ab.go, "HIGHLIGHT", 0, 0, 0, 0, 0.06)
        self.ab.go.hl:SetAllPoints(self.ab.go)
        self.ab.go:SetScript("OnClick", function() self:Navigate(self.addr:GetText(), { typed = true }) end)
        self.ab.go:SetScript("OnEnter", function() self:SetStatus("Go to '" .. (self.addr:GetText() or "") .. "'", true) end)
        self.ab.go:SetScript("OnLeave", function() self:SetStatus(nil, true) end)
        self.ab.sep = Rect(self.ab, "ARTWORK", 0, 0, 0, 0, 0.1)
        self.ab.sep2 = Rect(self.ab, "ARTWORK", 0, 1, 1, 1, 0.7)
        self.ab.links = CreateFrame("Button", nil, self.ab)
        self.ab.links.text = Text(self.ab.links, "OVERLAY", 11, { 0, 0, 0, 0.5 })
        self.ab.links.chev = self.ab.links:CreateTexture(nil, "ARTWORK")
        IconTex(self.ab.links.chev, "links", true)
        self.ab.links.hl = Rect(self.ab.links, "HIGHLIGHT", 0, 0, 0, 0, 0.06)
        self.ab.links.hl:SetAllPoints(self.ab.links)
        self.ab.links:SetScript("OnClick", function(b) Safe(self.LinksMenu, self, b) end)
    end
    self.rebar.shadow = Rect(c, "BORDER", 0, 0x6F / 255, 0x6F / 255, 0x6F / 255, 1)

    -- information bar (pop-up blocked)
    self.info = CreateFrame("Button", nil, c)
    self.info.bg = Rect(self.info, "BACKGROUND", 0, 1, 1, 0xE1 / 255, 1)
    self.info.bg:SetAllPoints(self.info)
    self.info.line = Rect(self.info, "BORDER", 0, 0x71 / 255, 0x6F / 255, 0x64 / 255, 1)
    self.info.icon = self.info:CreateTexture(nil, "ARTWORK")
    IconTex(self.info.icon, "shield", true)
    self.info.text = Text(self.info, "OVERLAY", 11)
    self.info.hl = Rect(self.info, "HIGHLIGHT", 0, 0x31 / 255, 0x6A / 255, 0xC5 / 255, 1)
    self.info.hl:SetAllPoints(self.info)
    self.info:SetScript("OnEnter", function() self.info.text:SetTextColor(1, 1, 1, 1) end)
    self.info:SetScript("OnLeave", function() self.info.text:SetTextColor(0, 0, 0, 1) end)
    self.info:SetScript("OnClick", function(b) Safe(self.InfoMenu, self, b) end)
    self.info:Hide()

    -- page
    self.view = Web:NewView(c)
    local v = self.view
    v.onLink = function(href) Safe(self.Follow, self, href) end
    v.onHover = function(url) self:SetStatus(url, true) end
    v.onReload = function(keep) self:Refresh(keep) end
    v.onPopup = function(url, w, h) self:BlockedPopup(url, w, h) end
    v.onPicture = function(name, left) self:OnPicture(name, left) end
    v.onBack = function() self:Back() end
    v.frame:HookScript("OnMouseDown", function()
        if self.addr then self.addr:ClearFocus() end
    end)

    -- status bar
    self.sb = CreateFrame("Frame", nil, c)
    self.sb:EnableMouse(true)
    self.sb.bg = Rect(self.sb, "BACKGROUND", 0, 0xEC / 255, 0xE9 / 255, 0xD8 / 255, 1)
    self.sb.bg:SetAllPoints(self.sb)
    self.sb.shade = Rect(self.sb, "BORDER", 0, 0x32 / 255, 0x32 / 255, 0x32 / 255, 0.35)
    self.sb.icon = self.sb:CreateTexture(nil, "ARTWORK")
    IconTex(self.sb.icon, "page", true)
    self.sb.text = Text(self.sb, "OVERLAY", 11)
    self.sb.panes = {}
    for i = 1, 6 do
        self.sb.panes[i] = { Rect(self.sb, "BORDER", 1, 0, 0, 0, 0.15), Rect(self.sb, "BORDER", 1, 1, 1, 1, 0.7) }
    end
    self.sb.prog = {}
    for i = 1, 14 do
        local t = Rect(self.sb, "ARTWORK", 1, 0x2F / 255, 0xC0 / 255, 0x30 / 255, 1)
        Grad(t, false, { 0x22 / 255, 0x9C / 255, 0x22 / 255 }, { 0x9C / 255, 0xEE / 255, 0x9C / 255 })
        t:Hide()
        self.sb.prog[i] = t
    end
    self.sb.globe = self.sb:CreateTexture(nil, "ARTWORK")
    IconTex(self.sb.globe, "earth", true)
    self.sb.zone = Text(self.sb, "OVERLAY", 11)
    self.sb.grip = {}
    for i = 1, 6 do
        self.sb.grip[i] = { Rect(self.sb, "ARTWORK", 2, 0, 0, 0, 0.25), Rect(self.sb, "ARTWORK", 2, 1, 1, 1, 1) }
    end

    -- the loading driver
    self.driver = CreateFrame("Frame", nil, c)
    self.driver:Hide()
    self.driver:SetScript("OnUpdate", function(_, e) Safe(self.Tick, self, e) end)
end

function Win:Relevel()
    local c = self.c
    if not c then return end
    local L = c:GetFrameLevel()
    self.view.frame:SetFrameLevel(L + 1)
    self.view:Relevel()
    local top = L + 20
    self.rebar:SetFrameLevel(top)
    if self.menu then
        self.menu:SetFrameLevel(top + 1)
        for _, m in ipairs(self.menu.items) do m:SetFrameLevel(top + 2) end
        self.throb:SetFrameLevel(top + 1)
        self.tb:SetFrameLevel(top + 1)
        for _, b in pairs(self.btn) do
            b:SetFrameLevel(top + 2)
            if b.arrowHit then b.arrowHit:SetFrameLevel(top + 3) end
        end
        self.ab:SetFrameLevel(top + 1)
        self.ab.box:SetFrameLevel(top + 2)
        self.addr:SetFrameLevel(top + 3)
        self.ab.drop:SetFrameLevel(top + 4)
        self.ab.go:SetFrameLevel(top + 2)
        self.ab.links:SetFrameLevel(top + 2)
    end
    self.info:SetFrameLevel(top)
    self.sb:SetFrameLevel(top)
end

function Win:ClientSize()
    local k = K()
    local cw, ch
    if self.win and self.win.GetClientSize then
        local ok, a, b = pcall(self.win.GetClientSize, self.win)
        if ok then cw, ch = a, b end
    end
    if not cw or cw <= 0 then
        local w, h = self.c:GetWidth(), self.c:GetHeight()
        if w and w > 0 then cw, ch = w / k, h / k end
    end
    if not cw or cw <= 0 then cw, ch = self.w or 780, self.h or 540 end
    return cw, ch
end

function Win:Layout()
    if not self.c then return end
    local k = K()
    self.k = k
    local cw, ch = self:ClientSize()
    local c = self.c
    local y = 0
    if not self.popup then
        local rebarH = MENU_H + TB_H + ADDR_H
        self.rebar:ClearAllPoints()
        self.rebar:SetPoint("TOPLEFT", c, "TOPLEFT", 0, 0)
        self.rebar:SetSize(cw * k, rebarH * k)
        -- menu band
        self.menu:ClearAllPoints()
        self.menu:SetPoint("TOPLEFT", self.rebar, "TOPLEFT", 0, 0)
        self.menu:SetSize((cw - THROB_W) * k, MENU_H * k)
        local x = 2
        for _, m in ipairs(self.menu.items) do
            Font(m.text, 11)
            m.text:SetText(m.name)
            local w = floor(m.text:GetStringWidth() / k + 0.5) + 12
            m:ClearAllPoints()
            m:SetPoint("TOPLEFT", self.menu, "TOPLEFT", x * k, -1 * k)
            m:SetSize(w * k, (MENU_H - 2) * k)
            m.text:ClearAllPoints()
            m.text:SetPoint("LEFT", m, "LEFT", 6 * k, 0)
            x = x + w
        end
        self.menu.line1:ClearAllPoints()
        self.menu.line1:SetPoint("BOTTOMLEFT", self.menu, "BOTTOMLEFT", 0, 0)
        self.menu.line1:SetPoint("BOTTOMRIGHT", self.menu, "BOTTOMRIGHT", 0, 0)
        self.menu.line1:SetHeight(k)
        self.menu.line2:ClearAllPoints()
        self.menu.line2:SetPoint("TOPLEFT", self.rebar, "TOPLEFT", 0, -MENU_H * k)
        self.menu.line2:SetPoint("TOPRIGHT", self.rebar, "TOPRIGHT", 0, -MENU_H * k)
        self.menu.line2:SetHeight(k)
        self.throb:ClearAllPoints()
        self.throb:SetPoint("TOPRIGHT", self.rebar, "TOPRIGHT", 0, 0)
        self.throb:SetSize(THROB_W * k, MENU_H * k)
        self.throb.tex:ClearAllPoints()
        self.throb.tex:SetPoint("CENTER", self.throb, "CENTER", 0, 0)
        self.throb.tex:SetSize(42 * k, 24 * k)
        self.throb.edge:ClearAllPoints()
        self.throb.edge:SetPoint("TOPLEFT"); self.throb.edge:SetPoint("BOTTOMLEFT"); self.throb.edge:SetWidth(k)
        self.throb.edge2:ClearAllPoints()
        self.throb.edge2:SetPoint("BOTTOMLEFT"); self.throb.edge2:SetPoint("BOTTOMRIGHT"); self.throb.edge2:SetHeight(k)
        -- toolbar
        self.tb:ClearAllPoints()
        self.tb:SetPoint("TOPLEFT", self.rebar, "TOPLEFT", 0, -MENU_H * k)
        self.tb:SetSize(cw * k, TB_H * k)
        x = 3
        local si = 0
        for _, key in ipairs(self.order) do
            if key == "|" then
                si = si + 1
                local s = self.seps[si]
                s:ClearAllPoints()
                s:SetPoint("TOPLEFT", self.tb, "TOPLEFT", (x + 2) * k, -4 * k)
                s:SetSize(k, (TB_H - 8) * k)
                x = x + 5
            else
                local b = self.btn[key]
                local w = self:LayoutToolButton(b, x, k)
                b:SetShown(x + w < cw)
                x = x + w
            end
        end
        self.tb.line:ClearAllPoints()
        self.tb.line:SetPoint("BOTTOMLEFT"); self.tb.line:SetPoint("BOTTOMRIGHT"); self.tb.line:SetHeight(k)
        -- address band
        local ab = self.ab
        ab:ClearAllPoints()
        ab:SetPoint("TOPLEFT", self.rebar, "TOPLEFT", 0, -(MENU_H + TB_H) * k)
        ab:SetSize(cw * k, ADDR_H * k)
        ab.line:ClearAllPoints()
        ab.line:SetPoint("TOPLEFT"); ab.line:SetPoint("TOPRIGHT"); ab.line:SetHeight(k)
        Font(ab.label, 11); ab.label:SetText("Address")
        ab.label:ClearAllPoints()
        ab.label:SetPoint("LEFT", ab, "LEFT", 6 * k, 0)
        local lw = floor(ab.label:GetStringWidth() / k + 0.5)
        Font(ab.links.text, 11); ab.links.text:SetText("Links")
        local linksW = floor(ab.links.text:GetStringWidth() / k + 0.5) + 24
        Font(ab.go.text, 11); ab.go.text:SetText("Go")
        local goW = floor(ab.go.text:GetStringWidth() / k + 0.5) + 26
        local boxX = 6 + lw + 6
        local boxW = max(60, cw - boxX - goW - linksW - 8)
        ab.box:ClearAllPoints()
        ab.box:SetPoint("TOPLEFT", ab, "TOPLEFT", boxX * k, -2 * k)
        ab.box:SetSize(boxW * k, (ADDR_H - 4) * k)
        local E, one = ab.box.edges, k
        E[1]:ClearAllPoints(); E[1]:SetPoint("TOPLEFT"); E[1]:SetPoint("TOPRIGHT"); E[1]:SetHeight(one)
        E[2]:ClearAllPoints(); E[2]:SetPoint("BOTTOMLEFT"); E[2]:SetPoint("BOTTOMRIGHT"); E[2]:SetHeight(one)
        E[3]:ClearAllPoints(); E[3]:SetPoint("TOPLEFT"); E[3]:SetPoint("BOTTOMLEFT"); E[3]:SetWidth(one)
        E[4]:ClearAllPoints(); E[4]:SetPoint("TOPRIGHT"); E[4]:SetPoint("BOTTOMRIGHT"); E[4]:SetWidth(one)
        ab.icon:SetSize(16 * k, 16 * k)
        ab.icon:ClearAllPoints(); ab.icon:SetPoint("LEFT", ab.box, "LEFT", 2 * k, 0)
        ab.drop:SetSize(15 * k, 18 * k)
        ab.drop:ClearAllPoints(); ab.drop:SetPoint("RIGHT", ab.box, "RIGHT", -1 * k, 0)
        Font(self.addr, 11)
        self.addr:ClearAllPoints()
        self.addr:SetPoint("TOPLEFT", ab.box, "TOPLEFT", 21 * k, -1 * k)
        self.addr:SetPoint("BOTTOMRIGHT", ab.box, "BOTTOMRIGHT", -18 * k, 1 * k)
        ab.go:ClearAllPoints()
        ab.go:SetPoint("TOPLEFT", ab.box, "TOPRIGHT", 3 * k, 0)
        ab.go:SetSize((goW - 4) * k, (ADDR_H - 4) * k)
        ab.go.icon:SetSize(14 * k, 14 * k)
        ab.go.icon:ClearAllPoints(); ab.go.icon:SetPoint("LEFT", ab.go, "LEFT", 3 * k, 0)
        ab.go.text:ClearAllPoints(); ab.go.text:SetPoint("LEFT", ab.go, "LEFT", 20 * k, 0)
        ab.sep:ClearAllPoints()
        ab.sep:SetPoint("TOPLEFT", ab.go, "TOPRIGHT", 3 * k, 1 * k)
        ab.sep:SetSize(k, ADDR_H * k)
        ab.sep2:ClearAllPoints()
        ab.sep2:SetPoint("TOPLEFT", ab.sep, "TOPRIGHT", 0, 0)
        ab.sep2:SetSize(k, ADDR_H * k)
        ab.links:ClearAllPoints()
        ab.links:SetPoint("TOPLEFT", ab.sep2, "TOPRIGHT", 0, -2 * k)
        ab.links:SetSize((linksW - 2) * k, (ADDR_H - 4) * k)
        ab.links.text:ClearAllPoints(); ab.links.text:SetPoint("LEFT", ab.links, "LEFT", 5 * k, 0)
        ab.links.chev:SetSize(8 * k, 5 * k)
        ab.links.chev:ClearAllPoints(); ab.links.chev:SetPoint("TOPRIGHT", ab.links, "TOPRIGHT", -3 * k, -4 * k)
        y = rebarH
    else
        self.rebar:Hide()
    end
    self.rebar.shadow:ClearAllPoints()
    self.rebar.shadow:SetPoint("TOPLEFT", c, "TOPLEFT", 0, -y * k)
    self.rebar.shadow:SetSize(cw * k, k)
    y = y + 1
    -- info bar
    if self.infoShown then
        self.info:ClearAllPoints()
        self.info:SetPoint("TOPLEFT", c, "TOPLEFT", 0, -y * k)
        self.info:SetSize(cw * k, INFO_H * k)
        self.info.line:ClearAllPoints()
        self.info.line:SetPoint("BOTTOMLEFT"); self.info.line:SetPoint("BOTTOMRIGHT"); self.info.line:SetHeight(k)
        self.info.icon:SetSize(16 * k, 16 * k)
        self.info.icon:ClearAllPoints(); self.info.icon:SetPoint("LEFT", self.info, "LEFT", 4 * k, 0)
        Font(self.info.text, 11)
        self.info.text:SetText("Pop-up blocked. To see this pop-up or additional options click here...")
        self.info.text:ClearAllPoints(); self.info.text:SetPoint("LEFT", self.info, "LEFT", 24 * k, 0)
        self.info:Show()
        y = y + INFO_H
    else
        self.info:Hide()
    end
    -- page
    local vh = ch - y - STATUS_H
    self.view.frame:ClearAllPoints()
    self.view.frame:SetPoint("TOPLEFT", c, "TOPLEFT", 1 * k, -y * k)
    self.view.frame:SetSize((cw - 1) * k, max(1, vh) * k)
    self.view:SetSize(cw - 1, max(10, vh), k)
    -- the page was laid out for another width / scale: lay it out again (debounced while dragging)
    if self.shown and not self.loadingNow and (self.renderK ~= k or self.renderW ~= cw - 1) then
        self:ScheduleRerender()
    end
    self.pageEdge = self.pageEdge or Rect(c, "BORDER", 0, 0x6F / 255, 0x6F / 255, 0x6F / 255, 1)
    self.pageEdge:ClearAllPoints()
    self.pageEdge:SetPoint("TOPLEFT", c, "TOPLEFT", 0, -y * k)
    self.pageEdge:SetSize(k, max(1, vh) * k)
    -- status bar
    local sb = self.sb
    sb:ClearAllPoints()
    sb:SetPoint("BOTTOMLEFT", c, "BOTTOMLEFT", 0, 0)
    sb:SetSize(cw * k, STATUS_H * k)
    sb.shade:ClearAllPoints()
    sb.shade:SetPoint("TOPLEFT"); sb.shade:SetPoint("TOPRIGHT"); sb.shade:SetHeight(k)
    sb.icon:SetSize(16 * k, 16 * k)
    sb.icon:ClearAllPoints(); sb.icon:SetPoint("LEFT", sb, "LEFT", 3 * k, 0)
    Font(sb.text, 11)
    Font(sb.zone, 11)
    sb.zone:SetText("Internet")
    -- panes right to left: zone (150), 4 x 22, progress (110)
    local px = cw - 150
    sb.zoneX = px
    local edges = { px }
    for i = 1, 4 do px = px - 22; edges[#edges + 1] = px end
    local progW = 110
    px = px - progW
    edges[#edges + 1] = px
    self.progX, self.progW = px, progW
    for i, pn in ipairs(sb.panes) do
        local ex = edges[i]
        for j, t in ipairs(pn) do
            t:SetShown(ex ~= nil and ex > 40)
            if ex then
                t:ClearAllPoints()
                t:SetPoint("TOPLEFT", sb, "TOPLEFT", (ex + j - 1) * k, -3 * k)
                t:SetSize(k, (STATUS_H - 5) * k)
            end
        end
    end
    sb.text:ClearAllPoints()
    sb.text:SetPoint("LEFT", sb, "LEFT", 22 * k, 0)
    sb.text:SetPoint("RIGHT", sb, "LEFT", (self.progX - 4) * k, 0)
    sb.globe:SetSize(16 * k, 16 * k)
    sb.globe:ClearAllPoints(); sb.globe:SetPoint("LEFT", sb, "LEFT", (sb.zoneX + 6) * k, 0)
    sb.zone:ClearAllPoints(); sb.zone:SetPoint("LEFT", sb, "LEFT", (sb.zoneX + 26) * k, 0)
    -- size grip dots
    local dots = { { 3, 0 }, { 7, 0 }, { 11, 0 }, { 7, 4 }, { 11, 4 }, { 11, 8 } }
    for i, d in ipairs(sb.grip) do
        local gx, gy = d[1], d[2]
        local x0, y0 = dots[i][1], dots[i][2]
        gx:ClearAllPoints(); gx:SetSize(2 * k, 2 * k)
        gx:SetPoint("BOTTOMRIGHT", sb, "BOTTOMRIGHT", -(14 - x0 - 1) * k, (3 + y0 + 1) * k)
        gy:ClearAllPoints(); gy:SetSize(2 * k, 2 * k)
        gy:SetPoint("BOTTOMRIGHT", sb, "BOTTOMRIGHT", -(14 - x0 - 2) * k, (3 + y0) * k)
        gx:SetShown(self.win.resizable ~= false); gy:SetShown(self.win.resizable ~= false)
    end
    self:LayoutProgress()
    self:RefreshStatus()
    self:Relevel()
end

function Win:LayoutProgress()
    local k, sb = self.k or K(), self.sb
    local n = floor(self.progress or 0)
    local seg, gap = 6, 2
    local count = floor((self.progW - 8) / (seg + gap))
    for i, t in ipairs(sb.prog) do
        if i <= count and self.loadingNow and (i / count) <= (self.progress or 0) + 1e-6 then
            t:ClearAllPoints()
            t:SetPoint("TOPLEFT", sb, "TOPLEFT", (self.progX + 4 + (i - 1) * (seg + gap)) * k, -6 * k)
            t:SetSize(seg * k, (STATUS_H - 11) * k)
            t:Show()
        else
            t:Hide()
        end
    end
end

---------------------------------------------------------------------------------------------------
-- status bar / throbber / title
---------------------------------------------------------------------------------------------------
function Win:SetStatus(text, hover)
    if hover then self.hoverText = text else self.statusText = text end
    self:RefreshStatus()
end

function Win:RefreshStatus()
    if not self.sb then return end
    local t = self.hoverText or self.statusText or "Done"
    Font(self.sb.text, 11)
    self.sb.text:SetText(t)
end

function Win:SetThrobFrame(i)
    if not self.throb then return end
    local col, row = i % 6, floor(i / 6)
    self.throb.tex:SetTexCoord(col * 42 / 256, (col * 42 + 42) / 256, row * 24 / 64, (row * 24 + 24) / 64)
end

function Win:SetTitle(t)
    self.title = t
    local full = (t and t ~= "" and t or (self.u and self.u.url or "about:blank")) .. TITLE_SUFFIX
    if self.win and self.win.SetTitle then pcall(self.win.SetTitle, self.win, full) end
end

function Win:UpdateButtons()
    if not self.btn then return end
    self:SetButtonEnabled(self.btn.back, self.pos and self.pos > 1)
    self:SetButtonEnabled(self.btn.forward, self.pos and self.pos < #self.hist)
end

---------------------------------------------------------------------------------------------------
-- navigation
---------------------------------------------------------------------------------------------------
function Win:HomeURL()
    local d = DB()
    return d.home or HOME
end

local function FakeIP(host)
    local h = 0
    for i = 1, #host do h = (h * 31 + host:byte(i)) % 16777216 end
    return ("%d.%d.%d.%d"):format(64 + h % 150, floor(h / 256) % 256, floor(h / 65536) % 256, 1 + h % 250)
end

function Win:Follow(href)
    if type(href) == "function" then
        self.view:Action(href)
        return
    end
    if type(href) ~= "string" or href == "" then return end
    if href:find("^javascript:") then return end
    if href == "#top" then self.view:ScrollTo(0) return end
    self:Navigate(href)
end

-- opts: { typed, fromHistory, reload, keepScroll, instant }
function Win:Navigate(url, opts)
    opts = opts or {}
    local u = Web:ParseURL(url, self.u)
    if not u then return end
    if opts.typed then
        local d = DB()
        d.typed = d.typed or {}
        for i = #d.typed, 1, -1 do if d.typed[i] == u.url then table.remove(d.typed, i) end end
        table.insert(d.typed, 1, u.url)
        while #d.typed > 12 do table.remove(d.typed) end
    end
    self:Stop(true)
    self:LeavePage()
    self.hoverText = nil
    Play("ie_click")
    if self.infoShown then          -- the Information Bar goes away with the page
        self.infoShown = false
        self:Layout()
    end
    self.loadId = (self.loadId or 0) + 1
    self.target = u
    self.targetOpts = opts
    if self.addr then
        self.addr:SetText(u.url)
        self.addr:SetCursorPosition(0)
    end
    self.page, self.pageU = Web:Fetch(u, { ie = self, reload = opts.reload })
    -- the stages of a 2004 page load
    local st = {}
    local t = 0
    local function add(dt, fn) t = t + dt; st[#st + 1] = { t = t, fn = fn } end
    if not session.dialed and not opts.instant then
        session.dialed = true
        if not (ns.db and ns.db.sound == false) and PlaySoundFile then
            local ok, _, handle = pcall(PlaySoundFile, MEDIA .. "web_dialup.ogg", "Master")
            if ok then self.dialHandle = handle end
        end
        add(0, function() self:SetStatus("Dialing MSN (555-0142)...") ; self.progress = 0.04 end)
        add(1.1, function() self:SetStatus("Verifying username and password...") ; self.progress = 0.10 end)
        add(0.9, function() self:SetStatus("Registering your computer on the network...") ; self.progress = 0.16 end)
        add(0.7, function() end)
    end
    local host = u.host
    local fast = opts.instant or opts.fromHistory
    add(0, function() self:SetStatus("Finding site: " .. host) ; self.progress = max(self.progress or 0, 0.2) end)
    if not self.page then
        add(fast and 0.3 or 1.3, function() self:ShowError(u) end)
    else
        add(fast and 0.05 or (0.15 + random() * 0.2), function()
            self:SetStatus("Connecting to site " .. FakeIP(host)) ; self.progress = 0.3
        end)
        add(fast and 0.05 or (0.12 + random() * 0.15), function()
            self:SetStatus("Website found. Waiting for reply...") ; self.progress = 0.4
        end)
        add(fast and 0.05 or (0.2 + random() * 0.35), function()
            self:SetStatus("Opening page " .. u.url .. "...") ; self.progress = 0.55
            self:ShowPage()
        end)
    end
    self.stages, self.stageT, self.stageI = st, 0, 1
    self.loadingNow = true
    self.progress = 0
    self.throbT = 0
    self.driver:Show()
    self:LayoutProgress()
end

function Win:ScheduleRerender()
    self.rrToken = (self.rrToken or 0) + 1
    local token = self.rrToken
    local function run()
        if token ~= self.rrToken or not self.shown or self.loadingNow then return end
        local d = DB()
        self.view.textScale = d.textScale or 1
        local ok, err = pcall(self.view.Render, self.view, self.shown, { url = self.u and self.u.url, host = self.u and self.u.host,
                              visited = d.visited, keepScroll = true, noFocus = true })
        if not ok then Report(err) end
        self.renderK, self.renderW = self.k or K(), self.view.viewW + 17
    end
    if C_Timer and C_Timer.After then C_Timer.After(0.15, run) else run() end
end

function Win:LeavePage()
    local p = self.shown
    if p and p.onHide then
        local ok, err = pcall(p.onHide, self.view:Ctx())
        if not ok then Report(err) end
    end
    self.shown = nil
end

-- the page arrives: build it hidden behind the reveal, then let it come in
function Win:ShowPage()
    local u, page, opts = self.pageU or self.target, self.page, self.targetOpts or {}
    self.u = u
    self:Commit(u, page.title)
    local d = DB()
    d.visited = d.visited or {}
    if not d.visited[u.url] then
        d.visitedN = (d.visitedN or 0) + 1
        if d.visitedN > 400 then d.visited, d.visitedN = {}, 1 end   -- "Clear History"
    end
    d.visited[u.url] = true
    self.view.textScale = d.textScale or 1
    local keep = opts.keepScroll
    local ok, err = pcall(self.view.Render, self.view, page, { loading = true, url = u.url, host = u.host,
                          visited = d.visited, keepScroll = false, noFocus = self.popup })
    if not ok then
        Report(err)
        page = { title = "HTTP 500 Internal server error", bg = "#FFFFFF", face = "tahoma", size = 11,
                 { t = "p", "The website cannot display the page", size = 17, bold = true, mb = 8 },
                 { t = "p", "HTTP 500 - Internal server error" } }
        self.page = page
        self.view:Render(page, { loading = true, url = u.url, host = u.host })
    end
    self.renderK, self.renderW = self.k or K(), self.view.viewW + 17
    if keep and type(keep) == "number" then self.view:ScrollTo(keep) end
    self.revealT = 0
    self.revealDur = (opts.instant or opts.fromHistory) and 0.12 or (0.25 + min(0.6, self.view.contentH / 2500))
    self.view:SetReveal(0)
    self.shown = page
    if page.onShow then
        local ok, err = pcall(page.onShow, self.view:Ctx())
        if not ok then Report(err) end
    end
    if page.popup and not session.popupShown and not self.popup then
        self.wantPopup = page.popup
    end
end

-- history bookkeeping (on arrival, like IE)
function Win:Commit(u, title)
    local opts = self.targetOpts or {}
    self.hist = self.hist or {}
    if opts.fromHistory then
        self.pos = opts.fromHistory
    elseif opts.reload then
        -- same entry
    else
        if self.pos and self.hist[self.pos] and self.view then self.hist[self.pos].scroll = self.view.scroll end
        local pos = (self.pos or 0) + 1
        for i = #self.hist, pos, -1 do self.hist[i] = nil end
        if not (self.hist[pos - 1] and self.hist[pos - 1].url == u.url) then
            self.hist[pos] = { url = u.url, title = title or u.url }
            self.pos = pos
        end
    end
    if self.hist[self.pos or 0] then self.hist[self.pos].title = title or u.url end
    self:SetTitle(title or u.url)
    if self.addr then self.addr:SetText(u.url); self.addr:SetCursorPosition(0) end
    self:UpdateButtons()
end

function Win:ShowError(u)
    local page = IE.ErrorPage(u)
    self.page, self.pageU = page, u
    self:ShowPage()
    self:SetTitle("Cannot find server")
end

function Win:Tick(e)
    -- throbber
    if self.loadingNow then
        self.throbT = (self.throbT or 0) + e
        self:SetThrobFrame(1 + floor(self.throbT * 12) % 11)
    end
    if self.loadingNow then self:LayoutProgress() end
    -- stages
    if self.stages then
        self.stageT = self.stageT + e
        while self.stages and self.stages[self.stageI] and self.stageT >= self.stages[self.stageI].t do
            local s = self.stages[self.stageI]
            self.stageI = self.stageI + 1
            s.fn()
            if self.stages and not self.stages[self.stageI] then self.stages = nil end
        end
    end
    -- reveal
    if self.revealT then
        self.revealT = self.revealT + e
        local f = min(1, self.revealT / max(0.01, self.revealDur))
        local v = self.view
        local total = max(v.contentH, v.viewH)
        if f >= 1 then
            self.revealT = nil
            v:SetReveal(nil)
            v.loading = false
            self.progress = 0.85
            if v.pending then
                v:CheckAnim()   -- pictures pop in one by one (OnPicture)
            else
                self:Done()
            end
        else
            -- dial-up style: in chunks
            local px = floor(total * f / 40) * 40
            v:SetReveal(px)
            self.progress = 0.55 + 0.3 * f
        end
        self:LayoutProgress()
    end
    if not self.loadingNow and not self.stages and not self.revealT then
        self.driver:Hide()
    end
end

function Win:OnPicture(name, left)
    if not self.loadingNow then return end
    if name and left > 0 then
        local host = self.u and self.u.host or "www"
        self:SetStatus(("(%d items remaining) Downloading picture http://%s/images/%s.gif..."):format(left, host, tostring(name)))
        self.progress = min(0.98, (self.progress or 0.85) + 0.03)
        self:LayoutProgress()
    elseif left == 0 then
        self:Done()
    end
end

function Win:Done()
    self.loadingNow = false
    self.progress = 0
    self:SetThrobFrame(0)
    self:SetStatus(nil)
    self:LayoutProgress()
    if self.wantPopup then
        local p = self.wantPopup
        self.wantPopup = nil
        self:BlockedPopup(p.url, p.w, p.h)
    end
end

function Win:Stop(silent)
    if self.dialHandle and not silent then
        pcall(StopSound, self.dialHandle)
        self.dialHandle = nil
    end
    if not self.loadingNow and not self.stages then return end
    local wasStages = self.stages ~= nil and not self.shown
    self.stages = nil
    if self.revealT then
        self.revealT = nil
        self.view:SetReveal(nil)
        self.view.loading = false
    end
    self.view:FlushPending()
    self.loadingNow = false
    self:SetThrobFrame(0)
    self.progress = 0
    self:LayoutProgress()
    if not silent then
        self:SetStatus(nil)
        if wasStages and self.u and self.addr then self.addr:SetText(self.u.url) end
    end
end

function Win:Refresh(keep)
    if not self.u then return self:Navigate(self:HomeURL()) end
    self:Navigate(self.u.url, { reload = true, keepScroll = keep and self.view.scroll or nil })
end

function Win:Back()
    if self.pos and self.pos > 1 then self:GoHistory(self.pos - 1) end
end

function Win:Forward()
    if self.pos and self.pos < #self.hist then self:GoHistory(self.pos + 1) end
end

function Win:GoHistory(i)
    local h = self.hist[i]
    if not h then return end
    if self.hist[self.pos] then self.hist[self.pos].scroll = self.view.scroll end
    self:Navigate(h.url, { fromHistory = i, keepScroll = h.scroll })
end

---------------------------------------------------------------------------------------------------
-- menus
---------------------------------------------------------------------------------------------------
function Win:HistoryMenu(dir, anchor, all)
    local items = {}
    if all then
        for i = #self.hist, 1, -1 do
            local h = self.hist[i]
            items[#items + 1] = { h.title, function() self:GoHistory(i) end }
        end
    elseif dir < 0 then
        for i = (self.pos or 1) - 1, max(1, (self.pos or 1) - 9), -1 do
            local h = self.hist[i]
            items[#items + 1] = { h.title, function() self:GoHistory(i) end }
        end
    else
        for i = (self.pos or 1) + 1, min(#self.hist, (self.pos or 1) + 9) do
            local h = self.hist[i]
            items[#items + 1] = { h.title, function() self:GoHistory(i) end }
        end
    end
    if #items == 0 then return end
    items[#items + 1] = "-"
    items[#items + 1] = { "History", function() self:HistoryMenu(-1, anchor, true) end }
    Popup(items, anchor)
end

function IE.Favorites()
    local list = {
        { "MSN.com", "http://www.msn.com/" },
        { "Google", "http://www.google.com/" },
        { "MySpace.com", "http://www.myspace.com/" },
        { "Thottbot: World of Warcraft", "http://www.thottbot.com/" },
        { "MSN Hotmail", "http://www.hotmail.com/" },
        { "eBay - The World's Online Marketplace", "http://www.ebay.com/" },
        { "World of Warcraft Forums", "http://forums.worldofwarcraft.com/" },
        { "Radio Station Guide", "http://www.windowsmedia.com/radiotuner/" },
    }
    local d = DB()
    for _, f in ipairs(d.favs or {}) do list[#list + 1] = { f[1], f[2] } end
    return list
end

function Win:FavoritesMenu(anchor)
    local items = {
        { "Add to Favorites...", function() self:AddFavorite() end },
        { "Organize Favorites...", nil },
        "-",
        { "Links", { { "Customize Links", function() self:Navigate("http://www.microsoft.com/") end },
                     { "Free Hotmail", function() self:Navigate("http://www.hotmail.com/") end },
                     { "Windows", function() self:Navigate("http://www.microsoft.com/") end },
                     { "Windows Media", function() self:Navigate("http://www.windowsmedia.com/") end } },
          icon = { ICONS, 128 / 256, 144 / 256, 64 / 128, 80 / 128 } },
    }
    for _, f in ipairs(IE.Favorites()) do
        local url = f[2]
        items[#items + 1] = { f[1], function() self:Navigate(url) end, icon = { ICONS, 0, 16 / 256, 64 / 128, 80 / 128 } }
    end
    Popup(items, anchor)
end

function Win:AddFavorite()
    if not self.u then return end
    local d = DB()
    d.favs = d.favs or {}
    for _, f in ipairs(d.favs) do if f[2] == self.u.url then return end end
    d.favs[#d.favs + 1] = { self.title or self.u.url, self.u.url }
    if ns.WM and ns.WM.MessageBox then
        pcall(ns.WM.MessageBox, ns.WM, "Add Favorite", "Internet Explorer has added '" .. (self.title or self.u.url)
            .. "' to your Favorites list.", "info", { "OK" })
    end
end

function Win:TypedMenu(anchor)
    local d = DB()
    local items = {}
    for _, url in ipairs(d.typed or {}) do
        items[#items + 1] = { url, function() self:Navigate(url) end }
    end
    if #items == 0 then items[1] = { self:HomeURL(), function() self:Navigate(self:HomeURL()) end } end
    Popup(items, anchor)
end

function Win:LinksMenu(anchor)
    Popup({
        { "Customize Links", function() self:Navigate("http://www.microsoft.com/isapi/redir.dll?prd=ie&pver=6&ar=CLinks") end },
        { "Free Hotmail", function() self:Navigate("http://www.hotmail.com/") end },
        { "Windows", function() self:Navigate("http://www.microsoft.com/windows/") end },
        { "Windows Marketplace", function() self:Navigate("http://www.windowsmarketplace.com/") end },
        { "Windows Media", function() self:Navigate("http://www.windowsmedia.com/") end },
    }, anchor)
end

function Win:MailMenu(anchor)
    Popup({
        { "Read Mail", function() self:Navigate("http://www.hotmail.com/") end },
        { "New Message...", function() self:Navigate("http://www.hotmail.com/compose") end },
        { "Send a Link...", nil },
        { "Send Page...", nil },
        "-",
        { "Read News", nil },
    }, anchor)
end

function Win:Print()
    if ns.WM and ns.WM.MessageBox then
        pcall(ns.WM.MessageBox, ns.WM, "Printers", "Before you can perform printer-related tasks such as page setup or "
            .. "printing a document, you need to install a printer. Do you want to install a printer now?",
            "question", { "Yes", "No" })
    end
end

function Win:SetTextScale(s)
    local d = DB()
    d.textScale = s
    if self.u then self:Navigate(self.u.url, { reload = true, instant = true, keepScroll = self.view.scroll }) end
end

function Win:OpenMenu(name, anchor)
    local me = self
    local items
    if name == "File" then
        items = {
            { "New", { { "Window", function() IE:Open(me.u and me.u.url or me:HomeURL(), { new = true }) end, shortcut = "Ctrl+N" },
                       "-", { "Message", function() me:Navigate("http://www.hotmail.com/compose") end }, { "Post", nil },
                       { "Contact", nil }, { "Internet Call", nil } } },
            { "Open...", function() if me.addr then me.addr:SetFocus() end end, shortcut = "Ctrl+O" },
            { "Edit with Notepad", nil },
            { "Save", nil, shortcut = "Ctrl+S" },
            { "Save As...", nil },
            "-",
            { "Page Setup...", nil },
            { "Print...", function() me:Print() end, shortcut = "Ctrl+P" },
            { "Print Preview...", nil },
            "-",
            { "Send", { { "Page by E-mail...", function() me:Navigate("http://www.hotmail.com/compose") end },
                        { "Link by E-mail...", function() me:Navigate("http://www.hotmail.com/compose") end },
                        { "Shortcut to Desktop", nil } } },
            { "Import and Export...", nil },
            "-",
            { "Properties", nil },
            { "Work Offline", nil },
            { "Close", function() me:Close() end },
        }
    elseif name == "Edit" then
        items = {
            { "Cut", nil, shortcut = "Ctrl+X" }, { "Copy", nil, shortcut = "Ctrl+C" }, { "Paste", nil, shortcut = "Ctrl+V" }, "-",
            { "Select All", nil, shortcut = "Ctrl+A" }, "-",
            { "Find (on This Page)...", nil, shortcut = "Ctrl+F" },
        }
    elseif name == "View" then
        local ts = (DB().textScale or 1)
        local function Size(label, v) return { label, function() me:SetTextScale(v) end, radio = true, checked = math.abs(ts - v) < 0.01 } end
        items = {
            { "Toolbars", { { "Standard Buttons", nil, checked = true }, { "Address Bar", nil, checked = true },
                            { "Links", nil }, "-", { "Lock the Toolbars", nil, checked = true }, { "Customize...", nil } } },
            { "Status Bar", nil, checked = true },
            { "Explorer Bar", { { "Search", function() me:Navigate("http://www.google.com/") end, shortcut = "Ctrl+E" },
                                { "Favorites", function() me:FavoritesMenu(anchor) end, shortcut = "Ctrl+I" },
                                { "History", function() me:HistoryMenu(-1, anchor, true) end, shortcut = "Ctrl+H" } } },
            "-",
            { "Go To", { { "Back", function() me:Back() end, shortcut = "Alt+Left Arrow", disabled = not (me.pos and me.pos > 1) },
                         { "Forward", function() me:Forward() end, shortcut = "Alt+Right Arrow", disabled = not (me.pos and me.pos < #me.hist) },
                         "-", { "Home Page", function() me:Navigate(me:HomeURL()) end, shortcut = "Alt+Home" } } },
            { "Stop", function() me:Stop() end, shortcut = "Esc" },
            { "Refresh", function() me:Refresh() end, shortcut = "F5" },
            "-",
            { "Text Size", { Size("Largest", 1.3), Size("Larger", 1.15), Size("Medium", 1), Size("Smaller", 0.9), Size("Smallest", 0.8) } },
            { "Encoding", { { "Auto-Select", nil }, "-", { "Western European (Windows)", nil, radio = true, checked = true } } },
            "-",
            { "Source", function() me:ViewSource() end },
            { "Privacy Report...", nil },
            { "Full Screen", function() if me.win.ToggleMaximize then pcall(me.win.ToggleMaximize, me.win) end end, shortcut = "F11" },
        }
    elseif name == "Favorites" then
        return self:FavoritesMenu(anchor)
    elseif name == "Tools" then
        items = {
            { "Mail and News", function() me:Navigate("http://www.hotmail.com/") end },
            { "Pop-up Blocker", nil },
            { "Manage Add-ons...", nil },
            { "Synchronize...", nil },
            { "Windows Update", function() me:Navigate("http://windowsupdate.microsoft.com/") end },
            "-",
            { "Windows Messenger", function() if ns.WM and ns.WM.Launch then pcall(ns.WM.Launch, ns.WM, "msnmsgr") end end },
            "-",
            { "Internet Options...", function() me:Options() end },
        }
    elseif name == "Help" then
        items = {
            { "Contents and Index", nil },
            { "Tip of the Day", nil },
            { "For Netscape Users", function() me:Navigate("http://www.microsoft.com/windows/ie/using/howto/netscape.mspx") end },
            { "Online Support", nil },
            { "Send Feedback", nil },
            "-",
            { "About Internet Explorer", function() me:About() end },
        }
    end
    if items then Popup(items, anchor) end
end

function Win:About()
    if ns.WM and ns.WM.MessageBox then
        pcall(ns.WM.MessageBox, ns.WM, "About Internet Explorer",
            "Microsoft(R) Internet Explorer\nVersion: 6.0.2900.2180.xpsp_sp2_rtm.040803-2158\nCipher Strength: 128-bit\n"
            .. "Product ID: 55274-640-1011873-23081\nUpdate Versions: ; SP2;\n\n"
            .. "Based on NCSA Mosaic. NCSA Mosaic(TM); was developed at the National Center for Supercomputing "
            .. "Applications at the University of Illinois at Urbana-Champaign.\n\nCopyright (C) 1995-2004 Microsoft Corp.",
            "info", { "OK" })
    end
end

function Win:Options()
    if ns.WM and ns.WM.MessageBox then
        pcall(ns.WM.MessageBox, ns.WM, "Internet Options",
            "Home page: " .. self:HomeURL() .. "\n\nMake the current page your home page?", "question", { "Use Current", "Use Default", "Cancel" },
            function(btn)
                local d = DB()
                if btn == 1 or btn == "Use Current" then d.home = self.u and self.u.url or nil
                elseif btn == 2 or btn == "Use Default" then d.home = nil end
            end)
    end
end

function Win:ViewSource()
    local u = self.u and self.u.url or "about:blank"
    local src = '<!DOCTYPE HTML PUBLIC "-//W3C//DTD HTML 4.01 Transitional//EN">\n<html>\n<head>\n<title>'
        .. (self.title or "") .. '</title>\n<meta http-equiv="Content-Type" content="text/html; charset=iso-8859-1">\n'
        .. '<script language="JavaScript">\n<!--\nfunction MM_preloadImages() { //v3.0\n}\n//-->\n</script>\n'
        .. '</head>\n<body bgcolor="#FFFFFF" onLoad="MM_preloadImages()">\n<!-- ' .. u .. ' -->\n<table width="100%" border="0" cellspacing="0" cellpadding="0">\n'
        .. '<tr><td><font face="Verdana" size="2"><img src="spacer.gif" width="1" height="1"></font></td></tr>\n</table>\n</body>\n</html>\n'
    if ns.WM and ns.WM.Launch and pcall(ns.WM.Launch, ns.WM, "notepad") then
        local np = ns.Accessories and ns.Accessories.Notepad
        if np and np.SetDoc then
            local name = ((self.u and self.u.host or "page"):gsub("^www%.", ""):gsub("%..*$", "")) .. "[1].htm"
            pcall(np.SetDoc, np, name, src)
        end
    end
end

---------------------------------------------------------------------------------------------------
-- XP SP2 pop-up blocker
---------------------------------------------------------------------------------------------------
function Win:BlockedPopup(url, w, h)
    if self.popup then return end
    self.blocked = { url = url, w = w, h = h }
    session.popupShown = true
    if not self.infoShown then
        self.infoShown = true
        Play("ie_popup")
        self:SetStatus("Pop-up blocked")
        if C_Timer and C_Timer.After then C_Timer.After(1.5, function() if self.statusText == "Pop-up blocked" then self:SetStatus(nil) end end) end
        self:Layout()
    end
end

function Win:InfoMenu(anchor)
    local b = self.blocked
    Popup({
        { "Temporarily Allow Pop-ups", function()
            self.infoShown = false
            self:Layout()
            if b then IE:Popup(b.url, b.w, b.h) end
        end },
        { "Always Allow Pop-ups from This Site...", function()
            self.infoShown = false
            self:Layout()
            if b then IE:Popup(b.url, b.w, b.h) end
        end },
        "-",
        { "Settings", nil },
        { "Information Bar Help", nil },
    }, anchor)
end

---------------------------------------------------------------------------------------------------
-- window lifecycle
---------------------------------------------------------------------------------------------------
function Win:Close()
    if self.win and self.win.Close then pcall(self.win.Close, self.win) end
end

function Win:OnClosed()
    self:Stop()
    self:LeavePage()
    if self.dialHandle then pcall(StopSound, self.dialHandle); self.dialHandle = nil end
    self.view:Clear()
    self.driver:Hide()
end

local nextId = 0
function IE:NewWindow(url, opts)
    opts = opts or {}
    if not (ns.WM and ns.WM.CreateWindow) then return nil end
    nextId = nextId + 1
    local self = setmetatable({ hist = {}, pos = 0, popup = opts.popup, w = opts.w, h = opts.h }, Win)
    local W = opts.w or 790
    local H = opts.h or 560
    local x = opts.x or (24 + ((nextId - 1) % 6) * 24)
    local y = opts.y or (16 + ((nextId - 1) % 6) * 22)
    local ok, win = pcall(ns.WM.CreateWindow, ns.WM, {
        id = "iexplore" .. nextId,
        title = (opts.popup and "about:blank" or "MSN.com") .. TITLE_SUFFIX,
        icon = { ICONS, 128 / 256, 160 / 256, 32 / 128, 64 / 128 },
        w = W + 8, h = H + 33, x = x, y = y, save = not opts.popup,
        minW = 260, minH = 180, resizable = true, maximizable = not opts.popup, taskbar = true,
        onClose = function()
            Safe(self.OnClosed, self)
            IE.windows[self] = nil
            IE.closed[#IE.closed + 1] = self
            if IE.main == self then IE.main = nil end
        end,
        onResize = function() Safe(self.Layout, self) end,
        onShow = function() Safe(self.Layout, self) end,
        onFocus = function() Safe(self.Relevel, self) end,
    })
    if not ok or not win then Report(win) return nil end
    self.win = win
    self:Build()
    IE.windows[self] = true
    if win.Open then pcall(win.Open, win) end
    if win.Focus then pcall(win.Focus, win) end
    self:Layout()
    self:Navigate(url or self:HomeURL(), { instant = opts.popup })
    return self
end

IE.closed = IE.closed or {}

-- a closed browser window comes back (WM windows live on after Close)
function Win:Reopen(url, opts)
    opts = opts or {}
    self.hist, self.pos, self.u, self.title, self.infoShown = {}, 0, nil, nil, false
    self.popup = opts.popup
    if opts.w and self.win.SetSize then pcall(self.win.SetSize, self.win, opts.w + 8, opts.h + 33) end
    if opts.x and self.win.SetPosition then pcall(self.win.SetPosition, self.win, opts.x, opts.y) end
    IE.windows[self] = true
    if self.win.Open then pcall(self.win.Open, self.win) end
    self:Layout()
    self:Navigate(url or self:HomeURL(), { instant = opts.popup })
    return self
end

-- open a URL: reuses the main browser window unless opts.new
function IE:Open(url, opts)
    opts = opts or {}
    if not opts.new and not opts.popup then
        local main = self.main
        if main and main.win and (not main.win.IsOpen or main.win:IsOpen()) and IE.windows[main] then
            if main.win.IsMinimized and main.win:IsMinimized() and main.win.Restore then pcall(main.win.Restore, main.win) end
            if main.win.Focus then pcall(main.win.Focus, main.win) end
            if url then main:Navigate(url) end
            return main
        end
    end
    for i, cw in ipairs(self.closed) do
        if (cw.popup and true or false) == (opts.popup and true or false) then
            table.remove(self.closed, i)
            cw:Reopen(url, opts)
            if not opts.popup and not (self.main and IE.windows[self.main]) then self.main = cw end
            return cw
        end
    end
    local w = self:NewWindow(url, opts)
    if w and not opts.popup and not opts.new then self.main = w end
    if w and not self.main then self.main = w end
    return w
end

function IE:Popup(url, w, h)
    return self:Open(url, { popup = true, new = true, w = w or 420, h = h or 300, x = 180 + random(0, 120), y = 90 + random(0, 80) })
end

---------------------------------------------------------------------------------------------------
-- "The page cannot be displayed" (IE 6 dnserror.htm, 1:1)
---------------------------------------------------------------------------------------------------
function IE.ErrorPage(u)
    local host = u and u.host or ""
    local B = function(...) return { t = "p", mb = 4, indent = 0, ... } end
    return {
        title = "Cannot find server", bg = "#FFFFFF", face = "tahoma", size = 11, color = "#000000", margin = 0,
        { t = "box", w = 400, pad = 12, padT = 16,
            { t = "row", gap = 10,
                { w = 32, { t = "img", icon = "info", w = 32, h = 32, noDelay = true } },
                { w = "*", { t = "p", "The page cannot be displayed", face = "tahoma", size = 17, bold = true, color = "#000000" } },
            },
            { t = "p", mt = 10, "The page you are looking for is currently unavailable. The Web site might be experiencing technical difficulties, or you may need to adjust your browser settings." },
            { t = "hr", mt = 10, mb = 8, color = "#C0C0C0" },
            { t = "p", "Please try the following:", mb = 6 },
            { t = "list", indent = 18,
                { "Click the ", { "Refresh", href = function(ctx) ctx.Reload(false) end }, " button, or try again later." },
                { "If you typed the page address in the Address bar, make sure that it is spelled correctly." },
                { "To check your connection settings, click the ", { "Tools", bold = true }, " menu, and then click ",
                  { "Internet Options", bold = true }, ". On the ", { "Connections", bold = true }, " tab, click ",
                  { "Settings", bold = true }, ". The settings should match those provided by your local area network (LAN) administrator or Internet service provider (ISP)." },
                { "See if your Internet connection settings are being detected. You can set Microsoft Windows to examine your network and automatically discover network connection settings (if your network administrator has enabled this setting)." },
                { "Some sites require 128-bit connection security. Click the ", { "Help", bold = true },
                  " menu and then click ", { "About Internet Explorer", bold = true }, " to determine what strength security you have installed." },
                { "If you are trying to reach a secure site, make sure your Security settings can support it. Click the ",
                  { "Tools", bold = true }, " menu, and then click ", { "Internet Options", bold = true }, ". On the Advanced tab, scroll to the Security section and check settings for SSL 2.0, SSL 3.0, TLS 1.0, PCT 1.0." },
                { "Click the ", { "Back", href = function(ctx) if ctx.view.onBack then ctx.view.onBack() end end }, " button to try another link." },
            },
            { t = "space", h = 14 },
            { t = "p", "Cannot find server or DNS Error", color = "#000000" },
            { t = "p", "Internet Explorer", mt = 2 },
        },
    }
end

---------------------------------------------------------------------------------------------------
-- shell registration
---------------------------------------------------------------------------------------------------
local registered = false
local function RegisterApp()
    if registered or not (ns.WM and ns.WM.RegisterApp) then return end
    registered = true
    local ok, err = pcall(ns.WM.RegisterApp, ns.WM, {
        id = "iexplore", name = "Internet Explorer",
        icon = { ICONS, 128 / 256, 160 / 256, 32 / 128, 64 / 128 },
        startMenu = "pinned", desktop = true, order = 1,
        launch = function(arg)
            local url = arg
            if type(arg) == "table" then url = arg.url end
            if type(url) ~= "string" or url == "" then url = nil end
            IE:Open(url)
        end,
    })
    if not ok then registered = false; Report(err) end
end

-- the WM may load before or after us: try now, and again at INIT
RegisterApp()
if ns.RegisterCallback then
    ns.RegisterCallback("INIT", function()
        RegisterApp()
        Web:DB()
    end)
    ns.RegisterCallback("LAYOUT", function()
        for w in pairs(IE.windows) do Safe(w.Layout, w) end
    end)
    ns.RegisterCallback("POWER", function(on)
        if not on then for w in pairs(IE.windows) do Safe(w.LeavePage, w) end end
    end)
end

