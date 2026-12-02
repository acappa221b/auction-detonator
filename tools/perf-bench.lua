-- The load test of the addon (17/11/2026): how much time and memory each moment of a session takes
-- (the files and the saved data at login, the login, an idle second, the auction house opened, a full
-- scan, 1000 tooltips, the mail, the logout), on a big account. The fake client runs it instead of its
-- tests:
--   APEDO_BENCH=1 luajit -joff tools/fake-client.lua AuctionDetonator enUS
-- -joff: no JIT. The game runs Lua with an interpreter, never with a JIT; LuaJIT's interpreter is
-- still faster than the game's (tools/perf-weak.ps1 and docs/PERFORMANCE.md say by how much).
--
-- The data, one of:
--   APEDO_BENCH_SAVED=<the account's SavedVariables\AuctionDetonator.lua> (and APEDO_BENCH_DATA=<the
--     AuctionDetonatorData\Data.lua of the Companion>): YOUR real account. Read here only; nothing of
--     it is printed or written, only times and sizes.
--   nothing: a made-up big account (APEDO_BENCH_ITEMS items on sale, 12000 by default, 30 days of
--     prices of each from the Companion, the hour by hour history of 30 days).
-- APEDO_BENCH_OUT=<file.json>: the results as JSON too (tools/perf-report.lua reads them).
local Bench = {}

local ITEMS = tonumber(os.getenv("APEDO_BENCH_ITEMS")) or 12000
local SAVED = os.getenv("APEDO_BENCH_SAVED")
local DATA = os.getenv("APEDO_BENCH_DATA")
if SAVED == "" then SAVED = nil end
if DATA == "" then DATA = nil end

local rows = {}
local baseline = 0
local started = os.clock()
local lastHeap = 0

local function Heap()
  return collectgarbage("count")
end

-- The longest piece of work of a moment that the game runs in ONE frame (an event, a step put off
-- to the next frame): over 16.7 ms the game shows a hitch, over 100 ms a freeze.
local chunkMax, chunkSlow = 0, 0
function Bench.Chunk(fn, ...)
  local t0 = os.clock()
  fn(...)
  local ms = (os.clock() - t0) * 1000
  if ms > chunkMax then chunkMax = ms end
  if ms > 16.7 then chunkSlow = chunkSlow + 1 end
end

-- Times one moment: the time it takes, the garbage it makes (the game's collector must clean it
-- later: stutter) and what stays in memory after it.
local function Measure(name, fn, frames)
  collectgarbage("collect")
  collectgarbage("collect")
  local before = Heap()
  collectgarbage("stop")
  chunkMax, chunkSlow = 0, 0
  local t0 = os.clock()
  fn()
  local ms = (os.clock() - t0) * 1000
  local peak = Heap()
  collectgarbage("restart")
  collectgarbage("collect")
  collectgarbage("collect")
  local after = Heap()
  lastHeap = after
  rows[#rows + 1] = {
    name = name, ms = ms, frames = frames, longestMs = chunkMax, slowChunks = chunkSlow, garbageKB = math.max(0, peak - after),
    grewKB = after - before, heapKB = after - baseline,
  }
end

-- More items on sale than the tests' 1200 (a big auction house), and every item id known to the game.
function Bench.GrowMarket(market, items)
  for i = 1201, ITEMS do
    market[#market + 1] = { itemKey = { itemID = 20000 + i, itemLevel = 0, itemSuffix = 0 }, totalQuantity = 1 + (i * 7) % 400,
      minPrice = 100 + (i * 37) % 900000 }
  end
  setmetatable(items, { __index = function(_, id)
    if type(id) == "number" and id >= 1 and id < 1000000 and id == math.floor(id) then
      return { "Item " .. id, 25, (id % 3 == 0) and 1 or 20, (id % 3 == 0) and 4 or 7 }
    end
  end })
end

local function ReadSaved(path)
  local chunk = assert(loadfile(path))
  local env = {}
  setfenv(chunk, env) -- data only: the file can reach nothing
  chunk()
  for key, value in pairs(env) do
    _G[key] = value
  end
end

local function FileSize(path)
  local f = io.open(path, "rb")
  if not f then return nil end
  local size = f:seek("end")
  f:close()
  return size
end

-- The fake client reads and runs one file of the addon (its own checks around it are not counted).
function Bench.LoadFile(path, ...)
  local t0 = os.clock()
  local chunk = assert(loadfile(path))
  chunk(...)
  Bench.filesMs = Bench.filesMs + (os.clock() - t0) * 1000
  Bench.files = Bench.files + 1
end

-- The game's clock (the addon cuts long jobs into slices by it), then the saved files are read.
function Bench.BeforeLoad()
  debugprofilestop = function() return os.clock() * 1000 end
  collectgarbage("collect")
  collectgarbage("collect")
  baseline = Heap()
  if SAVED then
    Measure("saved files read", function()
      ReadSaved(SAVED)
      if DATA then ReadSaved(DATA) end
    end)
    Bench.savedBytes, Bench.dataBytes = FileSize(SAVED), DATA and FileSize(DATA) or nil
  end
  if not SAVED then
    -- The made-up account shares its scans: the Companion's prices are read at login.
    AUCTIONDETONATOR_CONFIG = AUCTIONDETONATOR_CONFIG or {}
    AUCTIONDETONATOR_CONFIG.dataMode = "shared"
  end
  Bench.filesMs, Bench.files = 0, 0
  Bench.filesHeap = Heap()
end

local DIGITS = "0123456789abcdefghijklmnopqrstuvwxyz"
local function Base36(n)
  n = math.floor(n)
  if n == 0 then return "0" end
  local out = {}
  while n > 0 do
    local d = n % 36
    out[#out + 1] = DIGITS:sub(d + 1, d + 1)
    n = math.floor(n / 36)
  end
  return string.reverse(table.concat(out))
end

-- The base 36 text of the Companion's history (Data/Companion.lua, DecodeSlots): runs of one price.
local function Slots(base)
  local parts, i = {}, 1
  while i <= 720 do
    local price = base + ((i * 13) % 7) * 10
    local run = math.min(1 + (i % 5), 720 - i + 1)
    parts[#parts + 1] = run > 1 and (Base36(price) .. "*" .. Base36(run - 1)) or Base36(price)
    i = i + run
  end
  return table.concat(parts, ",")
end

-- A made-up Companion data addon of the current market: the house's prices of every item and their
-- 30 days, hour by hour.
local function MakeData(ns)
  local market = ns.Compat.GetMarketKey()
  local now = time()
  local items, history = {}, {}
  for i = 1, ITEMS do
    local id = 20000 + i
    local price = 100 + (i * 37) % 900000
    items[id] = { price, now - 600, 1 + (i * 7) % 400, 1 + i % 30 }
    history[id] = Slots(price)
  end
  AUCTIONDETONATOR_DATA = {
    version = 1, generatedAt = now, ack = {},
    markets = { [market] = { t = now - 600, items = items, src = "house" } },
    history = { [market] = { t0 = now - 719 * 3600, step = 3600, n = 720, items = history } },
  }
end

-- The market with the most items in the saved data: the bench plays there.
local function BiggestMarket()
  local best, size = nil, -1
  for key, market in pairs(type(AUCTIONDETONATOR_DB) == "table" and AUCTIONDETONATOR_DB.markets or {}) do
    local n = 0
    for _ in pairs(type(market) == "table" and market.items or {}) do n = n + 1 end
    if n > size then best, size = key, n end
  end
  return best
end

-- Every item id of a market (the tooltips hover them).
local function ItemsOf(ns, key)
  local ids = {}
  local market = AUCTIONDETONATOR_DB and AUCTIONDETONATOR_DB.markets and AUCTIONDETONATOR_DB.markets[key]
  for itemKey in pairs(market and market.items or {}) do
    local id = tonumber(tostring(itemKey):match("^(%d+)"))
    if id then ids[#ids + 1] = id end
    if #ids >= 1000 then break end
  end
  if #ids == 0 then
    for i = 1, 1000 do ids[i] = 20000 + i end
  end
  table.sort(ids)
  return ids
end

-- What the game writes at logout, in its own format (key = value, one table in another).
local function Serialize(value, out)
  local kind = type(value)
  if kind == "table" then
    out[#out + 1] = "{\n"
    for k, v in pairs(value) do
      if type(v) ~= "function" and type(v) ~= "userdata" then
        out[#out + 1] = type(k) == "number" and ("[" .. k .. "] = ") or string.format("[%q] = ", tostring(k))
        Serialize(v, out)
        out[#out + 1] = ",\n"
      end
    end
    out[#out + 1] = "}"
  elseif kind == "string" then
    out[#out + 1] = string.format("%q", value)
  else
    out[#out + 1] = tostring(value)
  end
end

local SAVED_NAMES = { "AUCTIONDETONATOR_DB", "AUCTIONDETONATOR_CONFIG", "AUCTIONDETONATOR_LISTS", "AUCTIONDETONATOR_ACCOUNT" }

local function Pad(text, width)
  text = tostring(text)
  return text .. string.rep(" ", math.max(0, width - #text))
end

local function Json(value, indent)
  indent = indent or ""
  local kind = type(value)
  if kind == "table" then
    if #value > 0 or next(value) == nil then
      local parts = {}
      for _, v in ipairs(value) do parts[#parts + 1] = Json(v, indent .. "  ") end
      return "[" .. table.concat(parts, ",") .. "]"
    end
    local keys = {}
    for k in pairs(value) do keys[#keys + 1] = k end
    table.sort(keys)
    local parts = {}
    for _, k in ipairs(keys) do parts[#parts + 1] = string.format("%q: %s", k, Json(value[k], indent .. "  ")) end
    return "{" .. table.concat(parts, ",") .. "}"
  elseif kind == "number" then
    return value ~= value and "null" or string.format("%.3f", value)
  elseif kind == "boolean" then
    return tostring(value)
  elseif value == nil then
    return "null"
  end
  return string.format("%q", tostring(value))
end

-- ctx: the fake client's own helpers.
function Bench.Run(ctx)
  local ns, RunPending = ctx.ns, ctx.RunPending
  local function Fire(...) Bench.Chunk(ctx.Fire, ...) end
  -- The performance log of the addon (Core/Perf.lua) runs too: it times each handler of ours.
  AUCTIONDETONATOR_PERF = { on = true, version = 1 }
  collectgarbage("collect")
  rows[#rows + 1] = { name = "addon files read and run (" .. Bench.files .. ")", ms = Bench.filesMs, heapKB = Heap() - baseline,
    grewKB = Heap() - Bench.filesHeap }
  local market
  if SAVED then
    market = BiggestMarket()
    if market then
      local own = ns.Compat.GetMarketKey
      ns.Compat.GetMarketKey = function(faction)
        if faction then return own(faction) end
        return market
      end
    end
  else
    Measure("Companion data made (not the addon)", function() MakeData(ns) end)
    -- The data addon is not ours: the heap after it is the baseline of the addon's own.
    baseline = lastHeap
  end
  market = ns.Compat.GetMarketKey()

  Measure("ADDON_LOADED", function()
    Fire("ADDON_LOADED", "AuctionDetonator")
    RunPending()
  end)
  Measure("PLAYER_LOGIN (with the Companion prices)", function()
    Fire("PLAYER_LOGIN")
    RunPending()
    ctx.FireTimers()
    RunPending()
  end)
  Measure("idle, 600 frames (10 s at 60 fps)", function() ctx.RunUpdates(600) end, 600)
  Measure("auction house opened (and its automatic scan)", function()
    Fire("AUCTION_HOUSE_SHOW")
    RunPending()
  end)
  Measure("full scan of " .. ITEMS .. " items", function()
    ns.Market.StartSummary(true, true) -- one already running (the scan at opening) is waited for
    for _ = 1, 200 do
      RunPending()
      ctx.FireTimers()
      if not ns.Market.IsSummaryRunning() then break end
    end
    RunPending()
  end)
  Measure("auction house open, 600 frames", function() ctx.RunUpdates(600) end, 600)
  local ids = ItemsOf(ns, market)
  local tip = { lines = {} }
  function tip:AddDoubleLine(left) self.lines[#self.lines + 1] = left end
  function tip:Show() end
  function tip:GetOwner() return nil end
  Measure("1000 tooltips", function()
    local callback = ctx.Tooltip()
    for i = 1, 1000 do
      tip.lines = {}
      callback(tip, { id = ids[(i - 1) % #ids + 1] })
    end
  end, 1000)
  Measure("auction house closed", function()
    Fire("AUCTION_HOUSE_CLOSED")
    RunPending()
  end)
  Measure("mail opened and closed", function()
    Fire("MAIL_SHOW")
    RunPending()
    Fire("MAIL_CLOSED")
    RunPending()
  end)
  Measure("PLAYER_LOGOUT (before the save)", function()
    Fire("PLAYER_LOGOUT")
    RunPending()
  end)
  local text
  Measure("the save file written (our estimate of the game's)", function()
    local out = {}
    for _, name in ipairs(SAVED_NAMES) do
      out[#out + 1] = "\n" .. name .. " = "
      Serialize(_G[name], out)
    end
    text = table.concat(out)
  end)
  Measure("the save file read at the next login", function()
    local chunk = assert(loadstring(text))
    setfenv(chunk, {})
    chunk()
  end)

  local handlers = {}
  for name, row in pairs(AUCTIONDETONATOR_PERF and AUCTIONDETONATOR_PERF.events or {}) do
    handlers[#handlers + 1] = { name = name, n = row.n, ms = row.ms, max = row.max }
  end
  table.sort(handlers, function(a, b) return a.max > b.max end)
  local result = {
    handlers = handlers,
    when = os.date("!%Y-%m-%dT%H:%M:%SZ"), lua = jit and (jit.version .. (jit.status() and " JIT" or " interpreter")) or _VERSION,
    data = SAVED and "real account" or ("made up, " .. ITEMS .. " items"), items = ITEMS,
    savedBytes = Bench.savedBytes, dataBytes = Bench.dataBytes, saveBytes = #text, steps = rows,
    totalSeconds = os.clock() - started, heapKB = lastHeap - baseline,
  }
  local function print(line) io.stdout:write(line, "\n") end -- also with APEDO_QUIET=1
  print("")
  print(Pad("moment", 52) .. Pad("ms", 9) .. Pad("longest", 9) .. Pad("ms/frame", 10) .. Pad("garbage KB", 12) .. "addon heap MB")
  for _, row in ipairs(rows) do
    print(Pad(row.name, 52) .. Pad(string.format("%.1f", row.ms), 9) .. Pad(row.longestMs and string.format("%.0f", row.longestMs) or "", 9)
      .. Pad(row.frames and string.format("%.3f", row.ms / row.frames) or "", 10)
      .. Pad(row.garbageKB and string.format("%.0f", row.garbageKB) or "", 12)
      .. string.format("%.1f", (row.heapKB or 0) / 1024))
  end
  print(string.format("save file: %.1f MB (read at login: %s)", #text / 1048576,
    Bench.savedBytes and string.format("%.1f MB real", Bench.savedBytes / 1048576) or "made up"))
  local out = os.getenv("APEDO_BENCH_OUT")
  if out and out ~= "" then
    local f = assert(io.open(out, "w"))
    f:write(Json(result))
    f:close()
  end
  return result
end

return Bench
