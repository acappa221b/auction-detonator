-- AuctionDetonator: checks for the game client and small safe wrappers.
--
-- The addon is made for WoW: Forever, TBC Anniversary and Classic Era (with Hardcore and Season of
-- Discovery; decision of 29/10/2026; MoP Classic comes next). Each game has its own TOC
-- (AuctionDetonator.toc for Forever, AuctionDetonator_TBC.toc, AuctionDetonator_Vanilla.toc);
-- IsSupported() checks the game again and keeps the addon off anywhere else.
-- What depends on the game lives HERE (durations, market key, price step), not in the screens.
local _, ns = ...

local Compat = {}
ns.Compat = Compat

local FOREVER_BUILD_MIN = 16000
local FOREVER_BUILD_MAX = 20000
local TBC_BUILD_MIN = 20000
local TBC_BUILD_MAX = 30000
local ERA_BUILD_MIN = 11000
local ERA_BUILD_MAX = 12000

Compat.AH_CUT = 0.05          -- faction auction house cut
Compat.AH_CUT_NEUTRAL = 0.15  -- neutral auction house cut

-- Duration index 1, 2, 3 in hours (WoW: Forever and Classic Era: 2, 8 and 24 hours; TBC: 12, 24 and 48).
Compat.DURATION_HOURS = { 2, 8, 24 }
local TBC_DURATION_HOURS = { 12, 24, 48 }
-- The deposit, in percent of the vendor price, for each duration (faction auction house; a neutral
-- one asks 5 times that). TBC: seen in the game, 140 Runecloth (vendor 4s) for 24 hours took 1g 68s.
Compat.DEPOSIT_PERCENT = { 5, 20, 60 }
local TBC_DEPOSIT_PERCENT = { 15, 30, 60 }

-- Returns a value only when it is safe to read (never a secret value).
function Compat.Plain(value)
  if issecretvalue and issecretvalue(value) then
    return nil
  end
  return value
end

function Compat.GetBuild()
  local _, buildNumber, _, interfaceVersion = GetBuildInfo()
  return tonumber(interfaceVersion) or 0, buildNumber
end

function Compat.IsForever()
  if WOW_PROJECT_CAMELOT then
    return WOW_PROJECT_ID == WOW_PROJECT_CAMELOT -- the game names its project: trust it
  end
  local interfaceVersion = Compat.GetBuild()
  return interfaceVersion >= FOREVER_BUILD_MIN and interfaceVersion < FOREVER_BUILD_MAX
end

-- TBC Anniversary (2.5.x): the old auction house (QueryAuctionItems), one per realm and faction.
function Compat.IsTBC()
  if Compat.IsForever() then
    return false
  end
  local interfaceVersion = Compat.GetBuild()
  return interfaceVersion >= TBC_BUILD_MIN and interfaceVersion < TBC_BUILD_MAX
end

-- Classic Era (1.15.x), and its Hardcore and Season of Discovery realms: the old auction house, as in
-- TBC, one per realm and faction; the 1.12 world, as in WoW: Forever.
function Compat.IsEra()
  if Compat.IsForever() then
    return false
  end
  local interfaceVersion = Compat.GetBuild()
  return interfaceVersion >= ERA_BUILD_MIN and interfaceVersion < ERA_BUILD_MAX
end

-- "forever", "tbc", "era", or "unknown" for any other game (the addon stays off there).
function Compat.GetFlavor()
  if Compat.IsForever() then
    return "forever"
  elseif Compat.IsTBC() then
    return "tbc"
  end
  return Compat.IsEra() and "era" or "unknown"
end

-- The old auction house (QueryAuctionItems pages, AuctionFrame): ns.AH is Scan/AHLegacy.lua.
-- These games have no Professions screen yet (their profession window is the old one too).
function Compat.IsLegacyAH()
  return Compat.IsTBC() or Compat.IsEra()
end

-- WoW: Forever's Gamepad UI (Options > Gameplay > Gamepad > Enable Gamepad UI). The controller then
-- moves through the game's open windows, and the game hooks every button it finds in them: nothing
-- of ours may live inside a game window there, and our own windows read the controller themselves
-- (UI/Gamepad.lua, 11/11/2026). Until a controller button reached our frames, the game's windows
-- stay in sight: a game window made invisible behind ours kept the controller on buttons nobody
-- could see, and the game looked frozen (06/11/2026). A change of mode reloads the interface, so
-- the answer stays the same for the session.
function Compat.IsGamepadUI()
  if Compat.gamepadUIForTests ~= nil then
    return Compat.gamepadUIForTests
  end
  local styles = C_InputInterfaceStyle
  local types = Enum and Enum.InputDeviceInterfaceType
  if not (styles and styles.GetCurrentStyle and types and types.Gamepad ~= nil) then
    return false
  end
  local ok, current = pcall(styles.GetCurrentStyle)
  return ok and Compat.Plain(current) == types.Gamepad
end

-- Hardcore Self-Found (Classic Era): the game keeps the character out of the auction house and the mail.
function Compat.IsSelfFound()
  if not (C_PlayerInfo and C_PlayerInfo.IsSelfFoundActive) then
    return false
  end
  return Compat.Plain(C_PlayerInfo.IsSelfFoundActive()) == true
end

-- The 1.12 world (vendor lists, disenchant tables): WoW: Forever and Classic Era.
function Compat.Is112World()
  return Compat.IsForever() or Compat.IsEra()
end

if Compat.IsTBC() then
  Compat.DURATION_HOURS = TBC_DURATION_HOURS
  Compat.DEPOSIT_PERCENT = TBC_DEPOSIT_PERCENT
end

-- The least deposit of one auction, in copper. WoW: Forever (seen on the beta and at launch,
-- 05/11/2026): every auction takes at least 1 silver, also when the deposit worked out from the
-- vendor price is smaller. The other games: no least deposit.
Compat.MIN_DEPOSIT = Compat.IsForever() and 100 or 0

-- True where one Sniper round reads tens of thousands of items, most of them not in the game's
-- item cache (they are loaded on demand, and the stopped list is cached). False in WoW: Forever.
function Compat.BigMarket()
  return false
end

-- Copper in a price, learned from the game itself, apart for commodities and for items (gear):
-- a live listing with copper in it (74c) proves the server takes copper for that kind. A copper
-- post that gets no answer says the opposite for COPPER_NO_DAYS, until a listing with copper is
-- seen again: a post with no answer can also be lag, and in whole silver an 85c market became a
-- 1s post, over the cheapest (Basic Campfire Kit, 08/11/2026).
local COPPER_NO_DAYS = 7

local function CopperStore()
  local db = AUCTIONDETONATOR_DB
  if type(db) ~= "table" then
    return nil
  end
  db.copper = db.copper or {}
  return db.copper
end

-- works: true (a listing with copper was seen) or false (a copper post got no answer).
function Compat.LearnCopper(isCommodity, works)
  local store = CopperStore()
  if not store then
    return
  end
  local kind = isCommodity and "commodity" or "item"
  if works then
    store[kind], store[kind .. "Failed"] = true, nil
  else
    store[kind] = nil
    store[kind .. "Failed"] = time()
  end
end

-- True when a copper post of this kind got no answer in the last COPPER_NO_DAYS days.
-- isCommodity nil: only when both kinds failed.
function Compat.CopperFailed(isCommodity)
  local store = CopperStore()
  if not store then
    return false
  end
  local function Failed(kind)
    local failedAt = store[kind .. "Failed"]
    return failedAt ~= nil and time() - failedAt < COPPER_NO_DAYS * 86400
  end
  if isCommodity == nil then
    return Failed("commodity") and Failed("item")
  end
  return Failed(isCommodity and "commodity" or "item")
end

-- isCommodity nil: any kind.
function Compat.CopperWorks(isCommodity)
  local store = CopperStore()
  if not store then
    return false
  end
  if isCommodity == nil then
    return store.commodity == true or store.item == true
  end
  return store[isCommodity and "commodity" or "item"] == true
end

-- The smallest price step the auction house takes: 1 copper, or 1 silver (100).
-- WoW: Forever takes copper (its listings show 74c, 6s 90c): 19s is beaten by 18s 99c. Only when
-- a copper post of that kind got no answer, whole silver for a few days.
function Compat.PriceStep(isCommodity)
  if Compat.priceStepForTests then
    return Compat.priceStepForTests -- tools/fake-client.lua only (its old tests use copper prices)
  end
  if Compat.CopperWorks(isCommodity) then
    return 1
  end
  return Compat.CopperFailed(isCommodity) and 100 or 1
end

-- WoW: Forever (an auction house like Retail): a listing at the same price as the cheapest sells as
-- well, so the addon posts AT the cheapest price, never 1 copper under it (owner's decision,
-- 05/11/2026). TBC and Classic Era (the old auction house): just under the cheapest.
function Compat.MatchesCheapest()
  if Compat.matchCheapestForTests ~= nil then
    return Compat.matchCheapestForTests -- tools/fake-client.lua only (its old tests post 1c under)
  end
  return Compat.IsForever()
end

-- A price the auction house takes: down to the step (or up with roundUp), never under one step.
function Compat.RoundPrice(price, roundUp, step)
  step = step or Compat.PriceStep()
  if not price then
    return nil
  end
  if roundUp then
    price = math.ceil(price / step) * step
  else
    price = math.floor(price / step) * step
  end
  return math.max(step, price)
end

-- WoW: Forever, TBC or Classic Era, with an auction house API. Anywhere else the addon stays off.
function Compat.IsSupported()
  return Compat.GetFlavor() ~= "unknown" and ns.AH ~= nil and ns.AH.SendBrowseQuery ~= nil
end

local function IsRuleActive(ruleName)
  if not (C_GameRules and C_GameRules.IsGameRuleActive and Enum and Enum.GameRule) then
    return false
  end
  local rule = Enum.GameRule[ruleName]
  if rule == nil then
    return false
  end
  return Compat.Plain(C_GameRules.IsGameRuleActive(rule)) == true
end

-- Returns "hardcore", "pvp", "rp" or "normal".
function Compat.GetRuleset()
  if IsRuleActive("HardcoreRuleset") then
    return "hardcore"
  elseif IsRuleActive("PvPRuleset") then
    return "pvp"
  elseif IsRuleActive("RPRuleset") then
    return "rp"
  end
  return "normal"
end

-- The game's region numbers (GetCurrentRegion). The number comes first: the name is not the same
-- in every game version, and the community server takes only these names (or "R<n>").
local REGION_NAMES = { [1] = "US", [2] = "KR", [3] = "EU", [4] = "TW", [5] = "CN" }
local KNOWN_REGION = { US = true, KR = true, EU = true, TW = true, CN = true }

function Compat.GetRegion()
  local number = GetCurrentRegion and tonumber(Compat.Plain(GetCurrentRegion()))
  if number and REGION_NAMES[number] then
    return REGION_NAMES[number]
  end
  if GetCurrentRegionName then
    local name = Compat.Plain(GetCurrentRegionName())
    name = type(name) == "string" and string.upper(name) or nil
    if name and KNOWN_REGION[name] then
      return name
    end
  end
  if number then
    return "R" .. tostring(number)
  end
  return "?"
end

function Compat.GetFaction()
  local faction = Compat.Plain(UnitFactionGroup("player"))
  return faction or "Neutral"
end

local function RealmName()
  local realm = GetNormalizedRealmName and Compat.Plain(GetNormalizedRealmName())
  if not realm or realm == "" then
    realm = GetRealmName and Compat.Plain(GetRealmName())
  end
  return (realm and realm ~= "") and realm or "realm"
end

-- The zones whose auction house is neutral (Stranglethorn, Tanaris, Winterspring): no faction one there.
local NEUTRAL_AH_MAPS = { [1434] = true, [1446] = true, [1452] = true }

local function AtNeutralAH()
  if not (C_Map and C_Map.GetBestMapForUnit) then
    return false
  end
  local ok, map = pcall(C_Map.GetBestMapForUnit, "player")
  return ok and NEUTRAL_AH_MAPS[Compat.Plain(map)] == true
end

-- One market per region + ruleset + faction (WoW: Forever has no realms).
-- TBC and Classic Era: one per realm and faction (a Hardcore or Season of Discovery realm is its own).
-- At a neutral auction house (Booty Bay, Gadgetzan, Everlook) the market is the neutral one: its
-- prices are not the faction's. Away from the auction house, the faction's market.
function Compat.GetMarketKey(faction)
  if not faction and ns.ahOpen and AtNeutralAH() then
    faction = "Neutral"
  end
  if Compat.IsLegacyAH() then
    return string.format("%s:%s:%s:%s", Compat.GetRegion(), Compat.GetFlavor(), RealmName(),
      faction or Compat.GetFaction())
  end
  return string.format("%s:%s:%s", Compat.GetRegion(), Compat.GetRuleset(), faction or Compat.GetFaction())
end

-- The same market, other faction (to compare prices across factions).
function Compat.GetOtherFactionMarketKey()
  local other = (Compat.GetFaction() == "Horde") and "Alliance" or "Horde"
  return Compat.GetMarketKey(other)
end

function Compat.GetVersion()
  local version = C_AddOns and C_AddOns.GetAddOnMetadata and C_AddOns.GetAddOnMetadata(ns.ADDON_NAME, "Version")
  if not version or version == "" or version:find("@", 1, true) then
    return "dev"
  end
  return version
end

-- Item info helpers. All return nil while the item is not cached yet.
function Compat.GetItemName(itemID)
  if not (C_Item and C_Item.GetItemInfo) then
    return nil
  end
  local name = C_Item.GetItemInfo(itemID)
  return Compat.Plain(name)
end

-- The icon of an item at once, from the game's own files (GetItemInfoInstant needs no answer from
-- the server). An item the client had not loaded showed a red "?" for a second or two.
function Compat.ItemIcon(itemID)
  local instant = (C_Item and C_Item.GetItemInfoInstant) or GetItemInfoInstant
  if not (itemID and instant) then
    return nil
  end
  local ok, _, _, _, _, icon = pcall(instant, itemID)
  return ok and Compat.Plain(icon) or nil
end

-- True when the game knows the item (its own files: no answer from the server needed). An id the
-- game has no item for, or no way to ask, is false.
function Compat.ItemExists(itemID)
  local instant = (C_Item and C_Item.GetItemInfoInstant) or GetItemInfoInstant
  if not (itemID and instant) then
    return false
  end
  local ok, id = pcall(instant, itemID)
  return ok and Compat.Plain(id) ~= nil
end

-- Name, icon and quality of an item that is not loaded yet: the name seen before (saved), the icon
-- at once, and the item is asked for (its row draws again when it comes).
function Compat.ItemLook(itemID)
  if C_Item and C_Item.RequestLoadItemDataByID and itemID then
    pcall(C_Item.RequestLoadItemDataByID, itemID)
  end
  local name = ns.Search and ns.Search.NameOf(itemID)
  return name or ("item:" .. tostring(itemID)), Compat.ItemIcon(itemID) or 134400, 1
end

-- noLoad = true: do not ask the server for an uncached item (used for big loops).
function Compat.GetItemBasics(itemID, noLoad)
  if not (C_Item and C_Item.GetItemInfo) then
    return nil
  end
  local name, link, quality, _, _, _, _, stackCount, _, icon, sellPrice, classID = C_Item.GetItemInfo(itemID)
  name = Compat.Plain(name)
  if not name then
    if not noLoad and C_Item.RequestLoadItemDataByID then
      C_Item.RequestLoadItemDataByID(itemID)
    end
    return nil
  end
  if ns.Search then
    ns.Search.Remember(itemID, name)
  end
  return {
    name = name,
    link = Compat.Plain(link),
    quality = Compat.Plain(quality) or 1,
    stack = Compat.Plain(stackCount) or 1,
    icon = Compat.Plain(icon),
    vendor = tonumber(Compat.Plain(sellPrice)) or 0,
    classID = Compat.Plain(classID),
  }
end

function Compat.GetVendorPrice(itemID, noLoad)
  local info = Compat.GetItemBasics(itemID, noLoad)
  if info and info.vendor > 0 then
    return info.vendor
  end
  return nil
end

-- The deposit worked out from the vendor price, when the game does not tell it. nil: no vendor price,
-- so nothing to work it out from.
function Compat.EstimateDeposit(itemID, durationIndex, quantity)
  local vendor = Compat.GetVendorPrice(itemID)
  local percent = Compat.DEPOSIT_PERCENT[durationIndex]
  if not (vendor and percent) then
    return nil
  end
  local copper = vendor * (quantity or 1) * percent * (AtNeutralAH() and 5 or 1)
  return math.floor(copper / 100)
end

-- True when we know what a vendor pays for the item (or that it pays nothing), without asking the
-- game: the item is in its cache.
function Compat.KnowsVendorPrice(itemID)
  if C_Item and C_Item.IsItemDataCachedByID then
    return C_Item.IsItemDataCachedByID(itemID) == true
  end
  return true
end

function Compat.InCombat()
  return InCombatLockdown and InCombatLockdown() == true
end

function Compat.PriceSort()
  local order = Enum and Enum.AuctionHouseSortOrder and Enum.AuctionHouseSortOrder.Price or 0
  return { { sortOrder = order, reverseSort = false } }
end

-- petSpecies: battle pets (every pet is the same Pet Cage item, told apart by its species).
function Compat.MakeItemKey(itemID, itemLevel, itemSuffix, petSpecies)
  if ns.AH and ns.AH.MakeItemKey then
    return ns.AH.MakeItemKey(itemID, itemLevel or 0, itemSuffix or 0, petSpecies or 0)
  end
  return { itemID = itemID, itemLevel = itemLevel or 0, itemSuffix = itemSuffix or 0,
    battlePetSpeciesID = petSpecies or 0 }
end

function Compat.SameItemKey(a, b)
  if not a or not b then
    return false
  end
  return a.itemID == b.itemID and (a.itemLevel or 0) == (b.itemLevel or 0) and (a.itemSuffix or 0) == (b.itemSuffix or 0)
    and (a.battlePetSpeciesID or 0) == (b.battlePetSpeciesID or 0)
end

-- The species of a battle pet's item key, or 0.
function Compat.PetSpecies(itemKey)
  return itemKey and tonumber(Compat.Plain(itemKey.battlePetSpeciesID)) or 0
end

---------------------------------------------------------------- price variants
-- One item ID can hold items of different worth, and each keeps its own prices (DB variants):
--   * a random bonus ("of the Owl"): the item key's suffix, a number (TBC, Classic Era: it can be negative);
--   * battle pets: every pet is the same Pet Cage item. Its variant is -(PET_VARIANT + species),
--     negative so it never mixes with a random bonus.
-- 0 = no variant: the plain item ID. WoW: Forever only has random bonuses.

Compat.PET_VARIANT = 100000

-- The variant of an item key (a browse row, a listing, an item in the bags).
function Compat.KeyVariant(itemKey)
  if not itemKey then
    return 0
  end
  local suffix = tonumber(Compat.Plain(itemKey.itemSuffix)) or 0
  if suffix ~= 0 then
    return suffix
  end
  local species = Compat.PetSpecies(itemKey)
  if species > 0 then
    return -(Compat.PET_VARIANT + species)
  end
  return 0
end

-- The variant of an item link: the suffix field, or a battle pet's species.
function Compat.LinkVariant(_, link)
  link = Compat.Plain(link)
  if type(link) ~= "string" then
    return 0
  end
  local species = tonumber(link:match("battlepet:(%d+)"))
  if species and species > 0 then
    return -(Compat.PET_VARIANT + species)
  end
  -- item:itemID:enchant:gem1:gem2:gem3:gem4:suffix:...
  local fields = {}
  for field in (link:match("item:([%-%d:]+)") or ""):gmatch("([^:]*):?") do
    fields[#fields + 1] = field
    if #fields >= 7 then
      break
    end
  end
  return tonumber(fields[7] or "") or 0
end

-- The item key that finds one variant again. level: the saved level of a random bonus (DB lv).
function Compat.VariantItemKey(itemID, variant, level)
  variant = tonumber(variant) or 0
  if variant <= -Compat.PET_VARIANT then
    return Compat.MakeItemKey(itemID, level or 0, 0, -variant - Compat.PET_VARIANT)
  end
  return Compat.MakeItemKey(itemID, level or 0, variant) -- TBC, Classic Era: half the bonuses are negative
end
