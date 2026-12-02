-- Auction Detonator: the Gold Farm Tracker (17/11/2026, the owner's request; automatic sessions on
-- 19/11/2026). It always counts, live, what this character farms: the gold looted (and quest gold) and
-- every item looted, each at the best of the auction house (what it really sells for, after the cut)
-- and a vendor. A session starts by itself with the first loot worth gold and ends by itself after
-- 5 minutes without anything worth gold (`Farm.IDLE`); those 5 minutes do not count. Every finished
-- session goes to the history, in the addon's saved file (on this PC). Pause stops the stopwatch and
-- the counting, and Resume goes on with the same session from where it stopped (21/11/2026, Jamil: "the
-- idea of the stopwatch is that I can pause and go on, so I know the exact time I am really farming";
-- Pause used to end the session). End closes the session now; Reset throws the session away. The
-- window is UI/FarmWindow.lua
-- (a right click on the minimap button).
-- Also (19/11/2026, after a study of the most downloaded gold trackers, docs/ESTUDO-GOLD-TRACKERS.md):
-- a drop worth `farmAlert` or more fires "FarmValuableLoot" (a notice and a sound); a dungeon or a raid
-- gets its own session while the world session waits (`parked`), and leaving it brings the world session
-- back; every new dungeon the account enters is counted, for the game's limit of 5 an hour
-- (AUCTIONDETONATOR_ACCOUNT.instances); `Farm.Zones` sums the history by zone.
--
-- AUCTIONDETONATOR_ACCOUNT.chars[me].farm = {
--   v = 2, paused = true | nil, place = the dungeon you are in (nil: the open world),
--   parked = the world session set aside in a dungeon (`at`: since when),
--   blank = true after Reset, until the next session starts: the page shows zeros, not the last session,
--   cur = nil | { s = start, l = time of the last gain, p = paused since (nil: it runs; Resume moves `s`
--     and `l` by the time paused, so `now - s` is always the time farming), money = copper, items = { [itemID] = units },
--     zones = { [zone] = copper }, inside = { [zone] = true } (a dungeon or a raid) },
--   history = { newest first, at most `Farm.KEEP`: { s, e (end), money, value (the items, at the end),
--     units, zone, inside, items = { { id, n (units), u (one unit), k ("ah" | "vendor") } }, more } },
-- }
local _, ns = ...

local Farm = {}
ns.FarmTracker = Farm

local Plain = ns.Compat.Plain

Farm.IDLE = 300 -- seconds without loot worth gold: the session is over
Farm.PAUSE_MAX = 6 * 3600 -- a session paused longer than this is over (where its stopwatch stopped)
Farm.MIN_SECONDS = 60 -- shorter sessions (a quest turned in, one chest) do not go to the history
Farm.KEEP = 100 -- sessions kept for each character
Farm.TOP_ITEMS = 20 -- items kept for each session in the history (the best ones; the rest is a sum)

-- Gold that counts as farmed (Data/Finance.lua tells where a change of gold came from).
Farm.MONEY_KINDS = { loot = true, questIn = true }
-- The game's loot lines for you (its own texts, in your language), the "x2" ones first.
Farm.LOOT_TEXTS = {
  { "LOOT_ITEM_SELF_MULTIPLE", "You receive loot: %sx%d." },
  { "LOOT_ITEM_PUSHED_SELF_MULTIPLE", "You receive item: %sx%d." },
  { "LOOT_ITEM_SELF", "You receive loot: %s." },
  { "LOOT_ITEM_PUSHED_SELF", "You receive item: %s." },
}

local patterns

-- A game format ("You receive loot: %sx%d.") as a Lua pattern that captures the link and the count.
local function PatternOf(format)
  -- "%s" and "%d" (also "%1$s" in some languages) first, as marks; then every magic letter escaped.
  local text = format:gsub("%%%d?%$?s", "\1"):gsub("%%%d?%$?d", "\2")
  text = text:gsub("([%%%(%)%.%+%-%*%?%[%]%^%$])", "%%%1")
  text = text:gsub("\1", "(.+)"):gsub("\2", "(%%d+)")
  return "^" .. text .. "$"
end

local function Patterns()
  if not patterns then
    patterns = {}
    for _, entry in ipairs(Farm.LOOT_TEXTS) do
      local text = rawget(_G, entry[1])
      patterns[#patterns + 1] = PatternOf(type(text) == "string" and text or entry[2])
    end
  end
  return patterns
end

-- The item and the units of one of your loot lines, or nil.
function Farm.ParseLoot(text)
  text = Plain(text)
  if type(text) ~= "string" then
    return nil
  end
  for _, pattern in ipairs(Patterns()) do
    local link, count = text:match(pattern)
    if link then
      local itemID = tonumber(link:match("item:(%d+)"))
      if itemID then
        return itemID, tonumber(count) or 1
      end
    end
  end
  return nil
end

---------------------------------------------------------------- what an item is worth

-- A soulbound (bind on pickup) or quest item never goes to the auction house.
local function Bound(itemID)
  if not (C_Item and C_Item.GetItemInfo) then
    return false
  end
  local bind = Plain((select(14, C_Item.GetItemInfo(itemID))))
  local onPickup = Enum and Enum.ItemBind and Enum.ItemBind.OnAcquire or 1
  local quest = Enum and Enum.ItemBind and Enum.ItemBind.Quest or 4
  return bind == onPickup or bind == quest
end

-- One unit: { value, kind = "ah" | "vendor" | nil, ah, vendor }. The auction house value is what the
-- item really sells for (its market value, never over the cheapest on sale that is not a bait), after
-- the cut and, for an item that sells slowly, its part of the deposit: the same number as the
-- tooltip's "Best" line. Without a market value: the cheapest on sale, after the cut.
function Farm.Value(itemID)
  local vendor = ns.Compat.GetVendorPrice(itemID, true) or 0
  local ah = 0
  if not Bound(itemID) then
    local market = ns.DB.GetMarketValue(itemID)
    if market and market > 0 then
      ah = ns.Verdict.AuctionNet(itemID, ns.Verdict.SellPrice(itemID, market), 1)
    else
      local latest = ns.DB.GetLatest(itemID)
      ah = latest and latest > 0 and ns.Pricing.Net(latest) or 0
    end
  end
  ah = math.max(0, math.floor(ah))
  if ah <= 0 and vendor <= 0 then
    return { value = 0, ah = 0, vendor = 0 }
  end
  if ah > vendor then
    return { value = ah, kind = "ah", ah = ah, vendor = vendor }
  end
  return { value = vendor, kind = "vendor", ah = ah, vendor = vendor }
end

---------------------------------------------------------------- the record

local function NewSession(now)
  return { s = now, l = now, money = 0, items = {}, zones = {}, inside = {} }
end

local function CleanSession(cur)
  if type(cur) ~= "table" or not tonumber(cur.s) then
    return nil
  end
  cur.s = tonumber(cur.s)
  cur.l = tonumber(cur.l) or cur.s
  cur.p = tonumber(cur.p)
  cur.money = tonumber(cur.money) or 0
  cur.items = type(cur.items) == "table" and cur.items or {}
  cur.zones = type(cur.zones) == "table" and cur.zones or {}
  cur.inside = type(cur.inside) == "table" and cur.inside or {}
  return cur
end

-- The rows of a list of items { [itemID] = units }, each at today's best price, best first; and their
-- sum and units.
local function PricedRows(items)
  local rows, value, units = {}, 0, 0
  for itemID, count in pairs(items) do
    local worth = Farm.Value(itemID)
    rows[#rows + 1] = { itemID = itemID, count = count, unit = worth.value, kind = worth.kind,
      value = worth.value * count, ah = worth.ah, vendor = worth.vendor }
    value = value + worth.value * count
    units = units + count
  end
  table.sort(rows, function(a, b)
    if a.value ~= b.value then
      return a.value > b.value
    end
    return a.itemID < b.itemID
  end)
  return rows, value, units
end

-- The zone where the session brought the most gold (and whether it is a dungeon).
local function MainZone(cur)
  local best, most
  for zone, copper in pairs(cur.zones) do
    if not most or copper > most or (copper == most and zone < best) then
      best, most = zone, copper
    end
  end
  return best, best and cur.inside[best] == true or false
end

-- A finished session as the history keeps it: the prices of its end, the best items only.
local function Entry(cur, finish)
  local rows, value, units = PricedRows(cur.items)
  local items, more = {}, 0
  for i, row in ipairs(rows) do
    if i <= Farm.TOP_ITEMS then
      items[i] = { id = row.itemID, n = row.count, u = row.unit, k = row.kind }
    else
      more = more + row.value
    end
  end
  local zone, inside = MainZone(cur)
  if cur.dungeon then
    zone, inside = cur.dungeon, true
  end
  return { s = cur.s, e = finish, money = cur.money, value = value, units = units, zone = zone,
    inside = inside or nil, dungeon = cur.dungeon and true or nil, items = items, more = more > 0 and more or nil }
end

local Push

-- The old record (17/11/2026: start, pause and reset by hand) becomes the new one; a session with
-- something in it goes to the history.
local function Upgrade(old)
  local farm = { v = 2, history = {} }
  local seconds = tonumber(old.elapsed) or 0
  local items = type(old.items) == "table" and old.items or {}
  if seconds >= Farm.MIN_SECONDS and ((tonumber(old.money) or 0) > 0 or next(items)) then
    local start = tonumber(old.started) or (time() - seconds)
    local cur = CleanSession({ s = start, money = tonumber(old.money) or 0, items = items })
    Push(farm, Entry(cur, start + seconds))
  end
  return farm
end

local function Record()
  local record = ns.Account.Me()
  local farm = record.farm
  if type(farm) ~= "table" then
    farm = { v = 2, history = {} }
    record.farm = farm
  elseif farm.v ~= 2 then
    farm = Upgrade(farm)
    record.farm = farm
  end
  farm.history = type(farm.history) == "table" and farm.history or {}
  farm.cur = CleanSession(farm.cur)
  farm.parked = CleanSession(farm.parked)
  return farm
end
Farm.Record = Record

function Push(farm, entry)
  table.insert(farm.history, 1, entry)
  for i = #farm.history, Farm.KEEP + 1, -1 do
    farm.history[i] = nil
  end
end

local function Changed()
  ns.Events.Fire("FarmChanged")
end

local function Now(now)
  return now or time()
end

-- A session that is over goes to the history when it lasted long enough.
local function Finish(farm, session, finish)
  -- A paused session ended where its stopwatch stopped, whenever it is closed.
  finish = math.max(session.s, session.p or finish or session.l)
  if finish - session.s >= Farm.MIN_SECONDS and (session.money > 0 or next(session.items)) then
    Push(farm, Entry(session, finish))
  end
end

-- Ends the session going on at `finish`.
local function Close(farm, finish)
  local cur = farm.cur
  if not cur then
    return
  end
  farm.cur = nil
  Finish(farm, cur, finish)
  Changed()
end

-- 5 minutes without a gain: the session ended at its last gain. Not while it is paused: a paused
-- session waits for Resume (for PAUSE_MAX at most).
function Farm.Check(now)
  local farm = Record()
  local cur = farm.cur
  if cur and cur.p then
    if Now(now) - cur.p > Farm.PAUSE_MAX then
      Close(farm, cur.p)
    end
  elseif cur and Now(now) - cur.l >= Farm.IDLE then
    Close(farm, cur.l)
  end
  return farm
end

-- The session going on now, or nil.
function Farm.Current(now)
  return Farm.Check(now).cur
end

function Farm.IsPaused()
  return Record().paused == true
end

-- "running" (a session is going on), "waiting" (counting, nothing looted yet) or "paused".
function Farm.State(now)
  local farm = Farm.Check(now)
  if farm.paused then
    return "paused"
  end
  return farm.cur and "running" or "waiting"
end

function Farm.IsRunning(now)
  return Farm.State(now) == "running"
end

-- Seconds of the session going on now (0 without one): the time farming, the pauses left out.
function Farm.Elapsed(now)
  local cur = Farm.Current(now)
  return cur and math.max(0, (cur.p or Now(now)) - cur.s) or 0
end

-- The session closes by itself 5 minutes after the last gain, also with the window closed.
local timerOn = false
local function WatchIdle()
  local cur = Record().cur
  if timerOn or not cur or not (C_Timer and C_Timer.After) then
    return
  end
  timerOn = true
  local seen = cur.l
  C_Timer.After(math.max(1, Farm.IDLE - (time() - cur.l)) + 1, function()
    timerOn = false
    local after = Farm.Check().cur
    -- Again only for a newer gain (the same one again would wait for nothing, over and over).
    if after and after.l ~= seen then
      WatchIdle()
    end
  end)
end

-- Something worth gold came in: a session starts, or the one going on goes on.
local function Gain(farm, now, copper)
  if not farm.cur then
    farm.cur = NewSession(now)
    farm.blank = nil -- a new session: the page is its own again
  end
  local cur = farm.cur
  cur.l = math.max(cur.l, now)
  local zone = Plain(GetRealZoneText and GetRealZoneText())
  if type(zone) ~= "string" or zone == "" then
    zone = "?"
  end
  cur.zones[zone] = (cur.zones[zone] or 0) + math.max(0, copper or 0)
  local inside = Plain(IsInInstance and IsInInstance())
  if inside == true then
    cur.inside[zone] = true
  end
  if farm.place then
    cur.dungeon = farm.place
  end
  WatchIdle()
  return cur
end

function Farm.AddItem(itemID, count, now)
  local farm = Farm.Check(now)
  if farm.paused or not itemID then
    return
  end
  now = Now(now)
  count = math.max(1, tonumber(count) or 1)
  -- An item the game has not told us about yet counts as worth something (it is almost never junk).
  local known = ns.Compat.GetItemBasics(itemID) ~= nil
  local unit = Farm.Value(itemID).value
  if unit > 0 or not known then
    Gain(farm, now, unit * count)
  elseif not farm.cur then
    return -- nothing worth gold, and no session: nothing starts
  end
  farm.cur.items[itemID] = (farm.cur.items[itemID] or 0) + count
  Changed()
  -- A valuable drop: the window shows a notice and plays a sound (UI/FarmWindow.lua).
  local alert = tonumber(ns.Config.Get("farmAlert")) or 0
  if alert > 0 and unit * count >= alert then
    ns.Events.Fire("FarmValuableLoot", itemID, count, unit * count)
  end
end

function Farm.AddMoney(copper, now)
  local farm = Farm.Check(now)
  if farm.paused or not (copper and copper > 0) then
    return
  end
  local cur = Gain(farm, Now(now), copper)
  cur.money = cur.money + copper
  Changed()
end

-- Pause: the session ends now and nothing counts until Resume.
function Farm.Pause()
  local farm = Farm.Check()
  if farm.paused then
    return
  end
  if farm.cur then
    farm.cur.p = time() -- the stopwatch stops here; the session waits
  end
  farm.paused = true
  Changed()
end

function Farm.Resume()
  local farm = Farm.Check()
  if not farm.paused then
    return
  end
  farm.paused = nil
  local cur = farm.cur
  if cur and cur.p then
    -- The same session goes on: its clock moves by the time paused (as a session set aside in a
    -- dungeon, Unpark), so the stopwatch and the 5 minutes without loot go on from where they stopped.
    local away = math.max(0, time() - cur.p)
    cur.s, cur.l, cur.p = cur.s + away, cur.l + away, nil
    WatchIdle()
  end
  Changed()
end

function Farm.Toggle()
  if Farm.IsPaused() then
    Farm.Resume()
  else
    Farm.Pause()
  end
end

-- End the session now (to the history); the next loot starts a new one.
function Farm.End()
  local farm = Farm.Check()
  Close(farm, time())
end

-- Back to zero: the session going on is thrown away (it never goes to the history), and the page
-- shows zeros until the next session starts. With no session going on the page showed the last
-- session of the history, and Reset did nothing there (21/11/2026, Jamil: "it does not reset when I
-- click Reset"): now it clears the page (`blank`); the history keeps that session.
function Farm.Reset()
  local farm = Farm.Check()
  if farm.cur or not farm.blank then
    farm.cur = nil
    farm.blank = true
    Changed()
  end
end

function Farm.ClearHistory()
  Record().history = {}
  Changed()
end

function Farm.History()
  return Farm.Check().history
end

---------------------------------------------------------------- summaries

local function PerHour(total, seconds)
  return seconds >= Farm.MIN_SECONDS and math.floor(total * 3600 / seconds) or 0
end
Farm.PerHour = PerHour

-- The session to show: the one going on (today's prices), else the last one of the history (the
-- prices of its end). { state, live, start, finish, elapsed, money, items, total, units, perHour,
-- zone, inside, more, rows = { { itemID, count, unit, kind, value, ah, vendor } } }.
function Farm.Summary(now)
  now = Now(now)
  local farm = Farm.Check(now)
  local state = farm.paused and "paused" or (farm.cur and "running" or "waiting")
  local cur = farm.cur
  if cur then
    local rows, value, units = PricedRows(cur.items)
    local zone, inside = MainZone(cur)
    local upTo = cur.p or now -- paused: the stopwatch stays where it stopped
    local elapsed = math.max(0, upTo - cur.s)
    local total = cur.money + value
    return { state = state, live = true, start = cur.s, elapsed = elapsed, money = cur.money, items = value,
      total = total, units = units, perHour = PerHour(total, elapsed), zone = zone, inside = inside, rows = rows,
      idle = upTo - cur.l }
  end
  local last = not farm.blank and farm.history[1] or nil
  if last then
    return Farm.EntrySummary(last, state)
  end
  return { state = state, elapsed = 0, money = 0, items = 0, total = 0, units = 0, perHour = 0, rows = {} }
end

-- A session of the history as a summary (see Farm.Summary).
function Farm.EntrySummary(entry, state)
  local rows = {}
  for _, item in ipairs(entry.items or {}) do
    local unit = tonumber(item.u) or 0
    local worth = Farm.Value(item.id)
    rows[#rows + 1] = { itemID = item.id, count = item.n, unit = unit, kind = item.k, value = unit * item.n,
      ah = worth.ah, vendor = worth.vendor }
  end
  local elapsed = math.max(0, (entry.e or entry.s) - entry.s)
  local total = (entry.money or 0) + (entry.value or 0)
  return { state = state, live = false, start = entry.s, finish = entry.e, elapsed = elapsed, money = entry.money or 0,
    items = entry.value or 0, total = total, units = entry.units or 0, perHour = PerHour(total, elapsed),
    zone = entry.zone, inside = entry.inside == true, more = entry.more, rows = rows }
end

-- The history of the last `days` days (nil: all), with the session going on: { sessions, seconds,
-- total, perHour, best (the best gold an hour of one session) }.
function Farm.Totals(days, now)
  now = Now(now)
  local farm = Farm.Check(now)
  local since = days and (now - days * 86400) or nil
  local out = { sessions = 0, seconds = 0, total = 0, best = 0 }
  local function Add(seconds, total)
    out.sessions = out.sessions + 1
    out.seconds = out.seconds + seconds
    out.total = out.total + total
    out.best = math.max(out.best, PerHour(total, seconds))
  end
  for _, entry in ipairs(farm.history) do
    if not since or (entry.e or entry.s) >= since then
      Add(math.max(0, (entry.e or entry.s) - entry.s), (entry.money or 0) + (entry.value or 0))
    end
  end
  if farm.cur then
    local _, value = PricedRows(farm.cur.items)
    Add(math.max(0, (farm.cur.p or now) - farm.cur.s), farm.cur.money + value)
  end
  out.perHour = PerHour(out.total, out.seconds)
  return out
end

-- Every zone of the history: { zone, inside, sessions, seconds, total, perHour, best (the best gold an
-- hour of one session), items = { [itemID] = { n, value } } }, the best gold an hour first.
function Farm.Zones()
  local byZone, list = {}, {}
  for _, entry in ipairs(Farm.History()) do
    local zone = entry.zone or "?"
    local row = byZone[zone]
    if not row then
      row = { zone = zone, inside = false, sessions = 0, seconds = 0, total = 0, best = 0, items = {} }
      byZone[zone] = row
      list[#list + 1] = row
    end
    local seconds = math.max(0, (entry.e or entry.s) - entry.s)
    local total = (entry.money or 0) + (entry.value or 0)
    row.inside = row.inside or entry.inside == true
    row.sessions = row.sessions + 1
    row.seconds = row.seconds + seconds
    row.total = row.total + total
    row.best = math.max(row.best, PerHour(total, seconds))
    for _, item in ipairs(entry.items or {}) do
      local have = row.items[item.id] or { n = 0, value = 0 }
      have.n = have.n + (item.n or 0)
      have.value = have.value + (item.n or 0) * (tonumber(item.u) or 0)
      row.items[item.id] = have
    end
  end
  for _, row in ipairs(list) do
    row.perHour = PerHour(row.total, row.seconds)
  end
  table.sort(list, function(a, b)
    if a.perHour ~= b.perHour then
      return a.perHour > b.perHour
    end
    return a.zone < b.zone
  end)
  return list
end

---------------------------------------------------------------- dungeons

Farm.PARK_MAX = 6 * 3600 -- a world session set aside longer than this is over, not resumed
Farm.INSTANCE_LIMIT = 5 -- new dungeons an account may enter in one hour (Classic)
Farm.INSTANCE_WINDOW = 3600

-- The dungeon or raid you are in (its name), or nil in the open world (a battleground does not count).
local function PlaceNow()
  if not IsInInstance then
    return nil
  end
  local inside, kind = IsInInstance()
  inside, kind = Plain(inside), Plain(kind)
  if inside ~= true or (kind ~= "party" and kind ~= "raid") then
    return nil
  end
  local name = Plain(GetInstanceInfo and (GetInstanceInfo()))
  if type(name) ~= "string" or name == "" then
    name = Plain(GetRealZoneText and GetRealZoneText())
  end
  return type(name) == "string" and name ~= "" and name or "?"
end
Farm.PlaceNow = PlaceNow

-- The dungeons entered by this account (every character): { t, name, char }, the oldest first, only
-- the last hour; and the time each one was reset.
local function InstanceLog()
  local store = ns.Account.Store()
  local log = type(store.instances) == "table" and store.instances or {}
  store.instances = log
  log.entries = type(log.entries) == "table" and log.entries or {}
  log.resets = type(log.resets) == "table" and log.resets or {}
  return log
end

local function PruneInstances(log, now)
  local keep = {}
  for _, entry in ipairs(log.entries) do
    if now - (tonumber(entry.t) or 0) < Farm.INSTANCE_WINDOW then
      keep[#keep + 1] = entry
    end
  end
  log.entries = keep
  for name, at in pairs(log.resets) do
    if now - (tonumber(at) or 0) >= Farm.INSTANCE_WINDOW then
      log.resets[name] = nil
    end
  end
end

-- A dungeon entered: a new one counts; the same one again (left and came back, no reset) does not.
function Farm.EnterInstance(name, now)
  now = Now(now)
  local log = InstanceLog()
  PruneInstances(log, now)
  local me = ns.Account.MyKey and ns.Account.MyKey() or "?"
  local reset = tonumber(log.resets[name]) or 0
  for i = #log.entries, 1, -1 do
    local entry = log.entries[i]
    if entry.name == name and entry.char == me and entry.t > reset then
      return false
    end
  end
  log.entries[#log.entries + 1] = { t = now, name = name, char = me }
  Changed()
  return true
end

-- The game said a dungeon was reset: the next time in is a new dungeon.
function Farm.InstanceReset(name, now)
  local log = InstanceLog()
  log.resets[name] = Now(now)
end

-- { count, limit, entries (the oldest first), nextFree (the time one more is allowed, when at the limit) }.
function Farm.Instances(now)
  now = Now(now)
  local log = InstanceLog()
  PruneInstances(log, now)
  local count = #log.entries
  local nextFree
  if count >= Farm.INSTANCE_LIMIT then
    nextFree = log.entries[count - Farm.INSTANCE_LIMIT + 1].t + Farm.INSTANCE_WINDOW
  end
  return { count = count, limit = Farm.INSTANCE_LIMIT, entries = log.entries, nextFree = nextFree }
end

-- The world session set aside in a dungeon comes back, its clock moved by the time away; one away too
-- long is over (ended at its last gain).
local function Unpark(farm, now)
  local parked = farm.parked
  farm.parked = nil
  if not parked then
    return
  end
  local away = now - (tonumber(parked.at) or now)
  parked.at = nil
  if away > Farm.PARK_MAX or farm.paused then
    Finish(farm, parked, parked.l)
    return
  end
  parked.s, parked.l = parked.s + away, parked.l + away
  farm.cur = parked
  WatchIdle()
end

-- A loading screen or a new zone: into a dungeon, the world session waits and the dungeon gets its own
-- session; out of it, the dungeon's session ends and the world session goes on.
function Farm.OnPlace(now)
  now = Now(now)
  local farm = Farm.Check(now)
  local place = PlaceNow()
  if place == farm.place then
    return
  end
  -- Released in the dungeon and running back: still the same run.
  if not place and UnitIsDeadOrGhost and Plain(UnitIsDeadOrGhost("player")) == true then
    return
  end
  local from = farm.place
  farm.place = place
  if place and not from then
    if farm.cur then
      farm.parked, farm.cur = farm.cur, nil
      farm.parked.at = now
    end
  else
    Close(farm, farm.cur and farm.cur.l)
  end
  if place then
    Farm.EnterInstance(place, now)
  else
    Unpark(farm, now)
  end
  Changed()
end

---------------------------------------------------------------- the game

local lastMoney

local function Counting()
  return ns.enabled and ns.Features.IsOn("farm")
end

ns.Events.OnGame("CHAT_MSG_LOOT", function(_, text)
  if not Counting() then
    return
  end
  local itemID, count = Farm.ParseLoot(text)
  if itemID then
    Farm.AddItem(itemID, count)
  end
end)

ns.Events.OnGame("PLAYER_MONEY", function()
  if not ns.enabled then
    return
  end
  local money = Plain(GetMoney and GetMoney())
  if type(money) ~= "number" then
    return
  end
  local delta = lastMoney and money - lastMoney or 0
  lastMoney = money
  if delta > 0 and Counting() and Farm.MONEY_KINDS[ns.Finance.Classify(delta)] then
    Farm.AddMoney(delta)
  end
end)

-- The login (and the /reload): a session left more than 5 minutes ago ended at its last gain; a
-- newer one goes on.
ns.Events.On("Enabled", function()
  lastMoney = Plain(GetMoney and GetMoney())
  Farm.Check()
  WatchIdle()
  if ns.Features.IsOn("farm") then
    Farm.OnPlace()
  end
end)

local function OnPlace()
  if Counting() then
    Farm.OnPlace()
  end
end
ns.Events.OnGame("PLAYER_ENTERING_WORLD", OnPlace)
ns.Events.OnGame("ZONE_CHANGED_NEW_AREA", OnPlace)

-- "Deadmines has been reset." (the game's own text, in your language).
local resetPattern
ns.Events.OnGame("CHAT_MSG_SYSTEM", function(_, text)
  if not Counting() then
    return
  end
  text = Plain(text)
  if type(text) ~= "string" then
    return
  end
  if not resetPattern then
    local format = rawget(_G, "INSTANCE_RESET_SUCCESS")
    resetPattern = PatternOf(type(format) == "string" and format or "%s has been reset.")
  end
  local name = text:match(resetPattern)
  if name then
    Farm.InstanceReset(name)
  end
end)
