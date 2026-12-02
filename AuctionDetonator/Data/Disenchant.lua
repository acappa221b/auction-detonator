-- AuctionDetonator: what an item gives when you disenchant it, and what that is worth.
--
-- The 1.12 rules (WoW: Forever uses the 1.12 items):
--   * Green armor gives mostly dust; green weapons mostly essence (the chances swap).
--   * Blue items give one shard; epic items give shards or crystals.
--   * The item level decides which dust, essence and shard.
-- Value = sum of (chance x average amount x what the material really SOLD for).
-- These are the well-known community tables; the amounts are averages, so the value is an estimate.
local _, ns = ...

local Dis = {}
ns.Disenchant = Dis

local ENCHANTING = 333

-- Materials.
local STRANGE, SOUL, VISION, DREAM, ILLUSION, ARCANE = 10940, 11083, 11137, 11176, 16204, 22445
local LMAGIC, GMAGIC, LASTRAL, GASTRAL, LMYSTIC, GMYSTIC = 10938, 10939, 10998, 11082, 11134, 11135
local LNETHER, GNETHER, LETERNAL, GETERNAL, LPLANAR, GPLANAR = 11174, 11175, 16202, 16203, 22447, 22446
local SGLIMMER, LGLIMMER, SGLOW, LGLOW, SRADIANT, LRADIANT = 10978, 11084, 11138, 11139, 11177, 11178
local SBRILLIANT, LBRILLIANT, SPRISM, LPRISM = 14343, 14344, 22448, 22449
local NEXUS, VOID = 20725, 22450

-- Green armor: { maxItemLevel, { {material, chance, min, max}, ... } }. Weapons swap dust and essence.
local UNCOMMON = {
  { 15, { { STRANGE, 0.80, 1, 2 }, { LMAGIC, 0.20, 1, 2 } } },
  { 20, { { STRANGE, 0.75, 2, 3 }, { GMAGIC, 0.20, 1, 2 }, { SGLIMMER, 0.05, 1, 1 } } },
  { 25, { { STRANGE, 0.75, 4, 6 }, { LASTRAL, 0.15, 1, 2 }, { SGLIMMER, 0.10, 1, 1 } } },
  { 30, { { SOUL, 0.75, 1, 2 }, { GASTRAL, 0.20, 1, 2 }, { LGLIMMER, 0.05, 1, 1 } } },
  { 35, { { SOUL, 0.75, 2, 5 }, { LMYSTIC, 0.20, 1, 2 }, { SGLOW, 0.05, 1, 1 } } },
  { 40, { { VISION, 0.75, 1, 2 }, { GMYSTIC, 0.20, 1, 2 }, { LGLOW, 0.05, 1, 1 } } },
  { 45, { { VISION, 0.75, 2, 5 }, { LNETHER, 0.20, 1, 2 }, { SRADIANT, 0.05, 1, 1 } } },
  { 50, { { DREAM, 0.75, 1, 2 }, { GNETHER, 0.20, 1, 2 }, { LRADIANT, 0.05, 1, 1 } } },
  { 55, { { DREAM, 0.75, 2, 5 }, { LETERNAL, 0.20, 1, 2 }, { SBRILLIANT, 0.05, 1, 1 } } },
  { 60, { { ILLUSION, 0.75, 1, 2 }, { GETERNAL, 0.20, 1, 2 }, { LBRILLIANT, 0.05, 1, 1 } } },
  { 65, { { ILLUSION, 0.75, 2, 5 }, { GETERNAL, 0.20, 2, 3 }, { LBRILLIANT, 0.05, 1, 1 } } },
  { 80, { { ARCANE, 0.75, 1, 3 }, { LPLANAR, 0.22, 1, 3 }, { SPRISM, 0.03, 1, 1 } } },
  { 99, { { ARCANE, 0.75, 2, 3 }, { LPLANAR, 0.22, 2, 3 }, { SPRISM, 0.03, 1, 1 } } },
  { 120, { { ARCANE, 0.75, 2, 5 }, { GPLANAR, 0.22, 1, 2 }, { LPRISM, 0.03, 1, 1 } } },
}

local RARE = {
  { 25, { { SGLIMMER, 1, 1, 1 } } },
  { 30, { { LGLIMMER, 1, 1, 1 } } },
  { 35, { { SGLOW, 1, 1, 1 } } },
  { 40, { { LGLOW, 1, 1, 1 } } },
  { 45, { { SRADIANT, 1, 1, 1 } } },
  { 50, { { LRADIANT, 1, 1, 1 } } },
  { 55, { { SBRILLIANT, 1, 1, 1 } } },
  { 65, { { LBRILLIANT, 0.995, 1, 1 }, { NEXUS, 0.005, 1, 1 } } },
  { 99, { { SPRISM, 0.995, 1, 1 }, { NEXUS, 0.005, 1, 1 } } },
  { 120, { { LPRISM, 0.995, 1, 1 }, { VOID, 0.005, 1, 1 } } },
}

local EPIC = {
  { 45, { { SRADIANT, 1, 2, 4 } } },
  { 50, { { LRADIANT, 1, 2, 4 } } },
  { 55, { { SBRILLIANT, 1, 2, 4 } } },
  { 60, { { NEXUS, 1, 1, 1 } } },
  { 94, { { NEXUS, 1, 1, 2 } } },
  { 164, { { VOID, 1, 1, 2 } } },
}

-- Enchanting skill needed, by item level.
local SKILL = {
  { 20, 1 }, { 25, 25 }, { 30, 50 }, { 35, 75 }, { 40, 100 }, { 45, 125 }, { 50, 150 }, { 55, 175 },
  { 60, 200 }, { 65, 225 }, { 99, 275 }, { 120, 300 }, { 999, 325 },
}

local TABLES = { [2] = UNCOMMON, [3] = RARE, [4] = EPIC }
local WEAPON, ARMOR = 2, 4

local Find -- below

-- WoW: Forever: the 1.12 tables above. Classic Era and TBC Anniversary: each item's own disenchant
-- from the CMaNGOS world database (Data/DisenchantEra.lua, Data/DisenchantTBC.lua).
function Dis.Supported()
  return ns.Compat.Is112World() or ns.DisenchantData ~= nil
end

-- Classic Era and TBC: item -> its disenchant group (built on first use).
local groupOf = nil
local function GroupOf(itemID)
  local data = ns.DisenchantData
  if not data then
    return nil
  end
  if not groupOf then
    groupOf = {}
    for gid, ids in pairs(data.items) do
      for _, id in ipairs(ids) do
        groupOf[id] = gid
      end
    end
  end
  return groupOf[itemID]
end

local function ItemLevel(itemID)
  local info = (C_Item and C_Item.GetItemInfo) or GetItemInfo
  if not info then
    return nil
  end
  local _, _, _, itemLevel = info(itemID)
  return tonumber(ns.Compat.Plain(itemLevel))
end

-- Classic Era and TBC: the materials of the item's own group, and the skill it needs (the
-- database's, else by the item level). nil: it cannot be disenchanted.
local function DataMaterials(itemID)
  local gid = GroupOf(itemID)
  local flat = gid and ns.DisenchantData.groups[gid]
  if not flat then
    return nil
  end
  local mats = {}
  for i = 1, #flat - 3, 4 do
    mats[#mats + 1] = { flat[i], flat[i + 1], flat[i + 2], flat[i + 3] }
  end
  local skill = ns.DisenchantData.skill[gid]
  if not skill then
    local level = ItemLevel(itemID)
    skill = level and Find(SKILL, level) or nil
  end
  return mats, skill
end

function Find(rows, level)
  for _, row in ipairs(rows) do
    if level <= row[1] then
      return row[2]
    end
  end
  return nil
end

-- The materials of an item: { {itemID, chance, min, max}, ... } and the skill needed, or nil.
function Dis.Materials(itemID)
  if ns.DisenchantData then
    return DataMaterials(tonumber(itemID))
  end
  if not (C_Item and C_Item.GetItemInfo) then
    return nil
  end
  if ns.NoDisenchant and ns.NoDisenchant[itemID] then
    return nil -- the game says "Cannot be disenchanted" (Data/NoDisenchant.lua): crafted wands, some quest gear
  end
  local _, _, quality, itemLevel, _, _, _, _, _, _, _, classID = C_Item.GetItemInfo(itemID)
  quality, itemLevel, classID = ns.Compat.Plain(quality), ns.Compat.Plain(itemLevel), ns.Compat.Plain(classID)
  if not (quality and itemLevel and TABLES[quality]) or (classID ~= WEAPON and classID ~= ARMOR) then
    return nil
  end
  local mats = Find(TABLES[quality], itemLevel)
  if not mats then
    return nil
  end
  if quality == 2 and classID == WEAPON and #mats >= 2 then
    -- Weapons: the dust and essence chances swap.
    local swapped = {}
    for i, mat in ipairs(mats) do
      swapped[i] = { mat[1], mat[2], mat[3], mat[4] }
    end
    swapped[1][2], swapped[2][2] = mats[2][2], mats[1][2]
    mats = swapped
  end
  -- WoW: Forever asks for no Enchanting skill: any enchanter disenchants anything (08/11/2026: an
  -- enchanter at 46 disenchanted Hillman's Shoulders, item level 26, that 1.12 gave 50). No skill
  -- needed, so the Sniper's "Only what I can disenchant" never hides it.
  return mats, nil
end

-- What one unit of a material is worth: what it really SOLD for (a listing alone can be a bait:
-- one Vision Dust posted at 99g made a 39s sword "worth" 186g), or the cheapest listing when that
-- is lower. nil when it was never seen selling.
-- Classic Era and TBC: a new realm has no sales seen yet. Until then a material is worth the
-- middle price of what is on sale now (the last full read: a few baits do not move a median), or the
-- cheapest listing when there are enough of it on sale.
Dis.LISTED_MIN = 5

local function PriceOnSale(itemID)
  local now = ns.AH and ns.AH.MarketNow and ns.AH.MarketNow(itemID)
  local median = type(now) == "table" and now.median or tonumber(now)
  if median and median > 0 then
    return math.floor(median)
  end
  local record = ns.DB.GetRecord(itemID)
  local listed, _, _, imported = ns.DB.GetLatest(itemID)
  -- Only your own read: a price someone else sent (guild sync, a shared string) is no value here.
  if listed and listed > 0 and not imported and record and (record.q or 0) >= Dis.LISTED_MIN then
    return listed
  end
  return nil
end

function Dis.MaterialPrice(itemID)
  local sold = ns.DB.GetMarketValue(itemID)
  if (not sold or sold <= 0) and ns.DisenchantData then
    return PriceOnSale(itemID)
  end
  if not sold or sold <= 0 then
    return nil
  end
  local listed = ns.DB.GetLatest(itemID)
  if listed and listed > 0 and listed < sold then
    return listed
  end
  return sold
end

-- Expected value in copper, and whether every material had a price (a sold price).
function Dis.Value(itemID)
  local mats, skill = Dis.Materials(itemID)
  if not mats then
    return nil
  end
  local value, complete = 0, true
  for _, mat in ipairs(mats) do
    local price = Dis.MaterialPrice(mat[1])
    if price then
      value = value + mat[2] * (mat[3] + mat[4]) / 2 * price
    else
      complete = false
    end
  end
  return math.floor(value), complete, mats, skill
end

-- The best Enchanting skill among your characters on this realm and faction (who can get the item
-- by mail), or nil when none of them is an enchanter.
function Dis.BestEnchanterRank()
  local me = ns.Account.Me()
  local best
  for _, record in ipairs(ns.Account.All()) do
    local reachable = record.key == me.key or (ns.Routes and ns.Routes.CanMail and ns.Routes.CanMail(record))
    if reachable then
      for _, profession in ipairs(record.professions or {}) do
        if profession.id == ENCHANTING then
          best = math.max(best or 0, profession.rank or 0)
        end
      end
    end
  end
  return best
end

-- Can one of your characters disenchant this item (an enchanter with skill enough for it)?
function Dis.CanSomeoneDisenchant(itemID)
  local best = Dis.BestEnchanterRank()
  if not best then
    return false
  end
  local _, needs = Dis.Materials(itemID)
  return not (needs and best < needs)
end

-- Gear to disenchant for one material (leveling Enchanting needs dust and essences): the gear on sale
-- in the last scan (Dis.GEAR_MAX_AGE) that this skill can disenchant and that gives the material,
-- with what one unit of the material costs that way. The other materials it gives count for what
-- they sell for, so a sword with a shard in it is cheaper dust than its price says. Only the ones
-- cheaper than buying the material itself (when that price is known), cheapest per unit first.
-- Returns { {itemID, price, units = expected units per item, perUnit, onSale}, ... } (at most max).
Dis.GEAR_MAX_AGE = 2 * 3600

function Dis.GearFor(materialID, skill, max, materialPrice)
  local out = {}
  local ahUnit = materialPrice or Dis.MaterialPrice(materialID)
  ns.DB.ForEachRecent(Dis.GEAR_MAX_AGE, function(itemID, record)
    if ns.DB.IsGone(record) or not record.m or record.m <= 0 or (record.q or 0) < 1 then
      return
    end
    local mats, needs = Dis.Materials(itemID)
    if not mats or (needs and skill and skill < needs) then
      return
    end
    local units, other = 0, 0
    for _, mat in ipairs(mats) do
      local expected = mat[2] * (mat[3] + mat[4]) / 2
      if mat[1] == materialID then
        units = units + expected
      else
        other = other + expected * (Dis.MaterialPrice(mat[1]) or 0)
      end
    end
    if units <= 0 then
      return
    end
    local perUnit = math.max(0, math.floor((record.m - other) / units + 0.5))
    if not ahUnit or perUnit < ahUnit then
      out[#out + 1] = { itemID = itemID, price = record.m, units = units, perUnit = perUnit, onSale = record.q }
    end
  end)
  table.sort(out, function(a, b)
    if a.perUnit ~= b.perUnit then
      return a.perUnit < b.perUnit
    end
    return a.itemID < b.itemID
  end)
  for i = #out, (max or 5) + 1, -1 do
    out[i] = nil
  end
  return out, ahUnit
end

-- Is this item an Enchanting material (dust, essence, shard, crystal) that gear gives?
local materialSet = nil
function Dis.IsMaterial(itemID)
  if not materialSet then
    materialSet = {}
    for _, id in ipairs({ STRANGE, SOUL, VISION, DREAM, ILLUSION, ARCANE, LMAGIC, GMAGIC, LASTRAL, GASTRAL, LMYSTIC,
      GMYSTIC, LNETHER, GNETHER, LETERNAL, GETERNAL, LPLANAR, GPLANAR, SGLIMMER, LGLIMMER, SGLOW, LGLOW, SRADIANT,
      LRADIANT, SBRILLIANT, LBRILLIANT, SPRISM, LPRISM, NEXUS, VOID }) do
      materialSet[id] = true
    end
  end
  return materialSet[itemID] == true
end

-- Your Enchanting skill, or nil when this character is no enchanter.
function Dis.EnchantingRank()
  for _, profession in ipairs(ns.Account.Me().professions or {}) do
    if profession.id == ENCHANTING then
      return profession.rank or 0
    end
  end
  return nil
end
