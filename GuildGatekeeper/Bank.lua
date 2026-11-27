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
    bank.tabs[tab] = { name = name or ("Tab " .. tab), icon = icon, ts = GetServerTime(), items = items,
        blocked = blocked }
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
        bank.money, bank.moneyTs = money, GetServerTime()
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
    if not current then return end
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
                local name = ItemName(it.link)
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
        if Bank.IsBlocked(tab) then out[#out + 1] = Bank.TabName(tab) end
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
