-- Auction Detonator: the Gold Farm Tracker window (17/11/2026, the owner's request; the history on
-- 19/11/2026). A right click on the minimap button opens it (Shift + right click: the menu); /adeto farm
-- too. On top: the state, the time and the buttons (Pause / Resume, End, Reset); then four cards (gold
-- an hour, total, gold looted, items). Then two pages: Session (every item of the session going on,
-- or of the last one, each at the best of the auction house and a vendor) and History (every finished
-- session: where, when, how long, the total and the gold an hour). Data/FarmTracker.lua counts. The
-- "-" button folds it to the top part, to keep it on the screen while farming. It stays open with
-- Esc (a farming window), and a /reload brings it back when it was open.
local _, ns = ...

local View = {}
ns.FarmWindow = View

local L = ns.L
local W = ns.Widgets
local F = ns.Util.FormatMoney
local Farm = ns.FarmTracker

local WIDTH, FULL_HEIGHT, COMPACT_HEIGHT = 560, 510, 132
local ROW, ROWS = 22, 12
local KEYS = { "Name", "Qty", "Best", "Value" }
local HISTORY_KEYS = { "Zone", "When", "Time", "Total", "Hour" }
local ZONE_KEYS = { "Zone", "Sessions", "Time", "Total", "Hour" }
-- The valuable loot notice: off, or a drop worth this much or more (copper).
local ALERTS = { 0, 10000, 50000, 200000, 1000000 }

local frame
local ticker
local waiting = {} -- itemID -> true: rows that wait for the item's name and icon

-- 3725 -> "1:02:05", 65 -> "1:05".
function View.Clock(seconds)
  seconds = math.max(0, math.floor(seconds or 0))
  local h, m, s = math.floor(seconds / 3600), math.floor(seconds / 60) % 60, seconds % 60
  if h > 0 then
    return string.format("%d:%02d:%02d", h, m, s)
  end
  return string.format("%d:%02d", m, s)
end

local STATE_CHIP = {
  running = { "FARM_STATE_RUNNING", "ok" },
  waiting = { "FARM_STATE_WAITING", "neutral" },
  paused = { "FARM_STATE_PAUSED", "warn" },
}

local function NameOf(itemID)
  local basics = ns.Compat.GetItemBasics(itemID)
  if not basics then
    waiting[itemID] = true
  end
  return ns.Search.NameOf(itemID) or (basics and basics.name) or ("item:" .. itemID), basics
end

local function ZoneText(zone, inside)
  zone = zone or "?"
  return inside and (zone .. " " .. W.Hex(W.COLORS.muted) .. L["FARM_INSIDE"] .. "|r") or zone
end

-- The top part: the state, the time, the cards. Every second while a session goes on.
local function RefreshTop(summary)
  if not frame then
    return
  end
  summary = summary or Farm.Summary()
  local chip = STATE_CHIP[summary.state] or STATE_CHIP.waiting
  frame.State:Set(L[chip[1]], chip[2])
  -- The stopwatch, always there (21/11/2026, Jamil: "there is no stopwatch": it showed only with a
  -- session going on). Going on: bright, a second at a time. Paused: stopped where it was, in the
  -- color of the Paused chip. Else dimmed: how long the last session took, or 0:00 while it waits for
  -- the first loot.
  local C = W.COLORS
  local clock = summary.live and (summary.state == "paused" and C.warning or C.text) or C.muted
  frame.Time:SetText(View.Clock(summary.elapsed))
  frame.Time:SetTextColor(clock[1], clock[2], clock[3])
  frame.Toggle:SetText(summary.state == "paused" and L["FARM_RESUME"] or L["FARM_PAUSE"])
  frame.End:SetEnabled(summary.live == true)
  -- Reset whenever the page has something to clear: a session going on, or the last one shown.
  frame.Reset:SetEnabled(summary.live == true or summary.start ~= nil)
  frame.PerHour:SetValue(summary.perHour > 0 and F(summary.perHour) or "-", summary.perHour > 0 and C.accent or nil)
  frame.Total:SetValue(F(summary.total))
  frame.Money:SetValue(F(summary.money))
  frame.Items:SetValue(F(summary.items))
  -- The dungeons entered in the last hour (the game allows 5).
  local inst = Farm.Instances()
  frame.Inst:SetShown(inst.count > 0)
  if inst.count > 0 then
    local kind = inst.count >= inst.limit and "bad" or (inst.count == inst.limit - 1 and "warn" or "neutral")
    frame.Inst:Set(string.format(L["FARM_INSTANCES"], inst.count, inst.limit), kind)
  end
  -- Which session the page shows: the one going on, or the last one.
  local parked = Farm.Record().parked and ("  " .. W.Hex(W.COLORS.muted) .. L["FARM_PARKED"] .. "|r") or ""
  if summary.live then
    frame.Where:SetText(string.format(L["FARM_WHERE_NOW"], ZoneText(summary.zone, summary.inside),
      date("%H:%M", summary.start)) .. parked)
  elseif summary.start then
    frame.Where:SetText(string.format(L["FARM_WHERE_LAST"], ZoneText(summary.zone, summary.inside),
      date("%d/%m %H:%M", summary.start), View.Clock(summary.elapsed)))
  elseif parked ~= "" or summary.state == "paused" then
    frame.Where:SetText(parked)
  else
    -- Nothing on the page (a reset, or nothing farmed yet): when the clock starts.
    frame.Where:SetText(W.Hex(W.COLORS.muted) .. L["FARM_WHERE_WAITING"] .. "|r")
  end
end

local function InstancesTip()
  local inst = Farm.Instances()
  GameTooltip:AddLine(L["FARM_INSTANCES_TIP"], nil, nil, nil, true)
  for _, entry in ipairs(inst.entries) do
    GameTooltip:AddDoubleLine(entry.name or "?", date("%H:%M", entry.t), 1, 1, 1, 0.7, 0.7, 0.7)
  end
  if inst.nextFree then
    GameTooltip:AddLine(string.format(L["FARM_INSTANCES_NEXT"], date("%H:%M", inst.nextFree)), 1, 0.3, 0.3)
  end
  return nil
end

local function RefreshSession(summary)
  local rows = {}
  for _, row in ipairs(summary.rows) do
    local name, basics = NameOf(row.itemID)
    rows[#rows + 1] = {
      itemID = row.itemID, name = name, count = row.count, value = row.value, unit = row.unit, kind = row.kind,
      ah = row.ah or 0, vendor = row.vendor or 0, icon = basics and basics.icon or ns.Compat.ItemIcon(row.itemID) or 134400,
      quality = basics and basics.quality or 1,
    }
  end
  frame.List:SetData(rows)
  local count = string.format(L["FARM_COUNT"], #rows, summary.units)
  if summary.more then
    count = count .. "  " .. string.format(L["FARM_MORE"], F(summary.more))
  end
  frame.Count:SetText(count)
  frame.Empty:SetShown(#rows == 0)
  if #rows == 0 then
    if summary.state == "paused" then
      frame.Empty:Set(L["FARM_EMPTY_PAUSED_TITLE"], L["FARM_EMPTY_PAUSED_BODY"], L["FARM_RESUME"], function()
        Farm.Resume()
      end)
    elseif summary.live then
      frame.Empty:Set(L["FARM_EMPTY_RUNNING_TITLE"], L["FARM_EMPTY_RUNNING_BODY"])
    else
      frame.Empty:Set(L["FARM_EMPTY_TITLE"], L["FARM_EMPTY_BODY"])
    end
  end
end

local function RefreshHistory()
  local rows = {}
  for index, entry in ipairs(Farm.History()) do
    local s = Farm.EntrySummary(entry)
    rows[#rows + 1] = { index = index, entry = entry, zone = s.zone or "?", inside = s.inside, start = s.start,
      elapsed = s.elapsed, total = s.total, perHour = s.perHour, summary = s }
  end
  frame.HistoryList:SetData(rows)
  frame.HistoryEmpty:SetShown(#rows == 0)
  local week, all = Farm.Totals(7), Farm.Totals()
  frame.HistoryCount:SetText(string.format(L["FARM_TOTALS"], L["FARM_7D"], week.sessions, View.Clock(week.seconds),
    F(week.total), week.perHour > 0 and F(week.perHour) or "-"))
  frame.HistoryAll:SetText(string.format(L["FARM_TOTALS"], L["FARM_ALL"], all.sessions, View.Clock(all.seconds),
    F(all.total), all.perHour > 0 and F(all.perHour) or "-"))
end

local function RefreshZones()
  local rows = {}
  for _, zone in ipairs(Farm.Zones()) do
    rows[#rows + 1] = zone
  end
  frame.ZoneList:SetData(rows)
  frame.ZonesEmpty:SetShown(#rows == 0)
  frame.ZonesCount:SetText(string.format(L["FARM_ZONES_COUNT"], #rows))
end

local function Refresh()
  if not (frame and frame:IsShown()) then
    return
  end
  local summary = Farm.Summary()
  RefreshTop(summary)
  if frame.compact then
    return
  end
  local page = frame.Page:GetValue()
  frame.SessionPane:SetShown(page == "session")
  frame.HistoryPane:SetShown(page == "history")
  frame.ZonesPane:SetShown(page == "zones")
  if page == "history" then
    RefreshHistory()
  elseif page == "zones" then
    RefreshZones()
  else
    RefreshSession(summary)
  end
end
View.Refresh = Refresh

-- The clock goes on by itself only while the window shows and a session goes on.
local function UpdateTicker()
  local want = frame and frame:IsShown() and Farm.IsRunning()
  if want and not ticker and C_Timer and C_Timer.NewTicker then
    ticker = C_Timer.NewTicker(1, function()
      if Farm.IsRunning() then
        RefreshTop()
      else
        Refresh() -- the session just ended (5 minutes without loot)
        UpdateTicker()
      end
    end)
  elseif not want and ticker then
    ticker:Cancel()
    ticker = nil
  end
end

local function SetCompact(compact)
  frame.compact = compact == true
  ns.Config.Set("farmCompact", frame.compact)
  frame:SetHeight(frame.compact and COMPACT_HEIGHT or FULL_HEIGHT)
  frame.Body:SetShown(not frame.compact)
  frame.Fold:SetText(frame.compact and "+" or "-")
  Refresh()
end

local function BuildTop()
  frame.State = W.Chip(frame, "", "neutral", 20)
  frame.State.minWidth = 76
  frame.State:SetPoint("TOPLEFT", 12, -36)
  frame.Time = ns.Widgets.Readable(frame:CreateFontString(nil, "OVERLAY", W.SizedFont("GameFontHighlightLarge", 18, true)))
  frame.Time:SetPoint("LEFT", frame.State, "RIGHT", 10, 0)

  -- Reset: a session going on is thrown away, so it asks first. With none going on it only clears
  -- the page (the last session stays in the history): nothing is lost, no question.
  frame.Reset = W.FlatButton(frame, L["FARM_RESET"], 78, 24, function()
    if Farm.Current() then
      ns.Dialogs.Confirm(L["FARM_RESET_ASK"], function()
        Farm.Reset()
      end)
    else
      Farm.Reset()
    end
  end)
  frame.Reset:SetPoint("TOPRIGHT", -12, -34)
  W.Tooltip(frame.Reset, L["FARM_RESET"], L["FARM_RESET_TIP"])
  frame.End = W.FlatButton(frame, L["FARM_END"], 78, 24, function()
    Farm.End()
  end)
  frame.End:SetPoint("RIGHT", frame.Reset, "LEFT", -6, 0)
  W.Tooltip(frame.End, L["FARM_END"], L["FARM_END_TIP"])
  frame.Toggle = W.FlatButton(frame, L["FARM_PAUSE"], 96, 24, function()
    Farm.Toggle()
  end, "primary")
  frame.Toggle:SetPoint("RIGHT", frame.End, "LEFT", -6, 0)
  W.Tooltip(frame.Toggle, function()
    return Farm.IsPaused() and L["FARM_RESUME"] or L["FARM_PAUSE"]
  end, function()
    return Farm.IsPaused() and L["FARM_RESUME_TIP"] or L["FARM_PAUSE_TIP"]
  end)
  frame.Inst = W.Chip(frame, "", "neutral", 20)
  frame.Inst:SetPoint("RIGHT", frame.Toggle, "LEFT", -10, 0)
  frame.Inst:EnableMouse(true)
  W.Tooltip(frame.Inst, L["FARM_INSTANCES_TITLE"], InstancesTip)
  frame.Inst:Hide()

  local gap = 8
  local width = math.floor((WIDTH - 24 - gap * 3) / 4)
  frame.PerHour = W.KPI(frame, L["FARM_PER_HOUR"], width, 52)
  frame.PerHour:SetPoint("TOPLEFT", 12, -68)
  W.Tooltip(frame.PerHour, L["FARM_PER_HOUR"], L["FARM_PER_HOUR_TIP"])
  frame.Total = W.KPI(frame, L["FARM_TOTAL"], width, 52)
  frame.Total:SetPoint("LEFT", frame.PerHour, "RIGHT", gap, 0)
  frame.Money = W.KPI(frame, L["FARM_MONEY"], width, 52)
  frame.Money:SetPoint("LEFT", frame.Total, "RIGHT", gap, 0)
  W.Tooltip(frame.Money, L["FARM_MONEY"], L["FARM_MONEY_TIP"])
  frame.Items = W.KPI(frame, L["FARM_ITEMS"], width, 52)
  frame.Items:SetPoint("LEFT", frame.Money, "RIGHT", gap, 0)
  W.Tooltip(frame.Items, L["FARM_ITEMS"], L["FARM_ITEMS_TIP"])
  for _, card in ipairs({ frame.PerHour, frame.Total, frame.Money, frame.Items }) do
    card:EnableMouse(true)
  end
end

-- Session: the items of the session going on (or of the last one).
local function BuildSession(body)
  local C = W.COLORS
  local pane = CreateFrame("Frame", nil, body)
  pane:SetPoint("TOPLEFT", 0, -34)
  pane:SetPoint("BOTTOMRIGHT", 0, 0)
  frame.SessionPane = pane

  local header = CreateFrame("Frame", nil, pane)
  header:SetPoint("TOPLEFT", 12, 0)
  header:SetPoint("RIGHT", pane, "RIGHT", -28, 0)
  header:SetHeight(16)
  W.Caption(header, L["COL_ITEM"]):SetPoint("LEFT", 0, 0)
  W.Caption(header, L["COL_QTY"]):SetPoint("LEFT", 0, 0)
  W.Caption(header, L["FARM_COL_BEST"]):SetPoint("LEFT", 0, 0)
  W.Caption(header, L["FARM_COL_VALUE"]):SetPoint("LEFT", 0, 0)
  frame.Header = header

  frame.List = W.ScrollList(pane, ROW, ROWS, function(row)
    row.Icon = row:CreateTexture(nil, "ARTWORK")
    row.Icon:SetSize(18, 18)
    row.Icon:SetPoint("LEFT", 2, 0)
    row.Name = W.ItemText(row, "GameFontHighlightSmall")
    row.Name:SetPoint("LEFT", 26, 0)
    row.Name:SetWordWrap(false)
    row.Qty = W.Text(row, "GameFontHighlightSmall", nil, "RIGHT")
    row.Best = W.Text(row, "GameFontHighlightSmall")
    row.Value = W.Text(row, "GameFontHighlightSmall", nil, "RIGHT")
    for _, cell in ipairs({ row.Qty, row.Best, row.Value }) do
      cell:SetPoint("LEFT", 0, 0)
    end
    -- The game's tooltip of the item (with our price lines), then what each way pays for all of them.
    row:SetScript("OnEnter", function(self)
      local data = self.data
      if not data then
        return
      end
      GameTooltip:SetOwner(self, "ANCHOR_RIGHT")
      GameTooltip:SetItemByID(data.itemID)
      GameTooltip:AddLine(" ")
      GameTooltip:AddDoubleLine(string.format(L["FARM_TIP_AH"], data.count), data.ah > 0 and F(data.ah * data.count) or "-",
        0.2, 0.8, 1, 1, 1, 1)
      GameTooltip:AddDoubleLine(string.format(L["FARM_TIP_VENDOR"], data.count), data.vendor > 0 and F(data.vendor * data.count) or "-",
        0.2, 0.8, 1, 1, 1, 1)
      GameTooltip:Show()
    end)
    row:SetScript("OnLeave", function()
      GameTooltip:Hide()
    end)
  end, function(row, data)
    row.Icon:SetTexture(data.icon)
    row.Name:SetText(data.name)
    row.Name:SetTextColor(W.QualityColor(data.quality))
    row.Qty:SetText(tostring(data.count))
    if data.kind == "ah" then
      row.Best:SetText("|cff7db6ef" .. L["VERDICT_SHORT_AH"] .. "|r")
    elseif data.kind == "vendor" then
      row.Best:SetText("|cffffd100" .. L["VERDICT_SHORT_VENDOR"] .. "|r")
    else
      row.Best:SetText(W.Hex(C.muted) .. "-|r")
    end
    row.Value:SetText(data.value > 0 and F(data.value) or (W.Hex(C.muted) .. "0|r"))
  end)
  frame.List:SetPoint("TOPLEFT", header, "BOTTOMLEFT", 0, -4)
  frame.List:SetPoint("RIGHT", pane, "RIGHT", -16, 0)
  frame.List:SetHeight(ROWS * ROW)
  W.AutoColumns(frame.List, header, KEYS, { offset = 26, max = { Best = 70 } })
  W.SortColumns(frame.List, header, KEYS, {
    id = "farm",
    values = {
      Name = function(data) return W.SortText(data.name) end,
      Qty = function(data) return data.count end,
      Best = function(data) return data.kind or "" end,
      Value = function(data) return data.value end,
    },
    desc = { Qty = true, Value = true },
  })

  frame.Empty = W.EmptyState(pane, 400)
  frame.Empty:SetPoint("CENTER", frame.List, "CENTER", 0, 0)
  frame.Empty:SetFrameLevel(pane:GetFrameLevel() + 10)
  frame.Empty:Hide()

  frame.Count = W.Text(pane, "GameFontNormalSmall")
  frame.Count:SetPoint("BOTTOMLEFT", 12, 30)
  -- The valuable loot notice: a click goes to the next amount (right click: back).
  local options = {}
  for _, copper in ipairs(ALERTS) do
    options[#options + 1] = { value = copper,
      label = copper > 0 and string.format(L["FARM_ALERT"], F(copper)) or L["FARM_ALERT_OFF"] }
  end
  frame.Alert = W.CycleButton(pane, 150, options, function(value)
    ns.Config.Set("farmAlert", value)
  end)
  frame.Alert:SetPoint("BOTTOMRIGHT", -12, 24)
  frame.Alert:SetValue(tonumber(ns.Config.Get("farmAlert")) or 0)
  W.Tooltip(frame.Alert, L["FARM_ALERT_TITLE"], L["FARM_ALERT_TIP"])

  frame.Note = W.Text(pane, "GameFontDisableSmall", L["FARM_NOTE"])
  frame.Note:SetPoint("BOTTOMLEFT", 12, 8)
  frame.Note:SetPoint("RIGHT", pane, "RIGHT", -12, 0)
  frame.Note:SetJustifyH("LEFT")
  frame.Note:SetWordWrap(false)
end

-- History: every finished session, the newest first. The mouse over a row: its best items.
local function BuildHistory(body)
  local pane = CreateFrame("Frame", nil, body)
  pane:SetPoint("TOPLEFT", 0, -34)
  pane:SetPoint("BOTTOMRIGHT", 0, 0)
  pane:Hide()
  frame.HistoryPane = pane

  local header = CreateFrame("Frame", nil, pane)
  header:SetPoint("TOPLEFT", 12, 0)
  header:SetPoint("RIGHT", pane, "RIGHT", -28, 0)
  header:SetHeight(16)
  W.Caption(header, L["FARM_COL_ZONE"]):SetPoint("LEFT", 0, 0)
  W.Caption(header, L["FARM_COL_WHEN"]):SetPoint("LEFT", 0, 0)
  W.Caption(header, L["FARM_COL_TIME"]):SetPoint("LEFT", 0, 0)
  W.Caption(header, L["FARM_TOTAL"]):SetPoint("LEFT", 0, 0)
  W.Caption(header, L["FARM_PER_HOUR"]):SetPoint("LEFT", 0, 0)
  frame.HistoryHeader = header

  frame.HistoryList = W.ScrollList(pane, ROW, ROWS, function(row)
    row.Zone = W.Text(row, "GameFontHighlightSmall")
    row.Zone:SetPoint("LEFT", 4, 0)
    row.When = W.Text(row, "GameFontHighlightSmall", nil, "RIGHT")
    row.Time = W.Text(row, "GameFontHighlightSmall", nil, "RIGHT")
    row.Total = W.Text(row, "GameFontHighlightSmall", nil, "RIGHT")
    row.Hour = W.Text(row, "GameFontHighlightSmall", nil, "RIGHT")
    for _, cell in ipairs({ row.When, row.Time, row.Total, row.Hour }) do
      cell:SetPoint("LEFT", 0, 0)
    end
    row:SetScript("OnEnter", function(self)
      local data = self.data
      if not data then
        return
      end
      local s = data.summary
      GameTooltip:SetOwner(self, "ANCHOR_RIGHT")
      GameTooltip:SetText(ZoneText(s.zone, s.inside), 1, 1, 1)
      GameTooltip:AddLine(string.format(L["FARM_TIP_SPAN"], date("%d/%m %H:%M", s.start), date("%H:%M", s.finish),
        View.Clock(s.elapsed)), 0.7, 0.7, 0.7)
      GameTooltip:AddDoubleLine(L["FARM_MONEY"], F(s.money), 1, 0.82, 0, 1, 1, 1)
      GameTooltip:AddDoubleLine(L["FARM_ITEMS"], F(s.items), 1, 0.82, 0, 1, 1, 1)
      local shown = 0
      for _, item in ipairs(s.rows) do
        if shown >= 10 then
          break
        end
        shown = shown + 1
        local name = NameOf(item.itemID)
        GameTooltip:AddDoubleLine(ns.Tooltip.Icon(item.itemID) .. name .. " x" .. item.count, F(item.value), 1, 1, 1, 1, 1, 1)
      end
      local rest = (s.more or 0)
      for i = shown + 1, #s.rows do
        rest = rest + s.rows[i].value
      end
      if rest > 0 then
        GameTooltip:AddDoubleLine(L["FARM_TIP_REST"], F(rest), 0.7, 0.7, 0.7, 0.7, 0.7, 0.7)
      end
      GameTooltip:Show()
    end)
    row:SetScript("OnLeave", function()
      GameTooltip:Hide()
    end)
  end, function(row, data)
    row.Zone:SetText(ZoneText(data.zone, data.inside))
    row.When:SetText(date("%d/%m %H:%M", data.start))
    row.Time:SetText(View.Clock(data.elapsed))
    row.Total:SetText(F(data.total))
    row.Hour:SetText(data.perHour > 0 and F(data.perHour) or "-")
  end)
  frame.HistoryList:SetPoint("TOPLEFT", header, "BOTTOMLEFT", 0, -4)
  frame.HistoryList:SetPoint("RIGHT", pane, "RIGHT", -16, 0)
  frame.HistoryList:SetHeight(ROWS * ROW)
  W.AutoColumns(frame.HistoryList, header, HISTORY_KEYS, { offset = 4 })
  W.SortColumns(frame.HistoryList, header, HISTORY_KEYS, {
    id = "farmHistory",
    values = {
      Zone = function(data) return W.SortText(data.zone) end,
      When = function(data) return data.start end,
      Time = function(data) return data.elapsed end,
      Total = function(data) return data.total end,
      Hour = function(data) return data.perHour end,
    },
    desc = { When = true, Time = true, Total = true, Hour = true },
  })

  frame.HistoryEmpty = W.EmptyState(pane, 400)
  frame.HistoryEmpty:SetPoint("CENTER", frame.HistoryList, "CENTER", 0, 0)
  frame.HistoryEmpty:SetFrameLevel(pane:GetFrameLevel() + 10)
  frame.HistoryEmpty:Set(L["FARM_HISTORY_EMPTY_TITLE"], L["FARM_HISTORY_EMPTY_BODY"])
  frame.HistoryEmpty:Hide()

  frame.HistoryCount = W.Text(pane, "GameFontNormalSmall")
  frame.HistoryCount:SetPoint("BOTTOMLEFT", 12, 30)
  frame.HistoryAll = W.Text(pane, "GameFontNormalSmall")
  frame.HistoryAll:SetPoint("BOTTOMLEFT", 12, 12)
end

-- Zones: the history summed by zone, the best gold an hour first. The mouse over a row: the best
-- session and the best items there.
local function BuildZones(body)
  local pane = CreateFrame("Frame", nil, body)
  pane:SetPoint("TOPLEFT", 0, -34)
  pane:SetPoint("BOTTOMRIGHT", 0, 0)
  pane:Hide()
  frame.ZonesPane = pane

  local header = CreateFrame("Frame", nil, pane)
  header:SetPoint("TOPLEFT", 12, 0)
  header:SetPoint("RIGHT", pane, "RIGHT", -28, 0)
  header:SetHeight(16)
  W.Caption(header, L["FARM_COL_ZONE"]):SetPoint("LEFT", 0, 0)
  W.Caption(header, L["FARM_COL_SESSIONS"]):SetPoint("LEFT", 0, 0)
  W.Caption(header, L["FARM_COL_TIME"]):SetPoint("LEFT", 0, 0)
  W.Caption(header, L["FARM_TOTAL"]):SetPoint("LEFT", 0, 0)
  W.Caption(header, L["FARM_PER_HOUR"]):SetPoint("LEFT", 0, 0)
  frame.ZoneHeader = header

  frame.ZoneList = W.ScrollList(pane, ROW, ROWS, function(row)
    row.Zone = W.Text(row, "GameFontHighlightSmall")
    row.Zone:SetPoint("LEFT", 4, 0)
    row.Sessions = W.Text(row, "GameFontHighlightSmall", nil, "RIGHT")
    row.Time = W.Text(row, "GameFontHighlightSmall", nil, "RIGHT")
    row.Total = W.Text(row, "GameFontHighlightSmall", nil, "RIGHT")
    row.Hour = W.Text(row, "GameFontHighlightSmall", nil, "RIGHT")
    for _, cell in ipairs({ row.Sessions, row.Time, row.Total, row.Hour }) do
      cell:SetPoint("LEFT", 0, 0)
    end
    row:SetScript("OnEnter", function(self)
      local data = self.data
      if not data then
        return
      end
      GameTooltip:SetOwner(self, "ANCHOR_RIGHT")
      GameTooltip:SetText(ZoneText(data.zone, data.inside), 1, 1, 1)
      GameTooltip:AddDoubleLine(L["FARM_ZONE_BEST"], data.best > 0 and F(data.best) or "-", 1, 0.82, 0, 1, 1, 1)
      local items = {}
      for itemID, have in pairs(data.items) do
        items[#items + 1] = { itemID = itemID, n = have.n, value = have.value }
      end
      table.sort(items, function(a, b)
        if a.value ~= b.value then
          return a.value > b.value
        end
        return a.itemID < b.itemID
      end)
      for i = 1, math.min(10, #items) do
        local item = items[i]
        GameTooltip:AddDoubleLine(ns.Tooltip.Icon(item.itemID) .. NameOf(item.itemID) .. " x" .. item.n, F(item.value),
          1, 1, 1, 1, 1, 1)
      end
      GameTooltip:Show()
    end)
    row:SetScript("OnLeave", function()
      GameTooltip:Hide()
    end)
  end, function(row, data)
    row.Zone:SetText(ZoneText(data.zone, data.inside))
    row.Sessions:SetText(tostring(data.sessions))
    row.Time:SetText(View.Clock(data.seconds))
    row.Total:SetText(F(data.total))
    row.Hour:SetText(data.perHour > 0 and F(data.perHour) or "-")
  end)
  frame.ZoneList:SetPoint("TOPLEFT", header, "BOTTOMLEFT", 0, -4)
  frame.ZoneList:SetPoint("RIGHT", pane, "RIGHT", -16, 0)
  frame.ZoneList:SetHeight(ROWS * ROW)
  W.AutoColumns(frame.ZoneList, header, ZONE_KEYS, { offset = 4 })
  W.SortColumns(frame.ZoneList, header, ZONE_KEYS, {
    id = "farmZones",
    values = {
      Zone = function(data) return W.SortText(data.zone) end,
      Sessions = function(data) return data.sessions end,
      Time = function(data) return data.seconds end,
      Total = function(data) return data.total end,
      Hour = function(data) return data.perHour end,
    },
    desc = { Sessions = true, Time = true, Total = true, Hour = true },
  })

  frame.ZonesEmpty = W.EmptyState(pane, 400)
  frame.ZonesEmpty:SetPoint("CENTER", frame.ZoneList, "CENTER", 0, 0)
  frame.ZonesEmpty:SetFrameLevel(pane:GetFrameLevel() + 10)
  frame.ZonesEmpty:Set(L["FARM_HISTORY_EMPTY_TITLE"], L["FARM_HISTORY_EMPTY_BODY"])
  frame.ZonesEmpty:Hide()

  frame.ZonesCount = W.Text(pane, "GameFontNormalSmall")
  frame.ZonesCount:SetPoint("BOTTOMLEFT", 12, 12)
end

local function BuildBody()
  local body = CreateFrame("Frame", nil, frame)
  body:SetPoint("TOPLEFT", 0, -128)
  body:SetPoint("BOTTOMRIGHT", 0, 0)
  frame.Body = body

  frame.Page = W.Segmented(body, 90, {
    { label = L["FARM_PAGE_SESSION"], value = "session" },
    { label = L["FARM_PAGE_HISTORY"], value = "history", tip = L["FARM_PAGE_HISTORY_TIP"] },
    { label = L["FARM_PAGE_ZONES"], value = "zones", tip = L["FARM_PAGE_ZONES_TIP"] },
  }, function()
    Refresh()
  end, true)
  frame.Page:SetPoint("TOPLEFT", 12, -2)
  frame.Page:SetValue("session")
  frame.Where = W.Text(body, "GameFontHighlightSmall", nil, "RIGHT")
  frame.Where:SetPoint("LEFT", frame.Page, "RIGHT", 10, 0)
  frame.Where:SetPoint("RIGHT", body, "RIGHT", -12, 0)
  frame.Where:SetWordWrap(false)

  BuildSession(body)
  BuildHistory(body)
  BuildZones(body)
end

local function Build()
  frame = W.Window("AuctionDetonatorFarm", L["FARM_TITLE"])
  View.frame = frame
  frame:SetSize(WIDTH, FULL_HEIGHT)
  frame:SetPoint("CENTER", 280, 60)
  frame:SetFrameStrata("MEDIUM")
  frame:EnableMouse(true)
  frame:SetMovable(true)
  frame.Fold = W.FlatButton(frame.CloseButton:GetParent(), "-", 22, 18, function()
    SetCompact(not frame.compact)
  end)
  frame.Fold:SetPoint("RIGHT", frame.CloseButton, "LEFT", -3, 0)
  W.Tooltip(frame.Fold, function()
    return frame.compact and L["FARM_UNFOLD"] or L["FARM_FOLD"]
  end)
  BuildTop()
  BuildBody()
  frame:HookScript("OnShow", function()
    ns.Config.Set("farmShown", true)
    Refresh()
    UpdateTicker()
  end)
  frame:HookScript("OnHide", function()
    ns.Config.Set("farmShown", false)
    UpdateTicker()
  end)
  SetCompact(ns.Config.Get("farmCompact"))
end

function View.Show(page)
  if not ns.Features.IsOn("farm") then
    ns.Features.SayOff("farm")
    return
  end
  if not frame then
    Build()
  end
  if page then
    frame.Page:SetValue(page)
  end
  frame:Show()
  if page then
    Refresh()
  end
end

function View.Toggle()
  if frame and frame:IsShown() then
    frame:Hide()
  else
    View.Show()
  end
end

function View.GetFrame()
  return frame
end

-- A loot or a click: one redraw a moment later (many loot lines come at once).
local pending = false
ns.Events.On("FarmChanged", function()
  UpdateTicker()
  if pending or not (frame and frame:IsShown()) then
    return
  end
  if not (C_Timer and C_Timer.After) then
    Refresh()
    return
  end
  pending = true
  C_Timer.After(0.25, function()
    pending = false
    Refresh()
  end)
end)

ns.Events.On("FeatureChanged", function(id, on)
  if id == "farm" and not on and frame then
    frame:Hide()
  end
end)

-- An item a row asked for came from the server: one redraw, a moment later.
local function OnItemCame(_, itemID, success)
  if not waiting[itemID] then
    return
  end
  waiting[itemID] = nil
  if success ~= false then
    ns.Events.Fire("FarmChanged")
  end
end
ns.Events.OnGame("GET_ITEM_INFO_RECEIVED", OnItemCame)
ns.Events.OnGame("ITEM_DATA_LOAD_RESULT", OnItemCame)

---------------------------------------------------------------- the valuable loot notice

-- A small notice at the top of the screen for a drop worth `farmAlert` or more, with a sound (the
-- "Play a sound" option of the news). A click opens the tracker. A frame of ours, never the game's.
local toast
local function Toast()
  if toast then
    return toast
  end
  local C = W.COLORS
  toast = CreateFrame("Button", "AuctionDetonatorFarmToast", UIParent)
  toast:SetSize(320, 46)
  toast:SetPoint("TOP", UIParent, "TOP", 0, -170)
  toast:SetFrameStrata("HIGH")
  toast.Skin = W.Skin(toast, C.ground, C.accent, true)
  toast.Icon = toast:CreateTexture(nil, "ARTWORK")
  toast.Icon:SetSize(32, 32)
  toast.Icon:SetPoint("LEFT", 8, 0)
  toast.Title = W.Text(toast, "GameFontNormalSmall", L["FARM_TOAST"])
  toast.Title:SetPoint("TOPLEFT", toast.Icon, "TOPRIGHT", 8, -1)
  toast.Value = W.Text(toast, "GameFontHighlightSmall", nil, "RIGHT")
  toast.Value:SetPoint("TOPRIGHT", -10, -7)
  toast.Name = W.ItemText(toast, "GameFontHighlight")
  toast.Name:SetPoint("BOTTOMLEFT", toast.Icon, "BOTTOMRIGHT", 8, 1)
  toast.Name:SetPoint("RIGHT", toast, "RIGHT", -10, 0)
  toast.Name:SetJustifyH("LEFT")
  toast.Name:SetWordWrap(false)
  toast:SetScript("OnClick", function(self)
    self:Hide()
    View.Show("session")
  end)
  toast:Hide()
  return toast
end
View.Toast = Toast

ns.Events.On("FarmValuableLoot", function(itemID, count, value)
  local t = Toast()
  local name, basics = NameOf(itemID)
  t.Icon:SetTexture(basics and basics.icon or ns.Compat.ItemIcon(itemID) or 134400)
  t.Name:SetText(count > 1 and (name .. " x" .. count) or name)
  t.Name:SetTextColor(W.QualityColor(basics and basics.quality or 1))
  t.Value:SetText(F(value))
  t.itemID = itemID
  t:Show()
  local shown = (t.shown or 0) + 1
  t.shown = shown
  if C_Timer and C_Timer.After then
    C_Timer.After(6, function()
      if t.shown == shown then
        t:Hide()
      end
    end)
  end
  if ns.Config.Get("notifySound") and PlaySound and SOUNDKIT then
    local sound = SOUNDKIT.UI_EPICLOOT_TOAST or SOUNDKIT.RAID_WARNING
    if sound then
      PlaySound(sound)
    end
  end
end)

-- The window was open when the game closed (or at the /reload): it comes back.
ns.Events.On("Enabled", function()
  if ns.Features.IsOn("farm") and ns.Config.Get("farmShown") and C_Timer and C_Timer.After then
    C_Timer.After(2, function()
      View.Show()
    end)
  end
end)
