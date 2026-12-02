-- Auction Detonator: one verdict per item. What pays the most for it, and by how much it beats the
-- next best: sell at the auction house, sell to a vendor, disenchant (here, or mail it to the enchanter
-- of the account), or keep it (your crafting queue uses it). Shown in one line of the item tooltip
-- (UI/Tooltip.lua); the Goblin Workshop and the Vendor Goblin judge with the same rules.
--
-- Values are net copper for ONE unit:
--   auction house: what the item really SOLD for (DB.GetMarketValue), but never over the cheapest on
--                  sale that is not a bait (Verdict.SellPrice), minus the cut. Only when it sold
--                  and is not bound. When it sells slowly (under one a day), the deposit is taken off
--                  too: it may come back unsold and the deposit is lost.
--   vendor       : what a vendor pays.
--   disenchant   : what the materials sell for, minus the cut. Only when someone of the account can.
--   keep         : wins over everything while the crafting queue needs the item.
-- A difference under TIE_COPPER or under TIE_SHARE of the best is "about the same": the line says so
-- instead of a false winner. A verdict lives CACHE_SECONDS at most (prices, bags and skills move).
local _, ns = ...

local Verdict = {}
ns.Verdict = Verdict

Verdict.TIE_COPPER = 100   -- 1 silver (5 silver made a 4s auction against a 1c vendor "the same")
Verdict.CACHE_SECONDS = 60
Verdict.TIE_SHARE = 0.10   -- 10% of the best
Verdict.SLOW_PER_DAY = 1   -- under one sold a day: it may not sell

local cache = {}
local queueNeed = nil

function Verdict.Forget()
  cache, queueNeed = {}, nil
end

-- How many units of an item the crafting queue still needs (every profession of the account).
local function QueueNeed(itemID)
  if not queueNeed then
    queueNeed = {}
    local Q = ns.CraftQueue
    if Q and Q.Materials and Q.Lines then
      local ok, need = pcall(Q.Materials, Q.Lines())
      if ok and type(need) == "table" then
        queueNeed = need
      end
    end
  end
  return queueNeed[itemID] or 0
end

-- The enchanter for an item: "me" when this character can disenchant, else the alt marked as the
-- account's enchanter (its record), else true when someone can but none is marked.
local function Enchanter()
  if ns.Destroy and ns.Destroy.Known and ns.Destroy.Known() then
    return "me"
  end
  local key = ns.Routes and ns.Routes.Disenchanter and ns.Routes.Disenchanter()
  local record = key and ns.Account.Store().chars and ns.Account.Store().chars[key]
  return record or true
end

-- Units sold a day, by the last 7 days (under SLOW_PER_DAY: it sells slowly). The Profit view shows it.
function Verdict.SoldPerDay(itemID)
  local _, units = ns.DB.GetSold(itemID, 7)
  return (units or 0) / 7
end

-- What one unit sold at `price` brings: minus the cut, and when it sells slowly, minus its part of the
-- deposit of an auction of `count` (it may come back unsold). Returns the value and true when slow.
-- The verdict and the Profit view (UI/ProfitCrafts.lua) count it the same way.
function Verdict.AuctionNet(itemID, price, count)
  count = math.max(1, tonumber(count) or 1)
  local slow = Verdict.SoldPerDay(itemID) < Verdict.SLOW_PER_DAY
  local value = ns.Pricing.Net(price)
  if slow then
    local deposit = ns.Compat.EstimateDeposit(itemID, 1, count) or 0
    deposit = math.max(deposit, ns.Compat.MIN_DEPOSIT or 0)
    value = value - math.ceil(deposit / count)
  end
  return value, slow
end

-- The price one unit sells for now: the market value, but never over the cheapest on sale (the
-- tooltip's "AH" line), because those sell first: a 24g market with others at 9g70 said "sell at
-- the AH for 22g91" (16/11/2026). A bait does not count, by the rule of the Sell screen
-- (Engine/Pricing.lua): under half of the market value and fewer than BAIT_MAX_UNITS units.
function Verdict.SellPrice(itemID, market)
  local latest, _, quantity = ns.DB.GetLatest(itemID)
  if not (latest and latest > 0 and latest < market) then
    return market
  end
  local guard = ns.Pricing.Guard(nil, market)
  if guard and latest < guard and (tonumber(quantity) or 0) < ns.Pricing.BAIT_MAX_UNITS then
    return market
  end
  return latest
end

local function AuctionValue(itemID, count)
  local market = ns.DB.GetMarketValue(itemID)
  if not (market and market > 0) then
    return nil, false
  end
  return Verdict.AuctionNet(itemID, Verdict.SellPrice(itemID, market), count)
end

-- result = { best, value, second, gap, gapPct, tie, slow, keepFor, alt, options, optionsByKind } or nil.
-- count: the units in the stack (the deposit is per auction); bound: true for a soulbound item.
function Verdict.For(itemID, count, bound)
  itemID = tonumber(itemID)
  if not itemID then
    return nil
  end
  count = math.max(1, tonumber(count) or 1)
  local key = itemID .. ":" .. count .. ":" .. tostring(bound == true)
  local kept = cache[key]
  if kept and time() - kept.at < Verdict.CACHE_SECONDS then
    return kept.result or nil
  end
  local options = {}
  local slow = false
  if not bound then
    local value
    value, slow = AuctionValue(itemID, count)
    if value and value > 0 then
      options[#options + 1] = { kind = "ah", value = value }
    end
  end
  local vendor = ns.Compat.GetVendorPrice(itemID)
  if vendor and vendor > 0 then
    options[#options + 1] = { kind = "vendor", value = vendor }
  end
  local alt
  if ns.Disenchant and ns.Disenchant.Value and ns.Disenchant.CanSomeoneDisenchant(itemID) then
    local deValue = ns.Disenchant.Value(itemID)
    if deValue and deValue > 0 then
      options[#options + 1] = { kind = "de", value = ns.Pricing.Net(deValue) }
      local who = Enchanter()
      alt = type(who) == "table" and who or nil
    end
  end
  table.sort(options, function(a, b)
    return a.value > b.value
  end)
  local byKind = {}
  for _, option in ipairs(options) do
    byKind[option.kind] = option
  end
  local need = QueueNeed(itemID)
  local result
  if need > 0 then
    result = { best = "keep", value = options[1] and options[1].value or 0, keepFor = { need = need, where = "queue" },
      options = options, optionsByKind = byKind, slow = slow }
  elseif options[1] then
    local first, second = options[1], options[2]
    local gap = second and (first.value - second.value) or nil
    result = { best = first.kind, value = first.value, second = second and second.kind or nil, gap = gap,
      gapPct = gap and second.value > 0 and math.floor(gap / second.value * 100 + 0.5) or nil,
      tie = gap ~= nil and (gap < Verdict.TIE_COPPER or gap < first.value * Verdict.TIE_SHARE),
      slow = first.kind == "ah" and slow, alt = first.kind == "de" and alt or nil,
      options = options, optionsByKind = byKind }
  end
  cache[key] = { result = result or false, at = time() }
  return result
end

ns.Events.On("ScanFinished", Verdict.Forget)
ns.Events.On("CommunityImported", Verdict.Forget)
ns.Events.On("CraftQueueChanged", Verdict.Forget)
ns.Events.On("RoutesChanged", Verdict.Forget)
ns.Events.On("ProfessionsChanged", Verdict.Forget)
ns.Events.On("SearchDone", Verdict.Forget)
ns.Events.On("PricesImported", Verdict.Forget)
