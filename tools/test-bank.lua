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
local ev = {}
local ns = {
    On = function(event, fn) ev[event] = fn end,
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

-- Sharing with officers (B3·14).
do
    now = 1800000000   -- a real server time (the clock above overflows this VM's 32-bit integers)
    stub("UnitGUID", function() return "Player-1-ME" end)
    stub("GetTime", function() return now end)
    ns.Roster = { myRankOrder = 3 }
    ns.Recruit = { Cut = function(text, max) return text:sub(1, max) end }
    local bank = Bank.Data()
    for k in pairs(bank.tabs) do bank.tabs[k] = nil end
    bank.money, bank.moneyTs, bank.moneyFrom = 123456789012, now - 10, nil   -- 12 million gold: past 2^31 copper
    bank.tabs[1] = { name = "Mats; ~one|", ts = now - 10, canView = { ["Player-1-ME"] = 3 }, items = {
        { link = "|cff|Hitem:2589::::::::|h[Linen Cloth]|h|r", count = 20 },
        { link = "|cff|Hitem:2589:1::::::::|h[Linen Cloth]|h|r", count = 5 },   -- a variant: added together
        { link = "|cff|Hitem:14047::::::::|h[Runecloth]|h|r", count = 200 },
        { link = "|cff|Hbattlepet:39:1:0:100:10:10:0|h[Pet]|h|r", count = 1 },  -- not an item: left out
    } }
    bank.tabs[2] = { name = "Officer", ts = now - 10, canView = { ["Player-OTHER-ALT"] = 2 }, items = {} }
    bank.tabs[3] = { name = "Shared", ts = now - 10, from = "Olive", canView = { ["Player-1-ME"] = 3 }, items = {} }

    local text = Bank.EncodeTab(1)
    check("encode: name cleaned, variants added, ids sorted", text == ("1~%.0f~Mats one~0~1zx.p,au7.5k"):format(now - 10))
    local rec = Bank.DecodeTab(text)
    check("decode round trip", rec and rec.tab == 1 and rec.name == "Mats one" and #rec.items == 2
        and rec.items[1].id == 2589 and rec.items[1].count == 25 and rec.items[2].id == 14047 and rec.items[2].count == 200)
    check("decode: bad tab", Bank.DecodeTab("9~1~x~0~") == nil and Bank.DecodeTab("0~1~x~0~") == nil)
    check("decode: future ts", Bank.DecodeTab(("1~%.0f~x~0~"):format(now + 90000)) == nil)
    check("decode: duplicate item", Bank.DecodeTab("1~1~x~0~1zt.p,1zt.1") == nil)
    check("decode: zero count", Bank.DecodeTab("1~1~x~0~1zt.0") == nil)
    check("decode: junk", Bank.DecodeTab("1~1~x~0~1zt") == nil and Bank.DecodeTab(nil) == nil)
    check("decode: empty name becomes Tab n", Bank.DecodeTab("2~1~~0~").name == "Tab 2")

    local out = Bank.Outgoing(false)
    local tabs, gold = {}, nil
    for _, m in ipairs(out) do
        local t = m:match("^BK1;%d+;1;%d+;(%d+)~")
        if t then tabs[#tabs + 1] = tonumber(t) end
        if m:match("^BG1;") then gold = m end
    end
    check("gold sent without overflow", gold == ("BG1;123456789012;%.0f"):format(now - 10))
    check("only the tab this character's rank viewed (not an alt's, not a received one)", #tabs == 1 and tabs[1] == 1)
    check("nothing new: nothing sent", #Bank.Outgoing(false) == 0)
    bank.tabs[1].items[3].count = 199
    local again = Bank.Outgoing(false)
    check("a changed tab is sent again, the gold isn't", #again == 1 and again[1]:match("^BK1;"))
    check("full sends everything again", #Bank.Outgoing(true) == 2)
    ns.Roster.myRankOrder = 4
    check("rank changed since the visit: tab not shared", #Bank.Outgoing(true) == 1)
    ns.Roster.myRankOrder = 3
    check("digest: our gold and tab 1 only", Bank.Digest() == ("BD1;%.0f;%.0f;0;0;0;0;0;0;0"):format(now - 10, now - 10))

    -- A full tab of 98 different items splits into pieces that fit.
    local items = {}
    for i = 1, 98 do items[i] = { link = ("|Hitem:%d::|h[x]|h"):format(200000 + i * 37), count = 1000 } end
    bank.tabs[4] = { name = ("N"):rep(40), ts = now - 5, canView = { ["Player-1-ME"] = 3 }, items = items }
    local big = Bank.Outgoing(true)
    local fits = true
    for _, m in ipairs(big) do fits = fits and #m <= 255 end
    check("every message fits in 255 bytes", fits)
    local from = { guid = "Player-1-OFF", name = "Olive-Realm" }
    -- Feed every BK1 back in, out of order, as if another officer sent it.
    for k in pairs(bank.tabs) do bank.tabs[k] = nil end
    bank.money, bank.moneyTs = nil, nil
    local got = {}
    for i = #big, 1, -1 do
        local r = big[i]:match("^BK1;") and Bank.ReceivePiece(big[i], from)
        if r then got[r.tab] = r end
    end
    check("all tabs reassembled", got[1] and got[4] and #got[4].items == 98)
    check("received tab kept, with sender", Bank.ApplyTab(got[4], "Olive-Realm") and bank.tabs[4].from == "Olive"
        and bank.tabs[4].items[1].link:match("^item:%d+$"))
    check("older copy of the same tab ignored", not Bank.ApplyTab({ tab = 4, ts = now - 50, name = "x", items = {} }, "Bob"))
    check("received tab is never passed on", #Bank.Outgoing(true) == 0)
    check("received tab not counted as 'another of your characters'", #Bank.BlockedTabNames() == 0)
    check("shared tabs listed", #Bank.SharedTabs() == 1 and Bank.SharedTabs()[1].from == "Olive")
    check("gold: newer applied", Bank.ApplyMoney("500", tostring(now - 1), "Olive") and bank.money == 500 and bank.moneyFrom == "Olive")
    check("gold: older ignored", not Bank.ApplyMoney("1", tostring(now - 100), "Bob") and bank.money == 500)
    check("gold: received gold is never passed on", Bank.Digest() == nil)
    check("bad piece refused", Bank.ReceivePiece("BK1;1;1;1;1~1~x|y~0~", from) == nil
        and Bank.ReceivePiece("BK1;1;1;13;abc", from) == nil and Bank.ReceivePiece("BK1;1;2;1;abc", from) == nil)
end

-- A real visit: what the character's rank viewed is recorded at its current
-- rank (read from the server), and sharing starts only once every answer is in.
do
    now = 1800001000
    local timers = {}
    stub("C_Timer", { After = function(_, fn) timers[#timers + 1] = fn end })
    local function run() local n = 0 while #timers > 0 and n < 200 do n = n + 1; table.remove(timers, 1)() end end
    local rank = 2
    stub("C_Club", { GetGuildClubId = function() return 7 end,
        GetMemberInfoForSelf = function() return rank and { guildRankOrder = rank } or nil end })
    ns.Roster.myRankOrder = 5   -- stale cache: the server read wins
    local viewable = { true, false }
    stub("GetNumGuildBankTabs", function() return 2 end)
    stub("GetGuildBankTabInfo", function(tab) return "T" .. tab, 1000 + tab, viewable[tab] end)
    stub("GetGuildBankItemLink", function(tab, slot) return slot == 1 and ("|Hitem:%d::|h[x]|h"):format(100 + tab) or nil end)
    stub("GetGuildBankItemInfo", function() return 1, 3 end)
    stub("GetGuildBankMoney", function() return 5000 end)
    local bank = Bank.Data()
    for k in pairs(bank.tabs) do bank.tabs[k] = nil end
    local done = 0
    Bank.onVisitDone = function() done = done + 1 end

    ev.GUILDBANKFRAME_OPENED()
    run()
    check("visit finished: sharing starts once", done == 1)
    check("viewed tab recorded at the server's rank", bank.tabs[1] and bank.tabs[1].canView["Player-1-ME"] == 2)
    check("tab this rank can't view isn't saved", bank.tabs[2] == nil)
    check("our own gold", bank.money == 5000 and bank.moneyFrom == nil)
    ev.GUILDBANKFRAME_CLOSED()

    -- Leaving mid-visit: nothing is shared.
    ev.GUILDBANKFRAME_OPENED()
    table.remove(timers, 1)()   -- the first question only
    ev.GUILDBANKFRAME_CLOSED()
    run()
    check("closed mid-visit: no share", done == 1)

    -- The GM takes tab 1 away from this rank: no longer shareable.
    viewable[1] = false
    ev.GUILDBANKFRAME_OPENED()
    run()
    ev.GUILDBANKFRAME_CLOSED()
    check("tab no longer viewable: not shareable", bank.tabs[1].canView["Player-1-ME"] == nil and Bank.Digest():match(";0;0;0;0;0;0;0;0$"))

    -- Rank unknown: recorded as not shareable.
    viewable[1] = true
    rank = nil
    ns.Roster.myRankOrder = nil
    ev.GUILDBANKFRAME_OPENED()
    run()
    ev.GUILDBANKFRAME_CLOSED()
    check("unknown rank: nothing shareable", bank.tabs[1].canView["Player-1-ME"] == false and #Bank.Outgoing(true) == 1)

    -- Behind: gold or any one tab newer than ours.
    bank.tabs[3] = { name = "x", ts = now, items = {} }
    check("not behind", not Bank.Behind({ "BD1", "1", "1", "0", tostring(now) }))
    check("behind on gold", Bank.Behind({ "BD1", tostring(now + 5) }))
    check("behind on a tab we don't have", Bank.Behind({ "BD1", "0", "0", "0", "0", "0", "0", "0", "0", tostring(now) }))
    check("future times ignored", not Bank.Behind({ "BD1", tostring(now + 90000) }))

    -- Unresolvable items stop asking after a few tries.
    stub("GetItemInfo", function() return nil end)
    bank.tabs[3].items = { { id = 999999, count = 1, link = "item:999999" } }
    for _ = 1, 5 do Bank.waitingForItems = false; Bank.Items() end
    check("gives up on an unknown item", bank.tabs[3].items[1].tries == 3 and not Bank.waitingForItems)
end

print(("all %d checks passed"):format(pass))
