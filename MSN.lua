--[[ RetroCRT - MSN.lua
     MSN Messenger 7.5 on the XP desktop: the contact list window, your status, the "has just
     signed in" toasts, the tray icon and the replacement of the game's friends list.
     Conversations (whisper routing, chat windows, nudges) live in MSNChat.lua.

     * Contact list: blue header with your display picture (player portrait), name, status menu
       (Online / Busy / Be Right Back / Away / On The Phone / Out To Lunch / Appear Offline; Busy ->
       /dnd, the away kinds -> /afk with the status as the message; /afk or /dnd typed in the game
       and the game's own auto-AFK update the MSN status), personal message (also your Battle.net
       broadcast), the game's mail as the Hotmail envelope; groups "Battle.net (online/total)",
       "Online (n)", "Offline (n)", "Blocked (n)" (the ignore list), all collapsible. Each contact
       shows the MSN buddy icon of its status and the WoW details as its personal message.
       Double-click = conversation; right-click = Send an Instant Message, Invite to Group, View
       Profile, Set Note, Block / Unblock, Delete Contact (XP confirm box); "Add a Contact" wizard.
       Data: C_FriendList (old globals as fallback), Battle.net via BNGetNumFriends +
       C_BattleNet.GetFriendAccountInfo, ignore list via C_FriendList.GetIgnoreName.
     * Friends list replacement (setting db.msnFriends, "MSN FRIENDS LIST"):
       - every key bound to TOGGLESOCIAL (O) gets an override binding (owner = a private frame,
         priority) that clicks the button RetroCRT_MSNToggle -> MSN opens / closes. Override
         bindings can only change out of combat: changes made in combat are queued for
         PLAYER_REGEN_ENABLED; re-applied on UPDATE_BINDINGS (only when the key set changed, so our
         own SetOverrideBinding* never loops); ClearOverrideBindings when the setting goes off.
         Overrides never touch the user's saved bindings and taint nothing.
       - any other way the Friends tab opens (the chat "social" button, /friends, the micro menu,
         other add-ons) is caught by FriendsFrame:HookScript("OnShow"): a post-hook (no secure
         function is replaced or hooked), which on the next frame calls HideUIPanel(FriendsFrame)
         (the panel manager's own path, so its bookkeeping stays right; FriendsFrame is not a
         protected frame, so this also works in combat) and opens MSN. Only the Friends tab is
         redirected: the Who / Raid / Quick Join tabs open normally (e.g. /who results), and
         "File > Show WoW Friends List" opens the real one once. The hook is a no-op while the
         setting is off.
     * Toasts: own frames (bottom right of the picture, slide up from behind the taskbar,
       levels 8730-8749), "<Name> has just signed in." + msn_online on a friend sign-in (diffs of
       the friend lists; nothing during the first load), message toasts for MSNChat.
     * Windows / menus come from WM.lua (ns.WM); without it MSN stays dormant.
     Media: Media/msn_ui/emo/signin/dp/swoosh.tga + msn_*.ogg (tools/build_msn_assets.py,
     tools/msn_src) - MSN Messenger's own art and sounds (Microsoft), personal use only.
     Sizes are XP pixels x k (the window's root units per XP pixel). ]]

local ADDON, ns = ...

local MSN = {}
ns.MSN = MSN

local floor, max, min, abs, sin, cos, pi = math.floor, math.max, math.min, math.abs, math.sin, math.cos, math.pi
local tonumber, tostring, type, pairs, ipairs, select, pcall = tonumber, tostring, type, pairs, ipairs, select, pcall
local tinsert, tremove, tsort, concat, wipe = table.insert, table.remove, table.sort, table.concat, wipe

local MEDIA = ns.MEDIA or "Interface\\AddOns\\RetroCRT\\Media\\"
local FONT = MEDIA .. "xp_font\\tahoma.ttf"
local FONT_B = MEDIA .. "xp_font\\tahomabd.ttf"
local UI_TEX = MEDIA .. "msn_ui"
MSN.UI_TEX = UI_TEX
MSN.EMO_TEX = MEDIA .. "msn_emo"

local MENU_LEVEL = 8650          -- popup menus (above every WM window, under the taskbar 8700)
local TOAST_LEVEL = 8730         -- 8730-8749

---------------------------------------------------------------------------------------------------
-- atlas: texel rects { x, y, w, h [, sheet] } - msn_ui.tga rects are printed by
-- `tools/build_msn_assets.py --lua` (keep in sync after changing UI_ROWS there)
---------------------------------------------------------------------------------------------------
local SHEETS = {
    ui = { UI_TEX, 512, 256 },
    dp = { MEDIA .. "msn_dp", 256, 256 },
    wow = { MEDIA .. "xp_wow", 32, 32 },
}
local ATLAS = {
    st_online = { 0, 0, 16, 16 }, st_offline = { 17, 0, 16, 16 }, st_busy = { 34, 0, 16, 16 },
    st_away = { 51, 0, 16, 16 }, st_blocked = { 68, 0, 16, 16 }, st_blockedoff = { 85, 0, 16, 16 },
    st_phone = { 102, 0, 16, 16 }, st_mobile = { 119, 0, 15, 16 }, w_conv = { 135, 0, 16, 16 },
    w_msn = { 152, 0, 16, 16 }, tray_online = { 169, 0, 16, 16 }, tray_offline = { 186, 0, 16, 16 },
    tray_busy = { 203, 0, 16, 16 }, tray_away = { 220, 0, 16, 16 }, i_butterfly = { 237, 0, 18, 16 },
    i_emo = { 256, 0, 16, 16 }, i_wink = { 273, 0, 16, 16 }, i_voice = { 290, 0, 16, 16 },
    i_bg = { 307, 0, 16, 16 }, i_font = { 324, 0, 17, 16 }, i_gift = { 342, 0, 18, 17 },
    i_nudge = { 361, 0, 24, 16 }, i_add = { 386, 0, 20, 20 },
    i_check = { 0, 21, 16, 16 }, i_dot = { 17, 21, 16, 16 }, a_down = { 34, 21, 16, 16 },
    a_right = { 51, 21, 16, 16 }, a_up = { 68, 21, 16, 16 }, a_sdown = { 85, 21, 16, 16 },
    a_open = { 102, 21, 11, 11 }, a_closed = { 114, 21, 11, 11 }, a_close = { 126, 21, 13, 13 },
    a_close_hot = { 140, 21, 13, 13 }, t_block = { 154, 21, 13, 13 }, x_expand_down = { 168, 21, 18, 18 },
    x_expand_up = { 187, 21, 18, 18 }, i_im = { 206, 21, 16, 16 }, i_mail = { 223, 21, 16, 16 },
    i_file = { 240, 21, 17, 16 }, i_today = { 258, 21, 18, 16 }, i_contacts = { 277, 21, 16, 16 },
    logo_small = { 294, 21, 50, 21 },
    t_invite = { 0, 44, 32, 29 }, t_files = { 33, 44, 31, 29 }, t_webcam = { 65, 44, 45, 29 },
    t_audio = { 111, 44, 28, 27 }, t_activities = { 140, 44, 32, 29 }, t_games = { 173, 44, 32, 29 },
    t_mail = { 206, 44, 29, 29 }, toast_online = { 236, 44, 32, 45 }, toast_mail = { 269, 44, 32, 45 },
    toast_bell = { 302, 44, 32, 45 }, dp_frame = { 335, 44, 47, 45 },
    banner = { 0, 92, 237, 50 }, butterfly = { 238, 92, 75, 69 }, send_normal = { 314, 92, 58, 32 },
    send_hot = { 373, 92, 58, 32 },
    -- display pictures (msn_dp.tga, 96x96 on a 128 grid) and the WoW icon (xp_wow.tga)
    dp_default = { 0, 0, 96, 96, "dp" }, dp_chess = { 128, 0, 96, 96, "dp" },
    dp_dog = { 0, 128, 96, 96, "dp" }, dp_duck = { 128, 128, 96, 96, "dp" },
    i_wow = { 0, 0, 32, 32, "wow" },
}
-- aliases for statuses without their own MSN art
ATLAS.st_brb, ATLAS.st_lunch = ATLAS.st_away, ATLAS.st_away
MSN.ATLAS = ATLAS

local function Coords(name)
    local a = ATLAS[name]
    if not a then return nil end
    local s = SHEETS[a[5] or "ui"]
    return s[1], a[1] / s[2], (a[1] + a[3]) / s[2], a[2] / s[3], (a[2] + a[4]) / s[3]
end

function MSN.SetIcon(tex, name)
    local file, l, r, t, b = Coords(name)
    if not file then return end
    tex:SetTexture(file)
    tex:SetTexCoord(l, r, t, b)
end

function MSN.IconSpec(name)
    local file, l, r, t, b = Coords(name)
    return { file, l, r, t, b }
end

-- msn_signin.tga: 32 frames of 48x36 on a 49x36 grid, 5 per row
function MSN.SigninFrame(tex, i)
    i = (i or 0) % 32
    local x, y = (i % 5) * 49, floor(i / 5) * 36
    tex:SetTexCoord(x / 256, (x + 48) / 256, y / 256, (y + 36) / 256)
end

function MSN.IconSize(name)
    local a = ATLAS[name]
    if not a then return 16, 16 end
    return a[3], a[4]
end

---------------------------------------------------------------------------------------------------
-- small helpers
---------------------------------------------------------------------------------------------------
local issecret = _G.issecretvalue
-- true when v is a secret value (or when the check itself fails: treat it as untouchable)
local function IsSecret(v)
    if v == nil or not issecret then return false end
    local ok, r = pcall(issecret, v)
    if not ok then return true end
    return r and true or false
end
MSN.IsSecret = IsSecret

-- a plain, readable string or nil
local function Str(v)
    if v == nil or IsSecret(v) or type(v) ~= "string" then return nil end
    return v
end
MSN.Str = Str

local function Num(v)
    if v == nil or IsSecret(v) then return nil end
    return tonumber(v)
end
MSN.Num = Num

local function Call(fn, ...)
    if type(fn) ~= "function" then return false end
    return pcall(fn, ...)
end
MSN.Call = Call

local function Report(err)
    if ns.ReportError then ns.ReportError(err) end
end
MSN.Report = Report

local function SafeRun(fn, ...)
    local ok, err = pcall(fn, ...)
    if not ok then Report(err) end
    return ok
end
MSN.SafeRun = SafeRun

local function Hex(h)
    return tonumber(h:sub(1, 2), 16) / 255, tonumber(h:sub(3, 4), 16) / 255, tonumber(h:sub(5, 6), 16) / 255
end
MSN.Hex = Hex

local badFont = {}
-- size in XP px, k = root units per XP px; always leaves the FontString / EditBox with a font
local function Font(fs, size, bold, k)
    local file = bold and FONT_B or FONT
    local px = (size or 11) * (k or MSN.k or 1)
    if px < 1 then px = 1 end
    if not badFont[file] then
        local ok, res = pcall(fs.SetFont, fs, file, px, "")
        if ok and res ~= false and fs:GetFont() then return end
        badFont[file] = true
    end
    local ok, res = pcall(fs.SetFont, fs, "Fonts\\ARIALN.TTF", px, "")
    if not (ok and res ~= false and fs:GetFont()) then
        pcall(fs.SetFont, fs, STANDARD_TEXT_FONT or "Fonts\\FRIZQT__.TTF", px, "")
    end
end
MSN.Font = Font

local function FS(parent, layer, size, bold, color, k)
    local fs = parent:CreateFontString(nil, layer or "OVERLAY")
    Font(fs, size, bold, k)
    fs:SetShadowOffset(0, 0)
    fs:SetJustifyH("LEFT")
    if fs.SetJustifyV then fs:SetJustifyV("TOP") end
    if color then fs:SetTextColor(color[1], color[2], color[3], color[4] or 1) else fs:SetTextColor(0, 0, 0, 1) end
    fs.size, fs.bold = size, bold
    return fs
end
MSN.FS = FS

local function Rect(parent, layer, sub, r, g, b, a)
    local t = parent:CreateTexture(nil, layer or "BACKGROUND", nil, sub or 0)
    t:SetColorTexture(r or 1, g or 1, b or 1, a or 1)
    return t
end
MSN.Rect = Rect

-- vertical gradient: top color -> bottom color (hex strings)
local function Grad(tex, top, bottom, horizontal)
    tex:SetColorTexture(1, 1, 1, 1)
    local r1, g1, b1 = Hex(top)
    local r2, g2, b2 = Hex(bottom)
    if CreateColor and tex.SetGradient then
        local ok = pcall(tex.SetGradient, tex, horizontal and "HORIZONTAL" or "VERTICAL",
            horizontal and CreateColor(r1, g1, b1, 1) or CreateColor(r2, g2, b2, 1),
            horizontal and CreateColor(r2, g2, b2, 1) or CreateColor(r1, g1, b1, 1))
        if ok then return end
    end
    tex:SetColorTexture((r1 + r2) / 2, (g1 + g2) / 2, (b1 + b2) / 2, 1)
end
MSN.Grad = Grad

-- 1-unit frame around a frame: edges = { top, bottom, left, right }
local function Border(parent, layer, hex, sub)
    local r, g, b = Hex(hex)
    local e = {}
    for i = 1, 4 do e[i] = Rect(parent, layer or "BORDER", sub or 0, r, g, b, 1) end
    return e
end
MSN.Border = Border

local function PlaceBorder(e, owner, th)
    local t, b, l, r = e[1], e[2], e[3], e[4]
    t:ClearAllPoints(); t:SetPoint("TOPLEFT", owner); t:SetPoint("TOPRIGHT", owner); t:SetHeight(th)
    b:ClearAllPoints(); b:SetPoint("BOTTOMLEFT", owner); b:SetPoint("BOTTOMRIGHT", owner); b:SetHeight(th)
    l:ClearAllPoints(); l:SetPoint("TOPLEFT", owner); l:SetPoint("BOTTOMLEFT", owner); l:SetWidth(th)
    r:ClearAllPoints(); r:SetPoint("TOPRIGHT", owner); r:SetPoint("BOTTOMRIGHT", owner); r:SetWidth(th)
end
MSN.PlaceBorder = PlaceBorder

-- one XP pixel in root units, never below one physical pixel
local function One(k)
    local px = ns.layout and ns.layout.px or 0.5
    return max(px, (k or 1) * 0.5) >= (k or 1) and (k or 1) or max(px, k or 1)
end
MSN.One = One

local function Tip(owner, text, right)
    owner.tip, owner.tipRight = text, right
    owner:HookScript("OnEnter", function(self)
        if self.tip and ns.Taskbar and ns.Taskbar.ShowTipFor then ns.Taskbar.ShowTipFor(self) end
    end)
    owner:HookScript("OnLeave", function()
        if ns.Taskbar and ns.Taskbar.HideTip then ns.Taskbar.HideTip() end
    end)
end
MSN.Tip = Tip

local function Clock(t)
    t = t or time()
    local ok, mil = false, false
    if GetCVarBool then ok, mil = pcall(GetCVarBool, "timeMgrUseMilitaryTime") end
    if ok and mil then return date("%H:%M", t) end
    local h = tonumber(date("%H", t)) or 0
    local suffix = (h >= 12) and "PM" or "AM"
    h = h % 12
    if h == 0 then h = 12 end
    return h .. ":" .. date("%M", t) .. " " .. suffix
end
MSN.Clock = Clock

local function DB()
    local db = ns.db
    if not db then return nil end
    local m = db.msn
    if type(m) ~= "table" then
        m = {}
        db.msn = m
    end
    if m.status == nil then m.status = "online" end
    if type(m.collapsed) ~= "table" then m.collapsed = { blocked = true } end
    if type(m.hist) ~= "table" then m.hist = {} end
    if m.signedOut == nil then m.signedOut = false end
    return m
end
MSN.DB = DB

function MSN:PlaySound(name)
    local db = ns.db
    if not (db and db.enabled and db.msnSound) then return end
    ns.PlaySound(name)
end

function MSN:K()
    if ns.WM and ns.WM.K then
        local ok, k = pcall(ns.WM.K, ns.WM)
        if ok and tonumber(k) and k > 0 then return k end
    end
    if ns.Taskbar and ns.Taskbar.K then
        local ok, k = pcall(ns.Taskbar.K, ns.Taskbar)
        if ok and tonumber(k) and k > 0 then return k end
    end
    local L = ns.layout
    if L and L.hPx and L.px then return L.hPx * L.px / 768 end
    return 1
end

function MSN:Ready()
    return ns.WM ~= nil and ns.WM.CreateWindow ~= nil and ns.db ~= nil and ns.db.enabled
end

---------------------------------------------------------------------------------------------------
-- WM adapters (contract: tools/SPEC.md / WM.lua)
---------------------------------------------------------------------------------------------------
function MSN.NewWindow(def)
    local WM = ns.WM
    if not (WM and WM.CreateWindow) then return nil end
    local ok, win = pcall(WM.CreateWindow, WM, def)
    if ok and win then return win end
    Report(win)
    return nil
end

local function WinK(win)
    local k = win and tonumber(win.k)
    if k and k > 0 then return k end
    return MSN:K()
end
MSN.WinK = WinK

-- client size in root units (WM reports XP px)
function MSN.ClientSize(win)
    if win and win.GetClientSize then
        local ok, w, h = pcall(win.GetClientSize, win)
        if ok and tonumber(w) and tonumber(h) then
            local k = WinK(win)
            return w * k, h * k
        end
    end
    if win and win.content then return win.content:GetWidth(), win.content:GetHeight() end
    return 0, 0
end

---------------------------------------------------------------------------------------------------
-- XP popup menu (Luna: white, grey frame, blue highlight)
-- items: { { text=, func=, disabled=, checked=, radio=, bold=, icon=atlasName }, { sep=true }, ... }
---------------------------------------------------------------------------------------------------
local menu, catcher, grid
local MENU_ROW, MENU_SEP, MENU_PAD = 17, 7, 3

local function HideMenu()
    if menu then menu:Hide() end
    if grid then grid:Hide() end
    if catcher then catcher:Hide() end
    if ns.WM and ns.WM.CloseMenus and ns.WM.IsMenuOpen then
        local ok, open = pcall(ns.WM.IsMenuOpen, ns.WM)
        if ok and open then pcall(ns.WM.CloseMenus, ns.WM) end
    end
    if MSN.onMenuHide then
        local f = MSN.onMenuHide
        MSN.onMenuHide = nil
        pcall(f)
    end
end
MSN.HideMenu = HideMenu

local function BuildMenu()
    if menu then return end
    catcher = CreateFrame("Button", nil, ns.root)
    catcher:SetFrameStrata("TOOLTIP")
    catcher:SetFrameLevel(MENU_LEVEL - 1)
    catcher:SetAllPoints(ns.root)
    catcher:RegisterForClicks("AnyDown")
    catcher:SetScript("OnClick", HideMenu)
    catcher:Hide()

    menu = CreateFrame("Frame", nil, ns.root)
    menu:SetFrameStrata("TOOLTIP")
    menu:SetFrameLevel(MENU_LEVEL)
    menu:EnableMouse(true)
    menu:Hide()
    menu.shadow = Rect(menu, "BACKGROUND", 0, 0, 0, 0, 0.18)
    menu.bg = Rect(menu, "BACKGROUND", 1, 1, 1, 1, 1)
    menu.edge = Border(menu, "BORDER", "aca899")
    menu.rows = {}
    menu:SetScript("OnHide", function() if catcher then catcher:Hide() end end)
end

local function MenuRow(i)
    local r = menu.rows[i]
    if r then return r end
    r = CreateFrame("Button", nil, menu)
    r:SetFrameLevel(MENU_LEVEL + 1)
    r:RegisterForClicks("LeftButtonUp", "RightButtonUp")
    r.hl = Rect(r, "BACKGROUND", 0, Hex("316ac5"))
    r.hl:SetAllPoints(r)
    r.hl:Hide()
    r.sep = Rect(r, "ARTWORK", 0, Hex("aca899"))
    r.icon = r:CreateTexture(nil, "ARTWORK")
    r.text = FS(r, "OVERLAY", 11, false)
    r.text:SetWordWrap(false)
    r.text:SetJustifyV("MIDDLE")
    r:SetScript("OnEnter", function(self)
        if self.item and not self.item.disabled and not self.item.sep then
            self.hl:Show()
            self.text:SetTextColor(1, 1, 1, 1)
        end
    end)
    r:SetScript("OnLeave", function(self)
        self.hl:Hide()
        if self.item then
            if self.item.disabled then self.text:SetTextColor(Hex("aca899")) else self.text:SetTextColor(0, 0, 0, 1) end
        end
    end)
    r:SetScript("OnClick", function(self)
        local it = self.item
        if not it or it.sep or it.disabled then return end
        HideMenu()
        if it.func then SafeRun(it.func, it) end
    end)
    menu.rows[i] = r
    return r
end

-- WM's popup menu takes icon specs ({ file, l, r, t, b }); ours name atlas entries
local function ToWMItems(items)
    local out = {}
    for i, it in ipairs(items) do
        if it.sep then
            out[i] = { sep = true }
        else
            local t = {}
            for key, v in pairs(it) do t[key] = v end
            if type(it.icon) == "string" then t.icon = MSN.IconSpec(it.icon) end
            if it.func then
                local fn = it.func
                t.func = function() SafeRun(fn, it) end
            end
            out[i] = t
        end
    end
    return out
end

local wmMenuHooked = setmetatable({}, { __mode = "k" })

-- anchor: a frame (menu opens under its bottom-left) or nil (at the cursor)
function MSN.ShowMenu(items, anchor, onHide)
    if type(items) ~= "table" or #items == 0 then return end
    local WM = ns.WM
    if WM and WM.PopupMenu then
        HideMenu()
        local ok, m = pcall(WM.PopupMenu, WM, ToWMItems(items), anchor)
        if ok then
            MSN.onMenuHide = onHide
            if m and m.HookScript and not wmMenuHooked[m] then
                wmMenuHooked[m] = true
                m:HookScript("OnHide", function()
                    local f = MSN.onMenuHide
                    MSN.onMenuHide = nil
                    if f then pcall(f) end
                end)
            end
            return
        end
        Report(m)
    end
    HideMenu()
    BuildMenu()
    MSN.onMenuHide = onHide
    local k = MSN:K()
    local one = One(k)
    local w = 0
    for i, it in ipairs(items) do
        local r = MenuRow(i)
        r.item = it
        Font(r.text, 11, it.bold, k)
        r.text:SetText(it.sep and "" or (it.text or ""))
        w = max(w, r.text:GetStringWidth() / k)
    end
    for i = #items + 1, #menu.rows do menu.rows[i]:Hide(); menu.rows[i].item = nil end
    w = floor(w + 52)
    if w < 120 then w = 120 end
    local y = MENU_PAD
    for i, it in ipairs(items) do
        local r = menu.rows[i]
        local h = it.sep and MENU_SEP or MENU_ROW
        r:ClearAllPoints()
        r:SetPoint("TOPLEFT", menu, "TOPLEFT", MENU_PAD * k, -y * k)
        r:SetSize((w - 2 * MENU_PAD) * k, h * k)
        r.hl:Hide()
        if it.sep then
            r.sep:Show()
            r.sep:ClearAllPoints()
            r.sep:SetPoint("LEFT", r, "LEFT", 2 * k, 0)
            r.sep:SetPoint("RIGHT", r, "RIGHT", -2 * k, 0)
            r.sep:SetHeight(one)
            r.icon:Hide()
            r.text:Hide()
            r:EnableMouse(false)
        else
            r.sep:Hide()
            r.text:Show()
            r:EnableMouse(true)
            r.text:ClearAllPoints()
            r.text:SetPoint("LEFT", r, "LEFT", 21 * k, 0)
            r.text:SetPoint("RIGHT", r, "RIGHT", -6 * k, 0)
            r.text:SetHeight(h * k)
            if it.disabled then r.text:SetTextColor(Hex("aca899")) else r.text:SetTextColor(0, 0, 0, 1) end
            local icon = it.icon or (it.checked and (it.radio and "i_dot" or "i_check")) or nil
            if icon then
                MSN.SetIcon(r.icon, icon)
                r.icon:SetSize(16 * k, 16 * k)
                r.icon:ClearAllPoints()
                r.icon:SetPoint("LEFT", r, "LEFT", 2 * k, 0)
                r.icon:SetAlpha(it.disabled and 0.4 or 1)
                r.icon:Show()
            else
                r.icon:Hide()
            end
        end
        r:Show()
        y = y + h
    end
    local h = y + MENU_PAD
    menu:SetSize(w * k, h * k)
    PlaceBorder(menu.edge, menu, one)
    menu.bg:ClearAllPoints()
    menu.bg:SetAllPoints(menu)
    menu.shadow:ClearAllPoints()
    menu.shadow:SetPoint("TOPLEFT", menu, "TOPLEFT", 3 * k, -3 * k)
    menu.shadow:SetPoint("BOTTOMRIGHT", menu, "BOTTOMRIGHT", 3 * k, -3 * k)
    menu:ClearAllPoints()
    local L = ns.layout
    local sx0, sy0 = (L and L.leftPx or 0) * (L and L.px or 1), (L and L.bottomPx or 0) * (L and L.px or 1)
    local sx1 = sx0 + (L and L.w or 1024)
    local x, ytop
    if anchor and anchor.GetLeft and anchor:GetLeft() then
        x, ytop = anchor:GetLeft(), anchor:GetBottom()
    else
        local cx, cy = GetCursorPosition()
        local s = ns.root:GetEffectiveScale() or 1
        x, ytop = (cx or 0) / s, (cy or 0) / s
    end
    x = min(max(x or 0, sx0), sx1 - w * k)
    local tb = (L and L.taskbarPx or 0) * (L and L.px or 1)
    if ytop - h * k < sy0 + tb then ytop = sy0 + tb + h * k end
    menu:SetPoint("TOPLEFT", ns.root, "BOTTOMLEFT", x, ytop)
    catcher:Show()
    menu:Show()
end

-- MSN's emoticon palette: a grid popup above / below the anchor.
-- cells: { { icon = { file, l, r, t, b }, tip = text, func = fn }, ... }
function MSN.ShowGrid(cells, anchor, cols, cellXP, iconXP)
    HideMenu()
    BuildMenu()
    cols = cols or 10
    cellXP, iconXP = cellXP or 24, iconXP or 19
    local k = MSN:K()
    local one = One(k)
    if not grid then
        grid = CreateFrame("Frame", nil, ns.root)
        grid:SetFrameStrata("TOOLTIP")
        grid:SetFrameLevel(MENU_LEVEL)
        grid:EnableMouse(true)
        grid.bg = Rect(grid, "BACKGROUND", 0, 1, 1, 1, 1)
        grid.bg:SetAllPoints(grid)
        grid.edge = Border(grid, "BORDER", "7f9db9")
        grid.shadow = Rect(grid, "BACKGROUND", -1, 0, 0, 0, 0.18)
        grid.cells = {}
        grid:SetScript("OnHide", function() if catcher then catcher:Hide() end end)
        grid:Hide()
    end
    local rows = math.ceil(#cells / cols)
    local pad = 3
    grid:SetSize((cols * cellXP + 2 * pad) * k, (rows * cellXP + 2 * pad) * k)
    PlaceBorder(grid.edge, grid, one)
    grid.shadow:ClearAllPoints()
    grid.shadow:SetPoint("TOPLEFT", grid, "TOPLEFT", 3 * k, -3 * k)
    grid.shadow:SetPoint("BOTTOMRIGHT", grid, "BOTTOMRIGHT", 3 * k, -3 * k)
    for i, cdef in ipairs(cells) do
        local b = grid.cells[i]
        if not b then
            b = CreateFrame("Button", nil, grid)
            b:SetFrameLevel(MENU_LEVEL + 1)
            b:RegisterForClicks("LeftButtonUp")
            b.hl = Rect(b, "BACKGROUND", 0, Hex("dfe8f8"))
            b.hl:SetAllPoints(b)
            b.hl:Hide()
            b.edge = Border(b, "BORDER", "316ac5")
            b.icon = b:CreateTexture(nil, "ARTWORK")
            b.icon:SetPoint("CENTER", b, "CENTER", 0, 0)
            b:SetScript("OnEnter", function(self)
                self.hl:Show(); for _, e in ipairs(self.edge) do e:Show() end
                if self.tip and ns.Taskbar and ns.Taskbar.ShowTipFor then ns.Taskbar.ShowTipFor(self) end
            end)
            b:SetScript("OnLeave", function(self)
                self.hl:Hide(); for _, e in ipairs(self.edge) do e:Hide() end
                if ns.Taskbar and ns.Taskbar.HideTip then ns.Taskbar.HideTip() end
            end)
            b:SetScript("OnClick", function(self)
                local fn = self.func
                grid:Hide()
                if fn then SafeRun(fn) end
            end)
            grid.cells[i] = b
        end
        b.func, b.tip = cdef.func, cdef.tip
        local ic = cdef.icon
        b.icon:SetTexture(ic[1])
        b.icon:SetTexCoord(ic[2], ic[3], ic[4], ic[5])
        b.icon:SetSize(iconXP * k, iconXP * k)
        b:SetSize(cellXP * k, cellXP * k)
        PlaceBorder(b.edge, b, one)
        for _, e in ipairs(b.edge) do e:Hide() end
        b.hl:Hide()
        b:ClearAllPoints()
        b:SetPoint("TOPLEFT", grid, "TOPLEFT", (pad + ((i - 1) % cols) * cellXP) * k, -(pad + floor((i - 1) / cols) * cellXP) * k)
        b:Show()
    end
    for i = #cells + 1, #grid.cells do grid.cells[i]:Hide() end
    grid:ClearAllPoints()
    if anchor and anchor.GetLeft and anchor:GetLeft() then
        local L = ns.layout
        local h = (rows * cellXP + 2 * pad) * k
        local tb = (L and L.taskbarPx or 0) * (L and L.px or 1) + (L and L.bottomPx or 0) * (L and L.px or 1)
        if (anchor:GetBottom() or 0) - h < tb then
            grid:SetPoint("BOTTOMLEFT", anchor, "TOPLEFT", 0, 1 * k)
        else
            grid:SetPoint("TOPLEFT", anchor, "BOTTOMLEFT", 0, -1 * k)
        end
    else
        local cx, cy = GetCursorPosition()
        grid:SetPoint("TOPLEFT", ns.root, "BOTTOMLEFT", cx or 0, cy or 0)
    end
    catcher:Show()
    grid:Show()
end

function MSN.MenuShown()
    if ns.WM and ns.WM.IsMenuOpen then
        local ok, v = pcall(ns.WM.IsMenuOpen, ns.WM)
        if ok and v then return true end
    end
    return menu and menu:IsShown() or false
end

---------------------------------------------------------------------------------------------------
-- XP push button (Luna: white -> beige, dark blue frame, orange hover) when WM has none
---------------------------------------------------------------------------------------------------
function MSN.Button(parent, text, w, h, onClick, k)
    local WM = ns.WM
    if WM and WM.Button then
        local ok, b = pcall(WM.Button, WM, parent, text, w, h, onClick)
        if ok and b then return b end
    end
    k = k or MSN:K()
    local b = CreateFrame("Button", nil, parent)
    b:SetSize(w * k, h * k)
    b.bg = Rect(b, "BACKGROUND", 0)
    b.bg:SetAllPoints(b)
    Grad(b.bg, "ffffff", "e3e1d8")
    b.edge = Border(b, "BORDER", "003c74")
    PlaceBorder(b.edge, b, One(k))
    b.hot = Border(b, "BORDER", "f8b330", 1)
    for _, t in ipairs(b.hot) do t:Hide() end
    b.text = FS(b, "OVERLAY", 11, false, nil, k)
    b.text:SetPoint("CENTER", b, "CENTER", 0, 0)
    b.text:SetJustifyH("CENTER")
    b.text:SetText(text or "")
    b:SetScript("OnEnter", function(self)
        PlaceBorder(self.hot, self, 2 * One(k))
        for _, t in ipairs(self.hot) do t:Show() end
    end)
    b:SetScript("OnLeave", function(self) for _, t in ipairs(self.hot) do t:Hide() end end)
    b:SetScript("OnMouseDown", function(self) Grad(self.bg, "e3e1d8", "f4f3ee") end)
    b:SetScript("OnMouseUp", function(self) Grad(self.bg, "ffffff", "e3e1d8") end)
    b:SetScript("OnClick", function(self, button) if onClick then SafeRun(onClick, self, button) end end)
    return b
end

---------------------------------------------------------------------------------------------------
-- XP edit box (white, Luna blue frame)
---------------------------------------------------------------------------------------------------
function MSN.EditBox(parent, multi, k, size)
    k = k or MSN:K()
    local f = CreateFrame("Frame", nil, parent)
    f.bg = Rect(f, "BACKGROUND", 0, 1, 1, 1, 1)
    f.bg:SetAllPoints(f)
    f.edge = Border(f, "BORDER", "7f9db9")
    local e = CreateFrame("EditBox", nil, f)
    e:SetAutoFocus(false)
    if multi then e:SetMultiLine(true) end
    Font(e, size or 11, false, k)
    e:SetTextColor(0, 0, 0, 1)
    if e.SetTextInsets then e:SetTextInsets(0, 0, 0, 0) end
    e:SetScript("OnEscapePressed", function(self) self:ClearFocus() end)
    f.edit = e
    f.size = size or 11
    function f:Layout(kk, pad)
        kk = kk or k
        PlaceBorder(self.edge, self, One(kk))
        Font(self.edit, self.size, false, kk)
        self.edit:ClearAllPoints()
        self.edit:SetPoint("TOPLEFT", self, "TOPLEFT", (pad or 3) * kk, -(pad or 3) * kk)
        self.edit:SetPoint("BOTTOMRIGHT", self, "BOTTOMRIGHT", -(pad or 3) * kk, (pad or 3) * kk)
    end
    f:EnableMouse(true)
    f:SetScript("OnMouseDown", function() e:SetFocus() end)
    return f
end

---------------------------------------------------------------------------------------------------
-- scroll area with a Luna scrollbar: S.frame (ScrollFrame), S.child, S:Layout(k, w, h),
-- S:SetContentHeight(h), S:ScrollToBottom(), S:ContentWidth()
---------------------------------------------------------------------------------------------------
local Scroll = {}
Scroll.__index = Scroll
local SB_W = 17

function MSN.Scroller(parent, onScroll, alwaysBar)
    local S = setmetatable({}, Scroll)
    S.parent = parent
    S.onScroll = onScroll
    S.alwaysBar = alwaysBar
    S.holder = CreateFrame("Frame", nil, parent)
    S.frame = CreateFrame("ScrollFrame", nil, S.holder)
    S.child = CreateFrame("Frame", nil, S.frame)
    S.frame:SetScrollChild(S.child)
    S.frame:EnableMouseWheel(true)
    S.frame:SetScript("OnMouseWheel", function(_, delta) S:ScrollBy(-delta * 3 * 16 * (S.k or 1)) end)
    S.contentH, S.offset = 0, 0
    -- Luna scrollbar: WM.lua's XP atlas when present, flat Luna colours otherwise
    local WM = ns.WM
    local atlas = WM and WM.ATLAS
    local TCf = WM and WM.AtlasCoord
    S.art = (atlas and TCf) and true or false
    local function Art(parentF, layer, sub, x, y, w, h)
        local t = parentF:CreateTexture(nil, layer, nil, sub or 0)
        t:SetTexture(atlas)
        TCf(t, x, y, w, h)
        return t
    end
    local bar = CreateFrame("Frame", nil, S.holder)
    S.bar = bar
    if S.art then
        bar.track = Art(bar, "BACKGROUND", 0, 144, 177, 17, 6)
    else
        bar.track = Rect(bar, "BACKGROUND", 0, Hex("f7f7f2"))
    end
    bar.track:SetAllPoints(bar)
    local function arrowButton(dir)
        local b = CreateFrame("Button", nil, bar)
        b.dir = dir
        if S.art then
            b.tex = Art(b, "ARTWORK", 0, dir * 20, 176, 17, 17)
            b.tex:SetAllPoints(b)
        else
            b.bg = Rect(b, "BACKGROUND", 0)
            b.bg:SetAllPoints(b)
            Grad(b.bg, "e1eafe", "b9ccfa", true)
            b.icon = b:CreateTexture(nil, "ARTWORK")
            MSN.SetIcon(b.icon, dir == 0 and "a_up" or "a_sdown")
            b.icon:SetPoint("CENTER", b, "CENTER", 0, 0)
        end
        function b:Paint()
            if not S.art then return end
            local st = (not S.needBar) and 0 or ((self.down and self.over) and 2 or (self.over and 1 or 0))
            TCf(self.tex, dir * 20, 176 + st * 20, 17, 17)
            if self.tex.SetDesaturated then self.tex:SetDesaturated(not S.needBar) end
            self.tex:SetAlpha(S.needBar and 1 or 0.75)
        end
        b:SetScript("OnEnter", function(self) self.over = true; self:Paint() end)
        b:SetScript("OnLeave", function(self) self.over = false; self:Paint() end)
        b:SetScript("OnMouseDown", function(self) self.down = true; self:Paint() end)
        b:SetScript("OnMouseUp", function(self) self.down = false; self:Paint() end)
        b:SetScript("OnClick", function() S:ScrollBy((dir == 0 and -1 or 1) * 16 * (S.k or 1)) end)
        return b
    end
    bar.up = arrowButton(0)
    bar.down = arrowButton(1)
    local thumb = CreateFrame("Button", nil, bar)
    bar.thumb = thumb
    if S.art then
        thumb.top = Art(thumb, "ARTWORK", 0, 80, 176, 17, 3)
        thumb.mid = Art(thumb, "ARTWORK", 0, 80, 179, 17, 18)
        thumb.bot = Art(thumb, "ARTWORK", 0, 80, 197, 17, 3)
        thumb.grip = Art(thumb, "OVERLAY", 0, 132, 176, 7, 8)
    else
        thumb.mid = Rect(thumb, "BACKGROUND", 0)
        Grad(thumb.mid, "c9d8fc", "b3c8f6", true)
        thumb.edge = Border(thumb, "BORDER", "9fb5e9")
    end
    thumb:RegisterForClicks("LeftButtonUp")
    thumb:SetScript("OnMouseDown", function(self)
        local _, cy = GetCursorPosition()
        local s = ns.root:GetEffectiveScale() or 1
        self.dragY, self.dragOff = (cy or 0) / s, S.offset
        self:SetScript("OnUpdate", function(me)
            if IsMouseButtonDown and not IsMouseButtonDown("LeftButton") then
                me:SetScript("OnUpdate", nil)
                return
            end
            local _, y = GetCursorPosition()
            y = (y or 0) / s
            local range = S:Range()
            local trackH = S.trackH or 1
            local thumbH = S.thumbH or 1
            if trackH - thumbH > 0 then
                S:SetOffset(me.dragOff + (me.dragY - y) / (trackH - thumbH) * range)
            end
        end)
    end)
    thumb:SetScript("OnMouseUp", function(self) self:SetScript("OnUpdate", nil) end)
    thumb:SetScript("OnHide", function(self) self:SetScript("OnUpdate", nil) end)
    bar:EnableMouse(true)
    bar:SetScript("OnMouseDown", function()
        if not S.needBar then return end
        local _, cy = GetCursorPosition()
        local s = ns.root:GetEffectiveScale() or 1
        cy = (cy or 0) / s
        local ty = thumb:GetTop()
        if ty and cy > ty then S:ScrollBy(-S.viewH * 0.9) else S:ScrollBy(S.viewH * 0.9) end
    end)
    return S
end

function Scroll:Range() return max(0, (self.contentH or 0) - (self.viewH or 0)) end

function Scroll:ContentWidth() return self.contentW or 0 end

function Scroll:Layout(k, w, h)
    self.k = k
    self.w, self.h = w, h
    self.holder:SetSize(w, h)
    self:Update()
end

function Scroll:Update()
    local k = self.k or 1
    local w, h = self.w or 0, self.h or 0
    local sb = SB_W * k
    local need = (self.contentH or 0) > h + 0.5
    self.needBar = need
    local show = need or self.alwaysBar
    local cw = show and (w - sb) or w
    self.contentW = cw
    self.viewH = h
    self.frame:ClearAllPoints()
    self.frame:SetPoint("TOPLEFT", self.holder, "TOPLEFT", 0, 0)
    self.frame:SetSize(cw, h)
    self.child:SetWidth(cw)
    self.child:SetHeight(max(self.contentH or 0, 1))
    local bar = self.bar
    if show then
        local one = One(k)
        bar:ClearAllPoints()
        bar:SetPoint("TOPRIGHT", self.holder, "TOPRIGHT", 0, 0)
        bar:SetSize(sb, h)
        for _, b in ipairs({ bar.up, bar.down }) do
            b:SetSize(sb, sb)
            if b.icon then b.icon:SetSize(16 * k, 16 * k) end
            b:Paint()
        end
        bar.up:ClearAllPoints()
        bar.up:SetPoint("TOP", bar, "TOP", 0, 0)
        bar.down:ClearAllPoints()
        bar.down:SetPoint("BOTTOM", bar, "BOTTOM", 0, 0)
        self.trackH = max(1, h - 2 * sb)
        self.thumbH = max(10 * k, self.trackH * h / max(h, self.contentH or 0))
        local th = bar.thumb
        if self.art then
            th.top:ClearAllPoints(); th.top:SetPoint("TOPLEFT", th); th.top:SetPoint("TOPRIGHT", th); th.top:SetHeight(3 * k)
            th.bot:ClearAllPoints(); th.bot:SetPoint("BOTTOMLEFT", th); th.bot:SetPoint("BOTTOMRIGHT", th); th.bot:SetHeight(3 * k)
            th.mid:ClearAllPoints(); th.mid:SetPoint("TOPLEFT", th, "TOPLEFT", 0, -3 * k); th.mid:SetPoint("BOTTOMRIGHT", th, "BOTTOMRIGHT", 0, 3 * k)
            th.grip:SetSize(7 * k, 8 * k)
            th.grip:ClearAllPoints(); th.grip:SetPoint("CENTER", th, "CENTER", 0, 0)
            th.grip:SetShown(self.thumbH > 14 * k)
        else
            th.mid:ClearAllPoints(); th.mid:SetAllPoints(th)
            PlaceBorder(th.edge, th, one)
        end
        th:SetShown(need and self.trackH > self.thumbH + 2 * k)
        bar:Show()
    else
        bar:Hide()
    end
    self:SetOffset(self.offset or 0, true)
end

function Scroll:SetOffset(v, quiet)
    local range = self:Range()
    if v > range then v = range end
    if v < 0 then v = 0 end
    self.offset = v
    pcall(self.frame.SetVerticalScroll, self.frame, v)
    if self.needBar then
        local k = self.k or 1
        local sb = SB_W * k
        local t = self.bar.thumb
        local pos = (range > 0) and (v / range) or 0
        t:ClearAllPoints()
        t:SetPoint("TOP", self.bar, "TOP", 0, -(sb + pos * (self.trackH - self.thumbH)))
        t:SetSize(sb, self.thumbH)
    end
    if not quiet and self.onScroll then pcall(self.onScroll, v) end
end

function Scroll:ScrollBy(d) self:SetOffset((self.offset or 0) + d) end

function Scroll:SetContentHeight(hh)
    self.contentH = hh or 0
    self:Update()
end

function Scroll:AtBottom() return (self.offset or 0) >= self:Range() - 2 end

function Scroll:ScrollToBottom() self:SetOffset(self:Range()) end

---------------------------------------------------------------------------------------------------
-- status
---------------------------------------------------------------------------------------------------
local STATUS = {
    { key = "online",  label = "Online",         icon = "st_online",  tray = "tray_online" },
    { key = "busy",    label = "Busy",           icon = "st_busy",    tray = "tray_busy",  flag = "DND" },
    { key = "brb",     label = "Be Right Back",  icon = "st_brb",     tray = "tray_away",  flag = "AFK" },
    { key = "away",    label = "Away",           icon = "st_away",    tray = "tray_away",  flag = "AFK" },
    { key = "phone",   label = "On The Phone",   icon = "st_phone",   tray = "tray_busy",  flag = "AFK" },
    { key = "lunch",   label = "Out To Lunch",   icon = "st_lunch",   tray = "tray_away",  flag = "AFK" },
    { key = "offline", label = "Appear Offline", icon = "st_offline", tray = "tray_offline", short = "Appear Offline" },
}
local STATUS_BY_KEY = {}
for _, s in ipairs(STATUS) do STATUS_BY_KEY[s.key] = s end
MSN.STATUS, MSN.STATUS_BY_KEY = STATUS, STATUS_BY_KEY

-- contact status -> icon / label
local CSTATUS = {
    online  = { icon = "st_online",  label = nil },
    busy    = { icon = "st_busy",    label = "Busy" },
    away    = { icon = "st_away",    label = "Away" },
    mobile  = { icon = "st_mobile",  label = "Mobile" },
    offline = { icon = "st_offline", label = "Offline" },
    blocked = { icon = "st_blocked", label = "Blocked" },
}
MSN.CSTATUS = CSTATUS

local function SendFlag(msg, kind)
    local ci = C_ChatInfo
    if ci and ci.SendChatMessage then
        local ok = pcall(ci.SendChatMessage, msg, kind)
        if ok then return true end
    end
    if SendChatMessage then return (pcall(SendChatMessage, msg, kind)) end
    return false
end

local function PlayerFlags()
    local afk, dnd = false, false
    if UnitIsAFK then local ok, v = pcall(UnitIsAFK, "player"); afk = ok and not IsSecret(v) and v and true or false end
    if UnitIsDND then local ok, v = pcall(UnitIsDND, "player"); dnd = ok and not IsSecret(v) and v and true or false end
    return afk, dnd
end

local selfChange = 0   -- GetTime() until which PLAYER_FLAGS_CHANGED is our own doing

function MSN:Status()
    local m = DB()
    local s = m and m.status or "online"
    if MSN:SignedOut() then return "signedout" end
    return STATUS_BY_KEY[s] and s or "online"
end

function MSN:StatusLabel()
    local s = self:Status()
    if s == "signedout" then return "Offline" end
    if s == "offline" then return "Appear Offline" end
    return STATUS_BY_KEY[s].label
end

function MSN:SetStatus(key, fromGame)
    local m = DB()
    if not m or not STATUS_BY_KEY[key] then return end
    m.status = key
    if not fromGame then
        local st = STATUS_BY_KEY[key]
        local afk, dnd = PlayerFlags()
        selfChange = GetTime() + 2
        if st.flag == "AFK" then
            if dnd then SendFlag("", "DND") end
            if not afk then SendFlag(st.label, "AFK") end
        elseif st.flag == "DND" then
            if afk then SendFlag("", "AFK") end
            if not dnd then SendFlag(st.label, "DND") end
        else
            if afk then SendFlag("", "AFK") end
            if dnd then SendFlag("", "DND") end
        end
    end
    MSN:UpdateSelf()
end

-- game flags -> MSN status (/afk, /dnd typed in chat, the game's auto-AFK)
local function SyncFromGame()
    local m = DB()
    if not m then return end
    local afk, dnd = PlayerFlags()
    local cur = STATUS_BY_KEY[m.status] or STATUS[1]
    if GetTime() < selfChange then
        MSN:UpdateSelf()
        return
    end
    if afk and cur.flag ~= "AFK" then
        MSN:SetStatus("away", true)
    elseif dnd and not afk and cur.flag ~= "DND" then
        MSN:SetStatus("busy", true)
    elseif not afk and not dnd and cur.flag then
        MSN:SetStatus("online", true)
    else
        MSN:UpdateSelf()
    end
end

function MSN:SignedOut()
    local m = DB()
    return m and m.signedOut or false
end

---------------------------------------------------------------------------------------------------
-- player identity
---------------------------------------------------------------------------------------------------
local function RealmSlug(realm)
    realm = Str(realm) or (GetRealmName and Str(GetRealmName())) or "azeroth"
    return (realm:lower():gsub("[%s'%-]", ""))
end
MSN.RealmSlug = RealmSlug

function MSN:PlayerName()
    local ok, n = Call(UnitName, "player")
    return (ok and Str(n)) or "Me"
end

function MSN:PlayerAddress()
    return self:PlayerName():lower() .. "@" .. RealmSlug() .. ".wow"
end

function MSN:PersonalMessage()
    local m = DB()
    return m and m.pm or ""
end

function MSN:SetPersonalMessage(text)
    local m = DB()
    if not m then return end
    text = Str(text) or ""
    text = text:gsub("[\r\n|]", " ")
    if #text > 128 then text = text:sub(1, 128) end
    m.pm = text
    -- the Battle.net broadcast is the closest thing the game has to an MSN personal message
    if BNSetCustomMessage then pcall(BNSetCustomMessage, text) end
    MSN:UpdateSelf()
end

---------------------------------------------------------------------------------------------------
-- display pictures
---------------------------------------------------------------------------------------------------
local CLASS_FROM_LOCAL
local function ClassFileFromLocalized(name)
    name = Str(name)
    if not name then return nil end
    if not CLASS_FROM_LOCAL then
        CLASS_FROM_LOCAL = {}
        for _, t in ipairs({ _G.LOCALIZED_CLASS_NAMES_MALE, _G.LOCALIZED_CLASS_NAMES_FEMALE }) do
            if type(t) == "table" then for file, loc in pairs(t) do CLASS_FROM_LOCAL[loc] = file end end
        end
    end
    return CLASS_FROM_LOCAL[name] or name:upper():gsub("%s", "")
end
MSN.ClassFileFromLocalized = ClassFileFromLocalized

local function InfoFromGUID(guid)
    if not guid or IsSecret(guid) or type(guid) ~= "string" or not GetPlayerInfoByGUID then return nil end
    local ok, locClass, classFile, locRace, raceFile, sex = pcall(GetPlayerInfoByGUID, guid)
    if not ok then return nil end
    return Str(classFile), Str(raceFile), Num(sex), Str(locRace)
end
MSN.InfoFromGUID = InfoFromGUID

-- tex: a Texture; c: contact table (classFile) or "player"
function MSN.SetDisplayPicture(tex, who)
    tex:SetVertexColor(1, 1, 1, 1)
    if who == "player" then
        if SetPortraitTexture then
            local ok = pcall(SetPortraitTexture, tex, "player")
            if ok then
                tex:SetTexCoord(0.06, 0.94, 0.06, 0.94)
                return "portrait"
            end
        end
        MSN.SetIcon(tex, "dp_default")
        return "default"
    end
    local cf = type(who) == "table" and who.classFile or nil
    local tc = cf and _G.CLASS_ICON_TCOORDS and _G.CLASS_ICON_TCOORDS[cf]
    if tc then
        tex:SetTexture("Interface\\TargetingFrame\\UI-Classes-Circles")
        tex:SetTexCoord(tc[1], tc[2], tc[3], tc[4])
        return "class"
    end
    if cf and tex.SetAtlas then
        local ok = pcall(tex.SetAtlas, tex, "classicon-" .. cf:lower())
        if ok and tex:GetTexture() then return "class" end
    end
    -- MSN's own default pictures; Battle.net friends get one picked by their id
    local pick = "dp_default"
    if type(who) == "table" and who.kind == "bn" and who.bnID then
        pick = ({ "dp_chess", "dp_dog", "dp_duck", "dp_default" })[(who.bnID % 4) + 1]
    end
    MSN.SetIcon(tex, pick)
    return "default"
end

-- a framed MSN display picture (MSN 7.5's rounded frame): f.pic (Texture). size in XP px
function MSN.DisplayPicture(parent, size, k)
    local f = CreateFrame("Frame", nil, parent)
    f.size = size
    f.back = f:CreateTexture(nil, "BACKGROUND", nil, 1)
    f.back:SetColorTexture(1, 1, 1, 1)
    f.pic = f:CreateTexture(nil, "ARTWORK", nil, 1)
    f.frame = f:CreateTexture(nil, "BACKGROUND", nil, 0)
    MSN.SetIcon(f.frame, "dp_frame")
    function f:Layout(kk)
        local s = self.size * kk
        self:SetSize(s, s)
        local inset = max(3, self.size * 0.07) * kk
        self.frame:ClearAllPoints()
        self.frame:SetAllPoints(self)
        self.back:ClearAllPoints()
        self.back:SetPoint("TOPLEFT", self, "TOPLEFT", inset, -inset)
        self.back:SetPoint("BOTTOMRIGHT", self, "BOTTOMRIGHT", -inset, inset)
        self.pic:ClearAllPoints()
        self.pic:SetPoint("TOPLEFT", self, "TOPLEFT", inset, -inset)
        self.pic:SetPoint("BOTTOMRIGHT", self, "BOTTOMRIGHT", -inset, inset)
    end
    f:Layout(k or MSN:K())
    return f
end

---------------------------------------------------------------------------------------------------
-- contacts
---------------------------------------------------------------------------------------------------
local contacts = {}        -- key -> contact
local order = {}           -- display order of keys (built per refresh)
local blocked = {}         -- lower name -> true
local blockedList = {}
local onlineSeen = {}      -- key -> true while online (sign-in diffs)
local armed = false        -- toasts only after the first full load
MSN.contacts = contacts

local function Lower(s) return (Str(s) or ""):lower() end

local function ShortName(name)
    name = Str(name)
    if not name then return nil end
    if Ambiguate then
        local ok, s = pcall(Ambiguate, name, "none")
        if ok and Str(s) then return s end
    end
    local my = GetRealmName and Str(GetRealmName())
    if my then
        local base, realm = name:match("^([^%-]+)%-(.+)$")
        if base and realm and realm:gsub("[%s']", "") == my:gsub("[%s']", "") then return base end
    end
    return name
end
MSN.ShortName = ShortName

function MSN.WowKey(name)
    local s = ShortName(name)
    if not s then return nil end
    return "w:" .. s:lower()
end

local function FriendsFromAPI()
    local list = {}
    local CF = C_FriendList
    if CF and CF.GetNumFriends and CF.GetFriendInfoByIndex then
        local ok, n = pcall(CF.GetNumFriends)
        n = ok and Num(n) or 0
        for i = 1, n do
            local ok2, info = pcall(CF.GetFriendInfoByIndex, i)
            if ok2 and type(info) == "table" then
                list[#list + 1] = {
                    name = Str(info.name), level = Num(info.level), className = Str(info.className),
                    area = Str(info.area), connected = info.connected and true or false,
                    afk = info.afk and true or false, dnd = info.dnd and true or false,
                    notes = Str(info.notes), guid = Str(info.guid), mobile = info.mobile and true or false,
                }
            end
        end
    elseif GetNumFriends and GetFriendInfo then
        local ok, n = pcall(GetNumFriends)
        n = ok and Num(n) or 0
        for i = 1, n do
            local ok2, name, level, class, area, connected, status, notes = pcall(GetFriendInfo, i)
            if ok2 and Str(name) then
                status = Str(status) or ""
                list[#list + 1] = {
                    name = name, level = Num(level), className = Str(class), area = Str(area),
                    connected = connected and true or false, afk = status:find("AFK") ~= nil,
                    dnd = status:find("DND") ~= nil, notes = Str(notes),
                }
            end
        end
    end
    return list
end

local function BNFromAPI()
    local list = {}
    if not BNGetNumFriends then return list end
    local ok, total = pcall(BNGetNumFriends)
    total = ok and Num(total) or 0
    local CB = C_BattleNet
    for i = 1, total do
        local a
        if CB and CB.GetFriendAccountInfo then
            local ok2, info = pcall(CB.GetFriendAccountInfo, i)
            if ok2 and type(info) == "table" then a = info end
        end
        if a and Num(a.bnetAccountID) then
            local g = type(a.gameAccountInfo) == "table" and a.gameAccountInfo or {}
            list[#list + 1] = {
                id = Num(a.bnetAccountID), accountName = Str(a.accountName), battleTag = Str(a.battleTag),
                online = g.isOnline and true or false, afk = (a.isAFK or g.isGameAFK) and true or false,
                dnd = (a.isDND or g.isGameBusy) and true or false, pm = Str(a.customMessage),
                notes = Str(a.note), client = Str(g.clientProgram), char = Str(g.characterName),
                realm = Str(g.realmName), level = Num(g.characterLevel), className = Str(g.className),
                area = Str(g.areaName), rich = Str(g.richPresence), gameID = Num(g.gameAccountID),
                appOnly = g.clientProgram == "App" or g.clientProgram == "BSAp",
                mobile = g.clientProgram == "BSAp",
                isWoW = g.clientProgram == "WoW",
            }
        end
    end
    return list
end

local function IgnoreFromAPI()
    local list = {}
    local CF = C_FriendList
    local n = 0
    if CF and CF.GetNumIgnores then
        local ok, v = pcall(CF.GetNumIgnores); n = ok and Num(v) or 0
        for i = 1, n do
            local ok2, name = pcall(CF.GetIgnoreName, i)
            if ok2 and Str(name) then list[#list + 1] = name end
        end
    elseif GetNumIgnores and GetIgnoreName then
        local ok, v = pcall(GetNumIgnores); n = ok and Num(v) or 0
        for i = 1, n do
            local ok2, name = pcall(GetIgnoreName, i)
            if ok2 and Str(name) then list[#list + 1] = name end
        end
    end
    return list
end

local function WowDetails(c)
    if not c.online then return c.notes end
    local parts = {}
    if c.level and c.level > 0 then
        parts[#parts + 1] = "Level " .. c.level .. (c.className and (" " .. c.className) or "")
    elseif c.className then
        parts[#parts + 1] = c.className
    end
    if c.area and c.area ~= "" then parts[#parts + 1] = c.area end
    local s = concat(parts, " - ")
    if c.notes and c.notes ~= "" then s = (s ~= "" and (s .. " - ") or "") .. c.notes end
    return s
end

function MSN:Refresh()
    local seen = {}
    wipe(blocked)
    wipe(blockedList)
    for _, name in ipairs(IgnoreFromAPI()) do
        blocked[name:lower()] = true
        local s = ShortName(name)
        if s then blocked[s:lower()] = true end
        blockedList[#blockedList + 1] = name
    end
    -- WoW friends
    for _, f in ipairs(FriendsFromAPI()) do
        if f.name then
            local key = MSN.WowKey(f.name)
            local c = contacts[key] or {}
            contacts[key] = c
            c.key, c.kind, c.name, c.whisper = key, "wow", ShortName(f.name), f.name
            c.level, c.className, c.area, c.notes, c.guid = f.level, f.className, f.area, f.notes, f.guid
            c.online = f.connected
            c.status = (not f.connected) and "offline" or (f.dnd and "busy") or (f.afk and "away")
                       or (f.mobile and "mobile") or "online"
            local cf, race = InfoFromGUID(f.guid)
            c.classFile = cf or c.classFile or ClassFileFromLocalized(f.className)
            c.race = race or c.race
            c.pm = WowDetails(c)
            c.group = c.online and "online" or "offline"
            c.blocked = nil
            seen[key] = true
        end
    end
    -- Battle.net friends
    for _, b in ipairs(BNFromAPI()) do
        local key = "b:" .. b.id
        local c = contacts[key] or {}
        contacts[key] = c
        c.key, c.kind, c.bnID = key, "bn", b.id
        c.name = b.accountName or b.battleTag or ("Battle.net friend " .. b.id)
        c.battleTag, c.notes = b.battleTag, b.notes
        c.online = b.online
        c.status = (not b.online) and "offline" or (b.dnd and "busy") or (b.afk and "away")
                   or (b.mobile and "mobile") or "online"
        c.char, c.realm, c.level, c.className, c.area, c.gameID = b.char, b.realm, b.level, b.className, b.area, b.gameID
        c.isWoW = b.isWoW
        c.classFile = b.isWoW and ClassFileFromLocalized(b.className) or nil
        if b.pm and b.pm ~= "" then
            c.pm = b.pm
        elseif b.online and b.isWoW and b.char then
            c.pm = "Playing World of Warcraft - " .. b.char .. (b.level and (", Level " .. b.level) or "")
                   .. (b.area and (" - " .. b.area) or "")
        elseif b.online and b.rich then
            c.pm = b.rich
        else
            c.pm = nil
        end
        if b.notes and b.notes ~= "" and not c.online then c.pm = b.notes end
        c.group = "bn"
        seen[key] = true
    end
    for key in pairs(contacts) do
        if not seen[key] then contacts[key] = nil end
    end
    -- sign-in toasts (diff; armed after the first load)
    local any = false
    for key, c in pairs(contacts) do
        any = true
        if c.online and not onlineSeen[key] and armed and not MSN:SignedOut() then
            MSN:Toast({
                pic = "toast_online", title = "MSN Messenger",
                text = c.name, text2 = "has just signed in.",
                sound = "msn_online",
                onClick = function() if ns.MSNChat then ns.MSNChat:Open(c.key, true) end end,
            })
        end
        onlineSeen[key] = c.online or nil
    end
    for key in pairs(onlineSeen) do if not contacts[key] then onlineSeen[key] = nil end end
    if any and not armed and not MSN.armTimer then
        MSN.armTimer = true
        C_Timer.After(6, function() armed = true end)
    end
    MSN:RefreshList()
    if ns.MSNChat and ns.MSNChat.OnContactsChanged then SafeRun(ns.MSNChat.OnContactsChanged, ns.MSNChat) end
end

local refreshQueued = false
function MSN:QueueRefresh(delay)
    if refreshQueued then return end
    refreshQueued = true
    C_Timer.After(delay or 0.15, function()
        refreshQueued = false
        SafeRun(MSN.Refresh, MSN)
    end)
end

function MSN:GetContact(key) return key and contacts[key] or nil end

function MSN:IsBlocked(name)
    name = Str(name)
    if not name then return false end
    if blocked[name:lower()] then return true end
    local s = ShortName(name)
    return s and blocked[s:lower()] or false
end

function MSN:ShowFriendsData()
    if C_FriendList and C_FriendList.ShowFriends then pcall(C_FriendList.ShowFriends)
    elseif ShowFriends then pcall(ShowFriends) end
end

---------------------------------------------------------------------------------------------------
-- contact actions
---------------------------------------------------------------------------------------------------
function MSN:InviteContact(c)
    if not c then return end
    local target = c.kind == "wow" and c.whisper
    if c.kind == "bn" and c.isWoW and c.char then
        target = c.char .. ((c.realm and c.realm ~= "") and ("-" .. c.realm:gsub("%s", "")) or "")
        if BNInviteFriend and c.gameID then
            if pcall(BNInviteFriend, c.gameID) then return true end
        end
    end
    if not target then return false end
    if C_PartyInfo and C_PartyInfo.InviteUnit then
        if pcall(C_PartyInfo.InviteUnit, target) then return true end
    end
    if InviteUnit then return (pcall(InviteUnit, target)) end
    return false
end

function MSN:Confirm(title, text, onYes, icon)
    local WM = ns.WM
    if WM and WM.MessageBox then
        local ok = pcall(WM.MessageBox, WM, title, text, icon or "question", { "Yes", "No" }, function(b)
            if b == 1 or b == "Yes" or b == "yes" then SafeRun(onYes) end
        end)
        if ok then return end
    end
    -- no WM message box: plain prompt window
    MSN:Prompt({ title = title, text = text, noEdit = true, okText = "Yes", cancelText = "No", onOK = onYes })
end

function MSN:Alert(title, text, icon)
    local WM = ns.WM
    if WM and WM.MessageBox then
        if pcall(WM.MessageBox, WM, title, text, icon or "info", { "OK" }, function() end) then return end
    end
    MSN:Prompt({ title = title, text = text, noEdit = true, okText = "OK", noCancel = true })
end

function MSN:DeleteContact(c)
    if not c then return end
    if c.kind ~= "wow" then
        MSN:Alert("MSN Messenger", "Battle.net friends can only be removed in the Battle.net app.", "info")
        return
    end
    MSN:Confirm("Delete Contact", "Are you sure you want to delete " .. c.name .. " from your contact list?", function()
        if C_FriendList and C_FriendList.RemoveFriend then pcall(C_FriendList.RemoveFriend, c.whisper)
        elseif RemoveFriend then pcall(RemoveFriend, c.whisper) end
        MSN:QueueRefresh(0.3)
    end, "warning")
end

function MSN:BlockName(name, on)
    name = Str(name)
    if not name then return end
    local CF = C_FriendList
    if on then
        if CF and CF.AddIgnore then pcall(CF.AddIgnore, name) elseif AddIgnore then pcall(AddIgnore, name) end
    else
        if CF and CF.DelIgnore then pcall(CF.DelIgnore, name) elseif DelIgnore then pcall(DelIgnore, name) end
    end
    MSN:QueueRefresh(0.3)
end

function MSN:SetNote(c)
    if not c then return end
    MSN:Prompt({
        title = "Set Note", text = "Type a note for " .. c.name .. ":", value = c.notes or "", maxLetters = 48,
        onOK = function(v)
            v = Str(v) or ""
            if c.kind == "wow" then
                if C_FriendList and C_FriendList.SetFriendNotes then pcall(C_FriendList.SetFriendNotes, c.whisper, v)
                elseif SetFriendNotes then pcall(SetFriendNotes, c.whisper, v) end
            elseif c.kind == "bn" and BNSetFriendNote then
                pcall(BNSetFriendNote, c.bnID, v)
            end
            MSN:QueueRefresh(0.3)
        end,
    })
end

function MSN:AddContactWizard()
    MSN:Prompt({
        title = "Add a Contact",
        text = "Please type your contact's character name:",
        hint = "Example: Thrall, Jaina-Proudmoore",
        okText = "Next >", maxLetters = 64,
        onOK = function(v)
            v = Str(v)
            if not v or v:gsub("%s", "") == "" then return end
            v = v:gsub("^%s+", ""):gsub("%s+$", "")
            if C_FriendList and C_FriendList.AddFriend then pcall(C_FriendList.AddFriend, v)
            elseif AddFriend then pcall(AddFriend, v) end
            MSN:QueueRefresh(0.5)
            C_Timer.After(0.2, function()
                MSN:Alert("Add a Contact", v .. " has been added to your contact list.\n\n"
                    .. "If " .. v .. " is online, you will see them in the Online group.", "info")
            end)
        end,
    })
end

function MSN:ViewProfile(c)
    if not c then return end
    local lines = {}
    local st = CSTATUS[c.status] or CSTATUS.offline
    lines[#lines + 1] = "Status: " .. (st.label or "Online")
    if c.kind == "wow" then
        if c.level then lines[#lines + 1] = "Level " .. c.level .. " " .. (c.className or "") end
        if c.area and c.online then lines[#lines + 1] = "Location: " .. c.area end
        lines[#lines + 1] = "E-mail: " .. (c.name or ""):lower() .. "@" .. RealmSlug() .. ".wow"
    else
        if c.battleTag then lines[#lines + 1] = "BattleTag: " .. c.battleTag end
        if c.char then
            lines[#lines + 1] = "Playing: " .. c.char .. (c.level and (", Level " .. c.level) or "")
                .. (c.className and (" " .. c.className) or "")
        end
        if c.area and c.online then lines[#lines + 1] = "Location: " .. c.area end
    end
    if c.notes and c.notes ~= "" then lines[#lines + 1] = "Note: " .. c.notes end
    MSN:Alert(c.name .. " - Profile", concat(lines, "\n"), "info")
end

function MSN:ContactMenu(c, anchor)
    if not c then return end
    local isWow = c.kind == "wow"
    local items = {
        { text = "Send an Instant Message", bold = true, icon = "i_im",
          func = function() if ns.MSNChat then ns.MSNChat:Open(c.key, true) end end },
        { text = "Send a Nudge", icon = "i_nudge", disabled = not c.online,
          func = function() if ns.MSNChat then ns.MSNChat:Open(c.key, true); ns.MSNChat:Nudge(c.key) end end },
        { text = "Invite to Group", icon = "i_add", disabled = not (c.online and (isWow or c.isWoW)),
          func = function() MSN:InviteContact(c) end },
        { sep = true },
        { text = "View Profile", func = function() MSN:ViewProfile(c) end },
        { text = "Set Note...", func = function() MSN:SetNote(c) end },
        { sep = true },
    }
    if isWow then
        local isBlocked = MSN:IsBlocked(c.whisper)
        items[#items + 1] = { text = isBlocked and "Unblock" or "Block", icon = "st_blocked",
            func = function() MSN:BlockName(c.whisper, not isBlocked) end }
    end
    items[#items + 1] = { text = "Delete Contact", disabled = not isWow, func = function() MSN:DeleteContact(c) end }
    MSN.ShowMenu(items, anchor)
end

---------------------------------------------------------------------------------------------------
-- small prompt window (Add a Contact / Set Note / fallback message box)
---------------------------------------------------------------------------------------------------
local promptSeq = 0
function MSN:Prompt(o)
    promptSeq = promptSeq + 1
    local ph = o.noEdit and 128 or 150
    if o.hint then ph = ph + 14 end
    local nl = 1
    for _ in (o.text or ""):gmatch("\n") do nl = nl + 1 end
    if o.noEdit then ph = ph + max(0, nl - 2) * 14 end
    local win
    local function close() if win then pcall(win.Close, win) end end
    win = MSN.NewWindow({
        id = "msnprompt" .. promptSeq, title = o.title or "MSN Messenger", icon = MSN.IconSpec("w_msn"),
        w = 340, h = ph, resizable = false, maximizable = false, minimizable = false, taskbar = false,
        temp = true, save = false, center = true, topmost = true,
        onClose = function() return nil end,
    })
    if not win then return end
    local c = win.content
    local k = WinK(win)
    local bg = Rect(c, "BACKGROUND", 0, Hex("ece9d8"))
    bg:SetAllPoints(c)
    local text = FS(c, "OVERLAY", 11, false, nil, k)
    text:SetPoint("TOPLEFT", c, "TOPLEFT", 14 * k, -14 * k)
    text:SetPoint("RIGHT", c, "RIGHT", -14 * k, 0)
    text:SetWordWrap(true)
    text:SetText(o.text or "")
    local box
    if not o.noEdit then
        box = MSN.EditBox(c, false, k, 11)
        box:SetPoint("TOPLEFT", c, "TOPLEFT", 14 * k, -36 * k)
        box:SetPoint("RIGHT", c, "RIGHT", -14 * k, 0)
        box:SetHeight(21 * k)
        box:Layout(k, 3)
        box.edit:SetMaxLetters(o.maxLetters or 64)
        box.edit:SetText(o.value or "")
        box.edit:SetScript("OnEnterPressed", function(self)
            local v = self:GetText()
            close()
            if o.onOK then SafeRun(o.onOK, v) end
        end)
        if o.hint then
            local hint = FS(c, "OVERLAY", 11, false, { Hex("808080") }, k)
            hint:SetPoint("TOPLEFT", box, "BOTTOMLEFT", 0, -5 * k)
            hint:SetText(o.hint)
        end
    end
    local ok = MSN.Button(c, o.okText or "OK", 75, 23, function()
        local v = box and box.edit:GetText() or nil
        close()
        if o.onOK then SafeRun(o.onOK, v) end
    end, k)
    if o.noCancel then
        ok:SetPoint("BOTTOMRIGHT", c, "BOTTOMRIGHT", -12 * k, 12 * k)
    else
        local cancel = MSN.Button(c, o.cancelText or "Cancel", 75, 23, function()
            close()
            if o.onCancel then SafeRun(o.onCancel) end
        end, k)
        cancel:SetPoint("BOTTOMRIGHT", c, "BOTTOMRIGHT", -12 * k, 12 * k)
        ok:SetPoint("RIGHT", cancel, "LEFT", -6 * k, 0)
    end
    pcall(win.Open, win)
    if box then box.edit:SetFocus() end
    return win
end

---------------------------------------------------------------------------------------------------
-- toasts (bottom right, slide up from behind the taskbar)
---------------------------------------------------------------------------------------------------
local TOAST_W, TOAST_H, TOAST_TIME, TOAST_SLIDE = 186, 116, 6, 0.30
local toasts = {}

local function ToastSlotFree()
    for i = 1, 4 do
        if not toasts[i] or not toasts[i].busy then return i end
    end
    return nil
end

local function BuildToast(i)
    local clip = CreateFrame("Frame", nil, ns.root)
    clip:SetFrameStrata("TOOLTIP")
    clip:SetFrameLevel(TOAST_LEVEL + (i - 1) * 4)
    clip:SetClipsChildren(true)
    clip:Hide()
    local t = CreateFrame("Button", nil, clip)
    t:SetFrameLevel(TOAST_LEVEL + (i - 1) * 4 + 1)
    t:RegisterForClicks("LeftButtonUp")
    t.clip = clip
    t.bg = t:CreateTexture(nil, "BACKGROUND", nil, 0)
    t.edge = Border(t, "BORDER", "6e8bb8")
    t.inner = Border(t, "BORDER", "ffffff", 1)
    t.head = Rect(t, "BACKGROUND", 1)
    Grad(t.head, "f9fbff", "dbe6f8")
    t.headLine = Rect(t, "BORDER", 2, Hex("b5c8e8"))
    t.logo = t:CreateTexture(nil, "ARTWORK")
    MSN.SetIcon(t.logo, "w_msn")
    t.title = FS(t, "OVERLAY", 11, false, { Hex("3c4f7a") })
    t.close = CreateFrame("Button", nil, t)
    t.close:SetFrameLevel(t:GetFrameLevel() + 2)
    t.close.icon = t.close:CreateTexture(nil, "ARTWORK")
    MSN.SetIcon(t.close.icon, "a_close")
    t.close.icon:SetAllPoints(t.close)
    t.close:SetScript("OnClick", function() MSN:HideToast(t, true) end)
    t.dp = MSN.DisplayPicture(t, 40, 1)
    t.big = t:CreateTexture(nil, "ARTWORK")
    t.text = FS(t, "OVERLAY", 11, true, { Hex("1f3c8f") })
    t.text:SetJustifyH("CENTER")
    t.text:SetWordWrap(true)
    t.text2 = FS(t, "OVERLAY", 11, false, { Hex("1f3c8f") })
    t.text2:SetJustifyH("CENTER")
    t.text2:SetWordWrap(true)
    t.opt = FS(t, "OVERLAY", 11, false, { Hex("0b47c9") })
    t.opt:SetText("Options")
    t:SetScript("OnClick", function(self)
        local fn = self.onClick
        MSN:HideToast(self, true)
        if fn then SafeRun(fn) end
    end)
    t:SetScript("OnEnter", function(self) self.hover = true end)
    t:SetScript("OnLeave", function(self) self.hover = false end)
    -- clicking a toast must not pull the focus away from the windows (WM: shell frames never activate)
    if ns.WM and ns.WM.RegisterShellFrame then
        pcall(ns.WM.RegisterShellFrame, ns.WM, t)
        pcall(ns.WM.RegisterShellFrame, ns.WM, clip)
    end
    toasts[i] = t
    return t
end

local function LayoutToast(t, i, k)
    local L = ns.layout
    local w, h = TOAST_W * k, TOAST_H * k
    local tb = (L.taskbarPx or 0) * L.px
    local clip = t.clip
    clip:ClearAllPoints()
    clip:SetPoint("BOTTOMRIGHT", ns.screen, "BOTTOMRIGHT", -2 * k, tb + (i - 1) * (h + 2 * k))
    clip:SetSize(w, h)
    t:SetSize(w, h)
    local one = One(k)
    t.bg:ClearAllPoints()
    t.bg:SetAllPoints(t)
    Grad(t.bg, "ffffff", "c9dbf6")
    PlaceBorder(t.edge, t, one)
    for idx, e in ipairs(t.inner) do
        e:ClearAllPoints()
    end
    t.inner[1]:SetPoint("TOPLEFT", t, "TOPLEFT", one, -one); t.inner[1]:SetPoint("TOPRIGHT", t, "TOPRIGHT", -one, -one); t.inner[1]:SetHeight(one)
    t.inner[2]:SetPoint("BOTTOMLEFT", t, "BOTTOMLEFT", one, one); t.inner[2]:SetPoint("BOTTOMRIGHT", t, "BOTTOMRIGHT", -one, one); t.inner[2]:SetHeight(one)
    t.inner[3]:SetPoint("TOPLEFT", t, "TOPLEFT", one, -one); t.inner[3]:SetPoint("BOTTOMLEFT", t, "BOTTOMLEFT", one, one); t.inner[3]:SetWidth(one)
    t.inner[4]:SetPoint("TOPRIGHT", t, "TOPRIGHT", -one, -one); t.inner[4]:SetPoint("BOTTOMRIGHT", t, "BOTTOMRIGHT", -one, one); t.inner[4]:SetWidth(one)
    t.head:ClearAllPoints()
    t.head:SetPoint("TOPLEFT", t, "TOPLEFT", 2 * one, -2 * one)
    t.head:SetPoint("TOPRIGHT", t, "TOPRIGHT", -2 * one, -2 * one)
    t.head:SetHeight(20 * k)
    t.headLine:ClearAllPoints()
    t.headLine:SetPoint("TOPLEFT", t.head, "BOTTOMLEFT", 0, 0)
    t.headLine:SetPoint("TOPRIGHT", t.head, "BOTTOMRIGHT", 0, 0)
    t.headLine:SetHeight(one)
    t.logo:SetSize(16 * k, 16 * k)
    t.logo:ClearAllPoints()
    t.logo:SetPoint("LEFT", t.head, "LEFT", 4 * k, 0)
    Font(t.title, 11, false, k)
    t.title:ClearAllPoints()
    t.title:SetPoint("LEFT", t.logo, "RIGHT", 4 * k, 0)
    t.close:SetSize(16 * k, 16 * k)
    t.close:ClearAllPoints()
    t.close:SetPoint("RIGHT", t.head, "RIGHT", -3 * k, 0)
    t.dp:Layout(k)
    t.dp:ClearAllPoints()
    t.dp:SetPoint("TOPLEFT", t, "TOPLEFT", 9 * k, -33 * k)
    t.big:SetSize(32 * k, 45 * k)
    t.big:ClearAllPoints()
    t.big:SetPoint("TOPLEFT", t, "TOPLEFT", 13 * k, -31 * k)
    Font(t.text, 11, true, k)
    Font(t.text2, 11, false, k)
    Font(t.opt, 11, false, k)
    t.text:ClearAllPoints()
    t.text:SetPoint("TOPLEFT", t, "TOPLEFT", 56 * k, -36 * k)
    t.text:SetPoint("RIGHT", t, "RIGHT", -8 * k, 0)
    t.text2:ClearAllPoints()
    t.text2:SetPoint("TOPLEFT", t.text, "BOTTOMLEFT", 0, -3 * k)
    t.text2:SetPoint("RIGHT", t, "RIGHT", -8 * k, 0)
    t.opt:ClearAllPoints()
    t.opt:SetPoint("BOTTOMRIGHT", t, "BOTTOMRIGHT", -8 * k, 6 * k)
end

local function ToastSlide(t, dir)
    local h = TOAST_H * (t.k or 1)
    t.slideT = 0
    t.slideDir = dir
    t:SetScript("OnUpdate", function(self, el)
        self.slideT = self.slideT + el
        local p = min(1, self.slideT / TOAST_SLIDE)
        local e = 1 - (1 - p) * (1 - p)
        local y = (self.slideDir > 0) and (-h + h * e) or (-h * e)
        self:ClearAllPoints()
        self:SetPoint("BOTTOMLEFT", self.clip, "BOTTOMLEFT", 0, y)
        if p >= 1 then
            self:SetScript("OnUpdate", nil)
            if self.slideDir < 0 then
                self.clip:Hide()
                self.busy = false
            end
        end
    end)
end

-- o: { title, text, text2, icon = contact|"player"|nil, sound, onClick }
function MSN:Toast(o)
    if not (ns.db and ns.db.enabled and ns.root and ns.screen and ns.layout and ns.layout.px) then return end
    local i = ToastSlotFree()
    if not i then return end
    local t = toasts[i] or BuildToast(i)
    local k = self:K()
    t.k = k
    t.busy = true
    t.token = (t.token or 0) + 1
    LayoutToast(t, i, k)
    t.title:SetText(o.title or "MSN Messenger")
    t.text:SetText(o.text or "")
    t.text2:SetText(o.text2 or "")
    if o.pic then
        MSN.SetIcon(t.big, o.pic)
        t.big:Show()
        t.dp:Hide()
    else
        if o.icon then MSN.SetDisplayPicture(t.dp.pic, o.icon) else MSN.SetIcon(t.dp.pic, "dp_default") end
        t.big:Hide()
        t.dp:Show()
    end
    t.onClick = o.onClick
    t:ClearAllPoints()
    t:SetPoint("BOTTOMLEFT", t.clip, "BOTTOMLEFT", 0, -TOAST_H * k)
    t.clip:Show()
    t:Show()
    ToastSlide(t, 1)
    if o.sound then self:PlaySound(o.sound) end
    local token = t.token
    local function expire()
        if t.token ~= token or not t.busy then return end
        if t.hover then C_Timer.After(1.5, expire) return end
        MSN:HideToast(t)
    end
    C_Timer.After(TOAST_TIME, expire)
end

function MSN:HideToast(t, now)
    if not t or not t.busy then return end
    t.token = (t.token or 0) + 1
    if now then
        t:SetScript("OnUpdate", nil)
        t.clip:Hide()
        t.busy = false
    else
        ToastSlide(t, -1)
    end
end

---------------------------------------------------------------------------------------------------
-- the contact list window
---------------------------------------------------------------------------------------------------
local CL = {}
MSN.list = CL

local W_OUT, H_OUT = 268, 560
local MENU_H, HDR_H, TB_H, TAB_W, FOOT_H, ROW_H, GROUP_H = 20, 78, 27, 28, 26, 19, 20

local MENUS = {
    { "File", function()
        local out = MSN:SignedOut()
        return {
            { text = out and "Sign In" or "Sign Out", func = function() if out then MSN:SignIn() else MSN:SignOut() end end },
            { sep = true },
            { text = "My Status", disabled = true },
            { text = "Show WoW Friends List", func = function() MSN:ShowBlizzardFriends() end },
            { sep = true },
            { text = "Close", func = function() if CL.win then pcall(CL.win.Close, CL.win) end end },
            { text = "Exit", func = function()
                MSN:SignOut()
                if CL.win then pcall(CL.win.Close, CL.win) end
            end },
        }
    end },
    { "Contacts", function()
        local m = DB() or { collapsed = {} }
        local sel = CL.selected and contacts[CL.selected]
        return {
            { text = "Add a Contact...", icon = "i_add", func = function() MSN:AddContactWizard() end },
            { text = "Delete a Contact", disabled = not (sel and sel.kind == "wow"), func = function() MSN:DeleteContact(sel) end },
            { text = "View Profile", disabled = not sel, func = function() MSN:ViewProfile(sel) end },
            { sep = true },
            { text = "Show Offline Contacts", checked = not m.hideOffline, func = function()
                m.hideOffline = not m.hideOffline; MSN:RefreshList() end },
            { text = "Show Blocked Contacts", checked = not m.hideBlocked, func = function()
                m.hideBlocked = not m.hideBlocked; MSN:RefreshList() end },
            { text = "Refresh Contact List", func = function() MSN:ShowFriendsData(); MSN:QueueRefresh(0.3) end },
        }
    end },
    { "Actions", function()
        local sel = CL.selected and contacts[CL.selected]
        return {
            { text = "Send an Instant Message", icon = "i_im", disabled = not sel,
              func = function() if ns.MSNChat then ns.MSNChat:Open(sel.key, true) end end },
            { text = "Send a Nudge", icon = "i_nudge", disabled = not (sel and sel.online),
              func = function() if ns.MSNChat then ns.MSNChat:Open(sel.key, true); ns.MSNChat:Nudge(sel.key) end end },
            { text = "Invite to Group", disabled = not (sel and sel.online), func = function() MSN:InviteContact(sel) end },
        }
    end },
    { "Tools", function()
        local db = ns.db or {}
        local function toggle(key) if ns.Set then ns:Set(key, not db[key]) end end
        return {
            { text = "Show Whispers in MSN Messenger", checked = db.msnWhispers, func = function() toggle("msnWhispers") end },
            { text = "Open MSN Messenger with the Social Key", checked = db.msnFriends, func = function() toggle("msnFriends") end },
            { text = "Play MSN Sounds", checked = db.msnSound, func = function() toggle("msnSound") end },
            { sep = true },
            { text = "Clear Conversation History", func = function()
                local m = DB(); if m then wipe(m.hist) end
                if ns.MSNChat and ns.MSNChat.ClearAll then ns.MSNChat:ClearAll() end
            end },
        }
    end },
    { "Help", function()
        return {
            { text = "About MSN Messenger", func = function()
                MSN:Alert("About MSN Messenger", "MSN Messenger\nVersion 7.5 (7.5.0322)\n\n"
                    .. "Copyright (c) 2005 Microsoft Corporation.\nRunning inside RetroCRT " .. (ns.VERSION or "") .. ".", "info")
            end },
        }
    end },
}
MSN.MENUS_LIST = MENUS

-- a Luna-style menu bar (File Edit ...) inside a client frame; defs = { { "File", fn -> items }, ... }
function MSN.MenuBar(parent)
    local bar = CreateFrame("Frame", nil, parent)
    bar.bg = Rect(bar, "BACKGROUND", 0)
    bar.bg:SetAllPoints(bar)
    Grad(bar.bg, "f6f8fc", "e7edf7")
    bar.line = Rect(bar, "BORDER", 0, Hex("c5d2e6"))
    bar.items = {}
    function bar:Set(defs, k)
        self.defs = defs
        for i, d in ipairs(defs) do
            local b = self.items[i]
            if not b then
                b = CreateFrame("Button", nil, self)
                b:RegisterForClicks("LeftButtonDown")
                b.hl = Rect(b, "BACKGROUND", 0, Hex("316ac5"))
                b.hl:SetAllPoints(b)
                b.hl:Hide()
                b.text = FS(b, "OVERLAY", 11, false, nil, k)
                b.text:SetPoint("CENTER", b, "CENTER", 0, 0)
                b.text:SetJustifyH("CENTER")
                b:SetScript("OnEnter", function(me)
                    me.hl:Show(); me.text:SetTextColor(1, 1, 1, 1)
                    if MSN.MenuShown() and bar.openIndex and bar.openIndex ~= me.index then me:Click() end
                end)
                b:SetScript("OnLeave", function(me)
                    if bar.openIndex ~= me.index then me.hl:Hide(); me.text:SetTextColor(0, 0, 0, 1) end
                end)
                b:SetScript("OnClick", function(me)
                    local def = bar.defs[me.index]
                    if not def then return end
                    local ok, items = pcall(def[2])
                    if not ok then Report(items) return end
                    bar.openIndex = me.index
                    for _, o in ipairs(bar.items) do
                        if o ~= me then o.hl:Hide(); o.text:SetTextColor(0, 0, 0, 1) end
                    end
                    me.hl:Show(); me.text:SetTextColor(1, 1, 1, 1)
                    MSN.ShowMenu(items, me, function()
                        bar.openIndex = nil
                        me.hl:Hide(); me.text:SetTextColor(0, 0, 0, 1)
                    end)
                end)
                self.items[i] = b
            end
            b.index = i
            b.text:SetText(d[1])
            b:Show()
        end
        for i = #defs + 1, #self.items do self.items[i]:Hide() end
    end
    function bar:Layout(k, w)
        self:SetSize(w, MENU_H * k)
        self.line:ClearAllPoints()
        self.line:SetPoint("BOTTOMLEFT", self, "BOTTOMLEFT", 0, 0)
        self.line:SetPoint("BOTTOMRIGHT", self, "BOTTOMRIGHT", 0, 0)
        self.line:SetHeight(One(k))
        local x = 2 * k
        for i, b in ipairs(self.items) do
            if b:IsShown() then
                Font(b.text, 11, false, k)
                b.text:SetText(b.text:GetText() or "")
                local tw = b.text:GetStringWidth() + 14 * k
                b:SetSize(tw, (MENU_H - 2) * k)
                b:ClearAllPoints()
                b:SetPoint("TOPLEFT", self, "TOPLEFT", x, -1 * k)
                x = x + tw
            end
        end
    end
    return bar
end

local function IconButton(parent, icon, tip, onClick, size)
    local b = CreateFrame("Button", nil, parent)
    b:RegisterForClicks("LeftButtonUp")
    b.hl = Rect(b, "BACKGROUND", 0, 1, 1, 1, 1)
    b.hl:SetAlpha(0)
    b.hl:SetAllPoints(b)
    b.edge = Border(b, "BORDER", "9db7e0")
    for _, e in ipairs(b.edge) do e:Hide() end
    b.icon = b:CreateTexture(nil, "ARTWORK")
    MSN.SetIcon(b.icon, icon)
    b.icon:SetPoint("CENTER", b, "CENTER", 0, 0)
    b.iconSize = size or 16
    b:SetScript("OnEnter", function(self)
        self.hl:SetColorTexture(Hex("ffffff")); self.hl:SetAlpha(0.7)
        for _, e in ipairs(self.edge) do e:Show() end
    end)
    b:SetScript("OnLeave", function(self)
        self.hl:SetAlpha(0)
        for _, e in ipairs(self.edge) do e:Hide() end
    end)
    b:SetScript("OnClick", function(self, button) if onClick then SafeRun(onClick, self, button) end end)
    if tip then Tip(b, tip) end
    function b:Layout(k, w, h)
        self:SetSize((w or 22) * k, (h or 22) * k)
        self.icon:SetSize(self.iconSize * k, self.iconSize * k)
        PlaceBorder(self.edge, self, One(k))
    end
    return b
end
MSN.IconButton = IconButton

function CL:Build()
    if self.win then return self.win end
    local dw, dh = 1024, 738
    if ns.WM and ns.WM.DesktopSize then
        local ok, a, b = pcall(ns.WM.DesktopSize, ns.WM)
        if ok and tonumber(a) and tonumber(b) then dw, dh = a, b end
    end
    local win = MSN.NewWindow({
        id = "msnmsgr", title = "MSN Messenger", icon = MSN.IconSpec("w_msn"),
        w = W_OUT, h = min(H_OUT, floor(dh - 20)), minW = 210, minH = 330,
        x = floor(max(0, dw - W_OUT - 14)), y = 12,
        resizable = true, maximizable = true, taskbar = true,
        onClose = function() HideMenu(); return nil end,
        onResize = function() CL:Layout() end,
        onShow = function() CL:OnShow() end,
        onBlur = function()
            -- clicking back into the game gives the keyboard back to it
            if CL.hdr then CL.hdr.pmBtn.box.edit:ClearFocus() end
            if CL.tb then CL.tb.search.edit:ClearFocus() end
        end,
    })
    if not win then return nil end
    self.win = win
    local c = win.content
    local k = WinK(win)
    self.k = k

    c.bg = Rect(c, "BACKGROUND", 0, 1, 1, 1, 1)
    c.bg:SetAllPoints(c)

    self.menubar = MSN.MenuBar(c)
    self.menubar:Set(MENUS, k)

    -- header
    local hdr = CreateFrame("Frame", nil, c)
    self.hdr = hdr
    hdr.bg = hdr:CreateTexture(nil, "BACKGROUND", nil, 0)
    hdr.bg:SetAllPoints(hdr)
    hdr.wave = hdr:CreateTexture(nil, "BACKGROUND", nil, 1)
    hdr.wave:SetTexture(MEDIA .. "msn_swoosh")
    hdr.line = Rect(hdr, "BORDER", 0, Hex("a5bde0"))
    hdr.fly = hdr:CreateTexture(nil, "BORDER", nil, 1)
    MSN.SetIcon(hdr.fly, "logo_small")
    hdr.dp = MSN.DisplayPicture(hdr, 50, k)
    hdr.dp:EnableMouse(true)
    hdr.dp:SetScript("OnMouseUp", function() SafeRun(CL.StatusMenu, CL, hdr.nameBtn) end)

    local nb = CreateFrame("Button", nil, hdr)
    hdr.nameBtn = nb
    nb:RegisterForClicks("LeftButtonUp")
    nb.name = FS(nb, "OVERLAY", 13, true, { Hex("000000") }, k)
    nb.name:SetWordWrap(false)
    nb.status = FS(nb, "OVERLAY", 11, false, { Hex("4b5d7d") }, k)
    nb.status:SetWordWrap(false)
    nb.arrow = nb:CreateTexture(nil, "ARTWORK")
    MSN.SetIcon(nb.arrow, "a_down")
    nb.hl = Rect(nb, "BACKGROUND", 0, 1, 1, 1, 1)
    nb.hl:SetAlpha(0)
    nb.hl:SetAllPoints(nb)
    nb.edge = Border(nb, "BORDER", "9db7e0")
    for _, e in ipairs(nb.edge) do e:Hide() end
    nb:SetScript("OnEnter", function(self) self.hl:SetAlpha(0.6); for _, e in ipairs(self.edge) do e:Show() end end)
    nb:SetScript("OnLeave", function(self) self.hl:SetAlpha(0); for _, e in ipairs(self.edge) do e:Hide() end end)
    nb:SetScript("OnClick", function(self) SafeRun(CL.StatusMenu, CL, self) end)

    local pm = CreateFrame("Button", nil, hdr)
    hdr.pmBtn = pm
    pm:RegisterForClicks("LeftButtonUp")
    pm.text = FS(pm, "OVERLAY", 11, false, { Hex("5e6f8f") }, k)
    pm.text:SetWordWrap(false)
    pm.arrow = pm:CreateTexture(nil, "ARTWORK")
    MSN.SetIcon(pm.arrow, "a_down")
    pm.hl = Rect(pm, "BACKGROUND", 0, 1, 1, 1, 1)
    pm.hl:SetAlpha(0)
    pm.hl:SetAllPoints(pm)
    pm.edge = Border(pm, "BORDER", "9db7e0")
    for _, e in ipairs(pm.edge) do e:Hide() end
    pm:SetScript("OnEnter", function(self) self.hl:SetAlpha(0.6); for _, e in ipairs(self.edge) do e:Show() end end)
    pm:SetScript("OnLeave", function(self) self.hl:SetAlpha(0); for _, e in ipairs(self.edge) do e:Hide() end end)
    pm:SetScript("OnClick", function() CL:EditPM() end)
    pm.box = MSN.EditBox(hdr, false, k, 11)
    pm.box:Hide()
    pm.box.edit:SetMaxLetters(128)
    pm.box.edit:SetScript("OnEnterPressed", function(self)
        MSN:SetPersonalMessage(self:GetText())
        self:ClearFocus()
    end)
    pm.box.edit:SetScript("OnEditFocusLost", function() pm.box:Hide(); pm:Show() end)
    pm.box.edit:SetScript("OnEscapePressed", function(self) self:ClearFocus() end)

    -- mail (the game's mailbox as the Hotmail inbox)
    local mail = CreateFrame("Button", nil, hdr)
    hdr.mail = mail
    mail.icon = mail:CreateTexture(nil, "ARTWORK")
    MSN.SetIcon(mail.icon, "i_mail")
    mail.text = FS(mail, "OVERLAY", 11, false, { Hex("0b47c9") }, k)
    mail.text:SetWordWrap(false)
    Tip(mail, function()
        local ok, has = Call(HasNewMail)
        return (ok and has) and "You have new mail. Visit a mailbox to read it." or "No new e-mail messages"
    end)

    -- toolbar
    local tb = CreateFrame("Frame", nil, c)
    self.tb = tb
    tb.bg = Rect(tb, "BACKGROUND", 0)
    tb.bg:SetAllPoints(tb)
    Grad(tb.bg, "fbfcfe", "e3eaf6")
    tb.line = Rect(tb, "BORDER", 0, Hex("c5d2e6"))
    tb.buttons = {
        IconButton(tb, "i_add", "Add a Contact", function() MSN:AddContactWizard() end),
        IconButton(tb, "i_im", "Send an Instant Message", function()
            local sel = CL.selected and contacts[CL.selected]
            if sel and ns.MSNChat then ns.MSNChat:Open(sel.key, true) else CL:PickContact() end
        end),
        IconButton(tb, "i_file", "Send a File or Photo", function()
            MSN:Alert("Send a File", "To send items to a contact, use the in-game mail or a trade window.", "info")
        end),
        IconButton(tb, "i_search", "Search for a Contact", function() CL:EditSearch() end),
    }
    tb.search = MSN.EditBox(tb, false, k, 11)
    tb.search.edit:SetMaxLetters(40)
    tb.search.hint = FS(tb.search, "OVERLAY", 11, false, { Hex("9aa6b8") }, k)
    tb.search.hint:SetText("Find a contact...")
    tb.search.edit:SetScript("OnTextChanged", function(self)
        local t = self:GetText() or ""
        tb.search.hint:SetShown(t == "" and not self:HasFocus())
        CL.filter = (t ~= "") and t:lower() or nil
        MSN:RefreshList()
    end)
    tb.search.edit:SetScript("OnEditFocusGained", function() tb.search.hint:Hide() end)
    tb.search.edit:SetScript("OnEditFocusLost", function(self) tb.search.hint:SetShown((self:GetText() or "") == "") end)
    tb.search.edit:SetScript("OnEnterPressed", function(self)
        self:ClearFocus()
        local first
        for _, key in ipairs(order) do if key:sub(1, 1) ~= "#" then first = key break end end
        if first and ns.MSNChat then ns.MSNChat:Open(first, true) end
    end)

    -- left tab strip (MSN 7 tabs)
    local tabs = CreateFrame("Frame", nil, c)
    self.tabs = tabs
    tabs.bg = Rect(tabs, "BACKGROUND", 0)
    tabs.bg:SetAllPoints(tabs)
    Grad(tabs.bg, "dfe9f8", "f3f7fd", true)
    tabs.line = Rect(tabs, "BORDER", 0, Hex("b9cbe6"))
    tabs.items = {
        IconButton(tabs, "i_contacts", "Contacts", function() end),
        IconButton(tabs, "i_today", "MSN Today", function()
            MSN:Alert("MSN Today", "Today in Azeroth: " .. (date("%A, %B %d") or "") .. ".\n\nNo news is good news.", "info")
        end),
        IconButton(tabs, "i_wow", "World of Warcraft", function() end),
    }
    tabs.sel = Rect(tabs, "BORDER", 1, 1, 1, 1, 1)
    tabs.selEdge = Border(tabs, "BORDER", "9db7e0", 2)

    -- list
    self.scroll = MSN.Scroller(c)
    self.rows = {}

    -- footer
    local foot = CreateFrame("Frame", nil, c)
    self.foot = foot
    foot.bg = Rect(foot, "BACKGROUND", 0)
    foot.bg:SetAllPoints(foot)
    Grad(foot.bg, "f4f7fc", "dde7f6")
    foot.line = Rect(foot, "BORDER", 0, Hex("c5d2e6"))
    foot.add = CreateFrame("Button", nil, foot)
    foot.add.icon = foot.add:CreateTexture(nil, "ARTWORK")
    MSN.SetIcon(foot.add.icon, "i_add")
    foot.add.text = FS(foot.add, "OVERLAY", 11, false, { Hex("0b47c9") }, k)
    foot.add.text:SetText("Add a Contact")
    foot.add:SetScript("OnClick", function() MSN:AddContactWizard() end)
    foot.add:SetScript("OnEnter", function(self) self.text:SetTextColor(Hex("e57d00")) end)
    foot.add:SetScript("OnLeave", function(self) self.text:SetTextColor(Hex("0b47c9")) end)

    -- sign-in / signed-out page (covers everything under the menu bar)
    local si = CreateFrame("Frame", nil, c)
    self.signin = si
    si:SetFrameLevel(c:GetFrameLevel() + 20)
    si:EnableMouse(true)
    si.bg = si:CreateTexture(nil, "BACKGROUND")
    si.bg:SetAllPoints(si)
    Grad(si.bg, "ffffff", "d6e3f6")
    si.swoosh = si:CreateTexture(nil, "BORDER")
    si.swoosh:SetTexture(MEDIA .. "msn_swoosh")
    si.swoosh:SetTexCoord(0, 1, 0, 171 / 256)
    si.logo = si:CreateTexture(nil, "ARTWORK")
    MSN.SetIcon(si.logo, "banner")
    si.anim = si:CreateTexture(nil, "ARTWORK", nil, 1)
    si.anim:SetTexture(MEDIA .. "msn_signin")
    MSN.SigninFrame(si.anim, 0)
    si.text = FS(si, "OVERLAY", 12, true, { Hex("1f3c8f") }, k)
    si.text:SetJustifyH("CENTER")
    si.addr = FS(si, "OVERLAY", 11, false, { Hex("4b5d7d") }, k)
    si.addr:SetJustifyH("CENTER")
    si.btn = MSN.Button(si, "Sign In", 90, 23, function() MSN:SignIn() end, k)
    si.cancel = MSN.Button(si, "Cancel", 90, 23, function() MSN:SignOut() end, k)
    si:Hide()

    self:Layout(MSN.ClientSize(win))
    return win
end

function CL:LayoutSignin(k, cw, ch)
    local si = self.signin
    si:ClearAllPoints()
    si:SetPoint("TOPLEFT", self.win.content, "TOPLEFT", 0, -MENU_H * k)
    si:SetSize(cw, ch - MENU_H * k)
    si.swoosh:ClearAllPoints()
    si.swoosh:SetPoint("BOTTOMRIGHT", si, "BOTTOMRIGHT", 0, 0)
    si.swoosh:SetSize(cw, cw * 171 / 256)
    si.swoosh:SetAlpha(0.9)
    local lw = min(237, cw / k - 16)
    si.logo:SetSize(lw * k, lw * 50 / 237 * k)
    si.logo:ClearAllPoints()
    si.logo:SetPoint("TOP", si, "TOP", 0, -36 * k)
    si.anim:SetSize(72 * k, 54 * k)
    si.anim:ClearAllPoints()
    si.anim:SetPoint("TOP", si, "TOP", 0, -130 * k)
    Font(si.text, 12, true, k)
    Font(si.addr, 11, false, k)
    si.text:ClearAllPoints()
    si.text:SetPoint("TOP", si, "TOP", 0, -200 * k)
    si.addr:ClearAllPoints()
    si.addr:SetPoint("TOP", si.text, "BOTTOM", 0, -6 * k)
    si.btn:ClearAllPoints()
    si.btn:SetPoint("TOP", si.addr, "BOTTOM", 0, -18 * k)
    si.cancel:ClearAllPoints()
    si.cancel:SetPoint("TOP", si.addr, "BOTTOM", 0, -18 * k)
end

function CL:Layout(cw, ch)
    local win = self.win
    if not win then return end
    local k = WinK(win)
    self.k = k
    if not cw or not ch or cw <= 0 then cw, ch = MSN.ClientSize(win) end
    if not cw or cw <= 0 then return end
    self.cw, self.ch = cw, ch
    local c = win.content
    local one = One(k)

    self.menubar:ClearAllPoints()
    self.menubar:SetPoint("TOPLEFT", c, "TOPLEFT", 0, 0)
    self.menubar:Layout(k, cw)

    local y = MENU_H
    local hdr = self.hdr
    hdr:ClearAllPoints()
    hdr:SetPoint("TOPLEFT", c, "TOPLEFT", 0, -y * k)
    hdr:SetSize(cw, HDR_H * k)
    Grad(hdr.bg, "cfddf4", "f7f8fd")
    -- MSN 7.5's white swoosh across the header (texture is 256x171 at the top-left of the sheet)
    local sw = cw
    local sh = sw * 171 / 256
    local vis = min(1, HDR_H * k / sh)
    hdr.wave:ClearAllPoints()
    hdr.wave:SetPoint("BOTTOMLEFT", hdr, "BOTTOMLEFT", 0, 0)
    hdr.wave:SetPoint("BOTTOMRIGHT", hdr, "BOTTOMRIGHT", 0, 0)
    hdr.wave:SetHeight(sh * vis)
    hdr.wave:SetTexCoord(0, 1, (171 - 171 * vis) / 256, 171 / 256)
    hdr.wave:SetAlpha(0.85)
    hdr.line:ClearAllPoints()
    hdr.line:SetPoint("BOTTOMLEFT", hdr, "BOTTOMLEFT", 0, 0)
    hdr.line:SetPoint("BOTTOMRIGHT", hdr, "BOTTOMRIGHT", 0, 0)
    hdr.line:SetHeight(one)
    hdr.fly:SetSize(50 * k, 21 * k)
    hdr.fly:ClearAllPoints()
    hdr.fly:SetPoint("TOPRIGHT", hdr, "TOPRIGHT", -5 * k, -5 * k)
    hdr.dp:Layout(k)
    hdr.dp:ClearAllPoints()
    hdr.dp:SetPoint("TOPLEFT", hdr, "TOPLEFT", 9 * k, -11 * k)
    local textX = 68
    local textW = cw / k - textX - 52
    local nb = hdr.nameBtn
    Font(nb.name, 13, true, k)
    Font(nb.status, 11, false, k)
    nb:ClearAllPoints()
    nb:SetPoint("TOPLEFT", hdr, "TOPLEFT", (textX - 3) * k, -9 * k)
    nb:SetHeight(19 * k)
    nb.name:ClearAllPoints()
    nb.name:SetPoint("LEFT", nb, "LEFT", 3 * k, 0)
    nb.status:ClearAllPoints()
    nb.status:SetPoint("LEFT", nb.name, "RIGHT", 4 * k, -0.5 * k)
    nb.arrow:SetSize(16 * k, 16 * k)
    nb.arrow:ClearAllPoints()
    nb.arrow:SetPoint("LEFT", nb.status, "RIGHT", -1 * k, 0)
    PlaceBorder(nb.edge, nb, one)
    nb.maxW = textW
    local pm = hdr.pmBtn
    Font(pm.text, 11, false, k)
    pm:ClearAllPoints()
    pm:SetPoint("TOPLEFT", hdr, "TOPLEFT", (textX - 3) * k, -30 * k)
    pm:SetSize(max(40, cw / k - textX - 8) * k, 17 * k)
    pm.text:ClearAllPoints()
    pm.text:SetPoint("LEFT", pm, "LEFT", 3 * k, 0)
    pm.text:SetPoint("RIGHT", pm, "RIGHT", -16 * k, 0)
    pm.arrow:SetSize(16 * k, 16 * k)
    pm.arrow:ClearAllPoints()
    pm.arrow:SetPoint("RIGHT", pm, "RIGHT", 0, 0)
    PlaceBorder(pm.edge, pm, one)
    pm.box:ClearAllPoints()
    pm.box:SetAllPoints(pm)
    pm.box:Layout(k, 2)
    local mail = hdr.mail
    mail:ClearAllPoints()
    mail:SetPoint("TOPLEFT", hdr, "TOPLEFT", textX * k, -53 * k)
    mail:SetSize(50 * k, 16 * k)
    mail.icon:SetSize(16 * k, 16 * k)
    mail.icon:ClearAllPoints()
    mail.icon:SetPoint("LEFT", mail, "LEFT", 0, 0)
    Font(mail.text, 11, false, k)
    mail.text:ClearAllPoints()
    mail.text:SetPoint("LEFT", mail.icon, "RIGHT", 3 * k, 0)
    y = y + HDR_H

    local tb = self.tb
    tb:ClearAllPoints()
    tb:SetPoint("TOPLEFT", c, "TOPLEFT", 0, -y * k)
    tb:SetSize(cw, TB_H * k)
    tb.line:ClearAllPoints()
    tb.line:SetPoint("BOTTOMLEFT", tb, "BOTTOMLEFT", 0, 0)
    tb.line:SetPoint("BOTTOMRIGHT", tb, "BOTTOMRIGHT", 0, 0)
    tb.line:SetHeight(one)
    local bx = 4
    for i, b in ipairs(tb.buttons) do
        b:Layout(k, 23, 22)
        b:ClearAllPoints()
        b:SetPoint("LEFT", tb, "LEFT", bx * k, 0)
        bx = bx + 25
        if i == 3 then b:Hide() end
        if i == 4 then b:Hide() end
    end
    bx = bx - 50
    tb.search:ClearAllPoints()
    tb.search:SetPoint("LEFT", tb, "LEFT", (bx + 6) * k, 0)
    tb.search:SetPoint("RIGHT", tb, "RIGHT", -6 * k, 0)
    tb.search:SetHeight(19 * k)
    tb.search:Layout(k, 2)
    Font(tb.search.hint, 11, false, k)
    tb.search.hint:ClearAllPoints()
    tb.search.hint:SetPoint("LEFT", tb.search, "LEFT", 4 * k, 0)
    y = y + TB_H

    local tabs = self.tabs
    tabs:ClearAllPoints()
    tabs:SetPoint("TOPLEFT", c, "TOPLEFT", 0, -y * k)
    tabs:SetSize(TAB_W * k, ch - (y + FOOT_H) * k)
    tabs.line:ClearAllPoints()
    tabs.line:SetPoint("TOPRIGHT", tabs, "TOPRIGHT", 0, 0)
    tabs.line:SetPoint("BOTTOMRIGHT", tabs, "BOTTOMRIGHT", 0, 0)
    tabs.line:SetWidth(one)
    local ty = 6
    for i, b in ipairs(tabs.items) do
        b:Layout(k, 24, 24)
        b:ClearAllPoints()
        b:SetPoint("TOPLEFT", tabs, "TOPLEFT", 2 * k, -ty * k)
        ty = ty + 28
        if i == 1 then
            tabs.sel:ClearAllPoints()
            tabs.sel:SetPoint("TOPLEFT", b, "TOPLEFT", 0, 0)
            tabs.sel:SetPoint("BOTTOMRIGHT", b, "BOTTOMRIGHT", 2 * k, 0)
            PlaceBorder(tabs.selEdge, b, one)
        end
    end

    local listX = TAB_W
    local s = self.scroll
    s.holder:ClearAllPoints()
    s.holder:SetPoint("TOPLEFT", c, "TOPLEFT", listX * k, -y * k)
    s:Layout(k, cw - listX * k, ch - (y + FOOT_H) * k)

    local foot = self.foot
    foot:ClearAllPoints()
    foot:SetPoint("BOTTOMLEFT", c, "BOTTOMLEFT", 0, 0)
    foot:SetSize(cw, FOOT_H * k)
    foot.line:ClearAllPoints()
    foot.line:SetPoint("TOPLEFT", foot, "TOPLEFT", 0, 0)
    foot.line:SetPoint("TOPRIGHT", foot, "TOPRIGHT", 0, 0)
    foot.line:SetHeight(one)
    foot.add:ClearAllPoints()
    foot.add:SetPoint("LEFT", foot, "LEFT", 8 * k, 0)
    foot.add:SetSize(110 * k, 20 * k)
    foot.add.icon:SetSize(16 * k, 16 * k)
    foot.add.icon:ClearAllPoints()
    foot.add.icon:SetPoint("LEFT", foot.add, "LEFT", 0, 0)
    Font(foot.add.text, 11, false, k)
    foot.add.text:ClearAllPoints()
    foot.add.text:SetPoint("LEFT", foot.add.icon, "RIGHT", 4 * k, 0)

    self:LayoutSignin(k, cw, ch)
    MSN:UpdateSelf()
    self:Fill()
end

-- your own name / status / personal message in the header + the tray icon
function MSN:UpdateSelf()
    local st = STATUS_BY_KEY[(DB() or {}).status] or STATUS[1]
    local out = self:SignedOut()
    if ns.Taskbar then
        local tray = out and "tray_offline" or st.tray
        local a = ATLAS[tray]
        pcall(ns.Taskbar.SetTrayIcon, ns.Taskbar, "msn", UI_TEX, a[1] / 256, (a[1] + a[3]) / 256, a[2] / 256, (a[2] + a[4]) / 256)
    end
    local hdr = CL.hdr
    if not hdr then return end
    local k = CL.k or 1
    local nb = hdr.nameBtn
    nb.name:SetText(self:PlayerName())
    nb.status:SetText("(" .. (out and "Offline" or st.label) .. ")")
    local w = nb.name:GetStringWidth() + nb.status:GetStringWidth() + 4 * k + 18 * k
    local maxW = (nb.maxW or 150) * k
    if w > maxW then
        nb.name:SetWidth(max(20 * k, maxW - nb.status:GetStringWidth() - 22 * k))
        w = maxW
    else
        nb.name:SetWidth(nb.name:GetStringWidth() + 1)
    end
    nb:SetWidth(w + 6 * k)
    local pmText = self:PersonalMessage()
    local pm = hdr.pmBtn
    if pmText == "" then
        pm.text:SetTextColor(Hex("7d8aa3"))
        pm.text:SetText("<Type a personal message>")
    else
        pm.text:SetTextColor(Hex("2d3d5c"))
        pm.text:SetText(pmText)
    end
    MSN.SetDisplayPicture(hdr.dp.pic, "player")
    local ok, has = Call(HasNewMail)
    hdr.mail.text:SetText(((ok and has) and "(1)" or "(0)"))
end

function CL:EditPM()
    local pm = self.hdr and self.hdr.pmBtn
    if not pm then return end
    pm:Hide()
    pm.box:Show()
    pm.box.edit:SetText(MSN:PersonalMessage())
    pm.box.edit:SetFocus()
    pm.box.edit:HighlightText()
end

function CL:EditSearch()
    if self.tb then self.tb.search.edit:SetFocus() end
end

function CL:PickContact()
    MSN:Prompt({
        title = "Send an Instant Message", text = "Type the character name of the person you want to message:",
        hint = "Example: Thrall", okText = "OK", maxLetters = 64,
        onOK = function(v)
            v = Str(v)
            if v and v:gsub("%s", "") ~= "" and ns.MSNChat then
                ns.MSNChat:OpenName(v:gsub("^%s+", ""):gsub("%s+$", ""), true)
            end
        end,
    })
end

function CL:StatusMenu(anchor)
    local cur = (DB() or {}).status
    local items = {}
    for _, s in ipairs(STATUS) do
        items[#items + 1] = {
            text = s.label, icon = s.icon, bold = (s.key == cur),
            func = function() MSN:SetStatus(s.key) end,
        }
    end
    items[#items + 1] = { sep = true }
    items[#items + 1] = { text = "Change Personal Message...", func = function() CL:EditPM() end }
    items[#items + 1] = { text = MSN:SignedOut() and "Sign In" or "Sign Out",
        func = function() if MSN:SignedOut() then MSN:SignIn() else MSN:SignOut() end end }
    MSN.ShowMenu(items, anchor)
end

---------------------------------------------------------------------------------------------------
-- list rows
---------------------------------------------------------------------------------------------------
local function Row(i)
    local r = CL.rows[i]
    if r then return r end
    local s = CL.scroll
    r = CreateFrame("Button", nil, s.child)
    r:RegisterForClicks("LeftButtonUp", "RightButtonUp")
    r.sel = Rect(r, "BACKGROUND", 0, Hex("c4d6f7"))
    r.selEdge = Border(r, "BACKGROUND", "7da2ce", 1)
    r.hov = Rect(r, "BACKGROUND", 0, Hex("e7effc"))
    r.arrow = r:CreateTexture(nil, "ARTWORK")
    r.icon = r:CreateTexture(nil, "ARTWORK")
    r.text = FS(r, "OVERLAY", 11, false)
    r.text:SetWordWrap(false)
    r.text:SetJustifyV("MIDDLE")
    r:SetScript("OnEnter", function(self)
        if self.kind == "contact" and CL.selected ~= self.key then self.hov:Show() end
        if self.kind == "contact" then
            local c = contacts[self.key]
            if c then
                local st = CSTATUS[c.status] or CSTATUS.online
                local tip = c.name .. " (" .. (st.label or "Online") .. ")"
                if c.kind == "bn" and c.battleTag then tip = tip .. " - " .. c.battleTag end
                if c.kind == "wow" and c.online and c.level then
                    tip = tip .. " - Level " .. c.level .. " " .. (c.className or "")
                end
                self.tip = tip
                if ns.Taskbar and ns.Taskbar.ShowTipFor then ns.Taskbar.ShowTipFor(self) end
            end
        end
    end)
    r:SetScript("OnLeave", function(self)
        self.hov:Hide()
        if ns.Taskbar and ns.Taskbar.HideTip then ns.Taskbar.HideTip() end
    end)
    r:SetScript("OnClick", function(self, button)
        if self.kind == "group" then
            local m = DB()
            if m then m.collapsed[self.group] = not m.collapsed[self.group] end
            MSN:RefreshList()
            return
        end
        CL.selected = self.key
        CL:Fill()
        if button == "RightButton" then
            local c = contacts[self.key]
            if c then MSN:ContactMenu(c) elseif self.blockedName then
                local name = self.blockedName
                MSN.ShowMenu({ { text = "Unblock", func = function() MSN:BlockName(name, false) end } })
            end
        end
    end)
    r:SetScript("OnDoubleClick", function(self, button)
        if self.kind == "contact" and button == "LeftButton" and contacts[self.key] and ns.MSNChat then
            ns.MSNChat:Open(self.key, true)
        end
    end)
    CL.rows[i] = r
    return r
end

local GROUP_ORDER = { "bn", "online", "offline", "blocked" }
local GROUP_LABEL = { bn = "Battle.net", online = "Online", offline = "Offline", blocked = "Blocked" }

local function SortContacts(a, b)
    local ca, cb = contacts[a], contacts[b]
    local na, nb2 = Lower(ca.kind == "bn" and (ca.battleTag or ca.name) or ca.name),
                    Lower(cb.kind == "bn" and (cb.battleTag or cb.name) or cb.name)
    if ca.online ~= cb.online then return ca.online end
    return na < nb2
end

-- builds the display order: group header keys are "#<group>", blocked rows "!<name>"
local function BuildOrder()
    wipe(order)
    local m = DB() or { collapsed = {} }
    local groups = { bn = {}, online = {}, offline = {} }
    local filter = CL.filter
    for key, c in pairs(contacts) do
        local hay = (c.name or "") .. " " .. (c.battleTag or "") .. " " .. (c.char or "")
        if not filter or Lower(hay):find(filter, 1, true) then
            local g = groups[c.group]
            if g then g[#g + 1] = key end
        end
    end
    for _, g in pairs(groups) do tsort(g, SortContacts) end
    for _, gname in ipairs(GROUP_ORDER) do
        local list = groups[gname]
        local show = true
        if gname == "offline" and m.hideOffline then show = false end
        if gname == "blocked" then
            show = not m.hideBlocked and #blockedList > 0
            list = {}
            for _, n in ipairs(blockedList) do
                if not filter or n:lower():find(filter, 1, true) then list[#list + 1] = "!" .. n end
            end
        end
        if gname == "bn" and #list == 0 then show = false end
        if show then
            order[#order + 1] = "#" .. gname
            if not m.collapsed[gname] then
                for _, key in ipairs(list) do order[#order + 1] = key end
            end
        end
    end
end

local function GroupCount(gname)
    local on, total = 0, 0
    if gname == "blocked" then return #blockedList, #blockedList end
    for _, c in pairs(contacts) do
        if c.group == gname then
            total = total + 1
            if c.online then on = on + 1 end
        end
    end
    return on, total
end

function CL:Fill()
    if not self.win or not self.scroll then return end
    local k = self.k or 1
    local s = self.scroll
    local y = 3
    local one = One(k)
    local m = DB() or { collapsed = {} }
    for i, key in ipairs(order) do
        local r = Row(i)
        r:ClearAllPoints()
        r.key = key
        r.blockedName = nil
        local h
        if key:sub(1, 1) == "#" then
            local gname = key:sub(2)
            r.kind, r.group = "group", gname
            h = GROUP_H
            local on, total = GroupCount(gname)
            local label = GROUP_LABEL[gname] or gname
            if gname == "bn" then label = label .. " (" .. on .. "/" .. total .. ")"
            elseif gname == "offline" then label = label .. " (" .. total .. ")"
            else label = label .. " (" .. (gname == "online" and on or total) .. ")" end
            Font(r.text, 11, true, k)
            r.text:SetTextColor(Hex("1d2e5a"))
            r.text:SetText(label)
            MSN.SetIcon(r.arrow, m.collapsed[gname] and "a_closed" or "a_open")
            r.arrow:SetSize(16 * k, 16 * k)
            r.arrow:ClearAllPoints()
            r.arrow:SetPoint("LEFT", r, "LEFT", 2 * k, 0)
            r.arrow:Show()
            r.icon:Hide()
            r.text:ClearAllPoints()
            r.text:SetPoint("LEFT", r, "LEFT", 18 * k, 0)
            r.text:SetPoint("RIGHT", r, "RIGHT", -4 * k, 0)
            r.sel:Hide()
            for _, e in ipairs(r.selEdge) do e:Hide() end
        else
            r.kind = "contact"
            h = ROW_H
            local text, icon
            if key:sub(1, 1) == "!" then
                r.blockedName = key:sub(2)
                text = "|cff808080" .. key:sub(2) .. "|r"
                icon = "st_blocked"
            else
                local c = contacts[key] or { name = key:sub(3), status = "offline", online = false, kind = "wow" }
                local st = CSTATUS[c.status] or CSTATUS.online
                local blockedC = c.kind == "wow" and MSN:IsBlocked(c.whisper)
                icon = blockedC and "st_blocked" or st.icon
                text = c.name
                if st.label and c.online then text = text .. " (" .. st.label .. ")" end
                if c.pm and c.pm ~= "" then
                    text = text .. "|cff7b8698  -  " .. c.pm:gsub("|", "||") .. "|r"
                end
                if not c.online then text = "|cff6d6d6d" .. text .. "|r" end
            end
            Font(r.text, 11, false, k)
            r.text:SetTextColor(0, 0, 0, 1)
            r.text:SetText(text)
            r.arrow:Hide()
            MSN.SetIcon(r.icon, icon)
            r.icon:SetSize(16 * k, 16 * k)
            r.icon:ClearAllPoints()
            r.icon:SetPoint("LEFT", r, "LEFT", 16 * k, 0)
            r.icon:Show()
            r.text:ClearAllPoints()
            r.text:SetPoint("LEFT", r, "LEFT", 36 * k, 0)
            r.text:SetPoint("RIGHT", r, "RIGHT", -4 * k, 0)
            local selected = (CL.selected == key)
            r.sel:SetShown(selected)
            r.sel:ClearAllPoints()
            r.sel:SetPoint("TOPLEFT", r, "TOPLEFT", 12 * k, 0)
            r.sel:SetPoint("BOTTOMRIGHT", r, "BOTTOMRIGHT", -2 * k, 0)
            for _, e in ipairs(r.selEdge) do e:SetShown(selected) end
            if selected then
                local t, b, l, rr = r.selEdge[1], r.selEdge[2], r.selEdge[3], r.selEdge[4]
                t:ClearAllPoints(); t:SetPoint("TOPLEFT", r.sel); t:SetPoint("TOPRIGHT", r.sel); t:SetHeight(one)
                b:ClearAllPoints(); b:SetPoint("BOTTOMLEFT", r.sel); b:SetPoint("BOTTOMRIGHT", r.sel); b:SetHeight(one)
                l:ClearAllPoints(); l:SetPoint("TOPLEFT", r.sel); l:SetPoint("BOTTOMLEFT", r.sel); l:SetWidth(one)
                rr:ClearAllPoints(); rr:SetPoint("TOPRIGHT", r.sel); rr:SetPoint("BOTTOMRIGHT", r.sel); rr:SetWidth(one)
            end
        end
        r.hov:ClearAllPoints()
        r.hov:SetPoint("TOPLEFT", r, "TOPLEFT", 12 * k, 0)
        r.hov:SetPoint("BOTTOMRIGHT", r, "BOTTOMRIGHT", -2 * k, 0)
        r.hov:Hide()
        r:SetPoint("TOPLEFT", s.child, "TOPLEFT", 0, -y * k)
        r:SetSize(max(10, s:ContentWidth()), h * k)
        r:Show()
        y = y + h
    end
    for i = #order + 1, #self.rows do self.rows[i]:Hide() end
    s:SetContentHeight((y + 4) * k)
    -- width may have changed with the scrollbar
    for i = 1, #order do self.rows[i]:SetWidth(max(10, s:ContentWidth())) end
end

function MSN:RefreshList()
    BuildOrder()
    if CL.win then SafeRun(CL.Fill, CL) end
end

---------------------------------------------------------------------------------------------------
-- sign in / out, open / toggle
---------------------------------------------------------------------------------------------------
local signingIn = false

local function StopSigninAnim()
    local si = CL.signin
    if si then si:SetScript("OnUpdate", nil) end
end

function CL:ShowSignin(mode)
    local si = self.signin
    if not si then return end
    si:Show()
    if mode == "signing" then
        si.text:SetText("Signing in...")
        si.addr:SetText(MSN:PlayerAddress())
        si.btn:Hide()
        si.cancel:Show()
        local t0, last = 0, -1
        si:SetScript("OnUpdate", function(me, el)
            t0 = t0 + el
            local f = floor(t0 * 20) % 32          -- MSN's 32-frame spin at ~20 fps
            if f ~= last then
                last = f
                MSN.SigninFrame(me.anim, f)
            end
        end)
    else
        StopSigninAnim()
        si.text:SetText("You are not signed in.")
        si.addr:SetText(MSN:PlayerAddress())
        si.btn:Show()
        si.cancel:Hide()
        MSN.SigninFrame(si.anim, 0)
    end
end

function MSN:SignIn(instant)
    local m = DB()
    if not m then return end
    m.signedOut = false
    MSN.sessionSignedIn = true
    if not CL.win or instant then
        if CL.signin then StopSigninAnim(); CL.signin:Hide() end
        MSN:UpdateSelf()
        return
    end
    signingIn = true
    CL:ShowSignin("signing")
    MSN:ShowFriendsData()
    C_Timer.After(1.6, function()
        signingIn = false
        if MSN:SignedOut() then return end
        StopSigninAnim()
        if CL.signin then CL.signin:Hide() end
        MSN:UpdateSelf()
        MSN:QueueRefresh(0)
    end)
end

function MSN:SignOut()
    local m = DB()
    if not m then return end
    m.signedOut = true
    signingIn = false
    if CL.win then CL:ShowSignin("out") end
    MSN:UpdateSelf()
    if ns.MSNChat and ns.MSNChat.OnSignOut then SafeRun(ns.MSNChat.OnSignOut, ns.MSNChat) end
end

function CL:OnShow()
    MSN:ShowFriendsData()
    MSN:QueueRefresh(0.05)
    if MSN:SignedOut() then
        self:ShowSignin("out")
    elseif not MSN.sessionSignedIn then
        MSN:SignIn()
    elseif not signingIn and self.signin then
        StopSigninAnim()
        self.signin:Hide()
    end
end

function MSN:Open()
    if not self:Ready() then return end
    local win = CL:Build()
    if not win then return end
    local ok, err = pcall(function()
        if win:IsOpen() then
            if win:IsMinimized() then win:Restore() end
            win:Focus()
        else
            win:Open()
        end
    end)
    if not ok then Report(err) end
    SafeRun(CL.OnShow, CL)
end

function MSN:Close()
    if CL.win then pcall(CL.win.Close, CL.win) end
end

function MSN:Toggle()
    if not self:Ready() then return end
    local win = CL.win
    local ok, open, focused, mini = pcall(function()
        return win and win:IsOpen(), win and win:IsFocused(), win and win:IsMinimized()
    end)
    if ok and open and focused and not mini then
        self:Close()
    else
        self:Open()
    end
end

function MSN:IsOpen()
    local win = CL.win
    if not win then return false end
    local ok, v = pcall(win.IsOpen, win)
    return ok and v or false
end

---------------------------------------------------------------------------------------------------
-- friends list replacement (see the header for the taint notes)
---------------------------------------------------------------------------------------------------
local bindOwner = CreateFrame("Frame")
local toggleButton = CreateFrame("Button", "RetroCRT_MSNToggle", nil)
toggleButton:SetSize(1, 1)
toggleButton:EnableMouse(false)
toggleButton:RegisterForClicks("AnyUp", "AnyDown")
-- a CLICK binding may deliver the key press, the release or both (ActionButtonUseKeyDown): act on
-- the first one and swallow its partner
local lastToggle = -1
toggleButton:SetScript("OnClick", function()
    local now = GetTime()
    if now - lastToggle < 0.3 then return end
    lastToggle = now
    SafeRun(MSN.Toggle, MSN)
end)

local appliedKeys = ""
local bindPending = false
local bypass = false

local function WantReplace()
    local db = ns.db
    return db and db.enabled and db.msnFriends and MSN:Ready() and true or false
end

function MSN:ApplyBindings()
    if InCombatLockdown and InCombatLockdown() then
        bindPending = true
        return
    end
    bindPending = false
    local keys = {}
    if WantReplace() and GetBindingKey then
        local res = { pcall(GetBindingKey, "TOGGLESOCIAL") }
        if res[1] then
            for i = 2, #res do
                local key = Str(res[i])
                if key and key ~= "" then keys[#keys + 1] = key end
            end
        end
    end
    local sig = concat(keys, ",")
    if sig == appliedKeys then return end
    if ClearOverrideBindings then pcall(ClearOverrideBindings, bindOwner) end
    appliedKeys = ""
    if #keys > 0 and SetOverrideBindingClick then
        local okAll = true
        for _, key in ipairs(keys) do
            local ok = pcall(SetOverrideBindingClick, bindOwner, true, key, "RetroCRT_MSNToggle", "LeftButton")
            okAll = okAll and ok
        end
        if okAll then appliedKeys = sig else pcall(ClearOverrideBindings, bindOwner) end
    end
end

local friendsHooked = false
local function HookFriendsFrame()
    if friendsHooked then return end
    local ff = _G.FriendsFrame
    if not ff or not ff.HookScript then return end
    friendsHooked = true
    ff:HookScript("OnShow", function(self)
        if bypass or not WantReplace() then return end
        local tab = self.selectedTab
        if (tab == nil) and PanelTemplates_GetSelectedTab then
            local ok, t = pcall(PanelTemplates_GetSelectedTab, self)
            if ok then tab = t end
        end
        if tab ~= nil and tab ~= 1 then return end     -- Who / Raid / Quick Join tabs open normally
        local hdr = _G.FriendsTabHeader
        if hdr and hdr.selectedTab and hdr.selectedTab ~= 1 then return end
        C_Timer.After(0, function()
            if bypass or not WantReplace() then return end
            local f = _G.FriendsFrame
            if f and f:IsShown() then
                local ok = HideUIPanel and pcall(HideUIPanel, f)
                if not ok then pcall(f.Hide, f) end
                MSN:Open()
            end
        end)
    end)
    ff:HookScript("OnHide", function() bypass = false end)
end

function MSN:ShowBlizzardFriends()
    HookFriendsFrame()
    bypass = true
    local ok = false
    if ToggleFriendsFrame then ok = pcall(ToggleFriendsFrame, 1) end
    if not ok and _G.FriendsFrame and ShowUIPanel then pcall(ShowUIPanel, _G.FriendsFrame) end
    C_Timer.After(0.5, function()
        local f = _G.FriendsFrame
        if not (f and f:IsShown()) then bypass = false end
    end)
end

---------------------------------------------------------------------------------------------------
-- tray, app registration, events
---------------------------------------------------------------------------------------------------
local function TrayMenu()
    local cur = (DB() or {}).status
    local items = {
        { text = "Open MSN Messenger", bold = true, func = function() MSN:Open() end },
        { sep = true },
    }
    if MSN:SignedOut() then
        items[#items + 1] = { text = "Sign In", func = function() MSN:Open(); MSN:SignIn() end }
    else
        for _, s in ipairs(STATUS) do
            items[#items + 1] = { text = s.label, icon = s.icon, bold = (s.key == cur),
                func = function() MSN:SetStatus(s.key) end }
        end
        items[#items + 1] = { sep = true }
        items[#items + 1] = { text = "Sign Out", func = function() MSN:SignOut() end }
    end
    items[#items + 1] = { text = "Exit", func = function() MSN:SignOut(); MSN:Close() end }
    MSN.ShowMenu(items, nil)
end

local registered = false
local function Register()
    if registered or not ns.WM then return end
    registered = true
    if ns.WM.RegisterApp then
        local ok, err = pcall(ns.WM.RegisterApp, ns.WM, {
            id = "msnmsgr", name = "MSN Messenger", icon = MSN.IconSpec("w_msn"),
            launch = function() MSN:Open() end,
            startMenu = "pinned", desktop = true, order = 30,
        })
        if not ok then Report(err) end
    end
end

local function SetupTray()
    local T = ns.Taskbar
    if not T then return end
    pcall(T.SetTrayIconClick, T, "msn", function(_, button)
        if button == "RightButton" then TrayMenu() else MSN:Open() end
    end)
    pcall(T.SetTrayIconTip, T, "msn", function()
        if MSN:SignedOut() then return "MSN Messenger - Not Signed In" end
        return "MSN Messenger - " .. MSN:StatusLabel()
    end)
end

local events = CreateFrame("Frame")
local EVENTS = {
    "PLAYER_LOGIN", "PLAYER_ENTERING_WORLD", "FRIENDLIST_UPDATE", "IGNORELIST_UPDATE",
    "BN_FRIEND_INFO_CHANGED", "BN_FRIEND_ACCOUNT_ONLINE", "BN_FRIEND_ACCOUNT_OFFLINE",
    "BN_FRIEND_LIST_SIZE_CHANGED", "BN_CONNECTED", "BN_DISCONNECTED", "BN_INFO_CHANGED",
    "PLAYER_FLAGS_CHANGED", "UPDATE_BINDINGS", "PLAYER_REGEN_ENABLED", "ADDON_LOADED",
    "UPDATE_PENDING_MAIL", "UNIT_PORTRAIT_UPDATE", "PLAYER_LEVEL_UP",
}
for _, e in ipairs(EVENTS) do pcall(events.RegisterEvent, events, e) end

local bindQueued = false
local function QueueBindings()
    if bindQueued then return end
    bindQueued = true
    C_Timer.After(0, function()
        bindQueued = false
        SafeRun(MSN.ApplyBindings, MSN)
    end)
end

events:SetScript("OnEvent", function(_, event, a1)
    if event == "FRIENDLIST_UPDATE" or event == "IGNORELIST_UPDATE" or event:sub(1, 3) == "BN_" then
        MSN:QueueRefresh()
    elseif event == "PLAYER_FLAGS_CHANGED" then
        if a1 == "player" or IsSecret(a1) then SafeRun(SyncFromGame) end
    elseif event == "UPDATE_BINDINGS" then
        QueueBindings()
    elseif event == "PLAYER_REGEN_ENABLED" then
        if bindPending then QueueBindings() end
    elseif event == "ADDON_LOADED" then
        HookFriendsFrame()
    elseif event == "PLAYER_LOGIN" or event == "PLAYER_ENTERING_WORLD" then
        HookFriendsFrame()
        Register()
        SetupTray()
        QueueBindings()
        MSN:ShowFriendsData()
        MSN:QueueRefresh(0.5)
        SafeRun(SyncFromGame)
    elseif event == "UPDATE_PENDING_MAIL" then
        local ok, has = Call(HasNewMail)
        has = ok and not IsSecret(has) and has and true or false
        if has and not MSN.hadMail and armed and not MSN:SignedOut() then
            -- the game's mailbox is the Hotmail inbox
            MSN:Toast({ pic = "toast_mail", title = "MSN Messenger", text = "You have new mail.",
                        text2 = "Visit a mailbox to read it.", sound = "msn_mail" })
        end
        MSN.hadMail = has
        SafeRun(MSN.UpdateSelf, MSN)
    elseif event == "UNIT_PORTRAIT_UPDATE" or event == "PLAYER_LEVEL_UP" then
        if event ~= "UNIT_PORTRAIT_UPDATE" or a1 == "player" then SafeRun(MSN.UpdateSelf, MSN) end
    end
end)

ns.RegisterCallback("INIT", function()
    DB()
    Register()
    SetupTray()
    HookFriendsFrame()
    QueueBindings()
    MSN:UpdateSelf()
end)

ns.RegisterCallback("SETTINGS", function(key)
    if key == nil or key == "msnFriends" or key == "enabled" then QueueBindings() end
end)

ns.RegisterCallback("ENABLED", function()
    QueueBindings()
    if ns.db and not ns.db.enabled then HideMenu() end
end)

ns.RegisterCallback("LAYOUT", function()
    if CL.win then SafeRun(function() CL:Layout(MSN.ClientSize(CL.win)) end) end
    HideMenu()
end)
