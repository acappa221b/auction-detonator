-- AuctionDetonator: /adeto diag (only with /adeto debug), a test tool for a new game client.
--
-- It asks the game the same questions the addon asks and keeps the raw answers:
-- what the game is, which market key we use, and what two browse searches bring back (rows the
-- game sent, rows the addon kept, secret values, a few sample rows). The full summary scan adds
-- its own line when it ends. Everything goes to AUCTIONDETONATOR_DB.diag (saved on /reload) and
-- a short summary to the chat. Texts in English only: a tool for the team, not for players.
local _, ns = ...

local Diag = {}
ns.Diag = Diag

local Plain = ns.Compat.Plain

local MAX_RUNS = 10
local SAMPLE_ROWS = 8

local function Say(text, ...)
  ns.Print("diag: " .. text, ...)
end

local function Store()
  if not (ns.Config and ns.Config.Get("debug")) then
    return nil -- a team tool: it keeps nothing unless /adeto debug is on
  end
  local db = AUCTIONDETONATOR_DB
  if type(db) ~= "table" then
    return nil
  end
  db.diag = db.diag or {}
  return db.diag
end

-- A new run, the old ones kept (the last MAX_RUNS).
local function NewRun()
  local store = Store()
  if not store then
    return nil
  end
  local run = { at = date("%Y-%m-%d %H:%M:%S"), steps = {} }
  table.insert(store, run)
  while #store > MAX_RUNS do
    table.remove(store, 1)
  end
  return run
end

local function IsSecret(value)
  return issecretvalue ~= nil and issecretvalue(value) == true
end

-- The game's own browse rows, as they are now: how many, how many secret, a few samples.
local function ReadRawRows()
  local rows = ns.AH.GetBrowseResults and ns.AH.GetBrowseResults() or {}
  local out = { raw = #rows, secret = 0, noPrice = 0, sample = {} }
  for i, row in ipairs(rows) do
    local key = row.itemKey
    if IsSecret(row.minPrice) or (key and IsSecret(key.itemID)) then
      out.secret = out.secret + 1
    elseif not tonumber(row.minPrice) or row.minPrice <= 0 then
      out.noPrice = out.noPrice + 1
    end
    if i <= SAMPLE_ROWS and key then
      out.sample[#out.sample + 1] = string.format("item %s ilvl %s suffix %s price %s qty %s",
        tostring(Plain(key.itemID)), tostring(Plain(key.itemLevel)), tostring(Plain(key.itemSuffix)),
        tostring(Plain(row.minPrice)), tostring(Plain(row.totalQuantity)))
    end
  end
  out.full = Plain(ns.AH.HasFullBrowseResults and ns.AH.HasFullBrowseResults()) == true
  return out
end

-- Every quality filter the game knows (PoorQuality ... ArtifactQuality), as the Blizzard window
-- sends them by default.
local function QualityFilters()
  local filters = {}
  local enum = Enum and Enum.AuctionHouseFilter
  if type(enum) ~= "table" then
    return filters
  end
  for name, value in pairs(enum) do
    if type(name) == "string" and name:find("Quality$") then
      filters[#filters + 1] = value
    end
  end
  table.sort(filters)
  return filters
end

local function GameInfo()
  local interfaceVersion, buildNumber = ns.Compat.GetBuild()
  local realms = GetAutoCompleteRealms and Plain(GetAutoCompleteRealms())
  return {
    flavor = ns.Compat.GetFlavor(),
    project = WOW_PROJECT_ID,
    interface = interfaceVersion,
    build = buildNumber,
    version = ns.Compat.GetVersion(),
    market = ns.Compat.GetMarketKey(),
    region = ns.Compat.GetRegion(),
    realm = GetNormalizedRealmName and Plain(GetNormalizedRealmName()),
    connectedRealms = type(realms) == "table" and #realms or 0,
    faction = ns.Compat.GetFaction(),
    durations = table.concat(ns.Compat.DURATION_HOURS, "/"),
    priceStep = ns.Compat.PriceStep(),
    enabled = ns.enabled == true,
    errors = #ns.errors,
  }
end

local PROBES = {
  { name = "empty search, no filters", query = { text = "" } },
  { name = "empty search, every quality filter", query = { text = "" }, qualities = true },
}

local function RunProbe(run, index)
  local probe = PROBES[index]
  if not probe then
    Say("done. Saved in AUCTIONDETONATOR_DB.diag: /reload or log out to write it to disk.")
    return
  end
  if not ns.ahOpen then
    Say("the auction house closed: stopped.")
    return
  end
  local query = { text = probe.query.text, filters = probe.qualities and QualityFilters() or {} }
  local started = GetTime()
  ns.Market.Search(query, function(results)
    local step = ReadRawRows()
    step.name = probe.name
    step.filters = #query.filters
    step.kept = type(results) == "table" and #results or -1
    step.seconds = string.format("%.1f", GetTime() - started)
    run.steps[#run.steps + 1] = step
    Say("%s: game sent %d rows (secret %d, no price %d), addon kept %d, all pages %s, %ss.", probe.name,
      step.raw, step.secret, step.noPrice, step.kept, tostring(step.full), step.seconds)
    RunProbe(run, index + 1)
  end)
end

function Diag.Run()
  local run = NewRun()
  if not run then
    Say("the saved variables are not loaded yet.")
    return
  end
  run.game = GameInfo()
  local g = run.game
  Say("game %s (project %s, interface %s, build %s), addon %s, on: %s.", g.flavor, tostring(g.project),
    tostring(g.interface), tostring(g.build), g.version, tostring(g.enabled))
  Say("market %s (%d connected realms), faction %s, durations %s h, price step %dc, errors %d.", g.market,
    g.connectedRealms, g.faction, g.durations, g.priceStep, g.errors)
  if not ns.enabled then
    Say("the addon is off in this game: nothing to ask the auction house.")
    return
  end
  if not ns.ahOpen then
    Say("open the auction house and type /adeto diag again to test the searches.")
    return
  end
  if ns.Sniper and ns.Sniper.IsRunning() then
    Say("stop the Sniper first, then type /adeto diag again.")
    return
  end
  RunProbe(run, 1)
end

-- One measured search or scan (Scan/Market.lua): how many answers of each kind, the most rows the
-- game held, the time spent in our code. The last MAX_JOBS are kept.
local MAX_JOBS = 30
function Diag.NoteJob(m)
  local store = Store()
  if not store then
    return
  end
  store.jobs = store.jobs or {}
  m.at = date("%H:%M:%S")
  m.ms = math.floor(m.ms + 0.5)
  m.maxMs = math.floor(m.maxMs + 0.5)
  table.insert(store.jobs, m)
  while #store.jobs > MAX_JOBS do
    table.remove(store.jobs, 1)
  end
end

-- Time spent in a part of the addon (the Sniper screen refresh...): count, total and worst ms.
function Diag.Time(name, ms)
  local store = Store()
  if not store then
    return
  end
  store.timers = store.timers or {}
  local t = store.timers[name] or { count = 0, ms = 0, maxMs = 0 }
  store.timers[name] = t
  t.count = t.count + 1
  t.ms = math.floor(t.ms + ms + 0.5)
  t.maxMs = math.max(t.maxMs, math.floor(ms + 0.5))
end

-- While the Sniper sniffs: every frame of the game that took over 100 ms (ours or the game's own
-- auction window), to tell our work from the rest.
local SLOW_FRAME = 0.1
local watcher = CreateFrame and CreateFrame("Frame")
if watcher and watcher.SetScript then
  watcher:SetScript("OnUpdate", function(_, elapsed)
    if not (ns.Sniper and ns.Sniper.IsRunning() and ns.Config.Get("debug")) then
      return
    end
    Diag.Time("sniffFrames", 0)
    if elapsed > SLOW_FRAME then
      Diag.Time("sniffSlowFrame", elapsed * 1000)
    end
  end)
end

-- The full summary scan (it starts by itself when the auction house opens): its count goes in too.
ns.Events.On("ScanFinished", function(success, processed)
  local store = Store()
  if not store then
    return
  end
  store.scans = store.scans or {}
  table.insert(store.scans, { at = date("%Y-%m-%d %H:%M:%S"), flavor = ns.Compat.GetFlavor(),
    market = ns.Compat.GetMarketKey(), ok = success == true, items = processed or 0 })
  while #store.scans > MAX_RUNS do
    table.remove(store.scans, 1)
  end
end)
