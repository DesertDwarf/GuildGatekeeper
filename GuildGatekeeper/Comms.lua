-- Guild Gatekeeper: addon comms between guild members running GG (spec §4.3).
--
-- What travels (prefix "GGuard", fields separated by ";"):
--   S1;ver;specID;specName;ilvl;prof1;prof2   self report (only if sharing is on)
--                                             profN = "name:rank:max" or "-"
--   G1;slot:itemID,slot:itemID,...            equipped gear (sent right after S1)
--   TP1;tree:points,tree:points,...           points per talent tree, Forever only (after G1)
--   H1;ver                                    hello from a player who doesn't share
--   T1;order;rankName;ts                      GM's officer rank (links alts)
--   P1;page,page|-;ts                         GM's officers-only pages
--   R1;ts;order,days,level,online|...|-       GM's promotion rules (Promotions.lua)
--   RC1;ts;allow;part;parts;text              recruiting message, 1-2 pieces (Recruit.lua)
--   D1;count;newestTs                         alt-link digest (whisper)
--   Q1                                        "send me all alt links" (whisper)
--   L1;altGUID;mainGUID;ts / U1;altGUID;ts    one alt link / unlink record
--   M1;mainGUID|-;ts                          the sender's declared main (Declared.lua)
--   O1;role|-;ts                              the sender's own chosen role (Roles.lua)
--   O2;guid;role|-;ts;by                      an officer's chosen role for anyone
--   OD;count;newest / OQ                      officer-role digest / "send me them" (whisper)
--   RD1 / RQ1 / RL1                           recipe lists, digest / request / piece (Recipes.lua)
--   KC1 / KCD / KCQ                           key crafts: record / digest / request (KeyCrafts.lua)
--   RP1;id;part;parts;piece                   a shared raid plan, officer to officer (Raids.lua)
--   GH1;id;part;parts;piece / GHD;ts / GHQ     guild history, from the GM only: text / digest /
--                                             request (History.lua)
--   BG1 / BK1 / BD1 / BQ1                     guild bank copy, officer to officers at their rank or
--                                             higher: gold / a tab / digest / request (Bank.lua)
--
-- Flow: on login each player broadcasts S1 (or H1) to GUILD. Everyone who
-- hears a GUILD hello for the first time this session whispers back their own
-- S1, and linkers also send a digest; whoever is behind asks with Q1. Local
-- alt edits are broadcast as they happen. Replies only ever answer GUILD
-- messages, never whispers, so nothing loops.
--
-- Trust: anyone can send on this prefix. Reports are display-only ("shared by
-- addon"); alt-link records are accepted only from the GM or from ranks at or
-- above the GM's threshold (O2 likewise); T1, P1 and R1 only from the GM (rank 1);
-- RC1 from the GM, or from officers while the GM allows them to edit it.
-- M1 and O1 only ever describe the sending character itself.
local _, ns = ...

local Comms = {}
ns.Comms = Comms

-- "GGuard" is left over from the addon's old name (Guild Guardian). It stays:
-- every install since the first alpha uses it, and a new prefix would split
-- the guild into two groups that can't hear each other. Players never see it.
local PREFIX = "GGuard"
local SEND_INTERVAL = 0.35   -- seconds between messages (~3/s)
local BACKOFF = 3            -- pause after a throttle/lockdown result
local Result = Enum.SendAddonMessageResult or {}

Comms.stats = { sent = 0, received = 0, dropped = 0, lastResult = nil, lastSelfSend = nil }

-------------------------------------------------------------------------------
-- Consent
-------------------------------------------------------------------------------
function Comms.IsSharing()
    return ns.db and ns.db.settings.shareData == true
end

function Comms.SetSharing(on)
    ns.db.settings.shareData = on and true or false
    if on then
        Comms.BroadcastSelf()
        if Comms.SendRecipeDigest then Comms.SendRecipeDigest("GUILD") end
    end
    if Comms.onSettingChanged then Comms.onSettingChanged() end
end

-------------------------------------------------------------------------------
-- Helpers
-------------------------------------------------------------------------------
local function Clean(text)
    return (tostring(text or ""):gsub("[;:|%c]", ""))
end

local function ShortName(name)
    return (name:gsub("%-.*$", ""))
end

local function IsGUID(v)
    return type(v) == "string" and v:match("^Player%-%d+%-%x+$") ~= nil
end

-- Roster entry for a CHAT_MSG_ADDON sender ("Name" or "Name-Realm").
-- Exact "Name-Realm" matches win; otherwise fall back to the bare name (the
-- sender's realm is our own, or the client is realmless like Forever).
-- On retail, two members can share a name on different realms.
local function EntryForSender(sender)
    local short = ShortName(sender)
    local fallback
    for _, e in ipairs(ns.Roster.members) do
        if e.name == sender then return e end
        if not fallback and ShortName(e.name) == short and not e.name:find("-", 1, true) then
            fallback = e
        end
    end
    return fallback
end

Comms.EntryForSender = EntryForSender   -- also used for chat (ChatMains.lua)

-- Our own GUILD broadcasts echo back to us. Identify ourselves by the roster
-- entry (isSelf / GUID), not by name: the name check alone missed Ric's
-- two-word character on Forever (2026-11-12) and GG answered itself.
local function IsMe(sender, entry)
    if entry and (entry.isSelf or entry.guid == ns.Safe(UnitGUID("player"))) then return true end
    local me = ns.Safe(UnitName("player"))
    return me ~= nil and (ShortName(sender) == me or sender == me)
end

-------------------------------------------------------------------------------
-- Send queue (rate-limited; retries throttled/lockdown sends)
-------------------------------------------------------------------------------
local queue = {}
local ticker
local pausedUntil = 0
local warnedResults = {}

local function IsRetryable(res)
    return res == Result.AddonMessageThrottle or res == Result.ChannelThrottle
        or res == Result.AddOnMessageLockdown
end

local function Pump()
    if #queue == 0 then
        if ticker then ticker:Cancel(); ticker = nil end
        return
    end
    if GetTime() < pausedUntil or ns.InMessagingLockdown() then return end
    local msg = table.remove(queue, 1)
    -- Whispers go only to online roster members; whispering an offline name
    -- prints a "No player named ..." system message.
    if msg.target then
        local e = EntryForSender(msg.target)
        if not (e and e.online) then return end
    end
    local ok, res = pcall(C_ChatInfo.SendAddonMessage, PREFIX, msg.text, msg.channel, msg.target)
    Comms.stats.lastResult = ok and res or "error"
    if ok and (res == true or res == Result.Success or res == nil) then
        Comms.stats.sent = Comms.stats.sent + 1
    elseif ok and IsRetryable(res) then
        table.insert(queue, 1, msg)
        pausedUntil = GetTime() + BACKOFF
    else
        Comms.stats.dropped = Comms.stats.dropped + 1
        local key = tostring(ok and res or "error")
        if not warnedResults[key] then
            warnedResults[key] = true
            ns.Print("couldn't send addon data (" .. key .. ").")
        end
    end
end

local function Send(text, channel, target)
    if #text > 255 then return end
    if target and IsMe(target, EntryForSender(target)) then return end
    queue[#queue + 1] = { text = text, channel = channel, target = target }
    if not ticker then ticker = C_Timer.NewTicker(SEND_INTERVAL, Pump) end
end

local function Later(minDelay, maxDelay, fn)
    C_Timer.After(minDelay + math.random() * (maxDelay - minDelay), fn)
end

-------------------------------------------------------------------------------
-- Self report
-------------------------------------------------------------------------------
local function ProfessionField(index)
    if not index then return "-" end
    local ok, name, _, rank, maxRank = pcall(GetProfessionInfo, index)
    if not (ok and type(name) == "string" and rank) then return "-" end
    return Clean(name) .. ":" .. tonumber(rank) .. ":" .. (tonumber(maxRank) or 0)
end

local function BuildSelfReport()
    -- Real spec on retail; on Forever the talent tree with the most points
    -- (specID 0), never the one-per-class placeholder.
    local specID, specName = ns.Inspect.SelfSpec()
    specName = specName and Clean(specName) or ""
    local level = ns.Inspect.SelfItemLevel()
    local ilvl = level and tostring(level) or "-"
    local p1, p2
    if GetProfessions then
        local ok, a, b = pcall(GetProfessions)
        if ok then p1, p2 = a, b end
    end
    return table.concat({ "S1", Clean(ns.version), specID, specName, ilvl,
        ProfessionField(p1), ProfessionField(p2) }, ";")
end

-- Equipped gear as item IDs by slot (like inspect), or nil if nothing.
local function BuildGear()
    local parts = {}
    for slot = 1, 19 do
        local ok, id = pcall(GetInventoryItemID, "player", slot)
        id = ok and ns.Safe(id)
        if type(id) == "number" and id > 0 then parts[#parts + 1] = slot .. ":" .. id end
    end
    return #parts > 0 and ("G1;" .. table.concat(parts, ",")) or nil
end

-- Points per talent tree (Forever), or nil. Tree names lose the
-- separators this message uses.
local function BuildTalents()
    local trees = ns.Inspect.SelfTalents()
    if not trees then return nil end
    local parts = {}
    for i, t in ipairs(trees) do
        -- At most 30 bytes, cut on a whole UTF-8 letter (ruRU/CJK names).
        local name = (t.name:gsub("[;:,|%c]", "")):sub(1, 30)
        -- Drop a trailing letter that the cut left incomplete: find where the
        -- last letter starts (a byte that isn't 128-191) and check its length.
        local start = #name
        while start > 0 and name:byte(start) >= 128 and name:byte(start) < 192 do start = start - 1 end
        if start > 0 then
            local lead = name:byte(start)
            local need = lead >= 240 and 4 or lead >= 224 and 3 or lead >= 192 and 2 or 1
            if #name - start + 1 < need then name = name:sub(1, start - 1) end
        end
        parts[i] = name .. ":" .. t.points
    end
    return "TP1;" .. table.concat(parts, ",")
end

-- Recipe lists (Recipes.lua): the digest says which lists I have; whoever
-- lacks one asks for it (RQ1).
function Comms.SendRecipeDigest(channel, target)
    if not (IsInGuild() and Comms.IsSharing()) then return end
    local msg = ns.Recipes.DigestMessage()
    if msg then Send(msg, channel, target) end
end

local function SendRecipeList(skill, channel, target)
    for _, msg in ipairs(ns.Recipes.Messages(skill)) do Send(msg, channel, target) end
end

-- The self report, then the gear and talents (receivers attach them to the report).
local function SendSelf(channel, target)
    Send(BuildSelfReport(), channel, target)
    local gear = BuildGear()
    if gear then Send(gear, channel, target) end
    local talents = BuildTalents()
    if talents then Send(talents, channel, target) end
end

function Comms.BroadcastSelf()
    if not (IsInGuild() and Comms.IsSharing()) then return end
    SendSelf("GUILD")
    Comms.stats.lastSelfSend = time()
end

local function SayHello()
    if not IsInGuild() then return end
    if Comms.IsSharing() then
        Comms.BroadcastSelf()
        Comms.SendRecipeDigest("GUILD")
    else
        Send("H1;" .. Clean(ns.version), "GUILD")
    end
    local declared = ns.Declared.Message()
    if declared then Send(declared, "GUILD") end
    local role = ns.Roles.Message()
    if role then Send(role, "GUILD") end
end

-- Re-share after changes, at most once per 10 s.
local changePending = false
local function SelfChanged()
    if changePending or not Comms.IsSharing() then return end
    changePending = true
    C_Timer.After(10, function()
        changePending = false
        Comms.BroadcastSelf()
    end)
end

Comms.SelfChanged = SelfChanged

-------------------------------------------------------------------------------
-- Receiving
-------------------------------------------------------------------------------
local function ParseProfession(field)
    if field == nil or field == "-" then return nil end
    local name, rank, maxRank = field:match("^([^:]+):(%d+):(%d+)$")
    if not name then return nil end
    rank, maxRank = tonumber(rank), tonumber(maxRank)
    if maxRank and maxRank > 0 then return ("%s %d/%d"):format(name, rank, maxRank) end
    return ("%s %d"):format(name, rank)
end

local function StoreReport(entry, parts)
    local g = ns.GuildData()
    if not g then return end
    local specID = tonumber(parts[3]) or 0
    local specName = parts[4] ~= "" and parts[4] or nil
    if specID > 0 then
        -- Localized here; nil drops the class-named placeholder older versions sent.
        specName = ns.Inspect.SpecName(specID)
    end
    local profs = {}
    for i = 6, 7 do
        local text = ParseProfession(parts[i])
        if text then profs[#profs + 1] = text end
    end
    local m = g.members[entry.guid] or {}
    m.name = entry.name
    local old = m.reported
    m.reported = {
        ver = parts[2], specID = specID, specName = specName,
        ilvl = tonumber(parts[5]), profs = table.concat(profs, " · "), ts = GetServerTime(),
        items = old and old.items, gearTs = old and old.gearTs,   -- G1 follows with fresh gear
        talents = old and old.talents,                            -- and TP1 with talents
    }
    g.members[entry.guid] = m
end

-- "slot:id,slot:id" -> { [slot] = id }, or nil if malformed.
local function ParseGear(text)
    if type(text) ~= "string" or text == "" or #text > 240 then return nil end
    local items, n = {}, 0
    for pair in text:gmatch("[^,]+") do
        local slot, id = pair:match("^(%d+):(%d+)$")
        slot, id = tonumber(slot), tonumber(id)
        if not (slot and id and slot >= 1 and slot <= 19 and id > 0 and id < 10000000) then return nil end
        items[slot] = id
        n = n + 1
    end
    return n > 0 and items or nil
end
Comms.ParseGear = ParseGear

-- "Holy:31,Shadow:20,Discipline:0" -> { { name, points }, ... } (2 to 5
-- trees, 0-100 points each), or nil if malformed.
local function ParseTalents(text)
    if type(text) ~= "string" or text == "" or #text > 200 then return nil end
    local trees = {}
    for pair in text:gmatch("[^,]+") do
        local name, points = pair:match("^([^:]+):(%d+)$")
        points = tonumber(points)
        if not (name and points and #name <= 30 and points <= 100) then return nil end
        if name:find("[|%c]") then return nil end   -- no color, texture, or link codes
        trees[#trees + 1] = { name = name, points = points }
    end
    if #trees < 2 or #trees > 5 then return nil end
    return trees
end
Comms.ParseTalents = ParseTalents
Comms.BuildTalents = BuildTalents

-- May this sender change alt links?
local function CanSendLinks(entry)
    if not entry.rankOrder then return false end
    if entry.rankOrder == 1 then return true end
    local order = ns.Alts.Threshold()
    return order ~= nil and entry.rankOrder <= order
end

-- Guild bank copy (Bank.lua). An officer shares only with officers at
-- their own rank or higher (lower rankOrder); both ends check it. My rank
-- is read from the server each time (Bank.MyRankOrder).
local function BankRecipient(e)   -- may get my copy
    local mine = ns.Bank.MyRankOrder()
    return mine ~= nil and e.rankOrder ~= nil and CanSendLinks(e) and ns.Alts.CanLink() and e.rankOrder <= mine
end
local function BankSender(e)      -- may send me theirs
    local mine = ns.Bank.MyRankOrder()
    return mine ~= nil and e.rankOrder ~= nil and CanSendLinks(e) and ns.Alts.CanLink() and e.rankOrder >= mine
end

-- Who gets the guild history: everyone, or only officers when the GM made
-- the History page officers-only.
local function HistoryAudience(e)
    return not ns.Alts.OfficersOnly("history") or CanSendLinks(e)
end

local greeted = {}     -- sender -> true once we've answered their GUILD hello
local served = {}      -- sender -> GetTime() of last full link dump to them
local requestedAt = 0  -- last Q1 we sent

local function SendDigest(target)
    if not ns.Alts.CanLink() then return end
    local count, newest = ns.Alts.Digest()
    if count == 0 then return end
    Send(("D1;%d;%d"):format(count, newest), "WHISPER", target)
end

local function SendThreshold(channel, target)
    if not IsGuildLeader() then return end
    local order, name = ns.Alts.Threshold()
    local g = ns.GuildData()
    local t = g and g.linkMinRank
    if not (order and t) then return end
    Send(("T1;%d;%s;%d"):format(order, Clean(name), t.ts or 0), channel, target)
end

local function SendPages(channel, target)
    if not IsGuildLeader() then return end
    local msg = ns.Alts.PagesMessage()
    if msg then Send(msg, channel, target) end
end

local function SendRules(channel, target)
    if not IsGuildLeader() then return end
    local msg = ns.Promotions.Message()
    if msg then Send(msg, channel, target) end
end

-- The recruiting message: on a change to everyone; to a newcomer only from
-- the GM or whoever last changed it, so one copy arrives, not one per officer.
local function SendRecruit(channel, target)
    local r = ns.Recruit.Get()
    if not r then return end
    if target and not IsGuildLeader() and r.by ~= ns.Safe(UnitName("player")) then return end
    for _, msg in ipairs(ns.Recruit.Messages()) do Send(msg, channel, target) end
end

local function AnswerHello(sender)
    if greeted[sender] then return end
    greeted[sender] = true
    if Comms.IsSharing() then
        Later(1, 8, function()
            SendSelf("WHISPER", sender)
            Comms.SendRecipeDigest("WHISPER", sender)
        end)
    end
    Later(3, 12, function()
        SendThreshold("WHISPER", sender)
        SendPages("WHISPER", sender)
        SendRules("WHISPER", sender)
        SendRecruit("WHISPER", sender)
        SendDigest(sender)
        local history = IsGuildLeader() and ns.History.Get()
        local asker = history and EntryForSender(sender)
        if asker and HistoryAudience(asker) then Send(("GHD;%d"):format(history.ts or 0), "WHISPER", sender) end
        local declared = ns.Declared.Message()
        if declared then Send(declared, "WHISPER", sender) end
        local role = ns.Roles.Message()
        if role then Send(role, "WHISPER", sender) end
        -- Officers offer a digest of the roles officers have set; the
        -- newcomer asks one of them (OQ) only if it is behind.
        if ns.Alts.CanLink() then
            local count, newest = ns.Roles.Digest()
            if count > 0 then Send(("OD;%d;%d"):format(count, newest), "WHISPER", sender) end
            local kc, kcNewest = ns.KeyCrafts.Digest()
            if kc > 0 then Send(("KCD;%d;%d"):format(kc, kcNewest), "WHISPER", sender) end
            local entry = EntryForSender(sender)
            local digest = entry and BankRecipient(entry) and ns.Bank.Digest()
            if digest then Send(digest, "WHISPER", sender) end
        end
    end)
end

local refreshPending = false
local function RefreshSoon()
    if refreshPending then return end
    refreshPending = true
    C_Timer.After(0.3, function()
        refreshPending = false
        ns.Alts.NotifyChanged()   -- reannotates the roster and refreshes the UI
    end)
end

-- Anyone whose GG messages reach us runs GG: remember it, with the version
-- (from S1/H1) and when we last heard from them.
local function NoteUser(entry, version)
    local g = ns.GuildData()
    if not (g and entry.guid) then return end
    local m = g.members[entry.guid] or {}
    m.name = entry.name
    m.gg = m.gg or {}
    if version and version ~= "" then
        m.gg.ver = version
        if ns.Version then ns.Version.Report(version, entry.guid, CanSendLinks(entry)) end   -- newer version out?
    end
    local isNew = m.gg.ts == nil
    m.gg.ts = GetServerTime()
    g.members[entry.guid] = m
    if isNew then RefreshSoon() end
end

local handlers = {}

handlers.S1 = function(parts, entry, sender, channel)
    StoreReport(entry, parts)
    RefreshSoon()
    if channel == "GUILD" then AnswerHello(sender) end
end

handlers.G1 = function(parts, entry)
    local g = ns.GuildData()
    local m = g and g.members[entry.guid]
    local r = m and m.reported
    if not r then return end   -- gear belongs to a report (S1 comes first)
    local items = ParseGear(parts[2])
    if not items then return end
    r.items, r.gearTs = items, GetServerTime()
    RefreshSoon()
end

handlers.TP1 = function(parts, entry)
    local g = ns.GuildData()
    local m = g and g.members[entry.guid]
    local r = m and m.reported
    if not r then return end   -- talents belong to a report (S1 comes first)
    local trees = ParseTalents(parts[2])
    if not trees then return end
    r.talents = trees
    RefreshSoon()
end

handlers.H1 = function(_, _, sender, channel)
    if channel == "GUILD" then AnswerHello(sender) end
end

handlers.T1 = function(parts, entry)
    if entry.rankOrder ~= 1 then return end
    local order, name, ts = tonumber(parts[2]), parts[3], tonumber(parts[4])
    if not (order and ts and name and name ~= "") then return end
    if ns.Alts.ApplyRemoteThreshold(order, name, ts) then RefreshSoon() end
end

handlers.P1 = function(parts, entry)
    if entry.rankOrder ~= 1 then return end
    local ts = tonumber(parts[3])
    if not (ts and parts[2]) then return end
    if ns.Alts.ApplyRemotePages(parts[2] ~= "-" and parts[2] or "", ts) then RefreshSoon() end
end

handlers.R1 = function(parts, entry)
    if entry.rankOrder ~= 1 then return end
    local ts = tonumber(parts[2])
    if not (ts and parts[3]) then return end
    ns.Promotions.ApplyRemote(ts, parts[3])
end

handlers.RC1 = function(parts, entry)
    if ns.Recruit.Receive(table.concat(parts, ";"), entry, CanSendLinks(entry)) then
        if ns.Recruit.onReceived then ns.Recruit.onReceived() end
    end
end

handlers.D1 = function(parts, _, sender)
    local count, newest = tonumber(parts[2]), tonumber(parts[3])
    if not (count and newest) then return end
    local myCount, myNewest = ns.Alts.Digest()
    if newest > myNewest or (newest == myNewest and count > myCount) then
        if GetTime() - requestedAt > 30 then
            requestedAt = GetTime()
            Send("Q1", "WHISPER", sender)
        end
    elseif myNewest > newest and not greeted["digest:" .. sender] then
        greeted["digest:" .. sender] = true   -- they're behind: offer ours once
        SendDigest(sender)
    end
end

handlers.Q1 = function(_, _, sender)
    if not ns.Alts.CanLink() then return end
    if served[sender] and GetTime() - served[sender] < 60 then return end
    served[sender] = GetTime()
    for _, r in ipairs(ns.Alts.AllRecords()) do
        if r[1] == "L" then
            Send(("L1;%s;%s;%d"):format(r[2], r[3], r[4]), "WHISPER", sender)
        else
            Send(("U1;%s;%d"):format(r[2], r[4]), "WHISPER", sender)
        end
    end
end

handlers.L1 = function(parts, entry)
    if not CanSendLinks(entry) then return end
    local alt, main, ts = parts[2], parts[3], tonumber(parts[4])
    if not (IsGUID(alt) and IsGUID(main) and ts) then return end
    if ns.Alts.ApplyRemote("L", alt, main, ts) then RefreshSoon() end
end

handlers.M1 = function(parts, entry)
    local main, ts = parts[2], tonumber(parts[3])
    if not ts then return end
    if main == "-" then main = nil elseif not IsGUID(main) then return end
    if ns.Declared.Apply(entry.guid, main, ts) then RefreshSoon() end
end

handlers.O1 = function(parts, entry)
    local role, ok = ns.Roles.Parse(parts[2])
    local ts = tonumber(parts[3])
    if not (ok and ts) then return end
    if ns.Roles.ApplyOwn(entry.guid, role, ts) then RefreshSoon() end
end

handlers.O2 = function(parts, entry)
    if not CanSendLinks(entry) then return end
    local guid, ts = parts[2], tonumber(parts[4])
    local role, ok = ns.Roles.Parse(parts[3])
    if not (ok and IsGUID(guid) and ts) then return end
    -- The officer who chose it (relayed records keep it); else the sender.
    local by = parts[5]
    if not by or by == "" or #by > 48 then by = entry.name end
    if ns.Roles.ApplyOfficer(guid, role, ts, by) then RefreshSoon() end
end

local rolesRequestedAt = 0
local rolesServed = {}
handlers.OD = function(parts, entry, sender)
    if not CanSendLinks(entry) then return end
    local count, newest = tonumber(parts[2]), tonumber(parts[3])
    if not (count and newest) then return end
    local myCount, myNewest = ns.Roles.Digest()
    if newest > myNewest or (newest == myNewest and count > myCount) then
        if GetTime() - rolesRequestedAt > 30 then
            rolesRequestedAt = GetTime()
            Send("OQ", "WHISPER", sender)
        end
    end
end

handlers.OQ = function(_, _, sender)
    if not ns.Alts.CanLink() then return end
    if rolesServed[sender] and GetTime() - rolesServed[sender] < 60 then return end
    rolesServed[sender] = GetTime()
    for _, r in ipairs(ns.Roles.OfficerRecords()) do
        Send(ns.Roles.OfficerMessage(r[1], r[2], r[3], r[4]), "WHISPER", sender)
    end
end

-- Recipe lists. Each player only ever sends their own.
local recipeAsked = {}     -- sender:skill -> GetTime() of our last RQ1
handlers.RD1 = function(parts, entry, sender)
    local want, dropped = ns.Recipes.ApplyDigest(entry.guid, parts[2])
    if dropped then RefreshSoon() end
    for _, skill in ipairs(want) do
        local key = sender .. ":" .. skill
        if not recipeAsked[key] or GetTime() - recipeAsked[key] > 30 then
            recipeAsked[key] = GetTime()
            Send("RQ1;" .. skill, "WHISPER", sender)
        end
    end
end

-- Answers wait 2 s: when several guildmates ask for the same list (after a
-- login digest), it goes out once to the guild instead of once per asker.
local recipeServed = {}    -- sender:skill -> GetTime() we last answered them
local recipeAnswers = {}   -- skill -> { askers }
handlers.RQ1 = function(parts, _, sender)
    if not (IsInGuild() and Comms.IsSharing()) then return end
    local skill = tonumber(parts[2])
    local own = ns.cdb and ns.cdb.recipes
    if not (skill and own and own[skill]) then return end
    local key = sender .. ":" .. skill
    if recipeServed[key] and GetTime() - recipeServed[key] < 60 then return end
    recipeServed[key] = GetTime()
    local askers = recipeAnswers[skill]
    if askers then
        askers[#askers + 1] = sender
        return
    end
    recipeAnswers[skill] = { sender }
    C_Timer.After(2, function()
        local list = recipeAnswers[skill]
        recipeAnswers[skill] = nil
        if not list then return end
        if #list >= 2 then
            SendRecipeList(skill, "GUILD")
        else
            SendRecipeList(skill, "WHISPER", list[1])
        end
    end)
end

handlers.RL1 = function(parts, entry)
    if ns.Recipes.Receive(table.concat(parts, ";"), entry) then RefreshSoon() end
end

-- Key crafts: records from officers; a digest offer and a request, like OD/OQ.
handlers.KC1 = function(parts, entry)
    if not CanSendLinks(entry) then return end
    local rec = ns.KeyCrafts.Parse(table.concat(parts, ";"))
    if rec and ns.KeyCrafts.Apply(rec) then RefreshSoon() end
end

-- Asked per officer, so a digest from an up-to-date officer still gets a
-- request after one from an officer who was behind.
local kcRequestedAt = {}
local kcServed = {}
handlers.KCD = function(parts, entry, sender)
    if not CanSendLinks(entry) then return end
    local count, newest = tonumber(parts[2]), tonumber(parts[3])
    if not (count and newest) then return end
    local myCount, myNewest = ns.KeyCrafts.Digest()
    if newest > myNewest or (newest == myNewest and count > myCount) then
        if GetTime() - (kcRequestedAt[sender] or -1000) > 30 then
            kcRequestedAt[sender] = GetTime()
            Send("KCQ", "WHISPER", sender)
        end
    end
end

handlers.KCQ = function(_, _, sender)
    if not ns.Alts.CanLink() then return end
    if kcServed[sender] and GetTime() - kcServed[sender] < 60 then return end
    kcServed[sender] = GetTime()
    for _, rec in ipairs(ns.KeyCrafts.All()) do Send(ns.KeyCrafts.Message(rec), "WHISPER", sender) end
end

-- A raid plan another officer shared with us.
handlers.RP1 = function(parts, entry, sender, channel)
    if channel ~= "WHISPER" or not (CanSendLinks(entry) and ns.Alts.CanLink()) then return end
    local plan = ns.Raids.Receive(table.concat(parts, ";"), entry)
    if not plan then return end
    local name = ns.Raids.StoreReceived(plan, entry.name)
    if name and ns.Raids.onReceived then ns.Raids.onReceived(name, entry.name) end
end

-- After a visit: whispers the changed part of the bank copy, then a digest
-- of every tab's time, to every eligible officer online. The digest lets an
-- officer holding a different (older) copy of an unchanged tab ask for ours.
-- Returns how many officers.
function Comms.ShareBank()
    if not IsInGuild() then return 0 end
    local to = {}
    for _, e in ipairs(ns.Roster.members) do
        if e.online and not e.isSelf and e.ggVersion and BankRecipient(e) then to[#to + 1] = e.name end
    end
    if #to == 0 then return 0 end   -- nothing marked as shared: the next visit sends it
    local msgs = ns.Bank.Outgoing(false)
    local digest = ns.Bank.Digest()
    if digest then msgs[#msgs + 1] = digest end
    if #msgs == 0 then return 0 end
    for _, name in ipairs(to) do
        for _, msg in ipairs(msgs) do Send(msg, "WHISPER", name) end
    end
    return #to
end
ns.Bank.onVisitDone = function() Comms.ShareBank() end

handlers.BG1 = function(parts, entry, sender, channel)
    if channel ~= "WHISPER" or not BankSender(entry) then return end
    ns.Bank.ApplyMoney(parts[2], parts[3], entry.name)
end
handlers.BK1 = function(parts, entry, sender, channel)
    if channel ~= "WHISPER" or not BankSender(entry) then return end
    local rec = ns.Bank.ReceivePiece(table.concat(parts, ";"), entry)
    if rec then ns.Bank.ApplyTab(rec, entry.name) end
end
local bankAskedAt, bankServed = {}, {}
handlers.BD1 = function(parts, entry, sender, channel)
    if channel ~= "WHISPER" or not BankSender(entry) then return end
    if not ns.Bank.Behind(parts) then return end
    if GetTime() - (bankAskedAt[sender] or -1000) > 30 then
        bankAskedAt[sender] = GetTime()
        Send("BQ1", "WHISPER", sender)
    end
end
handlers.BQ1 = function(parts, entry, sender, channel)
    if channel ~= "WHISPER" or not BankRecipient(entry) then return end
    if GetTime() - (bankServed[sender] or -1000) < 60 then return end
    bankServed[sender] = GetTime()
    for _, msg in ipairs(ns.Bank.Outgoing(true)) do Send(msg, "WHISPER", sender) end
end

-- Whispers a plan to every officer online who runs GG. Returns how many.
function Comms.ShareRaidPlan(plan, name)
    if not (IsInGuild() and ns.Alts.CanLink()) then return 0 end
    local msgs = ns.Raids.Messages(plan, name, GetServerTime())
    local n = 0
    for _, e in ipairs(ns.Roster.members) do
        if e.online and not e.isSelf and e.ggVersion and CanSendLinks(e) then
            n = n + 1
            for _, msg in ipairs(msgs) do Send(msg, "WHISPER", e.name) end
        end
    end
    return n
end

-- Guild history (History.lua): only the Guild Master's text counts.
handlers.GH1 = function(parts, entry)
    local raw = table.concat(parts, ";")
    if entry.rankOrder ~= 1 then
        -- An officer's copy, answering the GM's restore: fills the GM's editor only.
        if IsGuildLeader() and CanSendLinks(entry) then ns.History.ReceiveRestore(raw, entry, entry.name) end
        return
    end
    if ns.History.Receive(raw, entry, entry.name) and ns.History.onReceived then
        ns.History.onReceived()
    end
end
local historyAskedAt, historyServed = {}, {}
handlers.GHD = function(parts, entry, sender)
    if entry.rankOrder ~= 1 then return end
    local ts, h = tonumber(parts[2]), ns.History.Get()
    if not (ts and ts > (h and h.ts or 0)) then return end
    if GetTime() - (historyAskedAt[sender] or -1000) > 30 then
        historyAskedAt[sender] = GetTime()
        Send("GHQ", "WHISPER", sender)
    end
end
handlers.GHQ = function(parts, entry, sender, channel)
    if GetTime() - (historyServed[sender] or -1000) < 60 then return end
    if IsGuildLeader() then
        if not HistoryAudience(entry) then return end
        historyServed[sender] = GetTime()
        for _, msg in ipairs(ns.History.Messages()) do Send(msg, "WHISPER", sender) end
    elseif channel == "GUILD" and entry.rankOrder == 1 and ns.Alts.CanLink() and ns.History.Get() then
        -- The GM is restoring their copy: officers answer, spread out a little.
        historyServed[sender] = GetTime()
        Later(1, 6, function()
            for _, msg in ipairs(ns.History.Messages()) do Send(msg, "WHISPER", sender) end
        end)
    end
end
-- Asks the officers for their copy of the guild's history (GM only).
function Comms.RestoreHistory()
    if not (IsInGuild() and IsGuildLeader()) then return false end
    ns.History.StartRestore()
    Send("GHQ", "GUILD")
    return true
end

handlers.U1 = function(parts, entry)
    if not CanSendLinks(entry) then return end
    local alt, ts = parts[2], tonumber(parts[3])
    if not (IsGUID(alt) and ts) then return end
    if ns.Alts.ApplyRemote("U", alt, nil, ts) then RefreshSoon() end
end

ns.On("CHAT_MSG_ADDON", function(_, prefix, text, channel, sender)
    if ns.IsSecret(prefix) or ns.IsSecret(text) or ns.IsSecret(sender) or ns.IsSecret(channel) then return end
    if prefix ~= PREFIX or type(text) ~= "string" or type(sender) ~= "string" then return end
    if channel ~= "GUILD" and channel ~= "WHISPER" then return end
    local entry = EntryForSender(sender)
    if IsMe(sender, entry) then return end
    if not entry then return end   -- not (yet) in our roster
    local parts = { strsplit(";", text) }
    local handler = handlers[parts[1]]
    if not handler then return end
    Comms.stats.received = Comms.stats.received + 1
    NoteUser(entry, (parts[1] == "S1" or parts[1] == "H1") and parts[2] or nil)
    handler(parts, entry, sender, channel)
end)

-------------------------------------------------------------------------------
-- Roster annotation: reported data shows up in the list and detail panel
-------------------------------------------------------------------------------
function Comms.Annotate(members)
    local g = ns.GuildData()
    if not g then return end
    for _, e in ipairs(members) do
        local m = g.members[e.guid]
        if e.isSelf and m then m.reported = nil end
        local r = m and m.reported
        e.reported = r
        if e.isSelf then
            e.ggVersion, e.ggSeen = ns.version, nil
        else
            e.ggVersion = m and m.gg and (m.gg.ver or "?") or nil
            e.ggSeen = m and m.gg and m.gg.ts or nil
        end
        if r and not e.isSelf and r.profs and r.profs ~= "" then
            e.professions = r.profs
            ns.Roster.UpdateSearchText(e)
        end
    end
end

function Comms.CountUsers()
    local n = 0
    for _, e in ipairs(ns.Roster.members) do
        if e.ggVersion and not e.isSelf then n = n + 1 end
    end
    return n
end

function Comms.CountReporters()
    local n = 0
    for _, e in ipairs(ns.Roster.members) do
        if e.reported and not e.isSelf then n = n + 1 end
    end
    return n
end

-------------------------------------------------------------------------------
-- Wiring
-------------------------------------------------------------------------------
-- Local alt edits go out immediately.
ns.Alts.onRecord = function(kind, alt, main, ts)
    if not IsInGuild() then return end
    if kind == "L" then
        Send(("L1;%s;%s;%d"):format(alt, main, ts), "GUILD")
    else
        Send(("U1;%s;%d"):format(alt, ts), "GUILD")
    end
end
ns.Declared.OnChange(function()
    local declared = IsInGuild() and ns.Declared.Message()
    if declared then Send(declared, "GUILD") end
end)
ns.Roles.onOwn = function(role, ts)
    if IsInGuild() then Send(("O1;%s;%d"):format(role or "-", ts), "GUILD") end
end
ns.Roles.onOfficer = function(guid, role, ts)
    if IsInGuild() then Send(ns.Roles.OfficerMessage(guid, role, ts, ns.Safe(UnitName("player"))), "GUILD") end
end
ns.Alts.onThreshold = function()
    SendThreshold("GUILD")
end
ns.Alts.onPages = function()
    SendPages("GUILD")
end
ns.Promotions.onRules = function()
    SendRules("GUILD")
end
-- A changed list: only a new digest goes out, 20 s after the last change
-- (learning several recipes in a row sends one). Whoever needs the list
-- asks; several askers get one GUILD copy (RQ1 above).
local recipeDigestPending = false
ns.Recipes.onChange = function()
    if recipeDigestPending then return end
    recipeDigestPending = true
    C_Timer.After(20, function()
        recipeDigestPending = false
        Comms.SendRecipeDigest("GUILD")
    end)
end
ns.History.onChange = function()
    if not IsInGuild() then return end
    local msgs = ns.History.Messages()
    if not ns.Alts.OfficersOnly("history") then
        for _, msg in ipairs(msgs) do Send(msg, "GUILD") end
        return
    end
    for _, e in ipairs(ns.Roster.members) do   -- officers-only: whisper the officers online who run GG
        if e.online and not e.isSelf and e.ggVersion and CanSendLinks(e) then
            for _, msg in ipairs(msgs) do Send(msg, "WHISPER", e.name) end
        end
    end
end
ns.KeyCrafts.onChange = function(rec)
    if IsInGuild() then Send(ns.KeyCrafts.Message(rec), "GUILD") end
end
ns.Recruit.onChange = function()
    if IsInGuild() then SendRecruit("GUILD") end
end

local function AskConsent()
    if not IsInGuild() or ns.db.settings.shareData ~= nil then return end
    StaticPopupDialogs.GUILDGATEKEEPER_SHARE = StaticPopupDialogs.GUILDGATEKEEPER_SHARE or {
        text = "Guild Gatekeeper\n\nShare your character's spec, talents, item level, gear, professions, and recipes "
            .. "with guildmates who also run Guild Gatekeeper?\n\n"
            .. "Either way, you'll still see what other guildmates share.\n\n"
            .. "You can change this later under Settings.",
        button1 = YES, button2 = NO,
        OnAccept = function() Comms.SetSharing(true) end,
        OnCancel = function() Comms.SetSharing(false) end,
        -- Esc or any other close counts as No.
        OnHide = function() if ns.db.settings.shareData == nil then Comms.SetSharing(false) end end,
        timeout = 0, whileDead = true, hideOnEscape = true,
    }
    -- GG's own popup with the Gamepad UI on (Menu.lua); Blizzard's otherwise.
    local show = (ns.Menu and ns.Menu.Popup) or StaticPopup_Show
    show("GUILDGATEKEEPER_SHARE")
end

-- Register at load (before any reply can arrive), not at login.
C_ChatInfo.RegisterAddonMessagePrefix(PREFIX)

ns.On("PLAYER_LOGIN", function()
    C_Timer.After(8, AskConsent)
    -- Hello after the roster has loaded, jittered so a raid night's logins
    -- don't all broadcast at once.
    Later(10, 25, SayHello)
end)

for _, event in ipairs({ "SKILL_LINES_CHANGED", "PLAYER_SPECIALIZATION_CHANGED",
    "ACTIVE_TALENT_GROUP_CHANGED", "PLAYER_EQUIPMENT_CHANGED" }) do
    ns.On(event, SelfChanged)
end

-- /gg comms: quick status for testers.
function Comms.PrintStatus()
    local s = Comms.stats
    ns.Print(("sharing %s · sent %d · received %d · dropped %d · last result %s · GG users seen %d · sharing with you %d"):format(
        Comms.IsSharing() and "ON" or "off", s.sent, s.received, s.dropped,
        tostring(s.lastResult), Comms.CountUsers(), Comms.CountReporters()))
end
