-- Guild Gatekeeper: rank editor actions.
-- Add, delete, and move work from addon code (Ric's tests T0/T3, 2026-11-11).
-- Rename and permissions are blocked for addons (T1), so they open Blizzard's
-- rank panel (T19/T20); GG then moves its OWN window beside that panel.
local _, ns = ...

local Ranks = {}
ns.Ranks = Ranks

local FALLBACK_MAX_RANKS = 10      -- MAX_GUILDRANKS lives in the load-on-demand GuildControlUI
local AUTHENTICATOR_FLAG = 18      -- index used by Blizzard_GuildControlUI.lua
local VIEW_OFFICER_NOTE_FLAG = 11  -- confirmed in-game (T2, 2026-12-04)
local EDIT_OFFICER_NOTE_FLAG = 12

Ranks.busy = false                 -- true between an action and GUILD_RANKS_UPDATE

local listeners = {}
function Ranks.OnChange(fn) table.insert(listeners, fn) end
local function Notify()
    for i = 1, #listeners do listeners[i]() end
end

function Ranks.MaxRanks()
    return MAX_GUILDRANKS or FALLBACK_MAX_RANKS
end

function Ranks.CanEdit()
    return IsInGuild() and IsGuildLeader() and not InCombatLockdown()
end

local function RequiresAuthenticator(rank)
    if rank < 1 or not C_GuildInfo.GuildControlGetRankFlags then return false end
    local ok, flags = pcall(C_GuildInfo.GuildControlGetRankFlags, rank)
    return ok and type(flags) == "table" and flags[AUTHENTICATOR_FLAG] == true
end

-- What a rank may do with officer notes: "edit", "view", "none", or nil
-- when the game doesn't say (read-only: changing it is blocked for addons,
-- so it stays in Blizzard's rank panel). The Guild Master can always edit.
function Ranks.OfficerNoteAccess(rank)
    if rank == 1 then return "edit" end
    if not (C_GuildInfo and C_GuildInfo.GuildControlGetRankFlags) then return nil end
    local ok, flags = pcall(C_GuildInfo.GuildControlGetRankFlags, rank)
    if not ok or type(flags) ~= "table" or next(flags) == nil then return nil end
    if flags[EDIT_OFFICER_NOTE_FLAG] == true then return "edit" end
    if flags[VIEW_OFFICER_NOTE_FLAG] == true then return "view" end
    return "none"
end

-- Returns { {index, name, members, canUp, canDown, canDelete, deleteReason}, ... }
function Ranks.List()
    local out = {}
    if not IsInGuild() then return out end
    local num = GuildControlGetNumRanks() or 0
    for i = 1, num do
        local name = GuildControlGetRankName(i) or ("Rank " .. i)
        local members = GetNumMembersInRank and GetNumMembersInRank(i) or 0
        -- Like Blizzard_GuildControlUI: never query rank 1 (GM), and with only
        -- two ranks nothing can move or be deleted. GuildControlGetAllowedShifts(1)
        -- raises "invalid rank order" (found in-game 2026-11-11).
        local canUp, canDown = false, false
        if i > 1 and num > 2 then
            canUp, canDown = GuildControlGetAllowedShifts(i)
        end
        local r = { index = i, name = name, members = members, canUp = canUp, canDown = canDown }
        if i == 1 then
            r.canDelete, r.deleteReason = false, "The Guild Master rank can't be deleted"
        elseif num <= 2 then
            r.canDelete, r.deleteReason = false, "A guild needs at least two ranks"
        elseif members > 0 then
            r.canDelete, r.deleteReason = false, "Only empty ranks can be deleted"
        elseif i == num and RequiresAuthenticator(i - 1) then
            r.canDelete, r.deleteReason = false, "Blocked by the authenticator rule"
        else
            r.canDelete = true
        end
        out[i] = r
    end
    return out
end

-- Returns true if the action was sent (so callers can record it).
local function Act(fn, ...)
    if not Ranks.CanEdit() or Ranks.busy then return false end
    Ranks.busy = true
    fn(...)
    Notify()
    -- Safety net in case GUILD_RANKS_UPDATE never arrives.
    C_Timer.After(3, function()
        if Ranks.busy then Ranks.busy = false; Notify() end
    end)
    return true
end

local function Record(kind, fields)
    if ns.Audit then ns.Audit.Add(kind, fields) end
end

function Ranks.Add()
    if (GuildControlGetNumRanks() or 0) >= Ranks.MaxRanks() then return end
    local name = GUILD_NEW_RANK or "New Rank"
    if Act(GuildControlAddRank, name) then Record("rank-add", { rank = name }) end
end

function Ranks.Delete(index)
    for _, r in ipairs(Ranks.List()) do
        if r.index == index and r.canDelete then
            if Act(GuildControlDelRank, index) then Record("rank-delete", { rank = r.name }) end
            return
        end
    end
end

function Ranks.ShiftUp(index)
    local name = GuildControlGetRankName(index)
    if Act(GuildControlShiftRankUp, index) then Record("rank-move", { rank = name, direction = "up" }) end
end

function Ranks.ShiftDown(index)
    local name = GuildControlGetRankName(index)
    if Act(GuildControlShiftRankDown, index) then Record("rank-move", { rank = name, direction = "down" }) end
end

ns.On("GUILD_RANKS_UPDATE", function()
    Ranks.busy = false
    Notify()
    ns.Roster.RequestScan()
end)

-------------------------------------------------------------------------------
-- Blizzard rank panel (rename / permissions) with GG docked beside it
-------------------------------------------------------------------------------
local hookedPanel = false

-- Moves GG's window so its left edge sits just right of Blizzard's panel.
local function DockBeside(panel)
    local gg = ns.UI.frame
    if not (gg and panel and panel:IsShown()) or InCombatLockdown() then return end
    local right, top = panel:GetRight(), panel:GetTop()
    if not (right and top) then return end
    local ratio = panel:GetEffectiveScale() / gg:GetEffectiveScale()
    ns.UI.EnterCompact()
    gg:ClearAllPoints()
    gg:SetPoint("TOPLEFT", UIParent, "BOTTOMLEFT", right * ratio + 8, top * ratio)
    ns.UI.docked = true
end

function Ranks.OpenBlizzardPanel()
    if InCombatLockdown() then
        ns.Print("Rank settings can't be opened during combat.")
        return
    end
    if not GuildControlUI_Show then
        ns.Print("Open Guild & Communities > Guild Settings > Ranks to rename ranks.")
        return
    end
    GuildControlUI_Show()
    local panel = GuildControlUI
    if not panel then return end
    if not hookedPanel then
        hookedPanel = true
        -- HookScript runs after Blizzard's own handler and doesn't taint it.
        panel:HookScript("OnHide", function()
            if ns.UI.compact then
                ns.UI.ExitCompact()          -- full width + previous position (deferred in combat)
            elseif ns.UI.docked and not InCombatLockdown() then
                ns.UI.RestorePosition()
            end
        end)
    end
    -- Blizzard's panel manager places the panel on the next frame; dock after that.
    C_Timer.After(0, function() DockBeside(panel) end)
end
