-- Offline test for Promotions.lua (promotion suggestions).
--   cd tools && node run-lua.js test-promotions.lua
local DAY = 86400
local now = 100 * DAY
local rankNames = { "Guild Master", "Officer", "Veteran", "Member", "Initiate" }
local isGM = true
_G.GetServerTime = function() return now end
_G.IsGuildLeader = function() return isGM end
_G.GuildControlGetNumRanks = function() return #rankNames end
_G.GuildControlGetRankName = function(i) return rankNames[i] end

local g = { members = {}, eventLog = {} }
local audit = {}
local ns = {
    On = function() end,
    IsSecret = function() return false end,
    GuildData = function() return g end,
    Audit = { Add = function(kind, f) audit[#audit + 1] = { kind = kind, count = f.count } end },
}
assert(loadfile("../GuildGatekeeper/Promotions.lua"))("GuildGatekeeper", ns)
local P = ns.Promotions
local pass = 0
local function check(label, cond)
    if not cond then error("FAIL " .. label, 2) end
    pass = pass + 1
end

local function member(guid, name, order, level, fields)
    local e = { guid = guid, name = name, rankOrder = order, level = level, online = true, hoursOffline = 0 }
    for k, v in pairs(fields or {}) do e[k] = v end
    return e
end

-- In the guild since: a logged join wins over "first seen"; the newest join counts.
local ann = member("G-1", "Ann", 5, 80)
g.members["G-1"] = { firstSeen = now - 2 * DAY }
check("first seen when no join is logged", select(2, P.Since(ann)) == "seen" and P.Since(ann) == now - 2 * DAY)
g.eventLog[#g.eventLog + 1] = { src = "server", kind = "join", who = "Ann", ts = now - 40 * DAY }
g.eventLog[#g.eventLog + 1] = { src = "server", kind = "join", who = "Ann-OtherRealm", ts = now - 20 * DAY }
g.eventLog[#g.eventLog + 1] = { src = "server", kind = "quit", who = "Ann", ts = now - 10 * DAY }
local since, source = P.Since(ann)
check("newest join wins, realm ignored", since == now - 20 * DAY and source == "joined")
check("unknown member", P.Since(member("G-9", "Nobody", 5, 1)) == nil)

-- Each requirement; 0 means none.
local rule = { days = 14, level = 70, online = 7 }
check("meets all", (P.Meets(ann, rule, now)))
check("too new", not P.Meets(ann, { days = 21, level = 0, online = 0 }, now))
check("level too low", not P.Meets(member("G-2", "Bo", 5, 60), { days = 0, level = 70, online = 0 }, now))
local away = member("G-3", "Cy", 5, 80, { online = false, hoursOffline = 8 * 24 + 5 })
check("away too long", not P.Meets(away, { days = 0, level = 0, online = 7 }, now))
check("away within the limit", (P.Meets(away, { days = 0, level = 0, online = 8 }, now)))
check("unknown days fail a days rule", not P.Meets(member("G-9", "Nobody", 5, 80), { days = 1, level = 0, online = 0 }, now))
check("unknown days pass without one", (P.Meets(member("G-9", "Nobody", 5, 80), { days = 0, level = 0, online = 0 }, now)))

-- Rules: GM only, ranks 3 and lower, numbers clamped.
isGM = false
check("only the GM sets rules", not P.SetRules({ [5] = { days = 14 } }) and not P.HasRules())
isGM = true
check("GM sets rules", P.SetRules({ [5] = { days = 14, level = 70, online = 7 }, [4] = { days = -3, level = "x", online = 5000 },
    [2] = { days = 1, level = 1, online = 1 } }))
local rules = P.Rules()
check("rank 2 rule dropped (would promote to GM)", rules[2] == nil)
check("numbers clamped", rules[4].days == 0 and rules[4].level == 0 and rules[4].online == P.MAX_ONLINE)
check("audit entry", audit[#audit].kind == "promo-rules" and audit[#audit].count == 2)
check("message", P.Message():match("^R1;%d+;4,0,0,999|5,14,70,7$") ~= nil)

-- Suggestions: highest rank first, then longest in the guild; never yourself.
local dee = member("G-4", "Dee", 4, 80)
g.members["G-4"] = { firstSeen = now - 60 * DAY }
local eve = member("G-5", "Eve", 5, 80)
g.members["G-5"] = { firstSeen = now - 30 * DAY }
local me = member("G-6", "Me", 5, 80, { isSelf = true })
g.members["G-6"] = { firstSeen = now - 90 * DAY }
local low = member("G-7", "Lo", 5, 10)
g.members["G-7"] = { firstSeen = now - 90 * DAY }
local vet = member("G-8", "Vet", 3, 80)   -- no rule for Veteran
local list = P.Suggestions({ ann, dee, eve, me, low, vet }, now)
check("three suggested", #list == 3)
check("order: Member first, then longest-serving Initiate", list[1].e == dee and list[2].e == eve and list[3].e == ann)
check("target rank", list[1].to == 3 and list[3].to == 4)
check("days and source", list[2].days == 30 and list[2].source == "seen" and list[3].source == "joined")

-- The GM reorders ranks: rules follow the rank's name. Renamed: ignored and reported.
rankNames = { "Guild Master", "Officer", "Veteran", "Initiate", "Member" }
rules = P.Rules()
check("rule follows its rank after a reorder", rules[4] and rules[4].name == "Initiate" and rules[4].days == 14)
rankNames = { "Guild Master", "Officer", "Veteran", "Recruit", "Member" }
local lost
rules, lost = P.Rules()
check("renamed rank: rule ignored and reported", rules[4] == nil and #lost == 1 and lost[1].name == "Initiate")
rankNames = { "Guild Master", "Officer", "Veteran", "Member", "Initiate" }

-- From the GM via comms: newer wins, names from our own ranks.
check("older remote ignored", not P.ApplyRemote(1, "5,1,1,1"))
check("newer remote applied", P.ApplyRemote(now + 10, "3,5,0,0"))
rules = P.Rules()
check("remote replaces the set", rules[3] and rules[3].name == "Veteran" and rules[5] == nil)
check("malformed remote ignored", not P.ApplyRemote(now + 20, "3,5,0") and P.Rules()[3] ~= nil)
check("remote clear", P.ApplyRemote(now + 30, "-") and not P.HasRules())
check("no rules, no suggestions", #P.Suggestions({ ann, dee }, now) == 0)

print(("all %d checks passed"):format(pass))
