-- Auction Detonator: questions to the ledger of the whole account (every character), for the Ledger
-- tooltip and the Companion: sales, purchases, resale profit, expired and cancelled
-- auctions, expenses by day, and the history of one item (sale rate, average prices).
--
-- Ledger entries (Data/Ledger.lua): { t, k = kind, n = name, id, q = quantity, g = gold, d = deposit, p = buyer }
local _, ns = ...

local Q = {}
ns.LedgerQuery = Q

Q.RANGES = { 7, 14, 30 } -- days (the addon keeps 30)

-- charKey: one character's key, a list of keys (the Goblin Vault's pick), or nil for all.
local function Records(charKey)
  local wanted
  if type(charKey) == "table" then
    wanted = {}
    for _, key in ipairs(charKey) do
      wanted[key] = true
    end
  end
  local list = {}
  for _, record in ipairs(ns.Account.All()) do
    if not charKey or record.key == charKey or (wanted and wanted[record.key]) then
      list[#list + 1] = record
    end
  end
  return list
end

-- Entries of these kinds ({ sold = true, ... }), newest first. days 0 or nil = all.
function Q.Entries(kinds, days, charKey, now)
  now = now or time()
  local cutoff = (days and days > 0) and (now - days * 86400) or nil
  local out = {}
  for _, record in ipairs(Records(charKey)) do
    for _, entry in ipairs(record.ledger and record.ledger.entries or {}) do
      if kinds[entry.k] and (not cutoff or (entry.t or 0) >= cutoff) then
        out[#out + 1] = { t = entry.t, k = entry.k, n = entry.n, id = entry.id, q = entry.q or 1, g = entry.g or 0,
          d = entry.d or 0, p = entry.p, record = record }
      end
    end
  end
  table.sort(out, function(a, b)
    return (a.t or 0) > (b.t or 0)
  end)
  return out
end

function Q.Totals(rows)
  local qty, gold, deposits = 0, 0, 0
  for _, row in ipairs(rows) do
    qty = qty + (row.q or 0)
    gold = gold + (row.g or 0)
    deposits = deposits + (row.d or 0)
  end
  return qty, gold, deposits
end

-- Resale: items you bought and sold. { name, id, bought, buyGold, sold, sellGold, avgBuy, avgSell, profit,
-- expired, rate (sold auctions / (sold + expired auctions)) }, best profit first.
function Q.Resale(days, charKey, now)
  local byName = {}
  local order = {}
  for _, row in ipairs(Q.Entries({ sold = true, bought = true, expired = true }, days, charKey, now)) do
    local item = byName[row.n]
    if not item then
      item = { name = row.n, id = row.id, bought = 0, buyGold = 0, sold = 0, sellGold = 0, sales = 0, expired = 0 }
      byName[row.n] = item
      order[#order + 1] = item
    end
    item.id = item.id or row.id
    if row.k == "bought" then
      item.bought, item.buyGold = item.bought + row.q, item.buyGold + row.g
    elseif row.k == "sold" then
      item.sold, item.sellGold, item.sales = item.sold + row.q, item.sellGold + row.g, item.sales + 1
    else
      item.expired = item.expired + 1
    end
  end
  local out = {}
  for _, item in ipairs(order) do
    if item.bought > 0 and item.sold > 0 then
      item.avgBuy = item.buyGold / item.bought
      item.avgSell = item.sellGold / item.sold
      item.profit = math.floor((item.avgSell - item.avgBuy) * math.min(item.bought, item.sold))
      item.rate = item.sales / math.max(item.sales + item.expired, 1)
      out[#out + 1] = item
    end
  end
  table.sort(out, function(a, b)
    return a.profit > b.profit
  end)
  return out
end

-- Expenses by day and character: { day, record, vendor (NPC buys, repairs), ah (purchases and
-- deposits), mail (postage, COD), other, lost (deposits lost on expired or cancelled auctions), total }.
function Q.Expenses(days, charKey, now)
  now = now or time()
  local today = ns.DB.DayIndex(now)
  local first = (days and days > 0) and (today - days + 1) or 0
  local rows = {}
  local lostByKey = {}
  for _, row in ipairs(Q.Entries({ expired = true, cancelled = true }, days, charKey, now)) do
    local key = row.record.key .. ":" .. ns.DB.DayIndex(row.t or now)
    lostByKey[key] = (lostByKey[key] or 0) + (row.d or 0)
  end
  for _, record in ipairs(Records(charKey)) do
    for day, bucket in pairs(record.finance and record.finance.days or {}) do
      if day >= first then
        local key = record.key .. ":" .. day
        local row = { day = day, record = record, vendor = bucket.vendorOut or 0, ah = bucket.ahOut or 0,
          mail = bucket.mailOut or 0, other = bucket.otherOut or 0, lost = lostByKey[key] or 0 }
        -- The lost deposits are part of what the auction house took (ah): shown apart, never added
        -- again (05/11/2026).
        row.total = row.vendor + row.ah + row.mail + row.other
        lostByKey[key] = nil
        if row.total > 0 then
          rows[#rows + 1] = row
        end
      end
    end
  end
  for key, lost in pairs(lostByKey) do
    if lost > 0 then
      local charKeyPart, day = key:match("^(.*):(%d+)$")
      rows[#rows + 1] = { day = tonumber(day), record = ns.Account.Get(charKeyPart), vendor = 0, ah = 0, mail = 0,
        other = 0, lost = lost, total = lost }
    end
  end
  table.sort(rows, function(a, b)
    if a.day ~= b.day then
      return a.day > b.day
    end
    return (a.record and a.record.name or "") < (b.record and b.record.name or "")
  end)
  return rows
end

---------------------------------------------------------------- one item (the tooltip)

local index, indexVersion, version = nil, -1, 0

ns.Events.On("LedgerChanged", function()
  version = version + 1
end)

-- { sold, sellGold, sales, lastSold, bought, buyGold, expired, expiredSince, buyers = { [name] = qty } } by name.
local function Index()
  if index and indexVersion == version then
    return index
  end
  index = {}
  local rows = Q.Entries({ sold = true, bought = true, expired = true }, 0)
  for i = #rows, 1, -1 do -- oldest first
    local row = rows[i]
    local item = index[row.n]
    if not item then
      item = { sold = 0, sellGold = 0, sales = 0, bought = 0, buyGold = 0, expired = 0, expiredSince = 0, buyers = {} }
      index[row.n] = item
    end
    if row.k == "sold" then
      item.sold, item.sellGold, item.sales = item.sold + row.q, item.sellGold + row.g, item.sales + 1
      item.lastSold, item.expiredSince = row.t, 0
      if row.p then
        item.buyers[row.p] = (item.buyers[row.p] or 0) + row.q
      end
    elseif row.k == "bought" then
      item.bought, item.buyGold = item.bought + row.q, item.buyGold + row.g
      item.lastBought = row.t
    else
      item.expired, item.expiredSince = item.expired + 1, item.expiredSince + 1
    end
  end
  indexVersion = version
  return index
end

-- The history of one item (by name), or nil: averages and the sale rate added.
function Q.Item(name)
  local item = name and Index()[name]
  if not item then
    return nil
  end
  item.avgSell = item.sold > 0 and item.sellGold / item.sold or nil
  item.avgBuy = item.bought > 0 and item.buyGold / item.bought or nil
  item.rate = (item.sales + item.expired) > 0 and item.sales / (item.sales + item.expired) or nil
  return item
end

-- The best buyers of an item: { {name, qty} }, at most `limit`. With days or characters (as in
-- Q.Entries): only the sales of those days and characters (the Goblin Vault's ledger view).
function Q.TopBuyers(name, limit, days, charKey, now)
  local buyers
  if (days and days > 0) or charKey then
    buyers = {}
    for _, row in ipairs(name and Q.Entries({ sold = true }, days, charKey, now) or {}) do
      if row.n == name and row.p then
        buyers[row.p] = (buyers[row.p] or 0) + row.q
      end
    end
  else
    local item = name and Index()[name]
    buyers = item and item.buyers or {}
  end
  local list = {}
  for buyer, qty in pairs(buyers) do
    list[#list + 1] = { name = buyer, qty = qty }
  end
  table.sort(list, function(a, b)
    return a.qty > b.qty
  end)
  while #list > (limit or 3) do
    table.remove(list)
  end
  return list
end

-- "3 h ago", "2 d ago".
function Q.Ago(t, now)
  local seconds = math.max(0, (now or time()) - (t or 0))
  if seconds < 3600 then
    return string.format(ns.L["AGO_MIN"], math.max(1, math.floor(seconds / 60)))
  elseif seconds < 86400 then
    return string.format(ns.L["AGO_HOURS"], math.floor(seconds / 3600))
  end
  return string.format(ns.L["AGO_DAYS"], math.floor(seconds / 86400))
end
