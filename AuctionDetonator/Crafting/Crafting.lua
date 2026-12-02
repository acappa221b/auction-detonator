-- AuctionDetonator: crafting. Shows cost, value and profit on the profession window,
-- remembers the recipes you open, and builds a shopping list of reagents in one click.
-- Vendor-sold reagents (thread, vials) get their price when you visit a vendor that sells them.
local _, ns = ...

local Crafting = {}
ns.Crafting = Crafting

local Plain = ns.Compat.Plain
local L = ns.L

local function Recipes()
  return ns.Account.Me().recipes
end

local function VendorBuy()
  AUCTIONDETONATOR_DB.vendorBuy = AUCTIONDETONATOR_DB.vendorBuy or {}
  return AUCTIONDETONATOR_DB.vendorBuy
end

---------------------------------------------------------------- prices

-- Cheapest known way to get one unit: the AH or a vendor.
function Crafting.ReagentPrice(itemID)
  local ah = ns.DB.GetLatest(itemID)
  local vendor = VendorBuy()[itemID]
  if ah and vendor then
    return math.min(ah, vendor)
  end
  return ah or vendor
end

-- recipe = { o = outputID, n = name, qn = qtyMin, qx = qtyMax, r = { {id, qty}, ... } }
function Crafting.Evaluate(recipe)
  local cost, missing = 0, false
  for _, reagent in ipairs(recipe.r or {}) do
    local price = Crafting.ReagentPrice(reagent[1])
    if price then
      cost = cost + price * reagent[2]
    else
      missing = true
    end
  end
  local value
  local outputPrice = recipe.o and ns.DB.GetLatest(recipe.o)
  if outputPrice then
    local made = math.max(1, math.floor(((recipe.qn or 1) + (recipe.qx or recipe.qn or 1)) / 2)) -- rounded down
    value = ns.Pricing.Net(outputPrice * made)
  end
  local profit = value and (value - cost) or nil
  return { cost = cost, value = value, profit = profit, missing = missing }
end

function Crafting.ProfitableRecipes()
  local out = {}
  for recipeID, recipe in pairs(Recipes()) do
    local result = Crafting.Evaluate(recipe)
    if not result.missing and result.profit and result.profit > 0 then
      out[#out + 1] = {
        recipeID = recipeID,
        outputID = recipe.o,
        name = recipe.n,
        cost = result.cost,
        value = result.value,
        profit = result.profit,
      }
    end
  end
  table.sort(out, function(a, b)
    return a.profit > b.profit
  end)
  return out
end

---------------------------------------------------------------- recipe cache

local function IsBasicSlot(slot)
  local types = Enum and Enum.CraftingReagentType
  if types and types.Basic ~= nil and slot.reagentType ~= nil then
    return Plain(slot.reagentType) == types.Basic
  end
  return (Plain(slot.quantityRequired) or 0) > 0
end

-- The profession window that is open now: name and skill level.
function Crafting.OpenProfession()
  if not ns.TSAPI() then
    return nil
  end
  local info = ns.TSAPI().GetChildProfessionInfo and ns.TSAPI().GetChildProfessionInfo()
  local base = ns.TSAPI().GetBaseProfessionInfo and ns.TSAPI().GetBaseProfessionInfo()
  local name = base and Plain(base.professionName) or info and Plain(info.professionName)
  -- The level: from the line that has one. WoW: Forever's child line says 0/0 while the
  -- profession itself has the real level (Tailoring 46/75).
  local skill, maxSkill
  for _, part in ipairs({ info or false, base or false }) do
    local partMax = part and Plain(part.maxSkillLevel)
    if partMax and partMax > 0 and not maxSkill then
      skill, maxSkill = Plain(part.skillLevel) or 0, partMax
    end
  end
  if not name then
    return nil
  end
  -- The open child line can have its own name and levels.
  local child = info and Plain(info.professionID)
  local childName = info and Plain(info.professionName)
  return { name = name, skill = skill, max = maxSkill, child = child,
    childName = childName ~= name and childName or nil }
end

-- What the recipe list tells about skill-ups: the level where the recipe turns grey, and its
-- color now. The color at a known skill narrows where yellow and green start (see Engine/Leveling).
local function ReadLeveling(recipe, recipeID, profession)
  if not (ns.TSAPI().GetRecipeInfo and profession) then
    return
  end
  local info = ns.TSAPI().GetRecipeInfo(recipeID)
  if not info then
    return
  end
  recipe.grey = Plain(info.maxTrivialLevel) or recipe.grey
  recipe.ups = Plain(info.numSkillUps) or recipe.ups or 1
  local learned = Plain(info.learned) ~= false
  if recipe.learned ~= learned then
    Crafting.RecipesChanged() -- learned now: the tooltip's "Used in" says who knows it
  end
  recipe.learned = learned
  -- The skill line of the recipe itself.
  if ns.TSAPI().GetProfessionInfoByRecipeID then
    local own = ns.TSAPI().GetProfessionInfoByRecipeID(recipeID)
    recipe.c = own and Plain(own.professionID) or recipe.c
  end
  recipe.c = recipe.c or profession.child
  -- The profession's name: the open window's only when the recipe is its own. WoW: Forever lists the
  -- recipes of every profession of the character in any profession window (13/11/2026): each one
  -- got the open window's name, so recipes of other professions showed in the level list.
  local own = Crafting.ProfessionOfRecipe(recipeID, recipe)
  local ofOpen = own == nil or own.name == profession.name
  recipe.p = own and own.name or profession.name
  local skill = profession.skill
  local color = Plain(info.relativeDifficulty)
  local sameLine = not (recipe.c and profession.child) or recipe.c == profession.child
  if skill and color and sameLine and ofOpen and ns.Leveling then
    ns.Leveling.Observe(recipe, skill, color) -- the color only means something at the open line's skill
  end
end

function Crafting.CacheRecipe(recipeID, profession)
  if not (ns.TSAPI() and ns.TSAPI().GetRecipeSchematic) then
    return nil
  end
  local ok, schematic = pcall(ns.TSAPI().GetRecipeSchematic, recipeID, false)
  if not ok or type(schematic) ~= "table" then
    return nil
  end
  local reagents = {}
  for _, slot in ipairs(schematic.reagentSlotSchematics or {}) do
    if IsBasicSlot(slot) then
      local first = slot.reagents and slot.reagents[1]
      local itemID = first and Plain(first.itemID)
      local qty = Plain(slot.quantityRequired) or 0
      if itemID and qty > 0 then
        reagents[#reagents + 1] = { itemID, qty }
      end
    end
  end
  local outputID = Plain(schematic.outputItemID)
  if outputID == 0 then
    outputID = nil -- an enchant on an item: nothing to sell, but it still levels the skill
  end
  local recipe = Recipes()[recipeID]
  if not (recipe and recipe.r) then
    Crafting.RecipesChanged() -- a recipe new to the account (the tooltip's "Used in", "Craft cost")
  end
  recipe = recipe or {}
  recipe.o = outputID
  recipe.n = Plain(schematic.name)
  recipe.qn = Plain(schematic.quantityMin) or 1
  recipe.qx = Plain(schematic.quantityMax) or 1
  recipe.r = reagents
  ReadLeveling(recipe, recipeID, profession or Crafting.OpenProfession())
  Recipes()[recipeID] = recipe
  return recipe
end

-- The skill line of a recipe: the game's own table (Data/SkillRanges.lua), else what the profession
-- window said (recipe.c).
local function OwnLine(recipeID, recipe)
  local data = ns.SkillRanges
  local row = data and data.recipes and data.recipes[recipeID]
  return row and row[1] or recipe.c
end

-- Is a recipe of this profession? name; skillLine: the profession's own id; child: the open child
-- line. The game's own table decides when the recipe is there (its skill line): the name the window
-- gave a recipe (recipe.p) was the open window's, also for the recipes of the character's other
-- professions (WoW: Forever lists them all in any profession window), and the open child line can
-- differ from the recipe's line. 13/11/2026: Leatherworking's list was empty (v0.21.32), then every
-- profession showed the others' recipes (v0.21.33). A recipe the table does not have goes by its
-- name (ReadLeveling gives it its own profession's name when the window says its line).
function Crafting.IsOf(recipeID, recipe, name, skillLine, child)
  local data = ns.SkillRanges
  local row = data and data.recipes and data.recipes[recipeID]
  if row and row[1] and (skillLine ~= nil or child ~= nil) then
    return row[1] == skillLine or row[1] == child
  end
  return recipe.p == name
end

-- One of this character's professions, by name: { id, name, rank, max, child }, or nil.
function Crafting.ProfessionByName(name)
  for _, profession in ipairs(ns.Account.Me().professions or {}) do
    if profession.name == name then
      return profession
    end
  end
  return nil
end

-- The profession of this character a recipe belongs to (by its own skill line), or nil.
function Crafting.ProfessionOfRecipe(recipeID, recipe)
  local line = OwnLine(recipeID, recipe)
  if line == nil then
    return nil
  end
  for _, profession in ipairs(ns.Account.Me().professions or {}) do
    if profession.id == line or profession.child == line then
      return profession
    end
  end
  return nil
end

-- Recipes of one profession, for the leveling planner (Crafting.IsOf): by name, the profession's
-- own id (skillLine) and the open child line.
function Crafting.RecipesFor(professionName, child, skillLine)
  local list = {}
  for recipeID, recipe in pairs(Recipes()) do
    if recipe.learned ~= false and Crafting.IsOf(recipeID, recipe, professionName, skillLine, child) then
      list[#list + 1] = { id = recipeID, recipe = recipe }
    end
  end
  return list
end

function Crafting.GetRecipe(recipeID)
  return Recipes()[recipeID]
end

-- A recipe from the game's own table (Data/SkillRanges.lua), any source (trainer, item, drop):
-- { r = reagents, o = item made, qn = how many }, its skill line, or nil.
function Crafting.GameRecipe(recipeID)
  local data = ns.SkillRanges
  local row = data and data.full and data.recipes[recipeID]
  local flat = row and row[8]
  if not (flat and #flat > 0) then
    return nil
  end
  local reagents = {}
  for i = 1, #flat - 1, 2 do
    reagents[#reagents + 1] = { flat[i], flat[i + 1] }
  end
  return { r = reagents, o = (row[5] or 0) > 0 and row[5] or nil, qn = row[6] or 1 }, row[1]
end

---------------------------------------------------------------- indexes (the recipe book, the tooltip)

-- The game table, indexed once (it never changes while the game runs), in one pass:
-- byLine = { skillLine = { recipeID, ... } } (the recipe book), byReagent = { itemID = { recipeID, ... } }
-- (the "Used in" line of the tooltip).
local byLine, byReagent, indexedTable, gameBuilds = nil, nil, nil, 0
function Crafting.GameIndex()
  local data = ns.SkillRanges
  if byLine and indexedTable == data then
    return byLine, byReagent
  end
  byLine, byReagent, indexedTable, gameBuilds = {}, {}, data, gameBuilds + 1
  for recipeID, row in pairs(data and data.recipes or {}) do
    local line = row[1]
    if line then
      local list = byLine[line]
      if not list then
        list = {}
        byLine[line] = list
      end
      list[#list + 1] = recipeID
    end
    local flat = data.full and row[8]
    for i = 1, flat and #flat - 1 or 0, 2 do
      local uses = byReagent[flat[i]]
      if not uses then
        uses = {}
        byReagent[flat[i]] = uses
      end
      uses[#uses + 1] = recipeID
    end
  end
  return byLine, byReagent
end

-- How many times the game table was indexed (the tests: once).
function Crafting.GameIndexBuilds()
  return gameBuilds
end

-- The recipes the profession windows of the account showed: who knows each one, what each one
-- uses and makes. Built at the first question, built again only after a window added a recipe.
local account, accountVersion, accountBuilt, accountBuilds = nil, 0, -1, 0
local usedIn = {}

local function Changed()
  accountVersion = accountVersion + 1
end
Crafting.RecipesChanged = Changed

local function AccountIndex()
  if account and accountBuilt == accountVersion then
    return account
  end
  account = { knowers = {}, byReagent = {}, byOutput = {}, recipes = {} }
  accountBuilt, accountBuilds, usedIn = accountVersion, accountBuilds + 1, {}
  local myKey = ns.Account.MyKey()
  for _, record in ipairs(ns.Account.All()) do
    for recipeID, recipe in pairs(record.recipes or {}) do
      if record.key == myKey or not account.recipes[recipeID] then
        account.recipes[recipeID] = recipe
      end
      if recipe.learned ~= false then
        local who = account.knowers[recipeID]
        if not who then
          who = {}
          account.knowers[recipeID] = who
        end
        -- You first, then the alts.
        table.insert(who, record.key == myKey and 1 or #who + 1, record)
        if recipe.o and recipe.r and #recipe.r > 0 then
          local makers = account.byOutput[recipe.o] or {}
          account.byOutput[recipe.o] = makers
          makers[#makers + 1] = { id = recipeID, recipe = recipe, record = record }
        end
      end
      for _, reagent in ipairs(recipe.r or {}) do
        local uses = account.byReagent[reagent[1]] or {}
        account.byReagent[reagent[1]] = uses
        uses[recipeID] = true
      end
    end
  end
  return account
end

function Crafting.AccountIndexBuilds()
  return accountBuilds
end

-- The recipes that use an item: { { id, who = { records that know it } } }, the ones someone of the
-- account knows first, then by recipe ID. Worked out once per item (until a window adds a recipe).
function Crafting.UsedIn(itemID)
  itemID = tonumber(itemID)
  if not itemID then
    return {}
  end
  local index = AccountIndex()
  local kept = usedIn[itemID]
  if kept then
    return kept
  end
  local _, game = Crafting.GameIndex()
  local ids, seen = {}, {}
  for _, recipeID in ipairs(game[itemID] or {}) do
    seen[recipeID] = true
    ids[#ids + 1] = recipeID
  end
  for recipeID in pairs(index.byReagent[itemID] or {}) do
    if not seen[recipeID] then
      seen[recipeID] = true
      ids[#ids + 1] = recipeID
    end
  end
  local list = {}
  for _, recipeID in ipairs(ids) do
    list[#list + 1] = { id = recipeID, who = index.knowers[recipeID] or {} }
  end
  table.sort(list, function(a, b)
    if (#a.who > 0) ~= (#b.who > 0) then
      return #a.who > 0
    end
    return a.id < b.id
  end)
  usedIn[itemID] = list
  return list
end

-- The name of a recipe of the "Used in" list: what a window showed, else the game's spell name.
function Crafting.RecipeName(recipeID)
  local recipe = AccountIndex().recipes[recipeID]
  return recipe and recipe.n or ns.Leveling.RecipeName(recipeID)
end

-- Who of the account knows a recipe (you first): { record, ... }.
function Crafting.Knowers(recipeID)
  return AccountIndex().knowers[recipeID] or {}
end

-- How many one craft makes: the average of what the game says (2 to 4: 3), rounded down. WoW:
-- Forever makes 3 Heavy Dynamite or Big Bronze Bombs a craft (Classic Era: 1), so the cost of one
-- item is a third of the materials (08/11/2026: a player read it as the cost of the craft).
function Crafting.Made(recipe)
  return math.max(1, math.floor(((recipe.qn or 1) + (recipe.qx or recipe.qn or 1)) / 2))
end

-- The recipes someone of the account knows that make an item: { { id, recipe, record } }.
function Crafting.MadeBy(itemID)
  return AccountIndex().byOutput[tonumber(itemID) or 0] or {}
end

-- Does this character know the recipe? (A recipe is a spell the character learned.)
function Crafting.Knows(recipeID)
  for _, check in ipairs({ IsPlayerSpell or false, IsSpellKnown or false }) do
    if check then
      local ok, known = pcall(check, recipeID)
      if ok and Plain(known) == true then
        return true
      end
    end
  end
  return false
end

-- The recipes this character knows in a profession ({ name, id = skill line, child }), for the
-- crafting queue: the ones the profession window showed (any of its lines: on WoW: Forever the
-- recipe's own line id can differ from the open child line, and that hid every recipe), plus the
-- game's own list for the recipes the character has learned (no need to open the window first).
function Crafting.KnownRecipes(profession)
  local list, seen = {}, {}
  if not profession then
    return list
  end
  for recipeID, recipe in pairs(Recipes()) do
    local mine = Crafting.IsOf(recipeID, recipe, profession.name, profession.id, profession.child)
    if mine and recipe.learned ~= false then
      seen[recipeID] = true
      list[#list + 1] = { id = recipeID, recipe = recipe }
    end
  end
  local data = ns.SkillRanges
  local line = ns.Leveling.LineOf(profession.id, profession.child)
  if line and data and data.full then
    for recipeID, row in pairs(data.recipes) do
      if row[1] == line and not seen[recipeID] and Crafting.Knows(recipeID) then
        local recipe = Crafting.GameRecipe(recipeID)
        if recipe then
          seen[recipeID] = true
          list[#list + 1] = { id = recipeID, recipe = recipe }
        end
      end
    end
  end
  table.sort(list, function(a, b)
    return a.id < b.id
  end)
  return list
end

-- Makes (or refills) the list "Craft: <name>" with reagents for `crafts` crafts.
function Crafting.BuildList(recipeID, crafts)
  local recipe = Recipes()[recipeID] or Crafting.CacheRecipe(recipeID)
  if not recipe then
    return nil
  end
  crafts = math.max(1, crafts or 1)
  local name = string.format(L["CRAFT_LIST_NAME"], recipe.n or tostring(recipeID))
  ns.Lists.Delete(name)
  ns.Lists.Create(name)
  for _, reagent in ipairs(recipe.r) do
    if not VendorBuy()[reagent[1]] or ns.DB.GetLatest(reagent[1]) then
      ns.Lists.Add(name, reagent[1], reagent[2] * crafts)
    end
  end
  return name
end

---------------------------------------------------------------- merchant prices

-- Vendor prices of reagents: Data/Vendors.lua reads every vendor you open (vendorBuy).

---------------------------------------------------------------- profession window

-- Nothing of ours goes inside the profession window: our panel docks next to it (UI/CraftPanel.lua).
-- A recipe you pick there is remembered, with its reagents.
local function OnRecipeSelected(_, recipeInfo)
  local recipeID = recipeInfo and Plain(recipeInfo.recipeID)
  if recipeID and ns.enabled then
    Crafting.CacheRecipe(recipeID)
    ns.Events.Fire("CraftRecipePicked", recipeID)
  end
end

if EventRegistry and EventRegistry.RegisterCallback then
  EventRegistry:RegisterCallback("ProfessionsRecipeListMixin.Event.OnRecipeSelected", OnRecipeSelected, Crafting)
end

local function AllRecipeIDs()
  local getter = ns.TSAPI().GetAllRecipeIDs or ns.TSAPI().GetFilteredRecipeIDs
  if not getter then
    return nil
  end
  local ok, ids = pcall(getter)
  return ok and type(ids) == "table" and ids or nil
end

-- Every time the profession window updates: remember every learned recipe, the skill level,
-- and what each recipe's color says about its skill-up range.
ns.Events.OnGame("TRADE_SKILL_LIST_UPDATE", function()
  if not (ns.enabled and ns.TSAPI() and ns.TSAPI().GetRecipeInfo) then
    return
  end
  local api = ns.TSAPI()
  if (api.IsTradeSkillLinked and api.IsTradeSkillLinked()) or (api.IsTradeSkillGuild and api.IsTradeSkillGuild()) then
    return
  end
  local profession = Crafting.OpenProfession()
  if profession then
    for _, known in ipairs(ns.Account.Me().professions or {}) do
      if known.name == profession.name then
        if (profession.max or 0) > 0 then -- never a 0/0 over a known level
          known.rank = profession.skill or known.rank
          known.max = profession.max
        end
        known.child, known.childName = profession.child, profession.childName
      end
    end
  end
  local ids = AllRecipeIDs()
  if not ids then
    return
  end
  local done = 0
  for _, recipeID in ipairs(ids) do
    local info = ns.TSAPI().GetRecipeInfo(recipeID)
    if info and Plain(info.learned) then
      local recipe = Recipes()[recipeID]
      if recipe and recipe.r then
        ReadLeveling(recipe, recipeID, profession)
      else
        Crafting.CacheRecipe(recipeID, profession)
      end
      done = done + 1
      if done >= 400 then
        break -- keep the frame fast; the rest comes with the next update
      end
    end
  end
end)

