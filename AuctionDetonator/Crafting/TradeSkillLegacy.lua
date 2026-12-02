-- AuctionDetonator: the old profession window (TBC Anniversary, Classic Era), dressed as C_TradeSkillUI.
--
-- WoW: Forever has C_TradeSkillUI; TBC and Classic Era have the old API: the trade skill window
-- (GetTradeSkillInfo and friends) and, for Enchanting, the craft window (GetCraftInfo and friends).
-- This file answers the C_TradeSkillUI calls the addon makes (Crafting.lua, Cooldowns.lua,
-- Leveling.lua, UI/CraftPanel.lua) with the old API, and sends the same events, so the Professions
-- tab (Level up and Profit) and the panel next to the profession window work unchanged.
-- A recipe is its spell ID, as on WoW: Forever: from the recipe link, else the item it makes or its
-- name, matched against the game's own recipe table (Data/SkillRangesEra.lua, SkillRangesTBC.lua).
-- ns.TSAPI() is the one door: C_TradeSkillUI when the game has it, else this file.
local _, ns = ...

local Legacy = {}
ns.TradeSkillLegacy = Legacy

function ns.TSAPI()
  if C_TradeSkillUI and C_TradeSkillUI.GetRecipeSchematic then
    return C_TradeSkillUI
  end
  if GetNumTradeSkills or GetNumCrafts then
    return Legacy
  end
  return C_TradeSkillUI
end

local window = nil -- "trade" | "craft": the old window open now
local index = {}   -- recipe spell ID -> { kind, i }
local order = {}   -- recipe spell IDs in the window's order

local function Plain(v)
  return ns.Compat.Plain(v)
end

local function SpellFromLink(link)
  local id = type(link) == "string" and (link:match("enchant:(%d+)") or link:match("spell:(%d+)"))
  return id and tonumber(id) or nil
end

local function ItemFromLink(link)
  local id = type(link) == "string" and link:match("item:(%d+)")
  return id and tonumber(id) or nil
end

local function SpellName(spellID)
  if C_Spell and C_Spell.GetSpellName then
    return C_Spell.GetSpellName(spellID)
  end
  if GetSpellInfo then
    return (GetSpellInfo(spellID))
  end
  return nil
end

---------------------------------------------------------------- what the open window shows

-- The skill line of the open window: name, rank, max.
local function Line()
  if window == "craft" and GetCraftDisplaySkillLine then
    return GetCraftDisplaySkillLine()
  end
  if GetTradeSkillLine then
    return GetTradeSkillLine()
  end
  return nil
end

local function Count()
  if window == "craft" then
    return GetNumCrafts and (Plain(GetNumCrafts()) or 0) or 0
  end
  return GetNumTradeSkills and (Plain(GetNumTradeSkills()) or 0) or 0
end

-- name, difficulty ("optimal", "medium", "easy", "trivial", "header"), how many the bags allow.
local function Info(i)
  if window == "craft" then
    local name, _, kind, available = GetCraftInfo(i)
    return name, kind, available
  end
  local name, kind, available = GetTradeSkillInfo(i)
  return name, kind, available
end

local function RecipeLink(i)
  if window == "craft" then
    return (GetCraftRecipeLink and GetCraftRecipeLink(i)) or (GetCraftItemLink and GetCraftItemLink(i))
  end
  return GetTradeSkillRecipeLink and GetTradeSkillRecipeLink(i)
end

local function ItemLink(i)
  if window == "craft" then
    return GetCraftItemLink and GetCraftItemLink(i)
  end
  return GetTradeSkillItemLink and GetTradeSkillItemLink(i)
end

-- The game's recipe table, by what a recipe makes and by its name (filled on first use).
local byItem, byName = nil, nil
local function Lookups()
  if byItem then
    return
  end
  byItem, byName = {}, {}
  local data = ns.SkillRanges
  for spellID, row in pairs(data and data.recipes or {}) do
    local made = row[5]
    if made and made > 0 then
      byItem[made] = byItem[made] or spellID
    end
  end
end

local function ByName(name)
  if not name then
    return nil
  end
  Lookups()
  if byName[name] ~= nil then
    return byName[name] or nil
  end
  for spellID in pairs(ns.SkillRanges and ns.SkillRanges.recipes or {}) do
    local n = SpellName(spellID)
    if n then
      byName[n] = byName[n] or spellID
    end
  end
  byName[name] = byName[name] or false
  return byName[name] or nil
end

-- The recipe's spell ID: its link, else what it makes, else its name.
local function SpellOf(i, name)
  local spellID = SpellFromLink(RecipeLink(i))
  if spellID then
    return spellID
  end
  local made = ItemFromLink(ItemLink(i))
  if made then
    Lookups()
    if byItem[made] then
      return byItem[made]
    end
  end
  return ByName(name)
end

-- Reads the open window again: every recipe and where it is.
local function Rebuild()
  index, order = {}, {}
  for i = 1, Count() do
    local name, kind = Info(i)
    if name and kind ~= "header" and kind ~= "subheader" then
      local spellID = SpellOf(i, name)
      if spellID and not index[spellID] then
        index[spellID] = { i = i, kind = kind, name = name }
        order[#order + 1] = spellID
      end
    end
  end
end

---------------------------------------------------------------- C_TradeSkillUI, as the addon uses it

local DIFFICULTY = { optimal = 0, medium = 1, easy = 2, trivial = 3 }

local function LineID()
  -- The skill line: the game table's line of the first recipe of the window.
  local data = ns.SkillRanges
  for _, spellID in ipairs(order) do
    local row = data and data.recipes[spellID]
    if row then
      return row[1]
    end
  end
  return nil
end

function Legacy.GetBaseProfessionInfo()
  if not window then
    return nil
  end
  local name, rank, maxRank = Line()
  if not name or name == "UNKNOWN" then
    return nil
  end
  return { professionName = name, skillLevel = tonumber(rank) or 0, maxSkillLevel = tonumber(maxRank) or 0,
    professionID = LineID() }
end
Legacy.GetChildProfessionInfo = Legacy.GetBaseProfessionInfo

function Legacy.GetAllRecipeIDs()
  return window and order or {}
end
Legacy.GetFilteredRecipeIDs = Legacy.GetAllRecipeIDs

function Legacy.GetRecipeInfo(recipeID)
  local at = index[recipeID]
  if not at then
    return nil
  end
  local row = ns.SkillRanges and ns.SkillRanges.recipes[recipeID]
  return { recipeID = recipeID, name = at.name, learned = true, relativeDifficulty = DIFFICULTY[at.kind],
    maxTrivialLevel = row and row[3] or nil, numSkillUps = row and row[4] or 1 }
end

function Legacy.GetProfessionInfoByRecipeID(recipeID)
  local row = ns.SkillRanges and ns.SkillRanges.recipes[recipeID]
  return row and { professionID = row[1] } or nil
end

-- Reagents and what it makes: from the open window, else from the game's recipe table.
function Legacy.GetRecipeSchematic(recipeID)
  local at = index[recipeID]
  local slots = {}
  local made, low, high
  if at and window then
    local i = at.i
    local reagents = window == "craft" and GetCraftNumReagents and GetCraftNumReagents(i)
      or GetTradeSkillNumReagents and GetTradeSkillNumReagents(i) or 0
    for r = 1, tonumber(reagents) or 0 do
      local _, _, count = (window == "craft" and GetCraftReagentInfo or GetTradeSkillReagentInfo)(i, r)
      local link = (window == "craft" and GetCraftReagentItemLink or GetTradeSkillReagentItemLink)(i, r)
      local itemID = ItemFromLink(link)
      if itemID and (tonumber(count) or 0) > 0 then
        slots[#slots + 1] = { reagentType = 1, quantityRequired = tonumber(count), reagents = { { itemID = itemID } } }
      end
    end
    made = ItemFromLink(ItemLink(i))
    if window == "trade" and GetTradeSkillNumMade then
      low, high = GetTradeSkillNumMade(i)
    end
  end
  local row = ns.SkillRanges and ns.SkillRanges.recipes[recipeID]
  if #slots == 0 and row and row[8] then
    for k = 1, #row[8] - 1, 2 do
      slots[#slots + 1] = { reagentType = 1, quantityRequired = row[8][k + 1], reagents = { { itemID = row[8][k] } } }
    end
  end
  if not made and row and (row[5] or 0) > 0 then
    made = row[5]
  end
  if not (at or row) then
    return nil
  end
  return { recipeID = recipeID, name = (at and at.name) or SpellName(recipeID), outputItemID = made or 0,
    quantityMin = tonumber(low) or (row and row[6]) or 1, quantityMax = tonumber(high) or tonumber(low) or (row and row[6]) or 1,
    reagentSlotSchematics = slots }
end

-- MUST run from a click: makes `n` (Enchanting: one at a time, the old craft window has no count).
function Legacy.CraftRecipe(recipeID, n)
  local at = index[recipeID]
  if not (at and window) then
    error("the recipe is not in the open profession window")
  end
  if window == "craft" then
    DoCraft(at.i)
  else
    DoTradeSkill(at.i, math.max(1, n or 1))
  end
end

-- Seconds left on a recipe's cooldown (a transmute, Mooncloth), or nil.
function Legacy.GetRecipeCooldown(recipeID)
  local at = index[recipeID]
  if at and window == "trade" and GetTradeSkillCooldown then
    return GetTradeSkillCooldown(at.i)
  end
  return nil
end

---------------------------------------------------------------- events

-- The old windows' events become the ones the addon listens to (TRADE_SKILL_SHOW, _LIST_UPDATE, _CLOSE).
local sending = false -- our own TRADE_SKILL_SHOW / _CLOSE, sent for the craft window

local function Send(event)
  sending = true
  ns.Events.FireGame(event)
  sending = false
end

local function Opened(kind)
  if ns.TSAPI() ~= Legacy then
    return
  end
  window = kind
  Rebuild()
  Send("TRADE_SKILL_SHOW")
  Send("TRADE_SKILL_LIST_UPDATE")
end

local function Updated(kind)
  if ns.TSAPI() ~= Legacy or (window and window ~= kind) then
    return
  end
  window = kind
  Rebuild()
  Send("TRADE_SKILL_LIST_UPDATE")
end

local function Closed(kind)
  if ns.TSAPI() ~= Legacy or window ~= kind then
    return
  end
  window = nil
  index, order = {}, {}
  Send("TRADE_SKILL_CLOSE")
end

-- The trade skill window's own events carry the same names as the ones we send: only the craft
-- window (Enchanting) needs its events turned into ours; the trade skill window gets read again.
ns.Events.OnGame("TRADE_SKILL_SHOW", function()
  if ns.TSAPI() == Legacy and not sending then
    window = "trade"
    Rebuild()
    Send("TRADE_SKILL_LIST_UPDATE")
  end
end)
ns.Events.OnGame("TRADE_SKILL_UPDATE", function()
  if not sending then
    Updated("trade")
  end
end)
ns.Events.OnGame("TRADE_SKILL_CLOSE", function()
  if ns.TSAPI() == Legacy and not sending and window == "trade" then
    window = nil
    index, order = {}, {}
  end
end)
ns.Events.OnGame("CRAFT_SHOW", function()
  Opened("craft")
end)
ns.Events.OnGame("CRAFT_UPDATE", function()
  Updated("craft")
end)
ns.Events.OnGame("CRAFT_CLOSE", function()
  Closed("craft")
end)

-- The recipe selected in the open window, as a spell ID (the old window has no click event).
function Legacy.GetSelectedRecipeID()
  local selected
  if window == "craft" and GetCraftSelectionIndex then
    selected = Plain(GetCraftSelectionIndex())
  elseif window == "trade" and GetTradeSkillSelectionIndex then
    selected = Plain(GetTradeSkillSelectionIndex())
  end
  if not selected or selected <= 0 then
    return nil
  end
  for _, spellID in ipairs(order) do
    if index[spellID].i == selected then
      return spellID
    end
  end
  return nil
end

-- A click on a recipe of the old window: the game's own function picks it; we only look after it
-- (hooksecurefunc, nothing of the game changed) and send the same event as WoW: Forever.
local hooked = {}
local function Picked()
  local recipeID = Legacy.GetSelectedRecipeID()
  if recipeID and ns.enabled then
    ns.Events.Fire("CraftRecipePicked", recipeID)
  end
end
local function HookSelection()
  for _, name in ipairs({ "TradeSkillFrame_SetSelection", "CraftFrame_SetSelection" }) do
    if not hooked[name] and type(_G[name]) == "function" and hooksecurefunc then
      hooksecurefunc(name, Picked)
      hooked[name] = true
    end
  end
end
-- Also on the updates: the game's window code can load after the first SHOW.
for _, event in ipairs({ "TRADE_SKILL_SHOW", "CRAFT_SHOW", "TRADE_SKILL_UPDATE", "CRAFT_UPDATE" }) do
  ns.Events.OnGame(event, HookSelection)
end

-- The open window (for the panel next to it).
function Legacy.WindowFrame()
  if window == "craft" then
    return CraftFrame
  end
  return TradeSkillFrame
end
