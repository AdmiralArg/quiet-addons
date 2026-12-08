-- Posting and cancelling, a press at a time, and only where the price memory says it pays.
--
-- Post: the stacks in your bags whose item sells well (Prices.lua: listed in most scans, usually well over vendor
-- price). Never gear or bags (nothing you could wear), never soulbound things. A press looks the item up, the next
-- posts one stack at the cheapest listing's price (not under it: of the ones at the same price, the auction house
-- sells the newest first, so a match puts yours at the front), but never under the floor:
--   vendor price + the floor setting (25%), allowing for the 5% cut, and never under 70% of its usual price.
-- If the cheapest is under the floor, or the deposit (the game works it out from the vendor price) would eat what
-- posting gains over selling to a vendor, it says so and leaves that item alone this session.
--
-- Post all: an item you mark ("All" on its row, or /qah postall <item link>) is posted, all of it, every time, even
-- with posting stacks off and whether or not the price memory says it sells well. It comes right after the BoEs. A
-- commodity (ore, bars, cloth) goes up as one auction of everything you carry; a plain item a stack a press, the
-- next stack at the price the last went up at (no second look). The same price rules: the cheapest listing's price
-- (else its usual price), never under the floor, never where the deposit eats the gain.
--
-- Cancel: reads your auctions, looks each one up in turn, and a press cancels one that someone lists for less than
-- yours (the same price doesn't count: reposting at it gains nothing). The deposit is lost, the item comes back by
-- mail.
local _, ns = ...

local AH = C_AuctionHouse
local ItemCount = (C_Item and C_Item.GetItemCount) or GetItemCount
local STALE = 60
local BUSY_TIMEOUT = 10
local POST_WAIT = 30 -- (how long a post is waited for: its event, or its items leaving your bags)
local POST_POLL = 0.5
local USUAL_FLOOR = 0.7

local post -- { bag, slot, id, count, stack, total, all, usual, commodity, key, step, at, unit, deposit, before }
local held = {} -- [itemID] = why it isn't posted (this session)
local recent = {} -- [itemID] = { unit, at }: a marked plain item's last stack posted (the next posts at that price)
local single = {} -- [itemID] = true: the auction house wouldn't take all of it in one post (a stack a press now)

-- What's posted all of, always: QuietAuctionsDB.postAll = { [itemID] = true }
local function Marked()
    local db = ns.DB()
    db.postAll = db.postAll or {}
    return db.postAll
end

-- ---------- what to post ----------
local function Floor(id, usual)
    local vendor = ns.SellPrice(id) or 0
    local overVendor = math.ceil(vendor * (1 + ns.Setting("floor") / 100) / ns.CUT)
    return math.max(overVendor, math.floor((usual or 0) * USUAL_FLOOR), 1)
end

-- The game would take it at the auction house (BoE.lua asks too)
function ns.CanSell(bag, slot)
    if not (AH and AH.IsSellItemValid and ItemLocation) then return false end
    local ok, valid = pcall(function()
        return AH.IsSellItemValid(ItemLocation:CreateFromBagAndSlot(bag, slot), false)
    end)
    return ok and valid
end

-- What to post, the most valuable first: the stacks that sell well { { bag, slot, id, count, total, usual } }, and
-- the marked items, one entry each { bag, slot (its biggest stack), id, count (that stack), total (all in your
-- bags), stacks, all = true, usual (nil with no price remembered) }. (The window asks each second: kept until the
-- bags or the price memory change, or a few seconds pass.)
local KEEP_FOR = 5
local found = { at = 0 }
local function ToPost()
    local key = ns.bagVersion .. ":" .. ns.version .. ":" .. tostring(ns.at.auction)
    if found.key == key and GetTime() - found.at < KEEP_FOR then return found.list, found.all end
    local worth = {}
    for _, e in ipairs(ns.SellsWell()) do worth[e.id] = e.usual end
    local marked = Marked()
    local list, all, byId = {}, {}, {}
    ns.EachSlot(function(bag, slot, info)
        local id = info.itemID
        if held[id] or info.isBound then return end
        local count = info.stackCount or 1
        if marked[id] then
            -- (away from the auction house, counted without asking it: Where next says what's waiting)
            if info.isLocked or (ns.at.auction and not ns.CanSell(bag, slot)) then return end
            local e = byId[id]
            if not e then
                e = { bag = bag, slot = slot, id = id, count = count, total = 0, stacks = 0, all = true,
                    usual = ns.Usual(id) or ns.Latest(id) }
                byId[id] = e
                all[#all + 1] = e
            elseif count > e.count then
                e.bag, e.slot, e.count = bag, slot, count
            end
            e.total, e.stacks = e.total + count, e.stacks + 1
            return
        end
        local usual = worth[id]
        if not usual then return end
        local name, _, _, _, _, equipLoc = ns.ItemInfo(id)
        if not name or (equipLoc ~= "" and equipLoc ~= "INVTYPE_NON_EQUIP_IGNORE") then return end
        if not ns.CanSell(bag, slot) then return end
        list[#list + 1] = { bag = bag, slot = slot, id = id, count = count, total = count, usual = usual }
    end)
    table.sort(list, function(a, b) return a.usual * a.count > b.usual * b.count end)
    table.sort(all, function(a, b) return (a.usual or 0) * a.total > (b.usual or 0) * b.total end)
    found.key, found.at, found.list, found.all = key, GetTime(), list, all
    return list, all
end

-- What a press posts next: a marked item first, then (with posting stacks on) a stack that sells well
local function Next()
    local list, all = ToPost()
    if all[1] then return all[1] end
    if ns.Setting("posting") then return list[1] end
    return nil
end

-- Marked items in your bags (Queues.lua: Post's queue; Where next)
function ns.PostAllCount()
    local _, all = ToPost()
    return #all
end

function ns.PostAllTop()
    local _, all = ToPost()
    return all[1]
end

-- Posted as one auction of everything you carry (a commodity the auction house takes that way)
local function AllAtOnce(id)
    return not single[id] and ns.MayBeCommodity(id)
end

-- "all 1000 Bronze Bar" or "20 Heavy Hide"
local function What(p)
    local name = ns.ItemName(p.id)
    if p.all and p.commodity and p.count >= p.total and p.total > 1 then return "all " .. p.count .. " " .. name end
    return p.count .. " " .. name
end

-- After the post: what's left of a marked item (nothing for one auction of all of it, or for a stack that sells well)
local function After(top, p)
    if not top.all or (p and p.commodity and p.count >= top.total) then return "" end
    local more = top.stacks - 1
    if more <= 0 then return " (its last stack)" end
    return " (then " .. more .. " more stack" .. (more > 1 and "s" or "") .. ")"
end

function ns.PostRows()
    local rows = {}
    local list, all = ToPost()
    local marked = Marked()
    local n = 0
    for _ in pairs(marked) do n = n + 1 end
    rows[#rows + 1] = { header = "Then all of each of these, every time, even with posting stacks off (" .. n .. ")" }
    local inBags = {}
    for _, e in ipairs(all) do
        inBags[e.id] = true
        local id = e.id
        rows[#rows + 1] = { "All " .. e.total .. " " .. ns.ItemName(id) .. " (in your bags"
            .. (e.stacks > 1 and (", " .. e.stacks .. " stacks") or "") .. ")",
            (e.usual and ("about " .. ns.Money(e.usual) .. " each, ") or "no price yet, ") .. "never under "
            .. ns.Money(Floor(id, e.usual)), id = id, actions = { { "Stop", function() ns.PostAll(id, false) end } } }
    end
    for id in pairs(marked) do
        if not inBags[id] then
            rows[#rows + 1] = { ns.ItemName(id), held[id] and "left alone this session" or "none in your bags", id = id,
                actions = { { "Stop", function() ns.PostAll(id, false) end } } }
        end
    end
    if n == 0 then
        rows[#rows + 1] = { "None yet: All on a stack below marks one, or /qah postall <item link>." }
    end
    rows[#rows + 1] = { header = (ns.Setting("posting") and ("Then these stacks, top first (" .. #list .. ")")
        or ("Stacks worth posting (" .. #list .. "): posting stacks is off, the Settings tab turns it on"))
        .. "; All posts every one of it, always" }
    for i = 1, math.min(#list, 30) do
        local e = list[i]
        local id = e.id
        rows[#rows + 1] = { e.count .. " " .. ns.ItemName(id) .. " (in your bags)", "about " .. ns.Money(e.usual)
            .. " each, never under " .. ns.Money(Floor(id, e.usual)), id = id,
            actions = { { "All", function() ns.PostAll(id, true) end } } }
    end
    if #list == 0 then
        rows[#rows + 1] = { "Nothing in your bags sells well enough yet (the Prices tab shows what does)." }
    end
    local any = false
    for id, why in pairs(held) do
        if not any then
            rows[#rows + 1] = { header = "Left alone this session" }
            any = true
        end
        rows[#rows + 1] = { ns.ItemName(id), "not posted", sub = why, id = id }
    end
    return rows
end

-- ---------- Post ----------
local Send -- (below: the post itself)

local function Busy()
    if not post then return false end
    if post.step == "searching" then return GetTime() - post.at < BUSY_TIMEOUT end
    return post.step == "posting" and GetTime() - post.at < POST_WAIT
end

function ns.PostBusy()
    return Busy() and true or false
end

local function Hold(id, why)
    held[id] = why
    post = nil
    found.key = nil
    ns.Say(ns.ItemName(id) .. ": " .. why .. " Left alone this session.")
end

local function Deposit(p)
    local duration = ns.Setting("duration")
    local ok, deposit
    if p.commodity then
        ok, deposit = pcall(AH.CalculateCommodityDeposit, p.id, duration, p.count)
    else
        ok, deposit = pcall(AH.CalculateItemDeposit, ItemLocation:CreateFromBagAndSlot(p.bag, p.slot), duration, p.count)
    end
    return ok and deposit or 0
end

-- How many of a marked commodity one post can take: all you carry (the game's count, where it gives one)
local function AllCount(p)
    local ok, n = pcall(AH.GetAvailablePostCount, ItemLocation:CreateFromBagAndSlot(p.bag, p.slot))
    n = ok and tonumber(n)
    if n and n > 0 then return math.max(p.stack, math.min(n, p.total)) end
    return p.total
end

local function OnLookedUp(ok, commodity, key)
    if not post or post.step ~= "searching" then return end
    local p = post
    if not ok then
        post = nil
        ns.Say("The auction house didn't answer; press Post to try again (/qah trace says more).")
        ns.Refresh()
        return
    end
    -- (posted as what the auction house answered it is: a commodity, or a plain item under that key)
    p.commodity, p.key = commodity, key
    -- (a marked commodity: all of it in one auction; never an item that doesn't stack)
    if p.all and commodity and not single[p.id] and ns.StackSize(p.id) > 1 then p.count = AllCount(p) end
    local floor = Floor(p.id, p.usual)
    local cheapest = ns.CheapestOther(p.id, p.commodity, p.key)
    -- (the cheapest's own price: the newest at a price sells first, so it needn't be beaten)
    local unit = cheapest and math.floor(cheapest) or p.usual
    if not unit then
        Hold(p.id, "nobody lists it, and the scans have no price for it yet.")
        ns.Refresh()
        return
    end
    if unit < floor then
        Hold(p.id, "the cheapest is " .. ns.Money(cheapest or 0) .. ", under your floor of " .. ns.Money(floor) .. ".")
        ns.Refresh()
        return
    end
    p.unit = unit
    p.deposit = Deposit(p)
    local gain = (unit * ns.CUT - (ns.SellPrice(p.id) or 0)) * p.count
    if p.deposit >= gain then
        Hold(p.id, "the deposit (" .. ns.Money(p.deposit) .. ") would eat the gain over a vendor ("
            .. ns.Money(gain) .. ").")
        ns.Refresh()
        return
    end
    p.step, p.at = "ready", GetTime()
    ns.Say("Press Post again: " .. What(p) .. " at " .. ns.Money(unit) .. " each"
        .. (cheapest and "" or " (nobody else lists it)") .. ", deposit " .. ns.Money(p.deposit) .. ".")
    ns.Refresh()
end

-- The look for top is done and fresh: a press posts it
local function Ready(top)
    return post and top and post.step == "ready" and GetTime() - post.at <= STALE and post.bag == top.bag
        and post.slot == top.slot and post.id == top.id and post.total == top.total
end

-- A marked plain item's next stack, a moment after the last went up: at the same price, no look needed
local function Again(top)
    local r = top and top.all and recent[top.id]
    if r and GetTime() - r.at <= STALE then return r end
    return nil
end

-- The post went up (its event, or its items gone from your bags)
local function Created(auctionID)
    local p = post
    post = nil
    if auctionID then ns.Market().posted[auctionID] = p.unit end
    C_Timer.After(1, function()
        local paid = p.money - GetMoney()
        ns.Log("post", p.id, p.count, -(p.deposit or 0), -paid)
        ns.NotePost(p.id, p.count, p.unit, paid > 0 and paid or (p.deposit or 0), auctionID)
    end)
    ns.Say("Posted " .. What(p) .. " at " .. ns.Money(p.unit) .. " each.")
    -- (a marked plain item: its next stack goes up at this price, without another look)
    if p.all and not p.commodity then recent[p.id] = { unit = p.unit, at = GetTime() } end
    found.key = nil
end

-- The post was refused (an error from the auction house, or no answer at all)
local function Failed(why)
    local p = post
    post = nil
    found.key = nil
    if p.all and p.commodity and p.count > (p.stack or p.count) then
        -- (all of it in one post wasn't taken: a stack a press from now on)
        single[p.id] = true
        ns.Say("The auction house wouldn't take all " .. p.count .. " " .. ns.ItemName(p.id)
            .. " in one post; the next press looks it up again and posts one stack.")
    else
        recent[p.id] = nil
        ns.Say(why)
    end
end

-- The post itself (the deposit is logged as what actually left your purse). confirm: the yes to a post the auction
-- house held back with a warning.
Send = function(confirm)
    local p = post
    local location = ItemLocation:CreateFromBagAndSlot(p.bag, p.slot)
    local duration = ns.Setting("duration")
    p.money = p.money or GetMoney()
    p.before = p.before or ItemCount(p.id)
    local ok
    if p.commodity then
        ok = ns.Ours(confirm and AH.ConfirmPostCommodity or AH.PostCommodity, location, duration, p.count, p.unit)
    else
        ok = ns.Ours(confirm and AH.ConfirmPostItem or AH.PostItem, location, duration, p.count, nil,
            p.unit * p.count)
    end
    ns.Trace((confirm and "confirm post " or "post ") .. p.count .. " " .. ns.ItemName(p.id) .. " at " .. p.unit
        .. (p.commodity and " (commodity)" or "") .. (ok and "" or ": refused"))
    if not ok then
        post = nil
        ns.Say("The auction house wouldn't take that post.")
        ns.Refresh()
        return
    end
    p.step, p.at = "posting", GetTime()
    ns.Say("Posting " .. What(p) .. " at " .. ns.Money(p.unit) .. " each...")
    -- (the auction house's "created" doesn't always come: posted as soon as its items leave your bags; with neither
    -- in time, said so, never quietly looked up again)
    local function Check()
        if post ~= p or p.step ~= "posting" then return end
        if ItemCount(p.id) <= p.before - p.count then
            ns.Trace("posted: " .. p.count .. " " .. ns.ItemName(p.id) .. " left your bags")
            Created(nil)
        elseif GetTime() - p.at >= POST_WAIT then
            Failed("The auction house didn't answer the post of " .. What(p) .. ", and nothing left your bags; "
                .. "press Post to look it up again (/qah trace shows what it says).")
        else
            C_Timer.After(POST_POLL, Check)
            return
        end
        ns.Refresh()
    end
    C_Timer.After(POST_POLL, Check)
    ns.Refresh()
end

-- What a press does now, as a sentence; nil with nothing to post (no marked item, and posting stacks off)
function ns.PostLabel()
    if Busy() then
        if post.step == "posting" then return "Posting " .. What(post) .. "...", false end
        return "Getting " .. ns.ItemName(post.id) .. " ready...", false
    end
    if post and post.step == "confirm" and GetTime() - post.at <= STALE then
        return "Confirm: post " .. What(post) .. " at " .. ns.Money(post.unit) .. " each (the auction house asks)", true
    end
    local top = Next()
    if not top then return nil end
    if Ready(top) then
        return "Post " .. What(post) .. " at " .. ns.Money(post.unit) .. " each" .. After(top, post), true
    end
    local again = Again(top)
    if again then
        return "Post " .. top.count .. " " .. ns.ItemName(top.id) .. " at " .. ns.Money(again.unit) .. " each"
            .. After(top), true
    end
    if top.all and AllAtOnce(top.id) and top.total > top.count then
        return "Look up the price of all " .. top.total .. " " .. ns.ItemName(top.id) .. " (the next press posts them)",
            true
    end
    return "Look up the price of " .. top.count .. " " .. ns.ItemName(top.id) .. " (the next press posts them)"
        .. After(top), true
end

function ns.Post()
    if not ns.Press("post") then return end
    if not ns.at.auction then
        ns.Say("Post works at the auction house.")
        return
    end
    if Busy() or ns.Searching() or ns.Scanning() or ns.BoEBusy() then
        ns.Say("Waiting for the auction house...")
        return
    end
    -- (the auction house held the post back for a yes: this press is that yes)
    if post and post.step == "confirm" and GetTime() - post.at <= STALE then
        Send(true)
        return
    end
    local top = Next()
    if not top then
        -- (stacks are off until asked for: a post costs a deposit, lost if it doesn't sell)
        ns.Say(ns.Setting("posting") and "Nothing in your bags is worth posting yet (the Prices tab shows what sells well)."
            or "Posting stacks is off (the Settings tab turns it on), and nothing marked to post all of is in your "
            .. "bags (All on a stack's row, or /qah postall <item link>).")
        return
    end
    if not Ready(top) then
        local again = Again(top)
        if again then
            -- (the next stack of a marked plain item: posted now, at the price the last went up at)
            post = { bag = top.bag, slot = top.slot, id = top.id, count = top.count, stack = top.count,
                total = top.total, all = true, usual = top.usual, commodity = false, unit = again.unit }
            post.deposit = Deposit(post)
        else
            -- a look first (nothing posted yet), by the stack's own key
            local ok, key = pcall(AH.GetItemKeyFromItem, ItemLocation:CreateFromBagAndSlot(top.bag, top.slot))
            post = { bag = top.bag, slot = top.slot, id = top.id, count = top.count, stack = top.count,
                total = top.total, all = top.all, usual = top.usual, step = "searching", at = GetTime() }
            if not ns.Search(top.id, ok and key or nil, OnLookedUp) then
                post = nil
                ns.Say("The auction house is busy; press Post again in a moment.")
            end
            ns.Refresh()
            return
        end
    end
    Send(false)
end

-- ---------- Post all ----------
-- Marks an item to be posted, all of it, every time (on: true / false; nil turns it the other way)
function ns.PostAll(id, on)
    local marked = Marked()
    if on == nil then on = not marked[id] end
    marked[id] = on or nil
    if on then held[id] = nil end
    recent[id], single[id] = nil, nil
    if post and post.id == id and not Busy() then post = nil end
    found.key = nil
    ns.Say(ns.ItemName(id) .. (on and (": Post puts up all of it, every time, after your BoEs (Stop on its row, or "
        .. "/qah postall <item link> again, takes it off).") or ": not posted all of any more."))
    ns.Refresh()
end

-- /qah postall: lists what's marked; /qah postall clear: forgets them all; /qah postall <item link>: marks it, or
-- takes it off
function ns.PostAllCommand(rest)
    local id = tonumber((rest or ""):match("item:(%d+)"))
    if rest == "clear" then
        ns.DB().postAll = {}
        recent, single = {}, {}
        found.key = nil
        ns.Print("nothing is marked: Post puts up all of no item now.")
    elseif id then
        ns.PostAll(id)
    else
        local names = {}
        for marked in pairs(Marked()) do names[#names + 1] = ns.ItemName(marked) end
        ns.Print(#names == 0 and "nothing is marked to post all of. /qah postall <item link> marks one (shift-click "
            .. "the item into the chat line), or All on a stack's row in the Post tab."
            or ("Post puts up all of: " .. table.concat(names, ", ")
            .. ". (/qah postall <item link> takes one off, /qah postall clear all.)"))
    end
    ns.Refresh()
end

-- ---------- Cancel ----------
-- { list = { { auctionID, id, unit, commodity, key } }, at, checked = { [auctionID] = true }, undercut, step }
local cancel

local function Owned()
    local list = {}
    local ok, n = pcall(AH.GetNumOwnedAuctions)
    local posted = ns.Market().posted
    -- (what each was posted at is kept only while it's up: the rest, sold or gone, forgotten)
    local up = {}
    for i = 1, (ok and n) or 0 do
        local got, a = pcall(AH.GetOwnedAuctionInfo, i)
        if got and type(a) == "table" and a.auctionID then up[a.auctionID] = true end
    end
    if ok and type(n) == "number" then
        for auctionID in pairs(posted) do
            if not up[auctionID] then posted[auctionID] = nil end
        end
    end
    for i = 1, (ok and n) or 0 do
        local got, a = pcall(AH.GetOwnedAuctionInfo, i)
        if got and type(a) == "table" and a.status == 0 and a.auctionID and a.itemKey and (a.buyoutAmount or 0) > 0 then
            local id = a.itemKey.itemID
            local commodity = ns.IsCommodity(id)
            local qty = math.max(1, a.quantity or 1)
            -- (the price for one: as posted here, else a commodity's is for one already, an item's for the lot)
            local unit = posted[a.auctionID] or (commodity and a.buyoutAmount or a.buyoutAmount / qty)
            list[#list + 1] = { auctionID = a.auctionID, id = id, unit = unit, commodity = commodity and true or false,
                key = a.itemKey, qty = qty }
        end
    end
    return list
end

-- Looks up the next of your auctions not checked yet (only a look); stops at one someone lists for less
local function CheckNext()
    if not cancel or cancel.undercut or not ns.at.auction then return end
    local a
    for _, e in ipairs(cancel.list) do
        if not cancel.checked[e.auctionID] then
            a = e
            break
        end
    end
    if not a then
        cancel.step = "done"
        ns.Say("Nobody lists for less than any of your " .. #cancel.list .. " auctions.")
        ns.Refresh()
        return
    end
    -- (an item looked up a moment ago for another auction of yours: its answer stands)
    cancel.step = "searching"
    local started = ns.Search(a.id, a.key, function(ok, commodity, key)
        if not cancel then return end
        cancel.step = nil
        for _, e in ipairs(cancel.list) do
            if e.id == a.id then
                cancel.checked[e.auctionID] = true
                local cheapest = ok and ns.CheapestOther(e.id, commodity, key)
                if cheapest and cheapest < e.unit and not cancel.undercut then
                    e.cheapest = cheapest
                    cancel.undercut = e
                end
            end
        end
        if cancel.undercut then
            local u = cancel.undercut
            ns.Say("Someone lists " .. ns.ItemName(u.id) .. " for less: yours " .. ns.Money(u.unit) .. ", theirs "
                .. ns.Money(u.cheapest) .. ". Press again to take yours down (the deposit is lost).")
            ns.Refresh()
        else
            C_Timer.After(1, CheckNext)
        end
    end)
    if not started then
        cancel.step = nil
        C_Timer.After(1, CheckNext)
    end
    ns.Refresh()
end

-- What a press of "Take down auctions listed for less" does now, as a sentence
function ns.CancelLabel()
    if not ns.at.auction then return "Take down auctions others list for less: at the auction house", false end
    if cancel and cancel.undercut then
        local u = cancel.undercut
        return "Take down " .. ns.ItemName(u.id) .. " (yours " .. ns.Money(u.unit) .. ", theirs "
            .. ns.Money(u.cheapest) .. "; the deposit is lost)", true
    end
    if cancel and (cancel.step == "owned" or cancel.step == "searching") then
        return "Checking whether anyone lists your auctions for less...", false
    end
    if cancel and cancel.step == "done" then
        return "Nobody lists for less than your auctions (press to check again)", true
    end
    return "Check whether anyone lists your auctions for less (the next press takes one down)", true
end

-- Worth showing that button: you have auctions up (that we know of), or a check is under way
function ns.HasAuctions()
    if cancel then return true end
    if #(ns.Char().auctions or {}) > 0 then return true end
    local ok, n = pcall(AH.GetNumOwnedAuctions)
    return ok and type(n) == "number" and n > 0
end

function ns.CancelNext()
    if not ns.Press("cancel") then return end
    if not ns.at.auction then
        ns.Say("Cancel works at the auction house.")
        return
    end
    if cancel and cancel.step == "cancelling" and GetTime() - cancel.at < BUSY_TIMEOUT then
        ns.Say("Cancelling...")
        return
    end
    if cancel and cancel.undercut then
        local u = cancel.undercut
        cancel.money = GetMoney()
        if ns.Ours(AH.CancelAuction, u.auctionID) then
            cancel.step, cancel.at = "cancelling", GetTime()
        else
            ns.Say("The auction house wouldn't cancel that.")
        end
        ns.Refresh()
        return
    end
    if cancel and (cancel.step == "owned" or cancel.step == "searching") and GetTime() - cancel.at < BUSY_TIMEOUT then
        ns.Say("Checking your auctions...")
        return
    end
    -- (a look at your auctions; the check of each follows by itself)
    cancel = { list = {}, checked = {}, step = "owned", at = GetTime() }
    if not ns.Ours(AH.QueryOwnedAuctions, {}) then
        cancel = nil
        ns.Say("The auction house wouldn't show your auctions.")
    end
    ns.Refresh()
end

-- ---------- answers ----------
ns.Listen("auctions", { "AUCTION_HOUSE_AUCTION_CREATED", "AUCTION_HOUSE_SHOW_ERROR", "AUCTION_HOUSE_POST_WARNING",
    "AUCTION_HOUSE_POST_ERROR", "OWNED_AUCTIONS_UPDATED", "AUCTION_CANCELED", "AUCTION_HOUSE_CLOSED" },
function(_, event, arg, ...)
    if event == "AUCTION_HOUSE_POST_WARNING" or event == "AUCTION_HOUSE_POST_ERROR" then
        ns.Trace(event .. " " .. tostring(arg) .. " " .. tostring((...)))
    end
    if event == "AUCTION_HOUSE_CLOSED" then
        post, cancel = nil, nil
    elseif event == "AUCTION_HOUSE_AUCTION_CREATED" and post and post.step == "posting" then
        Created(arg)
    elseif event == "AUCTION_HOUSE_POST_WARNING" and post and post.step == "posting" then
        -- (the auction house wants a yes first: the next press gives it)
        post.step, post.at = "confirm", GetTime()
        ns.Say("The auction house asks you to confirm: press Post again to post " .. What(post) .. " at "
            .. ns.Money(post.unit) .. " each.")
    elseif (event == "AUCTION_HOUSE_SHOW_ERROR" or event == "AUCTION_HOUSE_POST_ERROR") and post
        and (post.step == "posting" or post.step == "confirm") then
        Failed("The post didn't go through.")
    elseif event == "AUCTION_HOUSE_SHOW_ERROR" and cancel and cancel.step == "cancelling" then
        cancel.step = nil
        ns.Say("That auction didn't come down; press again to try again.")
    elseif event == "OWNED_AUCTIONS_UPDATED" and cancel and cancel.step == "owned" then
        cancel.list, cancel.step = Owned(), nil
        if #cancel.list == 0 then
            cancel.step = "done"
            ns.Say("You have no auctions up.")
        else
            C_Timer.After(0.5, CheckNext)
        end
    elseif event == "AUCTION_CANCELED" and cancel and cancel.undercut and arg == cancel.undercut.auctionID then
        local u, money = cancel.undercut, cancel.money or GetMoney()
        C_Timer.After(1, function() ns.Log("cancel", u.id, u.qty, 0, GetMoney() - money) end)
        ns.NoteCancel(arg)
        ns.Say("Took down " .. ns.ItemName(cancel.undercut.id) .. "; it comes back by mail. Checking the rest...")
        ns.Market().posted[arg] = nil
        cancel.undercut, cancel.step = nil, nil
        C_Timer.After(1, CheckNext)
    end
    ns.Refresh()
end)
