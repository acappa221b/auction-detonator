-- AuctionDetonator: buys a shopping list line by line. Each key press buys the next line:
-- it asks the real price and, when it fits the plan (+10%), confirms by itself.
-- Lines: { {itemID, qty, unit} }. Vendor-only items are not here (buy them at an NPC).
local _, ns = ...

local Run = {}
ns.ShoppingRun = Run

Run.TOLERANCE = 1.10
Run.TRIES = 3 -- a line that fails for a passing reason (no answer, the page changed) is tried again
-- A quote over the line's limit (the price went up, over the budget) waits for a key press of yours.
-- A key press this soon after it showed is the rhythm of the list (Enter, Enter, Enter), not a yes.
Run.OVER_WAIT = 2

-- One run at a time, and it has an owner: the screen and the list it was made for ("level",
-- "queue", "profit:<recipe>:<units>"). A screen only goes on with its own run: before (12/11/2026)
-- Enter on another recipe bought the next line of the list made for the recipe before.
local state = { lines = {}, index = 0, busy = false, spent = 0, failed = 0, budget = nil, owner = nil, overAt = nil }

local function Now()
  return GetTime and GetTime() or time()
end

local function Changed()
  ns.Events.Fire("ShoppingRunChanged")
end

-- owner: who the run belongs to (see above); nil for a run of nobody (tests, the API).
function Run.Start(lines, budget, owner)
  if state.busy then
    ns.Buy.Cancel() -- the quote of the run before never becomes a purchase of this one
  end
  state.lines, state.index, state.busy, state.spent, state.failed = lines or {}, 1, false, 0, 0
  state.budget, state.owner, state.overAt = budget, owner, nil
  for _, line in ipairs(state.lines) do
    line.status, line.got, line.tries = "waiting", 0, 0
  end
  Changed()
end

function Run.Current()
  return state.lines[state.index]
end

-- owner given: the numbers of that owner's run only (zeros when the run is someone else's).
function Run.Progress(owner)
  if owner ~= nil and state.owner ~= owner then
    return 0, 0, 0, 0
  end
  return state.index - 1, #state.lines, state.spent, state.failed
end

-- owner given: true only for that owner's run.
function Run.IsActive(owner)
  if owner ~= nil and state.owner ~= owner then
    return false
  end
  return state.index > 0 and state.index <= #state.lines
end

function Run.Owner()
  return state.owner
end

-- owner given: stops only that owner's run (a screen never stops the list of another one).
function Run.Stop(owner)
  if owner ~= nil and state.owner ~= owner then
    return
  end
  local busy = state.busy
  state.lines, state.index, state.busy, state.owner, state.overAt = {}, 0, false, nil, nil
  if busy or owner == nil then
    ns.Buy.Cancel()
  end
  Changed()
end

local function Advance(status)
  local line = state.lines[state.index]
  if line then
    line.status = status
  end
  state.index = state.index + 1
  state.busy = false
  Changed()
end

-- MUST run from a click or key press.
function Run.Next()
  local line = state.lines[state.index]
  local pending = ns.Buy.GetPending()
  -- Only the quote of this run's own line: a quote another screen asked for is never paid from here.
  if pending and pending.total and not pending.confirmed and state.busy and line and pending.itemID == line.itemID then
    if pending.maxTotal and pending.total > pending.maxTotal and state.overAt and Now() - state.overAt < Run.OVER_WAIT then
      return false -- over the limit, and the key came at once: see OVER_WAIT
    end
    return ns.Buy.Confirm() -- the game asked for a key press to confirm
  end
  if not line or state.busy then
    return false
  end
  if ns.Buy.IsWaiting() then
    return false -- a purchase still waits for its answer: the screens say "a moment"
  end
  local want = line.qty - (line.got or 0)
  local maxTotal = math.floor((line.unit or 0) * want * Run.TOLERANCE)
  if state.budget then
    maxTotal = math.min(maxTotal, state.budget - state.spent)
  end
  -- Busy before the call: on TBC and Classic Era the answer (the price, or none on sale) can come
  -- inside it. Marked after, that answer was lost and the line stayed on "Buying..." for good.
  -- The limit of an automatic confirm comes only from your own scans. A price someone else sent
  -- (guild sync, a shared string, the community: line.imported, or the latest price now) never
  -- buys by itself: the quote shows and a key press confirms, and it is no "price went up" baseline.
  local _, _, _, importedNow = ns.DB.GetLatest(line.itemID)
  local own = not (line.imported or importedNow)
  state.busy = true
  state.overAt = nil
  line.status = "buying"
  if ns.Buy.StartCommodity(line.itemID, want, own and line.unit or nil, { autoConfirm = own, maxTotal = maxTotal }) then
    Changed()
    return state.busy
  end
  if state.busy and state.lines[state.index] == line then
    state.failed = state.failed + 1
    Advance("failed")
  end
  return false
end

ns.Events.On("Bought", function(job)
  local line = state.lines[state.index]
  if state.busy and line and job.itemID == line.itemID then
    local units = job.bought or job.quantity or 0
    local share = job.quantity and job.quantity > 0 and math.min(1, units / job.quantity) or 1
    state.spent = state.spent + math.floor((job.total or 0) * share)
    line.got = (line.got or 0) + units
    if line.got < line.qty and units > 0 then
      -- Part of the line (TBC and Classic Era: the page had fewer, a stack failed): the next key
      -- press buys the rest.
      state.busy = false
      line.status = "partial"
      Changed()
    else
      Advance("bought")
    end
  end
end)

-- Lines that cannot be bought (none on sale, an error) fail and the run goes on. A passing reason
-- (no answer in time, the auction house busy, someone faster) leaves the line for the next key
-- press, up to TRIES times.
local FINAL = { unavailable = true, error = true, price_up = true }

ns.Events.On("BuyFailed", function(reason)
  if not state.busy then
    return
  end
  local line = state.lines[state.index]
  if line and not FINAL[reason] then
    line.tries = (line.tries or 0) + 1
    if line.tries < Run.TRIES then
      state.busy = false
      line.status = (line.got or 0) > 0 and "partial" or "waiting"
      Changed()
      return
    end
  end
  state.failed = state.failed + 1
  Advance("failed")
end)

-- The quote of the line came and it is over the line's limit: from now, OVER_WAIT before a key pays it.
ns.Events.On("BuyQuote", function(job)
  local line = state.lines[state.index]
  if state.busy and line and job and job.itemID == line.itemID and job.total and job.maxTotal and job.total > job.maxTotal then
    state.overAt = state.overAt or Now()
  end
end)

-- The quote the line waited for was dropped (another screen asked for a price, the window closed):
-- no "failed" follows that, so the line is free again for the next key press. Before, the run
-- stayed busy and Enter did nothing until the auction house closed.
ns.Events.On("BuyCancelled", function(job, why)
  local line = state.lines[state.index]
  if state.busy and not why and line and job and job.itemID == line.itemID then
    state.busy, state.overAt = false, nil
    line.status = (line.got or 0) > 0 and "partial" or "waiting"
    Changed()
  end
end)

-- The last failure leaves the line for the next key press (the screens say "Enter: again").
function Run.WillRetry()
  local line = state.lines[state.index]
  return not state.busy and line ~= nil and (line.tries or 0) > 0
end

ns.Events.OnGame("AUCTION_HOUSE_CLOSED", function()
  if state.index > 0 then
    state.busy = false
  end
end)
