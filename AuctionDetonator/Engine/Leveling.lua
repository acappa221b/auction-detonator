-- AuctionDetonator: profession leveling planner. "I have 5g: how far can I level Blacksmithing,
-- and what do I buy?"
--
-- Skill-ups (1.12 rules): a recipe is orange until "yellow", then the chance to gain a point
-- falls in a line until "grey", where it is 0:
--     chance = (grey - skill) / (grey - yellow)
-- Yellow and grey come from the game's own SkillLineAbility table (Data/SkillRanges.lua, built by
-- tools/gen-skill-ranges.py). For a recipe missing there (a newer build), they are estimated from
-- what the profession window says (grey = maxTrivialLevel, and the colors seen at known skills).
--
-- The plan is greedy: at each step it crafts the recipe with the lowest cost per expected point,
-- using what you already own first (bags and bank) and what earlier crafts made, until the budget
-- or the max skill is reached.
--
-- Recipes: the ones you know (read from your profession window), plus every trainer recipe of the
-- profession from the game table (what it makes and needs), so the route works before you ever
-- open the window. The game table does not say the level a trainer teaches a recipe at: a trainer
-- recipe is planned from the level a trainer showed (TrainerLevel, read when you open a trainer),
-- else from its yellow level (LEARN_GAP 0). Ten levels before yellow showed recipes you cannot learn
-- yet: the Aquadynamic Fish Attractor at 145, taught at 150 (10/11/2026).
local _, ns = ...

local Leveling = {}
ns.Leveling = Leveling

Leveling.GAP = 10
Leveling.MAX_CRAFTS = 2000
Leveling.LEARN_GAP = 0
-- Close to grey a craft gives almost nothing: under MIN_UPS expected points it is no step of a
-- route (without a budget the route would craft it hundreds of times for the last point).
Leveling.MIN_UPS = 0.05
-- "Sell what you craft": a crafted item counts for what it really SOLD for (minus the auction
-- house cut), for at most SELL_DAYS days of what the market buys of it.
Leveling.SELL_DAYS = 3
-- A market with this many items had a full scan: a reagent missing from it is not sold there.
Leveling.SCANNED_MARKET = 100
local SOURCE_TRAINER, SOURCE_AUTO, SOURCE_ITEM = 0, 1, 2
-- Gathering skills only rise by gathering. Fishing too.
Leveling.EXCLUDED = { [356] = true, [182] = true, [393] = true }

local ORANGE, YELLOW, GREEN = 0, 1, 2

-- How many times a route may craft a recipe: nil = no limit; a recipe with a cooldown (a daily
-- research, a transmute: SkillRanges.cooldown, when the data has it) once, or its charges; 0 while it is
-- on cooldown now (the game says so).
function Leveling.CraftLimit(recipeID)
  local data = ns.SkillRanges and ns.SkillRanges.cooldown
  local hasCooldown = data and data[recipeID] or false
  if ns.TSAPI() and ns.TSAPI().GetRecipeCooldown then
    local ok, left, _, charges, maxCharges = pcall(ns.TSAPI().GetRecipeCooldown, recipeID)
    if ok then
      left, charges, maxCharges = ns.Compat.Plain(left), ns.Compat.Plain(charges), ns.Compat.Plain(maxCharges)
      if (tonumber(maxCharges) or 0) > 0 then
        return tonumber(charges) or 0
      end
      if (tonumber(left) or 0) > 0 then
        return 0
      end
    end
  end
  return hasCooldown and 1 or nil
end

-- What selling `qty` more of a crafted item gives back (copper), when `already` of it are sold by
-- the route: its sold price (2 days of history at least), for what the market buys in SELL_DAYS.
-- 0 when it does not sell, or its price is not one price (gear of many item levels).
function Leveling.ResaleCredit(itemID, qty, already)
  if not itemID or ns.DB.HasVariants(itemID) then
    return 0, 0
  end
  local value, days = ns.DB.GetMarketValue(itemID)
  local perDay = ns.DB.SalesPerDay(itemID)
  if not (value and value > 0 and (days or 0) >= 2 and perDay and perDay > 0) then
    return 0, 0
  end
  local room = math.floor(perDay * Leveling.SELL_DAYS) - (already or 0)
  local units = math.max(0, math.min(qty, room))
  return ns.Pricing.Net(value) * units, units
end

-- Narrows the yellow and green levels with a color seen at a known skill.
function Leveling.Observe(recipe, skill, color)
  if color == ORANGE then
    recipe.yLo = math.max(recipe.yLo or 0, skill + 1)
  elseif color == YELLOW then
    recipe.yHi = math.min(recipe.yHi or math.huge, skill)
    recipe.gLo = math.max(recipe.gLo or 0, skill + 1)
  elseif color == GREEN then
    recipe.gHi = math.min(recipe.gHi or math.huge, skill)
    recipe.yHi = math.min(recipe.yHi or math.huge, skill)
  end
end

local function Clamp(value, low, high)
  if low and value < low then
    value = low
  end
  if high and value > high then
    value = high
  end
  return value
end

-- Exact levels from the game table, when the recipe is there: yellow, green, grey, skill-ups.
function Leveling.GameRange(recipeID)
  local data = ns.SkillRanges and ns.SkillRanges.recipes[recipeID]
  if not data then
    return nil
  end
  local yellow, grey = data[2], data[3]
  return yellow, math.floor((yellow + grey) / 2), grey, data[4] or 1
end

-- Yellow, green and grey levels of a recipe: from the game table, or estimated.
function Leveling.Thresholds(recipe, recipeID)
  local yellow, green, grey = Leveling.GameRange(recipeID or recipe.id)
  if yellow then
    return yellow, green, grey
  end
  grey = recipe.grey
  if not grey or grey <= 0 then
    return nil
  end
  green = Clamp(grey - Leveling.GAP, recipe.gLo, recipe.gHi)
  yellow = Clamp(grey - 2 * Leveling.GAP, recipe.yLo, recipe.yHi)
  green = math.min(green, grey - 1)
  yellow = math.max(1, math.min(yellow, green))
  return yellow, green, grey
end

-- Points expected from one craft at this skill.
function Leveling.ExpectedUps(recipe, skill, recipeID)
  local yellow, _, grey = Leveling.Thresholds(recipe, recipeID)
  if not yellow or skill >= grey then
    return 0
  end
  if skill < yellow then
    local _, _, _, ups = Leveling.GameRange(recipeID or recipe.id)
    return ups or (recipe.ups and recipe.ups > 0 and recipe.ups) or 1
  end
  return (grey - skill) / math.max(grey - yellow, 1)
end

-- Price of one unit, and where to buy it: "ah" or "vendor". nil when no price is known.
-- A reagent the auction house never had (the market was scanned) is a vendor reagent: thread,
-- vials, dyes, flux. Its price comes from the game's item table.
-- Third value: true when the auction house price came from someone else (guild sync, a shared
-- string, the community): it is shown, but never a limit for buying by itself (Trade/ShoppingRun).
function Leveling.UnitPrice(itemID)
  local ah, _, _, imported = ns.DB.GetLatest(itemID)
  local store = AUCTIONDETONATOR_DB.vendorBuy or {}
  local vendor = store[itemID]
  if vendor and (not ah or vendor <= ah) then
    return vendor, "vendor"
  end
  if ah then
    return ah, "ah", imported == true
  end
  local game = ns.SkillRanges and ns.SkillRanges.buy and ns.SkillRanges.buy[itemID]
  if game and ns.DB.CountItems() >= Leveling.SCANNED_MARKET then
    return game, "vendor"
  end
  return nil
end

-- The name of a recipe: from the profession window, or the spell name from the game.
function Leveling.RecipeName(recipeID)
  local recipe = ns.Crafting.GetRecipe(recipeID)
  if recipe and recipe.n then
    return recipe.n
  end
  local name
  if C_Spell and C_Spell.GetSpellName then
    name = ns.Compat.Plain(C_Spell.GetSpellName(recipeID))
  elseif GetSpellInfo then
    name = ns.Compat.Plain((GetSpellInfo(recipeID)))
  end
  return name or ("spell:" .. tostring(recipeID))
end

-- The skill line the game table files a profession's recipes under: the profession itself, or,
-- when the data files them by expansion line (SkillRanges.byChild), the line the profession window
-- has open: each expansion line has its own skill from 1.
function Leveling.LineOf(skillLine, child)
  if ns.SkillRanges and ns.SkillRanges.byChild and child then
    return child
  end
  return skillLine
end

-- Every recipe of a skill line in the game table that you can get without a drop: learned with
-- the profession, from a trainer, or from a pattern a vendor sells (Data/Vendors.lua).
-- { id, recipe = { r, o, qn }, source, pattern = { itemID, price, shop, npcID } }
function Leveling.GameRecipes(skillLine)
  local data = ns.SkillRanges
  local list = {}
  if not (data and data.full and skillLine) then
    return list
  end
  for recipeID, row in pairs(data.recipes) do
    local flat = row[8]
    local pattern
    if row[7] == SOURCE_ITEM and row[9] and ns.Vendors then
      local shop = ns.Vendors.ShopsFor(row[9])[1]
      if shop then
        pattern = { itemID = row[9], price = shop.price, shop = shop.shop, npcID = shop.npcID }
      end
    end
    if row[1] == skillLine and flat and #flat > 0 and (row[7] == SOURCE_TRAINER or row[7] == SOURCE_AUTO or pattern) then
      local reagents = {}
      for i = 1, #flat - 1, 2 do
        reagents[#reagents + 1] = { flat[i], flat[i + 1] }
      end
      list[#list + 1] = { id = recipeID, source = row[7], pattern = pattern,
        recipe = { r = reagents, o = (row[5] or 0) > 0 and row[5] or nil, qn = row[6] or 1 } }
    end
  end
  table.sort(list, function(a, b)
    return a.id < b.id
  end)
  return list
end

-- What you have to craft with: bags and bank, and (not for the craft panel) what waits in your
-- mailbox: the units you bought at the auction house go there, and a route made again must not ask
-- for them a second time (Data/Mailbox.lua, Mailbox.Incoming). The second table: bags and bank only.
-- Third table: the mailbox's units; fourth: the alts' units, only with "Use what my alts have"
-- (craftUseAlts). The route takes from the bags and banks first, then the mailbox, then the alts.
local function OwnedCounts(bagsOnly)
  local stock = {}
  local inv = ns.Account.Me().inventory or {}
  local parts = bagsOnly and { inv.bags or {} } or { inv.bags or {}, inv.bank or {} }
  local accountBank = not bagsOnly and ns.Account.Store().accountBank
  if accountBank and accountBank.items then
    parts[#parts + 1] = accountBank.items -- the account bank: any of your characters can take it
  end
  for _, part in ipairs(parts) do
    for itemID, count in pairs(part) do
      stock[itemID] = (stock[itemID] or 0) + count
    end
  end
  local carried = {}
  for itemID, count in pairs(stock) do
    carried[itemID] = count
  end
  local mail, alts = {}, {}
  if not bagsOnly and ns.Mailbox and ns.Mailbox.Incoming then
    for itemID, count in pairs(ns.Mailbox.Incoming()) do
      if count > 0 then
        stock[itemID] = (stock[itemID] or 0) + count
        mail[itemID] = count
      end
    end
  end
  if not bagsOnly and ns.Config.Get("craftUseAlts") == true and ns.Routes then
    for _, record in ipairs(ns.Account.All()) do
      if ns.Routes.CanMail(record) then
        local other = record.inventory or {}
        for _, part in ipairs({ other.bags or {}, other.bank or {} }) do
          for itemID, count in pairs(part) do
            stock[itemID] = (stock[itemID] or 0) + count
            alts[itemID] = (alts[itemID] or 0) + count
          end
        end
      end
    end
  end
  return stock, carried, mail, alts
end

-- Recipes you know that make an item: intermediates like bolts or bars.
local function MakersByOutput(recipes)
  local makers = {}
  for _, entry in ipairs(recipes) do
    local output = entry.recipe.o
    if output and entry.recipe.r and #entry.recipe.r > 0 then
      makers[output] = makers[output] or {}
      table.insert(makers[output], entry)
    end
  end
  return makers
end

-- Cheapest way to get `need` units of an item: buy it, or craft it from bought reagents.
-- Returns cost, and the maker entry when crafting is cheaper (nil = buy). nil cost = no price.
local function ReagentCost(itemID, need, makers)
  local unit = Leveling.UnitPrice(itemID)
  local best = unit and unit * need
  local bestMaker
  for _, maker in ipairs(makers[itemID] or {}) do
    local perCraft = 0
    for _, reagent in ipairs(maker.recipe.r) do
      local price = Leveling.UnitPrice(reagent[1])
      if not price then
        perCraft = nil
        break
      end
      perCraft = perCraft + price * reagent[2]
    end
    if perCraft then
      local crafts = math.ceil(need / math.max(maker.recipe.qn or 1, 1))
      local cost = perCraft * crafts
      if not best or cost < best then
        best, bestMaker = cost, maker
      end
    end
  end
  return best, bestMaker
end

-- The cost of one craft right now, using owned reagents first. nil when a price is missing.
local function CraftCost(recipe, stock, makers)
  local cost = 0
  for _, reagent in ipairs(recipe.r or {}) do
    local itemID, qty = reagent[1], reagent[2]
    local need = math.max(0, qty - (stock[itemID] or 0))
    if need > 0 then
      local price = ReagentCost(itemID, need, makers)
      if not price then
        return nil
      end
      cost = cost + price
    end
  end
  return cost
end

---------------------------------------------------------------- ranks (the trainer's caps)

-- The caps of a profession and the character level each one asks (Apprentice 75, Journeyman 150 at
-- level 10, Expert 225 at 20, Artisan 300 at 35; TBC Anniversary adds Master 375 at 50). The same in
-- WoW: Forever as in Classic (docs/WOW-FOREVER-API.md: to confirm in the game).
local RANKS = { { cap = 75, level = 1 }, { cap = 150, level = 10 }, { cap = 225, level = 20 }, { cap = 300, level = 35 } }
local RANKS_TBC = { RANKS[1], RANKS[2], RANKS[3], RANKS[4], { cap = 375, level = 50 } }

function Leveling.Ranks()
  return ns.Compat.IsTBC() and RANKS_TBC or RANKS
end

-- The highest skill a profession reaches in this game (300, or 375 in TBC Anniversary).
function Leveling.TopCap()
  local ranks = Leveling.Ranks()
  return ranks[#ranks].cap
end

local function NextRank(cap)
  for _, rank in ipairs(Leveling.Ranks()) do
    if rank.cap > cap then
      return rank
    end
  end
  return nil
end

local function PlayerLevel()
  local level = UnitLevel and ns.Compat.Plain(UnitLevel("player"))
  return tonumber(level) or 60
end

-- opts = { profession = name, skillLine (the profession's skill line ID), skill, max, budget (copper; nil = no
--          limit: the cheapest way to the target), bagsOnly (only what is in your bags counts as owned:
--          the craft panel), sell (what the route crafts is sold: Leveling.ResaleCredit makes it cheaper),
--          cap (the profession's cap now, 75 for an Apprentice: past it the route goes through the trainer;
--          nil = the target is the cap) }
-- Returns { from, to, spent, crafts = { {id, name, count, learn} }, buy = { {itemID, qty, unit, total, where} },
--           unpriced = { names }, recipes = n, sell = { {itemID, qty, value} }, earned, stuck, limited,
--           ranks = { {cap, level, at, order, cost} } (the trainer steps), stuckLevel (the character level
--           the next rank asks, when the route stops there), trainerCost (copper of what is known) }
function Leveling.Plan(opts)
  local skill, budget = opts.skill or 1, opts.budget or math.huge
  local maxSkill = opts.max or 300
  local recipes = ns.Crafting.RecipesFor(opts.profession, opts.child, opts.skillLine)
  local known = {}
  for _, entry in ipairs(recipes) do
    known[entry.id] = true
  end
  for _, entry in ipairs(Leveling.GameRecipes(Leveling.LineOf(opts.skillLine, opts.child))) do
    if not known[entry.id] then
      -- A recipe the character learned (its window not read yet) is known: nothing to learn.
      entry.learn = not ns.Crafting.Knows(entry.id) and (entry.source == SOURCE_TRAINER or entry.pattern ~= nil)
      recipes[#recipes + 1] = entry
    end
  end
  -- Cooldowns: once per reset (or never, while on cooldown). Such a recipe never makes a
  -- reagent for another one either.
  local limited, free = 0, {}
  for _, entry in ipairs(recipes) do
    entry.limit = Leveling.CraftLimit(entry.id)
    if entry.limit then
      limited = limited + 1
    else
      free[#free + 1] = entry
    end
  end
  local makers = MakersByOutput(free)
  local stock, carried, mailUnits, altUnits = OwnedCounts(opts.bagsOnly)
  local owned = {}
  for itemID, count in pairs(stock) do
    owned[itemID] = count
  end
  local fromBags = {} -- what the route takes from your bags and bank (it costs nothing)
  local crafts, buy, unpriced, seenUnpriced = {}, {}, {}, {}
  local sold, earned = {}, 0 -- sell mode: units of each crafted item sold, and what they give back
  local patterns = {} -- patterns to buy at a vendor: itemID -> pattern
  local spent, steps = 0, 0
  local s = skill
  -- The skill can not pass the rank of now. A cap under the skill (a 0/0 line) says nothing: no cap.
  local cap = (opts.cap and opts.cap >= skill) and math.min(opts.cap, maxSkill) or maxSkill
  local rankSteps, stuckLevel = {}, nil

  local usable = {}
  for _, entry in ipairs(recipes) do
    local yellow, _, grey = Leveling.Thresholds(entry.recipe, entry.id)
    if yellow and grey > 0 and entry.recipe.r and #entry.recipe.r > 0 and entry.limit ~= 0 then
      entry.grey = grey
      entry.from = entry.learn and Leveling.LearnLevel(entry.id, yellow) or 0
      usable[#usable + 1] = entry
    end
  end

  while s < maxSkill and steps < Leveling.MAX_CRAFTS do
    -- At the cap of the rank: the trainer teaches the next one (if the character's level allows).
    if s >= cap then
      local rank = NextRank(cap)
      if not rank then
        break
      end
      if PlayerLevel() < rank.level then
        stuckLevel = rank.level
        break
      end
      rankSteps[#rankSteps + 1] = { kind = "rank", cap = rank.cap, level = rank.level, at = math.floor(s),
        order = steps + 0.25, cost = Leveling.RankCost(opts.profession, rank.cap) }
      cap = math.min(rank.cap, maxSkill)
    end
    local best, bestCost, bestUps, bestRate
    for _, entry in ipairs(usable) do
      local ups = (s >= entry.from and s < entry.grey) and Leveling.ExpectedUps(entry.recipe, s, entry.id) or 0
      if entry.limit and (crafts[entry.id] or 0) >= entry.limit then
        ups = 0 -- its cooldown: once per reset
      end
      if ups >= Leveling.MIN_UPS then
        local cost = CraftCost(entry.recipe, stock, makers)
        if cost and entry.pattern and not entry.patternBought then
          cost = cost + entry.pattern.price -- the pattern, once
        end
        if not cost then
          if not seenUnpriced[entry.id] then
            seenUnpriced[entry.id] = true
            unpriced[#unpriced + 1] = entry.recipe.n or tostring(entry.id)
          end
        elseif spent + cost <= budget then
          local credit = 0
          if opts.sell and entry.recipe.o then
            credit = Leveling.ResaleCredit(entry.recipe.o, entry.recipe.qn or 1, sold[entry.recipe.o])
          end
          local rate = (cost - credit) / ups
          if not bestRate or rate < bestRate then
            best, bestCost, bestUps, bestRate = entry, cost, ups, rate
          end
        end
      end
    end
    if not best then
      break
    end
    -- Craft it once: use stock first, then buy, or craft the intermediate when that is cheaper
    -- (those crafts can give points too).
    for _, reagent in ipairs(best.recipe.r) do
      local itemID, qty = reagent[1], reagent[2]
      local fromStock = math.min(qty, stock[itemID] or 0)
      stock[itemID] = (stock[itemID] or 0) - fromStock
      fromBags[itemID] = (fromBags[itemID] or 0) + fromStock
      local need = qty - fromStock
      if need > 0 then
        local _, maker = ReagentCost(itemID, need, makers)
        if maker then
          local times = math.ceil(need / math.max(maker.recipe.qn or 1, 1))
          for _, sub in ipairs(maker.recipe.r) do
            buy[sub[1]] = (buy[sub[1]] or 0) + sub[2] * times
          end
          crafts[maker.id] = (crafts[maker.id] or 0) + times
          maker.firstAt = maker.firstAt or steps + 0.5
          maker.skillFrom = maker.skillFrom or math.floor(s)
          s = math.min(cap, s + Leveling.ExpectedUps(maker.recipe, s, maker.id) * times)
          maker.skillTo = math.floor(s)
          stock[itemID] = (stock[itemID] or 0) + times * (maker.recipe.qn or 1) - need
        else
          buy[itemID] = (buy[itemID] or 0) + need
        end
      end
    end
    -- What you craft can feed the next recipes (bolts for cloaks, bars for armor), or is sold.
    if best.recipe.o then
      local credit, units = 0, 0
      if opts.sell then
        credit, units = Leveling.ResaleCredit(best.recipe.o, best.recipe.qn or 1, sold[best.recipe.o])
      end
      if units > 0 then
        sold[best.recipe.o] = (sold[best.recipe.o] or 0) + units
        earned = earned + credit
      end
      stock[best.recipe.o] = (stock[best.recipe.o] or 0) + (best.recipe.qn or 1) - units
    end
    if best.pattern and not best.patternBought then
      best.patternBought = true
      patterns[best.pattern.itemID] = best.pattern
    end
    crafts[best.id] = (crafts[best.id] or 0) + 1
    best.firstAt = best.firstAt or steps + 1
    best.skillFrom = best.skillFrom or math.floor(s)
    spent = spent + bestCost
    s = math.min(cap, s + bestUps)
    best.skillTo = math.floor(s)
    steps = steps + 1
  end

  local result = { from = skill, to = math.min(maxSkill, math.floor(s)), spent = spent, crafts = {}, buy = {},
    unpriced = unpriced, recipes = #usable, owned = {}, crafted = 0, sell = {}, earned = math.floor(earned),
    limited = limited, stuck = budget == math.huge and math.floor(s) < maxSkill,
    ranks = rankSteps, stuckLevel = stuckLevel, trainerCost = 0,
    max = maxSkill, -- the skill the route was asked to reach
    inMail = 0, -- units of the route that wait in your mailbox (collect them before you craft)
    fromAlts = 0 } -- units of the route your alts have ("Use what my alts have": mail them over)
  for itemID, qty in pairs(sold) do
    local value = ns.DB.GetMarketValue(itemID)
    result.sell[#result.sell + 1] = { itemID = itemID, qty = qty, value = value and math.floor(ns.Pricing.Net(value) * qty) or 0 }
  end
  table.sort(result.sell, function(a, b)
    return a.value > b.value
  end)
  -- From your bags: only what you had before (not what the route itself crafts).
  for itemID, used in pairs(fromBags) do
    local mine = math.min(used, owned[itemID] or 0)
    if mine > 0 then
      result.owned[#result.owned + 1] = { itemID = itemID, qty = mine }
      -- Bags and banks first, then the mailbox, then the alts.
      local past = math.max(0, mine - (carried[itemID] or 0))
      local fromMail = math.min(past, mailUnits[itemID] or 0)
      result.inMail = result.inMail + fromMail
      result.fromAlts = result.fromAlts + math.min(past - fromMail, altUnits[itemID] or 0)
    end
  end
  local byID = {}
  for _, entry in ipairs(usable) do
    byID[entry.id] = entry
  end
  for recipeID, count in pairs(crafts) do
    local entry = byID[recipeID]
    local yellow, green, grey
    if entry then
      yellow, green, grey = Leveling.Thresholds(entry.recipe, entry.id)
    end
    result.crafts[#result.crafts + 1] = { id = recipeID, name = Leveling.RecipeName(recipeID), count = count,
      learn = entry and entry.learn or false, order = entry and entry.firstAt or 0,
      pattern = entry and entry.pattern, reagents = entry and entry.recipe.r,
      yellow = yellow, green = green, grey = grey,
      output = entry and entry.recipe.o, skillFrom = entry and entry.skillFrom, skillTo = entry and entry.skillTo }
    result.crafted = result.crafted + count
  end
  -- In the order you craft them.
  table.sort(result.crafts, function(a, b)
    if a.order ~= b.order then
      return a.order < b.order
    end
    return a.id < b.id
  end)
  for itemID, qty in pairs(buy) do
    local unit, where, imported = Leveling.UnitPrice(itemID)
    result.buy[#result.buy + 1] = { itemID = itemID, qty = qty, unit = unit, total = (unit or 0) * qty, where = where,
      imported = imported,
      have = math.min(fromBags[itemID] or 0, owned[itemID] or 0) }
  end
  -- The patterns: one each, from the vendor that sells it.
  for itemID, pattern in pairs(patterns) do
    result.buy[#result.buy + 1] = { itemID = itemID, qty = 1, unit = pattern.price, total = pattern.price,
      where = "vendor", pattern = pattern, have = 0 }
  end
  table.sort(result.buy, function(a, b)
    if a.where ~= b.where then
      return a.where == "ah"
    end
    return a.total > b.total
  end)
  -- What the trainer asks, as far as it is known: the ranks and the trainer recipes the route learns.
  for _, rank in ipairs(result.ranks) do
    result.trainerCost = result.trainerCost + (rank.cost or 0)
  end
  for _, craft in ipairs(result.crafts) do
    if craft.learn and not craft.pattern and not ns.Crafting.GetRecipe(craft.id) then
      result.trainerCost = result.trainerCost + (Leveling.TrainerCost(craft.id) or 0)
    end
  end
  return result
end

-- The whole route as rows, in the order you go: { kind = "craft", id, name, qty, from, to, learn,
-- output, reagents } and { kind = "rank", cap, level, at, cost }. A recipe crafted at several points
-- of the route is one row, from the skill it starts at to the skill it ends at.
function Leveling.RouteRows(plan)
  local rows = {}
  for _, craft in ipairs(plan and plan.crafts or {}) do
    rows[#rows + 1] = { kind = "craft", id = craft.id, name = craft.name, qty = craft.count, from = craft.skillFrom,
      to = craft.skillTo, learn = craft.learn, pattern = craft.pattern, output = craft.output,
      reagents = craft.reagents, order = craft.order or 0 }
  end
  for _, rank in ipairs(plan and plan.ranks or {}) do
    rows[#rows + 1] = { kind = "rank", cap = rank.cap, level = rank.level, at = rank.at, cost = rank.cost,
      order = rank.order }
  end
  table.sort(rows, function(a, b)
    return a.order < b.order
  end)
  return rows
end

---------------------------------------------------------------- the chance of a point

-- The chance of a skill point from one craft at this skill (0..1): 1 while the recipe is orange,
-- then it falls, to 0 where it turns grey.
function Leveling.Chance(recipe, skill, recipeID)
  return math.min(1, math.max(0, Leveling.ExpectedUps(recipe, skill, recipeID)))
end

-- How many crafts of this one recipe take the skill from `from` to `target` (Furi3nt's idea,
-- 13/11/2026): at each skill, a point takes 1 / (points a craft gives) crafts. It is an estimate, and
-- it is not the cheapest route (that one mixes recipes). nil: the recipe turns grey before the
-- target, or its levels are not known. 0: the skill is there already.
function Leveling.CraftsToSkill(recipe, recipeID, from, target)
  from = math.max(1, math.floor(tonumber(from) or 1))
  target = math.floor(tonumber(target) or from)
  if target <= from then
    return 0
  end
  local _, _, grey = Leveling.Thresholds(recipe, recipeID)
  if not grey or target > grey then
    return nil
  end
  local total = 0
  for skill = from, target - 1 do
    local ups = Leveling.ExpectedUps(recipe, skill, recipeID)
    if not ups or ups <= 0 then
      return nil
    end
    total = total + 1 / ups
    if total > Leveling.MAX_CRAFTS then
      return nil
    end
  end
  return math.max(1, math.ceil(total - 0.000001))
end

-- WoW: Forever's Legacy perk "Working Overtime" (Professions tree, 5 ranks): the chance of a skill
-- point from any tradeskill goes up by OVERTIME_PER_RANK % per rank. The Legacy trees are trait
-- trees (C_Traits; the Professions tree is LEGACY_PROFESSIONS_TREE). The perk is found by its
-- English name, or (any language) by the number in its description: 4% per rank, which no other
-- perk of the tree has. Not found: no bonus is shown (never a guess).
-- The game does not say if the bonus is added to the chance or multiplies it: the screens show the
-- two apart.
Leveling.OVERTIME_NAME = "Working Overtime"
Leveling.OVERTIME_PER_RANK = 4
Leveling.OVERTIME_RANKS = 5
Leveling.LEGACY_PROFESSIONS_TREE = 1187
Leveling.BONUS_KEEP = 10 -- seconds the answer is kept (the list asks on every refresh)

local bonusAt, bonusPercent, bonusName

local function LegacyTrees()
  local trees, seen = {}, {}
  local consts = Constants and Constants.LegacyConsts
  for key, value in pairs(type(consts) == "table" and consts or {}) do
    if type(value) == "number" and string.find(string.upper(tostring(key)), "PROFESSION", 1, true) and not seen[value] then
      seen[value] = true
      trees[#trees + 1] = value
    end
  end
  if not seen[Leveling.LEGACY_PROFESSIONS_TREE] then
    trees[#trees + 1] = Leveling.LEGACY_PROFESSIONS_TREE
  end
  return trees
end

-- The percent in a perk's description ("... by 8%."): the first number followed by "%".
local function PercentIn(text)
  return type(text) == "string" and tonumber(string.match(text, "(%d+)%s*%%")) or nil
end

local function ReadOvertime()
  local traits = C_Traits
  if not (traits and traits.GetConfigIDByTreeID and traits.GetTreeNodes and traits.GetNodeInfo
    and traits.GetEntryInfo and traits.GetDefinitionInfo) then
    return 0, nil
  end
  local Plain = ns.Compat.Plain
  for _, treeID in ipairs(LegacyTrees()) do
    local configID = Plain(traits.GetConfigIDByTreeID(treeID))
    for _, nodeID in ipairs(configID and traits.GetTreeNodes(treeID) or {}) do
      local node = traits.GetNodeInfo(configID, nodeID)
      local entryID = node and ((node.activeEntry and node.activeEntry.entryID) or (node.entryIDs and node.entryIDs[1]))
      local entry = entryID and traits.GetEntryInfo(configID, entryID)
      local definition = entry and entry.definitionID and traits.GetDefinitionInfo(entry.definitionID)
      local spellID = definition and Plain(definition.spellID)
      if spellID and Plain(node.maxRanks) == Leveling.OVERTIME_RANKS then
        local rank = tonumber(Plain(node.currentRank)) or tonumber(Plain(node.activeRank)) or tonumber(Plain(node.ranksPurchased)) or 0
        local name = C_Spell and C_Spell.GetSpellName and Plain(C_Spell.GetSpellName(spellID))
        local description = C_Spell and C_Spell.GetSpellDescription and Plain(C_Spell.GetSpellDescription(spellID))
        local expected = Leveling.OVERTIME_PER_RANK * math.max(rank, 1)
        if name == Leveling.OVERTIME_NAME or PercentIn(description) == expected then
          rank = math.max(0, math.min(Leveling.OVERTIME_RANKS, rank))
          return rank * Leveling.OVERTIME_PER_RANK, type(name) == "string" and name ~= "" and name or Leveling.OVERTIME_NAME
        end
      end
    end
  end
  return 0, nil
end

-- The Working Overtime bonus of this character: percent (0 when it has no rank, or the game has no
-- Legacy trees) and the perk's name in the game's language.
function Leveling.SkillUpBonus()
  local now = GetTime and GetTime() or 0
  if bonusAt and now - bonusAt < Leveling.BONUS_KEEP then
    return bonusPercent, bonusName
  end
  local ok, percent, name = pcall(ReadOvertime)
  bonusAt, bonusPercent, bonusName = now, ok and tonumber(percent) or 0, ok and name or nil
  return bonusPercent, bonusName
end

function Leveling.ForgetBonusForTests()
  bonusAt = nil
end

---------------------------------------------------------------- recipes by color

-- The color of a recipe at a skill, like the profession window: "orange" (a point each craft),
-- "yellow", "green" (a point now and then), or nil (grey: no point; or no levels known).
function Leveling.ColorAt(recipe, recipeID, skill)
  local yellow, green, grey = Leveling.Thresholds(recipe, recipeID)
  if not yellow or skill >= grey then
    return nil
  end
  if skill < yellow then
    return "orange"
  elseif skill < green then
    return "yellow"
  end
  return "green"
end

Leveling.COLORS = { "orange", "yellow", "green" }

-- The cost of one craft when you buy every reagent (vendor or auction house; an intermediate you can
-- craft counts at its cheapest). nil when a price is missing.
function Leveling.RecipeCost(recipe, makers)
  return CraftCost(recipe, {}, makers or {})
end

-- Every recipe that gives skill points now, by color, each list cheapest craft first (no price: at
-- the end, by name). The recipes you know, and the trainer or vendor ones the skill already allows
-- (like the route: from the level a trainer teaches it at, Leveling.LearnLevel).
-- opts = { profession, skillLine, child, skill }
-- Returns { orange = { entry }, yellow = {...}, green = {...} };
--   entry = { id, name, color, cost, learn, pattern, yellow, green, grey, ups, chance, output, reagents }
function Leveling.ByColor(opts)
  local skill = opts.skill or 1
  local recipes = ns.Crafting.RecipesFor(opts.profession, opts.child, opts.skillLine)
  local known = {}
  for _, entry in ipairs(recipes) do
    known[entry.id] = true
  end
  for _, entry in ipairs(Leveling.GameRecipes(Leveling.LineOf(opts.skillLine, opts.child))) do
    if not known[entry.id] then
      -- Learned (its window not read yet): a recipe you have. Else one to learn, if a trainer or
      -- a vendor's pattern teaches it.
      local learned = ns.Crafting.Knows(entry.id)
      entry.learn = not learned and (entry.source == SOURCE_TRAINER or entry.pattern ~= nil)
      if learned or entry.learn then
        recipes[#recipes + 1] = entry
      end
    end
  end
  local makers = MakersByOutput(recipes)
  local out = { orange = {}, yellow = {}, green = {} }
  for _, entry in ipairs(recipes) do
    local recipe = entry.recipe
    local yellow, green, grey = Leveling.Thresholds(recipe, entry.id)
    local color = recipe.r and #recipe.r > 0 and Leveling.ColorAt(recipe, entry.id, skill)
    local allowed = not entry.learn or skill >= Leveling.LearnLevel(entry.id, yellow or 0)
    if color and allowed then
      -- One craft's cost (a pattern to buy is bought once: the route counts it, a craft does not).
      local cost = Leveling.RecipeCost(recipe, makers)
      local list = out[color]
      list[#list + 1] = { id = entry.id, name = recipe.n or Leveling.RecipeName(entry.id), color = color,
        cost = cost, learn = entry.learn or false, pattern = entry.pattern, yellow = yellow, green = green,
        grey = grey, ups = Leveling.ExpectedUps(recipe, skill, entry.id),
        chance = Leveling.Chance(recipe, skill, entry.id), output = recipe.o,
        reagents = recipe.r, yield = recipe.qn or 1 }
    end
  end
  for _, list in pairs(out) do
    table.sort(list, function(a, b)
      if (a.cost ~= nil) ~= (b.cost ~= nil) then
        return a.cost ~= nil
      end
      if a.cost and a.cost ~= b.cost then
        return a.cost < b.cost
      end
      return (a.name or "") < (b.name or "")
    end)
  end
  return out
end

-- Professions of this character that can be leveled by crafting: each one once, by name.
function Leveling.Professions()
  local list, seen = {}, {}
  for _, profession in ipairs(ns.Account.Me().professions or {}) do
    local key = profession.name or profession.id
    if key and not Leveling.EXCLUDED[profession.id or 0] then
      local other = seen[key]
      if not other then
        seen[key] = profession
        list[#list + 1] = profession
      elseif (profession.max or 0) > (other.max or 0) then
        for i, p in ipairs(list) do
          if p == other then
            list[i] = profession
          end
        end
        seen[key] = profession
      end
    end
  end
  table.sort(list, function(a, b)
    return (a.name or "") < (b.name or "")
  end)
  return list
end

---------------------------------------------------------------- the level a trainer teaches at

-- AUCTIONDETONATOR_ACCOUNT.trainerLevels[recipeID] = the skill a trainer asks for it (any of your
-- characters saw it at a trainer: the same for all).
-- What the trainer asks: trainerCosts[recipeID] = copper; trainerRanks[profession][cap] = copper (the
-- next rank: "Expert Engineering", asked at skill 125, opens the cap 225). Read at each trainer.
local function TrainerStore(key)
  local store = ns.Account.Store()
  store[key] = type(store[key]) == "table" and store[key] or {}
  return store[key]
end

-- The skill a rank's training asks, and the cap it opens.
local RANK_FROM_SKILL = { [50] = 150, [125] = 225, [200] = 300, [275] = 375 }

function Leveling.TrainerCost(recipeID)
  return TrainerStore("trainerCosts")[recipeID]
end

function Leveling.RankCost(profession, cap)
  local byProfession = profession and TrainerStore("trainerRanks")[profession:lower()]
  return byProfession and byProfession[cap] or nil
end

local function TrainerLevels()
  local store = ns.Account.Store()
  store.trainerLevels = type(store.trainerLevels) == "table" and store.trainerLevels or {}
  return store.trainerLevels
end

-- The skill from which a recipe you do not know can be learned: what a trainer showed, else its
-- yellow level (minus LEARN_GAP).
function Leveling.LearnLevel(recipeID, yellow)
  local seen = tonumber(TrainerLevels()[recipeID])
  if seen and seen > 0 then
    return seen
  end
  return math.max(1, (yellow or 1) - Leveling.LEARN_GAP)
end

-- Recipe names of the game table -> ids (the trainer window gives names).
local byName
local function RecipesByName()
  if byName then
    return byName
  end
  byName = {}
  for recipeID in pairs(ns.SkillRanges and ns.SkillRanges.recipes or {}) do
    local name = Leveling.RecipeName(recipeID)
    if type(name) == "string" and not name:find("^spell:") then
      local key = name:lower()
      byName[key] = byName[key] or {}
      table.insert(byName[key], recipeID)
    end
  end
  return byName
end

-- Reads the open trainer: each recipe and the skill it asks for. Returns how many it learned.
function Leveling.ReadTrainer()
  if not (GetNumTrainerServices and GetTrainerServiceInfo and GetTrainerServiceSkillReq) then
    return 0
  end
  local Plain = ns.Compat.Plain
  local count = tonumber(Plain(GetNumTrainerServices())) or 0
  local levels, read = TrainerLevels(), 0
  local costs, ranks = TrainerStore("trainerCosts"), TrainerStore("trainerRanks")
  local professions = Leveling.Professions()
  local npcID, taught = Leveling.RememberTrainer(), TrainerStore("trainerOf")
  for index = 1, count do
    local name = Plain((GetTrainerServiceInfo(index)))
    local ok, _, rank = pcall(GetTrainerServiceSkillReq, index)
    rank = ok and tonumber(Plain(rank)) or nil
    local cost
    if GetTrainerServiceCost then
      local okCost, value = pcall(GetTrainerServiceCost, index)
      cost = okCost and tonumber(Plain(value)) or nil
    end
    local ids = type(name) == "string" and rank and rank > 0 and RecipesByName()[name:lower()]
    for _, recipeID in ipairs(ids or {}) do
      if levels[recipeID] ~= rank then
        levels[recipeID] = rank
        read = read + 1
      end
      if cost then
        costs[recipeID] = cost
      end
      if npcID then
        taught[recipeID] = type(taught[recipeID]) == "table" and taught[recipeID] or {}
        taught[recipeID][npcID] = true
      end
    end
    -- A rank ("Expert Engineering", asked at 125): its cost, for the profession it names.
    local opens = rank and RANK_FROM_SKILL[rank]
    if opens and cost and type(name) == "string" and not (ids and ids[1]) then
      for _, profession in ipairs(professions) do
        if profession.name and name:lower():find(profession.name:lower(), 1, true) then
          ranks[profession.name:lower()] = ranks[profession.name:lower()] or {}
          ranks[profession.name:lower()][opens] = cost
        end
      end
    end
  end
  return read
end

function Leveling.ForgetNamesForTests()
  byName = nil
end

---------------------------------------------------------------- who teaches a recipe, and where

-- The game's tables say only that no item teaches a recipe: "a trainer" was said for all of those,
-- with no name and no place, also for the ones a hidden trainer or a quest teaches (19/11/2026,
-- Jamil: "it says the trainer. But which trainer?", for a potion his Alchemy trainer does not have).
-- So every trainer you open is remembered, as the vendors are (Data/Vendors.lua):
--   AUCTIONDETONATOR_ACCOUNT.trainers[npcID] = { name, faction, mapID, x, y, continent, wx, wy, zone, subzone, seen }
--   AUCTIONDETONATOR_ACCOUNT.trainerOf[recipeID] = { [npcID] = true }   who showed the recipe
local PLACE_KEYS = { "faction", "mapID", "x", "y", "continent", "wx", "wy", "zone", "subzone" }

-- The trainer open now: remembered (who and where). Returns its NPC id, or nil.
function Leveling.RememberTrainer()
  local Plain = ns.Compat.Plain
  local npcID = ns.Vendors and ns.Vendors.NpcID(UnitGUID and UnitGUID("npc"))
  if not npcID then
    return nil
  end
  local trainers = TrainerStore("trainers")
  local record = type(trainers[npcID]) == "table" and trainers[npcID] or {}
  trainers[npcID] = record
  record.name = UnitName and Plain(UnitName("npc")) or record.name
  local here = ns.Vendors.Here()
  for _, key in ipairs(PLACE_KEYS) do
    record[key] = here[key]
  end
  record.seen = time()
  return npcID
end

-- Recipes taught outside the profession trainers, by faction. The game does not say it: these come
-- from player guides (warcraft.wiki.gg and others, 19/11/2026) and are NOT confirmed in the game. A
-- trainer you opened that showed the recipe always wins.
Leveling.TEACHERS = {
  -- Lesser Discolored Healing Potion (WoW: Forever): a hidden trainer, after a short quest chain.
  [1244645] = { quest = true,
    Alliance = { name = "Odd Child", mapID = 1436, zone = "Westfall" },
    Horde = { name = "Apothecary Renferrel", mapID = 1421, zone = "Silverpine Forest" } },
}

-- The trainer of your faction that showed the recipe (the one seen last), or nil.
local function SeenTeacher(recipeID)
  local who = TrainerStore("trainerOf")[recipeID]
  if type(who) ~= "table" then
    return nil
  end
  local trainers, faction, best = TrainerStore("trainers"), ns.Compat.GetFaction(), nil
  for npcID in pairs(who) do
    local record = trainers[npcID]
    if type(record) == "table" and record.name and (not record.faction or record.faction == faction)
      and (not best or (record.seen or 0) > (best.seen or 0)) then
      best = record
    end
  end
  return best
end

-- Has any trainer you opened shown a recipe of this skill line?
local function SawTrainerOf(skillLine)
  local recipes = ns.SkillRanges and ns.SkillRanges.recipes or {}
  for recipeID in pairs(TrainerLevels()) do
    local row = recipes[recipeID]
    if row and row[1] == skillLine then
      return true
    end
  end
  return false
end

-- Who teaches a recipe that no item teaches, for this character:
--   { kind = "seen", name, place, mapID, x, y, at }   a trainer you opened showed it: who, where, the skill
--   { kind = "trainer", at }                          a trainer showed it before trainers were remembered
--   { kind = "guide", name, place, mapID, quest }     taught outside the trainers (TEACHERS: not confirmed)
--   { kind = "unseen" }                               you opened a trainer of this profession: none showed it
--   { kind = "estimate", at }                         no trainer of this profession opened yet: the skill it
--                                                     turns yellow at (LearnLevel)
function Leveling.Teacher(recipeID, yellow)
  local row = ns.SkillRanges and ns.SkillRanges.recipes[recipeID]
  local shown = tonumber(TrainerLevels()[recipeID])
  if shown and shown > 0 then
    local record = SeenTeacher(recipeID)
    if record then
      return { kind = "seen", name = record.name, place = ns.Vendors.PlaceName(record), mapID = record.mapID,
        x = record.x, y = record.y, at = shown }
    end
    return { kind = "trainer", at = shown }
  end
  local special = Leveling.TEACHERS[recipeID]
  local mine = special and special[ns.Compat.GetFaction()]
  if mine then
    local info = mine.mapID and C_Map and C_Map.GetMapInfo and C_Map.GetMapInfo(mine.mapID)
    return { kind = "guide", name = mine.name, place = info and ns.Compat.Plain(info.name) or mine.zone,
      mapID = mine.mapID, quest = special.quest == true }
  end
  if row and SawTrainerOf(row[1]) then
    return { kind = "unseen" }
  end
  return { kind = "estimate", at = Leveling.LearnLevel(recipeID, yellow or (row and row[2])) }
end

-- The same in words, for a tooltip: one or two lines.
function Leveling.LearnLines(recipeID, yellow)
  local L = ns.L
  local teacher = Leveling.Teacher(recipeID, yellow)
  if teacher.kind == "seen" then
    return { string.format(L["LEARN_FROM"], teacher.name, teacher.place, teacher.at) }
  elseif teacher.kind == "trainer" then
    return { string.format(L["RCARD_LEARN_TRAINER"], teacher.at), L["LEARN_OPEN_ONCE"] }
  elseif teacher.kind == "guide" then
    return { string.format(L["LEARN_GUIDE"], teacher.name, teacher.place) .. (teacher.quest and (" " .. L["LEARN_GUIDE_QUEST"]) or ""),
      L["LEARN_GUIDE_NOTE"] }
  elseif teacher.kind == "unseen" then
    return { L["LEARN_UNSEEN"] }
  end
  return { string.format(L["RCARD_LEARN_TRAINER"], teacher.at or 1) }
end

-- And in a few words, after a recipe's name in a list: "(learn from Odd Child)".
function Leveling.LearnNote(recipeID, yellow)
  local L = ns.L
  local teacher = Leveling.Teacher(recipeID, yellow)
  if teacher.kind == "seen" or teacher.kind == "guide" then
    return string.format(L["PROF_LEARN_FROM"], teacher.name)
  elseif teacher.kind == "unseen" then
    return L["PROF_LEARN_ELSEWHERE"]
  end
  return L["PROF_LEARN_TRAINER"]
end

ns.Events.OnGame("TRAINER_SHOW", function()
  if ns.enabled then
    Leveling.ReadTrainer()
  end
end)
ns.Events.OnGame("TRAINER_UPDATE", function()
  if ns.enabled then
    Leveling.ReadTrainer()
  end
end)
