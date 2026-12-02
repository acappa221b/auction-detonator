-- Auction Detonator: the Goblin Vendor, a window next to the vendor (Trade/VendorPlus.lua):
-- buy back everything, and sell what a vendor pays more for than the auction house. The list shows
-- those items first, each with what the NPC pays, the auction house price and how many sell a day
-- (per unit): you uncheck what you want to keep, and the button sells the rest.
-- Below: what this vendor sells for less than the auction house pays, to buy here and post there.
-- At the bottom: Repair (with the cost) at a vendor that can repair (Trade/Repair.lua).
local _, ns = ...

local Panel = {}
ns.VendorPanel = Panel

local L = ns.L
local W = ns.Widgets
local F = ns.Util.FormatMoney

local frame
local WIDTH = 480
local SELL_ROWS, RESALE_ROWS = 6, 6

local function SetStatus(text, r, g, b)
  frame.Status:SetText(text or "")
  frame.Status:SetTextColor(r or 1, g or 0.82, b or 0)
end

-- Sold a day: one decimal under 10 ("0.4", "2.5"), a whole number above, "-" when none was seen.
local function PerDay(n)
  if not n or n <= 0 then
    return "-"
  end
  return n < 10 and string.format("%.1f", n) or tostring(math.floor(n + 0.5))
end

-- Units on sale at the last scan, "-" when never seen.
local function OnSale(n)
  return n and tostring(n) or "-"
end

-- Hover a row: the item, and what the addon knows of it on the auction house.
local function ShowFacts(row)
  local item = row.data
  if not (item and GameTooltip) then
    return
  end
  GameTooltip:SetOwner(row, "ANCHOR_RIGHT")
  W.SetItemTooltip(GameTooltip, item.itemID)
  local facts = ns.VendorPlus.ItemFacts(item.itemID)
  local function Line(label, value)
    GameTooltip:AddDoubleLine(label, value, 1, 0.82, 0, 1, 1, 1)
  end
  GameTooltip:AddLine(" ")
  GameTooltip:AddLine(L["VENDOR_TIP_TITLE"], 1, 1, 1)
  Line(L["VENDOR_TIP_CHEAPEST"], facts.cheapest
    and (F(facts.cheapest) .. "  |cffaaaaaa" .. ns.Util.FormatAge(time() - (facts.seenAt or 0)) .. "|r") or "-")
  if facts.median then
    Line(L["VENDOR_TIP_MEDIAN"], string.format("%s  |cffaaaaaa(%d)|r", F(facts.median), facts.auctions or 0))
  end
  Line(L["VENDOR_TIP_ONSALE"], OnSale(facts.onSale))
  Line(L["VENDOR_TIP_SOLD"], PerDay(facts.perDay))
  Line(L["VENDOR_TIP_LASTSOLD"], facts.lastSold and F(facts.lastSold) or "-")
  Line(L["VENDOR_TIP_NPC"], facts.npc and F(facts.npc) or "-")
  if item.sell and not item.proven then
    local C = W.COLORS
    GameTooltip:AddLine(" ")
    GameTooltip:AddLine(L["VENDOR_TIP_NOT_PROVEN"], C.warning[1], C.warning[2], C.warning[3], true)
  end
  GameTooltip:Show()
end

local function HideFacts()
  if GameTooltip then
    GameTooltip:Hide()
  end
end

function Panel.Refresh()
  if not (frame and frame:IsShown()) then
    return
  end
  local back = ns.VendorPlus.BuybackCount()
  frame.Buyback:SetText(string.format(L["VENDOR_BUYBACK"], back))
  frame.Buyback:SetEnabled(back > 0)
  local items = ns.VendorPlus.VendorBetterItems()
  local count, gold = 0, 0
  for _, item in ipairs(items) do
    if not item.keep then
      count = count + item.count
      gold = gold + item.value
    end
  end
  frame.Better:SetText(string.format(L["VENDOR_BETTER"], count, F(gold)))
  frame.Better:SetEnabled(count > 0)
  frame.List:SetData(items, true)
  frame.Empty:SetShown(#items == 0)
  local resale = ns.VendorPlus.ResaleHere()
  frame.Resale:SetData(resale, true)
  frame.ResaleEmpty:SetShown(#resale == 0)
  local cost = ns.Repair.Cost()
  frame.Repair:SetShown(cost ~= nil)
  if cost then
    frame.Repair:SetText(string.format(L["VENDOR_REPAIR"], F(cost)))
  end
end

local function Build()
  frame = W.Window("AuctionDetonatorVendorPanel", L["VENDOR_TITLE"])
  ns.Gamepad.Register(frame, { side = true }) -- next to the vendor: the controller comes on R3
  frame:SetSize(WIDTH, 590)
  frame:SetFrameStrata("HIGH")
  frame:EnableMouse(true)
  frame:Hide()

  frame.Buyback = W.Button(frame, "", WIDTH - 24, 24, function()
    ns.VendorPlus.BuybackAll()
    Panel.Refresh()
  end)
  frame.Buyback:SetPoint("TOPLEFT", 12, -30)
  W.Tooltip(frame.Buyback, L["VENDOR_BUYBACK_TITLE"], L["VENDOR_BUYBACK_TIP"])
  frame.Better = W.Button(frame, "", WIDTH - 24, 24, function()
    if ns.VendorPlus.SellVendorBetter() > 0 then
      SetStatus(L["VENDOR_SELLING"], 0.2, 1, 0.2)
    end
  end)
  frame.Better:SetPoint("TOPLEFT", frame.Buyback, "BOTTOMLEFT", 0, -4)
  W.Tooltip(frame.Better, L["VENDOR_BETTER_TITLE"], L["VENDOR_BETTER_TIP"])

  local label = W.Text(frame, "GameFontNormal", L["VENDOR_LIST_TITLE"])
  label:SetPoint("TOPLEFT", frame.Better, "BOTTOMLEFT", 2, -10)
  local hint = W.Text(frame, "GameFontDisableSmall", L["VENDOR_LIST_HINT"])
  hint:SetPoint("TOPLEFT", label, "BOTTOMLEFT", 0, -2)
  hint:SetWidth(WIDTH - 26)
  hint:SetWordWrap(true)

  -- Column names, over the numbers (per unit).
  local header = CreateFrame("Frame", nil, frame)
  header:SetHeight(16)
  header:SetPoint("TOPLEFT", hint, "BOTTOMLEFT", -2, -6)
  header:SetPoint("RIGHT", frame, "RIGHT", -12, 0)
  local function Column(text, right, width)
    local fs = W.Text(header, "GameFontNormalSmall", text, "RIGHT")
    fs:SetPoint("RIGHT", right, 0)
    fs:SetWidth(width)
    return fs
  end
  Column(L["VENDOR_COL_ONSALE"], -20, 46)
  Column(L["VENDOR_COL_SOLD"], -70, 46)
  Column(L["VENDOR_COL_AH"], -120, 56)
  Column(L["VENDOR_COL_NPC"], -180, 56)
  local itemHead = W.Text(header, "GameFontNormalSmall", L["COL_ITEM"])
  itemHead:SetPoint("LEFT", 26, 0)

  frame.List = W.ScrollList(frame, 24, SELL_ROWS, function(row)
    row.Sell = CreateFrame("CheckButton", nil, row, "UICheckButtonTemplate")
    row.Sell:SetSize(20, 20)
    row.Sell:SetPoint("LEFT", 0, 0)
    row.Sell:SetScript("OnClick", function(self)
      local data = row.data
      if data then
        ns.VendorPlus.SetKeep(data.itemID, not self:GetChecked())
      end
    end)
    W.Tooltip(row.Sell, L["VENDOR_SELL_CHECK"], L["VENDOR_SELL_CHECK_TIP"])
    row.Icon = row:CreateTexture(nil, "ARTWORK")
    row.Icon:SetSize(20, 20)
    row.Icon:SetPoint("LEFT", row.Sell, "RIGHT", 2, 0)
    row.Name = W.ItemText(row, "GameFontHighlightSmall")
    row.Name:SetPoint("LEFT", row.Icon, "RIGHT", 4, 0)
    row.Name:SetPoint("RIGHT", row, "RIGHT", -240, 0)
    row.Name:SetWordWrap(false)
    row.Npc = W.Text(row, "GameFontHighlightSmall", nil, "RIGHT")
    row.Npc:SetPoint("RIGHT", -180, 0)
    row.Npc:SetWidth(58)
    row.AH = W.Text(row, "GameFontHighlightSmall", nil, "RIGHT")
    row.AH:SetPoint("RIGHT", -120, 0)
    row.AH:SetWidth(58)
    row.Sold = W.Text(row, "GameFontHighlightSmall", nil, "RIGHT")
    row.Sold:SetPoint("RIGHT", -70, 0)
    row.Sold:SetWidth(46)
    row.OnSale = W.Text(row, "GameFontHighlightSmall", nil, "RIGHT")
    row.OnSale:SetPoint("RIGHT", -20, 0)
    row.OnSale:SetWidth(46)
    row:SetScript("OnEnter", ShowFacts)
    row:SetScript("OnLeave", HideFacts)
  end, function(row, item)
    row.data = item
    local basics = ns.Compat.GetItemBasics(item.itemID)
    row.Sell:SetChecked(not item.keep)
    row.Icon:SetTexture(basics and basics.icon or ns.Compat.ItemIcon(item.itemID) or 134400)
    row.Icon:SetDesaturated(item.keep)
    row.Name:SetText((basics and basics.name or ("item:" .. item.itemID)) .. (item.count > 1 and (" x" .. item.count) or ""))
    row.Name:SetAlpha(item.keep and 0.5 or 1)
    row.Npc:SetText(F(item.npc))
    row.AH:SetText(item.ahPrice and F(item.ahPrice) or "-")
    row.Sold:SetText(PerDay(item.perDay))
    row.OnSale:SetText(OnSale(item.onSale))
  end)
  frame.List:SetPoint("TOPLEFT", header, "BOTTOMLEFT", 0, -2)
  frame.List:SetPoint("RIGHT", frame, "RIGHT", -12, 0)
  frame.List:SetHeight(SELL_ROWS * 24)
  frame.Empty = W.Text(frame, "GameFontDisable", L["VENDOR_NONE"], "CENTER")
  frame.Empty:SetPoint("TOP", frame.List, "TOP", 0, -40)
  frame.Empty:SetWidth(WIDTH - 60)
  frame.Empty:SetWordWrap(true)

  -- Buy here, sell on the auction house.
  local resaleLabel = W.Text(frame, "GameFontNormal", L["VENDOR_RESALE_TITLE"])
  resaleLabel:SetPoint("TOPLEFT", frame.List, "BOTTOMLEFT", 2, -10)
  local resaleHint = W.Text(frame, "GameFontDisableSmall", L["VENDOR_RESALE_HINT"])
  resaleHint:SetPoint("TOPLEFT", resaleLabel, "BOTTOMLEFT", 0, -2)
  resaleHint:SetWidth(WIDTH - 26)
  resaleHint:SetWordWrap(true)
  local resaleHeader = CreateFrame("Frame", nil, frame)
  resaleHeader:SetHeight(16)
  resaleHeader:SetPoint("TOPLEFT", resaleHint, "BOTTOMLEFT", -2, -6)
  resaleHeader:SetPoint("RIGHT", frame, "RIGHT", -12, 0)
  local function ResaleColumn(text, right, width)
    local fs = W.Text(resaleHeader, "GameFontNormalSmall", text, "RIGHT")
    fs:SetPoint("RIGHT", right, 0)
    fs:SetWidth(width)
    return fs
  end
  ResaleColumn(L["VENDOR_COL_ONSALE"], -56, 44)
  ResaleColumn(L["VENDOR_COL_SOLD"], -102, 44)
  ResaleColumn(L["VENDOR_COL_PROFIT"], -148, 50)
  ResaleColumn(L["VENDOR_COL_AH"], -200, 50)
  ResaleColumn(L["VENDOR_COL_NPC"], -252, 50)
  local resaleItem = W.Text(resaleHeader, "GameFontNormalSmall", L["COL_ITEM"])
  resaleItem:SetPoint("LEFT", 2, 0)

  frame.Resale = W.ScrollList(frame, 24, RESALE_ROWS, function(row)
    row.Icon = row:CreateTexture(nil, "ARTWORK")
    row.Icon:SetSize(20, 20)
    row.Icon:SetPoint("LEFT", 2, 0)
    row.Name = W.ItemText(row, "GameFontHighlightSmall")
    row.Name:SetPoint("LEFT", row.Icon, "RIGHT", 4, 0)
    row.Name:SetPoint("RIGHT", row, "RIGHT", -306, 0)
    row.Name:SetWordWrap(false)
    row.Npc = W.Text(row, "GameFontHighlightSmall", nil, "RIGHT")
    row.Npc:SetPoint("RIGHT", -252, 0)
    row.Npc:SetWidth(52)
    row.AH = W.Text(row, "GameFontHighlightSmall", nil, "RIGHT")
    row.AH:SetPoint("RIGHT", -200, 0)
    row.AH:SetWidth(52)
    row.Profit = W.Text(row, "GameFontHighlightSmall", nil, "RIGHT")
    row.Profit:SetPoint("RIGHT", -148, 0)
    row.Profit:SetWidth(52)
    row.Sold = W.Text(row, "GameFontHighlightSmall", nil, "RIGHT")
    row.Sold:SetPoint("RIGHT", -102, 0)
    row.Sold:SetWidth(44)
    row.OnSale = W.Text(row, "GameFontHighlightSmall", nil, "RIGHT")
    row.OnSale:SetPoint("RIGHT", -56, 0)
    row.OnSale:SetWidth(44)
    row:SetScript("OnEnter", ShowFacts)
    row:SetScript("OnLeave", HideFacts)
    row.Buy = W.Button(row, L["VENDOR_RESALE_BUY"], 52, 20, function()
      if row.data then
        ns.VendorPlus.BuyResale(row.data, IsShiftKeyDown and IsShiftKeyDown())
      end
    end)
    row.Buy:SetPoint("RIGHT", 0, 0)
    W.Tooltip(row.Buy, L["VENDOR_RESALE_BUY"], L["VENDOR_RESALE_BUY_TIP"])
  end, function(row, item)
    row.data = item
    local basics = ns.Compat.GetItemBasics(item.itemID)
    row.Icon:SetTexture(basics and basics.icon or ns.Compat.ItemIcon(item.itemID) or 134400)
    row.Name:SetText((basics and basics.name or ("item:" .. item.itemID)) .. (item.bundle > 1 and (" x" .. item.bundle) or ""))
    row.Npc:SetText(F(item.buy))
    -- No sale seen yet: the price is a listing, not proof that it sells. A line on hover says so
    -- (no "~" in front: a clean read, like the game, 09/11/2026).
    row.AH:SetText(item.proven and F(item.sell) or (W.Hex(W.COLORS.muted) .. F(item.sell) .. "|r"))
    row.Profit:SetText(W.Hex(W.COLORS.profit) .. "+|r" .. F(item.profit))
    row.Sold:SetText(PerDay(item.perDay))
    row.OnSale:SetText(OnSale(item.onSale))
  end)
  frame.Resale:SetPoint("TOPLEFT", resaleHeader, "BOTTOMLEFT", 0, -2)
  frame.Resale:SetPoint("RIGHT", frame, "RIGHT", -12, 0)
  frame.Resale:SetHeight(RESALE_ROWS * 24)
  frame.ResaleEmpty = W.Text(frame, "GameFontDisable", L["VENDOR_RESALE_NONE"], "CENTER")
  frame.ResaleEmpty:SetPoint("TOP", frame.Resale, "TOP", 0, -30)
  frame.ResaleEmpty:SetWidth(WIDTH - 60)
  frame.ResaleEmpty:SetWordWrap(true)

  -- Repair everything here (guild money first when that option is on). A click: always allowed.
  frame.Repair = W.Button(frame, "", 170, 22, function()
    ns.Repair.Run(ns.Config.Get("repairGuildFirst"))
    Panel.Refresh()
  end)
  frame.Repair:SetPoint("BOTTOMRIGHT", -12, 8)
  W.Tooltip(frame.Repair, L["VENDOR_REPAIR_TITLE"], L["VENDOR_REPAIR_TIP"])
  frame.Repair:Hide()

  frame.Status = W.Text(frame, "GameFontNormalSmall")
  frame.Status:SetPoint("BOTTOMLEFT", 14, 10)
  frame.Status:SetPoint("RIGHT", frame.Repair, "LEFT", -8, 0)
end

function Panel.Show()
  if not (ns.enabled and ns.Features.IsOn("vendorPanel")) then
    return
  end
  if not frame then
    Build()
  end
  frame:ClearAllPoints()
  if MerchantFrame then
    frame:SetPoint("TOPLEFT", MerchantFrame, "TOPRIGHT", 4, 0)
  else
    frame:SetPoint("CENTER")
  end
  frame:Show()
  SetStatus("")
  Panel.Refresh()
end

function Panel.Close()
  if frame then
    frame:Hide()
  end
end

function Panel.GetFrame()
  return frame
end

ns.Events.OnGame("MERCHANT_SHOW", Panel.Show)
ns.Events.OnGame("MERCHANT_CLOSED", Panel.Close)
local hooked = false
ns.Events.OnGame("MERCHANT_SHOW", function()
  if not hooked and MerchantFrame and MerchantFrame.HookScript then
    hooked = true
    MerchantFrame:HookScript("OnHide", Panel.Close)
  end
end)

local function RefreshSoon()
  if frame and frame:IsShown() and C_Timer and C_Timer.After then
    C_Timer.After(0.3, Panel.Refresh)
  end
end
ns.Events.OnGame("BAG_UPDATE_DELAYED", RefreshSoon)
ns.Events.OnGame("MERCHANT_UPDATE", RefreshSoon)
ns.Events.On("VendorBetterChanged", Panel.Refresh)
ns.Events.On("Repaired", RefreshSoon)
ns.Events.OnGame("UPDATE_INVENTORY_DURABILITY", RefreshSoon)
ns.Events.On("FeatureChanged", function(id, on)
  if id == "vendorPanel" and not on then
    Panel.Close()
  end
end)
