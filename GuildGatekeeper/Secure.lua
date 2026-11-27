-- Guild Gatekeeper: secure promote/demote buttons.
-- C_GuildInfo.Promote/Demote are blocked for addons, but /gpromote and /gdemote
-- run from a secure macro button (Ric's tests T11/T11b, 2026-11-11). One click
-- moves one member one rank. The buttons are created once at PLAYER_LOGIN and
-- their attributes only change out of combat.
local _, ns = ...

local Secure = {}
ns.Secure = Secure

local WAIT_NOTICE = 3        -- seconds before "Waiting for the server..."
local CONFIRM_TIMEOUT = 15   -- give up waiting after this
local MAX_NAME_BYTES = (Constants and Constants.ChatFrameConstants
    and Constants.ChatFrameConstants.MaxCharacterNameBytes) or 48

local promote, demote, overlay
local wantShown = true   -- hidden for players who can neither promote nor demote
local selected          -- roster entry currently armed
local pending           -- { guid, kind, from, expect, timer }
local armAfterCombat = false
local awaitingRoster = false -- after a timeout: stay disabled until fresh roster data

Secure.status = ""
local statusListeners = {}
function Secure.OnStatus(fn) table.insert(statusListeners, fn) end
local function SetStatus(text)
    Secure.status = text or ""
    for i = 1, #statusListeners do statusListeners[i](Secure.status) end
end

-- Only names straight from the roster, with nothing that could break out of
-- the macro line: no control chars, "/", "|", or quotes, and not too long.
function Secure.IsSafeMacroName(name)
    if type(name) ~= "string" or ns.IsSecret(name) or name == "" then return false end
    if #name > MAX_NAME_BYTES then return false end
    if name:find("[%c/|\"]") then return false end
    return strtrim(name) == name
end

-------------------------------------------------------------------------------
-- Permission checks (insecure, display only; the server has the final say)
-------------------------------------------------------------------------------
local function AssignmentAllowed(entry, newOrder)
    local f = C_GuildInfo.IsGuildRankAssignmentAllowed
    if not f then return true end
    local ok, allowed = pcall(f, entry.guid, newOrder)
    return not ok or allowed ~= false
end

function Secure.CanPromote(entry)
    if not (entry and entry.rankOrder and CanGuildPromote and CanGuildPromote()) then return false end
    if entry.isSelf then return false end
    local myOrder = ns.Roster.myRankOrder
    local newOrder = entry.rankOrder - 1
    -- Nobody is promoted into rank 1 (GM), or above the rank just below yours.
    if newOrder < 2 or (myOrder and newOrder <= myOrder) then return false end
    return AssignmentAllowed(entry, newOrder)
end

function Secure.CanDemote(entry)
    if not (entry and entry.rankOrder and CanGuildDemote and CanGuildDemote()) then return false end
    if entry.isSelf or entry.rankOrder == 1 then return false end
    local myOrder = ns.Roster.myRankOrder
    if myOrder and entry.rankOrder <= myOrder then return false end
    local newOrder = entry.rankOrder + 1
    if newOrder > (ns.Roster.numRanks or 0) then return false end
    return AssignmentAllowed(entry, newOrder)
end

-------------------------------------------------------------------------------
-- Arming
-------------------------------------------------------------------------------
local function Disarm()
    if InCombatLockdown() then return end
    promote:SetAttribute("macrotext", nil)
    demote:SetAttribute("macrotext", nil)
    promote:Disable()
    demote:Disable()
end

-- Points the buttons at `entry` (or clears them when nil). Out of combat only.
function Secure.Arm(entry)
    -- A new selection clears the last result ("Demoted X…"). Roster refreshes
    -- re-arm the same member and keep it; an in-flight change keeps its status.
    local previousGUID = selected and selected.guid
    selected = entry
    if not pending and (entry and entry.guid) ~= previousGUID then SetStatus("") end
    if not promote then return end
    if InCombatLockdown() then
        armAfterCombat = true
        return
    end
    if pending or awaitingRoster then return end   -- stay disabled until confirmed
    if not entry or not Secure.IsSafeMacroName(entry.name) then
        Disarm()
        return
    end
    -- Never quote the name: /gpromote passes the text verbatim (quoted = no-op).
    promote:SetAttribute("macrotext", "/gpromote " .. entry.name)
    demote:SetAttribute("macrotext", "/gdemote " .. entry.name)
    promote:SetEnabled(Secure.CanPromote(entry))
    demote:SetEnabled(Secure.CanDemote(entry))
end

-------------------------------------------------------------------------------
-- Click confirmation and audit log
-------------------------------------------------------------------------------
local function AddAudit(entry, kind, from, to)
    local g = ns.GuildData()
    if not g then return end
    local me = UnitGUID("player")
    table.insert(g.audit, {
        ts = GetServerTime(), by = ns.Safe(me), byName = ns.Safe(UnitName("player")),
        target = entry.guid, targetName = entry.name, kind = kind, from = from, to = to,
    })
    while #g.audit > 500 do table.remove(g.audit, 1) end
end

local function ClearPending()
    local p = pending
    if p then
        if p.notice then p.notice:Cancel() end
        if p.timer then p.timer:Cancel() end
    end
    pending = nil
    return p
end

-- The change happened. Updating the roster entry re-arms the buttons via
-- Roster.OnChange (pending is already cleared, so that path just re-arms).
local function Confirm(newRankName)
    local p = ClearPending()
    if not p then return end
    ns.Roster.ApplyRankChange(p.guid, p.expect, newRankName)
    local e = ns.Roster.byGUID[p.guid]
    if e then AddAudit(e, p.kind, p.from, p.expect) end
    SetStatus((p.kind == "promote" and "Promoted " or "Demoted ") .. p.name
        .. " to " .. (e and e.rankName or newRankName or "?") .. ".")
end

-- Builds a Lua pattern from a localized format string such as
-- ERR_GUILD_PROMOTE_SSS ("%s has promoted %s to %s.").
local function PatternFromFormat(fmt)
    if type(fmt) ~= "string" then return nil end
    -- 1) mark each %s / %1$s with a placeholder byte, 2) escape pattern magic
    -- characters, 3) turn the placeholders into captures.
    local p = fmt:gsub("%%%d*%$?s", "\001")
    p = p:gsub("([%(%)%.%+%-%*%?%[%]%^%$%%])", "%%%1")
    p = p:gsub("\001", "(.+)")
    return "^" .. p .. "$"
end

local PROMOTE_PATTERN = PatternFromFormat(ERR_GUILD_PROMOTE_SSS) or "^(.+) has promoted (.+) to (.+)%.$"
local DEMOTE_PATTERN = PatternFromFormat(ERR_GUILD_DEMOTE_SSS) or "^(.+) has demoted (.+) to (.+)%.$"

local function OnClicked(kind, button, down)
    if down then return end        -- only the up phase is registered; belt-and-braces
    local entry = selected
    if not entry or not entry.rankOrder then return end
    local expect = entry.rankOrder + (kind == "promote" and -1 or 1)
    pending = { guid = entry.guid, name = entry.name, kind = kind, from = entry.rankOrder, expect = expect }
    if not InCombatLockdown() then
        promote:Disable()
        demote:Disable()
    end
    SetStatus(kind == "promote" and "Promoting…" or "Demoting…")
    ns.Roster.RequestServerUpdate(true)
    pending.notice = C_Timer.NewTimer(WAIT_NOTICE, function()
        if pending then SetStatus("Waiting for the server...") end
    end)
    pending.timer = C_Timer.NewTimer(CONFIRM_TIMEOUT, function()
        if not pending then return end
        ClearPending()
        -- Don't re-arm from possibly stale data; wait for the next roster update.
        awaitingRoster = true
        SetStatus("No confirmation from the server. Buttons unlock when the roster refreshes.")
        ns.Roster.RequestServerUpdate(true)
    end)
end

-- Roster refreshed: was the pending change applied?
ns.Roster.OnChange(function()
    if pending then
        local e = ns.Roster.byGUID[pending.guid]
        if e and e.rankOrder == pending.expect then Confirm(e.rankName) end
        return
    end
    awaitingRoster = false
    if selected then
        local fresh = ns.Roster.byGUID[selected.guid]
        Secure.Arm(fresh)
    end
end)

-- The server's system message ("X has promoted Y to Z.") arrives right away,
-- long before the roster update, so it is the primary confirmation.
ns.On("CHAT_MSG_SYSTEM", function(_, msg)
    if not pending then return end
    if type(msg) ~= "string" or ns.IsSecret(msg) then return end
    local pattern = pending.kind == "promote" and PROMOTE_PATTERN or DEMOTE_PATTERN
    local _, target, newRank = msg:match(pattern)
    if target and target == pending.name then
        Confirm(newRank)
    end
end)

-------------------------------------------------------------------------------
-- Combat: freeze with an insecure overlay; never touch the buttons in combat.
-------------------------------------------------------------------------------
-- Shows or hides the Promote/Demote buttons. Protected frames can't be shown
-- or hidden in combat, so a change requested then is applied afterwards.
function Secure.SetShown(show)
    wantShown = show and true or false
    if not promote or InCombatLockdown() then return end
    promote:SetShown(wantShown)
    demote:SetShown(wantShown)
end

ns.On("PLAYER_REGEN_DISABLED", function()
    if overlay then overlay:SetShown(wantShown) end
end)

ns.On("PLAYER_REGEN_ENABLED", function()
    if overlay then overlay:Hide() end
    if promote then
        promote:SetShown(wantShown)
        demote:SetShown(wantShown)
    end
    if armAfterCombat then
        armAfterCombat = false
        Secure.Arm(selected and ns.Roster.byGUID[selected.guid] or selected)
    end
end)

-------------------------------------------------------------------------------
-- Show/hide for other protected frames (e.g. the notes button), deferred
-- until after combat when needed.
local pendingShown = {}
function Secure.SetFrameShown(f, show)
    if not f then return end
    if InCombatLockdown() then
        pendingShown[f] = show and true or false
        return
    end
    f:SetShown(show)
end
ns.On("PLAYER_REGEN_ENABLED", function()
    for f, show in pairs(pendingShown) do f:SetShown(show) end
    wipe(pendingShown)
end)

-- "Edit notes…": Blizzard blocks addons from editing guild notes, both
-- C_GuildInfo.SetNote and Blizzard's own note popup when an addon opens it
-- (T5, Forever 2026-11-13). This secure button instead presses Blizzard's
-- Guild micro button ("click" action), so Blizzard opens its guild window
-- itself, untainted, and notes edited there save normally (tested in-game).
-- It can't preselect the member; that would taint the window again.
function Secure.CreateGuildWindowButton(parent, x, y)
    if not GuildMicroButton then return nil end
    local b = CreateFrame("Button", "GuildGatekeeperGuildWindowButton", parent,
        "SecureActionButtonTemplate, UIPanelButtonTemplate")
    b:SetSize(100, 22)
    b:SetText("Edit notes…")
    b:SetPoint("BOTTOMLEFT", parent, "BOTTOMLEFT", x, y)
    b:RegisterForClicks("LeftButtonUp")
    b:SetAttribute("useOnKeyDown", false)
    b:SetAttribute("type", "click")
    b:SetAttribute("clickbutton", GuildMicroButton)
    b:SetScript("OnEnter", function(self)
        GameTooltip:SetOwner(self, "ANCHOR_TOP")
        GameTooltip:SetText("Edit notes in Blizzard's guild window", 1, 1, 1)
        GameTooltip:AddLine("Blizzard only allows guild notes to be edited in its own window. "
            .. "This opens it: go to Roster, click the member, then click their note.", nil, nil, nil, true)
        GameTooltip:Show()
    end)
    b:SetScript("OnLeave", GameTooltip_Hide)
    return b
end

-------------------------------------------------------------------------------
-- Invite and remove (Ric's tests, 2026-11-21).
-- Remove: /gremove from a secure macro button works, like promote.
-- Invite: blocked everywhere except Blizzard's own UI. C_GuildInfo.Invite
-- from addon code and /ginvite from a macro button both raise "blocked"
-- popups; only /ginvite typed by hand or Blizzard's guild window works. So
-- GG's Invite… button opens Blizzard's guild window and presses its Invite
-- Member button, through secure clicks, and the player types the name in
-- Blizzard's own box.
-------------------------------------------------------------------------------
function Secure.CanInvite()
    return (CanGuildInvite and CanGuildInvite()) and true or false
end

function Secure.CanRemove(entry)
    if not (entry and entry.rankOrder and CanGuildRemove and CanGuildRemove()) then return false end
    if entry.isSelf or entry.rankOrder == 1 then return false end
    local myOrder = ns.Roster.myRankOrder
    return not (myOrder and entry.rankOrder <= myOrder)
end

-- A secure button that runs a macro line set with Secure.SetMacro.
-- `onClicked` runs after the click (insecure, out of combat in practice).
function Secure.CreateMacroButton(name, parent, label, width, onClicked)
    local b = CreateFrame("Button", name, parent, "SecureActionButtonTemplate, UIPanelButtonTemplate")
    b:SetSize(width or 90, 22)
    b:SetText(label)
    b:SetAttribute("type", "macro")
    b:RegisterForClicks("LeftButtonUp")
    b:SetAttribute("useOnKeyDown", false)
    b:SetScript("PostClick", function(self, _, down)
        if not down and onClicked then onClicked(self) end
    end)
    b:Disable()
    return b
end

-- Points `b` at "/command name", or disarms it when the name isn't safe.
-- Returns whether it is armed. Out of combat only.
function Secure.SetMacro(b, command, name)
    if InCombatLockdown() then return false end
    if name and Secure.IsSafeMacroName(name) then
        b:SetAttribute("macrotext", command .. " " .. name)
        b:Enable()
        return true
    end
    b:SetAttribute("macrotext", nil)
    b:Disable()
    return false
end

-- Invite… : a macro button that clicks GuildMicroButton (opens the guild
-- window, loading Blizzard_Communities if needed) and then a hidden relay
-- whose "clickbutton" is the window's Invite Member button. The relay is
-- pointed at that button when Blizzard_Communities loads, which happens
-- during the first macro line, so one click is normally enough. If the
-- window is already open, the macro skips the first line (it would close it).
local invite, inviteRelay, communitiesHooked
local function InviteMacro()
    local open = CommunitiesFrame and CommunitiesFrame:IsShown()
    if open or not GuildMicroButton then return "/click GuildGatekeeperInviteRelay" end
    return "/click GuildMicroButton\n/click GuildGatekeeperInviteRelay"
end

local function UpdateInvite()
    if not invite or InCombatLockdown() then return end
    local target = CommunitiesFrame and CommunitiesFrame.InviteButton
    if target then inviteRelay:SetAttribute("clickbutton", target) end
    invite:SetAttribute("macrotext", InviteMacro())
    if CommunitiesFrame and not communitiesHooked then
        communitiesHooked = true
        CommunitiesFrame:HookScript("OnShow", UpdateInvite)
        CommunitiesFrame:HookScript("OnHide", UpdateInvite)
    end
end

function Secure.CreateInviteButton(parent)
    inviteRelay = CreateFrame("Button", "GuildGatekeeperInviteRelay", UIParent, "SecureActionButtonTemplate")
    inviteRelay:SetAttribute("type", "click")
    inviteRelay:RegisterForClicks("AnyUp")
    inviteRelay:SetAttribute("useOnKeyDown", false)
    inviteRelay:Hide()

    invite = CreateFrame("Button", "GuildGatekeeperInviteButton", parent,
        "SecureActionButtonTemplate, UIPanelButtonTemplate")
    invite:SetSize(80, 22)
    invite:SetText("Invite…")
    invite:SetAttribute("type", "macro")
    invite:RegisterForClicks("LeftButtonUp")
    invite:SetAttribute("useOnKeyDown", false)
    invite:SetScript("OnEnter", function(self)
        GameTooltip:SetOwner(self, "ANCHOR_BOTTOM")
        GameTooltip:SetText("Invite to the guild", 1, 1, 1)
        GameTooltip:AddLine("Blizzard only allows guild invites from its own window. This opens it and "
            .. "its Invite Member box; type the name there.", nil, nil, nil, true)
        GameTooltip:Show()
    end)
    invite:SetScript("OnLeave", GameTooltip_Hide)
    UpdateInvite()
    return invite
end

ns.On("ADDON_LOADED", function(_, name)
    if name == "Blizzard_Communities" then UpdateInvite() end
end)
ns.On("PLAYER_REGEN_ENABLED", UpdateInvite)

-- Construction (called once from UI build at PLAYER_LOGIN, out of combat)
-------------------------------------------------------------------------------
local function MakeButton(name, parent, label, kind)
    local b = CreateFrame("Button", name, parent, "SecureActionButtonTemplate, UIPanelButtonTemplate")
    b:SetSize(110, 24)
    b:SetText(label)
    b:SetAttribute("type", "macro")
    b:RegisterForClicks("LeftButtonUp")
    -- Required: without it, addon buttons act on the DOWN phase (ActionButtonUseKeyDown).
    b:SetAttribute("useOnKeyDown", false)
    b:SetScript("PostClick", function(_, button, down) OnClicked(kind, button, down) end)
    b:Disable()
    return b
end

-- `parent` is the detail panel FRAME. Protected frames may only anchor to
-- frames, never to regions such as font strings ("Cannot anchor protected
-- frames to regions", found in-game 2026-11-11). The buttons sit at a fixed
-- offset from the panel's bottom-left, so text changes can never move them.
function Secure.Create(parent, x, y)
    promote = MakeButton("GuildGatekeeperPromoteButton", parent, "Promote", "promote")
    demote = MakeButton("GuildGatekeeperDemoteButton", parent, "Demote", "demote")
    promote:SetPoint("BOTTOMLEFT", parent, "BOTTOMLEFT", x, y)
    demote:SetPoint("LEFT", promote, "RIGHT", 8, 0)

    -- Insecure overlay, anchored to the panel (not to the buttons).
    overlay = CreateFrame("Frame", nil, parent)
    overlay:SetPoint("BOTTOMLEFT", parent, "BOTTOMLEFT", x - 2, y - 2)
    overlay:SetSize(232, 28)
    overlay:SetFrameLevel(promote:GetFrameLevel() + 5)
    overlay:EnableMouse(true)    -- swallows clicks while locked
    local bg = overlay:CreateTexture(nil, "OVERLAY")
    bg:SetAllPoints()
    bg:SetColorTexture(0, 0, 0, 0.6)
    local text = overlay:CreateFontString(nil, "OVERLAY", "GameFontNormalSmall")
    text:SetPoint("CENTER")
    text:SetText("Locked (combat)")
    overlay:SetShown(InCombatLockdown())

    return promote, demote
end
