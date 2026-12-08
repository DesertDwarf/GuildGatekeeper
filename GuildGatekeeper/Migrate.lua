-- Guild Gatekeeper: one-time carry-over from Guild Guardian, the addon's
-- name before 0.4.0-beta.1.
--
-- WoW loads a saved-variables file only for the addon it belongs to, so
-- Guild Guardian's data (GuildGuardianDB) is visible only while the old
-- GuildGuardian folder is still installed and enabled. When it is, its data
-- is merged in once, at login, without overwriting anything newer:
--   * settings and per-guild data Guild Gatekeeper doesn't have yet are copied;
--   * alt links and the GM's choices (officer rank, officers-only pages,
--     promotion guidelines) follow their timestamps: newer wins;
--   * the audit log, rank-change records, and members are merged, never
--     duplicated.
-- Per-character window positions are not carried over.
local _, ns = ...

local Migrate = {}
ns.Migrate = Migrate

local MAX_EVENTS, MAX_AUDIT = 2000, 500
local TIMESTAMPED = { linkMinRank = true, officerPages = true, promoRules = true }

local function Copy(v)
    if type(v) ~= "table" then return v end
    local out = {}
    for k, x in pairs(v) do out[k] = Copy(x) end
    return out
end

local HOUR = 3600

-- GG's own records: exact. from/to tell apart two quick changes in one second.
local function EventKey(e)
    return table.concat({ tostring(e.src), tostring(e.kind), tostring(e.ts), tostring(e.who),
        tostring(e.target), tostring(e.rank), tostring(e.from), tostring(e.to) }, "")
end

-- Blizzard's guild log is hour-precise and sometimes lacks names, so two
-- archives of one server event can differ by an hour or a missing name
-- (the same rule as AuditLog.lua's Matches).
local function SameName(a, b, wildcard) return a == b or (wildcard and (a == nil or b == nil)) end
local function SameServerEvent(a, b, wildcard)
    return a.kind == b.kind and a.rank == b.rank and math.abs((a.ts or 0) - (b.ts or 0)) <= HOUR
        and SameName(a.who, b.who, wildcard) and SameName(a.target, b.target, wildcard)
end

-- Appends entries of `from` missing in `into`; returns how many were added.
local function MergeLog(into, from, max)
    local seen, byHour, added = {}, {}, 0
    local function Index(e)
        if e.src == "server" then
            local h = math.floor((e.ts or 0) / HOUR)
            byHour[h] = byHour[h] or {}
            table.insert(byHour[h], e)
        else
            seen[EventKey(e)] = true
        end
    end
    -- One-to-one, like AuditLog's Claim: each entry we already had matches
    -- at most one old entry, exact names first, then with a missing name.
    local claimed = {}
    local function FindServer(e)
        local h = math.floor((e.ts or 0) / HOUR)
        for _, wildcard in ipairs({ false, true }) do
            for dh = -1, 1 do
                for _, x in ipairs(byHour[h + dh] or {}) do
                    if not claimed[x] and SameServerEvent(x, e, wildcard) then
                        claimed[x] = true
                        return x
                    end
                end
            end
        end
    end
    for _, e in ipairs(into) do
        if type(e) == "table" then Index(e) end
    end
    for _, e in ipairs(type(from) == "table" and from or {}) do
        if type(e) == "table" then
            if e.src == "server" then
                local x = FindServer(e)
                if x then   -- same event: keep ours, fill in names it lacks
                    x.who = x.who or e.who
                    x.target = x.target or e.target
                else   -- not indexed: two old events never merge with each other
                    into[#into + 1] = Copy(e)
                    added = added + 1
                end
            elseif not seen[EventKey(e)] then
                into[#into + 1] = Copy(e)
                seen[EventKey(e)] = true
                added = added + 1
            end
        end
    end
    table.sort(into, function(a, b) return (a.ts or 0) < (b.ts or 0) end)
    while #into > max do table.remove(into, 1) end
    return added
end

local function T(v) return type(v) == "table" and v or {} end

local function MergeGuild(g, og, counts)
    -- Alt links: whichever record (link or unlink) is newer wins, per alt.
    g.links, g.unlinked = T(g.links), T(g.unlinked)
    local function Ts(links, unlinked, alt)
        local l = links[alt]
        local u = unlinked[alt]
        return math.max(type(l) == "table" and tonumber(l.ts) or 0, tonumber(u) or 0)
    end
    local oLinks, oUnlinked = T(og.links), T(og.unlinked)
    local alts = {}
    for alt in pairs(oLinks) do alts[alt] = true end
    for alt in pairs(oUnlinked) do alts[alt] = true end
    for alt in pairs(alts) do
        if Ts(oLinks, oUnlinked, alt) > Ts(g.links, g.unlinked, alt) then
            g.links[alt] = Copy(oLinks[alt])
            g.unlinked[alt] = oUnlinked[alt]
            if oLinks[alt] then counts.links = counts.links + 1 end
        end
    end

    -- Members: new ones copied; known ones keep their data, gaining only
    -- missing fields, and the earliest "first seen".
    g.members = T(g.members)
    for guid, om in pairs(T(og.members)) do
        local m = g.members[guid]
        if not m then
            g.members[guid] = Copy(om)
        elseif type(om) == "table" and type(m) == "table" then
            for k, v in pairs(om) do
                if m[k] == nil then m[k] = Copy(v) end
            end
            if om.firstSeen and m.firstSeen and om.firstSeen < m.firstSeen then m.firstSeen = om.firstSeen end
        end
    end

    g.eventLog = T(g.eventLog)
    counts.events = counts.events + MergeLog(g.eventLog, og.eventLog, MAX_EVENTS)
    g.audit = T(g.audit)
    counts.events = counts.events + MergeLog(g.audit, og.audit, MAX_AUDIT)

    for k, v in pairs(og) do
        if k ~= "links" and k ~= "unlinked" and k ~= "members" and k ~= "eventLog" and k ~= "audit" then
            if g[k] == nil then
                g[k] = Copy(v)
            elseif TIMESTAMPED[k] and type(v) == "table" and type(g[k]) == "table"
                and (v.ts or 0) > (g[k].ts or 0) then
                g[k] = Copy(v)
            end
        end
    end
end

-- Merges `old` (Guild Guardian's saved data) into `db` once. Returns the
-- counts { guilds, links, events }, or nil when there was nothing to do.
function Migrate.Import(old, db)
    if type(old) ~= "table" or type(db) ~= "table" or db.importedGuardian then return nil end
    local counts = { guilds = 0, links = 0, events = 0 }
    db.settings = db.settings or {}
    for k, v in pairs(type(old.settings) == "table" and old.settings or {}) do
        if db.settings[k] == nil then db.settings[k] = Copy(v) end
    end
    db.guilds = db.guilds or {}
    for key, og in pairs(type(old.guilds) == "table" and old.guilds or {}) do
        if type(og) == "table" then
            counts.guilds = counts.guilds + 1
            if db.guilds[key] == nil then
                db.guilds[key] = Copy(og)
                for _ in pairs(T(og.links)) do counts.links = counts.links + 1 end
                counts.events = counts.events + #T(og.eventLog) + #T(og.audit)
            else
                MergeGuild(db.guilds[key], og, counts)
            end
        end
    end
    db.importedGuardian = GetServerTime and GetServerTime() or time()
    return counts
end

-- At login every addon's saved variables are loaded, whatever the load order.
-- Guarded: an error here must never stop the rest of GG's login setup, and
-- a failed import is marked done so it doesn't retry at every login.
ns.On("PLAYER_LOGIN", function()
    local ok, counts = pcall(Migrate.Import, rawget(_G, "GuildGuardianDB"), ns.db)
    if not ok then
        if type(ns.db) == "table" then ns.db.importedGuardian = GetServerTime() end
        ns.Print("couldn't bring over the old Guild Guardian data (" .. tostring(counts) .. ").")
        return
    end
    if not counts then return end
    ns.Print(("brought over your Guild Guardian data (%d guild%s, %d alt link%s, %d log entr%s). "
        .. "You can now delete the old GuildGuardian addon folder."):format(
        counts.guilds, counts.guilds == 1 and "" or "s", counts.links, counts.links == 1 and "" or "s",
        counts.events, counts.events == 1 and "y" or "ies"))
end)
