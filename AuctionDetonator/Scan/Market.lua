-- AuctionDetonator: the ONE owner of the game's browse results.
--
-- The summary scan (whole market, every page) and the Buy tab searches use the same
-- browse result list in the game, and each new browse replaces the old one. So both live
-- here, with one rule: a search wins, the scan waits and resumes after it.
--
--   * A search that arrives while a scan page is in flight waits for that page's answer
--     (it is thrown away), then goes out. No answer from an old request is ever taken
--     for a new one.
--   * After the search, a paused scan starts again by itself.
local _, ns = ...

local Market = {}
ns.Market = Market

local L = ns.L
local Plain = ns.Compat.Plain

local RESCAN_MIN_SECONDS = 600 -- auto scan at most once every 10 minutes
local AUTOSCAN_DELAY = 1.5     -- let the Blizzard UI finish opening first
local RESUME_DELAY = 2
local INFLIGHT_WAIT = 5        -- max wait for an old answer before a search goes out

ns.ahOpen = false

local owner = nil      -- "summary" | "search" | nil: who the next browse answer belongs to
local inflight = false -- a browse request was sent and its answer did not arrive yet
local inflightJob = nil -- its job in the queue: only its own answer ends it there (Throttle.Done)
local discard = false  -- the next answer belongs to a request nobody wants anymore
local waitingSearch = nil -- a search waiting for the old answer
local waitTimer = nil
local behindScan = false -- the waiting search waits for the whole read (TBC, Classic Era), not an old answer

local summary = { running = false, paused = false, startedAt = 0, processed = 0 }
local fullWait = nil -- TBC and Classic Era: the timer that starts the scan when the game allows a getAll
local FULL_WAIT_CHECK = 10 -- seconds between two looks
local fullWaitTold = false -- the wait was told in this visit to the auction house
local search = nil -- { callback, results }

-- What each search or scan cost (answers of each kind, rows the game had, time spent in our code),
-- kept by /adeto diag (Scan/Diag.lua) to find what makes the Sniper slow.
local measure = {}
local function Clock()
  return debugprofilestop and debugprofilestop() or 0
end

local function Measured(kind, eventName, started)
  local m = measure[kind]
  if not m then
    m = { kind = kind, updated = 0, added = 0, failed = 0, ms = 0, maxMs = 0, maxRaw = 0, moreRequests = 0 }
    measure[kind] = m
  end
  local ms = Clock() - started
  m[eventName] = m[eventName] + 1
  m.ms = m.ms + ms
  m.maxMs = math.max(m.maxMs, ms)
  local raw = ns.AH.GetNumBrowseResults and tonumber(Plain(ns.AH.GetNumBrowseResults()))
  if raw then
    m.maxRaw = math.max(m.maxRaw, raw)
  end
end

local function MeasureDone(kind, rows, ok)
  local m = measure[kind]
  measure[kind] = nil
  if m and ns.Diag and ns.Diag.NoteJob then
    m.rows, m.ok = rows or 0, ok == true
    ns.Diag.NoteJob(m)
  end
end

local function MoreRequested(kind)
  local m = measure[kind]
  if m then
    m.moreRequests = m.moreRequests + 1
  end
end

---------------------------------------------------------------- helpers

-- Every row of one scan shares one scan ID: an item with random bonuses keeps its cheapest row.
local scanSerial = 0
local function NewScanID()
  scanSerial = scanSerial + 1
  return scanSerial
end

-- noSave: rows that are not all of an item's auctions (the Sniper's look at the newest auctions on
-- TBC and Classic Era): they are judged, never saved as the item's price. A row with partial = true
-- (only the cheapest page was read) saves its price, not its units.
-- from, to: only these rows (a slice of a scan page); all of them without.
local function Collect(rows, into, countOnly, scanID, noSave, from, to)
  local count = 0
  local now = time()
  scanID = scanID or NewScanID()
  for i = from or 1, to or #(rows or {}) do
    local row = rows[i]
    local key = row and row.itemKey
    local price = row and tonumber(Plain(row.minPrice))
    local quantity = row and (Plain(row.totalQuantity) or 0)
    local suffix = ns.Compat.KeyVariant(key)
    local partial = row and row.partial == true
    if suffix ~= 0 and not noSave then
      ns.DB.SetVariantSeen(key.itemID, suffix, price, quantity, now, nil, scanID, Plain(key.itemLevel), partial)
    end
    if key and price and (noSave and price > 0 or ns.DB.SetSeen(key.itemID, price, quantity, now, nil, scanID, partial)) then
      count = count + 1
      if not countOnly then
        into[#into + 1] = {
          itemKey = key,
          itemID = key.itemID,
          minPrice = price,
          totalQuantity = quantity,
          mine = Plain(row.containsOwnerItem) == true,
        }
      end
    end
  end
  return count
end

local function HasFullResults()
  return Plain(ns.AH.HasFullBrowseResults()) == true
end

-- Throttle.Clear drops only the market's own jobs. 30 s: a slow answer on a busy server still counts.
local MARKET_JOB = { market = true, timeout = 30 }

local function Send(kind, sendFn)
  ns.Throttle.Enqueue(function(job)
    owner = kind
    inflight, inflightJob = true, job
    sendFn()
  end, kind, MARKET_JOB)
end

-- The answer in flight is no longer awaited: its job leaves the queue.
local function EndInflight()
  local job = inflightJob
  inflight, inflightJob = false, nil
  ns.Throttle.Done(job)
end

local function CancelWaitTimer()
  if waitTimer then
    waitTimer:Cancel()
    waitTimer = nil
  end
end

---------------------------------------------------------------- summary scan

local ReleaseBehindScan -- below: a search that waited for the whole read goes out

local function FinishSummary(success)
  if not summary.running then
    return
  end
  summary.running = false
  summary.paused = false
  if C_Timer and C_Timer.After then
    C_Timer.After(0, function()
      ReleaseBehindScan()
    end)
  else
    ReleaseBehindScan()
  end
  local elapsed = GetTime() - summary.startedAt
  if success then
    ns.GetMarketDB().lastScan = time()
    ns.GetMarketDB().lastFullCount = summary.processed -- how many items the whole market has (the Sniper's bar)
    -- Every page was read: what this scan did not see is not on sale anymore.
    ns.DB.MarkGoneSince(summary.startedTime)
    ns.Print(L["SCAN_DONE"], summary.processed, string.format("%.1f", elapsed))
  else
    ns.Print(L["SCAN_FAILED"])
  end
  MeasureDone("summary", summary.processed, success)
  ns.Companion.LogScan("summary", summary.startedTime, time(), summary.processed, success)
  ns.Events.Fire("ScanFinished", success, summary.processed)
  -- The old auction house (TBC, Classic Era): while it stays open, the next getAll scan comes by itself
  -- when the game allows it (every 15 minutes), so prices and sales pile up for the Sniper and NPC To AH.
  if success and ns.AH.FullScanWait and ns.ahOpen and ns.Config.Get("autoScanOnOpen") and C_Timer then
    C_Timer.After(1, function()
      if ns.ahOpen and not summary.running then
        Market.StartSummary(true, true)
      end
    end)
  end
end

-- 17/11/2026 (docs/PERFORMANCE.md): a page of the scan (500 items) is saved a slice a frame, at
-- most SLICE_MS of our code in one frame; the next page is asked for when this one is saved. In one
-- go, each page froze a slow PC for about a tenth of a second (48 times in a scan). Without the
-- game's clock (debugprofilestop): SLICE_ROWS rows a frame.
Market.SLICE_MS = 4
Market.SLICE_ROWS = 150
local slicing = nil -- the page being saved: { rows, from, scanID }

local function NextSummaryPage()
  if not (summary.running and not summary.paused) then
    return -- the scan stopped (or a search paused it: it starts again by itself)
  end
  if HasFullResults() then
    FinishSummary(true)
  else
    Send("summary", function()
      MoreRequested("summary")
      ns.AH.RequestMoreBrowseResults()
    end)
  end
end

-- One chain of slices per page: a newer page (the scan started again) ends the older chain.
local function SaveSlice(job)
  if job ~= slicing then
    return
  end
  if job.scanID ~= summary.scanID or not summary.running then
    slicing = nil
    return
  end
  local timed = debugprofilestop ~= nil
  local batch = timed and 25 or Market.SLICE_ROWS -- with the clock: a look at it every 25 rows
  local started = Clock()
  local rows, count = job.rows, #job.rows
  while job.from <= count do
    local last = math.min(count, job.from + batch - 1)
    summary.processed = summary.processed + Collect(rows, nil, true, summary.scanID, nil, job.from, last)
    job.from = last + 1
    if job.from <= count and (not timed or Clock() - started >= Market.SLICE_MS) and C_Timer and C_Timer.After then
      C_Timer.After(0, function()
        SaveSlice(job)
      end)
      return
    end
  end
  slicing = nil
  NextSummaryPage()
end

local function SummaryPage(rows, isFirstPage)
  if isFirstPage then
    summary.processed = 0
  end
  -- A copy of the list: the game's own table may change before the last slice.
  local copy = {}
  for i = 1, #(rows or {}) do
    copy[i] = rows[i]
  end
  slicing = { rows = copy, from = 1, scanID = summary.scanID }
  SaveSlice(slicing)
end

function Market.IsSavingPage()
  return slicing ~= nil
end

local function SendSummaryQuery()
  Send("summary", function()
    ns.AH.SendBrowseQuery({
      searchString = "",
      sorts = {},
      filters = {},
      itemClassFilters = {},
    })
  end)
end

function Market.IsSummaryRunning()
  return summary.running
end

function Market.StartSummary(force, quiet)
  if not ns.enabled then
    return false
  end
  if not (ns.AH and ns.AH.SendBrowseQuery) then
    return false
  end
  if not ns.ahOpen then
    if not quiet then
      ns.Print(L["SCAN_NEED_AH"])
    end
    return false
  end
  if summary.running then
    if not quiet then
      ns.Print(L["SCAN_RUNNING"])
    end
    return false
  end
  if ns.Sniper and ns.Sniper.IsRunning() then
    return false -- the Sniper rounds already save every price they see
  end
  local market = ns.GetMarketDB()
  if not force and market.lastScan and (time() - market.lastScan) < RESCAN_MIN_SECONDS then
    ns.Debug("Market: scan skipped, last scan was recent")
    return false
  end
  -- The old auction house (TBC, Classic Era): the whole market comes in one "getAll" answer, which
  -- the game allows once every 15 minutes. Without it a scan reads 50 auctions a page (800 pages on a
  -- big server): it waits for the getAll instead, and starts by itself.
  local wait = ns.AH.FullScanWait and ns.AH.FullScanWait() or 0
  if wait > 0 then
    if not fullWait then
      if not quiet or not fullWaitTold then
        fullWaitTold = true -- the automatic scans say it once per visit to the auction house
        ns.Print(L["SCAN_FULL_WAIT"], math.max(1, math.ceil(wait / 60)))
      end
      if C_Timer and C_Timer.NewTicker then
        fullWait = C_Timer.NewTicker(FULL_WAIT_CHECK, function()
          if not ns.ahOpen then
            Market.CancelFullWait()
          elseif ns.AH.FullScanWait() == 0 then
            Market.CancelFullWait()
            Market.StartSummary(true, true)
          end
        end)
      end
    end
    return false
  end
  summary.running = true
  summary.paused = false
  summary.startedAt = GetTime()
  summary.startedTime = time()
  summary.scanID = NewScanID()
  summary.processed = 0
  ns.Print(L["SCAN_START"])
  ns.Events.Fire("ScanStarted")
  if search or waitingSearch then
    summary.paused = true -- a search is busy: the scan starts after it
  else
    SendSummaryQuery()
  end
  return true
end

-- Is a scan waiting for the game's getAll (TBC, Classic Era)?
function Market.IsWaitingForFullScan()
  return fullWait ~= nil
end

function Market.CancelFullWait()
  if fullWait then
    fullWait:Cancel()
    fullWait = nil
  end
end

function Market.AbortSummary(silent)
  if not summary.running then
    return
  end
  summary.running = false
  summary.paused = false
  if owner == "summary" and inflight then
    discard = true
  end
  ns.Throttle.Clear()
  if not silent then
    ns.Print(L["SCAN_ABORTED"])
  end
  ReleaseBehindScan()
  ns.Companion.LogScan("summary", summary.startedTime, time(), summary.processed, false)
  ns.Events.Fire("ScanFinished", false, summary.processed)
end

---------------------------------------------------------------- searches

local function ResumeSummary()
  if not (summary.running and summary.paused) then
    return
  end
  local function Go()
    if summary.running and summary.paused and ns.ahOpen and not search and not waitingSearch then
      if ns.AH.FullScanWait and ns.AH.FullScanWait() > 0 then
        -- The old auction house (TBC, Classic Era): the search took the getAll's place, and the game
        -- allows the next one later. The scan waits for it (StartSummary) instead of 50 auctions a page.
        summary.running, summary.paused = false, false
        ns.Events.Fire("ScanFinished", false, summary.processed)
        Market.StartSummary(true, true)
        return
      end
      summary.paused = false
      summary.processed = 0
      SendSummaryQuery()
    end
  end
  if C_Timer and C_Timer.After then
    C_Timer.After(RESUME_DELAY, Go)
  else
    Go()
  end
end

local function DeliverSearch(results)
  local job = search
  search = nil
  MeasureDone("search", type(results) == "table" and #results or 0, results ~= nil)
  ns.Companion.LogScan("search", job and job.startedTime, time(), type(results) == "table" and #results or 0, true)
  ns.Events.Fire("SearchDone", results)
  if job then
    local ok, err = pcall(job.callback, results)
    if not ok then
      ns.Debug("Market search callback error", err)
    end
  end
  ResumeSummary()
end

local function SendWaitingSearch()
  CancelWaitTimer()
  local job = waitingSearch
  waitingSearch = nil
  behindScan = false
  if not job then
    return
  end
  search = { callback = job.callback, results = {}, allPages = job.allPages, onPage = job.onPage,
    scanID = NewScanID(), startedTime = time(), bySniper = job.bySniper, noSave = job.noSave }
  Send("search", job.send)
end

-- A page of a search with more pages to come: onPage(rows of this page), so the Sniper shows
-- deals while the round still reads the rest of the market.
local function Page(job, rows)
  if job and job.onPage and #rows > 0 then
    local ok, err = pcall(job.onPage, rows)
    if not ok then
      ns.Debug("Market page callback error", err)
    end
  end
end

-- A search from another screen while the Sniper runs: the Sniper waits a moment and goes on by
-- itself, and says so (before, the search took its round away without a word).
local function MakeRoomForSearch(bySniper)
  if not bySniper and ns.Sniper and ns.Sniper.IsRunning() and ns.Sniper.PauseFor then
    ns.Sniper.PauseFor(ns.Sniper.SEARCH_PAUSE)
  end
end

-- The old auction house (TBC, Classic Era): a search never waits for a getAll answer that has not
-- come (it can take a minute): that getAll is dropped and the search goes now. Only when the answer
-- is already here (read and handed out in a second or two) the search goes right after it, so the
-- prices of the whole market are kept. Safety: after GETALL_WAIT seconds the search goes anyway.
local GETALL_WAIT = 10

local function ReadingWholeMarket()
  return summary.running and not summary.paused and ns.AH.WholeReadArrived ~= nil
    and ns.AH.WholeReadArrived() == true
end

local function StartSearch(sendFn, callback, allPages, onPage, bySniper, noSave)
  if waitingSearch then
    -- A newer search replaces the one waiting (for the whole read, or for an old answer): the old
    -- one is told, so its screen never says "Searching..." for good.
    local old = waitingSearch
    waitingSearch = nil
    pcall(old.callback, nil)
  end
  if ReadingWholeMarket() then
    if search then
      local old = search
      search = nil
      pcall(old.callback, nil)
    end
    waitingSearch = { send = sendFn, callback = callback, allPages = allPages, onPage = onPage, bySniper = bySniper,
      noSave = noSave }
    behindScan = true
    CancelWaitTimer()
    if C_Timer and C_Timer.NewTimer then
      waitTimer = C_Timer.NewTimer(GETALL_WAIT, function()
        waitTimer = nil
        if not (behindScan and waitingSearch) then
          return
        end
        -- The whole read never ended: the search goes now, the scan waits for the next getAll.
        behindScan = false
        if summary.running then
          summary.paused = true
        end
        ns.Throttle.Clear()
        if inflight then
          EndInflight()
        end
        discard = false
        SendWaitingSearch()
      end)
    end
    return
  end
  if search then
    -- A newer search replaces the one still running. Its answer is thrown away.
    local old = search
    search = nil
    if inflight and owner == "search" then
      discard = true
    else
      -- Its request still waited in the queue (the auction house was busy, or the next page of an
      -- all-pages round): it goes. Left there, it went out first and its rows were handed to the new
      -- search, whose own answer was then thrown away (12/11/2026).
      ns.Throttle.Clear()
    end
    pcall(old.callback, nil)
  end
  if summary.running and not summary.paused then
    summary.paused = true
    ns.Throttle.Clear()
    if inflight and owner == "summary" then
      if ns.AH.AbandonWholeRead and ns.AH.AbandonWholeRead() then
        -- The old auction house: its getAll answer has not come. Dropped: the search goes now.
        EndInflight()
      else
        discard = true
      end
    end
  end
  waitingSearch = { send = sendFn, callback = callback, allPages = allPages, onPage = onPage, bySniper = bySniper,
    noSave = noSave }
  if inflight and discard then
    -- Wait for the old answer first (or give up waiting after a few seconds).
    CancelWaitTimer()
    if C_Timer and C_Timer.NewTimer then
      waitTimer = C_Timer.NewTimer(INFLIGHT_WAIT, function()
        waitTimer = nil
        discard = false
        EndInflight()
        SendWaitingSearch()
      end)
    end
    return
  end
  SendWaitingSearch()
end

ReleaseBehindScan = function()
  if not (behindScan and waitingSearch) then
    return
  end
  local job = waitingSearch
  waitingSearch, behindScan = nil, false
  CancelWaitTimer()
  if not ns.ahOpen then
    return
  end
  StartSearch(job.send, job.callback, job.allPages, job.onPage, job.bySniper)
end

-- query = { text, minLevel, maxLevel, filters = {AuctionHouseFilter...}, classFilters = {...},
--           allPages = true to read every page (the Sniper with no filter) }
-- onPage(rows): optional, called for each page while more pages come.
-- bySniper: the Sniper's own rounds (any other search pauses the Sniper for a moment).
function Market.Search(query, callback, onPage, bySniper)
  MakeRoomForSearch(bySniper)
  StartSearch(function()
    local browse = {
      searchString = query.text or "",
      sorts = ns.Compat.PriceSort(),
      minLevel = query.minLevel or 0,
      maxLevel = query.maxLevel or 0,
      filters = query.filters or {},
      itemClassFilters = query.classFilters or {},
    }
    ns.AH.SendBrowseQuery(browse)
  end, callback, query.allPages, onPage, bySniper)
end

-- Up to 100 exact items (a shopping list, or close names found by the search).
function Market.SearchItems(itemIDs, callback, bySniper)
  MakeRoomForSearch(bySniper)
  local keys = {}
  for i = 1, math.min(#itemIDs, 100) do
    keys[i] = ns.Compat.MakeItemKey(itemIDs[i])
  end
  StartSearch(function()
    ns.AH.SearchForItemKeys(keys, ns.Compat.PriceSort())
  end, callback, nil, nil, bySniper)
end

-- The old auction house (TBC, Classic Era): the new auctions only (the last pages), for the Sniper
-- between reads of the whole market.
function Market.SearchNewest(callback)
  StartSearch(function()
    ns.AH.SendNewestQuery()
  end, callback, nil, nil, true, true) -- only the Sniper reads the newest auctions; never saved
end

function Market.IsBusy()
  return summary.running or search ~= nil or waitingSearch ~= nil
end

-- A search waits for the whole read of the old auction house (TBC, Classic Era) to end.
function Market.IsSearchWaitingForScan()
  return behindScan and waitingSearch ~= nil
end

-- The Sniper pauses for a purchase (Sniper.Suspend): its round in flight is dropped now, with the
-- pages still to ask. Before, the round went on reading the market page after page while you bought.
function Market.CancelSniperSearch()
  if waitingSearch and waitingSearch.bySniper then
    waitingSearch, behindScan = nil, false
    CancelWaitTimer()
  end
  if not (search and search.bySniper) then
    return
  end
  search = nil
  ns.Throttle.Clear() -- its next page, still in the queue
  if inflight and owner == "search" then
    if ns.AH.DropBrowse and ns.AH.DropBrowse() then
      EndInflight() -- the old auction house forgot it: no answer comes for it
      discard = false
    else
      discard = true -- its answer is thrown away when it comes
    end
  end
end

-- A purchase cannot wait a minute for the scan's getAll answer (TBC, Classic Era): one that has not
-- come is dropped, and the scan waits for the next getAll. Returns "reading" when the answer is being
-- read now (it ends in a few seconds: the purchase waits for it).
function Market.MakeRoomForPurchase()
  if not (ns.AH.IsReadingAll and ns.AH.IsReadingAll()) then
    return nil
  end
  if ns.AH.WholeReadArrived and ns.AH.WholeReadArrived() then
    return "reading"
  end
  if summary.running and not summary.paused and owner == "summary" and inflight and ns.AH.AbandonWholeRead() then
    EndInflight()
    discard = false
    summary.paused = true
    ResumeSummary() -- the scan waits for the next getAll (StartSummary)
    return true
  end
  return nil
end

-- A search of another screen (not the Sniper's) is on its way or waits to go out.
function Market.IsOtherSearch()
  return (search ~= nil and not search.bySniper) or (waitingSearch ~= nil and not waitingSearch.bySniper)
end

---------------------------------------------------------------- events

-- Returns true when this answer must be ignored.
local function TakeAnswer()
  if not inflight then
    return true -- we sent nothing: it is the Blizzard window's own search
  end
  EndInflight()
  if discard then
    discard = false
    if waitingSearch then
      SendWaitingSearch()
    end
    return true
  end
  return false
end

local OnUpdated, OnAdded -- below

ns.Events.OnGame("AUCTION_HOUSE_BROWSE_RESULTS_UPDATED", function()
  if TakeAnswer() then
    return
  end
  local kind, started = owner, Clock()
  OnUpdated()
  Measured(kind, "updated", started)
end)

ns.Events.OnGame("AUCTION_HOUSE_BROWSE_RESULTS_ADDED", function(_, added)
  if TakeAnswer() then
    return
  end
  local kind, started = owner, Clock()
  OnAdded(added)
  Measured(kind, "added", started)
end)

function OnUpdated()
  if owner == "summary" and summary.running and not summary.paused then
    SummaryPage(ns.AH.GetBrowseResults(), true)
  elseif owner == "search" and search then
    search.results = {}
    Collect(ns.AH.GetBrowseResults(), search.results, false, search.scanID, search.noSave)
    if search.allPages and not HasFullResults() then
      Page(search, search.results)
      Send("search", function()
        MoreRequested("search")
        ns.AH.RequestMoreBrowseResults()
      end)
    else
      DeliverSearch(search.results)
    end
  end
end

-- Adds a page's rows to a search's results. The old auction house (TBC) can bring the same item
-- again on a later page: it joins its row (cheapest price, quantities added) instead of a second row.
local function MergeRows(results, rows)
  results.byKey = results.byKey or {}
  for i, row in ipairs(results) do
    if i > (results.indexed or 0) then
      results.byKey[row.itemID .. ":" .. ns.Compat.KeyVariant(row.itemKey)] = row
      results.indexed = i
    end
  end
  for _, row in ipairs(rows) do
    local key = row.itemID .. ":" .. ns.Compat.KeyVariant(row.itemKey)
    local old = results.byKey[key]
    if old then
      old.minPrice = math.min(old.minPrice, row.minPrice)
      old.totalQuantity = (old.totalQuantity or 0) + (row.totalQuantity or 0)
      old.mine = old.mine or row.mine
    else
      results[#results + 1] = row
      results.byKey[key] = row
      results.indexed = #results
    end
  end
end

function OnAdded(added)
  if owner == "summary" and summary.running and not summary.paused then
    SummaryPage(added, false)
  elseif owner == "search" and search then
    local rows = {}
    Collect(added, rows, false, search.scanID, search.noSave)
    MergeRows(search.results, rows)
    if HasFullResults() then
      DeliverSearch(search.results)
    else
      Page(search, rows)
      Send("search", function()
        MoreRequested("search")
        ns.AH.RequestMoreBrowseResults()
      end)
    end
  end
end

-- The queue gave up on the answer: the same as a failure, or the screen waits for good.
MARKET_JOB.onGiveUp = function(job)
  if inflightJob ~= job or TakeAnswer() then
    return
  end
  if owner == "search" and search then
    DeliverSearch(nil)
  elseif owner == "summary" then
    FinishSummary(false)
  end
end

ns.Events.OnGame("AUCTION_HOUSE_BROWSE_FAILURE", function()
  if TakeAnswer() then
    return
  end
  if owner == "search" and search then
    DeliverSearch(nil)
  elseif owner == "summary" then
    FinishSummary(false)
  end
end)

local mastercraftNoted
ns.Events.OnGame("AUCTION_HOUSE_SHOW", function()
  ns.ahOpen = true
  if not ns.Config.Get("autoScanOnOpen") then
    return
  end
  -- Mastercraft compatibility mode: Mastercraft reads the whole auction house by itself now; two
  -- full scans at once fight for the same pages. Ours waits for the Scan button.
  if ns.Mastercraft.ScansOnOpen() then
    if not mastercraftNoted then
      mastercraftNoted = true
      ns.Print(L["MC_SCAN_NOTE"])
    end
    return
  end
  if C_Timer and C_Timer.After then
    C_Timer.After(AUTOSCAN_DELAY, function()
      if ns.ahOpen then
        Market.StartSummary(false, true)
      end
    end)
  else
    Market.StartSummary(false, true)
  end
end)

ns.Events.OnGame("AUCTION_HOUSE_CLOSED", function()
  ns.ahOpen = false
  fullWaitTold = false
  Market.CancelFullWait()
  Market.AbortSummary(true)
  CancelWaitTimer()
  search, waitingSearch, behindScan = nil, nil, false
  owner, inflight, inflightJob, discard = nil, false, nil, false
end)
