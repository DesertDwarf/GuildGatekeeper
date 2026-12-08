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

local function EventKey(e)
    return table.concat({ tostring(e.src), tostring(e.kind), tostring(e.ts), tostring(e.who),
        tostring(e.target), tostring(e.rank) }, "\1")
end

-- Appends entries of `from` missing in `into`; returns how many were added.
local function MergeLog(into, from, max)
    local seen, added = {}, 0
    for _, e in ipairs(into) do seen[EventKey(e)] = true end
    for _, e in ipairs(from or {}) do
        if type(e) == "table" and not seen[EventKey(e)] then
            into[#into + 1] = Copy(e)
            seen[EventKey(e)] = true
            added = added + 1
        end
    end
    table.sort(into, function(a, b) return (a.ts or 0) < (b.ts or 0) end)
    while #into > max do table.remove(into, 1) end
    return added
end

local function MergeGuild(g, og, counts)
    -- Alt links: whichever record (link or unlink) is newer wins, per alt.
    g.links, g.unlinked = g.links or {}, g.unlinked or {}
    local function Ts(links, unlinked, alt)
        local l = links[alt]
        return math.max(l and l.ts or 0, unlinked[alt] or 0)
    end
    local oLinks, oUnlinked = og.links or {}, og.unlinked or {}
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
    g.members = g.members or {}
    for guid, om in pairs(og.members or {}) do
        local m = g.members[guid]
        if not m then
            g.members[guid] = Copy(om)
        elseif type(om) == "table" then
            for k, v in pairs(om) do
                if m[k] == nil then m[k] = Copy(v) end
            end
            if om.firstSeen and m.firstSeen and om.firstSeen < m.firstSeen then m.firstSeen = om.firstSeen end
        end
    end

    g.eventLog = g.eventLog or {}
    counts.events = counts.events + MergeLog(g.eventLog, og.eventLog, MAX_EVENTS)
    g.audit = g.audit or {}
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
                for _ in pairs(og.links or {}) do counts.links = counts.links + 1 end
                counts.events = counts.events + #(og.eventLog or {}) + #(og.audit or {})
            else
                MergeGuild(db.guilds[key], og, counts)
            end
        end
    end
    db.importedGuardian = GetServerTime and GetServerTime() or time()
    return counts
end

-- At login every addon's saved variables are loaded, whatever the load order.
ns.On("PLAYER_LOGIN", function()
    local counts = Migrate.Import(rawget(_G, "GuildGuardianDB"), ns.db)
    if not counts then return end
    ns.Print(("brought over your Guild Guardian data (%d guild%s, %d alt link%s, %d log entr%s). "
        .. "You can now delete the old GuildGuardian addon folder."):format(
        counts.guilds, counts.guilds == 1 and "" or "s", counts.links, counts.links == 1 and "" or "s",
        counts.events, counts.events == 1 and "y" or "ies"))
end)
