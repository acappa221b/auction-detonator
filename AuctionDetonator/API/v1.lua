-- AuctionDetonator public API v1. Other addons may call these. Everything else may change.
--
--   AuctionDetonator.API.v1.GetPrice(itemID)        -> copper, secondsOld   (nil when unknown)
--   AuctionDetonator.API.v1.GetMedian7d(itemID)     -> copper | nil
--   AuctionDetonator.API.v1.GetVendorPrice(itemID)  -> copper | nil
--   AuctionDetonator.API.v1.GetListNames()          -> { name, ... }
--   AuctionDetonator.API.v1.AddToList(name, itemID, quantity) -> bool
--   AuctionDetonator.API.v1.Search(text)            -> bool  (the auction house must be open)
local _, ns = ...

local v1 = {}
ns.API = { v1 = v1 }

local function ItemID(item)
  if type(item) == "number" then
    return item
  end
  if type(item) == "string" then
    return tonumber(item:match("item:(%d+)")) or tonumber(item)
  end
  return nil
end

function v1.GetPrice(item)
  local price, seenAt = ns.DB.GetLatest(ItemID(item))
  if not price then
    return nil
  end
  return price, time() - seenAt
end

function v1.GetMedian7d(item)
  return ns.DB.GetMedian7d(ItemID(item))
end

function v1.GetVendorPrice(item)
  return ns.Compat.GetVendorPrice(ItemID(item))
end

function v1.GetListNames()
  return ns.Lists.Names()
end

function v1.AddToList(name, item, quantity)
  return ns.Lists.Add(name, ItemID(item), quantity or 1)
end

function v1.Search(text)
  if not (ns.ahOpen and ns.BuyTab and type(text) == "string") then
    return false
  end
  ns.BuyTab.ShowAndSearch(text)
  return true
end
