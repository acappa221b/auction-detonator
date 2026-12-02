-- AuctionDetonator: the small things around our windows. The gear (settings) and the "?"
-- (Smart Goblin's Manual) buttons next to a close button, the minimap button,
-- and the button in the game's addon menu (compartment).
local _, ns = ...

local Chrome = {}
ns.Chrome = Chrome

local L = ns.L
local W = ns.Widgets

local GEAR = "Interface\\Buttons\\UI-OptionsButton"
-- Our own round icon (Media/IconRound.tga, made by tools/make-brand.py from the owner's art).
local ICON = "Interface\\AddOns\\AuctionDetonator\\Media\\IconRound"

-- Puts [?][gear] on the left of `anchor` (a close button).
function Chrome.AddCornerButtons(parent, anchor)
  local gear = W.IconButton(parent, GEAR, 18, L["SETTINGS"], function()
    ns.Options.Open()
  end)
  if anchor then
    gear:SetPoint("RIGHT", anchor, "LEFT", -2, 0)
  else
    gear:SetPoint("TOPRIGHT", -28, -4)
  end
  -- "?": how to use the screen you are on (its chapter of the manual). The only help button.
  local help = W.Button(parent, "?", 22, 20, function()
    ns.Manual.ShowFor(ns.Tabs and ns.Tabs.CurrentScreen and ns.Tabs.CurrentScreen())
  end)
  W.Tooltip(help, L["HELP_SCREEN"], L["HELP_SCREEN_TIP"])
  help:SetPoint("RIGHT", gear, "LEFT", -3, 0)
  -- Over the frame's border, like its close button (else the border may cover them).
  local level = math.max((parent:GetFrameLevel() or 1) + 10, anchor and anchor.GetFrameLevel and (anchor:GetFrameLevel() or 0) + 1 or 0)
  gear:SetFrameLevel(level)
  help:SetFrameLevel(level)
  return gear, help
end

---------------------------------------------------------------- the menu (minimap + addon menu)

-- Feature Toggle: a window turned off is not on the menu.
local function MenuItems()
  local items = {}
  -- The account's inventory first (13/11/2026: it was hard to find).
  if ns.Features.IsOn("inventory") then
    items[#items + 1] = { label = L["INVWIN_TITLE"], onClick = function() ns.InventoryWindow.Toggle() end }
  end
  if ns.Features.IsOn("farm") then
    items[#items + 1] = { label = L["FARM_TITLE"], onClick = function() ns.FarmWindow.Toggle() end }
  end
  if ns.Features.IsOn("vault") then
    items[#items + 1] = { label = L["VAULT_TITLE"], onClick = function() ns.Vault.Toggle() end }
  end
  items[#items + 1] = { label = L["GOSSIP_TITLE"], onClick = function() ns.ActivityWindow.Toggle() end }
  if ns.Features.IsOn("workshop") then
    items[#items + 1] = { label = L["WORK_MENU"], onClick = function() ns.WorkshopWindow.Toggle() end }
  end
  items[#items + 1] = { label = L["MANUAL_TITLE"], onClick = function() ns.Manual.Show() end }
  items[#items + 1] = { label = L["SETTINGS"], onClick = function() ns.Options.Open() end }
  items[#items + 1] = { label = L["FEAT_TITLE"], onClick = function() ns.Options.OpenFeatures() end }
  return items
end

-- A right click (17/11/2026, the owner's request): the Gold Farm Tracker; Shift + right click, or a
-- right click with the tracker turned off: the menu.
local function OpenSecond(owner)
  if ns.Features.IsOn("farm") and not (IsShiftKeyDown and IsShiftKeyDown()) then
    ns.FarmWindow.Toggle()
  else
    W.PopupMenu(owner, MenuItems())
  end
end
Chrome.OpenSecond = OpenSecond

-- A left click: the Goblin Vault, or the settings when the Vault is turned off.
local function OpenMain()
  if ns.Features.IsOn("vault") then
    ns.Vault.Toggle()
  else
    ns.Options.Open()
  end
end

local function Tooltip(owner)
  GameTooltip:SetOwner(owner, "ANCHOR_LEFT")
  GameTooltip:SetText("Auction |cffff9a1fDetonator|r", 1, 1, 1)
  local s = ns.Ledger.Summary(7)
  GameTooltip:AddDoubleLine(L["LEDGER_7D"], (s.net >= 0 and "+" or "-") .. ns.Util.FormatMoney(math.abs(s.net)), 1, 1, 1)
  if ns.FarmTracker and ns.FarmTracker.IsRunning() then
    local farm = ns.FarmTracker.Summary()
    GameTooltip:AddDoubleLine(L["FARM_PER_HOUR"], ns.Util.FormatMoney(farm.perHour), 1, 1, 1)
  end
  if ns.FarmTracker and ns.Features.IsOn("farm") then
    local inst = ns.FarmTracker.Instances()
    if inst.count > 0 then
      local other = inst.count >= inst.limit and 0.3 or 1 -- red at the limit
      GameTooltip:AddDoubleLine(L["FARM_INSTANCES_TITLE"], inst.count .. "/" .. inst.limit, 1, 1, 1, 1, other, other)
    end
  end
  GameTooltip:AddLine(ns.Features.IsOn("farm") and L["MINIMAP_TIP_FARM"] or L["MINIMAP_TIP"], 0.7, 0.7, 0.7, true)
  GameTooltip:Show()
end

---------------------------------------------------------------- minimap button

local button

-- The ring (MiniMap-TrackingBorder) at 50 on a 31 button is centered on the icon; at 53 (the old
-- size) the icon sat up and to the left inside it (10/11/2026). The icon at the center, 1 up, like
-- the other addon buttons.
local BUTTON_SIZE, BORDER_SIZE, ICON_SIZE = 31, 50, 20

-- The other addon buttons around the minimap (the common LibDBIcon ones), to look the same.
local function Neighbour()
  if not (Minimap and Minimap.GetChildren) then
    return nil
  end
  for _, child in ipairs({ Minimap:GetChildren() }) do
    local name = child ~= button and child.GetName and child:GetName()
    if type(name) == "string" and name:find("^LibDBIcon10_") and child:IsShown() then
      return child
    end
  end
  return nil
end

-- Same size and scale as the neighbours, and on the same ring (the edge of the minimap + 10).
local function Place()
  -- With Mastercraft: never on its button (both start at the same spot).
  local angle = math.rad(ns.Mastercraft.MinimapAngle(ns.Config.Get("minimapAngle") or 200))
  local scale = button:GetScale() or 1
  local width = Minimap.GetWidth and Minimap:GetWidth() or 140
  local radius = (width / 2 + 10) / (scale > 0 and scale or 1)
  button:ClearAllPoints()
  button:SetPoint("CENTER", Minimap, "CENTER", math.cos(angle) * radius, math.sin(angle) * radius)
end

function Chrome.MatchNeighbours()
  if not button then
    return
  end
  local other = Neighbour()
  if other then
    local w = other:GetWidth() or BUTTON_SIZE
    local ratio = w > 0 and w / BUTTON_SIZE or 1
    button:SetScale(other:GetScale() or 1)
    button:SetSize(w, w)
    button.Border:SetSize(BORDER_SIZE * ratio, BORDER_SIZE * ratio)
    button.Icon:SetSize(ICON_SIZE * ratio, ICON_SIZE * ratio)
  end
  Place()
end

local function DragUpdate()
  local mx, my = Minimap:GetCenter()
  local px, py = GetCursorPosition()
  local scale = Minimap:GetEffectiveScale()
  if not (mx and px and scale) then
    return
  end
  local angle = math.deg(math.atan2(py / scale - my, px / scale - mx))
  ns.Config.Set("minimapAngle", angle)
  Place()
end

function Chrome.CreateMinimapButton()
  if button or not Minimap then
    return
  end
  button = CreateFrame("Button", "AuctionDetonatorMinimapButton", Minimap)
  button:SetSize(BUTTON_SIZE, BUTTON_SIZE)
  button:SetFrameStrata("MEDIUM")
  button:SetFrameLevel(8)
  button:RegisterForClicks("LeftButtonUp", "RightButtonUp")
  button:RegisterForDrag("LeftButton")
  button:SetHighlightTexture("Interface\\Minimap\\UI-Minimap-ZoomButton-Highlight")

  button.Icon = button:CreateTexture(nil, "BACKGROUND")
  button.Icon:SetTexture(ICON)
  button.Icon:SetSize(ICON_SIZE, ICON_SIZE)
  button.Icon:SetPoint("CENTER", 0, 1)
  button.Border = button:CreateTexture(nil, "OVERLAY")
  button.Border:SetTexture("Interface\\Minimap\\MiniMap-TrackingBorder")
  button.Border:SetSize(BORDER_SIZE, BORDER_SIZE)
  button.Border:SetPoint("TOPLEFT")

  button:SetScript("OnClick", function(self, mouse)
    if mouse == "RightButton" then
      OpenSecond(self)
    else
      OpenMain()
    end
  end)
  button:SetScript("OnDragStart", function(self)
    self:SetScript("OnUpdate", DragUpdate)
  end)
  button:SetScript("OnDragStop", function(self)
    self:SetScript("OnUpdate", nil)
  end)
  button:SetScript("OnEnter", Tooltip)
  button:SetScript("OnLeave", function()
    GameTooltip:Hide()
  end)
  Place()
  button:SetShown(ns.Config.Get("showMinimap"))
  -- Other addons make their buttons a bit after login: look again then.
  if C_Timer and C_Timer.After then
    C_Timer.After(3, Chrome.MatchNeighbours)
  end
end

function Chrome.SetMinimapShown(shown)
  ns.Config.Set("showMinimap", shown)
  if button then
    button:SetShown(shown)
  end
end

function Chrome.GetMinimapButton()
  return button
end

---------------------------------------------------------------- addon menu (compartment)
-- The TOC names these globals: AddonCompartmentFunc / AddonCompartmentFuncOnEnter / OnLeave.

function AuctionDetonator_OnCompartmentClick(_, mouseButton) -- luacheck: ignore 131
  if not ns.enabled then
    return
  end
  if mouseButton == "RightButton" then
    -- As the minimap button: the Gold Farm Tracker; Shift (or the tracker turned off): the settings.
    if ns.Features.IsOn("farm") and not (IsShiftKeyDown and IsShiftKeyDown()) then
      ns.FarmWindow.Toggle()
    else
      ns.Options.Open()
    end
  else
    OpenMain()
  end
end

function AuctionDetonator_OnCompartmentEnter(_, menuButton) -- luacheck: ignore 131
  if ns.enabled and menuButton then
    Tooltip(menuButton)
  end
end

function AuctionDetonator_OnCompartmentLeave() -- luacheck: ignore 131
  GameTooltip:Hide()
end

ns.Events.On("Enabled", function()
  Chrome.CreateMinimapButton()
end)
