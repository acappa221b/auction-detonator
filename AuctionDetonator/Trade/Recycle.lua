-- AuctionDetonator: Recycle. Finds your undercut auctions, cancels them one key press at a time,
-- and puts the items first in line to post again when they come back. It also finds the auctions
-- you sell too cheap (nobody under you and room above): cancel and post again higher.
local _, ns = ...

local Recycle = {}
ns.Recycle = Recycle

local Plain = ns.Compat.Plain
local RETURN_WINDOW = 3 * 3600
-- "Post again higher": the new price must be 20% over yours, and win at least 1 silver after the cut
-- and the two deposits (the one you lose by cancelling and the one of the new post).
Recycle.RAISE_RATIO = 1.2
Recycle.RAISE_MIN = 100
-- No deposit on record: about this part of the vendor price, for each of the two posts.
Recycle.DEPOSIT_VENDOR_RATIO = 0.3

local state = {
  running = false,
  auctions = {},  -- owned auctions with .status = "checking" | "ok" | "undercut" | "unknown" | "cancelling"
  done = 0,
  total = 0,
}

local function Returning()
  return ns.Account.Me().returning
end

function Recycle.IsReturning(itemID)
  local when = Returning()[itemID]
  return when ~= nil and (time() - when) < RETURN_WINDOW
end

function Recycle.MarkReturning(itemID)
  if itemID then
    Returning()[itemID] = time()
  end
end

function Recycle.ClearReturning(itemID)
  Returning()[itemID] = nil
end

function Recycle.GetAuctions()
  return state.auctions
end

function Recycle.GetProgress()
  return state.done, state.total, state.running
end

function Recycle.IsLoading()
  return state.loading == true
end

-- True when at least one auction was compared with the others (not only read).
function Recycle.HasChecked()
  for _, auction in ipairs(state.auctions) do
    if auction.status and auction.status ~= "unchecked" then
      return true
    end
  end
  return false
end

-- Reads your auctions (no price search). A status already known for an auction stays.
function Recycle.Load()
  if state.running or state.loading or not ns.ahOpen then
    return false
  end
  state.loading = true
  state.loadToken = (state.loadToken or 0) + 1
  local token = state.loadToken
  if C_Timer and C_Timer.After then
    C_Timer.After(20, function()
      if state.loading and state.loadToken == token then
        state.loading = false
        ns.Events.Fire("RecycleChanged")
      end
    end)
  end
  ns.Owned.Query(function(list)
    if state.loadToken ~= token then
      return -- an old read
    end
    state.loading = false
    if state.running then
      return -- a check started meanwhile: its list wins
    end
    local before = {}
    for _, auction in ipairs(state.auctions) do
      before[auction.auctionID] = auction
    end
    for _, auction in ipairs(list) do
      local old = before[auction.auctionID]
      if old and old.status and old.status ~= "checking" then
        auction.status, auction.lowestOther = old.status, old.lowestOther
        auction.raiseTo, auction.raiseGain = old.raiseTo, old.raiseGain
        auction.ahead, auction.aheadListings = old.ahead, old.aheadListings
      else
        auction.status = "unchecked"
      end
    end
    state.auctions = list
    ns.Activity.SaveOwned(list)
    ns.Events.Fire("RecycleChanged")
  end)
  ns.Events.Fire("RecycleChanged")
  return true
end

-- What cancelling and posting again costs in deposits: the one you lose and the new one.
function Recycle.RepostCost(auction)
  local quantity = auction.quantity or 1
  local each = auction.itemID and ns.Ledger.LastDepositEach and ns.Ledger.LastDepositEach(auction.itemID)
  if not each then
    local basics = auction.itemID and ns.Compat.GetItemBasics(auction.itemID)
    each = (basics and basics.vendor or 0) * Recycle.DEPOSIT_VENDOR_RATIO
  end
  return math.ceil(each * quantity * 2)
end

-- Compares your price with the cheapest listing from someone else. "raise": nobody sells under
-- you and the price can go up (just under the next seller, never over the market value):
-- auction.raiseTo is the new price and auction.raiseGain what you win more, after the cut and the deposits.
-- An auction with a bid, or with no buyout, is never "raise": cancelling it costs the bid or loses a sale.
-- auction.ahead: how many units other sellers ask less for (they sell before yours), in
-- auction.aheadListings listings; nil when unknown (no listings read, or no buyout price).
function Recycle.Classify(auction, listings)
  auction.raiseTo, auction.raiseGain = nil, nil
  auction.ahead, auction.aheadListings = nil, nil
  if not listings then
    return "unknown", nil
  end
  local lowestOther = ns.Pricing.CheapestOther(listings)
  auction.ahead, auction.aheadListings = ns.Pricing.Ahead(listings, auction.unitPrice, auction.auctionID)
  if (auction.unitPrice or 0) <= 0 then
    return "ok", lowestOther
  end
  if lowestOther and lowestOther < auction.unitPrice then
    return "undercut", lowestOther
  end
  if auction.hasBid then
    return "ok", lowestOther
  end
  local step = ns.Compat.PriceStep(auction.isCommodity)
  local suffix = ns.Compat.KeyVariant(auction.itemKey, auction.itemID)
  local value, _, reliable
  if auction.itemID then
    value, _, reliable = ns.DB.ReliableValue(ns.DB.PriceKey(auction.itemID, suffix))
  end
  local market = reliable and value or nil -- a troll's cancel never raises your price
  -- The next seller's price (WoW: Forever), or one step under it (the old auction house).
  local target = lowestOther and (ns.Compat.MatchesCheapest() and lowestOther or lowestOther - step)
  if target and market then
    target = math.min(target, market)
  elseif not target then
    target = market
  end
  if target and target >= auction.unitPrice * Recycle.RAISE_RATIO then
    local raise = math.floor(target / step) * step
    local gain = (ns.Pricing.Net(raise) - ns.Pricing.Net(auction.unitPrice)) * (auction.quantity or 1)
      - Recycle.RepostCost(auction)
    if gain >= Recycle.RAISE_MIN then
      auction.raiseTo, auction.raiseGain = raise, gain
      return "raise", lowestOther
    end
  end
  return "ok", lowestOther
end

local function CheckGroups(groups, index)
  if index > #groups then
    state.running = false
    ns.Events.Fire("RecycleChanged")
    return
  end
  local group = groups[index]
  ns.ItemSearch.Search(group.itemKey, group.isCommodity, function(listings)
    for _, auction in ipairs(group.auctions) do
      auction.status, auction.lowestOther = Recycle.Classify(auction, listings)
      if auction.status == "undercut" then
        ns.Activity.Add("undercut", {
          item = auction.link and auction.link:match("%[(.-)%]") or ns.Search.NameOf(auction.itemID),
          itemID = auction.itemID, mine = auction.unitPrice, amount = auction.lowestOther,
          key = tostring(auction.auctionID),
        })
      end
    end
    state.done = state.done + 1
    ns.Events.Fire("RecycleChanged")
    CheckGroups(groups, index + 1)
  end)
end

function Recycle.Scan()
  if state.running or not ns.ahOpen then
    return false
  end
  state.running = true
  state.done, state.total = 0, 0
  state.auctions = {}
  ns.Events.Fire("RecycleChanged")
  ns.Owned.Query(function(list)
    state.auctions = list
    ns.Activity.SaveOwned(list)
    local groups, byKey = {}, {}
    for _, auction in ipairs(list) do
      auction.status = "checking"
      local key = auction.itemKey and string.format("%d:%d:%d", auction.itemKey.itemID or 0,
        auction.itemKey.itemLevel or 0, auction.itemKey.itemSuffix or 0)
      if key then
        local group = byKey[key]
        if not group then
          group = { itemKey = auction.itemKey, isCommodity = auction.isCommodity, auctions = {} }
          byKey[key] = group
          groups[#groups + 1] = group
        end
        group.auctions[#group.auctions + 1] = auction
      end
    end
    state.total = #groups
    ns.Events.Fire("RecycleChanged")
    CheckGroups(groups, 1)
  end)
  return true
end

local function FirstWith(status)
  for _, auction in ipairs(state.auctions) do
    if auction.status == status then
      return auction
    end
  end
  return nil
end

-- The next undercut auction (Enter cancels it).
function Recycle.NextUndercut()
  return FirstWith("undercut")
end

-- The next auction that can go higher. Only its own button cancels it, never Enter.
function Recycle.NextRaise()
  return FirstWith("raise")
end

function Recycle.CountRaise()
  local count = 0
  for _, auction in ipairs(state.auctions) do
    if auction.status == "raise" then
      count = count + 1
    end
  end
  return count
end

function Recycle.CountUndercut()
  local count = 0
  for _, auction in ipairs(state.auctions) do
    if auction.status == "undercut" then
      count = count + 1
    end
  end
  return count
end

function Recycle.CancelCost(auction)
  if not (auction and ns.AH.GetCancelCost) then
    return 0
  end
  local ok, cost = pcall(ns.AH.GetCancelCost, auction.auctionID)
  return ok and tonumber(Plain(cost)) or 0
end

-- MUST run inside a click or key handler. kind "raise" cancels the next auction that can go higher;
-- anything else, the next undercut one.
function Recycle.CancelNext(kind)
  if ns.Compat.InCombat() then
    return false
  end
  if kind == "raise" then
    return Recycle.CancelAuction(Recycle.NextRaise())
  end
  return Recycle.CancelAuction(Recycle.NextUndercut())
end

Recycle.CANCEL_WAIT = 15 -- seconds a cancel waits for the game's answer

-- MUST run inside a click or key handler: cancels this one auction.
function Recycle.CancelAuction(auction)
  if not auction or ns.Compat.InCombat() or auction.status == "cancelling" then
    return false
  end
  local ok = pcall(ns.AH.CancelAuction, auction.auctionID)
  if not ok then
    return false
  end
  local before = auction.status
  auction.status = "cancelling"
  ns.Events.Fire("RecycleChanged")
  -- The game can drop a cancel without a word: the row then said "Cancelling" for good, with its
  -- button off. No answer in time: the row is as it was, and you can try again.
  if C_Timer and C_Timer.After then
    C_Timer.After(Recycle.CANCEL_WAIT, function()
      if auction.status == "cancelling" then
        auction.status = before
        ns.Events.Fire("RecycleChanged")
      end
    end)
  end
  return true
end

ns.Events.OnGame("AUCTION_CANCELED", function(_, auctionID)
  auctionID = Plain(auctionID)
  for i, auction in ipairs(state.auctions) do
    if auction.auctionID == auctionID then
      Recycle.MarkReturning(auction.itemID)
      table.remove(state.auctions, i)
      ns.Events.Fire("RecycleChanged")
      return
    end
  end
end)

ns.Events.On("ItemReturned", function(_, itemID)
  Recycle.MarkReturning(itemID)
end)

ns.Events.OnGame("AUCTION_HOUSE_CLOSED", function()
  state.running = false
  state.loading = false
end)
