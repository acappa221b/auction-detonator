-- Auction Detonator: the performance log (/adeto perf on | off | report), 17/11/2026.
--
-- Players said the addon is heavy: this measures it in the real game, on the player's own PC. It is
-- off by default; off, it costs one field check per event of ours. On, it writes the SavedVariable
-- AUCTIONDETONATOR_PERF, and tools/perf-report.lua turns it into a page (with the CPU, memory and GPU
-- of the game and of the Companion from tools/perf-sample.ps1, when that ran too):
--   loads   = { { at, ms, memKB } }  from our first file to ADDON_LOADED: our files and our saved data
--   samples = { { t, fps, memKB, ourMs, addonMs, uiMs, ah, mail, win } }  one a second, the last hour
--             ourMs: what our event handlers and tooltips took in that second; addonMs and uiMs: the
--             game's own profiler (C_AddOnProfiler), ms a frame for this addon and for all addons
--   marks   = { { t, name, memKB } }  the auction house, the mail and the vendor opened and closed,
--             scans, login, logout
--   events  = { [name] = { n, ms, max } }  every handler of ours, by event
--   frames  = { all, slow, ours }  frames, frames over SLOW_FRAME_MS, and those where our code took over OUR_FRAME_MS
-- This file loads first (all three TOCs): the load time starts here. It needs nothing of the others
-- until ADDON_LOADED.
local ADDON_NAME, ns = ...

local Perf = {}
ns.Perf = Perf

Perf.on = false
Perf.SAMPLES_MAX = 3600 -- one hour, one a second
Perf.MARKS_MAX = 2000
Perf.LOADS_MAX = 50
Perf.MEMORY_EVERY = 5 -- seconds: UpdateAddOnMemoryUsage walks every addon, it is not free
Perf.SLOW_FRAME_MS = 50
Perf.OUR_FRAME_MS = 8

local loadStart = debugprofilestop and debugprofilestop() or nil
local log -- AUCTIONDETONATOR_PERF while on
local frameMs, secondMs = 0, 0

local function Now()
  return debugprofilestop and debugprofilestop() or 0
end

-- This addon's memory in KB (the game counts it only when asked).
function Perf.MemoryKB()
  local update = (C_AddOns and C_AddOns.UpdateAddOnMemoryUsage) or UpdateAddOnMemoryUsage
  local get = (C_AddOns and C_AddOns.GetAddOnMemoryUsage) or GetAddOnMemoryUsage
  if not (update and get) then
    return nil
  end
  pcall(update)
  local ok, kb = pcall(get, ADDON_NAME)
  return ok and tonumber(kb) or nil
end

-- The game's own profiler: ms a frame (recent average) for this addon and for every addon together.
local function ProfilerMs()
  local P = C_AddOnProfiler
  local metric = Enum and Enum.AddOnProfilerMetric and Enum.AddOnProfilerMetric.RecentAverageTime
  if not (P and metric) then
    return nil, nil
  end
  local mine, all
  if P.GetAddOnMetric then
    local ok, value = pcall(P.GetAddOnMetric, ADDON_NAME, metric)
    mine = ok and tonumber(value) or nil
  end
  if P.GetOverallMetric then
    local ok, value = pcall(P.GetOverallMetric, metric)
    all = ok and tonumber(value) or nil
  end
  return mine, all
end

local function Stamp()
  if not log then
    return time()
  end
  return log.t0 + ((GetTime and GetTime() or 0) - log.g0)
end

-- One of our handlers took `ms` (Core/Events.lua, UI/Tooltip.lua).
function Perf.Record(name, ms)
  if not log then
    return
  end
  local row = log.events[name]
  if not row then
    row = { n = 0, ms = 0, max = 0 }
    log.events[name] = row
  end
  row.n = row.n + 1
  row.ms = row.ms + ms
  if ms > row.max then
    row.max = ms
  end
  frameMs = frameMs + ms
  secondMs = secondMs + ms
end

-- Times a piece of our code: local started = Perf.Start() ... Perf.Stop("name", started).
function Perf.Start()
  return Perf.on and Now() or nil
end

function Perf.Stop(name, started)
  if started then
    Perf.Record(name, Now() - started)
  end
end

function Perf.Mark(name)
  if not log then
    return
  end
  local marks = log.marks
  marks[#marks + 1] = { t = Stamp(), name = name, memKB = Perf.MemoryKB() }
  if #marks > Perf.MARKS_MAX then
    table.remove(marks, 1)
  end
end

---------------------------------------------------------------- the sampler

local sampler = CreateFrame("Frame")
Perf.frame = sampler
local second, frames, memoryIn = 0, 0, 0
local lastMemory

local function Shown(frame)
  return frame and frame.IsShown and frame:IsShown() and true or false
end

local function Sample()
  memoryIn = memoryIn - 1
  if memoryIn <= 0 then
    memoryIn = Perf.MEMORY_EVERY
    lastMemory = Perf.MemoryKB()
  end
  local mine, all = ProfilerMs()
  local samples = log.samples
  samples[#samples + 1] = {
    t = Stamp(), fps = GetFramerate and math.floor(GetFramerate() * 10 + 0.5) / 10 or nil, memKB = lastMemory,
    ourMs = math.floor(secondMs * 100 + 0.5) / 100, addonMs = mine, uiMs = all,
    ah = ns.ahOpen and true or nil, mail = Shown(_G.MailFrame) or nil, win = Shown(_G.AuctionDetonatorShell) or nil,
  }
  if #samples > Perf.SAMPLES_MAX then
    table.remove(samples, 1)
  end
  secondMs = 0
end

local function OnUpdate(_, elapsed)
  if not log then
    return
  end
  local counts = log.frames
  counts.all = counts.all + 1
  if elapsed * 1000 > Perf.SLOW_FRAME_MS then
    counts.slow = counts.slow + 1
    if frameMs > Perf.OUR_FRAME_MS then
      counts.ours = counts.ours + 1
    end
  end
  frameMs = 0
  frames = frames + 1
  second = second + elapsed
  if second >= 1 then
    second = 0
    frames = 0
    Sample()
  end
end

---------------------------------------------------------------- moments

local MARKED = {
  AUCTION_HOUSE_SHOW = "ah open", AUCTION_HOUSE_CLOSED = "ah closed", MAIL_SHOW = "mail open", MAIL_CLOSED = "mail closed",
  MERCHANT_SHOW = "vendor open", MERCHANT_CLOSED = "vendor closed", PLAYER_LOGIN = "login", PLAYER_LOGOUT = "logout",
  TRADE_SKILL_SHOW = "profession open", TRADE_SKILL_CLOSE = "profession closed",
}
local INTERNAL = { "ScanStarted", "ScanFinished", "CommunityImported", "PricesImported", "SearchDone" }
local hooked = false

local function OnEvent(_, event)
  Perf.Mark(MARKED[event] or event)
end

local function Begin()
  Perf.on = true
  for event in pairs(MARKED) do
    pcall(sampler.RegisterEvent, sampler, event)
  end
  sampler:SetScript("OnEvent", OnEvent)
  sampler:SetScript("OnUpdate", OnUpdate)
  if not hooked and ns.Events and ns.Events.On then
    hooked = true
    for _, name in ipairs(INTERNAL) do
      ns.Events.On(name, function()
        if Perf.on then
          Perf.Mark(name)
        end
      end)
    end
  end
end

local function Fresh()
  return {
    on = true, started = time(), version = 1, t0 = time(), g0 = GetTime and GetTime() or 0,
    game = GetBuildInfo and select(4, GetBuildInfo()) or nil,
    loads = {}, samples = {}, marks = {}, events = {}, frames = { all = 0, slow = 0, ours = 0 },
  }
end

-- /adeto perf on: a new log (the old one goes). Off keeps it saved until the next login, so that
-- tools/perf-report.lua can read it after you log out.
function Perf.Enable()
  log = Fresh()
  AUCTIONDETONATOR_PERF = log
  frameMs, secondMs, second, memoryIn = 0, 0, 0, 0
  Begin()
  Perf.Mark("perf on")
end

function Perf.Disable()
  if log then
    Perf.Mark("perf off")
    log.on = false
  end
  Perf.on = false
  log = nil
  sampler:SetScript("OnUpdate", nil)
  sampler:SetScript("OnEvent", nil)
  sampler:UnregisterAllEvents()
end

local function Top(count)
  local rows = {}
  for name, row in pairs(log and log.events or {}) do
    rows[#rows + 1] = { name = name, n = row.n, ms = row.ms, max = row.max }
  end
  table.sort(rows, function(a, b)
    return a.ms > b.ms
  end)
  local out = {}
  for i = 1, math.min(count, #rows) do
    out[i] = rows[i]
  end
  return out
end
Perf.Top = Top

function Perf.Report()
  local L = ns.L
  if not log then
    ns.Print(L["PERF_OFF"])
    return
  end
  local load = log.loads[#log.loads]
  ns.Print(L["PERF_REPORT"], math.floor((Perf.MemoryKB() or 0) / 1024 * 10 + 0.5) / 10,
    load and math.floor(load.ms + 0.5) or 0, log.frames.ours, log.frames.slow)
  for _, row in ipairs(Top(8)) do
    ns.Print("  %s: %d x, %.1f ms, max %.1f ms", row.name, row.n, row.ms, row.max)
  end
end

-- /adeto perf [on | off | report]
function Perf.Command(rest)
  local L = ns.L
  local word = string.lower(rest or "")
  if word == "on" then
    Perf.Enable()
    ns.Print(L["PERF_STARTED"])
  elseif word == "off" then
    Perf.Disable()
    ns.Print(L["PERF_STOPPED"])
  elseif word == "report" then
    Perf.Report()
  else
    ns.Print(Perf.on and L["PERF_STATUS_ON"] or L["PERF_STATUS_OFF"])
  end
end

-- At ADDON_LOADED: our saved log is read. Still on from the last session: the load time of this one
-- (our files and our saved data) goes in, and the log goes on.
sampler:RegisterEvent("ADDON_LOADED")
sampler:SetScript("OnEvent", function(self, event, name)
  if event ~= "ADDON_LOADED" or name ~= ADDON_NAME then
    return
  end
  self:UnregisterEvent("ADDON_LOADED")
  local saved = AUCTIONDETONATOR_PERF
  if type(saved) ~= "table" or not saved.on or saved.version ~= 1 then
    AUCTIONDETONATOR_PERF = nil -- off: nothing is kept
    self:SetScript("OnEvent", nil)
    return
  end
  log = saved
  log.t0, log.g0 = time(), GetTime and GetTime() or 0
  for _, key in ipairs({ "loads", "samples", "marks" }) do
    log[key] = type(log[key]) == "table" and log[key] or {}
  end
  log.events = type(log.events) == "table" and log.events or {}
  log.frames = type(log.frames) == "table" and log.frames or { all = 0, slow = 0, ours = 0 }
  local loads = log.loads
  loads[#loads + 1] = { at = time(), ms = loadStart and (Now() - loadStart) or nil, memKB = Perf.MemoryKB() }
  if #loads > Perf.LOADS_MAX then
    table.remove(loads, 1)
  end
  Begin()
  Perf.Mark("loaded")
end)
