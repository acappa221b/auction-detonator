-- AuctionDetonator: the Sniper's own report. What the Sniper bought, at what price, and what it
-- became when you sold it (auction mail or a vendor). Real money, not a guess:
--   profit = what you received - what you paid, for the units already sold (oldest bought first).
-- Units not sold yet are "in stock", valued at today's market price.
-- Like the rest of the addon it keeps 30 days: the totals are the sum of those days.
local _, ns = ...

local Book = {}
ns.SniperBook = Book

local Plain = ns.Compat.Plain

local function Mine()
  local me = ns.Account.Me()
  me.sniper = me.sniper or { lots = {}, days = {} }
  me.sniper.lots = me.sniper.lots or {}
  me.sniper.days = me.sniper.days or {}
  return me.sniper
end

-- A Sniper purchase: one lot per item name.
function Book.AddPurchase(itemID, name, quantity, total, when)
  if not quantity or quantity < 1 or not total then
    return
  end
  local book = Mine()
  name = name or ns.Search.NameOf(itemID) or ("item:" .. tostring(itemID))
  book.lots[name] = book.lots[name] or {}
  table.insert(book.lots[name], { itemID = itemID, qty = quantity, unit = total / quantity, t = when or time() })
  local day = ns.DB.DayIndex(when or time())
  book.days[day] = book.days[day] or { spent = 0, profit = 0 }
  book.days[day].spent = book.days[day].spent + total
  ns.Events.Fire("SniperBookChanged")
end

-- A sale of `count` units for `net` copper. Only units the Sniper bought count (oldest first).
function Book.OnSold(name, count, net, when)
  local book = Mine()
  local lots = name and book.lots[name]
  if not lots or #lots == 0 or not count or count < 1 then
    return 0
  end
  local unitRevenue = (net or 0) / count
  local left, matched, cost = count, 0, 0
  while left > 0 and lots[1] do
    local lot = lots[1]
    local take = math.min(left, lot.qty)
    cost = cost + take * lot.unit
    matched = matched + take
    lot.qty = lot.qty - take
    left = left - take
    if lot.qty <= 0 then
      table.remove(lots, 1)
    end
  end
  if matched == 0 then
    return 0
  end
  local revenue = unitRevenue * matched
  local day = ns.DB.DayIndex(when or time())
  book.days[day] = book.days[day] or { spent = 0, profit = 0 }
  local today = book.days[day]
  today.profit = today.profit + (revenue - cost)
  today.revenue = (today.revenue or 0) + revenue
  today.cost = (today.cost or 0) + cost
  today.units = (today.units or 0) + matched
  ns.Events.Fire("SniperBookChanged")
  return revenue - cost
end

-- Keeps the last 30 days of every character's book: the days, and the purchases still in stock.
function Book.Prune()
  local today = ns.DB.DayIndex(time())
  local cutoff = today - ns.Util.KEEP_DAYS
  local oldest = time() - ns.Util.KEEP_DAYS * 86400
  for _, record in ipairs(ns.Account.All()) do
    local book = record.sniper
    if type(book) == "table" then
      book.spent, book.revenue, book.cost, book.units = nil, nil, nil, nil -- lifetime totals: gone
      for day in pairs(book.days or {}) do
        if day < cutoff then
          book.days[day] = nil
        end
      end
      for name, lots in pairs(book.lots or {}) do
        while lots[1] and (lots[1].t or 0) < oldest do
          table.remove(lots, 1)
        end
        if not lots[1] then
          book.lots[name] = nil
        end
      end
    end
  end
end

-- { spent, revenue, cost, profit, units sold, stock units, stock value } for some characters (nil = all),
-- over the 30 days kept.
function Book.Stats(charKeys)
  local wanted
  if charKeys then
    wanted = {}
    for _, key in ipairs(charKeys) do
      wanted[key] = true
    end
  end
  local stats = { spent = 0, revenue = 0, cost = 0, profit = 0, units = 0, stock = 0, stockValue = 0 }
  for _, record in ipairs(ns.Account.All()) do
    local book = record.sniper
    if book and (not wanted or wanted[record.key]) then
      for _, day in pairs(book.days or {}) do
        stats.spent = stats.spent + (day.spent or 0)
        stats.revenue = stats.revenue + (day.revenue or 0)
        stats.cost = stats.cost + (day.cost or 0)
        stats.units = stats.units + (day.units or 0)
      end
      for _, lots in pairs(book.lots or {}) do
        for _, lot in ipairs(lots) do
          stats.stock = stats.stock + lot.qty
          local market = lot.itemID and (ns.DB.GetMarketValue(lot.itemID) or ns.DB.GetLatest(lot.itemID))
          stats.stockValue = stats.stockValue + (market or lot.unit) * lot.qty
        end
      end
    end
  end
  stats.profit = stats.revenue - stats.cost
  return stats
end

-- Realized Sniper profit per day, oldest first.
function Book.Series(charKeys, days)
  local wanted
  if charKeys then
    wanted = {}
    for _, key in ipairs(charKeys) do
      wanted[key] = true
    end
  end
  local today = ns.DB.DayIndex(time())
  local values, running, cumulative = {}, 0, {}
  for i = 1, days do
    local day = today - days + i
    local sum = 0
    for _, record in ipairs(ns.Account.All()) do
      local book = record.sniper
      if book and book.days and book.days[day] and (not wanted or wanted[record.key]) then
        sum = sum + (book.days[day].profit or 0)
      end
    end
    values[i] = sum
    running = running + sum
    cumulative[i] = running
  end
  return values, cumulative
end

---------------------------------------------------------------- what feeds it

ns.Events.On("Bought", function(job)
  if job and job.source == "sniper" then
    Book.AddPurchase(job.itemID, ns.Search.NameOf(job.itemID), job.quantity, job.total)
  end
end)

-- Vendor sales: compare the bags when the vendor window closes.
local before = nil
local function CountLotItems()
  local counts = {}
  local book = Mine()
  for _, lots in pairs(book.lots) do
    for _, lot in ipairs(lots) do
      if lot.itemID then
        counts[lot.itemID] = 0
      end
    end
  end
  if not next(counts) or not C_Container then
    return counts
  end
  for _, bag in ipairs(ns.Bags.CarriedIDs()) do
    for slot = 1, Plain(C_Container.GetContainerNumSlots(bag)) or 0 do
      local info = C_Container.GetContainerItemInfo(bag, slot)
      local itemID = info and Plain(info.itemID)
      if itemID and counts[itemID] then
        counts[itemID] = counts[itemID] + (Plain(info.stackCount) or 1)
      end
    end
  end
  return counts
end

ns.Events.On("Enabled", function()
  Book.Prune()
  ns.DisenchantLog.Prune()
  ns.Worth.Prune()
end)

ns.Events.OnGame("MERCHANT_SHOW", function()
  if ns.enabled then
    before = CountLotItems()
  end
end)

ns.Events.OnGame("MERCHANT_CLOSED", function()
  if not (ns.enabled and before) then
    return
  end
  local after = CountLotItems()
  for itemID, count in pairs(before) do
    local sold = count - (after[itemID] or 0)
    if sold > 0 then
      local vendor = ns.Compat.GetVendorPrice(itemID, true) or 0
      Book.OnSold(ns.Search.NameOf(itemID), sold, vendor * sold)
    end
  end
  before = nil
end)
