-- Tests for History.lua: cleaning, GM-only edits, the H1 wire format,
-- newest wins, facts, and the guild charter.
--   cd tools && node run-lua.js test-history.lua
local now, clock = 1800000000, 100
local events = {}
_G.GetServerTime = function() return now end
_G.GetTime = function() return clock end
_G.IsInGuild = function() return true end
local gm = true
_G.IsGuildLeader = function() return gm end
_G.UnitName = function() return "Gwen" end
_G.C_Timer = { After = function() end }
_G.wipe = function(t) for k in pairs(t) do t[k] = nil end return t end

local g = { name = "XP Fellowship", audit = {} }
local ns = {
    On = function(event, fn) events[event] = fn end,
    Safe = function(v) return v end,
    GuildData = function() return g end,
    Recruit = { Cut = function(text, max) return text:sub(1, max) end },
    Roster = { members = { {}, {}, {} } },
    db = {},
}
assert(loadfile("../GuildGatekeeper/History.lua"))("GuildGatekeeper", ns)
local H = ns.History

local pass = 0
local function check(label, cond)
    if not cond then error("FAIL " .. label, 2) end
    pass = pass + 1
end

-- Cleaning.
check("line: no wire or escape characters", H.Line("  March~2005^|cff\n ", 40) == "March2005cff")
check("line: capped", #H.Line(("x"):rep(80), 40) == 40)
check("story keeps line breaks, at most a blank line", H.Story("One\r\n\r\n\r\n\r\nTwo\tthree~|^") == "One\n\nTwo three")
check("story capped", #H.Story(("y"):rep(3000)) == H.STORY_MAX)
check("story keeps letters like z", H.Story("zebra") == "zebra")

-- Only the Guild Master edits; every change is newer.
local changes = 0
H.onChange = function() changes = changes + 1 end
check("GM saves", H.Set("March 2005", "Gwen, Ric", "We met in Westfall.\nThen Deadmines;\nthen more."))
local h = H.Get()
check("stored and cleaned", h.founded == "March 2005" and h.founders == "Gwen, Ric" and h.by == "Gwen" and h.ts == now)
check("change announced", changes == 1)
check("second save gets a later ts", H.Set("March 2005", "Gwen", "") and H.Get().ts == now + 1)
gm = false
check("others can't save", not H.Set("x", "y", "z") and H.Get().founders == "Gwen")
gm = true
H.Set("March 2005", "Gwen, Ric", "We met in Westfall.\nThen Deadmines;\nthen more.")

-- Wire format.
local enc = H.Encode(H.Get())
check("encode", enc == ("%d~March 2005~Gwen, Ric~We met in Westfall.^Then Deadmines;^then more."):format(now + 2))
local dec = H.Decode(enc)
check("decode round trip", dec and dec.story == "We met in Westfall.\nThen Deadmines;\nthen more." and dec.ts == now + 2)
check("decode: future ts", H.Decode(("%d~a~b~c"):format(now + 90000)) == nil)
check("decode: junk", H.Decode("x~a~b~c") == nil and H.Decode("1~a~b") == nil and H.Decode(nil) == nil)

-- A long story splits into pieces that fit and come back together.
H.Set("2005", ("F"):rep(300), ("Story é line.\n"):rep(140))
local msgs = H.Messages()
local fits = #msgs > 5
for _, m in ipairs(msgs) do fits = fits and #m <= 255 end
check("long story: several messages, each <= 255 bytes", fits)
local sent = H.Get()
g.history = nil
local gmEntry = { guid = "Player-1-GM", name = "Gwen-Realm" }
local ok
for i = #msgs, 1, -1 do ok = H.Receive(msgs[i], gmEntry, gmEntry.name) end   -- out of order
check("reassembled and kept", ok and H.Get().story == sent.story and H.Get().founders == sent.founders)
check("sender remembered without realm", H.Get().by == "Gwen")
local again
for i = 1, #msgs do again = H.Receive(msgs[i], gmEntry, "Gwen") end
check("same copy again: not newer, not kept", again == false)
local old = H.Get().ts
local stale = ("GH1;1;1;1;%d~old~x~y"):format(old - 5)
check("older copy ignored", not H.Receive(stale, gmEntry, "Gwen") and H.Get().founded == "2005")
check("bad pieces refused", not H.Receive("GH1;1;1;15;x", gmEntry) and not H.Receive("GH1;1;2;1;x", gmEntry)
    and not H.Receive("GH1;1;1;1;1~a|b~c~d", gmEntry))

-- Expired pieces are dropped.
check("first piece waits", not H.Receive(msgs[1], gmEntry))
clock = clock + 31
for i = 2, #msgs do ok = H.Receive(msgs[i], gmEntry) end
check("after 30 s the first piece is gone", not ok)

-- Facts.
g.firstSeen = now - 1000
g.audit = { { kind = "promote", ts = now - 5000 }, { kind = "join", ts = now - 4000 }, { kind = "join", ts = now - 3000 } }
local f = H.Facts()
check("facts", f.members == 3 and f.firstJoin == now - 4000 and f.firstSeen == now - 5000)
g.firstSeen = nil
events.PLAYER_GUILD_UPDATE()
check("first seen noted once", g.firstSeen == now)
now = now + 50
events.PLAYER_GUILD_UPDATE()
check("first seen kept", g.firstSeen == now - 50)

-- Guild charter.
_G.GetPetitionInfo = function() return "guild", "XP Fellowship", "body", 9, "Gwen-Realm", true, 4 end
local signers = { "Ric", "Gwen", "Tom-Other" }
_G.GetNumPetitionNames = function() return #signers end
_G.GetPetitionNameInfo = function(i) return signers[i] end
events.PETITION_SHOW()
local names = H.CharterNames()
check("charter: originator first, no duplicates, no realms", names and #names == 3 and names[1] == "Gwen"
    and names[2] == "Ric" and names[3] == "Tom")
g.name = "Other Guild"
check("charter for another guild not offered", H.CharterNames() == nil)
_G.GetPetitionInfo = function() return "arena", "Team", "", 2, "X", false, 1 end
events.PETITION_SHOW()
check("non-guild petitions ignored", ns.db.charter.guild == "XP Fellowship")

print(("all %d checks passed"):format(pass))
