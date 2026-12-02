-- AuctionDetonator: the vendor shops you have seen, and where the auction houses are.
--
-- The game files have no list of what each NPC sells: the server sends it only when you open the
-- vendor. Two sources, then:
--   * Data/VendorData.lua: every vendor of the 1.12 world (CMaNGOS classic-db, GPL-3.0), with the
--     prices from the game's own item table. "Not confirmed": WoW: Forever may sell other things.
--   * Every vendor you open is remembered (account-wide): who it is, where it stands (city,
--     district, map position) and what it really sells. This one wins over the list.
-- Auctioneers come from the same list, and every auction house you open is remembered too, so a
-- shop can say how far it is from the nearest one.
--
-- AUCTIONDETONATOR_DB.shops = { [npcID] = { name, faction, mapID, x, y, continent, wx, wy, zone,
--                                         subzone, seen, items = { [itemID] = { price (one unit),
--                                         stack, limited } } } }
-- AUCTIONDETONATOR_DB.houses = { [key] = { faction, mapID, x, y, continent, wx, wy, zone, subzone, seen } }
local _, ns = ...

local Vendors = {}
ns.Vendors = Vendors

local Plain = ns.Compat.Plain

local function DBStore()
  AUCTIONDETONATOR_DB.shops = AUCTIONDETONATOR_DB.shops or {}
  AUCTIONDETONATOR_DB.houses = AUCTIONDETONATOR_DB.houses or {}
  AUCTIONDETONATOR_DB.vendorBuy = AUCTIONDETONATOR_DB.vendorBuy or {}
  return AUCTIONDETONATOR_DB
end

---------------------------------------------------------------- where am I

-- The NPC ID inside a creature GUID ("Creature-0-1-2-3-<npcID>-<spawn>").
function Vendors.NpcID(guid)
  guid = Plain(guid)
  if type(guid) ~= "string" then
    return nil
  end
  local kind, id = guid:match("^(%a+)%-%d+%-%d+%-%d+%-%d+%-(%d+)")
  if kind == "Creature" or kind == "Vehicle" then
    return tonumber(id)
  end
  return nil
end

-- Map, position on it (0-1), world position (for distances) and the place names.
function Vendors.Here()
  local here = {
    zone = GetRealZoneText and Plain(GetRealZoneText()) or (GetZoneText and Plain(GetZoneText())),
    subzone = GetSubZoneText and Plain(GetSubZoneText()) or nil,
    faction = ns.Compat.GetFaction(),
  }
  if here.subzone == "" then
    here.subzone = nil
  end
  if C_Map and C_Map.GetBestMapForUnit then
    local mapID = Plain(C_Map.GetBestMapForUnit("player"))
    here.mapID = mapID
    local pos = mapID and C_Map.GetPlayerMapPosition and C_Map.GetPlayerMapPosition(mapID, "player")
    if pos and pos.GetXY then
      local x, y = pos:GetXY()
      here.x, here.y = Plain(x), Plain(y)
    end
    if pos and C_Map.GetWorldPosFromMapPos then
      local ok, continent, world = pcall(C_Map.GetWorldPosFromMapPos, mapID, pos)
      if ok and continent and world and world.GetXY then
        local wx, wy = world:GetXY()
        here.continent, here.wx, here.wy = Plain(continent), Plain(wx), Plain(wy)
      end
    end
  end
  return here
end

local function Place(target, here)
  for _, key in ipairs({ "faction", "mapID", "x", "y", "continent", "wx", "wy", "zone", "subzone" }) do
    target[key] = here[key]
  end
  target.seen = time()
end

---------------------------------------------------------------- reading a vendor

-- One merchant line: itemID, price for the whole bundle, how many in it, limited stock, gold only.
local function MerchantLine(i)
  local itemID = GetMerchantItemID and Plain(GetMerchantItemID(i))
  if C_MerchantFrame and C_MerchantFrame.GetItemInfo then
    local info = C_MerchantFrame.GetItemInfo(i)
    if not info then
      return nil
    end
    return itemID, tonumber(Plain(info.price)), tonumber(Plain(info.stackCount)) or 1,
      (Plain(info.numAvailable) or -1) >= 0, Plain(info.hasExtendedCost) == true
  end
  if GetMerchantItemInfo then
    -- The old API: name, texture, price, quantity, numAvailable, isPurchasable, isUsable, extendedCost
    local _, _, price, quantity, available, _, _, extended = GetMerchantItemInfo(i)
    if not itemID and GetMerchantItemLink then
      local link = Plain(GetMerchantItemLink(i))
      itemID = link and tonumber(link:match("item:(%d+)"))
    end
    return itemID, tonumber(Plain(price)), tonumber(Plain(quantity)) or 1, (Plain(available) or -1) >= 0,
      Plain(extended) == true
  end
  return nil
end

Vendors.MerchantLine = MerchantLine

-- Reads the open vendor: the shop is remembered, and each item's vendor price too.
function Vendors.ReadMerchant()
  if not GetMerchantNumItems then
    return nil
  end
  local store = DBStore()
  local npcID = Vendors.NpcID(UnitGUID and UnitGUID("npc"))
  local items, count = {}, 0
  for i = 1, Plain(GetMerchantNumItems()) or 0 do
    local itemID, price, stack, limited, extended = MerchantLine(i)
    if itemID and price and price > 0 and not extended then
      local unit = math.ceil(price / math.max(stack or 1, 1))
      items[itemID] = { price = unit, stack = stack, limited = limited or nil }
      count = count + 1
      if not limited then
        local known = store.vendorBuy[itemID]
        store.vendorBuy[itemID] = known and math.min(known, unit) or unit
      end
    end
  end
  if not npcID or count == 0 then
    return nil
  end
  local shop = store.shops[npcID] or {}
  shop.name = UnitName and Plain(UnitName("npc")) or shop.name
  Place(shop, Vendors.Here())
  local side, listed = Vendors.SideOf(npcID)
  if listed then
    shop.faction = side -- nil: both factions
  end
  shop.items = items
  store.shops[npcID] = shop
  Vendors.shopsVersion = (Vendors.shopsVersion or 0) + 1 -- Vendors.BuyPrice reads the shops again
  Vendors.ResetIndex()
  ns.Events.Fire("VendorsChanged")
  return shop
end

-- Remembers where this auction house is (one entry per place, close spots count as one).
function Vendors.RememberHouse()
  local store = DBStore()
  local here = Vendors.Here()
  if not here.mapID then
    return nil
  end
  local key = string.format("%d:%d:%d", here.mapID, math.floor((here.x or 0) * 20), math.floor((here.y or 0) * 20))
  local house = store.houses[key] or {}
  Place(house, here)
  store.houses[key] = house
  Vendors.ResetIndex()
  return house
end

---------------------------------------------------------------- the list from the 1.12 world

local SIDES = { A = "Alliance", H = "Horde" }

-- World position of a map position (the same numbers the auction houses get from the game).
local function WorldPos(place)
  if place.wx or place.noWorld or not place.mapID then
    return
  end
  place.noWorld = true
  if not (C_Map and C_Map.GetWorldPosFromMapPos and CreateVector2D) then
    return
  end
  local ok, continent, world = pcall(C_Map.GetWorldPosFromMapPos, place.mapID, CreateVector2D(place.x, place.y))
  if ok and continent and world and world.GetXY then
    local wx, wy = world:GetXY()
    place.continent, place.wx, place.wy = Plain(continent), Plain(wx), Plain(wy)
    place.noWorld = nil
  end
end

-- The game's own name for a map, in your language (the list keeps the English one).
local function MapName(mapID, fallback)
  local info = mapID and C_Map and C_Map.GetMapInfo and C_Map.GetMapInfo(mapID)
  return info and Plain(info.name) or fallback
end

local dataShops, dataHouses
local function DataShops()
  if dataShops then
    return dataShops, dataHouses
  end
  dataShops, dataHouses = {}, {}
  local data = ns.VendorData
  if not data then
    return dataShops, dataHouses
  end
  for npcID, row in pairs(data.shops) do
    local items = {}
    for _, id in ipairs(row[7]) do
      local itemID = math.abs(id)
      local price = data.price[itemID]
      if price then
        items[itemID] = { price = price, limited = id < 0 or nil }
      end
    end
    dataShops[npcID] = { name = row[1], mapID = row[2], x = row[3], y = row[4], faction = SIDES[row[5]],
      zone = MapName(row[2], row[6]), items = items, fromList = true }
  end
  for npcID, row in pairs(data.houses) do
    dataHouses[npcID] = { mapID = row[1], x = row[2], y = row[3], faction = SIDES[row[4]], fromList = true }
  end
  return dataShops, dataHouses
end

-- The side of a vendor: the list knows a Gadgetzan vendor serves both factions.
function Vendors.SideOf(npcID)
  local row = npcID and ns.VendorData and ns.VendorData.shops[npcID]
  if row then
    return SIDES[row[5]], true
  end
  return nil, false
end

---------------------------------------------------------------- questions

-- Every shop: the ones you opened (confirmed) and the list (not confirmed). npcID -> shop
local function AllShops()
  local all = {}
  for npcID, shop in pairs(DataShops()) do
    all[npcID] = shop
  end
  for npcID, shop in pairs(DBStore().shops) do
    shop.confirmed = true
    all[npcID] = shop
  end
  return all
end
Vendors.AllShops = AllShops

local function AllHouses()
  local list = {}
  local _, houses = DataShops()
  for _, house in pairs(houses) do
    list[#list + 1] = house
  end
  for _, house in pairs(DBStore().houses) do
    list[#list + 1] = house
  end
  return list
end

local function Usable(place, faction)
  return not place.faction or place.faction == faction
end

-- Yards between two places on the same continent, or nil.
function Vendors.Distance(a, b)
  WorldPos(a)
  WorldPos(b)
  if not (a and b and a.continent and a.continent == b.continent and a.wx and b.wx) then
    return nil
  end
  local dx, dy = a.wx - b.wx, a.wy - b.wy
  return math.sqrt(dx * dx + dy * dy)
end

-- The auction house closest to a shop (one you can use), and how far.
function Vendors.NearestHouse(shop)
  local best, bestDistance
  for _, house in ipairs(AllHouses()) do
    if Usable(house, shop.faction or ns.Compat.GetFaction()) then
      local distance = Vendors.Distance(shop, house)
      if distance and (not bestDistance or distance < bestDistance) then
        best, bestDistance = house, distance
      end
    end
  end
  return best, bestDistance
end

-- The city closest to a shop: the city of its nearest auction house (a vendor in Razor Hill is
-- "Orgrimmar"), else the shop's own zone.
function Vendors.CityOf(shop)
  if not shop then
    return "?"
  end
  local faction = shop.faction or ns.Compat.GetFaction()
  if shop.city and shop.cityFaction == faction then
    return shop.city
  end
  local house = Vendors.NearestHouse(shop)
  local city
  if house and house.mapID == shop.mapID then
    city = shop.zone
  elseif house then
    city = MapName(house.mapID, house.zone)
  end
  shop.city, shop.cityFaction = city or shop.zone or shop.subzone or "?", faction
  return shop.city
end

-- The cities where NPCs sell an item, each once, in the order of the best vendors (cheapest first).
function Vendors.CitiesFor(itemID, faction)
  local cities, seen = {}, {}
  for _, entry in ipairs(Vendors.ShopsFor(itemID, faction)) do
    local city = Vendors.CityOf(entry.shop)
    if not seen[city] then
      seen[city] = true
      cities[#cities + 1] = city
    end
  end
  return cities
end

-- itemID -> { {shop, npcID, price, limited, distance} } for one faction. Built once, again after a
-- vendor is read (the list has 900 shops: asking them all for each item would be slow).
local index, indexFaction
local function Index(faction)
  if index and indexFaction == faction then
    return index
  end
  index, indexFaction = {}, faction
  for npcID, shop in pairs(AllShops()) do
    if Usable(shop, faction) then
      local distance
      for itemID, item in pairs(shop.items or {}) do
        if distance == nil then
          local _, d = Vendors.NearestHouse(shop)
          distance = d or false
        end
        local list = index[itemID]
        if not list then
          list = {}
          index[itemID] = list
        end
        list[#list + 1] = { shop = shop, npcID = npcID, price = item.price, limited = item.limited,
          distance = distance or nil, confirmed = shop.confirmed == true }
      end
    end
  end
  for _, list in pairs(index) do
    -- What you saw yourself first, then the cheapest, then always in stock, then the closest to an AH.
    table.sort(list, function(a, b)
      if a.confirmed ~= b.confirmed then
        return a.confirmed
      end
      if a.price ~= b.price then
        return a.price < b.price
      end
      if (a.limited == true) ~= (b.limited == true) then
        return not a.limited
      end
      return (a.distance or math.huge) < (b.distance or math.huge)
    end)
  end
  return index
end

function Vendors.ResetIndex()
  index = nil
end

-- What a vendor asks for one when it never runs out (no limited stock), or nil: the vendors you
-- opened first (AUCTIONDETONATOR_DB.vendorBuy), then the list of the 1.12 world. Anyone of YOUR
-- faction can buy it there, so your auction house cannot really sell it for much more (DB.VendorBuy).
-- An item only the other faction's vendors sell (a Horde pet on the Alliance auction house) has no
-- vendor price for you: before (12/11/2026) its real sales were thrown away as "nobody pays over 2x
-- the vendor" and its market value was cut down to the vendor's price.
local listBuy, otherSide, listBuyOf, listBuyFaction, listBuyVersion
function Vendors.BuyPrice(itemID)
  local faction = ns.Compat.GetFaction()
  local data = ns.VendorData
  if listBuyOf ~= (data or false) or listBuyFaction ~= faction or listBuyVersion ~= Vendors.shopsVersion then
    listBuy, otherSide = {}, {}
    listBuyOf, listBuyFaction, listBuyVersion = data or false, faction, Vendors.shopsVersion
    local side = faction == "Alliance" and "A" or faction == "Horde" and "H" or nil
    for _, row in pairs(data and data.shops or {}) do
      local mine = row[5] == nil or row[5] == "" or row[5] == side
      for _, id in ipairs(row[7]) do
        if id > 0 then
          if mine then
            listBuy[id] = data.price[id]
          else
            otherSide[id] = true
          end
        end
      end
    end
    -- A vendor you opened yourself wins over the list: one your faction can use sells it.
    for _, shop in pairs(AUCTIONDETONATOR_DB and AUCTIONDETONATOR_DB.shops or {}) do
      if type(shop) == "table" and (not shop.faction or shop.faction == faction) then
        for id, item in pairs(shop.items or {}) do
          if type(item) == "table" and not item.limited then
            otherSide[id] = nil
          end
        end
      end
    end
    for id in pairs(listBuy) do
      otherSide[id] = nil
    end
  end
  if otherSide[itemID] then
    return nil
  end
  local seen = AUCTIONDETONATOR_DB and AUCTIONDETONATOR_DB.vendorBuy
  if seen and seen[itemID] then
    return seen[itemID]
  end
  return listBuy[itemID]
end

-- Every shop of your faction that sells this item, the best first.
function Vendors.ShopsFor(itemID, faction)
  return Index(faction or ns.Compat.GetFaction())[itemID] or {}
end

-- Every item sold by a shop of your faction: { [itemID] = true }.
function Vendors.KnownItems(faction)
  local items = {}
  for itemID in pairs(Index(faction or ns.Compat.GetFaction())) do
    items[itemID] = true
  end
  return items
end

-- Shops you opened, shops from the list, and items.
function Vendors.Counts()
  local mine, listed = 0, 0
  for _, shop in pairs(AllShops()) do
    if shop.confirmed then
      mine = mine + 1
    else
      listed = listed + 1
    end
  end
  local items = 0
  for _ in pairs(Index(ns.Compat.GetFaction())) do
    items = items + 1
  end
  return mine, items, listed
end

-- "Orgrimmar - Valley of Honor"
function Vendors.PlaceName(place)
  if not place then
    return "?"
  end
  if place.subzone and place.zone and place.subzone ~= place.zone then
    return place.zone .. " - " .. place.subzone
  end
  return place.zone or place.subzone or "?"
end

-- Puts a map pin on a shop (UI/MapPins.lua: our own pin on the world map, plus the game's pin).
function Vendors.PinOnMap(shop)
  if not (shop and ns.MapPins) then
    return false
  end
  return ns.MapPins.Show({ ns.MapPins.ForShop(shop) }) > 0
end

-- Pins every shop that sells an item on one map (the best first): "where in this city?".
function Vendors.PinShops(itemID, mapID)
  if not ns.MapPins then
    return 0
  end
  local pins = {}
  for _, entry in ipairs(Vendors.ShopsFor(itemID)) do
    if (not mapID or entry.shop.mapID == mapID) and #pins < 8 then
      pins[#pins + 1] = ns.MapPins.ForShop(entry.shop, string.format("%s - %s (%s)", entry.shop.name or "?",
        ns.Vendors.PlaceName(entry.shop), ns.Util.FormatMoney(entry.price)))
    end
  end
  return ns.MapPins.Show(pins)
end

---------------------------------------------------------------- events

ns.Events.OnGame("MERCHANT_SHOW", function()
  if ns.enabled then
    Vendors.ReadMerchant()
  end
end)

-- Limited items and slow item data: read again when the list changes.
ns.Events.OnGame("MERCHANT_UPDATE", function()
  if ns.enabled and MerchantFrame and MerchantFrame:IsShown() then
    Vendors.ReadMerchant()
  end
end)

ns.Events.OnGame("AUCTION_HOUSE_SHOW", function()
  if ns.enabled then
    Vendors.RememberHouse()
  end
end)
