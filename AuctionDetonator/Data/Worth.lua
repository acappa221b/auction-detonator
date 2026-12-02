-- Auction Detonator: your net worth. Gold, plus what the items in your bags and banks are worth, plus
-- your active auctions, for every character of the account. One snapshot a day per character
-- (the last one of the day wins), so the Goblin Vault can draw how your fortune grows.
--
-- record.worth = { [dayIndex] = { gold, items, auctions } }
-- An item is worth its auction house price, or what a vendor pays when nobody sells it. Bound items
-- (soulbound) cannot be sold: they are worth nothing here.
local _, ns = ...

local Worth = {}
ns.Worth = Worth

Worth.KEEP_DAYS = 30 -- the Companion keeps the whole history
Worth.SNAPSHOT_EVERY = 600 -- seconds between two snapshots of the character you play

local function ItemValue(itemID)
  return ns.DB.GetLatest(itemID) or ns.Compat.GetVendorPrice(itemID) or 0
end
Worth.ItemValue = ItemValue -- one unit, as the net worth counts it (the Goblin Inventory too)

-- { gold, items, auctions, total } of one character, from what the addon knows about it.
function Worth.Of(record)
  local result = { gold = 0, items = 0, auctions = 0 }
  if not record then
    return result
  end
  result.gold = record.finance and record.finance.money or 0
  local inv = record.inventory or {}
  for _, part in ipairs({ { inv.bags or {}, inv.bagsBound }, { inv.bank or {}, inv.bankBound } }) do
    for itemID, count in pairs(part[1]) do
      result.items = result.items + ItemValue(itemID) * ns.Inventory.Sellable(count, part[2], itemID)
    end
  end
  for _, auction in ipairs(record.owned and record.owned.auctions or {}) do
    if not auction.ended and auction.price then
      result.auctions = result.auctions + ns.Pricing.Net(auction.price * (auction.qty or 1))
    end
  end
  result.total = result.gold + result.items + result.auctions
  return result
end

-- The sum for a set of characters (nil = all).
function Worth.Now(charKeys)
  local wanted
  if charKeys then
    wanted = {}
    for _, key in ipairs(charKeys) do
      wanted[key] = true
    end
  end
  local sum = { gold = 0, items = 0, auctions = 0, total = 0 }
  for _, record in ipairs(ns.Account.All()) do
    if not wanted or wanted[record.key] then
      local w = Worth.Of(record)
      for key in pairs(sum) do
        sum[key] = sum[key] + (w[key] or 0)
      end
    end
  end
  return sum
end

-- Keeps the last 30 days of every character's snapshots.
function Worth.Prune()
  local cutoff = ns.DB.DayIndex(time()) - Worth.KEEP_DAYS
  for _, record in ipairs(ns.Account.All()) do
    if type(record.worth) == "table" then
      for day in pairs(record.worth) do
        if day < cutoff then
          record.worth[day] = nil
        end
      end
    end
  end
end

-- Today's snapshot of the character you play.
function Worth.Snapshot()
  local me = ns.Account.Me()
  me.worth = me.worth or {}
  local w = Worth.Of(me)
  me.worth[ns.DB.DayIndex(time())] = { w.gold, w.items, w.auctions }
  Worth.Prune()
  return w
end

-- Per day, oldest first: { days, gold, items, auctions, total, hasData }. A character with no
-- snapshot on a day keeps its last known value (it did not play, its fortune did not move).
function Worth.Series(charKeys, days)
  days = days or 30
  local wanted
  if charKeys then
    wanted = {}
    for _, key in ipairs(charKeys) do
      wanted[key] = true
    end
  end
  local today = ns.DB.DayIndex(time())
  local out = { days = {}, gold = {}, items = {}, auctions = {}, total = {}, hasData = false }
  local last = {}
  -- Start from the last snapshot before the period.
  for _, record in ipairs(ns.Account.All()) do
    if (not wanted or wanted[record.key]) and record.worth then
      local best
      for day, snap in pairs(record.worth) do
        if day <= today - days and (not best or day > best) then
          best = day
          last[record.key] = snap
        end
      end
    end
  end
  for i = 1, days do
    local day = today - days + i
    out.days[i] = day
    local g, it, a = 0, 0, 0
    for _, record in ipairs(ns.Account.All()) do
      if not wanted or wanted[record.key] then
        local snap = record.worth and record.worth[day]
        if snap then
          last[record.key] = snap
          out.hasData = true
        end
        local known = last[record.key]
        if known then
          g, it, a = g + known[1], it + known[2], a + known[3]
        end
      end
    end
    out.gold[i], out.items[i], out.auctions[i], out.total[i] = g, it, a, g + it + a
  end
  return out
end

local lastSnapshot = 0
local function MaybeSnapshot()
  if not ns.enabled then
    return
  end
  local now = time()
  if now - lastSnapshot >= Worth.SNAPSHOT_EVERY then
    lastSnapshot = now
    Worth.Snapshot()
  end
end

ns.Events.On("Enabled", function()
  if C_Timer and C_Timer.After then
    C_Timer.After(10, MaybeSnapshot) -- bags and money are read by then
  end
end)
ns.Events.OnGame("PLAYER_MONEY", MaybeSnapshot)
ns.Events.OnGame("BAG_UPDATE_DELAYED", MaybeSnapshot)
ns.Events.OnGame("PLAYER_LOGOUT", function()
  if ns.enabled then
    Worth.Snapshot()
  end
end)
