-- AuctionDetonator: the Invest tab: KABOOM Opportunities over the whole auction house.
-- With an empty search it lists every deal of the last scan, best profit first. Each deal has
-- its type: AH (buy, post again), VENDOR (buy, sell to an NPC), DE (buy, disenchant, sell the
-- materials); one item can have all three. The side panel switches the types on and off, and the
-- Sieve (category, quality, level) narrows the list. A search by name (or by a category of the
-- Sieve) asks the auction house and shows the deals first. One-confirm buying, shopping lists.
local _, ns = ...

local BuyTab = {}
ns.BuyTab = BuyTab

local L = ns.L
local W = ns.Widgets
local F = ns.Util.FormatMoney
local Plain = ns.Compat.Plain

-- The variant of a result row (a random bonus or a battle pet): KABOOM rows carry
-- .suffix, browse rows only their item key.
local function RowSuffix(row)
  return row.suffix or ns.Compat.KeyVariant(row.itemKey, row.itemID)
end

local FUZZY_MIN_SCORE = 300 -- close names (typos) from our own catalog
local FUZZY_MAX_ITEMS = 40

local Opps = ns.Opportunities

local frame
local state = {
  results = {},
  resultsMode = "search", -- "search" | "list" | "kaboom"
  query = "",
  detail = nil,           -- { itemKey, itemID, isCommodity, listings, presetQty }
  list = nil,             -- selected list name
  buyingList = false,     -- "Buy next" walks the list
  listCursor = 0,
  kinds = { ah = true, vendor = true, de = true }, -- the deal types shown
  mode = "search",        -- Buy's view: "search" (toolbar, results, lists at the side) or "lists" (three panes)
  searchState = "idle",   -- what the empty results say: idle | searching | done | failed | noah
  resultsAt = nil,        -- time() the results came (the panel's note says how old they are)
  resultsList = nil,      -- the list the "list" results belong to (its live prices)
  picked = nil,           -- the result opened last (outlined when Back comes to the list)
}

local DASH = "\226\128\148" -- an unknown value: never a 0 that was not measured

-- Set below, with the screen: the results' empty card and note, the layout of the view, the Lists panes.
local UpdateEmpty, Layout, RefreshListsView

---------------------------------------------------------------- helpers

local function SetStatus(text, r, g, b)
  frame.Status:SetText(text or "")
  frame.Status:SetTextColor(r or 1, g or 0.82, b or 0)
end

local function KeyInfo(itemKey, itemID)
  if itemKey and ns.AH.GetItemKeyInfo then
    local info = ns.AH.GetItemKeyInfo(itemKey)
    local name = info and Plain(info.itemName)
    if name then
      ns.Search.Remember(itemID, name)
      return name, Plain(info.iconFileID), Plain(info.quality), Plain(info.isCommodity)
    end
  end
  local basics = itemID and ns.Compat.GetItemBasics(itemID)
  if basics then
    return basics.name, basics.icon, basics.quality, nil
  end
  local name, icon, quality = ns.Compat.ItemLook(itemID)
  return name, icon, quality, nil
end

local function RowName(row)
  return (KeyInfo(row.itemKey, row.itemID))
end

local function RowKey(row)
  local key = row.itemKey or {}
  local text = string.format("%d:%d:%d", key.itemID or row.itemID or 0, key.itemLevel or 0, key.itemSuffix or 0)
  local species = ns.Compat.PetSpecies(key)
  return species > 0 and (text .. ":p" .. species) or text
end

---------------------------------------------------------------- results list

local function UpdateHeader()
  local h = frame.ResultsHeader
  h.Extra:SetText(string.upper(L["COL_PROFIT"]))
  h.Tag:SetText(string.upper(L["COL_TYPE"]))
end

-- What a row pays at its price: the types that pay, and the best profit of the types shown.
local function Annotate(row)
  row.profits = Opps.Evaluate(row.itemID, row.minPrice,
    { suffix = ns.Compat.KeyVariant(row.itemKey, row.itemID) })
  row.kind, row.profit = Opps.BestOf(row.profits, state.kinds)
  return row
end

local function ShowResults(rows, mode)
  state.results = rows or {}
  state.resultsMode = mode or "search"
  state.detail = nil
  frame.Detail:Hide()
  frame.Results:Show()
  UpdateHeader()
  frame.Results:SetData(state.results)
  UpdateEmpty()
  Layout()
end

local function UpdateFilterButton()
  local count, path = ns.FilterPanel.Summary(frame.Filters)
  if count > 0 then
    frame.FilterButton:SetText(string.format(L["FILTERS_X"], count))
  else
    frame.FilterButton:SetText(L["FILTERS"])
  end
  frame.FilterButton.path = path
end

local function FinishSearch(text, rows, usedCatalog)
  rows = state.parsed and ns.SearchSyntax.FilterRows(state.parsed, rows) or rows
  local ranked = ns.Search.Rank(text, rows, RowName)
  -- Deals first (best profit), then the rest in the order of the name match.
  for i, row in ipairs(ranked) do
    Annotate(row)
    row.rank = i
  end
  table.sort(ranked, function(a, b)
    if (a.profit ~= nil) ~= (b.profit ~= nil) then
      return a.profit ~= nil
    end
    if a.profit and a.profit ~= b.profit then
      return a.profit > b.profit
    end
    return a.rank < b.rank
  end)
  state.searchState, state.resultsAt = "done", time()
  ShowResults(ranked, "search")
  if #ranked == 0 then
    SetStatus(L["NO_RESULTS"], 1, 0.3, 0.3)
  elseif usedCatalog then
    SetStatus(string.format(L["RESULTS_X_FUZZY"], #ranked))
  else
    SetStatus(string.format(L["RESULTS_X"], #ranked))
  end
  if #ranked > 0 and state.parsed and state.parsed.maxQty then
    frame.Status:SetText(frame.Status:GetText() .. "  " .. string.format(L["SEARCH_MAX_QTY"], state.parsed.maxQty))
  end
end

local ShowKaboom

local function DoSearch()
  state.returnTo = nil -- a new search: Back stays here
  -- "linen cloth/x40/2s": the name, then the parts (Engine/SearchSyntax.lua).
  local raw = frame.SearchBox:GetText() or ""
  local parsed = ns.SearchSyntax.Parse(raw)
  state.parsed = parsed.parts > 0 and parsed or nil
  local text = parsed.name
  ns.SearchSyntax.Remember(raw)
  if frame.Star then
    frame.Star:SetText(ns.SearchSyntax.IsFavorite(raw) and "|cffffd100*|r" or "*")
  end
  frame.SearchBox:ClearFocus()
  frame.Filters:Hide()
  -- No name and no category: the deals of the whole market (from the last scan), sieved here.
  -- Inside the Buy screen, they are in the Offers view.
  if ns.Search.Normalize(text) == "" and not frame.Filters.selected then
    if BuyTab.inHub and ns.BuyHub then
      ns.BuyHub.ShowView("offers")
      return
    end
    ShowKaboom()
    return
  end
  if not ns.ahOpen then
    SetStatus(L["SCAN_NEED_AH"], 1, 0.3, 0.3)
    state.searchState = "noah"
    UpdateEmpty()
    return
  end
  state.query = text
  local query = ns.FilterPanel.GetQuery(frame.Filters)
  query.text = text
  ns.SearchSyntax.ApplyToQuery(parsed, query)
  SetStatus(L["SEARCHING"])
  state.searchState = "searching"
  UpdateEmpty()
  -- A newer search replaces this one: its "no answer" must not cover the newer one's status.
  local token = {}
  state.searchToken = token
  ns.Market.Search(query, function(results)
    if state.searchToken ~= token then
      return
    end
    if not results then
      SetStatus(L["SEARCH_FAILED"], 1, 0.3, 0.3)
      state.searchState = "failed"
      UpdateEmpty()
      return
    end
    -- The game's search only finds names that contain the text. Our own name catalog adds
    -- close names (typos like "Cooper Ore") when they pass the filters.
    local extras = {}
    if ns.Search.Normalize(text) ~= "" and not query.exact then
      local have = {}
      for _, row in ipairs(results) do
        have[row.itemID] = true
      end
      for _, match in ipairs(ns.Search.FindInCatalog(text, FUZZY_MAX_ITEMS, FUZZY_MIN_SCORE)) do
        if not have[match.itemID] and ns.FilterPanel.Matches(frame.Filters, match.itemID) then
          extras[#extras + 1] = match.itemID
        end
      end
    end
    if #extras == 0 then
      FinishSearch(text, results, false)
      return
    end
    ns.Market.SearchItems(extras, function(more)
      if state.searchToken ~= token then
        return
      end
      local merged, seen = {}, {}
      for _, list in ipairs({ results, more or {} }) do
        for _, row in ipairs(list) do
          local key = RowKey(row)
          if not seen[key] then
            seen[key] = true
            merged[#merged + 1] = row
          end
        end
      end
      FinishSearch(text, merged, more and #more > 0)
    end)
  end)
end

function BuyTab.ShowAndSearch(text)
  if BuyTab.inHub and ns.BuyHub then
    ns.BuyHub.ShowView("search")
  end
  ns.Tabs.Show("buy")
  if frame then
    frame.SearchBox:SetText(text or "")
    DoSearch()
  end
end

---------------------------------------------------------------- detail and buying

local function HideConfirm()
  frame.Detail.ConfirmBar:Hide()
end

local function UpdateCommodityTotal()
  local d = frame.Detail
  local detail = state.detail
  if not detail or not detail.isCommodity then
    return
  end
  local qty = tonumber(d.Quantity:GetText()) or 0
  -- TBC and Classic Era: whole stacks, the cheapest first, until there are enough.
  if ns.Compat.IsLegacyAH() then
    local units, stacks, cost = 0, 0, 0
    for _, row in ipairs(detail.listings or {}) do
      if units >= qty then
        break
      end
      if row.stackBuyout and not row.mine then
        units, stacks, cost = units + row.quantity, stacks + 1, cost + row.stackBuyout
      end
    end
    if units < qty then
      d.Estimate:SetText(L["NOT_ENOUGH_ON_SALE"])
    else
      d.Estimate:SetText(string.format(L["ESTIMATE_STACKS"], units, stacks, F(cost)))
    end
    return
  end
  local remaining, total = qty, 0
  for _, row in ipairs(detail.listings or {}) do
    if remaining <= 0 then
      break
    end
    local others = row.bidOnly and 0 or (row.quantity - (row.mineQuantity or 0))
    local take = math.min(remaining, math.max(others, 0))
    total = total + take * row.unitPrice
    remaining = remaining - take
  end
  if remaining > 0 then
    d.Estimate:SetText(L["NOT_ENOUGH_ON_SALE"])
  else
    d.Estimate:SetText(string.format(L["ESTIMATE_X"], F(total)))
  end
end

-- The listings of an item the addon knows is on sale must show: an empty answer (or a search
-- that failed) searches again by itself, up to LIST_TRIES times, RETRY_SECONDS apart.
BuyTab.LIST_TRIES = 3
BuyTab.RETRY_SECONDS = 1.5

-- Does the addon know this item is on sale now? (Seen with units in the last 2 hours, not gone.)
function BuyTab.ExpectOnSale(priceKey)
  local record = ns.DB.GetRecord(priceKey)
  local _, seenAt, quantity = ns.DB.GetLatest(priceKey)
  return quantity ~= nil and quantity > 0 and seenAt ~= nil and time() - seenAt <= 2 * 3600
    and not ns.DB.IsGone(record)
end

local OpenDetail
function OpenDetail(itemKey, itemID, presetQty, attempt)
  state.returnTo = nil -- set again by BuyTab.OpenItem (from Offers or Ending bids)
  presetQty = presetQty or (state.parsed and state.parsed.maxQty)
  local d = frame.Detail
  local name, icon, quality, isCommodity = KeyInfo(itemKey, itemID)
  state.detail = { itemKey = itemKey, itemID = itemID, isCommodity = isCommodity, presetQty = presetQty }
  frame.Results:Hide()
  frame.Filters:Hide()
  d:Show()
  Layout() -- from the Lists view, the item page takes the place of the three panes
  HideConfirm()
  -- The icon's tooltip: a random bonus shows its stats only with a real link (saved, or the
  -- cheapest listing's once the search answers).
  local bonus = itemKey and tonumber(ns.Compat.Plain(itemKey.itemSuffix)) or 0
  d.Icon:SetItem(itemID, bonus ~= 0 and ns.DB.GetVariantLink(itemID, bonus) or nil, icon, quality, nil)
  d.Name:SetText(name)
  d.Name:SetTextColor(W.QualityColor(quality))
  d.Quantity:SetText(tostring(presetQty or 1))
  d.Listings:SetData({})
  d.Estimate:SetText("")
  -- A random bonus ("of the Owl") has its own prices: the plain item mixes every bonus.
  local priceKey = ns.DB.PriceKey(itemID, ns.Compat.KeyVariant(itemKey, itemID))
  -- "7 days": the market's average when the Companion has the item's history (the chart's dashed
  -- line in its 7 days range), else the middle price of what sold in your own scans.
  local median = ns.PriceChart.MarketAverage(priceKey, 7) or ns.DB.GetMedian7d(priceKey)
  local vendor = ns.Compat.GetVendorPrice(itemID)
  d.Info7d:SetText(median and F(median) or "-")
  d.InfoVendor:SetText(vendor and F(vendor) or "-")
  local suggestion, perDay = ns.DB.SuggestedQuantity(priceKey)
  d.InfoSales:SetText(suggestion and string.format(L["INFO_SALES_VALUE"], math.floor(perDay + 0.5), suggestion) or "-")
  d.ShowNow("...", "")
  d.Chart:SetItem(priceKey)
  SetStatus(L["SEARCHING"])
  local detail = state.detail
  ns.ItemSearch.Search(itemKey, isCommodity, function(listings)
    if state.detail ~= detail then
      return
    end
    -- Nothing came, but the item is on sale (or the search failed): search again, never an empty page.
    local tries = attempt or 1
    local empty = not listings or #listings == 0
    if empty and tries < BuyTab.LIST_TRIES and (not listings or BuyTab.ExpectOnSale(priceKey))
      and C_Timer and C_Timer.NewTimer then
      SetStatus(string.format(L["LISTINGS_RETRY"], tries + 1, BuyTab.LIST_TRIES), 1, 0.82, 0)
      local back, note = state.returnTo, state.failNote
      C_Timer.NewTimer(BuyTab.RETRY_SECONDS, function()
        if state.detail == detail and frame.Detail:IsShown() then
          OpenDetail(itemKey, itemID, presetQty, tries + 1)
          state.returnTo, state.failNote = back, note
        end
      end)
      return
    end
    detail.listings = listings or {}
    if isCommodity == nil and listings and listings[1] then
      detail.isCommodity = listings[1].isCommodity
    end
    d.CommodityControls:SetShown(detail.isCommodity == true)
    for _, listing in ipairs(detail.listings) do
      if listing.itemLink then
        d.Icon:SetItem(itemID, listing.itemLink, icon, quality, nil)
        break
      end
    end
    d.Listings:SetData(detail.listings)
    d.Chart:SetListings(detail.listings)
    -- The real price now: the deal (or not) at the cheapest listing from someone else.
    local cheapest = ns.Pricing.CheapestOther(detail.listings)
    if cheapest then
      local onSale = 0
      for _, listing in ipairs(detail.listings) do
        onSale = onSale + (listing.quantity or 0)
      end
      local suffix = ns.Compat.KeyVariant(itemKey, itemID)
      if suffix ~= 0 then
        ns.DB.SetVariantSeen(itemID, suffix, cheapest, onSale, time())
      else
        ns.DB.SetSeen(itemID, cheapest, onSale, time())
      end
      local profits = Opps.Evaluate(itemID, cheapest, suffix ~= 0 and { suffix = suffix } or nil)
      local kind, profit = Opps.BestOf(profits, state.kinds)
      d.ShowNow(F(cheapest), kind and ("|cff40ff40+" .. F(profit) .. "|r  " .. Opps.TagText(profits, state.kinds))
        or ("|cffaaaaaa" .. L["INFO_NO_DEAL"] .. "|r"))
      -- Only this bonus's row: "of the Monkey" keeps its own price next to "of the Owl".
      for _, row in ipairs(state.results) do
        if row.itemID == itemID and RowSuffix(row) == suffix then
          row.minPrice, row.profits, row.kind, row.profit = cheapest, profits, kind, profit
        end
      end
    elseif listings and #listings > 0 then
      -- Only your own auctions are left: the item is still on sale, just not from someone else.
      d.ShowGone(L["DEAL_ONLY_MINE"])
    elseif listings then
      -- Nothing on sale: the deal is gone (bought, expired). It leaves KABOOM now.
      ns.DB.MarkGone(priceKey)
      if state.resultsMode == "kaboom" then
        local suffix = ns.Compat.KeyVariant(itemKey, itemID)
        for i = #state.results, 1, -1 do
          if state.results[i].itemID == itemID and RowSuffix(state.results[i]) == suffix then
            table.remove(state.results, i)
          end
        end
      end
      d.ShowGone(L["DEAL_GONE"])
    else
      d.ShowNow("-", "")
    end
    d.Chart:SetItem(priceKey)
    UpdateCommodityTotal()
    -- A purchase that failed searched again: its reason stays in sight, with what is on sale now.
    local note = state.failNote
    state.failNote = nil
    local function Final(text, r, g, b)
      if note then
        SetStatus(note .. "  " .. text, 1, 0.3, 0.3)
      else
        SetStatus(text, r, g, b)
      end
    end
    if listings and not cheapest then
      Final(#listings > 0 and L["DEAL_ONLY_MINE"] or L["DEAL_GONE"], 1, 0.82, 0)
      return
    end
    local found = listings and string.format(L["LISTINGS_X"], #detail.listings) or L["SEARCH_FAILED"]
    if listings and detail.isCommodity and ns.Compat.IsLegacyAH() then
      found = found .. " " .. L["BUY_STACK_HINT"]
    end
    Final(found)
    BuyTab.OfferNext(detail)
  end)
end

-- The page of one item (from Buy's Offers or Ending bids view). returnTo: the view Back goes to.
function BuyTab.OpenItem(itemKey, itemID, returnTo)
  if not frame then
    return
  end
  OpenDetail(itemKey or ns.Compat.MakeItemKey(itemID), itemID)
  state.returnTo = returnTo
end

-- opts (fast buy): { autoConfirm = true, maxTotal = copper } buys without the confirm bar when
-- the real total fits (if the game wants a key press, the bar shows after all).
local function BuyCommodity(opts)
  local detail = state.detail
  if not detail then
    return
  end
  local qty = tonumber(frame.Detail.Quantity:GetText()) or 0
  local expected = ns.Pricing.CheapestOther(detail.listings)
  if ns.Buy.StartCommodity(detail.itemID, qty, expected, opts) then
    SetStatus(L["GETTING_PRICE"])
  elseif not ns.Buy.IsWaiting() then -- waiting: the BuyWaiting event already says "a moment"
    SetStatus(L["BUY_FAILED"], 1, 0.3, 0.3)
  end
end

local function BuyListing(listing)
  local detail = state.detail
  if not detail or listing.mine then
    return
  end
  state.nextTries, state.nextBuy = 0, nil -- your own pick: the next-one count starts again
  -- Fast buy on (the Sniper's box): this click buys at once, no confirm bar. It MUST run from the
  -- click (hardware event): it does.
  local fast = ns.SniperTab.IsFastBuy and ns.SniperTab.IsFastBuy()
  if listing.isCommodity and listing.stackBuyout then
    -- TBC and Classic Era: this stack, whole, at its own price.
    if ns.Buy.PrepareItem(detail.itemID, listing.auctionID, listing.stackBuyout, fast and "fast" or nil,
      listing.quantity) then
      if fast and ns.Buy.Confirm() then
        HideConfirm()
        SetStatus(L["BUYING"])
      end
    elseif not ns.Buy.IsWaiting() then
      SetStatus(L["BUY_FAILED"], 1, 0.3, 0.3)
    end
  elseif listing.isCommodity then
    local units = listing.quantity - (listing.mineQuantity or 0)
    frame.Detail.Quantity:SetText(tostring(units))
    UpdateCommodityTotal()
    -- Never more than this row's price for each unit (the cheaper rows come first).
    BuyCommodity(fast and { autoConfirm = true, maxTotal = units * listing.unitPrice, source = "fast" } or nil)
  elseif ns.Buy.PrepareItem(detail.itemID, listing.auctionID, listing.buyout, fast and "fast" or nil) then
    if fast and ns.Buy.Confirm() then
      HideConfirm()
      SetStatus(L["BUYING"])
    end
  elseif not ns.Buy.IsWaiting() then
    SetStatus(L["BUY_FAILED"], 1, 0.3, 0.3)
  end
end

-- A purchase that did not go through (someone was faster, no answer, the busy auction house): the
-- page searched again, and the next listing at the price you accepted (or less) is ready, so your
-- next key press (Enter or Confirm) buys it (05/11/2026). The game takes a purchase only from a key
-- press of yours: it never buys by itself. NEXT_TRIES times in a row at most.
BuyTab.NEXT_TRIES = 3

function BuyTab.OfferNext(detail)
  local next = state.nextBuy
  if not next or next.itemID ~= detail.itemID then
    return
  end
  state.nextBuy = nil
  if ns.Buy.GetPending() then
    return
  end
  -- The reason stays in sight, before what is ready now.
  local function Say(text, r, g, b)
    SetStatus(next.note and (next.note .. "  " .. text) or text, r, g, b)
  end
  if detail.isCommodity and not ns.Compat.IsLegacyAH() then
    local units = 0
    for _, listing in ipairs(detail.listings or {}) do
      if not listing.mine and not listing.bidOnly and (listing.unitPrice or math.huge) <= next.price then
        units = units + (listing.quantity or 0) - (listing.mineQuantity or 0)
      end
    end
    local qty = math.min(next.quantity or 1, units)
    if qty <= 0 then
      Say(string.format(L["BUY_NEXT_NONE"], F(next.price)), 1, 0.3, 0.3)
      return
    end
    frame.Detail.Quantity:SetText(tostring(qty))
    UpdateCommodityTotal()
    state.nextTries = next.tries
    ns.Buy.StartCommodity(detail.itemID, qty, next.price, { maxTotal = qty * next.price, strict = true })
    state.nextNote = (next.note and (next.note .. "  ") or "") .. string.format(L["BUY_NEXT_READY"], F(next.price))
    return
  end
  for _, listing in ipairs(detail.listings or {}) do
    local each = listing.unitPrice or listing.buyout
    if not listing.mine and not listing.bidOnly and listing.auctionID and listing.buyout and each
      and each <= next.price then
      state.nextTries = next.tries
      if ns.Buy.PrepareItem(detail.itemID, listing.auctionID, listing.stackBuyout or listing.buyout, "next",
        listing.stackBuyout and listing.quantity or nil) then
        Say(string.format(L["BUY_NEXT_READY"], F(each)), 1, 0.82, 0)
      end
      return
    end
  end
  Say(string.format(L["BUY_NEXT_NONE"], F(next.price)), 1, 0.3, 0.3)
end

-- Bid on one listing: the smallest bid the server takes now (you can type more).
local function BidListing(listing)
  local detail = state.detail
  if not (detail and listing.nextBid) or listing.mine then
    return
  end
  local name = KeyInfo(detail.itemKey, detail.itemID)
  ns.Dialogs.AskMoney(string.format(L["BID_PROMPT"], name, F(listing.nextBid)), listing.nextBid, function(amount)
    amount = amount or listing.nextBid
    if amount < listing.nextBid then
      SetStatus(string.format(L["BID_TOO_LOW"], F(listing.nextBid)), 1, 0.3, 0.3)
      return
    end
    ns.Buy.PrepareBid(detail.itemID, listing.auctionID, amount, listing.quantity)
  end)
end

local function ShowQuote(job)
  local bar = frame.Detail.ConfirmBar
  if job.kind == "bid" then
    bar.Text:SetText(string.format(L["CONFIRM_BID_X"], F(job.total)))
    bar.Warning:SetText("")
    bar:Show()
    SetStatus("")
    return
  end
  bar.Text:SetText(string.format(L["CONFIRM_BUY_X"], job.quantity, F(job.total), F(job.unitPrice or 0)))
  bar.Warning:SetText(job.priceJumped and L["PRICE_WENT_UP"] or "")
  bar:Show()
  SetStatus("")
end

---------------------------------------------------------------- KABOOM and lists

local function SieveAccepts(itemID)
  local panel = frame.Filters
  local count = ns.FilterPanel.Summary(panel)
  return count == 0 or ns.FilterPanel.Matches(panel, itemID)
end

function ShowKaboom()
  local ranked, counts = Opps.Ranked(state.kinds, SieveAccepts)
  local rows = {}
  for _, opp in ipairs(ranked) do
    rows[#rows + 1] = {
      itemKey = ns.Compat.VariantItemKey(opp.itemID, opp.suffix, opp.level),
      itemID = opp.itemID,
      suffix = opp.suffix,
      minPrice = opp.buy,
      totalQuantity = opp.quantity,
      profit = opp.profit,
      profits = opp.profits,
      kind = opp.kind,
    }
  end
  state.resultsAt = ns.GetMarketDB().lastScan -- the deals are as old as the last scan
  ShowResults(rows, "kaboom")
  local panel = frame.KaboomPanel
  for _, kind in ipairs(Opps.KINDS) do
    panel.Kinds[kind].Count:SetText(tostring(counts[kind]))
  end
  local last = ns.GetMarketDB().lastScan
  panel.LastScan:SetText(last and string.format(L["KABOOM_LAST_SCAN"], ns.Util.FormatAge(time() - last))
    or L["KABOOM_NO_SCAN"])
  SetStatus(#rows > 0 and string.format(L["KABOOM_X"], #rows) or L["KABOOM_NONE"])
end
BuyTab.ShowKaboom = ShowKaboom

-- "Scan AH": the Sniper's rounds hold the auction house, so a scan stops them first (no need to
-- go to the Sniper tab and press Stop). An empty search box means "the whole market": the deals
-- of the scans, never the last search's results.
function BuyTab.ScanAH()
  if ns.Sniper and ns.Sniper.IsRunning() then
    ns.Sniper.Stop()
    ns.Print(L["SNIPER_STOPPED_FOR_SCAN"])
  end
  local text = frame and frame.SearchBox and frame.SearchBox:GetText() or ""
  if frame and ns.Search.Normalize(text) == "" and not (frame.Filters and frame.Filters.selected) then
    state.query = nil
    ShowKaboom()
  end
  return ns.Market.StartSummary(true)
end

local function RefreshListPanel()
  local panel = frame.ListsPanel
  local names = ns.Lists.Names()
  local options = {}
  for _, name in ipairs(names) do
    options[#options + 1] = { value = name, label = name }
  end
  if #options == 0 then
    options[1] = { value = false, label = L["NO_LISTS"] }
  end
  panel.Picker:SetOptions(options, true)
  state.list = panel.Picker:GetValue() or nil
  local list = state.list and ns.Lists.Get(state.list)
  panel.Items:SetData(list and list.items or {}, true)
  panel.Search:SetEnabled(list ~= nil and #list.items > 0)
  panel.BuyNext:SetEnabled(list ~= nil and #list.items > 0)
  RefreshListsView()
end

-- Puts an item in a list picked from a menu: your lists, then "New list...". (It needed a list
-- picked in the Lists panel first, else a red "Pick a list first".)
local function AddToListMenu(owner, itemID, qty)
  local function Added(name)
    SetStatus(string.format(L["ADDED_TO_LIST"], name), 0.2, 1, 0.2)
    frame.ListsPanel.Picker:SetValue(name)
    RefreshListPanel()
  end
  local items = {}
  for _, name in ipairs(ns.Lists.Names()) do
    items[#items + 1] = { label = name, onClick = function()
      ns.Lists.Add(name, itemID, qty)
      Added(name)
    end }
  end
  items[#items + 1] = { label = L["SNIPER_LIST_NEW"], onClick = function()
    ns.Dialogs.Ask(L["LIST_NEW_PROMPT"], function(name)
      name = name and name:gsub("^%s+", ""):gsub("%s+$", "")
      if ns.Lists.Create(name) then
        RefreshListPanel()
        ns.Lists.Add(name, itemID, qty)
        Added(name)
      end
    end)
  end }
  return W.PopupMenu(owner, items)
end

local function SearchList()
  local list = state.list and ns.Lists.Get(state.list)
  if not frame then
    return
  end
  if not list or #list.items == 0 or not ns.ahOpen then
    return
  end
  local ids = {}
  for _, entry in ipairs(list.items) do
    ids[#ids + 1] = entry.id
  end
  SetStatus(L["SEARCHING"])
  local token = {}
  state.searchToken = token
  local name = state.list
  state.listSearching = name -- the Lists view says "Searching..." over this list's prices
  RefreshListsView()
  ns.Market.SearchItems(ids, function(results)
    if state.searchToken ~= token then
      return -- a newer search took its place
    end
    state.listSearching = nil
    if not results then
      SetStatus(L["SEARCH_FAILED"], 1, 0.3, 0.3)
      RefreshListsView()
      return
    end
    SetStatus(string.format(L["RESULTS_X"], #results))
    -- These prices belong to this list: the Lists view shows them as its live market prices.
    state.resultsList, state.resultsAt, state.searchState = name, time(), "done"
    ShowResults(results, "list")
    RefreshListsView()
  end)
end

BuyTab.SearchList = SearchList

-- "Search in Buy" of the Goblin Lists window: the list in the Lists panel, its items searched.
function BuyTab.UseList(name)
  if not (frame and name and ns.Lists.Get(name)) then
    return
  end
  if BuyTab.inHub and ns.BuyHub then
    ns.BuyHub.ShowView("lists")
  end
  frame.ShowSide("lists")
  frame.ListsPanel.Picker:SetValue(name)
  RefreshListPanel()
  SearchList()
end

local function BuyNextFromList()
  local list = state.list and ns.Lists.Get(state.list)
  if not list or #list.items == 0 then
    state.buyingList = false
    return
  end
  state.listCursor = state.listCursor % #list.items + 1
  local entry = list.items[state.listCursor]
  state.buyingList = true
  OpenDetail(ns.Compat.MakeItemKey(entry.id), entry.id, entry.qty)
end

BuyTab.AddToListMenu = AddToListMenu -- the Sniper's Quick buy panel too

-- The list actions (the "..." menu, a right-click on a list, the Lists view's buttons).
local function PickName(name)
  RefreshListPanel()
  frame.ListsPanel.Picker:SetValue(name)
  RefreshListPanel()
end

local function NewList()
  ns.Dialogs.Ask(L["LIST_NEW_PROMPT"], function(name)
    if ns.Lists.Create(name) then
      PickName((name:gsub("^%s+", ""):gsub("%s+$", "")))
    end
  end)
end

local function DeleteList()
  if state.list then
    ns.Dialogs.Confirm(string.format(L["LIST_DELETE_PROMPT"], state.list), function()
      ns.Lists.Delete(state.list)
      RefreshListPanel()
    end)
  end
end

local function RenameList()
  local old = state.list
  if not old then
    return
  end
  ns.Dialogs.Ask(string.format(L["LIST_RENAME_PROMPT"], old), function(text)
    local name = (text or ""):gsub("^%s+", ""):gsub("%s+$", "")
    local ok, why = ns.Lists.Rename(old, name)
    if ok then
      if state.resultsList == old then
        state.resultsList = name -- its live prices follow the new name
      end
      PickName(name)
    else
      SetStatus(L[why or "LIST_NAME_BAD"], 1, 0.3, 0.3)
    end
  end)
end

local function ExportList()
  local text = state.list and ns.Lists.Export(state.list)
  if text then
    ns.Dialogs.ShowText(L["LIST_EXPORT_TITLE"], L["LIST_EXPORT_HINT"], text)
  end
end

local function ImportList()
  ns.Dialogs.ShowText(L["LIST_IMPORT_TITLE"], L["LIST_IMPORT_HINT"], "", L["IMPORT"], function(text)
    local name, err, skipped = ns.Lists.Import(text)
    if name then
      PickName(name)
      if (skipped or 0) > 0 then -- an Auctionator list: names we do not know yet stayed out
        ns.Print(string.format(L["LIST_IMPORT_SKIPPED"], skipped))
      end
    else
      ns.Print(L[err] or tostring(err))
    end
  end)
end

local function ListMenuItems()
  return {
    { label = L["LIST_NEW"], onClick = NewList },
    { label = L["LIST_DELETE"], onClick = DeleteList },
    { label = L["EXPORT"], onClick = ExportList },
    { label = L["IMPORT"], onClick = ImportList },
    { label = L["LIST_RENAME"], onClick = RenameList },
  }
end

---------------------------------------------------------------- building
-- The 31/10/2026 design: a toolbar panel (the search box, Filters, Scan AH, Search), the "Market
-- results" panel (a raised column header, 24 px rows) and your shopping lists at the side. The Lists
-- view has three panes of its own: your lists, the items of the picked one, and what you can do with it.

local TOOLBAR_HEIGHT = 44
local SIDE_WIDTH = 250
local GAP = 8
local LISTS_PANE, SETTINGS_PANE = 196, 214 -- the Lists view: the middle pane takes the rest

local listPrices -- the live prices of the picked list (its last "Search list"), or nil

-- A rounded panel (the Sniper's look).
local function Panel(parent)
  local panel = CreateFrame("Frame", nil, parent)
  W.Skin(panel, W.COLORS.panel, W.COLORS.border, true)
  return panel
end

-- The column titles of a list, on a raised strip y px under the panel's top. The titles go on the
-- returned frame (Title), left to right: W.AutoColumns finds them in that order. The strip belongs to
-- the titles: it hides with them (over the item page).
local function ColumnHeader(panel, y)
  local C = W.COLORS
  local header = CreateFrame("Frame", nil, panel)
  header:SetPoint("TOPLEFT", 8, y - 3)
  header:SetPoint("RIGHT", -20, 0)
  header:SetHeight(16)
  local strip = header:CreateTexture(nil, "BACKGROUND", nil, -5)
  strip:SetPoint("TOPLEFT", panel, "TOPLEFT", 6, y)
  strip:SetPoint("TOPRIGHT", panel, "TOPRIGHT", -6, y)
  strip:SetHeight(22)
  strip:SetColorTexture(C.raised[1], C.raised[2], C.raised[3], 1)
  header.Strip = strip
  return header
end

-- One column title (small capitals); tip: what the column means, on the mouse.
local function Title(header, text, tip)
  local title = W.Caption(header, text)
  title:SetPoint("LEFT", 0, 0)
  if tip then
    local hover = CreateFrame("Frame", nil, header)
    hover:SetAllPoints(title)
    hover:EnableMouse(true)
    W.Tooltip(hover, text, tip)
  end
  return title
end

-- The picked row: a soft orange fill and a thin orange outline (the Sniper's), never blinking.
local function AddPickedLook(row)
  local C = W.COLORS
  local sel = C.rowSelected
  row.Picked = row:CreateTexture(nil, "BACKGROUND")
  row.Picked:SetAllPoints()
  row.Picked:SetColorTexture(sel[1], sel[2], sel[3], sel[4])
  row.PickedEdges = {}
  for _, edge in ipairs({ { "TOPLEFT", "TOPRIGHT" }, { "BOTTOMLEFT", "BOTTOMRIGHT" }, { "TOPLEFT", "BOTTOMLEFT" },
    { "TOPRIGHT", "BOTTOMRIGHT" } }) do
    local line = row:CreateTexture(nil, "OVERLAY")
    line:SetPoint(edge[1])
    line:SetPoint(edge[2])
    if edge[2] == "BOTTOMLEFT" or edge[1] == "TOPRIGHT" then
      line:SetWidth(1)
    else
      line:SetHeight(1)
    end
    line:SetColorTexture(C.accent[1], C.accent[2], C.accent[3], 0.85)
    row.PickedEdges[#row.PickedEdges + 1] = line
  end
  function row:SetPicked(on)
    self.Picked:SetShown(on)
    for _, line in ipairs(self.PickedEdges) do
      line:SetShown(on)
    end
  end
  row:SetPicked(false)
end

local function Muted(text)
  return W.Hex(W.COLORS.muted) .. text .. "|r"
end

-- The panel's note: how many results and how old they are (a search: when it answered; the deals:
-- the last scan). Nothing when nothing was asked yet.
local function UpdateResultsNote()
  local count = #state.results
  local note = ""
  if state.resultsAt and (count > 0 or state.searchState == "done") then
    note = string.format(L["BUY_RESULTS_NOTE"], count, ns.Util.FormatAge(time() - state.resultsAt))
  end
  local title = state.resultsMode == "list" and state.resultsList or L["BUY_RESULTS_TITLE"]
  frame.Main:SetTitle(title, note)
end

-- No results: why (nothing asked yet, searching, no answer, nothing found, the auction house is
-- closed) and what to do, in a card in the middle of the panel.
UpdateEmpty = function()
  local box = frame.Empty
  UpdateResultsNote()
  if not frame.Results:IsShown() or #state.results > 0 then
    box:Hide()
    return
  end
  local s = state.searchState
  if state.resultsMode == "kaboom" then
    box:Set(L["BUY_EMPTY_DEALS"], L["KABOOM_NONE"], L["KABOOM_SCAN"], function()
      BuyTab.ScanAH()
    end)
  elseif state.resultsMode == "list" then
    box:Set(L["BUY_EMPTY_LIST"], L["BUY_EMPTY_LIST_BODY"])
  elseif s == "searching" then
    box:Set(L["SEARCHING"], L["BUY_EMPTY_SEARCHING_BODY"])
  elseif s == "noah" then
    box:Set(L["SNIPER_EMPTY_CLOSED"], L["SCAN_NEED_AH"])
  elseif s == "failed" then
    box:Set(L["BUY_EMPTY_FAILED"], L["SEARCH_FAILED"], L["SEARCH"], DoSearch)
  elseif s == "done" then
    -- Filters on: one click clears them (and searches the name again, when there is one).
    local filtered = ns.FilterPanel.Summary(frame.Filters) > 0
    box:Set(L["BUY_EMPTY_NONE"], L["NO_RESULTS"], filtered and L["BUY_CLEAR_FILTERS"] or nil, function()
      ns.FilterPanel.Reset(frame.Filters)
      UpdateFilterButton()
      if ns.Search.Normalize(frame.SearchBox:GetText() or "") ~= "" then
        DoSearch()
      else
        UpdateEmpty()
      end
    end)
  else
    box:Set(L["BUY_EMPTY_IDLE"], L["BUY_EMPTY_IDLE_BODY"])
  end
  box:Show()
end

-- The Search view: the toolbar, the results (or an item's page) and the lists at the side. The Lists
-- view: its three panes; an item's page opened there (a list item, Buy next) takes their place,
-- with the lists at the side, until Back.
Layout = function()
  local lists = state.mode == "lists"
  local panes = lists and not frame.Detail:IsShown()
  frame.ListsView:SetShown(panes)
  frame.Toolbar:SetShown(not lists)
  frame.Main:SetShown(not panes)
  frame.Side:SetShown(not panes)
  if lists then
    frame.Filters:Hide()
    frame.Main:SetPoint("TOPLEFT", frame, "TOPLEFT", 0, 0)
    frame.Side:SetPoint("TOPRIGHT", frame, "TOPRIGHT", 0, 0)
  else
    frame.Main:SetPoint("TOPLEFT", frame.Toolbar, "BOTTOMLEFT", 0, -GAP)
    frame.Side:SetPoint("TOPRIGHT", frame.Toolbar, "BOTTOMRIGHT", 0, -GAP)
  end
  -- The panel's title is the results' (the item page has its own name line).
  local results = frame.Results:IsShown()
  frame.Main.Title:SetShown(results)
  frame.Main.Note:SetShown(results)
  frame.Main.TitleLine:SetShown(results)
  if not results then
    frame.Empty:Hide()
  end
end

-- Buy's view (BuyHub): "lists" shows the three panes, anything else the search.
function BuyTab.SetMode(view)
  state.mode = view == "lists" and "lists" or "search"
  if frame then
    Layout()
  end
end

-- The searches you saved with a name: a short list under its button. A click runs one; each has
-- Rename and x. "Save this search" asks a name for what is in the box.
local function BuildSavedPanel(parent, button, box)
  local C = W.COLORS
  local panel = CreateFrame("Frame", nil, parent)
  panel.adetoMenu = true -- the controller stays inside it while it is open (UI/Gamepad.lua)
  panel:SetSize(340, 8 * 22 + 76)
  panel:SetPoint("TOPRIGHT", button, "BOTTOMRIGHT", 0, -4)
  panel:SetFrameStrata("DIALOG")
  panel:EnableMouse(true)
  W.Skin(panel, C.raised, C.buttonBorderHover, true)
  panel:Hide()
  panel.Title = W.Caption(panel, L["SEARCH_SAVED"])
  panel.Title:SetPoint("TOPLEFT", 10, -10)
  panel.Close = W.LinkButton(panel, L["ALERT_RESULTS_CLOSE"], function()
    panel:Hide()
  end)
  panel.Close:SetPoint("TOPRIGHT", -6, -5)
  panel.Status = W.Text(panel, "GameFontHighlightSmall", "")
  panel.Status:SetPoint("BOTTOMLEFT", 10, 10)
  panel.Status:SetPoint("RIGHT", -10, 0)
  W.OneLine(panel.Status)
  local function SetNote(text, color)
    color = color or C.negative
    panel.Status:SetText(text or "")
    panel.Status:SetTextColor(color[1], color[2], color[3])
  end
  local function Refresh()
    local saved = ns.SearchSyntax.Saved()
    panel.List:SetData(saved, true)
    panel.Empty:SetShown(#saved == 0)
    local text = (box:GetText() or ""):gsub("^%s+", ""):gsub("%s+$", "")
    panel.SaveButton:SetEnabled(text ~= "")
  end
  panel.Refresh = Refresh
  panel.SaveButton = W.Button(panel, L["SEARCH_SAVE_THIS"], 150, 22, function()
    local text = box:GetText() or ""
    ns.Dialogs.Ask(string.format(L["SEARCH_SAVE_PROMPT"], text), function(name)
      local ok, why = ns.SearchSyntax.Save(name, text)
      if ok then
        SetNote(string.format(L["SEARCH_SAVED_DONE"], ns.SearchSyntax.FindSaved(name).name), C.profit)
      else
        SetNote(L[why or "SEARCH_SAVED_BAD"])
      end
      Refresh()
    end)
    if ns.Dialogs.askFrame then
      ns.Dialogs.askFrame.Box:SetText(ns.SearchSyntax.Parse(text).name or "")
    end
  end)
  panel.SaveButton.style = "primary"
  panel.SaveButton:SetPoint("TOPLEFT", panel.Title, "BOTTOMLEFT", -2, -8)
  W.Tooltip(panel.SaveButton, L["SEARCH_SAVE_THIS"], L["SEARCH_SAVE_TIP"])
  panel.List = W.ScrollList(panel, 22, 8, function(row)
    row.Delete = W.Button(row, "x", 22, 18, function(self)
      local data = self:GetParent().data
      if data then
        ns.Dialogs.Confirm(string.format(L["SEARCH_SAVED_DELETE_PROMPT"], data.name), function()
          ns.SearchSyntax.DeleteSaved(data.name)
          SetNote("")
          Refresh()
        end)
      end
    end)
    row.Delete:SetPoint("RIGHT", -2, 0)
    W.Tooltip(row.Delete, L["LIST_DELETE"], L["SEARCH_SAVED_DELETE_TIP"])
    row.Rename = W.Button(row, L["LIST_RENAME"], 66, 18, function(self)
      local data = self:GetParent().data
      if not data then
        return
      end
      local old = data.name
      ns.Dialogs.Ask(string.format(L["SEARCH_SAVED_RENAME_PROMPT"], old), function(name)
        local ok, why = ns.SearchSyntax.RenameSaved(old, name)
        SetNote(ok and "" or L[why or "SEARCH_SAVED_BAD"])
        Refresh()
      end)
      if ns.Dialogs.askFrame then
        ns.Dialogs.askFrame.Box:SetText(old)
      end
    end)
    row.Rename:SetPoint("RIGHT", row.Delete, "LEFT", -4, 0)
    row.Name = W.Text(row, "GameFontHighlightSmall")
    row.Name:SetPoint("LEFT", 4, 0)
    row.Name:SetPoint("RIGHT", row.Rename, "LEFT", -6, 0)
    row.Name:SetJustifyH("LEFT")
    row.Name:SetWordWrap(false)
    -- A click runs the search.
    row:SetScript("OnClick", function(self)
      if self.data then
        panel:Hide()
        box:SetText(self.data.text)
        DoSearch()
      end
    end)
    row:SetScript("OnEnter", function(self)
      if self.data then
        GameTooltip:SetOwner(self, "ANCHOR_RIGHT")
        GameTooltip:AddLine(self.data.name, 1, 1, 1)
        GameTooltip:AddLine(self.data.text, C.muted[1], C.muted[2], C.muted[3], true)
        GameTooltip:Show()
      end
    end)
    row:SetScript("OnLeave", function()
      GameTooltip:Hide()
    end)
  end, function(row, data)
    row.Name:SetText(tostring(data.name) .. "  " .. W.Hex(C.muted) .. tostring(data.text) .. "|r")
  end)
  panel.List:SetPoint("TOPLEFT", panel.SaveButton, "BOTTOMLEFT", 2, -6)
  panel.List:SetPoint("BOTTOMRIGHT", panel, "BOTTOMRIGHT", -4, 28)
  panel.Empty = W.Text(panel, "GameFontHighlightSmall", L["SEARCH_SAVED_EMPTY"], "CENTER")
  panel.Empty:SetPoint("TOPLEFT", panel.List, "TOPLEFT", 4, -10)
  panel.Empty:SetPoint("RIGHT", panel, "RIGHT", -10, 0)
  panel.Empty:SetWordWrap(true)
  panel.Empty:SetTextColor(C.muted[1], C.muted[2], C.muted[3])
  panel:SetScript("OnShow", function()
    SetNote("")
    Refresh()
  end)
  return panel
end

local function BuildHeader(parent)
  local bar = Panel(parent)
  bar:SetPoint("TOPLEFT", 0, 0)
  bar:SetPoint("TOPRIGHT", 0, 0)
  bar:SetHeight(TOOLBAR_HEIGHT)
  parent.Toolbar = bar
  local box = CreateFrame("EditBox", nil, bar, "SearchBoxTemplate")

  -- Right to left: Search (the screen's main action: orange), Scan AH, Filters; the box takes the rest.
  local go = W.Button(bar, L["SEARCH"], 96, 28, DoSearch)
  go.style = "primary"
  go:SetPoint("RIGHT", -10, 0)
  parent.SearchButton = go
  parent.ScanButton = W.Button(bar, L["KABOOM_SCAN_SHORT"], 96, 28, function()
    BuyTab.ScanAH()
  end)
  parent.ScanButton:SetPoint("RIGHT", go, "LEFT", -6, 0)
  -- How old the last scan is, on the mouse (the real one, or "no scan yet").
  W.Tooltip(parent.ScanButton, L["KABOOM_SCAN"], function()
    local last = ns.GetMarketDB().lastScan
    return L["KABOOM_SCAN_TIP"] .. "\n\n" .. (last and string.format(L["KABOOM_LAST_SCAN"],
      ns.Util.FormatAge(time() - last)) or L["KABOOM_NO_SCAN"])
  end)
  parent.FilterButton = W.Button(bar, L["FILTERS"], 90, 28, function()
    parent.Filters:SetShown(not parent.Filters:IsShown())
  end)
  parent.FilterButton:SetPoint("RIGHT", parent.ScanButton, "LEFT", -6, 0)
  W.Tooltip(parent.FilterButton, L["FILTERS"], function()
    return parent.FilterButton.path or L["FILTERS_TIP"]
  end)

  -- Favorite searches (the star) and the recent ones, next to the box.
  parent.History = W.Button(bar, "v", 26, 28, function(self)
    local items = {}
    for _, text in ipairs(ns.SearchSyntax.Favorites()) do
      items[#items + 1] = { label = "|cffffd100*|r " .. text, onClick = function()
        box:SetText(text)
        DoSearch()
      end }
    end
    for i, text in ipairs(ns.SearchSyntax.Recent()) do
      if i <= 10 then
        items[#items + 1] = { label = text, onClick = function()
          box:SetText(text)
          DoSearch()
        end }
      end
    end
    if #items > 0 then
      W.PopupMenu(self, items)
    end
  end)
  parent.History:SetPoint("RIGHT", parent.FilterButton, "LEFT", -12, 0)
  W.Tooltip(parent.History, L["SEARCH_HISTORY"], L["SEARCH_HISTORY_TIP"])
  parent.Star = W.Button(bar, "*", 26, 28, function(self)
    local on = ns.SearchSyntax.ToggleFavorite(box:GetText())
    self:SetText(on and "|cffffd100*|r" or "*")
  end)
  parent.Star:SetPoint("RIGHT", parent.History, "LEFT", -4, 0)
  W.Tooltip(parent.Star, L["SEARCH_FAVORITE"], L["SEARCH_FAVORITE_TIP"])
  -- Searches saved with a name of yours (a short list: pick, rename, delete).
  parent.SavedButton = W.Button(bar, L["SEARCH_SAVED"], 70, 28, function()
    parent.SavedPanel:SetShown(not parent.SavedPanel:IsShown())
  end)
  parent.SavedButton:SetPoint("RIGHT", parent.Star, "LEFT", -4, 0)
  W.Tooltip(parent.SavedButton, L["SEARCH_SAVED"], L["SEARCH_SAVED_TIP"])
  parent.SavedPanel = BuildSavedPanel(parent, parent.SavedButton, box)

  box:SetHeight(26)
  box:SetPoint("LEFT", 18, 0) -- the box's outline starts 5 px left of its text
  box:SetPoint("RIGHT", parent.SavedButton, "LEFT", -8, 0)
  box:SetAutoFocus(false)
  box:SetScript("OnEnterPressed", DoSearch)
  parent.SearchBox = box
  W.Tooltip(box, L["SEARCH_SYNTAX_TITLE"], L["SEARCH_SYNTAX_TIP"])
end

local function BuildResults(main)
  local C = W.COLORS
  W.PanelTitle(main, L["BUY_RESULTS_TITLE"], "")
  local header = ColumnHeader(main, -(W.PANEL_TOP + 4))
  Title(header, L["COL_ITEM"])
  Title(header, L["COL_PRICE"], L["BUY_COL_PRICE_TIP"])
  Title(header, L["COL_AVAILABLE"])
  Title(header, L["COL_7D"], L["BUY_COL_7D_TIP"])
  Title(header, L["COL_VS_HOUR"], L["BUY_COL_VS_HOUR_TIP"])
  header.Extra = Title(header, L["COL_PROFIT"])
  header.Tag = Title(header, L["COL_TYPE"], L["SNIPER_COL_TYPE_TIP"])
  frame.ResultsHeader = header

  local list = W.ScrollList(main, 24, 16, function(row)
    AddPickedLook(row)
    row.Icon = row:CreateTexture(nil, "ARTWORK")
    row.Icon:SetSize(20, 20)
    row.Icon:SetPoint("LEFT", 2, 0)
    row.Name = W.ItemText(row, "GameFontHighlightSmall")
    row.Name:SetPoint("LEFT", row.Icon, "RIGHT", 6, 0)
    row.Name:SetWidth(200)
    row.Name:SetWordWrap(false)
    for _, key in ipairs({ "Price", "Qty", "Value", "Hour", "Extra" }) do
      row[key] = W.Text(row, "GameFontHighlightSmall")
      row[key]:SetPoint("LEFT", 240, 0)
    end
    row.Tag = W.Text(row, "GameFontNormalSmall")
    row.Tag:SetPoint("LEFT", 470, 0)
    -- A click opens the item's page (its chart, every listing, bids): never a purchase.
    row:SetScript("OnClick", function(self, mouse)
      if not self.data then
        return
      end
      if mouse == "RightButton" then
        AddToListMenu(self, self.data.itemID, 1)
        return
      end
      state.buyingList = false
      state.picked = RowKey(self.data)
      OpenDetail(self.data.itemKey, self.data.itemID)
    end)
    local function RowTip(self)
      if self.data then
        GameTooltip:SetOwner(self, "ANCHOR_RIGHT")
        W.SetItemTooltip(GameTooltip, self.data.itemID, self.data.itemKey)
        GameTooltip:Show()
        W.FetchBonusOnHover(self, self.data.itemKey, function()
          RowTip(self)
        end)
      end
    end
    row:SetScript("OnEnter", RowTip)
    row:SetScript("OnLeave", function()
      GameTooltip:Hide()
    end)
  end, function(row, data)
    local name, icon, quality = KeyInfo(data.itemKey, data.itemID)
    row.Icon:SetTexture(icon or 134400)
    row.Name:SetText(name)
    row.Name:SetTextColor(W.QualityColor(quality))
    row.Price:SetText(data.minPrice and ns.Util.FormatMoneyShort(data.minPrice) or Muted(DASH))
    row.Qty:SetText(data.totalQuantity and tostring(data.totalQuantity) or Muted(DASH))
    -- The market's average of the last 7 days when the Companion has it (as the item's page says),
    -- else what sold in the last 7 days (this bonus only): a dash when there is none, never a guess.
    local rowKey = ns.DB.PriceKey(data.itemID, RowSuffix(data))
    local median = ns.PriceChart.MarketAverage(rowKey, 7) or ns.DB.GetMedian7d(rowKey)
    row.Value:SetText(median and ns.Util.FormatMoneyShort(median) or Muted(DASH))
    -- vs hour: the market price now against its usual price at this hour (Data/ItemHours.lua); worked
    -- out a few items a frame, "..." until then.
    local entry, pending
    if RowSuffix(data) == 0 then
      entry, pending = ns.ItemHours.Peek(data.itemID)
    end
    if entry and entry.now.dev then
      local tone = ns.ItemHours.Tone(entry.now.dev)
      row.Hour:SetText(tone == "usual" and Muted(L["HOURS_USUAL_SHORT"])
        or (W.Hex(tone == "cheaper" and C.cheaper or C.dearer) .. ns.ItemHours.PctText(entry.now.dev) .. "|r"))
    else
      row.Hour:SetText(Muted(pending and "..." or DASH))
    end
    if data.profit then
      row.Extra:SetText(W.Hex(C.profit) .. "+|r" .. ns.Util.FormatMoneyShort(data.profit))
    else
      row.Extra:SetText(Muted(DASH))
    end
    row.Tag:SetText(Opps.TagText(data.profits, state.kinds))
    row:SetPicked(state.picked ~= nil and state.picked == RowKey(data))
  end)
  list:SetPoint("TOPLEFT", main, "TOPLEFT", 8, -(W.PANEL_TOP + 28))
  list:SetPoint("BOTTOMRIGHT", main, "BOTTOMRIGHT", -6, 8)
  W.AutoColumns(list, header, { "Name", "Price", "Qty", "Value", "Hour", "Extra", "Tag" }, { offset = 28 })
  -- A click on a title sorts by it. A search starts from the cheapest; KABOOM (the market's deals)
  -- keeps its own order (the best profit first) until a title is clicked there.
  W.SortColumns(list, header, { "Name", "Price", "Qty", "Value", "Hour", "Extra", "Tag" }, {
    id = function()
      return state.resultsMode == "kaboom" and "buyDeals" or "buy"
    end,
    default = function()
      return state.resultsMode ~= "kaboom" and { key = "Price" } or nil
    end,
    values = {
      Name = function(data)
        return W.SortText((KeyInfo(data.itemKey, data.itemID)))
      end,
      Price = function(data)
        return data.minPrice
      end,
      Qty = function(data)
        return data.totalQuantity
      end,
      Value = function(data)
        return ns.DB.GetMedian7d(ns.DB.PriceKey(data.itemID, RowSuffix(data)))
      end,
      Hour = function(data)
        local entry = RowSuffix(data) == 0 and ns.ItemHours.Peek(data.itemID) or nil
        return entry and entry.now.dev or nil
      end,
      Extra = function(data)
        return data.profit
      end,
      Tag = function(data)
        return W.SortText(Opps.TagText(data.profits, state.kinds))
      end,
    },
    desc = { Qty = true, Extra = true },
  })
  list:HookScript("OnSizeChanged", function(self)
    self:FitRows()
  end)
  -- The column titles belong to the list: hidden with it (they stayed over the item page).
  list:HookScript("OnShow", function()
    header:Show()
  end)
  list:HookScript("OnHide", function()
    header:Hide()
  end)

  -- No results: why, and what to do (UpdateEmpty fills it).
  frame.Empty = W.EmptyState(main, 380)
  frame.Empty:SetPoint("CENTER", main, "CENTER", 0, -20)
  frame.Empty:Hide()
  return list
end
local function BuildDetail(inset)
  local d = CreateFrame("Frame", nil, inset)
  d:SetPoint("TOPLEFT", 12, -10)
  d:SetPoint("BOTTOMRIGHT", -10, 8)
  d:Hide()
  -- TBC and Classic Era: the item's page was held to buy from; leaving it lets the Sniper go on at once.
  d:SetScript("OnHide", function()
    if ns.AH and ns.AH.ReleaseList then
      ns.AH.ReleaseList()
    end
  end)

  -- Back: up on the right, on the item's name line, away from the other buttons.
  d.Back = W.Button(d, "<  " .. L["BACK"], 96, 24, function()
    ns.Buy.Cancel()
    state.buyingList = false
    ShowResults(state.results, state.resultsMode)
    -- Opened from the offers (or the ending bids): Back goes there.
    if state.returnTo and ns.BuyHub then
      local back = state.returnTo
      state.returnTo = nil
      ns.BuyHub.ShowView(back)
    end
  end)
  d.Back:SetPoint("TOPRIGHT", 0, 0)
  W.Tooltip(d.Back, L["BACK"], L["BACK_TIP"])
  d.AddToList = W.Button(d, L["ADD_TO_LIST"], 110, 22, function(self)
    if state.detail then
      AddToListMenu(self, state.detail.itemID, tonumber(d.Quantity:GetText()) or 1)
    end
  end)
  W.DropdownArrow(d.AddToList)
  d.AddToList:SetPoint("TOPRIGHT", 0, -58)
  W.Tooltip(d.AddToList, L["ADD_TO_LIST"], L["ADD_TO_LIST_TIP"])
  d.Alert = W.Button(d, L["ALERT_SET"], 90, 22, function()
    local detail = state.detail
    if not detail then
      return
    end
    local name = KeyInfo(detail.itemKey, detail.itemID)
    ns.Dialogs.AskMoney(string.format(L["ALERT_PROMPT"], name), ns.DB.GetMarketValue(detail.itemID), function(price)
      if price and ns.Alerts.Set(detail.itemID, price) then
        SetStatus(string.format(L["ALERT_SAVED"], name, F(price)), 0.2, 1, 0.2)
      else
        SetStatus(L["ALERT_BAD_PRICE"], 1, 0.3, 0.3)
      end
    end)
  end)
  d.Alert:SetPoint("RIGHT", d.AddToList, "LEFT", -4, 0)
  W.Tooltip(d.Alert, L["ALERT_SET"], L["ALERT_TIP"])
  d.Snipe = W.Button(d, L["SNIPER_ADD_BUTTON"], 90, 22, function()
    local detail = state.detail
    if detail then
      local list = ns.SniperTab.AddToList(detail.itemID)
      SetStatus(string.format(L["SNIPER_LIST_ADDED"], KeyInfo(detail.itemKey, detail.itemID) or "", list), 0.2, 1, 0.2)
    end
  end)
  d.Snipe:SetPoint("RIGHT", d.Alert, "LEFT", -4, 0)
  W.Tooltip(d.Snipe, L["SNIPER_ADD_BUTTON"], L["SNIPER_ADD_TIP"])

  -- The top: icon and name, then the prices line and the deal line, each on its own line and
  -- never wider than the page (they ran under the buttons and into the panel on the right).
  -- The buttons have their own row under them.
  d.Icon = W.ItemButton(d, 36)
  d.Icon:SetPoint("TOPLEFT", 0, 0)
  d.Name = W.ItemText(d, "GameFontNormalLarge")
  d.Name:SetPoint("TOPLEFT", d.Icon, "TOPRIGHT", 8, -2)
  d.Name:SetPoint("RIGHT", d.Back, "LEFT", -10, 0)
  d.Name:SetWordWrap(false)
  -- Two lines of labelled values in columns (they were one run-on line each):
  --   7 days  2g 67s 50c     Vendor  19s 88c       Sales  8/day, post 3
  --   On sale now  50s 0c    Profit  +2g 4s 12c AH
  local COL2, COL3 = 175, 330
  local C = W.COLORS
  local function Field(x, y, label)
    local title = W.Text(d, "GameFontHighlightSmall", label)
    title:SetPoint("TOPLEFT", d.Name, "BOTTOMLEFT", x, y)
    title:SetTextColor(C.muted[1], C.muted[2], C.muted[3])
    local value = W.Text(d, "GameFontHighlightSmall")
    value:SetPoint("LEFT", title, "RIGHT", 5, 0)
    value:SetWordWrap(false)
    return value, title
  end
  d.Info7d = Field(0, -5, L["INFO_7D"])
  d.InfoVendor = Field(COL2, -5, L["INFO_VENDOR"])
  d.InfoSales = Field(COL3, -5, L["INFO_SALES"])
  local nowTitle, profitTitle
  d.InfoNow, nowTitle = Field(0, -21, L["INFO_ON_SALE"])
  d.InfoProfit, profitTitle = Field(COL2, -21, L["INFO_PROFIT"])
  d.InfoProfit:SetPoint("RIGHT", d, "RIGHT", -4, 0)
  -- A message in place of the second line (the deal is gone).
  d.Deal = W.Text(d, "GameFontHighlightSmall")
  d.Deal:SetPoint("TOPLEFT", d.Name, "BOTTOMLEFT", 0, -21)
  d.Deal:SetPoint("RIGHT", d, "RIGHT", -4, 0)
  d.Deal:SetWordWrap(false)
  function d.ShowNow(price, profit)
    d.Deal:SetText("")
    d.InfoNow:SetText(price)
    d.InfoProfit:SetText(profit)
    nowTitle:Show()
    d.InfoNow:Show()
    profitTitle:SetShown(profit ~= "")
    d.InfoProfit:Show()
  end
  function d.ShowGone(text)
    nowTitle:Hide()
    d.InfoNow:Hide()
    profitTitle:Hide()
    d.InfoProfit:Hide()
    d.Deal:SetText(text)
  end

  -- 136 high: the Hours view's 7 x 24 map has a readable row per day (02/12/2026).
  d.Chart = ns.PriceChart.Create(d, 500, 136)
  d.Chart:SetPoint("TOPLEFT", 0, -88)
  d.Chart:SetPoint("RIGHT", d, "RIGHT", 0, 0) -- the whole width of the item page
  d.Chart.allowMap = true -- wide: the Hours view can show the week's map
  ns.PriceChart.AddKpis(d.Chart) -- "Buy ~04-07h" and "Post ~19-22h", next to the view pills

  d.CommodityControls = CreateFrame("Frame", nil, d)
  d.CommodityControls:SetPoint("TOPLEFT", d.Chart.Styles, "BOTTOMLEFT", 0, -6) -- under the view pills
  d.CommodityControls:SetSize(480, 24)
  local qtyLabel = W.Text(d.CommodityControls, "GameFontNormal", L["QUANTITY"])
  qtyLabel:SetPoint("LEFT", 0, 0)
  d.Quantity = CreateFrame("EditBox", nil, d.CommodityControls, "InputBoxTemplate")
  d.Quantity:SetSize(60, 20)
  d.Quantity:SetPoint("LEFT", qtyLabel, "RIGHT", 10, 0)
  d.Quantity:SetNumeric(true)
  d.Quantity:SetAutoFocus(false)
  d.Quantity:SetScript("OnTextChanged", UpdateCommodityTotal)
  d.Quantity:SetScript("OnEnterPressed", function(self)
    self:ClearFocus()
    BuyCommodity()
  end)
  d.BuyButton = W.Button(d.CommodityControls, L["BUY"], 90, 22, BuyCommodity)
  d.BuyButton:SetPoint("LEFT", d.Quantity, "RIGHT", 8, 0)
  d.Estimate = W.Text(d.CommodityControls, "GameFontHighlightSmall")
  d.Estimate:SetPoint("LEFT", d.BuyButton, "RIGHT", 10, 0)

  d.Listings = W.ScrollList(d, 20, 7, function(row)
    row.Price = W.Text(row, "GameFontHighlightSmall")
    row.Price:SetPoint("LEFT", 4, 0)
    row.Qty = W.Text(row, "GameFontHighlightSmall")
    row.Qty:SetPoint("LEFT", 170, 0)
    row.Who = W.Text(row, "GameFontHighlightSmall")
    row.Who:SetPoint("LEFT", 250, 0)
    row.Buy = W.Button(row, L["BUY"], 70, 18, function(self)
      BuyListing(self:GetParent().data)
    end)
    row.Buy:SetPoint("RIGHT", -4, 0)
    row.Bid = W.Button(row, L["BID"], 60, 18, function(self)
      BidListing(self:GetParent().data)
    end)
    row.Bid:SetPoint("RIGHT", row.Buy, "LEFT", -4, 0)
    W.Tooltip(row.Bid, L["BID"], L["BID_TIP"])
    -- Hover a listing: the item exactly as it is on sale (its own bonus: +5 Strength...).
    row:SetScript("OnEnter", function(self)
      local data = self.data
      if data and (data.itemLink or state.detail) then
        GameTooltip:SetOwner(self, "ANCHOR_RIGHT")
        W.SetItemTooltip(GameTooltip, state.detail and state.detail.itemID, data.itemKey, data.itemLink)
        GameTooltip:Show()
      end
    end)
    row:SetScript("OnLeave", function()
      GameTooltip:Hide()
    end)
  end, function(row, data)
    local whole = data.stackBuyout or data.buyout
    local stackPrice = (data.isCommodity and not whole) and "" or ("  (" .. F(whole or 0) .. ")")
    if data.bidOnly then
      row.Price:SetText("|cffaaaaaa" .. L["BID_ONLY"] .. "|r  " .. F(data.nextBid or 0))
    else
      row.Price:SetText(F(data.unitPrice) .. stackPrice)
    end
    row.Qty:SetText(tostring(data.quantity))
    local who = data.mine and ("|cff20ff20" .. L["YOU"] .. "|r") or ""
    if data.bid and data.bid > 0 then
      who = who .. " |cffffd100" .. string.format(L["BID_CURRENT"], F(data.bid)) .. "|r"
    end
    row.Who:SetText(who)
    row.Buy:SetShown(not data.mine and not data.bidOnly)
    -- Bids: single items only (commodities have no bids).
    row.Bid:SetShown(not data.mine and data.nextBid ~= nil and not data.isCommodity)
  end)
  d.Listings:SetPoint("TOPLEFT", d.CommodityControls, "BOTTOMLEFT", 0, -6)
  -- Down to the confirm bar (never under it): as many rows as fit.
  d.Listings:SetPoint("BOTTOMRIGHT", d, "BOTTOMRIGHT", 0, 40)
  d.Listings:SetScript("OnSizeChanged", function(self)
    self:FitRows()
  end)

  local bar = CreateFrame("Frame", nil, d)
  bar:SetPoint("BOTTOMLEFT", 0, 0)
  bar:SetPoint("BOTTOMRIGHT", 0, 0)
  bar:SetHeight(36)
  bar.Text = W.Text(bar, "GameFontHighlight")
  bar.Text:SetPoint("TOPLEFT", 0, -2)
  bar.Warning = W.Text(bar, "GameFontRedSmall")
  bar.Warning:SetPoint("TOPLEFT", bar.Text, "BOTTOMLEFT", 0, -2)
  bar.Confirm = W.Button(bar, L["CONFIRM"], 100, 24, function()
    if ns.Buy.Confirm() then
      SetStatus(L["BUYING"])
      bar:Hide()
    end
  end)
  bar.Confirm.style = "primary" -- the one click that buys: orange
  bar.Confirm:SetPoint("RIGHT", -80, 0)
  bar.Cancel = W.Button(bar, CANCEL, 74, 24, function()
    ns.Buy.Cancel()
    bar:Hide()
    SetStatus("")
  end)
  bar.Cancel:SetPoint("RIGHT", 0, 0)
  -- The text stops before Confirm (it ran under it).
  bar.Text:SetPoint("RIGHT", bar.Confirm, "LEFT", -8, 0)
  bar.Text:SetWordWrap(false)
  bar.Warning:SetPoint("RIGHT", bar.Confirm, "LEFT", -8, 0)
  bar.Warning:SetWordWrap(false)
  bar:Hide()
  d.ConfirmBar = bar
  return d
end

-- The deal types: three switches (AH, VENDOR, DE) with how many deals each has, and the scan.
local function BuildKaboomPanel(side)
  local panel = CreateFrame("Frame", nil, side)
  panel:SetAllPoints()

  local title = W.Caption(panel, L["KABOOM_SHOW"])
  title:SetPoint("TOPLEFT", 14, -48)
  panel.Kinds = {}
  local previous = title
  for _, kind in ipairs(Opps.KINDS) do
    local box = W.Checkbox(panel, Opps.COLORS[kind] .. L["KABOOM_KIND_" .. string.upper(kind)] .. "|r", function()
      return state.kinds[kind] == true
    end, function(value)
      state.kinds[kind] = value or nil
      if state.resultsMode == "kaboom" then
        ShowKaboom()
      else
        for _, row in ipairs(state.results) do
          row.kind, row.profit = Opps.BestOf(row.profits, state.kinds)
        end
        frame.Results:Refresh()
      end
    end)
    -- One under the other, all in the same column (they went down in steps before).
    box:SetPoint("TOP", previous, "BOTTOM", 0, -6)
    box:SetPoint("LEFT", panel, "LEFT", 8, 0)
    box.Count = W.Text(panel, "GameFontHighlightSmall", "0", "RIGHT")
    box.Count:SetPoint("RIGHT", panel, "RIGHT", -14, 0)
    box.Count:SetPoint("TOP", box, "TOP", 0, -6)
    local hint = W.Text(panel, "GameFontDisableSmall", L["KABOOM_KIND_" .. string.upper(kind) .. "_TIP"])
    hint:SetPoint("TOPLEFT", box, "BOTTOMLEFT", 26, 2)
    hint:SetPoint("RIGHT", panel, "RIGHT", -12, 0) -- never past the panel's edge
    hint:SetJustifyH("LEFT")
    hint:SetWordWrap(true)
    panel.Kinds[kind] = box
    previous = hint
  end

  panel.Scan = W.Button(panel, L["KABOOM_SCAN"], 220, 26, function()
    BuyTab.ScanAH()
  end)
  panel.Scan:SetPoint("TOP", previous, "BOTTOM", 0, -16)
  panel.Scan:SetPoint("LEFT", panel, "LEFT", 15, 0)
  W.Tooltip(panel.Scan, L["KABOOM_SCAN"], L["KABOOM_SCAN_TIP"])
  panel.LastScan = W.Text(panel, "GameFontDisableSmall", "")
  panel.LastScan:SetPoint("TOPLEFT", panel.Scan, "BOTTOMLEFT", 0, -4)
  panel.LastScan:SetWidth(220)

  local hint = W.Text(panel, "GameFontDisableSmall", L["KABOOM_HINT"])
  hint:SetPoint("BOTTOMLEFT", 12, 12)
  hint:SetWidth(226)
  hint:SetWordWrap(true)
  return panel
end

local function RefreshBids()
  local panel = frame.BidsPanel
  panel.Status:SetText(L["SEARCHING"])
  ns.Owned.QueryBids(function(list)
    panel.List:SetData(list, true)
    panel.Status:SetText(#list > 0 and "" or L["BIDS_NONE"])
  end)
end

local function BuildBidsPanel(side)
  local panel = CreateFrame("Frame", nil, side)
  panel:SetAllPoints()
  panel:Hide()
  local title = W.Caption(panel, L["BIDS_TITLE"])
  title:SetPoint("TOPLEFT", 14, -52)
  panel.Refresh = W.Button(panel, L["BIDS_REFRESH"], 90, 24, RefreshBids)
  panel.Refresh:SetPoint("TOPRIGHT", -12, -44)
  panel.List = W.ScrollList(panel, 32, 8, function(row)
    row.Icon = row:CreateTexture(nil, "ARTWORK")
    row.Icon:SetSize(22, 22)
    row.Icon:SetPoint("LEFT", 0, 0)
    row.Name = W.ItemText(row, "GameFontHighlightSmall")
    row.Name:SetPoint("TOPLEFT", row.Icon, "TOPRIGHT", 4, 0)
    row.Name:SetWidth(180)
    row.Info = W.Text(row, "GameFontDisableSmall")
    row.Info:SetPoint("BOTTOMLEFT", row.Icon, "BOTTOMRIGHT", 4, 0)
    row:SetScript("OnClick", function(self)
      if self.data and self.data.itemID then
        OpenDetail(self.data.itemKey or ns.Compat.MakeItemKey(self.data.itemID), self.data.itemID)
      end
    end)
  end, function(row, data)
    local name, icon, quality = KeyInfo(data.itemKey or ns.Compat.MakeItemKey(data.itemID), data.itemID)
    row.Icon:SetTexture(icon or 134400)
    row.Name:SetText(name or ("item:" .. tostring(data.itemID)))
    row.Name:SetTextColor(W.QualityColor(quality))
    local status = data.winning and ("|cff40ff40" .. L["BIDS_WINNING"] .. "|r") or ("|cffff4040" .. L["BIDS_OUTBID"] .. "|r")
    row.Info:SetText(string.format(L["BIDS_YOURS"], F(data.bid or 0)) .. "  " .. status)
  end)
  panel.List:SetPoint("TOPLEFT", 12, -78)
  panel.List:SetPoint("RIGHT", panel, "RIGHT", -6, 0)
  panel.List:SetHeight(8 * 32)
  panel.Status = W.Text(panel, "GameFontDisableSmall", "", "CENTER")
  panel.Status:SetPoint("TOP", panel.List, "BOTTOM", 0, -6)
  panel.Status:SetWidth(220)
  return panel
end

-- The item rows of the lists: icon, name (its quality's color), how many.
local function ListItemLook(row, data)
  local name, icon, quality = KeyInfo(nil, data.id)
  row.Icon:SetTexture(icon or 134400)
  row.Name:SetText(name or ns.Search.NameOf(data.id) or ("item:" .. data.id))
  row.Name:SetTextColor(W.QualityColor(quality))
  row.Qty:SetText("x" .. (data.qty or 1))
end

local function BuildListsPanel(side)
  local C = W.COLORS
  local panel = CreateFrame("Frame", nil, side)
  panel:SetAllPoints()
  panel:Hide()

  local caption = W.Caption(panel, L["BUY_SIDE_LIST"])
  caption:SetPoint("TOPLEFT", 14, -50)
  panel.Count = W.Text(panel, "GameFontHighlightSmall", "", "RIGHT")
  panel.Count:SetPoint("TOPRIGHT", -14, -49)
  panel.Count:SetTextColor(C.muted[1], C.muted[2], C.muted[3])

  -- Picking a list shows every item of it on sale now, with or without profit.
  panel.Picker = W.CycleButton(panel, SIDE_WIDTH - 58, {}, function()
    state.listCursor = 0
    RefreshListPanel()
    BuyTab.SearchList()
  end)
  panel.Picker:SetHeight(26)
  panel.Picker:SetPoint("TOPLEFT", 12, -64)
  panel.More = W.Button(panel, "...", 30, 26)
  panel.More:SetPoint("LEFT", panel.Picker, "RIGHT", 4, 0)
  panel.More:SetScript("OnClick", function(self)
    W.PopupMenu(self, ListMenuItems())
  end)
  W.Tooltip(panel.More, L["LIST_MORE_TIP"])

  panel.Items = W.ScrollList(panel, 20, 12, function(row)
    row.Icon = row:CreateTexture(nil, "ARTWORK")
    row.Icon:SetSize(16, 16)
    row.Icon:SetPoint("LEFT", 2, 0)
    row.Name = W.ItemText(row, "GameFontHighlightSmall")
    row.Name:SetPoint("LEFT", row.Icon, "RIGHT", 6, 0)
    row.Name:SetPoint("RIGHT", -40, 0)
    row.Name:SetJustifyH("LEFT")
    row.Name:SetWordWrap(false)
    row.Qty = W.Text(row, "GameFontHighlightSmall", nil, "RIGHT")
    row.Qty:SetPoint("RIGHT", -2, 0)
    row.Qty:SetTextColor(C.muted[1], C.muted[2], C.muted[3])
    row:SetScript("OnClick", function(self, mouse)
      if not self.data then
        return
      end
      if mouse == "RightButton" then
        ns.Lists.Remove(state.list, self.data.id)
        RefreshListPanel()
      else
        OpenDetail(ns.Compat.MakeItemKey(self.data.id), self.data.id, self.data.qty)
      end
    end)
  end, ListItemLook)
  panel.Items:SetPoint("TOPLEFT", 12, -98)
  panel.Items:SetPoint("BOTTOMRIGHT", -6, 120)
  panel.Items:HookScript("OnSizeChanged", function(self)
    self:FitRows()
  end)
  -- No list, or an empty one: a line that says so where the items would be.
  panel.Empty = W.Text(panel, "GameFontHighlightSmall", "", "CENTER")
  panel.Empty:SetPoint("TOP", panel.Items, "TOP", 0, -40)
  panel.Empty:SetWidth(SIDE_WIDTH - 40)
  panel.Empty:SetTextColor(C.muted[1], C.muted[2], C.muted[3])

  local hint = W.Text(panel, "GameFontHighlightSmall", L["LIST_HINT"])
  hint:SetPoint("BOTTOMLEFT", 14, 88)
  hint:SetPoint("BOTTOMRIGHT", -14, 88)
  hint:SetJustifyH("LEFT")
  hint:SetWordWrap(true)
  hint:SetTextColor(C.muted[1], C.muted[2], C.muted[3])

  panel.Search = W.Button(panel, L["LIST_SEARCH"], 110, 26, SearchList)
  panel.Search:SetPoint("BOTTOMLEFT", 12, 52)
  panel.Search:SetPoint("BOTTOMRIGHT", panel, "BOTTOM", -3, 52)
  panel.BuyNext = W.Button(panel, L["LIST_BUY_NEXT"], 110, 26, BuyNextFromList)
  panel.BuyNext:SetPoint("BOTTOMLEFT", panel, "BOTTOM", 3, 52)
  panel.BuyNext:SetPoint("BOTTOMRIGHT", -12, 52)
  W.Tooltip(panel.BuyNext, L["LIST_BUY_NEXT"], L["LIST_BUY_NEXT_TIP"])

  -- Every list, its items, quantities and targets in one window (buttons in sight): the panel's
  -- main action, in orange.
  panel.Manage = W.Button(panel, L["LISTS_MANAGE"], SIDE_WIDTH - 24, 32, function()
    ns.ListsWindow.Show(state.list)
  end)
  panel.Manage.style = "primary"
  panel.Manage:SetPoint("BOTTOMLEFT", 12, 12)
  panel.Manage:SetPoint("BOTTOMRIGHT", -12, 12)
  W.Tooltip(panel.Manage, L["LISTS_MANAGE"], L["LISTS_MANAGE_TIP"])
  return panel
end

---------------------------------------------------------------- the Lists view (three panes)

-- Picks a list (a card on the left): its items show, and are searched for their prices now.
local function PickList(name)
  local picker = frame.ListsPanel.Picker
  if picker:GetValue() == name then
    return
  end
  picker:SetValue(name)
  state.listCursor = 0
  RefreshListPanel()
  SearchList()
end

-- The live prices of the picked list: the cheapest of each item in its last "Search list" (nil when
-- that search was for another list, or another search came after it).
local function LivePrices()
  if state.resultsMode ~= "list" or not state.list or state.resultsList ~= state.list then
    return nil
  end
  local prices = {}
  for _, row in ipairs(state.results) do
    if row.itemID and row.minPrice and (not prices[row.itemID] or row.minPrice < prices[row.itemID]) then
      prices[row.itemID] = row.minPrice
    end
  end
  return prices
end

-- An item's market price for the list: live (the search), else the last one your scans saw (a
-- guess, in grey). Returns price, live, seenAt.
local function MarketOf(id)
  if listPrices then
    return listPrices[id], true, nil
  end
  local price, seenAt = ns.DB.GetLatest(id)
  return price, false, seenAt
end

-- At or under the target, over it, or not on sale: a word (amber when the price is only last seen).
-- The second value: at the target.
local function TargetState(entry, price, live)
  local C = W.COLORS
  if live and not price then
    return Muted(L["BUY_LIST_NOT_ON_SALE"]), false
  end
  if not (entry.target and price) then
    return Muted(DASH), false
  end
  if price <= entry.target then
    return W.Hex(live and C.profit or C.warning) .. L["BUY_LIST_AT_TARGET"] .. "|r", true
  end
  return Muted(L["BUY_LIST_ABOVE_TARGET"]), false
end

local function BuildListsView(parent)
  local C = W.COLORS
  local view = CreateFrame("Frame", nil, parent)
  view:SetPoint("TOPLEFT", 0, 0)
  view:SetPoint("BOTTOMRIGHT", 0, 20)
  view:Hide()

  local left = Panel(view)
  left:SetPoint("TOPLEFT")
  left:SetPoint("BOTTOMLEFT")
  left:SetWidth(LISTS_PANE)
  W.PanelTitle(left, L["BUY_LISTS_SAVED"], "")
  local right = Panel(view)
  right:SetPoint("TOPRIGHT")
  right:SetPoint("BOTTOMRIGHT")
  right:SetWidth(SETTINGS_PANE)
  W.PanelTitle(right, L["BUY_LIST_SETTINGS"])
  local mid = Panel(view)
  mid:SetPoint("TOPLEFT", left, "TOPRIGHT", GAP, 0)
  mid:SetPoint("BOTTOMRIGHT", right, "BOTTOMLEFT", -GAP, 0)
  W.PanelTitle(mid, "", "")
  view.Lists, view.Items, view.Settings = left, mid, right

  -- Left: your lists as cards (name, how many items); the picked one in orange. A right-click on a
  -- card opens the list menu (new, delete, export, import, rename).
  left.List = W.ScrollList(left, 46, 9, function(row)
    row.Stripe:SetAlpha(0) -- cards, not stripes
    row.Highlight:SetAlpha(0) -- the card lights up instead
    local card = CreateFrame("Frame", nil, row)
    card:SetPoint("TOPLEFT", 0, 0)
    card:SetPoint("BOTTOMRIGHT", 0, 6)
    row.Card = W.Skin(card, C.raised, C.border, true)
    row.Name = W.Text(card, "GameFontHighlight")
    row.Name:SetPoint("TOPLEFT", 10, -7)
    row.Name:SetPoint("RIGHT", -8, 0)
    row.Name:SetWordWrap(false)
    row.Count = W.Text(card, "GameFontHighlightSmall")
    row.Count:SetPoint("TOPLEFT", row.Name, "BOTTOMLEFT", 0, -3)
    row.Count:SetTextColor(C.muted[1], C.muted[2], C.muted[3])
    function row:Paint()
      local picked = self.data ~= nil and self.data.name == state.list
      local fill = picked and C.accentSoft or (self.over and C.buttonHover or C.raised)
      self.Card:SetColors(fill, picked and C.accent or (self.over and C.buttonBorderHover or C.border))
      local text = picked and C.pickedText or C.text
      self.Name:SetTextColor(text[1], text[2], text[3])
    end
    row:SetScript("OnEnter", function(self)
      self.over = true
      self:Paint()
    end)
    row:SetScript("OnLeave", function(self)
      self.over = false
      self:Paint()
    end)
    row:SetScript("OnClick", function(self, mouse)
      if not self.data then
        return
      end
      PickList(self.data.name)
      if mouse == "RightButton" then
        W.PopupMenu(self, ListMenuItems())
      end
    end)
  end, function(row, data)
    row.Name:SetText(data.name)
    row.Count:SetText(string.format(L["LISTS_ITEMS_X"], data.count))
    row:Paint()
  end)
  left.List:SetPoint("TOPLEFT", 10, -(W.PANEL_TOP + 8))
  left.List:SetPoint("BOTTOMRIGHT", -4, 56)
  left.List:HookScript("OnSizeChanged", function(self)
    self:FitRows()
  end)
  left.Empty = W.Text(left, "GameFontHighlightSmall", L["BUY_LISTS_NONE"], "CENTER")
  left.Empty:SetPoint("TOP", 0, -(W.PANEL_TOP + 40))
  left.Empty:SetWidth(LISTS_PANE - 32)
  left.Empty:SetTextColor(C.muted[1], C.muted[2], C.muted[3])
  left.New = W.Button(left, L["SNIPER_LIST_NEW"], LISTS_PANE - 24, 32, NewList)
  left.New:SetPoint("BOTTOMLEFT", 12, 12)
  left.New:SetPoint("BOTTOMRIGHT", -12, 12)

  -- Middle: the items of the list, with how many, your target price, the market price and whether
  -- the market is at your target.
  local header = ColumnHeader(mid, -(W.PANEL_TOP + 4))
  Title(header, L["COL_ITEM"])
  Title(header, L["COL_QTY"])
  Title(header, L["LISTS_COL_TARGET"])
  Title(header, L["BUY_LIST_COL_MARKET"], L["BUY_LIST_COL_MARKET_TIP"])
  Title(header, L["COL_STATUS"], L["BUY_LIST_COL_STATUS_TIP"])
  mid.List = W.ScrollList(mid, 24, 16, function(row)
    row.Icon = row:CreateTexture(nil, "ARTWORK")
    row.Icon:SetSize(20, 20)
    row.Icon:SetPoint("LEFT", 2, 0)
    row.Name = W.ItemText(row, "GameFontHighlightSmall")
    row.Name:SetPoint("LEFT", row.Icon, "RIGHT", 6, 0)
    row.Name:SetWidth(120)
    for _, key in ipairs({ "Qty", "Target", "Market", "State" }) do
      row[key] = W.Text(row, "GameFontHighlightSmall")
      row[key]:SetPoint("LEFT", 160, 0)
    end
    -- A click opens the item's page (its listings, with the list's quantity); a right-click takes
    -- the item out of the list (as in the side panel).
    row:SetScript("OnClick", function(self, mouse)
      if not self.data then
        return
      end
      if mouse == "RightButton" then
        ns.Lists.Remove(state.list, self.data.id)
        RefreshListPanel()
      else
        state.buyingList = false
        OpenDetail(ns.Compat.MakeItemKey(self.data.id), self.data.id, self.data.qty)
      end
    end)
    row:SetScript("OnEnter", function(self)
      if not self.data then
        return
      end
      GameTooltip:SetOwner(self, "ANCHOR_RIGHT")
      W.SetItemTooltip(GameTooltip, self.data.id)
      local _, live, seenAt = MarketOf(self.data.id)
      if not live and seenAt then
        GameTooltip:AddLine(string.format(L["BUY_LIST_LAST_SEEN"], ns.Util.FormatAge(time() - seenAt)),
          C.muted[1], C.muted[2], C.muted[3])
      end
      GameTooltip:Show()
    end)
    row:SetScript("OnLeave", function()
      GameTooltip:Hide()
    end)
  end, function(row, entry)
    ListItemLook(row, entry)
    row.Target:SetText(entry.target and ns.Util.FormatMoneyShort(entry.target) or Muted(DASH))
    local price, live = MarketOf(entry.id)
    if price then
      row.Market:SetText(live and ns.Util.FormatMoneyShort(price) or Muted(ns.Util.FormatMoneyShort(price)))
    else
      row.Market:SetText(Muted(DASH))
    end
    row.State:SetText((TargetState(entry, price, live)))
  end)
  mid.List:SetPoint("TOPLEFT", 8, -(W.PANEL_TOP + 28))
  mid.List:SetPoint("BOTTOMRIGHT", -6, 56)
  W.AutoColumns(mid.List, header, { "Name", "Qty", "Target", "Market", "State" }, { offset = 28 })
  W.SortColumns(mid.List, header, { "Name", "Qty", "Target", "Market", "State" }, {
    id = "buyList",
    values = {
      Name = function(entry)
        return W.SortText((KeyInfo(nil, entry.id)) or ns.Search.NameOf(entry.id))
      end,
      Qty = function(entry)
        return entry.qty or 1
      end,
      Target = function(entry)
        return entry.target
      end,
      Market = function(entry)
        return (MarketOf(entry.id))
      end,
      State = function(entry)
        local price, live = MarketOf(entry.id)
        return W.SortText((TargetState(entry, price, live)))
      end,
    },
    desc = { Qty = true },
  })
  mid.List:HookScript("OnSizeChanged", function(self)
    self:FitRows()
  end)
  mid.Empty = W.EmptyState(mid, 320)
  mid.Empty:SetPoint("CENTER", 0, 0)
  mid.Empty:Hide()
  -- Search list (its prices now: the main action) and Buy next (the next item's page, with its quantity).
  mid.Search = W.Button(mid, L["LIST_SEARCH"], 150, 32, SearchList)
  mid.Search.style = "primary"
  mid.Search:SetPoint("BOTTOMLEFT", 12, 12)
  mid.Search:SetPoint("BOTTOMRIGHT", mid, "BOTTOM", -4, 12)
  mid.BuyNext = W.Button(mid, L["LIST_BUY_NEXT"], 150, 32, BuyNextFromList)
  mid.BuyNext:SetPoint("BOTTOMLEFT", mid, "BOTTOM", 4, 12)
  mid.BuyNext:SetPoint("BOTTOMRIGHT", -12, 12)
  W.Tooltip(mid.BuyNext, L["LIST_BUY_NEXT"], L["LIST_BUY_NEXT_TIP"])

  -- Right: the list itself: its name (rename, delete), the Sniper, its numbers, export and import.
  local function Pair(a, b, y)
    a:SetPoint("TOPLEFT", 12, y)
    a:SetPoint("TOPRIGHT", right, "TOP", -3, y)
    b:SetPoint("TOPLEFT", right, "TOP", 3, y)
    b:SetPoint("TOPRIGHT", -12, y)
  end
  W.Caption(right, L["BUY_LIST_NAME"]):SetPoint("TOPLEFT", 14, -46)
  local nameBox = CreateFrame("Frame", nil, right)
  nameBox:SetPoint("TOPLEFT", 12, -60)
  nameBox:SetPoint("TOPRIGHT", -12, -60)
  nameBox:SetHeight(28)
  W.Skin(nameBox, C.ground, C.buttonBorder, true)
  right.Name = W.OneLine(W.Text(nameBox, "GameFontHighlight", ""), L["BUY_LIST_NAME"])
  right.Name:SetPoint("LEFT", 10, 0)
  right.Name:SetPoint("RIGHT", -10, 0)
  right.Rename = W.Button(right, L["LIST_RENAME"], 92, 26, RenameList)
  right.Delete = W.Button(right, L["LIST_DELETE"], 92, 26, DeleteList)
  Pair(right.Rename, right.Delete, -96)

  W.Caption(right, L["BUY_LIST_SNIPER"]):SetPoint("TOPLEFT", 14, -136)
  right.Sniper = W.Chip(right, "", "neutral", 22)
  right.Sniper:SetPoint("TOPLEFT", 12, -150)
  right.Watch = W.Button(right, L["LISTS_USE_SNIPER"], SETTINGS_PANE - 24, 26, function()
    if state.list then
      ns.SniperTab.SetList(state.list)
      ns.Tabs.Show("sniper")
    end
  end)
  right.Watch:SetPoint("TOPLEFT", 12, -180)
  right.Watch:SetPoint("TOPRIGHT", -12, -180)
  W.Tooltip(right.Watch, L["LISTS_USE_SNIPER"], L["LISTS_USE_SNIPER_TIP"])

  local half = math.floor((SETTINGS_PANE - 30) / 2)
  right.KItems = W.KPI(right, L["BUY_LIST_KPI_ITEMS"], half, 52)
  right.KItems:SetPoint("TOPLEFT", 12, -220)
  right.KTarget = W.KPI(right, L["BUY_LIST_KPI_TARGET"], half, 52)
  right.KTarget:SetPoint("TOPRIGHT", -12, -220)
  local targetHover = CreateFrame("Frame", nil, right.KTarget)
  targetHover:SetAllPoints()
  targetHover:EnableMouse(true)
  W.Tooltip(targetHover, L["BUY_LIST_KPI_TARGET"], L["BUY_LIST_KPI_TARGET_TIP"])

  W.Caption(right, L["BUY_LIST_SHARE"]):SetPoint("TOPLEFT", 14, -288)
  right.Export = W.Button(right, L["EXPORT"], 92, 26, ExportList)
  right.Import = W.Button(right, L["IMPORT"], 92, 26, ImportList)
  Pair(right.Export, right.Import, -302)

  local hint = W.Text(right, "GameFontHighlightSmall", L["LIST_HINT"])
  hint:SetPoint("BOTTOMLEFT", 14, 54)
  hint:SetPoint("BOTTOMRIGHT", -14, 54)
  hint:SetJustifyH("LEFT")
  hint:SetWordWrap(true)
  hint:SetTextColor(C.muted[1], C.muted[2], C.muted[3])
  right.Manage = W.Button(right, L["LISTS_MANAGE"], SETTINGS_PANE - 24, 32, function()
    ns.ListsWindow.Show(state.list)
  end)
  right.Manage:SetPoint("BOTTOMLEFT", 12, 12)
  right.Manage:SetPoint("BOTTOMRIGHT", -12, 12)
  W.Tooltip(right.Manage, L["LISTS_MANAGE"], L["LISTS_MANAGE_TIP"])
  return view
end

-- Fills the three panes (and the side panel's count and empty line) from the lists as they are now.
RefreshListsView = function()
  local view = frame and frame.ListsView
  if not view then
    return
  end
  local C = W.COLORS
  local names = ns.Lists.Names()
  local cards = {}
  for _, name in ipairs(names) do
    local list = ns.Lists.Get(name)
    cards[#cards + 1] = { name = name, count = list and #list.items or 0 }
  end
  local list = state.list and ns.Lists.Get(state.list)
  local items = list and list.items or {}
  listPrices = LivePrices()

  -- The side panel (Search view).
  local side = frame.ListsPanel
  side.Count:SetText(list and string.format(L["LISTS_ITEMS_X"], #items) or "")
  side.Empty:SetText(#names == 0 and L["BUY_LISTS_NONE"] or (list and #items == 0 and L["BUY_LIST_EMPTY"]) or "")

  -- Left.
  view.Lists:SetTitle(L["BUY_LISTS_SAVED"], string.format(L["BUY_LISTS_X"], #names))
  view.Lists.List:SetData(cards, true)
  view.Lists.Empty:SetShown(#names == 0)

  -- Middle: the list's name, how many items, and where its prices come from.
  local note = ""
  if list then
    note = string.format(L["LISTS_ITEMS_X"], #items)
    if state.listSearching and state.listSearching == state.list then
      note = note .. " \194\183 " .. L["SEARCHING"]
    elseif listPrices then
      note = note .. " \194\183 " .. string.format(L["BUY_LIST_LIVE"], ns.Util.FormatAge(time() - (state.resultsAt or time())))
    elseif #items > 0 then
      note = note .. " \194\183 " .. L["BUY_LIST_KNOWN"]
    end
  end
  view.Items:SetTitle(state.list or L["BUY_LIST_NONE_TITLE"], note)
  view.Items.List:SetData(items, true)
  local empty = view.Items.Empty
  if not list then
    empty:Set(L["BUY_LISTS_PICK"], L["LISTS_EMPTY"], L["SNIPER_LIST_NEW"], NewList)
    empty:Show()
  elseif #items == 0 then
    empty:Set(L["BUY_LIST_EMPTY"], L["BUY_LIST_EMPTY_BODY"], L["LISTS_MANAGE"], function()
      ns.ListsWindow.Show(state.list)
    end)
    empty:Show()
  else
    empty:Hide()
  end
  view.Items.Search:SetEnabled(#items > 0)
  view.Items.BuyNext:SetEnabled(#items > 0)

  -- Right: the name, the Sniper, the numbers (only what is known: a dash otherwise).
  local right = view.Settings
  right.Name:SetText(state.list or DASH)
  for _, control in ipairs({ right.Rename, right.Delete, right.Export }) do
    control:SetEnabled(list ~= nil)
  end
  local watched = list ~= nil and ns.SniperTab.CurrentList and ns.SniperTab.CurrentList() == state.list
  right.Sniper:Set(watched and L["BUY_LIST_WATCHED"] or L["BUY_LIST_NOT_WATCHED"], watched and "ok" or "neutral")
  right.Watch:SetEnabled(list ~= nil and not watched)
  right.KItems:SetValue(list and tostring(#items) or DASH, not list and C.muted or nil)
  local judged, atTarget = 0, 0
  for _, entry in ipairs(items) do
    local price, live = MarketOf(entry.id)
    if entry.target and price then
      judged = judged + 1
      local _, ok = TargetState(entry, price, live)
      atTarget = atTarget + (ok and 1 or 0)
    end
  end
  if judged > 0 then
    right.KTarget:SetValue(atTarget .. " / " .. judged, atTarget > 0 and (listPrices and C.profit or C.warning) or nil)
  else
    right.KTarget:SetValue(DASH, C.muted)
  end
end

function BuyTab.Create(parent)
  frame = CreateFrame("Frame", nil, parent)
  BuyTab.frame = frame
  BuildHeader(frame)

  local side = Panel(frame)
  side:SetPoint("TOPRIGHT", frame.Toolbar, "BOTTOMRIGHT", 0, -GAP)
  side:SetPoint("BOTTOMRIGHT", 0, 20)
  side:SetWidth(SIDE_WIDTH)
  local main = Panel(frame)
  main:SetPoint("TOPLEFT", frame.Toolbar, "BOTTOMLEFT", 0, -GAP)
  main:SetPoint("BOTTOMRIGHT", side, "BOTTOMLEFT", -GAP, 0)
  frame.Main, frame.Side = main, side

  frame.Results = BuildResults(main)
  frame.Detail = BuildDetail(main)
  frame.Filters = ns.FilterPanel.Create(frame, DoSearch, UpdateFilterButton)
  frame.Filters:SetPoint("TOPLEFT", main, "TOPLEFT", 2, -2)
  frame.Filters:SetPoint("BOTTOMLEFT", main, "BOTTOMLEFT", 2, 2)

  frame.KaboomPanel = BuildKaboomPanel(side)
  frame.ListsPanel = BuildListsPanel(side)
  frame.BidsPanel = BuildBidsPanel(side)
  frame.ListsView = BuildListsView(frame)

  -- The side switch: your lists or your bids (and, outside the Buy screen, the deal types).
  local options = {}
  if not BuyTab.inHub then
    options[1] = { value = "kaboom", label = L["KABOOM_TAB"], tip = L["KABOOM_TAB_TIP"] }
  end
  options[#options + 1] = { value = "lists", label = L["LISTS"], tip = L["LISTS_TAB_TIP"] }
  options[#options + 1] = { value = "bids", label = L["BIDS_TAB"], tip = L["BIDS_TAB_TIP"] }
  local function ShowSide(which)
    frame.KaboomPanel:SetShown(which == "kaboom")
    frame.ListsPanel:SetShown(which == "lists")
    frame.BidsPanel:SetShown(which == "bids")
    frame.SideSwitch:SetValue(which)
    if which == "lists" then
      RefreshListPanel()
      SearchList()
    elseif which == "bids" then
      RefreshBids()
    else
      ShowKaboom()
    end
  end
  frame.SideSwitch = W.Segmented(side, BuyTab.inHub and 110 or 74, options, ShowSide, true)
  frame.SideSwitch:SetPoint("TOP", 0, -10)
  frame.ShowSide = ShowSide

  -- The status: one line across the bottom, cut with "..." when long; the whole text on the mouse.
  frame.Status = W.OneLine(W.Text(frame, "GameFontNormalSmall"), L["HUB_SEARCH"])
  frame.Status:SetPoint("BOTTOMLEFT", 6, 3)
  frame.Status:SetPoint("BOTTOMRIGHT", -6, 3)

  frame:SetScript("OnShow", function()
    if BuyTab.inHub and not (frame.ListsPanel:IsShown() or frame.BidsPanel:IsShown()) then
      -- Search view: the lists panel at the side (to add to a list), the results stay.
      frame.KaboomPanel:Hide()
      frame.ListsPanel:Show()
      frame.SideSwitch:SetValue("lists")
      RefreshListPanel()
    elseif frame.ListsPanel:IsShown() then
      RefreshListPanel()
    elseif #state.results == 0 or state.resultsMode == "kaboom" then
      ShowSide("kaboom")
    end
    Layout()
    UpdateEmpty()
  end)
  frame:SetScript("OnHide", function()
    ns.Buy.Cancel()
    frame.Filters:Hide()
  end)
  UpdateFilterButton()
  Layout()
  return frame
end
---------------------------------------------------------------- events

local function IsVisible()
  return frame and frame:IsVisible()
end

ns.Events.On("BuyQuote", function(job)
  if IsVisible() then
    ShowQuote(job)
    if state.nextNote then
      SetStatus(state.nextNote, 1, 0.82, 0)
      state.nextNote = nil
    end
  end
end)

-- The game put the purchase in its queue (it was busy): it waits there, nothing is wrong.
ns.Events.On("BuyQueued", function()
  if IsVisible() then
    SetStatus(L["BUY_QUEUED"], 1, 0.82, 0)
  end
end)

ns.Events.On("BidPlaced", function(job)
  if IsVisible() then
    HideConfirm()
    SetStatus(string.format(L["BID_PLACED"], F(job.total or 0)), 0.2, 1, 0.2)
    if frame.BidsPanel:IsShown() then
      RefreshBids()
    end
  end
end)

-- A purchase failed (someone was faster, no answer, the busy auction house dropped it): the
-- reason shows, and the item's page searches again, so Buy works on what is really on sale now.
ns.Events.On("BuyFailed", function(reason, detail, job)
  if IsVisible() then
    HideConfirm()
    local text = ns.Buy.FailText(reason, detail)
    SetStatus(text, 1, 0.3, 0.3)
    state.nextNote = nil
    -- Someone was faster, or no answer: the next one at that price, after the search (OfferNext).
    local again = reason == "unavailable" or reason == "timeout" or reason == "dropped" or reason == "server"
    local tries = (state.nextTries or 0) + 1
    if job and job.unitPrice and again and state.detail and job.itemID == state.detail.itemID
      and tries <= BuyTab.NEXT_TRIES and (job.kind == "item" or job.kind == "commodity") then
      state.nextBuy = { itemID = job.itemID, price = job.unitPrice, quantity = job.quantity, tries = tries,
        note = text }
    else
      state.nextBuy = nil
    end
    if state.detail and frame.Detail:IsShown() and not state.buyingList then
      state.failNote = text
      local back = state.returnTo
      OpenDetail(state.detail.itemKey, state.detail.itemID)
      state.returnTo = back
    end
  end
end)

-- Another Buy while a purchase still waits for the game's answer (a few seconds at most).
ns.Events.On("BuyWaiting", function()
  if IsVisible() then
    SetStatus(ns.Buy.FailText("waiting"), 1, 0.82, 0)
  end
end)

ns.Events.On("Bought", function(job)
  if not IsVisible() then
    return
  end
  HideConfirm()
  state.nextBuy, state.nextTries, state.nextNote = nil, 0, nil
  SetStatus(string.format(L["BOUGHT_X"], job.quantity, F(job.total or 0)), 0.2, 1, 0.2)
  if state.buyingList and state.list then
    ns.Lists.SetQuantity(state.list, job.itemID, 0)
    RefreshListPanel()
    BuyNextFromList()
  elseif state.detail then
    local back = state.returnTo
    OpenDetail(state.detail.itemKey, state.detail.itemID)
    state.returnTo = back
  end
end)

-- The "vs hour" column: the patterns worked out since the list was shown.
ns.Events.On("ItemHoursReady", function()
  if frame and frame.Results and frame.Results:IsVisible() then
    frame.Results:Refresh()
  end
end)

ns.Events.On("ListsChanged", function()
  if IsVisible() and (frame.ListsPanel:IsShown() or frame.ListsView:IsShown()) then
    RefreshListPanel()
  end
end)

ns.Events.On("ListReady", function(name)
  if IsVisible() then
    frame.ShowSide("lists")
    frame.ListsPanel.Picker:SetValue(name)
    RefreshListPanel()
  end
end)

ns.Events.On("ScanFinished", function()
  if IsVisible() and state.resultsMode == "kaboom" and frame.Results:IsShown() then
    ShowKaboom()
  end
end)

-- Names arrive late for items the client did not know: rank the search again once they come.
local rerankPending = false
ns.Events.OnGame("ITEM_KEY_ITEM_INFO_RECEIVED", function()
  if not IsVisible() or not frame.Results:IsShown() then
    return
  end
  if state.resultsMode ~= "search" or rerankPending or not C_Timer then
    frame.Results:Refresh()
    return
  end
  rerankPending = true
  C_Timer.After(0.3, function()
    rerankPending = false
    if IsVisible() and frame.Results:IsShown() and state.resultsMode == "search" then
      state.results = ns.Search.Rank(state.query, state.results, RowName)
      frame.Results:SetData(state.results, true)
    end
  end)
end)

-- Shift+click an item (bags, chat, a link anywhere) while Buy's search is open: its name goes in
-- the search box and the search runs, as in the game's own auction house. Not while you type in
-- the chat (there the link goes in the message).
if hooksecurefunc and HandleModifiedItemClick then
  hooksecurefunc("HandleModifiedItemClick", function(link)
    if not (frame and frame:IsVisible() and frame.SearchBox and frame.SearchBox:IsVisible()) then
      return
    end
    local shift = (IsModifiedClick and IsModifiedClick("CHATLINK")) or (IsShiftKeyDown and IsShiftKeyDown())
    if not shift or (ChatEdit_GetActiveWindow and ChatEdit_GetActiveWindow()) then
      return
    end
    local name = type(link) == "string" and link:match("|h%[(.-)%]|h")
    if name and name ~= "" then
      frame.SearchBox:SetText(name)
      frame.SearchBox:ClearFocus()
      DoSearch()
    end
  end)
end

