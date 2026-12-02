-- AuctionDetonator: the NPC To AH screen (it was "Opportunities"; the page is "Vendor flipping").
-- Items that NPCs sell for less than the auction house pays (Strong Flux, thread, vials...): buy at
-- the vendor, post on the AH. Only items seen SELLING count; best profit in % first.
-- 31/10/2026 design: a ribbon with the filters as chips (unlimited stock, this city, minimum profit)
-- and Refresh; the table with NPC price, AH price, On sale, Sold/day and the cities, all the same
-- size (a margin that does not sell is no margin: low sales say so in words); on the right, a card
-- for the picked item (city, prices, profit, how fast it sells) and the route buttons.
-- A click on a row picks it and puts the map pins on its vendors. The list grows with every vendor
-- you open. Nothing moves you or buys by itself: the pins and the route only show the way.
-- "Shopping route": the rows you see, grouped by vendor, in a short walk (Trade/VendorRoute.lua).
local _, ns = ...

local Tab = {}
ns.OpportunitiesTab = Tab

local L = ns.L
local W = ns.Widgets
local F = ns.Util.FormatMoney
local DASH = "\226\128\148"

local frame
local MIN_PERCENTS = { 0, 0.1, 0.25, 0.5, 1 }
Tab.ROUTE_ITEMS = 20 -- the route takes the best rows you see
Tab.LOW_PER_DAY = 1 -- under one sale a day: low liquidity, said in words
Tab.OLD_LISTING_SECONDS = 6 * 3600 -- the cheapest listing is shown with its age past this

local function SetStatus(text, color)
  color = color or W.COLORS.warning
  frame.Status:SetText(text or "")
  frame.Status:SetTextColor(color[1], color[2], color[3])
end

-- Where each column starts before W.AutoColumns fits them (the Item column starts at 0).
Tab.COLUMNS = { npc = 196, ah = 260, onSale = 330, perDay = 384, cities = 450 }

-- Units sold per day: "12", or "<1" for something that sells now and then.
function Tab.PerDayText(perDay)
  if not perDay or perDay <= 0 then
    return "0"
  end
  if perDay < 1 then
    return "<1"
  end
  return tostring(math.floor(perDay + 0.5))
end

-- Sold a day for the table: the number, and "low" in amber when it sells less than once a day.
function Tab.PerDayCell(perDay)
  local text = Tab.PerDayText(perDay)
  if (perDay or 0) < Tab.LOW_PER_DAY then
    return text .. " " .. W.Hex(W.COLORS.warning) .. L["OPP_LOW_SHORT"] .. "|r"
  end
  return text
end

-- The map you stand on (your city).
function Tab.CurrentMap()
  return C_Map and C_Map.GetBestMapForUnit and ns.Compat.Plain(C_Map.GetBestMapForUnit("player")) or nil
end

local function NameOf(itemID)
  local basics = ns.Compat.GetItemBasics(itemID)
  return basics and basics.name or ns.Search.NameOf(itemID) or ("item:" .. itemID), basics and basics.icon,
    basics and basics.quality
end

---------------------------------------------------------------- the card of the picked item

local function SetLine(line, label, value)
  line.Label:SetText(label or "")
  line.Value:SetText(value or "")
end

-- The cities where NPCs sell the item, each with its best vendor there (the order of Vendors.ShopsFor:
-- seen by you first, then the cheapest): { { city =, entry = } }. The owner's request, 05/11/2026:
-- an item sold in several cities lets you pick the city, its NPC and the waypoint to it.
function Tab.CityChoices(itemID)
  local choices, seen = {}, {}
  for _, entry in ipairs(ns.Vendors.ShopsFor(itemID)) do
    local city = ns.Vendors.CityOf(entry.shop)
    if not seen[city] then
      seen[city] = true
      choices[#choices + 1] = { city = city, entry = entry }
    end
  end
  return choices
end

-- The city shown for the picked item: the one you picked, else the best vendor's.
local function PickedChoice(data)
  local choices = Tab.CityChoices(data.itemID)
  for _, choice in ipairs(choices) do
    if choice.city == frame.pickedCity then
      return choice, choices
    end
  end
  return choices[1], choices
end
Tab.PickedChoice = function(data)
  return PickedChoice(data)
end

local function ShowCard()
  local card = frame.Card
  local data = frame.selected
  local C = W.COLORS
  card.Body:SetShown(data ~= nil)
  card.Hint:SetShown(data == nil)
  card.MapButton:SetEnabled(data ~= nil)
  if not data then
    return
  end
  local name, icon, quality = NameOf(data.itemID)
  card.Icon:SetTexture(icon or 134400)
  card.Name:SetText(name)
  card.Name:SetTextColor(W.QualityColor(quality))
  -- The city: a chip when one city sells it, a menu of the cities when several do.
  local choice, choices = PickedChoice(data)
  local entry = choice and choice.entry
  local shop = entry and entry.shop or data.shop
  local city = choice and choice.city or (data.shop and ns.Vendors.PlaceName(data.shop)) or DASH
  local several = #choices > 1
  card.City:SetShown(not several)
  card.City:Set(city, "info")
  card.CityPick:SetShown(several)
  card.CityPick:SetText(city)
  card.CityPick.choices = choices
  local limited = entry and entry.limited or (not entry and data.limited)
  local confirmed = entry and entry.confirmed or (not entry and data.confirmed)
  card.Limited:ClearAllPoints()
  card.Limited:SetPoint("LEFT", several and card.CityPick or card.City, "RIGHT", 6, 0)
  card.Limited:SetShown(limited == true)
  card.Limited:Set(L["OPP_CARD_LIMITED"], "warn")
  card.Unconfirmed:SetShown(not confirmed)
  card.Unconfirmed:Set(L["OPP_CARD_UNCONFIRMED"], "neutral")
  SetLine(card.Lines[1], L["OPP_CARD_VENDOR"], shop and shop.name or DASH)
  SetLine(card.Lines[2], L["OPP_COL_VENDOR"], W.Hex(C.coin) .. F(entry and entry.price or data.buy) .. "|r")
  SetLine(card.Lines[3], L["OPP_COL_AH"], F(data.sell))
  local lowest = data.ah and F(data.ah) or DASH
  if data.ah and data.age and data.age > Tab.OLD_LISTING_SECONDS then
    lowest = W.Hex(C.warning) .. lowest .. "|r" -- an old listing (amber): it may be gone
  end
  SetLine(card.Lines[4], L["OPP_CARD_LOWEST"], lowest)
  card.Lines[4].Age:SetText(data.age and ns.Util.FormatAge(data.age) or "")
  SetLine(card.Lines[5], L["OPP_CARD_PROFIT"], W.Hex(C.profit) .. "+" .. ns.Util.FormatMoneyShort(data.profit)
    .. "|r  " .. W.Hex(C.profit) .. string.format("%d%%", math.floor((data.percent or 0) * 100 + 0.5)) .. "|r")
  -- How fast it sells, in words: a big margin on something nobody buys is no profit.
  local perDay = data.perDay or 0
  if perDay < Tab.LOW_PER_DAY then
    card.Liquidity:SetText(string.format(L["OPP_CARD_LOW_LIQUIDITY"], Tab.PerDayText(perDay)))
    card.Liquidity:SetTextColor(C.warning[1], C.warning[2], C.warning[3])
  else
    card.Liquidity:SetText(string.format(L["OPP_CARD_SELLS"], Tab.PerDayText(perDay), data.onSale or 0))
    card.Liquidity:SetTextColor(C.muted[1], C.muted[2], C.muted[3])
  end
end

-- A click on a line only picks it (05/11/2026): the map changes only with "Show on the map".
local function Pick(data)
  if not (frame.selected and frame.selected.itemID == data.itemID) then
    -- Another item: the city you stand in when it sells there, else its best vendor's.
    frame.pickedCity = nil
    local here = Tab.CurrentMap()
    for _, choice in ipairs(Tab.CityChoices(data.itemID)) do
      if here and choice.entry.shop.mapID == here then
        frame.pickedCity = choice.city
        break
      end
    end
  end
  frame.selected = data
  frame.List:Refresh()
  ShowCard()
end
Tab.Pick = Pick

-- The pin and the waypoint on the vendor of the city picked. Only a pin: you walk there yourself.
local function PinVendors(data)
  local choice = PickedChoice(data)
  local shop = choice and choice.entry.shop or data.shop
  if not shop then
    return
  end
  local place = ns.Vendors.PlaceName(shop)
  if ns.MapPins and ns.MapPins.Show({ ns.MapPins.ForShop(shop, string.format("%s - %s (%s)", shop.name or "?",
    place, ns.Util.FormatMoney(choice and choice.entry.price or data.buy))) }) > 0 then
    SetStatus(string.format(L["OPP_PINNED_ONE"], shop.name or "?", place), W.COLORS.profit)
  else
    SetStatus(string.format(L["OPP_GO_TO"], shop.name or "?", place))
  end
end
Tab.PinVendors = PinVendors

function Tab.Refresh()
  if not frame then
    return
  end
  local minPercent = frame.MinPercent:GetValue() or 0
  local rows = {}
  local here = frame.hereOnly and Tab.CurrentMap() or nil
  for _, row in ipairs(ns.Opportunities.VendorResale(nil, here)) do
    if row.percent >= minPercent and (not frame.unlimitedOnly or not row.limited) then
      rows[#rows + 1] = row
    end
  end
  frame.rows = rows
  -- The picked item stays picked when it is still listed; else the first one shows in the card.
  local keep
  for _, row in ipairs(rows) do
    if frame.selected and row.itemID == frame.selected.itemID then
      keep = row
    end
  end
  frame.selected = keep or rows[1]
  frame.List:SetData(rows, true)
  local mine, items, listed = ns.Vendors.Counts()
  frame.learned = string.format(L["OPP_LEARNED"], mine + listed, mine, items)
  frame.Main:SetTitle(L["OPP_PANEL"], #rows > 0 and string.format(L["OPP_X"], #rows) or "")
  frame.Empty:SetShown(#rows == 0)
  if #rows == 0 then
    local noShops = (mine + listed) == 0
    frame.Empty:Set(noShops and L["OPP_EMPTY_NO_SHOPS_TITLE"] or L["OPP_EMPTY_TITLE"],
      noShops and L["OPP_EMPTY_NO_SHOPS"] or L["OPP_EMPTY"])
  end
  ShowCard()
  if not ns.VendorRoute.Current() then
    SetStatus("")
  end
end

local function ShowTooltip(owner, row)
  local C = W.COLORS
  GameTooltip:SetOwner(owner, "ANCHOR_RIGHT")
  GameTooltip:SetItemByID(row.itemID)
  GameTooltip:AddLine(" ")
  GameTooltip:AddLine(L["OPP_SOLD_BY"], C.accent[1], C.accent[2], C.accent[3])
  for i, entry in ipairs(ns.Vendors.ShopsFor(row.itemID)) do
    if i > 6 then
      break
    end
    local where = ns.Vendors.PlaceName(entry.shop)
    local far = entry.distance and string.format(L["OPP_YARDS"], math.floor(entry.distance + 0.5)) or ""
    GameTooltip:AddDoubleLine((entry.confirmed and "" or "|cff888888?|r ") .. (entry.shop.name or "?")
      .. "  |cffaaaaaa" .. where .. "|r",
      F(entry.price) .. (entry.limited and ("  " .. W.Hex(C.warning) .. L["OPP_LIMITED"] .. "|r") or "") .. "  " .. far,
      1, 1, 1, 1, 1, 1)
  end
  if not row.confirmed then
    GameTooltip:AddLine(L["OPP_NOT_CONFIRMED"], 0.6, 0.6, 0.6, true)
  end
  GameTooltip:AddLine(L["OPP_CLICK_PICK"], C.info[1], C.info[2], C.info[3], true)
  GameTooltip:Show()
end
---------------------------------------------------------------- building

-- The picked row: a soft orange fill and a thin orange outline (the Sniper's look).
local function AddPickedLook(row)
  local C = W.COLORS
  local sel = C.rowSelected
  row.Selected = row:CreateTexture(nil, "BACKGROUND")
  row.Selected:SetAllPoints()
  row.Selected:SetColorTexture(sel[1], sel[2], sel[3], sel[4])
  row.Selected:Hide()
  row.SelectedEdges = {}
  for _, edge in ipairs({ { "TOPLEFT", "TOPRIGHT", "h" }, { "BOTTOMLEFT", "BOTTOMRIGHT", "h" },
    { "TOPLEFT", "BOTTOMLEFT", "v" }, { "TOPRIGHT", "BOTTOMRIGHT", "v" } }) do
    local line = row:CreateTexture(nil, "OVERLAY")
    line:SetPoint(edge[1])
    line:SetPoint(edge[2])
    if edge[3] == "v" then
      line:SetWidth(1)
    else
      line:SetHeight(1)
    end
    line:SetColorTexture(C.accent[1], C.accent[2], C.accent[3], 0.85)
    line:Hide()
    row.SelectedEdges[#row.SelectedEdges + 1] = line
  end
end

local function ShowPicked(row, on)
  row.Selected:SetShown(on)
  for _, line in ipairs(row.SelectedEdges) do
    line:SetShown(on)
  end
end

-- A filter chip: on (soft orange) or off; a click switches it.
local function FilterChip(parent, text, tip, field)
  local chip = W.Button(parent, text, 120, 26, function(self)
    frame[field] = not frame[field]
    W.SetSelected(self, frame[field] == true)
    Tab.Refresh()
  end)
  W.SetSelected(chip, false)
  W.Tooltip(chip, text, tip)
  return chip
end

local function BuildRibbon()
  local C = W.COLORS
  local ribbon = CreateFrame("Frame", nil, frame)
  ns.Tabs.AnchorTopLeft(ribbon, 0, 0)
  ribbon:SetPoint("TOPRIGHT", 0, 0)
  ribbon:SetHeight(48)
  W.Skin(ribbon, C.panel, C.border, true)
  frame.Ribbon = ribbon
  -- Only what a vendor always has, and only vendors in this city.
  frame.Unlimited = FilterChip(ribbon, L["OPP_UNLIMITED"], L["OPP_UNLIMITED_TIP"], "unlimitedOnly")
  frame.Unlimited:SetPoint("LEFT", 12, 0)
  frame.HereOnly = FilterChip(ribbon, L["OPP_HERE_ONLY"], L["OPP_HERE_ONLY_TIP"], "hereOnly")
  frame.HereOnly:SetPoint("LEFT", frame.Unlimited, "RIGHT", 8, 0)
  -- Minimum profit in %.
  local minCaption = W.Caption(ribbon, L["OPP_MIN_TITLE"])
  minCaption:SetPoint("LEFT", frame.HereOnly, "RIGHT", 16, 0)
  local options = {}
  for _, value in ipairs(MIN_PERCENTS) do
    options[#options + 1] = { value = value, label = value == 0 and L["OPP_MIN_ANY"]
      or string.format(L["OPP_MIN_X"], math.floor(value * 100 + 0.5)) }
  end
  frame.MinPercent = W.CycleButton(ribbon, 110, options, Tab.Refresh)
  frame.MinPercent:SetHeight(26)
  frame.MinPercent:SetPoint("LEFT", minCaption, "RIGHT", 8, 0)
  W.Tooltip(frame.MinPercent, L["OPP_MIN_TITLE"], L["OPP_MIN_TIP"])
  -- Refresh: the list again from what is known (vendors opened, the last scans). No scan, no walk.
  frame.RefreshButton = W.Button(ribbon, L["AUCTIONS_REFRESH"], 110, 28, Tab.Refresh)
  frame.RefreshButton:SetPoint("RIGHT", -10, 0)
  W.Tooltip(frame.RefreshButton, L["AUCTIONS_REFRESH"], L["OPP_REFRESH_TIP"])
end

local function BuildTable(main)
  local C = W.COLORS
  local CO = Tab.COLUMNS
  -- The note on the right of the title: how many items; how many vendors are known on hover.
  local noteHover = CreateFrame("Frame", nil, main)
  noteHover:SetAllPoints(main.Note)
  noteHover:EnableMouse(true)
  W.Tooltip(noteHover, L["PAGE_OPPS"], function()
    return frame.learned
  end)

  local headerBg = main:CreateTexture(nil, "BACKGROUND", nil, -5)
  headerBg:SetPoint("TOPLEFT", 6, -(W.PANEL_TOP + 2))
  headerBg:SetPoint("TOPRIGHT", -6, -(W.PANEL_TOP + 2))
  headerBg:SetHeight(22)
  headerBg:SetColorTexture(C.raised[1], C.raised[2], C.raised[3], 1)
  local header = CreateFrame("Frame", nil, main)
  header:SetPoint("TOPLEFT", 10, -(W.PANEL_TOP + 5))
  header:SetPoint("RIGHT", -18, 0)
  header:SetHeight(16)
  for _, col in ipairs({ { L["COL_ITEM"], 0 }, { L["OPP_COL_VENDOR"], CO.npc },
    { L["OPP_COL_AH"], CO.ah, L["OPP_COL_AH_TIP"] }, { L["COL_AVAILABLE"], CO.onSale },
    { L["OPP_COL_SOLD_DAY"], CO.perDay, L["OPP_COL_SOLD_DAY_TIP"] } }) do
    local title = W.Caption(header, col[1])
    title:SetPoint("LEFT", col[2], 0)
    if col[3] then
      local hover = CreateFrame("Frame", nil, header)
      hover:SetAllPoints(title)
      hover:EnableMouse(true)
      W.Tooltip(hover, col[1], col[3])
    end
  end

  frame.List = W.ScrollList(main, 24, 15, function(row)
    AddPickedLook(row)
    row.Icon = row:CreateTexture(nil, "ARTWORK")
    row.Icon:SetSize(20, 20)
    row.Icon:SetPoint("LEFT", 2, 0)
    row.Name = W.ItemText(row, "GameFontHighlightSmall")
    row.Name:SetPoint("LEFT", row.Icon, "RIGHT", 6, 0)
    row.Name:SetWidth(CO.npc - 32)
    -- Each column has its own width and never wraps: a long text is cut, never drawn over the next.
    -- All of them the same size: the AH price is no louder than how fast it sells.
    local function Cell(x, width)
      local text = W.Text(row, "GameFontHighlightSmall")
      text:SetPoint("LEFT", x, 0)
      text:SetWidth(width)
      text:SetJustifyH("LEFT")
      text:SetWordWrap(false)
      return text
    end
    row.Buy = Cell(CO.npc, CO.ah - CO.npc - 4)
    row.Sell = Cell(CO.ah, CO.onSale - CO.ah - 4)
    row.OnSale = Cell(CO.onSale, CO.perDay - CO.onSale - 4)
    row.PerDay = Cell(CO.perDay, CO.cities - CO.perDay - 4)
    -- The cities are on the card on the right (05/11/2026): the names get their room here.
    row:SetScript("OnClick", function(self)
      if self.data then
        Pick(self.data)
      end
    end)
    row:SetScript("OnEnter", function(self)
      if self.data then
        ShowTooltip(self, self.data)
      end
    end)
    row:SetScript("OnLeave", function()
      GameTooltip:Hide()
    end)
  end, function(row, data)
    local name, icon, quality = NameOf(data.itemID)
    row.Icon:SetTexture(icon or 134400)
    row.Name:SetText(name)
    row.Name:SetTextColor(W.QualityColor(quality))
    row.Buy:SetText(F(data.buy) .. (data.limited and (" " .. W.Hex(C.warning) .. "*|r") or ""))
    -- What it sells for on the AH: the sold price (or the cheapest listing when lower).
    row.Sell:SetText(F(data.sell))
    row.OnSale:SetText(tostring(data.onSale or 0))
    row.PerDay:SetText(Tab.PerDayCell(data.perDay))
    ShowPicked(row, frame.selected ~= nil and frame.selected.itemID == data.itemID)
  end)
  frame.List:SetPoint("TOPLEFT", main, "TOPLEFT", 8, -(W.PANEL_TOP + 28))
  frame.List:SetPoint("BOTTOMRIGHT", main, "BOTTOMRIGHT", -6, 30)
  frame.List:HookScript("OnSizeChanged", function(self)
    self:FitRows()
  end)
  -- The columns fit their text (W.AutoColumns); the name gets the rest.
  W.AutoColumns(frame.List, header, { "Name", "Buy", "Sell", "OnSale", "PerDay" }, { offset = 28 })
  W.SortColumns(frame.List, header, { "Name", "Buy", "Sell", "OnSale", "PerDay" }, {
    id = "opportunities",
    values = {
      Name = function(data)
        return W.SortText((NameOf(data.itemID)))
      end,
      Buy = function(data)
        return data.buy
      end,
      Sell = function(data)
        return data.sell
      end,
      OnSale = function(data)
        return data.onSale or 0
      end,
      PerDay = function(data)
        return data.perDay
      end,
    },
    desc = { Sell = true, OnSale = true, PerDay = true },
  })

  frame.Empty = W.EmptyState(main, 400)
  frame.Empty:SetPoint("CENTER", main, "CENTER", 0, -10)
  frame.Empty:Hide()

  -- At the bottom: the pins just set, or the stop of the route you are on.
  frame.Status = W.Text(main, "GameFontHighlightSmall")
  frame.Status:SetPoint("BOTTOMLEFT", 12, 10)
  frame.Status:SetPoint("RIGHT", -12, 0)
  W.OneLine(frame.Status, L["PAGE_OPPS"])
end
-- The card on the right: the picked item, where to buy it, its prices and how fast it sells; under
-- it the map pins and the route (start, next stop, end). Nothing here buys or moves you.
local function BuildCard(side)
  local C = W.COLORS
  local card = CreateFrame("Frame", nil, side)
  card:SetAllPoints()
  frame.Card = card
  card.Hint = W.Text(card, "GameFontHighlightSmall", L["OPP_CARD_HINT"])
  card.Hint:SetPoint("TOPLEFT", 14, -(W.PANEL_TOP + 12))
  card.Hint:SetPoint("RIGHT", -14, 0)
  card.Hint:SetJustifyH("LEFT")
  card.Hint:SetWordWrap(true)
  card.Hint:SetTextColor(C.muted[1], C.muted[2], C.muted[3])

  local body = CreateFrame("Frame", nil, card)
  body:SetPoint("TOPLEFT", 0, -(W.PANEL_TOP + 8))
  body:SetPoint("RIGHT")
  body:SetHeight(250)
  card.Body = body
  card.Icon = body:CreateTexture(nil, "ARTWORK")
  card.Icon:SetSize(30, 30)
  card.Icon:SetPoint("TOPLEFT", 12, 0)
  card.Name = W.ItemText(body, "GameFontHighlight")
  card.Name:SetPoint("LEFT", card.Icon, "RIGHT", 8, 0)
  card.Name:SetPoint("RIGHT", body, "RIGHT", -12, 0)
  card.Name:SetJustifyH("LEFT")
  card.Name:SetWordWrap(false)
  card.City = W.Chip(body, "", "info", 20)
  card.City:SetPoint("TOPLEFT", 12, -38)
  -- Several cities: a menu of them, each with its NPC and price; the pick changes the whole card.
  card.CityPick = W.Button(body, "", 150, 20, function(self)
    local items = {}
    for _, choice in ipairs(self.choices or {}) do
      local entry = choice.entry
      items[#items + 1] = { label = string.format("%s - %s (%s)", choice.city, entry.shop.name or "?",
        ns.Util.FormatMoney(entry.price or 0)), onClick = function()
        frame.pickedCity = choice.city
        ShowCard()
      end }
    end
    W.PopupMenu(self, items)
  end)
  card.CityPick:SetPoint("TOPLEFT", 12, -38)
  W.DropdownArrow(card.CityPick)
  W.Tooltip(card.CityPick, L["OPP_CARD_CITY"], function()
    return string.format(L["OPP_CARD_CITIES_TIP"], #(card.CityPick.choices or {}))
  end)
  card.CityPick:Hide()
  card.Limited = W.Chip(body, "", "warn", 20)
  card.Limited:SetPoint("LEFT", card.City, "RIGHT", 6, 0)
  card.Unconfirmed = W.Chip(body, "", "neutral", 20)
  card.Unconfirmed:SetPoint("TOPLEFT", card.City, "BOTTOMLEFT", 0, -4)
  card.Unconfirmed:EnableMouse(true)
  W.Tooltip(card.Unconfirmed, L["OPP_CARD_UNCONFIRMED"], L["OPP_NOT_CONFIRMED"])
  card.Lines = {}
  for i = 1, 5 do
    local y = -90 - (i - 1) * 22 - (i == 5 and 10 or 0) -- the profit leaves room for the age above it
    local line = {}
    line.Label = W.Text(body, "GameFontHighlightSmall", "")
    line.Label:SetPoint("TOPLEFT", 14, y)
    line.Label:SetTextColor(C.muted[1], C.muted[2], C.muted[3])
    line.Value = W.Text(body, "GameFontHighlight", "", "RIGHT")
    line.Value:SetPoint("TOPRIGHT", -14, y + 1)
    line.Value:SetPoint("LEFT", line.Label, "RIGHT", 8, 0)
    line.Value:SetWordWrap(false)
    card.Lines[i] = line
  end
  -- The age of the cheapest listing, small, under its price.
  local lowest = card.Lines[4]
  lowest.Age = W.Text(body, "GameFontHighlightSmall", "", "RIGHT")
  lowest.Age:SetPoint("TOPRIGHT", lowest.Value, "BOTTOMRIGHT", 0, -1)
  lowest.Age:SetTextColor(C.muted[1], C.muted[2], C.muted[3])
  local divider = W.Divider(body)
  divider:SetPoint("TOPLEFT", 12, -208)
  divider:SetPoint("TOPRIGHT", -12, -208)
  card.Liquidity = W.Text(body, "GameFontHighlightSmall", "")
  card.Liquidity:SetPoint("TOPLEFT", 14, -218)
  card.Liquidity:SetPoint("RIGHT", -14, 0)
  card.Liquidity:SetJustifyH("LEFT")
  card.Liquidity:SetWordWrap(true)

  -- The actions, at the bottom: pins for the picked item, then the route of the rows you see.
  frame.RouteStop = W.Button(card, L["ROUTE_END"], 112, 26, function()
    ns.VendorRoute.Stop()
  end)
  frame.RouteStop:SetPoint("BOTTOMRIGHT", -12, 12)
  frame.RouteNext = W.Button(card, L["ROUTE_NEXT"], 112, 26, function()
    ns.VendorRoute.Next()
  end)
  frame.RouteNext:SetPoint("BOTTOMLEFT", 12, 12)
  frame.RouteNext:SetPoint("RIGHT", frame.RouteStop, "LEFT", -6, 0)
  frame.RouteStart = W.Button(card, L["ROUTE_START"], 232, 34, function()
    local top = {}
    for i = 1, math.min(#(frame.rows or {}), Tab.ROUTE_ITEMS) do
      top[i] = frame.rows[i]
    end
    local stops = ns.VendorRoute.Start(top)
    if #stops == 0 then
      SetStatus(L["ROUTE_EMPTY"], W.COLORS.negative)
    end
  end)
  frame.RouteStart.style = "primary" -- the main action of the screen: orange
  frame.RouteStart:SetPoint("BOTTOMLEFT", frame.RouteNext, "TOPLEFT", 0, 8)
  frame.RouteStart:SetPoint("RIGHT", card, "RIGHT", -12, 0)
  W.Tooltip(frame.RouteStart, L["ROUTE_START"], L["ROUTE_START_TIP"])
  frame.RouteNext:Disable()
  frame.RouteStop:Disable()
  card.MapButton = W.Button(card, L["OPP_CARD_MAP"], 232, 26, function()
    if frame.selected then
      PinVendors(frame.selected)
    end
  end)
  card.MapButton:SetPoint("BOTTOMLEFT", frame.RouteStart, "TOPLEFT", 0, 8)
  card.MapButton:SetPoint("RIGHT", card, "RIGHT", -12, 0)
  W.Tooltip(card.MapButton, L["OPP_CARD_MAP"], L["OPP_MAP_TIP"])
  frame.MapButton = card.MapButton
end

function Tab.Create(parent)
  frame = CreateFrame("Frame", nil, parent)
  Tab.frame = frame
  local C = W.COLORS

  BuildRibbon()
  local side = CreateFrame("Frame", nil, frame)
  side:SetPoint("TOPRIGHT", frame.Ribbon, "BOTTOMRIGHT", 0, -8)
  side:SetPoint("BOTTOMRIGHT", 0, 0)
  side:SetWidth(256)
  W.Skin(side, C.panel, C.border, true)
  W.PanelTitle(side, L["OPP_CARD_TITLE"], "")
  local main = CreateFrame("Frame", nil, frame)
  main:SetPoint("TOPLEFT", frame.Ribbon, "BOTTOMLEFT", 0, -8)
  main:SetPoint("BOTTOMRIGHT", side, "BOTTOMLEFT", -8, 0)
  W.Skin(main, C.panel, C.border, true)
  W.PanelTitle(main, L["OPP_PANEL"], "")
  frame.Main, frame.Side = main, side
  BuildTable(main)
  BuildCard(side)

  frame:SetScript("OnShow", Tab.Refresh)
  return frame
end

local function RefreshIfShown()
  if frame and frame:IsVisible() then
    Tab.Refresh()
  end
end

ns.Events.On("VendorsChanged", RefreshIfShown)

-- The route line: "Stop 1 of 3: Saru Steelfury (Orgrimmar) - 3 items, 60s".
ns.Events.On("VendorRouteChanged", function()
  if not frame then
    return
  end
  local stop, index, total = ns.VendorRoute.Current()
  frame.RouteNext:SetEnabled(stop ~= nil)
  frame.RouteStop:SetEnabled(stop ~= nil)
  if stop then
    SetStatus(string.format(L["ROUTE_STOP"], index, total, stop.shop.name or "?", ns.Vendors.PlaceName(stop.shop),
      #stop.items, F(stop.cost)), W.COLORS.profit)
  else
    SetStatus("")
  end
end)
ns.Events.On("ScanFinished", RefreshIfShown)