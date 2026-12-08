-- Offline test for Levels.lua (level history, "reached max level").
--   cd tools && node run-lua.js test-levels.lua
local added = {}
local ns = { Audit = { Add = function(kind, f) added[#added + 1] = { kind = kind, f = f } end } }
_G.GetMaxPlayerLevel = function() return 60 end
assert(loadfile("../GuildGatekeeper/Levels.lua"))("GuildGatekeeper", ns)
local L = ns.Levels
local pass = 0
local function check(label, cond)
    if not cond then error("FAIL " .. label, 2) end
    pass = pass + 1
end

_G.GetBuildInfo = function() return "12.0.5", "1", "Dec 1 2026", 120105 end
check("cap from GetMaxPlayerLevel", L.Cap() == 60)
_G.GetMaxPlayerLevel = function() return 90 end
check("retail: cap from the game", L.Cap() == 90)
_G.GetBuildInfo = function() return "1.16.0", "1", "Dec 1 2026", 16001 end
check("Forever: always 60, whatever the engine says", L.Cap() == 60)
_G.GetBuildInfo = function() return "12.0.5", "1", "Dec 1 2026", 120105 end
_G.GetMaxPlayerLevel = function() return 60 end
_G.GetMaxPlayerLevel = nil; _G.MAX_PLAYER_LEVEL = 70
check("cap falls back to MAX_PLAYER_LEVEL", L.Cap() == 70)
_G.MAX_PLAYER_LEVEL = nil
check("cap falls back to 60", L.Cap() == 60)
_G.GetMaxPlayerLevel = function() return 60 end

local m = {}
check("first sighting is not a cap reach", L.Record(m, 60, 100, 60) == false)
check("baseline recorded", #m.levels == 1 and m.levels[1].base and m.levels[1].level == 60)

local n = {}
L.Record(n, 10, 100, 60)
check("same level adds nothing", L.Record(n, 10, 200, 60) == false and #n.levels == 1)
check("level-up recorded", L.Record(n, 12, 300, 60) == false and #n.levels == 2 and n.levels[2].level == 12 and n.levels[2].ts == 300)
check("lower level ignored", L.Record(n, 5, 350, 60) == false and #n.levels == 2)
check("reaching cap reported", L.Record(n, 60, 400, 60) == true)
check("at cap again not reported", L.Record(n, 60, 500, 60) == false)
check("bad level ignored", L.Record(n, nil, 600, 60) == false and L.Record(n, 0, 600, 60) == false)

local big = {}
L.Record(big, 1, 0, 100)
for lv = 2, 100 do L.Record(big, lv, lv, 100) end
check("history capped at 80", #big.levels == 80)
check("baseline kept when capped", big.levels[1].base and big.levels[1].level == 1)
check("newest kept when capped", big.levels[80].level == 100)

local p = {}
L.Scanned(p, { name = "Pat", level = 59 }, 1)
L.Scanned(p, { name = "Pat", level = 60 }, 2)
check("Scanned adds one audit entry", #added == 1 and added[1].kind == "level-cap"
    and added[1].f.target == "Pat" and added[1].f.level == 60)

print(("test-levels: %d checks passed"):format(pass))
