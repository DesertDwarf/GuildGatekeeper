-- Offline test for WhatsNew.lua (which versions the "What's new" window shows).
--   cd tools && node run-lua.js test-whatsnew.lua
local ns = { On = function() end, version = "0.4.0-beta.6" }
assert(loadfile("../GuildGatekeeper/Version.lua"))("GuildGatekeeper", ns)
assert(loadfile("../GuildGatekeeper/WhatsNew.lua"))("GuildGatekeeper", ns)
local W = ns.WhatsNew
local pass = 0
local function check(label, cond)
    if not cond then error("FAIL " .. label, 2) end
    pass = pass + 1
end
local log = {
    { version = "0.4.0-beta.6", date = "2026-12-20", lines = { "six" } },
    { version = "0.4.0-beta.5", date = "2026-12-10", lines = { "five" } },
    { version = "0.4.0-beta.4", date = "2026-12-04", lines = { "four" } },
    { version = "0.4.0-beta.3", date = "2026-11-30", lines = { "three" } },
}
local db = {}
check("first install: nothing", W.Check(db, "0.4.0-beta.6", log) == nil and db.lastVersion == "0.4.0-beta.6")
check("same version: nothing", W.Check(db, "0.4.0-beta.6", log) == nil)
db = { lastVersion = "0.4.0-beta.4" }
local e = W.Check(db, "0.4.0-beta.6", log)
check("upgrade: versions since, newest first", e and #e == 2 and e[1].version == "0.4.0-beta.6"
    and e[2].version == "0.4.0-beta.5" and db.lastVersion == "0.4.0-beta.6")
check("then nothing", W.Check(db, "0.4.0-beta.6", log) == nil)
check("downgrade: nothing, newest kept", W.Check(db, "0.4.0-beta.5", log) == nil and db.lastVersion == "0.4.0-beta.6")
db = { guideSeen = true }
e = W.Check(db, "0.4.0-beta.6", log)
check("used GG before the feature: since beta.4", e and #e == 3 and e[3].version == "0.4.0-beta.4")
db = { lastVersion = "0.4.0-beta.4" }
e = W.Check(db, "0.4.0-beta.5", log)
check("never shows versions newer than the one running", e and #e == 1 and e[1].version == "0.4.0-beta.5")
db = {}
check("dev build: nothing, nothing recorded", W.Check(db, "dev", log) == nil and db.lastVersion == nil)
db = { lastVersion = "0.4.0-beta.6" }
check("upgrade with no changelog entry: nothing", W.Check(db, "0.4.0-beta.7", log) == nil and db.lastVersion == "0.4.0-beta.7")
check("current version entry", W.Current("0.4.0-beta.5", log)[1].version == "0.4.0-beta.5")
check("unreleased build shows the newest", W.Current("0.4.0-beta.9", log)[1].version == "0.4.0-beta.6")
local text = W.Text({ log[1], log[2] })
check("text: header and bullets", text:find("0.4.0-beta.6", 1, true) and text:find("• six", 1, true)
    and text:find("• five", 1, true))
local lead, rest = W.Lead("Promotions: the Guild Master sets guidelines")
check("lead-in split", lead == "Promotions" and rest == "the Guild Master sets guidelines")
check("no lead-in without a colon", W.Lead("Promotions list dims offline members, like the roster.") == nil)
check("no lead-in when the colon is deep in a sentence",
    W.Lead("Days in the guild come from joins, or else from the day it saw them: shown as 21+") == nil)
db = { lastVersion = "0.4.0-beta.4" }
local _, from = W.Check(db, "0.4.0-beta.6", log)
check("reports the version updated from", from == "0.4.0-beta.4")
db = { guideSeen = true }
local e2, from2 = W.Check(db, "0.4.0-beta.6", log)
check("no 'from' for players from before the window existed", e2 and from2 == nil)
check("generated changelog loads", loadfile("../GuildGatekeeper/Changelog.lua") ~= nil)
print(("test-whatsnew: %d checks passed"):format(pass))
