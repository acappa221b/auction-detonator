-- Auction Detonator: the hourly patterns of an item's price (docs/PLANO-GRAFICO-HORARIO.md, phase 1,
-- 02/12/2026). At which hour of the day and on which day of the week the item is usually cheaper or
-- dearer, the cheapest and dearest 3-hour windows, whether that repeats week after week (the gate),
-- and what the weekly reset does to the price.
--
-- The SAME engine as the Companion's (packages/shared/src/hourly.ts): both are tested on the same cases
-- (packages/shared/test/fixtures/hourly-cases.json, read by tools/fake-client.lua), so the addon and
-- the Companion always show the same numbers. Change one, change the other.
--
-- Input: the market price of each hour, { { t = start of the hour (UTC), v = copper }, ... }
-- (Hourly.FromSeries turns Companion.MarketHistory into that). Pure Lua, no game calls.
--
-- The math, in short (the same as the TypeScript):
-- - The HOUR of the day: each hour against the median of the 24 hours around it (12 before, 11
--   after: each hour of the day once), in log. Only hours with 6 readings or more on each side.
-- - The DAY of the week: a 24 h reference moves with a whole cheaper day and hides it, so the
--   weekdays and the 7 x 24 grid use the median of the WEEK around each hour (84 before, 83 after).
-- - Profiles are medians; a grid cell is pulled toward the hour and day profiles; a share is exp(dev) - 1.
local _, ns = ...

local Hourly = {}
ns.Hourly = Hourly

local HOUR, DAY = 3600, 86400
local WEEK = 7 * DAY
local floor, ceil, exp, log = math.floor, math.ceil, math.exp, math.log
local NAN = 0 / 0

-- The weekly reset of each region in UTC (weekday 0 = Sunday), as far as we know. The real one read
-- in the game (Data/Realm.lua) wins: this is only the fallback.
Hourly.RESETS = {
  us = { weekday = 2, hour = 15, minute = 0 },
  eu = { weekday = 3, hour = 4, minute = 0 },
  kr = { weekday = 4, hour = 1, minute = 0 },
  tw = { weekday = 4, hour = 1, minute = 0 },
}

Hourly.LIMITS = {
  halfWindow = 12,   -- the hour-of-day reference: 12 hours before, 11 after (24 hours)
  minWindow = 18,    -- readings needed in that window
  minSide = 6,       -- and on each side of the hour
  halfWeek = 84,     -- the day-of-week reference: 84 hours before, 83 after (one week)
  minWeekWindow = 120,
  minWeekSide = 48,
  shrink = 2,        -- the pull of a grid cell toward the hour and day profiles
  minCell = 2,       -- under this, a grid cell is "not enough data"
  windowHours = 3,   -- length of the cheapest / dearest window
  minSpread = 0.06,  -- the gate: dearest window over cheapest (the AH cut and a margin)
  agreeShare = 0.75, -- the gate: share of weeks that must agree
  minWeeks = 2,      -- the gate: at least this many weeks
  minWeekHours = 120, -- a reset week counts only with 5 days read
  resetSpan = 24,    -- hours before and after a reset that are compared
}

local function finite(x)
  return type(x) == "number" and x == x and x ~= math.huge and x ~= -math.huge
end
Hourly.Finite = finite

local function sorted(values)
  local s = {}
  for i = 1, #values do
    s[i] = values[i]
  end
  table.sort(s)
  return s
end

function Hourly.Median(values)
  local n = #values
  if n == 0 then
    return NAN
  end
  local s = sorted(values)
  local m = floor(n / 2)
  if n % 2 == 1 then
    return s[m + 1]
  end
  return (s[m] + s[m + 1]) / 2
end
local Median = Hourly.Median

function Hourly.Quantile(values, q)
  local n = #values
  if n == 0 then
    return NAN
  end
  local s = sorted(values)
  local pos = (n - 1) * q
  local lo, hi = floor(pos), ceil(pos)
  return s[lo + 1] + (s[hi + 1] - s[lo + 1]) * (pos - lo)
end
local Quantile = Hourly.Quantile

-- exp(x) - 1: a log difference as a share (-0.09 = 9% cheaper).
function Hourly.Share(dev)
  return exp(dev) - 1
end

local function sign(x)
  if x > 0 then
    return 1
  elseif x < 0 then
    return -1
  end
  return 0
end

-- Local hour (0-23) and day of the week (0 = Sunday) of a moment, with the clock's offset (seconds).
function Hourly.LocalSlot(t, offset)
  local lt = t + offset
  local day = floor(lt / DAY)
  return floor((lt - day * DAY) / HOUR), ((day + 4) % 7 + 7) % 7
end
local LocalSlot = Hourly.LocalSlot

-- The nth Sunday of a month (nth = -1: the last one), 00:00 UTC, in seconds.
local function Sunday(year, month, nth)
  local days
  if nth > 0 then
    days = ns.Realm.DaysFromCivil(year, month, 1)
    local weekday = (days + 4) % 7
    days = days + (7 - weekday) % 7 + (nth - 1) * 7
  else
    local nextMonth, nextYear = month + 1, year
    if nextMonth > 12 then
      nextMonth, nextYear = 1, year + 1
    end
    days = ns.Realm.DaysFromCivil(nextYear, nextMonth, 1) - 1
    days = days - (days + 4) % 7
  end
  return days * DAY
end

-- Summer time of a region at a moment (seconds to add to its standard offset): the US (second Sunday
-- of March to the first Sunday of November, 2:00 local) and the EU (last Sunday of March to the last
-- Sunday of October, 1:00 UTC). A realm's clock is read once (Data/Realm.lua); this moves it through
-- the year. Other regions, or an offset that is not a US or EU one: 0.
function Hourly.DstShift(region, t, standard)
  local days = floor(t / DAY)
  -- The year of a day (from days since 1970), the inverse of Realm.DaysFromCivil's arithmetic.
  local z = days + 719468
  local era = floor(z / 146097)
  local doe = z - era * 146097
  local yoe = floor((doe - floor(doe / 1460) + floor(doe / 36524) - floor(doe / 146096)) / 365)
  local doy = doe - (365 * yoe + floor(yoe / 4) - floor(yoe / 100))
  local mp = floor((5 * doy + 2) / 153)
  local month = mp < 10 and mp + 3 or mp - 9
  local year = yoe + era * 400 + (month <= 2 and 1 or 0)
  if region == "us" and standard <= -3 * HOUR and standard >= -11 * HOUR then
    local start = Sunday(year, 3, 2) + 2 * HOUR - standard
    local stop = Sunday(year, 11, 1) + 2 * HOUR - (standard + HOUR)
    return (t >= start and t < stop) and HOUR or 0
  end
  if region == "eu" and standard >= -HOUR and standard <= 3 * HOUR then
    local start = Sunday(year, 3, -1) + HOUR
    local stop = Sunday(year, 10, -1) + HOUR
    return (t >= start and t < stop) and HOUR or 0
  end
  return 0
end

-- The PC's time zone offset at a moment, in seconds (UTC-3 = -10800), summer time included.
function Hourly.PcOffset(t)
  local dateOf, timeOf = rawget(_G, "date"), rawget(_G, "time")
  if not (dateOf and timeOf) then
    return 0
  end
  local utc = dateOf("!*t", t)
  utc.isdst = dateOf("*t", t).isdst
  return t - timeOf(utc)
end

-- The last weekly reset at or before t (UTC). `anchor`: a real reset time read in the game.
function Hourly.ResetBefore(t, reset, anchor)
  local base
  if anchor and anchor > 0 then
    base = anchor
  else
    local r = reset or Hourly.RESETS.us
    base = 3 * DAY + r.weekday * DAY + r.hour * HOUR + r.minute * 60 -- 1970-01-04 was a Sunday
  end
  return base + floor((t - base) / WEEK) * WEEK
end
local ResetBefore = Hourly.ResetBefore

-- The hours of Companion.MarketHistory ({ t0, step, n, values }) as { { t, v } }; 0 = none on sale.
function Hourly.FromSeries(series)
  local out = {}
  if type(series) ~= "table" or type(series.values) ~= "table" or series.step ~= HOUR then
    return out
  end
  for i = 1, series.n or #series.values do
    local v = series.values[i]
    if v and v > 0 then
      out[#out + 1] = { t = series.t0 + (i - 1) * HOUR, v = v }
    end
  end
  return out
end

local function byHourOf(points)
  local byHour, keys = {}, {}
  for _, p in ipairs(points) do
    local v = p.v
    if finite(v) and v > 0 then
      local k = floor(p.t / HOUR)
      if byHour[k] == nil then
        keys[#keys + 1] = k
      end
      byHour[k] = v
    end
  end
  table.sort(keys)
  return byHour, keys
end

-- The median of the readings from k - before to k + after for every hour of `keys` (in order), or
-- NaN when the window or a side has too few. A window that slides over the hours keeps its readings
-- sorted (one in, one out), so it is not sorted again for each hour: the same medians as sorting the
-- window each time (the Companion's engine), about ten times faster (in the game a list of items is
-- worked out in a few frames).
local function slidingMedians(byHour, keys, before, after, minAll, minSide)
  local out, win = {}, {}
  local lo, hi, n = 1, 0, #keys
  local function place(v) -- the first index whose value is over v
    local a, b = 1, #win + 1
    while a < b do
      local m = floor((a + b) / 2)
      if win[m] <= v then
        a = m + 1
      else
        b = m
      end
    end
    return a
  end
  for i = 1, n do
    local k = keys[i]
    while hi < n and keys[hi + 1] <= k + after do
      hi = hi + 1
      local v = byHour[keys[hi]]
      table.insert(win, place(v), v)
    end
    while keys[lo] < k - before do
      local v = byHour[keys[lo]]
      table.remove(win, place(v) - 1) -- the last copy of v: any copy is the same number
      lo = lo + 1
    end
    local count, left, right = hi - lo + 1, i - lo, hi - i
    if count >= minAll and left >= minSide and right >= minSide then
      local m = floor(count / 2)
      out[i] = count % 2 == 1 and win[m + 1] or (win[m] + win[m + 1]) / 2
    else
      out[i] = NAN
    end
  end
  return out
end

-- Each hour against the 24 hours around it (`dev`, for the hour of the day) and against the week
-- around it (`week`, for the day of the week); NaN where there are not enough readings around. Hours
-- with neither are left out.
function Hourly.Devs(points)
  local byHour, keys = byHourOf(points)
  local L = Hourly.LIMITS
  local days = slidingMedians(byHour, keys, L.halfWindow, L.halfWindow - 1, L.minWindow, L.minSide)
  local weeks = slidingMedians(byHour, keys, L.halfWeek, L.halfWeek - 1, L.minWeekWindow, L.minWeekSide)
  local out = {}
  for i, k in ipairs(keys) do
    local v, day, week = byHour[k], days[i], weeks[i]
    if finite(day) or finite(week) then
      out[#out + 1] = { t = k * HOUR, dev = log(v / day), week = log(v / week) }
    end
  end
  return out
end

local function spreadOf(values)
  return {
    n = #values, median = Median(values), q10 = Quantile(values, 0.1), q25 = Quantile(values, 0.25),
    q75 = Quantile(values, 0.75), q90 = Quantile(values, 0.9),
  }
end

local function windowAt(medians, start, length)
  local sum, seen = 0, 0
  for i = 0, length - 1 do
    local m = medians[(start + i) % 24 + 1]
    if finite(m) then
      sum = sum + m
      seen = seen + 1
    end
  end
  return seen == length and sum / seen or NAN
end

local function inWindow(hour, start, length)
  return (hour - start + 24) % 24 < length
end

-- After / before - 1 around a moment: the median of the `span` hours after over the `span` before.
local function changeAround(byHour, at, span)
  local k = floor(at / HOUR)
  local before, after = {}, {}
  for j = 1, span do
    local b = byHour[k - j]
    if b ~= nil then
      before[#before + 1] = b
    end
    local a = byHour[k + j - 1]
    if a ~= nil then
      after[#after + 1] = a
    end
  end
  if #before < span / 2 or #after < span / 2 then
    return NAN
  end
  return Median(after) / Median(before) - 1
end

-- What each reset did to the price: { { t, change, usual, effect } }, oldest first. `change` = the
-- median of the 24 hours after over the 24 before (the daily cycle cancels out); `usual` = the same on
-- days 3 to 6 after (the week's usual drift; day 2 is left out: a jump that fades over two days would
-- make the reset look smaller); effect = change - usual.
function Hourly.ResetEffects(points, options)
  local byHour, keys = byHourOf(points)
  local out = {}
  if #keys == 0 then
    return out
  end
  local first, last = keys[1] * HOUR, keys[#keys] * HOUR
  local span = Hourly.LIMITS.resetSpan
  local r = ResetBefore(last, options.reset, options.resetAnchor)
  while r - span * HOUR >= first do
    if r + span * HOUR <= last + HOUR then
      local change = changeAround(byHour, r, span)
      if finite(change) then
        local others = {}
        for d = 3, 6 do
          local c = changeAround(byHour, r + d * DAY, span)
          if finite(c) then
            others[#others + 1] = c
          end
        end
        local usual = #others > 0 and Median(others) or 0
        table.insert(out, 1, { t = r, change = change, usual = usual, effect = change - usual })
      end
    end
    r = r - WEEK
  end
  return out
end

-- The hourly pattern of one item. options = { offset = function(t) return seconds end, reset = a
-- Hourly.RESETS row, resetAnchor = a real reset time or nil }. Returns { readings, weekReadings, weeks, hours[1..24],
-- weekdays[1..7] (Sunday first), grid[weekday + 1][hour + 1] = { n, raw, value, thin }, cheapest,
-- dearest = { start, hours, dev, weeksAgree, weeksTotal } or nil, spread, gate = "ok" | "few-weeks" |
-- "small" | "inconsistent", resets, resetUp }. Every dev is a log difference (Hourly.Share shows it).
function Hourly.Pattern(points, options)
  local L = Hourly.LIMITS
  local devs = Hourly.Devs(points)
  local hourValues, dayValues, cellValues = {}, {}, {}
  for h = 1, 24 do
    hourValues[h] = {}
  end
  for w = 1, 7 do
    dayValues[w] = {}
    cellValues[w] = {}
    for h = 1, 24 do
      cellValues[w][h] = {}
    end
  end
  local slots, weekHours = {}, {}
  local readings, weekReadings = 0, 0
  for _, d in ipairs(devs) do
    local hour, weekday = LocalSlot(d.t, options.offset(d.t))
    if finite(d.dev) then
      local week = ResetBefore(d.t, options.reset, options.resetAnchor)
      local hv = hourValues[hour + 1]
      hv[#hv + 1] = d.dev
      slots[#slots + 1] = { t = d.t, dev = d.dev, hour = hour, week = week }
      weekHours[week] = (weekHours[week] or 0) + 1
      readings = readings + 1
    end
    if finite(d.week) then
      local dv, cv = dayValues[weekday + 1], cellValues[weekday + 1][hour + 1]
      dv[#dv + 1] = d.week
      cv[#cv + 1] = d.week
      weekReadings = weekReadings + 1
    end
  end
  local weeks = {}
  for week, n in pairs(weekHours) do
    if n >= L.minWeekHours then
      weeks[#weeks + 1] = week
    end
  end
  table.sort(weeks)

  local hours, weekdays, grid = {}, {}, {}
  for h = 1, 24 do
    hours[h] = spreadOf(hourValues[h])
  end
  for w = 1, 7 do
    weekdays[w] = spreadOf(dayValues[w])
  end
  for w = 1, 7 do
    grid[w] = {}
    for h = 1, 24 do
      local values = cellValues[w][h]
      local n = #values
      local raw = Median(values)
      local expected = (finite(hours[h].median) and hours[h].median or 0) + (finite(weekdays[w].median) and weekdays[w].median or 0)
      local value = n > 0 and (n * raw + L.shrink * expected) / (n + L.shrink) or expected
      grid[w][h] = { n = n, raw = raw, value = value, thin = n < L.minCell }
    end
  end

  local medians = {}
  for h = 1, 24 do
    medians[h] = hours[h].median
  end
  local cheap, dear
  for start = 0, 23 do
    local dev = windowAt(medians, start, L.windowHours)
    if finite(dev) then
      if not cheap or dev < cheap.dev then
        cheap = { start = start, dev = dev }
      end
      if not dear or dev > dear.dev then
        dear = { start = start, dev = dev }
      end
    end
  end
  -- Weeks with readings in the window, and those whose mean there has the wanted sign (a week with
  -- none neither agrees nor disagrees).
  local function agree(start, want)
    local count, total = 0, 0
    for _, w in ipairs(weeks) do
      local sum, seen = 0, 0
      for _, s in ipairs(slots) do
        if s.week == w and inWindow(s.hour, start, L.windowHours) then
          sum = sum + s.dev
          seen = seen + 1
        end
      end
      if seen > 0 then
        total = total + 1
        if sign(sum / seen) == want then
          count = count + 1
        end
      end
    end
    return count, total
  end
  local function windowOf(found, want)
    if not found then
      return nil
    end
    local agreeing, total = agree(found.start, want)
    return { start = found.start, hours = L.windowHours, dev = found.dev, weeksAgree = agreeing, weeksTotal = total }
  end
  local cheapest, dearest = windowOf(cheap, -1), windowOf(dear, 1)
  local spread = (cheapest and dearest) and (exp(dearest.dev - cheapest.dev) - 1) or 0
  local gate = "ok"
  if not cheapest or not dearest or cheapest.weeksTotal < L.minWeeks or dearest.weeksTotal < L.minWeeks then
    gate = "few-weeks"
  elseif spread < L.minSpread then
    gate = "small"
  elseif cheapest.weeksAgree < ceil(L.agreeShare * cheapest.weeksTotal)
    or dearest.weeksAgree < ceil(L.agreeShare * dearest.weeksTotal) then
    gate = "inconsistent"
  end

  local resets = Hourly.ResetEffects(points, options)
  local up = 0
  for _, r in ipairs(resets) do
    if r.effect > 0 then
      up = up + 1
    end
  end
  return {
    readings = readings, weekReadings = weekReadings, weeks = #weeks, hours = hours, weekdays = weekdays, grid = grid, cheapest = cheapest,
    dearest = dearest, spread = spread, gate = gate, resets = resets, resetUp = up,
  }
end

-- The day x hour map from the house's long grid (13 weeks, phase 6; Data/Companion.lua LongGrid):
-- `values[c + 1]` is UTC cell c (weekday 0 = Sunday * 24 + hour) or nil, `counts[c + 1]` its weeks.
-- Each cell is moved to the clock shown (`offset` in seconds, now) and pulled toward the hour and day
-- profiles as Pattern does; a cell without a value keeps the 30 days' one. Returns a new grid. The
-- Companion's twin: companion/src/main/hourly.ts longGrid.
function Hourly.LongGrid(pattern, values, counts, offset)
  local L = Hourly.LIMITS
  local shift = math.floor(offset / HOUR + 0.5)
  local grid = {}
  for w = 1, 7 do
    grid[w] = {}
    for h = 1, 24 do
      local utc = ((w - 1) * 24 + (h - 1) - shift) % 168
      local raw, n = values[utc + 1], counts[utc + 1] or 0
      if raw and n > 0 then
        local hm, dm = pattern.hours[h].median, pattern.weekdays[w].median
        local expected = (finite(hm) and hm or 0) + (finite(dm) and dm or 0)
        grid[w][h] = { n = n, raw = raw, value = (n * raw + L.shrink * expected) / (n + L.shrink), thin = false }
      else
        grid[w][h] = pattern.grid[w][h]
      end
    end
  end
  return grid
end

-- The usual price at a moment: a reference price (the median of the last 7 days) times its cell.
function Hourly.UsualAt(pattern, t, offset, reference)
  local hour, weekday = LocalSlot(t, offset)
  return reference * exp(pattern.grid[weekday + 1][hour + 1].value)
end

-- True when the moment's cell has enough readings and enough weeks to say "usual".
function Hourly.HasUsualAt(pattern, t, offset)
  local hour, weekday = LocalSlot(t, offset)
  return pattern.weeks >= Hourly.LIMITS.minWeeks and not pattern.grid[weekday + 1][hour + 1].thin
end
