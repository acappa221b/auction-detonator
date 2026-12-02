-- Auction Detonator: the search syntax of the Buy tab. A name, then extra parts after "/":
--   linen cloth/x40/2s        up to 40, at 2 silver each or less
--   sword/i20-30/uncommon     item level 20 to 30, uncommon or better
--   potion/10-25/usable       required level 10 to 25, only what you can use
--   copper ore/exact          only that exact name
-- Parts: x<number> (how many to buy), i<level>[-<level>] (item level), <level>[-<level>]
-- (required level), a price (5g, 50s, 2g50s, 30c: the most you pay for one), a quality word
-- (poor, common, uncommon, rare, epic, or the game's own names), "usable", "exact".
-- Pure logic: easy to test.
local _, ns = ...

local Syntax = {}
ns.SearchSyntax = Syntax

local QUALITY_WORDS = { poor = 0, common = 1, uncommon = 2, rare = 3, epic = 4, legendary = 5 }

local function QualityOf(word)
  if QUALITY_WORDS[word] then
    return QUALITY_WORDS[word]
  end
  for quality = 0, 5 do
    local name = _G["ITEM_QUALITY" .. quality .. "_DESC"]
    if type(name) == "string" and name:lower() == word then
      return quality
    end
  end
  return nil
end

-- "2g50s" -> 25000, "30c" -> 30, "5g" -> 50000. nil when it is not a price.
function Syntax.ParseMoney(word)
  if not word:match("^[%dgsc]+$") or not word:match("[gsc]") then
    return nil
  end
  local total, rest = 0, word
  for amount, unit in word:gmatch("(%d+)([gsc])") do
    total = total + tonumber(amount) * (unit == "g" and 10000 or (unit == "s" and 100 or 1))
  end
  rest = rest:gsub("%d+[gsc]", "")
  if rest ~= "" then
    return nil
  end
  return total
end

-- { name, maxQty, minIlvl, maxIlvl, minLevel, maxLevel, maxPrice, quality, usable, exact, parts }
function Syntax.Parse(text)
  local result = { name = "", parts = 0 }
  local first = true
  for part in ((text or "") .. "/"):gmatch("([^/]*)/") do
    local word = part:gsub("^%s+", ""):gsub("%s+$", "")
    local lower = word:lower()
    if first then
      result.name = word
      first = false
    elseif lower ~= "" then
      result.parts = result.parts + 1
      local qty = lower:match("^x(%d+)$")
      local i1, i2 = lower:match("^i(%d+)%-?(%d*)$")
      local l1, l2 = lower:match("^(%d+)%-?(%d*)$")
      local money = Syntax.ParseMoney(lower)
      local quality = QualityOf(lower)
      if qty then
        result.maxQty = tonumber(qty)
      elseif i1 then
        result.minIlvl, result.maxIlvl = tonumber(i1), tonumber(i2) or tonumber(i1)
        if i2 == "" then
          result.maxIlvl = nil
        end
      elseif l1 then
        result.minLevel, result.maxLevel = tonumber(l1), l2 ~= "" and tonumber(l2) or nil
      elseif money then
        result.maxPrice = money
      elseif quality then
        result.quality = quality
      elseif lower == "usable" then
        result.usable = true
      elseif lower == "exact" then
        result.exact = true
      else
        result.unknown = word
      end
    end
  end
  return result
end

-- The game filters for a quality "or better".
function Syntax.QualityFilters(quality)
  local f = (Enum and Enum.AuctionHouseFilter) or {}
  local ladder = { [0] = f.PoorQuality, f.CommonQuality, f.UncommonQuality, f.RareQuality, f.EpicQuality,
    f.LegendaryQuality, f.ArtifactQuality }
  local out = {}
  for q = quality or 0, 6 do
    if ladder[q] then
      out[#out + 1] = ladder[q]
    end
  end
  return out
end

-- Adds the parsed parts to a Market.Search query.
function Syntax.ApplyToQuery(parsed, query)
  query.text = parsed.name
  query.filters = query.filters or {}
  local f = (Enum and Enum.AuctionHouseFilter) or {}
  if parsed.quality then
    for _, filter in ipairs(Syntax.QualityFilters(parsed.quality)) do
      query.filters[#query.filters + 1] = filter
    end
  end
  if parsed.usable and f.UsableOnly then
    query.filters[#query.filters + 1] = f.UsableOnly
  end
  if parsed.exact then
    query.exact = true
    if f.ExactMatch then
      query.filters[#query.filters + 1] = f.ExactMatch
    end
  end
  if parsed.minLevel then
    query.minLevel = parsed.minLevel
    query.maxLevel = parsed.maxLevel or query.maxLevel or 0
  end
  return query
end

-- The item level of a result row (its key, or the game's item data).
local function ItemLevel(row)
  local key = row.itemKey
  local level = key and tonumber(ns.Compat.Plain(key.itemLevel))
  if level and level > 0 then
    return level
  end
  local basics = ns.Compat.GetItemBasics(row.itemID)
  return basics and basics.itemLevel or nil
end

-- Keeps the rows that fit the price and item level parts.
function Syntax.FilterRows(parsed, rows)
  if not (parsed.maxPrice or parsed.minIlvl) then
    return rows
  end
  local out = {}
  for _, row in ipairs(rows or {}) do
    local ok = true
    if parsed.maxPrice and (row.minPrice or math.huge) > parsed.maxPrice then
      ok = false
    end
    if ok and parsed.minIlvl then
      local level = ItemLevel(row)
      ok = level ~= nil and level >= parsed.minIlvl and (not parsed.maxIlvl or level <= parsed.maxIlvl)
    end
    if ok then
      out[#out + 1] = row
    end
  end
  return out
end

---------------------------------------------------------------- recent and favorite searches

Syntax.RECENT_MAX = 15

local function Store()
  local store = ns.Account.Store()
  store.buySearches = store.buySearches or { recent = {}, favorites = {} }
  return store.buySearches
end

-- The searches you saved with a name: { { name =, text = } }, sorted by name. Old saves have none.
local function SavedStore()
  local store = Store()
  if type(store.saved) ~= "table" then
    store.saved = {}
  end
  return store.saved
end

function Syntax.Remember(text)
  text = (text or ""):gsub("^%s+", ""):gsub("%s+$", "")
  if text == "" then
    return
  end
  local recent = Store().recent
  for i = #recent, 1, -1 do
    if recent[i]:lower() == text:lower() then
      table.remove(recent, i)
    end
  end
  table.insert(recent, 1, text)
  while #recent > Syntax.RECENT_MAX do
    table.remove(recent)
  end
end

function Syntax.Recent()
  return Store().recent
end

function Syntax.Favorites()
  return Store().favorites
end

-- Adds the search to the favorites, or takes it out when it is there. Returns true when it is in now.
function Syntax.ToggleFavorite(text)
  text = (text or ""):gsub("^%s+", ""):gsub("%s+$", "")
  if text == "" then
    return false
  end
  local favorites = Store().favorites
  for i, saved in ipairs(favorites) do
    if saved:lower() == text:lower() then
      table.remove(favorites, i)
      return false
    end
  end
  favorites[#favorites + 1] = text
  table.sort(favorites)
  return true
end

function Syntax.IsFavorite(text)
  for _, saved in ipairs(Store().favorites) do
    if saved:lower() == (text or ""):lower() then
      return true
    end
  end
  return false
end

---------------------------------------------------------------- saved searches (a name of yours)

Syntax.SAVED_MAX = 40 -- names in the list
Syntax.NAME_MAX = 40 -- letters in a name

local function Trim(text)
  return type(text) == "string" and (text:gsub("^%s+", ""):gsub("%s+$", "")) or ""
end

-- A name we keep: some text, not too long, no control bytes (they would break the saved file).
local function GoodName(name)
  return name ~= "" and #name <= Syntax.NAME_MAX and not name:find("[%z\1-\31\127]")
end

local function IndexOf(name)
  name = Trim(name):lower()
  for i, saved in ipairs(SavedStore()) do
    if type(saved) == "table" and type(saved.name) == "string" and saved.name:lower() == name then
      return i
    end
  end
  return nil
end

local function SortSaved()
  table.sort(SavedStore(), function(a, b)
    return tostring(a.name):lower() < tostring(b.name):lower()
  end)
end

function Syntax.Saved()
  return SavedStore()
end

-- The search saved under a name (any case), or nil.
function Syntax.FindSaved(name)
  local index = IndexOf(name)
  return index and SavedStore()[index] or nil
end

-- Saves a search under a name; the same name again changes its search. Returns true, or false and
-- why ("SEARCH_SAVED_BAD": no name, a name too long, no search; "SEARCH_SAVED_FULL").
function Syntax.Save(name, text)
  name, text = Trim(name), Trim(text)
  if not GoodName(name) or text == "" then
    return false, "SEARCH_SAVED_BAD"
  end
  local index = IndexOf(name)
  if index then
    SavedStore()[index].text = text
    return true
  end
  if #SavedStore() >= Syntax.SAVED_MAX then
    return false, "SEARCH_SAVED_FULL"
  end
  local saved = SavedStore()
  saved[#saved + 1] = { name = name, text = text }
  SortSaved()
  return true
end

-- Returns true, or false and why ("SEARCH_SAVED_EXISTS": another one has that name; "SEARCH_SAVED_BAD").
function Syntax.RenameSaved(oldName, newName)
  local index = IndexOf(oldName)
  newName = Trim(newName)
  if not index or not GoodName(newName) then
    return false, "SEARCH_SAVED_BAD"
  end
  local other = IndexOf(newName)
  if other and other ~= index then
    return false, "SEARCH_SAVED_EXISTS" -- never over another one (its search would be lost)
  end
  SavedStore()[index].name = newName
  SortSaved()
  return true
end

function Syntax.DeleteSaved(name)
  local index = IndexOf(name)
  if index then
    table.remove(SavedStore(), index)
  end
end
