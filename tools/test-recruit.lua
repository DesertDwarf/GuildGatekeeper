-- Offline test for Recruit.lua (recruiting message, B2·10).
--   cd tools && node run-lua.js test-recruit.lua
local now = 1000
local isGM, canLink = true, true
local sent = {}
GetServerTime = function() return now end
IsInGuild = function() return true end
IsGuildLeader = function() return isGM end
local channels = { 1, "General - Elwynn Forest", false, 2, "Trade - City", false, 5, "ggtest", false, 6, "Off", true }
GetChannelList = function() return table.unpack(channels) end
SendChatMessage = function(text, kind, _, id) sent[#sent + 1] = { text = text, kind = kind, id = id } end

local g = { members = {} }
local ns = { GuildData = function() return g end, Alts = { CanLink = function() return canLink end } }
assert(loadfile("../GuildGatekeeper/Recruit.lua"))("GuildGatekeeper", ns)
local R = ns.Recruit
local changes = 0
R.onChange = function() changes = changes + 1 end
local pass = 0
local function check(label, cond)
    if not cond then error("FAIL " .. label, 2) end
    pass = pass + 1
end

-- Cleaning: one line, no escape codes, at most 255 bytes on a whole letter.
check("one line, trimmed", R.Clean("  Join us!\nRaids Fri\t ") == "Join us! Raids Fri")
check("no escape codes", R.Clean("|cffff0000Red|r text") == "cffff0000Redr text")
check("cut to 255", #R.Clean(("a"):rep(300)) == 255)
local cyr = R.Clean("a" .. ("Ж"):rep(200))   -- 401 bytes; 255 would end mid-letter
check("cut on a whole letter", #cyr == 255 and cyr:sub(-2) == "Ж")

-- Editing: the GM always; officers only when allowed.
check("GM can edit", R.CanEdit())
check("GM saves", R.SetText("Recruiting all classes; raids Fri/Sat", "Gemma") and changes == 1)
local r = R.Get()
check("stored", r.text == "Recruiting all classes; raids Fri/Sat" and r.ts == now and r.by == "Gemma" and not r.allowOfficers)
isGM = false
check("officer can't edit by default", not R.CanEdit() and not R.SetText("x", "Olive") and changes == 1)
isGM = true
check("GM allows officers", R.SetAllowOfficers(true, "Gemma") and R.Get().allowOfficers and R.Get().ts == now + 1)
check("text kept when the switch changes", R.Get().text == "Recruiting all classes; raids Fri/Sat")
isGM = false
check("officer can edit when allowed", R.CanEdit() and R.SetText("Officer text", "Olive") and R.Get().by == "Olive")
canLink = false
check("member can't edit", not R.CanEdit())
check("officer can't flip the switch", not R.SetAllowOfficers(false, "Olive"))
isGM, canLink = true, true

-- Messages: one or two pieces; the text may contain ";".
R.SetText("Short; sweet", "Gemma")
local msgs = R.Messages()
check("one piece", #msgs == 1 and msgs[1] == ("RC1;%d;1;1;1;Short; sweet"):format(R.Get().ts))
R.SetText(("b"):rep(250), "Gemma")
msgs = R.Messages()
check("two pieces under 255 bytes", #msgs == 2 and #msgs[1] <= 255 and #msgs[2] <= 255
    and msgs[1]:find(";1;2;", 1, true) and msgs[2]:find(";2;2;", 1, true))

-- Receiving.
local GM = { guid = "G", name = "Gemma", rankOrder = 1 }
local OFF = { guid = "O", name = "Olive", rankOrder = 2 }
local MEM = { guid = "M", name = "Manny", rankOrder = 5 }
g.recruit = nil
check("member's message ignored", not R.Receive("RC1;2000;1;1;1;Hi", MEM, false) and R.Get() == nil)
check("officer can't start it", not R.Receive("RC1;2000;0;1;1;Hi", OFF, true) and R.Get() == nil)
check("GM's message stored", R.Receive("RC1;2000;0;1;1;Hello; all", GM, true)
    and R.Get().text == "Hello; all" and R.Get().by == "Gemma" and not R.Get().allowOfficers)
check("older ignored", not R.Receive("RC1;1999;1;1;1;Old", GM, true) and R.Get().text == "Hello; all")
check("officer ignored while not allowed", not R.Receive("RC1;2100;0;1;1;Mine", OFF, true))
check("GM turns the switch on", R.Receive("RC1;2200;1;1;1;Hello; all", GM, true) and R.Get().allowOfficers)
check("officer accepted while allowed, switch untouched",
    R.Receive("RC1;2300;0;1;1;Officer text", OFF, true) and R.Get().text == "Officer text" and R.Get().allowOfficers)
check("officer can't turn the switch off", R.Get().allowOfficers == true)
check("GM turns the switch off", R.Receive("RC1;2400;0;1;1;Back", GM, true) and not R.Get().allowOfficers)
check("piece one alone: waits", not R.Receive("RC1;2500;0;1;2;" .. ("c"):rep(200), GM, true) and R.Get().text == "Back")
check("both pieces: joined", R.Receive("RC1;2500;0;2;2;dd", GM, true) and R.Get().text == ("c"):rep(200) .. "dd")
check("pieces in either order", not R.Receive("RC1;2600;0;2;2;yy", GM, true) and R.Receive("RC1;2600;0;1;2;xx", GM, true)
    and R.Get().text == "xxyy")
check("escape codes rejected", not R.Receive("RC1;2700;0;1;1;|Hitem:1|h[x]|h", GM, true))
check("far-future timestamp rejected", not R.Receive("RC1;999999999;0;1;1;Forever", GM, true))
local multi = ("Ж"):rep(120)   -- 240 bytes: two pieces, the cut between whole letters
g.recruit = { text = multi, ts = 2650, by = "Gemma" }
local parts = R.Messages()
g.recruit = { text = "x", ts = 2650, by = "Gemma" }
check("multibyte text in two pieces, cut on a letter", #parts == 2 and R.Receive(parts[2]:gsub(";2650;", ";2660;"), GM, true) == false
    and R.Receive((parts[1]:gsub(";2650;", ";2660;")), GM, true) and R.Get().text == multi)
check("malformed rejected", not R.Receive("RC1;x;0;1;1;a", GM, true) and not R.Receive("RC1;2800;0;3;2;a", GM, true)
    and not R.Receive("RC1;2800;0;1;3;a", GM, true) and not R.Receive("RC1;2800;5;1;1;a", GM, true))

-- Posting.
check("channel base names", R.BaseName("General - Elwynn Forest") == "General" and R.BaseName("ggtest") == "ggtest")
local list = R.Channels()
check("joined channels, disabled left out", #list == 3 and list[2].id == 2 and list[2].base == "Trade")
check("find by base name", R.FindChannel("General").id == 1 and R.FindChannel("Off") == nil)
g.recruit = { text = "Join us", ts = 1, by = "Gemma" }
check("not posted yet", R.SincePosted("Trade") == nil)
C_ChatInfo = { SendChatMessage = function(text, kind, _, id) sent[#sent + 1] = { text = text, kind = kind, id = id, new = true } end }
local ok = R.Post("Trade")
check("posted to the channel by number, via C_ChatInfo", ok and sent[1].text == "Join us" and sent[1].kind == "CHANNEL"
    and sent[1].id == 2 and sent[1].new)
now = now + 120
check("since posted", R.SincePosted("Trade") == 120)
local ok2, why = R.Post("Guild Recruitment")
check("not in that channel", not ok2 and why:find("not in", 1, true) and #sent == 1)
g.recruit.text = ""
check("nothing to post", not R.Post("Trade") and #sent == 1)

print(("test-recruit: %d checks passed"):format(pass))
