--[[ RetroCRT - Paint.lua
     Microsoft Paint 5.1 (Windows XP) as a shell app: "mspaint" in Start > All Programs > Accessories.

       untitled - Paint                                   [_][o][X]
       File  Edit  View  Image  Colors  Help
       [tool box ] [ gray workspace  [white canvas]o           ]
       [16 tools ] [                        o      o           ]
       [options  ] [                                           ]
       [FG/BG][28 colours of the classic palette]
       For Help, click Help Topics on the Help Menu. | x,y | WxH |

     Drawing is real and vector based: every operation is stored as compact data (doc.ops, kept in
     ns.db.paint so the picture survives /reload) and drawn with Line objects (CreateLine) and
     textures. Tools: free-form select / select (rectangle selection: move, clear, select all),
     eraser (paints the background colour), fill with colour, pick colour, magnifier (1x 2x 6x 8x,
     mouse wheel scrolls), pencil (1 px), brush (12 shapes), airbrush (3 sizes, sprays while held),
     text (click/drag a box, type, click elsewhere to commit), line, curve (two bends), rectangle,
     polygon (double-click or click the start point to close), ellipse, rounded rectangle (outline /
     outline + fill / fill). Left button = foreground colour, right button = background colour.
     Undo / Repeat (20 steps; Ctrl+Z / Ctrl+Y while the mouse is over the canvas when the client
     has IsKeyDown), Clear Image, Flip/Rotate, Invert Colors, Attributes (canvas size), canvas resize
     handles, Edit Colors (XP basic colours), Save / Save As / Open (pictures in "My Pictures" =
     ns.db.paint.files), About Paint.

     Fill (a vector picture has no pixels to flood): the topmost thing under the cursor decides -
       * a stroke, line, curve, text or shape outline: that object is recoloured;
       * the inside of a closed shape (rectangle / ellipse / rounded rectangle / polygon): the
         interior is filled right above that shape (later strokes stay on top);
       * a filled interior: it is recoloured;
       * empty canvas: the paper (background) colour changes; enclosed, untouched interiors of
         outline-only shapes keep the old colour (like a real flood fill).
     Pick colour uses the same hit test. Paint order: every operation gets an ordered bucket
     (frame "sheet" x draw layer x sublevel); consecutive single-colour operations of the same
     colour share one. Primitive cap ~6000 -> the XP "not enough memory" message box.

     Layers: inside the WM window (strata TOOLTIP, 100 levels per window): the paint frames use
     window content +1 .. +30. Art: Media/paint_ui.tga (tools/build_paint_assets.py,
     tools/paint_src/: Microsoft Paint toolbox art as recreated by jspaint + XP icons from the winXP
     clone) - Microsoft art, personal use. ]]

local ADDON, ns = ...

local Paint = {}
ns.Paint = Paint

local floor, ceil, max, min, abs, sqrt = math.floor, math.ceil, math.max, math.min, math.abs, math.sqrt
local tremove, tinsert = table.remove, table.insert

local MEDIA = ns.MEDIA or "Interface\\AddOns\\RetroCRT\\Media\\"
local TEX = MEDIA .. "paint_ui"
local D = {}   -- constants (kept in one table: Lua 5.1 allows 200 locals per function)
D.TEX_DASH = MEDIA .. "paint_dash"
D.TEX_DITHER = MEDIA .. "paint_dither"
local FONT = MEDIA .. "xp_font\\tahoma.ttf"
D.FONT_BOLD = MEDIA .. "xp_font\\tahomabd.ttf"

---------------------------------------------------------------------------------------------------
-- constants (XP pixels)
---------------------------------------------------------------------------------------------------
D.TOOL_W, D.COLOR_H, D.STATUS_H = 57, 48, 22
D.MARGIN = 3                 -- workspace edge -> canvas
D.WIN_W, D.WIN_H = 620, 480    -- default outer window size
D.MAX_PRIMS = 6000
D.SHEET_OPS = 32             -- buckets per sheet frame (4 draw layers x 8 sublevel pairs)
D.MAX_SHEETS = 16
D.MAX_UNDO = 20
D.RR = 8                     -- rounded rectangle corner radius
D.TEXT_SIZE = 13             -- canvas text (px)
D.LAYERS = { "BACKGROUND", "BORDER", "ARTWORK", "OVERLAY" }

local function rgb(h) return { floor(h / 65536) / 255, floor(h / 256) % 256 / 255, h % 256 / 255 } end
local C = {
    FACE = rgb(0xECE9D8), WHITE = rgb(0xFFFFFF), BLACK = rgb(0x000000),
    LIGHT = rgb(0xF1EFE2), SHADOW = rgb(0xACA899), DARK = rgb(0x716F64),
    WORKSPACE = rgb(0x808080), HILITE = rgb(0x316AC5), NAVY = rgb(0x000080),
}

local PALETTE = {
    0x000000, 0x808080, 0x800000, 0x808000, 0x008000, 0x008080, 0x000080,
    0x800080, 0x808040, 0x004040, 0x0080FF, 0x004080, 0x4000FF, 0x804000,
    0xFFFFFF, 0xC0C0C0, 0xFF0000, 0xFFFF00, 0x00FF00, 0x00FFFF, 0x0000FF,
    0xFF00FF, 0xFFFF80, 0x00FF80, 0x80FFFF, 0x8080FF, 0xFF0080, 0xFF8040,
}
-- XP "Edit Colors" basic colours (6 x 8)
D.BASIC = {
    0xFF8080, 0xFFFF80, 0x80FF80, 0x00FF80, 0x80FFFF, 0x0080FF, 0xFF80C0, 0xFF80FF,
    0xFF0000, 0xFFFF00, 0x80FF00, 0x00FF40, 0x00FFFF, 0x0080C0, 0x8080C0, 0xFF00FF,
    0x804040, 0xFF8040, 0x00FF00, 0x008080, 0x004080, 0x8080FF, 0x800040, 0xFF0080,
    0x800000, 0xFF8000, 0x008000, 0x008040, 0x0000FF, 0x0000A0, 0x800080, 0x8000FF,
    0x400000, 0x804000, 0x004000, 0x004040, 0x000080, 0x000040, 0x400040, 0x400080,
    0x000000, 0x808000, 0x808040, 0x808080, 0x408080, 0xC0C0C0, 0x400040, 0xFFFFFF,
}

local TOOLS = {   -- toolbox order = atlas order (tool i at x = (i-1)*16)
    { id = "free",    name = "Free-Form Select",  help = "Selects a free-form part of the picture to move, copy, or edit." },
    { id = "select",  name = "Select",            help = "Selects a rectangular part of the picture to move, copy, or edit." },
    { id = "eraser",  name = "Eraser/Color Eraser", help = "Erases a portion of the picture, using the selected eraser shape." },
    { id = "fill",    name = "Fill With Color",   help = "Fills an area with the current drawing color." },
    { id = "pick",    name = "Pick Color",        help = "Picks up a color from the picture for drawing." },
    { id = "zoom",    name = "Magnifier",         help = "Changes the magnification." },
    { id = "pencil",  name = "Pencil",            help = "Draws a free-form line one pixel wide." },
    { id = "brush",   name = "Brush",             help = "Draws using a brush with the selected shape and size." },
    { id = "air",     name = "Airbrush",          help = "Draws using an airbrush of the selected size." },
    { id = "text",    name = "Text",              help = "Inserts text into the picture." },
    { id = "line",    name = "Line",              help = "Draws a straight line with the selected line width." },
    { id = "curve",   name = "Curve",             help = "Draws a curved line with the selected line width." },
    { id = "rect",    name = "Rectangle",         help = "Draws a rectangle with the selected fill style." },
    { id = "poly",    name = "Polygon",           help = "Draws a polygon with the selected fill style." },
    { id = "ellipse", name = "Ellipse",           help = "Draws an ellipse with the selected fill style." },
    { id = "rrect",   name = "Rounded Rectangle", help = "Draws a rounded rectangle with the selected fill style." },
}
local TOOL_BY_ID = {}
for i, t in ipairs(TOOLS) do t.index = i; TOOL_BY_ID[t.id] = t end
D.OPTS = { free = "trans", select = "trans", text = "trans", eraser = "eraser", zoom = "zoom", brush = "brush",
               air = "air", line = "width", curve = "width", rect = "fill", poly = "fill", ellipse = "fill", rrect = "fill" }
D.SHAPE_KIND = { rect = "r", ellipse = "e", rrect = "o" }

D.BRUSHES = { { "c", 7 }, { "c", 4 }, { "c", 1 }, { "s", 8 }, { "s", 5 }, { "s", 2 },
                  { "/", 8 }, { "/", 5 }, { "/", 2 }, { "\\", 8 }, { "\\", 5 }, { "\\", 2 } }
D.ERASERS = { 4, 6, 8, 10 }
D.AIRS = { 9, 16, 24 }
D.ZOOMS = { 1, 2, 6, 8 }
D.HELP_TEXT = "For Help, click Help Topics on the Help Menu."

-- atlas (paint_ui.tga 256x256): { l, r, t, b }
local function A(x, y, w, h) return { x / 256, (x + w) / 256, y / 256, (y + h) / 256 } end
local AT = {
    air    = { A(4, 20, 16, 16), A(27, 19, 18, 18), A(48, 16, 24, 24) },
    trans  = { A(80, 16, 34, 21), A(80, 40, 34, 21) },
    mag    = { A(120, 16, 23, 9), A(143, 16, 23, 9), A(166, 16, 23, 9), A(189, 16, 23, 9) },
    folder = A(216, 16, 16, 16),
    icon16 = A(236, 16, 16, 16),
    icon32 = A(216, 40, 32, 32),
    disc   = A(0, 64, 64, 64),
    disc2  = A(0, 128, 128, 128),
}
local ICON16 = { TEX, AT.icon16[1], AT.icon16[2], AT.icon16[3], AT.icon16[4] }
local ICON32 = { TEX, AT.icon32[1], AT.icon32[2], AT.icon32[3], AT.icon32[4] }

---------------------------------------------------------------------------------------------------
-- state
---------------------------------------------------------------------------------------------------
local WM                          -- ns.WM (resolved lazily)
local win, ui                     -- the WM window and our frames
local paper, overlay, floatF      -- canvas frame, preview layer, floating selection layer
local doc                         -- current picture: { w, h, bg, ops = { op, ... } } (pure data)
local RT = setmetatable({}, { __mode = "k" })   -- op -> runtime { prims, b, sheet, layer, sub, ref }
local sheets = {}
local live = 0                    -- primitives in use on the canvas
local hist, redoStack = {}, {}
local st = {
    tool = "pencil", prevTool = "pencil", fg = 0x000000, bg = 0xFFFFFF,
    lineW = 1, brush = 2, eraser = 3, air = 1, fillMode = 1, zoomOpt = 2, transparent = false,
}
local view = { tools = true, colors = true, status = true }
local zoom, ox, oy = 1, 0, 0
local drag, hovering, sel, multi, textEdit
local fileName, dirty = nil, false
local warnedMem = false
local lastDown = { t = 0, x = -99, y = -99 }
local Safe, Report

local function K() return (WM and WM.K and WM:K()) or (win and win.k) or 1 end

---------------------------------------------------------------------------------------------------
-- small helpers
---------------------------------------------------------------------------------------------------
Report = function(err) if ns.ReportError then pcall(ns.ReportError, err) end end
Safe = function(fn, ...)
    local ok, a, b = pcall(fn, ...)
    if not ok then Report(a) return end
    return a, b
end

local function cRGB(c)
    c = tonumber(c) or 0
    return floor(c / 65536) % 256 / 255, floor(c / 256) % 256 / 255, c % 256 / 255
end

local function Copy(t)
    if type(t) ~= "table" then return t end
    local o = {}
    for key, v in pairs(t) do o[key] = Copy(v) end
    return o
end

local SetFontRaw
do
local badFont = {}
function SetFontRaw(fs, size, bold)
    local f = bold and D.FONT_BOLD or FONT
    size = max(1, size or 11)
    if not badFont[f] then
        local ok, res = pcall(fs.SetFont, fs, f, size, "")
        if ok and res ~= false and fs:GetFont() then return end
        badFont[f] = true
    end
    local ok, res = pcall(fs.SetFont, fs, "Fonts\\ARIALN.TTF", size, "")
    if not (ok and res ~= false and fs:GetFont()) then
        pcall(fs.SetFont, fs, STANDARD_TEXT_FONT or "Fonts\\FRIZQT__.TTF", size, "")
    end
end

end

local function Label(parent, size, bold, c, layer)
    local fs = parent:CreateFontString(nil, layer or "OVERLAY")
    SetFontRaw(fs, size or 11, bold)
    fs:SetShadowOffset(0, 0)
    c = c or C.BLACK
    fs:SetTextColor(c[1], c[2], c[3], 1)
    fs:SetJustifyH("LEFT")
    if fs.SetWordWrap then fs:SetWordWrap(false) end
    fs:SetText("")
    return fs
end

local function Tex(parent, layer, sub, c)
    local t = parent:CreateTexture(nil, layer or "ARTWORK", nil, sub or 0)
    if c then t:SetColorTexture(c[1], c[2], c[3], 1) end
    return t
end

local function At(t, coords)
    t:SetTexture(TEX)
    t:SetTexCoord(coords[1], coords[2], coords[3], coords[4])
end

local function Put(r, rel, x, y, w, h)
    r:ClearAllPoints()
    r:SetPoint("TOPLEFT", rel, "TOPLEFT", x, -y)
    if w then r:SetSize(w, h) end
end

local MakeBevel, SetBevel
do
-- classic 3D edges (2 px): raised button / sunken field / pressed; "thin" = 1 px sunken
local BEVELS = {
    raised = { C.WHITE, C.DARK, C.LIGHT, C.SHADOW },
    sunken = { C.SHADOW, C.WHITE, C.DARK, C.LIGHT },
    pressed = { C.DARK, C.WHITE, C.SHADOW, C.LIGHT },
    thin = { C.SHADOW, C.WHITE },
    thinraised = { C.WHITE, C.SHADOW },
    flat = {},
}
function MakeBevel(f, layer)
    local e = {}
    for i = 1, 8 do e[i] = f:CreateTexture(nil, layer or "BORDER", nil, i <= 4 and 1 or 2) end
    for i = 0, 1 do
        local d = i
        local top, left, bottom, right = e[1 + i * 4], e[2 + i * 4], e[3 + i * 4], e[4 + i * 4]
        top:SetPoint("TOPLEFT", f, "TOPLEFT", d, -d); top:SetPoint("TOPRIGHT", f, "TOPRIGHT", -d - 1, -d); top:SetHeight(1)
        left:SetPoint("TOPLEFT", f, "TOPLEFT", d, -d); left:SetPoint("BOTTOMLEFT", f, "BOTTOMLEFT", d, d + 1); left:SetWidth(1)
        bottom:SetPoint("BOTTOMLEFT", f, "BOTTOMLEFT", d, d); bottom:SetPoint("BOTTOMRIGHT", f, "BOTTOMRIGHT", -d, d); bottom:SetHeight(1)
        right:SetPoint("TOPRIGHT", f, "TOPRIGHT", -d, -d); right:SetPoint("BOTTOMRIGHT", f, "BOTTOMRIGHT", -d, d); right:SetWidth(1)
    end
    f.bev = e
end
function SetBevel(f, style)
    local s = BEVELS[style] or BEVELS.flat
    for i, t in ipairs(f.bev) do
        local c
        if i <= 4 then c = (i <= 2) and s[1] or s[2] else c = (i <= 6) and s[3] or s[4] end
        if c then t:SetColorTexture(c[1], c[2], c[3], 1); t:Show() else t:Hide() end
    end
end

end

local function TipOn(owner)
    if owner.help and ui and ui.helpText then ui.helpText:SetText(owner.help) end
    if owner.tip and ns.Taskbar and ns.Taskbar.ShowTipFor then pcall(ns.Taskbar.ShowTipFor, owner) end
end
local function TipOff()
    if ui and ui.helpText then ui.helpText:SetText(D.HELP_TEXT) end
    if ns.Taskbar and ns.Taskbar.HideTip then pcall(ns.Taskbar.HideTip) end
end

local function MsgBox(title, text, icon, buttons, fn)
    if WM and WM.MessageBox then return WM:MessageBox(title, text, icon, buttons, fn) end
end

---------------------------------------------------------------------------------------------------
-- saved data
---------------------------------------------------------------------------------------------------
D.KINDS = { s = true, l = true, c = true, r = true, e = true, o = true, g = true, a = true, t = true, F = true, x = true }

local function NewDoc(w, h)
    return { w = floor(w or 480), h = floor(h or 360), bg = 0xFFFFFF, ops = {} }
end

local function ValidDoc(d)
    if type(d) ~= "table" or type(d.ops) ~= "table" then return false end
    d.w, d.h = floor(tonumber(d.w) or 0), floor(tonumber(d.h) or 0)
    if d.w < 1 or d.h < 1 then return false end
    d.bg = tonumber(d.bg) or 0xFFFFFF
    local clean = {}
    for _, op in ipairs(d.ops) do
        if type(op) == "table" and D.KINDS[op.k] and type(op.p) == "table" and #op.p >= 2 then clean[#clean + 1] = op end
    end
    d.ops = clean
    return true
end

local function PDB()
    local db = ns.db
    if type(db) ~= "table" then return nil end
    local p = db.paint
    if type(p) ~= "table" then p = {}; db.paint = p end
    if type(p.files) ~= "table" then p.files = {} end
    if type(p.view) ~= "table" then p.view = {} end
    if type(p.st) ~= "table" then p.st = {} end
    return p
end

local function SaveState()
    local p = PDB()
    if not p then return end
    for _, key in ipairs({ "tool", "fg", "bg", "lineW", "brush", "eraser", "air", "fillMode", "zoomOpt", "transparent" }) do
        p.st[key] = st[key]
    end
    p.view.tools, p.view.colors, p.view.status = view.tools, view.colors, view.status
    p.doc, p.name, p.dirty = doc, fileName, dirty or nil
    p.palette = PALETTE
end

local function LoadState()
    local p = PDB()
    if not p then return end
    for key, v in pairs(p.st) do
        if st[key] ~= nil and type(v) == type(st[key]) then st[key] = v end
    end
    if not TOOL_BY_ID[st.tool] or st.tool == "zoom" or st.tool == "pick" then st.tool = "pencil" end
    st.prevTool = st.tool
    st.brush = min(max(floor(st.brush), 1), #D.BRUSHES)
    st.eraser = min(max(floor(st.eraser), 1), #D.ERASERS)
    st.air = min(max(floor(st.air), 1), #D.AIRS)
    st.lineW = min(max(floor(st.lineW), 1), 5)
    st.fillMode = min(max(floor(st.fillMode), 1), 3)
    st.zoomOpt = min(max(floor(st.zoomOpt), 1), #D.ZOOMS)
    for _, key in ipairs({ "tools", "colors", "status" }) do
        if p.view[key] ~= nil then view[key] = p.view[key] and true or false end
    end
    if type(p.palette) == "table" and #p.palette == 28 then
        for i = 1, 28 do PALETTE[i] = tonumber(p.palette[i]) or PALETTE[i] end
    end
    if p.doc and ValidDoc(p.doc) then
        doc = p.doc
        fileName = type(p.name) == "string" and p.name or nil
        dirty = p.dirty and true or false
    end
end

---------------------------------------------------------------------------------------------------
-- primitives: pooled Lines / Textures / FontStrings on ordered "sheets"
---------------------------------------------------------------------------------------------------
local function LayerFrame(parent)
    local f = CreateFrame("Frame", nil, parent)
    f:SetAllPoints(parent)
    f.pools = { L = {}, T = {}, F = {} }
    return f
end

local function PaperLevel() return paper:GetFrameLevel() end

local function Sheet(i)
    local s = sheets[i]
    if not s then
        s = LayerFrame(paper)
        s:SetFrameLevel(PaperLevel() + i)
        sheets[i] = s
    end
    return s
end

local function Acquire(rt, kind, top)
    local s = rt.sheet
    local pool = s.pools[kind]
    local r = pool[#pool]
    local sub = rt.sub + (top and 1 or 0)
    if r then
        pool[#pool] = nil
        r:SetDrawLayer(rt.layer, sub)
    else
        if kind == "L" then
            r = s:CreateLine(nil, rt.layer, nil, sub)
        elseif kind == "T" then
            r = s:CreateTexture(nil, rt.layer, nil, sub)
        else
            r = s:CreateFontString(nil, rt.layer)
            r:SetDrawLayer(rt.layer, sub)
        end
        r.pkind, r.psheet = kind, s
    end
    r.ptop = top
    r:Show()
    if not rt.temp then live = live + 1 end
    rt.prims[#rt.prims + 1] = r
    return r
end

local function ReleasePrim(r, temp)
    r:Hide()
    if r.pkind ~= "L" then r:ClearAllPoints() end
    local pool = r.psheet.pools[r.pkind]
    pool[#pool + 1] = r
    if not temp then live = live - 1 end
end

local function ReleaseRT(rt)
    local prims = rt.prims
    for i = #prims, 1, -1 do
        ReleasePrim(prims[i], rt.temp)
        prims[i] = nil
    end
end

local function PopPrims(rt, n)
    local prims = rt.prims
    for _ = 1, n do
        local r = prims[#prims]
        if not r then return end
        prims[#prims] = nil
        ReleasePrim(r, rt.temp)
    end
end

local function PBox(rt, x, y, w, h, c, top)
    if w <= 0 or h <= 0 then return end
    local t = Acquire(rt, "T", top)
    local r, g, b = cRGB(c)
    t:SetColorTexture(r, g, b, 1)
    t:SetTexCoord(0, 1, 0, 1)
    t:SetVertexColor(1, 1, 1, 1)
    t:ClearAllPoints()
    t:SetPoint("TOPLEFT", rt.ref, "TOPLEFT", x, -y)
    t:SetSize(w, h)
    return t
end

local function PImg(rt, x, y, w, h, c, l, r_, t_, b_, nearest, top)
    if w <= 0 or h <= 0 then return end
    local t = Acquire(rt, "T", top)
    t:SetTexture(TEX, "CLAMP", "CLAMP", nearest and "NEAREST" or "LINEAR")
    t:SetTexCoord(l, r_, t_, b_)
    local r, g, b = cRGB(c)
    t:SetVertexColor(r, g, b, 1)
    t:ClearAllPoints()
    t:SetPoint("TOPLEFT", rt.ref, "TOPLEFT", x, -y)
    t:SetSize(w, h)
    return t
end

-- filled ellipse (disc texture) centred at cx, cy
local function PDisc(rt, cx, cy, dw, dh, c, top)
    if dw <= 0 or dh <= 0 then return end
    if dw < 2.5 and dh < 2.5 then return PBox(rt, cx - dw / 2, cy - dh / 2, dw, dh, c, top) end
    local d = (max(dw, dh) > 48) and AT.disc2 or AT.disc
    return PImg(rt, cx - dw / 2, cy - dh / 2, dw, dh, c, d[1], d[2], d[3], d[4], false, top)
end

-- quarter disc: corner "tl" | "tr" | "bl" | "br" of a circle of radius r whose centre is (cx, cy)
local function PQuarter(rt, cx, cy, r, corner, c, top)
    if r <= 0 then return end
    local d = (r > 24) and AT.disc2 or AT.disc
    local mu, mv = (d[1] + d[2]) / 2, (d[3] + d[4]) / 2
    if corner == "tl" then return PImg(rt, cx - r, cy - r, r, r, c, d[1], mu, d[3], mv, false, top)
    elseif corner == "tr" then return PImg(rt, cx, cy - r, r, r, c, mu, d[2], d[3], mv, false, top)
    elseif corner == "bl" then return PImg(rt, cx - r, cy, r, r, c, d[1], mu, mv, d[4], false, top)
    else return PImg(rt, cx, cy, r, r, c, mu, d[2], mv, d[4], false, top) end
end

-- straight line (float canvas coords), ends extended by ext along the line
local function PLine(rt, x1, y1, x2, y2, w, c, ext, top)
    local dx, dy = x2 - x1, y2 - y1
    local len = sqrt(dx * dx + dy * dy)
    if len < 0.01 then return PBox(rt, x1 - w / 2, y1 - w / 2, w, w, c, top) end
    if ext and ext ~= 0 then
        local ux, uy = dx / len * ext, dy / len * ext
        x1, y1, x2, y2 = x1 - ux, y1 - uy, x2 + ux, y2 + uy
    end
    local l = Acquire(rt, "L", top)
    local r, g, b = cRGB(c)
    l:SetColorTexture(r, g, b, 1)
    l:SetVertexColor(1, 1, 1, 1)
    l:SetThickness(max(w, 0.5))
    l:SetStartPoint("TOPLEFT", rt.ref, x1, -y1)
    l:SetEndPoint("TOPLEFT", rt.ref, x2, -y2)
    return l
end

-- open or closed polyline through pts (flat x, y list, float coords)
local function PPoly(rt, pts, closed, w, c, top)
    local n = #pts / 2
    if n < 2 then
        if n == 1 then PBox(rt, pts[1] - w / 2, pts[2] - w / 2, w, w, c, top) end
        return
    end
    local segs = closed and n or n - 1
    for i = 1, segs do
        local j = (i % n) + 1
        local x1, y1, x2, y2 = pts[2 * i - 1], pts[2 * i], pts[2 * j - 1], pts[2 * j]
        local ext = (w <= 1.5) and 0.5 or 0
        PLine(rt, x1, y1, x2, y2, w, c, ext, top)
    end
    if w > 2 then   -- round joints
        for i = 1, n do
            if closed or (i > 1 and i < n) then PDisc(rt, pts[2 * i - 1], pts[2 * i], w, w, c, top) end
        end
    end
end

local NormRect, BezierPts, CentrePts, DrawSeg, AirStamp, RenderOp
do
local sin, cos, tan, pi = math.sin, math.cos, math.tan, math.pi
---------------------------------------------------------------------------------------------------
-- geometry
---------------------------------------------------------------------------------------------------
-- rectangle from two pixel corners -> left, top, right (excl), bottom (excl)
function NormRect(p)
    local x0, y0, x1, y1 = p[1], p[2], p[3], p[4]
    if x1 < x0 then x0, x1 = x1, x0 end
    if y1 < y0 then y0, y1 = y1, y0 end
    return x0, y0, x1 + 1, y1 + 1
end

local function EllipseSegs(rx, ry)
    local per = 2 * pi * sqrt((rx * rx + ry * ry) / 2)
    return min(max(floor(per / 5), 12), 72)
end

local function EllipsePts(cx, cy, rx, ry)
    local n = EllipseSegs(rx, ry)
    local pts = {}
    for i = 0, n - 1 do
        local a = i / n * 2 * pi
        pts[#pts + 1] = cx + rx * cos(a)
        pts[#pts + 1] = cy + ry * sin(a)
    end
    return pts
end

function BezierPts(p)
    local ax, ay, bx, by = p[1] + 0.5, p[2] + 0.5, p[3] + 0.5, p[4] + 0.5
    local c1x, c1y = (p[5] or p[1]) + 0.5, (p[6] or p[2]) + 0.5
    local c2x, c2y = (p[7] or p[5] or p[3]) + 0.5, (p[8] or p[6] or p[4]) + 0.5
    local pts = {}
    local n = 32
    for i = 0, n do
        local t = i / n
        local u = 1 - t
        local a, b, c, d = u * u * u, 3 * u * u * t, 3 * u * t * t, t * t * t
        pts[#pts + 1] = a * ax + b * c1x + c * c2x + d * bx
        pts[#pts + 1] = a * ay + b * c1y + c * c2y + d * by
    end
    return pts
end

-- polygon pixel vertices -> pixel-centre float list
function CentrePts(p)
    local pts = {}
    for i = 1, #p do pts[i] = p[i] + 0.5 end
    return pts
end

-- even-odd scanline fill of a polygon (float coords); identical rows are merged into one box
local function ScanFill(rt, pts, c, top)
    local n = #pts / 2
    if n < 3 then return end
    local y0, y1 = 1e9, -1e9
    for i = 1, n do y0 = min(y0, pts[2 * i]); y1 = max(y1, pts[2 * i]) end
    y0, y1 = floor(y0), ceil(y1)
    local prev, prevY, prevH
    local function flush()
        if prev then
            for j = 1, #prev, 2 do PBox(rt, prev[j], prevY, prev[j + 1] - prev[j], prevH, c, top) end
        end
    end
    for y = y0, y1 - 1 do
        local sy = y + 0.5
        local xs = {}
        for i = 1, n do
            local j = (i % n) + 1
            local ax, ay, bx, by = pts[2 * i - 1], pts[2 * i], pts[2 * j - 1], pts[2 * j]
            if (ay <= sy and by > sy) or (by <= sy and ay > sy) then
                xs[#xs + 1] = ax + (sy - ay) / (by - ay) * (bx - ax)
            end
        end
        table.sort(xs)
        local spans = {}
        for j = 1, #xs - 1, 2 do
            spans[#spans + 1] = floor(xs[j] + 0.5)
            spans[#spans + 1] = floor(xs[j + 1] + 0.5)
        end
        local same = prev and #prev == #spans
        if same then
            for j = 1, #spans do if spans[j] ~= prev[j] then same = false break end end
        end
        if same then
            prevH = prevH + 1
        else
            flush()
            prev, prevY, prevH = spans, y, 1
        end
    end
    flush()
end

local function FillRRect(rt, l, t, r, b, rad, c, top)
    local W, H = r - l, b - t
    if W <= 0 or H <= 0 then return end
    rad = min(rad, W / 2, H / 2)
    if rad < 1 then return PBox(rt, l, t, W, H, c, top) end
    PBox(rt, l + rad, t, W - 2 * rad, H, c, top)
    PBox(rt, l, t + rad, rad, H - 2 * rad, c, top)
    PBox(rt, r - rad, t + rad, rad, H - 2 * rad, c, top)
    PQuarter(rt, l + rad, t + rad, rad, "tl", c, top)
    PQuarter(rt, r - rad, t + rad, rad, "tr", c, top)
    PQuarter(rt, l + rad, b - rad, rad, "bl", c, top)
    PQuarter(rt, r - rad, b - rad, rad, "br", c, top)
end

local function RRectOutline(rt, l, t, r, b, w, c, top)
    local W, H = r - l, b - t
    local rad = min(D.RR, W / 2, H / 2)
    if W <= 2 * w or H <= 2 * w then return PBox(rt, l, t, W, H, c, top) end
    PBox(rt, l + rad, t, W - 2 * rad, w, c, top)
    PBox(rt, l + rad, b - w, W - 2 * rad, w, c, top)
    PBox(rt, l, t + rad, w, H - 2 * rad, c, top)
    PBox(rt, r - w, t + rad, w, H - 2 * rad, c, top)
    local ar = max(rad - w / 2, 0.5)
    local corners = { { l + rad, t + rad, pi, 1.5 * pi }, { r - rad, t + rad, 1.5 * pi, 2 * pi },
                      { r - rad, b - rad, 0, 0.5 * pi }, { l + rad, b - rad, 0.5 * pi, pi } }
    for _, cn in ipairs(corners) do
        local pts = {}
        for i = 0, 5 do
            local a = cn[3] + (cn[4] - cn[3]) * i / 5
            pts[#pts + 1] = cn[1] + ar * cos(a)
            pts[#pts + 1] = cn[2] + ar * sin(a)
        end
        for i = 1, 5 do
            PLine(rt, pts[2 * i - 1], pts[2 * i], pts[2 * i + 1], pts[2 * i + 2], w, c, w / 2 * tan(pi / 20) + 0.3, top)
        end
    end
end

local function RectOutline(rt, l, t, r, b, w, c, top)
    local W, H = r - l, b - t
    if W <= 2 * w or H <= 2 * w then return PBox(rt, l, t, W, H, c, top) end
    PBox(rt, l, t, W, w, c, top)
    PBox(rt, l, b - w, W, w, c, top)
    PBox(rt, l, t + w, w, H - 2 * w, c, top)
    PBox(rt, r - w, t + w, w, H - 2 * w, c, top)
end

local function EllipseOutline(rt, cx, cy, rx, ry, w, c, top)
    local orx, ory = max(rx - w / 2, 0.5), max(ry - w / 2, 0.5)
    if rx * 2 <= w * 2 or ry * 2 <= w * 2 then return PDisc(rt, cx, cy, rx * 2, ry * 2, c, top) end
    local n = EllipseSegs(orx, ory)
    local ext = w / 2 * tan(pi / n) + 0.35
    local px, py = cx + orx, cy
    for i = 1, n do
        local a = i / n * 2 * pi
        local x, y = cx + orx * cos(a), cy + ory * sin(a)
        PLine(rt, px, py, x, y, w, c, ext, top)
        px, py = x, y
    end
end

---------------------------------------------------------------------------------------------------
-- operation renderers
---------------------------------------------------------------------------------------------------
local RENDER = {}

-- strokes: sh = "p" pencil, "c" round brush, "s" square brush, "/" "\" slanted brushes, "e" eraser
local function StrokeSeg(rt, op, x1, y1, x2, y2)
    local sh, w = op.sh, op.w or 1
    local ax, ay, bx, by = x1 + 0.5, y1 + 0.5, x2 + 0.5, y2 + 0.5
    local dx, dy = bx - ax, by - ay
    local len = sqrt(dx * dx + dy * dy)
    if len < 0.01 then return end
    local ux, uy = dx / len, dy / len
    local th, ext = w, 0
    if sh == "p" then th, ext = 1, 0.5
    elseif sh == "s" or sh == "e" then th = w * (abs(ux) + abs(uy))
    elseif sh == "/" then th = (w - 1) * abs(ux + uy) + 1
    elseif sh == "\\" then th = (w - 1) * abs(ux - uy) + 1
    end
    PLine(rt, ax, ay, bx, by, th, op.c, ext)
end

local function StrokeStamp(rt, op, x, y)
    local sh, w, c = op.sh, op.w or 1, op.c
    local cx, cy = x + 0.5, y + 0.5
    if sh == "p" then return PBox(rt, x, y, 1, 1, c)
    elseif sh == "c" then return PDisc(rt, cx, cy, w, w, c)
    elseif sh == "s" or sh == "e" then return PBox(rt, cx - w / 2, cy - w / 2, w, w, c)
    elseif sh == "/" then
        local h = (w - 1) / 2
        return PLine(rt, cx - h, cy + h, cx + h, cy - h, 1.4, c, 0.5)
    else
        local h = (w - 1) / 2
        return PLine(rt, cx - h, cy - h, cx + h, cy + h, 1.4, c, 0.5)
    end
end

function DrawSeg(op, rt, ax, ay, bx, by)
    local n0 = #rt.prims
    StrokeSeg(rt, op, ax, ay, bx, by)
    if op.sh ~= "p" then StrokeStamp(rt, op, bx, by) end
    return #rt.prims - n0
end

RENDER.s = function(op, rt)
    local p = op.p
    local n = floor(#p / 2)
    if op.sh ~= "p" or n == 1 then StrokeStamp(rt, op, p[1], p[2]) end
    for i = 2, n do
        rt.tail = DrawSeg(op, rt, p[2 * i - 3], p[2 * i - 2], p[2 * i - 1], p[2 * i])
    end
end

RENDER.l = function(op, rt)
    local p, w = op.p, op.w or 1
    PLine(rt, p[1] + 0.5, p[2] + 0.5, p[3] + 0.5, p[4] + 0.5, w, op.c, (w <= 1.5) and 0.5 or w / 2 - 0.5)
end

RENDER.c = function(op, rt)
    PPoly(rt, BezierPts(op.p), false, op.w or 1, op.c)
end

RENDER.r = function(op, rt)
    local l, t, r, b = NormRect(op.p)
    local w, m = op.w or 1, op.m or 1
    if m == 3 then return PBox(rt, l, t, r - l, b - t, op.f) end
    if m == 2 then PBox(rt, l + w, t + w, r - l - 2 * w, b - t - 2 * w, op.f) end
    RectOutline(rt, l, t, r, b, w, op.c, true)
end

RENDER.e = function(op, rt)
    local l, t, r, b = NormRect(op.p)
    local w, m = op.w or 1, op.m or 1
    local cx, cy, rx, ry = (l + r) / 2, (t + b) / 2, (r - l) / 2, (b - t) / 2
    if m == 3 then return PDisc(rt, cx, cy, rx * 2, ry * 2, op.f) end
    if m == 2 then PDisc(rt, cx, cy, max(0, rx - w + 0.6) * 2, max(0, ry - w + 0.6) * 2, op.f) end
    EllipseOutline(rt, cx, cy, rx, ry, w, op.c, true)
end

RENDER.o = function(op, rt)
    local l, t, r, b = NormRect(op.p)
    local w, m = op.w or 1, op.m or 1
    if m == 3 then return FillRRect(rt, l, t, r, b, D.RR, op.f) end
    if m == 2 then FillRRect(rt, l + w, t + w, r - w, b - w, max(D.RR - w, 0), op.f) end
    RRectOutline(rt, l, t, r, b, w, op.c, true)
end

RENDER.g = function(op, rt)
    local pts = CentrePts(op.p)
    local w, m = op.w or 1, op.m or 1
    if m >= 2 then ScanFill(rt, pts, m == 3 and op.f or op.f) end
    if m <= 2 then PPoly(rt, pts, true, w, op.c, true) end
end

local SPRAY_ROW = { [9] = 0, [16] = 1, [24] = 2 }
function AirStamp(rt, op, x, y, v)
    local row = SPRAY_ROW[op.s] or 0
    v = floor(tonumber(v) or 0)
    local cell, flip = v % 4, floor(v / 4) % 4
    local l = (128 + cell * 32) / 256
    local r = l + 32 / 256
    local t = (64 + row * 32) / 256
    local b = t + 32 / 256
    if flip == 1 or flip == 3 then l, r = r, l end
    if flip >= 2 then t, b = b, t end
    PImg(rt, x - 16, y - 16, 32, 32, op.c, l, r, t, b, true)
end

RENDER.a = function(op, rt)
    local p, v = op.p, op.v or {}
    for i = 1, floor(#p / 2) do AirStamp(rt, op, p[2 * i - 1], p[2 * i], v[i]) end
end

RENDER.t = function(op, rt)
    local x, y = op.p[1], op.p[2]
    if op.o then PBox(rt, x, y, op.bw or 10, op.bh or 10, op.o) end
    local fs = Acquire(rt, "F", true)
    SetFontRaw(fs, op.s or D.TEXT_SIZE, op.b)
    fs:SetShadowOffset(0, 0)
    local r, g, b = cRGB(op.c)
    fs:SetTextColor(r, g, b, 1)
    fs:SetJustifyH("LEFT")
    if fs.SetJustifyV then fs:SetJustifyV("TOP") end
    if fs.SetWordWrap then fs:SetWordWrap(true) end
    fs:ClearAllPoints()
    fs:SetPoint("TOPLEFT", rt.ref, "TOPLEFT", x + 2, -(y + 1))
    fs:SetWidth(max((op.bw or 100) - 4, 4))
    fs:SetText(op.t or "")
end

RENDER.F = function(op, rt)
    local sk, w, p, c = op.sk, op.w or 0, op.p, op.c
    if sk == "r" then
        local l, t, r, b = NormRect(p)
        PBox(rt, l + w, t + w, r - l - 2 * w, b - t - 2 * w, c)
    elseif sk == "e" then
        local l, t, r, b = NormRect(p)
        local rx, ry = (r - l) / 2, (b - t) / 2
        PDisc(rt, (l + r) / 2, (t + b) / 2, max(0, rx - w + 0.6) * 2, max(0, ry - w + 0.6) * 2, c)
    elseif sk == "o" then
        local l, t, r, b = NormRect(p)
        FillRRect(rt, l + w, t + w, r - w, b - w, max(D.RR - w, 0), c)
    elseif sk == "g" then
        ScanFill(rt, CentrePts(p), c)
    end
end

RENDER.x = function(op, rt)
    local l, t, r, b = NormRect(op.p)
    PBox(rt, l, t, r - l, b - t, op.c)
end

function RenderOp(op, rt)
    local f = RENDER[op.k]
    if not f then return end
    local ok, err = pcall(f, op, rt)
    if not ok then Report(err) end
end
end

local Rebucket
do
---------------------------------------------------------------------------------------------------
-- ordering: z-list doc.ops -> buckets (sheet, draw layer, sublevel pair)
---------------------------------------------------------------------------------------------------
-- single-colour operations of the same colour may share a bucket (their order never shows)
local function MonoColor(op)
    local k = op.k
    if k == "s" or k == "l" or k == "c" or k == "a" or k == "F" or k == "x" then return op.c end
    if k == "t" then return (not op.o) and op.c or nil end
    if k == "r" or k == "e" or k == "o" or k == "g" then
        if op.m == 3 then return op.f end
        if (op.m or 1) == 1 then return op.c end
    end
    return nil
end

local function Shares(a, b)
    local ca = MonoColor(a)
    return ca ~= nil and ca == MonoColor(b)
end

local function Place(b)
    local si = floor(b / D.SHEET_OPS) + 1
    local slot = b % D.SHEET_OPS
    return si, D.LAYERS[floor(slot / 8) + 1], (slot % 8) * 2 - 8
end

function Rebucket(from)
    local ops = doc.ops
    from = max(from or 1, 1)
    for i = from, #ops do
        local op = ops[i]
        local rt = RT[op]
        local b = 0
        if i > 1 then
            local prev = ops[i - 1]
            local prt = RT[prev]
            b = (prt and prt.b or 0) + (Shares(prev, op) and 0 or 1)
        end
        if rt and rt.sheet and rt.b == b and i > from then return end
        if not rt then
            rt = { prims = {}, ref = paper }
            RT[op] = rt
        end
        local si, layer, sub = Place(b)
        local sheet = Sheet(min(si, D.MAX_SHEETS))
        rt.b = b
        if rt.sheet ~= sheet then
            if rt.sheet then ReleaseRT(rt) end
            rt.sheet, rt.layer, rt.sub = sheet, layer, sub
            RenderOp(op, rt)
        elseif rt.layer ~= layer or rt.sub ~= sub then
            rt.layer, rt.sub = layer, sub
            for _, r in ipairs(rt.prims) do r:SetDrawLayer(layer, sub + (r.ptop and 1 or 0)) end
        end
    end
end

end

local function RenderAll()
    for op, rt in pairs(RT) do
        ReleaseRT(rt)
        RT[op] = nil
    end
    live = 0
    for _, s in ipairs(sheets) do
        for _, pool in pairs(s.pools) do
            for _, r in ipairs(pool) do r:Hide() end
        end
    end
    if paper and paper.bgTex then
        local r, g, b = cRGB(doc.bg)
        paper.bgTex:SetColorTexture(r, g, b, 1)
    end
    Rebucket(1)
end

local function IndexOf(op)
    local ops = doc.ops
    for i = #ops, 1, -1 do if ops[i] == op then return i end end
end

local OutOfMemory
local function Room(extraBuckets)
    local ops = doc.ops
    local last = ops[#ops]
    local b = (last and RT[last] and RT[last].b or -1) + (extraBuckets or 1)
    if b >= D.MAX_SHEETS * D.SHEET_OPS or live >= D.MAX_PRIMS then
        OutOfMemory()
        return false
    end
    return true
end

local function InsertOp(op, i)
    i = i or (#doc.ops + 1)
    tinsert(doc.ops, i, op)
    Rebucket(i)
end

local function RemoveOp(op)
    local i = IndexOf(op)
    if not i then return end
    local rt = RT[op]
    if rt then ReleaseRT(rt); RT[op] = nil end
    tremove(doc.ops, i)
    if i <= #doc.ops then Rebucket(i) end
end

local function RedrawOp(op)
    local rt = RT[op]
    if rt and rt.sheet then
        ReleaseRT(rt)
        RenderOp(op, rt)
    end
    local i = IndexOf(op)
    if i then Rebucket(i) end
end

---------------------------------------------------------------------------------------------------
-- history
---------------------------------------------------------------------------------------------------
local UpdateTitle, UpdateStatus, Layout, RefreshColors, SelectTool, ApplyPaperBG, PlacePaper

local function MarkDirty()
    if not dirty then
        dirty = true
        if UpdateTitle then UpdateTitle() end
    end
    SaveState()
end

local function Push(entry)
    hist[#hist + 1] = entry
    if #hist > D.MAX_UNDO then tremove(hist, 1) end
    for i = #redoStack, 1, -1 do redoStack[i] = nil end
    MarkDirty()
end

local function PushAdd(op)
    local idx = IndexOf(op)
    Push({
        undo = function() RemoveOp(op) end,
        redo = function() InsertOp(op, min(idx or (#doc.ops + 1), #doc.ops + 1)) end,
    })
end

local CommitText, ClearSelection, EndMulti

function Paint:Undo()
    if CommitText then CommitText() end
    if EndMulti then EndMulti(true) end
    local e = tremove(hist)
    if not e then return end
    Safe(e.undo)
    redoStack[#redoStack + 1] = e
    MarkDirty()
end

function Paint:Redo()
    local e = tremove(redoStack)
    if not e then return end
    Safe(e.redo)
    hist[#hist + 1] = e
    MarkDirty()
end

OutOfMemory = function()
    if warnedMem then return end
    warnedMem = true
    MsgBox("Paint", "There is not enough memory or resources to complete operation.\n" ..
        "Close one or more programs to increase available memory, and then try again.", "warning", { "OK" },
        function() warnedMem = false end)
end

local HitOp, ColorAt, OpBBox, Overlap
do
---------------------------------------------------------------------------------------------------
-- hit testing (fill / pick colour)
---------------------------------------------------------------------------------------------------
local function DistSeg(px, py, ax, ay, bx, by)
    local dx, dy = bx - ax, by - ay
    local l2 = dx * dx + dy * dy
    local t = 0
    if l2 > 0 then t = min(max(((px - ax) * dx + (py - ay) * dy) / l2, 0), 1) end
    local qx, qy = ax + t * dx - px, ay + t * dy - py
    return sqrt(qx * qx + qy * qy)
end

local function NearPoly(pts, closed, x, y, r)
    local n = #pts / 2
    if n == 1 then return DistSeg(x, y, pts[1], pts[2], pts[1], pts[2]) <= r end
    for i = 1, closed and n or n - 1 do
        local j = (i % n) + 1
        if DistSeg(x, y, pts[2 * i - 1], pts[2 * i], pts[2 * j - 1], pts[2 * j]) <= r then return true end
    end
    return false
end

local function InPoly(pts, x, y)
    local n = #pts / 2
    local inside = false
    local j = n
    for i = 1, n do
        local xi, yi, xj, yj = pts[2 * i - 1], pts[2 * i], pts[2 * j - 1], pts[2 * j]
        if ((yi > y) ~= (yj > y)) and (x < (xj - xi) * (y - yi) / (yj - yi) + xi) then inside = not inside end
        j = i
    end
    return inside
end

local function InEllipse(x, y, l, t, r, b, inset)
    local rx, ry = (r - l) / 2 - inset, (b - t) / 2 - inset
    if rx <= 0 or ry <= 0 then return false end
    local dx, dy = (x - (l + r) / 2) / rx, (y - (t + b) / 2) / ry
    return dx * dx + dy * dy <= 1
end

local function InRRect(x, y, l, t, r, b, inset, rad)
    l, t, r, b = l + inset, t + inset, r - inset, b - inset
    if x < l or x > r or y < t or y > b then return false end
    rad = min(max(rad - inset, 0), (r - l) / 2, (b - t) / 2)
    local cx = (x < l + rad) and (l + rad) or ((x > r - rad) and (r - rad) or nil)
    local cy = (y < t + rad) and (t + rad) or ((y > b - rad) and (b - rad) or nil)
    if cx and cy then return (x - cx) ^ 2 + (y - cy) ^ 2 <= rad * rad end
    return true
end

-- what op covers canvas point (x, y) (float): "stroke" | "fill" | "inside" (empty interior) | nil
function HitOp(op, x, y)
    local k, w = op.k, op.w or 1
    local reach = w / 2 + 0.75
    if k == "s" then
        local p = op.p
        local pts = {}
        for i = 1, #p do pts[i] = p[i] + 0.5 end
        if op.sh ~= "p" and op.sh ~= "c" then reach = w * 0.71 + 0.5 end
        return NearPoly(pts, false, x, y, reach) and "stroke" or nil
    elseif k == "l" then
        local p = op.p
        return DistSeg(x, y, p[1] + 0.5, p[2] + 0.5, p[3] + 0.5, p[4] + 0.5) <= reach and "stroke" or nil
    elseif k == "c" then
        return NearPoly(BezierPts(op.p), false, x, y, reach) and "stroke" or nil
    elseif k == "r" or k == "e" or k == "o" then
        local l, t, r, b = NormRect(op.p)
        local inOuter, inInner
        if k == "r" then
            inOuter = x >= l and x < r and y >= t and y < b
            inInner = x >= l + w and x < r - w and y >= t + w and y < b - w
        elseif k == "e" then
            inOuter, inInner = InEllipse(x, y, l, t, r, b, 0), InEllipse(x, y, l, t, r, b, w)
        else
            inOuter, inInner = InRRect(x, y, l, t, r, b, 0, D.RR), InRRect(x, y, l, t, r, b, w, D.RR)
        end
        if not inOuter then return nil end
        if op.m == 3 then return "fill" end
        if inInner then return (op.m == 2) and "fill" or "inside" end
        return "stroke"
    elseif k == "g" then
        local pts = CentrePts(op.p)
        if (op.m or 1) <= 2 and NearPoly(pts, true, x, y, reach) then return "stroke" end
        if InPoly(pts, x, y) then return (op.m or 1) >= 2 and "fill" or "inside" end
        return nil
    elseif k == "t" then
        local px, py = op.p[1], op.p[2]
        if x >= px and x < px + (op.bw or 0) and y >= py and y < py + (op.bh or 0) then return "stroke" end
    elseif k == "F" then
        local sk, p = op.sk, op.p
        if sk == "g" then return InPoly(CentrePts(p), x, y) and "fill" or nil end
        local l, t, r, b = NormRect(p)
        if sk == "r" then return (x >= l + w and x < r - w and y >= t + w and y < b - w) and "fill" or nil end
        if sk == "e" then return InEllipse(x, y, l, t, r, b, w) and "fill" or nil end
        if sk == "o" then return InRRect(x, y, l, t, r, b, w, D.RR) and "fill" or nil end
    elseif k == "x" then
        local l, t, r, b = NormRect(op.p)
        return (x >= l and x < r and y >= t and y < b) and "fill" or nil
    end
    return nil
end

function ColorAt(x, y, below)
    local ops = doc.ops
    for i = min(below or #ops, #ops), 1, -1 do
        local op = ops[i]
        local h = HitOp(op, x, y)
        if h == "stroke" then
            if op.k ~= "t" then return op.c end
            if op.o then return op.o end
        elseif h == "fill" then
            if op.k == "F" or op.k == "x" then return op.c end
            return op.f
        end
    end
    return doc.bg
end

-- bounding box of an op (canvas px): l, t, r, b
function OpBBox(op)
    local k, p = op.k, op.p
    if k == "t" then return p[1], p[2], p[1] + (op.bw or 0), p[2] + (op.bh or 0) end
    local l, t, r, b = 1e9, 1e9, -1e9, -1e9
    for i = 1, #p - 1, 2 do
        l, r = min(l, p[i]), max(r, p[i] + 1)
        t, b = min(t, p[i + 1]), max(b, p[i + 1] + 1)
    end
    local pad = 0
    if k == "s" or k == "l" or k == "c" then pad = (op.w or 1) / 2 + 1
    elseif k == "a" then pad = (op.s or 9) / 2 + 1
    elseif k == "g" then pad = (op.w or 1) / 2 end
    return l - pad, t - pad, r + pad, b + pad
end

function Overlap(a1, b1, c1, d1, a2, b2, c2, d2)
    return a1 < c2 and a2 < c1 and b1 < d2 and b2 < d1
end
end

local FillAt
do
---------------------------------------------------------------------------------------------------
-- fill / recolour / background
---------------------------------------------------------------------------------------------------
local function Recolor(op, field, col)
    local old = op[field]
    if old == col then return end
    op[field] = col
    RedrawOp(op)
    Push({
        undo = function() op[field] = old; RedrawOp(op) end,
        redo = function() op[field] = col; RedrawOp(op) end,
    })
end

ApplyPaperBG = function()
    if paper and paper.bgTex then
        local r, g, b = cRGB(doc.bg)
        paper.bgTex:SetColorTexture(r, g, b, 1)
    end
end

local function BackgroundFill(col)
    local old = doc.bg
    if old == col then return end
    -- enclosed, untouched interiors of outline-only shapes keep the old colour
    local keeps = {}
    local ops = doc.ops
    for i = #ops, 1, -1 do
        local op = ops[i]
        if (op.k == "r" or op.k == "e" or op.k == "o" or op.k == "g") and (op.m or 1) == 1 then
            local nxt = ops[i + 1]
            local filled = nxt and nxt.k == "F" and nxt.sk == op.k
            if not filled then
                local l, t, r, b = OpBBox(op)
                local hit = false
                for j = 1, i - 1 do
                    local a1, b1, c1, d1 = OpBBox(ops[j])
                    if Overlap(l, t, r, b, a1, b1, c1, d1) then hit = true break end
                end
                if not hit then
                    keeps[#keeps + 1] = { op = { k = "F", c = old, sk = op.k, w = op.w or 1, p = Copy(op.p) }, after = op }
                end
            end
        end
    end
    local function apply()
        doc.bg = col
        ApplyPaperBG()
        for _, kp in ipairs(keeps) do
            local i = IndexOf(kp.after)
            if i then InsertOp(kp.op, i + 1) end
        end
    end
    apply()
    Push({
        undo = function()
            for _, kp in ipairs(keeps) do RemoveOp(kp.op) end
            doc.bg = old
            ApplyPaperBG()
        end,
        redo = apply,
    })
end

function FillAt(x, y, col)
    local ops = doc.ops
    for i = #ops, 1, -1 do
        local op = ops[i]
        local h = HitOp(op, x, y)
        if h == "stroke" then
            return Recolor(op, "c", col)
        elseif h == "fill" then
            if op.k == "F" or op.k == "x" then return Recolor(op, "c", col) end
            return Recolor(op, "f", col)
        elseif h == "inside" then
            if not Room(1) then return end
            local f = { k = "F", c = col, sk = op.k, w = op.w or 1, p = Copy(op.p) }
            InsertOp(f, i + 1)
            PushAdd(f)
            return
        elseif op.k == "a" then
            local l, t, r, b = OpBBox(op)
            if x >= l + 2 and x < r - 2 and y >= t + 2 and y < b - 2 then return Recolor(op, "c", col) end
        end
    end
    BackgroundFill(col)
end

end

local SetDoc, ResizeCanvas
do
---------------------------------------------------------------------------------------------------
-- document operations (new / clear / transform / resize)
---------------------------------------------------------------------------------------------------
function SetDoc(d, name)
    doc = d
    fileName = name
    dirty = false
    for i = #hist, 1, -1 do hist[i] = nil end
    for i = #redoStack, 1, -1 do redoStack[i] = nil end
    sel = nil
    zoom, ox, oy = 1, 0, 0
    if paper then
        RenderAll()
        if PlacePaper then PlacePaper() end
    end
    if UpdateTitle then UpdateTitle() end
    SaveState()
end

local function SwapContents(ops, bg)
    local oldOps, oldBg = doc.ops, doc.bg
    for _, op in ipairs(oldOps) do
        local rt = RT[op]
        if rt then ReleaseRT(rt); RT[op] = nil end
    end
    doc.ops, doc.bg = ops, bg
    ApplyPaperBG()
    Rebucket(1)
    return oldOps, oldBg
end

function Paint:ClearImage()
    if CommitText then CommitText() end
    if EndMulti then EndMulti(true) end
    local newBg = st.bg
    local oldOps, oldBg = SwapContents({}, newBg)
    sel = nil
    Push({
        undo = function() SwapContents(oldOps, oldBg) end,
        redo = function() SwapContents({}, newBg) end,
    })
    if UpdateStatus then UpdateStatus() end
end

-- point transforms for Flip/Rotate: fn(x, y) -> x, y (pixel ints); swap = canvas w/h swap
local function TransformDoc(fn, swap)
    for _, op in ipairs(doc.ops) do
        local p = op.p
        if op.k == "t" then
            -- text cannot be mirrored: move its box
            local l, t, r, b = p[1], p[2], p[1] + (op.bw or 0) - 1, p[2] + (op.bh or 0) - 1
            local ax, ay = fn(l, t)
            local bx, by = fn(r, b)
            p[1], p[2] = min(ax, bx), min(ay, by)
        else
            for i = 1, #p - 1, 2 do p[i], p[i + 1] = fn(p[i], p[i + 1]) end
        end
        if (op.sh == "/" or op.sh == "\\") and op.k == "s" then
            local ax, ay = fn(0, 0)
            local bx, by = fn(1, 1)
            if (bx - ax) * (by - ay) < 0 then op.sh = (op.sh == "/") and "\\" or "/" end
        end
    end
    if swap then doc.w, doc.h = doc.h, doc.w end
    RenderAll()
    if PlacePaper then PlacePaper() end
end

local TRANSFORMS = {
    fliph = function() local W = doc.w; return function(x, y) return W - 1 - x, y end, false end,
    flipv = function() local H = doc.h; return function(x, y) return x, H - 1 - y end, false end,
    rot90 = function() local H = doc.h; return function(x, y) return H - 1 - y, x end, true end,
    rot180 = function() local W, H = doc.w, doc.h; return function(x, y) return W - 1 - x, H - 1 - y end, false end,
    rot270 = function() local W = doc.w; return function(x, y) return y, W - 1 - x end, true end,
}
local INVERSE = { fliph = "fliph", flipv = "flipv", rot90 = "rot270", rot180 = "rot180", rot270 = "rot90" }

function Paint:Transform(kind)
    if not TRANSFORMS[kind] then return end
    if CommitText then CommitText() end
    if EndMulti then EndMulti(true) end
    sel = nil
    local function run(k) local fn, swap = TRANSFORMS[k](); TransformDoc(fn, swap) end
    run(kind)
    Push({ undo = function() run(INVERSE[kind]) end, redo = function() run(kind) end })
end

function Paint:InvertColors()
    if CommitText then CommitText() end
    local function inv()
        for _, op in ipairs(doc.ops) do
            if op.c then op.c = 0xFFFFFF - op.c end
            if op.f then op.f = 0xFFFFFF - op.f end
            if op.o then op.o = 0xFFFFFF - op.o end
        end
        doc.bg = 0xFFFFFF - doc.bg
        RenderAll()
    end
    inv()
    Push({ undo = inv, redo = inv })
end

function ResizeCanvas(w, h)
    w, h = min(max(floor(w), 1), 2048), min(max(floor(h), 1), 2048)
    local ow, oh = doc.w, doc.h
    if w == ow and h == oh then return end
    local function set(a, b) doc.w, doc.h = a, b; if PlacePaper then PlacePaper() end end
    set(w, h)
    Push({ undo = function() set(ow, oh) end, redo = function() set(w, h) end })
end
Paint.ResizeCanvas = function(_, w, h) ResizeCanvas(w, h) end

end

---------------------------------------------------------------------------------------------------
-- canvas coordinates
---------------------------------------------------------------------------------------------------
local function CursorCanvas()
    if not paper then return 0, 0 end
    local x, y = GetCursorPosition()
    local s = paper:GetEffectiveScale()
    local l, t = paper:GetLeft(), paper:GetTop()
    if not (x and s and s > 0 and l and t) then return 0, 0 end
    return x / s - l, t - y / s
end

local function Snap45(x0, y0, x, y)
    local dx, dy = x - x0, y - y0
    local adx, ady = abs(dx), abs(dy)
    if adx > 2 * ady then return x, y0 end
    if ady > 2 * adx then return x0, y end
    local m = max(adx, ady)
    return x0 + (dx < 0 and -m or m), y0 + (dy < 0 and -m or m)
end

local function SnapSquare(x0, y0, x, y)
    local dx, dy = x - x0, y - y0
    local m = max(abs(dx), abs(dy))
    return x0 + (dx < 0 and -m or m), y0 + (dy < 0 and -m or m)
end

local function Shift() return IsShiftKeyDown and IsShiftKeyDown() and true or false end

---------------------------------------------------------------------------------------------------
-- preview layer (rubber band shapes, selection marquee)
---------------------------------------------------------------------------------------------------
local prevRT
local function PreviewRT()
    if not prevRT then prevRT = { prims = {}, sheet = overlay, layer = "ARTWORK", sub = 0, ref = paper, temp = true } end
    return prevRT
end

local function ClearPreview()
    if prevRT then ReleaseRT(prevRT) end
end

local function Preview(op)
    local rt = PreviewRT()
    ReleaseRT(rt)
    if op then RenderOp(op, rt) end
end

-- dashed marquee (canvas rect l, t, r, b) on the overlay; thickness in canvas px follows zoom
local function Marquee(set, l, t, r, b)
    local m = overlay.marq
    if not set then
        for _, tx in ipairs(m) do tx:Hide() end
        return
    end
    local th = 1 / zoom
    local W, H = max(r - l, th), max(b - t, th)
    local function edge(tx, x, y, w, h, horizontal)
        tx:ClearAllPoints()
        tx:SetPoint("TOPLEFT", paper, "TOPLEFT", x, -y)
        tx:SetSize(w, h)
        local reps = (horizontal and w or h) * zoom / 8
        if horizontal then
            tx:SetTexCoord(0, reps, 0, 1)
        else
            tx:SetTexCoord(0, 0, reps, 0, 0, 1, reps, 1)   -- rotated: u runs down the edge
        end
        tx:Show()
    end
    edge(m[1], l, t, W, th, true)
    edge(m[2], l, b - th, W, th, true)
    edge(m[3], l, t, th, H, false)
    edge(m[4], r - th, t, th, H, false)
end

---------------------------------------------------------------------------------------------------
-- text tool
---------------------------------------------------------------------------------------------------
local textEvents
CommitText = function()
    local te = textEdit
    if not te then return end
    textEdit = nil
    local eb = ui and ui.textBox
    if not eb then return end
    local text = eb:GetText() or ""
    eb.committing = true
    pcall(eb.ClearFocus, eb)
    eb.committing = nil
    eb:Hide()
    if eb.bg then eb.bg:Hide() end
    Marquee(false)
    if text:gsub("%s", "") == "" then return end
    if not Room(1) then return end
    local fs = ui.measure
    SetFontRaw(fs, D.TEXT_SIZE, false)
    fs:SetWidth(max(te.w - 4, 4))
    fs:SetText(text)
    local h = max(te.h, ceil((fs:GetStringHeight() or D.TEXT_SIZE) + 3))
    local op = { k = "t", c = te.c, s = D.TEXT_SIZE, t = text, p = { te.x, te.y }, bw = te.w, bh = h, o = te.o }
    InsertOp(op)
    PushAdd(op)
end

local function StartText(x, y, w, h)
    CommitText()
    if w < 12 or h < 8 then w, h = 120, 22 end
    w = min(w, max(doc.w - x, 12))
    textEdit = { x = x, y = y, w = w, h = h, c = st.fg, o = (not st.transparent) and st.bg or nil }
    local eb = ui.textBox
    eb:ClearAllPoints()
    eb:SetPoint("TOPLEFT", paper, "TOPLEFT", x + 2, -(y + 1))
    eb:SetSize(max(w - 4, 4), max(h - 2, D.TEXT_SIZE + 2))
    SetFontRaw(eb, D.TEXT_SIZE, false)
    local r, g, b = cRGB(st.fg)
    eb:SetTextColor(r, g, b, 1)
    eb:SetText("")
    if textEdit.o then
        local br, bgc, bb = cRGB(textEdit.o)
        eb.bg:SetColorTexture(br, bgc, bb, 1)
        eb.bg:ClearAllPoints()
        eb.bg:SetPoint("TOPLEFT", paper, "TOPLEFT", x, -y)
        eb.bg:SetSize(w, h)
        eb.bg:Show()
    else
        eb.bg:Hide()
    end
    eb:Show()
    eb:SetFocus()
    Marquee(true, x - 1, y - 1, x + w + 1, y + h + 1)
    if textEvents then pcall(textEvents.RegisterEvent, textEvents, "GLOBAL_MOUSE_DOWN") end
end

---------------------------------------------------------------------------------------------------
-- multi-click tools (curve, polygon)
---------------------------------------------------------------------------------------------------
EndMulti = function(commit)
    local m = multi
    if not m then return end
    multi = nil
    ClearPreview()
    if not commit then return end
    local op
    if m.kind == "curve" and m.p then
        op = { k = "c", c = m.c, w = m.w, p = m.p }
    elseif m.kind == "poly" and m.pts and #m.pts >= 6 then
        op = { k = "g", c = m.c, f = m.f, w = m.w, m = m.m, p = m.pts }
    elseif m.kind == "poly" and m.pts and #m.pts == 4 then
        op = { k = "l", c = m.c, w = m.w, p = m.pts }
    end
    if op and Room(1) then
        InsertOp(op)
        PushAdd(op)
    end
end

---------------------------------------------------------------------------------------------------
-- selection (rectangle; the free-form tool selects the bounding box of its outline)
---------------------------------------------------------------------------------------------------
local function ShowSel()
    if sel then Marquee(true, sel.l, sel.t, sel.r, sel.b) else Marquee(false) end
    if UpdateStatus then UpdateStatus() end
end

ClearSelection = function()
    if not sel then return end
    if not Room(1) then return end
    local op = { k = "x", c = st.bg, p = { sel.l, sel.t, sel.r - 1, sel.b - 1 } }
    InsertOp(op)
    PushAdd(op)
end

function Paint:SelectAll()
    if not doc then return end
    if st.tool ~= "select" and st.tool ~= "free" then SelectTool("select") end
    sel = { l = 0, t = 0, r = doc.w, b = doc.h }
    ShowSel()
end

local floatRT
local function FloatRT()
    if not floatRT then floatRT = { prims = {}, sheet = floatF, layer = "ARTWORK", sub = 0, ref = floatF, temp = true } end
    return floatRT
end

local function TranslateOp(op, dx, dy)
    local p = op.p
    for i = 1, #p - 1, 2 do p[i], p[i + 1] = p[i] + dx, p[i + 1] + dy end
end

-- start moving the selection: ops completely inside it float with it
local function BeginMove(x, y)
    local items = {}
    for _, op in ipairs(doc.ops) do
        local l, t, r, b = OpBBox(op)
        if l >= sel.l - 1 and t >= sel.t - 1 and r <= sel.r + 1 and b <= sel.b + 1 then items[#items + 1] = Copy(op) end
    end
    local frt = FloatRT()
    ReleaseRT(frt)
    floatF:ClearAllPoints()
    floatF:SetPoint("TOPLEFT", paper, "TOPLEFT", 0, 0)
    floatF:SetSize(doc.w, doc.h)
    -- the vacated area shows the background colour while dragging
    local prt = PreviewRT()
    ReleaseRT(prt)
    PBox(prt, sel.l, sel.t, sel.r - sel.l, sel.b - sel.t, st.bg)
    if not st.transparent then PBox(frt, sel.l, sel.t, sel.r - sel.l, sel.b - sel.t, doc.bg) end
    for _, op in ipairs(items) do RenderOp(op, frt) end
    floatF:Show()
    return { items = items, sx = x, sy = y, dx = 0, dy = 0, l = sel.l, t = sel.t, r = sel.r, b = sel.b }
end

local function EndMove(mv)
    local frt = FloatRT()
    ReleaseRT(frt)
    floatF:Hide()
    ClearPreview()
    local dx, dy = mv.dx, mv.dy
    if dx == 0 and dy == 0 then ShowSel() return end
    local added = {}
    added[#added + 1] = { k = "x", c = st.bg, p = { mv.l, mv.t, mv.r - 1, mv.b - 1 } }
    if not st.transparent then
        added[#added + 1] = { k = "x", c = doc.bg, p = { mv.l + dx, mv.t + dy, mv.r - 1 + dx, mv.b - 1 + dy } }
    end
    for _, op in ipairs(mv.items) do
        TranslateOp(op, dx, dy)
        added[#added + 1] = op
    end
    if not Room(#added) then ShowSel() return end
    for _, op in ipairs(added) do InsertOp(op) end
    Push({
        undo = function() for i = #added, 1, -1 do RemoveOp(added[i]) end end,
        redo = function() for _, op in ipairs(added) do InsertOp(op) end end,
    })
    sel = { l = mv.l + dx, t = mv.t + dy, r = mv.r + dx, b = mv.b + dy }
    ShowSel()
end

local Driver, StartDriver, StopDriverIfIdle, PointerDown, PointerUp, CancelDrag
do
local random = math.random
---------------------------------------------------------------------------------------------------
-- pointer
---------------------------------------------------------------------------------------------------

function StartDriver()
    if paper and not paper.driving then
        paper.driving = true
        paper:SetScript("OnUpdate", Driver)
    end
end

function StopDriverIfIdle()
    if paper and not drag and not hovering then
        paper.driving = nil
        paper:SetScript("OnUpdate", nil)
    end
end

local function StrokeLive(op, x, y)
    local rt = RT[op]
    if not rt then return end
    local p = op.p
    local n = #p
    local lx, ly = p[n - 1], p[n]
    if x == lx and y == ly then return end
    if live >= D.MAX_PRIMS - 4 then OutOfMemory() return end
    if n >= 4 and rt.tail then
        local ax, ay = p[n - 3], p[n - 2]
        local dx, dy = lx - ax, ly - ay
        local cr = dx * (y - ay) - dy * (x - ax)
        if dx * (x - lx) + dy * (y - ly) > 0 and cr * cr <= 0.25 * (dx * dx + dy * dy) then
            PopPrims(rt, rt.tail)
            p[n - 1], p[n] = x, y
            rt.tail = DrawSeg(op, rt, ax, ay, x, y)
            return
        end
    end
    p[n + 1], p[n + 2] = x, y
    rt.tail = DrawSeg(op, rt, lx, ly, x, y)
end

local function AirLive(op, x, y)
    local rt = RT[op]
    if not rt then return end
    if live >= D.MAX_PRIMS - 2 then OutOfMemory() return end
    local n = #op.p
    op.p[n + 1], op.p[n + 2] = x, y
    local v = random(0, 15)
    op.v[#op.v + 1] = v
    AirStamp(rt, op, x, y, v)
end

local function ShapeOp(d, x, y)
    local x0, y0 = d.x0, d.y0
    if Shift() then x, y = SnapSquare(x0, y0, x, y) end
    local m = st.fillMode
    local c, f
    if m == 3 then
        f = d.right and st.bg or st.fg
        c = f
    else
        c = d.right and st.bg or st.fg
        f = d.right and st.fg or st.bg
    end
    return { k = D.SHAPE_KIND[d.tool], c = c, f = (m >= 2) and f or nil, w = st.lineW, m = m, p = { x0, y0, x, y } }
end

local function SizeText(w, h) return floor(abs(w)) .. "x" .. floor(abs(h)) end

local function PointerMove(fx, fy)
    local d = drag
    local x, y = floor(fx), floor(fy)
    local tool = d.tool
    if tool == "pencil" or tool == "brush" or tool == "eraser" then
        StrokeLive(d.op, x, y)
    elseif tool == "air" then
        if abs(x - d.lx) + abs(y - d.ly) >= max(2, D.AIRS[st.air] / 4) then
            d.lx, d.ly = x, y
            AirLive(d.op, x, y)
            d.acc = 0
        end
    elseif tool == "line" then
        if Shift() then x, y = Snap45(d.x0, d.y0, x, y) end
        d.p = { d.x0, d.y0, x, y }
        Preview({ k = "l", c = d.color, w = st.lineW, p = d.p })
        d.size = SizeText(x - d.x0, y - d.y0)
    elseif D.SHAPE_KIND[tool] then
        d.shape = ShapeOp(d, x, y)
        Preview(d.shape)
        d.size = SizeText(d.shape.p[3] - d.x0 + 1, d.shape.p[4] - d.y0 + 1)
    elseif tool == "curve" then
        local m = multi
        if m.stage == 1 then
            if Shift() then x, y = Snap45(d.x0, d.y0, x, y) end
            m.p = { d.x0, d.y0, x, y }
        elseif m.stage == 2 then
            m.p[5], m.p[6], m.p[7], m.p[8] = x, y, x, y
        else
            m.p[7], m.p[8] = x, y
        end
        Preview({ k = "c", c = m.c, w = m.w, p = m.p })
    elseif tool == "poly" then
        local m = multi
        local pts = m.pts
        local lx, ly = pts[#pts - 1], pts[#pts]
        if #pts >= 4 then lx, ly = pts[#pts - 3], pts[#pts - 2] end
        if Shift() then x, y = Snap45(lx, ly, x, y) end
        pts[#pts - 1], pts[#pts] = x, y
        local prev = { k = "c", c = m.c, w = m.w }
        local rt = PreviewRT()
        ReleaseRT(rt)
        PPoly(rt, CentrePts(pts), false, m.w, m.c)
        prev = nil
    elseif tool == "select" or tool == "free" or tool == "text" then
        if d.move then
            d.move.dx, d.move.dy = x - d.move.sx, y - d.move.sy
            floatF:ClearAllPoints()
            floatF:SetPoint("TOPLEFT", paper, "TOPLEFT", d.move.dx, -d.move.dy)
            Marquee(true, d.move.l + d.move.dx, d.move.t + d.move.dy, d.move.r + d.move.dx, d.move.b + d.move.dy)
            d.size = SizeText(d.move.r - d.move.l, d.move.b - d.move.t)
        else
            if tool == "free" then
                local pts = d.path
                local lx, ly = pts[#pts - 1], pts[#pts]
                if x ~= lx or y ~= ly then
                    pts[#pts + 1], pts[#pts + 2] = x, y
                    local rt = PreviewRT()
                    PLine(rt, lx + 0.5, ly + 0.5, x + 0.5, y + 0.5, 1 / zoom, 0x000000, 0)
                end
            else
                local l, t = min(d.x0, x), min(d.y0, y)
                local r, b = max(d.x0, x) + 1, max(d.y0, y) + 1
                Marquee(true, l, t, r, b)
            end
            d.size = SizeText(x - d.x0 + 1, y - d.y0 + 1)
        end
    end
    d.cx, d.cy = x, y
end

function PointerUp()
    local d = drag
    if not d then return end
    drag = nil
    local tool = d.tool
    local x, y = d.cx or d.x0, d.cy or d.y0
    if tool == "pencil" or tool == "brush" or tool == "eraser" or tool == "air" then
        if d.op then
            local rt = RT[d.op]
            if rt then rt.tail = nil end
            PushAdd(d.op)
        end
    elseif tool == "line" then
        ClearPreview()
        if d.p and Room(1) then
            local op = { k = "l", c = d.color, w = st.lineW, p = d.p }
            InsertOp(op)
            PushAdd(op)
        end
    elseif D.SHAPE_KIND[tool] then
        ClearPreview()
        if d.shape and Room(1) then
            InsertOp(d.shape)
            PushAdd(d.shape)
        end
    elseif tool == "curve" then
        local m = multi
        if m then
            if m.stage == 1 and not m.p then m.p = { d.x0, d.y0, d.x0, d.y0 } end
            m.stage = m.stage + 1
            if m.stage > 3 then EndMulti(true) end
        end
    elseif tool == "poly" then
        local m = multi
        if m then
            local pts = m.pts
            local n = #pts
            if n >= 6 and abs(pts[n - 1] - pts[1]) <= 3 and abs(pts[n] - pts[2]) <= 3 then
                pts[n], pts[n - 1] = nil, nil
                EndMulti(true)
            end
        end
    elseif tool == "select" or tool == "free" then
        if d.move then
            EndMove(d.move)
        else
            ClearPreview()
            local l, t, r, b
            if tool == "free" and d.path and #d.path >= 4 then
                l, t, r, b = 1e9, 1e9, -1e9, -1e9
                for i = 1, #d.path - 1, 2 do
                    l, r = min(l, d.path[i]), max(r, d.path[i] + 1)
                    t, b = min(t, d.path[i + 1]), max(b, d.path[i + 1] + 1)
                end
            else
                l, t = min(d.x0, x), min(d.y0, y)
                r, b = max(d.x0, x) + 1, max(d.y0, y) + 1
            end
            l, t = max(l, 0), max(t, 0)
            r, b = min(r, doc.w), min(b, doc.h)
            if r - l >= 2 and b - t >= 2 then sel = { l = l, t = t, r = r, b = b } else sel = nil end
            ShowSel()
        end
    elseif tool == "text" then
        local l, t = min(d.x0, x), min(d.y0, y)
        local r, b = max(d.x0, x) + 1, max(d.y0, y) + 1
        Marquee(false)
        StartText(l, t, r - l, b - t)
    end
    if UpdateStatus then UpdateStatus() end
    StopDriverIfIdle()
end

function CancelDrag()
    local d = drag
    if not d then return end
    drag = nil
    if d.op then
        local rt = RT[d.op]
        if rt then rt.tail = nil end
        RemoveOp(d.op)
    end
    if d.move then
        ReleaseRT(FloatRT())
        floatF:Hide()
    end
    ClearPreview()
    if multi then EndMulti(false) end
    ShowSel()
    StopDriverIfIdle()
end

function PointerDown(button)
    if button ~= "LeftButton" and button ~= "RightButton" then return end
    if win and win.Focus then win:Focus() end
    if drag then CancelDrag() return end           -- the other button cancels, like Paint
    if textEdit then CommitText() return end
    local fx, fy = CursorCanvas()
    local x, y = floor(fx), floor(fy)
    local right = button == "RightButton"
    local color = right and st.bg or st.fg
    local tool = st.tool
    local now = GetTime and GetTime() or 0
    local dbl = (now - lastDown.t) < 0.4 and abs(x - lastDown.x) <= 3 and abs(y - lastDown.y) <= 3
    lastDown.t, lastDown.x, lastDown.y = now, x, y
    local d = { tool = tool, btn = button, right = right, color = color, x0 = x, y0 = y, cx = x, cy = y }

    if tool == "pencil" or tool == "brush" or tool == "eraser" then
        if not Room(1) then return end
        local op
        if tool == "pencil" then
            op = { k = "s", sh = "p", w = 1, c = color, p = { x, y } }
        elseif tool == "brush" then
            local b = D.BRUSHES[st.brush]
            op = { k = "s", sh = b[1], w = b[2], c = color, p = { x, y } }
        else
            op = { k = "s", sh = "e", w = D.ERASERS[st.eraser], c = st.bg, p = { x, y } }
        end
        InsertOp(op)
        d.op = op
    elseif tool == "air" then
        if not Room(1) then return end
        local op = { k = "a", s = D.AIRS[st.air], c = color, p = {}, v = {} }
        InsertOp(op)
        AirLive(op, x, y)
        d.op, d.lx, d.ly, d.acc = op, x, y, 0
    elseif tool == "fill" then
        FillAt(fx, fy, color)
        return
    elseif tool == "pick" then
        local c = ColorAt(fx, fy)
        if right then st.bg = c else st.fg = c end
        RefreshColors()
        SelectTool(st.prevTool ~= "pick" and st.prevTool or "pencil")
        return
    elseif tool == "zoom" then
        local z = (zoom == 1) and D.ZOOMS[st.zoomOpt] or 1
        if right then z = 1 end
        if z == 1 and zoom == 1 then z = 2 end
        Paint:SetZoom(z, fx, fy)
        SelectTool(st.prevTool ~= "zoom" and st.prevTool or "pencil")
        return
    elseif tool == "line" then
        d.p = { x, y, x, y }
        Preview({ k = "l", c = color, w = st.lineW, p = d.p })
    elseif D.SHAPE_KIND[tool] then
        d.shape = ShapeOp(d, x, y)
        Preview(d.shape)
    elseif tool == "curve" then
        if not multi or multi.kind ~= "curve" then
            multi = { kind = "curve", stage = 1, c = color, w = st.lineW }
        end
        if multi.stage == 1 then
            multi.p = { x, y, x, y }
        elseif multi.stage == 2 then
            multi.p[5], multi.p[6], multi.p[7], multi.p[8] = x, y, x, y
        else
            multi.p[7], multi.p[8] = x, y
        end
        Preview({ k = "c", c = multi.c, w = multi.w, p = multi.p })
    elseif tool == "poly" then
        if multi and multi.kind == "poly" then
            if dbl then
                EndMulti(true)
                return
            end
            local pts = multi.pts
            pts[#pts + 1], pts[#pts + 2] = x, y
        else
            local m = st.fillMode
            local c, f
            if m == 3 then f = right and st.bg or st.fg; c = f
            else c = right and st.bg or st.fg; f = right and st.fg or st.bg end
            multi = { kind = "poly", c = c, f = (m >= 2) and f or nil, w = st.lineW, m = m, pts = { x, y, x, y } }
        end
    elseif tool == "select" or tool == "free" then
        if sel and fx >= sel.l and fx < sel.r and fy >= sel.t and fy < sel.b then
            d.move = BeginMove(x, y)
        else
            sel = nil
            Marquee(false)
            ClearPreview()
            d.path = { x, y }
        end
    elseif tool == "text" then
        -- nothing until release
    end
    drag = d
    StartDriver()
    if UpdateStatus then UpdateStatus() end
end

-- keyboard shortcuts without taking keyboard input: polled only while the mouse is over the canvas
local SHORTCUT_KEYS = {
    { key = "Z", ctrl = true, fn = function() Paint:Undo() end },
    { key = "Y", ctrl = true, fn = function() Paint:Redo() end },
    { key = "A", ctrl = true, fn = function() Paint:SelectAll() end },
    { key = "DELETE", fn = function() if sel then ClearSelection() end end },
}
local keyWas = {}
local function PollKeys()
    if not IsKeyDown or (WM and WM.GetEditFocus and WM:GetEditFocus()) or textEdit then return end
    local ctrl = IsControlKeyDown and IsControlKeyDown() or false
    for _, s in ipairs(SHORTCUT_KEYS) do
        local ok, down = pcall(IsKeyDown, s.key)
        down = ok and down and ((s.ctrl and ctrl) or (not s.ctrl and not ctrl)) or false
        if down and not keyWas[s.key] then Safe(s.fn) end
        keyWas[s.key] = down
    end
end

local hoverAcc = 0
Driver = function(_, elapsed)
    local d = drag
    if d then
        if IsMouseButtonDown and not IsMouseButtonDown(d.btn) then
            Safe(PointerUp)
            return
        end
        local fx, fy = CursorCanvas()
        Safe(PointerMove, fx, fy)
        if d.tool == "air" and d.op then
            d.acc = (d.acc or 0) + (elapsed or 0)
            if d.acc >= 0.06 then
                d.acc = 0
                Safe(AirLive, d.op, floor(fx), floor(fy))
            end
        end
    end
    hoverAcc = hoverAcc + (elapsed or 0)
    if hoverAcc >= 0.05 then
        hoverAcc = 0
        if hovering or d then
            if UpdateStatus then Safe(UpdateStatus) end
            if hovering then Safe(PollKeys) end
        end
        if multi and not d and hovering and multi.kind == "poly" then
            -- rubber band from the last vertex to the cursor
            local fx, fy = CursorCanvas()
            local pts = multi.pts
            local rt = PreviewRT()
            ReleaseRT(rt)
            local tmp = CentrePts(pts)
            tmp[#tmp + 1], tmp[#tmp + 2] = floor(fx) + 0.5, floor(fy) + 0.5
            PPoly(rt, tmp, false, multi.w, multi.c)
        end
    end
end

end

---------------------------------------------------------------------------------------------------
-- zoom / scrolling
---------------------------------------------------------------------------------------------------
local function ViewSize()
    local w, h = 0, 0
    if ui and ui.ws then w, h = ui.ws:GetWidth() or 0, ui.ws:GetHeight() or 0 end
    if w < 2 or h < 2 then
        local cw, ch = 400, 300
        if win and win.GetClientSize then cw, ch = win:GetClientSize() end
        w = cw - (view.tools and D.TOOL_W or 0)
        h = ch - (view.colors and D.COLOR_H or 0) - (view.status and D.STATUS_H or 0)
    end
    return max(w, 1), max(h, 1)
end

local function ClampScroll()
    local vw, vh = ViewSize()
    ox = min(max(ox, 0), max(0, doc.w * zoom + 2 * D.MARGIN + 4 - vw))
    oy = min(max(oy, 0), max(0, doc.h * zoom + 2 * D.MARGIN + 4 - vh))
end

PlacePaper = function()
    if not paper or not doc then return end
    ClampScroll()
    paper:SetScale(zoom)
    paper:ClearAllPoints()
    paper:SetPoint("TOPLEFT", ui.ws, "TOPLEFT", (D.MARGIN - ox) / zoom, -(D.MARGIN - oy) / zoom)
    paper:SetSize(doc.w, doc.h)
    ApplyPaperBG()
    if sel then ShowSel() end
end

function Paint:SetZoom(z, cx, cy)
    if not doc then return end
    CommitText()
    z = min(max(z or 1, 1), 8)
    local vw, vh = ViewSize()
    cx, cy = cx or doc.w / 2, cy or doc.h / 2
    zoom = z
    ox = cx * z - vw / 2
    oy = cy * z - vh / 2
    PlacePaper()
    if UpdateStatus then UpdateStatus() end
end

---------------------------------------------------------------------------------------------------
-- UI: tool box, options, colour box, status bar, workspace
---------------------------------------------------------------------------------------------------
local optionPages = {}

local function PaintToolButtons()
    for _, b in ipairs(ui.toolBtns) do
        local on = (b.tool.id == st.tool)
        SetBevel(b, on and "sunken" or "raised")
        b.dither:SetShown(on)
        b.icon:ClearAllPoints()
        b.icon:SetPoint("CENTER", b, "CENTER", on and 1 or 0, on and -1 or 0)
    end
end

local function RefreshOptions()
    local page = D.OPTS[st.tool]
    for name, p in pairs(optionPages) do
        p:SetShown(name == page)
        if name == page and p.Refresh then p:Refresh() end
    end
end

SelectTool = function(id)
    if not TOOL_BY_ID[id] then return end
    CommitText()
    if drag then CancelDrag() end
    if multi then EndMulti(true) end
    if id ~= st.tool then
        if st.tool ~= "pick" and st.tool ~= "zoom" then st.prevTool = st.tool end
        if (st.tool == "select" or st.tool == "free") and sel then sel = nil; ShowSel() end
        st.tool = id
    end
    PaintToolButtons()
    RefreshOptions()
    SaveState()
end
Paint.SelectTool = function(_, id) SelectTool(id) end

RefreshColors = function()
    if not ui or not ui.fgSw then return end
    local r, g, b = cRGB(st.fg)
    ui.fgSw.c:SetColorTexture(r, g, b, 1)
    r, g, b = cRGB(st.bg)
    ui.bgSw.c:SetColorTexture(r, g, b, 1)
    for i, cell in ipairs(ui.cells) do
        r, g, b = cRGB(PALETTE[i])
        cell.c:SetColorTexture(r, g, b, 1)
    end
    SaveState()
end

UpdateStatus = function()
    if not ui or not ui.coordText then return end
    local coord, size = "", ""
    if hovering or drag then
        local fx, fy = CursorCanvas()
        local x, y = floor(fx), floor(fy)
        if (x >= 0 and y >= 0 and x < doc.w and y < doc.h) or drag then coord = x .. "," .. y end
    end
    if drag and drag.size then size = drag.size
    elseif sel then size = (sel.r - sel.l) .. "x" .. (sel.b - sel.t) end
    ui.coordText:SetText(coord)
    ui.sizeText:SetText(size)
end

UpdateTitle = function()
    if win and win.SetTitle then
        win:SetTitle((fileName or "untitled") .. " - Paint")
    end
end

local Swatch, Relevel, BuildUI, OpenEditColors
do
-- option page builders --------------------------------------------------------------------------
local function OptItem(page, x, y, w, h, onClick)
    local b = CreateFrame("Frame", nil, page)
    Put(b, page, x, y, w, h)
    b:EnableMouse(true)
    b.hl = Tex(b, "BACKGROUND", 0, C.HILITE)
    b.hl:SetAllPoints(b)
    b.hl:Hide()
    b:SetScript("OnMouseDown", function() Safe(onClick); if page.Refresh then Safe(page.Refresh, page) end; SaveState() end)
    return b
end

local function BuildOptionPages(box)
    local function Page(name)
        local p = CreateFrame("Frame", nil, box)
        p:SetAllPoints(box)
        p:Hide()
        optionPages[name] = p
        return p
    end

    -- line width (line, curve)
    local pw = Page("width")
    pw.items = {}
    for i = 1, 5 do
        local it = OptItem(pw, 3, 3 + (i - 1) * 12, 35, 11, function() st.lineW = i end)
        it.bar = Tex(it, "ARTWORK", 0, C.BLACK)
        it.bar:SetSize(24, i)
        it.bar:SetPoint("CENTER", it, "CENTER", 0, 0)
        pw.items[i] = it
    end
    function pw:Refresh()
        for i, it in ipairs(self.items) do
            local on = (i == st.lineW)
            it.hl:SetShown(on)
            local c = on and C.WHITE or C.BLACK
            it.bar:SetColorTexture(c[1], c[2], c[3], 1)
        end
    end

    -- brush shapes
    local pb = Page("brush")
    pb.items = {}
    for i, def in ipairs(D.BRUSHES) do
        local col, row = (i - 1) % 3, floor((i - 1) / 3)
        local it = OptItem(pb, 3 + col * 12, 4 + row * 15, 12, 14, function() st.brush = i end)
        local sh, s = def[1], def[2]
        if sh == "c" then
            it.shape = it:CreateTexture(nil, "ARTWORK")
            At(it.shape, AT.disc)
            it.shape:SetSize(s, s)
            it.shape:SetPoint("CENTER", it, "CENTER", 0, 0)
        elseif sh == "s" then
            it.shape = Tex(it, "ARTWORK", 0, C.BLACK)
            it.shape:SetSize(s, s)
            it.shape:SetPoint("CENTER", it, "CENTER", 0, 0)
        else
            it.shape = it:CreateLine(nil, "ARTWORK")
            local h = (s - 1) / 2 + 0.5
            if sh == "/" then
                it.shape:SetStartPoint("CENTER", it, -h, -h)
                it.shape:SetEndPoint("CENTER", it, h, h)
            else
                it.shape:SetStartPoint("CENTER", it, -h, h)
                it.shape:SetEndPoint("CENTER", it, h, -h)
            end
            it.shape:SetThickness(1.2)
            it.shape:SetColorTexture(0, 0, 0, 1)
        end
        it.kind = sh
        pb.items[i] = it
    end
    function pb:Refresh()
        for i, it in ipairs(self.items) do
            local on = (i == st.brush)
            it.hl:SetShown(on)
            local c = on and C.WHITE or C.BLACK
            if it.kind == "c" then it.shape:SetVertexColor(c[1], c[2], c[3], 1)
            else it.shape:SetColorTexture(c[1], c[2], c[3], 1) end
        end
    end

    -- eraser sizes
    local pe = Page("eraser")
    pe.items = {}
    local ey = 4
    for i, s in ipairs(D.ERASERS) do
        local it = OptItem(pe, 6, ey, 29, s + 4, function() st.eraser = i end)
        it.sq = Tex(it, "ARTWORK", 0, C.BLACK)
        it.sq:SetSize(s, s)
        it.sq:SetPoint("CENTER", it, "CENTER", 0, 0)
        pe.items[i] = it
        ey = ey + s + 5
    end
    function pe:Refresh()
        for i, it in ipairs(self.items) do
            local on = (i == st.eraser)
            it.hl:SetShown(on)
            local c = on and C.WHITE or C.BLACK
            it.sq:SetColorTexture(c[1], c[2], c[3], 1)
        end
    end

    -- airbrush sizes
    local pa = Page("air")
    pa.items = {}
    local apos = { { 2, 4, 17, 17 }, { 20, 3, 19, 19 }, { 7, 31, 26, 26 } }
    for i = 1, 3 do
        local q = apos[i]
        local it = OptItem(pa, q[1], q[2], q[3], q[4], function() st.air = i end)
        it.img = it:CreateTexture(nil, "ARTWORK")
        At(it.img, AT.air[i])
        local c = AT.air[i]
        it.img:SetSize((c[2] - c[1]) * 256, (c[4] - c[3]) * 256)
        it.img:SetPoint("CENTER", it, "CENTER", 0, 0)
        pa.items[i] = it
    end
    function pa:Refresh()
        for i, it in ipairs(self.items) do
            local on = (i == st.air)
            it.hl:SetShown(on)
            local c = on and C.WHITE or C.BLACK
            it.img:SetVertexColor(c[1], c[2], c[3], 1)
        end
    end

    -- magnification
    local pz = Page("zoom")
    pz.items = {}
    for i = 1, 4 do
        local it = OptItem(pz, 3, 4 + (i - 1) * 15, 35, 13, function()
            st.zoomOpt = i
            if zoom ~= 1 or D.ZOOMS[i] == 1 then
                Paint:SetZoom(D.ZOOMS[i])
                SelectTool(st.prevTool ~= "zoom" and st.prevTool or "pencil")
            end
        end)
        it.img = it:CreateTexture(nil, "ARTWORK")
        At(it.img, AT.mag[i])
        it.img:SetSize(23, 9)
        it.img:SetPoint("CENTER", it, "CENTER", 0, 0)
        pz.items[i] = it
    end
    function pz:Refresh()
        for i, it in ipairs(self.items) do
            local on = (D.ZOOMS[i] == zoom) or (zoom == 1 and i == st.zoomOpt and false)
            it.hl:SetShown(on)
            local c = on and C.WHITE or C.BLACK
            it.img:SetVertexColor(c[1], c[2], c[3], 1)
        end
    end

    -- transparency (select, free-form select, text)
    local pt = Page("trans")
    pt.items = {}
    for i = 1, 2 do
        local it = OptItem(pt, 3, 5 + (i - 1) * 29, 35, 23, function() st.transparent = (i == 2) end)
        it.img = it:CreateTexture(nil, "ARTWORK")
        At(it.img, AT.trans[i])
        it.img:SetSize(34, 21)
        it.img:SetPoint("CENTER", it, "CENTER", 0, 0)
        pt.items[i] = it
    end
    function pt:Refresh()
        for i, it in ipairs(self.items) do it.hl:SetShown((i == 2) == st.transparent) end
    end

    -- fill style (shapes)
    local pf = Page("fill")
    pf.items = {}
    for i = 1, 3 do
        local it = OptItem(pf, 3, 4 + (i - 1) * 20, 35, 18, function() st.fillMode = i end)
        local box = CreateFrame("Frame", nil, it)
        box:SetSize(25, 11)
        box:SetPoint("CENTER", it, "CENTER", 0, 0)
        it.fillT = Tex(box, "ARTWORK", 0, C.WORKSPACE)
        if i == 3 then it.fillT:SetAllPoints(box) else
            it.fillT:SetPoint("TOPLEFT", box, "TOPLEFT", 1, -1)
            it.fillT:SetPoint("BOTTOMRIGHT", box, "BOTTOMRIGHT", -1, 1)
        end
        it.fillT:SetShown(i >= 2)
        it.edges = {}
        if i <= 2 then
            for e = 1, 4 do it.edges[e] = Tex(box, "ARTWORK", 1, C.BLACK) end
            it.edges[1]:SetPoint("TOPLEFT", box, "TOPLEFT"); it.edges[1]:SetPoint("TOPRIGHT", box, "TOPRIGHT"); it.edges[1]:SetHeight(1)
            it.edges[2]:SetPoint("BOTTOMLEFT", box, "BOTTOMLEFT"); it.edges[2]:SetPoint("BOTTOMRIGHT", box, "BOTTOMRIGHT"); it.edges[2]:SetHeight(1)
            it.edges[3]:SetPoint("TOPLEFT", box, "TOPLEFT"); it.edges[3]:SetPoint("BOTTOMLEFT", box, "BOTTOMLEFT"); it.edges[3]:SetWidth(1)
            it.edges[4]:SetPoint("TOPRIGHT", box, "TOPRIGHT"); it.edges[4]:SetPoint("BOTTOMRIGHT", box, "BOTTOMRIGHT"); it.edges[4]:SetWidth(1)
        end
        pf.items[i] = it
    end
    function pf:Refresh()
        for i, it in ipairs(self.items) do
            local on = (i == st.fillMode)
            it.hl:SetShown(on)
            local c = on and C.WHITE or C.BLACK
            for _, e in ipairs(it.edges) do e:SetColorTexture(c[1], c[2], c[3], 1) end
        end
    end
end

local function BuildToolBox(parent)
    local tb = CreateFrame("Frame", nil, parent)
    ui.toolbox = tb
    tb.bg = Tex(tb, "BACKGROUND", 0, C.FACE)
    tb.bg:SetAllPoints(tb)
    -- the docked tool bar's etched edges
    tb.e1 = Tex(tb, "BORDER", 0, C.WHITE); Put(tb.e1, tb, 0, 0, 1, 1); tb.e1:SetPoint("BOTTOMLEFT", tb, "BOTTOMLEFT", 0, 0)
    tb.e2 = Tex(tb, "BORDER", 0, C.SHADOW); tb.e2:SetPoint("TOPRIGHT", tb, "TOPRIGHT", 0, 0); tb.e2:SetPoint("BOTTOMRIGHT", tb, "BOTTOMRIGHT", 0, 0); tb.e2:SetWidth(1)
    ui.toolBtns = {}
    for i, t in ipairs(TOOLS) do
        local col, row = (i - 1) % 2, floor((i - 1) / 2)
        local b = CreateFrame("Frame", nil, tb)
        Put(b, tb, 4 + col * 25, 3 + row * 25, 25, 25)
        b:EnableMouse(true)
        b.face = Tex(b, "BACKGROUND", 0, C.FACE)
        b.face:SetAllPoints(b)
        b.dither = b:CreateTexture(nil, "BACKGROUND", nil, 1)
        b.dither:SetTexture(D.TEX_DITHER, "REPEAT", "REPEAT", "NEAREST")
        b.dither:SetPoint("TOPLEFT", b, "TOPLEFT", 2, -2)
        b.dither:SetPoint("BOTTOMRIGHT", b, "BOTTOMRIGHT", -2, 2)
        b.dither:SetTexCoord(0, 21 / 8, 0, 21 / 8)
        MakeBevel(b)
        b.icon = b:CreateTexture(nil, "ARTWORK")
        b.icon:SetTexture(TEX)
        b.icon:SetTexCoord(((i - 1) * 16 + 0.5) / 256, (i * 16 - 0.5) / 256, 0.5 / 256, 15.5 / 256)   -- half-texel inset: no bleed
        b.icon:SetSize(16, 16)
        b.tool = t
        b.tip, b.help = t.name, t.help
        b:SetScript("OnMouseDown", function(self, btn)
            if win and win.Focus then win:Focus() end
            if btn == "LeftButton" then Safe(SelectTool, self.tool.id) end
        end)
        b:SetScript("OnEnter", TipOn)
        b:SetScript("OnLeave", TipOff)
        ui.toolBtns[i] = b
    end
    local ob = CreateFrame("Frame", nil, tb)
    ui.optBox = ob
    Put(ob, tb, 8, 3 + 8 * 25 + 4, 41, 66)
    MakeBevel(ob)
    SetBevel(ob, "thin")
    BuildOptionPages(ob)
    return tb
end

function Swatch(parent, x, y, w, h)
    local f = CreateFrame("Frame", nil, parent)
    Put(f, parent, x, y, w, h)
    MakeBevel(f)
    SetBevel(f, "sunken")
    f.c = Tex(f, "ARTWORK", 0, C.BLACK)
    f.c:SetPoint("TOPLEFT", f, "TOPLEFT", 2, -2)
    f.c:SetPoint("BOTTOMRIGHT", f, "BOTTOMRIGHT", -2, 2)
    return f
end

local function BuildColorBox(parent)
    local cb = CreateFrame("Frame", nil, parent)
    ui.colorbox = cb
    cb.bg = Tex(cb, "BACKGROUND", 0, C.FACE)
    cb.bg:SetAllPoints(cb)
    cb.line = Tex(cb, "BORDER", 0, C.WHITE)
    cb.line:SetPoint("TOPLEFT", cb, "TOPLEFT", 0, 0); cb.line:SetPoint("TOPRIGHT", cb, "TOPRIGHT", 0, 0); cb.line:SetHeight(1)
    -- FG / BG box
    local sw = CreateFrame("Frame", nil, cb)
    Put(sw, cb, 4, 7, 30, 31)
    MakeBevel(sw)
    SetBevel(sw, "sunken")
    sw.dither = sw:CreateTexture(nil, "BACKGROUND", nil, 1)
    sw.dither:SetTexture(D.TEX_DITHER, "REPEAT", "REPEAT", "NEAREST")
    sw.dither:SetPoint("TOPLEFT", sw, "TOPLEFT", 2, -2)
    sw.dither:SetPoint("BOTTOMRIGHT", sw, "BOTTOMRIGHT", -2, 2)
    sw.dither:SetTexCoord(0, 26 / 8, 0, 27 / 8)
    ui.bgSw = CreateFrame("Frame", nil, sw)
    Put(ui.bgSw, sw, 13, 13, 13, 14)
    MakeBevel(ui.bgSw); SetBevel(ui.bgSw, "thinraised")
    ui.bgSw.c = Tex(ui.bgSw, "ARTWORK", 0, C.WHITE)
    ui.bgSw.c:SetPoint("TOPLEFT", ui.bgSw, "TOPLEFT", 1, -1); ui.bgSw.c:SetPoint("BOTTOMRIGHT", ui.bgSw, "BOTTOMRIGHT", -1, 1)
    ui.fgSw = CreateFrame("Frame", nil, sw)
    Put(ui.fgSw, sw, 5, 5, 13, 14)
    ui.fgSw:SetFrameLevel(ui.bgSw:GetFrameLevel() + 1)
    MakeBevel(ui.fgSw); SetBevel(ui.fgSw, "thinraised")
    ui.fgSw.c = Tex(ui.fgSw, "ARTWORK", 0, C.BLACK)
    ui.fgSw.c:SetPoint("TOPLEFT", ui.fgSw, "TOPLEFT", 1, -1); ui.fgSw.c:SetPoint("BOTTOMRIGHT", ui.fgSw, "BOTTOMRIGHT", -1, 1)
    -- palette
    ui.cells = {}
    for i = 1, 28 do
        local col, row = (i - 1) % 14, floor((i - 1) / 14)
        local c = Swatch(cb, 35 + col * 16, 7 + row * 16, 16, 16)
        c:EnableMouse(true)
        c.idx = i
        c:SetScript("OnMouseDown", function(self, btn)
            if win and win.Focus then win:Focus() end
            local now = GetTime and GetTime() or 0
            local dbl = self.lastT and now - self.lastT < 0.4
            self.lastT = now
            if btn == "RightButton" then st.bg = PALETTE[self.idx] else st.fg = PALETTE[self.idx] end
            ui.lastCell = self.idx
            RefreshColors()
            if dbl and btn == "LeftButton" and OpenEditColors then Safe(OpenEditColors, self.idx) end
        end)
        c.help = "Selects colors and fill styles."
        c:SetScript("OnEnter", TipOn)
        c:SetScript("OnLeave", TipOff)
        ui.cells[i] = c
    end
    return cb
end

local function Pane(parent)
    local p = CreateFrame("Frame", nil, parent)
    MakeBevel(p)
    SetBevel(p, "thin")
    p.text = Label(p, 11)
    p.text:SetPoint("LEFT", p, "LEFT", 3, 0)
    p.text:SetPoint("RIGHT", p, "RIGHT", -3, 0)
    return p
end

local function BuildStatus(parent)
    local s = CreateFrame("Frame", nil, parent)
    ui.status = s
    s.bg = Tex(s, "BACKGROUND", 0, C.FACE)
    s.bg:SetAllPoints(s)
    s.help = Pane(s)
    s.help:SetPoint("TOPLEFT", s, "TOPLEFT", 2, -3)
    s.help:SetPoint("BOTTOMRIGHT", s, "BOTTOMRIGHT", -234, 2)
    s.coord = Pane(s)
    s.coord:SetPoint("TOPRIGHT", s, "TOPRIGHT", -122, -3)
    s.coord:SetPoint("BOTTOMLEFT", s, "BOTTOMRIGHT", -232, 2)
    s.size = Pane(s)
    s.size:SetPoint("TOPRIGHT", s, "TOPRIGHT", -16, -3)
    s.size:SetPoint("BOTTOMLEFT", s, "BOTTOMRIGHT", -120, 2)
    ui.helpText, ui.coordText, ui.sizeText = s.help.text, s.coord.text, s.size.text
    ui.helpText:SetText(D.HELP_TEXT)
    -- size grip: three diagonal rows of dots
    s.grip = {}
    local dots = { { 10, 2 }, { 6, 6 }, { 10, 6 }, { 2, 10 }, { 6, 10 }, { 10, 10 } }
    for _, d in ipairs(dots) do
        local w1 = Tex(s, "ARTWORK", 0, C.WHITE)
        w1:SetSize(2, 2)
        w1:SetPoint("BOTTOMRIGHT", s, "BOTTOMRIGHT", -(d[1] - 1) - 2, (d[2] - 1) + 1)
        local g1 = Tex(s, "ARTWORK", 1, C.SHADOW)
        g1:SetSize(2, 2)
        g1:SetPoint("BOTTOMRIGHT", s, "BOTTOMRIGHT", -d[1] - 2, d[2] + 1)
    end
    return s
end

local handles = {}
local function BuildHandles(ws)
    local function H(key, point, rel)
        local h = CreateFrame("Frame", nil, ws)
        h:SetSize(7, 7)
        h:EnableMouse(true)
        h.sq = Tex(h, "ARTWORK", 0, C.NAVY)
        h.sq:SetSize(3, 3)
        h.sq:SetPoint("CENTER", h, "CENTER", 0, 0)
        h.key, h.point, h.rel = key, point, rel
        h.help = "Drag to resize the picture."
        h:SetScript("OnEnter", function(self)
            TipOn(self)
            if SetCursor then pcall(SetCursor, "UI_RESIZE_CURSOR") end
        end)
        h:SetScript("OnLeave", function(self)
            TipOff()
            if not self.drag and ResetCursor then pcall(ResetCursor) end
        end)
        h:SetScript("OnMouseDown", function(self, btn)
            if btn ~= "LeftButton" then return end
            CommitText()
            self.drag = true
            self:SetScript("OnUpdate", function(me)
                if IsMouseButtonDown and not IsMouseButtonDown("LeftButton") then
                    local f = me:GetScript("OnMouseUp")
                    if f then f(me, "LeftButton") end
                    return
                end
                local fx, fy = CursorCanvas()
                local w = (me.key ~= "b") and max(1, floor(fx + 0.5)) or doc.w
                local h2 = (me.key ~= "r") and max(1, floor(fy + 0.5)) or doc.h
                me.nw, me.nh = w, h2
                Marquee(true, 0, 0, w, h2)
                if ui.sizeText then ui.sizeText:SetText(w .. "x" .. h2) end
            end)
        end)
        h:SetScript("OnMouseUp", function(self)
            if not self.drag then return end
            self.drag = nil
            self:SetScript("OnUpdate", nil)
            if ResetCursor then pcall(ResetCursor) end
            Marquee(false)
            if self.nw then Safe(ResizeCanvas, self.nw, self.nh) end
            self.nw, self.nh = nil, nil
            if sel then ShowSel() end
            UpdateStatus()
        end)
        h:SetPoint("CENTER", paper, rel, 0, 0)
        handles[key] = h
        return h
    end
    H("r", "CENTER", "RIGHT")
    H("b", "CENTER", "BOTTOM")
    H("br", "CENTER", "BOTTOMRIGHT")
end

local textEB
local function BuildCanvas(ws)
    paper = CreateFrame("Frame", nil, ws)
    paper:EnableMouse(true)
    if paper.EnableMouseWheel then paper:EnableMouseWheel(true) end
    if paper.SetClipsChildren then paper:SetClipsChildren(true) end
    paper.bgTex = Tex(paper, "BACKGROUND", -8, C.WHITE)
    paper.bgTex:SetAllPoints(paper)
    paper:SetScript("OnMouseDown", function(_, btn) Safe(PointerDown, btn) end)
    paper:SetScript("OnMouseUp", function(_, btn)
        if drag and drag.btn == btn then Safe(PointerUp) end
    end)
    paper:SetScript("OnEnter", function() hovering = true; StartDriver() end)
    paper:SetScript("OnLeave", function()
        hovering = false
        if not drag then
            if multi and multi.kind == "poly" then
                local rt = PreviewRT()
                ReleaseRT(rt)
                PPoly(rt, CentrePts(multi.pts), false, multi.w, multi.c)
            end
            Safe(UpdateStatus)
        end
        StopDriverIfIdle()
    end)

    floatF = LayerFrame(paper)
    floatF:Hide()
    overlay = LayerFrame(paper)
    overlay:EnableMouse(false)
    overlay.marq = {}
    for i = 1, 4 do
        local t = overlay:CreateTexture(nil, "OVERLAY", nil, 7)
        t:SetTexture(D.TEX_DASH, "REPEAT", "REPEAT", "NEAREST")
        t:Hide()
        overlay.marq[i] = t
    end
    -- text tool edit box (canvas units: the font follows the zoom)
    local eb = CreateFrame("EditBox", nil, overlay)
    textEB = eb
    ui.textBox = eb
    eb:SetAutoFocus(false)
    if eb.SetMultiLine then eb:SetMultiLine(true) end
    eb:EnableMouse(true)
    SetFontRaw(eb, D.TEXT_SIZE, false)
    eb:SetTextColor(0, 0, 0, 1)
    if eb.SetShadowOffset then eb:SetShadowOffset(0, 0) end
    if eb.SetTextInsets then eb:SetTextInsets(0, 0, 0, 0) end
    eb.bg = overlay:CreateTexture(nil, "BACKGROUND", nil, 0)
    eb.bg:Hide()
    eb:SetScript("OnEscapePressed", function() Safe(CommitText) end)
    eb:SetScript("OnEditFocusLost", function(self)
        if not self.committing and textEdit then Safe(CommitText) end
    end)
    eb:Hide()
    ui.measure = overlay:CreateFontString(nil, "OVERLAY")
    SetFontRaw(ui.measure, D.TEXT_SIZE, false)
    ui.measure:Hide()
    if ui.measure.SetWordWrap then ui.measure:SetWordWrap(true) end

    -- clicks outside the text box commit it (it never keeps the keyboard)
    textEvents = CreateFrame("Frame")
    textEvents:SetScript("OnEvent", function(self)
        if not textEdit then pcall(self.UnregisterEvent, self, "GLOBAL_MOUSE_DOWN") return end
        if textEB and textEB:IsMouseOver() then return end
        if paper and paper:IsMouseOver() then return end   -- PointerDown commits
        Safe(CommitText)
        pcall(self.UnregisterEvent, self, "GLOBAL_MOUSE_DOWN")
    end)
end

function Relevel()
    if not ui then return end
    local base = win.content:GetFrameLevel()
    ui.root:SetFrameLevel(base + 1)
    ui.toolbox:SetFrameLevel(base + 2)
    ui.colorbox:SetFrameLevel(base + 2)
    ui.status:SetFrameLevel(base + 2)
    ui.ws:SetFrameLevel(base + 2)
    paper:SetFrameLevel(base + 4)
    for i, s in ipairs(sheets) do s:SetFrameLevel(base + 4 + i) end
    floatF:SetFrameLevel(base + 5 + D.MAX_SHEETS)
    overlay:SetFrameLevel(base + 6 + D.MAX_SHEETS)
    if ui.textBox then ui.textBox:SetFrameLevel(base + 7 + D.MAX_SHEETS) end
    for _, h in pairs(handles) do h:SetFrameLevel(base + 8 + D.MAX_SHEETS) end
end

Layout = function()
    if not ui then return end
    local k = K()
    ui.root:SetScale(k)
    local top, bottom = 0, 0
    ui.status:SetShown(view.status)
    ui.colorbox:SetShown(view.colors)
    ui.toolbox:SetShown(view.tools)
    if view.status then
        ui.status:ClearAllPoints()
        ui.status:SetPoint("BOTTOMLEFT", ui.root, "BOTTOMLEFT", 0, 0)
        ui.status:SetPoint("BOTTOMRIGHT", ui.root, "BOTTOMRIGHT", 0, 0)
        ui.status:SetHeight(D.STATUS_H)
        bottom = D.STATUS_H
    end
    if view.colors then
        ui.colorbox:ClearAllPoints()
        ui.colorbox:SetPoint("BOTTOMLEFT", ui.root, "BOTTOMLEFT", 0, bottom)
        ui.colorbox:SetPoint("BOTTOMRIGHT", ui.root, "BOTTOMRIGHT", 0, bottom)
        ui.colorbox:SetHeight(D.COLOR_H)
        bottom = bottom + D.COLOR_H
    end
    local left = 0
    if view.tools then
        ui.toolbox:ClearAllPoints()
        ui.toolbox:SetPoint("TOPLEFT", ui.root, "TOPLEFT", 0, -top)
        ui.toolbox:SetPoint("BOTTOMLEFT", ui.root, "BOTTOMLEFT", 0, bottom)
        ui.toolbox:SetWidth(D.TOOL_W)
        left = D.TOOL_W
    end
    ui.ws:ClearAllPoints()
    ui.ws:SetPoint("TOPLEFT", ui.root, "TOPLEFT", left, -top)
    ui.ws:SetPoint("BOTTOMRIGHT", ui.root, "BOTTOMRIGHT", 0, bottom)
    PlacePaper()
    Relevel()
end

function BuildUI()
    ui = {}
    local root = CreateFrame("Frame", nil, win.content)
    ui.root = root
    root:SetAllPoints(win.content)
    root:SetScale(K())
    BuildStatus(root)
    BuildColorBox(root)
    BuildToolBox(root)
    local ws = CreateFrame("Frame", nil, root)
    ui.ws = ws
    ws.bg = Tex(ws, "BACKGROUND", 0, C.WORKSPACE)
    ws.bg:SetAllPoints(ws)
    if ws.SetClipsChildren then ws:SetClipsChildren(true) end
    ws:EnableMouse(true)
    if ws.EnableMouseWheel then ws:EnableMouseWheel(true) end
    -- sunken edge of the workspace
    MakeBevel(ws, "BACKGROUND")
    SetBevel(ws, "sunken")
    local function Wheel(_, delta)
        if Shift() then ox = ox - delta * 40 else oy = oy - delta * 40 end
        PlacePaper()
    end
    ws:SetScript("OnMouseWheel", function(_, d) Safe(Wheel, _, d) end)
    ws:SetScript("OnMouseDown", function() if win and win.Focus then win:Focus() end; CommitText() end)
    BuildCanvas(ws)
    paper:SetScript("OnMouseWheel", function(_, d) Safe(Wheel, _, d) end)
    BuildHandles(ws)
    PaintToolButtons()
    RefreshOptions()
    RefreshColors()
end
end

local dlgs, SortedFiles, CleanName, FileDialog, DefaultSize, OpenAttributes, OpenFlipRotate, About, HelpTopics, SaveAs
do
---------------------------------------------------------------------------------------------------
-- dialogs (WM windows): Save As / Open, Attributes, Flip and Rotate, Edit Colors
---------------------------------------------------------------------------------------------------
dlgs = {}

local function Dialog(id, title, w, h, build)
    local d = dlgs[id]
    if d then
        if d.win:IsOpen() then d.win:Focus() return d end
    else
        d = {}
        d.win = WM:CreateWindow{
            id = "mspaint_" .. id, title = title, w = w, h = h, resizable = false, maximizable = false,
            minimizable = false, taskbar = false, topmost = true, center = true, save = false,
            icon = ICON16,
            onResize = function() if d.root then d.root:SetScale(K()) end end,
        }
        if not d.win then return nil end
        d.root = CreateFrame("Frame", nil, d.win.content)
        d.root:SetAllPoints(d.win.content)
        d.root:SetScale(K())
        d.root:SetFrameLevel(d.win.content:GetFrameLevel() + 1)
        dlgs[id] = d
        build(d)
    end
    d.win.center = true
    d.win.placed = false
    d.win:Open()
    if d.win.Center then d.win:Center() end
    if d.onOpen then Safe(d.onOpen, d) end
    return d
end

-- XP widget (unscaled, sized by the WM) placed at XP coordinates inside a dialog
local function At2(widget, d, x, y)
    local k = K()
    widget:SetFrameLevel(d.win.content:GetFrameLevel() + 6)
    widget:ClearAllPoints()
    widget:SetPoint("TOPLEFT", d.win.content, "TOPLEFT", x * k, -y * k)
end

local function DLabel(d, text, x, y, bold)
    local fs = Label(d.root, 11, bold)
    fs:SetText(text)
    fs:SetPoint("TOPLEFT", d.root, "TOPLEFT", x, -y)
    return fs
end

-- a "combo box" look (read-only): white field, XP drop-down arrow button
local function FakeCombo(d, x, y, w, text, icon)
    local f = CreateFrame("Frame", nil, d.root)
    Put(f, d.root, x, y, w, 21)
    f.bg = Tex(f, "BACKGROUND", 0, C.WHITE)
    f.bg:SetAllPoints(f)
    MakeBevel(f)
    SetBevel(f, "thin")
    for _, t in ipairs(f.bev) do t:SetColorTexture(0x7f / 255, 0x9d / 255, 0xb9 / 255, 1) end
    local tx = 4
    if icon then
        f.icon = f:CreateTexture(nil, "ARTWORK")
        At(f.icon, icon)
        f.icon:SetSize(16, 16)
        f.icon:SetPoint("LEFT", f, "LEFT", 3, 0)
        tx = 23
    end
    f.text = Label(f, 11)
    f.text:SetPoint("LEFT", f, "LEFT", tx, 0)
    f.text:SetText(text)
    f.btn = Tex(f, "ARTWORK", 0, rgb(0xC1D3FB))
    f.btn:SetPoint("TOPRIGHT", f, "TOPRIGHT", -1, -1)
    f.btn:SetPoint("BOTTOMRIGHT", f, "BOTTOMRIGHT", -1, 1)
    f.btn:SetWidth(16)
    for i = 0, 3 do   -- the drop-down glyph: 7/5/3/1 px rows
        local row = Tex(f, "ARTWORK", 1, rgb(0x4D6185))
        row:SetSize(7 - 2 * i, 1)
        row:SetPoint("TOP", f.btn, "CENTER", 0, 2 - i)
    end
    return f
end

-- XP group box: 1 px #D0D0BF frame, blue caption on the dialog face
local function GroupBox(d, x, y, w, h, title)
    local g = CreateFrame("Frame", nil, d.root)
    Put(g, d.root, x, y + 6, w, h - 6)
    MakeBevel(g)
    for i, t in ipairs(g.bev) do
        if i <= 4 then t:SetColorTexture(0xD0 / 255, 0xD0 / 255, 0xBF / 255, 1); t:Show() else t:Hide() end
    end
    g.title = Label(g, 11, false, rgb(0x0046D5))
    g.title:SetText(title)
    g.title:SetPoint("TOPLEFT", d.root, "TOPLEFT", x + 9, -y)
    g.mask = Tex(g, "ARTWORK", 0, C.FACE)
    g.mask:SetPoint("TOPLEFT", g.title, "TOPLEFT", -3, 1)
    g.mask:SetPoint("BOTTOMRIGHT", g.title, "BOTTOMRIGHT", 3, -1)
    return g
end

function SortedFiles()
    local p = PDB()
    local list = {}
    if p then for name, d in pairs(p.files) do if type(d) == "table" then list[#list + 1] = name end end end
    table.sort(list, function(a, b) return a:lower() < b:lower() end)
    return list
end

function CleanName(s)
    s = tostring(s or ""):gsub("[\\/:%*%?\"<>|]", ""):gsub("^%s+", ""):gsub("%s+$", "")
    s = s:gsub("%.[bB][mM][pP]$", "")
    return s
end

local DoSave, OpenFile

function FileDialog(mode)
    local id = (mode == "save") and "saveas" or "open"
    local d = Dialog(id, (mode == "save") and "Save As" or "Open", 540, 412, function(d)
        d.mode = mode
        local r = d.root
        DLabel(d, (mode == "save") and "Save in:" or "Look in:", 10, 14)
        FakeCombo(d, 96, 9, 240, "My Pictures", AT.folder)
        -- places bar
        local pb = CreateFrame("Frame", nil, r)
        Put(pb, r, 8, 38, 82, 264)
        pb.bg = Tex(pb, "BACKGROUND", 0, rgb(0x8A9EC9))
        pb.bg:SetAllPoints(pb)
        MakeBevel(pb)
        SetBevel(pb, "thin")
        local places = { "My Recent\nDocuments", "Desktop", "My Documents", "My Computer", "My Network\nPlaces" }
        for i, name in ipairs(places) do
            local ic = pb:CreateTexture(nil, "ARTWORK")
            At(ic, (i == 3) and AT.folder or AT.folder)
            ic:SetSize(20, 20)
            ic:SetPoint("TOP", pb, "TOP", 0, -(5 + (i - 1) * 52))
            local fs = Label(pb, 11, false, C.WHITE)
            if fs.SetWordWrap then fs:SetWordWrap(true) end
            fs:SetWidth(80)
            fs:SetJustifyH("CENTER")
            fs:SetText(name)
            fs:SetPoint("TOP", ic, "BOTTOM", 0, -1)
        end
        -- file list (XP "List" view: columns of icon + name)
        local lb = CreateFrame("Frame", nil, r)
        d.list = lb
        Put(lb, r, 96, 38, 432, 264)
        lb.bg = Tex(lb, "BACKGROUND", 0, C.WHITE)
        lb.bg:SetAllPoints(lb)
        MakeBevel(lb)
        SetBevel(lb, "thin")
        for _, t in ipairs(lb.bev) do t:SetColorTexture(0x7f / 255, 0x9d / 255, 0xb9 / 255, 1) end
        lb:EnableMouseWheel(true)
        lb.rows = {}
        lb.first = 0
        d.empty = Label(lb, 11, false, rgb(0x808080))
        d.empty:SetPoint("CENTER", lb, "CENTER", 0, 0)
        d.empty:SetText("")
        local ROWS, COLS, CW = 14, 3, 142
        for i = 1, ROWS * COLS do
            local col, row = floor((i - 1) / ROWS), (i - 1) % ROWS
            local it = CreateFrame("Frame", nil, lb)
            Put(it, lb, 3 + col * CW, 3 + row * 18, CW - 4, 17)
            it:EnableMouse(true)
            it.hl = Tex(it, "BACKGROUND", 0, C.HILITE)
            it.hl:SetPoint("TOPLEFT", it, "TOPLEFT", 19, 0)
            it.hl:SetPoint("BOTTOMRIGHT", it, "BOTTOMRIGHT", 0, 0)
            it.hl:Hide()
            it.icon = it:CreateTexture(nil, "ARTWORK")
            At(it.icon, AT.icon16)
            it.icon:SetSize(16, 16)
            it.icon:SetPoint("LEFT", it, "LEFT", 1, 0)
            it.text = Label(it, 11)
            it.text:SetPoint("LEFT", it, "LEFT", 21, 0)
            it.text:SetPoint("RIGHT", it, "RIGHT", -2, 0)
            it:SetScript("OnMouseDown", function(self)
                if not self.name then return end
                local now = GetTime and GetTime() or 0
                local dbl = (d.selName == self.name) and self.lastT and now - self.lastT < 0.45
                self.lastT = now
                d.selName = self.name
                if d.nameBox then d.nameBox:SetText(self.name) end
                d:Fill()
                if dbl then Safe(d.Accept, d) end
            end)
            it:Hide()
            lb.rows[i] = it
        end
        lb:SetScript("OnMouseWheel", function(_, delta)
            lb.first = max(0, lb.first - delta * ROWS)
            d:Fill()
        end)
        function d:Fill()
            local files = SortedFiles()
            local n = ROWS * COLS
            if lb.first > max(0, #files - n) then lb.first = max(0, floor((#files - n + ROWS - 1) / ROWS) * ROWS) end
            for i, it in ipairs(lb.rows) do
                local name = files[lb.first + i]
                it.name = name
                if name then
                    it.text:SetText(name .. ".bmp")
                    local on = (name == self.selName)
                    it.hl:SetShown(on)
                    it.text:SetTextColor(on and 1 or 0, on and 1 or 0, on and 1 or 0, 1)
                    it:Show()
                else
                    it:Hide()
                end
            end
            d.empty:SetText((#files == 0 and self.mode == "open") and "There are no items to show in this view." or "")
        end
        DLabel(d, "File name:", 96, 318)
        DLabel(d, (mode == "save") and "Save as type:" or "Files of type:", 96, 348)
        d.nameBox = WM:EditBox(d.win.content, 262, 21)
        d.nameBox.onEnter = function() Safe(d.Accept, d) end
        FakeCombo(d, 180, 343, 262, (mode == "save") and "24-bit Bitmap (*.bmp;*.dib)" or "All Picture Files")
        d.ok = WM:Button(d.win.content, (mode == "save") and "Save" or "Open", 75, 23, function() Safe(d.Accept, d) end)
        d.ok:SetDefault(true)
        d.cancel = WM:Button(d.win.content, "Cancel", 75, 23, function() d.win:Close() end)
        function d:Place()
            At2(self.nameBox, self, 180, 314)
            At2(self.ok, self, 452, 313)
            At2(self.cancel, self, 452, 342)
        end
        d.win.onResize = function()
            d.root:SetScale(K())
            d:Place()
        end
        function d:Accept()
            local name = CleanName(self.nameBox:GetText())
            if self.mode == "save" then
                if name == "" then return end
                local p = PDB()
                local function go()
                    self.win:Close()
                    DoSave(name)
                    if self.after then local f = self.after; self.after = nil; Safe(f) end
                end
                if p and p.files[name] and name ~= fileName then
                    MsgBox("Save As", name .. ".bmp already exists.\nDo you want to replace it?", "warning", { "Yes", "No" },
                        function(label) if label == "Yes" then go() end end)
                else
                    go()
                end
            else
                local p = PDB()
                if name == "" then return end
                if not (p and p.files[name]) then
                    MsgBox("Open", name .. ".bmp\nFile not found.\nPlease verify the correct file name was given.", "warning", { "OK" })
                    return
                end
                self.win:Close()
                OpenFile(name)
            end
        end
        d.onOpen = function(dd)
            dd.selName = nil
            dd.list.first = 0
            dd.nameBox:SetText((dd.mode == "save") and (fileName or "untitled") or "")
            dd:Place()
            dd:Fill()
            if dd.mode == "save" then
                pcall(dd.nameBox.SetFocus, dd.nameBox)
                pcall(dd.nameBox.HighlightText, dd.nameBox)
            end
        end
    end)
    return d
end

DoSave = function(name)
    local p = PDB()
    if not p then return end
    CommitText()
    local copy = Copy(doc)
    copy.t = time and time() or nil
    p.files[name] = copy
    fileName = name
    dirty = false
    UpdateTitle()
    SaveState()
end

SaveAs = function(after)
    local d = FileDialog("save")
    if d then d.after = after end
end

function Paint:Save(after)
    if fileName then
        DoSave(fileName)
        if after then Safe(after) end
    else
        SaveAs(after)
    end
end

-- "Save changes to untitled?" then fn()
local function ConfirmDiscard(fn)
    if not dirty or #doc.ops == 0 then return fn() end
    MsgBox("Paint", "Save changes to " .. (fileName or "untitled") .. "?", "warning", { "Yes", "No", "Cancel" },
        function(label)
            if label == "Yes" then Paint:Save(fn)
            elseif label == "No" then fn() end
        end)
end

OpenFile = function(name)
    local p = PDB()
    local src = p and p.files[name]
    if type(src) ~= "table" then return end
    local d = Copy(src)
    d.t = nil
    if not ValidDoc(d) then return end
    SetDoc(d, name)
end

function DefaultSize()
    local vw, vh = ViewSize()
    return max(floor(vw - 2 * D.MARGIN - 6), 16), max(floor(vh - 2 * D.MARGIN - 6), 16)
end

function Paint:New()
    ConfirmDiscard(function()
        local w, h = doc and doc.w, doc and doc.h
        if not w then w, h = DefaultSize() end
        SetDoc(NewDoc(w, h), nil)
    end)
end

function Paint:Open(name)
    if name then return ConfirmDiscard(function() OpenFile(name) end) end
    ConfirmDiscard(function() FileDialog("open") end)
end

function Paint:SaveAs() SaveAs() end

function OpenAttributes()
    local d = Dialog("attrib", "Attributes", 300, 236, function(d)
        DLabel(d, "File last saved:", 12, 14)
        d.saved = DLabel(d, "Not Available", 110, 14)
        DLabel(d, "Size on disk:", 12, 32)
        d.disk = DLabel(d, "Not Available", 110, 32)
        DLabel(d, "Width:", 12, 66)
        DLabel(d, "Height:", 112, 66)
        d.w = WM:EditBox(d.win.content, 44, 20)
        d.h = WM:EditBox(d.win.content, 44, 20)
        GroupBox(d, 12, 92, 190, 44, "Units")
        GroupBox(d, 12, 142, 190, 44, "Colors")
        -- units: the numbers follow the choice (96 dpi)
        local PER = { inch = 96, cm = 96 / 2.54, px = 1 }
        d.unit = "px"
        local function fmt(v, u) if u == "px" then return tostring(floor(v + 0.5)) end return string.format("%.2f", v) end
        d.unitBtns = {}
        for i, u in ipairs({ { "inch", "Inches" }, { "cm", "Cm" }, { "px", "Pixels" } }) do
            local rb = WM:CheckBox(d.win.content, u[2], function()
                local w, h = tonumber(d.w:GetText()), tonumber(d.h:GetText())
                if w and h then
                    w, h = w * PER[d.unit] / PER[u[1]], h * PER[d.unit] / PER[u[1]]
                    d.w:SetText(fmt(w, u[1])); d.h:SetText(fmt(h, u[1]))
                end
                d.unit = u[1]
                for _, b in ipairs(d.unitBtns) do b:SetChecked(b.unit == d.unit) end
            end, true)
            rb.unit = u[1]
            d.unitBtns[i] = rb
        end
        d.mono = WM:CheckBox(d.win.content, "Black and white", function() d.mono:SetChecked(false); d.color:SetChecked(true) end, true)
        d.color = WM:CheckBox(d.win.content, "Colors", function() end, true)
        d.ok = WM:Button(d.win.content, "OK", 75, 23, function()
            local w, h = tonumber(d.w:GetText()), tonumber(d.h:GetText())
            d.win:Close()
            if w and h then Safe(ResizeCanvas, w * PER[d.unit], h * PER[d.unit]) end
        end)
        d.ok:SetDefault(true)
        d.cancel = WM:Button(d.win.content, "Cancel", 75, 23, function() d.win:Close() end)
        d.def = WM:Button(d.win.content, "Default", 75, 23, function()
            local w, h = DefaultSize()
            local per = PER[d.unit]
            d.w:SetText(fmt(w / per, d.unit)); d.h:SetText(fmt(h / per, d.unit))
        end)
        d.w.onEnter = function() d.ok:Click() end
        d.h.onEnter = function() d.ok:Click() end
        local function place()
            d.root:SetScale(K())
            At2(d.w, d, 52, 62)
            At2(d.h, d, 156, 62)
            At2(d.ok, d, 212, 10)
            At2(d.cancel, d, 212, 39)
            At2(d.def, d, 212, 68)
            At2(d.unitBtns[1], d, 22, 113)
            At2(d.unitBtns[2], d, 86, 113)
            At2(d.unitBtns[3], d, 134, 113)
            At2(d.mono, d, 22, 163)
            At2(d.color, d, 134, 163)
        end
        d.win.onResize = place
        d.onOpen = function()
            place()
            d.unit = "px"
            for _, b in ipairs(d.unitBtns) do b:SetChecked(b.unit == "px") end
            d.mono:SetChecked(false); d.color:SetChecked(true)
            d.w:SetText(tostring(doc.w))
            d.h:SetText(tostring(doc.h))
            local p = PDB()
            local f = fileName and p and p.files[fileName]
            d.saved:SetText((f and f.t and date) and date("%m/%d/%Y %I:%M %p", f.t) or "Not Available")
            d.disk:SetText(f and (tostring(54 + doc.w * doc.h * 3) .. " bytes") or "Not Available")
        end
    end)
    return d
end

function OpenFlipRotate()
    local d = Dialog("flip", "Flip and Rotate", 290, 176, function(d)
        GroupBox(d, 10, 8, 184, 126, "Flip or rotate")
        d.choice = "fliph"
        d.radios = {}
        local opts = { { "fliph", "Flip horizontal" }, { "flipv", "Flip vertical" }, { "rot", "Rotate by angle" } }
        for i, o in ipairs(opts) do
            local rb = WM:CheckBox(d.win.content, o[2], function() d.choice = o[1]; d:Paint() end, true)
            rb.key = o[1]
            d.radios[i] = rb
        end
        d.angle = "rot90"
        d.angles = {}
        local ang = { { "rot90", "90" .. "\194\176" }, { "rot180", "180" .. "\194\176" }, { "rot270", "270" .. "\194\176" } }
        for i, o in ipairs(ang) do
            local rb = WM:CheckBox(d.win.content, o[2], function() d.angle = o[1]; d:Paint() end, true)
            rb.key = o[1]
            d.angles[i] = rb
        end
        function d:Paint()
            for _, rb in ipairs(self.radios) do rb:SetChecked(rb.key == self.choice) end
            for _, rb in ipairs(self.angles) do
                rb:SetChecked(rb.key == self.angle)
                rb:SetEnabled(self.choice == "rot")
            end
        end
        d.ok = WM:Button(d.win.content, "OK", 75, 23, function()
            d.win:Close()
            Paint:Transform(d.choice == "rot" and d.angle or d.choice)
        end)
        d.ok:SetDefault(true)
        d.cancel = WM:Button(d.win.content, "Cancel", 75, 23, function() d.win:Close() end)
        local function place()
            d.root:SetScale(K())
            for i, rb in ipairs(d.radios) do At2(rb, d, 22, 28 + (i - 1) * 24) end
            for i, rb in ipairs(d.angles) do At2(rb, d, 52, 92 + (i - 1) * 0) end
            At2(d.angles[1], d, 50, 98)
            At2(d.angles[2], d, 98, 98)
            At2(d.angles[3], d, 150, 98)
            At2(d.ok, d, 204, 12)
            At2(d.cancel, d, 204, 41)
        end
        d.win.onResize = place
        d.onOpen = function() place(); d:Paint() end
    end)
    return d
end

OpenEditColors = function(cellIdx)
    local d = Dialog("colors", "Edit Colors", 236, 330, function(d)
        DLabel(d, "Basic colors:", 8, 8)
        d.cells = {}
        for i, c in ipairs(D.BASIC) do
            local col, row = (i - 1) % 8, floor((i - 1) / 8)
            local s = Swatch(d.root, 8 + col * 27, 26 + row * 23, 23, 19)
            local r, g, b = cRGB(c)
            s.c:SetColorTexture(r, g, b, 1)
            s:EnableMouse(true)
            s.color = c
            s.ring = CreateFrame("Frame", nil, s)
            s.ring:SetPoint("TOPLEFT", s, "TOPLEFT", -2, 2)
            s.ring:SetPoint("BOTTOMRIGHT", s, "BOTTOMRIGHT", 2, -2)
            MakeBevel(s.ring)
            SetBevel(s.ring, "flat")
            for _, t in ipairs(s.ring.bev) do t:SetColorTexture(0, 0, 0, 1) end
            s.ring:Hide()
            s:SetScript("OnMouseDown", function(self)
                d.pick = self.color
                d:Paint()
            end)
            d.cells[i] = s
        end
        DLabel(d, "Custom colors:", 8, 172)
        for i = 1, 16 do
            local col, row = (i - 1) % 8, floor((i - 1) / 8)
            local s = Swatch(d.root, 8 + col * 27, 190 + row * 23, 23, 19)
            s.c:SetColorTexture(1, 1, 1, 1)
        end
        d.ok = WM:Button(d.win.content, "OK", 66, 23, function()
            d.win:Close()
            if d.pick then
                st.fg = d.pick
                if d.cell then PALETTE[d.cell] = d.pick end
                RefreshColors()
            end
        end)
        d.ok:SetDefault(true)
        d.cancel = WM:Button(d.win.content, "Cancel", 66, 23, function() d.win:Close() end)
        d.define = WM:Button(d.win.content, "Define Custom Colors >>", 214, 23, nil)
        d.define:SetEnabled(false)
        function d:Paint()
            for _, s in ipairs(self.cells) do s.ring:SetShown(s.color == self.pick) end
        end
        local function place()
            d.root:SetScale(K())
            At2(d.define, d, 8, 240)
            At2(d.ok, d, 8, 272)
            At2(d.cancel, d, 80, 272)
        end
        d.win.onResize = place
        d.onOpen = function() place(); d:Paint() end
    end)
    if d then
        d.cell = cellIdx or ui.lastCell
        d.pick = nil
        for _, c in ipairs(D.BASIC) do if c == st.fg then d.pick = c end end
        d:Paint()
    end
end

function About()
    local owner = "Owner"
    if UnitName then
        local ok, n = pcall(UnitName, "player")
        if ok and type(n) == "string" and not (issecretvalue and issecretvalue(n)) and n ~= "" then owner = n end
    end
    MsgBox("About Paint",
        "Microsoft (R) Paint\nVersion 5.1 (Build 2600.xpsp_sp3_gdr.080814-1236 : Service Pack 3)\n" ..
        "Copyright (C) 2001 Microsoft Corporation\n\nThis product is licensed to:\n" ..
        owner .. "\n\n" ..
        "Physical memory available to Windows: 523,760 KB", "info", { "OK" })
end

function HelpTopics()
    MsgBox("Paint", "Cannot find the mspaint.chm file. Do you want to try to find this file yourself?",
        "question", { "Yes", "No" })
end
end

---------------------------------------------------------------------------------------------------
-- menus
---------------------------------------------------------------------------------------------------
local function ToggleView(key)
    view[key] = not view[key]
    SaveState()
    Layout()
end

local function Menus()
    return {
        { "File", {
            { "New", function() Paint:New() end, shortcut = "Ctrl+N" },
            { "Open...", function() Paint:Open() end, shortcut = "Ctrl+O" },
            { "Save", function() Paint:Save() end, shortcut = "Ctrl+S" },
            { "Save As...", function() SaveAs() end },
            "-",
            { "Print Preview", nil, disabled = true },
            { "Page Setup...", nil, disabled = true },
            { "Print...", nil, disabled = true, shortcut = "Ctrl+P" },
            "-",
            { "Send...", nil, disabled = true },
            "-",
            { "Exit", function() if win then win:Close() end end, shortcut = "Alt+F4" },
        } },
        { "Edit", {
            { "Undo", function() Paint:Undo() end, shortcut = "Ctrl+Z", disabled = function() return #hist == 0 end },
            { "Repeat", function() Paint:Redo() end, shortcut = "Ctrl+Y", disabled = function() return #redoStack == 0 end },
            "-",
            { "Cut", nil, disabled = true, shortcut = "Ctrl+X" },
            { "Copy", nil, disabled = true, shortcut = "Ctrl+C" },
            { "Paste", nil, disabled = true, shortcut = "Ctrl+V" },
            { "Clear Selection", function() ClearSelection() end, shortcut = "Del", disabled = function() return sel == nil end },
            { "Select All", function() Paint:SelectAll() end, shortcut = "Ctrl+A" },
        } },
        { "View", {
            { "Tool Box", function() ToggleView("tools") end, shortcut = "Ctrl+T", checked = function() return view.tools end },
            { "Color Box", function() ToggleView("colors") end, shortcut = "Ctrl+L", checked = function() return view.colors end },
            { "Status Bar", function() ToggleView("status") end, checked = function() return view.status end },
            "-",
            { "Zoom", {
                { "Normal Size", function() Paint:SetZoom(1) end, shortcut = "Ctrl+PgUp", radio = true, checked = function() return zoom == 1 end },
                { "Large Size", function() Paint:SetZoom(4) end, shortcut = "Ctrl+PgDn", radio = true, checked = function() return zoom == 4 end },
                { "Custom...", function() Paint:SetZoom(zoom >= 8 and 1 or (zoom == 1 and 2 or (zoom == 2 and 6 or 8))) end },
            } },
        } },
        { "Image", {
            { "Flip/Rotate...", function() OpenFlipRotate() end, shortcut = "Ctrl+R" },
            { "Stretch/Skew...", nil, disabled = true, shortcut = "Ctrl+W" },
            { "Invert Colors", function() Paint:InvertColors() end, shortcut = "Ctrl+I" },
            { "Attributes...", function() OpenAttributes() end, shortcut = "Ctrl+E" },
            { "Clear Image", function() Paint:ClearImage() end, shortcut = "Ctrl+Shft+N" },
            { "Draw Opaque", function() st.transparent = not st.transparent; RefreshOptions(); SaveState() end,
              checked = function() return not st.transparent end },
        } },
        { "Colors", {
            { "Edit Colors...", function() OpenEditColors() end },
        } },
        { "Help", {
            { "Help Topics", function() HelpTopics() end },
            "-",
            { "About Paint", function() About() end },
        } },
    }
end

---------------------------------------------------------------------------------------------------
-- window
---------------------------------------------------------------------------------------------------
local function OnClose()
    CommitText()
    if drag then CancelDrag() end
    if multi then EndMulti(true) end
    if dirty and #doc.ops > 0 then
        MsgBox("Paint", "Save changes to " .. (fileName or "untitled") .. "?", "warning", { "Yes", "No", "Cancel" },
            function(label)
                if label == "Yes" then
                    Paint:Save(function() if win then win:Close(true) end end)
                elseif label == "No" then
                    local w, h = doc.w, doc.h
                    SetDoc(NewDoc(w, h), nil)
                    if win then win:Close(true) end
                end
            end)
        return true
    end
    return false
end

local function CreateWin()
    WM = ns.WM
    if not (WM and WM.CreateWindow) then return false end
    win = WM:CreateWindow{
        id = "mspaint", title = "untitled - Paint", icon = ICON16, w = D.WIN_W, h = D.WIN_H,
        minW = 260, minH = 220, resizable = true, maximizable = true, taskbar = true,
        onClose = function() return Safe(OnClose) end,
        onResize = function() Safe(Layout) end,
        onShow = function() Safe(Layout) end,
        onFocus = function() Safe(Relevel) end,
        onHide = function()
            hovering = false
            CommitText()
            if drag then CancelDrag() end
            StopDriverIfIdle()
            SaveState()
        end,
    }
    if not win then return false end
    BuildUI()
    WM:MenuBar(win, Menus())
    return true
end

function Paint:Launch(arg)
    WM = ns.WM
    if not WM then return end
    if not win then
        LoadState()
        if not CreateWin() then return end
        local fresh = not doc
        if fresh then doc = NewDoc(480, 360) end
        win:Open()
        if fresh then
            doc.w, doc.h = DefaultSize()
            SaveState()
        end
        RenderAll()
        Layout()
        UpdateTitle()
        RefreshColors()
        PaintToolButtons()
        RefreshOptions()
    else
        win:Open()
    end
    if type(arg) == "string" and arg ~= "" then
        local name = CleanName(arg)
        local p = PDB()
        if p and p.files[name] then Paint:Open(name) end
    end
end

-- for other modules / testing
function Paint:GetDoc() return doc end
function Paint:GetWindow() return win end
function Paint:IsOpen() return win and win:IsOpen() or false end
function Paint:Files() return SortedFiles() end
Paint.internal = {
    PointerDown = function(btn) return PointerDown(btn) end,
    PointerUp = function() return PointerUp() end,
    Driver = function(e) return Driver(nil, e) end,
    CommitText = function() return CommitText() end,
    StartText = function(x, y, w, h) return StartText(x, y, w, h) end,
    FillAt = function(x, y, c) return FillAt(x, y, c) end,
    st = st, view = view,
    Live = function() return live end,
    SetColors = function(fg, bg) if fg then st.fg = fg end if bg then st.bg = bg end RefreshColors() end,
    SetSel = function(l, t, r, b) sel = { l = l, t = t, r = r, b = b }; ShowSel() end,
    SaveAsDialog = function() return FileDialog("save") end,
    OpenDialog = function() return FileDialog("open") end,
    Attributes = function() return OpenAttributes() end,
    EditColors = function() return OpenEditColors() end,
    FlipRotate = function() return OpenFlipRotate() end,
}

---------------------------------------------------------------------------------------------------
-- registration
---------------------------------------------------------------------------------------------------
local registered = false
local function Register()
    if registered then return end
    WM = ns.WM
    if not (WM and WM.RegisterApp) then return end
    local ok, err = pcall(WM.RegisterApp, WM, {
        id = "mspaint", name = "Paint", icon = ICON32, smallIcon = ICON16,
        startMenu = "accessories", desktop = false, order = 40,
        launch = function(arg) Paint:Launch(arg) end,
    })
    if ok then registered = true else Report(err) end
end

Register()
if ns.RegisterCallback then
    ns.RegisterCallback("INIT", function()
        Register()
        LoadState()
    end)
    ns.RegisterCallback("LAYOUT", function()
        if win and ui then Safe(Layout) end
        for _, d in pairs(dlgs) do if d.root then d.root:SetScale(K()) end end
    end)
    ns.RegisterCallback("ENABLED", function(on)
        if not on then CommitText(); if drag then CancelDrag() end end
    end)
    ns.RegisterCallback("POWER", function(on)
        if not on then CommitText(); if drag then CancelDrag() end end
    end)
end
