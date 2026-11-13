-- Guild Guardian: main window (sidebar navigation + section pages).
-- Built once at PLAYER_LOGIN so the secure buttons are never created in combat.
local _, ns = ...

local UI = {}
ns.UI = UI

local NAV_WIDTH = 150        -- left sidebar; pages keep a 1000 px content area
local WIDTH, HEIGHT = NAV_WIDTH + 1000, 540
local COMPACT_WIDTH = 580   -- just the rank list, used while docked to Blizzard's rank panel
local ROW_HEIGHT = 18
local DETAIL_WIDTH = 300

local COLUMNS = {
    { key = "name",        label = "Name",        width = 150 },
    { key = "level",       label = "Lvl",         width = 32 },
    { key = "rankName",    label = "Rank",        width = 92 },
    { key = "zone",        label = "Zone",        width = 120 },
    { key = "lastOnline",  label = "Last seen",   width = 62 },
    { key = "professions", label = "Professions", width = 182 },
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
    fn(item[2])
end

local function Skin(kind, widget, secure)
    if not widget then return end
    local item = { kind, widget, secure }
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
function UI.RestorePosition()
    if not frame or InCombatLockdown() then return end
    local w = ns.cdb and ns.cdb.window or {}
    frame:ClearAllPoints()
    if w.point then
        frame:SetPoint(w.point, UIParent, w.relPoint or w.point, w.x or 0, w.y or 0)
    else
        frame:SetPoint("CENTER")
    end
    UI.docked = false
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
    nav.frame:Hide()
    nav.divider:Hide()
    UI.AnchorPage(pages.ranks, true)
end

function UI.ExitCompact()
    if not frame or not UI.compact then return end
    if InCombatLockdown() then
        exitCompactAfterCombat = true
        return
    end
    UI.compact = false
    frame:SetWidth(WIDTH)
    nav.frame:Show()
    nav.divider:Show()
    UI.AnchorPage(pages.ranks, false)
    UI.RestorePosition()
end

ns.On("PLAYER_REGEN_ENABLED", function()
    if exitCompactAfterCombat then
        exitCompactAfterCombat = false
        UI.ExitCompact()
    end
end)

local function SavePosition()
    local point, _, relPoint, x, y = frame:GetPoint(1)
    ns.cdb.window = { point = point, relPoint = relPoint, x = x, y = y }
    UI.docked = false
end

-------------------------------------------------------------------------------
-- Roster list rows (pooled by the ScrollBox)
-------------------------------------------------------------------------------
local function InitRow(row, entry)
    if not row.cells then
        row.cells = {}
        local x = 4
        for _, col in ipairs(COLUMNS) do
            local fs = Label(row)
            fs:SetPoint("LEFT", x, 0)
            fs:SetWidth(col.width - 6)
            row.cells[col.key] = fs
            x = x + col.width
        end
        local hl = row:CreateTexture(nil, "HIGHLIGHT")
        hl:SetAllPoints()
        hl:SetColorTexture(1, 1, 1, 0.08)
        row.selectedTex = row:CreateTexture(nil, "BACKGROUND")
        row.selectedTex:SetAllPoints()
        row.selectedTex:SetColorTexture(0.3, 0.6, 1, 0.25)
        row:SetScript("OnClick", function(self) UI.Select(self.entry) end)
        -- If anything in the row is cut off (fonts differ between themes),
        -- hovering shows it in full.
        row:SetScript("OnEnter", function(self)
            local truncated = false
            for _, fs in pairs(self.cells) do
                if fs:IsTruncated() then truncated = true end
            end
            local e = self.entry
            if not (truncated and e) then return end
            GameTooltip:SetOwner(self, "ANCHOR_CURSOR_RIGHT")
            GameTooltip:SetText(ClassColored(e.name, e.classFile))
            GameTooltip:AddLine(("Level %s · %s"):format(e.level or "?", e.rankName), 1, 1, 1)
            if e.zone ~= "" then GameTooltip:AddLine(e.zone, 1, 1, 1) end
            if e.professions ~= "" then GameTooltip:AddLine(e.professions, 1, 1, 1, true) end
            GameTooltip:Show()
        end)
        row:SetScript("OnLeave", GameTooltip_Hide)
    end
    row.entry = entry
    local c = row.cells
    -- Alts sit indented under their main; mains show how many alts they have.
    local indent = entry.indent and 14 or 0
    c.name:SetPoint("LEFT", 4 + indent, 0)
    c.name:SetWidth(COLUMNS[1].width - 6 - indent)
    local nameText = ClassColored(entry.name, entry.classFile)
    if entry.altCount and entry.altCount > 0 then
        nameText = nameText .. "  |cff8a8a8a+" .. entry.altCount .. "|r"
    end
    c.name:SetText(nameText)
    c.level:SetText(entry.level or "")
    c.rankName:SetText(entry.rankName)
    c.zone:SetText(entry.zone)
    c.lastOnline:SetText(entry.online and "|cff40ff40online|r" or (entry.lastOnline or ""))
    c.professions:SetText(entry.professions)
    local alpha = entry.online and 1 or 0.6
    for _, fs in pairs(c) do fs:SetAlpha(alpha) end
    row.selectedTex:SetShown(entry.guid == selectedGUID)
end

local function RefreshList()
    if not frame then return end
    filters.onlineOnly = ns.db.settings.onlineOnly
    filters.mainsOnly = ns.db.settings.mainsOnly
    local list = ns.Roster.Filter(filters)
    roster.scrollBox:SetDataProvider(CreateDataProvider(list), ScrollBoxConstants.RetainScrollPosition)
    roster.count:SetFormattedText("%d shown · %d online · %d members",
        #list, ns.Roster.CountOnline(), #ns.Roster.members)
    if ns.Roster.lastScanAt then
        roster.updated:SetText("Updated " .. date("%H:%M:%S", ns.Roster.lastScanAt))
    end
end

-------------------------------------------------------------------------------
-- Detail panel
-------------------------------------------------------------------------------
local DETAIL_FIELDS = {
    { key = "status",       label = "Status" },
    { key = "professions",  label = "Professions" },
    { key = "reported",     label = "Shared by Guild Guardian" },
    { key = "note",         label = "Public note",  lines = 2 },
    { key = "officerNote",  label = "Officer note", lines = 2 },
    { key = "alts",         label = "Main & alts",  lines = 3 },
}

local function MemberName(guid)
    local e = ns.Roster.byGUID[guid]
    if not e then return nil end
    return ClassColored(e.name, e.classFile) .. " |cffaaaaaa(" .. (e.level or "?") .. ")|r"
end

local function AltsText(e)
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

local function ReportedText(e)
    local r = e.reported
    if e.isSelf then
        return ns.Comms.IsSharing() and "You are sharing your data" or "|cff8a8a8aYou are not sharing (see Settings)|r"
    end
    if not r then return "|cff8a8a8aNothing shared|r" end
    local parts = {}
    if r.specName then parts[#parts + 1] = r.specName end
    if r.ilvl then parts[#parts + 1] = "item level " .. r.ilvl end
    parts[#parts + 1] = "|cffaaaaaa" .. date("%Y-%m-%d %H:%M", r.ts) .. "|r"
    return table.concat(parts, " · ")
end

local function LinkPermissionText()
    local order, name = ns.Alts.Threshold()
    if order then
        return ("Linking alts is limited to %s and higher ranks."):format(name)
    end
    return "Linking alts is limited to members who can promote, until the Guild Master picks a rank on the Ranks page."
end

local function RefreshDetail()
    if not frame then return end
    local e = selectedGUID and ns.Roster.byGUID[selectedGUID]
    if not e then
        detail.name:SetText("Select a member")
        detail.sub:SetText("")
        for _, f in ipairs(DETAIL_FIELDS) do detail.values[f.key]:SetText("") end
        detail.whisper:Disable()
        detail.linkAlt:Disable()
        detail.setMain:Disable()
        detail.unlink:Disable()
        return
    end
    detail.name:SetText(ClassColored(e.name, e.classFile))
    detail.sub:SetText(("Level %s %s · %s (%s of %d)"):format(e.level or "?", e.className or "",
        e.rankName, e.rankOrder or "?", ns.Roster.numRanks or 0))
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
    local canLink = ns.Alts.CanLink()
    detail.linkAlt:SetEnabled(canLink)
    detail.setMain:SetEnabled(canLink and e.mainGUID ~= nil)
    detail.unlink:SetEnabled(canLink and e.mainGUID ~= nil)
    v.note:SetText(e.note ~= "" and e.note or "—")
    local canView = C_GuildInfo.CanViewOfficerNote and C_GuildInfo.CanViewOfficerNote()
    v.officerNote:SetText(canView and (e.officerNote ~= "" and e.officerNote or "—") or "(hidden)")
    detail.whisper:SetEnabled(e.online and not e.isSelf)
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
        dangerFont = CreateFont("GuildGuardianDangerFont")
        dangerFont:CopyFontObject(GameFontNormal)
        dangerFont:SetTextColor(1, 0.3, 0.3)
    end
    return dangerFont
end

local function ConfirmDelete(index, name)
    StaticPopupDialogs.GUILDGUARDIAN_DELETE_RANK = StaticPopupDialogs.GUILDGUARDIAN_DELETE_RANK or {
        text = "Delete the empty rank \"%s\"?",
        button1 = YES, button2 = NO,
        OnAccept = function(_, data) ns.Ranks.Delete(data) end,
        timeout = 0, whileDead = true, hideOnEscape = true,
    }
    StaticPopup_Show("GUILDGUARDIAN_DELETE_RANK", name, nil, index)
end

local function RefreshRanks()
    if not frame then return end
    local list = ns.Ranks.List()
    local editable = ns.Ranks.CanEdit() and not ns.Ranks.busy
    for i, row in ipairs(ranksUI.rows) do
        local r = list[i]
        row:SetShown(r ~= nil)
        if r then
            row.index:SetText(r.index)
            row.name:SetText(r.name)
            row.members:SetText(r.members == 1 and "1 member" or (r.members .. " members"))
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
        ranksUI.linkHint:SetText(rankName .. " and every rank above it can link alts.")
    elseif IsGuildLeader() then
        ranksUI.linkHint:SetText("Pick the lowest rank allowed to link alts. Until then, members who can promote may link.")
    else
        ranksUI.linkHint:SetText("Chosen by the Guild Master. Until then, members who can promote may link.")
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
        row:SetSize(520, 30)
        row:SetPoint("TOPLEFT", 12, -8 - (i - 1) * 34)
        row.index = Label(row, "GameFontNormal")
        row.index:SetPoint("LEFT", 0, 0)
        row.index:SetWidth(24)
        row.name = Label(row, "GameFontHighlight")
        row.name:SetPoint("LEFT", 28, 0)
        row.name:SetWidth(200)
        row.members = Label(row, "GameFontDisableSmall")
        row.members:SetPoint("LEFT", 232, 0)
        row.members:SetWidth(90)
        row.up = Button(row, "Up", 50, function(b) ns.Ranks.ShiftUp(b:GetParent().rank.index) end)
        row.up:SetPoint("LEFT", 326, 0)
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

    -- Alt-linking permission: the GM picks the lowest rank allowed to link.
    local linkLabel = Label(inset, "GameFontNormal", "Alt linking:")
    linkLabel:SetPoint("BOTTOMLEFT", 12, 20)
    local dd = CreateFrame("DropdownButton", nil, inset, "WowStyle1DropdownTemplate")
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

    ranksUI.add = Button(page, "Add rank", 110, function() ns.Ranks.Add() end)
    ranksUI.add:SetPoint("BOTTOMLEFT", 12, 12)
    ranksUI.rename = Button(page, "Rename / permissions…", 170, function() ns.Ranks.OpenBlizzardPanel() end)
    ranksUI.rename:SetPoint("LEFT", ranksUI.add, "RIGHT", 8, 0)
    ranksUI.info = Label(page, "GameFontNormalSmall")
    ranksUI.info:SetPoint("BOTTOMRIGHT", -16, 18)
    ranksUI.info:SetJustifyH("RIGHT")

    local hint = Label(page, "GameFontDisableSmall",
        "Renaming ranks is only allowed in Blizzard's rank panel; the button opens it with this window docked beside it.")
    hint:SetPoint("TOPLEFT", 14, -36)
    hint:SetPoint("RIGHT", -14, 0)
    hint:SetWordWrap(true)
    hint:SetJustifyV("TOP")
end

-------------------------------------------------------------------------------
-- Settings page
-------------------------------------------------------------------------------
local settingsUI = {}

function UI.RefreshSettings()
    if not settingsUI.share then return end
    settingsUI.share:SetChecked(ns.Comms.IsSharing())
    local s = ns.Comms.stats
    local last = s.lastSelfSend and date("%Y-%m-%d %H:%M", s.lastSelfSend) or "not this session"
    settingsUI.status:SetText(("Last shared: %s\nGuild members sharing with you: %d"):format(
        last, ns.Comms.CountReporters()))
end

local function BuildSettingsPage(page)
    local header = Label(page, "GameFontNormalLarge", "Data sharing")
    header:SetPoint("TOPLEFT", 20, -44)

    local share = CreateFrame("CheckButton", nil, page, "UICheckButtonTemplate")
    share:SetSize(24, 24)
    share:SetPoint("TOPLEFT", header, "BOTTOMLEFT", -4, -12)
    share.Text:ClearAllPoints()
    share.Text:SetPoint("LEFT", share, "RIGHT", 4, 0)
    share.Text:SetFontObject("GameFontHighlight")
    share.Text:SetText("Share my character's spec, item level, and profession levels")
    share:SetScript("OnClick", function(self)
        ns.Comms.SetSharing(self:GetChecked())
        UI.RefreshSettings()
    end)
    Skin("Checkbox", share)
    settingsUI.share = share

    local about = Label(page, "GameFontDisableSmall",
        "Only guildmates who also run Guild Guardian receive it. Turning this off stops new updates; "
        .. "what you already shared stays with them, marked with the date it was shared.")
    about:SetPoint("TOPLEFT", share, "BOTTOMLEFT", 4, -6)
    about:SetWidth(620)
    about:SetWordWrap(true)

    settingsUI.status = Label(page, "GameFontHighlightSmall")
    settingsUI.status:SetPoint("TOPLEFT", about, "BOTTOMLEFT", 0, -14)
    settingsUI.status:SetWordWrap(true)

    local altsNote = Label(page, "GameFontDisableSmall",
        "Alt links and the Guild Master's alt-linking rank are always kept in sync between Guild Guardian "
        .. "users, because they are guild records rather than personal data.")
    altsNote:SetPoint("TOPLEFT", settingsUI.status, "BOTTOMLEFT", 0, -18)
    altsNote:SetWidth(620)
    altsNote:SetWordWrap(true)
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
    local d = CreateFrame("Frame", "GuildGuardianLinkDialog", UIParent, "ButtonFrameTemplate")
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
    table.insert(UISpecialFrames, "GuildGuardianLinkDialog")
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
-- Roster page
-------------------------------------------------------------------------------
local function BuildRosterPage(page)
    -- Toolbar row: vertically centered in the band between the title bar
    -- (25 px) and the list (top at -62), i.e. centered on y = -44.
    local search = CreateFrame("EditBox", nil, page, "SearchBoxTemplate")
    search:SetSize(250, 20)
    search:SetPoint("LEFT", page, "TOPLEFT", 18, -44)
    search.Instructions:SetText("Search name, rank, zone, notes…")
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

    local online = CreateFrame("CheckButton", nil, page, "UICheckButtonTemplate")
    online:SetSize(24, 24)
    online:SetPoint("LEFT", search, "RIGHT", 16, 0)
    online.Text:ClearAllPoints()
    online.Text:SetPoint("LEFT", online, "RIGHT", 4, 0)
    online.Text:SetText("Online only")
    online:SetChecked(ns.db.settings.onlineOnly)
    online:SetScript("OnClick", function(self)
        ns.db.settings.onlineOnly = self:GetChecked()
        RefreshList()
    end)
    Skin("Checkbox", online)

    local mains = CreateFrame("CheckButton", nil, page, "UICheckButtonTemplate")
    mains:SetSize(24, 24)
    mains:SetPoint("LEFT", online.Text, "RIGHT", 16, 0)
    mains.Text:ClearAllPoints()
    mains.Text:SetPoint("LEFT", mains, "RIGHT", 4, 0)
    mains.Text:SetText("Mains only")
    mains:SetChecked(ns.db.settings.mainsOnly)
    mains:SetScript("OnClick", function(self)
        ns.db.settings.mainsOnly = self:GetChecked()
        RefreshList()
    end)
    Skin("Checkbox", mains)

    -- Refresh sits over the detail column, with a timestamp so a click is
    -- visibly acknowledged even when the server has nothing new.
    local refresh = Button(page, "Refresh", 90, function(self)
        ns.Roster.RequestServerUpdate(true)
        ns.Roster.Scan()
        self:Disable()
        C_Timer.After(2, function() self:Enable() end)
    end)
    refresh:SetPoint("RIGHT", page, "TOPRIGHT", -12, -44)
    roster.updated = Label(page, "GameFontDisableSmall")
    roster.updated:SetPoint("RIGHT", refresh, "LEFT", -10, 0)
    roster.updated:SetJustifyH("RIGHT")

    roster.count = Label(page, "GameFontNormalSmall")
    roster.count:SetJustifyH("RIGHT")

    -- List
    local listInset = CreateFrame("Frame", nil, page, "InsetFrameTemplate")
    Skin("Inset", listInset)
    listInset:SetPoint("TOPLEFT", 10, -62)
    listInset:SetPoint("BOTTOMRIGHT", -DETAIL_WIDTH - 16, 10)
    -- Member count right-aligned with the list's right edge, on the toolbar row.
    roster.count:SetPoint("RIGHT", listInset, "TOPRIGHT", -6, 18)

    local x = 8
    for _, col in ipairs(COLUMNS) do
        local h = Label(listInset, "GameFontNormalSmall", col.label)
        h:SetPoint("TOPLEFT", x, -6)
        x = x + col.width
    end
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

    -- Detail
    local d = CreateFrame("Frame", nil, page, "InsetFrameTemplate")
    Skin("Inset", d)
    local divider = page:CreateTexture(nil, "ARTWORK")
    divider:SetColorTexture(1, 1, 1, 0.08)
    divider:SetWidth(1)
    divider:SetPoint("TOP", listInset, "TOPRIGHT", 3, 0)
    divider:SetPoint("BOTTOM", listInset, "BOTTOMRIGHT", 3, 0)
    d:SetPoint("TOPLEFT", listInset, "TOPRIGHT", 6, 0)
    d:SetPoint("BOTTOMRIGHT", -10, 10)
    detail.frame = d

    detail.name = Label(d, "GameFontNormalLarge")
    detail.name:SetPoint("TOPLEFT", 12, -12)
    detail.name:SetPoint("RIGHT", -12, 0)
    detail.sub = Label(d, "GameFontHighlightSmall")
    detail.sub:SetPoint("TOPLEFT", detail.name, "BOTTOMLEFT", 0, -4)

    detail.values = {}
    local prev = detail.sub
    for _, f in ipairs(DETAIL_FIELDS) do
        local label = Label(d, "GameFontNormalSmall", f.label)
        label:SetPoint("TOPLEFT", prev, "BOTTOMLEFT", 0, -10)
        local value = Label(d, "GameFontHighlightSmall")
        value:SetPoint("TOPLEFT", label, "BOTTOMLEFT", 0, -2)
        value:SetPoint("RIGHT", d, "RIGHT", -12, 0)
        if f.lines then
            value:SetWordWrap(true)
            value:SetMaxLines(f.lines)
        end
        detail.values[f.key] = value
        prev = value
    end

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
    detail.linkAlt:SetPoint("TOPLEFT", prev, "BOTTOMLEFT", 0, -6)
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

    detail.whisper = Button(d, WHISPER or "Whisper", 100, function()
        local e = selectedGUID and ns.Roster.byGUID[selectedGUID]
        if not e then return end
        local tell = (ChatFrameUtil and ChatFrameUtil.SendTell) or ChatFrame_SendTell
        if tell then tell(e.name) end
    end)
    detail.whisper:SetPoint("BOTTOMLEFT", 12, 12)
end

-------------------------------------------------------------------------------
-- Tabs and window
-------------------------------------------------------------------------------
-- Sidebar sections, top to bottom. New sections (Alts, Bank, Audit log,
-- Settings) are added here plus a Build function for their page.
local SECTIONS = {
    { key = "roster", label = "Roster" },
    { key = "ranks",  label = "Ranks" },
    { key = "settings", label = "Settings" },
}
local NAV_ROW_HEIGHT = 28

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
    if not pages[key] then key = SECTIONS[1].key end
    for _, sec in ipairs(SECTIONS) do pages[sec.key]:SetShown(sec.key == key) end
    for _, b in ipairs(nav.buttons) do
        local on = b.key == key
        b.selected:SetShown(on)
        b.bar:SetShown(on)
        if on then b.label:SetTextColor(1, 1, 1) else b.label:SetTextColor(0.62, 0.62, 0.62) end
    end
    ns.cdb.section = key
    if key == "ranks" then RefreshRanks()
    elseif key == "settings" then UI.RefreshSettings()
    else RefreshList(); RefreshDetail() end
end

local function BuildSidebar()
    local f = CreateFrame("Frame", nil, frame)
    f:SetPoint("TOPLEFT", frame, "TOPLEFT", 10, -34)
    f:SetPoint("BOTTOMLEFT", frame, "BOTTOMLEFT", 10, 10)
    f:SetWidth(NAV_WIDTH - 16)
    nav.frame = f

    local divider = frame:CreateTexture(nil, "ARTWORK")
    divider:SetColorTexture(1, 1, 1, 0.08)
    divider:SetWidth(1)
    divider:SetPoint("TOPLEFT", frame, "TOPLEFT", NAV_WIDTH - 1, -30)
    divider:SetPoint("BOTTOMLEFT", frame, "BOTTOMLEFT", NAV_WIDTH - 1, 8)
    nav.divider = divider

    local r, g, b = AccentColor()
    for i, sec in ipairs(SECTIONS) do
        local btn = CreateFrame("Button", nil, f)
        btn:SetHeight(NAV_ROW_HEIGHT)
        btn:SetPoint("TOPLEFT", 0, -(i - 1) * (NAV_ROW_HEIGHT + 2))
        btn:SetPoint("RIGHT", f, "RIGHT", 0, 0)
        btn.key = sec.key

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
end

local function Build()
    frame = CreateFrame("Frame", "GuildGuardianFrame", UIParent, "ButtonFrameTemplate")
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
        frame:SetTitle("Guild Guardian")
    elseif frame.TitleContainer then
        frame.TitleContainer.TitleText:SetText("Guild Guardian")
    end
    table.insert(UISpecialFrames, "GuildGuardianFrame")   -- Esc closes it
    frame:Hide()

    BuildSidebar()
    for _, sec in ipairs(SECTIONS) do
        local page = CreateFrame("Frame", nil, frame)
        UI.AnchorPage(page, false)
        page:Hide()
        pages[sec.key] = page
    end

    BuildRosterPage(pages.roster)
    BuildSettingsPage(pages.settings)
    BuildRanksPage(pages.ranks)

    frame:SetScript("OnShow", function()
        ns.Roster.RequestServerUpdate()
        RefreshList()
        RefreshDetail()
        RefreshRanks()
    end)

    UI.RestorePosition()
    SelectSection(ns.cdb.section or "roster")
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
            tDeleteItem(UISpecialFrames, "GuildGuardianFrame")
            frame = nil
            UI.frame = nil
        end
        ReportBuildError()
        return
    end
    Skin("Shell", frame)
    Skin("CloseButton", frame.CloseButton)
    -- Optional EllesmereUI theme. The two secure buttons stay stock (spec §7).
    if EllesmereUI and EllesmereUI.RegisterSkin then
        EllesmereUI.RegisterSkin("GuildGuardian", function(S)
            skin = S
            ApplySkinQueue()
        end)
    end
end)

ns.Roster.OnChange(function()
    if frame and frame:IsShown() then
        RefreshList()
        RefreshDetail()
    end
end)

ns.Ranks.OnChange(function()
    if frame and frame:IsShown() then RefreshRanks() end
end)

-- Alt changes reach the roster list/detail through Roster.Reannotate; the
-- Ranks page (threshold picker) and the link dialog refresh here.
ns.Alts.OnChange(function()
    if frame and frame:IsShown() then RefreshRanks() end
    RefreshLinkDialog()
end)
ns.Roster.OnChange(RefreshLinkDialog)
ns.Comms.onSettingChanged = function()
    UI.RefreshSettings()
    if frame and frame:IsShown() then RefreshDetail() end
end
