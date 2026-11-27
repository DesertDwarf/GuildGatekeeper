-- Guild Gatekeeper: declared mains.
--
-- A player marks one of their own characters as their main. It's a hint for
-- officers, shown next to the player's characters; it never changes the alt
-- links officers make. GG learns which characters belong to the account as
-- each one logs in (account-wide saved variables), so only those can be picked.
--
-- Shared with every GG user in the guild as
--   M1;mainGUID-or-"-";ts
-- Each character speaks only for itself: an M1 only ever sets the sender's
-- own record (guilds[clubId].declared[senderGUID] = { main, ts }), so nobody
-- can make claims about someone else's characters. A character that hasn't
-- logged in since its player picked a main has no record yet.
local _, ns = ...

local Declared = {}
ns.Declared = Declared

local listeners = {}
function Declared.OnChange(fn) table.insert(listeners, fn) end

local function Guild() return ns.GuildData() end

local function SelfEntry()
    for _, e in ipairs(ns.Roster.members or {}) do
        if e.isSelf then return e end
    end
end

-- Remember the logged-in character as one of this account's characters.
function Declared.NoteSelf()
    local g, me = Guild(), SelfEntry()
    if not (g and me) then return end
    g.myChars = g.myChars or {}
    g.myChars[me.guid] = me.name
end

-- This account's characters that are still in the guild, sorted by name.
function Declared.MyCharacters()
    local g, out = Guild(), {}
    if not (g and g.myChars) then return out end
    for guid in pairs(g.myChars) do
        local e = ns.Roster.byGUID[guid]
        if e then out[#out + 1] = { guid = guid, name = e.name } end
    end
    table.sort(out, function(a, b) return a.name < b.name end)
    return out
end

function Declared.MyMain()
    local g = Guild()
    local main = g and g.myMain
    return main and ns.Roster.byGUID[main] and main or nil
end

-- The M1 to send, or nil if the player never declared a main.
function Declared.Message()
    local g = Guild()
    if not (g and g.myMainTs) then return nil end
    return ("M1;%s;%d"):format(Declared.MyMain() or "-", g.myMainTs)
end

-- Record what a character says its main is (nil = none). Returns true if changed.
function Declared.Apply(guid, main, ts)
    local g = Guild()
    if not g then return false end
    g.declared = g.declared or {}
    local d = g.declared[guid]
    if d and ts <= (d.ts or 0) then return false end
    g.declared[guid] = { main = main, ts = ts }
    return true
end

-- The player picks their main (nil = none).
function Declared.SetMyMain(guid)
    local g = Guild()
    if not g then return end
    g.myMain = guid
    g.myMainTs = GetServerTime()
    local me = SelfEntry()
    if me then Declared.Apply(me.guid, guid, g.myMainTs) end
    ns.Roster.Reannotate()
    for i = 1, #listeners do listeners[i]() end
end

-- e.declaredMain: the main this character says it belongs to (not itself);
-- e.declaredAlts: characters that say this one is their main.
function Declared.Annotate(members)
    local g = Guild()
    local declared = g and g.declared or {}
    local altsOf = {}
    for guid, d in pairs(declared) do
        if d.main and d.main ~= guid then
            altsOf[d.main] = altsOf[d.main] or {}
            table.insert(altsOf[d.main], guid)
        end
    end
    for _, e in ipairs(members) do
        local d = declared[e.guid]
        e.declaredMain = d and d.main ~= e.guid and d.main or nil
        e.declaredAlts = altsOf[e.guid]
    end
end

-- Each roster update: remember this character, and record the player's
-- current choice for it (picked on another character since it last ran).
ns.Roster.OnChange(function()
    Declared.NoteSelf()
    local g, me = Guild(), SelfEntry()
    if g and me and g.myMainTs then
        local d = g.declared and g.declared[me.guid]
        if not d or d.ts < g.myMainTs then
            Declared.Apply(me.guid, Declared.MyMain(), g.myMainTs)
            ns.Roster.Reannotate()
        end
    end
end)
