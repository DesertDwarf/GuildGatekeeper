-- Guild Gatekeeper: main-to-alt links (spec F4, §5).
-- Links are stored per guild, keyed by GUID, one level deep:
--   GuildGatekeeperDB.guilds[clubId].links[altGUID] = { main = mainGUID, src, by, ts }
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

-- g.links[alt] = { main, ts, by, src }; g.unlinked[alt] = ts (tombstone, so a
-- sync from an out-of-date player can't resurrect a removed link).
local function GuildTable()
    local g = ns.GuildData()
    if g then
        g.links = g.links or {}
        g.unlinked = g.unlinked or {}
    end
    return g
end

-- Audit log entry for a change made through GG on this computer.
local function NameOf(guid)
    local e = guid and ns.Roster.byGUID[guid]
    return e and e.name or nil
end
local function Record(kind, fields)
    if ns.Audit then ns.Audit.Add(kind, fields) end
end

-- Hooks set by Comms.lua: called for every local change so it can be shared.
Alts.onRecord = nil      -- function(kind "L"|"U", alt, main, ts)
Alts.onThreshold = nil   -- function(order, name, ts)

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
    local t = { order = order, name = GuildControlGetRankName(order), ts = GetServerTime(), src = "gm" }
    g.linkMinRank = t
    if Alts.onThreshold then Alts.onThreshold(t.order, t.name, t.ts) end
    Record("link-rank", { rank = t.name })
    Notify()
end

-- From the GM via comms. Newer wins.
function Alts.ApplyRemoteThreshold(order, name, ts)
    local g = GuildTable()
    if not g then return false end
    local cur = g.linkMinRank
    if cur and (cur.ts or 0) >= ts then return false end
    g.linkMinRank = { order = order, name = name, ts = ts, src = "gm" }
    Notify()
    return true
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

-------------------------------------------------------------------------------
-- Officer ranks: the same GM-chosen rank ("this rank and higher") counts as
-- officers in GG. Officers link alts; the GM can also make some pages
-- officers-only (synced like the rank, P1 in Comms.lua). This only tidies
-- GG's own window: the data is recorded on every player's computer anyway,
-- and Blizzard's permissions (promote, remove, officer notes) are unchanged.
-------------------------------------------------------------------------------
-- (The Inactive list moved to the Management page, which is always
-- officers-only; an "inactive" key from an older GM's client is ignored.)
Alts.OFFICER_PAGES = { "audit", "history" }
local PAGE_OK = { audit = true, history = true }
Alts.onPages = nil   -- function(): set by Comms.lua to share the GM's change

function Alts.IsOfficer() return Alts.CanLink() end

function Alts.OfficersOnly(key)
    local g = GuildTable()
    local p = g and g.officerPages
    return (p and p.pages and p.pages[key]) == true
end

-- Whether a page is hidden from this player.
function Alts.PageHidden(key)
    return Alts.OfficersOnly(key) and not Alts.IsOfficer()
end

function Alts.SetOfficersOnly(key, on)
    local g = GuildTable()
    if not (g and PAGE_OK[key] and IsGuildLeader()) then return end
    local pages = {}
    for k, v in pairs(g.officerPages and g.officerPages.pages or {}) do pages[k] = v end
    pages[key] = on and true or nil
    g.officerPages = { pages = pages, ts = math.max(GetServerTime(), (g.officerPages and g.officerPages.ts or 0) + 1) }
    if Alts.onPages then Alts.onPages() end
    Notify()
end

-- "P1;audit;ts" (or "P1;-;ts"); nil until the GM has chosen.
function Alts.PagesMessage()
    local g = GuildTable()
    local p = g and g.officerPages
    if not p then return nil end
    local keys = {}
    for _, k in ipairs(Alts.OFFICER_PAGES) do
        if p.pages[k] then keys[#keys + 1] = k end
    end
    return ("P1;%s;%d"):format(#keys > 0 and table.concat(keys, ",") or "-", p.ts or 0)
end

-- From the GM via comms. Newer wins; unknown page names are ignored.
function Alts.ApplyRemotePages(list, ts)
    local g = GuildTable()
    if not g then return false end
    if g.officerPages and (g.officerPages.ts or 0) >= ts then return false end
    local pages = {}
    for k in (list or ""):gmatch("[^,]+") do
        if PAGE_OK[k] then pages[k] = true end
    end
    g.officerPages = { pages = pages, ts = ts }
    Notify()
    return true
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
-- Latest timestamp known for an alt (link or tombstone).
local function RecordTs(g, alt)
    local link = g.links[alt]
    return math.max(link and link.ts or 0, g.unlinked[alt] or 0)
end

-- Local changes get a timestamp strictly newer than anything known for that
-- alt, so several edits within one second still order correctly everywhere.
local function NextTs(g, alt)
    return math.max(GetServerTime(), RecordTs(g, alt) + 1)
end

local function SetLink(g, alt, main)
    local ts = NextTs(g, alt)
    g.links[alt] = { main = main, ts = ts, by = ns.Safe(UnitGUID("player")), src = "local" }
    g.unlinked[alt] = nil
    if Alts.onRecord then Alts.onRecord("L", alt, main, ts) end
end

local function SetUnlinked(g, alt)
    local ts = NextTs(g, alt)
    g.links[alt] = nil
    g.unlinked[alt] = ts
    if Alts.onRecord then Alts.onRecord("U", alt, nil, ts) end
end

-- Makes altGUID an alt of targetGUID's group. Returns ok, errorMessage.
function Alts.Link(altGUID, targetGUID)
    if not Alts.CanLink() then return false, "You don't have permission to link alts." end
    local g = GuildTable()
    if not (g and altGUID and targetGUID) then return false end
    local main = Alts.MainOf(targetGUID) or targetGUID
    if altGUID == main then return false, "A character can't be its own alt." end
    -- If the new alt was itself a main, its alts move to the new main.
    local moved = {}
    for alt, link in pairs(g.links) do
        if link.main == altGUID then moved[#moved + 1] = alt end
    end
    for _, alt in ipairs(moved) do SetLink(g, alt, main) end
    SetLink(g, altGUID, main)
    Record("link", { target = NameOf(altGUID), main = NameOf(main) })
    Notify()
    return true
end

function Alts.Unlink(altGUID)
    local g = GuildTable()
    if not (g and Alts.CanLink() and g.links[altGUID]) then return end
    SetUnlinked(g, altGUID)
    Record("unlink", { target = NameOf(altGUID) })
    Notify()
end

-- Promotes an alt to be its group's main (the old main becomes an alt).
function Alts.SetMain(altGUID)
    local g = GuildTable()
    local oldMain = Alts.MainOf(altGUID)
    if not (g and oldMain and Alts.CanLink()) then return end
    -- Tombstone first so receivers never see the new main as someone's alt.
    SetUnlinked(g, altGUID)
    local group = {}
    for alt, link in pairs(g.links) do
        if link.main == oldMain then group[#group + 1] = alt end
    end
    for _, alt in ipairs(group) do SetLink(g, alt, altGUID) end
    SetLink(g, oldMain, altGUID)
    Record("setmain", { target = NameOf(altGUID) })
    Notify()
end

-------------------------------------------------------------------------------
-- Sync (used by Comms.lua)
-------------------------------------------------------------------------------
-- Applies one record from another player. Newer timestamp wins; ties keep
-- what we have. Returns true if anything changed. Caller notifies.
function Alts.ApplyRemote(kind, alt, main, ts)
    local g = GuildTable()
    if not g or ts <= RecordTs(g, alt) then return false end
    if kind == "L" then
        if alt == main then return false end
        g.links[alt] = { main = main, ts = ts, src = "sync" }
        g.unlinked[alt] = nil
    else
        g.links[alt] = nil
        g.unlinked[alt] = ts
    end
    return true
end

function Alts.NotifyChanged() Notify() end

-- count, newest timestamp: a cheap fingerprint to decide whether to sync.
function Alts.Digest()
    local g = GuildTable()
    if not g then return 0, 0 end
    local count, newest = 0, 0
    for _, link in pairs(g.links) do
        count = count + 1
        newest = math.max(newest, link.ts or 0)
    end
    for _, ts in pairs(g.unlinked) do
        count = count + 1
        newest = math.max(newest, ts)
    end
    return count, newest
end

-- Every record, tombstones first: { kind, alt, main, ts }.
function Alts.AllRecords()
    local out = {}
    local g = GuildTable()
    if not g then return out end
    for alt, ts in pairs(g.unlinked) do out[#out + 1] = { "U", alt, nil, ts } end
    for alt, link in pairs(g.links) do out[#out + 1] = { "L", alt, link.main, link.ts or 0 } end
    return out
end
