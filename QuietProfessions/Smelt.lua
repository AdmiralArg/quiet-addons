-- Smelting for money: not for points. Mining's third tab (where a smith has Gear and a cook has Food).
--
-- Two questions, answered from the auction house's prices:
--  * what you have (bags, bank, mail, your other characters): is the ore worth more smelted? "Smelt 87 Iron Ore,
--    sell 87 Iron Bar: 3g more than selling the ore", or "Sell 87 Iron Ore as it is: smelting loses 1g". The bars
--    you hold are weighed the same way against what they make (bronze of copper and tin, steel of iron).
--  * what's listed: is there ore to buy, smelt and sell at a gain? The listings are taken from the cheapest up,
--    making by making, and it stops where the next making's materials cost more than what it makes brings: "Buy 140
--    Iron Ore, sell 140 Iron Bar: earns 2g 30s", and the most to pay for one. Where the first making already
--    costs more than it brings, that's said too, greyed and last ("Don't buy Mithril Ore to smelt: loses 45c a
--    smelt"): a smelt that's simply missing looks like one that was never weighed.
-- What a thing brings is what Prices.lua says a sale brings: just under the cheapest listed, never over what it's
-- usually listed for, less the house's cut; or what a vendor pays, where that's more. A price asked isn't a sale,
-- and these prices move by the hour: every line says the prices it stands on, so it can be checked before buying.
-- Only what the recipe itself takes is weighed (bronze of bars, not of ore): smelt the ore, and the next look
-- weighs the bars.
-- What's to buy is no more than the gold this character has now pays for, less what's kept back: the trainer's
-- price where the recipe is still to be learned, and the house's deposit on listing what's made (a share of what
-- a vendor pays for it: the whole of that is kept back, to be sure). Each line on its own: the same gold.
local _, ns = ...

local Plain = ns.Plain

local MINING = 186
local MOST = 500   -- makings of bought materials weighed for one recipe, at most
local LEAST = 100  -- an earning under a silver isn't worth a line

-- Gold never spent buying: 1g always stays, for the deposits to post with (Buy.lua keeps it too)
ns.KEEP = 10000

-- The gold this character has to buy with now (less the 1g that stays); nil while the game doesn't say
local function Purse()
    local money = tonumber(Plain(GetMoney and GetMoney()))
    return money and math.max(0, money - ns.KEEP)
end

function ns.Smelts(profID)
    return profID == MINING
end

-- The recipes that can be made now: learned (as the Mining window last told), or the trainer's up to your skill.
-- Then what it costs to learn first, where it's known not to be learned yet (before the window was ever opened
-- nothing is known of that, and nothing is said).
local function Usable(known, skill, r)
    if known and known[r.id] then return true end
    if r.learn > skill or not (r.how == "T" or r.how == "") then return false end
    return true, known and r.how == "T" and r.cost > 0 and r.cost or nil
end

-- What one of a thing brings, sold: the most of the auction house (after its cut) and a vendor.
-- -> each, at auction (false: a vendor's price), listed (how many are at auction now; nil: no auction price known)
local function Brings(id)
    local sale = ns.SaleOf(id)
    local vendor = ns.SellValue(id)
    if sale and sale.price > vendor then return sale.price, true, sale.listed end
    return vendor, false, sale and sale.listed or nil
end

-- How long one making takes: the game's cast time for the recipe; nil while the game doesn't say
local function CastSeconds(r)
    local get = C_Spell and C_Spell.GetSpellInfo
    if not get then return nil end
    local ok, info = pcall(get, r.id)
    local ms = ok and type(info) == "table" and tonumber(Plain(info.castTime))
    return ms and ms > 0 and ms / 1000 or nil
end

-- (for weighing lines against each other where the game doesn't say: every making as long as another)
local SAME_CAST = 1

-- What a line earns for the time it takes: gold a second of casting (or a making, where the cast time isn't known)
local function Rate(earns, e)
    if earns <= 0 or (e.makings or 0) <= 0 then return earns end
    return earns / (e.makings * (e.cast or SAME_CAST))
end

-- "244 smelts, about 12 min" (or "244 smelts" while the cast time isn't known)
function ns.SmeltTime(e)
    local text = e.makings .. " smelt" .. (e.makings == 1 and "" or "s")
    if e.cast then
        local minutes = math.max(1, math.floor(e.makings * e.cast / 60 + 0.5))
        text = text .. ", about " .. minutes .. " min"
    end
    return text
end

-- "40 in your bags, 47 in the bank, Jon 12": where it is, when not all of it is in your bags
local function Where(have)
    local parts = {}
    if have.total == have.bags then return "" end
    if have.bags > 0 then parts[#parts + 1] = have.bags .. " in your bags" end
    if have.bank > 0 then parts[#parts + 1] = have.bank .. " in the bank" end
    if have.mail > 0 then parts[#parts + 1] = have.mail .. " in the mail" end
    if (have.pending or 0) > 0 then parts[#parts + 1] = have.pending .. " on their way" end
    for _, alt in ipairs(have.alts) do parts[#parts + 1] = alt.name .. " " .. alt.n end
    return table.concat(parts, ", ")
end

-- What smelting earns, for the profession the plan is of:
-- own = { { r, makings, makes (how many it makes), mats = { { id, n, each, auction, where } } (what goes into it of
--           yours, and what one would bring sold as it is), vendor = { { id, n, cost } } (to buy from a vendor for
--           it), each (what one made brings), auction, listed, gain (what smelting brings over selling the
--           materials; under 0: sell them as they are), unpriced (true: what's made has no auction price),
--           fee (to learn it first) } }
-- buy = { { r, makings, makes, mats = { { id, n, most (the dearest one bought), cost, vendor (true: a vendor's) } },
--           cost, each, listed, sells, profit, scan (true: a material's listings are only Quiet Auctions' cheapest
--           price), fee (to learn it first), deposit (kept back for listing what's made), purse (the gold there is;
--           nil: not known, nothing held back), all (when the gold stops it short: { makings, makes, profit } of
--           what the listings would give with gold enough), needs (when the gold doesn't reach one making: what
--           that takes, materials, deposit and the trainer together; makings is then 0) } }
-- no = { { r, cost (one making's materials at the cheapest listed), brings (what it makes sells for), loses,
--          mats = { { id, qty, cost } } }, or { r, unknown = item (it has no price to go by) } }: what isn't worth
--          buying to smelt at today's prices, so that a smelt missing above (Mithril) is accounted for
-- own and buy the most earned for the time spent smelting first (rate), no the least lost first; cast = the
-- seconds one making takes, nil unknown.

-- What one making's materials cost bought now, from the cheapest listed (or a vendor): the sum and
-- { { id, qty, cost } }; or nil and the material nothing is listed of
local function OneMaking(plan, r)
    local sum, mats = 0, {}
    for i = 1, #r.reagents, 2 do
        local id, left = r.reagents[i], r.reagents[i + 1]
        local price = plan.meta.price[id] or ns.PriceOf(id)
        local cost, row = 0, 1
        while left > 0 do
            local rowPrice, rowQty = price.rows[row], price.rows[row + 1]
            if price.vendor and (not rowPrice or rowPrice >= price.vendor) then
                cost, left = cost + left * price.vendor, 0
            elseif not rowPrice then
                return nil, id
            else
                local take = math.min(left, rowQty)
                cost, left, row = cost + take * rowPrice, left - take, row + 2
            end
        end
        sum = sum + cost
        mats[#mats + 1] = { id = id, qty = r.reagents[i + 1], cost = cost }
    end
    return sum, mats
end

function ns.Smelting(plan)
    local own, buy, no = {}, {}, {}
    local purse = Purse()
    local prof = ns.professions[plan.prof]
    if not prof or not ns.Smelts(plan.prof) then return own, buy, no end
    local me = ns.Me()
    local known, skill = me and me.known[plan.prof], plan.input.skill
    for _, r in ipairs(prof.recipes) do
        local item = r.item ~= 0 and r.item or nil
        local usable, fee = Usable(known, skill, r)
        if item and (r.n or 0) > 0 and #r.reagents > 0 and usable then
            local each, auction, listed = Brings(item)
            local cast = CastSeconds(r)

            -- (of what you have)
            local makings = math.huge
            local held = {}
            for i = 1, #r.reagents, 2 do
                local id, qty = r.reagents[i], r.reagents[i + 1]
                local total, have = ns.Have(id)
                held[id] = { total = total, have = have }
                if not ns.VendorPrice(id) then makings = math.min(makings, math.floor(total / qty)) end
            end
            -- (not what brings nothing sold: a lodestone, a rock garden)
            if makings ~= math.huge and makings >= 1 and each > 0 then
                local entry = { r = r, makings = makings, makes = makings * r.n, mats = {}, vendor = {}, each = each,
                    auction = auction, listed = listed, unpriced = listed == nil, fee = fee, cast = cast }
                local raw, bought = 0, 0
                for i = 1, #r.reagents, 2 do
                    local id, n = r.reagents[i], r.reagents[i + 1] * makings
                    local vendor = ns.VendorPrice(id)
                    if vendor then
                        local short = math.max(0, n - held[id].total)
                        if short > 0 then
                            entry.vendor[#entry.vendor + 1] = { id = id, n = short, cost = short * vendor }
                            bought = bought + short * vendor
                        end
                    else
                        local matEach, matAuction = Brings(id)
                        entry.mats[#entry.mats + 1] = { id = id, n = n, each = matEach, auction = matAuction,
                            where = Where(held[id].have) }
                        raw = raw + n * matEach
                    end
                end
                entry.gain = entry.makes * each - bought - raw
                own[#own + 1] = entry
            end

            -- (of what's listed: making by making from the cheapest, while a making earns)
            if auction and each > 0 then
                local cursors = {}
                local scan = false
                for i = 1, #r.reagents, 2 do
                    local id = r.reagents[i]
                    local price = plan.meta.price[id] or ns.PriceOf(id)
                    cursors[#cursors + 1] = { id = id, qty = r.reagents[i + 1], rows = price.rows, vendor = price.vendor,
                        i = 1, used = 0, n = 0, cost = 0, most = 0 }
                    if not price.vendor and price.source == "scan" then scan = true end
                end
                local revenue = r.n * each
                -- (kept back of the gold: the trainer's price, and per making the deposit on what it makes)
                local depositEach = r.n * ns.SellValue(item)
                local budget = purse and (purse - (fee or 0))
                local count, cost = 0, 0
                -- (where the gold ran out: what could be bought with it, and what the next making would have needed)
                local short, shortNeeds
                while count < MOST do
                    -- (what the next making's materials cost: tried on copies of the places in the listings)
                    local nextCost, ok = 0, true
                    local tried = {}
                    for k, c in ipairs(cursors) do
                        local i, used, left, most = c.i, c.used, c.qty, c.most
                        local sum = 0
                        while left > 0 do
                            local rowPrice, rowQty = c.rows[i], c.rows[i + 1]
                            if c.vendor and (not rowPrice or rowPrice >= c.vendor) then
                                sum, most, left = sum + left * c.vendor, math.max(most, c.vendor), 0
                            elseif not rowPrice then
                                ok = false
                                break
                            else
                                local take = math.min(left, rowQty - used)
                                sum, left, used = sum + take * rowPrice, left - take, used + take
                                if take > 0 then most = rowPrice end
                                if used >= rowQty then i, used = i + 2, 0 end
                            end
                        end
                        if not ok then break end
                        tried[k] = { i = i, used = used, sum = sum, most = most }
                        nextCost = nextCost + sum
                    end
                    if not ok or nextCost >= revenue then break end
                    -- (the gold: noted where it runs out, and the listings followed on to say what more gold buys)
                    if not short and budget and cost + nextCost + (count + 1) * depositEach > budget then
                        short = { count = count, cost = cost, mats = {} }
                        for k, c in ipairs(cursors) do short.mats[k] = { n = c.n, cost = c.cost, most = c.most } end
                        shortNeeds = nextCost + depositEach + (fee or 0)
                    end
                    for k, c in ipairs(cursors) do
                        local t = tried[k]
                        c.i, c.used, c.most = t.i, t.used, t.most
                        c.n, c.cost = c.n + c.qty, c.cost + t.sum
                    end
                    count, cost = count + 1, cost + nextCost
                end
                local all = count * revenue - cost >= LEAST and count >= 1
                    and { makings = count, makes = count * r.n, profit = count * revenue - cost } or nil
                local mats = {}
                for k, c in ipairs(cursors) do mats[k] = { n = c.n, cost = c.cost, most = c.most } end
                if short then count, cost, mats = short.count, short.cost, short.mats end
                local profit = count * revenue - cost
                local entry
                if count >= 1 and profit >= LEAST then
                    entry = { r = r, makings = count, makes = count * r.n, mats = {}, cost = cost, each = each,
                        listed = listed, sells = count * revenue, profit = profit, scan = scan, fee = fee,
                        deposit = count * depositEach, purse = purse, all = short and all or nil }
                elseif short and all then
                    -- (worth it, but the gold doesn't reach one making: said, with what it takes)
                    entry = { r = r, makings = 0, makes = 0, mats = {}, cost = 0, each = each, listed = listed,
                        sells = 0, profit = 0, scan = scan, fee = fee, deposit = 0, purse = purse, all = all,
                        needs = shortNeeds }
                end
                if entry then
                    entry.cast = cast
                    for k, c in ipairs(cursors) do
                        local m = mats[k]
                        entry.mats[#entry.mats + 1] = { id = c.id, n = entry.needs and c.qty or m.n,
                            most = m.most, cost = m.cost, vendor = c.vendor ~= nil and m.most == c.vendor }
                    end
                    buy[#buy + 1] = entry
                end
            end

            -- (nothing to buy for it: said, with why, rather than left out without a word)
            if each > 0 and not (buy[#buy] and buy[#buy].r == r) then
                local cost, mats = OneMaking(plan, r)
                if listed == nil then
                    no[#no + 1] = { r = r, unknown = item }
                elseif not cost then
                    no[#no + 1] = { r = r, unknown = mats }
                elseif cost >= r.n * each then
                    no[#no + 1] = { r = r, cost = cost, mats = mats, brings = r.n * each, loses = cost - r.n * each }
                end
            end
        end
    end
    -- (the most earned for the time spent smelting first: bronze's extra makings count against it. What loses or
    -- brings the same takes no smelting: after, the least lost first)
    for _, e in ipairs(own) do e.rate = Rate(e.gain, e) end
    for _, e in ipairs(buy) do e.rate = Rate(e.profit - (e.fee or 0), e) end
    local function Order(a, b)
        if a.rate ~= b.rate then return a.rate > b.rate end
        return a.r.name < b.r.name
    end
    table.sort(own, Order)
    table.sort(buy, Order)
    table.sort(no, function(a, b)
        if (a.unknown ~= nil) ~= (b.unknown ~= nil) then return b.unknown ~= nil end
        if (a.loses or 0) ~= (b.loses or 0) then return (a.loses or 0) < (b.loses or 0) end
        return a.r.name < b.r.name
    end)
    return own, buy, no
end

-- What to look up at the auction house for it: every material and everything made, of the recipes to be made now
function ns.SmeltItems(profID)
    local list = {}
    local prof = ns.professions[profID]
    local me = ns.Me()
    if not prof or not me or not ns.Smelts(profID) then return list end
    local known, skill = me.known[profID], ns.Skill(profID)
    for _, r in ipairs(prof.recipes) do
        if r.item ~= 0 and Usable(known, skill, r) then
            for i = 1, #r.reagents, 2 do list[#list + 1] = r.reagents[i] end
            list[#list + 1] = r.item
        end
    end
    return list
end
