-- Offline test for Export.lua (roster export text).
--   cd tools && node run-lua.js test-export.lua
local ns = {}
assert(loadfile("../GuildGatekeeper/Export.lua"))("GuildGatekeeper", ns)
local X = ns.Export
local pass = 0
local function check(label, cond)
    if not cond then error("FAIL " .. label, 2) end
    pass = pass + 1
end

check("color codes removed", X.Plain("|cff40ff40online|r") == "online")
check("textures removed", X.Plain("|TInterface\\Icons\\X:14|t Tank") == "Tank")
check("line breaks flattened", X.Plain("a\nb") == "a b")

local rows = {
    { name = "Desertdwarf Beast", level = 15, note = "Discord: DesertDwarf" },
    { name = "Cool Arrôw", level = 9, note = 'Says "hi", often' },
}
local cols = { { key = "name", label = "Name" }, { key = "level", label = "Lvl" }, { key = "note", label = "Public note" } }
local function cell(key, e) return e[key] end

local csv, n = X.Build(rows, cols, cell, "csv")
check("csv row count", n == 2)
check("csv header", csv:match("^[^\n]+") == "Name,Lvl,Public note")
check("csv quoting", csv:find('Cool Arrôw,9,"Says ""hi"", often"', 1, true) ~= nil)

local tbl = X.Build(rows, cols, cell, "table")
local lines = {}
for l in (tbl .. "\n"):gmatch("(.-)\n") do lines[#lines + 1] = l end
check("code block", lines[1] == "```" and lines[#lines] == "```")
check("header padded", lines[2] == "Name               Lvl  Public note")
check("utf-8 width", lines[5]:find("Cool Arrôw         9", 1, true) == 1)

local long = { { name = string.rep("x", 40), level = 1, note = "" } }
local cut = X.Build(long, cols, cell, "table")
check("long cell cut", cut:find(string.rep("x", 29) .. "…", 1, true) ~= nil and not cut:find(string.rep("x", 30), 1, true))

print(("all %d checks passed"):format(pass))
