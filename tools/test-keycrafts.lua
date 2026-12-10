-- Tests for KeyCrafts.lua: records, newest-wins sync, removal, validation,
-- and who can make each key craft.
--   cd tools && node run-lua.js test-keycrafts.lua
local now = 50000
local function stub(name, value) _G[name] = value end
stub("GetServerTime", function() return now end)
stub("IsInGuild", function() return true end)
stub("UnitName", function() return "Olive" end)
local classes = { [1] = { "Warrior", "WARRIOR" }, [2] = { "Paladin", "PALADIN" }, [8] = { "Mage", "MAGE" } }
stub("GetClassInfo", function(id) local c = classes[id]; if c then return c[1], c[2], id end end)

local officer = true
local g = { members = {} }
local ns = {
    Safe = function(v) return v end,
    GuildData = function() return g end,
    Alts = { CanLink = function() return officer end },
    Recruit = { Cut = function(text, max) return text:sub(1, max) end },
}
-- Recipe lists the crafter lookup reads.
local lists = {}
ns.Recipes = { ForMember = function(e) return lists[e.guid] end }
assert(loadfile("../GuildGatekeeper/KeyCrafts.lua"))("GuildGatekeeper", ns)
local K = ns.KeyCrafts

local pass = 0
local function check(label, cond)
    if not cond then error("FAIL " .. label, 2) end
    pass = pass + 1
end

-- Officers add and change; members can't.
local sentRecs = {}
K.onChange = function(rec) sentRecs[#sentRecs + 1] = rec end
check("officer adds", K.Set(2330, 171, { 8, 2 }, "Raid; flask | x") == true)
local rec = K.Get(2330)
check("stored with sorted classes", rec and rec.classes == "2.8" and rec.skill == 171 and rec.by == "Olive")
check("note cleaned (no ; or |)", rec.note == "Raid flask  x")
check("change announced", #sentRecs == 1)
local msg = K.Message(rec)
check("message format", msg == "KC1;2330;171;50000;1;2.8;Olive;Raid flask  x")
check("message fits", #msg <= 255)
local back = K.Parse(msg)
check("parse(message) round trip", back and back.id == 2330 and back.classes == "2.8" and back.note == "Raid flask  x" and back.live)
check("second change gets a later ts", K.Set(2330, 171, { 2 }, "") and K.Get(2330).ts == 50001)
officer = false
check("member can't add", K.Set(3000, 171, {}, "") == false and K.Get(3000) == nil)
check("member can't remove", K.Remove(2330) == false and K.Get(2330) ~= nil)
officer = true

-- Good for, localized from the game, sorted by name.
local good = K.GoodFor(K.Set(2330, 171, { 8, 2, 1 }, "") and K.Get(2330))
check("good for: names sorted", #good == 3 and good[1].name == "Mage" and good[3].name == "Warrior")

-- Sync: newest wins; ties settle the same way everywhere; removal travels.
local cur = K.Get(2330)
check("older record ignored", K.Apply(K.Parse(("KC1;2330;171;%d;1;1;Bob;old"):format(cur.ts - 5))) == false)
check("newer record wins", K.Apply(K.Parse(("KC1;2330;171;%d;1;1;Bob;new"):format(cur.ts + 5))) == true
    and K.Get(2330).note == "new")
check("removal record hides it", K.Apply(K.Parse(("KC1;2330;171;%d;0;-;Bob;"):format(cur.ts + 6))) == true
    and K.Get(2330) == nil)
check("removed record still counted for sync", select(1, K.Digest()) == 1 and select(2, K.Digest()) == cur.ts + 6)
check("All() includes removals", #K.All() == 1 and K.All()[1].live == false)
local a = K.Parse("KC1;5;171;70000;1;1;Ann;a")
local b = K.Parse("KC1;5;171;70000;1;1;Bob;b")
K.Apply(a); K.Apply(b)
local first = K.Get(5).by
g.keyCrafts[5] = nil
K.Apply(b); K.Apply(a)
check("equal times: same winner in either order", K.Get(5).by == first)

-- Validation.
check("bad class id rejected", K.Parse("KC1;6;171;1;1;99;Bob;") == nil)
check("non-numeric id rejected", K.Parse("KC1;x;171;1;1;-;Bob;") == nil)
check("color codes in note rejected", K.Parse("KC1;6;171;1;1;-;Bob;|cffff0000x") == nil)
check("far-future ts rejected", K.Parse(("KC1;6;171;%d;1;-;Bob;"):format(now + 100000)) == nil)
check("long note rejected", K.Parse("KC1;6;171;1;1;-;Bob;" .. ("x"):rep(81)) == nil)
check("class list parse", #K.ParseClasses("1.2.2.8") == 3 and K.ParseClasses("1.x") == nil and #K.ParseClasses("-") == 0)

-- Who can make it: from shared recipe lists, online first.
lists = {
    a = { [171] = { ids = { 100, 2330, 5000 } } },
    b = { [171] = { ids = { 2330 } } },
    c = { [171] = { ids = { 100 } } },
}
local A = { guid = "a", name = "Zed", online = false }
local B = { guid = "b", name = "Amy", online = true }
local C = { guid = "c", name = "Cal", online = true }
local who = K.Crafters(2330, { A, B, C })
check("crafters: only those who know it, online first", #who == 2 and who[1] == B and who[2] == A)
check("binary search edges", K.Knows({ 1, 5, 9 }, 1) and K.Knows({ 1, 5, 9 }, 9) and not K.Knows({ 1, 5, 9 }, 6)
    and not K.Knows({}, 1))
local seen = K.Seen({ A, B, C })
local count2330, n = 0, 0
for _, r in ipairs(seen) do
    n = n + 1
    if r.id == 2330 then count2330 = r.count end
end
check("seen: each recipe once, with how many know it", n == 3 and count2330 == 2)

-- Size, author, skill bounds.
local big = { id = 99999999, skill = 99999, ts = 1999999999, live = true,
    classes = K.FormatClasses({ 1,2,3,4,5,6,7,8,9,10,11,12,13,14,15,16,17,18,19,20,21,22,23,24,25,26,27,28,29,30 }),
    by = ("b"):rep(48), note = ("n"):rep(80) }
check("largest record fits one message", #K.Message(big) <= 255)
check("author over 48 bytes rejected", K.Parse("KC1;6;171;1;1;-;" .. ("b"):rep(49) .. ";") == nil)
check("control codes in author rejected", K.Parse("KC1;6;171;1;1;-;B\7ob;") == nil)
check("skill out of range rejected", K.Parse("KC1;6;100000;1;1;-;Bob;") == nil)

-- Removed, then added again.
K.Set(7000, 171, {}, "")
check("remove then re-add", K.Remove(7000) and K.Get(7000) == nil and K.Set(7000, 171, {}, "again")
    and K.Get(7000).note == "again")

-- The cap: a new recipe replaces the oldest removal; with none, it's refused.
g.keyCrafts = {}
for i = 1, K.MAX_RECORDS - 1 do g.keyCrafts[i] = { id = i, skill = 1, ts = 100 + i, live = true, classes = "-", by = "x", note = "" } end
g.keyCrafts[K.MAX_RECORDS] = { id = K.MAX_RECORDS, skill = 1, ts = 1, live = false, classes = "-", by = "x", note = "" }
check("at the cap, a removal makes room", K.Apply(K.Parse("KC1;90000;171;500;1;-;Bob;")) and g.keyCrafts[K.MAX_RECORDS] == nil)
check("full of live crafts: new one refused", K.Apply(K.Parse("KC1;90001;171;500;1;-;Bob;")) == false)
check("...but existing ones still update", K.Apply(K.Parse("KC1;5;171;600;1;-;Bob;upd")) and K.Get(5).note == "upd")

print(("test-keycrafts: %d checks passed"):format(pass))
