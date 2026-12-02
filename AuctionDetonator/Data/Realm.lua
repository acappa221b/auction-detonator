-- Auction Detonator: the clock of each realm (docs/PLANO-GRAFICO-HORARIO.md, phase 1, 02/12/2026).
-- The hourly charts show the hours in the PC's clock or, as an option, in the realm's clock
-- (`hourlyClock`), and their weeks start at the weekly reset. Both are read here from the game itself,
-- once a login, and kept for the Companion too:
--   offset = the realm's clock minus UTC, in seconds (C_DateAndTime.GetCurrentCalendarTime),
--   reset  = the next weekly reset, UTC seconds (C_DateAndTime.GetSecondsUntilWeeklyReset).
-- A game without those calls keeps nothing: the engine then uses its reset table (Engine/Hourly.lua).
--
-- AUCTIONDETONATOR_ACCOUNT.realms = { [realm name] = { offset, reset, region, seen } }
local _, ns = ...

local Realm = {}
ns.Realm = Realm

local Plain = ns.Compat.Plain

-- Days from 1970-01-01 to a calendar date (any time zone: plain arithmetic, no `time()`).
function Realm.DaysFromCivil(y, m, d)
  y = m <= 2 and y - 1 or y
  local era = math.floor(y / 400)
  local yoe = y - era * 400
  local mp = (m + 9) % 12
  local doy = math.floor((153 * mp + 2) / 5) + d - 1
  local doe = yoe * 365 + math.floor(yoe / 4) - math.floor(yoe / 100) + doy
  return era * 146097 + doe - 719468
end

local function Now()
  local server = rawget(_G, "GetServerTime")
  return Plain(server and server()) or time()
end

-- The realm's clock minus UTC, in seconds (rounded to 15 minutes), or nil.
function Realm.ReadOffset(now)
  local dt = rawget(_G, "C_DateAndTime")
  if not (dt and dt.GetCurrentCalendarTime) then
    return nil
  end
  local ok, cal = pcall(dt.GetCurrentCalendarTime)
  if not ok or type(cal) ~= "table" then
    return nil
  end
  local y, m, d = Plain(cal.year), Plain(cal.month), Plain(cal.monthDay)
  local h, mi = Plain(cal.hour), Plain(cal.minute)
  if type(y) ~= "number" or type(m) ~= "number" or type(d) ~= "number" or type(h) ~= "number" or type(mi) ~= "number" then
    return nil
  end
  -- Early in a login some clients answer zeros: a date before 2000 or an offset past +-14 h is no answer.
  if y < 2000 or m < 1 or m > 12 or d < 1 or d > 31 then
    return nil
  end
  local wall = Realm.DaysFromCivil(y, m, d) * 86400 + h * 3600 + mi * 60
  local quarter = 900
  local offset = math.floor((wall - (now or Now())) / quarter + 0.5) * quarter
  if math.abs(offset) > 14 * 3600 then
    return nil
  end
  return offset
end

-- The next weekly reset (UTC seconds, on the hour: resets are, and a few seconds of lag must not move
-- the hour before the reset into "after"), or nil.
function Realm.ReadReset(now)
  local dt = rawget(_G, "C_DateAndTime")
  if not (dt and dt.GetSecondsUntilWeeklyReset) then
    return nil
  end
  local ok, seconds = pcall(dt.GetSecondsUntilWeeklyReset)
  seconds = ok and Plain(seconds) or nil
  if type(seconds) ~= "number" or seconds <= 0 or seconds > 8 * 86400 then
    return nil
  end
  return math.floor(((now or Now()) + seconds) / 3600 + 0.5) * 3600
end

local function Store()
  local account = ns.Account.Store()
  if type(account.realms) ~= "table" then
    account.realms = {}
  end
  return account.realms
end

local function RealmName()
  local name = Plain(GetRealmName and GetRealmName())
  return type(name) == "string" and name ~= "" and name or nil
end

-- The region of this realm ("us", "eu"...), from the market key ("US:...").
function Realm.Region()
  local key = ns.Compat.GetMarketKey and ns.Compat.GetMarketKey() or ""
  local region = tostring(key):match("^(%a+):")
  return region and region:lower() or "us"
end

-- Reads the clock and the reset of this realm and keeps them.
function Realm.Read(now)
  local name = RealmName()
  if not name then
    return nil
  end
  now = now or Now()
  local record = Store()[name] or {}
  record.offset = Realm.ReadOffset(now) or record.offset
  record.reset = Realm.ReadReset(now) or record.reset
  record.region = Realm.Region()
  record.seen = now
  Store()[name] = record
  return record
end

-- This realm's record, or nil.
function Realm.Mine()
  local name = RealmName()
  return name and Store()[name] or nil
end

-- The realm's clock at moment t: the offset read in the game moved through summer time (a US or EU
-- realm read in December is an hour off in July). nil when the game never told it.
function Realm.RealmOffset(record, t)
  if not (record and type(record.offset) == "number") then
    return nil
  end
  local Hourly = ns.Hourly
  local region, read = record.region or "us", record.seen or t
  -- Was the reading itself in summer time? Then the standard offset is an hour less.
  local standard = record.offset
  if Hourly.DstShift(region, read, record.offset - 3600) > 0 then
    standard = record.offset - 3600
  end
  return standard + Hourly.DstShift(region, t, standard)
end

-- The offset of the clock the hourly charts use, at moment t: the PC's, or the realm's (option
-- `hourlyClock` = "realm", when the game told it).
function Realm.Offset(t)
  if ns.Config.Get("hourlyClock") == "realm" then
    local offset = Realm.RealmOffset(Realm.Mine(), t)
    if offset then
      return offset
    end
  end
  return ns.Hourly.PcOffset(t)
end

-- The options of the engine for this realm: the clock, the reset table of its region and the real
-- reset when the game told it.
function Realm.EngineOptions()
  local mine = Realm.Mine()
  return {
    offset = Realm.Offset,
    reset = ns.Hourly.RESETS[Realm.Region()] or ns.Hourly.RESETS.us,
    resetAnchor = mine and type(mine.reset) == "number" and mine.reset or nil,
  }
end

ns.Events.On("Enabled", function()
  Realm.Read()
end)
