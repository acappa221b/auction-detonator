-- AuctionDetonator: internal event bus + game event routing.
local _, ns = ...

local Events = {}
ns.Events = Events

local listeners = {}

-- Internal events (addon to addon).
function Events.On(name, callback)
  listeners[name] = listeners[name] or {}
  table.insert(listeners[name], callback)
end

function Events.Off(name, callback)
  local list = listeners[name]
  if not list then
    return
  end
  for i = #list, 1, -1 do
    if list[i] == callback then
      table.remove(list, i)
    end
  end
end

-- The performance log (Core/Perf.lua, /adeto perf on) times every event of ours; off, one check.
local Perf = ns.Perf

function Events.Fire(name, ...)
  local list = listeners[name]
  if not list then
    return
  end
  if Perf and Perf.on and debugprofilestop then
    local started = debugprofilestop()
    for i = 1, #list do
      local ok, err = xpcall(list[i], ns.Trace or tostring, ...)
      if not ok and ns.ReportError then
        ns.ReportError(name, err)
      end
    end
    Perf.Record(name, debugprofilestop() - started)
    return
  end
  for i = 1, #list do
    local ok, err = xpcall(list[i], ns.Trace or tostring, ...)
    if not ok and ns.ReportError then
      ns.ReportError(name, err)
    end
  end
end

-- Game events (Blizzard to addon).
local frame = CreateFrame("Frame")
Events.frame = frame -- the frame of every game event we listen to
local gameHandlers = {}

local function Dispatch(event, ...)
  local list = gameHandlers[event]
  if not list then
    return
  end
  if Perf and Perf.on and debugprofilestop then
    local started = debugprofilestop()
    for i = 1, #list do
      local ok, err = xpcall(list[i], ns.Trace or tostring, event, ...)
      if not ok and ns.ReportError then
        ns.ReportError(event, err)
      end
    end
    Perf.Record(event, debugprofilestop() - started)
    return
  end
  for i = 1, #list do
    local ok, err = xpcall(list[i], ns.Trace or tostring, event, ...)
    if not ok and ns.ReportError then
      ns.ReportError(event, err)
    end
  end
end

frame:SetScript("OnEvent", function(_, event, ...)
  Dispatch(event, ...)
end)

-- An event the game client does not know is still kept (Events.FireGame can send it, and the
-- tests do).
function Events.OnGame(event, callback)
  if not gameHandlers[event] then
    gameHandlers[event] = {}
    pcall(frame.RegisterEvent, frame, event)
  end
  table.insert(gameHandlers[event], callback)
end

-- Sends a "game" event from inside the addon (the tests use it).
function Events.FireGame(event, ...)
  Dispatch(event, ...)
end

function Events.OffGame(event, callback)
  local list = gameHandlers[event]
  if not list then
    return
  end
  for i = #list, 1, -1 do
    if list[i] == callback then
      table.remove(list, i)
    end
  end
  if #list == 0 then
    gameHandlers[event] = nil
    pcall(frame.UnregisterEvent, frame, event)
  end
end
