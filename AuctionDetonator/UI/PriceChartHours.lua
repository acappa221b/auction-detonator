-- Auction Detonator: the hourly views of the price chart (docs/PLANO-GRAFICO-HORARIO.md, phase 4,
-- 02/12/2026). All of them read the market's price of each of the last 720 hours (the Companion) and
-- its pattern (Data/ItemHours.lua, the shared engine), on the clock the player picked (Data/Realm.lua).
--   * Hours (a view pill, A3): 24 bars from a middle line, one per hour of the day: under it the hours
--     that are usually cheaper (blue), over it the dearer ones (orange); the cheapest and dearest
--     3-hour windows in a faint band when the pattern repeats week after week (the gate). On a wide
--     chart that allows it (the Buy page) the "7x24" pill shows the map of the week instead (A4): a
--     row per day, starting at the reset's day, a square per hour, "now" outlined.
--   * 7d·h (a range pill, A1): the market price of each hour of a week, the days in bands, the reset
--     as a purple dashed line. "<" and ">" (A2), or Shift + mouse wheel over the chart, change the week.
--   * Reset marks (A8): on the 7, 14 and 30 days (and 24h), a purple dashed line at each weekly reset
--     and, in the legend, what a reset usually does: "Reset +11% (3/4)".
--   * The Buy page's two cards (A9): "Buy ~04–07h · −9%" and "Post ~19–22h · +6%", only when the
--     pattern passes the gate; a click opens the Hours view.
-- Blue = cheaper, orange = dearer, purple = the reset; the words always say it too.
local _, ns = ...

local Chart = ns.PriceChart
local L = ns.L
local W = ns.Widgets
local F = ns.Util.FormatMoney
local K = Chart.Kit

local HOUR, DAY, WEEK = 3600, 86400, 7 * 86400
local PAD_BOTTOM_TALL = 30 -- the hours or the days get their own row over the legend
local MAP_MIN_ROW = 10     -- the 7 x 24 map needs rows at least this tall
local FEW_ALPHA = 0.10
local USUAL_COLOR = { 0.6, 0.6, 0.6 }
local NOW_COLOR = { 1, 1, 1 }
local MINUS = "\226\136\146"

local IH -- ns.ItemHours (loaded before the screens)

local function Hours()
  IH = IH or ns.ItemHours
  return IH
end

local function ResetColor()
  return W.COLORS.resetLine
end

local function ToneColor(dev)
  local tone = Hours().Tone(dev)
  if tone == "cheaper" then
    return K.Cheaper()
  elseif tone == "dearer" then
    return K.Dearer()
  end
  return USUAL_COLOR
end

local function Muted(label)
  local c = W.COLORS.muted
  label:SetTextColor(c[1], c[2], c[3])
end

-- A short label under the plot (an hour or a day), centered at x.
local function Tick(chart, x, text)
  local label = K.Label(chart, "GameFontDisableSmall")
  label:SetText(text)
  Muted(label)
  label:ClearAllPoints()
  label:SetPoint("BOTTOM", chart, "BOTTOMLEFT", x, chart.dayRow)
  return label
end

-- A purple dashed line from the bottom of the plot to its top, at x.
local function DashedLine(chart, x, plotHeight)
  local y = 0
  while y < plotHeight do
    K.Rect(chart, "ARTWORK", x - 0.5, chart.padBottom + y, 1, math.min(4, plotHeight - y), ResetColor(), 0.95)
    y = y + 7
  end
end

-- The left column's labels at their heights.
local function LeftLabel(chart, label, y, text)
  label:ClearAllPoints()
  label:SetPoint("RIGHT", chart, "BOTTOMLEFT", chart.padLeft - 4, y)
  label:SetText(text)
end

-- "Tue 14:00", "Tue 25/11 14:00" on the chosen clock.
local function When(t, withDate)
  local offset = ns.Realm and ns.Realm.Offset(t) or 0
  local hour, weekday = ns.Hourly.LocalSlot(t, offset)
  local text = Hours().DayName(weekday)
  if withDate then
    text = text .. " " .. date("!%d/%m", t + offset)
  end
  return text .. " " .. Hours().HH(hour) .. ":00"
end

---------------------------------------------------------------- Hours: the day (A3)

-- The cheapest and dearest windows as faint bands (they may run past midnight).
local function WindowBand(chart, start, length, slot, plotHeight, color)
  for i = 0, length - 1 do
    local h = (start + i) % 24
    K.Rect(chart, "BACKGROUND", chart.padLeft + h * slot, chart.padBottom, slot, plotHeight, color, 0.14)
  end
end

local function DrawDay(chart, entry, width, plotHeight)
  local p = entry.pattern
  local values, span = {}, math.log(1.05)
  for h = 1, 24 do
    local v = p.hours[h].median
    if ns.Hourly.Finite(v) then
      values[h] = v
      span = math.max(span, math.abs(v))
    end
  end
  local slot = width / 24
  local barWidth = math.max(2, math.min(slot * 0.7, 16))
  local half = plotHeight / 2 - 1
  local mid = chart.padBottom + plotHeight / 2
  if Hours().Steady(entry) then
    WindowBand(chart, p.cheapest.start, p.cheapest.hours, slot, plotHeight, K.Cheaper())
    WindowBand(chart, p.dearest.start, p.dearest.hours, slot, plotHeight, K.Dearer())
  end
  K.Rect(chart, "BORDER", chart.padLeft, mid, width, 1, K.AVG_COLOR)
  LeftLabel(chart, chart.MaxLabel, mid + half, Hours().PctText(span))
  LeftLabel(chart, chart.MidLabel, mid, L["HOURS_USUAL"])
  LeftLabel(chart, chart.MinLabel, mid - half, Hours().PctText(-span))
  for h = 0, 23 do
    local v = values[h + 1]
    local x = chart.padLeft + h * slot
    if v then
      local size = math.max(1, math.abs(v) / span * half)
      local y = v < 0 and (mid - size) or (mid + 1)
      K.Rect(chart, "ARTWORK", x + (slot - barWidth) / 2, y, barWidth, size, ToneColor(v))
      local c = ToneColor(v)
      chart.hitPoints[#chart.hitPoints + 1] = { x = x + slot / 2, y = v < 0 and (mid - size) or (mid + size),
        lines = {
          { Hours().HH(h) .. ":00" .. "\226\128\147" .. Hours().HH(h + 1) .. ":00" },
          { string.format(L["HOURS_TIP_DAY"], Hours().PctText(v)), c[1], c[2], c[3] },
          { string.format(L["HOURS_TIP_READINGS"], p.hours[h + 1].n) },
        } }
    else
      chart.hitPoints[#chart.hitPoints + 1] = { x = x + slot / 2, y = mid,
        lines = { { Hours().HH(h) .. ":00" }, { L["HOURS_TIP_NONE"] } } }
    end
  end
  -- Now: a small mark under its hour.
  local hourNow = Hours().Slot(time())
  K.Rect(chart, "OVERLAY", chart.padLeft + hourNow * slot + 1, chart.padBottom - 4, math.max(2, slot - 2), 2, NOW_COLOR)
  for _, h in ipairs({ 0, 6, 12, 18 }) do
    Tick(chart, chart.padLeft + h * slot + slot / 2, Hours().HH(h) .. "h")
  end
  K.Legend(chart, {
    { kind = "bar", color = K.Cheaper(), text = L["CHART_LEGEND_CHEAPER"] },
    { kind = "bar", color = K.Dearer(), text = L["CHART_LEGEND_DEARER"] },
    { kind = "bar", color = NOW_COLOR, text = L["CHART_LEGEND_NOW"] },
  })
end

---------------------------------------------------------------- Hours: the week's map (A4)

local function DrawMap(chart, entry, width, plotHeight)
  local p = entry.pattern
  if entry.longWeeks then -- the map comes from the house's 13 weeks: the title says how many
    chart.Title:SetText(string.format(L["HOURS_MAP_WEEKS"], entry.longWeeks))
  end
  local resets = p.resets
  local first = 1 -- Monday, until the game told the reset
  if #resets > 0 then
    local _, weekday = Hours().Slot(resets[#resets].t)
    first = weekday
  end
  local rowHeight = plotHeight / 7
  local cell = width / 24
  local hourNow, dayNow = Hours().Slot(time())
  local muted = W.COLORS.muted
  for r = 0, 6 do
    local w = (first + r) % 7
    local y = chart.padBottom + plotHeight - (r + 1) * rowHeight
    local name = K.Label(chart, "GameFontDisableSmall")
    name:SetText(Hours().DayName(w))
    if r == 0 and #resets > 0 then
      local c = ResetColor()
      name:SetTextColor(c[1], c[2], c[3]) -- the reset's day, in its colour (and the legend says it)
      K.Rect(chart, "ARTWORK", chart.padLeft - 3, y + 1, 2, rowHeight - 2, c)
    else
      name:SetTextColor(muted[1], muted[2], muted[3])
    end
    name:ClearAllPoints()
    name:SetPoint("RIGHT", chart, "BOTTOMLEFT", chart.padLeft - 6, y + rowHeight / 2)
    for h = 0, 23 do
      local c = p.grid[w + 1][h + 1]
      local color, alpha = USUAL_COLOR, FEW_ALPHA
      local text
      if not c.thin and ns.Hourly.Finite(c.value) then
        local tone = Hours().Tone(c.value)
        color = ToneColor(c.value)
        alpha = tone == "usual" and 0.28 or (0.35 + 0.65 * math.min(1, math.abs(math.exp(c.value) - 1) / 0.12))
        text = string.format(L["HOURS_TIP_WEEK"], Hours().PctText(c.value))
      end
      local x = chart.padLeft + h * cell
      K.Rect(chart, "ARTWORK", x + 0.5, y + 0.5, cell - 1, rowHeight - 1, color, alpha)
      local lines = { { Hours().DayName(w) .. " " .. Hours().HH(h) .. ":00" } }
      if text then
        local tc = ToneColor(c.value)
        lines[2] = { text, tc[1], tc[2], tc[3] }
        lines[3] = { string.format(L[entry.longWeeks and "HOURS_TIP_WEEKS" or "HOURS_TIP_READINGS"], c.n) }
      else
        lines[2] = { L["HOURS_TIP_FEW"] }
      end
      chart.hitPoints[#chart.hitPoints + 1] = { x = x + cell / 2, y = y + rowHeight / 2, lines = lines }
      if w == dayNow and h == hourNow then -- now: outlined
        K.Rect(chart, "OVERLAY", x, y, cell, 1, NOW_COLOR)
        K.Rect(chart, "OVERLAY", x, y + rowHeight - 1, cell, 1, NOW_COLOR)
        K.Rect(chart, "OVERLAY", x, y, 1, rowHeight, NOW_COLOR)
        K.Rect(chart, "OVERLAY", x + cell - 1, y, 1, rowHeight, NOW_COLOR)
      end
    end
  end
  for _, h in ipairs({ 0, 6, 12, 18 }) do
    Tick(chart, chart.padLeft + h * cell + cell / 2, Hours().HH(h) .. "h")
  end
  -- When the row is short, "now" gives way first (its square is outlined, and its tooltip says it).
  local items = {
    { kind = "bar", color = K.Cheaper(), text = L["CHART_LEGEND_CHEAPER"] },
    { kind = "bar", color = K.Dearer(), text = L["CHART_LEGEND_DEARER"] },
  }
  if #resets > 0 then
    items[#items + 1] = { kind = "bar", color = ResetColor(), text = L["CHART_LEGEND_RESET_DAY"] }
  end
  items[#items + 1] = { kind = "bar", color = NOW_COLOR, text = L["CHART_LEGEND_NOW"] }
  K.Legend(chart, items)
end

-- The map needs a wide chart that allows it (the Buy page) and rows tall enough for the days' names.
local function MapFits(chart)
  return chart.allowMap == true and (chart:GetWidth() or 0) >= K.NARROW_WIDTH
    and ((chart:GetHeight() or 0) - K.PAD_TOP - PAD_BOTTOM_TALL) / 7 >= MAP_MIN_ROW
end

function Chart.HoursView(chart)
  if MapFits(chart) and ns.Config.Get("chartHoursView") ~= "day" then
    return "map"
  end
  return "day"
end

function Chart.DrawHours(chart)
  chart.Title:SetText(L["CHART_TITLE_HOURS"])
  local entry = Hours().Of(chart.itemID)
  chart.isSample = false
  if not entry then
    chart.Empty:SetText(L["HOURS_NONE"])
    return
  end
  local width, height = K.Plot(chart)
  if width < 20 or height < 20 then
    chart.hitPoints = {}
    return -- no room yet: OnSizeChanged draws it
  end
  chart.drawnWidth, chart.drawnHeight = chart:GetWidth(), chart:GetHeight()
  local p = entry.pattern
  local note = ""
  if Hours().Steady(entry) then
    chart.NowLabel:SetText(string.format(L["HOURS_CHEAP_DEAR"],
      W.Hex(K.Cheaper()) .. Hours().Range(p.cheapest.start, p.cheapest.hours) .. "|r",
      W.Hex(K.Dearer()) .. Hours().Range(p.dearest.start, p.dearest.hours) .. "|r"))
  else
    note = Hours().GateText(entry)
  end
  chart.Note:SetText(note)
  local plotHeight = note ~= "" and math.max(20, height - K.NOTE_ROOM) or height
  if Chart.HoursView(chart) == "map" then
    DrawMap(chart, entry, width, plotHeight)
  else
    DrawDay(chart, entry, width, plotHeight)
  end
end

---------------------------------------------------------------- 7d·h: a week, hour by hour (A1, A2)

local function WeekRange(chart, entry)
  local now = time()
  local earliest = entry.points[1].t
  local most = math.max(0, math.ceil((now - WEEK - earliest) / WEEK))
  chart.weekMost = most
  chart.weekBack = math.max(0, math.min(chart.weekBack or 0, most))
  local last = now - chart.weekBack * WEEK
  return last - WEEK, last
end

function Chart.DrawWeek(chart)
  local entry = Hours().Of(chart.itemID)
  chart.Title:SetText(L["CHART_TITLE_MARKET"])
  chart.isSample = false
  if not entry then
    chart.Empty:SetText(L["HOURS_NONE"])
    return
  end
  local first, last = WeekRange(chart, entry)
  local offsetOf = ns.Realm and ns.Realm.Offset or function()
    return 0
  end
  chart.NowLabel:SetText(date("!%d/%m", first + offsetOf(first)) .. " \226\128\147 " .. date("!%d/%m", last + offsetOf(last)))
  local points = {}
  for _, p in ipairs(entry.points) do
    if p.t >= first and p.t < last then
      points[#points + 1] = { t = p.t, v = p.v, mid = p.v, low = p.v, high = p.v, qty = 1 }
    end
  end
  Chart.PlacePager(chart)
  if #points == 0 then
    chart.Empty:SetText(L["CHART_MARKET_NONE"])
    return
  end
  local scale = Chart.Scale(points)
  local low, high, average = scale.low, scale.high, scale.average
  chart.low, chart.high, chart.middle = low, high, average
  local top, bottom = high, low
  if top == bottom then
    top, bottom = top * 1.1 + 1, math.max(0, bottom * 0.9)
  end
  local pad = (top - bottom) * 0.08
  top, bottom = top + pad, math.max(0, bottom - pad)
  K.FitPrices(chart, { high, low, average })
  Chart.PlacePager(chart) -- after the price column: it starts where the plot starts
  local width, height = K.Plot(chart)
  if width < 20 or height < 20 then
    chart.hitPoints = {}
    return
  end
  chart.drawnWidth, chart.drawnHeight = chart:GetWidth(), chart:GetHeight()
  local function X(t)
    return chart.padLeft + (t - first) / WEEK * width
  end
  local function Y(price)
    local clamped = math.max(bottom, math.min(top, price))
    return chart.padBottom + (clamped - bottom) / (top - bottom) * height
  end
  -- The days: a faint band every other day, a thin line at each midnight, the day's name under it.
  local offset = offsetOf(first)
  local midnight = first - ((first + offset) % DAY)
  local index = 0
  while midnight < last do
    local a, b = math.max(first, midnight), math.min(last, midnight + DAY)
    if b > a then
      if index % 2 == 1 then
        K.Rect(chart, "BACKGROUND", X(a), chart.padBottom, X(b) - X(a), height, K.GRID_COLOR)
      end
      if midnight >= first then
        K.Rect(chart, "BACKGROUND", X(midnight), chart.padBottom, 1, height, K.GRID_COLOR)
      end
      if X(b) - X(a) >= 22 then
        local _, weekday = ns.Hourly.LocalSlot(a + 1, offsetOf(a + 1))
        Tick(chart, (X(a) + X(b)) / 2, Hours().DayName(weekday))
      end
    end
    midnight = midnight + DAY
    index = index + 1
  end
  K.Grid(chart, width, height)
  K.PriceColumn(chart, Y, low, high, average)
  if average then
    K.AverageLine(chart, Y(average), width, average, 1)
  end
  -- The resets of the week.
  local options = ns.Realm and ns.Realm.EngineOptions() or { reset = ns.Hourly.RESETS.us }
  local resetShown = false
  local r = ns.Hourly.ResetBefore(last, options.reset, options.resetAnchor)
  while r >= first do
    DashedLine(chart, X(r), height)
    resetShown = true
    r = r - WEEK
  end
  -- The line: hour to hour, in the colour of its side of the average; a lonely hour is a dot.
  local function Zone(price)
    return (average and price < average) and K.Cheaper() or K.Dearer()
  end
  for i, p in ipairs(points) do
    local x, y = X(p.t), Y(p.v)
    local before, after = points[i - 1], points[i + 1]
    local joinedBefore = before and p.t - before.t <= 3 * HOUR
    local joinedAfter = after and after.t - p.t <= 3 * HOUR
    if joinedBefore then
      K.Segment(chart, X(before.t), Y(before.v), x, y, Zone((before.v + p.v) / 2), 0.95)
    end
    if not joinedBefore and not joinedAfter then
      K.Dot(chart, x, y, Zone(p.v), 1, 5)
    end
    local lines = { { When(p.t, true) }, { F(p.v), 1, 1, 1 } }
    local hourOffset = offsetOf(p.t)
    if entry.reference and ns.Hourly.HasUsualAt(entry.pattern, p.t, hourOffset) then
      local usual = ns.Hourly.UsualAt(entry.pattern, p.t, hourOffset, entry.reference)
      if usual > 0 then
        local dev = math.log(p.v / usual)
        local c = ToneColor(dev)
        lines[3] = { string.format(L["HOURS_TIP_VS_USUAL"], Hours().PctText(dev)), c[1], c[2], c[3] }
      end
    end
    chart.hitPoints[#chart.hitPoints + 1] = { x = x, y = y, lines = lines }
  end
  -- The reset first: when the row is short, the colours (also said by the tooltip) give way.
  local items = {}
  if resetShown then
    items[1] = Chart.ResetLegend(entry)
  end
  items[#items + 1] = { kind = "dot", color = K.Dearer(), text = L["CHART_LEGEND_OVER"] }
  items[#items + 1] = { kind = "dot", color = K.Cheaper(), text = L["CHART_LEGEND_UNDER"] }
  K.Legend(chart, items)
end

-- Another week: +1 = the week before, -1 = the week after.
function Chart.MoveWeek(chart, step)
  local back = math.max(0, math.min((chart.weekBack or 0) + step, chart.weekMost or 0))
  if back ~= (chart.weekBack or 0) then
    chart.weekBack = back
    Chart.Draw(chart)
  end
end

-- The arrows at the left of the legend row (once the price column is known).
function Chart.PlacePager(chart)
  local pager = chart.Pager
  if not pager then
    return
  end
  pager.Prev:ClearAllPoints()
  pager.Prev:SetPoint("BOTTOMLEFT", chart, "BOTTOMLEFT", chart.padLeft, 1)
  local back, most = chart.weekBack or 0, chart.weekMost or 0
  pager.Prev:SetEnabled(back < most)
  pager.Prev:SetAlpha(back < most and 1 or 0.35)
  pager.Next:SetEnabled(back > 0)
  pager.Next:SetAlpha(back > 0 and 1 or 0.35)
  chart.legendLeft = chart.padLeft + pager.Prev:GetWidth() + 2 + pager.Next:GetWidth() + 10
end

---------------------------------------------------------------- the reset on the day ranges (A8)

-- "Reset +11% (3/4)": what a reset usually does and in how many weeks it went that way; "Reset" alone
-- when no week was read around one yet.
function Chart.ResetLegend(entry)
  local text = L["CHART_LEGEND_RESET"]
  if entry and entry.resetEffect and entry.resetTotal > 0 then
    local agree = entry.resetEffect >= 0 and entry.pattern.resetUp or entry.resetDown
    text = string.format(L["CHART_RESET_X"], Hours().PctText(entry.resetEffect), agree, entry.resetTotal)
  end
  return { kind = "dash", color = ResetColor(), text = text }
end

-- The purple dashed lines of the resets in the 24h, 7, 14 or 30 days range (X takes the range's
-- share, 0 to 1). Returns the legend item, or nil when no reset falls in the range.
function Chart.ResetMarks(chart, days, X, plotHeight)
  local entry = Hours().Of(chart.itemID)
  if not entry then
    return nil
  end
  local options = ns.Realm and ns.Realm.EngineOptions() or { reset = ns.Hourly.RESETS.us }
  local now = time()
  local share
  local from
  if days == 1 then
    from = now - DAY
    share = function(t)
      return 1 - (now - t) / DAY
    end
  else
    local today = ns.DB.DayIndex(now)
    local firstDay = today - days + 1
    from = now - days * DAY
    share = function(t)
      local clock = date("*t", t)
      local frac = ((clock and clock.hour or 12) + (clock and clock.min or 0) / 60) / 24
      return (ns.DB.DayIndex(t) - firstDay + frac - 0.5) / math.max(days - 1, 1)
    end
  end
  local shown = false
  local r = ns.Hourly.ResetBefore(now, options.reset, options.resetAnchor)
  while r >= from do
    local s = share(r)
    if s >= 0 and s <= 1 then
      DashedLine(chart, X(s), plotHeight)
      shown = true
    end
    r = r - WEEK
  end
  if not shown then
    return nil
  end
  return Chart.ResetLegend(entry)
end

---------------------------------------------------------------- the pills, the arrows, the cards

local function SmallPill(parent, text, width)
  local button = K.Pill(parent, width or 18, text, 14)
  button:SetWidth(math.max(width or 18, (button.Text:GetStringWidth() or 8) + 10))
  return button
end

-- Called by Chart.Draw: which of our pills show. Returns the leftmost pill at the top right (the
-- title's price ends before it), or nil.
function Chart.HoursChrome(chart, hourStyle, week)
  local pills = chart.HourPills
  local leftmost
  local map = hourStyle and MapFits(chart)
  if pills then
    local view = map and Chart.HoursView(chart) or "day"
    pills.Day:SetShown(map)
    pills.Map:SetShown(map)
    pills.Day:SetSelected(view == "day")
    pills.Map:SetSelected(view == "map")
    if map then
      leftmost = pills.Day
    end
  end
  if chart.Pager then
    chart.Pager.Prev:SetShown(week)
    chart.Pager.Next:SetShown(week)
  end
  if chart.Hover and chart.Hover.EnableMouseWheel then
    chart.Hover:EnableMouseWheel(week == true) -- only in 7d·h: elsewhere the wheel stays the screen's
  end
  return leftmost
end

-- The Buy page's two cards (A9), at the right of the view pills: only when the pattern passes the
-- gate and there is room next to the pills.
function Chart.UpdateKpis(chart)
  local kpis = chart.Kpis
  if not kpis then
    return
  end
  kpis.Buy:Hide()
  kpis.Post:Hide()
  local entry = chart.itemID and Hours().Of(chart.itemID) or nil
  if not Hours().Steady(entry) then
    return
  end
  local p = entry.pattern
  local cheap, dear = p.cheapest, p.dearest
  kpis.Buy.Text:SetText(W.Hex(K.Cheaper()) .. string.format(L["HOURS_KPI_BUY"],
    Hours().Range(cheap.start, cheap.hours), Hours().PctText(cheap.dev)) .. "|r")
  kpis.Post.Text:SetText(W.Hex(K.Dearer()) .. string.format(L["HOURS_KPI_POST"],
    Hours().Range(dear.start, dear.hours), Hours().PctText(dear.dev)) .. "|r")
  kpis.Buy.tipTitle = L["HOURS_KPI_BUY_TITLE"]
  kpis.Buy.tipText = string.format(L["HOURS_KPI_BUY_TIP"], Hours().Range(cheap.start, cheap.hours),
    (Hours().PctText(cheap.dev):gsub("^" .. MINUS, "")), cheap.weeksAgree, cheap.weeksTotal)
  kpis.Post.tipTitle = L["HOURS_KPI_POST_TITLE"]
  kpis.Post.tipText = string.format(L["HOURS_KPI_POST_TIP"], Hours().Range(dear.start, dear.hours),
    (Hours().PctText(dear.dev):gsub("^%+", "")), dear.weeksAgree, dear.weeksTotal)
  for _, card in ipairs({ kpis.Buy, kpis.Post }) do
    card:SetWidth((card.Text:GetStringWidth() or 80) + 16)
  end
  -- Room: the row's width minus the view pills.
  local used = 0
  for _, style in ipairs(Chart.STYLES) do
    used = used + (chart.StyleButtons[style]:GetWidth() or 62) + 4
  end
  local room = (chart.Styles:GetWidth() or 0) - used - 8
  local both = kpis.Buy:GetWidth() + 6 + kpis.Post:GetWidth()
  if both <= room then
    kpis.Buy:Show()
    kpis.Post:Show()
  elseif kpis.Buy:GetWidth() <= room then
    kpis.Buy:Show()
  end
  kpis.Buy:ClearAllPoints()
  if kpis.Post:IsShown() then
    kpis.Buy:SetPoint("RIGHT", kpis.Post, "LEFT", -6, 0)
  else
    kpis.Buy:SetPoint("RIGHT", chart.Styles, "RIGHT", 0, 0)
  end
end

function Chart.BuildHours(chart)
  -- The Hours view's two pills, at the top right where the range pills are.
  local pills = {}
  pills.Map = SmallPill(chart, L["HOURS_VIEW_MAP"], 34)
  pills.Map:SetHeight(18)
  pills.Map:SetPoint("TOPRIGHT", -5, -4)
  pills.Map.tipTitle, pills.Map.tipText = L["HOURS_VIEW_MAP_TITLE"], L["HOURS_VIEW_MAP_TIP"]
  pills.Day = SmallPill(chart, L["HOURS_VIEW_DAY"], 34)
  pills.Day:SetHeight(18)
  pills.Day:SetPoint("RIGHT", pills.Map, "LEFT", -2, 0)
  pills.Day.tipTitle, pills.Day.tipText = L["HOURS_VIEW_DAY_TITLE"], L["HOURS_VIEW_DAY_TIP"]
  pills.Map:SetScript("OnClick", function()
    ns.Config.Set("chartHoursView", "map")
    Chart.Draw(chart)
  end)
  pills.Day:SetScript("OnClick", function()
    ns.Config.Set("chartHoursView", "day")
    Chart.Draw(chart)
  end)
  pills.Map:Hide()
  pills.Day:Hide()
  chart.HourPills = pills

  -- 7d·h: the week before and the week after.
  local pager = {}
  pager.Prev = SmallPill(chart, "<")
  pager.Prev.tipTitle, pager.Prev.tipText = L["CHART_WEEK_PREV"], L["CHART_WEEK_TIP"]
  pager.Prev:SetScript("OnClick", function()
    Chart.MoveWeek(chart, 1)
  end)
  pager.Next = SmallPill(chart, ">")
  pager.Next:SetPoint("LEFT", pager.Prev, "RIGHT", 2, 0)
  pager.Next.tipTitle, pager.Next.tipText = L["CHART_WEEK_NEXT"], L["CHART_WEEK_TIP"]
  pager.Next:SetScript("OnClick", function()
    Chart.MoveWeek(chart, -1)
  end)
  pager.Prev:Hide()
  pager.Next:Hide()
  chart.Pager = pager
  if chart.Hover then
    chart.Hover:SetScript("OnMouseWheel", function(_, delta)
      if IsShiftKeyDown and IsShiftKeyDown() then
        Chart.MoveWeek(chart, delta > 0 and 1 or -1) -- up: further back
      end
    end)
  end
end

-- The Buy page's cards: built when the screen asks for them (chart.showKpis), at the right of the pills.
function Chart.AddKpis(chart)
  chart.showKpis = true
  local kpis = {}
  for _, key in ipairs({ "Post", "Buy" }) do
    local card = K.Pill(chart.Styles, 80, "", 18)
    card:SetScript("OnClick", function()
      chart.ownStyle = nil
      Chart.SetStyle("hours") -- the hours behind the card
    end)
    card:Hide()
    kpis[key] = card
  end
  kpis.Post:SetPoint("RIGHT", chart.Styles, "RIGHT", 0, 0)
  chart.Kpis = kpis
  Chart.UpdateKpis(chart)
end

-- New hourly prices, or another clock: draw the hourly views again.
ns.Events.On("ConfigChanged", function(key)
  if key == "hourlyClock" then
    for _, chart in ipairs(Chart.All and Chart.All() or {}) do
      if chart:IsVisible() then
        Chart.Draw(chart)
      end
    end
  end
end)
