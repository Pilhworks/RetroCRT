local ADDON, ns = ...

--[[ RetroCRT - OSD.lua (Agent D)
  * RetroCRT_OSD: a late-90s monitor style on-screen display menu, drawn *under* the scanlines
  * bezel controls in the black side bars: power button + LED, MENU pill, screen-size pill (monitor
    icon; opens a dropdown with every ASPECT choice), molded logo
  * slash commands /crt and /retrocrt
  * key binding globals used by Bindings.xml
  Built only from plain frames, textures and font strings (no Blizzard option templates).
  Contract: tools/SPEC.md. ns.db is nil until the "INIT" message; nothing here touches it earlier.
]]

local OSD = {}
ns.OSD = OSD

local floor, min, max, abs = math.floor, math.min, math.max, math.abs
local format, lower, upper = string.format, string.lower, string.upper
local concat = table.concat

------------------------------------------------------------------------------
-- helpers
------------------------------------------------------------------------------
local function Clamp(v, lo, hi)
	if v < lo then return lo elseif v > hi then return hi end
	return v
end

local function MediaPath(name)
	return (ns.MEDIA or "Interface\\AddOns\\RetroCRT\\Media\\") .. name
end

local function Sound(name)
	if ns.PlaySound then ns.PlaySound(name) end
end

local function Print(msg)
	if ns.Print then
		ns.Print(msg)
	elseif DEFAULT_CHAT_FRAME then
		DEFAULT_CHAT_FRAME:AddMessage("|cff8cff9aRetroCRT:|r " .. msg)
	end
end

local function After(sec, fn)
	if C_Timer and C_Timer.After then C_Timer.After(sec, fn) end
end

-- call ns.Effects:<method>(...) if that module/method exists; returns true when it was called
local function FX(method, ...)
	local fx = ns.Effects
	if type(fx) == "table" and type(fx[method]) == "function" then
		fx[method](fx, ...)
		return true
	end
	return false
end

local function FXBusy()
	local fx = ns.Effects
	if type(fx) == "table" and type(fx.IsBusy) == "function" then
		return fx:IsBusy() and true or false
	end
	return false
end

local function IsOn()   -- picture is enabled *and* the monitor is powered
	return ns.db and ns.db.enabled and ns.power ~= false
end

local function Same(a, b)
	if type(a) == "number" and type(b) == "number" then return abs(a - b) < 1e-4 end
	return a == b
end

------------------------------------------------------------------------------
-- settings metadata helpers
------------------------------------------------------------------------------
local metaByKey
local function MetaFor(key)
	if not metaByKey then
		metaByKey = {}
		for _, m in ipairs(ns.SETTINGS_META or {}) do
			if m.key then metaByKey[lower(m.key)] = m end
		end
	end
	return key and metaByKey[lower(key)]
end

local function PresetLabel(name)
	return (ns.PRESET_LABELS and ns.PRESET_LABELS[name]) or upper(tostring(name))
end

-- name of the preset whose values all match the current settings, or nil ("CUSTOM")
local function CurrentPreset()
	local db, presets = ns.db, ns.PRESETS
	if not db or not presets then return nil end
	for _, name in ipairs(ns.PRESET_ORDER or {}) do
		local p = presets[name]
		if p then
			local match = true
			for k, v in pairs(p) do
				if not Same(db[k], v) then match = false; break end
			end
			if match then return name end
		end
	end
	return nil
end

local function ChoiceIndex(m, v)
	for i, c in ipairs(m.choices or {}) do
		if Same(c, v) or tostring(c) == tostring(v) then return i end
	end
	return nil
end

local function ChoiceLabel(m, v)
	local i = ChoiceIndex(m, v)
	if i then return (m.labels and m.labels[i]) or upper(tostring(m.choices[i])) end
	return upper(tostring(v))
end

-- 0..1 sliders read 0-100 like a real OSD; the small geometry ranges (curvature, overscan)
-- are fractions of the picture height, so they read as a percentage of it.
local function FormatRange(m, v)
	v = tonumber(v) or m.min or 0
	if (m.min or 0) == 0 and m.max == 1 then
		return tostring(floor(v * 100 + 0.5))
	elseif m.max < 1 then
		local pct = v * 100
		local r = floor(pct + 0.5)
		if abs(pct - r) < 0.05 then return format("%d%%", r) end
		return format("%.1f%%", pct)
	end
	return format("%g", v)
end

local function DisplayValue(m, v)
	if m.type == "range" then return FormatRange(m, v)
	elseif m.type == "choice" then return ChoiceLabel(m, v)
	elseif m.type == "toggle" then return v and "ON" or "OFF" end
	return tostring(v)
end

local function RawNumber(v)
	local s = format("%.3f", tonumber(v) or 0)
	s = s:gsub("0+$", "")
	s = s:gsub("%.$", "")
	return s
end

-- one step up/down for a setting row; returns true when something changed
local function StepSetting(m, dir)
	local db = ns.db
	if not db or not m or not m.key then return false end
	local cur, new = db[m.key], nil
	if m.type == "range" then
		local step = m.step or 0.05
		local idx = floor(((tonumber(cur) or m.min) - m.min) / step + 0.5) + dir
		new = Clamp(m.min + idx * step, m.min, m.max)
		new = tonumber(format("%.4f", new))
		if Same(new, cur) then return false end
	elseif m.type == "choice" then
		local n = #(m.choices or {})
		if n == 0 then return false end
		local i = ChoiceIndex(m, cur) or (dir > 0 and 0 or 1)
		new = m.choices[((i - 1 + dir) % n) + 1]
		if new == cur then return false end
	elseif m.type == "toggle" then
		new = not cur
	else
		return false
	end
	ns:Set(m.key, new)
	return true
end

local function StepPreset(dir)
	local order = ns.PRESET_ORDER
	if not order or #order == 0 or not ns.ApplyPreset then return false end
	local cur, i = CurrentPreset(), nil
	for k, name in ipairs(order) do
		if name == cur then i = k end
	end
	if i then i = ((i - 1 + dir) % #order) + 1 else i = (dir > 0) and 1 or #order end
	ns:ApplyPreset(order[i])
	return true
end

------------------------------------------------------------------------------
-- drawing primitives
------------------------------------------------------------------------------
local PIXEL_FONT  = "Fonts\\ARIALN.TTF"
local LOGO_FONT   = "Fonts\\FRIZQT__.TTF"
local PIXEL_FLAGS = "OUTLINE, MONOCHROME"
local badFont = {}

-- SetFont with fallback to STANDARD_TEXT_FONT (modern SetFont returns false on failure)
local function SetFontSafe(fs, path, size, flags)
	flags = flags or ""
	if not badFont[path] then
		local ok, res = pcall(fs.SetFont, fs, path, size, flags)
		if ok and res ~= false then
			if res then return true end
			local cur = fs:GetFont()   -- clients that return nothing: verify it took
			if cur and lower(cur) == lower(path) then return true end
		end
		badFont[path] = true
	end
	local fallback = STANDARD_TEXT_FONT or "Fonts\\FRIZQT__.TTF"
	local ok, res = pcall(fs.SetFont, fs, fallback, size, flags)
	if not ok or res == false then pcall(fs.SetFont, fs, fallback, size, "") end
	return false
end

local function NewText(parent, size, layer, path, flags)
	local fs = parent:CreateFontString(nil, layer or "OVERLAY")
	SetFontSafe(fs, path or PIXEL_FONT, size, flags or PIXEL_FLAGS)
	fs:SetJustifyH("LEFT")
	fs:SetWordWrap(false)
	fs:SetShadowOffset(0, 0)
	return fs
end

local function NewTex(parent, layer, sub)
	local t = parent:CreateTexture(nil, layer or "ARTWORK", nil, sub or 0)
	t:SetColorTexture(1, 1, 1, 1)
	return t
end

local function Paint(t, c, a) t:SetVertexColor(c[1], c[2], c[3], a or c[4] or 1) end
local function Ink(fs, c, a) fs:SetTextColor(c[1], c[2], c[3], a or c[4] or 1) end

-- a crisp "pixel font" triangle built from columns (heights 1,3,5,7 x colW); dir -1 = left, +1 = right
local function PixelArrow(owner, dir, colW, n)
	colW, n = colW or 1.3, n or 4
	local cols, w = {}, colW * n
	for i = 1, n do
		local k = (dir < 0) and i or (n - i + 1)
		local t = owner:CreateTexture(nil, "OVERLAY")
		t:SetColorTexture(1, 1, 1, 1)
		t:SetSize(colW, (2 * k - 1) * colW)
		t:SetPoint("LEFT", owner, "CENTER", -w / 2 + (i - 1) * colW, 0)
		cols[i] = t
	end
	return cols
end

-- four edge textures forming a rectangle outline
local function Outline(parent, inset, thick, c, a, layer, sub)
	local edges = {}
	for i = 1, 4 do
		local t = NewTex(parent, layer or "BORDER", sub or 0)
		Paint(t, c, a)
		edges[i] = t
	end
	local top, bot, lft, rgt = edges[1], edges[2], edges[3], edges[4]
	top:SetPoint("TOPLEFT", inset, -inset);    top:SetPoint("TOPRIGHT", -inset, -inset);    top:SetHeight(thick)
	bot:SetPoint("BOTTOMLEFT", inset, inset);  bot:SetPoint("BOTTOMRIGHT", -inset, inset);  bot:SetHeight(thick)
	lft:SetPoint("TOPLEFT", inset, -inset);    lft:SetPoint("BOTTOMLEFT", inset, inset);    lft:SetWidth(thick)
	rgt:SetPoint("TOPRIGHT", -inset, -inset);  rgt:SetPoint("BOTTOMRIGHT", -inset, inset);  rgt:SetWidth(thick)
	return edges
end

------------------------------------------------------------------------------
-- OSD menu
------------------------------------------------------------------------------
local COL = {
	bg      = { 0.015, 0.03, 0.10, 0.88 },
	border  = { 0.55, 0.88, 1.00, 1 },
	border2 = { 0.18, 0.40, 0.66, 0.85 },
	header  = { 0.07, 0.22, 0.60, 0.95 },
	text    = { 0.88, 0.94, 1.00 },
	white   = { 1.00, 1.00, 1.00 },
	cyan    = { 0.35, 0.90, 1.00 },
	yellow  = { 1.00, 0.86, 0.22 },
	orange  = { 1.00, 0.62, 0.20 },
	dim     = { 0.36, 0.54, 0.72 },
	empty   = { 0.10, 0.19, 0.32 },
	navy    = { 0.02, 0.05, 0.16 },
	off     = { 0.50, 0.56, 0.66 },
	sel     = { 0.35, 0.90, 1.00, 0.95 },
}

local PANEL_W, PAD = 340, 10
local INNER_W = PANEL_W - PAD * 2
local HEADER_H, ROW_H, GROUP_H, ACTION_H, FOOTER_H = 22, 15, 15, 17, 12
local FS_ROW, FS_HEAD, FS_SMALL = 10, 12, 8
local LABEL_X, ARROW_W, LARROW_X = 10, 12, 140
local BLOCKS, BLOCK_W, BLOCK_GAP, BLOCK_H = 20, 4, 1, 7
local BAR_X    = LARROW_X + ARROW_W + 3
local BAR_W    = BLOCKS * (BLOCK_W + BLOCK_GAP) - BLOCK_GAP
local RARROW_X = BAR_X + BAR_W + 3
local VALUE_R  = INNER_W - 6
local LEVEL    = 8800   -- under ns.screen (9100) on purpose: the OSD is "drawn on the tube"

local panel, panelH
local rows, actions = {}, {}
local selected
local footer

local RefreshRow   -- forward

local function Select(row)
	if selected == row then return end
	local old = selected
	selected = row
	if old then RefreshRow(old) end
	if row then RefreshRow(row) end
end

local function StepRow(row, dir)
	if not row or not ns.db then return end
	local changed
	if row.kind == "preset" then
		changed = StepPreset(dir)
	else
		changed = StepSetting(row.meta, dir)
	end
	if changed then
		Sound("blip")
		OSD:Refresh()
	end
end

RefreshRow = function(row)
	local db = ns.db
	if not db or not row.kind or row.kind == "group" then return end
	local sel = (row == selected)
	if sel then row.bg:Show() else row.bg:Hide() end
	Ink(row.label, sel and COL.navy or COL.text)
	local arrowCol = sel and COL.navy or COL.cyan
	for _, t in ipairs(row.left.cols) do Paint(t, arrowCol) end
	for _, t in ipairs(row.right.cols) do Paint(t, arrowCol) end

	local m = row.meta
	if row.kind == "preset" then
		local p = CurrentPreset()
		row.choice:SetText(p and PresetLabel(p) or "CUSTOM")
		Ink(row.choice, sel and COL.navy or (p and COL.yellow or COL.orange))
	elseif row.kind == "range" then
		local v = tonumber(db[m.key]) or m.min
		local span = (m.max - m.min)
		local frac = span > 0 and Clamp((v - m.min) / span, 0, 1) or 0
		local n = floor(frac * BLOCKS + 0.5)
		if n == 0 and v > m.min then n = 1 end
		for i, b in ipairs(row.blocks) do
			if i <= n then
				Paint(b, sel and COL.navy or COL.cyan)
			else
				Paint(b, sel and COL.navy or COL.empty, sel and 0.25 or 1)
			end
		end
		row.value:SetText(FormatRange(m, v))
		Ink(row.value, sel and COL.navy or COL.cyan)
	elseif row.kind == "choice" then
		row.choice:SetText(ChoiceLabel(m, db[m.key]))
		Ink(row.choice, sel and COL.navy or COL.cyan)
	elseif row.kind == "toggle" then
		local on = db[m.key] and true or false
		row.choice:SetText(on and "ON" or "OFF")
		Ink(row.choice, sel and COL.navy or (on and COL.cyan or COL.off))
	end
end

local function MakeArrowButton(row, dir, x)
	local b = CreateFrame("Button", nil, row)
	b:SetFrameLevel(LEVEL + 2)
	b:SetSize(ARROW_W, ROW_H)
	b:SetPoint("LEFT", row, "LEFT", x, 0)
	b:EnableMouse(true)
	b:EnableMouseWheel(true)
	b:RegisterForClicks("LeftButtonUp", "RightButtonUp")
	b.cols = PixelArrow(b, dir)
	b:SetScript("OnClick", function() StepRow(row, dir) end)
	b:SetScript("OnMouseWheel", function(_, delta) StepRow(row, delta > 0 and 1 or -1) end)
	b:SetScript("OnEnter", function() Select(row) end)
	return b
end

-- kind: "preset" | "range" | "choice" | "toggle"
local function MakeRow(kind, meta, label, y)
	local row = CreateFrame("Button", nil, panel)
	row:SetFrameLevel(LEVEL + 1)
	row:SetSize(INNER_W, ROW_H)
	row:SetPoint("TOPLEFT", panel, "TOPLEFT", PAD, y)
	row:EnableMouse(true)
	row:EnableMouseWheel(true)
	row:RegisterForClicks("LeftButtonUp", "RightButtonUp")
	row.kind, row.meta = kind, meta

	row.bg = NewTex(row, "BACKGROUND", 1)
	row.bg:SetAllPoints(row)
	Paint(row.bg, COL.sel)
	row.bg:Hide()

	row.label = NewText(row, FS_ROW)
	row.label:SetPoint("LEFT", row, "LEFT", LABEL_X, 0)
	row.label:SetText(label)

	row.left = MakeArrowButton(row, -1, LARROW_X)
	row.right = MakeArrowButton(row, 1, RARROW_X)

	if kind == "range" then
		row.blocks = {}
		for i = 1, BLOCKS do
			local b = NewTex(row, "ARTWORK", 0)
			b:SetSize(BLOCK_W, BLOCK_H)
			b:SetPoint("LEFT", row, "LEFT", BAR_X + (i - 1) * (BLOCK_W + BLOCK_GAP), 0)
			row.blocks[i] = b
		end
		row.value = NewText(row, FS_ROW)
		row.value:SetJustifyH("RIGHT")
		row.value:SetPoint("RIGHT", row, "LEFT", VALUE_R, 0)
	else
		row.choice = NewText(row, FS_ROW)
		row.choice:SetJustifyH("CENTER")
		row.choice:SetPoint("CENTER", row, "LEFT", BAR_X + BAR_W / 2, 0)
	end

	row:SetScript("OnClick", function(self, button) StepRow(self, button == "RightButton" and -1 or 1) end)
	row:SetScript("OnMouseWheel", function(self, delta) StepRow(self, delta > 0 and 1 or -1) end)
	row:SetScript("OnEnter", function(self) Select(self) end)
	rows[#rows + 1] = row
	return row
end

local function MakeGroup(text, y)
	local g = CreateFrame("Frame", nil, panel)
	g:SetFrameLevel(LEVEL + 1)
	g:SetSize(INNER_W, GROUP_H)
	g:SetPoint("TOPLEFT", panel, "TOPLEFT", PAD, y)
	g.kind = "group"
	local fs = NewText(g, FS_ROW)
	fs:SetPoint("LEFT", g, "LEFT", 2, -1)
	fs:SetText(text)
	Ink(fs, COL.yellow)
	local line = NewTex(g, "ARTWORK", 0)
	line:SetHeight(1)
	line:SetPoint("LEFT", fs, "RIGHT", 6, 0)
	line:SetPoint("RIGHT", g, "RIGHT", -2, -1)
	Paint(line, COL.dim, 0.6)
	return g
end

local function PaintAction(b)
	local hot = b.hover
	Paint(b.fill, hot and COL.sel or COL.navy, hot and 0.95 or 0.9)
	if b.confirm then
		Ink(b.text, hot and COL.navy or COL.yellow)
	else
		Ink(b.text, hot and COL.navy or COL.white)
	end
end

local resetToken = 0
local function MakeAction(i, w, text, onClick)
	local b = CreateFrame("Button", nil, panel)
	b:SetFrameLevel(LEVEL + 1)
	b:SetSize(w, ACTION_H)
	b:EnableMouse(true)
	b:RegisterForClicks("LeftButtonUp")
	b.edge = NewTex(b, "BACKGROUND", 0)
	b.edge:SetAllPoints(b)
	Paint(b.edge, COL.border2, 1)
	b.fill = NewTex(b, "BACKGROUND", 1)
	b.fill:SetPoint("TOPLEFT", 1, -1)
	b.fill:SetPoint("BOTTOMRIGHT", -1, 1)
	b.text = NewText(b, FS_ROW)
	b.text:SetJustifyH("CENTER")
	b.text:SetPoint("CENTER", b, "CENTER", 0, 0)
	b.text:SetText(text)
	b.label = text
	b:SetScript("OnEnter", function(self) Select(nil); self.hover = true; PaintAction(self) end)
	b:SetScript("OnLeave", function(self) self.hover = false; PaintAction(self) end)
	b:SetScript("OnClick", function(self)
		Sound("click")
		onClick(self)
	end)
	PaintAction(b)
	actions[i] = b
	return b
end

local function ResetActionState()
	resetToken = resetToken + 1
	for _, b in ipairs(actions) do
		if b.confirm then
			b.confirm = nil
			b.text:SetText(b.label)
		end
		b.hover = false
		PaintAction(b)
	end
end

local function LayoutFooter()
	if not footer then return end
	local w1 = footer.a:GetStringWidth() or 0
	local w2 = footer.b:GetStringWidth() or 0
	local total = w1 + 3 + footer.box:GetWidth() + 3 + w2
	footer.a:ClearAllPoints()
	footer.a:SetPoint("LEFT", footer, "CENTER", -total / 2, 0)
end

local function BuildPanel()
	if panel then return panel end
	if not ns.root or not ns.db then return nil end

	panel = CreateFrame("Frame", "RetroCRT_OSD", ns.root)
	panel:Hide()
	panel:SetFrameStrata("TOOLTIP")
	panel:SetFrameLevel(LEVEL)
	panel:SetWidth(PANEL_W)
	panel:EnableMouse(true)        -- clicks on the panel must not fall through to the world
	panel:EnableMouseWheel(true)

	local bg = NewTex(panel, "BACKGROUND", 0)
	bg:SetAllPoints(panel)
	Paint(bg, COL.bg)
	Outline(panel, 0, 1, COL.border, 1, "BORDER", 0)
	Outline(panel, 3, 1, COL.border2, 0.55, "BORDER", 0)

	-- header bar: "RetroCRT  > MENU"
	local head = NewTex(panel, "BORDER", 1)
	head:SetPoint("TOPLEFT", 1, -1)
	head:SetPoint("TOPRIGHT", -1, -1)
	head:SetHeight(HEADER_H)
	Paint(head, COL.header)
	local headLine = NewTex(panel, "BORDER", 2)
	headLine:SetPoint("TOPLEFT", head, "BOTTOMLEFT", 0, 0)
	headLine:SetPoint("TOPRIGHT", head, "BOTTOMRIGHT", 0, 0)
	headLine:SetHeight(1)
	Paint(headLine, COL.border)

	local title = NewText(panel, FS_HEAD)
	title:SetPoint("LEFT", head, "LEFT", 9, 0)
	title:SetText("RetroCRT")
	Ink(title, COL.white)
	local tri = CreateFrame("Frame", nil, panel)
	tri:SetFrameLevel(LEVEL + 1)
	tri:SetSize(6, 10)
	tri:SetPoint("LEFT", title, "RIGHT", 7, 0)
	for _, t in ipairs(PixelArrow(tri, 1, 1.4)) do Paint(t, COL.yellow) end
	local menu = NewText(panel, FS_HEAD)
	menu:SetPoint("LEFT", tri, "RIGHT", 5, 0)
	menu:SetText("MENU")
	Ink(menu, COL.yellow)
	local ver = NewText(panel, FS_SMALL)
	ver:SetPoint("RIGHT", head, "RIGHT", -9, 0)
	ver:SetText("v" .. tostring(ns.VERSION or "1.0.0"))
	Ink(ver, COL.cyan, 0.8)

	-- rows
	local y = -(1 + HEADER_H + 1 + 6)
	MakeRow("preset", nil, "PRESET", y)
	y = y - ROW_H - 4
	local sep = NewTex(panel, "BORDER", 2)
	sep:SetHeight(1)
	sep:SetPoint("TOPLEFT", panel, "TOPLEFT", PAD, y)
	sep:SetPoint("TOPRIGHT", panel, "TOPRIGHT", -PAD, y)
	Paint(sep, COL.dim, 0.5)
	y = y - 4

	local first = true
	for _, m in ipairs(ns.SETTINGS_META or {}) do
		if m.group then
			if not first then y = y - 3 end
			MakeGroup(m.group, y)
			y = y - GROUP_H
		elseif m.key and (m.type == "range" or m.type == "choice" or m.type == "toggle") then
			MakeRow(m.type, m, m.label or upper(m.key), y)
			y = y - ROW_H
		end
		first = false
	end

	-- action row: DEGAUSS · POWER OFF · RESET · EXIT
	y = y - 7
	local gap = 4
	local aw = (INNER_W - gap * 3) / 4
	local defs = {
		{ "DEGAUSS", function()
			if IsOn() and not FXBusy() then FX("Degauss") end
		end },
		{ "POWER OFF", function()
			OSD:Hide()
			if ns.SetPower then ns:SetPower(false) end
		end },
		{ "RESET", function(b)
			if not b.confirm then
				b.confirm = true
				b.text:SetText("SURE?")
				PaintAction(b)
				resetToken = resetToken + 1
				local token = resetToken
				After(3, function()
					if token == resetToken and b.confirm then
						b.confirm = nil
						b.text:SetText(b.label)
						PaintAction(b)
					end
				end)
				return
			end
			b.confirm = nil
			b.text:SetText(b.label)
			PaintAction(b)
			if ns.ResetDefaults then ns:ResetDefaults() end
			Print("settings reset to defaults.")
			OSD:Refresh()
		end },
		{ "EXIT", function() OSD:Hide() end },
	}
	for i, d in ipairs(defs) do
		local b = MakeAction(i, aw, d[1], d[2])
		b:SetPoint("TOPLEFT", panel, "TOPLEFT", PAD + (i - 1) * (aw + gap), y)
	end
	y = y - ACTION_H - 6

	-- footer hint: "WHEEL / <> ADJUST · R-CLICK BACK · ESC CLOSE"
	footer = CreateFrame("Frame", nil, panel)
	footer:SetFrameLevel(LEVEL + 1)
	footer:SetSize(INNER_W, FOOTER_H)
	footer:SetPoint("TOPLEFT", panel, "TOPLEFT", PAD, y)
	footer.a = NewText(footer, FS_SMALL)
	footer.a:SetText("WHEEL /")
	footer.box = CreateFrame("Frame", nil, footer)
	footer.box:SetSize(13, FOOTER_H)
	footer.box:SetPoint("LEFT", footer.a, "RIGHT", 3, 0)
	local al = CreateFrame("Frame", nil, footer.box)
	al:SetSize(5, 8)
	al:SetPoint("LEFT", footer.box, "LEFT", 0, 0)
	local ar = CreateFrame("Frame", nil, footer.box)
	ar:SetSize(5, 8)
	ar:SetPoint("RIGHT", footer.box, "RIGHT", 0, 0)
	for _, t in ipairs(PixelArrow(al, -1, 1.1)) do Paint(t, COL.dim) end
	for _, t in ipairs(PixelArrow(ar, 1, 1.1)) do Paint(t, COL.dim) end
	footer.b = NewText(footer, FS_SMALL)
	footer.b:SetPoint("LEFT", footer.box, "RIGHT", 3, 0)
	footer.b:SetText("ADJUST  \194\183  R-CLICK BACK  \194\183  ESC CLOSE")
	Ink(footer.a, COL.dim)
	Ink(footer.b, COL.dim)
	y = y - FOOTER_H - 6

	panelH = -y
	panel:SetHeight(panelH)

	panel:SetScript("OnMouseWheel", function(_, delta)
		if selected then StepRow(selected, delta > 0 and 1 or -1) end
	end)
	panel:SetScript("OnHide", function()
		ResetActionState()
	end)

	if type(UISpecialFrames) == "table" then
		table.insert(UISpecialFrames, "RetroCRT_OSD")
	end

	OSD.rows, OSD.actions = rows, actions   -- exposed for debugging / tests
	return panel
end

-- scale the panel so it never exceeds ~90% of the picture, and center it on the picture
function OSD:Fit()
	if not panel then return end
	local L = ns.layout
	local availH = ((L and L.h) or 768) * 0.90
	local availW = ((L and L.w) or 1024) * 0.96
	local s = min(1, availH / panelH, availW / PANEL_W)
	panel:SetScale(max(s, 0.25))
	panel:ClearAllPoints()
	panel:SetPoint("CENTER", ns.screen or ns.root, "CENTER", 0, 0)
end

function OSD:Refresh()
	if not panel or not panel:IsShown() or not ns.db then return end
	for _, row in ipairs(rows) do RefreshRow(row) end
end

function OSD:IsShown()
	return panel and panel:IsShown() or false
end

-- quiet: no chat explanation when it can't open (bezel button / key binding)
function OSD:Show(quiet)
	if not ns.db then
		if not quiet then Print("still loading - try again in a moment.") end
		return
	end
	if not ns.db.enabled then
		if not quiet then Print("RetroCRT is disabled. Type |cffffff00/crt on|r to switch it back on.") end
		return
	end
	if ns.power == false then
		if not quiet then Print("the monitor is powered off. Press the power button or type |cffffff00/crt power|r.") end
		return
	end
	if not BuildPanel() then return end
	self:Fit()
	if not selected then selected = rows[1] end
	if not panel:IsShown() then
		panel:Show()
		Sound("blip")
	end
	LayoutFooter()
	self:Refresh()
end

function OSD:Hide()
	if panel and panel:IsShown() then panel:Hide() end
end

function OSD:Toggle(quiet)
	if self:IsShown() then
		self:Hide()
		Sound("blip")
	else
		self:Show(quiet)
	end
end

------------------------------------------------------------------------------
-- bezel controls (children of the black side bars)
------------------------------------------------------------------------------
local Bezel = {}
OSD.bezel = Bezel   -- exposed for debugging / tests

local function RightBarWidth()
	local L = ns.layout
	if L and L.physW and L.rightPx and L.px then return (L.physW - L.rightPx) * L.px end
	local bar = ns.bars and ns.bars.right
	return bar and bar:GetWidth() or 0
end

local function LeftBarWidth()
	local L = ns.layout
	if L and L.barW then return L.barW end
	if L and L.leftPx and L.px then return L.leftPx * L.px end
	local bar = ns.bars and ns.bars.left
	return bar and bar:GetWidth() or 0
end

local tipLevel
local function ShowTip(owner, title, line)
	local tt = GameTooltip
	if not tt then return end
	tt:SetOwner(owner, "ANCHOR_LEFT")
	tt:SetText(title, 1, 1, 1)
	if line then tt:AddLine(line, 0.75, 0.75, 0.75, true) end
	if owner.binding and GetBindingKey then
		local key = GetBindingKey(owner.binding)
		if key then tt:AddLine("Key: " .. key, 0.55, 0.85, 1) end
	end
	-- the side bars are opaque at level 9800 in the TOOLTIP strata: lift the tooltip above them
	if not tipLevel then tipLevel = tt:GetFrameLevel() end
	tt:SetFrameLevel(9950)
	tt:Show()
end

local function HideTip(owner)
	local tt = GameTooltip
	if not tt then return end
	if not tt.IsOwned or tt:IsOwned(owner) then tt:Hide() end
	if tipLevel then
		tt:SetFrameLevel(tipLevel)
		tipLevel = nil
	end
end

local function SetPressed(b, down)
	if b.isDown == down then return end
	b.isDown = down
	local d = down and (b.depth or 1) or 0
	b.face:ClearAllPoints()
	b.face:SetPoint("TOPLEFT", b, "TOPLEFT", d * 0.5, -d)
	b.face:SetPoint("BOTTOMRIGHT", b, "BOTTOMRIGHT", d * 0.5, -d)
	local c = down and 0.6 or 1
	b.face:SetVertexColor(c, c, c, 1)
	if b.text then
		local l = down and 0.42 or 0.70
		b.text:SetTextColor(l, l, l, 1)
	end
end

local function MakeBezelButton(parent, file, tipTitle, tipText, onClick)
	local b = CreateFrame("Button", nil, parent)
	b:EnableMouse(true)
	b:RegisterForClicks("LeftButtonUp")
	b.face = b:CreateTexture(nil, "ARTWORK")
	b.face:SetTexture(MediaPath(file))
	b.hl = b:CreateTexture(nil, "HIGHLIGHT")
	b.hl:SetTexture(MediaPath(file))
	b.hl:SetAllPoints(b.face)
	b.hl:SetBlendMode("ADD")
	b.hl:SetAlpha(0.22)
	SetPressed(b, false)
	b:SetScript("OnMouseDown", function(self, button)
		if button == "LeftButton" then SetPressed(self, true) end
	end)
	b:SetScript("OnMouseUp", function(self) SetPressed(self, false) end)
	b:SetScript("OnHide", function(self) SetPressed(self, false); HideTip(self) end)
	b:SetScript("OnEnter", function(self)
		local text = type(tipText) == "function" and tipText() or tipText
		ShowTip(self, tipTitle, text)
	end)
	b:SetScript("OnLeave", function(self) SetPressed(self, false); HideTip(self) end)
	b:SetScript("OnClick", function(self, button) onClick(self, button) end)
	return b
end

local function TogglePower()
	if not ns.db then return end
	if not ns.db.enabled then
		Print("RetroCRT is disabled. Type |cffffff00/crt on|r first.")
		return
	end
	Sound("click")
	if ns.SetPower then ns:SetPower(not (ns.power ~= false)) end
end

function Bezel:Build()
	if self.built then return true end
	local right = ns.bars and ns.bars.right
	if not right then return false end
	self.built = true

	self.power = MakeBezelButton(right, "btn_power", "Power",
		function() return (ns.power ~= false) and "Switch the monitor off." or "Switch the monitor on." end,
		function() TogglePower() end)
	self.power.binding = "RETROCRT_POWER"

	self.menu = MakeBezelButton(right, "btn_small", "Menu", "Open the on-screen display (/crt).",
		function()
			Sound("click")
			OSD:Toggle(true)
		end)
	self.menu.binding = "RETROCRT_MENU"

	-- screen size: monitor icon, toggles the dropdown with every ASPECT choice
	self.size = MakeBezelButton(right, "btn_monitor", "Screen size",
		function()
			local m = MetaFor("aspect")
			local now = (m and ns.db) and ChoiceLabel(m, ns.db.aspect) or "?"
			return "Pick the picture size. Now: " .. now
		end,
		function(b)
			Sound("click")
			HideTip(b)
			Bezel:ToggleSizes()
		end)

	local mt = self.menu:CreateFontString(nil, "OVERLAY")
	SetFontSafe(mt, PIXEL_FONT, 6, "MONOCHROME")
	mt:SetPoint("CENTER", self.menu.face, "CENTER", 0, 0)
	mt:SetJustifyH("CENTER")
	mt:SetWordWrap(false)
	mt:SetShadowOffset(0, 0)
	mt:SetTextColor(0.70, 0.70, 0.70, 1)
	mt:SetText("MENU")
	self.menu.text = mt

	-- power LED (no mouse): green when on, slow amber pulse when off
	local led = CreateFrame("Frame", nil, right)
	led.tex = led:CreateTexture(nil, "ARTWORK")
	led.tex:SetTexture(MediaPath("dot"))
	led.tex:SetAllPoints(led)
	led.tex:SetBlendMode("ADD")
	-- its light on the glossy glass around it
	led.halo = led:CreateTexture(nil, "BORDER")
	led.halo:SetTexture(MediaPath("dot"))
	led.halo:SetPoint("CENTER", led, "CENTER", 0, 0)
	led.halo:SetBlendMode("ADD")
	led.halo:SetAlpha(0.30)
	local ag = led:CreateAnimationGroup()
	ag:SetLooping("BOUNCE")
	local a = ag:CreateAnimation("Alpha")
	a:SetFromAlpha(1)
	a:SetToAlpha(0.2)
	a:SetDuration(1.2)
	a:SetSmoothing("IN_OUT")
	led.pulse = ag
	self.led = led

	-- molded model label on the left bar
	local left = ns.bars.left
	if left then
		local logo = CreateFrame("Frame", nil, left)
		logo:SetAllPoints(left)
		logo.name = logo:CreateFontString(nil, "OVERLAY")
		logo.sub = logo:CreateFontString(nil, "OVERLAY")
		for _, fs in ipairs({ logo.name, logo.sub }) do
			SetFontSafe(fs, LOGO_FONT, 10, "")
			fs:SetJustifyH("CENTER")
			fs:SetWordWrap(false)
		end
		logo.name:SetText("RetroCRT")
		logo.sub:SetText("PHOSPHOR 17\"")
		self.logo = logo
	end
	return true
end

function Bezel:UpdateLED()
	local led = self.led
	if not led then return end
	-- green = on; slow amber pulse = off or in power saving (ns.standby, PowerSave.lua)
	if ns.power ~= false and not ns.standby then
		led.pulse:Stop()
		led.tex:SetVertexColor(0.25, 1, 0.35, 1)
		led.halo:SetVertexColor(0.25, 1, 0.35, 1)
	else
		led.tex:SetVertexColor(1, 0.6, 0.1, 1)
		led.halo:SetVertexColor(1, 0.6, 0.1, 1)
		if not led:IsShown() then
			led.pulse:Stop()
		elseif not led.pulse:IsPlaying() then
			led.pulse:Play()
		end
	end
end

------------------------------------------------------------------------------
-- screen-size dropdown: a small black plastic flap that opens upward from the size button,
-- one row per ASPECT choice; the current one is printed green with a lit LED dot
------------------------------------------------------------------------------
local SIZE_LEVEL = 9860   -- above the bezel controls (9851-9854), under the lifted tooltip (9950)
local SIZE_TXT = { 0.70, 0.70, 0.70 }
local SIZE_HOT = { 0.95, 0.95, 0.95 }
local SIZE_CUR = { 0.45, 1.00, 0.55 }

function Bezel:RefreshSizes()
	local drop = self.drop
	if not drop or not drop:IsShown() then return end
	local cur = ns.db and ns.db.aspect
	for _, it in ipairs(drop.items) do
		local on = tostring(it.value) == tostring(cur)
		it.dot:SetShown(on)
		local c = on and SIZE_CUR or (it.hot and SIZE_HOT or SIZE_TXT)
		it.text:SetTextColor(c[1], c[2], c[3], 1)
	end
end

function Bezel:BuildSizes()
	if self.drop then return self.drop end
	local m = MetaFor("aspect")
	if not m or not self.size then return nil end
	local drop = CreateFrame("Frame", "RetroCRT_SizeMenu", self.size:GetParent())
	drop:Hide()
	drop:SetFrameStrata("TOOLTIP")
	drop:SetFrameLevel(SIZE_LEVEL)
	drop:EnableMouse(true)          -- clicks between the rows must not reach the world

	local bg = NewTex(drop, "BACKGROUND", 0)
	bg:SetAllPoints(drop)
	bg:SetVertexColor(0.075, 0.075, 0.08, 0.97)
	-- molded edge: light catches the top / left lip, bottom / right fall into shadow
	drop.edges = {}
	for i, l in ipairs({ 0.27, 0.20, 0.02, 0.03 }) do   -- top, left, bottom, right
		local t = NewTex(drop, "BORDER", 0)
		t:SetVertexColor(l, l, l * 1.03, 1)
		drop.edges[i] = t
	end

	drop.items = {}
	for i, value in ipairs(m.choices) do
		local it = CreateFrame("Button", nil, drop)
		it:SetFrameLevel(SIZE_LEVEL + 1)
		it:RegisterForClicks("LeftButtonUp")
		it.value = value
		it.hl = NewTex(it, "HIGHLIGHT", 0)
		it.hl:SetAllPoints(it)
		it.hl:SetVertexColor(1, 1, 1, 0.07)
		it.dot = it:CreateTexture(nil, "ARTWORK")
		it.dot:SetTexture(MediaPath("dot"))
		it.dot:SetBlendMode("ADD")
		it.dot:SetVertexColor(0.25, 1, 0.35, 1)
		it.text = it:CreateFontString(nil, "OVERLAY")
		it.text:SetPoint("CENTER", it, "CENTER", 0, 0)
		it.text:SetJustifyH("CENTER")
		it.text:SetWordWrap(false)
		it.text:SetShadowOffset(0, 0)
		SetFontSafe(it.text, PIXEL_FONT, 8, "MONOCHROME")
		it.text:SetText((m.labels and m.labels[i]) or upper(tostring(value)))
		it:SetScript("OnEnter", function(b) b.hot = true; Bezel:RefreshSizes() end)
		it:SetScript("OnLeave", function(b) b.hot = false; Bezel:RefreshSizes() end)
		it:SetScript("OnClick", function(b)
			Sound("click")
			drop:Hide()
			if ns.db and tostring(ns.db.aspect) ~= tostring(b.value) and ns.Set then
				ns:Set("aspect", b.value)
			end
		end)
		drop.items[i] = it
	end

	-- a click anywhere else closes it (GLOBAL_MOUSE_DOWN only while open; older clients lack it)
	local watch = CreateFrame("Frame")
	watch:SetScript("OnEvent", function()
		if not drop:IsMouseOver() and not (self.size and self.size:IsMouseOver()) then drop:Hide() end
	end)
	drop:SetScript("OnShow", function()
		pcall(watch.RegisterEvent, watch, "GLOBAL_MOUSE_DOWN")
		Bezel:RefreshSizes()
	end)
	drop:SetScript("OnHide", function()
		pcall(watch.UnregisterEvent, watch, "GLOBAL_MOUSE_DOWN")
		for _, it in ipairs(drop.items) do it.hot = false end
	end)
	if type(UISpecialFrames) == "table" then
		table.insert(UISpecialFrames, "RetroCRT_SizeMenu")   -- ESC closes it
	end

	self.drop = drop
	self:LayoutSizes()
	return drop
end

-- sized from the pill buttons (Bezel:Layout stores sizeDims): a little wider than the pill,
-- rows a bit shorter than it, never wider than the room in the bar
function Bezel:LayoutSizes()
	local drop, d = self.drop, self.sizeDims
	if not drop or not d then return end
	local n = #drop.items
	local rowH = d.sh * 0.80
	local pad = max(d.px * 2, d.sh * 0.16)
	local w = min(d.sw * 1.15, max(d.room - 4, d.sw))
	local edge = max(d.px, 0.5)
	drop:SetSize(w, n * rowH + pad * 2)
	drop:ClearAllPoints()
	drop:SetPoint("BOTTOM", self.size, "TOP", 0, d.gap * 0.8)
	local top, lft, bot, rgt = drop.edges[1], drop.edges[2], drop.edges[3], drop.edges[4]
	top:ClearAllPoints(); top:SetPoint("TOPLEFT"); top:SetPoint("TOPRIGHT"); top:SetHeight(edge)
	bot:ClearAllPoints(); bot:SetPoint("BOTTOMLEFT"); bot:SetPoint("BOTTOMRIGHT"); bot:SetHeight(edge)
	lft:ClearAllPoints(); lft:SetPoint("TOPLEFT"); lft:SetPoint("BOTTOMLEFT"); lft:SetWidth(edge)
	rgt:ClearAllPoints(); rgt:SetPoint("TOPRIGHT"); rgt:SetPoint("BOTTOMRIGHT"); rgt:SetWidth(edge)
	local fsz = Clamp(rowH * 0.55, 6, 9)
	local dot = rowH * 0.62
	for i, it in ipairs(drop.items) do
		it:ClearAllPoints()
		it:SetPoint("TOPLEFT", drop, "TOPLEFT", edge, -(pad + (i - 1) * rowH))
		it:SetPoint("TOPRIGHT", drop, "TOPRIGHT", -edge, -(pad + (i - 1) * rowH))
		it:SetHeight(rowH)
		it.dot:SetSize(dot, dot)
		it.dot:ClearAllPoints()
		it.dot:SetPoint("CENTER", it, "LEFT", pad + dot * 0.5, 0)
		if it.fontSize ~= fsz then
			it.fontSize = fsz
			SetFontSafe(it.text, PIXEL_FONT, fsz, "MONOCHROME")
		end
	end
end

function Bezel:HideSizes()
	if self.drop then self.drop:Hide() end
end

function Bezel:ToggleSizes()
	if self.drop and self.drop:IsShown() then
		self.drop:Hide()
		return
	end
	if not IsOn() or not (self.size and self.size:IsShown()) then return end
	local drop = self:BuildSizes()
	if not drop then return end
	self:LayoutSizes()
	drop:Show()
end

function Bezel:Layout()
	if not self.built then return end
	local db, L = ns.db, ns.layout
	local right = ns.bars.right
	local on = db and db.enabled and db.bezel
	local px = (L and L.px) or 0.6
	local base = Clamp(((L and L.screenH) or 768) * 0.06, 20, 60)
	local w = RightBarWidth()
	local controls = { self.power, self.led, self.menu, self.size }
	-- monitor case (Monitor.lua): centre the controls in the room right of the case and the logo in
	-- the room left of it (the bars also cover the case sides)
	local dx, ldx, lw = 0, 0, LeftBarWidth()
	local m = L and L.mon
	if m and L.physW and L.rightPx and L.leftPx then
		w = (L.physW - m.caseR) * px
		dx = (m.caseR - L.rightPx) * 0.5 * px
		lw = m.caseL * px
		ldx = (m.caseL - L.leftPx) * 0.5 * px
	end

	if on and w >= 28 then
		local pw  = Clamp(w * 0.30, 14, 26)
		local led = Clamp(pw * 0.55, 8, 14)
		local sw  = Clamp(w * 0.42, 22, 40)
		local sh  = sw * 0.5
		local gap = Clamp(pw * 0.35, 4, 9)
		local fsz = Clamp(sh * 0.42, 5, 8)

		self.power:SetSize(pw, pw)
		self.power.depth = max(px, 0.75)
		self.power:ClearAllPoints()
		self.power:SetPoint("BOTTOM", right, "BOTTOM", dx, base)
		local y = base + pw + gap

		self.led:SetSize(led, led)
		self.led.halo:SetSize(led * 5, led * 5)
		self.led:ClearAllPoints()
		self.led:SetPoint("BOTTOM", right, "BOTTOM", dx, y - led * 0.25)
		y = y + led * 0.5 + gap

		for _, b in ipairs({ self.menu, self.size }) do
			b:SetSize(sw, sh)
			b.depth = max(px, 0.6)
			b:ClearAllPoints()
			b:SetPoint("BOTTOM", right, "BOTTOM", dx, y)
			if b.text and b.fontSize ~= fsz then
				b.fontSize = fsz
				SetFontSafe(b.text, PIXEL_FONT, fsz, "MONOCHROME")
			end
			y = y + sh + gap * 0.6
		end

		for i, c in ipairs(controls) do
			c:SetFrameStrata("TOOLTIP")
			c:SetFrameLevel(9850 + i)
			c:Show()
		end
		self:UpdateLED()
		self.sizeDims = { sw = sw, sh = sh, gap = gap, px = px, room = w }
		self:LayoutSizes()
	else
		for _, c in ipairs(controls) do c:Hide() end
		self.led.pulse:Stop()
		self:HideSizes()
	end

	local logo = self.logo
	if logo then
		if on and lw >= 60 then
			local s1 = Clamp(lw * 0.085, 9, 15)
			local s2 = Clamp(s1 * 0.55, 5, 8)
			if logo.mode ~= "bar" or logo.size ~= s1 then
				logo.mode, logo.size = "bar", s1
				SetFontSafe(logo.name, LOGO_FONT, s1, "")
				SetFontSafe(logo.sub, PIXEL_FONT, s2, "")
			end
			local hi = max(px, 0.5)
			-- silver print on the dark glass, a hair of black shadow under it
			logo.name:SetTextColor(0.44, 0.46, 0.50, 0.9)
			logo.sub:SetTextColor(0.30, 0.32, 0.36, 0.9)
			for _, fs in ipairs({ logo.name, logo.sub }) do
				fs:SetShadowColor(0, 0, 0, 0.9)
				fs:SetShadowOffset(0, -hi)
				fs:SetJustifyH("CENTER")
			end
			logo.sub:ClearAllPoints()
			logo.sub:SetPoint("BOTTOM", logo, "BOTTOM", ldx, base + 2)
			logo.name:ClearAllPoints()
			logo.name:SetPoint("BOTTOM", logo.sub, "TOP", 0, 2)
			logo:SetFrameStrata("TOOLTIP")
			logo:SetFrameLevel(9851)
			logo:Show()
		else
			logo:Hide()
		end
	end
end

------------------------------------------------------------------------------
-- slash commands
------------------------------------------------------------------------------
local function KeyList()
	local t = {}
	for _, m in ipairs(ns.SETTINGS_META or {}) do
		if m.key then t[#t + 1] = m.key end
	end
	return concat(t, ", ")
end

local function ChoiceList(m)
	local t = {}
	for i, c in ipairs(m.choices or {}) do
		local s = tostring(c)
		if m.labels and m.labels[i] and lower(m.labels[i]) ~= lower(s) then
			s = s .. " (" .. lower(m.labels[i]) .. ")"
		end
		t[#t + 1] = s
	end
	return concat(t, ", ")
end

local function ParseBool(s)
	s = lower(s or "")
	if s == "on" or s == "true" or s == "1" or s == "yes" or s == "enable" then return true end
	if s == "off" or s == "false" or s == "0" or s == "no" or s == "disable" then return false end
	return nil
end

-- returns value or nil, errorMessage
local function ParseValue(m, val)
	local lv = lower(val)
	if m.type == "range" then
		local s, pct = val, false
		if s:sub(-1) == "%" then pct = true; s = s:sub(1, -2) end
		local n = tonumber(s)
		if not n then
			return nil, format("%s expects a number from %s to %s (or 0-100).", m.key, RawNumber(m.min), RawNumber(m.max))
		end
		if pct or (n > m.max and n <= 100) then n = n / 100 end   -- "60" / "60%" -> 0.60
		return n
	elseif m.type == "choice" then
		for i, c in ipairs(m.choices or {}) do
			if lower(tostring(c)) == lv or (m.labels and m.labels[i] and lower(m.labels[i]) == lv) then
				return c
			end
		end
		return nil, format("%s must be one of: %s.", m.key, ChoiceList(m))
	elseif m.type == "toggle" then
		if lv == "toggle" then return not ns.db[m.key] end
		local b = ParseBool(val)
		if b == nil then return nil, format("%s expects on/off (true/false, 1/0).", m.key) end
		return b
	end
	-- unknown type: number, boolean, or the raw string
	local n = tonumber(val)
	if n then return n end
	local b = ParseBool(val)
	if b ~= nil then return b end
	return val
end

local offToken, pendingOff = 0, false

local function CmdOn()
	offToken = offToken + 1   -- cancel a pending "off"
	local db = ns.db
	if pendingOff then
		-- "/crt on" while the power-off animation of "/crt off" is still running: bring the picture back
		pendingOff = false
		if not db.enabled then ns:Enable(true) end
		if ns.power ~= false then FX("PowerOn") else ns:SetPower(true) end
		Print("enabled.")
		return
	end
	if db.enabled and ns.power ~= false then
		Print("already on.")
		return
	end
	if not db.enabled then
		ns:Enable(true)
		if ns.power == false then
			ns:SetPower(true)        -- Core plays the power-on sequence
		else
			FX("PowerOn")
		end
	else
		ns:SetPower(true)
	end
	Print("enabled.")
end

local function CmdOff()
	local db = ns.db
	if not db.enabled then
		Print("already off. Type |cffffff00/crt on|r to switch it back on.")
		return
	end
	OSD:Hide()
	offToken = offToken + 1
	local token = offToken
	local function finish()
		if token ~= offToken then return end
		offToken = offToken + 1
		pendingOff = false
		if ns.db.enabled then ns:Enable(false) end
	end
	pendingOff = true
	if ns.power ~= false and FX("PowerOff", false, finish) then
		After(2.5, finish)   -- safety net if the animation never reports back
	else
		finish()
	end
	Print("disabled - normal picture restored. Type |cffffff00/crt on|r to switch back.")
end

local function CmdPowerOn()
	if not ns.db.enabled then
		Print("RetroCRT is disabled. Type |cffffff00/crt on|r.")
	elseif ns.power == false then
		ns:SetPower(true)
	elseif not FX("PowerOn") then
		Print("power-on effect is not available.")
	end
end

local function CmdDegauss()
	if not IsOn() then
		Print("the monitor is off.")
	elseif FXBusy() then
		Print("busy - try again in a moment.")
	elseif not FX("Degauss") then
		Print("degauss effect is not available.")
	end
end

local function CmdPreset(rest)
	local want = lower(rest or "")
	local names = {}
	for _, name in ipairs(ns.PRESET_ORDER or {}) do
		local label = lower(PresetLabel(name))
		names[#names + 1] = name
		if want ~= "" and (want == lower(name) or want == label or want == label:gsub("%s+", "")) then
			ns:ApplyPreset(name)
			Print("preset: " .. PresetLabel(name))
			return
		end
	end
	local cur = CurrentPreset()
	if want ~= "" then Print(format("unknown preset '%s'.", rest)) end
	Print(format("presets: %s  (current: %s)", concat(names, ", "), cur and PresetLabel(cur) or "CUSTOM"))
end

local function CmdSet(rest)
	local key, val = rest:match("^(%S+)%s*(.-)%s*$")
	if not key or val == "" then
		Print("usage: /crt set <key> <value>   e.g. /crt set scanlines 60 - keys: enabled, " .. KeyList())
		return
	end
	if lower(key) == "enabled" then
		local b
		if lower(val) == "toggle" then b = not ns.db.enabled else b = ParseBool(val) end
		if b == nil then Print("enabled expects on/off.") return end
		if b then CmdOn() else CmdOff() end
		return
	end
	local m = MetaFor(key)
	if not m then
		Print(format("unknown setting '%s'. Keys: enabled, %s", key, KeyList()))
		return
	end
	local v, err = ParseValue(m, val)
	if v == nil then Print(err) return end
	ns:Set(m.key, v)
	local now = ns.db[m.key]
	local msg = format("%s = %s", m.key, DisplayValue(m, now))
	if m.type == "range" then
		msg = msg .. "  (" .. RawNumber(now) .. ")"
		if type(v) == "number" and (v < m.min - 1e-9 or v > m.max + 1e-9) then
			msg = msg .. format("  - limited to %s..%s", RawNumber(m.min), RawNumber(m.max))
		end
	end
	Print(msg)
end

local function CmdStatus()
	local db = ns.db
	local p = CurrentPreset()
	Print(format("v%s - %s, monitor power %s, preset %s",
		tostring(ns.VERSION or "?"),
		db.enabled and "|cff66ff66enabled|r" or "|cffff6666disabled|r",
		(ns.power ~= false) and "ON" or "OFF",
		p and PresetLabel(p) or "CUSTOM"))
	local group, parts = nil, {}
	local function flush()
		if group and #parts > 0 then Print("|cffffd040" .. group .. "|r " .. concat(parts, ", ")) end
	end
	for _, m in ipairs(ns.SETTINGS_META or {}) do
		if m.group then
			flush()
			group, parts = m.group, {}
		elseif m.key then
			parts[#parts + 1] = m.key .. "=" .. DisplayValue(m, db[m.key])
		end
	end
	flush()
end

-- away-mode diagnostics: the chain /afk -> Idle (IDLE) -> Screensaver / PowerSave (STANDBY)
local awayLog = { idleOn = 0, idleOff = 0, standby = 0, last = "-" }
local function noteAway(what)
	awayLog.last = format("%s at %.1fs", what, GetTime and GetTime() or 0)
end
ns.RegisterCallback("IDLE", function(on)
	if on then awayLog.idleOn = awayLog.idleOn + 1 else awayLog.idleOff = awayLog.idleOff + 1 end
	noteAway(on and "IDLE on" or "IDLE off")
end)
ns.RegisterCallback("STANDBY", function(on)
	if on then awayLog.standby = awayLog.standby + 1 end
	noteAway(on and "STANDBY on" or "STANDBY off")
end)

local function CmdAway(rest)
	local db = ns.db
	local arg = lower(rest or "")
	if arg == "test" or arg == "starfield" or arg == "mystify" or arg == "logo" then
		local S = ns.Screensaver
		if not (S and S.Preview) then Print("the screensaver module is not loaded.") return end
		local mode = (arg ~= "test") and arg or nil
		local ok, shown = pcall(S.Preview, S, mode, 12)
		if not ok then Print("screensaver test failed: " .. tostring(shown)) return end
		Print(shown and format("screensaver test: %s for 12 s (move the mouse to end it).", S:GetMode() or "?")
			or "screensaver test could not start (monitor off, power saving or a loading screen?).")
		return
	end
	local okA, afk = pcall(UnitIsAFK, "player")
	local secret = okA and issecretvalue and issecretvalue(afk)
	local I, S, P = ns.Idle, ns.Screensaver, ns.PowerSave
	local function call(obj, fn)
		if type(obj) ~= "table" or type(obj[fn]) ~= "function" then return "n/a" end
		local ok, v = pcall(obj[fn], obj)
		if not ok then return "ERROR " .. tostring(v) end
		return tostring(v)
	end
	Print(format("away: UnitIsAFK=%s  enabled=%s  power=%s  standby=%s",
		not okA and "ERROR" or secret and "SECRET" or tostring(afk),
		tostring(db and db.enabled), tostring(ns.power), tostring(ns.standby)))
	Print(format("  Idle: loaded=%s afk=%s idle=%s since=%s", tostring(I ~= nil), call(I, "IsAFK"), call(I, "IsIdle"),
		call(I, "Since")))
	Print(format("  screensaver=%s (module %s)  powerSave=%s after %s min (state %s)",
		tostring(db and db.screensaver), S and "loaded" or "MISSING", tostring(db and db.powerSave),
		tostring(db and db.powerSaveDelay), call(P, "GetState")))
	Print(format("  messages since load: IDLE on %d / off %d, STANDBY on %d, last: %s",
		awayLog.idleOn, awayLog.idleOff, awayLog.standby, awayLog.last))
end

local function CmdHelp()
	Print("commands (|cffffff00/crt|r or |cffffff00/retrocrt|r):")
	local lines = {
		"/crt - open/close the on-screen menu",
		"/crt on | off - enable / disable RetroCRT",
		"/crt power - switch the monitor on/off;  /crt poweron - replay the power-on",
		"/crt degauss - degauss the tube",
		"/crt preset default | classic | arcade | tube",
		"/crt set <key> <value> - e.g. scanlines 60, mask high, aspect 5:4, fitUI off",
		"/crt status - show settings;  /crt reset - restore defaults",
		"/crt bars - action bar diagnostics (which Blizzard bars were found, where they sit)",
		"/crt away - AFK / screensaver / power saving status;  /crt away test (or starfield / mystify / logo) - screensaver for 12 s",
	}
	for _, l in ipairs(lines) do Print("  " .. l) end
end

local function Slash(msg)
	msg = msg or ""
	local cmd, rest = msg:match("^%s*(%S*)%s*(.-)%s*$")
	cmd = lower(cmd or "")
	rest = rest or ""
	if cmd == "help" or cmd == "?" then CmdHelp() return end
	if not ns.db then
		Print("still loading - try again in a moment.")
		return
	end

	if cmd == "" or cmd == "menu" or cmd == "osd" then
		OSD:Toggle()
	elseif cmd == "on" or cmd == "enable" then
		CmdOn()
	elseif cmd == "off" or cmd == "disable" then
		CmdOff()
	elseif cmd == "power" then
		TogglePower()
	elseif cmd == "poweron" then
		CmdPowerOn()
	elseif cmd == "degauss" then
		CmdDegauss()
	elseif cmd == "preset" then
		CmdPreset(rest)
	elseif cmd == "reset" then
		ns:ResetDefaults()
		Print("settings reset to defaults.")
	elseif cmd == "set" then
		CmdSet(rest)
	elseif cmd == "status" then
		CmdStatus()
	elseif cmd == "away" or cmd == "afk" then
		CmdAway(rest)
	elseif cmd == "bars" or cmd == "actionbar" then
		local ab = ns.ActionBars
		if ab and ab.Debug then
			local ok, err = pcall(ab.Debug, ab)
			if not ok then Print("action bar diagnostics failed: " .. tostring(err)) end
		else
			Print("the retro action bar module is not loaded.")
		end
	else
		Print(format("unknown command '%s'. Type |cffffff00/crt help|r.", cmd))
	end
end

SLASH_RETROCRT1 = "/crt"
SLASH_RETROCRT2 = "/retrocrt"
SlashCmdList.RETROCRT = Slash

------------------------------------------------------------------------------
-- key bindings (Bindings.xml)
------------------------------------------------------------------------------
BINDING_HEADER_RETROCRT = "RetroCRT"
BINDING_NAME_RETROCRT_POWER = "Toggle monitor power"
BINDING_NAME_RETROCRT_MENU = "Toggle on-screen menu"

function RetroCRT_TogglePower()
	TogglePower()
end

function RetroCRT_ToggleMenu()
	if ns.db then OSD:Toggle() end
end

------------------------------------------------------------------------------
-- messages from Core
------------------------------------------------------------------------------
local function On(event, fn)
	if ns.RegisterCallback then ns.RegisterCallback(event, fn) end
end

On("INIT", function()
	if Bezel:Build() then Bezel:Layout() end
end)

On("LAYOUT", function()
	Bezel:Layout()
	if OSD:IsShown() then OSD:Fit() end
end)

On("SETTINGS", function(key)
	if key == nil or key == "bezel" or key == "enabled" then Bezel:Layout() end
	if key == nil or key == "aspect" then Bezel:RefreshSizes() end
	OSD:Refresh()
end)

On("ENABLED", function(on)
	if not on then OSD:Hide(); Bezel:HideSizes() end
	Bezel:Layout()
end)

On("POWER", function(on)
	if not on then OSD:Hide(); Bezel:HideSizes() end
	Bezel:UpdateLED()
end)

On("STANDBY", function(on)
	if on then OSD:Hide(); Bezel:HideSizes() end
	Bezel:UpdateLED()
end)
