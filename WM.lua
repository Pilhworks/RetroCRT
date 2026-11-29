--[[ RetroCRT - WM.lua
     The Windows XP (Luna blue) window manager of the RetroCRT shell. The game is the "maximized
     application" of an XP desktop drawn on the tube; app windows float above it (and above the
     XP desktop while the game is minimized), with 1:1 Luna chrome:

       * blue caption with rounded top corners (active / inactive gradients), Trebuchet MS Bold 13
         white title with a navy drop shadow, 16 px icon, minimize / maximize|restore / close
         (red) 21x21 buttons with hover / pressed / inactive states, 4 px blue frame;
       * drag by the caption (clamped to the desktop), resize from the edges / corners, double-click
         the caption = maximize / restore, right-click the caption or click the icon = system menu,
         double-click the icon = close; minimize to the taskbar (Taskbar.lua draws the task buttons),
         click raises + activates (inactive windows get the pale caption);
       * XP widgets (push button, edit box, check box, track bar, scroll bar, menu bar, popup menus,
         message box with the real XP sounds).

     Layering (strata TOOLTIP, children of ns.root): desktop 6900-6999 (Desktop.lua fills it),
     windows 7000-8599 (100 levels per window, restacked on focus), taskbar 8700-8720, popup menus
     8750-8790. Sizes are XP pixels (1024x768 desktop); k = root units per XP pixel (WM:K()).
     Keyboard: no frame here takes keyboard input except edit boxes while they have focus
     (Esc / clicking elsewhere clears it), so game keys keep working.

     Media: Media/xp_win.tga (Luna chrome atlas) + xp_win_icons.tga + xp_win_*.ogg, built by
     tools/build_shell_assets.py from XP.css's pixel captures (botoxparty/XP.css, MIT) and the real
     XP sounds - Microsoft art / sounds, personal use only. ]]

local ADDON, ns = ...

local WM = ns.WM or {}
ns.WM = WM

local floor, max, min, abs = math.floor, math.max, math.min, math.abs
local type, pairs, ipairs, pcall, tostring, select = type, pairs, ipairs, pcall, tostring, select
local tinsert, tremove, sort, wipe = table.insert, table.remove, table.sort, wipe or function(t) for key in pairs(t) do t[key] = nil end return t end

local MEDIA = ns.MEDIA or "Interface\\AddOns\\RetroCRT\\Media\\"
local ATLAS = MEDIA .. "xp_win"
local ICONS = MEDIA .. "xp_win_icons"
local FONT_FILES = {
    normal = MEDIA .. "xp_font\\tahoma.ttf",
    bold   = MEDIA .. "xp_font\\tahomabd.ttf",
    title  = MEDIA .. "xp_font\\trebucbd.ttf",
}
local FALLBACK_FONT = "Fonts\\ARIALN.TTF"

WM.MEDIA, WM.ATLAS, WM.ICONS = MEDIA, ATLAS, ICONS

-- frame levels
local LV_DESK = 6900
local LV_WIN, LV_STEP, LV_WIN_TOP = 7000, 100, 8500
local LV_MENU = 8750
WM.LEVEL_DESKTOP, WM.LEVEL_WINDOW, WM.LEVEL_MENU = LV_DESK, LV_WIN, LV_MENU

-- XP metrics (pixels of the 1024x768 XP desktop)
local TITLE_H, FRAME = 29, 4
local CAP_W = 16                         -- rounded caption cap width in the atlas
local TBTN, TBTN_TOP, TBTN_RIGHT, TBTN_GAP = 21, 5, 5, 2
local ICON_X, TEXT_X = 6, 26
local MENUBAR_H = 20
local AW = 256                           -- atlas size

WM.TITLE_H, WM.FRAME, WM.MENUBAR_H = TITLE_H, FRAME, MENUBAR_H

-- colors
local function hex(h, a)
    return { tonumber(h:sub(1, 2), 16) / 255, tonumber(h:sub(3, 4), 16) / 255, tonumber(h:sub(5, 6), 16) / 255, a or 1 }
end
local C = {
    face      = hex("ece9d8"),
    white     = hex("ffffff"),
    black     = hex("000000"),
    editLine  = hex("7f9db9"),
    menuLine  = hex("aca899"),
    menuHot   = hex("316ac5"),
    grayText  = hex("aca899"),
    disText   = hex("a19f8b"),
    titleIn   = hex("d8e4f8"),
    shadow    = hex("0f1089"),
    -- frame lines, outer -> inner
    frameL    = { hex("0831d9"), hex("1665ec"), hex("0e5ee6"), hex("0753de") },
    frameR    = { hex("00138c"), hex("001ea0"), hex("003bda"), hex("0b52da") },
    frameLi   = { hex("7187e3"), hex("8ca4ee"), hex("86a0ee"), hex("7d98ec") },
    frameRi   = { hex("6a7fd6"), hex("7488dc"), hex("7f96e4"), hex("89a2ec") },
    trackDark = hex("9d9c99"),
}
WM.COLORS = C

---------------------------------------------------------------------------------------------------
-- small helpers
---------------------------------------------------------------------------------------------------
local function report(err)
    if ns.ReportError then ns.ReportError(err) end
end

local function safecall(fn, ...)
    if type(fn) ~= "function" then return end
    local ok, a, b = pcall(fn, ...)
    if not ok then report(a) return end
    return a, b
end
WM.SafeCall = safecall

local function SetColor(t, c, a)
    t:SetColorTexture(c[1], c[2], c[3], a or c[4] or 1)
end

local function Tex(parent, layer, sub, c)
    local t = parent:CreateTexture(nil, layer or "ARTWORK", nil, sub or 0)
    if c then SetColor(t, c) end
    return t
end

local function AtlasTex(parent, layer, sub)
    local t = parent:CreateTexture(nil, layer or "ARTWORK", nil, sub or 0)
    t:SetTexture(ATLAS)
    return t
end

local function TC(t, x, y, w, h)
    t:SetTexCoord(x / AW, (x + w) / AW, y / AW, (y + h) / AW)
end
WM.AtlasCoord = TC

local function SetIconTex(t, icon)
    if type(icon) == "string" then
        t:SetTexture(icon)
        t:SetTexCoord(0, 1, 0, 1)
    elseif type(icon) == "table" and icon[1] then
        t:SetTexture(icon[1])
        t:SetTexCoord(icon[2] or 0, icon[3] or 1, icon[4] or 0, icon[5] or 1)
    else
        -- generic XP application icon
        t:SetTexture(ICONS)
        t:SetTexCoord(0, 16 / 128, 32 / 64, 48 / 64)
    end
end
WM.SetIconTexture = SetIconTex

local function CursorXY()
    local x, y = 0, 0
    if GetCursorPosition then x, y = GetCursorPosition() end
    local s = (ns.root and ns.root.GetEffectiveScale and ns.root:GetEffectiveScale()) or 1
    if not s or s == 0 then s = 1 end
    return (x or 0) / s, (y or 0) / s
end
WM.CursorXY = CursorXY

local function Now() return GetTime and GetTime() or 0 end

local function Over(f)
    return f and f.IsVisible and f:IsVisible() and f.IsMouseOver and f:IsMouseOver() or false
end
WM.IsOver = Over

---------------------------------------------------------------------------------------------------
-- scale: root units per XP pixel (the taskbar is 30 XP px = L.taskbarPx physical px)
---------------------------------------------------------------------------------------------------
local k = 1

local function ComputeK()
    local L = ns.layout
    if not L or not L.px or not L.h or L.h <= 0 then return k end
    local tb = L.taskbarPx or 0
    if tb > 0 then return tb * L.px / 30 end
    return L.h / 768
end

function WM:K() return k end

-- desktop size in XP px
local function DeskSize()
    local L = ns.layout
    if not L or not L.w then return 1024, 738 end
    local tb = (L.taskbarPx or 0) * (L.px or 1)
    return L.w / k, (L.h - tb) / k
end
function WM:DesktopSize() return DeskSize() end

---------------------------------------------------------------------------------------------------
-- fonts (every FontString / EditBox set through here follows layout changes automatically)
---------------------------------------------------------------------------------------------------
local fontReg = setmetatable({}, { __mode = "k" })
local badFont = {}

local function ApplyFont(fs, px, style)
    local file = FONT_FILES[style or "normal"] or FONT_FILES.normal
    px = max(1, px)
    if not badFont[file] then
        local ok, res = pcall(fs.SetFont, fs, file, px, "")
        if ok and res ~= false and fs:GetFont() then return end
        badFont[file] = true          -- not loaded (new file without a client restart): fall back
    end
    local ok, res = pcall(fs.SetFont, fs, FALLBACK_FONT, px, "")
    if ok and res ~= false and fs:GetFont() then return end
    pcall(fs.SetFont, fs, STANDARD_TEXT_FONT or "Fonts\\FRIZQT__.TTF", px, "")
end

-- style: nil | "bold" | "title"
function WM:SetFont(fs, sizeXP, style)
    if not fs or not fs.SetFont then return end
    sizeXP = sizeXP or 11
    if style ~= "bold" and style ~= "title" then style = nil end
    fontReg[fs] = { sizeXP, style }
    ApplyFont(fs, sizeXP * k, style)
end

local function NewText(parent, layer, sizeXP, style, color)
    local fs = parent:CreateFontString(nil, layer or "OVERLAY")
    WM:SetFont(fs, sizeXP or 11, style)
    fs:SetShadowOffset(0, 0)
    local c = color or C.black
    fs:SetTextColor(c[1], c[2], c[3], c[4] or 1)
    fs:SetJustifyH("LEFT")
    if fs.SetWordWrap then fs:SetWordWrap(false) end
    fs:SetText("")
    return fs
end
WM.NewText = function(_, parent, layer, sizeXP, style, color) return NewText(parent, layer, sizeXP, style, color) end

-- widgets that need re-layout when k changes: obj -> fn(obj, k)
local relayout = setmetatable({}, { __mode = "k" })
local function OnRelayout(obj, fn)
    relayout[obj] = fn
    safecall(fn, obj, k)
end
WM.OnRelayout = function(_, obj, fn) OnRelayout(obj, fn) end

---------------------------------------------------------------------------------------------------
-- nine-slice from the atlas
---------------------------------------------------------------------------------------------------
local function NineCreate(frame, layer, sub)
    local p = {}
    for i = 1, 9 do p[i] = AtlasTex(frame, layer or "BACKGROUND", sub or 0) end
    return p
end

-- cell (x, y, w, h) in atlas texels, margin m texels; ms = margin size in root units
local function NineSet(p, frame, x, y, w, h, m, ms)
    local xs = { x, x + m, x + w - m, x + w }
    local ys = { y, y + m, y + h - m, y + h }
    local i = 0
    for row = 1, 3 do
        for col = 1, 3 do
            i = i + 1
            local t = p[i]
            t:SetTexCoord(xs[col] / AW, xs[col + 1] / AW, ys[row] / AW, ys[row + 1] / AW)
        end
    end
    if not ms then return end
    -- anchors
    local function A(t, p1, r1, x1, y1, p2, r2, x2, y2)
        t:ClearAllPoints()
        t:SetPoint(p1, frame, r1, x1, y1)
        t:SetPoint(p2, frame, r2, x2, y2)
    end
    A(p[1], "TOPLEFT", "TOPLEFT", 0, 0, "BOTTOMRIGHT", "TOPLEFT", ms, -ms)
    A(p[2], "TOPLEFT", "TOPLEFT", ms, 0, "BOTTOMRIGHT", "TOPRIGHT", -ms, -ms)
    A(p[3], "TOPLEFT", "TOPRIGHT", -ms, 0, "BOTTOMRIGHT", "TOPRIGHT", 0, -ms)
    A(p[4], "TOPLEFT", "TOPLEFT", 0, -ms, "BOTTOMRIGHT", "BOTTOMLEFT", ms, ms)
    A(p[5], "TOPLEFT", "TOPLEFT", ms, -ms, "BOTTOMRIGHT", "BOTTOMRIGHT", -ms, ms)
    A(p[6], "TOPLEFT", "TOPRIGHT", -ms, -ms, "BOTTOMRIGHT", "BOTTOMRIGHT", 0, ms)
    A(p[7], "TOPLEFT", "BOTTOMLEFT", 0, ms, "BOTTOMRIGHT", "BOTTOMLEFT", ms, 0)
    A(p[8], "TOPLEFT", "BOTTOMLEFT", ms, ms, "BOTTOMRIGHT", "BOTTOMRIGHT", -ms, 0)
    A(p[9], "TOPLEFT", "BOTTOMRIGHT", -ms, ms, "BOTTOMRIGHT", "BOTTOMRIGHT", 0, 0)
end
WM.NineCreate, WM.NineSet = NineCreate, NineSet

-- 4 one-line textures around a frame: top, bottom, left, right
local function Edges(frame, layer, sub, c)
    local e = {}
    for i = 1, 4 do e[i] = Tex(frame, layer or "BORDER", sub or 0, c) end
    return e
end
local function EdgesLayout(e, owner, th, inset)
    inset = inset or 0
    local t, b, l, r = e[1], e[2], e[3], e[4]
    t:ClearAllPoints(); t:SetPoint("TOPLEFT", owner, "TOPLEFT", inset, -inset); t:SetPoint("TOPRIGHT", owner, "TOPRIGHT", -inset, -inset); t:SetHeight(th)
    b:ClearAllPoints(); b:SetPoint("BOTTOMLEFT", owner, "BOTTOMLEFT", inset, inset); b:SetPoint("BOTTOMRIGHT", owner, "BOTTOMRIGHT", -inset, inset); b:SetHeight(th)
    l:ClearAllPoints(); l:SetPoint("TOPLEFT", owner, "TOPLEFT", inset, -inset); l:SetPoint("BOTTOMLEFT", owner, "BOTTOMLEFT", inset, inset); l:SetWidth(th)
    r:ClearAllPoints(); r:SetPoint("TOPRIGHT", owner, "TOPRIGHT", -inset, -inset); r:SetPoint("BOTTOMRIGHT", owner, "BOTTOMRIGHT", -inset, inset); r:SetWidth(th)
end
WM.Edges, WM.EdgesLayout = Edges, EdgesLayout

---------------------------------------------------------------------------------------------------
-- the desktop area frame (picture above the taskbar); Desktop.lua draws the wallpaper / icons
---------------------------------------------------------------------------------------------------
local desk
local function EnsureDesk()
    if desk then return desk end
    if not ns.root then return nil end
    desk = CreateFrame("Frame", nil, ns.root)
    desk:SetFrameStrata("TOOLTIP")
    desk:SetFrameLevel(LV_DESK)
    desk:EnableMouse(false)
    desk:SetSize(1, 1)
    desk:SetPoint("TOPLEFT", ns.root, "TOPLEFT", 0, 0)
    return desk
end
EnsureDesk()

function WM:Desktop() return EnsureDesk() end

local function LayoutDesk()
    if not EnsureDesk() or not ns.screen then return end
    local L = ns.layout
    if not L or not L.w then return end
    local tb = (L.taskbarPx or 0) * (L.px or 1)
    desk:ClearAllPoints()
    desk:SetPoint("TOPLEFT", ns.screen, "TOPLEFT", 0, 0)
    desk:SetPoint("TOPRIGHT", ns.screen, "TOPRIGHT", 0, 0)
    desk:SetHeight(max(1, L.h - tb))
    desk:SetWidth(L.w)
end

---------------------------------------------------------------------------------------------------
-- saved shell state
---------------------------------------------------------------------------------------------------
local function SDB()
    local db = ns.db
    if type(db) ~= "table" then return nil end
    if type(db.shell) ~= "table" then db.shell = {} end
    return db.shell
end
WM.ShellDB = SDB

local function WinDB(id)
    local s = SDB()
    if not s or not id then return nil end
    if type(s.win) ~= "table" then s.win = {} end
    if type(s.win[id]) ~= "table" then s.win[id] = {} end
    return s.win[id]
end

---------------------------------------------------------------------------------------------------
-- windows
---------------------------------------------------------------------------------------------------
local Window = {}
Window.__index = Window
WM.Window = Window

local byId = {}            -- id -> win
local zorder = {}          -- bottom .. top (open windows)
local openOrder = {}       -- taskbar order (open windows)
local focusWin = nil
local cascadeN = 0
local msgN = 0

local function TaskbarRefresh()
    local T = ns.Taskbar
    if T and T.RefreshTasks then safecall(T.RefreshTasks, T) end
end

local function IndexOf(list, v)
    for i = 1, #list do if list[i] == v then return i end end
end

-- move every descendant along when a window's base level changes (deltas preserved, 1..99)
local function CollectLevels(frame, base, out)
    local n = select("#", frame:GetChildren())
    if n == 0 then return end
    local kids = { frame:GetChildren() }
    for i = 1, #kids do
        local c = kids[i]
        if c and c.GetFrameLevel then
            out[#out + 1] = c
            out[#out + 1] = c:GetFrameLevel() - base
            CollectLevels(c, base, out)
        end
    end
end

local function SetBaseLevel(win, level)
    local f = win.frame
    local old = f:GetFrameLevel()
    if old == level and win.leveled then return end
    win.leveled = true
    local list = {}
    CollectLevels(f, old, list)
    f:SetFrameLevel(level)
    for i = 1, #list, 2 do
        local d = list[i + 1]
        if d < 1 then d = 1 elseif d > 99 then d = 99 end
        list[i]:SetFrameLevel(level + d)
    end
end

local function Restack()
    -- topmost (dialogs) above normal ones; order otherwise kept
    local normal, top = {}, {}
    for _, w in ipairs(zorder) do
        if w.topmost then top[#top + 1] = w else normal[#normal + 1] = w end
    end
    wipe(zorder)
    for _, w in ipairs(normal) do zorder[#zorder + 1] = w end
    for _, w in ipairs(top) do zorder[#zorder + 1] = w end
    for i, w in ipairs(zorder) do
        SetBaseLevel(w, min(LV_WIN + (i - 1) * LV_STEP, LV_WIN_TOP))
    end
end

-- caption / frame art for the active or inactive state
local function PaintChrome(win)
    local act = (focusWin == win) or win.forceActive
    local ox = act and 0 or 40
    local maxd = win.maximized
    local cap = win.cap
    if maxd then
        TC(cap.l, ox + 16, 0, 8, TITLE_H)
        TC(cap.r, ox + 16, 0, 8, TITLE_H)
    else
        TC(cap.l, ox, 0, CAP_W, TITLE_H)
        TC(cap.r, ox + 24, 0, CAP_W, TITLE_H)
    end
    TC(cap.m, ox + 18, 0, 4, TITLE_H)
    local fl, fr = act and C.frameL or C.frameLi, act and C.frameR or C.frameRi
    for i = 1, 4 do
        SetColor(win.fl[i], fl[i])
        SetColor(win.fr[i], fr[i])
        SetColor(win.fb[i], fr[i])
    end
    local tc = act and C.white or C.titleIn
    win.title:SetTextColor(tc[1], tc[2], tc[3], 1)
    if act then
        win.title:SetShadowColor(C.shadow[1], C.shadow[2], C.shadow[3], 1)
    else
        win.title:SetShadowColor(0, 0, 0, 0)
    end
    for _, b in ipairs(win.tbtns) do b:Paint() end
end

local function ClampPos(win)
    local dw, dh = DeskSize()
    win.w = min(max(win.w, win.minW), max(win.minW, floor(dw)))
    win.h = min(max(win.h, win.minH), max(win.minH, floor(dh)))
    win.x = min(max(win.x, 0), max(0, dw - win.w))
    win.y = min(max(win.y, 0), max(0, dh - win.h))
end

function Window:Layout()
    local f = self.frame
    if not EnsureDesk() then return end
    self.k = k
    local dw, dh = DeskSize()
    f:ClearAllPoints()
    if self.maximized then
        f:SetPoint("TOPLEFT", desk, "TOPLEFT", -FRAME * k, 0)
        f:SetSize((dw + 2 * FRAME) * k, (dh + FRAME) * k)
    else
        ClampPos(self)
        f:SetPoint("TOPLEFT", desk, "TOPLEFT", floor(self.x + 0.5) * k, -floor(self.y + 0.5) * k)
        f:SetSize(self.w * k, self.h * k)
    end
    local one = k
    -- caption
    local cap = self.cap
    cap.l:SetSize(CAP_W * k, TITLE_H * k)
    cap.r:SetSize(CAP_W * k, TITLE_H * k)
    self.titleBar:ClearAllPoints()
    self.titleBar:SetPoint("TOPLEFT", f, "TOPLEFT", 0, 0)
    self.titleBar:SetPoint("TOPRIGHT", f, "TOPRIGHT", 0, 0)
    self.titleBar:SetHeight(TITLE_H * k)
    -- frame lines (outer -> inner)
    for i = 1, 4 do
        local o = (i - 1) * one
        local l, r, b = self.fl[i], self.fr[i], self.fb[i]
        l:ClearAllPoints(); l:SetPoint("TOPLEFT", f, "TOPLEFT", o, -TITLE_H * k); l:SetPoint("BOTTOMLEFT", f, "BOTTOMLEFT", o, o); l:SetWidth(one)
        r:ClearAllPoints(); r:SetPoint("TOPRIGHT", f, "TOPRIGHT", -o, -TITLE_H * k); r:SetPoint("BOTTOMRIGHT", f, "BOTTOMRIGHT", -o, o); r:SetWidth(one)
        b:ClearAllPoints(); b:SetPoint("BOTTOMLEFT", f, "BOTTOMLEFT", o, o); b:SetPoint("BOTTOMRIGHT", f, "BOTTOMRIGHT", -o, o); b:SetHeight(one)
    end
    -- icon / title / buttons
    self.icon:SetSize(16 * k, 16 * k)
    self.icon:ClearAllPoints()
    self.icon:SetPoint("TOPLEFT", f, "TOPLEFT", ICON_X * k, -floor((TITLE_H - 16) / 2 + 0.5) * k)
    self.iconBtn:SetAllPoints(self.icon)
    local x = -TBTN_RIGHT * k
    local leftmost
    for i = #self.tbtns, 1, -1 do
        local b = self.tbtns[i]
        if b:IsShown() then
            b:SetSize(TBTN * k, TBTN * k)
            b:ClearAllPoints()
            b:SetPoint("TOPRIGHT", f, "TOPRIGHT", x, -TBTN_TOP * k)
            x = x - (TBTN + TBTN_GAP) * k
            leftmost = b
        end
    end
    self.title:ClearAllPoints()
    self.title:SetPoint("LEFT", f, "TOPLEFT", TEXT_X * k, -(TITLE_H / 2 + 0.5) * k)
    if leftmost then
        self.title:SetPoint("RIGHT", leftmost, "LEFT", -4 * k, 0)
    else
        self.title:SetPoint("RIGHT", f, "TOPRIGHT", -6 * k, -(TITLE_H / 2) * k)
    end
    self.title:SetShadowOffset(k, -k)
    -- menu bar + client
    local mh = self.menuBar and MENUBAR_H or 0
    if self.menuBar then
        self.menuBar:ClearAllPoints()
        self.menuBar:SetPoint("TOPLEFT", f, "TOPLEFT", FRAME * k, -TITLE_H * k)
        self.menuBar:SetPoint("TOPRIGHT", f, "TOPRIGHT", -FRAME * k, -TITLE_H * k)
        self.menuBar:SetHeight(MENUBAR_H * k)
        if self.menuBar.Relayout then self.menuBar:Relayout() end
    end
    self.content:ClearAllPoints()
    self.content:SetPoint("TOPLEFT", f, "TOPLEFT", FRAME * k, -(TITLE_H + mh) * k)
    self.content:SetPoint("BOTTOMRIGHT", f, "BOTTOMRIGHT", -FRAME * k, FRAME * k)
    -- resize grips
    local g, gc = 5 * k, 14 * k
    local gr = self.grips
    local show = self.resizable and not self.maximized
    for _, gf in pairs(gr) do gf:SetShown(show) end
    if show then
        local function G(gf, p1, x1, y1, p2, x2, y2)
            gf:ClearAllPoints(); gf:SetPoint(p1, f, p1, x1, y1); gf:SetPoint(p2, f, p2, x2, y2)
        end
        G(gr.T, "TOPLEFT", gc, 0, "TOPRIGHT", -gc, 0);                 gr.T:SetHeight(3 * k)
        G(gr.B, "BOTTOMLEFT", gc, 0, "BOTTOMRIGHT", -gc, 0);           gr.B:SetHeight(g)
        G(gr.L, "TOPLEFT", 0, -gc, "BOTTOMLEFT", 0, gc);               gr.L:SetWidth(g)
        G(gr.R, "TOPRIGHT", 0, -gc, "BOTTOMRIGHT", 0, gc);             gr.R:SetWidth(g)
        for _, key in ipairs({ "TL", "TR", "BL", "BR" }) do gr[key]:SetSize(gc, gc) end
        gr.TL:ClearAllPoints(); gr.TL:SetPoint("TOPLEFT", f, "TOPLEFT", 0, 0); gr.TL:SetSize(gc * 0.5, gc * 0.5)
        gr.TR:ClearAllPoints(); gr.TR:SetPoint("TOPRIGHT", f, "TOPRIGHT", 0, 0); gr.TR:SetSize(gc * 0.5, gc * 0.5)
        gr.BL:ClearAllPoints(); gr.BL:SetPoint("BOTTOMLEFT", f, "BOTTOMLEFT", 0, 0)
        gr.BR:ClearAllPoints(); gr.BR:SetPoint("BOTTOMRIGHT", f, "BOTTOMRIGHT", 0, 0)
    end
    PaintChrome(self)
end

function Window:GetClientSize()
    local mh = self.menuBar and MENUBAR_H or 0
    local w, h = self.w, self.h
    if self.maximized then
        local dw, dh = DeskSize()
        w, h = dw + 2 * FRAME, dh + FRAME
    end
    return max(0, w - 2 * FRAME), max(0, h - TITLE_H - FRAME - mh)
end

function Window:NotifyResize()
    if self.onResize then
        local cw, ch = self:GetClientSize()
        safecall(self.onResize, self, cw, ch)
    end
end

function Window:Save()
    local d = WinDB(self.saveId)
    if not d then return end
    d.x, d.y, d.w, d.h, d.max = floor(self.x + 0.5), floor(self.y + 0.5), floor(self.w + 0.5), floor(self.h + 0.5), self.maximized or nil
end

function Window:IsOpen() return self.open and true or false end
function Window:IsMinimized() return (self.open and self.minimized) and true or false end
function Window:IsMaximized() return self.maximized and true or false end
function Window:IsFocused() return focusWin == self end
function Window:IsVisible() return self.open and not self.minimized and self.frame:IsVisible() end

function Window:SetTitle(text)
    self.titleText = text and tostring(text) or ""
    self.title:SetText(self.titleText)
    TaskbarRefresh()
end
function Window:GetTitle() return self.titleText end

function Window:SetIcon(file, l, r, t, b)
    if type(file) == "table" then self.iconDef = file
    elseif file then self.iconDef = { file, l, r, t, b }
    else self.iconDef = nil end
    SetIconTex(self.icon, self.iconDef)
    TaskbarRefresh()
end
function Window:GetIcon() return self.iconDef end

-- outer size in XP px
function Window:SetSize(w, h)
    self.w, self.h = w or self.w, h or self.h
    if self.frame then self:Layout() end
    self:NotifyResize()
    self:Save()
end
function Window:GetSize() return self.w, self.h end

function Window:SetPosition(x, y)
    self.x, self.y = x or self.x, y or self.y
    self:Layout()
    self:Save()
end
function Window:GetPosition() return self.x, self.y end

function Window:Center()
    local dw, dh = DeskSize()
    self.x, self.y = floor((dw - self.w) / 2), floor((dh - self.h) / 2)
    self:Layout()
end

function Window:Open()
    if self.open then
        if self.minimized then self:Restore() else self:Focus() end
        return self
    end
    self.open = true
    self.minimized = false
    -- position: saved > given > cascade
    local d = (not self.noSave) and WinDB(self.saveId)
    if d and d.x and not self.placed then
        self.x, self.y = d.x, d.y
        if self.resizable and d.w then self.w, self.h = d.w, d.h end
        if self.maximizable and d.max then self.maximized = true end
    elseif not self.placed then
        local dw, dh = DeskSize()
        if self.def.x then self.x, self.y = self.def.x, self.def.y or 40
        elseif self.center then
            self.x, self.y = floor((dw - self.w) / 2), floor((dh - self.h) / 2)
        else
            cascadeN = cascadeN + 1
            local step = (cascadeN - 1) % 8
            self.x, self.y = 60 + step * 26, 40 + step * 26
        end
    end
    self.placed = true
    tinsert(zorder, self)
    if not IndexOf(openOrder, self) then tinsert(openOrder, self) end
    self:Layout()
    self.frame:Show()
    self:Focus()
    safecall(self.onShow, self)
    self:NotifyResize()
    TaskbarRefresh()
    return self
end

function Window:Close(force)
    if not self.open then return end
    if not force and self.onClose then
        local cancel = safecall(self.onClose, self)
        if cancel == true then return end
    end
    self.open = false
    self.minimized = false
    self.flashing = false
    self.dragging, self.sizing = nil, nil
    self:Save()
    local zi = IndexOf(zorder, self); if zi then tremove(zorder, zi) end
    local oi = IndexOf(openOrder, self); if oi then tremove(openOrder, oi) end
    self.frame:Hide()
    WM:CloseMenus()
    if focusWin == self then
        focusWin = nil
        safecall(self.onBlur, self)
        WM:FocusTop()
    end
    safecall(self.onHide, self)
    TaskbarRefresh()
    if self.temp then byId[self.id] = nil end
end

function Window:Minimize()
    if not self.open or self.minimized then return end
    self.minimized = true
    WM:PlayMinimizeFx(self, true)
    self.frame:Hide()
    WM:CloseMenus()
    if focusWin == self then
        focusWin = nil
        safecall(self.onBlur, self)
        WM:FocusTop()
    end
    safecall(self.onHide, self)
    TaskbarRefresh()
end

function Window:Restore()
    if not self.open then return self:Open() end
    if self.minimized then
        self.minimized = false
        self:Layout()
        self.frame:Show()
        WM:PlayMinimizeFx(self, false)
        safecall(self.onShow, self)
        self:Focus()
        return
    end
    if self.maximized then self:ToggleMaximize() end
end

function Window:ToggleMaximize()
    if not self.maximizable or not self.open then return end
    self.maximized = not self.maximized
    if self.minimized then self.minimized = false; self.frame:Show() end
    self.maxBtn.glyph = self.maximized and 2 or 1
    self:Layout()
    self:NotifyResize()
    self:Save()
    self:Focus()
end
function Window:Maximize() if not self.maximized then self:ToggleMaximize() end end

function Window:Focus()
    if not self.open then return end
    if self.minimized then return self:Restore() end
    local zi = IndexOf(zorder, self)
    if zi then tremove(zorder, zi) end
    tinsert(zorder, self)
    Restack()
    if self.flashing then self.flashing = false end
    if focusWin ~= self then
        local old = focusWin
        focusWin = self
        if old and old.frame then PaintChrome(old); safecall(old.onBlur, old) end
        PaintChrome(self)
        safecall(self.onFocus, self)
        if ns.Fire then ns.Fire("SHELL_FOCUS", self) end
    end
    TaskbarRefresh()
end

function Window:Blur()
    if focusWin == self then
        focusWin = nil
        PaintChrome(self)
        safecall(self.onBlur, self)
        TaskbarRefresh()
        if ns.Fire then ns.Fire("SHELL_FOCUS", nil) end
    end
end

-- MSN-style: the task button flashes orange until the window gets focus
function Window:Flash(on)
    if on == nil then on = true end
    if on and focusWin == self and self.open and not self.minimized then on = false end
    self.flashing = on and true or false
    self.flashStart = Now()
    TaskbarRefresh()
end
function Window:IsFlashing() return self.flashing and true or false end

function Window:SetResizable(on)
    self.resizable = on and true or false
    self:Layout()
end

function Window:GetFrame() return self.frame end

-- system menu (icon click / caption right-click / task button right-click)
function Window:SystemMenu(anchor)
    local w = self
    local items = {
        { "Restore",  function() w:Restore() end, disabled = not (w.minimized or w.maximized) },
        { "Move", nil, disabled = true },
        { "Size", nil, disabled = true },
        { "Minimize", function() w:Minimize() end, disabled = (w.minimized or not w.minimizable) },
        { "Maximize", function() if w.minimized then w:Restore() end if not w.maximized then w:ToggleMaximize() end end,
          disabled = (w.maximized or not w.maximizable) },
        "-",
        { "Close", function() w:Close() end, bold = true, shortcut = "Alt+F4" },
    }
    WM:PopupMenu(items, anchor)
end

---------------------------------------------------------------------------------------------------
-- caption buttons
---------------------------------------------------------------------------------------------------
local G_MIN, G_MAX, G_RESTORE, G_CLOSE, G_HELP = 0, 1, 2, 3, 4

local function TitleButton(win, glyph, onClick)
    local b = CreateFrame("Button", nil, win.titleBar)
    b.glyph = glyph
    b.win = win
    b.tex = AtlasTex(b, "ARTWORK")
    b.tex:SetAllPoints(b)
    b:RegisterForClicks("LeftButtonUp")
    function b:Paint()
        local s
        if self.disabled then s = 3
        elseif self.down and self.over then s = 2
        elseif self.over then s = 1
        elseif focusWin == self.win or self.win.forceActive then s = 0
        else s = 3 end
        TC(self.tex, self.glyph * 24, 32 + s * 24, 21, 21)
        self.tex:SetAlpha(self.disabled and 0.55 or 1)
    end
    b:SetScript("OnEnter", function(self) self.over = true; self:Paint() end)
    b:SetScript("OnLeave", function(self) self.over = false; self:Paint() end)
    b:SetScript("OnMouseDown", function(self) self.down = true; self:Paint() end)
    b:SetScript("OnMouseUp", function(self) self.down = false; self:Paint() end)
    b:SetScript("OnClick", function(self)
        if self.disabled then return end
        safecall(onClick)
    end)
    b:Paint()
    return b
end

---------------------------------------------------------------------------------------------------
-- drag / resize (live, like XP with "show window contents while dragging")
---------------------------------------------------------------------------------------------------
local active   -- { win, mode, cx, cy, x, y, w, h }
local mover = CreateFrame("Frame")
mover:Hide()

local function EndDrag()
    if not active then return end
    local win = active.win
    active = nil
    mover:Hide()
    if win.sizing then win.sizing = nil; win:NotifyResize() end
    win.dragging = nil
    win:Save()
    if ResetCursor then pcall(ResetCursor) end
end

mover:SetScript("OnUpdate", function()
    if not active then mover:Hide() return end
    local win = active.win
    if not win.open or (IsMouseButtonDown and not IsMouseButtonDown("LeftButton")) then
        EndDrag()
        return
    end
    local cx, cy = CursorXY()
    local dx, dy = (cx - active.cx) / k, -(cy - active.cy) / k      -- XP px, y down
    local m = active.mode
    if m == "move" then
        win.x, win.y = active.x + dx, active.y + dy
        win:Layout()
        return
    end
    local x, y, w, h = active.x, active.y, active.w, active.h
    local dw, dh = DeskSize()
    if m:find("L") then
        local nw = min(max(w - dx, win.minW), x + w)
        x = x + w - nw; w = nw
    elseif m:find("R") then
        w = min(max(w + dx, win.minW), dw - x)
    end
    if m:find("T") then
        local nh = min(max(h - dy, win.minH), y + h)
        y = y + h - nh; h = nh
    elseif m:find("B") then
        h = min(max(h + dy, win.minH), dh - y)
    end
    win.x, win.y, win.w, win.h = x, y, w, h
    win:Layout()
    local now = Now()
    if not active.last or now - active.last > 0.05 then
        active.last = now
        win:NotifyResize()
    end
end)

local function BeginDrag(win, mode)
    local cx, cy = CursorXY()
    active = { win = win, mode = mode, cx = cx, cy = cy, x = win.x, y = win.y, w = win.w, h = win.h }
    if mode == "move" then win.dragging = true else win.sizing = true end
    mover:Show()
end

local CURSORS = {
    T = "UI_RESIZE_CURSOR", B = "UI_RESIZE_CURSOR", L = "UI_RESIZE_CURSOR", R = "UI_RESIZE_CURSOR",
    TL = "UI_RESIZE_CURSOR", TR = "UI_RESIZE_CURSOR", BL = "UI_RESIZE_CURSOR", BR = "UI_RESIZE_CURSOR",
}

local function MakeGrip(win, key)
    local g = CreateFrame("Frame", nil, win.frame)
    g:EnableMouse(true)
    g:SetFrameLevel(win.frame:GetFrameLevel() + 90)
    g:SetScript("OnEnter", function()
        if SetCursor then pcall(SetCursor, CURSORS[key]) end
    end)
    g:SetScript("OnLeave", function()
        if not (active and active.win == win) and ResetCursor then pcall(ResetCursor) end
    end)
    g:SetScript("OnMouseDown", function(_, button)
        if button ~= "LeftButton" then return end
        win:Focus()
        BeginDrag(win, key)
    end)
    g:SetScript("OnMouseUp", function() EndDrag() end)
    return g
end

---------------------------------------------------------------------------------------------------
-- CreateWindow
---------------------------------------------------------------------------------------------------
function WM:CreateWindow(def)
    def = def or {}
    local id = def.id
    if id and byId[id] then
        local w = byId[id]
        if def.title and not w.open then w:SetTitle(def.title) end
        return w
    end
    if not id then msgN = msgN + 1; id = "win" .. msgN end
    if not ns.root then return nil end

    local win = setmetatable({}, Window)
    win.def = def
    win.id = id
    win.saveId = def.saveId or id
    win.noSave = def.save == false
    win.temp = def.temp
    win.k = k
    win.titleText = def.title and tostring(def.title) or ""
    win.iconDef = def.icon
    win.w, win.h = def.w or 400, def.h or 300
    win.minW, win.minH = def.minW or min(win.w, 160), def.minH or min(win.h, 80)
    win.x, win.y = def.x or 60, def.y or 40
    if def.x then win.placed = false end
    win.resizable = def.resizable ~= false
    win.maximizable = def.maximizable ~= false
    win.minimizable = def.minimizable ~= false
    win.taskbar = def.taskbar ~= false
    win.topmost = def.topmost
    win.center = def.center
    win.onClose, win.onResize, win.onShow, win.onHide = def.onClose, def.onResize, def.onShow, def.onHide
    win.onFocus, win.onBlur = def.onFocus, def.onBlur

    local f = CreateFrame("Frame", nil, ns.root)
    win.frame = f
    f.win = win
    f:SetFrameStrata("TOOLTIP")
    f:SetFrameLevel(LV_WIN)
    f:EnableMouse(true)
    if f.EnableMouseWheel then f:EnableMouseWheel(true) end
    f:SetScript("OnMouseWheel", function() end)       -- the wheel never zooms the camera through a window
    f:SetScript("OnMouseDown", function() win:Focus() end)
    f:Hide()

    -- caption
    local tb = CreateFrame("Frame", nil, f)
    win.titleBar = tb
    tb:EnableMouse(true)
    win.cap = {
        l = AtlasTex(tb, "BACKGROUND", 1),
        m = AtlasTex(tb, "BACKGROUND", 0),
        r = AtlasTex(tb, "BACKGROUND", 1),
    }
    win.cap.l:SetPoint("TOPLEFT", tb, "TOPLEFT", 0, 0)
    win.cap.r:SetPoint("TOPRIGHT", tb, "TOPRIGHT", 0, 0)
    win.cap.m:SetPoint("TOPLEFT", tb, "TOPLEFT", 0, 0)
    win.cap.m:SetPoint("BOTTOMRIGHT", tb, "BOTTOMRIGHT", 0, 0)
    win.icon = tb:CreateTexture(nil, "ARTWORK")
    SetIconTex(win.icon, win.iconDef)
    win.title = tb:CreateFontString(nil, "OVERLAY")
    WM:SetFont(win.title, 13, "title")
    win.title:SetJustifyH("LEFT")
    if win.title.SetWordWrap then win.title:SetWordWrap(false) end
    win.title:SetTextColor(1, 1, 1, 1)
    win.title:SetText(win.titleText)

    tb:SetScript("OnMouseDown", function(_, button)
        win:Focus()
        if button == "LeftButton" then
            local now = Now()
            if win.lastCapClick and now - win.lastCapClick < 0.4 then
                win.lastCapClick = nil
                if win.maximizable then win:ToggleMaximize() end
                return
            end
            win.lastCapClick = now
            if not win.maximized then BeginDrag(win, "move") end
        end
    end)
    tb:SetScript("OnMouseUp", function(_, button)
        if button == "RightButton" then win:SystemMenu() return end
        EndDrag()
    end)

    -- icon: click = system menu, double-click = close
    win.iconBtn = CreateFrame("Button", nil, tb)
    win.iconBtn:RegisterForClicks("LeftButtonUp")
    win.iconBtn:SetScript("OnMouseDown", function() win:Focus() end)
    win.iconBtn:SetScript("OnClick", function(self)
        local now = Now()
        if win.lastIconClick and now - win.lastIconClick < 0.4 then
            win.lastIconClick = nil
            WM:CloseMenus()
            win:Close()
            return
        end
        win.lastIconClick = now
        win:SystemMenu(self)
    end)

    win.tbtns = {}
    if win.minimizable or win.maximizable then
        win.minBtn = TitleButton(win, G_MIN, function() win:Minimize() end)
        win.minBtn.disabled = not win.minimizable
        win.maxBtn = TitleButton(win, G_MAX, function() win:ToggleMaximize() end)
        win.maxBtn.disabled = not win.maximizable
        tinsert(win.tbtns, win.minBtn)
        tinsert(win.tbtns, win.maxBtn)
    else
        win.maxBtn = { }   -- glyph sink
    end
    if def.help then
        win.helpBtn = TitleButton(win, G_HELP, function() safecall(def.help, win) end)
        tinsert(win.tbtns, win.helpBtn)
    end
    win.closeBtn = TitleButton(win, G_CLOSE, function() win:Close() end)
    tinsert(win.tbtns, win.closeBtn)
    -- the maximize button flips its glyph
    if win.maxBtn.Paint then
        local mb = win.maxBtn
        local paint = mb.Paint
        mb.Paint = function(self)
            self.glyph = win.maximized and G_RESTORE or G_MAX
            paint(self)
        end
    end

    -- frame lines
    win.fl, win.fr, win.fb = {}, {}, {}
    for i = 1, 4 do
        win.fl[i] = Tex(f, "BORDER", 0)
        win.fr[i] = Tex(f, "BORDER", 0)
        win.fb[i] = Tex(f, "BORDER", 1)
    end

    -- client area
    local c = CreateFrame("Frame", nil, f)
    win.content = c
    c.win = win
    c.bg = Tex(c, "BACKGROUND", -8, C.face)
    c.bg:SetAllPoints(c)
    if c.SetClipsChildren and def.clip ~= false then c:SetClipsChildren(true) end

    -- resize grips (above the client)
    win.grips = {}
    for _, key in ipairs({ "T", "B", "L", "R", "TL", "TR", "BL", "BR" }) do
        win.grips[key] = MakeGrip(win, key)
    end

    byId[id] = win
    if ns.layout then win:Layout() end
    return win
end

function WM:GetWindow(id) return byId[id] end
function WM:GetFocus() return focusWin end
function WM:GetZOrder() return zorder end

-- open windows for the taskbar, in opening order
function WM:TaskList()
    local t = {}
    for _, w in ipairs(openOrder) do
        if w.open and w.taskbar then t[#t + 1] = w end
    end
    return t
end

-- activate the topmost visible window (or nothing = the game / desktop)
function WM:FocusTop()
    for i = #zorder, 1, -1 do
        local w = zorder[i]
        if w.open and not w.minimized then
            w:Focus()
            return w
        end
    end
    focusWin = nil
    if ns.Fire then ns.Fire("SHELL_FOCUS", nil) end
    TaskbarRefresh()
end

-- the game (or the desktop) takes focus: every window turns inactive
function WM:FocusGame()
    if focusWin then focusWin:Blur() end
end

-- the taskbar's "Cascade Windows" / "Tile Windows Horizontally|Vertically"
local function Arrangeable()
    local t = {}
    for _, w in ipairs(zorder) do
        if w.open and not w.minimized and w.taskbar then t[#t + 1] = w end
    end
    return t
end

function WM:CascadeWindows()
    for i, w in ipairs(Arrangeable()) do
        w.maximized = false
        w.x, w.y = 8 + (i - 1) * 26, 8 + (i - 1) * 26
        w:Layout(); w:NotifyResize(); w:Save()
    end
end

function WM:TileWindows(vertical)
    local list = Arrangeable()
    local n = #list
    if n == 0 then return end
    local dw, dh = DeskSize()
    for i, w in ipairs(list) do
        w.maximized = false
        if vertical then
            w.x, w.y = floor((i - 1) * dw / n), 0
            if w.resizable then w.w, w.h = floor(dw / n), floor(dh) end
        else
            w.x, w.y = 0, floor((i - 1) * dh / n)
            if w.resizable then w.w, w.h = floor(dw), floor(dh / n) end
        end
        w:Layout(); w:NotifyResize(); w:Save()
    end
end

function WM:MinimizeAll()
    for _, w in ipairs(openOrder) do
        if w.open and not w.minimized and w.minimizable then w:Minimize() end
    end
end

---------------------------------------------------------------------------------------------------
-- minimize / restore "zoom" (the XP caption rectangle flying to / from the task button)
---------------------------------------------------------------------------------------------------
local zoom
function WM:PlayMinimizeFx(win, toBar)
    if not ns.root or not win.frame then return end
    local T = ns.Taskbar
    local btn = T and T.GetTaskButton and T:GetTaskButton(win)
    if not btn or not btn:IsVisible() then return end
    local fl, ft, fw = win.frame:GetLeft(), win.frame:GetTop(), win.frame:GetWidth()
    local bl, bt, bw = btn:GetLeft(), btn:GetTop(), btn:GetWidth()
    if not (fl and ft and bl and bt) then return end
    local rs = ns.root:GetEffectiveScale() or 1
    local fs, bs = win.frame:GetEffectiveScale() / rs, btn:GetEffectiveScale() / rs
    fl, ft, fw = fl * fs, ft * fs, fw * fs
    bl, bt, bw = bl * bs, bt * bs, bw * bs
    if not zoom then
        zoom = CreateFrame("Frame", nil, ns.root)
        zoom:SetFrameStrata("TOOLTIP")
        zoom:SetFrameLevel(LV_WIN_TOP + 90)
        zoom.cap = AtlasTex(zoom, "ARTWORK")
        TC(zoom.cap, 18, 0, 4, TITLE_H)
        zoom.cap:SetAllPoints(zoom)
        zoom:Hide()
    end
    local a = { l = fl, t = ft, w = fw, h = TITLE_H * k }
    local b = { l = bl, t = bt, w = bw, h = btn:GetHeight() * bs }
    if not toBar then a, b = b, a end
    local t0, dur = Now(), 0.22
    zoom:SetAlpha(0.85)
    zoom:Show()
    zoom:SetScript("OnUpdate", function(self)
        local p = (Now() - t0) / dur
        if p >= 1 then self:Hide(); self:SetScript("OnUpdate", nil) return end
        p = p * p * (3 - 2 * p)
        local l = a.l + (b.l - a.l) * p
        local tp = a.t + (b.t - a.t) * p
        self:ClearAllPoints()
        self:SetPoint("TOPLEFT", ns.root, "BOTTOMLEFT", l, tp)
        self:SetSize(max(1, a.w + (b.w - a.w) * p), max(1, a.h + (b.h - a.h) * p))
    end)
end

---------------------------------------------------------------------------------------------------
-- apps
---------------------------------------------------------------------------------------------------
local apps, appList = {}, {}
WM.apps = apps

local function NormId(id)
    if type(id) ~= "string" then return nil end
    id = id:lower():gsub("^%s+", ""):gsub("%s+$", ""):gsub("%.exe$", "")
    return id
end
WM.NormId = NormId

function WM:RegisterApp(def)
    if type(def) ~= "table" then return end
    local id = NormId(def.id)
    if not id then return end
    local a = apps[id]
    if not a then
        a = {}
        apps[id] = a
        appList[#appList + 1] = a
    end
    for key, v in pairs(def) do a[key] = v end
    a.id = id
    a.name = a.name or id
    if ns.Fire then ns.Fire("SHELL_APPS", id) end
    return a
end

function WM:GetApp(id) return apps[NormId(id) or ""] end

-- registered apps sorted by order, then name; filter(app) optional
function WM:GetApps(filter)
    local t = {}
    for _, a in ipairs(appList) do
        if not filter or filter(a) then t[#t + 1] = a end
    end
    sort(t, function(x, y)
        local ox, oy = x.order or 100, y.order or 100
        if ox ~= oy then return ox < oy end
        return tostring(x.name) < tostring(y.name)
    end)
    return t
end

function WM:IsAppAvailable(id)
    local a = apps[NormId(id) or ""]
    return a and type(a.launch) == "function" or false
end

function WM:Launch(id, arg)
    local a = apps[NormId(id) or ""]
    if not a or type(a.launch) ~= "function" then return false end
    local ok, err = pcall(a.launch, arg)
    if not ok then report(err) return false end
    if ns.Fire then ns.Fire("SHELL_LAUNCH", a.id, arg) end
    return true
end

---------------------------------------------------------------------------------------------------
-- the game "window": minimized = the XP desktop is visible
---------------------------------------------------------------------------------------------------
WM.desktopShown = false

function WM:ShowDesktop(on)
    if on == nil then on = not self.desktopShown end
    on = on and true or false
    if on == self.desktopShown then return end
    self.desktopShown = on
    self:CloseMenus()
    if not on then self:FocusGame() end
    if ns.Fire then ns.Fire("SHELL_DESKTOP", on) end
    TaskbarRefresh()
end

function WM:IsDesktopShown() return self.desktopShown end

-- the game counts as the active window when no WM window is focused and it isn't minimized
function WM:IsGameFocused() return (not focusWin) and not self.desktopShown end

---------------------------------------------------------------------------------------------------
-- XP widgets
---------------------------------------------------------------------------------------------------
-- push button: 5 states in the atlas row y=128 (normal, hover, pressed, default/focused, disabled)
function WM:Button(parent, text, w, h, onClick)
    local b = CreateFrame("Button", nil, parent)
    b.wXP, b.hXP = w or 75, h or 23
    b.onClick = onClick
    b.parts = NineCreate(b, "BACKGROUND", 0)
    b.label = NewText(b, "OVERLAY", 11)
    b.label:SetJustifyH("CENTER")
    b.label:SetPoint("CENTER", b, "CENTER", 0, 0)
    b.label:SetText(text or "")
    b:RegisterForClicks("LeftButtonUp")
    b.enabledXP = true
    function b:Paint()
        local s
        if not self.enabledXP then s = 4
        elseif self.down and self.over then s = 2
        elseif self.over then s = 1
        elseif self.isDefault then s = 3
        else s = 0 end
        NineSet(self.parts, self, s * 24, 128, 24, 23, 4, nil)
        local c = self.enabledXP and C.black or C.disText
        self.label:SetTextColor(c[1], c[2], c[3], 1)
        if s == 2 then
            self.label:SetPoint("CENTER", self, "CENTER", k, -k)
        else
            self.label:SetPoint("CENTER", self, "CENTER", 0, 0)
        end
    end
    b.SetText = function(self, t) self.label:SetText(t or "") end
    b.GetText = function(self) return self.label:GetText() end
    b.SetEnabled = function(self, on)
        self.enabledXP = on and true or false
        self:Paint()
    end
    b.Enable = function(self) self:SetEnabled(true) end
    b.Disable = function(self) self:SetEnabled(false) end
    b.IsEnabled = function(self) return self.enabledXP end
    b.SetDefault = function(self, on) self.isDefault = on and true or false; self:Paint() end
    b.SetSizeXP = function(self, ww, hh) self.wXP, self.hXP = ww or self.wXP, hh or self.hXP; self:SetSize(self.wXP * k, self.hXP * k) end
    b:SetScript("OnEnter", function(self) self.over = true; self:Paint() end)
    b:SetScript("OnLeave", function(self) self.over = false; self:Paint() end)
    b:SetScript("OnMouseDown", function(self, btn) if btn == "LeftButton" then self.down = true; self:Paint() end end)
    b:SetScript("OnMouseUp", function(self) self.down = false; self:Paint() end)
    b:SetScript("OnClick", function(self, btn)
        if not self.enabledXP then return end
        if self.onClick then safecall(self.onClick, self, btn) end
    end)
    OnRelayout(b, function(self, kk)
        self:SetSize(self.wXP * kk, self.hXP * kk)
        NineSet(self.parts, self, 0, 128, 24, 23, 4, 4 * kk)
        self:Paint()
    end)
    return b
end

-- edit box: white, 1 px #7F9DB9 border, Tahoma 11
local editFocus
function WM:EditBox(parent, w, h, multiLine)
    local e = CreateFrame("EditBox", nil, parent)
    e.wXP, e.hXP = w or 120, h or 20
    e:SetAutoFocus(false)
    if e.SetMultiLine then e:SetMultiLine(multiLine and true or false) end
    e:EnableMouse(true)
    WM:SetFont(e, 11)
    e:SetTextColor(0, 0, 0, 1)
    if e.SetShadowOffset then e:SetShadowOffset(0, 0) end
    if e.SetHighlightColor then pcall(e.SetHighlightColor, e, 0x31 / 255, 0x6a / 255, 0xc5 / 255) end
    e.bg = Tex(e, "BACKGROUND", 0, C.white)
    e.bg:SetAllPoints(e)
    e.edges = Edges(e, "BORDER", 0, C.editLine)
    e:SetScript("OnEscapePressed", function(self) self:ClearFocus() end)
    if not multiLine then
        e:SetScript("OnEnterPressed", function(self)
            if self.onEnter then safecall(self.onEnter, self) else self:ClearFocus() end
        end)
    end
    e:HookScript("OnEditFocusGained", function(self) editFocus = self end)
    e:HookScript("OnEditFocusLost", function(self) if editFocus == self then editFocus = nil end end)
    e.SetSizeXP = function(self, ww, hh) self.wXP, self.hXP = ww or self.wXP, hh or self.hXP; self:SetSize(self.wXP * k, self.hXP * k) end
    e.SetBorderShown = function(self, on) for _, t in ipairs(self.edges) do t:SetShown(on) end end
    OnRelayout(e, function(self, kk)
        self:SetSize(self.wXP * kk, self.hXP * kk)
        EdgesLayout(self.edges, self, max(kk, (ns.layout and ns.layout.px) or kk * 0.5))
        self:SetTextInsets(3 * kk, 3 * kk, 2 * kk, 2 * kk)
    end)
    return e
end

function WM:GetEditFocus() return editFocus end

-- check box: 13x13 XP box + Tahoma label; onToggle(checked, box)
function WM:CheckBox(parent, text, onToggle, radio)
    local b = CreateFrame("Button", nil, parent)
    b.box = AtlasTex(b, "ARTWORK", 0)
    b.mark = AtlasTex(b, "ARTWORK", 1)
    b.label = NewText(b, "OVERLAY", 11)
    b.label:SetText(text or "")
    b.radio = radio
    b.checked = false
    b.enabledXP = true
    b:RegisterForClicks("LeftButtonUp")
    function b:Paint()
        local s
        if not self.enabledXP then s = 3
        elseif self.down and self.over then s = 2
        elseif self.over then s = 1
        else s = 0 end
        if self.radio then
            TC(self.box, 96 + s * 16, 152, 13, 13)
            TC(self.mark, self.enabledXP and 160 or 168, 152, 5, 5)
        else
            TC(self.box, s * 16, 152, 13, 13)
            TC(self.mark, self.enabledXP and 64 or 80, 152, 11, 11)
        end
        self.mark:SetShown(self.checked)
        local c = self.enabledXP and C.black or C.disText
        self.label:SetTextColor(c[1], c[2], c[3], 1)
    end
    b.SetChecked = function(self, v) self.checked = v and true or false; self:Paint() end
    b.GetChecked = function(self) return self.checked end
    b.SetText = function(self, t) self.label:SetText(t or ""); relayout[self](self, k) end
    b.SetEnabled = function(self, on) self.enabledXP = on and true or false; self:Paint() end
    b:SetScript("OnEnter", function(self) self.over = true; self:Paint() end)
    b:SetScript("OnLeave", function(self) self.over = false; self:Paint() end)
    b:SetScript("OnMouseDown", function(self) self.down = true; self:Paint() end)
    b:SetScript("OnMouseUp", function(self) self.down = false; self:Paint() end)
    b:SetScript("OnClick", function(self)
        if not self.enabledXP then return end
        if self.radio then self.checked = true else self.checked = not self.checked end
        self:Paint()
        if onToggle then safecall(onToggle, self.checked, self) end
    end)
    OnRelayout(b, function(self, kk)
        self.box:ClearAllPoints()
        self.box:SetPoint("LEFT", self, "LEFT", 0, 0)
        self.box:SetSize(13 * kk, 13 * kk)
        self.mark:ClearAllPoints()
        if self.radio then
            self.mark:SetSize(5 * kk, 5 * kk)
            self.mark:SetPoint("CENTER", self.box, "CENTER", 0, 0)
        else
            self.mark:SetSize(11 * kk, 11 * kk)
            self.mark:SetPoint("CENTER", self.box, "CENTER", 0, 0)
        end
        self.label:ClearAllPoints()
        self.label:SetPoint("LEFT", self.box, "RIGHT", 5 * kk, 0)
        local tw = self.label:GetStringWidth() or 0
        self:SetSize(13 * kk + 5 * kk + tw + 2 * kk, 15 * kk)
        self:Paint()
    end)
    return b
end

function WM:RadioButton(parent, text, onToggle) return self:CheckBox(parent, text, onToggle, true) end

-- track bar: horizontal (thumb points down) or vertical; value min..max (default 0..1)
function WM:Slider(parent, vertical, len, onChange)
    local s = CreateFrame("Frame", nil, parent)
    s.vertical = vertical and true or false
    s.len = len or 100
    s.minV, s.maxV, s.step = 0, 1, nil
    s.value = 0
    s.enabledXP = true
    s:EnableMouse(true)
    -- channel: sunken 4 px groove
    s.ch = CreateFrame("Frame", nil, s)
    s.chBg = Tex(s.ch, "BACKGROUND", 0, C.white)
    s.chBg:SetAllPoints(s.ch)
    s.chEdges = Edges(s.ch, "BORDER", 0, C.trackDark)
    s.thumb = CreateFrame("Button", nil, s)
    s.thumb.tex = AtlasTex(s.thumb, "ARTWORK")
    s.thumb.tex:SetAllPoints(s.thumb)
    local function Paint()
        local hx = (s.thumb.over or s.dragging) and 240 or 228
        if s.vertical then
            -- rotate the down-pointing thumb to point right
            local l, r, t, b = hx / AW, (hx + 11) / AW, 176 / AW, 197 / AW
            s.thumb.tex:SetTexCoord(l, b, r, b, l, t, r, t)
        else
            TC(s.thumb.tex, hx, 176, 11, 21)
        end
        s.thumb.tex:SetDesaturated(not s.enabledXP)
    end
    local function Place()
        local span = (s.len - 11) * k
        local p = (s.maxV > s.minV) and (s.value - s.minV) / (s.maxV - s.minV) or 0
        s.thumb:ClearAllPoints()
        if s.vertical then
            s.thumb:SetPoint("TOP", s, "TOP", 0, -(1 - p) * span)
        else
            s.thumb:SetPoint("LEFT", s, "LEFT", p * span, 0)
        end
    end
    local function SetFromCursor()
        local cx, cy = CursorXY()
        local p
        if s.vertical then
            local top = s:GetTop() or 0
            p = 1 - ((top - cy) - 5.5 * k) / ((s.len - 11) * k)
        else
            local left = s:GetLeft() or 0
            p = ((cx - left) - 5.5 * k) / ((s.len - 11) * k)
        end
        p = min(max(p, 0), 1)
        s:SetValue(s.minV + p * (s.maxV - s.minV), true)
    end
    function s:SetValue(v, user)
        v = tonumber(v) or self.minV
        if self.step and self.step > 0 then v = self.minV + floor((v - self.minV) / self.step + 0.5) * self.step end
        v = min(max(v, self.minV), self.maxV)
        local changed = v ~= self.value
        self.value = v
        Place()
        if changed and onChange then safecall(onChange, v, user and true or false, self) end
    end
    function s:GetValue() return self.value end
    function s:SetMinMaxValues(a, b) self.minV, self.maxV = a or 0, b or 1; self:SetValue(self.value) end
    function s:SetValueStep(st) self.step = st end
    function s:SetEnabled(on) self.enabledXP = on and true or false; self.thumb:EnableMouse(self.enabledXP); Paint() end
    s.thumb:SetScript("OnEnter", function(self) self.over = true; Paint() end)
    s.thumb:SetScript("OnLeave", function(self) self.over = false; Paint() end)
    s.thumb:SetScript("OnMouseDown", function()
        if not s.enabledXP then return end
        s.dragging = true
        Paint()
        s:SetScript("OnUpdate", function()
            if IsMouseButtonDown and not IsMouseButtonDown("LeftButton") then
                s.dragging = false; s:SetScript("OnUpdate", nil); Paint() return
            end
            SetFromCursor()
        end)
    end)
    s.thumb:SetScript("OnMouseUp", function() s.dragging = false; s:SetScript("OnUpdate", nil); Paint() end)
    s:SetScript("OnMouseDown", function() if s.enabledXP then SetFromCursor() end end)
    OnRelayout(s, function(self, kk)
        local one = max(kk, (ns.layout and ns.layout.px) or kk * 0.5)
        if self.vertical then
            self:SetSize(22 * kk, self.len * kk)
            self.ch:ClearAllPoints()
            self.ch:SetPoint("TOP", self, "TOP", 0, -5 * kk)
            self.ch:SetPoint("BOTTOM", self, "BOTTOM", 0, 5 * kk)
            self.ch:SetWidth(4 * kk)
            self.thumb:SetSize(21 * kk, 11 * kk)
        else
            self:SetSize(self.len * kk, 22 * kk)
            self.ch:ClearAllPoints()
            self.ch:SetPoint("LEFT", self, "LEFT", 5 * kk, 0)
            self.ch:SetPoint("RIGHT", self, "RIGHT", -5 * kk, 0)
            self.ch:SetHeight(4 * kk)
            self.thumb:SetSize(11 * kk, 21 * kk)
        end
        EdgesLayout(self.chEdges, self.ch, one)
        -- sunken: dark top/left, white bottom/right
        SetColor(self.chEdges[2], C.white); SetColor(self.chEdges[4], C.white)
        SetColor(self.chBg, hex("f0efe7"))
        Paint(); Place()
    end)
    return s
end

---------------------------------------------------------------------------------------------------
-- scroll area: returns scroll (container frame), child (scroll child; set its height)
---------------------------------------------------------------------------------------------------
function WM:ScrollArea(parent, opts)
    opts = opts or {}
    local box = CreateFrame("Frame", nil, parent)
    local sf = CreateFrame("ScrollFrame", nil, box)
    local child = CreateFrame("Frame", nil, sf)
    child:SetSize(1, 1)
    sf:SetScrollChild(child)
    box.scrollFrame, box.child = sf, child
    box.autoHide = opts.autoHide
    box.lineXP = opts.line or 16

    local bar = CreateFrame("Frame", nil, box)
    box.bar = bar
    bar.track = AtlasTex(bar, "BACKGROUND", 0)
    TC(bar.track, 144, 177, 17, 6)
    bar.track:SetAllPoints(bar)

    local function Arrow(dir)
        local a = CreateFrame("Button", nil, bar)
        a.tex = AtlasTex(a, "ARTWORK")
        a.tex:SetAllPoints(a)
        a.dir = dir
        function a:Paint()
            local s = (not box.canScroll) and 0 or ((self.down and self.over) and 2 or (self.over and 1 or 0))
            TC(self.tex, dir * 20, 176 + s * 20, 17, 17)
            self.tex:SetDesaturated(not box.canScroll)
            self.tex:SetAlpha(box.canScroll and 1 or 0.75)
        end
        a:SetScript("OnEnter", function(self) self.over = true; self:Paint() end)
        a:SetScript("OnLeave", function(self) self.over = false; self:Paint() end)
        a:SetScript("OnMouseDown", function(self)
            self.down = true; self:Paint()
            box:Scroll((dir == 0 and -1 or 1) * box.lineXP * k)
            local t0 = Now()
            self:SetScript("OnUpdate", function(me)
                if Now() - t0 > 0.35 then box:Scroll((dir == 0 and -1 or 1) * box.lineXP * k * 0.5) end
            end)
        end)
        a:SetScript("OnMouseUp", function(self) self.down = false; self:SetScript("OnUpdate", nil); self:Paint() end)
        a:SetScript("OnHide", function(self) self.down = false; self:SetScript("OnUpdate", nil) end)
        return a
    end
    bar.up, bar.down = Arrow(0), Arrow(1)

    local th = CreateFrame("Button", nil, bar)
    bar.thumb = th
    th.parts = NineCreate(th, "ARTWORK", 0)
    th.grip = AtlasTex(th, "OVERLAY")
    TC(th.grip, 132, 176, 7, 8)
    function th:Paint()
        local hx = (self.over or self.drag) and 100 or 80
        NineSet(self.parts, self, hx, 176, 17, 24, 3, nil)
    end
    th:SetScript("OnEnter", function(self) self.over = true; self:Paint() end)
    th:SetScript("OnLeave", function(self) self.over = false; self:Paint() end)
    th:SetScript("OnMouseDown", function(self)
        local _, cy = CursorXY()
        self.drag = { cy = cy, v = sf:GetVerticalScroll() }
        self:Paint()
        self:SetScript("OnUpdate", function(me)
            if IsMouseButtonDown and not IsMouseButtonDown("LeftButton") then
                me.drag = nil; me:SetScript("OnUpdate", nil); me:Paint() return
            end
            local _, y = CursorXY()
            local range = sf:GetVerticalScrollRange() or 0
            local trackLen = (bar:GetHeight() or 0) - 2 * 17 * k - (me:GetHeight() or 0)
            if trackLen > 0 and range > 0 then
                box:SetScroll(me.drag.v + (me.drag.cy - y) / trackLen * range)
            end
        end)
    end)
    th:SetScript("OnMouseUp", function(self) self.drag = nil; self:SetScript("OnUpdate", nil); self:Paint() end)

    -- click on the track pages
    bar:EnableMouse(true)
    bar:SetScript("OnMouseDown", function(self)
        local _, cy = CursorXY()
        local tt = th:GetTop() or 0
        local page = (sf:GetHeight() or 0) * 0.9
        box:Scroll(cy > tt and -page or page)
    end)

    function box:SetScroll(v)
        local range = sf:GetVerticalScrollRange() or 0
        v = min(max(v or 0, 0), max(0, range))
        sf:SetVerticalScroll(v)
        self:UpdateBar()
    end
    function box:GetScroll() return sf:GetVerticalScroll() or 0 end
    function box:Scroll(d) self:SetScroll((sf:GetVerticalScroll() or 0) + d) end
    function box:ScrollToTop() self:SetScroll(0) end
    function box:ScrollToBottom() self:SetScroll(sf:GetVerticalScrollRange() or 0) end
    function box:IsAtBottom()
        local r = sf:GetVerticalScrollRange() or 0
        return (sf:GetVerticalScroll() or 0) >= r - 1
    end
    function box:UpdateBar()
        local sw = sf:GetWidth()
        if sw and sw > 0 and abs((child:GetWidth() or 0) - sw) > 0.01 then child:SetWidth(sw) end
        local range = sf:GetVerticalScrollRange() or 0
        local viewH = sf:GetHeight() or 0
        self.canScroll = range > 0.5
        local showBar = self.canScroll or not self.autoHide
        bar:SetShown(showBar)
        if self.anchoredBar ~= showBar or self.anchoredK ~= k then
            self.anchoredBar, self.anchoredK = showBar, k
            sf:ClearAllPoints()
            sf:SetPoint("TOPLEFT", self, "TOPLEFT", 0, 0)
            sf:SetPoint("BOTTOMRIGHT", self, "BOTTOMRIGHT", showBar and -17 * k or 0, 0)
        end
        bar.up:Paint(); bar.down:Paint()
        if not self.canScroll then th:Hide() return end
        local trackLen = (bar:GetHeight() or 0) - 2 * 17 * k
        local total = viewH + range
        local tl = max(8 * k, trackLen * viewH / max(total, 1))
        if trackLen < tl + 2 * k then th:Hide() return end
        th:Show()
        th:SetSize(17 * k, tl)
        local p = (sf:GetVerticalScroll() or 0) / range
        th:ClearAllPoints()
        th:SetPoint("TOP", bar, "TOP", 0, -(17 * k + p * (trackLen - tl)))
        th.grip:SetShown(tl > 14 * k)
        th:Paint()
    end

    sf:EnableMouseWheel(true)
    sf:SetScript("OnMouseWheel", function(_, delta) box:Scroll(-delta * box.lineXP * 3 * k) end)
    sf:SetScript("OnScrollRangeChanged", function() box:UpdateBar() end)
    sf:SetScript("OnSizeChanged", function(self, w)
        child:SetWidth(max(1, w or self:GetWidth() or 1))
        box:UpdateBar()
    end)
    box:SetScript("OnSizeChanged", function() box:UpdateBar() end)
    OnRelayout(box, function(self, kk)
        bar:ClearAllPoints()
        bar:SetPoint("TOPRIGHT", self, "TOPRIGHT", 0, 0)
        bar:SetPoint("BOTTOMRIGHT", self, "BOTTOMRIGHT", 0, 0)
        bar:SetWidth(17 * kk)
        bar.up:SetSize(17 * kk, 17 * kk)
        bar.up:ClearAllPoints(); bar.up:SetPoint("TOP", bar, "TOP", 0, 0)
        bar.down:SetSize(17 * kk, 17 * kk)
        bar.down:ClearAllPoints(); bar.down:SetPoint("BOTTOM", bar, "BOTTOM", 0, 0)
        NineSet(th.parts, th, 80, 176, 17, 24, 3, 3 * kk)
        th.grip:SetSize(7 * kk, 8 * kk)
        th.grip:ClearAllPoints(); th.grip:SetPoint("CENTER", th, "CENTER", 0, 0)
        self:UpdateBar()
    end)
    return box, child
end

---------------------------------------------------------------------------------------------------
-- popup menus (XP flat menus: white, 1 px #ACA899 border, #316AC5 highlight, soft drop shadow)
---------------------------------------------------------------------------------------------------
local ITEM_H, SEP_H, MENU_PAD = 17, 9, 2
local menuHolder, menuPool, openMenus = nil, {}, {}
local menuOwner          -- frame whose clicks toggle the open menu (anchor / menubar)

local function EnsureHolder()
    if menuHolder then return menuHolder end
    if not ns.root then return nil end
    -- named so Esc closes it (UISpecialFrames) without the shell ever taking keyboard input
    menuHolder = CreateFrame("Frame", "RetroCRT_ShellMenu", ns.root)
    menuHolder:SetFrameStrata("TOOLTIP")
    menuHolder:SetFrameLevel(LV_MENU)
    menuHolder:SetSize(1, 1)
    menuHolder:SetPoint("TOPLEFT", ns.root, "TOPLEFT", 0, 0)
    menuHolder:Hide()
    menuHolder:SetScript("OnHide", function() WM:CloseMenus() end)
    if type(UISpecialFrames) == "table" then tinsert(UISpecialFrames, "RetroCRT_ShellMenu") end
    return menuHolder
end

local function MenuItemNorm(it)
    if it == "-" or it == "" then return { sep = true } end
    if type(it) ~= "table" then return { text = tostring(it), disabled = true } end
    local t = {}
    t.text = it.text or it[1] or ""
    local a2 = it[2]
    if type(a2) == "function" then t.func = a2 elseif type(a2) == "table" then t.sub = a2 end
    t.func = it.func or t.func
    t.sub = it.sub or t.sub
    t.disabled, t.checked, t.radio, t.bold, t.icon = it.disabled, it.checked, it.radio, it.bold, it.icon
    t.shortcut = it.shortcut
    if type(t.disabled) == "function" then t.disabled = safecall(t.disabled) end
    if type(t.checked) == "function" then t.checked = safecall(t.checked) end
    return t
end

local function GetMenuFrame(depth)
    local m = menuPool[depth]
    if m then return m end
    m = CreateFrame("Frame", nil, EnsureHolder())
    m:SetFrameStrata("TOOLTIP")
    m:SetFrameLevel(LV_MENU + depth * 5)
    m:EnableMouse(true)
    m.depth = depth
    m.bg = Tex(m, "BACKGROUND", 0, C.white)
    m.bg:SetAllPoints(m)
    m.edges = Edges(m, "BORDER", 0, C.menuLine)
    m.sh1 = Tex(m, "BACKGROUND", -2, { 0, 0, 0, 0.18 })
    m.sh2 = Tex(m, "BACKGROUND", -1, { 0, 0, 0, 0.18 })
    m.sh3 = Tex(m, "BACKGROUND", -2, { 0, 0, 0, 0.10 })
    m.sh4 = Tex(m, "BACKGROUND", -1, { 0, 0, 0, 0.10 })
    m.rows = {}
    m:Hide()
    menuPool[depth] = m
    return m
end

local function GetRow(m, i)
    local r = m.rows[i]
    if r then return r end
    r = CreateFrame("Button", nil, m)
    r:RegisterForClicks("LeftButtonUp", "RightButtonUp")
    r.hl = Tex(r, "BACKGROUND", 1, C.menuHot)
    r.hl:SetAllPoints(r)
    r.sep = Tex(r, "ARTWORK", 0, C.menuLine)
    r.icon = r:CreateTexture(nil, "ARTWORK")
    r.check = AtlasTex(r, "ARTWORK", 1)
    r.arrow = AtlasTex(r, "ARTWORK", 1)
    r.text = NewText(r, "OVERLAY", 11)
    r.key = NewText(r, "OVERLAY", 11)
    r.key:SetJustifyH("LEFT")
    m.rows[i] = r
    return r
end

local function PaintRow(r)
    local it = r.item
    if not it or it.sep then return end
    local hot = r.hot and not it.disabled
    r.hl:SetShown(r.hot and not it.sep)
    if r.hot and it.disabled then r.hl:SetShown(false) end
    local c = it.disabled and C.grayText or (hot and C.white or C.black)
    r.text:SetTextColor(c[1], c[2], c[3], 1)
    r.key:SetTextColor(c[1], c[2], c[3], 1)
    -- glyphs: black / white variants
    local wv = hot and 8 or 0
    TC(r.arrow, 176 + wv, 200, 8, 8)
    if it.radio then TC(r.check, 208 + wv, 200, 8, 8) else TC(r.check, 192 + wv, 200, 8, 8) end
    r.arrow:SetVertexColor(1, 1, 1, it.disabled and 0.45 or 1)
    r.check:SetVertexColor(1, 1, 1, it.disabled and 0.45 or 1)
end

local OpenMenuAt

local function CloseFrom(depth)
    for d = #openMenus, depth, -1 do
        local m = openMenus[d]
        if m then
            m:Hide()
            for _, r in ipairs(m.rows) do r.hot = false end
        end
        openMenus[d] = nil
    end
end

local function RowEnter(r)
    local m = r:GetParent()
    for _, o in ipairs(m.rows) do
        if o ~= r and o.hot then o.hot = false; PaintRow(o) end
    end
    r.hot = true
    PaintRow(r)
    CloseFrom(m.depth + 1)
    local it = r.item
    if it and it.sub and not it.disabled then
        OpenMenuAt(it.sub, m.depth + 1, r)
    end
end

local function RowClick(r)
    local it = r.item
    if not it or it.sep or it.disabled then return end
    if it.sub then RowEnter(r) return end
    WM:CloseMenus()
    if it.func then safecall(it.func, it) end
end

-- items: list of "-" | { text, fn|subItems, disabled=, checked=, radio=, bold=, icon={file,l,r,t,b}, shortcut= }
OpenMenuAt = function(items, depth, anchor, x, y)
    if not EnsureHolder() then return end
    local m = GetMenuFrame(depth)
    openMenus[depth] = m
    menuHolder:Show()
    local kk = k
    local one = max(kk, (ns.layout and ns.layout.px) or kk * 0.5)
    -- measure
    local norm = {}
    for i, it in ipairs(items) do norm[i] = MenuItemNorm(it) end
    local textW, keyW, hasIcon = 0, 0, false
    local probe = GetRow(m, 1)
    for _, it in ipairs(norm) do
        if not it.sep then
            WM:SetFont(probe.text, 11, it.bold and "bold" or nil)
            probe.text:SetText(it.text)
            textW = max(textW, probe.text:GetStringWidth() or 0)
            if it.shortcut then
                probe.key:SetText(it.shortcut)
                keyW = max(keyW, probe.key:GetStringWidth() or 0)
            end
            if it.icon then hasIcon = true end
        end
    end
    local leftXP = hasIcon and 26 or 20
    local w = MENU_PAD * 2 * kk + leftXP * kk + textW + (keyW > 0 and (keyW + 24 * kk) or 0) + 26 * kk
    w = max(w, 100 * kk)
    local yy = MENU_PAD * kk + one
    for i, it in ipairs(norm) do
        local r = GetRow(m, i)
        r.item = it
        r.hot = false
        local h = (it.sep and SEP_H or ITEM_H) * kk
        r:ClearAllPoints()
        r:SetPoint("TOPLEFT", m, "TOPLEFT", MENU_PAD * kk + one, -yy)
        r:SetPoint("TOPRIGHT", m, "TOPRIGHT", -(MENU_PAD * kk + one), -yy)
        r:SetHeight(h)
        r:Show()
        r.sep:SetShown(it.sep and true or false)
        r.text:SetShown(not it.sep)
        r.key:SetShown((not it.sep) and it.shortcut and true or false)
        r.icon:SetShown((not it.sep) and it.icon and true or false)
        r.check:SetShown((not it.sep) and it.checked and true or false)
        r.arrow:SetShown((not it.sep) and it.sub and true or false)
        if it.sep then
            r.hl:Hide()
            r.sep:ClearAllPoints()
            r.sep:SetPoint("LEFT", r, "LEFT", 1 * kk, 0)
            r.sep:SetPoint("RIGHT", r, "RIGHT", -1 * kk, 0)
            r.sep:SetHeight(one)
            r:EnableMouse(false)
        else
            r:EnableMouse(true)
            WM:SetFont(r.text, 11, it.bold and "bold" or nil)
            r.text:SetText(it.text)
            r.text:ClearAllPoints()
            r.text:SetPoint("LEFT", r, "LEFT", leftXP * kk, 0)
            if it.shortcut then
                r.key:SetText(it.shortcut)
                r.key:ClearAllPoints()
                r.key:SetPoint("LEFT", r, "LEFT", leftXP * kk + textW + 24 * kk, 0)
            end
            if it.icon then
                SetIconTex(r.icon, it.icon)
                r.icon:SetSize(16 * kk, 16 * kk)
                r.icon:ClearAllPoints()
                r.icon:SetPoint("LEFT", r, "LEFT", 3 * kk, 0)
            end
            r.check:SetSize(8 * kk, 8 * kk)
            r.check:ClearAllPoints()
            r.check:SetPoint("LEFT", r, "LEFT", 6 * kk, 0)
            r.arrow:SetSize(8 * kk, 8 * kk)
            r.arrow:ClearAllPoints()
            r.arrow:SetPoint("RIGHT", r, "RIGHT", -4 * kk, 0)
            r:SetScript("OnEnter", RowEnter)
            r:SetScript("OnClick", RowClick)
            PaintRow(r)
        end
        yy = yy + h
    end
    for i = #norm + 1, #m.rows do m.rows[i]:Hide(); m.rows[i].item = nil end
    local h = yy + MENU_PAD * kk + one
    m:SetSize(w, h)
    EdgesLayout(m.edges, m, one)
    -- drop shadow (right / bottom)
    local s1, s2 = 2 * kk, 4 * kk
    m.sh1:ClearAllPoints(); m.sh1:SetPoint("TOPLEFT", m, "TOPRIGHT", 0, -s1); m.sh1:SetPoint("BOTTOMRIGHT", m, "BOTTOMRIGHT", s1, -s1)
    m.sh2:ClearAllPoints(); m.sh2:SetPoint("TOPLEFT", m, "BOTTOMLEFT", s1, 0); m.sh2:SetPoint("BOTTOMRIGHT", m, "BOTTOMRIGHT", 0, -s1)
    m.sh3:ClearAllPoints(); m.sh3:SetPoint("TOPLEFT", m, "TOPRIGHT", s1, -s2); m.sh3:SetPoint("BOTTOMRIGHT", m, "BOTTOMRIGHT", s2, -s2)
    m.sh4:ClearAllPoints(); m.sh4:SetPoint("TOPLEFT", m, "BOTTOMLEFT", s2, -s1); m.sh4:SetPoint("BOTTOMRIGHT", m, "BOTTOMRIGHT", s1, -s2)

    -- placement inside the picture (root coordinates)
    local L = ns.layout
    local sl, sb = (L and L.leftPx or 0) * (L and L.px or 1), (L and L.bottomPx or 0) * (L and L.px or 1)
    local sr, st = sl + (L and L.w or 1024), sb + (L and L.h or 768)
    local px, py
    if x and y then
        px, py = x, y
    elseif anchor and anchor.GetLeft and anchor:GetLeft() then
        local as = (anchor:GetEffectiveScale() or 1) / (ns.root:GetEffectiveScale() or 1)
        if depth > 1 then
            px, py = anchor:GetRight() * as - 2 * kk, anchor:GetTop() * as + (MENU_PAD * kk + one)
            if px + w > sr then px = (anchor:GetParent():GetLeft() or 0) * as - w + 2 * kk end
        else
            px, py = anchor:GetLeft() * as, anchor:GetBottom() * as
            if py - h < sb + ((L and L.taskbarPx or 0) * (L and L.px or 1)) and anchor:GetTop() then
                py = anchor:GetTop() * as + h        -- open upwards (e.g. from the taskbar)
            end
        end
    else
        px, py = CursorXY()
    end
    if px + w > sr then px = sr - w end
    if px < sl then px = sl end
    if py - h < sb then py = py + h end
    if py - h < sb then py = sb + h end
    if py > st then py = st end
    m:ClearAllPoints()
    m:SetPoint("TOPLEFT", ns.root, "BOTTOMLEFT", px, py)
    m:Show()
    return m
end

-- anchor: a frame (menu opens below it, or above when there is no room) or nil (at the cursor)
function WM:PopupMenu(items, anchor, x, y)
    if type(items) ~= "table" then return end
    self:CloseMenus()
    menuOwner = anchor
    local m = OpenMenuAt(items, 1, anchor, x, y)
    return m
end

function WM:CloseMenus()
    if #openMenus == 0 and not (menuHolder and menuHolder:IsShown()) then return end
    CloseFrom(1)
    menuOwner = nil
    if menuHolder and menuHolder:IsShown() then menuHolder:Hide() end
    for _, bar in pairs(WM.menuBars or {}) do bar.openIdx = nil; if bar.Paint then bar:Paint() end end
end

function WM:IsMenuOpen() return #openMenus > 0 end

local function OverMenus()
    for _, m in pairs(openMenus) do if Over(m) then return true end end
    return false
end
WM.IsOverMenus = OverMenus

---------------------------------------------------------------------------------------------------
-- menu bar (Win32 style: not part of the client area; win.content moves below it)
---------------------------------------------------------------------------------------------------
WM.menuBars = setmetatable({}, { __mode = "k" })

function WM:MenuBar(win, menus)
    if not win or not win.frame then return end
    local bar = win.menuBar or CreateFrame("Frame", nil, win.frame)
    win.menuBar = bar
    WM.menuBars[bar] = bar
    bar.menus = menus or {}
    bar.win = win
    bar:EnableMouse(true)
    if not bar.bg then
        bar.bg = Tex(bar, "BACKGROUND", 0, C.face)
        bar.bg:SetAllPoints(bar)
        bar.line = Tex(bar, "BORDER", 0, C.white)
        bar.items = {}
    end
    for _, it in ipairs(bar.items) do it:Hide() end
    for i, m in ipairs(bar.menus) do
        local it = bar.items[i]
        if not it then
            it = CreateFrame("Button", nil, bar)
            it.hl = Tex(it, "BACKGROUND", 1, C.menuHot)
            it.hl:SetAllPoints(it)
            it.text = NewText(it, "OVERLAY", 11)
            it.text:SetJustifyH("CENTER")
            it.text:SetPoint("CENTER", it, "CENTER", 0, 0)
            it:RegisterForClicks("LeftButtonUp")
            it.idx = i
            it:SetScript("OnMouseDown", function(self)
                if bar.openIdx == self.idx then
                    WM:CloseMenus()
                    return
                end
                bar:OpenIdx(self.idx)
            end)
            it:SetScript("OnEnter", function(self)
                self.over = true
                if bar.openIdx and bar.openIdx ~= self.idx then bar:OpenIdx(self.idx) else bar:Paint() end
            end)
            it:SetScript("OnLeave", function(self) self.over = false; bar:Paint() end)
            bar.items[i] = it
        end
        it.text:SetText(m[1] or m.text or "")
        it:Show()
    end
    function bar:OpenIdx(i)
        local m = self.menus[i]
        if not m then return end
        local item = self.items[i]
        WM:CloseMenus()
        self.openIdx = i
        menuOwner = self
        OpenMenuAt(m[2] or m.items or {}, 1, item)
        self:Paint()
    end
    function bar:Paint()
        for i, it in ipairs(self.items) do
            local hot = (self.openIdx == i)
            it.hl:SetShown(hot)
            local c = hot and C.white or C.black
            it.text:SetTextColor(c[1], c[2], c[3], 1)
        end
    end
    function bar:Relayout()
        local kk = k
        local x = 0
        for i, it in ipairs(self.items) do
            if it:IsShown() then
                local tw = it.text:GetStringWidth() or 0
                it:SetSize(tw + 12 * kk, (MENUBAR_H - 2) * kk)
                it:ClearAllPoints()
                it:SetPoint("LEFT", self, "LEFT", x, 0)
                x = x + tw + 12 * kk
            end
        end
        self.line:ClearAllPoints()
        self.line:SetPoint("BOTTOMLEFT", self, "BOTTOMLEFT", 0, 0)
        self.line:SetPoint("BOTTOMRIGHT", self, "BOTTOMRIGHT", 0, 0)
        self.line:SetHeight(max(kk, (ns.layout and ns.layout.px) or kk * 0.5))
        self:Paint()
    end
    if win.frame:IsShown() then win:Layout(); win:NotifyResize() else win:Layout() end
    return bar
end

---------------------------------------------------------------------------------------------------
-- MessageBox
---------------------------------------------------------------------------------------------------
local MB_ICON = { info = 0, warning = 1, error = 2, question = 3 }
local MB_SOUND = { info = "xp_win_asterisk", warning = "xp_win_exclam", error = "xp_win_critical" }

-- icon: "info"|"warning"|"error"|"question"|nil; buttons: list of labels (default {"OK"});
-- onButton(label, index) - the close box counts as the last button ("Cancel"/"No") or "OK".
local mbPool = {}

local function MsgMeasure(mb)
    local kk = k
    local iconW = mb.hasIcon and (32 + 12) or 0
    WM:SetFont(mb.fs, 11)
    mb.fs:SetWidth(0)
    local maxText = 420
    local tw, lines = 0, 0
    for line in (tostring(mb.text or "") .. "\n"):gmatch("(.-)\n") do
        mb.fs:SetText(line)
        local lw = (mb.fs:GetStringWidth() or 0) / kk
        tw = max(tw, lw)
        lines = lines + max(1, math.ceil(lw / maxText - 0.02))
    end
    mb.fs:SetText(mb.text or "")
    if tw > maxText then tw = maxText end
    local textH = max(lines * 13 + 2, mb.hasIcon and 32 or 14)
    local n = #mb.labels
    local bw = n * 75 + (n - 1) * 6
    local cw = max(iconW + tw + 11 * 2 + 8, bw + 22, 140)
    local ch = 11 + textH + 16 + 23 + 11
    return cw, ch, tw, textH, iconW, bw
end

local function MsgLayout(win)
    local mb = win.mb
    local kk = k
    local c = win.content
    local cw, ch, tw, textH, iconW, bw = MsgMeasure(mb)
    mb.ic:SetSize(32 * kk, 32 * kk)
    mb.ic:ClearAllPoints()
    mb.ic:SetPoint("TOPLEFT", c, "TOPLEFT", 11 * kk, -11 * kk)
    mb.fs:ClearAllPoints()
    mb.fs:SetWidth((tw + 4) * kk)
    local ty = 11
    if mb.hasIcon and textH <= 32 then ty = 11 + (32 - textH) / 2 + 1 end
    mb.fs:SetPoint("TOPLEFT", c, "TOPLEFT", (11 + iconW) * kk, -ty * kk)
    local x0 = (cw - bw) / 2
    for i, b in ipairs(mb.btns) do
        if i <= #mb.labels then
            b:ClearAllPoints()
            b:SetPoint("BOTTOMLEFT", c, "BOTTOMLEFT", (x0 + (i - 1) * 81) * kk, 11 * kk)
        end
    end
end

local function AcquireMsgBox()
    for _, w in ipairs(mbPool) do
        if not w.open then return w end
    end
    msgN = msgN + 1
    local win = WM:CreateWindow{
        id = "msgbox" .. msgN, title = "", save = false,
        w = 300, h = 120, resizable = false, maximizable = false, minimizable = false,
        taskbar = false, topmost = true, center = true,
        icon = { ICONS, 0, 16 / 128, 32 / 64, 48 / 64 },
    }
    if not win then return nil end
    local c = win.content
    local mb = { btns = {}, labels = { "OK" } }
    win.mb = mb
    mb.ic = c:CreateTexture(nil, "ARTWORK")
    mb.ic:SetTexture(ICONS)
    mb.fs = NewText(c, "OVERLAY", 11)
    if mb.fs.SetWordWrap then mb.fs:SetWordWrap(true) end
    mb.fs:SetJustifyV("TOP")
    win.onClose = function()
        if not mb.answered then
            mb.answered = true
            local n = #mb.labels
            if mb.onButton then safecall(mb.onButton, n > 1 and mb.labels[n] or mb.labels[1], n > 1 and n or 1) end
        end
    end
    win.onResize = MsgLayout
    mbPool[#mbPool + 1] = win
    return win
end

-- icon: "info"|"warning"|"error"|"question"|nil; buttons: list of labels (default {"OK"});
-- onButton(label, index) - the close box counts as the last button ("Cancel"/"No") or "OK".
-- Returns the window (pooled: don't keep using it after it closed).
function WM:MessageBox(title, text, icon, buttons, onButton)
    if type(buttons) ~= "table" or #buttons == 0 then buttons = { "OK" } end
    local win = AcquireMsgBox()
    if not win then return end
    local mb = win.mb
    mb.text = text and tostring(text) or ""
    mb.labels = buttons
    mb.onButton = onButton
    mb.answered = false
    mb.hasIcon = MB_ICON[icon] ~= nil
    if mb.hasIcon then
        local i = MB_ICON[icon]
        mb.ic:SetTexCoord(i * 32 / 128, (i + 1) * 32 / 128, 0, 32 / 64)
    end
    mb.ic:SetShown(mb.hasIcon)
    mb.fs:SetText(mb.text)
    for i, label in ipairs(buttons) do
        local b = mb.btns[i]
        if not b then
            b = self:Button(win.content, tostring(label), 75, 23)
            mb.btns[i] = b
        end
        b:SetText(tostring(label))
        b.onClick = function()
            if mb.answered then return end
            mb.answered = true
            if mb.onButton then safecall(mb.onButton, buttons[i], i) end
            win:Close(true)
        end
        b:SetDefault(i == 1)
        b:SetEnabled(true)
        b:Show()
    end
    for i = #buttons + 1, #mb.btns do mb.btns[i]:Hide() end
    win:SetTitle(title or "")
    local cw, ch = MsgMeasure(mb)
    win.w, win.h = cw + 2 * FRAME, ch + TITLE_H + FRAME
    win:Open()
    win:Center()
    win:NotifyResize()
    local snd = MB_SOUND[icon] or ((icon == nil) and "xp_win_ding" or nil)
    if snd and ns.PlaySound then ns.PlaySound(snd) end
    return win
end

---------------------------------------------------------------------------------------------------
-- global mouse: activation, click-outside for menus, edit focus
---------------------------------------------------------------------------------------------------
local shellFrames = setmetatable({}, { __mode = "k" })   -- frames that never steal activation (taskbar, start menu...)
function WM:RegisterShellFrame(f) if f then shellFrames[f] = true end end

local function OnGlobalMouseDown(button)
    -- menus
    if #openMenus > 0 and not OverMenus() then
        local owner = menuOwner
        if not (owner and Over(owner)) then WM:CloseMenus() end
    end
    -- edit focus
    if editFocus and not Over(editFocus) then
        local e = editFocus
        editFocus = nil
        pcall(e.ClearFocus, e)
    end
    if active then return end
    -- activation: topmost window under the mouse
    for i = #zorder, 1, -1 do
        local w = zorder[i]
        if w.open and not w.minimized and Over(w.frame) then
            if focusWin ~= w then w:Focus() end
            return
        end
    end
    for f in pairs(shellFrames) do
        if Over(f) then return end
    end
    if focusWin then WM:FocusGame() end
end

local ev = CreateFrame("Frame")
local hasGlobal = pcall(ev.RegisterEvent, ev, "GLOBAL_MOUSE_DOWN")
ev:SetScript("OnEvent", function(_, event, button)
    if event == "GLOBAL_MOUSE_DOWN" then
        local ok, err = pcall(OnGlobalMouseDown, button)
        if not ok then report(err) end
    end
end)
WM.hasGlobalMouse = hasGlobal

---------------------------------------------------------------------------------------------------
-- layout
---------------------------------------------------------------------------------------------------
local function OnLayout()
    local nk = ComputeK()
    local changed = abs(nk - k) > 1e-6
    k = nk
    LayoutDesk()
    if changed then
        for fs, d in pairs(fontReg) do ApplyFont(fs, d[1] * k, d[2]) end
        for obj, fn in pairs(relayout) do safecall(fn, obj, k) end
        WM:CloseMenus()
    end
    for _, w in pairs(byId) do
        w.k = k
        w:Layout()
        if w.open and changed then w:NotifyResize() end
    end
    if ns.Fire then ns.Fire("SHELL_LAYOUT", k) end
    TaskbarRefresh()
end
WM.Relayout = OnLayout

if ns.RegisterCallback then
    ns.RegisterCallback("INIT", OnLayout)
    ns.RegisterCallback("LAYOUT", OnLayout)
    ns.RegisterCallback("ENABLED", function(on)
        if not on then WM:CloseMenus(); EndDrag() end
    end)
    ns.RegisterCallback("POWER", function(on)
        if not on then WM:CloseMenus(); EndDrag() end
    end)
end
