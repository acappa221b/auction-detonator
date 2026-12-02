-- AuctionDetonator: the Opportunities screen (docs/PLANO-GRAFICO-HORARIO.md, phase 5, 02/12/2026).
-- The items worth buying at one hour of the day and selling at another: the ones that sell the most and
-- whose price goes down and up at the same hours week after week.
--
-- Which items: the list the data addon brings (Data/Companion.lua Companion.Flips: the item and the
-- units that leave the auction house a day; only that side knows how many units leave each hour).
-- Their hours, prices and profit are worked out here with the item's own hourly prices and clock
-- (Data/ItemHours.lua, the same as the item's chart), a few items a frame. An item whose pattern is
-- not steady here, or that makes no profit after the cut and the deposit, is left out.
--
-- A click on a row opens the item in Buy, with its chart and hours. Nothing here buys or posts.
-- Not the "NPC To AH" screen (UI/OpportunitiesTab.lua, id "opps"): this one is "hourflip".
local _, ns = ...

local Tab = {}
ns.HourFlipTab = Tab

local L = ns.L
local W = ns.Widgets
local F = ns.Util.FormatMoney

local frame

-- Where each column starts before W.AutoColumns fits them (the Item column starts at 0).
Tab.COLUMNS = { buy = 220, sell = 330, swing = 440, profit = 500, perDay = 590, weeks = 650, last = 700 }

local function NameOf(itemID)
  local basics = ns.Compat.GetItemBasics(itemID)
  return basics and basics.name or ns.Search.NameOf(itemID) or ("item:" .. itemID), basics and basics.icon,
    basics and basics.quality
end

-- The cut of the auction house you are at: the neutral one keeps more.
function Tab.Cut()
  local key = ns.Compat.GetMarketKey() or ""
  return key:find(":Neutral$") and ns.Compat.AH_CUT_NEUTRAL or ns.Compat.AH_CUT
end

-- The rows: each item of the list with its flip, best first (gold a day). Also how many items are
-- still being worked out, and whether there is a list at all.
function Tab.Rows()
  local flips = ns.Companion and ns.Companion.Flips and ns.Companion.Flips()
  if not flips then
    return {}, 0, nil
  end
  local rows, waiting = {}, 0
  local cut = Tab.Cut()
  for _, item in ipairs(flips.items) do
    local entry, pending = ns.ItemHours.Peek(item.itemID)
    if pending then
      waiting = waiting + 1
    elseif entry then
      local deposit = ns.Compat.EstimateDeposit(item.itemID, 1, 1) or 0
      local flip = ns.ItemHours.Flip(entry, cut, deposit)
      if flip and flip.profit > 0 then
        rows[#rows + 1] = { itemID = item.itemID, perDay = item.perDay, flip = flip,
          daily = flip.profit * item.perDay }
      end
    end
  end
  table.sort(rows, function(a, b)
    if a.daily ~= b.daily then
      return a.daily > b.daily
    end
    return a.itemID < b.itemID
  end)
  return rows, waiting, flips
end

-- "04–07h" in blue (buy) or orange (sell), then the usual price of that window.
local function WindowText(start, hours, price, color)
  return W.Hex(color) .. ns.ItemHours.Range(start, hours) .. "|r  " .. F(price)
end

function Tab.Refresh()
  if not frame then
    return
  end
  local rows, waiting, flips = Tab.Rows()
  frame.rows = rows
  frame.List:SetData(rows, true)
  frame.Main:SetTitle(L["HFLIP_PANEL"], #rows > 0 and string.format(L["HFLIP_X"], #rows) or "")
  local empty = #rows == 0 and waiting == 0
  frame.Empty:SetShown(empty)
  if empty then
    if not flips or #flips.items == 0 then
      frame.Empty:Set(L["HFLIP_EMPTY_NONE_TITLE"], L["HFLIP_EMPTY_NONE"])
    else
      frame.Empty:Set(L["HFLIP_EMPTY_STEADY_TITLE"], L["HFLIP_EMPTY_STEADY"])
    end
  end
  if waiting > 0 then
    frame.Status:SetText(string.format(L["HFLIP_WORKING"], waiting))
  elseif flips and flips.t > 0 then
    frame.Status:SetText(string.format(L["HFLIP_STATUS"], ns.Util.FormatAge(time() - flips.t)))
  else
    frame.Status:SetText("")
  end
end

local function ShowTooltip(owner, row)
  local C = W.COLORS
  local f = row.flip
  local IH = ns.ItemHours
  GameTooltip:SetOwner(owner, "ANCHOR_RIGHT")
  GameTooltip:SetItemByID(row.itemID)
  GameTooltip:AddLine(" ")
  local cheaper, dearer = C.cheaper or C.info, C.dearer or C.warning
  GameTooltip:AddLine(string.format(L["HFLIP_TIP_BUY"], IH.Range(f.buyStart, f.hours), F(f.buy)),
    cheaper[1], cheaper[2], cheaper[3], true)
  GameTooltip:AddLine(string.format(L["HFLIP_TIP_SELL"], IH.Range(f.sellStart, f.hours), F(f.sell)),
    dearer[1], dearer[2], dearer[3], true)
  GameTooltip:AddLine(string.format(L["HFLIP_TIP_PROFIT"], F(f.profit)), 1, 1, 1, true)
  GameTooltip:AddLine(string.format(L["HFLIP_TIP_PER_DAY"], math.floor(row.perDay + 0.5)), 0.8, 0.8, 0.8, true)
  GameTooltip:AddLine(string.format(L["HFLIP_TIP_WEEKS"], f.agree, f.total), 0.8, 0.8, 0.8, true)
  GameTooltip:AddLine(L["HFLIP_CLICK"], C.info[1], C.info[2], C.info[3], true)
  GameTooltip:Show()
end

-- The item's page in Buy: its chart, its hours and what is on sale now.
function Tab.OpenItem(itemID)
  if not (ns.Tabs and ns.BuyHub and ns.BuyTab and ns.BuyTab.OpenItem) then
    return
  end
  ns.Tabs.Show("buy")
  ns.BuyHub.ShowView("search")
  ns.BuyTab.OpenItem(ns.Compat.MakeItemKey(itemID), itemID, "search")
end

local function Header(main)
  local C = W.COLORS
  local CO = Tab.COLUMNS
  local headerBg = main:CreateTexture(nil, "BACKGROUND", nil, -5)
  headerBg:SetPoint("TOPLEFT", 6, -(W.PANEL_TOP + 2))
  headerBg:SetPoint("TOPRIGHT", -6, -(W.PANEL_TOP + 2))
  headerBg:SetHeight(22)
  headerBg:SetColorTexture(C.raised[1], C.raised[2], C.raised[3], 1)
  local header = CreateFrame("Frame", nil, main)
  header:SetPoint("TOPLEFT", 10, -(W.PANEL_TOP + 5))
  header:SetPoint("RIGHT", -18, 0)
  header:SetHeight(16)
  for _, col in ipairs({ { L["COL_ITEM"], 0 },
    { L["HFLIP_COL_BUY"], CO.buy, L["HFLIP_COL_BUY_TIP"] },
    { L["HFLIP_COL_SELL"], CO.sell, L["HFLIP_COL_SELL_TIP"] },
    { L["HFLIP_COL_SWING"], CO.swing, L["HFLIP_COL_SWING_TIP"] },
    { L["HFLIP_COL_PROFIT"], CO.profit, L["HFLIP_COL_PROFIT_TIP"] },
    { L["HFLIP_COL_PER_DAY"], CO.perDay, L["HFLIP_COL_PER_DAY_TIP"] },
    { L["HFLIP_COL_WEEKS"], CO.weeks, L["HFLIP_COL_WEEKS_TIP"] } }) do
    local title = W.Caption(header, col[1])
    title:SetPoint("LEFT", col[2], 0)
    if col[3] then
      local hover = CreateFrame("Frame", nil, header)
      hover:SetAllPoints(title)
      hover:EnableMouse(true)
      W.Tooltip(hover, col[1], col[3])
    end
  end
  return header
end

local function BuildTable(main)
  local C = W.COLORS
  local CO = Tab.COLUMNS
  local header = Header(main)
  frame.List = W.ScrollList(main, 24, 15, function(row)
    row.Hover = row:CreateTexture(nil, "BACKGROUND")
    row.Hover:SetAllPoints()
    row.Hover:SetColorTexture(C.rowSelected[1], C.rowSelected[2], C.rowSelected[3], C.rowSelected[4])
    row.Hover:Hide()
    row.Icon = row:CreateTexture(nil, "ARTWORK")
    row.Icon:SetSize(20, 20)
    row.Icon:SetPoint("LEFT", 2, 0)
    row.Name = W.ItemText(row, "GameFontHighlightSmall")
    row.Name:SetPoint("LEFT", row.Icon, "RIGHT", 6, 0)
    row.Name:SetWidth(CO.buy - 32)
    -- Each column has its own width and never wraps: a long text is cut, never drawn over the next.
    local function Cell(x, width)
      local text = W.Text(row, "GameFontHighlightSmall")
      text:SetPoint("LEFT", x, 0)
      text:SetWidth(width)
      text:SetJustifyH("LEFT")
      text:SetWordWrap(false)
      return text
    end
    row.Buy = Cell(CO.buy, CO.sell - CO.buy - 4)
    row.Sell = Cell(CO.sell, CO.swing - CO.sell - 4)
    row.Swing = Cell(CO.swing, CO.profit - CO.swing - 4)
    row.Profit = Cell(CO.profit, CO.perDay - CO.profit - 4)
    row.PerDay = Cell(CO.perDay, CO.weeks - CO.perDay - 4)
    row.Weeks = Cell(CO.weeks, CO.last - CO.weeks - 4)
    row:SetScript("OnClick", function(self)
      if self.data then
        Tab.OpenItem(self.data.itemID)
      end
    end)
    row:SetScript("OnEnter", function(self)
      self.Hover:Show()
      if self.data then
        ShowTooltip(self, self.data)
      end
    end)
    row:SetScript("OnLeave", function(self)
      self.Hover:Hide()
      GameTooltip:Hide()
    end)
  end, function(row, data)
    local name, icon, quality = NameOf(data.itemID)
    local f = data.flip
    row.Icon:SetTexture(icon or 134400)
    row.Name:SetText(name)
    row.Name:SetTextColor(W.QualityColor(quality))
    row.Buy:SetText(WindowText(f.buyStart, f.hours, f.buy, C.cheaper or C.info))
    row.Sell:SetText(WindowText(f.sellStart, f.hours, f.sell, C.dearer or C.warning))
    row.Swing:SetText("+" .. math.floor(f.spread * 100 + 0.5) .. "%")
    row.Profit:SetText(W.Hex(C.profit) .. F(f.profit) .. "|r")
    row.PerDay:SetText(tostring(math.floor(data.perDay + 0.5)))
    row.Weeks:SetText(f.agree .. "/" .. f.total)
  end)
  frame.List:SetPoint("TOPLEFT", main, "TOPLEFT", 8, -(W.PANEL_TOP + 28))
  frame.List:SetPoint("BOTTOMRIGHT", main, "BOTTOMRIGHT", -6, 30)
  frame.List:HookScript("OnSizeChanged", function(self)
    self:FitRows()
  end)
  local keys = { "Name", "Buy", "Sell", "Swing", "Profit", "PerDay", "Weeks" }
  W.AutoColumns(frame.List, header, keys, { offset = 28 })
  W.SortColumns(frame.List, header, keys, {
    id = "hourflip",
    values = {
      Name = function(data)
        return W.SortText((NameOf(data.itemID)))
      end,
      Buy = function(data)
        return data.flip.buy
      end,
      Sell = function(data)
        return data.flip.sell
      end,
      Swing = function(data)
        return data.flip.spread
      end,
      Profit = function(data)
        return data.flip.profit
      end,
      PerDay = function(data)
        return data.perDay
      end,
      Weeks = function(data)
        return data.flip.agree / math.max(1, data.flip.total)
      end,
    },
    desc = { Swing = true, Profit = true, PerDay = true, Weeks = true },
  })

  frame.Empty = W.EmptyState(main, 420)
  frame.Empty:SetPoint("CENTER", main, "CENTER", 0, -10)
  frame.Empty:Hide()

  -- At the bottom: how old the list is, or how many items are still being worked out.
  frame.Status = W.Text(main, "GameFontHighlightSmall")
  frame.Status:SetPoint("BOTTOMLEFT", 12, 10)
  frame.Status:SetPoint("RIGHT", -12, 0)
  W.OneLine(frame.Status, L["HFLIP_PANEL"])
end

function Tab.Create(parent)
  frame = CreateFrame("Frame", nil, parent)
  Tab.frame = frame
  local C = W.COLORS
  local main = CreateFrame("Frame", nil, frame)
  ns.Tabs.AnchorTopLeft(main, 0, 0)
  main:SetPoint("BOTTOMRIGHT", 0, 0)
  W.Skin(main, C.panel, C.border, true)
  W.PanelTitle(main, L["HFLIP_PANEL"], "")
  frame.Main = main
  BuildTable(main)
  frame:SetScript("OnShow", Tab.Refresh)
  return frame
end

-- Patterns worked out (a few a frame), or new prices: the list again, when it is in sight.
local function RefreshIfShown()
  if frame and frame:IsVisible() then
    Tab.Refresh()
  end
end

ns.Events.On("ItemHoursReady", RefreshIfShown)
