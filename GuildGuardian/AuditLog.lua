-- Guild Guardian: audit log (spec F11).
--
-- Two sources, one list (GuildGuardianDB.guilds[clubId].eventLog):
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
-- "link-rank". fields: target, main, rank, direction.
function Audit.Add(kind, fields)
    local log = Store()
    if not log then return end
    local e = { src = "gg", kind = kind, ts = GetServerTime(), who = UnitName("player") }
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

local function Key(kind, who, target, rank)
    return table.concat({ kind, who or "", target or "", rank or "" }, "|")
end

-- Reads whatever the server last sent and archives new events.
function Audit.ImportServerLog()
    if not (GetNumGuildEvents and GetGuildEventInfo) then return end
    local log = Store()
    if not log then return end
    local okN, n = pcall(GetNumGuildEvents)
    if not okN or type(n) ~= "number" or ns.IsSecret(n) then return end

    -- Index the archive: key -> list of timestamps.
    local seen = {}
    for _, e in ipairs(log) do
        if e.src == "server" then
            local k = Key(e.kind, e.who, e.target, e.rank)
            seen[k] = seen[k] or {}
            table.insert(seen[k], e.ts)
        end
    end
    local function Known(k, ts)
        for _, t in ipairs(seen[k] or {}) do
            if math.abs(t - ts) <= HOUR then return true end
        end
        return false
    end

    local now = GetServerTime()
    local added = 0
    for i = 1, n do
        local ok, kind, who, target, rank, y, mo, d, h = pcall(GetGuildEventInfo, i)
        if ok and type(kind) == "string" and not ns.IsSecret(kind) and SERVER_KINDS[kind] then
            who, target, rank = ns.Safe(who), ns.Safe(target), ns.Safe(rank)
            local ago = HoursAgo(ns.Safe(y), ns.Safe(mo), ns.Safe(d), ns.Safe(h))
            local ts = now - ago * HOUR
            ts = ts - ts % HOUR
            local k = Key(kind, who, target, rank)
            if not Known(k, ts) then
                log[#log + 1] = { src = "server", kind = kind, who = who, target = target, rank = rank, ts = ts }
                seen[k] = seen[k] or {}
                table.insert(seen[k], ts)
                added = added + 1
            end
        end
    end
    Audit.lastImport = now
    if added > 0 then
        Trim(log)
        Notify()
    end
    return added
end

function Audit.Request()
    if QueryGuildEventLog and IsInGuild() then pcall(QueryGuildEventLog) end
end

ns.On("GUILD_EVENT_LOG_UPDATE", function() Audit.ImportServerLog() end)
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
}

local CATEGORY_OF = {
    promote = "ranks", demote = "ranks", ["rank-add"] = "ranks", ["rank-delete"] = "ranks",
    ["rank-move"] = "ranks", ["link-rank"] = "ranks",
    invite = "members", join = "members", remove = "members", quit = "members",
    link = "alts", unlink = "alts", setmain = "alts",
}

local LABELS = {
    promote = "Promote", demote = "Demote", invite = "Invite", join = "Join",
    remove = "Removed", quit = "Left", link = "Alt linked", unlink = "Alt unlinked",
    setmain = "New main", ["rank-add"] = "Rank added", ["rank-delete"] = "Rank deleted",
    ["rank-move"] = "Rank moved", ["link-rank"] = "Linking rank",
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
