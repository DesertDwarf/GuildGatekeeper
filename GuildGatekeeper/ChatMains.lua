-- Guild Gatekeeper: main names in guild and officer chat. A message from an
-- alt starts with its main's name, e.g. "[Alty]: (Desertdwarf Beast) hi".
-- Uses the alt links (officers' links), else what the character declared.
-- Setting: Settings > "Show mains' names in guild chat".
local _, ns = ...

local ChatMains = {}
ns.ChatMains = ChatMains

local COLOR = "|cffa0a0a0"

function ChatMains.IsEnabled() return not (ns.db and ns.db.settings.chatMains == false) end
function ChatMains.SetEnabled(on) ns.db.settings.chatMains = on and true or false end

local function Short(name) return name and (name:match("^([^%-]+)") or name) or nil end

-- "(Main Name)" for an alt's roster entry, or nil.
function ChatMains.Prefix(e, byGUID)
    if not e then return nil end
    local name
    if e.mainGUID then
        local m = byGUID and byGUID[e.mainGUID]
        name = (m and m.name) or e.mainName
    elseif e.declaredMain then
        local m = byGUID and byGUID[e.declaredMain]
        name = m and m.name
    end
    if not name or name == e.name then return nil end
    return COLOR .. "(" .. Short(name) .. ")|r"
end

local function Filter(_, _, msg, sender, ...)
    if not ChatMains.IsEnabled() then return false end
    -- During Blizzard's chat lockdown (retail encounters), text can be secret.
    if ns.IsSecret(msg) or ns.IsSecret(sender) or type(msg) ~= "string" or type(sender) ~= "string" then
        return false
    end
    local e = ns.Comms.EntryForSender(sender)
    local prefix = ChatMains.Prefix(e, ns.Roster.byGUID)
    if not prefix then return false end
    return false, prefix .. " " .. msg, sender, ...
end

local add = (ChatFrameUtil and ChatFrameUtil.AddMessageEventFilter) or ChatFrame_AddMessageEventFilter
if add then
    add("CHAT_MSG_GUILD", Filter)
    add("CHAT_MSG_OFFICER", Filter)
end
