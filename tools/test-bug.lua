-- Offline test for BugReport.lua (/gg bug text and error capture).
--   cd tools && node run-lua.js test-bug.lua
local handler
local shown = {}
_G.geterrorhandler = function() return function(msg) shown[#shown + 1] = msg end end
_G.seterrorhandler = function(fn) handler = fn end
_G.date = function() return "12:00:00" end
_G.GetBuildInfo = function() return "1.60.1", "12345", "", 16001 end
_G.GetLocale = function() return "enUS" end
_G.C_AddOns = { IsAddOnLoaded = function(name) return name == "EllesmereUI" end }
_G.IsInGuild = function() return true end
_G.IsGuildLeader = function() return true end
local ns = { version = "0.4.0-beta.2" }
assert(loadfile("../GuildGatekeeper/BugReport.lua"))("GuildGatekeeper", ns)
local pass = 0
local function check(label, cond)
    if not cond then error("FAIL " .. label, 2) end
    pass = pass + 1
end

local text = ns.BugReport.Text("roster")
check("version", text:find("Guild Gatekeeper 0.4.0-beta.2", 1, true) == 1)
check("client", text:find("Client: Forever 1.60.1 (build 12345, interface 16001)", 1, true) ~= nil)
check("eui and guild", text:find("EllesmereUI: yes", 1, true) and text:find("In a guild: yes (Guild Master)", 1, true))
check("no errors yet", text:find("none caught", 1, true) ~= nil)

handler("Interface/AddOns/GuildGatekeeper/UI.lua:10: boom")
handler("Interface/AddOns/OtherAddon/x.lua:1: not ours")
handler("Interface/AddOns/GuildGatekeeper/UI.lua:10: boom")
check("previous handler still runs", #shown == 3)
text = ns.BugReport.Text(nil)
check("our error listed once with count", text:find("[12:00:00] x2 Interface/AddOns/GuildGatekeeper/UI.lua:10: boom", 1, true) ~= nil)
check("other addons' errors left out", not text:find("OtherAddon", 1, true))
check("window closed", text:find("Page open: window closed", 1, true) ~= nil)

print(("all %d checks passed"):format(pass))
