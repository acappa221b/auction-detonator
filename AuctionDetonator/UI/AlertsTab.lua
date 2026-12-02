-- AuctionDetonator: the Alerts screen (31/10/2026 design). On top, number cards: your alerts, how many
-- are at their price now, and how many told you in the last 24 hours. Left: your alerts, each with
-- its target, the price now and a word for how it stands. Right: the form to make or change one:
-- find an item, look at its prices, pick a value (cheapest now, 10% or 25% under it, the 7 day price,
-- or your own), and save. Alerts only tell you (chat, sound, Goblin Gossip): they never buy.
local _, ns = ...

local Tab = {}
ns.AlertsTab = Tab

local L = ns.L
local W = ns.Widgets
local F = ns.Util.FormatMoney
local Plain = ns.Compat.Plain
local DASH = "\226\128\148"

local frame
local selected = nil -- { itemID, itemKey, name, icon, quality }

-- A price older than this shows in amber (it is the last scan's, it can have moved).
Tab.OLD_PRICE_SECONDS = 6 * 3600
-- "Triggered": the alert told you within this time.
Tab.TRIGGERED_SECONDS = 24 * 3600

local function SetStatus(text, color)
  color = color or W.COLORS.warning
  frame.Status:SetText(text or "")
  frame.Status:SetTextColor(color[1], color[2], color[3])
end

local function NameIcon(itemID, itemKey)
  if itemKey and ns.AH.GetItemKeyInfo then
    local info = ns.AH.GetItemKeyInfo(itemKey)
    local name = info and Plain(info.itemName)
    if name then
      ns.Search.Remember(itemID, name)
      return name, Plain(info.iconFileID), Plain(info.quality)
    end
  end
  local basics = ns.Compat.GetItemBasics(itemID)
  if basics then
    return basics.name, basics.icon, basics.quality
  end
  return ns.Compat.ItemLook(itemID)
end

-- Alerts on at all? (Goblin Gossip settings: alerts can be switched off there.)
local function AlertsMuted()
  local notify = ns.Config.Get("notify")
  return type(notify) == "table" and notify.alert == false
end

-- How an alert stands, as a word and a chip kind (never the color alone). alert.above: at or over.
function Tab.StatusOf(alert)
  local stored = ns.Alerts.Get(alert.itemID, alert.above)
  local last = stored and stored.last or 0
  if ns.Alerts.Reached(alert.now, alert.price, alert.above) then
    if last > 0 and time() - last <= Tab.TRIGGERED_SECONDS then
      return L["ALERT_ST_TRIGGERED"], "ok"
    end
    return L["ALERT_ST_AT_TARGET"], "ok"
  elseif AlertsMuted() then
    return L["ALERT_ST_MUTED"], "neutral"
  elseif not alert.now then
    return L["ALERT_ST_NO_PRICE"], "neutral"
  end
  return L["ALERT_ST_WATCHING"], "info"
end

---------------------------------------------------------------- editor

-- The "at or over" side is picked in the form.
local function Over()
  return frame.Editor.Direction:GetValue() == "over"
end

-- above: values over the price now (a good moment to sell), else under it.
local function SuggestedPrices(itemID, above)
  local now = ns.DB.GetLatest(itemID)
  local median = ns.DB.GetMedian7d(itemID)
  local list = {}
  if now and above then
    list[#list + 1] = { label = L["ALERT_NOW"], price = now }
    list[#list + 1] = { label = L["ALERT_PLUS_10"], price = math.floor(now * 1.1) }
    list[#list + 1] = { label = L["ALERT_PLUS_25"], price = math.floor(now * 1.25) }
  elseif now then
    list[#list + 1] = { label = L["ALERT_NOW"], price = now }
    list[#list + 1] = { label = L["ALERT_MINUS_10"], price = math.floor(now * 0.9) }
    list[#list + 1] = { label = L["ALERT_MINUS_25"], price = math.floor(now * 0.75) }
  end
  if median then
    list[#list + 1] = { label = L["ALERT_MEDIAN"], price = median }
  end
  return list
end

-- How alerts reach you, as chips: they follow the Goblin Gossip settings (chat, sound).
local function ShowNotify()
  local e = frame.Editor
  local chips = e.NotifyChips
  if AlertsMuted() then
    chips[1]:Set(L["ALERT_NOTIFY_MUTED"], "warn")
    chips[2]:Hide()
    chips[3]:Hide()
    return
  end
  chips[1]:Set(ns.Config.Get("notifyChat") and L["ALERT_NOTIFY_CHAT"] or L["ALERT_NOTIFY_CHAT_OFF"],
    ns.Config.Get("notifyChat") and "ok" or "neutral")
  chips[2]:Set(ns.Config.Get("notifySound") and L["ALERT_NOTIFY_SOUND"] or L["ALERT_NOTIFY_SOUND_OFF"],
    ns.Config.Get("notifySound") and "ok" or "neutral")
  chips[3]:Set(L["ALERT_NOTIFY_GOSSIP"], "info")
  chips[2]:Show()
  chips[3]:Show()
end

-- keepPrice: the price you typed stays (coming back to the screen, the same item picked again, or
-- a new item without an alert yet). Only an item's own alert, or a first pick, fills the box.
local function ShowEditor(keepPrice)
  local e = frame.Editor
  -- Nothing picked: how alerts work and where they show (players asked), instead of empty boxes.
  e.Help:SetShown(not selected)
  for _, part in ipairs({ e.Chart, e.Custom, e.Price, e.Direction, e.Pick, e.Icon, e.NotifyCaption }) do
    part:SetShown(selected ~= nil)
  end
  for _, chip in ipairs(e.NotifyChips) do
    chip:SetShown(selected ~= nil)
  end
  if not selected then
    e.Name:SetText(L["ALERT_PICK"])
    e.Name:SetTextColor(W.COLORS.muted[1], W.COLORS.muted[2], W.COLORS.muted[3])
    e.Chart:SetItem(nil)
    for _, button in ipairs(e.Suggestions) do
      button:Hide()
    end
    e.Save:SetText(L["ALERT_CREATE"])
    e.Save:Disable()
    frame.Side:SetTitle(L["ALERT_NEW_TITLE"])
    return
  end
  e.Icon:SetItem(selected.itemID, nil, selected.icon, selected.quality)
  e.Name:SetText(selected.name)
  e.Name:SetTextColor(W.QualityColor(selected.quality))
  e.Chart:SetItem(selected.itemID)
  local suggestions = SuggestedPrices(selected.itemID, Over())
  for i, button in ipairs(e.Suggestions) do
    local s = suggestions[i]
    if s then
      button:SetText(s.label .. ": " .. F(s.price))
      button.price = s.price
      button:Show()
    else
      button:Hide()
    end
  end
  local existing = ns.Alerts.Get(selected.itemID, Over())
  local typed = e.typed and e.Price:GetCopper() > 0
  if not (keepPrice and typed) then
    e.Price:SetCopper(existing and existing.price or (suggestions[3] and suggestions[3].price) or 0)
    e.typed = false
  end
  e.Save:SetText(existing and L["ALERT_UPDATE"] or L["ALERT_CREATE"])
  e.Save:Enable()
  frame.Side:SetTitle(existing and L["ALERT_EDIT_TITLE"] or L["ALERT_NEW_TITLE"])
  ShowNotify()
end

-- above (true or false): an alert of yours was clicked, on that side: the form shows it as it is.
local function Select(itemID, itemKey, above)
  local same = selected ~= nil and selected.itemID == itemID
  local name, icon, quality = NameIcon(itemID, itemKey)
  selected = { itemID = itemID, itemKey = itemKey, name = name, icon = icon, quality = quality }
  frame.Drop:Hide()
  if above ~= nil then
    frame.Editor.Direction:SetValue(above and "over" or "under")
    ShowEditor(false)
  else
    -- The same item again, or a new one with no alert yet: your typed price stays.
    ShowEditor(same or not ns.Alerts.Get(itemID, Over()))
  end
  if frame.Alerts then
    frame.Alerts:Refresh()
  end
end

local function Save()
  if not selected then
    return
  end
  local price = frame.Editor.Price:GetCopper()
  if price < 1 then
    SetStatus(L["ALERT_BAD_PRICE"], W.COLORS.negative)
    return
  end
  local over = Over()
  ns.Alerts.Set(selected.itemID, price, over)
  SetStatus(string.format(L[over and "ALERT_SAVED_OVER" or "ALERT_SAVED"], selected.name, F(price)), W.COLORS.profit)
  frame.Editor.typed = false
  ShowEditor(false)
end

---------------------------------------------------------------- search and lists

-- The number cards: all of them real counts (0 is a count here: the list is ours).
local function UpdateCards(rows)
  local C = W.COLORS
  local atTarget, triggered = 0, 0
  for _, alert in ipairs(rows) do
    if ns.Alerts.Reached(alert.now, alert.price, alert.above) then
      atTarget = atTarget + 1
    end
    local stored = ns.Alerts.Get(alert.itemID, alert.above)
    if stored and (stored.last or 0) > 0 and time() - stored.last <= Tab.TRIGGERED_SECONDS then
      triggered = triggered + 1
    end
  end
  frame.Cards.active:SetValue(tostring(#rows), AlertsMuted() and C.muted or C.text)
  frame.Cards.hit:SetValue(tostring(atTarget), atTarget > 0 and C.profit or C.text)
  frame.Cards.fired:SetValue(tostring(triggered), triggered > 0 and C.profit or C.text)
end

local function RefreshAlerts()
  local rows = {}
  for _, alert in ipairs(ns.Alerts.List()) do
    alert.now, alert.seenAt = ns.DB.GetLatest(alert.itemID)
    rows[#rows + 1] = alert
  end
  frame.Alerts:SetData(rows, true)
  frame.Main:SetTitle(string.format(L["ALERT_MINE_X"], #rows))
  UpdateCards(rows)
  frame.Empty:SetShown(#rows == 0)
  if #rows == 0 then
    frame.Empty:Set(L["ALERT_EMPTY_TITLE"], L["ALERT_EMPTY_BODY"])
  end
end

local function DoSearch()
  local text = frame.SearchBox:GetText() or ""
  frame.SearchBox:ClearFocus()
  if ns.Search.Normalize(text) == "" then
    return
  end
  local function Show(rows)
    frame.Results:SetData(rows)
    frame.Drop:SetShown(#rows > 0)
    frame.Drop.Count:SetText(string.format(L["RESULTS_X"], #rows))
    SetStatus(string.format(L["RESULTS_X"], #rows))
  end
  if ns.ahOpen then
    SetStatus(L["SEARCHING"])
    ns.Market.Search({ text = text }, function(results)
      local rows = ns.Search.Rank(text, results or {}, function(row)
        return (NameIcon(row.itemID, row.itemKey))
      end)
      -- Close names from the catalog too (typos, items not on sale right now).
      local have = {}
      for _, row in ipairs(rows) do
        have[row.itemID] = true
      end
      for _, match in ipairs(ns.Search.FindInCatalog(text, 20, 300)) do
        if not have[match.itemID] then
          rows[#rows + 1] = { itemID = match.itemID, itemKey = ns.Compat.MakeItemKey(match.itemID) }
        end
      end
      Show(rows)
    end)
  else
    local rows = {}
    for _, match in ipairs(ns.Search.FindInCatalog(text, 40, 1)) do
      rows[#rows + 1] = { itemID = match.itemID, itemKey = ns.Compat.MakeItemKey(match.itemID) }
    end
    Show(rows)
  end
end

-- Creates an alert for each item of a list (its target price, else 90% of its usual price).
-- Items without any price are skipped. Returns how many alerts were set.
Tab.LIST_ALERT_RATIO = 0.9
function Tab.AlertsFromList(name)
  local list = ns.Lists.Get(name)
  local count = 0
  for _, entry in ipairs(list and list.items or {}) do
    local price = entry.target
    if not price then
      local market = ns.DB.GetMarketValue(entry.id)
      price = market and ns.Compat.RoundPrice(math.floor(market * Tab.LIST_ALERT_RATIO)) or nil
    end
    if price and price > 0 and ns.Alerts.Set(entry.id, price) then
      count = count + 1
    end
  end
  return count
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

-- "At most" (above: "at least"): the sign in our clean font, "<=" (">=") in the game's fonts (they
-- may not have it).
local function AtMost(above)
  local locale = GetLocale and GetLocale() or "enUS"
  local asian = locale == "zhCN" or locale == "zhTW" or locale == "koKR"
  if above then
    return (W.IsFlatFonts() and not asian) and "\226\137\165" or ">="
  end
  return (W.IsFlatFonts() and not asian) and "\226\137\164" or "<="
end

-- Where each column of the alerts starts (the name starts after the icon).
Tab.COLUMNS = { target = 170, now = 256, status = 348 }

local function BuildAlertsPanel(main)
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
  for _, col in ipairs({ { L["COL_ITEM"], 0 }, { L["ALERT_COL_TARGET"], CO.target },
    { L["ALERT_COL_NOW"], CO.now }, { L["COL_STATUS"], CO.status } }) do
    local title = W.Caption(header, col[1])
    title:SetPoint("LEFT", col[2], 0)
  end

  frame.Alerts = W.ScrollList(main, 24, 14, function(row)
    AddPickedLook(row)
    row.Icon = row:CreateTexture(nil, "ARTWORK")
    row.Icon:SetSize(20, 20)
    row.Icon:SetPoint("LEFT", 2, 0)
    row.Name = W.ItemText(row, "GameFontHighlightSmall")
    row.Name:SetPoint("LEFT", row.Icon, "RIGHT", 6, 0)
    row.Name:SetWidth(CO.target - 34)
    row.Name:SetWordWrap(false)
    row.Target = W.Text(row, "GameFontHighlightSmall")
    row.Target:SetPoint("LEFT", CO.target, 0)
    row.Target:SetWidth(CO.now - CO.target - 6)
    row.Target:SetWordWrap(false)
    row.Now = W.Text(row, "GameFontHighlightSmall")
    row.Now:SetPoint("LEFT", CO.now, 0)
    row.Now:SetWidth(CO.status - CO.now - 6)
    row.Now:SetWordWrap(false)
    row.Remove = W.Button(row, "x", 22, 20, function(self)
      local data = self:GetParent().data
      ns.Alerts.Remove(data.itemID, data.above)
    end)
    row.Remove:SetPoint("RIGHT", -2, 0)
    -- The chip is as wide as its word, in any language and text size: it hangs from the x.
    row.Status = W.Chip(row, "", "neutral", 18)
    row.Status:SetPoint("RIGHT", row.Remove, "LEFT", -6, 0)
    row.Status:EnableMouse(false) -- the row takes the click
    W.Tooltip(row.Remove, L["ALERT_REMOVE"], L["ALERT_REMOVE_TIP"])
    row:SetScript("OnClick", function(self)
      if self.data then
        Select(self.data.itemID, nil, self.data.above == true)
      end
    end)
    row:SetScript("OnEnter", function(self)
      if not self.data then
        return
      end
      GameTooltip:SetOwner(self, "ANCHOR_RIGHT")
      W.SetItemTooltip(GameTooltip, self.data.itemID)
      if self.data.seenAt then
        GameTooltip:AddLine(" ")
        GameTooltip:AddLine(string.format(L["ALERT_PRICE_SEEN"], ns.Util.FormatAge(time() - self.data.seenAt)),
          C.muted[1], C.muted[2], C.muted[3], true)
      end
      GameTooltip:Show()
    end)
    row:SetScript("OnLeave", function()
      GameTooltip:Hide()
    end)
  end, function(row, alert)
    local _, icon, quality = NameIcon(alert.itemID)
    row.Icon:SetTexture(icon or 134400)
    row.Name:SetText(alert.name)
    row.Name:SetTextColor(W.QualityColor(quality))
    row.Target:SetText(AtMost(alert.above) .. " " .. ns.Util.FormatMoneyShort(alert.price))
    if alert.now then
      -- An old price says so in amber (the last scan's, it can have moved).
      local old = alert.seenAt and time() - alert.seenAt > Tab.OLD_PRICE_SECONDS
      row.Now:SetText((old and W.Hex(C.warning) or "") .. ns.Util.FormatMoneyShort(alert.now) .. (old and "|r" or ""))
    else
      row.Now:SetText(W.Hex(C.muted) .. DASH .. "|r")
    end
    row.Status:Set(Tab.StatusOf(alert))
    ShowPicked(row, selected ~= nil and selected.itemID == alert.itemID and (alert.above == true) == Over())
  end)
  frame.Alerts:SetPoint("TOPLEFT", main, "TOPLEFT", 8, -(W.PANEL_TOP + 28))
  frame.Alerts:SetPoint("BOTTOMRIGHT", main, "BOTTOMRIGHT", -6, 30)
  frame.Alerts:HookScript("OnSizeChanged", function(self)
    self:FitRows()
  end)

  frame.Empty = W.EmptyState(main, 360)
  frame.Empty:SetPoint("CENTER", main, "CENTER", 0, -10)
  frame.Empty:Hide()

  -- At the bottom of the list: what just happened (saved, searching, a bad price).
  frame.Status = W.Text(main, "GameFontHighlightSmall")
  frame.Status:SetPoint("BOTTOMLEFT", 12, 10)
  frame.Status:SetPoint("RIGHT", -12, 0)
  W.OneLine(frame.Status, L["PAGE_ALERTS"])
end
-- The form on the right: the item (search), its chart, the value, how you get told, Save.
local function BuildForm(side)
  local C = W.COLORS
  local itemCaption = W.Caption(side, L["COL_ITEM"])
  itemCaption:SetPoint("TOPLEFT", 12, -(W.PANEL_TOP + 6))
  local box = CreateFrame("EditBox", nil, side, "SearchBoxTemplate")
  box:SetHeight(22)
  box:SetPoint("TOPLEFT", 18, -(W.PANEL_TOP + 20))
  box:SetPoint("RIGHT", side, "RIGHT", -86, 0)
  box:SetAutoFocus(false)
  -- Enter in the box searches: it never saves or buys anything.
  box:SetScript("OnEnterPressed", DoSearch)
  frame.SearchBox = box
  W.Tooltip(box, L["ALERT_SEARCH_TITLE"], L["ALERT_PICK"])
  frame.SearchButton = W.Button(side, L["SEARCH"], 68, 24, DoSearch)
  frame.SearchButton:SetPoint("LEFT", box, "RIGHT", 6, 0)

  local e = CreateFrame("Frame", nil, side)
  e:SetPoint("TOPLEFT", 0, -(W.PANEL_TOP + 50))
  e:SetPoint("BOTTOMRIGHT")
  frame.Editor = e
  e.Icon = W.ItemButton(e, 28)
  e.Icon:SetPoint("TOPLEFT", 12, 0)
  e.Name = W.ItemText(e, "GameFontHighlight")
  e.Name:SetPoint("LEFT", e.Icon, "RIGHT", 8, 0)
  e.Name:SetPoint("RIGHT", e, "RIGHT", -12, 0)
  e.Name:SetJustifyH("LEFT")
  e.Name:SetWordWrap(false)
  e.Chart = ns.PriceChart.Create(e, 270, 88)
  e.Chart:SetPoint("TOPLEFT", 12, -36)
  e.Chart:SetPoint("RIGHT", e, "RIGHT", -12, 0) -- the whole width of the form
  e.Pick = W.Caption(e, L["ALERT_PICK_VALUE"])
  e.Pick:SetPoint("TOPLEFT", e.Chart.Styles, "BOTTOMLEFT", 0, -8) -- under the chart's view pills
  e.Pick:SetPoint("RIGHT", e, "RIGHT", -12, 0)
  e.Pick:SetJustifyH("LEFT")
  e.Pick:SetWordWrap(false)
  e.Suggestions = {}
  local previous = e.Pick
  for i = 1, 4 do
    local button = W.Button(e, "", 270, 20, function(self)
      e.Price:SetCopper(self.price or 0)
      e.typed = false
    end)
    button:SetPoint("TOPLEFT", previous, "BOTTOMLEFT", 0, i == 1 and -4 or -2)
    button:SetPoint("RIGHT", e, "RIGHT", -12, 0)
    e.Suggestions[i] = button
    previous = button
  end
  e.Custom = W.Caption(e, L["ALERT_CUSTOM"])
  e.Custom:SetPoint("TOPLEFT", previous, "BOTTOMLEFT", 0, -8)
  e.Price = W.MoneyInput(e, function()
    e.typed = true -- your own value: a new pick keeps it
  end, Save)
  e.Price:SetPoint("TOPLEFT", e.Custom, "BOTTOMLEFT", -6, -4)
  -- At or under the price (to buy cheap), or at or over it (a good moment to sell).
  e.Direction = W.Segmented(e, 130, {
    { value = "under", label = L["ALERT_DIR_UNDER"], tip = L["ALERT_DIR_UNDER_TIP"] },
    { value = "over", label = L["ALERT_DIR_OVER"], tip = L["ALERT_DIR_OVER_TIP"] },
  }, function()
    ShowEditor(true) -- that side's alert, or your typed price
    if frame.Alerts then
      frame.Alerts:Refresh()
    end
  end, true)
  e.Direction:SetPoint("TOPLEFT", e.Price, "BOTTOMLEFT", 6, -6)
  e.Direction:SetValue("under")

  -- How you get told: the Goblin Gossip settings, as chips (they never buy).
  e.NotifyCaption = W.Caption(e, L["ALERT_NOTIFY_CAPTION"])
  e.NotifyCaption:SetPoint("TOPLEFT", e.Direction, "BOTTOMLEFT", 0, -8)
  e.NotifyChips = {}
  local before
  for i = 1, 3 do
    local chip = W.Chip(e, "", "neutral", 20)
    if before then
      chip:SetPoint("LEFT", before, "RIGHT", 6, 0)
    else
      chip:SetPoint("TOPLEFT", e.NotifyCaption, "BOTTOMLEFT", 0, -4)
    end
    chip:EnableMouse(true)
    W.Tooltip(chip, L["ALERT_NOTIFY_CAPTION"], L["ALERT_NOTIFY_TIP"])
    e.NotifyChips[i] = chip
    before = chip
  end

  e.Help = W.Text(e, "GameFontHighlightSmall", L["ALERT_HOW"])
  e.Help:SetPoint("TOPLEFT", 14, -40)
  e.Help:SetPoint("RIGHT", e, "RIGHT", -14, 0)
  e.Help:SetJustifyH("LEFT")
  e.Help:SetWordWrap(true)
  e.Help:SetSpacing(2)
  e.Help:SetTextColor(C.muted[1], C.muted[2], C.muted[3])
  e.Save = W.Button(e, L["ALERT_CREATE"], 270, 32, Save)
  e.Save.style = "primary" -- the action of this form: orange
  e.Save:SetPoint("BOTTOMLEFT", 12, 12)
  e.Save:SetPoint("BOTTOMRIGHT", -12, 12)

  -- Search results: a list that opens under the box, over the form, until you pick one.
  local drop = CreateFrame("Frame", nil, side)
  drop:SetPoint("TOPLEFT", 8, -(W.PANEL_TOP + 46))
  drop:SetPoint("TOPRIGHT", -8, -(W.PANEL_TOP + 46))
  drop:SetHeight(8 * 22 + 34)
  drop:SetFrameLevel(side:GetFrameLevel() + 20)
  drop:SetScript("OnShow", function(self)
    self:SetFrameLevel(side:GetFrameLevel() + 20) -- over the chart, also after the screen moved window
  end)
  drop:EnableMouse(true)
  W.Skin(drop, C.raised, C.buttonBorderHover, true)
  drop.Count = W.Caption(drop, "")
  drop.Count:SetPoint("TOPLEFT", 10, -8)
  drop.Close = W.LinkButton(drop, L["ALERT_RESULTS_CLOSE"], function()
    drop:Hide()
  end)
  drop.Close:SetPoint("TOPRIGHT", -6, -4)
  drop:Hide()
  frame.Drop = drop
  frame.Results = W.ScrollList(drop, 22, 8, function(row)
    row.Icon = row:CreateTexture(nil, "ARTWORK")
    row.Icon:SetSize(18, 18)
    row.Icon:SetPoint("LEFT", 2, 0)
    row.Name = W.ItemText(row, "GameFontHighlightSmall")
    row.Name:SetPoint("LEFT", row.Icon, "RIGHT", 6, 0)
    row.Name:SetPoint("RIGHT", row, "RIGHT", -84, 0)
    row.Name:SetJustifyH("LEFT")
    row.Name:SetWordWrap(false)
    row.Now = W.Text(row, "GameFontHighlightSmall", nil, "RIGHT")
    row.Now:SetPoint("RIGHT", -4, 0)
    row.Now:SetWidth(78)
    row.Now:SetWordWrap(false)
    row:SetScript("OnClick", function(self)
      if self.data then
        Select(self.data.itemID, self.data.itemKey)
      end
    end)
    row:SetScript("OnEnter", function(self)
      if not self.data then
        return
      end
      local median = ns.DB.GetMedian7d(self.data.itemID)
      GameTooltip:SetOwner(self, "ANCHOR_RIGHT")
      W.SetItemTooltip(GameTooltip, self.data.itemID)
      if median then
        GameTooltip:AddLine(" ")
        GameTooltip:AddDoubleLine(L["COL_7D"], F(median), C.muted[1], C.muted[2], C.muted[3], 1, 1, 1)
      end
      GameTooltip:Show()
    end)
    row:SetScript("OnLeave", function()
      GameTooltip:Hide()
    end)
  end, function(row, data)
    local name, icon, quality = NameIcon(data.itemID, data.itemKey)
    row.Icon:SetTexture(icon or 134400)
    row.Name:SetText(name)
    row.Name:SetTextColor(W.QualityColor(quality))
    local now = ns.DB.GetLatest(data.itemID)
    row.Now:SetText(now and ns.Util.FormatMoneyShort(now) or (W.Hex(C.muted) .. DASH .. "|r"))
  end)
  frame.Results:SetPoint("TOPLEFT", drop, "TOPLEFT", 6, -26)
  frame.Results:SetPoint("BOTTOMRIGHT", drop, "BOTTOMRIGHT", -4, 6)
end

function Tab.Create(parent)
  frame = CreateFrame("Frame", nil, parent)
  Tab.frame = frame
  local C = W.COLORS

  -- On top: the number cards, and alerts from a list on the right.
  local band = CreateFrame("Frame", nil, frame)
  ns.Tabs.AnchorTopLeft(band, 0, 0)
  band:SetPoint("TOPRIGHT", 0, 0)
  band:SetHeight(56)
  frame.Band = band
  local cards = {}
  cards.active = W.KPI(band, L["ALERT_KPI_ACTIVE"], 160, 56)
  cards.hit = W.KPI(band, L["ALERT_KPI_AT_TARGET"], 160, 56)
  cards.fired = W.KPI(band, L["ALERT_KPI_TRIGGERED"], 160, 56)
  frame.Cards = cards
  cards.active:SetPoint("TOPLEFT", 0, 0)
  cards.hit:SetPoint("LEFT", cards.active, "RIGHT", 8, 0)
  cards.fired:SetPoint("LEFT", cards.hit, "RIGHT", 8, 0)
  cards.fired:EnableMouse(true)
  W.Tooltip(cards.fired, L["ALERT_KPI_TRIGGERED"], L["ALERT_KPI_TRIGGERED_TIP"])
  cards.hit:EnableMouse(true)
  W.Tooltip(cards.hit, L["ALERT_KPI_AT_TARGET"], L["ALERT_KPI_AT_TARGET_TIP"])
  -- One alert for every item of a list: at its target price, else 10% under its usual price.
  frame.FromList = W.Button(band, L["ALERT_FROM_LIST"], 170, 28, function(self)
    local items = {}
    for _, name in ipairs(ns.Lists.Names()) do
      items[#items + 1] = { label = name, onClick = function()
        local count = Tab.AlertsFromList(name)
        ns.Print(string.format(L["ALERT_FROM_LIST_DONE"], count, name))
        RefreshAlerts()
      end }
    end
    if #items == 0 then
      ns.Print(L["NO_LISTS"])
      return
    end
    W.PopupMenu(self, items)
  end)
  frame.FromList:SetPoint("RIGHT", band, "RIGHT", 0, 0)
  W.DropdownArrow(frame.FromList)
  W.Tooltip(frame.FromList, L["ALERT_FROM_LIST"], L["ALERT_FROM_LIST_TIP"])

  -- Left: my alerts. Right: the form.
  local side = CreateFrame("Frame", nil, frame)
  side:SetPoint("TOPRIGHT", band, "BOTTOMRIGHT", 0, -8)
  side:SetPoint("BOTTOMRIGHT", 0, 0)
  side:SetWidth(300)
  W.Skin(side, C.panel, C.border, true)
  W.PanelTitle(side, L["ALERT_NEW_TITLE"], "")
  local main = CreateFrame("Frame", nil, frame)
  main:SetPoint("TOPLEFT", band, "BOTTOMLEFT", 0, -8)
  main:SetPoint("BOTTOMRIGHT", side, "BOTTOMLEFT", -8, 0)
  W.Skin(main, C.panel, C.border, true)
  -- The promise of the screen, always in sight: alerts tell you, they never buy.
  W.PanelTitle(main, string.format(L["ALERT_MINE_X"], 0), L["ALERT_NEVER_BUY"])
  frame.Main, frame.Side = main, side
  frame.AlertsTitle = main.Title

  BuildAlertsPanel(main)
  BuildForm(side)

  frame:SetScript("OnShow", function()
    RefreshAlerts()
    ShowEditor(true) -- back on the screen: what you typed is still there
  end)
  return frame
end

function Tab.Select(itemID)
  if frame then
    Select(itemID)
  end
end

ns.Events.On("AlertsChanged", function()
  if frame and frame:IsVisible() then
    RefreshAlerts()
    if selected then
      -- Saved or removed: the button and the title follow (the typed value stays).
      ShowEditor(true)
    end
  end
end)

ns.Events.On("ScanFinished", function()
  if frame and frame:IsVisible() then
    RefreshAlerts()
  end
end)