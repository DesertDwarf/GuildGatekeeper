-- Guild Gatekeeper: main window (sidebar navigation + section pages).
-- Built once at PLAYER_LOGIN so the secure buttons are never created in combat.
local _, ns = ...

local UI = {}
ns.UI = UI

local NAV_WIDTH = 150        -- left sidebar
local WIDTH, HEIGHT = NAV_WIDTH + 1040, 540         -- default size
local MIN_WIDTH, MIN_HEIGHT = NAV_WIDTH + 1020, 540  -- toolbar fits at 1020; the detail panel needs 540 px of height
local COMPACT_WIDTH = 640   -- just the rank list (rows end at 616 px with Up/Down/Delete), used while docked to Blizzard's rank panel
local ROW_HEIGHT = 18
local DETAIL_WIDTH = 300

-- Roster columns. Name is always shown and never scrolls; the others scroll
-- sideways when they don't fit. `sort` is a key of Roster.SORT_VALUES;
-- `numeric` columns sort high-to-low on the first click.
local COLUMNS = {
    { key = "name",        label = "Name",         width = 160, sort = "name", always = true },
    { key = "level",       label = "Lvl",          width = 36,  sort = "level", default = true, numeric = true },
    { key = "rankName",    label = "Rank",         width = 100, sort = "rank", default = true },
    { key = "zone",        label = "Zone",         width = 130, sort = "zone", default = true },
    { key = "lastOnline",  label = "Last seen",    width = 70,  sort = "lastSeen", default = true },
    { key = "professions", label = "Professions",  width = 210, sort = "professions", default = true },
    { key = "spec",        label = "Spec",         width = 100, sort = "spec", source = "shared or inspected" },
    { key = "talents",     label = "Talents",      width = 70,  sort = "talents", source = "points per tree, shared", forever = true },
    { key = "role",        label = "Role",         width = 60,  sort = "role", source = "from class and spec" },
    { key = "ilvl",        label = "iLvl",         width = 40,  sort = "ilvl", numeric = true, source = "shared or inspected" },
    { key = "gg",          label = "GG",           width = 90,  sort = "gg", source = "Guild Gatekeeper version they run" },
    { key = "note",        label = "Public note",  width = 170, sort = "note" },
    { key = "officerNote", label = "Officer note", width = 170, sort = "officerNote", officer = true },
}

local frame, pages = nil, {}
local nav = { buttons = {} } -- sidebar widgets
local roster = {}      -- roster page widgets
local detail = {}      -- detail panel widgets
local ranksUI = {}     -- ranks page widgets
local selectedGUID
local filters = { text = "", onlineOnly = false, mainsOnly = false }
local skin             -- EllesmereUI skin facade, if present
local buildError       -- set if building the window failed (see PLAYER_LOGIN)
local ReportBuildError -- defined near the bottom; declared here so UI.Show/Toggle see it

-------------------------------------------------------------------------------
-- Small helpers
-------------------------------------------------------------------------------
local function ClassColored(text, classFile)
    if not classFile then return text end
    local color = C_ClassColor and C_ClassColor.GetClassColor(classFile)
    if color then return color:WrapTextInColorCode(text) end
    return text
end

-- Widgets are remembered so they can be skinned whenever EUI's callback fires
-- (it may run before or after Build). The secure buttons are never passed here.
local skinQueue = {}
local skinAfterCombat = {}

-- `secure` marks the protected Promote/Demote buttons. EUI's S.Button only
-- restyles once (fades textures, adds a fill, hover layer, and border; no
-- scripts or hooks), but that setup must not run during combat lockdown, so
-- for secure buttons it is deferred to PLAYER_REGEN_ENABLED when needed.
local function ApplySkin(item)
    local fn = skin and skin[item[1]]
    if not fn then return end
    if item[3] and InCombatLockdown() then
        skinAfterCombat[#skinAfterCombat + 1] = item
        return
    end
    -- A theme's skinner may not recognize every widget; never let that
    -- break Guild Gatekeeper's own window.
    local ok, err = pcall(fn, item[2])
    if not ok and ns.debug then ns.Print("theme skipped a widget: " .. tostring(err)) end
    if ok and item[4] then pcall(item[4], item[2]) end   -- per-widget touch-up after skinning
end

local function Skin(kind, widget, secure, after)
    if not widget then return end
    -- With the Gamepad UI on, dropdowns are GG's own buttons (Menu.lua).
    if kind == "Dropdown" and widget.ggPadDropdown then kind = "Button" end
    local item = { kind, widget, secure, after }
    skinQueue[#skinQueue + 1] = item
    ApplySkin(item)
end

ns.On("PLAYER_REGEN_ENABLED", function()
    if #skinAfterCombat == 0 then return end
    local pending = skinAfterCombat
    skinAfterCombat = {}
    for _, item in ipairs(pending) do ApplySkin(item) end
end)

local function ApplySkinQueue()
    for _, item in ipairs(skinQueue) do ApplySkin(item) end
end

local function Label(parent, template, text)
    local fs = parent:CreateFontString(nil, "ARTWORK", template or "GameFontHighlightSmall")
    fs:SetJustifyH("LEFT")
    fs:SetWordWrap(false)
    if text then fs:SetText(text) end
    return fs
end

local function Button(parent, text, width, onClick)
    local b = CreateFrame("Button", nil, parent, "UIPanelButtonTemplate")
    b:SetSize(width, 22)
    b:SetText(text)
    b:SetScript("OnClick", onClick)
    Skin("Button", b)
    return b
end

-------------------------------------------------------------------------------
-- Window position
-------------------------------------------------------------------------------
-- Window size (scale), account-wide. Text and everything else scale together.
UI.SCALES = { 80, 90, 100, 110, 125, 150 }
function UI.GetScale()
    return ns.db and ns.db.settings.scale or 100
end
function UI.SetScale(pct)
    if InCombatLockdown() then
        ns.Print("the window size can't change during combat.")
        return
    end
    ns.db.settings.scale = pct ~= 100 and pct or nil
    UI.RestorePosition()
    UI.RefreshSettings()
end

function UI.RestorePosition()
    if not frame or InCombatLockdown() then return end
    frame:SetScale(UI.GetScale() / 100)
    local w = ns.cdb and ns.cdb.window or {}
    frame:SetSize(math.max(w.w or WIDTH, MIN_WIDTH), math.max(w.h or HEIGHT, MIN_HEIGHT))
    frame:ClearAllPoints()
    if w.point then
        frame:SetPoint(w.point, UIParent, w.relPoint or w.point, w.x or 0, w.y or 0)
    else
        frame:SetPoint("CENTER")
    end
    UI.docked = false
    -- Keep a "beside" details panel on screen at the restored position/size.
    if UI.LayoutDetail then UI.LayoutDetail() end
end

-- Compact mode: while docked to Blizzard's rank panel, show only the rank list.
-- Resizing a window that holds secure buttons is blocked in combat, so any
-- change requested during combat is applied on PLAYER_REGEN_ENABLED.
local exitCompactAfterCombat = false

function UI.EnterCompact()
    if not frame or InCombatLockdown() then return end
    UI.compact = true
    UI.Show("ranks")
    frame:SetWidth(COMPACT_WIDTH)
    if UI.grip then UI.grip:Hide() end
    -- The logo badge would cover the page's first line (no sidebar under it
    -- here) and crowd Blizzard's panel beside it.
    if UI.badge then UI.badge:Hide() end
    nav.frame:Hide()
    nav.divider:Hide()
    UI.AnchorPage(pages.ranks, true)
    if UI.LayoutDetail then UI.LayoutDetail() end   -- no "beside" panel (or its clamp room) while docked
end

function UI.ExitCompact()
    if not frame or not UI.compact then return end
    if InCombatLockdown() then
        exitCompactAfterCombat = true
        return
    end
    UI.compact = false
    if UI.grip then UI.grip:Show() end
    if UI.badge then UI.badge:Show() end
    nav.frame:Show()
    nav.divider:SetShown(skin ~= nil)
    UI.AnchorPage(pages.ranks, false)
    -- Restore first: RestorePosition re-lays out the details panel, and doing
    -- that while still docked would save the docked spot as the window's own.
    UI.RestorePosition()
end

ns.On("PLAYER_REGEN_ENABLED", function()
    if exitCompactAfterCombat then
        exitCompactAfterCombat = false
        UI.ExitCompact()
    end
end)

-- Back to the default size, centered. Not in combat (it moves the secure buttons).
function UI.ResetWindow()
    if not frame then return end
    if InCombatLockdown() then
        ns.Print("the window can't be reset during combat.")
        return
    end
    if UI.compact then UI.ExitCompact() end
    ns.cdb.window = {}
    ns.db.settings.scale = nil          -- Window size back to 100% too
    UI.RestorePosition()
    UI.RefreshSettings()
end

local function SavePosition()
    local point, _, relPoint, x, y = frame:GetPoint(1)
    ns.cdb.window = { point = point, relPoint = relPoint, x = x, y = y,
        w = math.floor(frame:GetWidth() + 0.5), h = math.floor(frame:GetHeight() + 0.5) }
    UI.docked = false
end

-- Ctrl + mouse wheel over the window steps Window size up or down (as
-- BlizzMove does), keeping the window's center where it is on screen.
function UI.StepScale(delta)
    if not frame or InCombatLockdown() or UI.compact or UI.docked then return end
    local old, i = UI.GetScale(), 1
    for n, pct in ipairs(UI.SCALES) do
        if pct <= old then i = n end
    end
    local new = UI.SCALES[math.max(1, math.min(#UI.SCALES, i + (delta > 0 and 1 or -1)))]
    if new == old then return end
    -- Offsets are in the window's own scale, so convert to keep the
    -- center at the same spot on screen.
    local cx, cy = frame:GetCenter()
    ns.db.settings.scale = new ~= 100 and new or nil
    frame:SetScale(new / 100)
    if cx and cy then
        frame:ClearAllPoints()
        frame:SetPoint("CENTER", UIParent, "BOTTOMLEFT", cx * old / new, cy * old / new)
    end
    SavePosition()
    if UI.LayoutDetail then UI.LayoutDetail() end
    UI.RefreshSettings()
end

-- Is the mouse over GG's window, with nothing else on top of it there?
-- (`skip` is the wheel-capture frame below, which isn't "on top".)
local function MouseOverWindow(skip)
    if not frame:IsShown() or not frame:IsMouseOver() then return false end
    local focus
    if GetMouseFoci then
        for _, f in ipairs(GetMouseFoci()) do
            if f ~= skip then focus = f break end
        end
    elseif GetMouseFocus then
        focus = GetMouseFocus()
        if focus == skip then focus = nil end
    end
    while focus do
        if focus == frame then return true end
        focus = focus:GetParent()
    end
    return false
end

-- Lists and other children take the wheel before the window can, and a
-- frame's wheel doesn't pass on to its parent. So, like BlizzMove, a
-- screen-wide frame above everything takes the wheel, but only while Ctrl is
-- held over the window; at all other times the wheel works as usual.
local function BuildWheelScaling()
    local capture = CreateFrame("Frame")
    capture:SetAllPoints(UIParent)
    capture:SetFrameStrata("TOOLTIP")
    capture:SetFrameLevel(9000)
    capture:EnableMouseWheel(false)
    capture:Hide()
    local function Check()
        capture:EnableMouseWheel(IsControlKeyDown() and not InCombatLockdown()
            and not UI.compact and not UI.docked and MouseOverWindow(capture))
    end
    capture:SetScript("OnUpdate", Check)
    capture:SetScript("OnMouseWheel", function(_, delta)
        UI.StepScale(delta)
        Check()
    end)
    capture:SetScript("OnHide", function(self) self:EnableMouseWheel(false) end)
    -- Only runs while GG's window is open. (Call after the window's own
    -- SetScript("OnShow"), which would replace these hooks.)
    frame:HookScript("OnShow", function() capture:Show() end)
    frame:HookScript("OnHide", function() capture:Hide() end)
end

-------------------------------------------------------------------------------
-- Roster list: columns, rows (pooled by the ScrollBox), header, sorting,
-- and sideways scrolling
-------------------------------------------------------------------------------
local hOffset = 0         -- sideways scroll of the non-Name columns, in pixels
local layoutVersion = 0   -- bumped when columns or hOffset change

local function CanViewOfficerNote()
    return (C_GuildInfo.CanViewOfficerNote and C_GuildInfo.CanViewOfficerNote()) and true or false
end

local function ColumnShown(col)
    if col.always then return true end
    if col.officer and not CanViewOfficerNote() then return false end
    if col.forever and not ns.Gear.IsForever() then return false end   -- retail has specs
    local chosen = ns.db.settings.columns
    if chosen and chosen[col.key] ~= nil then return chosen[col.key] end
    return col.default == true
end

local COLUMN_BY_KEY = {}
for _, col in ipairs(COLUMNS) do COLUMN_BY_KEY[col.key] = col end

-- The columns after Name, in the player's chosen order (columns added in a
-- later version are appended).
local function MovableColumns()
    local out, seen = {}, {}
    for _, key in ipairs(ns.db.settings.columnOrder or {}) do
        local col = COLUMN_BY_KEY[key]
        if col and not col.always and not seen[key] then
            out[#out + 1] = col
            seen[key] = true
        end
    end
    for i = 2, #COLUMNS do
        if not seen[COLUMNS[i].key] then out[#out + 1] = COLUMNS[i] end
    end
    return out
end

local function CellText(key, e)
    if key == "level" then return e.level or "" end
    if key == "lastOnline" then return e.online and "|cff40ff40online|r" or (e.lastOnline or "") end
    if key == "spec" then return e.specName or "" end
    if key == "talents" then return ns.Inspect.TalentText(e.talents) or "" end
    if key == "role" then
        local r = ns.Stats.ROLE_BY_KEY[e.role or ""]
        if not r then return "" end
        return ("|cff%02x%02x%02x%s|r"):format(r.color[1] * 255, r.color[2] * 255, r.color[3] * 255, r.label)
    end
    if key == "ilvl" then return e.ilvl or "" end
    if key == "gg" then return e.ggVersion or "" end
    return e[key] or ""
end

-- Width of the shown non-Name columns.
local function ScrollingWidth()
    local w = 0
    for _, col in ipairs(MovableColumns()) do
        if ColumnShown(col) then w = w + col.width end
    end
    return w
end

-- Places the non-Name cells inside `area` (a clipping frame), shifted left by
-- hOffset. Works for both rows (font strings) and the header (buttons).
local function LayoutCells(cells, area)
    local x = -hOffset
    for _, col in ipairs(MovableColumns()) do
        local cell = cells[col.key]
        if ColumnShown(col) then
            cell:ClearAllPoints()
            cell:SetPoint("LEFT", area, "LEFT", x + 2, 0)
            cell:SetWidth(col.width - 6)
            cell:Show()
            x = x + col.width
        else
            cell:Hide()
        end
    end
end

local function InitRow(row, entry)
    if not row.cells then
        row.cells = {}
        local name = Label(row)
        name:SetPoint("LEFT", 4, 0)
        row.cells.name = name
        row.area = CreateFrame("Frame", nil, row)
        row.area:SetPoint("TOPLEFT", COLUMNS[1].width, 0)
        row.area:SetPoint("BOTTOMRIGHT")
        row.area:SetClipsChildren(true)
        for i = 2, #COLUMNS do row.cells[COLUMNS[i].key] = Label(row.area) end
        local hl = row:CreateTexture(nil, "HIGHLIGHT")
        hl:SetAllPoints()
        hl:SetColorTexture(1, 1, 1, 0.08)
        row.selectedTex = row:CreateTexture(nil, "BACKGROUND")
        row.selectedTex:SetAllPoints()
        row.selectedTex:SetColorTexture(0.3, 0.6, 1, 0.25)
        row:RegisterForClicks("LeftButtonUp", "RightButtonUp")
        row:SetScript("OnClick", function(self, button)
            UI.Select(self.entry)
            if button == "RightButton" then UI.OpenMemberMenu(self, self.entry) end
        end)
        -- If anything in the row is cut off (fonts differ between themes),
        -- hovering shows it in full.
        row:SetScript("OnEnter", function(self)
            local truncated = false
            for key, fs in pairs(self.cells) do
                if fs:IsShown() and fs:IsTruncated() then truncated = true end
            end
            local e = self.entry
            if not (truncated and e) then return end
            GameTooltip:SetOwner(self, "ANCHOR_CURSOR_RIGHT")
            GameTooltip:SetText(ClassColored(e.name, e.classFile))
            GameTooltip:AddLine(("Level %s · %s"):format(e.level or "?", e.rankName), 1, 1, 1)
            if e.zone ~= "" then GameTooltip:AddLine(e.zone, 1, 1, 1) end
            if e.professions ~= "" then GameTooltip:AddLine(e.professions, 1, 1, 1, true) end
            if e.note ~= "" then GameTooltip:AddLine(e.note, 0.8, 0.8, 0.8, true) end
            GameTooltip:Show()
        end)
        row:SetScript("OnLeave", GameTooltip_Hide)
    end
    if row.layoutVersion ~= layoutVersion then
        LayoutCells(row.cells, row.area)
        row.layoutVersion = layoutVersion
    end
    row.entry = entry
    local c = row.cells
    -- Alts sit indented under their main; mains show how many alts they have.
    local indent = entry.indent and 14 or 0
    c.name:SetPoint("LEFT", 4 + indent, 0)
    c.name:SetWidth(COLUMNS[1].width - 8 - indent)
    local nameText = ClassColored(entry.name, entry.classFile)
    if entry.altCount and entry.altCount > 0 then
        nameText = nameText .. "  |cff8a8a8a+" .. entry.altCount .. "|r"
    end
    c.name:SetText(nameText)
    for i = 2, #COLUMNS do
        local key = COLUMNS[i].key
        if c[key]:IsShown() then c[key]:SetText(CellText(key, entry)) end
    end
    local alpha = entry.online and 1 or 0.6
    for _, fs in pairs(c) do fs:SetAlpha(alpha) end
    row.selectedTex:SetShown(entry.guid == selectedGUID)
end

local function UpdateHeaderLabels()
    local sort = ns.db.settings.sort
    for _, col in ipairs(COLUMNS) do
        local b = roster.header.cells[col.key]
        local active = sort and sort.key == col.sort
        b.label:SetText(active and (col.label .. (sort.ascending and " ^" or " v")) or col.label)
        b.label:SetFontObject(active and "GameFontHighlightSmall" or "GameFontNormalSmall")
    end
end

function UI.AnyAlts()
    for _, e in ipairs(ns.Roster.members) do
        if e.mainGUID or e.declaredMain then return true end
    end
    return false
end

local function RefreshList()
    if not frame then return end
    filters.onlineOnly = ns.db.settings.onlineOnly
    filters.mainsOnly = ns.db.settings.mainsOnly
    filters.ranks, filters.classes, filters.ggOnly, filters.minLevel, filters.roles = UI.ActiveFilterSets()
    filters.activeOnly = UI.SharedFilter().activeOnly
    if UI.UpdateClassBars then UI.UpdateClassBars() end
    local sort = ns.db.settings.sort
    filters.sortKey = sort and sort.key or nil
    filters.sortAscending = sort and sort.ascending or false
    local list = ns.Roster.Filter(filters)
    roster.shown = list
    roster.scrollBox:SetDataProvider(CreateDataProvider(list), ScrollBoxConstants.RetainScrollPosition)
    roster.count:SetFormattedText("%d shown", #list)
    -- "Mains only" changes nothing until someone links or declares alts: say why.
    if filters.mainsOnly and not UI.AnyAlts() then
        roster.count:SetText(#list .. " shown |cff8a8a8a(no alts linked yet)|r")
    end
end

-- Click: sort by this column (click again to reverse). Right-click: back to
-- the default order (online first, then rank).
function UI.SortBy(col, mouseButton)
    local sort = ns.db.settings.sort
    if mouseButton == "RightButton" then
        ns.db.settings.sort = nil
    elseif sort and sort.key == col.sort then
        sort.ascending = not sort.ascending
    else
        ns.db.settings.sort = { key = col.sort, ascending = not col.numeric }
    end
    UpdateHeaderLabels()
    RefreshList()
end

local ApplyHOffset   -- defined below; UpdateHScroll calls it

-- Shows/hides the sideways scroll bar and keeps hOffset in range.
-- insetWidth: the list panel's width as just reported by its OnSizeChanged.
-- Reading widths back mid-resize can return last frame's value, which made
-- the bar flicker and sometimes stay hidden; the reported width is current.
local function UpdateHScroll(insetWidth)
    if not (roster.scrollBox and roster.hbar) then return end
    -- The scroll box spans the panel minus 4 px on the left and 22 px on the right.
    local width = insetWidth or roster.listInset:GetWidth()
    local view = width - 26 - COLUMNS[1].width
    local content = ScrollingWidth()
    local max = math.max(0, math.floor(content - view + 0.5))
    roster.hMax = max
    local bar = roster.hbar
    bar:SetShown(max > 0)
    roster.scrollBox:SetPoint("BOTTOMRIGHT", -22, max > 0 and 24 or 4)
    if hOffset > max then ApplyHOffset(max) end
    if max > 0 then
        -- Visible share of the columns, and ~40 px per arrow click / wheel notch.
        -- Init can report a scroll back to 0%; remember where we were.
        local keep = hOffset
        bar:Init(math.min(1, view / content), math.min(1, 40 / max))
        bar:SetScrollPercentage(keep / max, true)
    end
end

function ApplyHOffset(value)
    hOffset = math.floor(value + 0.5)
    layoutVersion = layoutVersion + 1
    LayoutCells(roster.header.cells, roster.header.area)
    roster.scrollBox:ForEachFrame(function(row)
        if row.cells then
            LayoutCells(row.cells, row.area)
            row.layoutVersion = layoutVersion
            if row.entry then
                for i = 2, #COLUMNS do
                    local key = COLUMNS[i].key
                    if row.cells[key]:IsShown() then row.cells[key]:SetText(CellText(key, row.entry)) end
                end
            end
        end
    end)
end

function UI.ColumnsChanged()
    layoutVersion = layoutVersion + 1
    LayoutCells(roster.header.cells, roster.header.area)
    UpdateHScroll()
    ApplyHOffset(hOffset)
    RefreshList()
end

-- Rank and class filters, per character (rank orders differ between guilds).
-- Empty selection = everyone.
local function FilterStore()
    ns.cdb.filters = ns.cdb.filters or { ranks = {}, classes = {} }
    ns.cdb.filters.roles = ns.cdb.filters.roles or {}
    return ns.cdb.filters
end

-- The class bar and "active in the last 14 days": shared by every member
-- page. The roster's Filter > Class menu edits the same set.
function UI.SharedFilter()
    local f = FilterStore()
    return { classes = next(f.classes) and f.classes or nil, activeOnly = f.active14 == true }
end

function UI.ActiveFilterSets()
    local f = FilterStore()
    return next(f.ranks) and f.ranks or nil, next(f.classes) and f.classes or nil, f.ggOnly == true,
        f.maxLevel and ns.Stats.TopLevel(ns.Roster.members) or nil,
        next(f.roles) and f.roles or nil
end

local function FilterCount()
    local f, n = FilterStore(), 0
    for _ in pairs(f.ranks) do n = n + 1 end
    for _ in pairs(f.classes) do n = n + 1 end
    if f.active14 then n = n + 1 end
    if f.ggOnly then n = n + 1 end
    if f.maxLevel then n = n + 1 end
    for _ in pairs(f.roles) do n = n + 1 end
    return n
end

local function UpdateFilterButton()
    if not roster.filterButton then return end
    local n = FilterCount()
    roster.filterButton:SetText(n > 0 and ("Filter (" .. n .. ")") or "Filter")
end

local function OpenFilterMenu(owner)
    local f = FilterStore()
    local keepOpen = MenuResponse and MenuResponse.Refresh
    local function Toggle(set, key)
        return function()
            set[key] = not set[key] or nil
            UI.SharedFiltersChanged()
            return keepOpen
        end
    end
    -- Counts per rank and class over the whole roster.
    local rankCount, classCount, classNames, ggCount, topCount = {}, {}, {}, 0, 0
    local top = ns.Stats.TopLevel(ns.Roster.members)
    local roleCount = {}
    for _, e in ipairs(ns.Roster.members) do
        if e.ggVersion then ggCount = ggCount + 1 end
        if top and e.level == top then topCount = topCount + 1 end
        if e.role then roleCount[e.role] = (roleCount[e.role] or 0) + 1 end
        if e.rankOrder then rankCount[e.rankOrder] = (rankCount[e.rankOrder] or 0) + 1 end
        if e.classFile then
            classCount[e.classFile] = (classCount[e.classFile] or 0) + 1
            classNames[e.classFile] = e.className or e.classFile
        end
    end
    ns.Menu.Context(owner, function(_, root)
        root:CreateCheckbox(("Runs Guild Gatekeeper (%d)"):format(ggCount),
            function() return f.ggOnly == true end, function()
                f.ggOnly = not f.ggOnly or nil
                UpdateFilterButton()
                RefreshList()
                return keepOpen
            end)
        root:CreateCheckbox(("Max level only: %s (%d)"):format(top or "?", topCount),
            function() return f.maxLevel == true end, function()
                f.maxLevel = not f.maxLevel or nil
                UpdateFilterButton()
                RefreshList()
                return keepOpen
            end)
        local roles = root:CreateButton("Role")
        for _, r in ipairs(ns.Stats.ROLES) do
            roles:CreateCheckbox(("%s (%d)"):format(r.label, roleCount[r.key] or 0),
                function() return f.roles[r.key] == true end, Toggle(f.roles, r.key))
        end
        local ranks = root:CreateButton("Rank")
        for order = 1, ns.Roster.numRanks or 0 do
            local name = GuildControlGetRankName(order)
            if name and not ns.IsSecret(name) then
                ranks:CreateCheckbox(("%s (%d)"):format(name, rankCount[order] or 0),
                    function() return f.ranks[order] == true end, Toggle(f.ranks, order))
            end
        end
        local classes = root:CreateButton("Class")
        local list = {}
        for file in pairs(classCount) do list[#list + 1] = file end
        table.sort(list, function(a, b) return classNames[a] < classNames[b] end)
        for _, file in ipairs(list) do
            classes:CreateCheckbox(("%s (%d)"):format(ClassColored(classNames[file], file), classCount[file]),
                function() return f.classes[file] == true end, Toggle(f.classes, file))
        end
        root:CreateDivider()
        root:CreateButton("Clear filters", function()
            wipe(f.ranks)
            wipe(f.classes)
            f.active14 = nil
            f.ggOnly = nil
            f.maxLevel = nil
            wipe(f.roles)
            UI.SharedFiltersChanged()
        end)
    end)
end

local function OpenColumnsMenu(owner)
    ns.Menu.Context(owner, function(_, root)
        root:CreateTitle("Show columns")
        for _, col in ipairs(MovableColumns()) do
            if not (col.officer and not CanViewOfficerNote()) and not (col.forever and not ns.Gear.IsForever()) then
                local label = col.source and (col.label .. " (" .. col.source .. ")") or col.label
                root:CreateCheckbox(label, function() return ColumnShown(col) end, function()
                    ns.db.settings.columns = ns.db.settings.columns or {}
                    ns.db.settings.columns[col.key] = not ColumnShown(col)
                    UI.ColumnsChanged()
                end)
            end
        end
        root:CreateDivider()
        root:CreateButton("Export the list shown…", function() UI.ExportShown() end)
        root:CreateDivider()
        root:CreateTitle("Drag column headers to reorder")
        root:CreateButton("Reset column order", function()
            ns.db.settings.columnOrder = nil
            UI.ColumnsChanged()
        end)
    end)
end

-- Drop a dragged header: it moves before or after the column under the
-- cursor (whichever half the cursor is over). Name never moves.
function UI.DropColumn(key)
    local area = roster.header.area
    local left, scale = area:GetLeft(), area:GetEffectiveScale()
    if not left then return end
    local x = GetCursorPosition() / scale - left + hOffset
    local target, after
    local pos = 0
    for _, col in ipairs(MovableColumns()) do
        if ColumnShown(col) then
            if x >= pos or not target then
                target, after = col.key, x > pos + col.width / 2
            end
            pos = pos + col.width
        end
    end
    if not target or target == key then return end
    local order = {}
    for _, col in ipairs(MovableColumns()) do
        if col.key ~= key then order[#order + 1] = col.key end
    end
    for i, k in ipairs(order) do
        if k == target then
            table.insert(order, after and i + 1 or i, key)
            break
        end
    end
    ns.db.settings.columnOrder = order
    UI.ColumnsChanged()
end

-------------------------------------------------------------------------------
-- Detail panel
-------------------------------------------------------------------------------
local DETAIL_FIELDS = {
    { key = "status",       label = "Status" },
    { key = "professions",  label = "Professions" },
    { key = "reported",     label = "Spec & item level", lines = 2 },
    { key = "note",         label = "Public note",  lines = 2 },
    { key = "officerNote",  label = "Officer note", lines = 2 },
    { key = "alts",         label = "Main & alts",  lines = 4 },
}

local function MemberName(guid)
    local e = ns.Roster.byGUID[guid]
    if not e then return nil end
    return ClassColored(e.name, e.classFile) .. " |cffaaaaaa(" .. (e.level or "?") .. ")|r"
end

-- What the player says about their own characters (Declared.lua): a hint,
-- separate from the links officers make.
local function DeclaredText(e)
    local who = e.isSelf and "You say" or "Says"
    if e.declaredMain then
        return ("|cffaaaaaa%s: alt of|r %s"):format(who, MemberName(e.declaredMain) or "?")
    end
    if e.declaredAlts then
        local names = {}
        for _, guid in ipairs(e.declaredAlts) do names[#names + 1] = MemberName(guid) end
        if #names > 0 then
            table.sort(names)
            return "|cffaaaaaaNamed as main by|r " .. table.concat(names, ", ")
        end
    end
    return nil
end

local function LinkedText(e)
    if e.mainGUID then
        local mainText = MemberName(e.mainGUID)
            or ((e.mainName or "unknown") .. " |cffaaaaaa(not in guild)|r")
        local others = {}
        for _, guid in ipairs(ns.Alts.AltsOf(e.mainGUID)) do
            if guid ~= e.guid then others[#others + 1] = MemberName(guid) end
        end
        local text = "Alt of " .. mainText
        if #others > 0 then text = text .. "\nOther alts: " .. table.concat(others, ", ") end
        return text
    end
    local alts = {}
    for _, guid in ipairs(ns.Alts.AltsOf(e.guid)) do alts[#alts + 1] = MemberName(guid) end
    if #alts == 0 then return "|cff8a8a8aNo linked characters|r" end
    table.sort(alts)
    return "Alts: " .. table.concat(alts, ", ")
end

local function AltsText(e)
    local text = LinkedText(e)
    local declared = DeclaredText(e)
    return declared and (text .. "\n" .. declared) or text
end

-------------------------------------------------------------------------------
-- Gear: equipped items by slot, from inspect (others) or the character itself.
-- Shown as a tooltip when hovering the "Spec & item level" field.
-------------------------------------------------------------------------------
local gearPending = false
local function ShowGearTooltip(owner, e)
    local g = ns.Gear.Of(e)
    if not g then return end
    local items, ts, source = g.items, g.ts, g.source
    GameTooltip:SetOwner(owner, "ANCHOR_RIGHT")
    GameTooltip:SetText(e.isSelf and "Your gear" or (e.name .. "'s gear"), 1, 1, 1)
    if ts then GameTooltip:AddLine((source or "Inspected") .. " " .. date("%Y-%m-%d %H:%M", ts), 0.6, 0.6, 0.6) end
    local talents = ns.Inspect.TalentText(e.talents, true)
    if talents then GameTooltip:AddLine("Talents: " .. talents, 1, 0.82, 0) end
    local loading = false
    for _, s in ipairs(ns.Gear.SLOTS) do
        local id = items[s[1]]
        if id then
            local name, _, quality, _, _, _, _, _, _, icon = C_Item.GetItemInfo(id)
            local slotName = _G[s[2]] or ("Slot " .. s[1])
            if name then
                local c = ITEM_QUALITY_COLORS and ITEM_QUALITY_COLORS[quality or 1]
                local text = (icon and ("|T" .. icon .. ":14:14:0:0:64:64:5:59:5:59|t ") or "") .. name
                GameTooltip:AddDoubleLine(slotName, text, 0.8, 0.8, 0.8,
                    c and c.r or 1, c and c.g or 1, c and c.b or 1)
            else
                loading = true
                GameTooltip:AddDoubleLine(slotName, "loading…", 0.8, 0.8, 0.8, 0.5, 0.5, 0.5)
                if C_Item.RequestLoadItemDataByID then C_Item.RequestLoadItemDataByID(id) end
            end
        end
    end
    GameTooltip:AddLine(" ")
    GameTooltip:AddLine("Click for the gear window (Gear…).", 0.6, 0.6, 0.6)
    GameTooltip:Show()
    -- Item names arrive from the server: redraw once they have.
    if loading and not gearPending then
        gearPending = true
        C_Timer.After(0.5, function()
            gearPending = false
            if GameTooltip:IsOwned(owner) and owner.entry == e then ShowGearTooltip(owner, e) end
        end)
    end
end

local function ReportedText(e)
    local r = e.reported
    if e.isSelf then
        local text = ns.Comms.IsSharing() and "You are sharing your data" or "|cff8a8a8aYou are not sharing (see Settings)|r"
        local talents = ns.Inspect.TalentText(e.talents)
        if talents then text = text .. " · talents " .. talents end
        return text .. "\n|cff8a8a8aHover here to see your gear|r"
    end
    -- One line per source: shared by GG, and seen by inspecting.
    local function Line(prefix, d, missing)
        if not d then return "|cff8a8a8a" .. prefix .. missing .. "|r" end
        local parts = {}
        if d.specName then parts[#parts + 1] = d.specName end
        if d.talents then parts[#parts + 1] = ns.Inspect.TalentText(d.talents) end
        if d.ilvl then parts[#parts + 1] = "item level " .. d.ilvl end
        if #parts == 0 then parts[1] = "gear only" end
        parts[#parts + 1] = "|cffaaaaaa" .. date("%Y-%m-%d %H:%M", d.ts) .. "|r"
        if d.items then parts[#parts + 1] = "|cff8a8a8ahover for gear|r" end
        return prefix .. table.concat(parts, " · ")
    end
    local notShared = e.ggVersion and ("nothing (runs Guild Gatekeeper " .. e.ggVersion .. ", not sharing)") or "nothing"
    return Line("Shared: ", r, notShared) .. "\n" .. Line("Inspected: ", e.inspected, "not yet")
end

-- "Role: Healer (set by Olive)" (Roles.lua: officer > player > automatic).
local function RoleText(e)
    local r = e.role and ns.Stats.ROLE_BY_KEY[e.role]
    local text = "Role: " .. (r and r.label or "|cff8a8a8anot known|r")
    if e.roleSource == "officer" then
        local by = e.roleBy and (e.roleBy:match("^([^%-]+)") or e.roleBy) or "an officer"
        text = text .. " |cffaaaaaa(set by " .. by .. ")|r"
    elseif e.roleSource == "player" then
        text = text .. " |cffaaaaaa(" .. (e.isSelf and "your choice" or "their choice") .. ")|r"
    elseif r then
        text = text .. " |cffaaaaaa(from spec)|r"
    end
    return text
end

local function LinkPermissionText()
    local order, name = ns.Alts.Threshold()
    if order then
        return ("Linking alts is limited to officers (%s and higher ranks)."):format(name)
    end
    return "Linking alts is limited to members who can promote, until the Guild Master picks a rank on the Ranks page."
end

-- Officer notes are only shown to players who can read them; hidden fields
-- close up so there is no empty gap.
local function LayoutDetailFields()
    local prev = detail.sub
    for _, f in ipairs(detail.fields) do
        local shown = not (f.key == "officerNote" and not CanViewOfficerNote())
        f.label:ClearAllPoints()
        f.label:SetShown(shown)
        f.value:SetShown(shown)
        if shown then
            f.label:SetPoint("TOPLEFT", prev, "BOTTOMLEFT", 0, -10)
            prev = f.value
        end
    end
end

local function RefreshDetail()
    if not frame then return end
    LayoutDetailFields()
    -- Only show actions the player can take (out of combat for the secure buttons).
    local canRank = (CanGuildPromote and CanGuildPromote()) or (CanGuildDemote and CanGuildDemote()) or false
    for _, w in ipairs(detail.rankWidgets) do w:SetShown(canRank) end
    ns.Secure.SetShown(canRank)
    local canLink = ns.Alts.CanLink()
    detail.linkAlt:SetShown(canLink)
    detail.setMain:SetShown(canLink)
    detail.unlink:SetShown(canLink)
    detail.remove:SetShown(CanGuildRemove and CanGuildRemove() or false)
    ns.Secure.SetFrameShown(roster.invite, ns.Secure.CanInvite())

    local e = selectedGUID and ns.Roster.byGUID[selectedGUID]
    if not e then
        detail.name:SetText("Select a member")
        detail.sub:SetText("")
        for _, f in ipairs(DETAIL_FIELDS) do detail.values[f.key]:SetText("") end
        detail.whisper:Disable()
        detail.groupInvite:Disable()
        detail.remove:Disable()
        ns.Secure.SetFrameShown(detail.notes, false)
        detail.linkAlt:Disable()
        detail.setMain:Disable()
        detail.unlink:Disable()
        detail.gear:Disable()
        return
    end
    detail.name:SetText(ClassColored(e.name, e.classFile))
    detail.sub:SetText(("Level %s %s · %s (%s of %d)"):format(e.level or "?", e.className or "",
        e.rankName, e.rankOrder or "?", ns.Roster.numRanks or 0) .. "\n" .. RoleText(e))
    local v = detail.values
    local zone = e.zone ~= "" and e.zone or nil
    if e.online then
        v.status:SetText("|cff40ff40Online|r" .. (zone and (" · " .. zone) or ""))
    else
        v.status:SetText("Offline " .. (e.lastOnline or "") .. (zone and (" · last in " .. zone) or ""))
    end
    v.professions:SetText(e.professions ~= "" and e.professions or "—")
    v.reported:SetText(ReportedText(e))
    v.alts:SetText(AltsText(e))
    detail.linkAlt:SetEnabled(canLink)
    detail.setMain:SetEnabled(canLink and e.mainGUID ~= nil)
    detail.unlink:SetEnabled(canLink and e.mainGUID ~= nil)
    v.note:SetText(e.note ~= "" and e.note or "—")
    v.officerNote:SetText(e.officerNote ~= "" and e.officerNote or "—")
    detail.whisper:SetEnabled(e.online and not e.isSelf)
    detail.groupInvite:SetEnabled(ns.Group.Invitable(e) and ns.Group.CanInvite())
    detail.remove:SetEnabled(ns.Secure.CanRemove(e) and not InCombatLockdown())
    -- Only offered when the player could actually edit one of this member's notes.
    local canEditNote = e.isSelf or (CanEditPublicNote and CanEditPublicNote())
        or (C_GuildInfo.CanEditOfficerNote and C_GuildInfo.CanEditOfficerNote())
    ns.Secure.SetFrameShown(detail.notes, canEditNote and true or false)
    detail.gear:SetEnabled(ns.Gear.Of(e) ~= nil)
    if UI.RefreshGearWindow then UI.RefreshGearWindow(e) end
end

function UI.Select(entry)
    selectedGUID = entry and entry.guid or nil
    ns.Secure.Arm(entry)
    RefreshDetail()
    roster.scrollBox:ForEachFrame(function(row)
        if row.selectedTex then row.selectedTex:SetShown(row.entry and row.entry.guid == selectedGUID) end
    end)
end

-------------------------------------------------------------------------------
-- Ranks page
-------------------------------------------------------------------------------
local dangerFont
function UI.DangerFont()
    if not dangerFont then
        dangerFont = CreateFont("GuildGatekeeperDangerFont")
        dangerFont:CopyFontObject(GameFontNormal)
        dangerFont:SetTextColor(1, 0.3, 0.3)
    end
    return dangerFont
end

local function ConfirmDelete(index, name)
    StaticPopupDialogs.GUILDGATEKEEPER_DELETE_RANK = StaticPopupDialogs.GUILDGATEKEEPER_DELETE_RANK or {
        text = "Delete the empty rank \"%s\"?",
        button1 = YES, button2 = NO,
        OnAccept = function(_, data) ns.Ranks.Delete(data) end,
        timeout = 0, whileDead = true, hideOnEscape = true,
    }
    ns.Menu.Popup("GUILDGATEKEEPER_DELETE_RANK", name, nil, index)
end

local OFFICER_NOTE_TEXT = {
    edit = "Officer notes: |cff40ff40view & edit|r",
    view = "Officer notes: |cffffffffview|r",
    none = "Officer notes: |cff8a8a8ahidden|r",
}

local function RefreshRanks()
    if not frame then return end
    local list = ns.Ranks.List()
    local editable = ns.Ranks.CanEdit() and not ns.Ranks.busy
    -- Only the Guild Master can change ranks; everyone else just sees them.
    local isGM = IsInGuild() and IsGuildLeader() or false
    ranksUI.add:SetShown(isGM)
    ranksUI.rename:SetShown(isGM)
    ranksUI.hint:SetShown(isGM)
    local online = {}
    for _, e in ipairs(ns.Roster.members) do
        if e.online and e.rankOrder then online[e.rankOrder] = (online[e.rankOrder] or 0) + 1 end
    end
    for i, row in ipairs(ranksUI.rows) do
        local r = list[i]
        row:SetShown(r ~= nil)
        if r then
            row.index:SetText(r.index)
            row.name:SetText(r.name)
            row.members:SetText((r.members == 1 and "1 member" or (r.members .. " members"))
                .. ("  ·  |cff40ff40%d online|r"):format(online[r.index] or 0))
            local access = ns.Ranks.OfficerNoteAccess(r.index)
            row.notes:SetText(OFFICER_NOTE_TEXT[access] or "")
            row.notes:SetShown(access ~= nil)
            row.members:SetPoint("LEFT", 232, access and 6 or 0)
            row.up:SetShown(isGM)
            row.down:SetShown(isGM)
            row.del:SetShown(isGM)
            row.up:SetEnabled(editable and r.canUp == true)
            row.down:SetEnabled(editable and r.canDown == true)
            row.del:SetEnabled(editable and r.canDelete)
            row.del.reason = r.deleteReason
            -- Red label on EUI's dark buttons; Blizzard's stock buttons are
            -- already red, so keep their normal gold there.
            local font = skin and UI.DangerFont() or GameFontNormal
            row.del:SetNormalFontObject(font)
            row.del:SetHighlightFontObject(skin and UI.DangerFont() or GameFontHighlight)
            row.rank = r
        end
    end
    local count, max = #list, ns.Ranks.MaxRanks()
    ranksUI.add:SetEnabled(editable and count < max)

    local dd = ranksUI.linkDropdown
    dd:SetEnabled(IsInGuild() and IsGuildLeader())
    dd:GenerateMenu()
    local order, rankName, changed = ns.Alts.Threshold()
    if changed then
        ranksUI.linkHint:SetText("|cffff5555That rank was renamed or removed. Please pick again.|r")
    elseif order then
        ranksUI.linkHint:SetText(rankName .. " and every rank above it are officers in Guild Gatekeeper: "
            .. "they can link alts and see the Management page.")
    elseif IsGuildLeader() then
        ranksUI.linkHint:SetText("Pick the lowest rank that counts as an officer in Guild Gatekeeper. "
            .. "Until then, members who can promote are officers.")
    else
        ranksUI.linkHint:SetText("Chosen by the Guild Master. Until then, members who can promote are officers.")
    end
    local gm = IsInGuild() and IsGuildLeader()
    for _, cb in ipairs(ranksUI.pageChecks) do
        cb:SetChecked(ns.Alts.OfficersOnly(cb.key))
        cb:SetEnabled(gm)
        cb.Text:SetFontObject(gm and "GameFontHighlight" or "GameFontDisable")
    end
    if not IsInGuild() then
        ranksUI.info:SetText("You're not in a guild.")
    elseif not IsGuildLeader() then
        ranksUI.info:SetText(("Ranks: %d / %d · only the Guild Master can edit ranks"):format(count, max))
    else
        ranksUI.info:SetText(("Ranks: %d / %d"):format(count, max))
    end
end

local function BuildRanksPage(page)
    local inset = CreateFrame("Frame", nil, page, "InsetFrameTemplate")
    Skin("Inset", inset)
    inset:SetPoint("TOPLEFT", 10, -72)
    inset:SetPoint("BOTTOMRIGHT", -10, 40)

    ranksUI.rows = {}
    for i = 1, ns.Ranks.MaxRanks() do
        local row = CreateFrame("Frame", nil, inset)
        row:SetSize(590, 28)
        row:SetPoint("TOPLEFT", 12, -8 - (i - 1) * 31)
        row.index = Label(row, "GameFontNormal")
        row.index:SetPoint("LEFT", 0, 0)
        row.index:SetWidth(24)
        row.name = Label(row, "GameFontHighlight")
        row.name:SetPoint("LEFT", 28, 0)
        row.name:SetWidth(200)
        row.members = Label(row, "GameFontDisableSmall")
        row.members:SetPoint("LEFT", 232, 0)
        row.members:SetWidth(160)
        -- Officer-note permission, read from the game (second line, under members).
        row.notes = Label(row, "GameFontDisableSmall")
        row.notes:SetPoint("LEFT", 232, -7)
        row.notes:SetWidth(160)
        row.up = Button(row, "Up", 50, function(b) ns.Ranks.ShiftUp(b:GetParent().rank.index) end)
        row.up:SetPoint("LEFT", 396, 0)
        row.down = Button(row, "Down", 54, function(b) ns.Ranks.ShiftDown(b:GetParent().rank.index) end)
        row.down:SetPoint("LEFT", row.up, "RIGHT", 4, 0)
        row.del = Button(row, DELETE or "Delete", 70, function(b)
            local r = b:GetParent().rank
            ConfirmDelete(r.index, r.name)
        end)
        row.del:SetPoint("LEFT", row.down, "RIGHT", 8, 0)
        row.del:SetMotionScriptsWhileDisabled(true)
        -- Red label: deleting a rank is the one destructive action here.
        -- (label color is set in RefreshRanks, depending on the theme)
        row.del:SetScript("OnEnter", function(b)
            if b.reason then
                GameTooltip:SetOwner(b, "ANCHOR_RIGHT")
                GameTooltip:SetText(b.reason, 1, 1, 1, 1, true)
                GameTooltip:Show()
            end
        end)
        row.del:SetScript("OnLeave", GameTooltip_Hide)
        ranksUI.rows[i] = row
    end

    -- Officer ranks: the GM picks the lowest rank that counts as an officer
    -- in GG (links alts, sees officers-only pages).
    local linkLabel = Label(inset, "GameFontNormal", "Officer ranks:")
    linkLabel:SetPoint("BOTTOMLEFT", 12, 50)
    local dd = ns.Menu.Dropdown(inset)
    dd:SetWidth(170)
    dd:SetPoint("LEFT", linkLabel, "RIGHT", 10, 0)
    dd:SetDefaultText("Not set")
    dd:SetupMenu(function(_, root)
        local num = GuildControlGetNumRanks() or 0
        for i = 1, num do
            root:CreateRadio(GuildControlGetRankName(i) or ("Rank " .. i),
                function(order) return ns.Alts.Threshold() == order end,
                function(order) ns.Alts.SetThreshold(order) end, i)
        end
    end)
    Skin("Dropdown", dd)
    ranksUI.linkDropdown = dd
    ranksUI.linkHint = Label(inset, "GameFontDisableSmall")
    ranksUI.linkHint:SetPoint("LEFT", dd, "RIGHT", 12, 0)
    ranksUI.linkHint:SetPoint("RIGHT", inset, "RIGHT", -12, 0)
    ranksUI.linkHint:SetWordWrap(true)

    -- Pages the GM can make officers-only.
    local pagesLabel = Label(inset, "GameFontNormal", "Officers only:")
    pagesLabel:SetPoint("BOTTOMLEFT", 12, 18)
    ranksUI.pageChecks = {}
    local prev
    for _, def in ipairs({ { "audit", "Audit log" }, { "history", "History" } }) do
        local cb = CreateFrame("CheckButton", nil, inset, "UICheckButtonTemplate")
        cb:SetSize(24, 24)
        if prev then
            cb:SetPoint("LEFT", prev.Text, "RIGHT", 18, 0)
        else
            cb:SetPoint("LEFT", dd, "LEFT", -4, 0)
            cb:SetPoint("TOP", pagesLabel, "TOP", 0, 5)
        end
        cb.key = def[1]
        cb.Text:ClearAllPoints()
        cb.Text:SetPoint("LEFT", cb, "RIGHT", 4, 0)
        cb.Text:SetText(def[2])
        cb:SetMotionScriptsWhileDisabled(true)
        cb:SetScript("OnClick", function(self) ns.Alts.SetOfficersOnly(self.key, self:GetChecked()) end)
        cb:SetScript("OnEnter", function(self)
            GameTooltip:SetOwner(self, "ANCHOR_RIGHT")
            GameTooltip:SetText(def[2] .. ": officers only", 1, 1, 1)
            GameTooltip:AddLine(def[1] == "audit"
                and ("Hides this page in Guild Gatekeeper from ranks below the officer rank. It only tidies "
                    .. "their window: Blizzard's own guild log and roster still show the same things.")
                or ("Hides this page from ranks below the officer rank, and Guild Gatekeeper stops sending "
                    .. "them the guild's story. Members who already received it keep their copy."),
                nil, nil, nil, true)
            if not IsGuildLeader() then GameTooltip:AddLine("Only the Guild Master can change this.", 1, 0.3, 0.3, true) end
            GameTooltip:Show()
        end)
        cb:SetScript("OnLeave", GameTooltip_Hide)
        Skin("Checkbox", cb)
        ranksUI.pageChecks[#ranksUI.pageChecks + 1] = cb
        prev = cb
    end

    ranksUI.add = Button(page, "Add rank", 110, function() ns.Ranks.Add() end)
    ranksUI.add:SetPoint("BOTTOMLEFT", 12, 12)
    ranksUI.rename = Button(page, "Rename / permissions…", 170, function() ns.Ranks.OpenBlizzardPanel() end)
    ranksUI.rename:SetPoint("LEFT", ranksUI.add, "RIGHT", 8, 0)
    ranksUI.rename:SetScript("OnEnter", function(self)
        GameTooltip:SetOwner(self, "ANCHOR_TOP")
        GameTooltip:SetText("Rename ranks and set permissions", 1, 1, 1)
        GameTooltip:AddLine("Opens Blizzard's rank panel, where ranks are renamed and each rank's permissions "
            .. "are set. Addons aren't allowed to change these themselves.", nil, nil, nil, true)
        GameTooltip:AddLine(" ")
        GameTooltip:AddLine("To let a rank edit officer notes: pick the rank, then tick the permissions "
            .. "to view and to edit officer notes.", 1, 0.82, 0, true)
        GameTooltip:Show()
    end)
    ranksUI.rename:SetScript("OnLeave", GameTooltip_Hide)
    ranksUI.info = Label(page, "GameFontNormalSmall")
    ranksUI.info:SetPoint("BOTTOMRIGHT", -16, 18)
    ranksUI.info:SetJustifyH("RIGHT")

    local hint = Label(page, "GameFontDisableSmall",
        "Renaming ranks and their permissions (such as who can edit officer notes) are only changed in Blizzard's "
        .. "rank panel; \"Rename / permissions…\" opens it with this window docked beside it.")
    hint:SetPoint("TOPLEFT", 14, -36)
    hint:SetPoint("RIGHT", -14, 0)
    hint:SetWordWrap(true)
    hint:SetJustifyV("TOP")
    ranksUI.hint = hint
end

-------------------------------------------------------------------------------
-- Charts page: one bar per class, spec, or profession; the longest bar is
-- the most members (Stats.lua counts). Its toggles are its own, separate
-- from the roster's. Clicking a bar shows those members on the roster.
-------------------------------------------------------------------------------
local chartsUI = {}
local CHART_ROW_HEIGHT = 28
-- Role headers on the Specs chart: a little taller, with a gap above (except
-- the first), so each role reads as its own section.
local CHART_HEADER_HEIGHT, CHART_HEADER_GAP = 32, 12
local CHART_LABEL_WIDTH = 170
local CHART_COUNT_WIDTH = 90
local PROFESSION_COLOR = { 0.9, 0.75, 0.3 }

local function SetClassIcon(tex, classFile)
    if not classFile then
        tex:Hide()
        return
    end
    local atlas = "classicon-" .. classFile:lower()
    if C_Texture and C_Texture.GetAtlasInfo and C_Texture.GetAtlasInfo(atlas) then
        tex:SetAtlas(atlas)
        tex:SetTexCoord(0, 1, 0, 1)
        tex:Show()
        return
    end
    local c = CLASS_ICON_TCOORDS and CLASS_ICON_TCOORDS[classFile]
    if c then
        tex:SetTexture("Interface\\GLUES\\CHARACTERCREATE\\UI-CHARACTERCREATE-CLASSES")
        tex:SetTexCoord(c[1], c[2], c[3], c[4])
        tex:Show()
    else
        tex:Hide()
    end
end

-------------------------------------------------------------------------------
-- Class bar: a row of class icons under the page controls on every member
-- page, plus "Active in the last 14 days". One shared state (FilterStore):
-- pick Mage on the Roster and Professions shows mages too. Nothing picked =
-- every class. Classes shown are the ones in the guild (plus any picked).
-------------------------------------------------------------------------------
local CLASS_BAR_ROW = 26              -- the bar's row; lists start this much lower
local LIST_TOP = -62 - CLASS_BAR_ROW  -- list top on pages with a class bar
local CLASS_ICON = 20
local classBars = {}

function UI.SharedFiltersChanged()
    UpdateFilterButton()
    RefreshList()   -- also updates every class bar
    if chartsUI.box and chartsUI.box:IsVisible() then UI.RefreshCharts() end
    if pages.professions and pages.professions:IsShown() then UI.RefreshProfessions() end
    if pages.management and pages.management:IsShown() then UI.RefreshManagement() end
    if pages.levels and pages.levels:IsShown() then UI.RefreshLevels() end
end

local function ClassBarIcon(bar, i)
    local b = bar.icons[i]
    if b then return b end
    b = CreateFrame("Button", nil, bar)
    b:SetSize(CLASS_ICON, CLASS_ICON)
    b.tex = b:CreateTexture(nil, "ARTWORK")
    b.tex:SetAllPoints()
    b.ring = b:CreateTexture(nil, "BACKGROUND")   -- a gold edge showing around the icon
    b.ring:SetPoint("TOPLEFT", -2, 2)
    b.ring:SetPoint("BOTTOMRIGHT", 2, -2)
    b.ring:SetColorTexture(1, 0.82, 0, 0.9)
    local hl = b:CreateTexture(nil, "HIGHLIGHT")
    hl:SetAllPoints()
    hl:SetColorTexture(1, 1, 1, 0.2)
    b:SetScript("OnClick", function(self)
        local f = FilterStore()
        f.classes[self.classFile] = not f.classes[self.classFile] or nil
        UI.SharedFiltersChanged()
    end)
    b:SetScript("OnEnter", function(self)
        GameTooltip:SetOwner(self, "ANCHOR_BOTTOM")
        GameTooltip:SetText(ClassColored(self.className, self.classFile), 1, 1, 1)
        GameTooltip:AddLine(("%d in the guild"):format(self.count), 1, 1, 1)
        GameTooltip:AddLine(FilterStore().classes[self.classFile] and "Click to stop showing this class."
            or "Click to show this class. Pick several to see them together; \"All\" clears.", nil, nil, nil, true)
        GameTooltip:AddLine("Shared by the Roster, Charts, Professions, and Management pages.", 0.6, 0.6, 0.6, true)
        GameTooltip:Show()
    end)
    b:SetScript("OnLeave", GameTooltip_Hide)
    bar.icons[i] = b
    return b
end

local function UpdateClassBar(bar, classes)
    local f = FilterStore()
    local any = next(f.classes) ~= nil
    bar.all:SetEnabled(any)
    local prev = bar.all
    for i, c in ipairs(classes) do
        local b = ClassBarIcon(bar, i)
        b.classFile, b.className, b.count = c.file, c.name, c.count
        SetClassIcon(b.tex, c.file)
        local on = f.classes[c.file] == true
        b.ring:SetShown(on)
        b.tex:SetDesaturated(any and not on)
        b:SetAlpha((any and not on) and 0.45 or 1)
        b:ClearAllPoints()
        b:SetPoint("LEFT", prev, "RIGHT", i == 1 and 8 or 4, 0)
        b:Show()
        prev = b
    end
    for i = #classes + 1, #bar.icons do bar.icons[i]:Hide() end
    if bar.active then
        bar.active:ClearAllPoints()
        bar.active:SetPoint("LEFT", prev, "RIGHT", 14, 0)
        bar.active:SetChecked(f.active14 == true)
    end
end

function UI.UpdateClassBars()
    if #classBars == 0 then return end
    local f = FilterStore()
    local byFile, list = {}, {}
    local function Add(file, name)
        local c = byFile[file]
        if not c then
            c = { file = file, name = name or file, count = 0 }
            byFile[file] = c
            list[#list + 1] = c
        end
        return c
    end
    for _, e in ipairs(ns.Roster.members) do
        if e.classFile then
            local c = Add(e.classFile, e.className)
            c.count = c.count + 1
        end
    end
    for file in pairs(f.classes) do Add(file) end   -- a pick for a class that left stays clearable
    table.sort(list, function(a, b) return a.name < b.name end)
    for _, bar in ipairs(classBars) do UpdateClassBar(bar, list) end
end

-- `withActive` adds the "Active in the last 14 days" toggle (not on the
-- Inactive tab, which asks the opposite question).
local function MakeClassBar(page, withActive)
    local bar = CreateFrame("Frame", nil, page)
    bar:SetHeight(CLASS_ICON + 4)
    bar:SetPoint("TOPLEFT", page, "TOPLEFT", 14, -62)
    bar:SetPoint("RIGHT", page, "RIGHT", -12, 0)
    bar.icons = {}
    bar.all = Button(bar, ALL or "All", 50, function()
        wipe(FilterStore().classes)
        UI.SharedFiltersChanged()
    end)
    bar.all:SetHeight(20)
    bar.all:SetPoint("LEFT", 0, 0)
    bar.all:SetMotionScriptsWhileDisabled(true)
    bar.all:SetScript("OnEnter", function(self)
        GameTooltip:SetOwner(self, "ANCHOR_BOTTOM")
        GameTooltip:SetText("All classes", 1, 1, 1)
        GameTooltip:AddLine("Click a class icon to show only that class; pick several to see them together. "
            .. "\"All\" clears the picks.", nil, nil, nil, true)
        GameTooltip:Show()
    end)
    bar.all:SetScript("OnLeave", GameTooltip_Hide)
    if withActive then
        local cb = CreateFrame("CheckButton", nil, bar, "UICheckButtonTemplate")
        cb:SetSize(24, 24)
        cb.Text:ClearAllPoints()
        cb.Text:SetPoint("LEFT", cb, "RIGHT", 4, 0)
        cb.Text:SetText(("Active in the last %d days"):format(ns.Roster.ACTIVE_DAYS))
        cb:SetScript("OnClick", function(self)
            FilterStore().active14 = self:GetChecked() or nil
            UI.SharedFiltersChanged()
        end)
        cb:HookScript("OnEnter", function(self)
            GameTooltip:SetOwner(self, "ANCHOR_BOTTOM")
            GameTooltip:SetText(self.Text:GetText(), 1, 1, 1)
            GameTooltip:AddLine(("Shows only members online now or within the last %d days. Shared by the "
                .. "Roster, Charts, Professions, and Promotions."):format(ns.Roster.ACTIVE_DAYS), nil, nil, nil, true)
            GameTooltip:Show()
        end)
        cb:HookScript("OnLeave", GameTooltip_Hide)
        Skin("Checkbox", cb)
        bar.active = cb
    end
    classBars[#classBars + 1] = bar
    return bar
end

-- Blizzard's group-finder role icons (both clients ship the texture).
local ROLE_ATLAS = { TANK = "roleicon-tiny-tank", HEALER = "roleicon-tiny-healer", DAMAGER = "roleicon-tiny-dps" }
local function SetRoleIcon(tex, role)
    local atlas = role and ROLE_ATLAS[role]
    if atlas and C_Texture and C_Texture.GetAtlasInfo and C_Texture.GetAtlasInfo(atlas) then
        tex:SetAtlas(atlas)
        tex:SetTexCoord(0, 1, 0, 1)
        tex:Show()
        return
    end
    if role and GetTexCoordsForRoleSmallCircle then
        local ok, l, r, t, b = pcall(GetTexCoordsForRoleSmallCircle, role)
        if ok and l then
            tex:SetTexture("Interface\\LFGFrame\\UI-LFG-ICON-PORTRAITROLES")
            tex:SetTexCoord(l, r, t, b)
            tex:Show()
            return
        end
    end
    tex:Hide()
end

local function ChartOptions()
    local s = ns.db.settings
    return {
        onlineOnly = s.chartOnlineOnly,
        mainsOnly = s.chartMainsOnly,
        minLevel = s.chartMaxLevel and ns.Stats.TopLevel(ns.Roster.members) or nil,
    }
end

-- Opens the roster showing the members behind one bar: the chart's toggles
-- become the roster's, and the roster's other filters are cleared.
function UI.ShowOnRoster(row)
    local f = FilterStore()
    local s = ns.db.settings
    -- Role bars and role headers filter by role; "Role not known" has no filter.
    local byRole = row.header or chartsUI.mode == "role"
    if byRole and not row.role then return end
    wipe(f.ranks)
    wipe(f.roles)
    f.ggOnly = nil
    f.maxLevel = s.chartMaxLevel or nil
    if byRole then
        f.roles[row.role] = true   -- the class bar's picks stay: the chart was counted with them
    elseif row.classFile then
        wipe(f.classes)
        f.classes[row.classFile] = true
    end
    s.onlineOnly = s.chartOnlineOnly or false
    s.mainsOnly = s.chartMainsOnly or false
    if roster.onlineCB then roster.onlineCB:SetChecked(s.onlineOnly) end
    if roster.mainsCB then roster.mainsCB:SetChecked(s.mainsOnly) end
    UpdateFilterButton()
    UI.Show("roster")
    roster.search:SetText(row.search or "")   -- refreshes the list
    RefreshList()
end

local function LayoutChartBar(row)
    local d = row.data
    if not d then return end
    local track = row:GetWidth() - CHART_LABEL_WIDTH - CHART_COUNT_WIDTH
    -- Role headers (Specs chart) are scaled against each other, specs likewise.
    local max = d.header and chartsUI.headerMax or chartsUI.max
    local w = max > 0 and track * d.count / max or 0
    row.bar:SetWidth(math.max(w, 1))
    row.bar:SetShown(d.count > 0)
end

local function InitChartRow(row, d)
    if not row.bar then
        -- Role header band: tinted in the role's color, with a rule on top.
        row.band = row:CreateTexture(nil, "BACKGROUND", nil, -2)
        row.band:SetPoint("BOTTOMLEFT")
        row.band:SetPoint("BOTTOMRIGHT")
        row.rule = row:CreateTexture(nil, "BORDER")
        row.rule:SetPoint("BOTTOMLEFT", row.band, "TOPLEFT")
        row.rule:SetPoint("BOTTOMRIGHT", row.band, "TOPRIGHT")
        row.rule:SetHeight(1)
        row.icon = row:CreateTexture(nil, "ARTWORK")
        row.name = Label(row, "GameFontNormal")
        row.name:SetWidth(CHART_LABEL_WIDTH - 40)
        row.track = row:CreateTexture(nil, "BACKGROUND")
        row.track:SetHeight(18)
        row.track:SetColorTexture(1, 1, 1, 0.05)
        row.bar = row:CreateTexture(nil, "ARTWORK")
        row.bar:SetTexture("Interface\\TargetingFrame\\UI-StatusBar")
        row.bar:SetPoint("LEFT", row.track, "LEFT")
        row.bar:SetHeight(18)
        row.count = Label(row, "GameFontHighlight")
        row.count:SetPoint("LEFT", row.track, "RIGHT", 10, 0)
        local hl = row:CreateTexture(nil, "HIGHLIGHT")
        hl:SetAllPoints(row.band)
        hl:SetColorTexture(1, 1, 1, 0.06)
        row:SetScript("OnSizeChanged", LayoutChartBar)
        row:SetScript("OnClick", function(self) if self.data then UI.ShowOnRoster(self.data) end end)
        row:SetScript("OnEnter", function(self)
            local data = self.data
            if not data then return end
            GameTooltip:SetOwner(self, "ANCHOR_CURSOR")
            GameTooltip:SetText(data.label, 1, 1, 1)
            local base = chartsUI.mode == "profession" and "of members with a known profession"
                or chartsUI.mode == "spec" and "of members with a known spec"
                or chartsUI.mode == "role" and "of members with a known role" or "of members counted"
            GameTooltip:AddLine(("%d · %d%% %s"):format(data.count, math.floor(data.share * 100 + 0.5), base),
                nil, nil, nil, true)
            if not ((data.header or chartsUI.mode == "role") and not data.role) then
                GameTooltip:AddLine("Click to see them on the roster.", 0.7, 0.7, 0.7, true)
            end
            GameTooltip:Show()
        end)
        row:SetScript("OnLeave", GameTooltip_Hide)
    end
    row.data = d
    local cr, cg, cb = PROFESSION_COLOR[1], PROFESSION_COLOR[2], PROFESSION_COLOR[3]
    local roleInfo = (d.header or chartsUI.mode == "role") and ns.Stats.ROLE_BY_KEY[d.role or ""]
    local color = not roleInfo and d.classFile and C_ClassColor and C_ClassColor.GetClassColor(d.classFile)
    if roleInfo then
        cr, cg, cb = roleInfo.color[1], roleInfo.color[2], roleInfo.color[3]
    elseif d.header then
        cr, cg, cb = 0.6, 0.6, 0.6
    elseif color then
        cr, cg, cb = color.r, color.g, color.b
    end
    -- Specs grouped by role: specs sit indented under their role's header.
    -- Everything is centered in the band (the row minus the gap above it).
    local indent = d.indent and 16 or 0
    local band = d.header and CHART_HEADER_HEIGHT or CHART_ROW_HEIGHT
    local dy = (band - (d.header and not d.first and band + CHART_HEADER_GAP or band)) / 2
    row.band:SetHeight(band)
    row.band:SetShown(d.header and true or false)
    row.rule:SetShown(d.header and true or false)
    if d.header then
        row.band:SetColorTexture(cr, cg, cb, 0.14)
        row.rule:SetColorTexture(cr, cg, cb, 0.6)
    end
    local size = d.header and 24 or 20
    row.icon:SetSize(size, size)
    row.icon:SetPoint("LEFT", 6 + indent, dy)
    row.name:SetPoint("LEFT", 34 + indent, dy)
    row.track:ClearAllPoints()
    row.track:SetPoint("LEFT", CHART_LABEL_WIDTH, dy)
    row.track:SetPoint("RIGHT", -CHART_COUNT_WIDTH, dy)
    row.name:SetFontObject(d.header and "GameFontNormalLarge" or "GameFontNormal")
    if roleInfo or d.header then SetRoleIcon(row.icon, d.role) else SetClassIcon(row.icon, d.classFile) end
    row.name:SetText(d.label)
    row.name:SetTextColor(cr, cg, cb)
    row.bar:SetVertexColor(cr, cg, cb)
    row.count:SetText(("%d  |cffaaaaaa%d%%|r"):format(d.count, math.floor(d.share * 100 + 0.5)))
    LayoutChartBar(row)
end

function UI.RefreshCharts()
    if not chartsUI.box then return end
    local s = ns.db.settings
    local mode = s.chartMode or "class"
    chartsUI.mode = mode
    chartsUI.modeDD:GenerateMenu()
    local top = ns.Stats.TopLevel(ns.Roster.members)
    chartsUI.maxCB.Text:SetText(top and ("Max level (%d)"):format(top) or "Max level")

    local members = ns.Roster.Narrow(ns.Roster.members, UI.SharedFilter())
    local list, total, known = ns.Stats.Counts(members, mode, ChartOptions())
    if mode == "spec" then
        list = ns.Stats.GroupByRole(list)
        if list[1] then list[1].first = true end   -- no gap above the first role
    end
    local max, headerMax = 0, 0
    for _, r in ipairs(list) do
        if r.header then
            if r.count > headerMax then headerMax = r.count end
        elseif r.count > max then
            max = r.count
        end
    end
    chartsUI.max, chartsUI.headerMax = max, headerMax
    chartsUI.box:SetDataProvider(CreateDataProvider(list), ScrollBoxConstants.RetainScrollPosition)

    local what = s.chartOnlineOnly and "online" or "members"
    if s.chartMainsOnly then what = s.chartOnlineOnly and "online mains" or "mains" end
    local text = ("%d %s"):format(total, what)
    if mode == "spec" then text = text .. (" · spec known for %d"):format(known)
    elseif mode == "role" then text = text .. (" · role known for %d"):format(known)
    elseif mode == "profession" then text = text .. (" · %d with professions"):format(known) end
    if s.chartMainsOnly and not UI.AnyAlts() then text = text .. " |cff8a8a8a(no alts linked yet)|r" end
    chartsUI.total:SetText(text)

    local empty
    if #ns.Roster.members == 0 then
        empty = "The guild roster hasn't loaded yet."
    elseif (mode == "spec" or mode == "role") and #list == 0 then
        empty = "No specs known yet. Specs come from guildmates who run Guild Gatekeeper and share, "
            .. "and from inspecting guildmates you target or group with."
    elseif #list == 0 then
        empty = "Nothing to show."
    end
    chartsUI.empty:SetText(empty or "")
    chartsUI.empty:SetShown(empty ~= nil)
end

local function BuildChartsPage(page)
    local modeDD = ns.Menu.Dropdown(page)
    modeDD:SetWidth(130)
    modeDD:SetPoint("LEFT", page, "TOPLEFT", 18, -44)
    modeDD:SetupMenu(function(_, root)
        for _, m in ipairs(ns.Stats.MODES) do
            root:CreateRadio(m.label, function(key) return (ns.db.settings.chartMode or "class") == key end,
                function(key)
                    ns.db.settings.chartMode = key
                    UI.RefreshCharts()
                end, m.key)
        end
    end)
    Skin("Dropdown", modeDD)
    chartsUI.modeDD = modeDD

    local function Toggle(anchorTo, text, settingKey, tip)
        local cb = CreateFrame("CheckButton", nil, page, "UICheckButtonTemplate")
        cb:SetSize(24, 24)
        cb:SetPoint("LEFT", anchorTo, "RIGHT", 14, 0)
        cb.Text:ClearAllPoints()
        cb.Text:SetPoint("LEFT", cb, "RIGHT", 4, 0)
        cb.Text:SetText(text)
        cb:SetChecked(ns.db.settings[settingKey])
        cb:SetScript("OnClick", function(self)
            ns.db.settings[settingKey] = self:GetChecked()
            UI.RefreshCharts()
        end)
        cb:HookScript("OnEnter", function(self)
            GameTooltip:SetOwner(self, "ANCHOR_BOTTOM")
            GameTooltip:SetText(text, 1, 1, 1)
            GameTooltip:AddLine(tip, nil, nil, nil, true)
            GameTooltip:Show()
        end)
        cb:HookScript("OnLeave", GameTooltip_Hide)
        Skin("Checkbox", cb)
        return cb
    end
    local online = Toggle(modeDD, "Online only", "chartOnlineOnly",
        "Counts only members who are online now.")
    local mains = Toggle(online.Text, "Mains only", "chartMainsOnly",
        "Counts each player once, by their main. Uses the same alt links as the roster.")
    chartsUI.maxCB = Toggle(mains.Text, "Max level", "chartMaxLevel",
        "Counts only members at the highest level anyone in the guild has reached.")

    chartsUI.total = Label(page, "GameFontNormal")
    chartsUI.total:SetJustifyH("RIGHT")
    chartsUI.total:SetPoint("RIGHT", page, "TOPRIGHT", -16, -44)

    MakeClassBar(page, true)
    local inset = CreateFrame("Frame", nil, page, "InsetFrameTemplate")
    Skin("Inset", inset)
    inset:SetPoint("TOPLEFT", 10, LIST_TOP)
    inset:SetPoint("BOTTOMRIGHT", -10, 10)

    local box = CreateFrame("Frame", nil, inset, "WowScrollBoxList")
    box:SetPoint("TOPLEFT", 6, -8)
    box:SetPoint("BOTTOMRIGHT", -22, 6)
    local bar = CreateFrame("EventFrame", nil, inset, "MinimalScrollBar")
    bar:SetPoint("TOPLEFT", box, "TOPRIGHT", 6, 0)
    bar:SetPoint("BOTTOMLEFT", box, "BOTTOMRIGHT", 6, 0)
    local view = CreateScrollBoxListLinearView()
    view:SetElementExtentCalculator(function(_, d)
        if not d.header then return CHART_ROW_HEIGHT end
        return d.first and CHART_HEADER_HEIGHT or CHART_HEADER_HEIGHT + CHART_HEADER_GAP
    end)
    view:SetElementInitializer("Button", InitChartRow)
    ScrollUtil.InitScrollBoxListWithScrollBar(box, bar, view)
    Skin("ScrollBar", bar)
    chartsUI.box = box

    chartsUI.empty = Label(inset, "GameFontDisable")
    chartsUI.empty:SetPoint("LEFT", 40, 0)
    chartsUI.empty:SetPoint("RIGHT", -40, 0)
    chartsUI.empty:SetJustifyH("CENTER")
    chartsUI.empty:SetWordWrap(true)
    chartsUI.empty:Hide()
end

-------------------------------------------------------------------------------
-- Audit log page
-------------------------------------------------------------------------------
local auditUI = { category = "all", text = "" }

local AUDIT_COLORS = {
    promote = "ff40ff40", demote = "ffffa040", remove = "ffff5555", quit = "ffaaaaaa",
    invite = "ff66bbff", join = "ff66bbff",
    link = "ffd6a6ff", unlink = "ffd6a6ff", setmain = "ffd6a6ff",
    ["rank-add"] = "ffffd100", ["rank-delete"] = "ffffd100", ["rank-move"] = "ffffd100", ["link-rank"] = "ffffd100",
    ["promo-rules"] = "ffffd100",
    ["level-cap"] = "ff40ff40",
}
local AUDIT_COLUMNS = { when = 140, event = 100, source = 110 }

local function AuditWhen(e)
    if not e.ts then return "" end
    -- Blizzard's guild log is hour-precise ("N hours ago"); GG's records are exact.
    if e.src == "server" then return date("%Y-%m-%d ~%H:00", e.ts) end
    return date("%Y-%m-%d %H:%M", e.ts)
end

local function InitAuditRow(row, e)
    if not row.cells then
        row.cells = {}
        local x = 6
        for _, key in ipairs({ "when", "event" }) do
            local fs = Label(row)
            fs:SetPoint("LEFT", x, 0)
            fs:SetWidth(AUDIT_COLUMNS[key] - 8)
            row.cells[key] = fs
            x = x + AUDIT_COLUMNS[key]
        end
        local source = Label(row, "GameFontDisableSmall")
        source:SetPoint("RIGHT", -6, 0)
        source:SetWidth(AUDIT_COLUMNS.source - 8)
        row.cells.source = source
        local details = Label(row)
        details:SetPoint("LEFT", x, 0)
        details:SetPoint("RIGHT", source, "LEFT", -8, 0)
        row.cells.details = details
        local hl = row:CreateTexture(nil, "HIGHLIGHT")
        hl:SetAllPoints()
        hl:SetColorTexture(1, 1, 1, 0.08)
        row:SetScript("OnEnter", function(self)
            local entry = self.entry
            if not entry then return end
            GameTooltip:SetOwner(self, "ANCHOR_CURSOR_RIGHT")
            GameTooltip:SetText(ns.Audit.Describe(entry), 1, 1, 1, 1, true)
            if entry.src == "server" then
                GameTooltip:AddLine("From Blizzard's guild log (time to the nearest hour).", 0.7, 0.7, 0.7, true)
            else
                GameTooltip:AddLine("Done through Guild Gatekeeper on this computer.", 0.7, 0.7, 0.7, true)
            end
            GameTooltip:Show()
        end)
        row:SetScript("OnLeave", GameTooltip_Hide)
    end
    row.entry = e
    local color = AUDIT_COLORS[e.kind] or "ffffffff"
    row.cells.when:SetText(AuditWhen(e))
    row.cells.event:SetText("|c" .. color .. ns.Audit.Label(e) .. "|r")
    row.cells.details:SetText(ns.Audit.Describe(e))
    row.cells.source:SetText(e.src == "server" and "Guild log" or "This computer")
end

function UI.RefreshAudit()
    if not auditUI.scrollBox then return end
    local list = ns.Audit.Entries(auditUI.category, auditUI.text)
    auditUI.scrollBox:SetDataProvider(CreateDataProvider(list), ScrollBoxConstants.RetainScrollPosition)
    auditUI.count:SetFormattedText("%d events", #list)
    auditUI.empty:SetShown(#list == 0)
    auditUI.dropdown:GenerateMenu()
end

local function BuildAuditPage(page)
    local search = CreateFrame("EditBox", nil, page, "SearchBoxTemplate")
    search:SetSize(200, 20)
    search:SetPoint("LEFT", page, "TOPLEFT", 18, -44)
    search.Instructions:SetText("Search events…")
    search.Instructions:SetWordWrap(false)
    search:HookScript("OnTextChanged", function(self)
        auditUI.text = self:GetText() or ""
        UI.RefreshAudit()
    end)
    Skin("EditBox", search)

    local dd = ns.Menu.Dropdown(page)
    dd:SetWidth(160)
    dd:SetPoint("LEFT", search, "RIGHT", 14, 0)
    dd:SetupMenu(function(_, root)
        for _, c in ipairs(ns.Audit.CATEGORIES) do
            root:CreateRadio(c.label, function(key) return auditUI.category == key end,
                function(key)
                    auditUI.category = key
                    UI.RefreshAudit()
                end, c.key)
        end
    end)
    Skin("Dropdown", dd)
    auditUI.dropdown = dd

    local refresh = Button(page, "Refresh", 76, function(self)
        ns.Audit.Request()
        self:Disable()
        C_Timer.After(2, function() self:Enable() end)
    end)
    refresh:SetPoint("RIGHT", page, "TOPRIGHT", -12, -44)
    refresh:SetScript("OnEnter", function(self)
        GameTooltip:SetOwner(self, "ANCHOR_BOTTOM")
        GameTooltip:SetText("Refresh the guild log", 1, 1, 1)
        GameTooltip:AddLine("Blizzard keeps only recent guild history; Guild Gatekeeper saves a copy each time it reads the log, so older events stay here.", nil, nil, nil, true)
        GameTooltip:Show()
    end)
    refresh:SetScript("OnLeave", GameTooltip_Hide)

    auditUI.count = Label(page, "GameFontNormalSmall")
    auditUI.count:SetPoint("RIGHT", refresh, "LEFT", -12, 0)
    auditUI.count:SetJustifyH("RIGHT")

    local inset = CreateFrame("Frame", nil, page, "InsetFrameTemplate")
    Skin("Inset", inset)
    inset:SetPoint("TOPLEFT", 10, -62)
    inset:SetPoint("BOTTOMRIGHT", -10, 10)

    -- Header
    local x = 10
    for _, col in ipairs({ { "when", "When" }, { "event", "Event" } }) do
        local h = Label(inset, "GameFontNormalSmall", col[2])
        h:SetPoint("TOPLEFT", x, -6)
        x = x + AUDIT_COLUMNS[col[1]]
    end
    local hDetails = Label(inset, "GameFontNormalSmall", "Details")
    hDetails:SetPoint("TOPLEFT", x, -6)
    local hSource = Label(inset, "GameFontNormalSmall", "Source")
    hSource:SetPoint("TOPRIGHT", -30, -6)
    hSource:SetWidth(AUDIT_COLUMNS.source - 8)
    local underline = inset:CreateTexture(nil, "ARTWORK")
    underline:SetColorTexture(1, 1, 1, 0.08)
    underline:SetHeight(1)
    underline:SetPoint("TOPLEFT", 6, -20)
    underline:SetPoint("TOPRIGHT", -6, -20)

    local scrollBox = CreateFrame("Frame", nil, inset, "WowScrollBoxList")
    scrollBox:SetPoint("TOPLEFT", 4, -22)
    scrollBox:SetPoint("BOTTOMRIGHT", -22, 4)
    local scrollBar = CreateFrame("EventFrame", nil, inset, "MinimalScrollBar")
    scrollBar:SetPoint("TOPLEFT", scrollBox, "TOPRIGHT", 6, 0)
    scrollBar:SetPoint("BOTTOMLEFT", scrollBox, "BOTTOMRIGHT", 6, 0)
    local view = CreateScrollBoxListLinearView()
    view:SetElementExtent(ROW_HEIGHT)
    view:SetElementInitializer("Button", InitAuditRow)
    ScrollUtil.InitScrollBoxListWithScrollBar(scrollBox, scrollBar, view)
    Skin("ScrollBar", scrollBar)
    auditUI.scrollBox = scrollBox

    auditUI.empty = Label(inset, "GameFontDisable",
        "No events yet. Blizzard's guild log usually arrives a few seconds after opening this page.")
    auditUI.empty:SetPoint("CENTER")
    auditUI.empty:SetWidth(460)
    auditUI.empty:SetJustifyH("CENTER")
    auditUI.empty:SetWordWrap(true)
end

-------------------------------------------------------------------------------
-- Bank page: the copy GG saved at the last guild bank visit, and the log
-------------------------------------------------------------------------------
local bankUI = { view = "contents", categoryKey = "all", text = "", tab = nil }
local BANK_COLUMNS = { when = 140, event = 100, tab = 130, count = 60 }

local function MakeListInset(page, top)
    local inset = CreateFrame("Frame", nil, page, "InsetFrameTemplate")
    Skin("Inset", inset)
    inset:SetPoint("TOPLEFT", 10, top or -62)
    inset:SetPoint("BOTTOMRIGHT", -10, 10)
    local underline = inset:CreateTexture(nil, "ARTWORK")
    underline:SetColorTexture(1, 1, 1, 0.08)
    underline:SetHeight(1)
    underline:SetPoint("TOPLEFT", 6, -20)
    underline:SetPoint("TOPRIGHT", -6, -20)
    return inset
end

local function MakeScrollList(inset, initializer)
    local scrollBox = CreateFrame("Frame", nil, inset, "WowScrollBoxList")
    scrollBox:SetPoint("TOPLEFT", 4, -22)
    scrollBox:SetPoint("BOTTOMRIGHT", -22, 4)
    local scrollBar = CreateFrame("EventFrame", nil, inset, "MinimalScrollBar")
    scrollBar:SetPoint("TOPLEFT", scrollBox, "TOPRIGHT", 6, 0)
    scrollBar:SetPoint("BOTTOMLEFT", scrollBox, "BOTTOMRIGHT", 6, 0)
    local view = CreateScrollBoxListLinearView()
    view:SetElementExtent(ROW_HEIGHT)
    view:SetElementInitializer("Button", initializer)
    ScrollUtil.InitScrollBoxListWithScrollBar(scrollBox, scrollBar, view)
    Skin("ScrollBar", scrollBar)
    scrollBox.scrollBar = scrollBar   -- hidden with the list when a page swaps lists
    return scrollBox
end

local function RowHighlight(row)
    local hl = row:CreateTexture(nil, "HIGHLIGHT")
    hl:SetAllPoints()
    hl:SetColorTexture(1, 1, 1, 0.08)
end

-- Hover: the item's own tooltip. Shift-click: link it in chat.
local function ItemRowScripts(row)
    row:SetScript("OnEnter", function(self)
        local link = self.link
        if not link then return end
        GameTooltip:SetOwner(self, "ANCHOR_CURSOR_RIGHT")
        if not pcall(GameTooltip.SetHyperlink, GameTooltip, link) then GameTooltip:SetText(link) end
        GameTooltip:Show()
    end)
    row:SetScript("OnLeave", GameTooltip_Hide)
    row:SetScript("OnClick", function(self)
        local insert = (ChatFrameUtil and ChatFrameUtil.InsertLink) or ChatEdit_InsertLink
        if self.link and IsModifiedClick("CHATLINK") and insert then insert(self.link) end
    end)
end

local function InitBankItemRow(row, it)
    if not row.cells then
        row.cells = {}
        local icon = row:CreateTexture(nil, "ARTWORK")
        icon:SetSize(ROW_HEIGHT - 2, ROW_HEIGHT - 2)
        icon:SetPoint("LEFT", 6, 0)
        row.cells.icon = icon
        local tabName = Label(row, "GameFontDisableSmall")
        tabName:SetPoint("RIGHT", -6, 0)
        tabName:SetWidth(BANK_COLUMNS.tab - 8)
        row.cells.tab = tabName
        -- Count first (Kay's suggestion): the number sits right next to the item.
        local count = Label(row)
        count:SetPoint("LEFT", 6, 0)
        count:SetWidth(BANK_COLUMNS.count - 14)
        count:SetJustifyH("RIGHT")
        row.cells.count = count
        icon:ClearAllPoints()
        icon:SetPoint("LEFT", count, "RIGHT", 8, 0)
        local name = Label(row)
        name:SetPoint("LEFT", icon, "RIGHT", 6, 0)
        name:SetPoint("RIGHT", tabName, "LEFT", -8, 0)
        row.cells.name = name
        RowHighlight(row)
        ItemRowScripts(row)
    end
    row.link = it.link
    row.cells.icon:SetTexture(it.icon or 134400)   -- 134400: the question-mark icon
    row.cells.name:SetText(it.link or it.name)
    row.cells.count:SetText(it.count)
    row.cells.tab:SetText(ns.Bank.IsBlocked(it.tab) and ("|cff8a8a8a" .. it.tabName .. "|r") or it.tabName)
end

local function InitBankLogRow(row, e)
    if not row.cells then
        row.cells = {}
        local x = 6
        for _, key in ipairs({ "when", "event" }) do
            local fs = Label(row)
            fs:SetPoint("LEFT", x, 0)
            fs:SetWidth(BANK_COLUMNS[key] - 8)
            row.cells[key] = fs
            x = x + BANK_COLUMNS[key]
        end
        local tabName = Label(row, "GameFontDisableSmall")
        tabName:SetPoint("RIGHT", -6, 0)
        tabName:SetWidth(BANK_COLUMNS.tab - 8)
        row.cells.tab = tabName
        local details = Label(row)
        details:SetPoint("LEFT", x, 0)
        details:SetPoint("RIGHT", tabName, "LEFT", -8, 0)
        row.cells.details = details
        RowHighlight(row)
        ItemRowScripts(row)
    end
    row.link = e.item
    local color = (e.kind == "deposit" or e.kind == "depositSummary") and "ff40ff40"
        or (e.kind == "move" and "ffaaaaaa") or "ffffa040"
    row.cells.when:SetText(date("%Y-%m-%d ~%H:00", e.ts))
    row.cells.event:SetText("|c" .. color .. ns.Bank.Label(e) .. "|r")
    row.cells.details:SetText(ns.Bank.Describe(e))
    row.cells.tab:SetText(e.money and "Gold" or ns.Bank.TabName(e.logTab))
end

function UI.RefreshBank()
    if not bankUI.contents then return end
    local bank = ns.Bank.Data()
    local isLog = bankUI.view == "log"
    bankUI.contents:SetShown(not isLog)
    bankUI.log:SetShown(isLog)
    bankUI.category:SetShown(isLog)
    bankUI.viewDD:GenerateMenu()
    bankUI.tabDD:GenerateMenu()
    bankUI.category:GenerateMenu()

    local list
    if isLog then
        list = ns.Bank.LogEntries(bankUI.categoryKey, bankUI.tab, bankUI.text)
        bankUI.logBox:SetDataProvider(CreateDataProvider(list), ScrollBoxConstants.RetainScrollPosition)
        bankUI.count:SetFormattedText("%d transactions", #list)
    else
        list = ns.Bank.Items(bankUI.tab, bankUI.text)
        bankUI.itemBox:SetDataProvider(CreateDataProvider(list), ScrollBoxConstants.RetainScrollPosition)
        bankUI.count:SetFormattedText("%d items", #list)
    end

    if bank and bank.money then
        bankUI.money:SetText(ns.Bank.Money(bank.money) .. "  |cffaaaaaa"
            .. (bank.moneyFrom and ("from " .. bank.moneyFrom .. ", ") or "saved ")
            .. date("%Y-%m-%d %H:%M", bank.moneyTs) .. "|r")
    else
        bankUI.money:SetText("")
    end

    local emptyText
    if not ns.Bank.Enabled() then
        emptyText = "The guild bank isn't available here."
    elseif #list == 0 and not (bank and bank.moneyTs) then
        emptyText = "Open the guild bank once and Guild Gatekeeper saves a copy here, so you can look it up anywhere."
    elseif #list == 0 and not isLog and not next(bank.tabs) then
        emptyText = "No bank tabs you can view yet. The guild's gold is shown above."
    elseif #list == 0 then
        emptyText = (bankUI.text ~= "" or bankUI.tab) and "Nothing matches." or "Nothing here yet."
    end
    bankUI.empty:SetText(emptyText or "")
    bankUI.empty:SetShown(emptyText ~= nil)

    -- Tabs saved by another of the account's characters that this one can't view.
    local blocked = ns.Bank.BlockedTabNames()
    local note = nil
    if #blocked == 1 then
        note = ("This character's rank can't see the \"%s\" tab in the guild bank. It's shown because "
            .. "another of your characters saved it."):format(blocked[1])
    elseif #blocked > 1 then
        note = ("This character's rank can't see these guild bank tabs: %s. They're shown because "
            .. "another of your characters saved them."):format(table.concat(blocked, ", "))
    end
    -- Tabs another officer shared (Bank.lua, B3·14).
    local shared = ns.Bank.SharedTabs()
    if #shared > 0 then
        local parts = {}
        for _, t in ipairs(shared) do
            parts[#parts + 1] = ("%s (%s, %s)"):format(t.name, t.from, date("%m-%d %H:%M", t.ts))
        end
        local line = "Shared by other officers: " .. table.concat(parts, ", ") .. "."
        note = note and (note .. " " .. line) or line
    end
    bankUI.note:SetText(note or "")
    bankUI.note:SetShown(note ~= nil)
    local bottom = note and 30 or 10
    bankUI.contents:SetPoint("BOTTOMRIGHT", -10, bottom)
    bankUI.log:SetPoint("BOTTOMRIGHT", -10, bottom)
end

local function BuildBankPage(page)
    local search = CreateFrame("EditBox", nil, page, "SearchBoxTemplate")
    search:SetSize(180, 20)
    search:SetPoint("LEFT", page, "TOPLEFT", 18, -44)
    search.Instructions:SetText("Search…")
    search:HookScript("OnTextChanged", function(self)
        bankUI.text = self:GetText() or ""
        UI.RefreshBank()
    end)
    Skin("EditBox", search)

    local viewDD = ns.Menu.Dropdown(page)
    viewDD:SetWidth(120)
    viewDD:SetPoint("LEFT", search, "RIGHT", 14, 0)
    viewDD:SetupMenu(function(_, root)
        for _, v in ipairs({ { "contents", "Contents" }, { "log", "Log" } }) do
            root:CreateRadio(v[2], function(key) return bankUI.view == key end,
                function(key) bankUI.view = key UI.RefreshBank() end, v[1])
        end
    end)
    Skin("Dropdown", viewDD)
    bankUI.viewDD = viewDD

    local tabDD = ns.Menu.Dropdown(page)
    tabDD:SetWidth(150)
    tabDD:SetPoint("LEFT", viewDD, "RIGHT", 8, 0)
    tabDD:SetupMenu(function(_, root)
        root:CreateRadio("All tabs", function() return bankUI.tab == nil end,
            function() bankUI.tab = nil UI.RefreshBank() end)
        local bank = ns.Bank.Data()
        for tab = 1, (MAX_GUILDBANK_TABS or 8) do
            local t = bank and bank.tabs[tab]
            if t then
                local label = t.name
                if t.from then label = label .. " |cff8a8a8a(from " .. t.from .. ")|r"
                elseif ns.Bank.IsBlocked(tab) then label = label .. " |cff8a8a8a(not this character)|r" end
                root:CreateRadio(label, function(key) return bankUI.tab == key end,
                    function(key) bankUI.tab = key UI.RefreshBank() end, tab)
            end
        end
    end)
    Skin("Dropdown", tabDD)
    bankUI.tabDD = tabDD

    local category = ns.Menu.Dropdown(page)
    category:SetWidth(150)
    category:SetPoint("LEFT", tabDD, "RIGHT", 8, 0)
    category:SetupMenu(function(_, root)
        for _, c in ipairs(ns.Bank.LOG_CATEGORIES) do
            root:CreateRadio(c.label, function(key) return bankUI.categoryKey == key end,
                function(key) bankUI.categoryKey = key UI.RefreshBank() end, c.key)
        end
    end)
    Skin("Dropdown", category)
    bankUI.category = category

    bankUI.money = Label(page, "GameFontHighlight")
    bankUI.money:SetPoint("RIGHT", page, "TOPRIGHT", -14, -44)
    bankUI.money:SetJustifyH("RIGHT")
    bankUI.count = Label(page, "GameFontNormalSmall")
    bankUI.count:SetPoint("RIGHT", bankUI.money, "LEFT", -16, 0)
    bankUI.count:SetJustifyH("RIGHT")

    bankUI.note = Label(page, "GameFontDisableSmall")
    bankUI.note:SetPoint("BOTTOMLEFT", 16, 12)
    bankUI.note:SetPoint("RIGHT", page, "RIGHT", -16, 0)
    bankUI.note:Hide()

    -- Contents
    local contents = MakeListInset(page)
    local hCount = Label(contents, "GameFontNormalSmall", "Count")
    hCount:SetPoint("TOPLEFT", 10, -6)
    hCount:SetWidth(BANK_COLUMNS.count - 14)
    hCount:SetJustifyH("RIGHT")
    local hItem = Label(contents, "GameFontNormalSmall", "Item")
    hItem:SetPoint("LEFT", hCount, "RIGHT", 8, 0)
    local hTab = Label(contents, "GameFontNormalSmall", "Tab")
    hTab:SetPoint("TOPRIGHT", -30, -6)
    hTab:SetWidth(BANK_COLUMNS.tab - 8)
    bankUI.itemBox = MakeScrollList(contents, InitBankItemRow)
    bankUI.contents = contents

    -- Log
    local log = MakeListInset(page)
    local x = 10
    for _, col in ipairs({ { "when", "When" }, { "event", "Event" } }) do
        local h = Label(log, "GameFontNormalSmall", col[2])
        h:SetPoint("TOPLEFT", x, -6)
        x = x + BANK_COLUMNS[col[1]]
    end
    local hDetails = Label(log, "GameFontNormalSmall", "Details")
    hDetails:SetPoint("TOPLEFT", x, -6)
    local hLogTab = Label(log, "GameFontNormalSmall", "Tab")
    hLogTab:SetPoint("TOPRIGHT", -30, -6)
    hLogTab:SetWidth(BANK_COLUMNS.tab - 8)
    bankUI.logBox = MakeScrollList(log, InitBankLogRow)
    bankUI.log = log

    bankUI.empty = page:CreateFontString(nil, "OVERLAY", "GameFontDisable")
    bankUI.empty:SetPoint("CENTER", contents, "CENTER")
    bankUI.empty:SetWidth(460)
    bankUI.empty:SetJustifyH("CENTER")
    bankUI.empty:SetWordWrap(true)
end

-------------------------------------------------------------------------------
-- Settings page
-------------------------------------------------------------------------------
local settingsUI = {}

function UI.PromptReload()
    StaticPopupDialogs.GUILDGATEKEEPER_RELOAD = StaticPopupDialogs.GUILDGATEKEEPER_RELOAD or {
        text = "Guild Gatekeeper\n\nReload the interface now to apply the theme change?",
        button1 = "Reload", button2 = "Later",
        OnAccept = function() ReloadUI() end,
        timeout = 0, whileDead = true, hideOnEscape = true,
    }
    ns.Menu.Popup("GUILDGATEKEEPER_RELOAD")
end

-- Called whenever a setting changes, from either GG's page or EUI's.
function UI.RefreshSettings()
    if ns.EUIOptions then ns.EUIOptions.Refresh() end
    if not settingsUI.share then return end
    settingsUI.share:SetChecked(ns.Comms.IsSharing())
    settingsUI.inspect:SetChecked(ns.Inspect.IsEnabled())
    settingsUI.scaleDD:GenerateMenu()
    settingsUI.detailDD:GenerateMenu()
    settingsUI.mainDD:GenerateMenu()
    if settingsUI.roleDD then settingsUI.roleDD:GenerateMenu() end
    if ns.Minimap then settingsUI.minimap:SetChecked(ns.Minimap.IsShown()) end
    settingsUI.tooltips:SetChecked(ns.Tooltips.IsEnabled())
    settingsUI.chatMains:SetChecked(ns.ChatMains.IsEnabled())
    settingsUI.guide:SetChecked(not ns.db.settings.hideGuide)
    settingsUI.versionNotice:SetChecked(ns.Version.Enabled())
    local newest = ns.Version.newest
    settingsUI.update:SetText(newest and ("|cff40ff40Update available: %s|r |cff8a8a8a(you have %s)|r"):format(
        newest, ns.version) or ("|cff8a8a8aVersion %s|r"):format(ns.version))
    local hasEUI = (EllesmereUI and EllesmereUI.RegisterSkin) and true or false
    settingsUI.eui:SetChecked(hasEUI and ns.db.settings.useEllesmere ~= false)
    settingsUI.eui:SetEnabled(hasEUI)
    -- Gray the label too (Blizzard's own disabled options look like this);
    -- the unchecked box alone looks clickable.
    settingsUI.eui.Text:SetFontObject(hasEUI and "GameFontHighlight" or "GameFontDisable")
    settingsUI.eui:SetAlpha(hasEUI and 1 or 0.6)
    settingsUI.crest:SetChecked(ns.db.settings.showCrest ~= false)
    settingsUI.euiNote:SetText(hasEUI
        and "Takes effect after a reload. Without it, Guild Gatekeeper uses Blizzard's standard look."
        or "EllesmereUI isn't installed, so Guild Gatekeeper uses Blizzard's standard look.")
    local s = ns.Comms.stats
    local last = s.lastSelfSend and date("%Y-%m-%d %H:%M", s.lastSelfSend) or "not this session"
    settingsUI.status:SetText(("Last shared: %s\nGuild members sharing with you: %d"):format(
        last, ns.Comms.CountReporters()))
end

local function BuildSettingsPage(page)
    local header = Label(page, "GameFontNormalLarge", "Guild data")
    header:SetPoint("TOPLEFT", 20, -44)
    -- This version, or "Update available" when guildmates run a newer one (Version.lua).
    settingsUI.update = Label(page, "GameFontHighlightSmall")
    settingsUI.update:SetPoint("LEFT", header, "RIGHT", 16, -1)

    local share = CreateFrame("CheckButton", nil, page, "UICheckButtonTemplate")
    share:SetSize(24, 24)
    share:SetPoint("TOPLEFT", header, "BOTTOMLEFT", -4, -12)
    share.Text:ClearAllPoints()
    share.Text:SetPoint("LEFT", share, "RIGHT", 4, 0)
    share.Text:SetFontObject("GameFontHighlight")
    share.Text:SetText("Share my character's spec, talents, item level, gear, professions, and recipes")
    share:SetScript("OnClick", function(self)
        ns.Comms.SetSharing(self:GetChecked())
        UI.RefreshSettings()
    end)
    Skin("Checkbox", share)
    settingsUI.share = share

    local about = Label(page, "GameFontDisableSmall",
        "Only guildmates who also run Guild Gatekeeper receive it. Turning this off stops new updates; "
        .. "what you already shared stays with them, marked with the date it was shared. "
        .. "On or off, you still see what other guildmates share.")
    about:SetPoint("TOPLEFT", share, "BOTTOMLEFT", 4, -6)
    about:SetWidth(420)
    about:SetWordWrap(true)

    settingsUI.status = Label(page, "GameFontHighlightSmall")
    settingsUI.status:SetPoint("TOPLEFT", about, "BOTTOMLEFT", 0, -14)
    settingsUI.status:SetWordWrap(true)

    local altsNote = Label(page, "GameFontDisableSmall",
        "Alt links and the Guild Master's alt-linking rank are always kept in sync between Guild Gatekeeper "
        .. "users, because they are guild records rather than personal data.")
    altsNote:SetPoint("TOPLEFT", settingsUI.status, "BOTTOMLEFT", 0, -18)
    altsNote:SetWidth(420)
    altsNote:SetWordWrap(true)

    local inspect = CreateFrame("CheckButton", nil, page, "UICheckButtonTemplate")
    inspect:SetSize(24, 24)
    inspect:SetPoint("TOPLEFT", altsNote, "BOTTOMLEFT", -4, -12)
    inspect.Text:ClearAllPoints()
    inspect.Text:SetPoint("LEFT", inspect, "RIGHT", 4, 0)
    inspect.Text:SetFontObject("GameFontHighlight")
    inspect.Text:SetText("Inspect guildmates I target or group with")
    inspect:SetScript("OnClick", function(self)
        ns.Inspect.SetEnabled(self:GetChecked())
        UI.RefreshSettings()
    end)
    Skin("Checkbox", inspect)
    settingsUI.inspect = inspect
    local inspectNote = Label(page, "GameFontDisableSmall",
        "Fills in spec (retail only), item level, and gear for members who don't share, out of combat. "
        .. "Each member is inspected at most every 30 minutes.")
    inspectNote:SetPoint("TOPLEFT", inspect, "BOTTOMLEFT", 4, -6)
    inspectNote:SetWidth(420)
    inspectNote:SetWordWrap(true)

    -- Declared main: the player's own hint for officers.
    local mainLabel = Label(page, "GameFontHighlight", "My main character:")
    mainLabel:SetPoint("TOPLEFT", inspectNote, "BOTTOMLEFT", 0, -16)
    local mainDD = ns.Menu.Dropdown(page)
    mainDD:SetWidth(200)
    mainDD:SetPoint("LEFT", mainLabel, "RIGHT", 10, 0)
    mainDD:SetDefaultText("Not set")
    mainDD:SetupMenu(function(_, root)
        root:CreateRadio("Not set", function() return ns.Declared.MyMain() == nil end,
            function() ns.Declared.SetMyMain(nil) end)
        for _, c in ipairs(ns.Declared.MyCharacters()) do
            root:CreateRadio(c.name, function(guid) return ns.Declared.MyMain() == guid end,
                function(guid) ns.Declared.SetMyMain(guid) end, c.guid)
        end
    end)
    Skin("Dropdown", mainDD)
    settingsUI.mainDD = mainDD
    local mainNote = Label(page, "GameFontDisableSmall",
        "Shown to guildmates who run Guild Gatekeeper, as a hint for officers; it doesn't change their alt links. "
        .. "Log in once on each of your characters so Guild Gatekeeper knows they're yours.")
    mainNote:SetPoint("TOPLEFT", mainLabel, "BOTTOMLEFT", 0, -12)
    mainNote:SetWidth(420)
    mainNote:SetWordWrap(true)

    -- Planned role, per character (Roles.lua).
    local roleLabel = Label(page, "GameFontHighlight", "My planned role:")
    roleLabel:SetPoint("TOPLEFT", mainNote, "BOTTOMLEFT", 0, -16)
    local roleDD = ns.Menu.Dropdown(page)
    roleDD:SetWidth(160)
    roleDD:SetPoint("LEFT", roleLabel, "RIGHT", 10, 0)
    roleDD:SetupMenu(function(_, root)
        root:CreateRadio("Automatic (from spec)", function() return ns.Roles.MyRole() == nil end,
            function() ns.Roles.SetMyRole(nil) end)
        for _, r in ipairs(ns.Stats.ROLES) do
            root:CreateRadio(r.label, function(key) return ns.Roles.MyRole() == key end,
                function(key) ns.Roles.SetMyRole(key) end, r.key)
        end
    end)
    Skin("Dropdown", roleDD)
    -- Explained in a tooltip: the left column has no room for another note.
    roleDD:HookScript("OnEnter", function(self)
        GameTooltip:SetOwner(self, "ANCHOR_RIGHT")
        GameTooltip:SetText("My planned role", 1, 1, 1)
        GameTooltip:AddLine("For this character, instead of guessing from your spec. Guildmates who run "
            .. "Guild Gatekeeper see it in the Role column and charts. An officer's choice for you comes first.",
            nil, nil, nil, true)
        GameTooltip:Show()
    end)
    roleDD:HookScript("OnLeave", GameTooltip_Hide)
    settingsUI.roleDD = roleDD

    local bugHeader = Label(page, "GameFontNormalLarge", "Problems?")
    bugHeader:SetPoint("TOPLEFT", roleLabel, "BOTTOMLEFT", 0, -28)
    local bug = Button(page, "Report a bug…", 130, function() UI.ShowBugReport() end)
    bug:SetPoint("TOPLEFT", bugHeader, "BOTTOMLEFT", -2, -12)
    local news = Button(page, "What's new…", 110, function() UI.ShowWhatsNew(ns.WhatsNew.Current(ns.version)) end)
    news:SetPoint("LEFT", bug, "RIGHT", 8, 0)
    local bugNote = Label(page, "GameFontDisableSmall",
        "Gathers your version, client, and any recent Guild Gatekeeper errors to paste into a report. Also: /gg bug")
    bugNote:SetPoint("TOPLEFT", bug, "BOTTOMLEFT", 2, -6)
    bugNote:SetWidth(420)
    bugNote:SetWordWrap(true)

    -- Appearance
    -- Right column: Appearance and Window.
    local appearance = Label(page, "GameFontNormalLarge", "Appearance")
    appearance:SetPoint("TOPLEFT", page, "TOPLEFT", 480, -44)
    local eui = CreateFrame("CheckButton", nil, page, "UICheckButtonTemplate")
    eui:SetSize(24, 24)
    eui:SetPoint("TOPLEFT", appearance, "BOTTOMLEFT", -4, -12)
    eui.Text:ClearAllPoints()
    eui.Text:SetPoint("LEFT", eui, "RIGHT", 4, 0)
    eui.Text:SetFontObject("GameFontHighlight")
    eui.Text:SetText("Use the EllesmereUI theme")
    eui:SetScript("OnClick", function(self)
        ns.db.settings.useEllesmere = self:GetChecked() and true or false
        UI.PromptReload()
        if ns.EUIOptions then ns.EUIOptions.Refresh() end
    end)
    Skin("Checkbox", eui)
    settingsUI.eui = eui
    settingsUI.euiNote = Label(page, "GameFontDisableSmall")
    settingsUI.euiNote:SetPoint("TOPLEFT", eui, "BOTTOMLEFT", 4, -6)
    settingsUI.euiNote:SetWidth(380)
    settingsUI.euiNote:SetWordWrap(true)

    local crest = CreateFrame("CheckButton", nil, page, "UICheckButtonTemplate")
    crest:SetSize(24, 24)
    crest:SetPoint("TOPLEFT", settingsUI.euiNote, "BOTTOMLEFT", -4, -12)
    crest.Text:ClearAllPoints()
    crest.Text:SetPoint("LEFT", crest, "RIGHT", 4, 0)
    crest.Text:SetFontObject("GameFontHighlight")
    crest.Text:SetText("Show the guild crest in the sidebar")
    crest:SetScript("OnClick", function(self)
        ns.db.settings.showCrest = self:GetChecked() and true or false
        UI.RefreshGuildHeader()
        if ns.EUIOptions then ns.EUIOptions.Refresh() end
    end)
    Skin("Checkbox", crest)
    settingsUI.crest = crest
    local crestNote = Label(page, "GameFontDisableSmall",
        "Guilds that haven't designed a crest never show one.")
    crestNote:SetPoint("TOPLEFT", crest, "BOTTOMLEFT", 4, -6)

    local mini = CreateFrame("CheckButton", nil, page, "UICheckButtonTemplate")
    mini:SetSize(24, 24)
    mini:SetPoint("TOPLEFT", crestNote, "BOTTOMLEFT", -4, -12)
    mini.Text:ClearAllPoints()
    mini.Text:SetPoint("LEFT", mini, "RIGHT", 4, 0)
    mini.Text:SetFontObject("GameFontHighlight")
    mini.Text:SetText("Show the minimap button")
    mini:SetScript("OnClick", function(self) ns.Minimap.SetShown(self:GetChecked()) end)
    Skin("Checkbox", mini)
    settingsUI.minimap = mini

    local tips = CreateFrame("CheckButton", nil, page, "UICheckButtonTemplate")
    tips:SetSize(24, 24)
    tips:SetPoint("TOPLEFT", mini, "BOTTOMLEFT", 0, -8)
    tips.Text:ClearAllPoints()
    tips.Text:SetPoint("LEFT", tips, "RIGHT", 4, 0)
    tips.Text:SetFontObject("GameFontHighlight")
    tips.Text:SetText("Add rank and main/alt to guildmates' tooltips")
    tips:SetScript("OnClick", function(self)
        ns.Tooltips.SetEnabled(self:GetChecked())
        if ns.EUIOptions then ns.EUIOptions.Refresh() end
    end)
    Skin("Checkbox", tips)
    settingsUI.tooltips = tips

    local chat = CreateFrame("CheckButton", nil, page, "UICheckButtonTemplate")
    chat:SetSize(24, 24)
    chat:SetPoint("TOPLEFT", tips, "BOTTOMLEFT", 0, -8)
    chat.Text:ClearAllPoints()
    chat.Text:SetPoint("LEFT", chat, "RIGHT", 4, 0)
    chat.Text:SetFontObject("GameFontHighlight")
    chat.Text:SetText("Show mains' names in guild chat")
    chat:SetScript("OnClick", function(self)
        ns.ChatMains.SetEnabled(self:GetChecked())
        if ns.EUIOptions then ns.EUIOptions.Refresh() end
    end)
    chat:SetScript("OnEnter", function(self)
        GameTooltip:SetOwner(self, "ANCHOR_RIGHT")
        GameTooltip:SetText("Show mains' names in guild chat", 1, 1, 1)
        GameTooltip:AddLine("A message from an alt starts with its main's name in gray, for example "
            .. "\"[Alty]: (Desertdwarf) hi\". Guild and officer chat; only you see it.", nil, nil, nil, true)
        GameTooltip:Show()
    end)
    chat:SetScript("OnLeave", GameTooltip_Hide)
    Skin("Checkbox", chat)
    settingsUI.chatMains = chat

    local guide = CreateFrame("CheckButton", nil, page, "UICheckButtonTemplate")
    guide:SetSize(24, 24)
    guide:SetPoint("TOPLEFT", chat, "BOTTOMLEFT", 0, -8)
    guide.Text:ClearAllPoints()
    guide.Text:SetPoint("LEFT", guide, "RIGHT", 4, 0)
    guide.Text:SetFontObject("GameFontHighlight")
    guide.Text:SetText("Show the Getting started page")
    guide:SetScript("OnClick", function(self) UI.SetGuideHidden(not self:GetChecked()) end)
    Skin("Checkbox", guide)
    settingsUI.guide = guide

    local newer = CreateFrame("CheckButton", nil, page, "UICheckButtonTemplate")
    newer:SetSize(24, 24)
    newer:SetPoint("TOPLEFT", guide, "BOTTOMLEFT", 0, -8)
    newer.Text:ClearAllPoints()
    newer.Text:SetPoint("LEFT", newer, "RIGHT", 4, 0)
    newer.Text:SetFontObject("GameFontHighlight")
    newer.Text:SetText("Tell me when a newer version is out")
    newer:SetScript("OnClick", function(self) ns.Version.SetEnabled(self:GetChecked()) end)
    newer:SetScript("OnEnter", function(self)
        GameTooltip:SetOwner(self, "ANCHOR_RIGHT")
        GameTooltip:SetText("Tell me when a newer version is out", 1, 1, 1)
        GameTooltip:AddLine("One line in chat per session when guildmates run a newer Guild Gatekeeper "
            .. "than you. It only knows once someone in the guild has updated.", nil, nil, nil, true)
        GameTooltip:Show()
    end)
    newer:SetScript("OnLeave", GameTooltip_Hide)
    Skin("Checkbox", newer)
    settingsUI.versionNotice = newer

    local windowHeader = Label(page, "GameFontNormalLarge", "Window")
    windowHeader:SetPoint("TOPLEFT", newer, "BOTTOMLEFT", 4, -28)
    local scaleLabel = Label(page, "GameFontHighlight", "Window size:")
    scaleLabel:SetPoint("TOPLEFT", windowHeader, "BOTTOMLEFT", 0, -16)
    local scaleDD = ns.Menu.Dropdown(page)
    scaleDD:SetWidth(110)
    scaleDD:SetPoint("LEFT", scaleLabel, "RIGHT", 10, 0)
    scaleDD:SetupMenu(function(_, root)
        for _, pct in ipairs(UI.SCALES) do
            root:CreateRadio(pct .. "%", function(v) return UI.GetScale() == v end,
                function(v) UI.SetScale(v) end, pct)
        end
    end)
    Skin("Dropdown", scaleDD)
    settingsUI.scaleDD = scaleDD
    local detailLabel = Label(page, "GameFontHighlight", "Member details:")
    detailLabel:SetPoint("LEFT", scaleDD, "RIGHT", 20, 0)
    local detailDD = ns.Menu.Dropdown(page)
    detailDD:SetWidth(170)
    detailDD:SetPoint("LEFT", detailLabel, "RIGHT", 10, 0)
    detailDD:SetupMenu(function(_, root)
        root:CreateRadio("Inside the window", function() return not UI.DetailBeside() end,
            function() UI.SetDetailBeside(false) end)
        root:CreateRadio("Beside the window", function() return UI.DetailBeside() end,
            function() UI.SetDetailBeside(true) end)
    end)
    Skin("Dropdown", detailDD)
    settingsUI.detailDD = detailDD
    local scaleNote = Label(page, "GameFontDisableSmall", "The whole window, text included. Shortcut: Ctrl + scroll over it.")
    scaleNote:SetPoint("TOPLEFT", scaleLabel, "BOTTOMLEFT", 0, -12)

    local reset = Button(page, "Reset window size and position", 230, function() UI.ResetWindow() end)
    reset:SetPoint("TOPLEFT", scaleNote, "BOTTOMLEFT", -2, -16)
    local resetNote = Label(page, "GameFontDisableSmall", "Centers the window at its default size. Also: /gg reset")
    resetNote:SetPoint("TOPLEFT", reset, "BOTTOMLEFT", 2, -6)
end

-------------------------------------------------------------------------------
-- Link alt dialog (insecure; built on first use)
-------------------------------------------------------------------------------
local linkDialog

local function LinkCandidates()
    local d = linkDialog
    local main = ns.Alts.MainOf(d.targetGUID) or d.targetGUID
    local text = strtrim(d.search:GetText() or ""):lower()
    local out = {}
    for _, e in ipairs(ns.Roster.members) do
        if e.guid ~= main and e.mainGUID ~= main
            and (text == "" or e.name:lower():find(text, 1, true)) then
            out[#out + 1] = e
        end
    end
    return out
end

local function RefreshLinkDialog()
    local d = linkDialog
    if not (d and d:IsShown()) then return end
    local target = ns.Roster.byGUID[d.targetGUID]
    if not target then d:Hide() return end
    d.scrollBox:SetDataProvider(CreateDataProvider(LinkCandidates()), ScrollBoxConstants.RetainScrollPosition)
    d.link:SetEnabled(d.choiceGUID ~= nil and ns.Alts.CanLink())
end

local function InitLinkRow(row, e)
    if not row.label then
        row.label = Label(row)
        row.label:SetPoint("LEFT", 6, 0)
        row.label:SetPoint("RIGHT", -6, 0)
        local hl = row:CreateTexture(nil, "HIGHLIGHT")
        hl:SetAllPoints()
        hl:SetColorTexture(1, 1, 1, 0.08)
        row.selectedTex = row:CreateTexture(nil, "BACKGROUND")
        row.selectedTex:SetAllPoints()
        row.selectedTex:SetColorTexture(0.3, 0.6, 1, 0.25)
        row:SetScript("OnClick", function(self)
            linkDialog.choiceGUID = self.entry.guid
            RefreshLinkDialog()
        end)
    end
    row.entry = e
    local extra = e.mainGUID and ("  |cff8a8a8a(alt of " .. (e.mainName or "?") .. ")|r") or ""
    row.label:SetText(ClassColored(e.name, e.classFile) .. "  |cffaaaaaa" .. (e.level or "?")
        .. " · " .. e.rankName .. "|r" .. extra)
    row.selectedTex:SetShown(e.guid == linkDialog.choiceGUID)
end

local function BuildLinkDialog()
    local d = CreateFrame("Frame", "GuildGatekeeperLinkDialog", UIParent, "ButtonFrameTemplate")
    ButtonFrameTemplate_HidePortrait(d)
    d.Inset:Hide()
    d:SetSize(380, 460)
    d:SetPoint("CENTER")
    d:SetFrameStrata("DIALOG")
    d:SetToplevel(true)
    d:SetClampedToScreen(true)
    d:SetMovable(true)
    d:EnableMouse(true)
    d:RegisterForDrag("LeftButton")
    d:SetScript("OnDragStart", d.StartMoving)
    d:SetScript("OnDragStop", d.StopMovingOrSizing)
    d:SetScript("OnHide", function(self) self.choiceGUID = nil end)
    table.insert(UISpecialFrames, "GuildGatekeeperLinkDialog")
    linkDialog = d

    d.prompt = Label(d, "GameFontHighlightSmall")
    d.prompt:SetPoint("TOPLEFT", 16, -34)
    d.prompt:SetPoint("RIGHT", -16, 0)
    d.prompt:SetWordWrap(true)

    d.search = CreateFrame("EditBox", nil, d, "SearchBoxTemplate")
    d.search:SetSize(330, 20)
    d.search:SetPoint("TOPLEFT", 22, -74)
    d.search.Instructions:SetText("Search guild members")
    d.search:HookScript("OnTextChanged", RefreshLinkDialog)

    local inset = CreateFrame("Frame", nil, d, "InsetFrameTemplate")
    inset:SetPoint("TOPLEFT", 12, -100)
    inset:SetPoint("BOTTOMRIGHT", -12, 44)
    d.scrollBox = CreateFrame("Frame", nil, inset, "WowScrollBoxList")
    d.scrollBox:SetPoint("TOPLEFT", 4, -4)
    d.scrollBox:SetPoint("BOTTOMRIGHT", -22, 4)
    local bar = CreateFrame("EventFrame", nil, inset, "MinimalScrollBar")
    bar:SetPoint("TOPLEFT", d.scrollBox, "TOPRIGHT", 6, 0)
    bar:SetPoint("BOTTOMLEFT", d.scrollBox, "BOTTOMRIGHT", 6, 0)
    local view = CreateScrollBoxListLinearView()
    view:SetElementExtent(ROW_HEIGHT)
    view:SetElementInitializer("Button", InitLinkRow)
    ScrollUtil.InitScrollBoxListWithScrollBar(d.scrollBox, bar, view)

    d.cancel = Button(d, CANCEL or "Cancel", 90, function() d:Hide() end)
    d.cancel:SetPoint("BOTTOMRIGHT", -12, 12)
    d.link = Button(d, "Link", 90, function()
        local ok, err = ns.Alts.Link(d.choiceGUID, d.targetGUID)
        if ok then d:Hide() elseif err then ns.Print(err) end
    end)
    d.link:SetPoint("RIGHT", d.cancel, "LEFT", -8, 0)

    Skin("Shell", d)
    Skin("CloseButton", d.CloseButton)
    Skin("Inset", inset)
    Skin("EditBox", d.search)
    Skin("ScrollBar", bar)
end

function UI.OpenLinkDialog(target)
    if not target then return end
    if not linkDialog then BuildLinkDialog() end
    local d = linkDialog
    d.targetGUID, d.choiceGUID = target.guid, nil
    local title = "Link an alt to " .. target.name
    if d.SetTitle then d:SetTitle(title) elseif d.TitleContainer then d.TitleContainer.TitleText:SetText(title) end
    local main = target.mainGUID and ns.Roster.byGUID[target.mainGUID]
    if main then
        d.prompt:SetText(("Pick the character to link. %s is an alt of %s, so it joins %s's group."):format(
            target.name, main.name, main.name))
    else
        d.prompt:SetText(("Pick the character to link as an alt of %s."):format(target.name))
    end
    d.search:SetText("")
    d:Show()
    RefreshLinkDialog()
end

-------------------------------------------------------------------------------
-- Remove dialog. Holds a secure button (Secure.CreateMacroButton) that runs
-- Blizzard's /gremove. Frames holding protected buttons can't be shown,
-- hidden, or moved in combat, so the dialog closes as combat starts and
-- can't open during it. Blizzard reports the result in chat, and the guild
-- event log (Audit log page) records it. Inviting goes through Blizzard's own
-- Invite Member button instead (Secure.CreateInviteButton).
-------------------------------------------------------------------------------
local removeDialog

local function BuildActionDialog(name, title, height)
    local d = CreateFrame("Frame", name, UIParent, "ButtonFrameTemplate")
    ButtonFrameTemplate_HidePortrait(d)
    d.Inset:Hide()
    d:SetSize(360, height)
    d:SetPoint("CENTER", 0, 120)
    d:SetFrameStrata("DIALOG")
    d:SetToplevel(true)
    d:SetClampedToScreen(true)
    d:SetMovable(true)
    d:EnableMouse(true)
    d:RegisterForDrag("LeftButton")
    d:SetScript("OnDragStart", function(self) if not InCombatLockdown() then self:StartMoving() end end)
    d:SetScript("OnDragStop", d.StopMovingOrSizing)
    if d.SetTitle then d:SetTitle(title) elseif d.TitleContainer then d.TitleContainer.TitleText:SetText(title) end
    d:Hide()

    d.prompt = Label(d, "GameFontHighlight")
    d.prompt:SetPoint("TOPLEFT", 16, -36)
    d.prompt:SetPoint("RIGHT", -16, 0)
    d.prompt:SetWordWrap(true)

    d.cancel = Button(d, CANCEL or "Cancel", 90, function() d:Hide() end)
    d.cancel:SetPoint("BOTTOMRIGHT", -12, 12)

    Skin("Shell", d)
    Skin("CloseButton", d.CloseButton)
    return d
end

-------------------------------------------------------------------------------
-- Export: the roster list as shown (its filters, search, sort, and columns),
-- as text to copy into Discord or a spreadsheet (Export.lua formats it).
-------------------------------------------------------------------------------
local exportDialog

local function ExportColumns()
    local cols = { { key = "name", label = "Name" } }
    for _, col in ipairs(MovableColumns()) do
        if ColumnShown(col) then cols[#cols + 1] = { key = col.key, label = col.label } end
    end
    return cols
end

-- A window with read-only text to copy (Ctrl+C): the export and /gg bug.
local function SetCopyText(d, text)
    d.text = text
    d.edit:SetText(text)
    d.edit:SetCursorPosition(0)
    d.edit:HighlightText()
    d.edit:SetFocus()
end

local function BuildCopyDialog(name, title, bottomSpace)
    local d = BuildActionDialog(name, title, 440)
    d:SetWidth(640)
    d.cancel:SetText(CLOSE or "Close")
    local box = CreateFrame("Frame", nil, d, "InsetFrameTemplate")
    Skin("Inset", box)
    box:SetPoint("TOPLEFT", 12, -62)
    box:SetPoint("BOTTOMRIGHT", -12, bottomSpace or 46)
    local scroll = CreateFrame("ScrollFrame", nil, box, "UIPanelScrollFrameTemplate")
    scroll:SetPoint("TOPLEFT", 8, -6)
    scroll:SetPoint("BOTTOMRIGHT", -28, 6)
    local edit = CreateFrame("EditBox", nil, scroll)
    edit:SetMultiLine(true)
    edit:SetAutoFocus(false)
    edit:SetFontObject(ChatFontNormal or GameFontHighlightSmall)
    edit:SetWidth(570)
    edit:SetScript("OnEscapePressed", function() d:Hide() end)
    -- Read-only: typing puts the text back.
    edit:SetScript("OnTextChanged", function(self, userInput)
        if userInput and d.text then self:SetText(d.text); self:HighlightText() end
    end)
    edit:SetScript("OnMouseUp", function(self) self:HighlightText() end)
    scroll:SetScrollChild(edit)
    box:EnableMouse(true)
    box:SetScript("OnMouseDown", function() edit:SetFocus(); edit:HighlightText() end)
    d.edit = edit
    d.SetCopyText = SetCopyText
    return d
end

local function FillExport()
    local d = exportDialog
    local fmt = ns.db.settings.exportFormat or "table"
    local text, n = ns.Export.Build(roster.shown or {}, ExportColumns(), CellText, fmt)
    d:SetCopyText(text)
    local note = fmt == "table" and "  Discord allows 2,000 characters per message (more with Nitro)." or ""
    d.prompt:SetText(("%d member%s, with the columns the roster shows. Press Ctrl+C to copy.%s"):format(
        n, n == 1 and "" or "s", note))
    d.format:GenerateMenu()
end

local function BuildExportDialog()
    local d = BuildCopyDialog("GuildGatekeeperExportDialog", "Export the roster")

    d.format = ns.Menu.Dropdown(d)
    d.format:SetWidth(170)
    d.format:SetPoint("BOTTOMLEFT", 14, 14)
    d.format:SetupMenu(function(_, root)
        for _, f in ipairs(ns.Export.FORMATS) do
            root:CreateRadio(f.label,
                function(key) return (ns.db.settings.exportFormat or "table") == key end,
                function(key) ns.db.settings.exportFormat = key ~= "table" and key or nil; FillExport() end, f.key)
        end
    end)
    Skin("Dropdown", d.format)

    exportDialog = d
end

function UI.ExportShown()
    if not frame then return end
    if not exportDialog then BuildExportDialog() end
    exportDialog:Show()
    FillExport()
end

-- /gg bug: details to paste into a bug report (BugReport.lua gathers them).
local bugDialog
-------------------------------------------------------------------------------
-- What's new: the changelog since the version this account last ran
-- (WhatsNew.lua decides what to show; /gg new and Settings reopen it).
-------------------------------------------------------------------------------
local whatsNewDialog
-- `from`: the version the player updated from (shown at login only).
function UI.ShowWhatsNew(entries, from)
    if not whatsNewDialog then
        local d = BuildActionDialog("GuildGatekeeperWhatsNewDialog", "Guild Gatekeeper: What's new", 460)
        d:SetWidth(560)
        d.cancel:SetText(CLOSE or "Close")
        d.prompt:SetText("")
        local box = CreateFrame("Frame", nil, d, "InsetFrameTemplate")
        Skin("Inset", box)
        box:SetPoint("TOPLEFT", 12, -34)
        box:SetPoint("BOTTOMRIGHT", -12, 44)
        -- Same thin scroll bar as the roster lists (the old UIPanelScrollFrame
        -- bar draws without its track on these clients). Hidden when it all fits.
        local scroll = CreateFrame("Frame", nil, box, "WowScrollBox")
        scroll:SetPoint("TOPLEFT", 10, -8)
        scroll:SetPoint("BOTTOMRIGHT", -22, 8)
        local bar = CreateFrame("EventFrame", nil, box, "MinimalScrollBar")
        bar:SetPoint("TOPLEFT", scroll, "TOPRIGHT", 6, 0)
        bar:SetPoint("BOTTOMLEFT", scroll, "BOTTOMRIGHT", 6, 0)
        local child = CreateFrame("Frame", nil, scroll)
        child:SetSize(490, 10)
        child.scrollable = true          -- picked up by the linear view as the scrolled content
        local view = CreateScrollBoxLinearView()
        view:SetPanExtent(40)
        ScrollUtil.InitScrollBoxWithScrollBar(scroll, bar, view)
        Skin("ScrollBar", bar)
        d.bar = bar
        d.strings = {}
        d.child, d.scroll = child, scroll
        table.insert(UISpecialFrames, "GuildGatekeeperWhatsNewDialog")   -- Esc closes it
        whatsNewDialog = d
    end
    local d = whatsNewDialog
    -- One font string per heading and bullet, so wrapped lines keep their
    -- indent and bullets get room between them. The "Feature name:" that
    -- starts most bullets is picked out so the list is easy to scan.
    local WIDTH, INDENT = 480, 16
    local used = 0
    local function Str(template)
        used = used + 1
        local fs = d.strings[used]
        if not fs then
            fs = d.child:CreateFontString(nil, "ARTWORK")
            fs:SetJustifyH("LEFT")
            fs:SetJustifyV("TOP")
            fs:SetWordWrap(true)
            d.strings[used] = fs
        end
        fs:SetFontObject(template)
        fs:SetSpacing(template == "GameFontHighlight" and 3 or 0)
        fs:ClearAllPoints()
        fs:Show()
        return fs
    end
    local y = 0
    local function Place(fs, x, width, text)
        fs:SetWidth(width)
        fs:SetText(text)
        fs:SetPoint("TOPLEFT", d.child, "TOPLEFT", x, -y)
        return fs:GetStringHeight()
    end
    entries = entries or {}
    if from and #entries > 0 then
        y = y + Place(Str("GameFontDisable"), 0, WIDTH, ("Updated from %s to %s"):format(from, ns.version)) + 14
    end
    for i, e in ipairs(entries) do
        if i > 1 then y = y + 18 end
        local head = "|cffffd100" .. e.version .. "|r"
            .. (e.date ~= "" and ("   |cff8a8a8a" .. e.date .. "|r") or "")
        y = y + Place(Str("GameFontNormalLarge"), 0, WIDTH, head) + 8
        for _, line in ipairs(e.lines) do
            local lead, rest = ns.WhatsNew.Lead(line)
            local text = lead and ("|cffffd100" .. lead .. ":|r " .. rest) or line
            Place(Str("GameFontNormal"), 2, INDENT, "|cffffd100•|r")
            y = y + Place(Str("GameFontHighlight"), INDENT, WIDTH - INDENT, text) + 8
        end
    end
    if #entries == 0 then
        y = y + Place(Str("GameFontHighlight"), 0, WIDTH, "Nothing new to show.")
    end
    for j = used + 1, #d.strings do d.strings[j]:Hide() end
    d.child:SetHeight(y + 4)
    d:Show()
    d.scroll:FullUpdate(ScrollBoxConstants.UpdateImmediately)
    d.scroll:ScrollToBegin(true)
    d.bar:SetShown(d.scroll:HasScrollableExtent())
end

-------------------------------------------------------------------------------
-- Gear window (B2·8): a member's equipped items laid out like the character
-- sheet. Data and rules are in Gear.lua. Follows the roster selection while
-- open. Hover an item for the game's tooltip; shift-click links it.
-------------------------------------------------------------------------------
do
    local GEAR_W, GEAR_H = 620, 548
    local SLOT, ROW, TEXT_W, BOTTOM_TEXT_W = 38, 44, 210, 140
    local gearDialog
    local gearEntryGUID
    local gearLoading = false

    local function SlotLabel(token, slot)
        return _G[token] or ("Slot " .. slot)
    end

    local function MakeSlot(parent, s, side)
        local slot, token = s[1], s[2]
        local b = CreateFrame("Button", nil, parent)
        b:SetSize(SLOT, SLOT)
        b.slot, b.token = slot, token
        local ok, _, emptyTex = pcall(GetInventorySlotInfo, token)
        b.emptyTex = ok and emptyTex or nil
        b.icon = b:CreateTexture(nil, "ARTWORK")
        b.icon:SetAllPoints()
        b.border = b:CreateTexture(nil, "OVERLAY")
        b.border:SetAllPoints()
        b.border:SetTexture("Interface\\Common\\WhiteIconFrame")
        b.name = Label(parent, "GameFontHighlightSmall")
        b.info = Label(parent, "GameFontDisableSmall")
        local w = side == "bottom" and BOTTOM_TEXT_W or TEXT_W
        b.name:SetWidth(w)
        b.info:SetWidth(w)
        if side == "right" then
            b.name:SetJustifyH("RIGHT")
            b.info:SetJustifyH("RIGHT")
            b.name:SetPoint("TOPRIGHT", b, "TOPLEFT", -8, -4)
        else
            b.name:SetPoint("TOPLEFT", b, "TOPRIGHT", 8, -4)
        end
        b.info:SetPoint(side == "right" and "TOPRIGHT" or "TOPLEFT", b.name,
            side == "right" and "BOTTOMRIGHT" or "BOTTOMLEFT", 0, -3)
        b:RegisterForClicks("LeftButtonUp")
        b:SetScript("OnEnter", function(self)
            GameTooltip:SetOwner(self, "ANCHOR_RIGHT")
            if self.link then
                GameTooltip:SetHyperlink(self.link)
            elseif self.id then
                GameTooltip:SetItemByID(self.id)
            else
                GameTooltip:SetText(SlotLabel(self.token, self.slot), 1, 1, 1)
                GameTooltip:AddLine("Empty", 0.6, 0.6, 0.6)
            end
            GameTooltip:Show()
        end)
        b:SetScript("OnLeave", GameTooltip_Hide)
        b:SetScript("OnClick", function(self)
            if not (self.id and IsModifiedClick("CHATLINK")) then return end
            local link = self.link
            if not link then
                local _, l = C_Item.GetItemInfo(self.id)
                link = l
            end
            -- ChatEdit_InsertLink is only a deprecation fallback on both clients.
            local insert = (ChatFrameUtil and ChatFrameUtil.InsertLink) or ChatEdit_InsertLink
            if link and insert then insert(link) end
        end)
        return b
    end

    local function BuildGearDialog()
        local d = BuildActionDialog("GuildGatekeeperGearDialog", "Gear", GEAR_H)
        d:SetWidth(GEAR_W)
        d.cancel:SetText(CLOSE or "Close")
        d.prompt:Hide()
        d.who = Label(d, "GameFontNormalLarge")
        d.who:SetPoint("TOPLEFT", 18, -34)
        d.sub = Label(d, "GameFontHighlightSmall")
        d.sub:SetPoint("TOPLEFT", d.who, "BOTTOMLEFT", 0, -5)
        d.avg = Label(d, "GameFontNormalLarge")
        d.avg:SetPoint("TOPRIGHT", -18, -34)
        d.avg:SetJustifyH("RIGHT")
        d.source = Label(d, "GameFontDisableSmall")
        d.source:SetPoint("TOPRIGHT", d.avg, "BOTTOMRIGHT", 0, -5)
        d.source:SetJustifyH("RIGHT")
        d.slots = {}
        local top = -92
        for i, s in ipairs(ns.Gear.LEFT) do
            local b = MakeSlot(d, s, "left")
            b:SetPoint("TOPLEFT", 16, top - (i - 1) * ROW)
            d.slots[s[1]] = b
        end
        for i, s in ipairs(ns.Gear.RIGHT) do
            local b = MakeSlot(d, s, "right")
            b:SetPoint("TOPRIGHT", -16, top - (i - 1) * ROW)
            d.slots[s[1]] = b
        end
        d.bottomY = top - 8 * ROW - 8
        d.bottom = {}
        for _, s in ipairs(ns.Gear.BOTTOM) do
            local b = MakeSlot(d, s, "bottom")
            d.slots[s[1]] = b
            d.bottom[#d.bottom + 1] = b
        end
        d.enchants = Label(d, "GameFontHighlightSmall")
        d.enchants:SetPoint("BOTTOMLEFT", 18, 18)
        d.enchants:SetPoint("RIGHT", d.cancel, "LEFT", -12, 0)
        d.enchants:SetWordWrap(true)
        d.enchants:SetMaxLines(2)
        table.insert(UISpecialFrames, "GuildGatekeeperGearDialog")   -- Esc closes it
        gearDialog = d
    end

    -- Main hand, off hand, and (Forever) ranged, centered under the columns.
    local function LayoutBottom(d, showRanged)
        local shown = {}
        for _, b in ipairs(d.bottom) do
            local on = b.slot ~= 18 or showRanged
            b:SetShown(on)
            b.name:SetShown(on)
            b.info:SetShown(on)
            if on then shown[#shown + 1] = b end
        end
        local cell, gap = SLOT + 8 + BOTTOM_TEXT_W, 12
        local x = (GEAR_W - (#shown * cell + (#shown - 1) * gap)) / 2
        for i, b in ipairs(shown) do
            b:ClearAllPoints()
            b:SetPoint("TOPLEFT", x + (i - 1) * (cell + gap), d.bottomY)
        end
    end

    local function FillSlot(b, g, forever, checkEnchants)
        local id = g and g.items[b.slot]
        local link = id and g.links and g.links[b.slot] or nil
        b.id, b.link = id, link
        if not id then
            b.icon:SetTexture(b.emptyTex or 136528)
            b.icon:SetDesaturated(true)
            b.icon:SetAlpha(0.5)
            b.border:Hide()
            b.name:SetText("|cff6a6a6a" .. SlotLabel(b.token, b.slot) .. "|r")
            b.info:SetText("")
            return
        end
        local name, _, quality, _, _, _, _, _, _, icon = C_Item.GetItemInfo(link or id)
        if not icon and C_Item.GetItemIconByID then icon = C_Item.GetItemIconByID(id) end
        b.icon:SetTexture(icon or 134400)
        b.icon:SetDesaturated(false)
        b.icon:SetAlpha(1)
        local c = ITEM_QUALITY_COLORS and ITEM_QUALITY_COLORS[quality or 1]
        if c and quality and quality > 1 then
            b.border:SetVertexColor(c.r, c.g, c.b)
            b.border:Show()
        else
            b.border:Hide()
        end
        if not name then
            gearLoading = true
            if C_Item.RequestLoadItemDataByID then C_Item.RequestLoadItemDataByID(id) end
            b.name:SetText("|cff8a8a8aloading…|r")
        else
            b.name:SetText(c and c.hex and (c.hex .. name .. "|r") or name)
        end
        local parts = {}
        local lvl = ns.Gear.ItemLevel(id, link, forever)
        if lvl then parts[#parts + 1] = "item level " .. lvl end
        if checkEnchants and ns.Gear.ENCHANT_SLOTS[b.slot] then
            local enchant = ns.Gear.EnchantID(link)   -- nil: no link, so unknown
            if enchant == 0 then
                parts[#parts + 1] = "|cffff5555no enchant|r"
            elseif enchant then
                parts[#parts + 1] = "|cff40ff40enchanted|r"
            end
        end
        b.info:SetText(table.concat(parts, " · "))
    end

    local function SlotNames(slots)
        local names = {}
        for _, slot in ipairs(slots) do
            local token
            for _, s in ipairs(ns.Gear.SLOTS) do if s[1] == slot then token = s[2] end end
            names[#names + 1] = SlotLabel(token, slot)
        end
        return table.concat(names, ", ")
    end

    local function FillGear(e)
        local d = gearDialog
        gearEntryGUID = e and e.guid
        gearLoading = false
        local g = ns.Gear.Of(e)
        local forever = ns.Gear.IsForever()
        d.who:SetText(e and ClassColored(e.name, e.classFile) or "")
        d.sub:SetText(e and ("Level %s %s"):format(e.level or "?", e.className or "") or "")
        local avg, estimated = ns.Gear.Average(g, forever)
        d.avg:SetText(avg and ("Item level %s%d"):format(estimated and "~" or "", avg) or "")
        if not g then
            d.source:SetText("")
        elseif g.source == "Yours" then
            d.source:SetText("Your character, right now")
        else
            d.source:SetText(g.source .. (g.ts and (" " .. date("%Y-%m-%d %H:%M", g.ts)) or ""))
        end
        local missing, unknown = nil, 0
        if g then missing, unknown = ns.Gear.MissingEnchants(g.items, g.links, forever) end
        for _, b in pairs(d.slots) do FillSlot(b, g, forever, missing ~= nil) end
        LayoutBottom(d, forever or (g and g.items[18] ~= nil))
        if not g then
            d.enchants:SetText("|cff8a8a8aNo gear known for this member yet: they don't share it, and Guild "
                .. "Gatekeeper hasn't inspected them.|r")
        elseif forever then
            d.enchants:SetText("")
        elseif not missing then
            d.enchants:SetText("|cff8a8a8aEnchants unknown: shared gear lists the items only. Inspecting them "
                .. "(target them with inspecting on) shows enchants.|r")
        elseif #missing > 0 then
            d.enchants:SetText("|cffff5555Missing enchants:|r " .. SlotNames(missing))
        elseif unknown > 0 then
            d.enchants:SetText("|cff8a8a8aNo missing enchants found, but some items couldn't be read.|r")
        else
            d.enchants:SetText("|cff40ff40Every enchantable slot is enchanted.|r")
        end
    end

    function UI.ShowGear(e)
        if not e then return end
        if not gearDialog then BuildGearDialog() end
        FillGear(e)
        gearDialog:Show()
    end

    -- From RefreshDetail: follow the roster selection while the window is open.
    function UI.RefreshGearWindow(e)
        if not (gearDialog and gearDialog:IsShown() and e) then return end
        FillGear(e)
    end

    -- Item names and icons arrive from the server: redraw once they have.
    local redrawQueued = false
    ns.On("GET_ITEM_INFO_RECEIVED", function()
        if not (gearLoading and gearDialog and gearDialog:IsShown()) or redrawQueued then return end
        redrawQueued = true
        C_Timer.After(0.2, function()
            redrawQueued = false
            local e = gearEntryGUID and ns.Roster.byGUID[gearEntryGUID]
            if e and gearDialog:IsShown() then FillGear(e) end
        end)
    end)
end

function UI.ShowBugReport()
    if not frame then return end
    if not bugDialog then
        bugDialog = BuildCopyDialog("GuildGatekeeperBugDialog", "Report a bug")
    end
    bugDialog.prompt:SetText("Press Ctrl+C to copy this, then paste it into your bug report, with what you "
        .. "clicked and what happened. Report at " .. ns.BugReport.URL)
    bugDialog:Show()
    bugDialog:SetCopyText(ns.BugReport.Text(frame:IsShown() and ns.cdb.section or nil))
end

local function BuildRemoveDialog()
    local d = BuildActionDialog("GuildGatekeeperRemoveDialog", "Remove from the guild", 150)
    d.confirm = ns.Secure.CreateMacroButton("GuildGatekeeperRemoveButton", d, "Remove", 90, function()
        local who = d.targetName
        d:Hide()
        if who then ns.Print("removing " .. who .. ". Blizzard's reply appears in chat.") end
        ns.Roster.RequestServerUpdate(true)
        C_Timer.After(5, function() ns.Audit.Request() end)
    end)
    d.confirm:SetPoint("RIGHT", d.cancel, "LEFT", -8, 0)
    Skin("Button", d.confirm, true)
    removeDialog = d
end

function UI.OpenRemoveDialog(e)
    if InCombatLockdown() or not removeDialog or not ns.Secure.CanRemove(e) then return end
    local d = removeDialog
    if not ns.Secure.SetMacro(d.confirm, "/gremove", e.name) then
        ns.Print("can't remove " .. tostring(e.name) .. " from here; use Blizzard's guild window.")
        return
    end
    d.targetName = e.name
    local altNote = ""
    if (e.altCount or 0) > 0 then
        altNote = ("\n\nTheir alts stay in the guild; remove them separately if needed.")
    end
    d.prompt:SetText(("Remove %s (%s) from the guild?\n\nThey can only rejoin with a new invite.%s"):format(
        ClassColored(e.name, e.classFile), e.rankName or "?", altNote))
    d:SetHeight(altNote ~= "" and 190 or 160)
    d:Show()
end

ns.On("PLAYER_REGEN_DISABLED", function()
    -- Last moment before lockdown: protected frames can still be hidden now.
    if removeDialog then removeDialog:Hide() end
    if detail.remove then detail.remove:Disable() end
end)

-------------------------------------------------------------------------------
-- Group invites (Group.lua): one member, or everyone the roster shows.
-------------------------------------------------------------------------------
local function InviteTooltip(e)
    if not ns.Group.CanInvite() then return "Only the group leader or a raid assistant can invite." end
    if not e then return nil end
    if e.isSelf then return "That's you." end
    if not e.online then return "Offline." end
    if ns.Group.InGroup(e.name) then return "Already in your group." end
    return nil
end

function UI.InviteAllShown()
    -- The list as shown right now: a roster refresh while the popup is open
    -- can't change who gets invited.
    local list = {}
    for _, e in ipairs(roster.shown or {}) do
        if ns.Group.Invitable(e) then list[#list + 1] = e end
    end
    local n = #list
    if n == 0 then
        ns.Print("nobody shown can be invited (they're offline or already in your group).")
        return
    end
    -- A few names, so it's clear who this is.
    local names = {}
    for i = 1, math.min(n, 5) do names[i] = ClassColored(list[i].name, list[i].classFile) end
    local who = table.concat(names, ", ") .. (n > 5 and (", and %d more"):format(n - 5) or "")

    local text = (n == 1 and "Invite 1 guildmate to your group?" or ("Invite %d guildmates to your group?"):format(n))
        .. "\n\n" .. who
    if n + math.max(GetNumGroupMembers and GetNumGroupMembers() or 0, 1) > 5 then
        text = text .. "\n\nThat's more than a party holds: once someone accepts, the group becomes a raid "
            .. "and the rest are invited (up to 40)."
    end
    local ranks, classes, ggOnly, minLevel, roles = UI.ActiveFilterSets()
    local filtered = ranks or classes or ggOnly or minLevel or roles or (filters.text or "") ~= ""
    if not filtered and n > 5 then
        text = text .. "\n\n|cffff5555No filter or search is on: this is everyone online in the guild.|r"
    end
    -- Rebuilt each time: the button names the count ("Invite 39"), and the
    -- safe choice (Cancel) is what Esc and Enter do.
    StaticPopupDialogs.GUILDGATEKEEPER_INVITE_ALL = {
        text = "%s",
        button1 = ("Invite %d"):format(n),
        button2 = CANCEL or "Cancel",
        OnAccept = function(_, data) ns.Group.InviteMany(data) end,
        showAlert = n > 5,
        timeout = 0, whileDead = true, hideOnEscape = true,
        enterClicksFirstButton = false,
    }
    ns.Menu.Popup("GUILDGATEKEEPER_INVITE_ALL", text, nil, list)
end

-- Joining or leaving a group changes who can be invited.
ns.On("GROUP_ROSTER_UPDATE", function()
    if frame and frame:IsShown() and detail.groupInvite then RefreshDetail() end
end)

function UI.OpenMemberMenu(owner, e)
    if not e then return end
    ns.Menu.Context(owner, function(_, root)
        root:CreateTitle(e.name)
        local invite = root:CreateButton("Invite to group", function() ns.Group.Invite(e) end)
        invite:SetEnabled(ns.Group.Invitable(e) and ns.Group.CanInvite())
        local whisper = root:CreateButton(WHISPER or "Whisper", function()
            local tell = (ChatFrameUtil and ChatFrameUtil.SendTell) or ChatFrame_SendTell
            if tell then tell(e.name) end
        end)
        whisper:SetEnabled(e.online and not e.isSelf)
        -- Officers set anyone's role; it wins over the player's own choice.
        if ns.Alts.CanLink() then
            local role = root:CreateButton("Set role")
            local function Current()
                local rec = ns.GuildData() and ns.GuildData().roles and ns.GuildData().roles[e.guid]
                return rec and rec.officer and rec.officer.role or nil
            end
            role:CreateRadio("Their choice / automatic", function() return Current() == nil end,
                function() ns.Roles.SetOfficerRole(e.guid, nil) end)
            for _, r in ipairs(ns.Stats.ROLES) do
                role:CreateRadio(r.label, function(key) return Current() == key end,
                    function(key) ns.Roles.SetOfficerRole(e.guid, key) end, r.key)
            end
        end
        root:CreateDivider()
        local waiting = ns.Group.Queued()
        if waiting > 0 then
            root:CreateButton(("Stop sending invites (%d waiting)"):format(waiting), function() ns.Group.Cancel() end)
        else
            local n = ns.Group.CountInvitable(roster.shown or {})
            local all = root:CreateButton(("Invite everyone shown who's online (%d)…"):format(n), UI.InviteAllShown)
            all:SetEnabled(n > 0 and ns.Group.CanInvite())
        end
        root:CreateButton("Export the list shown…", function() UI.ExportShown() end)
    end)
end

-------------------------------------------------------------------------------
-- Roster page
-------------------------------------------------------------------------------
-- Collapses or restores the detail panel. The secure buttons live in it, and
-- protected frames can't move in combat, so this only runs out of combat.
-- Where the details panel goes (Settings > Window): inside the window, at
-- the right of the roster (default), or beside the window, in a frame of its
-- own attached to the window's right edge. The window is kept on screen with
-- the panel included. Moving the panel moves secure buttons, so it only
-- happens out of combat; a change made in combat applies when combat ends.
local DETAIL_POP_WIDTH = DETAIL_WIDTH + 24
local detailLayoutPending = false

function UI.DetailBeside() return ns.db.settings.detailBeside == true end

local function LayoutDetail()
    if not roster.listInset then return end
    if InCombatLockdown() then
        detailLayoutPending = true
        return
    end
    detailLayoutPending = false
    local show = not ns.cdb.detailHidden
    local beside = UI.DetailBeside() and not UI.compact
    local d, pop = detail.frame, roster.pop
    d:ClearAllPoints()
    if beside then
        d:SetParent(pop)
        d:SetPoint("TOPLEFT", pop, "TOPLEFT", 8, -28)
        d:SetPoint("BOTTOMRIGHT", pop, "BOTTOMRIGHT", -8, 8)
        roster.listInset:SetPoint("BOTTOMRIGHT", -10, 10)
        frame:SetClampRectInsets(-24, show and (DETAIL_POP_WIDTH - 2) or 0, 24, 0)
    else
        d:SetParent(roster.page)
        d:SetPoint("TOPLEFT", roster.listInset, "TOPRIGHT", 6, CLASS_BAR_ROW)   -- starts above the class bar
        d:SetPoint("BOTTOMRIGHT", roster.page, "BOTTOMRIGHT", -10, 10)
        roster.listInset:SetPoint("BOTTOMRIGHT", show and (-DETAIL_WIDTH - 16) or -10, 10)
        frame:SetClampRectInsets(-24, 0, 24, 0)
    end
    pop:SetShown(beside and show)
    roster.divider:SetShown(show and not beside)
    d:SetShown(show)
    roster.detailToggle:SetText(show and "Hide details" or "Show details")
    -- A wider clamp rect doesn't move the window by itself: if the panel now
    -- sticks out past the screen's right edge, shift the window left.
    local right, left, top = frame:GetRight(), frame:GetLeft(), frame:GetTop()
    if beside and show and right and left and top and not UI.compact and not UI.docked then
        local ratio = UIParent:GetEffectiveScale() / frame:GetEffectiveScale()
        local _, inset = frame:GetClampRectInsets()
        local over = right + inset - UIParent:GetRight() * ratio
        if over > 0 then
            frame:ClearAllPoints()
            frame:SetPoint("TOPLEFT", UIParent, "BOTTOMLEFT", math.max(24, left - over), top)
            SavePosition()
        end
    end
    if roster.listInset:GetWidth() > 0 then UpdateHScroll() end   -- 0 while building; OnSizeChanged catches up
end
UI.LayoutDetail = LayoutDetail

ns.On("PLAYER_REGEN_ENABLED", function()
    if detailLayoutPending then LayoutDetail() end
end)

function UI.SetDetailShown(show)
    if not roster.listInset or InCombatLockdown() then return end
    ns.cdb.detailHidden = not show
    LayoutDetail()
end

function UI.SetDetailBeside(on)
    ns.db.settings.detailBeside = on or nil
    if InCombatLockdown() then ns.Print("the details panel moves when combat ends.") end
    LayoutDetail()
end

local function BuildRosterPage(page)
    -- Toolbar row, centered on y = -44 (between the title bar and the list).
    local search = CreateFrame("EditBox", nil, page, "SearchBoxTemplate")
    search:SetSize(190, 20)
    search:SetPoint("LEFT", page, "TOPLEFT", 18, -44)
    search.Instructions:SetText("Search name, rank, zone…")
    search.Instructions:SetWordWrap(false)
    search:HookScript("OnEnter", function(self)
        GameTooltip:SetOwner(self, "ANCHOR_BOTTOM")
        GameTooltip:SetText("Search", 1, 1, 1)
        GameTooltip:AddLine("Matches name, rank, zone, notes, professions, class, and a main's name (to find its alts).", nil, nil, nil, true)
        GameTooltip:Show()
    end)
    search:HookScript("OnLeave", GameTooltip_Hide)
    search:HookScript("OnTextChanged", function(self)
        filters.text = self:GetText() or ""
        RefreshList()
    end)
    roster.search = search
    Skin("EditBox", search)

    local function Toggle(anchorTo, text, settingKey)
        local cb = CreateFrame("CheckButton", nil, page, "UICheckButtonTemplate")
        cb:SetSize(24, 24)
        cb:SetPoint("LEFT", anchorTo, "RIGHT", 14, 0)
        cb.Text:ClearAllPoints()
        cb.Text:SetPoint("LEFT", cb, "RIGHT", 4, 0)
        cb.Text:SetText(text)
        cb:SetChecked(ns.db.settings[settingKey])
        cb:SetScript("OnClick", function(self)
            ns.db.settings[settingKey] = self:GetChecked()
            RefreshList()
        end)
        Skin("Checkbox", cb)
        return cb
    end
    local online = Toggle(search, "Online only", "onlineOnly")
    local mains = Toggle(online.Text, "Mains only", "mainsOnly")
    roster.onlineCB, roster.mainsCB = online, mains
    local function Explain(cb, title, text)
        cb:HookScript("OnEnter", function(self)
            GameTooltip:SetOwner(self, "ANCHOR_BOTTOM")
            GameTooltip:SetText(title, 1, 1, 1)
            GameTooltip:AddLine(text, nil, nil, nil, true)
            GameTooltip:Show()
        end)
        cb:HookScript("OnLeave", GameTooltip_Hide)
    end
    Explain(online, "Online only", "Shows only members who are online now.")
    Explain(mains, "Mains only",
        "Hides alts, so each player shows once. A character counts as an alt when an officer links it "
        .. "to its main (select a member, then \"Link alt…\"), or when its player picks a main in "
        .. "Settings > \"My main character\". Until then, everyone shows.")

    local columns = Button(page, "Columns", 80, function(self) OpenColumnsMenu(self) end)
    columns:SetPoint("LEFT", mains.Text, "RIGHT", 14, 0)
    roster.filterButton = Button(page, "Filter", 80, function(self) OpenFilterMenu(self) end)
    roster.filterButton:SetPoint("LEFT", columns, "RIGHT", 6, 0)
    roster.filterButton:HookScript("OnEnter", function(self)
        GameTooltip:SetOwner(self, "ANCHOR_BOTTOM")
        GameTooltip:SetText("Filter", 1, 1, 1)
        GameTooltip:AddLine("Members running Guild Gatekeeper, members at max level (the highest level anyone in the guild has reached), and any number of roles, ranks, and classes. Nothing picked shows everyone.", nil, nil, nil, true)
        GameTooltip:Show()
    end)
    roster.filterButton:HookScript("OnLeave", GameTooltip_Hide)
    UpdateFilterButton()

    -- Right side: count · Refresh · details toggle.
    roster.detailToggle = Button(page, "Hide details", 96, function()
        UI.SetDetailShown(ns.cdb.detailHidden == true)
    end)
    roster.detailToggle:SetPoint("RIGHT", page, "TOPRIGHT", -12, -44)

    local refresh = Button(page, "Refresh", 76, function(self)
        ns.Roster.RequestServerUpdate(true)
        ns.Roster.Scan()
        self:Disable()
        C_Timer.After(2, function() self:Enable() end)
    end)
    refresh:SetPoint("RIGHT", roster.detailToggle, "LEFT", -8, 0)
    refresh:SetScript("OnEnter", function(self)
        GameTooltip:SetOwner(self, "ANCHOR_BOTTOM")
        local at = ns.Roster.lastScanAt and date("%H:%M:%S", ns.Roster.lastScanAt) or "not yet"
        GameTooltip:SetText("Last updated " .. at, 1, 1, 1)
        GameTooltip:Show()
    end)
    refresh:SetScript("OnLeave", GameTooltip_Hide)

    -- Only for ranks that can invite (shown/hidden in RefreshDetail). Secure:
    -- it presses Blizzard's own Invite Member button (see Secure.lua).
    roster.invite = ns.Secure.CreateInviteButton(page)
    roster.invite:SetPoint("RIGHT", refresh, "LEFT", -8, 0)
    Skin("Button", roster.invite, true)

    roster.count = Label(page, "GameFontNormalSmall")
    roster.count:SetJustifyH("RIGHT")
    local function AnchorCount()
        roster.count:ClearAllPoints()
        roster.count:SetPoint("RIGHT", roster.invite:IsShown() and roster.invite or refresh, "LEFT", -12, 0)
    end
    roster.invite:HookScript("OnShow", AnchorCount)
    roster.invite:HookScript("OnHide", AnchorCount)
    AnchorCount()

    -- List
    local listInset = CreateFrame("Frame", nil, page, "InsetFrameTemplate")
    Skin("Inset", listInset)
    MakeClassBar(page, true)
    listInset:SetPoint("TOPLEFT", 10, LIST_TOP)
    listInset:SetPoint("BOTTOMRIGHT", -DETAIL_WIDTH - 16, 10)
    roster.listInset = listInset
    listInset:HookScript("OnSizeChanged", function(_, w) UpdateHScroll(w) end)

    -- Header: Name fixed, other columns in a clipping area that scrolls sideways.
    local header = CreateFrame("Frame", nil, listInset)
    header:SetPoint("TOPLEFT", 4, -2)
    header:SetPoint("TOPRIGHT", -22, -2)
    header:SetHeight(18)
    header.area = CreateFrame("Frame", nil, header)
    header.area:SetPoint("TOPLEFT", COLUMNS[1].width, 0)
    header.area:SetPoint("BOTTOMRIGHT")
    header.area:SetClipsChildren(true)
    header.cells = {}
    for i, col in ipairs(COLUMNS) do
        local b = CreateFrame("Button", nil, i == 1 and header or header.area)
        b:SetHeight(18)
        b:RegisterForClicks("LeftButtonUp", "RightButtonUp")
        b.label = Label(b, "GameFontNormalSmall", col.label)
        b.label:SetPoint("LEFT")
        b.label:SetPoint("RIGHT")
        b:SetScript("OnClick", function(self, mouseButton)
            if self.dragging then return end   -- a drag ended here, not a click
            UI.SortBy(col, mouseButton)
        end)
        if not col.always then
            b:RegisterForDrag("LeftButton")
            b:SetScript("OnDragStart", function(self)
                self.dragging = true
                self:SetAlpha(0.4)
            end)
            b:SetScript("OnDragStop", function(self)
                self:SetAlpha(1)
                UI.DropColumn(col.key)
                C_Timer.After(0, function() self.dragging = nil end)
            end)
        end
        b:SetScript("OnEnter", function(self)
            GameTooltip:SetOwner(self, "ANCHOR_TOP")
            GameTooltip:SetText(col.label, 1, 1, 1)
            GameTooltip:AddLine("Click to sort, click again to reverse. Right-click for the default order.", nil, nil, nil, true)
            if not col.always then GameTooltip:AddLine("Drag to move this column.", nil, nil, nil, true) end
            if col.shared then
                GameTooltip:AddLine("Only filled in for members who run Guild Gatekeeper and share their data.", 0.7, 0.7, 0.7, true)
            end
            GameTooltip:Show()
        end)
        b:SetScript("OnLeave", GameTooltip_Hide)
        header.cells[col.key] = b
    end
    header.cells.name:SetPoint("LEFT", 4, 0)
    header.cells.name:SetWidth(COLUMNS[1].width - 8)
    roster.header = header
    LayoutCells(header.cells, header.area)
    UpdateHeaderLabels()

    local underline = listInset:CreateTexture(nil, "ARTWORK")
    underline:SetColorTexture(1, 1, 1, 0.08)
    underline:SetHeight(1)
    underline:SetPoint("TOPLEFT", 6, -20)
    underline:SetPoint("TOPRIGHT", -6, -20)

    local scrollBox = CreateFrame("Frame", nil, listInset, "WowScrollBoxList")
    scrollBox:SetPoint("TOPLEFT", 4, -22)
    scrollBox:SetPoint("BOTTOMRIGHT", -22, 4)
    local scrollBar = CreateFrame("EventFrame", nil, listInset, "MinimalScrollBar")
    scrollBar:SetPoint("TOPLEFT", scrollBox, "TOPRIGHT", 6, 0)
    scrollBar:SetPoint("BOTTOMLEFT", scrollBox, "BOTTOMRIGHT", 6, 0)
    local view = CreateScrollBoxListLinearView()
    view:SetElementExtent(ROW_HEIGHT)
    view:SetElementInitializer("Button", InitRow)
    ScrollUtil.InitScrollBoxListWithScrollBar(scrollBox, scrollBar, view)
    roster.scrollBox = scrollBox
    Skin("ScrollBar", scrollBar)

    -- Sideways scroll bar: Blizzard's Minimal bar laid out horizontally
    -- (Widgets.xml), matching the vertical one; shown only when needed.
    local hbar = CreateFrame("EventFrame", nil, listInset, "GuildGatekeeperHorizontalScrollBar")
    hbar:SetPoint("BOTTOMLEFT", 8 + COLUMNS[1].width, 9)
    hbar:SetPoint("BOTTOMRIGHT", -26, 9)
    hbar:RegisterCallback(BaseScrollBoxEvents.OnScroll, function(_, percentage)
        local value = percentage * (roster.hMax or 0)
        if math.abs(value - hOffset) >= 1 then ApplyHOffset(value) end
    end, roster)
    hbar:Hide()
    roster.hbar = hbar
    -- EllesmereUI draws scroll-bar thumbs as a 4 px-wide vertical line (it
    -- assumes vertical bars). On this horizontal bar, turn that line sideways.
    Skin("ScrollBar", hbar, false, function(bar)
        local thumb = bar:GetThumb()
        for _, region in ipairs({ thumb:GetRegions() }) do
            if region ~= thumb.Begin and region ~= thumb.Middle and region ~= thumb.End
                and region:IsObjectType("Texture") then
                region:ClearAllPoints()
                region:SetPoint("LEFT", thumb, "LEFT", 0, 0)
                region:SetPoint("RIGHT", thumb, "RIGHT", 0, 0)
                region:SetHeight(4)
            end
        end
    end)

    -- Detail
    local d = CreateFrame("Frame", nil, page, "InsetFrameTemplate")
    Skin("Inset", d)
    local divider = page:CreateTexture(nil, "ARTWORK")
    divider:SetColorTexture(1, 1, 1, 0.08)
    divider:SetWidth(1)
    divider:SetPoint("TOP", listInset, "TOPRIGHT", 3, CLASS_BAR_ROW)   -- the detail panel starts above the class bar
    divider:SetPoint("BOTTOM", listInset, "BOTTOMRIGHT", 3, 0)
    roster.divider = divider
    d:SetPoint("TOPLEFT", listInset, "TOPRIGHT", 6, CLASS_BAR_ROW)
    d:SetPoint("BOTTOMRIGHT", -10, 10)
    detail.frame = d
    roster.page = page

    -- "Beside the window": a frame of its own on the window's right edge
    -- that the details panel moves into (LayoutDetail). A child of the
    -- roster page, so it moves, scales, and hides with the window and page.
    local pop = CreateFrame("Frame", nil, page, "ButtonFrameTemplate")
    ButtonFrameTemplate_HidePortrait(pop)
    pop.Inset:Hide()
    if pop.SetTitle then pop:SetTitle("Member details")
    elseif pop.TitleContainer then pop.TitleContainer.TitleText:SetText("Member details") end
    pop:SetPoint("TOPLEFT", frame, "TOPRIGHT", -2, 0)
    pop:SetPoint("BOTTOMLEFT", frame, "BOTTOMRIGHT", -2, 0)
    pop:SetWidth(DETAIL_POP_WIDTH)
    pop:EnableMouse(true)   -- clicks on it don't fall through to the game world
    if pop.CloseButton then pop.CloseButton:SetScript("OnClick", function() UI.SetDetailShown(false) end) end
    pop:Hide()
    Skin("Shell", pop)
    Skin("CloseButton", pop.CloseButton)
    roster.pop = pop

    detail.groupInvite = Button(d, "Invite to group", 110, function()
        local e = selectedGUID and ns.Roster.byGUID[selectedGUID]
        if e then ns.Group.Invite(e) end
    end)
    detail.groupInvite:SetPoint("TOPRIGHT", -10, -10)
    detail.groupInvite:SetMotionScriptsWhileDisabled(true)
    detail.groupInvite:SetScript("OnEnter", function(self)
        GameTooltip:SetOwner(self, "ANCHOR_TOP")
        GameTooltip:SetText("Invite to your party or raid", 1, 1, 1)
        local why = InviteTooltip(selectedGUID and ns.Roster.byGUID[selectedGUID])
        if why then GameTooltip:AddLine(why, 1, 0.3, 0.3, true) end
        GameTooltip:AddLine("Right-click a roster row to invite everyone shown at once, for example "
            .. "after filtering by role.", nil, nil, nil, true)
        GameTooltip:Show()
    end)
    detail.groupInvite:SetScript("OnLeave", GameTooltip_Hide)

    detail.name = Label(d, "GameFontNormalLarge")
    detail.name:SetPoint("TOPLEFT", 12, -12)
    detail.name:SetPoint("RIGHT", detail.groupInvite, "LEFT", -8, 0)
    detail.sub = Label(d, "GameFontHighlightSmall")
    detail.sub:SetPoint("TOPLEFT", detail.name, "BOTTOMLEFT", 0, -4)
    detail.sub:SetPoint("RIGHT", d, "RIGHT", -12, 0)
    detail.sub:SetWordWrap(true)
    detail.sub:SetMaxLines(3)
    detail.sub:SetSpacing(3)

    detail.values, detail.fields = {}, {}
    for _, f in ipairs(DETAIL_FIELDS) do
        local label = Label(d, "GameFontNormalSmall", f.label)
        local value = Label(d, "GameFontHighlightSmall")
        value:SetPoint("TOPLEFT", label, "BOTTOMLEFT", 0, -2)
        value:SetPoint("RIGHT", d, "RIGHT", -12, 0)
        if f.lines then
            value:SetWordWrap(true)
            value:SetMaxLines(f.lines)
        end
        detail.values[f.key] = value
        detail.fields[#detail.fields + 1] = { key = f.key, label = label, value = value }
    end
    LayoutDetailFields()

    -- Hovering "Spec & item level" lists the gear.
    local gearHover = CreateFrame("Frame", nil, d)
    gearHover:SetPoint("TOPLEFT", detail.values.reported, "TOPLEFT", -2, 2)
    gearHover:SetPoint("BOTTOMRIGHT", detail.values.reported, "BOTTOMRIGHT", 2, -2)
    gearHover:SetScript("OnEnter", function(self)
        self.entry = selectedGUID and ns.Roster.byGUID[selectedGUID]
        ShowGearTooltip(self, self.entry)
    end)
    gearHover:SetScript("OnLeave", function(self)
        self.entry = nil
        GameTooltip_Hide()
    end)
    gearHover:SetScript("OnMouseUp", function(self, button)
        if button ~= "LeftButton" then return end
        local e = selectedGUID and ns.Roster.byGUID[selectedGUID]
        if e and ns.Gear.Of(e) then UI.ShowGear(e) end
    end)
    -- Gear… opens the character-sheet view (B2·8), on its field's label line.
    detail.gear = Button(d, "Gear…", 70, function()
        local e = selectedGUID and ns.Roster.byGUID[selectedGUID]
        if e then UI.ShowGear(e) end
    end)
    detail.gear:SetHeight(18)
    detail.gear:SetPoint("BOTTOMRIGHT", detail.values.reported, "TOPRIGHT", 0, 0)
    detail.gear:SetMotionScriptsWhileDisabled(true)
    detail.gear:SetScript("OnEnter", function(self)
        GameTooltip:SetOwner(self, "ANCHOR_RIGHT")
        GameTooltip:SetText("Gear", 1, 1, 1)
        GameTooltip:AddLine(self:IsEnabled() and "Their equipped items, laid out like the character sheet."
            or "No gear yet: they don't share it, and Guild Gatekeeper hasn't inspected them.", nil, nil, nil, true)
        GameTooltip:Show()
    end)
    detail.gear:SetScript("OnLeave", GameTooltip_Hide)

    local function AltButton(text, width, tooltip, onClick)
        local b = Button(d, text, width, function()
            local e = selectedGUID and ns.Roster.byGUID[selectedGUID]
            if e then onClick(e) end
        end)
        b:SetMotionScriptsWhileDisabled(true)
        b:SetScript("OnEnter", function(self)
            GameTooltip:SetOwner(self, "ANCHOR_RIGHT")
            local text = ns.Alts.CanLink() and tooltip or LinkPermissionText()
            GameTooltip:SetText(text, 1, 1, 1, 1, true)
            GameTooltip:Show()
        end)
        b:SetScript("OnLeave", GameTooltip_Hide)
        return b
    end
    detail.linkAlt = AltButton("Link alt…", 86, "Pick a character to link as an alt of this member.",
        function(e) UI.OpenLinkDialog(e) end)
    detail.linkAlt:SetPoint("TOPLEFT", detail.values.alts, "BOTTOMLEFT", 0, -6)
    detail.setMain = AltButton("Set as main", 92, "Make this alt the main of its group.",
        function(e) ns.Alts.SetMain(e.guid) end)
    detail.setMain:SetPoint("LEFT", detail.linkAlt, "RIGHT", 6, 0)
    detail.unlink = AltButton("Unlink", 70, "Remove this character from its main's group.",
        function(e) ns.Alts.Unlink(e.guid) end)
    detail.unlink:SetPoint("LEFT", detail.setMain, "RIGHT", 6, 0)

    -- Rank block, laid out bottom-up at fixed offsets from the panel frame.
    -- The secure buttons anchor to the panel itself (see Secure.Create).
    local promoteBtn, demoteBtn = ns.Secure.Create(d, 12, 96)
    Skin("Button", promoteBtn, true)
    Skin("Button", demoteBtn, true)

    local rankHeader = Label(d, "GameFontNormal", "Change rank")
    rankHeader:SetPoint("BOTTOMLEFT", 12, 126)

    detail.status = Label(d, "GameFontHighlightSmall")
    detail.status:SetPoint("BOTTOMLEFT", 12, 62)
    detail.status:SetPoint("RIGHT", d, "RIGHT", -12, 0)
    detail.status:SetHeight(28)
    detail.status:SetJustifyV("TOP")
    detail.status:SetWordWrap(true)
    ns.Secure.OnStatus(function(text) detail.status:SetText(text) end)

    local hint = Label(d, "GameFontDisableSmall", "One click moves one rank.")
    hint:SetPoint("BOTTOMLEFT", 12, 44)
    detail.rankWidgets = { rankHeader, detail.status, hint }

    -- Bottom row: Whisper · Edit notes… · Remove…
    detail.whisper = Button(d, WHISPER or "Whisper", 80, function()
        local e = selectedGUID and ns.Roster.byGUID[selectedGUID]
        if not e then return end
        local tell = (ChatFrameUtil and ChatFrameUtil.SendTell) or ChatFrame_SendTell
        if tell then tell(e.name) end
    end)
    detail.whisper:SetPoint("BOTTOMLEFT", 12, 12)

    -- Secure hand-off to Blizzard's guild window for note editing (see Secure.lua).
    detail.notes = ns.Secure.CreateGuildWindowButton(d, 98, 12)
    if detail.notes then Skin("Button", detail.notes, true) end

    -- Opens a confirmation; the removal itself is a secure button there.
    detail.remove = Button(d, "Remove…", 80, function()
        local e = selectedGUID and ns.Roster.byGUID[selectedGUID]
        if e then UI.OpenRemoveDialog(e) end
    end)
    detail.remove:SetPoint("BOTTOMLEFT", 204, 12)
    detail.remove:SetMotionScriptsWhileDisabled(true)
    detail.remove:SetScript("OnEnter", function(self)
        GameTooltip:SetOwner(self, "ANCHOR_TOP")
        GameTooltip:SetText("Remove from the guild", 1, 1, 1)
        local e = selectedGUID and ns.Roster.byGUID[selectedGUID]
        if InCombatLockdown() then
            GameTooltip:AddLine("Not available in combat.", nil, nil, nil, true)
        elseif e and not ns.Secure.CanRemove(e) then
            GameTooltip:AddLine("You can only remove members ranked below you.", nil, nil, nil, true)
        else
            GameTooltip:AddLine("Asks you to confirm first.", nil, nil, nil, true)
        end
        GameTooltip:Show()
    end)
    detail.remove:SetScript("OnLeave", GameTooltip_Hide)

    LayoutDetail()
end

-- The details toggle and resize grip can't act in combat (they move the
-- secure buttons); grey them out while it lasts.
ns.On("PLAYER_REGEN_DISABLED", function()
    if roster.detailToggle then roster.detailToggle:Disable() end
    if roster.pop and roster.pop.CloseButton then roster.pop.CloseButton:Disable() end
end)
ns.On("PLAYER_REGEN_ENABLED", function()
    if roster.detailToggle then roster.detailToggle:Enable() end
    if roster.pop and roster.pop.CloseButton then roster.pop.CloseButton:Enable() end
    if frame and frame:IsShown() then RefreshDetail() end
end)

-------------------------------------------------------------------------------
-- Key crafts (B3·12): a view of the Professions page ("Key crafts" at the
-- top of its profession list). Officers add crafts from the recipes
-- guildmates have shared, and set a note and the classes each is good for;
-- everyone sees who can make them (KeyCrafts.lua). Click a row: officers
-- edit it, everyone can whisper someone online who can make it.
-------------------------------------------------------------------------------
local KC = {}   -- the view, used by the Professions page below
do
local ui = {}
local KC_COLUMNS = {
    { key = "recipe", label = "Key craft", width = 200 },
    { key = "prof", label = "Profession", width = 110 },
    { key = "goodfor", label = "Good for", width = 180 },
    { key = "crafters", label = "Who can make it", width = 0 },   -- the rest
}

local function LayoutCells(cells)
    local x = 6
    for _, col in ipairs(KC_COLUMNS) do
        local c = cells[col.key]
        c:ClearAllPoints()
        c:SetPoint("LEFT", x, 0)
        if col.width > 0 then
            c:SetWidth(col.width - 8)
            x = x + col.width
        else
            c:SetPoint("RIGHT", -6, 0)
        end
    end
end

local function RecipeName(id) return ns.Recipes.Name(id) or ("Recipe " .. id) end

local function GoodForText(rec)
    local parts = {}
    for _, c in ipairs(ns.KeyCrafts.GoodFor(rec)) do parts[#parts + 1] = ClassColored(c.name, c.file) end
    return #parts > 0 and table.concat(parts, ", ") or "|cff8a8a8aanyone|r"
end

local function CraftersText(list)
    if #list == 0 then return "|cffcc6666nobody known yet|r" end
    local parts = {}
    for i = 1, math.min(#list, 3) do
        local e = list[i]
        parts[i] = e.online and ("|cff40ff40" .. e.name .. "|r") or e.name
    end
    local more = #list > 3 and (" |cff8a8a8a+%d|r"):format(#list - 3) or ""
    return table.concat(parts, ", ") .. more
end

local function Tell(name)
    local tell = (ChatFrameUtil and ChatFrameUtil.SendTell) or ChatFrame_SendTell
    if tell then tell(name) end
end

-- The note editor (officers).
local noteDialog
local function EditNote(id)
    local rec = ns.KeyCrafts.Get(id)
    if not rec then return end
    if not noteDialog then
        local d = BuildActionDialog("GuildGatekeeperKeyCraftNote", "Key craft note", 140)
        local edit = CreateFrame("EditBox", nil, d, "InputBoxTemplate")
        edit:SetSize(310, 20)
        edit:SetPoint("TOPLEFT", d.prompt, "BOTTOMLEFT", 6, -10)
        edit:SetAutoFocus(false)
        edit:SetMaxBytes(ns.KeyCrafts.NOTE_MAX + 1)
        Skin("EditBox", edit)
        local function Save()
            local r = ns.KeyCrafts.Get(d.id)
            if r then ns.KeyCrafts.Set(r.id, r.skill, ns.KeyCrafts.ParseClasses(r.classes), edit:GetText()) end
            d:Hide()
            UI.RefreshProfessions()
        end
        edit:SetScript("OnEnterPressed", Save)
        edit:SetScript("OnEscapePressed", function() d:Hide() end)
        d.save = Button(d, SAVE or "Save", 90, Save)
        d.save:SetPoint("RIGHT", d.cancel, "LEFT", -8, 0)
        d.edit = edit
        table.insert(UISpecialFrames, "GuildGatekeeperKeyCraftNote")   -- Esc closes it
        noteDialog = d
    end
    noteDialog.id = id
    noteDialog.prompt:SetText(RecipeName(id) .. "  |cff8a8a8a(up to " .. ns.KeyCrafts.NOTE_MAX .. " characters)|r")
    noteDialog.edit:SetText(rec.note or "")
    noteDialog:Show()
    noteDialog.edit:SetFocus()
end

local function HasClass(rec, classID)
    for _, c in ipairs(ns.KeyCrafts.ParseClasses(rec.classes) or {}) do
        if c == classID then return true end
    end
    return false
end

local function ToggleClass(id, classID)
    local rec = ns.KeyCrafts.Get(id)
    if not rec then return end
    local list, out = ns.KeyCrafts.ParseClasses(rec.classes) or {}, {}
    local had = false
    for _, c in ipairs(list) do
        if c == classID then had = true else out[#out + 1] = c end
    end
    if not had then out[#out + 1] = classID end
    ns.KeyCrafts.Set(id, rec.skill, out, rec.note)
end

local function OpenMenu(owner, id, crafters)
    if not ns.KeyCrafts.Get(id) then return end
    ns.Menu.Context(owner, function(_, root)
        root:CreateTitle(RecipeName(id))
        local online = 0
        for _, e in ipairs(crafters or {}) do
            if e.online and not e.isSelf and online < 5 then
                online = online + 1
                root:CreateButton("Whisper " .. e.name, function() Tell(e.name) end)
            end
        end
        if ns.KeyCrafts.CanEdit() then
            if online > 0 then root:CreateDivider() end
            local good = root:CreateButton("Good for")
            -- Class IDs can have gaps (Classic has no 6 or 10): try them all.
            for classID = 1, 30 do
                local ok, name, file = pcall(GetClassInfo, classID)
                if ok and name then
                    good:CreateCheckbox(ClassColored(name, file), function()
                        local r = ns.KeyCrafts.Get(id)
                        return r ~= nil and HasClass(r, classID)
                    end, function()
                        ToggleClass(id, classID)
                        UI.RefreshProfessions()
                        return ns.Menu.REFRESH()
                    end)
                end
            end
            root:CreateButton("Edit note…", function() EditNote(id) end)
            root:CreateButton("Remove from key crafts", function()
                ns.KeyCrafts.Remove(id)
                UI.RefreshProfessions()
            end)
        elseif online == 0 then
            root:CreateTitle("Nobody who can make it is online")
        end
    end)
end

local function InitRow(row, d)
    if not row.cells then
        row.cells = {}
        for _, col in ipairs(KC_COLUMNS) do row.cells[col.key] = Label(row) end
        LayoutCells(row.cells)
        RowHighlight(row)
        row:RegisterForClicks("LeftButtonUp", "RightButtonUp")
        row:SetScript("OnClick", function(self)
            GameTooltip:Hide()
            OpenMenu(self, self.data.rec.id, self.data.crafters)
        end)
        row:SetScript("OnEnter", function(self)
            local x = self.data
            if not x then return end
            GameTooltip:SetOwner(self, "ANCHOR_CURSOR_RIGHT")
            GameTooltip:SetText(x.name, 1, 1, 1)
            GameTooltip:AddLine(x.prof, 0.7, 0.7, 0.7)
            GameTooltip:AddLine("Good for: " .. GoodForText(x.rec), 1, 1, 1, true)
            if x.rec.note ~= "" then GameTooltip:AddLine(x.rec.note, 1, 0.82, 0, true) end
            GameTooltip:AddLine(("Can make it (%d):"):format(#x.crafters), 0.45, 0.78, 1)
            for i = 1, math.min(#x.crafters, 15) do
                local e = x.crafters[i]
                GameTooltip:AddLine(e.online and (e.name .. "  |cff40ff40online|r") or e.name, 1, 1, 1)
            end
            if #x.crafters > 15 then GameTooltip:AddLine(("…and %d more"):format(#x.crafters - 15), 0.7, 0.7, 0.7) end
            GameTooltip:AddLine(("Set by %s, %s"):format(x.rec.by or "?", date("%Y-%m-%d", x.rec.ts)), 0.5, 0.5, 0.5)
            GameTooltip:AddLine(ns.KeyCrafts.CanEdit() and "Click to change it or whisper a crafter."
                or "Click to whisper someone online who can make it.", 0.5, 0.5, 0.5, true)
            GameTooltip:Show()
        end)
        row:SetScript("OnLeave", GameTooltip_Hide)
    end
    row.data = d
    local c = row.cells
    c.recipe:SetText(d.name)
    c.prof:SetText(d.prof)
    c.goodfor:SetText(GoodForText(d.rec))
    c.crafters:SetText(CraftersText(d.crafters))
end

-- The "Add a key craft" picker: every recipe GG has seen in a shared list.
local picker
local function InitPickRow(row, d)
    if not row.label then
        row.label = Label(row, "GameFontHighlight")
        row.label:SetPoint("LEFT", 8, 0)
        row.label:SetPoint("RIGHT", -170, 0)
        row.info = Label(row, "GameFontHighlightSmall")
        row.info:SetPoint("RIGHT", -8, 0)
        row.info:SetJustifyH("RIGHT")
        RowHighlight(row)
        row:SetScript("OnClick", function(self)
            local x = self.data
            if not x or x.already then return end
            ns.KeyCrafts.Set(x.id, x.skill, {}, "")
            picker:Hide()
            UI.RefreshProfessions()
        end)
    end
    row.data = d
    row.label:SetText(d.name)
    local grey = d.already and 0.5 or 1
    row.label:SetTextColor(grey, grey, grey)
    row.info:SetText(d.already and "already a key craft"
        or ("%s · %d know%s it"):format(d.prof, d.count, d.count == 1 and "s" or ""))
end

local function FillPicker()
    local text = strtrim(picker.search:GetText() or ""):lower()
    local rows = {}
    for _, r in ipairs(ns.KeyCrafts.Seen(ns.Roster.members)) do
        local name = ns.Recipes.Name(r.id)
        if name and (text == "" or name:lower():find(text, 1, true)) then
            rows[#rows + 1] = { id = r.id, skill = r.skill, count = r.count, name = name,
                prof = ns.Recipes.ProfessionName(r.skill), already = ns.KeyCrafts.Get(r.id) ~= nil }
        end
    end
    table.sort(rows, function(a, b)
        if a.prof ~= b.prof then return a.prof < b.prof end
        return a.name < b.name
    end)
    picker.list:SetDataProvider(CreateDataProvider(rows))
    if #rows > 0 then
        picker.prompt:SetText("Click a recipe to add it. Set its note and classes afterwards from its row.")
    elseif text ~= "" then
        picker.prompt:SetText("No shared recipe matches.")
    else
        picker.prompt:SetText("No shared recipes yet. Guildmates who share with Guild Gatekeeper need to open "
            .. "their professions once.")
    end
end

function KC.OpenPicker()
    if not ns.KeyCrafts.CanEdit() then return end
    if not picker then
        local d = BuildActionDialog("GuildGatekeeperKeyCraftPicker", "Add a key craft", 460)
        d:SetWidth(480)
        local search = CreateFrame("EditBox", nil, d, "SearchBoxTemplate")
        search:SetSize(240, 20)
        search:SetPoint("TOPLEFT", 22, -70)
        search.Instructions:SetText("Find a recipe…")
        search:HookScript("OnTextChanged", function() FillPicker() end)
        Skin("EditBox", search)
        d.search = search
        local inset = CreateFrame("Frame", nil, d, "InsetFrameTemplate")
        Skin("Inset", inset)
        inset:SetPoint("TOPLEFT", 12, -96)
        inset:SetPoint("BOTTOMRIGHT", -12, 44)
        local h1 = Label(inset, "GameFontNormalSmall", "Recipe")
        h1:SetPoint("TOPLEFT", 12, -5)
        local h2 = Label(inset, "GameFontNormalSmall", "Profession · who knows it")
        h2:SetPoint("TOPRIGHT", -30, -5)
        d.list = MakeScrollList(inset, InitPickRow)
        table.insert(UISpecialFrames, "GuildGatekeeperKeyCraftPicker")   -- Esc closes it
        picker = d
    end
    picker.search:SetText("")
    FillPicker()
    picker:Show()
end

-- Built into the Professions page's right-hand list area.
function KC.Build(right)
    local header = CreateFrame("Frame", nil, right)
    header:SetPoint("TOPLEFT", 4, -2)
    header:SetPoint("TOPRIGHT", -22, -2)
    header:SetHeight(18)
    local cells = {}
    for _, col in ipairs(KC_COLUMNS) do cells[col.key] = Label(header, "GameFontNormalSmall", col.label) end
    LayoutCells(cells)
    ui.header = header
    ui.list = MakeScrollList(right, InitRow)
    KC.Show(false)
end

function KC.Show(on)
    ui.header:SetShown(on)
    ui.list:SetShown(on)
    ui.list.scrollBar:SetShown(on)
end

-- Fills the view. `members`: who counts as a crafter (the page's filters).
-- Returns how many key crafts are shown and the empty-list text, if any.
function KC.Refresh(members, search)
    local rows = {}
    search = (search or ""):lower()
    local total = 0
    for _, rec in ipairs(ns.KeyCrafts.List()) do
        total = total + 1
        local name = RecipeName(rec.id)
        if search == "" or name:lower():find(search, 1, true) then
            rows[#rows + 1] = { rec = rec, name = name, prof = ns.Recipes.ProfessionName(rec.skill),
                crafters = ns.KeyCrafts.Crafters(rec.id, members) }
        end
    end
    table.sort(rows, function(a, b)
        if a.prof ~= b.prof then return a.prof < b.prof end
        return a.name < b.name
    end)
    ui.list:SetDataProvider(CreateDataProvider(rows), ScrollBoxConstants.RetainScrollPosition)
    local empty
    if total == 0 then
        empty = ns.KeyCrafts.CanEdit() and "No key crafts yet. Click \"Add key craft…\" to pick from shared recipes."
            or "No key crafts yet. Officers add them."
    elseif #rows == 0 then
        empty = "No key craft matches the search."
    end
    return #rows, empty
end

-- The key crafts in a list of recipe IDs (for a member's tooltip), by name.
function KC.NamesIn(ids)
    local out = {}
    for _, rec in ipairs(ns.KeyCrafts.List()) do
        if ns.KeyCrafts.Knows(ids, rec.id) then out[#out + 1] = RecipeName(rec.id) end
    end
    table.sort(out)
    return out
end
end

-------------------------------------------------------------------------------
-- Professions page: every profession with how many guildmates have it
-- (including the ones nobody has), and who has the selected one
-- (Stats.Crafters). Skill levels come from sharing; Blizzard's roster
-- lists names only.
-------------------------------------------------------------------------------
local BuildProfessionsPage   -- defined in the block below (keeps the main chunk under Lua's 200-local limit)
do
local craftUI = {}
local CRAFT_LIST_WIDTH = 210
local CRAFT_COLUMNS = {
    { key = "name", label = "Name", width = 180 },
    { key = "level", label = "Lvl", width = 40 },
    { key = "skill", label = "Skill", width = 80 },
    { key = "recipes", label = "Recipes", width = 70 },
    { key = "seen", label = "Last seen", width = 90 },
    { key = "note", label = "Note", width = 0 },   -- the rest
}

local function LayoutCraftCells(cells)
    local x = 6
    for _, col in ipairs(CRAFT_COLUMNS) do
        local c = cells[col.key]
        c:ClearAllPoints()
        c:SetPoint("LEFT", x, 0)
        if col.width > 0 then
            c:SetWidth(col.width - 8)
            x = x + col.width
        else
            c:SetPoint("RIGHT", -6, 0)
        end
    end
end

local function CraftSelected()
    return craftUI.selected and ns.Roster.byGUID[craftUI.selected]
end

local function UpdateCraftWhisper()
    local e = CraftSelected()
    if craftUI.whisper then craftUI.whisper:SetEnabled(e ~= nil and e.online and not e.isSelf) end
end

local function InitCraftProfessionRow(row, r)
    if not row.label then
        row.label = Label(row, "GameFontHighlight")
        row.label:SetPoint("LEFT", 8, 0)
        row.count = Label(row, "GameFontHighlightSmall")
        row.count:SetPoint("RIGHT", -8, 0)
        row.count:SetJustifyH("RIGHT")
        RowHighlight(row)
        row.selectedTex = row:CreateTexture(nil, "BACKGROUND")
        row.selectedTex:SetAllPoints()
        row.selectedTex:SetColorTexture(0.3, 0.6, 1, 0.25)
        row:SetScript("OnClick", function(self)
            if self.data.keyCrafts then
                ns.cdb.craftView = "key"
            else
                ns.cdb.craftView = nil
                ns.cdb.craftProfession = self.data.name
            end
            craftUI.selected = nil
            UI.RefreshProfessions()
        end)
    end
    row.data = r
    row.label:SetText(r.name)
    if r.keyCrafts then
        row.label:SetTextColor(1, 0.82, 0)
        row.count:SetText(tostring(r.total))
        row.selectedTex:SetShown(craftUI.view == "key")
        return
    end
    if r.total == 0 then
        row.label:SetTextColor(0.6, 0.6, 0.6)
        row.count:SetText("|cffcc6666nobody|r")
    else
        row.label:SetTextColor(1, 1, 1)
        row.count:SetText(r.shown == r.total and tostring(r.total) or (r.shown .. " / " .. r.total))
    end
    row.selectedTex:SetShown(craftUI.view ~= "key" and r.name == craftUI.profession)
end

local function InitCraftMemberRow(row, d)
    if not row.cells then
        row.cells = {}
        for _, col in ipairs(CRAFT_COLUMNS) do row.cells[col.key] = Label(row) end
        LayoutCraftCells(row.cells)
        RowHighlight(row)
        row.selectedTex = row:CreateTexture(nil, "BACKGROUND")
        row.selectedTex:SetAllPoints()
        row.selectedTex:SetColorTexture(0.3, 0.6, 1, 0.25)
        row:SetScript("OnClick", function(self)
            craftUI.selected = self.data.e.guid
            craftUI.members:ForEachFrame(function(r)
                r.selectedTex:SetShown(r.data and r.data.e.guid == craftUI.selected)
            end)
            UpdateCraftWhisper()
        end)
        row:SetScript("OnDoubleClick", function(self)
            local e = self.data.e
            local tell = (ChatFrameUtil and ChatFrameUtil.SendTell) or ChatFrame_SendTell
            if tell and e.online and not e.isSelf then tell(e.name) end
        end)
        -- Hover: the member's recipes for this profession (the matching ones while searching).
        row:SetScript("OnEnter", function(self)
            local e = self.data and self.data.e
            if not e then return end
            GameTooltip:SetOwner(self, "ANCHOR_CURSOR_RIGHT")
            GameTooltip:SetText(e.name, 1, 1, 1)
            local ids, ts = ns.Recipes.For(e, craftUI.profession)
            if not ids then
                GameTooltip:AddLine(e.isSelf and "Open this profession once to list your recipes."
                    or "No recipe list shared yet. They need Guild Gatekeeper with sharing on, and to open "
                    .. "this profession once.", 0.7, 0.7, 0.7, true)
            else
                local keys = KC.NamesIn(ids)
                if #keys > 0 then
                    GameTooltip:AddLine("Key crafts: " .. table.concat(keys, ", "), 1, 0.82, 0, true)
                end
                local text = craftUI.search or ""
                local names = ns.Recipes.Matching(ids, text)
                local title = text ~= "" and ("%d of %d recipes match"):format(#names, #ids)
                    or ("%d recipes"):format(#ids)
                if ts and not e.isSelf then title = title .. ", shared " .. date("%Y-%m-%d", ts) end
                GameTooltip:AddLine(title, 0.45, 0.78, 1)
                for i = 1, math.min(#names, 20) do GameTooltip:AddLine(names[i], 1, 1, 1) end
                if #names > 20 then
                    GameTooltip:AddLine(("…and %d more. Search above to find one."):format(#names - 20), 0.7, 0.7, 0.7, true)
                end
            end
            GameTooltip:Show()
        end)
        row:SetScript("OnLeave", GameTooltip_Hide)
    end
    row.data = d
    local e, c = d.e, row.cells
    local main = e.mainGUID and ns.Roster.byGUID[e.mainGUID]
    c.name:SetText(ClassColored(e.name, e.classFile) .. (main and ("  |cff8a8a8a(" .. main.name .. ")|r") or ""))
    c.level:SetText(e.level or "")
    if d.skill then
        c.skill:SetText(d.max and (d.skill .. "/" .. d.max) or tostring(d.skill))
    else
        c.skill:SetText("|cff8a8a8a—|r")
    end
    c.recipes:SetText(d.recipes and tostring(d.recipes) or "|cff8a8a8a—|r")
    c.seen:SetText(e.online and "|cff40ff40online|r" or (e.lastOnline or ""))
    if d.matches then
        -- While searching: what they can make that matches, instead of the note.
        local more = #d.matches > 2 and (" |cff8a8a8a+%d|r"):format(#d.matches - 2) or ""
        c.note:SetText("|cffffd100" .. table.concat({ d.matches[1], d.matches[2] }, ", ") .. "|r" .. more)
    else
        c.note:SetText(e.note ~= "" and e.note or "")
    end
    local alpha = e.online and 1 or 0.6   -- offline dimmed, as on the roster
    for _, fs in pairs(c) do fs:SetAlpha(alpha) end
    row.selectedTex:SetShown(e.guid == craftUI.selected)
end

function UI.RefreshProfessions()
    if not craftUI.list then return end
    local onlineOnly = ns.db.settings.craftOnlineOnly and true or false
    craftUI.online:SetChecked(onlineOnly)
    local shared = UI.SharedFilter()
    local narrowed = shared.classes or shared.activeOnly
    local rows = ns.Stats.Crafters(ns.Roster.Narrow(ns.Roster.members, shared), { onlineOnly = onlineOnly })
    local current, firstWithAny
    for _, r in ipairs(rows) do
        r.shown = #r.members
        if r.name == ns.cdb.craftProfession then current = r end
        if not firstWithAny and r.total > 0 then firstWithAny = r end
    end
    current = current or firstWithAny or rows[1]
    craftUI.profession = current and current.name
    craftUI.view = ns.cdb.craftView
    local listRows = { { keyCrafts = true, name = "Key crafts", total = #ns.KeyCrafts.List() } }
    for _, r in ipairs(rows) do listRows[#listRows + 1] = r end
    craftUI.list:SetDataProvider(CreateDataProvider(listRows), ScrollBoxConstants.RetainScrollPosition)

    -- The Key crafts view: its own list in place of the member list.
    local keyView = craftUI.view == "key"
    craftUI.header:SetShown(not keyView)
    craftUI.members:SetShown(not keyView)
    craftUI.members.scrollBar:SetShown(not keyView)
    KC.Show(keyView)
    craftUI.whisper:SetShown(not keyView)
    craftUI.add:SetShown(keyView and ns.KeyCrafts.CanEdit())
    if keyView then
        local crafters = ns.Roster.Narrow(ns.Roster.members, shared)
        if onlineOnly then
            local on = {}
            for _, e in ipairs(crafters) do if e.online then on[#on + 1] = e end end
            crafters = on
        end
        local n, empty = KC.Refresh(crafters, craftUI.search)
        craftUI.count:SetText(("%d key craft%s"):format(n, n == 1 and "" or "s"))
        craftUI.empty:SetText(empty or "")
        craftUI.empty:SetShown(empty ~= nil)
        return
    end

    local members = current and current.members or {}
    -- Recipe counts, and the recipe search: only members who know a match.
    local search = craftUI.search or ""
    local known = 0
    if current then
        local filtered = {}
        for _, d in ipairs(members) do
            local ids = ns.Recipes.For(d.e, current.name)
            d.recipes = ids and #ids or nil
            d.matches = nil
            if ids then known = known + 1 end
            if search == "" then
                filtered[#filtered + 1] = d
            elseif ids then
                local names = ns.Recipes.Matching(ids, search)
                if #names > 0 then
                    d.matches = names
                    filtered[#filtered + 1] = d
                end
            end
        end
        members = filtered
    end
    if craftUI.selected and not CraftSelected() then craftUI.selected = nil end
    craftUI.members:SetDataProvider(CreateDataProvider(members), ScrollBoxConstants.RetainScrollPosition)
    local covered, none = 0, 0
    for _, r in ipairs(rows) do
        if r.total > 0 then covered = covered + 1 else none = none + 1 end
    end
    craftUI.count:SetText(("%d professions covered · %d by nobody"):format(covered, none))

    local empty
    if #ns.Roster.members == 0 then
        empty = "The guild roster hasn't loaded yet."
    elseif current and current.total == 0 then
        empty = narrowed and ("Nobody matching the class bar has %s."):format(current.name)
            or ("Nobody in the guild has %s."):format(current.name)
    elseif current and #members == 0 and search ~= "" then
        empty = known == 0 and ("Nobody has shared their %s recipes yet."):format(current.name)
            or ("Nobody here knows a %s recipe matching \"%s\"."):format(current.name, search)
    elseif current and #members == 0 then
        empty = ("Nobody with %s is online."):format(current.name)
    end
    craftUI.empty:SetText(empty or "")
    craftUI.empty:SetShown(empty ~= nil)
    UpdateCraftWhisper()
end

function BuildProfessionsPage(page)
    local online = CreateFrame("CheckButton", nil, page, "UICheckButtonTemplate")
    online:SetSize(24, 24)
    online:SetPoint("LEFT", page, "TOPLEFT", 14, -44)
    online.Text:ClearAllPoints()
    online.Text:SetPoint("LEFT", online, "RIGHT", 4, 0)
    online.Text:SetText("Online only")
    online:SetScript("OnClick", function(self)
        ns.db.settings.craftOnlineOnly = self:GetChecked() or nil
        UI.RefreshProfessions()
    end)
    online:HookScript("OnEnter", function(self)
        GameTooltip:SetOwner(self, "ANCHOR_BOTTOM")
        GameTooltip:SetText("Online only", 1, 1, 1)
        GameTooltip:AddLine("Lists only members who are online now, to find someone who can craft right away. "
            .. "The counts show online / everyone.", nil, nil, nil, true)
        GameTooltip:Show()
    end)
    online:HookScript("OnLeave", GameTooltip_Hide)
    Skin("Checkbox", online)
    craftUI.online = online

    local search = CreateFrame("EditBox", nil, page, "SearchBoxTemplate")
    search:SetSize(200, 20)
    search:SetPoint("LEFT", online.Text, "RIGHT", 24, 0)
    search.Instructions:SetText("Find a recipe…")
    search.Instructions:SetWordWrap(false)
    search:HookScript("OnTextChanged", function(self)
        craftUI.search = strtrim(self:GetText() or "")
        UI.RefreshProfessions()
    end)
    search:HookScript("OnEnter", function(self)
        GameTooltip:SetOwner(self, "ANCHOR_BOTTOM")
        GameTooltip:SetText("Find a recipe", 1, 1, 1)
        GameTooltip:AddLine("Shows only members of the selected profession who know a recipe with this in its name "
            .. "(in Key crafts: only the matching key crafts). Recipe lists come from guildmates who share with "
            .. "Guild Gatekeeper, from the last time they opened that profession.", nil, nil, nil, true)
        GameTooltip:Show()
    end)
    search:HookScript("OnLeave", GameTooltip_Hide)
    Skin("EditBox", search)
    craftUI.searchBox = search

    craftUI.whisper = Button(page, WHISPER or "Whisper", 90, function()
        local e = CraftSelected()
        local tell = (ChatFrameUtil and ChatFrameUtil.SendTell) or ChatFrame_SendTell
        if e and tell then tell(e.name) end
    end)
    craftUI.whisper:SetPoint("RIGHT", page, "TOPRIGHT", -12, -44)
    craftUI.add = Button(page, "Add key craft…", 120, function() KC.OpenPicker() end)
    craftUI.add:SetPoint("RIGHT", page, "TOPRIGHT", -12, -44)
    craftUI.add:Hide()
    craftUI.count = Label(page, "GameFontNormalSmall")
    craftUI.count:SetJustifyH("RIGHT")
    craftUI.count:SetPoint("RIGHT", page, "TOPRIGHT", -146, -44)

    MakeClassBar(page, true)
    local left = MakeListInset(page)
    left:ClearAllPoints()
    left:SetPoint("TOPLEFT", 10, LIST_TOP)
    left:SetPoint("BOTTOMLEFT", 10, 26)
    left:SetWidth(CRAFT_LIST_WIDTH)
    local lh = Label(left, "GameFontNormalSmall", "Profession")
    lh:SetPoint("TOPLEFT", 12, -5)
    local lc = Label(left, "GameFontNormalSmall", "Members")
    lc:SetPoint("TOPRIGHT", -30, -5)
    craftUI.list = MakeScrollList(left, InitCraftProfessionRow)

    local right = MakeListInset(page)
    right:ClearAllPoints()
    right:SetPoint("TOPLEFT", left, "TOPRIGHT", 6, 0)
    right:SetPoint("BOTTOMRIGHT", -10, 26)
    local header = CreateFrame("Frame", nil, right)
    header:SetPoint("TOPLEFT", 4, -2)
    header:SetPoint("TOPRIGHT", -22, -2)
    header:SetHeight(18)
    local cells = {}
    for _, col in ipairs(CRAFT_COLUMNS) do cells[col.key] = Label(header, "GameFontNormalSmall", col.label) end
    LayoutCraftCells(cells)
    craftUI.header = header
    craftUI.members = MakeScrollList(right, InitCraftMemberRow)
    KC.Build(right)
    craftUI.empty = Label(right, "GameFontDisable")
    craftUI.empty:SetPoint("CENTER")
    craftUI.empty:Hide()

    local hint = Label(page, "GameFontDisableSmall",
        "Skill levels and recipes show for you and for guildmates who share with Guild Gatekeeper (recipes once "
        .. "they open the profession). Hover a member for their recipes; double-click to whisper. Key crafts: "
        .. "the guild's important crafts, kept by officers.")
    hint:SetPoint("TOPLEFT", left, "BOTTOMLEFT", 6, -4)
    hint:SetPoint("RIGHT", right, "RIGHT", -6, 0)
end
end

-------------------------------------------------------------------------------
-- Inactive (a tab of the Management page): players whose characters have all been offline at least N
-- days, each main followed by its alts (Stats.Inactive). Remove… uses the
-- same confirmation as the roster's details.
-------------------------------------------------------------------------------
local BuildInactivePage   -- defined in the block below (keeps the main chunk under Lua's 200-local limit)
do
local inactiveUI = {}
local INACTIVE_DAYS = { 14, 30, 60, 90, 180 }
local INACTIVE_COLUMNS = {
    { key = "name", label = "Name", width = 220 },
    { key = "away", label = "Player away", width = 100 },
    { key = "level", label = "Lvl", width = 40 },
    { key = "rank", label = "Rank", width = 140 },
    { key = "seen", label = "Last seen", width = 80 },
    { key = "note", label = "Note", width = 0 },   -- the rest
}

local function AwayText(hours)
    local days = math.floor(hours / 24)
    if days >= 365 then return ("%d+ year%s"):format(math.floor(days / 365), days >= 730 and "s" or "") end
    return days == 1 and "1 day" or (days .. " days")
end

local function LayoutInactiveCells(cells)
    local x = 6
    for _, col in ipairs(INACTIVE_COLUMNS) do
        local c = cells[col.key]
        c:ClearAllPoints()
        c:SetPoint("LEFT", x, 0)
        if col.width > 0 then
            c:SetWidth(col.width - 8)
            x = x + col.width
        else
            c:SetPoint("RIGHT", -6, 0)
        end
    end
end

local function UpdateInactiveRemove()
    local b = inactiveUI.remove
    if not b then return end
    local e = inactiveUI.selected and ns.Roster.byGUID[inactiveUI.selected]
    b:SetShown(CanGuildRemove and CanGuildRemove() or false)
    b:SetEnabled(e ~= nil and ns.Secure.CanRemove(e) and not InCombatLockdown())
end

local function InitInactiveRow(row, d)
    if not row.cells then
        row.cells = {}
        for _, col in ipairs(INACTIVE_COLUMNS) do row.cells[col.key] = Label(row) end
        LayoutInactiveCells(row.cells)
        RowHighlight(row)
        row.selectedTex = row:CreateTexture(nil, "BACKGROUND")
        row.selectedTex:SetAllPoints()
        row.selectedTex:SetColorTexture(0.3, 0.6, 1, 0.25)
        row:SetScript("OnClick", function(self)
            inactiveUI.selected = self.data.e.guid
            inactiveUI.box:ForEachFrame(function(r)
                r.selectedTex:SetShown(r.data and r.data.e.guid == inactiveUI.selected)
            end)
            UpdateInactiveRemove()
        end)
    end
    row.data = d
    local e, c = d.e, row.cells
    c.name:SetText((d.alt and "    " or "") .. ClassColored(e.name, e.classFile))
    c.away:SetText(d.alt and "" or AwayText(d.hours))
    c.level:SetText(e.level or "")
    c.rank:SetText(e.rankName or "")
    c.seen:SetText(e.online and "|cff40ff40online|r" or (e.lastOnline or ""))
    c.note:SetText(e.note ~= "" and e.note or (e.officerNote ~= "" and ("|cffaaaaaa" .. e.officerNote .. "|r") or ""))
    row.selectedTex:SetShown(e.guid == inactiveUI.selected)
end

function UI.RefreshInactive()
    if not inactiveUI.box then return end
    local s = ns.db.settings
    local days = s.inactiveDays or 30
    inactiveUI.daysDD:GenerateMenu()
    inactiveUI.rankDD:GenerateMenu()
    local groups = ns.Stats.Inactive(ns.Roster.members, ns.Roster.byGUID, days, inactiveUI.rank)
    -- Class bar: a player is listed when any of their characters is a picked
    -- class (away-time still counts all of them).
    local classes = UI.SharedFilter().classes
    if classes then
        local kept = {}
        for _, g in ipairs(groups) do
            local hit = classes[g.main.classFile or ""]
            for _, alt in ipairs(g.alts) do hit = hit or classes[alt.classFile or ""] end
            if hit then kept[#kept + 1] = g end
        end
        groups = kept
    end
    local rows, chars = {}, 0
    for _, g in ipairs(groups) do
        rows[#rows + 1] = { e = g.main, hours = g.hours }
        for _, alt in ipairs(g.alts) do rows[#rows + 1] = { e = alt, hours = g.hours, alt = true } end
        chars = chars + 1 + #g.alts
    end
    if inactiveUI.selected and not ns.Roster.byGUID[inactiveUI.selected] then inactiveUI.selected = nil end
    inactiveUI.box:SetDataProvider(CreateDataProvider(rows), ScrollBoxConstants.RetainScrollPosition)
    inactiveUI.count:SetText(("%d players · %d characters"):format(#groups, chars))
    local empty
    if #ns.Roster.members == 0 then
        empty = "The guild roster hasn't loaded yet."
    elseif #groups == 0 then
        empty = classes and ("Nobody of the picked classes has been away %d days or more."):format(days)
            or ("Nobody has been away %d days or more."):format(days)
    end
    inactiveUI.empty:SetText(empty or "")
    inactiveUI.empty:SetShown(empty ~= nil)
    UpdateInactiveRemove()
end

function BuildInactivePage(page)
    local daysLabel = Label(page, "GameFontHighlight", "Away at least:")
    daysLabel:SetPoint("LEFT", page, "TOPLEFT", 18, -44)
    local daysDD = ns.Menu.Dropdown(page)
    daysDD:SetWidth(100)
    daysDD:SetPoint("LEFT", daysLabel, "RIGHT", 8, 0)
    daysDD:SetupMenu(function(_, root)
        for _, d in ipairs(INACTIVE_DAYS) do
            root:CreateRadio(d .. " days", function(v) return (ns.db.settings.inactiveDays or 30) == v end,
                function(v)
                    ns.db.settings.inactiveDays = v
                    UI.RefreshInactive()
                end, d)
        end
    end)
    Skin("Dropdown", daysDD)
    inactiveUI.daysDD = daysDD

    local rankDD = ns.Menu.Dropdown(page)
    rankDD:SetWidth(150)
    rankDD:SetPoint("LEFT", daysDD, "RIGHT", 10, 0)
    rankDD:SetupMenu(function(_, root)
        root:CreateRadio("All ranks", function() return inactiveUI.rank == nil end, function()
            inactiveUI.rank = nil
            UI.RefreshInactive()
        end)
        for order = 1, ns.Roster.numRanks or 0 do
            local name = GuildControlGetRankName(order)
            if name and not ns.IsSecret(name) then
                root:CreateRadio(name, function(v) return inactiveUI.rank == v end, function(v)
                    inactiveUI.rank = v
                    UI.RefreshInactive()
                end, order)
            end
        end
    end)
    Skin("Dropdown", rankDD)
    inactiveUI.rankDD = rankDD

    local remove = Button(page, "Remove…", 90, function()
        local e = inactiveUI.selected and ns.Roster.byGUID[inactiveUI.selected]
        if e then UI.OpenRemoveDialog(e) end
    end)
    remove:SetPoint("RIGHT", page, "TOPRIGHT", -12, -44)
    remove:SetMotionScriptsWhileDisabled(true)
    remove:SetScript("OnEnter", function(self)
        GameTooltip:SetOwner(self, "ANCHOR_BOTTOM")
        GameTooltip:SetText("Remove from the guild", 1, 1, 1)
        local e = inactiveUI.selected and ns.Roster.byGUID[inactiveUI.selected]
        if InCombatLockdown() then
            GameTooltip:AddLine("Not available in combat.", nil, nil, nil, true)
        elseif not e then
            GameTooltip:AddLine("Select a character first. Each character is removed separately.", nil, nil, nil, true)
        elseif not ns.Secure.CanRemove(e) then
            GameTooltip:AddLine("You can only remove members ranked below you.", nil, nil, nil, true)
        else
            GameTooltip:AddLine("Asks you to confirm first.", nil, nil, nil, true)
        end
        GameTooltip:Show()
    end)
    remove:SetScript("OnLeave", GameTooltip_Hide)
    inactiveUI.remove = remove

    inactiveUI.count = Label(page, "GameFontNormalSmall")
    inactiveUI.count:SetJustifyH("RIGHT")
    inactiveUI.count:SetPoint("RIGHT", remove, "LEFT", -12, 0)

    MakeClassBar(page, false)   -- no "active" toggle: this tab lists the inactive
    local inset = MakeListInset(page, LIST_TOP)
    local header = CreateFrame("Frame", nil, inset)
    header:SetPoint("TOPLEFT", 4, -2)
    header:SetPoint("TOPRIGHT", -22, -2)
    header:SetHeight(18)
    local cells = {}
    for _, col in ipairs(INACTIVE_COLUMNS) do cells[col.key] = Label(header, "GameFontNormalSmall", col.label) end
    LayoutInactiveCells(cells)
    inactiveUI.box = MakeScrollList(inset, InitInactiveRow)

    inactiveUI.empty = Label(inset, "GameFontDisable")
    inactiveUI.empty:SetPoint("CENTER")
    inactiveUI.empty:Hide()

    local hint = Label(page, "GameFontDisableSmall",
        "A player counts as away only when all of their characters are: alts are grouped under their main "
        .. "by alt links and declared mains.")
    hint:SetPoint("TOPLEFT", inset, "BOTTOMLEFT", 6, -4)
    hint:SetPoint("RIGHT", inset, "RIGHT", -6, 0)
    inset:SetPoint("BOTTOMRIGHT", -10, 26)
end

ns.On("PLAYER_REGEN_DISABLED", UpdateInactiveRemove)
ns.On("PLAYER_REGEN_ENABLED", UpdateInactiveRemove)
end

-------------------------------------------------------------------------------
-- Management page (officers only): promotion suggestions from the Guild
-- Master's guidelines (Promotions.lua). Promote is a secure button with its
-- own selection (Secure.CreatePromoteButton), one rank per click.
-------------------------------------------------------------------------------
local mgmtUI = {}
local MGMT_COLUMNS = {
    { key = "name", label = "Name", width = 180 },
    { key = "level", label = "Lvl", width = 40 },
    { key = "rank", label = "Promote to", width = 220 },
    { key = "since", label = "In the guild", width = 110 },
    { key = "seen", label = "Last seen", width = 80 },
    { key = "note", label = "Note", width = 0 },   -- the rest
}

local function LayoutMgmtCells(cells)
    local x = 6
    for _, col in ipairs(MGMT_COLUMNS) do
        local c = cells[col.key]
        c:ClearAllPoints()
        c:SetPoint("LEFT", x, 0)
        if col.width > 0 then
            c:SetWidth(col.width - 8)
            x = x + col.width
        else
            c:SetPoint("RIGHT", -6, 0)
        end
    end
end

-- "21 days" from a logged join; "21+ days" when counted from the first time
-- GG saw them (they may have been in the guild longer).
local function SinceText(days, source)
    if not days then return "|cffaaaaaaunknown|r" end
    local text = days == 1 and "1 day" or (days .. " days")
    if source == "seen" then text = days .. "+ day" .. (days == 1 and "" or "s") end
    return text
end

local function MgmtSelect(e)
    mgmtUI.selected = e and e.guid or nil
    mgmtUI.selectedRank = e and e.rankOrder or nil
    ns.Secure.ArmGroup(mgmtUI.promote, e)
    if mgmtUI.box then
        mgmtUI.box:ForEachFrame(function(r)
            r.selectedTex:SetShown(r.data and r.data.e.guid == mgmtUI.selected)
        end)
    end
end

local function InitMgmtRow(row, d)
    if not row.cells then
        row.cells = {}
        for _, col in ipairs(MGMT_COLUMNS) do row.cells[col.key] = Label(row) end
        LayoutMgmtCells(row.cells)
        RowHighlight(row)
        row.selectedTex = row:CreateTexture(nil, "BACKGROUND")
        row.selectedTex:SetAllPoints()
        row.selectedTex:SetColorTexture(0.3, 0.6, 1, 0.25)
        row:SetScript("OnClick", function(self) MgmtSelect(self.data.e) end)
        row:SetScript("OnEnter", function(self)
            local s = self.data
            GameTooltip:SetOwner(self, "ANCHOR_CURSOR_RIGHT")
            GameTooltip:SetText(s.e.name, 1, 1, 1)
            GameTooltip:AddLine("Meets the guideline for " .. (s.e.rankName or "this rank") .. ".", nil, nil, nil, true)
            if s.source == "joined" then
                GameTooltip:AddLine(("Joined %s (Audit log)."):format(date("%b %d, %Y", s.since)), nil, nil, nil, true)
            elseif s.source == "seen" then
                GameTooltip:AddLine(("Guild Gatekeeper first saw them on %s. They may have joined earlier."):format(
                    date("%b %d, %Y", s.since)), nil, nil, nil, true)
            end
            GameTooltip:Show()
        end)
        row:SetScript("OnLeave", GameTooltip_Hide)
    end
    row.data = d
    local e, c = d.e, row.cells
    c.name:SetText(ClassColored(e.name, e.classFile))
    c.level:SetText(e.level or "")
    c.rank:SetText((e.rankName or "?") .. "  |cffaaaaaa→|r  " .. (GuildControlGetRankName(d.to) or "?"))
    c.since:SetText(SinceText(d.days, d.source))
    c.seen:SetText(e.online and "|cff40ff40online|r" or (e.lastOnline or ""))
    c.note:SetText(e.note ~= "" and e.note or (e.officerNote ~= "" and ("|cffaaaaaa" .. e.officerNote .. "|r") or ""))
    local alpha = e.online and 1 or 0.6   -- offline dimmed, as on the roster
    for _, fs in pairs(c) do fs:SetAlpha(alpha) end
    row.selectedTex:SetShown(e.guid == mgmtUI.selected)
end

local function RefreshPromotions()
    if not mgmtUI.box then return end
    local now = GetServerTime()
    local list = ns.Promotions.Suggestions(ns.Roster.Narrow(ns.Roster.members, UI.SharedFilter()), now)
    for _, s in ipairs(list) do s.since = ns.Promotions.Since(s.e) end
    -- A member promoted (or otherwise moved) since being selected is
    -- deselected, so a second click can't promote them again by accident.
    local sel = mgmtUI.selected and ns.Roster.byGUID[mgmtUI.selected]
    if mgmtUI.selected and (not sel or sel.rankOrder ~= mgmtUI.selectedRank) then MgmtSelect(nil) end
    mgmtUI.box:SetDataProvider(CreateDataProvider(list), ScrollBoxConstants.RetainScrollPosition)
    mgmtUI.count:SetText(#list == 1 and "1 suggestion" or (#list .. " suggestions"))
    ns.Secure.SetGroupShown(mgmtUI.promote, CanGuildPromote and CanGuildPromote() or false)

    local _, lost = ns.Promotions.Rules()
    local empty
    if #ns.Roster.members == 0 then
        empty = "The guild roster hasn't loaded yet."
    elseif not ns.Promotions.HasRules() then
        empty = IsGuildLeader() and "No promotion guidelines yet. Click Guidelines… to set them."
            or "The Guild Master hasn't set promotion guidelines yet."
    elseif #list == 0 then
        empty = "Nobody meets the guidelines right now."
    end
    mgmtUI.empty:SetText(empty or "")
    mgmtUI.empty:SetShown(empty ~= nil)
    mgmtUI.warning:SetText(#lost > 0
        and "|cffff5555A guideline's rank was renamed or removed. Open Guidelines… to set it again.|r" or "")
end

-------------------------------------------------------------------------------
-- Guidelines dialog: one row per rank that can be promoted (rank 3 and
-- lower). The Guild Master edits; officers see them read-only.
-------------------------------------------------------------------------------
local rulesDialog

local function NumberBox(parent)
    local b = CreateFrame("EditBox", nil, parent, "InputBoxTemplate")
    b:SetSize(44, 20)
    b:SetAutoFocus(false)
    b:SetNumeric(true)
    b:SetMaxLetters(3)
    b:SetJustifyH("CENTER")
    b:SetScript("OnEnterPressed", b.ClearFocus)
    b:SetScript("OnEscapePressed", b.ClearFocus)
    Skin("EditBox", b)
    return b
end

local RULE_FIELDS = { "days", "level", "online" }

-- Layout (x from the dialog's left edge): checkbox and rank names, then
-- one number box per column, each header centered over its boxes.
local RULES_WIDTH = 540
local RULE_COLUMNS = {
    { key = "days", label = "Days in guild", x = 300 },
    { key = "level", label = "Min. level", x = 390 },
    { key = "online", label = "Max days offline", x = 480 },
}
local RULE_ROW = 30

local function RefreshRulesDialog()
    local d = rulesDialog
    local gm = IsInGuild() and IsGuildLeader()
    local rules = ns.Promotions.Rules()
    local num = GuildControlGetNumRanks() or 0
    local shown, last = 0, nil
    for i, row in ipairs(d.rows) do
        local order = i + 2
        local name = order <= num and GuildControlGetRankName(order) or nil
        if name == "" or ns.IsSecret(name) then name = nil end
        row:SetShown(name ~= nil)
        if name then
            shown, last = shown + 1, row
            row.order = order
            local r = rules[order]
            row.check:SetChecked(r ~= nil)
            row.check:SetEnabled(gm)
            row.label:SetText(name .. "  |cffaaaaaa→|r  " .. (GuildControlGetRankName(order - 1) or "?"))
            for _, k in ipairs(RULE_FIELDS) do
                row[k]:SetText(tostring(r and r[k] or (k == "days" and 14 or 0)))
                if gm then row[k]:Enable() else row[k]:Disable() end
                row[k]:SetTextColor(1, 1, 1, gm and 1 or 0.5)
            end
        end
    end
    d.none:SetShown(shown == 0)
    d.save:SetShown(gm)
    d.cancel:SetText(gm and (CANCEL or "Cancel") or (CLOSE or "Close"))
    d.byline:SetText(gm and "Tick the ranks to suggest promotions for. Leave a number at 0 for no requirement."
        or "Set by the Guild Master. Only the Guild Master can change them.")

    -- The footer note sits under the last row; the height follows the content.
    d.note:ClearAllPoints()
    d.note:SetPoint("TOPLEFT", last or d.none, "BOTTOMLEFT", last and 4 or 0, -14)
    local rowsHeight = shown > 0 and shown * RULE_ROW or 30
    d:SetHeight(math.ceil(34 + d.intro:GetStringHeight() + 8 + d.byline:GetStringHeight() + 16 + 14 + 6
        + rowsHeight + 14 + d.note:GetStringHeight() + 16 + 22 + 14))
end

local function SaveRulesDialog()
    local out = {}
    for _, row in ipairs(rulesDialog.rows) do
        if row:IsShown() and row.check:GetChecked() then
            local r = {}
            for _, k in ipairs(RULE_FIELDS) do r[k] = tonumber(row[k]:GetText()) or 0 end
            out[row.order] = r
        end
    end
    if ns.Promotions.SetRules(out) then rulesDialog:Hide() end
end

local function BuildRulesDialog()
    local d = CreateFrame("Frame", "GuildGatekeeperRulesDialog", UIParent, "ButtonFrameTemplate")
    ButtonFrameTemplate_HidePortrait(d)
    d.Inset:Hide()
    d:SetSize(RULES_WIDTH, 300)
    d:SetPoint("CENTER", 0, 60)
    d:SetFrameStrata("DIALOG")
    d:SetToplevel(true)
    d:SetClampedToScreen(true)
    d:SetMovable(true)
    d:EnableMouse(true)
    d:RegisterForDrag("LeftButton")
    d:SetScript("OnDragStart", d.StartMoving)
    d:SetScript("OnDragStop", d.StopMovingOrSizing)
    if d.SetTitle then d:SetTitle("Promotion guidelines")
    elseif d.TitleContainer then d.TitleContainer.TitleText:SetText("Promotion guidelines") end
    table.insert(UISpecialFrames, "GuildGatekeeperRulesDialog")
    -- New frames start shown; hide it so the first Show() runs OnShow (the dim).
    d:Hide()
    rulesDialog = d

    -- While it's open, GG's window behind it is dimmed (and can't be
    -- clicked), so the dialog stands out from the window it belongs to.
    -- The shade sits just under the logo, which sticks out past the window,
    -- and the logo is darkened by the same amount itself, so it dims whole.
    local DIM = 0.75
    local shade = CreateFrame("Frame", nil, frame)
    shade:SetAllPoints(frame)
    shade:SetFrameLevel(UI.badge and UI.badge:GetFrameLevel() - 1 or frame:GetFrameLevel() + 30)
    shade:EnableMouse(true)
    local dim = shade:CreateTexture(nil, "BACKGROUND")
    dim:SetAllPoints()
    dim:SetColorTexture(0, 0, 0, DIM)
    shade:Hide()
    local function SetDimmed(on)
        shade:SetShown(on)
        local v = on and (1 - DIM) or 1
        if UI.badge then UI.badge.tex:SetVertexColor(v, v, v) end
    end
    d:SetScript("OnShow", function() SetDimmed(true) end)
    d:SetScript("OnHide", function() SetDimmed(false) end)

    local textWidth = RULES_WIDTH - 32
    d.intro = Label(d, "GameFontHighlight",
        "Members who meet these guidelines are listed on the Management page as suggestions. They're only "
        .. "guidelines: Guild Gatekeeper never promotes anyone by itself, and officers who can promote may "
        .. "promote anyone they choose, whether or not they're listed.")
    d.intro:SetPoint("TOPLEFT", 16, -34)
    d.intro:SetWidth(textWidth)
    d.intro:SetWordWrap(true)
    d.byline = Label(d, "GameFontDisableSmall")
    d.byline:SetPoint("TOPLEFT", d.intro, "BOTTOMLEFT", 0, -8)
    d.byline:SetWidth(textWidth)
    d.byline:SetWordWrap(true)

    local header = CreateFrame("Frame", nil, d)
    header:SetSize(RULES_WIDTH, 14)
    header:SetPoint("TOPLEFT", d.byline, "BOTTOMLEFT", -16, -16)   -- byline sits 16 in from the edge
    local first = Label(header, "GameFontNormalSmall", "Promote from  →  to")
    first:SetPoint("LEFT", 44, 0)
    for _, col in ipairs(RULE_COLUMNS) do
        local fs = Label(header, "GameFontNormalSmall", col.label)
        fs:SetJustifyH("CENTER")
        fs:SetWidth(88)
        fs:SetPoint("CENTER", header, "LEFT", col.x, 0)
    end

    d.rows = {}
    for i = 1, (ns.Ranks.MaxRanks() - 2) do
        local row = CreateFrame("Frame", nil, d)
        row:SetSize(RULES_WIDTH - 24, 26)
        row:SetPoint("TOPLEFT", header, "BOTTOMLEFT", 12, -6 - (i - 1) * RULE_ROW)
        row.check = CreateFrame("CheckButton", nil, row, "UICheckButtonTemplate")
        row.check:SetSize(24, 24)
        row.check:SetPoint("LEFT", 0, 0)
        Skin("Checkbox", row.check)
        row.label = Label(row, "GameFontHighlight")
        row.label:SetPoint("LEFT", 32, 0)
        row.label:SetWidth(RULE_COLUMNS[1].x - 12 - 32 - 30)
        for _, col in ipairs(RULE_COLUMNS) do
            row[col.key] = NumberBox(row)
            row[col.key]:SetPoint("CENTER", row, "LEFT", col.x - 12, 0)
        end
        d.rows[i] = row
    end
    d.none = Label(d, "GameFontDisable", "This guild has no ranks that can be promoted by an officer.")
    d.none:SetPoint("TOPLEFT", header, "BOTTOMLEFT", 16, -10)

    d.note = Label(d, "GameFontDisableSmall",
        "Days in guild count from the member's join in the Audit log, or else from the day Guild Gatekeeper "
        .. "first saw them. Shared with everyone who runs Guild Gatekeeper; officers see the suggestions.")
    d.note:SetWidth(textWidth)
    d.note:SetWordWrap(true)

    d.cancel = Button(d, CANCEL or "Cancel", 90, function() d:Hide() end)
    d.cancel:SetPoint("BOTTOMRIGHT", -12, 12)
    d.save = Button(d, SAVE or "Save", 90, SaveRulesDialog)
    d.save:SetPoint("RIGHT", d.cancel, "LEFT", -8, 0)

    Skin("Shell", d)
    Skin("CloseButton", d.CloseButton)
end

function UI.OpenRulesDialog()
    if not rulesDialog then BuildRulesDialog() end
    RefreshRulesDialog()
    rulesDialog:Show()
end

local function BuildPromotionsView(page)
    local title = Label(page, "GameFontHighlight", "Members who meet the Guild Master's guidelines")
    title:SetPoint("LEFT", page, "TOPLEFT", 18, -44)

    -- Secure, so anchored to the page frame itself (never to regions).
    mgmtUI.promote = ns.Secure.CreatePromoteButton("GuildGatekeeperMgmtPromoteButton", page, "TOPRIGHT", -12, -32)
    Skin("Button", mgmtUI.promote.promote, true)

    local rules = Button(page, "Guidelines…", 110, function() UI.OpenRulesDialog() end)
    rules:SetPoint("TOPRIGHT", page, "TOPRIGHT", -130, -32)
    rules:SetScript("OnEnter", function(self)
        GameTooltip:SetOwner(self, "ANCHOR_BOTTOM")
        GameTooltip:SetText("Promotion guidelines", 1, 1, 1)
        GameTooltip:AddLine(IsGuildLeader() and "Set how long, what level, and how recently online a member "
            .. "of each rank should be before they're suggested here."
            or "See the Guild Master's guidelines.", nil, nil, nil, true)
        GameTooltip:Show()
    end)
    rules:SetScript("OnLeave", GameTooltip_Hide)

    mgmtUI.count = Label(page, "GameFontNormalSmall")
    mgmtUI.count:SetJustifyH("RIGHT")
    mgmtUI.count:SetPoint("RIGHT", rules, "LEFT", -12, 0)

    MakeClassBar(page, true)
    local inset = MakeListInset(page, LIST_TOP)
    local header = CreateFrame("Frame", nil, inset)
    header:SetPoint("TOPLEFT", 4, -2)
    header:SetPoint("TOPRIGHT", -22, -2)
    header:SetHeight(18)
    local cells = {}
    for _, col in ipairs(MGMT_COLUMNS) do cells[col.key] = Label(header, "GameFontNormalSmall", col.label) end
    LayoutMgmtCells(cells)
    mgmtUI.box = MakeScrollList(inset, InitMgmtRow)

    mgmtUI.empty = Label(inset, "GameFontDisable")
    mgmtUI.empty:SetPoint("CENTER")
    mgmtUI.empty:Hide()

    local hint = Label(page, "GameFontDisableSmall",
        "Suggestions only, from the Guild Master's guidelines. Promote anyone you think is ready, listed or not. "
        .. "Select a member, then Promote moves them up one rank.")
    hint:SetPoint("TOPLEFT", inset, "BOTTOMLEFT", 6, -4)
    hint:SetPoint("RIGHT", inset, "RIGHT", -6, 0)
    mgmtUI.warning = Label(page, "GameFontNormalSmall")
    mgmtUI.warning:SetPoint("TOPLEFT", hint, "BOTTOMLEFT", 0, -3)
    mgmtUI.warning:SetPoint("RIGHT", inset, "RIGHT", -6, 0)
    inset:SetPoint("BOTTOMRIGHT", -10, 40)
end

-------------------------------------------------------------------------------
-- Management page: Promotions and Inactive, as two tabs. Each view is its
-- own frame, shifted down below the tabs. Both views hold protected buttons
-- (Promote; Remove… opens a dialog), so switching waits until combat ends.
-------------------------------------------------------------------------------
-------------------------------------------------------------------------------
-- Recruiting (a tab of the Management page, B2·10): the guild's recruiting
-- message (Recruit.lua), the same for every officer, and Post to a channel.
-------------------------------------------------------------------------------
local BuildRecruitView   -- defined in the block below (keeps the main chunk under Lua's 200-local limit)
do
    local rc = {}

    local function MinutesAgo(seconds)
        local m = math.floor(seconds / 60)
        if m < 1 then return "just now" end
        if m < 60 then return m == 1 and "1 minute ago" or (m .. " minutes ago") end
        local h = math.floor(m / 60)
        return h == 1 and "1 hour ago" or (h .. " hours ago")
    end

    local function UpdateCount()
        if not rc.post then return end   -- still building
        local text = ns.Recruit.Clean(rc.edit:GetText())
        local n = #text
        rc.count:SetText(("%d / %d"):format(n, ns.Recruit.MAX))
        local r = ns.Recruit.Get()
        local saved = r and r.text or ""
        local changed = text ~= saved
        rc.save:SetEnabled(ns.Recruit.CanEdit() and changed)
        rc.revert:SetEnabled(rc.edit:GetText() ~= saved)
        -- Post sends the saved message, so it waits until changes are saved.
        rc.post:SetEnabled(ns.cdb.recruitChannel ~= nil and saved ~= "" and not changed)
        rc.unsaved:SetShown(changed and ns.Recruit.CanEdit())
    end

    local function PostedText(base)
        if not base then return "Pick a channel to post in." end
        local since = ns.Recruit.SincePosted(base)
        if not since then return ("Not posted in %s from this account yet."):format(base) end
        return ("Last posted in %s %s."):format(base, MinutesAgo(since))
    end

    function UI.RefreshRecruit(force)
        if not rc.edit then return end
        local r = ns.Recruit.Get()
        local canEdit = ns.Recruit.CanEdit()
        -- Don't overwrite what the player is typing (unless asked to), but a
        -- player who can't edit always sees the real message.
        local saved = r and r.text or ""
        if force or not canEdit or not rc.dirty then
            rc.edit:SetText(saved)
            rc.dirty = false
        end
        rc.edit:SetEnabled(canEdit)
        rc.edit:SetTextColor(canEdit and 1 or 0.7, canEdit and 1 or 0.7, canEdit and 1 or 0.7)
        if r and r.ts and r.text ~= "" then
            rc.info:SetText(("Last changed by %s, %s"):format(r.by or "?", date("%Y-%m-%d %H:%M", r.ts)))
        else
            rc.info:SetText(IsGuildLeader() and "No recruiting message yet. Write one above and Save."
                or "No recruiting message yet. The Guild Master writes it.")
        end
        rc.save:SetShown(canEdit)
        rc.revert:SetShown(canEdit)
        rc.readOnly:SetShown(not canEdit)
        rc.allow:SetChecked(r and r.allowOfficers or false)
        rc.allow:SetEnabled(IsGuildLeader() and true or false)
        rc.allow.Text:SetFontObject(IsGuildLeader() and "GameFontHighlight" or "GameFontDisable")
        rc.channel:GenerateMenu()
        local base = ns.cdb.recruitChannel
        rc.chatBox:SetEnabled(r ~= nil and (r.text or "") ~= "")
        rc.status:SetText(PostedText(base))
        UpdateCount()
    end

    local function DoPost(base)
        local ok, why = ns.Recruit.Post(base)
        if not ok then ns.Print(why) end
        UI.RefreshRecruit()
    end

    local function Post()
        local base = ns.cdb.recruitChannel
        if not base then return end
        local since = ns.Recruit.SincePosted(base)
        if since and since < ns.Recruit.COOLDOWN then
            StaticPopupDialogs.GUILDGATEKEEPER_REPOST = StaticPopupDialogs.GUILDGATEKEEPER_REPOST or {
                text = "You posted the recruiting message in %s %s.\n\nPost it again?",
                button1 = YES, button2 = NO,
                OnAccept = function(_, data) DoPost(data) end,   -- a click, so posting is allowed
                timeout = 0, whileDead = true, hideOnEscape = true,
            }
            ns.Menu.Popup("GUILDGATEKEEPER_REPOST", base, MinutesAgo(since), base)
            return
        end
        DoPost(base)
    end

    -- Opens the chat box with "/<channel number> <message>": Enter posts it.
    local function PutInChatBox()
        local r = ns.Recruit.Get()
        if not (r and r.text and r.text ~= "") then return end
        local c = ns.cdb.recruitChannel and ns.Recruit.FindChannel(ns.cdb.recruitChannel)
        local text = c and ("/" .. c.id .. " " .. r.text) or r.text
        local open = (ChatFrameUtil and ChatFrameUtil.OpenChat) or ChatFrame_OpenChat
        if open then open(text) end
    end

    function BuildRecruitView(page)
        local intro = Label(page, "GameFontHighlight",
            "The guild's recruiting message. Everyone who runs Guild Gatekeeper gets the same text, so every "
            .. "officer posts the same thing.")
        intro:SetPoint("TOPLEFT", 18, -40)
        intro:SetPoint("RIGHT", -18, 0)
        intro:SetWordWrap(true)

        local box = CreateFrame("Frame", nil, page, "InsetFrameTemplate")
        Skin("Inset", box)
        box:SetPoint("TOPLEFT", 12, -72)
        box:SetPoint("RIGHT", -12, 0)
        box:SetHeight(84)
        local edit = CreateFrame("EditBox", nil, box)
        edit:SetMultiLine(true)
        edit:SetAutoFocus(false)
        edit:SetFontObject(ChatFontNormal or GameFontHighlight)
        edit:SetPoint("TOPLEFT", 10, -8)
        edit:SetPoint("BOTTOMRIGHT", -10, 8)
        edit:SetMaxBytes(ns.Recruit.MAX + 1)
        edit:SetScript("OnEscapePressed", edit.ClearFocus)
        edit:SetScript("OnTextChanged", function(_, userInput)
            if userInput then rc.dirty = true end
            UpdateCount()
        end)
        box:EnableMouse(true)
        box:SetScript("OnMouseDown", function() if edit:IsEnabled() then edit:SetFocus() end end)
        rc.edit = edit

        rc.count = Label(page, "GameFontDisableSmall")
        rc.count:SetPoint("TOPRIGHT", box, "BOTTOMRIGHT", -4, -6)
        rc.count:SetJustifyH("RIGHT")

        rc.save = Button(page, SAVE or "Save", 90, function()
            if ns.Recruit.SetText(edit:GetText(), ns.Safe(UnitName("player"))) then
                edit:ClearFocus()
                UI.RefreshRecruit(true)
            end
        end)
        rc.save:SetPoint("TOPLEFT", box, "BOTTOMLEFT", 0, -6)
        rc.revert = Button(page, "Undo changes", 110, function()
            edit:ClearFocus()
            UI.RefreshRecruit(true)
        end)
        rc.revert:SetPoint("LEFT", rc.save, "RIGHT", 8, 0)
        rc.readOnly = Label(page, "GameFontDisableSmall",
            "Only the Guild Master can change it (or officers, if the Guild Master allows it).")
        rc.readOnly:SetPoint("TOPLEFT", box, "BOTTOMLEFT", 4, -10)
        rc.info = Label(page, "GameFontDisableSmall")
        rc.info:SetPoint("TOPLEFT", rc.save, "BOTTOMLEFT", 4, -8)

        local allow = CreateFrame("CheckButton", nil, page, "UICheckButtonTemplate")
        allow:SetSize(24, 24)
        allow:SetPoint("TOPLEFT", rc.info, "BOTTOMLEFT", -6, -8)
        allow.Text:ClearAllPoints()
        allow.Text:SetPoint("LEFT", allow, "RIGHT", 4, 0)
        allow.Text:SetText("Officers can change the message")
        allow:SetMotionScriptsWhileDisabled(true)
        allow:SetScript("OnClick", function(self)
            ns.Recruit.SetAllowOfficers(self:GetChecked(), ns.Safe(UnitName("player")))
            UI.RefreshRecruit()
        end)
        allow:SetScript("OnEnter", function(self)
            GameTooltip:SetOwner(self, "ANCHOR_RIGHT")
            GameTooltip:SetText("Officers can change the message", 1, 1, 1)
            GameTooltip:AddLine("Off: only the Guild Master edits it. Officers can always post it.", nil, nil, nil, true)
            if not IsGuildLeader() then GameTooltip:AddLine("Only the Guild Master can change this.", 1, 0.3, 0.3, true) end
            GameTooltip:Show()
        end)
        allow:SetScript("OnLeave", GameTooltip_Hide)
        Skin("Checkbox", allow)
        rc.allow = allow

        local postTitle = Label(page, "GameFontNormal", "Post it")
        postTitle:SetPoint("TOPLEFT", allow, "BOTTOMLEFT", 6, -18)
        local chLabel = Label(page, "GameFontHighlight", "Channel:")
        chLabel:SetPoint("TOPLEFT", postTitle, "BOTTOMLEFT", 0, -14)
        local dd = ns.Menu.Dropdown(page)
        dd:SetWidth(200)
        dd:SetPoint("LEFT", chLabel, "RIGHT", 10, 0)
        dd:SetDefaultText("Pick a channel")
        dd:SetupMenu(function(_, root)
            local list = ns.Recruit.Channels()
            if #list == 0 then root:CreateTitle("You aren't in any channels") end
            for _, c in ipairs(list) do
                root:CreateRadio(c.id .. ". " .. c.base,
                    function(base) return ns.cdb.recruitChannel == base end,
                    function(base)
                        ns.cdb.recruitChannel = base
                        UI.RefreshRecruit()
                    end, c.base)
            end
        end)
        Skin("Dropdown", dd)
        rc.channel = dd
        rc.post = Button(page, "Post", 80, Post)
        rc.post:SetPoint("LEFT", dd, "RIGHT", 10, 0)
        rc.post:SetScript("OnEnter", function(self)
            GameTooltip:SetOwner(self, "ANCHOR_RIGHT")
            GameTooltip:SetText("Post the recruiting message", 1, 1, 1)
            GameTooltip:AddLine("Sends it to the channel now, as you. If you posted there in the last "
                .. "10 minutes, you're asked first.", nil, nil, nil, true)
            GameTooltip:Show()
        end)
        rc.post:SetScript("OnLeave", GameTooltip_Hide)
        rc.chatBox = Button(page, "Put in chat box", 130, PutInChatBox)
        rc.chatBox:SetPoint("LEFT", rc.post, "RIGHT", 8, 0)
        rc.chatBox:SetScript("OnEnter", function(self)
            GameTooltip:SetOwner(self, "ANCHOR_RIGHT")
            GameTooltip:SetText("Put in chat box", 1, 1, 1)
            GameTooltip:AddLine("Opens the chat box with the message (and the channel), so you can change it "
                .. "before pressing Enter.", nil, nil, nil, true)
            GameTooltip:Show()
        end)
        rc.chatBox:SetScript("OnLeave", GameTooltip_Hide)
        rc.status = Label(page, "GameFontDisableSmall")
        rc.status:SetPoint("TOPLEFT", chLabel, "BOTTOMLEFT", 0, -14)
        rc.unsaved = Label(page, "GameFontNormalSmall", "Save your changes to post them.")
        rc.unsaved:SetPoint("LEFT", rc.chatBox, "RIGHT", 12, 0)
        rc.unsaved:Hide()

        page:SetScript("OnShow", function() UI.RefreshRecruit() end)
        ns.Recruit.onReceived = function()
            if page:IsVisible() then UI.RefreshRecruit() end
        end
    end
end

-------------------------------------------------------------------------------
-- Raids (a tab of the Management page, B3·13): plan raid groups. Members
-- on the left (the class bar and "active" filter apply); groups of five
-- on the right. Drag a member into a slot (or click a member, then a slot),
-- drag between slots to move or swap, right-click a slot to empty it.
-- Plans are saved by name on this computer and can be shared with the
-- other officers online (Raids.lua).
-------------------------------------------------------------------------------
local BuildRaidsView   -- defined in the block below (keeps the main chunk under Lua's 200-local limit)
do
local rd = { slots = {}, boxes = {} }
local RAID_LIST_WIDTH = 300
local SLOT_H, BOX_W, BOX_GAP = 18, 160, 8
local ROLE_TAG = { TANK = "|cff5999ffT|r", HEALER = "|cff4de666H|r", DAMAGER = "|cffff6659D|r" }

local function Plan()
    local g = ns.GuildData()
    if not g then return nil end
    if not (g.raidDraft and g.raidDraft.slots) then g.raidDraft = ns.Raids.New(10) end
    return g.raidDraft
end

local function MarkChanged()
    local p = Plan()
    if p then p.changed = true end
end

local function PickedText()
    local e = rd.picked and ns.Roster.byGUID[rd.picked]
    return e and e.name
end

local function MemberLabel(guid)
    local e = ns.Roster.byGUID[guid]
    if not e then return "|cff8a8a8a(left the guild)|r" end
    local tag = ROLE_TAG[e.role or ""] or "|cff8a8a8a?|r"
    local name = ClassColored(e.name, e.classFile)
    if not e.online then name = name .. " |cff8a8a8a(off)|r" end
    return tag .. " " .. name
end

-- Dragging: a label follows the cursor; dropping finds the slot under it.
local function DragFrame()
    if rd.drag then return rd.drag end
    local f = CreateFrame("Frame", nil, UIParent)
    f:SetFrameStrata("TOOLTIP")
    f:SetSize(160, 18)
    f.text = f:CreateFontString(nil, "OVERLAY", "GameFontHighlight")
    f.text:SetPoint("LEFT")
    f:SetScript("OnUpdate", function(self)
        local x, y = GetCursorPosition()
        local s = UIParent:GetEffectiveScale()
        self:ClearAllPoints()
        self:SetPoint("LEFT", UIParent, "BOTTOMLEFT", x / s + 14, y / s)
    end)
    f:Hide()
    rd.drag = f
    return f
end

local function StartDrag(guid)
    if not guid then return end
    rd.dragGUID = guid
    local f = DragFrame()
    f.text:SetText(MemberLabel(guid))
    f:Show()
end

local function StopDrag()
    local guid = rd.dragGUID
    rd.dragGUID = nil
    if rd.drag then rd.drag:Hide() end
    if not guid then return end
    local plan = Plan()
    if not plan then return end
    for i, slot in ipairs(rd.slots) do
        if slot:IsVisible() and slot:IsMouseOver() then
            if ns.Raids.Place(plan, guid, i) then MarkChanged() end
            UI.RefreshRaids()
            return
        end
    end
    -- Dropped back on the member list: take them out of the plan.
    if rd.listInset and rd.listInset:IsMouseOver() and ns.Raids.Unplace(plan, guid) then MarkChanged() end
    UI.RefreshRaids()
end

local function InitMemberRow(row, e)
    if not row.name then
        row.name = Label(row, "GameFontHighlight")
        row.name:SetPoint("LEFT", 8, 0)
        row.name:SetWidth(170)
        row.level = Label(row)
        row.level:SetPoint("LEFT", 182, 0)
        row.level:SetWidth(30)
        row.where = Label(row)
        row.where:SetPoint("LEFT", 216, 0)
        row.where:SetPoint("RIGHT", -6, 0)
        RowHighlight(row)
        row.selectedTex = row:CreateTexture(nil, "BACKGROUND")
        row.selectedTex:SetAllPoints()
        row.selectedTex:SetColorTexture(0.3, 0.6, 1, 0.25)
        row:RegisterForClicks("LeftButtonUp", "RightButtonUp")
        row:RegisterForDrag("LeftButton")
        row:SetScript("OnClick", function(self, button)
            local guid = self.data.guid
            if button == "RightButton" then
                UI.OpenMemberMenu(self, self.data)
                return
            end
            -- Click: pick them (then click a slot); a double pick adds them to the first free slot.
            if rd.picked == guid then
                rd.picked = nil
                local plan = Plan()
                if plan and ns.Raids.Add(plan, guid) then MarkChanged() end
            else
                rd.picked = guid
            end
            UI.RefreshRaids()
        end)
        row:SetScript("OnDragStart", function(self) StartDrag(self.data.guid) end)
        row:SetScript("OnDragStop", StopDrag)
    end
    row.data = e
    local plan = Plan()
    local slot = plan and ns.Raids.SlotOf(plan, e.guid)
    local tag = ROLE_TAG[e.role or ""] or "|cff8a8a8a?|r"
    row.name:SetText(tag .. " " .. ClassColored(e.name, e.classFile))
    row.level:SetText(e.level or "")
    if slot then
        row.where:SetText(("|cffffd100group %d|r"):format(math.floor((slot - 1) / 5) + 1))
    else
        row.where:SetText(e.online and "|cff40ff40online|r" or (e.lastOnline or ""))
    end
    local alpha = slot and 0.55 or (e.online and 1 or 0.75)
    row.name:SetAlpha(alpha)
    row.level:SetAlpha(alpha)
    row.selectedTex:SetShown(rd.picked == e.guid)
end

local function SlotClick(self, button)
    local plan = Plan()
    if not plan then return end
    local guid = plan.slots[self.index]
    if button == "RightButton" then
        if guid then
            plan.slots[self.index] = nil
            MarkChanged()
        end
        rd.picked = nil
    elseif rd.picked then
        if ns.Raids.Place(plan, rd.picked, self.index) then MarkChanged() end
        rd.picked = nil
    elseif guid then
        rd.picked = guid   -- pick it up, then click another slot to move or swap
    end
    UI.RefreshRaids()
end

local function Slot(parent, index)
    local b = CreateFrame("Button", nil, parent)
    b:SetHeight(SLOT_H)
    b.index = index
    local bg = b:CreateTexture(nil, "BACKGROUND")
    bg:SetAllPoints()
    bg:SetColorTexture(1, 1, 1, 0.04)
    b.picked = b:CreateTexture(nil, "BORDER")
    b.picked:SetAllPoints()
    b.picked:SetColorTexture(0.3, 0.6, 1, 0.3)
    RowHighlight(b)
    b.text = Label(b, "GameFontHighlightSmall")
    b.text:SetPoint("LEFT", 4, 0)
    b.text:SetPoint("RIGHT", -4, 0)
    b:RegisterForClicks("LeftButtonUp", "RightButtonUp")
    b:RegisterForDrag("LeftButton")
    b:SetScript("OnClick", SlotClick)
    b:SetScript("OnDragStart", function(self)
        local plan = Plan()
        StartDrag(plan and plan.slots[self.index])
    end)
    b:SetScript("OnDragStop", StopDrag)
    b:SetScript("OnEnter", function(self)
        local plan = Plan()
        local e = plan and plan.slots[self.index] and ns.Roster.byGUID[plan.slots[self.index]]
        if not e then return end
        GameTooltip:SetOwner(self, "ANCHOR_RIGHT")
        GameTooltip:SetText(ClassColored(e.name, e.classFile))
        GameTooltip:AddLine(("Level %s %s"):format(e.level or "?", e.specName or e.className or ""), 1, 1, 1)
        GameTooltip:AddLine("Drag to move or swap. Right-click to take out.", 0.6, 0.6, 0.6, true)
        GameTooltip:Show()
    end)
    b:SetScript("OnLeave", GameTooltip_Hide)
    return b
end

local function LayoutGroups(size)
    local groups = size / 5
    local perRow = math.min(groups, 4)
    for g, box in ipairs(rd.boxes) do
        local shown = g <= groups
        box:SetShown(shown)
        if shown then
            local col, row = (g - 1) % perRow, math.floor((g - 1) / perRow)
            box:ClearAllPoints()
            box:SetPoint("TOPLEFT", rd.grid, "TOPLEFT", col * (BOX_W + BOX_GAP), -row * (SLOT_H * 5 + 30))
        end
    end
    for i, slot in ipairs(rd.slots) do slot:SetShown(i <= size) end
end

-- Name prompt for Save.
local saveDialog
local function AskName(initial, onSave)
    if not saveDialog then
        local d = BuildActionDialog("GuildGatekeeperRaidSaveDialog", "Save raid plan", 140)
        d.prompt:SetText("Plan name (saving under an existing name replaces it):")
        local edit = CreateFrame("EditBox", nil, d, "InputBoxTemplate")
        edit:SetSize(300, 20)
        edit:SetPoint("TOPLEFT", d.prompt, "BOTTOMLEFT", 6, -10)
        edit:SetAutoFocus(false)
        edit:SetMaxBytes(ns.Raids.NAME_MAX + 1)
        Skin("EditBox", edit)
        local function Save()
            local name = ns.Raids.CleanName(edit:GetText())
            if name == "" then return end
            d:Hide()
            if d.onSave then d.onSave(name) end
        end
        edit:SetScript("OnEnterPressed", Save)
        edit:SetScript("OnEscapePressed", function() d:Hide() end)
        d.save = Button(d, SAVE or "Save", 90, Save)
        d.save:SetPoint("RIGHT", d.cancel, "LEFT", -8, 0)
        d.edit = edit
        table.insert(UISpecialFrames, "GuildGatekeeperRaidSaveDialog")   -- Esc closes it
        saveDialog = d
    end
    saveDialog.onSave = onSave
    saveDialog.edit:SetText(initial or "")
    saveDialog:Show()
    saveDialog.edit:SetFocus()
    saveDialog.edit:HighlightText()
end

local function InvitableOnline(plan)
    local out = {}
    for i = 1, plan.size do
        local e = plan.slots[i] and ns.Roster.byGUID[plan.slots[i]]
        if e and e.online and not e.isSelf then out[#out + 1] = e end
    end
    return out
end

function UI.RefreshRaids()
    if not rd.list then return end
    local plan = Plan()
    if not plan then return end
    if rd.picked and not ns.Roster.byGUID[rd.picked] then rd.picked = nil end
    LayoutGroups(plan.size)
    rd.size:GenerateMenu()
    rd.plans:GenerateMenu()

    local members = ns.Roster.Narrow(ns.Roster.members, UI.SharedFilter())
    local list = {}
    for _, e in ipairs(members) do list[#list + 1] = e end
    table.sort(list, function(a, b)
        if (a.online and true or false) ~= (b.online and true or false) then return a.online == true end
        if (a.level or 0) ~= (b.level or 0) then return (a.level or 0) > (b.level or 0) end
        return a.name < b.name
    end)
    rd.list:SetDataProvider(CreateDataProvider(list), ScrollBoxConstants.RetainScrollPosition)

    for i = 1, plan.size do
        local slot, guid = rd.slots[i], plan.slots[i]
        slot.text:SetText(guid and MemberLabel(guid) or "|cff555555empty|r")
        slot.picked:SetShown(guid ~= nil and guid == rd.picked)
    end
    for g, box in ipairs(rd.boxes) do
        if g <= plan.size / 5 then
            local n = 0
            for i = (g - 1) * 5 + 1, g * 5 do if plan.slots[i] then n = n + 1 end end
            box.title:SetText(("Group %d  |cff8a8a8a%d/5|r"):format(g, n))
        end
    end

    local s = ns.Raids.Summary(plan, ns.Roster.byGUID)
    rd.summary:SetText(("%d / %d placed  ·  |cff5999ffTanks %d|r  ·  |cff4de666Healers %d|r  ·  |cffff6659DPS %d|r%s"):format(
        s.filled, plan.size, s.roles.TANK, s.roles.HEALER, s.roles.DAMAGER,
        s.roles.unknown > 0 and ("  ·  |cff8a8a8aunknown %d|r"):format(s.roles.unknown) or ""))
    rd.warnings:SetText(#s.warnings > 0 and ("|cffff5555Plan " .. table.concat(s.warnings, ", ") .. ".|r") or
        (s.filled > 0 and "|cff40ff40Roles covered.|r" or ""))
    local classes = {}
    for file, n in pairs(s.classes) do classes[#classes + 1] = { file = file, n = n } end
    table.sort(classes, function(a, b) return a.n > b.n or (a.n == b.n and a.file < b.file) end)
    local parts = {}
    for _, c in ipairs(classes) do
        local name = (LOCALIZED_CLASS_NAMES_MALE and LOCALIZED_CLASS_NAMES_MALE[c.file]) or c.file
        parts[#parts + 1] = ClassColored(name .. " " .. c.n, c.file)
    end
    rd.classes:SetText(table.concat(parts, "  "))

    local online = InvitableOnline(plan)
    rd.invite:SetText(("Invite %d online"):format(#online))
    rd.invite:SetEnabled(#online > 0 and ns.Group.CanInvite())
    rd.share:SetEnabled(s.filled > 0)
    rd.delete:SetEnabled(plan.name ~= nil and ns.Raids.Has(plan.name))
    local title = plan.name and ("Plan: |cffffffff%s|r"):format(plan.name) or "Plan: |cffffffffnot saved yet|r"
    if plan.changed and plan.name then title = title .. "  |cffffd100(changed: Save to keep it)|r" end
    rd.title:SetText(title)
    local who = PickedText()
    rd.hint:SetText(who and ("Picked %s: click a slot to place them (click them again to add to the first free slot)."):format(who)
        or "Drag members into groups, or click a member and then a slot. Drag between slots to move or swap; right-click a slot to empty it.")
end

local function LoadPlan(name)
    local g = ns.GuildData()
    local p = g and ns.Raids.Load(name)
    if not p then return end
    g.raidDraft = p
    rd.picked = nil
    UI.RefreshRaids()
end

function BuildRaidsView(page)
    local sizeLabel = Label(page, "GameFontHighlight", "Size:")
    sizeLabel:SetPoint("LEFT", page, "TOPLEFT", 18, -44)
    rd.size = ns.Menu.Dropdown(page, 90)
    rd.size:SetPoint("LEFT", sizeLabel, "RIGHT", 8, 0)
    rd.size:SetupMenu(function(_, root)
        for _, n in ipairs(ns.Raids.SIZES) do
            root:CreateRadio(("%d players"):format(n), function(v) local p = Plan(); return p and p.size == v end,
                function(v)
                    local p = Plan()
                    if not p then return end
                    local dropped = ns.Raids.Resize(p, v)
                    if dropped > 0 then ns.Print(("%d member%s didn't fit in %d and left the plan."):format(
                        dropped, dropped == 1 and "" or "s", v)) end
                    MarkChanged()
                    UI.RefreshRaids()
                end, n)
        end
    end)
    Skin("Dropdown", rd.size)

    rd.plans = ns.Menu.Dropdown(page, 190)
    rd.plans:SetPoint("LEFT", rd.size, "RIGHT", 14, 0)
    rd.plans:SetDefaultText("Saved plans")
    rd.plans:SetupMenu(function(_, root)
        root:CreateButton("New empty plan", function()
            local g = ns.GuildData()
            if not g then return end
            local size = Plan() and Plan().size or 10
            g.raidDraft = ns.Raids.New(size)
            rd.picked = nil
            UI.RefreshRaids()
        end)
        local saved = ns.Raids.List()
        if #saved > 0 then root:CreateDivider() end
        for _, p in ipairs(saved) do
            root:CreateButton(("%s  |cff8a8a8a%d/%d|r"):format(p.name, p.count, p.size), function() LoadPlan(p.name) end)
        end
    end)
    Skin("Dropdown", rd.plans)

    local save = Button(page, SAVE or "Save", 70, function()
        local p = Plan()
        if not p then return end
        AskName(p.name, function(name)
            p = Plan()   -- the draft as it is now, not when the dialog opened
            if not p then return end
            local saved = ns.Raids.Save(name, p)
            if saved then
                p.name, p.changed = saved, nil
                UI.RefreshRaids()
            end
        end)
    end)
    save:SetPoint("LEFT", rd.plans, "RIGHT", 10, 0)
    StaticPopupDialogs.GUILDGATEKEEPER_DELETE_RAID_PLAN = {
        text = "Delete the saved raid plan \"%s\"?",
        button1 = DELETE or "Delete",
        button2 = CANCEL or "Cancel",
        OnAccept = function(_, name)
            local p = Plan()
            if ns.Raids.Delete(name) and p and p.name == name then p.name = nil end
            UI.RefreshRaids()
        end,
        timeout = 0,
        whileDead = true,
        hideOnEscape = true,
    }
    rd.delete = Button(page, DELETE or "Delete", 70, function()
        local p = Plan()
        if p and p.name and ns.Raids.Has(p.name) then
            ns.Menu.Popup("GUILDGATEKEEPER_DELETE_RAID_PLAN", p.name, nil, p.name)
        end
    end)
    rd.delete:SetPoint("LEFT", save, "RIGHT", 6, 0)
    rd.share = Button(page, "Share", 70, function()
        local p = Plan()
        if not p then return end
        local n = ns.Comms.ShareRaidPlan(p, p.name or "Raid plan")
        ns.Print(n > 0 and ("shared the plan with %d officer%s online."):format(n, n == 1 and "" or "s")
            or "no other officer running Guild Gatekeeper is online to share with.")
    end)
    rd.share:SetPoint("LEFT", rd.delete, "RIGHT", 6, 0)
    rd.share:SetScript("OnEnter", function(self)
        GameTooltip:SetOwner(self, "ANCHOR_BOTTOM")
        GameTooltip:SetText("Share with officers", 1, 1, 1)
        GameTooltip:AddLine("Sends this plan to the officers online who run Guild Gatekeeper. It shows up in their "
            .. "Saved plans as \"name (from you)\". It's a copy: later changes aren't sent.", nil, nil, nil, true)
        GameTooltip:Show()
    end)
    rd.share:SetScript("OnLeave", GameTooltip_Hide)
    local clear = Button(page, "Clear", 70, function()
        local p = Plan()
        if not p then return end
        ns.Raids.Clear(p)
        MarkChanged()
        rd.picked = nil
        UI.RefreshRaids()
    end)
    clear:SetPoint("LEFT", rd.share, "RIGHT", 6, 0)
    rd.invite = Button(page, "Invite", 130, function()
        local p = Plan()
        if p then ns.Group.InviteMany(InvitableOnline(p)) end
    end)
    rd.invite:SetPoint("RIGHT", page, "TOPRIGHT", -12, -44)
    rd.invite:SetScript("OnEnter", function(self)
        GameTooltip:SetOwner(self, "ANCHOR_BOTTOM")
        GameTooltip:SetText("Invite this plan", 1, 1, 1)
        GameTooltip:AddLine("Invites everyone in the plan who is online, a few at a time; the group becomes a raid "
            .. "once someone accepts. Arrange the raid's groups yourself afterwards.", nil, nil, nil, true)
        GameTooltip:Show()
    end)
    rd.invite:SetScript("OnLeave", GameTooltip_Hide)

    MakeClassBar(page, true)
    local inset = MakeListInset(page, LIST_TOP)
    inset:ClearAllPoints()
    inset:SetPoint("TOPLEFT", 10, LIST_TOP)
    inset:SetPoint("BOTTOMLEFT", 10, 26)
    inset:SetWidth(RAID_LIST_WIDTH)
    local h1 = Label(inset, "GameFontNormalSmall", "Member")
    h1:SetPoint("TOPLEFT", 12, -5)
    local h2 = Label(inset, "GameFontNormalSmall", "Lvl")
    h2:SetPoint("TOPLEFT", 186, -5)
    rd.listInset = inset
    rd.list = MakeScrollList(inset, InitMemberRow)

    rd.title = Label(page, "GameFontNormal")
    rd.title:SetPoint("TOPLEFT", inset, "TOPRIGHT", 14, -2)
    rd.grid = CreateFrame("Frame", nil, page)
    rd.grid:SetPoint("TOPLEFT", inset, "TOPRIGHT", 14, -24)
    rd.grid:SetSize(4 * BOX_W + 3 * BOX_GAP, 2 * (SLOT_H * 5 + 30))
    for g = 1, 8 do
        local box = CreateFrame("Frame", nil, rd.grid)
        box:SetSize(BOX_W, SLOT_H * 5 + 22)
        box.title = Label(box, "GameFontNormalSmall")
        box.title:SetPoint("TOPLEFT", 2, 0)
        for s = 1, 5 do
            local index = (g - 1) * 5 + s
            local slot = Slot(box, index)
            slot:SetPoint("TOPLEFT", 0, -16 - (s - 1) * SLOT_H)
            slot:SetPoint("RIGHT", 0, 0)
            rd.slots[index] = slot
        end
        rd.boxes[g] = box
    end
    rd.summary = Label(page, "GameFontHighlight")
    rd.summary:SetPoint("TOPLEFT", rd.grid, "BOTTOMLEFT", 0, -6)
    rd.warnings = Label(page, "GameFontHighlightSmall")
    rd.warnings:SetPoint("TOPLEFT", rd.summary, "BOTTOMLEFT", 0, -6)
    rd.classes = Label(page, "GameFontHighlightSmall")
    rd.classes:SetPoint("TOPLEFT", rd.warnings, "BOTTOMLEFT", 0, -6)
    rd.classes:SetPoint("RIGHT", page, "RIGHT", -12, 0)
    rd.classes:SetWordWrap(true)
    rd.hint = Label(page, "GameFontDisableSmall")
    rd.hint:SetPoint("TOPLEFT", inset, "BOTTOMLEFT", 6, -4)
    rd.hint:SetPoint("RIGHT", page, "RIGHT", -12, 0)

    -- A drag never outlives the view (Esc mid-drag, a tab switch).
    page:HookScript("OnHide", function()
        rd.dragGUID = nil
        if rd.drag then rd.drag:Hide() end
    end)

    ns.Raids.onReceived = function(name, sender)
        ns.Print(("%s shared the raid plan \"%s\". Load it from Management > Raids > Saved plans."):format(
            (tostring(sender):gsub("%-.*$", "")), name))
        if page:IsVisible() then UI.RefreshRaids() end
    end
end
end

local MGMT_VIEWS = {
    { key = "promotions", label = "Promotions" },
    { key = "inactive", label = "Inactive" },
    { key = "recruiting", label = "Recruiting" },
    { key = "raids", label = "Raids" },
}
local MGMT_TAB_HEIGHT = 30

local function MgmtView()
    local v = ns.cdb.mgmtView
    return (v == "inactive" or v == "promotions" or v == "recruiting" or v == "raids") and v or "promotions"
end

function UI.RefreshManagement()
    if not mgmtUI.views then return end
    local view = MgmtView()
    for _, t in ipairs(mgmtUI.tabs) do
        local on = t.key == view
        t.bar:SetShown(on)
        if on then t.label:SetTextColor(1, 0.82, 0) else t.label:SetTextColor(0.62, 0.62, 0.62) end
    end
    if not InCombatLockdown() then
        for key, f in pairs(mgmtUI.views) do f:SetShown(key == view) end
    end
    if view == "inactive" then UI.RefreshInactive()
    elseif view == "recruiting" then UI.RefreshRecruit()
    elseif view == "raids" then UI.RefreshRaids()
    else RefreshPromotions() end
end

function UI.SetManagementView(key)
    if InCombatLockdown() then
        ns.Print("Management tabs can't be switched during combat.")
        return
    end
    ns.cdb.mgmtView = key
    UI.RefreshManagement()
end

local function BuildManagementPage(page)
    mgmtUI.tabs, mgmtUI.views = {}, {}
    local prev
    for _, v in ipairs(MGMT_VIEWS) do
        local t = CreateFrame("Button", nil, page)
        t:SetHeight(24)
        t.key = v.key
        t.label = t:CreateFontString(nil, "OVERLAY", "GameFontNormal")
        t.label:SetPoint("CENTER", 0, 1)
        t.label:SetText(v.label)
        t:SetWidth(t.label:GetStringWidth() + 28)
        if prev then t:SetPoint("LEFT", prev, "RIGHT", 4, 0) else t:SetPoint("LEFT", page, "TOPLEFT", 10, -44) end
        t.bar = t:CreateTexture(nil, "ARTWORK")
        t.bar:SetPoint("BOTTOMLEFT", 6, 0)
        t.bar:SetPoint("BOTTOMRIGHT", -6, 0)
        t.bar:SetHeight(2)
        t.bar:SetColorTexture(1, 0.82, 0, 1)
        local hl = t:CreateTexture(nil, "HIGHLIGHT")
        hl:SetAllPoints()
        hl:SetColorTexture(1, 1, 1, 0.05)
        t:SetScript("OnClick", function(self) UI.SetManagementView(self.key) end)
        mgmtUI.tabs[#mgmtUI.tabs + 1] = t
        prev = t

        local f = CreateFrame("Frame", nil, page)
        f:SetPoint("TOPLEFT", 0, -MGMT_TAB_HEIGHT)
        f:SetPoint("BOTTOMRIGHT")
        f:Hide()
        mgmtUI.views[v.key] = f
    end
    local line = page:CreateTexture(nil, "ARTWORK")
    line:SetColorTexture(1, 1, 1, 0.08)
    line:SetHeight(1)
    line:SetPoint("TOPLEFT", page, "TOPLEFT", 10, -57)
    line:SetPoint("TOPRIGHT", page, "TOPRIGHT", -10, -57)

    BuildPromotionsView(mgmtUI.views.promotions)
    BuildInactivePage(mgmtUI.views.inactive)
    BuildRecruitView(mgmtUI.views.recruiting)
    BuildRaidsView(mgmtUI.views.raids)
    mgmtUI.views[MgmtView()]:Show()
end

-------------------------------------------------------------------------------
-- Levels page: Leveling (who is close to the cap, B2·6) and Charts (B2·7),
-- as two tabs like Management. History comes from Levels.lua (this
-- computer's own roster scans).
-------------------------------------------------------------------------------
local BuildLevelsPage   -- defined in the block below (keeps the main chunk under Lua's 200-local limit)
do
local levelsUI = { views = {}, tabs = {} }
local LEVELS_VIEWS = {
    { key = "leveling", label = "Leveling" },
    { key = "charts", label = "Charts" },
}
local LEVEL_COLUMNS = {
    { key = "name", label = "Name", width = 180 },
    { key = "level", label = "Lvl", width = 40 },
    { key = "class", label = "Class", width = 110 },
    { key = "rank", label = "Rank", width = 140 },
    { key = "up", label = "Last level-up", width = 120 },
    { key = "gained", label = "Last 7 days", width = 90 },
    { key = "seen", label = "Last seen", width = 80 },
}

local function LayoutLevelCells(cells)
    local x = 6
    for _, col in ipairs(LEVEL_COLUMNS) do
        local c = cells[col.key]
        c:ClearAllPoints()
        c:SetPoint("LEFT", x, 0)
        c:SetWidth(col.width - 8)
        x = x + col.width
    end
end

local function InitLevelRow(row, d)
    if not row.cells then
        row.cells = {}
        for _, col in ipairs(LEVEL_COLUMNS) do row.cells[col.key] = Label(row) end
        LayoutLevelCells(row.cells)
        RowHighlight(row)
        row:RegisterForClicks("LeftButtonUp", "RightButtonUp")
        row:SetScript("OnClick", function(self, button)
            if button == "RightButton" then UI.OpenMemberMenu(self, self.data.e) end
        end)
    end
    row.data = d
    local e, c = d.e, row.cells
    c.name:SetText(ClassColored(e.name, e.classFile))
    c.level:SetText(e.level or "")
    c.class:SetText(e.className or "")
    c.rank:SetText(e.rankName or "")
    c.up:SetText(d.lastUp and date("%Y-%m-%d", d.lastUp) or "|cff8a8a8a—|r")
    if d.gained == nil then
        c.gained:SetText("|cff8a8a8a—|r")
    elseif d.gained > 0 then
        c.gained:SetText("|cff40ff40+" .. d.gained .. "|r")
    else
        c.gained:SetText("0")
    end
    c.seen:SetText(e.online and "|cff40ff40online|r" or (e.lastOnline or ""))
    local alpha = e.online and 1 or 0.6
    for _, fs in pairs(c) do fs:SetAlpha(alpha) end
end

local function RefreshLeveling()
    if not levelsUI.box then return end
    local s = ns.db.settings
    levelsUI.mains:SetChecked(s.levelsMainsOnly == true)
    local g = ns.GuildData()
    local cap = ns.Levels.Cap()
    local members = ns.Roster.Narrow(ns.Roster.members, UI.SharedFilter())
    local rows = ns.Levels.Close(members, g and g.members, cap, GetServerTime(), { mainsOnly = s.levelsMainsOnly })
    levelsUI.box:SetDataProvider(CreateDataProvider(rows), ScrollBoxConstants.RetainScrollPosition)
    levelsUI.count:SetText(("%d within %d levels of %d"):format(#rows, ns.Levels.RANGE, cap))
    local empty
    if #ns.Roster.members == 0 then
        empty = "The guild roster hasn't loaded yet."
    elseif #rows == 0 then
        empty = ("Nobody is between level %d and %d right now."):format(cap - ns.Levels.RANGE, cap - 1)
    end
    levelsUI.empty:SetText(empty or "")
    levelsUI.empty:SetShown(empty ~= nil)
end

local function BuildLevelingView(page)
    local mains = CreateFrame("CheckButton", nil, page, "UICheckButtonTemplate")
    mains:SetSize(24, 24)
    mains:SetPoint("LEFT", page, "TOPLEFT", 14, -44)
    mains.Text:ClearAllPoints()
    mains.Text:SetPoint("LEFT", mains, "RIGHT", 4, 0)
    mains.Text:SetText("Mains only")
    mains:SetScript("OnClick", function(self)
        ns.db.settings.levelsMainsOnly = self:GetChecked() or nil
        RefreshLeveling()
    end)
    mains:HookScript("OnEnter", function(self)
        GameTooltip:SetOwner(self, "ANCHOR_BOTTOM")
        GameTooltip:SetText("Mains only", 1, 1, 1)
        GameTooltip:AddLine("Leaves out characters linked or declared as alts.", nil, nil, nil, true)
        GameTooltip:Show()
    end)
    mains:HookScript("OnLeave", GameTooltip_Hide)
    Skin("Checkbox", mains)
    levelsUI.mains = mains

    levelsUI.count = Label(page, "GameFontNormalSmall")
    levelsUI.count:SetJustifyH("RIGHT")
    levelsUI.count:SetPoint("RIGHT", page, "TOPRIGHT", -16, -44)

    MakeClassBar(page, true)
    local inset = MakeListInset(page, LIST_TOP)
    inset:SetPoint("BOTTOMRIGHT", -10, 30)
    local header = CreateFrame("Frame", nil, inset)
    header:SetPoint("TOPLEFT", 4, -2)
    header:SetPoint("TOPRIGHT", -22, -2)
    header:SetHeight(18)
    local cells = {}
    for _, col in ipairs(LEVEL_COLUMNS) do cells[col.key] = Label(header, "GameFontNormalSmall", col.label) end
    LayoutLevelCells(cells)
    levelsUI.box = MakeScrollList(inset, InitLevelRow)
    levelsUI.empty = Label(inset, "GameFontDisable")
    levelsUI.empty:SetPoint("CENTER")
    levelsUI.empty:Hide()
    local hint = Label(page, "GameFontDisableSmall",
        "Level-ups are what this computer saw in roster scans since Guild Gatekeeper started recording them.")
    hint:SetPoint("TOPLEFT", inset, "BOTTOMLEFT", 6, -6)
    hint:SetPoint("RIGHT", inset, "RIGHT", -6, 0)
end

-- Charts tab: headline numbers, the level spread in bands of 10, and how
-- many members were at the cap each day (from this computer's history).
local LEVEL_BAND_ROW = 24
local LEVEL_BAR_COLOR = { 0.35, 0.6, 1 }

local function DrawLevelBands(area, bands)
    local max = 0
    for _, b in ipairs(bands) do if b.count > max then max = b.count end end
    local track = area:GetWidth() - 60 - 40
    area.rows = area.rows or {}
    for i, b in ipairs(bands) do
        local r = area.rows[i]
        if not r then
            r = {}
            r.label = Label(area, "GameFontHighlightSmall")
            r.label:SetWidth(54)
            r.label:SetJustifyH("RIGHT")
            r.bar = area:CreateTexture(nil, "ARTWORK")
            r.bar:SetHeight(LEVEL_BAND_ROW - 8)
            r.count = Label(area, "GameFontHighlightSmall")
            area.rows[i] = r
        end
        local y = -6 - (i - 1) * LEVEL_BAND_ROW
        r.label:SetPoint("TOPLEFT", 0, y - 4)
        r.label:SetText(b.label)
        r.bar:SetPoint("TOPLEFT", 60, y)
        r.bar:SetColorTexture(LEVEL_BAR_COLOR[1], LEVEL_BAR_COLOR[2], LEVEL_BAR_COLOR[3], i == #bands and 1 or 0.7)
        r.bar:SetWidth(math.max(1, max > 0 and track * b.count / max or 1))
        r.bar:SetShown(b.count > 0)
        r.count:SetPoint("LEFT", r.bar, "RIGHT", 6, 0)
        r.count:SetText(b.count)
        r.label:Show(); r.count:Show()
    end
    for i = #bands + 1, #area.rows do
        local r = area.rows[i]
        r.label:Hide(); r.bar:Hide(); r.count:Hide()
    end
end

local function DrawAtCapSeries(area, series)
    area.cols = area.cols or {}
    local n = series and #series.points or 0
    local max = 1
    for i = 1, n do if series.points[i] > max then max = series.points[i] end end
    local w, h = area:GetWidth(), area:GetHeight() - 20
    local colW = n > 0 and w / n or 0
    for i = 1, n do
        local c = area.cols[i]
        if not c then
            c = area:CreateTexture(nil, "ARTWORK")
            area.cols[i] = c
        end
        local v = series.points[i]
        c:ClearAllPoints()
        c:SetPoint("BOTTOMLEFT", (i - 1) * colW, 20)
        c:SetWidth(math.max(1, colW - (colW > 3 and 1 or 0)))
        c:SetHeight(math.max(1, h * v / max))
        c:SetColorTexture(1, 0.82, 0, v > 0 and 0.85 or 0.15)
        c:Show()
    end
    for i = n + 1, #area.cols do area.cols[i]:Hide() end
    area.maxLabel:SetText(n > 0 and ("%d"):format(max) or "")
    area.fromLabel:SetText(n > 0 and date("%b %d", series.start) or "")
    area.toLabel:SetText(n > 0 and "today" or "")
end

local function RefreshLevelCharts()
    local c = levelsUI.charts
    if not c then return end
    local g = ns.GuildData()
    local store = g and g.members
    local cap, now = ns.Levels.Cap(), GetServerTime()
    local members = ns.Roster.Narrow(ns.Roster.members, UI.SharedFilter())
    local hl = ns.Levels.Headline(members, store, cap, now)
    c.headline:SetText(("At %d: |cffffffff%d|r   ·   Within %d: |cffffffff%d|r   ·   Average main level: |cffffffff%s|r"
        .. "   ·   Reached %d: |cffffffff%d|r this week, |cffffffff%d|r in 30 days"):format(
        cap, hl.atCap, ns.Levels.RANGE, hl.close, hl.avgMain and ("%.1f"):format(hl.avgMain) or "—",
        cap, hl.reached7, hl.reached30))
    c.bandsData = ns.Levels.Bands(members, cap)
    c.seriesData = ns.Levels.AtCapSeries(members, store, cap, now, 90)
    DrawLevelBands(c.bands, c.bandsData)
    DrawAtCapSeries(c.series, c.seriesData)
    c.seriesTitle:SetText(("Members at %d, per day"):format(cap))
    if c.seriesData then
        c.seriesNote:SetText(("History starts on %s. From this computer's roster scans; up to 90 days."):format(
            date("%Y-%m-%d", c.seriesData.first)))
    else
        c.seriesNote:SetText("No history yet: it fills in as Guild Gatekeeper sees the roster.")
    end
end

local function BuildLevelChartsView(page)
    local c = {}
    levelsUI.charts = c
    c.headline = Label(page, "GameFontNormal")
    c.headline:SetPoint("LEFT", page, "TOPLEFT", 18, -44)
    c.headline:SetPoint("RIGHT", page, "TOPRIGHT", -16, -44)
    MakeClassBar(page, true)

    local left = MakeListInset(page, LIST_TOP)
    left:ClearAllPoints()
    left:SetPoint("TOPLEFT", 10, LIST_TOP)
    left:SetPoint("BOTTOMLEFT", 10, 30)
    left:SetWidth(360)
    local lt = Label(left, "GameFontNormalSmall", "Level spread")
    lt:SetPoint("TOPLEFT", 10, -5)
    c.bands = CreateFrame("Frame", nil, left)
    c.bands:SetPoint("TOPLEFT", 8, -26)
    c.bands:SetPoint("BOTTOMRIGHT", -8, 8)
    c.bands:SetScript("OnSizeChanged", function(self) if c.bandsData then DrawLevelBands(self, c.bandsData) end end)

    local right = MakeListInset(page, LIST_TOP)
    right:ClearAllPoints()
    right:SetPoint("TOPLEFT", left, "TOPRIGHT", 6, 0)
    right:SetPoint("BOTTOMRIGHT", -10, 30)
    c.seriesTitle = Label(right, "GameFontNormalSmall")
    c.seriesTitle:SetPoint("TOPLEFT", 10, -5)
    c.series = CreateFrame("Frame", nil, right)
    c.series:SetPoint("TOPLEFT", 30, -30)
    c.series:SetPoint("BOTTOMRIGHT", -12, 8)
    c.series:SetScript("OnSizeChanged", function(self) DrawAtCapSeries(self, c.seriesData) end)
    c.series.maxLabel = Label(right, "GameFontDisableSmall")
    c.series.maxLabel:SetPoint("TOPRIGHT", c.series, "TOPLEFT", -4, 0)
    c.series.fromLabel = Label(right, "GameFontDisableSmall")
    c.series.fromLabel:SetPoint("BOTTOMLEFT", c.series, "BOTTOMLEFT", 0, 4)
    c.series.toLabel = Label(right, "GameFontDisableSmall")
    c.series.toLabel:SetPoint("BOTTOMRIGHT", c.series, "BOTTOMRIGHT", 0, 4)
    local base = c.series:CreateTexture(nil, "BORDER")
    base:SetColorTexture(1, 1, 1, 0.15)
    base:SetHeight(1)
    base:SetPoint("BOTTOMLEFT", 0, 20)
    base:SetPoint("BOTTOMRIGHT", 0, 20)

    c.seriesNote = Label(page, "GameFontDisableSmall")
    c.seriesNote:SetPoint("TOPLEFT", left, "BOTTOMLEFT", 6, -6)
    c.seriesNote:SetPoint("RIGHT", right, "RIGHT", -6, 0)
end

local LEVELS_BUILDERS = { leveling = BuildLevelingView, charts = BuildLevelChartsView }
local LEVELS_REFRESH = { leveling = RefreshLeveling, charts = RefreshLevelCharts }

local function LevelsView()
    local v = ns.cdb.levelsView
    return LEVELS_BUILDERS[v] and v or "leveling"
end

function UI.RefreshLevels()
    if not levelsUI.page then return end
    local view = LevelsView()
    for _, t in ipairs(levelsUI.tabs) do
        local on = t.key == view
        t.bar:SetShown(on)
        if on then t.label:SetTextColor(1, 0.82, 0) else t.label:SetTextColor(0.62, 0.62, 0.62) end
    end
    for key, f in pairs(levelsUI.views) do f:SetShown(key == view) end
    LEVELS_REFRESH[view]()
end

function BuildLevelsPage(page)
    levelsUI.page = page
    local prev
    for _, v in ipairs(LEVELS_VIEWS) do
        local t = CreateFrame("Button", nil, page)
        t:SetHeight(24)
        t.key = v.key
        t.label = t:CreateFontString(nil, "OVERLAY", "GameFontNormal")
        t.label:SetPoint("CENTER", 0, 1)
        t.label:SetText(v.label)
        t:SetWidth(t.label:GetStringWidth() + 28)
        if prev then t:SetPoint("LEFT", prev, "RIGHT", 4, 0) else t:SetPoint("LEFT", page, "TOPLEFT", 10, -44) end
        t.bar = t:CreateTexture(nil, "ARTWORK")
        t.bar:SetPoint("BOTTOMLEFT", 6, 0)
        t.bar:SetPoint("BOTTOMRIGHT", -6, 0)
        t.bar:SetHeight(2)
        t.bar:SetColorTexture(1, 0.82, 0, 1)
        local hl = t:CreateTexture(nil, "HIGHLIGHT")
        hl:SetAllPoints()
        hl:SetColorTexture(1, 1, 1, 0.05)
        t:SetScript("OnClick", function(self)
            ns.cdb.levelsView = self.key
            UI.RefreshLevels()
        end)
        levelsUI.tabs[#levelsUI.tabs + 1] = t
        prev = t

        local f = CreateFrame("Frame", nil, page)
        f:SetPoint("TOPLEFT", 0, -MGMT_TAB_HEIGHT)
        f:SetPoint("BOTTOMRIGHT")
        f:Hide()
        levelsUI.views[v.key] = f
        LEVELS_BUILDERS[v.key](f)
    end
    local line = page:CreateTexture(nil, "ARTWORK")
    line:SetColorTexture(1, 1, 1, 0.08)
    line:SetHeight(1)
    line:SetPoint("TOPLEFT", page, "TOPLEFT", 10, -57)
    line:SetPoint("TOPRIGHT", page, "TOPRIGHT", -10, -57)
end
end

-------------------------------------------------------------------------------
-- Getting started page: a short checklist with live status. Opens by itself
-- the first time the window is shown.
-------------------------------------------------------------------------------
local BuildGuidePage   -- defined in the block below (keeps the main chunk under Lua's 200-local limit)
do
local guideUI = { steps = {} }
local ICON_DONE = "Interface\\RaidFrame\\ReadyCheck-Ready"
local ICON_TODO = "Interface\\RaidFrame\\ReadyCheck-Waiting"

local function CountGGUsers()
    local n = 0
    for _, e in ipairs(ns.Roster.members) do
        if e.ggVersion and not e.isSelf then n = n + 1 end
    end
    return n
end

local function GuideSteps()
    local steps = {}
    local function Add(done, title, text, buttonText, section)
        steps[#steps + 1] = { done = done, title = title, text = text, button = buttonText, section = section }
    end
    Add(true, "Guild Gatekeeper is ready",
        "Roster, Charts, Management, Ranks, and the Audit log work right away, even if nobody else in the guild "
        .. "runs Guild Gatekeeper.")
    local users = CountGGUsers()
    Add(users > 0, "Ask guildmates to install it",
        (users == 1 and "1 guildmate runs Guild Gatekeeper. " or (users .. " guildmates run Guild Gatekeeper. "))
        .. "With more of them, you see their spec, talents, item level, gear, professions, and recipes without inspecting, "
        .. "alt links stay in sync between officers, and the GG column shows who has it.")
    Add(ns.Comms.IsSharing(), "Share your spec and item level",
        "Lets guildmates who run Guild Gatekeeper see them. You see what others share either way.",
        "Settings", "settings")
    Add(ns.Declared.MyMain() ~= nil, "Pick your main character",
        "Log in once on each of your characters, then pick your main in Settings. Officers see it as a hint "
        .. "next to your alts.", "Settings", "settings")
    if IsInGuild() and IsGuildLeader() then
        Add(ns.Alts.Threshold() ~= nil, "Choose your officer ranks",
            "On the Ranks page, pick the lowest rank that counts as an officer: officers link alts and see the "
            .. "Management page, and you can make the Audit log officers-only. Until then, members who can promote are officers.",
            "Ranks", "ranks")
    end
    if ns.Alts.CanLink() then
        Add(UI.AnyAlts(), "Link alts to their mains",
            "Select a member on the Roster, then \"Link alt…\". \"Mains only\", the Charts, and the Inactive list "
            .. "then count each player once.", "Roster", "roster")
    end
    local bank = ns.Bank.Data()
    Add(bank and bank.moneyTs ~= nil, "Visit the guild bank once",
        "Guild Gatekeeper saves a copy of what you can see there, so you can look it up anywhere.", "Bank", "bank")
    return steps
end

function UI.RefreshGuide()
    if not guideUI.page then return end
    local steps = GuideSteps()
    for i, w in ipairs(guideUI.steps) do
        local s = steps[i]
        w:SetShown(s ~= nil)
        if s then
            w.icon:SetTexture(s.done and ICON_DONE or ICON_TODO)
            w.title:SetText(s.title)
            w.title:SetFontObject(s.done and "GameFontHighlight" or "GameFontNormal")
            w.text:SetText(s.text)
            w.button:SetShown(s.button ~= nil)
            if s.button then
                w.button:SetText(s.button)
                w.section = s.section
            end
        end
    end
    -- All done: offer to hide the page (never hidden on its own).
    local allDone = true
    for _, s in ipairs(steps) do allDone = allDone and s.done end
    guideUI.hide:SetShown(allDone)
    guideUI.hideNote:SetShown(allDone)
end

-- Hides or shows the Getting started page in the sidebar and the minimap
-- menu (account-wide). Settings brings it back.
function UI.SetGuideHidden(hidden)
    ns.db.settings.hideGuide = hidden or nil
    if hidden and ns.cdb.section == "guide" then ns.cdb.section = "roster" end
    UI.ApplyGuildState()
    UI.RefreshSettings()
end

local function ConfirmHideGuide()
    StaticPopupDialogs.GUILDGATEKEEPER_HIDE_GUIDE = StaticPopupDialogs.GUILDGATEKEEPER_HIDE_GUIDE or {
        text = "Hide Getting started?\n\nYou can bring it back in Settings.",
        button1 = YES, button2 = NO,
        OnAccept = function() UI.SetGuideHidden(true) end,
        timeout = 0, whileDead = true, hideOnEscape = true,
    }
    ns.Menu.Popup("GUILDGATEKEEPER_HIDE_GUIDE")
end

function BuildGuidePage(page)
    guideUI.page = page
    local title = Label(page, "GameFontNormalLarge", "Getting started")
    title:SetPoint("TOPLEFT", 20, -44)
    local sub = Label(page, "GameFontDisableSmall",
        "What fills in, and when. Once everything is done, you can hide this page.")
    sub:SetPoint("TOPLEFT", title, "BOTTOMLEFT", 0, -6)

    local prev
    for i = 1, 8 do
        local w = CreateFrame("Frame", nil, page)
        w:SetHeight(48)
        if prev then
            w:SetPoint("TOPLEFT", prev, "BOTTOMLEFT", 0, -6)
        else
            w:SetPoint("TOPLEFT", sub, "BOTTOMLEFT", 0, -16)
        end
        w:SetPoint("RIGHT", page, "RIGHT", -20, 0)
        w.icon = w:CreateTexture(nil, "ARTWORK")
        w.icon:SetSize(20, 20)
        w.icon:SetPoint("TOPLEFT", 0, -2)
        w.title = Label(w, "GameFontNormal")
        w.title:SetPoint("TOPLEFT", 30, -4)
        w.text = Label(w, "GameFontHighlightSmall")
        w.text:SetPoint("TOPLEFT", w.title, "BOTTOMLEFT", 0, -4)
        w.text:SetPoint("RIGHT", w, "RIGHT", -110, 0)
        w.text:SetWordWrap(true)
        w.text:SetJustifyV("TOP")
        w.button = Button(w, "", 90, function(b) UI.Show(b:GetParent().section) end)
        w.button:SetPoint("TOPRIGHT", 0, -2)
        guideUI.steps[i] = w
        prev = w
    end
    guideUI.hide = Button(page, "Hide this page…", 130, ConfirmHideGuide)
    guideUI.hide:SetPoint("TOPRIGHT", page, "TOPRIGHT", -20, -36)
    guideUI.hideNote = Label(page, "GameFontDisableSmall", "All done. You can bring it back in Settings.")
    guideUI.hideNote:SetPoint("RIGHT", guideUI.hide, "LEFT", -10, 0)
    guideUI.hide:Hide()
    guideUI.hideNote:Hide()
end
end

-------------------------------------------------------------------------------
-- History page (B3·15): when the guild was founded, its founders, and its
-- story, written by the Guild Master (History.lua), plus facts GG knows.
-------------------------------------------------------------------------------
local BuildHistoryPage   -- defined in the block below (keeps the main chunk under Lua's 200-local limit)
do
local hi = {}

local function Field(d, label, anchor, width, maxBytes)
    local l = Label(d, "GameFontNormal", label)
    l:SetPoint("TOPLEFT", anchor, "BOTTOMLEFT", 0, -14)
    local edit = CreateFrame("EditBox", nil, d, "InputBoxTemplate")
    edit:SetSize(width, 20)
    edit:SetPoint("TOPLEFT", l, "BOTTOMLEFT", 6, -4)
    edit:SetAutoFocus(false)
    edit:SetMaxBytes(maxBytes + 1)
    edit:SetScript("OnEscapePressed", function(self) self:ClearFocus() end)
    Skin("EditBox", edit)
    return l, edit
end

local function UpdateCounter()
    local d = hi.dialog
    d.counter:SetText(("%d / %d"):format(#(d.story:GetText() or ""), ns.History.STORY_MAX))
end

local function BuildEditDialog()
    local d = BuildActionDialog("GuildGatekeeperHistoryEdit", "Edit guild history", 470)
    d:SetWidth(540)
    d.prompt:SetText("Everyone running Guild Gatekeeper sees this on the History page.")
    local foundedLabel
    foundedLabel, d.founded = Field(d, "Founded (for example \"March 2005\")", d.prompt, 240, ns.History.FOUNDED_MAX)
    local foundersLabel
    foundersLabel, d.founders = Field(d, "Founders (names, separated by commas)", d.founded, 490, ns.History.FOUNDERS_MAX)
    foundersLabel:SetPoint("TOPLEFT", d.founded, "BOTTOMLEFT", -6, -14)
    d.charter = Button(d, "Add charter signers", 170, function()
        local names = ns.History.CharterNames()
        if not names then return end
        local have, list = {}, {}
        for name in (d.founders:GetText() or ""):gmatch("[^,]+") do
            name = strtrim(name)
            if name ~= "" and not have[name:lower()] then have[name:lower()] = true; list[#list + 1] = name end
        end
        local left = 0
        for _, name in ipairs(names) do
            if not have[name:lower()] then
                have[name:lower()] = true
                -- Only whole names: one that doesn't fit is left out (and counted).
                if #table.concat(list, ", ") + 2 + #name <= ns.History.FOUNDERS_MAX then
                    list[#list + 1] = name
                else
                    left = left + 1
                end
            end
        end
        d.founders:SetText(table.concat(list, ", "))
        if left > 0 then ns.Print(("%d charter name%s didn't fit in Founders."):format(left, left == 1 and "" or "s")) end
    end)
    d.charter:SetPoint("LEFT", foundersLabel, "RIGHT", 12, 0)
    d.charter:SetHeight(20)
    d.charter:SetScript("OnEnter", function(self)
        GameTooltip:SetOwner(self, "ANCHOR_RIGHT")
        GameTooltip:SetText("Guild charter", 1, 1, 1)
        GameTooltip:AddLine("Adds the names that signed this guild's charter, as seen on this account when the "
            .. "charter was open.", nil, nil, nil, true)
        GameTooltip:Show()
    end)
    d.charter:SetScript("OnLeave", GameTooltip_Hide)

    local storyLabel = Label(d, "GameFontNormal", "Story")
    storyLabel:SetPoint("TOPLEFT", d.founders, "BOTTOMLEFT", -6, -14)
    d.counter = Label(d, "GameFontHighlightSmall")
    d.counter:SetPoint("TOP", storyLabel, "TOP", 0, 0)
    d.counter:SetPoint("RIGHT", d, "RIGHT", -20, 0)
    local box = CreateFrame("Frame", nil, d, "InsetFrameTemplate")
    Skin("Inset", box)
    box:SetPoint("TOPLEFT", storyLabel, "BOTTOMLEFT", 0, -4)
    box:SetPoint("BOTTOMRIGHT", -14, 44)
    local scroll = CreateFrame("ScrollFrame", nil, box, "UIPanelScrollFrameTemplate")
    scroll:SetPoint("TOPLEFT", 6, -6)
    scroll:SetPoint("BOTTOMRIGHT", -26, 6)
    local story = CreateFrame("EditBox", nil, scroll)
    story:SetMultiLine(true)
    story:SetAutoFocus(false)
    story:SetFontObject(ChatFontNormal)
    story:SetWidth(460)
    story:SetMaxBytes(ns.History.STORY_MAX + 1)
    story:SetScript("OnEscapePressed", function(self) self:ClearFocus() end)
    story:SetScript("OnTextChanged", UpdateCounter)
    story:SetScript("OnCursorChanged", function(_, _, y, _, h)
        -- Keep the cursor in view while typing; next frame, once the scroll range has caught up.
        C_Timer.After(0, function()
            local top, height = scroll:GetVerticalScroll(), scroll:GetHeight()
            local range = scroll:GetVerticalScrollRange()
            if -y < top then scroll:SetVerticalScroll(math.max(0, -y))
            elseif -y + h > top + height then scroll:SetVerticalScroll(math.min(range, -y + h - height)) end
        end)
    end)
    scroll:SetScrollChild(story)
    scroll:SetScript("OnSizeChanged", function(self, w) story:SetWidth(math.max(100, w)) end)
    box:EnableMouse(true)
    box:SetScript("OnMouseDown", function() story:SetFocus() end)
    d.story = story

    d.save = Button(d, SAVE or "Save", 90, function()
        if ns.History.Set(d.founded:GetText(), d.founders:GetText(), d.story:GetText()) then
            d:Hide()
            UI.RefreshHistory()
        end
    end)
    d.save:SetPoint("RIGHT", d.cancel, "LEFT", -8, 0)
    -- Restore: officers send their copy; it only fills these fields.
    d.restore = Button(d, "Get the officers' copy", 170, function()
        if ns.Comms.RestoreHistory() then
            d.prompt:SetText("|cffffd100Asking the officers online for their copy…|r")
        end
    end)
    d.restore:SetPoint("BOTTOMLEFT", 12, 12)
    d.restore:SetScript("OnEnter", function(self)
        GameTooltip:SetOwner(self, "ANCHOR_RIGHT")
        GameTooltip:SetText("Get the officers' copy", 1, 1, 1)
        GameTooltip:AddLine("For a new computer or a new Guild Master: officers online who run Guild Gatekeeper "
            .. "send their copy of the history. It fills these fields; nothing changes until you Save.",
            nil, nil, nil, true)
        GameTooltip:Show()
    end)
    d.restore:SetScript("OnLeave", GameTooltip_Hide)
    ns.History.onRestored = function(h)
        if not d:IsShown() then return end
        d.founded:SetText(h.founded or "")
        d.founders:SetText(h.founders or "")
        d.story:SetText(h.story or "")
        d.story:SetCursorPosition(0)
        UpdateCounter()
        d.prompt:SetText(("|cff40ff40Loaded %s's copy from %s.|r Review it, then Save."):format(
            h.by or "?", date("%Y-%m-%d", h.ts)))
    end
    table.insert(UISpecialFrames, "GuildGatekeeperHistoryEdit")
    hi.dialog = d
    return d
end

local function OpenEditor()
    if not ns.History.CanEdit() then return end
    local d = hi.dialog or BuildEditDialog()
    local h = ns.History.Get() or {}
    d.founded:SetText(h.founded or "")
    d.founders:SetText(h.founders or "")
    d.story:SetText(h.story or "")
    d.story:SetCursorPosition(0)
    d.prompt:SetText(ns.History.Missing()
        and "|cffffd100This computer has no copy of the guild's story.|r If you wrote one before, get the "
            .. "officers' copy first: saving replaces it for everyone."
        or "Everyone running Guild Gatekeeper sees this on the History page.")
    local names = ns.History.CharterNames()
    d.charter:SetShown(names ~= nil)
    if names then d.charter:SetText(("Add charter signers (%d)"):format(#names)) end
    UpdateCounter()
    d:Show()
end

local function Day(ts) return ts and date("%Y-%m-%d", ts) or nil end

function UI.RefreshHistory()
    if not hi.title then return end
    local guild = IsInGuild() and GetGuildInfo("player")
    if type(guild) ~= "string" or ns.IsSecret(guild) then guild = "" end
    hi.title:SetText(guild ~= "" and guild or "Guild history")
    local canEdit = ns.History.CanEdit()
    hi.edit:SetShown(canEdit)
    local h = ns.History.Get()
    local any = h and ((h.founded or "") ~= "" or (h.founders or "") ~= "" or (h.story or "") ~= "")
    hi.founded:SetText(h and (h.founded or "") ~= "" and ("|cffffd100Founded|r  " .. h.founded) or "")
    hi.founders:SetText(h and (h.founders or "") ~= "" and ("|cffffd100Founders|r  " .. h.founders) or "")
    local story = h and h.story or ""
    if not any then
        story = canEdit and "|cff8a8a8aWrite down when the guild was founded, who founded it, and its story: click "
            .. "Edit. Everyone running Guild Gatekeeper sees it here.|r"
            or "|cff8a8a8aThe Guild Master hasn't written the guild's story yet.|r"
    end
    local w = hi.scroll:GetWidth()
    if w and w > 0 then hi.story:SetWidth(w - 4) end
    hi.story:SetText(story)
    hi.child:SetHeight(math.max(hi.story:GetStringHeight() + 8, 10))
    hi.by:SetText(any and h.ts and ("|cff8a8a8aWritten by %s · %s|r"):format(h.by or "?", Day(h.ts)) or "")

    local f = ns.History.Facts()
    local facts = { ("%d members today"):format(f.members) }
    if f.firstJoin then facts[#facts + 1] = "oldest join in the guild log: " .. Day(f.firstJoin) end
    if f.firstSeen then facts[#facts + 1] = "Guild Gatekeeper first saw the guild: " .. Day(f.firstSeen) end
    hi.facts:SetText(table.concat(facts, "  ·  "))
end

function BuildHistoryPage(page)
    hi.title = Label(page, "GameFontNormalLarge")
    hi.title:SetPoint("TOPLEFT", 18, -40)
    hi.edit = Button(page, "Edit…", 90, OpenEditor)
    hi.edit:SetPoint("TOPRIGHT", -14, -36)
    hi.founded = Label(page, "GameFontHighlight")
    hi.founded:SetPoint("TOPLEFT", hi.title, "BOTTOMLEFT", 0, -12)
    hi.founders = Label(page, "GameFontHighlight")
    hi.founders:SetPoint("TOPLEFT", hi.founded, "BOTTOMLEFT", 0, -6)
    hi.founders:SetPoint("RIGHT", page, "RIGHT", -18, 0)
    hi.founders:SetWordWrap(true)
    hi.founders:SetMaxLines(3)

    local inset = CreateFrame("Frame", nil, page, "InsetFrameTemplate")
    Skin("Inset", inset)
    inset:SetPoint("TOPLEFT", hi.founders, "BOTTOMLEFT", -8, -12)   -- below the founders, however many lines
    inset:SetPoint("BOTTOMRIGHT", -10, 48)
    local scroll = CreateFrame("ScrollFrame", nil, inset, "UIPanelScrollFrameTemplate")
    scroll:SetPoint("TOPLEFT", 12, -10)
    scroll:SetPoint("BOTTOMRIGHT", -30, 10)
    local child = CreateFrame("Frame", nil, scroll)
    child:SetSize(400, 10)
    scroll:SetScrollChild(child)
    hi.story = child:CreateFontString(nil, "ARTWORK", "GameFontHighlight")
    hi.story:SetPoint("TOPLEFT", 0, -2)
    hi.story:SetJustifyH("LEFT")
    hi.story:SetJustifyV("TOP")
    hi.story:SetSpacing(3)
    hi.story:SetWordWrap(true)
    hi.scroll = scroll
    scroll:SetScript("OnSizeChanged", function(_, w)
        child:SetWidth(w)
        hi.story:SetWidth(w - 4)
        child:SetHeight(math.max(hi.story:GetStringHeight() + 8, 10))
    end)
    hi.child = child

    hi.facts = Label(page, "GameFontHighlightSmall")
    hi.facts:SetPoint("BOTTOMLEFT", 16, 28)
    hi.facts:SetPoint("RIGHT", page, "RIGHT", -16, 0)
    hi.by = Label(page, "GameFontHighlightSmall")
    hi.by:SetPoint("BOTTOMLEFT", 16, 12)

    page:SetScript("OnShow", function() UI.RefreshHistory() end)
    ns.History.onReceived = function()
        if page:IsVisible() then UI.RefreshHistory() end
    end
end
end

-------------------------------------------------------------------------------
-- Tabs and window
-------------------------------------------------------------------------------
-- Sidebar sections, top to bottom. New sections (Alts, Bank, Audit log,
-- Settings) are added here plus a Build function for their page.
-- `noGuild`: only shown to characters without a guild; `always`: shown
-- either way; everything else needs a guild.
local SECTIONS = {
    { key = "noguild", label = "Guild", noGuild = true },
    { key = "roster", label = "Roster" },
    { key = "charts", label = "Charts" },
    { key = "levels", label = "Levels" },
    { key = "professions", label = "Professions" },
    { key = "management", label = "Management", officerAlways = true },
    { key = "ranks",  label = "Ranks" },
    { key = "audit",  label = "Audit log", officer = true },
    { key = "bank",   label = "Bank" },
    { key = "history", label = "History", officer = true },
    { key = "settings", label = "Settings", always = true },
    { key = "guide", label = "Getting started" },
}

local function SectionVisible(sec)
    if sec.always then return true end
    if sec.key == "guide" and ns.db.settings.hideGuide then return false end
    local inGuild = IsInGuild() and true or false
    if sec.officer and inGuild and ns.Alts.PageHidden(sec.key) then return false end
    if sec.officerAlways and inGuild and not ns.Alts.IsOfficer() then return false end
    return (sec.noGuild == true) ~= inGuild
end

-- Which pages are hidden right now; the sidebar is laid out again only when
-- this changes (officers-only pages, or this player's rank).
local function HiddenSignature()
    local out = {}
    for _, sec in ipairs(SECTIONS) do
        if not SectionVisible(sec) then out[#out + 1] = sec.key end
    end
    return table.concat(out, ",")
end
local NAV_ROW_HEIGHT = 28
-- Guild header: the guild crest exactly as Blizzard's Guild & Communities
-- list draws it (CommunitiesList.xml, identical in Forever and retail): the
-- communities-guildbanner-background/-border atlases at 52x51 with the
-- emblem 36x42, centered 5.5 px above the shield's center. Drawn at 1.25x;
-- the emblem (64 px native) still stays below native size, so it is sharp.
local CREST_SCALE = 1.25
local HEADER_HEIGHT = 124   -- initial size; UI.RefreshGuildHeader fits it to the content

local function BuildGuildHeader(parent)
    local k = CREST_SCALE
    local h = CreateFrame("Frame", nil, parent)
    h:SetPoint("TOPLEFT", 3, -3)
    h:SetPoint("TOPRIGHT", -3, -3)
    h:SetHeight(HEADER_HEIGHT)

    local crest = CreateFrame("Frame", nil, h)
    crest:SetSize(52 * k, 51 * k)
    crest:SetPoint("TOP", 0, -10)
    local bg = crest:CreateTexture(nil, "BACKGROUND")
    bg:SetAtlas("communities-guildbanner-background")
    bg:SetAllPoints()
    local emblem = crest:CreateTexture(nil, "ARTWORK")
    emblem:SetSize(36 * k, 42 * k)
    emblem:SetPoint("CENTER", crest, "CENTER", 0, 5.5 * k)
    local border = crest:CreateTexture(nil, "OVERLAY")
    border:SetAtlas("communities-guildbanner-border")
    border:SetAllPoints()
    h.art = { bg, border, emblem }
    h.bg, h.border, h.emblem = bg, border, emblem
    h.crest = crest

    h.name = h:CreateFontString(nil, "ARTWORK", "GameFontNormal")
    -- (anchored in UI.RefreshGuildHeader: below the crest, or at the top)
    h.name:SetWidth(NAV_WIDTH - 26)
    h.name:SetJustifyH("CENTER")
    h.name:SetWordWrap(true)
    h.name:SetMaxLines(2)
    h.count = h:CreateFontString(nil, "ARTWORK", "GameFontHighlightSmall")
    h.count:SetPoint("TOP", h.name, "BOTTOM", 0, -3)
    h.count:SetJustifyH("CENTER")

    local line = h:CreateTexture(nil, "ARTWORK")
    line:SetColorTexture(1, 1, 1, 0.08)
    line:SetHeight(1)
    line:SetPoint("BOTTOMLEFT", 6, 4)
    line:SetPoint("BOTTOMRIGHT", -6, 4)
    return h
end

-- True when the guild has designed a tabard emblem. Same test Blizzard's
-- SetGuildTabardTextures uses; guilds without one would otherwise show
-- Blizzard's grey placeholder, which looks like a real crest.
local function GuildHasCrest()
    local f = C_GuildInfo and C_GuildInfo.GetGuildTabardInfo
    if not f then return false end
    local ok, info = pcall(f, "player")
    return ok and type(info) == "table" and info.emblemFileID ~= nil
end

function UI.RefreshGuildHeader()
    local h = nav.header
    if not h then return end
    local inGuild = IsInGuild()
    local showCrest = inGuild and ns.db.settings.showCrest ~= false and GuildHasCrest()
    for _, tex in ipairs(h.art) do tex:SetShown(showCrest) end
    if showCrest then
        -- Blizzard's helper colors the shield and border and picks the emblem.
        pcall(SetLargeGuildTabardTextures, "player", h.emblem, h.bg, h.border)
    end

    if inGuild then
        local name = GetGuildInfo("player")
        if type(name) ~= "string" or ns.IsSecret(name) then name = "" end
        h.name:SetText(name)
        h.count:SetFormattedText("%d members · %d online", #ns.Roster.members, ns.Roster.CountOnline())
    else
        h.name:SetText("Not in a guild")
        h.count:SetText("")
    end

    -- Name sits under the crest, or at the top without one; the header grows
    -- or shrinks to fit, and the sidebar entries (anchored to its bottom) follow.
    h.name:ClearAllPoints()
    if showCrest then
        h.name:SetPoint("TOP", h.crest, "BOTTOM", 0, -6)
    else
        h.name:SetPoint("TOP", h, "TOP", 0, -10)
    end
    local height = 10 + (showCrest and (h.crest:GetHeight() + 6) or 0)
        + h.name:GetStringHeight() + 3 + (h.count:GetText() ~= "" and h.count:GetStringHeight() or 0) + 14
    h:SetHeight(height)
end

-- Pages fill the area right of the sidebar, or the whole window when `full`
-- (compact/docked mode). Called out of combat only.
function UI.AnchorPage(page, full)
    page:ClearAllPoints()
    if full then
        page:SetAllPoints(frame)
    else
        page:SetPoint("TOPLEFT", frame, "TOPLEFT", NAV_WIDTH, 0)
        page:SetPoint("BOTTOMRIGHT", frame, "BOTTOMRIGHT", 0, 0)
    end
end

local function AccentColor()
    if EllesmereUI and EllesmereUI.GetAccentColor then
        local ok, r, g, b = pcall(EllesmereUI.GetAccentColor)
        if ok and type(r) == "number" then return r, g, b end
        if ok and type(r) == "table" and r.r then return r.r, r.g, r.b end
    end
    return 1, 0.82, 0   -- Blizzard gold
end

local function SelectSection(key)
    -- The Inactive page is now a tab of Management.
    if key == "inactive" then
        if not InCombatLockdown() then ns.cdb.mgmtView = "inactive" end
        key = "management"
    end
    -- A page this character can't use (no guild, or no longer guildless)
    -- falls back to the first entry the sidebar shows.
    local want
    for _, sec in ipairs(SECTIONS) do
        if SectionVisible(sec) then
            if sec.key == key then want = key break end
            want = want or sec.key
        end
    end
    -- Remember only real choices, not fallbacks (e.g. before the guild loads).
    local remember = want == key
    key = want
    for _, sec in ipairs(SECTIONS) do pages[sec.key]:SetShown(sec.key == key) end
    for _, b in ipairs(nav.buttons) do
        local on = b.key == key
        b.selected:SetShown(on)
        b.bar:SetShown(on)
        if on then b.label:SetTextColor(1, 1, 1) else b.label:SetTextColor(0.62, 0.62, 0.62) end
    end
    if remember then ns.cdb.section = key end
    if key == "ranks" then RefreshRanks()
    elseif key == "settings" then UI.RefreshSettings()
    elseif key == "audit" then
        ns.Audit.Request()
        UI.RefreshAudit()
    elseif key == "bank" then UI.RefreshBank()
    elseif key == "history" then UI.RefreshHistory()
    elseif key == "charts" then UI.RefreshCharts()
    elseif key == "professions" then UI.RefreshProfessions()
    elseif key == "levels" then UI.RefreshLevels()
    elseif key == "management" then UI.RefreshManagement()
    elseif key == "guide" then UI.RefreshGuide()
    else RefreshList(); RefreshDetail() end
end

local function BuildSidebar()
    -- Framed like the left column of Blizzard's Guild & Communities window;
    -- EllesmereUI flattens the inset into its themed backdrop.
    local f = CreateFrame("Frame", nil, frame, "InsetFrameTemplate")
    f:SetPoint("TOPLEFT", frame, "TOPLEFT", 8, -30)
    f:SetPoint("BOTTOMLEFT", frame, "BOTTOMLEFT", 8, 10)
    f:SetWidth(NAV_WIDTH - 14)
    Skin("Inset", f)
    nav.frame = f

    local divider = frame:CreateTexture(nil, "ARTWORK")
    divider:SetColorTexture(1, 1, 1, 0.08)
    divider:SetWidth(1)
    divider:SetPoint("TOPLEFT", frame, "TOPLEFT", NAV_WIDTH - 1, -30)
    divider:SetPoint("BOTTOMLEFT", frame, "BOTTOMLEFT", NAV_WIDTH - 1, 8)
    nav.divider = divider
    divider:SetShown(skin ~= nil)

    nav.header = BuildGuildHeader(f)

    local r, g, b = AccentColor()
    for i, sec in ipairs(SECTIONS) do
        local btn = CreateFrame("Button", nil, f)
        btn:SetHeight(NAV_ROW_HEIGHT)
        btn:SetPoint("TOPLEFT", nav.header, "BOTTOMLEFT", 0, -(i - 1) * (NAV_ROW_HEIGHT + 2))
        btn:SetPoint("RIGHT", f, "RIGHT", -3, 0)
        btn.key = sec.key
        btn.section = sec

        btn.selected = btn:CreateTexture(nil, "BACKGROUND")
        btn.selected:SetAllPoints()
        btn.selected:SetColorTexture(1, 1, 1, 0.07)
        btn.bar = btn:CreateTexture(nil, "ARTWORK")
        btn.bar:SetPoint("TOPLEFT")
        btn.bar:SetPoint("BOTTOMLEFT")
        btn.bar:SetWidth(3)
        btn.bar:SetColorTexture(r, g, b, 1)
        local hl = btn:CreateTexture(nil, "HIGHLIGHT")
        hl:SetAllPoints()
        hl:SetColorTexture(1, 1, 1, 0.05)

        btn.label = btn:CreateFontString(nil, "OVERLAY", "GameFontHighlight")
        btn.label:SetPoint("LEFT", 14, 0)
        btn.label:SetText(sec.label)

        btn:SetScript("OnClick", function(self) SelectSection(self.key) end)
        nav.buttons[i] = btn
    end

    -- Version, quietly at the bottom (testers can quote it in reports).
    local version = f:CreateFontString(nil, "OVERLAY", "GameFontDisableSmall")
    -- Two lines: on one, Blizzard's wider font overflows the sidebar.
    version:SetPoint("BOTTOMLEFT", f, "BOTTOMLEFT", 4, 8)
    version:SetPoint("BOTTOMRIGHT", f, "BOTTOMRIGHT", -4, 8)
    version:SetJustifyH("CENTER")
    version:SetText("Guild Gatekeeper|n" .. (ns.version or "?"))
    nav.version = version
end

-- Shows the sidebar entries this character can use (only Guild and
-- Settings without a guild) and moves off a page it can't. Pages hold
-- protected buttons, so this waits until combat ends.
local guildStatePending = false
function UI.ApplyGuildState()
    if not frame then return end
    if InCombatLockdown() then
        guildStatePending = true
        return
    end
    local n = 0
    for _, btn in ipairs(nav.buttons) do
        local show = SectionVisible(btn.section)
        btn:SetShown(show)
        if show then
            btn:ClearAllPoints()
            btn:SetPoint("TOPLEFT", nav.header, "BOTTOMLEFT", 0, -n * (NAV_ROW_HEIGHT + 2))
            btn:SetPoint("RIGHT", nav.frame, "RIGHT", -3, 0)
            n = n + 1
        end
    end
    SelectSection(ns.cdb.section or "roster")
end
ns.On("PLAYER_REGEN_ENABLED", function()
    if guildStatePending then
        guildStatePending = false
        UI.ApplyGuildState()
    end
end)

local function BuildNoGuildPage(page)
    local title = Label(page, "GameFontNormalLarge", "Not in a guild")
    title:SetPoint("TOPLEFT", 20, -44)
    local text = Label(page, "GameFontHighlight",
        "Guild Gatekeeper helps run a guild: the roster, ranks, alts, charts, inactive members, the audit log, "
        .. "and the guild bank.|n|n"
        .. "This character isn't in a guild, so those pages are hidden. They appear as soon as it joins or "
        .. "creates one; nothing needs to be reloaded.|n|n"
        .. "To find a guild, use Blizzard's Guild & Communities window. Settings still work here, and apply "
        .. "to all of your characters.")
    text:SetPoint("TOPLEFT", title, "BOTTOMLEFT", 0, -14)
    text:SetWidth(520)
    text:SetWordWrap(true)
    text:SetJustifyV("TOP")
end

local function Build()
    frame = CreateFrame("Frame", "GuildGatekeeperFrame", UIParent, "ButtonFrameTemplate")
    UI.frame = frame
    ButtonFrameTemplate_HidePortrait(frame)
    frame.Inset:Hide()
    frame:SetSize(WIDTH, HEIGHT)
    frame:SetFrameStrata("HIGH")
    frame:SetToplevel(true)
    frame:SetClampedToScreen(true)
    frame:SetMovable(true)
    frame:EnableMouse(true)
    frame:RegisterForDrag("LeftButton")
    frame:SetScript("OnDragStart", function(self)
        if not InCombatLockdown() then self:StartMoving() end
    end)
    frame:SetScript("OnDragStop", function(self)
        self:StopMovingOrSizing()
        if not UI.compact then SavePosition() end
    end)
    if frame.SetTitle then
        frame:SetTitle("Guild Gatekeeper")
    elseif frame.TitleContainer then
        frame.TitleContainer.TitleText:SetText("Guild Gatekeeper")
    end
    table.insert(UISpecialFrames, "GuildGatekeeperFrame")   -- Esc closes it
    frame:Hide()

    -- The logo, sticking out past the top-left corner like a portrait.
    -- Dragging it moves the window too.
    local badge = CreateFrame("Frame", nil, frame)
    badge:SetSize(80, 80)
    badge:SetPoint("CENTER", frame, "TOPLEFT", 18, -18)
    -- Above the window's border too: Blizzard's template gives its NineSlice
    -- a fixed high frame level (skins like EllesmereUI replace it), so a
    -- level relative to the window alone ends up under the border.
    local borderLevel = frame.NineSlice and frame.NineSlice:GetFrameLevel() or 0
    badge:SetFrameLevel(math.max(frame:GetFrameLevel() + 30, borderLevel + 10))
    badge.tex = badge:CreateTexture(nil, "ARTWORK")
    badge.tex:SetAllPoints()
    badge.tex:SetTexture(ns.LOGO)
    badge:EnableMouse(true)
    badge:RegisterForDrag("LeftButton")
    badge:SetScript("OnDragStart", function() frame:GetScript("OnDragStart")(frame) end)
    badge:SetScript("OnDragStop", function() frame:GetScript("OnDragStop")(frame) end)
    UI.badge = badge
    -- Keep the part that sticks out on screen too.
    frame:SetClampRectInsets(-24, 0, 24, 0)

    -- Resizable from the bottom-right grip (not in combat: it moves the
    -- secure buttons; not while docked in compact mode).
    frame:SetResizable(true)
    frame:SetResizeBounds(MIN_WIDTH, MIN_HEIGHT, 2400, 1400)
    local grip = CreateFrame("Button", nil, frame)
    grip:SetSize(16, 16)
    grip:SetPoint("BOTTOMRIGHT", -4, 4)
    grip:SetFrameLevel(frame:GetFrameLevel() + 20)
    grip:SetNormalTexture("Interface\\ChatFrame\\UI-ChatIM-SizeGrabber-Up")
    grip:SetHighlightTexture("Interface\\ChatFrame\\UI-ChatIM-SizeGrabber-Highlight")
    grip:SetPushedTexture("Interface\\ChatFrame\\UI-ChatIM-SizeGrabber-Down")
    -- Our own sizing instead of StartSizing: the size comes straight from the
    -- pointer position every frame, so the handle stays under the pointer,
    -- stops at the minimum size and at the screen edges, and resumes as soon
    -- as the pointer comes back. (StartSizing tracks mouse *movement*, loses
    -- whatever happens past the minimum, and fights SetClampedToScreen.)
    local grabX, grabY   -- pointer offset from the bottom-right corner at grab time
    local function StopSizing()
        if not grip.sizing then return end
        grip.sizing = false
        grip:SetScript("OnUpdate", nil)
        if not UI.compact then SavePosition() end
    end
    local function SizeToPointer()
        if InCombatLockdown() then StopSizing() return end
        local scale = frame:GetEffectiveScale()
        local x, y = GetCursorPosition()
        x, y = x / scale, y / scale
        local left, top = frame:GetLeft(), frame:GetTop()
        local ratio = UIParent:GetEffectiveScale() / scale
        -- Leave room for the details panel beside the window (its clamp inset),
        -- or clamping pushes the window left and it grows every frame.
        local _, extraR = frame:GetClampRectInsets()
        local maxW = math.min(2400, UIParent:GetRight() * ratio - left - math.max(0, extraR or 0))
        local maxH = math.min(1400, top - UIParent:GetBottom() * ratio)
        local w = math.max(MIN_WIDTH, math.min(maxW, x + grabX - left))
        local h = math.max(MIN_HEIGHT, math.min(maxH, top - (y + grabY)))
        frame:SetSize(w, h)
    end
    grip:SetScript("OnMouseDown", function()
        if InCombatLockdown() or UI.compact then return end
        -- Pin the top-left corner so only the bottom-right edge moves.
        local left, top = frame:GetLeft(), frame:GetTop()
        frame:ClearAllPoints()
        frame:SetPoint("TOPLEFT", UIParent, "BOTTOMLEFT", left, top)
        local scale = frame:GetEffectiveScale()
        local x, y = GetCursorPosition()
        grabX = (left + frame:GetWidth()) - x / scale
        grabY = (top - frame:GetHeight()) - y / scale
        grip.sizing = true
        grip:SetScript("OnUpdate", SizeToPointer)
    end)
    grip:SetScript("OnMouseUp", StopSizing)
    grip:SetScript("OnHide", StopSizing)
    UI.grip = grip

    BuildSidebar()
    for _, sec in ipairs(SECTIONS) do
        local page = CreateFrame("Frame", nil, frame)
        UI.AnchorPage(page, false)
        page:Hide()
        pages[sec.key] = page
    end

    BuildRosterPage(pages.roster)
    BuildRemoveDialog()
    BuildSettingsPage(pages.settings)
    BuildNoGuildPage(pages.noguild)
    BuildChartsPage(pages.charts)
    BuildProfessionsPage(pages.professions)
    BuildLevelsPage(pages.levels)
    BuildManagementPage(pages.management)
    BuildGuidePage(pages.guide)
    BuildAuditPage(pages.audit)
    BuildBankPage(pages.bank)
    BuildHistoryPage(pages.history)
    BuildRanksPage(pages.ranks)

    frame:SetScript("OnShow", function()
        ns.Roster.RequestServerUpdate()
        UI.RefreshGuildHeader()
        UpdateHScroll()
        RefreshList()
        RefreshDetail()
        RefreshRanks()
        if pages.charts:IsShown() then UI.RefreshCharts() end
        if pages.professions:IsShown() then UI.RefreshProfessions() end
        if pages.levels:IsShown() then UI.RefreshLevels() end
        if pages.management:IsShown() then UI.RefreshManagement() end
        if pages.guide:IsShown() then UI.RefreshGuide() end
        UI.ApplyGuildState()
        -- First time ever (in a guild): start on Getting started.
        if not ns.db.guideSeen and IsInGuild() then
            ns.db.guideSeen = true
            SelectSection("guide")
        end
    end)

    BuildWheelScaling()
    UI.RestorePosition()
    UI.ApplyGuildState()
end

function UI.Show(pageKey)
    if not frame then
        if buildError then ReportBuildError() end
        return
    end
    frame:Show()
    if pageKey then SelectSection(pageKey) end
end

function UI.Toggle()
    if not frame then
        if buildError then ReportBuildError() end
        return
    end
    frame:SetShown(not frame:IsShown())
end

-------------------------------------------------------------------------------
-- Wiring
-------------------------------------------------------------------------------
-- If building the window fails, report it in chat (WoW hides Lua errors by
-- default) and remove the half-built window so it can't swallow Esc.
function ReportBuildError()
    ns.Print("|cffff5555the window failed to build:|r " .. tostring(buildError))
end

ns.On("PLAYER_LOGIN", function()
    local ok, err = xpcall(Build, function(e)
        -- Also hand the error to WoW's handler so it shows in the normal
        -- Lua error popup (with stack and locals) when scriptErrors is on.
        geterrorhandler()(e)
        return tostring(e)
    end)
    if not ok then
        buildError = err
        if frame then
            frame:Hide()
            tDeleteItem(UISpecialFrames, "GuildGatekeeperFrame")
            frame = nil
            UI.frame = nil
        end
        ReportBuildError()
        return
    end
    Skin("Shell", frame)
    Skin("CloseButton", frame.CloseButton)
    -- Optional EllesmereUI theme, unless turned off in Settings (applies on reload).
    if EllesmereUI and EllesmereUI.RegisterSkin and ns.db.settings.useEllesmere ~= false then
        EllesmereUI.RegisterSkin("GuildGatekeeper", function(S)
            skin = S
            ApplySkinQueue()
            if nav.divider and not UI.compact then nav.divider:Show() end
        end)
    end
end)

ns.Roster.OnChange(function()
    if frame and frame:IsShown() then
        UI.RefreshGuildHeader()
        RefreshList()
        RefreshDetail()
        if pages.charts and pages.charts:IsShown() then UI.RefreshCharts() end
        if pages.professions and pages.professions:IsShown() then UI.RefreshProfessions() end
        if pages.levels and pages.levels:IsShown() then UI.RefreshLevels() end
        if pages.ranks and pages.ranks:IsShown() then RefreshRanks() end
        if pages.management and pages.management:IsShown() then UI.RefreshManagement() end
        if pages.guide and pages.guide:IsShown() then UI.RefreshGuide() end
    end
end)

ns.Audit.OnChange(function()
    if frame and frame:IsShown() and pages.audit and pages.audit:IsShown() then UI.RefreshAudit() end
    if frame and frame:IsShown() and pages.management and pages.management:IsShown() then UI.RefreshManagement() end
end)

ns.Promotions.OnChange(function()
    if frame and frame:IsShown() and pages.management and pages.management:IsShown() then UI.RefreshManagement() end
    if rulesDialog and rulesDialog:IsShown() then RefreshRulesDialog() end
end)

ns.Bank.OnChange(function()
    if frame and frame:IsShown() and pages.bank and pages.bank:IsShown() then UI.RefreshBank() end
end)

ns.Ranks.OnChange(function()
    if frame and frame:IsShown() then RefreshRanks() end
end)

-- Alt changes reach the roster list/detail through Roster.Reannotate; the
-- Ranks page (threshold picker) and the link dialog refresh here.
-- Officers-only pages and this player's rank (roster) decide which pages
-- show; lay the sidebar out again only when that changes.
local lastHidden
local function CheckHiddenPages()
    if not frame then return end
    local sig = HiddenSignature()
    if sig ~= lastHidden then
        lastHidden = sig
        UI.ApplyGuildState()
    end
end
ns.Alts.OnChange(function()
    if frame and frame:IsShown() then RefreshRanks() end
    RefreshLinkDialog()
    CheckHiddenPages()
end)
ns.Roster.OnChange(function()
    RefreshLinkDialog()
    CheckHiddenPages()
end)
ns.Comms.onSettingChanged = function()
    UI.RefreshSettings()
    if frame and frame:IsShown() then RefreshDetail() end
end

-- Guild joined/left, or the tabard changed.
ns.On("PLAYER_GUILD_UPDATE", function()
    if frame and frame:IsShown() then
        UI.RefreshGuildHeader()
        UI.ApplyGuildState()
    end
end)

-------------------------------------------------------------------------------
-- Key bindings (Bindings.xml; Options > Keybindings > Guild Gatekeeper)
-------------------------------------------------------------------------------
_G.BINDING_HEADER_GUILDGATEKEEPER = "Guild Gatekeeper"
_G.BINDING_NAME_GUILDGATEKEEPER_TOGGLE = "Open / close Guild Gatekeeper"
_G.BINDING_NAME_GUILDGATEKEEPER_ROSTER = "Open / close the roster"
_G.BINDING_NAME_GUILDGATEKEEPER_CHARTS = "Open / close charts"
_G.BINDING_NAME_GUILDGATEKEEPER_RANKS = "Open / close ranks"
_G.BINDING_NAME_GUILDGATEKEEPER_AUDIT = "Open / close the audit log"
_G.BINDING_NAME_GUILDGATEKEEPER_SETTINGS = "Open / close settings"

-- Opens the window on a section, or closes it if that section is already showing.
function UI.ToggleSection(key)
    if frame and frame:IsShown() and ns.cdb.section == key then
        frame:Hide()
    else
        UI.Show(key)
    end
end

function GuildGatekeeper_Binding(action)
    if action == "toggle" then UI.Toggle() else UI.ToggleSection(action) end
end

ns.Declared.OnChange(function() UI.RefreshSettings() end)
