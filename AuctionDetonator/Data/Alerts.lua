-- AuctionDetonator: price alerts. "Tell me when Black Lotus is under 40g" (at or under), or "when
-- Black Lotus is over 60g" (at or over: a good moment to sell). Checked after every scan, search and
-- sniper round. One alert per new price seen.
-- The "at or over" ones are kept apart (AUCTIONDETONATOR_LISTS.alertsOver): an item can have one of
-- each, and what reads the old table (the phone, the Companion) keeps reading "at or under" only.
local _, ns = ...

local Alerts = {}
ns.Alerts = Alerts

local FRESH_SECONDS = 600

-- above: the "at or over" alerts (made the first time one is needed: old saves have none).
local function Store(above)
  if above then
    if type(AUCTIONDETONATOR_LISTS.alertsOver) ~= "table" then
      AUCTIONDETONATOR_LISTS.alertsOver = {}
    end
    return AUCTIONDETONATOR_LISTS.alertsOver
  end
  return AUCTIONDETONATOR_LISTS.alerts
end

-- above: true for "at or over" the price; otherwise "at or under" (as always).
function Alerts.Set(itemID, price, above)
  itemID, price = tonumber(itemID), tonumber(price)
  if not itemID or not price or price < 1 then
    return false
  end
  Store(above)[itemID] = { price = math.floor(price), last = 0 }
  ns.Events.Fire("AlertsChanged")
  return true
end

function Alerts.Remove(itemID, above)
  Store(above)[itemID] = nil
  ns.Events.Fire("AlertsChanged")
end

function Alerts.Get(itemID, above)
  return Store(above)[itemID]
end

-- True when a price reaches the alert: at or under its price, or at or over it.
function Alerts.Reached(price, target, above)
  if not (price and target) then
    return false
  end
  if above then
    return price >= target
  end
  return price <= target
end

-- { {itemID, price, name, above}, ... } sorted by name ("at or under" first for the same item).
function Alerts.List()
  local list = {}
  for _, above in ipairs({ false, true }) do
    for itemID, alert in pairs(Store(above)) do
      list[#list + 1] = { itemID = itemID, price = alert.price, above = above or nil,
        name = ns.Search.NameOf(itemID) or ("item:" .. itemID) }
    end
  end
  table.sort(list, function(a, b)
    if a.name ~= b.name then
      return a.name < b.name
    end
    return not a.above and b.above
  end)
  return list
end

function Alerts.Check()
  local now = time()
  local fired = 0
  for _, above in ipairs({ false, true }) do
    for itemID, alert in pairs(Store(above)) do
      local latest, seenAt = ns.DB.GetLatest(itemID)
      if latest and seenAt and now - seenAt <= FRESH_SECONDS and Alerts.Reached(latest, alert.price, above)
        and seenAt > (alert.last or 0) then
        alert.last = seenAt
        fired = fired + 1
        ns.Activity.Add("alert", {
          item = ns.Search.NameOf(itemID) or ("item:" .. itemID),
          itemID = itemID,
          amount = latest,
          target = alert.price,
          above = above or nil,
          key = (above and "over:" or "") .. tostring(seenAt),
        })
      end
    end
  end
  return fired
end

-- Parses "40", "40g", "40g 50s", "4050c" or "12s" into copper.
function Alerts.ParseMoney(text)
  if type(text) ~= "string" then
    return nil
  end
  text = text:lower():gsub("%s+", "")
  if text:match("^%d+$") then
    return tonumber(text) * 10000
  end
  local total, found = 0, false
  for amount, unit in text:gmatch("(%d+)([gsc])") do
    found = true
    amount = tonumber(amount)
    total = total + (unit == "g" and amount * 10000 or unit == "s" and amount * 100 or amount)
  end
  return found and total or nil
end

ns.Events.On("ScanFinished", function()
  Alerts.Check()
end)
ns.Events.On("SearchDone", function()
  Alerts.Check()
end)
ns.Events.On("ItemSearched", function()
  Alerts.Check()
end)
