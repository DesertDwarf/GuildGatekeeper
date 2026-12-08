-- Offline test for Migrate.lua (one-time carry-over from Guild Guardian).
--   cd tools && node run-lua.js test-migrate.lua
_G.GetServerTime = function() return 9000 end
local handlers = {}
local ns = { On = function(event, fn) handlers[event] = fn end }
assert(loadfile("../GuildGatekeeper/Migrate.lua"))("GuildGatekeeper", ns)
local M = ns.Migrate
local pass = 0
local function check(label, cond)
    if not cond then error("FAIL " .. label, 2) end
    pass = pass + 1
end

local old = {
    settings = { shareData = true, scale = 125 },
    guilds = {
        ["1"] = {   -- also in Guild Gatekeeper: merged
            links = { A1 = { main = "M1", ts = 100 }, A2 = { main = "M1", ts = 500 }, A3 = { main = "M2", ts = 50 } },
            unlinked = { A4 = 300 },
            members = { M1 = { name = "Main", firstSeen = 10, lastSeen = 20 }, X = { name = "Gone" } },
            eventLog = { { src = "server", kind = "join", who = "Main", ts = 3600 },
                         { src = "server", kind = "join", who = "Older", ts = 0 } },
            audit = { { kind = "promote", target = "M1", ts = 40 } },
            linkMinRank = { order = 3, name = "Officer", ts = 700 },
            officerPages = { pages = { audit = true }, ts = 100 },
            bank = { money = 5 },
        },
        ["2"] = { links = { B1 = { main = "B0", ts = 1 } }, eventLog = { { kind = "join", ts = 1 } } },  -- new
    },
}
local db = {
    settings = { scale = 90 },
    guilds = {
        ["1"] = {
            links = { A1 = { main = "M9", ts = 200 } },           -- newer here: kept
            unlinked = { A2 = 100, A3 = 60 },                      -- A2 older (old link wins), A3 newer (kept unlinked)
            members = { M1 = { name = "Main", firstSeen = 15 } },
            eventLog = { { src = "server", kind = "join", who = "Main", ts = 3600 } },
            audit = {},
            linkMinRank = { order = 2, name = "Pastor", ts = 800 },  -- newer here: kept
            officerPages = { pages = {}, ts = 50 },                  -- older here: replaced
        },
    },
}

check("no data, nothing to do", M.Import(nil, db) == nil)
local counts = M.Import(old, db)
local g = db.guilds["1"]
check("settings fill in, never overwrite", db.settings.shareData == true and db.settings.scale == 90)
check("newer link kept", g.links.A1.main == "M9")
check("older unlink replaced by newer link", g.links.A2 and g.links.A2.main == "M1" and g.unlinked.A2 == nil)
check("newer unlink kept", g.links.A3 == nil and g.unlinked.A3 == 60)
check("old unlink carried", g.unlinked.A4 == 300)
check("members merged, earliest first seen", g.members.M1.firstSeen == 10 and g.members.M1.lastSeen == 20
    and g.members.X.name == "Gone")
check("event log merged without duplicates", #g.eventLog == 2 and g.eventLog[1].who == "Older")
check("audit merged", #g.audit == 1)
check("GM choices: newer wins", g.linkMinRank.name == "Pastor" and g.officerPages.pages.audit == true)
check("missing tables copied", g.bank and g.bank.money == 5)
check("new guild copied whole", db.guilds["2"] and db.guilds["2"].links.B1.main == "B0")
check("counts", counts.guilds == 2 and counts.links == 2 and counts.events == 3)
check("marked done", db.importedGuardian == 9000)
check("runs once", M.Import(old, db) == nil)
check("copies, not shared tables", db.guilds["2"].links ~= old.guilds["2"].links)

print(("all %d checks passed"):format(pass))
