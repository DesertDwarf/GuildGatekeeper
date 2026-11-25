-- Guild Guardian: guild statistics for the Charts page (counting only; the
-- chart itself is drawn in UI.lua).
local _, ns = ...

local Stats = {}
ns.Stats = Stats

Stats.MODES = {
    { key = "class",      label = "Classes" },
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

-- "Mining 120/150 · Tailoring" -> { "Mining", "Tailoring" }
function Stats.ProfessionNames(text)
    local out = {}
    if type(text) ~= "string" then return out end
    for part in (text .. " · "):gmatch("(.-) · ") do
        local name = strtrim and strtrim(part) or part
        name = name:gsub("%s+%d+/?%d*$", "")
        if name ~= "" then out[#out + 1] = name end
    end
    return out
end

-- The chart rows one member falls into for `mode`, as { key, label, search }.
-- Empty when the data isn't known (spec not shared or inspected yet).
local function Keys(e, mode)
    if mode == "class" then
        return { { key = e.classFile, label = e.className or e.classFile } }
    elseif mode == "spec" then
        if not e.specName then return {} end
        return { { key = e.classFile .. ":" .. e.specName,
            label = e.specName .. " " .. (e.className or ""), search = e.specName } }
    end
    local out = {}
    for _, name in ipairs(Stats.ProfessionNames(e.professions)) do
        out[#out + 1] = { key = name, label = name, search = name }
    end
    return out
end

-- Counts members for one chart.
--   mode: "class" (default), "spec", or "profession"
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
                    row = { key = k.key, label = k.label, search = k.search, count = 0,
                        classFile = mode ~= "profession" and e.classFile or nil }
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
