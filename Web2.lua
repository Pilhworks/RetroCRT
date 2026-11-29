--[[ RetroCRT - Web2.lua
     The sites of the fake 2004-2006 web (Web.lua engine, shown by IE.lua). Personal: every page is
     built at navigation time from the live game (name, level, class, race, guild, zone, gold, friends,
     guild roster, equipped items - all read under pcall, secret values ignored).

       www.msn.com            MSN.com 2004 home page = the newsletter ("Local Hero <Name> Reaches Level N")
       www.myspace.com        your MySpace (2005): extended network, Online Now!, glitter, Top 8 (Tom first),
                              friends comments (+ your own, saved), the profile song (game music, PlayMusic)
       www.google.com         Google 2004 + working search over this web, I'm Feeling Lucky
       www.thottbot.com       the WoW database: items (your gear, GetItemInfo), quests, "omg drops in DM lol"
       www.hotmail.com        MSN Hotmail inbox: Tom, Blizzard billing, FW: FW: chain letters, Mom...
       www.ebay.com           eBay 2004: WoW gold, your own gear "L@@K RARE!!! NR"
       forums.worldofwarcraft.com   2005 official forums (rogues OP, where is the Darkmoon Faire)
       www.geocities.com/...  your guild's homepage: under construction, hit counter, guestbook
       a 1,000,000th-visitor pop-up (once per session, behind the XP SP2 pop-up blocker)
     Persisted in RetroCRTDB.web: hit counters, comments, guestbook entries, visited links. ]]

local ADDON, ns = ...

local Web = ns.Web or {}
ns.Web = Web
local Try, Esc, Comma, UrlEncode = Web.Try, Web.Esc, Web.Comma, Web.UrlEncode

local floor, max, min, random = math.floor, math.max, math.min, math.random
local type, pairs, ipairs, tostring, tonumber, pcall = type, pairs, ipairs, tostring, tonumber, pcall
local tinsert, concat = table.insert, table.concat

---------------------------------------------------------------------------------------------------
-- live game data
---------------------------------------------------------------------------------------------------
local function strip(n)
    if type(n) ~= "string" then return nil end
    return (n:gsub("%-.*$", ""))
end

local function seeded(s)
    local h = 7
    s = tostring(s or "")
    for i = 1, #s do h = (h * 31 + s:byte(i)) % 2147483647 end
    return h
end

-- deterministic pick from a list for a seed string (same visitor -> same "random" text)
local function Pick(list, seed, salt)
    return list[(seeded(tostring(seed) .. (salt or "")) % #list) + 1]
end

local function ItemInfo(x)
    if C_Item and C_Item.GetItemInfo then
        local r = { Try(C_Item.GetItemInfo, x) }
        if r[1] then return unpack(r, 1, 10) end
    end
    if GetItemInfo then return Try(GetItemInfo, x) end
end

-- game text -> plain page text (colour codes, textures, links removed)
local function Clean(s)
    s = tostring(s or "")
    s = s:gsub("|c%x%x%x%x%x%x%x%x", ""):gsub("|r", ""):gsub("|T.-|t", ""):gsub("|A.-|a", "")
    s = s:gsub("|H.-|h(.-)|h", "%1"):gsub("|n", " ")
    return s
end

local cache, cacheT = nil, -10
local askT = -100
local function Me()
    local now = GetTime and GetTime() or 0
    if cache and now - cacheT < 2 then return cache end
    -- ask the server for fresh friend / guild lists now and then (both are plain requests)
    if now - askT > 60 then
        askT = now
        if C_GuildInfo and C_GuildInfo.GuildRoster then pcall(C_GuildInfo.GuildRoster) elseif GuildRoster then pcall(GuildRoster) end
        if C_FriendList and C_FriendList.ShowFriends then pcall(C_FriendList.ShowFriends) end
    end
    local m = {}
    m.name = Try(UnitName, "player") or "Stranger"
    if type(m.name) ~= "string" or m.name == "" then m.name = "Stranger" end
    m.level = tonumber(Try(UnitLevel, "player")) or 1
    local cls, clsFile = Try(UnitClass, "player")
    m.class, m.classFile = cls or "Adventurer", clsFile or "WARRIOR"
    local race, raceFile = Try(UnitRace, "player")
    m.race, m.raceFile = race or "Human", raceFile or "Human"
    m.sex = tonumber(Try(UnitSex, "player")) or 2
    m.faction = Try(UnitFactionGroup, "player") or "Alliance"
    m.enemy = (m.faction == "Horde") and "Alliance" or "Horde"
    local g, rank = Try(GetGuildInfo, "player")
    m.guild, m.rank = g, rank
    m.zone = Try(GetZoneText) or "Elwynn Forest"
    if m.zone == "" then m.zone = "Elwynn Forest" end
    m.subzone = Try(GetSubZoneText) or ""
    m.realm = Try(GetRealmName) or "Azeroth"
    m.money = tonumber(Try(GetMoney)) or 0
    m.gold = floor(m.money / 10000)
    m.silver = floor(m.money / 100) % 100
    m.xp = tonumber(Try(UnitXP, "player")) or 0
    m.xpmax = tonumber(Try(UnitXPMax, "player")) or 1
    m.hp = tonumber(Try(UnitHealthMax, "player")) or 100
    m.he = (m.sex == 3) and "she" or "he"
    m.his = (m.sex == 3) and "her" or "his"
    m.Sex = (m.sex == 3) and "Female" or "Male"
    -- friends
    m.friends = {}
    local n = 0
    if C_FriendList and C_FriendList.GetNumFriends then n = tonumber(Try(C_FriendList.GetNumFriends)) or 0
    elseif GetNumFriends then n = tonumber(Try(GetNumFriends)) or 0 end
    for i = 1, min(n, 50) do
        local f
        if C_FriendList and C_FriendList.GetFriendInfoByIndex then
            local info = Try(C_FriendList.GetFriendInfoByIndex, i)
            if type(info) == "table" and info.name then
                f = { name = strip(info.name), level = info.level, class = info.className, area = info.area,
                      online = info.connected }
            end
        elseif GetFriendInfo then
            local name, level, class, area, connected = Try(GetFriendInfo, i)
            if name then f = { name = strip(name), level = level, class = class, area = area, online = connected } end
        end
        if f and type(f.name) == "string" and f.name ~= "" then m.friends[#m.friends + 1] = f end
    end
    -- guild roster
    m.guildies = {}
    if m.guild and GetNumGuildMembers then
        local total = tonumber(Try(GetNumGuildMembers)) or 0
        for i = 1, min(total, 200) do
            local name, rk, _, level, class, zone, _, _, online, _, classFile = Try(GetGuildRosterInfo, i)
            name = strip(name)
            if type(name) == "string" and name ~= "" and name ~= m.name then
                m.guildies[#m.guildies + 1] = { name = name, rank = rk, level = level, class = class, zone = zone,
                                                 online = online, classFile = classFile }
            end
        end
    end
    -- class file per localized class name (for icons)
    if LOCALIZED_CLASS_NAMES_MALE then
        local rev = {}
        for k, v in pairs(LOCALIZED_CLASS_NAMES_MALE) do rev[v] = k end
        if LOCALIZED_CLASS_NAMES_FEMALE then for k, v in pairs(LOCALIZED_CLASS_NAMES_FEMALE) do rev[v] = k end end
        for _, f in ipairs(m.friends) do f.classFile = f.classFile or rev[f.class or ""] end
    end
    -- equipped items
    m.items = {}
    for slot = 1, 19 do
        local link = Try(GetInventoryItemLink, "player", slot)
        if type(link) == "string" then
            local name, _, quality, ilvl, req, itype, isub, _, _, icon = ItemInfo(link)
            local id = tonumber(link:match("item:(%d+)"))
            if name then
                m.items[#m.items + 1] = { name = name, link = link, quality = quality or 1, ilvl = ilvl, req = req,
                                          type = itype, sub = isub, icon = icon, id = id, slot = slot }
            end
        end
    end
    m.slug = m.name:lower():gsub("[^%w]", "")
    if m.slug == "" then m.slug = "player" end
    m.guildSlug = m.guild and m.guild:lower():gsub("[^%w]", "") or nil
    m.played = Web._played
    cache, cacheT = m, now
    return m
end
Web.Me = Me

-- /played is never requested (it prints to chat); if the game reports it, we remember it
do
    local f = CreateFrame("Frame")
    f:RegisterEvent("TIME_PLAYED_MSG")
    f:SetScript("OnEvent", function(_, _, total)
        if type(total) == "number" and not (issecretvalue and issecretvalue(total)) then Web._played = total end
    end)
end

local MONTHS = { "January", "February", "March", "April", "May", "June", "July", "August", "September", "October",
                 "November", "December" }
local function Today(fmt)
    local d = date("*t")
    local wd = date("%A")
    if fmt == "short" then return ("%d/%d/2005"):format(d.month, d.day) end
    if fmt == "msn" then return ("%s, %s %d"):format(wd, MONTHS[d.month]:sub(1, 3), d.day) end
    return ("%s, %s %d, 2005"):format(wd, MONTHS[d.month], d.day)
end
local function Ago(days)
    local t = time() - days * 86400
    local d = date("*t", t)
    return ("%d/%d/2005"):format(d.month, d.day)
end

local QCOLOR = { [0] = "#9D9D9D", "#FFFFFF", "#1EFF00", "#0070DD", "#A335EE", "#FF8000", "#E6CC80", "#E6CC80" }
local function QColor(q)
    if ITEM_QUALITY_COLORS and ITEM_QUALITY_COLORS[q or 1] then
        local c = ITEM_QUALITY_COLORS[q or 1]
        if c.r then return { c.r, c.g, c.b } end
    end
    return QCOLOR[q or 1] or "#FFFFFF"
end
-- Thottbot's own (darker, readable on white) quality colours
local TB_Q = { [0] = "#808080", "#000000", "#00A000", "#0068FF", "#8000FF", "#FF8000", "#E6CC80" }

local function Money(c)
    c = c or 0
    local g, s, cu = floor(c / 10000), floor(c / 100) % 100, c % 100
    if g > 0 then return Comma(g) .. "g " .. s .. "s" end
    if s > 0 then return s .. "s " .. cu .. "c" end
    return cu .. "c"
end

---------------------------------------------------------------------------------------------------
-- tiny node helpers
---------------------------------------------------------------------------------------------------
local function P(o) o.t = "p"; return o end
local function A(text, href, o)
    local s = { text, href = href }
    if o then for k, v in pairs(o) do s[k] = v end end
    return s
end
local function Bd(text, o)
    local s = { text, bold = true }
    if o then for k, v in pairs(o) do s[k] = v end end
    return s
end
local function Box(o) o.t = "box"; return o end
local function Row(o) o.t = "row"; return o end
local function Flow(o) o.t = "flow"; return o end
local function Img(o) o.t = "img"; return o end
local function Sp(h) return { t = "space", h = h or 8 } end

-- query words in bold (Google)
local function Boldify(text, words, o)
    local out = {}
    local pos = 1
    local lower = text:lower()
    while pos <= #text do
        local best, bestE
        for _, w in ipairs(words or {}) do
            local s, e = lower:find(w, pos, true)
            if s and (not best or s < best) then best, bestE = s, e end
        end
        if not best then
            out[#out + 1] = setmetatable({ text:sub(pos) }, nil)
            break
        end
        if best > pos then out[#out + 1] = { text:sub(pos, best - 1) } end
        out[#out + 1] = { text:sub(best, bestE), bold = true }
        pos = bestE + 1
    end
    if o then for _, s in ipairs(out) do for k, v in pairs(o) do if s[k] == nil then s[k] = v end end end end
    return out
end

-- comments / guestbook persistence
local function Comments(key)
    local d = Web:Data("c_" .. key)
    return d
end
local function AddComment(key, author, text)
    text = tostring(text or ""):gsub("|", "/"):gsub("^%s+", ""):gsub("%s+$", "")
    if text == "" then return false end
    local d = Comments(key)
    tinsert(d, 1, { a = author, t = text:sub(1, 500), d = Today("short"), tm = date("%I:%M %p") })
    while #d > 40 do table.remove(d) end
    return true
end

---------------------------------------------------------------------------------------------------
-- www.msn.com - the newsletter
---------------------------------------------------------------------------------------------------
local WEATHER = {
    ["Dun Morogh"] = { "Snow showers", 24, 18 }, ["Ironforge"] = { "Warm (forge heat)", 88, 81 },
    ["Tanaris"] = { "Sunny, sandstorms", 109, 84 }, ["Stranglethorn Vale"] = { "Humid, chance of raptors", 91, 78 },
    ["Durotar"] = { "Hot and dusty", 101, 76 }, ["Orgrimmar"] = { "Hot, smoky", 98, 77 },
    ["Winterspring"] = { "Blizzard warning", 12, -4 }, ["Elwynn Forest"] = { "Partly cloudy", 72, 55 },
    ["Stormwind City"] = { "Light rain", 64, 52 }, ["Duskwood"] = { "Foggy, worgen advisory", 48, 39 },
    ["Teldrassil"] = { "Clear, starry night", 66, 54 }, ["Darnassus"] = { "Clear", 67, 55 },
    ["Mulgore"] = { "Breezy, sunny", 75, 57 }, ["Thunder Bluff"] = { "Windy", 70, 54 },
    ["Tirisfal Glades"] = { "Overcast, plague mist", 51, 40 }, ["Undercity"] = { "Damp (underground)", 58, 58 },
    ["Westfall"] = { "Sunny, dry", 78, 58 }, ["The Barrens"] = { "Hot. Very hot.", 96, 71 },
    ["Silithus"] = { "Sandstorms, bugs", 104, 82 }, ["Burning Steppes"] = { "Ash fall", 121, 99 },
    ["Searing Gorge"] = { "Volcanic", 118, 97 }, ["Badlands"] = { "Sunny, dry", 99, 70 },
    ["Wetlands"] = { "Rain", 61, 53 }, ["Loch Modan"] = { "Mostly sunny", 69, 51 },
}

local HORO = {
    WARRIOR = "Your rage builds early today. Charge in, but remember: the healer is also a person.",
    PALADIN = "Someone will ask you for a buff. Give generously. Bubble-hearthing is still frowned upon.",
    HUNTER = "Your pet loves you, even if you forget to feed it. Do not roll Need on that cloth.",
    ROGUE = "Stay in the shadows this week. A duel outside Ironforge goes surprisingly well.",
    PRIEST = "You will be blamed for a wipe that was not your fault. Shadow form beckons.",
    SHAMAN = "Totems will be dropped and forgotten. Windfury procs in your future.",
    MAGE = "Strangers will whisper you for water. Portals pay for themselves.",
    WARLOCK = "Life Tap now, regret later. A summoning stone is in your near future.",
    DRUID = "You can be anything you want today. Your group wants you to be a healer.",
}
local SIGN = { WARRIOR = "Aries", PALADIN = "Leo", HUNTER = "Sagittarius", ROGUE = "Scorpio", PRIEST = "Virgo",
               SHAMAN = "Taurus", MAGE = "Aquarius", WARLOCK = "Capricorn", DRUID = "Pisces" }

local function MsnHeadlines(m)
    local L = {}
    local function add(t, href) L[#L + 1] = { t, href or "http://www.msn.com/news?h=" .. #L } end
    add(m.enemy .. " sightings reported near " .. m.zone)
    add("Gold prices soar: " .. m.name .. " holds " .. Comma(m.gold) .. "g", "http://www.ebay.com/")
    if m.guild then add("<" .. m.guild .. "> recruiting: 'all classes, must have Ventrilo'", "http://www.geocities.com/" .. m.guildSlug .. "/")
    else add("Survey: 8 of 10 adventurers belong to a guild. Do you?") end
    if m.played and m.played > 3600 then
        local d, h = floor(m.played / 86400), floor(m.played / 3600) % 24
        add("Study: " .. m.name .. " has spent " .. (d > 0 and (d .. " days, ") or "") .. h .. " hours in Azeroth; experts 'not surprised'",
            "http://www.myspace.com/" .. m.slug)
    end
    add("'Leeroy Jenkins' clip sweeps the Web; Upper Blackrock Spire raid group not amused")
    add("Corrupted Blood plague reaches Ironforge; officials urge players to stay in town")
    add("Xbox 360 sells out within hours of launch")
    add("Firefox passes 100 million downloads")
    add("Gnomeregan still irradiated, gnomes 'cautiously optimistic'")
    add("Molten Core guild wipes for the 40th time: 'one more try'")
    return L
end

-- MSN Messenger buddies = your WoW friends (online first)
local function MsnBuddies(m)
    local b = Box { border = "#CADDF1", pad = 5, mb = 8,
        Row { Box { w = "*", P { Bd("Messenger", { color = "#004E82" }) } },
              Box { w = 24, Img { icon = "messenger", w = 20, h = 20, align = "right" } } } }
    local list = {}
    for _, f in ipairs(m.friends) do if f.online then list[#list + 1] = f end end
    for _, f in ipairs(m.friends) do if not f.online then list[#list + 1] = f end end
    local on = 0
    for _, f in ipairs(m.friends) do if f.online then on = on + 1 end end
    b[#b + 1] = P { on .. " of " .. #m.friends .. " contacts online", color = "#666666", size = 10, mb = 3 }
    for i, f in ipairs(list) do
        if i > 6 then break end
        b[#b + 1] = P { { f.online and "• " or "• ", color = f.online and "#22AA22" or "#AAAAAA", bold = true },
            A(f.name, "http://www.myspace.com/" .. f.name:lower():gsub("[^%w]", ""), { color = f.online and "#0033CC" or "#888888" }),
            { f.online and ("  (" .. (f.area or "Online") .. ")") or "  (Offline)", color = "#666666", size = 10 } }
    end
    if #m.friends == 0 then b[#b + 1] = P { "No contacts yet. ", A("Add a contact", "http://www.myspace.com/tom") } end
    b[#b + 1] = P { A("Go to Messenger", function() if ns.WM and ns.WM.Launch then pcall(ns.WM.Launch, ns.WM, "msnmsgr") end end), mt = 3 }
    return b
end

local function MsnPage(req)
    local m = Me()
    Web:Hit("msn")
    local w = WEATHER[m.zone] or { "Mostly cloudy", 70 - (seeded(m.zone) % 20), 50 - (seeded(m.zone) % 15) }
    local heads = MsnHeadlines(m)
    local cats = {
        { "Going Places", { "Air Tickets", "City Guides", "Hotel Deals", "Maps & Directions" } },
        { "Look it up", { "Encarta", "MSN Toolbar", "White Pages", "Yellow Pages" } },
        { "Shop", { "Auctions", "Dell Deals", "Flowers from $29.95", "Plasma TV $500 off" } },
        { "Living", { "Buy a House", "Diet & Fitness", "Find a Job", "Get a Date" } },
        { "News & Sports", { "Business", "MSN Video", "Sports Scores", "Weather" } },
        { "People", { "Family", "Groups", "Kids", "Latino" } },
        { "Technology", { "Cell Phones", "Downloads", "Go Mobile", "Online Security", "Tech & Gadgets" } },
        { "Fun", { "Chat", "Free Games", "Greeting Cards", "Horoscopes", "Photos" } },
    }
    local left = Box { w = 150, bg = "#EDF5FD", pad = 6, padT = 8, size = 11, face = "verdana" }
    for _, cat in ipairs(cats) do
        left[#left + 1] = P { Bd(cat[1], { color = "#004E82" }), mb = 2 }
        local list = { t = "list", bulletImg = "bullet", indent = 14, gap = 1, mb = 8 }
        for _, it in ipairs(cat[2]) do
            local href = "http://www.msn.com/" .. it:lower():gsub("[^%w]", "")
            if it == "Free Games" then href = "http://www.newgrounds.com/" end
            if it == "Auctions" then href = "http://www.ebay.com/" end
            if it == "Chat" then href = "http://www.myspace.com/" end
            list[#list + 1] = { A(it, href, { color = "#0266A8" }) }
        end
        left[#left + 1] = list
    end

    local pct = floor(100 * m.xp / max(1, m.xpmax))
    local center = Box { w = "*", pad = 8, size = 12, face = "verdana",
        Row { gap = 0,
            Box { w = "*", P { Bd("Today on MSN", { color = "#004E82", size = 15, face = "arial" }) } },
            Box { w = 120, P { Today("msn"), size = 10, color = "#666666", align = "right" } },
        },
        { t = "hr", color = "#CADDF1", h = 2, mt = 4, mb = 8 },
        Row { gap = 10,
            Box { w = 150, border = "#CADDF1", pad = 2,
                { t = "model", unit = "player", w = 144, h = 112, bg = "#33495E" },
            },
            Box { w = "*",
                P { A("Local Hero " .. m.name .. " Reaches Level " .. m.level, "http://www.myspace.com/" .. m.slug,
                      { bold = true, size = 15, face = "arial", color = "#0033CC" }), mb = 4 },
                P { m.race .. " " .. m.class:lower() .. " celebrates milestone in " .. m.zone .. "; friends say " .. m.he
                    .. " is 'only " .. (100 - pct) .. "% away' from the next one. 'I just want my mount,' " .. m.he .. " told reporters.",
                    size = 11, mb = 6 },
                { t = "list", bulletImg = "bullet", indent = 14, size = 11,
                  { A("Photos: " .. m.name .. "'s best moments", "http://www.myspace.com/" .. m.slug) },
                  { A("Thottbot: what " .. m.he .. "'s wearing", "http://www.thottbot.com/?s=" .. UrlEncode(m.name)) },
                  { A("Message boards: is " .. m.name .. " overrated?", "http://forums.worldofwarcraft.com/") } },
            },
        },
        Sp(10),
        Box { bg = { grad = { "#CADDF1", "#FFFFFF" } }, pad = 4, P { Bd("MSNBC News", { color = "#004E82", size = 12 }) } },
        Sp(4),
    }
    local hl = { t = "list", bulletImg = "bullet", indent = 14, gap = 3, size = 12 }
    for i, h in ipairs(heads) do
        hl[#hl + 1] = { A(h[1], h[2], { color = "#0033CC", bold = (i <= 3) }) }
    end
    center[#center + 1] = hl
    center[#center + 1] = Sp(8)
    center[#center + 1] = Row { gap = 8,
        Box { w = "50%", border = "#CADDF1", pad = 6, size = 11,
            P { Bd("Also on MSN", { color = "#004E82" }), mb = 4 },
            P { A("Is investing in Peacebloom worth the risk?", "http://www.msn.com/money") },
            P { A("4 signs your guild leader is high-maintenance", "http://forums.worldofwarcraft.com/") },
            P { A("How to hang photos (of your epics)", "http://www.myspace.com/" .. m.slug) },
            P { A("Future mounts: what's next after the epic kodo", "http://www.msn.com/autos") },
        },
        Box { w = "*", border = "#CADDF1", pad = 6, size = 11,
            P { Bd("Entertainment", { color = "#004E82" }), mb = 4 },
            P { A("Tauren Chieftains announce world tour", "http://www.myspace.com/taurenchieftains") },
            P { A("Snoop Dogg spotted in Booty Bay", "http://www.msn.com/ent") },
            P { A("Top 10 Hollywood gambling flicks", "http://www.msn.com/movies") },
            P { A("New DVDs this week", "http://www.msn.com/dvd") },
        },
    }

    local sign = SIGN[m.classFile] or "Gemini"
    local right = Box { w = 230, pad = 6, padT = 8, size = 11, face = "verdana",
        Box { border = "#CADDF1", pad = 5, mb = 8,
            Row { Box { w = "*", P { Bd("Hotmail", { color = "#004E82" }) } },
                  Box { w = 60, Img { icon = "mailnew", w = 16, h = 16, align = "right" } } },
            P { "You have ", A("3 new messages", "http://www.hotmail.com/", { bold = true }), mt = 4 },
            P { A("Messenger", "http://messenger.msn.com/"), " | ", A("My MSN", "http://my.msn.com/"), mt = 2 },
        },
        MsnBuddies(m),
        Box { border = "#CADDF1", pad = 5, mb = 8,
            P { Bd("Weather: " .. m.zone, { color = "#004E82" }), mb = 3 },
            P { Bd(w[2] .. "°F", { size = 20, face = "arial" }), "  ", w[1] },
            P { "Hi " .. w[2] .. "°   Lo " .. w[3] .. "°", color = "#666666", size = 10 },
        },
        Box { border = "#CADDF1", pad = 5, mb = 8,
            Row { Box { w = "*", P { Bd("Money", { color = "#004E82" }) } },
                  Box { w = 60, P { A("refresh", function(ctx) ctx.Reload(true) end, { size = 10 }), align = "right" } } },
            Row { mt = 3, Box { w = "*", P { "Dow" } }, Box { w = 70, P { "10,766.33", align = "right" } },
                  Box { w = 50, P { { "+44.66", color = "#008800" }, align = "right" } } },
            Row { Box { w = "*", P { "NASDAQ" } }, Box { w = 70, P { "2,232.71", align = "right" } },
                  Box { w = 50, P { { "+5.86", color = "#008800" }, align = "right" } } },
            Row { Box { w = "*", P { "Gold (" .. m.realm .. ")" } }, Box { w = 70, P { Comma(m.gold) .. "g", align = "right" } },
                  Box { w = 50, P { { "+3.1%", color = "#008800" }, align = "right" } } },
            P { "Quotes delayed at least 20 minutes", size = 9, color = "#666666", mt = 3 },
        },
        Box { border = "#CADDF1", pad = 5, mb = 8,
            P { Bd("Horoscopes", { color = "#004E82" }), mb = 3 },
            P { Bd(sign .. " (" .. m.class .. "): ") , HORO[m.classFile] or "The stars are unclear. Try again after the server restart." },
        },
        Box { border = "#CADDF1", pad = 5,
            P { Bd("Popular Searches", { color = "#004E82" }), mb = 3 },
            { t = "list", bullet = "1.", indent = 18,
              { A("leeroy jenkins", "http://www.google.com/search?q=leeroy+jenkins") },
              { A(m.name:lower(), "http://www.google.com/search?q=" .. UrlEncode(m.name)) },
              { A("thottbot", "http://www.thottbot.com/") },
              { A("myspace layouts", "http://www.google.com/search?q=myspace+layouts") },
              { A("ipod nano", "http://www.google.com/search?q=ipod+nano") } },
        },
    }

    return {
        title = "MSN.com", bg = "#FFFFFF", face = "verdana", size = 11, link = "#0033CC", linkU = "hover",
        width = 770, margin = 0,
        -- header
        Box { bg = "#004E82", pad = 0,
            Row { gap = 0,
                Box { w = 140, pad = 8, padT = 10, Img { img = "msn", href = "http://www.msn.com/" } },
                Box { w = "*", padT = 8, padR = 8, size = 10, color = "#FFFFFF",
                    P { A("MSN Home", "http://www.msn.com/", { color = "#FFFFFF" }), " | ",
                        A("My MSN", "http://my.msn.com/", { color = "#FFFFFF" }), " | ",
                        A("Hotmail", "http://www.hotmail.com/", { color = "#FFFFFF" }), " | ",
                        A("Shopping", "http://www.ebay.com/", { color = "#FFFFFF" }), " | ",
                        A("Money", "http://www.msn.com/money", { color = "#FFFFFF" }), " | ",
                        A("People & Chat", "http://www.myspace.com/", { color = "#FFFFFF" }), align = "right" },
                    P { "Welcome, " .. m.name .. "  ", A("Sign Out", "http://www.msn.com/", { color = "#FFFFFF", bold = true }),
                        align = "right", mt = 6 },
                },
            },
            Box { bg = "#89DB5B", border = "#A6DBFF", pad = 4,
                Flow { gap = 6,
                    P { Bd("Search", { color = "#00426E", size = 12 }), face = "arial" },
                    { t = "input", id = "q", w = 330, h = 22, onEnter = function(ctx, text)
                        ctx.Go("http://www.google.com/search?q=" .. UrlEncode(text)) end },
                    { t = "button", text = "Search", w = 60, onClick = function(ctx)
                        ctx.Go("http://www.google.com/search?q=" .. UrlEncode(ctx.Value("q"))) end },
                    P { A("Web", "http://www.google.com/", { color = "#00426E" }), "  ",
                        A("News", "http://www.msn.com/news", { color = "#00426E" }), "  ",
                        A("Shopping", "http://www.ebay.com/", { color = "#00426E" }), size = 11 },
                },
            },
        },
        Row { gap = 0, left, center, right },
        Box { bg = "#EDF5FD", pad = 8, mt = 6, size = 10, align = "center",
            P { A("MSN Worldwide", "http://www.msn.com/worldwide"), "  |  ", A("Make this your home page", function(ctx) Web:DB().home = "http://www.msn.com/" end),
                "  |  ", A("Switch to broadband version", "http://www.msn.com/"), align = "center", mb = 4 },
            P { "© 2005 Microsoft Corporation. All rights reserved.  ", A("Terms of Use", "http://www.msn.com/terms"), "  ",
                A("Advertise", "http://www.msn.com/ads"), "  ", A("TRUSTe Approved Privacy Statement", "http://www.msn.com/privacy"),
                "  ", A("Anti-Spam Policy", "http://www.msn.com/spam"), align = "center", color = "#444444" },
        },
    }
end

Web:Register({ "www.msn.com", "msn.com", "home.msn.com", "my.msn.com" }, MsnPage)

---------------------------------------------------------------------------------------------------
-- www.myspace.com
---------------------------------------------------------------------------------------------------
local FILLER = {
    { name = "xXLegolasXx", age = 16, loc = "Darnassus", mood = "bored" },
    { name = "Brittany <3", age = 19, loc = "Stormwind City", mood = "flirty" },
    { name = "~*KaTiE*~", age = 17, loc = "Goldshire", mood = "hyper" },
    { name = "Dave", age = 24, loc = "Ironforge", mood = "tired" },
    { name = "Tauren Chieftains", age = 30, loc = "Thunder Bluff", mood = "rockin", band = true },
    { name = "pwnzor_1337", age = 15, loc = "Orgrimmar", mood = "accomplished" },
    { name = "Jessica", age = 21, loc = "Booty Bay", mood = "chillin" },
    { name = "Mike (Lefty)", age = 27, loc = "Menethil Harbor", mood = "content" },
}

local COMMENT_TEXT = {
    "hey!!! thx 4 the add :) <3",
    "omg ur pic is sooo cute lol",
    "%s!!! we need 2 run deadmines again this weekend k? luv ya",
    "PC4PC? ;)",
    "u still owe me 50s for that wool lol",
    "gratz on lvl %d!!! ur gonna hit 60 b4 me i swear",
    "HAPPY BIRTHDAY!!!!!!!!!! (jk its not ur bday i just wanted 2 say hi)",
    "thanks for the add! ur page is so pretty how did u get the sparkles",
    "rawr. that is all.",
    "dude we totally ganked that guy in Southshore yesterday HAHA",
    "who is ur #1 in ur top 8??? i better be in it -_-",
    "luv the song on ur page!!! who is it???",
    "ok ok i'll come to the guild meeting. save me a spot at the bonfire",
    "brb mom needs the phone line",
}

local function ProfileFor(slug)
    local m = Me()
    slug = (slug or ""):lower()
    if slug == "" or slug == m.slug then
        return { isMe = true, name = m.name, sex = m.Sex, age = 18 + (m.level % 9), loc = m.zone, realm = m.realm,
                 mood = (m.level >= 60) and "accomplished" or "determined", model = true, theme = "glitter",
                 song = { id = 53223, artist = "Jason Hayes", title = "Legends of Azeroth" },
                 headline = "~*~ " .. (m.guild and ("<" .. m.guild .. "> 4 life") or "lvl " .. m.level .. " and counting") .. " ~*~" }
    end
    if slug == "tom" then
        return { tom = true, name = "Tom", sex = "Male", age = 29, loc = "Santa Monica, California", mood = "",
                 img = "tom", theme = "default", headline = "Tom says hi!",
                 song = { id = 53748, artist = "The Lion's Pride Inn", title = "Goldshire Nights" } }
    end
    if slug == "taurenchieftains" then
        return { name = "Tauren Chieftains", sex = "Band", age = 30, loc = "Thunder Bluff", mood = "rockin",
                 classIcon = "SHAMAN", theme = "emo", band = true, headline = "OMFG WORLD TOUR 2005",
                 song = { id = 53438, artist = "Tauren Chieftains", title = "Power of the Horde" } }
    end
    for _, f in ipairs(m.friends) do
        if f.name and f.name:lower():gsub("[^%w]", "") == slug then
            return { name = f.name, sex = "", age = 16 + seeded(f.name) % 14, loc = f.area or "Azeroth", mood = Pick({ "bored", "hyper", "chillin", "sleepy", "pumped" }, f.name),
                     classIcon = f.classFile, level = f.level, class = f.class, online = f.online,
                     theme = Pick({ "default", "emo", "pink" }, f.name),
                     song = { id = Pick({ 53737, 53738, 53739, 53744, 53750, 53756, 53762 }, f.name), artist = "Tavern Band", title = "Track " .. (seeded(f.name) % 9 + 1) } }
        end
    end
    for _, f in ipairs(m.guildies) do
        if f.name:lower():gsub("[^%w]", "") == slug then
            return { name = f.name, sex = "", age = 16 + seeded(f.name) % 14, loc = f.zone or "Azeroth", mood = Pick({ "bored", "hyper", "chillin", "sleepy", "pumped" }, f.name),
                     classIcon = f.classFile, level = f.level, class = f.class, online = f.online, rank = f.rank,
                     theme = Pick({ "default", "emo", "pink" }, f.name),
                     song = { id = Pick({ 53737, 53738, 53739, 53744, 53750, 53756, 53762 }, f.name), artist = "Tavern Band", title = "Track " .. (seeded(f.name) % 9 + 1) } }
        end
    end
    for _, f in ipairs(FILLER) do
        if f.name:lower():gsub("[^%w]", "") == slug then
            return { name = f.name, sex = "", age = f.age, loc = f.loc, mood = f.mood, img = "nopic", band = f.band,
                     theme = Pick({ "pink", "emo", "default" }, f.name),
                     song = { id = Pick({ 53737, 53738, 53739, 53744, 53750 }, f.name), artist = "Tavern Band", title = "Track 1" } }
        end
    end
    return nil
end

-- Top 8 = Tom, then WoW friends, guild mates, then MySpace randoms
local function FriendSpace(m)
    local list = { { name = "Tom", slug = "tom", img = "tom" } }
    local seen = { tom = true }
    local function add(e)
        local s = e.name:lower():gsub("[^%w]", "")
        if s ~= "" and not seen[s] then seen[s] = true; e.slug = s; list[#list + 1] = e end
    end
    for _, f in ipairs(m.friends) do add({ name = f.name, classIcon = f.classFile }) end
    for _, f in ipairs(m.guildies) do add({ name = f.name, classIcon = f.classFile }) end
    local total = #list
    for _, f in ipairs(FILLER) do if #list < 8 then add({ name = f.name, img = "nopic" }) end end
    return list, max(total, #list) + floor(seeded(m.name) % 40)
end

local THEMES = {
    glitter = { bgTex = "web_glitter1", bgTex2 = "web_glitter2", face = "comic", color = "#FFFFFF", link = "#FF99FF",
                vlink = "#FF66CC", head = "#FF66CC", headBg = "#330033", box = "#000000", boxA = 0.75, border = "#FF66CC",
                label = "#FF99CC", labelBg = "#220022", cellBg = "#110011", sparkles = 16, cl = "#550055", cr = "#1A001A" },
    emo = { bg = "#000000", face = "verdana", color = "#CCCCCC", link = "#FF0000", vlink = "#CC0000", head = "#FF0000",
            headBg = "#1A1A1A", box = "#111111", border = "#660000", label = "#FF3333", labelBg = "#220000",
            cellBg = "#0A0A0A", cl = "#330000", cr = "#111111" },
    pink = { bg = "#FFCCEE", face = "comic", color = "#660066", link = "#FF0099", vlink = "#CC0077", head = "#FFFFFF",
             headBg = "#FF66CC", box = "#FFFFFF", border = "#FF66CC", label = "#CC0066", labelBg = "#FFE0F4",
             cellBg = "#FFF4FB", sparkles = 8, cl = "#FF99CC", cr = "#FFE6F5" },
    default = { bg = "#FFFFFF", face = "verdana", color = "#000000", link = "#003399", vlink = "#003399", head = "#FF6600",
                headBg = "#FFFFFF", box = "#FFFFFF", border = "#6698CB", label = "#336699", labelBg = "#B1D0F0",
                cellBg = "#D5E8FB", cl = "#FF9933", cr = "#F9D6B5", contactHead = "#6698CB" },
}

local function MySpaceHeader(m)
    return Box { bg = "#6698CB", pad = 0,
        Row { gap = 0,
            Box { w = 160, bg = "#FFFFFF", pad = 4, Img { img = "myspacesmall", href = "http://www.myspace.com/" } },
            Box { w = "*", pad = 6, padT = 10, size = 10, face = "verdana", color = "#FFFFFF",
                Flow { gap = 4, align = "right",
                    P { "The Web  MySpace", size = 10, color = "#FFFFFF" },
                    { t = "input", id = "msq", w = 150, h = 20, size = 11, onEnter = function(ctx, text)
                        ctx.Go("http://www.google.com/search?q=" .. UrlEncode(text)) end },
                    { t = "button", text = "Search", w = 54, h = 20, size = 10, onClick = function(ctx)
                        ctx.Go("http://www.google.com/search?q=" .. UrlEncode(ctx.Value("msq"))) end },
                },
            },
        },
        Box { bg = "#336699", pad = 3,
            P { A("Home", "http://www.myspace.com/", { color = "#FFFFFF" }), " | ", A("Browse", "http://www.myspace.com/browse", { color = "#FFFFFF" }),
                " | ", A("Search", "http://www.google.com/", { color = "#FFFFFF" }), " | ", A("Invite", "http://www.myspace.com/invite", { color = "#FFFFFF" }),
                " | ", A("Mail", "http://www.hotmail.com/", { color = "#FFFFFF" }), " | ", A("Blog", "http://www.myspace.com/" .. m.slug, { color = "#FFFFFF" }),
                " | ", A("Favorites", "http://www.myspace.com/" .. m.slug, { color = "#FFFFFF" }), " | ", A("Forum", "http://forums.worldofwarcraft.com/", { color = "#FFFFFF" }),
                " | ", A("Groups", "http://www.myspace.com/groups", { color = "#FFFFFF" }), " | ", A("Music", "http://www.myspace.com/taurenchieftains", { color = "#FFFFFF" }),
                face = "verdana", size = 10, bold = true, align = "center", linkU = "hover" },
        },
    }
end

local function MusicPlayer(prof, th)
    local s = prof.song
    if not s then return Sp(0) end
    local state = Web._musicState
    return Box { bg = "#1F1F1F", border = "#555555", pad = 6, mb = 10, face = "verdana", size = 10, color = "#FFFFFF",
        Row { gap = 6,
            Box { w = 28, Img { icon = "messenger", w = 24, h = 24, desat = true } },
            Box { w = "*",
                P { Bd(s.artist, { color = "#FFFFFF" }), size = 11 },
                P { s.title, color = "#AAAAAA" },
            },
        },
        Flow { mt = 4, gap = 4,
            { t = "button", text = "Play", w = 44, h = 18, size = 10, onClick = function(ctx)
                if PlayMusic then pcall(PlayMusic, s.id) end
                Web._musicPage = ctx.url
            end },
            { t = "button", text = "Stop", w = 44, h = 18, size = 10, onClick = function()
                if StopMusic then pcall(StopMusic) end
                Web._musicPage = nil
            end },
            P { A("Add", "http://www.myspace.com/taurenchieftains", { color = "#99CCFF" }), size = 10 },
        },
    }
end

local function ProfilePage(req, slug)
    local m = Me()
    local prof = ProfileFor(slug)
    if not prof then
        return {
            title = "MySpace.com", bg = "#FFFFFF", face = "verdana", size = 11,
            MySpaceHeader(m), Sp(30),
            Box { w = 500, align = "center", border = "#6698CB", pad = 12,
                P { Bd("Invalid Friend ID.", { size = 13 }), mb = 6 },
                P { "This user has either cancelled their membership, or their account has been deleted." },
            },
        }
    end
    local th = THEMES[prof.theme] or THEMES.default
    local key = "ms_" .. (prof.isMe and m.slug or prof.name:lower():gsub("[^%w]", ""))
    local hits = Web:Hit(key, 1000 + seeded(key) % 9000)
    local friends, nFriends = FriendSpace(m)
    if not prof.isMe then
        friends = { { name = "Tom", slug = "tom", img = "tom" }, { name = m.name, slug = m.slug, model = true } }
        for _, f in ipairs(FILLER) do
            if #friends < 8 and f.name ~= prof.name then friends[#friends + 1] = { name = f.name, slug = f.name:lower():gsub("[^%w]", ""), img = "nopic" } end
        end
        nFriends = 2 + seeded(prof.name) % 300
        if prof.tom then nFriends = 45619883 end
    end
    local name = prof.name

    local function Head(text)
        return Box { bg = th.headBg, pad = 3, padL = 6, P { Bd(text, { color = th.head, size = 12 }) } }
    end
    local function Section(title, body, o)
        local b = Box { border = th.border, bg = th.box, bgA = th.boxA, mb = 10, Head(title) }
        local inner = Box { pad = 6 }
        for _, x in ipairs(body) do inner[#inner + 1] = x end
        b[#b + 1] = inner
        if o then for k, v in pairs(o) do b[k] = v end end
        return b
    end

    -- photo
    local photo
    if prof.isMe then
        photo = { t = "model", unit = "player", w = 130, h = 150, bg = "#202020", border = th.border }
    elseif prof.img then
        photo = Img { img = prof.img, w = 130, h = 130, border = th.border }
    else
        photo = Img { classIcon = prof.classIcon or "WARRIOR", w = 120, h = 120, border = th.border }
    end

    local lastLogin = prof.isMe and Today("short") or Ago(seeded(name) % 4)
    local leftCol = Box { w = 300,
        P { Bd(name, { size = 20, color = th.head }), mb = 6 },
        Row { gap = 8, mb = 6,
            Box { w = 136, photo },
            Box { w = "*", size = 11,
                P { "\"" .. (prof.headline or "") .. "\"", mb = 6, italic = true },
                P { prof.sex ~= "" and prof.sex or "", mb = 1 },
                P { prof.age .. " years old" },
                P { prof.loc },
                P { prof.realm or "Azeroth", mb = 8 },
                (prof.isMe or prof.online or prof.tom) and Img { img = "onlinenow", w = 80, h = 20 } or Sp(0),
                P { "Last Login: " .. lastLogin, size = 10, mt = 6 },
            },
        },
        P { Bd("Mood: "), prof.mood ~= "" and (prof.mood .. " :)") or "", size = 11, mb = 2 },
        P { Bd("View My: "), A("Pics", "http://www.myspace.com/" .. (prof.isMe and m.slug or slug)), " | ",
            A("Videos", "http://www.myspace.com/" .. (prof.isMe and m.slug or slug)), size = 11, mb = 10 },
        Section("Contacting " .. name, {
            Row { gap = 4,
                Box { w = "50%", P { A("Send Message", "http://www.hotmail.com/compose") }, P { A("Add to Friends", function(ctx) end) },
                      P { A("Instant Message", function() if ns.WM and ns.WM.Launch then pcall(ns.WM.Launch, ns.WM, "msn") end end) },
                      P { A("Add to Group", "http://www.myspace.com/groups") } },
                Box { w = "*", P { A("Forward to Friend", "http://www.hotmail.com/compose") }, P { A("Add to Favorites", function(ctx) end) },
                      P { A("Block User", function(ctx) end) }, P { A("Rank User", function(ctx) end) } },
            },
        }, { size = 11 }),
        Box { border = th.border, pad = 5, mb = 10, size = 10,
            P { Bd("MySpace URL:"), mb = 2 }, P { "http://www.myspace.com/" .. (prof.isMe and m.slug or slug) } },
        Section(name .. "'s Interests", {
            Row { gap = 2, mb = 2, Box { w = 80, bg = th.labelBg, pad = 3, P { Bd("General", { color = th.label }) } },
                  Box { w = "*", bg = th.cellBg, pad = 3, P { prof.isMe and ("raiding, " .. m.class:lower() .. " stuff, ganking lowbies, /dance on mailboxes, " .. (m.guild or "looking for a guild")) or "hanging out, music, staying up late" } } },
            Row { gap = 2, mb = 2, Box { w = 80, bg = th.labelBg, pad = 3, P { Bd("Music", { color = th.label }) } },
                  Box { w = "*", bg = th.cellBg, pad = 3, P { "Tauren Chieftains, Green Day, The Killers, Fall Out Boy, Gorillaz, Linkin Park, anything but country lol" } } },
            Row { gap = 2, mb = 2, Box { w = 80, bg = th.labelBg, pad = 3, P { Bd("Movies", { color = th.label }) } },
                  Box { w = "*", bg = th.cellBg, pad = 3, P { "Napoleon Dynamite, Lord of the Rings (all 3!!), Anchorman, Mean Girls" } } },
            Row { gap = 2, mb = 2, Box { w = 80, bg = th.labelBg, pad = 3, P { Bd("Television", { color = th.label }) } },
                  Box { w = "*", bg = th.cellBg, pad = 3, P { "The O.C., Lost, Chappelle's Show, South Park" } } },
            Row { gap = 2, Box { w = 80, bg = th.labelBg, pad = 3, P { Bd("Heroes", { color = th.label }) } },
                  Box { w = "*", bg = th.cellBg, pad = 3, P { prof.isMe and ("Leeroy Jenkins. My mom. My guild leader. " .. (m.friends[1] and m.friends[1].name or "Tom") .. ".") or "Tom" } } },
        }, { size = 10 }),
        Section(name .. "'s Details", {
            P { Bd("Status: "), prof.isMe and "Single (in-game married lol)" or "Single", mb = 2 },
            P { Bd("Here for: "), "Friends, Networking, Raiding", mb = 2 },
            P { Bd("Zodiac Sign: "), Pick({ "Aries", "Leo", "Scorpio", "Pisces", "Gemini" }, name), mb = 2 },
            P { Bd("Smoke / Drink: "), "No / Only Rumsey Rum", mb = 2 },
            P { Bd("Occupation: "), prof.isMe and ("Level " .. m.level .. " " .. m.class) or (prof.class and ("Level " .. (prof.level or "?") .. " " .. prof.class) or "Student") },
        }, { size = 10 }),
    }

    -- right column
    local isMe = prof.isMe
    local ext = Box { border = th.border, pad = 10, mb = 10, bg = th.box, bgA = th.boxA,
        P { Bd(name .. " is in your extended network", { size = 15, color = th.head }), align = "center" } }
    local blurbs = Section(name .. "'s Blurbs", {
        P { Bd("About me:", { color = th.label, size = 12 }), mb = 3 },
        P { isMe and ("hey im " .. m.name .. "!!! " .. (m.level >= 60 and "finally 60 omg. " or ("lvl " .. m.level .. " " .. m.race:lower() .. " " .. m.class:lower() .. ". "))
                .. "i spend wayyy too much time in " .. m.zone .. " lol. " .. (m.guild and ("proud member of <" .. m.guild .. ">. ") or "")
                .. "if u see me online say hi!!! and NO i will not run u thru deadmines for free. ok maybe. <3 "
                .. "u have " .. Comma(m.gold) .. " gold? i have " .. Comma(m.gold) .. ". jk. maybe.")
                or (prof.tom and "I'm here to help you with MySpace. Send me a message if you have any problems or suggestions. Thanks for joining!"
                or "just a regular person who loves music and my friends. add me!!!"), mb = 8 },
        P { Bd("Who I'd like to meet:", { color = th.label, size = 12 }), mb = 3 },
        P { isMe and "Leeroy Jenkins. Someone with a key to UBRS. A priest who doesn't afk. The guy who keeps ganking me in Southshore (we need to talk)."
            or (prof.tom and "I'd like to meet people who want to make MySpace a better place." or "people who arent fake. u know who u are") },
    }, { size = 11 })

    -- friend space 4x2
    local fs = Section(name .. "'s Friend Space", {
        P { Bd(name .. " has "), Bd(Comma(nFriends), { color = "#FF0000" }), Bd(" friends."), size = 11, mb = 8 },
    }, { size = 10 })
    local inner = fs[#fs]
    for r = 0, 1 do
        local row = Row { gap = 4, mb = 6 }
        for c = 1, 4 do
            local f = friends[r * 4 + c]
            local cell = Box { w = "25%" }
            if f then
                local href = "http://www.myspace.com/" .. f.slug
                cell[#cell + 1] = P { A(f.name, href), align = "center", size = 10, mb = 2 }
                if f.model then
                    cell[#cell + 1] = { t = "model", unit = "player", w = 80, h = 80, align = "center", bg = "#202020" }
                elseif f.classIcon then
                    cell[#cell + 1] = Img { classIcon = f.classIcon, w = 72, h = 72, align = "center", href = href }
                else
                    cell[#cell + 1] = Img { img = f.img or "nopic", w = 75, h = 75, align = "center", href = href }
                end
            end
            row[#row + 1] = cell
        end
        inner[#inner + 1] = row
    end
    inner[#inner + 1] = P { A("View All of " .. name .. "'s Friends", "http://www.myspace.com/" .. (isMe and m.slug or slug)), align = "right", size = 10 }

    -- comments: saved ones first, then the generated history
    local saved = Comments(key)
    local gen = {}
    local pool = {}
    for i = 2, #friends do pool[#pool + 1] = friends[i] end
    if #pool == 0 then pool = { friends[1] } end
    local nGen = isMe and 7 or 4
    for i = 1, nGen do
        local f = pool[(seeded(key .. i) % #pool) + 1]
        local txt = COMMENT_TEXT[(seeded(key .. "c" .. i) % #COMMENT_TEXT) + 1]
        txt = txt:gsub("%%s", isMe and m.name or name):gsub("%%d", tostring(m.level))
        gen[#gen + 1] = { f = f, t = txt, d = Ago(i * 2 + seeded(key .. i) % 3), tm = (1 + seeded(key .. "t" .. i) % 12) .. ":" .. ("%02d"):format(seeded(key .. "m" .. i) % 60) .. " PM" }
    end
    local total = #saved + nGen
    local cm = Section(name .. "'s Friends Comments", {
        P { "Displaying " .. min(total, #saved + nGen) .. " of " .. (total + seeded(key) % 50) .. " comments ( ",
            A("View All", "http://www.myspace.com/" .. (isMe and m.slug or slug)), " | ", A("Add Comment", "#bottom"), " )", size = 10, mb = 6 },
    }, { size = 11 })
    local ci = cm[#cm]
    local function CommentRow(who, pic, when, text)
        return Row { gap = 0, mb = 2,
            Box { w = 110, bg = th.cl, pad = 4,
                P { A(who, "http://www.myspace.com/" .. tostring(who):lower():gsub("[^%w]", ""), { bold = true }), align = "center", size = 10, mb = 3 },
                pic },
            Box { w = "*", bg = th.cr, pad = 6, P { Bd(when, { size = 10 }), mb = 6 }, P { Esc(text) } },
        }
    end
    for _, c in ipairs(saved) do
        ci[#ci + 1] = CommentRow(c.a or m.name, { t = "model", unit = "player", w = 70, h = 70, align = "center", bg = "#202020" },
            (c.d or "") .. " " .. (c.tm or ""), c.t)
    end
    for _, g in ipairs(gen) do
        local pic
        if g.f.model then pic = { t = "model", unit = "player", w = 70, h = 70, align = "center", bg = "#202020" }
        elseif g.f.classIcon then pic = Img { classIcon = g.f.classIcon, w = 64, h = 64, align = "center" }
        else pic = Img { img = g.f.img or "nopic", w = 70, h = 70, align = "center" } end
        ci[#ci + 1] = CommentRow(g.f.name, pic, g.d .. " " .. g.tm, g.t)
    end
    ci[#ci + 1] = Sp(8)
    ci[#ci + 1] = P { Bd("Add Comment:"), size = 11, mb = 3 }
    ci[#ci + 1] = { t = "input", id = "comment", multi = true, w = 380, h = 64, size = 12, face = "arial" }
    ci[#ci + 1] = Flow { mt = 4, { t = "button", text = "Post A Comment", w = 110, onClick = function(ctx)
        if AddComment(key, m.name, ctx.Value("comment")) then ctx.Reload(true) end
    end } }

    local rightCol = Box { w = "*", ext, MusicPlayer(prof, th), blurbs, fs, cm }

    local page = {
        title = "www.myspace.com/" .. (isMe and m.slug or slug), face = th.face, size = 11, color = th.color, link = th.link,
        vlink = th.vlink, bg = th.bg or "#000000", bgTex = th.bgTex, bgTex2 = th.bgTex2, sparkles = th.sparkles,
        width = 800, margin = 0, linkU = "hover",
        MySpaceHeader(m),
        Box { pad = 10,
            isMe and { t = "marquee", text = "~*~ WeLcOmE 2 " .. m.name:upper() .. "'s PaGe ~*~ thx 4 da add ~*~ " .. (m.guild and ("<" .. m.guild .. "> RULEZ") or "PC4PC") .. " ~*~ leave me some luv ~*~",
              face = "comic", size = 14, color = "#FF99FF", bold = true, speed = 70, mb = 8 } or Sp(0),
            Row { gap = 14, leftCol, rightCol },
            Box { align = "center", pad = 4, mt = 4,
                P { "You are visitor number:", align = "center", size = 10 },
                { t = "counter", value = hits, digits = 6, align = "center", mt = 2 } },
            P { "© 2003-2005 MySpace.com. All Rights Reserved.", align = "center", size = 9, mt = 8, color = th.color },
        },
    }
    -- the profile song: auto-plays (it was 2005), stops when you leave the page
    page.onShow = function(ctx)
        if prof.song and ns.db and ns.db.sound ~= false and PlayMusic then
            pcall(PlayMusic, prof.song.id)
            Web._musicPage = ctx.url
        end
    end
    page.onHide = function()
        if Web._musicPage and StopMusic then pcall(StopMusic) end
        Web._musicPage = nil
    end
    return page
end

local function MySpaceHome(req)
    local m = Me()
    local friends = FriendSpace(m)
    local cool = Row { gap = 6 }
    for i = 2, min(5, #friends) do
        local f = friends[i]
        cool[#cool + 1] = Box { w = "25%",
            P { A(f.name, "http://www.myspace.com/" .. f.slug), align = "center", size = 10, mb = 2 },
            f.classIcon and Img { classIcon = f.classIcon, w = 64, h = 64, align = "center" } or Img { img = f.img or "nopic", w = 64, h = 64, align = "center" } }
    end
    return {
        title = "www.myspace.com", bg = "#E5E5E5", face = "verdana", size = 11, link = "#003399", linkU = "hover", width = 800, margin = 0,
        MySpaceHeader(m),
        Box { bg = "#FFFFFF", pad = 10,
            Row { gap = 12,
                Box { w = 230,
                    Box { border = "#6698CB", pad = 6, mb = 8,
                        P { Bd("Hello, " .. m.name .. "!", { size = 14 }), mb = 6 },
                        { t = "model", unit = "player", w = 100, h = 110, bg = "#202020" },
                        P { A("View My Profile", "http://www.myspace.com/" .. m.slug, { bold = true }), mt = 6 },
                        P { A("Edit Profile", "http://www.myspace.com/" .. m.slug) },
                        P { A("Change Photo", "http://www.myspace.com/" .. m.slug) },
                        P { A("Add Music", "http://www.myspace.com/taurenchieftains") },
                    },
                    Box { border = "#6698CB", pad = 6,
                        P { Bd("My Mail", { color = "#FF6600" }), mb = 4 },
                        P { Img { icon = "mailnew", w = 16, h = 16 } and "", A("New Messages!", "http://www.hotmail.com/", { color = "#FF0000", bold = true }) },
                        P { A("New Friend Requests!", "http://www.myspace.com/tom", { color = "#FF0000", bold = true }) },
                        P { A("New Comments!", "http://www.myspace.com/" .. m.slug, { color = "#FF0000", bold = true }) },
                    },
                },
                Box { w = "*",
                    Box { border = "#6698CB", pad = 8, mb = 10,
                        P { Bd("Your Network: ", { color = "#FF6600" }), Comma(45619883 + Web:Hit("ms_net")), " people", mb = 4 },
                        P { "Your MySpace URL: ", A("http://www.myspace.com/" .. m.slug, "http://www.myspace.com/" .. m.slug) },
                    },
                    Box { border = "#6698CB", pad = 8, mb = 10,
                        P { Bd("Bulletin Space", { color = "#FF6600", size = 12 }), mb = 6 },
                        Row { gap = 4, mb = 2, Box { w = 90, P { A("Tom", "http://www.myspace.com/tom") } }, Box { w = 110, P { Ago(1) } },
                              Box { w = "*", P { A("New: Profile songs! Add a song to your page", "http://www.myspace.com/taurenchieftains") } } },
                        Row { gap = 4, mb = 2, Box { w = 90, P { A(friends[2] and friends[2].name or "Brittany <3", "http://www.myspace.com/" .. (friends[2] and friends[2].slug or "brittany3")) } },
                              Box { w = 110, P { Ago(0) } }, Box { w = "*", P { A("REPOST if u ever got ganked in Southshore!!!", "http://forums.worldofwarcraft.com/") } } },
                        Row { gap = 4, Box { w = 90, P { A("~*KaTiE*~", "http://www.myspace.com/katie") } }, Box { w = 110, P { Ago(2) } },
                              Box { w = "*", P { A("survey!!! 50 things about me (lol so bored)", "http://www.myspace.com/katie") } } },
                    },
                    Box { border = "#6698CB", pad = 8,
                        P { Bd("Cool New People", { color = "#FF6600", size = 12 }), mb = 8 },
                        cool,
                    },
                },
            },
        },
        P { "© 2003-2005 MySpace.com. All Rights Reserved.", align = "center", size = 9, mt = 8 },
    }
end

Web:Register({ "www.myspace.com", "myspace.com", "profile.myspace.com", "home.myspace.com" }, function(req)
    local p = req.path or "/"
    local slug = p:match("^/([%w_%-]+)/?$")
    if req.q and req.q.friendid then slug = req.q.friendid end
    if slug and slug ~= "index.cfm" and slug ~= "browse" and slug ~= "invite" and slug ~= "groups" then
        return ProfilePage(req, slug)
    end
    return MySpaceHome(req)
end)

---------------------------------------------------------------------------------------------------
-- www.google.com (2004)
---------------------------------------------------------------------------------------------------
local G_COLORS = { "#0039B6", "#C41200", "#F3C518", "#0039B6", "#30A72F", "#C41200" }

local function GoogleTabs(active, align)
    local tabs = { "Web", "Images", "Groups", "News", "Froogle" }
    local spans = {}
    for i, t in ipairs(tabs) do
        if t == active then spans[#spans + 1] = Bd(t) else spans[#spans + 1] = A(t, "http://www.google.com/" .. t:lower()) end
        spans[#spans + 1] = "    "
    end
    spans[#spans + 1] = A("more »", "http://www.google.com/options/", { bold = true })
    spans.t = "p"
    spans.size = 13
    spans.align = align
    return spans
end

local function GoogleHome(req)
    return {
        title = "Google", bg = "#FFFFFF", face = "arial", size = 13, link = "#0000CC", vlink = "#551A8B",
        Sp(28),
        P { A("Personalized Home", "http://www.google.com/ig"), " | ", A("Sign in", "http://www.google.com/accounts"), align = "right", size = 13 },
        Sp(22),
        Img { img = "google", w = 276, h = 110, align = "center", noDelay = true },
        Sp(16),
        GoogleTabs("Web", "center"),
        Sp(4),
        Row { gap = 0,
            Box { w = "*" },
            Box { w = 380, { t = "input", id = "q", w = 380, h = 24, size = 14, focus = true, onEnter = function(ctx, text)
                    ctx.Go("http://www.google.com/search?q=" .. UrlEncode(text)) end } },
            Box { w = "*", padL = 6, size = 10,
                P { A("Advanced Search", "http://www.google.com/advanced_search") },
                P { A("Preferences", "http://www.google.com/preferences") },
                P { A("Language Tools", "http://www.google.com/language_tools") } },
        },
        Sp(8),
        Flow { align = "center", gap = 8,
            { t = "button", text = "Google Search", w = 104, size = 11, onClick = function(ctx)
                ctx.Go("http://www.google.com/search?q=" .. UrlEncode(ctx.Value("q"))) end },
            { t = "button", text = "I'm Feeling Lucky", w = 116, size = 11, onClick = function(ctx)
                local q = ctx.Value("q")
                local res = Web:Search(q)
                if res[1] then ctx.Go(res[1].url) return end
                local all = Web.index
                if #all > 0 then ctx.Go(all[random(1, #all)].url) end
            end },
        },
        Sp(36),
        P { A("Advertising Programs", "http://www.google.com/ads/"), " - ", A("Business Solutions", "http://www.google.com/services/"),
            " - ", A("About Google", "http://www.google.com/about.html"), align = "center", size = 13 },
        Sp(14),
        P { "©2005 Google - Searching 8,058,044,651 web pages", align = "center", size = 11, color = "#000000" },
    }
end

local function GoogleResults(req)
    local q = req.q and req.q.q or ""
    local res, words = Web:Search(q)
    local m = Me()
    -- the rest of the internet (dead links -> "The page cannot be displayed")
    local slugq = q:lower():gsub("[^%w]", "")
    if q ~= "" then
        res[#res + 1] = { url = "http://en.wikipedia.org/wiki/" .. UrlEncode(q:gsub(" ", "_")), title = q .. " - Wikipedia, the free encyclopedia",
                          text = q .. " ... From Wikipedia, the free encyclopedia. ... This article is a stub. You can help Wikipedia by expanding it." }
        res[#res + 1] = { url = "http://www.thottbot.com/?s=" .. UrlEncode(q), title = "Thottbot: " .. q,
                          text = "Search results for " .. q .. " ... Items, Quests, NPCs, Comments ... Thottbot: World of Warcraft" }
        res[#res + 1] = { url = "http://www." .. (slugq ~= "" and slugq or "search") .. ".com/", title = q .. " - Official Site",
                          text = "Welcome to the official " .. q .. " home page. Under construction. Best viewed in 800x600." }
        res[#res + 1] = { url = "http://groups.google.com/groups?q=" .. UrlEncode(q), title = "Google Groups: alt.games.warcraft " .. q,
                          text = "Re: " .. q .. " ... lol no. ... > " .. q .. " is overrated ... -- Sent via Deja.com" }
    end
    local top = Box { pad = 0,
        Row { gap = 10,
            Box { w = 150, Img { img = "google", w = 150, h = 60, href = "http://www.google.com/", noDelay = true } },
            Box { w = "*", padT = 4,
                GoogleTabs("Web"),
                Flow { gap = 6, mt = 4,
                    { t = "input", id = "q", w = 330, h = 22, value = q, size = 13, onEnter = function(ctx, text)
                        ctx.Go("http://www.google.com/search?q=" .. UrlEncode(text)) end },
                    { t = "button", text = "Search", w = 62, onClick = function(ctx)
                        ctx.Go("http://www.google.com/search?q=" .. UrlEncode(ctx.Value("q"))) end },
                    P { A("Advanced Search", "http://www.google.com/advanced_search"), "\n", A("Preferences", "http://www.google.com/preferences"), size = 10, lh = 12 },
                },
            },
        },
    }
    local nres = #res
    local about = Comma(1000 * (5 + seeded(q) % 9000))
    local bar = Box { bg = "#E5ECF9", border = nil, mt = 8, pad = 3, padL = 4,
        Row { Box { w = 60, P { Bd("Web", { size = 14 }) } },
              Box { w = "*", P { "Results ", Bd("1"), " - ", Bd(tostring(min(10, nres))), " of about ", Bd(about), " for ", Bd(q),
                  ". (", Bd(("0.%02d"):format(10 + seeded(q) % 40)), " seconds)", align = "right", size = 13 } } } }
    local page = {
        title = "Google Search: " .. q, bg = "#FFFFFF", face = "arial", size = 13, link = "#0000CC", vlink = "#551A8B",
        top, { t = "hr", color = "#3366CC", mt = 6 }, bar, Sp(10),
    }
    if nres == 0 then
        page[#page + 1] = P { "Your search - ", Bd(q), " - did not match any documents." }
        return page
    end
    for i = 1, min(10, nres) do
        local r = res[i]
        local title = Boldify(r.title or r.url, words, { href = r.url, size = 16, group = {} })
        title.t = "p"
        title.mb = 1
        page[#page + 1] = title
        local sn = Boldify(r.text or "", words)
        sn.t = "p"
        sn.size = 13
        page[#page + 1] = sn
        local short = r.url:gsub("^http://", "")
        page[#page + 1] = P { { short .. " - " .. (8 + seeded(r.url) % 40) .. "k - ", color = "#008000" },
            A("Cached", r.url, { color = "#7777CC" }), " - ", A("Similar pages", "http://www.google.com/search?q=related:" .. UrlEncode(short), { color = "#7777CC" }),
            size = 13, mb = 14 }
    end
    -- Gooooooogle
    local g = { t = "p", align = "center", size = 26, face = "times", bold = true, mt = 6 }
    local word = "Gooooooooogle"
    for i = 1, #word do g[#g + 1] = { word:sub(i, i), color = G_COLORS[((i - 1) % #G_COLORS) + 1] } end
    page[#page + 1] = g
    page[#page + 1] = P { "Result Page: ", Bd("1", { color = "#A90A08" }), " ", A("2", "http://www.google.com/search?q=" .. UrlEncode(q)), " ",
        A("3", "http://www.google.com/search?q=" .. UrlEncode(q)), " ", A("Next", "http://www.google.com/search?q=" .. UrlEncode(q), { bold = true }), align = "center" }
    page[#page + 1] = Sp(12)
    page[#page + 1] = Box { bg = "#E5ECF9", pad = 8, Flow { align = "center", gap = 6,
        { t = "input", id = "q2", w = 300, h = 22, value = q, onEnter = function(ctx, text) ctx.Go("http://www.google.com/search?q=" .. UrlEncode(text)) end },
        { t = "button", text = "Search", w = 62, onClick = function(ctx) ctx.Go("http://www.google.com/search?q=" .. UrlEncode(ctx.Value("q2"))) end } } }
    page[#page + 1] = P { A("Google Home", "http://www.google.com/"), " - ", A("Advertising Programs", "http://www.google.com/ads/"),
        " - ", A("Business Solutions", "http://www.google.com/services/"), " - ", A("About Google", "http://www.google.com/about.html"),
        align = "center", mt = 10, size = 13 }
    page[#page + 1] = P { "©2005 Google", align = "center", size = 11, mt = 6 }
    return page
end

Web:Register({ "www.google.com", "google.com" }, function(req)
    if req.path == "/search" then return GoogleResults(req) end
    return GoogleHome(req)
end)

---------------------------------------------------------------------------------------------------
-- www.thottbot.com
---------------------------------------------------------------------------------------------------
local QUESTS = {
    { "The Defias Brotherhood", 18, "Westfall", "Gryan Stoutmantle wants you to find out what the Defias are up to. It leads to the Deadmines. Bring friends." },
    { "Red Silk Bandanas", 17, "Westfall", "Scout Riell at the Sentinel Hill tower wants 10 Red Silk Bandanas. They drop in the Deadmines." },
    { "Wanted: Hogger", 11, "Elwynn Forest", "Kill Hogger. He's in the southwest woods. He hits really hard for a gnoll." },
    { "Princess Must Die!", 9, "Elwynn Forest", "Kill Princess the pig at the Brackwell Pumpkin Patch and bring back her collar." },
    { "The Missing Diplomat", 31, "Stormwind City", "Long chain. Ends in Dustwallow Marsh. Seriously, it's long." },
    { "Mankrik's Wife", 21, "The Barrens", "WHERE IS MANKRIK'S WIFE. (south of the Crossroads, by the Kolkar camp)" },
    { "Lost in Battle", 21, "The Barrens", "Find Mankrik's wife Beaten Corpse. See above. omg." },
    { "Arugal Must Die", 27, "Silverpine Forest", "Kill Archmage Arugal in Shadowfang Keep." },
    { "Onyxia's Lair attunement", 55, "Burning Steppes", "Drakefire Amulet chain. Bring snacks." },
    { "The Green Hills of Stranglethorn", 37, "Stranglethorn Vale", "Collect the 27 pages of Hemet's book. Page 14 never drops. NEVER." },
}

local TB_COMMENTS = {
    "omg this drops in deadmines lol",
    "Thottbot says 0.02%% drop rate. took me 3 hrs. worth it",
    "is this BoE? can i sell it on the AH",
    "wtb this pst",
    "this is the best item in the game for a lvl %d %s, trust me",
    "ninja looted by a hunter. AGAIN. /cry",
    "u can also get this from a quest in westfall i think??",
    "lol @ the guy above me",
    "dropped first try!!! :D",
    "Blizzard pls buff",
    "where is mankrik's wife",
}

local function TBHeader()
    return Box { pad = 4,
        Img { img = "thottbot", w = 393, h = 102, align = "center", href = "http://www.thottbot.com/", noDelay = true },
        P { A("News", "http://news.thottbot.com/", { bold = true, size = 11 }), align = "center", mt = 2 },
        Flow { align = "center", gap = 4, mt = 6,
            P { "Search:" },
            { t = "input", id = "s", w = 220, h = 21, onEnter = function(ctx, text) ctx.Go("http://www.thottbot.com/?s=" .. UrlEncode(text)) end },
            { t = "button", text = "Go", w = 36, onClick = function(ctx) ctx.Go("http://www.thottbot.com/?s=" .. UrlEncode(ctx.Value("s"))) end },
        },
        Row { gap = 1, mt = 8, w = 420, align = "center",
            Box { w = "*", bg = "#AAAAAA", pad = 2, P { A("News", "http://news.thottbot.com/", { bold = true }), align = "center" } },
            Box { w = "*", bg = "#AAAAAA", pad = 2, P { A("Find", "http://www.thottbot.com/?f=w", { bold = true }), align = "center" } },
            Box { w = "*", bg = "#AAAAAA", pad = 2, P { A("Classes", "http://www.thottbot.com/?c=Warrior", { bold = true }), align = "center" } },
            Box { w = "*", bg = "#AAAAAA", pad = 2, P { A("Professions", "http://www.thottbot.com/?t=Alchemy", { bold = true }), align = "center" } },
            Box { w = "*", bg = "#AAAAAA", pad = 2, P { A("Misc", "http://www.thottbot.com/?l=news", { bold = true }), align = "center" } },
        },
    }
end

local function TBComments(key, seedName, me)
    local out = { t = "box", mt = 14 }
    out[#out + 1] = Box { bg = "#AAAAAA", pad = 3, P { Bd("Comments") } }
    local saved = Comments(key)
    local rows = {}
    for _, c in ipairs(saved) do rows[#rows + 1] = { a = c.a, t = c.t, d = c.d, score = 1 } end
    for i = 1, 4 + seeded(key) % 3 do
        local t = TB_COMMENTS[(seeded(key .. i) % #TB_COMMENTS) + 1]:gsub("%%%%", "%%")
        t = t:format(me.level, me.class:lower())
        rows[#rows + 1] = { a = Pick({ "Thottbot", "Leetsauce", "Gimlir", "Shadowstabz", "Healbot", "xMoonfirex", "Anonymous" }, key .. i),
                            t = t, d = Ago(30 + i * 7), score = (seeded(key .. "s" .. i) % 30) - 6 }
    end
    for i, r in ipairs(rows) do
        out[#out + 1] = Box { bg = (i % 2 == 0) and "#CCCCCC" or "#DDDDDD", pad = 4,
            Row { Box { w = "*", P { Bd(r.a or "Anonymous"), "  ", { r.d or "", color = "#555555", size = 11 } } },
                  Box { w = 90, P { "Rating: ", { (r.score >= 0 and "+" or "") .. r.score, color = r.score >= 0 and "#008800" or "#CC0000", bold = true }, size = 11, align = "right" } } },
            P { Esc(r.t), mt = 2 } }
    end
    out[#out + 1] = P { Bd("Add a comment:"), mt = 8, mb = 3 }
    out[#out + 1] = { t = "input", id = "tbc", multi = true, w = 400, h = 56 }
    out[#out + 1] = Flow { mt = 4, { t = "button", text = "Submit", w = 70, onClick = function(ctx)
        if AddComment(key, me.name, ctx.Value("tbc")) then ctx.Reload(true) end end } }
    return out
end

local function ItemTooltip(it)
    local lines = {}
    if C_TooltipInfo and C_TooltipInfo.GetHyperlink and it.link then
        local data = Try(C_TooltipInfo.GetHyperlink, it.link)
        if type(data) == "table" and type(data.lines) == "table" then
            for i, l in ipairs(data.lines) do
                if i > 1 and type(l.leftText) == "string" and l.leftText ~= "" then
                    lines[#lines + 1] = { l.leftText, l.rightText }
                end
            end
        end
    end
    if #lines == 0 then
        if it.type then lines[#lines + 1] = { it.sub or it.type } end
        if it.ilvl then lines[#lines + 1] = { "Item Level " .. it.ilvl } end
        if it.req and it.req > 1 then lines[#lines + 1] = { "Requires Level " .. it.req } end
    end
    local box = Box { bg = "#282828", border = { raised = true, light = "#EEEEEE", dark = "#888888" }, bw = 2, pad = 6, w = 300,
        face = "arial", size = 13, color = "#FFFFFF",
        P { Bd(it.name, { color = QColor(it.quality) }), size = 14, mb = 2 } }
    for _, l in ipairs(lines) do
        local txt = Clean(l[1])
        if l[2] and l[2] ~= "" then
            box[#box + 1] = Row { Box { w = "*", P { Esc(txt) } }, Box { w = 90, P { Clean(l[2]), align = "right" } } }
        else
            box[#box + 1] = P { Esc(txt), color = txt:find("^Equip") and "#00FF00" or nil }
        end
    end
    return box
end

local function ThottbotPage(req)
    local m = Me()
    local q = req.q or {}
    local page = { title = "Thottbot: World of Warcraft", bg = "#FFFFFF", face = "arial", size = 13, link = "#0000FF", vlink = "#000088",
                   TBHeader(), Sp(10) }
    if (Web:DB().hits or {}).thottbot and not q.i then page.popup = { url = "http://www.you-are-a-winner.biz/", w = 420, h = 300 } end
    Web:Hit("thottbot")
    if q.i then
        local id = tonumber(q.i)
        local it
        for _, x in ipairs(m.items) do if x.id == id then it = x end end
        if not it and id then
            local name, link, quality, ilvl, req2, itype, isub, _, _, icon = ItemInfo(id)
            if name then it = { name = name, link = link, quality = quality, ilvl = ilvl, req = req2, type = itype, sub = isub, icon = icon, id = id } end
        end
        if not it then
            page[#page + 1] = P { "Item not found. (It may not be cached yet - try ", A("again", function(ctx) ctx.Reload(true) end), ".)" }
            return page
        end
        page.title = "Thottbot: " .. it.name
        page[#page + 1] = Row { gap = 10,
            Box { w = 44, Img { tex = it.icon, w = 40, h = 40, border = "#000000" } },
            Box { w = "*", P { Bd(it.name, { color = TB_Q[it.quality or 1] or "#000000", size = 18 }) },
                  P { "Item Level " .. (it.ilvl or "?") .. "  -  " .. (it.type or "") .. (it.sub and (" / " .. it.sub) or ""), size = 12, color = "#555555" } } }
        page[#page + 1] = Sp(8)
        page[#page + 1] = ItemTooltip(it)
        page[#page + 1] = Sp(10)
        page[#page + 1] = Box { bg = "#CCCCCC", pad = 4,
            P { Bd("Dropped by: "), A("Defias Pillager", "http://www.thottbot.com/?s=Defias"), " (0.0" .. (2 + seeded(it.name) % 7) .. "%), ",
                A("Edwin VanCleef", "http://www.thottbot.com/?s=VanCleef"), " (" .. (seeded(it.name) % 30) .. "%)" },
            P { Bd("Equipped by: "), A(m.name, "http://www.myspace.com/" .. m.slug), " (" .. m.realm .. ")" } }
        page[#page + 1] = TBComments("tb_i" .. (it.id or it.name), it.name, m)
        return page
    end
    if q.quest then
        local qd = QUESTS[tonumber(q.quest) or 1] or QUESTS[1]
        page.title = "Thottbot: " .. qd[1]
        page[#page + 1] = P { Bd(qd[1], { size = 18 }), mb = 4 }
        page[#page + 1] = P { "Level " .. qd[2] .. " - " .. qd[3], color = "#555555", mb = 8 }
        page[#page + 1] = Box { bg = "#FFFF99", border = "#333333", pad = 6, P { qd[4] } }
        page[#page + 1] = TBComments("tb_q" .. qd[1], qd[1], m)
        return page
    end
    local s = q.s
    if s and s ~= "" then
        page.title = "Thottbot: " .. s
        local sl = s:lower()
        local tbl = Box { bg = "#AAAAAA", pad = 1 }
        tbl[#tbl + 1] = Row { gap = 1, Box { w = 30, bg = "#AAAAAA", pad = 3, P { Bd("") } }, Box { w = "*", bg = "#AAAAAA", pad = 3, P { Bd("Item") } },
                              Box { w = 120, bg = "#AAAAAA", pad = 3, P { Bd("Type") } }, Box { w = 50, bg = "#AAAAAA", pad = 3, P { Bd("Level") } } }
        local n = 0
        local showAll = sl == m.name:lower() or sl == "me" or sl == "*" or sl:find("gear") or sl:find("item")
        for _, it in ipairs(m.items) do
            if showAll or it.name:lower():find(sl, 1, true) or (it.sub and it.sub:lower():find(sl, 1, true)) then
                n = n + 1
                tbl[#tbl + 1] = Row { gap = 1,
                    Box { w = 30, bg = "#CCCCCC", pad = 2, Img { tex = it.icon, w = 22, h = 22 } },
                    Box { w = "*", bg = "#CCCCCC", pad = 4, P { A(it.name, "http://www.thottbot.com/?i=" .. (it.id or 0), { bold = true, color = TB_Q[it.quality or 1] }) } },
                    Box { w = 120, bg = "#CCCCCC", pad = 4, P { (it.sub or it.type or ""), size = 11 } },
                    Box { w = 50, bg = "#CCCCCC", pad = 4, P { tostring(it.ilvl or ""), size = 11 } } }
            end
        end
        -- any cached item with exactly that name
        if n == 0 then
            local name, link, quality, ilvl, _, itype, isub, _, _, icon = ItemInfo(s)
            if name then
                n = 1
                local id = tonumber(tostring(link):match("item:(%d+)")) or 0
                tbl[#tbl + 1] = Row { gap = 1,
                    Box { w = 30, bg = "#CCCCCC", pad = 2, Img { tex = icon, w = 22, h = 22 } },
                    Box { w = "*", bg = "#CCCCCC", pad = 4, P { A(name, "http://www.thottbot.com/?i=" .. id, { bold = true, color = TB_Q[quality or 1] }) } },
                    Box { w = 120, bg = "#CCCCCC", pad = 4, P { isub or itype or "", size = 11 } },
                    Box { w = 50, bg = "#CCCCCC", pad = 4, P { tostring(ilvl or ""), size = 11 } } }
            end
        end
        page[#page + 1] = P { Bd("Items"), " (" .. n .. ")", mb = 3 }
        if n > 0 then page[#page + 1] = tbl else page[#page + 1] = P { "No items found. Try searching for " .. m.name .. " to see your gear.", color = "#555555" } end
        local qs = Box { mt = 12, P { Bd("Quests"), mb = 3 } }
        local nq = 0
        for i, qd in ipairs(QUESTS) do
            if qd[1]:lower():find(sl, 1, true) or qd[3]:lower():find(sl, 1, true) or qd[4]:lower():find(sl, 1, true) then
                nq = nq + 1
                qs[#qs + 1] = Box { bg = (nq % 2 == 0) and "#CCCCCC" or "#DDDDDD", pad = 3,
                    P { A(qd[1], "http://www.thottbot.com/?quest=" .. i, { bold = true }), "  [" .. qd[2] .. "] " .. qd[3] } }
            end
        end
        if nq == 0 then qs[#qs + 1] = P { "No quests found.", color = "#555555" } end
        page[#page + 1] = qs
        return page
    end
    -- front page: your gear + popular quests
    page[#page + 1] = Box { w = 560, align = "center",
        Box { bg = "#AAAAAA", pad = 3, P { Bd("Thottbot News") } },
        Box { bg = "#DDDDDD", pad = 6,
            P { Bd(Today("long")), mb = 3 },
            P { "Patch 1.8 data is in! Over 9,000 new comments this week. Thanks to everyone running the Thottbot client. ",
                "Remember: comments like 'first!!!' will be deleted." } },
        Sp(10),
        Box { bg = "#AAAAAA", pad = 3, P { Bd("Your Gear (" .. m.name .. " of " .. m.realm .. ")") } },
    }
    local gear = page[#page]
    local list = Box { bg = "#DDDDDD", pad = 6 }
    for i, it in ipairs(m.items) do
        if i > 10 then break end
        list[#list + 1] = Flow { gap = 6, mb = 2, Img { tex = it.icon, w = 18, h = 18 },
            P { A(it.name, "http://www.thottbot.com/?i=" .. (it.id or 0), { bold = true, color = TB_Q[it.quality or 1] }) } }
    end
    if #m.items == 0 then list[#list + 1] = P { "You are naked. Thottbot does not judge." } end
    gear[#gear + 1] = list
    gear[#gear + 1] = Sp(10)
    gear[#gear + 1] = Box { bg = "#AAAAAA", pad = 3, P { Bd("Popular Quests") } }
    local ql = Box { bg = "#DDDDDD", pad = 6 }
    for i, qd in ipairs(QUESTS) do
        ql[#ql + 1] = P { A(qd[1], "http://www.thottbot.com/?quest=" .. i), "  [" .. qd[2] .. "] ", { qd[3], color = "#555555" } }
    end
    gear[#gear + 1] = ql
    page[#page + 1] = P { "Thottbot © 2005 - World of Warcraft © Blizzard Entertainment", align = "center", size = 10, mt = 14, color = "#555555" }
    return page
end

Web:Register({ "www.thottbot.com", "thottbot.com", "news.thottbot.com" }, ThottbotPage)

---------------------------------------------------------------------------------------------------
-- www.hotmail.com
---------------------------------------------------------------------------------------------------
local function Mails(m)
    local gl = m.guildies[1] and m.guildies[1].name or (m.friends[1] and m.friends[1].name or "Gimlir")
    local fr = m.friends[1] and m.friends[1].name or "Brittany"
    return {
        { from = "Tom", addr = "tom@myspace.com", subj = "Tom has added you as a friend!", d = Ago(0), size = "3 KB", unread = true,
          body = "Hi " .. m.name .. "!\n\nTom has added you as a friend on MySpace.\n\nTo see Tom's profile, click here:\nhttp://www.myspace.com/tom\n\nThanks,\nTom\n\nMySpace.com - a place for friends",
          link = "http://www.myspace.com/tom" },
        { from = "World of Warcraft", addr = "billing@blizzard.com", subj = "World of Warcraft: Your account has been charged $14.99", d = Ago(1), size = "5 KB", unread = true,
          body = "Dear " .. m.name .. ",\n\nThank you for your continued subscription to World of Warcraft. Your account has been charged $14.99 for 30 days of game time.\n\nReminder: Blizzard employees will NEVER ask for your password. If someone whispers you claiming to be a GM and asks for your password, it is a scam.\n\nSee you in Azeroth,\nThe World of Warcraft Team" },
        { from = gl, addr = gl:lower() .. "@hotmail.com", subj = "FW: FW: FW: RE: FW: this is SO true!!!!", d = Ago(1), size = "41 KB", unread = true,
          body = "lol read this\n\n>>>> > > THIS IS NOT A JOKE!!! Blizzard is deleting inactive accounts. Forward this to 10 people or your epic loot will be DELETED.\n>>>> > > I didn't forward it and my Tier 1 shoulders disappeared!!! (it's true my cousin works at Blizzard)\n>>>> > >\n>>>> > > send it back to me if ur my friend ;)" },
        { from = "Prince Magni Bronzebeard", addr = "magni.bronzebeard@ironforge.gov.az", subj = "URGENT BUSINESS PROPOSAL - STRICTLY CONFIDENTIAL", d = Ago(2), size = "8 KB",
          body = "DEAR " .. m.name:upper() .. ",\n\nI AM THE KING OF IRONFORGE. DUE TO A REGRETTABLE INCIDENT AT THE BANK OF IRONFORGE, THE SUM OF 2,500,000 GOLD (TWO MILLION FIVE HUNDRED THOUSAND GOLD) IS PRESENTLY HELD IN A DORMANT ACCOUNT.\n\nI REQUIRE A TRUSTED FOREIGN PARTNER TO RECEIVE THESE FUNDS. YOU WILL BE COMPENSATED WITH 30% OF THE TOTAL SUM. KINDLY FORWARD 50 GOLD FOR THE PROCESSING FEES TO MY TRUSTED AGENT IN BOOTY BAY.\n\nGOD BLESS,\nKING MAGNI BRONZEBEARD" },
        { from = "Mom", addr = "mom@aol.com", subj = "dinner", d = Ago(2), size = "2 KB",
          body = "honey are you still playing that warcraft game? dinner is ready. its been ready for an hour. your father says you need to get off the phone line we are waiting for a call\n\nlove mom\n\nps who is " .. fr .. "? are they nice?" },
        { from = "eBay", addr = "ebay@ebay.com", subj = "eBay Item Sold! " .. (m.items[1] and m.items[1].name or "Linen Cloth (20)"), d = Ago(3), size = "11 KB",
          body = "Dear " .. m.name .. ",\n\nCongratulations! Your item sold.\n\nItem: " .. (m.items[1] and m.items[1].name or "Linen Cloth (20)") .. "\nSale price: US $" .. (5 + seeded(m.name) % 90) .. ".99\nBuyer: pwnzor_1337 (3)\n\nPlease ship your item promptly.\n\nRegards,\neBay", link = "http://www.ebay.com/" },
        { from = "MSN Hotmail", addr = "staff@hotmail.com", subj = "Your Hotmail account now has 250 MB of storage!", d = Ago(6), size = "6 KB",
          body = "Good news! We have upgraded your MSN Hotmail account to 250 MB of storage, so you can keep more of the messages and photos you love.\n\nThe MSN Hotmail Team" },
        { from = fr, addr = fr:lower() .. "@yahoo.com", subj = "ur invited!!!! party @ the Lion's Pride Inn", d = Ago(9), size = "4 KB",
          body = "hey " .. m.name .. "!!!\n\nim having a party at the Lion's Pride Inn in Goldshire this saturday at 8 server time. BYOB (bring your own Bubbly Wine). there will be dancing on the tables. NO dueling inside pls.\n\nRSVP on my myspace!!!\n\n" .. fr },
    }
end

local function HotmailPage(req)
    local m = Me()
    local mails = Mails(m)
    local read = Web:Data("hm_read")
    local id = req.q and tonumber(req.q.id)
    local header = Box { bg = "#1C4EB2", bgImg = "hmbar", pad = 0,
        Row { gap = 0,
            Box { w = 210, pad = 6, Flow { gap = 6, Img { img = "msn", w = 118, h = 35, href = "http://www.msn.com/" },
                  P { Bd("Hotmail", { color = "#FFFFFF", size = 18, face = "trebuchet" }) } } },
            Box { w = "*", pad = 8, padT = 12, size = 11, color = "#FFFFFF",
                P { A("Home", "http://www.msn.com/", { color = "#FFFFFF" }), " | ", A("My MSN", "http://my.msn.com/", { color = "#FFFFFF" }),
                    " | ", A("Sign Out", "http://www.msn.com/", { color = "#FFFFFF" }), align = "right" } },
        },
        Box { bg = "#A9C1E9", pad = 3, padL = 10,
            P { A("Today", "http://www.hotmail.com/", { bold = true, color = "#00227A" }), "  |  ", Bd("Mail", { color = "#000000" }), "  |  ",
                A("Calendar", "http://www.hotmail.com/", { color = "#00227A" }), "  |  ", A("Contacts", "http://www.hotmail.com/", { color = "#00227A" }), size = 11 } },
    }
    local unread = 0
    for i, ml in ipairs(mails) do if ml.unread and not read[i] then unread = unread + 1 end end
    local page = { title = "MSN Hotmail - Inbox", bg = "#FFFFFF", face = "verdana", size = 11, link = "#00227A", linkU = "hover", margin = 0,
                   header }
    if req.path == "/compose" then
        page.title = "MSN Hotmail - Write Message"
        page[#page + 1] = Box { pad = 10,
            Flow { gap = 6, mb = 4, P { Bd("To:") }, { t = "input", id = "to", w = 380, h = 20 } },
            Flow { gap = 6, mb = 4, P { Bd("Subject:") }, { t = "input", id = "subj", w = 350, h = 20 } },
            { t = "input", id = "body", multi = true, w = 450, h = 160 },
            Flow { mt = 6, { t = "button", text = "Send", w = 70, onClick = function(ctx)
                local sent = Web:Data("hm_sent")
                sent[#sent + 1] = { to = ctx.Value("to"), s = ctx.Value("subj") }
                ctx.Go("http://www.hotmail.com/?sent=1") end },
                { t = "button", text = "Cancel", w = 70, onClick = function(ctx) ctx.Go("http://www.hotmail.com/") end } },
        }
        return page
    end
    if id and mails[id] then
        local ml = mails[id]
        read[id] = true
        page.title = "MSN Hotmail - " .. ml.subj
        local body = Box { pad = 10,
            Flow { gap = 6, mb = 8, { t = "button", text = "Reply", w = 60, onClick = function(ctx) ctx.Go("http://www.hotmail.com/compose") end },
                { t = "button", text = "Forward", w = 70, onClick = function(ctx) ctx.Go("http://www.hotmail.com/compose") end },
                { t = "button", text = "Delete", w = 60, onClick = function(ctx) ctx.Go("http://www.hotmail.com/") end },
                P { A("Back to Inbox", "http://www.hotmail.com/") } },
            Box { bg = "#EEF3FB", border = "#A9C1E9", pad = 6, mb = 10,
                P { Bd("From: "), ml.from .. " <" .. ml.addr .. ">" },
                P { Bd("To: "), m.name:lower() .. "@hotmail.com" },
                P { Bd("Sent: "), ml.d },
                P { Bd("Subject: "), ml.subj } },
            P { ml.body, face = "arial", size = 13 },
        }
        if ml.link then body[#body + 1] = P { A(ml.link, ml.link), mt = 8, size = 13, face = "arial" } end
        page[#page + 1] = body
        return page
    end
    local inbox = Box { pad = 10,
        P { Bd("Inbox", { size = 14 }), "   " .. unread .. " unread message" .. (unread == 1 and "" or "s"), mb = 6 },
        Box { bg = "#A9C1E9", pad = 3,
            Row { gap = 4, Box { w = 24, P { "" } }, Box { w = 170, P { Bd("From") } }, Box { w = "*", P { Bd("Subject") } },
                  Box { w = 80, P { Bd("Date") } }, Box { w = 50, P { Bd("Size") } } } } }
    for i, ml in ipairs(mails) do
        local isNew = ml.unread and not read[i]
        local url = "http://www.hotmail.com/?id=" .. i
        inbox[#inbox + 1] = Box { bg = (i % 2 == 0) and "#F2F5FB" or "#FFFFFF", pad = 3,
            Row { gap = 4,
                Box { w = 24, Img { icon = isNew and "mailnew" or "mailread", w = 16, h = 16 } },
                Box { w = 170, P { A(ml.from, url, { bold = isNew, color = "#000000" }) } },
                Box { w = "*", P { A(ml.subj, url, { bold = isNew }) } },
                Box { w = 80, P { ml.d } },
                Box { w = 50, P { ml.size } } } }
    end
    inbox[#inbox + 1] = P { "You are using " .. (12 + seeded(m.name) % 30) .. "% of your 250 MB", size = 10, color = "#555555", mt = 8 }
    page[#page + 1] = inbox
    page[#page + 1] = P { "© 2005 Microsoft Corporation. All rights reserved.  ", A("Terms of Use", "http://www.msn.com/terms"), size = 10, align = "center", mt = 10, color = "#555555" }
    return page
end

Web:Register({ "www.hotmail.com", "hotmail.com", "login.passport.net", "mail.msn.com" }, HotmailPage)

---------------------------------------------------------------------------------------------------
-- www.ebay.com
---------------------------------------------------------------------------------------------------
local function EbayPage(req)
    local m = Me()
    local q = req.q and req.q.q or ((req.path or ""):find("search") and "" or nil)
    local page = { title = "eBay - New & used electronics, cars, apparel, collectibles, sporting goods & more at low prices",
                   bg = "#FFFFFF", face = "verdana", size = 11, link = "#0000CC", margin = 6,
        Row { gap = 8,
            Box { w = 154, Img { img = "ebay", w = 150, h = 70, href = "http://www.ebay.com/" } },
            Box { w = "*", padT = 6,
                P { A("home", "http://www.ebay.com/"), " | ", A("pay", "http://www.ebay.com/"), " | ", A("register", "http://www.ebay.com/"),
                    " | ", A("sign out", "http://www.ebay.com/"), " | ", A("services", "http://www.ebay.com/"), " | ", A("site map", "http://www.ebay.com/"),
                    " | ", A("help", "http://www.ebay.com/"), size = 10, align = "right" },
                Flow { gap = 6, mt = 10, align = "right",
                    P { Bd("What are you looking for?") },
                    { t = "input", id = "q", w = 200, h = 21, value = q or "", onEnter = function(ctx, text) ctx.Go("http://search.ebay.com/search?q=" .. UrlEncode(text)) end },
                    { t = "button", text = "Find It", w = 60, onClick = function(ctx) ctx.Go("http://search.ebay.com/search?q=" .. UrlEncode(ctx.Value("q"))) end } },
            },
        },
        Box { bg = "#FFCC00", pad = 3, mt = 4, P { Bd("Hello, " .. m.name:lower() .. "_" .. m.level .. "(" .. (12 + seeded(m.name) % 80) .. ")! "), "(Not you? ", A("Sign in", "http://www.ebay.com/"), ".)", size = 11 } },
        Sp(8),
    }
    local listings = {}
    for _, it in ipairs(m.items) do
        listings[#listings + 1] = { "L@@K!!! " .. it.name:upper() .. " - RARE!!! NR", it.icon, (seeded(it.name) % 40) + 0.99, seeded(it.name) % 12,
                                    (seeded(it.name) % 6) .. "d " .. (seeded(it.name .. "h") % 23) .. "h", true }
    end
    local stock = {
        { "WoW " .. m.realm .. " 1000 GOLD - FAST DELIVERY - " .. m.faction:upper() .. " - 100% POSITIVE", 134943, 89.99, 31, "1d 4h" },
        { "World of Warcraft Level 60 " .. m.class .. " - Tier 1 - Epic Mount - " .. m.realm, 136243, 449.00, 17, "3d 12h" },
        { "World of Warcraft Collector's Edition - SEALED - Mini Diablo Pet", 132596, 162.50, 22, "2d 1h" },
        { "WoW Power Leveling 1-60 in 7 days!!! human players no bots", 133784, 99.00, 4, "6d 19h" },
        { "Logitech G15 Gaming Keyboard NEW", 133869, 69.95, 9, "5h 2m" },
        { "Apple iPod nano 2GB Black - BRAND NEW!!!", 132599, 189.00, 25, "13h 40m" },
    }
    for _, s in ipairs(stock) do listings[#listings + 1] = s end
    local filtered = {}
    local ql = q and q:lower() or nil
    for _, l in ipairs(listings) do
        if not ql or ql == "" or l[1]:lower():find(ql, 1, true) or (ql:find("wow") or ql:find("warcraft")) then filtered[#filtered + 1] = l end
    end
    if #filtered == 0 then filtered = listings end
    page[#page + 1] = P { Bd(#filtered .. " items found " .. (q and q ~= "" and ("for " .. q) or "in World of Warcraft") ), size = 12, mb = 4 }
    local tbl = Box { border = "#CCCCCC",
        Box { bg = "#CCCCFF", pad = 3, Row { gap = 4, Box { w = 50, P { Bd("Picture") } }, Box { w = "*", P { Bd("Item Title") } },
              Box { w = 80, P { Bd("Price") } }, Box { w = 50, P { Bd("Bids") } }, Box { w = 70, P { Bd("Time Left") } } } } }
    for i, l in ipairs(filtered) do
        tbl[#tbl + 1] = Box { bg = (i % 2 == 0) and "#EFEFEF" or "#FFFFFF", pad = 4,
            Row { gap = 4,
                Box { w = 50, Img { tex = l[2], w = 40, h = 40 } },
                Box { w = "*", P { A(l[1], "http://cgi.ebay.com/ws/eBayISAPI.dll?ViewItem&item=" .. (4500000000 + seeded(l[1]) % 99999999), { bold = true }) },
                      l[6] and P { "Seller: ", A(m.name:lower() .. "_" .. m.level, "http://www.myspace.com/" .. m.slug), " (" .. (12 + seeded(m.name) % 80) .. ")", size = 10, mt = 2 } or Sp(0) },
                Box { w = 80, P { Bd(("$%.2f"):format(l[3])) } },
                Box { w = 50, P { tostring(l[4]) } },
                Box { w = 70, P { { l[5], color = l[5]:find("h %d+m") and "#CC0000" or "#000000" } } } } }
    end
    page[#page + 1] = tbl
    page[#page + 1] = P { "Copyright © 1995-2005 eBay Inc. All Rights Reserved.", size = 9, align = "center", mt = 10, color = "#555555" }
    return page
end

Web:Register({ "www.ebay.com", "ebay.com", "search.ebay.com", "cgi.ebay.com" }, function(req)
    if req.host == "cgi.ebay.com" then
        return { title = "eBay - Item Ended", bg = "#FFFFFF", face = "verdana", size = 11,
            Img { img = "ebay", w = 150, h = 70, href = "http://www.ebay.com/" }, Sp(10),
            Box { border = "#FFCC00", bg = "#FFFFCC", pad = 10, P { Bd("Bidding has ended on this item.") },
                P { "The winning bidder was ", A("pwnzor_1337", "http://www.myspace.com/pwnzor1337"), " (3). ", A("Back to search results", "http://search.ebay.com/search?q=wow") } } }
    end
    return EbayPage(req)
end)

---------------------------------------------------------------------------------------------------
-- forums.worldofwarcraft.com (2005)
---------------------------------------------------------------------------------------------------
local function Threads(m)
    local gl = m.guildies[1] and m.guildies[1].name or "Gimlir"
    return {
        { "Rogues need a nerf. Seriously.", "Bigswordz", 1204, { { "Bigswordz", "Got stunlocked from 100 to 0. Couldn't do ANYTHING. Blizzard plz." },
            { "Shadowstabz", "l2p. use a trinket." }, { "Bigswordz", "I'm a warrior, I don't HAVE a trinket" }, { "Eyonix", "We're aware of the concerns and are looking at stuns for a future patch." } } },
        { "Where is the Darkmoon Faire?", "Pinkfluff", 88, { { "Pinkfluff", "I can't find it anywhere??" }, { "Thottbot_fan", "it moves between Goldshire and Mulgore. check thottbot" }, { "Pinkfluff", "omg thx!!!" } } },
        { m.name .. " is a ninja looter (" .. m.realm .. ")", "Angryhunter", 431, { { "Angryhunter", m.name .. " rolled Need on the " .. (m.items[1] and m.items[1].name or "Cape") .. " and then left the group. DO NOT GROUP WITH " .. m.name:upper() .. "." },
            { gl, "lol that's not even true, " .. m.name .. " is in my guild and is super nice. stop QQing" }, { "Angryhunter", "/spit" }, { "Nethaera", "Please keep name-and-shame threads off the forums. Locked." } } },
        { "When is the expansion coming out???", "Leetsauce", 2981, { { "Leetsauce", "Need new content. Done MC 50 times." }, { "Tigole", "Soon(tm)." } } },
        { "[Guide] How to get to the Ironforge Airport", "Gnomeslayer", 512, { { "Gnomeslayer", "Step 1: go to the Gates of Ironforge. Step 2: wall-jump... (it's not a real airport)" } } },
        { "Hunter is the most skilled class (discuss)", "Pewpew", 3012, { { "Pewpew", "Topic." }, { "Healbot", "no" } } },
        { m.class .. "s are fine. Read this before posting.", "Drysc", 77, { { "Drysc", "We've seen a lot of threads about " .. m.class .. "s lately. We think they're in a good place." }, { "Everyone", "QQ" } } },
    }
end

local function ForumPage(req)
    local m = Me()
    local threads = Threads(m)
    local tid = req.q and tonumber(req.q.t)
    local page = { title = "World of Warcraft Community Site", bg = "#000000", face = "verdana", size = 11, color = "#E0D0A0",
                   link = "#FFCC33", vlink = "#D4A017", linkU = "hover",
        Box { bg = { grad = { "#3A2410", "#120A04" } }, pad = 10, border = "#5C4420",
            P { Bd("WORLD OF WARCRAFT", { size = 22, face = "times", color = "#FFD100" }), align = "center" },
            P { "Community Forums", align = "center", color = "#C8A060", size = 13, face = "times" } },
        Box { bg = "#1A1208", pad = 4, mb = 8,
            P { A("Forums", "http://forums.worldofwarcraft.com/"), " > ", A("General Discussion", "http://forums.worldofwarcraft.com/"), size = 11 } },
    }
    if tid and threads[tid] then
        local th = threads[tid]
        page.title = th[1] .. " - World of Warcraft Forums"
        page[#page + 1] = P { Bd(th[1], { size = 14, color = "#FFD100" }), mb = 8 }
        for i, post in ipairs(th[4]) do
            local blue = (post[1] == "Eyonix" or post[1] == "Tigole" or post[1] == "Nethaera" or post[1] == "Drysc")
            page[#page + 1] = Row { gap = 0, mb = 4,
                Box { w = 140, bg = "#20160A", pad = 6, border = "#3A2A14",
                    P { Bd(post[1], { color = blue and "#00C0FF" or "#FFD100" }) },
                    P { blue and "Blizzard Poster" or ("Level " .. (40 + seeded(post[1]) % 21)), size = 10, color = "#A08060" } },
                Box { w = "*", bg = "#120C06", pad = 8, border = "#3A2A14",
                    P { "# " .. i .. "  " .. Ago(i), size = 9, color = "#806040", mb = 4 },
                    P { Esc(post[2]), color = blue and "#00C0FF" or "#E0D0A0" } } }
        end
        local saved = Comments("forum" .. tid)
        for i = #saved, 1, -1 do
            local c = saved[i]
            page[#page + 1] = Row { gap = 0, mb = 4,
                Box { w = 140, bg = "#20160A", pad = 6, border = "#3A2A14", P { Bd(c.a or m.name, { color = "#FFD100" }) }, P { "Level " .. m.level, size = 10, color = "#A08060" } },
                Box { w = "*", bg = "#120C06", pad = 8, border = "#3A2A14", P { c.d .. " " .. (c.tm or ""), size = 9, color = "#806040", mb = 4 }, P { Esc(c.t) } } }
        end
        if th[1]:find("Locked") or th[4][#th[4]][2]:find("Locked") then
            page[#page + 1] = P { "This thread has been locked.", color = "#FF4040", mt = 6 }
        else
            page[#page + 1] = P { Bd("Reply:"), mt = 8, mb = 3 }
            page[#page + 1] = { t = "input", id = "reply", multi = true, w = 420, h = 60 }
            page[#page + 1] = Flow { mt = 4, { t = "button", text = "Post Reply", w = 90, onClick = function(ctx)
                local key = "forum" .. tid
                local d = Comments(key)
                local text = tostring(ctx.Value("reply") or ""):gsub("|", "/")
                if text:find("%S") then tinsert(d, 1, { a = m.name, t = text:sub(1, 500), d = Today("short"), tm = date("%I:%M %p") }) end
                ctx.Reload(true) end } }
        end
        return page
    end
    local tbl = Box { border = "#3A2A14",
        Box { bg = "#2A1C0C", pad = 4, Row { Box { w = "*", P { Bd("Subject", { color = "#FFD100" }) } }, Box { w = 120, P { Bd("Author", { color = "#FFD100" }) } },
              Box { w = 60, P { Bd("Replies", { color = "#FFD100" }), align = "right" } } } } }
    for i, th in ipairs(threads) do
        tbl[#tbl + 1] = Box { bg = (i % 2 == 0) and "#140E06" or "#1C140A", pad = 4,
            Row { Box { w = "*", P { A(th[1], "http://forums.worldofwarcraft.com/thread.html?t=" .. i, { bold = true }) } },
                  Box { w = 120, P { th[2] } }, Box { w = 60, P { Comma(th[3] + #Comments("forum" .. i)), align = "right" } } } }
    end
    page[#page + 1] = tbl
    return page
end

Web:Register({ "forums.worldofwarcraft.com", "www.worldofwarcraft.com", "worldofwarcraft.com", "forums.wow-europe.com" }, ForumPage)

---------------------------------------------------------------------------------------------------
-- www.geocities.com/<guild>/  - the guild homepage (est. 2005, under construction forever)
---------------------------------------------------------------------------------------------------
local function GeoPage(req)
    local m = Me()
    local gname = m.guild or (m.name .. "'s Clan")
    local key = "geo_" .. (m.guildSlug or m.slug)
    local hits = Web:Hit(key, 1337)
    local roster = { t = "list", bullet = "»", indent = 18, bulletColor = "#FFFF00" }
    local members = { { name = m.name, level = m.level, class = m.class, rank = m.rank or "Leader" } }
    for i, g in ipairs(m.guildies) do
        if i > 14 then break end
        members[#members + 1] = { name = g.name, level = g.level, class = g.class, rank = g.rank, online = g.online }
    end
    if #members < 3 then
        for _, f in ipairs(m.friends) do members[#members + 1] = { name = f.name, level = f.level, class = f.class, rank = "Member" } end
    end
    for _, g in ipairs(members) do
        roster[#roster + 1] = { A(g.name, "http://www.myspace.com/" .. g.name:lower():gsub("[^%w]", ""), { color = "#00FFFF", bold = true }),
            { " - lvl " .. (g.level or "?") .. " " .. (g.class or "") .. " (" .. (g.rank or "Member") .. ")", color = "#FFFFFF" },
            g.online and { " ONLINE!", color = "#00FF00", bold = true } or "" }
    end
    local gb = Comments(key)
    local book = Box { border = "#FF00FF", bw = 2, pad = 8, w = 520, align = "center", bg = "#000033",
        P { Bd("~ Sign Our Guestbook!!! ~", { color = "#FF00FF", size = 16 }), align = "center", mb = 6 } }
    for _, e in ipairs(gb) do
        book[#book + 1] = P { Bd(e.a, { color = "#FFFF00" }), { " wrote on " .. e.d .. ":", color = "#AAAAAA", size = 11 }, mt = 4 }
        book[#book + 1] = P { Esc(e.t), color = "#FFFFFF", mb = 4 }
        book[#book + 1] = { t = "hr", color = "#333366" }
    end
    book[#book + 1] = Flow { gap = 6, mt = 6, P { "Name:", color = "#FFFFFF" }, { t = "input", id = "gbn", w = 180, h = 20, value = m.name } }
    book[#book + 1] = { t = "input", id = "gbt", multi = true, w = 400, h = 50, mt = 4 }
    book[#book + 1] = Flow { mt = 4, { t = "button", text = "Sign Guestbook!", w = 120, onClick = function(ctx)
        local n = ctx.Value("gbn")
        if AddComment(key, (n ~= "" and n or "Anonymous"):sub(1, 24), ctx.Value("gbt")) then ctx.Reload(true) end end } }
    return {
        title = "~*~ " .. gname .. " Official Homepage ~*~", bgTex = "web_stars", bg = "#000000", face = "comic", size = 14,
        color = "#FFFFFF", link = "#00FFFF", vlink = "#FF00FF", align = "center",
        popup = { url = "http://www.you-are-a-winner.biz/", w = 420, h = 300 },
        { t = "marquee", text = "*** WELCOME TO THE OFFICIAL " .. gname:upper() .. " HOMEPAGE!!! *** WE ARE RECRUITING ALL CLASSES *** MUST HAVE VENT *** NO NINJAS ***",
          face = "times", size = 18, bold = true, color = "#FFFF00", speed = 90, mb = 10 },
        P { Bd("<" .. gname .. ">", { size = 34, color = "#FF0000", face = "times" }), align = "center", blink = false },
        P { "of " .. m.realm .. " (" .. m.faction .. ")", align = "center", color = "#AAAAFF", size = 16, mb = 10 },
        Flow { align = "center", gap = 10, Img { img = "digger", w = 32, h = 32, anim = "digger" }, Img { img = "construction", w = 128, h = 40 },
               Img { img = "digger", w = 32, h = 32, anim = "digger" } },
        P { "This site is under construction! Check back soon!!!", align = "center", color = "#FF9900", size = 12, mt = 4, blink = true },
        Sp(10),
        Box { w = 520, align = "center", border = "#00FFFF", pad = 10, bg = "#000022",
            P { Bd("Guild News", { color = "#00FFFF", size = 18 }), align = "center", mb = 6 },
            P { Img and "", Bd(Today("short") .. ": ", { color = "#FFFF00" }), { "Welcome to our new website!!! " .. m.name .. " made it in Notepad. pls dont steal the graphics", color = "#FFFFFF" }, align = "left", size = 13, mb = 4 },
            P { Bd(Ago(6) .. ": ", { color = "#FFFF00" }), { "We killed Hogger!!! (finally) GG everyone. Screenshots coming soon", color = "#FFFFFF" }, align = "left", size = 13, mb = 4 },
            P { Bd(Ago(13) .. ": ", { color = "#FFFF00" }), { "Raid on Deadmines this saturday 7pm server. Bring potions. NO AFK", color = "#FFFFFF" }, align = "left", size = 13 },
        },
        Sp(12),
        Box { w = 520, align = "center", border = "#FF0000", pad = 10, bg = "#220000",
            P { Bd("Our Members", { color = "#FF6666", size = 18 }), align = "center", mb = 6 },
            roster,
        },
        Sp(12),
        book,
        Sp(14),
        P { "You are visitor #", align = "center", color = "#FFFFFF", size = 12 },
        { t = "counter", value = hits, digits = 7, align = "center", mt = 2 },
        Sp(10),
        Flow { align = "center", gap = 6, Img { img = "badge_ie", w = 88, h = 31, href = "http://www.microsoft.com/ie" }, Img { img = "badge_800", w = 88, h = 31 },
               Img { img = "badge_notepad", w = 88, h = 31 }, Img { img = "badge_ns", w = 88, h = 31, href = "http://www.netscape.com/" } },
        P { "[ ", A("<< Prev", "http://www.geocities.com/"), " | ", A("WoW Guilds WebRing", "http://www.google.com/search?q=wow+guilds+webring"), " | ",
            A("Next >>", "http://www.geocities.com/"), " ]", align = "center", size = 12, mt = 8 },
        P { "Best viewed in Internet Explorer 6 at 800x600. Get ", A("Internet Explorer", "http://www.microsoft.com/ie"), " now!", align = "center", size = 10, mt = 6, color = "#888888" },
    }
end

Web:Register({ "www.geocities.com", "geocities.com" }, function(req)
    local m = Me()
    local p = req.path or "/"
    local slug = p:match("^/([%w_%-]+)")
    if slug then return GeoPage(req) end
    return { title = "Yahoo! GeoCities: Get a web site with easy-to-use site building tools.", bg = "#FFFFFF", face = "arial", size = 13,
        P { Bd("Yahoo! GeoCities", { size = 24, color = "#7B0099" }), mb = 8 },
        P { "Build your own web site! Free web hosting with 15 MB of space." },
        Sp(10),
        P { "Featured site: ", A("www.geocities.com/" .. (m.guildSlug or m.slug) .. "/", "http://www.geocities.com/" .. (m.guildSlug or m.slug) .. "/") } }
end)

---------------------------------------------------------------------------------------------------
-- the pop-up: you are the 1,000,000th visitor!
---------------------------------------------------------------------------------------------------
Web:Register({ "www.you-are-a-winner.biz", "you-are-a-winner.biz" }, function(req)
    local m = Me()
    if req.path == "/claim" then
        return { title = "CLAIM YOUR PRIZE", bg = "#FFFF00", face = "arial", size = 14, align = "center",
            Sp(10), P { Bd("SORRY!", { size = 30, color = "#FF0000" }), align = "center" },
            P { "This offer has expired. You were visitor #1,000,001.", align = "center", mt = 6 },
            P { "Better luck next time, " .. m.name .. "!", align = "center", mt = 6 },
            Sp(10), P { A("Click here for a FREE smiley pack!!!", "http://www.google.com/search?q=free+smileys"), align = "center" } }
    end
    return { title = "!!! CONGRATULATIONS !!!", bg = "#000080", face = "arial", size = 14, color = "#FFFFFF", align = "center", margin = 4,
        { t = "marquee", text = "$$$ WINNER WINNER WINNER $$$ YOU HAVE BEEN SELECTED $$$ ACT NOW $$$", size = 14, bold = true, color = "#FFFF00", bg = "#FF0000", speed = 120 },
        Sp(8),
        P { Bd("CONGRATULATIONS!!!", { size = 26, color = "#FFFF00" }), align = "center", blink = true },
        P { "You are the ", Bd("1,000,000th", { color = "#00FF00" }), " visitor!", align = "center", size = 16, mt = 4 },
        P { m.name .. ", you have WON a FREE ", Bd("iPod nano", { color = "#FF99FF" }), "!!!", align = "center", mt = 6 },
        Sp(10),
        Flow { align = "center", { t = "button", text = "CLICK HERE!", w = 140, h = 30, bold = true, size = 13, onClick = function(ctx) ctx.Go("http://www.you-are-a-winner.biz/claim") end } },
        Sp(8),
        P { "*No purchase necessary. Offer void in Azeroth.", size = 9, color = "#AAAAFF", align = "center" },
    }
end)

---------------------------------------------------------------------------------------------------
-- a few small classics (so links rarely dead-end)
---------------------------------------------------------------------------------------------------
Web:Register({ "www.newgrounds.com", "newgrounds.com" }, function(req)
    local m = Me()
    return { title = "Newgrounds.com - Everything, By Everyone.", bg = "#1E1E1E", face = "verdana", size = 11, color = "#CCCCCC", link = "#FFCC00", vlink = "#FF9900",
        Box { bg = "#333333", pad = 8, P { Bd("NEWGROUNDS", { size = 26, color = "#FF6600", face = "arial" }), "  ", { "Everything, By Everyone.", color = "#999999" } } },
        Sp(8),
        Box { border = "#FF6600", pad = 8, P { Bd("Today's Top Flash", { color = "#FFCC00", size = 13 }), mb = 6 },
            { t = "list", bullet = "»", indent = 16,
              { A("Leeroy Jenkins: The Movie", "http://www.newgrounds.com/portal") , " - score 4.21/5" },
              { A("Badger Badger Badger (Gnome Remix)", "http://www.newgrounds.com/portal"), " - score 3.89/5" },
              { A("Numa Numa Murloc", "http://www.newgrounds.com/portal"), " - score 3.77/5" },
              { A(m.name .. " vs. Hogger (STICK FIGHT)", "http://www.newgrounds.com/portal"), " - score 4.66/5 ", { "NEW!", color = "#FF0000", bold = true } },
              { A("Alien Hominid", "http://www.newgrounds.com/portal"), " - score 4.50/5" } } },
        P { "Flash Player 7 required.", size = 10, color = "#777777", mt = 8 } }
end)

Web:Register({ "www.microsoft.com", "microsoft.com", "windowsupdate.microsoft.com", "www.windowsmedia.com",
               "www.windowsmarketplace.com", "support.microsoft.com", "update.microsoft.com", "www.windowsupdate.com" }, function(req)
    if req.host:find("update") then
        return { title = "Microsoft Windows Update", bg = "#FFFFFF", face = "tahoma", size = 11,
            Box { bg = { grad = { "#3A6EA5", "#0A246A" }, dir = "HORIZONTAL" }, pad = 10, P { Bd("Windows Update", { color = "#FFFFFF", size = 18, face = "trebuchet" }) } },
            Sp(10), P { Bd("Welcome to Windows Update", { size = 14 }), mb = 6 },
            P { "Get the latest updates available for your computer's operating system, software, and hardware." },
            Sp(8), Box { bg = "#FFFFE1", border = "#C0C0C0", pad = 8,
                P { Bd("Windows XP Service Pack 2"), " is already installed. Your computer is up to date." },
                P { "Security Update for Internet Explorer 6 for Windows XP (KB896727)", color = "#555555", mt = 4 } } }
    end
    return { title = "Microsoft Corporation", bg = "#FFFFFF", face = "verdana", size = 11,
        Box { bg = "#003399", pad = 8, P { Bd("Microsoft", { color = "#FFFFFF", size = 20, face = "arial" }) } },
        Sp(8), P { Bd("Internet Explorer 6 Service Pack 2", { size = 13 }), mb = 4 },
        P { "Pop-up Blocker, Information Bar and Add-on Manager help keep you safer while you browse the Web." },
        P { A("Windows Update", "http://windowsupdate.microsoft.com/"), " | ", A("MSN.com", "http://www.msn.com/"), mt = 8 } }
end)

---------------------------------------------------------------------------------------------------
-- the search index (Google). Keys are matched lower-case.
---------------------------------------------------------------------------------------------------
local function idx(e) Web:AddSearch(e) end
local M = function() return Me() end
idx({ url = "http://www.msn.com/", title = "MSN.com", text = "MSN.com: Hotmail, Messenger, news, weather, horoscopes, money and more.", keys = "msn news weather horoscope hotmail" })
idx({ url = "http://www.myspace.com/", title = "MySpace.com - a place for friends", text = "MySpace is an online community that lets you meet your friends' friends. Create a private community on MySpace and you can share photos, journals and interests.", keys = "myspace friends social profile layouts music tom" })
idx({ url = "http://www.myspace.com/tom", title = "Tom's MySpace page", text = "Tom is in your extended network. Tom has 45,619,883 friends.", keys = "tom myspace founder friend" })
idx({ url = "http://www.thottbot.com/", title = "Thottbot: World of Warcraft", text = "Thottbot World of Warcraft database: items, quests, NPCs, maps and comments.", keys = "thottbot wow world of warcraft database items quests drop deadmines hogger mankrik" })
idx({ url = "http://www.hotmail.com/", title = "MSN Hotmail", text = "Sign in to MSN Hotmail with your .NET Passport. Free e-mail with 250 MB of storage.", keys = "hotmail mail email e-mail msn passport" })
idx({ url = "http://www.ebay.com/", title = "eBay - The World's Online Marketplace", text = "Buy and sell electronics, cars, clothing, collectibles, sporting goods, digital cameras, and everything else on eBay.", keys = "ebay auction buy sell gold wow ipod" })
idx({ url = "http://forums.worldofwarcraft.com/", title = "World of Warcraft Community Site - Forums", text = "Official World of Warcraft forums. General discussion, class forums, realm forums.", keys = "wow world of warcraft forums blizzard rogue nerf darkmoon faire expansion" })
idx({ url = "http://www.google.com/", title = "Google", text = "Searching 8,058,044,651 web pages.", keys = "google search" })
idx({ url = "http://www.newgrounds.com/", title = "Newgrounds.com - Everything, By Everyone.", text = "Flash games and movies. Leeroy Jenkins, Badger Badger Badger, Numa Numa.", keys = "newgrounds flash games movies leeroy jenkins numa badger" })
idx({ url = "http://windowsupdate.microsoft.com/", title = "Microsoft Windows Update", text = "Get the latest updates for Windows XP. Service Pack 2.", keys = "windows update xp sp2 service pack microsoft" })
idx({ url = "http://www.myspace.com/taurenchieftains", title = "Tauren Chieftains on MySpace Music", text = "Tauren Chieftains - Power of the Horde. World Tour 2005.", keys = "tauren chieftains band music power of the horde" })
-- personal entries (keys built at search time)
Web:AddSearch({ url = "http://www.myspace.com/", title = "MySpace profile", text = "", boost = 2,
    keys = function() local m = M(); return m.name .. " myspace profile " .. m.class .. " " .. m.race end })
local personal = Web.index[#Web.index]
Web:AddSearch({ url = "http://www.geocities.com/", title = "Guild homepage", text = "", boost = 1,
    keys = function() local m = M(); return (m.guild or "") .. " guild homepage recruiting " .. m.realm .. " " .. m.name end })
local guildEntry = Web.index[#Web.index]
Web:AddSearch({ url = "http://www.msn.com/", title = "Local Hero", text = "", boost = 1,
    keys = function() local m = M(); return m.name .. " local hero level news " .. m.zone end })
local newsEntry = Web.index[#Web.index]

-- refresh the personal entries' titles / urls before every search
local origSearch = Web.Search
function Web:Search(q)
    local m = Me()
    personal.url = "http://www.myspace.com/" .. m.slug
    personal.title = "MySpace.com - " .. m.name .. " - " .. (18 + m.level % 9) .. " - " .. m.Sex .. " - " .. m.zone .. " - www.myspace.com/" .. m.slug
    personal.text = m.name .. " is in your extended network. " .. m.name .. "'s Interests: raiding, " .. m.class:lower() .. " stuff. Mood: determined."
    guildEntry.url = "http://www.geocities.com/" .. (m.guildSlug or m.slug) .. "/"
    guildEntry.title = "~*~ " .. (m.guild or (m.name .. "'s Clan")) .. " Official Homepage ~*~"
    guildEntry.text = "Welcome to the official " .. (m.guild or (m.name .. "'s Clan")) .. " homepage! " .. m.realm .. " (" .. m.faction .. "). We are recruiting all classes. Must have vent."
    newsEntry.title = "MSN.com - Local Hero " .. m.name .. " Reaches Level " .. m.level
    newsEntry.text = m.race .. " " .. m.class:lower() .. " celebrates milestone in " .. m.zone .. "; friends say ..."
    return origSearch(self, q)
end
