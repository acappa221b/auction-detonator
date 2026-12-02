-- AuctionDetonator: the Sell tab. It opens with nothing picked. Click an item, the price and duration
-- are ready, press Enter: the next item is picked.
-- The 31/10/2026 design: numbers on top (what you made, what you have to sell, your auctions), then
-- three panels: your items on the left, what the market says in the middle (cheapest listing, last
-- sale, our suggestion, the chart), and the post on the right (price, stacks, duration, deposit,
-- what you get, one big button).
-- The price (owner's decision, 08/11/2026): it starts at the cheapest on sale, as it is. The chart
-- shows what is on sale (a click on a price takes it); "Suggested" is the market value, a price you
-- pick; far from it, a warning says so.
local _, ns = ...

local Sell = {}
ns.SellTab = Sell

local L = ns.L
local W = ns.Widgets
local F = ns.Util.FormatMoney

local GRID_COLUMNS = 4
local GRID_ROWS = 14 -- as many as fit show (FitRows)
local ICON = 36
local GAP = 4
local BAGS_WIDTH = GRID_COLUMNS * (ICON + GAP) + 32
local FORM_WIDTH = 264
local BAND = 56 -- the numbers on top
local POST_HEIGHT = 36 -- Post my bags, taller than the other buttons (the scan line fits under it)
local POST_ICON = "Interface\\Icons\\INV_Misc_Bag_08" -- the game's bag icon
local DASH = "\226\128\148" -- an unknown value: never a 0 that was not measured
local POSTED_SECONDS = 6 -- how long "Posted Runecloth x140." stays on the screen

local state = {
  entries = {},
  selected = nil,
  selectedIndex = 0,
  listings = nil,
  suggestion = nil,
  manualPrice = false,
  useSuggested = false,   -- the price is our suggestion (the market value), picked by you
  marketValue = nil,      -- the market value of the item picked (what sold), or nil
  manualDuration = false,
  duration = 2,
  confirmLow = false,
  showHidden = false,
  afterPost = nil,        -- { key, index, posted, read }: the item posted with the big button, and where it was
  modeOverride = nil,     -- "fast" for reposts: be the best offer
}

local frame -- the tab frame
local ownedKnown = false -- the game told us your auctions (since the auction house opened)
local postedTimer -- hides "Posted Runecloth x140."

---------------------------------------------------------------- helpers

local function ChunkRows(entries)
  local rows = {}
  for i = 1, #entries, GRID_COLUMNS do
    local row = {}
    for j = 0, GRID_COLUMNS - 1 do
      row[#row + 1] = entries[i + j]
    end
    rows[#rows + 1] = row
  end
  return rows
end

local function ItemKeyFor(entry)
  if not entry.isCommodity and ns.AH.GetItemKeyFromItem then
    local loc = entry.locations[1]
    local ok, key = pcall(ns.AH.GetItemKeyFromItem, ns.Bags.Location(loc.bag, loc.slot))
    if ok and key then
      return key
    end
  end
  return ns.Compat.MakeItemKey(entry.itemID)
end

local function ChanceText(chance)
  local C = W.COLORS
  if chance == "high" then
    return W.Hex(C.profit) .. L["CHANCE_HIGH"] .. "|r"
  elseif chance == "medium" then
    return W.Hex(C.warning) .. L["CHANCE_MEDIUM"] .. "|r"
  end
  return W.Hex(C.negative) .. L["CHANCE_LOW"] .. "|r"
end

-- Money in one color (a number card colors the whole value: red for a loss).
local function PlainMoney(copper)
  return (F(copper):gsub("|c%x%x%x%x%x%x%x%x", ""):gsub("|r", ""))
end

local function Muted(region)
  local C = W.COLORS
  region:SetTextColor(C.muted[1], C.muted[2], C.muted[3])
end

local function SetStatus(text, r, g, b)
  frame.Details.Status:SetText(text or "")
  frame.Details.Status:SetTextColor(r or 1, g or 0.82, b or 0)
end

local function HidePosted()
  if postedTimer then
    postedTimer:Cancel()
    postedTimer = nil
  end
  frame.Posted:Hide()
end

-- "Posted Runecloth x140.": on the frame of the tab, not in the details, and with its own text: the
-- next item's search never writes over it, and it stays when the last item leaves the bags.
local function ShowPosted(job)
  HidePosted()
  frame.Posted.Text:SetText(string.format(L["POSTED_X"], job.entry.name, job.quantity))
  frame.Posted:Show()
  if C_Timer and C_Timer.NewTimer then
    postedTimer = C_Timer.NewTimer(POSTED_SECONDS, HidePosted)
  end
end

-- The place of the details when no item is picked: what to do, or why there is nothing.
local function ShowNothingPicked()
  if #state.entries == 0 then
    frame.Empty:Set(L["SELL_EMPTY"], L["SELL_EMPTY_BODY"])
  else
    frame.Empty:Set(L["SELL_PICK_TITLE"], L["SELL_PICK_BODY"])
  end
  frame.Empty:Show()
end

-- A rounded panel with a title (the 31/10/2026 look).
local function Panel(parent, title, note)
  local panel = CreateFrame("Frame", nil, parent)
  W.Skin(panel, W.COLORS.panel, W.COLORS.border, true)
  W.PanelTitle(panel, title, note)
  return panel
end

-- Returns the quantity to post.
local function GetQuantity()
  local entry = state.selected
  if not entry then
    return 0
  end
  local d = frame.Details
  local maxQty = ns.Post.MaxQuantity(entry)
  local qty = tonumber(d.Quantity:GetText()) or maxQty
  return math.max(1, math.min(qty, maxQty))
end

-- How many stacks to post (the old auction house: TBC, Classic Era). 1 without stacks.
local function GetStacks()
  local entry = state.selected
  if not (entry and ns.Post.HasStacks(entry)) then
    return 1
  end
  local maxStacks = ns.Post.MaxStacks(entry, GetQuantity())
  local stacks = tonumber(frame.Details.Stacks:GetText()) or maxStacks
  return math.max(1, math.min(stacks, maxStacks))
end

-- "/ max" after the stacks box: how many stacks of this size you have.
local function UpdateStacksMax(fill)
  local d = frame.Details
  local entry = state.selected
  if not (entry and ns.Post.HasStacks(entry)) then
    return
  end
  local maxStacks = ns.Post.MaxStacks(entry, GetQuantity())
  d.StacksMax:SetText("/ " .. maxStacks)
  local typed = tonumber(d.Stacks:GetText())
  if fill or not typed or typed > maxStacks then
    d.Stacks:SetText(tostring(maxStacks))
  end
end

-- The quantity box for this item, and "/ max" after it. With stacks (the old auction house), the
-- box is the stack size, and the stacks box says how many.
local function LayoutQuantity(entry, qty)
  local d = frame.Details
  local maxQty = ns.Post.MaxQuantity(entry)
  local stacks = ns.Post.HasStacks(entry)
  d.QtyLabel:SetText(string.upper(stacks and L["STACK_SIZE"] or L["QUANTITY"]))
  d.Quantity:SetText(tostring(qty and math.min(qty, maxQty) or maxQty))
  d.MaxLabel:SetText("/ " .. maxQty)
  for _, region in ipairs({ d.StacksLabel, d.Stacks, d.StacksMax, d.StacksMaxButton }) do
    region:SetShown(stacks)
  end
  if stacks then
    UpdateStacksMax(true)
  end
end

---------------------------------------------------------------- the numbers on top

local function LedgerTooltip(owner)
  local s = ns.Ledger.Summary(7)
  GameTooltip:SetOwner(owner, "ANCHOR_BOTTOMRIGHT")
  GameTooltip:SetText(L["LEDGER_TITLE"], 1, 1, 1)
  GameTooltip:AddDoubleLine(L["LEDGER_INCOME"], F(s.income), 1, 1, 1)
  GameTooltip:AddDoubleLine(L["LEDGER_SPENT"], F(s.spent), 1, 1, 1)
  GameTooltip:AddDoubleLine(L["LEDGER_LOST"], F(s.lost), 1, 1, 1)
  GameTooltip:AddDoubleLine(L["LEDGER_COUNTS"], string.format("%d / %d / %d", s.sold, s.expired, s.posted), 1, 1, 1)
  local top = ns.Ledger.TopItems(5, 30)
  if #top > 0 then
    GameTooltip:AddLine(" ")
    GameTooltip:AddLine(L["LEDGER_TOP"], 0.2, 0.8, 1)
    for _, row in ipairs(top) do
      GameTooltip:AddDoubleLine(row.name, F(row.gold), 1, 1, 1)
    end
  end
  local dead = ns.Ledger.DeadStock()
  if #dead > 0 then
    GameTooltip:AddLine(" ")
    GameTooltip:AddLine(L["LEDGER_DEAD"], 1, 0.4, 0.4)
    for i = 1, math.min(5, #dead) do
      GameTooltip:AddDoubleLine(dead[i].name, string.format(L["LEDGER_EXPIRED_X"], dead[i].expired), 1, 1, 1)
    end
    GameTooltip:AddLine(L["LEDGER_DEAD_HINT"], 0.8, 0.8, 0.8, true)
  end
  GameTooltip:Show()
end

-- The four cards: the net of the last 7 days (the Goblin Vault), what you can sell, your auctions
-- on sale and the gold of the sold ones waiting in the mail. The last two only once the game sent
-- your auctions: before that they are unknown (a dash), never 0.
local function UpdateKPIs()
  if not frame then
    return
  end
  local C = W.COLORS
  local net = ns.Ledger.Summary(7).net or 0
  local sign = net > 0 and "+" or (net < 0 and "-" or "")
  frame.LedgerButton:SetValue(sign .. PlainMoney(math.abs(net)), net > 0 and C.profit or (net < 0 and C.negative or C.text))
  frame.KPIItems:SetValue(tostring(#state.entries))
  if ownedKnown and ns.ahOpen then
    local sum = ns.AuctionsTotal.Compute()
    frame.KPIAuctions:SetValue(tostring(sum.count))
    frame.KPICollect:SetValue(PlainMoney(sum.sold), C.coin)
  else
    frame.KPIAuctions:SetValue(DASH, C.muted)
    frame.KPICollect:SetValue(DASH, C.muted)
  end
end

---------------------------------------------------------------- the market (middle) and the post (right)

-- The post's sums: the total, what you get after the cut, the deposit of each duration.
local function UpdateTotals()
  local d = frame.Details
  local entry = state.selected
  if not entry then
    return
  end
  local price = d.Price:GetCopper()
  local qty = GetQuantity() * GetStacks()
  local total = price * qty
  d.GrossLabel:SetText(string.format(L["SELL_TOTAL_FOR"], qty))
  d.Gross:SetText(F(total))
  d.Total:SetText(F(ns.Pricing.Net(total)))
  -- What posting costs for each duration (the deposit), the picked one in gold.
  d.Deposit:SetText(L["DEPOSIT"] .. " " .. ns.Post.DepositsText(ns.Post.Deposits(entry, qty), state.duration))
  local auto = (ns.Config.Get("postDuration") or 0) == 0
  W.SetSelected(d.AutoDuration, auto)
  for index, button in ipairs(d.DurationButtons) do
    W.SetSelected(button, index == state.duration)
  end
  d.Strategy:SetValue(state.manualPrice and "manual" or (state.useSuggested and "suggested" or "cheapest"))
  local vendor = ns.Compat.GetVendorPrice(entry.itemID)
  local s = state.suggestion
  if vendor and price > 0 and price < ns.Pricing.VendorFloor(vendor) then
    d.Warning:SetText(L["WARN_BELOW_VENDOR"])
  elseif s and s.sellToVendor then
    d.Warning:SetText(L["WARN_MARKET_BELOW_VENDOR"])
  elseif s and (s.farAbove or s.farBelow) and (state.marketValue or ns.DB.VendorBuy(entry.itemID)) then
    -- Far from the market value (or over what a vendor always sells it for).
    local reference = state.marketValue or ns.DB.VendorBuy(entry.itemID)
    d.Warning:SetText(string.format(L[s.farAbove and "WARN_FAR_ABOVE" or "WARN_FAR_BELOW"], F(reference)))
  else
    d.Warning:SetText("")
  end
end

local function ReasonText(s)
  if s.unreliable then
    return L["REASON_UNRELIABLE"]
  elseif not s.unitPrice then
    return L["REASON_NO_DATA"]
  elseif s.source == "vendor" then
    return L["REASON_VENDOR_X3"]
  elseif s.source == "vendorBuy" then
    return L["REASON_VENDOR_BUY"]
  elseif s.guardHit or s.baitSkipped then
    return L["REASON_GUARD"]
  elseif s.trollSkipped then
    return L["REASON_TROLL"]
  elseif s.floorHit then
    return L["REASON_FLOOR"]
  elseif s.dumpSkipped then
    return L["REASON_DUMP"]
  elseif s.mineIsCheapest then
    return L["REASON_YOURS"]
  elseif s.mode == "profit" then
    return L["REASON_PROFIT"]
  end
  return L[ns.Compat.MatchesCheapest() and "REASON_MATCH" or "REASON_UNDERCUT"]
end

-- The chance to sell and the Auto duration, for the price in the box. Runs again when you type.
local function ChooseDuration()
  local entry = state.selected
  if not entry then
    return
  end
  local priceKey = ns.Bags.PriceKey(entry) -- its random bonus has its own prices
  local value, _, reliable = ns.DB.ReliableValue(priceKey)
  local index, chance = ns.Duration.Choose({
    mode = state.modeOverride or "normal",
    unitsAhead = ns.Pricing.UnitsAhead(state.listings, frame.Details.Price:GetCopper()),
    totalUnits = ns.Pricing.TotalUnits(state.listings),
    daysSeen = ns.DB.DaysSeen(priceKey, 7),
    price = frame.Details.Price:GetCopper(),
    reference = value,
    reliable = reliable,
    perDay = ns.DB.SalesPerDay(priceKey),
    deposits = ns.Post.Deposits(entry, GetQuantity() * GetStacks()),
  })
  -- Your last pick stays (Config postDuration); "Auto" takes the smart choice.
  local picked = ns.Config.Get("postDuration") or 0
  if picked >= 1 and picked <= 3 then
    state.duration = picked
  elseif not state.manualDuration then
    state.duration = index
  end
  state.smartDuration = index
  frame.Details.Chance:SetText(L["CHANCE"] .. " " .. ChanceText(chance))
end

-- True when the scans saw this item sell (a day of the kept history, or a sale today).
local function HasHistory(priceKey)
  for _, row in ipairs(ns.DB.GetHistoryRows(priceKey, ns.DB.KEEP_DAYS or 30)) do
    if row then
      return true
    end
  end
  return #ns.DB.GetSoldEvents(priceKey, 24) > 0
end

-- The chart only when it has something to draw: the sales seen, or what is on sale (Selling ATM).
-- No history is said in words with a way forward, never as a flat chart.
local function UpdateChartArea()
  local d = frame.Details
  local entry = state.selected
  local history = entry and HasHistory(ns.Bags.PriceKey(entry))
  local show = entry ~= nil and (history or ns.PriceChart.StyleOf(d.Chart) == "selling")
  d.Chart:SetShown(show)
  d.NoHistory:SetShown(entry ~= nil and not show)
end

-- The three prices of the middle panel, apart: the cheapest listing (now, or as last seen), the
-- last day it sold, and our suggestion with why.
local function UpdateFacts(s, priceKey)
  local d = frame.Details
  local C = W.COLORS
  -- Cheapest listing: from the search of now; before it answers, the last one your scans saw.
  if state.listings then
    local listed = s.source == "live" and s.lowest or s.listed -- a troll is still on sale
    if listed then
      d.Cheapest:Set(F(listed), L["SELL_FACT_LIVE"])
    else
      d.Cheapest:Set(DASH, L["CHART_SELLING_NONE"] .. " · " .. ReasonText(s)) -- where the price came from
    end
  else
    local latest, seenAt = ns.DB.GetLatest(priceKey)
    if latest and seenAt then
      local age = time() - seenAt
      d.Cheapest:Set(F(latest), string.format(L["SELL_FACT_SEEN"], ns.Util.FormatAge(age)),
        age > 3600 and C.warning or nil)
    else
      d.Cheapest:Set(DASH, L["SELL_FACT_UNKNOWN"])
    end
  end
  -- The last day it sold (that day's average sold price). One sale only that the scans saw may be
  -- a cancel: it says so.
  local sold, day, unconfirmed = ns.DB.GetLastSold(priceKey)
  if sold then
    local days = ns.DB.DayIndex(time()) - day
    local when = days <= 0 and L["CHART_TODAY"] or string.format(L["AGE_DAYS"], days)
    if unconfirmed then
      d.LastSold:Set(F(sold), when .. " · " .. L["SELL_FACT_UNCONFIRMED"], C.warning)
    else
      d.LastSold:Set(F(sold), when)
    end
  else
    d.LastSold:Set(DASH, L["SELL_FACT_NO_SALE"])
  end
  -- Our suggestion: the market value (what really sold), a price you pick.
  if state.marketValue then
    d.Suggested:Set(F(state.marketValue), L["SELL_SUGGESTED_WHY"])
  else
    d.Suggested:Set(DASH, L["SELL_SUGGESTED_NONE"])
  end
  -- Where the prices come from, in the panel's title line.
  d.Intel.Note:SetText(state.listings and L["SELL_SOURCE_LIVE"]
    or (ns.ahOpen and L["SEARCHING"] or L["SELL_SOURCE_SCANS"]))
end

local function Recompute()
  local entry = state.selected
  local d = frame.Details
  if not entry then
    return
  end
  local itemID = entry.itemID
  -- "Banded Leggings of the Champion" is not "of the Falcon": its own prices, never the mix.
  local priceKey = ns.Bags.PriceKey(entry)
  local latest = ns.DB.GetLatest(priceKey)
  local market, _, reliable = ns.DB.ReliableValue(priceKey)
  local median = reliable and ns.DB.GetMedian7d(priceKey) or nil -- a few doubtful sales are no 7 day price
  local vendor = ns.Compat.GetVendorPrice(itemID)
  local mode = state.modeOverride or "normal"
  local s = ns.Pricing.Suggest({
    mode = mode,
    listings = state.listings,
    latest = latest,
    median = median,
    vendor = vendor,
    market = market,
    reliable = reliable,
    vendorBuy = ns.DB.VendorBuy(itemID),
    commodity = entry.isCommodity,
  })
  state.suggestion = s
  -- The suggestion is what really sold, never cut to a vendor's price: players paid 15s for Herb
  -- Pouches a vendor sells for 9s (the vendor is far, or has few), and 10s was no price of theirs.
  local sold = reliable and ns.DB.GetMarketValue(priceKey) or nil
  state.marketValue = sold and ns.Compat.RoundPrice(sold, false, ns.Compat.PriceStep(entry.isCommodity)) or nil
  if state.useSuggested and not state.marketValue then
    state.useSuggested = false
  end
  if not state.manualPrice then
    -- The cheapest on sale as it is; nothing on sale: what the scans saw (ReasonText says how).
    d.Price:SetCopper((state.useSuggested and state.marketValue) or s.cheapest or s.unitPrice or 0)
  end
  UpdateFacts(s, priceKey)
  -- The "7 days" on screen: the market's average when the Companion has the item's history (the
  -- chart's dashed line), else what sold. The suggestion above still works from what sold.
  local shown = ns.PriceChart.MarketAverage(priceKey, 7) or median
  d.Market:SetText(string.format(L["SELL_MARKET_LINE2"], shown and F(shown) or DASH, vendor and F(vendor) or DASH))
  -- The dearest hours to post (A7, Data/ItemHours.lua): only when the pattern repeats week after week.
  local hourEntry = tonumber(priceKey) and ns.ItemHours.Of(priceKey) or nil
  local steady = ns.ItemHours.Steady(hourEntry)
  if steady then
    local dear = hourEntry.pattern.dearest
    d.HourLine:SetText(string.format(L["SELL_DEAREST_HOUR"],
      W.Hex(W.COLORS.dearer) .. ns.ItemHours.Range(dear.start, dear.hours) .. "|r", ns.ItemHours.PctText(dear.dev)))
  end
  d.HourLine:SetShown(steady)
  d.Chart:ClearAllPoints()
  d.Chart:SetPoint("TOPLEFT", steady and d.HourLine or d.Market, "BOTTOMLEFT", -4, -8)
  d.Chart:SetPoint("BOTTOMRIGHT", d.Chart:GetParent(), "BOTTOMRIGHT", -8, 8 + ns.PriceChart.STYLE_ROW)

  ChooseDuration()
  d.Chart:SetItem(priceKey)
  d.Chart:SetListings(state.listings) -- the Selling ATM view of the chart
  UpdateChartArea()
  UpdateTotals()
end

local function ResetPostButton()
  state.confirmLow = false
  frame.Details.PostButton:SetText(L["POST_ENTER"])
end

-- opts = { qty = number, mode = "fast" }
function Sell.Select(index, opts)
  local entry = state.entries[index]
  local d = frame.Details
  state.selected, state.selectedIndex = entry, index
  state.listings, state.manualPrice, state.manualDuration = nil, false, false
  state.useSuggested = false -- every item starts at the cheapest on sale
  state.searchingSince = nil
  state.modeOverride = opts and opts.mode or nil
  state.afterPost = nil -- another pick: what was posted before no longer decides what comes next
  ResetPostButton()
  SetStatus("") -- the message of the last post belongs to the last item
  frame.Grid:Refresh()
  -- "My auctions" and "Post my bags" cover this side: the item details stay hidden under them.
  local covered = frame.Recycle:IsShown() or frame.PostScan:IsShown()
  if not entry then
    d:Hide()
    if covered then
      frame.Empty:Hide()
    else
      ShowNothingPicked()
    end
    return
  end
  frame.Empty:Hide()
  d:SetShown(not covered)
  d.Icon:SetItem(entry.itemID, entry.link, entry.icon, entry.quality, entry.count)
  d.Name:SetText(entry.name)
  d.Name:SetTextColor(W.QualityColor(entry.quality))
  d.Owned:SetText(string.format(L["SELL_IN_BAGS"], entry.count))
  LayoutQuantity(entry, opts and opts.qty)
  d.Shelf:SetText(ns.Shelves.IsAlways(entry.itemID) and L["SHELF_ALWAYS_MARK"] or "")
  local salesText, suggestion = ns.Util.SalesText(ns.Bags.PriceKey(entry))
  d.Sales.Text:SetText(salesText or "")
  d.Sales.suggestion = suggestion
  SetStatus(L["SEARCHING"])
  Recompute()

  if ns.ahOpen then
    state.searchingSince = time()
    ns.ItemSearch.Search(ItemKeyFor(entry), entry.isCommodity, function(listings)
      -- The same item may be a new table by now (the bags were read again): its answer still counts.
      if not state.selected or state.selected.key ~= entry.key then
        return
      end
      state.searchingSince = nil
      state.listings = listings
      SetStatus(listings and "" or L["SEARCH_FAILED"])
      Recompute()
    end)
  end
end

-- The price of the item picked: "cheapest" (on sale now, as it is), "suggested" (the market value;
-- none known: the cheapest stays and the status says why) or "manual" with a price (a click on the
-- chart).
function Sell.UsePrice(how, price)
  if not (frame and state.selected) then
    return false
  end
  ResetPostButton()
  if how == "manual" then
    state.manualPrice, state.useSuggested = true, false
    frame.Details.Price:SetCopper(price or 0)
    ChooseDuration()
    UpdateTotals()
    return true
  end
  if how == "suggested" and not state.marketValue then
    SetStatus(L["SELL_SUGGESTED_NONE"], 1, 0.3, 0.3)
    UpdateTotals()
    return false
  end
  state.manualPrice, state.useSuggested = false, how == "suggested"
  Recompute()
  return true
end

-- Picks an item of your bags by its ID (the game's "put this item up for sale" goes here).
function Sell.SelectItem(itemID)
  if not (frame and itemID) then
    return false
  end
  Sell.Refresh()
  for i, entry in ipairs(state.entries) do
    if entry.itemID == itemID then
      Sell.Select(i)
      return true
    end
  end
  return false
end

function Sell.Refresh()
  if not frame then
    return
  end
  local selectedKey = state.selected and state.selected.key
  state.entries = ns.Bags.SortedForSelling(state.showHidden)
  frame.Grid:SetData(ChunkRows(state.entries), true)
  frame.Count:SetText(string.format(L["SELL_ITEMS_X"], #state.entries))
  UpdateKPIs()
  -- Under "Post my bags" nothing is picked (no search, no details on top of it).
  if frame.PostScan:IsShown() then
    return
  end

  -- Nothing is ever picked here on its own: only a click, or the item after the one just posted.
  for i, entry in ipairs(state.entries) do
    if entry.key == selectedKey then
      -- Same item, maybe a new count.
      state.selected = entry
      state.selectedIndex = i
      frame.Grid:Refresh()
      return
    end
  end
  local after = state.afterPost
  if after and after.key == selectedKey then
    -- All of it went out: the item that came after it took its place in the list.
    Sell.Select(math.min(after.index, #state.entries))
  else
    Sell.Select(0)
  end
end

-- After a post where some of the pile is left: the item again, to read the new count and your auction.
local function ReadRestOfPile()
  local after = state.afterPost
  if after and after.posted and not after.read and state.selected and state.selected.key == after.key then
    after.read = true
    Sell.Select(state.selectedIndex)
    state.afterPost = after
    if after.typedPrice then
      state.manualPrice = true
      frame.Details.Price:SetCopper(after.typedPrice)
      Recompute()
    end
  end
end

-- Called from a click or the Enter key (hardware event).
function Sell.DoPost()
  local entry = state.selected
  if not entry or not ns.ahOpen then
    return
  end
  if ns.Post.IsBusy() then
    if ns.Post.Confirm() then
      SetStatus(L["POSTING"])
    end
    return
  end
  local d = frame.Details
  -- The search runs (15 s at most): the price in the box is from before it. A price you typed goes.
  if state.searchingSince and not state.manualPrice and time() - state.searchingSince < 15 then
    SetStatus(L["SEARCHING"])
    return
  end
  local price = d.Price:GetCopper()
  if price < 1 then
    SetStatus(L["TYPE_A_PRICE"], 1, 0.3, 0.3)
    return
  end
  local vendor = ns.Compat.GetVendorPrice(entry.itemID)
  local guard = ns.Pricing.Guard(ns.Bags.PriceKey(entry))
  if guard and price < guard and not state.confirmLow then
    state.confirmLow = true
    d.PostButton:SetText(L["POST_ANYWAY"])
    SetStatus(string.format(L["CONFIRM_BELOW_MARKET"], F(guard * 2)), 1, 0.3, 0.3)
    return
  end
  if vendor and price < ns.Pricing.VendorFloor(vendor) and not state.confirmLow then
    state.confirmLow = true
    d.PostButton:SetText(L["POST_ANYWAY"])
    SetStatus(L["CONFIRM_BELOW_VENDOR"], 1, 0.3, 0.3)
    return
  end
  d.Price:ClearFocusAll()
  d.Quantity:ClearFocus()
  d.Stacks:ClearFocus()
  local qty = GetQuantity()
  local stacks = ns.Post.HasStacks(entry) and GetStacks() or nil
  HidePosted()
  -- Where the item is now: while its stacks go out, its value falls and it slides down the list.
  state.afterPost = { key = entry.key, index = state.selectedIndex, typedPrice = state.manualPrice and price or nil }
  local ok, why = ns.Post.Do(entry, price, state.duration, qty, stacks)
  if ok then
    SetStatus(L["POSTING"])
  else
    state.afterPost = nil
    SetStatus(why or L["POST_FAILED"], 1, 0.3, 0.3)
  end
end

function Sell.Skip()
  if #state.entries == 0 then
    return
  end
  Sell.Select(state.selectedIndex % #state.entries + 1)
end

---------------------------------------------------------------- the views on top (post my bags, recycle)

-- The numbers on top belong to selling item by item; Post my bags and Recycle take the whole height.
local function Layout()
  local covered = frame.PostScan:IsShown() or frame.Recycle:IsShown()
  frame.Band:SetShown(not covered)
  -- In the Blizzard window the portrait covers the top left corner: the views start under it.
  local top = covered and -(ns.Tabs.LeftInset() > 0 and 30 or 0) or -(BAND + 8)
  frame.Inset:ClearAllPoints()
  frame.Inset:SetPoint("TOPLEFT", 0, top)
  frame.Inset:SetPoint("BOTTOMLEFT", 0, 0)
  frame.Inset:SetWidth(BAGS_WIDTH)
  for _, view in ipairs({ frame.PostScan, frame.Recycle }) do
    view:ClearAllPoints()
    view:SetPoint("TOPLEFT", 0, top)
    view:SetPoint("BOTTOMRIGHT", 0, 0)
  end
  if covered then
    HidePosted()
  elseif not state.selected then
    frame.Details:Hide()
    ShowNothingPicked()
  end
end

-- Items that came back by mail: a button under the items, only when there are some.
local function UpdateRepostButton()
  local count = 0
  for _, repost in ipairs(ns.Ledger.GetReposts()) do
    for _, entry in ipairs(state.entries) do
      if (repost.itemID and entry.itemID == repost.itemID) or entry.name == repost.name then
        count = count + 1
        break
      end
    end
  end
  frame.RepostButton:SetText(string.format(L["REPOST_X"], count))
  frame.RepostButton:SetShown(count > 0)
  frame.Grid:SetPoint("BOTTOMRIGHT", frame.Inset, "BOTTOMRIGHT", -6, count > 0 and 42 or 10)
end

---------------------------------------------------------------- building

local function ItemMenu(button)
  local entry = button.entry
  if not entry then
    return
  end
  local itemID = entry.itemID
  local function Set(shelf)
    ns.Shelves.Set(itemID, shelf)
    Sell.Refresh()
  end
  W.PopupMenu(button, {
    { label = L["SHELF_ALWAYS"], onClick = function() Set("always") end },
    { label = L["SHELF_NEVER"], onClick = function() Set("never") end },
    { label = L["SHELF_NONE"], onClick = function() Set(nil) end },
  })
end
-- Your items, compact: four icons a row, as many rows as fit. Under them the repost button when
-- items came back by mail.
local function BuildGrid(parent)
  local panel = Panel(parent, L["SELL_PANEL_ITEMS"])
  panel:SetWidth(BAGS_WIDTH)

  local grid = W.ScrollList(panel, ICON + GAP, GRID_ROWS, function(row)
    row.cells = {}
    for c = 1, GRID_COLUMNS do
      local cell = W.ItemButton(row, ICON)
      cell:SetPoint("LEFT", (c - 1) * (ICON + GAP), 0)
      cell:SetScript("OnClick", function(self, mouse)
        if mouse == "RightButton" then
          ItemMenu(self)
        elseif self.entryIndex then
          Sell.Select(self.entryIndex)
        end
      end)
      row.cells[c] = cell
    end
    row.Stripe:Hide()
    row.Highlight:Hide()
    row:EnableMouse(false)
  end, function(row, data, rowIndex)
    for c = 1, GRID_COLUMNS do
      local cell = row.cells[c]
      local entry = data[c]
      if entry then
        cell.entry = entry
        cell.entryIndex = (rowIndex - 1) * GRID_COLUMNS + c
        cell:SetItem(entry.itemID, entry.link, entry.icon, entry.quality, entry.count)
        local shelf = ns.Shelves.Get(entry.itemID)
        if ns.Recycle.IsReturning(entry.itemID) then
          cell.Mark:SetText("|cff20ff20<|r")
        elseif shelf == "always" then
          cell.Mark:SetText("|cffffd100*|r")
        elseif shelf == "never" then
          cell.Mark:SetText("|cffff4040x|r")
        else
          cell.Mark:SetText("")
        end
        cell.Selected:SetShown(state.selected and state.selected.key == entry.key)
        cell:Show()
      else
        cell.entry, cell.entryIndex = nil, nil
        cell:Hide()
      end
    end
  end)
  grid:SetPoint("TOPLEFT", panel, "TOPLEFT", 12, -(W.PANEL_TOP + 4))
  grid:SetPoint("BOTTOMRIGHT", panel, "BOTTOMRIGHT", -6, 10)
  grid:HookScript("OnSizeChanged", function(self)
    self:FitRows()
  end)

  -- The item count is the panel's note. Items on the "never" shelf stay hidden; the settings can
  -- bring them back. (Your auctions have their own tab, Auctions: no "My auctions" button here.)
  return panel, grid, panel.Note
end

-- One price of the middle panel: what it is on the left (and when, under it), the price on the right.
local function Fact(parent, label, boxed)
  local C = W.COLORS
  local fact = CreateFrame(boxed and "Button" or "Frame", nil, parent)
  fact:SetHeight(boxed and 40 or 32)
  if boxed then
    W.Skin(fact, C.accentSoft, C.accent, true)
  end
  fact.Label = W.Text(fact, "GameFontHighlightSmall", label)
  fact.Label:SetPoint("TOPLEFT", 10, boxed and -6 or -3)
  fact.Value = ns.Widgets.Readable(fact:CreateFontString(nil, "OVERLAY", W.SizedFont("GameFontHighlight", 14, true)))
  fact.Value:SetPoint("RIGHT", -10, 0)
  fact.Value:SetJustifyH("RIGHT")
  fact.Value:SetWordWrap(false)
  fact.When = W.Text(fact, "GameFontHighlightSmall")
  fact.When:SetPoint("TOPLEFT", fact.Label, "BOTTOMLEFT", 0, -3)
  fact.When:SetPoint("RIGHT", fact.Value, "LEFT", -8, 0)
  fact.When:SetWordWrap(false)
  Muted(fact.When)
  if boxed then
    fact.Label:SetTextColor(C.pickedText[1], C.pickedText[2], C.pickedText[3])
  else
    Muted(fact.Label)
  end
  -- whenColor: amber when the price is old.
  function fact:Set(value, when, whenColor)
    self.Value:SetText(value or DASH)
    self.When:SetText(when or "")
    local color = whenColor or C.muted
    self.When:SetTextColor(color[1], color[2], color[3])
  end
  return fact
end

-- The middle panel: the item, its three prices, the 7 day and vendor line, and the chart (or why
-- there is none).
local function BuildIntel(d, intel)
  d.Icon = W.ItemButton(intel, 36)
  d.Icon:SetPoint("TOPLEFT", 12, -(W.PANEL_TOP + 8))
  d.Name = W.ItemText(intel, "GameFontNormalLarge")
  d.Name:SetPoint("TOPLEFT", d.Icon, "TOPRIGHT", 10, -1)
  d.Name:SetPoint("RIGHT", intel, "RIGHT", -12, 0)
  d.Name:SetWordWrap(false)
  d.Owned = W.Text(intel, "GameFontHighlightSmall")
  d.Owned:SetPoint("TOPLEFT", d.Name, "BOTTOMLEFT", 0, -4)
  Muted(d.Owned)
  d.Shelf = W.Text(intel, "GameFontNormalSmall")
  d.Shelf:SetPoint("LEFT", d.Owned, "RIGHT", 10, 0)
  -- "Sells 12/day, post 4": a click puts the suggestion in the quantity box.
  d.Sales = CreateFrame("Button", nil, intel)
  d.Sales:SetHeight(14)
  d.Sales:SetPoint("TOPLEFT", d.Icon, "BOTTOMLEFT", 0, -6)
  d.Sales:SetPoint("RIGHT", intel, "RIGHT", -12, 0)
  d.Sales.Text = W.Text(d.Sales, "GameFontNormalSmall")
  d.Sales.Text:SetPoint("LEFT")
  d.Sales:SetScript("OnClick", function(self)
    if self.suggestion and state.selected then
      d.Quantity:SetText(tostring(math.min(self.suggestion, ns.Post.MaxQuantity(state.selected))))
      UpdateStacksMax()
      UpdateTotals()
    end
  end)
  W.Tooltip(d.Sales, L["SALES_TITLE"], L["SALES_TIP"])

  -- The three prices, each on its own line: never mixed up.
  d.Cheapest = Fact(intel, L["SELL_FACT_CHEAPEST"])
  d.Cheapest:SetPoint("TOPLEFT", 8, -(W.PANEL_TOP + 70))
  d.Cheapest:SetPoint("RIGHT", -8, 0)
  d.Cheapest:EnableMouse(true)
  W.Tooltip(d.Cheapest, L["SELL_FACT_CHEAPEST"], L["SELL_FACT_CHEAPEST_TIP"])
  d.LastSold = Fact(intel, L["SELL_FACT_LAST_SOLD"])
  d.LastSold:SetPoint("TOPLEFT", d.Cheapest, "BOTTOMLEFT", 0, -2)
  d.LastSold:SetPoint("RIGHT", -8, 0)
  d.LastSold:EnableMouse(true)
  W.Tooltip(d.LastSold, L["SELL_FACT_LAST_SOLD"], L["SELL_FACT_LAST_SOLD_TIP"])
  -- Our suggestion (the market value), apart in orange; a click puts it in the price box.
  d.Suggested = Fact(intel, L["SELL_FACT_SUGGESTED"], true)
  d.Suggested:SetPoint("TOPLEFT", d.LastSold, "BOTTOMLEFT", 0, -4)
  d.Suggested:SetPoint("RIGHT", -8, 0)
  d.Suggested:SetScript("OnClick", function()
    Sell.UsePrice("suggested")
  end)
  W.Tooltip(d.Suggested, L["SELL_FACT_SUGGESTED"], L["SELL_FACT_SUGGESTED_TIP"])
  d.Reason = d.Suggested.When -- why this price

  d.Market = W.Text(intel, "GameFontHighlightSmall")
  d.Market:SetPoint("TOPLEFT", d.Suggested, "BOTTOMLEFT", 4, -8)
  d.Market:SetPoint("RIGHT", intel, "RIGHT", -12, 0)
  d.Market:SetWordWrap(false)
  Muted(d.Market)
  -- Under it, when the item has a steady hourly pattern: "Dearest hours: 19-22h (+6% ...)".
  d.HourLine = W.Text(intel, "GameFontHighlightSmall")
  d.HourLine:SetPoint("TOPLEFT", d.Market, "BOTTOMLEFT", 0, -4)
  d.HourLine:SetPoint("RIGHT", intel, "RIGHT", -12, 0)
  d.HourLine:SetWordWrap(false)
  Muted(d.HourLine)
  d.HourLine:Hide()

  -- The price chart: 24 hours, 7, 14 or 30 days of what sold, from your own scans; or what is on
  -- sale now (Selling ATM). Its pills sit under it.
  d.Chart = ns.PriceChart.Create(intel, 300, 140)
  d.Chart.ownStyle = "selling" -- what is on sale first: a click on a price takes it
  d.Chart.onPick = function(price)
    Sell.UsePrice("manual", price)
  end
  d.Chart:SetPoint("TOPLEFT", d.Market, "BOTTOMLEFT", -4, -8)
  d.Chart:SetPoint("BOTTOMRIGHT", intel, "BOTTOMRIGHT", -8, 8 + ns.PriceChart.STYLE_ROW)
  for _, button in pairs(d.Chart.StyleButtons) do
    button:HookScript("OnClick", UpdateChartArea) -- Classic with no sales: the words instead
  end
  -- No sales seen: why, and a way forward (what is on sale now needs no history).
  d.NoHistory = W.EmptyState(intel, 290)
  d.NoHistory:SetPoint("TOP", d.Chart, "TOP", 0, -12)
  d.NoHistory:Set(L["SELL_NO_HISTORY"], L["SELL_NO_HISTORY_BODY"], L["SELL_NO_HISTORY_BUTTON"], function()
    d.Chart.ownStyle = "selling"
    ns.PriceChart.Draw(d.Chart)
    UpdateChartArea()
    d.Chart:SetListings(state.listings)
  end)
  d.NoHistory:Hide()
end

-- A number box (stack size, stacks); Enter in it posts, as before.
local function NumberBox(parent, width, onChange)
  local box = CreateFrame("EditBox", nil, parent, "InputBoxTemplate")
  box:SetSize(width, 20)
  box:SetAutoFocus(false)
  box:SetNumeric(true)
  box:SetScript("OnTextChanged", function(_, userInput)
    if userInput then
      onChange()
    end
  end)
  box:SetScript("OnEnterPressed", function(self)
    self:ClearFocus()
    Sell.DoPost()
  end)
  box:SetScript("OnEscapePressed", function(self)
    self:ClearFocus()
  end)
  return box
end
-- The right panel: how the price is chosen, the price, quantity (and stacks), duration, deposit,
-- the total and what you get, the big button.
local function BuildForm(d, form)
  local C = W.COLORS
  -- Pricing: the cheapest on sale (as it is), our suggestion (the market value) or your own price.
  -- Typing a price, or a click on one in the chart, makes it yours.
  local pricing = W.Caption(form, L["SELL_CAPTION_PRICING"])
  pricing:SetPoint("TOPLEFT", 12, -(W.PANEL_TOP + 6))
  d.Strategy = W.Segmented(form, 78, {
    { value = "cheapest", label = L["SELL_STRATEGY_CHEAPEST"],
      tip = L[ns.Compat.MatchesCheapest() and "SELL_STRATEGY_AUTO_MATCH_TIP" or "SELL_STRATEGY_AUTO_TIP"] },
    { value = "suggested", label = L["SELL_STRATEGY_SUGGESTED"], tip = L["SELL_STRATEGY_SUGGESTED_TIP"] },
    { value = "manual", label = L["SELL_STRATEGY_MINE"], tip = L["SELL_STRATEGY_MINE_TIP"] },
  }, function(value)
    if value == "manual" then
      if state.selected then
        state.manualPrice = true
        d.Price.boxes[1]:SetFocus()
        d.Price.boxes[1]:HighlightText()
      end
    else
      Sell.UsePrice(value)
    end
  end, true)
  d.Strategy:SetPoint("TOPLEFT", pricing, "BOTTOMLEFT", -2, -5)
  d.Strategy:SetValue("cheapest")

  d.PriceLabel = W.Caption(form, L["PRICE_PER_UNIT"])
  d.PriceLabel:SetPoint("TOPLEFT", 12, -(W.PANEL_TOP + 50))
  d.Price = W.MoneyInput(form, function()
    state.manualPrice = true
    ResetPostButton()
    ChooseDuration()
    UpdateTotals()
  end, function()
    Sell.DoPost()
  end)
  d.Price:SetPoint("TOPLEFT", d.PriceLabel, "BOTTOMLEFT", -6, -4)
  d.Chance = W.Text(form, "GameFontHighlightSmall")
  d.Chance:SetPoint("TOPLEFT", d.Price, "BOTTOMLEFT", 6, -5)
  d.Chance:SetPoint("RIGHT", form, "RIGHT", -12, 0)
  d.Chance:SetWordWrap(false)
  Muted(d.Chance)

  -- Quantity (or stack size) and, on the old auction house, how many stacks: side by side.
  d.QtyLabel = W.Caption(form, L["QUANTITY"])
  d.QtyLabel:SetPoint("TOPLEFT", 12, -(W.PANEL_TOP + 118))
  d.Quantity = NumberBox(form, 52, function()
    UpdateStacksMax()
    UpdateTotals()
  end)
  d.Quantity:SetPoint("TOPLEFT", d.QtyLabel, "BOTTOMLEFT", 4, -5)
  d.MaxLabel = W.Text(form, "GameFontHighlightSmall")
  d.MaxLabel:SetPoint("LEFT", d.Quantity, "RIGHT", 6, 0)
  Muted(d.MaxLabel)
  d.MaxButton = W.LinkButton(form, L["MAX"], function()
    d.Quantity:SetText(tostring(ns.Post.MaxQuantity(state.selected)))
    UpdateStacksMax(true)
    UpdateTotals()
  end)
  d.MaxButton:SetPoint("LEFT", d.MaxLabel, "RIGHT", 0, 0)

  -- The old auction house (TBC, Classic Era): how many stacks of that size. Hidden elsewhere.
  d.StacksLabel = W.Caption(form, L["STACKS"])
  d.StacksLabel:SetPoint("TOPLEFT", 140, -(W.PANEL_TOP + 118))
  d.Stacks = NumberBox(form, 40, UpdateTotals)
  d.Stacks:SetPoint("TOPLEFT", d.StacksLabel, "BOTTOMLEFT", 4, -5)
  d.StacksMax = W.Text(form, "GameFontHighlightSmall")
  d.StacksMax:SetPoint("LEFT", d.Stacks, "RIGHT", 6, 0)
  Muted(d.StacksMax)
  W.Tooltip(d.Stacks, L["STACKS"], L["STACKS_TIP"])
  -- Max: every stack of that size you have.
  d.StacksMaxButton = W.LinkButton(form, L["MAX"], function()
    UpdateStacksMax(true)
    UpdateTotals()
  end)
  d.StacksMaxButton:SetPoint("LEFT", d.StacksMax, "RIGHT", 0, 0)
  W.Tooltip(d.StacksMaxButton, L["MAX"], L["STACKS_MAX_TIP"])
  for _, region in ipairs({ d.StacksLabel, d.Stacks, d.StacksMax, d.StacksMaxButton }) do
    region:Hide()
  end

  d.DurationLabel = W.Caption(form, L["DURATION"])
  d.DurationLabel:SetPoint("TOPLEFT", 12, -(W.PANEL_TOP + 166))
  d.DurationButtons = {}
  -- Auto: the smart choice for each item. A duration: kept for every item until you pick again.
  d.AutoDuration = W.Button(form, L["DURATION_AUTO"], 54, 22, function()
    ns.Config.Set("postDuration", 0)
    state.manualDuration = false
    state.duration = state.smartDuration or state.duration
    UpdateTotals()
  end)
  d.AutoDuration:SetPoint("TOPLEFT", d.DurationLabel, "BOTTOMLEFT", -2, -5)
  W.Tooltip(d.AutoDuration, L["DURATION_AUTO"], L["DURATION_AUTO_TIP"])
  local previous = d.AutoDuration
  for index = 1, 3 do
    local button = W.Button(form, ns.Duration.Hours(index) .. "h", 50, 22, function()
      ns.Config.Set("postDuration", index)
      state.manualDuration = true
      state.duration = index
      UpdateTotals()
    end)
    button:SetPoint("LEFT", previous, "RIGHT", 4, 0)
    d.DurationButtons[index] = button
    previous = button
  end
  -- The deposit of each duration (the picked one in gold): you get it back when the item sells.
  d.Deposit = W.Text(form, "GameFontHighlightSmall")
  d.Deposit:SetPoint("TOPLEFT", d.AutoDuration, "BOTTOMLEFT", 2, -7)
  d.Deposit:SetPoint("RIGHT", form, "RIGHT", -12, 0)
  d.Deposit:SetWordWrap(true)
  local depositHover = CreateFrame("Frame", nil, form)
  depositHover:SetAllPoints(d.Deposit)
  depositHover:EnableMouse(true)
  local depositTip = L["SELL_DEPOSIT_TIP"]
  if (ns.Compat.MIN_DEPOSIT or 0) > 0 then
    -- WoW: Forever: the least deposit of each auction.
    depositTip = depositTip .. "\n" .. string.format(L["SELL_DEPOSIT_MIN_TIP"], ns.Util.FormatMoney(ns.Compat.MIN_DEPOSIT))
  end
  W.Tooltip(depositHover, L["DEPOSIT"], depositTip)

  -- The total of the post and what you get when it sells (after the auction house cut).
  local sum = CreateFrame("Frame", nil, form)
  sum:SetPoint("TOPLEFT", 10, -(W.PANEL_TOP + 250))
  sum:SetPoint("RIGHT", -10, 0)
  sum:SetHeight(62)
  W.Skin(sum, C.raised, C.border, true)
  sum:EnableMouse(true)
  W.Tooltip(sum, L["SELL_PROCEEDS"], function()
    return string.format(L["SELL_PROCEEDS_TIP"], math.floor(ns.Compat.AH_CUT * 100 + 0.5))
  end)
  d.GrossLabel = W.Text(sum, "GameFontHighlightSmall", "")
  d.GrossLabel:SetPoint("TOPLEFT", 10, -9)
  Muted(d.GrossLabel)
  d.Gross = W.Text(sum, "GameFontHighlightSmall", "", "RIGHT")
  d.Gross:SetPoint("TOPRIGHT", -10, -9)
  local proceeds = W.Text(sum, "GameFontHighlightSmall", L["SELL_PROCEEDS"])
  proceeds:SetPoint("BOTTOMLEFT", 10, 11)
  proceeds:SetPoint("RIGHT", sum, "CENTER", 10, 0)
  proceeds:SetWordWrap(false)
  Muted(proceeds)
  d.Total = ns.Widgets.Readable(sum:CreateFontString(nil, "OVERLAY", W.SizedFont("GameFontHighlightLarge", 17, true)))
  d.Total:SetPoint("BOTTOMRIGHT", -10, 8)
  d.Total:SetJustifyH("RIGHT")
  d.Summary = sum

  d.Warning = W.Text(form, "GameFontRedSmall")
  d.Warning:SetPoint("TOPLEFT", sum, "BOTTOMLEFT", 2, -6)
  d.Warning:SetPoint("RIGHT", form, "RIGHT", -12, 0)
  d.Warning:SetWordWrap(true)

  -- The big button (the one orange action of the screen), and Skip next to it.
  d.SkipButton = W.Button(form, L["SKIP"], 64, 36, function()
    Sell.Skip()
  end)
  d.SkipButton:SetPoint("BOTTOMRIGHT", -12, 30)
  d.PostButton = W.Button(form, L["POST_ENTER"], 160, 36, function()
    Sell.DoPost()
  end)
  d.PostButton.style = "primary"
  d.PostButton:SetPoint("BOTTOMLEFT", 12, 30)
  d.PostButton:SetPoint("RIGHT", d.SkipButton, "LEFT", -6, 0)
  d.Status = W.Text(form, "GameFontNormalSmall")
  d.Status:SetPoint("BOTTOMLEFT", 12, 10)
  d.Status:SetPoint("BOTTOMRIGHT", -12, 10)
  W.OneLine(d.Status)
end

local function BuildDetails(parent, leftInset)
  local d = CreateFrame("Frame", nil, parent)
  d:SetPoint("TOPLEFT", leftInset, "TOPRIGHT", 8, 0)
  d:SetPoint("BOTTOMRIGHT", 0, 0)
  d.Form = Panel(d, L["SELL_PANEL_POST"])
  d.Form:SetPoint("TOPRIGHT", 0, 0)
  d.Form:SetPoint("BOTTOMRIGHT", 0, 0)
  d.Form:SetWidth(FORM_WIDTH)
  d.Intel = Panel(d, L["SELL_PANEL_MARKET"])
  d.Intel:SetPoint("TOPLEFT", 0, 0)
  d.Intel:SetPoint("BOTTOMRIGHT", d.Form, "BOTTOMLEFT", -8, 0)
  BuildIntel(d, d.Intel)
  BuildForm(d, d.Form)
  return d
end

-- The numbers on top and the button to Post my bags.
local function BuildBand()
  local band = CreateFrame("Frame", nil, frame)
  band:SetPoint("TOPLEFT", 0, 0)
  band:SetPoint("TOPRIGHT", 0, 0)
  band:SetHeight(BAND)
  frame.Band = band
  local KPI_WIDTH = 134
  -- The first card is the Goblin Vault of the last 7 days (its tooltip: income, spent, best items).
  frame.LedgerButton = W.KPI(band, L["SELL_KPI_NET"], KPI_WIDTH, BAND)
  ns.Tabs.AnchorTopLeft(frame.LedgerButton, 0, 0)
  frame.LedgerButton:EnableMouse(true)
  frame.LedgerButton:SetScript("OnEnter", LedgerTooltip)
  frame.LedgerButton:SetScript("OnLeave", function()
    GameTooltip:Hide()
  end)
  local previous = frame.LedgerButton
  for _, card in ipairs({ { "KPIItems", "SELL_KPI_ITEMS" }, { "KPIAuctions", "SELL_KPI_ACTIVE" },
    { "KPICollect", "SELL_KPI_COLLECT" } }) do
    local kpi = W.KPI(band, L[card[2]], KPI_WIDTH, BAND)
    kpi:SetPoint("LEFT", previous, "RIGHT", 8, 0)
    kpi:EnableMouse(true)
    W.Tooltip(kpi, L[card[2]], L[card[2] .. "_TIP"])
    frame[card[1]] = kpi
    previous = kpi
  end

  -- Post my bags: every item of the bags, priced, one Enter per post. The main action of the tab:
  -- orange (the "primary" style, like Buy materials), taller than the other buttons, with a bag
  -- (13/11/2026: it got too little attention).
  local post = W.Button(band, L["POSTSCAN_BUTTON"], 130, POST_HEIGHT, function()
    Sell.ShowPostScan()
  end)
  frame.PostScanButton = post
  post.style = "primary"
  post:SetPoint("TOPLEFT", previous, "TOPRIGHT", 12, 0)
  post:SetPoint("TOPRIGHT", band, "TOPRIGHT", 0, 0)
  W.Tooltip(post, L["POSTSCAN_TITLE"], L["POSTSCAN_BUTTON_TIP"])
  local label = post.GetFontString and post:GetFontString()
  post.Icon = post:CreateTexture(nil, "OVERLAY")
  post.Icon:SetSize(18, 18)
  post.Icon:SetTexture(POST_ICON)
  post.Icon:SetTexCoord(0.08, 0.92, 0.08, 0.92)
  if label then
    -- The bag and the words together in the middle.
    label:ClearAllPoints()
    label:SetPoint("CENTER", 12, 0)
    post.Icon:SetPoint("RIGHT", label, "LEFT", -6, 0)
  else
    post.Icon:SetPoint("LEFT", 10, 0)
  end
  -- Under it: a small refresh (scan) icon, and "Scanning 12/600" while a page-by-page scan runs.
  frame.RefreshButton = W.IconButton(band, "Interface\\Buttons\\UI-RefreshButton", 20, L["SCAN_TIP"], function()
    ns.Market.StartSummary(true)
  end)
  frame.RefreshButton:SetPoint("BOTTOMRIGHT", -2, 2)
  frame.ScanStatus = W.Text(band, "GameFontNormalSmall")
  frame.ScanStatus:SetPoint("TOPLEFT", frame.PostScanButton, "BOTTOMLEFT", 2, -4)
  frame.ScanStatus:SetPoint("RIGHT", frame.RefreshButton, "LEFT", -6, 0)
  frame.ScanStatus:SetWordWrap(false)
end
function Sell.Create(parent)
  frame = CreateFrame("Frame", nil, parent)
  Sell.frame = frame

  BuildBand()

  local inset, grid, count = BuildGrid(frame)
  frame.Inset, frame.Grid, frame.Count = inset, grid, count
  -- Under the items: the items that came back by mail. Post my bags has them ready to post again.
  frame.RepostButton = W.Button(inset, "", 130, 26, function()
    ns.Ledger.ClearReposts()
    frame.RepostButton:Hide()
    Sell.ShowPostScan(true)
  end)
  frame.RepostButton:SetPoint("BOTTOMLEFT", 8, 8)
  frame.RepostButton:SetPoint("BOTTOMRIGHT", -8, 8)
  W.Tooltip(frame.RepostButton, L["REPOST_TITLE"], L["REPOST_TIP"])
  frame.RepostButton:Hide()

  frame.Details = BuildDetails(frame, inset)

  -- Nothing to sell: why, in the place of the details.
  frame.Empty = W.EmptyState(frame, 380)
  frame.Empty:SetPoint("CENTER", frame.Details, "CENTER", 0, 20)
  frame.Empty:Set(L["SELL_EMPTY"], L["SELL_EMPTY_BODY"])
  frame.Empty:Hide()

  -- "Posted Runecloth x140.": over the big button. Over the panels (a higher level), mouse goes through.
  local posted = CreateFrame("Frame", nil, frame)
  posted:SetPoint("BOTTOMLEFT", frame.Details.PostButton, "TOPLEFT", 0, 6)
  posted:SetPoint("BOTTOMRIGHT", frame.Details.SkipButton, "TOPRIGHT", 0, 6)
  posted:SetHeight(34)
  posted:SetFrameLevel(frame.Details.Form:GetFrameLevel() + 10)
  W.Skin(posted, W.COLORS.raised, W.COLORS.profit, true)
  posted.Text = ns.Widgets.Readable(posted:CreateFontString(nil, "OVERLAY", W.SizedFont("GameFontHighlight", 12, true)))
  posted.Text:SetPoint("LEFT", 8, 0)
  posted.Text:SetPoint("RIGHT", -8, 0)
  posted.Text:SetJustifyH("CENTER")
  posted.Text:SetTextColor(W.COLORS.profit[1], W.COLORS.profit[2], W.COLORS.profit[3])
  if posted.Text.SetMaxLines then
    posted.Text:SetMaxLines(2)
  end
  posted:Hide()
  frame.Posted = posted

  frame.Recycle = ns.RecycleView.Create(frame, function()
    Sell.ToggleRecycle()
  end)
  frame.Recycle:Hide()

  frame.PostScan = ns.PostScanView.Create(frame, function()
    Sell.ShowPostScan(false)
  end)
  frame.PostScan:Hide()

  -- The page title follows the view on top: Post my bags, Recycle, or Sell.
  for view, key in pairs({ PostScan = "sell_bags", Recycle = "sell_recycle" }) do
    frame[view]:HookScript("OnShow", function()
      ns.Shell.SetPage(key)
    end)
    frame[view]:HookScript("OnHide", function()
      ns.Shell.SetPage("sell")
    end)
  end
  Layout()

  -- Enter posts (or cancels the next undercut in the Recycle view).
  -- Every other key goes on to the game (movement, Escape, chat...).
  W.ScreenKeys(frame, function(_, key)
    -- Nothing picked: nothing to post, so Enter is the game's (the chat).
    local somethingToPost = state.selected or frame.Recycle:IsShown() or frame.PostScan:IsShown()
    if key == "ENTER" and ns.Config.Get("enterToPost") and somethingToPost then
      if frame.Recycle:IsShown() then
        ns.RecycleView.CancelNext()
      elseif frame.PostScan:IsShown() then
        ns.PostScanView.PostNext()
      else
        Sell.DoPost()
      end
      return true
    end
  end)

  frame:SetScript("OnShow", function()
    Layout()
    Sell.Refresh()
    UpdateRepostButton()
  end)
  frame:SetScript("OnHide", function()
    ns.Post.CancelPending()
    -- Closed or left: the next time Sell opens with nothing picked.
    state.selected, state.selectedIndex = nil, 0
    state.listings, state.modeOverride, state.afterPost = nil, nil, nil
    HidePosted()
  end)
  return frame
end

-- Post my bags (show = true), or back to selling item by item.
function Sell.ShowPostScan(show)
  if show == nil then
    show = not frame.PostScan:IsShown()
  end
  if show then
    if frame.Recycle:IsShown() then
      Sell.ToggleRecycle()
    end
    frame.Inset:Hide()
    frame.Details:Hide()
    frame.Empty:Hide()
    frame.Count:Hide()
    frame.PostScan:Show()
    Layout()
    ns.PostScan.SetSource(nil) -- opening it: My bags (the picker on top changes it to a list)
    ns.PostScan.SetPreview(false) -- and posting (the Preview box on top shows without posting)
    ns.PostScan.Start()
  else
    frame.PostScan:Hide()
    frame.Inset:Show()
    frame.Count:Show()
    frame.Details:SetShown(state.selected ~= nil)
    Layout()
    Sell.Refresh()
  end
end

function Sell.ToggleRecycle()
  if frame.PostScan:IsShown() then
    Sell.ShowPostScan(false)
  end
  if frame.Recycle:IsShown() then
    frame.Recycle:Hide()
    frame.Inset:Show()
    frame.Details:SetShown(state.selected ~= nil)
  else
    frame.Inset:Hide()
    frame.Details:Hide()
    frame.Empty:Hide()
    frame.Recycle:Show()
  end
  Layout()
end

---------------------------------------------------------------- events

local function IsVisible()
  return frame and frame:IsVisible()
end

ns.Events.On("Posted", function(job)
  if not IsVisible() then
    return
  end
  SetStatus("")
  if not (frame.PostScan:IsShown() or frame.Recycle:IsShown()) then
    ShowPosted(job)
  end
  local after = state.afterPost
  if after and after.key == job.entry.key then
    after.posted = true
    -- Normally the bags change right after this; if they changed just before, read the rest anyway.
    if C_Timer and C_Timer.After then
      C_Timer.After(1, function()
        if IsVisible() then
          Sell.Refresh()
          ReadRestOfPile()
        end
      end)
    end
  end
  UpdateKPIs()
end)

ns.Events.On("PostFailed", function(reason, _, detail)
  state.afterPost = nil
  if IsVisible() and reason ~= "cancelled" and reason ~= "closed" then
    SetStatus(ns.Post.FailText(reason, detail), 1, 0.3, 0.3)
  end
end)

ns.Events.On("PostNeedsConfirm", function()
  if IsVisible() then
    frame.Details.PostButton:SetText(L["CONFIRM_POST"])
    SetStatus(L["SERVER_ASKS_CONFIRM"], 1, 0.82, 0)
  end
end)

ns.Events.On("LedgerChanged", function()
  if IsVisible() then
    UpdateKPIs()
  end
end)

-- Your auctions as the game knows them: the cards of active auctions and gold to collect.
ns.Events.OnGame("OWNED_AUCTIONS_UPDATED", function()
  ownedKnown = true
  if IsVisible() then
    UpdateKPIs()
  end
end)

ns.Events.OnGame("AUCTION_HOUSE_CLOSED", function()
  ownedKnown = false
end)

ns.Events.On("ScanFinished", function()
  if not IsVisible() then
    return
  end
  -- New prices change the order (most valuable first). Keep the item you chose.
  local keepPrice = state.manualPrice
  Sell.Refresh()
  if state.selected and not keepPrice then
    Recompute()
  end
end)

ns.Events.OnGame("BAG_UPDATE_DELAYED", function()
  if not IsVisible() then
    return
  end
  Sell.Refresh()
  ReadRestOfPile()
  UpdateRepostButton()
end)

ns.Events.On("ScanProgress", function(page, pages)
  if frame then
    frame.ScanStatus:SetText(string.format(L["SCAN_PROGRESS"], page, pages))
  end
end)

ns.Events.On("ScanFinished", function()
  if frame then
    frame.ScanStatus:SetText("")
  end
end)