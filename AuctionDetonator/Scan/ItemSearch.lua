-- AuctionDetonator: search one item and read every listing (for selling, buying and recycling).
-- Each search goes through the one Throttle queue. Results also refresh the price database.
local _, ns = ...

local ItemSearch = {}
ns.ItemSearch = ItemSearch

local Plain = ns.Compat.Plain
local SEARCH_TIMEOUT = 12
-- The game can answer a search in parts: the first answer of a big item can come with no rows
-- yet. Until the game says the results are full, an empty answer waits for the next one (asking
-- for more at most MORE_ASKS times) instead of ending the search with "nothing on sale".
ItemSearch.MORE_ASKS = 3

local pending = nil -- { key, commodity, callback, timer }

local function Finish(listings)
  local job = pending
  if not job then
    return
  end
  pending = nil
  if job.timer then
    job.timer:Cancel()
  end
  ns.Throttle.Done(job.queued)
  -- A listing with copper in its price proves the server takes copper for this kind of item.
  if listings then
    for _, row in ipairs(listings) do
      if not row.bidOnly and row.unitPrice % 100 ~= 0 then
        ns.Compat.LearnCopper(row.isCommodity, true)
        break
      end
    end
  end
  if listings and #listings > 0 then
    local cheapest = ns.Pricing.CheapestOther(listings)
    -- An item with a random bonus ("of the Champion") saves its own price: written on the plain
    -- item, it became the price of every bonus.
    local suffix = ns.Compat.KeyVariant(job.key)
    -- TBC, Classic Era: a search reads the cheapest page only. Its price is right, its units are not
    -- all of them (saved as units, the rest looked sold).
    local partial = ns.AH.IsSearchPartial and ns.AH.IsSearchPartial(job.key.itemID)
    if cheapest and suffix ~= 0 then
      ns.DB.SetVariantSeen(job.key.itemID, suffix, cheapest, ns.Pricing.TotalUnits(listings), nil, nil, nil, nil,
        partial)
    elseif cheapest then
      ns.DB.SetSeen(job.key.itemID, cheapest, ns.Pricing.TotalUnits(listings), nil, nil, nil, partial)
    end
  end
  -- Keep a real link of each bonus: tooltips show its exact stats from now on.
  local suffix = ns.Compat.KeyVariant(job.key)
  if suffix ~= 0 then
    for _, row in ipairs(listings or {}) do
      if row.itemLink then
        ns.DB.SetVariantLink(job.key.itemID, suffix, row.itemLink)
        break
      end
    end
  end
  ns.Events.Fire("ItemSearched", job.key, listings)
  local ok, err = pcall(job.callback, listings, job.key)
  if not ok then
    ns.Debug("ItemSearch callback error", err)
  end
end

-- Cheapest first, and at one price in the game's order: the game lists the rows in the order they
-- sell, so a row above yours at your price sells before yours (Kerpeth, 15/11/2026: "Ahead" missed
-- them). table.sort alone does not keep the order of equal prices: row.order does.
local function SortListings(listings)
  for i, row in ipairs(listings) do
    row.order = i
  end
  table.sort(listings, function(a, b)
    if a.unitPrice ~= b.unitPrice then
      return a.unitPrice < b.unitPrice
    end
    return a.order < b.order
  end)
  return listings
end
ItemSearch.SortListings = SortListings

function ItemSearch.ReadCommodity(itemID)
  local listings = {}
  local count = Plain(ns.AH.GetNumCommoditySearchResults(itemID)) or 0
  for i = 1, count do
    local info = ns.AH.GetCommoditySearchResultInfo(itemID, i)
    local unitPrice = info and tonumber(Plain(info.unitPrice))
    if unitPrice then
      local buyout = tonumber(Plain(info.buyoutAmount))
      local nextBid = tonumber(Plain(info.minBid))
      listings[#listings + 1] = {
        unitPrice = unitPrice,
        quantity = Plain(info.quantity) or 0,
        mine = Plain(info.containsOwnerItem) == true,
        mineQuantity = Plain(info.numOwnerItems) or 0,
        auctionID = Plain(info.auctionID),
        timeLeftSeconds = Plain(info.timeLeftSeconds),
        isCommodity = true,
        buyout = buyout,
        nextBid = nextBid,
        bid = tonumber(Plain(info.bidAmount)),
        bidOnly = nextBid ~= nil and buyout == nil,
        -- TBC and Classic Era: one listing is one stack, bought whole (Scan/AHLegacy.lua).
        stackBuyout = tonumber(Plain(info.stackBuyout)),
      }
    end
  end
  return SortListings(listings)
end

-- One row of an item search is a group of identical auctions: "quantity" is how many, and
-- buyoutAmount is the price of ONE of them (what PlaceBid pays, what Blizzard's sell window shows
-- as the price per item). Never divide it by the quantity: 1s for 11 auctions is 1s each, not 9c.
function ItemSearch.ReadItem(itemKey)
  local listings = {}
  local count = Plain(ns.AH.GetNumItemSearchResults(itemKey)) or 0
  for i = 1, count do
    local info = ns.AH.GetItemSearchResultInfo(itemKey, i)
    local buyout = info and tonumber(Plain(info.buyoutAmount))
    local bid = info and tonumber(Plain(info.bidAmount))
    local nextBid = info and (tonumber(Plain(info.minBid)) or (bid and bid > 0 and bid + 1) or nil)
    if (buyout and buyout > 0) or nextBid then
      local quantity = Plain(info.quantity) or 1
      local mine = Plain(info.containsOwnerItem) == true
      local hasBuyout = buyout ~= nil and buyout > 0
      local price = hasBuyout and buyout or nextBid
      listings[#listings + 1] = {
        unitPrice = price,
        buyout = hasBuyout and buyout or nil,
        nextBid = nextBid,
        bid = bid,
        bidOnly = not hasBuyout,
        quantity = quantity,
        mine = mine,
        mineQuantity = mine and quantity or 0,
        auctionID = Plain(info.auctionID),
        itemLink = Plain(info.itemLink),
        timeLeftSeconds = Plain(info.timeLeftSeconds),
        isCommodity = false,
      }
    end
  end
  return SortListings(listings)
end

-- callback(listings or nil, itemKey). isCommodity may be nil when unknown.
-- opts.slot / opts.front: see Throttle.Enqueue (a newer search of the same slot replaces one still
-- waiting; its callback gets nil). The Sniper's picked deal uses both: its listings come first.
-- opts.timeout: seconds to wait for the answer (a purchase waits longer behind a read of the whole
-- market on TBC and Classic Era).
function ItemSearch.Search(itemKey, isCommodity, callback, opts)
  if not (ns.AH and ns.AH.SendSearchQuery) then
    callback(nil, itemKey)
    return
  end
  local timeout = opts and opts.timeout or SEARCH_TIMEOUT
  local queueOpts = opts and { slot = opts.slot, front = opts.front, timeout = opts.timeout, onReplaced = function()
    pcall(callback, nil, itemKey)
  end } or nil
  ns.Throttle.Enqueue(function(queued)
    if pending then
      -- A search that never answered: give up on it.
      local old = pending
      pending = nil
      pcall(old.callback, nil, old.key)
    end
    pending = { key = itemKey, commodity = isCommodity, callback = callback, queued = queued }
    if C_Timer and C_Timer.NewTimer then
      local job = pending
      job.timer = C_Timer.NewTimer(timeout, function()
        if pending == job then
          ns.Debug("ItemSearch timeout", itemKey.itemID)
          Finish(nil)
        end
      end)
    end
    ns.AH.SendSearchQuery(itemKey, ns.Compat.PriceSort(), true)
  end, "item", queueOpts)
end

-- The link of one bonus variant (its exact stats), from the saved ones. Without one, a single
-- search asks for it (once per variant) and callback(link) gets it. Returns the saved link or nil.
local asked = {}
function ItemSearch.BonusLink(itemKey, callback)
  local itemID = itemKey and tonumber(Plain(itemKey.itemID))
  local suffix = itemKey and tonumber(Plain(itemKey.itemSuffix)) or 0
  if not itemID or suffix == 0 then
    return nil
  end
  local link = ns.DB.GetVariantLink(itemID, suffix)
  if link or not ns.ahOpen then
    return link
  end
  local id = itemID .. ":" .. suffix
  if not asked[id] then
    asked[id] = true
    ItemSearch.Search(itemKey, false, function()
      local found = ns.DB.GetVariantLink(itemID, suffix)
      if found and callback then
        callback(found)
      end
    end)
  end
  return nil
end

function ItemSearch.IsBusy()
  return pending ~= nil
end

-- Are the results of this search complete? (true when the game cannot say.)
local function IsFull(commodity, arg)
  local check = commodity and ns.AH.HasFullCommoditySearchResults or ns.AH.HasFullItemSearchResults
  if not check then
    return true
  end
  local ok, full = pcall(check, arg)
  return not ok or Plain(full) ~= false
end

-- An answer came. Rows: done. No rows while the game says more is coming: ask for more and wait
-- for the next answer (the timeout still ends it).
local function OnAnswer(commodity, arg, listings)
  local job = pending
  if #listings == 0 and not IsFull(commodity, arg) and (job.asks or 0) < ItemSearch.MORE_ASKS then
    job.asks = (job.asks or 0) + 1
    local more = commodity and ns.AH.RequestMoreCommoditySearchResults or ns.AH.RequestMoreItemSearchResults
    if more then
      pcall(more, arg)
    end
    return
  end
  Finish(listings)
end

-- Either answer counts for the item searched: a stack (commodity) guessed as a single item, or the
-- other way round, still gets its listings (it waited for the timeout and showed nothing).
ns.Events.OnGame("COMMODITY_SEARCH_RESULTS_UPDATED", function(_, itemID)
  itemID = Plain(itemID)
  if pending and pending.key.itemID == itemID then
    OnAnswer(true, itemID, ItemSearch.ReadCommodity(itemID))
  end
end)

ns.Events.OnGame("ITEM_SEARCH_RESULTS_UPDATED", function(_, itemKey)
  if pending and ns.Compat.SameItemKey(pending.key, itemKey) then
    OnAnswer(false, itemKey, ItemSearch.ReadItem(itemKey))
  end
end)

ns.Events.OnGame("AUCTION_HOUSE_CLOSED", function()
  if pending then
    local job = pending
    pending = nil
    if job.timer then
      job.timer:Cancel()
    end
  end
end)
