-- Guild Gatekeeper: minimap button and retail's addon compartment entry.
--
-- The button is a standard round minimap button (the same art and layout as
-- most addons'), draggable around the minimap edge. EllesmereUI's minimap
-- collects named buttons parented to Minimap into its own button row, so the
-- button needs no special handling there.
local _, ns = ...

local Minimap_ = {}
ns.Minimap = Minimap_

local DEFAULT_ANGLE = 200   -- degrees, counterclockwise from the right (lower left)
local button

local function Settings()
    ns.db.settings.minimap = ns.db.settings.minimap or {}
    return ns.db.settings.minimap
end

function Minimap_.IsShown()
    return not (ns.db and ns.db.settings.minimap and ns.db.settings.minimap.hide)
end

-------------------------------------------------------------------------------
-- Actions shared by the button and the compartment
-------------------------------------------------------------------------------
local SECTIONS = {
    { key = "roster",   label = "Roster" },
    { key = "charts",   label = "Charts" },
    { key = "levels",   label = "Levels" },
    { key = "professions", label = "Professions" },
    { key = "management", label = "Management" },
    { key = "ranks",    label = "Ranks" },
    { key = "audit",    label = "Audit log" },
    { key = "bank",     label = "Bank" },
    { key = "settings", label = "Settings" },
    { key = "guide",    label = "Getting started" },
}

local function OpenMenu(owner)
    MenuUtil.CreateContextMenu(owner, function(_, root)
        root:CreateTitle("Guild Gatekeeper")
        for _, s in ipairs(SECTIONS) do
            if not (s.key == "guide" and ns.db.settings.hideGuide) then   -- hidden from Settings
                root:CreateButton(s.label, function() ns.UI.Show(s.key) end)
            end
        end
        root:CreateDivider()
        root:CreateButton("Hide minimap button", function() Minimap_.SetShown(false) end)
    end)
end

local function OnClick(owner, mouseButton)
    if mouseButton == "RightButton" then
        OpenMenu(owner)
    else
        ns.UI.Toggle()
    end
end

local function ShowTooltip(owner, anchor)
    GameTooltip:SetOwner(owner, anchor or "ANCHOR_LEFT")
    GameTooltip:SetText("Guild Gatekeeper", 1, 1, 1)
    GameTooltip:AddLine("Left-click: open or close", nil, nil, nil, true)
    GameTooltip:AddLine("Right-click: go to a section", nil, nil, nil, true)
    if owner == button then GameTooltip:AddLine("Drag: move around the minimap", nil, nil, nil, true) end
    GameTooltip:Show()
end

-------------------------------------------------------------------------------
-- Minimap button
-------------------------------------------------------------------------------
local function Place()
    if not button then return end
    local angle = math.rad(Settings().angle or DEFAULT_ANGLE)
    local x, y = math.cos(angle), math.sin(angle)
    local half = (Minimap:GetWidth() or 140) / 2
    local radius = half + 5
    local shape = GetMinimapShape and GetMinimapShape() or "ROUND"
    if shape == "SQUARE" then
        -- Follow the square's edge instead of the circle.
        local diag = math.sqrt(2 * radius * radius) - 10
        x = math.max(-radius, math.min(x * diag, radius))
        y = math.max(-radius, math.min(y * diag, radius))
    else
        x, y = x * radius, y * radius
    end
    button:ClearAllPoints()
    button:SetPoint("CENTER", Minimap, "CENTER", x, y)
end

local function DragUpdate()
    local mx, my = Minimap:GetCenter()
    local scale = Minimap:GetEffectiveScale()
    local cx, cy = GetCursorPosition()
    cx, cy = cx / scale, cy / scale
    Settings().angle = math.deg(math.atan2(cy - my, cx - mx)) % 360
    Place()
end

local function Create()
    if button then return end
    button = CreateFrame("Button", "GuildGatekeeperMinimapButton", Minimap)
    button:SetSize(31, 31)
    button:SetFrameStrata("MEDIUM")
    button:SetFrameLevel(8)
    button:RegisterForClicks("LeftButtonUp", "RightButtonUp")
    button:RegisterForDrag("LeftButton")
    button:SetHighlightTexture("Interface\\Minimap\\UI-Minimap-ZoomButton-Highlight")

    local background = button:CreateTexture(nil, "BACKGROUND")
    background:SetTexture("Interface\\Minimap\\UI-Minimap-Background")
    background:SetSize(20, 20)
    background:SetPoint("TOPLEFT", 7, -5)

    local icon = button:CreateTexture(nil, "ARTWORK")
    icon:SetTexture(ns.LOGO)
    icon:SetSize(20, 20)
    -- centered on the round background; pressing nudges it like Blizzard's buttons
    local function Press(down) icon:SetPoint("CENTER", button, "TOPLEFT", down and 18 or 17, down and -16 or -15) end
    Press(false)
    button.icon = icon

    local border = button:CreateTexture(nil, "OVERLAY")
    border:SetTexture("Interface\\Minimap\\MiniMap-TrackingBorder")
    border:SetSize(53, 53)
    border:SetPoint("TOPLEFT")

    button:SetScript("OnClick", function(self, mouseButton)
        GameTooltip:Hide()
        OnClick(self, mouseButton)
    end)
    button:SetScript("OnMouseDown", function() Press(true) end)
    button:SetScript("OnMouseUp", function() Press(false) end)
    button:SetScript("OnEnter", function(self) ShowTooltip(self) end)
    button:SetScript("OnLeave", GameTooltip_Hide)
    button:SetScript("OnDragStart", function(self)
        GameTooltip:Hide()
        self:SetScript("OnUpdate", DragUpdate)
    end)
    -- EllesmereUI ignores (and undoes) Hide() while its button panel is open,
    -- which is where "Hide minimap button" gets clicked. When the panel closes
    -- (this button is hidden along with it), hide it again for real.
    button:SetScript("OnHide", function(self)
        if not Minimap_.IsShown() then
            C_Timer.After(0, function()
                if not Minimap_.IsShown() and self:IsShown() then self:Hide() end
            end)
        end
    end)
    button:SetScript("OnDragStop", function(self)
        self:SetScript("OnUpdate", nil)
        Press(false)
    end)
    Place()
end

-- Show()/Hide(), never SetShown(): button collectors such as EllesmereUI's
-- minimap watch those two methods to know which buttons the addon wants shown.
local function Apply()
    if not button then return end
    if Minimap_.IsShown() then button:Show() else button:Hide() end
end

function Minimap_.SetShown(on)
    Settings().hide = not on or nil
    if on then Create() end
    Apply()
    if not on then
        ns.Print("minimap button hidden. Show it again under Settings.")
    end
    if ns.UI.RefreshSettings then ns.UI.RefreshSettings() end
end

ns.On("PLAYER_LOGIN", function()
    if not Minimap then return end
    Create()
    Apply()
end)

-------------------------------------------------------------------------------
-- Addon compartment (retail's addons menu by the minimap; TOC fields)
-------------------------------------------------------------------------------
-- Blizzard calls these as (addonName, mouseButton) and (addonName, menuButton).
function GuildGatekeeper_OnAddonCompartmentClick(_, mouseButton)
    OnClick(AddonCompartmentFrame or UIParent, mouseButton)
end

function GuildGatekeeper_OnAddonCompartmentEnter(_, menuButton)
    ShowTooltip(menuButton or UIParent, "ANCHOR_LEFT")
end

function GuildGatekeeper_OnAddonCompartmentLeave()
    GameTooltip:Hide()
end
