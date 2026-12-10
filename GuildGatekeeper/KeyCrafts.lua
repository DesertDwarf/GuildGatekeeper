-- Guild Gatekeeper: the guild's key crafts (B3·12).
--
-- Officers keep a short list of crafts that matter to the guild (flasks,
-- key gear, enchants), each with a note and the classes it's good for, and
-- the Professions page shows who can make each one (from the recipe lists
-- in Recipes.lua). Members see the list read-only.
--
-- "Good for" is the officer's choice, not a guess from item stats: armor
-- and stat rules differ between Forever and retail, and a wrong guess
-- would mislead.
--
-- Records (GuildData().keyCrafts[recipeID]) are kept like alt links: the
-- newest change wins, and a removal is kept as a record (live = false) so
-- it reaches officers who were offline. Messages (Comms.lua):
--   KC1;recipeID;skill;ts;live;classIDs;by;note   one record (classIDs "1.2.5" or "-")
--   KCD;count;newest                              digest (whisper to newcomers)
--   KCQ                                           "send me every record" (whisper)
-- Accepted only from officers (the GM's officer rank or higher).
local _, ns = ...

local KeyCrafts = {}
ns.KeyCrafts = KeyCrafts

KeyCrafts.NOTE_MAX = 80   -- bytes
KeyCrafts.MAX_RECORDS = 200   -- live and removed; a removal makes room when needed

local function Guild()
    return ns.GuildData and ns.GuildData()
end

local function Records()
    local g = Guild()
    if not g then return nil end
    g.keyCrafts = g.keyCrafts or {}
    return g.keyCrafts
end

function KeyCrafts.CanEdit()
    return IsInGuild() and ns.Alts.CanLink() and true or false
end

-- One line, no separators or escape codes, at most NOTE_MAX bytes.
function KeyCrafts.CleanNote(text)
    text = tostring(text or ""):gsub("[\r\n\t]+", " "):gsub("[;|]", ""):gsub("%c", "")
    text = text:gsub("^%s+", ""):gsub("%s+$", "")
    return ns.Recruit.Cut(text, KeyCrafts.NOTE_MAX)
end

-- "1.2.5" <-> { 1, 2, 5 } (class IDs, 1-30, sorted, unique).
function KeyCrafts.ParseClasses(text)
    local out, seen = {}, {}
    if text == nil or text == "" or text == "-" then return out end
    for id in text:gmatch("[^%.]+") do
        local n = tonumber(id)
        if not (n and n >= 1 and n <= 30 and n == math.floor(n)) then return nil end
        if not seen[n] then
            seen[n] = true
            out[#out + 1] = n
        end
    end
    table.sort(out)
    return out
end

function KeyCrafts.FormatClasses(list)
    if not list or #list == 0 then return "-" end
    local copy = {}
    for i, v in ipairs(list) do copy[i] = v end
    table.sort(copy)
    return table.concat(copy, ".")
end

-- Newest wins; on equal times the record that sorts later wins, so every
-- client settles on the same one. Returns true when stored.
local function Newer(a, b)
    if a.ts ~= b.ts then return a.ts > b.ts end
    return KeyCrafts.Message(a) > KeyCrafts.Message(b)
end

-- At the cap, a new recipe takes the place of the oldest removal record;
-- with no removal to drop, it is refused (a runaway sender can't grow
-- everyone's saved data or a newcomer's KCQ dump without limit).
local function MakeRoom(list)
    local n, oldest = 0, nil
    for id, rec in pairs(list) do
        n = n + 1
        if not rec.live and (not oldest or rec.ts < list[oldest].ts) then oldest = id end
    end
    if n < KeyCrafts.MAX_RECORDS then return true end
    if not oldest then return false end
    list[oldest] = nil
    return true
end

function KeyCrafts.Apply(rec)
    local list = Records()
    if not list then return false end
    local old = list[rec.id]
    if old and not Newer(rec, old) then return false end
    if not old and not MakeRoom(list) then return false end
    list[rec.id] = rec
    return true
end

local function NextTs(id)
    local list = Records()
    local old = list and list[id]
    return math.max(GetServerTime(), (old and old.ts or 0) + 1)
end

local function Change(id, skill, live, classes, note)
    if not KeyCrafts.CanEdit() then return false end
    local rec = {
        id = id, skill = skill, ts = NextTs(id), live = live,
        classes = KeyCrafts.FormatClasses(classes), note = KeyCrafts.CleanNote(note),
        by = ns.Safe(UnitName("player")) or "?",
    }
    if not KeyCrafts.Apply(rec) then return false end
    if KeyCrafts.onChange then KeyCrafts.onChange(rec) end
    return true
end

-- Add or update a key craft (officers).
function KeyCrafts.Set(id, skill, classes, note)
    return Change(id, skill, true, classes, note)
end

function KeyCrafts.Remove(id)
    local rec = KeyCrafts.Get(id)
    if not rec then return false end
    return Change(id, rec.skill, false, nil, "")
end

-- The live record for a recipe, or nil.
function KeyCrafts.Get(id)
    local list = Records()
    local rec = list and list[id]
    return rec and rec.live and rec or nil
end

-- Live records: { rec, ... } (unsorted).
function KeyCrafts.List()
    local out = {}
    for _, rec in pairs(Records() or {}) do
        if rec.live then out[#out + 1] = rec end
    end
    return out
end

-- Every record (live and removed), for a newcomer who asked.
function KeyCrafts.All()
    local out = {}
    for _, rec in pairs(Records() or {}) do out[#out + 1] = rec end
    table.sort(out, function(a, b) return a.id < b.id end)
    return out
end

function KeyCrafts.Digest()
    local count, newest = 0, 0
    for _, rec in pairs(Records() or {}) do
        count = count + 1
        if rec.ts > newest then newest = rec.ts end
    end
    return count, newest
end

function KeyCrafts.Message(rec)
    return ("KC1;%d;%d;%d;%d;%s;%s;%s"):format(rec.id, rec.skill or 0, rec.ts, rec.live and 1 or 0,
        rec.classes or "-", tostring(rec.by or ""):gsub("[;|]", ""), rec.note or "")
end

-- A KC1 line -> record, or nil if malformed.
function KeyCrafts.Parse(raw)
    if type(raw) ~= "string" or #raw > 255 then return nil end
    local id, skill, ts, live, classes, by, note = raw:match("^KC1;(%d+);(%d+);(%d+);([01]);([%d%.%-]+);([^;|]*);(.*)$")
    id, skill, ts = tonumber(id), tonumber(skill), tonumber(ts)
    if not (id and skill and ts and id > 0 and id < 100000000 and skill < 100000) then return nil end
    if ts > GetServerTime() + 86400 then return nil end   -- a far-future ts would lock the record
    if note:find("[;|%c]") or #note > KeyCrafts.NOTE_MAX or #by > 48 or by:find("%c") then return nil end
    local list = KeyCrafts.ParseClasses(classes)
    if not list then return nil end
    return { id = id, skill = skill, ts = ts, live = live == "1",
        classes = KeyCrafts.FormatClasses(list), by = by ~= "" and by or "?", note = note }
end

-------------------------------------------------------------------------------
-- Shown on the Professions page
-------------------------------------------------------------------------------
-- The classes it's good for, localized from the game, sorted by name:
-- { { name, file }, ... }.
function KeyCrafts.GoodFor(rec)
    local names = {}
    for _, id in ipairs(KeyCrafts.ParseClasses(rec.classes) or {}) do
        local ok, name, file = pcall(GetClassInfo, id)
        if ok and name then names[#names + 1] = { name = name, file = file } end
    end
    table.sort(names, function(a, b) return a.name < b.name end)
    return names
end

local function Knows(ids, id)
    local lo, hi = 1, #ids
    while lo <= hi do
        local mid = math.floor((lo + hi) / 2)
        local v = ids[mid]
        if v == id then return true end
        if v < id then lo = mid + 1 else hi = mid - 1 end
    end
    return false
end
KeyCrafts.Knows = Knows

-- Members who can make a recipe (from shared recipe lists), online first.
function KeyCrafts.Crafters(id, members)
    local out = {}
    for _, e in ipairs(members or {}) do
        local lists = ns.Recipes.ForMember(e)
        for _, list in pairs(lists or {}) do
            if Knows(list.ids, id) then
                out[#out + 1] = e
                break
            end
        end
    end
    table.sort(out, function(a, b)
        if (a.online and true or false) ~= (b.online and true or false) then return a.online == true end
        return a.name < b.name
    end)
    return out
end

-- Every recipe GG has seen in a shared list (or yours), for the "Add" picker:
-- { { id, skill, count }, ... }.
function KeyCrafts.Seen(members)
    local byId, out = {}, {}
    for _, e in ipairs(members or {}) do
        for skill, list in pairs(ns.Recipes.ForMember(e) or {}) do
            for _, id in ipairs(list.ids) do
                local r = byId[id]
                if not r then
                    r = { id = id, skill = skill, count = 0 }
                    byId[id] = r
                    out[#out + 1] = r
                end
                r.count = r.count + 1
            end
        end
    end
    return out
end
