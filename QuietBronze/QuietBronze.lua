-- Quiet Bronze: the bronze round, from your phone. Buy copper and tin (ore or bars, whichever is cheaper), smelt
-- them into bars and the bars into bronze, post every Bronze Bar, take the gold from the mailbox, and round again.
-- Each look-up also weighs the plain rounds (Copper Ore or Tin Ore bought, smelted and sold as bars) and goes by
-- whichever earns the most a smelt: bronze from ore takes three smelts a pair. 1g always stays for deposits.
--
-- Nothing happens until you ask: the "Quiet Bronze" macro on your bar (or /qbronze) shows it, and again hides it.
-- (Off at every login.) Shown, it's one panel of big buttons and nothing else, and the buttons are what you can do
-- where you stand:
--  * at the auction house: LOOK UP PRICES, then BUY (a press asks the auction house the price, the next pays it),
--    and POST ALL BRONZE;
--  * anywhere with ore or bars: OPEN SMELTING (the game's own Smelting, by a forge), then SMELT, a kind at a press;
--  * at a mailbox: TAKE ALL MAIL.
-- Above the buttons, the calculator: what the next buying would cost and bring at the prices last seen, what's on
-- you and on its way, and what the round has earned today and in all (gold spent buying and on deposits, and gold
-- from sold bronze taken from the mail).
--
-- What can't go wrong by itself:
--  * every visit to the auction house starts with a fresh look-up: prices from before it never buy or post;
--  * a pair (one copper, one tin) is bought only while it costs under 90% of what its two bronze bars bring after
--    the auction house's cut and their deposits, and never past your gold (less a little kept back) or what your
--    bags can hold;
--  * the auction house's own price must match the listings just looked up (within a twentieth) before Pay pays;
--  * what the copper, tin and bronze you carry cost is kept (an average over what was bought; with none on record,
--    today's prices). Bronze is posted at the cheapest price listed (the newest listing at a price sells first on
--    Forever); where that's under what yours need to break even (cost, cut and deposit), POST holds and says so in
--    red, and only a second press within ten seconds posts at a loss.
-- Every buy, smelt and post is a press of yours: the game allows nothing else.
local ADDON, ns = ...

local COPPER_ORE, TIN_ORE, COPPER_BAR, TIN_BAR, BRONZE = 2770, 2771, 2840, 3576, 2841
local SMELT_COPPER, SMELT_TIN, SMELT_BRONZE = 2657, 3304, 2659
local NAMES = { [COPPER_ORE] = "Copper Ore", [TIN_ORE] = "Tin Ore", [COPPER_BAR] = "Copper Bar",
    [TIN_BAR] = "Tin Bar", [BRONZE] = "Bronze Bar" }
local LOOKUPS = { BRONZE, COPPER_ORE, COPPER_BAR, TIN_ORE, TIN_BAR }
local CUT = 0.95        -- what a sale brings after the auction house's cut
local MARGIN = 0.9      -- a pair is bought while it costs under this share of what its bronze brings
local FRESH = 15 * 60   -- prices this new are used to buy and post
local BRONZE_FRESH = 90 -- and Bronze Bar's this new to post (it moves): older, POST looks it up again first
local DURATION = 2      -- posts last 24 hours
local MATCH = 0.05      -- the auction house's total against the listings: this close, or nothing is bought
local KEEP = 10000      -- gold never spent buying: 1g stays for deposits
local W, H, GAP, PAD, HEAD = 260, 74, 8, 10, 22
local MIN_SCALE, MAX_SCALE = 0.5, 3
local SORT = { { sortOrder = (Enum and Enum.AuctionHouseSortOrder and Enum.AuctionHouseSortOrder.Price) or 0,
    reverseSort = false } }

local AH = C_AuctionHouse
local UI = QuietKit.UI
local C = UI.C

local issecret = issecretvalue or function() return false end
local function Plain(v)
    if issecret(v) then return nil end
    return v
end

-- (every value the call gives: a stack size is GetItemInfo's eighth)
local function Passed(ok, ...)
    if ok then return ... end
end
local function Call(fn, ...)
    if type(fn) ~= "function" then return nil end
    return Passed(pcall(fn, ...))
end

local function After(seconds, fn) C_Timer.After(seconds, fn) end

local function Say(msg) QuietKit.Toast("Quiet Bronze: " .. msg) end

local function Money(c)
    c = math.floor((tonumber(c) or 0) + 0.5)
    local sign = c < 0 and "-" or ""
    c = math.abs(c)
    local g, s, k = math.floor(c / 10000), math.floor(c / 100) % 100, c % 100
    local parts = {}
    if g > 0 then parts[#parts + 1] = g .. "g" end
    if s > 0 then parts[#parts + 1] = s .. "s" end
    if k > 0 or #parts == 0 then parts[#parts + 1] = k .. "c" end
    return sign .. table.concat(parts, " ")
end

local function Signed(c)
    local color = c >= 0 and "|cff8cd98c+" or "|cffff7a5c"
    return color .. Money(c) .. "|r"
end

local function Name(id) return NAMES[id] or tostring(id) end

local function Now() return tonumber(Plain(GetMoney())) or 0 end

-- ---------- what's kept ----------
-- QuietBronzeDB (account): the kit's welcome marks, and prices = { ["Realm-Faction"] = { [id] = { at, r = { unit,
-- qty, ... } } } } (what was looked up, by any of your characters on that auction house).
-- QuietBronzeCharDB (this character): { round ("bronze" | "copper" | "tin": what the last look-up said pays best for the time),
-- deposits = { [id] = one's deposit }, last = { copper, tin } (what one cost, last bought),
-- ledger = { spent, earned, since }, days = { ["2026-11-28"] = { spent, earned } }, at (where the panel is),
-- scale }
local function DB()
    QuietBronzeDB = QuietBronzeDB or {}
    return QuietBronzeDB
end
ns.DB = DB

local function Me()
    QuietBronzeCharDB = QuietBronzeCharDB or {}
    local d = QuietBronzeCharDB
    d.onWay = nil
    d.last = d.last or {}
    d.ledger = d.ledger or { spent = 0, earned = 0, since = time() }
    d.days = d.days or {}
    return d
end
ns.Me = Me

-- The prices looked up, shared by your characters on this realm and side (each auction house has its own). Buying
-- and posting still go by a look-up on this visit (Fresh); the rest of the panel uses the newest there is.
local function Prices()
    local db = DB()
    db.prices = db.prices or {}
    local faction = UnitFactionGroup and UnitFactionGroup("player") or "?"
    local key = tostring(QuietKit.Realm()) .. "-" .. tostring(faction)
    local shared = db.prices[key]
    if not shared then
        shared = {}
        db.prices[key] = shared
    end
    -- (this character's own, kept before they were shared: the newer of each stays)
    local mine = QuietBronzeCharDB and QuietBronzeCharDB.prices
    if type(mine) == "table" then
        for id, p in pairs(mine) do
            if type(p) == "table" and (not shared[id] or (shared[id].at or 0) < (p.at or 0)) then shared[id] = p end
        end
        QuietBronzeCharDB.prices = nil
    end
    return shared
end

local function Today() return date("%Y-%m-%d") end

local function Book(kind, amount)
    amount = math.floor(tonumber(amount) or 0)
    if amount <= 0 then return end
    local me = Me()
    me.ledger[kind] = (me.ledger[kind] or 0) + amount
    local day = me.days[Today()] or { spent = 0, earned = 0 }
    day[kind] = (day[kind] or 0) + amount
    me.days[Today()] = day
end

-- Spent: what this panel's own buys and posts cost, no more. Each owes what it said it would (the price paid, the
-- most a deposit can be), and the gold that leaves the purse at the auction house is booked against that, once (as
-- PLAYER_MONEY says it): what's bought another way (Quiet Professions, the game's own window) isn't the round's.
local purse
local owed, owedUntil = 0, 0
local function Owe(amount)
    if GetTime() > owedUntil then owed = 0 end
    owed, owedUntil = owed + math.max(0, tonumber(amount) or 0), GetTime() + 20
end
local function PurseMoved(atAuction)
    local now = Now()
    if GetTime() > owedUntil then owed = 0 end
    if purse and now < purse and atAuction and owed > 0 then
        local paid = math.min(purse - now, owed)
        owed = owed - paid
        Book("spent", paid)
    end
    purse = now
end

-- ---------- the bags ----------
local NumFree = (C_Container and C_Container.GetContainerNumFreeSlots) or GetContainerNumFreeSlots
local NumSlots = (C_Container and C_Container.GetContainerNumSlots) or GetContainerNumSlots

local function Count(id)
    return tonumber(Plain(Call(C_Item and C_Item.GetItemCount, id))) or tonumber(Plain(Call(GetItemCount, id))) or 0
end

-- The mailbox as it was the last time it was open (QuietKit.Stock writes it down however the mail is taken: this
-- panel, the game's own window, another addon): { at, items = { [id] = { count } } }, or nil if never seen
local function MailSeen()
    local stock = QuietKit.Stock
    local key = stock and stock.MyKey and stock.MyKey()
    local mine = key and stock.Chars()[key]
    return mine and mine.mail
end

-- In the mail: what was seen there, plus what was bought at the auction house since (by this panel, Quiet
-- Professions or the game's own window: the kit notes every purchase). Mail taken shows at once.
local function OnWay(id)
    local mail = MailSeen()
    local seen = mail and mail.items[id]
    local n = seen and tonumber(seen.count) or 0
    local stock = QuietKit.Stock
    return n + (stock and stock.Bought and stock.Bought(id) or 0)
end

local function Have(id) return Count(id) + OnWay(id) end

local BagIDs -- (below)

-- Free slots in bags that take anything (a bag of one kind, which the game marks with a family, is left out)
local function FreeSlots()
    local free = 0
    for _, bag in ipairs(BagIDs()) do
        local n, family = 0, 0
        if NumFree then n, family = NumFree(bag) end
        if (Plain(family) or 0) == 0 then free = free + (Plain(n) or 0) end
    end
    return free
end

local function Stack(id)
    local stack = tonumber(Plain(select(8, Call((C_Item and C_Item.GetItemInfo) or GetItemInfo, id))))
    return stack and stack > 0 and stack or 20
end

-- What a vendor pays for one (the deposit is a share of it); a bar's worth while the game doesn't say
local function VendorEach(id)
    local price = tonumber(Plain(select(11, Call((C_Item and C_Item.GetItemInfo) or GetItemInfo, id))))
    return price and price > 0 and price or 100
end

-- This character's bags as the kit knows them: backpack, bags and the reagent bag (where bars and ore often go)
BagIDs = function()
    local stock = QuietKit.Stock
    local ids = stock and stock.BagIDs and stock.BagIDs()
    if type(ids) == "table" and #ids > 0 then return ids end
    local list = {}
    for bag = 0, (NUM_BAG_SLOTS or 4) + 1 do list[#list + 1] = bag end
    return list
end

-- A bag slot holding the item, not locked: bag, slot, how many there
local function FindStack(id)
    for _, bag in ipairs(BagIDs()) do
        for slot = 1, (NumSlots and Plain(NumSlots(bag))) or 0 do
            local info = Call(C_Container and C_Container.GetContainerItemInfo, bag, slot)
            if type(info) == "table" and Plain(info.itemID) == id and not Plain(info.isLocked) then
                return bag, slot, Plain(info.stackCount) or 1
            end
        end
    end
end

-- ---------- prices ----------
local function ReadRows(id)
    local rows = {}
    for i = 1, tonumber(Plain(Call(AH.GetNumCommoditySearchResults, id))) or 0 do
        local r = Call(AH.GetCommoditySearchResultInfo, id, i)
        if type(r) == "table" then
            local unit, qty = Plain(r.unitPrice), Plain(r.quantity)
            if unit and qty then
                qty = qty - (Plain(r.numOwnerItems) or 0)
                if qty > 0 then
                    rows[#rows + 1] = unit
                    rows[#rows + 1] = qty
                end
            end
        end
        if #rows >= 400 then break end
    end
    return rows
end

local function Rows(id)
    local p = Prices()[id]
    return p and p.r or {}
end

local function Cheapest(id) return Rows(id)[1] end

-- Looked up on this visit to the auction house (prices from before it are never used to buy or post)
local visitAt = math.huge
local function Fresh()
    for _, id in ipairs(LOOKUPS) do
        local p = Prices()[id]
        if not p or p.at < visitAt or time() - p.at > FRESH then return false end
    end
    return true
end

local function Ago(at)
    local s = time() - (at or 0)
    if s < 90 then return "just now" end
    if s < 5400 then return math.floor(s / 60 + 0.5) .. " min ago" end
    if s < 172800 then return math.floor(s / 3600 + 0.5) .. " h ago" end
    return math.floor(s / 86400 + 0.5) .. " days ago"
end

-- The deposit on one bar (Bronze Bar when left out) for a 24-hour post: the auction house's own sum when it can say
-- (kept), else the last post's, else nothing known
local function DepositEach(id)
    id = id or BRONZE
    local me = Me()
    me.deposits = me.deposits or { [BRONZE] = me.depositEach }
    if AH and AH.CalculateCommodityDeposit then
        local d = tonumber(Plain(Call(AH.CalculateCommodityDeposit, id, DURATION, 100)))
        if d and d > 0 then me.deposits[id] = d / 100 end
    end
    return me.deposits[id] or 0
end

-- What the copper (or tin) you carry cost, for one: an average over what was bought, weighed by what's carried;
-- with none on record, today's cheapest (ore or bar). metal: "copper" | "tin"
local function MetalCost(metal)
    local avg = Me().avg and Me().avg[metal]
    if avg then return avg end
    local ore, bar = metal == "copper" and COPPER_ORE or TIN_ORE, metal == "copper" and COPPER_BAR or TIN_BAR
    local a, b = Cheapest(ore), Cheapest(bar)
    if a and b then return math.min(a, b) end
    return a or b
end

-- What one Bronze Bar you carry cost: its own average (made from what was bought), else half a copper and a tin's
local function BronzeCost()
    local avg = Me().avg and Me().avg.bronze
    if avg then return avg end
    local cu, tin = MetalCost("copper"), MetalCost("tin")
    if cu and tin then return (cu + tin) / 2 end
end

-- The least a bar (Bronze Bar when left out) must sell for to lose nothing: its cost, after the cut, and its deposit
local function Floor(id)
    id = id or BRONZE
    local cost
    if id == BRONZE then cost = BronzeCost() else cost = MetalCost(id == COPPER_BAR and "copper" or "tin") end
    if not cost then return nil end
    return math.ceil(cost / CUT + DepositEach(id))
end

-- What a bar (Bronze Bar when left out) goes up at: the cheapest listed itself (Forever's auction house sells the
-- newest listing first among those at one price: undercutting only gives gold away). Also the cheapest, the floor,
-- and whether the cheapest is under the floor (posting there loses money). With nobody listing it: a quarter over
-- the floor.
local function SellPrice(id)
    id = id or BRONZE
    local lowest, floor = Cheapest(id), Floor(id)
    if not lowest then return floor and math.ceil(floor * 1.25) or nil, nil, floor, false end
    return lowest, lowest, floor, floor ~= nil and lowest < floor
end

-- A purchase or a smelt: the carried average moves. metal "copper" | "tin" | "bronze"; held: how many were carried
-- before; n more at cost (copper) in all
local function Average(metal, held, n, cost)
    local me = Me()
    me.avg = me.avg or {}
    local old = me.avg[metal]
    if not old or held <= 0 then
        me.avg[metal] = cost / n
    else
        me.avg[metal] = (old * held + cost) / (held + n)
    end
end

-- Which windows are open: the auction house, a mailbox, a profession's
local at = { auction = false, mail = false, smelt = false }

-- ---------- the calculator ----------
local function Merge(id1, id2)
    local list = {}
    for _, id in ipairs({ id1, id2 }) do
        local r = Rows(id)
        for i = 1, #r, 2 do list[#list + 1] = { unit = r[i], qty = r[i + 1], id = id } end
    end
    table.sort(list, function(a, b) return a.unit < b.unit end)
    return list
end

-- A round of bars only: ore bought from the cheapest up while one costs under MARGIN of what its bar brings (after
-- the cut and its deposit), smelted and sold as bars. Nil while the bar has no price.
-- -> { round, product, buys = { { id, qty, cost } }, cost, bought, profit, casts, makes, rate, sell, deposit }
local function BarRound(round, ore, bar, budget)
    local sell = Cheapest(bar)
    if not sell then return nil end
    local deposit = DepositEach(bar)
    local value = sell * CUT - deposit
    local cap = FreeSlots() * math.min(Stack(ore), Stack(bar))
    local rows = Rows(ore)
    local n, cost, i, used, most = 0, 0, 1, 0, 0
    while n < cap and rows[i] do
        local unit, qty = rows[i], rows[i + 1]
        if unit > value * MARGIN or cost + unit > budget then break end
        local take = math.min(qty - used, cap - n, math.floor((budget - cost) / unit))
        if take <= 0 then break end
        n, cost, used, most = n + take, cost + take * unit, used + take, unit
        if used >= qty then i, used = i + 2, 0 end
    end
    local profit = n * value - cost
    return { round = round, product = bar, buys = n > 0 and { { id = ore, qty = n, cost = cost, most = most } } or {},
        cost = cost,
        bought = n, profit = profit, casts = n, makes = n, rate = n > 0 and profit / n or 0, sell = sell,
        deposit = deposit }
end

-- What to buy now: { buys = { { id, qty, cost } }, cost, bought (pairs, or bars in a bar round), have (pairs on you),
-- sell (Bronze Bar's), profit, money, round ("bronze" | "copper" | "tin": the most earned a smelt), product (what
-- it sells), casts (smelts it takes), makes (bars it sells), rate (earned a smelt), rounds (each round weighed),
-- barSell, barDeposit (a bar round's) }
local function Plan()
    local plan = { buys = {}, cost = 0, bought = 0, money = Now() }
    local cu = Have(COPPER_ORE) + Have(COPPER_BAR)
    local tin = Have(TIN_ORE) + Have(TIN_BAR)
    plan.have = math.min(cu, tin)
    plan.bronze = Have(BRONZE)
    -- (what bronze really sells for now: the cheapest listed, never the floor)
    plan.sell = Cheapest(BRONZE)
    if not plan.sell then return plan end
    plan.deposit = DepositEach()
    local pairValue = 2 * (plan.sell * CUT - plan.deposit)
    -- (1 gold always stays: deposits to post with, and a little over)
    local budget = math.max(0, plan.money - KEEP)
    local cap = math.floor(FreeSlots() / 2) * math.min(Stack(COPPER_ORE), Stack(COPPER_BAR))
    local cus, tins = Merge(COPPER_ORE, COPPER_BAR), Merge(TIN_ORE, TIN_BAR)
    local spareCu, spareTin = cu - plan.have, tin - plan.have
    local ci, ti = 1, 1
    local taken, order = {}, {}
    local function Take(list, i)
        local e = list[i]
        if not taken[e.id] then
            taken[e.id] = { id = e.id, qty = 0, cost = 0 }
            order[#order + 1] = taken[e.id]
        end
        taken[e.id].qty = taken[e.id].qty + 1
        taken[e.id].cost = taken[e.id].cost + e.unit
        taken[e.id].most = math.max(taken[e.id].most or 0, e.unit)
        e.left = (e.left or e.qty) - 1
        if e.left <= 0 then return i + 1 end
        return i
    end
    -- (a spare copper or tin, one with nothing to pair it with, costs nothing to use, but it could be sold as a bar
    -- instead: what that would bring is weighed against bronze, and isn't spent)
    local function BarValue(bar)
        local sell = Cheapest(bar)
        return sell and math.max(0, sell * CUT - DepositEach(bar)) or 0
    end
    local cuWorth, tinWorth = BarValue(COPPER_BAR), BarValue(TIN_BAR)
    local forgone, stop = 0, nil
    while plan.bought < cap do
        local cuUnit = spareCu > 0 and 0 or (cus[ci] and cus[ci].unit)
        local tinUnit = spareTin > 0 and 0 or (tins[ti] and tins[ti].unit)
        if not (cuUnit and tinUnit) then
            stop = "listings"
            break
        end
        local cost = cuUnit + tinUnit
        local given = (spareCu > 0 and cuWorth or 0) + (spareTin > 0 and tinWorth or 0)
        if cost + given > pairValue * MARGIN then
            stop = "margin"
            break
        end
        if plan.cost + cost > budget then break end
        if spareCu > 0 then spareCu = spareCu - 1 else ci = Take(cus, ci) end
        if spareTin > 0 then spareTin = spareTin - 1 else ti = Take(tins, ti) end
        plan.cost, plan.bought, forgone = plan.cost + cost, plan.bought + 1, forgone + given
    end
    -- (spare bars bronze doesn't pay for at these prices: better sold as they are, so POST offers them)
    -- ({ { id, n } }: no more than the spare, so the bars paired for bronze stay)
    plan.sellBars = {}
    if stop then
        for _, s in ipairs({ { COPPER_BAR, spareCu }, { TIN_BAR, spareTin } }) do
            local n = math.min(s[2], Count(s[1]))
            if n > 0 then plan.sellBars[#plan.sellBars + 1] = { id = s[1], n = n } end
        end
    end
    -- (copper first, then tin)
    table.sort(order, function(a, b)
        local ac = (a.id == COPPER_ORE or a.id == COPPER_BAR) and 0 or 1
        local bc = (b.id == COPPER_ORE or b.id == COPPER_BAR) and 0 or 1
        if ac ~= bc then return ac < bc end
        return a.id < b.id
    end)
    plan.buys = order
    plan.profit = 2 * plan.bought * (plan.sell * CUT - plan.deposit) - plan.cost
    -- (smelts it takes: the ore bought, each a bar, and a bronze a pair)
    local oreCasts = (taken[COPPER_ORE] and taken[COPPER_ORE].qty or 0) + (taken[TIN_ORE] and taken[TIN_ORE].qty or 0)
    local casts = oreCasts + plan.bought
    -- (weighed against the other rounds on what it earns over selling the spare bars it uses)
    local bronze = { round = "bronze", product = BRONZE, buys = order, cost = plan.cost, bought = plan.bought,
        profit = plan.profit, casts = casts, makes = 2 * plan.bought,
        rate = casts > 0 and (plan.profit - forgone) / casts or 0 }
    plan.round, plan.product, plan.casts, plan.makes, plan.rate = "bronze", BRONZE, bronze.casts, bronze.makes,
        bronze.rate
    -- (the other rounds: ore bought, smelted and sold as bars. The one that earns the most a smelt is the plan)
    plan.rounds = { bronze }
    for _, r in ipairs({ { "copper", COPPER_ORE, COPPER_BAR }, { "tin", TIN_ORE, TIN_BAR } }) do
        local other = BarRound(r[1], r[2], r[3], budget)
        if other then plan.rounds[#plan.rounds + 1] = other end
    end
    local best = bronze
    for _, other in ipairs(plan.rounds) do
        if other.bought > 0 and other.profit > 0 and (best.bought == 0 or other.rate > best.rate) then best = other end
    end
    if best ~= bronze then
        plan.round, plan.product, plan.buys, plan.cost = best.round, best.product, best.buys, best.cost
        plan.bought, plan.profit, plan.casts, plan.makes, plan.rate = best.bought, best.profit, best.casts, best.makes,
            best.rate
        plan.barSell, plan.barDeposit = best.sell, best.deposit
    end
    -- (the copper and tin bars you hold in pairs: made into bronze while two Bronze Bars bring more than the two
    -- bars sold as they are. Decided apart from what to buy next: a small buy of ore never stops the bronze)
    plan.pairs = math.min(Count(COPPER_BAR), Count(TIN_BAR))
    plan.pairGain = 2 * (plan.sell * CUT - plan.deposit) - cuWorth - tinWorth
    plan.bronzeHeld = not (Cheapest(COPPER_BAR) and Cheapest(TIN_BAR)) or plan.pairGain > 0
    -- (what the smelting and posting go by until the next look-up: decided on this visit's prices only)
    if Fresh() then Me().round, Me().sellBars, Me().bronzeHeld = plan.round, plan.sellBars, plan.bronzeHeld end
    return plan
end

-- The round the last look-up chose to buy for: "bronze" | "copper" | "tin"
local function Round()
    return Me().round or "bronze"
end

-- The bars you hold in pairs go into bronze (the last look-up's word; yes until one says otherwise)
local function BronzeHeld()
    return Me().bronzeHeld ~= false
end

-- How many of a bar POST may sell: Bronze Bar all of it. A copper or tin bar: none of those paired for bronze; of
-- the rest, all of it in that bar's round, else no more than the spare bronze doesn't pay for (sellBars). All of
-- them when bronze doesn't pay for the pairs either.
local function PostCap(id)
    local total = Count(id)
    if id == BRONZE then return total end
    if not BronzeHeld() then return total end
    local spare = math.max(0, total - math.min(Count(COPPER_BAR), Count(TIN_BAR)))
    if (Round() == "copper" and id == COPPER_BAR) or (Round() == "tin" and id == TIN_BAR) then return spare end
    for _, s in ipairs(Me().sellBars or {}) do
        if type(s) == "table" and s.id == id then return math.min(spare, s.n) end
    end
    return 0
end

-- What POST may sell, in order: Bronze Bar, then copper and tin bars (as many as PostCap says)
local function Posting()
    return { BRONZE, COPPER_BAR, TIN_BAR }
end

local ROUND_NAMES = { bronze = "bronze", copper = "Copper Bar", tin = "Tin Bar" }

-- ---------- your auctions ----------
-- What you have up at the auction house, as it last listed them (asked when it opens and after a post): kept as
-- Me().owned = { at, up (gold if all of it sells, after the cut), sold (sold, the gold coming by mail), items =
-- { [id] = how many up } }. A commodity's price is for one; another item's for the lot.
local function ReadOwned()
    local ok, n = pcall(AH.GetNumOwnedAuctions)
    n = ok and tonumber(Plain(n))
    if not n then return end
    local owned = { at = time(), up = 0, sold = 0, items = {} }
    for i = 1, n do
        local got, a = pcall(AH.GetOwnedAuctionInfo, i)
        if got and type(a) == "table" and a.itemKey then
            local id = Plain(a.itemKey.itemID)
            local qty = math.max(1, tonumber(Plain(a.quantity)) or 1)
            local price = tonumber(Plain(a.buyoutAmount)) or tonumber(Plain(a.bidAmount)) or 0
            if Plain(a.status) == 1 then
                -- (sold: the price is already the whole lot's, the game's own "Incoming Amount")
                owned.sold = owned.sold + price * CUT
            else
                -- (up: a commodity's price is for one, another item's for the lot)
                local lot = (id and Stack(id) > 1) and price * qty or price
                owned.up = owned.up + lot * CUT
                if id then owned.items[id] = (owned.items[id] or 0) + qty end
            end
        end
    end
    Me().owned = owned
end

local function AskOwned()
    if AH.QueryOwnedAuctions then pcall(AH.QueryOwnedAuctions, {}) end
end

local function List(buys)
    local parts = {}
    for _, b in ipairs(buys) do parts[#parts + 1] = b.qty .. " " .. Name(b.id) end
    return table.concat(parts, ", ")
end

-- Unread mail (the game's own little envelope, too small on a phone)
local function NewMail()
    return Plain(Call(HasNewMail)) and true or false
end
ns.NewMail = NewMail

-- How long one smelt takes, as the game says (nil while it doesn't)
local function CastSeconds(spell)
    local info = Call(C_Spell and C_Spell.GetSpellInfo, spell)
    local ms = type(info) == "table" and tonumber(Plain(info.castTime))
    return ms and ms > 0 and ms / 1000 or nil
end

-- The panel's text: short lines, one thing each, "what: number". Kept to what's needed to decide and act.
local MUTED = "|cff9d9d9d"
local HEAD_COLOR = "|cffffd100"

local function Line(lines, label, value)
    lines[#lines + 1] = MUTED .. label .. ":|r " .. value
end

-- The round from here, at the prices just looked up (at the auction house): what to buy, how much smelting, what
-- gets posted, and what the buying costs and brings
local function Preview(plan, lines)
    local got = {}
    for _, b in ipairs(plan.buys) do got[b.id] = (got[b.id] or 0) + b.qty end
    local cuOre = Count(COPPER_ORE) + (got[COPPER_ORE] or 0)
    local tinOre = Count(TIN_ORE) + (got[TIN_ORE] or 0)
    local cuBars = Count(COPPER_BAR) + (got[COPPER_BAR] or 0) + cuOre
    local tinBars = Count(TIN_BAR) + (got[TIN_BAR] or 0) + tinOre
    -- (bronze: every pair in a bronze round; the pairs you hold in a bar round, where bronze pays for them)
    local bronzeSmelts = 0
    if plan.round == "bronze" then
        bronzeSmelts = math.min(cuBars, tinBars)
    elseif plan.bronzeHeld then
        bronzeSmelts = plan.pairs
    end
    -- (posted: all the bronze, the round's bars, and bars better sold as they are)
    local post = { [BRONZE] = Count(BRONZE) + 2 * bronzeSmelts }
    if plan.round ~= "bronze" then post[plan.product] = plan.makes end
    for _, s in ipairs(plan.sellBars or {}) do post[s.id] = (post[s.id] or 0) + s.n end
    if not plan.bronzeHeld and plan.pairs > 0 then
        post[COPPER_BAR] = (post[COPPER_BAR] or 0) + plan.pairs
        post[TIN_BAR] = (post[TIN_BAR] or 0) + plan.pairs
    end
    -- (in the order it's done: buy and what that costs, smelt, post, and what it sells for)
    for _, b in ipairs(plan.buys) do Line(lines, "Buy", b.qty .. " " .. Name(b.id) .. ", " .. Money(b.cost)) end
    if plan.cost > 0 then Line(lines, "Spend", Money(plan.cost)) end
    local smelts, seconds = 0, 0
    for _, s in ipairs({ { cuOre, SMELT_COPPER }, { tinOre, SMELT_TIN }, { bronzeSmelts, SMELT_BRONZE } }) do
        if s[1] > 0 then
            smelts = smelts + s[1]
            local cast = CastSeconds(s[2])
            seconds = seconds and cast and seconds + s[1] * cast or nil
        end
    end
    if smelts > 0 then
        Line(lines, "Smelt", smelts .. (seconds and (", about " .. math.max(1, math.floor(seconds / 60 + 0.5))
            .. " min") or ""))
    end
    local posts = {}
    for _, id in ipairs({ BRONZE, COPPER_BAR, TIN_BAR }) do
        if (post[id] or 0) > 0 then posts[#posts + 1] = post[id] .. " " .. Name(id) end
    end
    if #posts > 0 then Line(lines, "Post", table.concat(posts, ", ")) end
    if plan.cost > 0 then
        local sells = plan.round == "bronze" and 2 * plan.bought * plan.sell * CUT
            or plan.makes * (plan.barSell or 0) * CUT
        Line(lines, "Sell for", Money(sells))
        Line(lines, "Profit", Signed(sells - plan.cost))
    elseif #posts == 0 and smelts == 0 then
        Line(lines, "Buy", "nothing worth it now")
    end
end

-- What's left to smelt on you, and about how long it takes
local function SmeltLeft(lines)
    local smelts, seconds = 0, 0
    local pairs_ = BronzeHeld() and math.min(Count(COPPER_BAR) + Count(COPPER_ORE), Count(TIN_BAR) + Count(TIN_ORE)) or 0
    for _, s in ipairs({ { Count(COPPER_ORE), SMELT_COPPER }, { Count(TIN_ORE), SMELT_TIN }, { pairs_, SMELT_BRONZE } }) do
        if s[1] > 0 then
            smelts = smelts + s[1]
            local cast = CastSeconds(s[2])
            seconds = seconds and cast and seconds + s[1] * cast or nil
        end
    end
    if smelts > 0 then
        Line(lines, "Left", smelts .. " smelts" .. (seconds and (", about " .. math.max(1, math.floor(seconds / 60
            + 0.5)) .. " min") or ""))
    end
end

local function CalcText()
    local me, lines = Me(), {}
    local plan = Plan()
    -- (at the top, wherever you are: the gold the rounds have made, today and in all)
    local day, all = me.days[Today()], me.ledger
    if day or (all.spent or 0) + (all.earned or 0) > 0 then
        day = day or { spent = 0, earned = 0 }
        Line(lines, "Today", Signed(day.earned - day.spent))
        Line(lines, "All time", Signed((all.earned or 0) - (all.spent or 0)))
        lines[#lines + 1] = " "
    end
    -- (at the forge: only the smelting; at the mailbox: only the mail. Prices and buying are for elsewhere. The
    -- auction house comes first, as with the buttons: a forge or mailbox seen before may still seem open)
    if not at.auction and (at.smelt or at.mail) then
        if at.smelt then SmeltLeft(lines) end
        local owned = me.owned
        if at.mail and owned and owned.sold > 0 then Line(lines, "Sold", "|cff8cd98c" .. Money(owned.sold) .. "|r") end
        local bags = {}
        for _, id in ipairs({ COPPER_ORE, COPPER_BAR, TIN_ORE, TIN_BAR, BRONZE }) do
            if Count(id) > 0 then bags[#bags + 1] = Count(id) .. " " .. Name(id) end
        end
        if #bags > 0 then Line(lines, "Bags", table.concat(bags, ", ")) end
        return table.concat(lines, "\n"), plan
    end
    -- (two sections: the round, what to buy, smelt and post and what it earns; then your auctions)
    lines[#lines + 1] = HEAD_COLOR .. "THE ROUND|r"
    if not plan.sell then
        lines[#lines + 1] = "LOOK UP PRICES at the auction house."
    else
        local p = Prices()[BRONZE]
        Line(lines, "Bronze", Money(plan.sell) .. " (" .. Ago(p and p.at)
            .. (at.auction and not Fresh() and ", look up again" or "") .. ")")
        -- (bronze on you that would sell for less than it cost)
        local _, _, floor, under = SellPrice()
        if under and Count(BRONZE) > 0 then
            lines[#lines + 1] = "|cffff7a5cUnder cost: yours need " .. Money(floor) .. "|r"
        end
        if at.auction and Fresh() then
            Preview(plan, lines)
        else
            if plan.pairs > 0 then
                if plan.bronzeHeld then
                    Line(lines, "Smelt", plan.pairs .. " pairs, " .. Signed(plan.pairs * plan.pairGain))
                else
                    Line(lines, "Sell", plan.pairs .. " pairs as bars, " .. Signed(-plan.pairs * plan.pairGain))
                end
            end
            if plan.bought > 0 then
                Line(lines, "Buy", List(plan.buys) .. ", " .. Money(plan.cost))
                Line(lines, "Profit", Signed(plan.profit))
            else
                Line(lines, "Buy", "nothing worth it now")
            end
            for _, s in ipairs(plan.sellBars or {}) do Line(lines, "Sell", s.n .. " " .. Name(s.id) .. " as they are") end
        end
    end
    -- (what you carry: not at the auction house, where the round above says it)
    local bags, mail = {}, {}
    for _, id in ipairs({ COPPER_ORE, COPPER_BAR, TIN_ORE, TIN_BAR, BRONZE }) do
        if Count(id) > 0 then bags[#bags + 1] = Count(id) .. " " .. Name(id) end
        if OnWay(id) > 0 then mail[#mail + 1] = OnWay(id) .. " " .. Name(id) end
    end
    if #bags > 0 and not at.auction then Line(lines, "Bags", table.concat(bags, ", ")) end
    if #mail > 0 then Line(lines, "Mail", table.concat(mail, ", ")) end
    -- (your auctions, after the cut: still up, sold and on its way by mail, and the two together)
    local owned = me.owned
    if owned and (owned.up > 0 or owned.sold > 0) then
        lines[#lines + 1] = " "
        lines[#lines + 1] = HEAD_COLOR .. "YOUR AUCTIONS|r" .. (at.auction and "" or (MUTED .. " (" .. Ago(owned.at)
            .. ")|r"))
        Line(lines, "Listed", Money(owned.up))
        Line(lines, "Sold", "|cff8cd98c" .. Money(owned.sold) .. "|r")
        Line(lines, "Total", Money(owned.up + owned.sold))
    end
    return table.concat(lines, "\n"), plan
end

-- ---------- where you are ----------
local shown = false   -- the panel is asked for (the macro); off at login

-- ---------- looking up prices ----------
local lookup        -- { i, id, sent, waiting } while looking up
local blocked = false -- (the game refused a look-up without a press: each press then sends the next)
local Update        -- (below)
local Aside         -- (below: the other addons stand aside)

local SendLookup

-- Asked again once the auction house is ready (it drops questions sent too fast)
local function Retry(l)
    l.id, l.ready = nil, true
    After(2, function() if lookup == l and l.ready then l.ready = nil; SendLookup() end end)
end

local function Got(id)
    if not lookup or lookup.id ~= id then return end
    Prices()[id] = { at = time(), r = ReadRows(id) }
    lookup.i, lookup.id, lookup.tries = lookup.i + 1, nil, 0
    if not (lookup.list or LOOKUPS)[lookup.i] then
        lookup = nil
        Say("prices are in.")
    elseif blocked then
        lookup.waiting = true
    else
        local mine = lookup
        After(0.4, function() if lookup == mine then SendLookup() end end)
    end
    Update()
end

SendLookup = function()
    local l = lookup
    if not l then return end
    local id = (l.list or LOOKUPS)[l.i]
    if not id then
        lookup = nil
        return Update()
    end
    l.waiting, l.ready = false, nil
    if AH.IsThrottledMessageSystemReady and not Plain(Call(AH.IsThrottledMessageSystemReady)) then
        Retry(l)
        return Update()
    end
    local key = Call(AH.MakeItemKey, id)
    if not key or not pcall(AH.SendSearchQuery, key, SORT, false) then
        l.waiting = true
        Say("the auction house is busy: press again in a moment.")
        return Update()
    end
    l.id, l.sent = id, GetTime()
    local sent = l.sent
    After(5, function()
        -- (no answer: the list the game still holds may be from an earlier search, so it is never taken; asked
        -- again, and after three tries a press asks)
        if lookup == l and l.id == id and l.sent == sent then
            l.tries = (l.tries or 0) + 1
            if l.tries >= 3 then
                l.id, l.waiting = nil, true
                Say("no answer from the auction house: press to ask again.")
                return Update()
            end
            Retry(l)
        end
    end)
    Update()
end

-- list: the items to look up (all five when left out)
local function StartLookup(list)
    if not at.auction then return end
    lookup = { i = 1, list = list }
    SendLookup()
end

-- The whole auction house for Quiet Auctions, once a login: at the first visit where its full scan is allowed
-- (one every 15 minutes, whichever character asked last). It doesn't hold up the look-ups here.
local fullScanned = false
local function FullScanOnce()
    local qa = QuietAuctionsAPI
    if fullScanned or not at.auction or not (qa and qa.FullScanIfReady) then return end
    local ok, started = pcall(qa.FullScanIfReady)
    if ok and started then fullScanned = true end
end

-- ---------- buying ----------
local buy -- { id, qty, expected, step = "quoting" | "confirm" | "buying", unit, total, at, money }

local function ResetBuy(msg)
    if buy and (buy.step == "confirm" or buy.step == "quoting") then pcall(AH.CancelCommoditiesPurchase) end
    buy = nil
    if msg then Say(msg) end
    Update()
end

-- The listings bought are gone from those remembered
local function Consume(id, qty)
    local r = Rows(id)
    while qty > 0 and #r >= 2 do
        local take = math.min(qty, r[2])
        r[2], qty = r[2] - take, qty - take
        if r[2] <= 0 then
            table.remove(r, 1)
            table.remove(r, 1)
        end
    end
end

local function Spent()
    return buy and buy.money and math.max(0, buy.money - Now()) or 0
end

local function BuyDone()
    local b = buy
    if not b or b.step ~= "buying" then return end
    buy = nil
    local spent = Spent()
    if spent <= 0 then spent = b.total end
    -- (booked as the gold goes: PurseMoved)
    -- (what the copper or tin carried cost moves, counting what was carried before this)
    local metal = (b.id == COPPER_ORE or b.id == COPPER_BAR) and "copper" or "tin"
    local held = metal == "copper" and Have(COPPER_ORE) + Have(COPPER_BAR) or Have(TIN_ORE) + Have(TIN_BAR)
    Average(metal, held, b.qty, spent)
    Me().last[metal] = spent / b.qty
    -- (on its way: the kit notes the purchase, QuietKit.Stock.Bought)
    Consume(b.id, b.qty)
    Say("bought " .. b.qty .. " " .. Name(b.id) .. " for " .. Money(spent) .. ": it comes by mail.")
    Update()
end

local function Quote(b)
    local stack = Stack(b.id)
    if stack <= 1 then return Say(Name(b.id) .. " doesn't stack: not bought.") end
    buy = { id = b.id, qty = b.qty, expected = b.cost, step = "quoting", at = GetTime() }
    local mine = buy
    if not pcall(AH.StartCommoditiesPurchase, b.id, b.qty) then return ResetBuy("the auction house wouldn't give a price.") end
    After(8, function()
        if buy == mine and buy.step == "quoting" then ResetBuy("no price came: press again.") end
    end)
    Update()
end

local function OnQuote(unit, total)
    if not buy or buy.step ~= "quoting" then return end
    unit, total = tonumber(Plain(unit)) or 0, tonumber(Plain(total)) or 0
    local qty, expected = buy.qty, buy.expected or 0
    local sound = unit > 0 and total > 0 and math.abs(total - unit * qty) <= qty
        and math.abs(total - expected) <= expected * MATCH + qty
    if not sound then
        return ResetBuy("the price (" .. Money(total) .. ") didn't match the listings (" .. Money(expected)
            .. "): nothing bought. LOOK UP PRICES again.")
    end
    buy.step, buy.unit, buy.total, buy.at = "confirm", unit, total, GetTime()
    Update()
end

local function Pay()
    local b = buy
    local left = Call(AH.GetQuoteDurationRemaining)
    if type(left) == "number" and left <= 0 then
        return Quote({ id = b.id, qty = b.qty, cost = b.expected })
    end
    if b.total > Now() - KEEP then return ResetBuy("not enough gold for that.") end
    b.step, b.at, b.money = "buying", GetTime(), Now()
    Owe(b.total)
    if not pcall(AH.ConfirmCommoditiesPurchase, b.id, b.qty) then return ResetBuy("the purchase didn't go through.") end
    After(15, function()
        if buy == b and b.step == "buying" then
            if Spent() > 0 then BuyDone() else ResetBuy("no answer from the auction house: nothing bought.") end
        end
    end)
    Update()
end

local function AuctionPress()
    if lookup then
        if lookup.waiting then SendLookup() end
        return
    end
    if buy then
        if buy.step == "confirm" then return Pay() end
        if GetTime() - buy.at < 15 then return end
        ResetBuy()
    end
    if not Fresh() then return StartLookup() end
    local plan = Plan()
    if not plan.buys[1] then return StartLookup() end
    Quote(plan.buys[1])
end

-- ---------- posting ----------
local post -- { id, bag, slot, count, stack, unit, step = "posting" | "confirm", at, before, money }
local single = false -- (the auction house wouldn't take them all in one post: a stack a press)
local HOLD_WAIT = 10 -- seconds a second press may post under cost
local holdAt         -- (when POST was held for being under cost)

local function PostDone()
    local p = post
    post = nil
    After(1, function()
        -- (what a bar's deposit really was, for the sums next time; booked as the gold goes: PurseMoved)
        local deposit = p.money - Now()
        if post == nil and deposit > 0 and p.count > 0 then
            local me = Me()
            me.deposits = me.deposits or {}
            me.deposits[p.id] = deposit / p.count
        end
    end)
    Me().posted = Me().posted or {}
    Me().posted[p.id] = time()
    After(1.5, AskOwned)
    Say("posted " .. p.count .. " " .. Name(p.id) .. " at " .. Money(p.unit) .. " each.")
    Update()
end

local function PostFailed(why)
    local p = post
    post = nil
    if p and not single and p.count > (p.stack or p.count) then
        single = true
        Say("the auction house wouldn't take them all in one post: a stack a press from now.")
    else
        Say(why)
    end
    Update()
end

local function SendPost(confirm)
    local p = post
    local location = ItemLocation:CreateFromBagAndSlot(p.bag, p.slot)
    local fn = confirm and AH.ConfirmPostCommodity or AH.PostCommodity
    -- (the deposit is a share of what a vendor pays for them: the whole of that is the most it can be)
    if not confirm or GetTime() > owedUntil then Owe(p.count * VendorEach(p.id)) end
    if not (fn and pcall(fn, location, DURATION, p.count, p.unit)) then
        post = nil
        Say("the auction house wouldn't take that post.")
        return Update()
    end
    p.step, p.at = "posting", GetTime()
    -- (posted once the bars leave your bags: the auction house's own answer doesn't always come)
    local function Check()
        if post ~= p or p.step ~= "posting" then return end
        if Count(p.id) <= p.before - p.count then return PostDone() end
        if GetTime() - p.at >= 15 then return PostFailed("no answer to the post, and nothing left your bags.") end
        After(0.5, Check)
    end
    After(0.5, Check)
    Update()
end

-- What POST posts next: the first of Posting() on you (Bronze Bar, then a bar round's bar); nil with none
local function ToPost()
    for _, id in ipairs(Posting()) do
        if PostCap(id) > 0 then return id end
    end
end

local function PostPress()
    if post then
        if post.step == "confirm" then SendPost(true) end
        return
    end
    if lookup or buy then return end
    local id = ToPost()
    if not id then return end
    local total = PostCap(id)
    if not Fresh() then return StartLookup() end
    local bp = Prices()[id]
    if time() - bp.at > BRONZE_FRESH then
        Say("checking what " .. Name(id) .. " sells for right now; press POST again when it's in.")
        return StartLookup({ id })
    end
    -- (the game's newest list for it, when a later answer came in: the auction house's own window, say)
    local live = ReadRows(id)
    if #live > 0 then bp.r = live end
    local unit, _, floor, under = SellPrice(id)
    if not unit then return Say("no price for " .. Name(id) .. ": LOOK UP PRICES first.") end
    -- (under what yours cost: held, unless pressed again within a few seconds to post at a loss)
    if under and not (holdAt and GetTime() - holdAt <= HOLD_WAIT) then
        holdAt = GetTime()
        Say(Name(id) .. " sells for " .. Money(unit) .. ", under the " .. Money(floor) .. " yours need: held. Press "
            .. "POST again within " .. HOLD_WAIT .. " seconds to post at a loss anyway.")
        After(HOLD_WAIT + 0.1, Update)
        return Update()
    end
    holdAt = nil
    local bag, slot, stack = FindStack(id)
    if not bag then return Say("couldn't find the " .. Name(id) .. " in your bags (still locked?): press again.") end
    post = { id = id, bag = bag, slot = slot, stack = stack, count = single and math.min(stack, total) or total,
        unit = unit, before = Count(id), money = Now(), at = GetTime() }
    SendPost(false)
end

-- ---------- smelting ----------
local smelt -- { id, name, product, want, made, started, casting, spell }

local function Learned(id)
    local info = Call(C_TradeSkillUI and C_TradeSkillUI.GetRecipeInfo, id)
    return type(info) == "table" and Plain(info.learned) ~= false and Plain(info.name) ~= nil
end

-- What a press smelts next: copper, then tin, then bronze (the pairs on you, while bronze pays more than selling
-- the bars as they are: BronzeHeld)
local function NextSmelt()
    local steps = {
        { id = SMELT_COPPER, n = Count(COPPER_ORE), name = "COPPER", product = "Copper Bar" },
        { id = SMELT_TIN, n = Count(TIN_ORE), name = "TIN", product = "Tin Bar" },
    }
    if BronzeHeld() then
        steps[3] = { id = SMELT_BRONZE, n = math.min(Count(COPPER_BAR), Count(TIN_BAR)), name = "BRONZE",
            product = "Bronze Bar" }
    end
    local list = {}
    for _, s in ipairs(steps) do
        if s.n > 0 and Learned(s.id) then list[#list + 1] = s end
    end
    return list
end

local function Missing(id)
    local reqs = Call(C_TradeSkillUI and C_TradeSkillUI.GetRecipeRequirements, id)
    for _, req in ipairs(type(reqs) == "table" and reqs or {}) do
        if Plain(req.met) == false then return Plain(req.name) or "something" end
    end
end

local function SmeltFinish(why)
    local s = smelt
    if not s then return end
    smelt = nil
    if s.made > 0 then Say("smelted " .. s.made .. " " .. s.product .. (why and ("; stopped: " .. why) or "") .. ".")
    elseif why then Say("stopped: " .. why .. ".") end
    After(0.5, Update)
    Update()
end

local function CheckIdle(s)
    After(1.5, function()
        if smelt == s and not s.casting then SmeltFinish(nil) end
    end)
end

local function SmeltPress()
    if smelt then
        Call(C_TradeSkillUI.StopRecipeRepeat)
        if not smelt.casting then SmeltFinish("pressed") else CheckIdle(smelt) end
        return
    end
    if InCombatLockdown() then return end
    local s = NextSmelt()[1]
    if not s then return end
    local missing = Missing(s.id)
    if missing then return Say(s.product .. " needs " .. missing .. ".") end
    smelt = { id = s.id, product = s.product, want = s.n, made = 0, bronzeHeld = Count(BRONZE) }
    local mine = smelt
    if not pcall(C_TradeSkillUI.CraftRecipe, s.id, s.n) then
        smelt = nil
        return Say("the game wouldn't smelt " .. s.product .. ".")
    end
    After(3, function()
        if smelt == mine and not mine.started then SmeltFinish("it didn't start") end
    end)
    Update()
end

-- ---------- the mailbox ----------
local collecting -- { money, earned, items, skip = {}, lastWhat, lastState, strikes }
local ATTACHMENTS = ATTACHMENTS_MAX_RECEIVE or 16

local function CommandPending()
    return C_Mail and C_Mail.IsCommandPending and Plain(Call(C_Mail.IsCommandPending)) or false
end

local function InboxState(n)
    local items, money = 0, 0
    for i = 1, n do
        local _, _, _, _, m, _, _, k = GetInboxHeaderInfo(i)
        items, money = items + (k or 0), money + (m or 0)
    end
    return n .. ":" .. items .. ":" .. money
end

local function StopCollect(why)
    local c = collecting
    collecting = nil
    if c then
        Say("took " .. Money(c.money) .. " (" .. Money(c.earned) .. " from bronze) and " .. c.items .. " items. "
            .. (why or ""))
    end
    Update()
end

local function CollectStep()
    local c = collecting
    if not c then return end
    if not at.mail then return StopCollect("The mailbox closed.") end
    if CommandPending() then return After(0.5, CollectStep) end
    local n, total = GetInboxNumItems()
    n = n or 0
    local state = InboxState(n)
    if c.lastWhat and state == c.lastState then
        c.strikes = c.strikes + 1
        if c.strikes >= 4 then
            c.skip[c.lastWhat], c.strikes = true, 0
        end
    else
        c.strikes = 0
    end
    c.lastState = state
    for i = 1, n do
        local _, _, sender, subject, money, cod, _, itemCount = GetInboxHeaderInfo(i)
        local mail = tostring(sender) .. "|" .. tostring(subject)
        if (cod or 0) == 0 then
            if (money or 0) > 0 and not c.skip[mail .. "|money"] then
                -- (what bronze brought is booked as the gold is taken, by whatever takes it: BookSale)
                if c.strikes == 0 then c.money = c.money + money end
                c.lastWhat = mail .. "|money"
                TakeInboxMoney(i)
                return After(0.5, CollectStep)
            end
            for a = 1, ((itemCount or 0) > 0 and ATTACHMENTS or 0) do
                local name, _, _, count = GetInboxItem(i, a)
                local what = mail .. "|" .. tostring(name)
                if name and not c.skip[what] then
                    if FreeSlots() == 0 then return StopCollect("Your bags are full.") end
                    if c.strikes == 0 then c.items = c.items + (count or 1) end
                    c.lastWhat = what
                    TakeInboxItem(i, a)
                    return After(0.5, CollectStep)
                end
            end
        end
    end
    StopCollect((total or 0) > n and "More mail is waiting: close the mailbox and open it again." or "The mail is empty.")
end

-- Earned: the gold of a "Bronze Bar" sale, booked when it's taken from the mail, whether by TAKE ALL MAIL, the
-- game's own window or another addon. A take that doesn't go through is tried again on the same mail: booked once
-- until the inbox changes.
local taken, inbox = {}, {}
local function Header(i)
    local ok, _, _, sender, subject, money = pcall(GetInboxHeaderInfo, i)
    if not ok then return end
    return Plain(sender), Plain(subject), tonumber(Plain(money)) or 0
end

-- (the inbox as it was before a take: should the game already show the gold gone, what it was is still known)
local function SnapInbox()
    wipe(taken)
    wipe(inbox)
    local ok, n = pcall(GetInboxNumItems)
    for i = 1, (ok and tonumber(Plain(n))) or 0 do
        local sender, subject, money = Header(i)
        inbox[i] = { sender = sender, subject = subject, money = money }
    end
end

local function BookSale(i)
    local sender, subject, money = Header(i)
    local was = inbox[i]
    if (money or 0) <= 0 and was then sender, subject, money = was.sender, was.subject, was.money end
    money = money or 0
    if money <= 0 or type(subject) ~= "string" then return end
    -- (Bronze Bar's sales, and a bar's while this panel has posted that bar in the last two days: a bar posted
    -- another way isn't the round's)
    local ours = subject:find(Name(BRONZE), 1, true)
    for _, bar in ipairs({ COPPER_BAR, TIN_BAR }) do
        local at = Me().posted and Me().posted[bar]
        if at and time() - at < 2 * 86400 and subject:find(Name(bar), 1, true) then ours = true end
    end
    if not ours then return end
    local key = tostring(Plain(sender)) .. "|" .. subject .. "|" .. money .. "|" .. tostring(i)
    if taken[key] then return end
    taken[key] = true
    Book("earned", money)
    if collecting then collecting.earned = collecting.earned + money end
end
pcall(hooksecurefunc, "TakeInboxMoney", BookSale)
pcall(hooksecurefunc, "AutoLootMailItem", BookSale)

local function MailCounts()
    local ok, n = pcall(GetInboxNumItems)
    local mails, money = 0, 0
    for i = 1, (ok and n) or 0 do
        local _, _, _, _, m, cod, _, k = GetInboxHeaderInfo(i)
        if (cod or 0) == 0 and ((m or 0) > 0 or (k or 0) > 0) then mails, money = mails + 1, money + (m or 0) end
    end
    return mails, money
end

local function MailPress()
    if collecting then return StopCollect("Stopped.") end
    collecting = { money = 0, earned = 0, items = 0, skip = {}, strikes = 0 }
    CollectStep()
end

-- ---------- the panel ----------
local panel = CreateFrame("Frame", "QuietBronzePanel", UIParent)
panel:SetSize(W + 2 * PAD, 200)
panel:SetFrameStrata("MEDIUM")
panel:SetClampedToScreen(true)
panel:SetMovable(true)
if panel.SetIgnoreParentAlpha then panel:SetIgnoreParentAlpha(true) end
panel:Hide()
UI.Panel(panel)

local head = CreateFrame("Frame", nil, panel)
head:SetPoint("TOPLEFT")
head:SetPoint("TOPRIGHT")
head:SetHeight(HEAD)
head:EnableMouse(true)
head:RegisterForDrag("LeftButton")
local headText = head:CreateFontString(nil, "ARTWORK", "GameFontNormalSmall")
headText:SetPoint("LEFT", PAD, 0)
headText:SetText("QUIET BRONZE")
headText:SetTextColor(C.accent[1], C.accent[2], C.accent[3])
local headHint = head:CreateFontString(nil, "ARTWORK", "GameFontDisableSmall")
headHint:SetPoint("RIGHT", -PAD, 0)
headHint:SetText("drag here to move")

local calc = panel:CreateFontString(nil, "ARTWORK", "GameFontHighlight")
calc:SetPoint("TOPLEFT", PAD, -HEAD - 2)
calc:SetWidth(W)
calc:SetJustifyH("LEFT")
calc:SetJustifyV("TOP")
calc:SetWordWrap(true)
calc:SetTextColor(C.text[1], C.text[2], C.text[3])

-- A big button: { title, sub }; secure: the game's own action (Smelting), set by attributes
local function BigButton(secure)
    local b
    if secure then
        b = CreateFrame("Button", "QuietBronzeSmeltingButton", panel, "SecureActionButtonTemplate,SecureHandlerBaseTemplate")
        b:RegisterForClicks("LeftButtonDown", "LeftButtonUp")
        SecureHandlerWrapScript(b, "OnClick", b, [[
            if not down ~= not self:GetAttribute("qb-keydown") then return false end
        ]])
    else
        b = CreateFrame("Button", nil, panel)
        b:RegisterForClicks("LeftButtonUp")
    end
    b:SetSize(W, H)
    b.bg = b:CreateTexture(nil, "BACKGROUND")
    b.bg:SetAllPoints()
    UI.Border(b, { C.accent[1], C.accent[2], C.accent[3], 0.55 })
    local hover = b:CreateTexture(nil, "HIGHLIGHT")
    hover:SetAllPoints()
    hover:SetColorTexture(1, 1, 1, 0.08)
    b.title = b:CreateFontString(nil, "ARTWORK", "GameFontNormalHuge")
    b.title:SetPoint("TOP", 0, -12)
    b.title:SetWidth(W - 12)
    b.title:SetWordWrap(false)
    b.sub = b:CreateFontString(nil, "ARTWORK", "GameFontHighlight")
    b.sub:SetPoint("TOP", b.title, "BOTTOM", 0, -4)
    b.sub:SetWidth(W - 16)
    b.sub:SetMaxLines(2)
    b.sub:SetWordWrap(true)
    b:Hide()
    return b
end

-- title, line under it, whether a press does anything, and a colour for STOP / PAY
local function Dress(b, title, sub, enabled, tone)
    local c = not enabled and C.muted or tone == "warn" and C.warn or tone == "good" and C.good or C.accent
    b.title:SetText(title)
    b.title:SetTextColor(c[1], c[2], c[3])
    b.sub:SetText(sub or "")
    local sc = enabled and C.text or C.muted
    b.sub:SetTextColor(sc[1], sc[2], sc[3])
    b.bg:SetColorTexture(c[1], c[2], c[3], enabled and 0.18 or 0.05)
    b:SetEnabled(enabled and true or false)
end

local first = BigButton(false)
local second = BigButton(false)
local smelting = BigButton(true)
smelting:SetAttribute("type", "spell")
smelting:SetAttribute("spell", "Smelting")
Dress(smelting, "OPEN SMELTING", "", true)

-- ---------- reaching a mailbox or an auctioneer ----------
-- Close enough, the game soft-targets the mailbox (or the auctioneer). Then OPEN MAILBOX shows, and while it does the
-- left button in the world is the game's Interact with Target: a tap on the button (it lets taps through) or
-- anywhere in the world opens it. Soft targeting is put on for the mouse while the panel is shown, and back after.
-- Out of combat only.
local reach = BigButton(false)
reach:EnableMouse(false)
local reachKind -- "mail" | "auction" | nil
local reachOwner = CreateFrame("Frame")
local reachBound = false
local GetCVar = (C_CVar and C_CVar.GetCVar) or GetCVar
local SetCVar = (C_CVar and C_CVar.SetCVar) or SetCVar

local function ReachBind(on)
    if InCombatLockdown() or on == reachBound then return end
    if on then
        SetOverrideBinding(reachOwner, true, "BUTTON1", "INTERACTTARGET")
    else
        ClearOverrideBindings(reachOwner)
    end
    reachBound = on
end

-- Soft targeting for the mouse while shown; what it was, back after (kept over a reload or a crash)
local function Soft(on)
    if InCombatLockdown() then return end
    local db = DB()
    if on then
        local was = GetCVar("SoftTargetInteract")
        if was and was ~= "3" then
            db.softWas = db.softWas or was
            SetCVar("SoftTargetInteract", "3")
        end
    elseif db.softWas then
        SetCVar("SoftTargetInteract", db.softWas)
        db.softWas = nil
    end
end

local function Kind(name)
    if type(name) ~= "string" then return nil end
    if name == "Mailbox" then return "mail" end
    if name:find("Auctioneer", 1, true) then return "auction" end
end

-- The mailbox or auctioneer the game would interact with now: the one it soft-targets, else your own target if it's
-- an auctioneer within reach
local function SoftKind()
    if at.mail or at.auction then return nil end
    local kind = Kind(Plain(Call(UnitName, "softinteract")))
    if kind then return kind end
    if Kind(Plain(Call(UnitName, "target"))) == "auction" and Plain(Call(CheckInteractDistance, "target", 3)) then
        return "auction"
    end
end

-- Which windows are really open (their "closed" events don't always come on Forever: walking away from a
-- mailbox can leave it seeming open): the game's own frames, where they're loaded, else what the events said
-- (a window's open event can come a moment before its frame shows: a second's grace before it counts as shut)
local openedAt = { mail = 0, auction = 0, smelt = 0 }
ns.Opened = function(kind) openedAt[kind] = GetTime() end

local function Open(frame, was, kind)
    if not (frame and frame.IsShown) then return was end
    if frame:IsShown() then return true end
    if was and GetTime() - openedAt[kind] < 1 then return true end
    return false
end

local function Look()
    local mail = Open(_G.MailFrame, at.mail, "mail")
    local auction = Open(_G.AuctionHouseFrame, at.auction, "auction")
    local trade = _G.ProfessionsFrame or _G.TradeSkillFrame
    local smeltOpen = Open(trade, at.smelt, "smelt")
    if auction and not at.auction and visitAt == math.huge then visitAt = time() end
    local changed = mail ~= at.mail or auction ~= at.auction or smeltOpen ~= at.smelt
    if at.mail and not mail then
        -- (the window went without the game closing the mailbox: closed now, so it opens again next time)
        pcall(CloseMail)
        if collecting then
            at.mail = false
            StopCollect("The mailbox closed.")
        end
    end
    if at.auction and not auction then lookup, buy, post, visitAt = nil, nil, nil, math.huge end
    if at.smelt and not smeltOpen and smelt then SmeltFinish("the window closed") end
    at.mail, at.auction, at.smelt = mail, auction, smeltOpen
    return changed
end

local poll = CreateFrame("Frame")
local since = 0
poll:SetScript("OnUpdate", function(_, elapsed)
    since = since + elapsed
    if since < 0.25 then return end
    since = 0
    if not shown then return end
    local changed = Look()
    local kind = SoftKind()
    if kind ~= reachKind or changed then
        reachKind = kind
        Update()
    end
end)

first:SetScript("OnClick", function()
    -- (the same order as Update's: what the button says is what it does)
    if at.auction then AuctionPress()
    elseif at.smelt and (smelt or Learned(SMELT_COPPER)) then SmeltPress()
    elseif at.mail then MailPress() end
end)
second:SetScript("OnClick", function()
    if at.auction then PostPress() end
end)

-- ---------- what each button says ----------
local function AuctionLabel(plan)
    if lookup then
        local n = #(lookup.list or LOOKUPS)
        if lookup.waiting then return "LOOK UP NEXT PRICE", (lookup.i - 1) .. " of " .. n .. " looked up", true end
        return "LOOKING UP PRICES", (lookup.i - 1) .. " of " .. n .. " done", false
    end
    if buy then
        if buy.step == "confirm" then
            return "PAY " .. Money(buy.total), "for " .. buy.qty .. " " .. Name(buy.id) .. " (" .. Money(buy.unit)
                .. " each)", true, "good"
        end
        return buy.step == "buying" and "BUYING..." or "ASKING THE PRICE...", buy.qty .. " " .. Name(buy.id), false
    end
    if not Fresh() then return "LOOK UP PRICES", "copper, tin and bronze, now", true end
    local b = plan.buys[1]
    if not b then return "NOTHING TO BUY", "at these prices; press to look again", true end
    local more = #plan.buys - 1
    return "BUY " .. b.qty .. " " .. Name(b.id):upper(), "about " .. Money(b.cost)
        .. (more > 0 and ("; then " .. more .. " more to buy") or "; then the mailbox"), true
end

local function PostLabel()
    if post then
        if post.step == "confirm" then
            return "CONFIRM POST", "the auction house asks: " .. post.count .. " " .. Name(post.id), true, "good"
        end
        return "POSTING...", post.count .. " " .. Name(post.id) .. " at " .. Money(post.unit) .. " each", false
    end
    local id = ToPost()
    if not id then return nil end
    local total = PostCap(id)
    local word = id == BRONZE and "BRONZE" or Name(id):upper()
    if not Fresh() then return "POST " .. total .. " " .. word, "press to look up its price first", not (lookup or buy) end
    if time() - Prices()[id].at > BRONZE_FRESH then
        return "POST " .. total .. " " .. word, "press to check its price right now first", not (lookup or buy)
    end
    local unit, lowest, floor, under = SellPrice(id)
    if not unit then return "POST " .. total .. " " .. word, "no price for it yet", false end
    local count = single and math.min(total, select(3, FindStack(id)) or total) or total
    if under then
        if holdAt and GetTime() - holdAt <= HOLD_WAIT then
            return "POST AT A LOSS?", count .. " at " .. Money(unit) .. ", under the " .. Money(floor)
                .. " yours need: press to post anyway", not (lookup or buy), "warn"
        end
        return "HOLD: UNDER COST", "cheapest " .. Money(unit) .. ", yours need " .. Money(floor) .. " to break even",
            not (lookup or buy), "warn"
    end
    return "POST " .. count .. " " .. word, "at " .. Money(unit) .. " each"
        .. (lowest and " (the cheapest listed)" or " (nobody lists it)"), not (lookup or buy)
end

local function SmeltLabel()
    if smelt then
        return "STOP", smelt.product .. ": " .. smelt.made .. " of " .. smelt.want .. " smelted", true, "warn"
    end
    local list = NextSmelt()
    local s = list[1]
    if not s then
        if not BronzeHeld() and Count(COPPER_BAR) > 0 and Count(TIN_BAR) > 0 then
            return "NOTHING TO SMELT", "your bars sell for more as they are: POST them", false
        end
        return "NOTHING TO SMELT", "no copper, tin or both bars on you", false
    end
    local missing = Missing(s.id)
    if missing then return "NEEDS A " .. missing:upper(), "smelt " .. s.n .. " " .. s.name:lower() .. " there", false end
    local rest = {}
    for i = 2, #list do rest[#rest + 1] = list[i].name:lower() end
    return "SMELT " .. s.n .. " " .. s.name, #rest > 0 and ("then " .. table.concat(rest, ", ")) or "the last kind", true
end

local function MailLabel()
    if collecting then return "STOP", "taken " .. Money(collecting.money) .. " and " .. collecting.items .. " items", true, "warn" end
    local mails, money = MailCounts()
    if mails == 0 then return "MAIL IS EMPTY", "nothing to take", false end
    return "TAKE ALL MAIL", mails .. " mail" .. (mails > 1 and "s" or "") .. (money > 0 and (", " .. Money(money)) or ""), true
end

local function Smeltable()
    return Count(COPPER_ORE) > 0 or Count(TIN_ORE) > 0
        or (BronzeHeld() and Count(COPPER_BAR) > 0 and Count(TIN_BAR) > 0)
end

-- ---------- size and place ----------
local function ClampScale(s) return math.max(MIN_SCALE, math.min(MAX_SCALE, tonumber(s) or 1)) end

local function ScaleAboutCenter(f, s)
    local x, y = f:GetCenter()
    local old = f:GetEffectiveScale()
    f:SetScale(s)
    if not x then return nil end
    local k = old / f:GetEffectiveScale()
    local ux, uy = UIParent:GetCenter()
    local uk = UIParent:GetEffectiveScale() / f:GetEffectiveScale()
    local dx, dy = x * k - ux * uk, y * k - uy * uk
    f:ClearAllPoints()
    f:SetPoint("CENTER", UIParent, "CENTER", dx, dy)
    return dx, dy
end

local function SavePlace()
    local x, y = panel:GetCenter()
    if not x then return end
    local ux, uy = UIParent:GetCenter()
    local uk = UIParent:GetEffectiveScale() / panel:GetEffectiveScale()
    Me().at = { x - ux * uk, y - uy * uk }
end

local function Place()
    panel:SetScale(ClampScale(Me().scale))
    panel:ClearAllPoints()
    local p = Me().at
    if type(p) == "table" and p[1] then
        panel:SetPoint("CENTER", UIParent, "CENTER", p[1], p[2])
    else
        panel:SetPoint("RIGHT", UIParent, "RIGHT", -40, 0)
    end
end

function ns.SetScale(s)
    if InCombatLockdown() then return end
    s = ClampScale(s)
    Me().scale = s ~= 1 and s or nil
    if ScaleAboutCenter(panel, s) then SavePlace() end
end
function ns.Scale() return ClampScale(Me().scale) end

head:SetScript("OnDragStart", function()
    if not InCombatLockdown() then panel:StartMoving() end
end)
head:SetScript("OnDragStop", function()
    panel:StopMovingOrSizing()
    if panel.SetUserPlaced then panel:SetUserPlaced(false) end
    SavePlace()
end)

local grip = CreateFrame("Button", nil, panel)
grip:SetSize(16, 16)
grip:SetPoint("BOTTOMRIGHT", -2, 2)
grip:SetFrameLevel(panel:GetFrameLevel() + 10)
grip:SetNormalTexture("Interface\\ChatFrame\\UI-ChatIM-SizeGrabber-Up")
grip:SetHighlightTexture("Interface\\ChatFrame\\UI-ChatIM-SizeGrabber-Highlight")
grip:SetPushedTexture("Interface\\ChatFrame\\UI-ChatIM-SizeGrabber-Down")
grip:SetScript("OnMouseDown", function(self)
    local cx, cy = panel:GetCenter()
    if not cx or InCombatLockdown() then return end
    local es = panel:GetEffectiveScale()
    local mx, my = GetCursorPosition()
    self.cx, self.cy, self.s0 = cx * es, cy * es, panel:GetScale()
    self.d0 = math.max(8, math.sqrt((mx - self.cx) ^ 2 + (my - self.cy) ^ 2))
    self:SetScript("OnUpdate", function()
        if InCombatLockdown() then return end
        local x, y = GetCursorPosition()
        ScaleAboutCenter(panel, ClampScale(self.s0 * math.sqrt((x - self.cx) ^ 2 + (y - self.cy) ^ 2) / self.d0))
    end)
end)
grip:SetScript("OnMouseUp", function(self)
    if not self:GetScript("OnUpdate") then return end
    self:SetScript("OnUpdate", nil)
    ns.SetScale(panel:GetScale())
    if QuietKit.Refresh then pcall(QuietKit.Refresh, "quietbronze") end
end)

-- ---------- drawing it ----------
local pendingLayout = false

local function KeyDown()
    local get = (C_CVar and C_CVar.GetCVar) or GetCVar
    return not get or get("ActionButtonUseKeyDown") ~= "0"
end

Update = function()
    local fight = InCombatLockdown()
    if not shown then
        if fight then pendingLayout = true else panel:Hide() end
        ReachBind(false)
        return
    end
    local text, plan = CalcText()
    calc:SetText(text)
    -- (the top strip: YOU HAVE MAIL in green while there's unread mail, else how to move it)
    if NewMail() and not at.mail then
        headHint:SetFontObject("GameFontNormal")
        headHint:SetText("YOU HAVE MAIL")
        headHint:SetTextColor(C.good[1], C.good[2], C.good[3])
    else
        headHint:SetFontObject("GameFontDisableSmall")
        headHint:SetText("drag here to move")
        headHint:SetTextColor(C.muted[1], C.muted[2], C.muted[3])
    end
    if not fight then Aside() end
    -- (the buttons for where you stand; first, a mailbox or auctioneer close enough to open)
    local want = {}
    if reachKind and not fight then
        Dress(reach, reachKind == "mail" and "OPEN MAILBOX" or "OPEN AUCTION HOUSE", "tap it, or anywhere in the world",
            true, "good")
        want[#want + 1] = reach
    end
    ReachBind(reachKind ~= nil)
    if at.auction then
        local t, s, e, tone = AuctionLabel(plan)
        Dress(first, t, s, e, tone)
        want[#want + 1] = first
        local pt, ps, pe, ptone = PostLabel()
        if pt then
            Dress(second, pt, ps, pe, ptone)
            want[#want + 1] = second
        end
    elseif at.smelt and (smelt or Learned(SMELT_COPPER)) then
        local t, s, e, tone = SmeltLabel()
        Dress(first, t, s, e, tone)
        want[#want + 1] = first
    else
        -- (at a mailbox: its button while there's mail; and with ore or bars on you, Smelting too, as anywhere)
        if at.mail then
            local t, s, e, tone = MailLabel()
            if e or collecting or not Smeltable() then
                Dress(first, t, s, e, tone)
                want[#want + 1] = first
            end
        end
        if Smeltable() then
            local parts = {}
            for _, id in ipairs({ COPPER_ORE, TIN_ORE }) do
                if Count(id) > 0 then parts[#parts + 1] = Count(id) .. " " .. Name(id):lower() end
            end
            if BronzeHeld() and Count(COPPER_BAR) > 0 and Count(TIN_BAR) > 0 then
                parts[#parts + 1] = "bars for bronze"
            end
            smelting.sub:SetText("by a forge: " .. table.concat(parts, ", "))
            want[#want + 1] = smelting
        end
    end
    -- (showing, hiding and placing wait for the end of a fight: the Smelting button is the game's own)
    if fight then
        pendingLayout = true
        return
    end
    pendingLayout = false
    smelting:SetAttribute("qb-keydown", KeyDown())
    smelting:SetAttribute("useOnKeyDown", KeyDown())
    for _, b in ipairs({ reach, first, second, smelting }) do b:Hide() end
    local y = -HEAD - 2 - math.ceil(calc:GetStringHeight()) - GAP
    for _, b in ipairs(want) do
        b:ClearAllPoints()
        b:SetPoint("TOPLEFT", PAD, y)
        b:Show()
        y = y - H - GAP
    end
    panel:SetHeight(-y + PAD - GAP + 4)
    if not panel:IsShown() then
        Place()
        panel:Show()
    end
end
ns.Update = function() Update() end

-- ---------- on and off ----------
-- Shown, the other Quiet addons for this round stand aside: Quiet Auctions rests (no window, no scans, no
-- searching), Quiet Professions doesn't look prices up, and their windows and Quiet Smelt's buttons stay hidden.
-- Hidden, they work as ever.
local ASIDE = { "QuietAuctionsWindow", "QuietProfessionsWindow", "QuietSmeltButton", "QuietSmeltBigButton" }
local hooked = {}

Aside = function()
    for _, name in ipairs(ASIDE) do
        local f = _G[name]
        if f and f.HookScript and not hooked[name] then
            hooked[name] = true
            f:HookScript("OnShow", function(self)
                if shown and not InCombatLockdown() then self:Hide() end
            end)
        end
        if f and shown and f:IsShown() then f:Hide() end
    end
end

function ns.Shown() return shown end

function ns.Toggle(on)
    if on == nil then on = not shown end
    if InCombatLockdown() then
        Say("after the fight.")
        return
    end
    shown = on and true or false
    QuietBronzeActive = shown
    if QuietAuctionsStandDown then pcall(QuietAuctionsStandDown, shown) end
    Aside()
    Soft(shown)
    if not shown then reachKind = nil end
    if not shown then
        if smelt then Call(C_TradeSkillUI.StopRecipeRepeat) end
        if collecting then StopCollect() end
    end
    Update()
end

-- ---------- events ----------
local events = CreateFrame("Frame")
for _, event in ipairs({ "PLAYER_LOGIN", "UPDATE_PENDING_MAIL", "AUCTION_HOUSE_SHOW", "AUCTION_HOUSE_CLOSED",
    "MAIL_SHOW", "MAIL_CLOSED",
    "MAIL_INBOX_UPDATE", "TRADE_SKILL_SHOW", "TRADE_SKILL_CLOSE", "TRADE_SKILL_LIST_UPDATE", "BAG_UPDATE_DELAYED",
    "PLAYER_MONEY", "PLAYER_REGEN_DISABLED", "PLAYER_REGEN_ENABLED", "PLAYER_STARTED_MOVING",
    "UPDATE_TRADESKILL_CAST_STOPPED", "COMMODITY_SEARCH_RESULTS_UPDATED", "COMMODITY_PRICE_UPDATED",
    "COMMODITY_PRICE_UNAVAILABLE", "COMMODITY_PURCHASE_SUCCEEDED", "COMMODITY_PURCHASE_FAILED",
    "AUCTION_HOUSE_AUCTION_CREATED", "AUCTION_HOUSE_POST_WARNING", "AUCTION_HOUSE_POST_ERROR",
    "AUCTION_HOUSE_SHOW_ERROR", "ADDON_ACTION_BLOCKED", "ADDON_ACTION_FORBIDDEN",
    "AUCTION_HOUSE_THROTTLED_SYSTEM_READY", "AUCTION_HOUSE_THROTTLED_MESSAGE_DROPPED", "OWNED_AUCTIONS_UPDATED" }) do
    pcall(events.RegisterEvent, events, event)
end
for _, event in ipairs({ "UNIT_SPELLCAST_START", "UNIT_SPELLCAST_SUCCEEDED", "UNIT_SPELLCAST_INTERRUPTED",
    "UNIT_SPELLCAST_FAILED" }) do
    pcall(events.RegisterUnitEvent, events, event, "player")
end

local soon = false
local function SoonUpdate()
    if soon then return end
    soon = true
    After(0.3, function()
        soon = false
        Update()
    end)
end

events:SetScript("OnEvent", function(_, event, a, b, c)
    if event == "PLAYER_LOGIN" then
        Me()
        purse = Now()
        -- (soft targeting left on by a session that ended while shown: back as it was)
        Soft(false)
        return
    elseif event == "AUCTION_HOUSE_SHOW" then
        at.auction, visitAt = true, time()
        ns.Opened("auction")
        -- (your auctions, for what's coming in; and the whole auction house once a login)
        After(1, AskOwned)
        After(3, FullScanOnce)
    elseif event == "OWNED_AUCTIONS_UPDATED" then
        ReadOwned()
    elseif event == "AUCTION_HOUSE_CLOSED" then
        at.auction, lookup, buy, post, visitAt = false, nil, nil, nil, math.huge
    elseif event == "MAIL_SHOW" then
        at.mail = true
        ns.Opened("mail")
    elseif event == "MAIL_INBOX_UPDATE" then
        -- (the inbox changed: a take went through, so the next mail like it is booked too)
        SnapInbox()
    elseif event == "MAIL_CLOSED" then
        at.mail = false
        if collecting then StopCollect("The mailbox closed.") end
    elseif event == "TRADE_SKILL_SHOW" then
        -- (a profession window: Mining's once its recipes are in, Update checks)
        at.smelt = true
        ns.Opened("smelt")
    elseif event == "TRADE_SKILL_CLOSE" then
        at.smelt = false
        if smelt then SmeltFinish("the window closed") end
    elseif event == "PLAYER_REGEN_DISABLED" then
        -- (the last moment a binding may change before the fight)
        ReachBind(false)
        if smelt then
            Call(C_TradeSkillUI.StopRecipeRepeat)
            SmeltFinish("a fight")
        end
        return
    elseif event == "PLAYER_REGEN_ENABLED" then
        if not pendingLayout then return end
    elseif event == "PLAYER_STARTED_MOVING" then
        if smelt then
            Call(C_TradeSkillUI.StopRecipeRepeat)
            if not smelt.casting then SmeltFinish("you moved") else CheckIdle(smelt) end
        end
        return
    elseif event == "UPDATE_TRADESKILL_CAST_STOPPED" then
        if smelt then CheckIdle(smelt) end
        return
    elseif event == "ADDON_ACTION_BLOCKED" or event == "ADDON_ACTION_FORBIDDEN" then
        if a == ADDON and tostring(b):find("SendSearchQuery") then
            blocked = true
            if lookup then lookup.waiting, lookup.id = true, nil end
        end
    elseif event == "COMMODITY_SEARCH_RESULTS_UPDATED" then
        local id = Plain(a)
        if lookup and id == lookup.id then
            Got(id)
        elseif id and NAMES[id] and at.auction then
            -- (a later answer for it, or the auction house's own window looked it up: the newest list counts)
            Prices()[id] = { at = time(), r = ReadRows(id) }
            Update()
        end
        return
    elseif event == "AUCTION_HOUSE_THROTTLED_SYSTEM_READY" then
        if lookup and lookup.ready then
            lookup.ready = nil
            SendLookup()
        end
        return
    elseif event == "AUCTION_HOUSE_THROTTLED_MESSAGE_DROPPED" then
        if lookup and lookup.id then Retry(lookup) end
        return
    elseif event == "COMMODITY_PRICE_UPDATED" then
        OnQuote(a, b)
        return
    elseif event == "COMMODITY_PRICE_UNAVAILABLE" then
        if buy and buy.step == "quoting" then ResetBuy("those are gone: LOOK UP PRICES again.") end
        return
    elseif event == "COMMODITY_PURCHASE_SUCCEEDED" then
        BuyDone()
        return
    elseif event == "COMMODITY_PURCHASE_FAILED" then
        if buy and buy.step == "buying" then
            if Spent() > 0 then BuyDone() else ResetBuy("someone was quicker: nothing bought.") end
        end
        return
    elseif event == "PLAYER_MONEY" then
        PurseMoved(at.auction)
        if buy and buy.step == "buying" and Spent() > 0 then BuyDone() return end
    elseif event == "AUCTION_HOUSE_AUCTION_CREATED" then
        if post and post.step == "posting" then PostDone() end
        return
    elseif event == "AUCTION_HOUSE_POST_WARNING" then
        if post and post.step == "posting" then
            post.step, post.at = "confirm", GetTime()
            Update()
        end
        return
    elseif event == "AUCTION_HOUSE_POST_ERROR" or event == "AUCTION_HOUSE_SHOW_ERROR" then
        if post and (post.step == "posting" or post.step == "confirm") then PostFailed("the post didn't go through.") end
        return
    elseif event:find("^UNIT_SPELLCAST") then
        local s = smelt
        if not s or a ~= "player" then return end
        local spell = Plain(c)
        local same = not s.spell or not spell or spell == s.spell
        if event == "UNIT_SPELLCAST_START" then
            if not s.started then s.started, s.spell = true, spell end
            if same then s.casting = true end
        elseif not same then
            return
        elseif event == "UNIT_SPELLCAST_SUCCEEDED" then
            if not s.started then return end
            s.casting, s.made = false, s.made + 1
            -- (two Bronze Bars from a copper and a tin bar: what the bronze carried cost moves)
            if s.id == SMELT_BRONZE then
                local cu, tin = MetalCost("copper"), MetalCost("tin")
                if cu and tin then
                    Average("bronze", s.bronzeHeld or 0, 2, cu + tin)
                    s.bronzeHeld = (s.bronzeHeld or 0) + 2
                end
            end
            if s.made >= s.want then SmeltFinish(nil) else Update(); CheckIdle(s) end
        elseif event == "UNIT_SPELLCAST_INTERRUPTED" then
            s.casting = false
            if s.started then SmeltFinish("interrupted") end
        elseif event == "UNIT_SPELLCAST_FAILED" then
            s.casting = false
            if not s.started then SmeltFinish("the game said no") else CheckIdle(s) end
        end
        return
    end
    if shown then SoonUpdate() end
end)

-- ---------- /qbronze ----------
SLASH_QUIETBRONZE1 = "/qbronze"
SlashCmdList.QUIETBRONZE = function(msg)
    local cmd = strtrim(msg or ""):lower()
    if cmd == "" or cmd == "toggle" then
        ns.Toggle()
    elseif cmd == "on" or cmd == "off" then
        ns.Toggle(cmd == "on")
    elseif cmd == "macro" then
        if QuietKit.PlaceMacro then QuietKit.PlaceMacro(ns.MACRO) end
    elseif cmd == "reset" then
        Me().at, Me().scale = nil, nil
        if not InCombatLockdown() then Place() end
    elseif cmd == "money" then
        -- (the gold spent and earned, counted again from nothing)
        Me().ledger, Me().days = { spent = 0, earned = 0, since = time() }, {}
        Say("the gold spent and earned is counted again from now.")
        Update()
    else
        print("|cff66ccffQuiet Bronze:|r /qbronze shows or hides it (the macro does the same); /qbronze macro puts "
            .. "the macro on your bar; /qbronze reset puts the panel back in its place and size; /qbronze money "
            .. "counts the gold spent and earned again from now.")
    end
end
