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

-- Leveling tracker.
local DAY = 86400
local now = 100 * DAY
local hist = { { ts = 80 * DAY, level = 40, base = true }, { ts = 90 * DAY, level = 48 }, { ts = 95 * DAY, level = 52 },
    { ts = 99 * DAY, level = 55 } }
check("last level-up", L.LastLevelUp(hist) == 99 * DAY)
check("no level-up yet", L.LastLevelUp({ { ts = 1, level = 5, base = true } }) == nil and L.LastLevelUp(nil) == nil)
check("level at a time", L.LevelAt(hist, 93 * DAY) == 48 and L.LevelAt(hist, 79 * DAY) == nil)
check("gained in 7 days", L.Gained(hist, 55, now) == 7)
check("gained since tracking started", L.Gained({ { ts = 98 * DAY, level = 50, base = true } }, 53, now) == 3)
check("gained unknown without history", L.Gained(nil, 55, now) == nil)
local store = { A = { levels = hist }, B = { levels = { { ts = 1, level = 57, base = true } } } }
local members = {
    { guid = "A", name = "Ann", level = 55 }, { guid = "B", name = "Bob", level = 57 },
    { guid = "C", name = "Cy", level = 60 }, { guid = "D", name = "Di", level = 49 },
    { guid = "E", name = "Ed", level = 50, mainGUID = "A" }, { guid = "F", name = "Fay", level = 57 },
}
local close = L.Close(members, store, 60, now)
check("close: 50-59 only, highest first", #close == 4 and close[1].e.level == 57 and close[4].e.name == "Ed")
check("close: ties by levels gained, then name", close[1].e.name == "Bob" and close[2].e.name == "Fay")
check("close: row data", close[3].e.name == "Ann" and close[3].gained == 7 and close[3].lastUp == 99 * DAY)
check("close: mains only", #L.Close(members, store, 60, now, { mainsOnly = true }) == 3)
local tie = L.Close({ { guid = "X", name = "Aa", level = 55 }, { guid = "Y", name = "Zz", level = 55 } },
    { X = { levels = { { ts = 99 * DAY, level = 54, base = true } } },
      Y = { levels = { { ts = 90 * DAY, level = 50, base = true } } } }, 60, now)
check("close: same level, more gained this week first", tie[1].e.name == "Zz" and tie[1].gained == 5 and tie[2].gained == 1)

-- Level charts.
local capHist = { { ts = 90 * DAY, level = 58, base = true }, { ts = 96 * DAY, level = 60 } }
local oldCap = { { ts = 50 * DAY, level = 60, base = true } }
check("reached cap at", L.ReachedCapAt(capHist, 60) == 96 * DAY and L.ReachedCapAt(oldCap, 60) == nil)
local cm = {
    { guid = "P", level = 60 }, { guid = "Q", level = 60, mainGUID = "P" }, { guid = "R", level = 55 },
    { guid = "S", level = 20 }, { guid = "T", level = "?" },
}
local cstore = { P = { levels = capHist }, Q = { levels = oldCap } }
local hl = L.Headline(cm, cstore, 60, now)
check("headline counts", hl.atCap == 2 and hl.close == 1 and hl.reached7 == 1 and hl.reached30 == 1)
check("headline average of mains", hl.avgMain == (60 + 55 + 20) / 3)
check("headline without mains", L.Headline({}, nil, 60, now).avgMain == nil)
local bands = L.Bands(cm, 60)
check("bands: 1-9 to 50-59 and 60", #bands == 7 and bands[1].label == "1–9" and bands[6].label == "50–59"
    and bands[7].label == "60")
check("band counts", bands[3].count == 1 and bands[6].count == 1 and bands[7].count == 2)
check("retail cap bands end below the cap", L.Bands({}, 80)[8].label == "70–79")
local series = L.AtCapSeries(cm, cstore, 60, now, 90, 0)
check("series starts at the oldest history", series.start == 50 * DAY and #series.points == 51)
check("series counts at-cap members per day", series.points[#series.points] == 2
    and series.points[(95 - 50) + 1] == 1)
local long = L.AtCapSeries({ { guid = "Z", level = 60 } }, { Z = { levels = { { ts = DAY, level = 60, base = true } } } },
    60, now, 90, 0)
check("series capped to 90 days", long.start == 11 * DAY and #long.points == 90 and long.first == DAY)
check("no history: no series", L.AtCapSeries(cm, {}, 60, now, 90, 0) == nil)
-- A player two hours ahead of UTC: a level-up at 23:00 UTC lands on the next local day.
local shifted = L.AtCapSeries({ { guid = "Y" } }, { Y = { levels = {
    { ts = 90 * DAY, level = 59, base = true }, { ts = 95 * DAY - 3600, level = 60 } } } }, 60, now, 90, 7200)
check("series buckets by local day", shifted.start == 90 * DAY - 7200
    and shifted.points[(94 - 90) + 1] == 0 and shifted.points[(95 - 90) + 1] == 1)
check("one-level band shows a single level", L.Bands({}, 61)[7].label == "60" and L.Bands({}, 61)[8].label == "61")
check("non-multiple-of-ten cap", L.Bands({}, 65)[7].label == "60–64" and #L.Bands({}, 65) == 8)

print(("test-levels: %d checks passed"):format(pass))
