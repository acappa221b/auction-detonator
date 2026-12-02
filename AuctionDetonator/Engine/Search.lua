-- AuctionDetonator: smart item search. Gives every item name a score for what you typed,
-- so the best match comes first, then names closer and closer to what you wrote.
-- It also forgives typos: "Cooper Ore" still finds "Copper Ore".
--
--   1000  same name
--    900  name starts with what you typed
--    700  every word you typed starts a word of the name
--    500  the name contains what you typed
--   <400  close words (typos), by how close they are
--      0  no match
local _, ns = ...

local Search = {}
ns.Search = Search

Search.FUZZY_MIN = 0.6 -- how close a typo word must be (0..1)

-- Accents out, lower case, so "Minério" matches "minerio".
local ACCENTS = {
  ["á"] = "a", ["à"] = "a", ["â"] = "a", ["ã"] = "a", ["ä"] = "a",
  ["é"] = "e", ["è"] = "e", ["ê"] = "e", ["ë"] = "e",
  ["í"] = "i", ["ì"] = "i", ["î"] = "i", ["ï"] = "i",
  ["ó"] = "o", ["ò"] = "o", ["ô"] = "o", ["õ"] = "o", ["ö"] = "o",
  ["ú"] = "u", ["ù"] = "u", ["û"] = "u", ["ü"] = "u",
  ["ç"] = "c", ["ñ"] = "n",
  ["Á"] = "a", ["À"] = "a", ["Â"] = "a", ["Ã"] = "a", ["Ä"] = "a",
  ["É"] = "e", ["È"] = "e", ["Ê"] = "e", ["Ë"] = "e",
  ["Í"] = "i", ["Ì"] = "i", ["Î"] = "i", ["Ï"] = "i",
  ["Ó"] = "o", ["Ò"] = "o", ["Ô"] = "o", ["Õ"] = "o", ["Ö"] = "o",
  ["Ú"] = "u", ["Ù"] = "u", ["Û"] = "u", ["Ü"] = "u",
  ["Ç"] = "c", ["Ñ"] = "n",
}

function Search.Normalize(text)
  if type(text) ~= "string" then
    return ""
  end
  text = text:gsub("[\195][\128-\191]", ACCENTS)
  -- Typographic punctuation is a space; any other non-ASCII letter stays (Russian, Chinese, Korean).
  text = text:gsub("\194[\128-\191]", " "):gsub("\226\128[\128-\191]", " ")
  text = text:lower():gsub("[^%w\128-\255]+", " ")
  return (text:gsub("^%s+", ""):gsub("%s+$", ""))
end

local function Words(normalized)
  local words = {}
  for word in normalized:gmatch("%S+") do
    words[#words + 1] = word
  end
  return words
end

-- Edit distance between two short strings.
function Search.Distance(a, b)
  local la, lb = #a, #b
  if la == 0 then
    return lb
  elseif lb == 0 then
    return la
  end
  local previous = {}
  for j = 0, lb do
    previous[j] = j
  end
  for i = 1, la do
    local current = { [0] = i }
    local ca = a:byte(i)
    for j = 1, lb do
      local cost = (ca == b:byte(j)) and 0 or 1
      current[j] = math.min(previous[j] + 1, current[j - 1] + 1, previous[j - 1] + cost)
    end
    previous = current
  end
  return previous[lb]
end

local function Similarity(a, b)
  local longest = math.max(#a, #b)
  if longest == 0 then
    return 1
  end
  return 1 - Search.Distance(a, b) / longest
end

-- Score of one name for a query. Both are raw text.
function Search.Score(query, name)
  local q = Search.Normalize(query)
  local n = Search.Normalize(name)
  if q == "" then
    return 1
  end
  if n == "" then
    return 0
  end
  if n == q then
    return 1000
  end
  if n:sub(1, #q) == q then
    return math.max(800, 900 - (#n - #q))
  end

  local qWords, nWords = Words(q), Words(n)
  local allPrefix = true
  for _, qw in ipairs(qWords) do
    local found = false
    for _, nw in ipairs(nWords) do
      if nw:sub(1, #qw) == qw then
        found = true
        break
      end
    end
    if not found then
      allPrefix = false
      break
    end
  end
  if allPrefix then
    return math.max(600, 700 - (#nWords - #qWords) * 10)
  end

  if n:find(q, 1, true) then
    return math.max(450, 500 - (#n - #q))
  end

  -- Typos: every word you typed must be close to some word of the name.
  local total = 0
  for _, qw in ipairs(qWords) do
    local best = 0
    for _, nw in ipairs(nWords) do
      local sim = Similarity(qw, nw)
      if #qw < #nw then
        sim = math.max(sim, Similarity(qw, nw:sub(1, #qw)) - 0.05)
      end
      if sim > best then
        best = sim
      end
    end
    if best < Search.FUZZY_MIN then
      return 0
    end
    total = total + best
  end
  local average = total / #qWords
  local extraWords = math.max(0, #nWords - #qWords)
  return math.max(1, math.floor(400 * average) - extraWords * 10)
end

-- Sorts rows by score for `query`. nameOf(row) gives the name. Rows with score 0 are dropped
-- when a query was typed. Ties: shorter names first, then cheaper.
function Search.Rank(query, rows, nameOf)
  local ranked = {}
  local hasQuery = Search.Normalize(query) ~= ""
  for _, row in ipairs(rows or {}) do
    local name = nameOf(row) or ""
    local score = Search.Score(query, name)
    if score == 0 and name:find("^item:%d+$") then
      score = 1
    end
    if score > 0 or not hasQuery then
      row.score, row.sortName = score, name
      ranked[#ranked + 1] = row
    end
  end
  table.sort(ranked, function(a, b)
    if a.score ~= b.score then
      return a.score > b.score
    end
    if #a.sortName ~= #b.sortName then
      return #a.sortName < #b.sortName
    end
    return (a.minPrice or 0) < (b.minPrice or 0)
  end)
  return ranked
end

---------------------------------------------------------------- name catalog

-- Every item name we have seen, in the client language. The search uses it to find items
-- the game's own search misses (typos). Names are saved so the catalog grows with play.
local function Names()
  local store = AUCTIONDETONATOR_DB.names
  local locale = GetLocale()
  if not store or store.locale ~= locale then
    store = { locale = locale, map = {} }
    AUCTIONDETONATOR_DB.names = store
  end
  return store.map
end

function Search.Remember(itemID, name)
  if itemID and type(name) == "string" and name ~= "" then
    Names()[itemID] = name
  end
end

-- The item ID of an exact name (the auction mail gives names only), or nil.
local byName, byNameSize = nil, -1
function Search.IDByName(name)
  if type(name) ~= "string" or name == "" then
    return nil
  end
  local names = Names()
  local size = 0
  for _ in pairs(names) do
    size = size + 1
  end
  if not byName or size ~= byNameSize then
    byName, byNameSize = {}, size
    for itemID, itemName in pairs(names) do
      byName[itemName] = itemID
    end
  end
  return byName[name]
end

function Search.NameOf(itemID)
  local name = Names()[itemID]
  if name then
    return name
  end
  name = ns.Compat.GetItemName(itemID)
  if name then
    Names()[itemID] = name
  end
  return name
end

-- Best catalog matches: { {itemID, score}, ... }, best first.
function Search.FindInCatalog(query, limit, minScore)
  limit, minScore = limit or 30, minScore or 1
  local found = {}
  local seen = {}
  local function Try(itemID, name)
    if seen[itemID] or not name then
      return
    end
    seen[itemID] = true
    local score = Search.Score(query, name)
    if score >= minScore then
      found[#found + 1] = { itemID = itemID, score = score, name = name }
    end
  end
  for itemID, name in pairs(Names()) do
    Try(itemID, name)
  end
  for itemID in pairs(ns.DB.GetItems()) do
    if not seen[itemID] then
      Try(itemID, ns.Compat.GetItemName(itemID))
    end
  end
  table.sort(found, function(a, b)
    if a.score ~= b.score then
      return a.score > b.score
    end
    return #a.name < #b.name
  end)
  for i = #found, limit + 1, -1 do
    found[i] = nil
  end
  return found
end
