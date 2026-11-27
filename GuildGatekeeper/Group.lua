-- Guild Gatekeeper: inviting guildmates to a party or raid.
-- Group invites, unlike guild invites, are allowed for addons. Several at
-- once: up to 4 right away; once someone accepts, the group is converted to
-- a raid and the rest are invited (up to 40).
local _, ns = ...

local Group = {}
ns.Group = Group

local PARTY_SIZE, RAID_SIZE = 5, 40
local GIVE_UP = 120   -- seconds without progress before dropping the rest

local queue, sent = {}, {}
local lastProgress = 0

local function InviteFn() return (C_PartyInfo and C_PartyInfo.InviteUnit) or InviteUnit end
local function ConvertFn() return (C_PartyInfo and C_PartyInfo.ConvertToRaid) or ConvertToRaid end

local function Members() return GetNumGroupMembers and GetNumGroupMembers() or 0 end

-- Whether the player may invite right now (solo, leader, or raid assistant).
function Group.CanInvite()
    if not InviteFn() then return false end
    if not IsInGroup() then return true end
    if UnitIsGroupLeader("player") then return true end
    return IsInRaid() and UnitIsGroupAssistant and UnitIsGroupAssistant("player") or false
end

-- Whether `name` is already in the player's party or raid.
function Group.InGroup(name)
    if type(name) ~= "string" then return false end
    local okP, p = pcall(UnitInParty, name)
    local okR, r = pcall(UnitInRaid, name)
    return (okP and ns.Safe(p) and true) or (okR and ns.Safe(r) ~= nil) or false
end

-- Whether a roster entry can be invited (online, not you, not grouped yet).
function Group.Invitable(e)
    return e ~= nil and e.online and not e.isSelf and not Group.InGroup(e.name)
end

local function Send(name)
    local ok = pcall(InviteFn(), name)
    if ok then sent[#sent + 1] = name end
    return ok
end

-- Invites sent that haven't been accepted yet.
local function Pending()
    local n = 0
    for _, name in ipairs(sent) do
        if not Group.InGroup(name) then n = n + 1 end
    end
    return n
end

local function Stop(reason)
    if #queue > 0 and reason then
        ns.Print(("%d invite%s not sent: %s"):format(#queue, #queue == 1 and "" or "s", reason))
    end
    wipe(queue)
    wipe(sent)
end

-- Sends as many queued invites as the group has room for.
local function Pump()
    if #queue == 0 then return end
    if not Group.CanInvite() then
        Stop("you're no longer the group leader or an assistant.")
        return
    end
    local limit
    if IsInRaid() then
        limit = RAID_SIZE
    elseif IsInGroup() and UnitIsGroupLeader("player") and (#queue + Members() + Pending()) > PARTY_SIZE then
        -- Someone accepted and more are coming than a party holds.
        local convert = ConvertFn()
        if convert then pcall(convert) end
        return   -- the raid arrives with GROUP_ROSTER_UPDATE
    else
        limit = PARTY_SIZE
    end
    local room = limit - math.max(Members(), 1) - Pending()
    while room > 0 and #queue > 0 do
        local name = table.remove(queue, 1)
        if not Group.InGroup(name) and Send(name) then room = room - 1 end
        lastProgress = GetTime()
    end
end

function Group.Invite(e)
    if not Group.Invitable(e) or not Group.CanInvite() then return false end
    return Send(e.name)
end

-- Invites every invitable entry in `entries`. Returns how many were queued.
function Group.InviteMany(entries)
    wipe(queue)
    wipe(sent)
    for _, e in ipairs(entries) do
        if Group.Invitable(e) then queue[#queue + 1] = e.name end
    end
    local total = #queue
    if total == 0 then return 0 end
    lastProgress = GetTime()
    Pump()
    if #queue > 0 then
        ns.Print(("inviting %d: %d now, the rest once someone accepts (the group becomes a raid)."):format(
            total, total - #queue))
    else
        ns.Print(("invited %d."):format(total))
    end
    return total
end

-- Invites still waiting for room in the group (not sent yet).
function Group.Queued() return #queue end

-- Drops the invites not sent yet (ones already sent can't be taken back).
function Group.Cancel()
    local n = #queue
    wipe(queue)
    wipe(sent)
    if n > 0 then ns.Print(("stopped: %d invite%s not sent."):format(n, n == 1 and "" or "s")) end
end

-- How many of `entries` an "invite everyone shown" would invite.
function Group.CountInvitable(entries)
    local n = 0
    for _, e in ipairs(entries) do
        if Group.Invitable(e) then n = n + 1 end
    end
    return n
end

ns.On("GROUP_ROSTER_UPDATE", function()
    if #queue == 0 then return end
    lastProgress = GetTime()
    Pump()
end)

-- Give up on invites nobody accepts.
C_Timer.NewTicker(10, function()
    if #queue > 0 and GetTime() - lastProgress > GIVE_UP then
        Stop("nobody accepted in time, so the group couldn't become a raid.")
    end
end)
