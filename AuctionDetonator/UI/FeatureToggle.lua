-- AuctionDetonator: the Feature Toggle page (Game Menu > Options > AddOns > Auction Detonator >
-- Feature Toggle). One box per feature (Core/Features.lua), in groups, two columns. A feature that
-- depends on another one goes grey while that one is off. A screen of the auction house works after
-- a /reload: the page shows the button for it.
local _, ns = ...

local Toggle = {}
ns.FeatureToggle = Toggle

local L = ns.L
local W = ns.Widgets

local PAGE_WIDTH = 610
local COLUMN_WIDTH = 284
local COLUMNS = {
  { x = 16, groups = { "ah", "mail", "vendor" } },
  { x = 322, groups = { "crafting", "tooltip", "other" } },
}
local INDENT = 18
local ROW_HEIGHT = 22
local RELOAD_TAG = "  |cff8c8c8c/reload|r"

local function Depth(feature)
  local depth = 0
  while feature.parent do
    depth = depth + 1
    feature = ns.Features.Find(feature.parent)
  end
  return depth
end

local function RowHeight(row)
  return math.max(ROW_HEIGHT, row.Check.Label:GetStringHeight() + 2)
end

-- The page itself: the settings canvas holds it (or our small window, when the game has no sub-page).
function Toggle.Build()
  local panel = CreateFrame("Frame")
  panel.name = L["FEAT_TITLE"]
  panel.Rows = {}
  local rows = panel.Rows

  local scroll = CreateFrame("ScrollFrame", nil, panel)
  scroll:SetPoint("TOPLEFT", 0, 0)
  scroll:SetPoint("BOTTOMRIGHT", -14, 0)
  local content = CreateFrame("Frame", nil, scroll)
  content:SetSize(PAGE_WIDTH, 1)
  scroll:SetScrollChild(content)
  panel.Scroll = scroll
  panel.Content = content

  local bar = W.ScrollBar(panel)
  bar:SetPoint("TOPRIGHT", -4, -4)
  bar:SetPoint("BOTTOMRIGHT", -4, 4)
  bar:SetValueStep(1)
  bar:SetMinMaxValues(0, 0)
  bar:SetScript("OnValueChanged", function(_, value)
    scroll:SetVerticalScroll(value)
  end)
  bar:Hide()
  panel.ScrollBar = bar
  scroll:EnableMouseWheel(true)
  scroll:SetScript("OnMouseWheel", function(_, delta)
    local low, high = bar:GetMinMaxValues()
    bar:SetValue(math.max(low or 0, math.min(high or 0, (bar:GetValue() or 0) - delta * 30)))
  end)

  local title = W.Text(content, "GameFontNormalLarge", L["FEAT_TITLE"])
  title:SetPoint("TOPLEFT", COLUMNS[1].x, -14)
  local hint = W.Text(content, "GameFontHighlightSmall", L["FEAT_HINT"])
  hint:SetPoint("TOPLEFT", title, "BOTTOMLEFT", 0, -6)
  hint:SetWidth(PAGE_WIDTH - COLUMNS[1].x * 2)
  hint:SetWordWrap(true)
  hint:SetJustifyH("LEFT")

  -- The two columns: a title for each group, then its boxes (a box that depends on another one
  -- a bit to the right).
  local bottoms = {}
  for c, column in ipairs(COLUMNS) do
    local previous
    for g, group in ipairs(column.groups) do
      local head = W.Text(content, "GameFontNormal", L["FEAT_GROUP_" .. string.upper(group)])
      if previous then
        head:SetPoint("TOPLEFT", previous, "BOTTOMLEFT", 4 - previous.indent, -10)
      else
        head:SetPoint("TOPLEFT", hint, "BOTTOMLEFT", column.x - COLUMNS[1].x, -12)
      end
      local anchor, anchorIndent = head, 0
      for _, feature in ipairs(ns.Features.LIST) do
        if feature.group == group then
          local indent = Depth(feature) * INDENT
          local width = COLUMN_WIDTH - indent
          local name = L[feature.label]
          local row = CreateFrame("Frame", nil, content)
          row:SetSize(width, ROW_HEIGHT)
          row:SetPoint("TOPLEFT", anchor, "BOTTOMLEFT", indent - anchorIndent - (anchor == head and 4 or 0),
            anchor == head and -2 or 0)
          row.indent = indent
          row.feature = feature
          row.Check = W.Checkbox(row, name .. (feature.reload and RELOAD_TAG or ""), function()
            return ns.Features.Get(feature.id)
          end, function(value)
            ns.Features.Set(feature.id, value)
            Toggle.Refresh()
          end)
          row.Check:SetPoint("LEFT", 0, 0)
          row.Check.Label:SetWidth(width - 28)
          row.Check.Label:SetWordWrap(true)
          row.Check.Label:SetJustifyH("LEFT")
          W.Tooltip(row.Check, name, L[ns.Features.TipKey(feature.id)])
          rows[#rows + 1] = row
          panel["Check_" .. feature.id] = row.Check
          anchor, anchorIndent = row, indent
        end
      end
      previous = anchor
      previous.indent = anchorIndent
      if g == #column.groups then
        bottoms[c] = anchor
      end
    end
  end

  -- Under the columns: what an empty auction house means, and the buttons.
  local band = CreateFrame("Frame", nil, content)
  band:SetSize(PAGE_WIDTH - COLUMNS[1].x * 2, 1)
  band:SetPoint("TOPLEFT", content, "TOPLEFT", COLUMNS[1].x, -400)
  panel.Band = band
  local noScreens = W.Text(content, "GameFontNormalSmall", L["FEAT_NO_SCREENS"])
  noScreens:SetPoint("TOPLEFT", band, "BOTTOMLEFT", 0, -4)
  noScreens:SetWidth(band:GetWidth())
  noScreens:SetWordWrap(true)
  noScreens:SetJustifyH("LEFT")
  noScreens:SetTextColor(1, 0.6, 0.2)
  panel.NoScreens = noScreens
  local allOn = W.Button(content, L["FEAT_ALL_ON"], 180, 22, function()
    ns.Features.AllOn()
    Toggle.Refresh()
  end)
  allOn:SetPoint("TOPLEFT", noScreens, "BOTTOMLEFT", 0, -8)
  panel.AllOn = allOn
  local reload = W.Button(content, L["FEAT_RELOAD_NOW"], 180, 22, ns.Features.Reload)
  reload:SetPoint("LEFT", allOn, "RIGHT", 6, 0)
  W.Tooltip(reload, L["FEAT_RELOAD_NOW"], L["FEAT_RELOAD_TIP"])
  panel.Reload = reload

  function panel.Refresh()
    for _, row in ipairs(rows) do
      local feature = row.feature
      local free = not feature.parent or ns.Features.IsOn(feature.parent)
      row.Check:SetChecked(ns.Features.Get(feature.id))
      row.Check:SetEnabled(free)
      if free then
        row.Check.Label:SetTextColor(1, 1, 1)
      else
        row.Check.Label:SetTextColor(0.5, 0.5, 0.5)
      end
    end
    noScreens:SetShown(ns.Features.ScreensOn() == 0)
    reload:SetShown(ns.Features.ReloadNeeded())
  end

  -- The text decides how tall the lines are, so the page is measured each time it shows.
  function panel.Fit()
    for _, row in ipairs(rows) do
      row:SetHeight(RowHeight(row))
    end
    local top, leftEnd, rightEnd = content:GetTop(), bottoms[1]:GetBottom(), bottoms[2]:GetBottom()
    if not (top and leftEnd and rightEnd) then
      return
    end
    band:SetPoint("TOPLEFT", content, "TOPLEFT", COLUMNS[1].x, -(top - math.min(leftEnd, rightEnd) + 8))
    local bottom = allOn:GetBottom()
    if not bottom then
      return
    end
    content:SetHeight(top - bottom + 8)
    local range = math.max(0, content:GetHeight() - scroll:GetHeight())
    bar:SetMinMaxValues(0, range)
    bar:SetValue(math.min(bar:GetValue() or 0, range))
    bar:SetShown(range > 1)
  end
  panel:SetScript("OnShow", function()
    panel.Refresh()
    panel.Fit()
    C_Timer.After(0, panel.Fit)
  end)
  panel:SetScript("OnSizeChanged", panel.Fit)
  Toggle.panel = panel
  panel.Refresh()
  return panel
end

function Toggle.Refresh()
  if Toggle.panel then
    Toggle.panel.Refresh()
  end
end

-- Plan B (a game without settings sub-pages): the same page in a small window of ours.
local window
function Toggle.ShowWindow()
  if not window then
    window = CreateFrame("Frame", "AuctionDetonatorFeatureToggle", UIParent, "BasicFrameTemplateWithInset")
    window:SetSize(PAGE_WIDTH + 30, 560)
    window:SetPoint("CENTER")
    window:SetFrameStrata("DIALOG")
    window:SetToplevel(true)
    window:EnableMouse(true)
    window:SetMovable(true)
    window:RegisterForDrag("LeftButton")
    window:SetScript("OnDragStart", window.StartMoving)
    window:SetScript("OnDragStop", window.StopMovingOrSizing)
    ns.Widgets.Movable(window, "AuctionDetonatorFeatureToggle")
    window.Title = ns.Widgets.Readable(window:CreateFontString(nil, "OVERLAY", "GameFontHighlight"))
    window.Title:SetPoint("TOP", 0, -5)
    window.Title:SetText("Auction Detonator")
    local panel = Toggle.panel or Toggle.Build()
    panel:SetParent(window)
    panel:ClearAllPoints()
    panel:SetPoint("TOPLEFT", 6, -26)
    panel:SetPoint("BOTTOMRIGHT", -6, 6)
    panel:Show()
    W.CloseOnEscape("AuctionDetonatorFeatureToggle") -- Esc closes it
  end
  window:Show()
  Toggle.Refresh()
  return window
end

ns.Events.On("FeatureChanged", function()
  Toggle.Refresh()
end)
