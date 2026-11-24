-- Offline test for Stats.lua (counts for the Charts page).
--   cd tools && node run-lua.js test-stats.lua
_G.strtrim = function(s) return (s:gsub("^%s+", ""):gsub("%s+$", "")) end
local ns = {}
assert(loadfile("../GuildGuardian/Stats.lua"))("GuildGuardian", ns)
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

print(("all %d checks passed"):format(pass))
