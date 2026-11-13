-- Guild Guardian: main-to-alt links (spec F4, §5).
-- Links are stored per guild, keyed by GUID, one level deep:
--   GuildGuardianDB.guilds[clubId].links[altGUID] = { main = mainGUID, src, by, ts }
-- Linking to an alt re-points to that alt's main, so groups never nest.
-- Who may link: the GM picks the lowest rank allowed (that rank and every rank
-- above it). Links are local to each player's GG for now; sharing them, and the
-- GM's rank choice, comes with addon comms.
local _, ns = ...

local Alts = {}
ns.Alts = Alts

local listeners = {}
function Alts.OnChange(fn) table.insert(listeners, fn) end
local function Notify()
    for i = 1, #listeners do listeners[i]() end
end

local function GuildTable()
    local g = ns.GuildData()
    if g then g.links = g.links or {} end
    return g
end

-------------------------------------------------------------------------------
-- Queries
-------------------------------------------------------------------------------
function Alts.MainOf(guid)
    local g = GuildTable()
    local link = g and guid and g.links[guid]
    return link and link.main or nil
end

-- GUIDs of every alt linked to mainGUID (unordered).
function Alts.AltsOf(mainGUID)
    local out = {}
    local g = GuildTable()
    if not (g and mainGUID) then return out end
    for alt, link in pairs(g.links) do
        if link.main == mainGUID then out[#out + 1] = alt end
    end
    return out
end

-- Adds mainGUID / mainName / altCount to roster entries and folds the main's
-- name into each alt's search text. Called by Roster after every scan.
function Alts.Annotate(members, byGUID)
    for _, e in ipairs(members) do
        e.mainGUID, e.mainName, e.altCount = nil, nil, 0
    end
    local g = GuildTable()
    if not g then return end
    for alt, link in pairs(g.links) do
        local e, m = byGUID[alt], byGUID[link.main]
        if e then
            e.mainGUID = link.main
            local cached = g.members and g.members[link.main]
            e.mainName = (m and m.name) or (cached and cached.name) or nil
        end
        if m then m.altCount = m.altCount + 1 end
    end
    for _, e in ipairs(members) do
        if e.mainName then ns.Roster.UpdateSearchText(e) end
    end
end

-------------------------------------------------------------------------------
-- Permission: GM-chosen minimum rank
-------------------------------------------------------------------------------
-- Returns order, rankName, changed (true if that rank was renamed or removed).
function Alts.Threshold()
    local g = GuildTable()
    local t = g and g.linkMinRank
    if not t then return nil end
    return t.order, t.name, t.changed == true
end

function Alts.SetThreshold(order)
    local g = GuildTable()
    if not (g and IsGuildLeader()) then return end
    g.linkMinRank = { order = order, name = GuildControlGetRankName(order), ts = GetServerTime() }
    Notify()
end

function Alts.CanLink()
    if not IsInGuild() then return false end
    if IsGuildLeader() then return true end
    local order = Alts.Threshold()
    local mine = ns.Roster.myRankOrder
    if order and mine then return mine <= order end
    -- Until the GM's choice reaches this player (addon comms), fall back to
    -- "can promote", which is roughly the officer ranks.
    return (CanGuildPromote and CanGuildPromote()) or false
end

-- Rank order is stored with the rank's name at save time. If the GM reorders
-- ranks, follow the name; if the name is gone (renamed/deleted), keep the
-- order and flag it so the Ranks page can warn.
local function RevalidateThreshold()
    local g = GuildTable()
    local t = g and g.linkMinRank
    if not t then return end
    local num = GuildControlGetNumRanks() or 0
    if num == 0 then return end
    if t.order <= num and GuildControlGetRankName(t.order) == t.name then
        t.changed = nil
        return
    end
    for i = 1, num do
        if GuildControlGetRankName(i) == t.name then
            t.order, t.changed = i, nil
            Notify()
            return
        end
    end
    t.order = math.min(t.order, num)
    t.changed = true
    Notify()
end

ns.On("GUILD_RANKS_UPDATE", RevalidateThreshold)
ns.On("PLAYER_LOGIN", function() C_Timer.After(5, RevalidateThreshold) end)

-------------------------------------------------------------------------------
-- Changes
-------------------------------------------------------------------------------
local function Stamp(link)
    link.ts = GetServerTime()
    link.by = ns.Safe(UnitGUID("player"))
    return link
end

-- Makes altGUID an alt of targetGUID's group. Returns ok, errorMessage.
function Alts.Link(altGUID, targetGUID)
    if not Alts.CanLink() then return false, "You don't have permission to link alts." end
    local g = GuildTable()
    if not (g and altGUID and targetGUID) then return false end
    local main = Alts.MainOf(targetGUID) or targetGUID
    if altGUID == main then return false, "A character can't be its own alt." end
    -- If the new alt was itself a main, its alts move to the new main.
    for _, link in pairs(g.links) do
        if link.main == altGUID then
            link.main = main
            Stamp(link)
        end
    end
    g.links[altGUID] = Stamp({ main = main, src = "officer" })
    Notify()
    return true
end

function Alts.Unlink(altGUID)
    local g = GuildTable()
    if not (g and Alts.CanLink() and g.links[altGUID]) then return end
    g.links[altGUID] = nil
    Notify()
end

-- Promotes an alt to be its group's main (the old main becomes an alt).
function Alts.SetMain(altGUID)
    local g = GuildTable()
    local oldMain = Alts.MainOf(altGUID)
    if not (g and oldMain and Alts.CanLink()) then return end
    for _, link in pairs(g.links) do
        if link.main == oldMain then
            link.main = altGUID
            Stamp(link)
        end
    end
    g.links[altGUID] = nil
    g.links[oldMain] = Stamp({ main = altGUID, src = "officer" })
    Notify()
end
