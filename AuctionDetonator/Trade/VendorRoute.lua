-- Auction Detonator: the shopping route of the Opportunities tab. The good vendor items are grouped by
-- vendor, the vendors are put in the order of a short walk (nearest first, from where you stand),
-- and the map pin goes to the first stop. When you open a stop's vendor, a button on the vendor
-- window buys that stop's items (one click), and the pin moves to the next stop.
local _, ns = ...

local Route = {}
ns.VendorRoute = Route

local L = ns.L
local Plain = ns.Compat.Plain
local F = ns.Util.FormatMoney

Route.DEFAULT_QTY = 5 -- per item, when the sales speed is unknown

local state = { stops = {}, index = 0 }

local function Changed()
  ns.Events.Fire("VendorRouteChanged")
end

-- How many to buy of one item: what sells in a few hours (DB.SuggestedQuantity), or 5.
function Route.QuantityFor(itemID)
  return ns.DB.SuggestedQuantity(itemID) or Route.DEFAULT_QTY
end

-- rows: Opportunities rows (itemID, buy, shop, npcID, and qty when the caller knows how many).
-- Returns the stops in walking order:
-- { {shop, npcID, items = { {itemID, qty, price} }, cost} }
function Route.Build(rows)
  local byShop, stops = {}, {}
  for _, row in ipairs(rows or {}) do
    if row.shop and row.npcID then
      local stop = byShop[row.npcID]
      if not stop then
        stop = { shop = row.shop, npcID = row.npcID, items = {}, cost = 0 }
        byShop[row.npcID] = stop
        stops[#stops + 1] = stop
      end
      local qty = row.qty or Route.QuantityFor(row.itemID)
      stop.items[#stop.items + 1] = { itemID = row.itemID, qty = qty, price = row.buy }
      stop.cost = stop.cost + qty * row.buy
    end
  end
  -- A short walk: always the closest stop next (same continent first), from where you stand.
  local here = ns.Vendors.Here()
  local ordered = {}
  local current = here
  while #stops > 0 do
    local bestIndex, bestDistance = 1, nil
    for i, stop in ipairs(stops) do
      local distance = ns.Vendors.Distance(current, stop.shop)
      if distance and (not bestDistance or distance < bestDistance) then
        bestIndex, bestDistance = i, distance
      end
    end
    local stop = table.remove(stops, bestIndex)
    ordered[#ordered + 1] = stop
    current = stop.shop
  end
  return ordered
end

function Route.Start(rows)
  state.stops = Route.Build(rows)
  state.index = #state.stops > 0 and 1 or 0
  if state.index > 0 then
    Route.PinStops()
  end
  Changed()
  return state.stops
end

-- Numbered pins for every stop left (the first one also gets the game's own pin).
function Route.PinStops()
  if not ns.MapPins then
    return 0
  end
  local pins = {}
  for i = math.max(state.index, 1), #state.stops do
    local stop = state.stops[i]
    pins[#pins + 1] = ns.MapPins.ForShop(stop.shop, string.format("%d. %s - %s", i, stop.shop.name or "?",
      ns.Vendors.PlaceName(stop.shop)))
  end
  return ns.MapPins.Show(pins, #pins > 0)
end

function Route.Stop()
  state.stops, state.index = {}, 0
  if ns.MapPins then
    ns.MapPins.Clear()
  end
  Changed()
end

function Route.Current()
  return state.stops[state.index], state.index, #state.stops
end

function Route.Stops()
  return state.stops
end

-- Next stop (skips the current one) and moves the map pin there.
function Route.Next()
  if state.index == 0 then
    return nil
  end
  state.index = state.index + 1
  local stop = state.stops[state.index]
  if stop then
    Route.PinStops()
  else
    state.stops, state.index = {}, 0
    if ns.MapPins then
      ns.MapPins.Clear()
    end
    ns.Print(L["ROUTE_DONE"])
  end
  Changed()
  return stop
end

---------------------------------------------------------------- at the vendor

local button

-- The merchant line of an item, or nil.
local function MerchantIndex(itemID)
  for i = 1, Plain(GetMerchantNumItems and GetMerchantNumItems()) or 0 do
    if Plain(GetMerchantItemID and GetMerchantItemID(i)) == itemID then
      return i
    end
  end
  return nil
end

-- Buys the items of the current stop from the open vendor. MUST run from a click.
function Route.BuyHere()
  local stop = Route.Current()
  if not (stop and BuyMerchantItem) then
    return 0
  end
  local bought, spent = 0, 0
  for _, item in ipairs(stop.items) do
    local index = MerchantIndex(item.itemID)
    if index then
      local left = item.qty
      -- The game buys at most one stack per call.
      local stack = (C_Item and C_Item.GetItemMaxStackSizeByID and Plain(C_Item.GetItemMaxStackSizeByID(item.itemID))) or 20
      while left > 0 do
        local n = math.min(left, math.max(1, stack))
        BuyMerchantItem(index, n)
        left = left - n
      end
      bought = bought + 1
      spent = spent + item.qty * item.price
    end
  end
  ns.Print(L["ROUTE_BOUGHT"], bought, F(spent))
  Route.Next()
  return bought
end

local function UpdateButton()
  if not button then
    return
  end
  local stop = Route.Current()
  local npcID = ns.Vendors.NpcID(UnitGUID and UnitGUID("npc"))
  if stop and npcID == stop.npcID then
    button:SetText(string.format(L["ROUTE_BUY_HERE"], #stop.items, F(stop.cost)))
    button:Show()
  else
    button:Hide()
  end
end

local function CreateButton()
  if button or not MerchantFrame then
    return
  end
  -- A frame of ours, next to the vendor window, never a child of it (rule 10: with the Gamepad UI
  -- the game walks the children of its windows, and a button of ours there was blocked).
  button = ns.Widgets.Button(UIParent, "", 230, 24, Route.BuyHere)
  button:SetFrameStrata("HIGH")
  button:SetPoint("BOTTOM", MerchantFrame, "TOP", 0, 4)
  button:Hide()
end

ns.Events.OnGame("MERCHANT_SHOW", function()
  if not ns.enabled then
    return
  end
  CreateButton()
  UpdateButton()
end)

ns.Events.OnGame("MERCHANT_CLOSED", function()
  if button then
    button:Hide()
  end
end)

ns.Events.On("VendorRouteChanged", UpdateButton)
