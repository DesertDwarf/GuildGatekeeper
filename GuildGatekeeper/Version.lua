-- Guild Gatekeeper: "a newer version is out" (Ric's request, B2·18).
--
-- Addons can't reach the internet, but GG hears every guildmate's version in
-- their hello (S1/H1, Comms.lua). When one is newer than ours, the player gets
-- one chat line per session and a note in Settings.
--
-- Spoof guard: anyone can send any version string. A newer version counts
-- only when an officer reports it, or two different guildmates report the
-- same one. Only the version number is ever shown, never text from a message.
local _, ns = ...

local Version = {}
ns.Version = Version

local PRE_RANK = { alpha = 1, beta = 2 }   -- a release (no suffix) ranks above both

-- "0.4.0-beta.4" -> { 0, 4, 0, 2, 4 }; "1.2.3" -> { 1, 2, 3, 3, 0 }.
-- Returns nil for anything else ("dev", "@project-version@", junk).
function Version.Parse(s)
    if type(s) ~= "string" then return nil end
    local major, minor, patch, rest = s:match("^(%d+)%.(%d+)%.(%d+)(.*)$")
    if not major then return nil end
    local v = { tonumber(major), tonumber(minor), tonumber(patch), 3, 0 }
    if rest ~= "" then
        local kind, n = rest:match("^%-(%a+)%.?(%d*)$")
        if not (kind and PRE_RANK[kind:lower()]) then return nil end
        v[4] = PRE_RANK[kind:lower()]
        v[5] = tonumber(n) or 0
    end
    return v
end

-- -1 if a < b, 0 if equal, 1 if a > b; nil if either can't be read.
function Version.Compare(a, b)
    local va, vb = Version.Parse(a), Version.Parse(b)
    if not (va and vb) then return nil end
    for i = 1, 5 do
        if va[i] ~= vb[i] then return va[i] < vb[i] and -1 or 1 end
    end
    return 0
end

-- This session's reports of versions newer than ours: version -> { [guid] = true }.
local heard = {}
Version.newest = nil      -- the newest confirmed newer version, if any
local noticed = false

function Version.Enabled()
    return not (ns.db and ns.db.settings.versionNotice == false)
end

function Version.SetEnabled(on)
    if on then ns.db.settings.versionNotice = nil else ns.db.settings.versionNotice = false end
end

-- A guildmate (guid) reports `version`; `trusted` = they are an officer.
-- Returns the newest confirmed newer version, or nil.
function Version.Heard(version, guid, trusted, mine)
    mine = mine or ns.version
    if not guid or Version.Compare(version, mine) ~= 1 then return Version.newest end
    heard[version] = heard[version] or {}
    heard[version][guid] = true
    local reporters = 0
    for _ in pairs(heard[version]) do reporters = reporters + 1 end
    if trusted or reporters >= 2 then
        if not Version.newest or Version.Compare(version, Version.newest) == 1 then
            Version.newest = version
        end
    end
    return Version.newest
end

-- Called by Comms for every hello that carries a version.
function Version.Report(version, guid, trusted)
    local before = Version.newest
    local newest = Version.Heard(version, guid, trusted)
    if newest and newest ~= before then
        if Version.Enabled() and not noticed then
            noticed = true
            ns.Print(("a newer Guild Gatekeeper is out (%s; you have %s). Update it with the CurseForge app "
                .. "or from CurseForge."):format(newest, ns.version))
        end
        if ns.UI and ns.UI.RefreshSettings then ns.UI.RefreshSettings() end
    end
end

-- For tests.
function Version._Reset()
    heard, noticed, Version.newest = {}, false, nil
end
