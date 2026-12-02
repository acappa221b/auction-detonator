-- AuctionDetonator: your own active auctions.
local _, ns = ...

local Owned = {}
ns.Owned = Owned

local Plain = ns.Compat.Plain

local pendingCallback = nil
local pendingJob = nil -- its job in the queue: only its own answer ends it there

local function IsCommodityKey(itemKey)
  if not ns.AH.GetItemKeyInfo then
    return nil
  end
  local info = ns.AH.GetItemKeyInfo(itemKey)
  if not info then
    return nil
  end
  return Plain(info.isCommodity) == true
end

-- Reads the owned auction list the client already has.
function Owned.Read()
  local list = {}
  local count = Plain(ns.AH.GetNumOwnedAuctions()) or 0
  local soldStatus = Enum and Enum.AuctionStatus and Enum.AuctionStatus.Sold or 1
  for i = 1, count do
    local info = ns.AH.GetOwnedAuctionInfo(i)
    local status = info and Plain(info.status)
    if info and status ~= soldStatus then
      local itemKey = info.itemKey
      local quantity = Plain(info.quantity) or 1
      local buyout = tonumber(Plain(info.buyoutAmount)) or 0
      local commodity = IsCommodityKey(itemKey)
      -- buyoutAmount is the price of ONE unit, for commodities and items alike (Blizzard's own
      -- windows show it as the price per item).
      local unitPrice = buyout
      list[#list + 1] = {
        auctionID = Plain(info.auctionID),
        itemKey = itemKey,
        itemID = itemKey and itemKey.itemID,
        link = Plain(info.itemLink),
        quantity = quantity,
        unitPrice = unitPrice,
        isCommodity = commodity,
        timeLeftSeconds = Plain(info.timeLeftSeconds),
        hasBid = (tonumber(Plain(info.bidAmount)) or 0) > 0,
      }
    end
  end
  return list
end

function Owned.Query(callback)
  if not (ns.AH and ns.AH.QueryOwnedAuctions) then
    callback({})
    return
  end
  -- The queue gave up on the answer: this query is over (a later update of your auctions, from a
  -- post or a cancel, must not end another request's turn in the queue).
  ns.Throttle.Enqueue(function(job)
    pendingCallback, pendingJob = callback, job
    local order = Enum and Enum.AuctionHouseSortOrder and Enum.AuctionHouseSortOrder.Name or 1
    ns.AH.QueryOwnedAuctions({ { sortOrder = order, reverseSort = false } })
  end, "owned", { onGiveUp = function(job)
    if pendingJob == job then
      pendingCallback, pendingJob = nil, nil
    end
  end })
end

ns.Events.OnGame("OWNED_AUCTIONS_UPDATED", function()
  if not pendingCallback then
    return
  end
  local callback, job = pendingCallback, pendingJob
  pendingCallback, pendingJob = nil, nil
  ns.Throttle.Done(job)
  local ok, err = pcall(callback, Owned.Read())
  if not ok then
    ns.Debug("Owned callback error", err)
  end
end)

ns.Events.OnGame("AUCTION_HOUSE_CLOSED", function()
  pendingCallback, pendingJob = nil, nil
end)

---------------------------------------------------------------- your bids

local bidsCallback = nil
local bidsJob = nil

-- { auctionID, itemID, bid (yours), nextBid, buyout, winning, timeLeftSeconds }
function Owned.ReadBids()
  local list = {}
  if not (ns.AH and ns.AH.GetNumBids) then
    return list
  end
  local me = Plain(UnitGUID("player"))
  for i = 1, Plain(ns.AH.GetNumBids()) or 0 do
    local info = ns.AH.GetBidInfo(i)
    if info then
      local itemKey = info.itemKey
      local bidder = Plain(info.bidder)
      list[#list + 1] = {
        auctionID = Plain(info.auctionID),
        itemKey = itemKey,
        itemID = itemKey and itemKey.itemID,
        bid = tonumber(Plain(info.bidAmount)) or 0,
        nextBid = tonumber(Plain(info.minBid)),
        buyout = tonumber(Plain(info.buyoutAmount)),
        winning = bidder ~= nil and bidder == me,
        timeLeftSeconds = Plain(info.timeLeftSeconds),
      }
    end
  end
  return list
end

function Owned.QueryBids(callback)
  if not (ns.AH and ns.AH.QueryBids) then
    callback({})
    return
  end
  ns.Throttle.Enqueue(function(job)
    bidsCallback, bidsJob = callback, job
    ns.AH.QueryBids({}, {})
  end, "bids", { onGiveUp = function(job)
    if bidsJob == job then
      bidsCallback, bidsJob = nil, nil
    end
  end })
end

ns.Events.OnGame("BIDS_UPDATED", function()
  if not bidsCallback then
    return
  end
  local callback, job = bidsCallback, bidsJob
  bidsCallback, bidsJob = nil, nil
  ns.Throttle.Done(job)
  local ok, err = pcall(callback, Owned.ReadBids())
  if not ok then
    ns.Debug("Bids callback error", err)
  end
end)
