-- Offline test for ChatMains.lua (main names in guild chat).
--   cd tools && node run-lua.js test-chat.lua
local filters = {}
_G.ChatFrame_AddMessageEventFilter = function(event, fn) filters[event] = fn end
local M = { guid = "M", name = "Desertdwarf Beast-Realm" }
local A = { guid = "A", name = "Alty", mainGUID = "M" }
local D = { guid = "D", name = "Dexter", declaredMain = "M" }
local S = { guid = "S", name = "Solo" }
local byName = { Alty = A, Dexter = D, Solo = S }
local secret = {}
local ns = {
    db = { settings = {} },
    IsSecret = function(v) return v == secret end,
    Roster = { byGUID = { M = M, A = A, D = D, S = S } },
    Comms = { EntryForSender = function(sender) return byName[sender] end },
}
assert(loadfile("../GuildGatekeeper/ChatMains.lua"))("GuildGatekeeper", ns)
local pass = 0
local function check(label, cond)
    if not cond then error("FAIL " .. label, 2) end
    pass = pass + 1
end
local f = filters.CHAT_MSG_GUILD
check("guild and officer filters", f and filters.CHAT_MSG_OFFICER)

local _, msg, sender, extra = f(nil, "CHAT_MSG_GUILD", "hi", "Alty", "x")
check("linked alt gets main (realm dropped)", msg == "|cffa0a0a0(Desertdwarf Beast)|r hi" and sender == "Alty" and extra == "x")
_, msg = f(nil, "CHAT_MSG_GUILD", "yo", "Dexter")
check("declared alt", msg == "|cffa0a0a0(Desertdwarf Beast)|r yo")
check("main unchanged", select(2, f(nil, "CHAT_MSG_GUILD", "hey", "Solo")) == nil)
check("unknown sender unchanged", select(2, f(nil, "CHAT_MSG_GUILD", "hey", "Nobody")) == nil)
check("secret text unchanged", select(2, f(nil, "CHAT_MSG_GUILD", secret, "Alty")) == nil)
ns.db.settings.chatMains = false
check("setting off", select(2, f(nil, "CHAT_MSG_GUILD", "hi", "Alty")) == nil)

print(("all %d checks passed"):format(pass))
