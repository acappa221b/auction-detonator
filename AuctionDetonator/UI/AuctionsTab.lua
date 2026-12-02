-- Auction Detonator: the Auctions screen of the Auction Detonator window (the Blizzard window has its own
-- Auctions tab; ours hides it). Every auction you have on sale: the item, how many, your price, the
-- cheapest listing of someone else (to see at once if you were undercut), how many units are ahead
-- of yours (other sellers ask less for them), the total, the time left and how it stands against
-- the others, as a word in a chip.
-- On top (31/10/2026 design): number cards (active auctions, what all of it brings, sold and waiting in
-- the mail, undercut) and the two actions:
--   * "Check my auctions" compares each one with the cheapest listing of someone else (one search per
--     item, the same as Recycle). "Refresh" only reads your auctions again (no search).
--   * A click picks a row; "Cancel this auction" cancels it. Enter cancels the next undercut one.
--   * Cancelling (or posting) needs a click or a key: the game asks for it. The cancel buttons sit in
--     the bar at the bottom, dark (never the orange of a main action).
local _, ns = ...

local Tab = {}
ns.AuctionsTab = Tab

local L = ns.L
local W = ns.Widgets
local F = ns.Util.FormatMoney
local DASH = "\226\128\148"

local frame
local picked -- the auctionID of the row you clicked

-- A price from the last scan is shown (in amber) while it is at most this old; older is no price.
Tab.OLD_SCAN_SECONDS = 6 * 3600
local STATUS_WIDTH = 116 -- room on the right of each row for the status chip

-- The cheapest listing of someone else: after "Check my auctions", the price of now; else the
-- last scan's, in amber (it can be old). Red when it is under your price (you were
-- undercut), green when yours is the cheapest. Returns the text, or a dash when unknown, and
-- where the price comes from: "now", "checked" (nobody cheaper) or "scan" (and its age).
-- The lowest price and where it comes from: "now" (the last check), "checked" (nobody sells
-- cheaper than you) or "scan" (a recent scan, with its age); nil when nothing says.
function Tab.Lowest(auction)
  local mine = auction.unitPrice or 0
  if auction.lowestOther then
    return auction.lowestOther, "now"
  end
  if auction.status == "ok" and mine > 0 then
    return mine, "checked"
  end
  local seen, seenAt, imported
  if auction.itemID then
    local _
    seen, seenAt, _, imported = ns.DB.GetLatest(ns.DB.PriceKeyFromLink(auction.itemID, auction.link))
  end
  -- The auction house's own list (the Companion) gives the market price, not the cheapest listing:
  -- it never stands in this column. "Check my auctions" says the lowest.
  if imported and ns.Companion and ns.Companion.HasHouse and ns.Companion.HasHouse() then
    return nil
  end
  if seen and seenAt and time() - seenAt <= Tab.OLD_SCAN_SECONDS then
    return seen, "scan", time() - seenAt
  end
  return nil
end

function Tab.LowestText(auction)
  local C = W.COLORS
  local mine = auction.unitPrice or 0
  local price, kind, age = Tab.Lowest(auction)
  if kind == "now" then
    local color = (mine > 0 and price < mine) and W.Hex(C.negative) or W.Hex(C.profit)
    return color .. ns.Util.FormatMoneyShort(price) .. "|r", "now"
  elseif kind == "checked" then
    return W.Hex(C.profit) .. ns.Util.FormatMoneyShort(price) .. "|r", "checked"
  elseif kind == "scan" then
    return W.Hex(C.warning) .. ns.Util.FormatMoneyShort(price) .. "|r", "scan", age
  end
  return W.Hex(C.muted) .. DASH .. "|r"
end

-- How many units sell before yours (other sellers ask less): red, or a green 0 when nobody is
-- under your price. A dash until "Check my auctions" compared it (and for an auction with no buyout).
function Tab.AheadText(auction)
  local C = W.COLORS
  local ahead = auction.ahead
  if type(ahead) ~= "number" or auction.status == "checking" then
    return W.Hex(C.muted) .. DASH .. "|r"
  end
  return W.Hex(ahead > 0 and C.negative or C.profit) .. tostring(ahead) .. "|r"
end

-- "45 min", "8 h", or "-" when the game does not say.
function Tab.TimeLeftText(seconds)
  seconds = tonumber(seconds)
  if not seconds or seconds <= 0 then
    return "-"
  end
  if seconds < 3600 then
    return string.format(L["AUCTIONS_MINUTES"], math.max(1, math.floor(seconds / 60)))
  end
  return string.format(L["AUCTIONS_HOURS"], math.floor(seconds / 3600 + 0.5))
end

-- How an auction stands, as a word and a chip kind: never the color alone.
function Tab.StatusOf(auction)
  local status = auction.status or "unchecked"
  if status == "undercut" then
    return L["AUCTIONS_ST_UNDERCUT"], "bad"
  elseif status == "raise" then
    return L["AUCTIONS_ST_RAISE"], "info"
  elseif status == "cancelling" then
    return L["STATUS_CANCELLING"], "warn"
  elseif status == "checking" then
    return L["AUCTIONS_ST_CHECKING"], "neutral"
  elseif status == "unknown" then
    return L["AUCTIONS_ST_UNKNOWN"], "neutral"
  elseif status == "ok" then
    if (auction.unitPrice or 0) <= 0 then
      return L["AUCTIONS_BID_ONLY"], "neutral"
    elseif auction.lowestOther and auction.lowestOther == auction.unitPrice then
      return L["AUCTIONS_ST_TIED"], "info" -- someone sells at your very price
    end
    return L["AUCTIONS_ST_BEST"], "ok"
  end
  return L["AUCTIONS_ST_UNCHECKED"], "neutral"
end

local function Picked()
  if not picked then
    return nil
  end
  for _, auction in ipairs(ns.Recycle.GetAuctions()) do
    if auction.auctionID == picked then
      return auction
    end
  end
  return nil
end
Tab.Picked = Picked

-- The number cards. Only what the game told us: a dash while the list is still being read.
local function UpdateCards(auctions, sum)
  local C = W.COLORS
  local cards = frame.Cards
  if #auctions == 0 and ns.Recycle.IsLoading() then
    for _, card in pairs(cards) do
      card:SetValue(DASH, C.muted)
    end
    return
  end
  cards.active:SetValue(tostring(#auctions))
  cards.gross:SetValue(F(sum.selling), C.coin)
  cards.collect:SetValue(F(sum.sold), sum.sold > 0 and C.profit or C.text)
  local done, total, running = ns.Recycle.GetProgress()
  if running then
    cards.undercut:SetValue(string.format(L["AUCTIONS_KPI_CHECKING"], done, total), C.muted)
  elseif not ns.Recycle.HasChecked() then
    -- Not compared yet: no count (0 would say "nobody undercut you").
    cards.undercut:SetValue(L["AUCTIONS_ST_UNCHECKED"], C.muted)
  else
    local undercut = ns.Recycle.CountUndercut()
    cards.undercut:SetValue(tostring(undercut), undercut > 0 and C.negative or C.profit)
  end
end

local function UpdateEmpty(auctions, running)
  local empty = #auctions == 0 and not ns.Recycle.IsLoading() and not running
  frame.Empty:SetShown(empty)
  if empty then
    frame.Empty:Set(L["AUCTIONS_EMPTY_TITLE"], L["AUCTIONS_EMPTY_BODY"])
  end
end

local function Update()
  if not frame then
    return
  end
  local auctions = ns.Recycle.GetAuctions()
  frame.List:SetData(auctions, true)
  local done, total, running = ns.Recycle.GetProgress()
  UpdateEmpty(auctions, running)
  local undercut, raise = ns.Recycle.CountUndercut(), ns.Recycle.CountRaise()
  local info = ""
  if running then
    info = string.format(L["RECYCLE_CHECKING"], done, total)
  elseif ns.Recycle.IsLoading() then
    info = L["AUCTIONS_LOADING"]
  elseif #auctions > 0 and ns.Recycle.HasChecked() then
    info = string.format(L["RECYCLE_RESULT"], #auctions, undercut)
      .. (raise > 0 and string.format(L["RECYCLE_RAISE_COUNT"], raise) or "")
  elseif #auctions > 0 then
    info = L["AUCTIONS_NOT_CHECKED_NOTE"] -- the amber prices are the last scan's
  end
  frame.Info:SetText(info)
  -- What all of it brings, after the auction house cut.
  UpdateCards(auctions, ns.AuctionsTotal.Compute())
  -- The buttons at the bottom.
  local chosen = Picked()
  frame.CancelPicked:SetEnabled(chosen ~= nil and chosen.status ~= "cancelling")
  frame.CancelNext:SetEnabled(ns.Recycle.NextUndercut() ~= nil)
  frame.Raise:SetEnabled(ns.Recycle.NextRaise() ~= nil)
  local costFor = chosen or ns.Recycle.NextUndercut()
  if costFor then
    local cost = ns.Recycle.CancelCost(costFor)
    frame.Cost:SetText(cost > 0 and string.format(L["RECYCLE_COST_BID"], F(cost)) or L["RECYCLE_COST"])
  else
    frame.Cost:SetText(L["AUCTIONS_PICK_HINT"])
  end
end
Tab.Update = Update

-- MUST run from a click: cancels the auction you picked.
function Tab.CancelPicked()
  local auction = Picked()
  if auction and ns.Recycle.CancelAuction(auction) then
    picked = nil
    Update()
  end
end

-- MUST run from a click or the Enter key: cancels the next undercut auction.
function Tab.CancelNext()
  if ns.Recycle.CancelNext() then
    Update()
  end
end

function Tab.Refresh()
  if ns.Recycle.Load() then
    Update()
  end
end

-- The row's tooltip: the item, then where the cheapest price comes from and, for an auction that
-- can go higher, the new price and the gain.
local function RowTooltip(row)
  local data = row.data
  if not (data and data.link) then
    return
  end
  local C = W.COLORS
  GameTooltip:SetOwner(row, "ANCHOR_RIGHT")
  GameTooltip:SetHyperlink(data.link)
  local _, source, age = Tab.LowestText(data)
  if source == "scan" then
    GameTooltip:AddLine(" ")
    GameTooltip:AddLine(string.format(L["AUCTIONS_FROM_SCAN"], ns.Util.FormatAge(age)), C.warning[1], C.warning[2],
      C.warning[3], true)
  end
  if (data.ahead or 0) > 0 and data.status ~= "checking" then
    GameTooltip:AddLine(" ")
    GameTooltip:AddLine(string.format(L["AUCTIONS_AHEAD_LINE"], data.ahead, data.aheadListings or 1), C.negative[1],
      C.negative[2], C.negative[3], true)
  end
  if data.status == "raise" and data.raiseTo then
    GameTooltip:AddLine(" ")
    GameTooltip:AddLine(string.format(L["STATUS_RAISE"], F(data.raiseTo), F(data.raiseGain or 0)), C.info[1],
      C.info[2], C.info[3], true)
  end
  GameTooltip:Show()
end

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

local function CreateRow(row)
  AddPickedLook(row)
  row.Icon = row:CreateTexture(nil, "ARTWORK")
  row.Icon:SetSize(20, 20)
  row.Icon:SetPoint("LEFT", 2, 0)
  row.Name = W.ItemText(row, "GameFontHighlightSmall")
  row.Name:SetPoint("LEFT", row.Icon, "RIGHT", 6, 0)
  row.Name:SetWidth(200)
  row.Name:SetWordWrap(false)
  for _, key in ipairs({ "Qty", "Price", "Lowest", "Ahead", "Total", "Time" }) do
    row[key] = W.Text(row, "GameFontHighlightSmall")
    row[key]:SetPoint("LEFT", 240, 0) -- W.AutoColumns places them
  end
  -- How it stands: a word in a chip, at the right of the row.
  row.Status = W.Chip(row, "", "neutral", 18)
  row.Status:SetPoint("LEFT", row, "RIGHT", -STATUS_WIDTH + 4, 0)
  row.Status:EnableMouse(false) -- the row takes the click and the tooltip
  row:SetScript("OnClick", function(self)
    if self.data then
      picked = picked ~= self.data.auctionID and self.data.auctionID or nil
      frame.List:Refresh()
      Update()
    end
  end)
  row:SetScript("OnEnter", RowTooltip)
  row:SetScript("OnLeave", function()
    GameTooltip:Hide()
  end)
end

local function UpdateRow(row, data)
  local C = W.COLORS
  local basics = data.itemID and ns.Compat.GetItemBasics(data.itemID)
  row.Icon:SetTexture(basics and basics.icon or ns.Compat.ItemIcon(data.itemID) or 134400)
  row.Name:SetText(data.link or (basics and basics.name) or "?")
  row.Qty:SetText(tostring(data.quantity or 1))
  local price = data.unitPrice or 0
  row.Price:SetText(price > 0 and F(price) or (W.Hex(C.muted) .. L["AUCTIONS_BID_ONLY"] .. "|r"))
  row.Lowest:SetText((Tab.LowestText(data)))
  row.Ahead:SetText(Tab.AheadText(data))
  row.Total:SetText(price > 0 and F(price * (data.quantity or 1)) or (W.Hex(C.muted) .. DASH .. "|r"))
  row.Time:SetText(Tab.TimeLeftText(data.timeLeftSeconds))
  row.Status:Set(Tab.StatusOf(data))
  ShowPicked(row, picked ~= nil and data.auctionID == picked)
end

-- The number cards share the width left of the actions.
local function LayoutCards(band, cards, right)
  local width = band:GetWidth() or 0
  if width < 200 then
    return
  end
  local each = math.floor((width - right - 8 * (#cards - 1)) / #cards)
  for i, card in ipairs(cards) do
    card:SetWidth(each)
    card:ClearAllPoints()
    card:SetPoint("TOPLEFT", band, "TOPLEFT", (i - 1) * (each + 8), 0)
  end
end

function Tab.Create(parent)
  frame = CreateFrame("Frame", nil, parent)
  Tab.frame = frame
  local C = W.COLORS

  -- On top: four number cards and the two actions (Check is the main one: orange).
  local band = CreateFrame("Frame", nil, frame)
  ns.Tabs.AnchorTopLeft(band, 0, 0)
  band:SetPoint("TOPRIGHT", 0, 0)
  band:SetHeight(56)
  frame.Band = band
  frame.CheckButton = W.Button(band, L["RECYCLE_CHECK"], 176, 28, function()
    ns.Recycle.Scan()
    Update()
  end)
  frame.CheckButton.style = "primary"
  frame.CheckButton:SetPoint("TOPRIGHT", 0, 0)
  W.Tooltip(frame.CheckButton, L["RECYCLE_CHECK"], L["AUCTIONS_CHECK_TIP"])
  frame.RefreshButton = W.Button(band, L["AUCTIONS_REFRESH"], 176, 24, Tab.Refresh)
  frame.RefreshButton:SetPoint("BOTTOMRIGHT", 0, 0)
  W.Tooltip(frame.RefreshButton, L["AUCTIONS_REFRESH"], L["AUCTIONS_REFRESH_TIP"])
  local cards = {}
  cards.active = W.KPI(band, L["AUCTIONS_KPI_ACTIVE"], 150, 56)
  cards.gross = W.KPI(band, L["AUCTIONS_KPI_GROSS"], 150, 56)
  cards.collect = W.KPI(band, L["AUCTIONS_KPI_COLLECT"], 150, 56)
  cards.undercut = W.KPI(band, L["AUCTIONS_KPI_UNDERCUT"], 150, 56)
  frame.Cards = cards
  local order = { cards.active, cards.gross, cards.collect, cards.undercut }
  for _, card in ipairs(order) do
    card:EnableMouse(true) -- for the tooltips below
  end
  W.Tooltip(cards.gross, L["AUCTIONS_KPI_GROSS"], L["AUCTIONS_KPI_GROSS_TIP"])
  W.Tooltip(cards.collect, L["AUCTIONS_KPI_COLLECT"], L["AUCTIONS_KPI_COLLECT_TIP"])
  W.Tooltip(cards.undercut, L["AUCTIONS_KPI_UNDERCUT"], L["AUCTIONS_CHECK_TIP"])
  band:SetScript("OnSizeChanged", function(self)
    LayoutCards(self, order, 184)
  end)
  LayoutCards(band, order, 184)
  -- What all of it brings after the cut (the old total line, read by the tests).
  frame.Total = cards.gross.Value

  -- The listings.
  local panel = CreateFrame("Frame", nil, frame)
  panel:SetPoint("TOPLEFT", band, "BOTTOMLEFT", 0, -8)
  panel:SetPoint("BOTTOMRIGHT", 0, 50)
  W.Skin(panel, C.panel, C.border, true)
  W.PanelTitle(panel, L["AUCTIONS_PANEL"], "")
  frame.Panel = panel
  -- Reading, checking, or how many are undercut: the note on the right of the title.
  frame.Info = panel.Note

  local headerBg = panel:CreateTexture(nil, "BACKGROUND", nil, -5)
  headerBg:SetPoint("TOPLEFT", 6, -(W.PANEL_TOP + 2))
  headerBg:SetPoint("TOPRIGHT", -6, -(W.PANEL_TOP + 2))
  headerBg:SetHeight(22)
  headerBg:SetColorTexture(C.raised[1], C.raised[2], C.raised[3], 1)
  local header = CreateFrame("Frame", nil, panel)
  header:SetPoint("TOPLEFT", 10, -(W.PANEL_TOP + 5))
  header:SetPoint("RIGHT", -18, 0)
  header:SetHeight(16)
  for _, col in ipairs({ { L["COL_ITEM"] }, { L["COL_QTY"] }, { L["AUCTIONS_COL_EACH"] },
    { L["AUCTIONS_COL_LOWEST"], L["AUCTIONS_COL_LOWEST_TIP2"] },
    { L["AUCTIONS_COL_AHEAD"], L["AUCTIONS_COL_AHEAD_TIP"] }, { L["AUCTIONS_COL_TOTAL"] },
    { L["AUCTIONS_COL_TIME"] } }) do
    local title = W.Caption(header, col[1])
    title:SetPoint("LEFT", 0, 0)
    if col[2] then
      local hover = CreateFrame("Frame", nil, header)
      hover:SetAllPoints(title)
      hover:EnableMouse(true)
      W.Tooltip(hover, col[1], col[2])
    end
  end
  -- The status title sits over the chips (not one of the fitted columns).
  local statusTitle = W.Caption(panel, L["COL_STATUS"])
  statusTitle:SetPoint("LEFT", header, "RIGHT", -STATUS_WIDTH + 4, 0)

  frame.List = W.ScrollList(panel, 24, 16, CreateRow, UpdateRow)
  frame.List:SetPoint("TOPLEFT", panel, "TOPLEFT", 8, -(W.PANEL_TOP + 28))
  frame.List:SetPoint("BOTTOMRIGHT", panel, "BOTTOMRIGHT", -6, 8)
  frame.List:HookScript("OnSizeChanged", function(self)
    self:FitRows()
  end)
  W.AutoColumns(frame.List, header, { "Name", "Qty", "Price", "Lowest", "Ahead", "Total", "Time" },
    { offset = 28, right = STATUS_WIDTH })
  W.SortColumns(frame.List, header, { "Name", "Qty", "Price", "Lowest", "Ahead", "Total", "Time" }, {
    id = "auctions",
    values = {
      Name = function(data)
        local basics = data.itemID and ns.Compat.GetItemBasics(data.itemID)
        return W.SortText(data.link or (basics and basics.name))
      end,
      Qty = function(data)
        return data.quantity or 1
      end,
      Price = function(data)
        return (data.unitPrice or 0) > 0 and data.unitPrice or nil
      end,
      Lowest = function(data)
        return (Tab.Lowest(data))
      end,
      Ahead = function(data)
        return data.status ~= "checking" and data.ahead or nil
      end,
      Total = function(data)
        return (data.unitPrice or 0) > 0 and data.unitPrice * (data.quantity or 1) or nil
      end,
      Time = function(data)
        local seconds = tonumber(data.timeLeftSeconds)
        return seconds and seconds > 0 and seconds or nil
      end,
    },
    desc = { Qty = true, Total = true, Ahead = true },
  })
  frame.Empty = W.EmptyState(panel, 400)
  frame.Empty:SetPoint("CENTER", panel, "CENTER", 0, -12)
  frame.Empty:Hide()

  -- At the bottom, in a bar of their own: what cancelling costs (or how to pick), and the cancels.
  -- Dark buttons: cancelling is never the main action of the screen.
  local bar = CreateFrame("Frame", nil, frame)
  bar:SetPoint("BOTTOMLEFT", 0, 0)
  bar:SetPoint("BOTTOMRIGHT", 0, 0)
  bar:SetHeight(42)
  W.Skin(bar, C.panel, C.border, true)
  frame.Bar = bar
  frame.Raise = W.Button(bar, L["RECYCLE_RAISE_BUTTON"], 150, 28, function()
    if ns.Recycle.CancelNext("raise") then
      Update()
    end
  end)
  frame.Raise:SetPoint("RIGHT", -8, 0)
  W.Tooltip(frame.Raise, L["RECYCLE_RAISE_BUTTON"], L["AUCTIONS_RAISE_TIP"])
  frame.CancelNext = W.Button(bar, L["RECYCLE_CANCEL_NEXT"], 190, 28, Tab.CancelNext)
  frame.CancelNext:SetPoint("RIGHT", frame.Raise, "LEFT", -6, 0)
  frame.CancelPicked = W.Button(bar, L["AUCTIONS_CANCEL_PICKED"], 150, 28, Tab.CancelPicked)
  frame.CancelPicked:SetPoint("RIGHT", frame.CancelNext, "LEFT", -6, 0)
  frame.Cost = W.Text(bar, "GameFontHighlightSmall", "")
  frame.Cost:SetPoint("LEFT", 12, 0)
  frame.Cost:SetPoint("RIGHT", frame.CancelPicked, "LEFT", -10, 0)
  frame.Cost:SetJustifyH("LEFT")
  frame.Cost:SetTextColor(C.muted[1], C.muted[2], C.muted[3])
  W.OneLine(frame.Cost, L["AUCTIONS_CANCEL_PICKED"])

  -- Enter cancels the next undercut auction. Every other key goes on to the game.
  W.ScreenKeys(frame, function(_, key)
    if key == "ENTER" and ns.Config.Get("enterToPost") and ns.Recycle.NextUndercut() then
      Tab.CancelNext()
      return true
    end
  end)

  frame:SetScript("OnShow", function()
    Update()
    Tab.Refresh()
  end)
  return frame
end

ns.Events.On("RecycleChanged", function()
  if frame and frame:IsVisible() then
    Update()
  end
end)

ns.Events.OnGame("AUCTION_HOUSE_CLOSED", function()
  picked = nil
end)

ns.Events.OnGame("OWNED_AUCTIONS_UPDATED", function()
  if frame and frame:IsVisible() then
    Update()
  end
end)
