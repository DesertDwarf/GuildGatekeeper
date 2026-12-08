-- Guild Gatekeeper: core (namespace, events, saved variables, slash commands).
local ADDON_NAME, ns = ...

-- Read from the TOC so the version only lives in one place.
ns.version = (C_AddOns and C_AddOns.GetAddOnMetadata and C_AddOns.GetAddOnMetadata(ADDON_NAME, "Version")) or "dev"
local SCHEMA = 1

-- The addon logo (window badge, minimap button; the TOC's IconTexture too).
ns.LOGO = "Interface\\AddOns\\" .. ADDON_NAME .. "\\Media\\Logo"

-------------------------------------------------------------------------------
-- Secret-value helpers
-- On the 12.x engine some API results become "secret" during chat-messaging
-- lockdown. A secret value can't be compared, concatenated, used as a table
-- key, or saved, so every value from the roster passes through Safe() first.
-------------------------------------------------------------------------------
function ns.IsSecret(v)
    return issecretvalue ~= nil and issecretvalue(v) or false
end

-- Returns v, or nil if it is secret.
function ns.Safe(v)
    if ns.IsSecret(v) then return nil end
    return v
end

function ns.InMessagingLockdown()
    local f = C_ChatInfo and C_ChatInfo.InChatMessagingLockdown
    if not f then return false end
    local ok, restricted = pcall(f)
    return ok and restricted == true
end

function ns.Print(...)
    print("|cff4fc3f7Guild Gatekeeper:|r", ...)
end

-------------------------------------------------------------------------------
-- Events: a tiny dispatcher so each file can subscribe with ns.On(event, fn).
-------------------------------------------------------------------------------
local frame = CreateFrame("Frame")
local handlers = {}

function ns.On(event, fn)
    if not handlers[event] then
        handlers[event] = {}
        frame:RegisterEvent(event)
    end
    table.insert(handlers[event], fn)
end

frame:SetScript("OnEvent", function(_, event, ...)
    local list = handlers[event]
    if not list then return end
    for i = 1, #list do
        list[i](event, ...)
    end
end)

-------------------------------------------------------------------------------
-- Saved variables
-------------------------------------------------------------------------------
local function InitDB()
    GuildGatekeeperDB = GuildGatekeeperDB or {}
    local db = GuildGatekeeperDB
    db.schema = db.schema or SCHEMA
    db.settings = db.settings or {}
    if db.settings.onlineOnly == nil then db.settings.onlineOnly = false end
    db.guilds = db.guilds or {}

    GuildGatekeeperCharDB = GuildGatekeeperCharDB or {}
    local cdb = GuildGatekeeperCharDB
    cdb.schema = cdb.schema or SCHEMA
    cdb.window = cdb.window or {}

    ns.db, ns.cdb = db, cdb
end

-- Per-guild table, keyed by the guild's club ID (stable across guild renames).
function ns.GuildData()
    local clubId = ns.Safe(C_Club.GetGuildClubId())
    if not clubId then return nil end
    local key = tostring(clubId)
    local g = ns.db.guilds[key]
    if not g then
        g = { members = {}, links = {}, audit = {} }
        ns.db.guilds[key] = g
    end
    local name = GetGuildInfo("player")
    if name and not ns.IsSecret(name) then g.name = name end
    return g
end

ns.On("ADDON_LOADED", function(_, name)
    if name == ADDON_NAME then InitDB() end
end)

-------------------------------------------------------------------------------
-- Slash commands
-------------------------------------------------------------------------------
SLASH_GUILDGATEKEEPER1 = "/gg"
SLASH_GUILDGATEKEEPER2 = "/guildgatekeeper"
SlashCmdList.GUILDGATEKEEPER = function(msg)
    msg = strtrim(msg or ""):lower()
    if msg == "ranks" then
        ns.UI.Show("ranks")
    elseif msg == "version" then
        ns.Print("version", ns.version)
    elseif msg == "comms" then
        ns.Comms.PrintStatus()
    elseif msg == "settings" then
        ns.UI.Show("settings")
    elseif msg == "reset" then
        ns.UI.ResetWindow()
    elseif msg == "new" then
        ns.UI.ShowWhatsNew(ns.WhatsNew.Current(ns.version))
    elseif msg == "bug" then
        ns.UI.ShowBugReport()
    elseif msg == "export" then
        ns.UI.Show("roster")
        ns.UI.ExportShown()
    else
        ns.UI.Toggle()
    end
end
