-- AuctionDetonator: Deposit Guard. Picks the shortest duration that still has a good chance to sell.
-- A lost deposit is gold thrown away, so a longer listing must earn its bigger deposit.
local _, ns = ...

local Duration = {}
ns.Duration = Duration

Duration.SHORT, Duration.MEDIUM, Duration.LONG = 1, 2, 3

Duration.TOO_HIGH = 1.5 -- over 1.5x the price it really sells for: low chance
Duration.SLOW_DAYS = 3  -- the cheaper units ahead of you need 3 days or more to sell: low chance

-- Days the cheaper units ahead of you need to sell at the real pace (nil: pace unknown).
local function DaysAhead(unitsAhead, perDay)
  if not perDay then
    return nil
  end
  if unitsAhead == 0 then
    return 0
  end
  if perDay <= 0 then
    return math.huge
  end
  return unitsAhead / perDay
end

-- ctx = { mode, unitsAhead, totalUnits, daysSeen, price, reference, reliable, perDay, deposits }
--   deposits: the deposit of each duration (Post.Deposits), or nil.
--   price: your price each. reference: the price it really sells for (market value). reliable:
--   false when that value proves nothing (DB.ReliableValue). perDay: how many units sell per day.
--   Without price and reference, only the listings count.
-- "High" needs proof: units really selling (perDay) and a price they really sold at. A value that
-- proves nothing gives "low": a troll who cancelled his 700g listing is no chance to sell at all.
-- Returns durationIndex, chance ("high" | "medium" | "low").
function Duration.Choose(ctx)
  local unitsAhead = ctx.unitsAhead or 0
  local totalUnits = ctx.totalUnits or 0
  local daysSeen = ctx.daysSeen or 0

  local chance
  local price, reference = ctx.price, ctx.reference
  if price and price > 0 and reference and reference > 0 then
    -- Your price against what it sells for, and how long the cheaper ones take to go.
    local ratio = price / reference
    local days = DaysAhead(unitsAhead, ctx.perDay)
    local clear = (days ~= nil and days < 1) or (days == nil and unitsAhead == 0)
    if ratio > Duration.TOO_HIGH or (days and days >= Duration.SLOW_DAYS) then
      chance = "low"
    elseif ratio <= 1 and clear and ctx.perDay ~= 0 then
      chance = "high"
    else
      chance = "medium"
    end
  elseif unitsAhead == 0 and daysSeen >= 3 then
    chance = "high"
  elseif unitsAhead == 0 or (daysSeen >= 2 and unitsAhead <= totalUnits * 0.2) then
    chance = "medium"
  else
    chance = "low"
  end
  if reference and ctx.reliable == false then
    chance = "low"
  elseif chance == "high" and not (reference and ctx.perDay and ctx.perDay > 0) then
    chance = "medium"
  end

  local mode = ctx.mode or "normal"
  local index
  if mode == "fast" then
    index = (chance == "high") and Duration.SHORT or Duration.MEDIUM
  elseif mode == "profit" then
    index = Duration.LONG
  else
    index = (chance == "high") and Duration.MEDIUM or Duration.LONG
    -- A longer post that costs no more is more time to sell for free. WoW: Forever takes at least
    -- 1 silver for each auction, so 2h, 8h and 24h often cost the same: take the longest of them.
    local deposits = ctx.deposits
    if deposits and deposits[index] then
      for longer = Duration.LONG, index + 1, -1 do
        if deposits[longer] and deposits[longer] <= deposits[index] then
          index = longer
          break
        end
      end
    end
  end
  return index, chance
end

function Duration.Hours(index)
  return ns.Compat.DURATION_HOURS[index] or 0
end
