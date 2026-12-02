-- Auction Detonator: sells every grey (junk) item the moment a vendor opens, and says how much it made.
-- Like the game's own "sell all junk", but on every vendor and with no click. One option turns it off.
local _, ns = ...

local Junk = {}
ns.Junk = Junk

local L = ns.L
local Plain = ns.Compat.Plain

Junk.PER_STEP = 10   -- items sold at once (the vendor answers between steps)
Junk.STEP_DELAY = 0.2
local POOR = (Enum and Enum.ItemQuality and Enum.ItemQuality.Poor) or 0

-- Grey items in your bags that a vendor buys: { {bag, slot, value} }
function Junk.Find()
  local list = {}
  if not (C_Container and C_Container.GetContainerNumSlots and C_Container.GetContainerItemInfo) then
    return list
  end
  for _, bag in ipairs(ns.Bags.CarriedIDs()) do
    for slot = 1, Plain(C_Container.GetContainerNumSlots(bag)) or 0 do
      local info = C_Container.GetContainerItemInfo(bag, slot)
      local itemID = info and Plain(info.itemID)
      -- The "Never sell" shelf: you keep it, grey or not.
      if itemID and Plain(info.quality) == POOR and not Plain(info.hasNoValue) and not Plain(info.isLocked)
        and not (ns.Shelves and ns.Shelves.IsNever(itemID)) then
        local price = ns.Compat.GetVendorPrice(itemID) or 0
        if price > 0 then
          list[#list + 1] = { bag = bag, slot = slot, itemID = itemID, value = price * (Plain(info.stackCount) or 1) }
        end
      end
    end
  end
  return list
end

local selling = false

-- Sells a list of bag slots ({bag, slot, itemID, value}) in small steps while the vendor window is
-- open. message: the chat line at the end (count, gold). Returns how many it will sell.
function Junk.SellList(list, message, event)
  if selling or not (C_Container and C_Container.UseContainerItem) then
    return 0
  end
  if #list == 0 then
    return 0
  end
  selling = true
  local total, index = 0, 1
  local function Step()
    if not (MerchantFrame and MerchantFrame:IsShown()) and not Junk.testing then
      selling = false
      return
    end
    for _ = 1, Junk.PER_STEP do
      local item = list[index]
      if not item then
        break
      end
      local info = C_Container.GetContainerItemInfo(item.bag, item.slot)
      if info and Plain(info.itemID) == item.itemID then
        C_Container.UseContainerItem(item.bag, item.slot)
        total = total + item.value
      end
      index = index + 1
    end
    if list[index] and C_Timer and C_Timer.After then
      C_Timer.After(Junk.STEP_DELAY, Step)
    else
      selling = false
      if total > 0 then
        ns.Print(L[message or "JUNK_SOLD"], #list, ns.Util.FormatMoney(total))
        ns.Events.Fire(event or "JunkSold", total)
      end
    end
  end
  Step()
  return #list
end

-- Sells the junk (grey items).
function Junk.SellAll()
  return Junk.SellList(Junk.Find())
end

ns.Events.OnGame("MERCHANT_SHOW", function()
  -- Mastercraft compatibility mode: Mastercraft sells the junk itself; twice would sell items put in
  -- the emptied slots.
  if ns.enabled and ns.Config.Get("autoSellJunk") and not ns.Mastercraft.SellsJunk() then
    Junk.SellAll()
  end
end)
