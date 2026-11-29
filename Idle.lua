--[[ RetroCRT - Idle.lua
     "Is anybody sitting at this monitor?" - AFK / idle detection for the away features
     (PowerSave.lua, Screensaver.lua). Contract: tools/SPEC.md, "Extras" -> message IDLE.

     ns.Fire("IDLE", true)   the player is AFK (UnitIsAFK("player"): PLAYER_FLAGS_CHANGED, checked again
                             at PLAYER_ENTERING_WORLD) and has not touched mouse / keyboard since - or is
                             still flagged AFK and has been quiet for REARM (60 s) after a wake.
     ns.Fire("IDLE", false)  wake: mouse moved / button, a key, typing, the character moving, the AFK flag
                             cleared, entering combat, a loading screen, RetroCRT disabled or the monitor
                             powered off. Never fired twice in a row with the same value.
     ns.Idle:IsIdle()        the current state
     ns.Idle:Since()         GetTime() at which the current idle period started (nil while not idle)
     ns.Idle:IsAFK()         an AFK period is being watched (flagged AFK, idle or not)

     The AFK flag turning on (e.g. typing /afk) fires IDLE true at once (out of combat / loading screens,
     RetroCRT enabled and powered; otherwise it counts as a wake and the re-arm time runs); input in the
     first GRACE seconds after that is ignored, so the keystrokes / mouse nudge of "/afk" don't wake it. An AFK flag found at
     PLAYER_ENTERING_WORLD (login, /reload, zoning - always behind a loading screen) or right after one
     takes the re-arm path: idle after REARM quiet seconds.

     Cost: while the player is not AFK nothing runs; only PLAYER_FLAGS_CHANGED, PLAYER_ENTERING_WORLD and
     the two combat edges are registered. While AFK one OnUpdate polls 10x per second (cursor position,
     IsMouseButtonDown, keyboard focus / typing, the AFK flag) and GLOBAL_MOUSE_DOWN,
     MODIFIER_STATE_CHANGED and PLAYER_STARTED_MOVING count as touches.

     Keys: a key listener frame (EnableKeyboard + SetPropagateKeyboardInput(true)). It is set up once, out
     of combat, while hidden, propagation first; it is shown only while AFK, out of combat and while an
     away feature (power saving / screensaver) is on, and only after GetPropagateKeyboardInput() has
     confirmed - every time before it is shown - that each key passes on to the game. If that cannot be
     confirmed, or anything about it errors, keyboard detection stays off for the session (modifier keys,
     typing and movement are still seen through the events / polls above). Its OnKeyDown only sets a
     flag; the wake itself runs on the next frame, outside the key dispatch. It never swallows a key.
]]

local ADDON, ns = ...

local Idle = {}
ns.Idle = Idle

local CreateFrame, GetTime = CreateFrame, GetTime
local pcall, type, tonumber, ipairs = pcall, type, tonumber, ipairs

local POLL         = 0.10   -- input poll interval while AFK (seconds)
local REARM        = 60     -- still AFK and no input this long after a wake -> idle again
local SETTLE       = 5      -- an AFK flag that shows up this soon after a loading screen re-arms instead
local LOAD_MAX     = 120    -- a loading screen that never reported its end stops blocking after this
local MOVE_EPS     = 1.0    -- cursor travel (scale-1 UI units, ~1-2 physical px) that counts as a touch
local GRACE        = 2.0    -- input right after going AFK is ignored: the Enter that sent "/afk", the chat
                            -- box closing, a released Shift, a nudged mouse must not wake the screen at once
-- key listener (see above): OFF - tools/SPEC.md lists keyboard capture / SetPropagateKeyboardInput as
-- risky on this engine, and a listener that failed to propagate would eat every key. Mouse, clicks,
-- modifiers, starting to move and typing still wake the monitor. Flip to true only after testing it.
local USE_KEYBOARD = false

-- registered only while AFK; each one is a touch
local TOUCH_EVENTS = { "GLOBAL_MOUSE_DOWN", "MODIFIER_STATE_CHANGED", "PLAYER_STARTED_MOVING" }

local afk, idle = false, false
local since                         -- GetTime() the current idle period started
local quiet = 0                     -- GetTime() of the last input / interruption (re-arm countdown)
local combat = false
local loading, loadStart, loadEnd = false, 0, -1000
local touched = false               -- input seen by an event / the key listener since the last poll
local curX, curY                    -- cursor position the next movement is measured from
local focus, focusSig               -- keyboard focus (an edit box) and its caret / length
local elapsed = 0
local graceUntil = 0                -- GetTime() until which input only moves the baselines along
local canButtons = true             -- IsMouseButtonDown() without an argument works on this client

local watcher = CreateFrame("Frame")   -- no parent: keeps polling while ns.root is hidden

---------------------------------------------------------------------------------------------------
-- Reading the world (everything pcall'd; a secret or odd value reads as "unknown")
---------------------------------------------------------------------------------------------------
local function isSecret(v)
    if not issecretvalue then return false end
    local ok, res = pcall(issecretvalue, v)
    return not ok or res and true or false
end

-- true / false, or nil when it cannot be read right now
local function readAFK()
    if not UnitIsAFK then return false end
    local ok, v = pcall(UnitIsAFK, "player")
    if not ok or isSecret(v) then return nil end
    return v and true or false
end

local function inCombat()
    if combat then return true end
    if InCombatLockdown then
        local ok, v = pcall(InCombatLockdown)
        return ok and v and true or false
    end
    return false
end

local function readCursor()
    if not GetCursorPosition then return nil end
    local ok, x, y = pcall(GetCursorPosition)
    if ok and type(x) == "number" and type(y) == "number" then return x, y end
    return nil
end

-- the focused edit box (chat, search, ...) plus a signature of its caret and length: typing changes it
local function readFocus()
    if not GetCurrentKeyBoardFocus then return nil, nil end
    local ok, f = pcall(GetCurrentKeyBoardFocus)
    if not ok or type(f) ~= "table" then return nil, nil end
    local ok1, pos = pcall(f.GetCursorPosition, f)
    local ok2, len = pcall(f.GetNumLetters, f)
    pos = ok1 and tonumber(pos) or -1
    len = ok2 and tonumber(len) or -1
    return f, pos * 65536 + len
end

-- RetroCRT enabled, monitor powered, out of combat and loading screens
local function allowed(t)
    local db = ns.db
    if not (db and db.enabled) or ns.power == false then return false end
    if inCombat() then return false end
    if loading and (t or GetTime()) - loadStart < LOAD_MAX then return false end
    return true
end

---------------------------------------------------------------------------------------------------
-- Key listener
---------------------------------------------------------------------------------------------------
local keys, keysOK          -- keysOK: nil = not set up yet, true = verified, false = off for the session

local function onKeyDown()
    touched = true          -- nothing else: the key always travels on to the game
end

local function keysOff()
    keysOK = false
    if keys then
        pcall(keys.Hide, keys)
        pcall(keys.EnableKeyboard, keys, false)
        pcall(keys.SetScript, keys, "OnKeyDown", nil)
    end
end

local function propagates()
    local ok, v = pcall(keys.GetPropagateKeyboardInput, keys)
    return ok and v == true
end

local function buildKeys()
    if keysOK ~= nil then return keysOK end
    if not USE_KEYBOARD then keysOK = false return false end
    if inCombat() then return false end           -- set up later, out of combat
    local ok = pcall(function()
        keys = CreateFrame("Frame")
        keys:Hide()
        keys:SetFrameStrata("TOOLTIP")
        keys:SetSize(1, 1)
        keys:SetPoint("BOTTOMLEFT", 0, 0)
        keys:EnableMouse(false)
        keys:SetPropagateKeyboardInput(true)       -- first: from here on every key passes through
        keys:SetScript("OnKeyDown", onKeyDown)
        keys:EnableKeyboard(true)
    end)
    if ok and keys and propagates() then keysOK = true else keysOff() end
    return keysOK
end

local function wantKeys()
    if not afk or inCombat() then return false end
    local db = ns.db
    if not (db and db.enabled) then return false end
    return (db.powerSave or (db.screensaver and db.screensaver ~= "off")) and true or false
end

local function updateKeys()
    if wantKeys() and buildKeys() then
        if not propagates() then keysOff() return end
        if not keys:IsShown() then pcall(keys.Show, keys) end
    elseif keys and keys:IsShown() then
        pcall(keys.Hide, keys)
    end
end

---------------------------------------------------------------------------------------------------
-- State
---------------------------------------------------------------------------------------------------
local function goIdle(t)
    if idle then return end
    idle, since = true, t or GetTime()
    ns.Fire("IDLE", true)
end

local function wake(t)
    quiet = t or GetTime()
    if not idle then return end
    idle, since = false, nil
    ns.Fire("IDLE", false)
end

-- any touch since the last poll? (moves the cursor / focus baselines along)
local function sawInput()
    local hit = touched
    touched = false
    local x, y = readCursor()
    if x then
        if curX then
            local dx, dy = x - curX, y - curY
            if dx * dx + dy * dy > MOVE_EPS * MOVE_EPS then
                hit = true
                curX, curY = x, y
            end
        else
            curX, curY = x, y
        end
    end
    if canButtons and IsMouseButtonDown then
        local ok, down = pcall(IsMouseButtonDown)
        if not ok then
            canButtons = false                    -- GLOBAL_MOUSE_DOWN still reports clicks
        elseif not isSecret(down) and down then
            hit = true
        end
    end
    local f, sig = readFocus()
    if f ~= focus or (f and sig ~= focusSig) then hit = true end
    focus, focusSig = f, sig
    return hit
end

local stopAFK   -- forward

local function poll()
    local t = GetTime()
    if readAFK() == false then stopAFK() return end
    updateKeys()
    if t < graceUntil then
        sawInput()                                -- just settle the cursor / focus baselines
    elseif sawInput() then
        wake(t)
    end
    if idle then
        if not allowed(t) then wake(t) end
    elseif not allowed(t) then
        quiet = t                                 -- the re-arm countdown starts once allowed again
    elseif t - quiet >= REARM then
        goIdle(t)
    end
end

local function onUpdate(_, dt)
    elapsed = elapsed + (tonumber(dt) or 0)
    if elapsed < POLL and not touched then return end
    elapsed = 0
    poll()
end

local function startAFK(rearm)
    if afk then return end
    afk = true
    local t = GetTime()
    touched, elapsed = false, 0
    graceUntil = t + GRACE
    curX, curY = readCursor()
    focus, focusSig = readFocus()
    for _, e in ipairs(TOUCH_EVENTS) do pcall(watcher.RegisterEvent, watcher, e) end
    watcher:SetScript("OnUpdate", onUpdate)
    updateKeys()
    if not rearm and allowed(t) then goIdle(t) else quiet = t end
end

stopAFK = function()
    if not afk then return end
    afk = false
    for _, e in ipairs(TOUCH_EVENTS) do pcall(watcher.UnregisterEvent, watcher, e) end
    watcher:SetScript("OnUpdate", nil)
    touched = false
    focus, focusSig = nil, nil
    updateKeys()                                  -- hides the key listener
    wake()
end

local function checkAFK(rearm)
    local a = readAFK()
    if a == nil then return end
    if a then startAFK(rearm) else stopAFK() end
end

---------------------------------------------------------------------------------------------------
-- Events and messages
---------------------------------------------------------------------------------------------------
for _, e in ipairs({ "PLAYER_FLAGS_CHANGED", "PLAYER_ENTERING_WORLD", "PLAYER_REGEN_DISABLED",
                     "PLAYER_REGEN_ENABLED" }) do
    pcall(watcher.RegisterEvent, watcher, e)
end

watcher:SetScript("OnEvent", function(_, event)
    if event == "PLAYER_FLAGS_CHANGED" then       -- also fires for group members: just re-read ours
        checkAFK(GetTime() - loadEnd < SETTLE)
    elseif event == "PLAYER_ENTERING_WORLD" then
        loadEnd = GetTime()
        quiet = loadEnd
        checkAFK(true)
    elseif event == "PLAYER_REGEN_DISABLED" then
        combat = true
        updateKeys()                              -- the key listener is never up in combat
        wake()
    elseif event == "PLAYER_REGEN_ENABLED" then
        combat = false
        quiet = GetTime()
        updateKeys()
    else                                          -- TOUCH_EVENTS
        touched = true                            -- handled on the next frame
    end
end)

do
    local ok, v = pcall(function() return InCombatLockdown and InCombatLockdown() end)
    combat = ok and v and true or false
end

ns.RegisterCallback("LOADING_START", function()
    loading, loadStart = true, GetTime()
    wake()
end)

ns.RegisterCallback("LOADING_END", function()
    loading = false
    loadEnd = GetTime()
    quiet = loadEnd
end)

ns.RegisterCallback("ENABLED", function(on)
    if on then quiet = GetTime() else wake() end
    updateKeys()
end)

ns.RegisterCallback("POWER", function(on)
    if on then quiet = GetTime() else wake() end
end)

ns.RegisterCallback("SETTINGS", function(key)
    if key == nil or key == "powerSave" or key == "screensaver" or key == "enabled" then updateKeys() end
end)

---------------------------------------------------------------------------------------------------
-- API
---------------------------------------------------------------------------------------------------
function Idle:IsIdle() return idle end
function Idle:Since() if idle then return since end return nil end
function Idle:IsAFK() return afk end
