-- Offline test for Alts.lua + Roster.Filter with stubbed WoW APIs.
--   cd tools && node run-lua.js test-alts.lua
local function stub(name, value) _G[name] = value end
stub("Enum", { ClubMemberPresence = { Offline = 3 } })
stub("C_Timer", { After = function() end, NewTimer = function() return { Cancel = function() end } end })
stub("GetServerTime", function() return 1000 end)
stub("GetTime", function() return 0 end)
stub("UnitGUID", function() return "Player-me" end)
stub("IsInGuild", function() return true end)
local isGM = true
stub("IsGuildLeader", function() return isGM end)
stub("CanGuildPromote", function() return false end)
local rankNames = { "Guild Master", "Pastor", "Officer", "Member" }
stub("GuildControlGetNumRanks", function() return #rankNames end)
stub("GuildControlGetRankName", function(i) return rankNames[i] end)
stub("strtrim", function(s) return (s:gsub("^%s+", ""):gsub("%s+$", "")) end)
stub("wipe", function(t) for k in pairs(t) do t[k] = nil end return t end)

local g = { links = {}, members = {} }
local ns = {
    On = function() end,
    Safe = function(v) return v end,
    IsSecret = function() return false end,
    GuildData = function() return g end,
}
assert(loadfile("../GuildGatekeeper/Roster.lua"))("GuildGatekeeper", ns)
assert(loadfile("../GuildGatekeeper/Alts.lua"))("GuildGatekeeper", ns)
local Roster, Alts = ns.Roster, ns.Alts

-- Roster of five members, already sorted.
local function member(guid, name, online)
    local e = { guid = guid, name = name, rankName = "Member", zone = "", note = "", officerNote = "",
                professions = "", online = online ~= false, hoursOffline = 0 }
    Roster.UpdateSearchText(e)
    return e
end
local A, B, C, D, E = member("A", "Alpha"), member("B", "Bravo"), member("C", "Charlie", false),
    member("D", "Delta"), member("E", "Echo")
Roster.members = { A, B, C, D, E }
Roster.byGUID = { A = A, B = B, C = C, D = D, E = E }
local function annotate() Alts.Annotate(Roster.members, Roster.byGUID) end
local function names(list)
    local t = {}
    for _, e in ipairs(list) do t[#t + 1] = (e.indent and ">" or "") .. e.name end
    return table.concat(t, ",")
end
local pass = 0
local function check(label, got, want)
    if got ~= want then error(("FAIL %s: got %s, want %s"):format(label, tostring(got), tostring(want)), 2) end
    pass = pass + 1
end

-- Link B and C as alts of A.
check("link B->A", Alts.Link("B", "A"), true)
check("link C->A", Alts.Link("C", "A"), true)
annotate()
check("grouped order", names(Roster.Filter({ text = "" })), "Alpha,>Bravo,>Charlie,Delta,Echo")
check("alt count", A.altCount, 2)
check("mains only", names(Roster.Filter({ text = "", mainsOnly = true })), "Alpha,Delta,Echo")
E.declaredMain = "D"   -- Echo says it's Delta's alt (no officer link)
check("mains only hides declared alts", names(Roster.Filter({ text = "", mainsOnly = true })), "Alpha,Delta")
E.declaredMain = nil
check("search finds alt via main name", names(Roster.Filter({ text = "alpha" })), "Alpha,>Bravo,>Charlie")
check("online only drops offline alt", names(Roster.Filter({ text = "", onlineOnly = true })), "Alpha,>Bravo,Delta,Echo")
check("alt shown alone when main filtered", names(Roster.Filter({ text = "bravo" })), "Bravo")

-- Rank and class filters (sets; nil = everyone).
A.rankOrder, B.rankOrder, C.rankOrder, D.rankOrder, E.rankOrder = 1, 5, 5, 3, 5
A.classFile, B.classFile, C.classFile, D.classFile, E.classFile = "HUNTER", "MAGE", "HUNTER", "MAGE", "PALADIN"
check("rank filter", names(Roster.Filter({ text = "", ranks = { [5] = true } })), "Bravo,Charlie,Echo")
check("rank filter keeps alts under a shown main", names(Roster.Filter({ text = "", ranks = { [1] = true, [5] = true } })),
    "Alpha,>Bravo,>Charlie,Echo")
check("class filter", names(Roster.Filter({ text = "", classes = { MAGE = true } })), "Bravo,Delta")
check("rank and class together", names(Roster.Filter({ text = "", ranks = { [5] = true }, classes = { HUNTER = true, PALADIN = true } })),
    "Charlie,Echo")

-- Sorting: by level high-to-low; alts stay under their main; missing values last.
A.level, B.level, C.level, D.level, E.level = 10, 60, 30, nil, 50
check("sort level desc", names(Roster.Filter({ text = "", sortKey = "level", sortAscending = false })),
    "Echo,Alpha,>Bravo,>Charlie,Delta")
check("sort level asc (nil still last)", names(Roster.Filter({ text = "", sortKey = "level", sortAscending = true })),
    "Alpha,>Charlie,>Bravo,Echo,Delta")
check("sort name desc", names(Roster.Filter({ text = "", sortKey = "name", sortAscending = false })),
    "Echo,Delta,Alpha,>Charlie,>Bravo")

-- Linking to an alt joins that alt's main (one level).
Alts.Link("D", "B")
check("D joins A's group", Alts.MainOf("D"), "A")
-- Self-link refused.
check("self link refused", (Alts.Link("A", "B")), false)

-- A main with alts becomes an alt: its alts move with it.
Alts.Link("A", "E")
check("A now alt of E", Alts.MainOf("A"), "E")
check("B moved to E", Alts.MainOf("B"), "E")
check("D moved to E", Alts.MainOf("D"), "E")

-- Set as main: B becomes main of the group.
Alts.SetMain("B")
check("B is main", Alts.MainOf("B"), nil)
check("E now alt of B", Alts.MainOf("E"), "B")
check("A follows to B", Alts.MainOf("A"), "B")
check("group size", #Alts.AltsOf("B"), 4)

-- Unlink.
Alts.Unlink("C")
check("C unlinked", Alts.MainOf("C"), nil)

-- Threshold: GM sets Officer (3); a non-GM at rank 3 may link, rank 4 may not.
Alts.SetThreshold(3)
isGM = false
Roster.myRankOrder = 3
check("officer can link", Alts.CanLink(), true)
Roster.myRankOrder = 4
check("member cannot link", Alts.CanLink(), false)
check("blocked link", (Alts.Link("C", "B")), false)

-- Shared filters (class bar, active in the last 14 days).
local mage = { classFile = "MAGE", online = true }
local war = { classFile = "WARRIOR", hoursOffline = 13 * 24 + 23 }
local old = { classFile = "MAGE", hoursOffline = 14 * 24 }
local unknown = { classFile = "PRIEST" }
check("active: online", Roster.IsActive(mage), true)
check("active: under 14 days", Roster.IsActive(war), true)
check("active: 14 days is not", Roster.IsActive(old), false)
check("active: unknown is not", Roster.IsActive(unknown), false)
local all = { mage, war, old, unknown }
check("narrow: nothing picked is the same list", Roster.Narrow(all, { classes = nil, activeOnly = false }) == all, true)
check("narrow: class", #Roster.Narrow(all, { classes = { MAGE = true } }), 2)
check("narrow: classes and active", #Roster.Narrow(all, { classes = { MAGE = true, WARRIOR = true }, activeOnly = true }), 2)
check("narrow: active only", #Roster.Narrow(all, { activeOnly = true }), 2)
check("passes: no filter", Roster.PassesShared(unknown, nil), true)

-- Threshold revalidation after rank reorder runs on GUILD_RANKS_UPDATE; covered in-game.

print(("all %d checks passed"):format(pass))
