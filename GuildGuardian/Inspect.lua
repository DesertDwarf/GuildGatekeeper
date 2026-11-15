-- Guild Guardian: opportunistic inspect (spec F9).
--
-- Fills in spec, item level, and equipped item IDs for guildmates who don't
-- run GG (or don't share), by inspecting guild members the player targets or
-- groups with. Out of combat only, one request at a time, never while
-- Blizzard's Inspect window is open, and each member at most once per
-- REFRESH_AFTER. Results go to GuildGuardianDB.guilds[clubId].members[guid].inspected.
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

local function GuildEntry(unit)
    local okE, exists = pcall(UnitExists, unit)
    if not (okE and ns.Safe(exists)) then return nil end
    local okP, isPlayer = pcall(UnitIsPlayer, unit)
    if not (okP and ns.Safe(isPlayer)) then return nil end
    local okS, isMe = pcall(UnitIsUnit, unit, "player")
    if not okS or ns.Safe(isMe) ~= false then return nil end
    local guid = UnitGUID(unit)
    if not guid or ns.IsSecret(guid) then return nil end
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
local function ReadSpec(unit)
    local f = C_SpecializationInfo and C_SpecializationInfo.GetInspectSpecialization
    if not (f and GetSpecializationInfoByID) then return nil end
    local ok, id = pcall(f, unit)
    id = ok and ns.Safe(id)
    if type(id) ~= "number" or id <= 0 then return nil end
    local okInfo, _, name, _, _, _, _, className = pcall(GetSpecializationInfoByID, id)
    if not okInfo or type(name) ~= "string" or ns.IsSecret(name) or name == "" then return nil end
    if name == className then return nil end   -- Forever's one-per-class placeholder
    return id, name
end

local function ReadItemLevel(unit)
    local f = C_PaperDollInfo and C_PaperDollInfo.GetInspectItemLevel
    if not f then return nil end
    local ok, v = pcall(f, unit)
    v = ok and ns.Safe(v)
    if type(v) ~= "number" or v <= 0 then return nil end
    return math.floor(v + 0.5)
end

local function ReadItems(unit)
    local items, any = {}, false
    for slot = 1, 19 do
        local ok, id = pcall(GetInventoryItemID, unit, slot)
        id = ok and ns.Safe(id)
        if type(id) == "number" and id > 0 then
            items[slot] = id
            any = true
        end
    end
    return any and items or nil
end

local function Read(unit, guid)
    local members = Store()
    local e = ns.Roster.byGUID[guid]
    if not (members and e) then return end
    local specID, specName = ReadSpec(unit)
    local ilvl = ReadItemLevel(unit)
    local items = ReadItems(unit)
    if not (specName or ilvl or items) then return end
    local m = members[guid] or {}
    m.name = e.name
    m.inspected = { specID = specID, specName = specName, ilvl = ilvl, items = items, ts = GetServerTime() }
    members[guid] = m
    ns.Roster.Reannotate()
end

local function UnitForGUID(guid)
    if pending and pending.guid == guid and UnitGUID(pending.unit) == guid then return pending.unit end
    -- Someone else's inspect (Blizzard's window, another addon): use it too.
    for _, unit in ipairs({ "target", "mouseover", "focus" }) do
        if UnitGUID(unit) == guid then return unit end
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
        local m = store and store[e.guid]
        e.inspected = not e.isSelf and m and m.inspected or nil
        e.specName = Newest(e.reported, e.inspected, "specName")
        e.ilvl = Newest(e.reported, e.inspected, "ilvl")
    end
end
