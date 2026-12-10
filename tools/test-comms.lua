-- Offline test for Comms.lua: feeds fake addon messages from fake guildmates
-- and checks what is stored and what gets sent back.
--   cd tools && node run-lua.js test-comms.lua
local now = 5000
local timers = {}
local function stub(name, value) _G[name] = value end
stub("Enum", { ClubMemberPresence = { Offline = 3 }, SendAddonMessageResult = { Success = 0, AddonMessageThrottle = 3 } })
stub("C_Timer", {
    After = function(_, fn) timers[#timers + 1] = fn end,
    NewTimer = function() return { Cancel = function() end } end,
    NewTicker = function(_, fn) _G.__pump = fn; return { Cancel = function() _G.__pump = nil end } end,
})
local function runTimers() while #timers > 0 do table.remove(timers, 1)() end end
stub("GetServerTime", function() return now end)
stub("GetTime", function() return now end)
stub("time", function() return now end)
stub("UnitGUID", function() return "Player-1-AAAA" end)
stub("UnitName", function() return "Me Self" end)
stub("IsInGuild", function() return true end)
local isGM = false
stub("IsGuildLeader", function() return isGM end)
stub("CanGuildPromote", function() return true end)
local rankNames = { "Guild Master", "Pastor", "Officer", "Member" }
stub("GuildControlGetNumRanks", function() return #rankNames end)
stub("GuildControlGetRankName", function(i) return rankNames[i] end)
stub("strtrim", function(s) return (s:gsub("^%s+", ""):gsub("%s+$", "")) end)
stub("wipe", function(t) for k in pairs(t) do t[k] = nil end return t end)
stub("strsplit", function(sep, text)
    local out = {}
    for field in (text .. sep):gmatch("(.-)" .. sep:gsub("%p", "%%%0")) do out[#out + 1] = field end
    return table.unpack(out)
end)
stub("GetProfessions", function() return 1, 2 end)
stub("GetProfessionInfo", function(i)
    if i == 1 then return "Leatherworking", nil, 52, 75 end
    return "Skinning", nil, 96, 150
end)
stub("C_SpecializationInfo", {
    GetSpecialization = function() return 1 end,
    GetSpecializationInfo = function() return 65, "Holy" end,
})
stub("GetSpecializationInfoByID", function(id)
    if id == 65 then return 65, "Holy", "", 0, "HEALER", "PALADIN", "Paladin" end
    if id == 70 then return 70, "Retribution", "", 0, "DAMAGER", "PALADIN", "Paladin" end
    if id == 1486 then return 1486, "Paladin", "", 0, "DAMAGER", "PALADIN", "Paladin" end
end)
stub("CreateFrame", function() return { RegisterEvent = function() end, SetScript = function() end } end)
local sent = {}
stub("C_ChatInfo", {
    RegisterAddonMessagePrefix = function() return true end,
    SendAddonMessage = function(prefix, text, channel, target)
        sent[#sent + 1] = { text = text, channel = channel, target = target }
        return 0
    end,
})
stub("StaticPopupDialogs", {})
stub("StaticPopup_Show", function() end)
stub("YES", "Yes"); stub("NO", "No")

local handlers = {}
local g = { links = {}, members = {} }
local ns = {
    On = function(event, fn) handlers[event] = handlers[event] or {}; table.insert(handlers[event], fn) end,
    Safe = function(v) return v end,
    IsSecret = function() return false end,
    InMessagingLockdown = function() return false end,
    GuildData = function() return g end,
    Print = function() end,
    version = "0.2.0-dev",
    db = { settings = { shareData = true } },
}
for _, f in ipairs({ "Bank", "Roster", "Alts", "Declared", "Roles", "Promotions", "Recruit", "Recipes", "KeyCrafts", "Raids", "History", "Comms", "Inspect" }) do
    assert(loadfile("../GuildGatekeeper/" .. f .. ".lua"))("GuildGatekeeper", ns)
end
local Roster, Alts, Comms = ns.Roster, ns.Alts, ns.Comms

local function member(guid, name, order, online)
    local e = { guid = guid, name = name, rankName = rankNames[order], rankOrder = order, zone = "", note = "",
                officerNote = "", professions = "Mining", online = online ~= false, hoursOffline = 0 }
    Roster.UpdateSearchText(e)
    return e
end
local GM = member("Player-1-0001", "Grand Master", 1)
local OFF = member("Player-1-0002", "Olive Officer", 3)
local MEM = member("Player-1-0003", "Manny Member", 4)
local ALT = member("Player-1-0004", "Alty Alt", 4)
local ME = member("Player-1-AAAA", "Me Self", 3); ME.isSelf = true
Roster.members = { GM, OFF, MEM, ALT, ME }
Roster.byGUID = {}
for _, e in ipairs(Roster.members) do Roster.byGUID[e.guid] = e end
Roster.myRankOrder = 3

local function receive(text, sender, channel)
    for _, fn in ipairs(handlers.CHAT_MSG_ADDON) do fn("CHAT_MSG_ADDON", "GGuard", text, channel or "GUILD", sender) end
    runTimers()
end
local function drain()
    while _G.__pump do _G.__pump() end
    local out = sent; sent = {}; return out
end
local pass = 0
local function check(label, cond)
    if not cond then error("FAIL " .. label, 2) end
    pass = pass + 1
end
local function esc(text) return (text:gsub("%p", "%%%0")) end
local function anySent(list, pattern, target)
    for _, m in ipairs(list) do
        if m.text:match(pattern) and (target == nil or m.target == target) then return true end
    end
    return false
end

-- 1. Self report format.
Comms.BroadcastSelf()
local out = drain()
check("self report sent to GUILD", out[1] and out[1].channel == "GUILD")
check("self report fields", out[1].text == "S1;0.2.0-dev;65;Holy;-;Leatherworking:52:75;Skinning:96:150")

-- 2. A guildmate's report is stored and shown; GUILD hello gets one whispered reply.
receive("S1;0.2.0-dev;70;Retribution;58;Mining:120:150;Blacksmithing:110:150", "Manny Member")
Alts.NotifyChanged(); Roster.Reannotate()
check("report stored", g.members[MEM.guid] and g.members[MEM.guid].reported.specName == "Retribution")
check("professions replaced with levels", MEM.professions == "Mining 120/150 · Blacksmithing 110/150")
check("ilvl parsed", MEM.reported.ilvl == 58)
check("GG user remembered with version", MEM.ggVersion == "0.2.0-dev" and g.members[MEM.guid].gg.ts ~= nil)
check("GG users counted", Comms.CountUsers() == 1)
do local l = Roster.Filter({ text = "", ggOnly = true }); local ok = #l == 2; for _, e in ipairs(l) do ok = ok and (e.isSelf or e == MEM) end; check("runs-GG filter: me and the sender", ok) end
out = drain()
check("whispered our report back", anySent(out, "^S1;", "Manny Member"))
receive("S1;0.2.0-dev;70;Retribution;58;-;-", "Manny Member")
out = drain()
check("no second reply", not anySent(out, "^S1;", "Manny Member"))
receive("S1;0.2.0-dev;1486;Paladin;20;-;-", "Manny Member")
check("Forever placeholder spec dropped", g.members[MEM.guid].reported.specName == nil and g.members[MEM.guid].reported.ilvl == 20)
receive("S1;0.2.0-dev;0;Beast Mastery;20;-;-", "Manny Member")
check("talent-tree spec kept", g.members[MEM.guid].reported.specName == "Beast Mastery")
receive("S1;x;0;;-;-;-", "Stranger Danger")
check("unknown sender ignored", g.members["Stranger"] == nil)

-- 3. Links from a Member are rejected without a GM threshold; GM's are accepted.
receive("L1;" .. ALT.guid .. ";" .. MEM.guid .. ";6000", "Manny Member")
check("member link rejected", Alts.MainOf(ALT.guid) == nil)
receive("L1;" .. ALT.guid .. ";" .. GM.guid .. ";6000", "Grand Master")
check("GM link accepted", Alts.MainOf(ALT.guid) == GM.guid)

-- 4. Threshold only from the GM; then an Officer's links are accepted, a Member's still not.
receive("T1;3;Officer;6100", "Olive Officer")
check("officer can't set threshold", Alts.Threshold() == nil)
receive("T1;3;Officer;6100", "Grand Master")
check("GM threshold accepted", Alts.Threshold() == 3)
receive("L1;" .. ALT.guid .. ";" .. OFF.guid .. ";6200", "Olive Officer")
check("officer link accepted", Alts.MainOf(ALT.guid) == OFF.guid)
receive("U1;" .. ALT.guid .. ";6300", "Manny Member")
check("member unlink rejected", Alts.MainOf(ALT.guid) == OFF.guid)

-- 5. Older records don't overwrite newer ones; tombstones win when newer.
receive("L1;" .. ALT.guid .. ";" .. GM.guid .. ";6150", "Grand Master")
check("older link ignored", Alts.MainOf(ALT.guid) == OFF.guid)
receive("U1;" .. ALT.guid .. ";6400", "Grand Master")
check("newer unlink applied", Alts.MainOf(ALT.guid) == nil)
receive("L1;" .. ALT.guid .. ";" .. GM.guid .. ";6350", "Olive Officer")
check("stale relink blocked by tombstone", Alts.MainOf(ALT.guid) == nil)
receive("L1;not-a-guid;" .. GM.guid .. ";7000", "Grand Master")
check("malformed GUID ignored", Alts.MainOf("not-a-guid") == nil)

-- 6. Digest: someone newer -> we request; we're a linker -> we serve all records.
drain()
receive("D1;5;9999", "Olive Officer", "WHISPER")
out = drain()
check("asked newer peer for links", anySent(out, "^Q1$", "Olive Officer"))
receive("Q1", "Grand Master", "WHISPER")
out = drain()
check("served records on request", anySent(out, "^U1;" .. esc(ALT.guid), "Grand Master"))

-- 7. Local edits broadcast to GUILD.
Alts.Link(MEM.guid, GM.guid)
out = drain()
check("local link broadcast", anySent(out, "^L1;" .. esc(MEM.guid) .. ";" .. esc(GM.guid)))

-- 8. Whispers to offline members are not sent.
MEM.online = false
receive("H1;0.2.0-dev", "Olive Officer")   -- already greeted? first H1 from Olive: answers
OFF.online = false
receive("H1;x", "Grand Master")
GM.online = false
out = drain()
check("no whispers to offline players", not anySent(out, ".", "Grand Master"))

-- 9. Sharing off: no self report on hello replies.
ns.db.settings.shareData = false
GM.online = true
local fresh = member("Player-1-0009", "New Person", 4)
table.insert(Roster.members, fresh); Roster.byGUID[fresh.guid] = fresh
receive("H1;x", "New Person")
out = drain()
check("no report when not sharing", not anySent(out, "^S1;", "New Person"))

-- 10. Our own echoed broadcast is ignored even when UnitName doesn't match
--     the roster name (the bug Ric hit on 2026-11-12).
ns.db.settings.shareData = true
stub("UnitName", function() return "Me" end)
drain()
receive("S1;0.2.0-dev;65;Holy;-;-;-", "Me Self")
out = drain()
check("own echo not stored", not (g.members[ME.guid] and g.members[ME.guid].reported))
check("no reply to ourselves", #out == 0)
check("self not counted", Comms.CountReporters() == 1)   -- only Manny shared

-- 11. Retail cross-realm names: exact "Name-Realm" wins over a same-named local member.
local localBob = member("Player-1-00B1", "Bob", 4)
local farBob = member("Player-2-00B2", "Bob-Farshore", 4)
table.insert(Roster.members, localBob); Roster.byGUID[localBob.guid] = localBob
table.insert(Roster.members, farBob); Roster.byGUID[farBob.guid] = farBob
receive("S1;v;0;;-;Alchemy:10:75;-", "Bob-Farshore")
check("cross-realm report goes to Bob-Farshore", g.members[farBob.guid] and g.members[farBob.guid].reported)
check("not to local Bob", not (g.members[localBob.guid] and g.members[localBob.guid].reported))
receive("S1;v;0;;-;Mining:5:75;-", "Bob-Homerealm")   -- our own realm: roster shows plain "Bob"
check("same-realm sender maps to plain name", g.members[localBob.guid] and g.members[localBob.guid].reported)

-- Declared mains (M1): each character speaks only for itself.
local Declared = ns.Declared
local M, A = MEM.guid, ALT.guid
receive("M1;" .. M .. ";5000", "Alty Alt")
Roster.Reannotate()
check("declared alt", ALT.declaredMain == M and MEM.declaredAlts and MEM.declaredAlts[1] == A)
check("main isn't its own alt", MEM.declaredMain == nil)
receive("M1;" .. A .. ";4000", "Alty Alt")
check("older statement ignored", g.declared[A].main == M)
receive("M1;-;6000", "Alty Alt")
check("cleared", g.declared[A].main == nil)
receive("M1;" .. GM.guid .. ";7000", "Manny Member")
check("only the sender's own record is set", g.declared[GM.guid] == nil and g.declared[M].main == GM.guid)
receive("M1;bogus;8000", "Manny Member")
check("bad GUID ignored", g.declared[M].ts == 7000)

-- Our own declaration: picker list, message, broadcast, own record.
g.myChars = { [ME.guid] = "Me Self", [OFF.guid] = "Olive Officer" }
check("own characters", #Declared.MyCharacters() == 2)
check("no message before declaring", Declared.Message() == nil)
drain()
Declared.SetMyMain(OFF.guid)
check("message", Declared.Message():find("M1;" .. OFF.guid .. ";", 1, true) == 1)
check("broadcast on change", anySent(drain(), "^M1;", nil))
check("own record", ME.declaredMain == OFF.guid)

-- Shared gear (G1): attached to the sender's report, kept when a new S1 arrives.
receive("G1;1:19019,16:12345", "Manny Member")
check("gear stored", g.members[MEM.guid].reported.items[16] == 12345 and g.members[MEM.guid].reported.gearTs)
receive("S1;0.2.0-dev;70;Retribution;60;-;-", "Manny Member")
check("gear kept across reports", g.members[MEM.guid].reported.items[1] == 19019)
receive("G1;1:19019,99:5", "Manny Member")
check("bad slot rejects the message", g.members[MEM.guid].reported.items[99] == nil and g.members[MEM.guid].reported.items[16] == 12345)
receive("G1;1:1", "Grand Master")
check("gear without a report ignored", not (g.members[GM.guid] and g.members[GM.guid].reported))
stub("GetInventoryItemID", function(_, slot) return ({ [1] = 111, [16] = 222 })[slot] end)
drain()
Comms.BroadcastSelf()
out = drain()
check("gear follows the self report", out[1].text:find("^S1;") and out[2] and out[2].text == "G1;1:111,16:222")
stub("GetInventoryItemID", nil)

-- Talent points per tree (TP1, Forever): attached to the report, kept across S1.
receive("TP1;Holy:31,Shadow:20,Discipline:0", "Manny Member")
local tal = g.members[MEM.guid].reported.talents
check("talents stored", tal and #tal == 3 and tal[1].name == "Holy" and tal[1].points == 31 and tal[3].points == 0)
receive("S1;0.2.0-dev;70;Retribution;60;-;-", "Manny Member")
check("talents kept across reports", g.members[MEM.guid].reported.talents == tal)
receive("TP1;Holy:31,Shadow:200", "Manny Member")
check("too many points rejects the message", g.members[MEM.guid].reported.talents == tal)
receive("TP1;Holy:31", "Manny Member")
check("one tree rejects the message", g.members[MEM.guid].reported.talents == tal)
receive("TP1;Holy:1,Shadow:2", "Grand Master")
check("talents without a report ignored", not (g.members[GM.guid] and g.members[GM.guid].reported))
check("parse rejects junk", Comms.ParseTalents("Holy;31") == nil and Comms.ParseTalents("") == nil
    and Comms.ParseTalents(("A:1,"):rep(6) .. "A:1") == nil)
check("retail sends no talents", Comms.BuildTalents() == nil)
ns.Inspect.SelfTalents = function() return { { name = "Beast: Mastery", points = 21 }, { name = "Marks,man", points = 5 } } end
check("talent message strips separators", Comms.BuildTalents() == "TP1;Beast Mastery:21,Marksman:5")
-- 14 Cyrillic letters (28 bytes) + "Ж" would end mid-letter at 30 bytes if cut blindly.
ns.Inspect.SelfTalents = function() return { { name = "Ab" .. ("Ж"):rep(15), points = 1 }, { name = "x", points = 0 } } end
check("long names cut on a whole letter", Comms.BuildTalents() == "TP1;Ab" .. ("Ж"):rep(14) .. ":1,x:0")
check("received names with escape codes rejected", Comms.ParseTalents("|cffff0000Holy|r:31,Shadow:0") == nil
    and Comms.ParseTalents("Holy|T1:0:0|t:31,Shadow:0") == nil)
ns.Inspect.SelfTalents = function() return { { name = "Beast: Mastery", points = 21 }, { name = "Marks,man", points = 5 } } end
drain()
Comms.BroadcastSelf()
out = drain()
check("talents follow the self report", out[1].text:find("^S1;") and out[#out].text == "TP1;Beast Mastery:21,Marksman:5")
ns.Inspect.SelfTalents = function() return nil end

-- Officers-only pages (P1): only from the GM; newer wins; hidden below the officer rank.
receive("P1;audit;9000", "Olive Officer")
check("officer can't set pages", not Alts.OfficersOnly("audit"))
receive("P1;audit,inactive,bogus;9000", "Grand Master")
check("GM pages accepted; old and unknown keys ignored", Alts.OfficersOnly("audit")
    and not Alts.OfficersOnly("inactive") and not Alts.OfficersOnly("bogus"))
check("officer still sees it", not Alts.PageHidden("audit"))
Roster.myRankOrder = 4
check("hidden below the officer rank", Alts.PageHidden("audit"))
Roster.myRankOrder = 3
receive("P1;-;8000", "Grand Master")
check("older pages ignored", Alts.OfficersOnly("audit"))
isGM = true
drain()
Alts.SetOfficersOnly("inactive", true)
check("old inactive key can't be set", not Alts.OfficersOnly("inactive"))
Alts.SetOfficersOnly("audit", false)
check("GM can clear, and it's broadcast", not Alts.OfficersOnly("audit")
    and anySent(drain(), "^P1;%-;%d+$", nil))
Alts.SetOfficersOnly("audit", true)
check("GM never hidden", not Alts.PageHidden("audit"))
isGM = false

-- Promotion rules (R1): only from the GM; newer wins; malformed lists are dropped.
local P = ns.Promotions
receive("R1;9100;4,14,20,7", "Olive Officer")
check("officer can't set rules", not P.HasRules())
receive("R1;9100;4,14,20,7|2,1,1,1", "Grand Master")
check("rule for rank 2 (promotes to GM) rejects the list", not P.HasRules())
receive("R1;9100;4,14,20,7", "Grand Master")
local rules = P.Rules()
check("GM rules accepted, named from our ranks", rules[4] and rules[4].name == "Member" and rules[4].days == 14
    and rules[4].level == 20 and rules[4].online == 7)
receive("R1;9000;3,1,1,1", "Grand Master")
check("older rules ignored", P.Rules()[3] == nil and P.Rules()[4] ~= nil)
isGM = true
drain()
P.SetRules({ [3] = { days = 30, level = 0, online = 0 }, [4] = { days = 14, level = 20, online = 7 } })
check("GM rules broadcast", anySent(drain(), "^R1;%d+;3,30,0,0|4,14,20,7$", nil))
local NEW = member("Player-1-0009", "Newt Newcomer", 4)
Roster.members[#Roster.members + 1] = NEW
Roster.byGUID[NEW.guid] = NEW
receive("H1;0.2.0-dev", "Newt Newcomer")
check("rules sent to a new GG user", anySent(drain(), "^R1;%d+;3,30,0,0|4,14,20,7$", "Newt Newcomer"))
P.SetRules({})
check("GM can clear the rules", not P.HasRules() and P.Message():find("^R1;%d+;%-$") ~= nil)

-- Recruiting message (RC1): the GM's goes to everyone; newcomers get it from the GM.
local Rc = ns.Recruit
drain()
check("GM saves the recruiting message", Rc.SetText("Recruiting; all welcome", "Me Self"))
check("recruiting message broadcast", anySent(drain(), "^RC1;%d+;0;1;1;Recruiting; all welcome$", nil))
local REX = member("Player-1-0011", "Rex Recruit", 4)
Roster.members[#Roster.members + 1] = REX
Roster.byGUID[REX.guid] = REX
receive("H1;0.2.0-dev", "Rex Recruit")
check("recruiting message sent to a new GG user", anySent(drain(), "^RC1;%d+;0;1;1;Recruiting", "Rex Recruit"))
isGM = false
g.recruit = nil
receive("RC1;5000;1;1;1;Fake", "Manny Member")
check("member can't set the recruiting message", Rc.Get() == nil)
receive("RC1;5000;1;1;1;From the GM", "Grand Master")
check("GM's recruiting message received", Rc.Get() and Rc.Get().text == "From the GM" and Rc.Get().allowOfficers)

-- Chosen roles: O1 (own), O2 (officers); officer > player > automatic.
local Ro = ns.Roles
receive("T1;3;Officer;99000", "Grand Master")        -- officers: rank 3 and higher
MEM.role = nil
Roster.Reannotate()
local autoRole = MEM.role
receive("O1;HEALER;10000", "Manny Member")
Roster.Reannotate()
check("own role applies", MEM.role == "HEALER" and MEM.roleSource == "player" and MEM.autoRole == autoRole)
receive("O1;TANK;9000", "Manny Member")
check("older own role ignored", g.roles[MEM.guid].own.role == "HEALER")
receive("O1;WIZARD;11000", "Manny Member")
check("bad role ignored", g.roles[MEM.guid].own.ts == 10000)
receive("O2;" .. OFF.guid .. ";TANK;11000", "Manny Member")
check("non-officer O2 rejected", not (g.roles[OFF.guid] and g.roles[OFF.guid].officer))
receive("O2;" .. MEM.guid .. ";DAMAGER;11000", "Olive Officer")
Roster.Reannotate()
check("officer role wins", MEM.role == "DAMAGER" and MEM.roleSource == "officer" and MEM.roleBy == "Olive Officer")
receive("O1;TANK;12000", "Manny Member")
Roster.Reannotate()
check("player's newer choice still loses to the officer", MEM.role == "DAMAGER")
receive("O2;" .. MEM.guid .. ";-;13000", "Olive Officer")
Roster.Reannotate()
check("officer hands it back", MEM.role == "TANK" and MEM.roleSource == "player")
receive("O1;-;14000", "Manny Member")
Roster.Reannotate()
check("player back to automatic", MEM.role == autoRole and MEM.roleSource == "auto")
drain()
Ro.SetMyRole("HEALER")
check("own role broadcast", anySent(drain(), "^O1;HEALER;%d+$", nil) and ME.role == "HEALER")
check("own role message", Ro.Message():find("^O1;HEALER;") ~= nil)
check("officer sets a role", Ro.SetOfficerRole(ALT.guid, "TANK") and ALT.role == "TANK" and ALT.roleSource == "officer" and ALT.roleBy ~= nil)
check("officer role broadcast with who chose it", anySent(drain(), "^O2;" .. esc(ALT.guid) .. ";TANK;%d+;Me$", nil))
receive("O2;" .. GM.guid .. ";HEALER;20000;Olive Officer", "Grand Master")
check("relayed record keeps who chose it", g.roles[GM.guid].officer.by == "Olive Officer")
local NEW2 = member("Player-1-0010", "Nora Newcomer", 4)
Roster.members[#Roster.members + 1] = NEW2
Roster.byGUID[NEW2.guid] = NEW2
receive("H1;0.2.0-dev", "Nora Newcomer")
out = drain()
check("newcomer gets our role and an officer-role digest, not the records", anySent(out, "^O1;HEALER;", "Nora Newcomer")
    and anySent(out, "^OD;3;20000$", "Nora Newcomer") and not anySent(out, "^O2;", "Nora Newcomer"))
receive("OQ", "Nora Newcomer", "WHISPER")
out = drain()
check("OQ gets every officer record", anySent(out, "^O2;" .. esc(ALT.guid) .. ";TANK;%d+;Me$", "Nora Newcomer")
    and anySent(out, "^O2;" .. esc(GM.guid) .. ";HEALER;20000;Olive Officer$", "Nora Newcomer"))
receive("OQ", "Nora Newcomer", "WHISPER")
check("OQ answered once a minute", #drain() == 0)
-- Behind: ask the officer who offered a digest; up to date: don't.
OFF.online = true
-- Negative cases first, so the 30 s request limit can't make them pass.
receive("OD;1;100", "Olive Officer", "WHISPER")
check("up to date: no OQ", not anySent(drain(), "^OQ$", nil))
receive("OD;5;99999", "Manny Member", "WHISPER")
check("digest from a non-officer ignored", not anySent(drain(), "^OQ$", nil))
receive("OD;5;99999", "Olive Officer", "WHISPER")
check("behind: asks with OQ", anySent(drain(), "^OQ$", "Olive Officer"))
receive("OD;5;99999", "Olive Officer", "WHISPER")
check("asks at most every 30 s", not anySent(drain(), "^OQ$", nil))
now = now + 31
receive("OD;5;99999", "Olive Officer", "WHISPER")
check("asks again after 30 s", anySent(drain(), "^OQ$", "Olive Officer"))


-- Recipe lists (Recipes.lua): digest -> request -> pieces -> stored.
ns.cdb = { recipes = {} }
local R = ns.Recipes
local manyIds = {}
for i = 1, 150 do manyIds[i] = 2000 + i * 7 end
local mannyMsgs = {}
do
    local hash = R.Hash(manyIds)
    local pieces = R.Encode(manyIds)
    for i, p in ipairs(pieces) do mannyMsgs[i] = ("RL1;171;%s;%d;%d;%s"):format(hash, i, #pieces, p) end
    MEM.online = true
    receive("RD1;171:" .. hash, "Manny Member")
    check("missing list: asks for it", anySent(drain(), "^RQ1;171$", "Manny Member"))
    receive("RD1;171:" .. hash, "Manny Member")
    check("asks at most every 30 s", not anySent(drain(), "^RQ1;", nil))
    for i = #mannyMsgs, 1, -1 do receive(mannyMsgs[i], "Manny Member", "WHISPER") end   -- any order
    local stored = g.members[MEM.guid].recipes and g.members[MEM.guid].recipes[171]
    check("list stored whole", stored and #stored.ids == 150 and stored.ids[150] == 2000 + 150 * 7)
    now = now + 31
    receive("RD1;171:" .. hash, "Manny Member")
    check("same hash: no request", not anySent(drain(), "^RQ1;", nil))
    receive("RD1;-", "Manny Member")
    check("profession gone from the digest: list dropped", g.members[MEM.guid].recipes[171] == nil)
end
-- Answering: one asker gets a whisper; several within 2 s get one GUILD copy.
do
    local function feed(text, sender)   -- like receive(), but leaves the timers queued
        for _, fn in ipairs(handlers.CHAT_MSG_ADDON) do fn("CHAT_MSG_ADDON", "GGuard", text, "WHISPER", sender) end
    end
    local function count(list, channel)
        local n = 0
        for _, m in ipairs(list) do if m.text:match("^RL1;165;") and m.channel == channel then n = n + 1 end end
        return n
    end
    R.SetOwn(165, "Leatherworking", { 3001, 3002, 3010 })
    R.SetOwn(165, "Leatherworking", { 3001, 3002, 3010, 3011 })
    runTimers()
    out = drain()
    local digests = 0
    for _, m in ipairs(out) do if m.text:match("^RD1;") then digests = digests + 1 end end
    check("changes send one digest, not the list", digests == 1 and anySent(out, "^RD1;165:", nil)
        and count(out, "GUILD") == 0)
    receive("RQ1;165", "Manny Member", "WHISPER")
    out = drain()
    check("one asker: whispered", count(out, "WHISPER") == 1 and count(out, "GUILD") == 0)
    now = now + 61
    OFF.online = true
    feed("RQ1;165", "Manny Member")
    feed("RQ1;165", "Olive Officer")
    runTimers()
    out = drain()
    check("two askers: one GUILD copy", count(out, "GUILD") == 1 and count(out, "WHISPER") == 0)
    receive("RQ1;999", "Manny Member", "WHISPER")
    check("unknown list: no answer", not anySent(drain(), "^RL1;999", nil))
    receive("RQ1;165", "Manny Member", "WHISPER")
    check("answered once a minute per asker", not anySent(drain(), "^RL1;", nil))
    ns.db.settings.shareData = false
    now = now + 61
    receive("RQ1;165", "Olive Officer", "WHISPER")
    check("not sharing: no answer", not anySent(drain(), "^RL1;", nil))
    ns.db.settings.shareData = true
end


-- Key crafts (KeyCrafts.lua): records only from officers; digest -> request.
do
    local K = ns.KeyCrafts
    receive(("KC1;4242;171;%d;1;-;Manny;x"):format(now), "Manny Member")
    check("key craft from a member ignored", K.Get(4242) == nil)
    receive(("KC1;4242;171;%d;1;2;Olive;flask"):format(now), "Olive Officer")
    check("key craft from an officer stored", K.Get(4242) and K.Get(4242).note == "flask")
    receive("KC1;4243;171;1;1;99;Olive;bad", "Olive Officer")
    check("malformed key craft ignored", K.Get(4243) == nil)
    OFF.online = true
    receive("KCD;5;99999999", "Olive Officer", "WHISPER")
    check("behind on key crafts: asks with KCQ", anySent(drain(), "^KCQ$", "Olive Officer"))
    receive("KCD;5;99999999", "Manny Member", "WHISPER")
    check("key craft digest from a member ignored", not anySent(drain(), "^KCQ$", nil))
    receive("KCQ", "Manny Member", "WHISPER")
    check("officers answer KCQ with every record", anySent(drain(), "^KC1;4242;171;", "Manny Member"))
    K.Set(4244, 171, { 1 }, "new one")
    check("local change broadcast to the guild", anySent(drain(), "^KC1;4244;171;%d+;1;1;", nil))
end

-- Raid plans (Raids.lua): shared only with officers who run GG; accepted only from officers.
do
    local R = ns.Raids
    local plan = R.New(10)
    plan.slots[1], plan.slots[2] = MEM.guid, ALT.guid
    OFF.online, OFF.ggVersion = true, "0.4.0"
    GM.online, GM.ggVersion = true, nil
    check("shared with officers running GG", Comms.ShareRaidPlan(plan, "MC") == 1)
    local out = drain()
    check("plan whispered to the officer", anySent(out, "^RP1;%d+;1;1;10~MC~1%.1%-0003,2%.1%-0004$", "Olive Officer"))
    check("not sent to an officer without GG", not anySent(out, "^RP1;", "Grand Master"))
    local heard
    R.onReceived = function(name, from) heard = name .. "/" .. from end
    receive("RP1;5;1;1;10~Loot~1.1-0003", "Manny Member", "WHISPER")
    check("plan from a member ignored", R.Load("Loot (from Manny)") == nil and heard == nil)
    receive("RP1;7;1;1;10~Raw~1.1-0003", "Olive Officer", "GUILD")
    check("plan on the guild channel ignored", R.Load("Raw (from Olive Officer)") == nil)
    receive("RP1;6;1;1;10~MC~1.1-0003,2.1-0004", "Olive Officer", "WHISPER")
    local got = R.Load("MC (from Olive Officer)")
    check("plan from an officer saved", got and got.slots[1] == MEM.guid and got.slots[2] == ALT.guid)
    check("officer told", heard == "MC (from Olive Officer)/Olive Officer")
end

-- Guild bank copy (Bank.lua): only officers at the sender's rank or higher.
do
    local B = ns.Bank
    local bank = B.Data()
    bank.tabs[1] = { name = "Mats", ts = now, canView = { [ME.guid] = 3 }, items = { { link = "|Hitem:2589::|h[Linen]|h", count = 5 } } }
    OFF.online, OFF.ggVersion = true, "0.4.0"          -- rank 3, same as mine
    GM.online, GM.ggVersion = true, "0.4.0"            -- rank 1, higher
    MEM.online, MEM.ggVersion = true, "0.4.0"          -- not an officer
    Roster.myRankOrder = 2
    bank.tabs[1].canView[ME.guid] = 2   -- viewed at rank 2
    check("lower-ranked officer doesn't get my copy", Comms.ShareBank() == 1)
    local out = drain()
    check("sent to the GM", anySent(out, "^BK1;%d+;1;1;1~", "Grand Master"))
    check("not to an officer below my rank, nor a member", not anySent(out, "^BK1;", "Olive Officer") and not anySent(out, "^BK1;", "Manny Member"))
    Roster.myRankOrder = 3
    bank.tabs[1].canView[ME.guid] = 3
    bank.tabs[1].items[1].count = 6
    check("same-rank officer gets it", Comms.ShareBank() == 2 and anySent(drain(), "^BK1;", "Olive Officer"))
    local out2 = (Comms.ShareBank() == 2) and drain() or {}
    check("unchanged: only the per-tab digest goes out", #out2 == 2 and anySent(out2, "^BD1;0;%d+;0;0;0;0;0;0;0$", "Olive Officer"))

    local tab2 = ("BK1;5;1;1;2~%d~Ore~0~1zx.5"):format(now)
    receive(tab2, "Manny Member", "WHISPER")
    check("bank tab from a member ignored", bank.tabs[2] == nil)
    receive(tab2, "Grand Master", "WHISPER")
    check("bank tab from a higher rank ignored", bank.tabs[2] == nil)
    receive(tab2, "Olive Officer", "GUILD")
    check("bank tab on the guild channel ignored", bank.tabs[2] == nil)
    receive(tab2, "Olive Officer", "WHISPER")
    check("bank tab from a same-rank officer kept", bank.tabs[2] and bank.tabs[2].from == "Olive Officer" and bank.tabs[2].items[1].id == 2589)
    receive(("BG1;99000000000;%d"):format(now), "Olive Officer", "WHISPER")
    check("bank gold kept", bank.money == 99000000000 and bank.moneyFrom == "Olive Officer")

    receive(("BD1;0;0;%d"):format(bank.tabs[2].ts), "Olive Officer", "WHISPER")
    check("digest no newer than ours: doesn't ask", not anySent(drain(), "^BQ1$", nil))
    -- Our gold and tab 1 are newer, but their tab 5 (which our rank may not see) is newer still.
    receive(("BD1;0;0;0;0;0;%d"):format(now + 100), "Olive Officer", "WHISPER")
    check("behind on one tab: asks with BQ1", anySent(drain(), "^BQ1$", "Olive Officer"))
    receive(("BD1;0;0;0;0;0;%d"):format(now + 100), "Olive Officer", "WHISPER")
    check("asks once per 30 s", not anySent(drain(), "^BQ1$", nil))
    receive("BQ1", "Manny Member", "WHISPER")
    check("BQ1 from a member ignored", not anySent(drain(), "^BK1;", nil))
    Roster.myRankOrder = 2
    bank.tabs[1].canView[ME.guid] = 2
    receive("BQ1", "Olive Officer", "WHISPER")
    check("BQ1 from a lower-rank officer ignored", not anySent(drain(), "^BK1;", nil))
    Roster.myRankOrder = 3
    bank.tabs[1].canView[ME.guid] = 3
    receive("BQ1", "Olive Officer", "WHISPER")
    out = drain()
    check("BQ1 answered with own tabs only", anySent(out, "^BK1;%d+;1;1;1~", "Olive Officer") and not anySent(out, "^BK1;%d+;1;1;2~", nil))
    check("received gold not passed on", not anySent(out, "^BG1;", nil))
    receive("BQ1", "Olive Officer", "WHISPER")
    check("BQ1 answered once per 60 s", not anySent(drain(), "^BK1;", nil))
    -- A hello from an officer gets the digest; from a member it doesn't.
    local NEWO = member("Player-1-0010", "Nell Newofficer", 3)
    Roster.members[#Roster.members + 1] = NEWO
    Roster.byGUID[NEWO.guid] = NEWO
    receive("H1;0.4.0", "Nell Newofficer")
    check("officer's hello gets the bank digest", anySent(drain(), "^BD1;", "Nell Newofficer"))
    local NEWM = member("Player-1-0011", "Mo Newmember", 4)
    Roster.members[#Roster.members + 1] = NEWM
    Roster.byGUID[NEWM.guid] = NEWM
    receive("H1;0.4.0", "Mo Newmember")
    check("member's hello doesn't", not anySent(drain(), "^BD1;", nil))
end

-- Guild history (History.lua): only the Guild Master's text is accepted or served.
do
    local Hi = ns.History
    isGM = false
    local text = ("GH1;7;1;1;%d~2005~Gwen~Hello"):format(now)
    receive(text, "Olive Officer")
    check("history from an officer ignored", Hi.Get() == nil)
    receive(text, "Grand Master")
    check("history from the GM kept", Hi.Get() and Hi.Get().story == "Hello" and Hi.Get().by == "Grand Master")
    receive(("GHD;%d"):format(now + 100), "Olive Officer", "WHISPER")
    check("history digest from an officer ignored", not anySent(drain(), "^GHQ$", nil))
    receive(("GHD;%d"):format(now + 100), "Grand Master", "WHISPER")
    check("behind on history: asks the GM", anySent(drain(), "^GHQ$", "Grand Master"))
    now = now + 31   -- past the 30 s ask limit, so only the comparison can stop the next ask
    receive(("GHD;%d"):format(Hi.Get().ts), "Grand Master", "WHISPER")
    check("up to date: doesn't ask", not anySent(drain(), "^GHQ$", nil))
    receive("GHQ", "Manny Member", "WHISPER")
    check("non-GM doesn't answer a whispered GHQ", not anySent(drain(), "^GH1;", nil))

    -- Officers answer the GM's restore request (GHQ to the guild), by whisper.
    receive("GHQ", "Grand Master", "GUILD")
    check("officer sends its copy to the GM", anySent(drain(), "^GH1;%d+;1;1;%d+~2005~Gwen~Hello$", "Grand Master"))

    -- As the GM: serving, broadcasting, the officers-only audience, and restoring.
    isGM = true
    g.history = nil
    Hi.Set("2005", "Gwen", "Our story")
    check("GM's change goes to the guild", anySent(drain(), "^GH1;%d+;1;1;%d+~2005~Gwen~Our story$", nil))
    receive("GHQ", "Alty Alt", "WHISPER")
    check("GM answers GHQ", anySent(drain(), "^GH1;", "Alty Alt"))
    local NEWH = member("Player-1-0012", "Hal Hello", 4)
    Roster.members[#Roster.members + 1] = NEWH
    Roster.byGUID[NEWH.guid] = NEWH
    receive("H1;0.4.0", "Hal Hello")
    check("GM's hello reply carries the history time", anySent(drain(), "^GHD;%d+$", "Hal Hello"))

    g.officerPages = { pages = { history = true }, ts = now }
    Hi.Set("2005", "Gwen", "Officers only")
    out = drain()
    local toGuild = false
    for _, m in ipairs(out) do if m.channel == "GUILD" and m.text:match("^GH1;") then toGuild = true end end
    check("officers-only: whispered to an officer", anySent(out, "^GH1;", "Olive Officer"))
    check("officers-only: not to the guild or a member", not toGuild and not anySent(out, "^GH1;", "Manny Member"))
    receive("GHQ", "Manny Member", "WHISPER")
    check("officers-only: a member's GHQ isn't answered", not anySent(drain(), "^GH1;", nil))
    local NEWH2 = member("Player-1-0013", "Hana Hello", 4)
    Roster.members[#Roster.members + 1] = NEWH2
    Roster.byGUID[NEWH2.guid] = NEWH2
    receive("H1;0.4.0", "Hana Hello")
    check("officers-only: no history time for a member", not anySent(drain(), "^GHD;", nil))
    g.officerPages = nil

    check("GM asks the officers for a restore", Comms.RestoreHistory() and anySent(drain(), "^GHQ$", nil))
    local before = Hi.Get().story
    receive(("GH1;9;1;1;%d~1999~Old~Officer copy"):format(now + 5), "Olive Officer", "WHISPER")
    check("restore: officer copy offered, stored copy unchanged", Hi.restored and Hi.restored.story == "Officer copy"
        and Hi.Get().story == before)
    receive(("GH1;10;1;1;%d~1999~Old~Member copy"):format(now + 9), "Manny Member", "WHISPER")
    check("restore: a member's copy refused", Hi.restored.story == "Officer copy")
    isGM = false
end

print(("all %d checks passed"):format(pass))
