-- Auction Detonator: the disenchant book of the whole account. Every disenchant is kept: the item,
-- where it came from (bought on the auction house, with the price paid, or FOUND), the materials it
-- gave, and what those materials really sold for. Real profit = sold - paid.
--
-- AUCTIONDETONATOR_ACCOUNT.disenchant = {
--   entries = { { t, char, itemID, name, link, paid, source = "AH" | "FOUND",
--                 mats = { { itemID, name, qty, sold, soldGold } } } },
--   lots = { [itemID] = { { t, qty, unit, left } } },   -- purchases, oldest first
-- }
local _, ns = ...

local Log = {}
ns.DisenchantLog = Log

Log.MAX = 2000             -- entries kept
Log.LOT_DAYS = 30          -- a purchase older than this is forgotten

local function Store()
  local store = ns.Account.Store()
  store.disenchant = store.disenchant or {}
  store.disenchant.entries = store.disenchant.entries or {}
  store.disenchant.lots = store.disenchant.lots or {}
  return store.disenchant
end

local function ItemName(itemID)
  local basics = itemID and ns.Compat.GetItemBasics(itemID)
  return basics and basics.name or (ns.Search and ns.Search.NameOf(itemID)) or nil
end

---------------------------------------------------------------- purchases

-- You bought `qty` of an item for `total` copper.
function Log.AddLot(itemID, qty, total, t)
  itemID, qty, total = tonumber(itemID), tonumber(qty) or 1, tonumber(total) or 0
  if not itemID or qty < 1 then
    return
  end
  local lots = Store().lots
  lots[itemID] = lots[itemID] or {}
  table.insert(lots[itemID], { t = t or time(), qty = qty, unit = math.floor(total / qty), left = qty })
end

-- The price paid for one of these (the oldest purchase not used yet), or nil when it was not bought.
function Log.TakeLot(itemID, now)
  now = now or time()
  local list = Store().lots[itemID]
  if not list then
    return nil
  end
  while list[1] and (list[1].left <= 0 or now - list[1].t > Log.LOT_DAYS * 86400) do
    table.remove(list, 1)
  end
  local lot = list[1]
  if not lot then
    Store().lots[itemID] = nil
    return nil
  end
  lot.left = lot.left - 1
  return lot.unit
end

---------------------------------------------------------------- disenchants

-- Disenchants and purchases older than 30 days are forgotten (the Companion keeps them all).
function Log.Prune(now)
  local cutoff = (now or time()) - ns.Util.KEEP_DAYS * 86400
  local store = Store()
  local kept = {}
  for _, entry in ipairs(store.entries or {}) do
    if (entry.t or 0) >= cutoff then
      kept[#kept + 1] = entry
    end
  end
  store.entries = kept
  for itemID, list in pairs(store.lots or {}) do
    while list[1] and (list[1].t or 0) < cutoff do
      table.remove(list, 1)
    end
    if not list[1] then
      store.lots[itemID] = nil
    end
  end
end

-- mats: { {itemID, qty, name} }. Returns the new entry.
function Log.Record(itemID, link, mats, t, charKey)
  local paid = Log.TakeLot(itemID, t)
  local entry = {
    t = t or time(),
    char = charKey or ns.Account.MyKey(),
    itemID = itemID,
    name = ItemName(itemID) or (link and link:match("%[(.-)%]")) or ("item:" .. tostring(itemID)),
    link = link,
    paid = paid or 0,
    source = paid and "AH" or "FOUND",
    mats = {},
  }
  for _, mat in ipairs(mats or {}) do
    entry.mats[#entry.mats + 1] = { itemID = mat.itemID, qty = mat.qty or 1, name = mat.name or ItemName(mat.itemID),
      sold = 0, soldGold = 0 }
  end
  entry.u = ns.Companion.NewID(entry.t)
  local entries = Store().entries
  entries[#entries + 1] = entry
  ns.Companion.Track("disenchant", entry, entry.char)
  while #entries > Log.MAX do
    table.remove(entries, 1)
  end
  Log.Prune()
  ns.Events.Fire("DisenchantLogged", entry)
  return entry
end

-- A material sold (from the auction mail): its gold goes to the oldest disenchants that gave it.
-- Returns how many units were matched.
function Log.OnSold(name, qty, net)
  qty, net = tonumber(qty) or 0, tonumber(net) or 0
  if not name or qty <= 0 then
    return 0
  end
  local unit = net / qty
  local left = qty
  for _, entry in ipairs(Store().entries) do
    for _, mat in ipairs(entry.mats) do
      if left > 0 and mat.name == name and mat.sold < mat.qty then
        local take = math.min(left, mat.qty - mat.sold)
        mat.sold = mat.sold + take
        mat.soldGold = mat.soldGold + math.floor(unit * take + 0.5)
        left = left - take
      end
    end
    if left <= 0 then
      break
    end
  end
  if left < qty then
    ns.Events.Fire("DisenchantLogged")
  end
  return qty - left
end

-- One entry in numbers: sold gold, value of the unsold materials now (after the cut), real profit
-- (sold - paid) and the estimate (sold + unsold value - paid).
function Log.Numbers(entry)
  local sold, unsoldValue = 0, 0
  for _, mat in ipairs(entry.mats) do
    sold = sold + (mat.soldGold or 0)
    local left = mat.qty - (mat.sold or 0)
    local price = left > 0 and ns.DB.GetLatest(mat.itemID)
    if price then
      unsoldValue = unsoldValue + ns.Pricing.Net(price) * left
    end
  end
  return { sold = sold, unsold = unsoldValue, real = sold - entry.paid, estimate = sold + unsoldValue - entry.paid }
end

-- Newest first.
function Log.Entries()
  local out = {}
  local entries = Store().entries
  for i = #entries, 1, -1 do
    out[#out + 1] = entries[i]
  end
  return out
end

-- Totals of the whole book.
function Log.Summary()
  local s = { count = 0, paid = 0, sold = 0, unsold = 0, real = 0, estimate = 0, bought = 0, found = 0 }
  for _, entry in ipairs(Store().entries) do
    local n = Log.Numbers(entry)
    s.count = s.count + 1
    s.paid = s.paid + entry.paid
    s.sold = s.sold + n.sold
    s.unsold = s.unsold + n.unsold
    s.real = s.real + n.real
    s.estimate = s.estimate + n.estimate
    if entry.source == "AH" then
      s.bought = s.bought + 1
    else
      s.found = s.found + 1
    end
  end
  return s
end

-- Purchases made with the addon (Buy, Sniper, Invest, shopping runs) are lots.
ns.Events.On("Bought", function(job)
  if job and job.itemID then
    Log.AddLot(job.itemID, job.quantity or 1, job.total or ((job.unitPrice or 0) * (job.quantity or 1)))
  end
end)
