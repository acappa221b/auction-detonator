-- AuctionDetonator: the Filters panel of the Buy tab.
-- Categories come from the game's own auction house tree (AuctionCategories), so they match
-- WoW: Forever exactly: weapon types, armor by material and slot, consumables, trade goods,
-- reagents, recipes... Plus minimum quality, level range, "usable by me" and "exact name".
local _, ns = ...

local FP = {}
ns.FilterPanel = FP

local L = ns.L
local W = ns.Widgets
local Plain = ns.Compat.Plain

local ROW_HEIGHT = 18
local ROWS = 13

local FALLBACK_CLASSES = { "Weapon", "Armor", "Container", "Consumable", "Tradegoods", "Projectile", "Quiver",
  "Recipe", "Reagent", "Questitem", "Miscellaneous" }

---------------------------------------------------------------- category tree

local function Categories()
  local list = {}
  if type(AuctionCategories) == "table" and #AuctionCategories > 0 then
    for _, category in ipairs(AuctionCategories) do
      local isToken = category.flags and category.flags.WOW_TOKEN_FLAG
      if not isToken and category.name then
        list[#list + 1] = category
      end
    end
    return list
  end
  -- The Blizzard tree is missing: one level built from item classes.
  local classes = Enum and Enum.ItemClass or {}
  for _, key in ipairs(FALLBACK_CLASSES) do
    local classID = classes[key]
    if classID then
      local name = C_Item and C_Item.GetItemClassInfo and Plain(C_Item.GetItemClassInfo(classID))
      list[#list + 1] = { name = name or key, filters = { { classID = classID } } }
    end
  end
  return list
end
FP.Categories = Categories

-- Visible rows: the open branches of the tree.
local function Flatten(categories, depth, expanded, out, parentPath)
  for _, category in ipairs(categories) do
    local path = parentPath and (parentPath .. " > " .. category.name) or category.name
    local children = category.subCategories
    out[#out + 1] = {
      category = category,
      depth = depth,
      path = path,
      hasChildren = children ~= nil and #children > 0,
      expanded = expanded[category] == true,
    }
    if children and expanded[category] then
      Flatten(children, depth + 1, expanded, out, path)
    end
  end
  return out
end

---------------------------------------------------------------- filters

local function QualityOptions()
  local f = (Enum and Enum.AuctionHouseFilter) or {}
  local ladder = { f.PoorQuality, f.CommonQuality, f.UncommonQuality, f.RareQuality, f.EpicQuality,
    f.LegendaryQuality, f.ArtifactQuality }
  local function From(index)
    local out = {}
    for i = index, #ladder do
      if ladder[i] then
        out[#out + 1] = ladder[i]
      end
    end
    return out
  end
  return {
    { value = false, label = L["QUALITY_ANY"] },
    { value = From(2), label = L["QUALITY_COMMON"] },
    { value = From(3), label = L["QUALITY_UNCOMMON"] },
    { value = From(4), label = L["QUALITY_RARE"] },
    { value = From(5), label = L["QUALITY_EPIC"] },
  }
end

-- The query parts for Market.Search.
function FP.GetQuery(panel)
  local filters = {}
  for _, filter in ipairs(panel.Quality:GetValue() or {}) do
    filters[#filters + 1] = filter
  end
  local f = (Enum and Enum.AuctionHouseFilter) or {}
  if panel.usable and f.UsableOnly then
    filters[#filters + 1] = f.UsableOnly
  end
  if panel.exact and f.ExactMatch then
    filters[#filters + 1] = f.ExactMatch
  end
  local category = panel.selected
  if category and category.implicitFilter then
    filters[#filters + 1] = category.implicitFilter
  end
  return {
    filters = filters,
    classFilters = category and category.filters or {},
    minLevel = tonumber(panel.MinLevel:GetText()) or 0,
    maxLevel = tonumber(panel.MaxLevel:GetText()) or 0,
    exact = panel.exact,
  }
end

-- How many filters are on, and the category path.
function FP.Summary(panel)
  local count = 0
  if panel.selected then
    count = count + 1
  end
  if panel.Quality:GetValue() then
    count = count + 1
  end
  if (tonumber(panel.MinLevel:GetText()) or 0) > 0 or (tonumber(panel.MaxLevel:GetText()) or 0) > 0 then
    count = count + 1
  end
  if panel.usable then
    count = count + 1
  end
  if panel.exact then
    count = count + 1
  end
  return count, panel.selectedPath
end

-- Best-effort local check, for close names the game's own search did not return.
function FP.Matches(panel, itemID)
  local category = panel.selected
  if category and category.filters and #category.filters > 0 and C_Item and C_Item.GetItemInfoInstant then
    local _, _, _, _, _, classID, subClassID = C_Item.GetItemInfoInstant(itemID)
    classID, subClassID = Plain(classID), Plain(subClassID)
    local invType = C_Item.GetItemInventoryTypeByID and Plain(C_Item.GetItemInventoryTypeByID(itemID))
    if classID then
      local ok = false
      for _, filter in ipairs(category.filters) do
        if filter.classID == classID
          and (filter.subClassID == nil or filter.subClassID == subClassID)
          and (filter.inventoryType == nil or invType == nil or filter.inventoryType == invType) then
          ok = true
          break
        end
      end
      if not ok then
        return false
      end
    end
  end
  local info = ns.Compat.GetItemBasics(itemID, true)
  if info then
    local minQuality = panel.Quality.index and panel.Quality.index - 1 or 0 -- 0 any, 1 common+ ...
    if minQuality > 0 and (info.quality or 1) < minQuality then
      return false
    end
  end
  if C_Item and C_Item.GetItemInfo then
    local level = Plain(select(5, C_Item.GetItemInfo(itemID)))
    local minLevel = tonumber(panel.MinLevel:GetText()) or 0
    local maxLevel = tonumber(panel.MaxLevel:GetText()) or 0
    if level and ((minLevel > 0 and level < minLevel) or (maxLevel > 0 and level > maxLevel)) then
      return false
    end
  end
  return true
end

---------------------------------------------------------------- building

local function Refresh(panel)
  local rows = { { category = false, depth = 0, path = nil, hasChildren = false } }
  Flatten(Categories(), 0, panel.expanded, rows)
  panel.List:SetData(rows, true)
end

function FP.Reset(panel)
  panel.selected, panel.selectedPath = nil, nil
  panel.expanded = {}
  panel.Quality:SetValue(false)
  panel.MinLevel:SetText("")
  panel.MaxLevel:SetText("")
  panel.usable, panel.exact = false, false
  panel.Usable:SetChecked(false)
  panel.Exact:SetChecked(false)
  Refresh(panel)
  if panel.onChange then
    panel.onChange()
  end
end

-- onApply() runs the search. onChange() updates the "Filters" button text.
function FP.Create(parent, onApply, onChange)
  local panel = CreateFrame("Frame", nil, parent, "TooltipBackdropTemplate")
  panel:SetWidth(250)
  -- Above the result list (same window, so the list rows would draw over a "HIGH" panel).
  panel:SetFrameStrata("DIALOG")
  -- Moving the screen between the Auction Detonator window and the game's window gave the panel the
  -- window's layer again: it showed mixed with the list and under the item page, in both. Now
  -- its layer is fixed, and on each show it goes well above the screen it covers.
  if panel.SetFixedFrameStrata then
    panel:SetFixedFrameStrata(true)
  end
  panel:HookScript("OnShow", function(self)
    if self.SetFixedFrameStrata then
      self:SetFixedFrameStrata(false)
    end
    self:SetFrameStrata("DIALOG")
    if self.SetFixedFrameStrata then
      self:SetFixedFrameStrata(true)
    end
    local base = parent.GetFrameLevel and parent:GetFrameLevel() or 0
    self:SetFrameLevel(math.min(9000, base + 300))
    if self.Raise then
      self:Raise()
    end
  end)
  panel:SetToplevel(true)
  panel:EnableMouse(true)
  panel.expanded = {}
  panel.onChange = onChange

  -- A solid background of its own (the flat look hides the template's "Bg"): nothing shows through.
  panel.Fill = panel:CreateTexture(nil, "BACKGROUND", nil, -6)
  panel.Fill:SetPoint("TOPLEFT", 3, -3)
  panel.Fill:SetPoint("BOTTOMRIGHT", -3, 3)
  panel.Fill:SetColorTexture(0.06, 0.05, 0.03, 1)

  local title = W.Text(panel, "GameFontNormal", L["FILTERS"])
  title:SetPoint("TOPLEFT", 10, -8)
  local close = W.Button(panel, "X", 22, 20, function()
    panel:Hide()
  end)
  close:SetPoint("TOPRIGHT", -6, -5)

  local catLabel = W.Text(panel, "GameFontNormalSmall", L["FILTER_CATEGORY"])
  catLabel:SetPoint("TOPLEFT", title, "BOTTOMLEFT", 0, -8)

  panel.List = W.ScrollList(panel, ROW_HEIGHT, ROWS, function(row)
    row.Selected = row:CreateTexture(nil, "BACKGROUND")
    row.Selected:SetAllPoints()
    row.Selected:SetColorTexture(0.85, 0.6, 0.05, 0.35)
    row.Toggle = W.Text(row, "GameFontHighlightSmall")
    row.Toggle:SetWidth(12)
    row.Name = W.Text(row, "GameFontHighlightSmall")
    row.Name:SetPoint("LEFT", row.Toggle, "RIGHT", 2, 0)
    row.Name:SetPoint("RIGHT", row, "RIGHT", -2, 0)
    row:SetScript("OnClick", function(self)
      local data = self.data
      if not data then
        return
      end
      if data.category then
        if data.hasChildren then
          panel.expanded[data.category] = not panel.expanded[data.category] or nil
        end
        panel.selected, panel.selectedPath = data.category, data.path
      else
        panel.selected, panel.selectedPath = nil, nil
      end
      Refresh(panel)
      if panel.onChange then
        panel.onChange()
      end
    end)
  end, function(row, data)
    row.Toggle:ClearAllPoints()
    row.Toggle:SetPoint("LEFT", 2 + data.depth * 12, 0)
    if data.hasChildren then
      row.Toggle:SetText(data.expanded and "-" or "+")
    else
      row.Toggle:SetText("")
    end
    row.Name:SetText(data.category and data.category.name or L["CATEGORY_ALL"])
    local selected = (data.category or nil) == panel.selected
    row.Selected:SetShown(selected)
  end)
  -- From the bottom up: the buttons, then the checkboxes, level and quality. The category list
  -- takes the room that is left (only the rows that fit), so nothing sits on top of a button.
  local clear = W.Button(panel, L["CLEAR"], 100, 22, function()
    FP.Reset(panel)
  end)
  clear:SetPoint("BOTTOMLEFT", 10, 10)
  local apply = W.Button(panel, L["SEARCH"], 110, 22, function()
    panel:Hide()
    onApply()
  end)
  apply:SetPoint("BOTTOMRIGHT", -10, 10)

  local qualityLabel = W.Text(panel, "GameFontNormalSmall", L["FILTER_QUALITY"])
  panel.Quality = W.CycleButton(panel, 130, QualityOptions(), function()
    if panel.onChange then
      panel.onChange()
    end
  end)
  panel.Quality:SetPoint("LEFT", qualityLabel, "RIGHT", 8, 0)

  local levelLabel = W.Text(panel, "GameFontNormalSmall", L["FILTER_LEVEL"])
  panel.MinLevel = CreateFrame("EditBox", nil, panel, "InputBoxTemplate")
  panel.MinLevel:SetSize(30, 20)
  panel.MinLevel:SetPoint("LEFT", levelLabel, "RIGHT", 10, 0)
  local dash = W.Text(panel, "GameFontNormalSmall", "-")
  dash:SetPoint("LEFT", panel.MinLevel, "RIGHT", 4, 0)
  panel.MaxLevel = CreateFrame("EditBox", nil, panel, "InputBoxTemplate")
  panel.MaxLevel:SetSize(30, 20)
  panel.MaxLevel:SetPoint("LEFT", dash, "RIGHT", 8, 0)
  for _, box in ipairs({ panel.MinLevel, panel.MaxLevel }) do
    box:SetNumeric(true)
    box:SetAutoFocus(false)
    box:SetMaxLetters(2)
    box:SetScript("OnEnterPressed", function(self)
      self:ClearFocus()
      onApply()
    end)
    box:SetScript("OnEscapePressed", function(self)
      self:ClearFocus()
    end)
    box:SetScript("OnTextChanged", function(_, userInput)
      if userInput and panel.onChange then
        panel.onChange()
      end
    end)
  end

  panel.Usable = W.Checkbox(panel, L["FILTER_USABLE"], function()
    return panel.usable == true
  end, function(value)
    panel.usable = value
    if panel.onChange then
      panel.onChange()
    end
  end)
  panel.Exact = W.Checkbox(panel, L["FILTER_EXACT"], function()
    return panel.exact == true
  end, function(value)
    panel.exact = value
    if panel.onChange then
      panel.onChange()
    end
  end)

  panel.Exact:SetPoint("BOTTOMLEFT", clear, "TOPLEFT", -4, 8)
  panel.Usable:SetPoint("BOTTOMLEFT", panel.Exact, "TOPLEFT", 0, 2)
  levelLabel:SetPoint("BOTTOMLEFT", panel.Usable, "TOPLEFT", 4, 10)
  qualityLabel:SetPoint("BOTTOMLEFT", levelLabel, "TOPLEFT", 0, 16)
  panel.List:SetPoint("TOPLEFT", catLabel, "BOTTOMLEFT", 0, -4)
  panel.List:SetPoint("BOTTOMLEFT", qualityLabel, "TOPLEFT", 0, 12)
  panel.List:SetWidth(230)
  panel.List:SetScript("OnSizeChanged", function(list)
    list:FitRows()
  end)
  panel:SetScript("OnShow", function()
    Refresh(panel)
    panel.List:FitRows()
  end)
  Refresh(panel)
  panel:Hide()
  return panel
end
