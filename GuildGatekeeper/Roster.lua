-- Guild Gatekeeper: roster model (C_Club guild members, secret-safe), search and filters.
local _, ns = ...

local Roster = {}
ns.Roster = Roster

Roster.members = {}   -- array of entries, sorted
Roster.overrides = {} -- guid -> { order, rankName, expires }: confirmed changes the server roster hasn't caught up with
Roster.byGUID = {}    -- guid -> entry
Roster.numRanks = 0

local OFFLINE = Enum.ClubMemberPresence and Enum.ClubMemberPresence.Offline or 3
local GUILD_ROSTER_THROTTLE = 15
local SCAN_DELAY = 0.5
local OVERRIDE_SECONDS = 60

local listeners = {}
function Roster.OnChange(fn) table.insert(listeners, fn) end
local function Notify()
    for i = 1, #listeners do listeners[i]() end
end

-------------------------------------------------------------------------------
-- Helpers
-------------------------------------------------------------------------------
local function LastOnlineText(info)
    local y, mo, d, h = ns.Safe(info.lastOnlineYear), ns.Safe(info.lastOnlineMonth),
        ns.Safe(info.lastOnlineDay), ns.Safe(info.lastOnlineHour)
    if not (y or mo or d or h) then return nil end
    if (y or 0) > 0 then return y .. "y" end
    if (mo or 0) > 0 then return mo .. "mo" end
    if (d or 0) > 0 then return d .. "d" end
    if (h or 0) > 0 then return h .. "h" end
    return "<1h"
end

-- Approximate "hours offline" for sorting, from the year/month/day/hour fields.
local function HoursOffline(info)
    return ((ns.Safe(info.lastOnlineYear) or 0) * 8760) + ((ns.Safe(info.lastOnlineMonth) or 0) * 730)
        + ((ns.Safe(info.lastOnlineDay) or 0) * 24) + (ns.Safe(info.lastOnlineHour) or 0)
end

-- Names only: on Forever the roster's professionNRank is not the skill level
-- (always 1; Ric's 52 Leatherworking showed as 1, 2026-11-11).
local function ProfessionText(info)
    local parts = {}
    for i = 1, 2 do
        local name = ns.Safe(info["profession" .. i .. "Name"])
        if type(name) == "string" and name ~= "" then
            parts[#parts + 1] = name
        end
    end
    return table.concat(parts, " · ")
end

-- The player's own professions with real skill levels ("Skinning 96/150").
-- Other members' levels need addon comms (slice 2).
local function SelfProfessionText()
    if not (GetProfessions and GetProfessionInfo) then return nil end
    local ok, prof1, prof2 = pcall(GetProfessions)
    if not ok then return nil end
    local parts = {}
    for _, index in ipairs({ prof1, prof2 }) do
        local okInfo, name, _, rank, maxRank = pcall(GetProfessionInfo, index)
        if okInfo and type(name) == "string" and rank then
            parts[#parts + 1] = maxRank and maxRank > 0 and ("%s %d/%d"):format(name, rank, maxRank)
                or ("%s %d"):format(name, rank)
        end
    end
    if #parts == 0 then return nil end
    return table.concat(parts, " · ")
end

-- Builds a plain-Lua entry from ClubMemberInfo. Returns nil if the member
-- can't be identified (missing or secret GUID).
local function BuildEntry(info)
    if type(info) ~= "table" then return nil end
    local guid = ns.Safe(info.guid)
    local name = ns.Safe(info.name)
    if type(guid) ~= "string" or type(name) ~= "string" or name == "" then return nil end

    local classID = ns.Safe(info.classID)
    local className, classFile
    if classID then className, classFile = GetClassInfo(classID) end
    local presence = ns.Safe(info.presence)

    local e = {
        guid = guid,
        name = name,
        level = ns.Safe(info.level),
        classID = classID,
        className = className,
        classFile = classFile,
        rankName = ns.Safe(info.guildRank) or "",
        rankOrder = ns.Safe(info.guildRankOrder),
        zone = ns.Safe(info.zone) or "",
        online = presence ~= nil and presence ~= OFFLINE,
        presence = presence,
        note = ns.Safe(info.memberNote) or "",
        officerNote = ns.Safe(info.officerNote) or "",
        professions = (info.isSelf == true and SelfProfessionText()) or ProfessionText(info),
        lastOnline = LastOnlineText(info),
        hoursOffline = HoursOffline(info),
        isSelf = info.isSelf == true,
    }
    Roster.UpdateSearchText(e)
    return e
end

function Roster.UpdateSearchText(e)
    e.search = table.concat({ e.name, e.rankName, e.zone, e.note, e.officerNote,
        e.professions, e.className or "", e.mainName or "", e.specName or "" }, "\n"):lower()
end

-- Keeps a just-confirmed rank change visible until the server roster shows it,
-- so a stale roster can never re-arm the buttons with the old rank.
local function ApplyOverrides(byGUID)
    local now = GetTime()
    for guid, o in pairs(Roster.overrides) do
        local e = byGUID[guid]
        if now > o.expires or (e and e.rankOrder == o.order) then
            Roster.overrides[guid] = nil       -- expired, or the server caught up
        elseif e then
            e.rankOrder, e.rankName = o.order, o.rankName
            Roster.UpdateSearchText(e)
        end
    end
end

local function SortEntries(a, b)
    if a.online ~= b.online then return a.online end
    local ra, rb = a.rankOrder or 99, b.rankOrder or 99
    if ra ~= rb then return ra < rb end
    if not a.online and a.hoursOffline ~= b.hoursOffline then return a.hoursOffline < b.hoursOffline end
    return a.name < b.name
end

-------------------------------------------------------------------------------
-- Scanning
-------------------------------------------------------------------------------
local scanPending = false
local deferred = false

function Roster.Scan()
    scanPending = false
    if not IsInGuild() then
        wipe(Roster.members); wipe(Roster.byGUID)
        Notify()
        return
    end
    if InCombatLockdown() or ns.InMessagingLockdown() then
        deferred = true   -- retried on PLAYER_REGEN_ENABLED / next roster event
        return
    end
    deferred = false

    local clubId = ns.Safe(C_Club.GetGuildClubId())
    if not clubId then return end
    local ok, memberIds = pcall(C_Club.GetClubMembers, clubId)
    if not ok or type(memberIds) ~= "table" then return end

    local members, byGUID = {}, {}
    for _, memberId in ipairs(memberIds) do
        local okInfo, info = pcall(C_Club.GetMemberInfo, clubId, memberId)
        local e = okInfo and BuildEntry(info) or nil
        if e and not byGUID[e.guid] then
            members[#members + 1] = e
            byGUID[e.guid] = e
        end
    end
    ApplyOverrides(byGUID)
    if ns.Alts then ns.Alts.Annotate(members, byGUID) end
    if ns.Comms then ns.Comms.Annotate(members) end
    if ns.Inspect then ns.Inspect.Annotate(members) end
    if ns.Roles then ns.Roles.Annotate(members) end   -- after Inspect: chosen roles override
    if ns.Declared then ns.Declared.Annotate(members) end
    for _, e in ipairs(members) do Roster.UpdateSearchText(e) end   -- spec arrives in Annotate
    table.sort(members, SortEntries)
    Roster.members, Roster.byGUID = members, byGUID
    Roster.numRanks = GuildControlGetNumRanks() or 0

    local okSelf, me = pcall(C_Club.GetMemberInfoForSelf, clubId)
    Roster.myRankOrder = okSelf and type(me) == "table" and ns.Safe(me.guildRankOrder) or nil

    Roster.SaveCache()
    Roster.lastScanAt = time()
    Notify()
end

-- Records a rank change confirmed by the server's chat message and updates the
-- current entry right away.
function Roster.ApplyRankChange(guid, order, rankName)
    rankName = rankName or GuildControlGetRankName(order) or ""
    Roster.overrides[guid] = { order = order, rankName = rankName, expires = GetTime() + OVERRIDE_SECONDS }
    ApplyOverrides(Roster.byGUID)
    table.sort(Roster.members, SortEntries)
    Notify()
end

-- Coalesces bursts of roster events (CLUB_MEMBER_UPDATED fires per member).
function Roster.RequestScan()
    if scanPending then return end
    scanPending = true
    C_Timer.After(SCAN_DELAY, Roster.Scan)
end

local lastServerRequest = 0
-- Asks the server for fresh roster data, at most every 15 s unless forced.
function Roster.RequestServerUpdate(force)
    local now = GetTime()
    if not force and now - lastServerRequest < GUILD_ROSTER_THROTTLE then return end
    lastServerRequest = now
    C_GuildInfo.GuildRoster()
end

-- Persists a small, non-secret cache (used later for offline history).
function Roster.SaveCache()
    local g = ns.GuildData()
    if not g then return end
    local now = GetServerTime()
    for _, e in ipairs(Roster.members) do
        local m = g.members[e.guid] or {}
        m.name, m.classID, m.level = e.name, e.classID, e.level
        m.firstSeen = m.firstSeen or now   -- "in the guild since", when no join is logged (Promotions.lua)
        if ns.Levels then ns.Levels.Scanned(m, e, now) end   -- level history, "reached level N"
        if e.online then m.lastSeen = now end
        g.members[e.guid] = m
    end
    g.lastScan = now
end

-------------------------------------------------------------------------------
-- Search and filter
-------------------------------------------------------------------------------
-- Re-applies alt links after they change, without a server round trip.
function Roster.Reannotate()
    if ns.Alts then ns.Alts.Annotate(Roster.members, Roster.byGUID) end
    if ns.Comms then ns.Comms.Annotate(Roster.members) end
    if ns.Inspect then ns.Inspect.Annotate(Roster.members) end
    if ns.Roles then ns.Roles.Annotate(Roster.members) end
    if ns.Declared then ns.Declared.Annotate(Roster.members) end
    for _, e in ipairs(Roster.members) do Roster.UpdateSearchText(e) end
    Notify()
end

-------------------------------------------------------------------------------
-- Sorting: one value getter per sortable column. nil/empty values always sort
-- last (in both directions); ties fall back to the default order.
-------------------------------------------------------------------------------
local function Lower(s)
    if type(s) ~= "string" or s == "" then return nil end
    return s:lower()
end

Roster.SORT_VALUES = {
    name        = function(e) return e.name:lower() end,
    level       = function(e) return e.level end,
    rank        = function(e) return e.rankOrder end,
    zone        = function(e) return Lower(e.zone) end,
    lastSeen    = function(e) return e.online and -1 or e.hoursOffline end,
    professions = function(e) return Lower(e.professions) end,
    spec        = function(e) return Lower(e.specName) end,
    role        = function(e)
        local r = ns.Stats and ns.Stats.ROLE_BY_KEY[e.role or ""]
        return r and r.order or nil
    end,
    ilvl        = function(e) return e.ilvl end,
    talents     = function(e)   -- the most points in one tree (Forever)
        local most
        for _, t in ipairs(e.talents or {}) do
            if not most or t.points > most then most = t.points end
        end
        return most
    end,
    gg          = function(e) return Lower(e.ggVersion) end,
    note        = function(e) return Lower(e.note) end,
    officerNote = function(e) return Lower(e.officerNote) end,
}

local function MakeComparator(key, ascending)
    local get = Roster.SORT_VALUES[key]
    if not get then return SortEntries end
    return function(a, b)
        local va, vb = get(a), get(b)
        if va == nil or vb == nil then
            if va == vb then return SortEntries(a, b) end
            return vb == nil
        end
        if va == vb then return SortEntries(a, b) end
        if ascending then return va < vb end
        return va > vb
    end
end

-------------------------------------------------------------------------------
-- Shared filters: the class bar and "active in the last 14 days", one state
-- for every member page (Roster, Charts, Professions, Management).
-- shared = { classes = set of classFile or nil, activeOnly = bool }
-------------------------------------------------------------------------------
Roster.ACTIVE_DAYS = 14

-- Online now, or last online less than 14 days ago.
function Roster.IsActive(e)
    if e.online then return true end
    return type(e.hoursOffline) == "number" and e.hoursOffline < Roster.ACTIVE_DAYS * 24
end

function Roster.PassesShared(e, shared)
    if not shared then return true end
    if shared.classes and not shared.classes[e.classFile or ""] then return false end
    if shared.activeOnly and not Roster.IsActive(e) then return false end
    return true
end

-- The members that pass; the same list when nothing is picked.
function Roster.Narrow(members, shared)
    if not shared or not (shared.classes or shared.activeOnly) then return members end
    local out = {}
    for _, e in ipairs(members) do
        if Roster.PassesShared(e, shared) then out[#out + 1] = e end
    end
    return out
end

-- filters: { text = "", onlineOnly = bool, mainsOnly = bool, activeOnly = bool,
--            sortKey = key of Roster.SORT_VALUES or nil (default order), sortAscending = bool }
-- Alts are listed right after their main (entry.indent = true). An alt whose
-- main is filtered out (or has left the guild) appears on its own, unindented.
function Roster.Filter(filters)
    local text = filters.text and strtrim(filters.text):lower() or ""
    local byGUID = Roster.byGUID
    local function matches(e)
        return (not filters.onlineOnly or e.online)
            and (not filters.ranks or filters.ranks[e.rankOrder or -1])
            and (not filters.classes or filters.classes[e.classFile or ""])
            and (not filters.activeOnly or Roster.IsActive(e))
            and (not filters.ggOnly or e.ggVersion ~= nil)
            and (not filters.roles or filters.roles[e.role or ""])
            and (not filters.minLevel or (type(e.level) == "number" and e.level >= filters.minLevel))
            and (text == "" or e.search:find(text, 1, true))
    end

    local ordered = Roster.members
    if filters.sortKey and Roster.SORT_VALUES[filters.sortKey] then
        ordered = {}
        for i, e in ipairs(Roster.members) do ordered[i] = e end
        table.sort(ordered, MakeComparator(filters.sortKey, filters.sortAscending))
    end

    local altsByMain = {}
    for _, e in ipairs(ordered) do
        if e.mainGUID and byGUID[e.mainGUID] then
            local list = altsByMain[e.mainGUID] or {}
            list[#list + 1] = e
            altsByMain[e.mainGUID] = list
        end
    end

    local out = {}
    for _, e in ipairs(ordered) do
        local groupedAlt = e.mainGUID and byGUID[e.mainGUID]
        if not groupedAlt then
            -- e is a main, an unlinked member, or an alt whose main left.
            -- Mains only also hides characters that say they are an alt (Declared.lua).
            local shown = matches(e) and not (filters.mainsOnly and (e.mainGUID or e.declaredMain))
            if shown then
                e.indent = false
                out[#out + 1] = e
            end
            local kids = altsByMain[e.guid]
            if kids and not filters.mainsOnly then
                for _, kid in ipairs(kids) do
                    if matches(kid) then
                        kid.indent = shown
                        out[#out + 1] = kid
                    end
                end
            end
        end
    end
    return out
end

function Roster.CountOnline()
    local n = 0
    for _, e in ipairs(Roster.members) do
        if e.online then n = n + 1 end
    end
    return n
end

-------------------------------------------------------------------------------
-- Events
-------------------------------------------------------------------------------
for _, event in ipairs({ "GUILD_ROSTER_UPDATE", "CLUB_MEMBER_UPDATED", "CLUB_MEMBER_ADDED",
    "CLUB_MEMBER_REMOVED", "CLUB_MEMBER_PRESENCE_UPDATED", "PLAYER_GUILD_UPDATE", "INITIAL_CLUBS_LOADED",
    "SKILL_LINES_CHANGED" }) do
    ns.On(event, Roster.RequestScan)
end

ns.On("PLAYER_LOGIN", function()
    Roster.RequestServerUpdate(true)
    Roster.RequestScan()
end)

ns.On("PLAYER_REGEN_ENABLED", function()
    if deferred then Roster.RequestScan() end
end)

-- Alts.lua loads after this file; subscribe once everything is loaded.
ns.On("PLAYER_LOGIN", function()
    if ns.Alts then ns.Alts.OnChange(Roster.Reannotate) end
end)
