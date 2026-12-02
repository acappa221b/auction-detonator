-- AuctionDetonator: the ONE queue for auction house requests.
-- Sends a job only when ns.AH.IsThrottledMessageSystemReady() says yes,
-- and never more than one job at a time.
local _, ns = ...

local Throttle = {}
ns.Throttle = Throttle

local TIMEOUT_SECONDS = 15
local MAX_RETRIES = 3

local queue = {}
local current = nil
local timeoutTimer = nil

local function IsReady()
  if not (ns.AH and ns.AH.IsThrottledMessageSystemReady) then
    return true
  end
  return ns.Compat.Plain(ns.AH.IsThrottledMessageSystemReady()) == true
end

local function CancelTimeout()
  if timeoutTimer then
    timeoutTimer:Cancel()
    timeoutTimer = nil
  end
end

local function StartTimeout()
  CancelTimeout()
  local job = current
  if C_Timer and C_Timer.NewTimer then
    timeoutTimer = C_Timer.NewTimer(job and job.timeout or TIMEOUT_SECONDS, function()
      ns.Debug("Throttle: timeout, releasing", job and job.label)
      if job and job.onGiveUp then
        pcall(job.onGiveUp, job)
      end
      Throttle.Done(job)
    end)
  end
end

local recheck = false
-- Who holds the queue now ({ buy = true }): nothing new goes out while a purchase waits for the
-- game's answer, so the game answers the purchase first (05/11/2026: a scan running next to a Buy
-- left the purchase without an answer, four times in a row).
local holders = {}

local function Pump()
  if current or #queue == 0 or next(holders) then
    return
  end
  if not IsReady() then
    ns.Debug("Throttle: waiting for AUCTION_HOUSE_THROTTLED_SYSTEM_READY")
    -- Asked again in a moment: the queue must not depend on that one event.
    if not recheck and C_Timer and C_Timer.NewTimer then
      recheck = true
      C_Timer.NewTimer(2, function()
        recheck = false
        Pump()
      end)
    end
    return
  end
  current = table.remove(queue, 1)
  StartTimeout()
  local job = current
  local ok, err = pcall(job.send, job)
  if not ok then
    ns.Debug("Throttle: job failed", job.label, err)
    Throttle.Done(job)
  end
end

-- sendFn(job) does the ns.AH call. The caller MUST call Throttle.Done(job)
-- when the answer arrives (or the timeout will do it). Returns the job.
-- opts.slot: a job of that slot still waiting in the queue is replaced (its opts.onReplaced runs):
--   moving the mouse over ten deals must not queue ten searches before the one you want.
-- opts.front: the job goes first in the queue (you are waiting for it to buy).
-- opts.market: a job of the market scan or its searches (Scan/Market.lua); Throttle.Clear drops only these.
-- opts.timeout: seconds before the queue gives up on its answer (TIMEOUT_SECONDS when not given).
function Throttle.Enqueue(sendFn, label, opts)
  local job = { send = sendFn, label = label or "job", retries = 0, slot = opts and opts.slot,
    onReplaced = opts and opts.onReplaced, market = opts and opts.market, timeout = opts and opts.timeout,
    onGiveUp = opts and opts.onGiveUp }
  if job.slot then
    for i, waiting in ipairs(queue) do
      if waiting.slot == job.slot then
        table.remove(queue, i)
        if waiting.onReplaced then
          pcall(waiting.onReplaced)
        end
        break
      end
    end
  end
  if opts and opts.front then
    table.insert(queue, 1, job)
  else
    queue[#queue + 1] = job
  end
  Pump()
  return job
end

-- job: the job whose answer came. A late answer of a job the queue already gave up on (timeout,
-- Clear) is ignored: it released the next job before, which then went out with another one.
function Throttle.Done(job)
  if job ~= nil and current ~= nil and job ~= current then
    return
  end
  CancelTimeout()
  current = nil
  Pump()
end

-- The market scan stops or makes room: its own jobs go. The others stay (an item's search you wait
-- for to buy was dropped here without a word, and its screen said "Searching..." for good).
function Throttle.Clear()
  if current and current.market then
    CancelTimeout()
    current = nil
  end
  for i = #queue, 1, -1 do
    if queue[i].market then
      table.remove(queue, i)
    end
  end
  -- The jobs left go on: a moment later, after the market's own Done() and Send() of this click.
  if not current and #queue > 0 and C_Timer and C_Timer.After then
    C_Timer.After(0, Pump)
  end
end

local function ClearAll()
  CancelTimeout()
  current = nil
  for i = #queue, 1, -1 do
    queue[i] = nil
  end
end

-- Holds the queue (on) for owner, or lets it go. Held, the jobs wait; the one already out still ends.
function Throttle.Hold(owner, on)
  holders[owner or "?"] = on and true or nil
  if not on then
    Pump()
  end
end

function Throttle.IsHeld()
  return next(holders) ~= nil
end

function Throttle.IsBusy()
  return current ~= nil or #queue > 0
end

function Throttle.QueueLength()
  return #queue
end

ns.Events.OnGame("AUCTION_HOUSE_THROTTLED_SYSTEM_READY", function()
  Pump()
end)

ns.Events.OnGame("AUCTION_HOUSE_THROTTLED_MESSAGE_DROPPED", function()
  if not current then
    return
  end
  local job = current
  CancelTimeout()
  current = nil
  job.retries = job.retries + 1
  if job.retries <= MAX_RETRIES then
    ns.Debug("Throttle: dropped, retrying", job.label, job.retries)
    table.insert(queue, 1, job)
  else
    ns.Debug("Throttle: dropped for good", job.label)
    if job.onGiveUp then
      pcall(job.onGiveUp, job)
    end
    ns.Events.Fire("ThrottleJobDropped", job.label)
  end
  Pump()
end)

ns.Events.OnGame("AUCTION_HOUSE_CLOSED", function()
  for owner in pairs(holders) do
    holders[owner] = nil
  end
  ClearAll()
end)
