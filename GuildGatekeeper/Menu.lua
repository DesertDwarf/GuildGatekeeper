-- Guild Gatekeeper: dropdowns, right-click menus and Yes/No popups that work
-- with WoW Forever's Gamepad UI (Options > Gamepad > Enable Gamepad UI).
--
-- Why: with that UI on, Blizzard's gamepad code watches its own menus and
-- popups. When one of them opens or closes in a flow that GG's code is part
-- of (GG's menu builder, a pick's handler, StaticPopup_Show from GG), the
-- gamepad code that runs next is tainted, and the game blocks its protected
-- call: "ADDON FORBIDDEN: SetPreferredGamepadInteractTarget()". Seen in the
-- taint log as Menu.lua Close/Show -> FrameControlsManager FrameHidden/Shown
-- -> InputBindingManager -> GamepadMainActionBarFrame:UpdateInteractIcons.
--
-- So while the Gamepad UI is on, GG uses menus and popups of its own (plain
-- frames on UIParent, which the gamepad code doesn't track). Without it,
-- everything below hands out Blizzard's own, exactly as before.
--
-- The menus take the same calls as Blizzard's (SetupMenu with a generator,
-- root:CreateRadio/CreateCheckbox/CreateButton/CreateTitle/CreateDivider,
-- submenus from a button's own Create* calls, element:SetEnabled,
-- GenerateMenu, SetDefaultText, returning MenuResponse.Refresh to keep the
-- menu open), so the pages build them one way.
local _, ns = ...

local Menu = {}
ns.Menu = Menu

-------------------------------------------------------------------------------
-- Is the Gamepad UI on? Read once at load: the client reloads the interface
-- when the style changes. C_InputInterfaceStyle is the answer where it
-- exists; the CVar can stay "1" on a client played with keyboard and mouse.
-------------------------------------------------------------------------------
local function ReadGamepadUI()
    local E = Enum and Enum.InputDeviceInterfaceType
    if not (E and E.Gamepad) then return false end
    local S = C_InputInterfaceStyle
    if S and S.GetCurrentStyle then
        local ok, style = pcall(S.GetCurrentStyle)
        return ok and style == E.Gamepad or false
    end
    local get = (C_CVar and C_CVar.GetCVar) or GetCVar
    return get and tonumber(get("InputDeviceInterfaceStyle")) == E.Gamepad or false
end
local gamepadUI = ReadGamepadUI()
function Menu.GamepadUI() return gamepadUI end
function Menu.SetGamepadUIForTest(on) gamepadUI = on and true or false end

-------------------------------------------------------------------------------
-- Menu descriptions: what a generator builds (no frames).
-------------------------------------------------------------------------------
local REFRESH = {}   -- stands in for MenuResponse.Refresh where it doesn't exist
local function RefreshResponse() return MenuResponse and MenuResponse.Refresh or REFRESH end
Menu.REFRESH = RefreshResponse

local Desc = {}
Desc.__index = Desc

local function NewDesc(kind, text, data)
    return setmetatable({ kind = kind, text = text, data = data, items = {}, enabled = true }, Desc)
end
Menu.NewRoot = function() return NewDesc("root") end

local function Add(self, kind, text, data)
    local d = NewDesc(kind, text, data)
    self.items[#self.items + 1] = d
    return d
end
function Desc:CreateTitle(text) return Add(self, "title", text) end
function Desc:CreateDivider() return Add(self, "divider") end
function Desc:CreateButton(text, onClick, data)
    local d = Add(self, "button", text, data)
    d.onClick = onClick
    return d
end
function Desc:CreateCheckbox(text, isSelected, setSelected, data)
    local d = Add(self, "check", text, data)
    d.isSelected, d.setSelected = isSelected, setSelected
    return d
end
function Desc:CreateRadio(text, isSelected, setSelected, data)
    local d = Add(self, "radio", text, data)
    d.isSelected, d.setSelected = isSelected, setSelected
    return d
end
function Desc:SetEnabled(on) self.enabled = on and true or false end

local function Selected(d)
    if not d.isSelected then return false end
    local ok, on = pcall(d.isSelected, d.data)
    return ok and on and true or false
end
Menu.Selected = Selected

-- The first selected radio, top level first, then submenus (the dropdown's text).
local function FindSelected(desc)
    for _, d in ipairs(desc.items) do
        if d.kind == "radio" and Selected(d) then return d end
    end
    for _, d in ipairs(desc.items) do
        local s = #d.items > 0 and FindSelected(d)
        if s then return s end
    end
    return nil
end
Menu.FindSelected = FindSelected

local function Build(generator, owner)
    local root = NewDesc("root")
    if generator then xpcall(generator, geterrorhandler and geterrorhandler() or print, owner, root) end
    return root
end
Menu.Build = Build

-- Runs a picked element's handler. Returns true when the menu stays open.
local function Run(d)
    local fn = (d.kind == "button") and d.onClick or d.setSelected
    if not fn then return false end
    local ok, response = xpcall(fn, geterrorhandler and geterrorhandler() or print, d.data, { buttonName = "LeftButton" })
    return ok and response ~= nil and response == RefreshResponse()
end
Menu.Run = Run

-------------------------------------------------------------------------------
-- GG's menu frames (only made with the Gamepad UI on).
-------------------------------------------------------------------------------
local ROW_H, DIVIDER_H, PAD = 20, 9, 6
local levels = {}     -- [i] = the frame of menu level i (1 = the menu, 2+ = submenus)
local catcher         -- full-screen click-off area under the menus
local current         -- { owner, dropdown, root }
local menuScale = 1
local Layout          -- defined below (rows call it to open submenus)

function Menu.Close()
    for _, f in ipairs(levels) do f:Hide() end
    if catcher then catcher:Hide() end
    current = nil
end

local function CloseFrom(i)
    for j = i, #levels do levels[j]:Hide() end
end

local function Relayout()
    if not current then return end
    for i, f in ipairs(levels) do
        if f:IsShown() and f.desc then Layout(i, f.desc) end
    end
    if current.dropdown then current.dropdown:UpdateText() end
end

local function RowEnter(row)
    local d = row.desc
    CloseFrom(row.level + 1)
    if d and #d.items > 0 and d.enabled then
        local f = Layout(row.level + 1, d)
        f:ClearAllPoints()
        f:SetPoint("TOPLEFT", row, "TOPRIGHT", 2, PAD)
    end
end

local function RowClick(row)
    local d = row.desc
    if not d or not d.enabled then return end
    if #d.items > 0 then RowEnter(row) return end   -- a submenu: a click opens it too
    local dropdown = current and current.dropdown
    if Run(d) then
        Relayout()
    else
        Menu.Close()
        if dropdown then dropdown:UpdateText() end
    end
end

local function LevelFrame(i)
    if levels[i] then return levels[i] end
    local f = CreateFrame("Frame", nil, UIParent, BackdropTemplateMixin and "BackdropTemplate" or nil)
    f:SetFrameStrata("FULLSCREEN_DIALOG")
    f:SetFrameLevel(20 + i * 10)
    f:SetClampedToScreen(true)
    f:EnableMouse(true)
    if f.SetBackdrop then
        f:SetBackdrop({ bgFile = "Interface\\Buttons\\WHITE8X8", edgeFile = "Interface\\Buttons\\WHITE8X8", edgeSize = 1 })
        f:SetBackdropColor(0.05, 0.05, 0.07, 0.96)
        f:SetBackdropBorderColor(0.4, 0.4, 0.45, 1)
    end
    f.rows = {}
    f:Hide()
    if i == 1 then
        -- Close with the window or button it opened from.
        f:SetScript("OnUpdate", function()
            if current and current.owner and not current.owner:IsVisible() then Menu.Close() end
        end)
    end
    levels[i] = f
    return f
end

local function Row(f, j)
    if f.rows[j] then return f.rows[j] end
    local r = CreateFrame("Button", nil, f)
    r:SetHeight(ROW_H)
    local hl = r:CreateTexture(nil, "HIGHLIGHT")
    hl:SetAllPoints()
    hl:SetColorTexture(1, 1, 1, 0.12)
    r.mark = r:CreateTexture(nil, "ARTWORK")
    r.mark:SetSize(16, 16)
    r.mark:SetPoint("LEFT", 4, 0)
    r.text = r:CreateFontString(nil, "ARTWORK", "GameFontHighlightSmall")
    r.text:SetJustifyH("LEFT")
    r.text:SetWordWrap(false)
    r.arrow = r:CreateTexture(nil, "ARTWORK")
    r.arrow:SetSize(12, 12)
    r.arrow:SetPoint("RIGHT", -4, 0)
    r.arrow:SetTexture("Interface\\ChatFrame\\ChatFrameExpandArrow")
    r.line = r:CreateTexture(nil, "ARTWORK")
    r.line:SetHeight(1)
    r.line:SetPoint("LEFT", 6, 0)
    r.line:SetPoint("RIGHT", -6, 0)
    r.line:SetColorTexture(1, 1, 1, 0.15)
    r:RegisterForClicks("LeftButtonUp")
    r:SetScript("OnClick", RowClick)
    r:SetScript("OnEnter", RowEnter)
    f.rows[j] = r
    return r
end

local function SetMark(r, d)
    if d.kind ~= "check" and d.kind ~= "radio" then r.mark:Hide() return end
    local on = Selected(d)
    if d.kind == "check" then
        r.mark:SetTexture(on and "Interface\\Buttons\\UI-CheckBox-Check" or "Interface\\Buttons\\UI-CheckBox-Up")
        r.mark:SetTexCoord(0, 1, 0, 1)
    else
        r.mark:SetTexture("Interface\\Buttons\\UI-RadioButton")
        if on then r.mark:SetTexCoord(0.25, 0.5, 0, 1) else r.mark:SetTexCoord(0, 0.25, 0, 1) end
    end
    r.mark:SetDesaturated(not d.enabled)
    r.mark:Show()
end

-- Fills menu level i with a description's items and sizes it (not placed).
function Layout(i, desc, minWidth)
    local f = LevelFrame(i)
    f.desc = desc
    f:SetScale(menuScale)
    local marks = false
    for _, d in ipairs(desc.items) do
        if d.kind == "check" or d.kind == "radio" then marks = true end
    end
    local textLeft = marks and 24 or 10
    local y, width = -PAD, (minWidth or f.minWidth or 0)
    f.minWidth = minWidth or f.minWidth
    for j, d in ipairs(desc.items) do
        local r = Row(f, j)
        r.desc, r.level = d, i
        local divider, title = d.kind == "divider", d.kind == "title"
        local h = divider and DIVIDER_H or ROW_H
        r:ClearAllPoints()
        r:SetPoint("TOPLEFT", 0, y)
        r:SetPoint("RIGHT", 0, 0)
        r:SetHeight(h)
        r.line:SetShown(divider)
        r.text:SetShown(not divider)
        r.text:ClearAllPoints()
        r.text:SetPoint("LEFT", title and 10 or textLeft, 0)
        r.text:SetText(d.text or "")
        if title then
            r.text:SetFontObject("GameFontNormalSmall")
        else
            r.text:SetFontObject(d.enabled and "GameFontHighlightSmall" or "GameFontDisableSmall")
        end
        local sub = #d.items > 0
        r.arrow:SetShown(sub)
        r.arrow:SetDesaturated(not d.enabled)
        SetMark(r, d)
        -- Titles and dividers don't highlight or take clicks (the menu frame
        -- under them does, so a click there doesn't close the menu).
        r:EnableMouse(not (divider or title))
        r:SetEnabled(d.enabled and not (divider or title))
        if not divider then
            local tw = r.text.GetUnboundedStringWidth and r.text:GetUnboundedStringWidth() or r.text:GetStringWidth()
            width = math.max(width, (title and 10 or textLeft) + tw + (sub and 26 or 14))
        end
        r:Show()
        y = y - h
    end
    for j = #desc.items + 1, #f.rows do f.rows[j]:Hide() end
    f:SetSize(math.max(width, 90), -y + PAD)
    f:Show()
    return f
end

local function EnsureCatcher()
    if catcher then return end
    catcher = CreateFrame("Button", nil, UIParent)
    catcher:SetAllPoints(UIParent)
    catcher:SetFrameStrata("FULLSCREEN_DIALOG")
    catcher:SetFrameLevel(10)
    catcher:RegisterForClicks("AnyDown")
    catcher:SetScript("OnClick", function() Menu.Close() end)
    catcher:Hide()
end

local function Open(root, owner, dropdown)
    Menu.Close()
    if #root.items == 0 then return end
    EnsureCatcher()
    local parentScale = UIParent:GetEffectiveScale()
    menuScale = (owner and owner:GetEffectiveScale() or parentScale) / parentScale
    current = { owner = owner, dropdown = dropdown, root = root }
    catcher:Show()
    local f
    if dropdown then
        f = Layout(1, root, dropdown:GetWidth())
        f:ClearAllPoints()
        f:SetPoint("TOPLEFT", dropdown, "BOTTOMLEFT", 0, -2)
    else
        f = Layout(1, root, 0)
        f.minWidth = nil
        local x, y = GetCursorPosition()
        local s = f:GetEffectiveScale()
        f:ClearAllPoints()
        f:SetPoint("TOPLEFT", UIParent, "BOTTOMLEFT", x / s + 2, y / s - 2)
    end
end

-------------------------------------------------------------------------------
-- Public: right-click menus
-------------------------------------------------------------------------------
function Menu.Context(owner, generator)
    if not gamepadUI then return MenuUtil.CreateContextMenu(owner, generator) end
    Open(Build(generator, owner), owner, nil)
end

-------------------------------------------------------------------------------
-- Public: dropdowns. Without the Gamepad UI: Blizzard's DropdownButton.
-------------------------------------------------------------------------------
local DD = {}

function DD:UpdateText()
    local sel = self.root and FindSelected(self.root)
    self:SetText(sel and sel.text or self.defaultText or "")
end
function DD:GenerateMenu()
    self.root = Build(self.generator, self)
    self:UpdateText()
    if current and current.dropdown == self then
        CloseFrom(2)
        Layout(1, self.root, self:GetWidth())
    end
end
function DD:SetupMenu(generator)
    self.generator = generator
    self:GenerateMenu()
end
function DD:SetDefaultText(text)
    self.defaultText = text
    self:UpdateText()
end

function Menu.Dropdown(parent, width)
    if not gamepadUI then
        local dd = CreateFrame("DropdownButton", nil, parent, "WowStyle1DropdownTemplate")
        if width then dd:SetWidth(width) end
        return dd
    end
    local b = CreateFrame("Button", nil, parent, "UIPanelButtonTemplate")
    b:SetSize(width or 150, 24)
    b.ggPadDropdown = true   -- UI.lua skins it as a button, not as Blizzard's dropdown
    for k, fn in pairs(DD) do b[k] = fn end
    local fs = b:GetFontString()
    if fs then
        fs:ClearAllPoints()
        fs:SetPoint("LEFT", 10, 0)
        fs:SetPoint("RIGHT", -22, 0)
        fs:SetJustifyH("LEFT")
        fs:SetWordWrap(false)
    end
    local arrow = b:CreateTexture(nil, "OVERLAY")
    arrow:SetSize(14, 14)
    arrow:SetPoint("RIGHT", -6, 0)
    arrow:SetTexture("Interface\\ChatFrame\\ChatFrameExpandArrow")
    arrow:SetRotation(-math.pi / 2)   -- points down
    b:SetScript("OnClick", function(self)
        if current and current.dropdown == self then Menu.Close() return end
        self:GenerateMenu()
        Open(self.root, self, self)
    end)
    b:HookScript("OnHide", function(self)
        if current and current.dropdown == self then Menu.Close() end
    end)
    return b
end

-------------------------------------------------------------------------------
-- Public: Yes/No popups. Takes a StaticPopupDialogs entry by name, like
-- StaticPopup_Show(which, textArg1, textArg2, data); with the Gamepad UI on,
-- shows it in GG's own dialog (text, button1/button2, OnAccept, OnCancel,
-- OnHide, showAlert).
-------------------------------------------------------------------------------
function Menu.PopupText(spec, a1, a2)
    local text = spec.text or ""
    if text:find("%%") then
        local ok, s = pcall(string.format, text, a1 ~= nil and tostring(a1) or "", a2 ~= nil and tostring(a2) or "")
        if ok then text = s end
    end
    return text
end

local popup

local function PopupFrame()
    if popup then return popup end
    local d = CreateFrame("Frame", "GuildGatekeeperPadPopup", UIParent, BackdropTemplateMixin and "BackdropTemplate" or nil)
    d:SetFrameStrata("FULLSCREEN_DIALOG")
    d:SetFrameLevel(5)
    d:SetToplevel(true)
    d:SetClampedToScreen(true)
    d:EnableMouse(true)
    d:SetWidth(380)
    d:SetPoint("TOP", UIParent, "TOP", 0, -135)
    if d.SetBackdrop then
        d:SetBackdrop({ bgFile = "Interface\\Buttons\\WHITE8X8", edgeFile = "Interface\\Buttons\\WHITE8X8", edgeSize = 1 })
        d:SetBackdropColor(0.05, 0.05, 0.07, 0.97)
        d:SetBackdropBorderColor(0.5, 0.5, 0.55, 1)
    end
    d.alert = d:CreateTexture(nil, "ARTWORK")
    d.alert:SetSize(36, 36)
    d.alert:SetPoint("TOPLEFT", 14, -14)
    d.alert:SetTexture("Interface\\DialogFrame\\UI-Dialog-Icon-AlertNew")
    d.text = d:CreateFontString(nil, "ARTWORK", "GameFontHighlight")
    d.text:SetJustifyH("CENTER")
    d.text:SetWordWrap(true)
    d.button1 = CreateFrame("Button", nil, d, "UIPanelButtonTemplate")
    d.button2 = CreateFrame("Button", nil, d, "UIPanelButtonTemplate")
    d.button1:SetSize(128, 22)
    d.button2:SetSize(128, 22)
    d.button1:SetPoint("BOTTOMRIGHT", d, "BOTTOM", -6, 14)
    d.button2:SetPoint("BOTTOMLEFT", d, "BOTTOM", 6, 14)
    local handler = geterrorhandler and geterrorhandler() or print
    d.button1:SetScript("OnClick", function()
        local spec, data = d.spec, d.data
        if spec and spec.OnAccept then xpcall(spec.OnAccept, handler, d, data) end
        if d.spec == spec then d:Hide() end
    end)
    d.button2:SetScript("OnClick", function()
        local spec, data = d.spec, d.data
        if spec and spec.OnCancel then xpcall(spec.OnCancel, handler, d, data, "clicked") end
        if d.spec == spec then d:Hide() end
    end)
    d:SetScript("OnHide", function()
        local spec, data = d.spec, d.data
        d.spec, d.data = nil, nil
        if spec and spec.OnHide then xpcall(spec.OnHide, handler, d, data) end
    end)
    d:Hide()
    popup = d
    return d
end

function Menu.Popup(which, a1, a2, data)
    if not gamepadUI then return StaticPopup_Show(which, a1, a2, data) end
    local spec = StaticPopupDialogs and StaticPopupDialogs[which]
    if not spec then return end
    local d = PopupFrame()
    if d:IsShown() then d:Hide() end   -- one at a time; the old one's OnHide runs
    d.spec, d.data = spec, data
    local alert = spec.showAlert and true or false
    d.alert:SetShown(alert)
    d.text:ClearAllPoints()
    d.text:SetPoint("TOPLEFT", alert and 58 or 18, -18)
    d.text:SetPoint("TOPRIGHT", -18, -18)
    d.text:SetText(Menu.PopupText(spec, a1, a2))
    d.button1:SetText(spec.button1 or OKAY or "OK")
    d.button2:SetShown(spec.button2 ~= nil)
    d.button2:SetText(spec.button2 or "")
    d.button1:ClearAllPoints()
    if spec.button2 then
        d.button1:SetPoint("BOTTOMRIGHT", d, "BOTTOM", -6, 14)
    else
        d.button1:SetPoint("BOTTOM", d, "BOTTOM", 0, 14)
    end
    d:SetHeight(math.max(d.text:GetStringHeight() + 18 + 50, alert and 100 or 80))
    d:Show()
    return d
end
