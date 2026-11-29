-- Guild Gatekeeper: /gg bug. Gathers what a bug report needs (version, client,
-- language, other addons that matter, recent Guild Gatekeeper errors) into
-- text the player copies into an issue or a CurseForge comment.
local ADDON_NAME, ns = ...

local BugReport = {}
ns.BugReport = BugReport

BugReport.URL = "github.com/DesertDwarf/GuildGatekeeper-issues/issues"

local MAX_ERRORS = 5
local errors = {}   -- this session only: { text, time, count }

-- Record Lua errors that come from Guild Gatekeeper's files. The previous
-- handler always runs too, so Blizzard's popup and error addons (BugTabs,
-- BugSack) still see every error. Error addons that lock the handler simply
-- mean nothing is collected here.
function BugReport.Note(msg)
    if type(msg) ~= "string" or not msg:find(ADDON_NAME, 1, true) then return end
    for _, err in ipairs(errors) do
        if err.text == msg then
            err.count = err.count + 1
            return
        end
    end
    if #errors >= MAX_ERRORS then table.remove(errors, 1) end
    errors[#errors + 1] = { text = msg, time = date and date("%H:%M:%S") or "", count = 1 }
end

if geterrorhandler and seterrorhandler then
    local previous = geterrorhandler()
    pcall(seterrorhandler, function(msg, ...)
        pcall(BugReport.Note, msg)
        if previous then return previous(msg, ...) end
    end)
end

local function Client()
    local version, build, _, toc = "", "", nil, nil
    if GetBuildInfo then version, build, _, toc = GetBuildInfo() end
    toc = tonumber(toc) or 0
    local kind = (toc >= 10000 and toc < 20000) and "Forever" or (toc >= 110000 and "Retail" or "Other")
    return ("%s %s (build %s, interface %d)"):format(kind, version or "?", build or "?", toc)
end

local function Loaded(name)
    local f = (C_AddOns and C_AddOns.IsAddOnLoaded) or IsAddOnLoaded
    return f and f(name) and true or false
end

-- page: the section key that was open, if the window was.
function BugReport.Text(page)
    local lines = {
        "Guild Gatekeeper " .. (ns.version or "?"),
        "Client: " .. Client(),
        "Language: " .. (GetLocale and GetLocale() or "?"),
        "EllesmereUI: " .. (Loaded("EllesmereUI") and "yes" or "no"),
        "In a guild: " .. (IsInGuild and IsInGuild() and "yes" or "no")
            .. ((IsGuildLeader and IsGuildLeader()) and " (Guild Master)" or ""),
        "Page open: " .. (page or "window closed"),
    }
    if #errors == 0 then
        lines[#lines + 1] = "Errors from Guild Gatekeeper this session: none caught"
    else
        lines[#lines + 1] = "Errors from Guild Gatekeeper this session (newest last):"
        for _, err in ipairs(errors) do
            lines[#lines + 1] = ("[%s]%s %s"):format(err.time, err.count > 1 and (" x" .. err.count) or "", err.text)
        end
    end
    lines[#lines + 1] = ""
    lines[#lines + 1] = "What I clicked:"
    lines[#lines + 1] = ""
    lines[#lines + 1] = "What happened (and what I expected):"
    return table.concat(lines, "\n")
end
