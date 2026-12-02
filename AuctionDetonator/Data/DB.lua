-- AuctionDetonator: price database. One table per market, one record per itemID, one row per day.
--
-- Record shape (kept short to save SavedVariables space):
--   items[itemID] = {
--     m = last seen lowest unit price (copper),
--     t = time of the scan that saw it,
--     q = quantity on sale at that scan,
--     i = true when the last value came from an import or a guild sync,
--     x = who sent the record while it came only from someone else, never seen by your own scan or
--         mail: "g" guild sync, "s" a shared string, "c" the Companion's community prices (true in
--         older saves: counts as "g"). Kept 7 days, not 30, and limited in number per source.
--     f = for an x record, when its life began: the first import for "g" and "s" (a resend never
--         makes it live longer), the last community import for "c". It goes 7 days after f.
--     d = { [dayIndex] = { lowestMin, highestMin, maxQuantity, sumOfScans, scans } },
--     h = { time, price, quantity, time, price, quantity, ... }  every scan of the last 48 hours
--     s = { [dayIndex] = { units, sumOfPrices, lowest, highest, confirmedUnits, confirmedSum, sales } }
--         what was SOLD that day (all of it; the confirmed part came from your own mail; sales: how
--         many sales made it, unknown before 0.17.3)
--     o = { time, units, time, units, ... }  units YOU took off the auction house (your sales,
--         purchases, cancels and expiries, from the mail), the last 48 hours
--   }
-- h gives how fast an item sells: when fewer units are on sale than at the scan before, the
-- difference left the auction house: bought, expired or cancelled (it is an estimate). What you
-- took off yourself (o) is not counted: your cancels and expiries are no sales, and your own
-- sales and purchases come from the mail with their real price instead.
--
-- The market value is the price items really SOLD at, never just the price they are listed at
-- (a mount listed at 30x that nobody buys is not its price). Sales come from:
--   * the scans: units that left the auction house between two scans sold at the cheapest price of
--     the first scan (buyers take the cheapest first). An item whose only listing vanishes is not
--     counted (it may have expired), and an overpriced listing never sells while cheaper ones exist;
--   * your own mail: what you sold and bought, at the real price (confirmed). It replaces the
--     drop the scans saw for it, and counts twice in the price of its day.
-- A sale the scans think they saw must be believable (Believable): a troll who cancels or relists
-- his 700g wood made no sale. Your own sales from the mail always count.
-- The current lowest listing (m, d) is still kept: it is "the price now" for posting.
--
-- d, s, h, o and e are TEXT, in memory and in the saved file (Data/Pack.lua, 12/11/2026): as tables
-- they were one line of the saved file per number (millions of lines after a month of scans). The
-- shapes above are what the text holds. Nothing reads record.d, .s, .h, .o or .e directly: DayRow and
-- SetDayRow (one day of d), Sold and SaveSold (the days of s), List and SetList (h, o, e). An older
-- save has tables: each of those takes both, and a table becomes text when it is touched.
local _, ns = ...

local DB = {}
ns.DB = DB

local Pack = ns.Pack

local KEEP_DAYS = 30
local SECONDS_PER_DAY = 86400
local SAMPLE_HOURS = 48     -- scans kept for the 24 h chart and the sales estimate
local SAMPLE_MERGE = 600    -- two scans within 10 minutes are one sample
local MIN_SPAN = 2 * 3600   -- a sales estimate needs scans at least 2 hours apart
local SOLD_DAYS = 14        -- the market value: what sold in the last 14 days (else 30)
local SOLD_GAP = 6 * 3600   -- two scans further apart than this say nothing about sales (in a
                            -- long gap, cancels, expiries and relists look like sales)
local SOLD_WATCH = 6 * 3600 -- "sold nothing in 24 hours" needs this long watching in them (two scans
                            -- 15 minutes apart saw almost no item sell: all "did not sell")
local WATCH_GAP = 2 * 3600  -- TBC, Classic Era: two whole reads further apart see only the longest auctions
local SPIKE = 3             -- a price over 3x the usual one is a spike...
local SPIKE_HELD = 2        -- ...and a sale at it needs that price to hold for 2 scans
local PILE_UNITS, PILE_SHARE = 200, 0.005 -- at a spike, a sliver of a big pile is no sale
local VENDOR_SALE = 2       -- nobody pays over 2x what a vendor always sells it for
local VENDOR_VALUE = 1.2    -- and the trusted value never goes over 1.2x that

local function DayIndex(timestamp)
  return math.floor(timestamp / SECONDS_PER_DAY)
end
DB.DayIndex = DayIndex

local function GetItems(marketKey)
  local market = ns.GetMarketDB(marketKey)
  market.items = market.items or {}
  return market.items
end
DB.GetItems = GetItems

---------------------------------------------------------------- the fields kept as text
-- d as text (an older save has a table: text from now on).
local function DayText(record)
  local d = record.d
  if type(d) ~= "string" then
    d = Pack.Days(d)
    record.d = d
  end
  return d
end

-- The row of one day of d (a copy: SetDayRow writes it back), or nil.
local function DayRow(record, day)
  return Pack.GetDay(DayText(record), day)
end

local function SetDayRow(record, day, row)
  record.d = Pack.SetDay(DayText(record), day, row)
end

-- The days of s as a table to read and to change: { [day] = row }, or nil when nothing sold. The
-- table is kept while the text stays the same (the market value reads it for every item of a
-- list); after a change, SaveSold writes the text.
local soldOpen = setmetatable({}, { __mode = "k" }) -- record -> { text, rows }
local function Sold(record)
  local s = record.s
  if s == nil then
    return nil
  end
  if type(s) == "table" then
    -- An older save: the table is the working copy, and the record gets the text.
    local text = Pack.Days(s)
    if text == "" then
      record.s = nil
      return nil
    end
    record.s = text
    soldOpen[record] = { text = text, rows = s }
    return s
  end
  local open = soldOpen[record]
  if open and open.text == s then
    return open.rows
  end
  local rows = Pack.UnDays(s)
  soldOpen[record] = { text = s, rows = rows }
  return rows
end

-- After a change to the table Sold gave (or a new one): the record's text follows.
local function SaveSold(record, rows)
  local text = Pack.Days(rows)
  if text == "" then
    record.s = nil
    soldOpen[record] = nil
    return
  end
  record.s = text
  soldOpen[record] = { text = text, rows = rows }
end

-- A list field (h, o, e) as a table to read (a copy when it is text), or nil.
local function List(record, field)
  return Pack.UnList(record[field])
end

local function SetList(record, field, list)
  record[field] = Pack.List(list)
end

-- For the tests and the tools: the fields of a record as tables.
function DB.DayRows(record)
  return record and Pack.UnDays(DayText(record)) or {}
end

function DB.SoldRows(record)
  return record and Sold(record) or {}
end

function DB.ListOf(record, field)
  return record and List(record, field) or {}
end

-- For the tests: a record whose working copy of s (Sold) no longer says what its text says is a
-- change that was never written back (it would be lost at the save). Returns nil when all is well.
function DB.SoldOutOfSync()
  for record, open in pairs(soldOpen) do
    if record.s == open.text and Pack.Days(open.rows) ~= open.text then
      return record, open.text, Pack.Days(open.rows)
    end
  end
  return nil
end

-- The itemID of an itemID or of a price key ("itemID:suffix").
local function BaseID(key)
  return tonumber(key) or (type(key) == "string" and tonumber(key:match("^(%d+):"))) or nil
end

-- What a vendor asks for one when it never runs out (Vendors.BuyPrice), or nil. You can always
-- buy it there, so nobody pays the auction house much more.
local function VendorBuy(key)
  local id = BaseID(key)
  return id and ns.Vendors and ns.Vendors.BuyPrice and ns.Vendors.BuyPrice(id) or nil
end
DB.VendorBuy = VendorBuy

-- The lower middle of a list of numbers (it sorts the list), or nil.
local function LowMedian(list)
  if #list == 0 then
    return nil
  end
  table.sort(list)
  return list[math.ceil(#list / 2)]
end

-- The typical cheapest price of a day: the average of its scans. A 1 copper bait that lasted a
-- minute, or a moment when the cheap listings were all bought and only a 46s one was left, moves it
-- very little (the day's lowest and highest are kept too, for the chart).
-- A row from before 0.8.6 has no sum: its low, and never more than half above it.
local function DayValue(row)
  if row[5] and row[5] > 0 then
    return math.floor(row[4] / row[5] + 0.5)
  end
  return math.min(row[2], math.floor(row[1] * 1.5))
end
DB.DayValue = DayValue

-- replacing: the price this same scan wrote before (a cheaper row of the same item came after it).
local function AddDayRow(record, day, price, quantity, replacing)
  local row = DayRow(record, day)
  if not row then
    SetDayRow(record, day, { price, price, quantity, price, 1 })
    return
  end
  if replacing and row[5] then
    row[4] = row[4] - replacing + price
  elseif row[5] then
    row[4], row[5] = row[4] + price, row[5] + 1
  else
    row[4], row[5] = DayValue(row) + price, 2
  end
  if price < row[1] then
    row[1] = price
  end
  if price > row[2] then
    row[2] = price
  end
  if quantity > (row[3] or 0) then
    row[3] = quantity
  end
  SetDayRow(record, day, row)
end

-- One scan can see the same item in several rows: an item with random bonuses ("of the Bear",
-- "of Healing") has one row per bonus. In one scan the record keeps the cheapest of them, never
-- the last one read (the day's high must not become the price of the dearest bonus).
-- scanOf[record] = { id = scanID, high = the day's high before this scan, qty = units so far }
local scanOf = setmetatable({}, { __mode = "k" })

-- Records that came only from someone else (record.x), counted per market (the items table) and
-- per source once, then kept up to date. Forgotten when one becomes yours or the old ones are pruned.
local importedCount = setmetatable({}, { __mode = "k" })
local function ForgetImportedCount()
  for items in pairs(importedCount) do
    importedCount[items] = nil
  end
end

-- Who sent a record that came only from someone else: "g", "s" or "c" (nil when it is yours).
local function ImportKind(record)
  local x = record.x
  if x == "s" or x == "c" then
    return x
  end
  return x and "g" or nil
end

-- The record is yours now (your own scan or mail): no longer only someone else's.
local function MakeOwn(record)
  if record.x then
    record.x, record.f = nil, nil
    ForgetImportedCount()
  end
end

local function Seen(record, minPrice, quantity, now, scanID, priceOnly, itemID)
  MakeOwn(record)
  local day = DayIndex(now)
  if priceOnly then
    -- Only the cheapest auctions were read (TBC, Classic Era): the price, not the units nor a sample
    -- (a sample with a part of the units made the rest look sold).
    record.m, record.t, record.g, record.i = minPrice, now, nil, nil
    AddDayRow(record, day, minPrice, record.q or 0)
    return
  end
  local scan = scanID and scanOf[record]
  local replacing
  if scan and scan.id == scanID then
    replacing = record.m
    scan.qty = scan.qty + quantity
    record.q = scan.qty
    local row = DayRow(record, day)
    local changed = false
    if row and scan.qty > (row[3] or 0) then
      row[3] = scan.qty
      changed = true
    end
    if record.m and minPrice >= record.m then
      if changed then
        SetDayRow(record, day, row)
      end
      return
    end
    -- Cheaper than the row read before in this scan: that row's price was not the day's high.
    if row then
      row[2] = scan.high or minPrice
      changed = true
    end
    if changed then
      SetDayRow(record, day, row)
    end
  elseif scanID then
    local row = DayRow(record, day)
    scanOf[record] = { id = scanID, high = row and row[2], qty = quantity }
  end
  record.m = minPrice
  record.t = now
  record.g = nil
  if not (scan and scan.id == scanID) then
    record.q = quantity
  end
  record.i, record.is = nil, nil
  AddDayRow(record, day, minPrice, record.q or quantity, replacing)
  DB.AddSample(record, now, minPrice, record.q or quantity, itemID)
end

-- scanID: the same value for every row of one scan (Scan/Market.lua); nil = a scan of its own.
-- priceOnly: only the cheapest auctions were read (see Seen).
function DB.SetSeen(itemID, minPrice, quantity, now, marketKey, scanID, priceOnly)
  itemID = tonumber(ns.Compat.Plain(itemID))
  minPrice = tonumber(ns.Compat.Plain(minPrice))
  quantity = tonumber(ns.Compat.Plain(quantity)) or 0
  if not itemID or not minPrice or minPrice <= 0 then
    return false
  end
  local items = GetItems(marketKey)
  local record = items[itemID]
  if not record then
    record = { d = "" }
    items[itemID] = record
  end
  Seen(record, minPrice, quantity, now or time(), scanID, priceOnly, itemID)
  return true
end

---------------------------------------------------------------- bonus variants
-- Items with random bonuses: each bonus has its own price (Medicine Staff of Healing is not
-- Medicine Staff of Shadow Protection). variants[itemID][suffix] = a record like the ones above.

local function GetVariants(marketKey)
  local market = ns.GetMarketDB(marketKey)
  market.variants = market.variants or {}
  return market.variants
end

-- itemLevel: the level of the auction's item key, kept to search the variant again (KABOOM).
function DB.SetVariantSeen(itemID, suffix, minPrice, quantity, now, marketKey, scanID, itemLevel, priceOnly)
  itemID = tonumber(ns.Compat.Plain(itemID))
  suffix = tonumber(ns.Compat.Plain(suffix))
  minPrice = tonumber(ns.Compat.Plain(minPrice))
  quantity = tonumber(ns.Compat.Plain(quantity)) or 0
  if not itemID or not suffix or suffix == 0 or not minPrice or minPrice <= 0 then
    return false
  end
  local variants = GetVariants(marketKey)
  variants[itemID] = variants[itemID] or {}
  local record = variants[itemID][suffix]
  if not record then
    record = { d = "" }
    variants[itemID][suffix] = record
  end
  Seen(record, minPrice, quantity, now or time(), scanID, priceOnly, itemID)
  record.g = nil
  itemLevel = tonumber(ns.Compat.Plain(itemLevel))
  if itemLevel and itemLevel > 0 then
    record.lv = itemLevel
  end
  return true
end

-- A real link of one bonus variant, seen on a listing: the game's tooltip of it shows the exact
-- stats (+6 Stamina, +6 Shadow Resistance). The item key alone only shows the group.
function DB.SetVariantLink(itemID, suffix, link, marketKey)
  local record = DB.GetVariantRecord(itemID, suffix, marketKey)
  link = ns.Compat.Plain(link)
  if record and type(link) == "string" and link:find("item:", 1, true) then
    record.k = link
  end
end

function DB.GetVariantLink(itemID, suffix, marketKey)
  local record = DB.GetVariantRecord(itemID, suffix, marketKey)
  return record and record.k
end

-- Calls fn(suffix, record) for every bonus variant of an item.
function DB.ForEachVariant(itemID, fn, marketKey)
  for suffix, record in pairs(GetVariants(marketKey)[tonumber(itemID) or 0] or {}) do
    fn(suffix, record)
  end
end

function DB.GetVariantRecord(itemID, suffix, marketKey)
  local byItem = GetVariants(marketKey)[tonumber(itemID) or 0]
  return byItem and byItem[tonumber(suffix) or 0]
end

-- The key of an item's prices: the itemID, or "itemID:suffix" for one random bonus ("of the
-- Champion"), whose price is its own (the plain item mixes every bonus).
function DB.PriceKey(itemID, suffix)
  suffix = tonumber(ns.Compat.Plain(suffix)) or 0
  if suffix ~= 0 then
    return string.format("%d:%d", itemID, suffix)
  end
  return itemID
end

-- The price key of an item link: its variant (a random bonus, Compat.LinkVariant) when we know
-- prices of it.
function DB.PriceKeyFromLink(itemID, link)
  local suffix = ns.Compat.LinkVariant(itemID, link)
  if suffix ~= 0 and DB.GetVariantRecord(itemID, suffix) then
    return DB.PriceKey(itemID, suffix)
  end
  return itemID
end

-- True when the item has bonus variants: one price for all of them is not a real price.
function DB.HasVariants(itemID, marketKey)
  return GetVariants(marketKey)[tonumber(itemID) or 0] ~= nil
end

-- TBC, Classic Era: sales are seen auction by auction (Scan/AHLegacy.lua, DB.AddAuctionSale), not
-- from the units that went down between two scans: those counted the auctions that ran out of time
-- (and your own) as sales.
function DB.AuctionSales()
  return ns.AH ~= nil and ns.AH.legacy == true
end

-- One scan in the 48 h history of a record (a scan within 10 minutes replaces the last one).
-- itemID: the record's item (its vendor price tells what nobody pays).
function DB.AddSample(record, now, price, quantity, itemID)
  local h = List(record, "h") or {}
  local n = #h
  if n >= 3 and now - h[n - 2] < SAMPLE_MERGE then
    h[n - 1], h[n] = price, quantity
  else
    -- A new scan: the two scans before it are final now. Units gone between them sold at the
    -- cheapest price of the first one.
    if n >= 6 and not DB.AuctionSales() then
      DB.SaleFromScans(record, h[n - 5], h[n - 4], h[n - 3], h[n - 2], h[n], itemID)
    end
    h[n + 1], h[n + 2], h[n + 3] = now, price, quantity
  end
  local cutoff = now - SAMPLE_HOURS * 3600
  local first = 1
  while h[first] and h[first] < cutoff do
    first = first + 3
  end
  if first > 1 then
    local kept = {}
    for i = first, #h do
      kept[#kept + 1] = h[i]
    end
    h = kept
  end
  SetList(record, "h", h)
end

---------------------------------------------------------------- sold prices

-- Adds `units` sold at `unitPrice` (copper) on the day of `when`. confirmed: from your own mail.
local function AddSold(record, when, unitPrice, units, confirmed)
  if not (unitPrice and unitPrice > 0 and units and units > 0 and when) then
    return
  end
  local rows = Sold(record) or {}
  local day = DayIndex(when)
  local row = rows[day]
  if not row then
    row = { 0, 0, unitPrice, unitPrice }
    rows[day] = row
  end
  if confirmed then
    row[5], row[6] = (row[5] or 0) + units, (row[6] or 0) + unitPrice * units
  end
  row[1], row[2] = row[1] + units, row[2] + unitPrice * units
  if unitPrice < row[3] then
    row[3] = unitPrice
  end
  if unitPrice > row[4] then
    row[4] = unitPrice
  end
  row[7] = (row[7] or 0) + 1
  SaveSold(record, rows)
end

-- How many sales made a day. A row from before 0.17.3 does not say: one when its lowest and
-- highest price are the same, else two or more.
local function Sales(row)
  return row[7] or (row[3] == row[4] and 1 or 2)
end

-- Would anyone really pay `price`? A sale the scans think they saw is none when it is over 2x what
-- a vendor always sells the item for, or when it is at a spike (over 3x the usual cheapest of the
-- last 48 hours) that did not hold for 2 scans: a troll cancelled or relisted. At a spike that
-- held, a sliver of a big pile (1 unit of 6,316) is no sale either. pile: the units on sale.
local function Believable(record, key, price, units, pile)
  local vendorBuy = VendorBuy(key)
  if vendorBuy and price > vendorBuy * VENDOR_SALE then
    return false
  end
  local h, prices, held = List(record, "h") or {}, {}, 0
  for i = 2, #h - 1, 3 do
    prices[#prices + 1] = h[i]
    if h[i] >= price then
      held = held + 1
    end
  end
  local usual = LowMedian(prices)
  if usual and price > usual * SPIKE then
    if held < SPIKE_HELD then
      return false
    end
    if (pile or 0) >= PILE_UNITS and units < pile * PILE_SHARE then
      return false
    end
  end
  return true
end

-- Units you took off the auction house yourself after t1 and up to t2.
local function OwnBetween(record, t1, t2)
  local o = record and List(record, "o")
  local units = 0
  if not o then
    return units
  end
  for i = 1, #o - 1, 2 do
    if o[i] > t1 and o[i] <= t2 then
      units = units + o[i + 1]
    end
  end
  return units
end
DB.OwnBetween = OwnBetween

-- Units that left between two scans and are not yours: someone else's sale (or expiry).
local function Drop(record, t1, qty1, t2, qty2)
  return math.max(0, (qty1 or 0) - (qty2 or 0) - OwnBetween(record, t1, t2))
end

-- Two scans one after the other: (t1, price1, qty1) then (t2, qty2). Units gone sold at price1,
-- when that is believable. key: the item (itemID or price key).
function DB.SaleFromScans(record, t1, price1, qty1, t2, qty2, key)
  if not (t1 and t2 and price1 and qty1 and qty2) or t2 - t1 > SOLD_GAP or t2 <= t1 then
    return 0
  end
  local gone = Drop(record, t1, qty1, t2, qty2)
  if gone <= 0 or qty2 <= 0 then
    return 0 -- nothing left: every listing vanished (sold, or expired: we cannot tell)
  end
  if not Believable(record, key, price1, gone, qty1) then
    return 0
  end
  AddSold(record, t2, price1, gone)
  return gone
end

-- Takes `units` out of the sales the scans saw on the day of `when` (never out of the confirmed
-- ones): for a drop already counted that was yours.
local function TakeFromScanSales(record, when, units)
  local day = DayIndex(when)
  local rows = Sold(record)
  local row = rows and rows[day]
  if not row then
    return
  end
  local scanUnits = row[1] - (row[5] or 0)
  local take = math.min(units, scanUnits)
  if take <= 0 then
    return
  end
  local average = (row[2] - (row[6] or 0)) / scanUnits
  row[1] = row[1] - take
  row[2] = math.max(row[6] or 0, row[2] - math.floor(average * take + 0.5))
  if row[1] <= 0 then
    rows[day] = nil
  end
  SaveSold(record, rows)
end

-- `units` of this item that YOU took off the auction house at `when` (sold, bought, cancelled or
-- expired, from the mail): the drop the scans saw for them is no one else's sale.
local function AddOwn(record, units, when)
  units = tonumber(units) or 0
  if units <= 0 or not when then
    return
  end
  -- A drop already counted (a scan came after the next one): out of that day's scan sales now.
  local h = List(record, "h")
  local n = h and #h or 0
  if n >= 6 and when <= h[n - 5] and not DB.AuctionSales() then
    -- The drop was counted on the day of the scan after it.
    local at = when
    for i = 4, n - 2, 3 do
      if h[i - 3] < when and when <= h[i] then
        at = h[i]
        break
      end
    end
    TakeFromScanSales(record, at, units)
  end
  local o = List(record, "o") or {}
  local cutoff = time() - SAMPLE_HOURS * 3600
  local kept = {}
  for i = 1, #o - 1, 2 do
    if o[i] >= cutoff then
      kept[#kept + 1], kept[#kept + 2] = o[i], o[i + 1]
    end
  end
  if when >= cutoff then
    kept[#kept + 1], kept[#kept + 2] = when, units
  end
  SetList(record, "o", kept)
end

local function RecordFor(itemID, marketKey)
  local items = GetItems(marketKey)
  local record = items[itemID]
  if not record then
    record = { d = "" }
    items[itemID] = record
  end
  MakeOwn(record)
  return record
end

-- Your own auction came back (cancelled or expired), from the mail: not a sale.
function DB.AddOwnRemoval(itemID, units, when, marketKey)
  itemID = tonumber(itemID)
  if not itemID then
    return false
  end
  AddOwn(RecordFor(itemID, marketKey), units, when or time())
  return true
end

-- A sale you saw for sure (your own sale or purchase, from the mail). Returns true when counted.
-- It replaces the drop the scans saw for it (never counted twice).
function DB.AddSale(itemID, unitPrice, units, when, marketKey)
  itemID, unitPrice, units = tonumber(itemID), tonumber(unitPrice), tonumber(units) or 1
  if not itemID or not unitPrice or unitPrice <= 0 then
    return false
  end
  local record = RecordFor(itemID, marketKey)
  when = when or time()
  AddOwn(record, units, when)
  AddSold(record, when, math.floor(unitPrice + 0.5), units, true)
  return true
end

-- Days of sales the scans saw (none of them yours from the mail) that are hard to believe: over 2x
-- what a vendor always sells the item for, or one sale alone at over 3x the item's usual day (a
-- vendor visit after the sale, or data saved before sales had to be believable). { [day] = true }
local function DoubtfulDays(record, key)
  local out = {}
  local s = record and Sold(record)
  if type(s) ~= "table" then
    return out
  end
  local vendorBuy = VendorBuy(key)
  local usual
  for day, row in pairs(s) do
    if type(row) == "table" and (row[1] or 0) > 0 and (row[5] or 0) == 0 then
      local each = row[2] / row[1]
      if vendorBuy and each > vendorBuy * VENDOR_SALE then
        out[day] = true
      elseif Sales(row) == 1 then
        if not usual then
          local all = {}
          for _, r in pairs(s) do
            if type(r) == "table" and (r[1] or 0) > 0 then
              all[#all + 1] = r[2] / r[1]
            end
          end
          usual = LowMedian(all)
        end
        if each > usual * SPIKE then
          out[day] = true
        end
      end
    end
  end
  return out
end

-- The sold prices of the last `days` days: { {price = average of the day, units, day, confirmed,
-- sales}, ... }. Days hard to believe are left out. key: the item (itemID or price key).
local function SoldDays(record, days, key)
  local out = {}
  local s = record and Sold(record)
  if not s then
    return out
  end
  local doubtful = DoubtfulDays(record, key)
  local today = DayIndex(time())
  for day = today - days + 1, today do
    local row = s[day]
    if row and row[1] > 0 and not doubtful[day] then
      local weight = row[1] + (row[5] or 0)
      out[#out + 1] = { price = math.floor((row[2] + (row[6] or 0)) / weight + 0.5), units = row[1], day = day,
        weight = weight, confirmed = row[5] or 0, sales = Sales(row) }
    end
  end
  return out
end

-- The middle price of what sold, each day weighted by how many units sold that day.
local function WeightedMedian(days)
  if #days == 0 then
    return nil
  end
  table.sort(days, function(a, b)
    return a.price < b.price
  end)
  local total = 0
  for _, d in ipairs(days) do
    total = total + (d.weight or d.units)
  end
  local half, run = total / 2, 0
  for _, d in ipairs(days) do
    run = run + (d.weight or d.units)
    if run >= half then
      return d.price
    end
  end
  return days[#days].price
end

-- Market value: the middle price of what SOLD in the last 14 days (else 30), and on how many
-- days there were sales (and those days). nil when no sale was ever seen: a listed price alone is
-- no value.
local function SoldValueOf(record, key)
  local days = SoldDays(record, SOLD_DAYS, key)
  if #days == 0 then
    days = SoldDays(record, KEEP_DAYS, key)
  end
  return WeightedMedian(days), #days, days
end
DB.SoldValueOf = SoldValueOf

-- The value the Sell screens and posting trust: the market value, never over 1.2x what a vendor
-- always sells the item for. Returns value, days, reliable. Reliable: a sale of yours (the mail),
-- or sales on 2 days, or 3 sales. One sale alone may be a troll who cancelled his listing.
function DB.ReliableValue(key, marketKey)
  local value, count, days = SoldValueOf(DB.GetRecord(key, marketKey), key)
  if not value then
    return nil, 0, false
  end
  local confirmed, sales = 0, 0
  for _, d in ipairs(days) do
    confirmed, sales = confirmed + d.confirmed, sales + d.sales
  end
  local vendorBuy = VendorBuy(key)
  if vendorBuy then
    value = math.min(value, math.floor(vendorBuy * VENDOR_VALUE))
  end
  return value, count, confirmed > 0 or count >= 2 or sales >= 3
end

-- The price of the last day something SOLD (the average of that day), that day, and true when it
-- is one sale only that the scans saw (unconfirmed: it may be a cancel). nil: never seen. Days hard
-- to believe are skipped.
function DB.GetLastSold(itemID, marketKey)
  local record = itemID and DB.GetRecord(itemID, marketKey)
  local sold = record and Sold(record)
  if type(sold) ~= "table" then
    return nil
  end
  local doubtful = DoubtfulDays(record, itemID)
  local last
  for day, row in pairs(sold) do
    if type(day) == "number" and type(row) == "table" and (row[1] or 0) > 0 and not doubtful[day]
      and (not last or day > last) then
      last = day
    end
  end
  if not last then
    return nil
  end
  local row = sold[last]
  return math.floor(row[2] / row[1] + 0.5), last, (row[5] or 0) == 0 and Sales(row) == 1
end

-- Units sold and the sold value of the last `days` days (for the tooltip and the screens).
function DB.GetSold(itemID, days, marketKey)
  local rows = SoldDays(DB.GetRecord(itemID, marketKey), days or SOLD_DAYS, itemID)
  local units = 0
  for _, d in ipairs(rows) do
    units = units + d.units
  end
  return WeightedMedian(rows), units, #rows
end

-- TBC, Classic Era: auctions of others gone between two whole reads that could not have run out of
-- time (Scan/AHLegacy.lua): bought, or cancelled (the game does not tell those apart). Kept as
-- sales, and as events for the last 48 hours (record.e = { t, price, units, ... }).
function DB.AddAuctionSale(itemID, suffix, unitPrice, units, when, marketKey)
  itemID, suffix = tonumber(itemID), tonumber(suffix) or 0
  local record = itemID and (suffix ~= 0 and DB.GetVariantRecord(itemID, suffix, marketKey) or GetItems(marketKey)[itemID])
  if not (record and unitPrice and unitPrice > 0 and units and units > 0) then
    return false
  end
  when, unitPrice = when or time(), math.floor(unitPrice + 0.5)
  if not Believable(record, itemID, unitPrice, units, record.q) then
    return false
  end
  AddSold(record, when, unitPrice, units)
  local cutoff = when - SAMPLE_HOURS * 3600
  local kept = {}
  local old = List(record, "e") or {}
  for i = 1, #old - 2, 3 do
    if old[i] >= cutoff then
      kept[#kept + 1], kept[#kept + 2], kept[#kept + 3] = old[i], old[i + 1], old[i + 2]
    end
  end
  kept[#kept + 1], kept[#kept + 2], kept[#kept + 3] = when, unitPrice, units
  SetList(record, "e", kept)
  return true
end

-- Since when the auction-by-auction sales of this market are seen (the first two whole reads).
function DB.AuctionSalesSince(marketKey)
  return ns.GetMarketDB(marketKey).salesSince
end

-- elapsed: the seconds since the read before it (market.salesWatch = { when, seconds, ... }, last 24 h).
function DB.MarkAuctionSales(when, elapsed, marketKey)
  local market = ns.GetMarketDB(marketKey)
  market.salesSince = market.salesSince or when
  if elapsed and elapsed <= WATCH_GAP then
    local kept = {}
    local old = market.salesWatch or {}
    for i = 1, #old - 1, 2 do
      if old[i] >= when - SECONDS_PER_DAY then
        kept[#kept + 1], kept[#kept + 2] = old[i], old[i + 1]
      end
    end
    kept[#kept + 1], kept[#kept + 2] = when, elapsed
    market.salesWatch = kept
  end
end

-- Sales of the last `hours` hours, oldest first: { {t, price, qty}, ... } (the 24 h chart).
-- From the scans: each drop of units between two scans, at the cheapest price of the first one.
-- TBC, Classic Era: the auctions seen sold (DB.AddAuctionSale).
function DB.GetSoldEvents(itemID, hours, marketKey)
  local out = {}
  if DB.AuctionSales() then
    local record = DB.GetRecord(itemID, marketKey)
    local ev = record and List(record, "e") or {}
    local cutoff = time() - (hours or 24) * 3600
    for i = 1, #ev - 2, 3 do
      if ev[i] >= cutoff then
        out[#out + 1] = { t = ev[i], price = ev[i + 1], qty = ev[i + 2] }
      end
    end
    return out
  end
  local samples = DB.GetSamples(itemID, (hours or 24) + 1, marketKey)
  local record = DB.GetRecord(itemID, marketKey)
  local cutoff = time() - (hours or 24) * 3600
  for i = 2, #samples do
    local a, b = samples[i - 1], samples[i]
    local gone = Drop(record, a.t, a.qty, b.t, b.qty)
    if b.t >= cutoff and gone > 0 and (b.qty or 0) > 0 and b.t - a.t <= SOLD_GAP
      and Believable(record, itemID, a.price, gone, a.qty) then
      out[#out + 1] = { t = b.t, price = a.price, qty = gone }
    end
  end
  return out
end

-- How long the last day's scans watched this item's sales, in seconds.
local function SecondsWatched(itemID, marketKey)
  local seconds = 0
  if DB.AuctionSales() then
    local watch = ns.GetMarketDB(marketKey).salesWatch or {}
    local cutoff = time() - SECONDS_PER_DAY
    for i = 1, #watch - 1, 2 do
      if watch[i] >= cutoff then
        seconds = seconds + watch[i + 1]
      end
    end
    return seconds
  end
  local samples = DB.GetSamples(itemID, 25, marketKey)
  for i = 2, #samples do
    local gap = samples[i].t - samples[i - 1].t
    if gap <= SOLD_GAP then
      seconds = seconds + gap
    end
  end
  return seconds
end

-- Units seen selling in the last 24 hours (the same drops the 24 h chart counts), or nil when the
-- scans of the last day are too few to say. A sale seen always counts; none seen means "it does not
-- sell" only after SOLD_WATCH of watching.
function DB.SoldLast24h(itemID, marketKey)
  local units = 0
  for _, sale in ipairs(DB.GetSoldEvents(itemID, 24, marketKey)) do
    units = units + sale.qty
  end
  if units == 0 and SecondsWatched(itemID, marketKey) < SOLD_WATCH then
    return nil
  end
  return units
end

-- Sales from the 48 h of scans a record already has (data saved before sold prices existed).
function DB.BackfillSales(marketKey)
  local filled = 0
  if DB.AuctionSales() then
    return filled
  end
  for itemID, record in pairs(GetItems(marketKey)) do
    local h = List(record, "h")
    if not record.s and h and #h >= 6 then
      for i = 4, #h - 2, 3 do
        filled = filled + DB.SaleFromScans(record, h[i - 3], h[i - 2], h[i - 1], h[i], h[i + 2], itemID)
      end
    end
  end
  return filled
end

-- The scans of the last `hours` hours, oldest first: { {t, price, qty}, ... }
function DB.GetSamples(itemID, hours, marketKey)
  local record = DB.GetRecord(itemID, marketKey)
  local h = record and List(record, "h")
  local out = {}
  if not h then
    return out
  end
  local cutoff = time() - (hours or 24) * 3600
  for i = 1, #h - 2, 3 do
    if h[i] >= cutoff then
      out[#out + 1] = { t = h[i], price = h[i + 1], qty = h[i + 2] }
    end
  end
  return out
end

-- How many units leave the auction house per day (bought, or expired or cancelled by others: your
-- own are not counted), from the scans of the last 48 hours. Returns perDay and the units gone in
-- the last 24 hours, or nil without enough scans.
function DB.SalesPerDay(itemID, marketKey)
  if DB.AuctionSales() then
    local since = DB.AuctionSalesSince(marketKey)
    if not since or time() - since < MIN_SPAN then
      return nil
    end
    local gone, gone24 = 0, 0
    local cutoff = time() - SECONDS_PER_DAY
    for _, sale in ipairs(DB.GetSoldEvents(itemID, SAMPLE_HOURS, marketKey)) do
      gone = gone + sale.qty
      if sale.t >= cutoff then
        gone24 = gone24 + sale.qty
      end
    end
    local span = math.min(SAMPLE_HOURS * 3600, time() - since)
    return gone * SECONDS_PER_DAY / span, gone24
  end
  local samples = DB.GetSamples(itemID, SAMPLE_HOURS, marketKey)
  if #samples < 2 or samples[#samples].t - samples[1].t < MIN_SPAN then
    return nil
  end
  local record = DB.GetRecord(itemID, marketKey)
  local gone, gone24 = 0, 0
  local cutoff = time() - SECONDS_PER_DAY
  for i = 2, #samples do
    local drop = Drop(record, samples[i - 1].t, samples[i - 1].qty, samples[i].t, samples[i].qty)
    if drop > 0 then
      gone = gone + drop
      if samples[i].t >= cutoff then
        gone24 = gone24 + drop
      end
    end
  end
  local span = samples[#samples].t - samples[1].t
  return gone * SECONDS_PER_DAY / span, gone24
end

-- How many to post now: about a third of what sells in a day (others sell too, and a new post
-- every few hours keeps you on top). nil when the sales are unknown.
function DB.SuggestedQuantity(itemID)
  local perDay = DB.SalesPerDay(itemID)
  if not perDay then
    return nil
  end
  return math.max(1, math.floor(perDay / 3 + 0.5)), perDay
end

-- Merges a price seen by someone else (guild sync, a shared string, the Companion's community
-- prices). Keeps the newest value. Returns true when it changed anything.
-- Someone else's data is never trusted blindly: a time in the future is refused (a little clock
-- difference counts as now), a row older than the history we keep is refused, so are an itemID,
-- price or quantity no real auction can have, and your own scan of the last hour always stays.
-- A NEW record (an item you never saw) comes in only for an item the game knows, and only so many,
-- counted apart for each source so one never takes the room of another: IMPORT_NEW_PER_SESSION per
-- session from the guild and as many from shared strings (the Companion's community prices, written
-- by your own app, are not limited per session), IMPORT_MAX_RECORDS in a market from each source.
-- Such a record lives IMPORT_KEEP_DAYS from its first import while no scan or mail of yours sees the
-- item: a guild member resending it does not keep it. A community price may take over a record only
-- the guild or a shared string sent (it then lives as the Companion's).
-- source: "companion" for the Companion's community prices, "share" for a pasted string, "guild"
-- (or nil: the least trusted) for guild sync.
DB.MERGE_MAX_ITEM = 10000000
DB.MERGE_MAX_PRICE = 10000000000 -- 1,000,000 gold for one unit
DB.MERGE_MAX_QUANTITY = 1000000
DB.MERGE_FUTURE_SLACK = 300
DB.MERGE_OWN_WINS = 3600
DB.IMPORT_NEW_PER_SESSION = 2000
DB.IMPORT_MAX_RECORDS = 20000
DB.IMPORT_KEEP_DAYS = 7
local SOURCE_KIND = { companion = "c", share = "s", guild = "g" }
local newThisSession = { g = 0, s = 0 }

-- How many records of the items table came only from someone else: from one source (kind), or all.
local function CountImported(items, kind)
  local counts = importedCount[items]
  if not counts then
    counts = { g = 0, s = 0, c = 0 }
    for _, record in pairs(items) do
      local k = ImportKind(record)
      if k then
        counts[k] = counts[k] + 1
      end
    end
    importedCount[items] = counts
  end
  if kind then
    return counts[kind]
  end
  return counts.g + counts.s + counts.c
end

local function AddImported(items, kind, delta)
  CountImported(items)
  local counts = importedCount[items]
  counts[kind] = math.max(0, counts[kind] + delta)
end

-- True when a record someone else sent has lived its days (from f; an older save without f lives on
-- until the next Prune gives it one).
local function ImportExpired(record, now)
  return record.x and type(record.f) == "number" and now - record.f > DB.IMPORT_KEEP_DAYS * 86400 or false
end

-- True when someone else's row may create a record for an item you never saw.
local function MayCreate(items, itemID, seenAt, now, kind)
  if DayIndex(seenAt) < DayIndex(now) - DB.IMPORT_KEEP_DAYS then
    return false -- it would be pruned at once
  end
  if kind ~= "c" and newThisSession[kind] >= DB.IMPORT_NEW_PER_SESSION then
    return false
  end
  if CountImported(items, kind) >= DB.IMPORT_MAX_RECORDS then
    return false
  end
  return ns.Compat.ItemExists(itemID)
end

-- How many records of the market came only from someone else (source: "guild", "share" or
-- "companion" for one of them; nil for all).
function DB.CountImported(marketKey, source)
  return CountImported(GetItems(marketKey), source and (SOURCE_KIND[source] or "g") or nil)
end

-- 100% local mode (Companion.SetMode), and at every logout and /reload (the community prices are
-- never saved: with them the file grew to millions of lines and the game crashed when it saved or
-- read it): the Companion's community prices leave every market. A record
-- only the community sent goes; a record of yours keeps its own days and loses the community's last
-- price (your next scan gives it one). Returns how many records changed.
function DB.ForgetCommunity()
  local changed = 0
  for _, market in pairs(type(AUCTIONDETONATOR_DB) == "table" and AUCTIONDETONATOR_DB.markets or {}) do
    local items = type(market) == "table" and market.items or {}
    for itemID, record in pairs(items) do
      if type(record) == "table" then
        if ImportKind(record) == "c" then
          items[itemID] = nil
          changed = changed + 1
        elseif record.i and record.is == "c" then
          record.m, record.t, record.q, record.i, record.is = nil, nil, nil, nil, nil
          changed = changed + 1
        end
      end
    end
  end
  ForgetImportedCount()
  return changed
end

-- Exposed for tests: starts the per-session count again (a new session).
function DB.ResetImportBudget()
  newThisSession.g, newThisSession.s = 0, 0
  ForgetImportedCount()
end

function DB.Merge(itemID, minPrice, seenAt, quantity, marketKey, source)
  itemID, minPrice, seenAt = tonumber(itemID), tonumber(minPrice), tonumber(seenAt)
  quantity = tonumber(quantity) or 0
  if not itemID or not minPrice or not seenAt or seenAt ~= seenAt then
    return false
  end
  if itemID < 1 or itemID > DB.MERGE_MAX_ITEM or itemID ~= math.floor(itemID)
    or minPrice < 1 or minPrice > DB.MERGE_MAX_PRICE or minPrice ~= minPrice
    or quantity < 0 or quantity > DB.MERGE_MAX_QUANTITY or quantity ~= quantity then
    return false
  end
  minPrice, quantity = math.floor(minPrice), math.floor(quantity)
  local now = time()
  if seenAt > now + DB.MERGE_FUTURE_SLACK then
    return false -- refuse data from the future
  end
  seenAt = math.min(seenAt, now) -- never newer than now: it would outrank your next scan
  if DayIndex(seenAt) < DayIndex(now) - KEEP_DAYS then
    return false -- older than the history we keep
  end
  local items = GetItems(marketKey)
  local kind = SOURCE_KIND[source] or "g"
  local record = items[itemID]
  if record and ImportExpired(record, now) then
    -- Someone else's record has lived its days: it goes, and only a new one (with the limits) comes.
    AddImported(items, ImportKind(record), -1)
    items[itemID] = nil
    record = nil
  end
  if not record then
    if not MayCreate(items, itemID, seenAt, now, kind) then
      return false
    end
    record = { d = "", x = kind, f = now }
    items[itemID] = record
    AddImported(items, kind, 1)
    if kind ~= "c" then
      newThisSession[kind] = newThisSession[kind] + 1
    end
  elseif kind == "c" and ImportKind(record) == "c" then
    record.f = now -- the community still sends it: it lives on
  end
  record.d = record.d or ""
  -- The community's prices are never saved (DB.ForgetCommunity at logout): they come again from the
  -- data addon at every login. So they go into a day of a record only the community sent; a day of
  -- yours or of the guild would get the same price again at every login.
  if kind ~= "c" or ImportKind(record) == "c" then
    AddDayRow(record, DayIndex(seenAt), minPrice, quantity)
  end
  -- The Companion's community price replaces a price that came from the guild or a shared
  -- string, even when that one claims a newer time (anyone in the guild can pick the time).
  local overGuild = kind == "c" and record.i and record.is ~= "c"
  if record.t and record.t >= seenAt and not overGuild then
    return true
  end
  if kind ~= "c" and record.i and record.is == "c" then
    return true -- a community price is only replaced by your own scan or a newer community price
  end
  if record.m and record.t and not record.i and now - record.t < DB.MERGE_OWN_WINS then
    return true -- your own recent scan stays the price now
  end
  record.m = minPrice
  record.t = seenAt
  record.q = quantity
  record.i = true
  record.is = kind -- where this imported price came from ("g", "s" or "c")
  return true
end

-- itemID, or a price key "itemID:suffix" for one bonus variant (DB.PriceKey): every reader below
-- (latest, sold, 7 days, sales per day, chart) then reads that variant's own prices.
function DB.GetRecord(itemID, marketKey)
  if type(itemID) == "string" then
    local id, suffix = itemID:match("^(%d+):(%-?%d+)$")
    if id then
      return DB.GetVariantRecord(id, suffix, marketKey)
    end
  end
  return GetItems(marketKey)[tonumber(itemID) or 0]
end

-- Returns lastMinPrice, seenAt, quantity, imported (or nil when unknown).
function DB.GetLatest(itemID, marketKey)
  local record = DB.GetRecord(itemID, marketKey)
  if not record or not record.m then
    return nil
  end
  return record.m, record.t, record.q, record.i == true
end

-- Seconds since the item was last seen, or nil.
function DB.GetAge(itemID)
  local _, seenAt = DB.GetLatest(itemID)
  if not seenAt then
    return nil
  end
  return time() - seenAt
end

-- The middle SOLD price of the last `days` days (default 7), or nil when nothing sold.
function DB.GetMedian(itemID, days, marketKey)
  return WeightedMedian(SoldDays(DB.GetRecord(itemID, marketKey), days or 7, itemID))
end

-- The "normal" price for deals: the market value (what sold).
function DB.GetBaseline(itemID)
  return (SoldValueOf(DB.GetRecord(itemID), itemID))
end

-- Market value: the middle price of what SOLD (see SoldValueOf), and on how many days.
function DB.GetMarketValue(itemID)
  local value, days = SoldValueOf(DB.GetRecord(itemID), itemID)
  return value, days
end

-- The market value of one bonus variant ("of Healing"), and on how many days it is based.
function DB.GetVariantMarketValue(itemID, suffix)
  local value, days = SoldValueOf(DB.GetVariantRecord(itemID, suffix), itemID)
  return value, days
end

function DB.GetMedian7d(itemID)
  return DB.GetMedian(itemID, 7)
end

-- How many of the last `days` days have data. A rough "is this item traded?" signal.
function DB.DaysSeen(itemID, days)
  days = days or 7
  local record = DB.GetRecord(itemID)
  if not record then
    return 0
  end
  local today = DayIndex(time())
  local count = 0
  local text = DayText(record)
  for day = today - days + 1, today do
    if Pack.HasDay(text, day) then
      count = count + 1
    end
  end
  return count
end

-- Daily rows for the price chart, oldest first: what SOLD each day.
-- { day = dayIndex, low = lowest sold price, high = highest sold price, avg = average, qty = units sold }
-- or false (no sale seen that day).
function DB.GetHistoryRows(itemID, days)
  days = math.min(days or 7, KEEP_DAYS)
  local record = DB.GetRecord(itemID)
  local sold = record and Sold(record)
  local doubtful = DoubtfulDays(record, itemID)
  local out = {}
  local today = DayIndex(time())
  for i = 1, days do
    local day = today - days + i
    local row = sold and sold[day]
    out[i] = row and row[1] > 0 and not doubtful[day] and { day = day, low = row[3], high = row[4], avg = math.floor(row[2] / row[1] + 0.5),
      qty = row[1] } or false
  end
  return out
end

DB.KEEP_DAYS = KEEP_DAYS

-- The items of the market you have seen yourself (a record only someone else sent is not counted).
function DB.CountItems(marketKey)
  local count = 0
  for _, record in pairs(GetItems(marketKey)) do
    if not record.x then
      count = count + 1
    end
  end
  return count
end

-- Calls fn(itemID, record) for every item seen in the last `maxAge` seconds.
function DB.ForEachRecent(maxAge, fn, marketKey)
  local cutoff = time() - maxAge
  for itemID, record in pairs(GetItems(marketKey)) do
    if record.t and record.t >= cutoff then
      fn(itemID, record)
    end
  end
end

-- TBC and Classic Era up to v0.16.6: the Sniper's looks at the newest auctions and the item searches
-- (the cheapest page only) were saved as if they were all of an item's auctions. A troll auction of
-- 700g became the item's price, and the units not read looked sold. Once per market, the history
-- the scans built (samples, sales they saw, prices a day) goes; your own sales and purchases from the
-- mail stay. The next full scans build it again.
DB.LEGACY_HISTORY_FIX = 1

local function CleanRecord(record)
  record.h = nil
  record.d = ""
  local sold = Sold(record)
  if type(sold) == "table" then
    for day, row in pairs(sold) do
      local units, value = row[5], row[6]
      if units and units > 0 and value then
        local each = math.floor(value / units + 0.5)
        sold[day] = { units, value, each, each, units, value }
      else
        sold[day] = nil
      end
    end
    SaveSold(record, sold)
  end
end

function DB.FixLegacyHistory(marketKey)
  local market = ns.GetMarketDB(marketKey)
  if (market.historyFix or 0) >= DB.LEGACY_HISTORY_FIX then
    return false
  end
  market.historyFix = DB.LEGACY_HISTORY_FIX
  for _, record in pairs(market.items or {}) do
    CleanRecord(record)
  end
  for _, byItem in pairs(market.variants or {}) do
    for _, record in pairs(byItem) do
      CleanRecord(record)
    end
  end
  return true
end

ns.Events.On("Enabled", function()
  if ns.Compat.IsLegacyAH() then
    DB.FixLegacyHistory()
  end
end)

-- Up to 0.17.2 a sale the scans saw was not checked (Believable): a troll's 700g listing that he
-- cancelled became "sold at 700g". Once per market, the days of sales hard to believe go
-- (DoubtfulDays: over 2x a vendor's price, or one sale alone far over the item's other days). Your
-- own sales and purchases from the mail stay.
DB.TRUSTED_FIX = 1

local function DropDoubtful(record, key)
  local removed = 0
  local sold = Sold(record)
  if not sold then
    return removed
  end
  for day in pairs(DoubtfulDays(record, key)) do
    sold[day] = nil
    removed = removed + 1
  end
  if removed > 0 then
    SaveSold(record, sold)
  end
  return removed
end

function DB.FixDoubtfulSales(marketKey)
  local market = ns.GetMarketDB(marketKey)
  if (market.trustedFix or 0) >= DB.TRUSTED_FIX then
    return 0
  end
  market.trustedFix = DB.TRUSTED_FIX
  local removed = 0
  for itemID, record in pairs(market.items or {}) do
    removed = removed + DropDoubtful(record, itemID)
  end
  for itemID, byItem in pairs(market.variants or {}) do
    for _, record in pairs(byItem) do
      removed = removed + DropDoubtful(record, itemID)
    end
  end
  return removed
end

-- Gone: the item is not on sale anymore (bought, expired or cancelled), though its last price is
-- still recent. record.g is when we learned it; seeing the item again clears it.
local GONE_WINDOW = SECONDS_PER_DAY -- only recent items need the mark (saved data stays small)

function DB.IsGone(record)
  return record ~= nil and record.g ~= nil and record.g >= (record.t or 0)
end

-- A whole scan that started at `since` and did not see an item: it is gone. Returns how many.
-- Only for a scan that read every page: a failed or stopped scan proves nothing.
function DB.MarkGoneSince(since, marketKey)
  local cutoff = since - GONE_WINDOW
  local count = 0
  local function Mark(record)
    if record.t and record.t < since and record.t >= cutoff and not DB.IsGone(record) then
      record.g = since
      count = count + 1
    end
  end
  for _, record in pairs(GetItems(marketKey)) do
    Mark(record)
  end
  for _, byItem in pairs(GetVariants(marketKey)) do
    for _, record in pairs(byItem) do
      Mark(record)
    end
  end
  return count
end

-- A search for one item found nothing to buy: it is gone. itemID may be a price key (one bonus).
function DB.MarkGone(itemID, marketKey)
  local record = DB.GetRecord(itemID, marketKey)
  if record and record.t then
    record.g = math.max(time(), record.t)
  end
end

-- Drops days older than KEEP_DAYS (IMPORT_KEEP_DAYS for a record only someone else sent) and items
-- with nothing left, in every market.
local function PruneDays(record, cutoff)
  -- Text: only the start of it is looked at. An older save (tables) is pruned as a table: it
  -- becomes text a few records at a time (DB.PackOld), never all of them in this one pass.
  local days = record.d
  local empty
  if type(days) == "table" then
    for day in pairs(days) do
      if day < cutoff then
        days[day] = nil
      end
    end
    empty = next(days) == nil
  else
    days = Pack.PruneDays(days or "", cutoff)
    record.d = days
    empty = days == ""
  end
  local sold = record.s
  if type(sold) == "table" then
    for day in pairs(sold) do
      if day < cutoff then
        sold[day] = nil
      end
    end
    if next(sold) == nil then
      record.s = nil
    end
  elseif sold ~= nil then
    sold = Pack.PruneDays(sold, cutoff)
    record.s = sold ~= "" and sold or nil
  end
  return empty and record.s == nil
end

function DB.Prune()
  local now = time()
  local cutoff = DayIndex(now) - KEEP_DAYS
  local importedCutoff = DayIndex(now) - DB.IMPORT_KEEP_DAYS
  local removedItems = 0
  ForgetImportedCount()
  for _, market in pairs(AUCTIONDETONATOR_DB.markets) do
    local items = market.items or {}
    for itemID, record in pairs(items) do
      if record.x and type(record.f) ~= "number" then
        record.f = now -- an older save: it lives at most IMPORT_KEEP_DAYS from now
      end
      if ImportExpired(record, now) or PruneDays(record, record.x and importedCutoff or cutoff) then
        items[itemID] = nil
        removedItems = removedItems + 1
      end
    end
    for itemID, byItem in pairs(market.variants or {}) do
      for suffix, record in pairs(byItem) do
        if PruneDays(record, cutoff) then
          byItem[suffix] = nil
        end
      end
      if next(byItem) == nil then
        market.variants[itemID] = nil
      end
    end
  end
  ns.Debug("DB.Prune removed", removedItems, "items")
  return removedItems
end

-- WoW: Forever takes whole silver only, so a price with copper in it cannot be real. Up to 0.8.2
-- the item listings were read wrong (the price of one divided by the number of auctions: 1s
-- for 11 auctions became 9c), and those prices went into the history. This removes them, once.
function DB.RemoveImpossiblePrices(step)
  step = step or 100
  local removed = 0
  for _, market in pairs(AUCTIONDETONATOR_DB.markets) do
    for itemID, record in pairs(market.items or {}) do
      if record.m and record.m % step ~= 0 then
        record.m, record.t, record.q = nil, nil, nil
        removed = removed + 1
      end
      local days, changed = Pack.UnDays(DayText(record)), false
      for day, row in pairs(days) do
        if (row[1] or 0) % step ~= 0 or (row[2] or 0) % step ~= 0 then
          days[day] = nil
          removed = removed + 1
          changed = true
        end
      end
      if changed then
        record.d = Pack.Days(days)
      end
      local h = List(record, "h")
      if h then
        local kept = {}
        for i = 1, #h - 2, 3 do
          if h[i + 1] % step == 0 then
            kept[#kept + 1], kept[#kept + 2], kept[#kept + 3] = h[i], h[i + 1], h[i + 2]
          end
        end
        SetList(record, "h", kept)
      end
      if not record.m and DayText(record) == "" then
        market.items[itemID] = nil
      end
    end
  end
  return removed
end

---------------------------------------------------------------- an older save: tables become text
-- Up to v0.21.24 the days and lists were tables. A record becomes text the first time it is
-- touched; the others a few at a time after the login (DB.PackOld), so no frame waits for all of
-- them. At the logout whatever is left is done at once: the saved file is always all text.
DB.PACK_PER_TICK = 300

local function EachRecord(fn)
  for _, market in pairs(type(AUCTIONDETONATOR_DB) == "table" and AUCTIONDETONATOR_DB.markets or {}) do
    if type(market) == "table" then
      for _, record in pairs(type(market.items) == "table" and market.items or {}) do
        fn(record)
      end
      for _, byItem in pairs(type(market.variants) == "table" and market.variants or {}) do
        if type(byItem) == "table" then
          for _, record in pairs(byItem) do
            fn(record)
          end
        end
      end
    end
  end
end

-- Every record still in the old form becomes text now. Returns how many changed.
function DB.PackAll()
  local changed = 0
  EachRecord(function(record)
    if Pack.Record(record) then
      changed = changed + 1
    end
  end)
  return changed
end

-- The same, PACK_PER_TICK records at a time. Returns how many records are in the old form now.
local packing = false
function DB.PackOld()
  local old = {}
  EachRecord(function(record)
    if Pack.IsOld(record) then
      old[#old + 1] = record
    end
  end)
  if #old == 0 or packing or not (C_Timer and C_Timer.After) then
    return #old
  end
  packing = true
  local at = 0
  local function Step()
    for _ = 1, DB.PACK_PER_TICK do
      at = at + 1
      local record = old[at]
      if not record then
        packing = false
        ns.Debug("DB: older records are text now:", #old)
        return
      end
      Pack.Record(record)
    end
    C_Timer.After(0.05, Step)
  end
  C_Timer.After(1, Step)
  return #old
end

local packOnLogout = false
ns.Events.On("Enabled", function()
  if not packOnLogout then
    packOnLogout = true
    ns.Events.OnGame("PLAYER_LOGOUT", function()
      DB.PackAll()
    end)
  end
  DB.Prune()
  for marketKey in pairs(AUCTIONDETONATOR_DB.markets) do
    DB.FixDoubtfulSales(marketKey)
  end
  if not AUCTIONDETONATOR_DB.soldBackfilled then
    -- Sold prices start now: the last 48 hours of scans already tell some sales.
    for marketKey in pairs(AUCTIONDETONATOR_DB.markets) do
      DB.BackfillSales(marketKey)
    end
    AUCTIONDETONATOR_DB.soldBackfilled = true
  end
  if not AUCTIONDETONATOR_DB.wholeSilverChecked then
    local removed = DB.RemoveImpossiblePrices(100)
    AUCTIONDETONATOR_DB.wholeSilverChecked = true
    ns.Debug("DB: removed", removed, "prices with copper (impossible on WoW: Forever)")
  end
  DB.PackOld()
end)
