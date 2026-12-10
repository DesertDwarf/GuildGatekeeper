-- Tests for Raids.lua: placing and swapping, resizing, the role summary,
-- saved plans, and the shared-plan wire format.
--   cd tools && node run-lua.js test-raids.lua
local now, clock = 70000, 100
_G.GetServerTime = function() return now end
_G.GetTime = function() return clock end

local g = {}
local ns = {
    GuildData = function() return g end,
    Recruit = { Cut = function(text, max) return text:sub(1, max) end },
}
assert(loadfile("../GuildGatekeeper/Raids.lua"))("GuildGatekeeper", ns)
local R = ns.Raids

local pass = 0
local function check(label, cond)
    if not cond then error("FAIL " .. label, 2) end
    pass = pass + 1
end

local function guid(n) return ("Player-1-%08X"):format(n) end
local A, B, C = guid(1), guid(2), guid(3)

-- Placing, moving, swapping.
local p = R.New(10)
check("new plan defaults", p.size == 10 and R.Count(p) == 0)
check("bad size falls back to 10", R.New(25).size == 10)
check("place from the list", R.Place(p, A, 1) and p.slots[1] == A)
check("place B in slot 6", R.Place(p, B, 6) and p.slots[6] == B)
check("move A to an empty slot", R.Place(p, A, 2) and p.slots[2] == A and p.slots[1] == nil)
check("swap A and B", R.Place(p, A, 6) and p.slots[6] == A and p.slots[2] == B)
check("same slot is no change", R.Place(p, A, 6) == false)
check("out-of-range slot refused", R.Place(p, C, 11) == false and R.Place(p, C, 0) == false)
check("from the list onto a taken slot: the sitter leaves", R.Place(p, C, 6) and p.slots[6] == C and R.SlotOf(p, A) == nil)
check("unplace", R.Unplace(p, C) and R.SlotOf(p, C) == nil and R.Unplace(p, C) == false)
check("add fills the first free slot", R.Add(p, A) == 1 and R.Add(p, C) == 3)
check("add refuses someone already in", R.Add(p, A) == nil)

-- Resizing: members in groups that go away move into free slots; the rest leave.
local big = R.New(20)
for i = 11, 20 do big.slots[i] = guid(100 + i) end
big.slots[1] = A
check("shrink: overflow moves into free slots", R.Resize(big, 10) == 1 and R.Count(big) == 10 and big.size == 10)
check("shrink: nothing past the new size", big.slots[11] == nil and big.slots[20] == nil)
check("grow keeps everyone", R.Resize(big, 40) == 0 and R.Count(big) == 10 and big.size == 40)
check("bad size ignored", R.Resize(big, 30) == 0 and big.size == 40)
local full = R.New(10)
check("add to a full plan", (function() for i = 1, 10 do full.slots[i] = guid(200 + i) end return R.Add(full, A) == nil end)())

-- Summary: role counts, classes, warnings.
local byGUID = {
    [A] = { role = "TANK", classFile = "WARRIOR" },
    [B] = { role = "HEALER", classFile = "PRIEST" },
    [C] = { classFile = "MAGE" },
}
local s10 = R.New(10)
s10.slots[1], s10.slots[2], s10.slots[3], s10.slots[4] = A, B, C, guid(999)
local s = R.Summary(s10, byGUID)
check("summary counts", s.filled == 4 and s.roles.TANK == 1 and s.roles.HEALER == 1 and s.roles.unknown == 1 and s.gone == 1)
check("summary classes", s.classes.WARRIOR == 1 and s.classes.MAGE == 1 and s.classes.PRIEST == 1)
check("warns: 1 more tank, 1 more healer, 1 gone", #s.warnings == 3 and s.warnings[1] == "needs 1 more tank"
    and s.warnings[2] == "needs 1 more healer" and s.warnings[3] == "1 no longer in the guild")
s10.size = 40
check("40-player minimums", R.Summary(s10, byGUID).warnings[1] == "needs 2 more tanks"
    and R.Summary(s10, byGUID).warnings[2] == "needs 7 more healers")

-- Saved plans.
check("name cleaned", R.CleanName("  Molten;Core|~\1 ") == "MoltenCore")
check("name capped", #R.CleanName(("x"):rep(80)) == R.NAME_MAX)
check("empty name refused", R.Save("  ;; ", p) == nil)
check("save returns the clean name", R.Save("MC; week 1", p) == "MC week 1")
local loaded = R.Load("MC week 1")
check("load is a copy", loaded and loaded.slots[1] == A and loaded ~= g.raidPlans["MC week 1"])
loaded.slots[1] = nil
check("editing the copy leaves the saved plan", g.raidPlans["MC week 1"].slots[1] == A)
R.Save("BWL", R.New(40))
local list = R.List()
check("list sorted, with counts", #list == 2 and list[1].name == "BWL" and list[2].name == "MC week 1"
    and list[2].count == R.Count(p) and list[1].size == 40)
check("delete", R.Delete("BWL") and R.Load("BWL") == nil and R.Delete("BWL") == false)

-- Wire format.
local enc = R.Encode(p, "MC week 1")
check("encode", enc == "10~MC week 1~1.1-00000001,2.1-00000002,3.1-00000003")
local dec = R.Decode(enc)
check("decode round trip", dec and dec.size == 10 and dec.name == "MC week 1" and dec.slots[1] == A and dec.slots[3] == C)
check("decode: bad size", R.Decode("15~x~") == nil)
check("decode: empty name", R.Decode("10~~1.1-00000001") == nil)
check("decode: slot past the size", R.Decode("10~x~11.1-00000001") == nil)
check("decode: duplicate member", R.Decode("10~x~1.1-00000001,2.1-00000001") == nil)
check("decode: duplicate slot", R.Decode("10~x~1.1-00000001,1.1-00000002") == nil)
check("decode: junk", R.Decode("10~x~1.Player-1-0001") == nil and R.Decode(nil) == nil)
check("encode skips non-player GUIDs", R.Encode({ size = 10, slots = { "Creature-0-1" } }, "x") == "10~x~")

-- A full 40 splits into pieces that each fit, and reassemble.
local raid = R.New(40)
for i = 1, 40 do raid.slots[i] = ("Player-1234-%08X"):format(0x0A000000 + i) end
local msgs = R.Messages(raid, "Naxx 40", 777)
local fits = #msgs > 1
for _, m in ipairs(msgs) do fits = fits and #m <= 255 end
check("40 players: several messages, each <= 255 bytes", fits)
local officer = { guid = "Player-1-0002", name = "Olive" }
local got
for i = #msgs, 1, -1 do got = R.Receive(msgs[i], officer) end   -- out of order
check("reassembled out of order", got and got.name == "Naxx 40" and R.Count(got) == 40 and got.slots[40] == raid.slots[40])
check("bad piece refused", R.Receive("RP1;1;1;1;10~x|y~", officer) == nil)
check("too many parts refused", R.Receive("RP1;1;1;11;abc", officer) == nil)
check("part past the count refused", R.Receive("RP1;1;3;2;abc", officer) == nil)

-- Expired pieces are dropped.
check("first half waits", R.Receive(msgs[1], officer) == nil)
clock = clock + 31
for i = 2, #msgs do got = R.Receive(msgs[i], officer) end
check("after 30 s the first half is gone", got == nil)

-- Shared plans are kept as "<name> (from Sender)", newest 10.
local stored = R.StoreReceived(dec, "Olive-Realm")
check("stored with sender", stored == "MC week 1 (from Olive)" and g.raidPlans[stored].from == "Olive")
for i = 1, 12 do
    now = now + 1
    local q = R.New(10); q.name = "Plan " .. i
    R.StoreReceived(q, "Bob")
end
local received, own = 0, 0
for _, sp in pairs(g.raidPlans) do if sp.from then received = received + 1 else own = own + 1 end end
check("only the newest 10 shared plans kept", received == 10 and g.raidPlans["Plan 12 (from Bob)"] ~= nil
    and g.raidPlans["Plan 2 (from Bob)"] == nil and g.raidPlans[stored] == nil)
check("own plans untouched", own == 1 and g.raidPlans["MC week 1"] ~= nil)

-- A received plan never overwrites an officer's own plan, even with a 40-character name.
local longName = "Molten Core week 12 main raid group A ok"
check("long name is exactly 40", #longName == 40)
local mine = R.New(10); mine.slots[1] = A
R.Save(longName, mine)
local back = R.New(10); back.name = longName; back.slots[1] = C
local kept = R.StoreReceived(back, "Bobby-Realm")
check("received name keeps its suffix and fits", kept:find(" %(from Bobby%)$") and #kept <= R.NAME_MAX)
check("own plan untouched by a long shared name", g.raidPlans[longName].slots[1] == A and g.raidPlans[longName].from == nil)
R.Save("Ony (from Bob)", mine)
local q = R.New(10); q.name = "Ony"
local again = R.StoreReceived(q, "Bob")
check("own plan named like a shared one: shared copy gets a number", again == "Ony 2 (from Bob)"
    and g.raidPlans["Ony (from Bob)"].from == nil)

-- Reassembly: a reused id with a different count replaces the old pieces;
-- one officer can have at most 3 plans arriving at once.
clock = clock + 100
check("first count", R.Receive("RP1;9;1;2;10~a", officer) == nil)
check("same id, new count replaces", R.Receive("RP1;9;1;1;10~Solo~", officer) ~= nil)
for id = 20, 23 do R.Receive(("RP1;%d;1;2;10~p%d"):format(id, id), officer) end
check("oldest open plan from that officer dropped", R.Receive("RP1;20;2;2;~", officer) == nil)
check("a newer one still completes", R.Receive("RP1;23;2;2;~", officer) ~= nil)

print(("all %d checks passed"):format(pass))
