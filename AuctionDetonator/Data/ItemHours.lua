-- Auction Detonator: the hourly pattern of one item, worked out once and kept (docs/PLANO-GRAFICO-HORARIO.md,
-- phase 4, 02/12/2026). The chart (Hours, 7d·h, the reset marks), the Buy page (the two cards), the item
-- tooltip and the Buy list ("vs hour") all ask here, so they always say the same thing.
--
-- The data: the market price of each of the last 720 hours (Companion.MarketHistory, from the
-- Companion). The math: the shared engine (Engine/Hourly.lua, the Companion's twin). The clock and the
-- weekly reset: Data/Realm.lua (the PC's clock or the realm's, option hourlyClock).
--
-- One pattern costs a few ms (the engine's sliding windows): the item page and the tooltip work it out
-- at once; a list asks with ItemHours.Peek, which works out a few items each frame and fires
-- "ItemHoursReady" when done (the game never freezes on a long list).
local _, ns = ...

local ItemHours = {}
ns.ItemHours = ItemHours

local HOUR, WEEK = 3600, 7 * 86400
local KEEP = 400        -- patterns kept; over that, the oldest half goes
local FRAME_BUDGET = 0.008 -- seconds of work per frame for a list
ItemHours.USUAL = 0.02  -- under 2% up or down is "the usual" (the same as the Companion)
ItemHours.RESET_SHARE = 0.75 -- the reset line in the tooltip: this share of the weeks agree
ItemHours.RESET_MIN = 0.03   -- and it moves the price at least 3%

local kept, count = {}, 0
local queue, queued = {}, {}
local worker

local function ClockKey()
  local options = ns.Realm and ns.Realm.EngineOptions() or {}
  return (ns.Config.Get("hourlyClock") or "pc") .. ":" .. tostring(options.resetAnchor or 0), options
end

local function Forget()
  kept, count = {}, 0
end
ItemHours.Forget = Forget

local function MedianOf(values)
  return ns.Hourly.Median(values)
end

-- Works out an item's pattern now (no cache check). nil when the Companion has no history of it.
local function Compute(itemID, series, key, options)
  local Hourly = ns.Hourly
  local points = Hourly.FromSeries(series)
  if #points == 0 then
    return nil
  end
  local pattern = Hourly.Pattern(points, options)
  local last = points[#points]
  -- The day x hour map from the house's 13 weeks, once they are more than the 30 days (phase 6).
  local long = ns.Companion.LongGrid and ns.Companion.LongGrid(itemID)
  local longWeeks
  if long and long.weeks > pattern.weeks then
    pattern.grid = Hourly.LongGrid(pattern, long.values, long.counts, options.offset(time()))
    longWeeks = long.weeks
  end
  local week = {}
  for _, p in ipairs(points) do
    if p.t > last.t - WEEK then
      week[#week + 1] = p.v
    end
  end
  local offset = options.offset(last.t)
  local reference = MedianOf(week)
  local usual
  if Hourly.HasUsualAt(pattern, last.t, offset) and Hourly.Finite(reference) then
    usual = math.floor(Hourly.UsualAt(pattern, last.t, offset, reference) + 0.5)
  end
  local effects = {}
  for i, r in ipairs(pattern.resets) do
    effects[i] = r.effect
  end
  local entry = {
    itemID = itemID, text = series.text, t0 = series.t0, key = key,
    pattern = pattern, points = points, reference = reference,
    now = { t = last.t, price = last.v, usual = usual, dev = usual and usual > 0 and math.log(last.v / usual) or nil },
    resetEffect = #effects > 0 and MedianOf(effects) or nil,
    resetTotal = #effects,
    longWeeks = longWeeks,
  }
  local down = 0
  for _, e in ipairs(effects) do
    if e < 0 then
      down = down + 1
    end
  end
  entry.resetDown = down
  return entry
end

local function Keep(itemID, entry)
  if not kept[itemID] then
    count = count + 1
  end
  kept[itemID] = entry or false
  if count > KEEP then
    local n = 0
    for id in pairs(kept) do
      n = n + 1
      if n > KEEP / 2 then
        break
      end
      kept[id] = nil
    end
    count = 0
    for _ in pairs(kept) do
      count = count + 1
    end
  end
end

-- The kept pattern when it still matches the history and the clock; `fresh` = false when not.
local function Held(itemID, series, key)
  local entry = kept[itemID]
  if entry == nil then
    return nil, false
  end
  if entry == false then
    return nil, series == nil
  end
  return entry, series ~= nil and entry.text == series.text and entry.t0 == series.t0 and entry.key == key
end

-- The pattern of an item, worked out now when needed: { pattern, points, now = { t, price, usual, dev },
-- resetEffect, resetTotal, resetDown, reference, longWeeks } or nil (no hourly prices for it).
-- longWeeks: the day x hour map comes from the house's long grid of that many weeks.
function ItemHours.Of(itemID)
  itemID = tonumber(itemID)
  if not (itemID and ns.Hourly and ns.Companion and ns.Companion.MarketHistory) then
    return nil
  end
  local series = ns.Companion.MarketHistory(itemID)
  local key, options = ClockKey()
  local entry, fresh = Held(itemID, series, key)
  if fresh then
    return entry
  end
  if not series then
    Keep(itemID, false)
    return nil
  end
  entry = Compute(itemID, series, key, options)
  Keep(itemID, entry)
  return entry
end

local function Work()
  local stop = (debugprofilestop and debugprofilestop() or 0) + FRAME_BUDGET * 1000
  local done = 0
  while #queue > 0 do
    local itemID = table.remove(queue, 1)
    queued[itemID] = nil
    ItemHours.Of(itemID)
    done = done + 1
    if debugprofilestop then
      if debugprofilestop() >= stop then
        break
      end
    elseif done >= 4 then
      break
    end
  end
  if #queue == 0 then
    worker:SetScript("OnUpdate", nil)
    ns.Events.Fire("ItemHoursReady")
  end
end

-- The pattern if it is ready; otherwise nil, and it is worked out in the next frames ("ItemHoursReady"
-- says when). The second value is true while it is still being worked out.
function ItemHours.Peek(itemID)
  itemID = tonumber(itemID)
  if not (itemID and ns.Companion and ns.Companion.MarketHistory) then
    return nil, false
  end
  local series = ns.Companion.MarketHistory(itemID)
  local key = ClockKey()
  local entry, fresh = Held(itemID, series, key)
  if fresh then
    return entry, false
  end
  if not series then
    Keep(itemID, false)
    return nil, false
  end
  if not queued[itemID] then
    queued[itemID] = true
    queue[#queue + 1] = itemID
    worker = worker or CreateFrame("Frame")
    worker:SetScript("OnUpdate", Work)
  end
  return nil, true
end

---------------------------------------------------------------- buy at one hour, sell at another

-- What an item makes when bought at its cheap hours and sold at its dear ones (the Opportunities tab),
-- only when the pattern is steady: { buyStart, sellStart, hours, buy, sell, spread, profit, agree,
-- total } or nil. buy and sell: the usual price of each window (the median of the last week moved by the
-- window); profit: one unit sold less the auction house cut and the deposit, minus what it cost.
function ItemHours.Flip(entry, cut, deposit)
  if not ItemHours.Steady(entry) or not (entry.reference and entry.reference > 0) then
    return nil
  end
  local cheap, dear = entry.pattern.cheapest, entry.pattern.dearest
  local buy = math.floor(entry.reference * math.exp(cheap.dev) + 0.5)
  local sell = math.floor(entry.reference * math.exp(dear.dev) + 0.5)
  return {
    buyStart = cheap.start, sellStart = dear.start, hours = cheap.hours or 3,
    buy = buy, sell = sell, spread = math.exp(dear.dev - cheap.dev) - 1,
    profit = math.floor(sell * (1 - (cut or 0)) - (deposit or 0) - buy),
    agree = math.min(cheap.weeksAgree, dear.weeksAgree), total = math.max(cheap.weeksTotal, dear.weeksTotal),
  }
end

---------------------------------------------------------------- what the screens say

-- A log difference as a whole percent: -0.094 -> -9.
function ItemHours.Pct(dev)
  return math.floor((math.exp(dev) - 1) * 100 + 0.5)
end

-- "+6%", "−9%" (a real minus sign), "0%".
function ItemHours.PctText(dev)
  local p = ItemHours.Pct(dev)
  if p > 0 then
    return "+" .. p .. "%"
  elseif p < 0 then
    return "\226\136\146" .. (-p) .. "%"
  end
  return "0%"
end

-- "cheaper", "dearer" or "usual" (under 2% either way).
function ItemHours.Tone(dev)
  if not (dev and dev == dev) then
    return "usual"
  end
  local share = math.exp(dev) - 1
  if share <= -ItemHours.USUAL then
    return "cheaper"
  elseif share >= ItemHours.USUAL then
    return "dearer"
  end
  return "usual"
end

local function hh(h)
  return string.format("%02d", h % 24)
end
ItemHours.HH = hh

-- "04–07h": a window of the engine (start hour, 3 hours long).
function ItemHours.Range(start, hours)
  return hh(start) .. "\226\128\147" .. hh(start + (hours or 3)) .. "h"
end

-- The windows only when the pattern repeats week after week (the engine's gate).
function ItemHours.Steady(entry)
  return entry ~= nil and entry.pattern.gate == "ok" and entry.pattern.cheapest ~= nil and entry.pattern.dearest ~= nil
end

-- The reset's usual effect, only when most weeks agree and it is big enough: effect, weeks agreeing, weeks.
function ItemHours.SteadyReset(entry)
  if not (entry and entry.resetEffect and entry.resetTotal >= 2) then
    return nil
  end
  local effect = entry.resetEffect
  if math.abs(math.exp(effect) - 1) < ItemHours.RESET_MIN then
    return nil
  end
  local agree = effect > 0 and entry.pattern.resetUp or entry.resetDown
  if agree < math.ceil(ItemHours.RESET_SHARE * entry.resetTotal) then
    return nil
  end
  return effect, agree, entry.resetTotal
end

-- Why there is no steady pattern, in words (no Companion talk: the data may come from anywhere).
function ItemHours.GateText(entry)
  local L = ns.L
  if not entry then
    return L["HOURS_NONE"]
  end
  local gate = entry.pattern.gate
  if gate == "few-weeks" then
    return L["HOURS_GATE_WEEKS"]
  elseif gate == "small" then
    return L["HOURS_GATE_SMALL"]
  elseif gate == "inconsistent" then
    return L["HOURS_GATE_MIXED"]
  end
  return ""
end

-- The local hour and day of the week (0 = Sunday) of a moment, on the chosen clock.
function ItemHours.Slot(t)
  local offset = ns.Realm and ns.Realm.Offset(t) or 0
  return ns.Hourly.LocalSlot(t, offset)
end

-- The short name of a day of the week (0 = Sunday), in the player's language.
function ItemHours.DayName(weekday)
  return ns.L["HOURS_DAY_" .. weekday]
end

-- New prices from the Companion, or another clock: work everything out again.
ns.Events.On("ConfigChanged", function(key)
  if key == "hourlyClock" then
    Forget()
  end
end)

ItemHours.HOUR = HOUR
