--[[ RetroCRT - Tray.lua
     The XP notification-area icons that are "hardware": the speaker and Safely Remove Hardware.

     Volume (speaker):
       * left click     = mute / unmute ALL game sound (CVar Sound_EnableAllSound 0/1); the icon turns
                          into XP's muted speaker (red no-entry sign), tooltip "Volume" / "Volume (Muted)".
                          The click waits the double-click time (0.3 s) so a double-click never blips
                          the sound off and on.
       * double click   = the XP "Volume Control" mixer (sndvol32) in a WM window.
       * right click    = the XP context menu: Open Volume Control (bold) / Adjust Audio Properties.
       Kept in sync with CVAR_UPDATE (Ctrl+S, the game's sound options, other add-ons).

     Volume Control (WM app "sndvol32", Start > All Programs > Accessories > Entertainment in XP):
       columns Volume Control / Music / Effects / Ambience / Dialog = Sound_MasterVolume /
       Sound_MusicVolume / Sound_SFXVolume / Sound_AmbienceVolume / Sound_DialogVolume (0..1) on
       vertical track bars, "Mute all" / "Mute" = Sound_EnableAllSound / Sound_EnableMusic /
       Sound_EnableSFX / Sound_EnableAmbience / Sound_EnableDialog, a Balance bar per column (the game
       has no stereo balance: it is remembered, nothing else), Options / Help menus, the device name in
       the status line. Releasing a volume slider plays the XP "Default Beep" like the real one.

     Safely Remove Hardware: click = the XP popup "Safely remove USB Mass Storage Device - Drive(E:)";
       choosing it = the "Safe To Remove Hardware" balloon (and the unplug sound a moment later), or,
       now and then, the classic "Problem Ejecting USB Mass Storage Device".

     State: ns.db.tray (balance per column, eject counter). Media: Media/xp_balloon_parts.tga (muted
     speaker icon), xp_tray_ding.ogg, xp_tray_unplug.ogg (tools/build_tray_assets.py). ]]

local ADDON, ns = ...

local Tray = {}
ns.Tray = Tray

local Kit = ns.XPKit
local floor, max, min = math.floor, math.max, math.min
local type, pcall, tostring, tonumber, ipairs = type, pcall, tostring, tonumber, ipairs

local MEDIA = ns.MEDIA or "Interface\\AddOns\\RetroCRT\\Media\\"
local PARTS = MEDIA .. "xp_balloon_parts"
local DOUBLE = 0.30

---------------------------------------------------------------------------------------------------
-- CVars
---------------------------------------------------------------------------------------------------
local function GetCV(name)
    local v
    if C_CVar and C_CVar.GetCVar then
        local ok, r = pcall(C_CVar.GetCVar, name)
        if ok then v = r end
    end
    if v == nil and GetCVar then
        local ok, r = pcall(GetCVar, name)
        if ok then v = r end
    end
    if Kit and Kit.IsSecret(v) then return nil end
    return v
end

local function SetCV(name, value)
    value = tostring(value)
    if C_CVar and C_CVar.SetCVar then
        local ok, r = pcall(C_CVar.SetCVar, name, value)
        if ok and r ~= false then return true end
    end
    if SetCVar then
        local ok = pcall(SetCVar, name, value)
        return ok
    end
    return false
end
Tray.GetCVar, Tray.SetCVar = GetCV, SetCV

local function On(name) return GetCV(name) ~= "0" end            -- toggles: "1" / "0"
local function Num(name, def)
    local v = tonumber(GetCV(name))
    if not v then return def or 1 end
    return min(max(v, 0), 1)
end

---------------------------------------------------------------------------------------------------
-- the speaker icon
---------------------------------------------------------------------------------------------------
function Tray:IsMuted() return not On("Sound_EnableAllSound") end

local shownMuted
function Tray:RefreshIcon()
    local tb = ns.Taskbar
    if not tb or not tb.SetTrayIcon then return end
    local muted = self:IsMuted()
    if muted == shownMuted then return end
    shownMuted = muted
    if muted then
        tb:SetTrayIcon("volume", PARTS, 96 / 128, 112 / 128, 32 / 64, 48 / 64)
    else
        tb:SetTrayIcon("volume", MEDIA .. "xp_icons", 40 / 128, 56 / 128, 8 / 32, 24 / 32)
    end
end

function Tray:SetMuted(on)
    SetCV("Sound_EnableAllSound", on and "0" or "1")
    shownMuted = nil
    self:RefreshIcon()
    self:RefreshMixer()
end

function Tray:ToggleMute()
    self:SetMuted(not self:IsMuted())
end

local function WMReady() return ns.WM and ns.WM.CreateWindow and true or false end

local function OpenAudioSettings()
    if InCombatLockdown and InCombatLockdown() then return false end
    if Settings and Settings.OpenToCategory and Settings.AUDIO_CATEGORY_ID then
        local ok = pcall(Settings.OpenToCategory, Settings.AUDIO_CATEGORY_ID)
        if ok then return true end
    end
    return false
end

local clickToken, lastClick = 0, nil
local function OnVolumeClick(icon, button)
    if ns.Taskbar and ns.Taskbar.HideTip then ns.Taskbar.HideTip() end
    if button == "RightButton" then
        clickToken = clickToken + 1
        lastClick = nil
        if ns.WM and ns.WM.PopupMenu then
            ns.WM:PopupMenu({
                { text = "Open Volume Control", bold = true, func = function() Tray:OpenMixer() end },
                { text = "Adjust Audio Properties", func = function()
                    if not OpenAudioSettings() then Tray:OpenMixer() end
                end },
            }, icon)
        else
            Tray:OpenMixer()
        end
        return
    end
    if button ~= "LeftButton" then return end
    local now = GetTime and GetTime() or 0
    if lastClick and now - lastClick < DOUBLE then
        -- double click: cancel the pending mute, open the mixer
        clickToken = clickToken + 1
        lastClick = nil
        Tray:OpenMixer()
        return
    end
    lastClick = now
    clickToken = clickToken + 1
    local my = clickToken
    if C_Timer and C_Timer.After then
        C_Timer.After(DOUBLE, function()
            if my ~= clickToken then return end
            lastClick = nil
            local ok, err = pcall(Tray.ToggleMute, Tray)
            if not ok and ns.ReportError then ns.ReportError(err) end
        end)
    else
        Tray:ToggleMute()
    end
end

---------------------------------------------------------------------------------------------------
-- Volume Control (sndvol32)
---------------------------------------------------------------------------------------------------
local CHANNELS = {
    { title = "Volume Control", vol = "Sound_MasterVolume",   mute = "Sound_EnableAllSound", muteText = "Mute all" },
    { title = "Music",          vol = "Sound_MusicVolume",    mute = "Sound_EnableMusic",    muteText = "Mute" },
    { title = "Effects",        vol = "Sound_SFXVolume",      mute = "Sound_EnableSFX",      muteText = "Mute" },
    { title = "Ambience",       vol = "Sound_AmbienceVolume", mute = "Sound_EnableAmbience", muteText = "Mute" },
    { title = "Dialog",         vol = "Sound_DialogVolume",   mute = "Sound_EnableDialog",   muteText = "Mute" },
}
local WATCH = {}
for _, c in ipairs(CHANNELS) do WATCH[c.vol:lower()] = true; WATCH[c.mute:lower()] = true end

-- XP px, client area
local COL_W, COL_W1, PAD_X = 88, 104, 4
local Y_TITLE, Y_BAL_LBL, Y_BAL, Y_VOL_LBL, Y_VOL, VOL_LEN, Y_MUTE = 8, 30, 45, 76, 93, 122, 225
local Y_SEP, STATUS_H = 250, 20
local CLIENT_H = Y_SEP + STATUS_H + 2
local DEVICE = "SoundMAX Digital Audio"

local mixer        -- { win, cols = { { title, balLbl, bal, volLbl, vol, ticks, mute, sep } } }

local function ColX(i)
    if i == 1 then return PAD_X end
    return PAD_X + COL_W1 + (i - 2) * COL_W
end
local function ClientW() return PAD_X * 2 + COL_W1 + (#CHANNELS - 1) * COL_W end

local function Ding()
    if ns.PlaySound then ns.PlaySound("xp_tray_ding") end
end

local function TrayDB()
    local db = ns.db
    if not db then return {} end
    db.tray = type(db.tray) == "table" and db.tray or {}
    return db.tray
end

function Tray:RefreshMixer()
    if not mixer or not mixer.win or not mixer.win:IsOpen() then return end
    for i, c in ipairs(CHANNELS) do
        local col = mixer.cols[i]
        if col.vol and not col.vol.dragging then col.vol:SetValue(Num(c.vol, 1), false) end
        if col.mute and col.mute.SetChecked then col.mute:SetChecked(not On(c.mute)) end
    end
end

local function LayoutMixer()
    if not mixer then return end
    local WM = ns.WM
    local k = WM:K()
    local c = mixer.win.content
    local one = max(k, (ns.layout and ns.layout.px) or k * 0.5)
    for i, col in ipairs(mixer.cols) do
        local x = ColX(i)
        local w = (i == 1) and COL_W1 or COL_W
        col.title:ClearAllPoints()
        col.title:SetPoint("TOPLEFT", c, "TOPLEFT", (x + 6) * k, -Y_TITLE * k)
        col.balLbl:ClearAllPoints()
        col.balLbl:SetPoint("TOPLEFT", c, "TOPLEFT", (x + 6) * k, -Y_BAL_LBL * k)
        -- balance: horizontal bar with the small speaker ends
        col.bal:ClearAllPoints()
        col.bal:SetPoint("TOPLEFT", c, "TOPLEFT", (x + 14) * k, -Y_BAL * k)
        col.balL:ClearAllPoints(); col.balL:SetSize(9 * k, 9 * k)
        col.balL:SetPoint("RIGHT", col.bal, "LEFT", 1 * k, 0)
        col.balR:ClearAllPoints(); col.balR:SetSize(9 * k, 9 * k)
        col.balR:SetPoint("LEFT", col.bal, "RIGHT", -1 * k, 0)
        for t = 1, #col.balTicks do
            local tk = col.balTicks[t]
            local span = (col.bal.len - 11)
            tk:ClearAllPoints()
            tk:SetSize(one, 3 * k)
            tk:SetPoint("TOPLEFT", col.bal, "BOTTOMLEFT", (5.5 + span * (t - 1) / (#col.balTicks - 1)) * k, 1 * k)
        end
        col.volLbl:ClearAllPoints()
        col.volLbl:SetPoint("TOPLEFT", c, "TOPLEFT", (x + 6) * k, -Y_VOL_LBL * k)
        col.vol:ClearAllPoints()
        col.vol:SetPoint("TOPLEFT", c, "TOPLEFT", (x + 22) * k, -Y_VOL * k)
        for t = 1, #col.ticks do
            local tk = col.ticks[t]
            local span = (VOL_LEN - 11)
            local y = 5.5 + span * (t - 1) / (#col.ticks - 1)
            tk:ClearAllPoints()
            tk:SetSize(4 * k, one)
            -- on the side the (WM) thumb points to
            tk:SetPoint("TOPRIGHT", col.vol, "TOPLEFT", -1 * k, -y * k)
        end
        col.mute:ClearAllPoints()
        col.mute:SetPoint("TOPLEFT", c, "TOPLEFT", (x + 6) * k, -Y_MUTE * k)
        -- etched separator on the column's right
        if col.sepD then
            col.sepD:ClearAllPoints()
            col.sepD:SetPoint("TOPLEFT", c, "TOPLEFT", (x + w - 1) * k, -4 * k)
            col.sepD:SetSize(one, (Y_SEP - 8) * k)
            col.sepL:ClearAllPoints()
            col.sepL:SetPoint("TOPLEFT", col.sepD, "TOPRIGHT", 0, 0)
            col.sepL:SetSize(one, (Y_SEP - 8) * k)
        end
    end
    -- status line
    mixer.lineD:ClearAllPoints()
    mixer.lineD:SetPoint("TOPLEFT", c, "TOPLEFT", 0, -Y_SEP * k)
    mixer.lineD:SetPoint("TOPRIGHT", c, "TOPRIGHT", 0, -Y_SEP * k)
    mixer.lineD:SetHeight(one)
    mixer.lineL:ClearAllPoints()
    mixer.lineL:SetPoint("TOPLEFT", mixer.lineD, "BOTTOMLEFT", 0, 0)
    mixer.lineL:SetPoint("TOPRIGHT", mixer.lineD, "BOTTOMRIGHT", 0, 0)
    mixer.lineL:SetHeight(one)
    mixer.status:ClearAllPoints()
    mixer.status:SetPoint("LEFT", c, "TOPLEFT", 8 * k, -(Y_SEP + 2 + STATUS_H / 2) * k)
end

local function About()
    local WM = ns.WM
    if WM and WM.MessageBox then
        WM:MessageBox("About Volume Control",
            "Microsoft (R) Volume Control\nVersion 5.1 (Build 2600.xpsp_sp3_gdr)\nCopyright (C) 1981-2001 Microsoft Corp.\n\n"
            .. "This product is licensed to:\n" .. (Kit.Clean(UnitName and UnitName("player")) or "Player")
            .. "\n\nGame audio: " .. DEVICE, "info", { "OK" })
    end
end

local function BuildMixer()
    if mixer then return mixer end
    local WM = ns.WM
    local outerW = ClientW() + 2 * (WM.FRAME or 4)
    local outerH = CLIENT_H + (WM.TITLE_H or 29) + (WM.FRAME or 4) + (WM.MENUBAR_H or 20)
    local win = WM:CreateWindow{
        id = "sndvol32", title = "Volume Control", icon = Kit.ICONS.volume,
        w = outerW, h = outerH, resizable = false, maximizable = false, taskbar = true,
        onShow = function() Tray:RefreshMixer() end,
        onResize = function() LayoutMixer() end,
    }
    if not win then return nil end
    mixer = { win = win, cols = {} }
    local db = TrayDB()
    db.balance = type(db.balance) == "table" and db.balance or {}
    local c = win.content
    local C = WM.COLORS or {}
    local dark = C.menuLine or { 0xac / 255, 0xa8 / 255, 0x99 / 255 }

    for i, ch in ipairs(CHANNELS) do
        local col = {}
        col.title = WM:NewText(c, "OVERLAY", 11, nil)
        col.title:SetText(ch.title)
        col.balLbl = WM:NewText(c, "OVERLAY", 11, nil)
        col.balLbl:SetText("Balance:")
        col.bal = WM:Slider(c, false, 66, function(v, user)
            if user then TrayDB().balance[i] = v end
        end)
        col.bal:SetMinMaxValues(-1, 1)
        col.bal:SetValue(tonumber(db.balance[i]) or 0, false)
        col.balL = c:CreateTexture(nil, "ARTWORK")
        Kit.SetIcon(col.balL, "volume")
        col.balL:SetTexCoord(80 / 128, 90 / 128, 35 / 64, 45 / 64)
        col.balR = c:CreateTexture(nil, "ARTWORK")
        Kit.SetIcon(col.balR, "volume")
        col.balR:SetTexCoord(90 / 128, 80 / 128, 35 / 64, 45 / 64)
        col.balTicks = {}
        for t = 1, 5 do col.balTicks[t] = Kit.Rect(c, "ARTWORK", 0, 0.42, 0.42, 0.40, 1) end
        col.volLbl = WM:NewText(c, "OVERLAY", 11, nil)
        col.volLbl:SetText("Volume:")
        local vol
        vol = WM:Slider(c, true, VOL_LEN, function(v, user)
            if user then SetCV(ch.vol, string.format("%.2f", v)) end
        end)
        vol:SetMinMaxValues(0, 1)
        vol:SetValue(Num(ch.vol, 1), false)
        -- the XP beep when the slider is let go (thumb drag or a click on the channel)
        local function released()
            vol.dragging = false
            Ding()
        end
        if vol.thumb and vol.thumb.HookScript then vol.thumb:HookScript("OnMouseUp", released) end
        if vol.HookScript then vol:HookScript("OnMouseUp", released) end
        if vol.EnableMouseWheel then
            vol:EnableMouseWheel(true)
            vol:SetScript("OnMouseWheel", function(self, delta)
                local v = min(1, max(0, (self:GetValue() or 0) + (delta or 0) * 0.05))
                self:SetValue(v, true)
            end)
        end
        col.vol = vol
        col.ticks = {}
        for t = 1, 11 do col.ticks[t] = Kit.Rect(c, "ARTWORK", 0, 0.42, 0.42, 0.40, 1) end
        col.mute = WM:CheckBox(c, ch.muteText, function(checked)
            SetCV(ch.mute, checked and "0" or "1")
            if ch.mute == "Sound_EnableAllSound" then
                shownMuted = nil
                Tray:RefreshIcon()
            end
        end)
        col.mute:SetChecked(not On(ch.mute))
        if i < #CHANNELS then
            col.sepD = Kit.Rect(c, "ARTWORK", 0, dark[1], dark[2], dark[3], 1)
            col.sepL = Kit.Rect(c, "ARTWORK", 0, 1, 1, 1, 1)
        end
        mixer.cols[i] = col
    end
    mixer.lineD = Kit.Rect(c, "ARTWORK", 0, dark[1], dark[2], dark[3], 1)
    mixer.lineL = Kit.Rect(c, "ARTWORK", 0, 1, 1, 1, 1)
    mixer.status = WM:NewText(c, "OVERLAY", 11, nil)
    mixer.status:SetText(DEVICE)

    if WM.MenuBar then
        WM:MenuBar(win, {
            { "Options", {
                { text = "Properties", func = function()
                    WM:MessageBox("Properties", "Mixer device:  " .. DEVICE
                        .. "\n\nAll five game channels are shown. The game has no stereo balance,\nso Balance only remembers where you put it.", "info", { "OK" })
                end },
                { text = "Advanced Controls", disabled = true },
                "-",
                { text = "Exit", func = function() win:Close() end },
            } },
            { "Help", {
                { text = "Help Topics", func = function()
                    WM:MessageBox("Volume Control Help", "Click the speaker in the notification area to mute or unmute all sound.\n"
                        .. "Double-click it (or right-click > Open Volume Control) to open this window.\n\n"
                        .. "Drag a slider to change the volume of a channel; Mute switches it off.", "info", { "OK" })
                end },
                "-",
                { text = "About Volume Control", func = About },
            } },
        })
    end
    LayoutMixer()
    return mixer
end

function Tray:OpenMixer()
    if not WMReady() then
        if ns.Balloon then
            ns.Balloon:Show{ anchor = "volume", icon = "error", title = "Volume Control",
                text = "Volume Control could not be started (the window manager is not loaded)." }
        end
        return
    end
    local m = BuildMixer()
    if not m then return end
    if m.win:IsOpen() and not m.win:IsMinimized() then
        m.win:Focus()
    else
        m.win:Open()
    end
    self:RefreshMixer()
end

---------------------------------------------------------------------------------------------------
-- Safely Remove Hardware
---------------------------------------------------------------------------------------------------
local function Eject()
    local db = TrayDB()
    db.ejects = (tonumber(db.ejects) or 0) + 1
    local n = db.ejects
    if not ns.Balloon then return end
    if n % 3 == 0 then
        ns.Balloon:Show{ id = "usb", anchor = "usb", icon = "warning",
            title = "Problem Ejecting USB Mass Storage Device",
            text = "The device 'Generic volume' cannot be stopped right now. Try stopping the device again later." }
        if ns.PlaySound then ns.PlaySound("sec_alert") end
    else
        ns.Balloon:Show{ id = "usb", anchor = "usb", icon = "info", sound = false,
            title = "Safe To Remove Hardware",
            text = "The 'USB Mass Storage Device' device can now be safely removed from the system." }
        if ns.PlaySound then ns.PlaySound("xp_balloon_pop") end
        Kit.After(2.6, function() if ns.PlaySound then ns.PlaySound("xp_tray_unplug") end end)
    end
end

function Tray:EjectUSB() Eject() end

local function OnUsbClick(icon, button)
    if ns.Taskbar and ns.Taskbar.HideTip then ns.Taskbar.HideTip() end
    local item = { text = "Safely remove USB Mass Storage Device - Drive(E:)", func = Eject }
    if ns.WM and ns.WM.PopupMenu then
        if button == "RightButton" then
            ns.WM:PopupMenu({ { text = "Safely Remove Hardware", bold = true, func = Eject } }, icon)
        else
            ns.WM:PopupMenu({ item }, icon)
        end
    else
        Eject()
    end
end

---------------------------------------------------------------------------------------------------
-- wiring
---------------------------------------------------------------------------------------------------
local function Register()
    local tb = ns.Taskbar
    if tb and tb.SetTrayIconClick then
        tb:SetTrayIconClick("volume", OnVolumeClick)
        tb:SetTrayIconTip("volume", function() return Tray:IsMuted() and "Volume (Muted)" or "Volume" end)
        tb:SetTrayIconClick("usb", OnUsbClick)
    end
    local WM = ns.WM
    if WM and WM.RegisterApp then
        WM:RegisterApp{ id = "sndvol32", name = "Volume Control", icon = Kit.ICONS.volume,
            launch = function() Tray:OpenMixer() end, startMenu = "accessories", order = 60 }
    end
end
Register()

local ev = CreateFrame("Frame")
pcall(ev.RegisterEvent, ev, "CVAR_UPDATE")
pcall(ev.RegisterEvent, ev, "PLAYER_ENTERING_WORLD")
ev:SetScript("OnEvent", function(_, event, name)
    local ok, err = pcall(function()
        if event == "CVAR_UPDATE" then
            if type(name) ~= "string" or Kit.IsSecret(name) or not WATCH[name:lower()] then return end
        end
        shownMuted = (event == "PLAYER_ENTERING_WORLD") and nil or shownMuted
        Tray:RefreshIcon()
        Tray:RefreshMixer()
    end)
    if not ok and ns.ReportError then ns.ReportError(err) end
end)

ns.RegisterCallback("INIT", function()
    TrayDB()
    Register()
    shownMuted = nil
    Tray:RefreshIcon()
end)
ns.RegisterCallback("LAYOUT", function() shownMuted = nil; Tray:RefreshIcon() end)
