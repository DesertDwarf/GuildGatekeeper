-- Offline test for Group.lua (party/raid invites), with a simulated group.
--   cd tools && node run-lua.js test-group.lua
local now = 1000
local group = { members = {}, raid = false, leader = true }   -- names in the group (besides you)
local invited, converted = {}, 0
local handlers = {}

_G.GetTime = function() return now end
_G.wipe = function(t) for k in pairs(t) do t[k] = nil end return t end
_G.C_Timer = { NewTicker = function() end }
_G.C_PartyInfo = {
    InviteUnit = function(name) invited[#invited + 1] = name end,
    ConvertToRaid = function() converted = converted + 1; group.raid = true end,
}
_G.IsInGroup = function() return next(group.members) ~= nil end
_G.IsInRaid = function() return group.raid end
_G.UnitIsGroupLeader = function() return group.leader end
_G.UnitIsGroupAssistant = function() return false end
_G.GetNumGroupMembers = function()
    local n = 0
    for _ in pairs(group.members) do n = n + 1 end
    return n > 0 and n + 1 or 0
end
_G.UnitInParty = function(name) return group.members[name] == true end
_G.UnitInRaid = function(name) return group.raid and group.members[name] and 1 or nil end

local printed = {}
local ns = {
    Safe = function(v) return v end,
    Print = function(msg) printed[#printed + 1] = msg end,
    On = function(event, fn) handlers[event] = fn end,
}
assert(loadfile("../GuildGatekeeper/Group.lua"))("GuildGatekeeper", ns)
local G = ns.Group
local pass = 0
local function check(label, cond)
    if not cond then error("FAIL " .. label, 2) end
    pass = pass + 1
end
local function accept(name)
    group.members[name] = true
    handlers.GROUP_ROSTER_UPDATE()
end

local roster = {}
for i = 1, 12 do roster[i] = { name = "P" .. i, online = true } end
roster[13] = { name = "Off", online = false }
roster[14] = { name = "Me", online = true, isSelf = true }

check("count skips offline and self", G.CountInvitable(roster) == 12)
check("queued 12", G.InviteMany(roster) == 12)
check("solo: 4 invites first", #invited == 4 and invited[1] == "P1" and invited[4] == "P4")
check("said the rest will follow", printed[1]:find("4 now", 1, true) ~= nil)

accept("P1")   -- first acceptance: more coming than a party holds -> raid
check("converted to raid", converted == 1 and group.raid)
handlers.GROUP_ROSTER_UPDATE()   -- the raid arrives
check("rest invited", #invited == 12 and invited[12] == "P12")

-- In a full raid, only the free spots are invited.
group.members, group.raid, invited, converted = {}, true, {}, 0
for i = 1, 37 do group.members["R" .. i] = true end   -- you + 37 = 38
local more = {}
for i = 1, 5 do more[i] = { name = "N" .. i, online = true } end
G.InviteMany(more)
check("raid room: 2 of 5", #invited == 2)

-- Already in the group: skipped.
group.members, group.raid, invited = { P1 = true }, false, {}
check("grouped member not invitable", not G.Invitable(roster[1]))
check("single invite", G.Invite(roster[2]) and invited[1] == "P2")

-- Not the leader: nothing sent.
group.leader, invited = false, {}
check("not leader", not G.CanInvite() and not G.Invite(roster[3]) and #invited == 0)

-- Stopping a batch: queued invites are dropped.
group.members, group.raid, group.leader, invited = {}, false, true, {}
G.InviteMany(roster)
check("batch waiting", #invited == 4 and G.Queued() == 8)
G.Cancel()
check("stopped", G.Queued() == 0)
accept("P1")
check("nothing more sent after stop", #invited == 4)

print(("all %d checks passed"):format(pass))
