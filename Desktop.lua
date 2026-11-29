--[[ RetroCRT - Desktop.lua
     The Windows XP desktop behind the game: when the game's task button "minimizes" World of
     Warcraft (ns.WM:ShowDesktop), the picture above the taskbar shows the real Bliss wallpaper
     (or any of the 20 XP wallpapers) with the XP desktop icons:

       My Documents, My Computer, My Network Places, Internet Explorer, MSN Messenger, every app
       registered with desktop = true, and the Recycle Bin in the bottom-right corner.

     Icons: click = select (blue highlight), double-click = open, drag = move (snapped to the XP
     icon grid, saved in ns.db.shell.icons), right-click = the icon's menu. Right-click on the
     desktop: Arrange Icons By, Refresh, Paste, New, Properties (= Display Properties: wallpaper
     picker, screen saver = RetroCRT's screensaver setting, Settings = the RetroCRT monitor menu).
     Folder windows (My Computer, My Documents, Control Panel, ...) are simple XP Explorer windows
     (blue task pane + tiles) built here and reused by StartMenu.lua (ns.Desktop:OpenFolder(kind)).
     Entering combat restores the game at once.

     Levels: the desktop layer is 6900-6999 under every app window (WM.lua 7000+). Media:
     Media/xp_desk_wall_*.tga, xp_desk_icons.tga, xp_desk_*.ogg (tools/build_shell_assets.py;
     Microsoft art / sounds, personal use only). ]]

local ADDON, ns = ...

local Desktop = {}
ns.Desktop = Desktop

local floor, max, min, abs = math.floor, math.max, math.min, math.abs
local type, pairs, ipairs, pcall, tostring = type, pairs, ipairs, pcall, tostring

local MEDIA = ns.MEDIA or "Interface\\AddOns\\RetroCRT\\Media\\"
local DESK_ICONS = MEDIA .. "xp_desk_icons"
local LEVEL = 6900

local CELL_W, CELL_H = 75, 75            -- XP desktop icon grid (32 px icons, 2-line labels)
local ICON = 32
local LABEL_W = 72

local WALLPAPERS = {
    { "bliss", "Bliss" }, { "ascent", "Ascent" }, { "autumn", "Autumn" }, { "azul", "Azul" },
    { "crystal", "Crystal" }, { "follow", "Follow" }, { "friend", "Friend" }, { "home", "Home" },
    { "moonflower", "Moon flower" }, { "peace", "Peace" }, { "power", "Power" },
    { "purpleflower", "Purple flower" }, { "radiance", "Radiance" }, { "redmoon", "Red moon desert" },
    { "ripple", "Ripple" }, { "stonehenge", "Stonehenge" }, { "tulips", "Tulips" },
    { "vortec", "Vortec space" }, { "wind", "Wind" }, { "windowsxp", "Windows XP" },
}
Desktop.WALLPAPERS = WALLPAPERS

-- xp_desk_icons.tga: 48x48 cells, 5 per row
local DI = {
    mydocs = 0, mycomputer = 1, network = 2, recycle = 3, recyclefull = 4, iexplore = 5, msnmsgr = 6,
    folder = 7, drive = 8, cdrom = 9, control = 10, textfile = 11, shortcut = 12, app = 13, display = 14,
    mypictures = 15, mymusic = 16, printer = 17, help = 18, search = 19, wmplayer = 20, mspaint = 21,
    notepad = 22, sound = 23, floppy = 24,
}
Desktop.ICON_INDEX = DI

local function DeskIcon(i)
    local x, y = (i % 5) * 48, floor(i / 5) * 48
    return { DESK_ICONS, x / 256, (x + 48) / 256, y / 256, (y + 48) / 256 }
end
Desktop.DeskIcon = DeskIcon

local function WM() return ns.WM end
local function K() return (ns.WM and ns.WM:K()) or 1 end
local function report(e) if ns.ReportError then ns.ReportError(e) end end
local function safecall(fn, ...)
    if type(fn) ~= "function" then return end
    local ok, a = pcall(fn, ...)
    if not ok then report(a) end
    return a
end

local function SDB()
    local wm = WM()
    return wm and wm.ShellDB and wm.ShellDB() or nil
end

local function Color(t, r, g, b, a) t:SetColorTexture(r, g, b, a or 1) end
local function Hex(h) return tonumber(h:sub(1, 2), 16) / 255, tonumber(h:sub(3, 4), 16) / 255, tonumber(h:sub(5, 6), 16) / 255 end
local function CC(h) local r, g, b = Hex(h); return CreateColor(r, g, b, 1) end

local function Text(parent, size, style, r, g, b)
    local wm = WM()
    local fs = parent:CreateFontString(nil, "OVERLAY")
    if wm then wm:SetFont(fs, size or 11, style) else fs:SetFont("Fonts\\ARIALN.TTF", 11, "") end
    fs:SetTextColor(r or 0, g or 0, b or 0, 1)
    fs:SetJustifyH("LEFT")
    fs:SetShadowOffset(0, 0)
    fs:SetText("")
    return fs
end

local function Now() return GetTime and GetTime() or 0 end

---------------------------------------------------------------------------------------------------
-- desktop items
---------------------------------------------------------------------------------------------------
local function Launch(id, arg)
    local wm = WM()
    if wm and wm:Launch(id, arg) then return true end
    return false
end

local function NotAvailable(name)
    local wm = WM()
    if not wm then return end
    wm:MessageBox(name or "Windows", "Windows cannot find '" .. tostring(name or "") ..
        "'. Make sure you typed the name correctly, and then try again.", "error", { "OK" })
end
Desktop.NotAvailable = NotAvailable

-- built-in items (order = default column order); recycle bin goes bottom-right
local BUILTIN = {
    { id = "mydocs", name = "My Documents", icon = "mydocs", open = function() Desktop:OpenFolder("mydocs") end },
    { id = "mycomputer", name = "My Computer", icon = "mycomputer", open = function() Desktop:OpenFolder("mycomputer") end },
    { id = "network", name = "My Network Places", icon = "network", open = function() Desktop:OpenFolder("network") end },
    { id = "iexplore", name = "Internet Explorer", icon = "iexplore", app = "iexplore" },
    { id = "msnmsgr", name = "MSN Messenger", icon = "msnmsgr", app = "msnmsgr", shortcut = true },
    { id = "recycle", name = "Recycle Bin", icon = "recycle", open = function() Desktop:OpenFolder("recycle") end, corner = true },
}

local items = {}          -- current desktop items (built-in + apps)
local layer, wall, wallBg, iconPool = nil, nil, nil, {}
local selected

local function ItemAvailable(it)
    if it.app then return WM() and WM():IsAppAvailable(it.app) end
    return true
end

local function OpenItem(it)
    if not it then return end
    if it.app then
        if not Launch(it.app) then NotAvailable(it.name) end
    elseif it.open then
        safecall(it.open)
    end
end

local function CollectItems()
    local list = {}
    local seen = {}
    for _, b in ipairs(BUILTIN) do
        list[#list + 1] = b
        seen[b.id] = true
    end
    local wm = WM()
    if wm then
        for _, a in ipairs(wm:GetApps(function(a) return a.desktop end)) do
            if not seen[a.id] then
                seen[a.id] = true
                local big = a.largeIcon or (DI[a.id] and DeskIcon(DI[a.id])) or a.icon
                list[#list + 1] = { id = a.id, name = a.desktopName or a.name, iconDef = big, app = a.id, shortcut = true }
            end
        end
    end
    return list
end

-- grid position of an item (col, row): saved, else auto
local function GridSize()
    local wm = WM()
    local dw, dh = 1024, 738
    if wm then dw, dh = wm:DesktopSize() end
    return max(1, floor(dw / CELL_W)), max(1, floor((dh - 4) / CELL_H)), dw, dh
end

local function AssignPositions()
    local db = SDB()
    local saved = db and db.icons or {}
    local cols, rows = GridSize()
    local used = {}
    local function key(c, r) return c * 1000 + r end
    for _, it in ipairs(items) do
        local p = saved[it.id]
        it.col, it.row = nil, nil
        if type(p) == "table" and p[1] and p[2] and p[1] < cols and p[2] < rows and not used[key(p[1], p[2])] then
            it.col, it.row = p[1], p[2]
            used[key(it.col, it.row)] = true
        end
    end
    -- the recycle bin defaults to the bottom-right corner
    for _, it in ipairs(items) do
        if not it.col and it.corner and not used[key(cols - 1, rows - 1)] then
            it.col, it.row = cols - 1, rows - 1
            used[key(it.col, it.row)] = true
        end
    end
    local c, r = 0, 0
    for _, it in ipairs(items) do
        if not it.col then
            while used[key(c, r)] do
                r = r + 1
                if r >= rows then r = 0; c = c + 1 end
                if c >= cols then break end
            end
            it.col, it.row = c, r
            used[key(c, r)] = true
        end
    end
end

---------------------------------------------------------------------------------------------------
-- icon frames
---------------------------------------------------------------------------------------------------
local function PaintIcon(f)
    local sel = (selected == f.item)
    f.sel:SetShown(sel)
    f.labelBg:SetShown(sel)
    if sel then
        f.label:SetShadowColor(0, 0, 0, 0)
    else
        f.label:SetShadowColor(0, 0, 0, 1)
    end
    local avail = ItemAvailable(f.item)
    f.icon:SetDesaturated(not avail)
    f.icon:SetAlpha(avail and 1 or 0.6)
end

local function RepaintAll()
    for _, f in ipairs(iconPool) do if f:IsShown() then PaintIcon(f) end end
end

local function Select(it)
    selected = it
    RepaintAll()
end

local function IconMenu(it)
    local wm = WM()
    if not wm then return end
    local menu = { { "Open", function() OpenItem(it) end, bold = true } }
    if it.id == "mycomputer" or it.id == "mydocs" or it.id == "network" then
        menu[#menu + 1] = { "Explore", function() OpenItem(it) end }
        menu[#menu + 1] = { "Search...", function() Launch("search") end, disabled = not wm:IsAppAvailable("search") }
    end
    if it.id == "recycle" then
        menu[#menu + 1] = { "Explore", function() OpenItem(it) end }
        menu[#menu + 1] = "-"
        menu[#menu + 1] = { "Empty Recycle Bin", function() Desktop:EmptyRecycleBin() end }
    end
    if it.id == "mycomputer" then
        menu[#menu + 1] = { "Manage", nil, disabled = true }
        menu[#menu + 1] = "-"
        menu[#menu + 1] = { "Map Network Drive...", nil, disabled = true }
        menu[#menu + 1] = { "Disconnect Network Drive...", nil, disabled = true }
    end
    menu[#menu + 1] = "-"
    if it.app then
        menu[#menu + 1] = { "Cut", nil, disabled = true }
        menu[#menu + 1] = { "Copy", nil, disabled = true }
        menu[#menu + 1] = "-"
        menu[#menu + 1] = { "Create Shortcut", nil, disabled = true }
        menu[#menu + 1] = { "Delete", function() Desktop:HideItem(it) end }
    else
        menu[#menu + 1] = { "Create Shortcut", nil, disabled = true }
    end
    menu[#menu + 1] = { "Rename", nil, disabled = true }
    menu[#menu + 1] = "-"
    menu[#menu + 1] = { "Properties", function()
        if it.id == "mycomputer" then Desktop:SystemProperties() else
            wm:MessageBox(it.name .. " Properties", it.name .. "\n\nType: " .. (it.app and "Shortcut" or "System Folder"), "info", { "OK" })
        end
    end }
    wm:PopupMenu(menu)
end

local drag  -- { f, cx, cy, moved }

local function IconFrame(i)
    local f = iconPool[i]
    if f then return f end
    f = CreateFrame("Button", nil, layer)
    f:SetFrameLevel(LEVEL + 10)
    f:RegisterForClicks("LeftButtonUp", "RightButtonUp")
    f.sel = f:CreateTexture(nil, "ARTWORK", nil, 2)       -- blue tint over the icon when selected
    f.icon = f:CreateTexture(nil, "ARTWORK", nil, 0)
    f.arrow = f:CreateTexture(nil, "ARTWORK", nil, 3)      -- shortcut arrow overlay
    f.arrow:SetTexture(DESK_ICONS)
    local s = DeskIcon(DI.shortcut)
    f.arrow:SetTexCoord(s[2], s[2] + 16 / 256, s[4] + 32 / 256, s[5])
    f.labelBg = f:CreateTexture(nil, "BORDER")
    Color(f.labelBg, Hex("316ac5"))
    f.label = Text(f, 11, nil, 1, 1, 1)
    f.label:SetJustifyH("CENTER")
    f.label:SetJustifyV("TOP")
    if f.label.SetWordWrap then f.label:SetWordWrap(true) end
    if f.label.SetMaxLines then f.label:SetMaxLines(2) end
    f:SetScript("OnMouseDown", function(self, button)
        if button == "LeftButton" then
            local cx, cy = WM().CursorXY()
            drag = { f = self, cx = cx, cy = cy, moved = false }
            self:SetScript("OnUpdate", function(me)
                if not drag or drag.f ~= me then me:SetScript("OnUpdate", nil) return end
                if IsMouseButtonDown and not IsMouseButtonDown("LeftButton") then
                    me:SetScript("OnUpdate", nil)
                    return
                end
                local x, y = WM().CursorXY()
                local dx, dy = x - drag.cx, y - drag.cy
                if not drag.moved and (abs(dx) > 4 * K() or abs(dy) > 4 * K()) then drag.moved = true end
                if drag.moved then
                    me:ClearAllPoints()
                    me:SetPoint("TOPLEFT", layer, "TOPLEFT", me.baseX + dx, me.baseY + dy)
                    me:SetAlpha(0.7)
                end
            end)
        end
    end)
    f:SetScript("OnMouseUp", function(self, button)
        self:SetScript("OnUpdate", nil)
        self:SetAlpha(1)
        local it = self.item
        if button == "RightButton" then
            Select(it)
            IconMenu(it)
            return
        end
        if drag and drag.f == self and drag.moved then
            local x, y = WM().CursorXY()
            Desktop:DropItem(it, self.baseX + (x - drag.cx), self.baseY + (y - drag.cy))
            drag = nil
            return
        end
        drag = nil
        local now = Now()
        if selected == it and self.lastClick and now - self.lastClick < 0.45 then
            self.lastClick = nil
            OpenItem(it)
            return
        end
        self.lastClick = now
        Select(it)
    end)
    iconPool[i] = f
    return f
end

local function LayoutIcon(f, it)
    local k = K()
    local wm = WM()
    f.item = it
    local x, y = it.col * CELL_W * k, -(it.row * CELL_H + 4) * k
    f.baseX, f.baseY = x, y
    f:ClearAllPoints()
    f:SetPoint("TOPLEFT", layer, "TOPLEFT", x, y)
    f:SetSize(CELL_W * k, (CELL_H - 4) * k)
    local def = it.iconDef or DeskIcon(DI[it.icon] or DI.app)
    if wm then wm.SetIconTexture(f.icon, def) end
    f.icon:SetSize(ICON * k, ICON * k)
    f.icon:ClearAllPoints()
    f.icon:SetPoint("TOP", f, "TOP", 0, -2 * k)
    if wm then wm.SetIconTexture(f.sel, def) end
    f.sel:SetVertexColor(0.19, 0.42, 0.77, 0.55)
    f.sel:SetAllPoints(f.icon)
    f.arrow:SetShown(it.shortcut and true or false)
    f.arrow:SetSize(11 * k, 11 * k)
    f.arrow:ClearAllPoints()
    f.arrow:SetPoint("BOTTOMLEFT", f.icon, "BOTTOMLEFT", 0, 0)
    if wm then wm:SetFont(f.label, 11) end
    f.label:SetText(it.name or "")
    f.label:SetWidth(LABEL_W * k)
    f.label:ClearAllPoints()
    f.label:SetPoint("TOP", f.icon, "BOTTOM", 0, -4 * k)
    f.label:SetShadowOffset(k, -k)
    local tw = min(f.label:GetStringWidth() or 0, LABEL_W * k)
    local lines = ((f.label:GetStringWidth() or 0) > LABEL_W * k) and 2 or 1
    f.labelBg:ClearAllPoints()
    f.labelBg:SetPoint("TOP", f.label, "TOP", 0, k)
    f.labelBg:SetSize(tw + 4 * k, lines * 13 * k + 2 * k)
    f:Show()
    PaintIcon(f)
end

---------------------------------------------------------------------------------------------------
-- build / refresh
---------------------------------------------------------------------------------------------------
local function WallPath(key)
    return MEDIA .. "xp_desk_wall_" .. (key or "bliss")
end

local function ApplyWallpaper()
    if not wall then return end
    local db = SDB()
    local key = db and db.wallpaper or "bliss"
    local valid = false
    for _, w in ipairs(WALLPAPERS) do if w[1] == key then valid = true end end
    if key == "none" then
        wall:Hide()
    else
        if not valid then key = "bliss" end
        wall:SetTexture(WallPath(key))
        wall:Show()
    end
    -- XP default desktop colour (Luna): #004E98
    local col = db and db.deskColor or "004e98"
    Color(wallBg, Hex(col))
    local pos = db and db.wallPos or "stretch"
    wall:ClearAllPoints()
    local k = K()
    if pos == "center" then
        wall:SetPoint("CENTER", layer, "CENTER", 0, 0)
        wall:SetSize(800 * k, 600 * k)
        wall:SetTexCoord(0, 1, 0, 1)
    elseif pos == "tile" then
        wall:SetAllPoints(layer)
        local w, h = (layer:GetWidth() or 1) / (800 * k), (layer:GetHeight() or 1) / (600 * k)
        wall:SetTexture(WallPath(key), "REPEAT", "REPEAT")
        wall:SetTexCoord(0, w, 0, h)
    else
        wall:SetAllPoints(layer)
        wall:SetTexCoord(0, 1, 0, 1)
    end
end
Desktop.ApplyWallpaper = ApplyWallpaper

local function Build()
    if layer then return true end
    local wm = WM()
    if not wm or not wm:Desktop() then return false end
    layer = CreateFrame("Frame", nil, wm:Desktop())
    layer:SetFrameStrata("TOOLTIP")
    layer:SetFrameLevel(LEVEL + 1)
    layer:SetAllPoints(wm:Desktop())
    layer:EnableMouse(true)
    if layer.EnableMouseWheel then layer:EnableMouseWheel(true) end
    layer:SetScript("OnMouseWheel", function() end)
    layer:Hide()
    wallBg = layer:CreateTexture(nil, "BACKGROUND", nil, -8)
    wallBg:SetAllPoints(layer)
    Color(wallBg, Hex("004e98"))
    wall = layer:CreateTexture(nil, "BACKGROUND", nil, -7)
    wall:SetAllPoints(layer)
    layer:SetScript("OnMouseUp", function(_, button)
        Select(nil)
        if button == "RightButton" then Desktop:DesktopMenu() end
    end)
    wm:RegisterShellFrame(layer)
    return true
end

function Desktop:Refresh()
    if not Build() then return end
    items = CollectItems()
    local db = SDB()
    local hidden = db and db.hiddenIcons or {}
    local shown = {}
    for _, it in ipairs(items) do if not hidden[it.id] then shown[#shown + 1] = it end end
    items = shown
    AssignPositions()
    local showIcons = not (db and db.hideDesktopIcons)
    for i, it in ipairs(items) do
        local f = IconFrame(i)
        if showIcons then LayoutIcon(f, it) else f:Hide() end
    end
    for i = #items + 1, #iconPool do iconPool[i]:Hide() end
    ApplyWallpaper()
end

function Desktop:DropItem(it, x, y)
    local k = K()
    local cols, rows = GridSize()
    local c = min(max(floor(x / (CELL_W * k) + 0.5), 0), cols - 1)
    local r = min(max(floor((-y / k - 4) / CELL_H + 0.5), 0), rows - 1)
    -- swap with an icon already there
    for _, o in ipairs(items) do
        if o ~= it and o.col == c and o.row == r then
            o.col, o.row = it.col, it.row
            self:SavePos(o)
        end
    end
    it.col, it.row = c, r
    self:SavePos(it)
    self:Refresh()
    Select(it)
end

function Desktop:SavePos(it)
    local db = SDB()
    if not db then return end
    db.icons = type(db.icons) == "table" and db.icons or {}
    db.icons[it.id] = { it.col, it.row }
end

function Desktop:HideItem(it)
    local db = SDB()
    if not db then return end
    db.hiddenIcons = type(db.hiddenIcons) == "table" and db.hiddenIcons or {}
    db.hiddenIcons[it.id] = true
    if ns.PlaySound then ns.PlaySound("xp_desk_recycle") end
    db.recycled = true
    self:Refresh()
end

function Desktop:EmptyRecycleBin()
    local db = SDB()
    local wm = WM()
    if not wm then return end
    if not (db and db.recycled) then
        return
    end
    wm:MessageBox("Confirm Multiple File Delete", "Are you sure you want to delete all of the items in the Recycle Bin?",
        "question", { "Yes", "No" }, function(label)
            if label ~= "Yes" then return end
            if db then db.recycled = nil; db.hiddenIcons = nil end
            if ns.PlaySound then ns.PlaySound("xp_desk_recycle") end
            Desktop:Refresh()
        end)
end

function Desktop:ArrangeBy()
    local db = SDB()
    if db then db.icons = nil end
    self:Refresh()
end

function Desktop:DesktopMenu()
    local wm = WM()
    if not wm then return end
    local db = SDB() or {}
    local function New(id) return function() if not Launch(id) then NotAvailable(id) end end end
    wm:PopupMenu({
        { "Arrange Icons By", {
            { "Name", function() Desktop:ArrangeBy() end },
            { "Size", function() Desktop:ArrangeBy() end },
            { "Type", function() Desktop:ArrangeBy() end },
            { "Modified", function() Desktop:ArrangeBy() end },
            "-",
            { "Show in Groups", nil, disabled = true },
            { "Auto Arrange", function() Desktop:ArrangeBy() end },
            { "Align to Grid", nil, checked = true },
            "-",
            { "Show Desktop Icons", function()
                local d = SDB(); if d then d.hideDesktopIcons = not d.hideDesktopIcons end
                Desktop:Refresh()
            end, checked = not db.hideDesktopIcons },
            { "Lock Web Items on Desktop", nil, disabled = true },
            { "Run Desktop Cleanup Wizard", nil, disabled = true },
        } },
        { "Refresh", function() Desktop:Refresh() end },
        "-",
        { "Paste", nil, disabled = true },
        { "Paste Shortcut", nil, disabled = true },
        "-",
        { "New", {
            { "Folder", nil, disabled = true },
            { "Shortcut", nil, disabled = true },
            "-",
            { "Briefcase", nil, disabled = true },
            { "Bitmap Image", New("mspaint"), disabled = not wm:IsAppAvailable("mspaint") },
            { "Text Document", New("notepad"), disabled = not wm:IsAppAvailable("notepad") },
            { "Wave Sound", New("sndvol32"), disabled = not wm:IsAppAvailable("sndvol32") },
            { "Compressed (zipped) Folder", nil, disabled = true },
        } },
        "-",
        { "Properties", function() Desktop:DisplayProperties() end },
    })
end

---------------------------------------------------------------------------------------------------
-- XP Explorer windows (folders, Control Panel)
---------------------------------------------------------------------------------------------------
local FOLDERS = {}
Desktop.FOLDERS = FOLDERS

local function SmallFromDesk(name)
    return DeskIcon(DI[name] or DI.folder)
end

local function FolderTitle(kind)
    local f = FOLDERS[kind]
    return f and f.title or kind
end

local function PlayerName()
    local n
    if UnitName then
        local ok, v = pcall(UnitName, "player")
        if ok and type(v) == "string" and not (issecretvalue and issecretvalue(v)) then n = v end
    end
    return n or "Player"
end
Desktop.PlayerName = PlayerName

FOLDERS.mycomputer = {
    title = "My Computer", icon = "mycomputer",
    tasks = { title = "System Tasks", { "View system information", function() Desktop:SystemProperties() end },
              { "Add or remove programs", nil }, { "Change a setting", function() Desktop:OpenFolder("control") end } },
    groups = function()
        return {
            { "Files Stored on This Computer", {
                { name = "Shared Documents", icon = "folder", sub = "File Folder", open = function() Desktop:OpenFolder("mydocs") end },
                { name = PlayerName() .. "'s Documents", icon = "folder", sub = "File Folder", open = function() Desktop:OpenFolder("mydocs") end },
            } },
            { "Hard Disk Drives", {
                { name = "Local Disk (C:)", icon = "drive", sub = "Local Disk", open = function() Desktop:OpenFolder("cdrive") end },
            } },
            { "Devices with Removable Storage", {
                { name = "3\194\189 Floppy (A:)", icon = "floppy", sub = "3\194\189-Inch Floppy Disk", open = function()
                    WM():MessageBox("A:\\", "A:\\ is not accessible.\n\nThe device is not ready.", "error", { "Retry", "Cancel" })
                end },
                { name = "World of Warcraft (D:)", icon = "cdrom", sub = "CD Drive", open = function()
                    WM():MessageBox("World of Warcraft (D:)", "World of Warcraft is already running.", "info", { "OK" })
                end },
            } },
        }
    end,
}
FOLDERS.cdrive = {
    title = "Local Disk (C:)", icon = "drive", parent = "mycomputer",
    groups = function()
        return { { "Files and Folders", {
            { name = "Documents and Settings", icon = "folder", sub = "File Folder", open = function() Desktop:OpenFolder("mydocs") end },
            { name = "Program Files", icon = "folder", sub = "File Folder", open = function() Desktop:OpenFolder("programs") end },
            { name = "WINDOWS", icon = "folder", sub = "File Folder", open = function()
                WM():MessageBox("WINDOWS", "These files are hidden.\n\nThis folder contains files that keep your system working properly. You should not modify its contents.", "warning", { "OK" })
            end },
        } } }
    end,
}
FOLDERS.programs = {
    title = "Program Files", icon = "folder", parent = "cdrive",
    groups = function()
        local list = {}
        for _, a in ipairs(WM():GetApps()) do
            list[#list + 1] = { name = a.name, iconDef = a.largeIcon or (DI[a.id] and DeskIcon(DI[a.id])) or a.icon, sub = "Application",
                                open = function() Launch(a.id) end }
        end
        return { { "Programs", list } }
    end,
}
FOLDERS.mydocs = {
    title = "My Documents", icon = "mydocs",
    tasks = { title = "File and Folder Tasks", { "Make a new folder", nil }, { "Publish this folder to the Web", nil },
              { "Share this folder", nil } },
    groups = function()
        return { { "Files Stored on This Computer", {
            { name = "My Music", icon = "mymusic", sub = "File Folder", open = function() Desktop:OpenFolder("mymusic") end },
            { name = "My Pictures", icon = "mypictures", sub = "File Folder", open = function() Desktop:OpenFolder("mypictures") end },
            { name = "World of Warcraft", icon = "folder", sub = "File Folder", open = function()
                WM():MessageBox("World of Warcraft", "World of Warcraft is already running.", "info", { "OK" })
            end },
        } } }
    end,
}
FOLDERS.mymusic = {
    title = "My Music", icon = "mymusic", parent = "mydocs",
    tasks = { title = "Music Tasks", { "Play all", function() if not Launch("wmplayer") then NotAvailable("wmplayer") end end },
              { "Shop for music online", nil } },
    groups = function()
        return { { "Files Stored on This Computer", {
            { name = "Windows Media Player", icon = "wmplayer", sub = "Play your music", open = function() if not Launch("wmplayer") then NotAvailable("wmplayer") end end },
        } } }
    end,
}
FOLDERS.mypictures = {
    title = "My Pictures", icon = "mypictures", parent = "mydocs",
    tasks = { title = "Picture Tasks", { "View as a slide show", nil }, { "Order prints online", nil } },
    groups = function()
        return { { "Files Stored on This Computer", {
            { name = "Paint", icon = "mspaint", sub = "Draw a picture", open = function() if not Launch("mspaint") then NotAvailable("mspaint") end end },
        } } }
    end,
}
FOLDERS.network = {
    title = "My Network Places", icon = "network",
    groups = function()
        return { { "Local Network", {
            { name = "Entire Network", icon = "network", sub = "", open = function()
                WM():MessageBox("Entire Network", "The network is not present or not started.", "error", { "OK" })
            end },
            { name = "World of Warcraft realm", icon = "network", sub = "Realm server", open = function()
                WM():MessageBox("Realm", "You are connected.", "info", { "OK" })
            end },
        } } }
    end,
}
FOLDERS.recycle = {
    title = "Recycle Bin", icon = "recycle",
    tasks = { title = "Recycle Bin Tasks", { "Empty the Recycle Bin", function() Desktop:EmptyRecycleBin() end },
              { "Restore all items", function()
                  local db = SDB(); if db then db.hiddenIcons = nil; db.recycled = nil end
                  Desktop:Refresh(); Desktop:OpenFolder("recycle")
              end } },
    groups = function()
        local db = SDB()
        local list = {}
        if db and type(db.hiddenIcons) == "table" then
            for id in pairs(db.hiddenIcons) do
                local a = WM():GetApp(id)
                list[#list + 1] = { name = (a and a.name) or id, iconDef = a and (a.largeIcon or a.icon), sub = "Shortcut",
                                    open = function()
                                        db.hiddenIcons[id] = nil
                                        Desktop:Refresh(); Desktop:OpenFolder("recycle")
                                    end }
            end
        end
        return { { #list > 0 and "Deleted Items" or "This folder is empty.", list } }
    end,
}
-- Control Panel: RetroCRT settings dressed as XP applets
FOLDERS.control = {
    title = "Control Panel", icon = "control",
    tasks = { title = "Control Panel", { "Switch to Classic View", nil } },
    groups = function()
        local wm = WM()
        local function App(id) return function() if not Launch(id) then NotAvailable(id) end end end
        return { { "Pick a category", {
            { name = "Display", icon = "display", sub = "Change the desktop background and screen saver", open = function() Desktop:DisplayProperties() end },
            { name = "RetroCRT Monitor", iconDef = { MEDIA .. "xp_sm_icons", 7 * 32 / 256, 8 * 32 / 256, 4 * 32 / 256, 5 * 32 / 256 },
              sub = "Adjust the CRT picture, geometry and power", open = function() if ns.OSD and ns.OSD.Toggle then ns.OSD:Toggle(true) end end },
            { name = "Sounds and Audio Devices", icon = "sound", sub = "Change the volume and sound scheme", open = App("sndvol32"),
              disabled = not wm:IsAppAvailable("sndvol32") },
            { name = "Security Center", iconDef = { MEDIA .. "xp_sm_icons", 7 * 32 / 256, 8 * 32 / 256, 3 * 32 / 256, 4 * 32 / 256 },
              sub = "Check your security status", open = App(wm:IsAppAvailable("security") and "security" or "wscui"),
              disabled = not (wm:IsAppAvailable("security") or wm:IsAppAvailable("wscui")) },
            { name = "Taskbar and Start Menu", icon = "app", sub = "Customize the Start menu and taskbar", open = function()
                if ns.OSD and ns.OSD.Toggle then ns.OSD:Toggle(true) end
            end },
            { name = "System", icon = "mycomputer", sub = "See information about this computer", open = function() Desktop:SystemProperties() end },
            { name = "Network Connections", icon = "network", sub = "Connect to the Internet", open = function() Desktop:OpenFolder("network") end },
        } } }
    end,
}

local explorers = {}

local function TileClick(t)
    local w = t.win
    local now = Now()
    if w.selTile == t and t.lastClick and now - t.lastClick < 0.45 then
        t.lastClick = nil
        if t.item.disabled then return end
        if ns.PlaySound then ns.PlaySound("xp_desk_navigate") end
        safecall(t.item.open)
        return
    end
    t.lastClick = now
    if w.selTile and w.selTile ~= t then w.selTile.hl:Hide(); w.selTile.name:SetTextColor(0, 0, 0, 1) end
    w.selTile = t
    t.hl:Show()
    t.name:SetTextColor(1, 1, 1, 1)
end

local function BuildExplorer(win)
    local c = win.content
    local ex = {}
    win.ex = ex
    -- address bar
    ex.addr = CreateFrame("Frame", nil, c)
    ex.addrBg = ex.addr:CreateTexture(nil, "BACKGROUND")
    Color(ex.addrBg, Hex("ece9d8"))
    ex.addrBg:SetAllPoints(ex.addr)
    ex.addrLine = ex.addr:CreateTexture(nil, "BORDER")
    Color(ex.addrLine, Hex("aca899"))
    ex.addrLabel = Text(ex.addr, 11, nil, 0.45, 0.45, 0.45)
    ex.addrLabel:SetText("Address")
    ex.addrBox = WM():EditBox(ex.addr, 200, 20)
    ex.addrBox:EnableMouse(false)
    ex.addrIcon = ex.addr:CreateTexture(nil, "OVERLAY")
    ex.goBtn = WM():Button(ex.addr, "Go", 38, 20, function() end)
    -- task pane (the blue webview)
    ex.pane = CreateFrame("Frame", nil, c)
    ex.paneBg = ex.pane:CreateTexture(nil, "BACKGROUND")
    ex.paneBg:SetAllPoints(ex.pane)
    ex.paneBg:SetColorTexture(1, 1, 1, 1)
    if ex.paneBg.SetGradient and CreateColor then
        pcall(ex.paneBg.SetGradient, ex.paneBg, "VERTICAL", CC("6375d6"), CC("7ba2e7"))
    end
    ex.panels = {}
    -- main area
    ex.main = CreateFrame("Frame", nil, c)
    ex.mainBg = ex.main:CreateTexture(nil, "BACKGROUND")
    ex.mainBg:SetAllPoints(ex.main)
    Color(ex.mainBg, 1, 1, 1)
    ex.tiles, ex.heads = {}, {}
    return ex
end

local function Panel(ex, i)
    local p = ex.panels[i]
    if p then return p end
    p = CreateFrame("Frame", nil, ex.pane)
    p.head = p:CreateTexture(nil, "BACKGROUND")
    p.head:SetColorTexture(1, 1, 1, 1)
    if p.head.SetGradient and CreateColor then
        pcall(p.head.SetGradient, p.head, "HORIZONTAL", CreateColor(1, 1, 1, 1), CC("c6d3f7"))
    end
    p.body = p:CreateTexture(nil, "BACKGROUND")
    Color(p.body, Hex("d6dff7"))
    p.title = Text(p, 11, "bold", Hex("215dc6"))
    p.links = {}
    ex.panels[i] = p
    return p
end

local function LayoutExplorer(win, kind)
    local ex = win.ex
    local k = win.k or K()
    local def = FOLDERS[kind]
    local cw, ch = win:GetClientSize()
    local c = win.content
    -- address bar
    ex.addr:ClearAllPoints()
    ex.addr:SetPoint("TOPLEFT", c, "TOPLEFT", 0, 0)
    ex.addr:SetPoint("TOPRIGHT", c, "TOPRIGHT", 0, 0)
    ex.addr:SetHeight(26 * k)
    ex.addrLine:ClearAllPoints()
    ex.addrLine:SetPoint("BOTTOMLEFT", ex.addr, "BOTTOMLEFT", 0, 0)
    ex.addrLine:SetPoint("BOTTOMRIGHT", ex.addr, "BOTTOMRIGHT", 0, 0)
    ex.addrLine:SetHeight(k)
    ex.addrLabel:ClearAllPoints()
    ex.addrLabel:SetPoint("LEFT", ex.addr, "LEFT", 6 * k, 0)
    ex.addrBox:SetSizeXP(max(40, cw - 56 - 46), 20)
    ex.addrBox:ClearAllPoints()
    ex.addrBox:SetPoint("LEFT", ex.addr, "LEFT", 52 * k, 0)
    ex.addrBox:SetTextInsets(22 * k, 3 * k, 2 * k, 2 * k)
    ex.addrBox:SetText(def.title)
    ex.addrIcon:SetSize(16 * k, 16 * k)
    ex.addrIcon:ClearAllPoints()
    ex.addrIcon:SetPoint("LEFT", ex.addrBox, "LEFT", 3 * k, 0)
    WM().SetIconTexture(ex.addrIcon, SmallFromDesk(def.icon))
    ex.goBtn:ClearAllPoints()
    ex.goBtn:SetPoint("LEFT", ex.addrBox, "RIGHT", 4 * k, 0)
    -- task pane
    local paneW = (cw >= 420) and 180 or 0
    ex.pane:SetShown(paneW > 0)
    ex.pane:ClearAllPoints()
    ex.pane:SetPoint("TOPLEFT", c, "TOPLEFT", 0, -26 * k)
    ex.pane:SetPoint("BOTTOMLEFT", c, "BOTTOMLEFT", 0, 0)
    ex.pane:SetWidth(max(1, paneW * k))
    local py = 12
    local panelDefs = {}
    if def.tasks then panelDefs[#panelDefs + 1] = def.tasks end
    local other = { title = "Other Places" }
    for _, o in ipairs({ "mycomputer", "mydocs", "network", "control" }) do
        if o ~= kind then
            other[#other + 1] = { FOLDERS[o].title, function() Desktop:OpenFolder(o) end, icon = FOLDERS[o].icon }
        end
    end
    panelDefs[#panelDefs + 1] = other
    for i, pd in ipairs(panelDefs) do
        local p = Panel(ex, i)
        p:Show()
        local n = #pd
        local h = 25 + n * 18 + 8
        p:ClearAllPoints()
        p:SetPoint("TOPLEFT", ex.pane, "TOPLEFT", 12 * k, -py * k)
        p:SetSize((paneW - 24) * k, h * k)
        p.head:ClearAllPoints()
        p.head:SetPoint("TOPLEFT", p, "TOPLEFT", 0, 0)
        p.head:SetPoint("TOPRIGHT", p, "TOPRIGHT", 0, 0)
        p.head:SetHeight(25 * k)
        p.body:ClearAllPoints()
        p.body:SetPoint("TOPLEFT", p, "TOPLEFT", 0, -25 * k)
        p.body:SetPoint("BOTTOMRIGHT", p, "BOTTOMRIGHT", 0, 0)
        p.title:SetText(pd.title or "")
        p.title:ClearAllPoints()
        p.title:SetPoint("LEFT", p, "TOPLEFT", 12 * k, -12.5 * k)
        for j = 1, max(n, #p.links) do
            local l = p.links[j]
            if j <= n then
                if not l then
                    l = CreateFrame("Button", nil, p)
                    l.icon = l:CreateTexture(nil, "ARTWORK")
                    l.text = Text(l, 11, nil, Hex("215dc6"))
                    l:SetScript("OnEnter", function(self) self.text:SetTextColor(Hex("428eff")) end)
                    l:SetScript("OnLeave", function(self) self.text:SetTextColor(Hex("215dc6")) end)
                    l:SetScript("OnClick", function(self) if self.fn then safecall(self.fn) end end)
                    p.links[j] = l
                end
                local e = pd[j]
                l.fn = e[2]
                l:ClearAllPoints()
                l:SetPoint("TOPLEFT", p, "TOPLEFT", 10 * k, -(25 + 6 + (j - 1) * 18) * k)
                l:SetSize((paneW - 44) * k, 16 * k)
                l.icon:SetSize(16 * k, 16 * k)
                l.icon:ClearAllPoints()
                l.icon:SetPoint("LEFT", l, "LEFT", 0, 0)
                WM().SetIconTexture(l.icon, SmallFromDesk(e.icon or "app"))
                l.text:ClearAllPoints()
                l.text:SetPoint("LEFT", l, "LEFT", 20 * k, 0)
                l.text:SetPoint("RIGHT", l, "RIGHT", 0, 0)
                l.text:SetText(e[1])
                if not e[2] then l.text:SetTextColor(Hex("7f8fc6")) else l.text:SetTextColor(Hex("215dc6")) end
                l:Show()
            elseif l then
                l:Hide()
            end
        end
        py = py + h + 12
    end
    for i = #panelDefs + 1, #ex.panels do ex.panels[i]:Hide() end
    -- tiles
    ex.main:ClearAllPoints()
    ex.main:SetPoint("TOPLEFT", c, "TOPLEFT", paneW * k, -26 * k)
    ex.main:SetPoint("BOTTOMRIGHT", c, "BOTTOMRIGHT", 0, 0)
    local groups = safecall(def.groups) or {}
    local mainW = cw - paneW
    local tileW, tileH = 210, 58
    local perRow = max(1, floor((mainW - 20) / tileW))
    local y = 10
    local ti, hi = 0, 0
    win.selTile = nil
    for _, g in ipairs(groups) do
        hi = hi + 1
        local h = ex.heads[hi]
        if not h then
            h = CreateFrame("Frame", nil, ex.main)
            h.text = Text(h, 11, "bold", 0, 0, 0)
            h.line = h:CreateTexture(nil, "ARTWORK")
            h.line:SetColorTexture(1, 1, 1, 1)
            if h.line.SetGradient and CreateColor then
                pcall(h.line.SetGradient, h.line, "HORIZONTAL", CC("3d95ff"), CreateColor(1, 1, 1, 1))
            end
            ex.heads[hi] = h
        end
        h:Show()
        h:ClearAllPoints()
        h:SetPoint("TOPLEFT", ex.main, "TOPLEFT", 12 * k, -y * k)
        h:SetSize(max(1, (mainW - 30)) * k, 18 * k)
        h.text:SetText(g[1])
        h.text:ClearAllPoints()
        h.text:SetPoint("LEFT", h, "LEFT", 0, 0)
        h.line:ClearAllPoints()
        h.line:SetPoint("BOTTOMLEFT", h, "BOTTOMLEFT", 0, 0)
        h.line:SetSize(min(260, mainW - 30) * k, k)
        y = y + 26
        local list = g[2] or {}
        for i, it in ipairs(list) do
            ti = ti + 1
            local t = ex.tiles[ti]
            if not t then
                t = CreateFrame("Button", nil, ex.main)
                t.icon = t:CreateTexture(nil, "ARTWORK")
                t.hl = t:CreateTexture(nil, "BACKGROUND")
                Color(t.hl, Hex("316ac5"))
                t.name = Text(t, 11, nil, 0, 0, 0)
                t.sub = Text(t, 11, nil, 0.5, 0.5, 0.5)
                t:RegisterForClicks("LeftButtonUp")
                t:SetScript("OnClick", TileClick)
                ex.tiles[ti] = t
            end
            t.win, t.item = win, it
            local col, row = (i - 1) % perRow, floor((i - 1) / perRow)
            t:ClearAllPoints()
            t:SetPoint("TOPLEFT", ex.main, "TOPLEFT", (16 + col * tileW) * k, -(y + row * tileH) * k)
            t:SetSize((tileW - 10) * k, (tileH - 6) * k)
            t.icon:SetSize(48 * k, 48 * k)
            t.icon:ClearAllPoints()
            t.icon:SetPoint("LEFT", t, "LEFT", 0, 0)
            WM().SetIconTexture(t.icon, it.iconDef or SmallFromDesk(it.icon))
            t.icon:SetDesaturated(it.disabled and true or false)
            t.name:SetText(it.name or "")
            t.name:ClearAllPoints()
            t.name:SetPoint("TOPLEFT", t, "TOPLEFT", 54 * k, -10 * k)
            t.name:SetPoint("RIGHT", t, "RIGHT", 0, 0)
            t.name:SetTextColor(0, 0, 0, 1)
            t.sub:SetText(it.sub or "")
            t.sub:ClearAllPoints()
            t.sub:SetPoint("TOPLEFT", t.name, "BOTTOMLEFT", 0, -2 * k)
            t.sub:SetPoint("RIGHT", t, "RIGHT", 0, 0)
            t.hl:ClearAllPoints()
            t.hl:SetPoint("TOPLEFT", t.name, "TOPLEFT", -2 * k, k)
            t.hl:SetPoint("BOTTOMRIGHT", t.name, "BOTTOMRIGHT", 2 * k, -k)
            t.hl:Hide()
            t:Show()
        end
        y = y + max(1, floor((#list - 1) / perRow) + 1) * tileH + 8
    end
    for i = ti + 1, #ex.tiles do ex.tiles[i]:Hide() end
    for i = hi + 1, #ex.heads do ex.heads[i]:Hide() end
end

function Desktop:OpenFolder(kind)
    local wm = WM()
    if not wm then return end
    local def = FOLDERS[kind]
    if not def then return end
    -- XP opens folders in the same window ("Open each folder in the same window")
    local win = explorers.main
    if not win then
        win = wm:CreateWindow{ id = "explorer", title = def.title, w = 640, h = 460, minW = 300, minH = 200,
            icon = SmallFromDesk(def.icon),
            onResize = function(w) if w.kind then LayoutExplorer(w, w.kind) end end }
        explorers.main = win
        local function Up() local d = FOLDERS[win.kind]; if d and d.parent then Desktop:OpenFolder(d.parent) end end
        wm:MenuBar(win, {
            { "File", { { "Close", function() win:Close() end } } },
            { "Edit", { { "Select All", nil, disabled = true } } },
            { "View", { { "Tiles", nil, radio = true, checked = true }, { "Icons", nil, disabled = true },
                        { "List", nil, disabled = true }, { "Details", nil, disabled = true }, "-",
                        { "Refresh", function() if win.kind then LayoutExplorer(win, win.kind) end end } } },
            { "Favorites", { { "Add to Favorites...", nil, disabled = true } } },
            { "Tools", { { "Folder Options...", nil, disabled = true } } },
            { "Help", { { "About Windows", function() Desktop:About() end } } },
        })
        win.Up = Up
        BuildExplorer(win)
    end
    win.kind = kind
    win:SetTitle(def.title)
    win:SetIcon(SmallFromDesk(def.icon))
    if win:IsOpen() then
        LayoutExplorer(win, kind)
        win:Focus()
    else
        win:Open()
    end
    return win
end

---------------------------------------------------------------------------------------------------
-- System Properties / About Windows
---------------------------------------------------------------------------------------------------
function Desktop:SystemProperties()
    local wm = WM()
    if not wm then return end
    local lines = "System:\n    Microsoft Windows XP\n    Professional\n    Version 2002\n    Service Pack 2\n\n" ..
        "Registered to:\n    " .. PlayerName() .. "\n\nComputer:\n    Intel(R) Pentium(R) 4 CPU 2.80GHz\n    512 MB of RAM"
    wm:MessageBox("System Properties", lines, "info", { "OK" })
end

function Desktop:About()
    local wm = WM()
    if not wm then return end
    wm:MessageBox("About Windows", "Microsoft (R) Windows\nVersion 5.1 (Build 2600.xpsp_sp2_rtm.040803-2158 : Service Pack 2)\n" ..
        "Copyright (C) 1985-2001 Microsoft Corporation\n\nThis product is licensed to:\n" .. PlayerName(), "info", { "OK" })
end

---------------------------------------------------------------------------------------------------
-- Display Properties (desk.cpl): Themes / Desktop / Screen Saver / Appearance / Settings
---------------------------------------------------------------------------------------------------
local dp
local TABS = { "Themes", "Desktop", "Screen Saver", "Appearance", "Settings" }
local SAVERS = { { "off", "(None)" }, { "starfield", "Starfield" }, { "mystify", "Mystify" }, { "logo", "Windows XP" } }

local function Edge4(f, r, g, b)
    local e = {}
    for i = 1, 4 do e[i] = f:CreateTexture(nil, "BORDER"); e[i]:SetColorTexture(r, g, b, 1) end
    return e
end

local function DPLayout()
    if not dp then return end
    local win = dp.win
    local k = win.k or K()
    local c = win.content
    local wm = WM()
    -- tab strip
    local x = 6
    for i, t in ipairs(dp.tabs) do
        local sel = (dp.tab == i)
        local tw = (t.text:GetStringWidth() or 0) / k + 14
        t:ClearAllPoints()
        t:SetPoint("BOTTOMLEFT", c, "TOPLEFT", (x - (sel and 2 or 0)) * k, -(sel and 28 or 27) * k)
        t:SetSize((tw + (sel and 4 or 0)) * k, (sel and 21 or 18) * k)
        t:SetFrameLevel(dp.page:GetFrameLevel() + (sel and 2 or 0))
        t.bg:SetColorTexture(1, 1, 1, 1)
        if t.bg.SetGradient and CreateColor then
            if sel then
                pcall(t.bg.SetGradient, t.bg, "VERTICAL", CC("fcfcfe"), CC("fcfcfe"))
            else
                pcall(t.bg.SetGradient, t.bg, "VERTICAL", CC("ecebe6"), CreateColor(1, 1, 1, 1))
            end
        end
        WM().EdgesLayout(t.edges, t, k)
        t.edges[2]:SetShown(not sel)
        t.top:SetShown(sel)
        t.top:ClearAllPoints()
        t.top:SetPoint("TOPLEFT", t, "TOPLEFT", k, 0)
        t.top:SetPoint("TOPRIGHT", t, "TOPRIGHT", -k, 0)
        t.top:SetHeight(3 * k)
        t.text:ClearAllPoints()
        t.text:SetPoint("CENTER", t, "CENTER", 0, sel and k or 0)
        x = x + tw
    end
    -- page
    dp.page:ClearAllPoints()
    dp.page:SetPoint("TOPLEFT", c, "TOPLEFT", 6 * k, -28 * k)
    dp.page:SetPoint("BOTTOMRIGHT", c, "BOTTOMRIGHT", -6 * k, 40 * k)
    WM().EdgesLayout(dp.pageEdges, dp.page, k)
    for i, pg in ipairs(dp.pages) do pg:SetShown(dp.tab == i) end
    -- buttons
    dp.apply:ClearAllPoints()
    dp.apply:SetPoint("BOTTOMRIGHT", c, "BOTTOMRIGHT", -6 * k, 8 * k)
    dp.cancel:ClearAllPoints()
    dp.cancel:SetPoint("RIGHT", dp.apply, "LEFT", -6 * k, 0)
    dp.ok:ClearAllPoints()
    dp.ok:SetPoint("RIGHT", dp.cancel, "LEFT", -6 * k, 0)
    -- desktop page
    local p = dp.pages[2]
    dp.mon:ClearAllPoints()
    dp.mon:SetPoint("TOP", p, "TOP", 0, -14 * k)
    dp.mon:SetSize(184 * k, 170 * k)
    dp.monCase:ClearAllPoints()
    dp.monCase:SetPoint("TOPLEFT", dp.mon, "TOPLEFT", 0, 0)
    dp.monCase:SetSize(184 * k, 140 * k)
    dp.prev:ClearAllPoints()
    dp.prev:SetPoint("TOPLEFT", dp.mon, "TOPLEFT", 16 * k, -14 * k)
    dp.prev:SetSize(152 * k, 112 * k)
    dp.prevBg:SetAllPoints(dp.prev)
    dp.monStand:ClearAllPoints()
    dp.monStand:SetPoint("TOP", dp.monCase, "BOTTOM", 0, 0)
    dp.monStand:SetSize(60 * k, 12 * k)
    dp.monBase:ClearAllPoints()
    dp.monBase:SetPoint("TOP", dp.monStand, "BOTTOM", 0, 0)
    dp.monBase:SetSize(110 * k, 8 * k)
    dp.bgLabel:ClearAllPoints()
    dp.bgLabel:SetPoint("TOPLEFT", p, "TOPLEFT", 12 * k, -190 * k)
    dp.list:ClearAllPoints()
    dp.list:SetPoint("TOPLEFT", p, "TOPLEFT", 12 * k, -205 * k)
    dp.list:SetSize(230 * k, 100 * k)
    WM().EdgesLayout(dp.listEdges, dp.list, k)
    dp.scroll:ClearAllPoints()
    dp.scroll:SetPoint("TOPLEFT", dp.list, "TOPLEFT", k, -k)
    dp.scroll:SetPoint("BOTTOMRIGHT", dp.list, "BOTTOMRIGHT", -k, k)
    local rowH = 17
    for i, r in ipairs(dp.rows) do
        r:ClearAllPoints()
        r:SetPoint("TOPLEFT", dp.child, "TOPLEFT", 0, -(i - 1) * rowH * k)
        r:SetPoint("RIGHT", dp.child, "RIGHT", 0, 0)
        r:SetHeight(rowH * k)
        r.icon:SetSize(16 * k, 16 * k)
        r.icon:ClearAllPoints()
        r.icon:SetPoint("LEFT", r, "LEFT", 2 * k, 0)
        r.text:ClearAllPoints()
        r.text:SetPoint("LEFT", r, "LEFT", 22 * k, 0)
        local sel = (dp.pick == r.key)
        r.hl:SetShown(sel)
        r.text:SetTextColor(sel and 1 or 0, sel and 1 or 0, sel and 1 or 0, 1)
    end
    dp.child:SetHeight(#dp.rows * rowH * k)
    dp.scroll:UpdateBar()
    dp.browse:ClearAllPoints()
    dp.browse:SetPoint("TOPLEFT", dp.list, "TOPRIGHT", 10 * k, 0)
    dp.posLabel:ClearAllPoints()
    dp.posLabel:SetPoint("TOPLEFT", dp.browse, "BOTTOMLEFT", 0, -10 * k)
    dp.posBtn:ClearAllPoints()
    dp.posBtn:SetPoint("TOPLEFT", dp.posLabel, "BOTTOMLEFT", 0, -3 * k)
    dp.custom:ClearAllPoints()
    dp.custom:SetPoint("BOTTOMLEFT", p, "BOTTOMLEFT", 12 * k, 10 * k)
    -- preview wallpaper
    if dp.pick == "none" then
        dp.prevTex:Hide()
    else
        dp.prevTex:SetTexture(WallPath(dp.pick))
        dp.prevTex:Show()
    end
    dp.prevTex:SetAllPoints(dp.prev)
    dp.posBtn:SetText(({ stretch = "Stretch", center = "Center", tile = "Tile" })[dp.pos] or "Stretch")
    -- screen saver page
    local sp = dp.pages[3]
    dp.ssLabel:ClearAllPoints()
    dp.ssLabel:SetPoint("TOPLEFT", sp, "TOPLEFT", 14 * k, -200 * k)
    dp.ssBtn:ClearAllPoints()
    dp.ssBtn:SetPoint("TOPLEFT", dp.ssLabel, "BOTTOMLEFT", 0, -4 * k)
    dp.ssPreviewText:ClearAllPoints()
    dp.ssPreviewText:SetPoint("TOP", sp, "TOP", 0, -80 * k)
    dp.powerBtn:ClearAllPoints()
    dp.powerBtn:SetPoint("BOTTOMRIGHT", sp, "BOTTOMRIGHT", -12 * k, 12 * k)
    dp.powerLabel:ClearAllPoints()
    dp.powerLabel:SetPoint("BOTTOMLEFT", sp, "BOTTOMLEFT", 14 * k, 18 * k)
    dp.powerLabel:SetPoint("RIGHT", dp.powerBtn, "LEFT", -8 * k, 0)
    local sv = ns.db and ns.db.screensaver or "starfield"
    local name = "(None)"
    for _, s in ipairs(SAVERS) do if s[1] == (dp.saver or sv) then name = s[2] end end
    dp.ssBtn:SetText(name)
    -- static pages
    for i, fs in pairs(dp.statics) do
        fs:ClearAllPoints()
        fs:SetPoint("TOPLEFT", dp.pages[i], "TOPLEFT", 14 * k, -16 * k)
        fs:SetWidth((win.w - 50) * k)
    end
    dp.advBtn:ClearAllPoints()
    dp.advBtn:SetPoint("BOTTOMRIGHT", dp.pages[5], "BOTTOMRIGHT", -12 * k, 12 * k)
end

local function DPApply()
    local db = SDB()
    if db then
        db.wallpaper = dp.pick
        db.wallPos = dp.pos
    end
    if dp.saver and ns.Set then pcall(ns.Set, ns, "screensaver", dp.saver) end
    ApplyWallpaper()
end

function Desktop:DisplayProperties(tab)
    local wm = WM()
    if not wm then return end
    if not dp then
        dp = {}
        local win = wm:CreateWindow{ id = "desk.cpl", title = "Display Properties", w = 404, h = 448,
            resizable = false, maximizable = false, minimizable = false, taskbar = true,
            icon = SmallFromDesk("display"), onResize = function() DPLayout() end,
            help = function()
                wm:MessageBox("Display Properties", "Pick a background picture for your desktop, then click Apply or OK.", "info", { "OK" })
            end }
        dp.win = win
        local c = win.content
        dp.page = CreateFrame("Frame", nil, c)
        local pbg = dp.page:CreateTexture(nil, "BACKGROUND")
        pbg:SetAllPoints(dp.page)
        Color(pbg, Hex("fcfcfe"))
        dp.pageEdges = Edge4(dp.page, Hex("919b9c"))
        dp.tabs, dp.pages = {}, {}
        for i, name in ipairs(TABS) do
            local t = CreateFrame("Button", nil, c)
            t.bg = t:CreateTexture(nil, "BACKGROUND")
            t.bg:SetAllPoints(t)
            t.edges = Edge4(t, Hex("919b9c"))
            t.top = t:CreateTexture(nil, "ARTWORK")
            t.top:SetColorTexture(1, 1, 1, 1)
            if t.top.SetGradient and CreateColor then
                pcall(t.top.SetGradient, t.top, "VERTICAL", CC("e68b2c"), CC("ffc73c"))
            end
            t.text = Text(t, 11, nil, 0, 0, 0)
            t.text:SetText(name)
            t:SetScript("OnClick", function() dp.tab = i; DPLayout() end)
            dp.tabs[i] = t
            local pg = CreateFrame("Frame", nil, dp.page)
            pg:SetAllPoints(dp.page)
            dp.pages[i] = pg
        end
        -- Desktop page
        local p = dp.pages[2]
        dp.mon = CreateFrame("Frame", nil, p)
        dp.monCase = dp.mon:CreateTexture(nil, "BACKGROUND")
        Color(dp.monCase, Hex("d8d4c4"))
        dp.monStand = dp.mon:CreateTexture(nil, "BACKGROUND")
        Color(dp.monStand, Hex("bdb8a6"))
        dp.monBase = dp.mon:CreateTexture(nil, "BACKGROUND")
        Color(dp.monBase, Hex("a9a493"))
        dp.prev = CreateFrame("Frame", nil, dp.mon)
        dp.prevBg = dp.prev:CreateTexture(nil, "BACKGROUND")
        Color(dp.prevBg, Hex("004e98"))
        dp.prevTex = dp.prev:CreateTexture(nil, "ARTWORK")
        dp.bgLabel = Text(p, 11, nil, 0, 0, 0)
        dp.bgLabel:SetText("Background:")
        dp.list = CreateFrame("Frame", nil, p)
        local lbg = dp.list:CreateTexture(nil, "BACKGROUND")
        lbg:SetAllPoints(dp.list)
        Color(lbg, 1, 1, 1)
        dp.listEdges = Edge4(dp.list, Hex("7f9db9"))
        dp.scroll, dp.child = wm:ScrollArea(dp.list)
        dp.rows = {}
        local entries = { { "none", "(None)" } }
        for _, w in ipairs(WALLPAPERS) do entries[#entries + 1] = w end
        for i, e in ipairs(entries) do
            local r = CreateFrame("Button", nil, dp.child)
            r.key = e[1]
            r.hl = r:CreateTexture(nil, "BACKGROUND")
            r.hl:SetAllPoints(r)
            Color(r.hl, Hex("316ac5"))
            r.icon = r:CreateTexture(nil, "ARTWORK")
            wm.SetIconTexture(r.icon, e[1] == "none" and SmallFromDesk("app") or SmallFromDesk("mypictures"))
            r.text = Text(r, 11, nil, 0, 0, 0)
            r.text:SetText(e[2])
            r:SetScript("OnClick", function() dp.pick = r.key; DPLayout() end)
            dp.rows[i] = r
        end
        dp.browse = wm:Button(p, "Browse...", 75, 23, function()
            wm:MessageBox("Browse", "Only the wallpapers that come with Windows XP are available.", "info", { "OK" })
        end)
        dp.posLabel = Text(p, 11, nil, 0, 0, 0)
        dp.posLabel:SetText("Position:")
        dp.posBtn = wm:Button(p, "Stretch", 75, 23, function()
            dp.pos = (dp.pos == "stretch") and "center" or ((dp.pos == "center") and "tile" or "stretch")
            DPLayout()
        end)
        dp.custom = wm:Button(p, "Customize Desktop...", 130, 23, function() Desktop:DesktopMenu() end)
        -- Screen Saver page
        local sp = dp.pages[3]
        dp.ssPreviewText = Text(sp, 11, nil, 0.3, 0.3, 0.3)
        dp.ssPreviewText:SetText("The screen saver starts while you are away (AFK).")
        dp.ssLabel = Text(sp, 11, nil, 0, 0, 0)
        dp.ssLabel:SetText("Screen saver")
        dp.ssBtn = wm:Button(sp, "Starfield", 150, 23, function()
            local cur = dp.saver or (ns.db and ns.db.screensaver) or "starfield"
            local idx = 1
            for i, s in ipairs(SAVERS) do if s[1] == cur then idx = i end end
            dp.saver = SAVERS[idx % #SAVERS + 1][1]
            DPLayout()
        end)
        dp.powerLabel = Text(sp, 11, nil, 0, 0, 0)
        dp.powerLabel:SetText("Monitor power: to adjust monitor power settings and save energy, click Power.")
        if dp.powerLabel.SetWordWrap then dp.powerLabel:SetWordWrap(true) end
        dp.powerBtn = wm:Button(sp, "Power...", 75, 23, function() if ns.OSD and ns.OSD.Toggle then ns.OSD:Toggle(true) end end)
        -- static pages
        dp.statics = {}
        local st = {
            [1] = "A theme is a background plus a set of sounds, icons, and other elements to help you personalize your computer with one click.\n\nTheme:  Windows XP",
            [4] = "Windows and buttons:\n    Windows XP style\n\nColor scheme:\n    Default (blue)\n\nFont size:\n    Normal",
            [5] = "Display:\n    Plug and Play Monitor on RetroCRT Tube\n\nScreen resolution:  1024 by 768 pixels\nColor quality:  Highest (32 bit)\n\nThe tube, its geometry and its power button are adjusted on the monitor itself (Advanced).",
        }
        for i, s in pairs(st) do
            local fs = Text(dp.pages[i], 11, nil, 0, 0, 0)
            if fs.SetWordWrap then fs:SetWordWrap(true) end
            fs:SetJustifyV("TOP")
            fs:SetText(s)
            dp.statics[i] = fs
        end
        dp.advBtn = wm:Button(dp.pages[5], "Advanced", 75, 23, function() if ns.OSD and ns.OSD.Toggle then ns.OSD:Toggle(true) end end)
        dp.ok = wm:Button(c, "OK", 75, 23, function() DPApply(); win:Close() end)
        dp.ok:SetDefault(true)
        dp.cancel = wm:Button(c, "Cancel", 75, 23, function() win:Close() end)
        dp.apply = wm:Button(c, "Apply", 75, 23, function() DPApply() end)
    end
    local db = SDB()
    dp.pick = (db and db.wallpaper) or "bliss"
    dp.pos = (db and db.wallPos) or "stretch"
    dp.saver = nil
    dp.tab = tab or 2
    dp.win:Open()
    dp.win:Center()
    DPLayout()
    return dp.win
end

---------------------------------------------------------------------------------------------------
-- show / hide with the game's "minimize"
---------------------------------------------------------------------------------------------------
function Desktop:SetShown(on)
    if not Build() then return end
    if on then
        self:Refresh()
        layer:Show()
    else
        Select(nil)
        layer:Hide()
    end
end

function Desktop:IsShown() return layer and layer:IsShown() or false end

-- apps for the Run box / Start menu
local function RegisterApps()
    local wm = WM()
    if not wm then return end
    wm:RegisterApp{ id = "explorer", name = "Windows Explorer", icon = SmallFromDesk("mycomputer"),
                    launch = function(arg) Desktop:OpenFolder(FOLDERS[arg or ""] and arg or "mycomputer") end }
    wm:RegisterApp{ id = "control", name = "Control Panel", icon = SmallFromDesk("control"),
                    launch = function() Desktop:OpenFolder("control") end }
    wm:RegisterApp{ id = "desk.cpl", name = "Display Properties", icon = SmallFromDesk("display"),
                    launch = function() Desktop:DisplayProperties() end }
    wm:RegisterApp{ id = "winver", name = "About Windows", icon = SmallFromDesk("app"), launch = function() Desktop:About() end }
end
RegisterApps()

ns.RegisterCallback("SHELL_DESKTOP", function(on) Desktop:SetShown(on) end)
ns.RegisterCallback("SHELL_LAYOUT", function()
    if layer and layer:IsShown() then Desktop:Refresh() end
end)
ns.RegisterCallback("SHELL_APPS", function()
    if layer and layer:IsShown() then Desktop:Refresh() end
end)
ns.RegisterCallback("INIT", function() Build() end)

-- a pull in the game world always wins: entering combat restores the game
do
    local ev = CreateFrame("Frame")
    pcall(ev.RegisterEvent, ev, "PLAYER_REGEN_DISABLED")
    ev:SetScript("OnEvent", function()
        local wm = WM()
        if wm and wm:IsDesktopShown() then
            local ok, err = pcall(wm.ShowDesktop, wm, false)
            if not ok then report(err) end
        end
    end)
end
