-- Guild Gatekeeper: the guild's recruiting message (B2·10).
--
-- One message per guild, kept in sync between GG users so every officer
-- posts the same text. The Guild Master can always change it; officers can
-- when the GM allows it. Posting is a click on Post (Management >
-- Recruiting): Blizzard only lets channel messages go out from a click
-- (T21, 2026-12-08: a click posted, a timer was blocked).
--
-- Sync (Comms.lua): RC1;ts;allow;part;parts;text-piece. The text can be up
-- to 255 bytes, more than one addon message holds with the header, so it
-- travels in up to two pieces of at most 200 bytes, cut on whole letters.
-- The piece is everything after the fifth ";" (the text may contain ";").
local _, ns = ...

local Recruit = {}
ns.Recruit = Recruit

Recruit.MAX = 255        -- bytes: the chat limit
Recruit.PIECE = 200      -- bytes of text per addon message
Recruit.COOLDOWN = 600   -- seconds: warn before posting to the same channel again

local function GuildTable()
    return ns.GuildData and ns.GuildData()
end

-- Text safe to post: one line, no escape codes ("|" starts links and
-- colors, and the server rejects malformed ones), trimmed, at most MAX
-- bytes cut on a whole letter.
function Recruit.Clean(text)
    text = tostring(text or ""):gsub("[\r\n\t]+", " "):gsub("|", ""):gsub("%c", "")
    text = text:gsub("^%s+", ""):gsub("%s+$", "")
    return Recruit.Cut(text, Recruit.MAX)
end

-- The first `max` bytes of `text`, dropping a letter the cut left incomplete.
function Recruit.Cut(text, max)
    if #text <= max then return text end
    text = text:sub(1, max)
    local start = #text
    while start > 0 and text:byte(start) >= 128 and text:byte(start) < 192 do start = start - 1 end
    if start > 0 then
        local lead = text:byte(start)
        local need = lead >= 240 and 4 or lead >= 224 and 3 or lead >= 192 and 2 or 1
        if #text - start + 1 < need then text = text:sub(1, start - 1) end
    end
    return text
end

-- { text, ts, by, allowOfficers } or nil.
function Recruit.Get()
    local g = GuildTable()
    return g and g.recruit or nil
end

-- May this player change the message?
function Recruit.CanEdit()
    if not IsInGuild() then return false end
    if IsGuildLeader() then return true end
    local r = Recruit.Get()
    return (r and r.allowOfficers) == true and ns.Alts.CanLink()
end

local function Store(text, ts, by, allow)
    local g = GuildTable()
    if not g then return end
    g.recruit = { text = text, ts = ts, by = by, allowOfficers = allow == true }
end

local function NextTs()
    local r = Recruit.Get()
    return math.max(GetServerTime(), (r and r.ts or 0) + 1)
end

-- From the editor. Returns true when saved (and broadcast via onChange).
function Recruit.SetText(text, by)
    if not Recruit.CanEdit() then return false end
    text = Recruit.Clean(text)
    local r = Recruit.Get()
    Store(text, NextTs(), by, r and r.allowOfficers)
    if Recruit.onChange then Recruit.onChange() end
    return true
end

-- The GM's "officers can edit" switch.
function Recruit.SetAllowOfficers(on, by)
    if not (IsInGuild() and IsGuildLeader()) then return false end
    local r = Recruit.Get()
    Store(r and r.text or "", NextTs(), r and r.by or by, on)
    if Recruit.onChange then Recruit.onChange() end
    return true
end

-- The addon messages that carry the current message (one or two).
function Recruit.Messages()
    local r = Recruit.Get()
    if not (r and r.ts) then return {} end
    local text = r.text or ""
    local pieces = {}
    repeat
        local piece = Recruit.Cut(text, Recruit.PIECE)
        if piece == "" and text ~= "" then piece = text:sub(1, 1) end   -- never loop on a stray byte
        pieces[#pieces + 1] = piece
        text = text:sub(#piece + 1)
    until text == ""
    local out = {}
    for i, piece in ipairs(pieces) do
        out[i] = ("RC1;%d;%d;%d;%d;%s"):format(r.ts, r.allowOfficers and 1 or 0, i, #pieces, piece)
    end
    return out
end

-- Incoming pieces, per sender and timestamp, until all have arrived.
local incoming = {}

-- RC1 from `entry` (already known to be in the roster). `officer`: the
-- sender is at or above the GM's officer rank. The GM's word sets both the
-- text and the switch; an officer's changes only the text, and only while
-- the switch (as this player last heard it from the GM) is on.
-- Returns true when the stored message changed.
function Recruit.Receive(raw, entry, officer)
    if type(raw) ~= "string" or #raw > 255 then return false end
    local ts, allow, part, count, piece = raw:match("^RC1;(%d+);([01]);(%d);(%d);(.*)$")
    ts, part, count = tonumber(ts), tonumber(part), tonumber(count)
    if not (ts and part and count and count >= 1 and count <= 2 and part >= 1 and part <= count) then return false end
    if piece:find("[|%c]") or #piece > Recruit.PIECE then return false end
    local isGM = entry.rankOrder == 1
    local current = Recruit.Get()
    if not isGM and not (officer and current and current.allowOfficers) then return false end
    if current and (current.ts or 0) >= ts then return false end
    if ts > GetServerTime() + 86400 then return false end   -- a far-future ts would lock the message
    local key = (entry.guid or entry.name) .. ":" .. ts
    local pending = incoming[key]
    if not pending then
        -- Half-received pairs that never completed: don't let them pile up.
        local n = 0
        for _ in pairs(incoming) do n = n + 1 end
        if n >= 20 then incoming = {} end
        pending = { count = count, pieces = {} }
        incoming[key] = pending
    end
    if pending.count ~= count then return false end
    pending.pieces[part] = piece
    for i = 1, count do
        if not pending.pieces[i] then return false end
    end
    incoming[key] = nil
    local text = Recruit.Clean(table.concat(pending.pieces))
    local allowOfficers
    if isGM then allowOfficers = allow == "1" else allowOfficers = current and current.allowOfficers end
    Store(text, ts, entry.name, allowOfficers)
    return true
end

-------------------------------------------------------------------------------
-- Posting
-------------------------------------------------------------------------------
-- A channel's base name ("General - Stormwind City" -> "General"), so the
-- choice survives moving between zones.
function Recruit.BaseName(name)
    if type(name) ~= "string" then return nil end
    return (name:match("^(.-) %- ") or name)
end

-- Joined channels: { { id = 2, name = "Trade - City", base = "Trade" }, ... }.
function Recruit.Channels()
    local out = {}
    if not GetChannelList then return out end
    local list = { GetChannelList() }
    for i = 1, #list, 3 do
        local id, name, disabled = list[i], list[i + 1], list[i + 2]
        if type(id) == "number" and type(name) == "string" and not disabled then
            out[#out + 1] = { id = id, name = name, base = Recruit.BaseName(name) }
        end
    end
    return out
end

-- The joined channel whose base name matches, or nil.
function Recruit.FindChannel(base)
    for _, c in ipairs(Recruit.Channels()) do
        if c.base == base then return c end
    end
    return nil
end

-- Seconds since this account last posted to a channel (by base name), or nil.
function Recruit.SincePosted(base, now)
    local g = GuildTable()
    local t = g and g.recruitPosted and g.recruitPosted[base]
    return t and ((now or GetServerTime()) - t) or nil
end

function Recruit.NotePosted(base, now)
    local g = GuildTable()
    if not g then return end
    g.recruitPosted = g.recruitPosted or {}
    g.recruitPosted[base] = now or GetServerTime()
end

-- Sends the message to a channel. Must run from a click (OnClick).
function Recruit.Post(base)
    local r = Recruit.Get()
    local text = r and r.text
    if not text or text == "" then return false, "There's no recruiting message yet." end
    local c = Recruit.FindChannel(base)
    if not c then return false, ("You're not in the %s channel."):format(base or "?") end
    -- C_ChatInfo.SendChatMessage is the current name; the global is an
    -- older alias that may not exist on every client.
    local send = (C_ChatInfo and C_ChatInfo.SendChatMessage) or SendChatMessage
    if not send then return false, "This client can't post chat messages from addons." end
    send(text, "CHANNEL", nil, c.id)
    Recruit.NotePosted(base)
    return true
end
