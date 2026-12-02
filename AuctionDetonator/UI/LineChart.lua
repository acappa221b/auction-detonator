-- AuctionDetonator: a chart with several lines and a legend. Click a legend entry to hide a line.
-- Used by the Goblin Vault (money) and the Smart Goblin's Manual (examples).
-- Like the price chart (UI/PriceChart.lua): it fills the width its screen gives it, draws again
-- when its size changes, and has the addon's look.
--
-- chart:SetData({ days = { dayIndex... }, series = { { key, label, color = {r,g,b}, values = {...} } } }, isSample)
local _, ns = ...

local Chart = {}
ns.LineChart = Chart

local L = ns.L
local W = ns.Widgets
local F = ns.Util.FormatMoney

local PAD_LEFT, PAD_RIGHT, PAD_TOP, PAD_BOTTOM = 8, 8, 24, 16

local function DayLabel(day)
  return date("%d/%m", day * 86400 + 43200)
end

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

local function ColumnTooltip(hit)
  local chart = hit.chart
  local data = chart.data
  GameTooltip:SetOwner(hit, "ANCHOR_RIGHT")
  GameTooltip:SetText(DayLabel(data.days[hit.index]), 1, 1, 1)
  for _, series in ipairs(data.series) do
    if not chart.hidden[series.key] then
      local c = series.color
      GameTooltip:AddDoubleLine(series.label, F(series.values[hit.index] or 0), c[1], c[2], c[3], 1, 1, 1)
    end
  end
  if chart.isSample then
    GameTooltip:AddLine(L["SAMPLE_TIP"], 0.7, 0.7, 0.7, true)
  end
  GameTooltip:Show()
end

local function DrawLegend(chart)
  local x = PAD_LEFT
  for _, series in ipairs(chart.data.series) do
    local entry = Pool(chart, "legend", function()
      local b = CreateFrame("Button", nil, chart)
      b:SetHeight(14)
      b.Swatch = b:CreateTexture(nil, "ARTWORK")
      b.Swatch:SetSize(10, 10)
      b.Swatch:SetPoint("LEFT")
      b.Text = ns.Widgets.Readable(b:CreateFontString(nil, "OVERLAY", W.FontFor("GameFontHighlightSmall")))
      b.Text:SetPoint("LEFT", b.Swatch, "RIGHT", 3, 0)
      b:SetScript("OnClick", function(self)
        local c = self.chart
        c.hidden[self.key] = not c.hidden[self.key] or nil
        Chart.Draw(c)
      end)
      return b
    end)
    entry.chart, entry.key = chart, series.key
    local c = series.color
    local alpha = chart.hidden[series.key] and 0.25 or 1
    entry.Swatch:SetColorTexture(c[1], c[2], c[3], alpha)
    entry.Text:SetText(series.label)
    entry.Text:SetAlpha(alpha)
    local width = 16 + (entry.Text:GetStringWidth() or 40)
    entry:SetWidth(width)
    entry:ClearAllPoints()
    entry:SetPoint("TOPLEFT", chart, "TOPLEFT", x, -5)
    x = x + width + 10
  end
end

function Chart.Draw(chart)
  ResetPools(chart)
  local data = chart.data
  if not data or #data.days == 0 then
    return
  end
  DrawLegend(chart)

  local count = #data.days
  local low, high = 0, 1
  for _, series in ipairs(data.series) do
    if not chart.hidden[series.key] then
      for i = 1, count do
        local v = series.values[i] or 0
        low = math.min(low, v)
        high = math.max(high, v)
      end
    end
  end
  local pad = (high - low) * 0.08
  local top, bottom = high + pad, low - (low < 0 and pad or 0)
  chart.MaxLabel:SetText(F(math.floor(high)))
  chart.MinLabel:SetText(low < 0 and ("-" .. F(-math.floor(low))) or F(0))
  chart.FirstDay:SetText(DayLabel(data.days[1]))
  chart.LastDay:SetText(L["CHART_TODAY"])
  chart.Sample:SetShown(chart.isSample == true)

  local width = (chart:GetWidth() or 0) - PAD_LEFT - PAD_RIGHT
  local height = (chart:GetHeight() or 0) - PAD_TOP - PAD_BOTTOM
  if width < 20 or height < 20 then
    return -- no room yet: OnSizeChanged draws it
  end
  local step = count > 1 and width / (count - 1) or 0
  local function X(i)
    return PAD_LEFT + (i - 1) * step
  end
  local function Y(v)
    return PAD_BOTTOM + (v - bottom) / (top - bottom) * height
  end

  -- Zero line.
  local zero = Pool(chart, "grid", function()
    local l = chart:CreateLine(nil, "BACKGROUND")
    l:SetThickness(1)
    l:SetColorTexture(1, 1, 1, 0.15)
    return l
  end)
  zero:SetStartPoint("BOTTOMLEFT", chart, PAD_LEFT, Y(0))
  zero:SetEndPoint("BOTTOMLEFT", chart, PAD_LEFT + width, Y(0))

  local alpha = chart.isSample and 0.45 or 1
  for _, series in ipairs(data.series) do
    if not chart.hidden[series.key] then
      local c = series.color
      for i = 2, count do
        local line = Pool(chart, "line", function()
          local l = chart:CreateLine(nil, "ARTWORK")
          l:SetTexture(ns.PriceChart.LINE_TEXTURE) -- the same smooth line as the price chart
          l:SetThickness(3.5)
          if l.SetSnapToPixelGrid then
            l:SetSnapToPixelGrid(false)
          end
          if l.SetTexelSnappingBias then
            l:SetTexelSnappingBias(0)
          end
          return l
        end)
        line:SetVertexColor(c[1], c[2], c[3], alpha)
        line:SetStartPoint("BOTTOMLEFT", chart, X(i - 1), Y(series.values[i - 1] or 0))
        line:SetEndPoint("BOTTOMLEFT", chart, X(i), Y(series.values[i] or 0))
      end
    end
  end

  for i = 1, count do
    local hit = Pool(chart, "hit", function()
      local h = CreateFrame("Frame", nil, chart)
      h:EnableMouse(true)
      h:SetScript("OnEnter", ColumnTooltip)
      h:SetScript("OnLeave", function()
        GameTooltip:Hide()
      end)
      return h
    end)
    hit.chart, hit.index = chart, i
    hit:ClearAllPoints()
    hit:SetSize(math.max(step, 4), height)
    hit:SetPoint("BOTTOM", chart, "BOTTOMLEFT", X(i), PAD_BOTTOM)
  end
end

function Chart.Create(parent, width, height)
  local chart = CreateFrame("Frame", nil, parent)
  chart:SetSize(width, height) -- until the screen anchors its left and right
  chart.pools, chart.hidden = {}, {}

  chart.Skin = W.Skin(chart, W.COLORS.panel, W.COLORS.border, true, -8)

  chart.MaxLabel = ns.Widgets.Readable(chart:CreateFontString(nil, "OVERLAY", W.FontFor("GameFontDisableSmall")))
  chart.MaxLabel:SetPoint("TOPRIGHT", -PAD_RIGHT, -6)
  chart.MinLabel = ns.Widgets.Readable(chart:CreateFontString(nil, "OVERLAY", W.FontFor("GameFontDisableSmall")))
  chart.MinLabel:SetPoint("BOTTOMRIGHT", -PAD_RIGHT, PAD_BOTTOM + 2)
  chart.FirstDay = ns.Widgets.Readable(chart:CreateFontString(nil, "OVERLAY", W.FontFor("GameFontDisableSmall")))
  chart.FirstDay:SetPoint("BOTTOMLEFT", PAD_LEFT, 2)
  chart.LastDay = ns.Widgets.Readable(chart:CreateFontString(nil, "OVERLAY", W.FontFor("GameFontDisableSmall")))
  chart.LastDay:SetPoint("BOTTOMRIGHT", -PAD_RIGHT, 2)
  chart.Sample = ns.Widgets.Readable(chart:CreateFontString(nil, "OVERLAY", W.FontFor("GameFontNormalHuge")))
  chart.Sample:SetPoint("CENTER")
  chart.Sample:SetText(L["SAMPLE"])
  chart.Sample:SetAlpha(0.25)
  chart.Sample:Hide()

  function chart:SetData(data, isSample)
    self.data = data
    self.isSample = isSample
    Chart.Draw(self)
  end
  chart:SetScript("OnSizeChanged", function(self)
    if self:IsVisible() then
      Chart.Draw(self)
    end
  end)
  return chart
end
