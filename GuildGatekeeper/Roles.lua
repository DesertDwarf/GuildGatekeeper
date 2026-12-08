-- Guild Gatekeeper: chosen roles (Aurochs's idea 17).
--
-- By default a member's role (Tank / Healer / DPS) comes from their class and
-- spec (Stats.Role). Players can pick their planned role per character in
-- Settings, and officers can set anyone's role. Which one counts:
--   officer's choice  >  the player's own choice  >  automatic
-- Records, per guild: g.roles[guid] = { own = { role, ts }, officer = { role, ts, by } }
-- A nil role with a ts is a cleared choice (it still wins over older ones).
--
-- Shared over comms (Comms.lua):
--   O1;role|-;ts         the sender's own choice for the character sending it
--   O2;guid;role|-;ts;by an officer's choice for anyone; accepted only from
--                        officer ranks (the same check as alt links). `by` is
--                        the officer who chose it, kept when relayed.
--   OD;count;newest      officer-role digest (whisper, from officers to a newcomer)
--   OQ                   "send me the officer roles" (whisper); like D1/Q1 for alt links
local _, ns = ...

local Roles = {}
ns.Roles = Roles

Roles.VALID = { TANK = true, HEALER = true, DAMAGER = true }

local function Guild() return ns.GuildData() end

local function Record(g, guid)
    g.roles = g.roles or {}
    local r = g.roles[guid]
    if not r then
        r = {}
        g.roles[guid] = r
    end
    return r
end

-- Parses a role field from a message: role, true when valid ("-" = none).
function Roles.Parse(field)
    if field == "-" then return nil, true end
    if Roles.VALID[field] then return field, true end
    return nil, false
end

-- Stores one choice (kind "own" or "officer") if it is newer. Returns true if changed.
local function Apply(guid, kind, role, ts, by)
    local g = Guild()
    if not (g and guid and type(ts) == "number") then return false end
    if role ~= nil and not Roles.VALID[role] then return false end
    local r = Record(g, guid)
    local cur = r[kind]
    if cur and ts <= (cur.ts or 0) then return false end
    r[kind] = { role = role, ts = ts, by = by }
    return true
end

function Roles.ApplyOwn(guid, role, ts) return Apply(guid, "own", role, ts) end
function Roles.ApplyOfficer(guid, role, ts, by) return Apply(guid, "officer", role, ts, by) end

local function SelfGUID()
    for _, e in ipairs(ns.Roster.members or {}) do
        if e.isSelf then return e.guid end
    end
end

-- This character's own choice (nil = automatic).
function Roles.MyRole()
    local g, me = Guild(), SelfGUID()
    local r = g and me and g.roles and g.roles[me]
    return r and r.own and r.own.role or nil
end

function Roles.SetMyRole(role)
    local me = SelfGUID()
    if not me then return end
    local ts = GetServerTime()
    if Roles.ApplyOwn(me, role, ts) then
        ns.Roster.Reannotate()
        if Roles.onOwn then Roles.onOwn(role, ts) end
    end
end

-- The O1 for this character, or nil if it never picked a role.
function Roles.Message()
    local g, me = Guild(), SelfGUID()
    local own = g and me and g.roles and g.roles[me] and g.roles[me].own
    if not own then return nil end
    return ("O1;%s;%d"):format(own.role or "-", own.ts)
end

-- An officer sets (or with nil, hands back) a member's role.
function Roles.SetOfficerRole(guid, role)
    if not ns.Alts.CanLink() then return false end
    local ts = GetServerTime()
    if not Roles.ApplyOfficer(guid, role, ts, ns.Safe(UnitName("player"))) then return false end
    ns.Roster.Reannotate()
    if Roles.onOfficer then Roles.onOfficer(guid, role, ts) end
    return true
end

-- Every officer record, for a newcomer: { guid, role-or-nil, ts, by }.
function Roles.OfficerRecords()
    local g, out = Guild(), {}
    for guid, r in pairs(g and g.roles or {}) do
        if r.officer then out[#out + 1] = { guid, r.officer.role, r.officer.ts, r.officer.by } end
    end
    table.sort(out, function(a, b) return a[1] < b[1] end)
    return out
end

-- How many officer records we hold, and the newest ts (for OD).
function Roles.Digest()
    local g, count, newest = Guild(), 0, 0
    for _, r in pairs(g and g.roles or {}) do
        if r.officer then
            count = count + 1
            if (r.officer.ts or 0) > newest then newest = r.officer.ts end
        end
    end
    return count, newest
end

-- The O2 line for one record.
function Roles.OfficerMessage(guid, role, ts, by)
    by = tostring(by or ""):gsub("[;|]", "")
    return ("O2;%s;%s;%d;%s"):format(guid, role or "-", ts, by)
end

-- role, source ("officer", "player", or "auto"), and who set it (officer name).
function Roles.Effective(record, autoRole)
    if record then
        if record.officer and record.officer.role then return record.officer.role, "officer", record.officer.by end
        if record.own and record.own.role then return record.own.role, "player" end
    end
    return autoRole, "auto"
end

-- Runs after Inspect.Annotate, which sets e.role automatically:
-- e.autoRole keeps that, e.role becomes the role in effect.
function Roles.Annotate(members)
    local g = Guild()
    local roles = g and g.roles or {}
    for _, e in ipairs(members) do
        e.autoRole = e.role
        e.role, e.roleSource, e.roleBy = Roles.Effective(roles[e.guid], e.autoRole)
    end
end
