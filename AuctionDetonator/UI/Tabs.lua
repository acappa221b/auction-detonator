-- AuctionDetonator: where our auction house screens live.
--
-- Our own window ("shell"), in every game: the Auction Detonator window (UI/Shell.lua) takes the
--   place of the game's auction house window, which stays open with no look and no clicks, off the
--   screen (closing it would close the auction house; UI/GameWindow.lua). "WoW UI" shows the game's window as the game made
--   it, with one button of ours next to it (a frame of its own) to come back.
--
--   Nothing of ours ever lives inside the game's window, and nothing is written into its tables
--   (11/11/2026). Until then WoW: Forever had our tabs inside it: two display modes of ours in the
--   game's table, our tabs in its tab row. The game reads those when the auction house opens and
--   then opens the bags, all of it marked as ours: the next item used from the bags was blocked
--   ("AuctionDetonator has been blocked from an action only available to the Blizzard UI") until
--   a /reload, and the Gamepad UI blocked its own calls on every button of ours in there.
--   The rules are in docs/WOW-FOREVER-API.md (Taint), and tools/fake-client.lua keeps them.
--
-- Plan B ("window"): our own window, docked to the right of the auction house window, for a game
--   whose auction house window we cannot find. /adeto window switches by hand.
local _, ns = ...

local Tabs = {}
ns.Tabs = Tabs

local L = ns.L
local W = ns.Widgets

-- Our screens, in tab order: Buy/Invest, Sell, Auctions, Alerts, Professions, NPC To AH, Opportunities.
-- shellOnly: only in our own windows; in the Blizzard window its own tab does the job (Auctions).
local SCREENS = {
  -- Buy: one screen with Offers (the Sniper), Search and Lists (UI/BuyHub.lua).
  { id = "buy", key = "AuctionDetonatorBuyFrame", mode = "AuctionDetonatorBuy", tab = "TAB_BUY", title = "TITLE_BUY" },
  { id = "sell", key = "AuctionDetonatorSellFrame", mode = "AuctionDetonatorSell", tab = "TAB_SELL", title = "TITLE_SELL" },
  { id = "auctions", key = "AuctionDetonatorAuctionsFrame", tab = "TAB_AUCTIONS", title = "TITLE_AUCTIONS",
    shellOnly = true },
  { id = "alerts", key = "AuctionDetonatorAlertsFrame", mode = "AuctionDetonatorAlerts", tab = "TAB_ALERTS",
    title = "TITLE_ALERTS" },
  { id = "professions", key = "AuctionDetonatorProfessionsFrame", mode = "AuctionDetonatorProfessions",
    tab = "TAB_PROFESSIONS", title = "TITLE_PROFESSIONS" },
  { id = "opps", key = "AuctionDetonatorOpportunitiesFrame", mode = "AuctionDetonatorOpportunities",
    tab = "TAB_OPPS", title = "TITLE_OPPS" },
  -- Opportunities (02/12/2026): buy at one hour of the day, sell at another (UI/HourFlipTab.lua).
  { id = "hourflip", key = "AuctionDetonatorHourFlipFrame", mode = "AuctionDetonatorHourFlip",
    tab = "TAB_HOURFLIP", title = "TITLE_HOURFLIP" },
}

-- TBC and Classic Era have the Professions screen too (29/10/2026): the old profession window answers
-- through Crafting/TradeSkillLegacy.lua, and the recipes are the game's own (Data/SkillRangesEra.lua,
-- Data/SkillRangesTBC.lua).

local MODULES = { sell = "SellTab", auctions = "AuctionsTab", buy = "BuyHub", alerts = "AlertsTab",
  professions = "ProfessionsTab", opps = "OpportunitiesTab", hourflip = "HourFlipTab" }


local function ScreenByID(id)
  for _, screen in ipairs(SCREENS) do
    if screen.id == id then
      return screen
    end
  end
  return {}
end

local function Module(id)
  return ns[MODULES[id]]
end

local built = false
local mode = nil -- "shell" | "window" | "none" (fixed for the session, changes need a /reload)
local window
local inShell = false   -- our Auction Detonator window is over the auction house now
local shellSelected     -- the screen open in it

-- The game's auction house window: the new one (WoW: Forever), or the old one (TBC, Classic Era).
local function Host()
  return AuctionHouseFrame or AuctionFrame
end
local ReanchorTopLeft   -- below, with Tabs.AnchorTopLeft

-- Screens that failed to build, with the error. /adeto errors shows them.
-- Runs one step of the build. An error is shown in the chat (and kept for /adeto errors),
-- and the other screens are still built.
local function SafeBuild(screen, build)
  local ok, err = xpcall(build, ns.Trace)
  if not ok then
    ns.ReportError(string.format(L["SCREEN_FAILED"], L[screen.tab] or screen.id), err)
  end
  return ok
end

-- Builds the screen of one tab. When it fails half way, the part that was built still
-- gets its tab: most of the screen works, and the chat says what is missing.
local function CreateScreen(screen, parent)
  local module = Module(screen.id)
  if module and module.frame then
    return module.frame -- built before, while the player did nothing (Prebuild)
  end
  SafeBuild(screen, function()
    module.Create(parent)
  end)
  screen.failed = not (module and module.frame)
  return module and module.frame
end

-- The frame of a screen that was built, or nil.
local function ScreenFrame(screen)
  if screen.failed then
    return nil
  end
  local module = Module(screen.id)
  return module and module.frame
end

local function AnchorContent(frame, host, top, bottomAnchor)
  frame:ClearAllPoints()
  frame:SetPoint("LEFT", host, "LEFT", 5, 0)
  frame:SetPoint("RIGHT", host, "RIGHT", -4, 0)
  frame:SetPoint("TOP", host, "TOP", 0, top)
  if bottomAnchor then
    frame:SetPoint("BOTTOM", bottomAnchor, "TOP", 0, 2)
  else
    frame:SetPoint("BOTTOM", host, "BOTTOM", 0, 32)
  end
end




---------------------------------------------------------------- our screens, without the game's switch
-- WoW UI mode (our tabs in the game's window). The game's own switch, ah:SetDisplayMode, is NEVER
-- called by us and never gets one of our modes. The game keeps what it shows in ah.displayMode, and
-- a value an addon writes there "taints" every game code that reads it. With the auction house
-- open, a right-click on a bag item reads it (IsListingAuctions), and using an item that cannot be
-- auctioned (the Hearthstone, a soulbound item) was then blocked: "AuctionDetonator has been blocked
-- from an action only available to the Blizzard UI" (10/11/2026).
-- So we show our screens ourselves: the game's screens of the moment are hidden, ours shows on top,
-- and the game's own mode stays exactly as the game left it. Our modes stay listed in
-- AuctionHouseFrameDisplayMode only so that the game hides our screens when it switches.







---------------------------------------------------------------- our own window
-- The Auction Detonator window covers the Blizzard window, which stays open but invisible (closing it
-- would close the auction house). Our screens move into it, and back on "WoW UI": no /reload.

local function ShowInShell(which)
  if not ScreenByID(which).id then
    which = SCREENS[1].id -- a screen turned off in Feature Toggle: the first one
  end
  shellSelected = which
  for _, screen in ipairs(SCREENS) do
    local frame = ScreenFrame(screen)
    if frame then
      frame:SetShown(screen.id == which)
      if screen.id == which then
        W.ApplyFlatTheme(frame, W.FlatLook()) -- parts built since (menus, panels) get the look too
      end
    end
  end
  ns.Shell.SetSelected(which)
end

-- Our close button. Never by hiding the game's window from our code: its OnHide closes every bag
-- inside our click, the bags are then marked as ours, and the game blocks the next item used from
-- them ("AuctionDetonator has been blocked from an action only available to the Blizzard UI":
-- the Hearthstone, a fishing book, 10/11/2026) until a /reload. We tell the game the auction house
-- is over; it hides its own window in its own event, clean.
local function CloseAuctionHouse()
  if ns.AH and ns.AH.CloseAuctionHouse then
    ns.AH.CloseAuctionHouse()
  elseif type(rawget(_G, "CloseAuctionHouse")) == "function" then
    _G.CloseAuctionHouse() -- TBC, Classic Era
  end
end

local LeaveShell

local function EnterShellNow(which)
  local ah = Host()
  if not (ah and ah:IsShown()) then
    return
  end
  local list = {}
  for _, screen in ipairs(SCREENS) do
    if ScreenFrame(screen) then
      list[#list + 1] = { id = screen.id, label = L[screen.tab] }
    end
  end
  local shell = ns.Shell.Build(list, ShowInShell, function()
    Tabs.UseOurUI(false)
  end, CloseAuctionHouse)
  shell:SetScale(ns.Config.Get("ahScale") or 1)
  -- The Gamepad UI: the controller drives our window. B ends the visit (as the game's B does);
  -- LB and RB go to the screen before and after.
  ns.Gamepad.Register(shell, {
    back = CloseAuctionHouse,
    tabs = function(step)
      local ids = {}
      for _, screen in ipairs(SCREENS) do
        if ScreenFrame(screen) then
          ids[#ids + 1] = screen.id
        end
      end
      for i, id in ipairs(ids) do
        if id == shellSelected then
          ShowInShell(ids[(i - 1 + step) % #ids + 1])
          return
        end
      end
    end,
  })
  if not inShell then
    ns.Shell.Place(ah)
  end
  for _, screen in ipairs(SCREENS) do
    local frame = ScreenFrame(screen)
    if frame then
      frame:SetParent(shell.Content)
      frame:ClearAllPoints()
      frame:SetAllPoints(shell.Content)
      W.ApplyFlatTheme(frame, W.FlatLook()) -- the theme's look (UI/Theme.lua)
      if not frame.adetoOneScreen then
        -- One screen at a time: a screen that shows while another one is picked hides again (the
        -- Buy screen once showed over Alerts in Classic).
        frame.adetoOneScreen = true
        frame:HookScript("OnShow", function(self)
          if inShell and shellSelected and shellSelected ~= screen.id and self:GetParent() == shell.Content then
            self:Hide()
          end
        end)
      end
    end
  end
  inShell = true
  ReanchorTopLeft()
  W.SetFlatFonts(W.FlatLook(), "ah") -- the WoW UI theme keeps the game's fonts
  shell:Show()
  ShowInShell(which or shellSelected or SCREENS[1].id)
  -- Last: the Blizzard window stays open (closing it closes the auction house) with no look and
  -- no clicks, off the screen: only our window shows, and it moves freely. Its scale is never
  -- changed (UI/GameWindow.lua says why).
  ns.GameWindow.Hide(ah)
  if Tabs.UpdateOurButton then
    Tabs.UpdateOurButton() -- our window is the one in sight: no "come back" button
  end
end

-- Our window, or (on any error) the game's window back with our tabs: the AH always works.
local function EnterShell(which)
  local ok, err = pcall(EnterShellNow, which)
  if ok then
    return
  end
  if ns.ReportError then
    ns.ReportError("Auction Detonator window", err)
  end
  pcall(LeaveShell)
  ns.Print(L["UI_OURS_FAILED"])
  if mode ~= "shell" then
    ns.Config.Set("ourUI", false)
  end
  -- TBC, Classic Era: only our window, never the docked one (the owner, 30/10/2026). The game's
  -- window works for now, and the next auction house tries ours again.
end

-- Gives the Blizzard window back its look and its place; our screens wait in our window.
local function RestoreBlizzardWindow()
  local ah = Host()
  inShell = false
  ReanchorTopLeft()
  W.SetFlatFonts(false, "ah") -- the game's window: the game's own fonts
  local shell = ns.Shell.GetFrame()
  if shell then
    shell:Hide()
  end
  if not ah then
    return nil
  end
  ns.GameWindow.Show(ah)
  if Tabs.UpdateOurButton then
    Tabs.UpdateOurButton()
  end
  return ah
end

function LeaveShell()
  local ah = RestoreBlizzardWindow()
  if not ah then
    return
  end
  if ns.AH and ns.AH.RestoreGameSort then
    ns.AH.RestoreGameSort() -- our reads left the list unsorted (TBC, Classic Era)
  end
  -- The game's window has none of our screens: they wait, hidden, in our window.
end

-- Switches between our Auction Detonator window and the Blizzard window (with our tabs), right away.
-- The choice is kept for the next time the auction house opens.
function Tabs.UseOurUI(on)
  ns.Config.Set("ourUI", on == true)
  if not built or mode ~= "shell" then
    return
  end
  if on then
    EnterShell(Tabs.CurrentScreen() or shellSelected or "sell") -- the first time: Sell (or the first screen)
  elseif inShell then
    LeaveShell()
  end
  if Tabs.UpdateOurButton then
    Tabs.UpdateOurButton()
  end
end

function Tabs.IsOurUI()
  return inShell
end

---------------------------------------------------------------- TBC, Classic Era: our window only

-- With the game's window in sight ("WoW UI"): the way back to ours. A frame of its own (never a
-- child of the game's window: nothing of ours lives in there), placed over the window's top right
-- corner, and shown only while the game's window is the one in sight.
local function AddOurButton()
  local host = Host()
  if not host then
    return -- the old window is made when the auction house first opens: the button waits for it
  end
  local ours = Tabs.OurUIButton
  if not ours then
    ours = W.FlatButton(UIParent, L["UI_OURS_BUTTON"], 164, 22, function()
      Tabs.UseOurUI(true)
    end, "primary")
    ours:SetFrameStrata("HIGH")
    W.Tooltip(ours, L["UI_OURS_BUTTON"], L["UI_OURS_TIP"])
    Tabs.OurUIButton = ours
  end
  ours:ClearAllPoints()
  ours:SetPoint("BOTTOMRIGHT", host, "TOPRIGHT", -36, 2)
  ours:SetShown(mode == "shell" and not inShell and ns.ahOpen == true and host:IsShown() == true)
end
Tabs.UpdateOurButton = AddOurButton

local function BuildShellOnly()
  for _, screen in ipairs(SCREENS) do
    local frame = CreateScreen(screen, UIParent)
    if frame then
      frame:Hide()
    end
  end
  AddOurButton()
  -- WoW: Forever: an item right-clicked in the bags goes to the game's own Sell screen (its code,
  -- untouched). With our window in sight, our Sell screen picks the same item. We only look: the
  -- game's window keeps what it did (its item box holds the bag slot greyed until it lets go; one
  -- call to the game frees the slot, nothing of the window is touched).
  local ah = not ns.Compat.IsLegacyAH() and AuctionHouseFrame or nil
  if ah and ah.SetPostItem and hooksecurefunc then
    hooksecurefunc(ah, "SetPostItem", function(_, itemLocation)
      if not inShell or not itemLocation then
        return
      end
      local itemID = C_Item and C_Item.GetItemID and ns.Compat.Plain(C_Item.GetItemID(itemLocation))
      if C_Item and C_Item.UnlockItem then
        pcall(C_Item.UnlockItem, itemLocation)
      end
      if ScreenByID("sell").id then
        Tabs.Show("sell")
        if itemID then
          ns.SellTab.SelectItem(itemID)
        end
      end
    end)
  end
end

---------------------------------------------------------------- plan B: own window

local function SelectWindowTab(which)
  for _, screen in ipairs(SCREENS) do
    local frame = ScreenFrame(screen)
    if frame then
      frame:SetShown(screen.id == which)
    end
    if screen.windowButton then
      W.SetSelected(screen.windowButton, screen.id == which)
    end
    if screen.id == which then
      window.Title:SetText(L[screen.title])
    end
  end
  window.selected = which
end

local function BuildWindow()
  window = CreateFrame("Frame", "AuctionDetonatorWindow", UIParent, "BasicFrameTemplateWithInset")
  window:SetSize(810, 540)
  window:SetFrameStrata("HIGH")
  window:SetToplevel(true)
  window:SetClampedToScreen(true)
  window:EnableMouse(true)
  window:SetMovable(true)
  window:RegisterForDrag("LeftButton")
  window:SetScript("OnDragStart", window.StartMoving)
  window:SetScript("OnDragStop", window.StopMovingOrSizing)
  W.Movable(window, "AuctionDetonatorWindow")
  window:Hide()
  -- The Gamepad UI: next to the game's window, so the controller comes on R3 (UI/Gamepad.lua).
  ns.Gamepad.Register(window, { side = true })

  window.Title = ns.Widgets.Readable(window:CreateFontString(nil, "OVERLAY", "GameFontHighlight"))
  window.Title:SetPoint("TOP", 0, -5)
  ns.Chrome.AddCornerButtons(window, window.CloseButton)

  local previous
  for _, screen in ipairs(SCREENS) do
    local frame = CreateScreen(screen, window)
    if frame and frame:GetParent() ~= window then
      frame:SetParent(window) -- built before the window (Prebuild)
    end
    if frame and SafeBuild(screen, function()
      AnchorContent(frame, window, -30)
      frame:Hide()
    end) then
      local button = W.Button(window, L[screen.tab], 96, 24, function()
        SelectWindowTab(screen.id)
      end)
      if previous then
        button:SetPoint("LEFT", previous, "RIGHT", 4, 0)
      else
        button:SetPoint("BOTTOMLEFT", 10, 6)
      end
      screen.windowButton = button
      previous = button
    end
  end
  window.SellTab, window.BuyTab = ScreenByID("sell").windowButton, ScreenByID("buy").windowButton
  window.AlertsTab = ScreenByID("alerts").windowButton
  window.SniperTab = window.BuyTab -- the Sniper is the Offers view of Buy
end

local function DockWindow()
  window:ClearAllPoints()
  local host = AuctionHouseFrame or AuctionFrame -- AuctionFrame: the old window (TBC)
  if host then
    window:SetPoint("TOPLEFT", host, "TOPRIGHT", 4, 0)
  else
    window:SetPoint("CENTER")
  end
end

---------------------------------------------------------------- public

Tabs.SCREENS = SCREENS

-- Which of our screens shows now ("sell", "sniper"...), or nil (a Blizzard screen, or closed).
function Tabs.CurrentScreen()
  if inShell then
    return shellSelected
  end
  if mode == "window" then
    return window and window:IsShown() and window.selected or nil
  end
  return nil -- the game's own window is in sight: none of our screens
end

function Tabs.GetMode()
  return mode
end

-- The game's auction house portrait (the round picture, top left) covered the first row of a
-- screen while our screens were inside the game's window.
Tabs.PORTRAIT_INSET = 54
function Tabs.LeftInset()
  return 0 -- our screens are never inside the game's window (its portrait covered the corner)
end

-- The first widget of a screen's top row: room for the portrait in the Blizzard window, none in
-- ours. Kept, so a switch of window places them again.
local topLeft = {}
local suppressInset = false

-- A screen built inside another (Buy's views): its first row is not by the portrait.
function Tabs.SuppressInset(on)
  suppressInset = on == true
end

function Tabs.AnchorTopLeft(widget, x, y)
  local entry = { widget = widget, x = x, y = y, noInset = suppressInset }
  topLeft[#topLeft + 1] = entry
  widget:SetPoint("TOPLEFT", x + (entry.noInset and 0 or Tabs.LeftInset()), y)
end

ReanchorTopLeft = function()
  for _, entry in ipairs(topLeft) do
    entry.widget:SetPoint("TOPLEFT", entry.x + (entry.noInset and 0 or Tabs.LeftInset()), entry.y)
  end
end

function Tabs.Integrate()
  if built or not ns.enabled then
    return
  end
  mode = ns.Config.Get("windowMode")
  if ns.Compat.IsLegacyAH() then
    -- The old auction house (TBC, Classic Era): always our Auction Detonator window over it. The
    -- docked window showed the game's window too; a "window" saved before is not used.
    mode = "shell"
  elseif mode ~= "window" then
    -- WoW: Forever, since 11/11/2026: our own window only, as in TBC and Classic Era. Our tabs
    -- inside the game's window wrote into its tables (its display modes, its tab row); the game
    -- reads them when the auction house opens and then opens the bags, all of it marked as ours:
    -- the next item used from those bags was blocked until a /reload, and the Gamepad UI blocked
    -- its own actions on every button of ours in there. "WoW UI" is now the game's window as the
    -- game made it, with one button of ours next to it to come back.
    if Host() then
      mode = "shell"
    else
      ns.Debug("Tabs: no auction house window, using the docked window")
      mode = "window"
    end
  end
  built = true
  -- Feature Toggle: a screen turned off is never built (a change needs a /reload). With none left,
  -- the auction house is the game's own, with nothing of ours in it.
  for i = #SCREENS, 1, -1 do
    if not ns.Features.IsOn(SCREENS[i].id) then
      table.remove(SCREENS, i)
    end
  end
  if #SCREENS == 0 then
    mode = "none"
    return
  end
  if mode == "window" then
    BuildWindow()
  else
    BuildShellOnly()
  end
end

function Tabs.Show(which)
  if not built or mode == "none" then
    return
  end
  if which == "sniper" and not ScreenByID("buy").id then
    which = SCREENS[1].id -- Buy is turned off (Feature Toggle): no Sniper either
  end
  if which and which ~= "sniper" and not ScreenByID(which).id then
    which = SCREENS[1].id -- a screen this game does not have (or turned off): the first one
  end
  -- The Sniper is the Offers view of the Buy screen.
  if which == "sniper" then
    which = "buy"
    if ns.BuyHub then
      ns.BuyHub.ShowView("offers")
    end
  end
  if mode == "window" then
    if not ns.ahOpen then
      return
    end
    DockWindow()
    window:Show()
    SelectWindowTab(which)
    return
  end
  if mode == "shell" then
    if inShell then
      ShowInShell(which or SCREENS[1].id)
    elseif ns.ahOpen then
      ns.Config.Set("ourUI", true)
      EnterShell(which or shellSelected)
    end
    return
  end
end

-- Switches between our own window and the docked one (plan B). Takes effect after /reload.
function Tabs.SetWindowMode(useWindow)
  if ns.Compat.IsLegacyAH() then
    -- TBC, Classic Era: no docked window and no tabs; /adeto window brings our window back.
    ns.Config.Set("windowMode", "tabs")
    Tabs.UseOurUI(true)
    return
  end
  ns.Config.Set("windowMode", useWindow and "window" or "tabs")
  ns.Print(useWindow and L["WINDOW_MODE_ON"] or L["WINDOW_MODE_OFF"])
end

ns.Events.OnGame("ADDON_LOADED", function(_, name)
  if name == "Blizzard_AuctionHouseUI" and ns.enabled then
    Tabs.Integrate()
  end
end)

-- 17/11/2026 (docs/PERFORMANCE.md): our screens are built a few seconds after login, one a frame,
-- while the player does nothing. Built at the first opening of the auction house, all of them in
-- one frame, they froze a slow PC for about a tenth of a second. Never in combat; a screen turned
-- off (Feature Toggle) is never built.
Tabs.PREBUILD_DELAY = 6
Tabs.PREBUILD_STEP = 0.2

function Tabs.Prebuild()
  if built or not ns.enabled then
    return
  end
  local queue = {}
  for _, screen in ipairs(SCREENS) do
    local module = Module(screen.id)
    if ns.Features.IsOn(screen.id) and module and not module.frame and not screen.failed then
      queue[#queue + 1] = screen
    end
  end
  local i = 0
  local function Step()
    if built then
      return -- the auction house opened first: Integrate builds what is left
    end
    if InCombatLockdown and InCombatLockdown() then
      C_Timer.After(2, Step)
      return
    end
    i = i + 1
    local screen = queue[i]
    if not screen then
      return
    end
    local frame = CreateScreen(screen, UIParent)
    if frame then
      frame:Hide()
    end
    C_Timer.After(Tabs.PREBUILD_STEP, Step)
  end
  Step()
end

ns.Events.On("Enabled", function()
  if C_AddOns and C_AddOns.IsAddOnLoaded and C_AddOns.IsAddOnLoaded("Blizzard_AuctionHouseUI") then
    Tabs.Integrate()
  end
  -- Only for our own window: the docked window (plan B, /adeto window) builds its screens in it.
  if C_Timer and C_Timer.After and (ns.Compat.IsLegacyAH() or ns.Config.Get("windowMode") ~= "window") then
    C_Timer.After(Tabs.PREBUILD_DELAY, Tabs.Prebuild)
  end
end)

ns.Events.OnGame("AUCTION_HOUSE_SHOW", function()
  if not ns.enabled then
    return
  end
  Tabs.Integrate()
  if mode == "none" then
    return -- every screen is turned off (Feature Toggle)
  end
  -- The Gamepad UI: our window only when our own controller navigation works (UI/Gamepad.lua says:
  -- a controller button reached our frames this session); else the game's window, untouched, where
  -- the controller works by itself (the chat says so once).
  local gamepad = ns.Compat.IsGamepadUI() and not (ns.Gamepad and ns.Gamepad.Works())
  if gamepad then
    ns.Util.GamepadNote()
  end
  if mode == "window" then
    Tabs.Show(window.selected or "sell")
  elseif mode == "shell" and not (ns.Config.Get("ourUI") and not gamepad) then
    AddOurButton() -- the game's own window is the one in sight: the way to ours, next to it
  elseif ns.Config.Get("ourUI") and not gamepad then
    -- Blizzard sets its Buy mode in OnShow: our window goes over it right after.
    if C_Timer then
      C_Timer.After(0, function()
        EnterShell(shellSelected or "sell")
      end)
    else
      EnterShell(shellSelected or "sell")
    end
  end
end)

ns.Events.OnGame("AUCTION_HOUSE_CLOSED", function()
  if window then
    window:Hide()
  end
  if Tabs.OurUIButton then
    Tabs.OurUIButton:Hide()
  end
  -- Closing the auction house from our window: everything back to normal (the Blizzard window
  -- at its size, our screens in it). Our window is set up again when the auction house opens.
  if inShell and mode == "shell" then
    local which = shellSelected
    RestoreBlizzardWindow()
    for _, screen in ipairs(SCREENS) do
      local frame = ScreenFrame(screen)
      if frame then
        frame:Hide()
      end
    end
    shellSelected = which
  end
end)

