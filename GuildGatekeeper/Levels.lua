-- Guild Gatekeeper: level history (Aurochs's ideas 12, 13 and 19).
--
-- Every roster scan passes each member's level here (Roster.SaveCache).
-- g.members[guid].levels holds the history:
--   { { ts, level, base = true }, { ts, level }, ... }
-- The first entry is a baseline (the level when GG first recorded this
-- member, which is not a level-up); later entries are level-ups seen by
-- scans. When a scan sees someone reach the game's level cap, the Audit log
-- gets "Name reached level N". History is this computer's own, like the
-- audit log: it covers the time you were online with GG.
local _, ns = ...

local Levels = {}
ns.Levels = Levels

local MAX_ENTRIES = 80

-- The game's level cap: 60 on Forever, the expansion's cap on retail.
-- Forever runs on the retail engine, so its GetMaxPlayerLevel may report the
-- retail cap; vanilla content (interface below 20000) is always 60.
function Levels.Cap()
    local iface = GetBuildInfo and select(4, GetBuildInfo())
    if type(iface) == "number" and iface < 20000 then return 60 end
    local cap = GetMaxPlayerLevel and GetMaxPlayerLevel()
    if type(cap) == "number" and cap > 0 then return cap end
    return MAX_PLAYER_LEVEL or 60
end

-- Records `level` for member record `m` (g.members[guid]). Returns true
-- when this scan saw the member reach the cap.
function Levels.Record(m, level, now, cap)
    if type(level) ~= "number" or level <= 0 then return false end
    local history = m.levels
    if not history then
        m.levels = { { ts = now, level = level, base = true } }
        return false   -- first sighting: we don't know when they got here
    end
    local last = history[#history]
    if level <= last.level then return false end
    history[#history + 1] = { ts = now, level = level }
    while #history > MAX_ENTRIES do table.remove(history, 2) end   -- keep the baseline
    return last.level < cap and level >= cap
end

-- Called by Roster.SaveCache for each member of a fresh scan.
function Levels.Scanned(m, e, now)
    if Levels.Record(m, e.level, now, Levels.Cap()) and ns.Audit then
        ns.Audit.Add("level-cap", { target = e.name, level = e.level })
    end
end

-------------------------------------------------------------------------------
-- Leveling tracker (Levels page, B2·6): who is close to the cap.
-------------------------------------------------------------------------------
Levels.RANGE = 10       -- "close" = within this many levels below the cap
Levels.WEEK = 7 * 86400

-- When the newest level-up seen happened (nil: none seen yet).
function Levels.LastLevelUp(history)
    if type(history) ~= "table" then return nil end
    for i = #history, 1, -1 do
        if not history[i].base then return history[i].ts end
    end
    return nil
end

-- The member's level at time `ts` from the history, or nil before it starts.
function Levels.LevelAt(history, ts)
    if type(history) ~= "table" then return nil end
    local level
    for _, h in ipairs(history) do
        if h.ts <= ts then level = h.level else break end
    end
    return level
end

-- Levels gained in the last 7 days (counted from when tracking started, if
-- later). nil when there's no history yet.
function Levels.Gained(history, level, now)
    if type(history) ~= "table" or not history[1] or type(level) ~= "number" then return nil end
    local before = Levels.LevelAt(history, now - Levels.WEEK) or history[1].level
    return math.max(0, level - before)
end

-- Members within RANGE levels below the cap, highest first:
-- { { e, lastUp, gained }, ... }. store = g.members (history by GUID).
-- opts.mainsOnly leaves out characters linked or declared as alts.
function Levels.Close(members, store, cap, now, opts)
    opts = opts or {}
    store = store or {}
    local out = {}
    for _, e in ipairs(members or {}) do
        local lv = e.level
        if type(lv) == "number" and lv < cap and lv >= cap - Levels.RANGE
            and not (opts.mainsOnly and (e.mainGUID or e.declaredMain)) then
            local m = store[e.guid]
            local history = m and m.levels
            out[#out + 1] = { e = e, lastUp = Levels.LastLevelUp(history), gained = Levels.Gained(history, lv, now) }
        end
    end
    table.sort(out, function(a, b)
        if a.e.level ~= b.e.level then return a.e.level > b.e.level end
        if (a.gained or 0) ~= (b.gained or 0) then return (a.gained or 0) > (b.gained or 0) end
        return (a.e.name or "") < (b.e.name or "")
    end)
    return out
end

-------------------------------------------------------------------------------
-- Level charts (Levels page, Charts tab, B2·7).
-------------------------------------------------------------------------------
local DAY = 86400

local function IsAlt(e) return e.mainGUID ~= nil or e.declaredMain ~= nil end

-- When the history first shows the member at `cap` or higher (not the
-- baseline: then we don't know when). nil if not seen.
function Levels.ReachedCapAt(history, cap)
    if type(history) ~= "table" then return nil end
    for _, h in ipairs(history) do
        if not h.base and h.level >= cap then return h.ts end
    end
    return nil
end

-- { atCap, close, avgMain (nil without mains), reached7, reached30 }
function Levels.Headline(members, store, cap, now)
    store = store or {}
    local out = { atCap = 0, close = 0, reached7 = 0, reached30 = 0 }
    local sum, mains = 0, 0
    for _, e in ipairs(members or {}) do
        local lv = e.level
        if type(lv) == "number" then
            if lv >= cap then out.atCap = out.atCap + 1
            elseif lv >= cap - Levels.RANGE then out.close = out.close + 1 end
            if not IsAlt(e) then
                sum, mains = sum + lv, mains + 1
            end
            local m = store[e.guid]
            local at = Levels.ReachedCapAt(m and m.levels, cap)
            if at and at > now - 7 * DAY then out.reached7 = out.reached7 + 1 end
            if at and at > now - 30 * DAY then out.reached30 = out.reached30 + 1 end
        end
    end
    out.avgMain = mains > 0 and sum / mains or nil
    return out
end

-- Level spread in bands of 10 (1-9, 10-19, ..., the 10 below the cap) and
-- the cap itself: { { label, low, high, count }, ... }, lowest first.
function Levels.Bands(members, cap)
    local bands = {}
    local low = 1
    while low < cap do
        local high = math.min(low == 1 and 9 or low + 9, cap - 1)
        bands[#bands + 1] = { label = low == high and tostring(low) or (low .. "–" .. high), low = low, high = high, count = 0 }
        low = high + 1
    end
    bands[#bands + 1] = { label = tostring(cap), low = cap, high = math.huge, count = 0 }
    for _, e in ipairs(members or {}) do
        local lv = e.level
        if type(lv) == "number" and lv >= 1 then
            for _, b in ipairs(bands) do
                if lv >= b.low and lv <= b.high then b.count = b.count + 1 break end
            end
        end
    end
    return bands
end

-- Members at the cap per day, from the history (current members only),
-- for at most `days` days up to today. Returns { start = ts, points = { n, ... } }
-- (one point per day, oldest first), or nil when there is no history yet.
-- Seconds to add to a server timestamp to get local wall-clock time, so days
-- roll over at the player's midnight rather than at UTC midnight.
function Levels.UTCOffset(now)
    local t = time or os.time
    local d = date or os.date
    local ok, off = pcall(function() return t(d("*t", now)) - t(d("!*t", now)) end)
    return ok and type(off) == "number" and off or 0
end

function Levels.AtCapSeries(members, store, cap, now, days, offset)
    store = store or {}
    days = days or 90
    offset = offset or Levels.UTCOffset(now)
    -- One pass over each member's history: the oldest entry, and the day the
    -- member first stood at the cap. Levels never drop, so from that day on
    -- they count as at the cap.
    local first
    local reachedOn = {}
    for _, e in ipairs(members or {}) do
        local m = store[e.guid]
        local h = m and m.levels
        if type(h) == "table" and h[1] then
            if not first or h[1].ts < first then first = h[1].ts end
            for _, entry in ipairs(h) do
                if type(entry.level) == "number" and entry.level >= cap then
                    local d = math.floor((entry.ts + offset) / DAY)
                    reachedOn[d] = (reachedOn[d] or 0) + 1
                    break
                end
            end
        end
    end
    if not first then return nil end
    local today = math.floor((now + offset) / DAY)
    local startDay = math.max(math.floor((first + offset) / DAY), today - days + 1)
    local running = 0
    for d, n in pairs(reachedOn) do
        if d < startDay then running = running + n end
    end
    local points = {}
    for d = startDay, today do
        running = running + (reachedOn[d] or 0)
        points[#points + 1] = running
    end
    return { start = startDay * DAY - offset, first = first, points = points }
end
