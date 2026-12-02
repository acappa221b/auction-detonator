-- AuctionDetonator: on top of Blizzard's Auctions tab, how much gold your auctions bring if all of
-- them sell (after the auction house cut), and how much already sold and comes by mail.
local _, ns = ...

local Total = {}
ns.AuctionsTotal = Total

local L = ns.L
local Plain = ns.Compat.Plain
local F = ns.Util.FormatMoney

local text

-- What a SOLD line brings before the cut. An active line gives the price of one unit; a sold line
-- of WoW: Forever gives what the whole sale brings (Ready to collect said 52g for a 2g sale,
-- 10/11/2026: the units were counted twice). Which one it is: the reading closer to the item's
-- price (the last scan, else what it sells for); with no price known, the whole sale. The old
-- auction house (TBC, Classic Era) always gives one unit (Scan/AHLegacy.lua).
function Total.SoldValue(itemID, buyout, quantity)
  if quantity <= 1 or ns.Compat.IsLegacyAH() then
    return buyout * quantity
  end
  local reference = itemID and (ns.DB.GetLatest(itemID) or ns.DB.GetMarketValue(itemID))
  if reference and reference > 0 then
    local asUnit = math.abs(math.log(buyout / reference))
    local asWhole = math.abs(math.log(buyout / quantity / reference))
    if asUnit < asWhole then
      return buyout * quantity
    end
  end
  return buyout
end

-- { selling = copper after the cut, count, sold = copper waiting in the mail }
function Total.Compute()
  local result = { selling = 0, count = 0, sold = 0 }
  if not (ns.AH and ns.AH.GetNumOwnedAuctions and ns.AH.GetOwnedAuctionInfo) then
    return result
  end
  local soldStatus = Enum and Enum.AuctionStatus and Enum.AuctionStatus.Sold or 1
  for i = 1, Plain(ns.AH.GetNumOwnedAuctions()) or 0 do
    local info = ns.AH.GetOwnedAuctionInfo(i)
    if info then
      local quantity = Plain(info.quantity) or 1
      local buyout = tonumber(Plain(info.buyoutAmount)) or 0
      local whole = buyout * quantity -- buyoutAmount is the price of one unit
      if Plain(info.status) == soldStatus then
        if buyout > 0 then
          local itemID = info.itemKey and Plain(info.itemKey.itemID)
          result.sold = result.sold + ns.Pricing.Net(Total.SoldValue(itemID, buyout, quantity))
        end
      elseif whole > 0 then
        result.selling = result.selling + ns.Pricing.Net(whole)
        result.count = result.count + 1
      end
    end
  end
  return result
end

function Total.Update()
  if not text then
    return
  end
  local r = Total.Compute()
  local line = string.format(L["AUCTIONS_TOTAL"], r.count, F(r.selling))
  if r.sold > 0 then
    line = line .. "   " .. string.format(L["AUCTIONS_SOLD"], F(r.sold))
  end
  text:SetText(line)
end

-- Adds the line to the Auctions frame of the modern auction house window.
function Total.Attach(ah)
  local auctions = ah and ah.AuctionsFrame
  if text or not auctions then
    return
  end
  text = ns.Widgets.Readable(auctions:CreateFontString(nil, "OVERLAY", "GameFontNormal"))
  text:SetPoint("TOPRIGHT", auctions, "TOPRIGHT", -24, -8)
  text:SetJustifyH("RIGHT")
  Total.text = text
  auctions:HookScript("OnShow", Total.Update)
  Total.Update()
end

ns.Events.OnGame("OWNED_AUCTIONS_UPDATED", function()
  Total.Update()
end)
