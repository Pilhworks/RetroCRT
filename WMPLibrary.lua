--[[ RetroCRT - WMPLibrary.lua
     The Windows Media Player song list. EDIT THIS FILE to add your own music.

     Why not Spotify? A WoW add-on runs in a sandbox: no network, no other programs, no access to
     the PC's audio, and it cannot even list the files in a folder. So Windows Media Player plays
     exactly two kinds of music:
       1. the game's own soundtrack (below: real classic-era music files of the game client, played
          by FileDataID - nothing to install), and
       2. your own MP3 / OGG files that you copy into the add-on's "My Music" folder and list here.

     Adding your own songs
       1. Copy the file into  World of Warcraft\_forever_\Interface\AddOns\RetroCRT\My Music\
          (MP3 or OGG Vorbis; keep the name simple, e.g. "daft_punk_one_more_time.mp3").
       2. Add one line to the MY MUSIC list at the bottom of this file, e.g.
            { title = "One More Time", artist = "Daft Punk", album = "Discovery", genre = "House", file = "daft_punk_one_more_time.mp3", length = 320 },
          file   = the name inside "My Music" (or a full path starting with Interface\\AddOns\\...)
          length = song length in seconds (optional; shown in the playlist and used as a fallback
                   for "song finished" - the player learns the real length after one play)
          bpm    = optional tempo; the visualizations pulse at it for your songs
       3. RESTART the game client (not just /reload): WoW only sees files that existed when it started.
          Edits to this list alone only need a /reload.
     A missing / misspelled file never breaks anything: the player shows "cannot play the file"
     and moves on to the next song.

     Soundtrack: Blizzard Entertainment's music (FileDataIDs from the community listfile, lengths
     measured from the files themselves) - played straight from the game's data, nothing copied.
     This file loads after WMP.lua; both share ns.WMPLibrary (WMP.lua reads it when it first opens). ]]

local ADDON, ns = ...
ns.WMPLibrary = ns.WMPLibrary or {}
local L = ns.WMPLibrary

local WOW = "World of Warcraft"
local BLIZZ = "Blizzard Entertainment"

---------------------------------------------------------------------------------------------------
-- THE GAME'S SOUNDTRACK (classic-era music files; fid = FileDataID, length in seconds)
---------------------------------------------------------------------------------------------------
L.soundtrack = {
    { fid = 53223, title = "Legends of Azeroth (Main Theme)", artist = "Jason Hayes", album = WOW .. ": Main Title", genre = "Orchestral", length = 161.280 },
    -- cities
    { fid = 53211, title = "Stormwind (Intro)",       artist = BLIZZ, album = WOW .. ": Cities", genre = "Orchestral", length = 66.743 },
    { fid = 53202, title = "Stormwind 1",             artist = BLIZZ, album = WOW .. ": Cities", genre = "Orchestral", length = 54.805 },
    { fid = 53203, title = "Stormwind 2",             artist = BLIZZ, album = WOW .. ": Cities", genre = "Orchestral", length = 35.553 },
    { fid = 53204, title = "Stormwind 3",             artist = BLIZZ, album = WOW .. ": Cities", genre = "Orchestral", length = 69.904 },
    { fid = 53205, title = "Stormwind 4",             artist = BLIZZ, album = WOW .. ": Cities", genre = "Orchestral", length = 62.302 },
    { fid = 53191, title = "Ironforge (Intro)",       artist = BLIZZ, album = WOW .. ": Cities", genre = "Orchestral", length = 86.152 },
    { fid = 53192, title = "Ironforge 1",             artist = BLIZZ, album = WOW .. ": Cities", genre = "Orchestral", length = 123.402 },
    { fid = 53194, title = "Ironforge 3",             artist = "Glenn Stafford", album = WOW .. ": Cities", genre = "Orchestral", length = 81.189 },
    { fid = 53195, title = "Ironforge 4",             artist = BLIZZ, album = WOW .. ": Cities", genre = "Orchestral", length = 70.269 },
    { fid = 53189, title = "Gnomeregan",              artist = BLIZZ, album = WOW .. ": Cities", genre = "Orchestral", length = 64.549 },
    { fid = 53183, title = "Darnassus (Intro)",       artist = BLIZZ, album = WOW .. ": Cities", genre = "Ambient",    length = 39.915 },
    { fid = 53184, title = "Darnassus 1",             artist = BLIZZ, album = WOW .. ": Cities", genre = "Ambient",    length = 85.002 },
    { fid = 53185, title = "Darnassus 2",             artist = BLIZZ, album = WOW .. ": Cities", genre = "Ambient",    length = 69.486 },
    { fid = 53198, title = "Orgrimmar 1",             artist = BLIZZ, album = WOW .. ": Cities", genre = "Tribal",     length = 68.885 },
    { fid = 53200, title = "Orgrimmar 2",             artist = BLIZZ, album = WOW .. ": Cities", genre = "Tribal",     length = 62.328 },
    { fid = 53212, title = "Thunder Bluff (Intro)",   artist = BLIZZ, album = WOW .. ": Cities", genre = "Tribal",     length = 46.080 },
    { fid = 53213, title = "Thunder Bluff 1",         artist = BLIZZ, album = WOW .. ": Cities", genre = "Tribal",     length = 117.473 },
    { fid = 53214, title = "Thunder Bluff 2",         artist = BLIZZ, album = WOW .. ": Cities", genre = "Tribal",     length = 116.323 },
    { fid = 53219, title = "Undercity (Intro)",       artist = BLIZZ, album = WOW .. ": Cities", genre = "Dark Ambient", length = 28.839 },
    { fid = 53216, title = "Undercity 1",             artist = BLIZZ, album = WOW .. ": Cities", genre = "Dark Ambient", length = 67.030 },
    { fid = 53217, title = "Undercity 2",             artist = BLIZZ, album = WOW .. ": Cities", genre = "Dark Ambient", length = 85.629 },
    -- zones
    { fid = 53492, title = "Elwynn Forest (Day 1)",   artist = BLIZZ, album = WOW .. ": Zones", genre = "Orchestral", length = 55.693 },
    { fid = 53493, title = "Elwynn Forest (Day 2)",   artist = BLIZZ, album = WOW .. ": Zones", genre = "Orchestral", length = 72.516 },
    { fid = 53494, title = "Elwynn Forest (Day 3)",   artist = BLIZZ, album = WOW .. ": Zones", genre = "Orchestral", length = 64.705 },
    { fid = 53495, title = "Elwynn Forest (Night)",   artist = BLIZZ, album = WOW .. ": Zones", genre = "Ambient",    length = 53.185 },
    { fid = 53486, title = "Duskwood (Day 1)",        artist = BLIZZ, album = WOW .. ": Zones", genre = "Dark Ambient", length = 70.740 },
    { fid = 53487, title = "Duskwood (Day 2)",        artist = BLIZZ, album = WOW .. ": Zones", genre = "Dark Ambient", length = 72.150 },
    { fid = 53577, title = "Dun Morogh (Day 1)",      artist = BLIZZ, album = WOW .. ": Zones", genre = "Orchestral", length = 120.111 },
    { fid = 53578, title = "Dun Morogh (Day 2)",      artist = BLIZZ, album = WOW .. ": Zones", genre = "Orchestral", length = 66.978 },
    { fid = 53299, title = "The Barrens (Day 1)",     artist = BLIZZ, album = WOW .. ": Zones", genre = "Tribal",     length = 64.131 },
    { fid = 53300, title = "The Barrens (Day 2)",     artist = BLIZZ, album = WOW .. ": Zones", genre = "Tribal",     length = 64.183 },
    { fid = 53680, title = "Mulgore (Day 1)",         artist = BLIZZ, album = WOW .. ": Zones", genre = "Tribal",     length = 53.760 },
    { fid = 53681, title = "Mulgore (Day 2)",         artist = BLIZZ, album = WOW .. ": Zones", genre = "Tribal",     length = 76.539 },
    { fid = 53453, title = "Ashenvale (Enchanted Forest 1)", artist = BLIZZ, album = WOW .. ": Zones", genre = "Ambient", length = 49.946 },
    { fid = 53454, title = "Ashenvale (Enchanted Forest 2)", artist = BLIZZ, album = WOW .. ": Zones", genre = "Ambient", length = 67.004 },
    { fid = 53541, title = "Stranglethorn Vale (Day 1)", artist = BLIZZ, album = WOW .. ": Zones", genre = "Tribal",  length = 46.132 },
    { fid = 53542, title = "Stranglethorn Vale (Day 2)", artist = BLIZZ, album = WOW .. ": Zones", genre = "Tribal",  length = 98.717 },
    { fid = 53432, title = "Tanaris (Day 1)",         artist = BLIZZ, album = WOW .. ": Zones", genre = "World",      length = 65.724 },
    { fid = 53433, title = "Tanaris (Day 2)",         artist = BLIZZ, album = WOW .. ": Zones", genre = "World",      length = 81.032 },
    { fid = 53695, title = "Swamp of Sorrows",        artist = BLIZZ, album = WOW .. ": Zones", genre = "Dark Ambient", length = 97.176 },
    { fid = 53812, title = "Burning Steppes",         artist = BLIZZ, album = WOW .. ": Zones", genre = "Orchestral", length = 72.882 },
    { fid = 53426, title = "Plaguelands",             artist = BLIZZ, album = WOW .. ": Zones", genre = "Dark Ambient", length = 54.700 },
    -- taverns and musical moments
    { fid = 53737, title = "Tavern (Alliance) 1",     artist = BLIZZ, album = WOW .. ": Taverns", genre = "Folk", length = 47.438 },
    { fid = 53738, title = "Tavern (Alliance) 2",     artist = BLIZZ, album = WOW .. ": Taverns", genre = "Folk", length = 51.435 },
    { fid = 53744, title = "Tavern (Horde) 1",        artist = BLIZZ, album = WOW .. ": Taverns", genre = "Folk", length = 48.457 },
    { fid = 53745, title = "Tavern (Horde) 2",        artist = BLIZZ, album = WOW .. ": Taverns", genre = "Folk", length = 39.340 },
    { fid = 53256, title = "Darkmoon Faire",          artist = BLIZZ, album = WOW .. ": Taverns", genre = "Folk", length = 28.578 },
    { fid = 53224, title = "Angelic",                 artist = BLIZZ, album = WOW .. ": Musical Moments", genre = "Ambient", length = 47.909 },
    { fid = 53234, title = "Haunted",                 artist = BLIZZ, album = WOW .. ": Musical Moments", genre = "Dark Ambient", length = 62.093 },
    { fid = 53240, title = "Mystery",                 artist = BLIZZ, album = WOW .. ": Musical Moments", genre = "Ambient", length = 60.787 },
    { fid = 53254, title = "Zul'Gurub Voodoo",        artist = BLIZZ, album = WOW .. ": Musical Moments", genre = "Tribal", length = 84.323 },
}

---------------------------------------------------------------------------------------------------
-- MY MUSIC - your own files in Interface\AddOns\RetroCRT\My Music\ (see the top of this file).
-- Remove the "--" in front of a line to use it. One song per line; commas at the end matter.
---------------------------------------------------------------------------------------------------
L.music = {
    -- { title = "One More Time", artist = "Daft Punk", album = "Discovery", genre = "House", file = "daft_punk_one_more_time.mp3", length = 320, bpm = 123 },
    -- { title = "Clocks", artist = "Coldplay", album = "A Rush of Blood to the Head", genre = "Rock", file = "clocks.ogg", length = 307 },
    -- { title = "My Song", artist = "Me", file = "Interface\\AddOns\\RetroCRT\\My Music\\my_song.mp3" },
}
