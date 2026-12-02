-- AuctionDetonator: the Sniper's purchase mode. From your key press (Enter, the Buy button, a
-- right-click with fast buy) to the end of that purchase, the purchase owns the auction house: the
-- Sniper pauses (no round, no other query), the item is searched now, bought at the price you asked,
-- and the game's answer is awaited. A purchase that did not go through searches the item again: still
-- on sale at that price, it waits for your next key press (the game takes a bid only from one); gone,
-- the deal leaves the list. Then the Sniper sniffs again. Before, a round ran over the purchase, a
-- failure left the deal in the list, and its message was gone a moment later.
--
--   search: the listings were old: the item is searched first, then ready.
--   ready:  on sale at your price: the next key press buys (READY_WAIT seconds at most).
--   buying: sent; it ends with Bought, a bid placed, or BuyFailed (every reason), which goes to verify.
--   verify: searched again: on sale, ready again (RETRIES times at most); none left, gone (the end).
-- It never buys by itself: Trade/Buy.lua buys, always from your key press.
--
-- 13/11/2026 (the owner's video): one right-click buys. A stack (a commodity) goes out in the key
-- press even before its listings came: the game finds the units, and only your price is bought
-- (strict). A single item uses listings read up to FRESH seconds before (an auction gone since fails
-- and is checked again). Never more units than your gold pays for: 3430 Silk Cloth with 83 silver
-- got "Internal auction error" and a purchase stuck on "checking". The check after a failure waits
-- VERIFY_WAIT seconds for its answer, once: then it says so and ends.
local _, ns = ...

local Purchase = {}
ns.Purchase = Purchase

local L = ns.L

Purchase.FRESH = 30         -- listings at most this many seconds old are bought in the key press
Purchase.VERIFY_WAIT = 8    -- the check after a failure: this long for its answer, once
Purchase.READY_WAIT = 15    -- ready and no key press for this long: the purchase ends
Purchase.WATCHDOG = 40      -- a purchase never lasts longer than this
Purchase.RETRIES = 2        -- after a failure, ready again at most this many times
Purchase.READING_WAIT = 40  -- TBC, Classic Era: its search waits this long behind a getAll being read
Purchase.HOLD = 6           -- seconds its last line stays on the status line

local OWNER = "purchase" -- what it tells Sniper.Suspend and the old auction house's lock
local p = nil -- the purchase: { deal, name, cap, limit, step, listings, listingsAt, retries, ... }

local function F(copper)
  return ns.Util.FormatMoney(copper or 0)
end

-- How many units from others are at or under maxPrice (bid-only listings left out), and the cheapest
-- such listing.
function Purchase.CheapUnits(listings, maxPrice)
  local units, first = 0, nil
  for _, row in ipairs(listings or {}) do
    if row.unitPrice <= maxPrice and not row.mine and not row.bidOnly then
      units = units + row.quantity - (row.mineQuantity or 0)
      first = first or row
    end
  end
  return units, first
end

-- tone: "info", "ok" or "bad". The Sniper tab shows the line (event PurchaseChanged); no text: only
-- the state changed (the row's tag, the panel).
local function Say(text, tone, hold)
  ns.Events.Fire("PurchaseChanged", text, tone, hold)
end

local function Cancel(timer)
  if timer then
    timer:Cancel()
  end
end

local function After(seconds, fn)
  return C_Timer and C_Timer.NewTimer and C_Timer.NewTimer(seconds, fn) or nil
end

-- A price asked and not confirmed yet, of this purchase's item: it waits for a key press.
local function WaitingQuote(mine)
  local job = ns.Buy.GetPending()
  if job and job.total and not job.confirmed and job.kind ~= "bid" and job.itemID == mine.deal.itemID then
    return job
  end
  return nil
end

-- The end, whatever it was: the auction house is free and the Sniper sniffs again.
local function Finish(text, tone)
  local done = p
  if not done then
    return
  end
  p = nil
  Cancel(done.watchdog)
  Cancel(done.readyTimer)
  if ns.AH.Unlock then
    ns.AH.Unlock(OWNER)
    ns.AH.ReleaseList() -- the item's page is not needed anymore: the rounds need not wait for it
  end
  local resumed = done.suspended and ns.Sniper.Resume(OWNER)
  if text and resumed then
    text = text .. " " .. L["PURCHASE_SNIFFING"]
  end
  Say(text, tone, text and Purchase.HOLD or nil)
end

local Search -- below

local function Ready(mine, text)
  mine.step = "ready"
  Cancel(mine.readyTimer)
  mine.readyTimer = After(Purchase.READY_WAIT, function()
    if p == mine and mine.step == "ready" then
      mine.ending = true
      if WaitingQuote(mine) then
        ns.Buy.Cancel()
      end
      Finish(L["PURCHASE_IDLE"], "info")
    end
  end)
  Say(text, "ok")
end

-- None left at your price: off the list, and the next rounds do not bring it back as new for a while
-- (their answer can be older than this search).
local function Gone(mine)
  local deal = mine.deal
  ns.Sniper.RemoveDeal(deal.key)
  ns.Sniper.ForgetScanDeal(deal, mine.listings)
  ns.Sniper.Suppress(deal)
  Finish(mine.capGiven and string.format(L["SNIPER_FAST_GONE"], F(mine.cap))
    or string.format(L["PURCHASE_GONE"], mine.name), "bad")
end

-- The listings of a search came (nil: no answer).
local function Searched(mine, listings)
  if listings == nil then
    if mine.step == "verify" then
      Finish(string.format(L["PURCHASE_NO_ANSWER"], mine.name), "bad") -- never stuck on "checking"
      return
    end
    if not mine.searchRetried then
      mine.searchRetried = true -- no answer is no proof it is gone: once more
      Search(mine)
      return
    end
    Finish(L["SEARCH_FAILED"], "bad")
    return
  end
  mine.searchRetried = nil
  mine.listings, mine.listingsAt = listings, GetTime()
  local units, first = Purchase.CheapUnits(listings, mine.cap)
  if units == 0 then
    Gone(mine)
    return
  end
  if mine.step == "verify" then
    mine.retries = mine.retries + 1
    if mine.retries > Purchase.RETRIES then
      Finish(string.format(L["PURCHASE_GAVE_UP"], mine.name, mine.retries), "bad")
      return
    end
    Ready(mine, string.format(L["PURCHASE_AGAIN"], mine.name, F(first.unitPrice)))
  else
    Ready(mine, string.format(L["PURCHASE_READY"], mine.name, F(mine.cap)))
  end
end

function Search(mine)
  local wait = mine.reading and Purchase.READING_WAIT or (mine.step == "verify" and Purchase.VERIFY_WAIT) or nil
  local opts = { front = true, slot = OWNER, timeout = wait }
  ns.ItemSearch.Search(mine.deal.itemKey, nil, function(listings)
    if p == mine then
      Searched(mine, listings)
    end
  end, opts)
end

-- Searched again after a failure (every reason: gone, timeout, dropped, the page moved, an error).
local function Verify(mine, reason, detail)
  mine.step = "verify"
  Cancel(mine.readyTimer)
  ns.Debug("Purchase: did not go through,", ns.Buy.FailText(reason, detail))
  Say(string.format(L["PURCHASE_CHECKING"], mine.name), "bad")
  Search(mine)
end

-- How many units at this price your gold pays for.
function Purchase.Affordable(unitPrice)
  unitPrice = tonumber(unitPrice)
  if not (unitPrice and unitPrice > 0 and GetMoney) then
    return math.huge
  end
  return math.floor((tonumber(ns.Compat.Plain(GetMoney())) or 0) / unitPrice)
end

-- Not even one at that price: nothing goes to the game.
local function NoGold(mine, price)
  Finish(string.format(L["PURCHASE_NO_GOLD"], mine.name, F(price)), "bad")
end

-- Sent: "Buying...", or how many your gold pays for when that is less than you asked.
local function SayBuying(mine, units, asked)
  if units < asked then
    Say(string.format(L["PURCHASE_BUYING_GOLD"], units, mine.name), "info")
  else
    Say(string.format(L["PURCHASE_BUYING"], mine.name), "info")
  end
end

-- A stack, without its listings (one right-click): the game finds the units at your price. Only on
-- the modern auction house (the old one finds a stack by its page).
function Purchase.CanStartBlind(deal)
  if not (deal and deal.itemKey) or ns.Compat.IsLegacyAH() or not ns.AH.GetItemKeyInfo then
    return false
  end
  local ok, info = pcall(ns.AH.GetItemKeyInfo, deal.itemKey)
  return ok and type(info) == "table" and ns.Compat.Plain(info.isCommodity) == true
end

local function Sent(mine, ok, units, asked)
  if p ~= mine or mine.step ~= "buying" then
    return -- it ended in the call (bought, failed)
  end
  local pending = ns.Buy.GetPending()
  if pending and pending.itemID == mine.deal.itemID then
    mine.job = pending -- ours (not another screen's purchase still waiting for its answer)
  end
  local quote = WaitingQuote(mine)
  if quote then
    -- The price waits for a key press (the game blocked the confirm, or on TBC and Classic Era the
    -- item's page had to be searched first): the next one sends it.
    Ready(mine, string.format(L["PURCHASE_AGAIN"], mine.name, F(quote.unitPrice)))
  elseif ok then
    SayBuying(mine, units, asked)
  else
    -- Nothing went out: the last purchase still waits for its answer. The next key press tries again.
    Ready(mine, ns.Buy.FailText("waiting"))
  end
end

-- In your key press, a stack with no listings yet: as many as you asked (and your gold pays for) at
-- your price at most; a higher total is not bought, and the item is checked (then ready).
local function TryBuyBlind(mine)
  local deal = mine.deal
  local asked = math.max(1, math.floor(tonumber(mine.limit) or 1))
  local units = math.min(asked, Purchase.Affordable(mine.cap))
  if units < 1 then
    NoGold(mine, mine.cap)
    return
  end
  mine.step = "buying"
  Cancel(mine.readyTimer)
  mine.pressing = true
  local ok = ns.Buy.StartCommodity(deal.itemID, units, mine.cap, { autoConfirm = true, maxTotal = units * mine.cap,
    maxUnit = mine.cap, source = "sniper", strict = true })
  mine.pressing = false
  Sent(mine, ok, units, asked)
end

-- In your key press: the purchase goes out (a stack's price is asked and confirmed by itself when it
-- fits; a single item is bought by its auction).
local function TryBuy(mine)
  local deal = mine.deal
  local units, first = Purchase.CheapUnits(mine.listings, mine.cap)
  if units == 0 or not first then
    Gone(mine)
    return
  end
  local asked = math.min(units, mine.limit or units)
  units = asked
  if first.isCommodity then
    units = math.min(units, Purchase.Affordable(mine.cap))
    if units < 1 then
      NoGold(mine, first.unitPrice)
      return
    end
  elseif (first.buyout or 0) > Purchase.Affordable(1) then
    NoGold(mine, first.buyout)
    return
  end
  mine.step = "buying"
  Cancel(mine.readyTimer)
  mine.pressing = true -- the quote of this call is no "ready" (BuyQuote below)
  local ok
  if first.isCommodity then
    -- At your price only (strict): a higher total (someone bought the cheap ones) fails and is
    -- searched again, never bought.
    ok = ns.Buy.StartCommodity(deal.itemID, units, first.unitPrice, { autoConfirm = true, maxTotal = units * mine.cap,
      maxUnit = mine.cap, source = "sniper", strict = true })
  else
    ok = ns.Buy.PrepareItem(deal.itemID, first.auctionID, first.buyout, "sniper") and ns.Buy.Confirm()
  end
  mine.pressing = false
  Sent(mine, ok, units, asked)
end

local function Begin(deal, opts)
  local mine = { deal = deal, name = opts.name or ("item:" .. tostring(deal.itemID)), cap = opts.cap or deal.maxPrice,
    capGiven = opts.cap ~= nil, limit = opts.limit, retries = 0, listings = opts.listings,
    listingsAt = opts.listingsAt or -math.huge }
  p = mine
  ns.Buy.ResetAutoConfirm()
  mine.suspended = ns.Sniper.Suspend(OWNER)
  if ns.AH.Lock then
    ns.AH.Lock(OWNER, deal.itemID) -- TBC, Classic Era: only this purchase's queries go now
  end
  mine.reading = ns.Market.MakeRoomForPurchase() == "reading"
  mine.watchdog = After(Purchase.WATCHDOG, function()
    if p == mine then
      mine.ending = true
      if WaitingQuote(mine) then
        ns.Buy.Cancel()
      end
      Finish(L["PURCHASE_TIMEOUT"], "bad")
    end
  end)
  local fresh = mine.listings ~= nil and GetTime() - mine.listingsAt <= Purchase.FRESH
  local _, first = Purchase.CheapUnits(mine.listings, mine.cap)
  -- Fresh listings: bought in this key press. A stack can always start in it: the server gives its
  -- real price, and only your price is bought.
  if fresh or (first and first.isCommodity) then
    TryBuy(mine)
    return
  end
  -- No listings yet, a stack: it goes out in this key press too (one right-click buys).
  if not first and Purchase.CanStartBlind(deal) then
    TryBuyBlind(mine)
    return
  end
  mine.step = "search"
  Say(string.format(L["PURCHASE_SEARCHING"], mine.name), "info")
  Search(mine)
end

-- One key press (or click) for a deal. MUST run from it: the game buys only from a key press.
-- opts: name (what the screen calls it), listings and listingsAt (GetTime) of the deal's last search,
-- cap (fast buy: the price on the list, never more), limit (how many at most).
function Purchase.Press(deal, opts)
  if not deal then
    return
  end
  opts = opts or {}
  if p and p.deal.key ~= deal.key then
    Purchase.Cancel() -- another deal: that purchase ends
  end
  if not p then
    Begin(deal, opts)
    return
  end
  local mine = p
  if mine.step == "ready" then
    if WaitingQuote(mine) then
      mine.step = "buying"
      Cancel(mine.readyTimer)
      mine.pressing = true
      local sent = ns.Buy.Confirm()
      mine.pressing = false
      local quote = WaitingQuote(mine)
      if p == mine and mine.step == "buying" then
        if sent then
          Say(string.format(L["PURCHASE_BUYING"], mine.name), "info")
        elseif quote then
          Ready(mine, string.format(L["PURCHASE_AGAIN"], mine.name, F(quote.unitPrice)))
        end
      end
      return
    end
    TryBuy(mine)
  elseif mine.step == "buying" then
    Say(ns.Buy.FailText("waiting"), "info")
  else
    Say(string.format(L["PURCHASE_SEARCHING"], mine.name), "info") -- its search is on its way
  end
end

-- Esc, another deal: the purchase ends (one already sent still gets its answer).
function Purchase.Cancel()
  local mine = p
  if not mine then
    return
  end
  mine.ending = true
  if WaitingQuote(mine) then
    ns.Buy.Cancel()
  end
  Finish(L["PURCHASE_STOPPED"], "info")
end

function Purchase.IsActive()
  return p ~= nil
end

-- The step of the purchase of this deal ("search", "ready", "buying", "verify"), or nil.
function Purchase.StepOf(deal)
  return p and deal and p.deal.key == deal.key and p.step or nil
end

-- The deal being bought, its last listings and when they came (GetTime), or nil.
function Purchase.Current()
  if not p then
    return nil
  end
  return p.deal, p.listings, p.listingsAt
end

ns.Events.On("Bought", function(job)
  if p and job and job.itemID == p.deal.itemID then
    Finish(string.format(L["PURCHASE_BOUGHT"], job.bought or job.quantity or 0, p.name, F(job.total)), "ok")
  end
end)

ns.Events.On("BidPlaced", function(job)
  if p and job and job.itemID == p.deal.itemID then
    Finish(string.format(L["BID_PLACED"], F(job.total)), "ok")
  end
end)

ns.Events.On("BuyFailed", function(reason, detail)
  if p and p.step == "buying" then
    Verify(p, reason, detail)
  end
end)

-- The price came after the key press (TBC, Classic Era: the item's search went first), or the game
-- blocked the confirm: the next key press confirms it.
-- The game put the purchase in its queue: it waits there (the answer comes later).
ns.Events.On("BuyQueued", function()
  if p then
    Say(L["BUY_QUEUED"], "info")
  end
end)

ns.Events.On("BuyQuote", function(job)
  local mine = p
  if mine and not mine.pressing and mine.step == "buying" and job and job.itemID == mine.deal.itemID
    and job.total and not job.confirmed then
    mine.job = job
    Ready(mine, string.format(L["PURCHASE_AGAIN"], mine.name, F(job.unitPrice)))
  end
end)

-- Another screen dropped this purchase's price (a new Buy, leaving its view): the purchase ends. A
-- cancel with a reason (no price in time, the price went up) is a failure instead: BuyFailed follows,
-- and the item is checked again.
ns.Events.On("BuyCancelled", function(job, why)
  local mine = p
  if mine and not mine.pressing and not mine.ending and job == mine.job and why == nil then
    Finish(L["PURCHASE_STOPPED"], "info")
  end
end)

-- The Sniper stopped, or started again, under the purchase: it ends too.
ns.Events.On("SniperChanged", function()
  if p and p.suspended and ns.Sniper.SuspendedBy() ~= OWNER then
    p.suspended = false
    Finish(L["PURCHASE_STOPPED"], "info")
  end
end)

ns.Events.OnGame("AUCTION_HOUSE_CLOSED", function()
  if p then
    p.ending = true
    Finish(nil)
  end
end)