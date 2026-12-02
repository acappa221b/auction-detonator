-- AuctionDetonator: the link with the Auction Detonator Companion (the free app for the PC).
--
-- An addon has no network and cannot write files. The game writes our SavedVariables on /reload,
-- on a character change and on logout, and the Companion reads them (data only, never code).
-- The Companion writes the small data addon AuctionDetonatorData: community prices, and the
-- number of the last outbox entry it has read (so we can forget what it already has).
--
-- Without the data addon (no Companion) the outbox stays off and nothing is imported.
--
-- AUCTIONDETONATOR_ACCOUNT.companion = {
--   id = "...",     this WoW account's outbox (the Companion confirms per id)
--   seq = 42,       the last number given to an outbox entry
--   outbox = { { s = seq, k = "ledger"|"activity"|"disenchant"|"scan", c = charKey, e = entry } },
--   lost = 0,       entries dropped because the outbox was full (the Companion shows the gap)
--   imported = 0,   generatedAt of the last data addon we read
--   importedMarkets = { [marketKey] = t },   the snapshot time of each market we read
-- }   (imported and importedMarkets only in this session: they go at logout with the community prices)
-- AUCTIONDETONATOR_DB.scans = { { u, t = start, e = end, m = market, f = game, n = items, k = kind, ok } }
--
-- AUCTIONDETONATOR_DATA (written by the Companion) = {
--   version = 1, generatedAt = time,
--   ack = { [outbox id] = seq },
--   markets = { [marketKey] = { t = time, items = { [itemID] = { price, seenAt, quantity, sellers } },
--     src = "house" when the prices are the market's own auction house list (the Companion gets it
--     from our server every hour): then nobody needs your scan and nothing asks for a /reload } },
--   history = { [marketKey] = { t0 = time, step = 3600, n = 720, items = { [itemID] = "text" } } },
--     the price of every item in each of the last 720 hours (30 days), for the charts (MarketHistory)
--   lists = { [name] = { u = time, items = { { itemID, quantity, target or nil } } } },   (A10)
--   deletedLists = { [name] = time },
-- }
local _, ns = ...

local Companion = {}
ns.Companion = Companion

Companion.DATA_VERSION = 1
Companion.OUTBOX_MAX = 5000
Companion.SCANS_MAX = 200
local IMPORT_BATCH = 2000

---------------------------------------------------------------- unique ids (A1)

local counter = 0

-- A unique id for a new entry: the time, a counter and a random part.
function Companion.NewID(now)
  counter = (counter + 1) % 65536
  return string.format("%x%04x%06x", math.floor(now or time()), counter, math.random(0, 0xffffff))
end

---------------------------------------------------------------- the data addon

-- The data addon's table, or nil when there is none (or it is from another version).
local function Data()
  local data = AUCTIONDETONATOR_DATA
  if type(data) == "table" and data.version == Companion.DATA_VERSION then
    return data
  end
  return nil
end

function Companion.IsLinked()
  return Data() ~= nil
end

local function Store()
  local account = ns.Account.Store()
  local store = account.companion
  if type(store) ~= "table" then
    store = {}
    account.companion = store
  end
  store.id = store.id or Companion.NewID()
  store.seq = tonumber(store.seq) or 0
  store.outbox = type(store.outbox) == "table" and store.outbox or {}
  store.lost = tonumber(store.lost) or 0
  return store
end
Companion.Store = Store

---------------------------------------------------------------- outbox (A2)

-- Keeps a new entry for the Companion, so it is not lost when the addon forgets old entries
-- (the addon keeps 30 days, the Goblin Gossip 300 news).
function Companion.Track(kind, entry, charKey)
  if type(entry) ~= "table" or not Data() then
    return
  end
  local store = Store()
  store.seq = store.seq + 1
  local box = store.outbox
  box[#box + 1] = { s = store.seq, k = kind, c = charKey, e = entry }
  local extra = #box - Companion.OUTBOX_MAX
  if extra > 0 then
    local kept = {}
    for i = extra + 1, #box do
      kept[#kept + 1] = box[i]
    end
    store.outbox = kept
    store.lost = store.lost + extra
  end
end

-- Forgets the outbox entries the Companion has read. Returns how many.
function Companion.ApplyAck()
  local data = Data()
  local store = ns.Account.Store().companion
  if not data or type(store) ~= "table" or type(store.outbox) ~= "table" or type(data.ack) ~= "table" then
    return 0
  end
  local ack = tonumber(data.ack[store.id])
  if not ack then
    return 0
  end
  local kept, removed = {}, 0
  for _, item in ipairs(store.outbox) do
    if (tonumber(item.s) or 0) > ack then
      kept[#kept + 1] = item
    else
      removed = removed + 1
    end
  end
  store.outbox = kept
  return removed
end

---------------------------------------------------------------- scan log (A3)

-- kind: "summary" or "search". Kept for every user (small), and sent to the outbox when linked.
function Companion.LogScan(kind, startedAt, endedAt, items, ok)
  local db = AUCTIONDETONATOR_DB
  if type(db) ~= "table" then
    return nil
  end
  db.scans = type(db.scans) == "table" and db.scans or {}
  endedAt = endedAt or time()
  local entry = {
    u = Companion.NewID(endedAt),
    t = math.floor(startedAt or endedAt),
    e = endedAt,
    m = ns.Compat.GetMarketKey(),
    f = ns.Compat.GetFlavor(),
    n = items or 0,
    k = kind,
    ok = ok and true or false,
  }
  local scans = db.scans
  scans[#scans + 1] = entry
  while #scans > Companion.SCANS_MAX do
    table.remove(scans, 1)
  end
  Companion.Track("scan", entry, ns.Account.MyKey())
  return entry
end

---------------------------------------------------------------- send to the Companion
-- The game writes our file on a /reload, a character change or a logout: the Companion reads your
-- scans then. Nothing asks for a /reload when the auction house closes (11/11/2026): the Companion
-- brings the auction house's own prices of every hour, and your scans reach it at the next logout.
-- (Until v0.21.23 a question, or a reload by itself, came after each scan: setting companionReload.)

---------------------------------------------------------------- community prices (A8)

local function After(fn)
  if C_Timer and C_Timer.After then
    C_Timer.After(0, fn)
  else
    fn()
  end
end

-- A price newer than ours goes in, marked as imported. Ours always wins when it is newer.
local function ImportRow(marketKey, itemID, row)
  itemID = tonumber(itemID)
  if not itemID or type(row) ~= "table" then
    return false
  end
  local price, seenAt, quantity = tonumber(row[1]), tonumber(row[2]), tonumber(row[3])
  if not price or not seenAt then
    return false
  end
  -- Your own newer scan wins here; an imported price (guild, shared text) is left to DB.Merge,
  -- which lets the community replace it.
  local _, mine, _, imported = ns.DB.GetLatest(itemID, marketKey)
  if mine and mine >= seenAt and not imported then
    return false
  end
  return ns.DB.Merge(itemID, price, seenAt, quantity or 0, marketKey, "companion")
end

-- Reads the community prices of the data addon, a few thousand per frame (no freeze at login).
-- onDone(count) is called at the end. Returns false when there is nothing new to read.
function Companion.Import(onDone)
  local data = Data()
  if not data or type(data.markets) ~= "table" or not Companion.CommunityOn() then
    return false
  end
  -- Each market once per snapshot (its own time): a market added later is read even when the
  -- data addon as a whole is not newer.
  local store = Store()
  store.importedMarkets = type(store.importedMarkets) == "table" and store.importedMarkets or {}
  local fresh = {}
  for key, market in pairs(data.markets) do
    local t = type(market) == "table" and tonumber(market.t) or nil
    if type(key) == "string" and t and t > (tonumber(store.importedMarkets[key]) or 0) then
      fresh[key] = market
      store.importedMarkets[key] = t
    end
  end
  if next(fresh) == nil then
    return false
  end
  store.imported = math.max(tonumber(store.imported) or 0, tonumber(data.generatedAt) or 0)
  local job = { markets = fresh, count = 0 }
  local function Step()
    local done = 0
    while done < IMPORT_BATCH do
      if not job.items then
        local key, market = next(job.markets, job.marketKey)
        if key == nil then
          ns.Events.Fire("CommunityImported", job.count)
          if onDone then
            onDone(job.count)
          end
          return
        end
        job.marketKey = key
        job.items = type(market) == "table" and type(market.items) == "table" and market.items or {}
        job.itemKey = nil
      end
      local itemID, row = next(job.items, job.itemKey)
      if itemID == nil then
        job.items = nil
      else
        job.itemKey = itemID
        if type(job.marketKey) == "string" and ImportRow(job.marketKey, itemID, row) then
          job.count = job.count + 1
        end
        done = done + 1
      end
    end
    After(Step)
  end
  Step()
  return true
end

---------------------------------------------------------------- the market's price history (30 days, by the hour)

-- For each market whose auction house the Companion follows, the data addon has the price of every
-- item in each of the last 720 hours: short text per item, decoded here only for the item on screen.
-- The text: the hours in order, separated by ","; a price in base 36; "*n" (base 36) after it when
-- the next n hours are the same; an empty price = none on sale in that hour.
--   "*2,2s*3,,2x"  ->  0, 0, 100, 100, 100, 0, 105
function Companion.DecodeSlots(text, slots)
  local out, count = {}, 0
  if type(text) == "string" and text ~= "" then
    for token in (text .. ","):gmatch("([^,]*),") do
      local value, run = token:match("^(%w*)%*?(%w*)$")
      local price = value and value ~= "" and tonumber(value, 36) or 0
      local times = run and run ~= "" and tonumber(run, 36) or 1
      for _ = 1, times do
        if count >= slots then
          break
        end
        count = count + 1
        out[count] = price
      end
      if count >= slots then
        break
      end
    end
  end
  for i = count + 1, slots do
    out[i] = 0
  end
  return out
end

-- The history table of a market, or nil: no Companion, 100% local, or a market it does not follow.
local function HistoryOf(marketKey)
  local data = Data()
  if not data or not Companion.CommunityOn() or type(data.history) ~= "table" then
    return nil
  end
  local history = data.history[marketKey or ns.Compat.GetMarketKey()]
  if type(history) ~= "table" or type(history.items) ~= "table" then
    return nil
  end
  local t0, step, n = tonumber(history.t0), tonumber(history.step), tonumber(history.n)
  if not t0 or not step or step <= 0 or not n or n < 1 or n > 2000 then
    return nil
  end
  return history, t0, step, math.floor(n)
end

-- The items worth buying at one hour and selling at another in a market (the Opportunities tab,
-- UI/HourFlipTab.lua): { t = when they were picked, items = { { itemID =, perDay = } } }, best first, or
-- nil when there is no list. The Companion picks them (companion/src/main/flips.ts): it knows how many
-- units leave the auction house each hour; the hours, prices and profit are worked out here.
Companion.MAX_FLIPS = 100
function Companion.Flips(marketKey)
  local data = Data()
  if not data or not Companion.CommunityOn() or type(data.flips) ~= "table" then
    return nil
  end
  local flips = data.flips[marketKey or ns.Compat.GetMarketKey()]
  if type(flips) ~= "table" or type(flips.items) ~= "table" then
    return nil
  end
  local items = {}
  for _, row in ipairs(flips.items) do
    local itemID = type(row) == "table" and tonumber(row[1])
    local perDay = type(row) == "table" and tonumber(row[2])
    if itemID and itemID > 0 and perDay and perDay > 0 then
      items[#items + 1] = { itemID = math.floor(itemID), perDay = perDay }
    end
    if #items >= Companion.MAX_FLIPS then
      break
    end
  end
  return { t = tonumber(flips.t) or 0, items = items }
end

-- The long grid of an item (docs/PLANO-GRAFICO-HORARIO.md, phase 6): the server keeps 13 weeks of
-- "how far is the price at this hour of the week from the week's price" for every item of a house; the
-- Companion sends it from 5 weeks on (companion/src/main/houses.ts houseGridForAddon, the format in
-- packages/shared/src/grid.ts). 168 letters, one per UTC hour of the week (Sunday 00:00 first), then
-- 168 base-36 digits, the weeks of each one. Returns { weeks, t, values = { [1..168] = log or nil },
-- counts = { [1..168] } } or nil (no grid, 100% local, an item without one).
local GRID_ALPHABET = "0123456789ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz_"
local GRID_CELLS = 168
local gridValue = {}
for i = 1, #GRID_ALPHABET do
  gridValue[GRID_ALPHABET:sub(i, i)] = (i - 32) / 100 -- "0" = -31%, "V" = 0, "_" = +31%
end

function Companion.LongGrid(itemID, marketKey)
  itemID = tonumber(itemID)
  local data = Data()
  if not itemID or not data or not Companion.CommunityOn() or type(data.grid) ~= "table" then
    return nil
  end
  local grid = data.grid[marketKey or ns.Compat.GetMarketKey()]
  if type(grid) ~= "table" or type(grid.items) ~= "table" then
    return nil
  end
  local text = grid.items[itemID]
  if type(text) ~= "string" or #text ~= GRID_CELLS * 2 then
    return nil
  end
  local values, counts = {}, {}
  for c = 1, GRID_CELLS do
    counts[c] = tonumber(text:sub(GRID_CELLS + c, GRID_CELLS + c), 36) or 0
    values[c] = counts[c] > 0 and gridValue[text:sub(c, c)] or nil
  end
  return { weeks = tonumber(grid.weeks) or 0, t = tonumber(grid.t) or 0, values = values, counts = counts }
end

local decoded = {} -- the last few items decoded: a chart draws again on every resize

-- One price per hour of an item: { t0 = start of the first hour, step, n, values = { price or 0 } },
-- or nil when the Companion has no history of it. A random bonus ("itemID:suffix") has none.
function Companion.MarketHistory(itemID, marketKey)
  itemID = tonumber(itemID)
  local history, t0, step, n = HistoryOf(marketKey)
  if not itemID or not history then
    return nil
  end
  local text = history.items[itemID]
  if type(text) ~= "string" or text == "" then
    return nil
  end
  for _, held in ipairs(decoded) do
    if held.text == text and held.n == n then
      held.t0, held.step = t0, step
      return held
    end
  end
  local series = { t0 = t0, step = step, n = n, text = text, values = Companion.DecodeSlots(text, n) }
  table.insert(decoded, 1, series)
  decoded[5] = nil
  return series
end

-- The points of the price chart from the market's history (UI/PriceChart.lua draws them like its
-- own): the last 24 hours by the hour, or one point per day with the day's lowest, highest and mean
-- price. Returns nil when the Companion has no history of the item (the chart then shows what sold
-- in your own scans); an empty list when it has, but nothing in this period.
function Companion.MarketPoints(itemID, days)
  local series = Companion.MarketHistory(itemID)
  if not series then
    return nil
  end
  days = math.max(1, math.floor(tonumber(days) or 7))
  local hourly = days == 1
  local now = time()
  local today = ns.DB.DayIndex(now)
  local buckets = {}
  for k = 1, series.n do
    local price = series.values[k]
    if price > 0 then
      local at = series.t0 + (k - 1) * series.step
      local index
      if hourly then
        local ago = math.floor((now - at) / 3600)
        index = ago >= 0 and ago < 24 and (24 - ago) or nil
      else
        local i = ns.DB.DayIndex(at) - (today - days)
        index = i >= 1 and i <= days and i or nil
      end
      if index then
        local bucket = buckets[index]
        if not bucket then
          bucket = { low = price, high = price, sum = 0, n = 0, t = at }
          buckets[index] = bucket
        end
        bucket.low = math.min(bucket.low, price)
        bucket.high = math.max(bucket.high, price)
        bucket.sum = bucket.sum + price
        bucket.n = bucket.n + 1
        bucket.t = math.max(bucket.t, at)
      end
    end
  end
  local points = {}
  for index = 1, hourly and 24 or days do
    local bucket = buckets[index]
    if bucket then
      local avg = math.floor(bucket.sum / bucket.n + 0.5)
      local point = { slot = index - 1, low = bucket.low, high = bucket.high, mid = avg, qty = 1,
        row = { avg = avg, low = bucket.low, high = bucket.high, market = true } }
      if hourly then
        point.share = (index - 0.5) / 24
        point.time = bucket.t
      else
        point.share = (index - 1) / math.max(days - 1, 1)
        point.day = today - days + index
        point.row.day = point.day
      end
      points[#points + 1] = point
    end
  end
  return points
end

---------------------------------------------------------------- lists made in the Companion (A10)

-- Lists the Companion made or changed come in when they are newer than ours; a list deleted in the
-- Companion goes away unless it changed here later. Returns how many lists changed.
function Companion.ImportLists()
  local data = Data()
  local saved = AUCTIONDETONATOR_LISTS
  if not data or type(saved) ~= "table" or type(saved.lists) ~= "table" then
    return 0
  end
  local store, changed = saved.lists, 0
  local count = 0
  for _ in pairs(store) do
    count = count + 1
  end
  for name, app in pairs(type(data.lists) == "table" and data.lists or {}) do
    local u = type(app) == "table" and tonumber(app.u) or nil
    -- At most Lists.MAX_LISTS lists, Lists.MAX_ITEMS items each; a name, quantity or target that
    -- makes no sense is left out.
    local room = store[name] ~= nil or count < ns.Lists.MAX_LISTS
    if ns.Lists.ValidName(name) and u and type(app.items) == "table" and room then
      local mine = store[name]
      if not mine or (tonumber(mine.u) or 0) < u then
        local items = {}
        for _, row in ipairs(app.items) do
          if #items >= ns.Lists.MAX_ITEMS then
            break
          end
          local id = type(row) == "table" and tonumber(row[1])
          if id and id >= 1 and id <= 10000000 and id == math.floor(id) then
            local qty = tonumber(row[2]) or 1
            qty = qty >= 1 and math.min(math.floor(qty), 1000000) or 1
            local target = tonumber(row[3])
            target = target and target > 0 and target <= 10000000000 and math.floor(target) or nil
            items[#items + 1] = { id = id, qty = qty, target = target }
          end
        end
        if not mine then
          count = count + 1
        end
        -- The rules of "Post my bags" live only in the game: the Companion's copy keeps ours.
        store[name] = { items = items, u = u, app = true, rules = mine and mine.rules or nil }
        changed = changed + 1
      end
    end
  end
  for name, at in pairs(type(data.deletedLists) == "table" and data.deletedLists or {}) do
    local mine = store[name]
    if mine and (tonumber(mine.u) or 0) <= (tonumber(at) or 0) then
      store[name] = nil
      changed = changed + 1
    end
  end
  if changed > 0 then
    ns.Events.Fire("ListsChanged")
  end
  return changed
end

---------------------------------------------------------------- shared or 100% local (A9)

-- The player picks how the auction house prices work, once, at the first scan (the privacy policy
-- asks for consent), and changes it any time in the options:
-- - "shared": with the Companion, the prices of your scans (no names) go to the community and the
--   community prices come in every hour;
-- - "local": only your own scans. Nothing goes out and no community price comes in (the Companion
--   reads this and uses no cloud at all).
-- "unset" until the player answers: nothing is shared and no community price comes in.
Companion.MODES = { shared = true, ["local"] = true }

function Companion.Mode()
  local mode = ns.Config.Get("dataMode")
  return Companion.MODES[mode] and mode or "unset"
end

function Companion.ShareEnabled()
  return Companion.Mode() == "shared"
end

-- Community prices come in only in the shared mode.
function Companion.CommunityOn()
  return Companion.Mode() == "shared"
end

function Companion.SetMode(mode)
  if not Companion.MODES[mode] then
    return false
  end
  local before = Companion.Mode()
  ns.Config.Set("dataMode", mode)
  ns.Config.Set("communityShare", mode == "shared") -- older Companions read only this
  if mode == "local" then
    -- The community prices already here go (your own scans stay); they come again if you share.
    ns.Debug("Companion: local mode, community prices removed:", Companion.ForgetBeforeSave())
  elseif before ~= "shared" then
    Companion.Import() -- the prices the Companion already wrote come in now
  end
  ns.Events.Fire("DataModeChanged", mode)
  return true
end

-- At a scan, until the player answers: shared or 100% local?
function Companion.AskMode()
  if Companion.Mode() ~= "unset" or Companion.modeAskedNow then
    return false
  end
  Companion.modeAskedNow = true -- once a session: Escape means "later"
  -- Our own window, never the game's popup (UI/Dialogs.lua says why). Escape or closing it is no
  -- answer: asked again next session.
  ns.Dialogs.Choice(ns.L["DATA_MODE_ASK"], false, ns.L["DATA_MODE_SHARED"], ns.L["DATA_MODE_LOCAL"], function()
    Companion.SetMode("shared")
    ns.Print(ns.L["DATA_MODE_SHARED_ON"])
  end, function()
    Companion.SetMode("local")
    ns.Print(ns.L["DATA_MODE_LOCAL_ON"])
  end)
  return true
end

ns.Events.On("ScanStarted", function()
  Companion.AskMode()
end)

---------------------------------------------------------------- how old the community prices are (A11)

-- The game reads the data addon only at login and /reload, and the Companion gets new prices every
-- hour. At the auction house, once a session: the prices of this market are missing or older than
-- this, so newer ones wait for a /reload. Two and a half hours: a list is made about once an hour
-- and reaches the PC up to 20 minutes later, so right after a login the prices can be 80 minutes
-- old with nothing newer to load; past this, at least one newer list is waiting.
Companion.STALE_SECONDS = 150 * 60

-- True when the market's prices are its own auction house's list (the Companion follows that house):
-- the prices of the others never wait for a scan of yours.
function Companion.HasHouse(marketKey)
  local data = Data()
  local market = data and type(data.markets) == "table" and data.markets[marketKey or ns.Compat.GetMarketKey()]
  return type(market) == "table" and market.src == "house"
end

-- How old this market's community prices are, in seconds (nil: none for this market).
function Companion.CommunityAge(marketKey)
  local data = Data()
  local market = data and type(data.markets) == "table" and data.markets[marketKey or ns.Compat.GetMarketKey()]
  local t = type(market) == "table" and tonumber(market.t) or nil
  return t and math.max(0, time() - t) or nil
end

function Companion.SayIfStale()
  if Companion.staleSaid or not Data() or not Companion.CommunityOn() then
    return false
  end
  local age = Companion.CommunityAge()
  if age and age < Companion.STALE_SECONDS then
    return false
  end
  Companion.staleSaid = true
  if age then
    local hours = math.floor(age / 3600)
    local text = hours >= 1 and string.format(ns.L[Companion.HasHouse() and "HOUSE_STALE_HOURS" or "COMMUNITY_STALE_HOURS"], hours)
      or string.format(ns.L["COMMUNITY_STALE_MINUTES"], math.floor(age / 60))
    ns.Print(text)
  else
    ns.Print(ns.L["COMMUNITY_MISSING"])
  end
  return true
end

ns.Events.OnGame("AUCTION_HOUSE_SHOW", function()
  -- A moment later: the market (a neutral auction house has its own) is known once the AH is open.
  if C_Timer and C_Timer.After then
    C_Timer.After(1, Companion.SayIfStale)
  else
    Companion.SayIfStale()
  end
end)

-- The community prices are never saved: they stay in memory and come again from the data addon at
-- every login. Saved, they made our file millions of lines long, and the game crashed (STACK_OVERFLOW)
-- when it wrote or read it at a /reload. Here also an older save that has them gets small again.
function Companion.ForgetBeforeSave()
  local removed = ns.DB.ForgetCommunity()
  local store = ns.Account.Store().companion
  if type(store) == "table" then
    store.importedMarkets, store.imported = nil, nil
  end
  return removed
end

---------------------------------------------------------------- the account from the cloud copy

-- A new PC (or a fresh install): the Companion brings the account's cloud copy (D.restore: the
-- addon's own tables, one entry per addon file of the copy). At login the addon ADDS what it does
-- not have: characters, their history where this PC has none, alts you added, routes, the queue,
-- lists, prices, settings. Nothing this PC has is replaced. Each file version once (restoredFrom).
-- An entry is this WoW account's when it has the character you play; on a PC that only knows this
-- character, the only entry is taken.

-- True when a table holds no value at all (only empty tables, at any depth).
local function Empty(t)
  if type(t) ~= "table" then
    return t == nil
  end
  for _, v in pairs(t) do
    if not Empty(v) then
      return false
    end
  end
  return true
end

-- Adds the keys of `from` that `to` does not have (one level).
local function AddMissing(to, from)
  local added = 0
  if type(to) ~= "table" or type(from) ~= "table" then
    return 0
  end
  for k, v in pairs(from) do
    if to[k] == nil then
      to[k] = v
      added = added + 1
    end
  end
  return added
end

-- A character: a new one comes whole; one this PC knows gets the parts it has nothing in.
local function MergeChar(to, from)
  for k, v in pairs(from) do
    if to[k] == nil or (type(v) == "table" and Empty(to[k]) and not Empty(v)) then
      to[k] = v
    end
  end
end

-- Keys that belong to this PC only (the Companion's outbox id, what was restored here).
local PC_ONLY = { companion = true, restoredFrom = true, version = true }

local function MergeAccount(from)
  local store = ns.Account.Store()
  local chars = 0
  -- Characters forgotten on either PC: never brought back, and forgotten here too.
  local forgotten = ns.Account.Forgotten()
  for key, at in pairs(type(from.forgotten) == "table" and from.forgotten or {}) do
    if type(key) == "string" and tonumber(at) then
      ns.Account.Forget(key, tonumber(at))
    end
  end
  for key, record in pairs(type(from.chars) == "table" and from.chars or {}) do
    if type(record) == "table" and forgotten[key] ~= nil and ns.Account.IsForgotten(key, record) then
      record = nil -- removed, and not played since
    end
    if type(record) == "table" then
      if store.chars[key] == nil then
        store.chars[key] = record
        chars = chars + 1
      else
        MergeChar(store.chars[key], record)
      end
    end
  end
  for k, v in pairs(from) do
    if k ~= "chars" and k ~= "forgotten" and not PC_ONLY[k] and type(v) == "table" then
      if store[k] == nil or Empty(store[k]) then
        store[k] = v
      elseif k == "craftQueue" then
        store[k].recipes = store[k].recipes or {}
        AddMissing(store[k].recipes, v.recipes)
      else
        AddMissing(store[k], v)
      end
    end
  end
  return chars
end

local function MergeDB(from)
  local items = 0
  local markets = AUCTIONDETONATOR_DB.markets
  for key, market in pairs(type(from.markets) == "table" and from.markets or {}) do
    if type(market) == "table" then
      if markets[key] == nil then
        markets[key] = market
        for _ in pairs(type(market.items) == "table" and market.items or {}) do
          items = items + 1
        end
      else
        markets[key].items = markets[key].items or {}
        items = items + AddMissing(markets[key].items, market.items)
      end
    end
  end
  return items
end

-- Settings: a setting this PC never changed (still the default) takes the one of the other PC.
local function MergeConfig(from)
  local config = AUCTIONDETONATOR_CONFIG
  local defaults = ns.Config.Defaults or {}
  for k, v in pairs(from) do
    local default = defaults[k]
    if config[k] == nil then
      config[k] = v
    elseif type(v) == "table" and type(config[k]) == "table" then
      if Empty(config[k]) then
        config[k] = v
      else
        AddMissing(config[k], v)
      end
    elseif type(v) ~= "table" and default ~= nil and config[k] == default then
      config[k] = v
    end
  end
end

local function MergeLists(from)
  local lists = AUCTIONDETONATOR_LISTS
  AddMissing(lists.lists, from.lists)
  AddMissing(lists.alerts, from.alerts)
  if type(from.alertsOver) == "table" then
    lists.alertsOver = type(lists.alertsOver) == "table" and lists.alertsOver or {}
    AddMissing(lists.alertsOver, from.alertsOver)
  end
  if type(from.shelves) == "table" then
    AddMissing(lists.shelves.always, from.shelves.always)
    AddMissing(lists.shelves.never, from.shelves.never)
  end
end

-- The characters you removed in the Companion (D.forget = { [charKey] = when }): the addon forgets
-- them too (Account.Forget), unless one was played after it was removed. Returns how many it had.
function Companion.ApplyForget()
  local data = Data()
  local count = 0
  for key, at in pairs(data and type(data.forget) == "table" and data.forget or {}) do
    if type(key) == "string" and tonumber(at) and ns.Account.Forget(key, tonumber(at)) then
      count = count + 1
    end
  end
  return count
end

-- Returns how many cloud copy files were added, characters and item prices.
function Companion.ApplyRestore()
  local data = Data()
  if not (data and type(data.restore) == "table") or Companion.Mode() == "local" then
    return 0, 0, 0
  end
  local store = ns.Account.Store()
  store.restoredFrom = type(store.restoredFrom) == "table" and store.restoredFrom or {}
  local fresh = {}
  for _, entry in ipairs(data.restore) do
    local stamp = type(entry) == "table" and tonumber(entry.stamp)
    if stamp and type(entry.file) == "string" and type(entry.data) == "table"
      and stamp > (tonumber(store.restoredFrom[entry.file]) or 0) then
      fresh[#fresh + 1] = entry
    end
  end
  local myKey = ns.Account.MyKey()
  local known = 0
  for _ in pairs(store.chars) do
    known = known + 1
  end
  local files, chars, items = 0, 0, 0
  for _, entry in ipairs(fresh) do
    local account = entry.data.AUCTIONDETONATOR_ACCOUNT
    local mine = type(account) == "table" and type(account.chars) == "table" and account.chars[myKey] ~= nil
    if mine or (#fresh == 1 and known <= 1) then
      files = files + 1
      if type(account) == "table" then
        chars = chars + MergeAccount(account)
      end
      if type(entry.data.AUCTIONDETONATOR_DB) == "table" then
        items = items + MergeDB(entry.data.AUCTIONDETONATOR_DB)
      end
      if type(entry.data.AUCTIONDETONATOR_LISTS) == "table" then
        MergeLists(entry.data.AUCTIONDETONATOR_LISTS)
      end
      -- Settings you chose on the other PC (shared or 100% local too, when this PC never asked).
      if type(entry.data.AUCTIONDETONATOR_CONFIG) == "table" then
        MergeConfig(entry.data.AUCTIONDETONATOR_CONFIG)
      end
    end
    store.restoredFrom[entry.file] = tonumber(entry.stamp) -- read: the Companion stops sending it
  end
  if files > 0 then
    ns.Print(ns.L["RESTORE_DONE"], chars, items)
    ns.Events.Fire("AccountRestored")
  end
  return files, chars, items
end

local logoutHooked
ns.Events.On("Enabled", function()
  -- Registered now, after every file: the other logout handlers (the net worth of the day) still see
  -- the community prices.
  if not logoutHooked then
    logoutHooked = true
    ns.Events.OnGame("PLAYER_LOGOUT", function()
      Companion.ForgetBeforeSave()
    end)
  end
  if not Data() then
    return
  end
  Store() -- the Companion needs the outbox id, even with nothing in it yet
  local forgotOk, forgotErr = pcall(Companion.ApplyForget) -- before the cloud copy: it must not bring them back
  if not forgotOk then
    ns.ReportError("Companion forget", forgotErr)
  end
  local ok, err = pcall(Companion.ApplyRestore) -- the account from the cloud copy, on a new PC
  if not ok then
    ns.ReportError("Companion restore", err)
  end
  Companion.ApplyAck()
  Companion.ImportLists()
  Companion.Import()
end)
