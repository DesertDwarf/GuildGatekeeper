-- Offline test for Stats.lua (class counts for the Classes page).
--   cd tools && node run-lua.js test-stats.lua
local ns = {}
assert(loadfile("../GuildGuardian/Stats.lua"))("GuildGuardian", ns)
local Stats = ns.Stats
local pass = 0
local function check(label, cond)
    if not cond then error("FAIL " .. label, 2) end
    pass = pass + 1
end

local members = {
    { classFile = "MAGE", className = "Mage", online = true },
    { classFile = "MAGE", className = "Mage", online = false },
    { classFile = "MAGE", className = "Mage", online = true, mainGUID = "G1" },   -- linked alt
    { classFile = "PRIEST", className = "Priest", online = false },
    { classFile = "HUNTER", className = "Hunter", online = true, declaredMain = "G2" }, -- declared alt
    { classFile = "DRUID", className = "Druid", online = true },
    { className = "Unknown" },   -- no class yet: ignored
}

local list, total = Stats.ClassCounts(members)
check("everyone counted", total == 6)
check("four classes", #list == 4)
check("most first", list[1].classFile == "MAGE" and list[1].count == 3)
check("ties by name", list[2].className == "Druid" and list[3].className == "Hunter"
    and list[4].className == "Priest")

list, total = Stats.ClassCounts(members, { onlineOnly = true })
check("online total", total == 4)
check("offline-only class kept at 0", list[#list].classFile == "PRIEST" and list[#list].count == 0)
check("still four classes", #list == 4)

list, total = Stats.ClassCounts(members, { mainsOnly = true })
check("mains total", total == 4)
local byKey = {}
for _, r in ipairs(list) do byKey[r.classFile] = r.count end
check("linked alt skipped", byKey.MAGE == 2)
check("declared alt skipped", byKey.HUNTER == 0)

list, total = Stats.ClassCounts(members, { onlineOnly = true, mainsOnly = true })
check("both", total == 2 and byKey ~= nil)

list, total = Stats.ClassCounts({})
check("empty guild", #list == 0 and total == 0)
list, total = Stats.ClassCounts(nil)
check("no roster yet", #list == 0 and total == 0)

print(("all %d checks passed"):format(pass))
