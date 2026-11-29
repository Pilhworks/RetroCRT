--[[ RetroCRT - Games.lua
     Windows XP games on the XP desktop (windows from WM.lua):
       * Minesweeper (winmine.exe): Beginner / Intermediate / Expert / Custom, LED counters, smiley,
         first click never a mine, flood fill, flags and "?" marks, chording (both buttons or the
         middle button), Color toggle, best times ("Fastest Mine Sweepers") in ns.db.games.
       * Solitaire (sol.exe, Klondike): cards.dll art, draw one / draw three, Standard / Vegas /
         no scoring, timed game, drag and drop, double click to the foundations, right click =
         auto play, one-level undo, Deck... dialog, and the bouncing-cards win cascade.
     Layout constants are the original XP pixel numbers; root units = XP px * k (ns.WM:K()).
     Media: Media/mine_atlas.tga, Media/sol_cards.tga, Media/acc_icons.tga
     (tools/build_games_assets.py; Microsoft art - personal use). ]]

local ADDON, ns = ...

local Games = {}
ns.Games = Games

local floor, max, min, abs, random, sqrt = math.floor, math.max, math.min, math.abs, math.random, math.sqrt
local pcall, type, tostring, tonumber, ipairs, pairs = pcall, type, tostring, tonumber, ipairs, pairs
local tinsert, tremove, wipe = table.insert, table.remove, wipe or function(t) for key in pairs(t) do t[key] = nil end return t end

local MEDIA = ns.MEDIA or "Interface\\AddOns\\RetroCRT\\Media\\"
local MINE_TEX = MEDIA .. "mine_atlas"
local CARD_TEX = MEDIA .. "sol_cards"
local ICON_TEX = MEDIA .. "acc_icons"
local TAHOMA = MEDIA .. "xp_font\\tahoma.ttf"
local TAHOMA_BD = MEDIA .. "xp_font\\tahomabd.ttf"

---------------------------------------------------------------------------------------------------
-- shared helpers
---------------------------------------------------------------------------------------------------
local function report(err) if ns.ReportError then ns.ReportError(err) end end

-- wraps a script handler: an error is reported, never left to kill the caller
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
    if ns.Taskbar and ns.Taskbar.K then
        local ok, k = pcall(ns.Taskbar.K, ns.Taskbar)
        if ok and type(k) == "number" and k > 0 then return k end
    end
    return 1
end

-- XP font on a FontString (always leaves it with a font: SetText without one is an error)
local function SetFont(fs, size, style, k)
    local wm = ns.WM
    if wm and wm.SetFont then
        local ok = pcall(wm.SetFont, wm, fs, size, style)
        if ok and fs:GetFont() then return end
    end
    local px = size * (k or K())
    local ok, res = pcall(fs.SetFont, fs, (style == "bold" or style == "title") and TAHOMA_BD or TAHOMA, px, "")
    if not (ok and res ~= false and fs:GetFont()) then
        ok, res = pcall(fs.SetFont, fs, "Fonts\\ARIALN.TTF", px, "")
        if not (ok and res ~= false and fs:GetFont()) then
            pcall(fs.SetFont, fs, STANDARD_TEXT_FONT or "Fonts\\FRIZQT__.TTF", px, "")
        end
    end
end

local function Text(parent, layer, size, style, r, g, b)
    local fs = parent:CreateFontString(nil, layer or "OVERLAY")
    SetFont(fs, size or 11, style)
    fs:SetShadowOffset(0, 0)
    fs:SetTextColor(r or 0, g or 0, b or 0, 1)
    fs:SetJustifyH("LEFT")
    fs:SetText("")
    return fs
end

local function Rect(parent, layer, sub, r, g, b, a)
    local t = parent:CreateTexture(nil, layer or "ARTWORK", nil, sub or 0)
    t:SetColorTexture(r, g, b, a or 1)
    return t
end

-- place a region at XP px (x, y) from the parent's top-left
local function Place(region, parent, x, y, w, h, k)
    region:ClearAllPoints()
    region:SetPoint("TOPLEFT", parent, "TOPLEFT", x * k, -y * k)
    if w then region:SetSize(max(w * k, 0.001), max(h * k, 0.001)) end
end

-- 3D border (XP / Win9x bevel): n px; light top-left, dark bottom-right
local function NewBevel(parent, layer, sub)
    local b = { parent = parent }
    for i = 1, 4 do b[i] = parent:CreateTexture(nil, layer or "BORDER", nil, sub or 0) end
    return b
end

local function SetBevel(b, x, y, w, h, n, tl, br, k)
    local p = b.parent
    b[1]:SetColorTexture(tl[1], tl[2], tl[3], 1); Place(b[1], p, x, y, w, n, k)            -- top
    b[2]:SetColorTexture(tl[1], tl[2], tl[3], 1); Place(b[2], p, x, y, n, h, k)            -- left
    b[3]:SetColorTexture(br[1], br[2], br[3], 1); Place(b[3], p, x + n, y + h - n, w - n, n, k) -- bottom
    b[4]:SetColorTexture(br[1], br[2], br[3], 1); Place(b[4], p, x + w - n, y + n, n, h - n, k) -- right
end

local WHITE, GRAY, FACE = { 1, 1, 1 }, { 0.5, 0.5, 0.5 }, { 0.75, 0.75, 0.75 }

local function Now() return GetTime and GetTime() or 0 end

local function WMReady()
    local wm = ns.WM
    return wm and wm.CreateWindow and true or false
end

-- resize the window so its client area is cw x ch XP px (outer = client + caption + frame + menu bar)
local function FitClient(win, cw, ch)
    if not win then return end
    local wm = ns.WM
    if win.SetSize and wm and wm.TITLE_H then
        local fr = wm.FRAME or 4
        local mh = win.menuBar and (wm.MENUBAR_H or 20) or 0
        local w, h = cw + 2 * fr, ch + wm.TITLE_H + fr + mh
        if win.w ~= w or win.h ~= h then win:SetSize(w, h) end
        return
    end
    local k = K(win)
    local f, c = win.frame, win.content
    if not (f and c) then return end
    local fw, fh = f:GetWidth() or 0, f:GetHeight() or 0
    local ow, oh = c:GetWidth() or 0, c:GetHeight() or 0
    if fw <= 0 or ow <= 0 then return end
    local nw, nh = fw - ow + cw * k, fh - oh + ch * k
    if abs(nw - fw) < 0.01 and abs(nh - fh) < 0.01 then return end
    f:SetSize(nw, nh)
end

-- outer window size for a client of cw x ch XP px
local function OuterSize(cw, ch, menu)
    local wm = ns.WM
    local fr, th, mh = (wm and wm.FRAME) or 4, (wm and wm.TITLE_H) or 29, (wm and wm.MENUBAR_H) or 20
    return cw + 2 * fr, ch + th + fr + (menu and mh or 0)
end
Games.OuterSize = OuterSize

-- the body frame of an app: below the WM menu bar (if the bar lives inside win.content)
local function MakeBody(win, bar)
    local body = CreateFrame("Frame", nil, win.content)
    if type(bar) == "table" and bar.GetParent and bar:GetParent() == win.content then
        body:SetPoint("TOPLEFT", bar, "BOTTOMLEFT", 0, 0)
        body:SetPoint("BOTTOMRIGHT", win.content, "BOTTOMRIGHT", 0, 0)
        body.menuBar = bar
    else
        body:SetAllPoints(win.content)
    end
    return body
end

local function MenuHeightXP(body, k)
    local bar = body.menuBar
    if bar and bar.GetHeight then return (bar:GetHeight() or 0) / k end
    return 0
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

local function XPButton(parent, text, w, h, onClick)
    local wm = ns.WM
    if wm and wm.Button then
        local ok, b = pcall(wm.Button, wm, parent, text, w, h, onClick and S(onClick))
        if ok and b then return b end
        report(b)
    end
    -- fallback: plain grey button
    local b = CreateFrame("Button", nil, parent)
    b:SetSize(w * K(), h * K())
    b.bg = Rect(b, "BACKGROUND", 0, 0.93, 0.92, 0.85)
    b.bg:SetAllPoints(b)
    b.text = Text(b, "OVERLAY", 11)
    b.text:SetPoint("CENTER")
    b.text:SetText(text)
    if onClick then b:SetScript("OnClick", S(onClick)) end
    return b
end

local function XPEdit(parent, w, h, multi)
    local wm = ns.WM
    if wm and wm.EditBox then
        local ok, e = pcall(wm.EditBox, wm, parent, w, h, multi)
        if ok and e then return e end
        report(e)
    end
    local e = CreateFrame("EditBox", nil, parent)
    e:SetSize(w * K(), h * K())
    e:SetAutoFocus(false)
    SetFont(e, 11)
    e:SetTextColor(0, 0, 0, 1)
    local bg = Rect(e, "BACKGROUND", 0, 1, 1, 1)
    bg:SetAllPoints(e)
    e:SetScript("OnEscapePressed", function(self) self:ClearFocus() end)
    return e
end

-- the real EditBox inside whatever WM:EditBox returned
local function EditOf(e)
    if type(e) ~= "table" then return nil end
    if e.GetObjectType and e:GetObjectType() == "EditBox" then return e end
    if e.edit then return e.edit end
    if e.editBox then return e.editBox end
    if e.box then return e.box end
    return e
end

local function MenuBar(win, items)
    local wm = ns.WM
    if wm and wm.MenuBar then
        local ok, bar = pcall(wm.MenuBar, wm, win, items)
        if ok then return bar end
        report(bar)
    end
end

local function Icon(l, r, t, b) return { ICON_TEX, l / 128, r / 128, t / 64, b / 64 } end
Games.ICON_MINE16 = Icon(48, 64, 32, 48)
Games.ICON_MINE32 = Icon(64, 96, 0, 32)
Games.ICON_SOL16 = Icon(64, 80, 32, 48)
Games.ICON_SOL32 = Icon(96, 128, 0, 32)

local function DB()
    local db = ns.db
    if not db then return {} end
    if type(db.games) ~= "table" then db.games = {} end
    return db.games
end

---------------------------------------------------------------------------------------------------
-- small modal-ish dialog windows (Custom Field, name entry, Deck, Options)
---------------------------------------------------------------------------------------------------
-- spec: { id, title, w, h (client XP px), build = function(dlg, body) end, layout = function(dlg, k) end }
local function OpenDialog(spec)
    if not WMReady() then return end
    local wm = ns.WM
    local dlg = spec.existing
    if not dlg then
        dlg = { spec = spec, items = {} }
        local ow, oh = OuterSize(spec.w, spec.h, false)
        local win = wm:CreateWindow{
            id = spec.id, title = spec.title, icon = spec.icon,
            w = ow, h = oh, resizable = false, maximizable = false, minimizable = false,
            taskbar = false, topmost = true, center = true, save = false,
            onClose = function() if spec.onClose then pcall(spec.onClose, dlg) end end,
            onResize = function() if dlg.Layout then pcall(dlg.Layout, dlg) end end,
        }
        dlg.win = win
        dlg.body = CreateFrame("Frame", nil, win.content)
        dlg.body:SetAllPoints(win.content)
        dlg.bg = Rect(dlg.body, "BACKGROUND", -8, 0xec / 255, 0xe9 / 255, 0xd8 / 255)
        dlg.bg:SetAllPoints(dlg.body)
        -- add(region, x, y, w, h): remembered XP rect, re-placed on Layout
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
                    if r.xpSize then SetFont(r, r.xpSize, r.xpStyle) end
                else
                    Place(r, self.body, it[2], it[3], it[4], it[5], k)
                end
            end
            if spec.layout then pcall(spec.layout, self, k) end
        end
        function dlg:Label(text, x, y, w, size, style)
            local fs = Text(self.body, "OVERLAY", size or 11, style)
            fs.xpSize, fs.xpStyle = size or 11, style
            fs:SetText(text)
            if w then fs:SetWordWrap(true) end
            return self:Add(fs, x, y, w)
        end
        function dlg:Button(text, x, y, w, h, fn)
            local b = XPButton(self.body, text, w, h, fn)
            return self:Add(b, x, y, w, h)
        end
        function dlg:Edit(x, y, w, h, text)
            local e = XPEdit(self.body, w, h, false)
            local eb = EditOf(e)
            if eb and text then eb:SetText(text) end
            self:Add(e, x, y, w, h)
            return eb, e
        end
        function dlg:Close() if self.win and self.win.Close then self.win:Close() end end
        local ok, err = pcall(spec.build, dlg, dlg.body)
        if not ok then report(err) end
        spec.existing = dlg
    end
    if spec.refresh then pcall(spec.refresh, dlg) end
    dlg.win:Open()
    if dlg.win.Focus then dlg.win:Focus() end
    FitClient(dlg.win, spec.w, spec.h)
    dlg:Layout()
    return dlg
end

---------------------------------------------------------------------------------------------------
---------------------------------------------------------------------------------------------------
-- MINESWEEPER
---------------------------------------------------------------------------------------------------
---------------------------------------------------------------------------------------------------
local MS = {}
Games.Mine = MS

local LEVELS = {
    beginner     = { 9, 9, 10, "Beginner" },
    intermediate = { 16, 16, 40, "Intermediate" },
    expert       = { 30, 16, 99, "Expert" },
}
local LEVEL_ORDER = { "beginner", "intermediate", "expert" }

-- atlas: 1024x256, 1x layout scaled by 4
local function MineTC(tex, x, y, w, h)
    tex:SetTexCoord(x * 4 / 1024, (x + w) * 4 / 1024, y * 4 / 256, (y + h) * 4 / 256)
end
local T_COVER, T_OPEN, T_FLAG, T_Q, T_QDOWN, T_MINE, T_DEATH, T_WRONG = 0, 1, 10, 11, 12, 13, 14, 15
local F_SMILE, F_OHH, F_DEAD, F_COOL, F_PUSHED = 0, 1, 2, 3, 4

local ST_COVER, ST_FLAG, ST_Q, ST_OPEN = 0, 1, 2, 3

function MS:Settings()
    local g = DB()
    if type(g.mine) ~= "table" then g.mine = {} end
    local m = g.mine
    if m.level == nil then m.level = "beginner" end
    if m.marks == nil then m.marks = true end
    if m.color == nil then m.color = true end
    if type(m.custom) ~= "table" then m.custom = { 9, 9, 10 } end
    if type(m.best) ~= "table" then m.best = {} end
    for _, lv in ipairs(LEVEL_ORDER) do
        if type(m.best[lv]) ~= "table" then m.best[lv] = { time = 999, name = "Anonymous" } end
    end
    return m
end

function MS:Dims()
    local s = self:Settings()
    local lv = LEVELS[s.level]
    if lv then return lv[1], lv[2], lv[3] end
    local c = s.custom
    return c[1], c[2], c[3]
end

function MS:ClientSize()
    return self.cols * 16 + 24, self.rows * 16 + 67
end

function MS:NewGame()
    local cols, rows, mines = self:Dims()
    self.cols, self.rows, self.mines = cols, rows, mines
    self.n = cols * rows
    self.mine, self.state, self.adj = {}, {}, {}
    for i = 1, self.n do self.mine[i] = false; self.state[i] = ST_COVER; self.adj[i] = 0 end
    self.status = "ready"
    self.flags = 0
    self.opened = 0
    self.seconds = 0
    self.dead = nil
    self.pressed = {}
    self.lDown, self.rDown, self.chording, self.consumed = false, false, false, false
    self:StopTimer()
    if self.win then self:Build(); self:Layout(); self:Redraw() end
end

function MS:Neighbors(i)
    local cols, rows = self.cols, self.rows
    local c = (i - 1) % cols + 1
    local r = floor((i - 1) / cols) + 1
    local out = {}
    for dr = -1, 1 do
        for dc = -1, 1 do
            if not (dr == 0 and dc == 0) then
                local rr, cc = r + dr, c + dc
                if rr >= 1 and rr <= rows and cc >= 1 and cc <= cols then out[#out + 1] = (rr - 1) * cols + cc end
            end
        end
    end
    return out
end

function MS:PlaceMines(safe)
    local pool = {}
    for i = 1, self.n do if i ~= safe then pool[#pool + 1] = i end end
    local count = min(self.mines, #pool)
    for j = 1, count do
        local pick = random(j, #pool)
        pool[j], pool[pick] = pool[pick], pool[j]
        self.mine[pool[j]] = true
    end
    for i = 1, self.n do
        local a = 0
        for _, nb in ipairs(self:Neighbors(i)) do if self.mine[nb] then a = a + 1 end end
        self.adj[i] = a
    end
end

function MS:StartTimer()
    self:StopTimer()
    self.seconds = 1
    self.startT = Now()
    if C_Timer and C_Timer.NewTicker then
        self.ticker = C_Timer.NewTicker(1, function()
            if MS.status ~= "playing" then MS:StopTimer() return end
            MS.seconds = min(999, MS.seconds + 1)
            pcall(MS.DrawCounters, MS)
            if MS.seconds < 999 then MS:Sound("mine_tick") end
        end)
    end
end

function MS:StopTimer()
    if self.ticker then pcall(self.ticker.Cancel, self.ticker) end
    self.ticker = nil
end

function MS:Reveal(i)
    if self.status == "won" or self.status == "lost" then return end
    local st = self.state[i]
    if st ~= ST_COVER and st ~= ST_Q then return end
    if self.status == "ready" then
        self:PlaceMines(i)
        self.status = "playing"
        self:StartTimer()
        self:Sound("mine_tick")
    end
    if self.mine[i] then
        self:Lose(i)
        return
    end
    -- flood fill
    local stack = { i }
    while #stack > 0 do
        local j = tremove(stack)
        local s2 = self.state[j]
        if (s2 == ST_COVER or s2 == ST_Q) and not self.mine[j] then
            self.state[j] = ST_OPEN
            self.opened = self.opened + 1
            if self.adj[j] == 0 then
                for _, nb in ipairs(self:Neighbors(j)) do
                    local s3 = self.state[nb]
                    if s3 == ST_COVER or s3 == ST_Q then stack[#stack + 1] = nb end
                end
            end
        end
    end
    if self.opened >= self.n - self.mines then self:Win() end
end

function MS:Chord(i)
    if self.status ~= "playing" then return end
    if self.state[i] ~= ST_OPEN or self.adj[i] == 0 then return end
    local nbs = self:Neighbors(i)
    local f = 0
    for _, nb in ipairs(nbs) do if self.state[nb] == ST_FLAG then f = f + 1 end end
    if f ~= self.adj[i] then return end
    for _, nb in ipairs(nbs) do
        if self.status ~= "playing" then break end
        local s = self.state[nb]
        if s == ST_COVER or s == ST_Q then self:Reveal(nb) end
    end
end

function MS:ToggleMark(i)
    if self.status == "won" or self.status == "lost" then return end
    local s = self.state[i]
    if s == ST_OPEN then return end
    if s == ST_COVER then
        self.state[i] = ST_FLAG; self.flags = self.flags + 1
    elseif s == ST_FLAG then
        self.flags = self.flags - 1
        self.state[i] = self:Settings().marks and ST_Q or ST_COVER
    else
        self.state[i] = ST_COVER
    end
end

function MS:Lose(i)
    self.status = "lost"
    self.dead = i
    self:StopTimer()
    self:Sound("mine_boom")
end

function MS:Win()
    self.status = "won"
    self:StopTimer()
    self:Sound("mine_win")
    for i = 1, self.n do
        if self.mine[i] and self.state[i] ~= ST_FLAG then self.state[i] = ST_FLAG; self.flags = self.flags + 1 end
    end
    local s = self:Settings()
    local best = s.best[s.level]
    if best and self.seconds < (best.time or 999) then
        local level = s.level
        local secs = self.seconds
        if C_Timer and C_Timer.After then
            C_Timer.After(0.3, function() pcall(MS.AskName, MS, level, secs) end)
        else
            self:AskName(level, secs)
        end
    end
end

-- tile index for cell i in the current state
function MS:TileFor(i)
    local s = self.state[i]
    local over = self.status == "lost"
    if s == ST_OPEN then return T_OPEN + self.adj[i] end
    if over then
        if i == self.dead then return T_DEATH end
        if s == ST_FLAG then return self.mine[i] and T_FLAG or T_WRONG end
        if self.mine[i] then return T_MINE end
    end
    if s == ST_FLAG then return T_FLAG end
    if s == ST_Q then return self.pressed[i] and T_QDOWN or T_Q end
    return self.pressed[i] and T_OPEN or T_COVER
end

---------------------------------------------------------------------------------------------------
-- Minesweeper UI
---------------------------------------------------------------------------------------------------
function MS:Build()
    local body = self.body
    if not body then return end
    if not self.bg then
        self.bg = Rect(body, "BACKGROUND", -8, 0.75, 0.75, 0.75)
        self.bg:SetAllPoints(body)
        self.outer = NewBevel(body, "BORDER", 0)
        self.panel = NewBevel(body, "BORDER", 1)
        self.gridB = NewBevel(body, "BORDER", 1)
        self.ledL = NewBevel(body, "BORDER", 2)
        self.ledR = NewBevel(body, "BORDER", 2)
        self.faceRing = Rect(body, "BORDER", 2, 0.5, 0.5, 0.5)
        self.digits = {}
        for j = 1, 6 do
            local t = body:CreateTexture(nil, "ARTWORK", nil, 0)
            t:SetTexture(MINE_TEX)
            self.digits[j] = t
        end
        -- face button
        local face = CreateFrame("Button", nil, body)
        face:RegisterForClicks("LeftButtonUp")
        face.tex = face:CreateTexture(nil, "ARTWORK")
        face.tex:SetTexture(MINE_TEX)
        face.tex:SetAllPoints(face)
        face:SetScript("OnMouseDown", S(function(f, button)
            if button == "LeftButton" then MS.facePushed = true; MS:DrawFace() end
        end))
        face:SetScript("OnMouseUp", S(function()
            MS.facePushed = false; MS:DrawFace()
        end))
        face:SetScript("OnClick", S(function() MS:NewGame() end))
        self.face = face
        -- the mine field: one mouse frame, one texture per cell
        local board = CreateFrame("Frame", nil, body)
        board:EnableMouse(true)
        board:SetScript("OnMouseDown", S(function(_, button) MS:OnDown(button) end))
        board:SetScript("OnMouseUp", S(function(_, button) MS:OnUp(button) end))
        board:SetScript("OnHide", function() MS:CancelPress() end)
        self.board = board
        self.cells = {}
    end
    -- enough cell textures for this field
    for i = #self.cells + 1, self.n do
        local t = self.board:CreateTexture(nil, "ARTWORK")
        t:SetTexture(MINE_TEX)
        self.cells[i] = t
    end
    for i = 1, #self.cells do self.cells[i]:SetShown(i <= self.n) end
end

function MS:Layout()
    if not self.body or not self.cells then return end
    local k = K(self.win)
    self.k = k
    local body = self.body
    local W, H = self:ClientSize()
    SetBevel(self.outer, 0, 0, W, H, 3, WHITE, GRAY, k)
    SetBevel(self.panel, 9, 9, W - 18, 37, 2, GRAY, WHITE, k)
    SetBevel(self.gridB, 9, 52, self.cols * 16 + 6, self.rows * 16 + 6, 3, GRAY, WHITE, k)
    SetBevel(self.ledL, 16, 15, 41, 25, 1, GRAY, WHITE, k)
    SetBevel(self.ledR, W - 57, 15, 41, 25, 1, GRAY, WHITE, k)
    for j = 1, 3 do Place(self.digits[j], body, 17 + (j - 1) * 13, 16, 13, 23, k) end
    for j = 1, 3 do Place(self.digits[3 + j], body, W - 56 + (j - 1) * 13, 16, 13, 23, k) end
    local fx = floor((W - 24) / 2)
    Place(self.faceRing, body, fx - 1, 15, 26, 26, k)
    Place(self.face, body, fx, 16, 24, 24, k)
    Place(self.board, body, 12, 55, self.cols * 16, self.rows * 16, k)
    local cols = self.cols
    for i = 1, self.n do
        local c = (i - 1) % cols
        local r = floor((i - 1) / cols)
        Place(self.cells[i], self.board, c * 16, r * 16, 16, 16, k)
    end
end

function MS:Fit()
    if not self.win then return end
    local W, H = self:ClientSize()
    local k = K(self.win)
    FitClient(self.win, W, H + MenuHeightXP(self.body, k))
end

function MS:Sound(name)
    if not self:Settings().sound then return end
    if PlaySoundFile then pcall(PlaySoundFile, MEDIA .. name .. ".ogg", "SFX") end
end

local function DrawLED(texs, first, value)
    local s
    if value < 0 then
        local v = min(99, -value)
        s = { 10, floor(v / 10), v % 10 }
    else
        local v = min(999, value)
        s = { floor(v / 100), floor(v / 10) % 10, v % 10 }
    end
    for j = 1, 3 do MineTC(texs[first + j - 1], s[j] * 13, 16, 13, 23) end
end

function MS:DrawCounters()
    if not self.digits then return end
    DrawLED(self.digits, 1, self.mines - self.flags)
    DrawLED(self.digits, 4, self.seconds)
end

function MS:DrawFace()
    if not self.face then return end
    local f = F_SMILE
    if self.facePushed then f = F_PUSHED
    elseif self.status == "lost" then f = F_DEAD
    elseif self.status == "won" then f = F_COOL
    elseif self.lDown or self.chording then f = F_OHH end
    MineTC(self.face.tex, f * 24, 40, 24, 24)
end

function MS:DrawCell(i)
    local t = self.cells[i]
    if t then MineTC(t, self:TileFor(i) * 16, 0, 16, 16) end
end

function MS:Redraw()
    if not self.cells then return end
    local desat = not self:Settings().color
    for i = 1, self.n do self:DrawCell(i) end
    self:DrawCounters()
    self:DrawFace()
    if desat ~= self.desat then
        self.desat = desat
        for i = 1, #self.cells do pcall(self.cells[i].SetDesaturated, self.cells[i], desat) end
        for j = 1, 6 do pcall(self.digits[j].SetDesaturated, self.digits[j], desat) end
        pcall(self.face.tex.SetDesaturated, self.face.tex, desat)
    end
end

-- cell under the mouse (nil outside the field)
function MS:CursorCell()
    local board = self.board
    if not board or not GetCursorPosition then return nil end
    local x, y = GetCursorPosition()
    local s = board:GetEffectiveScale() or 1
    x, y = x / s, y / s
    local l, t = board:GetLeft(), board:GetTop()
    if not l or not t then return nil end
    local k = self.k or K(self.win)
    local c = floor((x - l) / (16 * k)) + 1
    local r = floor((t - y) / (16 * k)) + 1
    if c < 1 or r < 1 or c > self.cols or r > self.rows then return nil end
    return (r - 1) * self.cols + c
end

function MS:SetPressed(i)
    local old = self.pressed
    local new = {}
    if i and self.status ~= "won" and self.status ~= "lost" then
        if self.chording then
            new[i] = true
            for _, nb in ipairs(self:Neighbors(i)) do new[nb] = true end
        else
            new[i] = true
        end
    end
    self.pressed = new
    for j in pairs(old) do if not new[j] then self:DrawCell(j) end end
    for j in pairs(new) do if not old[j] then self:DrawCell(j) end end
    self.pressedAt = i
end

function MS:CancelPress()
    self.lDown, self.rDown, self.chording, self.consumed = false, false, false, false
    if self.board then self.board:SetScript("OnUpdate", nil) end
    if self.pressed then self:SetPressed(nil) end
    self:DrawFace()
end

local function TrackOnUpdate()
    -- the button went up outside the field (no OnMouseUp for us): give up the press
    if IsMouseButtonDown and not (IsMouseButtonDown("LeftButton") or IsMouseButtonDown("RightButton")
        or IsMouseButtonDown("MiddleButton")) then
        MS.upFrames = (MS.upFrames or 0) + 1
        if MS.upFrames >= 3 then MS:CancelPress() return end
    else
        MS.upFrames = 0
    end
    local i = MS:CursorCell()
    if i ~= MS.pressedAt then MS:SetPressed(i) end
end

function MS:OnDown(button)
    if self.status == "won" or self.status == "lost" then return end
    if self.win and self.win.Focus then pcall(self.win.Focus, self.win) end
    local i = self:CursorCell()
    if button == "LeftButton" then
        self.lDown = true
        if self.rDown then self.chording = true end
    elseif button == "RightButton" then
        self.rDown = true
        if self.lDown then
            self.chording = true
        elseif i then
            self:ToggleMark(i)
            self:DrawCell(i)
            self:DrawCounters()
            return
        end
    elseif button == "MiddleButton" then
        self.chording = true
        self.mDown = true
    end
    if self.lDown or self.chording then
        self:SetPressed(i)
        self.board:SetScript("OnUpdate", TrackOnUpdate)
        self:DrawFace()
    end
end

function MS:OnUp(button)
    local i = self:CursorCell()
    if button == "LeftButton" then self.lDown = false
    elseif button == "RightButton" then self.rDown = false
    elseif button == "MiddleButton" then self.mDown = false end
    local act
    if self.chording then
        if not self.consumed then act = "chord"; self.consumed = true end
        if not self.lDown and not self.rDown and not self.mDown then
            self.chording, self.consumed = false, false
        end
    elseif button == "LeftButton" then
        act = "reveal"
    end
    if not (self.lDown or self.chording) then
        self.board:SetScript("OnUpdate", nil)
        self:SetPressed(nil)
    else
        self:SetPressed(i)
    end
    if i and act == "reveal" then self:Reveal(i)
    elseif i and act == "chord" then self:Chord(i) end
    self:Redraw()
end

---------------------------------------------------------------------------------------------------
-- Minesweeper dialogs
---------------------------------------------------------------------------------------------------
local customSpec = {
    id = "winmine_custom", title = "Custom Field", w = 206, h = 112,
    build = function(dlg)
        dlg:Label("Height:", 14, 20)
        dlg:Label("Width:", 14, 46)
        dlg:Label("Mines:", 14, 72)
        dlg.eH = dlg:Edit(62, 16, 38, 20)
        dlg.eW = dlg:Edit(62, 42, 38, 20)
        dlg.eM = dlg:Edit(62, 68, 38, 20)
        dlg:Button("OK", 124, 16, 66, 23, function()
            local s = MS:Settings()
            local h = floor(tonumber(dlg.eH:GetText()) or 9)
            local w = floor(tonumber(dlg.eW:GetText()) or 9)
            local m = floor(tonumber(dlg.eM:GetText()) or 10)
            h = max(9, min(24, h)); w = max(9, min(30, w))
            m = max(10, min((h - 1) * (w - 1), m))
            s.custom = { w, h, m }
            s.level = "custom"
            dlg:Close()
            MS:NewGame(); MS:Fit()
        end)
        dlg:Button("Cancel", 124, 68, 66, 23, function() dlg:Close() end)
    end,
    refresh = function(dlg)
        local c = MS:Settings().custom
        local cols, rows, mines = MS:Dims()
        if dlg.eH then dlg.eH:SetText(tostring(rows)); dlg.eW:SetText(tostring(cols)); dlg.eM:SetText(tostring(mines)) end
        local _ = c
    end,
}

local nameSpec = {
    id = "winmine_name", title = "", w = 170, h = 140,
    build = function(dlg)
        dlg.msg = dlg:Label("", 12, 12, 146)
        dlg.msg:SetJustifyH("CENTER")
        dlg.edit = dlg:Edit(18, 76, 134, 20, "Anonymous")
        dlg:Button("OK", 52, 106, 66, 23, function()
            local s = MS:Settings()
            local name = dlg.edit and dlg.edit:GetText() or "Anonymous"
            if not name or name == "" then name = "Anonymous" end
            if dlg.level and s.best[dlg.level] then
                s.best[dlg.level] = { time = dlg.secs or 999, name = name }
                s.lastName = name
            end
            dlg:Close()
            MS:ShowBest()
        end)
        if dlg.edit then
            dlg.edit:SetScript("OnEnterPressed", S(function(self) self:ClearFocus() end))
        end
    end,
}

Games._dialogs = { custom = customSpec, name = nameSpec }

function MS:AskName(level, secs)
    local nice = LEVELS[level] and LEVELS[level][4]:lower() or level
    nameSpec.refresh = function(dlg)
        dlg.level, dlg.secs = level, secs
        dlg.msg:SetText("You have the fastest time\nfor " .. nice .. " level.\nPlease type your name:")
        if dlg.edit then
            dlg.edit:SetText(MS:Settings().lastName or "Anonymous")
            pcall(dlg.edit.HighlightText, dlg.edit)
            pcall(dlg.edit.SetFocus, dlg.edit)
        end
    end
    OpenDialog(nameSpec)
end

local bestSpec = {
    id = "winmine_best", title = "Fastest Mine Sweepers", w = 268, h = 112,
    build = function(dlg)
        dlg.rows = {}
        for j, lv in ipairs(LEVEL_ORDER) do
            local y = 14 + (j - 1) * 18
            dlg.rows[j] = {
                dlg:Label(LEVELS[lv][4] .. ":", 16, y),
                dlg:Label("", 104, y),
                dlg:Label("", 176, y),
            }
        end
        dlg:Button("Reset Scores", 16, 78, 90, 23, function()
            local s = MS:Settings()
            for _, lv in ipairs(LEVEL_ORDER) do s.best[lv] = { time = 999, name = "Anonymous" } end
            dlg.spec.refresh(dlg)
        end)
        dlg:Button("OK", 176, 78, 75, 23, function() dlg:Close() end)
    end,
    refresh = function(dlg)
        local s = MS:Settings()
        for j, lv in ipairs(LEVEL_ORDER) do
            local b = s.best[lv]
            dlg.rows[j][2]:SetText((b.time or 999) .. " seconds")
            dlg.rows[j][3]:SetText(b.name or "Anonymous")
        end
    end,
}

function MS:ShowBest()
    OpenDialog(bestSpec)
end

function MS:SetLevel(level)
    local s = self:Settings()
    s.level = level
    self:NewGame()
    self:Fit()
end

function MS:Menu()
    local function check(fn) return fn end
    local s = function() return MS:Settings() end
    return {
        { "Game", {
            { "New", function() MS:NewGame() end, shortcut = "F2" },
            "-",
            { "Beginner", function() MS:SetLevel("beginner") end, checked = check(function() return s().level == "beginner" end) },
            { "Intermediate", function() MS:SetLevel("intermediate") end, checked = check(function() return s().level == "intermediate" end) },
            { "Expert", function() MS:SetLevel("expert") end, checked = check(function() return s().level == "expert" end) },
            { "Custom...", function() OpenDialog(customSpec) end, checked = check(function() return s().level == "custom" end) },
            "-",
            { "Marks (?)", function() s().marks = not s().marks end, checked = check(function() return s().marks end) },
            { "Color", function() s().color = not s().color; MS:Redraw() end, checked = check(function() return s().color end) },
            { "Sound", function() s().sound = not s().sound end, checked = check(function() return s().sound end) },
            "-",
            { "Best Times...", function() MS:ShowBest() end },
            "-",
            { "Exit", function() if MS.win then MS.win:Close() end end },
        } },
        { "Help", {
            { "Contents", function() MS:Help() end, shortcut = "F1" },
            { "Search for Help on...", function() MS:Help() end },
            { "Using Help", function() MS:Help() end },
            "-",
            { "About Minesweeper", function()
                MessageBox("About Minesweeper", "Windows XP\nMinesweeper\nby Robert Donner and Curt Johnson\n\nCopyright (C) 1981-2001 Microsoft Corp.\n\nThis product is licensed to:\n" ..
                    (UnitName and (pcall(UnitName, "player") and (UnitName("player") or "Player")) or "Player"), "info", { "OK" })
            end },
        } },
    }
end

function MS:Help()
    MessageBox("Minesweeper Help",
        "The object of Minesweeper is to locate all the mines as quickly as possible without uncovering any of them.\n\n" ..
        "Left-click a square to uncover it. Right-click to place a flag (and a question mark).\n" ..
        "Click a number with both mouse buttons (or the middle button) to uncover its neighbours when all of its mines are flagged.",
        "info", { "OK" })
end

function MS:Open()
    if not WMReady() then return end
    if not self.win then
        local wm = ns.WM
        self:Settings()
        local cols, rows = self:Dims()
        local ow, oh = OuterSize(cols * 16 + 24, rows * 16 + 67, true)
        local win = wm:CreateWindow{
            id = "winmine", title = "Minesweeper", icon = Games.ICON_MINE16,
            w = ow, h = oh,
            resizable = false, maximizable = false, taskbar = true,
            onClose = function() MS:StopTimer(); MS:CancelPress() end,
            onResize = function() pcall(MS.Layout, MS) end,
            onHide = function() pcall(MS.CancelPress, MS) end,
        }
        self.win = win
        local bar = MenuBar(win, self:Menu())
        self.body = MakeBody(win, bar)
        self:NewGame()
    end
    local fresh = not self.win:IsOpen()
    self.win:Open()
    if self.win.Focus then self.win:Focus() end
    if self.status == nil or (fresh and self.status ~= "ready") then self:NewGame() end
    self:Fit()
    self:Layout()
    self:Redraw()
end

---------------------------------------------------------------------------------------------------
---------------------------------------------------------------------------------------------------
-- SOLITAIRE (Klondike)
---------------------------------------------------------------------------------------------------
---------------------------------------------------------------------------------------------------
local SOL = {}
Games.Sol = SOL

local CW, CH = 71, 96
local CELLW, CELLH = 146, 194
local CARD_BACK0, SLOT_O, SLOT_X, SLOT_EMPTY = 52, 64, 65, 66
local DOWN_DY, UP_DY = 3, 15
local STATUS_H = 20
local LAYERS = { "BACKGROUND", "BORDER", "ARTWORK", "OVERLAY" }
local FELT = { 0, 0x80 / 255, 0 }

local function CardTC(tex, idx)
    local c, r = idx % 14, floor(idx / 14)
    tex:SetTexCoord(c * CELLW / 2048, (c * CELLW + 2 * CW) / 2048, r * CELLH / 1024, (r * CELLH + 2 * CH) / 1024)
end

local function SetZ(tex, z)
    z = max(0, min(63, z))
    tex:SetDrawLayer(LAYERS[floor(z / 16) + 1], (z % 16) - 8)
end

local function IsRed(c) return c.suit == 2 or c.suit == 3 end

function SOL:Settings()
    local g = DB()
    if type(g.sol) ~= "table" then g.sol = {} end
    local s = g.sol
    if s.draw == nil then s.draw = 3 end
    if s.scoring == nil then s.scoring = "standard" end   -- standard | vegas | none
    if s.timed == nil then s.timed = true end
    if s.status == nil then s.status = true end
    if s.back == nil then s.back = 2 end
    return s
end

---------------------------------------------------------------------------------------------------
-- model
---------------------------------------------------------------------------------------------------
function SOL:Deal()
    self:StopAnim(true)
    local s = self:Settings()
    local deck = {}
    for suit = 1, 4 do
        for rank = 1, 13 do
            deck[#deck + 1] = { suit = suit, rank = rank, up = false, idx = (suit - 1) * 13 + rank - 1 }
        end
    end
    for i = #deck, 2, -1 do
        local j = random(1, i)
        deck[i], deck[j] = deck[j], deck[i]
    end
    self.cards = {}
    for i, c in ipairs(deck) do self.cards[i] = c end
    self.stock, self.waste = {}, {}
    self.found = { {}, {}, {}, {} }
    self.tab = { {}, {}, {}, {}, {}, {}, {} }
    local n = 1
    for col = 1, 7 do
        for row = 1, col do
            local c = deck[n]; n = n + 1
            c.up = (row == col)
            tinsert(self.tab[col], c)
        end
    end
    for i = n, 52 do tinsert(self.stock, deck[i]) end
    self.passes = 0
    self.wasteShow = 0     -- draw three: how many waste cards are fanned
    if s.scoring == "vegas" then self.score = -52 else self.score = 0 end
    self.seconds = 0
    self.started = false
    self.won = false
    self.undo = nil
    self:StopTimer()
    self:Render()
end

function SOL:Snapshot()
    local function copy(p) local t = {} for i, c in ipairs(p) do t[i] = { c, c.up } end return t end
    local snap = { stock = copy(self.stock), waste = copy(self.waste), found = {}, tab = {},
                   score = self.score, passes = self.passes, wasteShow = self.wasteShow }
    for i = 1, 4 do snap.found[i] = copy(self.found[i]) end
    for i = 1, 7 do snap.tab[i] = copy(self.tab[i]) end
    self.undo = snap
end

function SOL:Undo()
    local u = self.undo
    if not u or self.won then return end
    local function restore(src) local t = {} for i, e in ipairs(src) do e[1].up = e[2]; t[i] = e[1] end return t end
    self.stock, self.waste = restore(u.stock), restore(u.waste)
    for i = 1, 4 do self.found[i] = restore(u.found[i]) end
    for i = 1, 7 do self.tab[i] = restore(u.tab[i]) end
    if self:Settings().scoring ~= "none" then self.score = u.score end
    self.passes, self.wasteShow = u.passes, u.wasteShow
    self.undo = nil
    self:Render()
end

function SOL:AddScore(d)
    local s = self:Settings()
    if s.scoring == "none" then return end
    self.score = self.score + d
    if s.scoring == "standard" and self.score < 0 then self.score = 0 end
end

function SOL:StartTimer()
    if self.started then return end
    self.started = true
    if not (C_Timer and C_Timer.NewTicker) then return end
    self:StopTimer()
    self.ticker = C_Timer.NewTicker(1, function()
        if SOL.won or not SOL.win or not SOL.win:IsOpen() then SOL:StopTimer() return end
        SOL.seconds = SOL.seconds + 1
        local s = SOL:Settings()
        if s.timed and s.scoring == "standard" and SOL.seconds % 10 == 0 then SOL:AddScore(-2) end
        pcall(SOL.DrawStatus, SOL)
    end)
end

function SOL:StopTimer()
    if self.ticker then pcall(self.ticker.Cancel, self.ticker) end
    self.ticker = nil
end

function SOL:CanFound(c, f)
    local pile = self.found[f]
    local top = pile[#pile]
    if not top then return c.rank == 1 end
    return top.suit == c.suit and c.rank == top.rank + 1
end

function SOL:CanTab(c, t)
    local pile = self.tab[t]
    local top = pile[#pile]
    if not top then return c.rank == 13 end
    return top.up and IsRed(top) ~= IsRed(c) and c.rank == top.rank - 1
end

-- where a card currently is: kind ("stock"|"waste"|"found"|"tab"), pile index, position
function SOL:Locate(card)
    for i, c in ipairs(self.stock) do if c == card then return "stock", 0, i end end
    for i, c in ipairs(self.waste) do if c == card then return "waste", 0, i end end
    for f = 1, 4 do for i, c in ipairs(self.found[f]) do if c == card then return "found", f, i end end end
    for t = 1, 7 do for i, c in ipairs(self.tab[t]) do if c == card then return "tab", t, i end end end
end

function SOL:PileOf(kind, n)
    if kind == "stock" then return self.stock end
    if kind == "waste" then return self.waste end
    if kind == "found" then return self.found[n] end
    if kind == "tab" then return self.tab[n] end
end

-- move cards [pos..#src] of (kind, n) onto target; returns true if done
function SOL:Move(kind, n, pos, tkind, tn)
    local src = self:PileOf(kind, n)
    local dst = self:PileOf(tkind, tn)
    if not src or not dst or src == dst then return false end
    local moving = {}
    for i = pos, #src do moving[#moving + 1] = src[i] end
    if #moving == 0 then return false end
    local first = moving[1]
    if tkind == "found" then
        if #moving ~= 1 or not self:CanFound(first, tn) then return false end
    elseif tkind == "tab" then
        if not self:CanTab(first, tn) then return false end
    else
        return false
    end
    self:Snapshot()
    self:StartTimer()
    for i = #src, pos, -1 do tremove(src, i) end
    for _, c in ipairs(moving) do tinsert(dst, c) end
    local s = self:Settings()
    if kind == "waste" then
        self.wasteShow = max(0, self.wasteShow - 1)
        if s.draw == 3 and self.wasteShow == 0 and #self.waste > 0 then self.wasteShow = 1 end
    end
    -- scoring
    if s.scoring == "standard" then
        if tkind == "found" and kind ~= "found" then self:AddScore(10)
        elseif tkind == "tab" and kind == "waste" then self:AddScore(5)
        elseif tkind == "tab" and kind == "found" then self:AddScore(-15) end
    elseif s.scoring == "vegas" then
        if tkind == "found" and kind ~= "found" then self:AddScore(5)
        elseif tkind == "tab" and kind == "found" then self:AddScore(-5) end
    end
    self:CheckWin()
    return true
end

function SOL:FlipTab(t)
    local pile = self.tab[t]
    local top = pile[#pile]
    if top and not top.up then
        self:Snapshot()
        top.up = true
        if self:Settings().scoring == "standard" then self:AddScore(5) end
        self:StartTimer()
        return true
    end
end

function SOL:DrawStock()
    local s = self:Settings()
    self:StartTimer()
    if #self.stock == 0 then
        if #self.waste == 0 then return end
        -- redeal: Vegas allows 1 pass (draw one) / 3 passes (draw three)
        if s.scoring == "vegas" and self.passes + 1 >= (s.draw == 3 and 3 or 1) then return end
        self:Snapshot()
        for i = #self.waste, 1, -1 do
            local c = tremove(self.waste, i)
            c.up = false
            tinsert(self.stock, c)
        end
        self.passes = self.passes + 1
        self.wasteShow = 0
        if s.scoring == "standard" then
            if s.draw == 1 then self:AddScore(-100)
            elseif self.passes >= 3 then self:AddScore(-20) end
        end
        return
    end
    self:Snapshot()
    local n = min(s.draw == 3 and 3 or 1, #self.stock)
    for _ = 1, n do
        local c = tremove(self.stock)
        c.up = true
        tinsert(self.waste, c)
    end
    self.wasteShow = n
end

function SOL:CanRedeal()
    local s = self:Settings()
    if s.scoring ~= "vegas" then return true end
    return self.passes + 1 < (s.draw == 3 and 3 or 1)
end

-- move the card to a foundation if it can go (double click / right click)
function SOL:ToFoundation(card)
    local kind, n, pos = self:Locate(card)
    if not kind or kind == "found" or kind == "stock" then return false end
    local pile = self:PileOf(kind, n)
    if pos ~= #pile or not card.up then return false end
    for f = 1, 4 do
        if self:CanFound(card, f) then return self:Move(kind, n, pos, "found", f) end
    end
    return false
end

function SOL:AutoPlay()
    local moved = true
    local any = false
    while moved and not self.won do
        moved = false
        local w = self.waste[#self.waste]
        if w and self:ToFoundation(w) then moved = true end
        for t = 1, 7 do
            local p = self.tab[t]
            local c = p[#p]
            if c and c.up and self:ToFoundation(c) then moved = true end
            local c2 = p[#p]
            if c2 and not c2.up then self:FlipTab(t); moved = true end
        end
        any = any or moved
    end
    return any
end

function SOL:CheckWin()
    local n = 0
    for f = 1, 4 do n = n + #self.found[f] end
    if n == 52 and not self.won then
        self.won = true
        self:StopTimer()
        local s = self:Settings()
        if s.scoring == "standard" and s.timed and self.seconds >= 30 then
            self:AddScore(floor(700000 / self.seconds))
        end
        if C_Timer and C_Timer.After then
            C_Timer.After(0.2, function() pcall(SOL.StartAnim, SOL) end)
        else
            self:StartAnim()
        end
    end
end

---------------------------------------------------------------------------------------------------
-- Solitaire layout / rendering
---------------------------------------------------------------------------------------------------
function SOL:Geometry()
    local k = K(self.win)
    local bw = (self.body and self.body:GetWidth() or 0) / k
    local bh = (self.body and self.body:GetHeight() or 0) / k
    if bw <= 0 then bw, bh = 585, 400 end
    local statusH = self:Settings().status and STATUS_H or 0
    local gap = max(4, floor((bw - 7 * CW) / 8))
    self.geo = { k = k, w = bw, h = bh - statusH, gap = gap, x0 = gap, step = CW + gap, top = 5,
                 tabY = 5 + CH + 12, statusH = statusH }
    return self.geo
end

function SOL:PileXY(kind, n)
    local g = self.geo
    if kind == "stock" then return g.x0, g.top end
    if kind == "waste" then return g.x0 + g.step, g.top end
    if kind == "found" then return g.x0 + (2 + n) * g.step, g.top end
    return g.x0 + (n - 1) * g.step, g.tabY
end

-- tableau spacing that keeps the column inside the window
function SOL:TabSteps(t)
    local pile = self.tab[t]
    local downs, ups = 0, 0
    for i = 1, #pile - 1 do if pile[i].up then ups = ups + 1 else downs = downs + 1 end end
    local up = UP_DY
    local room = self.geo.h - self.geo.tabY - CH - 4
    if ups > 0 and downs * DOWN_DY + ups * up > room then
        up = max(4, floor((room - downs * DOWN_DY) / ups))
    end
    return DOWN_DY, up
end

-- positions of all cards, in XP px of the body, with z order
function SOL:Positions()
    local pos = {}
    local z = 0
    local function put(c, x, y) pos[c] = { x, y, z }; z = z + 1 end
    local s = self:Settings()
    local sx, sy = self:PileXY("stock")
    for i, c in ipairs(self.stock) do
        local d = floor((i - 1) / 10) * 2
        put(c, sx + d, sy + d)
    end
    local wx, wy = self:PileXY("waste")
    local nw = #self.waste
    local fanFrom = nw - ((s.draw == 3) and max(self.wasteShow, 1) or 1) + 1
    for i, c in ipairs(self.waste) do
        local d = floor((max(fanFrom, 1) - 1) / 10) * 2
        if i < fanFrom then d = floor((i - 1) / 10) * 2 end
        local fx = 0
        if s.draw == 3 and i >= fanFrom then fx = (i - fanFrom) * 12 end
        put(c, wx + d + fx, wy + d)
    end
    for f = 1, 4 do
        local fx2, fy = self:PileXY("found", f)
        for i, c in ipairs(self.found[f]) do
            local d = floor((i - 1) / 10) * 2
            put(c, fx2 + d, fy + d)
        end
    end
    for t = 1, 7 do
        local tx, ty = self:PileXY("tab", t)
        local ddn, dup = self:TabSteps(t)
        local y = ty
        for _, c in ipairs(self.tab[t]) do
            put(c, tx, y)
            y = y + (c.up and dup or ddn)
        end
    end
    return pos
end

function SOL:Build()
    if self.table then return end
    local body = self.body
    self.felt = Rect(body, "BACKGROUND", -8, FELT[1], FELT[2], FELT[3])
    self.felt:SetAllPoints(body)
    -- empty-pile marks (stock O / X, waste, foundations, tableau)
    self.slots = {}
    for i = 1, 13 do
        local t = body:CreateTexture(nil, "BORDER")
        t:SetTexture(CARD_TEX)
        CardTC(t, SLOT_EMPTY)
        self.slots[i] = t
    end
    -- status bar
    local sb = CreateFrame("Frame", nil, body)
    sb.bg = Rect(sb, "BACKGROUND", 0, 0xec / 255, 0xe9 / 255, 0xd8 / 255)
    sb.bg:SetAllPoints(sb)
    sb.line = Rect(sb, "BORDER", 0, 0.5, 0.5, 0.5)
    sb.light = Rect(sb, "BORDER", 1, 1, 1, 1)
    sb.text = Text(sb, "OVERLAY", 11)
    sb.text:SetJustifyH("RIGHT")
    self.statusBar = sb
    -- the cards
    local tf = CreateFrame("Frame", nil, body)
    tf:SetAllPoints(body)
    tf:EnableMouse(true)
    tf:SetScript("OnMouseDown", S(function(_, button) SOL:OnDown(button) end))
    tf:SetScript("OnMouseUp", S(function(_, button) SOL:OnUp(button) end))
    tf:SetScript("OnHide", function() pcall(SOL.CancelDrag, SOL) end)
    self.table = tf
    self.tex = {}
    for idx = 0, 51 do
        local t = tf:CreateTexture(nil, "ARTWORK")
        t:SetTexture(CARD_TEX)
        self.tex[idx] = t
    end
    -- dragged cards ride on their own frame above the table
    local df = CreateFrame("Frame", nil, body)
    df:SetAllPoints(body)
    self.drag = df
    self.dragTex = {}
    for i = 1, 24 do
        local t = df:CreateTexture(nil, "ARTWORK", nil, 0)
        t:SetTexture(CARD_TEX)
        SetZ(t, i)
        t:Hide()
        self.dragTex[i] = t
    end
    -- win cascade container (clipped to the felt)
    local af = CreateFrame("Frame", nil, body)
    af:SetAllPoints(body)
    pcall(af.SetClipsChildren, af, true)
    af:EnableMouse(false)
    af:Hide()
    self.animFrame = af
    self.pages = {}
    self:Levels()
end

-- keep table < drag < cascade pages, whatever the window manager did to the frame levels
function SOL:Levels()
    if not self.table then return end
    local base = self.body:GetFrameLevel() or 1
    self.table:SetFrameLevel(base + 1)
    self.drag:SetFrameLevel(base + 2)
    self.animFrame:SetFrameLevel(base + 3)
    for i, p in ipairs(self.pages) do p:SetFrameLevel(base + 3 + i) end
end

function SOL:DrawStatus()
    local sb = self.statusBar
    if not sb then return end
    local s = self:Settings()
    sb:SetShown(s.status)
    local parts = {}
    if s.scoring == "standard" then parts[#parts + 1] = "Score: " .. self.score
    elseif s.scoring == "vegas" then
        parts[#parts + 1] = "Score: " .. (self.score < 0 and ("-$" .. (-self.score)) or ("$" .. self.score))
    end
    if s.timed then parts[#parts + 1] = "Time: " .. self.seconds end
    sb.text:SetText(table.concat(parts, "   "))
end

function SOL:Render()
    if not self.table or not self.cards then return end
    local g = self:Geometry()
    local k = g.k
    local body = self.body
    local s = self:Settings()
    -- slots
    local sx, sy = self:PileXY("stock")
    local slot = 1
    local function slotAt(x, y, idx)
        local t = self.slots[slot]; slot = slot + 1
        CardTC(t, idx)
        Place(t, body, x, y, CW, CH, k)
        t:Show()
    end
    slotAt(sx, sy, (#self.stock == 0 and not self:CanRedeal()) and SLOT_X or SLOT_O)
    for f = 1, 4 do local x, y = self:PileXY("found", f); slotAt(x, y, SLOT_EMPTY) end
    for t = 1, 7 do local x, y = self:PileXY("tab", t); slotAt(x, y, SLOT_EMPTY) end
    for i = slot, #self.slots do self.slots[i]:Hide() end
    -- cards
    local pos = self:Positions()
    self.pos = pos
    local back = CARD_BACK0 + (s.back or 0) % 12
    for _, c in ipairs(self.cards) do
        local t = self.tex[c.idx]
        local p = pos[c]
        if p and not (self.dragging and self.dragSet and self.dragSet[c]) then
            CardTC(t, c.up and c.idx or back)
            Place(t, self.table, p[1], p[2], CW, CH, k)
            SetZ(t, p[3])
            t:Show()
        else
            t:Hide()
        end
    end
    -- status bar
    local sb = self.statusBar
    sb:ClearAllPoints()
    sb:SetPoint("BOTTOMLEFT", body, "BOTTOMLEFT", 0, 0)
    sb:SetPoint("BOTTOMRIGHT", body, "BOTTOMRIGHT", 0, 0)
    sb:SetHeight(STATUS_H * k)
    sb.line:ClearAllPoints(); sb.line:SetPoint("TOPLEFT", sb); sb.line:SetPoint("TOPRIGHT", sb); sb.line:SetHeight(max(k, 0.5))
    sb.light:ClearAllPoints(); sb.light:SetPoint("TOPLEFT", sb, "TOPLEFT", 0, -k); sb.light:SetPoint("TOPRIGHT", sb, "TOPRIGHT", 0, -k); sb.light:SetHeight(max(k, 0.5))
    SetFont(sb.text, 11)
    sb.text:ClearAllPoints()
    sb.text:SetPoint("RIGHT", sb, "RIGHT", -10 * k, -k * 0.5)
    self:DrawStatus()
end

---------------------------------------------------------------------------------------------------
-- Solitaire mouse
---------------------------------------------------------------------------------------------------
function SOL:CursorXY()
    if not GetCursorPosition or not self.body then return nil end
    local x, y = GetCursorPosition()
    local s = self.body:GetEffectiveScale() or 1
    local l, t = self.body:GetLeft(), self.body:GetTop()
    if not l or not t then return nil end
    local k = (self.geo and self.geo.k) or K(self.win)
    return (x / s - l) / k, (t - y / s) / k
end

local function Inside(px, py, x, y, w, h) return px >= x and px < x + w and py >= y and py < y + h end

-- topmost card / pile under the point: card, kind, n, pos
function SOL:HitTest(px, py)
    local pos = self.pos or {}
    local best, bz
    for c, p in pairs(pos) do
        if Inside(px, py, p[1], p[2], CW, CH) and (not bz or p[3] > bz) then best, bz = c, p[3] end
    end
    if best then
        local kind, n, i = self:Locate(best)
        return best, kind, n, i
    end
    -- empty piles
    local x, y = self:PileXY("stock")
    if Inside(px, py, x, y, CW, CH) then return nil, "stock", 0, 0 end
    x, y = self:PileXY("waste")
    if Inside(px, py, x, y, CW, CH) then return nil, "waste", 0, 0 end
    for f = 1, 4 do x, y = self:PileXY("found", f); if Inside(px, py, x, y, CW, CH) then return nil, "found", f, 0 end end
    for t = 1, 7 do x, y = self:PileXY("tab", t); if Inside(px, py, x, y, CW, CH) then return nil, "tab", t, 0 end end
end

function SOL:OnDown(button)
    if self.anim then self:StopAnim(); return end
    if self.win and self.win.Focus then pcall(self.win.Focus, self.win) end
    self:Levels()
    local px, py = self:CursorXY()
    if not px then return end
    if button == "RightButton" then
        if self:AutoPlay() then self:Render() end
        return
    end
    if button ~= "LeftButton" then return end
    local card, kind, n, i = self:HitTest(px, py)
    self.down = { x = px, y = py, card = card, kind = kind, n = n, i = i, t = Now() }
    if card and card.up and (kind == "tab" or (kind == "waste" and i == #self.waste) or
        (kind == "found" and i == #self.found[n])) then
        local p = self.pos[card]
        self.down.dx, self.down.dy = px - p[1], py - p[2]
        self.down.canDrag = true
        self.table:SetScript("OnUpdate", function() pcall(SOL.DragUpdate, SOL) end)
    end
end

function SOL:DragUpdate()
    local d = self.down
    if not d then self.table:SetScript("OnUpdate", nil) return end
    -- released somewhere we got no OnMouseUp for: drop it there
    if IsMouseButtonDown and not IsMouseButtonDown("LeftButton") then
        self.upFrames = (self.upFrames or 0) + 1
        if self.upFrames >= 3 then self.upFrames = 0; self:OnUp("LeftButton") return end
    else
        self.upFrames = 0
    end
    local px, py = self:CursorXY()
    if not px then return end
    if not self.dragging then
        if abs(px - d.x) + abs(py - d.y) < 3 then return end
        -- start dragging card d.card and everything on top of it
        local pile = self:PileOf(d.kind, d.n)
        self.dragging = {}
        self.dragSet = {}
        for j = d.i, #pile do
            self.dragging[#self.dragging + 1] = pile[j]
            self.dragSet[pile[j]] = true
        end
        self:Render()
    end
    local k = self.geo.k
    local x0, y0 = px - d.dx, py - d.dy
    local _, up = DOWN_DY, UP_DY
    if d.kind == "tab" then _, up = self:TabSteps(d.n) end
    for j, c in ipairs(self.dragging) do
        local t = self.dragTex[j]
        if t then
            CardTC(t, c.idx)
            Place(t, self.drag, x0, y0 + (j - 1) * up, CW, CH, k)
            t:Show()
        end
    end
    d.lastX, d.lastY = x0, y0
end

function SOL:CancelDrag()
    if self.table then self.table:SetScript("OnUpdate", nil) end
    for _, t in ipairs(self.dragTex or {}) do t:Hide() end
    self.dragging, self.dragSet, self.down = nil, nil, nil
end

function SOL:OnUp(button)
    if button ~= "LeftButton" then return end
    local d = self.down
    self.table:SetScript("OnUpdate", nil)
    if not d then return end
    if self.dragging then
        -- drop: the pile whose top card overlaps the dragged card the most
        local x0, y0 = d.lastX or d.x, d.lastY or d.y
        local bestA, bk, bn = 0, nil, nil
        local function try(kind, n)
            local pile = self:PileOf(kind, n)
            local tx, ty
            local top = pile[#pile]
            if top and self.pos[top] then tx, ty = self.pos[top][1], self.pos[top][2]
            else tx, ty = self:PileXY(kind, n) end
            local ox = min(x0 + CW, tx + CW) - max(x0, tx)
            local oy = min(y0 + CH, ty + CH) - max(y0, ty)
            if ox > 0 and oy > 0 and ox * oy > bestA then
                local first = self.dragging[1]
                local ok
                if kind == "found" then ok = #self.dragging == 1 and self:CanFound(first, n)
                else ok = self:CanTab(first, n) end
                if ok and not (kind == d.kind and n == d.n) then bestA, bk, bn = ox * oy, kind, n end
            end
        end
        for f = 1, 4 do try("found", f) end
        for t = 1, 7 do try("tab", t) end
        local kind, n, i = d.kind, d.n, d.i
        self:CancelDrag()
        if bk then self:Move(kind, n, i, bk, bn) end
        self:Render()
        return
    end
    self:CancelDrag()
    -- a click
    local px, py = self:CursorXY()
    local card, kind, n, i = self:HitTest(px or d.x, py or d.y)
    if kind ~= d.kind or n ~= d.n then return end
    local now = Now()
    local dbl = self.lastClick and self.lastClick.card == card and card ~= nil and (now - self.lastClick.t) < 0.45
    self.lastClick = { card = card, t = now }
    if kind == "stock" then
        self:DrawStock()
        self.lastClick = nil
    elseif kind == "tab" and card and not card.up and i == #self.tab[n] then
        self:FlipTab(n)
        self.lastClick = nil
    elseif dbl and card and card.up then
        self:ToFoundation(card)
        self.lastClick = nil
    end
    self:Render()
end

---------------------------------------------------------------------------------------------------
-- the win cascade: cards leave the foundations one by one, bounce along the bottom and leave a
-- trail (each step stamps a copy that stays). 64 ordered stamps per page (4 draw layers x 16
-- sublevels), one frame level per page.
---------------------------------------------------------------------------------------------------
local MAX_PAGES = 60

function SOL:Stamp(idx, x, y)
    local n = self.stamps
    if n >= MAX_PAGES * 64 then return end
    local pageI = floor(n / 64) + 1
    local page = self.pages[pageI]
    if not page then
        page = CreateFrame("Frame", nil, self.animFrame)
        page:SetAllPoints(self.animFrame)
        page.tex = {}
        self.pages[pageI] = page
        page:SetFrameLevel((self.animFrame:GetFrameLevel() or 1) + pageI)
    end
    page:Show()
    local slot = n % 64 + 1
    local t = page.tex[slot]
    if not t then
        t = page:CreateTexture(nil, "ARTWORK")
        t:SetTexture(CARD_TEX)
        SetZ(t, slot - 1)
        page.tex[slot] = t
    end
    CardTC(t, idx)
    Place(t, page, x, y, CW, CH, self.geo.k)
    t:Show()
    self.stamps = n + 1
end

function SOL:NextFlyer()
    local a = self.anim
    -- foundations in turn, kings first
    for _ = 1, 4 do
        a.f = a.f % 4 + 1
        local pile = self.found[a.f]
        if #pile > 0 then
            local c = tremove(pile)
            local p = self.pos and self.pos[c]
            local x, y
            if p then x, y = p[1], p[2] else x, y = self:PileXY("found", a.f) end
            local vx = random(2, 6) * (random(0, 1) == 0 and -1 or 1)
            local vy = -random(0, 8)
            a.card = { c = c, x = x, y = y, vx = vx, vy = vy, lx = -999, ly = -999 }
            self:Render()
            return true
        end
    end
    return false
end

function SOL:AnimStep()
    local a = self.anim
    if not a then return end
    local g = self.geo
    local fc = a.card
    if not fc then
        if not self:NextFlyer() then self:StopAnim() return end
        fc = a.card
    end
    fc.vy = fc.vy + 0.6
    fc.x = fc.x + fc.vx
    fc.y = fc.y + fc.vy
    local floorY = g.h - CH
    if fc.y > floorY then
        fc.y = floorY
        fc.vy = -fc.vy * 0.75
        if abs(fc.vy) < 1 then fc.vy = 0 end
    end
    if (abs(fc.x - fc.lx) + abs(fc.y - fc.ly)) >= 5 then
        self:Stamp(fc.c.idx, fc.x, fc.y)
        fc.lx, fc.ly = fc.x, fc.y
    end
    if fc.x < -CW or fc.x > g.w then a.card = nil end
end

function SOL:StartAnim()
    if not self.table then return end
    self:Geometry()
    self:Render()
    self:Levels()
    self.stamps = 0
    self.anim = { f = 0, acc = 0 }
    self.animFrame:Show()
    self.animFrame:SetScript("OnUpdate", function(_, elapsed)
        local a = SOL.anim
        if not a then return end
        a.acc = min(a.acc + elapsed, 0.1)
        while a.acc >= 1 / 60 and SOL.anim do
            a.acc = a.acc - 1 / 60
            local ok, err = pcall(SOL.AnimStep, SOL)
            if not ok then report(err); SOL:StopAnim() end
        end
    end)
end

function SOL:StopAnim(silent)
    if not self.anim then
        if silent then self:ClearStamps() end
        return
    end
    self.anim = nil
    if self.animFrame then self.animFrame:SetScript("OnUpdate", nil) end
    if silent then self:ClearStamps() return end
    MessageBox("Solitaire", "Deal again?", "question", { "Yes", "No" }, function(btn)
        if btn == "Yes" or btn == 1 then SOL:Deal() end
    end)
end

function SOL:ClearStamps()
    for _, p in ipairs(self.pages or {}) do
        for _, t in pairs(p.tex) do t:Hide() end
        p:Hide()
    end
    self.stamps = 0
    if self.animFrame then self.animFrame:Hide() end
end

---------------------------------------------------------------------------------------------------
-- Solitaire dialogs and menu
---------------------------------------------------------------------------------------------------
local deckSpec = {
    id = "sol_deck", title = "Select Card Back", w = 6 * 79 + 16, h = 2 * 104 + 52,
    build = function(dlg, body)
        dlg.backs = {}
        dlg.sel = Rect(body, "BORDER", 0, 0, 0, 0.6)
        for i = 0, 11 do
            local b = CreateFrame("Button", nil, body)
            b.tex = b:CreateTexture(nil, "ARTWORK")
            b.tex:SetTexture(CARD_TEX)
            CardTC(b.tex, CARD_BACK0 + i)
            b.tex:SetAllPoints(b)
            b:SetScript("OnClick", S(function()
                local now = Now()
                if dlg.choice == i and dlg.lastT and now - dlg.lastT < 0.45 then
                    SOL:Settings().back = i; dlg:Close(); SOL:Render(); return
                end
                dlg.choice, dlg.lastT = i, now
                dlg:Layout()
            end))
            dlg.backs[i] = dlg:Add(b, 12 + (i % 6) * 79, 10 + floor(i / 6) * 104, CW, CH)
        end
        dlg:Button("OK", 6 * 79 + 16 - 2 * 81 - 4, 2 * 104 + 20, 75, 23, function()
            SOL:Settings().back = dlg.choice or 0; dlg:Close(); SOL:Render()
        end)
        dlg:Button("Cancel", 6 * 79 + 16 - 81 - 4, 2 * 104 + 20, 75, 23, function() dlg:Close() end)
    end,
    refresh = function(dlg) dlg.choice = SOL:Settings().back or 0 end,
    layout = function(dlg, k)
        local i = dlg.choice or 0
        Place(dlg.sel, dlg.body, 12 + (i % 6) * 79 - 4, 10 + floor(i / 6) * 104 - 4, CW + 8, CH + 8, k)
    end,
}

local optSpec = {
    id = "sol_options", title = "Options", w = 280, h = 214,
    build = function(dlg, body)
        local wm = ns.WM
        dlg:Label("Draw", 14, 10, nil, 11, "bold")
        dlg:Label("Scoring", 150, 10, nil, 11, "bold")
        dlg.tmp = {}
        dlg.boxes = {}
        local tmp = dlg.tmp
        local function opt(label, x, y, radio, get, set)
            local b
            if wm and wm.CheckBox then
                local ok, res = pcall(wm.CheckBox, wm, body, label, function() set(); dlg:Paint() end, radio)
                if ok then b = res end
            end
            if not b then return end
            b.get = get
            dlg.boxes[#dlg.boxes + 1] = b
            dlg:Add(b, x, y, 120, 15)
        end
        opt("Draw One", 14, 30, true, function() return tmp.draw == 1 end, function() tmp.draw = 1 end)
        opt("Draw Three", 14, 52, true, function() return tmp.draw == 3 end, function() tmp.draw = 3 end)
        opt("Standard", 150, 30, true, function() return tmp.scoring == "standard" end, function() tmp.scoring = "standard" end)
        opt("Vegas", 150, 52, true, function() return tmp.scoring == "vegas" end, function() tmp.scoring = "vegas" end)
        opt("None", 150, 74, true, function() return tmp.scoring == "none" end, function() tmp.scoring = "none" end)
        opt("Timed game", 14, 108, false, function() return tmp.timed end, function() tmp.timed = not tmp.timed end)
        opt("Status bar", 14, 130, false, function() return tmp.status end, function() tmp.status = not tmp.status end)
        function dlg:Paint()
            for _, b in ipairs(self.boxes) do if b.SetChecked then b:SetChecked(b.get() and true or false) end end
        end
        dlg:Button("OK", 280 - 2 * 81 - 8, 214 - 34, 75, 23, function()
            local st = SOL:Settings()
            local redeal = (st.draw ~= tmp.draw) or (st.scoring ~= tmp.scoring)
            st.draw, st.scoring, st.timed, st.status = tmp.draw, tmp.scoring, tmp.timed, tmp.status
            dlg:Close()
            if redeal then SOL:Deal() else SOL:Render() end
        end)
        dlg:Button("Cancel", 280 - 81 - 8, 214 - 34, 75, 23, function() dlg:Close() end)
    end,
    refresh = function(dlg)
        local st = SOL:Settings()
        dlg.tmp.draw, dlg.tmp.scoring, dlg.tmp.timed, dlg.tmp.status = st.draw, st.scoring, st.timed, st.status
        dlg:Paint()
    end,
}

function SOL:Menu()
    return {
        { "Game", {
            { "Deal", function() SOL:Deal() end, shortcut = "F2" },
            "-",
            { "Undo", function() SOL:Undo() end, disabled = function() return not SOL.undo end },
            { "Deck...", function() OpenDialog(deckSpec) end },
            { "Options...", function() OpenDialog(optSpec) end },
            "-",
            { "Exit", function() if SOL.win then SOL.win:Close() end end },
        } },
        { "Help", {
            { "Contents", function() SOL:Help() end, shortcut = "F1" },
            { "Search for Help on...", function() SOL:Help() end },
            { "How to Use Help", function() SOL:Help() end },
            "-",
            { "About Solitaire", function()
                MessageBox("About Solitaire", "Microsoft (R) Solitaire Version 5.1\nby Wes Cherry\n\nCopyright (C) 1981-2001 Microsoft Corp.", "info", { "OK" })
            end },
        } },
    }
end

function SOL:Help()
    MessageBox("Solitaire Help",
        "Build the four foundations up by suit from Ace to King.\n\n" ..
        "On the tableau, build down in alternating colors. Drag cards to move them, double-click a card to send it to a foundation, " ..
        "right-click to play every card that can go up. Click the deck to deal.",
        "info", { "OK" })
end

function SOL:Open()
    if not WMReady() then return end
    if not self.win then
        local wm = ns.WM
        local ow, oh = OuterSize(585, 400 + STATUS_H, true)
        local win = wm:CreateWindow{
            id = "sol", title = "Solitaire", icon = Games.ICON_SOL16,
            w = ow, h = oh, minW = 300, minH = 260,
            resizable = true, maximizable = true, taskbar = true,
            onClose = function() SOL:StopTimer(); SOL:StopAnim(true); SOL:CancelDrag() end,
            onResize = function() if SOL.table then pcall(SOL.Render, SOL); pcall(SOL.Levels, SOL) end end,
            onFocus = function() pcall(SOL.Levels, SOL) end,
            onHide = function() pcall(SOL.CancelDrag, SOL) end,
        }
        self.win = win
        local bar = MenuBar(win, self:Menu())
        self.body = MakeBody(win, bar)
        self:Build()
    end
    local fresh = not self.win:IsOpen()
    self.win:Open()
    if self.win.Focus then self.win:Focus() end
    if not self.cards or fresh or (self.won and not self.anim) then self:Deal() end
    self:Levels()
    self:Render()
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
    local ok, err = pcall(wm.RegisterApp, wm, {
        id = "winmine", name = "Minesweeper", icon = Games.ICON_MINE16, icon32 = Games.ICON_MINE32, iconLarge = Games.ICON_MINE32,
        launch = function() local ok2, e = pcall(MS.Open, MS); if not ok2 then report(e) end end,
        startMenu = "games", order = 40,
    })
    if not ok then report(err) end
    ok, err = pcall(wm.RegisterApp, wm, {
        id = "sol", name = "Solitaire", icon = Games.ICON_SOL16, icon32 = Games.ICON_SOL32, iconLarge = Games.ICON_SOL32,
        launch = function() local ok2, e = pcall(SOL.Open, SOL); if not ok2 then report(e) end end,
        startMenu = "games", order = 50,
    })
    if not ok then report(err) end
    return true
end

if not Register() then
    ns.RegisterCallback("INIT", function() Register() end)
end

ns.RegisterCallback("LAYOUT", function()
    if MS.win and MS.win.IsOpen and MS.win:IsOpen() then pcall(MS.Layout, MS); pcall(MS.Fit, MS) end
    if SOL.win and SOL.win.IsOpen and SOL.win:IsOpen() then pcall(SOL.Render, SOL) end
end)
