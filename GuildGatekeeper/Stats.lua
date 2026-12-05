-- Guild Gatekeeper: guild statistics for the Charts page (counting only; the
-- chart itself is drawn in UI.lua).
local _, ns = ...

local Stats = {}
ns.Stats = Stats

Stats.MODES = {
    { key = "class",      label = "Classes" },
    { key = "role",       label = "Roles" },
    { key = "spec",       label = "Specs" },
    { key = "profession", label = "Professions" },
}

-- The highest level anyone in the guild has reached. Used as "max level"
-- instead of the game's level cap, which differs between Forever and
-- retail and which a new guild may not have reached yet.
function Stats.TopLevel(members)
    local top = 0
    for _, e in ipairs(members or {}) do
        if type(e.level) == "number" and e.level > top then top = e.level end
    end
    return top > 0 and top or nil
end

-------------------------------------------------------------------------------
-- Professions
-------------------------------------------------------------------------------
-- The primary professions of this client. Forever has vanilla content (its
-- interface number is below 20000), so no Inscription or Jewelcrafting.
local VANILLA_PROFESSIONS = { "Alchemy", "Blacksmithing", "Enchanting", "Engineering", "Herbalism",
    "Leatherworking", "Mining", "Skinning", "Tailoring" }
local LATER_PROFESSIONS = { "Inscription", "Jewelcrafting" }

function Stats.AllProfessions()
    local out = {}
    for _, n in ipairs(VANILLA_PROFESSIONS) do out[#out + 1] = n end
    local iface = GetBuildInfo and select(4, GetBuildInfo())
    if not (type(iface) == "number" and iface < 20000) then
        for _, n in ipairs(LATER_PROFESSIONS) do out[#out + 1] = n end
    end
    table.sort(out)
    return out
end

-- "Khaz Algar Tailoring" counts as Tailoring: names that end in a known
-- profession are shortened to it. Anything else is kept as it is.
local KNOWN = {}
for _, n in ipairs(VANILLA_PROFESSIONS) do KNOWN[#KNOWN + 1] = n end
for _, n in ipairs(LATER_PROFESSIONS) do KNOWN[#KNOWN + 1] = n end
local function BaseProfession(name)
    for _, n in ipairs(KNOWN) do
        if name == n or name:sub(-(#n + 1)) == " " .. n then return n end
    end
    return name
end

-- "Mining 120/150 · Tailoring" -> { { name = "Mining", skill = 120, max = 150 }, { name = "Tailoring" } }
-- Levels are known for yourself and for guildmates who share; Blizzard's
-- roster lists names only.
function Stats.Professions(text)
    local out = {}
    if type(text) ~= "string" then return out end
    for part in (text .. " · "):gmatch("(.-) · ") do
        part = strtrim and strtrim(part) or part
        local name, skill, max = part:match("^(.-)%s+(%d+)/(%d+)$")
        if not name then name, skill = part:match("^(.-)%s+(%d+)$") end
        name = name or part
        if name ~= "" then
            out[#out + 1] = { name = BaseProfession(name), skill = tonumber(skill), max = tonumber(max) }
        end
    end
    return out
end

-- "Mining 120/150 · Tailoring" -> { "Mining", "Tailoring" }
function Stats.ProfessionNames(text)
    local out = {}
    for i, p in ipairs(Stats.Professions(text)) do out[i] = p.name end
    return out
end

-- Who has which profession, for the Professions page.
--   opts.onlineOnly: only members online now
-- Returns a list of every profession of this client plus any other seen,
-- sorted by name: { name, members = { { e, skill, max } }, total }.
-- `total` counts everyone with it (online or not); `members` follows the
-- options and is sorted by skill (unknown last), then online, then name.
function Stats.Crafters(members, opts)
    opts = opts or {}
    local byName, list = {}, {}
    local function Row(name)
        local r = byName[name]
        if not r then
            r = { name = name, members = {}, total = 0 }
            byName[name] = r
            list[#list + 1] = r
        end
        return r
    end
    for _, name in ipairs(Stats.AllProfessions()) do Row(name) end
    for _, e in ipairs(members or {}) do
        for _, p in ipairs(Stats.Professions(e.professions)) do
            local r = Row(p.name)
            r.total = r.total + 1
            if not opts.onlineOnly or e.online then
                r.members[#r.members + 1] = { e = e, skill = p.skill, max = p.max }
            end
        end
    end
    table.sort(list, function(a, b) return a.name < b.name end)
    for _, r in ipairs(list) do
        table.sort(r.members, function(a, b)
            if (a.skill ~= nil) ~= (b.skill ~= nil) then return a.skill ~= nil end
            if a.skill and a.skill ~= b.skill then return a.skill > b.skill end
            if (a.e.online and true or false) ~= (b.e.online and true or false) then return a.e.online == true end
            return a.e.name < b.e.name
        end)
    end
    return list
end

-- The chart rows one member falls into for `mode`, as { key, label, search }.
-- Empty when the data isn't known (spec not shared or inspected yet).
local function Keys(e, mode)
    if mode == "class" then
        return { { key = e.classFile, label = e.className or e.classFile } }
    elseif mode == "role" then
        local r = Stats.ROLE_BY_KEY[e.role or ""]
        if not r then return {} end
        return { { key = r.key, label = r.label, role = r.key } }
    elseif mode == "spec" then
        if not e.specName then return {} end
        return { { key = e.classFile .. ":" .. e.specName,
            label = e.specName .. " " .. (e.className or ""), search = e.specName, role = e.role } }
    end
    local out = {}
    for _, name in ipairs(Stats.ProfessionNames(e.professions)) do
        out[#out + 1] = { key = name, label = name, search = name }
    end
    return out
end

-- Counts members for one chart.
--   mode: "class" (default), "role", "spec", or "profession"
--   opts.onlineOnly: only members online now
--   opts.mainsOnly:  skip linked or declared alts (the roster's "Mains only" rule)
--   opts.minLevel:   only members at this level or higher
-- Returns:
--   list:  rows { key, label, classFile, search, count, share } sorted by
--          count (most first, then by label). share = count / known.
--          Every row seen in the guild is listed, even at 0 after the
--          options, so "nobody online plays this" still shows.
--   total: members counted
--   known: counted members with data for this chart (= total for classes;
--          a member with two professions counts once here)
function Stats.Counts(members, mode, opts)
    mode, opts = mode or "class", opts or {}
    local byKey, list, total, known = {}, {}, 0, 0
    for _, e in ipairs(members or {}) do
        if e.classFile then
            local counted = (not opts.onlineOnly or e.online)
                and not (opts.mainsOnly and (e.mainGUID or e.declaredMain))
                and (not opts.minLevel or (type(e.level) == "number" and e.level >= opts.minLevel))
            if counted then total = total + 1 end
            local keys = Keys(e, mode)
            if counted and #keys > 0 then known = known + 1 end
            for _, k in ipairs(keys) do
                local row = byKey[k.key]
                if not row then
                    row = { key = k.key, label = k.label, search = k.search, count = 0, role = k.role,
                        classFile = (mode == "class" or mode == "spec") and e.classFile or nil }
                    byKey[k.key] = row
                    list[#list + 1] = row
                end
                if counted then row.count = row.count + 1 end
            end
        end
    end
    for _, row in ipairs(list) do row.share = known > 0 and row.count / known or 0 end
    table.sort(list, function(a, b)
        if a.count ~= b.count then return a.count > b.count end
        return a.label < b.label
    end)
    return list, total, known
end

-------------------------------------------------------------------------------
-- Inactivity report
-------------------------------------------------------------------------------
-- Players (a main with its alts, or a lone character) whose characters have
-- all been offline at least `days` days. Alts are grouped by officer links,
-- then by declared mains. `rankOrder` (optional) keeps only players whose
-- main has that rank.
-- Returns groups sorted by time offline (longest first):
--   { main = entry, alts = { entries }, hours = hours offline of the
--     player's most recently seen character }
function Stats.Inactive(members, byGUID, days, rankOrder)
    byGUID = byGUID or {}
    local groups, order = {}, {}
    local function Root(e)
        if e.mainGUID and byGUID[e.mainGUID] then return e.mainGUID end
        if e.declaredMain and byGUID[e.declaredMain] then return e.declaredMain end
        return e.guid
    end
    for _, e in ipairs(members or {}) do
        local root = Root(e)
        local g = groups[root]
        if not g then
            g = { main = byGUID[root] or e, alts = {}, hours = math.huge }
            groups[root] = g
            order[#order + 1] = g
        end
        if e ~= g.main then g.alts[#g.alts + 1] = e end
        local h = e.online and 0 or (e.hoursOffline or 0)
        if h < g.hours then g.hours = h end
    end
    local out, limit = {}, (days or 0) * 24
    for _, g in ipairs(order) do
        if g.hours >= limit and (not rankOrder or g.main.rankOrder == rankOrder) then
            table.sort(g.alts, function(a, b) return (a.name or "") < (b.name or "") end)
            out[#out + 1] = g
        end
    end
    table.sort(out, function(a, b)
        if a.hours ~= b.hours then return a.hours > b.hours end
        return (a.main.name or "") < (b.main.name or "")
    end)
    return out
end

-------------------------------------------------------------------------------
-- Roles (Tank / Healer / DPS)
-------------------------------------------------------------------------------
Stats.ROLES = {
    { key = "TANK",    label = "Tank",   color = { 0.35, 0.6, 1 } },
    { key = "HEALER",  label = "Healer", color = { 0.3, 0.9, 0.4 } },
    { key = "DAMAGER", label = "DPS",    color = { 1, 0.4, 0.35 } },
}
Stats.ROLE_BY_KEY = {}
for i, r in ipairs(Stats.ROLES) do
    r.order = i
    Stats.ROLE_BY_KEY[r.key] = r
end

-- Classes that can only deal damage: their role is known without a spec.
local DPS_ONLY = { HUNTER = true, MAGE = true, ROGUE = true, WARLOCK = true }

-- English spec and talent-tree names (retail specs and Forever's trees). Only
-- used when the game can't say (Forever, or a spec seen without its ID).
local SPEC_ROLES = {
    WARRIOR = { Protection = "TANK", Arms = "DAMAGER", Fury = "DAMAGER" },
    PALADIN = { Protection = "TANK", Holy = "HEALER", Retribution = "DAMAGER" },
    PRIEST = { Discipline = "HEALER", Holy = "HEALER", Shadow = "DAMAGER" },
    -- Forever's "Feral Combat" tree covers both cat (DPS) and bear (tank);
    -- it's counted as DPS.
    DRUID = { Guardian = "TANK", Restoration = "HEALER", Balance = "DAMAGER",
        Feral = "DAMAGER", ["Feral Combat"] = "DAMAGER" },
    SHAMAN = { Restoration = "HEALER", Elemental = "DAMAGER", Enhancement = "DAMAGER" },
    MONK = { Brewmaster = "TANK", Mistweaver = "HEALER", Windwalker = "DAMAGER" },
    DEATHKNIGHT = { Blood = "TANK", Frost = "DAMAGER", Unholy = "DAMAGER" },
    DEMONHUNTER = { Vengeance = "TANK", Havoc = "DAMAGER", Devourer = "DAMAGER" },
    EVOKER = { Preservation = "HEALER", Devastation = "DAMAGER", Augmentation = "DAMAGER" },
}

-- A member's role: the game's own answer for the spec (`apiRole`) when there
-- is one, then the class, then the spec name. nil when unknown.
function Stats.Role(classFile, specName, apiRole)
    if Stats.ROLE_BY_KEY[apiRole or ""] then return apiRole end
    if DPS_ONLY[classFile or ""] then return "DAMAGER" end
    local t = SPEC_ROLES[classFile or ""]
    return t and specName and t[specName] or nil
end

-- Specs chart rows grouped under role headers (Tank, Healer, DPS, then
-- specs whose role isn't known). Headers: { header = true, role, label,
-- count, share }; spec rows get indent = true.
function Stats.GroupByRole(list)
    local groups = {}
    for _, r in ipairs(Stats.ROLES) do groups[r.key] = {} end
    local other = {}
    for _, row in ipairs(list) do
        local g = row.role and groups[row.role] or other
        g[#g + 1] = row
    end
    local out = {}
    local function Emit(key, label, rows)
        if #rows == 0 then return end
        local count, share = 0, 0
        for _, row in ipairs(rows) do
            count, share = count + row.count, share + row.share
        end
        out[#out + 1] = { header = true, role = key, key = "role:" .. (key or "other"),
            label = label, count = count, share = share }
        for _, row in ipairs(rows) do
            row.indent = true
            out[#out + 1] = row
        end
    end
    for _, r in ipairs(Stats.ROLES) do Emit(r.key, r.label, groups[r.key]) end
    Emit(nil, "Role not known", other)
    return out
end
