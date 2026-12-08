-- Offline test for Ranks.lua: officer-note permissions read from rank flags.
--   cd tools && node run-lua.js test-ranks.lua
local flags = {
    [2] = { [11] = true, [12] = true },
    [3] = { [11] = true, [12] = false },
    [4] = { [2] = true, [11] = false },
}
_G.C_GuildInfo = { GuildControlGetRankFlags = function(r)
    if r == 9 then error("not loaded") end
    return flags[r] or {}
end }
local ns = { On = function() end }
assert(loadfile("../GuildGatekeeper/Ranks.lua"))("GuildGatekeeper", ns)
local R = ns.Ranks
local pass = 0
local function check(label, cond)
    if not cond then error("FAIL " .. label, 2) end
    pass = pass + 1
end
check("GM always edits", R.OfficerNoteAccess(1) == "edit")
check("edit flag", R.OfficerNoteAccess(2) == "edit")
check("view flag", R.OfficerNoteAccess(3) == "view")
check("neither", R.OfficerNoteAccess(4) == "none")
check("empty flags: unknown", R.OfficerNoteAccess(5) == nil)
check("error: unknown", R.OfficerNoteAccess(9) == nil)
_G.C_GuildInfo = {}
check("no API: unknown", R.OfficerNoteAccess(2) == nil)
print(("test-ranks: %d checks passed"):format(pass))
