-- Guild Gatekeeper: audit log (spec F11).
--
-- Two sources, one list (GuildGatekeeperDB.guilds[clubId].eventLog):
--   * Blizzard's guild event log (QueryGuildEventLog / GetNumGuildEvents /
--     GetGuildEventInfo; the same calls as Blizzard's "Guild Log"): invites,
--     joins, promotions, demotions, removals, and departures by anyone. The
--     server keeps only recent history and reports "hours ago", so GG copies
--     each event into its archive (hour precision) and matches repeats within
--     an hour so re-reading the log doesn't duplicate them.
--   * GG's own records for things the server log doesn't track, done through
--     GG on this computer: alt link changes and rank structure changes.
local _, ns = ...

local Audit = {}
ns.Audit = Audit

local MAX_ENTRIES = 2000
local HOUR = 3600

local listeners = {}
function Audit.OnChange(fn) table.insert(listeners, fn) end
local function Notify()
    for i = 1, #listeners do listeners[i]() end
end

local function Store()
    local g = ns.GuildData()
    if not g then return nil end
    g.eventLog = g.eventLog or {}
    return g.eventLog
end

local function Trim(log)
    if #log <= MAX_ENTRIES then return end
    table.sort(log, function(a, b) return (a.ts or 0) < (b.ts or 0) end)
    while #log > MAX_ENTRIES do table.remove(log, 1) end
end

-------------------------------------------------------------------------------
-- GG's own records
-------------------------------------------------------------------------------
-- kind: "link", "unlink", "setmain", "rank-add", "rank-delete", "rank-move",
-- "link-rank", "promo-rules", "level-cap". fields: target, main, rank, direction.
function Audit.Add(kind, fields)
    local log = Store()
    if not log then return end
    local e = { src = "gg", kind = kind, ts = GetServerTime(), who = ns.Safe(UnitName("player")) }
    for k, v in pairs(fields or {}) do e[k] = v end
    log[#log + 1] = e
    Trim(log)
    Notify()
end

-------------------------------------------------------------------------------
-- Blizzard's guild event log
-------------------------------------------------------------------------------
local SERVER_KINDS = { invite = true, join = true, promote = true, demote = true, remove = true, quit = true }

local function HoursAgo(y, mo, d, h)
    return (y or 0) * 8760 + (mo or 0) * 730 + (d or 0) * 24 + (h or 0)
end

-- Names can come back empty the first time the log is read (the client
-- hasn't looked them up yet) and filled in on a later read. So matching is:
--   * one-to-one: each server event claims at most one archived entry, so
--     several real events in the same hour are never merged;
--   * exact names first, then "missing name matches any name" for the same
--     kind, rank, and hour, filling in names the archive was missing;
--   * archived entries with a missing name that the server no longer
--     reports, inside the time range the server still covers, were early
--     reads of events now listed with names: they are removed. Entries with
--     names are never removed.
-- Kinds whose events name a second player (who did it, and to whom).
local HAS_TARGET = { invite = true, promote = true, demote = true, remove = true }
local function MissingName(e)
    return e.who == nil or (HAS_TARGET[e.kind] and e.target == nil) or false
end

local function SameName(a, b, wildcard)
    if a == b then return true end
    return wildcard and (a == nil or b == nil)
end

local function Matches(e, ev, wildcard)
    return e.kind == ev.kind and e.rank == ev.rank and math.abs(e.ts - ev.ts) <= HOUR
        and SameName(e.who, ev.who, wildcard) and SameName(e.target, ev.target, wildcard)
end

-- Reads whatever the server last sent and archives new events. Returns the
-- number of entries added.
function Audit.ImportServerLog()
    if not (GetNumGuildEvents and GetGuildEventInfo) then return end
    local log = Store()
    if not log then return end
    local okN, n = pcall(GetNumGuildEvents)
    if not okN or type(n) ~= "number" or ns.IsSecret(n) then return end

    local now = GetServerTime()
    local incoming, oldest = {}, nil
    for i = 1, n do
        local ok, kind, who, target, rank, y, mo, d, h = pcall(GetGuildEventInfo, i)
        if ok and type(kind) == "string" and not ns.IsSecret(kind) and SERVER_KINDS[kind] then
            local ago = HoursAgo(ns.Safe(y), ns.Safe(mo), ns.Safe(d), ns.Safe(h))
            local ts = now - ago * HOUR
            ts = ts - ts % HOUR
            incoming[#incoming + 1] = { kind = kind, who = ns.Safe(who), target = ns.Safe(target),
                rank = ns.Safe(rank), ts = ts }
            if not oldest or ts < oldest then oldest = ts end
        end
    end
    if #incoming == 0 then return 0 end

    local claimed = {}   -- archived entry -> true once matched in this read
    local function Claim(ev, wildcard)
        for _, e in ipairs(log) do
            if e.src == "server" and not claimed[e] and Matches(e, ev, wildcard) then
                claimed[e] = true
                e.who = e.who or ev.who          -- fill in names that were missing
                e.target = e.target or ev.target
                return true
            end
        end
        return false
    end

    local pending, changed, added = {}, false, 0
    for _, ev in ipairs(incoming) do
        if not Claim(ev, false) then pending[#pending + 1] = ev end
    end
    for _, ev in ipairs(pending) do
        if Claim(ev, true) then
            changed = true
        else
            ev.src = "server"
            log[#log + 1] = ev
            claimed[ev] = true
            added = added + 1
        end
    end

    -- Drop stale early reads: missing a name, inside the server's window, unclaimed.
    for i = #log, 1, -1 do
        local e = log[i]
        -- Strictly newer than the oldest reported event: at the window edge an
        -- unnamed entry might be a real event the server has just dropped.
        if e.src == "server" and not claimed[e] and e.ts > oldest and MissingName(e) then
            table.remove(log, i)
            changed = true
        end
    end

    Audit.lastImport = now
    if added > 0 or changed then
        Trim(log)
        Notify()
    end
    return added
end

function Audit.Request()
    if QueryGuildEventLog and IsInGuild() then pcall(QueryGuildEventLog) end
end

-- Read now, and once more a few seconds later for names that arrive late.
local recheckPending = false
ns.On("GUILD_EVENT_LOG_UPDATE", function()
    Audit.ImportServerLog()
    if not recheckPending then
        recheckPending = true
        C_Timer.After(5, function()
            recheckPending = false
            Audit.ImportServerLog()
        end)
    end
end)
-- Archive even if the Audit log section is never opened.
ns.On("PLAYER_LOGIN", function() C_Timer.After(20, Audit.Request) end)

-------------------------------------------------------------------------------
-- Display
-------------------------------------------------------------------------------
Audit.CATEGORIES = {
    { key = "all",     label = "All events" },
    { key = "ranks",   label = "Rank changes" },
    { key = "members", label = "Joins & leaves" },
    { key = "alts",    label = "Alt links" },
    { key = "levels",  label = "Levels" },
}

local CATEGORY_OF = {
    promote = "ranks", demote = "ranks", ["rank-add"] = "ranks", ["rank-delete"] = "ranks",
    ["rank-move"] = "ranks", ["link-rank"] = "ranks", ["promo-rules"] = "ranks",
    invite = "members", join = "members", remove = "members", quit = "members",
    link = "alts", unlink = "alts", setmain = "alts",
    ["level-cap"] = "levels",
}

local LABELS = {
    promote = "Promote", demote = "Demote", invite = "Invite", join = "Join",
    remove = "Removed", quit = "Left", link = "Alt linked", unlink = "Alt unlinked",
    setmain = "New main", ["rank-add"] = "Rank added", ["rank-delete"] = "Rank deleted",
    ["rank-move"] = "Rank moved", ["link-rank"] = "Linking rank", ["promo-rules"] = "Promotion rules",
    ["level-cap"] = "Max level",
}

local function Q(name) return name or "someone" end

function Audit.Describe(e)
    local k = e.kind
    if k == "promote" then return ("%s promoted %s to %s"):format(Q(e.who), Q(e.target), Q(e.rank)) end
    if k == "demote" then return ("%s demoted %s to %s"):format(Q(e.who), Q(e.target), Q(e.rank)) end
    if k == "invite" then return ("%s invited %s"):format(Q(e.who), Q(e.target)) end
    if k == "join" then return ("%s joined the guild"):format(Q(e.who)) end
    if k == "remove" then return ("%s removed %s from the guild"):format(Q(e.who), Q(e.target)) end
    if k == "quit" then return ("%s left the guild"):format(Q(e.who)) end
    if k == "link" then return ("%s linked %s as an alt of %s"):format(Q(e.who), Q(e.target), Q(e.main)) end
    if k == "unlink" then return ("%s unlinked %s from its main"):format(Q(e.who), Q(e.target)) end
    if k == "setmain" then return ("%s made %s the main of its group"):format(Q(e.who), Q(e.target)) end
    if k == "rank-add" then return ("%s added the rank %s"):format(Q(e.who), Q(e.rank)) end
    if k == "rank-delete" then return ("%s deleted the rank %s"):format(Q(e.who), Q(e.rank)) end
    if k == "rank-move" then return ("%s moved the rank %s %s"):format(Q(e.who), Q(e.rank), e.direction or "") end
    if k == "link-rank" then return ("%s let %s and higher ranks link alts"):format(Q(e.who), Q(e.rank)) end
    if k == "level-cap" then return ("%s reached level %s"):format(Q(e.target), tostring(e.level or "?")) end
    if k == "promo-rules" then
        return ("%s changed the promotion guidelines (%d rank%s)"):format(Q(e.who), e.count or 0, e.count == 1 and "" or "s")
    end
    return k
end

function Audit.Label(e) return LABELS[e.kind] or e.kind end

-- Newest first. category: a key of Audit.CATEGORIES; text: case-insensitive search.
function Audit.Entries(category, text)
    local log = Store() or {}
    text = text and strtrim(text):lower() or ""
    local out = {}
    for _, e in ipairs(log) do
        if (category == "all" or CATEGORY_OF[e.kind] == category)
            and (text == "" or Audit.Describe(e):lower():find(text, 1, true)) then
            out[#out + 1] = e
        end
    end
    table.sort(out, function(a, b) return (a.ts or 0) > (b.ts or 0) end)
    return out
end
