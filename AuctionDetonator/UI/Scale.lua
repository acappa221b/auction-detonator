-- Auction Detonator: the size of the auction house window (and our screens inside it), from the option
-- "Auction house size". The text size of our screens is in UI/Widgets.lua (W.ApplyTextScale).
local _, ns = ...

local Scale = {}
ns.Scale = Scale

Scale.MIN, Scale.MAX = 0.7, 1.5

local function Value()
  return math.max(Scale.MIN, math.min(Scale.MAX, ns.Config.Get("ahScale") or 1))
end

-- The auction house window (modern or old) and our own docked window (plan B).
function Scale.ApplyWindows()
  if ns.Compat.InCombat() then
    return -- sizes of panels wait until the fight is over
  end
  local value = Value()
  -- With our Auction Detonator window open, the Blizzard window must stay with no size (no clicks).
  local ours = ns.Tabs and ns.Tabs.IsOurUI and ns.Tabs.IsOurUI()
  for _, name in ipairs({ "AuctionHouseFrame", "AuctionDetonatorWindow", "AuctionDetonatorShell" }) do
    local frame = _G[name]
    if frame and frame.SetScale and not (ours and name == "AuctionHouseFrame") then
      frame:SetScale(value)
    end
  end
end

ns.Events.OnGame("AUCTION_HOUSE_SHOW", function()
  if ns.enabled then
    Scale.ApplyWindows()
  end
end)
