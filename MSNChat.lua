--[[ RetroCRT - MSNChat.lua
     MSN Messenger 7.5 conversation windows: whispers leave the chat frame and live here.

     * Routing (setting db.msnWhispers, "MSN CHATS"; MSN signed in; WM.lua present):
       ChatFrame message-event filters on CHAT_MSG_WHISPER(_INFORM), CHAT_MSG_BN_WHISPER(_INFORM),
       CHAT_MSG_AFK and CHAT_MSG_DND hide those lines from every chat frame (the filter runs per chat
       frame, so it only decides; it never builds anything). A separate event frame appends each
       message once to that contact's conversation window (one window per contact: "w:<name>" for
       characters, "b:<bnetAccountID>" for Battle.net). Nothing is hidden that cannot be shown:
       a message whose text or sender is a secret value (12.x restricted chat), a GM whisper, or
       any message while the conversation module is not ready stays in the chat frame. The filter
       body runs under pcall and returns false on any error. Secret text from a known sender is
       still shown in the window through FontString:SetText(secret) as a whole (never compared,
       concatenated, measured or saved).
       The filtered whispers skip Blizzard's own "reply to last tell" bookkeeping (we do not touch
       ChatEdit_SetLastTellTarget: writing that from add-on code would taint the chat edit box);
       replies go through the MSN window (Enter / Send) or /w as usual.
     * Window (MSN 7.5): "<Name> - Conversation", menu bar, toolbar (Invite = invite to group,
       Send Files, Webcam, Audio, Activities, Games, Block = ignore), "To: Name <name@realm.wow>",
       history ("Name says:" + indented message, MSN emoticons and raid-target icons inline, system
       lines: away / busy notices, nudges, undeliverable messages), format bar (font, emoticon
       picker, voice clip, wink, background, nudge), input box + Send, display pictures (yours =
       the player portrait, theirs = class icon / MSN default picture), status bar ("Last message
       received at ..." / "Name is typing a message." between RetroCRT users).
     * Incoming message: window opens by itself (unfocused; minimized while in combat or while
       you are typing somewhere else) and its taskbar button flashes; MSN's "new message" sound
       plays unless you are typing in that conversation; a toast shows it while minimized.
       Nudges (whisper "*nudge*") shake the window + msn_nudge.
     * History: per contact for the session; the last lines are kept in db.msn.hist (plain text
       only) and shown greyed when the conversation is opened again. ]]

local ADDON, ns = ...

local MSN = ns.MSN
if not MSN then return end

local Chat = {}
ns.MSNChat = Chat

local floor, max, min, abs, sin = math.floor, math.max, math.min, math.abs, math.sin
local tonumber, tostring, type, pairs, ipairs, select, pcall = tonumber, tostring, type, pairs, ipairs, select, pcall
local tinsert, tremove, concat, wipe = table.insert, table.remove, table.concat, wipe

local MEDIA = ns.MEDIA or "Interface\\AddOns\\RetroCRT\\Media\\"
local IsSecret, Str, Num, Hex, Font, FS, Rect, Grad = MSN.IsSecret, MSN.Str, MSN.Num, MSN.Hex, MSN.Font, MSN.FS, MSN.Rect, MSN.Grad
local Border, PlaceBorder, One, SafeRun, Report, Call = MSN.Border, MSN.PlaceBorder, MSN.One, MSN.SafeRun, MSN.Report, MSN.Call

local NUDGE_TEXT = "*nudge*"
local NUDGE_IN = { ["*nudge*"] = true, ["*buzz*"] = true, ["<nudge>"] = true, ["*nudges you*"] = true }
local HIST_KEEP, HIST_SHOW, HIST_CONVS = 30, 12, 40
local MAX_ENTRIES = 300
local ADDON_PREFIX = "RCRTMSN"

local convs = {}          -- key -> conversation
Chat.convs = convs

---------------------------------------------------------------------------------------------------
-- emoticons (msn_emo.tga: 19x19 on a 21 px grid, 12 per row) - MSN's own shortcuts
---------------------------------------------------------------------------------------------------
local EMOTICONS = {
    { 0, ":-)", ":)" }, { 1, ":-D", ":D" }, { 2, ";-)", ";)" }, { 3, ":-O", ":O" }, { 4, ":-P", ":P" },
    { 5, "(H)" }, { 6, ":-@", ":@" }, { 7, ":-$", ":$" }, { 8, ":-S", ":S" }, { 9, ":-(", ":(" },
    { 10, ":'(" }, { 11, ":-|", ":|" }, { 12, "(6)" }, { 13, "(A)" }, { 14, "(L)" }, { 15, "(U)" },
    { 16, "(M)" }, { 17, "(@)" }, { 18, "(&)" }, { 19, "(S)" }, { 20, "(*)" }, { 21, "(~)" },
    { 22, "(8)" }, { 23, "(E)" }, { 24, "(F)" }, { 25, "(W)" }, { 26, "(O)" }, { 27, "(K)" },
    { 28, "(G)" }, { 29, "(^)" }, { 30, "(P)" }, { 31, "(I)" }, { 32, "(C)" }, { 33, "(T)" },
    { 34, "({)" }, { 35, "(})" }, { 36, "(B)" }, { 37, "(D)" }, { 38, "(Z)" }, { 39, "(X)" },
    { 40, "(Y)" }, { 41, "(N)" }, { 42, ":-[", ":[" }, { 43, "(nah)" }, { 44, "(%)" }, { 45, "(#)" },
    { 46, "(R)" }, { 47, ":-#" }, { 48, "8o|" }, { 49, "8-|" }, { 50, "^o)" }, { 51, ":-*" },
    { 52, "+o(" }, { 53, "(sn)" }, { 54, "(tu)" }, { 55, "(pl)" }, { 56, "(||)" }, { 57, "(pi)" },
    { 58, "(so)" }, { 59, "(au)" }, { 60, "(ap)" }, { 61, "(um)" }, { 62, "(ip)" }, { 63, "(co)" },
    { 64, "(mp)" }, { 65, "(brb)" }, { 66, "(st)" }, { 67, "(yn)" }, { 68, "(h5)" }, { 69, "(mo)" },
    { 70, "(bah)" }, { 71, ":^)" }, { 72, "*-)" }, { 73, "(li)" }, { 74, "<:o)" }, { 75, "8-)" },
    { 76, "(ci)" }, { 77, "|-)" }, { 78, "(xx)" },
}
-- the picker shows MSN 7's first page
local PICKER = { 0, 1, 2, 3, 4, 5, 6, 7, 8, 9, 10, 11, 12, 13, 14, 15, 16, 17, 20, 22, 24, 27, 29, 32, 36,
                 40, 41, 37, 34, 35 }
local PICKER_CODE = {}

-- lowercased code -> index; longest codes first
local CODES = {}
do
    local seen = {}
    for _, e in ipairs(EMOTICONS) do
        for i = 2, #e do
            local c = e[i]:lower()
            if not seen[c] then
                seen[c] = true
                CODES[#CODES + 1] = { c, e[1], #c }
            end
            if i == 2 and not PICKER_CODE[e[1]] then PICKER_CODE[e[1]] = e[i] end
        end
    end
    table.sort(CODES, function(a, b) return a[3] > b[3] end)
end

local RAID = { star = 1, circle = 2, coin = 2, diamond = 3, triangle = 4, moon = 5, square = 6,
               cross = 7, x = 7, skull = 8 }

local function EmoTag(i, size)
    local x, y = (i % 12) * 21, floor(i / 12) * 21
    return "|T" .. MEDIA .. "msn_emo:" .. size .. ":" .. size .. ":0:0:256:256:" .. x .. ":" .. (x + 19)
        .. ":" .. y .. ":" .. (y + 19) .. "|t"
end

-- plain text (not inside |H...|h links) -> MSN emoticons + raid icons as inline textures
local function Decorate(text, size)
    if type(text) ~= "string" or text == "" then return text end
    local out = {}
    local pos, n = 1, #text
    local lower = text:lower()
    while pos <= n do
        local c = text:sub(pos, pos)
        if c == "|" then
            -- keep escape sequences intact: links |H...|h...|h, colors |cAARRGGBB, |r, textures |T...|t
            local nx = text:sub(pos + 1, pos + 1)
            if nx == "H" then
                local e = text:find("|h.-|h", pos + 2)
                local _, e2 = text:find("|h.-|h", pos + 2)
                if e and e2 then
                    out[#out + 1] = text:sub(pos, e2)
                    pos = e2 + 1
                else
                    out[#out + 1] = text:sub(pos)
                    pos = n + 1
                end
            elseif nx == "T" or nx == "A" or nx == "K" then
                local _, e2 = text:find("|[tak]", pos + 2)
                if e2 then out[#out + 1] = text:sub(pos, e2); pos = e2 + 1
                else out[#out + 1] = text:sub(pos); pos = n + 1 end
            elseif nx == "c" then
                out[#out + 1] = text:sub(pos, pos + 9)
                pos = pos + 10
            else
                out[#out + 1] = text:sub(pos, pos + 1)
                pos = pos + 2
            end
        elseif c == "{" then
            local word = lower:match("^{(%a+%d?)}", pos)
            local idx = word and (RAID[word] or tonumber(word:match("^rt(%d)$")))
            if idx and idx >= 1 and idx <= 8 then
                out[#out + 1] = "|TInterface\\TargetingFrame\\UI-RaidTargetingIcon_" .. idx .. ":" .. size .. ":" .. size .. "|t"
                pos = pos + #word + 2
            else
                out[#out + 1] = c
                pos = pos + 1
            end
        else
            local hit
            for i = 1, #CODES do
                local code = CODES[i]
                if lower:sub(pos, pos + code[3] - 1) == code[1] then hit = code break end
            end
            if hit then
                out[#out + 1] = EmoTag(hit[2], size)
                pos = pos + hit[3]
            else
                out[#out + 1] = c
                pos = pos + 1
            end
        end
    end
    return concat(out)
end
Chat.Decorate = Decorate

---------------------------------------------------------------------------------------------------
-- helpers
---------------------------------------------------------------------------------------------------
local function DB() return MSN.DB() end

local function Active()
    local db = ns.db
    return db and db.enabled and db.msnWhispers and MSN:Ready() and not MSN:SignedOut() and true or false
end
Chat.Active = Active

local function Ready()
    return ns.db and ns.db.enabled and MSN:Ready() and true or false
end

local function Trim(s)
    return (s:gsub("^%s+", ""):gsub("%s+$", ""))
end

local function SendWhisper(text, target)
    local ci = C_ChatInfo
    if ci and ci.SendChatMessage then
        local ok, err = pcall(ci.SendChatMessage, text, "WHISPER", nil, target)
        if ok then return true end
    end
    if SendChatMessage then
        local ok = pcall(SendChatMessage, text, "WHISPER", nil, target)
        return ok
    end
    return false
end

local function KeyboardBusy()
    local f = GetCurrentKeyBoardFocus and GetCurrentKeyBoardFocus()
    if not f then return false end
    for _, c in pairs(convs) do
        if c.input and f == c.input.edit then return false end
    end
    return true
end

local function InCombat()
    return InCombatLockdown and InCombatLockdown() or false
end

local function Address(c)
    if c.kind == "bn" then
        local contact = MSN:GetContact(c.key)
        return contact and contact.battleTag or "Battle.net"
    end
    local name = c.target or c.display or "?"
    local base, realm = name:match("^([^%-]+)%-(.+)$")
    return (base or name):lower() .. "@" .. MSN.RealmSlug(realm) .. ".wow"
end

---------------------------------------------------------------------------------------------------
-- conversations
---------------------------------------------------------------------------------------------------
local Conv = {}
Conv.__index = Conv

local function NewConv(key, kind)
    local c = setmetatable({ key = key, kind = kind, entries = {}, rows = {}, nRows = 0 }, Conv)
    convs[key] = c
    return c
end

-- updates display / target / class from the contact list or a whisper sender
function Conv:Refresh(sender, guid)
    local contact = MSN:GetContact(self.key)
    if contact then
        self.display = contact.name
        if contact.kind == "wow" then self.target = contact.whisper end
        self.classFile = contact.classFile or self.classFile
        self.bnID = contact.bnID or self.bnID
        self.contact = contact
    end
    if sender and self.kind == "wow" and not contact then
        -- a stranger: the sender as the server spells it (keys are lowercase)
        self.target = sender
        self.display = MSN.ShortName(sender) or sender
    elseif sender and self.kind == "bn" and not contact then
        self.display = sender        -- the |K...|k name token: renders as the friend's name
    end
    if guid then
        local cf = MSN.InfoFromGUID(guid)
        if cf then self.classFile = cf end
    end
    self.display = self.display or (self.target and MSN.ShortName(self.target)) or "Unknown"
end

function Chat:Get(key, create, kind)
    local c = convs[key]
    if not c and create then
        c = NewConv(key, kind or (key:sub(1, 2) == "b:" and "bn" or "wow"))
        if c.kind == "bn" then c.bnID = tonumber(key:sub(3)) end
        if c.kind == "wow" then
            local n = key:sub(3)
            c.target = n:sub(1, 1):upper() .. n:sub(2)
        end
        c:Refresh()
        c:LoadHistory()
    end
    return c
end

function Conv:LoadHistory()
    local m = DB()
    local h = m and m.hist[self.key]
    if type(h) ~= "table" then return end
    local first = max(1, #h - HIST_SHOW + 1)
    for i = first, #h do
        local e = h[i]
        if type(e) == "table" and type(e.x) == "string" then
            self.entries[#self.entries + 1] = { t = e.t or "msg", me = e.me, name = e.n, text = e.x, time = e.s, old = true }
        end
    end
    if #self.entries > 0 then
        self.entries[#self.entries + 1] = { t = "sep", old = true }
    end
end

function Conv:Save(e)
    if e.secret or e.old or not (e.t == "msg" or e.t == "nudge") then return end
    local m = DB()
    if not m then return end
    local h = m.hist[self.key]
    if type(h) ~= "table" then
        -- cap the number of stored conversations
        local n = 0
        for _ in pairs(m.hist) do n = n + 1 end
        if n >= HIST_CONVS then
            local oldestKey, oldest
            for key, list in pairs(m.hist) do
                local t = type(list) == "table" and list[#list] and list[#list].s or 0
                if not oldest or t < oldest then oldest, oldestKey = t, key end
            end
            if oldestKey then m.hist[oldestKey] = nil end
        end
        h = {}
        m.hist[self.key] = h
    end
    h[#h + 1] = { t = e.t, me = e.me or nil, n = (self.kind == "wow") and e.name or nil, x = e.text or "", s = e.time }
    while #h > HIST_KEEP do tremove(h, 1) end
end

function Conv:Add(e)
    e.time = e.time or time()
    self.entries[#self.entries + 1] = e
    if #self.entries > MAX_ENTRIES then
        tremove(self.entries, 1)
        self.dirtyAll = true
    end
    self:Save(e)
    if e.t == "msg" and not e.me then self.lastIn = e.time end
    if self.win then
        if self.dirtyAll then self:Render() else self:RenderNew() end
        self:UpdateStatus()
    end
end

---------------------------------------------------------------------------------------------------
-- the window
---------------------------------------------------------------------------------------------------
local W_OUT, H_OUT = 476, 440
local MENU_H, TB_H, TO_H, FMT_H, IN_H, STAT_H, PAD, DPCOL, DP = 20, 54, 24, 26, 62, 20, 8, 116, 100
local TOOLBAR = {
    { "t_invite", "Invite" }, { "t_files", "Send Files" }, { "t_webcam", "Webcam" },
    { "t_audio", "Audio" }, { "t_activities", "Activities" }, { "t_games", "Games" },
}

local cascade = 0

local function ConvMenus(c)
    return {
        { "File", function()
            return {
                { text = "Save As...", disabled = true },
                { text = "Close", func = function() c:Close() end },
            }
        end },
        { "Edit", function()
            return {
                { text = "Clear Conversation", func = function() c:Clear() end },
                { text = "Insert Emoticon...", func = function() c:EmoticonPicker() end },
            }
        end },
        { "Actions", function()
            local contact = MSN:GetContact(c.key)
            return {
                { text = "Send a Nudge", icon = "i_nudge", func = function() Chat:Nudge(c.key) end },
                { text = "Invite to Group", func = function() c:Invite() end },
                { text = "View Profile", disabled = not contact, func = function() MSN:ViewProfile(contact) end },
                { text = "Add to Contact List", disabled = (contact ~= nil) or c.kind ~= "wow",
                  func = function()
                      if C_FriendList and C_FriendList.AddFriend then pcall(C_FriendList.AddFriend, c.target) end
                      MSN:QueueRefresh(0.5)
                  end },
            }
        end },
        { "Tools", function()
            local db = ns.db or {}
            return {
                { text = "Show Whispers in MSN Messenger", checked = db.msnWhispers,
                  func = function() if ns.Set then ns:Set("msnWhispers", not db.msnWhispers) end end },
                { text = "Play MSN Sounds", checked = db.msnSound,
                  func = function() if ns.Set then ns:Set("msnSound", not db.msnSound) end end },
            }
        end },
        { "Help", function()
            return { { text = "About MSN Messenger", func = function()
                MSN:Alert("About MSN Messenger", "MSN Messenger\nVersion 7.5 (7.5.0322)\n\nRunning inside RetroCRT.", "info")
            end } }
        end },
    }
end

local function ToolButton(parent, icon, label, onClick)
    local b = CreateFrame("Button", nil, parent)
    b:RegisterForClicks("LeftButtonUp")
    b.hl = b:CreateTexture(nil, "BACKGROUND", nil, 0)
    b.hl:SetAllPoints(b)
    Grad(b.hl, "f3f5fb", "dfe5f6")
    b.hl:Hide()
    b.edge = Border(b, "BORDER", "8ea3c9")
    for _, e in ipairs(b.edge) do e:Hide() end
    b.icon = b:CreateTexture(nil, "ARTWORK")
    MSN.SetIcon(b.icon, icon)
    b.iw, b.ih = MSN.IconSize(icon)
    b.text = FS(b, "OVERLAY", 11, false, { Hex("1d2e5a") })
    b.text:SetJustifyH("CENTER")
    b.text:SetText(label or "")
    b:SetScript("OnEnter", function(self) self.hl:Show(); for _, e in ipairs(self.edge) do e:Show() end end)
    b:SetScript("OnLeave", function(self) self.hl:Hide(); for _, e in ipairs(self.edge) do e:Hide() end end)
    b:SetScript("OnMouseDown", function(self) self.icon:SetVertexColor(0.85, 0.85, 0.85) end)
    b:SetScript("OnMouseUp", function(self) self.icon:SetVertexColor(1, 1, 1) end)
    b:SetScript("OnClick", function(self, button) if onClick then SafeRun(onClick, self, button) end end)
    function b:Layout(k, w, h, small)
        self:SetSize(w * k, h * k)
        PlaceBorder(self.edge, self, One(k))
        Font(self.text, 11, false, k)
        self.icon:ClearAllPoints()
        self.icon:SetSize(self.iw * k, self.ih * k)
        if small then
            self.icon:SetPoint("LEFT", self, "LEFT", 3 * k, 0)
            self.text:ClearAllPoints()
            self.text:SetPoint("LEFT", self.icon, "RIGHT", 3 * k, 0)
        else
            self.icon:SetPoint("TOP", self, "TOP", 0, -3 * k)
            self.text:ClearAllPoints()
            self.text:SetPoint("TOP", self, "TOP", 0, -34 * k)
        end
    end
    return b
end

local function SmallButton(parent, icon, tip, onClick, arrow)
    local b = MSN.IconButton(parent, icon, tip, onClick)
    b.iw, b.ih = MSN.IconSize(icon)
    if arrow then
        b.arrow = b:CreateTexture(nil, "ARTWORK")
        MSN.SetIcon(b.arrow, "a_down")
    end
    local base = b.Layout
    function b:Layout(k)
        local w = self.iw + 6 + (self.arrow and 9 or 0)
        base(self, k, w, 22)
        self.icon:SetSize(self.iw * k, self.ih * k)
        self.icon:ClearAllPoints()
        self.icon:SetPoint("LEFT", self, "LEFT", 3 * k, 0)
        if self.arrow then
            self.arrow:SetSize(16 * k, 16 * k)
            self.arrow:ClearAllPoints()
            self.arrow:SetPoint("LEFT", self.icon, "RIGHT", -4 * k, -1 * k)
        end
        return w
    end
    return b
end

function Conv:Build()
    if self.win then return self.win end
    cascade = cascade + 1
    local step = (cascade - 1) % 6
    local dw, dh = 1024, 738
    if ns.WM and ns.WM.DesktopSize then
        local ok, a, b = pcall(ns.WM.DesktopSize, ns.WM)
        if ok and tonumber(a) then dw, dh = a, b end
    end
    local c = self
    local win = MSN.NewWindow({
        id = "msnconv:" .. self.key, save = false, title = (self.display or "?") .. " - Conversation",
        icon = MSN.IconSpec("w_conv"), w = W_OUT, h = H_OUT, minW = 380, minH = 340,
        x = floor(max(10, min(dw - W_OUT - 290, 120 + step * 24))), y = floor(max(10, min(dh - H_OUT - 10, 60 + step * 24))),
        resizable = true, maximizable = true, taskbar = true,
        onClose = function() c:OnClose(); return nil end,
        onResize = function() c:Layout() end,
        onShow = function() c:OnShow() end,
        onFocus = function() c:OnFocus() end,
        onBlur = function() if c.input then c.input.edit:ClearFocus() end end,
    })
    if not win then return nil end
    self.win = win
    local k = MSN.WinK(win)
    self.k = k
    local ct = win.content

    ct.msnbg = ct:CreateTexture(nil, "BACKGROUND", nil, 0)
    ct.msnbg:SetAllPoints(ct)
    Grad(ct.msnbg, "cfddf4", "f7f8fd")
    ct.swoosh = ct:CreateTexture(nil, "BACKGROUND", nil, 1)
    ct.swoosh:SetTexture(MEDIA .. "msn_swoosh")
    ct.swoosh:SetTexCoord(0, 1, 0, 171 / 256)
    ct.swoosh:SetAlpha(0.9)

    self.menubar = MSN.MenuBar(ct)
    self.menubar:Set(ConvMenus(self), k)

    -- toolbar
    self.tools = {}
    for i, t in ipairs(TOOLBAR) do
        self.tools[i] = ToolButton(ct, t[1], t[2], function() c:Tool(t[1]) end)
    end
    self.block = ToolButton(ct, "t_block", "Block", function() c:Tool("t_block") end)
    self.tbLine = Rect(ct, "BORDER", 0, Hex("a9bde0"))

    -- To: bar
    self.to = CreateFrame("Frame", nil, ct)
    self.to.bg = Rect(self.to, "BACKGROUND", 0, 1, 1, 1, 0.55)
    self.to.bg:SetAllPoints(self.to)
    self.to.edge = Border(self.to, "BORDER", "b9c9e6")
    self.to.label = FS(self.to, "OVERLAY", 11, false, { Hex("4b5d7d") }, k)
    self.to.label:SetText("To:")
    self.to.name = FS(self.to, "OVERLAY", 11, true, nil, k)
    self.to.name:SetWordWrap(false)
    self.to.addr = FS(self.to, "OVERLAY", 11, false, { Hex("4b5d7d") }, k)
    self.to.addr:SetWordWrap(false)
    self.to.icon = self.to:CreateTexture(nil, "ARTWORK")

    -- history
    self.histBox = CreateFrame("Frame", nil, ct)
    self.histBox.bg = Rect(self.histBox, "BACKGROUND", 0, 1, 1, 1, 1)
    self.histBox.bg:SetAllPoints(self.histBox)
    self.histBox.edge = Border(self.histBox, "BORDER", "7f9db9")
    self.scroll = MSN.Scroller(self.histBox, nil, true)

    -- display pictures
    self.dpThem = MSN.DisplayPicture(ct, DP, k)
    self.dpMe = MSN.DisplayPicture(ct, DP, k)
    self.dpThem.arrow = self.dpThem:CreateTexture(nil, "ARTWORK", nil, 2)
    MSN.SetIcon(self.dpThem.arrow, "a_down")
    self.dpMe.arrow = self.dpMe:CreateTexture(nil, "ARTWORK", nil, 2)
    MSN.SetIcon(self.dpMe.arrow, "a_down")

    -- format bar
    self.fmt = {
        SmallButton(ct, "i_font", "Change Font", function() c:FontMenu() end),
        SmallButton(ct, "i_emo", "Select an emoticon", function(btn) c:EmoticonPicker(btn) end, true),
        SmallButton(ct, "i_voice", "Voice clip", function() c:Sys("Voice clips are not available in this conversation.") end),
        SmallButton(ct, "i_wink", "Send a wink", function() c:InsertText(";)") end, true),
        SmallButton(ct, "i_bg", "Change background", function() c:Sys("Backgrounds are not available in this conversation.") end, true),
        SmallButton(ct, "i_nudge", "Send a nudge", function() Chat:Nudge(c.key) end),
    }

    -- input
    self.input = MSN.EditBox(ct, true, k, 12)
    local edit = self.input.edit
    edit:SetMaxLetters(255)
    edit:SetScript("OnEnterPressed", function(me)
        c:SendFromInput()
    end)
    edit:SetScript("OnTextChanged", function(me, user)
        local t = me:GetText() or ""
        if t:find("[\r\n]") then
            me:SetText((t:gsub("[\r\n]", "")))
            c:SendFromInput()
            return
        end
        if user then c:Typing() end
        if c.send and c.send.SetEnabled then c.send:SetEnabled(t ~= "") end
    end)
    edit:SetScript("OnEditFocusGained", function() if c.win then c.win:Flash(false) end end)
    self.send = MSN.Button(ct, "Send", 58, 30, function() c:SendFromInput() end, k)
    if self.send.SetEnabled then self.send:SetEnabled(false) end
    self.search = MSN.Button(ct, "Search", 58, 22, function()
        c:Sys("Search is not available. Try the in-game /who command.")
    end, k)

    -- status bar
    self.status = FS(ct, "OVERLAY", 11, false, { Hex("4b5d7d") }, k)
    self.status:SetWordWrap(false)

    self:Layout()
    self:Render()
    return win
end

function Conv:Layout()
    local win = self.win
    if not win then return end
    local k = MSN.WinK(win)
    self.k = k
    local cw, ch = MSN.ClientSize(win)
    if not cw or cw <= 0 then return end
    local ct = win.content
    local one = One(k)
    local W, H = cw / k, ch / k                       -- XP px

    ct.swoosh:ClearAllPoints()
    ct.swoosh:SetPoint("TOPRIGHT", ct, "TOPRIGHT", 0, 0)
    ct.swoosh:SetSize(min(cw, 485 * k), min(cw, 485 * k) * 171 / 256)

    self.menubar:ClearAllPoints()
    self.menubar:SetPoint("TOPLEFT", ct, "TOPLEFT", 0, 0)
    self.menubar:Layout(k, cw)

    -- toolbar
    local x = PAD - 2
    local y = MENU_H + 2
    for _, b in ipairs(self.tools) do
        local tw = max(b.iw + 14, 58)
        b:Layout(k, tw, TB_H - 4)
        b:ClearAllPoints()
        b:SetPoint("TOPLEFT", ct, "TOPLEFT", x * k, -y * k)
        x = x + tw + 1
        b:SetShown(x < W - 60)
    end
    self.block:Layout(k, 52, 20, true)
    self.block:ClearAllPoints()
    self.block:SetPoint("TOPRIGHT", ct, "TOPRIGHT", -PAD * k, -(y + 2) * k)
    self.tbLine:ClearAllPoints()
    self.tbLine:SetPoint("TOPLEFT", ct, "TOPLEFT", 0, -(MENU_H + TB_H) * k)
    self.tbLine:SetPoint("TOPRIGHT", ct, "TOPRIGHT", 0, -(MENU_H + TB_H) * k)
    self.tbLine:SetHeight(one)

    local left, right = PAD, W - DPCOL
    local top = MENU_H + TB_H + 5

    -- To:
    local to = self.to
    to:ClearAllPoints()
    to:SetPoint("TOPLEFT", ct, "TOPLEFT", left * k, -top * k)
    to:SetSize((right - left) * k, (TO_H - 2) * k)
    PlaceBorder(to.edge, to, one)
    Font(to.label, 11, false, k)
    Font(to.name, 11, true, k)
    Font(to.addr, 11, false, k)
    to.label:ClearAllPoints()
    to.label:SetPoint("LEFT", to, "LEFT", 6 * k, 0)
    to.icon:SetSize(16 * k, 16 * k)
    to.icon:ClearAllPoints()
    to.icon:SetPoint("LEFT", to.label, "RIGHT", 4 * k, 0)
    to.name:ClearAllPoints()
    to.name:SetPoint("LEFT", to.icon, "RIGHT", 3 * k, 0)
    to.addr:ClearAllPoints()
    to.addr:SetPoint("LEFT", to.name, "RIGHT", 4 * k, 0)
    to.addr:SetPoint("RIGHT", to, "RIGHT", -6 * k, 0)
    top = top + TO_H + 2

    -- bottom stack
    local bottom = H - STAT_H
    local inTop = bottom - IN_H
    local fmtTop = inTop - FMT_H

    -- history
    local hb = self.histBox
    hb:ClearAllPoints()
    hb:SetPoint("TOPLEFT", ct, "TOPLEFT", left * k, -top * k)
    local histH = fmtTop - top - 2
    hb:SetSize((right - left) * k, histH * k)
    PlaceBorder(hb.edge, hb, one)
    local s = self.scroll
    s.holder:ClearAllPoints()
    s.holder:SetPoint("TOPLEFT", hb, "TOPLEFT", one, -one)
    local wasBottom = s:AtBottom()
    s:Layout(k, (right - left) * k - 2 * one, histH * k - 2 * one)

    -- format bar
    local fx = left
    for _, b in ipairs(self.fmt) do
        local w = b:Layout(k)
        b:ClearAllPoints()
        b:SetPoint("TOPLEFT", ct, "TOPLEFT", fx * k, -(fmtTop + 2) * k)
        fx = fx + w + 2
    end

    -- input + send
    local inp = self.input
    inp:ClearAllPoints()
    inp:SetPoint("TOPLEFT", ct, "TOPLEFT", left * k, -inTop * k)
    inp:SetSize((right - left) * k, (IN_H - 2) * k)
    inp:Layout(k, 4)
    inp.edit:ClearAllPoints()
    inp.edit:SetPoint("TOPLEFT", inp, "TOPLEFT", 4 * k, -4 * k)
    inp.edit:SetPoint("BOTTOMRIGHT", inp, "BOTTOMRIGHT", -70 * k, 4 * k)
    self.send:ClearAllPoints()
    self.send:SetPoint("TOPRIGHT", inp, "TOPRIGHT", -5 * k, -4 * k)
    self.search:ClearAllPoints()
    self.search:SetPoint("TOPRIGHT", self.send, "BOTTOMRIGHT", 0, -3 * k)

    -- display pictures (theirs at the top, yours next to the input box)
    local dx = right + (DPCOL - DP) / 2
    self.dpThem:Layout(k)
    self.dpThem:ClearAllPoints()
    self.dpThem:SetPoint("TOPLEFT", ct, "TOPLEFT", dx * k, -(MENU_H + TB_H + 6) * k)
    self.dpMe:Layout(k)
    self.dpMe:ClearAllPoints()
    self.dpMe:SetPoint("BOTTOMLEFT", ct, "TOPLEFT", dx * k, -(bottom - 14) * k)
    for _, d in ipairs({ self.dpThem, self.dpMe }) do
        d.arrow:SetSize(16 * k, 16 * k)
        d.arrow:ClearAllPoints()
        d.arrow:SetPoint("TOPRIGHT", d, "BOTTOMRIGHT", 0, 1 * k)
    end
    self.dpMe:SetShown(inTop - (MENU_H + TB_H + 6 + DP) > DP - 10)

    -- status bar
    Font(self.status, 11, false, k)
    self.status:ClearAllPoints()
    self.status:SetPoint("BOTTOMLEFT", ct, "BOTTOMLEFT", (left + 2) * k, 4 * k)
    self.status:SetPoint("RIGHT", ct, "RIGHT", -PAD * k, 0)

    self:UpdateHeader()
    self:UpdateStatus()
    -- re-flow the history only when its width changed (resizing taller keeps the layout)
    local width = s:ContentWidth()
    if not self.flowWidth or abs(width - self.flowWidth) > 0.5 or self.flowK ~= k then
        self:Render(wasBottom)
    else
        s:SetContentHeight(((self.contentY or 6) + 4) * k)
        if wasBottom then s:ScrollToBottom() end
    end
end

function Conv:UpdateHeader()
    if not self.win then return end
    self:Refresh()
    local contact = MSN:GetContact(self.key)
    pcall(self.win.SetTitle, self.win, (self.display or "?") .. " - Conversation")
    self.to.name:SetText(self.display or "?")
    self.to.addr:SetText("<" .. Address(self) .. ">")
    local st = contact and MSN.CSTATUS[contact.status] or MSN.CSTATUS.online
    MSN.SetIcon(self.to.icon, (contact and st.icon) or "st_online")
    MSN.SetDisplayPicture(self.dpThem.pic, contact or { classFile = self.classFile, kind = self.kind, bnID = self.bnID })
    MSN.SetDisplayPicture(self.dpMe.pic, "player")
end

function Conv:UpdateStatus()
    if not self.status then return end
    if self.typingUntil and GetTime() < self.typingUntil then
        self.status:SetText((self.display or "?") .. " is typing a message.")
        return
    end
    local contact = MSN:GetContact(self.key)
    if contact and not contact.online then
        self.status:SetText((self.display or "?") .. " appears to be offline. Messages you send may not be delivered.")
    elseif self.lastIn then
        self.status:SetText("Last message received at " .. MSN.Clock(self.lastIn) .. " on " .. date("%m/%d/%Y", self.lastIn) .. ".")
    else
        self.status:SetText("Never give out your password or credit card number in an instant message conversation.")
    end
end

---------------------------------------------------------------------------------------------------
-- history rendering
---------------------------------------------------------------------------------------------------
local LINE_GAP, ENTRY_GAP, INDENT = 1, 6, 12

function Conv:Row(i)
    local r = self.rows[i]
    if r then return r end
    local child = self.scroll.child
    r = {}
    r.head = child:CreateFontString(nil, "OVERLAY")
    Font(r.head, 11, false, self.k)
    r.head:SetJustifyH("LEFT")
    r.head:SetWordWrap(true)
    r.head:SetShadowOffset(0, 0)
    r.body = child:CreateFontString(nil, "OVERLAY")
    Font(r.body, 12, false, self.k)
    r.body:SetJustifyH("LEFT")
    r.body:SetWordWrap(true)
    r.body:SetShadowOffset(0, 0)
    if r.body.SetNonSpaceWrap then r.body:SetNonSpaceWrap(true) end
    r.line = child:CreateTexture(nil, "ARTWORK")
    r.line:SetColorTexture(Hex("c9d5ea"))
    self.rows[i] = r
    return r
end

local function Height(fs, fallback)
    local ok, h = pcall(fs.GetStringHeight, fs)
    if not ok or IsSecret(h) or type(h) ~= "number" then return fallback end
    return h
end

-- lays out entry i at y (XP px from the top of the history); returns the new y
function Conv:PlaceEntry(i, y, width)
    local e = self.entries[i]
    local r = self:Row(i)
    local k = self.k or 1
    local head, body = r.head, r.body
    Font(head, 11, false, k)
    Font(body, 12, false, k)
    head:ClearAllPoints()
    body:ClearAllPoints()
    r.line:Hide()
    head:Show()
    body:Show()
    local grey = e.old and 0.62 or nil
    local emo = floor(15 * k + 0.5)
    if e.t == "sep" then
        head:Hide()
        body:Hide()
        r.line:Show()
        r.line:ClearAllPoints()
        r.line:SetPoint("TOPLEFT", self.scroll.child, "TOPLEFT", 6 * k, -(y + 3) * k)
        r.line:SetSize((width - 12) * k, One(k))
        return y + 8
    end
    local headText, bodyText, bodyColor
    if e.t == "msg" then
        local who = e.me and MSN:PlayerName() or (e.name or self.display or "?")
        headText = who .. " says:"
        bodyText = e.text
        bodyColor = grey and { grey, grey, grey } or { 0, 0, 0 }
        head:SetTextColor(Hex("5f5f5f"))
    elseif e.t == "nudge" then
        headText = nil
        bodyText = e.me and "You have just sent a nudge." or ((self.display or "?") .. " has just sent you a nudge.")
        bodyColor = { Hex("5f5f5f") }
    elseif e.t == "err" then
        headText = "The following message could not be delivered to all recipients:"
        bodyText = e.text
        bodyColor = { Hex("7f7f7f") }
        head:SetTextColor(Hex("b40000"))
    else -- sys
        headText = nil
        bodyText = e.text
        bodyColor = { Hex("5f5f5f") }
    end
    if grey then head:SetTextColor(grey, grey, grey) end
    local x = 6
    if headText then
        head:SetPoint("TOPLEFT", self.scroll.child, "TOPLEFT", x * k, -y * k)
        head:SetWidth((width - x - 6) * k)
        head:SetText(headText)
        y = y + Height(head, 13 * k) / k + LINE_GAP
    else
        head:SetText("")
        head:Hide()
    end
    local bx = headText and (x + INDENT) or x
    body:SetPoint("TOPLEFT", self.scroll.child, "TOPLEFT", bx * k, -y * k)
    body:SetWidth((width - bx - 6) * k)
    body:SetTextColor(bodyColor[1], bodyColor[2], bodyColor[3], 1)
    if e.secret then
        body:SetText(e.text)                  -- secret: set whole, never touched
        y = y + Height(body, 15 * k) / k
    else
        local t = bodyText or ""
        if e.t == "msg" or e.t == "err" then t = Decorate(t, emo) end
        body:SetText(t)
        y = y + Height(body, 15 * k) / k
    end
    return y + ENTRY_GAP
end

function Conv:Render(stick)
    if not self.win or not self.scroll then return end
    self.dirtyAll = false
    local s = self.scroll
    local width = s:ContentWidth() / (self.k or 1)
    if width <= 20 then width = 300 end
    local y = 6
    for i = 1, #self.entries do y = self:PlaceEntry(i, y, width) end
    for i = #self.entries + 1, #self.rows do
        local r = self.rows[i]
        r.head:Hide(); r.body:Hide(); r.line:Hide()
    end
    self.contentY = y
    self.rendered = #self.entries
    self.flowWidth, self.flowK = s:ContentWidth(), self.k
    s:SetContentHeight((y + 4) * (self.k or 1))
    -- the content width changes when the scrollbar appears: lay out once more
    local w2 = s:ContentWidth() / (self.k or 1)
    if abs(w2 - width) > 0.5 and w2 > 20 then
        y = 6
        for i = 1, #self.entries do y = self:PlaceEntry(i, y, w2) end
        self.contentY = y
        s:SetContentHeight((y + 4) * (self.k or 1))
    end
    if stick ~= false then s:ScrollToBottom() end
end

function Conv:RenderNew()
    if not self.win or not self.scroll then return end
    local s = self.scroll
    local atBottom = s:AtBottom()
    local width = s:ContentWidth() / (self.k or 1)
    local hadBar = s.needBar
    local y = self.contentY or 6
    for i = (self.rendered or 0) + 1, #self.entries do y = self:PlaceEntry(i, y, width) end
    self.contentY = y
    self.rendered = #self.entries
    s:SetContentHeight((y + 4) * (self.k or 1))
    if s.needBar ~= hadBar then return self:Render(true) end
    if atBottom or true then s:ScrollToBottom() end
end

---------------------------------------------------------------------------------------------------
-- actions
---------------------------------------------------------------------------------------------------
function Conv:Sys(text) self:Add({ t = "sys", text = text }) end

function Conv:InsertText(t)
    if not self.input then return end
    local e = self.input.edit
    e:SetFocus()
    if e.Insert then e:Insert(t) else e:SetText((e:GetText() or "") .. t) end
end

function Conv:EmoticonPicker(anchor)
    local cells = {}
    for _, idx in ipairs(PICKER) do
        local code = PICKER_CODE[idx]
        local x, y = (idx % 12) * 21, floor(idx / 12) * 21
        cells[#cells + 1] = { icon = { MEDIA .. "msn_emo", x / 256, (x + 19) / 256, y / 256, (y + 19) / 256 },
            tip = code:gsub("|", "||"), func = function() self:InsertText(code) end }
    end
    MSN.ShowGrid(cells, anchor or (self.fmt and self.fmt[2]), 10, 24, 19)
end

function Conv:FontMenu(anchor)
    MSN.ShowMenu({
        { text = "Tahoma, 10 pt", checked = true, radio = true },
        { text = "Font settings are fixed in this version.", disabled = true },
    }, anchor)
end

function Conv:Invite()
    local contact = MSN:GetContact(self.key)
    if contact then
        if MSN:InviteContact(contact) then
            self:Sys("You have invited " .. (self.display or "?") .. " to your group.")
        end
        return
    end
    if self.kind == "wow" and self.target then
        local ok = false
        if C_PartyInfo and C_PartyInfo.InviteUnit then ok = pcall(C_PartyInfo.InviteUnit, self.target) end
        if not ok and InviteUnit then ok = pcall(InviteUnit, self.target) end
        if ok then self:Sys("You have invited " .. (self.display or "?") .. " to your group.") end
    end
end

local FEATURE = { t_files = "Send Files", t_webcam = "Webcam", t_audio = "Audio", t_activities = "Activities", t_games = "Games" }

function Conv:Tool(id)
    if id == "t_invite" then return self:Invite() end
    if id == "t_block" then
        if self.kind ~= "wow" or not self.target then
            MSN:Alert("Block", "Battle.net friends cannot be blocked from here.", "info")
            return
        end
        local name = self.target
        local blockedNow = MSN:IsBlocked(name)
        if blockedNow then
            MSN:BlockName(name, false)
            self:Sys((self.display or name) .. " has been unblocked.")
        else
            MSN:Confirm("Block", "Block " .. (self.display or name) .. "? Blocked contacts cannot whisper you.\n(This adds them to the game's ignore list.)", function()
                MSN:BlockName(name, true)
                self:Sys((self.display or name) .. " has been blocked.")
            end, "question")
        end
        return
    end
    if id == "t_files" then
        self:Sys("You have asked to send a file to " .. (self.display or "?") .. ". To give items, open a trade window or use the in-game mail.")
        return
    end
    local name = FEATURE[id] or "This feature"
    self:Sys("You have asked to start " .. name .. ". The invitation could not be sent: "
        .. (self.display or "?") .. " is using World of Warcraft.")
end

function Conv:Clear()
    wipe(self.entries)
    self.rendered = 0
    self.contentY = 6
    self:Render()
end

local typingSent = {}
function Conv:Typing()
    if self.kind ~= "wow" or not self.target then return end
    -- only to someone who is certainly online (an addon whisper to an offline name prints
    -- "No player named ..." in the chat): an online friend, or someone who wrote in the last 10 min
    local contact = MSN:GetContact(self.key)
    local online = (contact and contact.online) or (self.lastIn and time() - self.lastIn < 600)
    if not online then return end
    local now = GetTime()
    if (typingSent[self.key] or 0) > now then return end
    typingSent[self.key] = now + 4
    local ci = C_ChatInfo
    if ci and ci.SendAddonMessage then pcall(ci.SendAddonMessage, ADDON_PREFIX, "T", "WHISPER", self.target) end
end

local function CleanOutgoing(text)
    text = (text or ""):gsub("[\r\n]", " ")
    text = Trim(text)
    if not text:find("|H", 1, true) then text = text:gsub("|", "") end   -- no stray escape codes
    if #text > 255 then text = text:sub(1, 255) end
    return text
end

function Conv:SendFromInput()
    if not self.input then return end
    local e = self.input.edit
    local raw = e:GetText() or ""
    e:SetText("")
    local text = CleanOutgoing(raw)
    if text == "" then return end
    self:SendText(text)
end

function Conv:SendText(text)
    local ok
    if self.kind == "bn" then
        ok = self.bnID and BNSendWhisper and pcall(BNSendWhisper, self.bnID, text) or false
    else
        ok = self.target and SendWhisper(text, self.target) or false
    end
    self.lastSent = { text = text, time = GetTime() }
    if not ok then self:Add({ t = "err", text = text }) end
end

function Conv:Shake()
    local f = self.win and self.win.frame
    if not f then return end
    local now = GetTime()
    if self.shakeUntil and now < self.shakeUntil then return end
    self.shakeUntil = now + 0.9
    if not self.shaker then
        local ok, ag = pcall(f.CreateAnimationGroup, f)
        if not ok or not ag then return end
        self.shaker = ag
        local k = self.k or 1
        local seq = { { 8, 3 }, { -14, -5 }, { 12, 6 }, { -10, -6 }, { 8, 4 }, { -6, -3 }, { 4, 2 }, { -2, -1 } }
        for i, d in ipairs(seq) do
            local a = ag:CreateAnimation("Translation")
            a:SetOffset(d[1] * k, d[2] * k)
            a:SetDuration(0.05)
            a:SetOrder(i)
        end
    end
    pcall(self.shaker.Stop, self.shaker)
    pcall(self.shaker.Play, self.shaker)
end

---------------------------------------------------------------------------------------------------
-- open / close / focus
---------------------------------------------------------------------------------------------------
-- mode: "focus" (user asked: open, raise, keyboard to the input), "auto" (incoming: open without
-- taking the keyboard; minimized in combat or while typing elsewhere), "quiet" (create only)
function Conv:Open(mode)
    if not Ready() then return end
    local win = self:Build()
    if not win then return end
    self.autoOpening = (mode ~= "focus")
    local ok, err = pcall(function()
        if mode == "focus" then
            win:Open()
            if win:IsMinimized() then win:Restore() end
            win:Focus()
        elseif mode == "auto" then
            if not win:IsOpen() then
                local busy = InCombat() or KeyboardBusy()
                if busy then
                    -- open straight into the taskbar, like MSN when another program had the focus
                    local prev = ns.WM.GetFocus and ns.WM:GetFocus()
                    win:Open()
                    win:Minimize()
                    if prev and prev ~= win and prev.Focus and prev:IsOpen() and not prev:IsMinimized() then prev:Focus() end
                else
                    local prev = ns.WM.GetFocus and ns.WM:GetFocus()
                    win:Open()
                    -- give focus back so keys keep going to the game / the window you were in
                    if prev and prev ~= win and prev.Focus and prev:IsOpen() and not prev:IsMinimized() then
                        prev:Focus()
                    elseif win:IsFocused() and win.Blur then
                        win:Blur()
                    end
                end
            end
        end
    end)
    self.autoOpening = false
    if not ok then Report(err) end
    if mode == "focus" and self.input then self.input.edit:SetFocus() end
end

function Conv:OnShow()
    self:UpdateHeader()
    self:Layout()
end

function Conv:OnFocus()
    if self.autoOpening then return end
    if self.win then self.win:Flash(false) end
    if self.input and not (GetCurrentKeyBoardFocus and GetCurrentKeyBoardFocus()) then
        self.input.edit:SetFocus()
    end
end

function Conv:OnClose()
    if self.input then self.input.edit:ClearFocus() end
    MSN.HideMenu()
end

function Conv:Close()
    if self.win then pcall(self.win.Close, self.win) end
end

function Conv:IsOpen()
    local w = self.win
    if not w then return false end
    local ok, v = pcall(w.IsOpen, w)
    return ok and v or false
end

function Conv:IsVisibleOpen()
    local w = self.win
    if not w then return false end
    local ok, open, mini = pcall(function() return w:IsOpen(), w:IsMinimized() end)
    return ok and open and not mini or false
end

function Conv:Attended()
    return self.input and self.input.edit:HasFocus() or false
end

---------------------------------------------------------------------------------------------------
-- public API (MSN.lua, other modules)
---------------------------------------------------------------------------------------------------
function Chat:Open(key, focus)
    if not key then return end
    local c = self:Get(key, true)
    c:Refresh()
    c:Open(focus and "focus" or "auto")
    return c
end

function Chat:OpenName(name, focus)
    local key = MSN.WowKey(name)
    if not key then return end
    local c = self:Get(key, true, "wow")
    c.target = c.target or name
    c:Refresh(name)
    c:Open(focus and "focus" or "auto")
    return c
end

function Chat:Nudge(key)
    local c = self:Get(key, true)
    if not c then return end
    local now = GetTime()
    if c.lastNudge and now - c.lastNudge < 3 then
        c:Sys("You may not send a nudge so soon after another.")
        return
    end
    c.lastNudge = now
    c.pendingNudge = now
    local ok
    if c.kind == "bn" then
        ok = c.bnID and BNSendWhisper and pcall(BNSendWhisper, c.bnID, NUDGE_TEXT) or false
    else
        ok = c.target and SendWhisper(NUDGE_TEXT, c.target) or false
    end
    if not ok then
        c:Add({ t = "err", text = NUDGE_TEXT })
        return
    end
    c:Shake()
    MSN:PlaySound("msn_nudge")
end

function Chat:ClearAll()
    for _, c in pairs(convs) do c:Clear() end
end

function Chat:OnContactsChanged()
    for _, c in pairs(convs) do
        if c.win then
            c:Refresh()
            pcall(c.UpdateHeader, c)
            pcall(c.UpdateStatus, c)
        end
    end
end

function Chat:OnSignOut()
    for _, c in pairs(convs) do
        if c:IsOpen() then c:Sys("You have signed out. You can no longer send or receive messages in this conversation.") end
    end
end

---------------------------------------------------------------------------------------------------
-- incoming events
---------------------------------------------------------------------------------------------------
local function MsnSoundPlay()
    if ns.MsnSound and ns.MsnSound.Play then ns.MsnSound:Play() end
end

-- returns key, kind, display sender (plain), or nil when it cannot be attributed
local function KeyFor(event, sender, bnID)
    if event == "CHAT_MSG_BN_WHISPER" or event == "CHAT_MSG_BN_WHISPER_INFORM" then
        bnID = Num(bnID)
        if not bnID or bnID <= 0 then return nil end
        return "b:" .. bnID, "bn"
    end
    sender = Str(sender)
    if not sender or sender == "" then return nil end
    local key = MSN.WowKey(sender)
    if not key then return nil end
    return key, "wow", sender
end

-- the one place that decides whether a chat line moves to MSN (used by the filter and the handler)
local function Claims(event, text, sender, flag, bnID)
    if not Active() then return false end
    if IsSecret(text) or IsSecret(sender) then return false end
    if type(text) ~= "string" then return false end
    if IsSecret(flag) then return false end
    if flag == "GM" or flag == "DEV" then return false end
    local key = KeyFor(event, sender, bnID)
    if not key then return false end
    if event == "CHAT_MSG_AFK" or event == "CHAT_MSG_DND" then
        local c = convs[key]
        return c ~= nil and c:IsOpen()
    end
    return true
end

local FILTER_EVENTS = { "CHAT_MSG_WHISPER", "CHAT_MSG_WHISPER_INFORM", "CHAT_MSG_BN_WHISPER",
                        "CHAT_MSG_BN_WHISPER_INFORM", "CHAT_MSG_AFK", "CHAT_MSG_DND" }

local function Filter(_, event, ...)
    local ok, res = pcall(function(...)
        local text, sender = ...
        local flag = select(6, ...)
        local bnID = select(13, ...)
        return Claims(event, text, sender, flag, bnID)
    end, ...)
    if ok and res then return true end
    return false
end

local afkNoticeAt = {}

local function OnWhisper(event, ...)
    local text, sender = ...
    local flag = select(6, ...)
    local guid = select(12, ...)
    local bnID = select(13, ...)
    local incoming = (event == "CHAT_MSG_WHISPER" or event == "CHAT_MSG_BN_WHISPER")
    local secretText = IsSecret(text)
    local key, kind, plainSender = nil, nil, nil
    if not IsSecret(sender) then key, kind, plainSender = KeyFor(event, sender, bnID) end
    local claimed = Claims(event, text, sender, flag, bnID)

    if not key then
        -- cannot attribute (secret sender): the chat frame shows it; keep MSN's sound
        if incoming then MsnSoundPlay() end
        return
    end

    local c = convs[key]
    local existsOpen = c and c:IsOpen()
    if not claimed and not existsOpen then
        if incoming then MsnSoundPlay() end
        return
    end
    c = c or Chat:Get(key, true, kind)
    c:Refresh(plainSender or (kind == "bn" and Str(sender)) or nil, (not IsSecret(guid)) and Str(guid) or nil)

    if event == "CHAT_MSG_AFK" or event == "CHAT_MSG_DND" then
        local now = GetTime()
        if (afkNoticeAt[key] or 0) > now then return end
        afkNoticeAt[key] = now + 60
        local what = (event == "CHAT_MSG_AFK") and "Away" or "Busy"
        c:Add({ t = "sys", text = (c.display or "?") .. " may not reply because his or her status is set to " .. what .. "." })
        local auto = (not secretText) and Str(text)
        if auto and auto ~= "" and auto ~= _G.DEFAULT_AFK_MESSAGE and auto ~= _G.DEFAULT_DND_MESSAGE then
            c:Add({ t = "sys", text = (c.display or "?") .. "'s automatic reply: \"" .. auto .. "\"" })
        end
        return
    end

    local isNudge = (not secretText) and type(text) == "string" and NUDGE_IN[Trim(text):lower()]
    local entry
    if isNudge then
        entry = { t = "nudge", me = not incoming }
    elseif secretText then
        entry = { t = "msg", me = not incoming, text = text, secret = true }
    else
        entry = { t = "msg", me = not incoming, text = text }
    end
    if incoming and not secretText and kind == "wow" then entry.name = c.display end
    c.typingUntil = nil

    -- outgoing echo: our own message (or nudge) lands in the window; it opens if it was closed
    if not incoming then
        if isNudge and c.pendingNudge and GetTime() - c.pendingNudge < 5 then
            c.pendingNudge = nil
        end
        c:Add(entry)
        if claimed and not c:IsOpen() then c:Open("auto") end
        return
    end

    -- incoming
    local wasOpen = c:IsOpen()
    if claimed and not wasOpen then c:Open("auto") end
    c:Add(entry)
    local attended = c:Attended()
    if isNudge then
        c:Shake()
        MSN:PlaySound("msn_nudge")
    elseif not attended then
        MsnSoundPlay()
    end
    if c.win and not attended then pcall(c.win.Flash, c.win, true) end
    if not c:IsVisibleOpen() and claimed then
        local preview
        if isNudge then
            preview = "has just sent you a nudge."
        elseif secretText then
            preview = "sent you a message."
        else
            preview = (Str(text) or ""):gsub("|c%x%x%x%x%x%x%x%x", ""):gsub("|r", ""):gsub("|H.-|h(.-)|h", "%1"):gsub("|T.-|t", "")
            if #preview > 70 then preview = preview:sub(1, 67) .. "..." end
            preview = "says: " .. preview
        end
        MSN:Toast({ icon = c.contact or { classFile = c.classFile, kind = c.kind, bnID = c.bnID },
                    title = "MSN Messenger", text = c.display or "?", text2 = preview,
                    onClick = function() c:Open("focus") end })
    end
    if FlashClientIcon then pcall(FlashClientIcon) end
end

local function OnSystem(text)
    if IsSecret(text) or type(text) ~= "string" then return end
    local fmt = Str(_G.ERR_CHAT_PLAYER_NOT_FOUND_S)
    if not fmt then return end
    local pat = "^" .. fmt:gsub("([%(%)%.%%%+%-%*%?%[%]%^%$])", "%%%1"):gsub("%%%%s", "(.+)") .. "$"
    local name = text:match(pat)
    if not name then return end
    local key = MSN.WowKey(name)
    local c = key and convs[key]
    if c and c.lastSent and GetTime() - c.lastSent.time < 5 then
        c:Add({ t = "err", text = c.lastSent.text })
        c.lastSent = nil
    end
end

local function OnAddonMessage(prefix, msg, channel, sender)
    if IsSecret(prefix) or prefix ~= ADDON_PREFIX or IsSecret(msg) or IsSecret(sender) then return end
    if msg ~= "T" then return end
    local key = MSN.WowKey(Str(sender))
    local c = key and convs[key]
    if not c or not c:IsOpen() then return end
    c.typingUntil = GetTime() + 6
    c:UpdateStatus()
    C_Timer.After(6.1, function() if c.typingUntil and GetTime() >= c.typingUntil then c.typingUntil = nil; c:UpdateStatus() end end)
end

local ev = CreateFrame("Frame")
for _, e in ipairs(FILTER_EVENTS) do pcall(ev.RegisterEvent, ev, e) end
for _, e in ipairs({ "CHAT_MSG_SYSTEM", "CHAT_MSG_ADDON", "BN_CHAT_WHISPER_UNDELIVERABLE", "PLAYER_LOGIN" }) do
    pcall(ev.RegisterEvent, ev, e)
end
ev:SetScript("OnEvent", function(_, event, ...)
    if event == "CHAT_MSG_SYSTEM" then
        SafeRun(OnSystem, ...)
    elseif event == "CHAT_MSG_ADDON" then
        SafeRun(OnAddonMessage, ...)
    elseif event == "BN_CHAT_WHISPER_UNDELIVERABLE" then
        local id = Num((...))
        local c = id and convs["b:" .. id]
        if c and c.lastSent then
            c:Add({ t = "err", text = c.lastSent.text })
            c.lastSent = nil
        end
    elseif event == "PLAYER_LOGIN" then
        if C_ChatInfo and C_ChatInfo.RegisterAddonMessagePrefix then pcall(C_ChatInfo.RegisterAddonMessagePrefix, ADDON_PREFIX) end
    else
        local args = { ... }
        local n = select("#", ...)
        local ok, err = pcall(OnWhisper, event, ...)
        if not ok then
            Report(err)
            -- never lose a message we hid from the chat frame
            local text = args[1]
            if not IsSecret(text) and type(text) == "string" and DEFAULT_CHAT_FRAME then
                local who = Str(args[2]) or "?"
                pcall(DEFAULT_CHAT_FRAME.AddMessage, DEFAULT_CHAT_FRAME, "[MSN] " .. who .. ": " .. text, 1, 0.5, 1)
            end
        end
    end
end)

-- chat filters (12.x moved them into ChatFrameUtil; the old global is the fallback)
local function AddFilters()
    local add = (ChatFrameUtil and ChatFrameUtil.AddMessageEventFilter) or ChatFrame_AddMessageEventFilter
    if type(add) ~= "function" then return false end
    for _, e in ipairs(FILTER_EVENTS) do pcall(add, e, Filter) end
    return true
end
if C_ChatInfo and C_ChatInfo.RegisterAddonMessagePrefix then pcall(C_ChatInfo.RegisterAddonMessagePrefix, ADDON_PREFIX) end
Chat.filtersOn = AddFilters()
Chat.ready = true

ns.RegisterCallback("LAYOUT", function()
    for _, c in pairs(convs) do
        if c.win then SafeRun(c.Layout, c) end
    end
end)
