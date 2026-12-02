-- Auction Detonator: more at the vendor (UI/VendorPanel.lua shows it).
--   * Buy back everything you sold by mistake, in one click.
--   * Sell what a vendor pays more for than the auction house (after the cut). Never bound items,
--     never items with no auction house price. The panel lists them first (what the NPC pays, the
--     auction house price and how many sell a day, per unit): you uncheck what you want to keep.
--   * Buy here, sell on the auction house: what this vendor sells for less than the auction house
--     pays (after the cut).
local _, ns = ...

local Plus = {}
ns.VendorPlus = Plus

local L = ns.L
local Plain = ns.Compat.Plain

---------------------------------------------------------------- buyback

function Plus.BuybackCount()
  return GetNumBuybackItems and (Plain(GetNumBuybackItems()) or 0) or 0
end

-- MUST run from a click. Returns how many it bought back.
function Plus.BuybackAll()
  local count = Plus.BuybackCount()
  if count == 0 or not BuybackItem then
    return 0
  end
  for index = count, 1, -1 do
    BuybackItem(index)
  end
  ns.Print(string.format(L["VENDOR_BOUGHT_BACK"], count))
  return count
end

---------------------------------------------------------------- vendor pays more

-- The verdict (Engine/Verdict.lua, the same as the tooltip) has the last word: the vendor must be its
-- best. An item it says to keep (the crafting queue uses it), to disenchant or to sell at the auction
-- house (what it really sold for) stays out. A random bonus item: the verdict's auction value mixes
-- every bonus, so there the bonus's own price decides auction house against vendor.
local function VendorWins(itemID, count, variant)
  local verdict = ns.Verdict and ns.Verdict.For and ns.Verdict.For(itemID, count)
  if not verdict then
    return not (ns.Verdict and ns.Verdict.For) -- no verdict engine: the prices below decide
  end
  return verdict.best == "vendor" or (variant and verdict.best == "ah")
end

-- Items in your bags that a vendor pays more for than the auction house does (after the cut):
-- { {bag, slot, itemID, count, value (vendor, whole stack), ah (net, whole stack)} }. Greys are left
-- to the junk seller, bound items and items with no auction house price are never in the list, and
-- neither is an item whose verdict is not the vendor (VendorWins).
function Plus.VendorBetter()
  local list = {}
  if not (C_Container and C_Container.GetContainerNumSlots) then
    return list
  end
  local poor = (Enum and Enum.ItemQuality and Enum.ItemQuality.Poor) or 0
  for _, bag in ipairs(ns.Bags.CarriedIDs()) do
    for slot = 1, Plain(C_Container.GetContainerNumSlots(bag)) or 0 do
      local info = C_Container.GetContainerItemInfo(bag, slot)
      local itemID = info and Plain(info.itemID)
      if itemID and not Plain(info.isBound) and not Plain(info.isLocked) and Plain(info.quality) ~= poor
        and not (ns.Shelves and (ns.Shelves.IsAlways(itemID) or ns.Shelves.IsNever(itemID))) then
        local vendor = ns.Compat.GetVendorPrice(itemID) or 0
        -- A random bonus ("of the Bear") has its own price: the plain item's price mixes every bonus,
        -- and the cheap ones made a dear one look like vendor trash. No price of its own: not listed.
        local key = itemID
        local suffix = ns.Compat.LinkVariant(itemID, Plain(info.hyperlink))
        if suffix ~= 0 then
          key = ns.DB.GetVariantRecord(itemID, suffix) and ns.DB.PriceKey(itemID, suffix) or nil
        elseif ns.DB.HasVariants(itemID) then
          key = nil -- the bonus is not known: the mixed price says nothing
        end
        local latest = key and ns.DB.GetLatest(key)
        local count = Plain(info.stackCount) or 1
        if vendor > 0 and latest and ns.Pricing.Net(latest) < vendor and VendorWins(itemID, count, suffix ~= 0) then
          list[#list + 1] = { bag = bag, slot = slot, itemID = itemID, count = count, value = vendor * count,
            ah = ns.Pricing.Net(latest) * count }
        end
      end
    end
  end
  return list
end

-- What the addon knows of an item on the auction house: { cheapest (the last scan), seenAt, onSale
-- (units then), median and auctions (on sale now: TBC and Classic Era), perDay (units sold a day,
-- last 14 days), lastSold, npc (what a vendor pays) }.
function Plus.ItemFacts(itemID)
  local cheapest, seenAt, onSale = ns.DB.GetLatest(itemID)
  local _, units = ns.DB.GetSold(itemID, Plus.SOLD_DAYS)
  local now = ns.AH and ns.AH.MarketNow and ns.AH.MarketNow(itemID, 0)
  return { cheapest = cheapest, seenAt = seenAt, onSale = onSale, median = now and now.median,
    auctions = now and now.count, perDay = (units or 0) / Plus.SOLD_DAYS,
    lastSold = ns.DB.GetLastSold and ns.DB.GetLastSold(itemID), npc = ns.Compat.GetVendorPrice(itemID) }
end

-- Items you unchecked in the list (you keep them), for this session.
local keep = {}

function Plus.SetKeep(itemID, on)
  keep[itemID] = on and true or nil
  ns.Events.Fire("VendorBetterChanged")
end

function Plus.IsKept(itemID)
  return keep[itemID] == true
end

-- The same items, one row per item (its stacks together), the best first:
-- { itemID, count, value, ah (whole), npc = what the NPC pays for one, ahPrice = the auction house
--   price of one (before the cut), perDay = units sold a day (last 14 days, 0 = none seen), keep, slots }
Plus.SOLD_DAYS = 14
function Plus.VendorBetterItems()
  local rows, byID = {}, {}
  for _, slot in ipairs(Plus.VendorBetter()) do
    local row = byID[slot.itemID]
    if not row then
      local _, units = ns.DB.GetSold(slot.itemID, Plus.SOLD_DAYS)
      local ahPrice, _, onSale = ns.DB.GetLatest(slot.itemID)
      row = { itemID = slot.itemID, count = 0, value = 0, ah = 0, slots = {},
        npc = ns.Compat.GetVendorPrice(slot.itemID) or 0, ahPrice = ahPrice, onSale = onSale,
        perDay = (units or 0) / Plus.SOLD_DAYS, keep = keep[slot.itemID] == true }
      byID[slot.itemID] = row
      rows[#rows + 1] = row
    end
    row.count = row.count + slot.count
    row.value = row.value + slot.value
    row.ah = row.ah + slot.ah
    row.slots[#row.slots + 1] = slot
  end
  table.sort(rows, function(a, b)
    if a.value ~= b.value then
      return a.value > b.value
    end
    return a.itemID < b.itemID
  end)
  return rows
end

-- The stacks the button sells: every item of the list you did not uncheck.
function Plus.ToSell()
  local list = {}
  for _, row in ipairs(Plus.VendorBetterItems()) do
    if not row.keep then
      for _, slot in ipairs(row.slots) do
        list[#list + 1] = slot
      end
    end
  end
  return list
end

-- MUST run from a click. Sells the checked items of the list.
function Plus.SellVendorBetter()
  return ns.Junk.SellList(Plus.ToSell(), "VENDOR_SOLD_BETTER", "VendorBetterSold")
end

---------------------------------------------------------------- buy here, sell on the auction house

-- The auction house price of an item you would post: what sold in the last 14 days (or the cheapest
-- listing when it is lower, since you post under it). With no sale seen yet (a new realm, TBC, Classic
-- Era): the cheapest listing of the last 2 days, or the median on sale now. Returns price, proven.
function Plus.ResaleBasis(itemID)
  local opps = ns.Opportunities
  local latest, seenAt = ns.DB.GetLatest(itemID)
  local fresh = latest ~= nil and seenAt ~= nil and (time() - seenAt) <= opps.RESALE_MAX_AGE
  local soldPrice, soldUnits = ns.DB.GetSold(itemID, Plus.SOLD_DAYS)
  if soldPrice and soldPrice > 0 and (soldUnits or 0) > 0 then
    return (fresh and latest < soldPrice) and latest or soldPrice, true
  end
  local basis = fresh and latest or nil
  local now = ns.AH and ns.AH.MarketNow and ns.AH.MarketNow(itemID, 0)
  if now and now.count >= 3 then
    basis = basis and math.min(basis, now.median) or now.median
  end
  return basis, false
end

-- What this vendor sells that pays on the auction house, the items with sales seen first, then the
-- biggest profit: { index, itemID, bundle (units a purchase), buy, sell, profit (per unit), percent,
-- perDay, proven, limited }. Items sold for tokens (extended cost) are left out.
function Plus.ResaleHere()
  local rows = {}
  if not (GetMerchantNumItems and ns.Vendors and ns.Vendors.MerchantLine) then
    return rows
  end
  local opps = ns.Opportunities
  for index = 1, Plain(GetMerchantNumItems()) or 0 do
    local itemID, price, bundle, limited, extended = ns.Vendors.MerchantLine(index)
    if itemID and price and price > 0 and not extended then
      bundle = math.max(bundle or 1, 1)
      local buy = math.ceil(price / bundle)
      local basis, proven = Plus.ResaleBasis(itemID)
      if basis then
        local sell = ns.Compat.RoundPrice(ns.Compat.MatchesCheapest() and basis or basis - 1)
        local profit = ns.Pricing.Net(sell) - buy
        local percent = profit / math.max(buy, 1)
        if profit >= opps.RESALE_MIN_PROFIT and percent >= opps.RESALE_MIN_SHARE then
          local _, units = ns.DB.GetSold(itemID, Plus.SOLD_DAYS)
          local _, _, onSale = ns.DB.GetLatest(itemID)
          rows[#rows + 1] = { index = index, itemID = itemID, bundle = bundle, buy = buy, sell = sell,
            profit = profit, percent = percent, perDay = (units or 0) / Plus.SOLD_DAYS, proven = proven,
            limited = limited, onSale = onSale }
        end
      end
    end
  end
  table.sort(rows, function(a, b)
    if a.proven ~= b.proven then
      return a.proven
    end
    if a.profit ~= b.profit then
      return a.profit > b.profit
    end
    return a.itemID < b.itemID
  end)
  return rows
end

-- MUST run from a click. One purchase; stack = true: a whole stack of the item (items sold one by
-- one only), never more than you can pay. Returns how many it asked for.
function Plus.BuyResale(row, stack)
  if not (row and BuyMerchantItem) then
    return 0
  end
  -- The row must still be this item: the vendor's list can change under an open panel.
  if row.itemID and GetMerchantItemID and Plain(GetMerchantItemID(row.index)) ~= row.itemID then
    return 0
  end
  local count = 1
  if stack and row.bundle == 1 then
    local max = GetMerchantItemMaxStack and Plain(GetMerchantItemMaxStack(row.index)) or 1
    local money = GetMoney and Plain(GetMoney()) or 0
    count = math.max(1, math.min(max or 1, math.floor(money / math.max(row.buy, 1))))
  end
  if count > 1 then
    BuyMerchantItem(row.index, count)
  else
    BuyMerchantItem(row.index)
  end
  return count
end
