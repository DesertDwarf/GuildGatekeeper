-- Guild Gatekeeper: promotion suggestions (Management page).
--
-- The Guild Master sets one rule per rank: how long in the guild, what
-- level, and how recently online a member of that rank should be before GG
-- suggests promoting them one rank. Rules are guidelines only: GG never
-- promotes by itself, and officers promote whoever they like. Rules sync to
-- other GG users (R1 in Comms.lua, accepted only from the GM).
--
-- "In the guild since": WoW doesn't tell addons when someone joined. GG
-- uses the newest "joined" event in its Audit log (copied from Blizzard's
-- guild log) and otherwise the first time GG saw the member in the roster
-- (Roster.SaveCache). Members who were there before GG count from then.
local _, ns = ...

local Promotions = {}
ns.Promotions = Promotions

local DAY = 86400
-- Limits for the three numbers; 0 means "no requirement".
Promotions.MAX_DAYS, Promotions.MAX_LEVEL, Promotions.MAX_ONLINE = 999, 999, 999

local listeners = {}
function Promotions.OnChange(fn) table.insert(listeners, fn) end
local function Notify()
    for i = 1, #listeners do listeners[i]() end
end
Promotions.onRules = nil   -- function(): set by Comms.lua to share the GM's change

local function GuildTable()
    return ns.GuildData()
end

local function ShortName(name)
    if type(name) ~= "string" then return nil end
    return (name:match("^[^%-]+") or name):lower()
end

local function Clamp(n, max)
    n = math.floor(tonumber(n) or 0)
    if n < 0 then return 0 end
    if n > max then return max end
    return n
end

-------------------------------------------------------------------------------
-- Rules: g.promoRules = { rules = { { order, name, days, level, online }, ... }, ts }
-- A rule belongs to the rank promoted FROM (`order`), stored with that
-- rank's name so it follows the rank if the GM reorders ranks. If the name
-- is gone (renamed or deleted), the rule is ignored and flagged.
-------------------------------------------------------------------------------
local function RankName(order)
    local name = GuildControlGetRankName and GuildControlGetRankName(order)
    if type(name) ~= "string" or ns.IsSecret(name) then return nil end
    return name
end

-- The current order of a stored rule's rank, or nil if that rank is gone.
local function ResolveOrder(rule)
    local num = GuildControlGetNumRanks and GuildControlGetNumRanks() or 0
    if rule.order <= num and RankName(rule.order) == rule.name then return rule.order end
    for i = 1, num do
        if RankName(i) == rule.name then return i end
    end
    return nil
end

-- Rules keyed by the current rank order: { [order] = rule }. Rules for
-- ranks that were renamed or deleted come back in the second table.
function Promotions.Rules()
    local g = GuildTable()
    local stored = g and g.promoRules and g.promoRules.rules or {}
    local byOrder, lost = {}, {}
    for _, r in ipairs(stored) do
        local order = ResolveOrder(r)
        if order and order >= 3 then byOrder[order] = r else lost[#lost + 1] = r end
    end
    return byOrder, lost
end

function Promotions.HasRules()
    return next((Promotions.Rules())) ~= nil
end

local function Store(rules, ts)
    local g = GuildTable()
    if not g then return end
    g.promoRules = { rules = rules, ts = ts }
    Notify()
end

-- `byOrder` = { [order] = { days, level, online } } for ranks 3 and lower.
-- Only the Guild Master can set rules.
function Promotions.SetRules(byOrder)
    local g = GuildTable()
    if not (g and IsGuildLeader()) then return false end
    local rules = {}
    for order, r in pairs(byOrder) do
        local name = RankName(order)
        if name and order >= 3 then
            rules[#rules + 1] = { order = order, name = name, days = Clamp(r.days, Promotions.MAX_DAYS),
                level = Clamp(r.level, Promotions.MAX_LEVEL), online = Clamp(r.online, Promotions.MAX_ONLINE) }
        end
    end
    table.sort(rules, function(a, b) return a.order < b.order end)
    local ts = math.max(GetServerTime(), (g.promoRules and g.promoRules.ts or 0) + 1)
    Store(rules, ts)
    if ns.Audit then ns.Audit.Add("promo-rules", { count = #rules }) end
    if Promotions.onRules then Promotions.onRules() end
    return true
end

-- "R1;ts;order,days,level,online|..." or "R1;ts;-". Ranks travel by order
-- only (names can be long and the message must stay short); receivers take
-- the names from their own copy of the guild's ranks.
function Promotions.Message()
    local g = GuildTable()
    local p = g and g.promoRules
    if not p then return nil end
    local parts = {}
    for order, r in pairs((Promotions.Rules())) do
        parts[#parts + 1] = ("%d,%d,%d,%d"):format(order, r.days, r.level, r.online)
    end
    table.sort(parts)
    return ("R1;%d;%s"):format(p.ts or 0, #parts > 0 and table.concat(parts, "|") or "-")
end

-- From the GM via comms. Newer wins; anything malformed is ignored.
function Promotions.ApplyRemote(ts, list)
    local g = GuildTable()
    if not (g and ts and list) then return false end
    if g.promoRules and (g.promoRules.ts or 0) >= ts then return false end
    local rules = {}
    if list ~= "-" then
        for item in list:gmatch("[^|]+") do
            local order, days, level, online = item:match("^(%d+),(%d+),(%d+),(%d+)$")
            order = tonumber(order)
            local name = order and order >= 3 and RankName(order)
            if not name then return false end
            rules[#rules + 1] = { order = order, name = name, days = Clamp(days, Promotions.MAX_DAYS),
                level = Clamp(level, Promotions.MAX_LEVEL), online = Clamp(online, Promotions.MAX_ONLINE) }
        end
    end
    Store(rules, ts)
    return true
end

-------------------------------------------------------------------------------
-- In the guild since
-------------------------------------------------------------------------------
-- Newest join per short name, from the Audit log's copy of Blizzard's log.
local function JoinIndex()
    local g = GuildTable()
    local out = {}
    for _, e in ipairs(g and g.eventLog or {}) do
        if e.src == "server" and e.kind == "join" and e.who and e.ts then
            local key = ShortName(e.who)
            if key and (out[key] or 0) < e.ts then out[key] = e.ts end
        end
    end
    return out
end

-- Returns ts, source ("joined" or "seen"), or nil when GG knows nothing.
function Promotions.Since(entry, joins)
    joins = joins or JoinIndex()
    local joined = joins[ShortName(entry.name) or ""]
    if joined then return joined, "joined" end
    local g = GuildTable()
    local m = g and g.members[entry.guid]
    if m and m.firstSeen then return m.firstSeen, "seen" end
    return nil
end

-------------------------------------------------------------------------------
-- Who qualifies
-------------------------------------------------------------------------------
-- Days offline (0 when online), from the roster's approximate hours.
local function DaysAway(entry)
    if entry.online then return 0 end
    return math.floor((entry.hoursOffline or 0) / 24)
end

-- Does `entry` meet `rule`? Returns ok, days (in guild, or nil if unknown), source.
function Promotions.Meets(entry, rule, now, joins)
    local since, source = Promotions.Since(entry, joins)
    local days = since and math.max(0, math.floor((now - since) / DAY)) or nil
    if rule.days > 0 and (days == nil or days < rule.days) then return false, days, source end
    if rule.level > 0 and (type(entry.level) ~= "number" or entry.level < rule.level) then return false, days, source end
    if rule.online > 0 and DaysAway(entry) > rule.online then return false, days, source end
    return true, days, source
end

-- Everyone who meets their rank's rule, highest rank first, then longest in
-- the guild. Each: { e = entry, days = n or nil, source = "joined"|"seen", to = order }
function Promotions.Suggestions(members, now)
    local rules = Promotions.Rules()
    if not next(rules) then return {} end
    local joins = JoinIndex()
    local out = {}
    for _, e in ipairs(members) do
        local rule = e.rankOrder and rules[e.rankOrder]
        if rule and not e.isSelf then
            local ok, days, source = Promotions.Meets(e, rule, now, joins)
            if ok then out[#out + 1] = { e = e, days = days, source = source, to = e.rankOrder - 1 } end
        end
    end
    table.sort(out, function(a, b)
        if a.e.rankOrder ~= b.e.rankOrder then return a.e.rankOrder < b.e.rankOrder end
        if (a.days or -1) ~= (b.days or -1) then return (a.days or -1) > (b.days or -1) end
        return a.e.name < b.e.name
    end)
    return out
end

-- Rank renames and reorders change which rules apply.
ns.On("GUILD_RANKS_UPDATE", Notify)
