-- Tests for Recipes.lua: encoding, reading the profession window, change
-- detection, digests, reassembly, and lookups for the Professions page.
--   cd tools && node run-lua.js test-recipes.lua
local now = 1000
local timers = {}
local function stub(name, value) _G[name] = value end
stub("C_Timer", { After = function(_, fn) timers[#timers + 1] = fn end })
local function runTimers() while #timers > 0 do table.remove(timers, 1)() end end
stub("GetServerTime", function() return now end)
stub("GetTime", function() return now end)
stub("InCombatLockdown", function() return false end)
local profs = { "Alchemy", "Herbalism" }
stub("GetProfessions", function() return 1, 2 end)
stub("GetProfessionInfo", function(i) return profs[i] end)
local spellNames = { [2330] = "Minor Healing Potion", [2332] = "Minor Rejuvenation Potion", [3170] = "Weak Troll's Blood Elixir" }
stub("C_Spell", { GetSpellName = function(id) return spellNames[id] end })

-- A fake profession window.
local window = { linked = false, base = { professionID = 171, professionName = "Alchemy" },
    ids = { 3170, 2330, 2332, 9999 }, learned = { [2330] = true, [2332] = true, [3170] = true },
    recipeProf = "Alchemy" }
stub("C_TradeSkillUI", {
    IsTradeSkillLinked = function() return window.linked end,
    IsTradeSkillGuild = function() return false end,
    GetBaseProfessionInfo = function() return window.base end,
    GetAllRecipeIDs = function() return window.ids end,
    GetRecipeInfo = function(id) return { learned = window.learned[id] == true } end,
    GetProfessionInfoByRecipeID = function() return { professionName = window.recipeProf } end,
    GetTradeSkillDisplayName = function(skill) return skill == 171 and "Alchemy" or nil end,
})

local events = {}
local g = { members = {} }
local ns = {
    On = function(event, fn) events[event] = fn end,
    Safe = function(v) return v end,
    GuildData = function() return g end,
    cdb = {},
}
assert(loadfile("../GuildGatekeeper/Recipes.lua"))("GuildGatekeeper", ns)
local R = ns.Recipes

local pass = 0
local function check(label, cond)
    if not cond then error("FAIL " .. label, 2) end
    pass = pass + 1
end

-- Encoding round trip, sizes.
local ids = {}
for i = 1, 400 do ids[i] = 1000 + i * i end   -- growing gaps
local pieces = R.Encode(ids)
check("several pieces", #pieces > 1)
local fits = true
for _, p in ipairs(pieces) do
    if #p > R.PIECE or #("RL1;171;7fffffff;40;40;" .. p) > 255 then fits = false end
end
check("every piece fits one message", fits)
local back = R.Decode(table.concat(pieces, ","))
local same = back and #back == #ids
for i = 1, #ids do same = same and back[i] == ids[i] end
check("decode(encode(ids)) == ids", same)
check("compact: ~80 recipes per message", #R.Encode({ 2330, 2331, 2332, 2333, 2334 })[1] < 15)
check("malformed: not base 36", R.Decode("12,ZZ") == nil)
check("malformed: zero delta (not increasing)", R.Decode("12,0") == nil)
check("malformed: empty token", R.Decode("12,,3") == nil)
check("malformed: empty", R.Decode("") == nil)
check("hash changes with the list", R.Hash({ 1, 2, 3 }) ~= R.Hash({ 1, 2, 4 }) and R.Hash({ 1, 2 }) ~= R.Hash({ 1, 2, 0 }))

-- Reading my profession window.
local changes = 0
R.onChange = function() changes = changes + 1 end
events.TRADE_SKILL_SHOW()
runTimers()
local mine = ns.cdb.recipes and ns.cdb.recipes[171]
check("learned recipes stored, sorted", mine and #mine.ids == 3 and mine.ids[1] == 2330 and mine.ids[3] == 3170)
check("change reported", changes == 1)
events.TRADE_SKILL_LIST_UPDATE()
runTimers()
check("same list: no change", changes == 1)
window.learned[9999] = true
events.TRADE_SKILL_LIST_UPDATE()
runTimers()
check("new recipe learned: change", changes == 2 and #ns.cdb.recipes[171].ids == 4)

window.linked = true
window.learned[9999] = nil
events.TRADE_SKILL_SHOW()
runTimers()
check("linked window (someone else's recipes) ignored", changes == 2 and #ns.cdb.recipes[171].ids == 4)
window.linked = false

window.base = { professionID = 164, professionName = "Blacksmithing" }
events.TRADE_SKILL_SHOW()
runTimers()
check("a profession I don't have ignored", ns.cdb.recipes[164] == nil)

window.base = { professionID = 182, professionName = "Herbalism" }
window.recipeProf = "Alchemy"   -- the window still holds the previous list
events.TRADE_SKILL_SHOW()
runTimers()   -- retries up to 4 times, then gives up
check("stale list from the previous profession not stored", ns.cdb.recipes[182] == nil)
window.base = { professionID = 171, professionName = "Alchemy" }

-- Digest, messages.
check("digest names my lists", R.DigestMessage() == "RD1;171:" .. ns.cdb.recipes[171].hash)
local msgs = R.Messages(171)
check("one message for a short list", #msgs == 1 and msgs[1]:match("^RL1;171;%x+;1;1;[0-9a-z,]+$"))
profs = { "Herbalism" }   -- dropped Alchemy
check("dropped profession leaves the digest", R.DigestMessage() == "RD1;-")
profs = { "Alchemy", "Herbalism" }

-- Receiving.
local SENDER = { guid = "Player-1-0002", name = "Olive" }
local hash = R.Hash(ids)
local function msg(i) return ("RL1;171;%s;%d;%d;%s"):format(hash, i, #pieces, pieces[i]) end
check("list nobody asked for rejected", R.Receive(msg(1), SENDER) == false)
for i = 2, #pieces do R.Receive(msg(i), SENDER) end
check("...even when all pieces arrive", g.members[SENDER.guid] == nil)
check("digest asks for it", R.ApplyDigest(SENDER.guid, "171:" .. hash)[1] == 171)
check("partial list not stored", R.Receive(msg(2), SENDER) == false and g.members[SENDER.guid] == nil)
for i = #pieces, 3, -1 do R.Receive(msg(i), SENDER) end
check("last piece completes it", R.Receive(msg(1), SENDER) == true)
check("stored with hash", g.members[SENDER.guid].recipes[171].hash == hash and #g.members[SENDER.guid].recipes[171].ids == 400)
check("same list again: nothing to do", R.Receive(msg(1), SENDER) == false)
R.ApplyDigest(SENDER.guid, "171:" .. hash .. ",164:deadbeef")
check("bad hash rejected", R.Receive("RL1;164;deadbeef;1;1;1,2,3", SENDER) == false and g.members[SENDER.guid].recipes[164] == nil)
check("a hash the digest didn't name rejected", R.Receive(("RL1;164;%s;1;1;1,1,1"):format(R.Hash({ 1, 2, 3 })), SENDER) == false)
check("too many lists in one digest ignored", #R.ApplyDigest(SENDER.guid, "1:a,2:a,3:a,4:a,5:a,6:a,7:a,8:a,9:a") == 0)
R.ApplyDigest(SENDER.guid, "171:" .. hash .. ",164:deadbeef")
check("garbage rejected", R.Receive("RL1;164;ab;1;1;|cffff0000x", SENDER) == false)
check("too many parts rejected", R.Receive("RL1;164;ab;1;99;1", SENDER) == false)

-- Half-received lists expire; a sender keeps at most 2 waiting.
do
    local big = {}
    for i = 1, 300 do big[i] = 5000 + i * 101 end
    local bp, bh = R.Encode(big), R.Hash(big)
    check("big list has several pieces", #bp >= 3)
    local OTHER = { guid = "Player-1-0009", name = "Ozzy" }
    R.ApplyDigest(OTHER.guid, "202:" .. bh)
    R.Receive(("RL1;202;%s;1;%d;%s"):format(bh, #bp, bp[1]), OTHER)
    now = now + 31   -- the rest arrives too late: piece 1 has expired
    for i = 2, #bp do R.Receive(("RL1;202;%s;%d;%d;%s"):format(bh, i, #bp, bp[i]), OTHER) end
    check("expired piece: list not completed", not (g.members[OTHER.guid] and g.members[OTHER.guid].recipes))
    R.Receive(("RL1;202;%s;1;%d;%s"):format(bh, #bp, bp[1]), OTHER)
    check("resent piece completes it", g.members[OTHER.guid].recipes[202] ~= nil)
end
local want, dropped = R.ApplyDigest(SENDER.guid, "171:" .. hash .. ",197:abc")
check("digest: asks only for the missing list", #want == 1 and want[1] == 197 and not dropped)
want, dropped = R.ApplyDigest(SENDER.guid, "197:abc")
check("digest without a list drops it", dropped and g.members[SENDER.guid].recipes[171] == nil)
check("malformed digest ignored", #R.ApplyDigest(SENDER.guid, "x:y") == 0)

-- Lookups.
local ME = { guid = "me", isSelf = true }
check("my lists by name", R.For(ME, "Alchemy") ~= nil and #R.For(ME, "Alchemy") == 4)
local matching = R.Matching(R.For(ME, "Alchemy"), "potion")
check("search matches names, any case, sorted", #matching == 2 and matching[1] == "Minor Healing Potion")
check("empty search lists every known name (unknown IDs skipped)", #R.Matching(R.For(ME, "Alchemy"), "") == 3)
R.ApplyDigest(SENDER.guid, "171:" .. R.Hash({ 2330 }))
R.Receive(("RL1;171;%s;1;1;%s"):format(R.Hash({ 2330 }), R.Encode({ 2330 })[1]), SENDER)
local OLIVE = { guid = SENDER.guid }
check("a guildmate's list by profession name", R.For(OLIVE, "Alchemy") and R.For(OLIVE, "Alchemy")[1] == 2330)
check("other profession: nil", R.For(OLIVE, "Tailoring") == nil)
check("profession names: game's, then English fallback", R.ProfessionName(171) == "Alchemy" and R.ProfessionName(197) == "Tailoring")

print(("test-recipes: %d checks passed"):format(pass))
