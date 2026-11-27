-- Offline test for Tooltips.lua (the lines added to guildmates' tooltips).
--   cd tools && node run-lua.js test-tooltips.lua
local ns = { Safe = function(v) return v end, db = { settings = {} } }
assert(loadfile("../GuildGatekeeper/Tooltips.lua"))("GuildGatekeeper", ns)
local T = ns.Tooltips
local pass = 0
local function check(label, cond)
    if not cond then error("FAIL " .. label, 2) end
    pass = pass + 1
end
local byGUID = {
    M = { guid = "M", name = "Desertdwarf", rankName = "Officer", altCount = 2 },
    D = { guid = "D", name = "Declared" },
}
local l = T.Lines(byGUID.M, byGUID)
check("main with alts", #l == 1 and l[1] == "Officer · Main · 2 alts")
l = T.Lines({ rankName = "Member", mainGUID = "M", specName = "Frost", ilvl = 251.6 }, byGUID)
check("linked alt", l[1] == "Member · Alt of Desertdwarf")
check("spec and item level", l[2] == "Frost · item level 252")
l = T.Lines({ rankName = "Member", declaredMain = "D" }, byGUID)
check("declared alt", #l == 1 and l[1] == "Member · Says: alt of Declared")
l = T.Lines({ rankName = "Member", altCount = 1 }, byGUID)
check("one alt", l[1] == "Member · Main · 1 alt")
l = T.Lines({ rankName = "", ilvl = 0 }, byGUID)
check("nothing to add", #l == 0)
check("not in guild", #T.Lines(nil) == 0)
check("on by default", T.IsEnabled())
T.SetEnabled(false)
check("turned off", not T.IsEnabled())
print(("all %d checks passed"):format(pass))
