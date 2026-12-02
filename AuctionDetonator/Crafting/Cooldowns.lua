-- Auction Detonator: profession cooldowns of every character (Mooncloth, transmutes, salt...).
-- The game tells the time left of a recipe when its profession window is open; we keep the
-- moment it is ready again, per character (account-wide), and the Goblin Gossip says when one
-- is ready ("Mooncloth is ready on Altinha").
--
-- record.cooldowns = { [recipeID] = { name, profession, readyAt (0 = ready), told } }
local _, ns = ...

local Cooldowns = {}
ns.Cooldowns = Cooldowns

local Plain = ns.Compat.Plain

-- Recipes with a cooldown (spell IDs of the game): they show as soon as you know them,
-- even before the first craft. Any other recipe joins the list the first time it has a cooldown.
Cooldowns.KNOWN = {
  [18560] = true, -- Mooncloth
  [17187] = true, -- Transmute: Arcanite
  [11479] = true, -- Transmute: Iron to Gold
  [11480] = true, -- Transmute: Mithril to Truesilver
  [17559] = true, [17560] = true, [17561] = true, [17562] = true, -- elemental transmutes
  [17563] = true, [17564] = true, [17565] = true, [17566] = true,
  [19047] = true, -- Cured Rugged Hide
}

local function Store(record)
  record = record or ns.Account.Me()
  record.cooldowns = record.cooldowns or {}
  return record.cooldowns
end

-- Remembers one recipe's cooldown: seconds left (0 or nil = ready now).
function Cooldowns.Set(recipeID, name, profession, secondsLeft, now)
  now = now or time()
  local store = Store()
  local entry = store[recipeID] or {}
  entry.name = name or entry.name or ns.Leveling.RecipeName(recipeID)
  entry.profession = profession or entry.profession
  local left = tonumber(secondsLeft) or 0
  local readyAt = left > 0 and math.floor(now + left) or 0
  if readyAt ~= (entry.readyAt or 0) then
    entry.told = nil
  end
  entry.readyAt = readyAt
  store[recipeID] = entry
  return entry
end

-- Reads the open profession window (modern recipe API, or the old trade skill list).
function Cooldowns.ReadWindow(now)
  now = now or time()
  local open = ns.Crafting.OpenProfession()
  local professionName = open and open.name
  local found = 0
  if ns.TSAPI() and ns.TSAPI().GetRecipeCooldown and ns.TSAPI().GetAllRecipeIDs then
    local ok, ids = pcall(ns.TSAPI().GetAllRecipeIDs)
    for _, recipeID in ipairs(ok and type(ids) == "table" and ids or {}) do
      local info = ns.TSAPI().GetRecipeInfo and ns.TSAPI().GetRecipeInfo(recipeID)
      if info and Plain(info.learned) ~= false then
        local left = Plain((ns.TSAPI().GetRecipeCooldown(recipeID)))
        if (left and left > 0) or Cooldowns.KNOWN[recipeID] or Store()[recipeID] then
          Cooldowns.Set(recipeID, Plain(info.name), professionName, left, now)
          found = found + 1
        end
      end
    end
  end
  if found > 0 then
    ns.Events.Fire("CooldownsChanged")
  end
  return found
end

-- Every cooldown of the account: { {record, recipeID, name, profession, readyAt, ready} }, ready first.
function Cooldowns.All(now)
  now = now or time()
  local list = {}
  for _, record in ipairs(ns.Account.All()) do
    for recipeID, entry in pairs(record.cooldowns or {}) do
      local readyAt = entry.readyAt or 0
      list[#list + 1] = { record = record, recipeID = recipeID, name = entry.name, profession = entry.profession,
        readyAt = readyAt, ready = readyAt <= now, left = math.max(0, readyAt - now) }
    end
  end
  table.sort(list, function(a, b)
    if a.ready ~= b.ready then
      return a.ready
    end
    if a.left ~= b.left then
      return a.left < b.left
    end
    return (a.name or "") < (b.name or "")
  end)
  return list
end

-- What one craft of a cooldown recipe is worth (copper): the item it makes at the auction house
-- (what it sold for, else the lowest listing) after the cut, as the verdict counts it
-- (Verdict.AuctionNet), minus its materials bought (Leveling.RecipeCost). nil when a price is missing.
function Cooldowns.Value(recipeID, record)
  local recipe = (record and record.recipes and record.recipes[recipeID]) or ns.Crafting.GetRecipe(recipeID)
    or ns.Crafting.GameRecipe(recipeID)
  if not (recipe and recipe.o and recipe.r and #recipe.r > 0) then
    return nil
  end
  local price = ns.DB.GetMarketValue(recipe.o) or ns.DB.GetLatest(recipe.o)
  local cost = ns.Leveling.RecipeCost(recipe)
  if not (price and price > 0 and cost) then
    return nil
  end
  local made = ns.Crafting.Made(recipe)
  return ns.Verdict.AuctionNet(recipe.o, price, made) * made - cost
end

-- What a row can do now: "craft" (ready, this character, its profession window open), "open" (ready
-- and this character's, the window closed: open it first), or nil (an alt's, or cooling down).
function Cooldowns.Action(row)
  if not (row and row.ready and row.record and row.record.key == ns.Account.MyKey()) then
    return nil
  end
  local open = ns.Crafting.OpenProfession()
  if open and open.name == row.profession then
    return "craft"
  end
  return "open"
end

-- MUST run from a click or a key: crafts one of a ready cooldown recipe, as the Goblin Workshop
-- crafts (Workshop.Craft). Never an alt's, never with another window open, never in combat.
function Cooldowns.CraftOne(row)
  if Cooldowns.Action(row) ~= "craft" or ns.Compat.InCombat() then
    return false
  end
  return ns.Workshop.Craft(row.recipeID, 1, row.name)
end

-- "1d 4h", "3h 20m", "12m".
function Cooldowns.LeftText(seconds)
  seconds = math.max(0, math.floor(seconds or 0))
  local days, hours, minutes = math.floor(seconds / 86400), math.floor(seconds % 86400 / 3600),
    math.floor(seconds % 3600 / 60)
  if days > 0 then
    return string.format("%dd %dh", days, hours)
  elseif hours > 0 then
    return string.format("%dh %dm", hours, minutes)
  end
  return string.format("%dm", math.max(1, minutes))
end

-- Goblin Gossip: once for each cooldown that turned ready.
function Cooldowns.Check(now)
  now = now or time()
  local told = 0
  for _, record in ipairs(ns.Account.All()) do
    for _, entry in pairs(record.cooldowns or {}) do
      if (entry.readyAt or 0) > 0 and entry.readyAt <= now and not entry.told then
        entry.told = true
        ns.Activity.Add("cooldown", { item = entry.name, char = record.key, who = record.name,
          key = tostring(entry.readyAt), t = now })
        told = told + 1
      end
    end
  end
  return told
end

---------------------------------------------------------------- events

local function ReadSoon()
  if C_Timer and C_Timer.After then
    C_Timer.After(1, function()
      Cooldowns.ReadWindow()
    end)
  else
    Cooldowns.ReadWindow()
  end
end

ns.Events.OnGame("TRADE_SKILL_SHOW", function()
  if ns.enabled then
    ReadSoon()
  end
end)
ns.Events.OnGame("TRADE_SKILL_LIST_UPDATE", function()
  if ns.enabled then
    Cooldowns.ReadWindow()
  end
end)
ns.Events.OnGame("TRADE_SKILL_UPDATE", function()
  if ns.enabled then
    Cooldowns.ReadWindow()
  end
end)

-- A cooldown recipe was crafted: read its new time left.
ns.Events.OnGame("UNIT_SPELLCAST_SUCCEEDED", function(_, unit, _, spellID)
  spellID = Plain(spellID)
  if ns.enabled and unit == "player" and spellID and (Cooldowns.KNOWN[spellID] or Store()[spellID]) then
    ReadSoon()
  end
end)

ns.Events.On("Enabled", function()
  Cooldowns.Check()
  if C_Timer and C_Timer.NewTicker then
    C_Timer.NewTicker(60, function()
      Cooldowns.Check()
    end)
  end
end)
