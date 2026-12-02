-- AuctionDetonator: the Goblin Vault. Your money story in and out of the auction house,
-- for all characters, one character, or a few of them.
local _, ns = ...

local Vault = {}
ns.Vault = Vault

local L = ns.L
local W = ns.Widgets
local F = ns.Util.FormatMoney

local RANGES = { 7, 14, 30 } -- the addon keeps 30 days; the Companion, all
local FLOW = {
  { key = "loot", color = { 0.95, 0.78, 0.2 } },
  { key = "vendorIn", color = { 0.4, 0.85, 0.4 } },
  { key = "ahIn", color = { 0.3, 0.7, 1 } },
  { key = "ahOut", color = { 1, 0.35, 0.35 } },
  { key = "vendorOut", color = { 0.95, 0.55, 0.15 } },
}

local frame
local state = { days = 30, view = "flow", selected = nil } -- selected = nil means every character

local function SelectedKeys()
  if not state.selected then
    return nil
  end
  local keys = {}
  for key in pairs(state.selected) do
    keys[#keys + 1] = key
  end
  return keys
end

local function Signed(value)
  if value < 0 then
    return "|cffff4040-" .. F(-value) .. "|r"
  end
  return "|cff40ff40+" .. F(value) .. "|r"
end

---------------------------------------------------------------- the ledger view
-- What LedgerQuery already answers, for the characters and the days picked: the items you bought
-- and sold again, the expenses of each day, and who buys an item the most.

local LEDGER_KINDS = { sold = true, bought = true, expired = true, cancelled = true }

-- Nothing in the whole account's ledger yet (no sale, purchase or expense): the example shows.
local function LedgerIsEmpty()
  if #ns.LedgerQuery.Entries(LEDGER_KINDS, 0) > 0 then
    return false
  end
  return #ns.LedgerQuery.Expenses(0) == 0
end

local function Money(value)
  return value and F(math.floor(value + 0.5)) or "-"
end

local function ShowBuyers(ledger, item)
  local text = ""
  if item then
    local buyers = item.buyers
    if not buyers then
      buyers = ns.LedgerQuery.TopBuyers(item.name, 3, state.days, SelectedKeys())
    end
    local parts = {}
    for _, buyer in ipairs(buyers) do
      parts[#parts + 1] = buyer.name .. " (" .. buyer.qty .. ")"
    end
    if #parts > 0 then
      text = string.format(L["LEDGER_BUYERS"], item.name, table.concat(parts, ", "))
    else
      text = string.format(L["LEDGER_BUYERS_NONE"], item.name)
    end
  end
  ledger.Buyers:SetText(text)
end

local function RefreshLedger(keys)
  local ledger = frame.Ledger
  local sample = LedgerIsEmpty()
  local resale, expenses
  if sample then
    local demo = ns.Demo.Ledger(state.days)
    resale, expenses = demo.resale, demo.expenses
  else
    resale = ns.LedgerQuery.Resale(state.days, keys)
    expenses = ns.LedgerQuery.Expenses(state.days, keys)
  end
  ledger.sample = sample
  ledger.Sample:SetShown(sample)
  local picked
  for _, item in ipairs(resale) do
    if item.name == state.ledgerItem then
      picked = item
    end
  end
  ledger.Resale:SetData(resale, true)
  picked = picked or ledger.Resale.data[1]
  state.ledgerItem = picked and picked.name or nil
  ledger.Resale:Refresh()
  ledger.Expenses:SetData(expenses, true)
  ShowBuyers(ledger, picked)
  local nothing = #resale == 0 and #expenses == 0
  ledger.Empty:SetShown(nothing)
  if nothing then
    ledger.Empty:Set(L["LEDGER_EMPTY_TITLE"], L["LEDGER_EMPTY_BODY"])
  end
  ledger.ResaleNone:SetShown(not nothing and #resale == 0)
  ledger.ExpensesNone:SetShown(not nothing and #expenses == 0)
end

local function Refresh()
  if not frame then
    return
  end
  local keys = SelectedKeys()
  local ledgerView = state.view == "ledger"
  frame.Chart:SetShown(not ledgerView)
  frame.StatsFrame:SetShown(not ledgerView)
  frame.Ledger:SetShown(ledgerView)
  if ledgerView then
    frame.SampleBanner:Hide()
    RefreshLedger(keys)
    return
  end
  if state.view == "worth" then
    ns.Worth.Snapshot()
  end
  local data = ns.Finance.Series(keys, state.days)
  local sample = not data.hasData
  if sample then
    data = ns.Demo.Finance(state.days)
  end

  local series = {}
  if state.view == "flow" then
    for _, s in ipairs(FLOW) do
      series[#series + 1] = { key = s.key, label = L["FIN_" .. string.upper(s.key)], color = s.color,
        values = data.kinds[s.key] }
    end
  elseif state.view == "net" then
    series[1] = { key = "net", label = L["FIN_NET_DAY"], color = { 0.75, 0.5, 1 }, values = data.net }
    series[2] = { key = "cumulative", label = L["FIN_CUMULATIVE"], color = { 1, 0.78, 0.1 }, values = data.cumulative }
  else
    -- Net worth: gold, items (bags and banks) and auctions, and the sum.
    local worth = ns.Worth.Series(keys, state.days)
    series[1] = { key = "total", label = L["WORTH_TOTAL"], color = { 1, 0.78, 0.1 }, values = worth.total }
    series[2] = { key = "gold", label = L["WORTH_GOLD"], color = { 0.95, 0.9, 0.5 }, values = worth.gold }
    series[3] = { key = "items", label = L["WORTH_ITEMS"], color = { 0.4, 0.85, 1 }, values = worth.items }
    series[4] = { key = "auctions", label = L["WORTH_AUCTIONS"], color = { 0.4, 1, 0.4 }, values = worth.auctions }
    data = { days = worth.days }
    sample = false
  end
  frame.Chart:SetData({ days = data.days, series = series }, sample)
  frame.SampleBanner:SetShown(sample)

  -- Totals and growth.
  local stats
  if sample then
    stats = { totals = {}, net = 0, best = 0 }
    for kind, values in pairs(data.kinds) do
      local sum = 0
      for _, v in ipairs(values) do
        sum = sum + v
      end
      stats.totals[kind] = sum
    end
    for i, v in ipairs(data.net) do
      stats.net = stats.net + v
      if v > stats.best then
        stats.best, stats.bestDay = v, data.days[i]
      end
    end
    stats.perDay = math.floor(stats.net / state.days)
    stats.growth = 0.38
  else
    stats = ns.Finance.Stats(keys, state.days)
  end
  local t = stats.totals
  local s = frame.Stats
  s.Loot:SetText(F(t.loot or 0))
  s.VendorIn:SetText(F(t.vendorIn or 0))
  s.AhIn:SetText(F(t.ahIn or 0))
  s.AhOut:SetText(F(t.ahOut or 0))
  s.VendorOut:SetText(F(t.vendorOut or 0))
  local other = (t.questIn or 0) + (t.mailIn or 0) + (t.otherIn or 0) - (t.mailOut or 0) - (t.otherOut or 0)
  s.Other:SetText(Signed(other))
  s.Net:SetText(Signed(stats.net))
  s.PerDay:SetText(Signed(stats.perDay or 0))
  if stats.growth then
    local pct = math.floor(stats.growth * 100 + 0.5)
    s.Growth:SetText((pct >= 0 and "|cff40ff40+" or "|cffff4040") .. pct .. "%|r")
  else
    s.Growth:SetText("-")
  end
  s.Best:SetText(stats.bestDay and (date("%d/%m", stats.bestDay * 86400 + 43200) .. "  " .. F(stats.best)) or "-")
  local worth = ns.Worth.Now(keys)
  s.Worth:SetText(F(worth.total) .. "  |cffaaaaaa(" .. string.format(L["WORTH_PARTS"], F(worth.gold), F(worth.items),
    F(worth.auctions)) .. ")|r")

  -- The Sniper's own report: real profit (sold - paid) and what is still in the bags.
  local sniper = ns.SniperBook.Stats(keys)
  if sniper.spent > 0 then
    s.SniperProfit:SetText(Signed(sniper.profit) .. "  |cffaaaaaa(" .. string.format(L["SNIPER_BOOK_SOLD"], sniper.units) .. ")|r")
    s.SniperStock:SetText(sniper.stock > 0 and (sniper.stock .. "x  " .. F(sniper.stockValue)) or "-")
  else
    s.SniperProfit:SetText("-")
    s.SniperStock:SetText("-")
  end
end

local function RefreshChars()
  local rows = { { all = true } }
  for _, record in ipairs(ns.Account.All()) do
    rows[#rows + 1] = { record = record }
  end
  frame.Chars:SetData(rows, true)
end

local function StatLine(parent, label, x, y)
  local name = W.Text(parent, "GameFontNormalSmall", label)
  name:SetPoint("TOPLEFT", x, y)
  local value = W.Text(parent, "GameFontHighlight")
  value:SetPoint("TOPLEFT", x, y - 14)
  return value
end

-- A column header: one caption per column (W.AutoColumns and W.SortColumns find them in this order).
local function Header(parent, titles)
  local header = CreateFrame("Frame", nil, parent)
  header:SetHeight(16)
  for _, title in ipairs(titles) do
    W.Caption(header, title):SetPoint("LEFT", 0, 0)
  end
  return header
end

local function Cells(row, keys, nameTemplate)
  for i, key in ipairs(keys) do
    local cell = i == 1 and nameTemplate and W.ItemText(row, nameTemplate) or W.Text(row, "GameFontHighlightSmall",
      nil, i > 1 and "RIGHT" or "LEFT")
    cell:SetPoint("LEFT", 0, 0)
    row[key] = cell
  end
end

local RESALE_KEYS = { "Name", "Buy", "Sell", "Units", "Profit", "Rate" }
local EXPENSE_KEYS = { "Day", "Char", "NPC", "AH", "Mail", "Other", "Lost", "Total" }

local function BuildLedger()
  local C = W.COLORS
  local ledger = CreateFrame("Frame", nil, frame)
  ledger:SetPoint("TOPLEFT", 200, -66)
  ledger:SetPoint("BOTTOMRIGHT", -16, 14)
  ledger:Hide()
  frame.Ledger = ledger

  -- Bought and sold again.
  local resaleTitle = W.Text(ledger, "GameFontNormal", L["LEDGER_RESALE"])
  resaleTitle:SetPoint("TOPLEFT", 0, 0)
  local resaleHeader = Header(ledger, { L["COL_ITEM"], L["LEDGER_COL_BUY"], L["LEDGER_COL_SELL"],
    L["LEDGER_COL_UNITS"], L["COL_PROFIT"], L["LEDGER_COL_RATE"] })
  resaleHeader:SetPoint("TOPLEFT", resaleTitle, "BOTTOMLEFT", 0, -6)
  resaleHeader:SetPoint("RIGHT", ledger, "RIGHT", -12, 0)
  ledger.ResaleHeader = resaleHeader
  ledger.Resale = W.ScrollList(ledger, 20, 9, function(row)
    row.Icon = row:CreateTexture(nil, "ARTWORK")
    row.Icon:SetSize(16, 16)
    row.Icon:SetPoint("LEFT", 2, 0)
    Cells(row, RESALE_KEYS, "GameFontHighlightSmall")
    row.Name:SetPoint("LEFT", 22, 0)
    row.Selected = row:CreateTexture(nil, "BACKGROUND")
    row.Selected:SetAllPoints()
    row.Selected:SetColorTexture(C.accent[1], C.accent[2], C.accent[3], 0.18)
    row:SetScript("OnClick", function(self)
      if self.data then
        state.ledgerItem = self.data.name
        ledger.Resale:Refresh()
        ShowBuyers(ledger, self.data)
      end
    end)
  end, function(row, item)
    row.Icon:SetTexture(item.id and ns.Compat.ItemIcon(item.id) or 134400)
    row.Name:SetText(item.name or "?")
    row.Buy:SetText(Money(item.avgBuy))
    row.Sell:SetText(Money(item.avgSell))
    row.Units:SetText(tostring(item.sold or 0))
    row.Profit:SetText(Signed(item.profit or 0))
    row.Rate:SetText(math.floor((item.rate or 0) * 100 + 0.5) .. "%")
    row.Selected:SetShown(item.name == state.ledgerItem)
  end)
  ledger.Resale:SetPoint("TOPLEFT", resaleHeader, "BOTTOMLEFT", 0, -4)
  ledger.Resale:SetPoint("RIGHT", ledger, "RIGHT", 0, 0)
  ledger.Resale:SetHeight(9 * 20)
  W.AutoColumns(ledger.Resale, resaleHeader, RESALE_KEYS, { offset = 22 })
  W.SortColumns(ledger.Resale, resaleHeader, RESALE_KEYS, {
    id = "vaultResale",
    values = {
      Name = function(item) return W.SortText(item.name) end,
      Buy = function(item) return item.avgBuy end,
      Sell = function(item) return item.avgSell end,
      Units = function(item) return item.sold end,
      Profit = function(item) return item.profit end,
      Rate = function(item) return item.rate end,
    },
    desc = { Units = true, Profit = true, Rate = true },
  })
  ledger.ResaleNone = W.Text(ledger, "GameFontDisableSmall", L["LEDGER_RESALE_NONE"], "CENTER")
  ledger.ResaleNone:SetPoint("CENTER", ledger.Resale, "CENTER")

  -- Who buys the item picked the most.
  ledger.Buyers = W.Text(ledger, "GameFontHighlightSmall")
  ledger.Buyers:SetPoint("TOPLEFT", ledger.Resale, "BOTTOMLEFT", 0, -6)
  ledger.Buyers:SetPoint("RIGHT", ledger, "RIGHT", 0, 0)
  ledger.Buyers:SetWordWrap(false)

  -- Expenses by day.
  local expensesTitle = W.Text(ledger, "GameFontNormal", L["LEDGER_EXPENSES"])
  expensesTitle:SetPoint("TOPLEFT", ledger.Buyers, "BOTTOMLEFT", 0, -12)
  local expensesHeader = Header(ledger, { L["LEDGER_COL_DAY"], L["LEDGER_COL_CHAR"], L["LEDGER_COL_NPC"],
    L["LEDGER_COL_AH"], L["LEDGER_COL_MAIL"], L["LEDGER_COL_OTHER"], L["LEDGER_COL_LOST"], L["LEDGER_COL_TOTAL"] })
  expensesHeader:SetPoint("TOPLEFT", expensesTitle, "BOTTOMLEFT", 0, -6)
  expensesHeader:SetPoint("RIGHT", ledger, "RIGHT", -12, 0)
  ledger.ExpensesHeader = expensesHeader
  ledger.Expenses = W.ScrollList(ledger, 20, 7, function(row)
    Cells(row, EXPENSE_KEYS)
    row.Day:SetPoint("LEFT", 2, 0)
  end, function(row, data)
    row.Day:SetText(date("%d/%m", (data.day or 0) * 86400 + 43200))
    local record = data.record
    row.Char:SetText(record and (ns.Account.ClassColor(record) .. (record.name or "?") .. "|r") or "?")
    row.NPC:SetText(Money(data.vendor))
    row.AH:SetText(Money(data.ah))
    row.Mail:SetText(Money(data.mail))
    row.Other:SetText(Money(data.other))
    row.Lost:SetText(Money(data.lost))
    row.Total:SetText(Money(data.total))
  end)
  ledger.Expenses:SetPoint("TOPLEFT", expensesHeader, "BOTTOMLEFT", 0, -4)
  ledger.Expenses:SetPoint("RIGHT", ledger, "RIGHT", 0, 0)
  ledger.Expenses:SetHeight(7 * 20)
  W.AutoColumns(ledger.Expenses, expensesHeader, EXPENSE_KEYS, { offset = 2 })
  W.SortColumns(ledger.Expenses, expensesHeader, EXPENSE_KEYS, {
    id = "vaultExpenses",
    values = {
      Day = function(data) return data.day end,
      Char = function(data) return W.SortText(data.record and data.record.name) end,
      NPC = function(data) return data.vendor end,
      AH = function(data) return data.ah end,
      Mail = function(data) return data.mail end,
      Other = function(data) return data.other end,
      Lost = function(data) return data.lost end,
      Total = function(data) return data.total end,
    },
    desc = { Day = true, NPC = true, AH = true, Mail = true, Other = true, Lost = true, Total = true },
  })
  ledger.ExpensesNone = W.Text(ledger, "GameFontDisableSmall", L["LEDGER_EXPENSES_NONE"], "CENTER")
  ledger.ExpensesNone:SetPoint("CENTER", ledger.Expenses, "CENTER")

  ledger.Sample = W.Text(ledger, "GameFontNormalSmall", L["LEDGER_SAMPLE"], "CENTER")
  ledger.Sample:SetPoint("BOTTOMLEFT", 0, 0)
  ledger.Sample:SetPoint("BOTTOMRIGHT", 0, 0)
  ledger.Sample:SetTextColor(1, 0.6, 0.05)

  -- Nothing for these characters and days: what fills the ledger, and what to try.
  ledger.Empty = W.EmptyState(ledger, 420)
  ledger.Empty:SetPoint("CENTER", 0, 20)
  ledger.Empty:SetFrameLevel(ledger:GetFrameLevel() + 10)
  ledger.Empty:Hide()
end

-- Feature Toggle: the ledger view can be turned off apart from the Vault.
local function ApplyLedgerFeature()
  local on = ns.Features.IsOn("vaultLedger")
  local segments = frame.View.segments
  segments[4]:SetShown(on)
  local width = segments[1]:GetWidth() or 100
  frame.View:SetWidth(width * (on and 4 or 3) + 4)
  if not on and state.view == "ledger" then
    state.view = "flow"
  end
  frame.View:SetValue(state.view)
end

local function Build()
  frame = W.Window("AuctionDetonatorVault", L["VAULT_TITLE"])
  frame:SetSize(840, 560) -- room for the four views and the days, side by side
  frame:SetPoint("CENTER")
  frame:SetFrameStrata("HIGH")
  frame:SetToplevel(true)
  frame:EnableMouse(true)
  frame:SetMovable(true)
  frame:RegisterForDrag("LeftButton")
  frame:SetScript("OnDragStart", frame.StartMoving)
  frame:SetScript("OnDragStop", frame.StopMovingOrSizing)
  frame:Hide()
  W.CloseOnEscape("AuctionDetonatorVault")

  ns.Chrome.AddCornerButtons(frame, frame.CloseButton)

  -- Characters.
  local charsLabel = W.Text(frame, "GameFontNormal", L["VAULT_CHARS"])
  charsLabel:SetPoint("TOPLEFT", 16, -34)
  frame.Chars = W.ScrollList(frame, 22, 18, function(row)
    row.Check = CreateFrame("CheckButton", nil, row, "UICheckButtonTemplate")
    row.Check:SetSize(20, 20)
    row.Check:SetPoint("LEFT", 0, 0)
    row.Name = W.Text(row, "GameFontHighlightSmall")
    row.Name:SetPoint("LEFT", row.Check, "RIGHT", 2, 0)
    row.Check:SetScript("OnClick", function(self)
      local data = self:GetParent().data
      if data.all then
        state.selected = nil
      else
        state.selected = state.selected or {}
        if self:GetChecked() then
          state.selected[data.record.key] = true
        else
          state.selected[data.record.key] = nil
          if next(state.selected) == nil then
            state.selected = nil
          end
        end
      end
      frame.Chars:Refresh()
      Refresh()
    end)
  end, function(row, data)
    if data.all then
      row.Name:SetText(L["VAULT_ALL_CHARS"])
      row.Check:SetChecked(state.selected == nil)
    else
      local record = data.record
      row.Name:SetText(ns.Account.ClassColor(record) .. (record.name or "?") .. "|r")
      row.Check:SetChecked(state.selected ~= nil and state.selected[record.key] == true)
    end
  end)
  frame.Chars:SetPoint("TOPLEFT", charsLabel, "BOTTOMLEFT", 0, -6)
  frame.Chars:SetSize(170, 18 * 22)

  -- View and range (the small pills: four views and the days fit side by side in every language).
  frame.View = W.Segmented(frame, 96, {
    { value = "flow", label = L["VAULT_VIEW_FLOW"] },
    { value = "net", label = L["VAULT_VIEW_NET"] },
    { value = "worth", label = L["VAULT_VIEW_WORTH"] },
    { value = "ledger", label = L["VAULT_VIEW_LEDGER"] },
  }, function(value)
    state.view = value
    Refresh()
  end, true)
  frame.View:SetPoint("TOPLEFT", 200, -32)
  local rangeOptions = {}
  for _, days in ipairs(RANGES) do
    rangeOptions[#rangeOptions + 1] = { value = days, label = string.format(L["RANGE_DAYS"], days) }
  end
  frame.Range = W.Segmented(frame, 48, rangeOptions, function(value)
    state.days = value
    Refresh()
  end, true)
  frame.Range:SetPoint("TOPRIGHT", -16, -32)

  frame.Chart = ns.LineChart.Create(frame, 580, 260)
  frame.Chart:SetPoint("TOPLEFT", 200, -62)
  frame.Chart:SetPoint("RIGHT", frame, "RIGHT", -16, 0) -- the whole width of the window

  frame.SampleBanner = W.Text(frame, "GameFontNormalSmall", L["VAULT_SAMPLE"], "CENTER")
  frame.SampleBanner:SetPoint("TOPLEFT", frame.Chart, "BOTTOMLEFT", 0, -4)
  frame.SampleBanner:SetPoint("TOPRIGHT", frame.Chart, "BOTTOMRIGHT", 0, -4)
  frame.SampleBanner:SetTextColor(1, 0.6, 0.05)

  local stats = CreateFrame("Frame", nil, frame)
  stats:SetPoint("TOPLEFT", frame.Chart, "BOTTOMLEFT", 0, -22)
  stats:SetSize(580, 150)
  frame.StatsFrame = stats
  frame.Stats = {
    Loot = StatLine(stats, L["FIN_LOOT"], 0, 0),
    VendorIn = StatLine(stats, L["FIN_VENDORIN"], 150, 0),
    AhIn = StatLine(stats, L["FIN_AHIN"], 300, 0),
    AhOut = StatLine(stats, L["FIN_AHOUT"], 450, 0),
    VendorOut = StatLine(stats, L["FIN_VENDOROUT"], 0, -40),
    Other = StatLine(stats, L["FIN_OTHER"], 150, -40),
    Net = StatLine(stats, L["FIN_NET"], 300, -40),
    PerDay = StatLine(stats, L["FIN_PER_DAY"], 450, -40),
    Growth = StatLine(stats, L["FIN_GROWTH"], 0, -80),
    Best = StatLine(stats, L["FIN_BEST_DAY"], 150, -80),
    SniperProfit = StatLine(stats, L["SNIPER_BOOK_PROFIT"], 300, -80),
    SniperStock = StatLine(stats, L["SNIPER_BOOK_STOCK"], 450, -80),
    Worth = StatLine(stats, L["WORTH_TITLE"], 0, -120),
  }

  BuildLedger()

  frame:HookScript("OnShow", function()
    ApplyLedgerFeature()
    frame.Range:SetValue(state.days)
    RefreshChars()
    Refresh()
  end)
end

function Vault.Toggle()
  if not ns.Features.IsOn("vault") then
    ns.Features.SayOff("vault")
    return
  end
  if not frame then
    Build()
  end
  frame:SetShown(not frame:IsShown())
end

function Vault.Show()
  if not ns.Features.IsOn("vault") then
    return
  end
  if not frame then
    Build()
  end
  frame:Show()
end

function Vault.GetFrame()
  return frame
end

ns.Events.On("SniperBookChanged", function()
  if frame and frame:IsShown() then
    Refresh()
  end
end)
ns.Events.On("LedgerChanged", function()
  if frame and frame:IsShown() and state.view == "ledger" then
    Refresh()
  end
end)
ns.Events.On("FeatureChanged", function(id, on)
  if id == "vault" and not on and frame then
    frame:Hide()
  elseif id == "vaultLedger" and frame then
    ApplyLedgerFeature()
    if frame:IsShown() then
      Refresh()
    end
  end
end)
