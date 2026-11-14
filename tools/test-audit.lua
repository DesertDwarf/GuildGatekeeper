-- Offline test for AuditLog.lua: archiving Blizzard's guild event log
-- without duplicates when the log is re-read later.
--   cd tools && node run-lua.js test-audit.lua
local now = 1000000 * 3600 + 1800   -- half past some hour
local events = {}
local function stub(name, value) _G[name] = value end
stub("GetServerTime", function() return now end)
stub("UnitName", function() return "Me" end)
stub("IsInGuild", function() return true end)
stub("C_Timer", { After = function() end })
stub("strtrim", function(s) return (s:gsub("^%s+", ""):gsub("%s+$", "")) end)
stub("GetNumGuildEvents", function() return #events end)
stub("GetGuildEventInfo", function(i) return table.unpack(events[i]) end)
stub("QueryGuildEventLog", function() end)

local g = {}
local ns = {
    On = function() end,
    Safe = function(v) return v end,
    IsSecret = function() return false end,
    GuildData = function() return g end,
}
assert(loadfile("../GuildGuardian/AuditLog.lua"))("GuildGuardian", ns)
local Audit = ns.Audit
local pass = 0
local function check(label, cond)
    if not cond then error("FAIL " .. label, 2) end
    pass = pass + 1
end

-- kind, who, target, rank, years, months, days, hours ago
events = {
    { "promote", "Ric", "Benaiah Savan", "Officer", 0, 0, 0, 2 },
    { "join", "Zanie Savan", nil, nil, 0, 0, 1, 0 },
}
check("first import adds both", Audit.ImportServerLog() == 2)
check("archive has 2", #g.eventLog == 2)

-- 40 minutes later the server reports the same events (now 2h and 1d still,
-- or rounded one hour more); neither should be added again.
now = now + 40 * 60
events[1][8] = 3
check("re-read adds nothing", Audit.ImportServerLog() == 0)
check("archive still 2", #g.eventLog == 2)

-- A genuinely new event appears.
table.insert(events, 1, { "demote", "Ric", "Benaiah Savan", "Member", 0, 0, 0, 0 })
check("new event added", Audit.ImportServerLog() == 1)

-- The same promotion again much later is a separate event.
events = { { "promote", "Ric", "Benaiah Savan", "Officer", 0, 0, 0, 0 } }
check("same promotion a day later is new", Audit.ImportServerLog() == 1)

-- GG's own records and display order / filters / search.
Audit.Add("link", { target = "Alty", main = "Benaiah Savan" })
local all = Audit.Entries("all", "")
check("newest first", all[1].kind == "link")
check("alts filter", #Audit.Entries("alts", "") == 1)
check("ranks filter", #Audit.Entries("ranks", "") == 3)
check("members filter", #Audit.Entries("members", "") == 1)
check("search", #Audit.Entries("all", "zanie") == 1)
check("describe", Audit.Describe(all[1]) == "Me linked Alty as an alt of Benaiah Savan")

print(("all %d checks passed"):format(pass))
