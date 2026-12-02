-- AuctionDetonator: "Post my bags" (a post scan). Every sellable item of the bags in one list: the
-- price each one gets and WHY, your rules per item (never below, never above, keep N in the bags,
-- post at most N) and one key press per post: the game wants a click or a key for each one.
--
-- Row: { key, itemID, priceKey, name, icon, quality, count, qty, price, lowest, duration, reason,
--        checked, status = "pricing" | "ready" | "posting" | "posted" | "skipped" | "missing" }
-- reason: "undercut" | "normal" | "bait" | "vendor" | "mine" | "floorSkip" | "floorPost" | "ceiling"
--         | "keep" | "nodata" (why this price, or why it is not posted)
local _, ns = ...

local PostScan = {}
ns.PostScan = PostScan

-- Reasons that post by default; the others start unmarked (you can still mark them).
PostScan.POSTS = { undercut = true, normal = true, bait = true, floorPost = true, ceiling = true }

local rows = {}
local focus -- the row you clicked: it is the next one to post
local posting -- the row being posted now
local pricingBusy = false
local generation = 0 -- a new scan (or the AH closing) drops the answers of the old searches
local preview = false -- a preview: every price and reason, and nothing ever posts
local stopped = false -- Stop was pressed: the list stays (with its result), nothing posts until a new scan

local function Changed()
  ns.Events.Fire("PostScanChanged")
end

---------------------------------------------------------------- rules (saved per item)

local function RuleStore()
  AUCTIONDETONATOR_LISTS.postRules = AUCTIONDETONATOR_LISTS.postRules or {}
  return AUCTIONDETONATOR_LISTS.postRules
end

-- { floor = copper, ceiling = copper, keep = n, max = n, below = "skip" | "floor" } (all optional)
function PostScan.GetRules(priceKey)
  return RuleStore()[tostring(priceKey)] or {}
end

---------------------------------------------------------------- where the items come from

-- nil: every item of the bags ("My bags"); a list's name: only the bag items of that list.
local source

-- The list you post from, or nil (also when that list is gone).
function PostScan.Source()
  if source and not ns.Lists.Get(source) then
    source = nil
  end
  return source
end

-- Picks My bags (nil) or a list. The next Start() queues from it.
function PostScan.SetSource(name)
  source = name and ns.Lists.Get(name) and name or nil
  Changed()
end

-- The rules that count for a row, and where they come from: its own ("item"), else a list's (its
-- name): the list you post from first, then the first list by name that has the item and a rule.
-- An item's rules are one set: when it has any of its own, no list rule counts for it.
function PostScan.RulesFor(row)
  local own = PostScan.GetRules(row.priceKey)
  if next(own) then
    return own, "item"
  end
  local from = PostScan.Source()
  if from and next(ns.Lists.Rules(from)) and ns.Lists.Has(from, row.itemID) then
    return ns.Lists.Rules(from), from
  end
  for _, name in ipairs(ns.Lists.Names()) do
    if name ~= from and next(ns.Lists.Rules(name)) and ns.Lists.Has(name, row.itemID) then
      return ns.Lists.Rules(name), name
    end
  end
  return own, nil
end

---------------------------------------------------------------- price and reason

-- A rule value: a positive number, or nil.
local function Num(value)
  value = tonumber(value)
  return value and value > 0 and value or nil
end

-- How many to post: what you have now, minus "keep N", at most "post at most N".
function PostScan.Quantity(rules, count)
  local qty = math.max(0, (count or 0) - (Num(rules.keep) or 0))
  local max = Num(rules.max)
  if max then
    qty = math.min(qty, max)
  end
  return qty
end

-- Your floor and ceiling in prices the auction house takes. The floor wins when they cross.
local function Limits(rules, isCommodity)
  local step = ns.Compat.PriceStep(isCommodity)
  local floor, ceiling = Num(rules.floor), Num(rules.ceiling)
  floor = floor and ns.Compat.RoundPrice(floor, true, step)
  ceiling = ceiling and ns.Compat.RoundPrice(ceiling, false, step)
  if floor and ceiling and ceiling < floor then
    ceiling = nil
  end
  return floor, ceiling
end

-- The price, the quantity and the reason of one row, from its search and your rules.
local function Evaluate(row)
  local rules, from = PostScan.RulesFor(row)
  row.ruleFrom = from
  local floor, ceiling = Limits(rules, row.isCommodity)
  local s = row.suggestion or {}
  local price, reason = s.unitPrice
  row.lowest = s.lowest
  if s.cheapest then
    -- Something on sale now: its price as it is. Far from what it usually sells for: you check it
    -- (left out until you mark it).
    price, row.lowest = s.cheapest, s.listed
    if s.mineIsCheapest then
      reason = "mine"
    elseif s.sellToVendor then
      reason = "vendor"
    elseif s.farAbove or s.farBelow then
      reason = "far"
    else
      reason = "undercut"
    end
  elseif not price or s.source == "vendor" then
    reason = "nodata" -- no data, or one seller and no real sales (s.unreliable): you type the price
  elseif s.mineIsCheapest then
    reason = "mine"
  elseif s.sellToVendor then
    reason = "vendor"
  elseif s.guardHit or s.baitSkipped then
    reason = "bait"
  elseif s.source == "live" then
    reason = "undercut"
  else
    reason = "normal"
  end
  -- Your floor and ceiling.
  if floor and (not price or price < floor) and reason ~= "mine" then
    if rules.below == "floor" or not price then
      price, reason = floor, "floorPost"
    else
      reason = "floorSkip"
    end
  end
  if price and ceiling and price > ceiling and reason ~= "mine" then
    price, reason = ceiling, "ceiling"
  end
  -- Keep N in the bags, post at most N.
  local qty = PostScan.Quantity(rules, row.count)
  if qty == 0 then
    reason = "keep"
  end
  row.price, row.reason, row.qty = price, reason, qty
  if row.userChecked == nil then
    row.checked = PostScan.POSTS[reason] == true
  else
    row.checked = row.userChecked
  end
  if row.status == "pricing" or row.status == "ready" then
    row.status = "ready"
  end
end

local function PriceRow(row, listings, entry)
  local key = row.priceKey or row.itemID
  local market, _, reliable = ns.DB.ReliableValue(key)
  row.suggestion = ns.Pricing.Suggest({
    mode = "normal",
    listings = listings,
    latest = reliable and ns.DB.GetLatest(key) or nil,
    median = ns.DB.GetMedian7d(key),
    vendor = ns.Compat.GetVendorPrice(row.itemID),
    market = market,
    reliable = reliable,
    vendorBuy = ns.DB.VendorBuy(row.itemID),
  })
  row.listings = listings
  row.status = "ready"
  Evaluate(row)
  if row.price then
    row.duration = ns.Duration.Choose({
      mode = "normal",
      unitsAhead = ns.Pricing.UnitsAhead(listings, row.price),
      totalUnits = ns.Pricing.TotalUnits(listings),
      daysSeen = ns.DB.DaysSeen(key, 7),
      price = row.price,
      reference = market,
      reliable = reliable,
      perDay = ns.DB.SalesPerDay(key),
      deposits = entry and row.qty and row.qty > 0 and ns.Post.Deposits(entry, row.qty) or nil,
    })
  end
  -- Your last pick of duration wins (the same as the Sell tab).
  local picked = ns.Config.Get("postDuration") or 0
  if picked >= 1 and picked <= 3 then
    row.duration = picked
  end
end

local function ItemKeyFor(entry)
  if not entry.isCommodity and ns.AH and ns.AH.GetItemKeyFromItem then
    local loc = entry.locations[1]
    local ok, key = pcall(ns.AH.GetItemKeyFromItem, ns.Bags.Location(loc.bag, loc.slot))
    if ok and key then
      return key
    end
  end
  return ns.Compat.MakeItemKey(entry.itemID)
end

-- The stack in the bags that a row is about, or nil when it left the bags.
local function FindEntry(row, entries)
  entries = entries or ns.Bags.SortedForSelling(true)
  for _, entry in ipairs(entries) do
    if entry.key == row.key or (row.itemID and entry.itemID == row.itemID and entry.isCommodity) then
      return entry
    end
  end
  return nil
end

-- Prices every row that still needs a price, one search at a time (the AH queue).
function PostScan.PriceAll()
  if pricingBusy then
    return
  end
  local entries = ns.Bags.SortedForSelling(true)
  for _, row in ipairs(rows) do
    if row.status == "pricing" then
      local entry = FindEntry(row, entries)
      if not entry then
        row.status = "missing"
      elseif not ns.ahOpen then
        PriceRow(row, nil, entry)
      else
        pricingBusy = true
        local mine = generation
        ns.ItemSearch.Search(ItemKeyFor(entry), entry.isCommodity, function(listings)
          if mine ~= generation then
            return -- an answer for an old scan
          end
          pricingBusy = false
          PriceRow(row, listings, entry)
          Changed()
          PostScan.PriceAll()
        end)
        Changed()
        return
      end
    end
  end
  Changed()
end

---------------------------------------------------------------- the list

-- A row of the queue for a stack of the bags, still to be priced.
local function NewRow(entry)
  return {
    key = entry.key, itemID = entry.itemID, priceKey = ns.Bags.PriceKey(entry), name = entry.name,
    icon = entry.icon, quality = entry.quality, count = entry.count, isCommodity = entry.isCommodity,
    status = "pricing",
  }
end

-- A new scan of the bags: every item you can sell, except the "Never sell" shelf (from a list: only
-- the items of that list).
function PostScan.Start()
  rows, focus, posting = {}, nil, nil
  generation = generation + 1
  pricingBusy = false
  stopped = false
  local from = PostScan.Source()
  for _, entry in ipairs(ns.Bags.SortedForSelling(false)) do
    if not from or ns.Lists.Has(from, entry.itemID) then
      rows[#rows + 1] = NewRow(entry)
    end
  end
  PostScan.PriceAll()
  Changed()
end

---------------------------------------------------------------- locked items

-- An item you never want to sell (20/11/2026, Jamil: "every item of the bags shows there, and some I
-- will never sell: I need a way to lock them"). The lock is the Sell tab's "Never sell" shelf
-- (Data/Shelves.lua): a scan already left those items out, but the shelf could only be set on the
-- Sell tab. Locked here: the item's rows leave the queue now, and no scan brings them back. A row
-- being posted stays. Returns true when the item was locked.
function PostScan.Lock(index)
  local row = rows[index]
  if not (row and row.itemID) or row.status == "posting" then
    return false
  end
  local itemID = row.itemID
  local focused = focus and rows[focus] or nil
  ns.Shelves.Set(itemID, "never")
  for i = #rows, 1, -1 do
    if rows[i].itemID == itemID and rows[i].status ~= "posting" then
      table.remove(rows, i)
    end
  end
  -- The row you were looking at keeps the focus, at its new place (unless it was the locked one).
  focus = nil
  for i, other in ipairs(rows) do
    if other == focused then
      focus = i
    end
  end
  Changed()
  return true
end

-- The locked items that are in your bags now (of the list the queue reads, when it reads one), by
-- name: { { itemID, name, icon, quality, count } }.
function PostScan.Locked()
  local out, byItem = {}, {}
  local from = PostScan.Source()
  for _, entry in ipairs(ns.Bags.SortedForSelling(true)) do
    if ns.Shelves.IsNever(entry.itemID) and (not from or ns.Lists.Has(from, entry.itemID)) then
      local held = byItem[entry.itemID]
      if held then
        held.count = held.count + (entry.count or 0)
      else
        held = { itemID = entry.itemID, name = entry.name, icon = entry.icon, quality = entry.quality,
          count = entry.count or 0 }
        byItem[entry.itemID] = held
        out[#out + 1] = held
      end
    end
  end
  table.sort(out, function(a, b)
    if a.name ~= b.name then
      return tostring(a.name) < tostring(b.name)
    end
    return a.itemID < b.itemID
  end)
  return out
end

-- Unlocked: it may be sold again. Its stacks in the bags come back to the queue, to be priced (the
-- rows already there stay as they are). Returns true when the item was locked.
function PostScan.Unlock(itemID)
  if not ns.Shelves.IsNever(itemID) then
    return false
  end
  ns.Shelves.Set(itemID, nil)
  local have = {}
  for _, row in ipairs(rows) do
    have[row.key] = true
  end
  local from = PostScan.Source()
  for _, entry in ipairs(ns.Bags.SortedForSelling(false)) do
    if entry.itemID == itemID and not have[entry.key] and (not from or ns.Lists.Has(from, itemID)) then
      rows[#rows + 1] = NewRow(entry)
    end
  end
  PostScan.PriceAll()
  Changed()
  return true
end

function PostScan.Rows()
  return rows
end

function PostScan.Clear()
  rows, focus, posting = {}, nil, nil
  generation = generation + 1
  pricingBusy = false
  stopped = false
  ns.Post.CancelPending() -- a post still waiting for its confirm press
  Changed()
end

-- The preview: the queue fills with prices and reasons as always, and nothing posts (no row is the
-- next one, PostNext does nothing). Turning it on drops a post still waiting for its confirm press.
function PostScan.SetPreview(on)
  preview = on == true
  if preview then
    ns.Post.CancelPending()
  end
  focus = nil
  Changed()
end

function PostScan.IsPreview()
  return preview
end

-- Stop: nothing more posts from this list; it stays on screen with its result (Summary).
function PostScan.Stop()
  stopped = true
  focus = nil
  ns.Post.CancelPending()
  Changed()
end

function PostScan.IsStopped()
  return stopped
end

-- Saves one rule of an item and prices its row again. value nil (or 0) removes the rule.
function PostScan.SetRule(priceKey, field, value)
  local store = RuleStore()
  local key = tostring(priceKey)
  local rules = store[key] or {}
  if value == 0 or value == "" then
    value = nil
  end
  rules[field] = value
  store[key] = next(rules) and rules or nil
  for _, row in ipairs(rows) do
    if tostring(row.priceKey) == key and row.suggestion then
      row.userChecked = nil -- the rule decides again
      Evaluate(row)
    end
  end
  Changed()
end

-- A list's rules changed (Data/Lists.lua): its items are priced again. Only a row whose rules come
-- from that list (before or now) gets its tick from the rules again; one you unticked stays unticked,
-- and one with rules of its own (or of another list) keeps your tick.
ns.Events.On("ListRulesChanged", function(name)
  for _, row in ipairs(rows) do
    if row.suggestion and ns.Lists.Has(name, row.itemID) then
      local _, from = PostScan.RulesFor(row)
      if (row.ruleFrom == name or from == name) and row.userChecked ~= false then
        row.userChecked = nil
      end
      Evaluate(row)
    end
  end
  Changed()
end)

-- A renamed list stays the one you post from.
ns.Events.On("ListRenamed", function(oldName, newName)
  if source == oldName then
    source = newName
  end
  for _, row in ipairs(rows) do
    if row.ruleFrom == oldName then
      row.ruleFrom = newName
    end
  end
  Changed()
end)

function PostScan.SetChecked(index, on)
  local row = rows[index]
  if row then
    row.userChecked = on == true
    row.checked = on == true
    Changed()
  end
end

function PostScan.SetAllChecked(on)
  for _, row in ipairs(rows) do
    if row.status == "ready" or row.status == "pricing" then
      row.userChecked = on == true
      row.checked = on == true
    end
  end
  Changed()
end

local function Postable(row)
  return row.status == "ready" and row.checked and row.price and (row.qty or 0) > 0
end

-- The row that posts next: the one you clicked (nothing when it cannot post: what you see is what
-- posts), or the first marked one still to post.
function PostScan.Current()
  if preview or stopped then
    return nil
  end
  if focus and rows[focus] then
    if Postable(rows[focus]) then
      return rows[focus], focus
    end
    return nil
  end
  for index, row in ipairs(rows) do
    if Postable(row) then
      return row, index
    end
  end
  return nil
end

-- The row you look at (and whose rules you change): the clicked one, or the next to post.
function PostScan.Focused()
  if focus and rows[focus] then
    return rows[focus], focus
  end
  return PostScan.Current()
end

function PostScan.SetFocus(index)
  focus = index and rows[index] and index or nil
  Changed()
end

-- The row you clicked (nil: none).
function PostScan.FocusIndex()
  return focus and rows[focus] and focus or nil
end

-- posted, to post (marked, still in the bags), skipped, still pricing
function PostScan.Counts()
  local done, marked, skipped, pricing = 0, 0, 0, 0
  for _, row in ipairs(rows) do
    if row.status == "posted" then
      done = done + 1
    elseif row.status == "skipped" then
      skipped = skipped + 1
    elseif row.status == "pricing" then
      pricing = pricing + 1
    end
    if row.status == "posted" or Postable(row) or row.status == "posting" then
      marked = marked + 1
    end
  end
  return done, marked, skipped, pricing
end

-- The result of the list: ready (still to post) and their value, posted and the value posted, still
-- looking up a price, and the rest (skipped) counted by why: "skipped" (you skipped it), "missing"
-- (it left the bags), "unmarked" (you took its mark off) or the reason it was left out (under your
-- floor, you are the cheapest, keeping all...). byReason: the same, most first.
function PostScan.Summary()
  local s = { ready = 0, readyValue = 0, posted = 0, postedValue = 0, awaiting = 0, skipped = 0, reasons = {} }
  for _, row in ipairs(rows) do
    if row.status == "posted" then
      s.posted = s.posted + 1
      s.postedValue = s.postedValue + (row.price or 0) * (row.postedQty or row.qty or 0)
    elseif row.status == "pricing" then
      s.awaiting = s.awaiting + 1
    elseif row.status == "posting" or Postable(row) then
      s.ready = s.ready + 1
      s.readyValue = s.readyValue + (row.price or 0) * (row.qty or 0)
    else
      local why = row.reason or "nodata"
      if row.status == "skipped" or row.status == "missing" then
        why = row.status
      elseif row.price and (row.qty or 0) > 0 and PostScan.POSTS[row.reason] then
        why = "unmarked"
      end
      s.skipped = s.skipped + 1
      s.reasons[why] = (s.reasons[why] or 0) + 1
    end
  end
  s.byReason = {}
  for why, count in pairs(s.reasons) do
    s.byReason[#s.byReason + 1] = { reason = why, count = count }
  end
  table.sort(s.byReason, function(a, b)
    if a.count ~= b.count then
      return a.count > b.count
    end
    return a.reason < b.reason
  end)
  return s
end

-- MUST run from a click or the Enter key: posts the next row (or confirms a post the server asked about).
function PostScan.PostNext()
  if preview or stopped then
    return false -- a preview (or a stopped list) never posts
  end
  if posting or ns.Post.IsBusy() then
    return ns.Post.Confirm()
  end
  local row = PostScan.Current()
  if not row then
    return false
  end
  local entry = FindEntry(row)
  if not entry then
    row.status = "missing"
    Changed()
    return false
  end
  -- Safety: a price far under the market, or under what a vendor pays, needs a
  -- second press.
  local guard = ns.Pricing.Guard(row.priceKey or row.itemID)
  if guard and row.price < guard and not row.confirmedLow then
    row.confirmedLow = true
    ns.Events.Fire("PostScanWarning", row, guard * 2)
    return false
  end
  local vendor = ns.Compat.GetVendorPrice(row.itemID)
  if vendor and row.price < ns.Pricing.VendorFloor(vendor) and not row.confirmedVendor then
    row.confirmedVendor = true
    ns.Events.Fire("PostScanWarning", row, vendor, "vendor")
    return false
  end
  -- "Keep N" counts what is in the bags now (you may have sold or used some since the scan).
  local qty = math.min(PostScan.Quantity((PostScan.RulesFor(row)), entry.count or row.count),
    ns.Post.MaxQuantity(entry))
  if qty <= 0 then
    row.count, row.qty, row.reason, row.checked = entry.count, 0, "keep", false
    Changed()
    return false
  end
  if ns.Post.Do(entry, row.price, row.duration or 2, qty) then
    row.status = "posting"
    row.postedQty = qty
    posting = row
    focus = nil
    Changed()
    return true
  end
  return false
end

-- Skips the row you see (the clicked one, or the next to post). It stays in the list, "skipped".
function PostScan.Skip()
  local row = PostScan.Focused()
  if row and (row.status == "ready" or row.status == "pricing") then
    row.status = "skipped"
    focus = nil
    Changed()
    return true
  end
  return false
end

-- Only the answer for the row being posted counts (a late answer of an old post changes nothing).
local function IsMine(job)
  return posting and job and job.entry and job.entry.key == posting.key
end

ns.Events.On("Posted", function(job)
  if IsMine(job) then
    posting.status = "posted"
    posting = nil
    Changed()
  end
end)

ns.Events.On("PostFailed", function(_, job)
  if IsMine(job) or (posting and not ns.Post.IsBusy()) then
    posting.status = "ready"
    posting = nil
    Changed()
  end
end)

-- The AH closed: searches never answer. Opening it again prices what is left.
ns.Events.OnGame("AUCTION_HOUSE_CLOSED", function()
  generation = generation + 1
  pricingBusy = false
end)

ns.Events.OnGame("AUCTION_HOUSE_SHOW", function()
  if #rows > 0 then
    PostScan.PriceAll()
  end
end)

-- A rule saved for an item that is not a number of copper or units is dropped on load.
local NUMBER_RULES = { floor = true, ceiling = true, keep = true, max = true }

-- The rules kept, or nil when none is left.
local function CleanOne(rules)
  if type(rules) ~= "table" then
    return nil
  end
  local fields = {}
  for field in pairs(rules) do
    fields[#fields + 1] = field
  end
  for _, field in ipairs(fields) do
    local value = rules[field]
    if NUMBER_RULES[field] then
      rules[field] = Num(value)
    elseif field == "below" then
      rules[field] = value == "floor" and value or nil
    else
      rules[field] = nil
    end
  end
  return next(rules) and rules or nil
end

function PostScan.CleanRules()
  local store = RuleStore()
  local keys = {}
  for key in pairs(store) do
    keys[#keys + 1] = key
  end
  for _, key in ipairs(keys) do
    store[key] = CleanOne(store[key])
  end
  for _, list in pairs(AUCTIONDETONATOR_LISTS.lists or {}) do
    if type(list) == "table" and list.rules ~= nil then
      list.rules = CleanOne(list.rules)
    end
  end
end

ns.Events.OnGame("PLAYER_LOGIN", function()
  if AUCTIONDETONATOR_LISTS then
    PostScan.CleanRules()
  end
end)
