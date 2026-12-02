-- AuctionDetonator: KABOOM Opportunities. Gold lying on the market, from the price database.
-- One item can pay in three ways. Each way is its own type, and one item can have all three:
--
--   ah     : listed far under its market value. Buy it and post it again.
--   vendor : listed under what a vendor pays. Buy it and sell it to any NPC.
--   de     : listed under what its disenchant materials sell for. Buy it, disenchant, sell the dust.
--
-- The same rules make the GREAT DEAL marks in the tooltip and the types of the Sniper.
local _, ns = ...

local Opps = {}
ns.Opportunities = Opps

Opps.FRESH_SECONDS = 2 * 3600   -- only trust prices from the last 2 hours
Opps.FLIP_RATIO = 0.7           -- ah: listed under 70% of the market value
Opps.MIN_PROFIT = 100           -- ah and de: at least 1 silver per unit
Opps.MIN_HISTORY_DAYS = 2       -- ah: a market value needs sales seen on 2 days (or see MarketFor)
Opps.YOUNG_HOURS = 6            -- one day of sales: never over the cheapest of the last 6 hours of scans
Opps.YOUNG_SAMPLES = 3          -- ...seen in 3 scans or more
Opps.VENDOR_MIN_PROFIT = 50     -- vendor: at least 50 copper per unit...
Opps.VENDOR_MIN_SHARE = 0.10    -- ...and at least 10% of what you pay
Opps.MAX_ROWS = 300

Opps.KINDS = { "ah", "vendor", "de" }
Opps.COLORS = { ah = "|cffff9a20", vendor = "|cff40ff40", de = "|cffff66cc" }

-- The market value a flip may trust, and true when it rests on one day of sales only (young).
-- Sales on 2 days: the value. One day only (a new game: every scan of the owner was on one day,
-- 05/11/2026, and the Sniper showed nothing): the value only when the Sell screen trusts it too
-- (DB.ReliableValue: 3 sales, or a sale of yours), some of it left the auction house in the last
-- 24 hours, and never over the middle of the cheapest prices of the last hours of scans: on a new
-- market prices fall fast, and yesterday's price is no deal today. An item with bonuses: its own
-- bonus's sales on 2 days only.
-- read = true: `market` and `days` are what DB.GetMarketValue (or GetVariantMarketValue) gave, read
-- already by the caller (the Sniper reads an item's history once per row: each read unpacks it).
function Opps.MarketFor(itemID, suffix, read, market, days)
  suffix = tonumber(suffix) or 0
  if suffix ~= 0 then
    if not read then
      market, days = ns.DB.GetVariantMarketValue(itemID, suffix)
    end
    return (days or 0) >= Opps.MIN_HISTORY_DAYS and market or nil, false
  end
  if ns.DB.HasVariants(itemID) then
    return nil, false
  end
  if not read then
    market, days = ns.DB.GetMarketValue(itemID)
  end
  if not market then
    return nil, false
  end
  if (days or 0) >= Opps.MIN_HISTORY_DAYS then
    return market, false
  end
  local _, _, reliable = ns.DB.ReliableValue(itemID)
  if not reliable or (ns.DB.SoldLast24h(itemID) or 0) <= 0 then
    return nil, false
  end
  local prices = {}
  for _, sample in ipairs(ns.DB.GetSamples(itemID, Opps.YOUNG_HOURS)) do
    if sample.price and sample.price > 0 then
      prices[#prices + 1] = sample.price
    end
  end
  if #prices < Opps.YOUNG_SAMPLES then
    return nil, false
  end
  table.sort(prices)
  local middle = prices[math.floor((#prices + 1) / 2)]
  return math.min(market, middle), true
end

-- What one unit bought now at `price` pays, in each way to sell it.
-- opts = { flipRatio, minProfit } (the Sniper uses its own margins). opts.kinds = { ah = true, ... }:
-- only these ways are judged (nil = all three); opts.market: the market value MarketFor gave, read
-- already (opts.marketRead = true), so it is not read again.
-- Returns profits = { ah = copper, vendor = copper, de = copper } (only the ways that pay),
-- the best kind and its profit.
function Opps.Evaluate(itemID, price, opts)
  local profits = {}
  if not (itemID and price and price > 0) then
    return profits
  end
  opts = opts or {}
  local minProfit = opts.minProfit or Opps.MIN_PROFIT
  -- An item with random bonuses: only the price of the same bonus counts (opts.suffix). Without
  -- it, one price for every bonus is not real: no AH flip.
  local kinds = opts.kinds
  local market
  if not kinds or kinds.ah then
    if opts.marketRead then
      market = opts.market
    else
      market = Opps.MarketFor(itemID, opts.suffix)
    end
  end
  if market and price <= market * (opts.flipRatio or Opps.FLIP_RATIO) then
    local profit = ns.Pricing.Net(market) - price
    if profit >= minProfit then
      profits.ah = profit
    end
  end
  local vendor = (not kinds or kinds.vendor) and ns.Compat.GetVendorPrice(itemID, true)
  if vendor and vendor > price then
    local profit = vendor - price
    if profit >= Opps.VENDOR_MIN_PROFIT and profit >= price * Opps.VENDOR_MIN_SHARE then
      profits.vendor = profit
    end
  end
  local Dis = ns.Disenchant
  if Dis and Dis.Supported and Dis.Supported() and (not kinds or kinds.de) then
    local value, complete = Dis.Value(itemID)
    if value and complete and value > 0 then
      local profit = ns.Pricing.Net(value) - price
      if profit >= minProfit then
        profits.de = profit
      end
    end
  end
  local bestKind, bestProfit
  for _, kind in ipairs(Opps.KINDS) do
    if profits[kind] and (not bestProfit or profits[kind] > bestProfit) then
      bestKind, bestProfit = kind, profits[kind]
    end
  end
  return profits, bestKind, bestProfit
end

-- "AH  NPC  DE", each in its own color, for the kinds that pay (and are switched on). Two spaces
-- apart: one space ran the tags into each other.
function Opps.TagText(profits, enabled)
  local parts = {}
  for _, kind in ipairs(Opps.KINDS) do
    if profits and profits[kind] and (not enabled or enabled[kind]) then
      parts[#parts + 1] = Opps.COLORS[kind] .. ns.L["TAG_" .. string.upper(kind)] .. "|r"
    end
  end
  return table.concat(parts, "  ")
end

-- The best profit among the kinds that are switched on.
function Opps.BestOf(profits, enabled)
  local bestKind, bestProfit
  for _, kind in ipairs(Opps.KINDS) do
    local profit = profits and profits[kind]
    if profit and (not enabled or enabled[kind]) and (not bestProfit or profit > bestProfit) then
      bestKind, bestProfit = kind, profit
    end
  end
  return bestKind, bestProfit
end

-- Every opportunity of the whole market (the last scan), best profit first.
-- enabled = { ah = true, vendor = true, de = true } (nil = all). accept(itemID): more filters.
-- Returns rows { itemID, buy, quantity, profits, kind, profit }, and how many of each kind.
-- An item with random bonuses ("Scouting Cloak of the Owl") is one row per bonus, each with its
-- own price and item key (suffix, level): the plain item has no listing of its own, so a deal of
-- the plain item could never be bought (it showed, and the search found nothing).
function Opps.Ranked(enabled, accept)
  local out, counts = {}, { ah = 0, vendor = 0, de = 0 }
  local cutoff = time() - Opps.FRESH_SECONDS
  local function Consider(itemID, record, suffix)
    if ns.DB.IsGone(record) or (record.t or 0) < cutoff or not record.m then
      return -- gone: the last whole scan or a search did not find it on sale
    end
    local profits = Opps.Evaluate(itemID, record.m, suffix ~= 0 and { suffix = suffix } or nil)
    for _, kind in ipairs(Opps.KINDS) do
      if profits[kind] then
        counts[kind] = counts[kind] + 1
      end
    end
    local kind, profit = Opps.BestOf(profits, enabled)
    if kind then
      out[#out + 1] = { itemID = itemID, suffix = suffix, level = record.lv, buy = record.m,
        quantity = record.q or 0, profits = profits, kind = kind, profit = profit }
    end
  end
  ns.DB.ForEachRecent(Opps.FRESH_SECONDS, function(itemID, record)
    if accept and not accept(itemID) then
      return
    end
    if ns.DB.HasVariants(itemID) then
      ns.DB.ForEachVariant(itemID, function(suffix, variant)
        Consider(itemID, variant, suffix)
      end)
    else
      Consider(itemID, record, 0)
    end
  end)
  table.sort(out, function(a, b)
    if a.profit ~= b.profit then
      return a.profit > b.profit
    end
    if a.itemID ~= b.itemID then
      return a.itemID < b.itemID
    end
    return a.suffix < b.suffix
  end)
  for i = #out, Opps.MAX_ROWS + 1, -1 do
    out[i] = nil
  end
  return out, counts
end

-- One kind only (the old names, used by the tests and the API).
local function Only(kind)
  return function()
    return (Opps.Ranked({ [kind] = true }))
  end
end
Opps.FindVendor = Only("vendor")
Opps.FindFlips = Only("ah")
Opps.FindDisenchant = Only("de")

---------------------------------------------------------------- vendor resale

-- Items an NPC sells (the 1.12 vendor list and the shops you opened, Data/Vendors.lua) that the auction house pays more
-- for. You buy at the vendor and post just under the cheapest listing: the profit is what you
-- get after the cut, minus the vendor price. Best percent first.
Opps.RESALE_MIN_PROFIT = 10   -- copper per unit
Opps.RESALE_MIN_SHARE = 0.05  -- and at least 5% of the vendor price
Opps.SOLD_DAYS = 14           -- "it sells": units seen selling in the last 14 days

-- One item: buy it from the best vendor (on one map when mapID is given), post it just under the
-- cheapest listing. Returns the row (with .deal = true when it pays enough), or nil.
-- row = { itemID, buy, sell, ah, profit, percent, shop, npcID, distance, limited, shops, confirmed, onSale, age,
--   sold (units in 14 days), perDay, soldPrice }
Opps.RESALE_MAX_AGE = 2 * 86400 -- a listing price older than this says little: what sold counts

function Opps.Resale(itemID, faction, mapID)
  if not ns.Vendors then
    return nil
  end
  local ah, seenAt = ns.DB.GetLatest(itemID)
  if not ah then
    return nil
  end
  local shops = ns.Vendors.ShopsFor(itemID, faction)
  local best, count = nil, 0
  for _, entry in ipairs(shops) do
    if not mapID or entry.shop.mapID == mapID then
      count = count + 1
      best = best or entry
    end
  end
  if not best then
    return nil
  end
  -- Only what really SOLD (14 days) counts: a listing alone is no proof anyone pays it. The basis
  -- is the sold price, or the cheapest listing when that is lower (you post under it). An old
  -- listing (days ago) is no price at all.
  local soldPrice, soldUnits = ns.DB.GetSold(itemID, Opps.SOLD_DAYS)
  if not (soldPrice and soldPrice > 0 and (soldUnits or 0) > 0) then
    return nil
  end
  local fresh = seenAt ~= nil and (time() - seenAt) <= Opps.RESALE_MAX_AGE
  local basis = (fresh and ah < soldPrice) and ah or soldPrice
  local sell = ns.Compat.RoundPrice(ns.Compat.MatchesCheapest() and basis or basis - 1)
  local profit = ns.Pricing.Net(sell) - best.price
  local percent = profit / math.max(best.price, 1)
  return { itemID = itemID, buy = best.price, sell = sell, ah = ah, profit = profit, percent = percent,
    shop = best.shop, npcID = best.npcID, distance = best.distance, limited = best.limited, shops = count,
    confirmed = best.confirmed, onSale = (ns.DB.GetRecord(itemID) or {}).q or 0,
    age = seenAt and (time() - seenAt) or nil,
    sold = soldUnits, perDay = soldUnits / Opps.SOLD_DAYS, proven = true, soldPrice = soldPrice,
    deal = profit >= Opps.RESALE_MIN_PROFIT and percent >= Opps.RESALE_MIN_SHARE }
end

-- Every vendor item that pays, best percent first. mapID: only vendors on that map (your city).
function Opps.VendorResale(faction, mapID)
  local out = {}
  if not ns.Vendors then
    return out
  end
  for itemID in pairs(ns.Vendors.KnownItems(faction)) do
    local row = Opps.Resale(itemID, faction, mapID)
    if row and row.deal then
      out[#out + 1] = row
    end
  end
  table.sort(out, function(a, b)
    if a.percent ~= b.percent then
      return a.percent > b.percent
    end
    return a.profit > b.profit
  end)
  return out
end
