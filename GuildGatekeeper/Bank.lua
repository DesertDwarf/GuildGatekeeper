-- Guild Gatekeeper: guild bank copy and log archive.
--
-- The game only answers guild bank questions while the player is at the
-- bank, so each visit GG asks for every tab the player can view, its log,
-- and the gold log, and saves a copy in guilds[clubId].bank:
--   money, moneyTs
--   tabs[i] = { name, icon, ts, items = { { link, count, icon, quality }, ... } }
--   log     = archived transactions (items and gold), like the audit log:
--             Blizzard keeps only recent history and reports "hours ago", so
--             entries are kept at hour precision and matched one-to-one so a
--             later visit doesn't duplicate them.
-- Tabs are asked for one at a time; a tab is only saved after its answer
-- arrives, so a slow answer never overwrites a good copy with an empty one.
local _, ns = ...

local Bank = {}
ns.Bank = Bank

local SLOTS_PER_TAB = 98
local MAX_LOG = 3000
local HOUR = 3600
local ANSWER_WAIT = 3   -- seconds to wait for each answer before moving on

local listeners = {}
function Bank.OnChange(fn) table.insert(listeners, fn) end
local function Notify() for i = 1, #listeners do listeners[i]() end end

local atBank = false
function Bank.IsOpen() return atBank end

function Bank.Data()
    local g = ns.GuildData()
    if not g then return nil end
    g.bank = g.bank or { tabs = {}, log = {} }
    g.bank.tabs = g.bank.tabs or {}
    g.bank.log = g.bank.log or {}
    return g.bank
end

local function MaxTabs() return MAX_GUILDBANK_TABS or 8 end
local function MoneyLogTab() return MaxTabs() + 1 end

local function Num(v) v = ns.Safe(v) return type(v) == "number" and v or nil end
local function Str(v) v = ns.Safe(v) return type(v) == "string" and v ~= "" and v or nil end
local function MyGUID() return UnitGUID and Str(UnitGUID("player")) or nil end
-- This character's rank, read from the server now (the roster scan can lag
-- a promotion by a moment, and a shared tab can't be taken back).
local function MyRankOrder()
    local club = C_Club
    if club and club.GetGuildClubId and club.GetMemberInfoForSelf then
        local okId, clubId = pcall(club.GetGuildClubId)
        clubId = okId and ns.Safe(clubId)
        if clubId then
            local ok, me = pcall(club.GetMemberInfoForSelf, clubId)
            local order = ok and type(me) == "table" and ns.Safe(me.guildRankOrder)
            if type(order) == "number" then return order end
        end
    end
    return ns.Roster and ns.Roster.myRankOrder or nil
end
Bank.MyRankOrder = MyRankOrder

-------------------------------------------------------------------------------
-- Contents
-------------------------------------------------------------------------------
local function TabInfo(tab)
    local ok, name, icon, viewable = pcall(GetGuildBankTabInfo, tab)
    if not ok then return nil end
    return Str(name), ns.Safe(icon), ns.Safe(viewable) and true or false
end

local function SaveTab(tab)
    local bank = Bank.Data()
    if not bank then return end
    local name, icon, viewable = TabInfo(tab)
    if not viewable then return end
    local byLink, items = {}, {}
    for slot = 1, SLOTS_PER_TAB do
        local okL, link = pcall(GetGuildBankItemLink, tab, slot)
        link = okL and Str(link)
        if link then
            local _, itemIcon, count, _, _, quality = pcall(GetGuildBankItemInfo, tab, slot)
            count = Num(count) or 1
            local it = byLink[link]
            if it then
                it.count = it.count + count
            else
                it = { link = link, count = count, icon = ns.Safe(itemIcon), quality = Num(quality) }
                byLink[link] = it
                items[#items + 1] = it
            end
        end
    end
    -- The copy is shared by all of the account's characters. `blocked` lists
    -- those found unable to view this tab at the bank (rank permissions), so
    -- the Bank page can say so on them.
    local old = bank.tabs[tab]
    local blocked = old and old.blocked or {}
    local me = MyGUID()
    if me then blocked[me] = nil end
    -- `canView[guid]` = the rank order that character had when it viewed
    -- this tab: what it may share with other officers (B3·14).
    local canView = old and old.canView or {}
    if me then canView[me] = MyRankOrder() or false end
    bank.tabs[tab] = { name = name or ("Tab " .. tab), icon = icon, ts = GetServerTime(), items = items,
        blocked = blocked, canView = canView }
end

local function SaveTabNames()
    local bank = Bank.Data()
    if not bank then return end
    local okN, n = pcall(GetNumGuildBankTabs)
    n = okN and Num(n) or 0
    bank.numTabs = n
    for tab = n + 1, MaxTabs() do bank.tabs[tab] = nil end   -- tabs that no longer exist
    for tab = 1, n do
        local name, icon, viewable = TabInfo(tab)
        local t = bank.tabs[tab]
        local me = MyGUID()
        if t then
            t.hidden = nil    -- older builds' account-wide flag
            t.blocked = t.blocked or {}
            if me then t.blocked[me] = (not viewable) or nil end
            if me and not viewable and t.canView then t.canView[me] = nil end
        end
        if t and viewable then
            t.name, t.icon = name or t.name, icon or t.icon
        end
    end
end

local function SaveMoney()
    local bank = Bank.Data()
    local ok, money = pcall(GetGuildBankMoney)
    money = ok and Num(money)
    if bank and money then
        bank.money, bank.moneyTs, bank.moneyFrom = money, GetServerTime(), nil
    end
end

-------------------------------------------------------------------------------
-- Log archive
-------------------------------------------------------------------------------
local function HoursAgo(y, mo, d, h)
    return (Num(y) or 0) * 8760 + (Num(mo) or 0) * 730 + (Num(d) or 0) * 24 + (Num(h) or 0)
end

local function SameName(a, b, wildcard)
    if a == b then return true end
    return wildcard and (a == nil or b == nil)
end

local function Matches(e, ev, wildcard)
    return e.kind == ev.kind and e.logTab == ev.logTab and e.item == ev.item and e.count == ev.count
        and e.amount == ev.amount and e.tab1 == ev.tab1 and e.tab2 == ev.tab2
        and math.abs(e.ts - ev.ts) <= HOUR and SameName(e.who, ev.who, wildcard)
end

-- Reads one log the server sent (a tab's item log, or the gold log) into the
-- archive. Same rules as the audit log: one-to-one matching, exact names
-- first, then a missing name matches any (and is filled in), and unnamed
-- leftovers inside the window the server still covers are dropped.
function Bank.ImportLog(logTab, incoming)
    local bank = Bank.Data()
    if not bank or #incoming == 0 then return 0 end
    local log = bank.log
    local oldest
    for _, ev in ipairs(incoming) do
        ev.logTab = logTab
        if not oldest or ev.ts < oldest then oldest = ev.ts end
    end
    local claimed = {}
    local function Claim(ev, wildcard)
        for _, e in ipairs(log) do
            if not claimed[e] and Matches(e, ev, wildcard) then
                claimed[e] = true
                e.who = e.who or ev.who
                return true
            end
        end
        return false
    end
    local pending, added, changed = {}, 0, false
    for _, ev in ipairs(incoming) do
        if not Claim(ev, false) then pending[#pending + 1] = ev end
    end
    for _, ev in ipairs(pending) do
        if Claim(ev, true) then
            changed = true
        else
            log[#log + 1] = ev
            claimed[ev] = true
            added = added + 1
        end
    end
    for i = #log, 1, -1 do
        local e = log[i]
        if e.logTab == logTab and not claimed[e] and e.ts > oldest and e.who == nil then
            table.remove(log, i)
            changed = true
        end
    end
    if #log > MAX_LOG then
        table.sort(log, function(a, b) return a.ts < b.ts end)
        while #log > MAX_LOG do table.remove(log, 1) end
    end
    if added > 0 or changed then Notify() end
    return added
end

local function HourTs(y, mo, d, h)
    local ts = GetServerTime() - HoursAgo(y, mo, d, h) * HOUR
    return ts - ts % HOUR
end

local function ReadItemLog(tab)
    local ok, n = pcall(GetNumGuildBankTransactions, tab)
    n = ok and Num(n) or 0
    local incoming = {}
    for i = 1, n do
        local okT, kind, who, link, count, tab1, tab2, y, mo, d, h = pcall(GetGuildBankTransaction, tab, i)
        kind = okT and Str(kind)
        if kind then
            incoming[#incoming + 1] = { kind = kind, who = Str(who), item = Str(link), count = Num(count),
                tab1 = Num(tab1), tab2 = Num(tab2), ts = HourTs(y, mo, d, h) }
        end
    end
    Bank.ImportLog(tab, incoming)
end

local function ReadMoneyLog()
    local ok, n = pcall(GetNumGuildBankMoneyTransactions)
    n = ok and Num(n) or 0
    local incoming = {}
    for i = 1, n do
        local okT, kind, who, amount, y, mo, d, h = pcall(GetGuildBankMoneyTransaction, i)
        kind = okT and Str(kind)
        if kind then
            incoming[#incoming + 1] = { kind = kind, who = Str(who), amount = Num(amount) or 0,
                ts = HourTs(y, mo, d, h), money = true }
        end
    end
    Bank.ImportLog(MoneyLogTab(), incoming)
end

-------------------------------------------------------------------------------
-- Asking the server, one question at a time
-------------------------------------------------------------------------------
local queue, current = {}, nil   -- items: { kind = "tab"|"log"|"money", tab }
local visitPending = false       -- true until every question of this visit is answered

local function Finish(step)
    if step.kind == "tab" then
        SaveTab(step.tab)
    elseif step.kind == "log" then
        ReadItemLog(step.tab)
    else
        ReadMoneyLog()
    end
    SaveTabNames()
    SaveMoney()
    Notify()
end

local Next
local function Answered(kind)
    if not current or current.kind ~= kind and not (kind == "log" and current.kind == "money") then return end
    local step = current
    current = nil
    -- A short pause lets the rest of the answer arrive before reading it.
    C_Timer.After(0.3, function()
        if atBank then Finish(step) end
        Next()
    end)
end

function Next()
    if current or not atBank then return end
    current = table.remove(queue, 1)
    if not current then
        if visitPending then
            visitPending = false
            if Bank.onVisitDone then Bank.onVisitDone() end   -- Comms shares the copy
        end
        return
    end
    local step = current
    if step.kind == "tab" then
        pcall(QueryGuildBankTab, step.tab)
    else
        pcall(QueryGuildBankLog, step.tab)
    end
    C_Timer.After(ANSWER_WAIT, function()
        if current == step then          -- no answer: read whatever arrived, move on
            current = nil
            if atBank then Finish(step) end
            Next()
        end
    end)
end

local function AskEverything()
    wipe(queue)
    current = nil
    local okN, n = pcall(GetNumGuildBankTabs)
    n = okN and Num(n) or 0
    for tab = 1, n do
        local _, _, viewable = TabInfo(tab)
        if viewable then
            queue[#queue + 1] = { kind = "tab", tab = tab }
            queue[#queue + 1] = { kind = "log", tab = tab }
        end
    end
    queue[#queue + 1] = { kind = "money", tab = MoneyLogTab() }
    visitPending = true
    SaveTabNames()
    SaveMoney()
    Notify()
    Next()
end

-- Today's clients open the guild bank through the player interaction manager
-- (Blizzard_GuildBankUI_Bootstrap.lua registers Enum.PlayerInteractionType.GuildBanker);
-- the older GUILDBANKFRAME_* events are kept in case a client still sends them.
local function Opened()
    if atBank then return end
    atBank = true
    C_Timer.After(0.5, AskEverything)
end
local function Closed()
    atBank = false
    visitPending = false
    wipe(queue)
    current = nil
end
local function IsGuildBanker(kind)
    local E = Enum and Enum.PlayerInteractionType
    return E and E.GuildBanker ~= nil and kind == E.GuildBanker
end
ns.On("PLAYER_INTERACTION_MANAGER_FRAME_SHOW", function(_, kind) if IsGuildBanker(kind) then Opened() end end)
ns.On("PLAYER_INTERACTION_MANAGER_FRAME_HIDE", function(_, kind) if IsGuildBanker(kind) then Closed() end end)
ns.On("GUILDBANKFRAME_OPENED", Opened)
ns.On("GUILDBANKFRAME_CLOSED", Closed)
ns.On("GUILDBANKBAGSLOTS_CHANGED", function() Answered("tab") end)
ns.On("GUILDBANKLOG_UPDATE", function() Answered("log") end)
ns.On("GUILDBANK_UPDATE_MONEY", function()
    if atBank then SaveMoney() Notify() end
end)
ns.On("GUILDBANK_UPDATE_TABS", function()
    if atBank then SaveTabNames() Notify() end
end)

-------------------------------------------------------------------------------
-- Display
-------------------------------------------------------------------------------
function Bank.Enabled()
    if C_GuildBank and C_GuildBank.IsGuildBankEnabled then
        local ok, on = pcall(C_GuildBank.IsGuildBankEnabled)
        if ok then return ns.Safe(on) ~= false end
    end
    return true
end

local function ItemName(link)
    return link and link:match("%[(.-)%]") or "?"
end

-- A received item has only "item:ID"; once the game has the item cached,
-- swap in its real link (name, colour, shift-click) and icon.
local function Resolve(it)
    if not it.id or (it.link and it.link:find("|H", 1, true)) then return end
    local get = (C_Item and C_Item.GetItemInfo) or GetItemInfo
    if not get then return end
    local ok, _, link, quality, _, _, _, _, _, _, icon = pcall(get, it.id)
    link = ok and Str(link)
    if link then
        it.link, it.quality, it.icon = link, Num(quality) or it.quality, ns.Safe(icon) or it.icon
    elseif (it.tries or 0) < 3 then
        it.tries = (it.tries or 0) + 1   -- an item this game version doesn't have: stop asking
        Bank.waitingForItems = true      -- the game is fetching it; refresh when it arrives
    end
end
local refreshQueued = false
ns.On("GET_ITEM_INFO_RECEIVED", function()
    if not Bank.waitingForItems or refreshQueued then return end
    refreshQueued = true
    C_Timer.After(0.5, function()
        refreshQueued, Bank.waitingForItems = false, false
        Notify()
    end)
end)

-- Items to list: { tab, tabName, link, name, count, icon, quality }, by tab then name.
function Bank.Items(tabFilter, text)
    local bank = Bank.Data()
    local out = {}
    if not bank then return out end
    text = text and strtrim(text):lower() or ""
    for tab = 1, MaxTabs() do
        local t = bank.tabs[tab]
        if t and (tabFilter == nil or tabFilter == tab) then
            for _, it in ipairs(t.items or {}) do
                Resolve(it)
                local name = ItemName(it.link)
                if name == "?" and it.id then name = ("item %d"):format(it.id) end
                if text == "" or name:lower():find(text, 1, true) then
                    out[#out + 1] = { tab = tab, tabName = t.name, link = it.link, name = name,
                        count = it.count, icon = it.icon, quality = it.quality }
                end
            end
        end
    end
    table.sort(out, function(a, b)
        if a.tab ~= b.tab then return a.tab < b.tab end
        return a.name < b.name
    end)
    return out
end

-- Whether the logged-in character was found unable to view this tab (its
-- copy came from another of the account's characters).
function Bank.IsBlocked(tab)
    local bank = Bank.Data()
    local t = bank and bank.tabs[tab]
    local me = MyGUID()
    return (t and me and t.blocked and t.blocked[me]) and true or false
end

-- Names of the saved tabs this character can't view, in tab order.
function Bank.BlockedTabNames()
    local out = {}
    for tab = 1, MaxTabs() do
        local t = Bank.Data().tabs[tab]
        if Bank.IsBlocked(tab) and not (t and t.from) then out[#out + 1] = Bank.TabName(tab) end
    end
    return out
end

function Bank.TabName(tab)
    local bank = Bank.Data()
    local t = bank and bank.tabs[tab]
    return t and t.name or (tab and ("Tab " .. tab)) or "?"
end

Bank.LOG_CATEGORIES = {
    { key = "all",   label = "All transactions" },
    { key = "items", label = "Items" },
    { key = "gold",  label = "Gold" },
}

local LABELS = {
    deposit = "Deposit", withdraw = "Withdraw", move = "Move", repair = "Repair",
    withdrawForTab = "Tab cost", buyTab = "Bought tab", depositSummary = "Guild income",
    buyRename = "Guild rename", refundRename = "Rename refund",
}
function Bank.Label(e) return LABELS[e.kind] or e.kind end

local function Money(copper)
    if GetMoneyString then return GetMoneyString(copper or 0, true) end
    return ("%dg"):format(math.floor((copper or 0) / 10000))
end
Bank.Money = Money

local function Who(e) return e.who or "Someone" end

function Bank.Describe(e)
    local k = e.kind
    if e.money then
        if k == "deposit" then return ("%s deposited %s"):format(Who(e), Money(e.amount)) end
        if k == "withdraw" then return ("%s withdrew %s"):format(Who(e), Money(e.amount)) end
        if k == "repair" then return ("%s used %s for repairs"):format(Who(e), Money(e.amount)) end
        if k == "withdrawForTab" then return ("%s withdrew %s for a bank tab"):format(Who(e), Money(e.amount)) end
        if k == "buyTab" then
            if (e.amount or 0) > 0 then return ("%s bought a bank tab for %s"):format(Who(e), Money(e.amount)) end
            return ("%s unlocked a bank tab"):format(Who(e))
        end
        if k == "depositSummary" then return ("Members' looting earned the guild %s"):format(Money(e.amount)) end
        return ("%s: %s"):format(Bank.Label(e), Money(e.amount))
    end
    local item = e.item or "an item"
    local qty = (e.count or 1) > 1 and (" x" .. e.count) or ""
    if k == "deposit" then return ("%s deposited %s%s"):format(Who(e), item, qty) end
    if k == "withdraw" then return ("%s withdrew %s%s"):format(Who(e), item, qty) end
    if k == "move" then
        return ("%s moved %s%s from %s to %s"):format(Who(e), item, qty, Bank.TabName(e.tab1), Bank.TabName(e.tab2))
    end
    return ("%s: %s%s"):format(Bank.Label(e), item, qty)
end

-- Newest first. category: a key of Bank.LOG_CATEGORIES.
function Bank.LogEntries(category, tabFilter, text)
    local bank = Bank.Data()
    local out = {}
    if not bank then return out end
    text = text and strtrim(text):lower() or ""
    for _, e in ipairs(bank.log) do
        local cat = e.money and "gold" or "items"
        if (category == "all" or category == cat)
            and (tabFilter == nil or e.logTab == tabFilter)
            and (text == "" or Bank.Describe(e):lower():find(text, 1, true)) then
            out[#out + 1] = e
        end
    end
    table.sort(out, function(a, b) return a.ts > b.ts end)
    return out
end

-------------------------------------------------------------------------------
-- Sharing with officers (B3·14)
--
-- After a visit, an officer whispers the tabs their own rank viewed, and the
-- gold, to the officers online at their rank or higher who run GG (Comms.lua
-- picks them). Only tabs that changed since the last share are sent; an
-- officer who logs in later hears the newest copy's time (BD1) and asks for
-- everything (BQ1). A received tab replaces the local copy only when newer
-- and remembers who sent it (tab.from); received tabs are never passed on.
-- Logs stay on each computer.
--   BG1;money;ts
--   BK1;id;part;parts;piece   one tab; the pieces join into
--       tab~ts~name~icon~id.count,id.count,...   (ids and counts in base 36;
--       variants of one item are added together)
-------------------------------------------------------------------------------
Bank.PIECE = 200
Bank.MAX_PARTS = 12
local MAX_COUNT = 1000000
local SHARE_TTL = 30

local DIGITS = "0123456789abcdefghijklmnopqrstuvwxyz"
local function B36(n)
    if n == 0 then return "0" end
    local s = ""
    while n > 0 do
        local d = n % 36
        s = DIGITS:sub(d + 1, d + 1) .. s
        n = (n - d) / 36
    end
    return s
end

local function CleanTabName(name)
    name = tostring(name or ""):gsub("[~;|%c]", ""):gsub("^%s+", ""):gsub("%s+$", "")
    return ns.Recruit.Cut(name, 32)
end

local function ItemID(it)
    return it.id or (it.link and tonumber(it.link:match("item:(%d+)")))
end

-- A tab this character saw at the bank itself, at its current rank.
local function Shareable(t)
    local me, rank = MyGUID(), MyRankOrder()
    return t ~= nil and not t.from and me ~= nil and rank ~= nil and t.canView ~= nil and t.canView[me] == rank
end

-- "tab~ts~name~icon~items" and the hash of everything but ts.
function Bank.EncodeTab(tab)
    local bank = Bank.Data()
    local t = bank and bank.tabs[tab]
    if not t then return nil end
    local counts, ids = {}, {}
    for _, it in ipairs(t.items or {}) do
        local id = ItemID(it)
        if id and id > 0 then
            if not counts[id] then ids[#ids + 1] = id end
            counts[id] = math.min((counts[id] or 0) + (it.count or 1), MAX_COUNT)
        end
    end
    table.sort(ids)
    local parts = {}
    for i = 1, math.min(#ids, SLOTS_PER_TAB) do parts[i] = B36(ids[i]) .. "." .. B36(counts[ids[i]]) end
    local icon = type(t.icon) == "number" and t.icon or 0
    local body = ("%s~%d~%s"):format(CleanTabName(t.name), icon, table.concat(parts, ","))
    local h = #body
    for i = 1, #body do h = (h * 31 + body:byte(i)) % 2147483647 end
    return ("%d~%.0f~%s"):format(tab, t.ts or 0, body), ("%x"):format(h)
end

function Bank.DecodeTab(text)
    if type(text) ~= "string" or #text > Bank.PIECE * Bank.MAX_PARTS then return nil end
    local tab, ts, name, icon, list = text:match("^(%d+)~(%d+)~([^~]*)~(%d+)~([%w%.,]*)$")
    tab, ts, icon = tonumber(tab), tonumber(ts), tonumber(icon)
    if not (tab and ts and icon and tab >= 1 and tab <= MaxTabs()) then return nil end
    if ts > GetServerTime() + 86400 then return nil end
    name = CleanTabName(name)
    local rec = { tab = tab, ts = ts, name = name ~= "" and name or ("Tab " .. tab), icon = icon > 0 and icon or nil,
        items = {} }
    local seen = {}
    for pair in list:gmatch("[^,]+") do
        local id, count = pair:match("^(%w+)%.(%w+)$")
        id, count = tonumber(id or "", 36), tonumber(count or "", 36)
        if not (id and count and id > 0 and id < 10000000 and count >= 1 and count <= MAX_COUNT) or seen[id] then
            return nil
        end
        seen[id] = true
        rec.items[#rec.items + 1] = { id = id, count = count }
        if #rec.items > SLOTS_PER_TAB then return nil end
    end
    return rec
end

-- Messages to send: the gold, then each shareable tab. `full`: every tab
-- (for one officer who asked); otherwise only tabs changed since the last
-- share, which are then marked as shared.
function Bank.Outgoing(full)
    local bank = Bank.Data()
    local out = {}
    if not bank then return out end
    bank.shared = bank.shared or {}
    if bank.money and bank.moneyTs and not bank.moneyFrom and (full or bank.shared.money ~= bank.money) then
        -- %.0f: gold in copper passes 2^31, too big for %d in the game's Lua.
        out[#out + 1] = ("BG1;%.0f;%.0f"):format(bank.money, bank.moneyTs)
        if not full then bank.shared.money = bank.money end
    end
    local now = GetServerTime()
    for tab = 1, MaxTabs() do
        local t = bank.tabs[tab]
        if Shareable(t) then
            local text, hash = Bank.EncodeTab(tab)
            if text and (full or bank.shared[tab] ~= hash) then
                if not full then bank.shared[tab] = hash end
                local pieces = {}
                repeat
                    local piece = ns.Recruit.Cut(text, Bank.PIECE)   -- never splits a UTF-8 tab name
                    if piece == "" then piece = text:sub(1, 1) end
                    pieces[#pieces + 1] = piece
                    text = text:sub(#piece + 1)
                until text == ""
                if #pieces <= Bank.MAX_PARTS then
                    local id = (now % 100000) * 10 + tab - 1
                    for i, piece in ipairs(pieces) do
                        out[#out + 1] = ("BK1;%d;%d;%d;%s"):format(id, i, #pieces, piece)
                    end
                end
            end
        end
    end
    return out
end

-- "BD1;moneyTs;tab1Ts;...": the times of the copy this character would
-- share, per tab (0: none), or nil when there is nothing to share. Per tab,
-- because ranks see different tabs: one newest time would hide a tab only
-- an older copy has.
function Bank.Digest()
    local bank = Bank.Data()
    if not bank then return nil end
    local times, any = {}, false
    times[1] = (bank.moneyTs and not bank.moneyFrom) and bank.moneyTs or 0
    any = times[1] > 0
    for tab = 1, MaxTabs() do
        local t = bank.tabs[tab]
        times[tab + 1] = Shareable(t) and (t.ts or 0) or 0
        any = any or times[tab + 1] > 0
    end
    if not any then return nil end
    for i, ts in ipairs(times) do times[i] = ("%.0f"):format(ts) end
    return "BD1;" .. table.concat(times, ";")
end

-- Whether a digest (its fields after "BD1") has gold or a tab newer than ours.
function Bank.Behind(parts)
    local bank = Bank.Data()
    if not bank then return false end
    local money = tonumber(parts[2])
    if money and money > (bank.moneyTs or 0) and money <= GetServerTime() + 86400 then return true end
    for tab = 1, MaxTabs() do
        local ts = tonumber(parts[tab + 2])
        local t = bank.tabs[tab]
        if ts and ts > 0 and ts <= GetServerTime() + 86400 and ts > (t and t.ts or 0) then return true end
    end
    return false
end

local incoming = {}

-- A BK1 piece from an officer. Returns the decoded tab once complete.
function Bank.ReceivePiece(raw, entry)
    if type(raw) ~= "string" or #raw > 255 then return nil end
    local id, part, count, piece = raw:match("^BK1;(%d+);(%d+);(%d+);(.*)$")
    id, part, count = tonumber(id), tonumber(part), tonumber(count)
    if not (id and part and count and count >= 1 and count <= Bank.MAX_PARTS and part >= 1 and part <= count) then
        return nil
    end
    if piece == "" or piece:find("[;|%c]") then return nil end
    local now = GetTime()
    for key, p in pairs(incoming) do
        if now - p.t > SHARE_TTL then incoming[key] = nil end
    end
    local who = entry.guid or entry.name
    local key = who .. ":" .. id
    local pending = incoming[key]
    if pending and pending.count ~= count then pending = nil end
    if not pending then
        -- At most one tab per bank tab (plus one) arriving from an officer at once.
        local open, oldestKey, oldestT = 0, nil, math.huge
        for k, p in pairs(incoming) do
            if p.who == who then
                open = open + 1
                if p.t < oldestT then oldestKey, oldestT = k, p.t end
            end
        end
        if open > MaxTabs() then incoming[oldestKey] = nil end
        pending = { count = count, pieces = {}, t = now, who = who }
        incoming[key] = pending
    end
    pending.pieces[part] = piece
    for i = 1, count do
        if not pending.pieces[i] then return nil end
    end
    incoming[key] = nil
    return Bank.DecodeTab(table.concat(pending.pieces))
end

-- Keeps a received tab if it is newer than ours. `from`: the sender's name.
function Bank.ApplyTab(rec, from)
    local bank = Bank.Data()
    if not (bank and rec) then return false end
    local old = bank.tabs[rec.tab]
    if old and (old.ts or 0) >= rec.ts then return false end
    local items = {}
    for _, r in ipairs(rec.items) do
        local it = { id = r.id, count = r.count, link = "item:" .. r.id }
        if C_Item and C_Item.GetItemIconByID then
            local ok, icon = pcall(C_Item.GetItemIconByID, r.id)
            if ok then it.icon = ns.Safe(icon) end
        end
        items[#items + 1] = it
    end
    bank.tabs[rec.tab] = { name = rec.name, icon = rec.icon or (old and old.icon), ts = rec.ts, items = items,
        from = tostring(from or "?"):gsub("%-.*$", ""), blocked = old and old.blocked or {},
        canView = old and old.canView or nil }
    if (bank.numTabs or 0) < rec.tab then bank.numTabs = rec.tab end
    Notify()
    return true
end

function Bank.ApplyMoney(money, ts, from)
    local bank = Bank.Data()
    money, ts = tonumber(money), tonumber(ts)
    if not (bank and money and ts and money >= 0 and money < 1e14 and ts <= GetServerTime() + 86400) then return false end
    if bank.moneyTs and bank.moneyTs >= ts then return false end
    bank.money, bank.moneyTs = money, ts
    bank.moneyFrom = (tostring(from or "?"):gsub("%-.*$", ""))
    Notify()
    return true
end

-- Tabs in the copy that came from another officer: { { tab, name, from, ts } }.
function Bank.SharedTabs()
    local out = {}
    local bank = Bank.Data()
    for tab = 1, MaxTabs() do
        local t = bank and bank.tabs[tab]
        if t and t.from then out[#out + 1] = { tab = tab, name = t.name, from = t.from, ts = t.ts } end
    end
    return out
end
