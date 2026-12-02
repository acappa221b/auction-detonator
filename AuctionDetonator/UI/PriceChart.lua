-- Auction Detonator: the price chart, in four views (the pills under the chart; the choice is kept):
--   * Classic: one point per day at the average price items SOLD at; a bar shows that day's lowest
--     to highest sold price. The dashed line is the average of the whole period: over it the line is
--     orange (dearer), under it blue (cheaper). The colours of the hourly charts (02/12/2026): blue =
--     cheaper, orange = dearer, purple dashes = the weekly reset; never the colour alone.
--   * Candle: each day a thin line from the lowest to the highest sale and a block from the day
--     before's average to this day's: orange when the price went up, blue when it went down. The same
--     dashed average line.
--   * Hours (UI/PriceChartHours.lua): the usual price at each hour of the day (24 bars), or on a wide
--     chart the 7 x 24 map of the week; from the market's hourly prices (Data/ItemHours.lua).
--   The 24h range works the same way, by the hour: many sales can come in one scan (the same second,
--   at different prices), and joined one by one they drew a zigzag.
--   * Selling ATM: what is on sale at the last search of the item (not the past days): one bar per
--     price, as long as the units on sale at it, cheapest on top; yours in orange.
-- Range pills (24h, 7d, 14d, 30d, 7d·h) on top, for Classic and Candle. 7d·h: the market price of each
-- hour of a week, with the days and the reset; arrows or Shift + mouse wheel change the week
-- (UI/PriceChartHours.lua). On the 7, 14 and 30 days, a purple dashed line at each weekly reset and what
-- it usually does to the price. On the left: the highest price, the average and the lowest.
-- Honest with little data: points are only joined when they are next to each other and there are
-- enough of them, otherwise they are dots with "Days with sales: 2 of 30". A sale far from the rest
-- never sets the scale (Chart.Scale): it sits on the edge, and the chart says its price.
--
-- With the Companion, Classic and Candle show the MARKET price of the last 30 days instead (the
-- price of the item at its auction house, hour by hour: Data/Companion.lua MarketPoints): a point
-- per hour in the 24h range, a point per day in the others, with the day's lowest and highest. The
-- title says which one it is. Without that history (no Companion, 100% local, an item it does not
-- have), what sold in your own scans, as before.
--
-- Every chart of the addon (this one and UI/LineChart.lua) works the same way: it fills the width
-- its screen gives it (the screen anchors its left and right), draws again when its size changes
-- (another window, scale or text size), and has the addon's look (rounded panel, orange pills, our
-- font). The size given to Create is only the size before the screen anchors it. Lines use a soft
-- texture (Media/LineSoft) and points a round one (Media/Dot): smooth at any scale and range.
local _, ns = ...

local Chart = {}
ns.PriceChart = Chart

local L = ns.L
local W = ns.Widgets
local F = ns.Util.FormatMoney

Chart.WEEK = 168 -- the "7d·h" range: a week, hour by hour
Chart.RANGES = { 1, 7, 14, 30, Chart.WEEK } -- 1 = the last 24 hours, by the hour
Chart.STYLES = { "classic", "candle", "hours", "selling" }

local MEDIA = "Interface\\AddOns\\AuctionDetonator\\Media\\"
Chart.LINE_TEXTURE = MEDIA .. "LineSoft"
Chart.DOT_TEXTURE = MEDIA .. "Dot"

local PAD_RIGHT, PAD_TOP, PAD_BOTTOM = 8, 26, 18
local PAD_BOTTOM_NARROW = 30 -- a narrow chart has no room for the first and last day next to the legend
local NARROW_WIDTH = 420
local NOTE_ROOM = 12 -- the line over the plot ("Days with sales: 2 of 30")
-- The price column on the left (highest, average, lowest; Selling ATM: one price a bar). 62 fits
-- two units ("12g 30s"); a price with gold, silver and copper is wider, and the column grows with
-- its widest price (chart.padLeft, FitPrices), up to PAD_LEFT_SHARE of the chart.
local PAD_LEFT = 62
local PAD_LEFT_SHARE = 0.45
local LINE_THICKNESS = 3.5 -- the soft texture's edges fade: this looks like a solid 2 px line
local DOT_SIZE = 7
local STYLE_ROW = 22 -- the pills under the chart
local HOURS = 24
local FEW_POINTS = 4 -- under this: dots, no lines
local MAX_GAP_DAYS, MAX_GAP_HOURS = 2, 3 -- a line never crosses a longer gap: nothing was seen there
local FAR_RATIO = 2.5 -- an average this many times over or under the middle price is far from the rest...
local FAR_UNITS = 0.2 -- ...when it is at most this share of the units (more than that is the market moving)
local BAND_RATIO = 1.5 -- a lowest or highest sale this far past the averages does not stretch the scale

-- Blue = cheaper, orange = dearer, purple = the reset (W.COLORS: they follow the theme).
local function Cheaper()
  return W.COLORS.cheaper
end
local function Dearer()
  return W.COLORS.dearer
end
local FLAT_COLOR = { 1, 0.8, 0.2 }
local AVG_COLOR = { 1, 1, 1, 0.55 }
local BAND_COLOR = { 1, 0.75, 0.1, 0.30 }
local GRID_COLOR = { 1, 1, 1, 0.07 }
local LEVEL_COLOR = { 0.35, 0.66, 1, 0.65 }

local charts = {} -- every chart, to redraw all when the range or the view changes

function Chart.All()
  return charts
end

local function DayLabel(day)
  return date("%d/%m", day * 86400 + 43200)
end

function Chart.Style()
  local style = ns.Config.Get("chartStyle")
  for _, known in ipairs(Chart.STYLES) do
    if known == style then
      return style
    end
  end
  return "classic"
end

-- The view of one chart: its own when it keeps one (the Sell tab: what is on sale first), else the
-- one every chart shares.
function Chart.StyleOf(chart)
  return chart and chart.ownStyle or Chart.Style()
end

---------------------------------------------------------------- pooled pieces

local function Pool(chart, key, create)
  chart.pools[key] = chart.pools[key] or { used = 0 }
  local pool = chart.pools[key]
  pool.used = pool.used + 1
  local object = pool[pool.used]
  if not object then
    object = create()
    pool[pool.used] = object
  end
  object:Show()
  return object
end

local function ResetPools(chart)
  for _, pool in pairs(chart.pools) do
    for i = 1, #pool do
      pool[i]:Hide()
    end
    pool.used = 0
  end
end

-- No snapping to the pixel grid: a soft line or dot keeps its shape at every UI scale.
local function Smooth(region)
  if region.SetSnapToPixelGrid then
    region:SetSnapToPixelGrid(false)
  end
  if region.SetTexelSnappingBias then
    region:SetTexelSnappingBias(0)
  end
end

-- A flat rectangle (grid, bars, candle bodies, the dashes): crisp, pixel for pixel.
local function Rect(chart, layer, x, y, width, height, color, alpha)
  local box = Pool(chart, "box" .. layer, function()
    return chart:CreateTexture(nil, layer)
  end)
  box:SetColorTexture(color[1], color[2], color[3], (color[4] or 1) * (alpha or 1))
  box:ClearAllPoints()
  box:SetPoint("BOTTOMLEFT", chart, "BOTTOMLEFT", x, y)
  box:SetSize(math.max(1, width), math.max(1, height))
  return box
end

-- A smooth line from (x1, y1) to (x2, y2), in pixels from the chart's bottom left.
local function Segment(chart, x1, y1, x2, y2, color, alpha)
  local line = Pool(chart, "line", function()
    local l = chart:CreateLine(nil, "ARTWORK")
    l:SetTexture(Chart.LINE_TEXTURE)
    l:SetThickness(LINE_THICKNESS)
    Smooth(l)
    return l
  end)
  line:SetVertexColor(color[1], color[2], color[3], alpha or 1)
  line:SetStartPoint("BOTTOMLEFT", chart, x1, y1)
  line:SetEndPoint("BOTTOMLEFT", chart, x2, y2)
  return line
end

local function Dot(chart, x, y, color, alpha, size)
  local dot = Pool(chart, "dot", function()
    local t = chart:CreateTexture(nil, "OVERLAY")
    t:SetTexture(Chart.DOT_TEXTURE)
    Smooth(t)
    return t
  end)
  dot:SetVertexColor(color[1], color[2], color[3], alpha or 1)
  dot:SetSize(size or DOT_SIZE, size or DOT_SIZE)
  dot:ClearAllPoints()
  dot:SetPoint("CENTER", chart, "BOTTOMLEFT", x, y)
  return dot
end

local function Label(chart, template)
  return Pool(chart, "label" .. template, function()
    return ns.Widgets.Readable(chart:CreateFontString(nil, "OVERLAY", W.FontFor(template)))
  end)
end

---------------------------------------------------------------- the tooltip

local function PointTooltip(owner, point)
  GameTooltip:SetOwner(owner, "ANCHOR_RIGHT")
  if point.lines then -- the hourly views: their own lines, { text, r, g, b } (the first is the title)
    for i, line in ipairs(point.lines) do
      if i == 1 then
        GameTooltip:SetText(line[1], line[2] or 1, line[3] or 1, line[4] or 1)
      else
        GameTooltip:AddLine(line[1], line[2] or 0.85, line[3] or 0.85, line[4] or 0.85, true)
      end
    end
    GameTooltip:Show()
    return
  end
  if point.level then
    local level = point.level
    GameTooltip:SetText(string.format(L["CHART_TIP_EACH"], F(level.price)), 1, 1, 1)
    GameTooltip:AddDoubleLine(L["CHART_TIP_UNITS"], tostring(level.units), 0.8, 0.8, 0.8, 1, 1, 1)
    if level.mine then
      GameTooltip:AddLine(L["CHART_TIP_YOURS"], 1, 0.6, 0.1)
    end
    local chart = owner:GetParent()
    if chart and chart.onPick then
      GameTooltip:AddLine(L["CHART_TIP_PICK"], 0.4, 0.9, 0.5)
    end
    GameTooltip:Show()
    return
  end
  local row = point.row
  GameTooltip:SetText(point.time and date("%H:%M", point.time) or (point.day and DayLabel(point.day)) or "", 1, 1, 1)
  if row and row.avg then
    GameTooltip:AddDoubleLine(row.market and L["CHART_TITLE_MARKET"] or L["CHART_AVG"], F(row.avg), 0.8, 0.8, 0.8, 1, 1, 1)
  end
  if row then
    GameTooltip:AddDoubleLine(L["CHART_LOW"], F(row.low), 0.8, 0.8, 0.8, 1, 1, 1)
    if row.high ~= row.low then
      GameTooltip:AddDoubleLine(L["CHART_HIGH"], F(row.high), 0.8, 0.8, 0.8, 1, 1, 1)
    end
    if not row.market then
      GameTooltip:AddDoubleLine(L["CHART_QTY"], tostring(row.qty or 0), 0.8, 0.8, 0.8, 1, 1, 1) -- units sold
    end
  else
    GameTooltip:AddLine(L["CHART_NO_SCAN"], 0.7, 0.7, 0.7)
  end
  GameTooltip:Show()
end

---------------------------------------------------------------- the data

-- The last 24 hours by the hour, oldest first: each hour its lowest, highest and average sale.
local function HourPoints(itemID)
  local now = time()
  local hours = {}
  for _, sale in ipairs(ns.DB.GetSoldEvents(itemID, HOURS)) do
    local ago = math.max(0, math.min(HOURS - 1, math.floor((now - sale.t) / 3600)))
    local qty = math.max(1, sale.qty or 1)
    local hour = hours[ago]
    if not hour then
      hour = { low = sale.price, high = sale.price, sum = 0, qty = 0, t = sale.t }
      hours[ago] = hour
    end
    hour.low = math.min(hour.low, sale.price)
    hour.high = math.max(hour.high, sale.price)
    hour.sum = hour.sum + sale.price * qty
    hour.qty = hour.qty + qty
    hour.t = math.max(hour.t, sale.t)
  end
  local points = {}
  for ago = HOURS - 1, 0, -1 do
    local hour = hours[ago]
    if hour then
      local avg = math.floor(hour.sum / hour.qty + 0.5)
      points[#points + 1] = { share = 1 - (ago + 0.5) / HOURS, slot = HOURS - 1 - ago, low = hour.low, high = hour.high,
        mid = avg, qty = hour.qty, time = hour.t,
        row = { avg = avg, low = hour.low, high = hour.high, qty = hour.qty } }
    end
  end
  return points
end

-- The points to draw: { share 0-1, slot (which hour or day), low, high, mid (average), qty, row (tooltip) }.
-- The second value is true when they are the market's price history from the Companion.
local function Points(itemID, days)
  local market = ns.Companion and ns.Companion.MarketPoints and ns.Companion.MarketPoints(itemID, days)
  if market then
    return market, true
  end
  if days == 1 then
    return HourPoints(itemID)
  end
  local points = {}
  for i, row in ipairs(ns.DB.GetHistoryRows(itemID, days)) do
    if row then
      points[#points + 1] = { share = (i - 1) / math.max(days - 1, 1), slot = i - 1, low = row.low, high = row.high,
        mid = row.avg, qty = row.qty or 1, row = row, day = row.day }
    end
  end
  return points
end
Chart.Points = Points

-- The average price of the period: every unit sold counts once.
function Chart.Average(points)
  local sum, units = 0, 0
  for _, point in ipairs(points) do
    local qty = math.max(1, point.qty or 1)
    sum = sum + (point.mid or point.low) * qty
    units = units + qty
  end
  return units > 0 and math.floor(sum / units + 0.5) or nil
end

-- The range the plot shows, so that one odd sale neither flattens nor twists the chart. Marks the
-- points far from the rest (point.far). Returns { low, high, average (without the far ones),
-- offLow, offHigh (the prices left out of the range, nil when none) }.
function Chart.Scale(points)
  local sorted, units = {}, 0
  for _, point in ipairs(points) do
    point.far = nil
    sorted[#sorted + 1] = point
    units = units + math.max(1, point.qty or 1)
  end
  table.sort(sorted, function(a, b)
    return (a.mid or a.low) < (b.mid or b.low)
  end)
  -- The middle price, by units: half of what sold went at this price or less.
  local middle, seen = nil, 0
  for _, point in ipairs(sorted) do
    seen = seen + math.max(1, point.qty or 1)
    if not middle and seen * 2 >= units then
      middle = point.mid or point.low
    end
  end
  local function Far(point)
    local price = point.mid or point.low
    return price > middle * FAR_RATIO or price < middle / FAR_RATIO
  end
  local farUnits = 0
  for _, point in ipairs(points) do
    if Far(point) then
      farUnits = farUnits + math.max(1, point.qty or 1)
    end
  end
  local kept = {}
  local low, high = math.huge, 0
  for _, point in ipairs(points) do
    if farUnits <= units * FAR_UNITS and Far(point) then
      point.far = true
    else
      local price = point.mid or point.low
      kept[#kept + 1] = point
      low, high = math.min(low, price), math.max(high, price)
    end
  end
  -- The lowest and highest sales widen the range, as long as they stay near the averages.
  local lowest, highest = low / BAND_RATIO, high * BAND_RATIO
  for _, point in ipairs(kept) do
    if point.low >= lowest then
      low = math.min(low, point.low)
    end
    if point.high <= highest then
      high = math.max(high, point.high)
    end
  end
  local scale = { low = low, high = high, average = Chart.Average(kept) }
  for _, point in ipairs(points) do
    if point.low < low then
      scale.offLow = math.min(scale.offLow or point.low, point.low)
    end
    if point.high > high then
      scale.offHigh = math.max(scale.offHigh or point.high, point.high)
    end
  end
  return scale
end

-- The average market price of an item over the last `days` days (default 7), from the Companion's
-- history: the very number of the chart's dashed line in that range, so the "7 days" value next to
-- the chart never says something else. Nil when the Companion has no history of the item.
function Chart.MarketAverage(itemID, days)
  local points, market = Points(itemID, days or 7)
  if not market or #points == 0 then
    return nil
  end
  return Chart.Scale(points).average
end

-- What is on sale, one line per price: { price, units, mine }, cheapest first.
function Chart.Levels(listings)
  local byPrice, levels = {}, {}
  for _, listing in ipairs(listings or {}) do
    local price = listing.unitPrice
    if price and price > 0 then
      local level = byPrice[price]
      if not level then
        level = { price = price, units = 0, mine = false }
        byPrice[price] = level
        levels[#levels + 1] = level
      end
      level.units = level.units + (listing.quantity or 1)
      level.mine = level.mine or listing.mine == true
    end
  end
  table.sort(levels, function(a, b)
    return a.price < b.price
  end)
  return levels
end

---------------------------------------------------------------- the legend (under the plot)

-- items = { { kind = "dot" | "bar" | "dash", color = {r,g,b}, text } }, centered at the bottom.
-- The first and last day stay at the corners only when the legend leaves them room.
-- chart.legendLeft: what sits at the left of the legend row (the week's arrows): the legend starts
-- after it. What does not fit is left out, from the last item.
local function Legend(chart, items)
  local parts, total = {}, 0
  local minLeft = chart.legendLeft or 0
  local room = (chart:GetWidth() or 0) - PAD_RIGHT - minLeft - 4
  for _, item in ipairs(items) do
    local text = Label(chart, "GameFontHighlightSmall")
    text:SetText(item.text)
    text:SetTextColor(item.color[1], item.color[2], item.color[3])
    local textWidth = text:GetStringWidth() or (#item.text * 5)
    local extra = (#parts > 0 and 10 or 0) + 12 + textWidth
    if total + extra > room then
      text:SetText("") -- no room: left out (the pooled label stays empty)
      break
    end
    parts[#parts + 1] = { item = item, text = text, width = 12 + textWidth }
    total = total + extra
  end
  local left = math.max(minLeft, math.floor((chart:GetWidth() - total) / 2))
  local x, y = left, 8
  for _, part in ipairs(parts) do
    local c = part.item.color
    if part.item.kind == "dash" then
      Rect(chart, "ARTWORK", x, y - 0.5, 3, 1, c)
      Rect(chart, "ARTWORK", x + 5, y - 0.5, 3, 1, c)
    elseif part.item.kind == "bar" then
      Rect(chart, "ARTWORK", x + 2, y - 4, 4, 8, c)
    else
      Dot(chart, x + 4, y, c, 1, 6)
    end
    part.text:ClearAllPoints()
    part.text:SetPoint("LEFT", chart, "BOTTOMLEFT", x + 11, y)
    x = x + part.width + 10
  end
  if chart.padBottom ~= PAD_BOTTOM then
    return -- the first and last day have their own row
  end
  local roomLeft = left - chart.padLeft - 6
  local roomRight = (chart:GetWidth() - PAD_RIGHT) - (left + total) - 6
  chart.FirstDay:SetShown(roomLeft >= (chart.FirstDay:GetStringWidth() or 30))
  chart.LastDay:SetShown(roomRight >= (chart.LastDay:GetStringWidth() or 30))
end

---------------------------------------------------------------- drawing

local function ClearLabels(chart)
  chart.MaxLabel:SetText("")
  chart.MidLabel:SetText("")
  chart.MinLabel:SetText("")
  chart.NowLabel:SetText("")
  chart.FirstDay:SetText("")
  chart.LastDay:SetText("")
  chart.Empty:SetText("")
  chart.Note:SetText("")
end

local function Plot(chart)
  local width = (chart:GetWidth() or 0) - chart.padLeft - PAD_RIGHT
  local height = (chart:GetHeight() or 0) - PAD_TOP - chart.padBottom
  return width, height
end

-- The price column for these prices: as wide as the widest of them (chart.padLeft, PAD_LEFT at
-- least), so no price leaves the chart on the left ("47g 88s 88c" ran over the border of a 62 px
-- column, 26/11/2026). Too wide for the chart (over PAD_LEFT_SHARE of it): the prices go short,
-- two units at most (chart.money). What starts at the plot's left edge moves with the column.
local function FitPrices(chart, prices)
  local limit = math.max(PAD_LEFT, math.floor((chart:GetWidth() or 0) * PAD_LEFT_SHARE))
  local function Need(money)
    local widest = 0
    for _, price in ipairs(prices) do
      chart.Measure:SetText(money(price))
      widest = math.max(widest, chart.Measure:GetStringWidth() or 0)
    end
    chart.Measure:SetText("")
    return math.ceil(widest) + 8 -- 4 from the chart's edge, 4 to the plot
  end
  local money, need = F, Need(F)
  if need > limit then
    money, need = ns.Util.FormatMoneyShort, Need(ns.Util.FormatMoneyShort)
  end
  chart.money = money
  chart.padLeft = math.max(PAD_LEFT, math.min(need, limit))
  chart.FirstDay:ClearAllPoints()
  chart.FirstDay:SetPoint("BOTTOMLEFT", chart.padLeft, chart.dayRow)
  chart.Note:ClearAllPoints()
  chart.Note:SetPoint("TOPLEFT", chart.padLeft, -PAD_TOP)
  chart.Note:SetPoint("TOPRIGHT", -PAD_RIGHT, -PAD_TOP)
  chart.Hover:ClearAllPoints()
  chart.Hover:SetPoint("BOTTOMLEFT", chart.padLeft - 4, PAD_BOTTOM - 4)
  chart.Hover:SetPoint("TOPRIGHT", -PAD_RIGHT + 4, -PAD_TOP + 4)
end

-- The grid: three faint lines.
local function Grid(chart, width, height)
  for g = 0, 2 do
    Rect(chart, "BACKGROUND", chart.padLeft, chart.padBottom + math.floor(g * height / 2), width, 1, GRID_COLOR)
  end
end

-- The dashed average line, and its value in the price column.
local function AverageLine(chart, y, width, average, alpha)
  local x = 0
  while x < width do
    Rect(chart, "ARTWORK", chart.padLeft + x, y - 0.5, math.min(6, width - x), 1, AVG_COLOR, alpha)
    x = x + 10
  end
  chart.MidLabel:ClearAllPoints()
  chart.MidLabel:SetPoint("RIGHT", chart, "BOTTOMLEFT", chart.padLeft - 4, y)
  chart.MidLabel:SetText(chart.money(average))
end

local function PriceColumn(chart, Y, low, high, average)
  local function Place(label, price)
    label:ClearAllPoints()
    label:SetPoint("RIGHT", chart, "BOTTOMLEFT", chart.padLeft - 4, Y(price))
    label:SetText(chart.money(price))
  end
  Place(chart.MaxLabel, high)
  if high ~= low then
    Place(chart.MinLabel, low)
  end
  -- The average shows on its own line (AverageLine): the highest or lowest gives way when too close.
  if average and math.abs(Y(high) - Y(average)) < 12 then
    chart.MaxLabel:SetText("")
  end
  if average and math.abs(Y(low) - Y(average)) < 12 then
    chart.MinLabel:SetText("")
  end
end

-- The line over the plot: how little was seen, and the prices left out of the range.
local function NoteText(count, days, scale, market)
  local parts = {}
  if count < FEW_POINTS and not market then
    parts[#parts + 1] = days == 1 and string.format(L["CHART_FEW_24H"], count)
      or string.format(L["CHART_FEW_DAYS"], count, days)
  end
  local off = {}
  if scale.offLow then
    off[#off + 1] = F(scale.offLow)
  end
  if scale.offHigh then
    off[#off + 1] = F(scale.offHigh)
  end
  if #off > 0 then
    parts[#parts + 1] = string.format(L["CHART_OFF_SCALE"], table.concat(off, ", "))
  end
  return table.concat(parts, "  ")
end

local function DrawHistory(chart, style, days)
  local points, market = Points(chart.itemID, days)
  chart.points = #points
  chart.market = market == true
  chart.Title:SetText(market and L["CHART_TITLE_MARKET"] or L["CHART_TITLE"])
  chart.FirstDay:SetText(days == 1 and L["CHART_24H_AGO"] or DayLabel(ns.DB.DayIndex(time()) - days + 1))
  chart.LastDay:SetText(days == 1 and L["CHART_NOW"] or L["CHART_TODAY"])
  -- No history in this period: a clean message. The "?" shows an example (faded) only when asked:
  -- a fake chart on top of a real item confused players.
  local sample = #points == 0 and chart.showExample == true
  chart.isSample = sample
  chart.Help:SetShown(#points == 0)
  chart.Help.Text:SetText(chart.showExample and L["CHART_EXAMPLE_HIDE"] or "?")
  chart.Help:SetWidth(chart.showExample and 46 or 18)
  chart.Help:SetSelected(chart.showExample == true)
  chart.Help:ClearAllPoints()
  if chart.showExample then
    chart.Help:SetPoint("TOPLEFT", chart.Title, "BOTTOMLEFT", 0, -2) -- out of the way of the example
  else
    chart.Help:SetPoint("TOP", chart.Empty, "BOTTOM", 0, -4)
  end
  if #points == 0 and not sample then
    chart.Empty:SetText(market and L["CHART_MARKET_NONE"] or (days == 1 and L["CHART_NONE_24H"] or L["CHART_NONE"]))
    return
  end
  if sample then
    for i, row in ipairs(ns.Demo.PriceRows(7)) do
      points[#points + 1] = { share = (i - 1) / 6, slot = i - 1, low = row.low, high = row.high,
        mid = math.floor((row.low + row.high) / 2), qty = 1 }
    end
    chart.Empty:SetText(L["CHART_EXAMPLE_TAG"])
  end
  local alpha = sample and 0.35 or 1

  local scale = Chart.Scale(points)
  local low, high, average = scale.low, scale.high, scale.average
  chart.low, chart.high, chart.middle = low, high, average
  local note = sample and "" or NoteText(#points, days, scale, market)
  chart.NowLabel:SetText(F(points[#points].mid or points[#points].low))
  local top, bottom = high, low
  if top == bottom then
    top, bottom = top * 1.1 + 1, math.max(0, bottom * 0.9)
  end
  local pad = (top - bottom) * 0.08
  top, bottom = top + pad, math.max(0, bottom - pad)

  FitPrices(chart, { high, low, average })
  local width, height = Plot(chart)
  if width < 20 or height < 20 then
    chart.hitPoints = {}
    return -- no room yet: OnSizeChanged draws it
  end
  chart.drawnWidth, chart.drawnHeight = chart:GetWidth(), chart:GetHeight()
  chart.Note:SetText(note)
  local plotHeight = note ~= "" and math.max(20, height - NOTE_ROOM) or height
  local function X(share)
    return chart.padLeft + share * width
  end
  -- A price out of the range sits on its edge: no line or block ever leaves the plot.
  local function Y(price)
    local clamped = math.max(bottom, math.min(top, price))
    return chart.padBottom + (clamped - bottom) / (top - bottom) * plotHeight
  end
  local function Zone(price)
    return (average and price < average) and Cheaper() or Dearer()
  end

  Grid(chart, width, height)
  PriceColumn(chart, Y, low, high, average)
  if average then
    AverageLine(chart, Y(average), width, average, alpha)
  end

  -- As wide as an hour or a day of the range, however few of them have sales.
  local slots = sample and 7 or (days == 1 and HOURS or days)
  local slot = width / slots
  local barWidth = math.max(3, math.min(slot * 0.55, 12))
  local maxGap = days == 1 and MAX_GAP_HOURS or MAX_GAP_DAYS
  local joined = #points >= FEW_POINTS
  chart.hitPoints = {}
  local previous
  for _, point in ipairs(points) do
    local price = point.mid or point.low
    local x, y = X(point.share), Y(price)
    chart.hitPoints[#chart.hitPoints + 1] = { x = x, y = y,
      row = (not sample and point.row) or nil, day = point.day, time = point.time }
    if point.far then
      -- Far from the rest: a mark on the edge, joined to nothing. Its price is in the note and the tooltip.
      Dot(chart, x, y, FLAT_COLOR, alpha, DOT_SIZE)
    elseif style == "candle" then
      -- A thin line from the lowest to the highest sale; a block from the last average to this one.
      local before = previous and previous.price or price
      local color = price > before and Dearer() or (price < before and Cheaper() or FLAT_COLOR)
      Rect(chart, "BORDER", math.floor(x - 0.5), Y(point.low), 1, Y(point.high) - Y(point.low), color, alpha)
      local y1, y2 = Y(math.min(before, price)), Y(math.max(before, price))
      Rect(chart, "ARTWORK", x - barWidth / 2, y1, barWidth, math.max(2, y2 - y1), color, alpha)
      previous = { price = price }
    else
      -- Classic: the lowest to highest, then the line and the point in the color of its zone.
      if point.high ~= point.low then
        Rect(chart, "BORDER", x - barWidth / 2, Y(point.low), barWidth, Y(point.high) - Y(point.low), BAND_COLOR, alpha)
      end
      if previous and joined and point.slot - previous.slot <= maxGap then
        Segment(chart, previous.x, previous.y, x, y, Zone((previous.price + price) / 2), alpha * 0.95)
      end
      Dot(chart, x, y, Zone(price), alpha, slot < 8 and 5 or DOT_SIZE)
      previous = { x = x, y = y, price = price, slot = point.slot }
    end
  end

  -- The weekly resets of the period (purple dashes) and what a reset usually does (the market's
  -- hours only: Data/ItemHours.lua).
  local reset = (market and not sample and Chart.ResetMarks) and Chart.ResetMarks(chart, days, X, plotHeight) or nil

  local items
  if style == "candle" then
    items = {
      { kind = "bar", color = Dearer(), text = L["CHART_LEGEND_UP"] },
      { kind = "bar", color = Cheaper(), text = L["CHART_LEGEND_DOWN"] },
      { kind = "dash", color = AVG_COLOR, text = L["CHART_LEGEND_AVG"] },
    }
  else
    items = {
      { kind = "dot", color = Dearer(), text = L["CHART_LEGEND_OVER"] },
      { kind = "dot", color = Cheaper(), text = L["CHART_LEGEND_UNDER"] },
      { kind = "dash", color = AVG_COLOR, text = L["CHART_LEGEND_AVG"] },
    }
  end
  if reset then
    items[#items + 1] = reset
  end
  Legend(chart, items)
end

-- Selling ATM: what is on sale at the last search, one bar per price, cheapest on top.
local function DrawSelling(chart)
  chart.Help:Hide()
  chart.isSample = false
  local levels = Chart.Levels(chart.listings)
  chart.levels = levels
  local units = 0
  for _, level in ipairs(levels) do
    units = units + level.units
  end
  chart.Title:SetText(L["CHART_SELLING_TITLE"])
  chart.FirstDay:Hide()
  chart.LastDay:Hide()
  if #levels == 0 then
    chart.Empty:SetText(chart.listings and L["CHART_SELLING_NONE"] or L["CHART_SELLING_WAIT"])
    return
  end
  chart.NowLabel:SetText(string.format(L["CHART_SELLING_UNITS"], units))
  local _, height = Plot(chart)
  local rowHeight = 13
  local rows = math.max(1, math.floor(height / rowHeight))
  local shown = math.min(rows, #levels)
  local most = 0
  local prices = {}
  for i = 1, shown do
    most = math.max(most, levels[i].units)
    prices[i] = levels[i].price
  end
  -- The price column as wide as the prices shown: the bars start after it.
  FitPrices(chart, prices)
  local width = Plot(chart)
  if width < 20 or height < 20 then
    return
  end
  chart.drawnWidth, chart.drawnHeight = chart:GetWidth(), chart:GetHeight()
  local left = chart.padLeft
  local mineColor = W.COLORS.accent
  local barRoom = width - 54 -- room for the units after the longest bar
  for i = 1, shown do
    local level = levels[i]
    local yTop = chart.padBottom + height - (i - 1) * rowHeight
    local yMid = yTop - rowHeight / 2
    local barWidth = math.max(2, level.units / most * barRoom)
    Rect(chart, "ARTWORK", left, yTop - rowHeight + 2, barWidth, rowHeight - 4,
      level.mine and mineColor or LEVEL_COLOR)
    local price = Label(chart, "GameFontHighlightSmall")
    price:SetText(chart.money(level.price))
    price:SetTextColor(1, 1, 1)
    price:ClearAllPoints()
    price:SetPoint("RIGHT", chart, "BOTTOMLEFT", left - 4, yMid)
    local count = Label(chart, "GameFontDisableSmall")
    count:SetText(tostring(level.units) .. (level.mine and ("  " .. L["CHART_LEGEND_YOU"]) or ""))
    if level.mine then
      count:SetTextColor(mineColor[1], mineColor[2], mineColor[3])
    else
      count:SetTextColor(0.66, 0.65, 0.63)
    end
    count:ClearAllPoints()
    count:SetPoint("LEFT", chart, "BOTTOMLEFT", left + barWidth + 4, yMid)
    chart.hitPoints[#chart.hitPoints + 1] = { x = left + barWidth / 2, y = yMid, level = level }
  end
  local items = { { kind = "bar", color = LEVEL_COLOR, text = L["CHART_LEGEND_CHEAPEST"] } }
  for _, level in ipairs(levels) do
    if level.mine then
      items[#items + 1] = { kind = "bar", color = mineColor, text = L["CHART_LEGEND_YOU"] }
      break
    end
  end
  if #levels > shown then
    items[#items + 1] = { kind = "dash", color = AVG_COLOR,
      text = string.format(L["CHART_SELLING_MORE"], #levels - shown) }
  end
  Legend(chart, items)
  chart.FirstDay:Hide()
  chart.LastDay:Hide()
end

-- True when the item has the market's hourly prices (the Companion's 720 hours): 7d·h and Hours need them.
function Chart.HasHours(itemID)
  local id = tonumber(itemID)
  return id ~= nil and ns.Companion ~= nil and ns.Companion.MarketHistory ~= nil
    and ns.Companion.MarketHistory(id) ~= nil
end

-- The range pills from the right: the ones shown side by side, with no hole where one is hidden.
local function PlaceRanges(chart, shown)
  local previous
  for index = #Chart.RANGES, 1, -1 do
    local button = chart.RangeButtons[Chart.RANGES[index]]
    button:SetShown(shown[Chart.RANGES[index]] == true)
    if button:IsShown() then
      button:ClearAllPoints()
      if previous then
        button:SetPoint("RIGHT", previous, "LEFT", -2, 0)
      else
        button:SetPoint("TOPRIGHT", -5, -4)
      end
      previous = button
    end
  end
  return previous
end

-- What sits at the top right (the range pills, or the Hours view's pills): the title's price ends
-- before it.
local function PlaceNow(chart, leftmost)
  chart.NowLabel:ClearAllPoints()
  chart.NowLabel:SetPoint("LEFT", chart.Title, "RIGHT", 8, 0)
  if leftmost then
    chart.NowLabel:SetPoint("RIGHT", leftmost, "LEFT", -6, 0)
  else
    chart.NowLabel:SetPoint("RIGHT", chart, "TOPRIGHT", -PAD_RIGHT, -12)
  end
end

function Chart.Draw(chart)
  local style = Chart.StyleOf(chart)
  local days = ns.Config.Get("chartDays") or 7
  local hours = Chart.HasHours(chart.itemID)
  if days == Chart.WEEK and not hours then
    days = 7 -- 7d·h needs the hours: the 7 days instead (the choice is kept for the next item)
  end
  local selling = style == "selling"
  local hourStyle = style == "hours"
  local week = days == Chart.WEEK and not selling and not hourStyle
  local tall = hourStyle or week -- a row for the hours or the days over the legend
  chart.padBottom = (tall or (chart:GetWidth() or 0) < NARROW_WIDTH) and PAD_BOTTOM_NARROW or PAD_BOTTOM
  chart.dayRow = chart.padBottom == PAD_BOTTOM and 3 or 17
  chart.legendLeft = nil
  chart.LastDay:ClearAllPoints()
  chart.LastDay:SetPoint("BOTTOMRIGHT", -PAD_RIGHT, chart.dayRow)
  FitPrices(chart, {}) -- the usual price column, until the style knows its prices
  ResetPools(chart)
  chart.hitPoints = {}
  chart.levels = nil
  ClearLabels(chart)
  local shown = {}
  for _, value in ipairs(Chart.RANGES) do
    -- What is on sale now has no days; the Hours view has its own pills; 7d·h needs the hours.
    shown[value] = not selling and not hourStyle and (value ~= Chart.WEEK or hours)
  end
  for value, button in pairs(chart.RangeButtons) do
    button:SetSelected(value == days)
  end
  local leftmost = PlaceRanges(chart, shown)
  for key, button in pairs(chart.StyleButtons) do
    button:SetSelected(key == style)
  end
  if Chart.HoursChrome then
    leftmost = Chart.HoursChrome(chart, hourStyle, week) or leftmost
  end
  PlaceNow(chart, leftmost)
  chart.Title:SetText(L["CHART_TITLE"])
  chart.FirstDay:Show()
  chart.LastDay:Show()
  if Chart.UpdateKpis then
    Chart.UpdateKpis(chart)
  end
  if selling then
    DrawSelling(chart)
    return
  end
  if not chart.itemID then
    chart.Help:Hide()
    return
  end
  if hourStyle then
    chart.Help:Hide()
    Chart.DrawHours(chart)
    return
  end
  if week then
    chart.Help:Hide()
    Chart.DrawWeek(chart, style)
    return
  end
  DrawHistory(chart, style, days)
end

---------------------------------------------------------------- the mouse

-- The point nearest to (x, y), in pixels from the chart's bottom left. The height counts as much
-- as the width: two sales a minute apart (60s and 1s) are two points, each with its tooltip.
function Chart.NearestPoint(chart, x, y)
  local best, bestDistance
  for _, point in ipairs(chart.hitPoints or {}) do
    local dx, dy = point.x - x, point.y - y
    local distance = dx * dx + dy * dy
    if not bestDistance or distance < bestDistance then
      best, bestDistance = point, distance
    end
  end
  return best
end

-- One mouse area over the whole plot: the tooltip follows the point nearest to the cursor, with
-- a ring on it. (One area per point overlapped: a point next to another could not be reached.)
local function BuildHover(chart)
  local hover = CreateFrame("Frame", nil, chart)
  hover:EnableMouse(true) -- over the plot: FitPrices places it, with the price column
  local ring = chart:CreateTexture(nil, "OVERLAY", nil, 1)
  ring:SetTexture(Chart.DOT_TEXTURE)
  ring:SetSize(11, 11)
  ring:SetVertexColor(1, 1, 1, 0.9)
  ring:Hide()
  local shown
  local function Track()
    if chart.isSample then
      return -- the faded example has no real days to tell about
    end
    if not (GetCursorPosition and chart.GetLeft and chart:GetLeft() and chart.GetEffectiveScale) then
      return
    end
    local cx, cy = GetCursorPosition()
    local scale = chart:GetEffectiveScale()
    local point = Chart.NearestPoint(chart, cx / scale - chart:GetLeft(), cy / scale - chart:GetBottom())
    if point and point ~= shown then
      shown = point
      ring:ClearAllPoints()
      ring:SetPoint("CENTER", chart, "BOTTOMLEFT", point.x, point.y)
      ring:SetShown(not point.level)
      PointTooltip(hover, point)
    end
  end
  hover:SetScript("OnEnter", function(self)
    shown = nil
    self:SetScript("OnUpdate", Track)
    Track()
  end)
  hover:SetScript("OnLeave", function(self)
    self:SetScript("OnUpdate", nil)
    shown = nil
    ring:Hide()
    GameTooltip:Hide()
  end)
  -- What is on sale: a click on a price puts it in the price box (chart.onPick).
  hover:SetScript("OnMouseUp", function()
    if shown and shown.level and chart.onPick then
      chart.onPick(shown.level.price)
    end
  end)
  return hover
end

---------------------------------------------------------------- range and view

local function RedrawAll()
  for _, chart in ipairs(charts) do
    if chart:IsVisible() then
      Chart.Draw(chart)
    end
  end
end

function Chart.SetRange(days)
  ns.Config.Set("chartDays", days)
  RedrawAll()
end

-- Classic, Candle or Selling ATM, for every chart (the choice is kept).
function Chart.SetStyle(style)
  ns.Config.Set("chartStyle", style)
  RedrawAll()
end

-- A small pill: orange when picked, dark otherwise (the addon's segmented look).
local function Pill(parent, width, text, height)
  local button = CreateFrame("Button", nil, parent)
  button:SetSize(width, height or 18)
  button.Bg = button:CreateTexture(nil, "BACKGROUND")
  button.Bg:SetAllPoints()
  W.RoundTexture(button.Bg)
  button.Text = ns.Widgets.Readable(button:CreateFontString(nil, "OVERLAY", W.FontFor("GameFontHighlightSmall")))
  button.Text:SetPoint("CENTER")
  button.Text:SetText(text)
  function button:SetSelected(selected)
    local C = W.COLORS
    local fill = selected and C.accent or C.chip
    self.Bg:SetVertexColor(fill[1], fill[2], fill[3], 1)
    local color = selected and C.accentText or C.text
    self.Text:SetTextColor(color[1], color[2], color[3])
  end
  button:SetScript("OnEnter", function(self)
    if self.tipTitle then
      GameTooltip:SetOwner(self, "ANCHOR_TOP")
      GameTooltip:SetText(self.tipTitle, 1, 1, 1)
      if self.tipText then
        GameTooltip:AddLine(self.tipText, 0.85, 0.85, 0.85, true)
      end
      GameTooltip:Show()
    end
  end)
  button:SetScript("OnLeave", function()
    GameTooltip:Hide()
  end)
  button:SetSelected(false)
  return button
end
Chart.Pill = Pill

local function RangeButton(chart, days)
  local text = days == 1 and L["RANGE_24H"] or (days == Chart.WEEK and L["RANGE_WEEK_HOURS"])
    or string.format(L["RANGE_DAYS"], days)
  local button = Pill(chart, 34, text)
  button:SetWidth(math.max(34, (button.Text:GetStringWidth() or 30) + 12))
  if days == Chart.WEEK then
    button.tipTitle, button.tipText = L["RANGE_WEEK_HOURS_TITLE"], L["RANGE_WEEK_HOURS_TIP"]
  end
  button:SetScript("OnClick", function()
    chart.weekBack = 0 -- 7d·h starts at this week
    Chart.SetRange(days)
  end)
  return button
end

-- The three pills under the chart: Classic, Candle, Selling ATM.
local STYLE_TEXT = {
  classic = { "CHART_STYLE_CLASSIC", "CHART_STYLE_CLASSIC_TIP" },
  candle = { "CHART_STYLE_CANDLE", "CHART_STYLE_CANDLE_TIP" },
  hours = { "CHART_STYLE_HOURS", "CHART_STYLE_HOURS_TIP" },
  selling = { "CHART_STYLE_SELLING", "CHART_STYLE_SELLING_TIP" },
}

local function StyleRow(chart)
  local row = CreateFrame("Frame", nil, chart)
  row:SetPoint("TOPLEFT", chart, "BOTTOMLEFT", 0, -4)
  row:SetPoint("TOPRIGHT", chart, "BOTTOMRIGHT", 0, -4)
  row:SetHeight(STYLE_ROW - 4)
  chart.StyleButtons = {}
  local previous
  for _, style in ipairs(Chart.STYLES) do
    local text = L[STYLE_TEXT[style][1]]
    local button = Pill(row, 70, text, 18)
    button:SetWidth(math.max(62, (button.Text:GetStringWidth() or 50) + 22))
    button.tipTitle, button.tipText = text, L[STYLE_TEXT[style][2]]
    button:SetScript("OnClick", function()
      if chart.ownStyle then
        chart.ownStyle = style
        Chart.Draw(chart)
      else
        Chart.SetStyle(style)
      end
    end)
    if previous then
      button:SetPoint("LEFT", previous, "RIGHT", 4, 0)
    else
      button:SetPoint("LEFT", row, "LEFT", 0, 0)
    end
    chart.StyleButtons[style] = button
    previous = button
  end
  -- Too narrow for the names with their room: less room around each one (never cut).
  row:SetScript("OnSizeChanged", function(self)
    local width = self:GetWidth() or 0
    local natural = 0
    for _, style in ipairs(Chart.STYLES) do
      natural = natural + math.max(62, (chart.StyleButtons[style].Text:GetStringWidth() or 50) + 22) + 4
    end
    for _, style in ipairs(Chart.STYLES) do
      local button = chart.StyleButtons[style]
      local textWidth = button.Text:GetStringWidth() or 50
      button:SetWidth(natural <= width and math.max(62, textWidth + 22) or (textWidth + 12))
    end
    if Chart.UpdateKpis then
      Chart.UpdateKpis(chart)
    end
  end)
  return row
end

-- The pieces UI/PriceChartHours.lua draws with (the same pools, labels and legend).
Chart.Kit = {
  Rect = Rect, Segment = Segment, Dot = Dot, Label = Label, Legend = Legend, Plot = Plot,
  FitPrices = FitPrices, Grid = Grid, AverageLine = AverageLine, PriceColumn = PriceColumn,
  DayLabel = DayLabel, Cheaper = Cheaper, Dearer = Dearer, Pill = Pill,
  AVG_COLOR = AVG_COLOR, GRID_COLOR = GRID_COLOR, FLAT_COLOR = FLAT_COLOR,
  PAD_RIGHT = PAD_RIGHT, PAD_TOP = PAD_TOP, PAD_LEFT = PAD_LEFT, NOTE_ROOM = NOTE_ROOM,
  NARROW_WIDTH = NARROW_WIDTH,
}

---------------------------------------------------------------- building

-- height: the chart itself; the pills under it take Chart.STYLE_ROW more. Anchor what comes under
-- the chart to chart.Styles.
Chart.STYLE_ROW = STYLE_ROW

function Chart.Create(parent, width, height)
  local chart = CreateFrame("Frame", nil, parent)
  chart:SetSize(width, height) -- until the screen anchors its left and right
  chart.pools = {}

  -- The addon's panel: dark, rounded, a thin border.
  chart.Skin = W.Skin(chart, W.COLORS.panel, W.COLORS.border, true, -8)

  chart.Title = ns.Widgets.Readable(chart:CreateFontString(nil, "OVERLAY", W.FontFor("GameFontNormalSmall")))
  chart.Title:SetPoint("TOPLEFT", 8, -6)
  chart.Title:SetText(L["CHART_TITLE"])
  chart.Title:SetWordWrap(false)

  chart.RangeButtons = {}
  local shown = {}
  for _, days in ipairs(Chart.RANGES) do
    chart.RangeButtons[days] = RangeButton(chart, days)
    shown[days] = true
  end
  local previous = PlaceRanges(chart, shown)

  -- Next to the title: the last sold price (Selling ATM: the units on sale). Title and price never
  -- run into the range pills (PlaceNow, at each drawing).
  chart.NowLabel = ns.Widgets.Readable(chart:CreateFontString(nil, "OVERLAY", W.FontFor("GameFontHighlightSmall")))
  chart.NowLabel:SetPoint("LEFT", chart.Title, "RIGHT", 8, 0)
  chart.NowLabel:SetPoint("RIGHT", previous, "LEFT", -6, 0)
  chart.NowLabel:SetJustifyH("LEFT")
  chart.NowLabel:SetWordWrap(false)
  -- On the left: highest, average, lowest.
  chart.MaxLabel = ns.Widgets.Readable(chart:CreateFontString(nil, "OVERLAY", W.FontFor("GameFontHighlightSmall")))
  chart.MaxLabel:SetJustifyH("RIGHT")
  chart.MidLabel = ns.Widgets.Readable(chart:CreateFontString(nil, "OVERLAY", W.FontFor("GameFontDisableSmall")))
  chart.MidLabel:SetJustifyH("RIGHT")
  chart.MinLabel = ns.Widgets.Readable(chart:CreateFontString(nil, "OVERLAY", W.FontFor("GameFontHighlightSmall")))
  chart.MinLabel:SetJustifyH("RIGHT")
  chart.FirstDay = ns.Widgets.Readable(chart:CreateFontString(nil, "OVERLAY", W.FontFor("GameFontDisableSmall")))
  chart.LastDay = ns.Widgets.Readable(chart:CreateFontString(nil, "OVERLAY", W.FontFor("GameFontDisableSmall")))
  -- Over the plot: how little was seen, and the prices out of its range.
  chart.Note = ns.Widgets.Readable(chart:CreateFontString(nil, "OVERLAY", W.FontFor("GameFontDisableSmall")))
  chart.Note:SetJustifyH("RIGHT") -- over the plot: FitPrices places it, with the price column
  chart.Note:SetWordWrap(false)
  chart.Empty = ns.Widgets.Readable(chart:CreateFontString(nil, "OVERLAY", W.FontFor("GameFontDisable")))
  chart.Empty:SetPoint("LEFT", 10, -4)
  chart.Empty:SetPoint("RIGHT", -10, -4)
  chart.Empty:SetJustifyH("CENTER")
  -- "?": shows (and hides) an example of a filled chart, only when there is nothing to show. It
  -- sits under the "no sales" text, where nothing else is.
  chart.Help = Pill(chart, 18, "?")
  chart.Help:SetPoint("TOP", chart.Empty, "BOTTOM", 0, -4)
  chart.Help.tipTitle = "?"
  chart.Help.tipText = L["CHART_EXAMPLE_TIP"]
  chart.Help:SetScript("OnClick", function()
    chart.showExample = not chart.showExample
    Chart.Draw(chart)
  end)
  chart.Help:Hide()
  chart.Hover = BuildHover(chart)
  -- Never seen: it measures the prices of the price column (FitPrices), in their font.
  chart.Measure = ns.Widgets.Readable(chart:CreateFontString(nil, "OVERLAY", W.FontFor("GameFontHighlightSmall")))
  chart.Measure:SetPoint("TOPLEFT", 0, 0)
  chart.Measure:SetAlpha(0)
  chart.padLeft, chart.padBottom, chart.dayRow, chart.money = PAD_LEFT, PAD_BOTTOM, 3, F
  FitPrices(chart, {})
  chart.Styles = StyleRow(chart)
  if Chart.BuildHours then
    Chart.BuildHours(chart) -- the Hours view's pills, the week's arrows, the Buy page's two cards
  end

  function chart:SetItem(itemID)
    if itemID ~= self.itemID then
      self.showExample = false -- a new item never starts with the example
      self.listings = nil      -- what is on sale belongs to the item
    end
    self.itemID = itemID
    Chart.Draw(self)
  end

  -- What a search of the item found on sale (Selling ATM). nil: not searched yet.
  function chart:SetListings(listings)
    self.listings = listings
    if Chart.StyleOf(self) == "selling" then
      Chart.Draw(self)
    end
  end

  chart:SetScript("OnShow", function(self)
    Chart.Draw(self)
  end)
  -- Another size (window, scale, text size): draw again for it.
  chart:SetScript("OnSizeChanged", function(self)
    if self:IsVisible() then
      Chart.Draw(self)
    end
  end)
  charts[#charts + 1] = chart
  return chart
end

ns.Events.On("ScanFinished", function()
  for _, chart in ipairs(charts) do
    if chart:IsVisible() and chart.itemID then
      Chart.Draw(chart)
    end
  end
end)
