-- AuctionDetonator: the Auction Detonator window. Our own clean window for the auction house, which you can
-- drag anywhere (the place is kept). The 31/10/2026 design: a header with our torpedo, the name,
-- your gold, "Theme", "Blizzard AH" and close; the screens in a menu on the left (with the market's
-- health, help and settings under it); on the right the open page's title, and the page.
-- Theme (13/11/2026): the look of our windows (UI/Theme.lua: Classic, WoW UI, Dark, Light). Blizzard
-- AH: the game's own auction house window, as the game made it (it was "WoW UI" before the themes).
-- The Blizzard window stays open (closing it would close the auction house) but has no size and no
-- clicks while ours shows; UI/Tabs.lua moves our screens in and out (Tabs.UseOurUI).
local _, ns = ...

local Shell = {}
ns.Shell = Shell

local L = ns.L
local W = ns.Widgets

local TITLE, SIDE, PAGE = 52, 172, 52
local BAG_ICON = "Interface\\Icons\\INV_Misc_Bag_08" -- the game's bag icon (every client has it)
-- The room our screens were made for (the inside of the Blizzard window: 808 x 548), plus the
-- header, the menu and the page title around it.
Shell.WIDTH, Shell.HEIGHT = 1 + SIDE + 12 + 808 + 12, 1 + TITLE + PAGE + 548 + 12
Shell.SIDE = SIDE

local frame
local pageOf = {} -- screen id -> its open page ("buy_offers"): the title shows it

local function UpdateMoney()
  if frame and frame:IsShown() and GetMoney then
    frame.Money:SetText(ns.Util.FormatMoney(GetMoney()))
    frame.MoneyBox:SetWidth(math.ceil(frame.Money:GetStringWidth() or 60) + 28)
  end
end

-- The market's health, under the menu: is the auction house open, and how old is the last full read
-- (TBC and Classic Era: the market of now; else the last full scan). Old data says so.
local function UpdateHealth()
  if not (frame and frame:IsShown()) then
    return
  end
  local h = frame.Health
  if ns.ahOpen then
    h.AH:Set(L["SHELL_AH_OPEN"], "ok")
  else
    h.AH:Set(L["SHELL_AH_CLOSED"], "neutral")
  end
  local at
  local info = ns.AH and ns.AH.MarketNowInfo and ns.AH.MarketNowInfo()
  if info and info.at then
    at = info.at
  elseif ns.GetMarketDB and AUCTIONDETONATOR_DB then
    at = ns.GetMarketDB().lastScan
  end
  local C = W.COLORS
  if not at then
    h.Scan:SetText(L["AGE_UNKNOWN"])
    h.Scan:SetTextColor(C.muted[1], C.muted[2], C.muted[3])
    return
  end
  local age = time() - at
  local stale = age > 3600
  h.Scan:SetText(ns.Util.FormatAge(age) .. (stale and ("  " .. L["SHELL_STALE"]) or ""))
  local color = stale and C.warning or C.text
  h.Scan:SetTextColor(color[1], color[2], color[3])
end
Shell.UpdateHealth = UpdateHealth

local function SavePosition()
  local point, _, relativePoint, x, y = frame:GetPoint(1)
  if point then
    ns.Config.Set("shellPos", { point = point, relativePoint = relativePoint, x = x, y = y })
  end
end

-- Where the window goes: where you left it, else where the Blizzard window is.
function Shell.Place(host)
  if not frame then
    return
  end
  frame:ClearAllPoints()
  local pos = ns.Config.Get("shellPos")
  if type(pos) == "table" and pos.point then
    frame:SetPoint(pos.point, UIParent, pos.relativePoint or pos.point, pos.x or 0, pos.y or 0)
  elseif host and host.GetLeft and host:GetLeft() and host:GetTop() then
    frame:SetPoint("TOPLEFT", UIParent, "BOTTOMLEFT", host:GetLeft(), host:GetTop())
  else
    frame:SetPoint("CENTER")
  end
end

-- One screen in the menu: a dot and its name; the open one is orange with an orange outline.
local function NavItem(parent, label, onClick)
  local C = W.COLORS
  local button = CreateFrame("Button", nil, parent)
  button:SetSize(SIDE - 20, 36)
  button.Skin = W.Skin(button, C.sidebar, C.sidebar, true)
  button.Dot = button:CreateTexture(nil, "ARTWORK")
  button.Dot:SetSize(8, 8)
  button.Dot:SetPoint("LEFT", 12, 0)
  W.RoundTexture(button.Dot)
  button.Label = ns.Widgets.Readable(button:CreateFontString(nil, "OVERLAY", W.FontFor("GameFontHighlight")))
  button.Label:SetPoint("LEFT", button.Dot, "RIGHT", 10, 0)
  button.Label:SetPoint("RIGHT", -8, 0)
  button.Label:SetJustifyH("LEFT")
  button.Label:SetWordWrap(false)
  button.Label:SetText(label)
  function button:Paint()
    local fill, edge, text, dot
    if self.selected then
      fill, edge, text, dot = C.accentSoft, C.accent, C.accent, C.accent
    elseif self.over then
      fill, edge, text, dot = C.raised, C.raised, C.text, C.muted
    else
      fill, edge, text, dot = C.sidebar, C.sidebar, C.muted, C.buttonBorderHover
    end
    self.Skin:SetColors(fill, edge)
    self.Label:SetTextColor(text[1], text[2], text[3])
    self.Dot:SetVertexColor(dot[1], dot[2], dot[3])
  end
  button:SetScript("OnEnter", function(self)
    self.over = true
    self:Paint()
  end)
  button:SetScript("OnLeave", function(self)
    self.over = false
    self:Paint()
  end)
  button:SetScript("OnClick", onClick)
  button:Paint()
  return button
end

-- A quiet line in the help box under the menu: an icon or a sign, and a text.
local function HelpLine(parent, sign, text, onClick)
  local C = W.COLORS
  local button = CreateFrame("Button", nil, parent)
  button:SetSize(SIDE - 44, 18)
  button.Sign = ns.Widgets.Readable(button:CreateFontString(nil, "OVERLAY", W.FontFor("GameFontHighlightSmall")))
  button.Sign:SetPoint("LEFT", 0, 0)
  button.Sign:SetWidth(14)
  button.Sign:SetText(sign or "")
  button.Label = ns.Widgets.Readable(button:CreateFontString(nil, "OVERLAY", W.FontFor("GameFontHighlightSmall")))
  button.Label:SetPoint("LEFT", 16, 0)
  button.Label:SetPoint("RIGHT")
  button.Label:SetJustifyH("LEFT")
  button.Label:SetWordWrap(false)
  button.Label:SetText(text)
  button.Label:SetTextColor(C.text[1], C.text[2], C.text[3])
  button:SetScript("OnEnter", function(self)
    self.Label:SetTextColor(C.accent[1], C.accent[2], C.accent[3])
  end)
  button:SetScript("OnLeave", function(self)
    self.Label:SetTextColor(C.text[1], C.text[2], C.text[3])
  end)
  button:SetScript("OnClick", onClick)
  return button
end

-- screens = { {id=, label=} } in order; onPick(id) shows a screen; onWowUI() goes back to the
-- Blizzard window; onClose() closes the auction house.
function Shell.Build(screens, onPick, onWowUI, onClose)
  if frame then
    return frame
  end
  local C = W.COLORS
  frame = CreateFrame("Frame", "AuctionDetonatorShell", UIParent)
  Shell.frame = frame
  frame:SetSize(Shell.WIDTH, Shell.HEIGHT)
  frame:SetFrameStrata("HIGH")
  frame:SetToplevel(true)
  frame:EnableMouse(true)
  frame:SetMovable(true)
  frame:SetClampedToScreen(true)
  frame:Hide()
  W.Flat(frame, C.ground, C.border)
  ns.Theme.GameArt(frame) -- the WoW UI theme: the game's dialog frame around the window

  -- Header: drag it to move the window.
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
    SavePosition()
  end)
  frame.Title = title

  -- Our torpedo, the original art (Media/IconRound.tga, the same as the minimap button): never
  -- another picture.
  local logo = title:CreateTexture(nil, "ARTWORK")
  logo:SetSize(30, 30)
  logo:SetPoint("LEFT", 14, 0)
  logo:SetTexture("Interface\\AddOns\\AuctionDetonator\\Media\\IconRound")
  frame.Logo = logo
  local name = ns.Widgets.Readable(title:CreateFontString(nil, "OVERLAY", W.SizedFont("GameFontHighlightLarge", 20, true)))
  name:SetPoint("TOPLEFT", logo, "TOPRIGHT", 10, 2)
  name:SetText("Auction " .. W.Hex(C.accent) .. "Detonator|r")
  local tagline = W.Caption(title, L["SHELL_TAGLINE"])
  tagline:SetPoint("TOPLEFT", name, "BOTTOMLEFT", 1, -2)

  frame.Close = W.FlatButton(title, "x", 34, 30, onClose)
  frame.Close:SetPoint("RIGHT", -12, 0)
  W.Tooltip(frame.Close, CLOSE or "Close")
  -- The game's own auction house window (our window comes back with its button).
  frame.WowUI = W.FlatButton(title, L["UI_BLIZZ_AH"], 90, 30, onWowUI)
  frame.WowUI:SetWidth(math.max(90, math.ceil(frame.WowUI.Label:GetStringWidth() or 0) + 28))
  frame.WowUI:SetPoint("RIGHT", frame.Close, "LEFT", -10, 0)
  W.Tooltip(frame.WowUI, L["UI_BLIZZ_AH"], L["UI_BLIZZ_AH_TIP"])
  -- The theme of our windows: a menu with the four, the one in use marked.
  frame.Theme = W.FlatButton(title, L["THEME_BUTTON"], 90, 30, nil)
  frame.Theme:SetScript("OnClick", function(self)
    W.PopupMenu(self, ns.Theme.MenuItems())
  end)
  W.DropdownArrow(frame.Theme)
  frame.Theme:SetWidth(math.max(90, math.ceil(frame.Theme.Label:GetStringWidth() or 0) + 40))
  frame.Theme:SetPoint("RIGHT", frame.WowUI, "LEFT", -10, 0)
  W.Tooltip(frame.Theme, L["THEME_BUTTON"], function()
    return string.format(L["THEME_BUTTON_TIP"], L[ns.Theme.LABEL[ns.Theme.Saved()]])
  end)
  -- Your gold, in a box of its own.
  local moneyBox = CreateFrame("Frame", nil, title)
  moneyBox:SetHeight(30)
  moneyBox:SetPoint("RIGHT", frame.Theme, "LEFT", -10, 0)
  W.Skin(moneyBox, C.raised, C.border, true)
  frame.MoneyBox = moneyBox
  frame.Money = ns.Widgets.Readable(moneyBox:CreateFontString(nil, "OVERLAY", W.FontFor("GameFontHighlight")))
  frame.Money:SetPoint("CENTER")
  -- The account's inventory (UI/InventoryWindow.lua): a bag left of your gold, so it is seen. Hidden
  -- when the Feature Toggle turns the inventory off.
  frame.Bag = W.FlatButton(title, "", 34, 30, function()
    ns.InventoryWindow.Toggle()
  end)
  frame.Bag.Icon = frame.Bag:CreateTexture(nil, "ARTWORK")
  frame.Bag.Icon:SetSize(20, 20)
  frame.Bag.Icon:SetPoint("CENTER")
  frame.Bag.Icon:SetTexture(BAG_ICON)
  frame.Bag.Icon:SetTexCoord(0.08, 0.92, 0.08, 0.92)
  frame.Bag:SetPoint("RIGHT", moneyBox, "LEFT", -10, 0)
  W.Tooltip(frame.Bag, L["INVWIN_TITLE"], L["INVWIN_BUTTON_TIP"])
  frame.Bag:SetShown(ns.Features.IsOn("inventory"))

  -- The screens menu, on the left.
  local nav = CreateFrame("Frame", nil, frame)
  nav:SetPoint("TOPLEFT", title, "BOTTOMLEFT", 0, 0)
  nav:SetPoint("BOTTOMLEFT", 1, 1)
  nav:SetWidth(SIDE)
  W.Flat(nav, C.sidebar, C.border)
  frame.NavBar = nav
  frame.Nav = {}
  local previous
  for _, screen in ipairs(screens) do
    local button = NavItem(nav, screen.label, function()
      onPick(screen.id)
    end)
    if previous then
      button:SetPoint("TOP", previous, "BOTTOM", 0, -6)
    else
      button:SetPoint("TOP", 0, -16)
    end
    button.screenID = screen.id
    frame.Nav[screen.id] = button
    previous = button
  end

  -- Help and settings, at the bottom of the menu.
  local help = CreateFrame("Frame", nil, nav)
  help:SetPoint("BOTTOMLEFT", 10, 10)
  help:SetPoint("BOTTOMRIGHT", -10, 10)
  help:SetHeight(66)
  W.Skin(help, C.panel, C.border, true)
  local helpCaption = W.Caption(help, L["SHELL_QUICK_HELP"])
  helpCaption:SetPoint("TOPLEFT", 12, -9)
  frame.Help = HelpLine(help, "?", L["HELP_SCREEN"], function()
    ns.Manual.ShowFor(Shell.selected)
  end)
  frame.Help:SetPoint("TOPLEFT", helpCaption, "BOTTOMLEFT", 0, -5)
  W.Tooltip(frame.Help, L["HELP_SCREEN"], L["HELP_SCREEN_TIP"])
  frame.Gear = HelpLine(help, "", L["SETTINGS"], function()
    ns.Options.Open()
  end)
  frame.Gear:SetPoint("TOPLEFT", frame.Help, "BOTTOMLEFT", 0, -2)
  local gearIcon = frame.Gear:CreateTexture(nil, "ARTWORK")
  gearIcon:SetSize(12, 12)
  gearIcon:SetPoint("CENTER", frame.Gear.Sign, "CENTER", -2, 0)
  gearIcon:SetTexture("Interface\\Buttons\\UI-OptionsButton")
  W.Tooltip(frame.Gear, L["SETTINGS"])

  -- The market's health, over the help box.
  local health = CreateFrame("Frame", nil, nav)
  health:SetPoint("BOTTOMLEFT", help, "TOPLEFT", 0, 14)
  health:SetPoint("BOTTOMRIGHT", help, "TOPRIGHT", 0, 14)
  health:SetHeight(96)
  local healthLine = W.Divider(health)
  healthLine:SetPoint("TOPLEFT", 0, 0)
  healthLine:SetPoint("TOPRIGHT", 0, 0)
  local marketCaption = W.Caption(health, L["SHELL_MARKET"])
  marketCaption:SetPoint("TOPLEFT", 2, -12)
  health.AH = W.Chip(health, "", "neutral", 22)
  health.AH:SetPoint("TOPLEFT", marketCaption, "BOTTOMLEFT", 0, -6)
  W.Tooltip(health.AH, L["SHELL_MARKET"], L["SHELL_AH_TIP"])
  local scanCaption = W.Caption(health, L["SHELL_LAST_SCAN"])
  scanCaption:SetPoint("TOPLEFT", health.AH, "BOTTOMLEFT", 0, -10)
  health.Scan = ns.Widgets.Readable(health:CreateFontString(nil, "OVERLAY", W.FontFor("GameFontHighlight")))
  health.Scan:SetPoint("TOPLEFT", scanCaption, "BOTTOMLEFT", 0, -4)
  health.Scan:SetPoint("RIGHT", 0, 0)
  health.Scan:SetJustifyH("LEFT")
  health.Scan:SetWordWrap(false)
  local scanHover = CreateFrame("Frame", nil, health)
  scanHover:SetAllPoints(health.Scan)
  scanHover:EnableMouse(true)
  W.Tooltip(scanHover, L["SHELL_LAST_SCAN"], L["SHELL_LAST_SCAN_TIP"])
  frame.Health = health

  -- The open page's title and what it is for.
  local page = CreateFrame("Frame", nil, frame)
  page:SetPoint("TOPLEFT", nav, "TOPRIGHT", 12, 0)
  page:SetPoint("RIGHT", -12, 0)
  page:SetHeight(PAGE)
  frame.PageTitle = ns.Widgets.Readable(page:CreateFontString(nil, "OVERLAY", W.SizedFont("GameFontHighlightLarge", 22, true)))
  frame.PageTitle:SetPoint("TOPLEFT", 0, -9)
  frame.PageSub = ns.Widgets.Readable(page:CreateFontString(nil, "OVERLAY", W.FontFor("GameFontHighlightSmall")))
  frame.PageSub:SetPoint("TOPLEFT", frame.PageTitle, "BOTTOMLEFT", 1, -4)
  frame.PageSub:SetPoint("RIGHT", 0, 0)
  frame.PageSub:SetJustifyH("LEFT")
  frame.PageSub:SetWordWrap(false)
  frame.PageSub:SetTextColor(C.muted[1], C.muted[2], C.muted[3])
  frame.Page = page

  -- Where the screens go: 808 x 548, as in the Blizzard window.
  frame.Content = CreateFrame("Frame", nil, frame)
  frame.Content:SetPoint("TOPLEFT", page, "BOTTOMLEFT", 0, 0)
  frame.Content:SetPoint("BOTTOMRIGHT", -12, 12)

  -- The addon's version, small, in the bottom margin (13/11/2026, Furi3nt): from the TOC.
  frame.Version = ns.Widgets.Readable(frame:CreateFontString(nil, "OVERLAY", W.SizedFont("GameFontHighlightSmall", 9, false)))
  frame.Version:SetPoint("BOTTOMRIGHT", frame, "BOTTOMRIGHT", -15, 2)
  frame.Version:SetJustifyH("RIGHT")
  frame.Version:SetWordWrap(false)
  frame.Version:SetText(ns.Compat.GetVersion())
  frame.Version:SetTextColor(C.muted[1], C.muted[2], C.muted[3])

  frame:SetScript("OnShow", function()
    UpdateMoney()
    UpdateHealth()
  end)
  -- The age of the last read grows while the window is open.
  local elapsed = 0
  frame:SetScript("OnUpdate", function(_, delta)
    elapsed = elapsed + (delta or 0)
    if elapsed >= 15 then
      elapsed = 0
      UpdateHealth()
    end
  end)
  -- The theme's look on the header, the menu and the page title (the WoW UI theme: the game's).
  W.ApplyFlatTheme(frame, W.FlatLook())
  return frame
end

function Shell.GetFrame()
  return frame
end

-- The title of a page: "buy_offers" -> L["PAGE_BUY_OFFERS"] and its line under it.
local function ShowPage(key)
  if not (frame and key) then
    return
  end
  local upper = "PAGE_" .. string.upper(key)
  frame.PageTitle:SetText(rawget(L, upper) and L[upper] or "")
  frame.PageSub:SetText(rawget(L, upper .. "_SUB") and L[upper .. "_SUB"] or "")
end

-- A screen tells which of its pages is open (Buy: Search, Sniper, Lists, Ending bids...). key starts
-- with the screen's id ("buy_offers"); the title changes when that screen is the open one.
function Shell.SetPage(key)
  local screenID = key and key:match("^([^_]+)")
  if not screenID then
    return
  end
  pageOf[screenID] = key
  if Shell.selected == screenID then
    ShowPage(key)
  end
end

-- Marks the open screen in the menu, and shows its page's title.
function Shell.SetSelected(id)
  Shell.selected = id
  if not frame then
    return
  end
  for screenID, button in pairs(frame.Nav) do
    button.selected = screenID == id
    button:Paint()
  end
  ShowPage(pageOf[id] or id)
  UpdateHealth()
end

ns.Events.OnGame("PLAYER_MONEY", UpdateMoney)
ns.Events.On("FeatureChanged", function(id, on)
  if id == "inventory" and frame and frame.Bag then
    frame.Bag:SetShown(on == true)
  end
end)
ns.Events.On("WholeReadDone", UpdateHealth)
ns.Events.On("ScanFinished", UpdateHealth)
ns.Events.OnGame("AUCTION_HOUSE_SHOW", UpdateHealth)
ns.Events.OnGame("AUCTION_HOUSE_CLOSED", UpdateHealth)
