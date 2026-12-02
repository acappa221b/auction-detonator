-- AuctionDetonator: the settings page (gear button, or Game Menu > Options > AddOns > Auction Detonator).
-- Left: the basics. Right: Goblin Gossip (which news show up). Under them: sizes, sharing and the buttons.
-- What shows (screens, windows, panels, tooltip lines) is on the sub-page Feature Toggle (UI/FeatureToggle.lua).
local _, ns = ...

local Options = {}
ns.Options = Options

local L = ns.L
local W = ns.Widgets

local category, featureCategory

local BASICS = {
  { key = "openOnSell", label = "OPT_OPEN_ON_SELL" },
  { key = "autoScanOnOpen", label = "OPT_AUTOSCAN" },
  { key = "enterToPost", label = "OPT_ENTER" },
  { key = "trackGuildBank", label = "OPT_GUILD_BANK" },
  -- Mastercraft compatibility mode (UI/Mastercraft.lua): only means something with Mastercraft on.
  { key = "mastercraftCompat", label = "OPT_MASTERCRAFT",
    set = function(value) ns.Mastercraft.SetOn(value) end },
}

-- The page: two columns over a band that runs the whole width. The game's canvas is about 570 tall and
-- has no scroll of its own; ours appears only if the text doesn't fit (a big Text size, a long language).
local PAGE_WIDTH = 610
local LEFT_X, LEFT_WIDTH = 16, 290
local RIGHT_X, RIGHT_WIDTH = 322, 284
local KIND_WIDTH = 140
local BAND_X, SHARE_X = 90, 144
local ROW_HEIGHT = 22

-- A checkbox on a line of its own: a long text wraps inside the column and pushes the next line down.
local function Check(rows, parent, width, label, getter, setter, anchor, x, y)
  local row = CreateFrame("Frame", nil, parent)
  row:SetSize(width, ROW_HEIGHT)
  row:SetPoint("TOPLEFT", anchor, "BOTTOMLEFT", x or 0, y or 0)
  row.Check = W.Checkbox(row, label, getter, setter)
  row.Check:SetPoint("LEFT", 0, 0)
  row.Check.Label:SetWidth(width - 28)
  row.Check.Label:SetWordWrap(true)
  row.Check.Label:SetJustifyH("LEFT")
  rows[#rows + 1] = row
  return row
end

local function NotifyCheck(rows, parent, kind, anchor, x, y)
  return Check(rows, parent, KIND_WIDTH, L["NOTIFY_" .. string.upper(kind)], function()
    return ns.Config.Get("notify")[kind] == true
  end, function(value)
    ns.Config.Get("notify")[kind] = value
    ns.Events.Fire("ConfigChanged", "notify")
  end, anchor, x, y)
end

local function RowHeight(row)
  return math.max(ROW_HEIGHT, row.Check.Label:GetStringHeight() + 2)
end

local function Build()
  local panel = CreateFrame("Frame")
  panel.name = "Auction Detonator"
  local rows = {}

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

  local title = W.Text(content, "GameFontNormalLarge", "Auction Detonator")
  title:SetPoint("TOPLEFT", LEFT_X, -14)
  local sub = W.Text(content, "GameFontHighlightSmall", L["OPT_SUBTITLE"])
  sub:SetPoint("TOPLEFT", title, "BOTTOMLEFT", 0, -6)

  -- Left column: basics. (Price: always 1 copper under the best other offer, never chasing a
  -- dump or a bait; the duration buttons decide how long.)
  local previous = sub
  for i, option in ipairs(BASICS) do
    previous = Check(rows, content, LEFT_WIDTH, L[option.label], function()
      return ns.Config.Get(option.key)
    end, function(value)
      if option.set then
        option.set(value)
      else
        ns.Config.Set(option.key, value)
      end
    end, previous, i == 1 and -4 or 0, i == 1 and -8 or 0)
  end
  -- Collecting the mail: how many bag slots stay free (the items wait, the gold is still taken).
  local freeLabel = W.Text(content, "GameFontHighlightSmall", L["OPT_MAIL_KEEP_FREE"])
  freeLabel:SetPoint("TOPLEFT", previous, "BOTTOMLEFT", 4, -8)
  freeLabel:SetWidth(LEFT_WIDTH - 56)
  freeLabel:SetWordWrap(true)
  freeLabel:SetJustifyH("LEFT")
  local free = CreateFrame("EditBox", nil, content, "InputBoxTemplate")
  free:SetSize(36, 20)
  free:SetPoint("LEFT", freeLabel, "RIGHT", 10, 0)
  free:SetAutoFocus(false)
  free:SetNumeric(true)
  free:SetMaxLetters(2)
  free:SetText(tostring(ns.Config.Get("mailKeepFree")))
  local function SaveFree(self)
    local value = tonumber(self:GetText())
    if value and value >= 0 and value <= 20 then
      ns.Config.Set("mailKeepFree", value)
    end
    self:SetText(tostring(ns.Config.Get("mailKeepFree")))
    self:ClearFocus()
  end
  free:SetScript("OnEnterPressed", SaveFree)
  free:SetScript("OnEditFocusLost", SaveFree)
  panel.MailKeepFree = free
  W.Tooltip(free, L["OPT_MAIL_KEEP_FREE"], L["OPT_MAIL_KEEP_FREE_TIP"])

  -- What shows (screens, windows, panels, tooltip lines): the Feature Toggle page.
  local featuresHint = W.Text(content, "GameFontHighlightSmall", L["OPT_FEATURES_HINT"])
  featuresHint:SetPoint("TOPLEFT", freeLabel, "BOTTOMLEFT", 0, -10)
  featuresHint:SetWidth(LEFT_WIDTH - 8)
  featuresHint:SetWordWrap(true)
  featuresHint:SetJustifyH("LEFT")
  local features = W.Button(content, L["FEAT_TITLE"], 180, 22, Options.OpenFeatures)
  features:SetPoint("TOPLEFT", featuresHint, "BOTTOMLEFT", 0, -6)
  W.Tooltip(features, L["FEAT_TITLE"], L["FEAT_HINT"])
  panel.Features = features
  local leftBottom = features

  -- Right column: Goblin Gossip.
  local gossip = W.Text(content, "GameFontNormal", L["OPT_GOSSIP"])
  gossip:SetPoint("TOPLEFT", content, "TOPLEFT", RIGHT_X, -48)
  local gossipHint = W.Text(content, "GameFontDisableSmall", L["OPT_GOSSIP_HINT"])
  gossipHint:SetPoint("TOPLEFT", gossip, "BOTTOMLEFT", 0, -4)
  gossipHint:SetWidth(RIGHT_WIDTH)
  gossipHint:SetWordWrap(true)
  previous = Check(rows, content, RIGHT_WIDTH, L["OPT_NOTIFY_CHAT"], function()
    return ns.Config.Get("notifyChat")
  end, function(value)
    ns.Config.Set("notifyChat", value)
  end, gossipHint, -4, -6)
  previous = Check(rows, content, RIGHT_WIDTH, L["OPT_NOTIFY_SOUND"], function()
    return ns.Config.Get("notifySound")
  end, function(value)
    ns.Config.Set("notifySound", value)
  end, previous)
  local kindsLabel = W.Text(content, "GameFontNormalSmall", L["OPT_NOTIFY_KINDS"])
  kindsLabel:SetPoint("TOPLEFT", previous, "BOTTOMLEFT", 4, -8)
  -- The kinds of news, two to a line; the left one of each line carries the column down.
  previous = kindsLabel
  for i, kind in ipairs(ns.Activity.KINDS) do
    local row = NotifyCheck(rows, content, kind, previous, i == 1 and -4 or 0, i == 1 and -2 or 0)
    if i % 2 == 0 then
      row:ClearAllPoints()
      row:SetPoint("TOPLEFT", previous, "TOPRIGHT", 4, 0)
      previous.Twin, row.Twin = row, previous
    else
      previous = row
    end
  end
  -- How many days before an alt's mail expires the warning comes.
  local daysLabel = W.Text(content, "GameFontHighlightSmall", L["OPT_MAIL_EXPIRE_DAYS"])
  daysLabel:SetPoint("TOPLEFT", previous, "BOTTOMLEFT", 4, -8)
  daysLabel:SetWidth(RIGHT_WIDTH - 48)
  daysLabel:SetWordWrap(true)
  local days = CreateFrame("EditBox", nil, content, "InputBoxTemplate")
  days:SetSize(36, 20)
  days:SetPoint("LEFT", daysLabel, "RIGHT", 10, 0)
  days:SetAutoFocus(false)
  days:SetNumeric(true)
  days:SetMaxLetters(2)
  days:SetText(tostring(ns.Config.Get("mailExpireDays")))
  local function SaveDays(self)
    local value = tonumber(self:GetText())
    if value and value >= 1 and value <= 30 then
      ns.Config.Set("mailExpireDays", value)
    end
    self:SetText(tostring(ns.Config.Get("mailExpireDays")))
    self:ClearFocus()
  end
  days:SetScript("OnEnterPressed", SaveDays)
  days:SetScript("OnEditFocusLost", SaveDays)
  panel.MailExpireDays = days
  W.Tooltip(days, L["OPT_MAIL_EXPIRE_DAYS"], L["OPT_MAIL_EXPIRE_DAYS_TIP"])

  -- The band under the two columns. Size: the auction house window (with our tabs in it) and the
  -- text of our screens. Then sharing prices and the buttons.
  local ahSize = W.Stepper(content, L["OPT_AH_SIZE"], "ahScale", 0.05, 0.7, 1.5, ns.Scale.ApplyWindows)
  ahSize:SetPoint("TOPLEFT", content, "TOPLEFT", BAND_X, -440)
  local sizeLabel = W.Text(content, "GameFontNormal", L["OPT_SIZE"])
  sizeLabel:SetPoint("RIGHT", ahSize, "LEFT", -4, 0)
  sizeLabel:SetWidth(BAND_X - LEFT_X - 4)
  local textSize = W.Stepper(content, L["OPT_TEXT_SIZE"], "textScale", 0.05, W.TEXT_SCALE_MIN, W.TEXT_SCALE_MAX,
    function()
      W.ApplyTextScale()
      panel.Fit()
    end)
  textSize:SetPoint("LEFT", ahSize, "RIGHT", 0, 0)
  local export = W.Button(content, L["SHARE_EXPORT"], 150, 22, ns.Dialogs.ExportPrices)
  export:SetPoint("TOPLEFT", ahSize, "BOTTOMLEFT", SHARE_X - BAND_X, -6)
  local shareLabel = W.Text(content, "GameFontNormal", L["OPT_SHARE"])
  shareLabel:SetPoint("RIGHT", export, "LEFT", -4, 0)
  shareLabel:SetWidth(SHARE_X - LEFT_X - 4)
  local import = W.Button(content, L["SHARE_IMPORT"], 150, 22, ns.Dialogs.ImportPrices)
  import:SetPoint("LEFT", export, "RIGHT", 4, 0)
  local sync = W.Button(content, L["SYNC_GUILD"], 150, 22, function()
    ns.Sync.Send()
  end)
  sync:SetPoint("LEFT", import, "RIGHT", 4, 0)
  -- On by default: the prices guild members share come in (marked as theirs, never a buying limit).
  local guildSync = Check(rows, content, PAGE_WIDTH - LEFT_X * 2, L["OPT_GUILD_SYNC"], function()
    return ns.Config.Get("guildSync")
  end, function(value)
    ns.Config.Set("guildSync", value)
  end, export, LEFT_X - 4 - SHARE_X, -2)
  W.Tooltip(guildSync.Check, L["OPT_GUILD_SYNC"], L["OPT_GUILD_SYNC_TIP"])
  panel.GuildSync = guildSync.Check
  -- Shared (on) or 100% local (off): asked at the first scan, changed here any time (Companion.SetMode).
  local community = Check(rows, content, PAGE_WIDTH - LEFT_X * 2, L["OPT_DATA_MODE"], function()
    return ns.Companion.Mode() == "shared"
  end, function(value)
    ns.Companion.SetMode(value and "shared" or "local")
    ns.Print(value and L["DATA_MODE_SHARED_ON"] or L["DATA_MODE_LOCAL_ON"])
  end, guildSync)
  W.Tooltip(community.Check, L["OPT_DATA_MODE"], L["OPT_DATA_MODE_TIP"])
  panel.CommunityShare = community.Check
  local shelves = W.Button(content, L["SHELF_CLEAR_NEVER"], 200, 22, function()
    ns.Dialogs.Confirm(L["SHELF_CLEAR_NEVER_PROMPT"], ns.Shelves.ClearNever)
  end)
  shelves:SetPoint("TOPLEFT", community, "BOTTOMLEFT", 4, -2)
  local manual = W.Button(content, L["MANUAL_TITLE"], 200, 22, function()
    ns.Manual.Show(1)
  end)
  manual:SetPoint("LEFT", shelves, "RIGHT", 4, 0)

  local about = W.Text(content, "GameFontDisableSmall",
    string.format("%s %s  |  CurseForge 1746659  |  /adeto", L["STATUS_VERSION"]:gsub("%%s", ""), ns.Compat.GetVersion()))
  about:SetPoint("TOPRIGHT", content, "TOPRIGHT", -4, -18)

  -- The text decides how tall the lines are, so the page is measured each time it shows.
  function panel.Fit()
    for _, row in ipairs(rows) do
      row:SetHeight(math.max(RowHeight(row), row.Twin and RowHeight(row.Twin) or 0))
    end
    local top, leftEnd, rightEnd = content:GetTop(), leftBottom:GetBottom(), daysLabel:GetBottom()
    local boxEnd = days:GetBottom()
    if rightEnd and boxEnd then
      rightEnd = math.min(rightEnd, boxEnd)
    end
    if not (top and leftEnd and rightEnd) then
      return
    end
    ahSize:SetPoint("TOPLEFT", content, "TOPLEFT", BAND_X, -(top - math.min(leftEnd, rightEnd) + 8))
    local bottom = shelves:GetBottom()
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
    panel.Fit()
    C_Timer.After(0, panel.Fit)
  end)
  panel:SetScript("OnSizeChanged", panel.Fit)
  return panel
end

-- Our page in the game's Options, AddOns tab. The Feature Toggle sub-page is built apart: an error
-- in it once stopped the page from reaching the AddOns tab, and Options opened on the game's own
-- pages (10/11/2026). Now the page always gets there, and the error shows in /adeto errors.
function Options.Register()
  if category or not (Settings and Settings.RegisterCanvasLayoutCategory and Settings.RegisterAddOnCategory) then
    return
  end
  local panel = Build()
  local okToggle, togglePanel = pcall(ns.FeatureToggle.Build)
  if not okToggle then
    ns.ReportError("Feature Toggle", togglePanel)
    togglePanel = nil
  end
  category = Settings.RegisterCanvasLayoutCategory(panel, "Auction Detonator")
  -- Feature Toggle: a sub-page under ours (a game without sub-pages: a small window of ours).
  if togglePanel and Settings.RegisterCanvasLayoutSubcategory then
    local ok, sub = pcall(Settings.RegisterCanvasLayoutSubcategory, category, togglePanel, L["FEAT_TITLE"])
    featureCategory = ok and sub or nil
    if not ok then
      ns.ReportError("Feature Toggle", sub)
    end
  end
  Settings.RegisterAddOnCategory(category)
end

-- Tests: forget the registered pages (nil), or put them back.
function Options.SetCategoriesForTests(main, features)
  category, featureCategory = main, features
end

function Options.Open()
  if category and Settings.OpenToCategory then
    Settings.OpenToCategory(category:GetID())
  end
end

function Options.OpenFeatures()
  if not (featureCategory and Settings.OpenToCategory) then
    ns.FeatureToggle.ShowWindow()
    return
  end
  Settings.OpenToCategory(featureCategory:GetID())
  -- Some versions open only the top page: then the sub-page is picked by hand.
  local settings = SettingsPanel
  if settings and settings.GetCurrentCategory and settings.SelectCategory and settings:GetCurrentCategory() ~= featureCategory then
    pcall(settings.SelectCategory, settings, featureCategory)
  end
end

ns.Events.On("Enabled", function()
  local ok, err = pcall(Options.Register)
  if not ok then
    ns.ReportError("Options", err)
  end
end)
