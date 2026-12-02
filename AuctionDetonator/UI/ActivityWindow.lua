-- AuctionDetonator: the Goblin Gossip window. Small and movable.
-- Closed: one line with the latest news. Open: the whole feed (every character of the account)
-- and your price alerts. The settings choose which news show up.
local _, ns = ...

local Window = {}
ns.ActivityWindow = Window

local L = ns.L
local W = ns.Widgets
local F = ns.Util.FormatMoney

local WIDTH, CLOSED_HEIGHT, OPEN_HEIGHT = 320, 28, 330
local KIND_COLORS = {
  sold = "|cff40ff40", expired = "|cffff9a20", undercut = "|cffff4040", alert = "|cffffd100",
  bought = "|cff40a0ff", outbid = "|cffff4040", altEnded = "|cffc080ff", posted = "|cffaaaaaa",
  cancelled = "|cffaaaaaa", mailExpire = "|cffff2020", cooldown = "|cff40ff40",
}

local frame
local view = "feed"

local function VisibleEntries()
  local notify = ns.Config.Get("notify")
  local list = {}
  local entries = ns.Activity.Entries()
  for i = #entries, 1, -1 do
    local entry = entries[i]
    if notify[entry.kind] then
      list[#list + 1] = entry
    end
  end
  return list
end

local function LineFor(entry)
  local who = ""
  if entry.char ~= ns.Account.MyKey() and entry.kind ~= "mailExpire" then -- that line names the alt itself
    who = "|cffc080ff[" .. (entry.who or "?") .. "]|r "
  end
  return (KIND_COLORS[entry.kind] or "") .. "•|r " .. who .. ns.Activity.Describe(entry)
end

local function Refresh()
  if not frame then
    return
  end
  local entries = VisibleEntries()
  frame.Latest:SetText(entries[1] and LineFor(entries[1]) or L["GOSSIP_EMPTY"])
  if not frame.expanded then
    return
  end
  if view == "feed" then
    frame.Feed:SetData(entries, true)
    frame.Feed:Show()
    frame.Alerts:Hide()
    frame.AlertHint:Hide()
  else
    frame.Alerts:SetData(ns.Alerts.List(), true)
    frame.Alerts:Show()
    frame.AlertHint:Show()
    frame.Feed:Hide()
  end
end

local function SetExpanded(expanded)
  frame.expanded = expanded
  ns.Config.Set("activityExpanded", expanded)
  frame:SetHeight(expanded and OPEN_HEIGHT or CLOSED_HEIGHT)
  frame.Body:SetShown(expanded)
  frame.Expand:SetText(expanded and "-" or "+")
  Refresh()
end

local function SavePosition()
  local point, _, relativePoint, x, y = frame:GetPoint()
  ns.Config.Set("activityPos", { point = point, relativePoint = relativePoint, x = x, y = y })
end

local function Build()
  frame = CreateFrame("Frame", "AuctionDetonatorGossip", UIParent)
  frame:SetSize(WIDTH, CLOSED_HEIGHT)
  frame:SetFrameStrata("MEDIUM")
  frame:SetClampedToScreen(true)
  frame:EnableMouse(true)
  frame:SetMovable(true)
  frame:RegisterForDrag("LeftButton")
  frame:SetScript("OnDragStart", frame.StartMoving)
  frame:SetScript("OnDragStop", function(self)
    self:StopMovingOrSizing()
    SavePosition()
  end)
  local pos = ns.Config.Get("activityPos")
  if type(pos) == "table" then
    frame:SetPoint(pos.point or "CENTER", UIParent, pos.relativePoint or "CENTER", pos.x or 0, pos.y or 0)
  else
    frame:SetPoint("TOPRIGHT", UIParent, "TOPRIGHT", -220, -220)
  end

  W.Flat(frame, W.COLORS.ground, W.COLORS.border)

  frame.Icon = frame:CreateTexture(nil, "ARTWORK")
  frame.Icon:SetTexture("Interface\\Icons\\INV_Misc_Coin_01")
  frame.Icon:SetSize(16, 16)
  frame.Icon:SetPoint("TOPLEFT", 6, -6)
  frame.Latest = W.Text(frame, "GameFontHighlightSmall")
  frame.Latest:SetFontObject(W.CleanFontFor("GameFontHighlightSmall"))
  frame.Latest:SetPoint("LEFT", frame.Icon, "RIGHT", 4, 0)
  frame.Latest:SetPoint("RIGHT", frame, "TOPRIGHT", -60, -14)
  frame.Latest:SetWordWrap(false)

  frame.Close = W.Button(frame, "x", 20, 18, function()
    Window.SetShown(false)
  end)
  frame.Close:SetPoint("TOPRIGHT", -4, -5)
  frame.Expand = W.Button(frame, "+", 20, 18, function()
    SetExpanded(not frame.expanded)
  end)
  frame.Expand:SetPoint("RIGHT", frame.Close, "LEFT", -2, 0)
  frame.Gear = W.IconButton(frame, "Interface\\Buttons\\UI-OptionsButton", 16, L["GOSSIP_SETTINGS"], function()
    ns.Options.Open()
  end)
  frame.Gear:SetPoint("RIGHT", frame.Expand, "LEFT", -2, 0)

  local body = CreateFrame("Frame", nil, frame)
  body:SetPoint("TOPLEFT", 6, -28)
  body:SetPoint("BOTTOMRIGHT", -6, 6)
  frame.Body = body

  frame.View = W.Segmented(body, 100, {
    { value = "feed", label = L["GOSSIP_FEED"] },
    { value = "alerts", label = L["GOSSIP_ALERTS"] },
  }, function(value)
    view = value
    Refresh()
  end)
  frame.View:SetPoint("TOPLEFT", 0, 0)
  frame.View:SetValue(view)

  frame.Feed = W.ScrollList(body, 20, 13, function(row)
    row.Time = W.Text(row, "GameFontDisableSmall")
    row.Time:SetFontObject(W.CleanFontFor("GameFontDisableSmall"))
    row.Time:SetPoint("LEFT", 0, 0)
    row.Time:SetWidth(34)
    row.Text = W.Text(row, "GameFontHighlightSmall")
    row.Text:SetFontObject(W.CleanFontFor("GameFontHighlightSmall"))
    row.Text:SetPoint("LEFT", row.Time, "RIGHT", 2, 0)
    row.Text:SetPoint("RIGHT", row, "RIGHT", -2, 0)
    row.Text:SetWordWrap(false)
    row:SetScript("OnEnter", function(self)
      if self.data then
        GameTooltip:SetOwner(self, "ANCHOR_LEFT")
        GameTooltip:SetText(date("%d/%m %H:%M", self.data.t), 1, 1, 1)
        GameTooltip:AddLine(LineFor(self.data), nil, nil, nil, true)
        GameTooltip:Show()
      end
    end)
    row:SetScript("OnLeave", function()
      GameTooltip:Hide()
    end)
  end, function(row, entry)
    row.Time:SetText(date("%H:%M", entry.t))
    row.Text:SetText(LineFor(entry))
  end)
  frame.Feed:SetPoint("TOPLEFT", 0, -30)
  frame.Feed:SetPoint("BOTTOMRIGHT", 0, 0)

  frame.Alerts = W.ScrollList(body, 20, 10, function(row)
    row.Name = W.ItemText(row, "GameFontHighlightSmall")
    row.Name:SetPoint("LEFT", 2, 0)
    row.Name:SetWidth(180)
    row.Price = W.Text(row, "GameFontHighlightSmall", nil, "RIGHT")
    row.Price:SetFontObject(W.CleanFontFor("GameFontHighlightSmall"))
    row.Price:SetPoint("RIGHT", -2, 0)
    row:SetScript("OnClick", function(self, mouse)
      if self.data and mouse == "RightButton" then
        ns.Alerts.Remove(self.data.itemID, self.data.above)
      end
    end)
  end, function(row, alert)
    row.Name:SetText(alert.name)
    row.Price:SetText((alert.above and "> " or "< ") .. F(alert.price))
  end)
  frame.Alerts:SetPoint("TOPLEFT", 0, -30)
  frame.Alerts:SetSize(WIDTH - 12, 200)
  frame.AlertHint = W.Text(body, "GameFontDisableSmall", L["GOSSIP_ALERT_HINT"])
  frame.AlertHint:SetFontObject(W.CleanFontFor("GameFontDisableSmall"))
  frame.AlertHint:SetPoint("BOTTOMLEFT", 0, 0)
  frame.AlertHint:SetPoint("RIGHT", body, "RIGHT", 0, 0)
  frame.AlertHint:SetWordWrap(true)

  SetExpanded(ns.Config.Get("activityExpanded"))
  for _, seg in ipairs(frame.View.segments) do
    seg.Text:SetFontObject(W.CleanFontFor("GameFontNormalSmall"))
  end
  W.ApplyFlatTheme(frame, true) -- it is on the screen already
  W.KeepFlat(frame)
end

function Window.SetShown(shown)
  ns.Config.Set("showActivity", shown)
  if shown and not frame then
    Build()
  end
  if frame then
    frame:SetShown(shown)
    Refresh()
  end
end

function Window.Toggle()
  Window.SetShown(not (frame and frame:IsShown()))
end

function Window.Expand()
  if not frame then
    Build()
  end
  SetExpanded(true)
end

function Window.GetFrame()
  return frame
end

function Window.ShowAlerts()
  view = "alerts"
  Window.SetShown(true)
  frame.View:SetValue("alerts")
  SetExpanded(true)
end

ns.Events.On("ActivityAdded", Refresh)
ns.Events.On("AlertsChanged", Refresh)
ns.Events.On("ConfigChanged", function(key)
  if key == "notify" then
    Refresh()
  end
end)

ns.Events.On("Enabled", function()
  if ns.Config.Get("showActivity") then
    Window.SetShown(true)
  end
end)
