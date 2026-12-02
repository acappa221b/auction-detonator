-- AuctionDetonator: the old auction house (TBC Anniversary, Classic Era), dressed as C_AuctionHouse.
--
-- The addon talks to the auction house only through ns.AH, written for C_AuctionHouse (WoW:
-- Forever). TBC has the old API instead: QueryAuctionItems pages of 50 auctions, one stack each,
-- read with GetAuctionItemInfo("list", i). This file answers the C_AuctionHouse calls the addon
-- makes, with the old API, and sends the same events, so every screen works unchanged:
--   * browse (summary scan, Buy searches, Sniper): pages are grouped by item into rows
--     { itemKey, minPrice (per unit), totalQuantity }. The whole market uses the "getAll" query
--     when the game allows it (once every 15 minutes): read first, READ_BUDGET ms a frame so the game
--     stays smooth, then handed out DELIVER items a frame (each item once, with all its auctions);
--   * item search: every page of the exact item name. A stackable item answers as a commodity
--     (unitPrice = stack buyout / count); gear answers as items (buyout of the one auction);
--   * buying: an auction is bought from the page the game has now (PlaceAuctionBid needs its
--     index there); a stack is always bought whole;
--   * posting: the item goes to the sell slot, then PostAuction (prices per stack);
--   * your auctions, bids, cancel, and the full copy (ReplicateItems = getAll).
-- Auction IDs are made up here: an ID points to one list, one index and what the auction was
-- (item, count, buyout, seller), checked again before buying or cancelling.
local ADDON_NAME, ns = ...

local Legacy = {}
ns.AHLegacy = Legacy
-- Trade/Buy.lua asks it: a bid goes out only from a click or a key press here.
Legacy.legacy = true

local PAGE = NUM_AUCTION_ITEMS_PER_PAGE or 50
Legacy.READ_BUDGET = 12      -- ms of a frame spent reading a getAll answer
Legacy.DELIVER = 50          -- items handed out per frame once a getAll answer is read (deals come in bit by bit)
Legacy.SEARCH_MAX_PAGES = 10 -- an exact item search reads at most this many pages
Legacy.KEYS_MAX_PAGES = 3    -- each item of a list search (SearchForItemKeys) reads at most this many
Legacy.NEWEST_PAGES = 4      -- a look at the newest auctions reads at most this many pages from the end
Legacy.HOLD = 30             -- seconds an item's page stays in the game's hands after its search (to buy)
Legacy.PROVISIONAL_MIN = 5   -- a first whole read: an item's median counts once this many of its auctions are read
Legacy.NOW_KEEP = 3 * 3600   -- the market of now is saved: after a /reload it counts this long
Legacy.BUY_WAIT = 8          -- seconds to wait for "You won an auction" of every stack

local function Fire(event, ...)
  ns.Events.FireGame(event, ...)
end

local function Later(fn)
  if C_Timer and C_Timer.After then
    C_Timer.After(0, fn)
  else
    fn()
  end
end

---------------------------------------------------------------- the one query in flight

-- Our queries read the market in the game's own order, with no sort: new auctions come last. The
-- game's window sorts by quality; Legacy.RestoreGameSort gives it back ("WoW UI").
local function NoSort()
  if SortAuctionClearSort then
    pcall(SortAuctionClearSort, "list")
  end
end

-- Exact item searches: by price per unit, cheapest first. The cheapest stacks are then all on the
-- first page, read in one query, and that page stays in the game's hands to buy from. Returns true
-- when the game took the sort.
local function PriceSort()
  if not (SortAuctionClearSort and SortAuctionSetSort) then
    return false
  end
  local ok = pcall(SortAuctionClearSort, "list")
  return ok and pcall(SortAuctionSetSort, "list", "unitprice", false)
end

function Legacy.RestoreGameSort()
  if AuctionFrame_SetSort then
    pcall(AuctionFrame_SetSort, "list", "quality", false)
  end
end

-- The game takes one query at a time, and only when CanSendAuctionQuery() says yes. Our jobs
-- wait here (checked every frame), so ns.Throttle may say "ready" at once.
-- Buying needs the auction on the page the game has now: after an item's search that page is held
-- for HOLD seconds (or until a purchase ends), and background reads wait meanwhile. Before, the
-- Sniper's looks at the newest auctions replaced it twice a second, and no purchase worked.
local ready = {}
local readingAll = false -- a getAll answer is being read: a new query would replace it
local holdUntil = 0
-- A post, a cancel or a bid on its way: no query until the game answers it (a query sent meanwhile
-- can leave your auctions list stuck until the auction house opens again). Ends with the game's
-- answer, a red error, or after ACTION_WAIT seconds.
Legacy.ACTION_WAIT = 10
local busyUntil = 0
local multiselling = false -- several stacks of one post go out one by one

-- A purchase of stacks (commodities) on its way (see "buying" below): its item's search, its price,
-- its bids. Every other query waits meanwhile (Buying), or its page would replace the one to buy
-- from: the Professions cart got "Buying..." for good (its search thrown away) or failed lines.
local quoteWanted = nil -- the price asked before the item's page was in the game's hands
local quote = nil       -- the price given: the stacks picked on the page the game has now
local buying = nil      -- { kind = "item" | "commodity", auctionIDs, won, timer }

local function Holding()
  return GetTime ~= nil and GetTime() < holdUntil
end

function Legacy.ReleaseList()
  holdUntil = 0
end

local function Busy()
  return GetTime ~= nil and GetTime() < busyUntil
end

function Legacy.IsBusy()
  return Busy()
end

-- A purchase on its way: its search, its price not confirmed yet (while the page is held), its bids.
local function Buying()
  return quoteWanted ~= nil or buying ~= nil or (quote ~= nil and Holding())
end

-- The page stays (an item's search, a purchase on its way): the Sniper's rounds wait.
function Legacy.IsHolding()
  return Holding() or Buying()
end

-- The Sniper's purchase mode (Trade/Purchase.lua) owns the auction house from your key press to its
-- end: only its own queries go (its item's searches), every other one waits, background or not.
-- Before, the 30 s hold began when a deal was picked, ran out while you looked, and a list or filtered
-- round, or another screen's search, replaced the page to buy from ("the page changed").
local lock = nil -- { owner, itemID }

function Legacy.Lock(owner, itemID)
  lock = { owner = owner, itemID = itemID }
end

function Legacy.IsLocked()
  return lock ~= nil
end

-- A held back job (a look at the newest auctions) is answered "none" at once (NextReady).
local function Held()
  return Holding() or Buying() or lock ~= nil
end

-- job.front: the search of a purchase, which goes before every other query.
-- job.owner: the purchase that locked the auction house (Legacy.Lock), for its own searches.
local function CanGo(job)
  return not readingAll and not Busy() and not (job.background and Holding())
    and not (lock and job.owner ~= lock.owner)
    and not (Buying() and not job.front) and CanSendAuctionQuery ~= nil and CanSendAuctionQuery("list")
end

local poller = CreateFrame("Frame")
poller:Hide()
-- The first job that may go, goes: a background read waiting for a held page never blocks the
-- search of the item you want to buy. A look at the newest auctions held back is answered "none"
-- (onHeld) so the queue in front of it (Scan/Throttle.lua) does not wait for it either.
local function NextReady()
  for i, job in ipairs(ready) do
    if job.background and job.onHeld and Held() then
      table.remove(ready, i)
      job.onHeld()
      return true
    end
    if CanGo(job) then
      table.remove(ready, i)
      job.fn()
      return true
    end
  end
  return false
end

poller:SetScript("OnUpdate", function(self)
  if #ready == 0 then
    self:Hide()
    return
  end
  NextReady()
end)

-- A post, cancel or bid went out (or goes on: a stack of several): queries wait.
local function StartAction()
  busyUntil = (GetTime and GetTime() or 0) + Legacy.ACTION_WAIT
end

-- The game answered it: queries go again.
local function EndAction()
  busyUntil, multiselling = 0, false
  if #ready > 0 then
    poller:Show()
  end
end

-- The purchase is over: the queries that waited go.
function Legacy.Unlock(owner)
  if lock and (owner == nil or lock.owner == owner) then
    lock = nil
    if #ready > 0 then
      poller:Show()
    end
  end
end

-- background: a read of the whole market or of the newest auctions (it waits for a held page).
-- onHeld: what a background job does instead when an item's page is held (see NextReady).
-- front: a purchase's search, first in the queue. owner: the lock it belongs to (Legacy.Lock).
local function WhenReady(fn, background, onHeld, front, owner)
  local job = { fn = fn, background = background, onHeld = onHeld, front = front, owner = owner }
  if background and onHeld and Held() then
    Later(onHeld)
    return
  end
  if (front or #ready == 0) and CanGo(job) then
    fn()
    return
  end
  table.insert(ready, front and 1 or #ready + 1, job)
  poller:Show()
end

local current = nil -- { kind = "browse" | "item" | "replicate", ... } what the next list answer is for
local nextID = 0
local auctions = {} -- auctionID -> { list, index, sig, itemID, count, buyout, ... }

local function NewID()
  nextID = nextID + 1
  return nextID
end

-- An auction's signature: item, stack size and buyout. The seller is left out: the game sends a
-- seller's name a moment after the rest, and the same auction read before and after must match.
local function Sig(itemID, count, buyout)
  return table.concat({ tostring(itemID), tostring(count), tostring(buyout) }, ":")
end

local function Me()
  return UnitName and UnitName("player") or nil
end

-- The suffix field of an item link (a random bonus, "of the Owl"), or 0.
local function LinkSuffix(link)
  return ns.Compat.LinkVariant(nil, link)
end

local function ItemInfo(itemID)
  if C_Item and C_Item.GetItemInfo then
    return C_Item.GetItemInfo(itemID)
  end
  return GetItemInfo(itemID)
end

local function MaxStack(itemID)
  local _, _, _, _, _, _, _, maxStack = ItemInfo(itemID)
  return tonumber(maxStack)
end
Legacy.MaxStack = MaxStack

-- The old auction house posts stackable items in stacks: a stack size and a number of stacks.
Legacy.STACKS = true

-- Time band of the old API (1 short .. 4 very long) as seconds left (the end of the band).
local BAND_SECONDS = { 30 * 60, 2 * 3600, 12 * 3600, 48 * 3600 }

-- One auction of a list (1-based index), or nil.
local function ReadAuction(list, index)
  local name, texture, count, quality, _, level, _, minBid, minIncrement, buyout, bid, highBidder, _, owner, _,
    saleStatus, itemID, hasAllInfo = GetAuctionItemInfo(list, index)
  if not itemID then
    return nil
  end
  count = math.max(1, tonumber(count) or 1)
  buyout, bid, minBid = tonumber(buyout) or 0, tonumber(bid) or 0, tonumber(minBid) or 0
  local link = GetAuctionItemLink and GetAuctionItemLink(list, index)
  local band = GetAuctionItemTimeLeft and tonumber(GetAuctionItemTimeLeft(list, index))
  return {
    list = list, index = index, name = name, icon = texture, count = count, quality = quality, level = level,
    minBid = minBid, increment = tonumber(minIncrement) or 0, buyout = buyout, bid = bid,
    highBidder = highBidder, owner = owner, saleStatus = saleStatus, itemID = itemID, link = link,
    suffix = LinkSuffix(link), band = band, hasAllInfo = hasAllInfo,
    sig = Sig(itemID, count, buyout),
  }
end

local function Remember(rec)
  rec.auctionID = NewID()
  auctions[rec.auctionID] = rec
  return rec.auctionID
end

-- Is this auction still at its index in its list (nothing moved since we read it)?
local function StillThere(rec)
  local now = rec and ReadAuction(rec.list, rec.index)
  return now ~= nil and now.sig == rec.sig
end

---------------------------------------------------------------- item keys

function Legacy.MakeItemKey(itemID, itemLevel, itemSuffix, battlePetSpeciesID)
  return { itemID = itemID, itemLevel = itemLevel or 0, itemSuffix = itemSuffix or 0,
    battlePetSpeciesID = battlePetSpeciesID or 0 }
end

local function KeyOf(rec)
  return Legacy.MakeItemKey(rec.itemID, 0, rec.suffix)
end

local function KeyString(itemID, suffix)
  return itemID .. ":" .. (suffix or 0)
end

local waitingKeys = {}

function Legacy.GetItemKeyInfo(itemKey)
  local itemID = itemKey and itemKey.itemID
  if not itemID then
    return nil
  end
  local name, _, quality, _, _, _, _, maxStack, equipLoc, icon = ItemInfo(itemID)
  if not name then
    waitingKeys[itemID] = true
    if C_Item and C_Item.RequestLoadItemDataByID then
      pcall(C_Item.RequestLoadItemDataByID, itemID)
    end
    return nil
  end
  return { itemID = itemID, itemName = name, quality = quality, iconFileID = icon,
    isCommodity = (tonumber(maxStack) or 1) > 1, isEquipment = equipLoc ~= nil and equipLoc ~= "" }
end

ns.Events.OnGame("GET_ITEM_INFO_RECEIVED", function(_, itemID)
  if ns.AH == Legacy and itemID and waitingKeys[itemID] then
    waitingKeys[itemID] = nil
    Fire("ITEM_KEY_ITEM_INFO_RECEIVED", itemID)
  end
end)

local function BagSlot(location)
  if location and location.GetBagAndSlot then
    return location:GetBagAndSlot()
  end
  return location and (location.bagID or location.bag), location and (location.slotIndex or location.slot)
end

local function ItemAt(location)
  local bag, slot = BagSlot(location)
  if not (bag and slot) then
    return nil
  end
  if C_Container and C_Container.GetContainerItemInfo then
    local info = C_Container.GetContainerItemInfo(bag, slot)
    return info and info.itemID, info and info.hyperlink, info and info.stackCount, info and info.isBound
  end
  local _, count, _, _, _, _, link, _, _, itemID = GetContainerItemInfo(bag, slot)
  return itemID, link, count, nil
end

function Legacy.GetItemKeyFromItem(location)
  local itemID, link = ItemAt(location)
  return itemID and Legacy.MakeItemKey(itemID, 0, LinkSuffix(link)) or nil
end

local function IsCommodityID(itemID)
  return (MaxStack(itemID) or 1) > 1
end

function Legacy.GetItemCommodityStatus(location)
  local itemID = ItemAt(location)
  local enum = Enum and Enum.ItemCommodityStatus or { Unknown = 0, Item = 1, Commodity = 2 }
  if not itemID or not MaxStack(itemID) then
    return enum.Unknown
  end
  return IsCommodityID(itemID) and enum.Commodity or enum.Item
end

-- A bound item, or damaged gear, does not go into the sell slot (the game wants it repaired).
function Legacy.IsSellItemValid(location)
  local itemID, _, _, isBound = ItemAt(location)
  if itemID == nil or isBound then
    return false
  end
  local bag, slot = BagSlot(location)
  local durability = (C_Container and C_Container.GetContainerItemDurability) or _G.GetContainerItemDurability
  if durability and bag and slot then
    local ok, now, most = pcall(durability, bag, slot)
    if ok and tonumber(now) and tonumber(most) and tonumber(now) < tonumber(most) then
      return false
    end
  end
  return true
end

-- What can go in one post: a stack (stackable items go out as one stack), or every copy of gear.
function Legacy.GetAvailablePostCount(location)
  local itemID = ItemAt(location)
  if not itemID then
    return 0
  end
  local count = (C_Item and C_Item.GetItemCount) or GetItemCount
  local have = count and tonumber(count(itemID)) or 1
  if IsCommodityID(itemID) then
    return math.min(have, MaxStack(itemID) or have)
  end
  return have
end

-- The old API tells the deposit only for the item in the sell slot, and an item goes there only to
-- be posted (it would lock in the bags). So it is worked out from the vendor price, and said so.
Legacy.DEPOSIT_ESTIMATED = true

function Legacy.CalculateCommodityDeposit(itemID, duration, quantity)
  return ns.Compat.EstimateDeposit(itemID, duration, quantity)
end

function Legacy.CalculateItemDeposit(location, duration, quantity)
  local itemID = ItemAt(location)
  return itemID and ns.Compat.EstimateDeposit(itemID, duration, quantity) or nil
end

---------------------------------------------------------------- browse

local browse = nil -- { query, page, groups = {key -> row}, order = {rows}, total, all, readUpTo }

-- The market of now, from the last read of the whole market (getAll, or every page): per item and
-- bonus, the median price of its auctions and how many there are. The Sniper judges a new auction
-- against it, without waiting days for a price history.
local marketNow, marketNowAt, marketNowItems = nil, nil, 0
-- Every auction seen (signature -> how many), and how many auctions the market has: a look at the
-- newest auctions knows which ones are new.
local known, lastTotal = {}, nil
local lastFresh = 0

-- What an item is worth on sale now, robust to troll auctions. The middle auction was not: six
-- auctions of 1 Giant Clam Meat at 700g each against one stack of 5 at 1g made it "worth 700g".
-- Its units by price: the cheapest 15% always count; more, up to 30%, while the price does not
-- jump (over 20% above the one before). The worth is their average price per unit.
Legacy.VALUE_LOW, Legacy.VALUE_HIGH, Legacy.VALUE_JUMP = 0.15, 0.30, 1.2

local function NowValue(prices, counts)
  local order = {}
  local total = 0
  for i = 1, #prices do
    order[i] = i
    total = total + (counts[i] or 1)
  end
  table.sort(order, function(a, b)
    return prices[a] < prices[b]
  end)
  local low, high = total * Legacy.VALUE_LOW, total * Legacy.VALUE_HIGH
  local units, sum, last = 0, 0, nil
  for _, i in ipairs(order) do
    local price, count = prices[i], counts[i] or 1
    if units >= low then
      if units >= high or (last and price > last * Legacy.VALUE_JUMP) then
        break
      end
      count = math.min(count, math.ceil(high - units))
    end
    units, sum, last = units + count, sum + price * count, price
  end
  return units > 0 and math.floor(sum / units + 0.5) or nil
end
Legacy.NowValue = NowValue

-- Sales on the old auction house, auction by auction. An auction of others in the last whole read
-- that is gone from this one was bought, or cancelled (the game does not tell them apart). One that
-- could have run out of time in between is not counted: an expired auction is no sale. The game
-- gives each auction a band of time left; the least time each band can have left:
-- 2 = medium (30 min), 3 = long (2 h), 4 = very long (8 h). 1 = short: it may run out any minute.
-- Before, every unit that went down between two scans (up to 26 hours apart) was a sale.
Legacy.SAFE_LEFT = { [2] = 30 * 60, [3] = 2 * 3600, [4] = 8 * 3600 }

-- The auctions of a whole read, short: { [sig] = { band, n, suffix } }.
local function NoteAuction(b, rec)
  if rec.buyout <= 0 or (rec.owner ~= nil and rec.owner == Me()) then
    return -- a bid only (no price), or yours (the mail says what became of it)
  end
  b.auctions = b.auctions or {}
  local a = b.auctions[rec.sig]
  if not a then
    b.auctions[rec.sig] = { rec.band or 1, 1, rec.suffix or 0 }
  else
    a[1] = math.min(a[1], rec.band or 1) -- the same auction twice: the least time left counts
    a[2] = a[2] + 1
  end
end

-- What sold between two reads `elapsed` seconds apart: { { itemID, suffix, unit, units } }.
function Legacy.SalesBetween(before, now, elapsed)
  local sales = {}
  for sig, a in pairs(before or {}) do
    local gone = a[2] - (now[sig] and now[sig][2] or 0)
    local safe = Legacy.SAFE_LEFT[a[1]]
    if gone > 0 and safe and elapsed <= safe then
      local itemID, count, buyout = sig:match("^(%d+):(%d+):(%d+)$")
      itemID, count, buyout = tonumber(itemID), tonumber(count), tonumber(buyout)
      if itemID and count and count > 0 and buyout and buyout > 0 then
        sales[#sales + 1] = { itemID = itemID, suffix = a[3], unit = buyout / count, units = count * gone }
      end
    end
  end
  return sales
end

-- A whole read is done: what sold since the last one (kept with the market, so a /reload keeps it).
local function NoteSales(b)
  local db = ns.GetMarketDB and ns.GetMarketDB()
  if not db then
    return
  end
  local now = b.auctions or {}
  local last = db.lastRead
  local at = time()
  if type(last) == "table" and type(last.list) == "table" and last.at and at > last.at then
    for _, sale in ipairs(Legacy.SalesBetween(last.list, now, at - last.at)) do
      ns.DB.AddAuctionSale(sale.itemID, sale.suffix, sale.unit, sale.units, at)
    end
    ns.DB.MarkAuctionSales(at, at - last.at)
  end
  db.lastRead = { at = at, list = now }
end

-- A whole read is done: it becomes the market of now. Event WholeReadDone(rows, startedAt): every
-- item of the read (the Sniper judges them all again against it).
local function FinishWhole(b)
  b.finished = true
  NoteSales(b)
  local snapshot, items = {}, 0
  for key, prices in pairs(b.stats) do
    -- "median": the name the readers know (Sniper, Disenchant, VendorPlus); the value is NowValue.
    snapshot[key] = { median = NowValue(prices, b.counts[key]), count = #prices }
    items = items + 1
  end
  marketNow, marketNowAt, marketNowItems = snapshot, time(), items
  -- Saved: after a /reload (or a new login) the Sniper still knows what things are worth until the
  -- next full read (once every 15 minutes). In memory only, the AH deals were 0 after a /reload.
  if ns.GetMarketDB then
    ns.GetMarketDB().now = { at = marketNowAt, items = snapshot, count = items }
  end
  known = b.known
  lastTotal = b.total
  ns.Events.Fire("WholeReadDone", b.order, b.startedAt)
end

-- The market of now. Before the first whole read is done: the auctions read so far, so the Sniper
-- shows deals while that read goes on (the end of the read judges them all again).
-- The saved market of now (FinishWhole), when it is recent enough.
local function LoadSaved()
  if marketNow or not (ns.GetMarketDB and AUCTIONDETONATOR_DB) then
    return
  end
  local saved = ns.GetMarketDB().now
  if type(saved) == "table" and type(saved.items) == "table" and saved.at and time() - saved.at < Legacy.NOW_KEEP then
    marketNow, marketNowAt, marketNowItems = saved.items, saved.at, saved.count or 0
  end
end

function Legacy.MarketNow(itemID, suffix)
  local key = itemID .. ":" .. (suffix or 0)
  LoadSaved()
  if marketNow then
    return marketNow[key]
  end
  local b = browse
  local prices = b and b.whole and not b.finished and b.stats and b.stats[key]
  if prices and #prices >= Legacy.PROVISIONAL_MIN then
    return { median = NowValue(prices, b.counts[key]), count = #prices }
  end
  return nil
end

-- { items = items in it, at = when } of the market of now, or nil before the first whole read.
function Legacy.MarketNowInfo()
  LoadSaved()
  return marketNow and { items = marketNowItems, at = marketNowAt } or nil
end

-- The whole market in one answer (getAll) is allowed now (once every 15 minutes).
function Legacy.CanReadAll()
  if not CanSendAuctionQuery then
    return false
  end
  local _, canAll = CanSendAuctionQuery("list")
  return canAll == true
end

Legacy.CanScanAll = Legacy.CanReadAll
Legacy.FULL_EVERY = 15 * 60 -- the game allows one getAll every 15 minutes

-- Seconds until the game allows the next getAll: 0 = now. An estimate from the last one this addon
-- sent (kept per market); with none known, up to the whole 15 minutes. The summary scan waits for it
-- (Market.lua) instead of reading the market 50 auctions a page (800 pages on a big server).
function Legacy.FullScanWait()
  if Legacy.CanReadAll() then
    return 0
  end
  local db = ns.GetMarketDB and ns.GetMarketDB()
  local last = db and tonumber(db.lastGetAll)
  if not last then
    return Legacy.FULL_EVERY
  end
  return math.max(30, Legacy.FULL_EVERY - (time() - last))
end

-- While a getAll answer comes and is read, the game's own auction window (and any other addon)
-- does not get the list event: it would draw tens of thousands of auctions again on each one (the
-- game froze, and the Blizzard window threw errors on items not loaded yet). They get it back when
-- the read ends, the auction house closes, or after GETALL_MAX seconds with no answer.
Legacy.GETALL_MAX = 120
local muted = nil
local getAllTimer = nil

local function MuteOthers()
  if muted or not GetFramesRegisteredForEvent then
    return
  end
  muted = {}
  for _, f in ipairs({ GetFramesRegisteredForEvent("AUCTION_ITEM_LIST_UPDATE") }) do
    if f ~= ns.Events.frame and f.UnregisterEvent then
      f:UnregisterEvent("AUCTION_ITEM_LIST_UPDATE")
      muted[#muted + 1] = f
    end
  end
end

local function UnmuteOthers()
  local frames = muted
  muted = nil
  for _, f in ipairs(frames or {}) do
    pcall(f.RegisterEvent, f, "AUCTION_ITEM_LIST_UPDATE")
  end
end

-- The getAll read is over (read, replaced or lost): the list is free again.
local function EndGetAll()
  if getAllTimer then
    getAllTimer:Cancel()
    getAllTimer = nil
  end
  readingAll = false
  UnmuteOthers()
end

-- A getAll goes out: no other query until its answer is read (it can take a minute on a big
-- auction house: another query would take its answer).
local function SentGetAll()
  local db = ns.GetMarketDB and ns.GetMarketDB()
  if db then
    db.lastGetAll = time()
  end
  readingAll = true
  MuteOthers()
  if getAllTimer then
    getAllTimer:Cancel()
  end
  if C_Timer and C_Timer.NewTimer then
    getAllTimer = C_Timer.NewTimer(Legacy.GETALL_MAX, function()
      getAllTimer = nil
      if readingAll then
        local job = current
        EndGetAll()
        current = nil
        if job and job.kind == "browse" and job.browse == browse and browse and browse.all then
          Fire("AUCTION_HOUSE_BROWSE_FAILURE") -- the scan ends (it starts again with the next getAll)
        end
        if #ready > 0 then
          poller:Show()
        end
      end
    end)
  end
end

-- A getAll read is on its way or being read now.
function Legacy.IsReadingAll()
  return browse ~= nil and browse.all == true and browse.whole == true and not browse.finished
end

-- The getAll answer came and is read or handed out now (a second or two): a search goes right after.
function Legacy.WholeReadArrived()
  return browse ~= nil and browse.all == true and browse.whole == true and browse.batch ~= nil
end

-- A search of yours never waits for a getAll answer that has not come (it can take a minute on a
-- big auction house): the getAll is dropped and the search goes now. Returns true when it dropped one.
function Legacy.AbandonWholeRead()
  local b = browse
  if not (b and b.all and b.whole and b.batch == nil and readingAll) then
    return false
  end
  b.abandoned = true
  EndGetAll()
  if current and current.browse == b then
    current = nil
  end
  return true
end

-- The Sniper's round in flight is not wanted anymore (it pauses for a purchase): the browse is
-- forgotten, its pages still to ask never go. A getAll whose answer is being read cannot be: false.
function Legacy.DropBrowse()
  if Legacy.AbandonWholeRead() then
    return true
  end
  local b = browse
  if not b or (b.all and readingAll) then
    return false
  end
  browse = nil
  return true
end

-- New auctions the last look at the newest auctions found.
function Legacy.NewestCount()
  return lastFresh
end

-- Modern quality filters (Enum.AuctionHouseFilter) -> the old "rarity" (lowest quality wanted).
local QUALITY_FILTERS = { "PoorQuality", "CommonQuality", "UncommonQuality", "RareQuality", "EpicQuality",
  "LegendaryQuality", "ArtifactQuality" }

local function OldFilters(filters)
  local enum = Enum and Enum.AuctionHouseFilter or {}
  local set = {}
  for _, f in ipairs(filters or {}) do
    set[f] = true
  end
  local rarity, qualities = nil, 0
  for quality, name in ipairs(QUALITY_FILTERS) do
    if enum[name] ~= nil and set[enum[name]] then
      qualities = qualities + 1
      rarity = rarity or (quality - 1)
    end
  end
  if qualities == 0 or qualities == #QUALITY_FILTERS then
    rarity = nil
  end
  local usable = enum.UsableOnly ~= nil and set[enum.UsableOnly] == true
  local exact = enum.ExactMatch ~= nil and set[enum.ExactMatch] == true
  return rarity, usable, exact
end

local function SendBrowsePage()
  local q, page = browse.query, browse.page
  local background = browse.whole == true
  WhenReady(function()
    current = { kind = "browse", browse = browse }
    if browse.all or background then
      NoSort()
    else
      -- A search you make reads its first page sorted by price per unit: the cheapest come first.
      PriceSort()
    end
    if browse.all then
      SentGetAll()
    end
    local minLevel = (q.minLevel or 0) > 0 and q.minLevel or nil
    local maxLevel = (q.maxLevel or 0) > 0 and q.maxLevel or nil
    local classFilters = q.itemClassFilters and #q.itemClassFilters > 0 and q.itemClassFilters or nil
    QueryAuctionItems(q.searchString or "", minLevel, maxLevel, page, browse.usable, browse.rarity, browse.all,
      browse.exact, classFilters)
  end, background)
end

-- Adds one auction to a row of rows (by item and bonus). Returns the row, or nil for a bid-only
-- auction alone (no price).
local function AddToRow(rows, order, rec)
  local key = KeyString(rec.itemID, rec.suffix)
  local row = rows[key]
  local unit = rec.buyout > 0 and math.ceil(rec.buyout / rec.count) or nil
  local mine = rec.owner ~= nil and rec.owner == Me()
  if not row then
    if not unit then
      return nil
    end
    row = { itemKey = KeyOf(rec), minPrice = unit, totalQuantity = rec.count, containsOwnerItem = mine }
    rows[key] = row
    order[#order + 1] = row
    return row
  end
  row.totalQuantity = row.totalQuantity + rec.count
  row.containsOwnerItem = row.containsOwnerItem or mine
  if unit and unit < row.minPrice then
    row.minPrice = unit
  end
  return row
end

-- Reads auctions [from, to] of the answer into the whole list (GetBrowseResults) and returns the
-- rows of just these auctions: an item also seen on an earlier page comes again, with this page's
-- quantity (the price database adds the quantities of one scan and keeps the cheapest).
local function Take(b, rec)
  local row = AddToRow(b.groups, b.order, rec)
  if b.whole then
    b.known[rec.sig] = (b.known[rec.sig] or 0) + 1
    NoteAuction(b, rec)
    if rec.buyout > 0 then
      local key = KeyString(rec.itemID, rec.suffix)
      local prices, counts = b.stats[key], b.counts[key]
      if not prices then
        prices, counts = {}, {}
        b.stats[key], b.counts[key] = prices, counts
      end
      prices[#prices + 1] = math.ceil(rec.buyout / rec.count)
      counts[#counts + 1] = rec.count
    end
  end
  return row
end

local function ReadRange(from, to)
  local rows, order = {}, {}
  local b = browse
  for i = from, to do
    local rec = ReadAuction("list", i)
    if rec then
      Take(b, rec)
      AddToRow(rows, order, rec)
    end
  end
  if b.whole and not b.finished and b.readUpTo >= b.total then
    FinishWhole(b)
  end
  return order
end

-- getAll, after the read: the next DELIVER items, each with all its auctions (one row each).
local function DeliverNext(b)
  local slice = {}
  local to = math.min(b.total, b.readUpTo + Legacy.DELIVER)
  for i = b.readUpTo + 1, to do
    slice[#slice + 1] = b.order[i]
    b.delivered[#b.delivered + 1] = b.order[i]
  end
  b.readUpTo = to
  return slice
end

local function Clock()
  return debugprofilestop and debugprofilestop() or 0
end

-- getAll: reads the answer READ_BUDGET ms a frame (a big auction house is tens of thousands of
-- auctions: in one go the game froze). Then the first items go out (AUCTION_HOUSE_BROWSE_RESULTS_UPDATED).
-- Each 100 auctions read: event WholeReadRows(rows of the items they touched, as read so far), so the
-- Sniper shows deals along the read, not all at once at its end.
local function ReadAllStep(b)
  if browse ~= b then
    EndGetAll()
    return
  end
  -- The game's list changed under the read (another query got through): what is left is not the
  -- whole market. Taken anyway, it saved a part of the auctions as all of them (wrong prices and
  -- "sales"). The read ends as a failure; the next full scan reads it all again.
  if tonumber((GetNumAuctionItems("list"))) ~= b.batch then
    EndGetAll()
    browse = nil
    Fire("AUCTION_HOUSE_BROWSE_FAILURE")
    return
  end
  local started = Clock()
  while b.readCount < b.batch do
    local to = math.min(b.batch, b.readCount + 100)
    local touched, inSlice = {}, {}
    for i = b.readCount + 1, to do
      local rec = ReadAuction("list", i)
      if rec then
        local row = Take(b, rec)
        if row and not inSlice[row] then
          inSlice[row] = true
          touched[#touched + 1] = row
        end
      end
    end
    b.readCount = to
    if #touched > 0 then
      ns.Events.Fire("WholeReadRows", touched)
    end
    if Clock() - started > Legacy.READ_BUDGET then
      break
    end
  end
  if b.readCount < b.batch then
    ns.Events.Fire("FullReadProgress", b.readCount, b.batch)
    Later(function()
      ReadAllStep(b)
    end)
    return
  end
  EndGetAll()
  NextReady() -- a query that waited for the read goes now
  if browse ~= b then
    return -- that query took the list: this read is done with
  end
  b.total = b.batch
  FinishWhole(b)
  b.total, b.readUpTo, b.delivered = #b.order, 0, {}
  DeliverNext(b)
  Fire("AUCTION_HOUSE_BROWSE_RESULTS_UPDATED")
end

-- How far a getAll read is: auctions read, of how many, and when it was asked (nil when none is
-- being read).
function Legacy.ReadAllProgress()
  local b = browse
  if b and b.all and b.batch and not b.finished then
    return b.readCount, b.batch, b.startedAt
  end
  return nil
end

-- A getAll asked and its answer not here yet: the seconds since it was asked (nil otherwise).
function Legacy.AskingAll()
  local b = browse
  if b and b.all and not b.batch and not b.finished then
    return time() - (b.startedAt or time())
  end
  return nil
end

local function ReadNext()
  local b = browse
  local batch, total = GetNumAuctionItems("list")
  batch, total = tonumber(batch) or 0, tonumber(total) or 0
  b.total = total
  b.readUpTo = b.page * PAGE + batch
  if b.whole then
    lastTotal = total
  end
  return ReadRange(1, batch)
end

function Legacy.SendBrowseQuery(query)
  query = query or {}
  local rarity, usable, exact = OldFilters(query.filters)
  browse = { query = query, page = 0, groups = {}, order = {}, total = 0, readUpTo = 0,
    rarity = rarity, usable = usable, exact = exact, startedAt = time() }
  -- The whole market with no filter: one "getAll" answer, when the game allows it now.
  local whole = (query.searchString or "") == "" and #(query.filters or {}) == 0
    and #(query.itemClassFilters or {}) == 0 and (query.minLevel or 0) == 0 and (query.maxLevel or 0) == 0
  if whole then
    browse.whole, browse.stats, browse.counts, browse.known = true, {}, {}, {}
  end
  if whole and CanSendAuctionQuery then
    local _, canAll = CanSendAuctionQuery("list")
    browse.all = canAll == true
  end
  SendBrowsePage()
end

function Legacy.RequestMoreBrowseResults()
  local b = browse
  if not b then
    return
  end
  if b.all then
    Later(function()
      if browse == b and b.delivered then
        Fire("AUCTION_HOUSE_BROWSE_RESULTS_ADDED", DeliverNext(b))
      end
    end)
    return
  end
  b.page = b.page + 1
  SendBrowsePage()
end

function Legacy.HasFullBrowseResults()
  return browse == nil or browse.readUpTo >= browse.total
end

-- getAll: only the items handed out so far.
function Legacy.GetBrowseResults()
  if not browse then
    return {}
  end
  return browse.all and (browse.delivered or {}) or browse.order
end

function Legacy.GetNumBrowseResults()
  return #Legacy.GetBrowseResults()
end

local function OnBrowseAnswer(b)
  if browse ~= b then
    -- A search took its place. A getAll answer that nobody reads frees the list now: before, the
    -- search waited up to GETALL_MAX seconds for it.
    if b.all and readingAll then
      EndGetAll()
      if #ready > 0 and CanGo(ready[1]) then
        table.remove(ready, 1).fn()
      elseif #ready > 0 then
        poller:Show()
      end
    end
    return
  end
  if b.all then
    local batch = GetNumAuctionItems("list")
    b.batch, b.readCount, b.total = tonumber(batch) or 0, 0, math.huge
    readingAll = true
    ReadAllStep(b)
    return
  end
  local rows = ReadNext()
  if b.page == 0 then
    Fire("AUCTION_HOUSE_BROWSE_RESULTS_UPDATED")
  else
    Fire("AUCTION_HOUSE_BROWSE_RESULTS_ADDED", rows)
  end
end

---------------------------------------------------------------- the newest auctions

-- With no sort, the game lists auctions in the order they were made: the newest are on the last
-- pages. One look reads the last page and goes back a page while it still finds new auctions
-- (at most NEWEST_PAGES), and answers with a row per item of the NEW auctions only.
local FinishNewest -- below

local function SendNewestPage(b)
  WhenReady(function()
    if browse ~= b then
      return
    end
    current = { kind = "newest", browse = b }
    NoSort()
    QueryAuctionItems("", nil, nil, b.page, false, nil, false, false, nil)
  end, true, function()
    if browse == b then
      FinishNewest(b) -- an item's page is held for a purchase: no look now, nothing new
    end
  end)
end

function FinishNewest(b)
  for sig, count in pairs(b.seen) do
    if count > (known[sig] or 0) then
      known[sig] = count
    end
  end
  lastFresh = b.fresh
  Later(function()
    if browse == b then
      Fire("AUCTION_HOUSE_BROWSE_RESULTS_UPDATED")
    end
  end)
end

local function OnNewestAnswer(b)
  if browse ~= b then
    return
  end
  local batch, total = GetNumAuctionItems("list")
  batch, total = tonumber(batch) or 0, tonumber(total) or 0
  lastTotal = total
  local lastPage = math.max(0, math.ceil(total / PAGE) - 1)
  if b.probe then
    -- How many auctions there are was not known: now the last page.
    b.probe = false
    if lastPage > 0 then
      b.page = lastPage
      SendNewestPage(b)
      return
    end
  end
  local freshHere = 0
  for i = 1, batch do
    local rec = ReadAuction("list", i)
    if rec then
      local count = (b.seen[rec.sig] or 0) + 1
      b.seen[rec.sig] = count
      if count > (known[rec.sig] or 0) then
        freshHere = freshHere + 1
        AddToRow(b.groups, b.order, rec)
      end
    end
  end
  b.fresh = b.fresh + freshHere
  b.pagesRead = b.pagesRead + 1
  -- A short last page, or a page mostly new: the page before it may have new auctions too.
  if b.page > 0 and b.pagesRead < Legacy.NEWEST_PAGES and (batch < PAGE or freshHere * 2 > batch) then
    b.page = b.page - 1
    SendNewestPage(b)
    return
  end
  FinishNewest(b)
end

function Legacy.SendNewestQuery()
  browse = { query = {}, page = 0, groups = {}, order = {}, total = 0, readUpTo = 0, newest = true,
    seen = {}, fresh = 0, pagesRead = 0 }
  if lastTotal then
    browse.page = math.max(0, math.ceil(lastTotal / PAGE) - 1)
  else
    browse.probe = true
  end
  SendNewestPage(browse)
end

---------------------------------------------------------------- several exact items (a list)

-- C_AuctionHouse.SearchForItemKeys: one exact-name search per item, one after the other, and one
-- answer at the end with a row per item on sale (AUCTION_HOUSE_BROWSE_RESULTS_UPDATED).
local function SendKeysPage(b)
  local item = b.keys[b.at]
  WhenReady(function()
    if browse ~= b then
      return
    end
    current = { kind = "keys", browse = b }
    b.sorted = PriceSort()
    QueryAuctionItems(item.name, nil, nil, item.page, false, nil, false, true, nil)
  end)
end

-- The next item with a name (an item not in the game's cache waits a moment for it, then is
-- skipped), or the end.
local function NextKey(b)
  if browse ~= b then
    return
  end
  local item = b.keys[b.at]
  if not item then
    Later(function()
      if browse == b then
        Fire("AUCTION_HOUSE_BROWSE_RESULTS_UPDATED")
      end
    end)
    return
  end
  item.name = item.name or ItemInfo(item.itemID)
  if item.name then
    SendKeysPage(b)
  elseif item.tries < 5 and C_Timer and C_Timer.After then
    item.tries = item.tries + 1
    if C_Item and C_Item.RequestLoadItemDataByID then
      pcall(C_Item.RequestLoadItemDataByID, item.itemID)
    end
    C_Timer.After(0.3, function()
      NextKey(b)
    end)
  else
    b.at = b.at + 1
    NextKey(b)
  end
end

local function OnKeysAnswer(b)
  if browse ~= b then
    return
  end
  local item = b.keys[b.at]
  local batch, total = GetNumAuctionItems("list")
  batch, total = tonumber(batch) or 0, tonumber(total) or 0
  local rows = {}
  for i = 1, batch do
    local rec = ReadAuction("list", i)
    if rec and rec.itemID == item.itemID and (item.suffix == 0 or rec.suffix == item.suffix) then
      rows[#rows + 1] = AddToRow(b.groups, b.order, rec)
    end
  end
  if not b.sorted and (item.page + 1) * PAGE < total and item.page + 1 < Legacy.KEYS_MAX_PAGES then
    item.page = item.page + 1
  else
    b.at = b.at + 1
    if (item.page + 1) * PAGE < total then
      for _, row in ipairs(rows) do
        row.partial = true -- the cheapest pages only: its price is right, its units are not all
      end
    end
  end
  NextKey(b)
end

function Legacy.SearchForItemKeys(itemKeys)
  local keys = {}
  for _, key in ipairs(itemKeys or {}) do
    if key.itemID then
      keys[#keys + 1] = { itemID = key.itemID, suffix = key.itemSuffix or 0, page = 0, tries = 0 }
    end
  end
  browse = { query = {}, page = 0, groups = {}, order = {}, total = 0, readUpTo = 0, keys = keys, at = 1 }
  NextKey(browse)
end

---------------------------------------------------------------- item search

local searches = {} -- itemID -> { key, list = {records} }
local search = nil  -- the one in flight: { key, name, page, list }
-- A purchase asked before the item's page was in the game's hands: its search goes first (forBuy),
-- the price comes when that search is done (StartCommoditiesPurchase). A newer search never throws
-- it away.
local Quote -- below: the price of a purchase from the page the game has now

local function SendSearchPage(s)
  WhenReady(function()
    if s.dropped then
      return
    end
    current = { kind = "item", search = s }
    s.sorted = PriceSort()
    -- An item with a random bonus is named "... of the Owl" on sale: not an exact match of its
    -- name. The search then takes every name that starts with it, and keeps that bonus only. Gear
    -- with no bonus known too (a whole read can lose it): the exact name found nothing on sale.
    local exact = (s.key.itemSuffix or 0) == 0 and (MaxStack(s.key.itemID) or 1) > 1
    QueryAuctionItems(s.name, nil, nil, s.page, false, nil, false, exact, nil)
  end, nil, nil, s.forBuy, s.owner)
end

local function FinishSearch(s)
  if search == s then
    search = nil
  end
  holdUntil = (GetTime and GetTime() or 0) + Legacy.HOLD -- this page is the one to buy from
  table.sort(s.list, function(a, b)
    local ua = a.buyout > 0 and a.buyout / a.count or math.huge
    local ub = b.buyout > 0 and b.buyout / b.count or math.huge
    return ua < ub
  end)
  searches[s.key.itemID] = s
  if IsCommodityID(s.key.itemID) then
    Fire("COMMODITY_SEARCH_RESULTS_UPDATED", s.key.itemID)
  else
    Fire("ITEM_SEARCH_RESULTS_UPDATED", s.key)
  end
  local wanted = quoteWanted
  if wanted and wanted.itemID == s.key.itemID then
    quoteWanted = nil
    Quote(wanted.itemID, wanted.quantity)
  end
end

local function OnSearchAnswer(s)
  if s.dropped then
    return
  end
  local batch, total = GetNumAuctionItems("list")
  batch, total = tonumber(batch) or 0, tonumber(total) or 0
  local wantSuffix = s.key.itemSuffix or 0
  for i = 1, batch do
    local rec = ReadAuction("list", i)
    if rec and rec.itemID == s.key.itemID and (wantSuffix == 0 or rec.suffix == wantSuffix) then
      rec.page = s.page
      Remember(rec)
      s.list[#s.list + 1] = rec
    end
  end
  if not s.sorted and (s.page + 1) * PAGE < total and s.page + 1 < Legacy.SEARCH_MAX_PAGES then
    s.page = s.page + 1
    SendSearchPage(s)
  else
    s.lastPage = s.page
    s.partial = (s.page + 1) * PAGE < total -- the cheapest page(s) only
    FinishSearch(s)
  end
end

-- The last search of this item read only its cheapest page(s): its price is right, its units are
-- not all of them (Scan/ItemSearch.lua saves the price only).
function Legacy.IsSearchPartial(itemID)
  local s = searches[itemID]
  return s ~= nil and s.partial == true
end

-- The name is needed for the old search; an item not in the game's cache yet waits for it.
function Legacy.SendSearchQuery(itemKey)
  local itemID = itemKey and itemKey.itemID
  if not itemID then
    return
  end
  local s = { key = Legacy.MakeItemKey(itemID, 0, itemKey.itemSuffix), page = 0, list = {}, tries = 0 }
  -- The item of the purchase that locked the auction house: its own search, first in line.
  local locked = lock ~= nil and lock.itemID == itemID
  s.owner = locked and lock.owner or nil
  s.forBuy = (quoteWanted ~= nil and quoteWanted.itemID == itemID) or locked
  local old = search
  if old and not old.forBuy then
    old.dropped = true -- a newer search: that one is not wanted anymore
  end
  search = s
  local function Go()
    if s.dropped then
      return
    end
    s.name = ItemInfo(itemID)
    if s.name then
      SendSearchPage(s)
    elseif s.tries < 10 and C_Timer and C_Timer.After then
      s.tries = s.tries + 1
      if C_Item and C_Item.RequestLoadItemDataByID then
        pcall(C_Item.RequestLoadItemDataByID, itemID)
      end
      C_Timer.After(0.3, Go)
    else
      FinishSearch(s) -- unknown item: nothing on sale
    end
  end
  Go()
end

local function Found(itemID)
  local s = searches[itemID]
  return s and s.list or {}
end

local function TimeLeft(rec)
  return rec.band and BAND_SECONDS[rec.band] or nil
end

function Legacy.GetNumCommoditySearchResults(itemID)
  return #Found(itemID)
end

-- A stack: unitPrice is the buyout of the stack per unit; bought whole (quantity = its count).
function Legacy.GetCommoditySearchResultInfo(itemID, index)
  local rec = Found(itemID)[index]
  if not rec or rec.buyout <= 0 then
    return rec and { itemID = itemID, quantity = rec.count, auctionID = rec.auctionID } or nil
  end
  local mine = rec.owner ~= nil and rec.owner == Me()
  return {
    itemID = itemID, quantity = rec.count, unitPrice = math.ceil(rec.buyout / rec.count),
    auctionID = rec.auctionID, containsOwnerItem = mine, numOwnerItems = mine and rec.count or 0,
    timeLeftSeconds = TimeLeft(rec), stackBuyout = rec.buyout,
  }
end

function Legacy.GetNumItemSearchResults(itemKey)
  return itemKey and #Found(itemKey.itemID) or 0
end

function Legacy.GetItemSearchResultInfo(itemKey, index)
  local rec = itemKey and Found(itemKey.itemID)[index]
  if not rec then
    return nil
  end
  local nextBid = rec.bid > 0 and (rec.bid + math.max(1, rec.increment)) or rec.minBid
  return {
    itemKey = KeyOf(rec), auctionID = rec.auctionID, quantity = 1, itemLink = rec.link,
    buyoutAmount = rec.buyout > 0 and rec.buyout or nil, bidAmount = rec.bid > 0 and rec.bid or nil,
    minBid = nextBid > 0 and nextBid or nil, containsOwnerItem = rec.owner ~= nil and rec.owner == Me(),
    timeLeftSeconds = TimeLeft(rec),
  }
end

function Legacy.HasFullCommoditySearchResults()
  return true
end
Legacy.HasFullItemSearchResults = Legacy.HasFullCommoditySearchResults

function Legacy.RequestMoreCommoditySearchResults() end
Legacy.RequestMoreItemSearchResults = Legacy.RequestMoreCommoditySearchResults

---------------------------------------------------------------- buying

local Acks
local function EndBuy(ok)
  local b = buying
  buying = nil
  holdUntil = 0
  EndAction()
  if not b then
    return
  end
  if b.timer then
    b.timer:Cancel()
  end
  if b.kind == "commodity" then
    -- The units bought: all of them, or a share when some stacks failed (gone, outbid).
    local units = b.units and b.want > 0 and math.floor(b.units * math.min(1, Acks(b) / b.want)) or nil
    Fire(ok and "COMMODITY_PURCHASE_SUCCEEDED" or "COMMODITY_PURCHASE_FAILED", units)
  elseif ok then
    Fire(b.isBid and "BID_ADDED" or "AUCTION_HOUSE_PURCHASE_COMPLETED", b.auctionIDs[1])
  else
    local enum = Enum and Enum.AuctionHouseError
    Fire("AUCTION_HOUSE_SHOW_ERROR", b.moved and "moved" or (enum and (enum.ItemNotFound or enum.NotFound)))
  end
end

-- Each stack is answered once: "Bid accepted." (a buyout too) or "You won an auction" (one of them
-- may not come), or a red error. The purchase ends when every stack is answered.
function Acks(b)
  return math.max(b.placed or 0, b.won or 0)
end

local function CheckBuyDone(b)
  if not b.placing and Acks(b) + (b.failed or 0) >= (b.want or 1) then
    EndBuy(Acks(b) > 0)
  end
end

local function StartBuyTimer(b)
  StartAction()
  if C_Timer and C_Timer.NewTimer then
    b.timer = C_Timer.NewTimer(Legacy.BUY_WAIT, function()
      if buying == b then
        EndBuy(Acks(b) > 0)
      end
    end)
  end
end

-- An auction of the page the game has now, or nil when it moved or is gone. When it is not at its
-- place anymore (a purchase before it moved the page), the same auction is looked for on the page:
-- same item, bonus, stack size and buyout, not yours, not taken already (skip).
local function OnPage(auctionID, skip)
  local rec = auctions[auctionID]
  if not (rec and rec.list == "list" and current and current.kind == "item" and current.search
    and current.search.lastPage == rec.page) then
    return nil
  end
  if StillThere(rec) and not (skip and skip[rec.index]) then
    return rec
  end
  local batch = tonumber((GetNumAuctionItems("list"))) or 0
  for i = 1, batch do
    if not (skip and skip[i]) then
      local now = ReadAuction("list", i)
      if now and now.sig == rec.sig and now.suffix == rec.suffix and not (now.owner and now.owner == Me()) then
        rec.index = i
        return rec
      end
    end
  end
  return nil
end

function Legacy.PlaceBid(auctionID, amount)
  local rec = OnPage(auctionID)
  if not rec then
    -- Known, but the game has another page now: it is not gone, the page must come back first.
    buying = { kind = "item", auctionIDs = { auctionID }, won = 0, moved = auctions[auctionID] ~= nil }
    Later(function()
      EndBuy(false)
    end)
    return
  end
  local isBid = rec.buyout <= 0 or amount < rec.buyout
  buying = { kind = "item", auctionIDs = { auctionID }, won = 0, placed = 0, failed = 0, isBid = isBid, want = 1 }
  PlaceAuctionBid("list", rec.index, amount)
  StartBuyTimer(buying)
end

-- Stacks are bought whole: the cheapest stacks of the last search that make at least quantity.
-- A price cap (the Sniper: the highest price per unit you buy at) takes only stacks at or under it:
-- before, the next stack could cost more, and the purchase failed with "the price went up".
local priceCap = nil -- { itemID, unit }

function Legacy.SetPriceCap(itemID, unit)
  priceCap = unit and { itemID = itemID, unit = unit } or nil
end

local function UnderCap(itemID, rec)
  return not (priceCap and priceCap.itemID == itemID) or math.ceil(rec.buyout / rec.count) <= priceCap.unit
end

-- The cheapest stacks on the page the game has now, or nil.
local function Pick(itemID, quantity)
  local picked, units, total = {}, 0, 0
  for _, rec in ipairs(Found(itemID)) do
    if units >= quantity then
      break
    end
    local mine = rec.owner and rec.owner == Me()
    if rec.buyout > 0 and UnderCap(itemID, rec) and OnPage(rec.auctionID) and not mine then
      picked[#picked + 1] = rec
      units = units + rec.count
      total = total + rec.buyout
    end
  end
  return units > 0 and { itemID = itemID, picked = picked, units = units, total = total } or nil
end

function Quote(itemID, quantity)
  quote = Pick(itemID, quantity)
  if not quote then
    Fire("COMMODITY_PRICE_UNAVAILABLE")
    return
  end
  Fire("COMMODITY_PRICE_UPDATED", math.ceil(quote.total / quote.units), quote.total, quote.units)
end

function Legacy.StartCommoditiesPurchase(itemID, quantity)
  quoteWanted = nil
  -- The price goes out at once, in the same click: a purchase that confirms by itself (the Sniper's
  -- "Buy all of them") places its bids from the click. A frame later the game blocked them
  -- (PlaceAuctionBid wants a key press or a click) and every such purchase "did not work".
  if Pick(itemID, quantity) then
    Quote(itemID, quantity)
    return
  end
  -- Not on the page the game has now (never searched, or another page since: the Professions cart
  -- bought "Buying..." forever): its search first, the price when it is done. That price asks for
  -- a key press to confirm (it comes after the click).
  Legacy.SearchToBuy(itemID, quantity)
end

-- The item's search, then its price (COMMODITY_PRICE_UPDATED): it goes before every other query.
function Legacy.SearchToBuy(itemID, quantity)
  quoteWanted = { itemID = itemID, quantity = quantity }
  Legacy.SendSearchQuery(Legacy.MakeItemKey(itemID))
end

-- The bids of a purchase are going out (ConfirmCommoditiesPurchase): a blocked one is counted here.
function Legacy.IsPlacing()
  return buying ~= nil and buying.placing == true
end

-- The game blocked a bid (each wants a click or a key press): that stack is not bought.
ns.Events.OnGame("ADDON_ACTION_BLOCKED", function(_, _, functionName)
  local b = buying
  if ns.AH == Legacy and b and b.placing and tostring(ns.Compat.Plain(functionName) or ""):find("Bid", 1, true) then
    b.blocked = (b.blocked or 0) + 1
  end
end)

function Legacy.ConfirmCommoditiesPurchase(itemID, quantity)
  local q = quote
  quote = nil
  if not q or q.itemID ~= itemID then
    -- The quote went (a blocked confirm, a new search): the same stacks again from the page.
    q = quantity and Pick(itemID, quantity)
  end
  if not q then
    -- The page changed (another search, or the stacks were bought): its search again, and a new
    -- price for the next key press. Before, the cart line failed.
    Legacy.SearchToBuy(itemID, quantity)
    return
  end
  -- Highest index first: buying one does not move the ones before it in this frame.
  table.sort(q.picked, function(a, b)
    return a.index > b.index
  end)
  local b = { kind = "commodity", auctionIDs = {}, won = 0, placed = 0, failed = 0, want = 0, units = 0, placing = true }
  buying = b
  local taken, blocked = {}, false
  for _, rec in ipairs(q.picked) do
    local now = OnPage(rec.auctionID, taken)
    if now then
      local before = b.blocked or 0
      PlaceAuctionBid("list", now.index, now.buyout)
      if (b.blocked or 0) > before then
        blocked = true -- not sent: the next key press buys it
      else
        taken[now.index] = true
        b.auctionIDs[#b.auctionIDs + 1] = rec.auctionID
        b.units = b.units + rec.count
      end
    end
  end
  b.placing = false
  b.want = #b.auctionIDs
  if b.want == 0 then
    buying = nil
    if blocked then
      -- Nothing went out: the quote stays for the key press the game wants (Trade/Buy.lua shows it
      -- again; the blocked bids of a purchase that did go out are not its business).
      quote = q
      Fire("ADDON_ACTION_BLOCKED", ADDON_NAME, "PlaceAuctionBid()")
      return
    end
    Legacy.SearchToBuy(itemID, quantity) -- none of them on the page now: a new price
    return
  end
  StartBuyTimer(b)
end

function Legacy.CancelCommoditiesPurchase()
  quote, quoteWanted, priceCap = nil, nil, nil
end

---------------------------------------------------------------- posting

-- The item in the sell slot now (its item ID), or nil.
function Legacy.SellSlotItemID()
  if not GetAuctionSellItemInfo then
    return nil
  end
  local name, _, _, _, _, _, _, _, _, itemID = GetAuctionSellItemInfo()
  if not name then
    return nil
  end
  return tonumber(itemID) or true
end

-- A click on the game's sell slot, as its own button does it (the button and the mouse button).
local function ClickSellSlot()
  ClickAuctionSellItemButton(_G.AuctionsItemButton, "LeftButton")
end

-- Takes the item out of the sell slot, back to the bags (after a post that did not go out, the
-- item would stay there, locked in the bags).
function Legacy.ClearSellSlot()
  if Legacy.SellSlotItemID() then
    ClearCursor()
    ClickSellSlot()
    ClearCursor()
  end
end

-- The item goes to the sell slot first (the old API posts what is there). The slot is emptied
-- first, always: the same item put in again does nothing, and an item already there may be another
-- copy (another random bonus). All in the same click, and the game tells at once what it holds.
local function ToSellSlot(location)
  local bag, slot = BagSlot(location)
  if not (bag and slot) then
    return false
  end
  local itemID = ItemAt(location)
  ClearCursor()
  Legacy.ClearSellSlot()
  if C_Container and C_Container.PickupContainerItem then
    C_Container.PickupContainerItem(bag, slot)
  else
    PickupContainerItem(bag, slot)
  end
  ClickSellSlot()
  ClearCursor()
  local inSlot = Legacy.SellSlotItemID()
  return inSlot ~= nil and (inSlot == true or inSlot == itemID)
end

-- The old PostAuction takes prices per STACK. It goes out already confirmed (the 6th argument):
-- the game's own price warning would wait for a click on the hidden Blizzard window, and its answer
-- is not to be trusted on every client (nothing at all on some: every post looked like "confirm").
-- Our Sell tab asks first when a price is low. The result comes by chat line ("Auction created.")
-- and by the AUCTION_MULTISELL_* events of several stacks.
local lastPost = nil

local function Post(location, args)
  if not ToSellSlot(location) then
    error("sellslot: the item did not go into the sell slot")
  end
  lastPost = args
  StartAction()
  PostAuction(args[1], args[2], args[3], args[4], args[5], true)
  return false
end

function Legacy.IsMultiselling()
  return multiselling
end

-- `stacks` stacks of `quantity` each, priced per unit. Returns true when the game wants a confirmation.
function Legacy.PostCommodity(location, duration, quantity, unitPrice, stacks)
  local stackPrice = unitPrice * quantity
  return Post(location, { stackPrice, stackPrice, duration, quantity, math.max(1, stacks or 1) })
end

-- Gear: quantity auctions of one item each.
function Legacy.PostItem(location, duration, quantity, bid, buyout)
  return Post(location, { bid or buyout, buyout, duration, 1, quantity or 1 })
end

-- Never needed now (every post goes out confirmed); kept for the shared Post.Confirm.
function Legacy.ConfirmPostCommodity()
  lastPost = nil
  error("nothing to confirm")
end
Legacy.ConfirmPostItem = Legacy.ConfirmPostCommodity

-- Our post asked for a confirmation, or the server said no: the hidden Blizzard window shows its own
-- popup too. Ours is enough (its Accept would do nothing: the post is not in its hands).
local function HidePostPopup(which)
  if ns.AH == Legacy and lastPost and _G.StaticPopup_Hide then
    _G.StaticPopup_Hide(which)
  end
end
ns.Events.OnGame("AUCTION_HOUSE_POST_WARNING", function()
  HidePostPopup("AUCTION_HOUSE_POST_WARNING")
end)
ns.Events.OnGame("AUCTION_HOUSE_POST_ERROR", function()
  HidePostPopup("AUCTION_HOUSE_POST_ERROR")
end)

---------------------------------------------------------------- your auctions and bids

-- The same auction keeps its ID from one read of a list to the next (by item, bonus, stack size,
-- buyout and which copy it is): what we know of it (undercut, cancelling) stays with it.
local stableIDs = { owner = {}, bidder = {} }

local function ListIDs(list)
  local ids = {}
  local batch = tonumber((GetNumAuctionItems(list))) or 0
  local old, new, copies = stableIDs[list] or {}, {}, {}
  for i = 1, batch do
    local rec = ReadAuction(list, i)
    if rec then
      local key = rec.sig .. ":" .. tostring(rec.suffix)
      copies[key] = (copies[key] or 0) + 1
      key = key .. "#" .. copies[key]
      local id = old[key]
      if id then
        rec.auctionID = id
        auctions[id] = rec
      else
        Remember(rec)
      end
      new[key] = rec.auctionID
      ids[#ids + 1] = rec
    end
  end
  stableIDs[list] = new
  return ids
end

local owned, bids = {}, {}
local wantOwned, wantBids = false, false

local function ReadOwned()
  wantOwned = false
  owned = ListIDs("owner")
  Fire("OWNED_AUCTIONS_UPDATED")
end

function Legacy.QueryOwnedAuctions()
  wantOwned = true
  if GetOwnerAuctionItems then
    GetOwnerAuctionItems(0)
  end
  Later(function()
    if wantOwned then
      ReadOwned()
    end
  end)
end

function Legacy.GetNumOwnedAuctions()
  return #owned
end

function Legacy.GetOwnedAuctionInfo(index)
  local rec = owned[index]
  if not rec then
    return nil
  end
  local status = Enum and Enum.AuctionStatus or { Active = 0, Sold = 1 }
  return {
    auctionID = rec.auctionID, itemKey = KeyOf(rec), itemLink = rec.link, quantity = rec.count,
    buyoutAmount = rec.buyout > 0 and math.ceil(rec.buyout / rec.count) or nil, bidAmount = rec.bid,
    status = (rec.saleStatus == 1) and status.Sold or status.Active, timeLeftSeconds = TimeLeft(rec),
  }
end

-- Cancels waiting for the game's "Auction cancelled.", oldest first: { id, timer }.
local cancels = {}

local function CancelDone(entry)
  for i, c in ipairs(cancels) do
    if c == entry then
      table.remove(cancels, i)
      break
    end
  end
  if entry.timer then
    entry.timer:Cancel()
  end
  if #cancels == 0 then
    EndAction()
  end
end

-- Where the auction is in your list now: its place when nothing moved, else the first unsold one
-- that is the same (a cancel before it moved the list).
local function FindOwned(rec)
  if StillThere(rec) then
    return rec.index
  end
  local batch = tonumber((GetNumAuctionItems("owner"))) or 0
  for i = 1, batch do
    local now = ReadAuction("owner", i)
    if now and now.sig == rec.sig and now.suffix == rec.suffix and now.saleStatus ~= 1 and now.bid == rec.bid then
      return i
    end
  end
  return nil
end

function Legacy.CancelAuction(auctionID)
  local rec = auctions[auctionID]
  local index = rec and rec.list == "owner" and FindOwned(rec)
  if not index then
    Legacy.QueryOwnedAuctions() -- the list moved: read it again
    error("auction moved")
  end
  rec.index = index
  local entry = { id = auctionID }
  cancels[#cancels + 1] = entry
  StartAction()
  if C_Timer and C_Timer.NewTimer then
    -- No answer: the list is read again (it says if it went).
    entry.timer = C_Timer.NewTimer(Legacy.ACTION_WAIT, function()
      CancelDone(entry)
      Legacy.QueryOwnedAuctions()
    end)
  end
  CancelAuction(index) -- the game's own (old) CancelAuction
end

-- Cancelling an auction with a bid costs a part of the bid (AUCTION_CANCEL_COST percent).
function Legacy.GetCancelCost(auctionID)
  local rec = auctions[auctionID]
  local percent = tonumber(_G.AUCTION_CANCEL_COST) or 0
  if not rec or (rec.bid or 0) <= 0 or percent <= 0 then
    return 0
  end
  return math.floor(rec.bid * percent / 100)
end

function Legacy.QueryBids()
  wantBids = true
  if GetBidderAuctionItems then
    GetBidderAuctionItems()
  end
  Later(function()
    if wantBids then
      wantBids = false
      bids = ListIDs("bidder")
      Fire("BIDS_UPDATED")
    end
  end)
end

function Legacy.GetNumBids()
  return #bids
end

function Legacy.GetBidInfo(index)
  local rec = bids[index]
  if not rec then
    return nil
  end
  return {
    auctionID = rec.auctionID, itemKey = KeyOf(rec), itemLink = rec.link, bidAmount = rec.bid,
    minBid = rec.bid > 0 and (rec.bid + math.max(1, rec.increment)) or rec.minBid,
    buyoutAmount = rec.buyout > 0 and rec.buyout or nil,
    bidder = rec.highBidder and UnitGUID and UnitGUID("player") or nil, timeLeftSeconds = TimeLeft(rec),
  }
end

---------------------------------------------------------------- the full copy (getAll)

function Legacy.ReplicateItems()
  local _, canAll = CanSendAuctionQuery("list")
  if not canAll then
    return -- the game says "not now": Replicate.lua waits and says so
  end
  WhenReady(function()
    current = { kind = "replicate" }
    SentGetAll()
    QueryAuctionItems("", nil, nil, 0, false, nil, true, false, nil)
  end, true)
end

function Legacy.GetNumReplicateItems()
  return tonumber((GetNumAuctionItems("list"))) or 0
end

-- Replicate indexes start at 0.
function Legacy.GetReplicateItemInfo(index)
  return GetAuctionItemInfo("list", index + 1)
end

function Legacy.GetReplicateItemLink(index)
  return GetAuctionItemLink("list", index + 1)
end

function Legacy.GetReplicateItemTimeLeft(index)
  local band = tonumber(GetAuctionItemTimeLeft("list", index + 1))
  return band and (band - 1) or nil -- Enum.AuctionHouseTimeLeftBand starts at 0 (Short)
end

---------------------------------------------------------------- answers of the game

-- ns.Throttle asks this; the waiting happens in WhenReady above.
function Legacy.IsThrottledMessageSystemReady()
  return true
end

-- A page is read once the game sent all of it: every auction with its seller and its link (they
-- come a moment after the rest). A seller whose character is gone never comes: after PAGE_WAIT
-- seconds the page is read as it is. A whole-market read (getAll) is read at once.
Legacy.PAGE_WAIT = 2

local function PageLoaded()
  local batch = tonumber((GetNumAuctionItems("list"))) or 0
  for i = 1, batch do
    local _, _, _, _, _, _, _, _, _, _, _, _, _, owner, _, _, itemID, hasAllInfo = GetAuctionItemInfo("list", i)
    if itemID and itemID ~= 0 and not hasAllInfo
      and (owner == nil or not (GetAuctionItemLink and GetAuctionItemLink("list", i))) then
      return false
    end
  end
  return true
end

local function Answer(job)
  if job.answered then
    return
  end
  job.answered = true
  if current == job and job.kind ~= "item" then
    current = nil -- buying uses the item search's page: that one stays
  end
  if job.kind == "browse" then
    OnBrowseAnswer(job.browse)
  elseif job.kind == "keys" then
    OnKeysAnswer(job.browse)
  elseif job.kind == "newest" then
    OnNewestAnswer(job.browse)
  elseif job.kind == "item" then
    OnSearchAnswer(job.search)
  elseif job.kind == "replicate" then
    EndGetAll() -- the copy is the game's list now: whoever asked reads it from there
    Fire("REPLICATE_ITEM_LIST_UPDATE")
    if #ready > 0 then
      poller:Show()
    end
  end
end

ns.Events.OnGame("AUCTION_ITEM_LIST_UPDATE", function()
  if ns.AH ~= Legacy then
    return
  end
  local job = current
  if not job or job.answered then
    return -- the Blizzard window's own query, or a later update of a page already read
  end
  local whole = job.kind == "replicate" or (job.browse and job.browse.all)
  if not whole and (tonumber((GetNumAuctionItems("list"))) or 0) > PAGE then
    return -- a dropped getAll's answer came late: not this page, which comes next
  end
  if not whole and not PageLoaded() then
    if not job.waitStarted then
      job.waitStarted = true
      if C_Timer and C_Timer.After then
        C_Timer.After(Legacy.PAGE_WAIT, function()
          if current == job then
            Answer(job)
          end
        end)
      end
    end
    return -- the next update brings the rest
  end
  Answer(job)
end)

-- Every change of your auctions (a post, a cancel, a sale) is read: the list is never old.
ns.Events.OnGame("AUCTION_OWNED_LIST_UPDATE", function()
  if ns.AH == Legacy and (wantOwned or ns.ahOpen) then
    ReadOwned()
  end
end)

ns.Events.OnGame("AUCTION_BIDDER_LIST_UPDATE", function()
  if ns.AH == Legacy and wantBids then
    wantBids = false
    bids = ListIDs("bidder")
    Fire("BIDS_UPDATED")
  end
end)

-- The old API answers in the chat: "You won an auction for X", "Bid accepted.", "Auction created.",
-- "Auction cancelled." (ERR_AUCTION_* of the game, read in its own language).
local function Matches(message, pattern)
  if type(pattern) ~= "string" then
    return false
  end
  if pattern:find("%%s") then
    local lua = "^" .. pattern:gsub("([%%%(%)%.%+%-%*%?%[%]%^%$])", "%%%1"):gsub("%%%%s", ".+") .. "$"
    return message:find(lua) ~= nil
  end
  return message == pattern
end

ns.Events.OnGame("CHAT_MSG_SYSTEM", function(_, message)
  if ns.AH ~= Legacy or type(message) ~= "string" then
    return
  end
  if Matches(message, ERR_AUCTION_STARTED) then
    if multiselling then
      StartAction() -- the next stack is on its way
    else
      EndAction()
    end
    Fire("AUCTION_HOUSE_AUCTION_CREATED")
  elseif Matches(message, ERR_AUCTION_REMOVED) and #cancels > 0 then
    local entry = cancels[1]
    CancelDone(entry)
    Fire("AUCTION_CANCELED", entry.id)
  elseif buying and Matches(message, ERR_AUCTION_BID_PLACED) then
    buying.placed = (buying.placed or 0) + 1
    CheckBuyDone(buying)
  elseif buying and Matches(message, ERR_AUCTION_WON_S) then
    buying.won = (buying.won or 0) + 1
    CheckBuyDone(buying)
  end
end)

-- Several stacks of one post: the game counts them.
ns.Events.OnGame("AUCTION_MULTISELL_START", function()
  if ns.AH == Legacy then
    multiselling = true
    StartAction()
  end
end)
ns.Events.OnGame("AUCTION_MULTISELL_UPDATE", function(_, posted, total)
  if ns.AH ~= Legacy then
    return
  end
  posted, total = tonumber(posted), tonumber(total)
  if posted and total and posted >= total then
    EndAction()
  else
    StartAction()
  end
end)
ns.Events.OnGame("AUCTION_MULTISELL_FAILURE", function()
  if ns.AH == Legacy then
    EndAction()
  end
end)

-- A red error while a post or a cancel waits: the game answered (no).
ns.Events.OnGame("UI_ERROR_MESSAGE", function()
  if ns.AH == Legacy and Busy() and not buying then
    for _, entry in ipairs(cancels) do
      if entry.timer then
        entry.timer:Cancel()
      end
    end
    if #cancels > 0 then
      wipe(cancels)
      Legacy.QueryOwnedAuctions()
    end
    EndAction()
  end
end)

-- A red error while buying (gone, outbid, no money): the purchase failed.
ns.Events.OnGame("UI_ERROR_MESSAGE", function(_, _, message)
  if ns.AH == Legacy and buying and type(message) == "string" then
    for _, name in ipairs({ "ERR_ITEM_NOT_FOUND", "ERR_AUCTION_HIGHER_BID", "ERR_NOT_ENOUGH_MONEY",
      "ERR_AUCTION_BID_OWN", "ERR_AUCTION_DATABASE_ERROR" }) do
      if _G[name] == message then
        buying.failed = (buying.failed or 0) + 1 -- that stack is lost; the others still count
        CheckBuyDone(buying)
        return
      end
    end
  end
end)

ns.Events.OnGame("AUCTION_HOUSE_CLOSED", function()
  current, browse, search, quote, quoteWanted, lock, priceCap = nil, nil, nil, nil, nil, nil, nil
  EndGetAll()
  for _, entry in ipairs(cancels) do
    if entry.timer then
      entry.timer:Cancel()
    end
  end
  wipe(cancels)
  busyUntil, multiselling = 0, false
  holdUntil = 0
  wipe(ready)
  wipe(auctions)
  if buying then
    EndBuy(false)
  end
end)
