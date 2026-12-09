-- Guild Gatekeeper: gear data behind the character-sheet gear window (B2·8).
--
-- Gear comes from three places: the player's own character (live), what a
-- guildmate shares (G1: item IDs only), and inspecting (item IDs plus full
-- item links). Links carry the enchant and the item's real level; IDs alone
-- don't, so per-slot item levels and enchant checks need a link, except on
-- Forever, where an item ID's level is the item's level.
local _, ns = ...

local Gear = {}
ns.Gear = Gear

-- Inventory slots in character-sheet order. The token is both the slot's
-- name for GetInventorySlotInfo and the global holding its display name.
Gear.LEFT = {
    { 1, "HEADSLOT" }, { 2, "NECKSLOT" }, { 3, "SHOULDERSLOT" }, { 15, "BACKSLOT" },
    { 5, "CHESTSLOT" }, { 4, "SHIRTSLOT" }, { 19, "TABARDSLOT" }, { 9, "WRISTSLOT" },
}
Gear.RIGHT = {
    { 10, "HANDSSLOT" }, { 6, "WAISTSLOT" }, { 7, "LEGSSLOT" }, { 8, "FEETSLOT" },
    { 11, "FINGER0SLOT" }, { 12, "FINGER1SLOT" }, { 13, "TRINKET0SLOT" }, { 14, "TRINKET1SLOT" },
}
Gear.BOTTOM = { { 16, "MAINHANDSLOT" }, { 17, "SECONDARYHANDSLOT" }, { 18, "RANGEDSLOT" } }
Gear.SLOTS = {}
for _, list in ipairs({ Gear.LEFT, Gear.RIGHT, Gear.BOTTOM }) do
    for _, s in ipairs(list) do Gear.SLOTS[#Gear.SLOTS + 1] = s end
end

-- Slots that take an enchant on retail (Midnight): head, shoulders, chest,
-- legs, feet, both rings, and the main-hand weapon. The off hand is left out
-- (shields and held items can't be enchanted). Not checked on Forever.
-- Unverified in game: update this list if Blizzard changes it.
Gear.ENCHANT_SLOTS = { [1] = true, [3] = true, [5] = true, [7] = true, [8] = true,
    [11] = true, [12] = true, [16] = true }

function Gear.IsForever()
    local build = GetBuildInfo and select(4, GetBuildInfo())
    return type(build) == "number" and build < 20000
end

-- The enchant ID in an item link ("|Hitem:id:enchant:..."), 0 for none, or
-- nil when the text isn't an item link.
function Gear.EnchantID(link)
    if type(link) ~= "string" then return nil end
    local id, enchant = link:match("item:(%d+):(%-?%d*)")
    if not id then return nil end
    return tonumber(enchant) or 0
end

-- Slots with an item but no enchant, in slot order, and how many
-- enchantable items couldn't be checked (no link). nil when enchants can't
-- be checked at all (no links, or Forever).
function Gear.MissingEnchants(items, links, forever)
    if forever or type(links) ~= "table" then return nil, 0 end
    local missing, unknown = {}, 0
    for _, s in ipairs(Gear.SLOTS) do
        local slot = s[1]
        if Gear.ENCHANT_SLOTS[slot] and items and items[slot] then
            local enchant = Gear.EnchantID(links[slot])
            if enchant == 0 then
                missing[#missing + 1] = slot
            elseif enchant == nil then
                unknown = unknown + 1
            end
        end
    end
    return missing, unknown
end

local function OwnGear()
    local items, links = {}, {}
    for _, s in ipairs(Gear.SLOTS) do
        local ok, id = pcall(GetInventoryItemID, "player", s[1])
        id = ok and ns.Safe(id)
        if type(id) == "number" and id > 0 then
            items[s[1]] = id
            local okL, link = pcall(GetInventoryItemLink, "player", s[1])
            link = okL and ns.Safe(link)
            if type(link) == "string" then links[s[1]] = link end
        end
    end
    if not next(items) then return nil end
    local ilvl
    if GetAverageItemLevel then
        local ok, _, equipped = pcall(GetAverageItemLevel)
        if ok and type(equipped) == "number" and equipped > 0 then ilvl = math.floor(equipped + 0.5) end
    end
    return { items = items, links = links, ilvl = ilvl, source = "Yours" }
end

-- A member's gear: { items = { [slot] = id }, links = { [slot] = link } or
-- nil, ilvl, ts, source = "Shared" | "Inspected" | "Yours" }, or nil.
-- Shared or inspected, whichever is newer (the same rule as the tooltip).
function Gear.Of(e)
    if not e then return nil end
    if e.isSelf then return OwnGear() end
    local r, i = e.reported, e.inspected
    local shared = r and r.items and { items = r.items, ilvl = r.ilvl, ts = r.gearTs or r.ts, source = "Shared" }
    local seen = i and i.items and { items = i.items, links = i.links, ilvl = i.ilvl, ts = i.ts, source = "Inspected" }
    -- On a tie, inspected wins: it has links (enchants, real item levels).
    if shared and seen then return (shared.ts or 0) > (seen.ts or 0) and shared or seen end
    return shared or seen
end

-- An item's level in a slot: from its link (the real level), or from the
-- item ID on Forever. nil when unknown or not loaded yet.
function Gear.ItemLevel(id, link, forever)
    if link then
        local f = (C_Item and C_Item.GetDetailedItemLevelInfo) or GetDetailedItemLevelInfo
        if f then
            local ok, lvl = pcall(f, link)
            if ok and type(lvl) == "number" and lvl > 0 then return lvl end
        end
    end
    if forever and id and C_Item and C_Item.GetItemInfo then
        local ok, _, _, _, lvl = pcall(C_Item.GetItemInfo, id)
        if ok and type(lvl) == "number" and lvl > 0 then return lvl end
    end
    return nil
end

-- The average item level to show: the one the game reported, else the mean
-- of the known slot levels (shirt and tabard don't count), marked estimated.
function Gear.Average(g, forever)
    if not g then return nil end
    if g.ilvl then return g.ilvl, false end
    local sum, n = 0, 0
    for _, s in ipairs(Gear.SLOTS) do
        local slot = s[1]
        if slot ~= 4 and slot ~= 19 and g.items[slot] then
            local lvl = Gear.ItemLevel(g.items[slot], g.links and g.links[slot], forever)
            if lvl then sum, n = sum + lvl, n + 1 end
        end
    end
    if n == 0 then return nil end
    return math.floor(sum / n + 0.5), true
end
