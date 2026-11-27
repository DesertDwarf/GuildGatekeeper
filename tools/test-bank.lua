-- Offline test for Bank.lua: archiving the bank logs without duplicates,
-- and the contents list.
--   cd tools && node run-lua.js test-bank.lua
local now = 2000000 * 3600 + 1200
local function stub(name, value) _G[name] = value end
stub("GetServerTime", function() return now end)
stub("C_Timer", { After = function() end })
stub("strtrim", function(s) return (s:gsub("^%s+", ""):gsub("%s+$", "")) end)
stub("wipe", function(t) for k in pairs(t) do t[k] = nil end return t end)
stub("MAX_GUILDBANK_TABS", 8)
stub("GetMoneyString", function(c) return ("%dg"):format(c // 10000) end)

local g = {}
local ns = {
    On = function() end,
    Safe = function(v) return v end,
    IsSecret = function() return false end,
    GuildData = function() return g end,
}
assert(loadfile("../GuildGatekeeper/Bank.lua"))("GuildGatekeeper", ns)
local Bank = ns.Bank
local pass = 0
local function check(label, cond)
    if not cond then error("FAIL " .. label, 2) end
    pass = pass + 1
end
local H = 3600
local function hourTs(ago) local ts = now - ago * H return ts - ts % H end
local LINEN = "|cffffffff|Hitem:2589::::::::|h[Linen Cloth]|h|r"

-- Item log of tab 1, read twice: no duplicates.
local function itemLog()
    return {
        { kind = "deposit", who = "Ric", item = LINEN, count = 20, ts = hourTs(2) },
        { kind = "deposit", who = "Ric", item = LINEN, count = 20, ts = hourTs(2) },   -- two real deposits
        { kind = "withdraw", who = nil, item = LINEN, count = 5, ts = hourTs(1) },     -- name not loaded yet
    }
end
check("first read adds 3", Bank.ImportLog(1, itemLog()) == 3)
check("second read adds 0", Bank.ImportLog(1, itemLog()) == 0)
local later = itemLog()
later[3].who = "Zanie"
check("name arriving later adds nothing", Bank.ImportLog(1, later) == 0)
check("name filled in", #Bank.LogEntries("all", nil, "zanie withdrew") == 1)
check("no 'Someone' left", #Bank.LogEntries("all", nil, "someone") == 0)

-- Gold log is separate from the tab logs.
check("gold read", Bank.ImportLog(9, { { kind = "deposit", who = "Ric", amount = 1234567, ts = hourTs(3), money = true } }) == 1)
check("gold filter", #Bank.LogEntries("gold", nil, "") == 1)
check("items filter", #Bank.LogEntries("items", nil, "") == 3)
check("tab filter", #Bank.LogEntries("all", 1, "") == 3)
check("gold described", Bank.Describe(Bank.LogEntries("gold", nil, "")[1]) == "Ric deposited 123g")
check("newest first", Bank.LogEntries("all", nil, "")[1].kind == "withdraw")

-- Contents list: by tab, then name; search by item name.
g.bank.tabs[2] = { name = "Mats", ts = now, items = {
    { link = LINEN, count = 40 },
    { link = "|cff1eff00|Hitem:1::::::::|h[Azure Blade]|h|r", count = 1 },
} }
g.bank.tabs[1] = { name = "General", ts = now, items = { { link = "|cffffffff|Hitem:3::::::::|h[Zinc Ore]|h|r", count = 3 } } }
local items = Bank.Items(nil, "")
check("three items", #items == 3)
check("tab order then name", items[1].name == "Zinc Ore" and items[2].name == "Azure Blade" and items[3].name == "Linen Cloth")
check("tab filter on contents", #Bank.Items(2, "") == 2)
check("search", #Bank.Items(nil, "linen") == 1 and Bank.Items(nil, "linen")[1].count == 40)
check("tab name", Bank.TabName(2) == "Mats" and Bank.TabName(5) == "Tab 5")

-- Tabs another of the account's characters saved, that this one can't view.
local me = "Player-1-ALT"
stub("UnitGUID", function() return me end)
check("no blocked tabs yet", #Bank.BlockedTabNames() == 0 and not Bank.IsBlocked(2))
g.bank.tabs[2].blocked = { [me] = true, ["Player-1-OFFICER"] = nil }
check("blocked for this character", Bank.IsBlocked(2) and Bank.BlockedTabNames()[1] == "Mats")
me = "Player-1-OFFICER"
check("not blocked for another character", not Bank.IsBlocked(2) and #Bank.BlockedTabNames() == 0)
stub("UnitGUID", nil)
check("no GUID: nothing blocked", not Bank.IsBlocked(2))

print(("all %d checks passed"):format(pass))
