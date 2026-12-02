-- AuctionDetonator: small helpers (money and time formatting, math).
local _, ns = ...

local Util = {}
ns.Util = Util

local L = ns.L

-- Copper -> "1g 2s 3c" with colors. Never does math on a secret value.
-- The addon keeps the last 30 days of the account (prices, sales, money, worth, the Sniper's and
-- the disenchants' books, the gossip). The Companion app on the PC keeps the whole history.
Util.KEEP_DAYS = 30

-- The game's own coin icons, as tall as the text around them.
Util.GOLD_ICON = "|TInterface\\MoneyFrame\\UI-GoldIcon:0:0:2:0|t"
Util.SILVER_ICON = "|TInterface\\MoneyFrame\\UI-SilverIcon:0:0:2:0|t"
Util.COPPER_ICON = "|TInterface\\MoneyFrame\\UI-CopperIcon:0:0:2:0|t"

local function Gold(amount)
  return string.format("|cffffd700%d|r", amount) .. Util.GOLD_ICON
end

local function Silver(amount)
  return string.format("|cffc7c7cf%d|r", amount) .. Util.SILVER_ICON
end

local function Copper(amount)
  return string.format("|cffeda55f%d|r", amount) .. Util.COPPER_ICON
end

-- The Gamepad UI is on (Compat.IsGamepadUI) and no controller button reached our frames yet
-- (UI/Gamepad.lua): the game's own windows stay in sight. Said once a session in the chat, or again
-- when you click for our window (force).
local gamepadSaid = false
function Util.GamepadNote(force)
  if gamepadSaid and not force then
    return
  end
  gamepadSaid = true
  if ns.Print and ns.L then
    ns.Print(ns.L["GAMEPAD_GAME_WINDOWS"])
  end
end

function Util.FormatMoney(copper)
  copper = ns.Compat.Plain(copper)
  if type(copper) ~= "number" then
    return "?"
  end
  copper = math.floor(copper + 0.5)
  local negative = copper < 0
  if negative then
    copper = -copper
  end
  local gold = math.floor(copper / 10000)
  local silver = math.floor((copper % 10000) / 100)
  local cents = copper % 100

  local parts = {}
  if gold > 0 then
    parts[#parts + 1] = Gold(gold)
  end
  if gold > 0 or silver > 0 then
    parts[#parts + 1] = Silver(silver)
  end
  parts[#parts + 1] = Copper(cents)

  local text = table.concat(parts, " ")
  if negative then
    text = "-" .. text
  end
  return text
end

-- Money as plain text, with the game's own unit letters ("12g 30s 5c"): for a letter's subject,
-- where colors and icons cannot go.
function Util.PlainMoney(copper)
  copper = ns.Compat.Plain(copper)
  if type(copper) ~= "number" then
    return "?"
  end
  copper = math.max(0, math.floor(copper + 0.5))
  local function Unit(symbol, fallback)
    symbol = ns.Compat.Plain(symbol)
    return type(symbol) == "string" and symbol ~= "" and symbol or fallback
  end
  local gold = math.floor(copper / 10000)
  local silver = math.floor((copper % 10000) / 100)
  local parts = {}
  if gold > 0 then
    parts[#parts + 1] = gold .. Unit(GOLD_AMOUNT_SYMBOL, "g")
  end
  if silver > 0 then
    parts[#parts + 1] = silver .. Unit(SILVER_AMOUNT_SYMBOL, "s")
  end
  if copper % 100 > 0 or #parts == 0 then
    parts[#parts + 1] = (copper % 100) .. Unit(COPPER_AMOUNT_SYMBOL, "c")
  end
  return table.concat(parts, " ")
end

-- Money for a table column: two units at most ("186g 30s", "39s 50c") and only gold from 100g up
-- ("56998g"), so a big price fits its column.
function Util.FormatMoneyShort(copper)
  copper = ns.Compat.Plain(copper)
  if type(copper) ~= "number" then
    return "?"
  end
  copper = math.floor(copper + 0.5)
  local sign = copper < 0 and "-" or ""
  copper = math.abs(copper)
  local gold = math.floor(copper / 10000)
  local silver = math.floor((copper % 10000) / 100)
  local cents = copper % 100
  if gold >= 100 then
    return sign .. Gold(gold)
  elseif gold > 0 then
    return sign .. Gold(gold) .. " " .. Silver(silver)
  elseif silver > 0 then
    return sign .. Silver(silver) .. " " .. Copper(cents)
  end
  return sign .. Copper(cents)
end

function Util.FormatAge(seconds)
  if type(seconds) ~= "number" or seconds < 0 then
    return L["AGE_UNKNOWN"]
  end
  if seconds < 60 then
    return L["AGE_NOW"]
  elseif seconds < 3600 then
    return string.format(L["AGE_MINUTES"], math.floor(seconds / 60))
  elseif seconds < 86400 then
    return string.format(L["AGE_HOURS"], math.floor(seconds / 3600))
  end
  return string.format(L["AGE_DAYS"], math.floor(seconds / 86400))
end

-- Median of a plain array of numbers. Returns nil for an empty array.
function Util.Median(values)
  local count = #values
  if count == 0 then
    return nil
  end
  local sorted = {}
  for i = 1, count do
    sorted[i] = values[i]
  end
  table.sort(sorted)
  local middle = math.floor((count + 1) / 2)
  if count % 2 == 1 then
    return sorted[middle]
  end
  return math.floor((sorted[middle] + sorted[middle + 1]) / 2)
end

-- "Sells 12/day, post 4" from the scans of the last 48 hours, or nil when they are too few.
function Util.SalesText(itemID)
  local suggestion, perDay = ns.DB.SuggestedQuantity(itemID)
  if not suggestion then
    return nil
  end
  return string.format(ns.L["SALES_PER_DAY"], math.floor(perDay + 0.5), suggestion), suggestion, perDay
end
