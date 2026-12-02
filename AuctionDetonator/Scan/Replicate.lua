-- AuctionDetonator: the full copy of the auction house (ReplicateItems): every auction at once, with
-- its bid and its time band. The game gives it only every few minutes and may say nothing when it
-- says no, so it is never the main scan (rule 4): it only feeds "Ending bids", on a click.
--
-- Auction: { itemID, name, icon, quality, link, priceKey, count, bid, nextBid, buyout, band
--            ("short" < 30 min | "medium" 30 min to 2 h), worth, profit, kind ("ah" | "vendor") }
local _, ns = ...

local Replicate = {}
ns.Replicate = Replicate

local Plain = ns.Compat.Plain

Replicate.CHUNK = 500  -- auctions read per frame (a full house is many thousands)
Replicate.WAIT = 20    -- seconds without an answer (after the ask went out): the game said "not now"
Replicate.COOLDOWN = 15 * 60 -- the game gives the copy once every 15 minutes

local state = {
  reading = false,
  token = 0,
  lastRead = nil,  -- time() of the last copy read
  failedAt = nil,  -- time() the game last said no
  total = 0,       -- auctions in the last copy
  auctions = {},   -- the ones that end soon and take a bid
}

function Replicate.IsSupported()
  local api = ns.AH
  return api ~= nil and api.ReplicateItems ~= nil and api.GetNumReplicateItems ~= nil
    and api.GetReplicateItemInfo ~= nil
end

function Replicate.IsReading()
  return state.reading
end

-- lastRead, total, failedAt
function Replicate.Info()
  return state.lastRead, state.total, state.failedAt
end

-- Seconds until the game gives the copy again (0: now). Counted from the last copy read.
function Replicate.CooldownLeft()
  if not state.askedAt or not state.lastRead then
    return 0
  end
  return math.max(0, state.askedAt + Replicate.COOLDOWN - time())
end

function Replicate.Auctions()
  return state.auctions
end

local function BandOf(index)
  if not ns.AH.GetReplicateItemTimeLeft then
    return nil
  end
  local band = tonumber(Plain(ns.AH.GetReplicateItemTimeLeft(index)))
  local enum = Enum and Enum.AuctionHouseTimeLeftBand
  local short = enum and enum.Short or 0
  local medium = enum and enum.Medium or 1
  if band == short then
    return "short"
  elseif band == medium then
    return "medium"
  end
  return nil
end

-- What winning it is worth: the market value (its bonus variant when it has one) after the cut, or
-- what a vendor pays, whichever is more.
function Replicate.Value(itemID, priceKey, count, nextBid)
  local market = ns.DB.GetMarketValue(priceKey) or (priceKey ~= itemID and ns.DB.GetMarketValue(itemID))
  local ahNet = market and ns.Pricing.Net(market * count) or 0
  local vendor = (ns.Compat.GetVendorPrice(itemID, true) or 0) * count
  local worth, kind = ahNet, "ah"
  if vendor > ahNet then
    worth, kind = vendor, "vendor"
  end
  if worth <= 0 then
    return nil, nil, nil
  end
  return worth, worth - nextBid, kind
end

-- Is this value you? The game gives a GUID, a name, "Name-Realm" or (old clients) true.
local function IsMe(value, me)
  value = Plain(value)
  if value == true then
    return true
  end
  if type(value) ~= "string" or value == "" or not me then
    return false
  end
  return value == me.guid or value == me.name or value == me.full
end

local function ReadOne(index, me)
  local name, icon, count, quality, _, _, _, minBid, minIncrement, buyout, bid, highBidder, bidderName, owner,
    ownerFull, _, itemID, hasAllInfo = ns.AH.GetReplicateItemInfo(index)
  itemID = tonumber(Plain(itemID))
  minBid, bid = tonumber(Plain(minBid)) or 0, tonumber(Plain(bid)) or 0
  if not itemID or (minBid <= 0 and bid <= 0) then
    return nil -- no bid possible
  end
  if IsMe(highBidder, me) or IsMe(bidderName, me) or IsMe(owner, me) or IsMe(ownerFull, me) then
    return nil -- you already lead it, or it is yours
  end
  -- The item is not loaded yet (no name or link): ask for it, the next copy has it.
  if Plain(hasAllInfo) == false and C_Item and C_Item.RequestLoadItemDataByID then
    pcall(C_Item.RequestLoadItemDataByID, itemID)
  end
  local band = BandOf(index)
  if not band then
    return nil
  end
  count = math.max(1, tonumber(Plain(count)) or 1)
  local link = ns.AH.GetReplicateItemLink and Plain(ns.AH.GetReplicateItemLink(index))
  local priceKey = ns.DB.PriceKeyFromLink(itemID, link)
  local increment = math.max(1, tonumber(Plain(minIncrement)) or 0)
  local nextBid = bid > 0 and (bid + increment) or minBid
  buyout = tonumber(Plain(buyout))
  local worth, profit, kind = Replicate.Value(itemID, priceKey, count, nextBid)
  return {
    itemID = itemID, name = Plain(name), icon = Plain(icon), quality = tonumber(Plain(quality)) or 1,
    link = link, priceKey = priceKey, count = count, bid = bid > 0 and bid or nil, nextBid = nextBid,
    buyout = buyout and buyout > 0 and buyout or nil, band = band, worth = worth, profit = profit, kind = kind,
  }
end

local function Finish(ok)
  state.reading = false
  if ok then
    state.lastRead, state.failedAt = time(), nil
    table.sort(state.auctions, function(a, b)
      if a.band ~= b.band then
        return a.band == "short"
      end
      return (a.profit or -math.huge) > (b.profit or -math.huge)
    end)
  else
    state.failedAt = time()
  end
  ns.Events.Fire("ReplicateDone", ok)
end

-- Reads the copy a few hundred auctions per frame, so a big house does not freeze the game.
local function ReadChunks(token, from, me)
  if token ~= state.token then
    return
  end
  local last = math.min(state.total - 1, from + Replicate.CHUNK - 1)
  for index = from, last do
    local ok, auction = pcall(ReadOne, index, me)
    if ok and auction then
      state.auctions[#state.auctions + 1] = auction
    end
  end
  if last >= state.total - 1 then
    Finish(true)
  elseif C_Timer and C_Timer.After then
    C_Timer.After(0, function()
      ReadChunks(token, last + 1, me)
    end)
  else
    ReadChunks(token, last + 1, me)
  end
end

-- One click: asks for the copy. "ReplicateDone"(ok) fires when it is read, or when the game says no.
function Replicate.Start()
  if state.reading or not Replicate.IsSupported() or not ns.ahOpen then
    return false
  end
  if Replicate.CooldownLeft() > 0 then
    return false
  end
  state.reading = true
  state.token = state.token + 1
  state.answered = false
  local token = state.token
  ns.Throttle.Enqueue(function()
    if token ~= state.token or not ns.ahOpen then
      ns.Throttle.Done() -- closed (or stopped) before its turn: nothing to ask
      return
    end
    state.sentAt = time()
    pcall(ns.AH.ReplicateItems)
    ns.Throttle.Done() -- the answer can take long; the queue does not wait for it
    -- The wait for the answer starts now, when the ask went out (not at the click).
    if C_Timer and C_Timer.After then
      C_Timer.After(Replicate.WAIT, function()
        if state.reading and token == state.token and not state.answered then
          state.token = state.token + 1
          Finish(false)
        end
      end)
    end
  end, "replicate")
  ns.Events.Fire("ReplicateChanged")
  return true
end

ns.Events.OnGame("REPLICATE_ITEM_LIST_UPDATE", function()
  if not state.reading or state.answered then
    return -- someone else asked for it
  end
  state.answered = true
  state.askedAt = state.sentAt or time()
  state.auctions = {}
  state.total = tonumber(Plain(ns.AH.GetNumReplicateItems())) or 0
  local name = UnitName and Plain(UnitName("player"))
  local realm = GetNormalizedRealmName and Plain(GetNormalizedRealmName())
  local me = { name = name, guid = UnitGUID and Plain(UnitGUID("player")),
    full = name and realm and (name .. "-" .. realm) or nil }
  ReadChunks(state.token, 0, me)
end)

ns.Events.OnGame("AUCTION_HOUSE_CLOSED", function()
  if state.reading then
    state.token = state.token + 1
    state.reading = false
  end
end)

---------------------------------------------------------------- bidding on one of them

-- The item key to search one auction of the copy (its bonus and level when it has them).
function Replicate.KeyFor(auction)
  local fields = {}
  for field in ((auction.link or ""):match("item:([%-%d:]+)") or ""):gmatch("([^:]*):?") do
    fields[#fields + 1] = field
    if #fields >= 7 then
      break
    end
  end
  local suffix = tonumber(fields[7] or "") or 0
  local record = suffix ~= 0 and ns.DB.GetVariantRecord(auction.itemID, suffix)
  local level = record and record.lv or 0
  if level == 0 and auction.link and C_Item and C_Item.GetDetailedItemLevelInfo then
    local basics = ns.Compat.GetItemBasics(auction.itemID, true)
    if basics and (basics.classID == 2 or basics.classID == 4) then -- weapons and armor
      level = tonumber(Plain(C_Item.GetDetailedItemLevelInfo(auction.link))) or 0
    end
  end
  return ns.Compat.MakeItemKey(auction.itemID, level, suffix)
end

-- The listing of a search that is this auction: same quantity, same bid and buyout.
function Replicate.Match(auction, listings)
  local best, bestScore = nil, 0
  for _, row in ipairs(listings or {}) do
    if row.auctionID and row.nextBid and not row.mine and (row.quantity or 1) == auction.count then
      local score = 1
      if (row.buyout or 0) == (auction.buyout or 0) then
        score = score + 2
      end
      if (row.bid or 0) == (auction.bid or 0) then
        score = score + 2
      end
      if auction.band == "short" and row.timeLeftSeconds and row.timeLeftSeconds <= 1800 then
        score = score + 1
      end
      if score > bestScore then
        best, bestScore = row, score
      end
    end
  end
  return bestScore >= 3 and best or nil
end

-- Click 1 on "Bid": finds the real auction with a search, then the bid is ready to confirm
-- (click 2, ns.Buy.Confirm). callback(true) when ready, callback(false) when not found.
function Replicate.PrepareBid(auction, callback)
  -- nil: the search takes the answer of either kind (the copy does not say which one it is).
  ns.ItemSearch.Search(Replicate.KeyFor(auction), nil, function(listings)
    local row = Replicate.Match(auction, listings)
    if row and ns.Buy.PrepareBid(auction.itemID, row.auctionID, row.nextBid, row.quantity) then
      auction.nextBid = row.nextBid
      callback(true)
    else
      callback(false)
    end
  end)
end
