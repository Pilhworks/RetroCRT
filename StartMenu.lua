--[[ RetroCRT - StartMenu.lua
     The Windows XP (Luna) Start menu, opened by the taskbar's start button:

       +--------------------------------------------+
       | [portrait]  Charactername                  |  blue header, the player's portrait
       |--------------------------------------------|  (orange rule)
       | Internet            | My Documents         |
       | E-mail              | My Recent Documents >|
       | ------------------- | My Pictures          |
       | (frequent programs) | My Music             |
       |                     | My Computer          |
       |                     | -------------------- |
       |                     | Control Panel        |
       | ------------------- | Help and Support ... |
       | All Programs  >     | Run...               |
       |--------------------------------------------|
       |              [Log Off]  [Turn Off Computer]|
       +--------------------------------------------+

     All Programs cascades (Accessories, Games, Startup, IE, MSN, WMP + every registered app),
     Run... (XP Run dialog: mspaint, notepad, calc, cmd, winmine, sol, wmplayer, msnmsgr, iexplore
     [url], control, desk.cpl, any URL), Control Panel (Desktop.lua), Log Off / Turn Off Computer
     (the XP dialogs over a dimmed screen: Log Off -> Logout(), Stand By -> the monitor powers
     down until the next click, Turn Off -> Quit(), Restart -> ReloadUI()). Apps that are not
     registered are greyed out and do nothing. Click outside / Esc closes the menu.
     Levels 8750-8790 (above the taskbar, under the RetroCRT OSD and the CRT layers).
     Sizes / colours: the winXP clone's Footer/FooterMenu.js and SubMenu (XP measurements).
     Media: Media/xp_sm_icons.tga, xp_sm_user.tga, xp_sm_*.ogg (Microsoft art, personal use). ]]

local ADDON, ns = ...

local SM = {}
ns.StartMenu = SM

local floor, max, min = math.floor, math.max, math.min
local type, pairs, ipairs, pcall, tostring = type, pairs, ipairs, pcall, tostring

local MEDIA = ns.MEDIA or "Interface\\AddOns\\RetroCRT\\Media\\"
local ICONS = MEDIA .. "xp_sm_icons"
local LV = 8750

local MENU_W, COL_W = 380, 190
local HEAD_H, FOOT_H = 54, 36

-- xp_sm_icons.tga: 32x32 cells, 8 per row (rows 0-4), 16x16 cells at y >= 192 (16 per row)
local I32 = {
    iexplore = 0, msnmsgr = 1, outlook = 2, wmplayer = 3, mspaint = 4, notepad = 5, calc = 6, cmd = 7,
    winmine = 8, sol = 9, mydocs = 10, recent = 11, mypictures = 12, mymusic = 13, mycomputer = 14, control = 15,
    connect = 16, printers = 17, help = 18, search = 19, run = 20, logoff = 21, turnoff = 22, allprograms = 23,
    user = 24, tour = 25, access = 26, restart = 27, standby = 28, switchuser = 29, windows = 30, security = 31,
    network = 32, display = 33, sound = 34, folder = 35, app = 36, drive = 37, recycle = 38, crt = 39,
}
local I16 = {
    iexplore = 0, msnmsgr = 1, outlook = 2, wmplayer = 3, mspaint = 4, notepad = 5, calc = 6, cmd = 7,
    winmine = 8, sol = 9, group = 10, charmap = 11, wordpad = 12, explorer = 13, sndvol32 = 14, security = 15,
    folder = 16, help = 17, recent = 18, freecell = 19, spider = 20, hearts = 21, pinball = 22, access = 23,
    accessibility = 24, backup = 25, mycomputer = 26, control = 27, empty = 28, crt = 29, mydocs = 30, internetgames = 31,
}
SM.I32, SM.I16 = I32, I16

local function Icon32(name)
    local i = I32[name] or I32.app
    local x, y = (i % 8) * 32, floor(i / 8) * 32
    return { ICONS, x / 256, (x + 32) / 256, y / 256, (y + 32) / 256 }
end
local function Icon16(name)
    local i = I16[name]
    if not i then return nil end
    local x, y = (i % 16) * 16, 192 + floor(i / 16) * 16
    return { ICONS, x / 256, (x + 16) / 256, y / 256, (y + 16) / 256 }
end
SM.Icon32, SM.Icon16 = Icon32, Icon16

local function WM() return ns.WM end
local function K() return (ns.WM and ns.WM:K()) or 1 end
local function report(e) if ns.ReportError then ns.ReportError(e) end end
local function safecall(fn, ...)
    if type(fn) ~= "function" then return end
    local ok, a = pcall(fn, ...)
    if not ok then report(a) end
    return a
end
local function Hex(h) return tonumber(h:sub(1, 2), 16) / 255, tonumber(h:sub(3, 4), 16) / 255, tonumber(h:sub(5, 6), 16) / 255 end
local function CC(h, a) local r, g, b = Hex(h); return CreateColor(r, g, b, a or 1) end
local function Color(t, h, a) local r, g, b = Hex(h); t:SetColorTexture(r, g, b, a or 1) end

local function Text(parent, size, style, h)
    local fs = parent:CreateFontString(nil, "OVERLAY")
    local wm = WM()
    if wm then wm:SetFont(fs, size or 11, style) else fs:SetFont("Fonts\\ARIALN.TTF", 11, "") end
    if h then fs:SetTextColor(Hex(h)) else fs:SetTextColor(0, 0, 0, 1) end
    fs:SetJustifyH("LEFT")
    fs:SetShadowOffset(0, 0)
    if fs.SetWordWrap then fs:SetWordWrap(false) end
    fs:SetText("")
    return fs
end

-- vertical gradient made of linear pieces: stops = { {pct, hex}, ... } top -> bottom
local function GradStrip(parent, layer, sub, stops)
    local strip = { stops = stops, tex = {} }
    for i = 1, #stops - 1 do
        local t = parent:CreateTexture(nil, layer or "BACKGROUND", nil, sub or 0)
        t:SetColorTexture(1, 1, 1, 1)
        if t.SetGradient and CreateColor then
            -- VERTICAL: min colour = bottom, max colour = top
            pcall(t.SetGradient, t, "VERTICAL", CC(stops[i + 1][2]), CC(stops[i][2]))
        else
            Color(t, stops[i][2])
        end
        strip.tex[i] = t
    end
    return strip
end
local function GradLayout(strip, owner, h)
    local st = strip.stops
    for i, t in ipairs(strip.tex) do
        local y0, y1 = st[i][1] / 100 * h, st[i + 1][1] / 100 * h
        t:ClearAllPoints()
        t:SetPoint("TOPLEFT", owner, "TOPLEFT", 0, -y0)
        t:SetPoint("TOPRIGHT", owner, "TOPRIGHT", 0, -y0)
        t:SetHeight(max(0.01, y1 - y0))
    end
end

local HEAD_STOPS = { { 0, "1868ce" }, { 12, "0e60cb" }, { 20, "0e60cb" }, { 33, "1667cf" }, { 47, "1b6cd3" },
                     { 60, "2476dc" }, { 77, "3482e3" }, { 90, "428ee9" }, { 100, "4791eb" } }
local FOOT_STOPS = { { 0, "4282d6" }, { 5, "418ae3" }, { 17, "418ae3" }, { 29, "3482e3" }, { 49, "2374df" },
                     { 62, "196edb" }, { 75, "1468d5" }, { 88, "0f61cb" }, { 100, "0f61cb" } }
local DLG_TOP = { { 0, "0c2c94" }, { 100, "00309c" } }

---------------------------------------------------------------------------------------------------
-- app helpers
---------------------------------------------------------------------------------------------------
local function Avail(id) local wm = WM(); return wm and wm:IsAppAvailable(id) or false end
-- Security Center may be registered as "security" or "wscui"
local function SecId() return (Avail("security") or not Avail("wscui")) and "security" or "wscui" end

local function AppName(id, default)
    local wm = WM()
    local a = wm and wm:GetApp(id)
    return (a and a.name) or default or id
end

local menu, sub, dim, dlg
local menuOpen = false

local function Launch(id, arg)
    SM:Close()
    local wm = WM()
    if not wm then return end
    if not wm:Launch(id, arg) then
        if ns.Desktop and ns.Desktop.NotAvailable then ns.Desktop.NotAvailable(id) end
    end
end

-- usage counts drive the "frequently used programs" list
ns.RegisterCallback("SHELL_LAUNCH", function(id)
    local wm = WM()
    local db = wm and wm.ShellDB and wm.ShellDB()
    if not db or type(id) ~= "string" then return end
    db.mfu = type(db.mfu) == "table" and db.mfu or {}
    db.mfu[id] = (db.mfu[id] or 0) + 1
end)

local BUILTIN_IDS = { iexplore = true, msnmsgr = true, explorer = true, control = true, ["desk.cpl"] = true,
                      winver = true, search = true }

local function Frequent()
    local wm = WM()
    local out, seen = {}, { iexplore = true, msnmsgr = true }
    if not wm then return out end
    local db = wm.ShellDB and wm.ShellDB()
    local mfu = (db and type(db.mfu) == "table") and db.mfu or {}
    local list = {}
    for _, a in ipairs(wm:GetApps()) do
        if not BUILTIN_IDS[a.id] and a.startMenu ~= "pinned" and type(a.launch) == "function" then
            list[#list + 1] = a
        end
    end
    table.sort(list, function(x, y)
        local cx, cy = mfu[x.id] or 0, mfu[y.id] or 0
        if cx ~= cy then return cx > cy end
        local rx, ry = (x.startMenu == "recent") and 0 or 1, (y.startMenu == "recent") and 0 or 1
        if rx ~= ry then return rx < ry end
        local ox, oy = x.order or 100, y.order or 100
        if ox ~= oy then return ox < oy end
        return tostring(x.name) < tostring(y.name)
    end)
    for _, a in ipairs(list) do
        if #out >= 6 then break end
        if not seen[a.id] then
            seen[a.id] = true
            out[#out + 1] = a
        end
    end
    return out
end

---------------------------------------------------------------------------------------------------
-- item rows
---------------------------------------------------------------------------------------------------
local function NewItem(parent, right)
    local b = CreateFrame("Button", nil, parent)
    b:RegisterForClicks("LeftButtonUp")
    b.hl = b:CreateTexture(nil, "BACKGROUND")
    Color(b.hl, "2f71cd")
    b.hl:SetAllPoints(b)
    b.hl:Hide()
    b.icon = b:CreateTexture(nil, "ARTWORK")
    b.text = Text(b, 11, nil, right and "00136b" or "000000")
    b.sub = Text(b, 11, nil, "000000")
    b.sub:SetAlpha(0.45)
    b.arrow = b:CreateTexture(nil, "ARTWORK")
    b.arrow:SetTexture(WM() and WM().ATLAS or (MEDIA .. "xp_win"))
    b.right = right
    b:SetScript("OnEnter", function(self) SM:Hover(self) end)
    b:SetScript("OnLeave", function(self)
        if not (self.def and self.def.cascade and sub and sub.owner == self and sub:IsShown()) then self:Paint(false) end
    end)
    b:SetScript("OnClick", function(self)
        local d = self.def
        if not d or d.disabled then return end
        if d.cascade then SM:OpenCascade(self, d.cascade(), 1) return end
        safecall(d.click)
    end)
    function b:Paint(hot)
        local d = self.def or {}
        local on = hot and not d.disabled
        self.hl:SetShown(on)
        local base = d.disabled and "a0a0a0" or (self.right and "00136b" or "000000")
        if on then self.text:SetTextColor(1, 1, 1, 1); self.sub:SetTextColor(1, 1, 1, 1); self.sub:SetAlpha(1)
        else self.text:SetTextColor(Hex(base)); self.sub:SetTextColor(0, 0, 0, 1); self.sub:SetAlpha(0.45) end
        local ax = on and 184 or 176
        self.arrow:SetTexCoord(ax / 256, (ax + 8) / 256, 200 / 256, 208 / 256)
        if not on and self.right then self.arrow:SetVertexColor(Hex("00136b")) else self.arrow:SetVertexColor(1, 1, 1, 1) end
        self.icon:SetDesaturated(d.disabled and true or false)
        self.icon:SetAlpha(d.disabled and 0.5 or 1)
    end
    return b
end

local function SetupItem(b, def, k, h, iconSize)
    b.def = def
    local wm = WM()
    b:SetHeight(h * k)
    if wm then wm.SetIconTexture(b.icon, def.icon) end
    b.icon:SetSize(iconSize * k, iconSize * k)
    b.icon:ClearAllPoints()
    b.icon:SetPoint("LEFT", b, "LEFT", 2 * k, 0)
    if wm then wm:SetFont(b.text, 11, def.bold and "bold" or nil) end
    b.text:SetText(def.text or "")
    b.text:ClearAllPoints()
    b.sub:SetText(def.sub or "")
    b.sub:SetShown(def.sub and true or false)
    if def.sub then
        b.text:SetPoint("BOTTOMLEFT", b, "LEFT", (iconSize + 7) * k, 0)
        b.sub:ClearAllPoints()
        b.sub:SetPoint("TOPLEFT", b, "LEFT", (iconSize + 7) * k, -k)
    else
        b.text:SetPoint("LEFT", b, "LEFT", (iconSize + 7) * k, 0)
    end
    b.text:SetPoint("RIGHT", b, "RIGHT", -(def.cascade and 14 or 2) * k, 0)
    b.arrow:SetShown(def.cascade and true or false)
    b.arrow:SetSize(8 * k, 8 * k)
    b.arrow:ClearAllPoints()
    b.arrow:SetPoint("RIGHT", b, "RIGHT", -6 * k, 0)
    b:Paint(false)
    b:Show()
end

---------------------------------------------------------------------------------------------------
-- cascading menus (All Programs / Recent Documents / Connect To): white, blue left stripe,
-- #1B65CC highlight, 16 px icons
---------------------------------------------------------------------------------------------------
local cascades = {}

local function CascadeFrame(depth)
    local c = cascades[depth]
    if c then return c end
    c = CreateFrame("Frame", nil, menu)
    c:SetFrameStrata("TOOLTIP")
    c:SetFrameLevel(LV + 10 + depth * 4)
    c:EnableMouse(true)
    c.bg = c:CreateTexture(nil, "BACKGROUND")
    c.bg:SetAllPoints(c)
    c.bg:SetColorTexture(1, 1, 1, 1)
    c.edges = WM().Edges(c, "BORDER", 0, { Hex("72ade9") })
    for _, e in ipairs(c.edges) do Color(e, "72ade9") end
    c.stripe = c:CreateTexture(nil, "BORDER", nil, 1)
    Color(c.stripe, "4081ff")
    c.sh1 = c:CreateTexture(nil, "BACKGROUND", nil, -2); c.sh1:SetColorTexture(0, 0, 0, 0.25)
    c.sh2 = c:CreateTexture(nil, "BACKGROUND", nil, -2); c.sh2:SetColorTexture(0, 0, 0, 0.25)
    c.rows = {}
    c.depth = depth
    c:Hide()
    cascades[depth] = c
    if WM() then WM():RegisterShellFrame(c) end
    return c
end

local function CascadeRow(c, i)
    local r = c.rows[i]
    if r then return r end
    r = CreateFrame("Button", nil, c)
    r:RegisterForClicks("LeftButtonUp")
    r.hl = r:CreateTexture(nil, "BACKGROUND")
    Color(r.hl, "1b65cc")
    r.hl:SetAllPoints(r)
    r.sep = r:CreateTexture(nil, "ARTWORK")
    r.sep:SetColorTexture(0, 0, 0, 1)
    if r.sep.SetGradient and CreateColor then
        pcall(r.sep.SetGradient, r.sep, "HORIZONTAL", CreateColor(0, 0, 0, 0.15), CreateColor(0, 0, 0, 0.02))
    end
    r.icon = r:CreateTexture(nil, "ARTWORK")
    r.text = Text(r, 11, nil, "000000")
    r.arrow = r:CreateTexture(nil, "ARTWORK")
    r.arrow:SetTexture(WM().ATLAS)
    r:SetScript("OnEnter", function(self)
        local cc = self:GetParent()
        for _, o in ipairs(cc.rows) do if o ~= self and o.hot then o.hot = false; o:Paint() end end
        self.hot = true
        self:Paint()
        SM:CloseCascades(cc.depth + 1)
        local it = self.item
        if it and it.items and not it.disabled then SM:OpenCascade(self, it.items, cc.depth + 1) end
    end)
    r:SetScript("OnClick", function(self)
        local it = self.item
        if not it or it.sep or it.disabled or it.items then return end
        SM:Close()
        safecall(it.click)
    end)
    function r:Paint()
        local it = self.item or {}
        local on = self.hot and not it.disabled and not it.sep
        self.hl:SetShown(on)
        if it.disabled then self.text:SetTextColor(Hex("a0a0a0"))
        elseif on then self.text:SetTextColor(1, 1, 1, 1)
        else self.text:SetTextColor(0, 0, 0, 1) end
        local ax = on and 184 or 176
        self.arrow:SetTexCoord(ax / 256, (ax + 8) / 256, 200 / 256, 208 / 256)
        self.icon:SetDesaturated(it.disabled and true or false)
        self.icon:SetAlpha(it.disabled and 0.5 or 1)
    end
    c.rows[i] = r
    return r
end

function SM:CloseCascades(from)
    for d = from or 1, #cascades do
        local c = cascades[d]
        if c and c:IsShown() then
            c:Hide()
            if c.owner and c.owner.Paint then
                c.owner.hot = false
                c.owner:Paint(false)
            end
            c.owner = nil
        end
    end
end

-- items: { text=, icon=, click=, items= (sub cascade), disabled=, sep= }
function SM:OpenCascade(owner, items, depth)
    local wm = WM()
    if not wm or not menu then return end
    self:CloseCascades(depth)
    local c = CascadeFrame(depth)
    c.owner = owner
    if depth == 1 then sub = c end
    local k = K()
    local one = max(k, (ns.layout and ns.layout.px) or k * 0.5)
    local ITEM_H, SEP_H = 22, 5
    local textW = 0
    local probe = CascadeRow(c, 1)
    for _, it in ipairs(items) do
        if not it.sep then
            probe.text:SetText(it.text or "")
            textW = max(textW, probe.text:GetStringWidth() or 0)
        end
    end
    local w = max(160 * k, textW + (3 + 10 + 16 + 6 + 22) * k)
    local y = one
    for i, it in ipairs(items) do
        local r = CascadeRow(c, i)
        r.item = it
        r.hot = false
        local h = (it.sep and SEP_H or ITEM_H) * k
        r:ClearAllPoints()
        r:SetPoint("TOPLEFT", c, "TOPLEFT", (3 * k + one), -y)
        r:SetPoint("TOPRIGHT", c, "TOPRIGHT", -one, -y)
        r:SetHeight(h)
        r.sep:SetShown(it.sep and true or false)
        r.icon:SetShown(not it.sep)
        r.text:SetShown(not it.sep)
        r.arrow:SetShown((not it.sep) and it.items and true or false)
        r:EnableMouse(not it.sep)
        if it.sep then
            r.hl:Hide()
            r.sep:ClearAllPoints()
            r.sep:SetPoint("LEFT", r, "LEFT", 5 * k, 0)
            r.sep:SetPoint("RIGHT", r, "RIGHT", -5 * k, 0)
            r.sep:SetHeight(2 * k)
        else
            wm.SetIconTexture(r.icon, it.icon or Icon16("group"))
            r.icon:SetSize(16 * k, 16 * k)
            r.icon:ClearAllPoints()
            r.icon:SetPoint("LEFT", r, "LEFT", 7 * k, 0)
            r.text:SetText(it.text or "")
            r.text:ClearAllPoints()
            r.text:SetPoint("LEFT", r, "LEFT", 29 * k, 0)
            r.arrow:SetSize(8 * k, 8 * k)
            r.arrow:ClearAllPoints()
            r.arrow:SetPoint("RIGHT", r, "RIGHT", -6 * k, 0)
            r:Paint()
        end
        r:Show()
        y = y + h
    end
    for i = #items + 1, #c.rows do c.rows[i]:Hide(); c.rows[i].item = nil end
    local h = y + one
    c:SetSize(w, h)
    wm.EdgesLayout(c.edges, c, one)
    c.stripe:ClearAllPoints()
    c.stripe:SetPoint("TOPLEFT", c, "TOPLEFT", one, -one)
    c.stripe:SetPoint("BOTTOMLEFT", c, "BOTTOMLEFT", one, one)
    c.stripe:SetWidth(3 * k)
    c.sh1:ClearAllPoints(); c.sh1:SetPoint("TOPLEFT", c, "TOPRIGHT", 0, -3 * k); c.sh1:SetPoint("BOTTOMRIGHT", c, "BOTTOMRIGHT", 3 * k, -3 * k)
    c.sh2:ClearAllPoints(); c.sh2:SetPoint("TOPLEFT", c, "BOTTOMLEFT", 3 * k, 0); c.sh2:SetPoint("BOTTOMRIGHT", c, "BOTTOMRIGHT", 0, -3 * k)
    -- placement: to the right of the owner, bottom-aligned with it, kept inside the picture
    local L = ns.layout
    local rs = ns.root:GetEffectiveScale() or 1
    local os_ = (owner:GetEffectiveScale() or 1) / rs
    local sl = (L and L.leftPx or 0) * (L and L.px or 1)
    local sb = (L and L.bottomPx or 0) * (L and L.px or 1) + (L and L.taskbarPx or 0) * (L and L.px or 1)
    local sr = sl + (L and L.w or 1024)
    local st = (L and L.bottomPx or 0) * (L and L.px or 1) + (L and L.h or 768)
    local x = (owner:GetRight() or 0) * os_
    local top
    if depth == 1 then
        top = (owner:GetBottom() or 0) * os_ + h        -- grows upwards from the All Programs row
    else
        top = (owner:GetTop() or 0) * os_ + one
    end
    if top - h < sb then top = sb + h end
    if top > st then top = st end
    if x + w > sr then x = max(sl, (owner:GetLeft() or 0) * os_ - w) end
    c:ClearAllPoints()
    c:SetPoint("TOPLEFT", ns.root, "BOTTOMLEFT", x, top)
    c:Show()
    if owner.Paint then owner.hot = true; owner:Paint(true) end
end

---------------------------------------------------------------------------------------------------
-- menu contents
---------------------------------------------------------------------------------------------------
local function AppItem(id, name, icon16)
    local wm = WM()
    local a = wm and wm:GetApp(id)
    return { text = (a and a.name) or name or id, icon = (a and a.icon) or Icon16(icon16 or id) or Icon16("group"),
             disabled = not Avail(id), click = function() Launch(id) end }
end

local function RegisteredIn(cat, skip)
    local wm = WM()
    local out = {}
    if not wm then return out end
    for _, a in ipairs(wm:GetApps(function(a) return a.startMenu == cat end)) do
        if not (skip and skip[a.id]) then
            out[#out + 1] = { text = a.name, icon = a.icon or Icon16(a.id) or Icon16("group"),
                              disabled = type(a.launch) ~= "function", click = function() Launch(a.id) end }
        end
    end
    return out
end

local function Append(list, more) for _, v in ipairs(more) do list[#list + 1] = v end return list end

local function AllPrograms()
    local acc = {
        { text = "Accessibility", icon = Icon16("group"), items = { { text = "(Empty)", icon = Icon16("empty"), disabled = true } } },
        { text = "Entertainment", icon = Icon16("group"), items = {
            AppItem("sndvol32", "Volume Control", "sndvol32"),
            AppItem("wmplayer", "Windows Media Player", "wmplayer"),
        } },
        { text = "System Tools", icon = Icon16("group"), items = {
            { text = "Display Properties", icon = Icon16("mycomputer"), click = function() if ns.Desktop then ns.Desktop:DisplayProperties() end end },
            { text = "RetroCRT Monitor Settings", icon = Icon16("crt"), click = function() if ns.OSD and ns.OSD.Toggle then ns.OSD:Toggle(true) end end },
            { text = "Security Center", icon = Icon16("security"), disabled = not Avail(SecId()), click = function() Launch(SecId()) end },
        } },
        AppItem("calc", "Calculator", "calc"),
        AppItem("cmd", "Command Prompt", "cmd"),
        AppItem("notepad", "Notepad", "notepad"),
        AppItem("mspaint", "Paint", "mspaint"),
        { text = "Windows Explorer", icon = Icon16("explorer"), click = function() if ns.Desktop then ns.Desktop:OpenFolder("mycomputer") end end },
    }
    Append(acc, RegisteredIn("accessories", { calc = true, cmd = true, notepad = true, mspaint = true, sndvol32 = true, wmplayer = true }))
    local games = {
        { text = "FreeCell", icon = Icon16("freecell"), disabled = not Avail("freecell"), click = function() Launch("freecell") end },
        { text = "Hearts", icon = Icon16("hearts"), disabled = not Avail("mshearts"), click = function() Launch("mshearts") end },
        { text = "Internet Games", icon = Icon16("internetgames"), disabled = true },
        AppItem("winmine", "Minesweeper", "winmine"),
        { text = "Pinball", icon = Icon16("pinball"), disabled = not Avail("pinball"), click = function() Launch("pinball") end },
        AppItem("sol", "Solitaire", "sol"),
        { text = "Spider Solitaire", icon = Icon16("spider"), disabled = not Avail("spider"), click = function() Launch("spider") end },
    }
    Append(games, RegisteredIn("games", { winmine = true, sol = true, freecell = true, mshearts = true, pinball = true, spider = true }))
    local list = {
        { text = "Set Program Access and Defaults", icon = Icon16("access"), disabled = true },
        { text = "Windows Catalog", icon = Icon16("iexplore"), disabled = not Avail("iexplore"),
          click = function() Launch("iexplore", "http://www.microsoft.com/windows/catalog/") end },
        { text = "Windows Update", icon = Icon16("iexplore"), disabled = not Avail("iexplore"),
          click = function() Launch("iexplore", "http://windowsupdate.microsoft.com/") end },
        { sep = true },
        { text = "Accessories", icon = Icon16("group"), items = acc },
        { text = "Games", icon = Icon16("group"), items = games },
        { text = "Startup", icon = Icon16("group"), items = { { text = "(Empty)", icon = Icon16("empty"), disabled = true } } },
        AppItem("iexplore", "Internet Explorer", "iexplore"),
        { text = "MSN Messenger 7.5", icon = Icon16("msnmsgr"), disabled = not Avail("msnmsgr"), click = function() Launch("msnmsgr") end },
        { text = "Outlook Express", icon = Icon16("outlook"), disabled = not Avail("msimn"), click = function() Launch("msimn") end },
        { text = "Remote Assistance", icon = Icon16("help"), disabled = true },
        AppItem("wmplayer", "Windows Media Player", "wmplayer"),
    }
    Append(list, RegisteredIn("programs", { iexplore = true, msnmsgr = true, wmplayer = true, msimn = true }))
    return list
end

local function RecentDocs()
    return { { text = "(Empty)", icon = Icon16("empty"), disabled = true } }
end

local function ConnectTo()
    return { { text = "MSN", icon = Icon16("msnmsgr"), disabled = not Avail("msnmsgr"), click = function() Launch("msnmsgr") end },
             { text = "Show all connections", icon = Icon16("folder"), click = function() if ns.Desktop then ns.Desktop:OpenFolder("network") end end } }
end

local function Folder(kind) return function() SM:Close(); if ns.Desktop then ns.Desktop:OpenFolder(kind) end end end

local function LeftDefs()
    local wm = WM()
    local defs = {
        { text = "Internet", sub = AppName("iexplore", "Internet Explorer"), icon = Icon32("iexplore"), bold = true,
          disabled = not Avail("iexplore"), click = function() Launch("iexplore") end },
        { text = "E-mail", sub = AppName("msnmsgr", "MSN Messenger"), icon = Icon32("msnmsgr"), bold = true,
          disabled = not Avail("msnmsgr"), click = function() Launch("msnmsgr") end },
    }
    if wm then
        for _, a in ipairs(wm:GetApps(function(a) return a.startMenu == "pinned" end)) do
            if a.id ~= "iexplore" and a.id ~= "msnmsgr" then
                defs[#defs + 1] = { text = a.name, icon = a.largeIcon or (I32[a.id] and Icon32(a.id)) or a.icon, bold = true,
                                    disabled = type(a.launch) ~= "function", click = function() Launch(a.id) end }
            end
        end
    end
    defs[#defs + 1] = { sep = true }
    for _, a in ipairs(Frequent()) do
        defs[#defs + 1] = { text = a.name, icon = a.largeIcon or (I32[a.id] and Icon32(a.id)) or a.icon,
                            click = function() Launch(a.id) end }
    end
    return defs
end

local function RightDefs()
    return {
        { text = "My Documents", icon = Icon32("mydocs"), bold = true, click = Folder("mydocs") },
        { text = "My Recent Documents", icon = Icon32("recent"), bold = true, cascade = RecentDocs },
        { text = "My Pictures", icon = Icon32("mypictures"), bold = true, click = Folder("mypictures") },
        { text = "My Music", icon = Icon32("mymusic"), bold = true, click = Folder("mymusic") },
        { text = "My Computer", icon = Icon32("mycomputer"), bold = true, click = Folder("mycomputer") },
        { sep = true },
        { text = "Control Panel", icon = Icon32("control"), click = Folder("control") },
        { text = "Connect To", icon = Icon32("connect"), cascade = ConnectTo },
        { text = "Printers and Faxes", icon = Icon32("printers"), click = function()
            SM:Close()
            if WM() then WM():MessageBox("Printers and Faxes", "There are no printers installed.\n\nTo add a printer, plug it in and Windows will find it.", "info", { "OK" }) end
        end },
        { sep = true },
        { text = "Help and Support", icon = Icon32("help"), click = function()
            if Avail("helpctr") then Launch("helpctr") else Launch("iexplore", "http://support.microsoft.com/") end
        end },
        { text = "Search", icon = Icon32("search"), click = function()
            if Avail("search") then Launch("search") else Launch("iexplore", "http://www.google.com/") end
        end },
        { text = "Run...", icon = Icon32("run"), click = function() SM:Close(); SM:Run() end },
    }
end

---------------------------------------------------------------------------------------------------
-- build / layout the menu
---------------------------------------------------------------------------------------------------
local function SepLine(parent, right)
    local t = parent:CreateTexture(nil, "ARTWORK")
    t:SetColorTexture(1, 1, 1, 1)
    if t.SetGradient and CreateColor then
        if right then
            pcall(t.SetGradient, t, "HORIZONTAL", CC("87b3e2", 0.15), CC("87b3e2", 0.85))
        else
            pcall(t.SetGradient, t, "HORIZONTAL", CreateColor(0, 0, 0, 0.02), CreateColor(0, 0, 0, 0.12))
        end
    end
    return t
end

local function Build()
    if menu then return true end
    local wm = WM()
    if not wm or not ns.root then return false end
    menu = CreateFrame("Frame", "RetroCRT_StartMenu", ns.root)
    menu:SetFrameStrata("TOOLTIP")
    menu:SetFrameLevel(LV + 2)
    menu:EnableMouse(true)
    menu:Hide()
    menu:SetScript("OnHide", function()
        menuOpen = false
        SM:CloseCascades(1)
        if ns.Taskbar and ns.Taskbar.SetStartPressed then ns.Taskbar:SetStartPressed(false) end
    end)
    if type(UISpecialFrames) == "table" then table.insert(UISpecialFrames, "RetroCRT_StartMenu") end
    wm:RegisterShellFrame(menu)
    menu.bg = menu:CreateTexture(nil, "BACKGROUND", nil, -8)
    menu.bg:SetAllPoints(menu)
    Color(menu.bg, "4282d6")
    menu.outline = wm.Edges(menu, "BACKGROUND", -7, { Hex("1c4fb6") })
    for _, e in ipairs(menu.outline) do Color(e, "1c4fb6") end
    menu.sh1 = menu:CreateTexture(nil, "BACKGROUND", nil, -8); menu.sh1:SetColorTexture(0, 0, 0, 0.3)
    -- header
    menu.head = CreateFrame("Frame", nil, menu)
    menu.headGrad = GradStrip(menu.head, "BACKGROUND", 0, HEAD_STOPS)
    menu.headShine = menu.head:CreateTexture(nil, "BORDER")
    menu.headShine:SetColorTexture(1, 1, 1, 0.45)
    menu.portrait = menu.head:CreateTexture(nil, "ARTWORK")
    menu.frame = menu.head:CreateTexture(nil, "OVERLAY")
    menu.frame:SetTexture(MEDIA .. "xp_sm_user")
    menu.name = Text(menu.head, 14, "bold", "ffffff")
    menu.name:SetShadowColor(0, 0, 0, 0.7)
    -- columns
    menu.left = CreateFrame("Frame", nil, menu)
    menu.leftBg = menu.left:CreateTexture(nil, "BACKGROUND")
    menu.leftBg:SetAllPoints(menu.left)
    menu.leftBg:SetColorTexture(1, 1, 1, 1)
    menu.right = CreateFrame("Frame", nil, menu)
    menu.rightBg = menu.right:CreateTexture(nil, "BACKGROUND")
    menu.rightBg:SetAllPoints(menu.right)
    Color(menu.rightBg, "cbe3ff")
    menu.rightLine = menu.right:CreateTexture(nil, "BORDER")
    Color(menu.rightLine, "95bdee")
    menu.topLine = menu:CreateTexture(nil, "BORDER")
    Color(menu.topLine, "385de7")
    menu.orange = menu:CreateTexture(nil, "ARTWORK")
    menu.orange:SetColorTexture(1, 1, 1, 1)
    menu.orange2 = menu:CreateTexture(nil, "ARTWORK")
    menu.orange2:SetColorTexture(1, 1, 1, 1)
    if menu.orange.SetGradient and CreateColor then
        pcall(menu.orange.SetGradient, menu.orange, "HORIZONTAL", CC("da884a", 0), CC("da884a", 1))
        pcall(menu.orange2.SetGradient, menu.orange2, "HORIZONTAL", CC("da884a", 1), CC("da884a", 0))
    end
    menu.items, menu.seps = {}, {}
    menu.allProg = NewItem(menu.left, false)
    menu.allSep = SepLine(menu.left, false)
    -- footer
    menu.foot = CreateFrame("Frame", nil, menu)
    menu.footGrad = GradStrip(menu.foot, "BACKGROUND", 0, FOOT_STOPS)
    menu.footBtns = {}
    for i, d in ipairs({ { "Log Off", "logoff", function() SM:Close(); SM:LogOffDialog() end },
                         { "Turn Off Computer", "turnoff", function() SM:Close(); SM:TurnOffDialog() end } }) do
        local b = CreateFrame("Button", nil, menu.foot)
        b.hl = b:CreateTexture(nil, "BACKGROUND")
        b.hl:SetAllPoints(b)
        b.hl:SetColorTexture(60 / 255, 80 / 255, 210 / 255, 0.5)
        b.hl:Hide()
        b.icon = b:CreateTexture(nil, "ARTWORK")
        wm.SetIconTexture(b.icon, Icon32(d[2]))
        b.text = Text(b, 11, nil, "ffffff")
        b.text:SetText(d[1])
        b:SetScript("OnEnter", function(self) self.hl:Show() end)
        b:SetScript("OnLeave", function(self) self.hl:Hide() end)
        b:SetScript("OnMouseDown", function(self) self.icon:SetPoint("LEFT", self, "LEFT", 4 * K(), -K()) end)
        b:SetScript("OnMouseUp", function(self) self.icon:SetPoint("LEFT", self, "LEFT", 3 * K(), 0) end)
        b:SetScript("OnClick", function() safecall(d[3]) end)
        menu.footBtns[i] = b
    end
    return true
end

local function GetItem(i, right)
    local key = (right and "r" or "l") .. i
    local b = menu.items[key]
    if not b then
        b = NewItem(right and menu.right or menu.left, right)
        menu.items[key] = b
    end
    return b
end

local function GetSep(i, right)
    local key = (right and "r" or "l") .. i
    local s = menu.seps[key]
    if not s then
        s = SepLine(right and menu.right or menu.left, right)
        menu.seps[key] = s
    end
    return s
end

local function Layout()
    local k = K()
    local wm = WM()
    local one = max(k, (ns.layout and ns.layout.px) or k * 0.5)
    for _, b in pairs(menu.items) do b:Hide() end
    for _, s in pairs(menu.seps) do s:Hide() end
    -- columns content
    local function Column(defs, right)
        local y, n, sn = 6, 0, 0
        local itemH, gap, icon = right and 26 or 34, 4, right and 22 or 30
        for _, d in ipairs(defs) do
            if d.sep then
                sn = sn + 1
                local s = GetSep(sn, right)
                s:ClearAllPoints()
                s:SetPoint("TOPLEFT", right and menu.right or menu.left, "TOPLEFT", 5 * k, -(y + 2) * k)
                s:SetSize((COL_W - 10) * k, max(one, 1.5 * k))
                s:Show()
                y = y + 7
            else
                n = n + 1
                local b = GetItem(n, right)
                b:ClearAllPoints()
                b:SetPoint("TOPLEFT", right and menu.right or menu.left, "TOPLEFT", 5 * k, -y * k)
                b:SetWidth((COL_W - 10) * k)
                SetupItem(b, d, k, itemH, icon)
                y = y + itemH + gap
            end
        end
        return y
    end
    local leftH = Column(LeftDefs(), false)
    local rightH = Column(RightDefs(), true)
    local bodyH = max(leftH + 7 + 24 + 8, rightH + 4, 330)
    -- All Programs at the bottom of the left column
    menu.allSep:ClearAllPoints()
    menu.allSep:SetPoint("BOTTOMLEFT", menu.left, "BOTTOMLEFT", 5 * k, (24 + 8 + 2) * k)
    menu.allSep:SetSize((COL_W - 10) * k, max(one, 1.5 * k))
    menu.allProg:ClearAllPoints()
    menu.allProg:SetPoint("BOTTOMLEFT", menu.left, "BOTTOMLEFT", 5 * k, 6 * k)
    menu.allProg:SetWidth((COL_W - 10) * k)
    SetupItem(menu.allProg, { text = "All Programs", bold = true, icon = Icon32("allprograms"), cascade = AllPrograms }, k, 24, 22)
    -- the green arrow sits after the text in XP
    menu.allProg.icon:ClearAllPoints()
    menu.allProg.text:ClearAllPoints()
    menu.allProg.text:SetPoint("RIGHT", menu.allProg, "RIGHT", -(22 + 10) * k, 0)
    menu.allProg.text:SetJustifyH("RIGHT")
    menu.allProg.icon:SetPoint("RIGHT", menu.allProg, "RIGHT", -6 * k, 0)
    menu.allProg.arrow:Hide()
    local totalH = HEAD_H + 3 + bodyH + FOOT_H
    menu:SetSize(MENU_W * k, totalH * k)
    menu.sh1:ClearAllPoints()
    menu.sh1:SetPoint("TOPLEFT", menu, "TOPRIGHT", 0, -4 * k)
    menu.sh1:SetPoint("BOTTOMRIGHT", menu, "BOTTOMRIGHT", 3 * k, 0)
    wm.EdgesLayout(menu.outline, menu, one)
    -- header
    menu.head:ClearAllPoints()
    menu.head:SetPoint("TOPLEFT", menu, "TOPLEFT", one, -one)
    menu.head:SetPoint("TOPRIGHT", menu, "TOPRIGHT", -one, -one)
    menu.head:SetHeight((HEAD_H - 1) * k)
    GradLayout(menu.headGrad, menu.head, (HEAD_H - 1) * k)
    menu.headShine:ClearAllPoints()
    menu.headShine:SetPoint("TOPLEFT", menu.head, "TOPLEFT", 4 * k, -k)
    menu.headShine:SetPoint("TOPRIGHT", menu.head, "TOPRIGHT", -4 * k, -k)
    menu.headShine:SetHeight(2 * k)
    menu.portrait:SetSize(42 * k, 42 * k)
    menu.portrait:ClearAllPoints()
    menu.portrait:SetPoint("LEFT", menu.head, "LEFT", 7 * k, 0)
    menu.frame:SetSize(46 * k, 46 * k)
    menu.frame:ClearAllPoints()
    menu.frame:SetPoint("CENTER", menu.portrait, "CENTER", 0, 0)
    menu.name:ClearAllPoints()
    menu.name:SetPoint("LEFT", menu.portrait, "RIGHT", 8 * k, 0)
    menu.name:SetShadowOffset(k, -k)
    -- body
    local bodyTop = HEAD_H + 3
    menu.topLine:ClearAllPoints()
    menu.topLine:SetPoint("TOPLEFT", menu, "TOPLEFT", 2 * k, -HEAD_H * k)
    menu.topLine:SetPoint("TOPRIGHT", menu, "TOPRIGHT", -2 * k, -HEAD_H * k)
    menu.topLine:SetHeight(one)
    menu.left:ClearAllPoints()
    menu.left:SetPoint("TOPLEFT", menu, "TOPLEFT", 2 * k, -bodyTop * k)
    menu.left:SetSize(COL_W * k, bodyH * k)
    menu.right:ClearAllPoints()
    menu.right:SetPoint("TOPLEFT", menu.left, "TOPRIGHT", 0, 0)
    menu.right:SetPoint("BOTTOMRIGHT", menu, "TOPRIGHT", -2 * k, -(bodyTop + bodyH) * k)
    menu.rightLine:ClearAllPoints()
    menu.rightLine:SetPoint("TOPLEFT", menu.right, "TOPLEFT", 0, 0)
    menu.rightLine:SetPoint("BOTTOMLEFT", menu.right, "BOTTOMLEFT", 0, 0)
    menu.rightLine:SetWidth(one)
    local half = (MENU_W - 4) / 2 * k
    menu.orange:ClearAllPoints()
    menu.orange:SetPoint("TOPLEFT", menu, "TOPLEFT", 2 * k, -(HEAD_H + 1) * k)
    menu.orange:SetSize(half, 2 * k)
    menu.orange2:ClearAllPoints()
    menu.orange2:SetPoint("TOPLEFT", menu.orange, "TOPRIGHT", 0, 0)
    menu.orange2:SetSize(half, 2 * k)
    -- footer
    menu.foot:ClearAllPoints()
    menu.foot:SetPoint("BOTTOMLEFT", menu, "BOTTOMLEFT", one, one)
    menu.foot:SetPoint("BOTTOMRIGHT", menu, "BOTTOMRIGHT", -one, one)
    menu.foot:SetHeight((FOOT_H - 1) * k)
    GradLayout(menu.footGrad, menu.foot, (FOOT_H - 1) * k)
    local x = -10
    for i = #menu.footBtns, 1, -1 do
        local b = menu.footBtns[i]
        local tw = (b.text:GetStringWidth() or 0) / k
        b:SetSize((3 + 22 + 4 + tw + 5) * k, 28 * k)
        b:ClearAllPoints()
        b:SetPoint("RIGHT", menu.foot, "RIGHT", x * k, 0)
        b.icon:SetSize(22 * k, 22 * k)
        b.icon:ClearAllPoints()
        b.icon:SetPoint("LEFT", b, "LEFT", 3 * k, 0)
        b.text:ClearAllPoints()
        b.text:SetPoint("LEFT", b.icon, "RIGHT", 4 * k, 0)
        x = x - (3 + 22 + 4 + tw + 5) - 6
    end
    -- above the taskbar, at the left edge of the picture
    local L = ns.layout
    local tb = (L and L.taskbarPx or 0) * (L and L.px or 1)
    menu:ClearAllPoints()
    menu:SetPoint("BOTTOMLEFT", ns.screen, "BOTTOMLEFT", 0, tb)
end

local function SetPortrait()
    local ok = false
    if SetPortraitTexture then
        ok = pcall(SetPortraitTexture, menu.portrait, "player", true)   -- square, unmasked (XP user tile)
    end
    if ok then
        menu.portrait:SetTexCoord(0.08, 0.92, 0.08, 0.92)
    else
        local wm = WM()
        if wm then wm.SetIconTexture(menu.portrait, Icon32("user")) end
    end
    local name = ns.Desktop and ns.Desktop.PlayerName and ns.Desktop.PlayerName() or "Player"
    menu.name:SetText(name)
end

---------------------------------------------------------------------------------------------------
-- open / close
---------------------------------------------------------------------------------------------------
function SM:IsOpen() return menuOpen end
function SM:GetFrame() return menu end
SM.cascades = cascades

function SM:Open()
    if not Build() then return end
    local wm = WM()
    if wm then wm:CloseMenus() end
    if ns.Taskbar and ns.Taskbar.HideTip then ns.Taskbar.HideTip() end
    local ok, err = pcall(Layout)
    if not ok then report(err) return end
    SetPortrait()
    menuOpen = true
    menu:SetAlpha(0)
    menu:Show()
    if ns.Taskbar and ns.Taskbar.SetStartPressed then ns.Taskbar:SetStartPressed(true) end
    -- XP menu fade
    local t0 = GetTime and GetTime() or 0
    menu:SetScript("OnUpdate", function(self)
        local p = ((GetTime and GetTime() or 0) - t0) / 0.12
        if p >= 1 then self:SetAlpha(1); self:SetScript("OnUpdate", nil) return end
        self:SetAlpha(p)
    end)
end

function SM:Close()
    if menu and menu:IsShown() then
        menu:SetScript("OnUpdate", nil)
        menu:Hide()
    end
    menuOpen = false
end

function SM:Toggle()
    if menuOpen then self:Close() else self:Open() end
end

function SM:Hover(b)
    -- closing a cascade owned by another item; open this one's cascade on hover (XP opens on hover)
    for _, o in pairs(menu.items) do if o ~= b and o:IsShown() then o:Paint(false) end end
    if menu.allProg ~= b then menu.allProg:Paint(false) end
    if sub and sub:IsShown() and sub.owner ~= b then self:CloseCascades(1) end
    b:Paint(true)
    local d = b.def
    if d and d.cascade and not d.disabled and not (sub and sub:IsShown() and sub.owner == b) then
        self:OpenCascade(b, d.cascade(), 1)
    end
end

-- click outside closes (the start button toggles on its own)
local function OverMenu()
    local wm = WM()
    if not wm then return false end
    if wm.IsOver(menu) then return true end
    for _, c in pairs(cascades) do if wm.IsOver(c) then return true end end
    local parts = ns.Taskbar and ns.Taskbar.GetParts and ns.Taskbar:GetParts()
    if parts and parts.start and wm.IsOver(parts.start) then return true end
    return false
end

do
    local ev = CreateFrame("Frame")
    pcall(ev.RegisterEvent, ev, "GLOBAL_MOUSE_DOWN")
    ev:SetScript("OnEvent", function()
        if menuOpen and not OverMenu() then SM:Close() end
    end)
end

---------------------------------------------------------------------------------------------------
-- Run...
---------------------------------------------------------------------------------------------------
local ALIASES = {
    paint = "mspaint", pbrush = "mspaint", iexplore = "iexplore", ie = "iexplore", internet = "iexplore",
    notepad = "notepad", calc = "calc", calculator = "calc", winmine = "winmine", minesweeper = "winmine",
    sol = "sol", solitaire = "sol", cmd = "cmd", command = "cmd", ["command.com"] = "cmd",
    wmplayer = "wmplayer", mplayer2 = "wmplayer", mplayer = "wmplayer", msnmsgr = "msnmsgr", msmsgs = "msnmsgr",
    msn = "msnmsgr", messenger = "msnmsgr", sndvol32 = "sndvol32", sndvol = "sndvol32", ["wscui.cpl"] = "security",
    wscui = "security", control = "control", ["desk.cpl"] = "desk.cpl", explorer = "explorer", winver = "winver",
    ["mmsys.cpl"] = "sndvol32", ["c:"] = "explorer", ["c:\\"] = "explorer",
}

local function LooksLikeUrl(s)
    s = s:lower()
    return s:find("^https?://") or s:find("^www%.") or s:find("^ftp://") or
           (s:find("^[%w%-]+%.[%w%-%.]+") and not s:find("%s") and s:find("%.[a-z][a-z][a-z]?[a-z]?/?") ~= nil)
end

function SM:Execute(cmd)
    local wm = WM()
    if not wm then return false end
    cmd = tostring(cmd or ""):gsub("^%s+", ""):gsub("%s+$", "")
    if cmd == "" then return false end
    local first, rest = cmd:match("^(%S+)%s*(.-)$")
    first = (first or ""):lower():gsub("%.exe$", "")
    local id = ALIASES[first] or first
    if not wm:IsAppAvailable(id) and wm:IsAppAvailable(first) then id = first end
    if id == "security" then id = SecId() end
    if rest == "" then rest = nil end
    if id == "explorer" and first:find("^c:") then rest = "cdrive" end
    if wm:IsAppAvailable(id) then
        if ns.PlaySound then ns.PlaySound("xp_desk_navigate") end
        return wm:Launch(id, rest)
    end
    if LooksLikeUrl(cmd) and wm:IsAppAvailable("iexplore") then
        local url = cmd
        if not url:lower():find("^%a+://") then url = "http://" .. url end
        return wm:Launch("iexplore", url)
    end
    wm:MessageBox(cmd, "Windows cannot find '" .. cmd .. "'. Make sure you typed the name correctly, and then try again. " ..
        "To search for a file, click the Start button, and then click Search.", "error", { "OK" })
    return false
end

local runWin
function SM:Run()
    local wm = WM()
    if not wm then return end
    if not runWin then
        local W, H = 347, 179
        runWin = wm:CreateWindow{ id = "run", title = "Run", w = W, h = H, resizable = false, maximizable = false,
            minimizable = false, taskbar = false, icon = Icon16("explorer") or Icon32("run"),
            help = function() wm:MessageBox("Run", "Type the name of a program, folder, document, or Internet resource.", "info", { "OK" }) end,
            onResize = function(win)
                local k = win.k
                local c = win.content
                win.ic:ClearAllPoints(); win.ic:SetPoint("TOPLEFT", c, "TOPLEFT", 12 * k, -14 * k); win.ic:SetSize(32 * k, 32 * k)
                win.desc:ClearAllPoints(); win.desc:SetPoint("TOPLEFT", c, "TOPLEFT", 56 * k, -16 * k); win.desc:SetWidth(270 * k)
                win.lbl:ClearAllPoints(); win.lbl:SetPoint("TOPLEFT", c, "TOPLEFT", 12 * k, -70 * k)
                win.edit:ClearAllPoints(); win.edit:SetPoint("TOPLEFT", c, "TOPLEFT", 56 * k, -66 * k)
                win.cancel:ClearAllPoints(); win.cancel:SetPoint("BOTTOMRIGHT", c, "BOTTOMRIGHT", -90 * k, 10 * k)
                win.ok:ClearAllPoints(); win.ok:SetPoint("RIGHT", win.cancel, "LEFT", -6 * k, 0)
                win.browse:ClearAllPoints(); win.browse:SetPoint("LEFT", win.cancel, "RIGHT", 6 * k, 0)
            end }
        local c = runWin.content
        runWin.ic = c:CreateTexture(nil, "ARTWORK")
        wm.SetIconTexture(runWin.ic, Icon32("run"))
        runWin.desc = wm:NewText(c, "OVERLAY", 11)
        if runWin.desc.SetWordWrap then runWin.desc:SetWordWrap(true) end
        runWin.desc:SetText("Type the name of a program, folder, document, or Internet resource, and Windows will open it for you.")
        runWin.lbl = wm:NewText(c, "OVERLAY", 11)
        runWin.lbl:SetText("Open:")
        runWin.edit = wm:EditBox(c, 270, 21)
        local function Go()
            local txt = runWin.edit:GetText() or ""
            local db = wm.ShellDB and wm.ShellDB()
            if db then db.runLast = txt end
            runWin:Close()
            SM:Execute(txt)
        end
        runWin.edit.onEnter = Go
        runWin.ok = wm:Button(c, "OK", 75, 23, Go)
        runWin.ok:SetDefault(true)
        runWin.cancel = wm:Button(c, "Cancel", 75, 23, function() runWin:Close() end)
        runWin.browse = wm:Button(c, "Browse...", 75, 23, function()
            if ns.Desktop then ns.Desktop:OpenFolder("programs") end
        end)
    end
    local db = wm.ShellDB and wm.ShellDB()
    runWin.edit:SetText((db and db.runLast) or "")
    runWin:Open()
    -- XP puts the Run box at the bottom-left, just above the Start button
    local _, dh = wm:DesktopSize()
    runWin:SetPosition(4, max(0, dh - runWin.h - 4))
    runWin:NotifyResize()
    if runWin.edit.HighlightText then pcall(runWin.edit.HighlightText, runWin.edit) end
    pcall(runWin.edit.SetFocus, runWin.edit)
end

---------------------------------------------------------------------------------------------------
-- Log Off / Turn Off dialogs (XP: dark blue bands, Windows flag, screen fades to grey)
---------------------------------------------------------------------------------------------------
local function EnsureDim()
    if dim then return dim end
    dim = CreateFrame("Frame", nil, ns.root)
    dim:SetFrameStrata("TOOLTIP")
    dim:SetFrameLevel(LV + 30)
    dim:EnableMouse(true)
    dim.t = dim:CreateTexture(nil, "BACKGROUND")
    dim.t:SetAllPoints(dim)
    dim.t:SetColorTexture(0.1, 0.1, 0.1, 1)
    dim:Hide()
    return dim
end

local function CloseDialog()
    if dlg then dlg:Hide() end
    if dim then dim:SetScript("OnUpdate", nil); dim:Hide() end
end

local standbyWake
local function StandBy()
    CloseDialog()
    if ns.SetPower then
        local ok, err = pcall(ns.SetPower, ns, false)
        if not ok then report(err) return end
        -- wake on the next click, like an XP machine coming out of stand by
        if not standbyWake then
            standbyWake = CreateFrame("Frame")
            standbyWake:SetScript("OnEvent", function(self)
                self:UnregisterAllEvents()
                if ns.power == false and ns.SetPower then pcall(ns.SetPower, ns, true) end
            end)
        end
        if C_Timer and C_Timer.After then
            C_Timer.After(1.2, function() pcall(standbyWake.RegisterEvent, standbyWake, "GLOBAL_MOUSE_DOWN") end)
        end
    end
end

local function BuildDialog()
    if dlg then return dlg end
    local wm = WM()
    dlg = CreateFrame("Frame", "RetroCRT_ShutdownDialog", ns.root)
    dlg:SetFrameStrata("TOOLTIP")
    dlg:SetFrameLevel(LV + 34)
    dlg:EnableMouse(true)
    dlg:Hide()
    if type(UISpecialFrames) == "table" then table.insert(UISpecialFrames, "RetroCRT_ShutdownDialog") end
    dlg:SetScript("OnHide", function() if dim then dim:Hide() end end)
    wm:RegisterShellFrame(dlg)
    dlg.mid = dlg:CreateTexture(nil, "BACKGROUND")
    dlg.mid:SetColorTexture(1, 1, 1, 1)
    if dlg.mid.SetGradient and CreateColor then
        pcall(dlg.mid.SetGradient, dlg.mid, "VERTICAL", CC("9db9eb"), CC("5a7edc"))
    end
    dlg.top = dlg:CreateTexture(nil, "BACKGROUND", nil, 1)
    Color(dlg.top, "00309c")
    dlg.topLine = dlg:CreateTexture(nil, "BORDER")
    dlg.topLine:SetColorTexture(1, 1, 1, 1)
    if dlg.topLine.SetGradient and CreateColor then
        pcall(dlg.topLine.SetGradient, dlg.topLine, "HORIZONTAL", CC("5a7edc", 0.3), CC("ffffff", 0.9))
    end
    dlg.bot = dlg:CreateTexture(nil, "BACKGROUND", nil, 1)
    Color(dlg.bot, "00309c")
    dlg.botLine = dlg:CreateTexture(nil, "BORDER")
    dlg.botLine:SetColorTexture(1, 1, 1, 1)
    if dlg.botLine.SetGradient and CreateColor then
        pcall(dlg.botLine.SetGradient, dlg.botLine, "HORIZONTAL", CC("ffffff", 0.9), CC("5a7edc", 0.3))
    end
    dlg.title = Text(dlg, 16, nil, "ffffff")
    dlg.flag = dlg:CreateTexture(nil, "ARTWORK")
    wm.SetIconTexture(dlg.flag, Icon32("windows"))
    dlg.btns = {}
    for i = 1, 3 do
        local b = CreateFrame("Button", nil, dlg)
        b.icon = b:CreateTexture(nil, "ARTWORK")
        b.glow = b:CreateTexture(nil, "OVERLAY")
        b.glow:SetAllPoints(b.icon)
        b.glow:SetBlendMode("ADD")
        b.glow:SetAlpha(0.25)
        b.glow:Hide()
        b.text = Text(b, 11, nil, "ffffff")
        b.text:SetJustifyH("CENTER")
        b:SetScript("OnEnter", function(self) self.glow:Show() end)
        b:SetScript("OnLeave", function(self) self.glow:Hide() end)
        b:SetScript("OnClick", function(self) safecall(self.fn) end)
        dlg.btns[i] = b
    end
    dlg.cancel = wm:Button(dlg, "Cancel", 75, 23, function() CloseDialog() end)
    return dlg
end

local function ShowDialog(title, buttons)
    if not ns.root then return end
    local wm = WM()
    if not wm then return end
    BuildDialog()
    EnsureDim()
    local k = K()
    local W, H = 314, 200
    dlg:SetSize(W * k, H * k)
    dlg:ClearAllPoints()
    local L = ns.layout
    local tb = (L and L.taskbarPx or 0) * (L and L.px or 1)
    dlg:SetPoint("CENTER", ns.screen, "CENTER", 0, tb / 2)
    dlg.top:ClearAllPoints(); dlg.top:SetPoint("TOPLEFT", dlg, "TOPLEFT", 0, 0); dlg.top:SetPoint("TOPRIGHT", dlg, "TOPRIGHT", 0, 0); dlg.top:SetHeight(46 * k)
    dlg.topLine:ClearAllPoints(); dlg.topLine:SetPoint("TOPLEFT", dlg.top, "BOTTOMLEFT", 0, 0); dlg.topLine:SetPoint("TOPRIGHT", dlg.top, "BOTTOMRIGHT", 0, 0); dlg.topLine:SetHeight(2 * k)
    dlg.bot:ClearAllPoints(); dlg.bot:SetPoint("BOTTOMLEFT", dlg, "BOTTOMLEFT", 0, 0); dlg.bot:SetPoint("BOTTOMRIGHT", dlg, "BOTTOMRIGHT", 0, 0); dlg.bot:SetHeight(44 * k)
    dlg.botLine:ClearAllPoints(); dlg.botLine:SetPoint("BOTTOMLEFT", dlg.bot, "TOPLEFT", 0, 0); dlg.botLine:SetPoint("BOTTOMRIGHT", dlg.bot, "TOPRIGHT", 0, 0); dlg.botLine:SetHeight(2 * k)
    dlg.mid:ClearAllPoints(); dlg.mid:SetPoint("TOPLEFT", dlg, "TOPLEFT", 0, -46 * k); dlg.mid:SetPoint("BOTTOMRIGHT", dlg, "BOTTOMRIGHT", 0, 44 * k)
    wm:SetFont(dlg.title, 16)
    dlg.title:SetText(title)
    dlg.title:ClearAllPoints(); dlg.title:SetPoint("LEFT", dlg.top, "LEFT", 12 * k, 0)
    dlg.flag:SetSize(32 * k, 32 * k)
    dlg.flag:ClearAllPoints(); dlg.flag:SetPoint("RIGHT", dlg.top, "RIGHT", -10 * k, 0)
    local n = #buttons
    local span = W / (n + 1)
    for i, b in ipairs(dlg.btns) do
        local d = buttons[i]
        b:SetShown(d and true or false)
        if d then
            b.fn = d[3]
            wm.SetIconTexture(b.icon, Icon32(d[2]))
            wm.SetIconTexture(b.glow, Icon32(d[2]))
            b.icon:SetSize(33 * k, 33 * k)
            b.icon:ClearAllPoints(); b.icon:SetPoint("TOP", b, "TOP", 0, 0)
            b.text:SetText(d[1])
            b.text:ClearAllPoints(); b.text:SetPoint("TOP", b.icon, "BOTTOM", 0, -6 * k)
            b:SetSize(80 * k, 56 * k)
            b:ClearAllPoints()
            b:SetPoint("TOP", dlg, "TOPLEFT", span * i * k, -(46 + 26) * k)
        end
    end
    dlg.cancel:ClearAllPoints()
    dlg.cancel:SetPoint("RIGHT", dlg.bot, "RIGHT", -12 * k, 0)
    -- the screen fades towards grey (XP desaturates the desktop behind this dialog)
    dim:ClearAllPoints()
    dim:SetAllPoints(ns.screen)
    dim:SetAlpha(0)
    dim:Show()
    local t0 = GetTime and GetTime() or 0
    dim:SetScript("OnUpdate", function(self)
        local p = ((GetTime and GetTime() or 0) - t0) / 1.2
        if p >= 1 then self:SetAlpha(0.55); self:SetScript("OnUpdate", nil) return end
        self:SetAlpha(0.55 * p)
    end)
    dlg:Show()
end

function SM:TurnOffDialog()
    ShowDialog("Turn off computer", {
        { "Stand By", "standby", StandBy },
        { "Turn Off", "turnoff", function()
            CloseDialog()
            if ns.PlaySound then ns.PlaySound("xp_sm_shutdown") end
            if C_Timer and C_Timer.After then
                C_Timer.After(0.3, function() if Quit then pcall(Quit) end end)
            elseif Quit then pcall(Quit) end
        end },
        { "Restart", "restart", function()
            CloseDialog()
            if ReloadUI then pcall(ReloadUI) end
        end },
    })
end

function SM:LogOffDialog()
    ShowDialog("Log Off Windows", {
        { "Switch User", "switchuser", function()
            CloseDialog()
            if ns.PlaySound then ns.PlaySound("xp_sm_logoff") end
            if Logout then pcall(Logout) end
        end },
        { "Log Off", "logoff", function()
            CloseDialog()
            if ns.PlaySound then ns.PlaySound("xp_sm_logoff") end
            if Logout then pcall(Logout) end
        end },
    })
end

---------------------------------------------------------------------------------------------------
ns.RegisterCallback("LAYOUT", function()
    -- re-fit (LAYOUT can fire while the menu is open; only a real scale change matters)
    if menuOpen and menu then
        SM:CloseCascades(1)
        local ok, err = pcall(Layout)
        if not ok then report(err); SM:Close() end
    end
end)
ns.RegisterCallback("ENABLED", function(on) if not on then SM:Close(); CloseDialog() end end)
ns.RegisterCallback("POWER", function(on) if not on then SM:Close(); CloseDialog() end end)
