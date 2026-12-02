-- Auction Detonator: the crafting queue, by restock. For each recipe you add, you say how many you
-- want to have (the target). The queue counts what the whole account has (bags, banks, auctions,
-- alts) and crafts the rest, only when it pays (an option).
--
-- Intermediates (12/11/2026): a recipe put in the queue brings the materials someone of the account
-- makes for less than they cost to buy (the bolts of a cloak, the bars of an armor), as many as it
-- needs, at most two levels down, never a recipe with a cooldown and never a cycle. Such a line is
-- made for its recipes ("for Test Cloak") and leaves with the last of them.
--
-- AUCTIONDETONATOR_ACCOUNT.craftQueue = { onlyProfit = true, intermediates (false: off),
--   recipes = { [recipeID] = { name, profession, target, output, yield, reagents = { {itemID, qty} },
--     leveling (added to level the profession: crafted even when it does not pay),
--     feeds = { [recipeID] = true } (made for these lines of the queue),
--     auto (the queue put it there for them: it leaves with the last one),
--     minProfit (copper: only when one craft pays at least this; nil: the onlyProfit box),
--     maxRun (at most this many crafts at a time; nil: no limit) } } }
local _, ns = ...

local Queue = {}
ns.CraftQueue = Queue

Queue.DEFAULT_TARGET = 5
Queue.MAX_DEPTH = 2 -- intermediates of intermediates, no further

local function Store()
  local store = ns.Account.Store()
  store.craftQueue = store.craftQueue or { onlyProfit = true, recipes = {} }
  store.craftQueue.recipes = store.craftQueue.recipes or {}
  return store.craftQueue
end

local function Changed()
  ns.Events.Fire("CraftQueueChanged")
end

function Queue.OpenIntermediates()
  return Store().intermediates ~= false
end

function Queue.SetOpenIntermediates(value)
  Store().intermediates = value and true or false
  Changed()
end

-- A recipe with a cooldown (a transmute, Mooncloth): never in a chain of intermediates.
function Queue.HasCooldown(recipeID)
  if ns.Cooldowns and ns.Cooldowns.KNOWN and ns.Cooldowns.KNOWN[recipeID] then
    return true
  end
  local data = ns.SkillRanges and ns.SkillRanges.cooldown
  if data and data[recipeID] then
    return true
  end
  for _, record in ipairs(ns.Account.All()) do
    if record.cooldowns and record.cooldowns[recipeID] then
      return true
    end
  end
  return false
end

-- The cheapest recipe someone of the account knows that makes an item, when one made costs less
-- than one bought (Leveling.UnitPrice; no price to buy it at: made). Never a recipe of `chain` (the
-- recipes above it) nor one with a cooldown. { id, recipe, record, unit } or nil.
function Queue.Maker(itemID, chain)
  local buy = ns.Leveling.UnitPrice(itemID)
  local best
  for _, maker in ipairs(ns.Crafting.MadeBy(itemID)) do
    if not (chain and chain[maker.id]) and not Queue.HasCooldown(maker.id) then
      local cost = ns.Leveling.RecipeCost(maker.recipe)
      local unit = cost and cost / ns.Crafting.Made(maker.recipe)
      if unit and (not buy or unit < buy) and (not best or unit < best.unit) then
        best = { id = maker.id, recipe = maker.recipe, record = maker.record, unit = unit }
      end
    end
  end
  return best
end

-- Is `target` made for `from`, all the way down (from feeds target, or feeds what feeds target...)?
local function MadeFor(recipes, from, target, seen)
  seen = seen or {}
  if seen[from] then
    return false
  end
  seen[from] = true
  for parentID in pairs((recipes[from] or {}).feeds or {}) do
    if parentID == target or MadeFor(recipes, parentID, target, seen) then
      return true
    end
  end
  return false
end

-- The intermediates of a line: each material a maker of the account makes cheaper goes in the queue
-- (or the line already there is raised), made for this line; then their own, down to MAX_DEPTH.
local function Feed(recipes, parentID, depth, chain)
  local parent = recipes[parentID]
  if not parent or depth > Queue.MAX_DEPTH then
    return
  end
  chain[parentID] = true
  for _, reagent in ipairs(parent.reagents or {}) do
    local maker = Queue.Maker(reagent[1], chain)
    -- A line made for this one never becomes one this one is made for (a cycle).
    if maker and not MadeFor(recipes, parentID, maker.id) then
      local entry = recipes[maker.id]
      if not entry then
        local info = Queue.InfoFor(maker.id, maker.recipe.p) or {}
        entry = { name = info.name or maker.recipe.n or ns.Leveling.RecipeName(maker.id),
          profession = info.profession or maker.recipe.p, output = reagent[1],
          yield = math.max(1, info.yield or maker.recipe.qn or 1), reagents = info.reagents or maker.recipe.r or {},
          target = 0, auto = true }
        recipes[maker.id] = entry
      end
      entry.feeds = entry.feeds or {}
      entry.feeds[parentID] = true
      Feed(recipes, maker.id, depth + 1, chain)
    end
  end
  chain[parentID] = nil
end

-- A line made only for others leaves with the last of them (and so do its own intermediates).
local function Prune(recipes)
  local again = true
  while again do
    again = false
    for recipeID, entry in pairs(recipes) do
      if entry.feeds then
        for parentID in pairs(entry.feeds) do
          if not recipes[parentID] then
            entry.feeds[parentID] = nil
          end
        end
        if not next(entry.feeds) then
          entry.feeds = nil
          if entry.auto then
            recipes[recipeID] = nil
            again = true
          end
        end
      end
    end
  end
end

-- info: { name, profession, output, yield, reagents, leveling }. Keeps an old target when the recipe
-- is there (a line the queue put there for others has none of yours: it gets the default and becomes
-- yours). With intermediates on, the materials the account makes cheaper come with it.
function Queue.Add(recipeID, info, target)
  local recipes = Store().recipes
  local old = recipes[recipeID]
  if old and old.auto and not target then
    target = Queue.DEFAULT_TARGET
  end
  recipes[recipeID] = {
    name = info.name or (old and old.name) or ns.Leveling.RecipeName(recipeID),
    profession = info.profession or (old and old.profession),
    output = info.output or (old and old.output),
    yield = math.max(1, info.yield or (old and old.yield) or 1),
    reagents = info.reagents or (old and old.reagents) or {},
    target = math.max(0, math.floor(target or (old and old.target) or Queue.DEFAULT_TARGET)),
    leveling = info.leveling or (old and old.leveling) or nil,
    feeds = old and old.feeds or nil, -- still made for those lines (now also yours: no longer auto)
    minProfit = old and old.minProfit or nil,
    maxRun = old and old.maxRun or nil,
  }
  if Queue.OpenIntermediates() then
    Feed(recipes, recipeID, 1, {})
  end
  Changed()
  return recipes[recipeID]
end

function Queue.Remove(recipeID)
  local recipes = Store().recipes
  recipes[recipeID] = nil
  Prune(recipes)
  Changed()
end

-- The target you type is the whole line: on an intermediate, what its recipes need stays theirs and
-- the rest is yours (it then stays when they leave).
function Queue.SetTarget(recipeID, target)
  local entry = Store().recipes[recipeID]
  if entry and tonumber(target) then
    local theirs = 0
    if entry.feeds then
      for _, line in ipairs(Queue.Lines()) do
        if line.recipeID == recipeID then
          theirs = line.target - (entry.target or 0)
        end
      end
    end
    entry.target = math.max(0, math.floor(tonumber(target)) - theirs)
    entry.auto = nil
    Changed()
  end
end

-- The restock rules of a line: craft only when one craft pays at least `minProfit` (copper; nil:
-- the "Only when it pays" box decides), and at most `maxRun` crafts at a time (nil: no limit).
function Queue.SetRules(recipeID, minProfit, maxRun)
  local entry = Store().recipes[recipeID]
  if not entry then
    return
  end
  minProfit, maxRun = tonumber(minProfit), tonumber(maxRun)
  entry.minProfit = minProfit and minProfit > 0 and math.floor(minProfit) or nil
  entry.maxRun = maxRun and maxRun >= 1 and math.floor(maxRun) or nil
  Changed()
end

function Queue.Clear(profession)
  local recipes = Store().recipes
  for recipeID, entry in pairs(recipes) do
    if not profession or entry.profession == profession then
      recipes[recipeID] = nil
    end
  end
  Prune(recipes)
  Changed()
end

function Queue.Has(recipeID)
  return Store().recipes[recipeID] ~= nil
end

-- A copy of the list: recipeID -> its entry (safe to take recipes out while going through it).
function Queue.All()
  local out = {}
  for recipeID, entry in pairs(Store().recipes) do
    out[recipeID] = entry
  end
  return out
end

function Queue.Get(recipeID)
  return Store().recipes[recipeID]
end

function Queue.OnlyProfit()
  return Store().onlyProfit ~= false
end

function Queue.SetOnlyProfit(value)
  Store().onlyProfit = value and true or false
  Changed()
end

-- What the account has of an item: bags, banks, auctions and alts (Data/Inventory.lua).
function Queue.Owned(itemID)
  if not (itemID and ns.Inventory and ns.Inventory.Counts) then
    return 0
  end
  return ns.Inventory.Counts(itemID).total or 0
end

-- Cost of one craft (each reagent at its cheapest price: vendor or auction house), nil when a price is missing.
function Queue.CraftCost(entry)
  local cost = 0
  for _, reagent in ipairs(entry.reagents or {}) do
    local unit = ns.Leveling.UnitPrice(reagent[1])
    if not unit then
      return nil
    end
    cost = cost + unit * reagent[2]
  end
  return cost
end

-- Only an alt of the account knows the recipe: its name (nil when you know it).
local function OnAlt(recipeID)
  if ns.Crafting.Knows(recipeID) then
    return nil
  end
  local myKey = ns.Account.MyKey()
  local knowers = ns.Crafting.Knowers(recipeID)
  for _, record in ipairs(knowers) do
    if record.key == myKey then
      return nil
    end
  end
  return knowers[1] and knowers[1].name or nil
end

-- One line of the queue. An intermediate wants, on top of its own target, what the crafts of its
-- recipes use of it (their lines are built first; `visiting` stops a cycle).
local function BuildLine(recipes, built, recipeID, visiting)
  if built[recipeID] then
    return built[recipeID]
  end
  local entry = recipes[recipeID]
  if not entry or visiting[recipeID] then
    return nil
  end
  visiting[recipeID] = true
  local demand, forNames, forIDs = 0, {}, {}
  for parentID in pairs(entry.feeds or {}) do
    local parent = BuildLine(recipes, built, parentID, visiting)
    if parent then
      for _, reagent in ipairs(parent.reagents or {}) do
        if reagent[1] == entry.output then
          demand = demand + parent.crafts * reagent[2]
        end
      end
      forNames[#forNames + 1] = parent.name or "?"
      forIDs[parentID] = true
    end
  end
  visiting[recipeID] = nil
  table.sort(forNames)
  -- Your own target counts the whole account (auctions, alts, every mailbox). What the recipes above
  -- use is crafted here and now: only what this character can use counts for it (Inventory.Split, as
  -- the shopping list), minus what your target keeps of it (the units elsewhere go to the target first).
  local owned = Queue.Owned(entry.output)
  local own = entry.target or 0
  local target = own + demand
  local ownNeed = math.max(0, own - owned)
  local demandNeed = 0
  if demand > 0 then
    local mine = entry.output and ns.Inventory and ns.Inventory.Split and ns.Inventory.Split(entry.output) or 0
    mine = math.min(mine, owned)
    local kept = math.max(0, math.min(mine, own - (owned - mine)))
    demandNeed = math.max(0, demand - (mine - kept))
  end
  local need = ownNeed + demandNeed
  local yield = math.max(entry.yield or 1, 1)
  local crafts = math.ceil(need / yield)
  local cost = Queue.CraftCost(entry)
  local price = entry.output and ns.DB.GetLatest(entry.output)
  local value = price and price * (entry.yield or 1)
  local profit = (value and cost) and (ns.Pricing.Net(value) - cost) or nil
  local line = { recipeID = recipeID, name = entry.name, profession = entry.profession, output = entry.output,
    yield = entry.yield, reagents = entry.reagents, target = target, owned = owned, need = need,
    crafts = crafts, cost = cost, value = value, profit = profit, pays = profit ~= nil and profit > 0,
    leveling = entry.leveling == true, intermediate = entry.feeds ~= nil,
    forNames = #forNames > 0 and table.concat(forNames, ", ") or nil, forIDs = next(forIDs) and forIDs or nil,
    minProfit = entry.minProfit, maxRun = entry.maxRun }
  -- The alt that knows a recipe this character does not: for every line (19/11/2026: only an
  -- intermediate had it, and the Workshop called "alt" every recipe not known here, also the ones of
  -- the level route that nobody of the account has learned yet). nil: known here, or by nobody.
  line.on = OnAlt(recipeID)
  -- A craft to level the profession is made even when it does not pay: the skill is the point. So is
  -- an intermediate: what pays is the recipe it is made for. Its own minimum, else the box.
  if crafts > 0 and profit ~= nil and not entry.leveling and demand == 0 then
    if entry.minProfit then
      if profit < entry.minProfit then
        line.held, line.crafts = "minimum", 0
      end
    elseif Queue.OnlyProfit() and profit <= 0 then
      line.held, line.crafts = "profit", 0
    end
  end
  -- At most this many at a time (the next run makes the rest).
  if entry.maxRun and line.crafts > entry.maxRun then
    line.crafts, line.capped = entry.maxRun, true
  end
  -- The crafts that make what the recipes above use (their cost already prices it: the totals skip them).
  line.fedCrafts = math.min(line.crafts, math.ceil(demandNeed / yield))
  built[recipeID] = line
  return line
end

-- The queue, line by line: { recipeID, name, profession, output, target, owned, need, crafts, cost,
-- value, profit (per craft, after the cut), pays, held ("profit": it does not pay; "minimum": it
-- pays less than its rule), capped (maxRun cut it), minProfit, maxRun, intermediate,
-- forNames (what it is made for: "Test Cloak"), on (the alt that knows it, when you do not) }.
-- profession: only that profession (nil = all).
function Queue.Lines(profession)
  local lines, recipes, built = {}, Store().recipes, {}
  for recipeID, entry in pairs(recipes) do
    if not profession or entry.profession == profession then
      local line = BuildLine(recipes, built, recipeID, {})
      if line then
        lines[#lines + 1] = line
      end
    end
  end
  table.sort(lines, function(a, b)
    if (a.crafts > 0) ~= (b.crafts > 0) then
      return a.crafts > 0
    end
    if (a.profit or -math.huge) ~= (b.profit or -math.huge) then
      return (a.profit or -math.huge) > (b.profit or -math.huge)
    end
    return (a.name or "") < (b.name or "")
  end)
  return lines
end

-- The materials of the crafts to do: { [itemID] = qty }, and the total cost and profit. Each unit
-- counts once: what an intermediate makes for a recipe of these lines is already in that recipe's
-- cost (at its price), so those crafts add neither cost nor profit (they are still made and bought for).
function Queue.Materials(lines)
  lines = lines or Queue.Lines()
  local need, cost, profit, present = {}, 0, 0, {}
  for _, line in ipairs(lines) do
    if line.recipeID then
      present[line.recipeID] = true
    end
  end
  for _, line in ipairs(lines) do
    if line.crafts > 0 then
      for _, reagent in ipairs(line.reagents or {}) do
        need[reagent[1]] = (need[reagent[1]] or 0) + reagent[2] * line.crafts
      end
      local counted = line.crafts
      for parentID in pairs(line.forIDs or {}) do
        if present[parentID] then
          counted = line.crafts - (line.fedCrafts or 0)
          break
        end
      end
      cost = cost + (line.cost or 0) * counted
      profit = profit + (line.profit or 0) * counted
    end
  end
  return need, cost, profit
end

-- What to buy for the queue: the materials of the crafts to do, minus what this character has
-- (bags, bank, account bank, mailbox). What the alts have is shown on the line (onAlts, altNames)
-- and taken off only with the option "Use what my alts have" (craftUseAlts): it comes by mail later.
-- Two lists, the cheaper place first: auction house lines and vendor lines,
-- { itemID, qty, need, have, onAlts, altNames, unit, total, where }. No known price: auction house.
function Queue.ShoppingLines(lines)
  lines = lines or Queue.Lines()
  local need = Queue.Materials(lines)
  -- What other lines of the queue make (bolts for the cloaks, bars for the armor) is crafted, not bought.
  local made = {}
  for _, line in ipairs(lines) do
    if line.crafts > 0 and line.output then
      made[line.output] = (made[line.output] or 0) + line.crafts * (line.yield or 1)
    end
  end
  local ah, vendor = {}, {}
  local useAlts = ns.Config.Get("craftUseAlts") == true
  for itemID, qty in pairs(need) do
    -- What this character has (bags, bank, account bank, mailbox: never bought twice) and the alts.
    local have, alts = ns.Inventory.Split(itemID)
    local onAlts, altNames = ns.Inventory.OnAlts(itemID, alts)
    local buy = qty - have - (made[itemID] or 0) - (useAlts and onAlts or 0)
    if buy > 0 then
      local unit, where, imported = ns.Leveling.UnitPrice(itemID)
      local line = { itemID = itemID, qty = buy, need = qty, have = have, onAlts = onAlts, altNames = altNames,
        unit = unit, total = unit and unit * buy or nil, where = where or "ah", imported = imported }
      if where == "vendor" then
        vendor[#vendor + 1] = line
      else
        ah[#ah + 1] = line
      end
    end
  end
  local function ByID(a, b)
    return a.itemID < b.itemID
  end
  table.sort(ah, ByID)
  table.sort(vendor, ByID)
  return ah, vendor
end

-- A recipe as the queue keeps it: from the profession window, or from the game table.
function Queue.InfoFor(recipeID, profession, skillLine)
  local recipe = ns.Crafting.GetRecipe(recipeID)
  if recipe and recipe.r and #recipe.r > 0 then
    return { name = recipe.n, profession = profession or recipe.p, output = recipe.o, yield = recipe.qn or 1,
      reagents = recipe.r }
  end
  -- The game's own table: every recipe, also the ones taught by a drop (no vendor sells them).
  local game, line = ns.Crafting.GameRecipe(recipeID)
  if game and (not skillLine or line == skillLine) then
    return { name = ns.Leveling.RecipeName(recipeID), profession = profession, output = game.o,
      yield = game.qn or 1, reagents = game.r }
  end
  return nil
end

ns.Events.OnGame("BAG_UPDATE_DELAYED", function()
  if ns.enabled and next(Store().recipes) then
    ns.Events.Fire("CraftQueueChanged")
  end
end)
