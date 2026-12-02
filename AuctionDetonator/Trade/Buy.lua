-- AuctionDetonator: buying. One click to get the real price, one click to confirm.
-- Buy.StartCommodity, Buy.Confirm MUST run inside a click handler (hardware event).
--
-- One purchase at a time. A purchase never stays stuck ("Buying..." forever, and every other Buy
-- refused): a quote you did not confirm gives way to a new Buy; a confirmed one ends when the game
-- answers (bought, failed, dropped by the busy auction house, blocked) or after ANSWER_SECONDS
-- without an answer. Then the screens search again, so you can buy again.
local ADDON_NAME, ns = ...

local Buy = {}
ns.Buy = Buy

local Plain = ns.Compat.Plain
Buy.PRICE_JUMP_WARNING = 1.02 -- warn when the real price is 2% over what you saw
Buy.ANSWER_SECONDS = 10       -- a confirmed purchase with no answer by then is over (timeout)
Buy.QUEUED_SECONDS = 30       -- ...unless the game put it in its queue: then this long
Buy.QUOTE_SECONDS = 20        -- a price asked and not given by then (its search waited) is over
Buy.ERROR_GRACE = 3           -- after an error of the game, this long for "You won an auction"

-- The words for a failed purchase: "someone was faster", or the game's reason when it gave one
-- (detail: an Enum.AuctionHouseError value).
function Buy.FailText(reason, detail)
  local L = ns.L
  if reason == "unavailable" then
    return L["BUY_FAILED_GONE"]
  elseif reason == "timeout" then
    return L["BUY_FAILED_TIMEOUT"]
  elseif reason == "dropped" then
    return L["BUY_FAILED_DROPPED"]
  elseif reason == "waiting" then
    return L["BUY_STILL_WAITING"]
  elseif reason == "price_up" then
    return L["BUY_FAILED_PRICE_UP"]
  elseif detail == "moved" then
    return L["BUY_FAILED_MOVED"] -- TBC, Classic Era: the game had another page (Scan/AHLegacy.lua)
  elseif type(detail) == "string" then
    return detail -- the game's own words
  end
  local enum = Enum and Enum.AuctionHouseError
  local name
  if detail ~= nil and enum then
    for key, value in pairs(enum) do
      if value == detail then
        name = key
      end
    end
  end
  if name == "ItemNotFound" or name == "NotFound" or name == "AuctionNotFound" then
    return L["BUY_FAILED_GONE"]
  end
  return L["BUY_FAILED"] .. (name and (" (" .. name .. ")") or "")
end

local pending = nil
-- True once the game wanted a key press for the confirm too (it can block an automatic one).
local autoConfirmBlocked = false

local function Clear()
  local job = pending
  pending = nil
  if job and job.timer then
    job.timer:Cancel()
    job.timer = nil
  end
  if ns.Throttle and ns.Throttle.Hold then
    ns.Throttle.Hold("buy", false) -- the searches and the Sniper go on
  end
  return job
end

-- A purchase sent and still without an answer.
local function InFlight()
  return pending ~= nil and pending.confirmed == true
end

-- Room for a new purchase: a quote you did not confirm gives way (you clicked another Buy). A
-- purchase already sent waits for its answer (at most ANSWER_SECONDS): the screen says so.
local function MakeRoom()
  if not pending then
    return true
  end
  if InFlight() then
    ns.Events.Fire("BuyWaiting", pending) -- not a failure: the screens just say "a moment"
    return false
  end
  Buy.Cancel()
  return true
end

-- No answer from the game in time: the purchase is over, the screens search again.
local function StartAnswerTimer(job, seconds)
  if job.timer then
    job.timer:Cancel()
  end
  if not (C_Timer and C_Timer.NewTimer) then
    return
  end
  job.timer = C_Timer.NewTimer(seconds or Buy.ANSWER_SECONDS, function()
    job.timer = nil
    if pending == job and job.confirmed then
      -- An automatic confirm with no answer: the game may want a key press and say nothing. The quote
      -- shows again, and the automatic confirm stays off.
      if job.autoConfirming then
        autoConfirmBlocked = true
        job.confirmed, job.autoConfirming = false, false
        ns.Throttle.Hold("buy", false) -- nothing out: the searches go on while it waits for your key
        ns.Events.Fire("BuyQuote", job)
        return
      end
      Clear()
      ns.Events.Fire("BuyFailed", "timeout", nil, job)
    end
  end)
end

-- No price in time (TBC, Classic Era: the item's search waited behind a read of the market): the
-- purchase is over, the next key press asks again. Before, it waited for good ("Buying...").
local function StartQuoteTimer(job)
  if not (C_Timer and C_Timer.NewTimer) then
    return
  end
  job.timer = C_Timer.NewTimer(Buy.QUOTE_SECONDS, function()
    job.timer = nil
    if pending == job and not job.confirmed then
      Buy.Cancel("timeout")
      ns.Events.Fire("BuyFailed", "timeout")
    end
  end)
end

-- Step 1 for stacks (commodities): ask the server for a quote.
-- opts.autoConfirm + opts.maxTotal: confirm by itself when the real total is not above maxTotal
-- (one key press = one purchase). If the game blocks that, the confirm button shows instead.
-- opts.maxUnit: the highest price per unit. TBC and Classic Era take only stacks at or under it, and
-- sell a stack whole: the total is checked against the units really quoted at that price.
function Buy.StartCommodity(itemID, quantity, expectedUnitPrice, opts)
  if ns.Compat.InCombat() or not quantity or quantity < 1 or not MakeRoom() then
    return false
  end
  pending = {
    kind = "commodity",
    itemID = itemID,
    quantity = quantity,
    expected = expectedUnitPrice,
    autoConfirm = opts and opts.autoConfirm,
    maxTotal = opts and opts.maxTotal,
    source = opts and opts.source,
    -- strict (fast buy): a real total over maxTotal cancels the purchase (someone bought the
    -- cheap ones first), instead of asking you to confirm the higher price.
    strict = opts and opts.strict,
    maxUnit = opts and opts.maxUnit,
  }
  local job = pending
  if ns.AH.SetPriceCap then
    ns.AH.SetPriceCap(itemID, job.maxUnit)
  end
  -- In the click: on TBC and Classic Era the price can come back inside this call; a price that
  -- comes later (the item's search first) waits for a key press to confirm.
  job.inClick = true
  local ok = pcall(ns.AH.StartCommoditiesPurchase, itemID, quantity)
  job.inClick = false
  if not ok then
    if pending == job then
      Clear()
    end
    ns.Events.Fire("BuyFailed", "error")
    return false
  end
  if pending == job and not job.total and not job.confirmed then
    StartQuoteTimer(job)
  end
  return true
end

-- Step 1 for single items: the price is already known.
-- quantity: the units of the auction (a whole stack on TBC and Classic Era), 1 when not given.
function Buy.PrepareItem(itemID, auctionID, buyout, source, quantity)
  if not auctionID or not buyout or not MakeRoom() then
    return false
  end
  quantity = math.max(1, quantity or 1)
  pending = {
    kind = "item",
    itemID = itemID,
    auctionID = auctionID,
    quantity = quantity,
    unitPrice = math.ceil(buyout / quantity),
    total = buyout,
    source = source,
  }
  ns.Events.Fire("BuyQuote", pending)
  return true
end

-- A bid (under the buyout, or on a listing without one). The confirm places it.
function Buy.PrepareBid(itemID, auctionID, amount, quantity)
  if not auctionID or not amount or amount < 1 or not MakeRoom() then
    return false
  end
  pending = {
    kind = "bid",
    itemID = itemID,
    auctionID = auctionID,
    quantity = quantity or 1,
    unitPrice = amount,
    total = amount,
  }
  ns.Events.Fire("BuyQuote", pending)
  return true
end

-- Step 2: confirm.
function Buy.Confirm()
  local job = pending
  if not job or not job.total then
    return false
  end
  if job.total > GetMoney() then
    Buy.Cancel("money")
    ns.Events.Fire("BuyFailed", "server", ERR_NOT_ENOUGH_MONEY)
    return false
  end
  -- Marked before the call: if the game blocks it, the blocked event clears the mark at once.
  job.confirmed = true
  job.moneyBefore = GetMoney() -- an error with the gold gone is a purchase (ERROR_GRACE)
  local ok
  if job.kind == "commodity" then
    ok = pcall(ns.AH.ConfirmCommoditiesPurchase, job.itemID, job.quantity)
  else
    ok = pcall(ns.AH.PlaceBid, job.auctionID, job.total)
  end
  if not ok then
    Clear()
    ns.Events.Fire("BuyFailed", "error")
    return false
  end
  if job.confirmed and pending == job then
    -- The purchase owns the auction house until its answer: no search, scan or Sniper round goes
    -- out next to it (Throttle.Hold; Clear lets go).
    if ns.Throttle and ns.Throttle.Hold then
      ns.Throttle.Hold("buy", true)
    end
    StartAnswerTimer(job)
  end
  return job.confirmed
end

-- why: the failure when a BuyFailed follows ("timeout", "price_up"); event BuyCancelled tells it.
function Buy.Cancel(why)
  local job = Clear()
  if job and job.kind == "commodity" and not job.confirmed and ns.AH.CancelCommoditiesPurchase then
    pcall(ns.AH.CancelCommoditiesPurchase)
  end
  if job then
    ns.Events.Fire("BuyCancelled", job, why) -- a purchase mode waiting for it ends (Trade/Purchase.lua)
  end
end

function Buy.GetPending()
  return pending
end

function Buy.IsWaiting()
  return InFlight()
end

ns.Events.OnGame("COMMODITY_PRICE_UPDATED", function(_, unitPrice, totalPrice, quantity)
  local job = pending
  if not job or job.kind ~= "commodity" then
    return
  end
  local legacy = ns.AH and ns.AH.legacy
  if job.timer and (legacy or not job.confirmed) then
    job.timer:Cancel() -- the price came
    job.timer = nil
  end
  if legacy then
    -- TBC, Classic Era: the page had changed when you confirmed, so the item was searched again and
    -- this is its new price. It waits for a key press again (the stacks can be others now).
    job.confirmed = false
  end
  job.unitPrice = tonumber(Plain(unitPrice))
  job.total = tonumber(Plain(totalPrice))
  job.quantity = tonumber(quantity) or job.quantity
  job.priceJumped = job.expected and job.unitPrice and job.unitPrice > job.expected * Buy.PRICE_JUMP_WARNING
  -- Whole stacks (TBC, Classic Era) can make more units than asked: the most they may cost is their
  -- units at the highest price per unit (before, a stack over the limit said "the price went up").
  if job.maxUnit and job.quantity then
    job.maxTotal = math.max(job.maxTotal or 0, job.quantity * job.maxUnit)
  end
  if job.strict and job.total and job.maxTotal and job.total > job.maxTotal then
    Buy.Cancel("price_up")
    ns.Events.Fire("BuyFailed", "price_up")
    return
  end
  -- The old auction house takes a bid only from a click or a key press: an automatic confirm
  -- outside the click would be blocked.
  local canConfirm = job.inClick or not (ns.AH and ns.AH.legacy)
  if job.autoConfirm and canConfirm and not autoConfirmBlocked and job.total and job.maxTotal and job.total <= job.maxTotal then
    job.autoConfirming = true
    if Buy.Confirm() or autoConfirmBlocked or pending ~= job then
      return -- bought, or blocked: the blocked event already asked for a key
    end
  end
  ns.Events.Fire("BuyQuote", job)
end)

-- The game blocked a confirm (it wants a key press of yours): the quote shows again, nothing is
-- stuck. An automatic confirm stays off from then on.
local function OnBlocked(_, addonName, functionName)
  addonName, functionName = Plain(addonName), Plain(functionName)
  local name = functionName and tostring(functionName) or nil
  if addonName ~= ADDON_NAME or not (pending and pending.confirmed) then
    return
  end
  -- TBC, Classic Era: the bids of one purchase go out one by one, and the game can block some of
  -- them (one per key press). Scan/AHLegacy.lua counts them: the ones that went out are bought, and
  -- it tells us here only when none went out.
  if ns.AH.IsPlacing and ns.AH.IsPlacing() then
    return
  end
  -- PlaceBid (C_AuctionHouse), PlaceAuctionBid (the old auction house of TBC and Classic Era).
  if name and not (name:find("Commodit", 1, true) or name:find("Bid", 1, true) or name:find("UNKNOWN", 1, true)) then
    return
  end
  if pending.autoConfirming then
    autoConfirmBlocked = true
  end
  if pending.timer then
    pending.timer:Cancel()
    pending.timer = nil
  end
  pending.confirmed, pending.autoConfirming = false, false
  ns.Throttle.Hold("buy", false) -- blocked: nothing went out
  ns.Events.Fire("BuyQuote", pending)
end
ns.Events.OnGame("ADDON_ACTION_BLOCKED", OnBlocked)
ns.Events.OnGame("ADDON_ACTION_FORBIDDEN", OnBlocked)

function Buy.IsAutoConfirmBlocked()
  return autoConfirmBlocked
end

-- A new purchase of the Sniper tries the automatic confirm again: one blocked confirm turned it off
-- for good (every purchase after it wanted a second key press).
function Buy.ResetAutoConfirm()
  autoConfirmBlocked = false
end

-- The game put the purchase in its queue (it was busy): it goes out later, so the answer comes later.
ns.Events.OnGame("AUCTION_HOUSE_THROTTLED_MESSAGE_QUEUED", function()
  if InFlight() and not pending.queued then
    pending.queued = true
    StartAnswerTimer(pending, Buy.QUEUED_SECONDS)
    ns.Events.Fire("BuyQueued", pending)
  end
end)

-- It went out: the usual wait for its answer from now.
ns.Events.OnGame("AUCTION_HOUSE_THROTTLED_MESSAGE_SENT", function()
  if InFlight() and pending.queued then
    pending.queued = false
    StartAnswerTimer(pending)
  end
end)

ns.Events.OnGame("COMMODITY_PRICE_UNAVAILABLE", function()
  if pending and pending.kind == "commodity" then
    local job = Clear()
    ns.Events.Fire("BuyFailed", "unavailable", nil, job)
  end
end)

ns.Events.OnGame("COMMODITY_PURCHASE_SUCCEEDED", function(_, units)
  if pending and pending.kind == "commodity" then
    local job = Clear()
    -- TBC and Classic Era: how many units came (some stacks can fail); else all of them.
    job.bought = tonumber(Plain(units)) or job.quantity
    ns.Events.Fire("Bought", job)
  end
end)

ns.Events.OnGame("COMMODITY_PURCHASE_FAILED", function()
  if pending and pending.kind == "commodity" then
    local job = Clear()
    ns.Events.Fire("BuyFailed", "server", nil, job)
  end
end)

ns.Events.OnGame("BID_ADDED", function()
  if pending and pending.kind == "bid" and pending.confirmed then
    ns.Events.Fire("BidPlaced", Clear())
  end
end)

ns.Events.OnGame("AUCTION_HOUSE_PURCHASE_COMPLETED", function(_, auctionID)
  -- A bid at or over the buyout buys the listing too.
  if pending and (pending.kind == "item" or pending.kind == "bid") and Plain(auctionID) == pending.auctionID then
    ns.Events.Fire("Bought", Clear())
  end
end)

-- The auction house was too busy (many searches, the Sniper) and dropped our message.
ns.Events.OnGame("AUCTION_HOUSE_THROTTLED_MESSAGE_DROPPED", function()
  if InFlight() then
    local job = Clear()
    ns.Events.Fire("BuyFailed", "dropped", nil, job)
  end
end)

-- The game's own notice: "You won an auction" (a buyout is a won auction) or "Bid placed". Some
-- purchases only get this notice, not AUCTION_HOUSE_PURCHASE_COMPLETED.
local function OnNotice(notification, auctionID)
  local kinds = Enum and Enum.AuctionHouseNotification
  local job = InFlight() and pending or nil
  if not (job and kinds and (job.kind == "item" or job.kind == "bid")) then
    return
  end
  notification, auctionID = Plain(notification), Plain(auctionID)
  if auctionID ~= nil and auctionID ~= job.auctionID then
    return
  end
  if notification == kinds.AuctionWon then
    ns.Events.Fire("Bought", Clear())
  elseif notification == kinds.BidPlaced and job.kind == "bid" then
    ns.Events.Fire("BidPlaced", Clear())
  end
end
ns.Events.OnGame("AUCTION_HOUSE_SHOW_NOTIFICATION", function(_, notification)
  OnNotice(notification, nil)
end)
ns.Events.OnGame("AUCTION_HOUSE_SHOW_FORMATTED_NOTIFICATION", function(_, notification, _, auctionID)
  OnNotice(notification, auctionID)
end)

-- Did the purchase take the gold? The money went down by its price (a stack: by at most its quote).
local function GoldGone(job)
  local before, total = job.moneyBefore, job.total
  if not (before and total and total > 0) then
    return false
  end
  local spent = before - GetMoney()
  if job.kind == "commodity" then
    return spent > 0 and spent <= total
  end
  return spent == total
end

local function Won(job)
  if job.kind == "commodity" then
    job.bought = job.bought or job.quantity
  end
  ns.Events.Fire("Bought", job)
end

-- 12/11/2026 (a player's screenshot): the game said "Internal auction error" (DatabaseError) and a
-- second later "You won an auction": the purchase had gone through. We ended it at the error and
-- said it did not work, and the notice that came after found nothing waiting. Now an error waits
-- ERROR_GRACE seconds: "You won", a purchase done, or the gold gone make it a purchase; else it failed.
local function ErrorOver(job)
  if pending ~= job then
    return -- an answer came in the meantime
  end
  Clear()
  if GoldGone(job) then
    Won(job)
    return
  end
  ns.Events.Fire("BuyFailed", "server", job.errored, job)
  ns.Print(Buy.FailText("server", job.errored))
end

ns.Events.OnGame("AUCTION_HOUSE_SHOW_ERROR", function(_, errorCode)
  local job = pending
  -- An error while a stack's price is being asked (not confirmed yet): no price will come. Over
  -- now, not after QUOTE_SECONDS (the owner's video: "Internal auction error", then a long wait).
  if job and job.kind == "commodity" and not job.confirmed and not job.total and not (ns.AH and ns.AH.legacy) then
    local code = Plain(errorCode)
    Buy.Cancel("error")
    ns.Events.Fire("BuyFailed", "server", code, job)
    return
  end
  if not (job and job.confirmed) or job.errored ~= nil then
    return
  end
  job.errored = Plain(errorCode) or false
  if job.timer then
    job.timer:Cancel()
    job.timer = nil
  end
  -- TBC, Classic Era: the old auction house counts its own errors (Scan/AHLegacy.lua): over at once.
  if not (ns.AH and ns.AH.legacy) and C_Timer and C_Timer.NewTimer then
    job.timer = C_Timer.NewTimer(Buy.ERROR_GRACE, function()
      job.timer = nil
      ErrorOver(job)
    end)
  else
    ErrorOver(job)
  end
end)

-- After an error: the gold went out, so the purchase went through.
ns.Events.OnGame("PLAYER_MONEY", function()
  local job = pending
  if job and job.confirmed and job.errored ~= nil and GoldGone(job) then
    Clear()
    Won(job)
  end
end)

-- WoW: Forever: "Item not found" in red, and no other answer, when the auction was bought first.
-- The purchase is over at once (it waited ANSWER_SECONDS for nothing).
ns.Events.OnGame("UI_ERROR_MESSAGE", function(_, _, message)
  if ns.AH and ns.AH.legacy then
    return -- the old auction house counts its own errors (Scan/AHLegacy.lua)
  end
  if InFlight() and ERR_ITEM_NOT_FOUND and Plain(message) == ERR_ITEM_NOT_FOUND then
    local job = Clear()
    ns.Events.Fire("BuyFailed", "unavailable", nil, job)
  end
end)

ns.Events.OnGame("AUCTION_HOUSE_CLOSED", function()
  if pending then
    Buy.Cancel()
  end
end)
