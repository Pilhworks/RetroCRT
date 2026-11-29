--[[ RetroCRT - MsnSound.lua
     The old MSN Messenger "new message" sound on incoming whispers (CHAT_MSG_WHISPER,
     CHAT_MSG_BN_WHISPER), like a chat window popping up on the desktop next to the game.
     Setting db.msnSound (MSN WHISPER, SYSTEM group; it also mutes the other MSN sounds); needs
     db.enabled, and db.sound via ns.PlaySound. Plays even while the monitor is off or in power
     saving (the speakers are still on). A burst of whispers plays it at most once per MIN_GAP s.

     Owned by the MSN module: once MSNChat.lua is loaded (ns.MSNChat.ready) it decides - one sound
     per incoming message, none while you are typing in that conversation, the nudge sound for
     nudges - and calls MsnSound:Play(). This file's own listener only covers the case where the
     conversation module is missing. The event payload is never read here (chat values can be
     secret on this engine).

     Sound: Media/msn_message.ogg = MSN Messenger's type.wav (its "New message" event; Microsoft's
     sound, kept for personal use - do not redistribute it). Taken from the msn-type.wav in the npm
     package nodebb-plugin-soundpack-vintage-im 0.1.0 (8-bit 22.05 kHz mono, 0.66 s), DC removed,
     normalised to -3 dBFS, 4 ms fades, written as OGG Vorbis (tools/build_msn_assets.py).
     Test in game: whisper yourself (/w <your name> hi). ]]

local ADDON, ns = ...

local MIN_GAP = 1.0   -- s

local MsnSound = {}
ns.MsnSound = MsnSound

local last = -math.huge

-- force = ignore the setting and the gap (testing)
function MsnSound:Play(force)
    local db = ns.db
    if not force and not (db and db.enabled and db.msnSound) then return false end
    local now = GetTime()
    if not force and now - last < MIN_GAP then return false end
    last = now
    ns.PlaySound("msn_message")
    return true
end

local WHISPER_EVENTS = { CHAT_MSG_WHISPER = true, CHAT_MSG_BN_WHISPER = true }
local events = CreateFrame("Frame")
for e in pairs(WHISPER_EVENTS) do
    pcall(events.RegisterEvent, events, e)
end
events:SetScript("OnEvent", function(_, event)   -- payload deliberately unread (may be secret values)
    if ns.MSNChat and ns.MSNChat.ready then return end   -- MSNChat.lua plays it (no double sounds)
    if WHISPER_EVENTS[event] then MsnSound:Play() end
end)
