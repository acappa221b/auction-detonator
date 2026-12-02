-- AuctionDetonator: example data for empty charts and for the Smart Goblin's Manual.
-- Fixed numbers (no random), shaped like a real Forever market, so new players see
-- what their own charts will look like after a few weeks.
local _, ns = ...

local Demo = {}
ns.Demo = Demo

-- 30 days of the cheapest price of a busy trade good (in copper): a weekend dip and a recovery.
local PRICE = {
  118, 121, 125, 124, 119, 112, 108, 110, 117, 123, 127, 131, 129, 122, 115,
  109, 104, 107, 114, 120, 126, 133, 138, 135, 128, 121, 117, 119, 124, 129,
}

-- Price chart rows like DB.GetHistoryRows, for the last `days` days.
function Demo.PriceRows(days)
  local today = ns.DB.DayIndex(time())
  local rows = {}
  for i = 1, days do
    local value = PRICE[#PRICE - days + i] or PRICE[1]
    rows[i] = { day = today - days + i, low = value, high = value + 6 + (i % 4) * 3, qty = 300 + (i * 37) % 250 }
  end
  return rows
end

-- A goblin's month: loot, vendor sales, auction sales and costs, growing over time (copper).
function Demo.Finance(days)
  local today = ns.DB.DayIndex(time())
  local out = { days = {}, kinds = {}, net = {}, cumulative = {}, hasData = true, sample = true }
  local kinds = { "loot", "vendorIn", "ahIn", "ahOut", "vendorOut", "mailIn", "questIn", "otherIn", "mailOut", "otherOut" }
  for _, kind in ipairs(kinds) do
    out.kinds[kind] = {}
  end
  local running = 0
  for i = 1, days do
    local t = (i - 1) / math.max(days - 1, 1)
    local wave = math.sin(i * 0.9) * 0.25 + 1
    local v = {
      loot = math.floor((18000 + 6000 * t) * wave),
      vendorIn = math.floor((9000 + 3000 * math.cos(i)) ),
      ahIn = math.floor((25000 + 90000 * t * t) * wave),
      ahOut = math.floor((14000 + 30000 * t) * (2 - wave)),
      vendorOut = math.floor(6000 + 2500 * math.sin(i * 1.7)),
      mailIn = 0, questIn = (i % 3 == 0) and 4500 or 0, otherIn = 0, mailOut = 30, otherOut = (i % 5 == 0) and 9000 or 0,
    }
    local net = v.loot + v.vendorIn + v.ahIn + v.questIn - v.ahOut - v.vendorOut - v.mailOut - v.otherOut
    out.days[i] = today - days + i
    for kind, value in pairs(v) do
      out.kinds[kind][i] = value
    end
    out.net[i] = net
    running = running + net
    out.cumulative[i] = running
  end
  return out
end

-- The Goblin Vault's ledger view with nothing in the ledger yet: rows like LedgerQuery.Resale and
-- LedgerQuery.Expenses (made-up numbers and names), and each item's best buyers.
local LEDGER_RESALE = {
  { name = "Thorium Bar", id = 12359, bought = 60, sold = 54, avgBuy = 1150, avgSell = 1690, rate = 0.82,
    buyers = { { name = "Grumbolt", qty = 24 }, { name = "Sasha", qty = 18 }, { name = "Krix", qty = 12 } } },
  { name = "Mageweave Cloth", id = 4338, bought = 200, sold = 180, avgBuy = 420, avgSell = 610, rate = 0.74,
    buyers = { { name = "Lenna", qty = 80 }, { name = "Grumbolt", qty = 60 } } },
  { name = "Elixir of the Mongoose", id = 13452, bought = 10, sold = 8, avgBuy = 9800, avgSell = 13500, rate = 0.57,
    buyers = { { name = "Darvo", qty = 5 }, { name = "Sasha", qty = 3 } } },
  { name = "Heavy Leather", id = 4234, bought = 40, sold = 40, avgBuy = 380, avgSell = 350, rate = 0.66,
    buyers = { { name = "Krix", qty = 40 } } },
}

function Demo.Ledger(days)
  local resale = {}
  for i, row in ipairs(LEDGER_RESALE) do
    local copy = {}
    for key, value in pairs(row) do
      copy[key] = value
    end
    copy.profit = math.floor((row.avgSell - row.avgBuy) * math.min(row.bought, row.sold))
    resale[i] = copy
  end
  table.sort(resale, function(a, b)
    return a.profit > b.profit
  end)
  local today = ns.DB.DayIndex(time())
  local record = { name = "Goblinette", class = "ROGUE" }
  local expenses = {}
  for i = 0, math.min(days or 7, 6) - 1 do
    local row = { day = today - i, record = record, vendor = 1200 + (i % 3) * 800, ah = 24000 + (i % 4) * 9000,
      mail = 90 + (i % 2) * 60, other = (i == 2) and 5000 or 0, lost = (i % 3 == 1) and 1500 or 0 }
    row.total = row.vendor + row.ah + row.mail + row.other
    expenses[#expenses + 1] = row
  end
  return { resale = resale, expenses = expenses }
end

-- Rows for list demos (KABOOM, Sniper, the post queue, Goblin Gossip).
Demo.KABOOM = {
  { name = "Silk Cloth", kinds = { ah = 210 }, price = 180, profit = 210 },
  { name = "Iron Ore", kinds = { vendor = 140 }, price = 300, profit = 140 },
  { name = "Runed Copper Belt", kinds = { de = 1150, vendor = 60 }, price = 2400, profit = 1150 },
  { name = "Mageweave Cloth", kinds = { ah = 1020 }, price = 1900, profit = 1020 },
}

-- Example rows for the Opportunities demo (made-up numbers).
Demo.OPPS = {
  { name = "Strong Flux", buy = 2000, ah = 4500, percent = 114, place = "Orgrimmar - The Drag", yards = 140 },
  { name = "Fine Thread", buy = 100, ah = 200, percent = 90, place = "Orgrimmar - The Drag", yards = 150 },
  { name = "Crystal Vial", buy = 2000, ah = 3200, percent = 52, place = "Undercity - The Apothecarium", yards = 210 },
}

Demo.SNIPER = {
  { name = "Black Lotus", price = 260000, normal = 450000, discount = 42 },
  { name = "Thorium Ore", price = 6500, normal = 10400, discount = 37 },
  { name = "Rugged Leather", price = 420, normal = 650, discount = 35 },
}

Demo.QUEUE = {
  { name = "Copper Ore", qty = 62, price = 38 },
  { name = "Linen Bandage", qty = 13, price = 95 },
  { name = "Light Leather", qty = 40, price = 64 },
}
