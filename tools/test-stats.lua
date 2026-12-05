-- Offline test for Stats.lua (counts for the Charts page).
--   cd tools && node run-lua.js test-stats.lua
_G.strtrim = function(s) return (s:gsub("^%s+", ""):gsub("%s+$", "")) end
local ns = {}
assert(loadfile("../GuildGatekeeper/Stats.lua"))("GuildGatekeeper", ns)
local Stats = ns.Stats
local pass = 0
local function check(label, cond)
    if not cond then error("FAIL " .. label, 2) end
    pass = pass + 1
end
local function byKey(list)
    local t = {}
    for _, r in ipairs(list) do t[r.key] = r end
    return t
end

local members = {
    { classFile = "MAGE", className = "Mage", online = true, level = 90, specName = "Frost",
      professions = "Tailoring 100/100 · Enchanting" },
    { classFile = "MAGE", className = "Mage", online = false, level = 80, specName = "Fire",
      professions = "Tailoring" },
    { classFile = "MAGE", className = "Mage", online = true, level = 90, mainGUID = "G1" },   -- linked alt
    { classFile = "PRIEST", className = "Priest", online = false, level = 90, specName = "Holy",
      professions = "" },
    { classFile = "HUNTER", className = "Hunter", online = true, level = 12, declaredMain = "G2",
      professions = "Mining 12/75" },
    { classFile = "PALADIN", className = "Paladin", online = true, level = 90, specName = "Holy" },
    { className = "Unknown" },   -- no class yet: ignored
}

-- Classes
local list, total, known = Stats.Counts(members)
check("everyone counted", total == 6 and known == 6)
check("four classes", #list == 4)
check("most first", list[1].key == "MAGE" and list[1].count == 3)
check("ties by label", list[2].label == "Hunter" and list[3].label == "Paladin" and list[4].label == "Priest")
check("share", math.abs(list[1].share - 0.5) < 1e-9)

list, total = Stats.Counts(members, "class", { onlineOnly = true })
check("online total", total == 4)
check("offline-only class kept at 0", byKey(list).PRIEST.count == 0)

list, total = Stats.Counts(members, "class", { mainsOnly = true })
check("mains total", total == 4)
check("linked alt skipped", byKey(list).MAGE.count == 2)
check("declared alt skipped", byKey(list).HUNTER.count == 0)

-- Max level
check("top level", Stats.TopLevel(members) == 90)
check("top level of nothing", Stats.TopLevel({}) == nil and Stats.TopLevel(nil) == nil)
list, total = Stats.Counts(members, "class", { minLevel = 90 })
check("max level total", total == 4)
check("below max skipped", byKey(list).HUNTER.count == 0 and byKey(list).MAGE.count == 2)

-- Specs: same spec name in two classes stays two rows
list, total, known = Stats.Counts(members, "spec")
local s = byKey(list)
check("spec known", total == 6 and known == 4)
check("holy priest and holy paladin apart", s["PRIEST:Holy"].count == 1 and s["PALADIN:Holy"].count == 1)
check("spec label", s["MAGE:Frost"].label == "Frost Mage")
check("spec search text", s["MAGE:Frost"].search == "Frost")
check("spec class color", s["PALADIN:Holy"].classFile == "PALADIN")
check("spec share of known", math.abs(s["MAGE:Frost"].share - 0.25) < 1e-9)

-- Professions: levels stripped, two per member
local names = Stats.ProfessionNames("Mining 120/150 · Tailoring")
check("profession names", #names == 2 and names[1] == "Mining" and names[2] == "Tailoring")
check("no professions", #Stats.ProfessionNames("") == 0 and #Stats.ProfessionNames(nil) == 0)
list, total, known = Stats.Counts(members, "profession")
local p = byKey(list)
check("profession members known", known == 3)
check("tailoring", p.Tailoring.count == 2 and math.abs(p.Tailoring.share - 2 / 3) < 1e-9)
check("enchanting and mining", p.Enchanting.count == 1 and p.Mining.count == 1)
check("profession rows have no class", p.Tailoring.classFile == nil)
list = Stats.Counts(members, "profession", { mainsOnly = true })
check("alt's profession kept at 0", byKey(list).Mining.count == 0)

list, total = Stats.Counts({})
check("empty guild", #list == 0 and total == 0)

-- Inactivity report
local H = 24
local roster = {
    { guid = "M1", name = "Main", rankOrder = 5, hoursOffline = 40 * H },
    { guid = "A1", name = "Alt", rankOrder = 5, hoursOffline = 10 * H, mainGUID = "M1" },   -- seen 10 days ago
    { guid = "M2", name = "Gone", rankOrder = 5, hoursOffline = 90 * H },
    { guid = "A2", name = "GoneAlt", rankOrder = 6, hoursOffline = 60 * H, declaredMain = "M2" },
    { guid = "M3", name = "Officer", rankOrder = 2, hoursOffline = 45 * H },
    { guid = "M4", name = "Here", rankOrder = 5, online = true, hoursOffline = 99 * H },
    { guid = "A5", name = "Orphan", rankOrder = 5, hoursOffline = 31 * H, mainGUID = "LEFT" },   -- main left the guild
}
local idx = {}
for _, e in ipairs(roster) do idx[e.guid] = e end
local groups = Stats.Inactive(roster, idx, 30)
check("inactive players", #groups == 3)
check("longest first", groups[1].main.guid == "M2" and groups[1].hours == 60 * H)
check("declared alt grouped", #groups[1].alts == 1 and groups[1].alts[1].guid == "A2")
check("active alt keeps main off the list", (function()
    for _, g in ipairs(groups) do if g.main.guid == "M1" then return false end end
    return true end)())
check("online never inactive", (function()
    for _, g in ipairs(groups) do if g.main.guid == "M4" then return false end end
    return true end)())
check("orphan alt stands alone", groups[3].main.guid == "A5" and #groups[3].alts == 0)
check("rank filter uses main's rank", #Stats.Inactive(roster, idx, 30, 2) == 1)
check("alt's rank doesn't count", #Stats.Inactive(roster, idx, 30, 6) == 0)
check("shorter threshold", #Stats.Inactive(roster, idx, 7) == 4)
check("empty", #Stats.Inactive(nil, nil, 30) == 0)

-- Roles
check("api role wins", Stats.Role("PALADIN", "Retribution", "HEALER") == "HEALER")
check("dps-only class without spec", Stats.Role("MAGE", nil) == "DAMAGER")
check("tree name: protection warrior", Stats.Role("WARRIOR", "Protection") == "TANK")
check("tree name: holy priest", Stats.Role("PRIEST", "Holy") == "HEALER")
check("forever feral combat", Stats.Role("DRUID", "Feral Combat") == "DAMAGER")
check("unknown spec name", Stats.Role("SHAMAN", "Gezeiten") == nil)
check("no spec, hybrid class", Stats.Role("PALADIN", nil) == nil)
check("bad api role ignored", Stats.Role("WARRIOR", "Protection", "NONE") == "TANK")

local party = {
    { classFile = "WARRIOR", className = "Warrior", specName = "Protection", role = "TANK" },
    { classFile = "PALADIN", className = "Paladin", specName = "Holy", role = "HEALER" },
    { classFile = "PRIEST", className = "Priest", specName = "Holy", role = "HEALER" },
    { classFile = "MAGE", className = "Mage", role = "DAMAGER" },
    { classFile = "SHAMAN", className = "Shaman", specName = "Gezeiten" },   -- role unknown
    { classFile = "PALADIN", className = "Paladin" },                         -- nothing known
}
list, total, known = Stats.Counts(party, "role")
local r = byKey(list)
check("roles known", total == 6 and known == 4)
check("role counts", r.TANK.count == 1 and r.HEALER.count == 2 and r.DAMAGER.count == 1)
check("role rows carry the role", r.HEALER.role == "HEALER" and r.HEALER.classFile == nil)

local specs = Stats.Counts(party, "spec")
local grouped = Stats.GroupByRole(specs)
check("first header is tank", grouped[1].header and grouped[1].role == "TANK" and grouped[1].count == 1)
check("tank spec indented", grouped[2].label == "Protection Warrior" and grouped[2].indent)
check("healer header totals", grouped[3].header and grouped[3].role == "HEALER" and grouped[3].count == 2)
check("unknown role group last", grouped[#grouped - 1].header and grouped[#grouped - 1].role == nil
    and grouped[#grouped].label == "Gezeiten Shaman")
check("no empty dps header (mage has no spec)", (function()
    for _, g in ipairs(grouped) do if g.header and g.role == "DAMAGER" then return false end end
    return true end)())

-- Professions page
local parsed = Stats.Professions("Khaz Algar Tailoring 75/100 · Mining 12 · Herbalism")
check("expansion prefix dropped, levels parsed", parsed[1].name == "Tailoring" and parsed[1].skill == 75
    and parsed[1].max == 100 and parsed[2].name == "Mining" and parsed[2].skill == 12 and parsed[2].max == nil
    and parsed[3].name == "Herbalism" and parsed[3].skill == nil)
check("unknown names kept", Stats.Professions("Cooking 5/75")[1].name == "Cooking")

_G.GetBuildInfo = function() return "1.6.0", "1", "", 16001 end
local all = Stats.AllProfessions()
local has = {}
for _, n in ipairs(all) do has[n] = true end
check("Forever: vanilla professions only", #all == 9 and not has.Inscription and not has.Jewelcrafting and has.Tailoring)
_G.GetBuildInfo = function() return "12.1.5", "1", "", 120105 end
check("retail: all eleven", #Stats.AllProfessions() == 11)

local crafters = {
    { name = "Ann", online = false, professions = "Tailoring 100/100 · Enchanting" },
    { name = "Bo", online = true, professions = "Tailoring" },
    { name = "Cy", online = true, professions = "Tailoring 60/100" },
    { name = "Dee", online = true, professions = "Khaz Algar Tailoring 60/100 · Cooking 5/75" },
}
local rows = Stats.Crafters(crafters)
local r = {}
for _, row in ipairs(rows) do r[row.name] = row end
check("every profession listed, sorted", #rows == 12 and rows[1].name == "Alchemy" and r.Inscription.total == 0)
check("others seen are added", r.Cooking and r.Cooking.total == 1)
local t = r.Tailoring.members
check("tailors: by skill, then online, then name; unknown last", r.Tailoring.total == 4
    and t[1].e.name == "Ann" and t[2].e.name == "Cy" and t[3].e.name == "Dee" and t[4].e.name == "Bo")
r = {}
for _, row in ipairs(Stats.Crafters(crafters, { onlineOnly = true })) do r[row.name] = row end
check("online only filters members, not totals", #r.Tailoring.members == 3 and r.Tailoring.total == 4
    and #r.Enchanting.members == 0 and r.Enchanting.total == 1)
_G.GetBuildInfo = nil

print(("all %d checks passed"):format(pass))
