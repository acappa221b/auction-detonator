-- AuctionDetonator: the Buy screen (melhoria 010). One place to buy, with its views on top:
--   Search: find an item by name, its page, listings, bids (the game's own search: on its own,
--           on the left);
--   then Auction Detonator's: Sniper (the deals: live while sniffing, the last scan's when
--   stopped), Lists (your shopping lists, "Buy next") and Ending bids (the auctions about to end
--   that take a bid, UI/EndingBidsView.lua).
-- The Sniper and the old Invest screens live inside it (UI/SniperTab.lua, UI/BuyTab.lua).
local _, ns = ...

local Hub = {}
ns.BuyHub = Hub

local L = ns.L
local W = ns.Widgets

local frame
local view = "offers"

function Hub.View()
  return view
end

-- Shows one view: "offers", "search", "lists" or "bids". The choice is kept.
function Hub.ShowView(which)
  view = which or view
  ns.Config.Set("buyView", view)
  -- The page title: Market search, Sniper, Shopping lists, Ending bids.
  ns.Shell.SetPage("buy_" .. view)
  -- Search and Lists share one screen: Lists shows its three panes, Search the toolbar and results.
  if ns.BuyTab.SetMode then
    ns.BuyTab.SetMode(view)
  end
  if not frame then
    return
  end
  frame.SearchView:SetValue(view)
  frame.Views:SetValue(view)
  ns.SniperTab.frame:SetShown(view == "offers")
  ns.EndingBidsView.frame:SetShown(view == "bids")
  ns.BuyTab.frame:SetShown(view == "search" or view == "lists")
  if view == "lists" then
    ns.BuyTab.frame.ShowSide("lists")
  end
end

-- The view the screen opens on: the one saved.
function Hub.SavedView()
  return ns.Config.Get("buyView") or "offers"
end

function Hub.Create(parent)
  frame = CreateFrame("Frame", nil, parent)
  Hub.frame = frame
  view = Hub.SavedView()

  -- Search is the game's own function: on its own. Then, apart, Auction Detonator's views.
  frame.SearchView = W.Segmented(frame, 132, {
    { value = "search", label = L["HUB_SEARCH"], tip = L["HUB_SEARCH_TIP"] },
  }, function(value)
    Hub.ShowView(value)
  end)
  ns.Tabs.AnchorTopLeft(frame.SearchView, 4, -3)
  frame.Views = W.Segmented(frame, 132, {
    { value = "offers", label = L["HUB_OFFERS"], tip = L["HUB_OFFERS_TIP"] },
    { value = "lists", label = L["HUB_LISTS"], tip = L["HUB_LISTS_TIP"] },
    { value = "bids", label = L["HUB_BIDS"], tip = L["HUB_BIDS_TIP"] },
  }, function(value)
    Hub.ShowView(value)
  end)
  frame.Views:SetPoint("LEFT", frame.SearchView, "RIGHT", 10, 0)

  local body = CreateFrame("Frame", nil, frame)
  body:SetPoint("TOPLEFT", 0, -38) -- the views switch is 28 high: room under it
  body:SetPoint("BOTTOMRIGHT", 0, 0)
  frame.Body = body

  -- The two screens inside: their first row needs no room for the portrait (the views bar has it).
  ns.Tabs.SuppressInset(true)
  ns.BuyTab.inHub = true
  ns.SniperTab.Create(body)
  ns.BuyTab.Create(body)
  ns.EndingBidsView.Create(body)
  ns.Tabs.SuppressInset(false)
  ns.SniperTab.frame:SetAllPoints(body)
  ns.BuyTab.frame:SetAllPoints(body)
  ns.EndingBidsView.frame:SetAllPoints(body)

  frame:SetScript("OnShow", function()
    Hub.ShowView(view)
  end)
  Hub.ShowView(view)
  return frame
end
