-- AuctionDetonator: the Recycle view (inside the Sell tab). Check your auctions, then Enter cancels
-- the next undercut one. The item comes back by mail and waits first in line in the Sell tab.
-- The 31/10/2026 look: the actions on a bar on top, your auctions in a panel with a chip of words
-- for each state, and a card that says why the list is empty.
local _, ns = ...

local View = {}
ns.RecycleView = View

local L = ns.L
local W = ns.Widgets
local F = ns.Util.FormatMoney

local frame
local DASH = "\226\128\148"

-- The state of an auction: a word in a chip (never the color alone).
local function StateOf(data)
  local status = data.status or "unknown"
  if status == "checking" then
    return L["RECYCLE_S_CHECKING"], "info"
  elseif status == "ok" then
    return L["RECYCLE_S_OK"], "ok"
  elseif status == "undercut" then
    return L["STATUS_UNDERCUT"], "bad"
  elseif status == "cancelling" then
    return L["STATUS_CANCELLING"], "accent"
  elseif status == "raise" then
    return string.format(L["STATUS_RAISE"], F(data.raiseTo), F(data.raiseGain)), "info"
  elseif status == "unchecked" then
    return L["RECYCLE_S_UNCHECKED"], "neutral"
  end
  return L["RECYCLE_S_UNKNOWN"], "neutral"
end
View.StateOf = StateOf

local function Update()
  if not frame then
    return
  end
  local auctions = ns.Recycle.GetAuctions()
  frame.List:SetData(auctions, true)
  local done, total, running = ns.Recycle.GetProgress()
  local undercut = ns.Recycle.CountUndercut()
  if running then
    frame.Info:SetText(string.format(L["RECYCLE_CHECKING"], done, total))
  elseif #auctions == 0 then
    frame.Info:SetText(L["RECYCLE_EMPTY"])
  else
    local raise = ns.Recycle.CountRaise()
    frame.Info:SetText(string.format(L["RECYCLE_RESULT"], #auctions, undercut)
      .. (raise > 0 and string.format(L["RECYCLE_RAISE_COUNT"], raise) or ""))
  end
  -- No auctions: why, and the way to look again (never while a check or a read runs).
  frame.Empty:SetShown(#auctions == 0 and not running and not ns.Recycle.IsLoading())
  local nextAuction = ns.Recycle.NextUndercut()
  local nextRaise = ns.Recycle.NextRaise()
  frame.CancelButton:SetEnabled(nextAuction ~= nil)
  frame.RaiseButton:SetEnabled(nextRaise ~= nil)
  if nextAuction then
    local cost = ns.Recycle.CancelCost(nextAuction)
    frame.Cost:SetText(cost > 0 and string.format(L["RECYCLE_COST_BID"], F(cost)) or L["RECYCLE_COST"])
  elseif nextRaise then
    frame.Cost:SetText(string.format(L["RECYCLE_RAISE_NEXT"], F(nextRaise.raiseTo), F(nextRaise.raiseGain))
      .. " " .. L["RECYCLE_COST"])
  else
    frame.Cost:SetText("")
  end
end

-- MUST run from a click or key press. Enter cancels undercut auctions only.
function View.CancelNext()
  if ns.Recycle.CancelNext() then
    Update()
  end
end

-- MUST run from a click: cancel the next auction that can go higher (never from Enter).
function View.CancelNextRaise()
  if ns.Recycle.CancelNext("raise") then
    Update()
  end
end

local COL_QTY, COL_MINE, COL_OTHER = 330, 390, 520
local STATE_WIDTH = 190 -- the chip of the state, on the right of each row
function View.Create(parent, onBack)
  local C = W.COLORS
  frame = CreateFrame("Frame", nil, parent)

  -- The actions, on a bar on top: check, cancel the next undercut (Enter: the main one), cancel to
  -- post higher (a click only), and back to selling.
  local bar = CreateFrame("Frame", nil, frame)
  bar:SetPoint("TOPLEFT", 0, 0)
  bar:SetPoint("TOPRIGHT", 0, 0)
  bar:SetHeight(48)
  W.Skin(bar, C.panel, C.border, true)
  frame.Bar = bar

  frame.CheckButton = W.Button(bar, L["RECYCLE_CHECK"], 150, 28, function()
    ns.Recycle.Scan()
    Update()
  end)
  frame.CheckButton:SetPoint("LEFT", 10, 0)

  frame.CancelButton = W.Button(bar, L["RECYCLE_CANCEL_NEXT"], 200, 28, function()
    View.CancelNext()
  end)
  frame.CancelButton.style = "primary"
  frame.CancelButton:SetPoint("LEFT", frame.CheckButton, "RIGHT", 8, 0)

  frame.RaiseButton = W.Button(bar, L["RECYCLE_RAISE_BUTTON"], 170, 28, function()
    View.CancelNextRaise()
  end)
  frame.RaiseButton:SetPoint("LEFT", frame.CancelButton, "RIGHT", 8, 0)
  frame.RaiseButton:SetEnabled(false)

  frame.BackButton = W.Button(bar, L["BACK_TO_SELL"], 130, 28, onBack)
  frame.BackButton:SetPoint("RIGHT", -10, 0)

  -- At the bottom: what the next cancel costs, and where the items go.
  frame.Cost = W.Text(frame, "GameFontNormalSmall")
  frame.Cost:SetPoint("BOTTOMLEFT", 4, 6)
  local hint = W.Text(frame, "GameFontHighlightSmall", L["RECYCLE_HINT"], "RIGHT")
  hint:SetPoint("BOTTOMRIGHT", -4, 6)
  hint:SetTextColor(C.muted[1], C.muted[2], C.muted[3])
  frame.Cost:SetPoint("RIGHT", hint, "LEFT", -12, 0)
  frame.Cost:SetWordWrap(false)

  -- Your auctions.
  local panel = CreateFrame("Frame", nil, frame)
  panel:SetPoint("TOPLEFT", bar, "BOTTOMLEFT", 0, -8)
  panel:SetPoint("BOTTOMRIGHT", 0, 26)
  W.Skin(panel, C.panel, C.border, true)
  W.PanelTitle(panel, L["RECYCLE_PANEL"])
  frame.Panel = panel
  frame.Info = panel.Note -- "12 auctions, 3 undercut."

  local headerBg = panel:CreateTexture(nil, "BACKGROUND", nil, -5)
  headerBg:SetPoint("TOPLEFT", 6, -(W.PANEL_TOP + 2))
  headerBg:SetPoint("TOPRIGHT", -6, -(W.PANEL_TOP + 2))
  headerBg:SetHeight(22)
  headerBg:SetColorTexture(C.raised[1], C.raised[2], C.raised[3], 1)
  local header = CreateFrame("Frame", nil, panel)
  header:SetPoint("TOPLEFT", 10, -(W.PANEL_TOP + 5))
  header:SetPoint("RIGHT", -(STATE_WIDTH + 22), 0)
  header:SetHeight(16)
  for _, col in ipairs({ { L["COL_ITEM"], 0 }, { L["COL_QTY"], COL_QTY }, { L["COL_YOUR_PRICE"], COL_MINE },
    { L["COL_CHEAPEST_OTHER"], COL_OTHER } }) do
    W.Caption(header, col[1]):SetPoint("LEFT", col[2], 0)
  end
  W.Caption(panel, L["COL_STATUS"]):SetPoint("RIGHT", headerBg, "RIGHT", -24, 0)

  frame.List = W.ScrollList(panel, 24, 18, function(row)
    row.Icon = row:CreateTexture(nil, "ARTWORK")
    row.Icon:SetSize(20, 20)
    row.Icon:SetPoint("LEFT", 0, 0)
    row.Name = W.ItemText(row, "GameFontHighlightSmall")
    row.Name:SetPoint("LEFT", row.Icon, "RIGHT", 6, 0)
    row.Name:SetWidth(300)
    row.Qty = W.Text(row, "GameFontHighlightSmall")
    row.Qty:SetPoint("LEFT", COL_QTY, 0)
    row.Mine = W.Text(row, "GameFontHighlightSmall")
    row.Mine:SetPoint("LEFT", COL_MINE, 0)
    row.Other = W.Text(row, "GameFontHighlightSmall")
    row.Other:SetPoint("LEFT", COL_OTHER, 0)
    row.State = W.Chip(row, "", "neutral", 18)
    row.State:SetPoint("RIGHT", -4, 0)
    row.Status = row.State.Text -- the state's word
    row:SetScript("OnEnter", function(self)
      if self.data and self.data.link then
        GameTooltip:SetOwner(self, "ANCHOR_RIGHT")
        GameTooltip:SetHyperlink(self.data.link)
        GameTooltip:Show()
      end
    end)
    row:SetScript("OnLeave", function()
      GameTooltip:Hide()
    end)
  end, function(row, data)
    local basics = data.itemID and ns.Compat.GetItemBasics(data.itemID)
    row.Icon:SetTexture(basics and basics.icon or ns.Compat.ItemIcon(data.itemID) or 134400)
    row.Name:SetText(data.link or (basics and basics.name) or "?")
    row.Qty:SetText(tostring(data.quantity))
    row.Mine:SetText(F(data.unitPrice))
    row.Other:SetText(data.lowestOther and F(data.lowestOther) or (W.Hex(C.muted) .. DASH .. "|r"))
    local word, kind = StateOf(data)
    row.State:Set(word, kind)
  end)
  frame.List:SetPoint("TOPLEFT", panel, "TOPLEFT", 10, -(W.PANEL_TOP + 28))
  frame.List:SetPoint("BOTTOMRIGHT", panel, "BOTTOMRIGHT", -6, 8)
  frame.List:SetScript("OnSizeChanged", function(self)
    self:FitRows()
  end)
  W.AutoColumns(frame.List, header, { "Name", "Qty", "Mine", "Other" },
    { offset = 26, right = STATE_WIDTH + 8 })
  W.SortColumns(frame.List, header, { "Name", "Qty", "Mine", "Other" }, {
    id = "recycle",
    values = {
      Name = function(data)
        local basics = data.itemID and ns.Compat.GetItemBasics(data.itemID)
        return W.SortText(data.link or (basics and basics.name))
      end,
      Qty = function(data)
        return data.quantity
      end,
      Mine = function(data)
        return data.unitPrice
      end,
      Other = function(data)
        return data.lowestOther
      end,
    },
    desc = { Qty = true },
  })

  frame.Empty = W.EmptyState(panel, 380)
  frame.Empty:SetPoint("CENTER", panel, "CENTER", 0, 10)
  frame.Empty:Set(L["RECYCLE_EMPTY"], L["RECYCLE_EMPTY_BODY"], L["RECYCLE_CHECK"], function()
    ns.Recycle.Scan()
    Update()
  end)
  frame.Empty:Hide()

  frame:SetScript("OnShow", function()
    Update()
    if not ns.Recycle.HasChecked() then
      ns.Recycle.Scan() -- also after the Auctions screen only read them
    end
  end)
  return frame
end

ns.Events.On("RecycleChanged", function()
  if frame and frame:IsVisible() then
    Update()
  end
end)