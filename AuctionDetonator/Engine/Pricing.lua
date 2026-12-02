-- AuctionDetonator: the price brain. Three modes, one rule set, no magic numbers in the UI.
--
--   fast, normal : one step (1 copper, or 1 silver when the server takes no copper) under the
--                  cheapest real listing that is not yours. Only a bait is skipped (a few units far
--                  under the market value).
--   profit       : the 7 day median, or one step under the cheapest if that is higher.
--
-- A troll is skipped too: a listing far over what the item sells for (TROLL_RATIO) or over what a
-- vendor always sells it for (VENDOR_BUY_RATIO). With no real sales (DB.ReliableValue) and one
-- price on sale, that price says nothing: never over the vendor's price, else no price at all.
--
-- The vendor never raises the price: when a vendor pays more than the auction house after the
-- cut, the result says so (belowVendor, sellToVendor) and the screens warn you. sellToVendor is
-- about what is on sale now (a troll counts, a bait does not); nothing on sale: what the scans saw.
local _, ns = ...

local Pricing = {}
ns.Pricing = Pricing

Pricing.MODES = { "fast", "normal", "profit" }
Pricing.DUMP_RATIO = 0.7 -- a listing under 70% of the median is a dump
-- Safety: never post under half of the market value. A listing under it (a 1 copper bait, a
-- posting mistake) is ignored when we look for "the cheapest", in every mode. But a price many
-- sell at is the real price, never a bait: BAIT_MAX_UNITS or more units from other sellers.
Pricing.GUARD_RATIO = 0.5
Pricing.GUARD_RATIO_NEW_BONUS = 0.25 -- a bonus never priced: the plain item's value, a lower bar
Pricing.BAIT_MAX_UNITS = 5
-- Over this, a listing is a troll and does not count: 4x what the item really sells for, or 2x
-- what a vendor always sells it for (nobody pays 700g for wood a vendor sells for 45s).
Pricing.TROLL_RATIO = 4
Pricing.VENDOR_BUY_RATIO = 2

-- The market value when it can be trusted (DB.ReliableValue), else nil.
local function Trusted(key)
  local value, _, reliable = ns.DB.ReliableValue(key)
  return reliable and value or nil
end

-- The lowest price we accept to post this item at, or nil when there is no trusted market value yet.
-- A bonus ("id:suffix") with no value of its own falls back to the plain item, so a typo like 1s on
-- a 10g item still needs a second press.
function Pricing.Guard(itemID, market)
  market = market or (itemID and Trusted(itemID))
  local ratio = Pricing.GUARD_RATIO
  if (not market or market <= 0) and type(itemID) == "string" then
    local base = tonumber(itemID:match("^(%d+):"))
    market = base and Trusted(base)
    ratio = Pricing.GUARD_RATIO_NEW_BONUS
  end
  if not market or market <= 0 then
    return nil
  end
  return math.floor(market * ratio)
end

-- Smallest unit price that still beats the vendor after the cut.
function Pricing.VendorFloor(vendor, cut)
  if not vendor or vendor <= 0 then
    return 1
  end
  cut = cut or ns.Compat.AH_CUT
  return math.ceil(vendor / (1 - cut))
end

-- The price ceiling over which a listing is a troll, or nil. market: a trusted market value.
function Pricing.Ceiling(market, vendorBuy)
  local ceiling = market and market > 0 and market * Pricing.TROLL_RATIO or nil
  if vendorBuy and vendorBuy > 0 then
    ceiling = math.min(ceiling or math.huge, vendorBuy * Pricing.VENDOR_BUY_RATIO)
  end
  return ceiling
end

-- Units of a listing from someone else that can be bought now (a bid only has no price to pay).
local function Others(row)
  if row.bidOnly then
    return 0
  end
  return (row.quantity or 0) - (row.mineQuantity or (row.mine and row.quantity) or 0)
end

-- listings: array sorted by unitPrice ascending: { unitPrice, quantity, mine (bool), mineQuantity }
-- Returns the cheapest price that has at least one unit from someone else, and if you hold it.
-- ignoreBelow: listings under this price are baits and do not count (third result = true when skipped).
-- ignoreAbove: listings over this price are trolls and do not count (fourth result = true when skipped).
function Pricing.CheapestOther(listings, ignoreBelow, ignoreAbove)
  if not listings then
    return nil, false, false, false
  end
  local mineIsCheapest, skipped, trolls = false, false, false
  for i = 1, #listings do
    local row = listings[i]
    local others = Others(row)
    if others > 0 and ignoreBelow and row.unitPrice < ignoreBelow and others < Pricing.BAIT_MAX_UNITS then
      skipped = true
    elseif others > 0 and ignoreAbove and row.unitPrice > ignoreAbove then
      trolls = true
    elseif others > 0 then
      return row.unitPrice, mineIsCheapest, skipped, trolls
    end
    if row.mine and i == 1 then
      mineIsCheapest = true
    end
  end
  return nil, mineIsCheapest, skipped, trolls
end

-- What sells before yours: the units other sellers ask less than `price` for, and in how many
-- listings (rows of the search) they are; plus, at your price, the rows the game lists above yours
-- (it lists them in the order they sell: Kerpeth's 4 at the same price, 15/11/2026). Your row is the
-- one with auctionID, else your first row at that price; with no row of yours found, the same price
-- is not counted. A bid-only listing has no price to pay. nil when there is nothing to compare.
function Pricing.Ahead(listings, price, auctionID)
  if not listings or not price or price <= 0 then
    return nil
  end
  local mineAt
  for i = 1, #listings do
    local row = listings[i]
    if row.unitPrice == price and row.mine and (not mineAt or (auctionID and row.auctionID == auctionID)) then
      mineAt = i
      if not auctionID or row.auctionID == auctionID then
        break
      end
    end
  end
  local units, rows = 0, 0
  for i = 1, #listings do
    local row = listings[i]
    local others = Others(row)
    if others > 0 and (row.unitPrice < price or (row.unitPrice == price and mineAt and i < mineAt)) then
      units, rows = units + others, rows + 1
    end
  end
  return units, rows
end

-- The one price other sellers ask when they all ask the same (one seller, or one wall), or nil.
function Pricing.LoneWall(listings)
  local price
  for i = 1, #(listings or {}) do
    local row = listings[i]
    if Others(row) > 0 then
      if price and row.unitPrice ~= price then
        return nil
      end
      price = row.unitPrice
    end
  end
  return price
end

-- The cheapest price from other sellers looks like a bait: few units, far under the next price.
function Pricing.LooksLikeBait(listings)
  local first, units
  for i = 1, #(listings or {}) do
    local row = listings[i]
    local others = Others(row)
    if others > 0 then
      if not first or row.unitPrice == first then
        first, units = row.unitPrice, (units or 0) + others
      else
        return units < Pricing.BAIT_MAX_UNITS and first < row.unitPrice * Pricing.GUARD_RATIO
      end
    end
  end
  return false
end

-- How many units from other sellers sell before a NEW auction at `price`: the cheaper ones and the
-- ones already at that price (a new auction goes behind them, 15/11/2026).
function Pricing.UnitsAhead(listings, price)
  local total = 0
  for i = 1, #(listings or {}) do
    local row = listings[i]
    if row.unitPrice <= price and not row.bidOnly then
      local others = (row.quantity or 0) - (row.mineQuantity or (row.mine and row.quantity) or 0)
      if others > 0 then
        total = total + others
      end
    end
  end
  return total
end

function Pricing.TotalUnits(listings)
  local total = 0
  for i = 1, #(listings or {}) do
    total = total + (listings[i].quantity or 0)
  end
  return total
end

-- input = { mode, listings, latest, median, vendor, cut, market, reliable, vendorBuy, step, commodity }
-- step: the smallest price step (Compat.PriceStep of the item's kind). Every price is a multiple of it.
-- market, reliable: the market value and if it can be trusted (DB.ReliableValue). A trusted one
--   turns the safety guard on. reliable == false: there are no sales to trust (none, or a few that
--   may be a troll's cancels). Without `reliable`, the market value and median given are trusted.
-- vendorBuy: what a vendor always sells the item for (DB.VendorBuy).
-- Returns a result table. result.unitPrice is nil when there is no data at all, or when it would
-- be a guess (result.unreliable: one seller, no real sales; you type the price).
-- The cheapest on sale is "far" from the market value at this factor (2: double, or half).
Pricing.FAR_FACTOR = 2

function Pricing.Suggest(input)
  local mode = input.mode or "normal"
  local vendor = input.vendor
  local median = input.median
  local commodity = input.commodity
  if commodity == nil and input.listings and input.listings[1] then
    commodity = input.listings[1].isCommodity
  end
  local step = input.step or ns.Compat.PriceStep(commodity)
  local function Down(v)
    return math.floor(v / step) * step
  end
  local function Up(v)
    return math.ceil(v / step) * step
  end
  local floor = Up(Pricing.VendorFloor(vendor, input.cut))
  local market = input.market
  local doubtful = input.reliable == false -- the caller says: no sales to trust
  local reliable = market ~= nil and not doubtful
  local vendorBuy = input.vendorBuy and input.vendorBuy > 0 and input.vendorBuy or nil
  if doubtful then
    median = nil -- the same few sales as the market value: no better
  end

  -- The guard as it is (half of the market): a 74c listing on an 89c market is no bait, even
  -- when posts go in whole silver.
  local guard = reliable and Pricing.Guard(nil, market) or nil
  local ceiling = Pricing.Ceiling(reliable and market or nil, vendorBuy)
  local lowest, mineIsCheapest, baitSkipped, trollSkipped = Pricing.CheapestOther(input.listings, guard, ceiling)
  local source = "live"
  if not lowest then
    lowest = input.latest
    source = lowest and "db" or nil
    if lowest and ceiling and lowest > ceiling then
      lowest, source, trollSkipped = nil, nil, true
    elseif lowest and guard and lowest < guard then
      lowest, source, baitSkipped = market, "market", true
    end
  end
  if not lowest and median then
    lowest = median
    source = "median"
  end
  if not lowest and not reliable and vendorBuy then
    lowest, source = vendorBuy + 1, "vendorBuy" -- only trolls on sale: at the vendor's price
  end

  local result = {
    mode = mode,
    lowest = lowest,
    median = median,
    vendor = vendor,
    floor = floor,
    source = source,
    mineIsCheapest = mineIsCheapest,
    guard = guard,
    baitSkipped = baitSkipped,
    trollSkipped = trollSkipped,
    listed = (Pricing.CheapestOther(input.listings)), -- the cheapest on sale, troll or not
  }
  -- Where a post starts (owner's decision, 08/11/2026): the cheapest on sale as it is, troll, bait
  -- or not, never a price the addon picked in secret. WoW: Forever: the same price; the old auction
  -- house: just under it. Far from what it usually sells for (the market value): a warning only.
  -- The market value itself is the suggestion, a price you pick (UI/SellTab.lua).
  if result.listed then
    local under = Down(result.listed - 1)
    result.cheapest = (ns.Compat.MatchesCheapest() or under < step) and result.listed or under
    if reliable then
      result.farAbove = result.listed > market * Pricing.FAR_FACTOR
      result.farBelow = result.listed * Pricing.FAR_FACTOR < market
    end
    if vendorBuy and not reliable and result.listed > vendorBuy then
      result.farAbove = true -- no real sales, and a vendor always sells it for less
    end
  end

  -- No real sales and one price on sale: it says nothing (a troll asks 700g for wood a vendor sells
  -- for 45s). With a vendor, the price stays under the vendor's (below); without one, you type it.
  if doubtful and not vendorBuy and Pricing.LoneWall(input.listings) then
    result.unreliable = true
    return result
  end
  if doubtful and Pricing.LooksLikeBait(input.listings) then
    result.unreliable = true
    return result
  end

  if not lowest then
    if vendor and vendor > 0 then
      -- No market data: list at 3x vendor so we never give the item away.
      result.unitPrice = math.max(floor, Up(vendor * 3))
      result.source = "vendor"
    end
    return result
  end

  -- WoW: Forever: the cheapest price itself (Compat.MatchesCheapest); TBC and Classic Era: just
  -- under it. Always a multiple of the step, never over the cheapest.
  local price = ns.Compat.MatchesCheapest() and Down(lowest) or Down(lowest - 1)
  if mode == "profit" and median then
    price = math.max(price, Down(median))
  end
  -- No real sales: never over what a vendor always sells it for.
  if not reliable and vendorBuy and price > vendorBuy then
    price, result.source = Down(vendorBuy), "vendorBuy"
  end
  -- A real price on sale (not a bait) is followed even under the guard: the market moved.
  -- A price from the history is not: never under half of the market value.
  if guard and price < guard and source ~= "live" then
    price = Up(guard)
    result.guardHit = true
  end
  if price < step then
    -- Under one step: never over the cheapest on sale (in whole silver an 85c listing became a 1s
    -- post). That listing proves the server takes its copper.
    price = (source == "live" and lowest < step) and lowest or step
  end
  result.belowVendor = price < floor

  -- If the whole market sits under the vendor floor, the vendor is the better deal. The market
  -- is what is on sale now, the price a post starts at: a troll counts (only a bait is skipped).
  -- With every listing over the troll ceiling `lowest` is a price of the history, and "the market
  -- is under the vendor price" came up with 47g 88s 88c the cheapest on sale and a 2g vendor
  -- (26/11/2026, Jamil's Plans: Frostguard, sold for about 2g): far over what it sells for is
  -- another warning (farAbove). Nothing on sale: `lowest`, what the scans saw.
  local onSale = Pricing.CheapestOther(input.listings, guard) or lowest
  result.sellToVendor = vendor ~= nil and vendor > 0 and onSale < floor
  result.unitPrice = price
  return result
end

-- Net copper you receive per unit after the cut.
function Pricing.Net(unitPrice, cut)
  return math.floor(unitPrice * (1 - (cut or ns.Compat.AH_CUT)))
end
