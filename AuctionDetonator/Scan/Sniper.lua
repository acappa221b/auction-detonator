-- AuctionDetonator: the Sniper engine. Sniffs the market again and again, inside the game's limit,
-- and keeps a list of deals: listings far under their normal price, or under the vendor price.
-- It never buys. Buying is always one key press of yours (see UI/SniperTab.lua).
--
-- Normal price = median of the last 7 days without today (DB.GetBaseline).
-- With no filter it reads every page of the market each round, so rounds are slower.
--
-- List mode: the Sniper watches only the items of one shopping list (exact items, fast rounds).
-- An item of the list with a target price is a deal only at or under that price (the margin plays
-- no part). An item with no target price is a deal by the margin, as on the whole market.
-- (12/11/2026, a player's report: before, every item of the list on sale showed, also over its
-- target, and the list stayed full of items that were no deal.)
-- 14/11/2026 (a player's pictures: the List panel said "now 90c" in green, the deals list stayed
-- empty): a price at or under your target shows as a deal at once, marked "checking", while a
-- search of the item reads its real auctions; and every round a few items of the list get such a
-- search of their own (Probe), so an old answer of the market hides no cheap auction.
local _, ns = ...

local Sniper = {}
ns.Sniper = Sniper

-- Rounds go one after the other; the one queue (Scan/Throttle.lua) keeps them inside the game's limit.
Sniper.INTERVAL_FILTERED = 2   -- seconds between rounds with a name or a category
Sniper.INTERVAL_FULL = 1       -- seconds between rounds of the whole market (a round itself takes a while)
Sniper.INTERVAL_NEWEST = 0.5   -- old auction house: seconds between looks at the newest auctions
Sniper.NOW_MIN_AUCTIONS = 3    -- a "price of now" needs at least this many auctions of the item
Sniper.SEARCH_PAUSE = 8        -- a search on another screen pauses the Sniper this long
Sniper.STALL = 30              -- a round with no answer for this long starts again (an answer the game lost)
Sniper.MIN_PROFIT = 20         -- copper per unit, to skip noise
Sniper.MIN_HISTORY_DAYS = 2    -- a "normal price" needs sales seen on at least 2 days
Sniper.SUPPLY_DAYS = 14        -- a flip needs the units on sale to sell within 14 days (at the sold pace)
Sniper.VENDOR_MIN_PROFIT = 50  -- a vendor deal must pay at least 50 copper per unit...
Sniper.VENDOR_MIN_SHARE = 0.10 -- ...and at least 10% of what you pay
Sniper.SUSPEND_MAX = 60        -- a purchase pauses the Sniper at most this long (then it goes on by itself)
Sniper.SUPPRESS = 60           -- a deal a purchase found gone stays off the list this long (unless cheaper)

local state = {
  running = false,
  round = 0,
  query = nil,
  deals = {},     -- key -> deal
  timer = nil,
  busy = false,
  targets = nil,  -- list mode: itemID -> target price (or false)
  now = {},       -- list mode: itemID -> cheapest price seen in the last round (false = none on sale)
  unsure = {},    -- list mode: itemID -> true while that price waits for its check (not a real price yet)
}

Sniper.LIST_MAX = 100 -- the game searches up to 100 exact items at once

-- List mode: what a search of the item said (checked) and the searches on their way (checking), by
-- deal key. See CheckedPrice below.
local checked, checking = {}, {}

local function DealKey(row)
  local key = row.itemKey or {}
  local text = string.format("%d:%d:%d", key.itemID or row.itemID or 0, key.itemLevel or 0, key.itemSuffix or 0)
  local species = ns.Compat.PetSpecies(key)
  return species > 0 and (text .. ":p" .. species) or text
end

-- Deals a search found gone (a purchase, or picking one): key -> { price, untilAt }. The market's answers can
-- be a little old: the next round still showed the auction just bought by someone else, as a new deal.
local suppressed = {}

function Sniper.Suppress(deal)
  if deal and deal.key and deal.price then
    suppressed[deal.key] = { price = deal.price, untilAt = GetTime() + Sniper.SUPPRESS }
  end
end

-- Kept off the list: found gone a moment ago, and not cheaper now.
local function IsSuppressed(deal)
  local s = suppressed[deal.key]
  if not s then
    return false
  end
  if GetTime() > s.untilAt then
    suppressed[deal.key] = nil
    return false
  end
  return deal.price >= s.price
end
Sniper.IsSuppressed = IsSuppressed

-- A search of the item is no old answer: on sale again at that price or less, it is a deal again.
ns.Events.On("ItemSearched", function(itemKey, listings)
  local key = itemKey and DealKey({ itemKey = itemKey })
  local s = key and suppressed[key]
  local cheapest = s and listings and ns.Pricing.CheapestOther(listings)
  if cheapest and cheapest <= s.price then
    suppressed[key] = nil
  end
end)

Sniper.NOW_MIN_FLIP = 5        -- a deal by the price of now: the item has at least this many auctions
Sniper.FLOOR = 0.05            -- the Sniper keeps every deal from 5% off; the margin buttons filter the view
Sniper.MARGINS = { 0.05, 0.1, 0.2, 0.3, 0.5, 0.7 }
Sniper.JACKPOT_RATIO = 0.05    -- 95% off or more: a 1 copper bait or a posting mistake
Sniper.JACKPOT_MAX = 5         -- or 5 copper or less for something worth 1 silver or more

-- The types of deal you switched on (the AH, NPC and DE buttons of the Sniper tab). The margin, the
-- worth, the order and the highest price to buy all go by them: with only DE on, an item 50% under
-- its auction price but 9% under its dust showed with a 30% margin, as "9% off", and would not go
-- away (the margin looked at the auction price, the screen at the dust).
Sniper.KIND_KEYS = { ah = "offerAH", vendor = "offerVendor", de = "offerDE" }
Sniper.ALL_KINDS = { ah = true, vendor = true, de = true }

function Sniper.EnabledKinds()
  local on = {}
  for kind, key in pairs(Sniper.KIND_KEYS) do
    if ns.Config.Get(key) then
      on[kind] = true
    end
  end
  return on
end

-- Which types the rounds judge (12/11/2026, Burzum's report: with only NPC on, the Sniper still
-- judged AH and DE for every item of the market, every round, and a big market made the game slow).
-- The "All types" box (Config sniperAllKinds, off by default) judges all three, as before: the type
-- buttons then count the deals of the types that are off too. A list (few items) judges all three.
local judgeKinds = nil -- the types of the whole market's rounds, until a setting changes

-- What a round judged per row, so a row the next round brings again unchanged is not judged again:
-- key -> { price, qty, at, deal (false: none), vendorKnown }. Most rows of a round are the same as
-- the round before. JUDGE_KEEP: a row is judged again after this long (its history moves).
Sniper.JUDGE_KEEP = 120
local judged = {}

function Sniper.JudgedKinds()
  if state.targets then
    return Sniper.ALL_KINDS
  end
  if not judgeKinds then
    judgeKinds = ns.Config.Get("sniperAllKinds") and Sniper.ALL_KINDS or Sniper.EnabledKinds()
  end
  return judgeKinds
end

-- Does the Sniper judge every type now (the box on, or a list)? The type buttons count all of them.
function Sniper.JudgesAll(listName)
  return ns.Config.Get("sniperAllKinds") == true or listName ~= nil
end

-- A type switched on or off, the box, "My DE only": every row is judged again. A type switched on
-- brings its deals with the next round (stopped: at once, from the last scan).
function Sniper.ForgetJudged()
  judgeKinds = nil
  judged = {}
  if Sniper.ForgetLastScanDeals then
    Sniper.ForgetLastScanDeals()
  end
end

-- A type switched off, or the box switched off: what was judged stays (it has a type more, which
-- Sift leaves out). A type that was not judged now is (switched on, or the box on): judged again.
-- "My DE only": judged again.
local KIND_OF_KEY = { offerAH = "ah", offerVendor = "vendor", offerDE = "de" }
ns.Events.On("ConfigChanged", function(key)
  if KIND_OF_KEY[key] or key == "sniperAllKinds" then
    local before = judgeKinds
    judgeKinds = nil
    if not before then
      Sniper.ForgetJudged()
      return
    end
    for kind in pairs(Sniper.JudgedKinds()) do
      if not before[kind] then
        Sniper.ForgetJudged() -- a type that was not judged: judge again
        return
      end
    end
  elseif key == "sniperDEMine" then
    Sniper.ForgetJudged()
  end
end)

-- A disenchant deal is worth what its materials pay after the auction house cut: you sell them
-- there afterwards (10s 43c of materials is 9s 91c in your bags, 13/11/2026). nil with no value.
function Sniper.DisenchantWorth(itemID)
  local value = ns.Disenchant and ns.Disenchant.Value(itemID)
  return value and value > 0 and ns.Pricing.Net(value) or nil
end

-- What one is worth, by the types that are on: the most profitable of them (only NPC on: what an
-- NPC pays, even when disenchanting it pays more). Returns the value and its type ("ah", "vendor",
-- "de"); a deal that pays in none of them (a deal of your list) keeps its own worth and kind.
-- enabled = { ah = true, ... }; nil = the types you switched on.
function Sniper.WorthOf(deal, enabled)
  local kind = deal.profits and ns.Opportunities.BestOf(deal.profits, enabled or Sniper.EnabledKinds())
  local worths = deal.worths
  if kind == "vendor" then
    local vendor = worths and worths.vendor or ns.Compat.GetVendorPrice(deal.itemID, true)
    if vendor then
      return vendor, kind
    end
  elseif kind == "de" then
    -- What the materials pay after the auction house cut (you sell them there afterwards).
    local value = worths and worths.de or Sniper.DisenchantWorth(deal.itemID)
    if value then
      return value, kind
    end
  elseif kind == "ah" then
    local market = worths and worths.ah or deal.baseline
    if market then
      return market, kind
    end
  end
  return deal.reference or deal.baseline or 0, deal.kind == "flip" and "ah" or deal.kind
end

-- How far under its worth the deal is (0.3 = 30%), by the types that are on.
function Sniper.DiscountOf(deal, enabled)
  local worth = Sniper.WorthOf(deal, enabled)
  if worth and worth > 0 and deal.price then
    return 1 - deal.price / worth
  end
  return deal.discount or 0
end

-- Is the jackpot a jackpot for these types? It is judged by the auction price or by what an NPC pays.
local function JackpotFor(deal, enabled)
  return deal.jackpot == true and (deal.jackpotKind == nil or enabled[deal.jackpotKind] == true)
end

-- Does the deal show with this margin and these types on? A deal at or under your target price
-- always shows. The others must pay in a type that is on, and be under that type's worth by the
-- margin (or a jackpot).
function Sniper.Shows(deal, minDiscount, enabled)
  if deal.target or deal.kind == "target" then
    return true
  end
  if not deal.profits then
    return deal.jackpot == true or (deal.discount or 0) >= minDiscount
  end
  enabled = enabled or Sniper.EnabledKinds()
  if not ns.Opportunities.BestOf(deal.profits, enabled) then
    return false -- it pays only in types you switched off
  end
  return JackpotFor(deal, enabled) or Sniper.DiscountOf(deal, enabled) >= minDiscount
end

-- The highest price you still buy for this deal (all units under it are worth it), by the types
-- that are on: with only DE on, never more than the dust is worth less the margin.
function Sniper.MaxPrice(deal, minDiscount, enabled)
  -- Your own target: you pay it at most, whatever the margin says (the margin's price could be more).
  if deal.target then
    return math.max(deal.price or 0, deal.target)
  end
  enabled = enabled or Sniper.EnabledKinds()
  if JackpotFor(deal, enabled) then
    return math.max(deal.price, math.floor(deal.reference * Sniper.JACKPOT_RATIO), deal.target or 0)
  end
  minDiscount = minDiscount or ns.Config.Get("sniperMinDiscount")
  local worth, kind = Sniper.WorthOf(deal, enabled)
  local max
  if kind == "vendor" then
    max = math.max(deal.price, worth - 1)
  elseif kind == "target" then
    max = deal.price
  else
    max = math.max(deal.price, math.floor(worth * (1 - minDiscount)))
  end
  if deal.target then
    max = math.max(max, deal.target) -- your own target: buy everything at or under it
  end
  return max
end

-- How many days the units on sale would take to sell, at the pace items really sold
-- (units sold per day with sales, last 14 days). nil when no sale was seen.
function Sniper.DaysToSell(itemID, onSale)
  local _, units, days = ns.DB.GetSold(itemID, 14)
  if not onSale or onSale <= 0 or not units or units <= 0 or (days or 0) <= 0 then
    return nil
  end
  return onSale / (units / days)
end

-- Is this browse row a deal? Returns a deal table or nil.
-- The three types of the KABOOM list (Engine/Opportunities.lua), with the Sniper's own margin:
--   flip (shown as AH): under the market value (what really SOLD, not what is listed), and only
--     when the units on sale can sell in SUPPLY_DAYS days (a flooded market is no flip);
--   vendor: under what a vendor pays; de: under what its disenchant materials sell for.
-- The best one makes the deal; deal.profits keeps all of them (the Type column).
function Sniper.Evaluate(row)
  local price = row.minPrice
  if not price or price <= 0 then
    return nil
  end
  -- Items with random bonuses ("of Healing"): the normal price of that bonus only.
  local suffix = ns.Compat.KeyVariant(row.itemKey, row.itemID)
  -- Only the types the rounds judge (Sniper.JudgedKinds). The AH type is the dear one: it reads the
  -- item's price history, once per row (each read unpacks it).
  local kinds = Sniper.JudgedKinds()
  local market, days, baseline, young, now
  if kinds.ah then
    if suffix ~= 0 then
      market, days = ns.DB.GetVariantMarketValue(row.itemID, suffix)
    elseif not ns.DB.HasVariants(row.itemID) then
      market, days = ns.DB.GetMarketValue(row.itemID)
    end
    -- Sales on 2 days, or one day the Sell screen trusts, capped by the last hours of scans
    -- (Opportunities.MarketFor). young: one day only.
    baseline, young = ns.Opportunities.MarketFor(row.itemID, suffix, true, market, days)
    now = ns.AH.MarketNow and ns.AH.MarketNow(row.itemID, suffix)
    if now and now.count < Sniper.NOW_MIN_AUCTIONS then
      now = nil
    end
  end
  local profits = ns.Opportunities.Evaluate(row.itemID, price, { flipRatio = 1 - Sniper.FLOOR,
    minProfit = Sniper.MIN_PROFIT, suffix = suffix, kinds = kinds, market = baseline, marketRead = true })
  -- The history says more than what the auctions on sale now ask (a troll auction of 700g that
  -- vanished counted as sold): what is on sale now wins. Nobody pays 700g with ten on sale at 1g.
  if baseline and now and baseline > now.median then
    baseline, profits.ah = nil, nil
  end
  -- No price history yet (a new realm, TBC, Classic Era): what the auctions on sale now are worth.
  -- Only for an item with enough auctions (a handful at odd prices made odd deals), and not for one
  -- the scans saw no unit of leave in 24 hours: it does not sell, a resale would not either.
  if now and (now.count < Sniper.NOW_MIN_FLIP or ns.DB.SoldLast24h(row.itemID) == 0) then
    now = nil
  end
  if not baseline and now then
    baseline = now.median
    -- What sold, even on one day only, is worth more than what is asked now: someone bought the cheap
    -- ones and listed them again high (Jade sold at 40s, then a wall at 15g was "worth 15g", and a
    -- Jade at 4g was a "75% off" deal). Never worth more than what really sold.
    if market and (days or 0) > 0 and market < baseline then
      baseline = market
    end
    if not profits.ah and price <= baseline * (1 - Sniper.FLOOR) then
      local profit = ns.Pricing.Net(baseline) - price
      if profit >= Sniper.MIN_PROFIT then
        profits.ah = profit
      end
    end
  end
  -- Disenchant: only when one of your characters can disenchant it (Enchanting, and skill enough
  -- for it in TBC). Otherwise it is no deal for you. The Sniper's "Only what I can disenchant"
  -- (Config sniperDEMine, on by default) switches this off: then every DE deal shows.
  if profits.de and ns.Config.Get("sniperDEMine") ~= false and ns.Disenchant and ns.Disenchant.CanSomeoneDisenchant
    and not ns.Disenchant.CanSomeoneDisenchant(row.itemID) then
    profits.de = nil
  end
  local vendor = ns.Compat.GetVendorPrice(row.itemID, true)
  local onSale = tonumber(row.totalQuantity)
  -- Only an AH deal needs it (a flooded market is no flip); the screen asks for the others.
  local daysToSell = profits.ah and Sniper.DaysToSell(row.itemID, onSale) or nil
  if profits.ah and daysToSell and daysToSell > Sniper.SUPPLY_DAYS then
    profits.ah = nil -- so many on sale that a resale would wait weeks
  end
  local deal
  if profits.ah then
    deal = { kind = "flip", baseline = baseline, reference = baseline, profit = profits.ah,
      discount = 1 - price / baseline, young = young == true }
  end
  if profits.vendor and (not deal or profits.vendor > deal.profit) then
    deal = { kind = "vendor", baseline = baseline or vendor, reference = vendor, profit = profits.vendor,
      discount = 1 - price / vendor }
  end
  if profits.de and (not deal or profits.de > deal.profit) then
    local value = Sniper.DisenchantWorth(row.itemID)
    deal = { kind = "de", baseline = baseline, reference = value, profit = profits.de,
      discount = 1 - price / value }
  end
  -- List mode, an item with your target price: your price decides, never the margin. At or under it,
  -- it is a deal (also with no profit); over it, it is none. With no target price the margin decides
  -- (Sniper.Shows), as on the whole market.
  local target = state.targets and state.targets[row.itemID]
  if target then
    if price > target then
      return nil
    end
    if not deal then
      local reference = baseline or target
      deal = { kind = "target", baseline = baseline, reference = reference,
        profit = math.max(0, ns.Pricing.Net(reference) - price),
        discount = math.max(0, 1 - price / reference) }
    end
    deal.target = target
  end
  if not deal then
    return nil
  end
  deal.profits = profits
  -- What it is worth in each type that pays (Sniper.WorthOf): the margin goes by the types that are on.
  deal.worths = { ah = profits.ah and baseline or nil, vendor = profits.vendor and vendor or nil,
    de = profits.de and Sniper.DisenchantWorth(row.itemID) or nil }
  local worth = math.max(baseline or 0, vendor or 0)
  deal.jackpot = (price <= worth * Sniper.JACKPOT_RATIO) or (price <= Sniper.JACKPOT_MAX and worth >= 100)
  if deal.jackpot then
    deal.reference = worth
    deal.jackpotKind = (vendor or 0) > (baseline or 0) and "vendor" or "ah"
  end
  deal.itemKey, deal.itemID = row.itemKey, row.itemID
  deal.price, deal.qty, deal.onSale, deal.daysToSell = price, row.totalQuantity, onSale, daysToSell
  deal.key = DealKey(row)
  deal.maxPrice = Sniper.MaxPrice(deal)
  return deal
end

-- Jackpots first, then your targets, then the biggest profit (in the types that are on: Sift).
local function DealOrder(a, b)
  if a.jackpot ~= b.jackpot then
    return a.jackpot
  end
  if (a.target ~= nil) ~= (b.target ~= nil) then
    return a.target ~= nil
  end
  local pa, pb = a.viewProfit or a.profit, b.viewProfit or b.profit
  if pa ~= pb then
    return pa > pb
  end
  return a.discount > b.discount
end

local ONLY = { ah = { ah = true }, vendor = { vendor = true }, de = { de = true } }

-- The deals that show (Sniper.Shows) go in `out`, with the highest price to buy and the profit of
-- the types that are on. counts[kind]: how many would show with only that type on (the numbers on
-- the type buttons). skip: deals with these keys stay out (key -> anything).
local function Sift(deals, minDiscount, enabled, out, counts, skip)
  local kinds = ns.Opportunities.KINDS
  for _, deal in pairs(deals) do
    if not (skip and skip[deal.key]) then
      local profits = deal.profits
      if profits then
        for i = 1, #kinds do
          local kind = kinds[i]
          if profits[kind] and Sniper.Shows(deal, minDiscount, ONLY[kind]) then
            counts[kind] = counts[kind] + 1
          end
        end
      end
      if Sniper.Shows(deal, minDiscount, enabled) then
        local _, profit = ns.Opportunities.BestOf(profits, enabled)
        deal.viewProfit = profit or deal.profit
        deal.maxPrice = Sniper.MaxPrice(deal, minDiscount, enabled)
        out[#out + 1] = deal
      end
    end
  end
end

-- Deals to show: jackpots always first, then everything with at least the chosen margin, in the
-- types that are on (nil: the margin and the types you chose). Also returns how many deals each
-- type has ({ ah = n, vendor = n, de = n }).
function Sniper.GetDeals(minDiscount, enabled)
  minDiscount = minDiscount or ns.Config.Get("sniperMinDiscount")
  enabled = enabled or Sniper.EnabledKinds()
  local list, counts = {}, { ah = 0, vendor = 0, de = 0 }
  Sift(state.deals, minDiscount, enabled, list, counts)
  table.sort(list, DealOrder)
  return list, counts
end

local LastScanAll -- below

-- Old auction house (TBC, Classic Era): while sniffing the whole market, the rounds between two full
-- reads see only the new auctions. The list shows the last scan's deals too (what Stop showed), the
-- live ones first: Start no longer empties the list, Stop no longer fills it. A deal the rounds
-- know (at any margin) is never taken from the last scan: the rounds' price is the newer one.
function Sniper.GetAllDeals(minDiscount, enabled)
  if not (state.running and ns.AH.legacy and state.query and not state.query.itemIDs) then
    return Sniper.GetDeals(minDiscount, enabled)
  end
  minDiscount = minDiscount or ns.Config.Get("sniperMinDiscount")
  enabled = enabled or Sniper.EnabledKinds()
  local all, counts = {}, { ah = 0, vendor = 0, de = 0 }
  Sift(state.deals, minDiscount, enabled, all, counts)
  Sift(LastScanAll(), minDiscount, enabled, all, counts, state.deals)
  table.sort(all, DealOrder)
  return all, counts
end

-- With the Sniper stopped: the deals of the last whole scan (the price database, the last 2 h),
-- by the same rule as the live rounds, so one list shows both. A random bonus is its own row.
Sniper.LAST_SCAN_MAX_AGE = 2 * 3600
-- TBC, Classic Era: a whole read every 15 minutes. Older prices showed after a relog as deals that
-- were long gone (and picking one said "too late").
Sniper.LAST_SCAN_MAX_AGE_LEGACY = 20 * 60

local function LastScanMaxAge()
  return ns.AH.legacy and Sniper.LAST_SCAN_MAX_AGE_LEGACY or Sniper.LAST_SCAN_MAX_AGE
end

-- The list is built from every recent price of the market (some 22,000), so it is kept until something
-- changes (a stop, a purchase, a search, a type switched on) or for LAST_SCAN_CACHE seconds.
-- 12/11/2026 (Furi3nt's report and fix): WoW: Forever kept it only on a "big market" (BigMarket is
-- always false there), so every click on a type or margin button read the whole market again, at
-- once: the game froze 7 to 8 seconds. Now it is always kept, and a big market is read in slices of
-- LAST_SCAN_SLICE_MS a frame (up to LAST_SCAN_SYNC prices it is read at once: a moment).
Sniper.LAST_SCAN_CACHE = 30
Sniper.LAST_SCAN_SYNC = 2000
Sniper.LAST_SCAN_SLICE_MS = 5
Sniper.LAST_SCAN_SLICE_ITEMS = 200 -- a slice without the game's clock (debugprofilestop): this many items
local lastScanCache = nil
local scanBuild = nil -- the read in slices on its way: { ids, items, index, out, cutoff, shown }

function Sniper.ForgetLastScanDeals()
  lastScanCache = nil
  if scanBuild then
    scanBuild.cancelled = true -- its prices are old now: it never gives its list
    scanBuild = nil
  end
end

-- The read of the last scan in slices, while it runs: items read, items in all. nil: none runs.
function Sniper.LastScanProgress()
  if scanBuild then
    return scanBuild.index, #scanBuild.ids
  end
  return nil
end

-- A price of the database as a deal, by the rule of the live rounds. nil: too old, gone, no deal.
local function DealOfRecord(itemID, record, suffix, cutoff)
  if ns.DB.IsGone(record) or (record.t or 0) < cutoff or not record.m then
    return nil
  end
  local row = { itemKey = ns.Compat.VariantItemKey(itemID, suffix, record.lv), itemID = itemID,
    minPrice = record.m, totalQuantity = record.q }
  -- A list's price that a search of the item proved old: the real one (Sniper.CheckedPrice).
  local checkedPrice = Sniper.CheckedPrice(row, DealKey(row))
  if checkedPrice == false then
    return nil
  elseif checkedPrice then
    row.minPrice = checkedPrice
  end
  local deal = Sniper.Evaluate(row)
  if deal and not IsSuppressed(deal) then
    return deal
  end
  return nil
end

-- Reads the next items of a build, for at most budgetMs (nil: all of them). True when it is done.
-- The items to read were listed when it began (ids): a scan that adds prices in between never
-- disturbs the walk (walking the price table itself across frames could skip items or fail).
local function BuildSome(build, budgetMs)
  local started = budgetMs and debugprofilestop and debugprofilestop() or nil
  local stopAt = budgetMs and not started and build.index + Sniper.LAST_SCAN_SLICE_ITEMS or nil
  local savedTargets = state.targets
  state.targets = nil -- a list's targets belong to the live rounds
  local function Try(itemID, record, suffix)
    local deal = DealOfRecord(itemID, record, suffix, build.cutoff)
    if deal then
      deal.fromScan = true
      build.out[#build.out + 1] = deal
    end
  end
  local ids = build.ids
  while build.index < #ids do
    build.index = build.index + 1
    local itemID = ids[build.index]
    local record = build.items[itemID]
    if record then
      if ns.DB.HasVariants(itemID) then
        ns.DB.ForEachVariant(itemID, function(suffix, variant)
          Try(itemID, variant, suffix)
        end)
      else
        Try(itemID, record, 0)
      end
    end
    if (started and debugprofilestop() - started >= budgetMs) or (stopAt and build.index >= stopAt) then
      break
    end
  end
  state.targets = savedTargets
  return build.index >= #ids
end

-- Every deal of the last scan, from the Sniper's floor (5% off), in the types judged. The margin and
-- the types that are on only choose among them (Sift), so a new margin does not judge the market
-- again. While a big market is read in slices, the list kept before (its time was up) shows, or none.
function LastScanAll()
  local cache = lastScanCache
  if cache and GetTime() - cache.at < Sniper.LAST_SCAN_CACHE then
    return cache.list
  end
  if scanBuild then
    return scanBuild.shown
  end
  local items, cutoff = ns.DB.GetItems(), time() - LastScanMaxAge()
  local ids = {}
  for itemID, record in pairs(items) do
    if record.t and record.t >= cutoff then
      ids[#ids + 1] = itemID
    end
  end
  local build = { ids = ids, items = items, index = 0, out = {}, cutoff = cutoff, shown = cache and cache.list or {} }
  if #ids <= Sniper.LAST_SCAN_SYNC or not (C_Timer and C_Timer.After) then
    BuildSome(build, nil)
    lastScanCache = { at = GetTime(), list = build.out }
    return build.out
  end
  scanBuild = build
  local function Step()
    if build.cancelled or scanBuild ~= build then
      return
    end
    if BuildSome(build, Sniper.LAST_SCAN_SLICE_MS) then
      scanBuild = nil
      lastScanCache = { at = GetTime(), list = build.out }
      ns.Events.Fire("SniperChanged", "lastScan")
    else
      C_Timer.After(0, Step)
    end
  end
  C_Timer.After(0, Step)
  return build.shown
end

-- The last scan's deals to show, by the margin and the types that are on (nil: the ones you chose).
-- Also returns how many deals each type has.
function Sniper.LastScanDeals(minDiscount, enabled)
  minDiscount = minDiscount or ns.Config.Get("sniperMinDiscount")
  enabled = enabled or Sniper.EnabledKinds()
  local out, counts = {}, { ah = 0, vendor = 0, de = 0 }
  Sift(LastScanAll(), minDiscount, enabled, out, counts)
  table.sort(out, DealOrder)
  return out, counts
end

-- With the Sniper stopped and a list chosen: what that list shows while it runs, and nothing else
-- (the last scan's deals are the whole market: Stop filled the screen with items not in the list).
-- An item of the list with a recent price shows by the list's rule: at or under its target price, or
-- by the margin when it has none.
-- An item the list's last round found not on sale stays out. A deal as that round left it (same
-- price, same target) stays the same deal: its NEW tag, its link and the pick on it stay too.
function Sniper.ListDeals(listName, minDiscount)
  local ids, targets = Sniper.ListItems(listName)
  if not ids then
    return {}
  end
  minDiscount = minDiscount or ns.Config.Get("sniperMinDiscount")
  local lastRound = state.query ~= nil and state.query.list == listName
  local live = {}
  if lastRound then
    for _, deal in pairs(state.deals) do
      live[deal.itemID .. ":" .. ns.Compat.KeyVariant(deal.itemKey, deal.itemID)] = deal
    end
  end
  local savedTargets = state.targets
  state.targets = targets
  local found = {}
  local cutoff = time() - LastScanMaxAge()
  local function Try(itemID, record, suffix)
    local deal = DealOfRecord(itemID, record, suffix, cutoff)
    if deal then
      local was = live[itemID .. ":" .. suffix]
      if was and was.price == deal.price and was.target == deal.target then
        deal = was
      end
      found[#found + 1] = deal
    end
  end
  for _, itemID in ipairs(ids) do
    if not (lastRound and state.now[itemID] == false) then
      if ns.DB.HasVariants(itemID) then
        ns.DB.ForEachVariant(itemID, function(suffix, variant)
          Try(itemID, variant, suffix)
        end)
      else
        local record = ns.DB.GetRecord(itemID)
        if record then
          Try(itemID, record, 0)
        end
      end
    end
  end
  state.targets = savedTargets
  -- Your margin and types decide for the items with no target; the highest price and the order too.
  local out, counts = {}, { ah = 0, vendor = 0, de = 0 }
  Sift(found, minDiscount, Sniper.EnabledKinds(), out, counts)
  table.sort(out, DealOrder)
  return out, counts
end

-- New prices: the last scan's list is read again. (Up to v0.21.30 every SniperChanged with the Sniper
-- stopped threw it away too: also the end of its own read, and screen refreshes.) Stop throws it away.
for _, name in ipairs({ "Bought", "ScanFinished", "SearchDone", "ItemSearched" }) do
  ns.Events.On(name, Sniper.ForgetLastScanDeals)
end

-- You bought: what the searches said before is old (the deal you just bought was "still on sale" for
-- a few seconds more). The next round asks again.
ns.Events.On("Bought", function()
  for key in pairs(checked) do
    checked[key] = nil
  end
end)

function Sniper.CountAll()
  local count = 0
  for _ in pairs(state.deals) do
    count = count + 1
  end
  return count
end

-- A setting that changes what a deal is (the Sniper's "Only what I can disenchant"): the last
-- scan's list is built again and the live deals are judged again. A deal it lets in comes with the
-- next round.
function Sniper.Rejudge()
  Sniper.ForgetJudged()
  for key, deal in pairs(state.deals) do
    local again = Sniper.Evaluate({ itemKey = deal.itemKey, itemID = deal.itemID, minPrice = deal.price,
      totalQuantity = deal.qty })
    if again then
      again.seenAt, again.new, again.link = deal.seenAt, deal.new, deal.link
    end
    state.deals[key] = again
  end
  ns.Events.Fire("SniperChanged")
end

function Sniper.RemoveDeal(key)
  state.deals[key] = nil
  checked[key] = nil -- what a search said before is old now: the next round asks again
  ns.Events.Fire("SniperChanged")
end

-- A deal of the last scan that a search proved gone (sold, bought, or now dearer): the price
-- database learns the price of now, so the offers list drops it.
function Sniper.ForgetScanDeal(deal, listings)
  if not (deal and deal.itemID) then
    return
  end
  local suffix = ns.Compat.KeyVariant(deal.itemKey, deal.itemID)
  local cheapest = ns.Pricing.CheapestOther(listings or {})
  if cheapest then
    local onSale = 0
    for _, listing in ipairs(listings) do
      if not listing.mine then
        onSale = onSale + (listing.quantity or 0)
      end
    end
    local partial = ns.AH.IsSearchPartial and ns.AH.IsSearchPartial(deal.itemID)
    if suffix ~= 0 then
      ns.DB.SetVariantSeen(deal.itemID, suffix, cheapest, onSale, time(), nil, nil, nil, partial)
    else
      ns.DB.SetSeen(deal.itemID, cheapest, onSale, time(), nil, nil, partial)
    end
  else
    ns.DB.MarkGone(ns.DB.PriceKey(deal.itemID, suffix))
  end
  Sniper.ForgetLastScanDeals()
  ns.Events.Fire("SniperChanged")
end

function Sniper.IsRunning()
  return state.running
end

function Sniper.GetRound()
  return state.round
end

-- What the rounds read: round = rounds done, reading = items of the round in flight so far (busy),
-- lastCount = items of the last round done (nil before the first). roundStartedAt (GetTime) and pages:
-- the round in flight; lastDuration: seconds the last round took; nextAt (GetTime): the next round.
-- whole: the rounds read the whole market (no list, no name, no category).
function Sniper.GetProgress()
  return { round = state.round, busy = state.busy, reading = state.pageRows or 0, lastCount = state.lastCount,
    kind = state.kind, lastKind = state.lastKind, lastNew = state.lastNew, totalNew = state.totalNew or 0,
    waitingScan = state.waitingScan, holding = state.holding, roundStartedAt = state.roundStartedAt,
    pages = state.pages or 0, lastDuration = state.lastDuration, nextAt = state.nextAt,
    whole = state.query ~= nil and state.query.allPages == true, suspended = state.suspended ~= nil,
    paused = state.running and state.pausedUntil ~= nil and GetTime() < state.pausedUntil }
end

local function Paused()
  return state.pausedUntil ~= nil and GetTime() < state.pausedUntil
end

-- A purchase owns the auction house (Trade/Purchase.lua): no round, no stall check.
local function Suspended()
  return state.suspended ~= nil
end

local function Schedule()
  if not state.running or Paused() then
    return -- paused: the pause's own timer starts the next round
  end
  local wait = state.query.allPages and Sniper.INTERVAL_FULL or Sniper.INTERVAL_FILTERED
  if state.lastKind == "newest" then
    wait = Sniper.INTERVAL_NEWEST
  end
  state.nextAt = GetTime() + wait
  if C_Timer and C_Timer.NewTimer then
    state.timer = C_Timer.NewTimer(wait, function()
      state.timer = nil
      Sniper.Round()
    end)
  end
end

-- A big market: most items of a round are not in the game's item cache yet, so what a vendor pays is
-- unknown and the NPC deal did not show (it showed only after Stop, once the game had loaded them).
-- Such a row asks the game for its item and is judged again when it arrives (WaitedItem below).
-- At most WAIT_MAX items wait at once; the next rounds ask for the rest.
Sniper.WAIT_MAX = 1000

local function WaitForItem(row)
  local itemID = row.itemID
  if not (itemID and C_Item and C_Item.RequestLoadItemDataByID) or ns.Compat.KnowsVendorPrice(itemID) then
    return
  end
  state.waiting = state.waiting or {}
  local rows = state.waiting[itemID]
  if not rows then
    if (state.waitCount or 0) >= Sniper.WAIT_MAX then
      return
    end
    rows = {}
    state.waiting[itemID] = rows
    state.waitCount = (state.waitCount or 0) + 1
    C_Item.RequestLoadItemDataByID(itemID)
  end
  -- Only the rows of the newest round that saw the item wait: an older round's price is no price.
  if rows.gen ~= state.gen then
    for i = #rows, 1, -1 do
      rows[i] = nil
    end
    rows.gen = state.gen
  end
  rows[#rows + 1] = row
end

-- The price of a list's item at or under your target is checked with a search of the item first
-- (12/11/2026, a player's video). The market's answer for many items at once can be old: from round to
-- round Wool Cloth went from 1s 15c to 39c and back, and the 39c came and went as a deal (and rang)
-- though no Wool Cloth was on sale at 39c. The search reads the real auctions (not your own).
-- checked[key] = { seen = the price the rounds said, real = the cheapest price really on sale (false:
-- none), at = GetTime() }. A search is the truth for TRUST seconds, whatever the rounds say (an old
-- answer of the market took a real deal off the list, and the next one put it back). After that,
-- while the rounds still say the price that was checked, the checked one is used, for CHECK_KEEP
-- seconds. Only the modern auction house: the old one's rounds read the auctions.
Sniper.CHECK_KEEP = 60
Sniper.TRUST = 10
-- A check with no answer for this long is asked again. (The auction house closed with a check on its
-- way: its answer never came, the item was "being checked" until a /reload, and its deal never
-- showed while the List panel said its price in green. 14/11/2026.)
Sniper.CHECK_WAIT = 15
-- The auction house answers one request at a time: a check with no answer holds the next round. It
-- waits this long for its answer (a search waits 12 seconds), then the round goes and asks again.
Sniper.CHECK_TIMEOUT = 5

local function Checking(key)
  local c = checking[key]
  return c ~= nil and GetTime() - c.at < Sniper.CHECK_WAIT
end

-- The price to judge a row by: the checked one while it is trusted.
-- Returns the price, or nil when a check is on its way (wait for it), or false (none on sale).
local function CheckedPrice(row, key)
  local target = state.targets and state.targets[row.itemID]
  if not target or ns.AH.legacy or not row.minPrice then
    return row.minPrice
  end
  local c = checked[key]
  if c then
    local age = GetTime() - c.at
    if age < Sniper.TRUST or (c.seen == row.minPrice and c.seen <= target and age < Sniper.CHECK_KEEP) then
      return c.real
    end
  end
  if row.minPrice > target then
    return row.minPrice
  end
  return nil
end
Sniper.CheckedPrice = CheckedPrice

-- The rounds said this price before, and a search found it was not on sale (an old answer): it is
-- checked again without a word, never shown as a deal first.
local function Lied(row, key)
  local c = checked[key]
  local target = state.targets and state.targets[row.itemID]
  if not (c and target and c.seen == row.minPrice) then
    return false
  end
  return c.real == false or c.real > target
end

local Consider, Ding -- below

-- Asks a search of the item; its answer judges the row again (and rings when it is a deal).
local function Check(row, key)
  if Checking(key) or not (ns.ItemSearch and ns.ItemSearch.Search) then
    return
  end
  local mine = { at = GetTime() }
  checking[key] = mine
  ns.ItemSearch.Search(row.itemKey or ns.Compat.MakeItemKey(row.itemID), nil, function(listings)
    if checking[key] == mine then
      checking[key] = nil
    end
    if listings == nil or not state.running then
      return -- no answer (or the Sniper stopped): the next round asks again
    end
    local real = ns.Pricing.CheapestOther(listings) or false
    checked[key] = { seen = row.minPrice, real = real, at = GetTime() }
    if state.now[row.itemID] ~= nil then
      state.now[row.itemID] = real
      state.unsure[row.itemID] = nil
    end
    local newDeals, newJackpots = Consider({ row }, {})
    Ding(newDeals, newJackpots)
    ns.Events.Fire("SniperChanged")
  end, { slot = "sniperCheck:" .. key, timeout = Sniper.CHECK_TIMEOUT }) -- one slot per item: a check never pushes out another
end

-- List mode: every round, a few items of the list with a target price get a search of their own,
-- in turn (the first round after Start: more of them). The market's answer for many items at once can
-- be old; a search reads the real auctions, as the game's own window does when you refresh it. The
-- deals on the list go first (one bought by someone else leaves at once), then the others. Never more
-- searches waiting than the round's share: a slow auction house gets no pile of them.
Sniper.PROBE_PER_ROUND = 2
Sniper.PROBE_FIRST = 10
Sniper.PROBE_GAP = 1 -- a row searched this short a time ago is not searched again

local function Probe(results)
  if ns.AH.legacy or not state.targets or state.suspended ~= nil then
    return
  end
  local budget = state.round == 1 and Sniper.PROBE_FIRST or Sniper.PROBE_PER_ROUND
  for key in pairs(checking) do
    if Checking(key) then
      budget = budget - 1
    end
  end
  if budget <= 0 then
    return
  end
  local now = GetTime()
  local live, rest = {}, {}
  for _, row in ipairs(results) do
    if row.itemID and row.minPrice and state.targets[row.itemID] then
      local key = DealKey(row)
      local c = checked[key]
      if not Checking(key) and not (c and now - c.at < Sniper.PROBE_GAP) then
        local group = state.deals[key] and live or rest
        group[#group + 1] = row
      end
    end
  end
  local function Take(rows, turn)
    local count = math.min(budget, #rows)
    local from = state[turn] or 0
    for i = 1, count do
      local row = rows[(from + i - 1) % #rows + 1]
      Check(row, DealKey(row))
    end
    state[turn] = from + count
    budget = budget - count
  end
  Take(live, "probeLive")
  Take(rest, "probeRest")
end

-- Evaluates rows: new deals go in, rows that are no deal anymore go out. seen[key] = true for
-- every row read in this round. Returns the new deals and the new jackpots.
function Consider(rows, seen)
  local newDeals, newJackpots = 0, 0
  -- The new deals counted here ring the sound: only a deal for you. (Up to v0.21.25 a new deal of a
  -- type you switched off rang too: only NPC on, and the sound went off for every auction house deal.)
  -- A deal rings when it pays in a type that is on and shows with your margin, or when it is at or
  -- under your own target price (checked by a search of the item: CheckedPrice).
  local minDiscount = ns.Config.Get("sniperMinDiscount") or 0
  local enabled = Sniper.EnabledKinds()
  local now = GetTime()
  local list = state.targets ~= nil -- a list's rows are few, and their price can be checked: judged each time
  for _, row in ipairs(rows) do
    local key = DealKey(row)
    seen[key] = true
    local price = CheckedPrice(row, key)
    local deal
    local memo = not list and judged[key]
    if memo and memo.price == row.minPrice and memo.qty == row.totalQuantity and now - memo.at < Sniper.JUDGE_KEEP then
      -- The same row as before: the same answer, not judged again.
      if not memo.vendorKnown then
        WaitForItem(row)
      end
      deal = memo.deal or nil
    elseif price == nil then
      Check(row, key) -- at or under your target: the item's search says if it is real
      -- It shows at once, marked "checking" (no sound yet): you see it, and can buy it, while its
      -- search is on its way. Not a price a search found false before.
      local old = state.deals[key]
      if (not old or (old.checking and old.price ~= row.minPrice)) and not Lied(row, key) then
        deal = Sniper.Evaluate(row)
        if deal then
          deal.checking = true
        end
      end
    elseif price then
      WaitForItem(row)
      deal = Sniper.Evaluate(price == row.minPrice and row or { itemKey = row.itemKey, itemID = row.itemID,
        minPrice = price, totalQuantity = row.totalQuantity })
      if not list then
        memo = judged[key] or {}
        judged[key] = memo
        memo.price, memo.qty, memo.at, memo.deal = row.minPrice, row.totalQuantity, now, deal or false
        memo.vendorKnown = ns.Compat.KnowsVendorPrice(row.itemID) == true
      end
    end
    if deal and IsSuppressed(deal) then
      deal = nil -- found gone by a purchase a moment ago: this answer is older than that
    end
    if price == nil then
      -- Waiting for the check: a deal already on the list stays as it is; a new one shows, marked.
      if deal then
        deal.new, deal.seenAt = true, time()
        state.deals[key] = deal
      end
    elseif deal then
      local old = state.deals[key]
      if not old or old.checking then -- new, or its check just said it is real: it rings now
        deal.new = true
        local pays = deal.profits and ns.Opportunities.BestOf(deal.profits, enabled)
        if deal.target ~= nil or (pays and Sniper.Shows(deal, minDiscount, enabled)) then
          newDeals = newDeals + 1
          if JackpotFor(deal, enabled) then
            newJackpots = newJackpots + 1
          end
        end
      else
        deal.new = old.new
      end
      deal.seenAt = time()
      state.deals[key] = deal
    else
      state.deals[key] = nil -- the price went back up, or it was bought
    end
  end
  return newDeals, newJackpots
end

-- At most one sound a second: a whole read brings deals every frame.
function Ding(newDeals, newJackpots)
  if newDeals > 0 and GetTime() - (state.dingAt or -10) >= 1 then
    state.dingAt = GetTime()
  else
    return
  end
  if ns.Config.Get("sniperSound") and PlaySound and SOUNDKIT then
    PlaySound(newJackpots > 0 and (SOUNDKIT.RAID_WARNING or SOUNDKIT.AUCTION_WINDOW_OPEN)
      or SOUNDKIT.AUCTION_WINDOW_OPEN or SOUNDKIT.IG_MAINMENU_OPEN)
  end
end

-- A page of a whole-market round: its deals show at once.
local function OnPage(gen, rows)
  if gen ~= state.gen or not state.running then
    return
  end
  local newDeals, newJackpots = Consider(rows, state.seen)
  state.pageRows = (state.pageRows or 0) + #rows
  state.pages = (state.pages or 0) + 1
  state.lastAnswer = GetTime()
  Ding(newDeals, newJackpots)
  state.newJackpots = (state.newJackpots or 0) + newJackpots
  ns.Events.Fire("SniperChanged", false)
end

local function OnResults(gen, results)
  if gen ~= state.gen then
    return -- an older round, replaced by a newer one ("Sniff now", a new Sieve)
  end
  state.busy = false
  if not state.running then
    return
  end
  state.round = state.round + 1
  state.lastCount = results and #results or 0
  state.lastKind = state.kind
  state.lastDuration = GetTime() - (state.roundStartedAt or GetTime())
  -- A whole read of every page: what it did not see is not on sale anymore (the stopped list showed
  -- them as deals), and the whole market's size is known for the bar (Sniper tab).
  if results and state.kind == "full" and state.query.allPages then
    ns.DB.MarkGoneSince(state.roundStartedTime or time())
    local market = ns.GetMarketDB()
    market.lastScan, market.lastFullCount = time(), #results
  end
  if state.kind == "newest" then
    state.lastNew = ns.AH.NewestCount and ns.AH.NewestCount() or #(results or {})
    state.totalNew = (state.totalNew or 0) + state.lastNew
  end
  if results and state.targets then
    state.now, state.unsure = {}, {}
    for itemID in pairs(state.targets) do
      state.now[itemID] = false
    end
    for _, row in ipairs(results) do
      local key = DealKey(row)
      local price, unsure = CheckedPrice(row, key), false
      if price == nil then
        if Lied(row, key) then
          price = checked[key].real -- an old answer again: the last real price (false: none on sale)
        else
          price, unsure = row.minPrice, true -- its check is on its way: not a real price yet
        end
      end
      if row.itemID and price and (not state.now[row.itemID] or price < state.now[row.itemID]) then
        state.now[row.itemID] = price
        state.unsure[row.itemID] = unsure or nil
      end
    end
  end
  if results then
    local seen = state.seen or {}
    local started = debugprofilestop and debugprofilestop() or 0
    -- The pages were judged as they came (OnPage): only the rows after them are new (the last
    -- page). Judging the whole market again froze the game for a moment at the end of each round.
    local fresh = results
    local done = state.pageRows or 0
    if done > 0 then
      fresh = {}
      for i = done + 1, #results do
        fresh[#fresh + 1] = results[i]
      end
    end
    local newDeals, newJackpots = Consider(fresh, seen)
    if ns.Diag and debugprofilestop then
      ns.Diag.Time("sniperRoundEnd", debugprofilestop() - started)
    end
    Ding(newDeals, newJackpots)
    -- Not on sale anymore (bought, or expired): out of the list. A look at the newest auctions sees
    -- only those: the others stay until the next whole read.
    if state.kind ~= "newest" then
      for key in pairs(state.deals) do
        if not seen[key] then
          state.deals[key] = nil
        end
      end
    end
    state.newJackpots = (state.newJackpots or 0) + newJackpots
    Probe(results)
  end
  ns.Events.Fire("SniperChanged", results ~= nil)
  Schedule()
end

-- "Sniff now": a new round right away, with the Sieve and the name you have now. A round
-- still reading the market is replaced.
function Sniper.RoundNow()
  if not state.running then
    return false
  end
  if state.timer then
    state.timer:Cancel()
    state.timer = nil
  end
  state.busy = false
  state.pausedUntil = nil -- you asked for a round: no more waiting
  Sniper.Round()
  return true
end

-- The Sniper tab tells what to watch now (name, Sieve, list): every round asks again.
function Sniper.SetQueryProvider(provider)
  state.provider = provider
end

function Sniper.GetQueryProvider()
  return state.provider
end

local function Signature(query)
  if not query then
    return ""
  end
  local parts = { query.list or "", query.text or "", tostring(query.minLevel or 0), tostring(query.maxLevel or 0) }
  for _, f in ipairs(query.classFilters or {}) do
    parts[#parts + 1] = string.format("c%s.%s.%s", tostring(f.classID), tostring(f.subClassID), tostring(f.inventoryType))
  end
  for _, f in ipairs(query.filters or {}) do
    parts[#parts + 1] = "f" .. tostring(f)
  end
  for _, id in ipairs(query.itemIDs or {}) do
    parts[#parts + 1] = "i" .. tostring(id)
  end
  return table.concat(parts, "|")
end

local Prepare, RoundAfter -- below

-- A new Sieve or name since the last round: the new query, and the old deals go away.
local function RefreshQuery()
  if not (state.provider and state.query and state.query.fromTab) then
    return -- started with its own query (a slash command, another addon): it keeps it
  end
  local ok, wanted = pcall(state.provider)
  local query = ok and wanted and Prepare(wanted)
  if query and Signature(query) ~= Signature(state.query) then
    state.query = query
    state.targets = query.targets
    state.deals = {}
    Sniper.ForgetJudged()
    ns.Events.Fire("SniperChanged")
  end
end

function Sniper.Round()
  if not state.running or state.busy or Paused() or Suspended() then
    return
  end
  RefreshQuery()
  if not ns.ahOpen then
    Sniper.Stop()
    return
  end
  -- Old auction house: you are buying from an item's page, which the game must keep. The rounds wait
  -- (Scan/AHLegacy.lua holds it HOLD seconds, or until the purchase ends).
  if ns.AH.IsHolding and ns.AH.IsHolding() then
    if not state.holding then
      state.holding = true
      ns.Events.Fire("SniperChanged")
    end
    if not state.timer and C_Timer and C_Timer.NewTimer then
      state.timer = C_Timer.NewTimer(1, function()
        state.timer = nil
        Sniper.Round()
      end)
    end
    return
  end
  state.holding = nil
  -- Old auction house: its whole market comes in one answer (getAll) now and then; the Sniper waits
  -- for one already on its way instead of throwing it away.
  if state.query.allPages and ns.AH.IsReadingAll and ns.AH.IsReadingAll() and ns.Market.IsSummaryRunning() then
    if not state.waitingScan then
      state.waitingScan = GetTime()
      ns.Events.Fire("SniperChanged")
    end
    return
  end
  state.waitingScan = nil
  state.busy = true
  state.gen = (state.gen or 0) + 1
  state.seen = {}
  state.pageRows, state.pages = 0, 0
  state.roundStartedAt, state.roundStartedTime, state.nextAt = GetTime(), time(), nil
  state.newJackpots = 0
  state.lastAnswer = GetTime()
  local gen = state.gen
  local function Done(results)
    OnResults(gen, results)
  end
  state.kind = "full"
  if state.query.itemIDs then
    state.kind = "list"
    ns.Market.SearchItems(state.query.itemIDs, Done, true)
  elseif state.query.allPages and ns.Market.SearchNewest and ns.AH.SendNewestQuery and not ns.AH.CanReadAll() then
    -- Old auction house: only the new auctions (the last pages), fast. Before the first whole read too:
    -- without getAll a whole round would read 50 auctions a page (800 pages on a big server). When
    -- getAll is allowed again (every 15 minutes) a round reads the whole market again.
    state.kind = "newest"
    ns.Market.SearchNewest(Done)
  else
    ns.Market.Search(state.query, Done, function(rows)
      OnPage(gen, rows)
    end, true)
  end
end

-- The next round in `seconds`. The other screen's search still runs then: it waits for it, never cuts
-- it off.
function RoundAfter(seconds)
  state.pausedUntil = GetTime() + seconds
  if C_Timer and C_Timer.NewTimer then
    local function Go()
      state.timer = nil
      if not state.running then
        state.pausedUntil = nil
        return
      end
      if ns.Market.IsBusy() then
        state.pausedUntil = GetTime() + 2
        state.timer = C_Timer.NewTimer(2, Go)
        return
      end
      state.pausedUntil = nil
      Sniper.Round()
    end
    state.timer = C_Timer.NewTimer(seconds, Go)
  end
end

-- Another screen needs the auction house (a search): the round in flight is dropped, the Sniper
-- waits `seconds` and goes on by itself. The screen tells the player (event SniperPaused).
function Sniper.PauseFor(seconds)
  if not state.running then
    return false
  end
  state.gen = (state.gen or 0) + 1 -- the answer of the round in flight is ignored
  state.busy = false
  state.waitingScan = nil -- the pause's own timer starts the next round
  if state.timer then
    state.timer:Cancel()
    state.timer = nil
  end
  RoundAfter(seconds)
  ns.Events.Fire("SniperPaused", seconds)
  return true
end

function Sniper.IsPaused()
  return state.running and Paused()
end

-- A purchase (Trade/Purchase.lua) needs the auction house to itself: the round in flight is dropped
-- (its answer is ignored, its pages are not asked), and no round goes until Resume. After
-- SUSPEND_MAX seconds the Sniper goes on by itself (a purchase that never ended).
function Sniper.Suspend(owner)
  if not state.running then
    return false
  end
  state.gen = (state.gen or 0) + 1
  state.busy, state.waitingScan, state.holding = false, nil, nil
  if state.timer then
    state.timer:Cancel()
    state.timer = nil
  end
  if state.suspendTimer then
    state.suspendTimer:Cancel()
  end
  state.suspended = owner
  ns.Market.CancelSniperSearch()
  if C_Timer and C_Timer.NewTimer then
    state.suspendTimer = C_Timer.NewTimer(Sniper.SUSPEND_MAX, function()
      state.suspendTimer = nil
      if state.suspended == owner then
        ns.Debug("Sniper: a purchase held it too long, sniffing again")
        Sniper.Resume(owner)
      end
    end)
  end
  ns.Events.Fire("SniperChanged")
  return true
end

-- The purchase is over: a round goes now.
function Sniper.Resume(owner)
  if state.suspended == nil or (owner ~= nil and state.suspended ~= owner) then
    return false
  end
  state.suspended = nil
  if state.suspendTimer then
    state.suspendTimer:Cancel()
    state.suspendTimer = nil
  end
  if state.running then
    if state.timer then
      state.timer:Cancel()
      state.timer = nil
    end
    if Paused() or ns.Market.IsOtherSearch() then
      RoundAfter(math.max(1, (state.pausedUntil or 0) - GetTime())) -- another screen's search goes first
    else
      Sniper.Round()
    end
  end
  ns.Events.Fire("SniperChanged")
  return true
end

-- Who suspended the Sniper (a purchase), or nil.
function Sniper.SuspendedBy()
  return state.suspended
end

-- The items a list mode round watches: the list's items, only the names that match the text
-- (when there is text), at most LIST_MAX. Returns itemIDs and targets (itemID -> price or false).
function Sniper.ListItems(listName, text)
  local list = listName and ns.Lists.Get(listName)
  if not list then
    return nil
  end
  local wanted = ns.Search.Normalize(text or "")
  local ids, targets = {}, {}
  for _, entry in ipairs(list.items) do
    local name = ns.Search.NameOf(entry.id) or ns.Compat.GetItemName(entry.id) or ""
    local fits = wanted == "" or ns.Search.Normalize(name):find(wanted, 1, true)
      or ns.Search.Score(text, name) >= 300
    if fits and #ids < Sniper.LIST_MAX then
      ids[#ids + 1] = entry.id
      targets[entry.id] = entry.target or false
    end
  end
  return ids, targets
end

-- Cheapest price of a watched item in the last round: a number, false (none on sale) or nil (not seen yet).
-- Second value: true while that price waits for its check (the market said it, no search has yet).
function Sniper.PriceNow(itemID)
  return state.now[itemID], state.unsure[itemID] == true
end

function Sniper.GetList()
  return state.running and state.query and state.query.list or nil
end

-- query = { text, filters, classFilters, minLevel, maxLevel }. No text and no category = whole market.
-- Fills in what a round needs: the items of a list, or "every page" with no name and no category.
-- Returns nil, "empty" for a list with nothing to watch.
function Prepare(query)
  query = query or {}
  if query.list then
    local ids, targets = Sniper.ListItems(query.list, query.text)
    if not ids or #ids == 0 then
      return nil, "empty"
    end
    query.itemIDs, query.targets = ids, targets
    query.allPages = false
  else
    local hasText = ns.Search.Normalize(query.text or "") ~= ""
    local hasCategory = query.classFilters and #query.classFilters > 0
    query.allPages = not hasText and not hasCategory
  end
  return query
end
Sniper.Prepare = Prepare

-- Starts the Sniper, or starts it again with a new query while it runs (the Sieve's Search button).
function Sniper.Start(query)
  if not ns.ahOpen then
    return false
  end
  local why
  query, why = Prepare(query)
  if not query then
    return false, why
  end
  state.now, state.unsure = {}, {}
  state.probeLive, state.probeRest = nil, nil
  for key in pairs(checking) do
    checking[key] = nil -- a check of the last run: its answer may never come
  end
  if state.timer then
    state.timer:Cancel()
    state.timer = nil
  end
  state.busy = false
  -- The Sniper owns the market while it runs. Its rounds save prices like a scan does. On the old
  -- auction house a whole read in one answer (getAll) is kept: the Sniper waits for it (Round).
  if ns.Market.IsSummaryRunning() and not (ns.AH.IsReadingAll and ns.AH.IsReadingAll()) then
    ns.Market.AbortSummary(true)
  end
  ns.Market.CancelFullWait() -- the Sniper's rounds read the market from now on
  state.query = query
  state.targets = query.targets
  state.running = true
  state.round = 0
  state.lastCount, state.lastKind, state.lastNew, state.totalNew, state.waitingScan = nil, nil, nil, 0, nil
  state.lastDuration, state.nextAt, state.suspended = nil, nil, nil
  state.deals = {}
  Sniper.ForgetJudged()
  -- WoW: Forever, the whole market: the list starts with the last scan's deals (what Stop showed), and
  -- the first round drops those it does not see (OnResults). Before, Start emptied the list for the
  -- whole first round. TBC and Classic Era show them along (GetAllDeals).
  if query.allPages and not ns.AH.legacy then
    -- All of them, from the floor: a smaller margin chosen during the first round shows them too.
    for _, deal in ipairs(LastScanAll()) do
      local copy = {}
      for k, v in pairs(deal) do
        copy[k] = v
      end
      state.deals[copy.key] = copy
    end
  end
  state.waiting, state.waitCount = {}, 0
  ns.Events.Fire("SniperChanged")
  Sniper.Round()
  return true
end

function Sniper.Stop()
  state.running = false
  state.busy = false
  state.pausedUntil, state.suspended, state.nextAt = nil, nil, nil
  if state.timer then
    state.timer:Cancel()
    state.timer = nil
  end
  if state.suspendTimer then
    state.suspendTimer:Cancel()
    state.suspendTimer = nil
  end
  judged = {} -- the next Start judges every row anew
  for key, deal in pairs(state.deals) do
    if deal.checking then
      state.deals[key] = nil -- its check did not answer: never left on the stopped list as a deal
    end
  end
  state.unsure = {}
  Sniper.ForgetLastScanDeals() -- the rounds saved new prices
  ns.Events.Fire("SniperChanged")
end

ns.Events.OnGame("AUCTION_HOUSE_CLOSED", function()
  for key in pairs(checking) do
    checking[key] = nil -- the game forgets a search on its way: no answer comes for it
  end
  if state.running then
    Sniper.Stop()
  end
end)

-- A round that hears nothing for STALL seconds (the game lost an answer, mostly on the old auction
-- house of TBC and Classic Era) starts again, instead of waiting forever with no word.
function Sniper.CheckStall()
  if Suspended() or Paused() or (ns.Market.IsOtherSearch and ns.Market.IsOtherSearch()) then
    return false -- another screen's search runs: never cut it off (it said "did not answer" in Classic)
  end
  if state.running and state.waitingScan and (not ns.Market.IsSummaryRunning() or not ns.AH.IsReadingAll()) then
    Sniper.Round() -- the whole read ended, or a search took its place, without a word
    return true
  end
  -- A list round has no pages: one answer at the end, after a search per item on the old auction house.
  local limit = Sniper.STALL + (state.query and state.query.itemIDs and #state.query.itemIDs * 2 or 0)
  if state.running and state.busy and not Paused() and state.lastAnswer
    and GetTime() - state.lastAnswer > limit then
    ns.Debug("Sniper: no answer for", Sniper.STALL, "seconds, a new round")
    state.busy = false
    Sniper.Round()
    return true
  end
  return false
end
if C_Timer and C_Timer.NewTicker then
  C_Timer.NewTicker(5, Sniper.CheckStall)
end

-- The whole read the Sniper waited for is done: the rounds start, judged against it.
ns.Events.On("ScanFinished", function()
  if state.running and state.waitingScan and not Paused() then
    if C_Timer and C_Timer.After then
      C_Timer.After(0, Sniper.Round)
    else
      Sniper.Round()
    end
  end
end)

-- Old auction house (TBC, Classic Era): a whole read (getAll) is read a little each frame, and its items
-- are judged as they are read (Scan/AHLegacy.lua, event WholeReadRows), so deals show along the read
-- instead of all at its end. Whoever asked for it: a round, or the scan when the auction house opens.
Sniper.JUDGE_PER_FRAME = 500 -- the end of a read the Sniper did not ask for: items judged again a frame

local function RowsOf(rows, from, to)
  local out = {}
  for i = from or 1, math.min(#rows, to or #rows) do
    local row = rows[i]
    local key = row.itemKey
    out[#out + 1] = { itemKey = key, itemID = key and key.itemID, minPrice = row.minPrice,
      totalQuantity = row.totalQuantity }
  end
  return out
end

local function OwnWholeRound()
  return state.busy and state.kind == "full"
end

ns.Events.On("WholeReadRows", function(rows)
  if not state.running then
    return
  end
  local own = OwnWholeRound()
  local newDeals, newJackpots = Consider(RowsOf(rows), own and state.seen or {})
  if own then
    state.lastAnswer = GetTime() -- the round is alive (CheckStall)
  end
  Ding(newDeals, newJackpots)
  ns.Events.Fire("SniperChanged", false)
end)

-- The read is done. A round of the Sniper judges its items again as they are handed out (OnPage);
-- a read it did not ask for (it waited for it) is judged again here, a few hundred items a frame:
-- now against the whole read, and what is not on sale anymore leaves the list.
ns.Events.On("WholeReadDone", function(rows, startedAt)
  if not state.running or OwnWholeRound() then
    return
  end
  local token = {}
  state.judging = token
  local done = 0
  local function Step()
    if state.judging ~= token or not state.running then
      return
    end
    local slice = RowsOf(rows, done + 1, done + Sniper.JUDGE_PER_FRAME)
    done = done + #slice
    local newDeals, newJackpots = Consider(slice, {})
    Ding(newDeals, newJackpots)
    if done < #rows and C_Timer and C_Timer.After then
      C_Timer.After(0, Step)
      return
    end
    state.judging = nil
    for key, deal in pairs(state.deals) do
      if (deal.seenAt or 0) < (startedAt or 0) then
        state.deals[key] = nil
      end
    end
    ns.Events.Fire("SniperChanged", false)
  end
  Step()
end)

-- An item the Sniper asked for arrived: its rows are judged again, now with the vendor price.
local function WaitedItem(_, itemID, success)
  local rows = state.waiting and state.waiting[itemID]
  if not rows then
    return
  end
  state.waiting[itemID] = nil
  state.waitCount = math.max(0, (state.waitCount or 1) - 1)
  if not (state.running and success) then
    return
  end
  -- Rows of an older round, and the round of now reads everything again (a whole read, a list): that
  -- round judges the item by itself, now that the game knows it. The old rows brought back a deal
  -- that was bought in between, until the end of the round. (A look at the newest auctions does not
  -- read the others again: the old rows still count.)
  if rows.gen ~= state.gen and state.kind ~= "newest" then
    return
  end
  for _, row in ipairs(rows) do
    judged[DealKey(row)] = nil -- judged without its vendor price: judge it again
  end
  local newDeals, newJackpots = Consider(rows, {})
  if ns.Diag then
    ns.Diag.Time("sniperItemArrived", newDeals) -- count = items, ms = the deals they brought
  end
  if newDeals > 0 then
    Ding(newDeals, newJackpots)
    ns.Events.Fire("SniperChanged", false)
  end
end
ns.Events.OnGame("ITEM_DATA_LOAD_RESULT", WaitedItem)
ns.Events.OnGame("GET_ITEM_INFO_RECEIVED", WaitedItem)

ns.Events.On("Bought", function(job)
  for key, deal in pairs(state.deals) do
    if deal.itemID == job.itemID then
      state.deals[key] = nil
    end
  end
  ns.Events.Fire("SniperChanged")
end)

-- You changed the watched list while the Sniper runs: the next round uses the new items and targets.
ns.Events.On("ListsChanged", function(name)
  local query = state.running and state.query
  if query and query.list and (name == nil or name == query.list) then
    local ids, targets = Sniper.ListItems(query.list, query.text)
    if ids and #ids > 0 then
      query.itemIDs, state.targets = ids, targets
    end
  end
end)
