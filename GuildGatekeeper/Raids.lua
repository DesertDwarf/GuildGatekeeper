-- Guild Gatekeeper: raid group planner (B3·13). Planning only: no
-- attendance, loot or reserves.
--
-- A plan is a raid size (10, 20 or 40: 2, 4 or 8 groups of 5) and who sits
-- in which slot: plan.slots[1..size] = member GUID (group g holds slots
-- (g-1)*5+1 .. g*5). Officers build plans on Management > Raids; they are
-- saved by name, per guild, on this computer, and an officer can share one
-- with the other officers, who can then load it. No live co-editing.
--
-- Sharing (Comms.lua): RP1;id;part;parts;piece, whispered to each online
-- officer. The pieces join into "size~name~slot.guid,slot.guid,...", with
-- each GUID minus its "Player-" prefix. Accepted only from officers, and
-- only by officers.
local _, ns = ...

local Raids = {}
ns.Raids = Raids

Raids.SIZES = { 10, 20, 40 }
Raids.PIECE = 200
Raids.NAME_MAX = 40
Raids.MAX_RECEIVED = 10
-- Fewest tanks and healers before the planner warns.
local MIN_TANKS = { [10] = 2, [20] = 2, [40] = 3 }
local MIN_HEALERS = { [10] = 2, [20] = 4, [40] = 8 }

local function ValidSize(size) return size == 10 or size == 20 or size == 40 end

function Raids.New(size)
    return { size = ValidSize(size) and size or 10, slots = {} }
end

function Raids.Copy(plan)
    local out = { size = plan.size, slots = {}, name = plan.name, from = plan.from, ts = plan.ts }
    for i = 1, plan.size do out.slots[i] = plan.slots[i] end
    return out
end

function Raids.SlotOf(plan, guid)
    for i = 1, plan.size do
        if plan.slots[i] == guid then return i end
    end
    return nil
end

-- Puts `guid` in `slot`. A member already in the plan moves there; whoever
-- sat in the slot swaps into the mover's old slot (or leaves the plan, if
-- the mover came from the list).
function Raids.Place(plan, guid, slot)
    if not (guid and slot and slot >= 1 and slot <= plan.size) then return false end
    local from = Raids.SlotOf(plan, guid)
    if from == slot then return false end
    local other = plan.slots[slot]
    plan.slots[slot] = guid
    if from then plan.slots[from] = other end
    return true
end

function Raids.Unplace(plan, guid)
    local slot = Raids.SlotOf(plan, guid)
    if not slot then return false end
    plan.slots[slot] = nil
    return true
end

-- Adds to the first free slot. Returns the slot, or nil when full or already in.
function Raids.Add(plan, guid)
    if Raids.SlotOf(plan, guid) then return nil end
    for i = 1, plan.size do
        if not plan.slots[i] then
            plan.slots[i] = guid
            return i
        end
    end
    return nil
end

function Raids.Count(plan)
    local n = 0
    for i = 1, plan.size do
        if plan.slots[i] then n = n + 1 end
    end
    return n
end

-- Changes the size. Members in groups that go away move to free slots
-- that remain; any that don't fit leave the plan. Returns how many left.
function Raids.Resize(plan, size)
    if not ValidSize(size) or size == plan.size then return 0 end
    local overflow = {}
    for i = size + 1, plan.size do
        if plan.slots[i] then overflow[#overflow + 1] = plan.slots[i] end
        plan.slots[i] = nil
    end
    plan.size = size
    local dropped = 0
    for _, guid in ipairs(overflow) do
        if not Raids.Add(plan, guid) then dropped = dropped + 1 end
    end
    return dropped
end

function Raids.Clear(plan) plan.slots = {} end

-- Role and class counts, and warnings. `byGUID`: roster entries (e.role,
-- e.classFile). Members no longer in the roster count as `gone`.
function Raids.Summary(plan, byGUID)
    local s = { roles = { TANK = 0, HEALER = 0, DAMAGER = 0, unknown = 0 }, classes = {}, filled = 0, gone = 0,
        warnings = {} }
    for i = 1, plan.size do
        local guid = plan.slots[i]
        if guid then
            s.filled = s.filled + 1
            local e = byGUID and byGUID[guid]
            if not e then
                s.gone = s.gone + 1
            else
                local role = s.roles[e.role or ""] and e.role or "unknown"
                s.roles[role] = s.roles[role] + 1
                if e.classFile then s.classes[e.classFile] = (s.classes[e.classFile] or 0) + 1 end
            end
        end
    end
    local tanks, healers = MIN_TANKS[plan.size] or 2, MIN_HEALERS[plan.size] or 2
    if s.roles.TANK < tanks then
        local n = tanks - s.roles.TANK
        s.warnings[#s.warnings + 1] = ("needs %d more tank%s"):format(n, n == 1 and "" or "s")
    end
    if s.roles.HEALER < healers then
        local n = healers - s.roles.HEALER
        s.warnings[#s.warnings + 1] = ("needs %d more healer%s"):format(n, n == 1 and "" or "s")
    end
    if s.gone > 0 then
        s.warnings[#s.warnings + 1] = ("%d no longer in the guild"):format(s.gone)
    end
    return s
end

-------------------------------------------------------------------------------
-- Saved plans: GuildData().raidPlans[name] = { size, slots, ts, from }
-------------------------------------------------------------------------------
local function Store()
    local g = ns.GuildData and ns.GuildData()
    if not g then return nil end
    g.raidPlans = g.raidPlans or {}
    return g.raidPlans
end

function Raids.CleanName(name)
    name = tostring(name or ""):gsub("[~;|%c]", ""):gsub("^%s+", ""):gsub("%s+$", "")
    return ns.Recruit.Cut(name, Raids.NAME_MAX)
end

function Raids.Save(name, plan)
    local store = Store()
    name = Raids.CleanName(name)
    if not store or name == "" then return nil end
    local copy = Raids.Copy(plan)
    copy.name, copy.ts, copy.from = name, GetServerTime(), nil
    store[name] = copy
    return name
end

function Raids.Load(name)
    local store = Store()
    local p = store and store[name]
    if not p then return nil end
    local copy = Raids.Copy(p)
    copy.name = name
    return copy
end

function Raids.Has(name)
    local store = Store()
    return store ~= nil and store[name] ~= nil
end

function Raids.Delete(name)
    local store = Store()
    if not (store and store[name]) then return false end
    store[name] = nil
    return true
end

-- { { name, size, count, from, ts }, ... } by name.
function Raids.List()
    local out = {}
    for name, p in pairs(Store() or {}) do
        out[#out + 1] = { name = name, size = p.size, count = Raids.Count(p), from = p.from, ts = p.ts }
    end
    table.sort(out, function(a, b) return a.name:lower() < b.name:lower() end)
    return out
end

-------------------------------------------------------------------------------
-- Sharing
-------------------------------------------------------------------------------
function Raids.Encode(plan, name)
    local parts = {}
    for i = 1, plan.size do
        local guid = plan.slots[i]
        local short = type(guid) == "string" and guid:match("^Player%-(%d+%-%x+)$")
        if short then parts[#parts + 1] = i .. "." .. short end
    end
    return ("%d~%s~%s"):format(plan.size, Raids.CleanName(name), table.concat(parts, ","))
end

-- -> plan (with .name), or nil if malformed.
function Raids.Decode(text)
    if type(text) ~= "string" or #text > 2000 then return nil end
    local size, name, list = text:match("^(%d+)~([^~]*)~([%d%.%-%x,]*)$")
    size = tonumber(size)
    if not (size and ValidSize(size)) then return nil end
    name = Raids.CleanName(name)
    if name == "" then return nil end
    local plan = Raids.New(size)
    plan.name = name
    local seen = {}
    for pair in list:gmatch("[^,]+") do
        local slot, short = pair:match("^(%d+)%.(%d+%-%x+)$")
        slot = tonumber(slot)
        if not (slot and slot >= 1 and slot <= size and short) or plan.slots[slot] or seen[short] then return nil end
        seen[short] = true
        plan.slots[slot] = "Player-" .. short
    end
    return plan
end

-- The RP1 messages for a plan (each at most 255 bytes).
function Raids.Messages(plan, name, id)
    local text = Raids.Encode(plan, name)
    local pieces = {}
    repeat
        local piece = ns.Recruit.Cut(text, Raids.PIECE)
        if piece == "" then piece = text:sub(1, 1) end   -- never loop on a stray byte
        pieces[#pieces + 1] = piece
        text = text:sub(#piece + 1)
    until text == ""
    local out = {}
    for i, piece in ipairs(pieces) do out[i] = ("RP1;%d;%d;%d;%s"):format(id, i, #pieces, piece) end
    return out
end

local incoming = {}

-- An RP1 piece from `entry` (an officer). Returns the plan once complete.
function Raids.Receive(raw, entry)
    if type(raw) ~= "string" or #raw > 255 then return nil end
    local id, part, count, piece = raw:match("^RP1;(%d+);(%d+);(%d+);(.*)$")
    id, part, count = tonumber(id), tonumber(part), tonumber(count)
    if not (id and part and count and count >= 1 and count <= 10 and part >= 1 and part <= count) then return nil end
    if piece:find("[;|%c]") then return nil end
    local now = GetTime()
    for key, p in pairs(incoming) do
        if now - p.t > 30 then incoming[key] = nil end
    end
    local who = entry.guid or entry.name
    local key = who .. ":" .. id
    local pending = incoming[key]
    if pending and pending.count ~= count then pending = nil end   -- a new share reusing the id replaces it
    if not pending then
        -- At most 3 plans arriving from one officer at a time; the oldest goes.
        local open, oldestKey, oldestT = 0, nil, math.huge
        for k, p in pairs(incoming) do
            if p.who == who then
                open = open + 1
                if p.t < oldestT then oldestKey, oldestT = k, p.t end
            end
        end
        if open >= 3 then incoming[oldestKey] = nil end
        pending = { count = count, pieces = {}, t = now, who = who }
        incoming[key] = pending
    end
    pending.pieces[part] = piece
    for i = 1, count do
        if not pending.pieces[i] then return nil end
    end
    incoming[key] = nil
    return Raids.Decode(table.concat(pending.pieces))
end

-- Keeps a plan an officer shared, as "<name> (from <sender>)". Only the
-- newest MAX_RECEIVED shared plans are kept. Returns the saved name.
function Raids.StoreReceived(plan, sender)
    local store = Store()
    if not store then return nil end
    local short = Raids.CleanName((tostring(sender or "?"):gsub("%-.*$", "")))
    if short == "" then short = "?" end
    -- Cut the plan's name, not the suffix, so " (from X)" always survives;
    -- never overwrite an officer's own plan (one without .from).
    local suffix = (" (from %s)"):format(short)
    local base = ns.Recruit.Cut(Raids.CleanName(plan.name), math.max(1, Raids.NAME_MAX - #suffix - 3))
    local name = base .. suffix
    local n = 2
    while store[name] and not store[name].from do
        name = ("%s %d%s"):format(base, n, suffix)
        n = n + 1
    end
    local copy = Raids.Copy(plan)
    copy.name, copy.ts, copy.from = name, GetServerTime(), short
    store[name] = copy
    local received = {}
    for n, p in pairs(store) do
        if p.from then received[#received + 1] = { name = n, ts = p.ts or 0 } end
    end
    table.sort(received, function(a, b) return a.ts > b.ts end)
    for i = Raids.MAX_RECEIVED + 1, #received do store[received[i].name] = nil end
    return name
end
