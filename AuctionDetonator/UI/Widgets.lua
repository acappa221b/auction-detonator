-- AuctionDetonator: small UI building blocks. Plain frames and Blizzard templates only.
local _, ns = ...

local W = {}
ns.Widgets = W

local L = ns.L

-- The button grows to fit its text (never under the width asked): a fixed width cut long words
-- in other languages or ran them over its edge.
local function FitText(button)
  local fs = button.GetFontString and button:GetFontString()
  local width = fs and fs:GetStringWidth()
  if width and width > 0 and button.minWidth then
    button:SetWidth(math.max(button.minWidth, math.ceil(width) + (button.Arrow and 36 or 20)))
  end
end
W.FitText = FitText

-- Every button that grows with its text. A font that changes after the text (the clean font of the
-- Auction Detonator window, the Text size option) fits them again: "All professions" in the clean
-- font ran over the arrow and under Refresh (13/11/2026).
local fitButtons = setmetatable({}, { __mode = "k" })

function W.Button(parent, text, width, height, onClick)
  local button = CreateFrame("Button", nil, parent, "UIPanelButtonTemplate")
  button:SetSize(width or 100, height or 22)
  button.minWidth = width or 100
  fitButtons[button] = true
  if button.HookScript then
    button:HookScript("OnShow", FitText)
  end
  local setText = button.SetText
  function button:SetText(value)
    setText(self, value)
    FitText(self)
  end
  button:SetText(text or "")
  if onClick then
    button:SetScript("OnClick", onClick)
  end
  return button
end

-- Our own copy of each game font, so the "Text size" option grows or shrinks every text of the
-- addon (and nothing of Blizzard's).
local scaledFonts = {}
W.TEXT_SCALE_MIN, W.TEXT_SCALE_MAX = 0.8, 1.4

-- Inside the Auction Detonator window our texts use a clean font instead of the game's fancy one: Inter
-- (SIL Open Font License 1.1, Media/Fonts/Inter-LICENSE.txt), medium for text, semibold for titles.
-- Item names keep the game's font (W.ItemText). Not for Asian clients: their own font has the characters.
local FONT_DIR = "Interface\\AddOns\\AuctionDetonator\\Media\\Fonts\\"
W.FLAT_FONT = FONT_DIR .. "Inter-Medium.ttf"
W.FLAT_FONT_BOLD = FONT_DIR .. "Inter-SemiBold.ttf"
W.FLAT_FONT_SIZE = 1
local flatFonts = false
local flatOwners = {} -- the windows that want the clean font now ("ah", "mail")

local function CanUseFlatFont()
  local locale = GetLocale and GetLocale() or "enUS"
  return locale ~= "zhCN" and locale ~= "zhTW" and locale ~= "koKR"
end

-- The text color of one of our fonts in the theme in use (UI/Theme.lua): its own color, made
-- readable on a light ground. A light ground also takes the shadow away (it smudged the dark text).
local function ApplyFontColor(entry)
  local Theme = ns.Theme
  local color = entry.color or entry.baseColor
  if color and entry.font.SetTextColor then
    local r, g, b = color[1], color[2], color[3]
    if Theme then
      r, g, b = Theme.Ink(r, g, b)
    end
    entry.font:SetTextColor(r, g, b)
  end
  if Theme and Theme.IsLight() and entry.font.SetShadowOffset then
    entry.font:SetShadowOffset(0, 0)
  end
end

local function ApplyFont(entry)
  local ok, value = pcall(ns.Config.Get, "textScale") -- before the options load: normal size
  local scale = math.max(W.TEXT_SCALE_MIN, math.min(W.TEXT_SCALE_MAX, ok and value or 1))
  W.ApplyFontSize(entry, scale)
  ApplyFontColor(entry)
end

-- The size and the face of one of our fonts.
function W.ApplyFontSize(entry, scale)
  if entry.path and entry.size then
    -- SetFont says false when the file is not there (an update that needs a game restart):
    -- then the game's font, never an empty text.
    local file = entry.bold and W.FLAT_FONT_BOLD or W.FLAT_FONT
    if (flatFonts or entry.clean) and not entry.gameFont and CanUseFlatFont()
      and entry.font:SetFont(file, entry.size * scale * W.FLAT_FONT_SIZE, "") ~= false then
      -- The clean font has no shadow and no outline: the dark text of an orange button looked
      -- blurred with them. Item names (the game's font) keep theirs: the WoW feel of the lists.
      if entry.font.SetShadowOffset then
        entry.font:SetShadowOffset(0, 0)
      end
      return
    end
    entry.font:SetFont(entry.path, entry.size * scale, entry.flags or "")
    if entry.font.SetShadowOffset and entry.shadowX then
      entry.font:SetShadowOffset(entry.shadowX, entry.shadowY)
    end
  end
end

-- The color a font got from the game's template, kept to follow the theme.
local function BaseColor(base)
  if base and base.GetTextColor then
    local r, g, b = base:GetTextColor()
    if type(r) == "number" then
      return { r, g, b }
    end
  end
  return nil
end

-- gameFont: always the game's font (item names), only the size follows the option.
-- color: { r, g, b } for the text (the dark text of an orange button).
local function ScaledFont(template, gameFont, color, clean)
  template = template or "GameFontHighlight"
  local base = _G[template]
  if not (CreateFont and base and base.GetFont) then
    return template
  end
  local key = (gameFont and "Item" or "") .. (color and "Dark" or "") .. (clean and "Clean" or "") .. template
  local entry = scaledFonts[key]
  if not entry then
    local name = "AuctionDetonatorFont" .. key
    local font = CreateFont(name)
    font:CopyFontObject(base)
    if color and font.SetTextColor then
      font:SetTextColor(color[1], color[2], color[3])
    end
    local path, size, flags = base:GetFont()
    local shadowX, shadowY
    if base.GetShadowOffset then
      shadowX, shadowY = base:GetShadowOffset()
    end
    entry = { font = font, name = name, path = path, size = size, flags = flags, gameFont = gameFont, clean = clean,
      bold = template:find("Large") ~= nil or template:find("Huge") ~= nil, shadowX = shadowX, shadowY = shadowY,
      color = color, baseColor = BaseColor(base) }
    scaledFonts[key] = entry
    ApplyFont(entry)
  end
  return entry.name
end

function W.FontFor(template)
  return ScaledFont(template, false)
end

-- Always the clean font: a window that stays on the screen while the game's own windows are in use
-- (Goblin Gossip) cannot ask W.SetFlatFonts for it, every text of ours would change with it.
function W.CleanFontFor(template)
  return ScaledFont(template, false, nil, true)
end

-- The font for an item's name: the game's own, also in the Auction Detonator window.
function W.ItemFontFor(template)
  return ScaledFont(template, true)
end

-- A font of our own size (page titles, panel titles, big numbers): the template's look at size
-- points; the "Text size" option and the clean font apply to it too.
function W.SizedFont(template, size, bold)
  local key = "Sized" .. template .. size .. (bold and "B" or "")
  local entry = scaledFonts[key]
  if not entry then
    local base = _G[template] or _G.GameFontHighlight
    if not (CreateFont and base and base.GetFont) then
      return template
    end
    local name = "AuctionDetonatorFont" .. key
    local font = CreateFont(name)
    font:CopyFontObject(base)
    local path, _, flags = base:GetFont()
    local shadowX, shadowY
    if base.GetShadowOffset then
      shadowX, shadowY = base:GetShadowOffset()
    end
    entry = { font = font, name = name, path = path, size = size, flags = flags, bold = bold == true,
      shadowX = shadowX, shadowY = shadowY, baseColor = BaseColor(base) }
    scaledFonts[key] = entry
    ApplyFont(entry)
  end
  return entry.name
end

-- Dark text (on an orange button).
function W.DarkFontFor(template)
  return ScaledFont(template, false, W.COLORS.accentText)
end

function W.ApplyTextScale()
  for _, entry in pairs(scaledFonts) do
    ApplyFont(entry)
  end
  for button in pairs(fitButtons) do
    FitText(button)
  end
end

-- The clean font (on) for every text of ours, or the game's font back. owner: the window that
-- asks ("ah" or "mail"); the clean font stays while one of them still wants it.
function W.SetFlatFonts(on, owner)
  flatOwners[owner or "ah"] = on == true or nil
  local want = next(flatOwners) ~= nil
  if want ~= flatFonts then
    flatFonts = want
    W.ApplyTextScale()
  end
end

function W.IsFlatFonts()
  return flatFonts
end

-- [-] 100% [+]: a value with a step, kept in an option. format(value) gives the text.
function W.Stepper(parent, label, key, step, low, high, onChange)
  local frame = CreateFrame("Frame", nil, parent)
  frame:SetSize(260, 24)
  frame.Label = W.Text(frame, "GameFontHighlight", label)
  frame.Label:SetPoint("LEFT", 0, 0)
  frame.Label:SetWidth(140)
  local function Set(value)
    value = math.max(low, math.min(high, math.floor(value * 100 + 0.5) / 100))
    ns.Config.Set(key, value)
    frame.Value:SetText(string.format("%d%%", math.floor(value * 100 + 0.5)))
    if onChange then
      onChange(value)
    end
  end
  frame.Minus = W.Button(frame, "-", 24, 20, function()
    Set((ns.Config.Get(key) or 1) - step)
  end)
  frame.Minus:SetPoint("LEFT", frame.Label, "RIGHT", 4, 0)
  frame.Value = W.Text(frame, "GameFontNormal", "100%", "CENTER")
  frame.Value:SetWidth(48)
  frame.Value:SetPoint("LEFT", frame.Minus, "RIGHT", 2, 0)
  frame.Plus = W.Button(frame, "+", 24, 20, function()
    Set((ns.Config.Get(key) or 1) + step)
  end)
  frame.Plus:SetPoint("LEFT", frame.Value, "RIGHT", 2, 0)
  frame:SetScript("OnShow", function()
    frame.Value:SetText(string.format("%d%%", math.floor((ns.Config.Get(key) or 1) * 100 + 0.5)))
  end)
  frame.Set = Set
  return frame
end

function W.Text(parent, template, text, justify)
  local fs = W.Readable(parent:CreateFontString(nil, "OVERLAY", W.FontFor(template)))
  fs:SetJustifyH(justify or "LEFT")
  if text then
    fs:SetText(text)
  end
  return fs
end

-- A text that shows an item's name (the game's font everywhere).
function W.ItemText(parent, template, text, justify)
  local fs = W.Readable(parent:CreateFontString(nil, "OVERLAY", W.ItemFontFor(template)))
  fs:SetJustifyH(justify or "LEFT")
  if text then
    fs:SetText(text)
  end
  return fs
end

function W.Inset(parent)
  local frame = CreateFrame("Frame", nil, parent, "InsetFrameTemplate")
  return frame
end

function W.Tooltip(frame, title, body, anchor)
  frame.tipTitle, frame.tipBody = title, body -- W.SortColumns shows them on the title's sort button
  frame:HookScript("OnEnter", function(self)
    GameTooltip:SetOwner(self, anchor or "ANCHOR_RIGHT")
    GameTooltip:SetText(type(title) == "function" and title() or title, 1, 1, 1)
    local text = type(body) == "function" and body() or body
    if text then
      GameTooltip:AddLine(text, nil, nil, nil, true)
    end
    GameTooltip:Show()
  end)
  frame:HookScript("OnLeave", function()
    GameTooltip:Hide()
  end)
end

function W.QualityColor(quality)
  if C_Item and C_Item.GetItemQualityColor then
    local r, g, b = C_Item.GetItemQualityColor(quality or 1)
    if r then
      return r, g, b
    end
  end
  return 1, 1, 1
end

-- An item icon with count, quality border and tooltip.
---------------------------------------------------------------- Shift+click: the item in the chat

-- The link of an item for the chat: the link given (a listing's, with its exact bonus), else the one
-- saved for that bonus, else the plain item's (nil while the game has not loaded the item).
function W.ItemLinkFor(itemID, itemKey, link)
  local Plain = ns.Compat.Plain
  if type(link) == "string" and link:find("|Hitem:", 1, true) then
    return link
  end
  itemID = tonumber(Plain(itemID)) or (type(itemKey) == "table" and tonumber(Plain(itemKey.itemID))) or nil
  if not itemID then
    return nil
  end
  local suffix = type(itemKey) == "table" and tonumber(Plain(itemKey.itemSuffix)) or 0
  if suffix ~= 0 then
    local saved = ns.DB.GetVariantLink(itemID, suffix)
    if type(saved) == "string" and saved:find("|Hitem:", 1, true) then
      return saved
    end
  end
  local basics = ns.Compat.GetItemBasics(itemID)
  local found = basics and basics.link
  return type(found) == "string" and found:find("|Hitem:", 1, true) and found or nil
end

-- The item a row of a list (row.data) or an item button shows, as a link; nil when it shows none.
function W.LinkOf(owner)
  if type(owner) ~= "table" then
    return nil
  end
  if owner.link or owner.itemID then
    return W.ItemLinkFor(owner.itemID, nil, owner.link) -- an item button
  end
  local data = owner.data
  if type(data) ~= "table" then
    return nil
  end
  local itemKey = type(data.itemKey) == "table" and data.itemKey or nil
  return W.ItemLinkFor(data.itemID or (not itemKey and data.output) or nil, itemKey, data.link or data.itemLink)
end

-- Shift + left click on an item of ours while you type in the chat: its link goes into the message, as
-- with the game's own bags and auction house (25/11/2026, Jamil: no item of the addon's windows could
-- be linked). Returns true when the link went in: the row's own click is then skipped. With no chat
-- box open nothing changes: the click is the row's (some rows use Shift for something of their own).
function W.ChatLinkClick(owner, mouse)
  local Plain = ns.Compat.Plain
  if mouse and mouse ~= "LeftButton" then
    return false
  end
  local chatClick
  if IsModifiedClick then
    chatClick = Plain(IsModifiedClick("CHATLINK")) == true
  else
    chatClick = IsShiftKeyDown ~= nil and Plain(IsShiftKeyDown()) == true
  end
  if not chatClick then
    return false
  end
  local active = (ChatFrameUtil and ChatFrameUtil.GetActiveWindow) or ChatEdit_GetActiveWindow
  if not (active and active()) then
    return false
  end
  local link = W.LinkOf(owner)
  local insert = (ChatFrameUtil and ChatFrameUtil.InsertLink) or ChatEdit_InsertLink
  if not (link and insert) then
    return false
  end
  local ok, done = pcall(insert, link)
  return ok and Plain(done) == true
end

-- Every click handler of `frame`, now or later, tries the chat link first (W.ChatLinkClick).
local function LinkClicks(frame)
  local set = frame.SetScript
  local function Wrap(handler)
    return function(self, mouse, ...)
      if W.ChatLinkClick(self, mouse) then
        return
      end
      if handler then
        return handler(self, mouse, ...)
      end
    end
  end
  function frame:SetScript(script, handler)
    if script == "OnClick" then
      handler = Wrap(handler)
    end
    return set(self, script, handler)
  end
  set(frame, "OnClick", Wrap(nil)) -- with no handler of its own: the link still works
end

function W.ItemButton(parent, size)
  local button = CreateFrame("Button", nil, parent)
  button:SetSize(size, size)
  button:RegisterForClicks("LeftButtonUp", "RightButtonUp")
  LinkClicks(button)

  button.Icon = button:CreateTexture(nil, "ARTWORK")
  button.Icon:SetAllPoints()
  button.Icon:SetTexCoord(0.07, 0.93, 0.07, 0.93)

  button.Border = button:CreateTexture(nil, "OVERLAY")
  button.Border:SetTexture("Interface\\Common\\WhiteIconFrame")
  button.Border:SetAllPoints()

  button.Count = ns.Widgets.Readable(button:CreateFontString(nil, "OVERLAY", "NumberFontNormal"))
  button.Count:SetPoint("BOTTOMRIGHT", -2, 2)

  button.Mark = ns.Widgets.Readable(button:CreateFontString(nil, "OVERLAY", "GameFontNormalSmall"))
  button.Mark:SetPoint("TOPLEFT", 2, -2)

  button.Selected = button:CreateTexture(nil, "OVERLAY", nil, 2)
  button.Selected:SetTexture("Interface\\Buttons\\CheckButtonHilight")
  button.Selected:SetBlendMode("ADD")
  button.Selected:SetAllPoints()
  button.Selected:Hide()

  button:SetHighlightTexture("Interface\\Buttons\\ButtonHilight-Square", "ADD")

  button:SetScript("OnEnter", function(self)
    if not self.link and not self.itemID then
      return
    end
    GameTooltip:SetOwner(self, "ANCHOR_RIGHT")
    if self.link then
      GameTooltip:SetHyperlink(self.link)
    else
      GameTooltip:SetItemByID(self.itemID)
    end
    if self.extraTooltip then
      GameTooltip:AddLine(" ")
      GameTooltip:AddLine(self.extraTooltip, 0.6, 0.8, 1, true)
    end
    GameTooltip:Show()
  end)
  button:SetScript("OnLeave", function()
    GameTooltip:Hide()
  end)

  function button:SetItem(itemID, link, icon, quality, count)
    self.itemID, self.link = itemID, link
    self.Icon:SetTexture(icon or 134400)
    self.Border:SetVertexColor(W.QualityColor(quality))
    self.Count:SetText((count and count > 1) and count or "")
  end
  return button
end

-- A slim scroll bar: a dark track and a gold thumb that lights up under the mouse.
function W.ScrollBar(parent)
  local C = W.COLORS
  local bar = CreateFrame("Slider", nil, parent)
  bar:SetOrientation("VERTICAL")
  bar:SetWidth(8)
  bar:SetHitRectInsets(-3, -3, 0, 0)
  bar.Track = bar:CreateTexture(nil, "BACKGROUND")
  bar.Track:SetAllPoints()
  bar.Track:SetColorTexture(C.ground[1], C.ground[2], C.ground[3], 1)
  bar.Thumb = bar:CreateTexture(nil, "OVERLAY")
  bar.Thumb:SetSize(8, 28)
  local rest = C.buttonBorderHover
  bar.Thumb:SetColorTexture(rest[1], rest[2], rest[3], 1)
  bar:SetThumbTexture(bar.Thumb)
  bar:EnableMouse(true)
  bar:SetScript("OnEnter", function(self)
    self.Thumb:SetColorTexture(C.accent[1], C.accent[2], C.accent[3], 1)
  end)
  bar:SetScript("OnLeave", function(self)
    self.Thumb:SetColorTexture(rest[1], rest[2], rest[3], 1)
  end)
  return bar
end

-- A list with a fixed number of rows, a mouse wheel and a thin scroll bar.
-- createRow(row, index) builds a row once. updateRow(row, data, dataIndex) fills it.
function W.ScrollList(parent, rowHeight, numRows, createRow, updateRow)
  local list = CreateFrame("Frame", nil, parent)
  list.rows, list.data, list.offset = {}, {}, 0
  list.rowHeight, list.numRows = rowHeight, numRows

  for i = 1, numRows do
    local row = CreateFrame("Button", nil, list)
    row:SetHeight(rowHeight)
    row:SetPoint("TOPLEFT", 0, -(i - 1) * rowHeight)
    row:SetPoint("RIGHT", list, "RIGHT", -12, 0)
    row:RegisterForClicks("LeftButtonUp", "RightButtonUp")
    local C = W.COLORS
    row.Highlight = row:CreateTexture(nil, "HIGHLIGHT")
    row.Highlight:SetAllPoints()
    row.Highlight:SetColorTexture(C.rowHover[1], C.rowHover[2], C.rowHover[3], C.rowHover[4])
    -- Every second row a shade lighter: the eye follows a row across the columns.
    row.Stripe = row:CreateTexture(nil, "BACKGROUND", nil, -8)
    row.Stripe:SetAllPoints()
    row.Stripe:SetColorTexture(C.rowStripe[1], C.rowStripe[2], C.rowStripe[3], C.rowStripe[4])
    row.Stripe:SetShown(i % 2 == 0)
    -- Shift+click with the chat box open: the row's item goes in the message (W.ChatLinkClick).
    LinkClicks(row)
    createRow(row, i)
    row:Hide() -- shown with its data (an empty row drew its highlights: an olive block in Classic)
    list.rows[i] = row
  end

  local bar = W.ScrollBar(list)
  bar:SetPoint("TOPRIGHT", 0, 0)
  bar:SetPoint("BOTTOMRIGHT", 0, 0)
  bar:SetValueStep(1)
  bar:SetObeyStepOnDrag(true)
  bar:SetMinMaxValues(0, 0)
  bar:SetScript("OnValueChanged", function(_, value)
    local offset = math.floor(value + 0.5)
    if offset ~= list.offset then
      list.offset = offset
      list:Refresh()
    end
  end)
  list.Bar = bar
  bar:Hide() -- SetData shows it when there is more than fits (it floated in empty lists)

  list:EnableMouseWheel(true)
  list:SetScript("OnMouseWheel", function(_, delta)
    local _, maxValue = bar:GetMinMaxValues()
    local value = math.max(0, math.min(maxValue, list.offset - delta * 3))
    bar:SetValue(value)
  end)

  -- A list sorted by a column (W.SortColumns) shows a sorted copy: list.source stays as given, and
  -- row.dataIndex is still the place in it.
  function list:SetData(data, keepOffset)
    self.source = data or {}
    self.data, self.sourceIndex = self.source, nil
    local sort = rawget(self, "SortRows") -- only a list of W.SortColumns has one
    if sort then
      self.data, self.sourceIndex = sort(self, self.source)
    end
    local maxOffset = math.max(0, #self.data - self.numRows)
    self.Bar:SetMinMaxValues(0, maxOffset)
    if not keepOffset then
      self.columnWidths = nil -- new data: the columns fit it again
      self.offset = 0
      self.Bar:SetValue(0)
    elseif self.offset > maxOffset then
      self.offset = maxOffset
      self.Bar:SetValue(maxOffset)
    end
    if maxOffset > 0 then
      self.Bar:Show()
    else
      self.Bar:Hide()
    end
    self:Refresh()
  end

  -- For a list anchored at its top and its bottom: show only the rows that fit its height.
  -- Under 3 rows the size is not laid out yet: keep the rows as they are.
  function list:FitRows()
    local fit = math.floor((self:GetHeight() or 0) / self.rowHeight)
    if fit >= 3 and fit ~= self.numRows then
      self.numRows = math.min(fit, #self.rows)
      self:SetData(self.source, true)
    end
  end

  function list:Refresh()
    for i, row in ipairs(self.rows) do
      local index = self.offset + i
      local item = i <= self.numRows and self.data[index]
      if item then
        row.data, row.dataIndex = item, self.sourceIndex and self.sourceIndex[index] or index
        updateRow(row, item, index)
        row:Show()
      else
        row.data, row.dataIndex = nil, nil
        row:Hide()
      end
    end
    if self.OnRefreshed then
      self:OnRefreshed()
    end
  end

  return list
end

-- Columns that fit their text: every column after the first is as wide as its widest text (its
-- title and the rows shown; it never shrinks while the list stays the same), side by side from
-- the right with a gap; the first one (the item) takes what is left. A text longer than its
-- column ends in "..." instead of running into the next column (prices of 186g 30s 82c did).
--   keys: the row fields of the columns, in order (the first is the item's name).
--   header: the frame of the column titles (its texts, in the same order), or nil.
--   opts: { offset = where the name starts (22: after the icon), firstTitle = where the first
--           title starts (0), right = room kept on the right (a button), gap = 10,
--           max = { [key] = widest } (160 by default) }
function W.AutoColumns(list, header, keys, opts)
  opts = opts or {}
  local titles = {}
  if header and header.GetRegions then
    for _, region in ipairs({ header:GetRegions() }) do
      if region.GetObjectType and region:GetObjectType() == "FontString" then
        titles[#titles + 1] = region
      end
    end
  end
  if #titles ~= #keys then
    titles = {}
  end
  local gap = opts.gap or 10
  local function Fit()
    local first = list.rows[1]
    local width = first and first:GetWidth() or 0
    if width < 120 then
      return
    end
    width = width - (opts.right or 0)
    list.columnWidths = list.columnWidths or {}
    local x = width
    local lefts = {}
    for i = #keys, 2, -1 do
      local w = math.max(list.columnWidths[i] or 0, 20)
      if titles[i] then
        w = math.max(w, titles[i]:GetStringWidth() or 0)
      end
      for _, row in ipairs(list.rows) do
        local cell = row[keys[i]]
        if row.data and cell and cell:IsShown() then
          w = math.max(w, cell:GetStringWidth() or 0)
        end
      end
      w = math.min(math.ceil(w), (opts.max and opts.max[keys[i]]) or 160)
      list.columnWidths[i] = w
      x = x - w
      lefts[i] = x
      x = x - gap
    end
    local offset = opts.offset or 22
    lefts[1] = offset
    list.columnWidths[1] = math.max(40, x - offset)
    local rowLeft, headerLeft = first:GetLeft(), header and header:GetLeft()
    local inset = rowLeft and headerLeft and rowLeft - headerLeft or 0
    for i, key in ipairs(keys) do
      local w = list.columnWidths[i]
      for _, row in ipairs(list.rows) do
        local cell = row[key]
        if cell then
          if i > 1 then
            cell:ClearAllPoints()
            cell:SetPoint("LEFT", row, "LEFT", lefts[i], 0)
          end
          cell:SetWidth(w)
          cell:SetWordWrap(false)
        end
      end
      local title = titles[i]
      if title then
        title:ClearAllPoints()
        local firstTitle = opts.firstTitle or 0
        -- Right over its values: the rows and the header may not start at the same x, and a title is
        -- centered unless told otherwise (it stood to the right of a shorter value: "AH" under "TYPE").
        title:SetPoint("LEFT", header, "LEFT", (i == 1 and firstTitle or lefts[i]) + inset, 0)
        title:SetWidth(i == 1 and (w + offset - firstTitle) or w)
        title:SetWordWrap(false)
        local cell = first[key]
        title:SetJustifyH(i > 1 and cell and cell.GetJustifyH and cell:GetJustifyH() or "LEFT")
      end
    end
  end
  list.OnRefreshed = Fit
  list:HookScript("OnSizeChanged", Fit)
  list.FitColumns = Fit
  return Fit
end

-- The column titles of a header, left to right (W.AutoColumns finds them the same way).
local function HeaderTitles(header, count)
  local titles = {}
  if header and header.GetRegions then
    for _, region in ipairs({ header:GetRegions() }) do
      if region.GetObjectType and region:GetObjectType() == "FontString" then
        titles[#titles + 1] = region
      end
    end
  end
  return #titles == count and titles or {}
end

-- A text to sort by: a name without its colors and link ("|cff..|Hitem:..|h[Linen Cloth]|h|r"),
-- in lower case.
function W.SortText(text)
  if type(text) ~= "string" then
    return nil
  end
  text = text:gsub("|c%x%x%x%x%x%x%x%x", ""):gsub("|r", ""):gsub("|H.-|h%[?(.-)%]?|h", "%1")
  return text ~= "" and string.lower(text) or nil
end

-- Sorting by a column: a click on its title sorts the list by it, a second click turns the order
-- around; a small orange arrow next to the title says which column and which way. Rows without a
-- value in that column go last, whichever way. The choice is kept per list (Config "sortBy"); with
-- none, spec.default, or the order the list was given (the Sniper's: the best profit first).
--   keys: the row fields of the columns, as in W.AutoColumns (call it first).
--   spec = { id = "buy" or function() return id end,
--            values = { [key] = function(data) return number or string or nil end } (the sortable columns),
--            desc = { [key] = true } (the first click starts from the biggest: profit, sales, how many),
--            default = { key = "Price", desc = false } or a function returning one, or nil }
function W.SortColumns(list, header, keys, spec)
  local titles = HeaderTitles(header, #keys)
  local function Id()
    return type(spec.id) == "function" and spec.id() or spec.id
  end
  local function Current()
    local saved = (ns.Config.Get("sortBy") or {})[Id()]
    if type(saved) == "table" and spec.values[saved.key] then
      return saved
    end
    local default = spec.default
    if type(default) == "function" then
      default = default()
    end
    return default and spec.values[default.key] and default or nil
  end

  function list:SortRows(source)
    local by = Current()
    local value = by and spec.values[by.key]
    if not value then
      return source, nil
    end
    local keyed = {}
    for i, item in ipairs(source) do
      keyed[i] = { i = i, v = value(item), item = item }
    end
    table.sort(keyed, function(a, b)
      local va, vb = a.v, b.v
      if (va == nil) ~= (vb == nil) then
        return va ~= nil
      end
      if va ~= nil and va ~= vb then
        if type(va) ~= type(vb) then
          va, vb = tostring(va), tostring(vb)
        end
        if by.desc then
          return va > vb
        end
        return va < vb
      end
      return a.i < b.i -- the same value: the order the list was given
    end)
    local data, index = {}, {}
    for n, entry in ipairs(keyed) do
      data[n], index[n] = entry.item, entry.i
    end
    return data, index
  end

  local C = W.COLORS
  local buttons = {}
  -- The arrow sits at the start of the text of a right-aligned title, at its end on a left one.
  local function Paint()
    local by = Current()
    for key, button in pairs(buttons) do
      local title = button.title
      local on = by ~= nil and by.key == key
      if on then
        title:SetTextColor(C.accent[1], C.accent[2], C.accent[3])
      else
        title:SetTextColor(C.muted[1], C.muted[2], C.muted[3])
      end
      local arrow = button.Arrow
      arrow:SetShown(on)
      if on then
        arrow:SetRotation(by.desc and -math.pi / 2 or math.pi / 2)
        arrow:ClearAllPoints()
        local width = math.min(title:GetStringWidth() or 0, title:GetWidth() or 0)
        if title:GetJustifyH() == "RIGHT" then
          arrow:SetPoint("RIGHT", title, "RIGHT", -(width + 1), 0)
        else
          arrow:SetPoint("LEFT", title, "LEFT", width + 1, 0)
        end
      end
    end
  end

  local function Pick(key)
    local by = Current()
    local all = {}
    for id, saved in pairs(ns.Config.Get("sortBy") or {}) do
      all[id] = saved
    end
    if by and by.key == key then
      all[Id()] = { key = key, desc = not by.desc }
    else
      all[Id()] = { key = key, desc = spec.desc and spec.desc[key] or false }
    end
    ns.Config.Set("sortBy", all)
    list:SetData(list.source) -- from the top, the columns fit again
    Paint()
  end

  for i, key in ipairs(keys) do
    local title = titles[i]
    if title and spec.values[key] then
      local button = CreateFrame("Button", nil, header)
      button:SetAllPoints(title)
      button:SetFrameLevel(header:GetFrameLevel() + 5)
      button.title = title
      button.Arrow = button:CreateTexture(nil, "OVERLAY")
      button.Arrow:SetTexture("Interface\\ChatFrame\\ChatFrameExpandArrow")
      button.Arrow:SetSize(10, 10)
      button.Arrow:SetVertexColor(C.accent[1], C.accent[2], C.accent[3])
      button.Arrow:Hide()
      -- A title with a tip (what the column means) keeps it: shown here, the old hover stops.
      local tipTitle, tipBody
      for _, child in ipairs({ header:GetChildren() }) do
        if child ~= button and child.tipTitle and select(2, child:GetPoint(1)) == title then
          tipTitle, tipBody = child.tipTitle, child.tipBody
          child:EnableMouse(false)
        end
      end
      button:SetScript("OnClick", function()
        Pick(key)
      end)
      button:SetScript("OnEnter", function(self)
        GameTooltip:SetOwner(self, "ANCHOR_RIGHT")
        local text = type(tipTitle) == "function" and tipTitle() or tipTitle
        GameTooltip:SetText(text or title:GetText() or "", 1, 1, 1)
        local body = type(tipBody) == "function" and tipBody() or tipBody
        if body then
          GameTooltip:AddLine(body, nil, nil, nil, true)
        end
        GameTooltip:AddLine(L["SORT_TIP"], C.muted[1], C.muted[2], C.muted[3], true)
        GameTooltip:Show()
      end)
      button:SetScript("OnLeave", function()
        GameTooltip:Hide()
      end)
      buttons[key] = button
    end
  end
  local fit = list.OnRefreshed
  list.OnRefreshed = function(self)
    if fit then
      fit(self)
    end
    Paint()
  end
  Paint()
  list.SortPaint = Paint
end

-- The game's tooltip of an auction house item, with its random bonus ("Grunt Axe of Healing",
-- +5 Strength, +9 Stamina). Only a real link shows the stats: a listing's, or one saved from an
-- earlier listing of that bonus (DB.GetVariantLink). The item key alone gives the right name but
-- only the group ("may vary in stats"); the plain item ID only "Grunt Axe".
function W.SetItemTooltip(tooltip, itemID, itemKey, link)
  local suffix = itemKey and tonumber(ns.Compat.Plain(itemKey.itemSuffix)) or 0
  link = link or (suffix ~= 0 and ns.DB.GetVariantLink(itemID, suffix)) or nil
  if link then
    tooltip:SetHyperlink(link)
  elseif suffix ~= 0 and tooltip.SetItemKey then
    tooltip:SetItemKey(itemID, tonumber(ns.Compat.Plain(itemKey.itemLevel)) or 0, suffix)
  else
    tooltip:SetItemByID(itemID)
  end
end

-- Hovering an item with a random bonus that has no saved link yet: a moment later, with the mouse
-- still on the row, one search fetches a listing's link and show() draws the tooltip again, now
-- with the exact stats. Once per bonus; the link is saved for every later hover.
function W.FetchBonusOnHover(row, itemKey, show)
  local suffix = itemKey and tonumber(ns.Compat.Plain(itemKey.itemSuffix)) or 0
  if suffix == 0 or ns.DB.GetVariantLink(itemKey.itemID, suffix) or not (C_Timer and C_Timer.After) then
    return
  end
  local data = row.data
  local function StillThere()
    return row.data == data and GameTooltip:IsShown() and GameTooltip.GetOwner and GameTooltip:GetOwner() == row
  end
  C_Timer.After(0.3, function()
    -- A busy auction house queue comes first: hovering never piles up searches. A purchase of the
    -- Sniper owns the auction house: no search of its own (TBC: it replaced the page to buy from).
    if StillThere() and not ns.Throttle.IsBusy() and not (ns.Purchase and ns.Purchase.IsActive()) then
      ns.ItemSearch.BonusLink(itemKey, function()
        if StillThere() then
          show()
        end
      end)
    end
  end)
end

-- "40g 50s 20c" -> copper, or nil when the text has no unit.
local function ParseMoneyText(text)
  local total, found = 0, false
  for amount, unit in text:lower():gmatch("(%d+)%s*([gsc])") do
    found = true
    amount = tonumber(amount)
    total = total + (unit == "g" and amount * 10000 or unit == "s" and amount * 100 or amount)
  end
  return found and total or nil
end
W.ParseMoneyText = ParseMoneyText

-- Gold / silver / copper boxes. onChange(copper) and onEnter() callbacks.
-- Players type prices the way the game writes them ("40g 50s"): a unit letter or a space moves
-- to the next box, and a whole price typed or pasted in the gold box fills every box. Letters
-- never become digits (a gold box that dropped them turned "40g 50s" into 4050 gold).
function W.MoneyInput(parent, onChange, onEnter)
  local frame = CreateFrame("Frame", nil, parent)
  frame:SetSize(190, 22)
  local boxes = {}
  frame.boxes = boxes -- gold, silver, copper
  local labels = { ns.Util.GOLD_ICON, ns.Util.SILVER_ICON, ns.Util.COPPER_ICON }
  local widths = { 70, 30, 30 }
  local previous
  for i = 1, 3 do
    local box = CreateFrame("EditBox", nil, frame, "InputBoxTemplate")
    box:SetSize(widths[i], 20)
    box:SetAutoFocus(false)
    box:SetMaxLetters(i == 1 and 16 or 3)
    if previous then
      box:SetPoint("LEFT", previous, "RIGHT", 16, 0)
    else
      box:SetPoint("LEFT", 6, 0)
    end
    local label = ns.Widgets.Readable(frame:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall"))
    label:SetPoint("LEFT", box, "RIGHT", 2, 0)
    label:SetText(labels[i])
    box:SetScript("OnTextChanged", function(self, userInput)
      if not userInput then
        return
      end
      local text = self:GetText()
      if text:find("%D") then
        local whole = i == 1 and text:lower():find("%d%s*[gsc].*%d") and ParseMoneyText(text)
        if whole then
          frame:SetCopper(whole) -- "40g 50s" in the gold box: every box at once
          self:ClearFocus()
        else
          local digits = text:gsub("%D", "")
          local moveOn = i < 3 and text:lower():find("[gsc ]$")
          self:SetText(i == 1 and digits or digits:sub(1, 2))
          if moveOn then
            boxes[i + 1]:SetFocus()
            boxes[i + 1]:HighlightText()
          end
        end
      end
      if onChange then
        onChange(frame:GetCopper())
      end
    end)
    box:SetScript("OnEnterPressed", function(self)
      self:ClearFocus()
      if onEnter then
        onEnter()
      end
    end)
    box:SetScript("OnEscapePressed", function(self)
      self:ClearFocus()
    end)
    box:SetScript("OnTabPressed", function()
      local nextBox = boxes[i % 3 + 1]
      nextBox:SetFocus()
      nextBox:HighlightText()
    end)
    boxes[i] = box
    previous = box
  end

  function frame:GetCopper()
    local g = tonumber(boxes[1]:GetText()) or 0
    local s = tonumber(boxes[2]:GetText()) or 0
    local c = tonumber(boxes[3]:GetText()) or 0
    return g * 10000 + s * 100 + c
  end

  function frame:SetCopper(copper)
    copper = math.max(0, math.floor(copper or 0))
    boxes[1]:SetText(tostring(math.floor(copper / 10000)))
    boxes[2]:SetText(tostring(math.floor((copper % 10000) / 100)))
    boxes[3]:SetText(tostring(copper % 100))
  end

  function frame:ClearFocusAll()
    for _, box in ipairs(boxes) do
      box:ClearFocus()
    end
  end

  frame.boxes = boxes
  return frame
end

-- A button that cycles through options. options = { {value=, label=}, ... }
function W.CycleButton(parent, width, options, onChange)
  local button = W.Button(parent, "", width, 22)
  button.options, button.index = options, 1
  button:RegisterForClicks("LeftButtonUp", "RightButtonUp")
  function button:SetOptions(newOptions, keepValue)
    local value = keepValue and self:GetValue()
    self.options = newOptions
    self.index = 1
    if value ~= nil then
      for i, option in ipairs(newOptions) do
        if option.value == value then
          self.index = i
        end
      end
    end
    self:UpdateText()
  end
  function button:UpdateText()
    local option = self.options[self.index]
    self:SetText(option and option.label or "-")
  end
  function button:GetValue()
    local option = self.options[self.index]
    return option and option.value
  end
  function button:SetValue(value)
    for i, option in ipairs(self.options) do
      if option.value == value then
        self.index = i
      end
    end
    self:UpdateText()
  end
  button:SetScript("OnClick", function(self, mouse)
    if #self.options == 0 then
      return
    end
    local step = (mouse == "RightButton") and -1 or 1
    self.index = (self.index - 1 + step) % #self.options + 1
    self:UpdateText()
    if onChange then
      onChange(self:GetValue())
    end
  end)
  button:UpdateText()
  return button
end

function W.Checkbox(parent, label, getter, setter)
  local check = CreateFrame("CheckButton", nil, parent, "UICheckButtonTemplate")
  check:SetSize(24, 24)
  check.Label = ns.Widgets.Readable(check:CreateFontString(nil, "OVERLAY", W.FontFor("GameFontHighlight")))
  check.Label:SetPoint("LEFT", check, "RIGHT", 2, 0)
  check.Label:SetText(label)
  check:SetScript("OnShow", function(self)
    self:SetChecked(getter())
  end)
  check:SetScript("OnClick", function(self)
    setter(self:GetChecked() and true or false)
  end)
  check:SetChecked(getter())
  return check
end

-- A switch with several positions, like [Fast|Normal|Profit]. options = { {value=, label=, tip=} }
-- small: a lower switch with smaller text (many short options, like the Sniper's discounts).
-- fit: each segment as wide as its own text (segmentWidth at least), not all as wide as the widest:
-- many options fit where one long word would widen them all (the five views of Professions in German).
function W.Segmented(parent, segmentWidth, options, onChange, small, fit)
  local C = W.COLORS
  local frame = CreateFrame("Frame", nil, parent)
  frame:SetSize(segmentWidth * #options + 4, small and 24 or 28)
  frame.Skin = W.Skin(frame, C.ground, C.buttonBorder, true)
  frame.segments = {}
  for i, option in ipairs(options) do
    local seg = CreateFrame("Button", nil, frame)
    seg:SetSize(segmentWidth, small and 20 or 24)
    seg:SetPoint("LEFT", 2 + (i - 1) * segmentWidth, 0)
    -- The picked segment: an orange rounded pill.
    seg.Pill = seg:CreateTexture(nil, "BORDER")
    seg.Pill:SetAllPoints()
    W.RoundTexture(seg.Pill)
    seg.Pill:SetVertexColor(C.accent[1], C.accent[2], C.accent[3])
    seg.Pill:Hide()
    -- Mouse over: a lighter pill under the text (a see-through texture over it turned white in the game).
    seg.Hover = seg:CreateTexture(nil, "BACKGROUND")
    seg.Hover:SetAllPoints()
    W.RoundTexture(seg.Hover)
    seg.Hover:SetVertexColor(C.button[1], C.button[2], C.button[3])
    seg.Hover:Hide()
    seg:HookScript("OnEnter", function(self)
      self.Hover:SetShown(not self.Pill:IsShown())
    end)
    seg:HookScript("OnLeave", function(self)
      self.Hover:Hide()
    end)
    seg.Text = ns.Widgets.Readable(seg:CreateFontString(nil, "OVERLAY", W.FontFor(small and "GameFontHighlightSmall" or "GameFontNormal")))
    seg.Text:SetPoint("CENTER")
    seg.Text:SetText(option.label)
    seg.value = option.value
    seg:SetScript("OnClick", function()
      frame:SetValue(option.value)
      if onChange then
        onChange(option.value)
      end
    end)
    if option.tip then
      W.Tooltip(seg, option.label, option.tip)
    end
    frame.segments[i] = seg
  end
  local widest = segmentWidth
  local pad = small and 14 or 20
  for _, seg in ipairs(frame.segments) do
    widest = math.max(widest, math.ceil(seg.Text:GetStringWidth() or 0) + pad)
  end
  if fit then
    local x = 2
    for _, seg in ipairs(frame.segments) do
      seg:SetWidth(math.max(segmentWidth, math.ceil(seg.Text:GetStringWidth() or 0) + pad))
      seg:SetPoint("LEFT", x, 0)
      x = x + seg:GetWidth()
    end
    frame:SetWidth(x + 2)
  elseif widest > segmentWidth then
    for i, seg in ipairs(frame.segments) do
      seg:SetWidth(widest)
      seg:SetPoint("LEFT", 2 + (i - 1) * widest, 0)
    end
    frame:SetWidth(widest * #frame.segments + 4)
  end
  function frame:SetValue(value)
    self.value = value
    for _, seg in ipairs(self.segments) do
      local picked = seg.value == value
      seg.Pill:SetShown(picked)
      if picked then
        seg.Hover:Hide()
      end
      if picked then
        seg.Text:SetTextColor(C.accentText[1], C.accentText[2], C.accentText[3])
      else
        seg.Text:SetTextColor(C.text[1], C.text[2], C.text[3])
      end
    end
  end
  function frame:GetValue()
    return self.value
  end
  return frame
end

-- A small square icon button (refresh, more...).
function W.IconButton(parent, texture, size, tip, onClick)
  local button = CreateFrame("Button", nil, parent)
  button:SetSize(size, size)
  button:SetNormalTexture(texture)
  button:SetPushedTexture(texture)
  button:SetHighlightTexture("Interface\\Buttons\\ButtonHilight-Square", "ADD")
  if onClick then
    button:SetScript("OnClick", onClick)
  end
  if tip then
    W.Tooltip(button, tip)
  end
  return button
end

-- Esc closes a window of ours: its name goes in the game's list for that. Not with the Gamepad UI:
-- there the game walks that list inside its own controller code (B closes our windows instead,
-- UI/Gamepad.lua).
function W.CloseOnEscape(name)
  if name and UISpecialFrames and not ns.Compat.IsGamepadUI() then
    tinsert(UISpecialFrames, name)
  end
end

-- A small popup menu of buttons. items = { {label=, onClick=} }. Uses the game's menu when it can;
-- never with the Gamepad UI (the game takes every menu it opens into its controller focus, inside
-- our click: its protected calls were blocked): there, a small menu of our own, inside our window.
function W.PopupMenu(owner, items)
  if MenuUtil and MenuUtil.CreateContextMenu and not ns.Compat.IsGamepadUI() then
    MenuUtil.CreateContextMenu(owner, function(_, root)
      -- A long list (many alts) scrolls instead of running off the screen.
      if #items > 15 and root.SetScrollMode then
        root:SetScrollMode(15 * 20)
      end
      for _, item in ipairs(items) do
        root:CreateButton(item.label, item.onClick)
      end
    end)
    return nil
  end
  owner.popup = owner.popup or CreateFrame("Frame", nil, owner, "TooltipBackdropTemplate")
  local popup = owner.popup
  popup.adetoMenu = true -- the controller stays inside it while it is open (UI/Gamepad.lua)
  popup.buttons = popup.buttons or {}
  popup:SetSize(120, #items * 22 + 8)
  popup:SetPoint("TOPLEFT", owner, "BOTTOMLEFT", 0, -2)
  popup:SetFrameStrata("DIALOG")
  for i, item in ipairs(items) do
    local button = popup.buttons[i] or W.Button(popup, "", 112, 20)
    button:SetPoint("TOP", 0, -4 - (i - 1) * 22)
    button:SetText(item.label)
    button:SetScript("OnClick", function()
      popup:Hide()
      item.onClick()
    end)
    popup.buttons[i] = button
    button:Show()
  end
  -- A shorter menu than last time (Feature Toggle took some out): the extra buttons go.
  for i = #items + 1, #popup.buttons do
    popup.buttons[i]:Hide()
  end
  popup:Show()
  return popup
end

-- A small arrow on the right of a button that opens a menu: it looks like a menu, not a plain
-- button. The text moves left to make room.
function W.DropdownArrow(button)
  local arrow = button:CreateTexture(nil, "OVERLAY")
  arrow:SetTexture("Interface\\ChatFrame\\ChatFrameExpandArrow")
  arrow:SetRotation(-math.pi / 2)
  arrow:SetSize(12, 12)
  arrow:SetPoint("RIGHT", -6, 0)
  local text = button.GetFontString and button:GetFontString()
  if text then
    text:ClearAllPoints()
    text:SetPoint("CENTER", -6, 0)
  end
  button.Arrow = arrow
  return arrow
end

---------------------------------------------------------------- Auction Detonator look
-- The flat dark look of the Auction Detonator window (the 31/10/2026 design study): deep blue-black
-- ground, blue-grey panels, thin borders, rounded buttons, orange for the main action. Gold, green,
-- red, blue and amber say money, a verified gain, a loss, a note and a warning (always with a word
-- too: never the color alone).
W.COLORS = {
  ground = { 0.039, 0.059, 0.082 },  -- #0a0f15 window, boxes, switches
  bar = { 0.067, 0.094, 0.125 },     -- #111820 header
  sidebar = { 0.059, 0.082, 0.114 }, -- #0f151d the screens menu on the left
  panel = { 0.075, 0.106, 0.145 },   -- #131b25 panels
  raised = { 0.094, 0.129, 0.173 },  -- #18212c a card on a panel, a list's header
  chip = { 0.094, 0.129, 0.173 },    -- #18212c chips
  border = { 0.161, 0.208, 0.267 },  -- #293544
  button = { 0.094, 0.129, 0.173 },  -- #18212c
  buttonHover = { 0.125, 0.169, 0.22 }, -- #202b38
  buttonBorder = { 0.18, 0.231, 0.298 }, -- #2e3b4c
  buttonBorderHover = { 0.263, 0.329, 0.412 },
  disabledText = { 0.40, 0.45, 0.52 },
  rowHover = { 1, 1, 1, 0.05 },
  rowSelected = { 0.969, 0.647, 0.165, 0.16 },
  rowStripe = { 1, 1, 1, 0.022 },
  accent = { 0.969, 0.647, 0.165 },  -- #f7a52a
  accentHover = { 1, 0.722, 0.282 },
  accentSoft = { 0.212, 0.157, 0.071 }, -- #362812 a picked chip
  accentSoftHover = { 0.27, 0.2, 0.09 },
  accentText = { 0.102, 0.071, 0.024 },
  pickedText = { 1, 0.816, 0.541 },  -- #ffd08a
  text = { 0.918, 0.941, 0.969 },    -- #eaf0f7
  muted = { 0.549, 0.604, 0.671 },   -- #8c9aab
  coin = { 0.961, 0.796, 0.439 },    -- #f5cb70 money
  profit = { 0.278, 0.824, 0.627 },  -- #47d2a0 a verified gain
  negative = { 0.945, 0.471, 0.486 }, -- #f1787c a loss, over the market
  info = { 0.49, 0.714, 0.937 },     -- #7db6ef a note
  warning = { 0.957, 0.682, 0.388 }, -- #f4ae63 old data, the game's limits, a guess
  -- The hourly charts (docs/PLANO-GRAFICO-HORARIO.md, the owner's choice of 02/12/2026): cheaper than
  -- usual is blue, dearer is orange, everywhere and always with ▼/▲ and the number; the weekly reset is
  -- a purple dashed line. Blue and orange read for colour-blind players too.
  cheaper = { 0.353, 0.627, 0.941 }, -- #5aa0f0
  dearer = { 1, 0.604, 0.227 },      -- #ff9a3a
  resetLine = { 0.659, 0.545, 0.941 }, -- #a88bf0
}

-- "|cffRRGGBB" of a palette color (for texts that mix colors).
function W.Hex(color)
  return string.format("|cff%02x%02x%02x", math.floor(color[1] * 255 + 0.5), math.floor(color[2] * 255 + 0.5),
    math.floor(color[3] * 255 + 0.5))
end

-- Rounded corners: a small white rounded square (Media/Round.tga) and its outline, sliced so the
-- corners keep their shape at any size. A game without texture slicing gets square corners.
W.ROUND = "Interface\\AddOns\\AuctionDetonator\\Media\\Round"
W.ROUND_EDGE = "Interface\\AddOns\\AuctionDetonator\\Media\\RoundEdge"
W.ROUND_MARGIN = 8

local function Slice(texture, file)
  if not texture.SetTextureSliceMargins then
    return false
  end
  texture:SetTexture(file)
  local m = W.ROUND_MARGIN
  texture:SetTextureSliceMargins(m, m, m, m)
  if texture.SetTextureSliceMode and Enum and Enum.UITextureSliceMode then
    texture:SetTextureSliceMode(Enum.UITextureSliceMode.Stretched)
  end
  return true
end

-- A white rounded shape (tint it with SetVertexColor); square where the game cannot slice.
function W.RoundTexture(texture)
  if not Slice(texture, W.ROUND) then
    texture:SetColorTexture(1, 1, 1)
  end
end

-- A skin: a background and an outline that can change color (picked) and hide (the game's look).
local Skin = {}
Skin.__index = Skin

local GameColors -- below, with the game's look

function Skin:SetColors(fill, edge)
  self.fill, self.edge = fill, edge
  if self.game and GameColors then
    fill, edge = GameColors(fill, edge)
  end
  self.bg:SetVertexColor(fill[1], fill[2], fill[3], fill[4] or 1)
  for _, line in ipairs(self.edges) do
    line:SetVertexColor(edge[1], edge[2], edge[3], edge[4] or 1)
  end
end

function Skin:SetShown(on)
  self.shown = on
  self.bg:SetShown(on)
  for _, line in ipairs(self.edges) do
    line:SetShown(on)
  end
  for _, extra in ipairs(self.depth or {}) do
    extra:SetShown(on)
  end
end

-- Depth for a rounded button: light on its upper part, a soft shadow just under it. Flat
-- rectangles side by side looked like one block.
local function AddDepth(frame, skin, sublevel)
  local shadow = frame:CreateTexture(nil, "BACKGROUND", nil, math.max(-8, sublevel - 1))
  shadow:SetPoint("TOPLEFT", -1, -1)
  shadow:SetPoint("BOTTOMRIGHT", 1, -2)
  W.RoundTexture(shadow)
  shadow:SetVertexColor(0, 0, 0, 0.35)
  -- The whole height (half a short button was under the slice margins: notched sides).
  local shine = frame:CreateTexture(nil, "BACKGROUND", nil, math.min(7, sublevel + 1))
  shine:SetPoint("TOPLEFT", 1, -1)
  shine:SetPoint("BOTTOMRIGHT", -1, 1)
  W.RoundTexture(shine)
  local ok = shine.SetGradient and CreateColor and pcall(shine.SetGradient, shine, "VERTICAL",
    CreateColor(1, 1, 1, 0), CreateColor(1, 1, 1, 0.07))
  if not ok then
    shine:SetVertexColor(1, 1, 1, 0.035)
  end
  local bevel = frame:CreateTexture(nil, "BACKGROUND", nil, math.min(7, sublevel + 2))
  bevel:SetPoint("TOPLEFT", 6, -1)
  bevel:SetPoint("TOPRIGHT", -6, -1)
  bevel:SetHeight(1)
  bevel:SetColorTexture(1, 1, 1, 0.08)
  skin.depth = { shadow, shine, bevel }
end

-- Every skin of a frame (W.ApplyFlatTheme gives them the game's look in the Blizzard window).
local skinsOf = setmetatable({}, { __mode = "k" })
local InGameLook -- below, with the game's look

-- Every skin paints its colors again (a theme changed the color tables, UI/Theme.lua).
function W.RepaintSkins()
  for _, list in pairs(skinsOf) do
    for _, skin in ipairs(list) do
      if skin.fill and skin.edge then
        skin:SetColors(skin.fill, skin.edge)
      end
    end
  end
end

-- rounded: buttons, boxes, chips. Square: windows, bars, panels.
function W.Skin(frame, fill, edge, rounded, sublevel)
  local C = W.COLORS
  local skin = setmetatable({ edges = {}, frame = frame, rounded = rounded == true }, Skin)
  local list = skinsOf[frame]
  if not list then
    list = {}
    skinsOf[frame] = list
  end
  list[#list + 1] = skin
  local bg = frame:CreateTexture(nil, "BACKGROUND", nil, sublevel or -7)
  bg:SetAllPoints()
  local round = rounded and Slice(bg, W.ROUND)
  if not round then
    bg:SetColorTexture(1, 1, 1)
  end
  skin.bg = bg
  if round then
    local line = frame:CreateTexture(nil, "BORDER")
    line:SetAllPoints()
    Slice(line, W.ROUND_EDGE)
    skin.edges[1] = line
  else
    for _, side in ipairs({ "TOP", "BOTTOM", "LEFT", "RIGHT" }) do
      local line = frame:CreateTexture(nil, "BORDER")
      line:SetColorTexture(1, 1, 1)
      -- One real pixel at any UI scale (1 at a 0.71 scale made some sides vanish).
      if side == "TOP" or side == "BOTTOM" then
        line:SetPoint(side .. "LEFT")
        line:SetPoint(side .. "RIGHT")
        if PixelUtil then
          PixelUtil.SetHeight(line, 1, 1)
        else
          line:SetHeight(1)
        end
      else
        line:SetPoint("TOP" .. side)
        line:SetPoint("BOTTOM" .. side)
        if PixelUtil then
          PixelUtil.SetWidth(line, 1, 1)
        else
          line:SetWidth(1)
        end
      end
      skin.edges[#skin.edges + 1] = line
    end
  end
  skin:SetColors(fill or C.panel, edge or C.border)
  skin.shown = true
  if round and frame.GetObjectType and frame:GetObjectType() == "Button" then
    AddDepth(frame, skin, sublevel or -7)
  end
  if InGameLook and InGameLook(frame) then
    skin:SetGame(true) -- a part built later inside a screen of the Blizzard window
  end
  return skin
end

-- A status line of one line: cut with "..." when long (two lines ran over borders and buttons); the
-- whole text shows on the mouse. Anchor it left and right (or give it a width) yourself.
function W.OneLine(text, title)
  text:SetHeight(14)
  text:SetWordWrap(false)
  if text.SetMaxLines then
    text:SetMaxLines(1)
  end
  local hover = CreateFrame("Frame", nil, text:GetParent())
  hover:SetAllPoints(text)
  hover:EnableMouse(true)
  W.Tooltip(hover, title or "", function()
    return text:GetText()
  end)
  return text
end

-- A 1 px line in the border color (under a list's header).
function W.Divider(parent)
  local line = parent:CreateTexture(nil, "BORDER")
  local C = W.COLORS
  line:SetColorTexture(C.border[1], C.border[2], C.border[3], 1)
  if PixelUtil then
    PixelUtil.SetHeight(line, 1, 1)
  else
    line:SetHeight(1)
  end
  return line
end

-- A small, quiet button that reads like a link ("Max" next to a box): no box around it, orange text,
-- lighter under the mouse.
function W.LinkButton(parent, text, onClick)
  local C = W.COLORS
  local button = CreateFrame("Button", nil, parent)
  local label = ns.Widgets.Readable(button:CreateFontString(nil, "OVERLAY", W.FontFor("GameFontNormalSmall")))
  label:SetPoint("CENTER")
  label:SetText(text or "")
  label:SetTextColor(C.accent[1], C.accent[2], C.accent[3])
  button.Label = label
  button:SetSize(math.max(24, (label:GetStringWidth() or 20) + 8), 18)
  button:SetScript("OnEnter", function()
    label:SetTextColor(C.accentHover[1], C.accentHover[2], C.accentHover[3])
  end)
  button:SetScript("OnLeave", function()
    label:SetTextColor(C.accent[1], C.accent[2], C.accent[3])
  end)
  if onClick then
    button:SetScript("OnClick", onClick)
  end
  return button
end

---------------------------------------------------------------- panels, chips, numbers, empty states
-- The pieces of the 31/10/2026 design: every panel has a title in small capitals (with a note on its
-- right), numbers sit in small cards, states and sources are chips with a word, and an empty list
-- says why and what to do.

-- A panel's title (and an optional note on its right) with a line under it. Returns the title; the
-- panel's content goes under panel.TitleLine (W.PANEL_TOP from the panel's top).
W.PANEL_TOP = 34
function W.PanelTitle(panel, text, note)
  local C = W.COLORS
  local title = ns.Widgets.Readable(panel:CreateFontString(nil, "OVERLAY", W.SizedFont("GameFontHighlight", 13, true)))
  title:SetPoint("TOPLEFT", 12, -10)
  title:SetText(text and string.upper(text) or "")
  title:SetTextColor(C.text[1], C.text[2], C.text[3])
  panel.Title = title
  panel.Note = ns.Widgets.Readable(panel:CreateFontString(nil, "OVERLAY", W.FontFor("GameFontHighlightSmall")))
  panel.Note:SetPoint("TOPRIGHT", -12, -12)
  panel.Note:SetPoint("LEFT", title, "RIGHT", 12, 0)
  panel.Note:SetJustifyH("RIGHT")
  panel.Note:SetWordWrap(false)
  panel.Note:SetTextColor(C.muted[1], C.muted[2], C.muted[3])
  panel.Note:SetText(note or "")
  local line = W.Divider(panel)
  line:SetPoint("TOPLEFT", 8, -(W.PANEL_TOP - 4))
  line:SetPoint("TOPRIGHT", -8, -(W.PANEL_TOP - 4))
  panel.TitleLine = line
  function panel:SetTitle(value, noteText)
    self.Title:SetText(value and string.upper(value) or "")
    if noteText ~= nil then
      self.Note:SetText(noteText)
    end
  end
  return title
end

-- A small caption in capitals over a group of controls ("MINIMUM DISCOUNT").
function W.Caption(parent, text)
  local C = W.COLORS
  local caption = ns.Widgets.Readable(parent:CreateFontString(nil, "OVERLAY", W.SizedFont("GameFontNormalSmall", 10, true)))
  caption:SetText(text and string.upper(text) or "")
  caption:SetTextColor(C.muted[1], C.muted[2], C.muted[3])
  return caption
end

-- The chip kinds: fill, edge and text of each. "accent": orange; "ok": a verified good state;
-- "info": blue; "warn": amber (old data, the game's limits); "bad": red; "neutral": grey.
local CHIP_KINDS = {
  accent = { { 0.212, 0.157, 0.071 }, { 0.62, 0.43, 0.13 }, { 1, 0.78, 0.4 } },
  ok = { { 0.071, 0.165, 0.137 }, { 0.16, 0.45, 0.35 }, { 0.278, 0.824, 0.627 } },
  info = { { 0.078, 0.137, 0.212 }, { 0.2, 0.33, 0.5 }, { 0.49, 0.714, 0.937 } },
  warn = { { 0.2, 0.141, 0.075 }, { 0.5, 0.35, 0.18 }, { 0.957, 0.682, 0.388 } },
  bad = { { 0.2, 0.086, 0.094 }, { 0.5, 0.22, 0.24 }, { 0.945, 0.471, 0.486 } },
  neutral = { { 0.094, 0.129, 0.173 }, { 0.18, 0.231, 0.298 }, { 0.549, 0.604, 0.671 } },
}
W.CHIP_KINDS = CHIP_KINDS

-- A chip: a short word in a rounded box ("AH 48", "Stale", "Triggered"). Its width follows the text.
-- chip:Set(text, kind) changes both. A frame, so it can take a tooltip.
function W.Chip(parent, text, kind, height)
  local chip = CreateFrame("Frame", nil, parent)
  chip:SetHeight(height or 20)
  chip.Skin = W.Skin(chip, CHIP_KINDS.neutral[1], CHIP_KINDS.neutral[2], true)
  chip.Text = ns.Widgets.Readable(chip:CreateFontString(nil, "OVERLAY", W.FontFor("GameFontHighlightSmall")))
  chip.Text:SetPoint("CENTER")
  function chip:Set(value, which)
    local colors = CHIP_KINDS[which or self.kind or "neutral"] or CHIP_KINDS.neutral
    self.kind = which or self.kind
    self.Skin:SetColors(colors[1], colors[2])
    self.Text:SetTextColor(colors[3][1], colors[3][2], colors[3][3])
    self.Text:SetText(value or "")
    self:SetWidth(math.max(self.minWidth or 0, math.ceil(self.Text:GetStringWidth() or 0) + 16))
  end
  chip:Set(text, kind or "neutral")
  return chip
end

-- A number card: a caption in capitals and a big value under it ("ACTIVE  35 auctions").
-- card:SetValue(text, color) - color is a palette color, nil for the normal text.
function W.KPI(parent, caption, width, height)
  local C = W.COLORS
  local card = CreateFrame("Frame", nil, parent)
  card:SetSize(width or 150, height or 52)
  W.Skin(card, C.panel, C.border, true)
  card.Caption = W.Caption(card, caption)
  card.Caption:SetPoint("TOPLEFT", 12, -9)
  card.Caption:SetPoint("RIGHT", -8, 0)
  card.Caption:SetJustifyH("LEFT")
  card.Caption:SetWordWrap(false)
  card.Value = ns.Widgets.Readable(card:CreateFontString(nil, "OVERLAY", W.SizedFont("GameFontHighlightLarge", 18, true)))
  card.Value:SetPoint("BOTTOMLEFT", 12, 9)
  card.Value:SetPoint("RIGHT", -8, 0)
  card.Value:SetJustifyH("LEFT")
  card.Value:SetWordWrap(false)
  function card:SetValue(value, color)
    color = color or C.text
    self.Value:SetText(value or "-")
    self.Value:SetTextColor(color[1], color[2], color[3])
  end
  card:SetValue("-")
  return card
end

-- An empty state: a card in the middle of a list that says why it is empty and what to do, with an
-- optional button. state:Set(title, body, buttonText, onClick); the button hides without a text.
function W.EmptyState(parent, width)
  local C = W.COLORS
  local box = CreateFrame("Frame", nil, parent)
  box:SetSize(width or 380, 120)
  W.Skin(box, C.raised, C.border, true)
  box.Title = ns.Widgets.Readable(box:CreateFontString(nil, "OVERLAY", W.FontFor("GameFontHighlightLarge")))
  box.Title:SetPoint("TOP", 0, -16)
  box.Title:SetWidth((width or 380) - 32)
  box.Body = ns.Widgets.Readable(box:CreateFontString(nil, "OVERLAY", W.FontFor("GameFontHighlightSmall")))
  box.Body:SetPoint("TOP", box.Title, "BOTTOM", 0, -8)
  box.Body:SetWidth((width or 380) - 32)
  box.Body:SetTextColor(C.muted[1], C.muted[2], C.muted[3])
  if box.Body.SetSpacing then
    box.Body:SetSpacing(2)
  end
  box.Button = W.FlatButton(box, "", 200, 28, nil, "primary")
  box.Button:SetPoint("TOP", box.Body, "BOTTOM", 0, -12)
  function box:Set(title, body, buttonText, onClick)
    self.Title:SetText(title or "")
    self.Body:SetText(body or "")
    self.Button:SetShown(buttonText ~= nil)
    if buttonText then
      self.Button:SetText(buttonText)
      self.Button:SetWidth(math.max(160, math.ceil(self.Button.Label:GetStringWidth() or 0) + 40))
      self.Button:SetScript("OnClick", onClick)
    end
    local height = 32 + (self.Title:GetStringHeight() or 16) + 8 + (self.Body:GetStringHeight() or 14)
      + (buttonText and 40 or 0)
    self:SetHeight(math.max(80, math.ceil(height)))
  end
  return box
end

-- The colors of a rounded button: its style, picked or not, mouse over it or not. withText: the text
-- color too (a picked chip); otherwise the text keeps its color (a disabled button stays grey).
local PaintGameButton -- below, with the game's look

local function PaintButton(button, skin, withText)
  if skin.game and skin.art then
    PaintGameButton(button, skin)
    return
  end
  local C = W.COLORS
  local over = skin.over and not (button.IsEnabled and button:IsEnabled() == false)
  local fill, edge, color
  local off = button.IsEnabled and button:IsEnabled() == false
  if button.style == "primary" and off then
    fill, edge, color = C.button, C.buttonBorder, C.muted
  elseif off then
    fill, edge, color = C.chip, C.border, C.disabledText
  elseif button.style == "primary" then
    fill, edge, color = over and C.accentHover or C.accent, over and C.accentHover or C.accent, C.accentText
  elseif button.isSelected then
    fill, edge, color = over and C.accentSoftHover or C.accentSoft, C.accent, C.pickedText
  else
    fill, edge, color = over and C.buttonHover or C.button, over and C.buttonBorderHover or C.buttonBorder, C.text
  end
  skin:SetColors(fill, edge)
  for _, extra in ipairs(skin.depth or {}) do
    extra:SetShown(skin.shown ~= false and not off) -- an off button lies flat
  end
  local text = button.Label or (button.GetFontString and button:GetFontString())
  if withText and text then
    text:SetTextColor(color[1], color[2], color[3])
  end
end

-- Mouse over a rounded button: a lighter color. No texture on top: it covered the text in white.
local function HoverSkin(button, skin)
  button:HookScript("OnEnter", function(self)
    if skin.shown then
      skin.over = true
      PaintButton(self, skin, false)
    end
  end)
  button:HookScript("OnLeave", function(self)
    if skin.shown then
      skin.over = false
      PaintButton(self, skin, false)
    end
  end)
  -- A button looks off when it is off (the orange one and the others).
  for _, script in ipairs({ "OnEnable", "OnDisable" }) do
    button:HookScript(script, function(self)
      if skin.shown then
        if script == "OnDisable" then
          skin.over = false
        end
        PaintButton(self, skin, button.style ~= "primary" and not button.isSelected)
      end
    end)
  end
end

---------------------------------------------------------------- the game's look on our flat parts
-- In the Blizzard window ("WoW UI", owner's request, 05/11/2026) our flat parts take the game's own
-- art: a button gets the game's red button, a panel or a card the game's inset border on a
-- see-through dark ground (the window's own background shows through). Same frames, same places,
-- same texts as in the Auction Detonator window: only the art changes.
local GAME_BUTTON = "Interface\\Buttons\\UI-Panel-Button-"
local GAME_FILL = { 0, 0, 0, 0.42 }
local GAME_FILL_SOFT = { 0, 0, 0, 0.22 } -- a card on a panel, a list's header
local GAME_EDGE = { 0.45, 0.40, 0.31, 0.95 }
local GAME_TEXT = { 1, 0.82, 0 }         -- the game's button text
local GAME_PICKED = { 1, 1, 1 }
local GAME_OFF = { 0.5, 0.5, 0.5 }
local INSET_PIECES = { "TopLeftCorner", "TopRightCorner", "BottomLeftCorner", "BottomRightCorner", "TopEdge",
  "BottomEdge", "LeftEdge", "RightEdge" }

local gameFill, gameEdge
GameColors = function(fill, edge)
  if not gameFill then
    local C = W.COLORS
    gameFill = { [C.ground] = GAME_FILL, [C.bar] = GAME_FILL, [C.sidebar] = GAME_FILL, [C.panel] = GAME_FILL,
      [C.raised] = GAME_FILL_SOFT, [C.chip] = GAME_FILL_SOFT, [C.button] = GAME_FILL_SOFT,
      [C.buttonHover] = GAME_FILL_SOFT }
    gameEdge = { [C.border] = GAME_EDGE, [C.buttonBorder] = GAME_EDGE, [C.buttonBorderHover] = GAME_EDGE }
  end
  return gameFill[fill] or fill, gameEdge[edge] or edge
end

-- Inside a screen that has the game's look now (W.ApplyFlatTheme(screen, false))?
InGameLook = function(frame)
  local depth = 0
  while frame and depth < 30 do
    if frame.adetoGameLook ~= nil then
      return frame.adetoGameLook
    end
    frame = frame.GetParent and frame:GetParent()
    depth = depth + 1
  end
  return false
end

-- The game's red button: left cap, middle, right cap, the light under the mouse and the picked glow.
local function GameButtonArt(button, skin)
  local art = { parts = {} }
  for i, coords in ipairs({ { 0, 0.09375 }, { 0.09375, 0.53125 }, { 0.53125, 0.625 } }) do
    local texture = button:CreateTexture(nil, "BACKGROUND", nil, -6)
    texture:SetTexture(GAME_BUTTON .. "Up")
    texture:SetTexCoord(coords[1], coords[2], 0, 0.6875)
    art.parts[i] = texture
  end
  local left, middle, right = art.parts[1], art.parts[2], art.parts[3]
  left:SetPoint("TOPLEFT")
  left:SetPoint("BOTTOMLEFT")
  right:SetPoint("TOPRIGHT")
  right:SetPoint("BOTTOMRIGHT")
  middle:SetPoint("TOPLEFT", left, "TOPRIGHT")
  middle:SetPoint("BOTTOMRIGHT", right, "BOTTOMLEFT")
  art.glow = button:CreateTexture(nil, "HIGHLIGHT")
  art.glow:SetAllPoints()
  art.glow:SetTexture(GAME_BUTTON .. "Highlight")
  art.glow:SetTexCoord(0, 0.625, 0, 0.6875)
  art.glow:SetBlendMode("ADD")
  art.picked = button:CreateTexture(nil, "ARTWORK", nil, 7)
  art.picked:SetAllPoints()
  art.picked:SetTexture(GAME_BUTTON .. "Highlight")
  art.picked:SetTexCoord(0, 0.625, 0, 0.6875)
  art.picked:SetBlendMode("ADD")
  art.picked:Hide()
  button:HookScript("OnMouseDown", function(self)
    if skin.game and (not self.IsEnabled or self:IsEnabled() ~= false) then
      skin.down = true
      PaintGameButton(self, skin)
    end
  end)
  button:HookScript("OnMouseUp", function(self)
    if skin.game then
      skin.down = false
      PaintGameButton(self, skin)
    end
  end)
  return art
end

PaintGameButton = function(button, skin)
  local art = skin.art
  local off = button.IsEnabled and button:IsEnabled() == false
  local file = GAME_BUTTON .. (off and "Disabled" or (skin.down and "Down" or "Up"))
  -- The caps are 12 px wide, never more than half of a small button.
  local cap = math.max(4, math.min(12, math.floor((button:GetWidth() or 24) / 2)))
  art.parts[1]:SetWidth(cap)
  art.parts[3]:SetWidth(cap)
  for _, texture in ipairs(art.parts) do
    texture:SetTexture(file)
    texture:Show()
  end
  art.glow:SetShown(not off)
  art.picked:SetShown(button.isSelected == true and not off)
  local text = button.Label or (button.GetFontString and button:GetFontString())
  local color = off and GAME_OFF or (button.isSelected and GAME_PICKED or GAME_TEXT)
  if text and text.SetTextColor then
    text:SetTextColor(color[1], color[2], color[3])
  end
end

-- The game's inset border around a panel or a card (the art of InsetFrameTemplate), or nil where the
-- game cannot draw it here: then our 1 px lines in the game's color.
local function InsetBorder(frame)
  if not (NineSliceUtil and NineSliceUtil.ApplyLayoutByName) then
    return nil
  end
  local ok = pcall(NineSliceUtil.ApplyLayoutByName, frame, "InsetFrameTemplate")
  if not ok then
    for _, key in ipairs(INSET_PIECES) do
      local piece = frame[key]
      if type(piece) == "table" and piece.Hide then
        piece:Hide() -- a border the game left half drawn never stays
      end
    end
    return nil
  end
  local pieces = {}
  for _, key in ipairs(INSET_PIECES) do
    local piece = frame[key]
    if type(piece) == "table" and piece.SetShown then
      pieces[#pieces + 1] = piece
    end
  end
  return #pieces > 0 and pieces or nil
end

-- The game's look (on) or ours back (off), on one skin.
function Skin:SetGame(on)
  on = on == true
  if (self.game == true) == on then
    return
  end
  self.game = on
  local frame = self.frame
  local isButton = self.rounded and frame.GetObjectType and frame:GetObjectType() == "Button"
  if isButton then
    if on and not self.art then
      self.art = GameButtonArt(frame, self)
    end
    local flat = self.shown ~= false and not on
    self.bg:SetShown(flat)
    for _, line in ipairs(self.edges) do
      line:SetShown(flat)
    end
    for _, extra in ipairs(self.depth or {}) do
      extra:SetShown(flat)
    end
    if self.art then
      for _, texture in ipairs(self.art.parts) do
        texture:SetShown(on)
      end
      self.art.glow:SetShown(on)
      self.art.picked:SetShown(false)
    end
    self.over, self.down = false, false
    PaintButton(frame, self, true)
    return
  end
  -- A panel, a card, a box: the game's inset border on a see-through dark ground.
  if on and self.inset == nil then
    self.inset = InsetBorder(frame) or false
  end
  if self.rounded then
    if on then
      self.bg:SetColorTexture(1, 1, 1) -- square, like the game's insets
    else
      W.RoundTexture(self.bg)
    end
  end
  for _, piece in ipairs(self.inset or {}) do
    piece:SetShown(on)
  end
  local lines = not (on and self.inset)
  for _, line in ipairs(self.edges) do
    line:SetShown(self.shown ~= false and lines)
  end
  if self.fill then
    self:SetColors(self.fill, self.edge)
  end
end

-- A square flat background with a 1 px border (windows and bars).
function W.Flat(frame, fill, border)
  frame.FlatSkin = W.Skin(frame, fill, border, false)
  frame.FlatBg = frame.FlatSkin.bg
  return frame.FlatBg
end

-- A flat button, rounded. style: "primary" (orange, the main action), "secondary" (dark) or "nav"
-- (text with an orange line under it when selected: W.SetNavSelected).
function W.FlatButton(parent, text, width, height, onClick, style)
  style = style or "secondary"
  local C = W.COLORS
  local button = CreateFrame("Button", nil, parent)
  button:SetSize(width or 100, height or 30)
  button.style = style
  if style ~= "nav" then
    local fill = style == "primary" and C.accent or C.button
    local edge = style == "primary" and C.accent or C.buttonBorder
    button.Skin = W.Skin(button, fill, edge, true)
  end
  local labelFont = W.FontFor(style == "nav" and "GameFontNormal" or "GameFontHighlight")
  local label = ns.Widgets.Readable(button:CreateFontString(nil, "OVERLAY", labelFont))
  label:SetPoint("CENTER")
  label:SetText(text or "")
  button.Label = label
  if button.SetFontString then
    button:SetFontString(label)
  end
  local color = style == "primary" and C.accentText or (style == "nav" and C.muted or C.text)
  label:SetTextColor(color[1], color[2], color[3])
  if style == "nav" then
    local hover = button:CreateTexture(nil, "HIGHLIGHT")
    hover:SetAllPoints()
    hover:SetColorTexture(1, 1, 1, 0.05)
  else
    HoverSkin(button, button.Skin)
  end
  if style == "nav" then
    button.Line = button:CreateTexture(nil, "OVERLAY")
    button.Line:SetPoint("BOTTOMLEFT", 8, 0)
    button.Line:SetPoint("BOTTOMRIGHT", -8, 0)
    button.Line:SetHeight(3)
    button.Line:SetColorTexture(C.accent[1], C.accent[2], C.accent[3])
    button.Line:Hide()
  end
  function button:SetText(value)
    self.Label:SetText(value or "")
  end
  function button:GetText()
    return self.Label:GetText()
  end
  if onClick then
    button:SetScript("OnClick", onClick)
  end
  return button
end

-- The selected screen in the Auction Detonator top bar: white text and the orange line.
function W.SetNavSelected(button, selected)
  local C = W.COLORS
  if button.Line then
    button.Line:SetShown(selected == true)
  end
  local color = selected and { 1, 1, 1 } or C.muted
  button.Label:SetTextColor(color[1], color[2], color[3])
  button.selected = selected == true
end

---------------------------------------------------------------- the flat look on any screen
-- Inside the Auction Detonator window every screen takes the flat look without being rebuilt: the game's
-- templates (red buttons, carved insets, input boxes) are hidden and flat ones show in their place.
-- Back in the Blizzard window, W.ApplyFlatTheme(root, false) brings the game's look back.
local flatState = setmetatable({}, { __mode = "k" })
local TEMPLATE_PARTS = { "Left", "Middle", "Right", "Mid", "NineSlice", "Bg" }

local function TemplateParts(obj)
  local parts = {}
  for _, key in ipairs(TEMPLATE_PARTS) do
    local part = obj[key]
    if type(part) == "table" and part.SetAlpha then
      parts[#parts + 1] = part
    end
  end
  return parts
end

local function KindOf(obj)
  local objectType = obj.GetObjectType and obj:GetObjectType()
  if objectType == "Button" and obj.Left and obj.Right then
    return "button"
  elseif objectType == "EditBox" and obj.Left then
    return "edit"
  elseif obj.NineSlice then
    return "panel"
  end
  return nil
end

-- The font to give back to a box or a button: only a named font of the game (or of another addon).
-- A box changed by SetFont (another addon's skin) gives its own hidden font: set back on the box, the
-- font took itself as its parent and the game crashed (STACK_OVERFLOW) when the auction house closed.
-- Then the template's own font comes back instead.
local function NamedFont(font, fallback)
  local name = type(font) == "table" and font.GetName and font:GetName()
  if type(name) == "string" and name ~= "" and _G[name] == font then
    return font
  end
  return _G[fallback] and fallback or nil
end
W.NamedFont = NamedFont

local function FlatOne(obj, on)
  local skins = skinsOf[obj]
  if skins then
    for _, skin in ipairs(skins) do
      if not skin.overlay then
        skin:SetGame(not on)
      end
    end
  end
  local state = flatState[obj]
  if state == false then
    return -- nothing of a template here
  end
  if not state then
    if not on then
      return
    end
    local kind = KindOf(obj)
    local parts = kind and TemplateParts(obj) or {}
    if #parts == 0 then
      flatState[obj] = false
      return
    end
    local C = W.COLORS
    local fill, edge = C.panel, C.border
    if kind == "button" then
      fill, edge = C.button, C.buttonBorder
      if obj.style == "primary" then
        fill, edge = C.accent, C.accent
      end
    elseif kind == "edit" then
      fill, edge = C.ground, C.buttonBorder
    end
    state = { kind = kind, parts = parts, skin = W.Skin(obj, fill, edge, kind ~= "panel", -7) }
    state.skin.overlay = true -- the flat cover of a template: hidden in the game's look, never its art
    if kind == "edit" then
      -- The game's box art starts 5 px left of the text: the outline goes there, not on the text.
      local skin = state.skin
      for _, texture in ipairs({ skin.bg, skin.edges[1] }) do
        if texture then
          texture:ClearAllPoints()
          texture:SetPoint("TOPLEFT", -5, 2)
          texture:SetPoint("BOTTOMRIGHT", 0, -2)
        end
      end
      obj:HookScript("OnEditFocusGained", function()
        if state.on then
          skin:SetColors(C.ground, C.accent)
        end
      end)
      obj:HookScript("OnEditFocusLost", function()
        if state.on then
          skin:SetColors(C.ground, C.buttonBorder)
        end
      end)
      state.font = NamedFont(obj.GetFontObject and obj:GetFontObject(), "ChatFontNormal")
    end
    if kind == "button" then
      state.font = NamedFont(obj.GetNormalFontObject and obj:GetNormalFontObject(), "GameFontNormal")
      state.glow = obj.GetHighlightTexture and obj:GetHighlightTexture()
      HoverSkin(obj, state.skin)
    end
    flatState[obj] = state
  end
  state.on = on
  for _, part in ipairs(state.parts) do
    part:SetAlpha(on and 0 or 1)
  end
  state.skin:SetShown(on)
  -- Our own font in both looks: the texts keep the size they have in the Auction Detonator window,
  -- so nothing grows over its neighbor in the Blizzard window (05/11/2026).
  if state.kind == "edit" and obj.SetFontObject and state.font then
    obj:SetFontObject(W.FontFor("GameFontHighlight"))
  end
  if state.kind == "button" then
    if obj.SetNormalFontObject then
      if on then
        obj:SetNormalFontObject(obj.style == "primary" and W.DarkFontFor("GameFontHighlight")
          or W.FontFor("GameFontHighlight"))
        PaintButton(obj, state.skin, false)
      elseif state.font then
        obj:SetNormalFontObject(W.FontFor("GameFontNormal"))
      end
    end
    if state.glow then
      state.glow:SetAlpha(on and 0 or 1)
    end
    state.skin.over = false
    if obj.isSelected ~= nil then
      W.SetSelected(obj, obj.isSelected) -- the picked look of the right style
    end
  end
end

local function ApplyAll(root, on)
  FlatOne(root, on)
  if root.GetChildren then
    for _, child in ipairs({ root:GetChildren() }) do
      ApplyAll(child, on)
    end
  end
end

-- The flat look (on = true) or the game's look on a frame and everything inside it. Parts built
-- inside it later take the same look (W.Skin asks InGameLook).
function W.ApplyFlatTheme(root, on)
  if not root then
    return
  end
  root.adetoGameLook = not on
  ApplyAll(root, on)
end

-- Our clean look (flat parts, the clean font) in every theme but the game's one (UI/Theme.lua).
function W.FlatLook()
  return not (ns.Theme and ns.Theme.IsGame())
end

-- While frame shows: the clean font and the flat look on everything inside it, also on parts built
-- since. owner: its name for W.SetFlatFonts (no owner: its fonts stay as they are). A child frame watches,
-- so the window's own OnShow stays free.
function W.KeepFlat(frame, owner)
  local function On()
    local flat = W.FlatLook()
    W.ApplyFlatTheme(frame, flat)
    if owner then
      W.SetFlatFonts(flat, owner)
    end
  end
  local watcher = CreateFrame("Frame", nil, frame)
  watcher:SetScript("OnShow", On)
  watcher:SetScript("OnHide", function()
    if owner then
      W.SetFlatFonts(false, owner)
    end
  end)
end

---------------------------------------------------------------- windows that move
-- Every window of ours moves by its top and opens again where you left it (owner's request,
-- 05/11/2026). The place is kept when you let it go and when it closes (Config windowPos, by the
-- window's name). A window docked to a game window (next to the vendor) keeps docking until you move
-- it once: only a place on the screen itself is kept.
local function SavedPlaces()
  local all = ns.Config.Get("windowPos")
  if type(all) ~= "table" then
    all = {}
    ns.Config.Set("windowPos", all)
  end
  return all
end

local function SavePlace(frame, key)
  local point, relative, relativePoint, x, y = frame:GetPoint(1)
  if point and (relative == nil or relative == UIParent) and x and y then
    SavedPlaces()[key] = { point = point, relativePoint = relativePoint or point, x = x, y = y }
  end
end

local function RestorePlace(frame, key)
  local place = SavedPlaces()[key]
  if type(place) == "table" and place.point and place.x and place.y then
    frame:ClearAllPoints()
    frame:SetPoint(place.point, UIParent, place.relativePoint or place.point, place.x, place.y)
    return true
  end
  return false
end
W.RestorePlace = RestorePlace

-- frame moves by handle (its top bar; the whole window when there is none). key: the name it is kept
-- under. keepGameLayout: a game window (the auction house) is not left "user placed" in the game's
-- own layout file, so the game never fights our place.
function W.Movable(frame, key, handle, keepGameLayout)
  if not (frame and key) then
    return
  end
  handle = handle or frame
  frame:SetMovable(true)
  if frame.SetClampedToScreen then
    frame:SetClampedToScreen(true)
  end
  handle:EnableMouse(true)
  handle:RegisterForDrag("LeftButton")
  handle:SetScript("OnDragStart", function()
    if frame.IsProtected and frame:IsProtected() and InCombatLockdown and InCombatLockdown() then
      return
    end
    frame:StartMoving()
  end)
  handle:SetScript("OnDragStop", function()
    frame:StopMovingOrSizing()
    if keepGameLayout and frame.SetUserPlaced then
      frame:SetUserPlaced(false)
    end
    SavePlace(frame, key)
  end)
  frame:HookScript("OnHide", function()
    if not keepGameLayout then -- a game window: only where you dragged it
      SavePlace(frame, key)
    end
  end)
  -- Where you left it, after the code that placed it (a window docked to the vendor, the game's
  -- panels) is done.
  frame:HookScript("OnShow", function()
    if RestorePlace(frame, key) == false or not C_Timer then
      return
    end
    C_Timer.After(0, function()
      if frame:IsShown() then
        RestorePlace(frame, key)
      end
    end)
  end)
end

-- A window of ours apart from the auction house (Workshop, Vault, Craft route...), in the look of the
-- Auction Detonator window: flat, with a slim title bar. The content starts 28 px down, as it did in
-- the game's window frame. frame.Title and frame.CloseButton as in that frame.
function W.Window(name, title)
  local C = W.COLORS
  local frame = CreateFrame("Frame", name, UIParent)
  frame:SetClampedToScreen(true)
  W.Flat(frame, C.ground, C.border)
  local bar = CreateFrame("Frame", nil, frame)
  bar:SetPoint("TOPLEFT", 1, -1)
  bar:SetPoint("TOPRIGHT", -1, -1)
  bar:SetHeight(24)
  W.Flat(bar, C.bar, C.border)
  local logo = bar:CreateTexture(nil, "ARTWORK")
  logo:SetSize(18, 18)
  logo:SetPoint("LEFT", 6, 0)
  logo:SetTexture("Interface\\AddOns\\AuctionDetonator\\Media\\IconRound")
  frame.Title = ns.Widgets.Readable(bar:CreateFontString(nil, "OVERLAY", W.SizedFont("GameFontHighlight", 13, true)))
  frame.Title:SetPoint("LEFT", logo, "RIGHT", 6, 0)
  frame.Title:SetText(title or "Auction Detonator")
  frame.CloseButton = W.FlatButton(bar, "x", 22, 18, function()
    frame:Hide()
  end)
  frame.CloseButton:SetPoint("RIGHT", -3, 0)
  W.Tooltip(frame.CloseButton, CLOSE or "Close")
  if name then
    W.Movable(frame, name, bar) -- by its title bar
  end
  W.KeepFlat(frame, name)
  if ns.Theme then
    ns.Theme.GameArt(frame) -- the WoW UI theme: the game's dialog frame around it
  end
  frame:Hide() -- the watcher sees the first Show
  if ns.Gamepad then
    ns.Gamepad.Register(frame) -- the Gamepad UI: the controller drives it (UI/Gamepad.lua)
  end
  return frame
end

-- Selected / normal look for a group of buttons (chips, side tabs).
-- The game's look: gold glow and gold text. The flat look: soft orange with an orange outline.
function W.SetSelected(button, selected)
  button.isSelected = selected == true
  local flat = flatState[button]
  local skin = (flat and flat.on and flat.skin) or button.Skin
  if skin then
    if button.SelectedGlow then
      button.SelectedGlow:Hide()
    end
    -- A chip picked in the game's look keeps its highlight locked: in the flat look it would stay on.
    if button.UnlockHighlight then
      button:UnlockHighlight()
    end
    PaintButton(button, skin, true)
    return
  end
  if not button.SelectedGlow then
    button.SelectedGlow = button:CreateTexture(nil, "OVERLAY")
    button.SelectedGlow:SetPoint("TOPLEFT", 3, -3)
    button.SelectedGlow:SetPoint("BOTTOMRIGHT", -3, 3)
    button.SelectedGlow:SetColorTexture(1, 0.75, 0.1, 0.35)
    button.SelectedGlow:SetBlendMode("ADD")
  end
  button.SelectedGlow:SetShown(selected == true)
  local text = button.GetFontString and button:GetFontString()
  if text then
    if selected then
      text:SetTextColor(1, 0.82, 0)
    else
      text:SetTextColor(0.8, 0.8, 0.8)
    end
  end
  if selected then
    button:LockHighlight()
  else
    button:UnlockHighlight()
  end
end

---------------------------------------------------------------- keys of a screen
-- A screen that answers some keys (Enter posts, buys...). handler(self, key) returns true when it
-- used the key; every other key goes on to the game (moving, the chat, Escape, a controller's
-- buttons). In combat the screen takes no key at all: the game blocks the switch that passes keys
-- on, and a screen stuck on "keep the key" ate every key and every gamepad button (06/11/2026).
-- After a key it used, the next keys go on to the game again at once.
local keyScreens = {}

local function KeysOn(frame)
  if ns.Compat.InCombat() then
    return false
  end
  frame:EnableKeyboard(true)
  if frame.SetPropagateKeyboardInput then
    frame:SetPropagateKeyboardInput(true)
  end
  return true
end

function W.ScreenKeys(frame, handler)
  keyScreens[frame] = true
  KeysOn(frame)
  frame:SetScript("OnKeyDown", function(self, key)
    if ns.Compat.InCombat() or not self.SetPropagateKeyboardInput then
      return
    end
    if handler(self, key) then
      self:SetPropagateKeyboardInput(false)
      if C_Timer and C_Timer.After then
        C_Timer.After(0, function()
          if not ns.Compat.InCombat() then
            self:SetPropagateKeyboardInput(true)
          end
        end)
      end
    else
      self:SetPropagateKeyboardInput(true)
    end
  end)
end

ns.Events.OnGame("PLAYER_REGEN_DISABLED", function()
  for frame in pairs(keyScreens) do
    frame:EnableKeyboard(false)
  end
end)
ns.Events.OnGame("PLAYER_REGEN_ENABLED", function()
  for frame in pairs(keyScreens) do
    KeysOn(frame)
  end
end)

W.L = L

ns.Events.On("Enabled", function()
  W.ApplyTextScale()
end)
