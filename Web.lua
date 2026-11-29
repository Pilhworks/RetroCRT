--[[ RetroCRT - Web.lua
     The fake 2004-2006 web: a tiny page engine for Internet Explorer (IE.lua) and the sites (Web2.lua).

     A page is a table: { title=, bg=, bgTex=, bgTex2=, face=, size=, color=, link=, vlink=, width=,
       linkU="always"|"hover"|"none", sparkles=n, onShow(ctx), onHide(ctx), [1..n] = nodes }.
     Nodes (all sizes in XP pixels; the view multiplies by k):
       { t="p", spans... }            paragraph: strings or { "text", href=, bold=, color=, size=, face=, u= }
                                      opts: align, size, face, bold, color, lh, blink, mt, mb, indent
       { t="box", nodes... }          w (px | "50%"), minH, bg, border, bw, pad | padT/padR/padB/padL, align
                                      ("center" box), bgTex, inherited text style: face size color bold talign
       { t="row", cols... }           cols are boxes with w = px | "40%" | "*"; gap; cells share the row height
       { t="flow", items... }         one line of inline items (img, input, button, p, check), align, gap
       { t="img", img= atlas name | tex=path|fileID, tc={l,r,t,b}, w, h, href, align, portrait=unit,
                  classIcon=CLASS, desat, alpha, border }
       { t="model", unit="player", w, h }       live 3D portrait (PlayerModel)
       { t="hr", color, h } { t="space", h } { t="list", bullet=, items... }
       { t="input", id, w, h, value, multi, onEnter(ctx, text) }   { t="button", text, w, h, onClick(ctx) }
       { t="marquee", text|spans, size, face, color, bg, h, speed }   { t="counter", value, digits }
     Links: href = "http://..." | "/path" | function(ctx). ctx = { view, url, Value(id), Go(url), Reload(),
       Data(key) (persisted table in RetroCRTDB.web), Popup(url) }.
     Sites register with ns.Web:Register(hosts, fn(req) -> page) and ns.Web:AddSearch{ url, title, text, keys }.
     Media: Media/web_atlas.tga etc. (tools/build_ie_assets.py), Media/web_font/*.ttf (Windows fonts,
     Microsoft - personal use). Logos / art of their owners, fetched from the Wayback Machine - personal use. ]]

local ADDON, ns = ...

local Web = ns.Web or {}
ns.Web = Web
Web.sites = Web.sites or {}
Web.index = Web.index or {}

local floor, ceil, max, min, abs = math.floor, math.ceil, math.max, math.min, math.abs
local type, pairs, ipairs, tostring, tonumber, pcall, select = type, pairs, ipairs, tostring, tonumber, pcall, select
local sin, random = math.sin, math.random
local tinsert, tremove, concat = table.insert, table.remove, table.concat

local MEDIA = ns.MEDIA or "Interface\\AddOns\\RetroCRT\\Media\\"
local WF = MEDIA .. "web_font\\"
local XF = MEDIA .. "xp_font\\"
Web.ATLAS = MEDIA .. "web_atlas"
local ATLAS_W, ATLAS_H = 1024, 512

-- atlas rects (tools/build_ie_assets.py prints them)
Web.IMG = {
    google = { 0, 0, 276, 110 }, myspace = { 278, 0, 343, 76 }, myspacesmall = { 623, 0, 146, 44 },
    thottbot = { 0, 112, 393, 102 }, ebay = { 395, 112, 150, 70 }, msn = { 547, 112, 118, 35 },
    nopic = { 667, 112, 75, 75 }, onlinenow = { 744, 112, 80, 20 }, bullet = { 826, 112, 10, 11 },
    tom = { 838, 112, 96, 96 }, construction = { 0, 216, 128, 40 }, digger = { 130, 216, 32, 32 },
    digger2 = { 162, 216, 32, 32 },
    badge_ie = { 196, 216, 88, 31 }, badge_ns = { 286, 216, 88, 31 }, badge_800 = { 376, 216, 88, 31 },
    badge_notepad = { 466, 216, 88, 31 }, sparkle = { 556, 216, 16, 16 }, sparklepink = { 574, 216, 16, 16 },
    new = { 592, 216, 28, 12 }, hmbar = { 623, 217, 2, 30 },
}
-- small icons from ie_icons.tga (256x128)
Web.ICON = MEDIA .. "ie_icons"
Web.ICONS = {
    page = { 0, 64, 16, 16 }, earth = { 16, 64, 16, 16 }, ie16 = { 32, 64, 16, 16 }, info = { 48, 64, 16, 16 },
    redx = { 64, 64, 16, 16 }, go = { 80, 64, 14, 14 }, folder = { 128, 64, 16, 16 }, help = { 144, 64, 16, 16 },
    shield = { 192, 64, 16, 16 }, mailnew = { 208, 64, 16, 16 }, mailread = { 224, 64, 16, 16 },
    check = { 240, 64, 16, 16 }, msnfly = { 160, 32, 32, 32 }, messenger = { 96, 32, 32, 32 },
    ie = { 128, 32, 32, 32 }, redx32 = { 192, 32, 32, 32 }, search = { 160, 0, 32, 32 },
    favorites = { 192, 0, 32, 32 }, mail = { 0, 32, 32, 32 },
}

Web.FONTS = {
    times   = { WF .. "times.ttf", WF .. "timesbd.ttf", 1.15 },
    verdana = { WF .. "verdana.ttf", WF .. "verdanab.ttf", 1.22 },
    arial   = { WF .. "arial.ttf", WF .. "arialbd.ttf", 1.15 },
    comic   = { WF .. "comic.ttf", WF .. "comicbd.ttf", 1.39 },
    courier = { WF .. "cour.ttf", WF .. "cour.ttf", 1.13 },
    tahoma  = { XF .. "tahoma.ttf", XF .. "tahomabd.ttf", 1.21 },
    trebuchet = { XF .. "trebucbd.ttf", XF .. "trebucbd.ttf", 1.16 },
}
local FALLBACK = "Fonts\\ARIALN.TTF"

---------------------------------------------------------------------------------------------------
-- helpers
---------------------------------------------------------------------------------------------------
local badFile = {}
-- SetFont that always leaves a font on the FontString / EditBox (SetText without one is an error)
function Web.SetFont(fs, face, size, bold)
    local f = Web.FONTS[face] or Web.FONTS.times
    local file = bold and f[2] or f[1]
    size = max(1, size or 12)
    if not badFile[file] then
        local ok, res = pcall(fs.SetFont, fs, file, size, "")
        if ok and res ~= false and fs:GetFont() then return end
        badFile[file] = true
    end
    local ok, res = pcall(fs.SetFont, fs, FALLBACK, size, "")
    if not (ok and res ~= false and fs:GetFont()) then
        pcall(fs.SetFont, fs, STANDARD_TEXT_FONT or "Fonts\\FRIZQT__.TTF", size, "")
    end
end
local SetFont = Web.SetFont

local colorCache = {}
local function C(c)
    if type(c) == "table" then return c end
    if type(c) ~= "string" then return nil end
    local v = colorCache[c]
    if v then return v end
    local h = c:gsub("#", "")
    if #h == 3 then h = h:sub(1, 1):rep(2) .. h:sub(2, 2):rep(2) .. h:sub(3, 3):rep(2) end
    v = { (tonumber(h:sub(1, 2), 16) or 0) / 255, (tonumber(h:sub(3, 4), 16) or 0) / 255,
          (tonumber(h:sub(5, 6), 16) or 0) / 255 }
    colorCache[c] = v
    return v
end
Web.Color = C

local function secret(v)
    return issecretvalue and issecretvalue(v)
end

-- safe call: returns the results or nil (never errors, never leaks secret values)
function Web.Try(fn, ...)
    if type(fn) ~= "function" then return nil end
    local r = { n = 0 }
    local function pack(...) r.n = select("#", ...); for i = 1, r.n do r[i] = (select(i, ...)) end end
    pack(pcall(fn, ...))
    if not r[1] then return nil end
    for i = 2, r.n do if secret(r[i]) then return nil end end
    return unpack(r, 2, r.n)
end
local Try = Web.Try

function Web.Esc(s)   -- page text is escaped by the engine (| -> ||); this only makes it a string
    return tostring(s or "")
end

function Web.Comma(n)
    local s = tostring(floor(tonumber(n) or 0))
    local out = s:reverse():gsub("(%d%d%d)", "%1,"):reverse()
    return (out:gsub("^,", ""))
end

---------------------------------------------------------------------------------------------------
-- persisted state (RetroCRTDB.web)
---------------------------------------------------------------------------------------------------
function Web:DB()
    local db = ns.db
    if not db then
        self._tmp = self._tmp or {}
        db = self._tmp
    end
    db.web = type(db.web) == "table" and db.web or {}
    return db.web
end

function Web:Data(key)
    local w = self:DB()
    w.data = w.data or {}
    w.data[key] = w.data[key] or {}
    return w.data[key]
end

-- hit counter (counts once per navigation)
function Web:Hit(key, base)
    local w = self:DB()
    w.hits = w.hits or {}
    w.hits[key] = (w.hits[key] or base or 0) + 1
    return w.hits[key]
end

---------------------------------------------------------------------------------------------------
-- registry, URLs, search index
---------------------------------------------------------------------------------------------------
function Web:Register(hosts, fn, info)
    if type(hosts) == "string" then hosts = { hosts } end
    for _, h in ipairs(hosts) do
        self.sites[h:lower()] = { fn = fn, info = info or {} }
    end
end

function Web:AddSearch(e)
    if type(e) == "table" and e.url then
        if type(e.keys) ~= "function" then e.keys = (e.keys or "") .. " " .. (e.title or "") .. " " .. (e.text or "") end
        self.index[#self.index + 1] = e
    end
end

function Web.UrlDecode(s)
    s = (s or ""):gsub("+", " ")
    return (s:gsub("%%(%x%x)", function(h) return string.char(tonumber(h, 16)) end))
end

function Web.UrlEncode(s)
    s = tostring(s or "")
    s = s:gsub("([^%w%-%._~ ])", function(c) return ("%%%02X"):format(c:byte()) end)
    return (s:gsub(" ", "+"))
end

-- "google.com/search?q=x" -> { url="http://www.google.com/search?q=x", host="www.google.com", path="/search",
--   q={q="x"}, scheme="http" }
function Web:ParseURL(s, base)
    s = tostring(s or ""):gsub("^%s+", ""):gsub("%s+$", "")
    if s == "" then return nil end
    if s:lower() == "about:blank" then return { url = "about:blank", host = "about:blank", path = "", q = {}, scheme = "about" } end
    if s:sub(1, 1) == "/" and base then s = "http://" .. base.host .. s end
    local scheme, rest = s:match("^(%a[%w+.-]*)://(.*)$")
    if not scheme then scheme, rest = "http", s end
    scheme = scheme:lower()
    local host, path = rest:match("^([^/?#]*)(.*)$")
    host = (host or ""):lower():gsub(":%d+$", "")
    -- a single word typed into the address bar: IE 6 searched for it (MSN Search); we use Google
    if not host:find("%.") and host ~= "localhost" and scheme == "http" and not s:find("://") then
        return self:ParseURL("http://www.google.com/search?q=" .. Web.UrlEncode(s))
    end
    if path == "" then path = "/" end
    local p, query = path:match("^([^?#]*)%??([^#]*)")
    local q = {}
    for k, v in (query or ""):gmatch("([^&=]+)=?([^&]*)") do q[Web.UrlDecode(k)] = Web.UrlDecode(v) end
    local url = scheme .. "://" .. host .. (p ~= "" and p or "/") .. ((query and query ~= "") and ("?" .. query) or "")
    return { url = url, host = host, path = p ~= "" and p or "/", q = q, query = query or "", scheme = scheme }
end

function Web:Lookup(host)
    host = (host or ""):lower()
    local s = self.sites[host]
    if s then return s end
    if not host:find("^www%.") then return self.sites["www." .. host] end
    return self.sites[host:gsub("^www%.", "")]
end

-- -> page (or nil: cannot find server), parsed url
function Web:Fetch(url, req)
    local u = type(url) == "table" and url or self:ParseURL(url)
    if not u then return nil end
    if u.host == "about:blank" then return { title = "about:blank", bg = "#FFFFFF" }, u end
    local site = self:Lookup(u.host)
    if not site then return nil, u end
    req = req or {}
    req.u, req.host, req.path, req.q, req.url = u, u.host, u.path, u.q, u.url
    local ok, page = pcall(site.fn, req)
    if not ok then
        if ns.ReportError then ns.ReportError(page) end
        page = {
            title = "500 Internal Server Error", bg = "#FFFFFF", face = "times", size = 16,
            { t = "p", "Internal Server Error", size = 32, bold = true, mb = 12 },
            { t = "p", "The server encountered an internal error or misconfiguration and was unable to complete your request." },
            { t = "hr", mt = 12, mb = 6 },
            { t = "p", "Apache/1.3.33 Server at " .. u.host .. " Port 80", size = 14 },
        }
    end
    if type(page) ~= "table" then return nil, u end
    if page.redirect then
        local nu = self:ParseURL(page.redirect, u)
        if nu and nu.url ~= u.url and (req.hops or 0) < 4 then
            req.hops = (req.hops or 0) + 1
            return self:Fetch(nu, req)
        end
    end
    return page, u
end

-- Google over the fake web: { {url, title, text, score}, ... }
function Web:Search(query)
    local words = {}
    for w in tostring(query or ""):lower():gmatch("[%w']+") do
        if #w > 1 or tonumber(w) then words[#words + 1] = w end
    end
    local res = {}
    for _, e in ipairs(self.index) do
        local keys = (type(e.keys) == "function" and e.keys() or e.keys or ""):lower()
        local score = 0
        for _, w in ipairs(words) do
            if keys:find(w, 1, true) then score = score + 1 + (#w > 3 and 1 or 0) end
        end
        if score > 0 then
            res[#res + 1] = { url = e.url, title = e.title, text = e.text, score = score + (e.boost or 0) }
        end
    end
    table.sort(res, function(a, b) if a.score ~= b.score then return a.score > b.score end return a.url < b.url end)
    return res, words
end

---------------------------------------------------------------------------------------------------
-- text measuring
---------------------------------------------------------------------------------------------------
local measureFrame, mfs, mkey
local wcache, wcount = {}, 0
local function TW(face, bold, size, text)
    local key = face .. (bold and "B" or "R") .. size .. "\1" .. text
    local w = wcache[key]
    if w then return w end
    if not mfs then
        measureFrame = CreateFrame("Frame", nil, ns.root or UIParent)
        measureFrame:SetSize(1, 1)
        measureFrame:SetPoint("TOPLEFT", ns.root or UIParent, "TOPLEFT", -200, 200)
        measureFrame:SetAlpha(0)
        mfs = measureFrame:CreateFontString(nil, "OVERLAY")
        mfs:SetWordWrap(false)
    end
    local fk = face .. (bold and "B" or "R") .. size
    if mkey ~= fk then
        SetFont(mfs, face, size, bold)
        mkey = fk
    end
    mfs:SetText(text)
    w = mfs:GetStringWidth() or 0
    if wcount > 6000 then wcache, wcount = {}, 0 end
    wcache[key] = w
    wcount = wcount + 1
    return w
end
Web.TextWidth = TW

---------------------------------------------------------------------------------------------------
-- the view: viewport (clips) -> reveal (clips, grows while loading) -> canvas (scrolls)
---------------------------------------------------------------------------------------------------
local View = {}
View.__index = View
local SB = 17       -- XP scroll bar width
local SCROLLTEX = MEDIA .. "ie_scroll"

local function Tex(parent, layer, sub)
    local t = parent:CreateTexture(nil, layer or "ARTWORK", nil, sub or 0)
    return t
end

local function SetAtlasImg(t, name)
    local r = Web.IMG[name]
    if not r then return false end
    t:SetTexture(Web.ATLAS)
    t:SetTexCoord(r[1] / ATLAS_W, (r[1] + r[3]) / ATLAS_W, r[2] / ATLAS_H, (r[2] + r[4]) / ATLAS_H)
    return true
end
Web.SetAtlasImg = SetAtlasImg

local function SetIcon(t, name)
    local r = Web.ICONS[name]
    if not r then return false end
    t:SetTexture(Web.ICON)
    t:SetTexCoord(r[1] / 256, (r[1] + r[3]) / 256, r[2] / 128, (r[2] + r[4]) / 128)
    return true
end
Web.SetIcon = SetIcon

function Web:NewView(parent)
    local v = setmetatable({}, View)
    v.k = 1
    v.scroll, v.contentH, v.viewW, v.viewH = 0, 0, 100, 100
    v.frame = CreateFrame("Frame", nil, parent)
    v.frame:EnableMouse(true)
    v.frame:EnableMouseWheel(true)
    v.frame:SetScript("OnMouseWheel", function(_, d) v:ScrollBy(-d * 57) end)
    v.bg = Tex(v.frame, "BACKGROUND", -8)
    v.bg:SetColorTexture(1, 1, 1, 1)
    v.bgTex = Tex(v.frame, "BACKGROUND", -7)
    v.bgTex2 = Tex(v.frame, "BACKGROUND", -6)
    v.viewport = CreateFrame("Frame", nil, v.frame)
    v.viewport:SetClipsChildren(true)
    v.reveal = CreateFrame("Frame", nil, v.viewport)
    v.reveal:SetClipsChildren(true)
    v.canvas = CreateFrame("Frame", nil, v.reveal)
    v.canvas:SetSize(1, 1)
    v.pool = { tex = {}, fs = {}, link = {}, edit = {}, frame = {}, model = {} }
    v.used = { tex = {}, fs = {}, link = {}, edit = {}, frame = {}, model = {} }
    v.anims = {}
    v.links = {}
    v.inputs = {}
    self:BuildScrollbar(v)
    v.frame:SetScript("OnUpdate", function(_, e) v:OnUpdate(e) end)
    v.frame:SetScript("OnHide", function() v:StopAnim() end)
    v.frame:SetScript("OnShow", function() v:CheckAnim() end)
    v.animOn = true
    v:StopAnim()
    return v
end

function View:Relevel()
    local L = self.frame:GetFrameLevel()
    self.viewport:SetFrameLevel(L + 1)
    self.reveal:SetFrameLevel(L + 2)
    self.canvas:SetFrameLevel(L + 3)
    for _, f in ipairs(self.used.frame) do f:SetFrameLevel(L + 4) end
    for _, f in ipairs(self.used.model) do f:SetFrameLevel(L + 4) end
    for _, f in ipairs(self.used.link) do f:SetFrameLevel(L + 6) end
    for _, f in ipairs(self.used.edit) do f:SetFrameLevel(L + 7) end
    local sb = self.sb
    sb:SetFrameLevel(L + 9)
    sb.up:SetFrameLevel(L + 10); sb.down:SetFrameLevel(L + 10); sb.thumb:SetFrameLevel(L + 10)
end

---------------------------------------------------------------------------------------------------
-- scroll bar (always shown, like IE 6; disabled when the page fits)
---------------------------------------------------------------------------------------------------
local function ScrollTC(t, x, y, w, h)
    t:SetTexture(SCROLLTEX)
    t:SetTexCoord(x / 64, (x + w) / 64, y / 64, (y + h) / 64)
end

function Web:BuildScrollbar(v)
    local sb = CreateFrame("Frame", nil, v.frame)
    v.sb = sb
    sb:EnableMouse(true)
    sb.track = Tex(sb, "BACKGROUND", 0)
    ScrollTC(sb.track, 0, 17, 17, 3)
    sb.track:SetAllPoints(sb)
    local function Btn(x, y)
        local b = CreateFrame("Button", nil, sb)
        b.tex = Tex(b, "ARTWORK")
        ScrollTC(b.tex, x, y, 17, 17)
        b.tex:SetAllPoints(b)
        b.hl = Tex(b, "HIGHLIGHT")
        ScrollTC(b.hl, x, y, 17, 17)
        b.hl:SetAllPoints(b)
        b.hl:SetBlendMode("ADD")
        b.hl:SetAlpha(0.25)
        return b
    end
    sb.up = Btn(0, 0)
    sb.down = Btn(17, 0)
    local function Hold(b, dir)
        b:SetScript("OnMouseDown", function(self)
            self.tex:SetVertexColor(0.8, 0.85, 1)
            v:ScrollBy(dir * 19)
            self.held, self.acc = true, -0.35
        end)
        b:SetScript("OnMouseUp", function(self) self.held = false; self.tex:SetVertexColor(1, 1, 1) end)
        b:SetScript("OnHide", function(self) self.held = false end)
        b:SetScript("OnUpdate", function(self, e)
            if not self.held then return end
            self.acc = self.acc + e
            if self.acc > 0.05 then self.acc = 0; v:ScrollBy(dir * 19) end
        end)
    end
    Hold(sb.up, -1)
    Hold(sb.down, 1)
    local th = CreateFrame("Button", nil, sb)
    sb.thumb = th
    th.top = Tex(th, "ARTWORK", 0); ScrollTC(th.top, 34, 0, 17, 4)
    th.mid = Tex(th, "ARTWORK", 0); ScrollTC(th.mid, 34, 4, 17, 24)
    th.bot = Tex(th, "ARTWORK", 0); ScrollTC(th.bot, 34, 28, 17, 4)
    th.grip = Tex(th, "ARTWORK", 1); ScrollTC(th.grip, 51, 0, 8, 8)
    th.hl = Tex(th, "HIGHLIGHT"); th.hl:SetColorTexture(1, 1, 1, 0.18); th.hl:SetAllPoints(th)
    th:SetScript("OnMouseDown", function(self)
        local _, cy = GetCursorPosition()
        local s = self:GetEffectiveScale()
        self.drag = { y = cy / s, scroll = v.scroll }
    end)
    th:SetScript("OnMouseUp", function(self) self.drag = nil end)
    th:SetScript("OnHide", function(self) self.drag = nil end)
    th:SetScript("OnUpdate", function(self)
        local d = self.drag
        if not d then return end
        local _, cy = GetCursorPosition()
        local s = self:GetEffectiveScale()
        local dy = (d.y - cy / s) / v.k                     -- XP px moved down
        local range = (v.trackH or 1) - (v.thumbH or 1)
        if range > 0 then v:ScrollTo(d.scroll + dy * (v.contentH - v.viewH) / range) end
    end)
    sb:SetScript("OnMouseDown", function(self)
        -- click on the track: page up / down
        local _, cy = GetCursorPosition()
        local s = self:GetEffectiveScale()
        local top = th:GetTop()
        if top and cy / s > top then v:ScrollBy(-v.viewH + 19) else v:ScrollBy(v.viewH - 19) end
    end)
end

function View:LayoutScrollbar()
    local k, sb = self.k, self.sb
    local h = self.viewH
    sb:ClearAllPoints()
    sb:SetPoint("TOPRIGHT", self.frame, "TOPRIGHT", 0, 0)
    sb:SetSize(SB * k, h * k)
    sb.up:SetSize(SB * k, SB * k)
    sb.up:ClearAllPoints(); sb.up:SetPoint("TOP", sb, "TOP", 0, 0)
    sb.down:SetSize(SB * k, SB * k)
    sb.down:ClearAllPoints(); sb.down:SetPoint("BOTTOM", sb, "BOTTOM", 0, 0)
    self.trackH = max(1, h - 2 * SB)
    local active = self.contentH > h + 0.5
    sb.up.tex:SetDesaturated(not active); sb.down.tex:SetDesaturated(not active)
    sb.up.tex:SetAlpha(active and 1 or 0.55); sb.down.tex:SetAlpha(active and 1 or 0.55)
    local th = sb.thumb
    if not active or self.trackH < 12 then
        th:Hide()
        return
    end
    local thumbH = max(12, self.trackH * h / self.contentH)
    self.thumbH = thumbH
    local pos = (self.trackH - thumbH) * self.scroll / max(1, self.contentH - h)
    th:SetSize(SB * k, thumbH * k)
    th:ClearAllPoints()
    th:SetPoint("TOP", sb, "TOP", 0, -(SB + pos) * k)
    th.top:ClearAllPoints(); th.top:SetPoint("TOPLEFT"); th.top:SetPoint("TOPRIGHT"); th.top:SetHeight(4 * k)
    th.bot:ClearAllPoints(); th.bot:SetPoint("BOTTOMLEFT"); th.bot:SetPoint("BOTTOMRIGHT"); th.bot:SetHeight(4 * k)
    th.mid:ClearAllPoints(); th.mid:SetPoint("TOPLEFT", 0, -4 * k); th.mid:SetPoint("BOTTOMRIGHT", 0, 4 * k)
    th.grip:SetSize(8 * k, 8 * k)
    th.grip:ClearAllPoints(); th.grip:SetPoint("CENTER", th, "CENTER", 0, 0)
    th.grip:SetShown(thumbH > 16)
    th:Show()
end

function View:ScrollTo(y)
    local maxS = max(0, self.contentH - self.viewH)
    y = max(0, min(maxS, floor((y or 0) + 0.5)))
    if y == self.scroll and self.placed then return end
    self.scroll = y
    self.placed = true
    self.canvas:ClearAllPoints()
    self.canvas:SetPoint("TOPLEFT", self.reveal, "TOPLEFT", 0, y * self.k)
    self:LayoutScrollbar()
    self:UpdateHits()
    self:UpdateReveal()
end

function View:ScrollBy(dy) self:ScrollTo(self.scroll + dy) end

-- mouse only for links / inputs inside the visible part; models hide when they leave it
function View:UpdateHits()
    local top, bot = self.scroll, self.scroll + min(self.viewH, self.revealPx or self.viewH)
    for _, b in ipairs(self.used.link) do
        b:EnableMouse(b.y1 > top and b.y0 < bot)
    end
    for _, e in ipairs(self.used.edit) do
        local vis = e.y1 > top and e.y0 < bot
        e:EnableMouse(vis)
        if not vis and e:HasFocus() then e:ClearFocus() end
    end
    for _, m in ipairs(self.used.model) do
        m:SetShown(m.y0 >= top - 1 and m.y1 <= bot + 1)
    end
end

-- progressive reveal while "downloading": px of the page shown (nil = all)
function View:SetReveal(px)
    self.revealPx = px
    self:UpdateReveal()
    self:UpdateHits()
end

function View:UpdateReveal()
    local k = self.k
    local h = self.viewH
    if self.revealPx then h = max(0, min(self.viewH, self.revealPx - self.scroll)) end
    self.reveal:ClearAllPoints()
    self.reveal:SetPoint("TOPLEFT", self.viewport, "TOPLEFT", 0, 0)
    self.reveal:SetSize(self.viewW * k, max(0.01, h * k))
end

function View:SetSize(w, h, k)
    self.k = k or self.k
    self.viewW, self.viewH = max(10, w - SB), max(10, h)
    local kk = self.k
    self.bg:ClearAllPoints(); self.bg:SetAllPoints(self.frame)
    self.viewport:ClearAllPoints()
    self.viewport:SetPoint("TOPLEFT", self.frame, "TOPLEFT", 0, 0)
    self.viewport:SetSize(self.viewW * kk, self.viewH * kk)
    self.canvas:SetSize(self.viewW * kk, max(1, self.contentH) * kk)
    self:LayoutBg()
    self.placed = false
    self:ScrollTo(self.scroll)
end

---------------------------------------------------------------------------------------------------
-- pools
---------------------------------------------------------------------------------------------------
function View:GetTex(layer, sub)
    local t = tremove(self.pool.tex)
    if not t then t = self.canvas:CreateTexture(nil, "ARTWORK") end
    t:SetDrawLayer(layer or "ARTWORK", sub or 0)
    t:Show()
    self.used.tex[#self.used.tex + 1] = t
    return t
end

function View:GetFS(layer)
    local f = tremove(self.pool.fs)
    if not f then
        f = self.canvas:CreateFontString(nil, "OVERLAY")
        f:SetWordWrap(false)
        f:SetJustifyH("LEFT")
    end
    f:SetDrawLayer(layer or "OVERLAY", 0)
    f:Show()
    self.used.fs[#self.used.fs + 1] = f
    return f
end

function View:GetLink()
    local b = tremove(self.pool.link)
    if not b then
        b = CreateFrame("Button", nil, self.canvas)
        b:RegisterForClicks("LeftButtonUp")
        local v = self
        b:SetScript("OnEnter", function(s) v:HoverLink(s.link, true) end)
        b:SetScript("OnLeave", function(s) v:HoverLink(s.link, false) end)
        b:SetScript("OnClick", function(s) v:ClickLink(s.link) end)
    end
    b:SetFrameLevel(self.frame:GetFrameLevel() + 6)
    b:Show()
    self.used.link[#self.used.link + 1] = b
    return b
end

function View:GetEdit(multi)
    local e
    for i, x in ipairs(self.pool.edit) do
        if (x.multi and true or false) == (multi and true or false) then e = tremove(self.pool.edit, i) break end
    end
    if not e then
        e = CreateFrame("EditBox", nil, self.canvas)
        e.multi = multi
        e:SetAutoFocus(false)
        e:SetMultiLine(multi and true or false)
        SetFont(e, "arial", 13, false)
        e:SetTextColor(0, 0, 0, 1)
        e:SetMaxLetters(multi and 600 or 120)
        e.bg = e:CreateTexture(nil, "BACKGROUND")
        e.bg:SetColorTexture(1, 1, 1, 1)
        e.edges = {}
        for i = 1, 4 do
            e.edges[i] = e:CreateTexture(nil, "BORDER")
            e.edges[i]:SetColorTexture(0x7F / 255, 0x9D / 255, 0xB9 / 255, 1)
        end
        e:SetScript("OnEscapePressed", function(s) s:ClearFocus() end)
        e:SetScript("OnEnterPressed", function(s)
            if s.multi then s:Insert("\n") return end
            local cb = s.onEnter
            s:ClearFocus()
            if cb then cb(s:GetText()) end
        end)
        e:SetScript("OnHide", function(s) s:ClearFocus() end)
        e:SetScript("OnEditFocusGained", function(s) Web.focusEdit = s end)
        e:SetScript("OnEditFocusLost", function(s) if Web.focusEdit == s then Web.focusEdit = nil end end)
    end
    e:SetFrameLevel(self.frame:GetFrameLevel() + 7)
    e:Show()
    self.used.edit[#self.used.edit + 1] = e
    return e
end

function View:GetFrame()
    local f = tremove(self.pool.frame)
    if not f then
        f = CreateFrame("Frame", nil, self.canvas)
        f.fs = f:CreateFontString(nil, "OVERLAY")
        f.fs:SetWordWrap(false)
        f.bg = f:CreateTexture(nil, "BACKGROUND")
    end
    f:SetFrameLevel(self.frame:GetFrameLevel() + 4)
    f:SetClipsChildren(true)
    f:Show()
    self.used.frame[#self.used.frame + 1] = f
    return f
end

function View:Clear()
    if self.onHover then self.onHover(nil) end
    for _, t in ipairs(self.used.tex) do
        t:Hide(); t:ClearAllPoints(); t:SetTexture(nil); t:SetTexCoord(0, 1, 0, 1); t:SetVertexColor(1, 1, 1, 1)
        t:SetAlpha(1); t:SetBlendMode("BLEND"); t:SetDesaturated(false)
        self.pool.tex[#self.pool.tex + 1] = t
    end
    for _, f in ipairs(self.used.fs) do
        f:Hide(); f:ClearAllPoints(); f:SetAlpha(1)
        self.pool.fs[#self.pool.fs + 1] = f
    end
    for _, b in ipairs(self.used.link) do
        b:Hide(); b:ClearAllPoints(); b.link = nil
        self.pool.link[#self.pool.link + 1] = b
    end
    for _, e in ipairs(self.used.edit) do
        e:ClearFocus(); e:Hide(); e:ClearAllPoints(); e:SetText(""); e.onEnter = nil
        self.pool.edit[#self.pool.edit + 1] = e
    end
    for _, f in ipairs(self.used.frame) do
        f:Hide(); f:ClearAllPoints(); f:SetScript("OnUpdate", nil)
        self.pool.frame[#self.pool.frame + 1] = f
    end
    for _, m in ipairs(self.used.model) do
        m:Hide(); m:ClearAllPoints()
        Try(m.ClearModel, m)
        self.pool.model[#self.pool.model + 1] = m
    end
    for key in pairs(self.used) do self.used[key] = {} end
    self.anims, self.links, self.inputs, self.sparkles = {}, {}, {}, nil
    self.contentH = 0
end

---------------------------------------------------------------------------------------------------
-- text layout
---------------------------------------------------------------------------------------------------
local function Inherit(parent, node)
    local s = setmetatable({}, { __index = parent })
    if node then
        for _, key in ipairs({ "face", "size", "color", "bold", "link", "vlink", "hover", "talign", "lh", "linkU" }) do
            if node[key] ~= nil then s[key] = node[key] end
        end
    end
    return s
end

local function SpanStyle(st, sp, scale)
    local face = sp.face or st.face or "times"
    local size = (sp.size or st.size or 16) * (scale or 1)
    local bold = sp.bold
    if bold == nil then bold = st.bold end
    local isLink = sp.href or sp.onClick
    local color = sp.color or (isLink and (sp.visited and st.vlink or st.link)) or st.color or "#000000"
    return face, size, bold and true or false, color
end

-- lays a paragraph out: returns height (XP px)
function View:Para(node, st, x, y, w)
    local k, scale = self.k, self.textScale or 1
    st = Inherit(st, node)
    local align = node.align or st.talign or "left"
    local indent = node.indent or 0
    x, w = x + indent, w - indent
    local lines, cur = {}, { w = 0, segs = {}, h = 0, asc = 0 }
    local pendingSpace = false
    local function NewLine()
        lines[#lines + 1] = cur
        cur = { w = 0, segs = {}, h = 0, asc = 0 }
        pendingSpace = false
    end
    local n = #node
    for i = 1, n do
        local sp = node[i]
        if type(sp) ~= "table" then sp = { tostring(sp) } end
        if sp.href and self.visited and type(sp.href) == "string" and self.visited[sp.href] then
            sp = setmetatable({ visited = true }, { __index = sp })
        end
        local face, size, bold, color = SpanStyle(st, sp, scale)
        local fsize = size * k
        local lhf = (Web.FONTS[face] or Web.FONTS.times)[3]
        local lh = (node.lh and node.lh * scale) or size * lhf
        local spaceW = (TW(face, bold, fsize, "a a") - TW(face, bold, fsize, "aa")) / k
        local text = tostring(sp[1] or "")
        local seg = nil
        local pos = 1
        while pos <= #text do
            local nl = text:find("\n", pos, true)
            local chunk = text:sub(pos, (nl or (#text + 1)) - 1)
            -- words of this chunk
            local cpos = 1
            while true do
                local s1, e1, ws, word = chunk:find("^(%s*)(%S+)", cpos)
                if not s1 then
                    if chunk:sub(cpos):find("%s") then pendingSpace = true end
                    break
                end
                cpos = e1 + 1
                if ws ~= "" then pendingSpace = true end
                if word:find("|", 1, true) then word = word:gsub("|", "||") end
                local ww = TW(face, bold, fsize, word) / k
                local gap = (pendingSpace and cur.w > 0) and spaceW or 0
                if cur.w > 0 and cur.w + gap + ww > w + 0.5 then
                    NewLine()
                    seg, gap = nil, 0
                end
                if seg and seg.line == cur then
                    seg.text = seg.text .. (gap > 0 and " " or "") .. word
                    seg.w = seg.w + gap + ww
                else
                    seg = { line = cur, x = cur.w + gap, w = ww, text = word, face = face, size = size, bold = bold,
                            color = color, sp = sp, lh = lh, u = sp.u }
                    cur.segs[#cur.segs + 1] = seg
                end
                cur.w = cur.w + gap + ww
                if lh > cur.h then cur.h = lh end
                if size > cur.asc then cur.asc = size end
                pendingSpace = false
            end
            if nl then
                if cur.h == 0 then cur.h = lh end
                NewLine()
                seg = nil
                pos = nl + 1
            else
                break
            end
        end
        if cur.h == 0 and #cur.segs == 0 then cur.h = max(cur.h, 0) end
    end
    if #cur.segs > 0 or #lines == 0 then
        if cur.h == 0 then
            local face, size = SpanStyle(st, {}, scale)
            cur.h = size * (Web.FONTS[face] or Web.FONTS.times)[3]
        end
        lines[#lines + 1] = cur
    end
    -- place
    local yy = y
    local fsList = {}
    for _, ln in ipairs(lines) do
        local ox = 0
        if align == "center" then ox = floor((w - ln.w) / 2)
        elseif align == "right" then ox = w - ln.w end
        for _, sg in ipairs(ln.segs) do
            local fs = self:GetFS("OVERLAY")
            SetFont(fs, sg.face, sg.size * k, sg.bold)
            local c = C(sg.color) or C("#000000")
            fs:SetTextColor(c[1], c[2], c[3], 1)
            fs:SetShadowOffset(0, 0)
            fs:SetText(sg.text)
            local top = yy + (ln.h - sg.lh) + (sg.lh - sg.size) * 0.5
            fs:SetPoint("TOPLEFT", self.canvas, "TOPLEFT", (x + ox + sg.x) * k, -top * k)
            fsList[#fsList + 1] = fs
            local sp = sg.sp
            local underline = sg.u
            if sp.href or sp.onClick then
                local key = sp.group or sp          -- spans of one link (Google's bold words) share it
                local L = self.links[key]
                if not L then
                    L = { href = sp.href or sp.onClick, segs = {}, sp = sp, hover = sp.hover or (self.style and self.style.hover),
                          color = c, status = sp.status }
                    self.links[key] = L
                end
                local mode = sp.linkU or st.linkU or (self.style and self.style.linkU) or "always"
                local ul = self:GetTex("OVERLAY", 1)
                ul:SetColorTexture(c[1], c[2], c[3], 1)
                ul:SetPoint("TOPLEFT", self.canvas, "TOPLEFT", (x + ox + sg.x) * k, -(top + sg.size * 1.02) * k)
                ul:SetSize(sg.w * k, max(1, sg.size / 14) * k)
                ul:SetShown(mode == "always")
                local b = self:GetLink()
                b.link = L
                b:SetPoint("TOPLEFT", self.canvas, "TOPLEFT", (x + ox + sg.x) * k, -(yy) * k)
                b:SetSize(max(2, sg.w) * k, ln.h * k)
                b.y0, b.y1 = yy, yy + ln.h
                L.segs[#L.segs + 1] = { fs = fs, ul = ul, mode = mode, color = c }
            elseif underline then
                local ul = self:GetTex("OVERLAY", 1)
                ul:SetColorTexture(c[1], c[2], c[3], 1)
                ul:SetPoint("TOPLEFT", self.canvas, "TOPLEFT", (x + ox + sg.x) * k, -(top + sg.size * 1.02) * k)
                ul:SetSize(sg.w * k, max(1, sg.size / 14) * k)
            end
        end
        yy = yy + ln.h
    end
    if node.blink then
        self.anims[#self.anims + 1] = { kind = "blink", list = fsList, t = 0 }
    end
    return yy - y, lines
end

function View:HoverLink(L, on)
    if not L then return end
    local hc = L.hover and C(L.hover)
    for _, s in ipairs(L.segs) do
        if s.mode == "hover" then s.ul:SetShown(on) end
        if hc then
            local c = on and hc or s.color or L.color
            s.fs:SetTextColor(c[1], c[2], c[3], 1)
            s.ul:SetColorTexture(c[1], c[2], c[3], 1)
        end
    end
    if self.onHover then
        local h = L.status or L.href
        if type(h) ~= "string" then h = on and "javascript:void(0)" or nil end
        if h and h:sub(1, 1) == "/" and self.url then h = "http://" .. (self.host or "") .. h end
        self.onHover(on and h or nil)
    end
end

function View:ClickLink(L)
    if not L or not self.onLink then return end
    self.onLink(L.href)
end

---------------------------------------------------------------------------------------------------
-- block layout. Every function returns the height used (XP px).
---------------------------------------------------------------------------------------------------
local Layout

-- WoW never takes the keyboard back from an edit box on its own: a click anywhere else clears the
-- focus of the page / address edit boxes (so the game keys work again)
do
    local f = CreateFrame("Frame")
    if pcall(f.RegisterEvent, f, "GLOBAL_MOUSE_DOWN") then
        f:SetScript("OnEvent", function()
            local e = Web.focusEdit
            if e and not (e.IsMouseOver and e:IsMouseOver()) then
                Web.focusEdit = nil
                pcall(e.ClearFocus, e)
            end
        end)
    end
end

local function Pads(n)
    local p = n.pad or 0
    return n.padT or p, n.padR or p, n.padB or p, n.padL or p
end

local function Rect(v, layer, sub, c, x, y, w, h, a)
    local t = v:GetTex(layer, sub)
    local cc = C(c) or C("#000000")
    t:SetColorTexture(cc[1], cc[2], cc[3], a or 1)
    t:SetPoint("TOPLEFT", v.canvas, "TOPLEFT", x * v.k, -y * v.k)
    t:SetSize(max(0.01, w) * v.k, max(0.01, h) * v.k)
    return t
end
Web.Rect = Rect

local function Border(v, c, x, y, w, h, bw, depth)
    bw = bw or 1
    local sub = min(7, (depth or 0) - 8 + 1)
    if type(c) == "table" and c.raised ~= nil then
        local lt, dk = C(c.light or "#FFFFFF"), C(c.dark or "#808080")
        if not c.raised then lt, dk = dk, lt end
        Rect(v, "BORDER", 0, lt, x, y, w, bw); Rect(v, "BORDER", 0, lt, x, y, bw, h)
        Rect(v, "BORDER", 0, dk, x, y + h - bw, w, bw); Rect(v, "BORDER", 0, dk, x + w - bw, y, bw, h)
        return
    end
    Rect(v, "BORDER", 0, c, x, y, w, bw)
    Rect(v, "BORDER", 0, c, x, y + h - bw, w, bw)
    Rect(v, "BORDER", 0, c, x, y, bw, h)
    Rect(v, "BORDER", 0, c, x + w - bw, y, bw, h)
    return sub
end

local function Width(spec, avail)
    if type(spec) == "number" then return min(spec, avail) end
    if type(spec) == "string" then
        local pct = spec:match("^(%d+)%%$")
        if pct then return floor(avail * tonumber(pct) / 100) end
    end
    return avail
end

local function BoxBg(v, n, x, y, w, h, depth)
    if n.bg then
        local t = v:GetTex("BACKGROUND", min(7, -8 + depth))
        if type(n.bg) == "table" and n.bg.grad then
            local a, b = C(n.bg.grad[1]), C(n.bg.grad[2])
            t:SetColorTexture(1, 1, 1, 1)
            if CreateColor and t.SetGradient then
                pcall(t.SetGradient, t, n.bg.dir or "VERTICAL", CreateColor(b[1], b[2], b[3], 1), CreateColor(a[1], a[2], a[3], 1))
            end
        else
            local c = C(n.bg)
            t:SetColorTexture(c[1], c[2], c[3], n.bgA or 1)
        end
        t:SetPoint("TOPLEFT", v.canvas, "TOPLEFT", x * v.k, -y * v.k)
        t:SetSize(w * v.k, h * v.k)
    end
    if n.bgImg then   -- atlas image stretched (e.g. the hotmail bar)
        local t = v:GetTex("BACKGROUND", min(7, -7 + depth))
        SetAtlasImg(t, n.bgImg)
        t:SetPoint("TOPLEFT", v.canvas, "TOPLEFT", x * v.k, -y * v.k)
        t:SetSize(w * v.k, h * v.k)
    end
    if n.border then Border(v, n.border, x, y, w, h, n.bw, depth) end
end

local function LayoutChildren(v, n, st, x, y, w, depth)
    local yy = y
    for i = 1, #n do
        local c = n[i]
        if type(c) == "table" then
            yy = yy + (c.mt or 0)
            yy = yy + Layout(v, c, st, x, yy, w, depth)
            yy = yy + (c.mb or 0)
        elseif type(c) == "string" then
            yy = yy + v:Para({ c }, st, x, yy, w)
        end
    end
    return yy - y
end

local function LayoutBox(v, n, st, x, y, w, depth)
    local bw = Width(n.w, w)
    local bx = x
    if n.align == "center" then bx = x + floor((w - bw) / 2) elseif n.align == "right" then bx = x + w - bw end
    local pt, pr, pb, pl = Pads(n)
    local s = Inherit(st, n)
    local ch = LayoutChildren(v, n, s, bx + pl, y + pt, bw - pl - pr, depth + 1)
    local h = max(n.minH or 0, ch + pt + pb, n.h or 0)
    if n.cellH and n.cellH > h then h = n.cellH end
    BoxBg(v, n, bx, y, bw, h, depth)
    return h, bw
end

local function LayoutRow(v, n, st, x, y, w, depth)
    local gap = n.gap or 0
    if n.w then
        local rw = Width(n.w, w)
        if n.align == "center" then x = x + floor((w - rw) / 2) elseif n.align == "right" then x = x + w - rw end
        w = rw
    end
    local cols = {}
    local fixed, stars = 0, 0
    for i = 1, #n do
        local c = n[i]
        if type(c) == "table" then
            cols[#cols + 1] = c
            if c.w == "*" or c.w == nil then stars = stars + 1 else fixed = fixed + Width(c.w, w) end
        end
    end
    local totalGap = gap * max(0, #cols - 1)
    local starW = stars > 0 and max(0, floor((w - fixed - totalGap) / stars)) or 0
    -- pass 1: measure heights (layout, then re-layout cells with the shared height for backgrounds)
    local widths, maxH = {}, 0
    for i, c in ipairs(cols) do
        widths[i] = (c.w == "*" or c.w == nil) and starW or Width(c.w, w)
    end
    -- lay out each column once into a temporary list so backgrounds can use the row height
    local s = Inherit(st, n)
    local heights = {}
    local cx = x
    local marks = {}
    for i, c in ipairs(cols) do
        local cw = widths[i]
        local mark = #v.used.tex
        local pt, pr, pb, pl = Pads(c)
        local cs = Inherit(s, c)
        local ch = LayoutChildren(v, c, cs, cx + pl, y + pt, cw - pl - pr, depth + 1) + pt + pb
        heights[i] = max(ch, c.minH or 0)
        if heights[i] > maxH then maxH = heights[i] end
        marks[i] = { x = cx, w = cw }
        cx = cx + cw + gap
    end
    maxH = max(maxH, n.minH or 0)
    for i, c in ipairs(cols) do
        BoxBg(v, c, marks[i].x, y, marks[i].w, (n.equal == false) and heights[i] or maxH, depth)
    end
    BoxBg(v, n, x, y, w, maxH, depth - 1)
    return maxH
end

local function PlaceImg(v, n, x, y, w, h)
    local k = v.k
    local t = v:GetTex("ARTWORK", n.sub or 0)
    local ok = false
    if n.portrait then
        ok = Try(SetPortraitTexture, t, n.portrait) ~= nil or true
    elseif n.img then
        ok = SetAtlasImg(t, n.img)
    elseif n.icon then
        ok = SetIcon(t, n.icon)
    elseif n.classIcon then
        local tc = CLASS_ICON_TCOORDS and CLASS_ICON_TCOORDS[n.classIcon]
        if tc then
            t:SetTexture("Interface\\TargetingFrame\\UI-Classes-Circles")
            t:SetTexCoord(tc[1], tc[2], tc[3], tc[4])
            ok = true
        end
    elseif n.tex then
        ok = pcall(t.SetTexture, t, n.tex)
        if n.tc then t:SetTexCoord(n.tc[1], n.tc[2], n.tc[3], n.tc[4]) end
    end
    if not ok then t:SetColorTexture(0.8, 0.8, 0.8, 1) end
    if n.desat then t:SetDesaturated(true) end
    if n.vc then local c = C(n.vc); t:SetVertexColor(c[1], c[2], c[3], 1) end
    t:SetAlpha(n.alpha or 1)
    t:SetPoint("TOPLEFT", v.canvas, "TOPLEFT", x * k, -y * k)
    t:SetSize(w * k, h * k)
    if n.border then Border(v, n.border, x - (n.bw or 1), y - (n.bw or 1), w + 2 * (n.bw or 1), h + 2 * (n.bw or 1), n.bw, 8) end
    if n.href then
        local L = { href = n.href, segs = {}, status = n.status }
        local b = v:GetLink()
        b.link = L
        b:SetPoint("TOPLEFT", v.canvas, "TOPLEFT", x * k, -y * k)
        b:SetSize(w * k, h * k)
        b.y0, b.y1 = y, y + h
    end
    -- loading: pictures pop in a little after the text (Downloading picture ...)
    if v.loading and not n.noDelay then
        t:SetAlpha(0)
        v.pending = v.pending or {}
        v.pending[#v.pending + 1] = { tex = t, a = n.alpha or 1, name = n.src or n.img or "image" }
    end
    if n.anim == "digger" then
        v.anims[#v.anims + 1] = { kind = "flip", tex = t, a = "digger", b = "digger2", t = 0, rate = 0.35 }
    elseif n.anim == "blink" then
        v.anims[#v.anims + 1] = { kind = "blink", list = { t }, t = 0 }
    end
    return t
end

local function ImgSize(n)
    local r = n.img and Web.IMG[n.img] or (n.icon and Web.ICONS[n.icon])
    local w = n.w or (r and r[3]) or 32
    local h = n.h or (r and r[4]) or 32
    if n.w and not n.h and r then h = floor(r[4] * n.w / r[3] + 0.5) end
    return w, h
end

local function LayoutImg(v, n, st, x, y, w)
    local iw, ih = ImgSize(n)
    if iw > w then ih = floor(ih * w / iw); iw = w end
    local align = n.align or st.talign or "left"
    local ix = x
    if align == "center" then ix = x + floor((w - iw) / 2) elseif align == "right" then ix = x + w - iw end
    PlaceImg(v, n, ix, y, iw, ih)
    return ih
end

local function LayoutModel(v, n, st, x, y, w)
    local mw, mh = n.w or 100, n.h or 100
    local align = n.align or st.talign or "left"
    local mx = x
    if align == "center" then mx = x + floor((w - mw) / 2) end
    local k = v.k
    -- backdrop (shown if the model can't be made)
    local bg = Rect(v, "ARTWORK", 0, n.bg or "#2A2A2A", mx, y, mw, mh)
    local m = tremove(v.pool.model)
    if not m then
        local ok, f = pcall(CreateFrame, "PlayerModel", nil, v.canvas)
        if ok and f then m = f end
    end
    if m then
        m:SetFrameLevel(v.frame:GetFrameLevel() + 4)
        m:ClearAllPoints()
        m:SetPoint("TOPLEFT", v.canvas, "TOPLEFT", mx * k, -y * k)
        m:SetSize(mw * k, mh * k)
        m.y0, m.y1 = y, y + mh
        m:Show()
        local ok = pcall(m.SetUnit, m, n.unit or "player")
        if ok then
            pcall(m.SetPortraitZoom, m, n.zoom or 0.85)
            pcall(m.SetCamDistanceScale, m, n.cam or 1)
            if n.facing then pcall(m.SetFacing, m, n.facing) end
        else
            m:Hide()
            PlaceImg(v, { portrait = n.unit or "player" }, mx, y, mw, mh)
        end
        v.used.model[#v.used.model + 1] = m
    else
        PlaceImg(v, { portrait = n.unit or "player" }, mx, y, mw, mh)
    end
    if n.border then Border(v, n.border, mx - 1, y - 1, mw + 2, mh + 2, 1, 8) end
    return mh
end

-- XP-themed push button (IE 6 on XP draws form buttons with the Luna theme)
local function Button(v, n, st, x, y)
    local k = v.k
    local face, size = n.face or "tahoma", n.size or 11
    local tw = TW(face, n.bold, size * k, n.text or "") / k
    local bw = n.w or max(75, tw + 16)
    local bh = n.h or 23
    -- face
    local t = v:GetTex("ARTWORK", 0)
    t:SetColorTexture(1, 1, 1, 1)
    if CreateColor then
        pcall(t.SetGradient, t, "VERTICAL", CreateColor(0xD6 / 255, 0xD0 / 255, 0xC5 / 255, 1), CreateColor(1, 1, 1, 1))
    end
    t:SetPoint("TOPLEFT", v.canvas, "TOPLEFT", (x + 1) * k, -(y + 1) * k)
    t:SetSize((bw - 2) * k, (bh - 2) * k)
    local edge = n.border or "#003C74"
    Rect(v, "ARTWORK", 1, edge, x + 2, y, bw - 4, 1)
    Rect(v, "ARTWORK", 1, edge, x + 2, y + bh - 1, bw - 4, 1)
    Rect(v, "ARTWORK", 1, edge, x, y + 2, 1, bh - 4)
    Rect(v, "ARTWORK", 1, edge, x + bw - 1, y + 2, 1, bh - 4)
    Rect(v, "ARTWORK", 1, edge, x + 1, y + 1, 1, 1)
    Rect(v, "ARTWORK", 1, edge, x + bw - 2, y + 1, 1, 1)
    Rect(v, "ARTWORK", 1, edge, x + 1, y + bh - 2, 1, 1)
    Rect(v, "ARTWORK", 1, edge, x + bw - 2, y + bh - 2, 1, 1)
    local fs = v:GetFS("OVERLAY")
    SetFont(fs, face, size * k, n.bold)
    local c = C(n.color or "#000000")
    fs:SetTextColor(c[1], c[2], c[3], 1)
    fs:SetShadowOffset(0, 0)
    fs:SetText(n.text or "")
    fs:SetPoint("TOPLEFT", v.canvas, "TOPLEFT", (x + floor((bw - tw) / 2)) * k, -(y + floor((bh - size) / 2) - 1) * k)
    local L = { href = n.onClick or n.href, segs = {}, status = n.status or "", text = n.text }
    local b = v:GetLink()
    b.link = L
    b:SetPoint("TOPLEFT", v.canvas, "TOPLEFT", x * k, -y * k)
    b:SetSize(bw * k, bh * k)
    b.y0, b.y1 = y, y + bh
    return bw, bh
end

local function Input(v, n, st, x, y)
    local k = v.k
    local iw, ih = n.w or 150, n.h or (n.multi and 60 or 21)
    local e = v:GetEdit(n.multi)
    SetFont(e, n.face or "arial", (n.size or 13) * k, false)
    e:SetTextColor(0, 0, 0, 1)
    e:SetTextInsets(3 * k, 3 * k, 2 * k, 2 * k)
    e:SetPoint("TOPLEFT", v.canvas, "TOPLEFT", x * k, -y * k)
    e:SetSize(iw * k, ih * k)
    e.bg:ClearAllPoints(); e.bg:SetAllPoints(e)
    local one = k
    local E = e.edges
    E[1]:ClearAllPoints(); E[1]:SetPoint("TOPLEFT"); E[1]:SetPoint("TOPRIGHT"); E[1]:SetHeight(one)
    E[2]:ClearAllPoints(); E[2]:SetPoint("BOTTOMLEFT"); E[2]:SetPoint("BOTTOMRIGHT"); E[2]:SetHeight(one)
    E[3]:ClearAllPoints(); E[3]:SetPoint("TOPLEFT"); E[3]:SetPoint("BOTTOMLEFT"); E[3]:SetWidth(one)
    E[4]:ClearAllPoints(); E[4]:SetPoint("TOPRIGHT"); E[4]:SetPoint("BOTTOMRIGHT"); E[4]:SetWidth(one)
    e:SetText(n.value or "")
    e:SetCursorPosition(0)
    e.y0, e.y1 = y, y + ih
    if n.id then v.inputs[n.id] = e end
    if n.onEnter then
        e.onEnter = function(text) v:Action(n.onEnter, text) end
    end
    if n.focus then v.focusEdit = e end
    return iw, ih
end

local function Check(v, n, st, x, y)
    local k = v.k
    Rect(v, "ARTWORK", 0, "#FFFFFF", x, y + 1, 13, 13)
    Border(v, "#1C5180", x, y + 1, 13, 13, 1, 8)
    if n.checked then
        local t = v:GetTex("ARTWORK", 2)
        SetIcon(t, "check")
        t:SetPoint("TOPLEFT", v.canvas, "TOPLEFT", (x - 1) * k, -(y) * k)
        t:SetSize(15 * k, 15 * k)
    end
    return 13, 15
end

-- one line of inline items
local function LayoutFlow(v, n, st, x, y, w, depth)
    local gap = n.gap or 4
    local s = Inherit(st, n)
    local items, total, maxH = {}, 0, 0
    -- measure
    for i = 1, #n do
        local c = n[i]
        if type(c) == "string" then c = { t = "p", c } end
        local iw, ih
        if c.t == "input" then iw, ih = c.w or 150, c.h or (c.multi and 60 or 21)
        elseif c.t == "button" then
            local tw = TW(c.face or "tahoma", c.bold, (c.size or 11) * v.k, c.text or "") / v.k
            iw, ih = c.w or max(75, tw + 16), c.h or 23
        elseif c.t == "img" then iw, ih = ImgSize(c)
        elseif c.t == "check" then iw, ih = 13, 15
        elseif c.t == "space" then iw, ih = c.w or 8, 1
        else
            local s2 = Inherit(s, c)
            local face, size = SpanStyle(s2, {}, v.textScale)
            local tw, lineW, lines = 0, 0, 1
            for j = 1, #c do
                local sp = c[j]
                if type(sp) ~= "table" then sp = { tostring(sp) } end
                local f2, z2, b2 = SpanStyle(s2, sp, v.textScale)
                local txt = tostring(sp[1] or "")
                local first = true
                for part in (txt .. "\n"):gmatch("([^\n]*)\n") do
                    if not first then lines = lines + 1; lineW = 0 end
                    first = false
                    lineW = lineW + TW(f2, b2, z2 * v.k, (part:gsub("|", "||"))) / v.k
                    if lineW > tw then tw = lineW end
                end
            end
            local lh = c.lh and c.lh * (v.textScale or 1) or size * (Web.FONTS[face] or Web.FONTS.times)[3]
            iw, ih = ceil(tw) + 2, lh * lines
        end
        items[#items + 1] = { c = c, w = iw, h = ih }
        total = total + iw
        if ih > maxH then maxH = ih end
    end
    total = total + gap * max(0, #items - 1)
    local align = n.align or s.talign or "left"
    local cx = x
    if align == "center" then cx = x + floor((w - total) / 2) elseif align == "right" then cx = x + w - total end
    for _, it in ipairs(items) do
        local c = it.c
        local iy = y + floor((maxH - it.h) / 2)
        if c.t == "input" then Input(v, c, s, cx, iy)
        elseif c.t == "button" then Button(v, c, s, cx, iy)
        elseif c.t == "img" then PlaceImg(v, c, cx, iy, it.w, it.h)
        elseif c.t == "check" then Check(v, c, s, cx, iy)
        elseif c.t == "space" then -- nothing
        else
            local pn = { align = "left" }
            for k2, v2 in pairs(c) do if k2 ~= "align" then pn[k2] = v2 end end
            v:Para(pn, s, cx, iy, it.w + 4)
        end
        cx = cx + it.w + gap
    end
    return maxH
end

local function LayoutMarquee(v, n, st, x, y, w)
    local k = v.k
    local s = Inherit(st, n)
    local face, size, bold, color = SpanStyle(s, n, v.textScale)
    local h = n.h or ceil(size * 1.3)
    local f = v:GetFrame()
    f:SetPoint("TOPLEFT", v.canvas, "TOPLEFT", x * k, -y * k)
    f:SetSize(w * k, h * k)
    if n.bg then
        local c = C(n.bg)
        f.bg:SetColorTexture(c[1], c[2], c[3], 1)
        f.bg:SetAllPoints(f)
        f.bg:Show()
    else
        f.bg:Hide()
    end
    SetFont(f.fs, face, size * k, bold)
    local c = C(color)
    f.fs:SetTextColor(c[1], c[2], c[3], 1)
    f.fs:SetShadowOffset(0, 0)
    f.fs:SetText(n.text or "")
    local tw = TW(face, bold, size * k, n.text or "") / k
    local a = { kind = "marquee", fs = f.fs, frame = f, x = w, w = w, tw = tw, speed = n.speed or 60, h = h, size = size,
                dir = n.dir or "left" }
    f.fs:ClearAllPoints()
    f.fs:SetPoint("LEFT", f, "LEFT", w * k, 0)
    v.anims[#v.anims + 1] = a
    return h
end

local function LayoutCounter(v, n, st, x, y, w)
    local k = v.k
    local digits = n.digits or 6
    local s = tostring(floor(n.value or 0))
    s = string.rep("0", max(0, digits - #s)) .. s
    local cw, ch = n.cw or 13, n.ch or 18
    local total = #s * cw
    local align = n.align or st.talign or "left"
    local cx = x
    if align == "center" then cx = x + floor((w - total) / 2) end
    for i = 1, #s do
        Rect(v, "ARTWORK", 0, n.bg or "#000000", cx + (i - 1) * cw, y, cw - 1, ch)
        Rect(v, "ARTWORK", 1, "#444444", cx + (i - 1) * cw, y + floor(ch / 2), cw - 1, 1)
        local fs = v:GetFS("OVERLAY")
        SetFont(fs, "courier", 15 * k, true)
        local c = C(n.color or "#33FF33")
        fs:SetTextColor(c[1], c[2], c[3], 1)
        fs:SetShadowOffset(0, 0)
        fs:SetText(s:sub(i, i))
        fs:SetPoint("TOPLEFT", v.canvas, "TOPLEFT", (cx + (i - 1) * cw + 2) * k, -(y + 1) * k)
    end
    return ch
end

local function LayoutList(v, n, st, x, y, w, depth)
    local s = Inherit(st, n)
    local yy = y
    local indent = n.indent or 22
    for i = 1, #n do
        local item = n[i]
        if type(item) ~= "table" or item.t then item = (type(item) == "table") and item or { item } end
        local face, size, _, color = SpanStyle(s, {}, v.textScale)
        local bullet = n.bullet or "•"
        if bullet == "1." then bullet = i .. "." end
        if n.bulletImg then
            local r = Web.IMG[n.bulletImg]
            local t = v:GetTex("ARTWORK", 0)
            SetAtlasImg(t, n.bulletImg)
            t:SetPoint("TOPLEFT", v.canvas, "TOPLEFT", (x + indent - r[3] - 5) * v.k, -(yy + floor((size * 1.2 - r[4]) / 2)) * v.k)
            t:SetSize(r[3] * v.k, r[4] * v.k)
        else
            v:Para({ { bullet, color = n.bulletColor }, align = "right" }, s, x, yy, indent - 6)
        end
        local h
        if item.t then h = Layout(v, item, s, x + indent, yy, w - indent, depth) else h = v:Para(item, s, x + indent, yy, w - indent) end
        yy = yy + h + (n.gap or 1)
    end
    return yy - y
end

Layout = function(v, n, st, x, y, w, depth)
    local t = n.t or "p"
    if t == "p" then return v:Para(n, st, x, y, w)
    elseif t == "box" then return (LayoutBox(v, n, st, x, y, w, depth))
    elseif t == "row" then return LayoutRow(v, n, st, x, y, w, depth)
    elseif t == "flow" then return LayoutFlow(v, n, st, x, y, w, depth)
    elseif t == "img" then return LayoutImg(v, n, st, x, y, w)
    elseif t == "model" then return LayoutModel(v, n, st, x, y, w)
    elseif t == "hr" then
        local hw = Width(n.w, w)
        local hx = x + ((n.align == "left") and 0 or floor((w - hw) / 2))
        if n.color then
            Rect(v, "ARTWORK", 0, n.color, hx, y + 1, hw, n.h or 1)
            return (n.h or 1) + 2
        end
        Rect(v, "ARTWORK", 0, "#A0A0A0", hx, y + 1, hw, 1)
        Rect(v, "ARTWORK", 0, "#FFFFFF", hx, y + 2, hw, 1)
        return 4
    elseif t == "space" then return n.h or 10
    elseif t == "list" then return LayoutList(v, n, st, x, y, w, depth)
    elseif t == "input" then local _, h = Input(v, n, st, x, y); return h
    elseif t == "button" then local _, h = Button(v, n, st, x, y); return h
    elseif t == "marquee" then return LayoutMarquee(v, n, st, x, y, w)
    elseif t == "counter" then return LayoutCounter(v, n, st, x, y, w)
    elseif t == "custom" and n.build then
        local ok, h = pcall(n.build, v, x, y, w)
        return ok and (h or 0) or 0
    end
    return 0
end

---------------------------------------------------------------------------------------------------
-- render / actions / animation
---------------------------------------------------------------------------------------------------
function View:LayoutBg()
    local p, k = self.page, self.k
    local c = C(p and p.bg or "#FFFFFF")
    self.bg:SetColorTexture(c[1], c[2], c[3], 1)
    local function Tile(t, file)
        if not file then t:Hide() return end
        t:SetTexture(MEDIA .. file, "REPEAT", "REPEAT")
        local tile = (p.bgTile or 128)
        t:ClearAllPoints()
        t:SetPoint("TOPLEFT", self.frame, "TOPLEFT", 0, 0)
        t:SetSize(self.viewW * k, self.viewH * k)
        t:SetTexCoord(0, self.viewW / tile, 0, self.viewH / tile)
        t:SetAlpha(1)
        t:Show()
    end
    Tile(self.bgTex, p and p.bgTex)
    Tile(self.bgTex2, p and p.bgTex2)
    if p and p.bgTex2 then self.bgTex2:SetAlpha(0) end
end

-- builds the page. opts: { loading = bool, keepScroll = bool, url=, host=, visited = {} }
function View:Render(page, opts)
    opts = opts or {}
    self:Clear()
    self.page = page or {}
    page = self.page
    self.url, self.host = opts.url, opts.host
    self.visited = opts.visited
    self.loading = opts.loading
    self.pending = nil
    self.style = { link = page.link or "#0000FF", vlink = page.vlink or "#800080", linkU = page.linkU or "always",
                   hover = page.hover }
    local st = {
        face = page.face or "times", size = page.size or 16, color = page.color or "#000000",
        link = page.link or "#0000FF", vlink = page.vlink or "#800080", bold = false, talign = page.align,
        linkU = page.linkU or "always", hover = page.hover,
    }
    local w = self.viewW
    local pw = page.width and min(page.width, w) or w
    local px = floor((w - pw) / 2)
    if page.width and page.leftAlign then px = 0 end
    local margin = page.margin or (page.width and 0 or 8)
    local h = LayoutChildren(self, page, st, px + margin, margin, pw - 2 * margin, 0) + 2 * margin
    if page.sparkles and page.sparkles > 0 then
        self.sparkles = {}
        for i = 1, page.sparkles do
            local t = self:GetTex("OVERLAY", 5)
            SetAtlasImg(t, (i % 2 == 0) and "sparklepink" or "sparkle")
            t:SetBlendMode("ADD")
            t:SetAlpha(0)
            self.sparkles[i] = { tex = t, t = random() * 2, life = 0.8 + random() * 1.2 }
        end
        self.sparkleW, self.sparkleH = w, max(h, self.viewH)
    end
    self.contentH = h
    self.canvas:SetSize(w * self.k, max(1, h) * self.k)
    self:LayoutBg()
    self.placed = false
    self:ScrollTo(opts.keepScroll and self.scroll or 0)
    self:Relevel()
    self:CheckAnim()
    if self.focusEdit then
        local e = self.focusEdit
        self.focusEdit = nil
        if not opts.noFocus then pcall(e.SetFocus, e) end
    end
    return h
end

function View:Ctx()
    local v = self
    return {
        view = v, url = v.url, host = v.host,
        Value = function(id) local e = v.inputs[id]; return e and e:GetText() or "" end,
        Go = function(url) if v.onLink then v.onLink(url) end end,
        Reload = function(keep) if v.onReload then v.onReload(keep ~= false) end end,
        Data = function(key) return Web:Data(key) end,
        Popup = function(url, w, h) if v.onPopup then v.onPopup(url, w, h) end end,
    }
end

function View:Action(fn, ...)
    if type(fn) == "string" then
        if self.onLink then self.onLink(fn) end
        return
    end
    if type(fn) ~= "function" then return end
    local ok, err = pcall(fn, self:Ctx(), ...)
    if not ok and ns.ReportError then ns.ReportError(err) end
end

function View:CheckAnim()
    local need = (#self.anims > 0) or self.sparkles or (self.page and self.page.bgTex2) or self.pending
    if need and self.frame:IsShown() then
        if not self.animOn then
            self.animOn = true
            self.frame:SetScript("OnUpdate", function(_, e) self:OnUpdate(e) end)
        end
    else
        self:StopAnim()
    end
end

function View:StopAnim()
    if self.animOn then
        self.animOn = false
        self.frame:SetScript("OnUpdate", nil)
    end
end

function View:OnUpdate(e)
    if e > 0.2 then e = 0.2 end
    local k = self.k
    for _, a in ipairs(self.anims) do
        if a.kind == "marquee" then
            a.x = a.x - a.speed * e
            if a.x < -a.tw then a.x = a.w end
            a.fs:ClearAllPoints()
            a.fs:SetPoint("LEFT", a.frame, "LEFT", floor(a.x) * k, 0)
        elseif a.kind == "blink" then
            a.t = a.t + e
            local on = (a.t % 1.0) < 0.62
            if on ~= a.on then
                a.on = on
                for _, r in ipairs(a.list) do r:SetAlpha(on and 1 or 0) end
            end
        elseif a.kind == "flip" then
            a.t = a.t + e
            local which = (floor(a.t / a.rate) % 2 == 0) and a.a or a.b
            if which ~= a.cur then a.cur = which; SetAtlasImg(a.tex, which) end
        end
    end
    if self.sparkles then
        for _, s in ipairs(self.sparkles) do
            s.t = s.t + e
            if s.t >= s.life then
                s.t = 0
                s.life = 0.7 + random() * 1.3
                local sz = 8 + random() * 14
                s.tex:ClearAllPoints()
                local yy = self.scroll + random() * self.viewH
                s.tex:SetPoint("TOPLEFT", self.canvas, "TOPLEFT", random() * (self.sparkleW - sz) * k, -yy * k)
                s.tex:SetSize(sz * k, sz * k)
            end
            local f = s.t / s.life
            s.tex:SetAlpha(sin(f * 3.14159) * 0.9)
        end
    end
    if self.page and self.page.bgTex2 then
        self.glitT = (self.glitT or 0) + e
        self.bgTex2:SetAlpha(0.5 + 0.5 * sin(self.glitT * 5))
    end
    if self.pending and not self.loading then
        self.pendT = (self.pendT or 0) + e
        if self.pendT > 0.07 then
            self.pendT = 0
            local p = tremove(self.pending, 1)
            if p then p.tex:SetAlpha(p.a) end
            if self.onPicture then self.onPicture(p and p.name, self.pending and #self.pending or 0) end
            if not self.pending[1] then
                self.pending = nil
                if self.onPicture then self.onPicture(nil, 0) end
                self:CheckAnim()
            end
        end
    end
end

-- all pictures at once (Stop / instant)
function View:FlushPending()
    if not self.pending then return end
    for _, p in ipairs(self.pending) do p.tex:SetAlpha(p.a) end
    self.pending = nil
    self:CheckAnim()
end
