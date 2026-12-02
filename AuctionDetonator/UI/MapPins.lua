-- Auction Detonator: our own pins on the world map. The game keeps only one map pin of its own, so
-- vendors and shopping routes get numbered gold pins drawn by us (as many as needed). The first
-- one also gets the game's map pin (when the game allows it) and TomTom gets them all when it is
-- installed. Showing pins opens the world map on the first one.
--
-- pins = { { mapID, x, y (0-1 on that map), label } }
local _, ns = ...

local Pins = {}
ns.MapPins = Pins

local Plain = ns.Compat.Plain
local L = ns.L

local current = {}   -- the pins we show
local frames = {}    -- pin frames, reused
local hooked = false

-- The Gamepad UI: nothing of ours on the world map. Its controller cursor keeps a list of the pins
-- near it and reads it in its own code: a frame of ours on the map marked that code as ours, and
-- closing the map was blocked. The waypoint of the game itself (GamePin) still shows the place.
local function NoMap()
  return ns.Compat.IsGamepadUI()
end

local function Canvas()
  local map = WorldMapFrame
  if not map then
    return nil
  end
  if map.GetCanvas then
    return map:GetCanvas()
  end
  return map.ScrollContainer and map.ScrollContainer.Child
end

local function CanvasScale()
  local map = WorldMapFrame
  local container = map and map.ScrollContainer
  local scale = container and container.GetCanvasScale and Plain(container:GetCanvasScale())
  return (scale and scale > 0) and scale or 1
end

local function PinFrame(i, canvas)
  local pin = frames[i]
  if not pin then
    pin = CreateFrame("Frame", nil, canvas)
    pin:SetSize(26, 26)
    pin.Glow = pin:CreateTexture(nil, "BACKGROUND")
    pin.Glow:SetAllPoints()
    pin.Glow:SetColorTexture(0, 0, 0, 0.6)
    pin.Icon = pin:CreateTexture(nil, "ARTWORK")
    pin.Icon:SetPoint("TOPLEFT", 2, -2)
    pin.Icon:SetPoint("BOTTOMRIGHT", -2, 2)
    pin.Icon:SetTexture("Interface\\Icons\\INV_Misc_Coin_01")
    pin.Number = pin:CreateFontString(nil, "OVERLAY", "GameFontNormalLarge")
    pin.Number:SetPoint("CENTER", 0, 0)
    pin:EnableMouse(true)
    pin:SetScript("OnEnter", function(self)
      GameTooltip:SetOwner(self, "ANCHOR_RIGHT")
      GameTooltip:SetText(self.label or "", 1, 0.82, 0, 1, true)
      GameTooltip:Show()
    end)
    pin:SetScript("OnLeave", function()
      GameTooltip:Hide()
    end)
    frames[i] = pin
  end
  if pin:GetParent() ~= canvas then
    pin:SetParent(canvas)
  end
  return pin
end

-- Draws the pins of the map the world map shows now.
function Pins.Refresh()
  for _, pin in ipairs(frames) do
    pin:Hide()
  end
  if NoMap() then
    return
  end
  local map = WorldMapFrame
  local canvas = Canvas()
  if not (map and canvas and map.IsShown and map:IsShown() and map.GetMapID) then
    return
  end
  local mapID = Plain(map:GetMapID())
  local width, height = canvas:GetWidth() or 0, canvas:GetHeight() or 0
  local scale = 1 / CanvasScale()
  local n = 0
  for i, pin in ipairs(current) do
    if pin.mapID == mapID and width > 0 then
      n = n + 1
      local f = PinFrame(n, canvas)
      f:SetScale(scale)
      f:ClearAllPoints()
      f:SetPoint("CENTER", canvas, "TOPLEFT", pin.x * width / scale, -pin.y * height / scale)
      f:SetFrameLevel((canvas:GetFrameLevel() or 1) + 50)
      f.Number:SetText(#current > 1 and tostring(i) or "")
      f.label = pin.label
      f:Show()
    end
  end
end

local function Hook()
  if hooked or not WorldMapFrame or NoMap() then
    return
  end
  hooked = true
  WorldMapFrame:HookScript("OnShow", Pins.Refresh)
  if WorldMapFrame.OnMapChanged then
    hooksecurefunc(WorldMapFrame, "OnMapChanged", Pins.Refresh)
  end
  if WorldMapFrame.OnCanvasScaleChanged then
    hooksecurefunc(WorldMapFrame, "OnCanvasScaleChanged", Pins.Refresh)
  end
end

-- The game's own map pin (and the arrow on the screen), on one place.
local function GamePin(pin)
  if not (pin and C_Map and C_Map.SetUserWaypoint and UiMapPoint and UiMapPoint.CreateFromCoordinates) then
    return false
  end
  if C_Map.CanSetUserWaypointOnMap and not C_Map.CanSetUserWaypointOnMap(pin.mapID) then
    return false
  end
  return pcall(function()
    C_Map.SetUserWaypoint(UiMapPoint.CreateFromCoordinates(pin.mapID, pin.x, pin.y))
    if C_SuperTrack and C_SuperTrack.SetSuperTrackedUserWaypoint then
      C_SuperTrack.SetSuperTrackedUserWaypoint(true)
    end
  end)
end

-- TomTom (when installed) takes every pin.
local function TomTomPins(pins)
  local tomtom = _G.TomTom
  if not (tomtom and tomtom.AddWaypoint) then
    return
  end
  for _, pin in ipairs(pins) do
    pcall(tomtom.AddWaypoint, tomtom, pin.mapID, pin.x, pin.y, { title = pin.label, from = "Auction Detonator" })
  end
end

-- Shows the pins and opens the world map on the first one. Returns how many pins went up.
function Pins.Show(pins, openMap)
  current = {}
  for _, pin in ipairs(pins or {}) do
    if pin.mapID and pin.x and pin.y then
      current[#current + 1] = pin
    end
  end
  if #current == 0 then
    Pins.Refresh()
    return 0
  end
  Hook()
  GamePin(current[1])
  TomTomPins(current)
  if NoMap() then
    ns.Print(L["GAMEPAD_MAP"])
    return #current
  end
  if openMap ~= false and WorldMapFrame then
    if OpenWorldMap then
      pcall(OpenWorldMap, current[1].mapID)
    elseif WorldMapFrame.SetMapID then
      if not WorldMapFrame:IsShown() and ToggleWorldMap then
        pcall(ToggleWorldMap)
      end
      pcall(WorldMapFrame.SetMapID, WorldMapFrame, current[1].mapID)
    end
  end
  Pins.Refresh()
  return #current
end

function Pins.Clear()
  current = {}
  Pins.Refresh()
end

function Pins.Current()
  return current
end

-- A pin for a shop: "Saru Steelfury - Orgrimmar".
function Pins.ForShop(shop, label)
  return { mapID = shop.mapID, x = shop.x, y = shop.y,
    label = label or ((shop.name or "?") .. " - " .. ns.Vendors.PlaceName(shop)) }
end

