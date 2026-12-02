-- Auction Detonator: disenchanting. Lists the items in your bags that can be disenchanted (bound ones
-- too), with what disenchanting gives against what the auction house or a vendor pays. The Goblin
-- Workshop (Crafting/Workshop.lua) has the button that disenchants them, one click each (the game
-- only lets a click cast a spell on an item).
-- Every disenchant is written in the account's disenchant book (Data/DisenchantLog.lua), the ones
-- you do by hand too: the item is found by what left your bags, the materials by the loot window.
local _, ns = ...

local Destroy = {}
ns.Destroy = Destroy

local Plain = ns.Compat.Plain

Destroy.SPELL = 13262 -- Disenchant
Destroy.LOOT_WINDOW = 10 -- seconds between the cast and the loot window
Destroy.GONE_WINDOW = 5  -- seconds after the loot window for the item to leave the bags

local state = { cast = nil, pending = nil }

local function Now()
  return GetTime and GetTime() or 0
end

local function Ignored()
  local store = ns.Account.Store()
  store.disenchantIgnore = store.disenchantIgnore or {}
  return store.disenchantIgnore
end

function Destroy.SpellName()
  if C_Spell and C_Spell.GetSpellName then
    return Plain(C_Spell.GetSpellName(Destroy.SPELL))
  end
  return GetSpellInfo and Plain((GetSpellInfo(Destroy.SPELL))) or nil
end

function Destroy.Known()
  if IsPlayerSpell then
    return Plain(IsPlayerSpell(Destroy.SPELL)) == true
  end
  if IsSpellKnown then
    return Plain(IsSpellKnown(Destroy.SPELL)) == true
  end
  return false
end

-- Units of every item in the bags: { [itemID] = count }.
local function BagCounts()
  local counts = {}
  if not (C_Container and C_Container.GetContainerNumSlots) then
    return counts
  end
  for _, bag in ipairs(ns.Bags.CarriedIDs()) do
    for slot = 1, Plain(C_Container.GetContainerNumSlots(bag)) or 0 do
      local info = C_Container.GetContainerItemInfo(bag, slot)
      local itemID = info and Plain(info.itemID)
      if itemID then
        counts[itemID] = (counts[itemID] or 0) + (Plain(info.stackCount) or 1)
      end
    end
  end
  return counts
end

-- What pays the most for an item: the same verdict as the tooltip (Engine/Verdict.lua). Nothing is
-- worked out in combat: there the last verdict of the item is used (or none).
local lastVerdict = {}
local function VerdictOf(itemID, count, bound)
  local key = itemID .. ":" .. count .. ":" .. tostring(bound)
  if ns.Compat.InCombat() or not (ns.Verdict and ns.Verdict.For) then
    return lastVerdict[key]
  end
  local verdict = ns.Verdict.For(itemID, count, bound)
  lastVerdict[key] = verdict
  return verdict
end

-- Items you can disenchant now, best gain first:
-- { itemID, link, name, icon, quality, bag, slot, count, deValue, ahValue, vendor, bound,
--   better = "de" | "ah" | "vendor", keep, keepFor, tie, tieWith }
-- better comes from the verdict (a bound item is never "ah"; ahValue is the verdict's auction value,
-- net, nil when it never sold or is bound). keep: the crafting queue uses the item (keepFor = { need });
-- better is then the next best. tie: the best two are about the same (tieWith: the other one).
-- Without a verdict: "de".
-- An item that needs more Enchanting skill than you have (TBC) is left out.
function Destroy.Candidates()
  local list = {}
  if not (C_Container and C_Container.GetContainerNumSlots and ns.Disenchant) then
    return list
  end
  local ignored = Ignored()
  local mySkill = ns.Disenchant.EnchantingRank and ns.Disenchant.EnchantingRank()
  for _, bag in ipairs(ns.Bags.CarriedIDs()) do
    for slot = 1, Plain(C_Container.GetContainerNumSlots(bag)) or 0 do
      local info = C_Container.GetContainerItemInfo(bag, slot)
      local itemID = info and Plain(info.itemID)
      local mats, needs
      if itemID and not ignored[itemID] then
        mats, needs = ns.Disenchant.Materials(itemID)
      end
      if mats and not (needs and mySkill and mySkill < needs) then
        local basics = ns.Compat.GetItemBasics(itemID)
        local count = Plain(info.stackCount) or 1
        local bound = Plain(info.isBound) == true
        local deValue = ns.Disenchant.Value(itemID)
        local verdict = VerdictOf(itemID, count, bound)
        local ah = verdict and verdict.optionsByKind and verdict.optionsByKind.ah
        local better = "de"
        if verdict and verdict.best == "keep" then
          better = verdict.options and verdict.options[1] and verdict.options[1].kind or "de"
        elseif verdict then
          better = verdict.best
        end
        list[#list + 1] = { itemID = itemID, link = Plain(info.hyperlink), name = basics and basics.name or "?",
          icon = Plain(info.iconFileID) or (basics and basics.icon), bag = bag, slot = slot,
          quality = Plain(info.quality) or (basics and basics.quality),
          count = count, deValue = deValue, ahValue = ah and ah.value or nil,
          vendor = ns.Compat.GetVendorPrice(itemID), better = better, bound = bound,
          keep = verdict ~= nil and verdict.best == "keep", keepFor = verdict and verdict.keepFor or nil,
          tie = verdict ~= nil and verdict.tie == true, tieWith = verdict and verdict.tie and verdict.second or nil }
      end
    end
  end
  table.sort(list, function(a, b)
    if (a.better == "de") ~= (b.better == "de") then
      return a.better == "de"
    end
    return (a.deValue or 0) > (b.deValue or 0)
  end)
  return list
end

function Destroy.Ignore(itemID)
  Ignored()[itemID] = true
  ns.Events.Fire("DestroyChanged")
end

function Destroy.ClearIgnored()
  local store = ns.Account.Store()
  store.disenchantIgnore = {}
  ns.Events.Fire("DestroyChanged")
end

-- Is this candidate still in its bag slot?
function Destroy.StillThere(candidate)
  local info = candidate and C_Container and C_Container.GetContainerItemInfo(candidate.bag, candidate.slot)
  return info ~= nil and Plain(info.itemID) == candidate.itemID
end

-- The Workshop button cast Disenchant on this candidate: the loot goes in the book.
function Destroy.NoteCast(candidate)
  state.cast = { target = candidate, at = Now(), counts = BagCounts() }
end

---------------------------------------------------------------- the disenchant book

-- Which disenchantable item left the bags since the snapshot.
local function GoneItem(before)
  local now = BagCounts()
  for itemID, count in pairs(before or {}) do
    if (now[itemID] or 0) < count and ns.Disenchant.Materials(itemID) then
      return itemID
    end
  end
  return nil
end

-- The item being disenchanted: the game locks it in its slot until the cast is over.
local function LockedItem()
  if not (C_Container and C_Container.GetContainerNumSlots) then
    return nil
  end
  for _, bag in ipairs(ns.Bags.CarriedIDs()) do
    for slot = 1, Plain(C_Container.GetContainerNumSlots(bag)) or 0 do
      local info = C_Container.GetContainerItemInfo(bag, slot)
      local itemID = info and Plain(info.itemID)
      if itemID and Plain(info.isLocked) == true and ns.Disenchant.Materials(itemID) then
        return itemID, Plain(info.hyperlink)
      end
    end
  end
  return nil
end

-- The loot window after a disenchant: write it in the book. The item is the one that left the bags,
-- or the one still locked by the cast; when the bags have not changed yet (the game removes it a
-- moment later), the next bag update writes it (Destroy.GONE_WINDOW).
function Destroy.ReadLoot(now)
  local cast = state.cast
  if not cast then
    return nil
  end
  state.cast = nil
  if not (GetNumLootItems and GetLootSlotLink) then
    return nil
  end
  local mats = {}
  for slot = 1, Plain(GetNumLootItems()) or 0 do
    local link = Plain(GetLootSlotLink(slot))
    local itemID = link and tonumber(link:match("item:(%d+)"))
    if itemID then
      local _, name, quantity = GetLootSlotInfo(slot)
      mats[#mats + 1] = { itemID = itemID, qty = tonumber(Plain(quantity)) or 1, name = Plain(name) }
    end
  end
  if #mats == 0 then
    return nil
  end
  local itemID, link = GoneItem(cast.counts), nil
  if not itemID then
    itemID, link = LockedItem()
  end
  itemID = itemID or (cast.target and cast.target.itemID)
  if not itemID then
    state.pending = { mats = mats, counts = cast.counts, at = Now(), now = now }
    return nil
  end
  link = link or (cast.target and cast.target.itemID == itemID and cast.target.link or nil)
  return ns.DisenchantLog.Record(itemID, link, mats, now)
end

-- A disenchant read with its item not gone yet: the bags changed, the item is the one that left.
function Destroy.ReadPending()
  local pending = state.pending
  if not pending then
    return nil
  end
  if Now() - pending.at > Destroy.GONE_WINDOW then
    state.pending = nil
    return nil
  end
  local itemID = GoneItem(pending.counts)
  if not itemID then
    return nil
  end
  state.pending = nil
  return ns.DisenchantLog.Record(itemID, nil, pending.mats, pending.now)
end

-- The Goblin Workshop's disenchants: the materials go to the bags by themselves (the loot window
-- waited for a click on each, with the game's auto loot off).
function Destroy.TakeLoot()
  if not (GetNumLootItems and LootSlot) then
    return
  end
  for slot = Plain(GetNumLootItems()) or 0, 1, -1 do
    LootSlot(slot)
  end
end

-- Disenchant cast by hand (the spell, then a click on an item): the same book. A cast left from
-- before (cancelled by moving, interrupted) never blocks the next one: before, it stayed and every
-- disenchant by hand after it was lost.
ns.Events.OnGame("UNIT_SPELLCAST_SENT", function(_, unit, _, _, spellID)
  if unit == "player" and Plain(spellID) == Destroy.SPELL
    and not (state.cast and Now() - state.cast.at <= Destroy.LOOT_WINDOW) then
    state.cast = { at = Now(), counts = BagCounts() }
  end
end)

local function CastEnded(_, unit, _, spellID)
  if unit == "player" and Plain(spellID) == Destroy.SPELL then
    state.cast = nil
  end
end
ns.Events.OnGame("UNIT_SPELLCAST_FAILED", CastEnded)
ns.Events.OnGame("UNIT_SPELLCAST_INTERRUPTED", CastEnded)

ns.Events.OnGame("LOOT_OPENED", function()
  local cast = state.cast
  if ns.enabled and cast and Now() - cast.at <= Destroy.LOOT_WINDOW then
    Destroy.ReadLoot()
    if cast.target then
      Destroy.TakeLoot()
    end
  end
end)

ns.Events.OnGame("BAG_UPDATE_DELAYED", function()
  if ns.enabled and state.pending then
    Destroy.ReadPending()
  end
end)

