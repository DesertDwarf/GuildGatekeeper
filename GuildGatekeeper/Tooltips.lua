-- Guild Gatekeeper: guildmate tooltips. Hovering a guildmate's character adds
-- their rank and main/alt status, plus spec and item level when known
-- (shared or inspected). Setting: Settings > "Show Guild Gatekeeper info in
-- guildmates' tooltips".
local _, ns = ...

local Tooltips = {}
ns.Tooltips = Tooltips

local COLOR = { 0.45, 0.78, 1 }   -- one tint for GG's lines, so they read as GG's

function Tooltips.IsEnabled() return not (ns.db and ns.db.settings.tooltips == false) end
function Tooltips.SetEnabled(on) ns.db.settings.tooltips = on and true or false end

local function NameOf(guid, byGUID, fallback)
    local m = guid and byGUID[guid]
    return m and m.name or fallback or "?"
end

-- The lines GG adds for one roster entry (nothing for players not in the roster).
function Tooltips.Lines(e, byGUID)
    if not e then return {} end
    byGUID = byGUID or {}
    local first = {}
    if e.rankName and e.rankName ~= "" then first[#first + 1] = e.rankName end
    if e.mainGUID then
        first[#first + 1] = "Alt of " .. NameOf(e.mainGUID, byGUID, e.mainName)
    elseif e.declaredMain then
        first[#first + 1] = "Says: alt of " .. NameOf(e.declaredMain, byGUID)
    elseif (e.altCount or 0) > 0 then
        first[#first + 1] = e.altCount == 1 and "Main · 1 alt" or ("Main · " .. e.altCount .. " alts")
    end
    local lines = {}
    if #first > 0 then lines[#lines + 1] = table.concat(first, " · ") end
    local second = {}
    if e.specName then second[#second + 1] = e.specName end
    if type(e.ilvl) == "number" and e.ilvl > 0 then
        second[#second + 1] = ("item level %d"):format(math.floor(e.ilvl + 0.5))
    end
    if #second > 0 then lines[#lines + 1] = table.concat(second, " · ") end
    return lines
end

local function AddLines(tooltip, guid)
    if not Tooltips.IsEnabled() or not ns.Roster or not ns.Roster.byGUID then return end
    guid = ns.Safe(guid)
    if type(guid) ~= "string" then return end
    local e = ns.Roster.byGUID[guid]
    if not e then return end
    local lines = Tooltips.Lines(e, ns.Roster.byGUID)
    if #lines == 0 then return end
    for _, text in ipairs(lines) do tooltip:AddLine(text, COLOR[1], COLOR[2], COLOR[3]) end
    if tooltip:IsShown() then tooltip:Show() end   -- resize to fit the new lines
end

-- Retail and modern clients: the tooltip data carries the unit's GUID.
-- Older clients: OnTooltipSetUnit and the unit token.
if TooltipDataProcessor and TooltipDataProcessor.AddTooltipPostCall and Enum and Enum.TooltipDataType then
    TooltipDataProcessor.AddTooltipPostCall(Enum.TooltipDataType.Unit, function(tooltip, data)
        if tooltip ~= GameTooltip then return end
        pcall(AddLines, tooltip, data and data.guid)
    end)
elseif GameTooltip and GameTooltip.HasScript and GameTooltip:HasScript("OnTooltipSetUnit") then
    GameTooltip:HookScript("OnTooltipSetUnit", function(tooltip)
        local ok, _, unit = pcall(tooltip.GetUnit, tooltip)
        unit = ok and ns.Safe(unit)
        if not unit then return end
        local okG, guid = pcall(UnitGUID, unit)
        if okG then pcall(AddLines, tooltip, guid) end
    end)
end
