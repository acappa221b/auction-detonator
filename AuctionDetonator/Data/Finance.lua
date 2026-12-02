-- AuctionDetonator: the money history of every character, one bucket per day.
-- Every change of your gold is put in a box by where you were when it happened:
--   loot      : money looted from mobs and chests
--   vendorIn  : selling to an NPC          vendorOut : buying from an NPC, repairs
--   ahIn      : auction gold from the mail  ahOut     : auction purchases and deposits
--   mailIn    : other mail gold            mailOut   : postage and COD
--   questIn   : quest rewards              otherIn / otherOut : the rest (trainers, flights...)
local _, ns = ...

local Finance = {}
ns.Finance = Finance

local Plain = ns.Compat.Plain

Finance.KEEP_DAYS = 30 -- the Companion keeps the whole history
Finance.IN = { "loot", "vendorIn", "ahIn", "mailIn", "questIn", "otherIn" }
Finance.OUT = { "vendorOut", "ahOut", "mailOut", "otherOut" }

local lastMoney
local context = { merchant = false, mail = false, trainer = false }
local lootUntil, questUntil = 0, 0
local pendingMail = nil -- { kind, untilTime }

local function Now()
  return GetTime and GetTime() or 0
end

local function Day(record, day)
  local days = record.finance.days
  days[day] = days[day] or {}
  return days[day]
end

function Finance.Add(kind, amount, when, record)
  if not amount or amount <= 0 then
    return
  end
  record = record or ns.Account.Me()
  local bucket = Day(record, ns.DB.DayIndex(when or time()))
  bucket[kind] = (bucket[kind] or 0) + amount
end

-- Decides where a change of gold came from.
function Finance.Classify(delta)
  local now = Now()
  if delta > 0 then
    if pendingMail and now <= pendingMail.untilTime then
      return pendingMail.kind
    elseif now <= lootUntil then
      return "loot"
    elseif now <= questUntil then
      return "questIn"
    elseif context.merchant then
      return "vendorIn"
    elseif context.mail then
      return "mailIn"
    elseif ns.ahOpen then
      return "ahIn"
    end
    return "otherIn"
  end
  -- A purchase a hook just saw says what the gold is for (Data/Money.lua): a window flag can be
  -- stale. Trainer gold went to "mailOut" when the mailbox still counted as open (12/11/2026), and
  -- the Companion counted it twice.
  local expected = ns.Money and ns.Money.Expected and ns.Money.Expected(-delta)
  if expected == "training" or context.trainer then
    return "otherOut"
  elseif expected then
    return "vendorOut"
  end
  if context.merchant then
    return "vendorOut"
  elseif ns.ahOpen then
    return "ahOut"
  elseif context.mail then
    return "mailOut"
  end
  return "otherOut"
end

local function OnMoney()
  if not ns.enabled then
    return
  end
  local money = Plain(GetMoney())
  if not money then
    return
  end
  local record = ns.Account.Me()
  if lastMoney then
    local delta = money - lastMoney
    if delta ~= 0 then
      Finance.Add(Finance.Classify(delta), math.abs(delta), nil, record)
    end
  end
  lastMoney = money
  record.finance.money = money
  Day(record, ns.DB.DayIndex(time())).money = money
end

-- Totals per day for a set of characters (nil = all). Oldest day first.
-- Returns { days = { dayIndex... }, kinds = { kind = {values} }, net = {values}, cumulative = {values} }
function Finance.Series(charKeys, days)
  days = days or 30
  local wanted
  if charKeys then
    wanted = {}
    for _, key in ipairs(charKeys) do
      wanted[key] = true
    end
  end
  local today = ns.DB.DayIndex(time())
  local out = { days = {}, kinds = {}, net = {}, cumulative = {}, hasData = false }
  for _, kind in ipairs(Finance.IN) do
    out.kinds[kind] = {}
  end
  for _, kind in ipairs(Finance.OUT) do
    out.kinds[kind] = {}
  end
  local running = 0
  for i = 1, days do
    local day = today - days + i
    out.days[i] = day
    local net = 0
    for _, values in pairs(out.kinds) do
      values[i] = 0
    end
    for _, record in ipairs(ns.Account.All()) do
      if not wanted or wanted[record.key] then
        local bucket = record.finance.days[day]
        if bucket then
          for kind, values in pairs(out.kinds) do
            local amount = bucket[kind] or 0
            if amount > 0 then
              out.hasData = true
            end
            values[i] = values[i] + amount
          end
        end
      end
    end
    for _, kind in ipairs(Finance.IN) do
      net = net + out.kinds[kind][i]
    end
    for _, kind in ipairs(Finance.OUT) do
      net = net - out.kinds[kind][i]
    end
    out.net[i] = net
    running = running + net
    out.cumulative[i] = running
  end
  return out
end

-- Sums and growth for a period: total per kind, net, average per day, best day,
-- and the change against the period before it.
function Finance.Stats(charKeys, days)
  local now = Finance.Series(charKeys, days)
  local before = Finance.Series(charKeys, days * 2)
  local stats = { totals = {}, net = 0, best = 0, bestDay = nil }
  for kind, values in pairs(now.kinds) do
    local sum = 0
    for _, v in ipairs(values) do
      sum = sum + v
    end
    stats.totals[kind] = sum
  end
  for i, v in ipairs(now.net) do
    stats.net = stats.net + v
    if v > stats.best then
      stats.best, stats.bestDay = v, now.days[i]
    end
  end
  local previous = 0
  for i = 1, days do
    previous = previous + before.net[i]
  end
  stats.previous = previous
  stats.perDay = math.floor(stats.net / days)
  if previous ~= 0 then
    stats.growth = (stats.net - previous) / math.abs(previous)
  end
  stats.hasData = now.hasData
  return stats
end

function Finance.Prune()
  local cutoff = ns.DB.DayIndex(time()) - Finance.KEEP_DAYS
  for _, record in ipairs(ns.Account.All()) do
    for day in pairs(record.finance.days) do
      if day < cutoff then
        record.finance.days[day] = nil
      end
    end
  end
end

---------------------------------------------------------------- where you are

ns.Events.OnGame("PLAYER_MONEY", OnMoney)
-- One window of this kind at a time: opening one says the others are closed, also when the game
-- never told us so (a "closed" event that did not come left gold in the wrong box for the day).
local function Only(which)
  context.merchant, context.mail, context.trainer = which == "merchant", which == "mail", which == "trainer"
end
ns.Events.OnGame("MERCHANT_SHOW", function() Only("merchant") end)
ns.Events.OnGame("MERCHANT_CLOSED", function() context.merchant = false end)
ns.Events.OnGame("MAIL_SHOW", function() Only("mail") end)
ns.Events.OnGame("MAIL_CLOSED", function() context.mail = false end)
ns.Events.OnGame("TRAINER_SHOW", function() Only("trainer") end)
ns.Events.OnGame("TRAINER_CLOSED", function() context.trainer = false end)
ns.Events.OnGame("AUCTION_HOUSE_SHOW", function() Only(nil) end)
ns.Events.OnGame("PLAYER_ENTERING_WORLD", function() Only(nil) end)
ns.Events.OnGame("CHAT_MSG_MONEY", function() lootUntil = Now() + 2 end)
ns.Events.OnGame("LOOT_OPENED", function() lootUntil = Now() + 30 end)
ns.Events.OnGame("LOOT_CLOSED", function() lootUntil = Now() + 1 end)
ns.Events.OnGame("QUEST_TURNED_IN", function() questUntil = Now() + 2 end)

-- Mail gold: an auction invoice is AH income, anything else is mail income.
local function MarkMail(index)
  local kind = "mailIn"
  if GetInboxInvoiceInfo then
    local invoiceType = Plain(GetInboxInvoiceInfo(index))
    if invoiceType == "seller" then
      kind = "ahIn"
    end
  end
  pendingMail = { kind = kind, untilTime = Now() + 5 }
end

ns.Events.On("Enabled", function()
  lastMoney = Plain(GetMoney())
  local record = ns.Account.Me()
  record.finance.money = lastMoney
  Day(record, ns.DB.DayIndex(time())).money = lastMoney
  Finance.Prune()
  if hooksecurefunc then
    if TakeInboxMoney then
      hooksecurefunc("TakeInboxMoney", MarkMail)
    end
    if AutoLootMailItem then
      hooksecurefunc("AutoLootMailItem", MarkMail)
    end
  end
end)
