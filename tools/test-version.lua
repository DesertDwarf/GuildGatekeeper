-- Offline test for Version.lua (newer-version notice).
--   cd tools && node run-lua.js test-version.lua
local printed = {}
local ns = { version = "0.4.0-beta.5", db = { settings = {} }, Print = function(m) printed[#printed + 1] = m end }
assert(loadfile("../GuildGatekeeper/Version.lua"))("GuildGatekeeper", ns)
local V = ns.Version
local pass = 0
local function check(label, cond)
    if not cond then error("FAIL " .. label, 2) end
    pass = pass + 1
end
check("parse release", V.Parse("1.2.3")[4] == 3)
check("parse beta", V.Parse("0.4.0-beta.4")[4] == 2 and V.Parse("0.4.0-beta.4")[5] == 4)
check("dev unreadable", V.Parse("dev") == nil and V.Parse("@project-version@") == nil and V.Parse("1.2") == nil)
check("junk suffix unreadable", V.Parse("1.2.3-hacked") == nil)
check("beta.5 < beta.6", V.Compare("0.4.0-beta.5", "0.4.0-beta.6") == -1)
check("beta.10 > beta.9", V.Compare("0.4.0-beta.10", "0.4.0-beta.9") == 1)
check("alpha < beta", V.Compare("0.4.0-alpha.9", "0.4.0-beta.1") == -1)
check("beta < release", V.Compare("0.4.0-beta.9", "0.4.0") == -1)
check("minor wins", V.Compare("0.5.0-alpha.1", "0.4.9") == 1)
check("equal", V.Compare("0.4.0-beta.5", "0.4.0-beta.5") == 0)
check("unreadable compare", V.Compare("dev", "0.4.0") == nil)

check("older ignored", V.Heard("0.4.0-beta.4", "g1", true) == nil)
check("same ignored", V.Heard("0.4.0-beta.5", "g1", true) == nil)
check("one member is not enough", V.Heard("0.4.0-beta.6", "g1", false) == nil)
check("same member twice is not enough", V.Heard("0.4.0-beta.6", "g1", false) == nil)
check("two members confirm", V.Heard("0.4.0-beta.6", "g2", false) == "0.4.0-beta.6")
check("one fake huge version doesn't win", V.Heard("99.0.0", "g3", false) == "0.4.0-beta.6")
check("officer alone confirms", V.Heard("0.4.0-beta.7", "g4", true) == "0.4.0-beta.7")
check("older confirmed doesn't replace newer", V.Heard("0.4.0-beta.6", "g5", true) == "0.4.0-beta.7")
check("dev self never notices", V.Heard("9.9.9", "g6", true, "dev") == "0.4.0-beta.7")

V._Reset()
V.Report("0.4.0-beta.6", "a", true)
V.Report("0.4.0-beta.7", "b", true)
check("one chat line per session", #printed == 1 and printed[1]:find("0.4.0-beta.6", 1, true))
V._Reset(); printed = {}
V.SetEnabled(false)
V.Report("0.4.0-beta.6", "a", true)
check("setting off: no chat line, still known", #printed == 0 and V.newest == "0.4.0-beta.6")
V.SetEnabled(true)
check("setting back on", V.Enabled() and ns.db.settings.versionNotice == nil)

print(("test-version: %d checks passed"):format(pass))
