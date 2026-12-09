-- Offline test for Inspect.lua: which units get inspected, Forever's
-- placeholder spec, and merging inspected with shared data.
--   cd tools && node run-lua.js test-inspect.lua
local clock, server = 100, 1000000
local handlers = {}
local units = {}       -- unit -> { guid, connected, near }
local notified = {}
local combat, inRaid, inGroup = false, false, false
local specByGUID, ilvlByGUID = {}, {}
local function stub(name, value) _G[name] = value end
stub("GetTime", function() return clock end)
stub("GetServerTime", function() return server end)
stub("C_Timer", { After = function() end, NewTicker = function() end })
stub("IsInGuild", function() return true end)
stub("IsInRaid", function() return inRaid end)
stub("IsInGroup", function() return inGroup end)
stub("InCombatLockdown", function() return combat end)
stub("UnitExists", function(u) return units[u] ~= nil end)
stub("UnitIsPlayer", function(u) return units[u] ~= nil end)
stub("UnitIsUnit", function(u) return false end)
stub("UnitGUID", function(u) return units[u] and units[u].guid end)
stub("UnitIsConnected", function(u) return units[u] and units[u].connected ~= false end)
stub("CanInspect", function(u) return units[u] ~= nil end)
stub("CheckInteractDistance", function(u) return units[u] and units[u].near ~= false end)
stub("NotifyInspect", function(u) notified[#notified + 1] = u end)
stub("C_SpecializationInfo", {
    GetInspectSpecialization = function(u) return specByGUID[units[u].guid] or 0 end,
    GetSpecialization = function() return 1 end,
    GetSpecializationInfo = function() return 1486, "Paladin" end,   -- placeholder, as on Forever
})
stub("GetSpecializationInfoByID", function(id)
    if id == 66 then return 66, "Protection", "", 0, "TANK", "PALADIN", "Paladin" end
    if id == 1486 then return 1486, "Paladin", "", 0, "DAMAGER", "PALADIN", "Paladin" end
end)
stub("C_PaperDollInfo", { GetInspectItemLevel = function(u) return ilvlByGUID[units[u].guid] end })
stub("GetInventoryItemID", function(u, slot) return slot == 5 and 2870 or nil end)
stub("GetInventoryItemLink", function(u, slot) return slot == 5 and "|Hitem:2870:1843::::|h[Shining Chest]|h" or nil end)
stub("CreateFrame", function() return { RegisterEvent = function() end, SetScript = function() end } end)
-- Forever self: placeholder spec, talents in three trees (Ric: Beast Mastery).
local treeSpent = { [11] = 21, [12] = 5, [13] = 0 }
stub("C_ClassTalents", { GetActiveConfigID = function() return 900 end })
stub("C_Traits", {
    GetConfigInfo = function(id) return { treeIDs = { 50 } } end,
    GetGroupDisplayInfoByTreeID = function() return {
        { groupID = 11, displayName = "Beast Mastery" },
        { groupID = 12, displayName = "Marksmanship" },
        { groupID = 13, displayName = "Survival" } } end,
    GetGroupCurrencyInfo = function(_, ids)
        local out = {}
        for _, id in ipairs(ids) do out[#out + 1] = { traitNodeGroupID = id, currencyInfos = { { spent = treeSpent[id] } } } end
        return out
    end,
})
stub("GetAverageItemLevel", function() return 18.2, 17.8 end)

local g = { members = {} }
local byGUID = {
    A = { guid = "A", name = "Durin" },
    B = { guid = "B", name = "Tank" },
    C = { guid = "C", name = "Sharer" },
    ME = { guid = "ME", name = "Me", isSelf = true },
}
local reannotated = 0
local ns = {
    db = { settings = {} },
    On = function(ev, fn) handlers[ev] = fn end,
    Safe = function(v) return v end,
    IsSecret = function() return false end,
    GuildData = function() return g end,
    Roster = { byGUID = byGUID, Reannotate = function() reannotated = reannotated + 1 end },
}
assert(loadfile("../GuildGatekeeper/Inspect.lua"))("GuildGatekeeper", ns)
local Inspect = ns.Inspect
local pass = 0
local function check(label, cond)
    if not cond then error("FAIL " .. label, 2) end
    pass = pass + 1
end

-- Forever: Durin targeted; item level and gear, spec placeholder ignored.
units.target = { guid = "A" }
specByGUID.A, ilvlByGUID.A = 1486, 20.4
Inspect.Pump()
check("target inspected", notified[1] == "target")
handlers.INSPECT_READY("INSPECT_READY", "A")
local a = g.members.A.inspected
check("ilvl rounded", a.ilvl == 20)
check("placeholder spec dropped", a.specName == nil and a.specID == nil)
check("gear stored", a.items[5] == 2870)
check("item links stored for the gear window", a.links and a.links[5]:find("item:2870:1843", 1, true) and a.links[1] == nil)
check("reannotated", reannotated == 1)

-- Same member again soon: skipped (fresh).
clock = clock + 10
Inspect.Pump()
check("fresh member not re-inspected", #notified == 1)

-- Retail tank in the party: real spec.
units.target = nil
inGroup = true
units.party1 = { guid = "B" }
specByGUID.B, ilvlByGUID.B = 66, 329
Inspect.Pump()
check("party member inspected", notified[2] == "party1")
handlers.INSPECT_READY("INSPECT_READY", "B")
check("real spec kept", g.members.B.inspected.specName == "Protection")

-- Throttle: a new member right away waits for the gap.
units.party2 = { guid = "C" }
Inspect.Pump()
check("throttled", #notified == 2)
clock = clock + 3
-- Combat blocks.
combat = true
Inspect.Pump()
check("no inspect in combat", #notified == 2)
combat = false

-- Out of range is skipped; no answer times out and backs off.
units.party2.near = false
Inspect.Pump()
check("out of range skipped", #notified == 2)
units.party2.near = true
Inspect.Pump()
check("in range inspected", notified[3] == "party2")
clock = clock + 6
Inspect.Pump()                       -- times out the pending request
check("unanswered member backs off", #notified == 3)

-- Turned off: nothing.
clock = clock + 120
Inspect.SetEnabled(false)
Inspect.Pump()
check("disabled", #notified == 3)
Inspect.SetEnabled(true)
check("re-enabled pumps", notified[4] == "party2")

-- Merge: newest per field wins; self never uses inspect data.
local list = {
    { guid = "A", reported = nil },
    { guid = "B", reported = { specName = "Holy", ilvl = 300, ts = server - 3600 } },
    { guid = "C", reported = { specName = "Fury", ilvl = 310, ts = server + 10 } },
    { guid = "ME", isSelf = true },
}
g.members.C = { inspected = { ilvl = 305, ts = server } }
g.members.ME = { inspected = { ilvl = 1, ts = server } }
Inspect.Annotate(list)
check("inspect-only member", list[1].ilvl == 20 and list[1].specName == nil)
check("newer inspect beats older share", list[2].specName == "Protection" and list[2].ilvl == 329)
check("newer share beats older inspect", list[3].ilvl == 310 and list[3].specName == "Fury")
check("self ignores inspect", list[4].inspected == nil)
check("self spec from talent trees", list[4].specName == "Beast Mastery")
check("self ilvl like the character sheet", list[4].ilvl == 17)
check("self talents only on Forever", list[4].talents == nil and Inspect.SelfTalents() == nil)
stub("GetBuildInfo", function() return "1.16.1", "1", "", 16001 end)
local trees = Inspect.SelfTalents()
check("Forever self talents in tree order", trees and #trees == 3 and trees[1].name == "Beast Mastery"
    and trees[1].points == 21 and trees[2].points == 5 and trees[3].points == 0)
check("talent text", Inspect.TalentText(trees) == "21 / 5 / 0"
    and Inspect.TalentText(trees, true) == "Beast Mastery 21 · Marksmanship 5 · Survival 0")
check("no talent text without trees", Inspect.TalentText(nil) == nil and Inspect.TalentText({}) == nil)
Inspect.Annotate(list)
check("self talents annotated on Forever", list[4].talents and list[4].talents[1].points == 21)
list[3].reported.talents = { { name = "Arms", points = 31 }, { name = "Fury", points = 20 } }
Inspect.Annotate(list)
check("shared talents annotated", list[3].talents[1].name == "Arms")
local zero = treeSpent[11]
treeSpent[11], treeSpent[12] = 0, 0
check("no points spent: no talents", Inspect.SelfTalents() == nil)
treeSpent[11], treeSpent[12] = zero, 5
stub("GetBuildInfo", nil)
treeSpent[12] = 21
check("tied trees: no spec", select(2, Inspect.SelfSpec()) == nil)

-- Retail can hand back secret GUIDs (kayDANGER's error, 2026-11-18): never compare them.
ns.IsSecret = function(v) return v == "SECRET" end
units.target, units.mouseover = { guid = "SECRET" }, nil
check("secret target GUID doesn't error", pcall(handlers.INSPECT_READY, "INSPECT_READY", "A"))
check("secret target isn't inspected", pcall(Inspect.Pump))
ns.IsSecret = function() return false end

print(("all %d checks passed"):format(pass))
