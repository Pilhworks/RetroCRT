--[[ RetroCRT - Accessories.lua
     Windows XP accessories on the XP desktop (windows from WM.lua):
       * Notepad: "Untitled - Notepad", File / Edit / Format / View / Help, Lucida Console 10 pt,
         word wrap on/off (off = one long line that scrolls sideways, like XP), status bar
         (Ln, Col), multi-level undo (Ctrl+Z), Find / Find Next / Go To, Time/Date (F5), Font...,
         Open / Save As dialogs over documents kept in ns.db.notepad (persisted), the "The text in
         the Untitled file has changed" prompt. Cut / Copy / Paste are the edit box's own Ctrl+X /
         Ctrl+C / Ctrl+V (Windows clipboard); the menu items use a clipboard shared with Calculator.
       * Calculator (Standard): XP layout and colours, Windows' immediate-execution logic ("0."
         display, repeated "=", %, sqrt, 1/x, +/-, MC / MR / MS / M+, digit grouping, errors).
       * Command Prompt: black console, Lucida Console, "Microsoft Windows XP [Version 5.1.2600]",
         C:\Documents and Settings\<Character>>, a small virtual C: drive (My Documents = Notepad
         documents), help, dir, cd, cls, ver, echo, date, time, ping (real game latency), ipconfig,
         tree, color, title, type, start <app> / bare app names, tasklist, systeminfo, whoami,
         hostname, exit, WoW easter eggs (wow, played, fps, gold, ...), command history (Up / Down).
         "/command" puts the text into the chat box (ChatFrame_OpenChat) for the player to press
         Enter - nothing runs a slash command by itself (no taint, nothing protected).
     Sizes are XP px; root units = XP px * k (ns.WM:K()). Fonts: Media/acc_font/lucon.ttf (Lucida
     Console), cour.ttf (Courier New), Media/xp_font/* (Tahoma). Icons: Media/acc_icons.tga
     (tools/build_games_assets.py). Microsoft art / fonts - personal use. ]]

local ADDON, ns = ...

local Acc = {}
ns.Accessories = Acc

local floor, max, min, abs = math.floor, math.max, math.min, math.abs
local pcall, type, tostring, tonumber, ipairs, pairs, select = pcall, type, tostring, tonumber, ipairs, pairs, select
local tinsert, tremove, concat = table.insert, table.remove, table.concat
local sfmt, ssub, sgsub, slen, sfind, slower, supper, srep = string.format, string.sub, string.gsub, string.len, string.find, string.lower, string.upper, string.rep

local MEDIA = ns.MEDIA or "Interface\\AddOns\\RetroCRT\\Media\\"
local ICON_TEX = MEDIA .. "acc_icons"
local FONT = {
    lucon = MEDIA .. "acc_font\\lucon.ttf",
    cour = MEDIA .. "acc_font\\cour.ttf",
    tahoma = MEDIA .. "xp_font\\tahoma.ttf",
    tahomabd = MEDIA .. "xp_font\\tahomabd.ttf",
    trebuc = MEDIA .. "xp_font\\trebucbd.ttf",
    arialn = "Fonts\\ARIALN.TTF",
    friz = "Fonts\\FRIZQT__.TTF",
    morpheus = "Fonts\\MORPHEUS.TTF",
}
local FONT_LIST = {
    { "lucon", "Lucida Console" }, { "cour", "Courier New" }, { "tahoma", "Tahoma" },
    { "tahomabd", "Tahoma Bold" }, { "trebuc", "Trebuchet MS Bold" }, { "arialn", "Arial Narrow" },
    { "friz", "Friz Quadrata" }, { "morpheus", "Morpheus" },
}
local SIZE_LIST = { 8, 9, 10, 11, 12, 14, 16, 18, 20, 22, 24, 26, 28, 36 }

local function Icon(l, r, t, b) return { ICON_TEX, l / 128, r / 128, t / 64, b / 64 } end
Acc.ICON_NOTEPAD16, Acc.ICON_NOTEPAD32 = Icon(0, 16, 32, 48), Icon(0, 32, 0, 32)
Acc.ICON_CALC16, Acc.ICON_CALC32 = Icon(16, 32, 32, 48), Icon(32, 64, 0, 32)
Acc.ICON_CMD16, Acc.ICON_CMD32 = Icon(32, 48, 32, 48), Icon(96, 128, 32, 64)

Acc.clipboard = ""

---------------------------------------------------------------------------------------------------
-- helpers
---------------------------------------------------------------------------------------------------
local function report(err) if ns.ReportError then ns.ReportError(err) end end

local function S(fn)
    return function(...)
        local ok, err = pcall(fn, ...)
        if not ok then report(err) end
    end
end

local function K(win)
    if win and type(win.k) == "number" and win.k > 0 then return win.k end
    local wm = ns.WM
    if wm and wm.K then
        local ok, k = pcall(wm.K, wm)
        if ok and type(k) == "number" and k > 0 then return k end
    end
    return 1
end

local function issecret(v)
    return issecretvalue and issecretvalue(v) or false
end

-- a plain string from a Blizzard API (nil if it errors or is a secret value)
local function pack(...) return select("#", ...), { ... } end
local function api(fn, ...)
    if type(fn) ~= "function" then return nil end
    local n, res = pack(pcall(fn, ...))
    if not res[1] then return nil end
    for i = 2, n do if issecret(res[i]) then return nil end end
    return unpack(res, 2, n)
end

-- "|" starts an escape sequence in WoW strings: show it literally (typed pipes arrive as "||")
local function Lit(t) return (sgsub(sgsub(t or "", "||", "|"), "|", "||")) end

-- XP Tahoma (registered with the WM so k changes re-apply it)
local function XPFont(fs, size, style)
    local wm = ns.WM
    if wm and wm.SetFont then
        local ok = pcall(wm.SetFont, wm, fs, size, style)
        if ok and fs:GetFont() then return end
    end
    local ok, res = pcall(fs.SetFont, fs, FONT.tahoma, size * K(), "")
    if not (ok and res ~= false and fs:GetFont()) then pcall(fs.SetFont, fs, "Fonts\\ARIALN.TTF", size * K(), "") end
end

-- any of our own font files at an XP px size; remembered for re-layout
local custom = setmetatable({}, { __mode = "k" })
local badFile = {}
local function SetFontFile(fs, key, sizeXP)
    custom[fs] = { key, sizeXP }
    local file = FONT[key] or FONT.lucon
    local px = max(1, sizeXP * K())
    if not badFile[file] then
        local ok, res = pcall(fs.SetFont, fs, file, px, "")
        if ok and res ~= false and fs:GetFont() then return end
        badFile[file] = true
    end
    local ok, res = pcall(fs.SetFont, fs, "Fonts\\ARIALN.TTF", px, "")
    if not (ok and res ~= false and fs:GetFont()) then
        pcall(fs.SetFont, fs, STANDARD_TEXT_FONT or "Fonts\\FRIZQT__.TTF", px, "")
    end
end
local function ReapplyFonts()
    for fs, d in pairs(custom) do SetFontFile(fs, d[1], d[2]) end
end

local function Text(parent, layer, size, style)
    local fs = parent:CreateFontString(nil, layer or "OVERLAY")
    XPFont(fs, size or 11, style)
    fs:SetShadowOffset(0, 0)
    fs:SetTextColor(0, 0, 0, 1)
    fs:SetJustifyH("LEFT")
    if fs.SetWordWrap then fs:SetWordWrap(false) end
    fs:SetText("")
    return fs
end

local function Rect(parent, layer, sub, r, g, b, a)
    local t = parent:CreateTexture(nil, layer or "ARTWORK", nil, sub or 0)
    t:SetColorTexture(r, g, b, a or 1)
    return t
end

local function Place(region, parent, x, y, w, h, k)
    region:ClearAllPoints()
    region:SetPoint("TOPLEFT", parent, "TOPLEFT", x * k, -y * k)
    if w then region:SetSize(max(w * k, 0.001), max(h * k, 0.001)) end
end

-- 1 px frame (top, bottom, left, right)
local function Edges(parent, layer, r, g, b)
    local e = {}
    for i = 1, 4 do e[i] = Rect(parent, layer or "BORDER", 0, r, g, b) end
    return e
end
local function EdgesOn(e, owner, th)
    local t, b, l, r = e[1], e[2], e[3], e[4]
    t:ClearAllPoints(); t:SetPoint("TOPLEFT", owner); t:SetPoint("TOPRIGHT", owner); t:SetHeight(th)
    b:ClearAllPoints(); b:SetPoint("BOTTOMLEFT", owner); b:SetPoint("BOTTOMRIGHT", owner); b:SetHeight(th)
    l:ClearAllPoints(); l:SetPoint("TOPLEFT", owner); l:SetPoint("BOTTOMLEFT", owner); l:SetWidth(th)
    r:ClearAllPoints(); r:SetPoint("TOPRIGHT", owner); r:SetPoint("BOTTOMRIGHT", owner); r:SetWidth(th)
end
local function OnePx(k) return max(k, (ns.layout and ns.layout.px) or k * 0.5) end

local function OuterSize(cw, ch, menu)
    local wm = ns.WM
    local fr, th, mh = (wm and wm.FRAME) or 4, (wm and wm.TITLE_H) or 29, (wm and wm.MENUBAR_H) or 20
    return cw + 2 * fr, ch + th + fr + (menu and mh or 0)
end

local function FitClient(win, cw, ch)
    if not (win and win.SetSize) then return end
    local w, h = OuterSize(cw, ch, win.menuBar ~= nil)
    if win.w ~= w or win.h ~= h then win:SetSize(w, h) end
end

local function MessageBox(title, text, icon, buttons, onButton)
    local wm = ns.WM
    if wm and wm.MessageBox then
        local ok, res = pcall(wm.MessageBox, wm, title, text, icon, buttons, onButton)
        if ok then return res end
        report(res)
    end
    if onButton then pcall(onButton, buttons and buttons[1] or "OK", 1) end
end

local function Button(parent, text, w, h, fn)
    local wm = ns.WM
    if wm and wm.Button then
        local ok, b = pcall(wm.Button, wm, parent, text, w, h, fn and S(fn))
        if ok and b then return b end
        report(b)
    end
    local b = CreateFrame("Button", nil, parent)
    b:SetSize(w * K(), h * K())
    b.bg = Rect(b, "BACKGROUND", 0, 0.93, 0.92, 0.85)
    b.bg:SetAllPoints(b)
    b.label = Text(b, "OVERLAY", 11)
    b.label:SetPoint("CENTER")
    b.label:SetText(text)
    if fn then b:SetScript("OnClick", S(fn)) end
    return b
end

local function Edit(parent, w, h)
    local wm = ns.WM
    if wm and wm.EditBox then
        local ok, e = pcall(wm.EditBox, wm, parent, w, h, false)
        if ok and e then return e end
        report(e)
    end
    local e = CreateFrame("EditBox", nil, parent)
    e:SetSize(w * K(), h * K())
    e:SetAutoFocus(false)
    XPFont(e, 11)
    e:SetTextColor(0, 0, 0, 1)
    Rect(e, "BACKGROUND", 0, 1, 1, 1):SetAllPoints(e)
    e:SetScript("OnEscapePressed", function(self) self:ClearFocus() end)
    e:SetScript("OnEnterPressed", function(self) if self.onEnter then pcall(self.onEnter, self) else self:ClearFocus() end end)
    return e
end

local function WMReady() return ns.WM and ns.WM.CreateWindow and true or false end

local function PlayerName()
    local n = api(UnitName, "player")
    if type(n) ~= "string" or n == "" then n = "Administrator" end
    return n
end

local function NowTime() return GetTime and GetTime() or 0 end

-- "10:05 AM 11/29/2026" (Notepad's F5)
local function TimeDate()
    local h = tonumber(date("%H")) or 0
    local suffix = h >= 12 and "PM" or "AM"
    h = h % 12; if h == 0 then h = 12 end
    return h .. ":" .. date("%M") .. " " .. suffix .. " " .. (tonumber(date("%m")) or 1) .. "/" .. (tonumber(date("%d")) or 1) .. "/" .. date("%Y")
end

---------------------------------------------------------------------------------------------------
-- small dialogs
---------------------------------------------------------------------------------------------------
local function OpenDialog(spec)
    if not WMReady() then return end
    local dlg = spec.existing
    if not dlg then
        dlg = { spec = spec, items = {} }
        local ow, oh = OuterSize(spec.w, spec.h, false)
        local win = ns.WM:CreateWindow{
            id = spec.id, title = spec.title, icon = spec.icon, w = ow, h = oh,
            resizable = false, maximizable = false, minimizable = false, taskbar = false,
            topmost = true, center = true, save = false,
            onClose = function() if spec.onClose then pcall(spec.onClose, dlg) end end,
            onResize = function() if dlg.Layout then pcall(dlg.Layout, dlg) end end,
        }
        dlg.win = win
        dlg.body = CreateFrame("Frame", nil, win.content)
        dlg.body:SetAllPoints(win.content)
        function dlg:Add(region, x, y, w, h)
            self.items[#self.items + 1] = { region, x, y, w, h }
            return region
        end
        function dlg:Layout()
            local k = K(self.win)
            for _, it in ipairs(self.items) do
                local r = it[1]
                if r.GetObjectType and r:GetObjectType() == "FontString" then
                    Place(r, self.body, it[2], it[3], nil, nil, k)
                    if it[4] then r:SetWidth(it[4] * k) end
                else
                    Place(r, self.body, it[2], it[3], it[4], it[5], k)
                end
            end
            if spec.layout then pcall(spec.layout, self, k) end
        end
        function dlg:Label(text, x, y, w)
            local fs = Text(self.body, "OVERLAY", 11)
            fs:SetText(text)
            if w and fs.SetWordWrap then fs:SetWordWrap(true) end
            return self:Add(fs, x, y, w)
        end
        function dlg:Button(text, x, y, w, h, fn) return self:Add(Button(self.body, text, w, h, fn), x, y, w, h) end
        function dlg:Edit(x, y, w, h, text)
            local e = Edit(self.body, w, h)
            if text then e:SetText(text) end
            return self:Add(e, x, y, w, h)
        end
        function dlg:Close() if self.win then self.win:Close() end end
        local ok, err = pcall(spec.build, dlg, dlg.body)
        if not ok then report(err) end
        spec.existing = dlg
    end
    if spec.refresh then
        local ok, err = pcall(spec.refresh, dlg)
        if not ok then report(err) end
    end
    dlg.win:Open()
    dlg.win:Focus()
    FitClient(dlg.win, spec.w, spec.h)
    dlg:Layout()
    return dlg
end

-- a white list box with rows (file lists, font lists); rows: { text, icon? }
local function ListBox(parent, onPick, onDouble)
    local lb = CreateFrame("Frame", nil, parent)
    lb.bg = Rect(lb, "BACKGROUND", 0, 1, 1, 1)
    lb.bg:SetAllPoints(lb)
    lb.edges = Edges(lb, "BORDER", 0x7f / 255, 0x9d / 255, 0xb9 / 255)
    local box, child
    if ns.WM and ns.WM.ScrollArea then
        local ok, b, c = pcall(ns.WM.ScrollArea, ns.WM, lb, { autoHide = true, line = 16 })
        if ok then box, child = b, c end
    end
    if not box then
        box = CreateFrame("Frame", nil, lb); child = CreateFrame("Frame", nil, box); child:SetAllPoints(box)
    end
    lb.box, lb.child = box, child
    lb.rows, lb.data = {}, {}
    lb.rowH = 16
    function lb:Clip()
        local sf = box.scrollFrame
        if not (sf and sf.GetVerticalScroll) then return end
        local k = K()
        local vs, viewH = sf:GetVerticalScroll() or 0, sf:GetHeight() or 0
        for i = 1, #self.data do
            local r = self.rows[i]
            if r then
                local top = (i - 1) * self.rowH * k
                local bottom = top + self.rowH * k
                if bottom <= vs + 0.5 or top >= vs + viewH - 0.5 then
                    r:Hide()
                else
                    r:Show()
                    r:SetHitRectInsets(0, 0, max(0, vs - top), max(0, bottom - (vs + viewH)))
                end
            end
        end
    end
    if box.scrollFrame and box.scrollFrame.HookScript then
        box.scrollFrame:HookScript("OnVerticalScroll", function() pcall(lb.Clip, lb) end)
        box.scrollFrame:HookScript("OnSizeChanged", function() pcall(lb.Clip, lb) end)
    end
    function lb:SetData(data, sel)
        self.data = data or {}
        self.sel = sel
        self:Refresh()
    end
    function lb:Refresh()
        local k = K()
        EdgesOn(self.edges, self, OnePx(k))
        box:ClearAllPoints()
        box:SetPoint("TOPLEFT", self, "TOPLEFT", OnePx(k), -OnePx(k))
        box:SetPoint("BOTTOMRIGHT", self, "BOTTOMRIGHT", -OnePx(k), OnePx(k))
        for i, d in ipairs(self.data) do
            local r = self.rows[i]
            if not r then
                r = CreateFrame("Button", nil, child)
                r:RegisterForClicks("LeftButtonUp")
                r.hl = Rect(r, "BACKGROUND", 0, 0x31 / 255, 0x6a / 255, 0xc5 / 255)
                r.icon = r:CreateTexture(nil, "ARTWORK")
                r.text = Text(r, "OVERLAY", 11)
                r.idx = i
                r:SetScript("OnClick", S(function(me)
                    local now = NowTime()
                    local dbl = lb.lastIdx == me.idx and lb.lastT and (now - lb.lastT) < 0.45
                    lb.lastIdx, lb.lastT = me.idx, now
                    lb.sel = me.idx
                    lb:Refresh()
                    if onPick then onPick(lb.data[me.idx], me.idx) end
                    if dbl and onDouble then lb.lastIdx = nil; onDouble(lb.data[me.idx], me.idx) end
                end))
                self.rows[i] = r
            end
            r:Show()
            r:ClearAllPoints()
            r:SetPoint("TOPLEFT", child, "TOPLEFT", 0, -(i - 1) * self.rowH * k)
            r:SetPoint("RIGHT", child, "RIGHT", 0, 0)
            r:SetHeight(self.rowH * k)
            local sel = (self.sel == i)
            local hasIcon = d.icon ~= nil
            r.icon:SetShown(hasIcon)
            if hasIcon then
                r.icon:SetTexture(d.icon[1]); r.icon:SetTexCoord(d.icon[2], d.icon[3], d.icon[4], d.icon[5])
                r.icon:SetSize(16 * k, 16 * k)
                r.icon:ClearAllPoints(); r.icon:SetPoint("LEFT", r, "LEFT", 2 * k, 0)
            end
            XPFont(r.text, 11)
            r.text:SetText(d.text or "")
            r.text:ClearAllPoints()
            r.text:SetPoint("LEFT", r, "LEFT", (hasIcon and 21 or 3) * k, 0)
            r.text:SetTextColor(sel and 1 or 0, sel and 1 or 0, sel and 1 or 0, 1)
            r.hl:ClearAllPoints()
            r.hl:SetPoint("TOPLEFT", r.text, "TOPLEFT", -k, k)
            r.hl:SetPoint("BOTTOMRIGHT", r.text, "BOTTOMRIGHT", 2 * k, -k)
            r.hl:SetShown(sel)
        end
        for i = #self.data + 1, #self.rows do self.rows[i]:Hide() end
        child:SetHeight(max(1, #self.data * self.rowH * k))
        if box.UpdateBar then pcall(box.UpdateBar, box) end
        self:Clip()
    end
    return lb
end

---------------------------------------------------------------------------------------------------
---------------------------------------------------------------------------------------------------
-- NOTEPAD
---------------------------------------------------------------------------------------------------
---------------------------------------------------------------------------------------------------
local NP = {}
Acc.Notepad = NP

local NP_W, NP_H = 560, 360
local NP_STATUS_H = 22

function NP:DB()
    local db = ns.db
    if type(db) ~= "table" then return { docs = {} } end
    if type(db.notepad) ~= "table" then db.notepad = {} end
    local n = db.notepad
    if type(n.docs) ~= "table" then n.docs = {} end
    if n.wrap == nil then n.wrap = false end
    if n.font == nil then n.font = "lucon" end
    if n.size == nil then n.size = 10 end
    if n.status == nil then n.status = false end
    return n
end

local function PtToPx(pt) return floor(pt * 96 / 72 + 0.5) end

-- XP hides known extensions: "notes.txt" shows as "notes"
local function Display(name) return (sgsub(name or "Untitled", "%.[tT][xX][tT]$", "")) end

function NP:Title()
    return Display(self.name) .. " - Notepad"
end

function NP:SetDoc(name, text)
    self.name = name
    self.loading = true
    self.edit:SetText(text or "")
    self.loading = false
    self.saved = text or ""
    self.dirty = false
    self.undo = {}
    self.lastEditT = nil
    self.hs = 0
    pcall(self.edit.SetCursorPosition, self.edit, 0)
    if self.win then self.win:SetTitle(self:Title()) end
    self:Layout()
    if self.box and self.box.ScrollToTop then pcall(self.box.ScrollToTop, self.box) end
end

function NP:GetText() return self.edit and (self.edit:GetText() or "") or "" end

-- "do you want to save?" then cont() unless cancelled
function NP:CheckSave(cont)
    if not self.dirty then cont() return end
    local where = self.name and ("C:\\Documents and Settings\\" .. PlayerName() .. "\\My Documents\\" .. self.name) or "Untitled"
    MessageBox("Notepad", "The text in the " .. where .. " file has changed.\n\nDo you want to save the changes?",
        "warning", { "Yes", "No", "Cancel" }, function(btn)
            if btn == "Yes" then
                NP:Save(function() cont() end)
            elseif btn == "No" then
                cont()
            end
        end)
end

function NP:New()
    self:CheckSave(function() NP:SetDoc(nil, "") end)
end

function NP:Save(after)
    if not self.name then return self:SaveAs(after) end
    local db = self:DB()
    db.docs[self.name] = { text = self:GetText(), t = time and time() or 0 }
    self.saved = self:GetText()
    self.dirty = false
    if after then after() end
end

function NP:SaveAs(after)
    self:FileDialog("save", function(name)
        local db = NP:DB()
        local function write()
            db.docs[name] = { text = NP:GetText(), t = time and time() or 0 }
            NP.name = name
            NP.saved = NP:GetText()
            NP.dirty = false
            NP.win:SetTitle(NP:Title())
            if after then after() end
        end
        if db.docs[name] and name ~= NP.name then
            MessageBox("Save As", Display(name) .. " already exists.\nDo you want to replace it?", "warning", { "Yes", "No" }, function(btn)
                if btn == "Yes" then write() end
            end)
        else
            write()
        end
    end)
end

function NP:OpenDoc(name)
    local d = self:DB().docs[name]
    if not d then
        MessageBox("Notepad", "Cannot find the " .. tostring(name) .. " file.\n\nDo you want to create a new file?", "warning", { "Yes", "No" }, function(btn)
            if btn == "Yes" then NP:SetDoc(name, ""); NP:DB().docs[name] = { text = "", t = time and time() or 0 } end
        end)
        return
    end
    self:SetDoc(name, d.text or "")
end

function NP:Open()
    self:CheckSave(function()
        NP:FileDialog("open", function(name) NP:OpenDoc(name) end)
    end)
end

-- XP common dialog (Open / Save As) over the saved documents
local fileSpec = {
    id = "notepad_file", title = "Open", w = 430, h = 268,
    build = function(dlg, body)
        dlg.lookLabel = dlg:Label("Look in:", 10, 14)
        local combo = CreateFrame("Frame", nil, body)
        combo.bg = Rect(combo, "BACKGROUND", 0, 1, 1, 1); combo.bg:SetAllPoints(combo)
        combo.edges = Edges(combo, "BORDER", 0x7f / 255, 0x9d / 255, 0xb9 / 255)
        combo.icon = combo:CreateTexture(nil, "ARTWORK")
        combo.icon:SetTexture(ICON_TEX)
        combo.icon:SetTexCoord(0, 16 / 128, 32 / 64, 48 / 64)
        combo.text = Text(combo, "OVERLAY", 11)
        combo.text:SetText("My Documents")
        combo.arrow = Rect(combo, "ARTWORK", 1, 0xc1 / 255, 0xd3 / 255, 0xfb / 255)
        combo.glyph = Text(combo, "OVERLAY", 9, "bold")
        combo.glyph:SetText("v")
        combo.glyph:SetTextColor(0.3, 0.38, 0.6, 1)
        dlg.combo = dlg:Add(combo, 72, 10, 230, 21)
        dlg.list = ListBox(body, function(d) if d and d.name then dlg.nameEdit:SetText(d.name) end end,
            function(d) if d and d.name then dlg.nameEdit:SetText(d.name); dlg.ok() end end)
        dlg:Add(dlg.list, 10, 40, 410, 152)
        dlg:Label("File name:", 10, 208)
        dlg.nameEdit = dlg:Edit(96, 204, 228, 21, "")
        dlg:Label("Files of type:", 10, 238)
        local tbox = CreateFrame("Frame", nil, body)
        tbox.bg = Rect(tbox, "BACKGROUND", 0, 1, 1, 1); tbox.bg:SetAllPoints(tbox)
        tbox.edges = Edges(tbox, "BORDER", 0x7f / 255, 0x9d / 255, 0xb9 / 255)
        tbox.text = Text(tbox, "OVERLAY", 11)
        tbox.text:SetText("Text Documents (*.txt)")
        dlg.tbox = dlg:Add(tbox, 96, 234, 228, 21)
        dlg.okBtn = dlg:Button("Open", 340, 203, 75, 23, function() dlg.ok() end)
        dlg:Button("Cancel", 340, 233, 75, 23, function() dlg:Close() end)
        dlg.ok = function()
            local name = dlg.nameEdit:GetText() or ""
            name = sgsub(sgsub(name, "^%s+", ""), "%s+$", "")
            name = sgsub(name, "[\\/:%*%?\"<>|]", "")
            if name == "" then return end
            if not sfind(name, "%.") then name = name .. ".txt" end
            if dlg.mode == "open" and not NP:DB().docs[name] then
                MessageBox("Open", name .. "\nFile not found.\nPlease verify the correct file name was given.", "warning", { "OK" })
                return
            end
            local cb = dlg.cb
            dlg:Close()
            if cb then cb(name) end
        end
        dlg.nameEdit.onEnter = function() dlg.ok() end
    end,
    layout = function(dlg, k)
        local one = OnePx(k)
        local c = dlg.combo
        EdgesOn(c.edges, c, one)
        c.icon:SetSize(16 * k, 16 * k); c.icon:ClearAllPoints(); c.icon:SetPoint("LEFT", c, "LEFT", 3 * k, 0)
        XPFont(c.text, 11)
        c.text:ClearAllPoints(); c.text:SetPoint("LEFT", c, "LEFT", 23 * k, 0)
        c.arrow:ClearAllPoints(); c.arrow:SetPoint("TOPRIGHT", c, "TOPRIGHT", -one, -one); c.arrow:SetPoint("BOTTOMRIGHT", c, "BOTTOMRIGHT", -one, one); c.arrow:SetWidth(17 * k)
        c.glyph:ClearAllPoints(); c.glyph:SetPoint("CENTER", c.arrow, "CENTER", 0, 0)
        local t = dlg.tbox
        EdgesOn(t.edges, t, one)
        t.text:ClearAllPoints(); t.text:SetPoint("LEFT", t, "LEFT", 4 * k, 0)
        dlg.list:Refresh()
    end,
}

function NP:FileDialog(mode, cb)
    fileSpec.title = (mode == "save") and "Save As" or "Open"
    fileSpec.refresh = function(dlg)
        dlg.mode, dlg.cb = mode, cb
        dlg.win:SetTitle(mode == "save" and "Save As" or "Open")
        dlg.lookLabel:SetText(mode == "save" and "Save in:" or "Look in:")
        if dlg.okBtn.SetText then dlg.okBtn:SetText(mode == "save" and "Save" or "Open") end
        local names = {}
        for name in pairs(NP:DB().docs) do names[#names + 1] = name end
        table.sort(names, function(a, b) return slower(a) < slower(b) end)
        local data = {}
        for i, n in ipairs(names) do data[i] = { text = Display(n), name = n, icon = Acc.ICON_NOTEPAD16 } end
        dlg.list:SetData(data)
        dlg.nameEdit:SetText(mode == "save" and (NP.name and Display(NP.name) or "*.txt") or "")
        pcall(dlg.nameEdit.SetFocus, dlg.nameEdit)
        pcall(dlg.nameEdit.HighlightText, dlg.nameEdit)
    end
    OpenDialog(fileSpec)
end

-- Format > Font...
local fontSpec = {
    id = "notepad_font", title = "Font", w = 330, h = 250,
    build = function(dlg, body)
        dlg:Label("Font:", 10, 10)
        dlg:Label("Size:", 210, 10)
        dlg.fonts = ListBox(body, function(_, i) dlg.font = FONT_LIST[i][1]; dlg:Sample() end)
        dlg:Add(dlg.fonts, 10, 28, 190, 140)
        dlg.sizes = ListBox(body, function(_, i) dlg.size = SIZE_LIST[i]; dlg:Sample() end)
        dlg:Add(dlg.sizes, 210, 28, 50, 140)
        dlg:Button("OK", 270, 28, 52, 23, function()
            local db = NP:DB()
            db.font, db.size = dlg.font, dlg.size
            dlg:Close()
            NP:ApplyFont()
        end)
        dlg:Button("Cancel", 270, 56, 52, 23, function() dlg:Close() end)
        dlg:Label("Sample", 10, 178)
        local sb = CreateFrame("Frame", nil, body)
        sb.edges = Edges(sb, "BORDER", 0.6, 0.6, 0.6)
        sb.text = sb:CreateFontString(nil, "OVERLAY")
        SetFontFile(sb.text, "lucon", 13)
        sb.text:SetTextColor(0, 0, 0, 1)
        sb.text:SetText("AaBbYyZz")
        dlg.sample = dlg:Add(sb, 10, 196, 250, 44)
        function dlg:Sample()
            SetFontFile(self.sample.text, self.font or "lucon", PtToPx(self.size or 10))
            self.sample.text:SetText("AaBbYyZz")
        end
    end,
    refresh = function(dlg)
        local db = NP:DB()
        dlg.font, dlg.size = db.font, db.size
        local fd, sd, fsel, ssel = {}, {}, 1, 3
        for i, f in ipairs(FONT_LIST) do fd[i] = { text = f[2] }; if f[1] == db.font then fsel = i end end
        for i, s in ipairs(SIZE_LIST) do sd[i] = { text = tostring(s) }; if s == db.size then ssel = i end end
        dlg.fonts:SetData(fd, fsel)
        dlg.sizes:SetData(sd, ssel)
        dlg:Sample()
    end,
    layout = function(dlg, k)
        local sb = dlg.sample
        EdgesOn(sb.edges, sb, OnePx(k))
        sb.text:ClearAllPoints(); sb.text:SetPoint("CENTER", sb, "CENTER", 0, 0)
        dlg.fonts:Refresh(); dlg.sizes:Refresh()
    end,
}

-- Edit > Find...
local findSpec = {
    id = "notepad_find", title = "Find", w = 350, h = 90,
    build = function(dlg)
        dlg:Label("Find what:", 8, 14)
        dlg.what = dlg:Edit(70, 10, 190, 21, "")
        dlg.what.onEnter = function() NP.findText = dlg.what:GetText(); NP:FindNext() end
        dlg:Button("Find Next", 268, 9, 75, 23, function() NP.findText = dlg.what:GetText(); NP:FindNext() end)
        dlg:Button("Cancel", 268, 37, 75, 23, function() dlg:Close() end)
        if ns.WM and ns.WM.CheckBox then
            local ok, cb = pcall(ns.WM.CheckBox, ns.WM, dlg.body, "Match case", function(v) NP.findCase = v end)
            if ok and cb then dlg.case = dlg:Add(cb, 8, 62, 100, 15) end
        end
    end,
    refresh = function(dlg)
        dlg.what:SetText(NP.findText or "")
        pcall(dlg.what.SetFocus, dlg.what)
        pcall(dlg.what.HighlightText, dlg.what)
        if dlg.case and dlg.case.SetChecked then dlg.case:SetChecked(NP.findCase) end
    end,
}

-- Edit > Go To...
local gotoSpec = {
    id = "notepad_goto", title = "Goto line", w = 190, h = 86,
    build = function(dlg)
        dlg:Label("Line number:", 8, 10)
        dlg.line = dlg:Edit(8, 26, 174, 21, "")
        local function go()
            local n = tonumber(dlg.line:GetText() or "")
            if not n or n < 1 then return end
            dlg:Close()
            NP:GotoLine(floor(n))
        end
        dlg.line.onEnter = go
        dlg:Button("OK", 26, 56, 75, 23, go)
        dlg:Button("Cancel", 107, 56, 75, 23, function() dlg:Close() end)
    end,
    refresh = function(dlg)
        dlg.line:SetText(tostring(NP:CursorLineCol()))
        pcall(dlg.line.SetFocus, dlg.line)
        pcall(dlg.line.HighlightText, dlg.line)
    end,
}

Acc._dialogs = { file = fileSpec, font = fontSpec, find = findSpec, go = gotoSpec }

function NP:FindNext()
    local what = self.findText
    if not what or what == "" then OpenDialog(findSpec) return end
    local text = self:GetText()
    local hay, needle = text, what
    if not self.findCase then hay, needle = slower(text), slower(what) end
    local from = (self.edit:GetCursorPosition() or 0) + 1
    local s, e = sfind(hay, needle, from, true)
    if not s then
        MessageBox("Notepad", "Cannot find \"" .. what .. "\"", "info", { "OK" })
        return
    end
    self.edit:SetFocus()
    self.edit:SetCursorPosition(e)
    self.edit:HighlightText(s - 1, e)
end

function NP:CursorLineCol()
    local text = self:GetText()
    local pos = (self.edit and self.edit:GetCursorPosition()) or 0
    local before = ssub(text, 1, pos)
    local line = 1
    local lastNL = 0
    local i = 0
    while true do
        i = sfind(before, "\n", i + 1, true)
        if not i then break end
        line = line + 1
        lastNL = i
    end
    return line, pos - lastNL + 1
end

function NP:GotoLine(n)
    local text = self:GetText()
    local line, pos = 1, 0
    if n > 1 then
        local i = 0
        while line < n do
            i = sfind(text, "\n", i + 1, true)
            if not i then
                MessageBox("Notepad - Goto Line", "The line number is beyond the total number of lines", "info", { "OK" })
                return
            end
            line = line + 1
            pos = i
        end
    end
    self.edit:SetFocus()
    self.edit:SetCursorPosition(pos)
end

function NP:PushUndo(prev)
    local now = NowTime()
    if not self.lastEditT or now - self.lastEditT > 1.0 or #self.undo == 0 then
        tinsert(self.undo, prev)
        if #self.undo > 100 then tremove(self.undo, 1) end
    end
    self.lastEditT = now
end

function NP:Undo()
    local u = self.undo and tremove(self.undo)
    if not u then return end
    local cur = self:GetText()
    self.loading = true
    self.edit:SetText(u)
    self.loading = false
    self.prevText = u
    self.redo = cur
    self.dirty = (u ~= self.saved)
    self.lastEditT = nil
end

function NP:InsertText(t)
    if not t or t == "" then return end
    self.edit:SetFocus()
    self.edit:Insert(t)
end

local function ClipboardHint(what)
    MessageBox("Notepad", "Notepad uses the Windows clipboard through the keyboard:\npress " .. what .. " in the text.", "info", { "OK" })
end

-- highlight range if this client exposes it
local function Highlight(eb)
    for _, m in ipairs({ "GetHighlight", "GetHighlightRange", "GetSelection" }) do
        if type(eb[m]) == "function" then
            local ok, a, b = pcall(eb[m], eb)
            if ok and type(a) == "number" and type(b) == "number" and b > a then return a, b end
        end
    end
end

function NP:Copy(cut)
    local a, b = Highlight(self.edit)
    if not a then ClipboardHint(cut and "Ctrl+X to cut" or "Ctrl+C to copy") return end
    local text = self:GetText()
    Acc.clipboard = ssub(text, a + 1, b)
    if cut then
        self.edit:SetText(ssub(text, 1, a) .. ssub(text, b + 1))
        self.edit:SetCursorPosition(a)
    end
end

function NP:Paste()
    if Acc.clipboard and Acc.clipboard ~= "" then self:InsertText(Acc.clipboard)
    else ClipboardHint("Ctrl+V to paste") end
end

function NP:Menu()
    local db = function() return NP:DB() end
    return {
        { "File", {
            { "New", function() NP:New() end, shortcut = "Ctrl+N" },
            { "Open...", function() NP:Open() end, shortcut = "Ctrl+O" },
            { "Save", function() NP:Save() end, shortcut = "Ctrl+S" },
            { "Save As...", function() NP:SaveAs() end },
            "-",
            { "Page Setup...", function() NP:NoPrinter() end },
            { "Print...", function() NP:NoPrinter() end, shortcut = "Ctrl+P" },
            "-",
            { "Exit", function() if NP.win then NP.win:Close() end end },
        } },
        { "Edit", {
            { "Undo", function() NP:Undo() end, shortcut = "Ctrl+Z", disabled = function() return not (NP.undo and #NP.undo > 0) end },
            "-",
            { "Cut", function() NP:Copy(true) end, shortcut = "Ctrl+X" },
            { "Copy", function() NP:Copy(false) end, shortcut = "Ctrl+C" },
            { "Paste", function() NP:Paste() end, shortcut = "Ctrl+V" },
            { "Delete", function() ClipboardHint("Del to delete") end, shortcut = "Del" },
            "-",
            { "Find...", function() OpenDialog(findSpec) end, shortcut = "Ctrl+F" },
            { "Find Next", function() NP:FindNext() end, shortcut = "F3" },
            { "Replace...", function() end, shortcut = "Ctrl+H", disabled = true },
            { "Go To...", function() OpenDialog(gotoSpec) end, shortcut = "Ctrl+G", disabled = function() return db().wrap end },
            "-",
            { "Select All", function() NP.edit:SetFocus(); NP.edit:HighlightText() end, shortcut = "Ctrl+A" },
            { "Time/Date", function() NP:InsertText(TimeDate()) end, shortcut = "F5" },
        } },
        { "Format", {
            { "Word Wrap", function() db().wrap = not db().wrap; NP.hs = 0; NP:Layout() end, checked = function() return db().wrap end },
            { "Font...", function() OpenDialog(fontSpec) end },
        } },
        { "View", {
            { "Status Bar", function() db().status = not db().status; NP:Layout() end,
              checked = function() return db().status and not db().wrap end, disabled = function() return db().wrap end },
        } },
        { "Help", {
            { "Help Topics", function()
                MessageBox("Notepad Help", "Notepad is a basic text editor you can use to create simple documents.\n\nYour documents are kept with your RetroCRT settings (My Documents).", "info", { "OK" })
            end },
            "-",
            { "About Notepad", function() Acc:About("Notepad", Acc.ICON_NOTEPAD32) end },
        } },
    }
end

function NP:NoPrinter()
    MessageBox("Notepad", "Before you can perform printer-related tasks such as page setup or printing a document, you need to install a printer.\nDo you want to install a printer now?",
        "question", { "Yes", "No" }, function(btn)
            if btn == "Yes" then MessageBox("Add Printer Wizard", "The printer spooler service is not running.", "error", { "OK" }) end
        end)
end

function NP:ApplyFont()
    local db = self:DB()
    SetFontFile(self.edit, db.font, PtToPx(db.size))
    self:Layout()
end

function NP:Build()
    local win = self.win
    local c = win.content
    local body = CreateFrame("Frame", nil, c)
    body:SetAllPoints(c)
    self.body = body
    body.bg = Rect(body, "BACKGROUND", -7, 1, 1, 1)
    body.bg:SetAllPoints(body)
    -- XP's sunken client edge
    body.edges = Edges(body, "BORDER", 0x7f / 255, 0x9d / 255, 0xb9 / 255)
    local box, child
    if ns.WM.ScrollArea then
        local ok, b, ch = pcall(ns.WM.ScrollArea, ns.WM, body, { line = 14 })
        if ok then box, child = b, ch else report(b) end
    end
    if not box then
        box = CreateFrame("ScrollFrame", nil, body)
        child = CreateFrame("Frame", nil, box)
        box:SetScrollChild(child)
        box.scrollFrame = box
        function box:SetScroll(v) self:SetVerticalScroll(max(0, v)) end
        function box:GetScroll() return self:GetVerticalScroll() or 0 end
    end
    self.box, self.child = box, child
    child:EnableMouse(true)
    child:SetScript("OnMouseUp", S(function()
        if not NP.edit:HasFocus() then
            NP.edit:SetFocus()
            NP.edit:SetCursorPosition(slen(NP:GetText()))
        end
    end))
    local eb = CreateFrame("EditBox", nil, child)
    self.edit = eb
    eb:SetMultiLine(true)
    eb:SetAutoFocus(false)
    pcall(eb.SetMaxLetters, eb, 0)
    pcall(eb.SetMaxBytes, eb, 0)
    SetFontFile(eb, self:DB().font, PtToPx(self:DB().size))
    eb:SetTextColor(0, 0, 0, 1)
    if eb.SetShadowOffset then eb:SetShadowOffset(0, 0) end
    pcall(eb.SetHighlightColor, eb, 0x31 / 255, 0x6a / 255, 0xc5 / 255)
    eb:SetText("")
    eb:SetScript("OnEscapePressed", function(self) self:ClearFocus() end)
    eb:SetScript("OnTextChanged", S(function(self, user)
        local t = self:GetText() or ""
        if not NP.loading then
            if NP.prevText and t ~= NP.prevText then NP:PushUndo(NP.prevText) end
            NP.dirty = (t ~= (NP.saved or ""))
        end
        NP.prevText = t
        NP:UpdateHeight()
    end))
    eb:SetScript("OnCursorChanged", S(function(self, x, y, w, h)
        NP:FollowCursor(x or 0, y or 0, h or 0)
        NP:UpdateStatus()
    end))
    eb:SetScript("OnTabPressed", S(function(self) self:Insert("    ") end))
    pcall(eb.SetScript, eb, "OnKeyDown", S(function(self, key)
        local ctrl = IsControlKeyDown and IsControlKeyDown()
        if key == "F5" then NP:InsertText(TimeDate())
        elseif key == "F3" then NP:FindNext()
        elseif ctrl and key == "Z" then NP:Undo()
        elseif ctrl and key == "S" then NP:Save()
        elseif ctrl and key == "A" then self:HighlightText()
        elseif ctrl and key == "F" then OpenDialog(findSpec)
        elseif ctrl and key == "G" and not NP:DB().wrap then OpenDialog(gotoSpec)
        elseif ctrl and key == "N" then NP:New()
        elseif ctrl and key == "O" then NP:Open()
        elseif ctrl and key == "P" then NP:NoPrinter()
        end
    end))
    eb:SetScript("OnSizeChanged", S(function() NP:UpdateHeight() end))
    if box.scrollFrame and box.scrollFrame.HookScript then
        box.scrollFrame:HookScript("OnSizeChanged", function() pcall(NP.Layout, NP) end)
        box.scrollFrame:HookScript("OnVerticalScroll", function() pcall(NP.UpdateHitRect, NP) end)
    end
    -- status bar
    local sb = CreateFrame("Frame", nil, body)
    sb.bg = Rect(sb, "BACKGROUND", 0, 0xec / 255, 0xe9 / 255, 0xd8 / 255)
    sb.bg:SetAllPoints(sb)
    sb.line = Rect(sb, "BORDER", 0, 0xac / 255, 0xa8 / 255, 0x99 / 255)
    sb.sep = Rect(sb, "BORDER", 1, 0xac / 255, 0xa8 / 255, 0x99 / 255)
    sb.text = Text(sb, "OVERLAY", 11)
    self.status = sb
end

function NP:UpdateHitRect()
    local eb, child, box = self.edit, self.child, self.box
    local sf = box and box.scrollFrame
    if not (eb and sf and sf.GetVerticalScroll) then return end
    local vs = sf:GetVerticalScroll() or 0
    local viewW, viewH = sf:GetWidth() or 0, sf:GetHeight() or 0
    local hs = self.hs or 0
    local ew, eh = eb:GetWidth() or 0, eb:GetHeight() or 0
    pcall(eb.SetHitRectInsets, eb, hs, max(0, ew - hs - viewW), max(0, vs), max(0, eh - vs - viewH))
    local ch = child:GetHeight() or 0
    pcall(child.SetHitRectInsets, child, 0, 0, max(0, vs), max(0, ch - vs - viewH))
end

function NP:UpdateHeight()
    local eb, child = self.edit, self.child
    if not eb or not child then return end
    local k = K(self.win)
    local sf = self.box.scrollFrame or self.box
    local viewH = sf:GetHeight() or 0
    local h = eb:GetHeight() or 0
    child:SetHeight(max(viewH, h + 4 * k, 1))
    self:UpdateHitRect()
end

function NP:FollowCursor(x, y, h)
    local box = self.box
    if not box or not box.GetScroll then return end
    local k = K(self.win)
    local sf = box.scrollFrame or box
    local viewH = sf:GetHeight() or 0
    local top = -y
    local bottom = top + max(h, 1)
    local cur = box:GetScroll()
    if top < cur then box:SetScroll(top)
    elseif bottom > cur + viewH then box:SetScroll(bottom - viewH + 2 * k) end
    -- no word wrap: scroll sideways with the caret
    if not self:DB().wrap then
        local viewW = sf:GetWidth() or 0
        local hs = self.hs or 0
        local margin = 40 * k
        if x > hs + viewW - 8 * k then hs = x - viewW + margin
        elseif x < hs then hs = max(0, x - margin) end
        if hs ~= (self.hs or 0) then
            self.hs = hs
            self.edit:ClearAllPoints()
            self.edit:SetPoint("TOPLEFT", self.child, "TOPLEFT", -hs, 0)
        end
    end
    self:UpdateHitRect()
end

function NP:UpdateStatus()
    local sb = self.status
    if not sb or not sb:IsShown() then return end
    local line, col = self:CursorLineCol()
    sb.text:SetText("   Ln " .. line .. ", Col " .. col)
end

function NP:Layout()
    if not self.body then return end
    local k = K(self.win)
    local db = self:DB()
    local body = self.body
    local one = OnePx(k)
    EdgesOn(body.edges, body, one)
    local showStatus = db.status and not db.wrap
    local sbH = showStatus and NP_STATUS_H * k or 0
    local sb = self.status
    sb:SetShown(showStatus)
    if showStatus then
        sb:ClearAllPoints()
        sb:SetPoint("BOTTOMLEFT", body, "BOTTOMLEFT", 0, 0)
        sb:SetPoint("BOTTOMRIGHT", body, "BOTTOMRIGHT", 0, 0)
        sb:SetHeight(sbH)
        sb.line:ClearAllPoints(); sb.line:SetPoint("TOPLEFT", sb); sb.line:SetPoint("TOPRIGHT", sb); sb.line:SetHeight(one)
        sb.sep:ClearAllPoints()
        sb.sep:SetPoint("TOPRIGHT", sb, "TOPRIGHT", -150 * k, -3 * k)
        sb.sep:SetPoint("BOTTOMRIGHT", sb, "BOTTOMRIGHT", -150 * k, 3 * k)
        sb.sep:SetWidth(one)
        XPFont(sb.text, 11)
        sb.text:ClearAllPoints()
        sb.text:SetPoint("LEFT", sb, "RIGHT", -148 * k, 0)
    end
    local box = self.box
    box:ClearAllPoints()
    box:SetPoint("TOPLEFT", body, "TOPLEFT", one, -one)
    box:SetPoint("BOTTOMRIGHT", body, "BOTTOMRIGHT", -one, one + sbH)
    local sf = box.scrollFrame or box
    local viewW = sf:GetWidth() or (NP_W * k)
    self.child:SetWidth(max(1, viewW))
    local eb = self.edit
    eb:SetTextInsets(3 * k, 3 * k, 1 * k, 1 * k)
    eb:ClearAllPoints()
    if db.wrap then
        self.hs = 0
        eb:SetPoint("TOPLEFT", self.child, "TOPLEFT", 0, 0)
        eb:SetWidth(max(10, viewW))
    else
        eb:SetPoint("TOPLEFT", self.child, "TOPLEFT", -(self.hs or 0), 0)
        eb:SetWidth(4000 * k)
    end
    self:UpdateHeight()
    self:UpdateStatus()
end

function NP:Show(arg)
    if not WMReady() then return end
    if not self.win then
        local ow, oh = OuterSize(NP_W, NP_H, true)
        self.win = ns.WM:CreateWindow{
            id = "notepad", title = "Untitled - Notepad", icon = Acc.ICON_NOTEPAD16,
            w = ow, h = oh, minW = 200, minH = 120, resizable = true, maximizable = true, taskbar = true,
            onClose = function(win)
                if NP.dirty then
                    NP:CheckSave(function() NP.dirty = false; win:Close(true) end)
                    return true
                end
                if NP.edit then NP.edit:ClearFocus() end
            end,
            onResize = function() pcall(NP.Layout, NP) end,
            onBlur = function() if NP.edit then NP.edit:ClearFocus() end end,
        }
        local wm = ns.WM
        if wm.MenuBar then
            local ok, err = pcall(wm.MenuBar, wm, self.win, self:Menu())
            if not ok then report(err) end
        end
        self:Build()
        self:SetDoc(nil, "")
    end
    local fresh = not self.win:IsOpen()
    self.win:Open()
    self.win:Focus()
    if fresh and not arg then self:SetDoc(nil, "") end
    if type(arg) == "string" and arg ~= "" then
        local name = sgsub(sgsub(sgsub(arg, "\"", ""), "^%s+", ""), "%s+$", "")
        name = name:match("([^\\/]+)$") or name
        if not sfind(name, "%.") then name = name .. ".txt" end
        if name ~= ".txt" then self:CheckSave(function() NP:OpenDoc(name) end) end
    end
    self:Layout()
    pcall(self.edit.SetFocus, self.edit)
end

---------------------------------------------------------------------------------------------------
---------------------------------------------------------------------------------------------------
-- CALCULATOR
---------------------------------------------------------------------------------------------------
---------------------------------------------------------------------------------------------------
local CA = {}
Acc.Calc = CA

local CA_W, CA_H = 256, 201
local BLUE, RED = { 0, 0, 1 }, { 1, 0, 0 }

-- key, label, x, y, w, h, colour
local CA_KEYS = {
    { "back", "Backspace", 55, 36, 62, 29, RED }, { "ce", "CE", 120, 36, 62, 29, RED }, { "c", "C", 185, 36, 62, 29, RED },
    { "mc", "MC", 9, 68, 36, 29, RED }, { "7", "7", 55, 68, 36, 29, BLUE }, { "8", "8", 94, 68, 36, 29, BLUE },
    { "9", "9", 133, 68, 36, 29, BLUE }, { "/", "/", 172, 68, 36, 29, RED }, { "sqrt", "sqrt", 211, 68, 36, 29, BLUE },
    { "mr", "MR", 9, 100, 36, 29, RED }, { "4", "4", 55, 100, 36, 29, BLUE }, { "5", "5", 94, 100, 36, 29, BLUE },
    { "6", "6", 133, 100, 36, 29, BLUE }, { "*", "*", 172, 100, 36, 29, RED }, { "%", "%", 211, 100, 36, 29, BLUE },
    { "ms", "MS", 9, 132, 36, 29, RED }, { "1", "1", 55, 132, 36, 29, BLUE }, { "2", "2", 94, 132, 36, 29, BLUE },
    { "3", "3", 133, 132, 36, 29, BLUE }, { "-", "-", 172, 132, 36, 29, RED }, { "inv", "1/x", 211, 132, 36, 29, BLUE },
    { "m+", "M+", 9, 164, 36, 29, RED }, { "0", "0", 55, 164, 36, 29, BLUE }, { "neg", "+/-", 94, 164, 36, 29, BLUE },
    { ".", ".", 133, 164, 36, 29, BLUE }, { "+", "+", 172, 164, 36, 29, RED }, { "=", "=", 211, 164, 36, 29, RED },
}

function CA:Reset()
    self.disp = "0"
    self.acc = nil
    self.op = nil
    self.newEntry = true
    self.lastOp, self.lastVal = nil, nil
    self.err = nil
end

local function Fmt(v)
    if v ~= v or v == math.huge or v == -math.huge then return nil end
    if v == 0 then return "0" end
    local s
    if abs(v) >= 1e16 or abs(v) < 1e-15 then
        s = sfmt("%.15e", v)
        local m, e = s:match("^(.-)e(.*)$")
        if m then
            m = sgsub(sgsub(m, "0+$", ""), "%.$", ".")
            local en = tonumber(e) or 0
            s = m .. "e" .. (en >= 0 and "+" or "-") .. abs(en)
        end
        return s
    end
    s = sfmt("%.16g", v)
    if sfind(s, "e") then
        s = sfmt("%.16f", v)
        s = sgsub(sgsub(s, "0+$", ""), "%.$", "")
    end
    return s
end

local function Group(int)
    local neg = ssub(int, 1, 1) == "-"
    if neg then int = ssub(int, 2) end
    local out = int:reverse():gsub("(%d%d%d)", "%1,"):reverse()
    if ssub(out, 1, 1) == "," then out = ssub(out, 2) end
    return (neg and "-" or "") .. out
end

function CA:DisplayText()
    if self.err then return self.err end
    local s = self.disp
    if sfind(s, "e") then return s end
    local int, frac = s:match("^(%-?%d*)%.?(%d*)$")
    if not int then return s end
    if self.grouping then int = Group(int) end
    if sfind(s, "%.") then return int .. "." .. frac end
    return int .. "."
end

function CA:Value() return tonumber(self.disp) or 0 end

function CA:SetValue(v)
    local s = Fmt(v)
    if not s then self.err = "Invalid input for function."; return end
    self.disp = s
end

local function Apply(op, a, b)
    if op == "+" then return a + b end
    if op == "-" then return a - b end
    if op == "*" then return a * b end
    if op == "/" then
        if b == 0 then return nil, "Cannot divide by zero." end
        return a / b
    end
    return b
end

function CA:Press(key)
    if self.err then
        if key == "c" or key == "ce" then self:Reset() end
        if key:match("^%d$") then self:Reset() else
            self:Paint(); return
        end
    end
    if key:match("^%d$") then
        if self.newEntry then self.disp = key; self.newEntry = false
        elseif #sgsub(self.disp, "[^%d]", "") < 32 then
            self.disp = (self.disp == "0") and key or (self.disp == "-0" and ("-" .. key) or (self.disp .. key))
        end
    elseif key == "." then
        if self.newEntry then self.disp = "0."; self.newEntry = false
        elseif not sfind(self.disp, "%.") and not sfind(self.disp, "e") then self.disp = self.disp .. "." end
    elseif key == "back" then
        if not self.newEntry then
            local d = ssub(self.disp, 1, -2)
            if d == "" or d == "-" then d = "0" end
            self.disp = d
        end
    elseif key == "ce" then
        self.disp = "0"; self.newEntry = true
    elseif key == "c" then
        self:Reset()
    elseif key == "neg" then
        if self.disp ~= "0" then
            if ssub(self.disp, 1, 1) == "-" then self.disp = ssub(self.disp, 2) else self.disp = "-" .. self.disp end
        end
    elseif key == "+" or key == "-" or key == "*" or key == "/" then
        if self.op and not self.newEntry then
            local r, e = Apply(self.op, self.acc or 0, self:Value())
            if not r then self.err = e; self:Paint() return end
            self.acc = r
            self:SetValue(r)
        else
            if not self.op or not self.newEntry then self.acc = self:Value() end
        end
        self.op = key
        self.newEntry = true
        self.lastOp = nil
    elseif key == "=" then
        local a, b, op
        if self.op then
            op = self.op
            b = self:Value()
            a = self.acc or 0
            self.lastOp, self.lastVal = op, b
        elseif self.lastOp then
            op, b, a = self.lastOp, self.lastVal, self:Value()
        end
        if op then
            local r, e = Apply(op, a, b)
            if not r then self.err = e; self:Paint() return end
            self:SetValue(r)
        end
        self.op, self.acc = nil, nil
        self.newEntry = true
    elseif key == "sqrt" then
        local v = self:Value()
        if v < 0 then self.err = "Invalid input for function." else self:SetValue(math.sqrt(v)) end
        self.newEntry = true
    elseif key == "inv" then
        local v = self:Value()
        if v == 0 then self.err = "Cannot divide by zero." else self:SetValue(1 / v) end
        self.newEntry = true
    elseif key == "%" then
        local v = self:Value()
        self:SetValue((self.acc or 0) * v / 100)
        self.newEntry = true
    elseif key == "mc" then self.mem = 0
    elseif key == "mr" then self:SetValue(self.mem or 0); self.newEntry = true
    elseif key == "ms" then self.mem = self:Value(); self.newEntry = true
    elseif key == "m+" then self.mem = (self.mem or 0) + self:Value(); self.newEntry = true
    end
    self:Paint()
end

function CA:Paint()
    if not self.dispText then return end
    self.dispText:SetText(self:DisplayText())
    self.memText:SetText((self.mem and self.mem ~= 0) and "M" or "")
end

function CA:Menu()
    return {
        { "Edit", {
            { "Copy", function() Acc.clipboard = CA:DisplayText() end, shortcut = "Ctrl+C" },
            { "Paste", function()
                local v = tonumber((sgsub(Acc.clipboard or "", ",", "")))
                if v then CA:SetValue(v); CA.newEntry = true; CA:Paint() end
            end, shortcut = "Ctrl+V", disabled = function() return tonumber((sgsub(Acc.clipboard or "", ",", ""))) == nil end },
        } },
        { "View", {
            { "Standard", function() end, checked = true, radio = true },
            { "Scientific", function() end, disabled = true },
            "-",
            { "Digit grouping", function() CA.grouping = not CA.grouping; CA:Paint() end, checked = function() return CA.grouping end },
        } },
        { "Help", {
            { "Help Topics", function()
                MessageBox("Calculator Help", "Click the calculator buttons to perform calculations.\nMC, MR, MS and M+ use the memory; the M box shows a stored number.", "info", { "OK" })
            end },
            "-",
            { "About Calculator", function() Acc:About("Calculator", Acc.ICON_CALC32) end },
        } },
    }
end

function CA:Build()
    local c = self.win.content
    local body = CreateFrame("Frame", nil, c)
    body:SetAllPoints(c)
    self.body = body
    -- display: a white, right-aligned edit-style box
    local d = CreateFrame("Frame", nil, body)
    d.bg = Rect(d, "BACKGROUND", 0, 1, 1, 1); d.bg:SetAllPoints(d)
    d.edges = Edges(d, "BORDER", 0x7f / 255, 0x9d / 255, 0xb9 / 255)
    self.dispText = Text(d, "OVERLAY", 11)
    self.dispText:SetJustifyH("RIGHT")
    self.dispBox = d
    -- memory indicator: a sunken empty square
    local m = CreateFrame("Frame", nil, body)
    m.edges = Edges(m, "BORDER", 0x7f / 255, 0x9d / 255, 0xb9 / 255)
    self.memText = Text(m, "OVERLAY", 11)
    self.memBox = m
    self.buttons = {}
    for _, kdef in ipairs(CA_KEYS) do
        local key = kdef[1]
        local b = Button(body, kdef[2], kdef[5], kdef[6], function() CA:Press(key) end)
        local label = b.label or (b.GetFontString and b:GetFontString())
        if label then label:SetTextColor(kdef[7][1], kdef[7][2], kdef[7][3], 1) end
        -- keep the colour when the WM button repaints (it resets the label to black)
        if b.Paint then
            local paint = b.Paint
            b.Paint = function(self, ...)
                paint(self, ...)
                if self.label then self.label:SetTextColor(kdef[7][1], kdef[7][2], kdef[7][3], 1) end
            end
            pcall(b.Paint, b)
        end
        b.def = kdef
        self.buttons[#self.buttons + 1] = b
    end
end

function CA:Layout()
    if not self.body then return end
    local k = K(self.win)
    local body = self.body
    local one = OnePx(k)
    Place(self.dispBox, body, 9, 6, 238, 21, k)
    EdgesOn(self.dispBox.edges, self.dispBox, one)
    XPFont(self.dispText, 11)
    self.dispText:ClearAllPoints()
    self.dispText:SetPoint("RIGHT", self.dispBox, "RIGHT", -5 * k, 0)
    Place(self.memBox, body, 12, 38, 28, 25, k)
    EdgesOn(self.memBox.edges, self.memBox, one)
    self.memText:ClearAllPoints()
    self.memText:SetPoint("CENTER", self.memBox, "CENTER", 0, 0)
    for _, b in ipairs(self.buttons) do
        local d = b.def
        Place(b, body, d[3], d[4], d[5], d[6], k)
    end
    self:Paint()
end

function CA:Show()
    if not WMReady() then return end
    if not self.win then
        local ow, oh = OuterSize(CA_W, CA_H, true)
        self.win = ns.WM:CreateWindow{
            id = "calc", title = "Calculator", icon = Acc.ICON_CALC16, w = ow, h = oh,
            resizable = false, maximizable = false, taskbar = true,
            onResize = function() pcall(CA.Layout, CA) end,
        }
        local wm = ns.WM
        if wm.MenuBar then
            local ok, err = pcall(wm.MenuBar, wm, self.win, self:Menu())
            if not ok then report(err) end
        end
        self:Reset()
        self:Build()
    end
    self.win:Open()
    self.win:Focus()
    FitClient(self.win, CA_W, CA_H)
    self:Layout()
end

---------------------------------------------------------------------------------------------------
---------------------------------------------------------------------------------------------------
-- COMMAND PROMPT
---------------------------------------------------------------------------------------------------
---------------------------------------------------------------------------------------------------
local CMD = {}
Acc.Cmd = CMD

local CMD_W, CMD_H = 660, 330
local CMD_FONT = 12
local CMD_MAX = 250
local PALETTE = {
    ["0"] = { 0, 0, 0 }, ["1"] = { 0, 0, 0.5 }, ["2"] = { 0, 0.5, 0 }, ["3"] = { 0, 0.5, 0.5 },
    ["4"] = { 0.5, 0, 0 }, ["5"] = { 0.5, 0, 0.5 }, ["6"] = { 0.5, 0.5, 0 }, ["7"] = { 0.75, 0.75, 0.75 },
    ["8"] = { 0.5, 0.5, 0.5 }, ["9"] = { 0, 0, 1 }, A = { 0, 1, 0 }, B = { 0, 1, 1 },
    C = { 1, 0, 0 }, D = { 1, 0, 1 }, E = { 1, 1, 0 }, F = { 1, 1, 1 },
}

-- the virtual C: drive. dirs: name -> node; files: name -> size (or function returning text)
local function Dir(children) return { dir = true, kids = children or {} } end
local function File(size, text) return { size = size, text = text } end

local function BuildFS()
    local name = PlayerName()
    local fs = Dir({
        ["AUTOEXEC.BAT"] = File(0), ["boot.ini"] = File(211, "[boot loader]\ntimeout=30\ndefault=multi(0)disk(0)rdisk(0)partition(1)\\WINDOWS\n[operating systems]\nmulti(0)disk(0)rdisk(0)partition(1)\\WINDOWS=\"Microsoft Windows XP Professional\" /fastdetect"),
        ["CONFIG.SYS"] = File(0), ["IO.SYS"] = File(0), ["MSDOS.SYS"] = File(0), ["pagefile.sys"] = File(805306368),
        ["Documents and Settings"] = Dir({
            [name] = Dir({
                ["Desktop"] = Dir({ ["World of Warcraft.lnk"] = File(1529), ["Minesweeper.lnk"] = File(1325) }),
                ["Favorites"] = Dir({ ["Links"] = Dir(), ["MSN.com.url"] = File(232), ["Thottbot.url"] = File(118), ["Allakhazam.url"] = File(121) }),
                ["My Documents"] = Dir({ ["My Music"] = Dir(), ["My Pictures"] = Dir() }),
                ["Start Menu"] = Dir({ ["Programs"] = Dir() }),
                ["World of Warcraft"] = Dir({ ["Screenshots"] = Dir(), ["WTF"] = Dir(), ["macros-cache.txt"] = File(4096) }),
                ["NTUSER.DAT"] = File(524288),
            }),
            ["All Users"] = Dir({ ["Desktop"] = Dir(), ["Documents"] = Dir(), ["Start Menu"] = Dir() }),
        }),
        ["Program Files"] = Dir({
            ["World of Warcraft"] = Dir({
                ["Data"] = Dir(), ["Interface"] = Dir({ ["AddOns"] = Dir({ ["RetroCRT"] = Dir() }) }), ["WTF"] = Dir(),
                ["Screenshots"] = Dir(), ["Logs"] = Dir(), ["Wow.exe"] = File(7618560), ["Launcher.exe"] = File(1245184),
                ["Repair.exe"] = File(970752), ["realmlist.wtf"] = File(32, "set realmlist logon.worldofwarcraft.com"),
                ["Readme.txt"] = File(41213, "World of Warcraft\n\nThank you for playing World of Warcraft!"),
            }),
            ["Internet Explorer"] = Dir({ ["iexplore.exe"] = File(93184) }),
            ["MSN Messenger"] = Dir({ ["msnmsgr.exe"] = File(5013504) }),
            ["Windows Media Player"] = Dir({ ["wmplayer.exe"] = File(73216) }),
            ["Common Files"] = Dir(), ["Outlook Express"] = Dir(), ["Winamp"] = Dir({ ["winamp.exe"] = File(1011712) }),
        }),
        ["WINDOWS"] = Dir({
            ["system32"] = Dir({ ["calc.exe"] = File(114688), ["cmd.exe"] = File(388608), ["notepad.exe"] = File(69120),
                ["winmine.exe"] = File(119808), ["sol.exe"] = File(56832), ["mspaint.exe"] = File(344064),
                ["drivers"] = Dir({ ["etc"] = Dir({ ["hosts"] = File(734, "127.0.0.1       localhost") }) }) }),
            ["Fonts"] = Dir(), ["Media"] = Dir({ ["Windows XP Startup.wav"] = File(424644), ["tada.wav"] = File(171100) }),
            ["Web"] = Dir({ ["Wallpaper"] = Dir({ ["Bliss.bmp"] = File(1440054) }) }),
            ["explorer.exe"] = File(1033728), ["notepad.exe"] = File(69120), ["regedit.exe"] = File(146432),
        }),
    })
    return fs, name
end

function CMD:Home() return "C:\\Documents and Settings\\" .. (self.user or PlayerName()) end

-- path string -> list of parts (without "C:")
local function Split(path)
    local parts = {}
    for p in path:gmatch("[^\\]+") do parts[#parts + 1] = p end
    return parts
end

function CMD:Resolve(path)
    path = sgsub(path or "", "/", "\\")
    path = sgsub(path, "\"", "")
    local parts
    if path:match("^[cC]:") then
        path = ssub(path, 3)
        if ssub(path, 1, 1) ~= "\\" then parts = Split(ssub(self.cwd, 3)); for _, p in ipairs(Split(path)) do parts[#parts + 1] = p end
        else parts = Split(path) end
    elseif ssub(path, 1, 1) == "\\" then
        parts = Split(path)
    else
        parts = Split(ssub(self.cwd, 3))
        for _, p in ipairs(Split(path)) do parts[#parts + 1] = p end
    end
    -- normalise . and .. and case
    local out, node = {}, self.fs
    local nodes = { self.fs }
    for _, p in ipairs(parts) do
        if p == "." then
        elseif p == ".." then
            if #out > 0 then tremove(out); tremove(nodes) end
            node = nodes[#nodes]
        else
            if not node or not node.dir then return nil end
            local found, fname
            for n, child in pairs(node.kids) do
                if slower(n) == slower(p) then found, fname = child, n break end
            end
            if not found then return nil end
            out[#out + 1] = fname
            node = found
            nodes[#nodes + 1] = node
        end
    end
    return node, "C:\\" .. concat(out, "\\")
end

function CMD:Docs()
    -- My Documents = Notepad's saved documents
    local node = self:Resolve(self:Home() .. "\\My Documents")
    if node and node.dir then
        for n, c in pairs(node.kids) do if c.notepad then node.kids[n] = nil end end
        local db = ns.db and ns.db.notepad
        if type(db) == "table" and type(db.docs) == "table" then
            for n, d in pairs(db.docs) do
                if type(d) == "table" then node.kids[n] = { size = slen(d.text or ""), text = d.text or "", notepad = true, t = d.t } end
            end
        end
    end
end

function CMD:Print(text)
    text = tostring(text or "")
    for line in (text .. "\n"):gmatch("(.-)\n") do
        self.lines[#self.lines + 1] = line
    end
    while #self.lines > CMD_MAX do tremove(self.lines, 1) end
    self.outDirty = true
    if not self.batch then self:Refresh() end
end

function CMD:Prompt() return self.cwd .. ">" end

local function DateStr()
    return date("%a ") .. date("%m/%d/%Y")
end
local function TimeStr()
    return date("%H:%M:%S") .. ".00"
end

local function Pad(s, n) s = tostring(s); if #s >= n then return s end return s .. srep(" ", n - #s) end
local function LPad(s, n) s = tostring(s); if #s >= n then return s end return srep(" ", n - #s) .. s end
local function Commas(n) return Group(tostring(floor(n))) end

local APPS = {
    notepad = "notepad", ["notepad.exe"] = "notepad", calc = "calc", ["calc.exe"] = "calc",
    winmine = "winmine", ["winmine.exe"] = "winmine", minesweeper = "winmine", sol = "sol", ["sol.exe"] = "sol",
    solitaire = "sol", mspaint = "mspaint", ["mspaint.exe"] = "mspaint", pbrush = "mspaint", paint = "mspaint",
    iexplore = "iexplore", ["iexplore.exe"] = "iexplore", explorer = "iexplore", msnmsgr = "msnmsgr",
    ["msnmsgr.exe"] = "msnmsgr", msn = "msnmsgr", wmplayer = "wmplayer", ["wmplayer.exe"] = "wmplayer",
    mplayer2 = "wmplayer", cmd = "cmd", ["cmd.exe"] = "cmd", wscui = "wscui", ["wscui.cpl"] = "wscui",
    sndvol32 = "sndvol32",
}

local function Launch(id, arg)
    local wm = ns.WM
    if not (wm and wm.Launch) then return false end
    if wm.IsAppAvailable and not wm:IsAppAvailable(id) then return false end
    return wm:Launch(id, arg)
end

local COMMANDS = {}
local HELP = {
    { "CD", "Displays the name of or changes the current directory." },
    { "CHDIR", "Displays the name of or changes the current directory." },
    { "CLS", "Clears the screen." },
    { "CMD", "Starts a new instance of the Windows command interpreter." },
    { "COLOR", "Sets the default console foreground and background colors." },
    { "DATE", "Displays or sets the date." },
    { "DIR", "Displays a list of files and subdirectories in a directory." },
    { "ECHO", "Displays messages, or turns command echoing on or off." },
    { "EXIT", "Quits the CMD.EXE program (command interpreter)." },
    { "HELP", "Provides Help information for Windows commands." },
    { "HOSTNAME", "Prints the name of the current host." },
    { "IPCONFIG", "Displays the IP network configuration." },
    { "PING", "Sends ICMP echo requests to a network host." },
    { "SHUTDOWN", "Allows proper local or remote shutdown of machine." },
    { "START", "Starts a separate window to run a specified program or command." },
    { "SYSTEMINFO", "Displays machine specific properties and configuration." },
    { "TASKLIST", "Displays all currently running tasks including services." },
    { "TIME", "Displays or sets the system time." },
    { "TITLE", "Sets the window title for a CMD.EXE session." },
    { "TREE", "Graphically displays the directory structure of a drive or path." },
    { "TYPE", "Displays the contents of a text file." },
    { "VER", "Displays the Windows version." },
    { "WHOAMI", "Displays the current domain and user name." },
    { "WOW", "Displays information about your World of Warcraft character." },
    { "PLAYED", "Displays the time played on this character." },
    { "/<command>", "Puts a slash command into the chat box (press ENTER there to run it)." },
}

COMMANDS.help = function(self)
    self:Print("For more information on a specific command, type HELP command-name")
    for _, h in ipairs(HELP) do self:Print(Pad(h[1], 11) .. h[2]) end
end

COMMANDS.ver = function(self)
    self:Print("")
    self:Print("Microsoft Windows XP [Version 5.1.2600]")
end

COMMANDS.cls = function(self)
    self.lines = {}
    self:Refresh()
end

COMMANDS.echo = function(self, args)
    if args == "" then self:Print("ECHO is on.") elseif slower(args) == "off" or slower(args) == "on" then
    else self:Print(args) end
end
COMMANDS["echo."] = function(self) self:Print("") end

COMMANDS.date = function(self) self:Print("The current date is: " .. DateStr()) end
COMMANDS.time = function(self) self:Print("The current time is: " .. TimeStr()) end

COMMANDS.cd = function(self, args)
    if args == "" then self:Print(self.cwd) return end
    if args:match("^/[dD]%s+") then args = args:gsub("^/[dD]%s+", "") end
    local node, path = self:Resolve(args)
    if not node or not node.dir then
        self:Print("The system cannot find the path specified.")
        return
    end
    self.cwd = (path == "C:\\") and "C:\\" or path
end
COMMANDS.chdir = COMMANDS.cd

local function Stamp(t)
    if type(t) == "number" and t > 0 then
        local h = tonumber(date("%H", t)) or 0
        local suf = h >= 12 and "PM" or "AM"
        h = h % 12; if h == 0 then h = 12 end
        return date("%m/%d/%Y", t) .. "  " .. sfmt("%02d", h) .. ":" .. date("%M", t) .. " " .. suf
    end
    return "08/23/2001  02:00 PM"
end

COMMANDS.dir = function(self, args)
    self:Docs()
    local target = args:gsub("/%a+", ""):gsub("^%s+", ""):gsub("%s+$", "")
    local node, path = self:Resolve(target ~= "" and target or ".")
    if not node then self:Print("File Not Found") return end
    self:Print(" Volume in drive C has no label.")
    self:Print(" Volume Serial Number is 1C4F-0B3A")
    self:Print("")
    self:Print(" Directory of " .. path)
    self:Print("")
    local names = {}
    if node.dir then for n in pairs(node.kids) do names[#names + 1] = n end else names = { path:match("([^\\]+)$") } end
    table.sort(names, function(a, b) return slower(a) < slower(b) end)
    local files, dirs, bytes = 0, 0, 0
    self.batch = true
    if node.dir and path ~= "C:\\" then
        self:Print(Stamp() .. "    <DIR>          .")
        self:Print(Stamp() .. "    <DIR>          ..")
        dirs = dirs + 2
    end
    for _, n in ipairs(names) do
        local c = node.dir and node.kids[n] or node
        if c.dir then
            self:Print(Stamp(c.t) .. "    <DIR>          " .. n)
            dirs = dirs + 1
        else
            self:Print(Stamp(c.t) .. " " .. LPad(Commas(c.size or 0), 17) .. " " .. n)
            files = files + 1
            bytes = bytes + (c.size or 0)
        end
    end
    self:Print(LPad(files, 16) .. " File(s) " .. LPad(Commas(bytes), 14) .. " bytes")
    self:Print(LPad(dirs, 16) .. " Dir(s)  " .. LPad("13,370,421,248", 14) .. " bytes free")
    self.batch = false
    self:Refresh()
end

COMMANDS.tree = function(self, args)
    local node, path = self:Resolve(args ~= "" and args or ".")
    if not node or not node.dir then self:Print("Invalid path - " .. args) return end
    self.batch = true
    self:Print("Folder PATH listing")
    self:Print("Volume serial number is 1C4F-0B3A")
    self:Print(path)
    local count = 0
    local function walk(n, prefix)
        local names = {}
        for name, c in pairs(n.kids) do if c.dir then names[#names + 1] = name end end
        table.sort(names, function(a, b) return slower(a) < slower(b) end)
        for i, name in ipairs(names) do
            count = count + 1
            if count > 200 then return end
            local last = (i == #names)
            self:Print(prefix .. (last and "\\---" or "+---") .. name)
            walk(n.kids[name], prefix .. (last and "    " or "|   "))
        end
    end
    walk(node, "")
    if count == 0 then self:Print("No subfolders exist") end
    self:Print("")
    self.batch = false
    self:Refresh()
end

COMMANDS.type = function(self, args)
    self:Docs()
    if args == "" then self:Print("The syntax of the command is incorrect.") return end
    local node = self:Resolve(args)
    if not node then self:Print("The system cannot find the file specified.") return end
    if node.dir then self:Print("Access is denied.") return end
    if node.text then self:Print(node.text) else self:Print("") end
end

COMMANDS.color = function(self, args)
    args = supper(args or "")
    if args == "" then args = "07" end
    if #args == 1 then args = "0" .. args end
    local bg, fg = PALETTE[ssub(args, 1, 1)], PALETTE[ssub(args, 2, 2)]
    if not bg or not fg or ssub(args, 1, 1) == ssub(args, 2, 2) then
        self:Print("Sets the default console foreground and background colors.")
        self:Print("")
        self:Print("COLOR [attr]")
        self:Print("")
        self:Print("  attr        Specifies color attribute of console output")
        self:Print("")
        self:Print("    0 = Black       8 = Gray")
        self:Print("    1 = Blue        9 = Light Blue")
        self:Print("    2 = Green       A = Light Green")
        self:Print("    3 = Aqua        B = Light Aqua")
        self:Print("    4 = Red         C = Light Red")
        self:Print("    5 = Purple      D = Light Purple")
        self:Print("    6 = Yellow      E = Light Yellow")
        self:Print("    7 = White       F = Bright White")
        return
    end
    self.bg, self.fg = bg, fg
    self:Colors()
end

COMMANDS.title = function(self, args) if self.win then self.win:SetTitle(args ~= "" and args or "C:\\WINDOWS\\system32\\cmd.exe") end end

COMMANDS.exit = function(self) if self.win then self.win:Close() end end

COMMANDS.cmd = function(self)
    self:Print("Microsoft Windows XP [Version 5.1.2600]")
    self:Print("(C) Copyright 1985-2001 Microsoft Corp.")
end

COMMANDS.hostname = function(self) self:Print("WOW-" .. supper((api(GetRealmName) or "AZEROTH"):gsub("[^%w]", ""))) end

COMMANDS.whoami = function(self) self:Print(slower((api(GetRealmName) or "azeroth"):gsub("[^%w]", "")) .. "\\" .. slower(self.user)) end

COMMANDS.ipconfig = function(self, args)
    local all = slower(args or ""):find("/all") ~= nil
    self.batch = true
    self:Print("")
    self:Print("Windows IP Configuration")
    self:Print("")
    if all then
        self:Print("        Host Name . . . . . . . . . . . . : " .. slower(self.user) .. "-pc")
        self:Print("        Primary Dns Suffix  . . . . . . . : ")
        self:Print("        Node Type . . . . . . . . . . . . : Unknown")
        self:Print("        IP Routing Enabled. . . . . . . . : No")
        self:Print("")
    end
    self:Print("Ethernet adapter Local Area Connection:")
    self:Print("")
    self:Print("        Connection-specific DNS Suffix  . : ")
    if all then
        self:Print("        Description . . . . . . . . . . . : Realtek RTL8139 Family PCI Fast Ethernet NIC")
        self:Print("        Physical Address. . . . . . . . . : 00-0C-6E-4A-2B-1F")
        self:Print("        Dhcp Enabled. . . . . . . . . . . : Yes")
    end
    self:Print("        IP Address. . . . . . . . . . . . : 192.168.0.100")
    self:Print("        Subnet Mask . . . . . . . . . . . : 255.255.255.0")
    self:Print("        Default Gateway . . . . . . . . . : 192.168.0.1")
    if all then
        self:Print("        DNS Servers . . . . . . . . . . . : 192.168.0.1")
    end
    self.batch = false
    self:Refresh()
end

local HOSTS = {
    ["localhost"] = "127.0.0.1", ["127.0.0.1"] = "127.0.0.1", ["google.com"] = "64.233.187.99",
    ["www.google.com"] = "64.233.187.99", ["microsoft.com"] = "207.46.130.108", ["www.microsoft.com"] = "207.46.130.108",
    ["msn.com"] = "207.68.172.246", ["www.msn.com"] = "207.68.172.246", ["worldofwarcraft.com"] = "12.129.242.40",
    ["www.worldofwarcraft.com"] = "12.129.242.40", ["us.logon.worldofwarcraft.com"] = "12.129.206.130",
    ["logon.worldofwarcraft.com"] = "12.129.206.130", ["blizzard.com"] = "12.129.242.20", ["thottbot.com"] = "66.150.165.20",
}

COMMANDS.ping = function(self, args)
    local host = (args or ""):match("^%s*(%S+)")
    if not host or host:sub(1, 1) == "-" then
        self:Print("")
        self:Print("Usage: ping [-t] [-a] [-n count] [-l size] [-f] [-i TTL] [-v TOS]")
        self:Print("            [-r count] [-s count] [[-j host-list] | [-k host-list]]")
        self:Print("            [-w timeout] target_name")
        return
    end
    local ip = HOSTS[slower(host)]
    if not ip then
        if host:match("^%d+%.%d+%.%d+%.%d+$") then ip = host
        elseif host:find("%.") then
            local h = 0
            for i = 1, #host do h = (h * 31 + host:byte(i)) % 16777216 end
            ip = sfmt("%d.%d.%d.%d", 64 + h % 150, floor(h / 256) % 256, floor(h / 65536) % 256, 1 + h % 254)
        else
            self:Print("Ping request could not find host " .. host .. ". Please check the name and try again.")
            return
        end
    end
    local local_ = ip == "127.0.0.1"
    self:Print("")
    self:Print("Pinging " .. (ip ~= host and (host .. " [" .. ip .. "]") or ip) .. " with 32 bytes of data:")
    self:Print("")
    self.busy = true
    local times = {}
    local n = 0
    local function one()
        if not CMD.win or not CMD.win:IsOpen() then CMD.busy = false return end
        n = n + 1
        local ms
        if local_ then ms = 0 else
            local _, _, home, world = api(GetNetStats)
            ms = tonumber(world) or tonumber(home) or 40
            ms = max(1, floor(ms * (0.85 + math.random() * 0.3)))
        end
        times[#times + 1] = ms
        CMD:Print("Reply from " .. ip .. ": bytes=32 time" .. (ms < 1 and "<1" or ("=" .. ms)) .. "ms TTL=" .. (local_ and 128 or 53))
        if n < 4 then
            if C_Timer and C_Timer.After then C_Timer.After(1, function() pcall(one) end) else one() end
        else
            local mn, mx, sum = 1e9, 0, 0
            for _, t in ipairs(times) do mn = min(mn, t); mx = max(mx, t); sum = sum + t end
            CMD:Print("")
            CMD:Print("Ping statistics for " .. ip .. ":")
            CMD:Print("    Packets: Sent = 4, Received = 4, Lost = 0 (0% loss),")
            CMD:Print("Approximate round trip times in milli-seconds:")
            CMD:Print("    Minimum = " .. mn .. "ms, Maximum = " .. mx .. "ms, Average = " .. floor(sum / 4 + 0.5) .. "ms")
            CMD.busy = false
            CMD:Print("")
            CMD:PromptLine()
        end
    end
    if C_Timer and C_Timer.After then C_Timer.After(1, function() pcall(one) end) else one() end
end

COMMANDS.tasklist = function(self)
    local mem = 0
    if collectgarbage then mem = floor((collectgarbage("count") or 0)) end
    local rows = {
        { "System Idle Process", 0, "28 K" }, { "System", 4, "236 K" }, { "smss.exe", 548, "388 K" },
        { "csrss.exe", 612, "4,148 K" }, { "winlogon.exe", 636, "2,944 K" }, { "services.exe", 680, "3,524 K" },
        { "lsass.exe", 692, "1,500 K" }, { "svchost.exe", 852, "4,792 K" }, { "explorer.exe", 1520, "21,816 K" },
        { "msnmsgr.exe", 1712, "18,244 K" }, { "Wow.exe", 2040, Commas(812000 + mem) .. " K" },
        { "cmd.exe", 2116, "1,512 K" }, { "tasklist.exe", 3020, "4,268 K" },
    }
    self.batch = true
    self:Print("")
    self:Print("Image Name                   PID Session Name     Session#    Mem Usage")
    self:Print("========================= ====== ================ ======== ============")
    for _, r in ipairs(rows) do
        self:Print(Pad(r[1], 25) .. " " .. LPad(r[2], 6) .. " " .. Pad("Console", 16) .. " " .. LPad("0", 8) .. " " .. LPad(r[3], 12))
    end
    self.batch = false
    self:Refresh()
end

COMMANDS.systeminfo = function(self)
    local v, b = api(GetBuildInfo)
    self.batch = true
    self:Print("")
    self:Print("Host Name:                 " .. supper(self.user) .. "-PC")
    self:Print("OS Name:                   Microsoft Windows XP Professional")
    self:Print("OS Version:                5.1.2600 Service Pack 2 Build 2600")
    self:Print("OS Manufacturer:           Microsoft Corporation")
    self:Print("Registered Owner:          " .. self.user)
    self:Print("System Manufacturer:       Dell Computer Corporation")
    self:Print("System Model:              Dimension 4600")
    self:Print("Processor(s):              1 Processor(s) Installed.")
    self:Print("                           [01]: x86 Family 15 Model 2 Stepping 9 GenuineIntel ~2793 Mhz")
    self:Print("Total Physical Memory:     511 MB")
    self:Print("Game Version:              World of Warcraft " .. tostring(v or "1.12.1") .. " (" .. tostring(b or "5875") .. ")")
    local fps = api(GetFramerate)
    if fps then self:Print("Frame Rate:                " .. floor(fps + 0.5) .. " fps") end
    self.batch = false
    self:Refresh()
end

COMMANDS.shutdown = function(self)
    self:Print("Access is denied. You are still logged in to World of Warcraft.")
end

COMMANDS.format = function(self, args)
    self:Print("The type of the file system is NTFS.")
    self:Print("")
    self:Print("WARNING, ALL DATA ON NON-REMOVABLE DISK")
    self:Print("DRIVE " .. supper(args ~= "" and args or "C:") .. " WILL BE LOST!")
    self:Print("Proceed with Format (Y/N)? n")
    self:Print("Nice try. Your epics are safe.")
end

local function Denied(self) self:Print("Access is denied.") end
COMMANDS.del, COMMANDS.erase, COMMANDS.rd, COMMANDS.rmdir, COMMANDS.md, COMMANDS.mkdir = Denied, Denied, Denied, Denied, Denied, Denied
COMMANDS.copy, COMMANDS.move, COMMANDS.ren, COMMANDS.rename, COMMANDS.attrib = Denied, Denied, Denied, Denied, Denied
COMMANDS.regedit = Denied

COMMANDS.start = function(self, args)
    local prog, rest = sgsub(args or "", "\"", ""):match("^%s*(%S+)%s*(.*)$")
    if not prog then Launch("cmd") return end
    local id = APPS[slower(prog)]
    if not id and prog:match("^https?://") then id, rest = "iexplore", prog end
    if not id and prog:match("^www%.") then id, rest = "iexplore", "http://" .. prog end
    if not id or not Launch(id, rest ~= "" and rest or nil) then
        self:Print("The system cannot find the file " .. prog .. ".")
    end
end

local function Money()
    local m = api(GetMoney)
    if type(m) ~= "number" then return "unknown" end
    return floor(m / 10000) .. "g " .. floor(m / 100) % 100 .. "s " .. m % 100 .. "c"
end

COMMANDS.wow = function(self)
    local name = self.user
    local lvl = api(UnitLevel, "player")
    local race = api(UnitRace, "player")
    local class = api(UnitClass, "player")
    local zone = api(GetZoneText) or api(GetRealZoneText)
    local realm = api(GetRealmName)
    self.batch = true
    self:Print("")
    self:Print(" __        __         _     _          __  __        __             __ _")
    self:Print(" \\ \\      / /__  _ __| | __| |   ___  / _| \\ \\      / /_ _ _ __ ___ _ __ __ _ / _| |_")
    self:Print("  \\ \\ /\\ / / _ \\| '__| |/ _` |  / _ \\| |_   \\ \\ /\\ / / _` | '__/ __| '__/ _` | |_| __|")
    self:Print("   \\ V  V / (_) | |  | | (_| | | (_) |  _|   \\ V  V / (_| | | | (__| | | (_| |  _| |_")
    self:Print("    \\_/\\_/ \\___/|_|  |_|\\__,_|  \\___/|_|      \\_/\\_/ \\__,_|_|  \\___|_|  \\__,_|_|  \\__|")
    self:Print("")
    self:Print("  Character : " .. name .. (realm and (" - " .. realm) or ""))
    if lvl then self:Print("  Level     : " .. lvl .. " " .. tostring(race or "") .. " " .. tostring(class or "")) end
    if zone then self:Print("  Location  : " .. zone) end
    self:Print("  Gold      : " .. Money())
    local hp, hpm = api(UnitHealth, "player"), api(UnitHealthMax, "player")
    if type(hp) == "number" and type(hpm) == "number" then self:Print("  Health    : " .. hp .. " / " .. hpm) end
    self:Print("")
    self.batch = false
    self:Refresh()
end

COMMANDS.gold = function(self) self:Print(Money()) end
COMMANDS.fps = function(self)
    local fps = api(GetFramerate)
    self:Print("Frame rate: " .. (fps and floor(fps + 0.5) or "?") .. " fps")
end
COMMANDS.netstat = function(self)
    local _, _, home, world = api(GetNetStats)
    self:Print("")
    self:Print("Active Connections")
    self:Print("")
    self:Print("  Proto  Local Address          Foreign Address        State")
    self:Print("  TCP    " .. Pad(slower(self.user) .. "-pc:1119", 22) .. " " .. Pad("logon.battle.net:3724", 22) .. " ESTABLISHED")
    self:Print("  TCP    " .. Pad(slower(self.user) .. "-pc:3724", 22) .. " " .. Pad("realm.worldofwarcraft.com:8085", 22) .. " ESTABLISHED")
    if home then self:Print("") self:Print("  Latency: home " .. tostring(home) .. " ms, world " .. tostring(world) .. " ms") end
end
COMMANDS.played = function(self)
    if not RequestTimePlayed then self:Print("'played' is not available.") return end
    self.waitPlayed = true
    self:Print("Querying the realm server...")
    pcall(RequestTimePlayed)
end
COMMANDS["/played"] = COMMANDS.played
COMMANDS.matrix = function(self) COMMANDS.color(self, "0a"); self:Print("Wake up, " .. self.user .. "...") end
COMMANDS.leeroy = function(self) self:Print("LEEEEEEEROOOOOOOOY JENKINS!") self:Print("At least I have chicken.") end
COMMANDS.hogger = function(self) self:Print("Hogger is not recognized as an internal or external threat.") end
COMMANDS.whisper = function(self) self:Print("Use MSN Messenger, it's 2004.") end

local function FmtPlayed(sec)
    sec = floor(tonumber(sec) or 0)
    local d = floor(sec / 86400); sec = sec % 86400
    local h = floor(sec / 3600); sec = sec % 3600
    local m = floor(sec / 60); sec = sec % 60
    return d .. " days, " .. h .. " hours, " .. m .. " minutes, " .. sec .. " seconds"
end

local playedEv = CreateFrame("Frame")
pcall(playedEv.RegisterEvent, playedEv, "TIME_PLAYED_MSG")
playedEv:SetScript("OnEvent", function(_, _, total, level)
    if not CMD.waitPlayed then return end
    CMD.waitPlayed = false
    if issecret(total) or issecret(level) then return end
    pcall(function()
        CMD:Print("Total time played: " .. FmtPlayed(total))
        CMD:Print("Time played this level: " .. FmtPlayed(level))
        CMD:Print("")
        CMD:PromptLine()
    end)
end)

local function OpenChat(text)
    local fn = ChatFrame_OpenChat
    if type(fn) ~= "function" and type(ChatFrameUtil) == "table" then fn = ChatFrameUtil.OpenChat end
    if type(fn) ~= "function" then return false end
    return pcall(fn, text)
end

function CMD:Exec(line)
    line = sgsub(sgsub(line or "", "^%s+", ""), "%s+$", "")
    self:Print(self:Prompt() .. line)
    if line == "" then self:PromptLine() return end
    self.history[#self.history + 1] = line
    if #self.history > 50 then tremove(self.history, 1) end
    self.histIdx = nil
    if ssub(line, 1, 1) == "/" and slower(line) ~= "/played" then
        if OpenChat(line) then
            self:Print("The command is waiting in the chat box: press ENTER there to run it.")
        else
            self:Print("'" .. line .. "' is not recognized as an internal or external command,")
            self:Print("operable program or batch file.")
        end
        self:Print("")
        self:PromptLine()
        return
    end
    local cmd, args = line:match("^(%S+)%s*(.*)$")
    local lc = slower(cmd)
    -- drive letter / "cd.." / "cd\"
    if lc == "c:" then self:Print("") self:PromptLine() return end
    if lc:match("^[a-bd-z]:$") then self:Print("The system cannot find the drive specified.") self:Print("") self:PromptLine() return end
    if lc:match("^cd[%.\\]") then args = ssub(cmd, 3) .. (args ~= "" and (" " .. args) or ""); lc = "cd" end
    if lc:match("^echo[%.]$") then lc = "echo." end
    local fn = COMMANDS[lc]
    if fn then
        local ok, err = pcall(fn, self, args or "")
        if not ok then report(err); self:Print("The system cannot execute the specified program.") end
    elseif APPS[lc] then
        args = sgsub(args or "", "\"", "")
        if not Launch(APPS[lc], args ~= "" and args or nil) then
            self:Print("'" .. cmd .. "' is not recognized as an internal or external command,")
            self:Print("operable program or batch file.")
        end
    else
        self:Print("'" .. cmd .. "' is not recognized as an internal or external command,")
        self:Print("operable program or batch file.")
    end
    if lc ~= "cls" and lc ~= "exit" and not self.busy then self:Print("") end
    self:PromptLine()
end

-- show the prompt + input line (after the output)
function CMD:PromptLine()
    if not self.promptFs then return end
    self.promptFs:SetText(self.busy and "" or Lit(self:Prompt()))
    self.input:SetShown(not self.busy)
    self:Refresh()
end

function CMD:Colors()
    local bg, fg = self.bg or PALETTE["0"], self.fg or PALETTE["7"]
    if self.body then self.body.bg:SetColorTexture(bg[1], bg[2], bg[3], 1) end
    for _, fs in ipairs(self.lineFs or {}) do fs:SetTextColor(fg[1], fg[2], fg[3], 1) end
    if self.promptFs then self.promptFs:SetTextColor(fg[1], fg[2], fg[3], 1) end
    if self.input then self.input:SetTextColor(fg[1], fg[2], fg[3], 1) end
end

-- one FontString per console line (chained), so no single string ever gets long
function CMD:LineFs(i)
    local fs = self.lineFs[i]
    if fs then return fs end
    fs = self.child:CreateFontString(nil, "OVERLAY")
    SetFontFile(fs, "lucon", CMD_FONT)
    fs:SetJustifyH("LEFT")
    if fs.SetWordWrap then fs:SetWordWrap(true) end
    if fs.SetNonSpaceWrap then pcall(fs.SetNonSpaceWrap, fs, true) end
    fs:SetShadowOffset(0, 0)
    local fg = self.fg or PALETTE["7"]
    fs:SetTextColor(fg[1], fg[2], fg[3], 1)
    fs:SetText(" ")
    fs.cur = " "
    self.lineFs[i] = fs
    self.lineW = nil
    return fs
end

function CMD:Refresh()
    if not self.lineFs then return end
    self.outDirty = false
    local k = K(self.win)
    local n = #self.lines
    local box = self.box
    local sf = box and (box.scrollFrame or box)
    local viewW = (sf and sf:GetWidth()) or (CMD_W * k)
    local w = max(10, viewW - 4 * k)
    local total = 2 * k
    for i = 1, n do
        local fs = self:LineFs(i)
        local t = self.lines[i]
        if t == "" then t = " " else t = Lit(t) end
        if fs.cur ~= t then fs:SetText(t); fs.cur = t end
        if fs.w ~= w then
            fs:SetWidth(w)
            fs.w = w
        end
        if not fs.anchored then
            fs:ClearAllPoints()
            if i == 1 then fs:SetPoint("TOPLEFT", self.child, "TOPLEFT", 2 * k, -2 * k)
            else fs:SetPoint("TOPLEFT", self.lineFs[i - 1], "BOTTOMLEFT", 0, 0) end
            fs.anchored = true
        end
        fs:Show()
        total = total + max(fs:GetStringHeight() or 0, CMD_FONT * k)
    end
    for i = n + 1, #self.lineFs do self.lineFs[i]:Hide() end
    -- the prompt line goes right under the output (or at the top when empty)
    self.promptFs:ClearAllPoints()
    if n > 0 then self.promptFs:SetPoint("TOPLEFT", self.lineFs[n], "BOTTOMLEFT", 0, 0)
    else self.promptFs:SetPoint("TOPLEFT", self.child, "TOPLEFT", 2 * k, -2 * k) end
    total = total + CMD_FONT * k * 1.2 + 4 * k
    local viewH = sf and sf:GetHeight() or 0
    self.child:SetHeight(max(total, viewH, 1))
    if box and box.ScrollToBottom then
        pcall(box.UpdateBar, box)
        pcall(box.ScrollToBottom, box)
    end
end

function CMD:Layout()
    if not self.body then return end
    local k = K(self.win)
    ReapplyFonts()
    local box = self.box
    box:ClearAllPoints()
    box:SetPoint("TOPLEFT", self.body, "TOPLEFT", 0, 0)
    box:SetPoint("BOTTOMRIGHT", self.body, "BOTTOMRIGHT", 0, 0)
    local sf = box.scrollFrame or box
    local viewW = sf:GetWidth() or (CMD_W * k)
    self.child:SetWidth(max(1, viewW))
    for _, fs in ipairs(self.lineFs) do fs.anchored, fs.w = nil, nil end
    self.input:ClearAllPoints()
    self.input:SetPoint("TOPLEFT", self.promptFs, "TOPRIGHT", 0, 0)
    self.input:SetPoint("RIGHT", self.child, "RIGHT", -2 * k, 0)
    self.input:SetHeight(CMD_FONT * k * 1.2)
    self.input:SetTextInsets(0, 0, 0, 0)
    self:Refresh()
end

function CMD:Build()
    local c = self.win.content
    local body = CreateFrame("Frame", nil, c)
    body:SetAllPoints(c)
    self.body = body
    body.bg = Rect(body, "BACKGROUND", -7, 0, 0, 0)
    body.bg:SetAllPoints(body)
    local box, child
    if ns.WM.ScrollArea then
        local ok, b, ch = pcall(ns.WM.ScrollArea, ns.WM, body, { line = CMD_FONT })
        if ok then box, child = b, ch else report(b) end
    end
    if not box then
        box = CreateFrame("Frame", nil, body)
        child = CreateFrame("Frame", nil, box)
        child:SetPoint("BOTTOMLEFT", box, "BOTTOMLEFT")
    end
    self.box, self.child = box, child
    self.lineFs = {}
    local pfs = child:CreateFontString(nil, "OVERLAY")
    SetFontFile(pfs, "lucon", CMD_FONT)
    pfs:SetJustifyH("LEFT")
    if pfs.SetWordWrap then pfs:SetWordWrap(false) end
    pfs:SetShadowOffset(0, 0)
    pfs:SetText("")
    self.promptFs = pfs
    local eb = CreateFrame("EditBox", nil, child)
    eb:SetAutoFocus(false)
    eb:SetMultiLine(false)
    SetFontFile(eb, "lucon", CMD_FONT)
    if eb.SetShadowOffset then eb:SetShadowOffset(0, 0) end
    pcall(eb.SetAltArrowKeyMode, eb, false)
    pcall(eb.SetHighlightColor, eb, 0.75, 0.75, 0.75)
    eb:SetText("")
    eb:SetScript("OnEnterPressed", S(function(self)
        local t = self:GetText() or ""
        self:SetText("")
        CMD:Exec(t)
    end))
    -- Esc clears the line (XP); on an empty line it hands the keyboard back to the game
    eb:SetScript("OnEscapePressed", function(self)
        if (self:GetText() or "") ~= "" then self:SetText("") else self:ClearFocus() end
    end)
    eb:SetScript("OnArrowPressed", S(function(self, key)
        local h = CMD.history
        if #h == 0 then return end
        if key == "UP" then
            CMD.histIdx = max(1, (CMD.histIdx or (#h + 1)) - 1)
        elseif key == "DOWN" then
            if not CMD.histIdx then return end
            CMD.histIdx = CMD.histIdx + 1
            if CMD.histIdx > #h then CMD.histIdx = nil; self:SetText("") return end
        else
            return
        end
        self:SetText(h[CMD.histIdx] or "")
        self:SetCursorPosition(slen(self:GetText() or ""))
    end))
    eb:SetScript("OnTabPressed", S(function(self)
        -- complete a command / app name
        local t = self:GetText() or ""
        local w = slower(t:match("(%S+)$") or "")
        if w == "" then return end
        for name in pairs(APPS) do
            if ssub(name, 1, #w) == w and not name:find("%.") then
                self:SetText(ssub(t, 1, #t - #w) .. name)
                self:SetCursorPosition(slen(self:GetText()))
                return
            end
        end
    end))
    self.input = eb
    body:EnableMouse(true)
    local function focus() if CMD.input and CMD.input:IsShown() then pcall(CMD.input.SetFocus, CMD.input) end end
    body:SetScript("OnMouseUp", S(focus))
    child:EnableMouse(false)
    eb:EnableMouse(false)
    self:Colors()
end

function CMD:Start()
    self.fs, self.user = BuildFS()
    self.cwd = self:Home()
    self.lines = {}
    self.history = self.history or {}
    self.bg, self.fg = nil, nil
    self.busy = false
    self:Colors()
    self:Print("Microsoft Windows XP [Version 5.1.2600]")
    self:Print("(C) Copyright 1985-2001 Microsoft Corp.")
    self:Print("")
    self:PromptLine()
end

function CMD:Show(arg)
    if not WMReady() then return end
    if not self.win then
        local ow, oh = OuterSize(CMD_W, CMD_H, false)
        self.win = ns.WM:CreateWindow{
            id = "cmd", title = "C:\\WINDOWS\\system32\\cmd.exe", icon = Acc.ICON_CMD16, w = ow, h = oh,
            minW = 200, minH = 100, resizable = true, maximizable = true, taskbar = true,
            onResize = function() pcall(CMD.Layout, CMD) end,
            onClose = function() if CMD.input then CMD.input:ClearFocus() end end,
            onBlur = function() if CMD.input then CMD.input:ClearFocus() end end,
            onFocus = function()
                if C_Timer and C_Timer.After then
                    C_Timer.After(0, function() if CMD.input and CMD.input:IsVisible() then pcall(CMD.input.SetFocus, CMD.input) end end)
                end
            end,
        }
        self:Build()
    end
    local fresh = not self.win:IsOpen()
    if fresh then self.win:SetTitle("C:\\WINDOWS\\system32\\cmd.exe") end
    self.win:Open()
    self.win:Focus()
    if fresh or not self.lines then self:Start() end
    self:Layout()
    if type(arg) == "string" and arg ~= "" then self:Exec(arg) end
    pcall(self.input.SetFocus, self.input)
end

---------------------------------------------------------------------------------------------------
-- About box (shared): XP "About <app>"
---------------------------------------------------------------------------------------------------
function Acc:About(app, icon)
    MessageBox("About " .. app,
        "Microsoft (R) Windows\nVersion 5.1 (Build 2600.xpsp_sp2_rtm.040803-2158 : Service Pack 2)\nCopyright (C) 1981-2001 Microsoft Corporation\n\n" ..
        "This product is licensed under the terms of the End User\nLicense Agreement to:\n    " .. PlayerName() ..
        "\n\nPhysical memory available to Windows:   523,760 KB", "info", { "OK" })
end

---------------------------------------------------------------------------------------------------
-- registration
---------------------------------------------------------------------------------------------------
local registered = false
local function Register()
    if registered then return true end
    local wm = ns.WM
    if not (wm and wm.RegisterApp) then return false end
    registered = true
    local apps = {
        { id = "notepad", name = "Notepad", icon = Acc.ICON_NOTEPAD16, icon32 = Acc.ICON_NOTEPAD32, startMenu = "accessories", order = 60,
          launch = function(arg) NP:Show(arg) end },
        { id = "calc", name = "Calculator", icon = Acc.ICON_CALC16, icon32 = Acc.ICON_CALC32, startMenu = "accessories", order = 20,
          launch = function() CA:Show() end },
        { id = "cmd", name = "Command Prompt", icon = Acc.ICON_CMD16, icon32 = Acc.ICON_CMD32, startMenu = "accessories", order = 30,
          launch = function(arg) CMD:Show(arg) end },
    }
    for _, a in ipairs(apps) do
        a.iconLarge = a.icon32
        local fn = a.launch
        a.launch = function(arg)
            local ok, err = pcall(fn, arg)
            if not ok then report(err) end
        end
        local ok, err = pcall(wm.RegisterApp, wm, a)
        if not ok then report(err) end
    end
    return true
end

if not Register() then
    ns.RegisterCallback("INIT", function() Register() end)
end

ns.RegisterCallback("LAYOUT", function()
    ReapplyFonts()
    if NP.win and NP.win:IsOpen() then pcall(NP.Layout, NP) end
    if CMD.win and CMD.win:IsOpen() then pcall(CMD.Layout, CMD) end
end)
