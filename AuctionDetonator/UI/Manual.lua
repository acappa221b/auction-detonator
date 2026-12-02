-- Auction Detonator: the Smart Goblin's Manual, in the look of our window (UI/Shell.lua): a header, the
-- chapters on the left, the chapter's title and one line of what it is for, then a few numbered steps,
-- small pictures cut from the game and one goblin tip. It opens by itself the first time, and again
-- when new chapters arrive. A picture only loads when its chapter shows (SetTexture).
--
-- To add a chapter: add it to a section of SECTIONS (id, since = the new VERSION, steps = how many),
-- raise VERSION, and write in the 8 locale files MANUAL_<ID>_TITLE, _WHAT (one line), _STEP1.._STEPn and
-- _TIP. In those texts {KEY} shows L["KEY"] in orange (so a button's name is always the one on screen)
-- and <text> shows that text in orange (keys, commands).
-- Pictures: tools/make-manual-images.py makes Media/Manual/*.tga and the block below. They are in
-- English in every language.
local _, ns = ...

local Manual = {}
ns.Manual = Manual

local L = ns.L
local W = ns.Widgets

Manual.VERSION = 11

-- GENERATED PICTURES (tools/make-manual-images.py): do not edit by hand.
Manual.PICTURES = {
  start_menu = { w = 318, h = 255, tw = 512, th = 256, dw = 314, dh = 253 },
  sniper_status = { w = 421, h = 127, tw = 512, th = 128, dw = 400, dh = 122 },
  sniper_buy = { w = 256, h = 360, tw = 256, th = 512, dw = 251, dh = 354 },
  search_results = { w = 511, h = 167, tw = 512, th = 256, dw = 441, dh = 144 },
  item_page = { w = 465, h = 128, tw = 512, th = 128, dw = 464, dh = 128 },
  lists_table = { w = 483, h = 247, tw = 512, th = 256, dw = 381, dh = 195 },
  sell_market = { w = 363, h = 256, tw = 512, th = 256, dw = 327, dh = 230 },
  sell_post = { w = 271, h = 256, tw = 512, th = 256, dw = 263, dh = 248 },
  bags_queue = { w = 489, h = 255, tw = 512, th = 256, dw = 391, dh = 205 },
  bags_item = { w = 256, h = 365, tw = 256, th = 512, dw = 263, dh = 375 },
  auctions_top = { w = 512, h = 96, tw = 512, th = 128, dw = 464, dh = 88 },
  auctions_rows = { w = 512, h = 121, tw = 512, th = 128, dw = 496, dh = 117 },
  alerts_list = { w = 487, h = 185, tw = 512, th = 256, dw = 364, dh = 138 },
  alerts_form = { w = 302, h = 256, tw = 512, th = 256, dw = 286, dh = 242 },
  opps_table = { w = 464, h = 128, tw = 512, th = 128, dw = 405, dh = 112 },
  opps_route = { w = 256, h = 246, tw = 256, th = 256, dw = 245, dh = 236 },
  prof_level = { w = 512, h = 199, tw = 512, th = 256, dw = 531, dh = 206 },
  prof_profit = { w = 502, h = 128, tw = 512, th = 128, dw = 504, dh = 129 },
  workshop = { w = 315, h = 256, tw = 512, th = 256, dw = 344, dh = 280 },
  mail_letter = { w = 435, h = 128, tw = 512, th = 128, dw = 381, dh = 112 },
  inbox_bar = { w = 489, h = 75, tw = 512, th = 128, dw = 457, dh = 70 },
  vault = { w = 512, h = 76, tw = 512, th = 128, dw = 515, dh = 77 },
  gossip = { w = 300, h = 128, tw = 512, th = 128, dw = 311, dh = 132 },
}
-- END GENERATED PICTURES

Manual.PICTURE_PATH = "Interface\\AddOns\\AuctionDetonator\\Media\\Manual\\"

-- steps: how many numbered steps (plain: lines without numbers). right: pictures in a column on the
-- right. below: pictures under the steps, side by side when they fit. soon: only a "Coming soon" note.
Manual.SECTIONS = {
  { id = "START", chapters = {
    { id = "START", since = 7, steps = 4, right = { "start_menu" } },
  } },
  { id = "BUYING", chapters = {
    { id = "SNIPER", since = 3, steps = 4, right = { "sniper_buy" }, below = { "sniper_status" } },
    { id = "SEARCH", since = 7, steps = 4, below = { "search_results", "item_page" } },
    { id = "LISTS", since = 7, steps = 4, right = { "lists_table" } },
    { id = "BIDS", since = 11, steps = 3 },
  } },
  { id = "SELLING", chapters = {
    { id = "SELL", since = 1, steps = 4, below = { "sell_market", "sell_post" } },
    { id = "BAGS", since = 7, steps = 4, right = { "bags_item" }, below = { "bags_queue" } },
    { id = "AUCTIONS", since = 5, steps = 4, below = { "auctions_top", "auctions_rows" } },
  } },
  { id = "GOLD", chapters = {
    { id = "ALERTS", since = 6, steps = 4, right = { "alerts_form" }, below = { "alerts_list" } },
    { id = "OPPS", since = 4, steps = 5, right = { "opps_route" }, below = { "opps_table" } },
  } },
  { id = "CRAFTING", chapters = {
    { id = "LEVEL", since = 5, steps = 4, below = { "prof_level" } },
    { id = "PROFIT", since = 5, steps = 4, below = { "prof_profit" } },
    { id = "COOLDOWNS", since = 7, steps = 3 },
    { id = "RECIPES", since = 11, steps = 4 },
    { id = "WORKSHOP", since = 9, steps = 4, right = { "workshop" } },
  } },
  { id = "ACCOUNT", chapters = {
    { id = "MAIL", since = 2, steps = 4, below = { "mail_letter", "inbox_bar" } },
    { id = "VAULT", since = 5, steps = 4, below = { "vault", "gossip" } },
    { id = "TOOLTIP", since = 5, steps = 4 },
  } },
  { id = "EXTRA", chapters = {
    { id = "COMPANION", since = 7, steps = 4 },
    { id = "COMMANDS", since = 7, steps = 7, plain = true },
    { id = "FEATURES", since = 8, steps = 3 },
  } },
}

-- Every chapter in reading order.
Manual.CHAPTERS = {}
for _, section in ipairs(Manual.SECTIONS) do
  for _, chapter in ipairs(section.chapters) do
    chapter.section = section.id
    Manual.CHAPTERS[#Manual.CHAPTERS + 1] = chapter
  end
end

-- The locale keys of a chapter (the tests walk them in the 8 files).
function Manual.StringKeys(chapter)
  local key = "MANUAL_" .. chapter.id
  local keys = { key .. "_TITLE", key .. "_WHAT" }
  for i = 1, chapter.steps or 0 do
    keys[#keys + 1] = key .. "_STEP" .. i
  end
  if not chapter.soon then
    keys[#keys + 1] = key .. "_TIP"
  end
  return keys
end

-- {KEY}: the text of that key in orange ("Auction Detonator - " of a window's title left out).
-- <text>: that text in orange.
function Manual.Markup(text)
  local hex = W.Hex(W.COLORS.accent)
  text = (text or ""):gsub("{([%w_]+)}", function(key)
    return hex .. (L[key]:gsub("^Auction Detonator %- ", "")) .. "|r"
  end)
  return (text:gsub("<(.-)>", function(inside)
    return hex .. inside .. "|r"
  end))
end

local WIDTH, HEIGHT = 920, 660
local TITLE, SIDE, PAGE, FOOT = 52, 206, 52, 46
local CONTENT_WIDTH = WIDTH - 1 - SIDE - 12 - 12 - 14 -- room for the scroll bar on the right
Manual.CONTENT_WIDTH = CONTENT_WIDTH
local GAP = 16
local BADGE = 20

local frame
local current = 1

---------------------------------------------------------------- the page

-- The page scrolls when it is longer than the window: the bar shows only then.
local function SetContentHeight(height, keepScroll)
  local area = frame.Scroll
  frame.Content:SetHeight(math.max(height, 1))
  local range = math.max(0, height - (tonumber(area:GetHeight()) or 0))
  frame.ScrollBar:SetMinMaxValues(0, range)
  frame.ScrollBar:SetShown(range > 1)
  if not keepScroll then
    frame.ScrollBar:SetValue(0)
    area:SetVerticalScroll(0)
  end
end

local function PictureAt(index)
  local pic = frame.Pictures[index]
  if not pic then
    local C = W.COLORS
    pic = CreateFrame("Frame", nil, frame.Content)
    W.Skin(pic, C.panel, C.border, false)
    pic.Texture = pic:CreateTexture(nil, "ARTWORK")
    pic.Texture:SetPoint("TOPLEFT", 1, -1)
    pic.Texture:SetPoint("BOTTOMRIGHT", -1, 1)
    frame.Pictures[index] = pic
  end
  return pic
end

-- Shows a picture at its size: only the crop of the file, its top left part.
local function PlacePicture(index, name, x, y)
  local info = Manual.PICTURES[name]
  local pic = PictureAt(index)
  pic:SetSize(info.dw + 2, info.dh + 2)
  pic:ClearAllPoints()
  pic:SetPoint("TOPLEFT", frame.Content, "TOPLEFT", x, -y)
  pic.Texture:SetTexture(Manual.PICTURE_PATH .. name)
  pic.Texture:SetTexCoord(0, info.w / info.tw, 0, info.h / info.th)
  pic:Show()
  pic.name = name
  return info.dw + 2, info.dh + 2
end

local function StepAt(index)
  local step = frame.Steps[index]
  if not step then
    local C = W.COLORS
    step = {}
    step.Badge = CreateFrame("Frame", nil, frame.Content)
    step.Badge:SetSize(BADGE, BADGE)
    local kind = W.CHIP_KINDS.accent
    W.Skin(step.Badge, kind[1], kind[2], true)
    step.Number = ns.Widgets.Readable(step.Badge:CreateFontString(nil, "OVERLAY", W.SizedFont("GameFontHighlightSmall", 11, true)))
    step.Number:SetPoint("CENTER")
    step.Number:SetTextColor(C.accent[1], C.accent[2], C.accent[3])
    step.Text = ns.Widgets.Readable(frame.Content:CreateFontString(nil, "OVERLAY", W.FontFor("GameFontHighlight")))
    step.Text:SetJustifyH("LEFT")
    step.Text:SetJustifyV("TOP")
    step.Text:SetWordWrap(true)
    step.Text:SetSpacing(2)
    step.Text:SetTextColor(C.text[1], C.text[2], C.text[3])
    frame.Steps[index] = step
  end
  return step
end

-- Lays the chapter out from the top: the steps, the pictures under them and the tip on the left (or
-- the whole width), the other pictures in a column on the right. Also runs on the next frame, when a
-- font that was still loading has its real size.
local function LayOut(keepScroll)
  local chapter = Manual.CHAPTERS[current]
  local key = "MANUAL_" .. chapter.id
  local columnRight = 0
  for _, name in ipairs(chapter.right or {}) do
    columnRight = math.max(columnRight, Manual.PICTURES[name].dw + 2)
  end
  local columnLeft = columnRight > 0 and (CONTENT_WIDTH - columnRight - GAP) or CONTENT_WIDTH

  -- Steps.
  local y = 2
  for i = 1, math.max(chapter.steps or 0, #frame.Steps) do
    local step = StepAt(i)
    local shown = i <= (chapter.steps or 0)
    step.Badge:SetShown(shown and not chapter.plain)
    step.Text:SetShown(shown)
    if shown then
      local indent = chapter.plain and 0 or (BADGE + 10)
      step.Number:SetText(tostring(i))
      step.Badge:ClearAllPoints()
      step.Badge:SetPoint("TOPLEFT", frame.Content, "TOPLEFT", 0, -y)
      step.Text:ClearAllPoints()
      step.Text:SetPoint("TOPLEFT", frame.Content, "TOPLEFT", indent, -(y + 3))
      step.Text:SetWidth(columnLeft - indent)
      step.Text:SetText(Manual.Markup(L[key .. "_STEP" .. i]))
      local height = tonumber(step.Text:GetStringHeight()) or 14
      y = y + math.max(height + 3, BADGE) + 10
    end
  end

  -- Coming soon: only a small note.
  frame.Soon:SetShown(chapter.soon == true)
  if chapter.soon then
    frame.Soon:ClearAllPoints()
    frame.Soon:SetPoint("TOPLEFT", frame.Content, "TOPLEFT", 0, -y)
    y = y + (tonumber(frame.Soon:GetHeight()) or 24) + 10
  end

  -- Pictures under the steps, side by side while they fit.
  local used = 0
  local below = chapter.below or {}
  if #below > 0 then
    y = y + 2
  end
  local x, rowHeight = 0, 0
  for _, name in ipairs(below) do
    local info = Manual.PICTURES[name]
    if x > 0 and x + info.dw + 2 > columnLeft then
      y = y + rowHeight + 10
      x, rowHeight = 0, 0
    end
    used = used + 1
    local width, height = PlacePicture(used, name, x, y)
    x = x + width + 10
    rowHeight = math.max(rowHeight, height)
  end
  if #below > 0 then
    y = y + rowHeight + 12
  end

  -- The tip.
  frame.Tip:SetShown(not chapter.soon)
  if not chapter.soon then
    frame.TipText:SetWidth(columnLeft - 28)
    frame.TipText:SetText(Manual.Markup(L[key .. "_TIP"]))
    local height = (tonumber(frame.TipText:GetStringHeight()) or 14) + 36
    frame.Tip:SetSize(columnLeft, height)
    frame.Tip:ClearAllPoints()
    frame.Tip:SetPoint("TOPLEFT", frame.Content, "TOPLEFT", 0, -(y + 2))
    y = y + height + 2
  end

  -- The column on the right.
  local yRight = 2
  for _, name in ipairs(chapter.right or {}) do
    used = used + 1
    local _, height = PlacePicture(used, name, columnLeft + GAP, yRight)
    yRight = yRight + height + 10
  end

  -- Pictures of the last chapter let their file go.
  for i = used + 1, #frame.Pictures do
    frame.Pictures[i].Texture:SetTexture(nil)
    frame.Pictures[i].name = nil
    frame.Pictures[i]:Hide()
  end
  SetContentHeight(math.max(y, yRight) + 4, keepScroll)
end

local function ShowChapter(index)
  current = math.max(1, math.min(index, #Manual.CHAPTERS))
  local key = "MANUAL_" .. Manual.CHAPTERS[current].id
  frame.Heading:SetText(L[key .. "_TITLE"])
  frame.What:SetText(Manual.Markup(L[key .. "_WHAT"]))
  frame.PageNumber:SetText(string.format("%d / %d", current, #Manual.CHAPTERS))
  frame.Prev:SetEnabled(current > 1)
  frame.Next:SetText(current < #Manual.CHAPTERS and L["MANUAL_NEXT"] or L["MANUAL_DONE"])
  for _, button in ipairs(frame.NavButtons) do
    button.selected = button.index == current
    button:Paint()
  end
  LayOut(false)
  if C_Timer and C_Timer.After then
    local shown = current
    C_Timer.After(0, function()
      if frame:IsShown() and current == shown then
        LayOut(true)
      end
    end)
  end
end

---------------------------------------------------------------- the window

-- One chapter in the menu, as a screen in the window's menu, smaller.
local function NavItem(parent, label, index)
  local C = W.COLORS
  local button = CreateFrame("Button", nil, parent)
  button:SetSize(SIDE - 16, 22)
  button.index = index
  button.Skin = W.Skin(button, C.sidebar, C.sidebar, true)
  for _, texture in ipairs(button.Skin.depth or {}) do
    texture:Hide() -- twenty raised buttons in a row would be too busy: flat, only the open one stands out
  end
  button.Label = ns.Widgets.Readable(button:CreateFontString(nil, "OVERLAY", W.FontFor("GameFontHighlightSmall")))
  button.Label:SetPoint("LEFT", 10, 0)
  button.Label:SetPoint("RIGHT", -6, 0)
  button.Label:SetJustifyH("LEFT")
  button.Label:SetWordWrap(false)
  button.Label:SetText(label)
  function button:Paint()
    local fill, edge, text
    if self.selected then
      fill, edge, text = C.accentSoft, C.accent, C.accent
    elseif self.over then
      fill, edge, text = C.raised, C.raised, C.text
    else
      fill, edge, text = C.sidebar, C.sidebar, C.text
    end
    self.Skin:SetColors(fill, edge)
    self.Label:SetTextColor(text[1], text[2], text[3])
  end
  button:SetScript("OnEnter", function(self)
    self.over = true
    self:Paint()
  end)
  button:SetScript("OnLeave", function(self)
    self.over = false
    self:Paint()
  end)
  button:SetScript("OnClick", function(self)
    ShowChapter(self.index)
  end)
  button:Paint()
  return button
end

local function BuildHeader()
  local C = W.COLORS
  local title = CreateFrame("Frame", nil, frame)
  title:SetPoint("TOPLEFT", 1, -1)
  title:SetPoint("TOPRIGHT", -1, -1)
  title:SetHeight(TITLE)
  W.Flat(title, C.bar, C.border)
  title:EnableMouse(true)
  title:RegisterForDrag("LeftButton")
  title:SetScript("OnDragStart", function()
    frame:StartMoving()
  end)
  title:SetScript("OnDragStop", function()
    frame:StopMovingOrSizing()
  end)
  W.Movable(frame, "AuctionDetonatorManual", title) -- and it opens where you left it
  frame.TitleBar = title
  local logo = title:CreateTexture(nil, "ARTWORK")
  logo:SetSize(30, 30)
  logo:SetPoint("LEFT", 14, 0)
  logo:SetTexture("Interface\\AddOns\\AuctionDetonator\\Media\\IconRound")
  frame.Title = ns.Widgets.Readable(title:CreateFontString(nil, "OVERLAY", W.SizedFont("GameFontHighlightLarge", 20, true)))
  frame.Title:SetPoint("TOPLEFT", logo, "TOPRIGHT", 10, 2)
  frame.Title:SetText(L["MANUAL_TITLE"])
  frame.Title:SetTextColor(C.text[1], C.text[2], C.text[3])
  local tagline = W.Caption(title, L["MANUAL_TAGLINE"])
  tagline:SetPoint("TOPLEFT", frame.Title, "BOTTOMLEFT", 1, -2)
  frame.Close = W.FlatButton(title, "x", 34, 30, function()
    frame:Hide()
  end)
  frame.Close:SetPoint("RIGHT", -12, 0)
  W.Tooltip(frame.Close, CLOSE or "Close")
end

local function BuildMenu()
  local C = W.COLORS
  local nav = CreateFrame("Frame", nil, frame)
  nav:SetPoint("TOPLEFT", frame.TitleBar, "BOTTOMLEFT", 0, 0)
  nav:SetPoint("BOTTOMLEFT", 1, 1)
  nav:SetWidth(SIDE)
  W.Flat(nav, C.sidebar, C.border)
  frame.NavBar = nav
  frame.NavButtons = {}
  local seen = ns.Config.Get("manualVersionSeen") or 0
  local y, index = -8, 0
  for _, section in ipairs(Manual.SECTIONS) do
    local caption = W.Caption(nav, L["MANUAL_SEC_" .. section.id])
    caption:SetPoint("TOPLEFT", 12, y - 4)
    caption:SetWidth(SIDE - 20)
    caption:SetJustifyH("LEFT")
    caption:SetWordWrap(false)
    y = y - 20
    for _, chapter in ipairs(section.chapters) do
      index = index + 1
      local new = seen > 0 and chapter.since > seen
      local label = L["MANUAL_" .. chapter.id .. "_TITLE"]
      if new then
        label = W.Hex(C.profit) .. L["MANUAL_NEW"] .. "|r  " .. label
      end
      local button = NavItem(nav, label, index)
      button:SetPoint("TOPLEFT", 8, y)
      frame.NavButtons[index] = button
      y = y - 22
    end
  end
end

local function BuildPage()
  local C = W.COLORS
  local page = CreateFrame("Frame", nil, frame)
  page:SetPoint("TOPLEFT", frame.NavBar, "TOPRIGHT", 12, 0)
  page:SetPoint("RIGHT", -12, 0)
  page:SetHeight(PAGE)
  frame.Heading = ns.Widgets.Readable(page:CreateFontString(nil, "OVERLAY", W.SizedFont("GameFontHighlightLarge", 22, true)))
  frame.Heading:SetPoint("TOPLEFT", 0, -9)
  frame.Heading:SetWidth(CONTENT_WIDTH + 14)
  frame.Heading:SetJustifyH("LEFT")
  frame.Heading:SetWordWrap(false)
  frame.What = ns.Widgets.Readable(page:CreateFontString(nil, "OVERLAY", W.FontFor("GameFontHighlightSmall")))
  frame.What:SetPoint("TOPLEFT", frame.Heading, "BOTTOMLEFT", 1, -4)
  frame.What:SetWidth(CONTENT_WIDTH + 14)
  frame.What:SetJustifyH("LEFT")
  frame.What:SetWordWrap(false)
  frame.What:SetTextColor(C.muted[1], C.muted[2], C.muted[3])

  -- The bottom: back, where you are, next.
  local foot = CreateFrame("Frame", nil, frame)
  foot:SetPoint("BOTTOMLEFT", frame.NavBar, "BOTTOMRIGHT", 12, 0)
  foot:SetPoint("BOTTOMRIGHT", -12, 0)
  foot:SetHeight(FOOT)
  frame.Prev = W.FlatButton(foot, L["MANUAL_PREV"], 110, 28, function()
    ShowChapter(current - 1)
  end)
  frame.Prev:SetPoint("LEFT", 0, 0)
  frame.PageNumber = ns.Widgets.Readable(foot:CreateFontString(nil, "OVERLAY", W.FontFor("GameFontHighlightSmall")))
  frame.PageNumber:SetPoint("CENTER")
  frame.PageNumber:SetTextColor(C.muted[1], C.muted[2], C.muted[3])
  frame.Next = W.FlatButton(foot, L["MANUAL_NEXT"], 150, 28, function()
    if current < #Manual.CHAPTERS then
      ShowChapter(current + 1)
    else
      frame:Hide()
    end
  end, "primary")
  frame.Next:SetPoint("RIGHT", 0, 0)

  -- The chapter (scrolls only when it is longer than the window).
  local scroll = CreateFrame("ScrollFrame", nil, frame)
  scroll:SetPoint("TOPLEFT", page, "BOTTOMLEFT", 0, -2)
  scroll:SetPoint("BOTTOMRIGHT", foot, "TOPRIGHT", -14, 2)
  frame.Scroll = scroll
  local content = CreateFrame("Frame", nil, scroll)
  content:SetSize(CONTENT_WIDTH, 1)
  scroll:SetScrollChild(content)
  frame.Content = content
  frame.ScrollBar = W.ScrollBar(frame)
  frame.ScrollBar:SetPoint("TOPLEFT", scroll, "TOPRIGHT", 6, 0)
  frame.ScrollBar:SetPoint("BOTTOMLEFT", scroll, "BOTTOMRIGHT", 6, 0)
  frame.ScrollBar:SetValueStep(1)
  frame.ScrollBar:SetMinMaxValues(0, 0)
  frame.ScrollBar:SetScript("OnValueChanged", function(_, value)
    scroll:SetVerticalScroll(value)
  end)
  scroll:EnableMouseWheel(true)
  scroll:SetScript("OnMouseWheel", function(_, delta)
    local low, high = frame.ScrollBar:GetMinMaxValues()
    local value = (frame.ScrollBar:GetValue() or 0) - delta * 40
    frame.ScrollBar:SetValue(math.max(low or 0, math.min(high or 0, value)))
  end)
  frame.Steps, frame.Pictures = {}, {}

  frame.Soon = W.Chip(content, L["MANUAL_SOON"], "accent", 24)

  -- The goblin tip: a soft orange card.
  local kind = W.CHIP_KINDS.accent
  frame.Tip = CreateFrame("Frame", nil, content)
  W.Skin(frame.Tip, kind[1], kind[2], true)
  local caption = W.Caption(frame.Tip, L["MANUAL_TIP_CAPTION"])
  caption:SetPoint("TOPLEFT", 14, -9)
  caption:SetTextColor(C.accent[1], C.accent[2], C.accent[3])
  frame.TipText = ns.Widgets.Readable(frame.Tip:CreateFontString(nil, "OVERLAY", W.FontFor("GameFontHighlight")))
  frame.TipText:SetPoint("TOPLEFT", caption, "BOTTOMLEFT", 0, -5)
  frame.TipText:SetJustifyH("LEFT")
  frame.TipText:SetJustifyV("TOP")
  frame.TipText:SetWordWrap(true)
  frame.TipText:SetSpacing(2)
  frame.TipText:SetTextColor(C.text[1], C.text[2], C.text[3])
end

local function Build()
  local C = W.COLORS
  frame = CreateFrame("Frame", "AuctionDetonatorManual", UIParent)
  frame:SetSize(WIDTH, HEIGHT)
  frame:SetPoint("CENTER")
  frame:SetFrameStrata("DIALOG")
  frame:SetToplevel(true)
  frame:EnableMouse(true)
  frame:SetMovable(true)
  frame:SetClampedToScreen(true)
  frame:Hide()
  W.CloseOnEscape("AuctionDetonatorManual")
  W.Flat(frame, C.ground, C.border)
  BuildHeader()
  BuildMenu()
  BuildPage()
  frame:SetScript("OnHide", function()
    ns.Config.Set("manualVersionSeen", Manual.VERSION)
    ns.Config.Set("firstRunDone", true)
  end)
end

function Manual.Show(chapterIndex)
  if not frame then
    Build()
  end
  frame:Show()
  ShowChapter(chapterIndex or current)
end

-- The chapter of each of our screens and pages: "How to use this screen" opens it there.
Manual.SCREEN_CHAPTERS = {
  sniper = "SNIPER", buy = "SNIPER", buy_offers = "SNIPER", buy_search = "SEARCH", buy_lists = "LISTS", buy_bids = "BIDS",
  sell = "SELL", sell_bags = "BAGS", sell_recycle = "AUCTIONS", auctions = "AUCTIONS",
  alerts = "ALERTS", opps = "OPPS",
  professions = "LEVEL", professions_level = "LEVEL", professions_profit = "PROFIT",
  professions_cooldowns = "COOLDOWNS", professions_recipes = "RECIPES",
}

-- The page open on a screen: "buy" -> "buy_lists".
local function PageOf(screenID)
  if screenID == "buy" and ns.BuyHub and ns.BuyHub.View then
    return "buy_" .. ns.BuyHub.View()
  elseif screenID == "sell" and ns.SellTab and ns.SellTab.frame then
    local sell = ns.SellTab.frame
    if sell.PostScan and sell.PostScan:IsShown() then
      return "sell_bags"
    elseif sell.Recycle and sell.Recycle:IsShown() then
      return "sell_recycle"
    end
  elseif screenID == "professions" and ns.ProfessionsTab and ns.ProfessionsTab.GetMode then
    return "professions_" .. ns.ProfessionsTab.GetMode()
  end
  return screenID
end

function Manual.ShowFor(screenID)
  local wanted = screenID and (Manual.SCREEN_CHAPTERS[PageOf(screenID)] or Manual.SCREEN_CHAPTERS[screenID])
  for index, chapter in ipairs(Manual.CHAPTERS) do
    if chapter.id == wanted then
      Manual.Show(index)
      return
    end
  end
  Manual.Show()
end

function Manual.GetFrame()
  return frame
end

function Manual.FirstNewChapter()
  local seen = ns.Config.Get("manualVersionSeen") or 0
  for index, chapter in ipairs(Manual.CHAPTERS) do
    if chapter.since > seen then
      return index
    end
  end
  return nil
end

-- First time (or new chapters): open the manual a few seconds after login.
ns.Events.On("Enabled", function()
  local first = Manual.FirstNewChapter()
  if not first then
    return
  end
  if C_Timer and C_Timer.After then
    C_Timer.After(4, function()
      Manual.Show(first)
    end)
  end
end)
