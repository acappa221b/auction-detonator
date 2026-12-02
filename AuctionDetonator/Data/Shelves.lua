-- AuctionDetonator: shelves. "Always sell" items go first. "Never sell" items are hidden.
local _, ns = ...

local Shelves = {}
ns.Shelves = Shelves

local function Store()
  return AUCTIONDETONATOR_LISTS.shelves
end

function Shelves.IsAlways(itemID)
  return Store().always[itemID] == true
end

function Shelves.IsNever(itemID)
  return Store().never[itemID] == true
end

-- shelf: "always" | "never" | nil (no shelf)
function Shelves.Set(itemID, shelf)
  local store = Store()
  store.always[itemID] = nil
  store.never[itemID] = nil
  if shelf == "always" or shelf == "never" then
    store[shelf][itemID] = true
  end
  ns.Events.Fire("ShelvesChanged", itemID, shelf)
end

function Shelves.Get(itemID)
  if Shelves.IsAlways(itemID) then
    return "always"
  elseif Shelves.IsNever(itemID) then
    return "never"
  end
  return nil
end

function Shelves.ClearNever()
  local store = Store()
  for itemID in pairs(store.never) do
    store.never[itemID] = nil
  end
  ns.Events.Fire("ShelvesChanged")
end
