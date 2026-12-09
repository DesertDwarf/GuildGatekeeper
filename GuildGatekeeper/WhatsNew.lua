-- Guild Gatekeeper: "What's new" on the first run of a new version (B2·19).
--
-- ns.CHANGELOG (Changelog.lua, generated from CHANGELOG.md) lists every
-- released version, newest first. ns.db.lastVersion remembers the newest
-- version this account has run. When the running version is newer, the
-- window shows every version since then. A first install shows nothing
-- (Getting started covers that); the same version or a downgrade shows
-- nothing either.
local _, ns = ...

local WhatsNew = {}
ns.WhatsNew = WhatsNew

-- Players who used GG before this feature have no lastVersion; they see
-- everything after this version (so 0.4.0-beta.4 onward).
WhatsNew.BEFORE_FEATURE = "0.4.0-beta.3"

-- Changelog entries newer than `last` and no newer than `current`, newest first.
function WhatsNew.EntriesSince(last, current, changelog)
    local out = {}
    for _, e in ipairs(changelog or ns.CHANGELOG or {}) do
        local newer = last == nil or ns.Version.Compare(e.version, last) == 1
        local upTo = ns.Version.Compare(e.version, current)
        if newer and upTo ~= nil and upTo <= 0 then out[#out + 1] = e end
    end
    return out
end

-- Decides what to show at login and records the version. Returns the
-- entries to show (or nil) and the version the player had before, when known.
function WhatsNew.Check(db, current, changelog)
    if type(db) ~= "table" or not ns.Version.Parse(current) then return nil end   -- "dev": never
    local last = db.lastVersion
    local from = last
    if last == nil then
        if not db.guideSeen then
            db.lastVersion = current          -- first install
            return nil
        end
        last = WhatsNew.BEFORE_FEATURE        -- used GG before this window existed
    end
    if ns.Version.Compare(current, last) ~= 1 then
        -- Same version or a downgrade: keep the newest one seen.
        if ns.Version.Parse(last) == nil then db.lastVersion = current end
        return nil
    end
    db.lastVersion = current
    local entries = WhatsNew.EntriesSince(last, current, changelog)
    if #entries == 0 then return nil end
    return entries, from
end

-- The entries for the running version alone (/gg new, Settings).
function WhatsNew.Current(current, changelog)
    for _, e in ipairs(changelog or ns.CHANGELOG or {}) do
        if e.version == current then return { e } end
    end
    -- Not released yet (a dev build): the newest entry, if any.
    local first = (changelog or ns.CHANGELOG or {})[1]
    return first and { first } or {}
end

-- Text for the window: a gold header per version, a bullet per line.
-- Most changelog bullets start with the feature they're about ("Promotions:
-- ..."). Returns that lead-in and the rest, or nil when there isn't a short one.
function WhatsNew.Lead(line)
    local lead, rest = line:match("^([^:]+):%s+(.+)$")
    if lead and #lead <= 40 and not lead:find("[.,;]") then return lead, rest end
end

function WhatsNew.Text(entries)
    local parts = {}
    for i, e in ipairs(entries) do
        if i > 1 then parts[#parts + 1] = "" end
        local date = e.date ~= "" and ("  |cff8a8a8a" .. e.date .. "|r") or ""
        parts[#parts + 1] = "|cffffd100" .. e.version .. "|r" .. date
        for _, line in ipairs(e.lines) do parts[#parts + 1] = "• " .. line end
    end
    return table.concat(parts, "\n")
end

-- At login, after things settle and out of combat.
local pending, pendingFrom
local function ShowPending()
    if not pending then return end
    if InCombatLockdown() then return end   -- PLAYER_REGEN_ENABLED tries again
    local entries = pending
    pending = nil
    if ns.UI and ns.UI.ShowWhatsNew then ns.UI.ShowWhatsNew(entries, pendingFrom) end
end

ns.On("PLAYER_LOGIN", function()
    pending, pendingFrom = WhatsNew.Check(ns.db, ns.version)
    if pending then C_Timer.After(5, ShowPending) end
end)
ns.On("PLAYER_REGEN_ENABLED", function()
    if pending then C_Timer.After(1, ShowPending) end
end)
