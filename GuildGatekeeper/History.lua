-- Guild Gatekeeper: the guild's history page (B3·15).
--
-- The Guild Master writes when the guild was founded, who founded it, and
-- its story; every GG user sees it on the History page. Only the GM's copy
-- counts: newest wins, and only messages from the GM are accepted.
--
-- Sync (Comms.lua): GH1;id;part;parts;piece. The pieces join into
-- "ts~founded~founders~story", with line breaks in the story sent as "^".
-- On a change the GM sends it to the guild; a newcomer hears the GM's
-- timestamp (GHD;ts) and asks (GHQ) only when behind.
--
-- Charter: when this account views a guild charter, its guild name and
-- signers are kept (ns.db.charter), so the GM of that guild can add them
-- as founders later.
local _, ns = ...

local History = {}
ns.History = History

History.FOUNDED_MAX = 40
History.FOUNDERS_MAX = 300
History.STORY_MAX = 2000
History.PIECE = 200
History.MAX_PARTS = 14
local TTL = 30

local function Store()
    return ns.GuildData and ns.GuildData()
end

-- One line: no "~" or "^" (the wire format), no "|" (escape codes), no control codes.
local function Line(text, max)
    text = tostring(text or ""):gsub("[\r\n\t]+", " "):gsub("[~^|%c]", "")
    text = text:gsub("^%s+", ""):gsub("%s+$", "")
    return ns.Recruit.Cut(text, max)
end
History.Line = Line

-- Several lines: like Line, but line breaks stay (at most two in a row).
local function Story(text)
    text = tostring(text or ""):gsub("\r\n?", "\n"):gsub("\t", " "):gsub("[~^|]", "")
    text = text:gsub("%c", function(c) return c == "\n" and c or "" end):gsub("\n\n\n+", "\n\n")
    text = text:gsub("^%s+", ""):gsub("%s+$", "")
    return ns.Recruit.Cut(text, History.STORY_MAX)
end
History.Story = Story

-- { founded, founders, story, ts, by } or nil.
function History.Get()
    local g = Store()
    return g and g.history or nil
end

function History.CanEdit()
    return IsInGuild() and IsGuildLeader() and true or false
end

function History.Set(founded, founders, story)
    local g = Store()
    if not (g and History.CanEdit()) then return false end
    local old = g.history
    g.history = {
        founded = Line(founded, History.FOUNDED_MAX),
        founders = Line(founders, History.FOUNDERS_MAX),
        story = Story(story),
        ts = math.max(GetServerTime(), (old and old.ts or 0) + 1),
        by = ns.Safe(UnitName("player")) or "?",
    }
    if History.onChange then History.onChange() end
    return true
end

function History.Encode(h)
    return ("%d~%s~%s~%s"):format(h.ts or 0, h.founded or "", h.founders or "", (h.story or ""):gsub("\n", "^"))
end

function History.Decode(text)
    if type(text) ~= "string" or #text > History.PIECE * History.MAX_PARTS then return nil end
    local ts, founded, founders, story = text:match("^(%d+)~([^~]*)~([^~]*)~([^~]*)$")
    ts = tonumber(ts)
    if not ts or ts > GetServerTime() + 86400 then return nil end
    return {
        ts = ts,
        founded = Line(founded, History.FOUNDED_MAX),
        founders = Line(founders, History.FOUNDERS_MAX),
        story = Story(story:gsub("%^", "\n")),
    }
end

-- The GH1 messages for the guild's history (each at most 255 bytes).
function History.Messages()
    local h = History.Get()
    if not h then return {} end
    local text = History.Encode(h)
    local pieces = {}
    repeat
        local piece = ns.Recruit.Cut(text, History.PIECE)
        if piece == "" then piece = text:sub(1, 1) end
        pieces[#pieces + 1] = piece
        text = text:sub(#piece + 1)
    until text == ""
    if #pieces > History.MAX_PARTS then return {} end
    local id = h.ts % 100000
    local out = {}
    for i, piece in ipairs(pieces) do out[i] = ("GH1;%d;%d;%d;%s"):format(id, i, #pieces, piece) end
    return out
end

local incoming = {}

-- Joins GH1 pieces; returns the decoded history once a set is complete.
local function Assemble(raw, entry)
    if type(raw) ~= "string" or #raw > 255 then return nil end
    local id, part, count, piece = raw:match("^GH1;(%d+);(%d+);(%d+);(.*)$")
    id, part, count = tonumber(id), tonumber(part), tonumber(count)
    if not (id and part and count and count >= 1 and count <= History.MAX_PARTS and part >= 1 and part <= count) then
        return nil
    end
    if piece == "" or piece:find("[|%c]") then return nil end
    local now = GetTime()
    for key, p in pairs(incoming) do
        if now - p.t > TTL then incoming[key] = nil end
    end
    local key = (entry.guid or entry.name) .. ":" .. id
    local pending = incoming[key]
    if pending and pending.count ~= count then pending = nil end
    if not pending then
        -- A few sets at once at most (the GM, or officers answering a restore); the oldest goes.
        local open, oldestKey, oldestT = 0, nil, math.huge
        for k, p in pairs(incoming) do
            open = open + 1
            if p.t < oldestT then oldestKey, oldestT = k, p.t end
        end
        if open >= 6 then incoming[oldestKey] = nil end
        pending = { count = count, pieces = {} }
        incoming[key] = pending
    end
    pending.t = now   -- each piece keeps the set alive (sends can pause in combat)
    pending.pieces[part] = piece
    for i = 1, count do
        if not pending.pieces[i] then return nil end
    end
    incoming[key] = nil
    return History.Decode(table.concat(pending.pieces))
end

-- A GH1 piece from the GM (Comms checks the sender). Keeps the history once
-- complete and newer than ours; returns true then.
function History.Receive(raw, entry, from)
    local h = Assemble(raw, entry)
    local g = Store()
    if not (h and g) then return false end
    if g.history and (g.history.ts or 0) >= h.ts then return false end
    h.by = tostring(from or "?"):gsub("%-.*$", "")
    g.history = h
    return true
end

-- Restoring the GM's copy (a new computer, lost settings, a new GM): the GM
-- asks the officers (Comms: GHQ to the guild) and their copies arrive here.
-- The newest one only fills the GM's editor, never the stored copy: the GM
-- reviews it and saves, so no one else's text goes out as the GM's.
History.RESTORE_WAIT = 60
local restoreUntil = 0
function History.StartRestore()
    restoreUntil = GetTime() + History.RESTORE_WAIT
    History.restored = nil
end
function History.Restoring() return GetTime() < restoreUntil end

function History.ReceiveRestore(raw, entry, from)
    if not History.Restoring() then return false end
    local h = Assemble(raw, entry)
    if not h or (History.restored and History.restored.ts >= h.ts) then return false end
    h.by = tostring(from or "?"):gsub("%-.*$", "")
    History.restored = h
    if History.onRestored then History.onRestored(h) end
    return true
end

-- Whether the GM's own copy is missing (the editor offers a restore).
function History.Missing()
    local h = History.Get()
    return not h or ((h.founded or "") == "" and (h.founders or "") == "" and (h.story or "") == "")
end

-------------------------------------------------------------------------------
-- Facts GG knows
-------------------------------------------------------------------------------
-- { members, firstJoin (ts of the oldest join in the audit log), firstSeen }
function History.Facts()
    local g = Store()
    local facts = { members = ns.Roster and #ns.Roster.members or 0 }
    if not g then return facts end
    local oldest, firstJoin = g.firstSeen, nil
    for _, e in ipairs(g.audit or {}) do
        if e.ts then
            if not oldest or e.ts < oldest then oldest = e.ts end
            if e.kind == "join" and (not firstJoin or e.ts < firstJoin) then firstJoin = e.ts end
        end
    end
    facts.firstJoin, facts.firstSeen = firstJoin, oldest
    return facts
end

local function NoteFirstSeen()
    local g = Store()
    if g and not g.firstSeen then g.firstSeen = GetServerTime() end
end
ns.On("PLAYER_GUILD_UPDATE", NoteFirstSeen)
ns.On("PLAYER_ENTERING_WORLD", function() C_Timer.After(10, NoteFirstSeen) end)

-------------------------------------------------------------------------------
-- Guild charter
-------------------------------------------------------------------------------
function History.CaptureCharter()
    if not (GetPetitionInfo and GetNumPetitionNames and GetPetitionNameInfo) then return end
    local ok, kind, title, _, _, originator = pcall(GetPetitionInfo)
    kind, title, originator = ns.Safe(kind), ns.Safe(title), ns.Safe(originator)
    if not (ok and kind == "guild" and type(title) == "string" and title ~= "") then return end
    local names, seen = {}, {}
    local function Add(name)
        name = type(name) == "string" and Line((name:gsub("%-.*$", "")), 48) or ""
        if name ~= "" and not seen[name] then
            seen[name] = true
            names[#names + 1] = name
        end
    end
    Add(originator)
    local okN, n = pcall(GetNumPetitionNames)
    for i = 1, (okN and tonumber(ns.Safe(n)) or 0) do
        local okI, name = pcall(GetPetitionNameInfo, i)
        if okI then Add(ns.Safe(name)) end
    end
    ns.db.charter = { guild = Line(title, 48), names = names, ts = GetServerTime() }
end
ns.On("PETITION_SHOW", function() History.CaptureCharter() end)

-- Signers of a charter this account saw for the current guild, or nil.
function History.CharterNames()
    local c = ns.db and ns.db.charter
    local g = Store()
    if not (c and g and g.name and c.guild == g.name and c.names and #c.names > 0) then return nil end
    return c.names
end
