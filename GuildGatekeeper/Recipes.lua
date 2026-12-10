-- Guild Gatekeeper: who can craft what (B3·11).
--
-- Only a crafter's own client can read their recipes, and only while their
-- profession window is open. So when a player who shares (Settings > "Share
-- my character's ...") opens one of their professions, GG notes the
-- recipe IDs they have learned and sends them to guildmates who run GG.
-- Receivers look up names and icons in their own game data, so nothing
-- localized travels.
--
-- Messages (Comms.lua carries them):
--   RD1;skill:hash,skill:hash  (or RD1;-)   my recipe lists and their hashes
--   RQ1;skill                               "send me that list" (whisper)
--   RL1;skill;hash;part;parts;data          one piece of a list
-- `skill` is the profession's skill line ID (171 = Alchemy). `data` is the
-- sorted recipe IDs as base-36 differences ("2pk,1,3,..."): about 80
-- recipes per message, where plain IDs fit 30. Pieces join with "," and
-- decode once all have arrived; the hash checks the result.
--
-- Only digests are broadcast: at login, to newcomers, and 20 s after my
-- lists last changed. A guildmate asks (RQ1) only for lists it doesn't have
-- yet, and accepts pieces only for a list it asked for (the skill and hash
-- of the sender's last digest). A list is replaced whole; a profession
-- missing from a digest is dropped.
local _, ns = ...

local Recipes = {}
ns.Recipes = Recipes

Recipes.PIECE = 200        -- bytes of encoded IDs per RL1 message
Recipes.MAX_IDS = 3000     -- sanity limit per list
Recipes.MAX_PARTS = 40
Recipes.MAX_SKILLS = 8     -- lists per member (2 professions + cooking etc., with room)
Recipes.PENDING_TTL = 30   -- seconds a half-received list waits for its other pieces

-- English fallbacks for the base professions' skill lines (the game's own
-- name is used when it has one).
local SKILL_NAMES = {
    [171] = "Alchemy", [164] = "Blacksmithing", [333] = "Enchanting", [202] = "Engineering",
    [182] = "Herbalism", [165] = "Leatherworking", [197] = "Tailoring", [755] = "Jewelcrafting",
    [773] = "Inscription", [185] = "Cooking", [129] = "First Aid", [186] = "Mining",
    [393] = "Skinning", [356] = "Fishing",
}

-------------------------------------------------------------------------------
-- Encoding
-------------------------------------------------------------------------------
local DIGITS = "0123456789abcdefghijklmnopqrstuvwxyz"

local function ToBase36(n)
    if n == 0 then return "0" end
    local s = ""
    while n > 0 do
        local d = n % 36
        s = DIGITS:sub(d + 1, d + 1) .. s
        n = (n - d) / 36
    end
    return s
end

-- Sorted, unique, positive IDs -> pieces of "delta,delta,..." (each at most
-- PIECE bytes).
function Recipes.Encode(ids)
    local pieces, cur, len, prev = {}, {}, 0, 0
    for _, id in ipairs(ids) do
        local token = ToBase36(id - prev)
        prev = id
        if #cur > 0 and len + 1 + #token > Recipes.PIECE then
            pieces[#pieces + 1] = table.concat(cur, ",")
            cur, len = {}, 0
        end
        cur[#cur + 1] = token
        len = len + (#cur > 1 and 1 or 0) + #token
    end
    if #cur > 0 then pieces[#pieces + 1] = table.concat(cur, ",") end
    return pieces
end

-- "delta,delta,..." -> sorted IDs, or nil if malformed.
function Recipes.Decode(text)
    if type(text) ~= "string" or text == "" then return nil end
    local ids, prev = {}, 0
    for token in (text .. ","):gmatch("([^,]*),") do
        if not token:match("^[0-9a-z]+$") or #token > 6 then return nil end
        local delta = tonumber(token, 36)
        if not delta or delta < 1 then return nil end   -- strictly increasing
        prev = prev + delta
        if prev >= 100000000 then return nil end
        ids[#ids + 1] = prev
        if #ids > Recipes.MAX_IDS then return nil end
    end
    return ids
end

function Recipes.Hash(ids)
    local h = #ids
    for _, id in ipairs(ids) do h = (h * 31 + id) % 2147483647 end
    return ("%x"):format(h)
end

-------------------------------------------------------------------------------
-- Names
-------------------------------------------------------------------------------
function Recipes.ProfessionName(skill, fallback)
    local T = C_TradeSkillUI
    if T and T.GetTradeSkillDisplayName then
        local ok, name = pcall(T.GetTradeSkillDisplayName, skill)
        name = ok and ns.Safe(name)
        if type(name) == "string" and name ~= "" then return name end
    end
    return SKILL_NAMES[skill] or fallback or ("Profession " .. tostring(skill))
end

-- A recipe's name (its spell's), cached; nil if the game doesn't know it.
local nameCache = {}
function Recipes.Name(id)
    local cached = nameCache[id]
    if cached then return cached end
    local name
    if C_Spell and C_Spell.GetSpellName then
        local ok, n = pcall(C_Spell.GetSpellName, id)
        if ok then name = n end
    elseif GetSpellInfo then
        local ok, n = pcall(GetSpellInfo, id)
        if ok then name = n end
    end
    name = ns.Safe(name)
    if type(name) == "string" and name ~= "" then
        nameCache[id] = name
        return name
    end
    return nil
end

-------------------------------------------------------------------------------
-- My own lists (per character: ns.cdb.recipes[skill] = { name, ids, hash, ts })
-------------------------------------------------------------------------------
local function MyProfessionNames()
    local names = {}
    if not (GetProfessions and GetProfessionInfo) then return names end
    local ok, a, b, c, d, e = pcall(GetProfessions)
    if not ok then return names end
    for _, index in pairs({ a, b, c, d, e }) do
        local okI, name = pcall(GetProfessionInfo, index)
        name = okI and ns.Safe(name)
        if type(name) == "string" and name ~= "" then names[name] = true end
    end
    return names
end

-- My lists for professions I still have: { { skill, list }, ... } by skill.
function Recipes.Mine()
    local own = ns.cdb and ns.cdb.recipes
    local out = {}
    if not own then return out end
    local mine = MyProfessionNames()
    local known = next(mine) ~= nil
    for skill, list in pairs(own) do
        if not known or mine[list.name] then out[#out + 1] = { skill = skill, list = list } end
    end
    table.sort(out, function(x, y) return x.skill < y.skill end)
    return out
end

-- Stores a freshly read list. Returns true (and calls onChange) when it changed.
function Recipes.SetOwn(skill, name, ids)
    if not ns.cdb then return false end
    ns.cdb.recipes = ns.cdb.recipes or {}
    if #Recipes.Encode(ids) > Recipes.MAX_PARTS then return false end   -- too long to send
    local hash = Recipes.Hash(ids)
    local old = ns.cdb.recipes[skill]
    if old and old.hash == hash and old.name == name then return false end
    ns.cdb.recipes[skill] = { name = name, ids = ids, hash = hash, ts = GetServerTime() }
    if Recipes.onChange then Recipes.onChange(skill) end
    return true
end

-- Reads the open profession window. Not for linked, guild or NPC windows:
-- those show someone else's recipes.
local retries = 0
local ScanSoon
function Recipes.Scan()
    local T = C_TradeSkillUI
    if not (T and T.GetAllRecipeIDs and T.GetRecipeInfo and T.GetBaseProfessionInfo) then return end
    for _, check in ipairs({ "IsTradeSkillLinked", "IsTradeSkillGuild", "IsNPCCrafting" }) do
        if T[check] then
            local ok, yes = pcall(T[check])
            if ok and yes then return end
        end
    end
    local ok, base = pcall(T.GetBaseProfessionInfo)
    if not ok or type(base) ~= "table" then return end
    local skill, name = tonumber(ns.Safe(base.professionID)), ns.Safe(base.professionName)
    if not skill or skill <= 0 or type(name) ~= "string" or name == "" then return end
    local mine = MyProfessionNames()
    if next(mine) and not mine[name] then return end
    local okAll, all = pcall(T.GetAllRecipeIDs)
    if not okAll or type(all) ~= "table" or #all == 0 then return end
    -- Right after switching professions the window can still hold the
    -- previous one's recipes: check, and look again shortly.
    if T.GetProfessionInfoByRecipeID then
        local okP, p = pcall(T.GetProfessionInfoByRecipeID, all[1])
        if okP and type(p) == "table" then
            local a, b = ns.Safe(p.professionName), ns.Safe(p.parentProfessionName)
            local named = (type(a) == "string" and a ~= "") or (type(b) == "string" and b ~= "")
            if named and a ~= name and b ~= name then
                retries = retries + 1
                if retries <= 4 then ScanSoon(0.8) end
                return
            end
        end
    end
    retries = 0
    local learned, seen = {}, {}
    for _, id in ipairs(all) do
        local okR, info = pcall(T.GetRecipeInfo, id)
        id = tonumber(id)
        if okR and type(info) == "table" and info.learned and id and id > 0 and not seen[id] then
            seen[id] = true
            learned[#learned + 1] = id
        end
    end
    if #learned == 0 or #learned > Recipes.MAX_IDS then return end
    table.sort(learned)
    return Recipes.SetOwn(skill, name, learned)
end

local scanPending = false
function ScanSoon(delay)
    if scanPending then return end
    scanPending = true
    C_Timer.After(delay or 1.5, function()
        scanPending = false
        if InCombatLockdown() then return end
        pcall(Recipes.Scan)
    end)
end

ns.On("TRADE_SKILL_SHOW", function()
    retries = 0
    ScanSoon()
end)
ns.On("TRADE_SKILL_LIST_UPDATE", function() ScanSoon() end)

-------------------------------------------------------------------------------
-- Messages
-------------------------------------------------------------------------------
function Recipes.DigestMessage()
    local parts = {}
    for _, m in ipairs(Recipes.Mine()) do parts[#parts + 1] = m.skill .. ":" .. m.list.hash end
    local msg = "RD1;" .. (#parts > 0 and table.concat(parts, ",") or "-")
    return #msg <= 255 and msg or nil
end

function Recipes.Messages(skill)
    local own = ns.cdb and ns.cdb.recipes and ns.cdb.recipes[skill]
    if not own then return {} end
    local pieces = Recipes.Encode(own.ids)
    if #pieces > Recipes.MAX_PARTS then return {} end
    local out = {}
    for i, piece in ipairs(pieces) do
        out[i] = ("RL1;%d;%s;%d;%d;%s"):format(skill, own.hash, i, #pieces, piece)
    end
    return out
end

-------------------------------------------------------------------------------
-- Guildmates' lists: GuildData().members[guid].recipes[skill] = { ids, hash, ts }
-------------------------------------------------------------------------------
local function MemberTable(guid, create)
    local g = ns.GuildData and ns.GuildData()
    if not (g and guid) then return nil end
    local m = g.members[guid]
    if not m and create then
        m = {}
        g.members[guid] = m
    end
    return m
end

-- guid:skill -> hash, from the sender's last digest: the only lists we accept.
local expected = {}

-- A digest from `guid`. Drops their lists for professions it no longer
-- names. Returns the skills to ask for (missing or different), and whether
-- anything was dropped.
function Recipes.ApplyDigest(guid, text)
    if type(text) ~= "string" or #text > 250 then return {}, false end
    local listed, n = {}, 0
    if text ~= "-" then
        for pair in text:gmatch("[^,]+") do
            local skill, hash = pair:match("^(%d+):(%x+)$")
            skill = tonumber(skill)
            if not (skill and #hash <= 8) then return {}, false end
            n = n + 1
            if n > Recipes.MAX_SKILLS then return {}, false end
            listed[skill] = hash
        end
    end
    -- The lists we'll accept pieces for: exactly those this digest names.
    for key in pairs(expected) do
        if key:sub(1, #guid + 1) == guid .. ":" then expected[key] = nil end
    end
    local m = MemberTable(guid, false)
    local have = m and m.recipes or {}
    local dropped = false
    for skill in pairs(have) do
        if not listed[skill] then
            have[skill] = nil
            dropped = true
        end
    end
    local want = {}
    for skill, hash in pairs(listed) do
        if not (have[skill] and have[skill].hash == hash) then
            want[#want + 1] = skill
            expected[guid .. ":" .. skill] = hash
        end
    end
    table.sort(want)
    return want, dropped
end

-- Incoming pieces, per sender, skill and hash, until all have arrived.
-- Each waits PENDING_TTL seconds; at most 2 per sender and 60 in all (the
-- oldest goes first).
local incoming = {}

local function Prune(guid)
    local now = GetTime()
    local total, mine = 0, 0
    local oldest, oldestMine
    for key, p in pairs(incoming) do
        if now - p.t > Recipes.PENDING_TTL then
            incoming[key] = nil
        else
            total = total + 1
            if not oldest or p.t < incoming[oldest].t then oldest = key end
            if p.guid == guid then
                mine = mine + 1
                if not oldestMine or p.t < incoming[oldestMine].t then oldestMine = key end
            end
        end
    end
    if mine >= 2 then incoming[oldestMine] = nil
    elseif total >= 60 then incoming[oldest] = nil end
end

-- RL1 from `entry`. Returns true when a whole list was stored.
function Recipes.Receive(raw, entry)
    if type(raw) ~= "string" or #raw > 255 or not entry.guid then return false end
    local skill, hash, part, count, piece = raw:match("^RL1;(%d+);(%x+);(%d+);(%d+);([0-9a-z,]+)$")
    skill, part, count = tonumber(skill), tonumber(part), tonumber(count)
    if not (skill and part and count and #hash <= 8) then return false end
    if count < 1 or count > Recipes.MAX_PARTS or part < 1 or part > count then return false end
    if expected[entry.guid .. ":" .. skill] ~= hash then return false end   -- not a list we asked for
    local key = entry.guid .. ":" .. skill .. ":" .. hash
    local pending = incoming[key]
    if pending and GetTime() - pending.t > Recipes.PENDING_TTL then
        incoming[key] = nil   -- too old: its other pieces are lost; start again
        pending = nil
    end
    if not pending then
        Prune(entry.guid)
        pending = { count = count, pieces = {}, t = GetTime(), guid = entry.guid }
        incoming[key] = pending
    end
    if pending.count ~= count then return false end
    pending.pieces[part] = piece
    for i = 1, count do
        if not pending.pieces[i] then return false end
    end
    incoming[key] = nil
    local ids = Recipes.Decode(table.concat(pending.pieces, ","))
    if not ids or Recipes.Hash(ids) ~= hash then return false end
    expected[entry.guid .. ":" .. skill] = nil
    local m = MemberTable(entry.guid, true)
    if not m then return false end
    m.name = entry.name
    m.recipes = m.recipes or {}
    m.recipes[skill] = { ids = ids, hash = hash, ts = GetServerTime() }
    return true
end

-------------------------------------------------------------------------------
-- Lookups for the Professions page
-------------------------------------------------------------------------------
-- A member's lists: { [skill] = { ids, name, ts } } (yours from this
-- character's own record), or nil.
function Recipes.ForMember(e)
    if not e then return nil end
    local out
    if e.isSelf then
        for _, mine in ipairs(Recipes.Mine()) do
            out = out or {}
            out[mine.skill] = { ids = mine.list.ids, name = mine.list.name, ts = mine.list.ts }
        end
        return out
    end
    local m = MemberTable(e.guid, false)
    if not (m and m.recipes) then return nil end
    for skill, list in pairs(m.recipes) do
        out = out or {}
        out[skill] = { ids = list.ids, name = Recipes.ProfessionName(skill), ts = list.ts }
    end
    return out
end

-- The member's recipe IDs for a profession (by its shown name), or nil.
function Recipes.For(e, professionName)
    local lists = Recipes.ForMember(e)
    if not lists then return nil end
    for _, list in pairs(lists) do
        if list.name == professionName then return list.ids, list.ts end
    end
    return nil
end

-- Recipe names (sorted) from `ids` that contain `text` (any case); all of
-- them when `text` is empty. Unknown names are skipped.
function Recipes.Matching(ids, text)
    local out = {}
    text = (text or ""):lower()
    for _, id in ipairs(ids or {}) do
        local name = Recipes.Name(id)
        if name and (text == "" or name:lower():find(text, 1, true)) then out[#out + 1] = name end
    end
    table.sort(out)
    return out
end
