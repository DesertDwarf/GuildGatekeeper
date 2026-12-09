-- Guild Gatekeeper: opportunistic inspect (spec F9).
--
-- Fills in spec, item level, and equipped item IDs for guildmates who don't
-- run GG (or don't share), by inspecting guild members the player targets or
-- groups with. Out of combat only, one request at a time, never while
-- Blizzard's Inspect window is open, and each member at most once per
-- REFRESH_AFTER. Results go to GuildGatekeeperDB.guilds[clubId].members[guid].inspected.
--
-- Verified 2026-11-14 (T9): retail returns real specs (66 = Protection) and
-- item level; Forever returns item level and gear, but its "spec" is one
-- placeholder per class named after the class (1486 = "Paladin"), so on
-- Forever spec is left blank and only comes from GG's shared data.
local _, ns = ...

local Inspect = {}
ns.Inspect = Inspect

local REFRESH_AFTER = 30 * 60   -- seconds before the same member is inspected again
local MIN_GAP = 2.5             -- seconds between GG's inspect requests
local TIMEOUT = 5               -- seconds to wait for INSPECT_READY
local RETRY_FAILED = 60         -- seconds before retrying a member that didn't answer

local pending          -- { guid, unit, sentAt }
local lastSent = 0
local failed = {}      -- guid -> GetTime() of the last unanswered request
local pumpScheduled = false

function Inspect.IsEnabled()
    return not (ns.db and ns.db.settings.inspect == false)
end

function Inspect.SetEnabled(on)
    ns.db.settings.inspect = on and true or false
    if on then Inspect.Pump() end
end

local function Store()
    local g = ns.GuildData()
    if not (g and g.members) then return nil end
    return g.members
end

-- A unit's GUID, or nil. Retail can return secret GUIDs (other units, or in
-- restricted content); comparing one is an error, so they count as unknown.
local function GUIDOf(unit)
    local ok, guid = pcall(UnitGUID, unit)
    if not ok or type(guid) ~= "string" or ns.IsSecret(guid) then return nil end
    return guid
end

local function GuildEntry(unit)
    local okE, exists = pcall(UnitExists, unit)
    if not (okE and ns.Safe(exists)) then return nil end
    local okP, isPlayer = pcall(UnitIsPlayer, unit)
    if not (okP and ns.Safe(isPlayer)) then return nil end
    local okS, isMe = pcall(UnitIsUnit, unit, "player")
    if not okS or ns.Safe(isMe) ~= false then return nil end
    local guid = GUIDOf(unit)
    if not guid then return nil end
    local e = ns.Roster.byGUID[guid]
    if not e or e.isSelf then return nil end
    return e, guid
end

local function Fresh(guid)
    local members = Store()
    local m = members and members[guid]
    return m and m.inspected and (GetServerTime() - (m.inspected.ts or 0)) < REFRESH_AFTER or false
end

local function InRange(unit)
    if not CheckInteractDistance then return true end
    local ok, near = pcall(CheckInteractDistance, unit, 1)   -- 1 = inspect range
    if not ok or ns.IsSecret(near) then return true end      -- unknown: let the request time out
    return near and true or false
end

local function Eligible(unit)
    local e, guid = GuildEntry(unit)
    if not e or Fresh(guid) then return nil end
    if failed[guid] and GetTime() - failed[guid] < RETRY_FAILED then return nil end
    local okC, connected = pcall(UnitIsConnected, unit)
    if not (okC and ns.Safe(connected)) then return nil end
    local okI, can = pcall(CanInspect, unit, false)
    if not (okI and ns.Safe(can)) then return nil end
    if not InRange(unit) then return nil end
    return guid
end

local function Candidates()
    local units = { "target" }
    if IsInRaid and IsInRaid() then
        for i = 1, 40 do units[#units + 1] = "raid" .. i end
    elseif IsInGroup and IsInGroup() then
        for i = 1, 4 do units[#units + 1] = "party" .. i end
    end
    return units
end

local function Busy()
    if InCombatLockdown() then return true end
    if InspectFrame and InspectFrame:IsShown() then return true end   -- Blizzard's own inspect
    if pending then
        if GetTime() - pending.sentAt < TIMEOUT then return true end
        failed[pending.guid] = GetTime()
        pending = nil
    end
    return false
end

local function SchedulePump(delay)
    if pumpScheduled then return end
    pumpScheduled = true
    C_Timer.After(delay, function()
        pumpScheduled = false
        Inspect.Pump()
    end)
end

-- Inspect the next guild member that needs it, if any.
function Inspect.Pump()
    if not (Inspect.IsEnabled() and IsInGuild() and NotifyInspect) then return end
    if Busy() then
        if pending then SchedulePump(TIMEOUT) end
        return
    end
    local wait = MIN_GAP - (GetTime() - lastSent)
    for _, unit in ipairs(Candidates()) do
        local guid = Eligible(unit)
        if guid then
            if wait > 0 then SchedulePump(wait) return end
            pending = { guid = guid, unit = unit, sentAt = GetTime() }
            lastSent = GetTime()
            local ok = pcall(NotifyInspect, unit)
            if not ok then
                failed[guid] = GetTime()
                pending = nil
            end
            SchedulePump(MIN_GAP)
            return
        end
    end
end

-------------------------------------------------------------------------------
-- Reading the result
-------------------------------------------------------------------------------
-- The spec's name, or nil for Forever's one-per-class placeholder (named
-- after the class) and for unknown IDs.
function Inspect.SpecName(id)
    if type(id) ~= "number" or id <= 0 or not GetSpecializationInfoByID then return nil end
    local ok, _, name, _, _, _, _, className = pcall(GetSpecializationInfoByID, id)
    if not ok or type(name) ~= "string" or ns.IsSecret(name) or name == "" then return nil end
    if name == className then return nil end
    return name
end

-- The game's role for a spec ID: "TANK", "HEALER", "DAMAGER", or nil.
function Inspect.SpecRole(id)
    if type(id) ~= "number" or id <= 0 or not GetSpecializationInfoByID then return nil end
    local ok, _, _, _, _, role = pcall(GetSpecializationInfoByID, id)
    role = ok and ns.Safe(role)
    return type(role) == "string" and role or nil
end

-- Forever has talent trees instead of specs. Points spent per tree, in the
-- talent frame's order: { { name = "Holy", points = 31 }, ... }, or nil.
local function TreePoints(configID)
    local T = C_Traits
    if not (configID and T and T.GetConfigInfo and T.GetGroupDisplayInfoByTreeID and T.GetGroupCurrencyInfo) then
        return nil
    end
    local ok, info = pcall(T.GetConfigInfo, configID)
    local treeID = ok and type(info) == "table" and type(info.treeIDs) == "table" and info.treeIDs[1]
    if not treeID then return nil end
    local okD, displays = pcall(T.GetGroupDisplayInfoByTreeID, treeID)
    if not okD or type(displays) ~= "table" or #displays == 0 then return nil end
    local ids = {}
    for i, d in ipairs(displays) do ids[i] = d.groupID end
    local okG, groups = pcall(T.GetGroupCurrencyInfo, configID, ids)
    if not okG or type(groups) ~= "table" then return nil end
    local spent = {}
    for _, gi in ipairs(groups) do
        local c = type(gi.currencyInfos) == "table" and gi.currencyInfos[1]
        spent[gi.traitNodeGroupID] = c and tonumber(ns.Safe(c.spent)) or 0
    end
    local out = {}
    for _, d in ipairs(displays) do
        local name = ns.Safe(d.displayName)
        out[#out + 1] = { name = type(name) == "string" and name or "?", points = spent[d.groupID] or 0 }
    end
    return out
end

-- The "spec" is the tree with the most points spent (as Blizzard's talent
-- frame headers show), nil on a tie or with no points.
function Inspect.TopTree(trees)
    local best, most, tie = nil, 0, false
    for _, t in ipairs(trees or {}) do
        if t.points > most then
            best, most, tie = t.name, t.points, false
        elseif t.points == most and t.points > 0 then
            tie = true
        end
    end
    if tie or type(best) ~= "string" or best == "" or best == "?" then return nil end
    return best
end

local function TreeSpec(configID)
    return Inspect.TopTree(TreePoints(configID))
end

-- Talent points as text: "31 / 20 / 0", or with names
-- ("Discipline 31 · Holy 20 · Shadow 0"). nil without points.
function Inspect.TalentText(trees, withNames)
    if type(trees) ~= "table" or #trees == 0 then return nil end
    local parts = {}
    for i, t in ipairs(trees) do
        parts[i] = withNames and (t.name .. " " .. t.points) or tostring(t.points)
    end
    return table.concat(parts, withNames and " · " or " / ")
end

-- The player's own points per tree (Forever only: retail has specs), or nil.
function Inspect.SelfTalents()
    local build = GetBuildInfo and select(4, GetBuildInfo())
    if not (type(build) == "number" and build < 20000) then return nil end
    if not (C_ClassTalents and C_ClassTalents.GetActiveConfigID) then return nil end
    local ok, configID = pcall(C_ClassTalents.GetActiveConfigID)
    local trees = ok and TreePoints(ns.Safe(configID))
    if not trees then return nil end
    for _, t in ipairs(trees) do
        if t.points > 0 then return trees end
    end
    return nil
end

-- The player's own spec: (specID, name). specID is 0 for a talent-tree name.
function Inspect.SelfSpec()
    local S = C_SpecializationInfo
    if S and S.GetSpecialization and S.GetSpecializationInfo then
        local okIdx, index = pcall(S.GetSpecialization)
        index = okIdx and ns.Safe(index)
        if type(index) == "number" and index > 0 then
            local okInfo, id = pcall(S.GetSpecializationInfo, index)
            id = okInfo and tonumber(ns.Safe(id))
            local name = Inspect.SpecName(id)
            if name then return id, name end
        end
    end
    if C_ClassTalents and C_ClassTalents.GetActiveConfigID then
        local ok, configID = pcall(C_ClassTalents.GetActiveConfigID)
        local name = ok and TreeSpec(ns.Safe(configID))
        if name then return 0, name end
    end
    return 0, nil
end

-- The player's own item level, as the character sheet shows it.
function Inspect.SelfItemLevel()
    if not GetAverageItemLevel then return nil end
    local ok, _, equipped = pcall(GetAverageItemLevel)
    equipped = ok and tonumber(ns.Safe(equipped))
    if not equipped then return nil end
    local minLevel = C_PaperDollInfo and C_PaperDollInfo.GetMinItemLevel
    if minLevel then
        local okM, m = pcall(minLevel)
        m = okM and tonumber(ns.Safe(m))
        if m and m > equipped then equipped = m end
    end
    equipped = math.floor(equipped)
    return equipped > 0 and equipped or nil
end

local function ReadSpec(unit)
    local f = C_SpecializationInfo and C_SpecializationInfo.GetInspectSpecialization
    if f then
        local ok, id = pcall(f, unit)
        id = ok and ns.Safe(id)
        local name = Inspect.SpecName(id)
        if name then return id, name end
    end
    -- Forever: the inspected player's talent trees, if the client provides them.
    local inspectConfig = Constants and Constants.TraitConsts and Constants.TraitConsts.INSPECT_TRAIT_CONFIG_ID
    local name = inspectConfig and TreeSpec(inspectConfig)
    if name then return 0, name end
    return nil
end

local function ReadItemLevel(unit)
    local f = C_PaperDollInfo and C_PaperDollInfo.GetInspectItemLevel
    if not f then return nil end
    local ok, v = pcall(f, unit)
    v = ok and ns.Safe(v)
    if type(v) ~= "number" or v <= 0 then return nil end
    return math.floor(v + 0.5)
end

-- Item IDs by slot, plus the full links (they carry enchants and the real
-- item level, for the gear window).
local function ReadItems(unit)
    local items, links, any = {}, {}, false
    for slot = 1, 19 do
        local ok, id = pcall(GetInventoryItemID, unit, slot)
        id = ok and ns.Safe(id)
        if type(id) == "number" and id > 0 then
            items[slot] = id
            any = true
            local okL, link = pcall(GetInventoryItemLink, unit, slot)
            link = okL and ns.Safe(link)
            if type(link) == "string" and #link < 400 then links[slot] = link end
        end
    end
    if not any then return nil end
    return items, next(links) and links or nil
end

local function Read(unit, guid)
    local members = Store()
    local e = ns.Roster.byGUID[guid]
    if not (members and e) then return end
    local specID, specName = ReadSpec(unit)
    local ilvl = ReadItemLevel(unit)
    local items, links = ReadItems(unit)
    if not (specName or ilvl or items) then return end
    local m = members[guid] or {}
    m.name = e.name
    m.inspected = { specID = specID, specName = specName, ilvl = ilvl, items = items, links = links,
        ts = GetServerTime() }
    members[guid] = m
    ns.Roster.Reannotate()
end

local function UnitForGUID(guid)
    if pending and pending.guid == guid and GUIDOf(pending.unit) == guid then return pending.unit end
    -- Someone else's inspect (Blizzard's window, another addon): use it too.
    for _, unit in ipairs({ "target", "mouseover", "focus" }) do
        if GUIDOf(unit) == guid then return unit end
    end
    return nil
end

ns.On("INSPECT_READY", function(_, guid)
    if type(guid) ~= "string" or ns.IsSecret(guid) then return end
    local unit = UnitForGUID(guid)
    if unit and ns.Roster.byGUID[guid] then Read(unit, guid) end
    if pending and pending.guid == guid then
        pending = nil
        SchedulePump(MIN_GAP)
    end
end)

ns.On("PLAYER_TARGET_CHANGED", function() Inspect.Pump() end)
ns.On("GROUP_ROSTER_UPDATE", function() SchedulePump(1) end)
ns.On("PLAYER_REGEN_ENABLED", function() SchedulePump(2) end)
-- Group members who were out of range get another chance now and then.
ns.On("PLAYER_LOGIN", function()
    C_Timer.NewTicker(30, function()
        if IsInGroup and IsInGroup() then Inspect.Pump() end
    end)
end)

-------------------------------------------------------------------------------
-- Roster annotation: the newest of shared and inspected data wins per field
-------------------------------------------------------------------------------
local function Newest(a, b, field)
    local va, vb = a and a[field], b and b[field]
    if va == nil then return vb end
    if vb == nil then return va end
    return (a.ts or 0) >= (b.ts or 0) and va or vb
end

function Inspect.Annotate(members)
    local store = Store()
    for _, e in ipairs(members) do
        if e.isSelf then
            e.inspected = nil
            e.specID, e.specName = Inspect.SelfSpec()
            e.ilvl = Inspect.SelfItemLevel()
            e.talents = Inspect.SelfTalents()
        else
            local m = store and store[e.guid]
            e.inspected = m and m.inspected or nil
            e.specName = Newest(e.reported, e.inspected, "specName")
            e.specID = Newest(e.reported, e.inspected, "specID")
            e.ilvl = Newest(e.reported, e.inspected, "ilvl")
            e.talents = e.reported and e.reported.talents or nil   -- shared only (Forever)
        end
        -- Tank / Healer / DPS (Stats.Role): the game's answer for the spec,
        -- else from the class or the spec's name.
        e.role = ns.Stats and ns.Stats.Role(e.classFile, e.specName, Inspect.SpecRole(e.specID)) or nil
    end
end

-- Own spec or gear changed: refresh the player's row (and shared report).
-- Registered on a frame of its own, guarded: not every event exists in both clients.
local selfPending = false
local function SelfChanged()
    if ns.Comms and ns.Comms.SelfChanged then ns.Comms.SelfChanged() end
    if selfPending then return end
    selfPending = true
    C_Timer.After(1, function()
        selfPending = false
        if ns.Roster.members then ns.Roster.Reannotate() end
    end)
end
local selfWatch = CreateFrame("Frame")
for _, event in ipairs({ "PLAYER_EQUIPMENT_CHANGED", "ACTIVE_TALENT_GROUP_CHANGED",
    "PLAYER_SPECIALIZATION_CHANGED", "TRAIT_CONFIG_UPDATED" }) do
    pcall(selfWatch.RegisterEvent, selfWatch, event)
end
selfWatch:SetScript("OnEvent", SelfChanged)
