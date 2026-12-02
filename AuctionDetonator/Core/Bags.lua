-- AuctionDetonator: reads your bags and groups what can be sold.
-- Commodities (stackable trade goods etc.) group by itemID. Gear groups by exact item link.
local _, ns = ...

local Bags = {}
ns.Bags = Bags

local Plain = ns.Compat.Plain

-- The bags you carry, as the game names them (Enum.BagIndex): the backpack, the bags and the
-- reagent bag where the game has one. Without the enum: 0 to the last equipped bag slot.
local function BagIDs()
  local index = Enum and Enum.BagIndex
  if index and index.Backpack then
    local ids = { index.Backpack }
    for i = 1, 4 do
      if index["Bag_" .. i] then
        ids[#ids + 1] = index["Bag_" .. i]
      end
    end
    if index.ReagentBag then
      ids[#ids + 1] = index.ReagentBag
    end
    return ids
  end
  local last = NUM_TOTAL_EQUIPPED_BAG_SLOTS or NUM_BAG_SLOTS or 4
  local ids = {}
  for bag = 0, last do
    ids[#ids + 1] = bag
  end
  return ids
end

-- What you carry: backpack, bags (and the reagent bag where the game has one).
function Bags.CarriedIDs()
  return BagIDs()
end

local function EnumList(prefix)
  local index = Enum and Enum.BagIndex
  local out = {}
  for i = 1, 30 do
    local id = index and index[prefix .. i]
    if not id then
      break
    end
    out[#out + 1] = id
  end
  return out
end

-- The bank containers: (character bank, account bank).
--   Bank tabs when the game has them (Enum.BagIndex.CharacterBankTab_N, AccountBankTab_N);
--   else the bank window (-1) plus the bank bags (Enum.BagIndex.BankBag_N).
function Bags.BankIDs()
  local mine = EnumList("CharacterBankTab_")
  if #mine == 0 then
    local index = Enum and Enum.BagIndex
    mine = { index and index.Bank or BANK_CONTAINER or -1 }
    local bags = EnumList("BankBag_")
    if #bags == 0 then
      local first = (NUM_BAG_SLOTS or 4) + 1
      for id = first, first + (NUM_BANKBAGSLOTS or 6) - 1 do
        bags[#bags + 1] = id
      end
    end
    for _, id in ipairs(bags) do
      mine[#mine + 1] = id
    end
  end
  return mine, EnumList("AccountBankTab_")
end

function Bags.Location(bag, slot)
  if ItemLocation and ItemLocation.CreateFromBagAndSlot then
    return ItemLocation:CreateFromBagAndSlot(bag, slot)
  end
  return { bagID = bag, slotIndex = slot }
end

local function IsCommodity(location)
  if not (ns.AH and ns.AH.GetItemCommodityStatus and Enum and Enum.ItemCommodityStatus) then
    return nil
  end
  local ok, status = pcall(ns.AH.GetItemCommodityStatus, location)
  if not ok then
    return nil
  end
  return Plain(status) == Enum.ItemCommodityStatus.Commodity
end

local function CanSell(location)
  if not (ns.ahOpen and ns.AH and ns.AH.IsSellItemValid) then
    return true
  end
  local ok, valid = pcall(ns.AH.IsSellItemValid, location, false)
  return not ok or Plain(valid) ~= false
end

-- Returns an array of entries:
-- { key, itemID, link, name, icon, quality, count, isCommodity, locations = { {bag, slot, count} } }
function Bags.Scan()
  if not (C_Container and C_Container.GetContainerNumSlots and C_Container.GetContainerItemInfo) then
    return {}
  end
  local byKey, list = {}, {}
  for _, bag in ipairs(BagIDs()) do
    local slots = Plain(C_Container.GetContainerNumSlots(bag)) or 0
    for slot = 1, slots do
      local info = C_Container.GetContainerItemInfo(bag, slot)
      local itemID = info and Plain(info.itemID)
      -- "No sell price" (hasNoValue) is only about vendors: shards, some reagents and recipes have
      -- none and still sell on the auction house. The game's own check (CanSell) decides.
      if itemID and not Plain(info.isBound) then
        local location = Bags.Location(bag, slot)
        if CanSell(location) then
          local commodity = IsCommodity(location)
          local link = Plain(info.hyperlink)
          local key = commodity ~= false and ("i" .. itemID) or (link or ("i" .. itemID))
          local entry = byKey[key]
          if not entry then
            local basics = ns.Compat.GetItemBasics(itemID)
            entry = {
              key = key,
              itemID = itemID,
              link = link,
              -- Gear: the name of the link, with its random bonus ("Banded Leggings of the Champion").
              name = (commodity == false and link and link:match("%[(.-)%]")) or (basics and basics.name)
                or (link and link:match("%[(.-)%]")) or ("item:" .. itemID),
              icon = Plain(info.iconFileID) or (basics and basics.icon),
              quality = Plain(info.quality) or (basics and basics.quality) or 1,
              count = 0,
              isCommodity = commodity ~= false,
              locations = {},
            }
            byKey[key] = entry
            list[#list + 1] = entry
          end
          local count = Plain(info.stackCount) or 1
          entry.count = entry.count + count
          entry.locations[#entry.locations + 1] = { bag = bag, slot = slot, count = count }
        end
      end
    end
  end
  return list
end

-- The key of an entry's prices (DB.PriceKey): an item with a random bonus ("of the Champion") has
-- its own prices, read from the game's item key of the item in the bag.
function Bags.PriceKey(entry)
  if entry.priceKey == nil then
    local suffix = 0
    local loc = entry.locations and entry.locations[1]
    if not entry.isCommodity and loc and ns.AH and ns.AH.GetItemKeyFromItem then
      local ok, key = pcall(ns.AH.GetItemKeyFromItem, Bags.Location(loc.bag, loc.slot))
      suffix = ok and key and ns.Compat.KeyVariant(key, entry.itemID) or 0
    end
    entry.priceKey = ns.DB.PriceKey(entry.itemID, suffix)
  end
  return entry.priceKey
end

-- Value used to sort the bag: what the whole pile is worth on the AH (or at the vendor).
function Bags.Value(entry)
  local price = ns.DB.GetLatest(Bags.PriceKey(entry)) or ns.DB.GetLatest(entry.itemID)
    or ns.Compat.GetVendorPrice(entry.itemID) or 0
  return price * entry.count
end

-- Sort order: items coming back from a cancel, then "always sell", then most valuable.
function Bags.SortedForSelling(showNever)
  local entries = Bags.Scan()
  local out = {}
  for _, entry in ipairs(entries) do
    if showNever or not ns.Shelves.IsNever(entry.itemID) then
      entry.value = Bags.Value(entry)
      entry.rank = (ns.Recycle and ns.Recycle.IsReturning(entry.itemID) and 0)
        or (ns.Shelves.IsAlways(entry.itemID) and 1) or 2
      out[#out + 1] = entry
    end
  end
  table.sort(out, function(a, b)
    if a.rank ~= b.rank then
      return a.rank < b.rank
    end
    if a.value ~= b.value then
      return a.value > b.value
    end
    return a.name < b.name
  end)
  return out
end
