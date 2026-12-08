-- Earnings: the gold that actually moved at the auction house, day by day, for all your characters together
-- (QuietAuctionsDB.earnings), so you can see over time what buying, smelting and selling materials earns.
--  * bought: gold that left your purse for a purchase, whatever button made it (Buy here, or the game's own pages)
--  * deposits: gold that left your purse for a post, whatever button made it
--  * sold: the money in an "Auction successful" mail, when it's taken (by Collect or by hand), deposit back included
-- Each is kept apart for profession materials (trade goods and gems: ore, bars, cloth, herbs, leather, parts...) and
-- for everything else (gear, recipes, crates). Net is sold less bought less deposits: gold in your purse, so a week you
-- buy ore shows a loss until the bars sell. The Earnings tab shows it (/qah earnings).
local _, ns = ...

local AH = C_AuctionHouse
local InfoInstant = (C_Item and C_Item.GetItemInfoInstant) or GetItemInfoInstant
local WAIT = 15 -- (how long after a buy or a post its gold is waited for)
local DAY = 86400
local DAYS_SHOWN = 14
local WEEKS_SHOWN = 26
local ITEMS_SHOWN = 10
local TRADE_GOODS, GEMS = 7, 3

-- QuietAuctionsDB.earnings = { since, days = { ["2026-11-28"] = { mb, ms, md, ob, os, od } },
--   items = { [itemID] = { b, s, d } } (materials, all time) }
local function Book()
    local db = ns.DB()
    db.earnings = db.earnings or {}
    local e = db.earnings
    e.days = e.days or {}
    e.items = e.items or {}
    return e
end

local function Material(id)
    if not id or not InfoInstant then return false end
    local ok, _, _, _, _, _, classID = pcall(InfoInstant, id)
    return ok and (classID == TRADE_GOODS or classID == GEMS) or false
end

-- kind: "b" (bought), "s" (sold), "d" (deposit); amount in copper
local function Earn(kind, id, amount)
    if not amount or amount <= 0 then return end
    local book = Book()
    book.since = book.since or time()
    local day = date("%Y-%m-%d")
    local e = book.days[day] or {}
    book.days[day] = e
    local material = Material(id)
    local field = (material and "m" or "o") .. kind
    e[field] = (e[field] or 0) + math.floor(amount + 0.5)
    if material then
        local it = book.items[id] or {}
        book.items[id] = it
        it[kind] = (it[kind] or 0) + math.floor(amount + 0.5)
    end
    ns.Trace("earnings: " .. (kind == "b" and "bought " or kind == "s" and "sold " or "deposit ")
        .. (id and ns.ItemName(id) or "?") .. " " .. ns.Money(amount) .. (material and " (material)" or ""))
    if ns.Refresh then ns.Refresh() end
end

-- A sale's mail money was taken (Ledger.lua): id if known, else found by its name where the game knows it
function ns.EarnSale(id, itemName, money)
    if not id and itemName and InfoInstant then
        local ok, found = pcall(InfoInstant, itemName)
        id = ok and found or nil
    end
    Earn("s", id, money)
end

-- ---------- the gold leaving your purse ----------
-- (a buy or a post is expected; the next drop of gold within a moment is what it cost)
local pending -- { kind, id, money, at }
local function Expect(kind, id)
    pending = { kind = kind, id = id, money = GetMoney(), at = GetTime() }
end

local function LocationID(location)
    if not (C_Item and C_Item.GetItemID and location) then return nil end
    local ok, id = pcall(C_Item.GetItemID, location)
    return ok and id or nil
end

if AH and hooksecurefunc then
    if type(AH.ConfirmCommoditiesPurchase) == "function" then
        hooksecurefunc(AH, "ConfirmCommoditiesPurchase", function(id) Expect("b", id) end)
    end
    if type(AH.PlaceBid) == "function" then
        hooksecurefunc(AH, "PlaceBid", function(auctionID, amount)
            local ok, info = pcall(AH.GetAuctionInfoByID, auctionID)
            info = ok and type(info) == "table" and info or nil
            -- (a bid under the buyout holds gold back but buys nothing yet: not counted)
            if info and info.buyoutAmount and amount and amount < info.buyoutAmount then return end
            Expect("b", info and info.itemKey and info.itemKey.itemID)
        end)
    end
    for _, name in ipairs({ "PostItem", "PostCommodity", "ConfirmPostItem", "ConfirmPostCommodity" }) do
        if type(AH[name]) == "function" then
            hooksecurefunc(AH, name, function(location) Expect("d", LocationID(location)) end)
        end
    end
end

local watch = CreateFrame("Frame")
watch:RegisterEvent("PLAYER_MONEY")
watch:SetScript("OnEvent", function()
    local p = pending
    if not p then return end
    if GetTime() - p.at > WAIT then
        pending = nil
        return
    end
    local drop = p.money - GetMoney()
    if drop > 0 then
        pending = nil
        Earn(p.kind, p.id, drop)
    end
end)

-- ---------- the Earnings tab ----------
local function AtNoon(t)
    local d = date("*t", t)
    d.hour, d.min, d.sec = 12, 0, 0
    return time(d)
end

local function KeyTime(key)
    local y, m, d = key:match("^(%d+)-(%d+)-(%d+)$")
    if not y then return nil end
    return time({ year = tonumber(y), month = tonumber(m), day = tonumber(d), hour = 12 })
end

-- Noon on the Monday of t's week
local function WeekStart(t)
    local wday = date("*t", t).wday -- (1 is Sunday)
    return AtNoon(t) - ((wday + 5) % 7) * DAY
end

local function Empty() return { b = 0, s = 0, d = 0 } end

local function Add(sum, e, prefix)
    sum.b = sum.b + (e[prefix .. "b"] or 0)
    sum.s = sum.s + (e[prefix .. "s"] or 0)
    sum.d = sum.d + (e[prefix .. "d"] or 0)
end

local function Net(sum) return sum.s - sum.b - sum.d end

local function Signed(n) return (n > 0 and "+" or "") .. ns.Money(n) end

local function Moved(sum) return sum.b + sum.s + sum.d > 0 end

local function Row(label, sum, id)
    return { label .. ": net " .. Signed(Net(sum)), "sold " .. ns.Money(sum.s) .. ", bought " .. ns.Money(sum.b)
        .. ", deposits " .. ns.Money(sum.d), id = id }
end

function ns.EarningsRows()
    local book = Book()
    local rows = {}
    local now = time()
    local thisWeek, lastWeekStart = WeekStart(now), WeekStart(now) - 7 * DAY
    local week, lastWeek, all = Empty(), Empty(), Empty()
    local otherWeek, otherAll = Empty(), Empty()
    local days, weeks = {}, {}
    for key, e in pairs(book.days) do
        local t = KeyTime(key)
        if t then
            Add(all, e, "m")
            Add(otherAll, e, "o")
            local ws = WeekStart(t)
            if ws == thisWeek then
                Add(week, e, "m")
                Add(otherWeek, e, "o")
            elseif ws == lastWeekStart then
                Add(lastWeek, e, "m")
            end
            local w = weeks[ws] or Empty()
            weeks[ws] = w
            Add(w, e, "m")
            if t > AtNoon(now) - DAYS_SHOWN * DAY then
                local d = Empty()
                Add(d, e, "m")
                if Moved(d) then days[#days + 1] = { t = t, sum = d } end
            end
        end
    end

    rows[#rows + 1] = { header = "Profession materials at the auction house, all your characters" }
    if not book.since then
        rows[#rows + 1] = { "Nothing yet: buys, posts and the money from sales count from now on." }
    else
        rows[#rows + 1] = Row("This week (since Monday)", week)
        rows[#rows + 1] = Row("Last week", lastWeek)
        rows[#rows + 1] = Row("All time (since " .. date("%d %b %Y", book.since) .. ")", all)
    end

    if #days > 0 then
        table.sort(days, function(a, b) return a.t > b.t end)
        rows[#rows + 1] = { header = "Each day, the last " .. DAYS_SHOWN }
        for _, d in ipairs(days) do rows[#rows + 1] = Row(date("%a %d %b", d.t), d.sum) end
    end

    local older = {}
    for ws, sum in pairs(weeks) do
        if Moved(sum) then older[#older + 1] = { t = ws, sum = sum } end
    end
    if #older > 1 then
        table.sort(older, function(a, b) return a.t > b.t end)
        rows[#rows + 1] = { header = "Each week" }
        for i = 1, math.min(#older, WEEKS_SHOWN) do
            rows[#rows + 1] = Row("Week of " .. date("%d %b", older[i].t), older[i].sum)
        end
    end

    local items = {}
    for id, it in pairs(book.items) do
        local sum = { b = it.b or 0, s = it.s or 0, d = it.d or 0 }
        items[#items + 1] = { id = id, sum = sum, moved = sum.b + sum.s }
    end
    if #items > 0 then
        table.sort(items, function(a, b) return a.moved > b.moved end)
        rows[#rows + 1] = { header = "Each material, all time (the most gold moved first)" }
        for i = 1, math.min(#items, ITEMS_SHOWN) do
            rows[#rows + 1] = Row(ns.ItemName(items[i].id), items[i].sum, items[i].id)
        end
    end

    if Moved(otherAll) then
        rows[#rows + 1] = { header = "Everything else at the auction house (gear, recipes, crates)" }
        rows[#rows + 1] = Row("This week", otherWeek)
        rows[#rows + 1] = Row("All time", otherAll)
    end

    rows[#rows + 1] = { header = "What these numbers can't see" }
    rows[#rows + 1] = { "Material still in your bags, bank or mail: net is gold only, so buying shows as a loss "
        .. "until it sells." }
    rows[#rows + 1] = { "A sale counts the day its mail money is taken, not the hour it sold." }
    rows[#rows + 1] = { "Anything from before this version, a bid that wins later, and characters without "
        .. "Quiet Auctions on." }
    return rows
end
