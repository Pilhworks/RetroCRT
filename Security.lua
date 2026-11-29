--[[ RetroCRT - Security.lua
     "Antivirus" for Azeroth: the XP security tray icon (the red shield) watches for enemy-faction
     PLAYERS (opposite of UnitFactionGroup("player"); UnitIsEnemy as a fallback) and pops the XP
     balloon from the bottom right:

         (shield) Threat detected: Horde                                     [x]
         Grimtusk, a level 20 Undead Rogue, is nearby (Goldshire, Elwynn Forest).
         Your computer might be at risk.
         Click this balloon to fix this problem.

     Sources: NAME_PLATE_UNIT_ADDED (the nameplate unit), PLAYER_TARGET_CHANGED, UPDATE_MOUSEOVER_UNIT,
     PLAYER_FOCUS_CHANGED, and a nameplate sweep after loading screens. Every API call is pcall'd and
     every value goes through a secret-value guard (12.x): a secret name still alerts, generically.
     Throttles: the same player once per 2 min, any balloon once per 15 s (threats seen meanwhile
     are counted into the next one); in combat only the icon blinks (no balloon over the action
     bars); nothing at all in battlegrounds / arenas. While a threat was seen
     in the last 60 s the tray icon blinks (shield <-> warning; an OnUpdate only while blinking).
     Setting db.enemyAlert (HORDE ALERT) switches all of it off.

     Clicking the balloon or the icon opens "Windows Security Center" (WM app "wscui"): the SP2
     banner, the blue task pane (Resources links), the three Security essentials (Firewall,
     Automatic Updates, Horde Protection: ON / THREAT DETECTED / OFF) and the recent detections
     (name, level, race / class, location, time, status) with Quarantine / Remove threat /
     Update definitions (Luna green-block progress bar). Right-click the icon = a small menu.

     State: ns.db.security = { log = { {n, lv, race, cls, cf, zone, t, fac, st, c} ... }, defs, sigs }.
     Media: Media/sec_ui.tga, xp_balloon_parts.tga, xp_balloon_pop.ogg, sec_alert.ogg
     (tools/build_tray_assets.py; Microsoft art / sounds, personal use). ]]

local ADDON, ns = ...

local Sec = {}
ns.Security = Sec

local Kit = ns.XPKit
local floor, max, min = math.floor, math.max, math.min
local type, pcall, tostring, tonumber, ipairs, select = type, pcall, tostring, tonumber, ipairs, select

local MEDIA = ns.MEDIA or "Interface\\AddOns\\RetroCRT\\Media\\"
local SECUI = MEDIA .. "sec_ui"

local SAME_PLAYER, ANY_ALERT, ACTIVE_FOR = 120, 15, 60
local LOG_MAX, MERGE_SECS = 60, 600

---------------------------------------------------------------------------------------------------
-- safe API helpers
---------------------------------------------------------------------------------------------------
local function Clean(v)
    if Kit.IsSecret(v) then return nil end
    return v
end

-- first return value of a pcall'd API call, secrets -> nil
local function Q(fn, ...)
    if type(fn) ~= "function" then return nil end
    local ok, a = pcall(fn, ...)
    if not ok then return nil end
    return Clean(a)
end

-- first two return values
local function Q2(fn, ...)
    if type(fn) ~= "function" then return nil end
    local ok, a, b = pcall(fn, ...)
    if not ok then return nil end
    return Clean(a), Clean(b)
end

local function Str(v)
    if type(v) ~= "string" or v == "" then return nil end
    return v
end

local function Now() return GetTime and GetTime() or 0 end
local function Epoch() return (time and time()) or 0 end

local function DB()
    local db = ns.db
    if not db then return { log = {} } end
    if type(db.security) ~= "table" then db.security = {} end
    local s = db.security
    if type(s.log) ~= "table" then s.log = {} end
    return s
end

local function Enabled()
    return ns.db and ns.db.enemyAlert ~= false
end

local myFaction
local function MyFaction()
    if myFaction then return myFaction end
    local f = Q(UnitFactionGroup, "player")
    if f == "Alliance" or f == "Horde" then myFaction = f end
    return myFaction
end
local function EnemyFactionName()
    local m = MyFaction()
    if m == "Alliance" then return "Horde" end
    if m == "Horde" then return "Alliance" end
    return "Enemy"
end
Sec.EnemyFactionName = EnemyFactionName

local function InPvPInstance()
    if not IsInInstance then return false end
    local ok, inInst, kind = pcall(IsInInstance)
    if not ok then return false end
    inInst, kind = Clean(inInst), Clean(kind)
    return inInst and (kind == "pvp" or kind == "arena") or false
end

local function Location()
    local zone = Str(Q(GetRealZoneText)) or Str(Q(GetZoneText))
    local sub = Str(Q(GetSubZoneText))
    if sub and zone and sub ~= zone then return sub .. ", " .. zone, zone, sub end
    return zone or sub or "Unknown location", zone, sub or zone
end

---------------------------------------------------------------------------------------------------
-- detection
---------------------------------------------------------------------------------------------------
local lastAny = -1e9
local lastByKey = {}
local activeUntil = 0
local missed = 0           -- threats seen while the balloon was throttled
local Blink                -- forward

local function Describe(e)
    -- "Grimtusk, a level 20 Undead Rogue," / "A level 20 Undead Rogue" / "A Horde player"
    local lv = e.lv and (e.lv > 0 and tostring(e.lv) or "??") or nil
    local what
    if e.race or e.cls then
        what = (lv and ("level " .. lv .. " ") or "") .. (e.race and (e.race .. " ") or "") .. (e.cls or "player")
    else
        what = (lv and ("level " .. lv .. " ") or "") .. (e.fac or "enemy") .. " player"
    end
    local article = what:match("^[AEIOUaeiou]") and "an " or "a "
    if e.n then
        return e.n .. ", " .. article .. what .. ","
    end
    return (article == "an " and "An " or "A ") .. what
end

local function ShowAlert(e, extra)
    if not ns.Balloon then return end
    local fac = e.fac or EnemyFactionName()
    local title = "Threat detected: " .. fac
    if extra and extra > 0 then title = "Threats detected: " .. fac .. " (" .. (extra + 1) .. ")" end
    local text = Describe(e) .. " is nearby (" .. (e.zone or "Unknown location") .. ").\n"
        .. "Your computer might be at risk.\nClick this balloon to fix this problem."
    ns.Balloon:Show{
        id = "security", anchor = "security", icon = "security", timeout = 12,
        title = title, text = text,
        onClick = function() Sec:Open() end,
    }
end

-- log: newest first; the same player within MERGE_SECS updates his entry
local function Log(key, info)
    local s = DB()
    local log = s.log
    local now = Epoch()
    for i, e in ipairs(log) do
        if e.key == key and now - (e.t or 0) < MERGE_SECS then
            e.t, e.zone, e.z, e.sub, e.lv = now, info.zone, info.z, info.sub, info.lv or e.lv
            e.c = (e.c or 1) + 1
            if e.st ~= "Quarantined" then e.st = "Active" end
            if i > 1 then table.remove(log, i); table.insert(log, 1, e) end
            return e, false
        end
    end
    local e = {
        key = key, n = info.n, lv = info.lv, race = info.race, cls = info.cls, cf = info.cf,
        zone = info.zone, z = info.z, sub = info.sub, t = now, fac = info.fac, st = "Active", c = 1,
    }
    table.insert(log, 1, e)
    while #log > LOG_MAX do table.remove(log) end
    s.total = (tonumber(s.total) or 0) + 1
    return e, true
end

function Sec:Inspect(unit)
    if not Enabled() or type(unit) ~= "string" or Kit.IsSecret(unit) then return end
    if Q(UnitExists, unit) ~= true then return end
    if Q(UnitIsPlayer, unit) ~= true then return end
    if Q(UnitIsUnit, unit, "player") == true then return end
    -- cross-faction group mates are friends, not threats
    if Q(UnitInParty, unit) == true or type(Q(UnitInRaid, unit)) == "number" then return end
    if InPvPInstance() then return end

    local fac = Q(UnitFactionGroup, unit)
    local mine = MyFaction()
    local enemy, enemyFac = false, nil
    if (fac == "Alliance" or fac == "Horde") and mine then
        enemy, enemyFac = (fac ~= mine), fac
    else
        if Q(UnitIsEnemy, "player", unit) == true then enemy, enemyFac = true, EnemyFactionName() end
    end
    if not enemy then return end

    local name = Str(Q(UnitName, unit))
    if name and (name == UNKNOWNOBJECT or name == UNKNOWN or name == "Unknown") then name = nil end
    local lv = Q(UnitLevel, unit)
    if type(lv) ~= "number" then lv = nil end
    local race = Str(Q(UnitRace, unit))
    local cls, cf = Q2(UnitClass, unit)
    cls, cf = Str(cls), Str(cf)
    local guid = Str(Q(UnitGUID, unit))
    local zone, z, sub = Location()

    -- who it is: GUID, else name, else what we can see (secret name / GUID)
    local key = guid or name or ("?" .. tostring(enemyFac) .. ":" .. (cls or "") .. ":" .. (race or "") .. ":" .. tostring(lv or ""))
    local info = { n = name, lv = lv, race = race, cls = cls, cf = cf, zone = zone, z = z, sub = sub, fac = enemyFac }
    local e = Log(key, info)
    local now = Now()
    activeUntil = now + ACTIVE_FOR
    Blink(true)
    Sec:Refresh()

    -- throttles
    if lastByKey[key] and now - lastByKey[key] < SAME_PLAYER then return end
    -- in combat: log + blink only (the balloon would sit on the action bars); counted for the next one
    if now - lastAny < ANY_ALERT or (InCombatLockdown and InCombatLockdown()) then
        missed = missed + 1
        lastByKey[key] = now
        return
    end
    lastAny = now
    lastByKey[key] = now
    local extra = missed
    missed = 0
    ShowAlert(e, extra)
end

local function SafeInspect(unit)
    local ok, err = pcall(Sec.Inspect, Sec, unit)
    if not ok and ns.ReportError then ns.ReportError(err) end
end

local function Sweep()
    if not Enabled() or not C_NamePlate or not C_NamePlate.GetNamePlates then return end
    local ok, plates = pcall(C_NamePlate.GetNamePlates)
    if not ok or type(plates) ~= "table" then return end
    for _, p in ipairs(plates) do
        local unit = p.namePlateUnitToken or (p.UnitFrame and p.UnitFrame.unit)
        if type(unit) == "string" then SafeInspect(unit) end
    end
end

---------------------------------------------------------------------------------------------------
-- tray icon: idle red shield; while a threat is active it blinks shield <-> warning
---------------------------------------------------------------------------------------------------
local blinker = CreateFrame("Frame")
blinker:Hide()
local blinkPhase, blinkAcc = false, 0

local function SetIcon(warn)
    local tb = ns.Taskbar
    if not tb or not tb.SetTrayIcon then return end
    if warn then
        tb:SetTrayIcon("security", MEDIA .. "xp_balloon_parts", 64 / 128, 80 / 128, 16 / 64, 32 / 64)
    else
        tb:SetTrayIcon("security", MEDIA .. "xp_icons", 104 / 128, 120 / 128, 8 / 32, 24 / 32)
    end
end

blinker:SetScript("OnUpdate", function(self, elapsed)
    blinkAcc = blinkAcc + elapsed
    if blinkAcc < 0.5 then return end
    blinkAcc = 0
    if Now() > activeUntil or not Enabled() then
        Blink(false)
        return
    end
    blinkPhase = not blinkPhase
    SetIcon(blinkPhase)
end)

Blink = function(on)
    if on then
        if not blinker:IsShown() then
            blinkPhase, blinkAcc = true, 0
            SetIcon(true)
            blinker:Show()
        end
    else
        blinker:Hide()
        blinkPhase = false
        SetIcon(false)
        Sec:Refresh()
    end
end

function Sec:IsThreatActive() return Enabled() and Now() <= activeUntil end

local function ActiveCount()
    local n, now = 0, Epoch()
    for _, e in ipairs(DB().log) do
        if e.st == "Active" and now - (e.t or 0) < MERGE_SECS then n = n + 1 end
    end
    return n
end

local function TrayTip()
    if not Enabled() then return "Windows Security Center: Horde Protection is off" end
    if Sec:IsThreatActive() then
        local e = DB().log[1]
        local who = e and e.n or nil
        return "Threat detected: " .. ((e and e.fac) or EnemyFactionName()) .. (who and (" (" .. who .. ")") or "")
    end
    return "Your computer might be at risk"
end

local function SetAlerts(on)
    if ns.Set then ns:Set("enemyAlert", on and true or false)
    elseif ns.db then ns.db.enemyAlert = on and true or false end
    if not on then
        activeUntil = 0
        Blink(false)
        if ns.Balloon then ns.Balloon:Clear("security") end
    end
    Sec:Refresh()
end
Sec.SetAlerts = SetAlerts

local function OnTrayClick(icon, button)
    if ns.Taskbar and ns.Taskbar.HideTip then ns.Taskbar.HideTip() end
    if button == "RightButton" and ns.WM and ns.WM.PopupMenu then
        ns.WM:PopupMenu({
            { text = "Open Security Center", bold = true, func = function() Sec:Open() end },
            "-",
            { text = EnemyFactionName() .. " alerts", checked = Enabled(), func = function() SetAlerts(not Enabled()) end },
        }, icon)
        return
    end
    Sec:Open()
end

---------------------------------------------------------------------------------------------------
-- Windows Security Center window
---------------------------------------------------------------------------------------------------
local CW, CH = 600, 480            -- client size, XP px
local BANNER_H, PANE_W = 58, 180
local MAIN_X = PANE_W + 16
local MAIN_W = CW - MAIN_X - 14
local ROWS, ROW_H = 7, 16
local PROG_W = 182                 -- 17 Luna blocks
local COLS = { { "Threat", 100 }, { "Level", 36 }, { "Race / Class", 106 }, { "Location", 96 }, { "Time", 0 } }
local LINK = { 0x21 / 255, 0x5d / 255, 0xc6 / 255 }

local ui          -- window + widgets
local selected    -- selected log entry (table)

local function StatusOf()
    if not Enabled() then return "yellow", "OFF" end
    if ActiveCount() > 0 then return "red", "THREAT DETECTED" end
    return "green", "ON"
end

local NINE_X = { green = 0, red = 24, yellow = 48 }
local STATUS_RGB = {
    green = { 0x2f / 255, 0x8f / 255, 0x2c / 255 },
    red = { 0xc8 / 255, 0x20 / 255, 0x14 / 255 },
    yellow = { 0xb0 / 255, 0x80 / 255, 0x00 / 255 },
}

local function MB(text, icon, title)
    if ns.WM and ns.WM.MessageBox then
        ns.WM:MessageBox(title or "Windows Security Center", text, icon or "info", { "OK" })
    end
end

local function Targets()
    if selected and selected.st ~= "Removed" then return { selected } end
    local t, now = {}, Epoch()
    for _, e in ipairs(DB().log) do
        if e.st == "Active" and now - (e.t or 0) < MERGE_SECS then t[#t + 1] = e end
    end
    return t
end

local function Who(e)
    return (e.n or "Unknown player") .. " (" .. (e.lv and e.lv > 0 and ("level " .. e.lv .. " ") or "")
        .. ((e.race and (e.race .. " ")) or "") .. (e.cls or "player") .. ")"
end

-- fake progress (update definitions / remove threat)
local prog = { running = false }
local function StartProgress(steps, duration, onDone)
    if not ui or prog.running then return false end
    prog.running, prog.t, prog.dur, prog.steps, prog.onDone = true, 0, duration, steps, onDone
    ui.progress:Show()
    ui.progText:Show()
    ui.foot:Hide()
    for _, b in ipairs(ui.buttons) do b:SetEnabled(false) end
    ui.driver:Show()
    return true
end

local function Quarantine()
    local t = Targets()
    if #t == 0 then MB("No active threats were found on your computer.", "info") return end
    for _, e in ipairs(t) do e.st = "Quarantined" end
    if ActiveCount() == 0 then activeUntil = 0; Blink(false) end
    local s = DB()
    s.quarantined = (tonumber(s.quarantined) or 0) + #t
    selected = nil
    Sec:Refresh()
    if #t == 1 then
        MB(Who(t[1]) .. " was moved to the Quarantine.\n\nThe threat can no longer gank your files.", "info")
    else
        MB(#t .. " threats were moved to the Quarantine.\n\nThey can no longer gank your files.", "info")
    end
end

local function RemoveThreat()
    local t = Targets()
    if #t == 0 then MB("No active threats were found on your computer.", "info") return end
    local e = t[1]
    StartProgress({ { 0, "Scanning memory..." }, { 0.35, "Removing " .. (e.n or "threat") .. "..." },
        { 0.8, "Verifying removal..." } }, 2.2, function()
        local now = Epoch()
        local myLv = Q(UnitLevel, "player")
        if now - (e.t or 0) > ACTIVE_FOR then
            e.st = "Removed"
            selected = nil
            Sec:Refresh()
            MB(Who(e) .. " was successfully removed from your computer.", "info")
        elseif type(myLv) == "number" and e.lv and (e.lv > myLv + 2 or e.lv < 0) then
            MB("Windows could not remove " .. Who(e) .. ".\n\nThe threat is " .. (e.lv > 0 and ("level " .. e.lv) or "far too strong")
                .. " and you are level " .. myLv .. ".\nRecommended action: run.", "error")
        else
            MB("Windows could not remove " .. Who(e) .. " automatically.\n\nManual removal is required:\ntarget the threat and press 1.", "warning")
        end
    end)
end

local function UpdateDefinitions()
    StartProgress({ { 0, "Connecting to update.microsoft.com..." }, { 0.15, "Downloading virus definitions (3.4 MB)..." },
        { 0.75, "Installing definitions..." }, { 0.95, "Finishing..." } }, 4.5, function()
        local s = DB()
        s.defs = date and date("%Y.%m.%d") or "today"
        local seen = {}
        local n = 0
        for _, e in ipairs(s.log) do
            local key = e.key or "?"
            if not seen[key] then seen[key] = true; n = n + 1 end
        end
        s.sigs = 1000 + n * 17 + (tonumber(s.total) or 0)
        Sec:Refresh()
        if ns.Balloon then
            ns.Balloon:Show{ id = "security-defs", anchor = "security", icon = "shield", title = "Windows Security Center",
                text = "Your virus definitions are up to date.\nKnown " .. EnemyFactionName() .. " signatures: " .. s.sigs .. ".",
                onClick = function() Sec:Open() end }
        end
    end)
end

local function AlertSettings()
    if not (ns.WM and ns.WM.MessageBox) then SetAlerts(not Enabled()) return end
    ns.WM:MessageBox("Alert Settings",
        "Security Center can alert you when " .. EnemyFactionName() .. " players come near your computer.\n\n"
        .. EnemyFactionName() .. " alerts are currently " .. (Enabled() and "ON" or "OFF") .. ".",
        "question", { "Turn on", "Turn off", "Cancel" }, function(label)
            if label == "Turn on" then SetAlerts(true) elseif label == "Turn off" then SetAlerts(false) end
        end)
end

-- the window's actions, for other modules (start menu, scripts)
Sec.UpdateDefinitions, Sec.Quarantine, Sec.RemoveThreat, Sec.AlertSettings = UpdateDefinitions, Quarantine, RemoveThreat, AlertSettings

local RESOURCES = {
    { "update", "Get the latest security and virus information from Microsoft", function() UpdateDefinitions() end },
    { "update", "Check for the latest updates from Windows Update", function() UpdateDefinitions() end },
    { "help", "Get support for security-related issues", function()
        MB("Have you tried logging your character out and in again?\n\nIf the problem persists, ask a guard.", "info", "Microsoft Support")
    end },
    { "help", "Get help about Security Center", function()
        MB("Security Center watches nameplates, your target, focus and mouseover for "
            .. EnemyFactionName() .. " players.\n\nClick the shield in the notification area to come back here.", "info", "Security Center Help")
    end },
    { "shield", "Change the way Security Center alerts me", function() AlertSettings() end },
}

local function Layout()
    if not ui then return end
    local WM = ns.WM
    local k = WM:K()
    local c = ui.win.content
    local one = max(k, (ns.layout and ns.layout.px) or k * 0.5)
    local function P(obj, x, y) obj:ClearAllPoints(); obj:SetPoint("TOPLEFT", c, "TOPLEFT", x * k, -y * k) end

    -- banner
    P(ui.banner, 0, 0); ui.banner:SetPoint("TOPRIGHT", c, "TOPRIGHT", 0, 0); ui.banner:SetHeight(BANNER_H * k)
    P(ui.bannerLine, 0, BANNER_H - 2); ui.bannerLine:SetPoint("TOPRIGHT", c, "TOPRIGHT", 0, -(BANNER_H - 2) * k); ui.bannerLine:SetHeight(2 * k)
    P(ui.shield, 12, 3); ui.shield:SetSize(52 * k, 52 * k)
    P(ui.bTitle, 72, 13)
    P(ui.bSub, 74, 36)
    ui.bRight:ClearAllPoints(); ui.bRight:SetPoint("TOPRIGHT", c, "TOPRIGHT", -14 * k, -22 * k)

    -- task pane
    P(ui.pane, 0, BANNER_H); ui.pane:SetPoint("BOTTOMLEFT", c, "BOTTOMLEFT", 0, 0); ui.pane:SetWidth(PANE_W * k)
    local gx, gw = 10, PANE_W - 20
    P(ui.grpHead, gx, BANNER_H + 12); ui.grpHead:SetSize(gw * k, 23 * k)
    P(ui.grpTitle, gx + 10, BANNER_H + 17)
    local y = BANNER_H + 12 + 23
    local linkW = gw - 12 - 22
    for _, l in ipairs(ui.links) do
        WM:SetFont(l.text, 11)
        WM:SetFont(ui.measure, 11)
        local lines = Kit.Wrap(ui.measure, l.label, linkW * k)
        l.text:SetText(table.concat(lines, "\n"))
        local h = max(16, #lines * 13)
        P(l, gx + 6, y + 6); l:SetSize((gw - 12) * k, h * k)
        l.icon:ClearAllPoints(); l.icon:SetPoint("TOPLEFT", l, "TOPLEFT", 0, 0); l.icon:SetSize(16 * k, 16 * k)
        l.text:ClearAllPoints(); l.text:SetPoint("TOPLEFT", l, "TOPLEFT", 22 * k, -1 * k)
        y = y + h + 6
    end
    P(ui.grpBody, gx, BANNER_H + 35); ui.grpBody:SetSize(gw * k, (y + 8 - (BANNER_H + 35)) * k)
    Kit.Frame4(ui.grpEdges, ui.grpBody, one)
    ui.grpEdges[1]:Hide()

    -- main: heading + intro
    local mx = MAIN_X
    P(ui.hEss, mx, BANNER_H + 12)
    WM:SetFont(ui.intro, 11)
    WM:SetFont(ui.measure, 11)
    local intro = Kit.Wrap(ui.measure, ui.introText, MAIN_W * k)
    ui.intro:SetText(table.concat(intro, "\n"))
    P(ui.intro, mx, BANNER_H + 36)
    y = BANNER_H + 36 + #intro * 13 + 10

    -- essentials bars
    for i, bar in ipairs(ui.bars) do
        P(bar, mx, y); bar:SetSize(MAIN_W * k, 26 * k)
        for col, n in pairs(bar.nines) do Kit.LayoutNine(n, bar, 6 * k) end
        bar.icon:ClearAllPoints(); bar.icon:SetPoint("LEFT", bar, "LEFT", 7 * k, 0); bar.icon:SetSize(16 * k, 16 * k)
        bar.title:ClearAllPoints(); bar.title:SetPoint("LEFT", bar, "LEFT", 30 * k, 0)
        bar.exp:ClearAllPoints(); bar.exp:SetPoint("RIGHT", bar, "RIGHT", -5 * k, 0); bar.exp:SetSize(18 * k, 18 * k)
        bar.status:ClearAllPoints(); bar.status:SetPoint("RIGHT", bar, "RIGHT", -30 * k, 0)
        bar.dot:ClearAllPoints(); bar.dot:SetPoint("RIGHT", bar.status, "LEFT", -5 * k, 0); bar.dot:SetSize(8 * k, 8 * k)
        y = y + 26 + (i < #ui.bars and 5 or 8)
    end

    -- detections panel
    P(ui.found, mx + 4, y)
    y = y + 18
    local lx, lw = mx + 4, MAIN_W - 8
    P(ui.list, lx, y); ui.list:SetSize(lw * k, (18 + ROWS * ROW_H + 2) * k)
    Kit.Frame4(ui.listEdges, ui.list, one)
    ui.head:ClearAllPoints(); ui.head:SetPoint("TOPLEFT", ui.list, "TOPLEFT", one, -one)
    ui.head:SetPoint("TOPRIGHT", ui.list, "TOPRIGHT", -one, -one); ui.head:SetHeight(17 * k)
    ui.headLine:ClearAllPoints(); ui.headLine:SetPoint("TOPLEFT", ui.head, "BOTTOMLEFT", 0, 0)
    ui.headLine:SetPoint("TOPRIGHT", ui.head, "BOTTOMRIGHT", 0, 0); ui.headLine:SetHeight(one)
    local cx = 0
    for i, col in ipairs(COLS) do
        local h = ui.heads[i]
        h:ClearAllPoints(); h:SetPoint("LEFT", ui.head, "LEFT", (cx + 6) * k, 0)
        local sep = ui.headSeps[i]
        if sep then
            sep:ClearAllPoints(); sep:SetPoint("TOPLEFT", ui.head, "TOPLEFT", (cx + col[2] - 1) * k, -3 * k)
            sep:SetSize(one, 11 * k)
        end
        cx = cx + col[2]
    end
    for r, row in ipairs(ui.rows) do
        row:ClearAllPoints()
        row:SetPoint("TOPLEFT", ui.list, "TOPLEFT", one, -(18 + (r - 1) * ROW_H + 1) * k)
        row:SetPoint("TOPRIGHT", ui.list, "TOPRIGHT", -one, -(18 + (r - 1) * ROW_H + 1) * k)
        row:SetHeight(ROW_H * k)
        row.icon:ClearAllPoints(); row.icon:SetPoint("LEFT", row, "LEFT", 3 * k, 0); row.icon:SetSize(14 * k, 14 * k)
        local x = 0
        for i, col in ipairs(COLS) do
            local fs = row.cells[i]
            fs:ClearAllPoints()
            fs:SetPoint("LEFT", row, "LEFT", (x + (i == 1 and 21 or 6)) * k, 0)
            local w = (col[2] > 0 and col[2] or (lw - x)) - (i == 1 and 23 or 8)
            row.cellW = row.cellW or {}
            row.cellW[i] = max(4, w) * k
            x = x + col[2]
        end
    end
    y = y + 18 + ROWS * ROW_H + 2 + 10

    -- buttons + progress
    local bx = lx
    for _, b in ipairs(ui.buttons) do
        b:ClearAllPoints(); b:SetPoint("TOPLEFT", c, "TOPLEFT", bx * k, -y * k)
        bx = bx + (b.wXP or 100) + 6
    end
    -- progress bar + its text take the footer line while a job runs
    P(ui.progress, lx, CH - 24); ui.progress:SetSize(PROG_W * k, 14 * k)
    Kit.LayoutNine(ui.progFrame, ui.progress, 4 * k)
    ui.progText:ClearAllPoints(); ui.progText:SetPoint("LEFT", ui.progress, "RIGHT", 8 * k, 0)
    ui.foot:ClearAllPoints(); ui.foot:SetPoint("BOTTOMLEFT", c, "BOTTOMLEFT", mx * k, 8 * k)
    ui.layoutK = k
    Sec:RefreshProgress(prog.p or 0)
end

function Sec:RefreshProgress(p)
    if not ui then return end
    local k = ns.WM:K()
    local inner = PROG_W - 6
    local n = floor(inner * (p or 0) / 10 + 0.0001)
    for i, ch in ipairs(ui.chunks) do
        if i <= n then
            ch:ClearAllPoints()
            ch:SetPoint("TOPLEFT", ui.progress, "TOPLEFT", (3 + (i - 1) * 10) * k, -3 * k)
            ch:SetSize(8 * k, 8 * k)
            ch:Show()
        else
            ch:Hide()
        end
    end
end

local function TimeText(t)
    if not t or not date then return "" end
    return date("%H:%M", t)
end

function Sec:Refresh()
    if not ui or not ui.win:IsOpen() then return end
    -- the Horde Protection bar
    local col, text = StatusOf()
    local bar = ui.bars[3]
    for key, n in pairs(bar.nines) do Kit.ShowNine(n, key == col) end
    local rgb = STATUS_RGB[col]
    bar.status:SetTextColor(rgb[1], rgb[2], rgb[3], 1)
    bar.status:SetText(text)
    bar.dot:SetColorTexture(rgb[1], rgb[2], rgb[3], 1)
    Kit.SetIcon(bar.icon, col == "green" and "shield" or (col == "red" and "security" or "warning"))

    local s = DB()
    local active = ActiveCount()
    local fac = EnemyFactionName()
    if not Enabled() then
        ui.found:SetText(fac .. " Protection is turned off. Recent detections:")
    elseif active > 0 then
        ui.found:SetText("Windows found " .. active .. " " .. fac .. (active == 1 and " player" or " players")
            .. " near your computer. Recent detections:")
    else
        ui.found:SetText("No active threats. Recent detections:")
    end

    for r, row in ipairs(ui.rows) do
        local e = s.log[r]
        row.entry = e
        if e then
            local sel = (e == selected)
            row.hl:SetShown(sel)
            local lv = e.lv and (e.lv > 0 and tostring(e.lv) or "??") or "-"
            local rc = ((e.race or "") .. ((e.race and e.cls) and " " or "") .. (e.cls or ""))
            if rc == "" then rc = "Unknown" end
            local vals = { e.n or "Unknown player", lv, rc, e.sub or e.z or e.zone or "", TimeText(e.t) }
            for i, fs in ipairs(row.cells) do Kit.Fit(fs, vals[i], row.cellW and row.cellW[i] or 0) end
            local dim = (e.st ~= "Active")
            for i, fs in ipairs(row.cells) do
                if sel then fs:SetTextColor(1, 1, 1, 1)
                elseif dim then fs:SetTextColor(0.55, 0.55, 0.52, 1)
                else fs:SetTextColor(0, 0, 0, 1) end
            end
            Kit.SetIcon(row.icon, e.st == "Active" and "security" or (e.st == "Quarantined" and "shield" or "info"))
            row.icon:Show()
            row:Show()
        else
            row.hl:Hide()
            for _, fs in ipairs(row.cells) do fs:SetText("") end
            row.icon:Hide()
            if r == 1 then row.cells[1]:SetText("(no threats detected yet)") ; row.cells[1]:SetTextColor(0.55, 0.55, 0.52, 1) end
            row:Show()
        end
    end
    local more = #s.log - ROWS
    ui.foot:SetText("Virus definitions: " .. (s.defs or "2004.11.23") .. "   " .. fac .. " signatures: " .. (s.sigs or 1337)
        .. "   Detections: " .. (tonumber(s.total) or 0) .. (more > 0 and ("   (" .. more .. " older not shown)") or ""))
end

local function Build()
    if ui then return ui end
    local WM = ns.WM
    local win = WM:CreateWindow{
        id = "wscui", title = "Windows Security Center", icon = Kit.ICONS.shield,
        w = CW + 2 * (WM.FRAME or 4), h = CH + (WM.TITLE_H or 29) + (WM.FRAME or 4),
        resizable = false, maximizable = false, taskbar = true,
        onShow = function() Sec:Refresh() end,
        onResize = function() Layout(); Sec:Refresh() end,
    }
    if not win then return nil end
    ui = { win = win }
    local c = win.content
    local white = c:CreateTexture(nil, "BACKGROUND", nil, -7)
    white:SetColorTexture(1, 1, 1, 1)
    white:SetAllPoints(c)
    ui.measure = WM:NewText(c, "OVERLAY", 11)
    ui.measure:Hide()

    -- banner
    ui.banner = c:CreateTexture(nil, "BACKGROUND", nil, -6)
    Kit.Gradient(ui.banner, { 0x0a / 255, 0x2a / 255, 0x8a / 255 }, { 0x3d / 255, 0x78 / 255, 0xdf / 255 }, true)
    ui.bannerLine = c:CreateTexture(nil, "BACKGROUND", nil, -5)
    Kit.Gradient(ui.bannerLine, { 0xf7 / 255, 0xb0 / 255, 0x33 / 255 }, { 0xff / 255, 0xe0 / 255, 0x8f / 255 }, true)
    ui.shield = c:CreateTexture(nil, "ARTWORK")
    ui.shield:SetTexture(SECUI)
    ui.shield:SetTexCoord(0, 0.5, 0, 0.5)
    ui.bTitle = WM:NewText(c, "OVERLAY", 22, "title", { 1, 1, 1, 1 })
    ui.bTitle:SetText("Security Center")
    ui.bSub = WM:NewText(c, "OVERLAY", 11, nil, { 0.85, 0.9, 1, 1 })
    ui.bSub:SetText("Help protect your PC")
    ui.bRight = WM:NewText(c, "OVERLAY", 11, "bold", { 1, 1, 1, 1 })
    ui.bRight:SetText("Windows XP Service Pack 2")

    -- task pane
    ui.pane = c:CreateTexture(nil, "BACKGROUND", nil, -6)
    Kit.Gradient(ui.pane, { 0x7b / 255, 0xa2 / 255, 0xe7 / 255 }, { 0x63 / 255, 0x75 / 255, 0xd6 / 255 })
    ui.grpHead = c:CreateTexture(nil, "BACKGROUND", nil, -4)
    Kit.Gradient(ui.grpHead, { 1, 1, 1 }, { 0xc6 / 255, 0xd3 / 255, 0xf7 / 255 }, true)
    ui.grpTitle = WM:NewText(c, "OVERLAY", 11, "bold", { LINK[1], LINK[2], LINK[3], 1 })
    ui.grpTitle:SetText("Resources")
    ui.grpBody = CreateFrame("Frame", nil, c)
    ui.grpBody.bg = ui.grpBody:CreateTexture(nil, "BACKGROUND", nil, -4)
    ui.grpBody.bg:SetColorTexture(0xd6 / 255, 0xdf / 255, 0xf7 / 255, 1)
    ui.grpBody.bg:SetAllPoints(ui.grpBody)
    ui.grpEdges = Kit.Edges(ui.grpBody, "BORDER", 0, 1, 1, 1, 1)
    ui.links = {}
    for i, d in ipairs(RESOURCES) do
        local l = CreateFrame("Button", nil, c)
        l:SetFrameLevel(ui.grpBody:GetFrameLevel() + 2)
        l:RegisterForClicks("LeftButtonUp")
        l.icon = l:CreateTexture(nil, "ARTWORK")
        Kit.SetIcon(l.icon, d[1])
        l.text = WM:NewText(l, "OVERLAY", 11, nil, { LINK[1], LINK[2], LINK[3], 1 })
        l.label = d[2]
        l:SetScript("OnEnter", function(self) self.text:SetTextColor(0x42 / 255, 0x8e / 255, 0xff / 255, 1) end)
        l:SetScript("OnLeave", function(self) self.text:SetTextColor(LINK[1], LINK[2], LINK[3], 1) end)
        l:SetScript("OnClick", function()
            local ok, err = pcall(d[3])
            if not ok and ns.ReportError then ns.ReportError(err) end
        end)
        ui.links[i] = l
    end

    -- essentials
    ui.hEss = WM:NewText(c, "OVERLAY", 15, "title", { 0x00 / 255, 0x33 / 255, 0x99 / 255, 1 })
    ui.hEss:SetText("Security essentials")
    ui.intro = WM:NewText(c, "OVERLAY", 11)
    ui.introText = "Security Center helps you manage your Azeroth security settings. To help protect your "
        .. "computer, make sure the three security essentials are marked ON. If the settings are not ON, "
        .. "follow the recommendations. To return to the Security Center later, click the shield in the "
        .. "notification area."
    ui.bars = {}
    local defs = { { "Firewall", "firewall" }, { "Automatic Updates", "update" }, { EnemyFactionName() .. " Protection", "security" } }
    for i, d in ipairs(defs) do
        local bar = CreateFrame("Frame", nil, c)
        bar.nines = {
            green = Kit.Nine(bar, "BACKGROUND", 0, SECUI, 128, 128, NINE_X.green, 64, 24, 6),
            red = Kit.Nine(bar, "BACKGROUND", 0, SECUI, 128, 128, NINE_X.red, 64, 24, 6),
            yellow = Kit.Nine(bar, "BACKGROUND", 0, SECUI, 128, 128, NINE_X.yellow, 64, 24, 6),
        }
        for key, n in pairs(bar.nines) do Kit.ShowNine(n, key == "green") end
        bar.icon = bar:CreateTexture(nil, "ARTWORK")
        Kit.SetIcon(bar.icon, d[2])
        bar.title = WM:NewText(bar, "OVERLAY", 12, "bold")
        bar.title:SetText(d[1])
        bar.status = WM:NewText(bar, "OVERLAY", 11, "bold", { STATUS_RGB.green[1], STATUS_RGB.green[2], STATUS_RGB.green[3], 1 })
        bar.status:SetText("ON")
        bar.dot = Kit.Rect(bar, "ARTWORK", 0, STATUS_RGB.green[1], STATUS_RGB.green[2], STATUS_RGB.green[3], 1)
        bar.exp = bar:CreateTexture(nil, "ARTWORK")
        bar.exp:SetTexture(SECUI)
        if i == 3 then
            bar.exp:SetTexCoord(72 / 128, 92 / 128, 64 / 128, 84 / 128)
        else
            bar.exp:SetTexCoord(96 / 128, 116 / 128, 64 / 128, 84 / 128)
        end
        if i == 1 then
            bar:EnableMouse(true)
            bar:SetScript("OnMouseUp", function()
                MB("Windows Firewall is ON.\n\nInbound " .. EnemyFactionName() .. " connections on port 3724 are blocked.", "info", "Windows Firewall")
            end)
        elseif i == 2 then
            bar:EnableMouse(true)
            bar:SetScript("OnMouseUp", function() UpdateDefinitions() end)
        end
        ui.bars[i] = bar
    end

    -- detections list (XP list view)
    ui.found = WM:NewText(c, "OVERLAY", 11)
    ui.list = CreateFrame("Frame", nil, c)
    ui.list.bg = ui.list:CreateTexture(nil, "BACKGROUND", nil, 0)
    ui.list.bg:SetColorTexture(1, 1, 1, 1)
    ui.list.bg:SetAllPoints(ui.list)
    ui.listEdges = Kit.Edges(ui.list, "BORDER", 0, 0x7f / 255, 0x9d / 255, 0xb9 / 255, 1)
    ui.head = ui.list:CreateTexture(nil, "BACKGROUND", nil, 1)
    Kit.Gradient(ui.head, { 1, 1, 1 }, { 0xeb / 255, 0xea / 255, 0xdb / 255 })
    ui.headLine = Kit.Rect(ui.list, "BORDER", 1, 0xd6 / 255, 0xd2 / 255, 0xc2 / 255, 1)
    ui.heads, ui.headSeps = {}, {}
    for i, col in ipairs(COLS) do
        ui.heads[i] = WM:NewText(ui.list, "OVERLAY", 11)
        ui.heads[i]:SetText(col[1])
        if col[2] > 0 then ui.headSeps[i] = Kit.Rect(ui.list, "BORDER", 2, 0xc7 / 255, 0xc5 / 255, 0xb2 / 255, 1) end
    end
    ui.rows = {}
    for r = 1, ROWS do
        local row = CreateFrame("Button", nil, ui.list)
        row:RegisterForClicks("LeftButtonUp")
        row.hl = Kit.Rect(row, "BACKGROUND", 0, 0x31 / 255, 0x6a / 255, 0xc5 / 255, 1)
        row.hl:SetAllPoints(row)
        row.hl:Hide()
        row.icon = row:CreateTexture(nil, "ARTWORK")
        row.cells = {}
        for i = 1, #COLS do
            local fs = WM:NewText(row, "OVERLAY", 11)
            row.cells[i] = fs
        end
        row:SetScript("OnClick", function(self)
            if not self.entry then return end
            selected = (selected == self.entry) and nil or self.entry
            Sec:Refresh()
        end)
        ui.rows[r] = row
    end

    ui.buttons = {
        WM:Button(c, "Quarantine", 90, 23, function() Quarantine() end),
        WM:Button(c, "Remove threat", 100, 23, function() RemoveThreat() end),
        WM:Button(c, "Update definitions", 120, 23, function() UpdateDefinitions() end),
    }
    ui.buttons[1].wXP, ui.buttons[2].wXP, ui.buttons[3].wXP = 90, 100, 120

    -- progress bar (Luna green blocks)
    ui.progress = CreateFrame("Frame", nil, c)
    ui.progFrame = Kit.Nine(ui.progress, "BACKGROUND", 0, SECUI, 128, 128, 16, 96, 16, 4)
    ui.chunks = {}
    for i = 1, 60 do
        local t = ui.progress:CreateTexture(nil, "ARTWORK")
        t:SetTexture(SECUI)
        t:SetTexCoord(0, 8 / 128, 96 / 128, 112 / 128)
        t:Hide()
        ui.chunks[i] = t
    end
    ui.progress:Hide()
    ui.progText = WM:NewText(c, "OVERLAY", 11)
    ui.progText:Hide()
    ui.foot = WM:NewText(c, "OVERLAY", 11, nil, { 0.42, 0.42, 0.40, 1 })

    -- progress driver (OnUpdate only while a fake job runs)
    ui.driver = CreateFrame("Frame", nil, c)
    ui.driver:Hide()
    ui.driver:SetScript("OnUpdate", function(self, elapsed)
        if not prog.running then self:Hide() return end
        prog.t = prog.t + elapsed
        local p = min(1, prog.t / prog.dur)
        prog.p = p
        local label = ""
        for _, st in ipairs(prog.steps) do if p >= st[1] then label = st[2] end end
        ui.progText:SetText(label .. "  " .. floor(p * 100 + 0.5) .. "%")
        Sec:RefreshProgress(p)
        if p >= 1 then
            prog.running = false
            self:Hide()
            ui.progText:SetText("")
            ui.progress:Hide()
            ui.progText:Hide()
            ui.foot:Show()
            prog.p = 0
            for _, b in ipairs(ui.buttons) do b:SetEnabled(true) end
            local fn = prog.onDone
            prog.onDone = nil
            if fn then
                local ok, err = pcall(fn)
                if not ok and ns.ReportError then ns.ReportError(err) end
            end
        end
    end)

    Layout()
    return ui
end

function Sec:Open()
    if not (ns.WM and ns.WM.CreateWindow) then
        if ns.Balloon then
            ns.Balloon:Show{ anchor = "security", icon = "error", title = "Windows Security Center",
                text = "Security Center could not be started (the window manager is not loaded)." }
        end
        return
    end
    local u = Build()
    if not u then return end
    if u.win:IsOpen() and not u.win:IsMinimized() then u.win:Focus() else u.win:Open() end
    if u.layoutK ~= ns.WM:K() then Layout() end
    self:Refresh()
end

---------------------------------------------------------------------------------------------------
-- wiring
---------------------------------------------------------------------------------------------------
local function Register()
    local tb = ns.Taskbar
    if tb and tb.SetTrayIconClick then
        tb:SetTrayIconClick("security", OnTrayClick)
        tb:SetTrayIconTip("security", TrayTip)
    end
    local WM = ns.WM
    if WM and WM.RegisterApp then
        WM:RegisterApp{ id = "wscui", name = "Security Center", icon = Kit.ICONS.shield,
            launch = function() Sec:Open() end, startMenu = "accessories", order = 70 }
    end
end
Register()

local ev = CreateFrame("Frame")
for _, e in ipairs({ "NAME_PLATE_UNIT_ADDED", "PLAYER_TARGET_CHANGED", "UPDATE_MOUSEOVER_UNIT",
                     "PLAYER_FOCUS_CHANGED", "PLAYER_ENTERING_WORLD", "LOADING_SCREEN_DISABLED" }) do
    pcall(ev.RegisterEvent, ev, e)
end
ev:SetScript("OnEvent", function(_, event, unit)
    if not Enabled() then return end
    if event == "NAME_PLATE_UNIT_ADDED" then
        SafeInspect(unit)
    elseif event == "PLAYER_TARGET_CHANGED" then
        SafeInspect("target")
    elseif event == "UPDATE_MOUSEOVER_UNIT" then
        SafeInspect("mouseover")
    elseif event == "PLAYER_FOCUS_CHANGED" then
        SafeInspect("focus")
    else
        myFaction = nil
        Kit.After(2, Sweep)
    end
end)

ns.RegisterCallback("INIT", function()
    DB()
    Register()
    SetIcon(false)
end)
ns.RegisterCallback("SETTINGS", function(key, value)
    if key == nil or key == "enemyAlert" then
        if not Enabled() then
            activeUntil = 0
            Blink(false)
            if ns.Balloon then ns.Balloon:Clear("security") end
        end
        Sec:Refresh()
    end
end)
