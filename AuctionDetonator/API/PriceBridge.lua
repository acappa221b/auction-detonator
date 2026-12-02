-- Auction Detonator: our prices for the other addons. Most profession, loot and bag addons read
-- auction prices from one of two public APIs: Auctionator's (`Auctionator.API.v1`) or
-- TradeSkillMaster's (`TSM_API`). With that addon turned off, we answer the same questions with our
-- prices, under the same name: a small table with only those functions (written by us from the APIs'
-- public descriptions and from how other addons call them; no code of Auctionator or TSM).
-- Rules (docs/REGRAS.md, rule 6):
--   * only when the real addon is not here: turned off, or turned on but not loaded by the game once
--     the login is over (made for another version of the game, a missing part, an error at load:
--     nobody would answer). The real one is never touched;
--   * a table we did not make is never replaced, and ours goes away when the real one is turned on;
--   * a price is never 0: nil when we do not know it (other addons read 0 as "no price");
--   * nothing raises an error: a wrong argument gives nil;
--   * no search, list or inner part of TSM (groups answer "none"); Auctionator's shopping list and
--     search answer only for Mastercraft's tracker (it was the first user of this bridge, 10/11/2026).
-- Its line in the Feature Toggle: "priceBridge" (on).
local _, ns = ...

local Bridge = {}
ns.PriceBridge = Bridge

local updateCallbacks = {}

-- The addon is on, or turned on and loading after us.
local function EnableState(name)
  if C_AddOns and C_AddOns.IsAddOnLoaded and ns.Compat.Plain(C_AddOns.IsAddOnLoaded(name)) == true then
    return true
  end
  if C_AddOns and C_AddOns.GetAddOnEnableState then
    local who = UnitName and ns.Compat.Plain(UnitName("player")) or nil
    local ok, state = pcall(C_AddOns.GetAddOnEnableState, name, who)
    return ok and (tonumber(ns.Compat.Plain(state)) or 0) > 0
  end
  return false
end
Bridge.EnableState = EnableState

-- Until the login is over, an addon turned on may still load after us (we load first, by our name).
Bridge.afterLogin = false

local function Loaded(name)
  return C_AddOns and C_AddOns.IsAddOnLoaded and ns.Compat.Plain(C_AddOns.IsAddOnLoaded(name)) == true or false
end

-- It loads only when something asks for it: it can come at any time, the login over or not.
local function OnDemand(name)
  if not (C_AddOns and C_AddOns.IsAddOnLoadOnDemand) then
    return false
  end
  local ok, value = pcall(C_AddOns.IsAddOnLoadOnDemand, name)
  return ok and ns.Compat.Plain(value) == true
end

-- The real addon answers, or will. Turned on is not the same as here: an addon turned on that the
-- game did not load answers nothing, and the addons that read its prices would get none (18/11/2026:
-- OneForAll said "Auctionator is not installed" with Auctionator ticked in the addon list).
local function RealOneComes(name)
  if Loaded(name) then
    return true
  end
  if not EnableState(name) then
    return false
  end
  return not Bridge.afterLogin or OnDemand(name)
end
Bridge.RealOneComes = RealOneComes

-- An item ID from a number, an item link, a "item:123" string or a TSM item string ("i:123:...").
local function ItemIDOf(value)
  value = ns.Compat.Plain(value) -- a secret value (in combat) is no item for us
  local id = tonumber(value)
  if not id and type(value) == "string" then
    id = tonumber(value:match("item:(%d+)") or value:match("^i:(%d+)"))
  end
  return id
end
Bridge.ItemIDOf = ItemIDOf

local function Positive(value)
  value = type(value) == "number" and math.floor(value) or nil
  return value and value >= 1 and value or nil
end

---------------------------------------------------------------- what we know of an item

-- The lowest price seen of one, from your scans (or the community's).
local function LowestPrice(itemID)
  return Positive((ns.DB.GetLatest(itemID)))
end

-- What it really sold for (the market value), else the lowest price seen.
local function MarketPrice(itemID)
  return Positive((ns.DB.GetMarketValue(itemID))) or LowestPrice(itemID)
end

local function AgeInDays(itemID)
  local price, seenAt = ns.DB.GetLatest(itemID)
  if not (price and seenAt) then
    return nil
  end
  return math.max(0, math.floor((time() - seenAt) / 86400))
end

local function VendorSell(itemID)
  return Positive(ns.Compat.GetVendorPrice(itemID))
end

local function VendorBuy(itemID)
  return Positive(ns.Vendors and ns.Vendors.BuyPrice and ns.Vendors.BuyPrice(itemID))
end

local function DisenchantValue(itemID)
  return ns.Disenchant and ns.Disenchant.Value and Positive((ns.Disenchant.Value(itemID))) or nil
end

local function SoldPerDay(itemID)
  local _, units = ns.DB.GetSold(itemID, 7)
  return units and units > 0 and units / 7 or nil
end

---------------------------------------------------------------- Auctionator.API.v1

local A = {}
Bridge.Auctionator = A

function A.GetAuctionPriceByItemID(_, itemID)
  local id = ItemIDOf(itemID)
  return id and LowestPrice(id) or nil
end

function A.GetAuctionPriceByItemLink(caller, itemLink)
  return A.GetAuctionPriceByItemID(caller, ItemIDOf(itemLink))
end

-- How many days ago that price was seen (0 = today).
function A.GetAuctionAgeByItemID(_, itemID)
  local id = ItemIDOf(itemID)
  return id and AgeInDays(id) or nil
end

function A.GetAuctionAgeByItemLink(caller, itemLink)
  return A.GetAuctionAgeByItemID(caller, ItemIDOf(itemLink))
end

-- Our prices are always for the item itself.
function A.IsAuctionDataExactByItemID()
  return true
end
A.IsAuctionDataExactByItemLink = A.IsAuctionDataExactByItemID

function A.GetVendorPriceByItemID(_, itemID)
  local id = ItemIDOf(itemID)
  return id and VendorSell(id) or nil
end

function A.GetVendorPriceByItemLink(caller, itemLink)
  return A.GetVendorPriceByItemID(caller, ItemIDOf(itemLink))
end

function A.GetDisenchantPriceByItemID(_, itemID)
  local id = ItemIDOf(itemID)
  return id and DisenchantValue(id) or nil
end

function A.GetDisenchantPriceByItemLink(caller, itemLink)
  return A.GetDisenchantPriceByItemID(caller, ItemIDOf(itemLink))
end

-- Called back after each of our scans and each import of community prices.
function A.RegisterForDBUpdate(_, callback)
  if type(callback) == "function" then
    updateCallbacks[#updateCallbacks + 1] = callback
  end
end

-- Mastercraft's tracker: "Search all missing". The list goes to our Goblin Lists, searched in Buy.
local QTY_MARK = "\t"
function A.ConvertToSearchString(_, term)
  if type(term) ~= "table" or type(term.searchString) ~= "string" then
    return nil
  end
  return term.searchString .. QTY_MARK .. (tonumber(term.quantity) or 1)
end

function A.CreateShoppingList(_, listName, terms)
  if type(listName) ~= "string" or type(terms) ~= "table" or not ns.Lists then
    return
  end
  if ns.Lists.Get(listName) then
    ns.Lists.Delete(listName) -- the list of now, not added to the last one
  end
  for _, term in ipairs(terms) do
    local name, qty = tostring(term):match("^(.-)" .. QTY_MARK .. "(%d+)$")
    name = (name or tostring(term)):gsub('^"(.*)"$', "%1")
    local itemID = ns.Search.IDByName(name)
    if itemID then
      ns.Lists.Add(listName, itemID, tonumber(qty) or 1)
    end
  end
end

local function Search(caller, names)
  if not (ns.ahOpen and ns.BuyTab) then
    return
  end
  local listName = ns.Mastercraft and ns.Mastercraft.NAME
  if listName and caller == listName and ns.Lists and ns.Lists.Get(listName) and ns.BuyTab.UseList then
    ns.Tabs.Show("buy")
    ns.BuyTab.UseList(listName)
  elseif type(names) == "table" and names[1] then
    ns.BuyTab.ShowAndSearch(names[1])
  end
end
A.MultiSearchExact = Search
A.MultiSearch = Search
A.MultiSearchAdvanced = Search

-- Other names of the public API: harmless answers, so a caller never meets a missing function.
function A.ConvertFromSearchString(_, searchString)
  return type(searchString) == "string" and { searchString = searchString } or nil
end

function A.GetShoppingListItems(_, listName)
  local list = type(listName) == "string" and ns.Lists and ns.Lists.Get(listName)
  local out = {}
  for _, item in ipairs(list and list.items or {}) do
    out[#out + 1] = ns.Search.NameOf(item.id) or ("item:" .. item.id)
  end
  return out
end

function A.GetShoppingListNames()
  return ns.Lists and ns.Lists.Names and ns.Lists.Names() or {}
end

---------------------------------------------------------------- TSM_API

local T = {}
Bridge.TSM = T

-- "i:12345" for an item (link, item string, ID); nil when it is no item.
function T.ToItemString(item)
  local id = ItemIDOf(item)
  return id and ("i:" .. id) or nil
end

-- The price sources we can answer, by their lower-case names.
local SOURCES = {
  dbminbuyout = LowestPrice,
  dbrecent = LowestPrice,
  dbmarket = MarketPrice,
  dbhistorical = MarketPrice,
  dbregionmarketavg = MarketPrice,
  dbregionhistorical = MarketPrice,
  dbregionsaleavg = MarketPrice,
  dbregionminbuyoutavg = LowestPrice,
  dbregionsoldperday = SoldPerDay,
  vendorsell = VendorSell,
  vendorbuy = VendorBuy,
  destroy = DisenchantValue,
}
Bridge.SOURCES = SOURCES

local FUNCTIONS = {
  first = function(values)
    for i = 1, values.n do
      if values[i] then
        return values[i]
      end
    end
    return nil
  end,
  min = function(values)
    local best
    for i = 1, values.n do
      if values[i] and (not best or values[i] < best) then
        best = values[i]
      end
    end
    return best
  end,
  max = function(values)
    local best
    for i = 1, values.n do
      if values[i] and (not best or values[i] > best) then
        best = values[i]
      end
    end
    return best
  end,
  avg = function(values)
    local sum, count = 0, 0
    for i = 1, values.n do
      if values[i] then
        sum, count = sum + values[i], count + 1
      end
    end
    return count > 0 and sum / count or nil
  end,
}

-- A small reader for price texts: sources, numbers (10g 5s 3c, 50%), + - * /, ( ), and
-- first() min() max() avg(). Returns the value (nil when a source has no data), or nil and an
-- error text when the text is not a price text.
local function Tokens(text)
  local list, i = {}, 1
  text = text:lower()
  while i <= #text do
    local c = text:sub(i, i)
    if c:match("%s") then
      i = i + 1
    elseif c:match("[%+%-%*/%(%),%%]") then
      list[#list + 1] = c
      i = i + 1
    elseif c:match("[%d%.]") then
      -- A number, or money in one or more units: "10g 5s 3c", "10g5s3c", "1g50" (the rest in copper).
      local total = 0
      while true do
        local number = text:match("^[%d%.]+", i)
        local value = number and tonumber(number)
        if not value then
          return nil, "bad number"
        end
        i = i + #number
        local unit = text:match("^[gsc]%f[^%a]", i)
        if not unit then
          total = total + value
          break
        end
        total = total + value * (unit == "g" and 10000 or unit == "s" and 100 or 1)
        i = i + 1
        local after = text:match("^%s*()", i)
        if text:match("^[%d%.]+[gsc]%f[^%a]", after) then
          i = after -- "10g 5s": the next unit belongs to the same money
        elseif not text:match("^[%d%.]", i) then -- "1g50": the rest in copper
          break
        end
      end
      list[#list + 1] = { number = total }
    elseif c:match("[%a_]") then
      local word = text:match("^[%w_]+", i)
      i = i + #word
      list[#list + 1] = { word = word }
    else
      return nil, "unexpected '" .. c .. "'"
    end
  end
  return list
end

local function Evaluate(text, itemID)
  local tokens, err = Tokens(text)
  if not tokens then
    return nil, err
  end
  local pos = 1
  local Expression
  local function Peek()
    return tokens[pos]
  end
  local function Factor()
    local token = tokens[pos]
    if token == "(" then
      pos = pos + 1
      local value, bad = Expression()
      if bad then
        return nil, bad
      end
      if tokens[pos] ~= ")" then
        return nil, "missing )"
      end
      pos = pos + 1
      return value
    elseif token == "-" then
      pos = pos + 1
      local value, bad = Factor()
      return value and -value or nil, bad
    elseif type(token) == "table" and token.number then
      pos = pos + 1
      if tokens[pos] == "%" then -- "50% dbmarket": a share of what follows
        pos = pos + 1
        local follow = tokens[pos]
        if follow == nil or follow == ")" or follow == "," or follow == "+" or follow == "-" or follow == "*"
          or follow == "/" then
          return token.number / 100 -- "dbmarket * 50%": a share alone
        end
        local value, bad = Factor()
        return value and value * token.number / 100 or nil, bad
      end
      return token.number
    elseif type(token) == "table" and token.word then
      pos = pos + 1
      local fn = FUNCTIONS[token.word]
      if fn then
        if tokens[pos] ~= "(" then
          return nil, "missing ( after " .. token.word
        end
        pos = pos + 1
        local values = { n = 0 }
        while tokens[pos] ~= ")" do
          local value, bad = Expression()
          if bad then
            return nil, bad
          end
          values.n = values.n + 1
          values[values.n] = value
          if tokens[pos] == "," then
            pos = pos + 1
          elseif tokens[pos] ~= ")" then
            return nil, "missing )"
          end
        end
        pos = pos + 1
        return fn(values)
      end
      local source = SOURCES[token.word]
      if not source then
        return nil, "unknown price source " .. token.word
      end
      return source(itemID)
    end
    return nil, "unexpected end"
  end
  local function Term()
    local value, bad = Factor()
    if bad then
      return nil, bad
    end
    while Peek() == "*" or Peek() == "/" do
      local op = tokens[pos]
      pos = pos + 1
      local right
      right, bad = Factor()
      if bad then
        return nil, bad
      end
      if value and right then
        value = op == "*" and value * right or (right ~= 0 and value / right or nil)
      else
        value = nil
      end
    end
    return value
  end
  function Expression()
    local value, bad = Term()
    if bad then
      return nil, bad
    end
    while Peek() == "+" or Peek() == "-" do
      local op = tokens[pos]
      pos = pos + 1
      local right
      right, bad = Term()
      if bad then
        return nil, bad
      end
      value = (value and right) and (op == "+" and value + right or value - right) or nil
    end
    return value
  end
  local value, bad = Expression()
  if bad then
    return nil, bad
  end
  if pos <= #tokens then
    return nil, "unexpected text after the price"
  end
  return value
end

-- The value of a price text for an item, in copper; nil when unknown; nil and a message when the
-- text is not a price text.
function T.GetCustomPriceValue(text, itemString)
  if type(text) ~= "string" then
    return nil, "no price text"
  end
  local id = ItemIDOf(itemString)
  if not id then
    return nil
  end
  local ok, value, err = pcall(Evaluate, text, id)
  if not ok then
    return nil, "bad price text"
  end
  if err then
    return nil, err
  end
  if type(value) == "number" and value > 0 and value < 1 and text:lower():find("soldperday", 1, true) then
    return value -- a rate of sales, not a price: 0.4 a day is an answer
  end
  return Positive(value)
end

function T.IsCustomPriceValid(text)
  if type(text) ~= "string" then
    return false, "no price text"
  end
  local ok, _, err = pcall(Evaluate, text, 0)
  if not ok or err then
    return false, err or "bad price text"
  end
  return true
end

function T.GetPriceSourceKeys(result)
  result = type(result) == "table" and result or {}
  for key in pairs(SOURCES) do
    result[#result + 1] = key
  end
  table.sort(result)
  return result
end

-- We have no groups: none, never an error.
function T.GetGroupPaths(result)
  return type(result) == "table" and result or {}
end

function T.GetGroupPathByItem()
  return nil
end

function T.FormatGroupPath(path)
  return path
end

function T.SplitGroupPath(path)
  return path
end

function T.GetGroupItems(_, _, result)
  return type(result) == "table" and result or {}
end

function T.GetPriceSourceDescription(key)
  return key
end

function T.GetActiveProfile()
  return "Default"
end

function T.GetProfiles(result)
  result = type(result) == "table" and result or {}
  result[#result + 1] = "Default"
  return result
end

function T.IsUIVisible()
  return false
end

function T.MoneyToString(value)
  return type(value) == "number" and ns.Util.FormatMoney(value) or nil
end

function T.MoneyFromString()
  return nil
end

function T.GetItemLink(itemString)
  local id = ItemIDOf(itemString)
  local link = id and ns.Compat.Plain(select(2, C_Item and C_Item.GetItemInfo and C_Item.GetItemInfo(id)))
  return link
end

-- What this character has: bags, bank, mailbox; and what the account has in all.
local function Mine(itemString)
  local id = ItemIDOf(itemString)
  local inv = id and ns.Account.Me().inventory or {}
  return id, inv
end

function T.GetBagQuantity(itemString)
  local id, inv = Mine(itemString)
  return id and (inv.bags or {})[id] or 0
end

function T.GetBankQuantity(itemString)
  local id, inv = Mine(itemString)
  return id and (inv.bank or {})[id] or 0
end
T.GetReagentBankQuantity = function() return 0 end

function T.GetMailQuantity(itemString)
  local id = ItemIDOf(itemString)
  return id and ns.Mailbox and ns.Mailbox.Incoming and tonumber(ns.Mailbox.Incoming(id)) or 0
end

function T.GetAuctionQuantity()
  return 0
end

function T.GetGuildQuantity()
  return 0
end

-- player (bags + bank + mail), alts, auctions, alts' auctions
function T.GetPlayerTotals(itemString)
  local id = ItemIDOf(itemString)
  if not id then
    return 0, 0, 0, 0
  end
  local player = T.GetBagQuantity(id) + T.GetBankQuantity(id) + T.GetMailQuantity(id)
  local _, alts = ns.Inventory.Split(id)
  local altTotal = 0
  for _, alt in ipairs(alts) do
    altTotal = altTotal + alt.count
  end
  return player, altTotal, 0, 0
end

---------------------------------------------------------------- up or down

local function Ours(value)
  return type(value) == "table" and value.adetoBridge == true
end

function Bridge.IsUp(name)
  if name then
    return Ours(rawget(_G, name))
  end
  return Ours(rawget(_G, "Auctionator")) or Ours(rawget(_G, "TSM_API"))
end

-- Puts each bridge up (or takes it down) for the switch and the addons of now.
function Bridge.Update()
  local on = ns.Features == nil or ns.Features.IsOn("priceBridge")
  for _, bridge in ipairs({
    { name = "Auctionator", addon = "Auctionator", value = function() return { adetoBridge = true, API = { v1 = A } } end },
    { name = "TSM_API", addon = "TradeSkillMaster", value = function()
      local t = { adetoBridge = true }
      for key, fn in pairs(T) do
        t[key] = fn
      end
      return t
    end },
  }) do
    local current = rawget(_G, bridge.name)
    local wanted = on and not RealOneComes(bridge.addon)
    if wanted and current == nil then
      rawset(_G, bridge.name, bridge.value())
    elseif not wanted and Ours(current) then
      rawset(_G, bridge.name, nil)
    end
  end
  return Bridge.IsUp()
end

local function PricesChanged()
  if not Ours(rawget(_G, "Auctionator")) then
    return
  end
  for _, callback in ipairs(updateCallbacks) do
    pcall(callback)
  end
end

-- Before the other addons load (they look for the APIs then): right after our saved settings.
ns.Events.On("AddonLoaded", Bridge.Update)
-- And once more when the login is over: every addon turned on has loaded by now, or never will.
function Bridge.OnLogin()
  Bridge.afterLogin = true
  return Bridge.Update()
end
ns.Events.OnGame("PLAYER_LOGIN", Bridge.OnLogin)
ns.Events.On("MastercraftCompatChanged", Bridge.Update) -- a moment to look again at who is on
ns.Events.On("FeatureChanged", function(id)
  if id == "priceBridge" then
    Bridge.Update()
  end
end)
ns.Events.On("ScanFinished", PricesChanged)
ns.Events.On("CommunityImported", PricesChanged)
