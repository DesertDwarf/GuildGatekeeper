-- Offline test for Gear.lua (character-sheet gear window, B2·8).
--   cd tools && node run-lua.js test-gear.lua
local build = 120105
GetBuildInfo = function() return "12.0.5", "1", "", build end
local own = { [1] = 100, [5] = 200 }
local ownLinks = { [1] = "|cffa335ee|Hitem:100:7000::::::|h[Helm]|h|r", [5] = "|Hitem:200::::|h[Chest]|h" }
GetInventoryItemID = function(_, slot) return own[slot] end
GetInventoryItemLink = function(_, slot) return ownLinks[slot] end
GetAverageItemLevel = function() return 230.2, 226.6 end
local levels = { [300] = 60, [301] = 50 }
C_Item = {
    GetDetailedItemLevelInfo = function(link) return link:find("item:100:") and 239 or nil end,
    GetItemInfo = function(id) return "Item", nil, 3, levels[id] end,
}
local ns = { Safe = function(v) return v end }
assert(loadfile("../GuildGatekeeper/Gear.lua"))("GuildGatekeeper", ns)
local G = ns.Gear
local pass = 0
local function check(label, cond)
    if not cond then error("FAIL " .. label, 2) end
    pass = pass + 1
end

check("19 slots, each once", #G.SLOTS == 19)
local seen = {}
for _, s in ipairs(G.SLOTS) do seen[s[1]] = (seen[s[1]] or 0) + 1 end
local all = true
for slot = 1, 19 do all = all and seen[slot] == 1 end
check("every slot 1-19 listed once", all)

check("enchant from link", G.EnchantID("|Hitem:100:7000::::|h") == 7000)
check("no enchant is 0", G.EnchantID("|Hitem:200::::|h") == 0 and G.EnchantID("item:200:0:0") == 0)
check("not a link", G.EnchantID(nil) == nil and G.EnchantID("hello") == nil)

local items = { [1] = 1, [3] = 3, [2] = 2, [16] = 16, [17] = 17 }
local links = { [1] = "item:1:5::", [3] = "item:3:::", [2] = "item:2:::", [16] = "item:16:::", [17] = "item:17:::" }
local m = G.MissingEnchants(items, links, false)
check("missing: enchantable slots without an enchant, in slot order", #m == 2 and m[1] == 3 and m[2] == 16)
check("neck and off hand aren't checked", not G.ENCHANT_SLOTS[2] and not G.ENCHANT_SLOTS[17])
check("no links: unknown, not missing", G.MissingEnchants(items, nil, false) == nil)
check("Forever: never checked", G.MissingEnchants(items, links, true) == nil)
local m2, unknown = G.MissingEnchants({ [1] = 1, [3] = 3 }, { [3] = "item:3:9::" }, false)
check("an item whose link is unknown isn't flagged, but counted as unknown", #m2 == 0 and unknown == 1)
check("tie: inspected wins (it has links)",
    G.Of({ reported = { items = { [1] = 1 }, ts = 5 }, inspected = { items = { [1] = 2 }, ts = 5 } }).source == "Inspected")

-- Gear.Of: newer of shared and inspected; own gear live.
local shared = { items = { [1] = 1 }, ilvl = 200, ts = 100, gearTs = 150 }
local inspected = { items = { [1] = 2 }, links = { [1] = "item:2:::" }, ilvl = 210, ts = 120 }
local g = G.Of({ reported = shared, inspected = inspected })
check("shared gear newer (gearTs) wins", g.source == "Shared" and g.items[1] == 1 and g.links == nil and g.ts == 150)
inspected.ts = 200
g = G.Of({ reported = shared, inspected = inspected })
check("inspected newer wins, with links", g.source == "Inspected" and g.links[1] == "item:2:::" and g.ilvl == 210)
check("only one source", G.Of({ inspected = inspected }).source == "Inspected" and G.Of({ reported = shared }).source == "Shared")
check("no gear", G.Of({ reported = { ilvl = 5 } }) == nil and G.Of(nil) == nil)
g = G.Of({ isSelf = true })
check("own gear live with links and equipped item level", g.source == "Yours" and g.items[5] == 200
    and g.links[1] == ownLinks[1] and g.ilvl == 227)

check("item level from the link", G.ItemLevel(100, ownLinks[1], false) == 239)
check("retail item ID alone: unknown", G.ItemLevel(300, nil, false) == nil)
check("Forever item ID: the item's level", G.ItemLevel(300, nil, true) == 60)

check("average: the reported one", G.Average({ items = {}, ilvl = 61 }, true) == 61)
local avg, est = G.Average({ items = { [1] = 300, [2] = 301, [4] = 300 } }, true)
check("average estimated from slots, shirt left out", avg == 55 and est == true)
check("average unknown", G.Average({ items = { [1] = 300 } }, false) == nil and G.Average(nil) == nil)

check("retail is not Forever", G.IsForever() == false)
build = 16001
check("Forever build", G.IsForever() == true)

print(("test-gear: %d checks passed"):format(pass))
