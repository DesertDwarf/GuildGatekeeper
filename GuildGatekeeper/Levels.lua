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
