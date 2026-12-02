-- AuctionDetonator: posting. Post.Do and Post.Confirm MUST run inside a click or key handler
-- (the server wants a hardware event for every post).
local _, ns = ...

local Post = {}
ns.Post = Post

local Plain = ns.Compat.Plain
local POST_TIMEOUT = 10

-- The old auction house (TBC, Classic Era): stacks, the sell slot, its own answers.
local function OldAH()
  return ns.AH ~= nil and ns.AH.STACKS == true
end

local pending = nil

-- Is this bag slot still holding the item, unlocked and ready for the auction house?
local function Usable(location, itemID)
  if not location then
    return false
  end
  if C_Item and C_Item.DoesItemExist then
    local ok, exists = pcall(C_Item.DoesItemExist, location)
    if ok and Plain(exists) == false then
      return false
    end
  end
  if C_Item and C_Item.GetItemID then
    local ok, id = pcall(C_Item.GetItemID, location)
    if ok and Plain(id) and Plain(id) ~= itemID then
      return false
    end
  end
  if C_Item and C_Item.IsLocked then
    local ok, locked = pcall(C_Item.IsLocked, location)
    local inSellSlot = ns.AH and ns.AH.SellSlotItemID and ns.AH.SellSlotItemID() == itemID
    if ok and Plain(locked) and not inSellSlot then
      return false -- already on its way to an auction, or on the cursor
    end
  end
  if ns.AH and ns.AH.IsSellItemValid then
    local ok, valid = pcall(ns.AH.IsSellItemValid, location, false)
    if ok and Plain(valid) == false then
      return false
    end
  end
  return true
end

-- The first bag slot of this item that can be posted now (a slot that was just posted is skipped).
local function FirstLocation(entry)
  for _, loc in ipairs(entry.locations or {}) do
    local location = ns.Bags.Location(loc.bag, loc.slot)
    if Usable(location, entry.itemID) then
      return location, loc.count
    end
  end
  return nil
end
Post.FirstLocation = FirstLocation

-- The old auction house (TBC, Classic Era) posts a stackable item in stacks: a stack size and how
-- many stacks.
function Post.HasStacks(entry)
  return entry and entry.isCommodity and ns.AH and ns.AH.STACKS == true or false
end

-- The biggest stack of this item: what the game stacks, and never more than you have.
local function StackLimit(entry)
  local limit = ns.AH.MaxStack and ns.AH.MaxStack(entry.itemID)
  return math.max(1, math.min(entry.count or 1, limit or entry.count or 1))
end

-- How many stacks of `size` you have.
function Post.MaxStacks(entry, size)
  if not Post.HasStacks(entry) then
    return 1
  end
  size = math.max(1, math.min(size or 1, StackLimit(entry)))
  return math.max(1, math.floor((entry.count or size) / size))
end

-- Quantity you can post in one go: the whole pile for commodities (with stacks: the biggest
-- stack). Gear (one per auction): every copy you have, as the game counts it (3 wands = 3 auctions
-- from one click).
function Post.MaxQuantity(entry)
  if Post.HasStacks(entry) then
    return StackLimit(entry)
  end
  if entry.isCommodity then
    return entry.count
  end
  local location, count = FirstLocation(entry)
  if location and ns.AH and ns.AH.GetAvailablePostCount then
    local ok, available = pcall(ns.AH.GetAvailablePostCount, location)
    available = ok and tonumber(Plain(available))
    if available and available > 0 then
      return available
    end
  end
  return count or 1
end

-- How many auctions one post makes: a commodity (Linen Cloth) is one auction for every unit; gear
-- (a Herb Pouch) is one auction for each copy. The old auction house: the stacks are counted apart.
function Post.AuctionCount(entry, quantity)
  if entry.isCommodity or OldAH() then
    return 1
  end
  return math.max(1, math.floor(quantity or 1))
end

-- WoW: Forever takes at least 1 silver for each auction (Compat.MIN_DEPOSIT). nil stays nil where
-- there is no least deposit.
local function AtLeast(deposit, entry, quantity)
  local least = (ns.Compat.MIN_DEPOSIT or 0) * Post.AuctionCount(entry, quantity)
  if least > 0 and (not deposit or deposit < least) then
    return least
  end
  return deposit
end

-- Returns the deposit in copper (nil: unknown) and true when it is worked out by us, not told by the
-- game (the old auction house never tells it before a post; WoW: Forever tells it). WoW: Forever:
-- never under 1 silver for each auction.
function Post.Deposit(entry, durationIndex, quantity)
  if not ns.AH then
    return nil
  end
  local ok, deposit
  if entry.isCommodity and ns.AH.CalculateCommodityDeposit then
    ok, deposit = pcall(ns.AH.CalculateCommodityDeposit, entry.itemID, durationIndex, quantity)
  elseif ns.AH.CalculateItemDeposit then
    local location = FirstLocation(entry)
    if location then
      ok, deposit = pcall(ns.AH.CalculateItemDeposit, location, durationIndex, quantity)
    end
  end
  deposit = ok and tonumber(Plain(deposit)) or nil
  if deposit then
    return AtLeast(deposit, entry, quantity), ns.AH.DEPOSIT_ESTIMATED == true
  end
  deposit = AtLeast(ns.Compat.EstimateDeposit(entry.itemID, durationIndex, quantity), entry, quantity)
  return deposit, deposit ~= nil
end

-- The deposit of each duration (2h, 8h, 24h on Forever): { [1] = copper or nil, [2] = ..., [3] = ...,
-- estimated = true when one of them is worked out by us }.
function Post.Deposits(entry, quantity)
  local out = {}
  if not entry then
    return out
  end
  for index = 1, 3 do
    local deposit, estimated = Post.Deposit(entry, index, quantity)
    out[index] = deposit
    out.estimated = out.estimated or estimated
  end
  return out
end

-- "2h 12s  8h 48s  24h 1g 44s", the picked duration in gold, the others in grey. No value at all
-- (no vendor price): says so in words. No "~" in front: a clean read, like the game (09/11/2026).
function Post.DepositsText(deposits, picked)
  if not (deposits[1] or deposits[2] or deposits[3]) then
    return ns.L["DEPOSIT_UNKNOWN"]
  end
  local parts = {}
  for index = 1, 3 do
    local color = index == picked and "|cffffd100" or "|cffaaaaaa"
    parts[index] = color .. ns.Duration.Hours(index) .. "h|r "
      .. (deposits[index] and ns.Util.FormatMoney(deposits[index]) or "\226\128\148")
  end
  return table.concat(parts, "  ")
end

-- reason: "error" (our call failed; detail = why), "server" (detail = the server's words),
-- "timeout" (detail = "copper" when the price had copper in it), "cancelled" or "closed".
local lastFailed -- { job, untilTime }: a post that failed may still be created a moment later

local function Now()
  return GetTime and GetTime() or time()
end

local Finish -- below

local function Fail(reason, detail)
  local job = pending
  -- The old auction house: some stacks of a post of several went out before the error. Those are
  -- posted: they go into the ledger.
  if job and OldAH() and (job.created or 0) > 0 and reason ~= "cancelled" and reason ~= "closed" then
    job.quantity = job.created * (job.stackSize or 1)
    Finish(job)
    return
  end
  pending = nil
  if job and job.timer then
    job.timer:Cancel()
  end
  if job and reason ~= "cancelled" and reason ~= "closed" then
    lastFailed = { job = job, untilTime = Now() + 20 }
  end
  -- A copper price with no answer at all: the server does not take copper for this kind.
  -- (WoW: Forever only: the old auction house takes copper.)
  if reason == "timeout" and job and job.unitPrice and job.unitPrice % 100 ~= 0 and not OldAH() then
    ns.Compat.LearnCopper(job.entry.isCommodity, false)
    detail = "copper"
  end
  -- The old auction house: the item goes back from the sell slot to the bags (never while the
  -- game still posts its stacks: that would stop them).
  if reason ~= "timeout" and ns.AH and ns.AH.ClearSellSlot
    and not (ns.AH.IsMultiselling and ns.AH.IsMultiselling()) then
    pcall(ns.AH.ClearSellSlot)
  end
  ns.Events.Fire("PostFailed", reason, job, detail)
end

-- A message for the player about a failed post.
function Post.FailText(reason, detail)
  local L = ns.L
  if reason == "timeout" and detail == "copper" then
    return L["POST_FAILED_COPPER"]
  elseif reason == "timeout" then
    return L["POST_FAILED_TIMEOUT"]
  elseif reason == "server" and detail then
    return string.format(L["POST_FAILED_SERVER"], detail)
  elseif reason == "error" and type(detail) == "string" and detail:find("sellslot", 1, true) then
    return L["POST_FAILED_SLOT"]
  elseif reason == "item" then
    return L["POST_FAILED_ITEM"]
  elseif reason == "error" and type(detail) == "string" and detail ~= "" then
    -- The game's own words, without the file and line in front.
    return string.format(L["POST_FAILED_SERVER"], (detail:gsub("^.-:%d+: ", "")))
  end
  return L["POST_FAILED"]
end

local function StartTimer(job)
  job.sentAt = Now()
  if job.timer then
    job.timer:Cancel()
  end
  if C_Timer and C_Timer.NewTimer then
    -- Several gear auctions go out one after the other: more time for more of them.
    job.timer = C_Timer.NewTimer(POST_TIMEOUT + (job.multi and 2 * job.auctions or 0), function()
      if pending == job then
        Fail("timeout")
      end
    end)
  end
end

local function Send(job, confirm)
  local api = ns.AH
  if job.stacks then
    -- The old auction house: stacks of stackSize each.
    local fn = confirm and api.ConfirmPostCommodity or api.PostCommodity
    return fn(job.location, job.duration, job.stackSize, job.unitPrice, job.stacks)
  end
  if job.entry.isCommodity then
    local fn = confirm and api.ConfirmPostCommodity or api.PostCommodity
    return fn(job.location, job.duration, job.quantity, job.unitPrice)
  end
  -- Gear: the buyout is the price of ONE item; with a quantity the game posts that many auctions.
  local fn = confirm and api.ConfirmPostItem or api.PostItem
  return fn(job.location, job.duration, job.quantity, nil, job.unitPrice)
end

-- Returns true when the post went out (or waits for a confirm click); else false and why (a text).
-- stacks: with stacks (the old auction house), `quantity` is the stack size and `stacks` how many
-- (nil: as many whole stacks as `quantity` makes).
function Post.Do(entry, unitPrice, durationIndex, quantity, stacks)
  if pending then
    return false, ns.L["POSTING"]
  end
  if ns.Compat.InCombat() then
    return false, ns.L["POST_FAILED"]
  end
  if not unitPrice or unitPrice < 1 then
    return false, ns.L["TYPE_A_PRICE"]
  end
  local location = FirstLocation(entry)
  if not location then
    return false, Post.FailText("item")
  end
  -- The price goes out exactly as given: what you type in the Sell tab is what you post.
  -- (The suggestions are already in steps the server takes, see Compat.PriceStep.)
  local stackSize
  if Post.HasStacks(entry) then
    local limit = Post.MaxQuantity(entry)
    if not stacks then
      -- A total (Post my bags): whole stacks of the biggest size that fits.
      stackSize = math.max(1, math.min(quantity or 1, limit))
      stacks = math.max(1, math.floor((quantity or 1) / stackSize))
    else
      stackSize = math.max(1, math.min(quantity or 1, limit))
    end
    stacks = math.max(1, math.min(stacks, Post.MaxStacks(entry, stackSize)))
    quantity = stackSize * stacks
  else
    stacks = nil
    quantity = math.max(1, math.min(quantity or 1, Post.MaxQuantity(entry)))
  end
  local auctions = stacks or (entry.isCommodity and 1 or quantity)
  local job = {
    entry = entry,
    location = location,
    unitPrice = math.floor(unitPrice),
    duration = durationIndex,
    quantity = quantity, -- every unit posted
    stackSize = stackSize,
    stacks = stacks,
    auctions = auctions,
    deposit = Post.Deposit(entry, durationIndex, quantity) or 0,
    multi = auctions > 1, -- several auctions from one click
    created = 0,
  }
  if job.deposit > GetMoney() then
    local text = ERR_NOT_ENOUGH_MONEY or ns.L["POST_FAILED"]
    ns.Events.Fire("PostFailed", "server", job, text)
    return false, text
  end
  pending = job
  local ok, needsConfirmation = pcall(Send, job, false)
  if not ok then
    Fail("error", needsConfirmation)
    return false, Post.FailText("error", needsConfirmation)
  end
  if Plain(needsConfirmation) then
    job.needsConfirm = true
    ns.Events.Fire("PostNeedsConfirm", job)
    return true
  end
  StartTimer(job)
  ns.Events.Fire("PostSent", job)
  return true
end

-- Second click, when the server asked for a confirmation.
function Post.Confirm()
  local job = pending
  if not job or not job.needsConfirm then
    return false
  end
  job.needsConfirm = false
  local ok, err = pcall(Send, job, true)
  if not ok then
    Fail("error", err)
    return false
  end
  StartTimer(job)
  ns.Events.Fire("PostSent", job)
  return true
end

function Post.CancelPending()
  if pending and (pending.needsConfirm or not pending.sentAt) then
    Fail("cancelled")
  end
end

function Post.IsBusy()
  return pending ~= nil
end

function Finish(job)
  pending = nil
  if job.timer then
    job.timer:Cancel()
  end
  local entry = job.entry
  ns.Ledger.Add("posted", entry.name, entry.itemID, job.quantity, job.unitPrice * job.quantity, job.deposit)
  if ns.Recycle then
    ns.Recycle.ClearReturning(entry.itemID)
  end
  ns.Events.Fire("Posted", job)
end

ns.Events.OnGame("AUCTION_HOUSE_AUCTION_CREATED", function()
  local job = pending
  if not job then
    -- The server said no (or nothing) but created it anyway: it is posted after all.
    local late = lastFailed
    lastFailed = nil
    if late and Now() <= late.untilTime then
      Finish(late.job)
    end
    return
  end
  job.created = (job.created or 0) + 1
  if job.multi and job.created < job.auctions then
    StartTimer(job) -- the next one is on its way
    return
  end
  Finish(job)
end)

-- Several gear auctions: the game counts them ("2 of 3 posted").
ns.Events.OnGame("AUCTION_MULTISELL_UPDATE", function(_, posted, total)
  local job = pending
  if job and job.multi then
    posted, total = tonumber(Plain(posted)), tonumber(Plain(total))
    if posted and total and posted >= total then
      Finish(job)
    else
      StartTimer(job)
    end
  end
end)

ns.Events.OnGame("AUCTION_MULTISELL_FAILURE", function()
  local job = pending
  if job and job.multi then
    if (job.created or 0) > 0 then
      job.quantity = job.created * (job.stackSize or 1) -- some went out: keep those in the ledger
      -- Only their deposit too: 4 of 5 pouches went out, 4 deposits were taken (05/11/2026).
      job.deposit = Post.Deposit(job.entry, job.duration, job.quantity)
        or math.floor((job.deposit or 0) * job.created / math.max(job.auctions or 1, 1))
      Finish(job)
    else
      Fail("server", ns.L["POST_MULTISELL_FAILED"])
    end
  end
end)

-- The server's red error line (like "Internal auction error") while a post waits: fail now, with
-- its words, instead of waiting for the timeout.
local AUCTION_ERRORS = { "ERR_AUCTION_DATABASE_ERROR", "ERR_AUCTION_REPAIR_ITEM", "ERR_AUCTION_BOUND_ITEM",
  "ERR_AUCTION_CONJURED_ITEM", "ERR_AUCTION_LIMITED_DURATION_ITEM", "ERR_AUCTION_ENOUGH_ITEMS",
  "ERR_AUCTION_WRAPPED_ITEM", "ERR_AUCTION_BAG", "ERR_AUCTION_USED_CHARGES", "ERR_AUCTION_QUEST_ITEM",
  "ERR_AUCTION_HOUSE_DISABLED", "ERR_AUCTION_MIN_BID", "ERR_NOT_ENOUGH_MONEY", "ERR_ITEM_LOCKED" }

-- Any other red line right after the post is also the server's answer (WoW: Forever has its own
-- words, like "Internal auction error"): better its words now than "no answer" in 15 seconds.
-- If the auction is created anyway, AUCTION_HOUSE_AUCTION_CREATED still counts it.
Post.ANSWER_SECONDS = 10

ns.Events.OnGame("UI_ERROR_MESSAGE", function(_, _, message)
  local job = pending
  message = Plain(message)
  if not (job and type(message) == "string" and message ~= "") then
    return
  end
  for _, name in ipairs(AUCTION_ERRORS) do
    if _G[name] and _G[name] == message then
      Fail("server", message)
      return
    end
  end
  -- (Not on the old auction house: there only its auction errors above are an answer to a post.)
  if job.sentAt and Now() - job.sentAt <= Post.ANSWER_SECONDS and not OldAH() then
    Fail("server", message)
  end
end)

ns.Events.OnGame("AUCTION_HOUSE_POST_ERROR", function(_, message)
  if pending then
    -- The old auction house says no words with it: the game's own text then.
    Fail("server", ns.Compat.Plain(message) or _G.AUCTION_POSTING_ERROR_TEXT)
  end
end)

ns.Events.OnGame("AUCTION_HOUSE_CLOSED", function()
  if pending then
    Fail("closed")
  end
end)
