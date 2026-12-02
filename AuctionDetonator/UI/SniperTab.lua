-- AuctionDetonator: the Sniper tab. The engine sniffs the market inside the game's limit and lists
-- deals. You pick one (the best is picked for you) and press Enter:
--   * a single item: Enter buys it (one key, one purchase);
--   * a stack (commodity): Enter asks the real price, Enter again confirms.
-- Nothing is ever bought without your key press.
--
-- Fast buy (off by default, and off again when you leave the tab or close the auction house):
-- the deal under the mouse gets its listings, and one right-click buys it. Each right-click is
-- still your own click: one click, one purchase.
local _, ns = ...

local Tab = {}
ns.SniperTab = Tab

local L = ns.L
local W = ns.Widgets
local F = ns.Util.FormatMoney
local Plain = ns.Compat.Plain

local frame
local state = { selected = nil, listings = nil, buyQty = 0 }

-- The list the Sniper watches when you add an item and no list is chosen yet.
Tab.DEFAULT_LIST = "Sniper"

-- Offers: the option that switches each type of deal on or off.
local KIND_KEYS = ns.Sniper.KIND_KEYS


-- hold: seconds the line stays (a purchase's result is not covered at once by "deals of the last scan").
-- owner "purchase": the purchase mode's line (Trade/Purchase.lua).
local function SetStatus(text, r, g, b, hold, owner)
  if not frame then
    return
  end
  frame.Status:SetText(text or "")
  local muted = W.COLORS.muted
  frame.Status:SetTextColor(r or muted[1], g or muted[2], b or muted[3])
  state.statusUntil = hold and (time() + hold) or nil
  state.statusOwner = owner
end

-- The purchase mode's last line still shows (bought, gone): nothing picked by itself covers it.
local function PurchaseLineHeld()
  return state.statusOwner == "purchase" and time() < (state.statusUntil or 0)
end

local function NameOf(deal)
  if deal.itemKey and ns.AH.GetItemKeyInfo then
    local info = ns.AH.GetItemKeyInfo(deal.itemKey)
    local name = info and Plain(info.itemName)
    if name then
      return name, Plain(info.iconFileID), Plain(info.quality)
    end
  end
  local basics = ns.Compat.GetItemBasics(deal.itemID)
  if basics then
    return basics.name, basics.icon, basics.quality
  end
  return ns.Compat.ItemLook(deal.itemID)
end

-- While it runs: the round reading now and how many items it read so far, how many the last round
-- read, and the deals. On a big auction house a round takes a while: the count shows it works.
local function RunningStatus()
  local p = ns.Sniper.GetProgress()
  if p.holding then
    return L["SNIPER_HOLD"] -- 30 s at most: the rest of the line comes back after
  end
  local parts = {}
  local readNow, readOf = nil, nil
  if ns.AH.ReadAllProgress then
    readNow, readOf = ns.AH.ReadAllProgress()
  end
  if readNow then
    parts[#parts + 1] = string.format(L["SNIPER_READ_ALL"], readNow, readOf)
  elseif p.waitingScan then
    parts[#parts + 1] = L["SNIPER_WAIT_SCAN"]
  elseif p.busy and p.kind ~= "newest" then
    parts[#parts + 1] = string.format(L["SNIPER_ROUND_READING"], p.round + 1, p.reading)
  end
  if p.lastKind == "newest" then
    parts[#parts + 1] = string.format(L["SNIPER_ROUND_NEW"], p.round, p.lastNew or 0, p.totalNew or 0)
    local whole = ns.AH.MarketNowInfo and ns.AH.MarketNowInfo()
    if whole then
      parts[#parts + 1] = string.format(L["SNIPER_WHOLE"], whole.items, math.floor((time() - whole.at) / 60))
    end
  elseif p.lastCount then
    parts[#parts + 1] = string.format(L["SNIPER_ROUND_DONE"], p.round, p.lastCount)
  end
  parts[#parts + 1] = string.format(L["SNIPER_DEALS_COUNT"], #ns.Sniper.GetAllDeals(), ns.Sniper.CountAll())
  return table.concat(parts, " ")
end

-- WoW: Forever, the whole market: the round in flight (items read so far, pages, seconds; with the
-- market's size known, how far: "x of N items"), then the last round and when the next one goes.
local function ForeverProgress(p)
  local total = ns.GetMarketDB().lastFullCount
  if p.busy then
    local elapsed = math.max(0, math.floor(GetTime() - (p.roundStartedAt or GetTime())))
    if total and total > 0 then
      local fill = math.min(1, p.reading / total)
      return fill, string.format(L["SNIPER_BAR_ROUND_PERCENT"], p.round + 1, math.floor(fill * 100), p.reading, total,
        p.pages, elapsed)
    end
    return 0, string.format(L["SNIPER_BAR_ROUND_ROWS"], p.round + 1, p.reading, p.pages, elapsed)
  end
  if p.lastKind == "full" and p.lastCount then
    local nextIn = math.max(0, math.ceil((p.nextAt or GetTime()) - GetTime()))
    return 1, string.format(L["SNIPER_BAR_ROUND_DONE"], p.round, p.lastCount, math.floor((p.lastDuration or 0) + 0.5),
      nextIn)
  end
  return nil
end

-- Where the Sniper is, for the bar at the bottom. TBC, Classic Era: the whole auction house asked,
-- then read (the first round, the slow one), then fast looks at the newest auctions until the game
-- allows the next whole read (every 15 minutes; the bar fills up to it). WoW: Forever: each round
-- reads every page (ForeverProgress). Paused for a purchase or another screen's search: it says so.
-- Returns fill (0 to 1) and its text, or nil: no bar (stopped, a list or a filter).
function Tab.Progress()
  if not ns.Sniper.IsRunning() then
    return nil
  end
  local progress = ns.Sniper.GetProgress()
  if progress.whole and progress.suspended then
    return 0, L["SNIPER_BAR_BUYING"]
  elseif progress.whole and progress.paused then
    return 0, L["SNIPER_BAR_PAUSED"]
  end
  if not ns.AH.legacy then
    if not progress.whole then
      return nil
    end
    return ForeverProgress(progress)
  end
  local asking = ns.AH.AskingAll and ns.AH.AskingAll()
  if asking then
    return 0, string.format(L["SNIPER_BAR_ASKING"], asking)
  end
  local done, of, since = ns.AH.ReadAllProgress()
  if done and of and of > 0 then
    return done / of, string.format(L["SNIPER_BAR_READING"], math.floor(done * 100 / of), done, of,
      math.max(0, time() - (since or time())))
  end
  local p = ns.Sniper.GetProgress()
  if p.kind ~= "newest" and p.lastKind ~= "newest" then
    return nil
  end
  local every = ns.AH.FULL_EVERY or 900
  local wait = math.min(every, ns.AH.FullScanWait and ns.AH.FullScanWait() or 0)
  if wait <= 0 then
    return 1, string.format(L["SNIPER_BAR_FULL_NEXT"], p.round)
  end
  local whole = ns.AH.MarketNowInfo and ns.AH.MarketNowInfo()
  return 1 - wait / every, string.format(L["SNIPER_BAR_NEWEST"], p.round, whole and tostring(whole.items) or "?",
    math.ceil(wait / 60))
end

local function UpdateBar()
  local bar = frame.Bar
  if not bar then
    return
  end
  local fill, text = Tab.Progress()
  frame.Status:ClearAllPoints()
  frame.Status:SetPoint("BOTTOMLEFT", 6, 3)
  if not fill then
    bar:Hide()
    frame.Status:SetPoint("BOTTOMRIGHT", -6, 3)
    return
  end
  bar:Show()
  frame.Status:SetPoint("BOTTOMRIGHT", bar, "BOTTOMLEFT", -10, 0)
  local width = bar:GetWidth() - 2
  bar.Fill:SetWidth(math.max(1, width * math.max(0, math.min(1, fill))))
  if fill > 0 then
    bar.Fill:Show()
  else
    bar.Fill:Hide()
  end
  bar.Text:SetText(text)
end

-- The line tells how the rounds go, except while a purchase owns it (Trade/Purchase.lua) or a message
-- is still held (before, the end of a round covered a failed purchase's reason at once).
local function UpdateRunButton()
  local running = ns.Sniper.IsRunning()
  frame.RunButton:SetText(running and L["SNIPER_STOP"] or L["SNIPER_START"])
  if running and not ns.Purchase.IsActive() and time() >= (state.statusUntil or 0) then
    SetStatus(RunningStatus())
  end
  UpdateBar()
end

---------------------------------------------------------------- buying

-- The quality's name ("Uncommon"), from the game.
local function QualityName(quality)
  return quality and _G["ITEM_QUALITY" .. quality .. "_DESC"] or nil
end

local DASH = "\226\128\148" -- an em dash: not known (never a 0 that was not measured)

local function ShowBuyPanel()
  local p = frame.Buy
  local deal = state.selected
  local C = W.COLORS
  if not deal then
    p.Name:SetText(L["SNIPER_PICK"])
    p.Name:SetTextColor(C.muted[1], C.muted[2], C.muted[3])
    p.Sub:SetText("")
    p.Icon:Hide()
    p.Savings:Hide()
    p.Details.price:SetText(DASH)
    p.Details.worth:SetText(DASH)
    p.Off:SetText(DASH)
    p.Info:SetText("")
    p.Button:Disable()
    p.ItemPage:Disable()
    p.AddList:Disable()
    return
  end
  local name, icon, quality = NameOf(deal)
  p.Name:SetText(name)
  p.Name:SetTextColor(W.QualityColor(quality))
  p.Icon:SetTexture(icon or 134400)
  p.Icon:Show()
  p.ItemPage:Enable()
  p.AddList:Enable()
  local tags = deal.profits and ns.Opportunities.TagText(deal.profits) or ""
  local qualityName = QualityName(quality)
  p.Sub:SetText((qualityName and (qualityName .. "  ") or "") .. tags)
  p.Savings:Show()
  if deal.jackpot then
    p.Savings:Set(L["SNIPER_JACKPOT"], "ok")
  else
    p.Savings:Set(L["SNIPER_SAVINGS"], "accent")
  end
  local worth = Tab.WorthOf(deal)
  local off = Tab.DiscountOf(deal)
  p.Details.price:SetText(ns.Util.FormatMoneyShort(deal.price))
  p.Details.worth:SetText(worth and worth > 0 and ns.Util.FormatMoneyShort(worth) or DASH)
  p.Off:SetText(off and string.format(L["SNIPER_OFF"], off) or DASH)
  if state.listings then
    local units = math.min(state.buyQty, state.buyLimit or state.buyQty)
    local info = string.format(L["SNIPER_BUY_INFO"], units, F(deal.maxPrice), F(worth))
    if state.buyQty > units then
      info = info .. "\n" .. string.format(L["SNIPER_BUY_MORE"], state.buyQty)
    end
    if deal.jackpot then
      info = "|cffffd100" .. L["SNIPER_JACKPOT"] .. "|r\n" .. info
    end
    p.Info:SetText(info)
    p.Button:SetText(deal.jackpot and L["SNIPER_BUY_MAX"] or L["SNIPER_BUY_ONE"])
    p.Button:SetEnabled(state.buyQty > 0)
  else
    p.Info:SetText(L["SNIPER_WAIT_LISTINGS"])
    p.Button:Disable()
  end
end

-- How many to buy at most: what sells in a few hours, else one stack. Never "all of it" by
-- surprise: a player asked for linen at 18c and got 128 of them. The box changes it.
function Tab.DefaultLimit(deal)
  local suggested = ns.DB.SuggestedQuantity(deal.itemID)
  local stack = C_Item and C_Item.GetItemMaxStackSizeByID and tonumber(ns.Compat.Plain(C_Item.GetItemMaxStackSizeByID(deal.itemID)))
  return math.max(1, math.floor(suggested or stack or 20))
end

-- How many units from others are at or under the deal price.
local CheapUnits = ns.Purchase.CheapUnits

-- The tooltip of a deal row, with its random bonus and stats (W.SetItemTooltip). Once the listings
-- came (a click, or fast buy), the cheapest listing's own link is used.
local function RowTooltip(row)
  local deal = row.data
  if not deal then
    return
  end
  GameTooltip:SetOwner(row, "ANCHOR_RIGHT")
  W.SetItemTooltip(GameTooltip, deal.itemID, deal.itemKey, deal.link)
  if ns.Config.Get("fastBuy") == true then
    GameTooltip:AddLine(L["SNIPER_FAST_HOVER"], 0.2, 1, 0.2, true)
  end
  GameTooltip:Show()
  if not deal.link then
    W.FetchBonusOnHover(row, deal.itemKey, function()
      RowTooltip(row)
    end)
  end
end

-- Where each column starts (the Item column starts at 0) until W.AutoColumns fits them to their
-- text. No Off and no Profit columns: the margin buttons filter by the discount, and the list is
-- sorted by profit.
Tab.COLUMNS = { price = 176, worth = 240, edge = 304, sold = 352, onSale = 400, type = 446, typeWidth = 64 }

-- How much under its worth a deal is, in whole percent; nil when its worth is not known.
function Tab.DiscountOf(deal)
  local worth = Tab.WorthOf(deal)
  if not (worth and worth > 0 and deal.price) then
    return nil
  end
  local off = math.floor((1 - deal.price / worth) * 100 + 0.5)
  return off > 0 and off or nil
end

-- The types switched on (the AH, NPC and DE buttons): { ah = true, vendor = true, de = true }.
function Tab.EnabledKinds()
  return ns.Sniper.EnabledKinds()
end

-- What one is worth, by the types you switched on: the most profitable of them (only NPC on: what
-- an NPC pays, even when disenchanting it pays more). Returns the value and its type ("ah",
-- "vendor", "de"). The Sniper's margin goes by the same worth (Sniper.WorthOf, Sniper.Shows): what
-- the Off column says is what the margin buttons filter.
function Tab.WorthOf(deal)
  return ns.Sniper.WorthOf(deal)
end

-- The price key of a deal: a random bonus has its own prices and sales.
function Tab.PriceKey(deal)
  local suffix = ns.Compat.KeyVariant(deal.itemKey, deal.itemID)
  return suffix ~= 0 and ns.DB.PriceKey(deal.itemID, suffix) or deal.itemID
end

-- Opens the deal's item page in Buy's Search view (its Back button comes back to the offers).
function Tab.OpenItemPage(deal)
  if not (deal and ns.BuyHub and ns.BuyTab.OpenItem) then
    return
  end
  ns.BuyHub.ShowView("search")
  ns.BuyTab.OpenItem(deal.itemKey, deal.itemID, "offers")
end

function Tab.Select(deal)
  if ns.Purchase.IsActive() and not ns.Purchase.StepOf(deal) then
    ns.Purchase.Cancel() -- you picked another deal: that purchase ends
  end
  state.selected, state.listings, state.buyQty = deal, nil, 0
  state.buyLimit = deal and Tab.DefaultLimit(deal) or nil
  if frame and frame.Buy and frame.Buy.Limit then
    frame.Buy.Limit:SetText(state.buyLimit and tostring(state.buyLimit) or "")
  end
  frame.List:Refresh()
  ShowBuyPanel()
  if not deal then
    return
  end
  deal.new = nil
  -- One search for the picked deal: a newer pick replaces one still waiting, and it goes first in
  -- the queue (moving the mouse over many deals with fast buy on queued a search for each).
  ns.ItemSearch.Search(deal.itemKey, nil, function(listings)
    if state.selected ~= deal then
      return
    end
    local afterBuy = deal.refreshList
    -- The search failed (no answer): that is no proof the deal is gone. Search once more, and
    -- never drop the deal (or mark the item gone) on a search that did not answer. A purchase of it
    -- searches by itself (Trade/Purchase.lua).
    if listings == nil then
      if ns.Purchase.StepOf(deal) then
        return
      end
      if not deal.searchRetried then
        deal.searchRetried = true
        Tab.Select(deal)
      else
        deal.searchRetried = nil
        SetStatus(L["SEARCH_FAILED"], 1, 0.3, 0.3)
      end
      return
    end
    deal.searchRetried = nil
    state.listings, state.listingsAt = listings, GetTime()
    for _, listing in ipairs(state.listings) do
      if listing.itemLink then
        deal.link = listing.itemLink -- the cheapest listing: its exact bonus for the tooltip
        break
      end
    end
    -- The mouse is still on this deal: its tooltip gets the exact bonus now.
    local owner = GameTooltip.GetOwner and GameTooltip:GetOwner()
    if deal.link and owner and owner.data == deal and GameTooltip:IsShown() then
      RowTooltip(owner)
    end
    state.buyQty = CheapUnits(state.listings, deal.maxPrice)
    if state.buyQty == 0 then
      ns.Sniper.RemoveDeal(deal.key)
      ns.Sniper.ForgetScanDeal(deal, state.listings) -- the last scan's copy is gone too
      ns.Sniper.Suppress(deal) -- the next rounds' answers can be older than this search
      if state.armed == deal then
        SetStatus(L["SNIPER_GONE"], 1, 0.3, 0.3) -- you tried: someone was faster
      elseif not afterBuy and not PurchaseLineHeld() then
        -- Only picked (the best deal is picked by itself): no "too late" for a purchase never tried.
        SetStatus(string.format(L["SNIPER_NOT_ON_SALE"], NameOf(deal) or "?"), nil, nil, nil, 6)
      end
    elseif state.armed == deal then
      -- You right-clicked before its listings came: now one right-click (or Enter) buys.
      SetStatus(string.format(L["SNIPER_FAST_READY"], F(deal.price)), 0.2, 1, 0.2, 6)
    end
    state.armed = nil
    -- Bought from it: the list shows what is left (the price database learned it from this search).
    if deal.refreshList then
      deal.refreshList = nil
      ns.Events.Fire("SniperChanged")
    end
    ShowBuyPanel()
  end, { slot = "sniper-pick", front = true })
end

-- One key press (or click): the purchase mode takes it (Trade/Purchase.lua): the Sniper pauses, the
-- item is bought at your price (searched first when its listings are old), and a failure searches it
-- again. capPrice (fast buy): buy only at the price on the list or less. If those are gone (someone
-- was faster), nothing is bought: never the next listing, which can cost much more.
function Tab.BuyKey(capPrice)
  local deal = state.selected
  if not deal then
    return
  end
  local pending = ns.Buy.GetPending()
  -- Only a purchase of this deal: a bid (Ending bids) or another item is dropped, never confirmed.
  if pending and pending.total and not pending.confirmed and (pending.kind == "bid" or pending.itemID ~= deal.itemID) then
    ns.Buy.Cancel()
  end
  -- The deal being bought, kept: the engine takes it off the list when the purchase ends, before
  -- this tab hears of it (then it could not search it again).
  state.buyingDeal = deal
  ns.Purchase.Press(deal, { name = NameOf(deal), listings = state.listings, listingsAt = state.listingsAt,
    cap = capPrice, limit = state.buyLimit })
end

---------------------------------------------------------------- fast buy

-- Fast buy is saved (Config fastBuy): on until you switch it off, also after a /reload and when you
-- come back to the auction house.
local function SetFastBuy(on)
  ns.Config.Set("fastBuy", on == true)
  if frame and frame.FastBuy then
    frame.FastBuy:SetChecked(on == true)
  end
end
Tab.SetFastBuy = SetFastBuy

function Tab.IsFastBuy()
  return ns.Config.Get("fastBuy") == true
end

-- A right-click on a deal with fast buy on. MUST run from the click.
function Tab.FastBuy(deal)
  if not (ns.Config.Get("fastBuy") == true and deal) then
    return false
  end
  if state.selected and state.selected.key == deal.key and state.listings then
    Tab.BuyKey(deal.price) -- the price on the list, never more
    return true
  end
  -- A stack goes out in this click, also before its listings came (one right-click buys).
  if ns.Purchase.CanStartBlind(deal) then
    if not (state.selected and state.selected.key == deal.key) then
      Tab.Select(deal)
    end
    Tab.BuyKey(deal.price)
    return true
  end
  -- The game buys a single item only by its auction id, and only from a click: the listings must
  -- be here first. They load while the mouse is on the deal; if not yet, this click asks for them
  -- first in the queue, and the panel says when one right-click (or Enter) buys.
  if not (state.selected and state.selected.key == deal.key) then
    Tab.Select(deal)
  end
  state.armed = state.selected
  SetStatus(L["SNIPER_FAST_WAIT"])
  return true
end

---------------------------------------------------------------- building

-- The shopping list the Sniper watches, or nil for the whole market.
local function CurrentList()
  local name = ns.Config.Get("sniperList")
  if name and ns.Lists.Get(name) then
    return name
  end
  return nil
end
Tab.CurrentList = CurrentList

local function CurrentQuery()
  local list = CurrentList()
  local query = list and {} or ns.FilterPanel.GetQuery(frame.Filters)
  query.text = "" -- the search box only filters the list shown (Tab.Deals)
  query.list = list
  query.fromTab = true -- every round follows what the tab shows (Sniper.SetQueryProvider)
  return query
end

local function Toggle()
  if ns.Sniper.IsRunning() then
    ns.Sniper.Stop()
    SetStatus(L["SNIPER_STOPPED"])
  elseif ns.ahOpen then
    frame.Filters:Hide()
    frame.SearchBox:ClearFocus()
    local ok, why = ns.Sniper.Start(CurrentQuery())
    if not ok and why == "empty" then
      SetStatus(L["SNIPER_LIST_EMPTY"], 1, 0.3, 0.3)
    end
  else
    SetStatus(L["SCAN_NEED_AH"], 1, 0.3, 0.3)
  end
  UpdateRunButton()
end

---------------------------------------------------------------- the watched list (targets)

local function ShowSideView(view)
  frame.Buy:SetShown(view == "buy")
  frame.Targets:SetShown(view == "list")
  frame.SideView:SetValue(view)
end
Tab.ShowSideView = ShowSideView

local function RefreshTargets()
  if not frame then
    return
  end
  local t = frame.Targets
  local list = CurrentList()
  t.Name:SetText(list or L["SNIPER_LIST_NONE"])
  t.Back:SetShown(t.mode == "search")
  if t.mode == "search" then
    t.List:SetData(t.results or {}, true)
  else
    t.List:SetData(list and ns.Lists.Get(list).items or {}, true)
  end
end

local function InList(itemID)
  local list = CurrentList()
  for _, entry in ipairs(list and ns.Lists.Get(list).items or {}) do
    if entry.id == itemID then
      return true
    end
  end
  return false
end

local function UpdateTargetButton()
  local list = CurrentList()
  frame.TargetButton:SetText(list and string.format(L["SNIPER_TARGET_LIST"], list) or L["SNIPER_TARGET_MARKET"])
  frame.FilterButton:SetEnabled(list == nil)
end

-- false or a list name. A running Sniper starts again on the new target.
local function SetList(name)
  ns.Config.Set("sniperList", name or false)
  UpdateTargetButton()
  RefreshTargets()
  if name then
    ShowSideView("list")
  end
  if ns.Sniper.IsRunning() then
    ns.Sniper.Stop()
    Toggle()
  elseif frame and frame:IsVisible() then
    Tab.Refresh() -- stopped: the deals shown follow what it watches too
  end
end
Tab.SetList = SetList

function Tab.ShowTargetMenu(owner)
  local items = { { label = L["SNIPER_TARGET_MARKET"], onClick = function()
    SetList(false)
  end } }
  for _, name in ipairs(ns.Lists.Names()) do
    items[#items + 1] = { label = name, onClick = function()
      SetList(name)
    end }
  end
  items[#items + 1] = { label = L["SNIPER_LIST_NEW"], onClick = function()
    ns.Dialogs.Ask(L["LIST_NEW_PROMPT"], function(text)
      local name = (text or ""):gsub("^%s+", ""):gsub("%s+$", "")
      if ns.Lists.Create(name) then
        SetList(name)
      end
    end)
  end }
  items[#items + 1] = { label = L["LISTS_MANAGE"], onClick = function()
    ns.ListsWindow.Show(CurrentList())
  end }
  return W.PopupMenu(owner, items)
end

-- Puts an item in the watched list (the "Sniper" list when none is chosen).
function Tab.AddToList(itemID)
  local list = CurrentList()
  if not list then
    list = Tab.DEFAULT_LIST
    ns.Lists.Create(list)
    ns.Lists.Add(list, itemID, 1)
    SetList(list)
  else
    ns.Lists.Add(list, itemID, 1)
  end
  SetStatus(string.format(L["SNIPER_LIST_ADDED"], ns.Search.NameOf(itemID) or ("item:" .. itemID), list), 0.2, 1, 0.2)
  return list
end

-- A name (typos are fine) or an item link.
local function ItemIDFromLink(link)
  return type(link) == "string" and tonumber(link:match("item:(%d+)")) or nil
end

-- The List panel's search: a link adds at once; a name searches the auction house (and the
-- names the addon knows), and every result gets a "+ Add" button.
function Tab.SearchToAdd(text)
  text = (text or ""):gsub("^%s+", ""):gsub("%s+$", "")
  if text == "" then
    return
  end
  local linked = ItemIDFromLink(text)
  if linked then
    Tab.AddToList(linked)
    return
  end
  local t = frame.Targets
  local function Show(results)
    local rows, seen = {}, {}
    for _, row in ipairs(results or {}) do
      if row.itemID and not seen[row.itemID] then
        seen[row.itemID] = true
        rows[#rows + 1] = { isSearch = true, itemID = row.itemID, price = row.minPrice }
      end
    end
    for _, match in ipairs(ns.Search.FindInCatalog(text, 20, 300)) do
      if not seen[match.itemID] then
        seen[match.itemID] = true
        rows[#rows + 1] = { isSearch = true, itemID = match.itemID }
      end
    end
    t.mode, t.results = "search", rows
    RefreshTargets()
    ShowSideView("list")
    SetStatus(#rows > 0 and string.format(L["RESULTS_X"], #rows) or string.format(L["SNIPER_LIST_UNKNOWN"], text),
      1, 0.82, 0)
  end
  if ns.ahOpen and not ns.Sniper.IsRunning() then
    SetStatus(L["SEARCHING"])
    ns.Market.Search({ text = text }, Show)
  else
    Show(nil) -- the Sniper owns the auction house while it runs: names the addon knows only
  end
end

function Tab.AddByName(text)
  text = text or ""
  local itemID = tonumber(text:match("item:(%d+)"))
  if not itemID and text ~= "" then
    local best = ns.Search.FindInCatalog(text, 1, 300)[1]
    itemID = best and best.itemID
  end
  if not itemID then
    SetStatus(string.format(L["SNIPER_LIST_UNKNOWN"], text), 1, 0.3, 0.3)
    return nil
  end
  return Tab.AddToList(itemID)
end

local function BuildTargets(side)
  local t = CreateFrame("Frame", nil, side)
  t:SetPoint("TOPLEFT", 0, -40)
  t:SetPoint("BOTTOMRIGHT")
  t:Hide()
  t.Name = W.Text(t, "GameFontNormal", "", "CENTER")
  t.Name:SetPoint("TOP", 0, -4)
  t.Name:SetWidth(230)
  t.Name:SetTextColor(1, 0.6, 0.05)

  local add = CreateFrame("EditBox", nil, t, "InputBoxTemplate")
  add:SetSize(214, 20)
  add:SetPoint("TOP", t.Name, "BOTTOM", 4, -8)
  add:SetAutoFocus(false)
  add:SetScript("OnEnterPressed", function(self)
    Tab.SearchToAdd(self:GetText())
    self:ClearFocus()
  end)
  add:SetScript("OnEscapePressed", add.ClearFocus)
  W.Tooltip(add, L["SNIPER_LIST_ADD"], L["SNIPER_LIST_ADD_TIP"])
  t.Add = add
  local addLabel = W.Text(t, "GameFontDisableSmall", L["SNIPER_LIST_ADD"])
  addLabel:SetPoint("BOTTOMLEFT", add, "TOPLEFT", -4, 1)
  t.mode = "list"
  t.Back = W.Button(t, L["SNIPER_LIST_BACK"], 90, 16, function()
    t.mode, t.results = "list", nil
    add:SetText("")
    RefreshTargets()
  end)
  t.Back:SetPoint("BOTTOMRIGHT", add, "TOPRIGHT", 0, 1)
  t.Back:Hide()

  t.List = W.ScrollList(t, 34, 7, function(row)
    row.Icon = row:CreateTexture(nil, "ARTWORK")
    row.Icon:SetSize(24, 24)
    row.Icon:SetPoint("LEFT", 0, 0)
    row.Name = W.ItemText(row, "GameFontHighlightSmall")
    row.Name:SetPoint("TOPLEFT", row.Icon, "TOPRIGHT", 4, 0)
    row.Name:SetWidth(170)
    row.Now = W.Text(row, "GameFontDisableSmall")
    row.Now:SetPoint("BOTTOMLEFT", row.Icon, "BOTTOMRIGHT", 4, 0)
    row.Target = W.Button(row, "", 84, 16, function(self)
      local entry = self:GetParent().data
      if entry and entry.isSearch then
        Tab.AddToList(entry.itemID) -- a search result: add it
        RefreshTargets()
        return
      end
      local list = CurrentList()
      if not (entry and list) then
        return
      end
      local name = ns.Search.NameOf(entry.id) or ("item:" .. entry.id)
      ns.Dialogs.AskMoney(string.format(L["SNIPER_LIST_TARGET_PROMPT"], name), entry.target, function(price)
        ns.Lists.SetTarget(list, entry.id, price) -- no price: no target
      end, true)
    end)
    row.Target:SetPoint("BOTTOMRIGHT", -2, 0)
    W.Tooltip(row.Target, L["SNIPER_LIST_SET_TARGET"], L["SNIPER_LIST_TARGET_TIP"])
    row.Remove = W.Button(row, "x", 18, 16, function(self)
      local entry = self:GetParent().data
      local list = CurrentList()
      if entry and list then
        ns.Lists.Remove(list, entry.id)
      end
    end)
    row.Remove:SetPoint("TOPRIGHT", -2, 0)
  end, function(row, entry)
    local itemID = entry.isSearch and entry.itemID or entry.id
    local basics = ns.Compat.GetItemBasics(itemID)
    row.Icon:SetTexture(basics and basics.icon or ns.Compat.ItemIcon(itemID) or 134400)
    row.Name:SetText(ns.Search.NameOf(itemID) or (basics and basics.name) or ("item:" .. itemID))
    if basics and basics.quality then
      row.Name:SetTextColor(W.QualityColor(basics.quality))
    end
    row.Remove:SetShown(not entry.isSearch)
    if entry.isSearch then
      -- A search result: the price now, and "+ Add" (or "in the list").
      row.Now:SetText(entry.price and string.format(L["SNIPER_LIST_NOW"], F(entry.price)) or L["SNIPER_LIST_OFF_SALE"])
      local added = InList(itemID)
      row.Target:SetText(added and ("|cff40ff40" .. L["SNIPER_LIST_IN"] .. "|r") or L["SNIPER_LIST_ADD_BUTTON"])
      row.Target:SetEnabled(not added)
      return
    end
    row.Target:SetEnabled(true)
    local now, unsure = ns.Sniper.PriceNow(entry.id)
    if now then
      local hit = entry.target and now <= entry.target
      if hit and unsure then
        -- The market says so; the search of the item has not yet: not green, and it says "checking"
        -- (14/11/2026: green here with an empty deals list looked like a deal the Sniper missed).
        row.Now:SetText(string.format(L["SNIPER_LIST_NOW"], F(now)) .. " |cffffd100[" .. L["PURCHASE_TAG_VERIFY"] .. "]|r")
      else
        row.Now:SetText((hit and "|cff40ff40" or "") .. string.format(L["SNIPER_LIST_NOW"], F(now)) .. (hit and "|r" or ""))
      end
    elseif now == false then
      row.Now:SetText(L["SNIPER_LIST_OFF_SALE"])
    else
      row.Now:SetText("")
    end
    row.Target:SetText(entry.target and F(entry.target) or L["SNIPER_LIST_SET_TARGET"])
  end)
  t.List:SetPoint("TOPLEFT", add, "BOTTOMLEFT", -6, -8)
  t.List:SetPoint("BOTTOMRIGHT", t, "BOTTOMRIGHT", -6, 48)

  local hint = W.Text(t, "GameFontDisableSmall", L["SNIPER_LIST_HINT"])
  hint:SetPoint("BOTTOM", 0, 8)
  hint:SetWidth(226)
  hint:SetWordWrap(true)
  return t
end

local function UpdateFilterButton()
  local count = ns.FilterPanel.Summary(frame.Filters)
  frame.FilterButton:SetText(count > 0 and string.format(L["FILTERS_X"], count) or L["FILTERS"])
end

function Tab.Create(parent)
  frame = CreateFrame("Frame", nil, parent)
  Tab.frame = frame
  local C = W.COLORS

  -- The ribbon (31/10/2026 design): what the Sniper watches and the deals of each type, the minimum
  -- discount, and Start / Stop. How the run goes is the line at the bottom.
  local ribbon = CreateFrame("Frame", nil, frame)
  ribbon:SetPoint("TOPLEFT", 0, 0)
  ribbon:SetPoint("TOPRIGHT", 0, 0)
  ribbon:SetHeight(66)
  W.Skin(ribbon, C.panel, C.border, true)
  frame.Ribbon = ribbon
  local statusCaption = W.Caption(ribbon, L["SNIPER_RIBBON_STATUS"])
  statusCaption:SetPoint("TOPLEFT", 12, -10)

  -- What the Sniper watches: the whole market, or one of your lists (exact items, fast rounds).
  frame.TargetButton = W.Button(ribbon, L["SNIPER_TARGET_MARKET"], 170, 26, function(self)
    Tab.ShowTargetMenu(self)
  end)
  frame.TargetButton:SetPoint("LEFT", ribbon, "TOPLEFT", 12, -42)
  W.DropdownArrow(frame.TargetButton)
  W.Tooltip(frame.TargetButton, L["SNIPER_TARGET_TITLE"], L["SNIPER_TARGET_TIP"])

  -- The types, always in sight, with how many deals each has: AH (buy, post again), NPC (sell to a
  -- vendor), DE (disenchant). A click switches one on or off.
  frame.Kinds = {}
  local previousKind = frame.TargetButton
  for _, kind in ipairs(ns.Opportunities.KINDS) do
    local key = KIND_KEYS[kind]
    local label = ns.Opportunities.COLORS[kind] .. L["TAG_" .. string.upper(kind)] .. "|r"
    local chip = W.Button(ribbon, label, 64, 26,
      function(self)
        ns.Config.Set(key, not ns.Config.Get(key))
        W.SetSelected(self, ns.Config.Get(key))
        Tab.Refresh()
      end)
    chip:SetPoint("LEFT", previousKind, "RIGHT", previousKind == frame.TargetButton and 10 or 6, 0)
    chip.label = label -- the count of deals of this type goes after it (Tab.Refresh)
    W.SetSelected(chip, ns.Config.Get(key))
    W.Tooltip(chip, L["TAG_" .. string.upper(kind)], L["KABOOM_KIND_" .. string.upper(kind) .. "_TIP"])
    frame.Kinds[kind] = chip
    previousKind = chip
  end

  -- One button: a click starts or stops sniffing; a right-click runs one round right now.
  -- ("Start sniffing" and "Sniff now" side by side looked like the same thing.)
  frame.RunButton = W.Button(ribbon, L["SNIPER_START"], 140, 32, function(_, mouse)
    if mouse == "RightButton" then
      if not ns.Sniper.RoundNow() then
        Toggle()
      end
    else
      Toggle()
    end
  end)
  frame.RunButton:RegisterForClicks("LeftButtonUp", "RightButtonUp")
  frame.RunButton.style = "primary" -- the main action of the screen: orange
  frame.RunButton:SetPoint("RIGHT", ribbon, "TOPRIGHT", -12, -42)
  W.Tooltip(frame.RunButton, L["SNIPER_TITLE"], L["SNIPER_RUN_TIP"])
  -- Start / Stop: wide enough for the longer of the two words in this language.
  local measure = ns.Widgets.Readable(frame:CreateFontString(nil, "OVERLAY", W.FontFor("GameFontHighlight")))
  local runWidth = 0
  for _, key in ipairs({ "SNIPER_START", "SNIPER_STOP" }) do
    measure:SetText(L[key])
    runWidth = math.max(runWidth, measure:GetStringWidth() or 0)
  end
  measure:Hide()
  frame.RunButton.minWidth = math.max(130, math.ceil(runWidth) + 32) -- the same width for Start and Stop
  frame.RunButton:SetWidth(frame.RunButton.minWidth)

  -- Margin presets: the bigger the margin, the shorter the list.
  local margins = {}
  for _, value in ipairs(ns.Sniper.MARGINS) do
    margins[#margins + 1] = { value = value, label = string.format(L["SNIPER_MARGIN"], math.floor(value * 100 + 0.5)),
      tip = L["SNIPER_MARGIN_TIP"] }
  end
  frame.Margin = W.Segmented(ribbon, 34, margins, function(value)
    ns.Config.Set("sniperMinDiscount", value)
    Tab.Refresh()
  end, true)
  frame.Margin:SetPoint("RIGHT", frame.RunButton, "LEFT", -16, 0)
  frame.MarginLabel = W.Caption(ribbon, L["SNIPER_RIBBON_MARGIN"])
  frame.MarginLabel:SetPoint("BOTTOMLEFT", frame.Margin, "TOPLEFT", 2, 9)

  -- The deals (left) and the Quick buy panel (right).
  local side = CreateFrame("Frame", nil, frame)
  side:SetPoint("TOPRIGHT", ribbon, "BOTTOMRIGHT", 0, -8)
  side:SetPoint("BOTTOMRIGHT", 0, 20)
  side:SetWidth(252)
  W.Skin(side, C.panel, C.border, true)
  local main = CreateFrame("Frame", nil, frame)
  main:SetPoint("TOPLEFT", ribbon, "BOTTOMLEFT", 0, -8)
  main:SetPoint("BOTTOMRIGHT", side, "BOTTOMLEFT", -8, 0)
  W.Skin(main, C.panel, C.border, true)
  frame.Main, frame.Side = main, side

  -- The deals' toolbar: a name to watch, the Sieve (filters), only what you can disenchant, every
  -- type, and how many deals there are. (130 wide: "All types" in Spanish and French needs the room.)
  local box = CreateFrame("EditBox", nil, main, "SearchBoxTemplate")
  box:SetHeight(24)
  box:SetWidth(130)
  box:SetPoint("TOPLEFT", 18, -10)
  box:SetAutoFocus(false)
  -- It filters the deals shown as you type. Before, it was the name the Sniper watched, read only
  -- when Start was pressed (Enter even stopped a running Sniper): typing showed nothing.
  box:SetScript("OnEnterPressed", function(self)
    self:ClearFocus()
  end)
  box:HookScript("OnTextChanged", function()
    if frame and frame:IsVisible() then
      Tab.Refresh()
    end
  end)
  frame.SearchBox = box
  W.Tooltip(box, L["SNIPER_TITLE"], L["SNIPER_SEARCH_TIP"])
  frame.FilterButton = W.Button(main, L["FILTERS"], 80, 24, function()
    frame.Filters:SetShown(not frame.Filters:IsShown())
  end)
  frame.FilterButton:SetPoint("LEFT", box, "RIGHT", 8, 0)
  -- DE deals only for what one of your enchanters can disenchant (on), or every DE deal (off).
  frame.DEMine = W.Checkbox(main, L["SNIPER_DE_MINE"], function()
    return ns.Config.Get("sniperDEMine") ~= false
  end, function(value)
    ns.Config.Set("sniperDEMine", value)
    ns.Sniper.Rejudge()
    Tab.Refresh()
  end)
  frame.DEMine:SetPoint("LEFT", frame.FilterButton, "RIGHT", 10, 0)
  frame.DEMine.Label:SetFontObject(W.FontFor("GameFontHighlightSmall"))
  W.Tooltip(frame.DEMine, L["SNIPER_DE_MINE"], L["SNIPER_DE_MINE_TIP"])
  -- Every type of every item (as up to v0.21.29: slower on a big market), or only the types that are
  -- on (the default: a type switched off costs nothing). Burzum's report, 12/11/2026.
  frame.AllKinds = W.Checkbox(main, L["SNIPER_ALL_KINDS"], function()
    return ns.Config.Get("sniperAllKinds") == true
  end, function(value)
    ns.Config.Set("sniperAllKinds", value) -- every row is judged again (Sniper.ForgetJudged)
    Tab.Refresh()
  end)
  frame.AllKinds:SetPoint("LEFT", frame.DEMine.Label, "RIGHT", 12, 0)
  frame.AllKinds.Label:SetFontObject(W.FontFor("GameFontHighlightSmall"))
  W.Tooltip(frame.AllKinds, L["SNIPER_ALL_KINDS"], L["SNIPER_ALL_KINDS_TIP"])
  frame.Count = ns.Widgets.Readable(main:CreateFontString(nil, "OVERLAY", W.FontFor("GameFontNormalSmall")))
  frame.Count:SetPoint("RIGHT", main, "TOPRIGHT", -14, -22)
  frame.Count:SetTextColor(C.coin[1], C.coin[2], C.coin[3])

  -- The columns' header, on a raised strip.
  local headerBg = main:CreateTexture(nil, "BACKGROUND", nil, -5)
  headerBg:SetPoint("TOPLEFT", 6, -42)
  headerBg:SetPoint("TOPRIGHT", -6, -42)
  headerBg:SetHeight(22)
  headerBg:SetColorTexture(C.raised[1], C.raised[2], C.raised[3], 1)
  local header = CreateFrame("Frame", nil, main)
  header:SetPoint("TOPLEFT", 12, -45)
  header:SetPoint("RIGHT", -20, 0)
  header:SetHeight(16)
  local CO = Tab.COLUMNS
  for _, col in ipairs({ { L["COL_ITEM"], 0 }, { L["COL_PRICE"], CO.price },
    { L["SNIPER_COL_NORMAL"], CO.worth, L["SNIPER_COL_NORMAL_TIP"] },
    { L["SNIPER_COL_EDGE"], CO.edge, L["SNIPER_COL_EDGE_TIP"] },
    { L["COL_SOLD_24H"], CO.sold, L["COL_SOLD_24H_TIP"] }, { L["COL_AVAILABLE"], CO.onSale },
    { L["COL_TYPE"], CO.type, L["SNIPER_COL_TYPE_TIP"] } }) do
    local title = W.Caption(header, col[1])
    title:SetPoint("LEFT", col[2], 0)
    if col[3] then
      -- "Worth" depends on the type, "Sold/24h" on the scans: a tooltip says how.
      local hover = CreateFrame("Frame", nil, header)
      hover:SetAllPoints(title)
      hover:EnableMouse(true)
      W.Tooltip(hover, col[1], col[3])
    end
  end

  frame.List = W.ScrollList(main, 24, 16, function(row)
    row.Jackpot = row:CreateTexture(nil, "BACKGROUND", nil, -1)
    row.Jackpot:SetAllPoints()
    row.Jackpot:SetColorTexture(C.profit[1], C.profit[2], C.profit[3], 0.14)
    -- The picked deal: a soft orange fill and a thin orange outline (never blinking); the jackpot
    -- tint steps aside while it is picked.
    local sel = C.rowSelected
    row.Selected = row:CreateTexture(nil, "BACKGROUND")
    row.Selected:SetAllPoints()
    row.Selected:SetColorTexture(sel[1], sel[2], sel[3], sel[4])
    row.SelectedEdges = {}
    for _, edge in ipairs({ { "TOPLEFT", "TOPRIGHT" }, { "BOTTOMLEFT", "BOTTOMRIGHT" }, { "TOPLEFT", "BOTTOMLEFT" },
      { "TOPRIGHT", "BOTTOMRIGHT" } }) do
      local line = row:CreateTexture(nil, "OVERLAY")
      line:SetPoint(edge[1])
      line:SetPoint(edge[2])
      if edge[1] == "TOPLEFT" and edge[2] == "BOTTOMLEFT" or edge[1] == "TOPRIGHT" then
        line:SetWidth(1)
      else
        line:SetHeight(1)
      end
      line:SetColorTexture(C.accent[1], C.accent[2], C.accent[3], 0.85)
      row.SelectedEdges[#row.SelectedEdges + 1] = line
    end
    row.SelectedBar = row.SelectedEdges[3]
    row.Icon = row:CreateTexture(nil, "ARTWORK")
    row.Icon:SetSize(20, 20)
    row.Icon:SetPoint("LEFT", 2, 0)
    row.Name = W.ItemText(row, "GameFontHighlightSmall")
    row.Name:SetPoint("LEFT", row.Icon, "RIGHT", 6, 0)
    row.Name:SetWidth(CO.price - 32)
    -- Each column has its own width and never wraps: a long price is cut, never drawn over the next.
    local function Cell(font, x, width)
      local text = W.Text(row, font)
      text:SetPoint("LEFT", x, 0)
      text:SetWidth(width)
      text:SetJustifyH("LEFT")
      text:SetWordWrap(false)
      return text
    end
    row.Price = Cell("GameFontHighlightSmall", CO.price, CO.worth - CO.price - 4)
    row.Normal = Cell("GameFontHighlightSmall", CO.worth, CO.edge - CO.worth - 4)
    row.Edge = Cell("GameFontHighlightSmall", CO.edge, CO.sold - CO.edge - 4)
    row.Sold = Cell("GameFontHighlightSmall", CO.sold, CO.onSale - CO.sold - 4)
    row.OnSale = Cell("GameFontHighlightSmall", CO.onSale, CO.type - CO.onSale - 4)
    row.Type = Cell("GameFontNormalSmall", CO.type, CO.typeWidth)
    row:SetScript("OnClick", function(self, mouse)
      if not self.data then
        return
      end
      if mouse == "RightButton" then
        if not Tab.FastBuy(self.data) then
          Tab.AddToList(self.data.itemID)
        end
        return
      end
      Tab.Select(self.data)
      ShowSideView("buy")
    end)
    -- Double-click: the item's page (chart, every listing, bids), like a search result.
    row:SetScript("OnDoubleClick", function(self, mouse)
      if mouse ~= "LeftButton" then
        return -- two quick right-clicks are two purchases (fast buy), never the item page
      end
      if self.data then
        Tab.OpenItemPage(self.data)
      end
    end)
    -- Hover: the item's tooltip. With fast buy on, the deal under the mouse gets ready to buy.
    row:SetScript("OnEnter", function(self)
      if not self.data then
        return
      end
      RowTooltip(self)
      -- Never while a purchase runs: its own searches go, and the deal stays picked.
      if ns.Config.Get("fastBuy") == true and not (state.selected and state.selected.key == self.data.key)
        and not ns.Purchase.IsActive() then
        Tab.Select(self.data)
      end
    end)
    row:SetScript("OnLeave", function()
      GameTooltip:Hide()
    end)
  end, function(row, deal)
    local name, icon, quality = NameOf(deal)
    row.Icon:SetTexture(icon or 134400)
    -- A very cheap one (jackpot) is told by its green row, not by a tag in front of the name.
    local tag = deal.target and ("|cff66ccff" .. L["SNIPER_TARGET_TAG"] .. "|r ")
      or (deal.new and (W.Hex(C.profit) .. L["SNIPER_NEW_TAG"] .. "|r ") or "")
    -- The deal being bought: where its purchase is (searching, Enter, buying, checking).
    local step = ns.Purchase.StepOf(deal)
    if step then
      tag = "|cffffd100[" .. L["PURCHASE_TAG_" .. string.upper(step)] .. "]|r " .. tag
    elseif deal.checking then
      -- A list's deal the market just said: on the list at once, its real auctions are being read.
      tag = "|cffffd100[" .. L["PURCHASE_TAG_VERIFY"] .. "]|r " .. tag
    end
    row.Name:SetText(tag .. name)
    row.Name:SetTextColor(W.QualityColor(quality))
    row.Price:SetText(ns.Util.FormatMoneyShort(deal.price))
    -- Worth, by the types switched on (Tab.WorthOf), in that type's color.
    local worth, worthKind = Tab.WorthOf(deal)
    local typeColor = ns.Opportunities.COLORS[worthKind]
    row.Normal:SetText(worth and worth > 0 and ((typeColor or "") .. ns.Util.FormatMoneyShort(worth) .. (typeColor and "|r" or ""))
      or (W.Hex(C.muted) .. "\226\128\148|r"))
    -- How much under its worth, as a word and a number ("33%"), never the color alone.
    local off = Tab.DiscountOf(deal)
    row.Edge:SetText(off and (W.Hex(C.profit) .. off .. "%|r") or (W.Hex(C.muted) .. "\226\128\148|r"))
    -- How many sold in the last 24 hours (that bonus only); a dash when the scans are too few to say.
    local sold = ns.DB.SoldLast24h(Tab.PriceKey(deal))
    row.Sold:SetText(sold and tostring(sold) or (W.Hex(C.muted) .. "\226\128\148|r"))
    -- How many are on sale; amber when they would take more than a week to sell.
    -- (Only an AH deal knows it from the round: the others ask once, for the rows in sight.)
    if deal.daysToSell == nil and not deal.daysAsked and deal.onSale then
      deal.daysAsked = true
      deal.daysToSell = ns.Sniper.DaysToSell(deal.itemID, deal.onSale)
    end
    local slow = deal.daysToSell and deal.daysToSell > 7
    row.OnSale:SetText(deal.onSale and ((slow and W.Hex(C.warning) or "") .. deal.onSale .. (slow and "|r" or ""))
      or (W.Hex(C.muted) .. "\226\128\148|r"))
    row.Type:SetText(deal.profits and ns.Opportunities.TagText(deal.profits)
      or (deal.target and ("|cff66ccff" .. L["SNIPER_TARGET_TAG"] .. "|r") or ""))
    local picked = state.selected ~= nil and state.selected.key == deal.key
    row.Selected:SetShown(picked)
    for _, line in ipairs(row.SelectedEdges) do
      line:SetShown(picked)
    end
    row.Jackpot:SetShown(deal.jackpot == true and not picked)
  end)
  frame.List:SetPoint("TOPLEFT", main, "TOPLEFT", 8, -66)
  frame.List:SetPoint("BOTTOMRIGHT", main, "BOTTOMRIGHT", -6, 8)
  -- The columns fit their text (W.AutoColumns); Tab.COLUMNS is only where they start before that.
  W.AutoColumns(frame.List, header, { "Name", "Price", "Normal", "Edge", "Sold", "OnSale", "Type" })
  -- A click on a title sorts by it; until then the Sniper's own order (jackpots, targets, the best
  -- profit first).
  W.SortColumns(frame.List, header, { "Name", "Price", "Normal", "Edge", "Sold", "OnSale", "Type" }, {
    id = "sniper",
    values = {
      Name = function(deal)
        return W.SortText((NameOf(deal)))
      end,
      Price = function(deal)
        return deal.price
      end,
      Normal = function(deal)
        return (Tab.WorthOf(deal))
      end,
      Edge = function(deal)
        return Tab.DiscountOf(deal)
      end,
      Sold = function(deal)
        return ns.DB.SoldLast24h(Tab.PriceKey(deal))
      end,
      OnSale = function(deal)
        return deal.onSale
      end,
      Type = function(deal)
        return W.SortText(deal.profits and ns.Opportunities.TagText(deal.profits) or nil)
      end,
    },
    desc = { Normal = true, Edge = true, Sold = true, OnSale = true },
  })
  -- As many rows as fit.
  frame.List:HookScript("OnSizeChanged", function(self)
    self:FitRows()
  end)

  -- No deals: why, and what to do (Tab.Refresh fills it).
  frame.Empty = W.EmptyState(main, 380)
  frame.Empty:SetPoint("CENTER", main, "CENTER", 0, -24)
  frame.Empty:Hide()

  -- Right side: Quick buy, or the watched list.
  frame.SideView = W.Segmented(side, 110, {
    { value = "buy", label = L["SNIPER_VIEW_BUY"] },
    { value = "list", label = L["SNIPER_VIEW_LIST"] },
  }, function(value)
    ShowSideView(value)
  end, true)
  frame.SideView:SetPoint("TOP", 0, -10)
  frame.Targets = BuildTargets(side)

  local buy = CreateFrame("Frame", nil, side)
  buy:SetPoint("TOPLEFT", 0, -44)
  buy:SetPoint("BOTTOMRIGHT")
  -- The picked item: its icon, name, quality and the kind of deal.
  buy.Icon = buy:CreateTexture(nil, "ARTWORK")
  buy.Icon:SetSize(36, 36)
  buy.Icon:SetPoint("TOPLEFT", 14, -2)
  buy.Icon:Hide()
  buy.Name = W.ItemText(buy, "GameFontHighlight", "")
  buy.Name:SetPoint("TOPLEFT", buy.Icon, "TOPRIGHT", 10, -2)
  buy.Name:SetPoint("RIGHT", -12, 0)
  buy.Name:SetJustifyH("LEFT")
  buy.Name:SetWordWrap(false)
  buy.Sub = W.Text(buy, "GameFontHighlightSmall", "")
  buy.Sub:SetPoint("TOPLEFT", buy.Name, "BOTTOMLEFT", 0, -4)
  buy.Sub:SetPoint("RIGHT", -12, 0)
  buy.Sub:SetJustifyH("LEFT")
  buy.Sub:SetWordWrap(false)
  buy.Sub:SetTextColor(C.muted[1], C.muted[2], C.muted[3])
  -- "Potential savings" (or the jackpot), then the price, the worth and how much off.
  buy.Savings = W.Chip(buy, L["SNIPER_SAVINGS"], "accent", 22)
  buy.Savings:SetPoint("TOPLEFT", 12, -48)
  buy.Savings:SetPoint("TOPRIGHT", -12, -48)
  buy.Details = {}
  for i, line in ipairs({ { "price", L["SNIPER_CURRENT_PRICE"] }, { "worth", L["SNIPER_EST_WORTH"] } }) do
    local label = W.Text(buy, "GameFontHighlightSmall", line[2])
    label:SetPoint("TOPLEFT", 14, -80 - (i - 1) * 22)
    label:SetTextColor(C.muted[1], C.muted[2], C.muted[3])
    local value = W.Text(buy, "GameFontHighlight", "", "RIGHT")
    value:SetPoint("TOPRIGHT", -14, -79 - (i - 1) * 22)
    buy.Details[line[1]] = value
  end
  local discountLine = W.Divider(buy)
  discountLine:SetPoint("TOPLEFT", 12, -124)
  discountLine:SetPoint("TOPRIGHT", -12, -124)
  local discountCaption = W.Caption(buy, L["SNIPER_EST_DISCOUNT"])
  discountCaption:SetPoint("TOPLEFT", 14, -140)
  buy.Off = ns.Widgets.Readable(buy:CreateFontString(nil, "OVERLAY", W.SizedFont("GameFontHighlightLarge", 20, true)))
  buy.Off:SetPoint("RIGHT", buy, "TOPRIGHT", -14, -144)
  buy.Off:SetTextColor(C.profit[1], C.profit[2], C.profit[3])
  buy.Card = { Show = function() end, Hide = function() end } -- the old details card: its fields are above now
  buy.Info = W.Text(buy, "GameFontHighlightSmall", "")
  buy.Info:SetPoint("TOPLEFT", 14, -164)
  buy.Info:SetPoint("RIGHT", -14, 0)
  buy.Info:SetJustifyH("LEFT")
  buy.Info:SetWordWrap(true)
  buy.Info:SetHeight(30)
  buy.Info:SetTextColor(C.muted[1], C.muted[2], C.muted[3])
  local limitLabel = W.Text(buy, "GameFontHighlightSmall", L["SNIPER_BUY_LIMIT"])
  limitLabel:SetPoint("TOPLEFT", 14, -206)
  limitLabel:SetTextColor(C.muted[1], C.muted[2], C.muted[3])
  buy.Limit = CreateFrame("EditBox", nil, buy, "InputBoxTemplate")
  buy.Limit:SetSize(70, 22)
  buy.Limit:SetPoint("RIGHT", buy, "TOPRIGHT", -14, -210)
  buy.Limit:SetNumeric(true)
  buy.Limit:SetAutoFocus(false)
  buy.Limit:SetJustifyH("CENTER")
  local function ReadLimit(input)
    local n = tonumber(input:GetText())
    state.buyLimit = n and n > 0 and math.floor(n) or state.buyLimit
    input:SetText(state.buyLimit and tostring(state.buyLimit) or "")
    ShowBuyPanel()
  end
  -- Enter in the box only sets the amount: it never buys (the frame's Enter waits for the next key).
  buy.Limit:SetScript("OnEnterPressed", function(self)
    self:ClearFocus()
    ReadLimit(self)
  end)
  buy.Limit:SetScript("OnEditFocusLost", ReadLimit)
  W.Tooltip(buy.Limit, L["SNIPER_BUY_LIMIT"], L["SNIPER_BUY_LIMIT_TIP"])
  -- Not Tab.BuyKey itself: the button would come as its price cap (and nothing was bought).
  buy.Button = W.Button(buy, L["SNIPER_BUY_ONE"], 224, 40, function()
    Tab.BuyKey()
  end)
  buy.Button.style = "primary" -- the action of this panel: orange (grey while it cannot buy)
  buy.Button:SetPoint("TOP", 0, -232)
  -- The item's page: price chart, every listing, bids (Buy's Search view; Back comes here again).
  buy.ItemPage = W.Button(buy, L["OFFERS_ITEM_PAGE"], 108, 26, function()
    if state.selected then
      Tab.OpenItemPage(state.selected)
    end
  end)
  buy.ItemPage:SetPoint("TOPLEFT", buy.Button, "BOTTOMLEFT", 0, -8)
  W.Tooltip(buy.ItemPage, L["OFFERS_ITEM_PAGE"], L["OFFERS_ITEM_PAGE_TIP"])
  -- One of your shopping lists (a menu), not the Sniper's watched list (a right-click on a row).
  buy.AddList = W.Button(buy, L["ADD_TO_LIST"], 108, 26, function(self)
    if state.selected and ns.BuyTab.AddToListMenu then
      ns.BuyTab.AddToListMenu(self, state.selected.itemID, 1)
    end
  end)
  buy.AddList:SetPoint("TOPRIGHT", buy.Button, "BOTTOMRIGHT", 0, -8)
  W.Tooltip(buy.AddList, L["ADD_TO_LIST"], L["ADD_TO_LIST_TIP"])

  frame.Sound = W.Checkbox(buy, L["SNIPER_SOUND"], function()
    return ns.Config.Get("sniperSound")
  end, function(value)
    ns.Config.Set("sniperSound", value)
  end)
  frame.FastBuy = W.Checkbox(buy, L["SNIPER_FAST"], function()
    return ns.Config.Get("fastBuy") == true
  end, function(value)
    if not value then
      SetFastBuy(false)
      return
    end
    frame.FastBuy:SetChecked(false) -- on only after you agree
    ns.Dialogs.Confirm(L["SNIPER_FAST_PROMPT"], function()
      SetFastBuy(true)
      SetStatus(L["SNIPER_FAST_ON"], 0.2, 1, 0.2)
    end)
  end)
  W.Tooltip(frame.FastBuy, L["SNIPER_FAST"], L["SNIPER_FAST_TIP"])
  frame.FastBuy:SetPoint("BOTTOMLEFT", 10, 34)
  frame.Sound.Label:ClearAllPoints()
  frame.Sound.Label:SetPoint("BOTTOMRIGHT", buy, "BOTTOMRIGHT", -14, 39)
  frame.Sound:SetPoint("RIGHT", frame.Sound.Label, "LEFT", -2, 0)
  local hint = W.Text(buy, "GameFontHighlightSmall", L["SNIPER_HINT_SHORT"])
  hint:SetPoint("BOTTOMLEFT", 14, 10)
  hint:SetPoint("BOTTOMRIGHT", -14, 10)
  hint:SetJustifyH("LEFT")
  hint:SetWordWrap(true)
  hint:SetTextColor(C.muted[1], C.muted[2], C.muted[3])
  local hintHover = CreateFrame("Frame", nil, buy)
  hintHover:SetAllPoints(hint)
  hintHover:EnableMouse(true)
  W.Tooltip(hintHover, L["SNIPER_TITLE"], L["SNIPER_HINT"])
  frame.Buy = buy

  -- The Sieve's Search button: while the Sniper runs, a new round with this Sieve right away.
  frame.Filters = ns.FilterPanel.Create(frame, function()
    if ns.Sniper.IsRunning() then
      frame.SearchBox:ClearFocus()
      ns.Sniper.Start(CurrentQuery())
      UpdateRunButton()
    else
      Toggle()
    end
  end, UpdateFilterButton)
  -- Every round asks what to watch now: a new Sieve or name counts from the next round.
  ns.Sniper.SetQueryProvider(CurrentQuery)
  frame.Filters:SetPoint("TOPLEFT", main, "TOPLEFT", 2, -2)
  frame.Filters:SetPoint("BOTTOMLEFT", main, "BOTTOMLEFT", 2, 2)

  -- The status: one line across the bottom (two lines ran over the border), cut with "..." when
  -- long; the whole text shows on the mouse.
  frame.Status = W.Text(frame, "GameFontNormalSmall")
  frame.Status:SetPoint("BOTTOMLEFT", 6, 3)
  frame.Status:SetPoint("BOTTOMRIGHT", -6, 3)
  frame.Status:SetHeight(14)
  frame.Status:SetWordWrap(false)
  if frame.Status.SetMaxLines then
    frame.Status:SetMaxLines(1)
  end
  -- Where the Sniper is (TBC, Classic Era): a bar at the right of the status line (Tab.Progress).
  local bar = CreateFrame("Frame", nil, frame)
  bar:SetSize(340, 15)
  bar:SetPoint("BOTTOMRIGHT", -6, 3)
  W.Flat(bar, W.COLORS.ground, W.COLORS.border)
  bar.Fill = bar:CreateTexture(nil, "ARTWORK")
  bar.Fill:SetPoint("TOPLEFT", 1, -1)
  bar.Fill:SetPoint("BOTTOMLEFT", 1, 1)
  bar.Fill:SetColorTexture(W.COLORS.accent[1], W.COLORS.accent[2], W.COLORS.accent[3], 0.45)
  bar.Text = W.Text(bar, "GameFontHighlightSmall", nil, "CENTER")
  bar.Text:SetPoint("LEFT", 4, 0)
  bar.Text:SetPoint("RIGHT", -4, 0)
  bar.Text:SetWordWrap(false)
  bar:EnableMouse(true)
  W.Tooltip(bar, L["SNIPER_TITLE"], L["SNIPER_BAR_TIP"])
  local since = 0
  bar:SetScript("OnUpdate", function(_, elapsed)
    since = since + (elapsed or 0)
    if since >= 1 then -- the seconds and minutes count along
      since = 0
      UpdateBar()
    end
  end)
  bar:Hide()
  frame.Bar = bar
  local statusHover = CreateFrame("Frame", nil, frame)
  statusHover:SetAllPoints(frame.Status)
  statusHover:EnableMouse(true)
  W.Tooltip(statusHover, L["SNIPER_TITLE"], function()
    return frame.Status:GetText()
  end)

  -- Enter buys (one key = one purchase step). Other keys go on to the game. Never while you type in
  -- a box (the search, the amount): there Enter is the box's own.
  W.ScreenKeys(frame, function(_, key)
    local typing = (frame.SearchBox.HasFocus and frame.SearchBox:HasFocus())
      or (frame.Buy.Limit.HasFocus and frame.Buy.Limit:HasFocus())
    if key == "ENTER" and not typing and state.selected and frame.Buy:IsShown() then
      Tab.BuyKey()
      return true
    elseif key == "ESCAPE" and ns.Purchase.IsActive() then
      ns.Purchase.Cancel() -- Esc ends the purchase (the next Esc closes the window)
      return true
    end
  end)

  ShowSideView("buy")
  frame:SetScript("OnShow", function()
    frame.Margin:SetValue(ns.Config.Get("sniperMinDiscount"))
    UpdateTargetButton()
    RefreshTargets()
    UpdateRunButton()
    UpdateFilterButton()
    Tab.Refresh()
  end)
  frame:SetScript("OnHide", function()
    frame.Filters:Hide() -- fast buy stays on in Buy's other views (the item page); BuyHub turns it off
  end)
  return frame
end

-- Live deals while sniffing; when stopped, the last scan's deals, or the watched list's own (one
-- list for both). The Sniper chooses them by the margin and by the types you want (AH, NPC, DE):
-- a deal shows when it pays in a type that is on, and is under that type's worth by the margin
-- (Sniper.Shows). Your list's items always show. counts: how many deals each type has at this
-- margin, switched on or not (on the type buttons).
function Tab.Deals()
  local started = debugprofilestop and debugprofilestop() or 0
  local running = ns.Sniper.IsRunning()
  local all, counts
  if running then
    all, counts = ns.Sniper.GetAllDeals()
  elseif CurrentList() then
    all, counts = ns.Sniper.ListDeals(CurrentList())
  else
    all, counts = ns.Sniper.LastScanDeals()
  end
  if ns.Diag and debugprofilestop then
    ns.Diag.Time(running and "sniperGetDeals" or "sniperLastScanDeals", debugprofilestop() - started)
    ns.Diag.Time(running and "sniperDealsLive" or "sniperDealsStopped", #all)
  end
  counts = counts or {}
  local filter = frame and frame.SearchBox and ns.Search.Normalize(frame.SearchBox:GetText() or "") or ""
  if filter == "" then
    return all, counts
  end
  local deals = {}
  for _, deal in ipairs(all) do
    if ns.Search.Normalize(NameOf(deal) or ""):find(filter, 1, true) then
      deals[#deals + 1] = deal
    end
  end
  return deals, counts
end

function Tab.Refresh()
  if not frame then
    return
  end
  local deals, counts = Tab.Deals()
  frame.List:SetData(deals, true)
  -- A type that is off has a count only when every type is judged ("All types", or a list).
  local all = ns.Sniper.JudgesAll(CurrentList())
  for kind, chip in pairs(frame.Kinds) do
    if all or ns.Config.Get(KIND_KEYS[kind]) then
      chip:SetText(chip.label .. "  " .. (counts[kind] or 0))
    else
      chip:SetText(chip.label)
    end
  end
  frame.Count:SetText(string.format(L["SNIPER_DEAL_COUNT"], #deals))
  frame.Empty:SetShown(#deals == 0)
  if #deals == 0 then
    local percent = math.floor((ns.Config.Get("sniperMinDiscount") or 0) * 100 + 0.5)
    if ns.Search.Normalize(frame.SearchBox:GetText() or "") ~= "" then
      frame.Empty:Set(L["SNIPER_FILTER_NONE"], L["SNIPER_FILTER_NONE_BODY"])
    elseif not ns.Sniper.IsRunning() and not CurrentList() and ns.Sniper.LastScanProgress() then
      -- A big market's last scan is read in slices (Sniper.LastScanAll): its deals come in a moment.
      frame.Empty:Set(L["SNIPER_READING_SCAN"], L["SNIPER_READING_SCAN_BODY"])
    elseif ns.Sniper.IsRunning() then
      frame.Empty:Set(L["SNIPER_EMPTY_RUNNING"], string.format(L["SNIPER_EMPTY_RUNNING_BODY"], percent))
    elseif not ns.ahOpen then
      frame.Empty:Set(L["SNIPER_EMPTY_CLOSED"], L["SNIPER_EMPTY_CLOSED_BODY"])
    elseif CurrentList() then
      frame.Empty:Set(L["SNIPER_EMPTY_LIST"], string.format(L["SNIPER_EMPTY_LIST_BODY"], CurrentList()),
        L["SNIPER_START"], Toggle)
    elseif ns.GetMarketDB().lastScan then
      frame.Empty:Set(L["SNIPER_EMPTY_NONE"], L["SNIPER_EMPTY_NONE_BODY"], L["SNIPER_START"], Toggle)
    else
      frame.Empty:Set(L["SNIPER_EMPTY_IDLE"], L["SNIPER_EMPTY"], L["SNIPER_START"], Toggle)
    end
  end
  if not ns.Sniper.IsRunning() and not ns.Purchase.IsActive() then
    local last = ns.GetMarketDB().lastScan
    if time() >= (state.statusUntil or 0) then
      if CurrentList() then
        SetStatus(string.format(L["SNIPER_LIST_STOPPED"], CurrentList(), #deals))
      else
        SetStatus(last and string.format(L["OFFERS_FROM_SCAN"], ns.Util.FormatAge(time() - last), #deals)
          or L["OFFERS_NO_SCAN"])
      end
    end
  end
  -- Pick the best deal for you when nothing is picked (or the picked one is gone). Never while a
  -- purchase runs: the deal you are buying stays picked.
  local stillThere = ns.Purchase.IsActive()
  for _, deal in ipairs(deals) do
    if state.selected and deal.key == state.selected.key then
      stillThere = true
    end
  end
  if not stillThere and deals[1] then
    Tab.Select(deals[1])
  elseif #deals == 0 and not stillThere then
    state.selected = nil
    ShowBuyPanel()
  end
  UpdateRunButton()
end

-- A search on another screen paused the Sniper for a moment: say it (in the chat at most once a
-- minute, so a few searches in a row do not flood it).
local lastPauseNote = 0
ns.Events.On("SniperPaused", function(seconds)
  SetStatus(string.format(L["SNIPER_PAUSED_SEARCH"], seconds), 1, 0.82, 0)
  if time() - lastPauseNote > 60 then
    lastPauseNote = time()
    ns.Print(L["SNIPER_PAUSED_SEARCH"], seconds)
  end
end)

-- A page of a round (fromPage = false) waits a moment, so many pages make one refresh; the end of
-- a round, a stop or a purchase refreshes at once.
local PAGE_REFRESH_DELAY = 0.5
local refreshTimer = nil

local function RefreshNow()
  if refreshTimer then
    refreshTimer:Cancel()
    refreshTimer = nil
  end
  if frame and frame:IsVisible() then
    local started = debugprofilestop and debugprofilestop() or 0
    Tab.Refresh()
    RefreshTargets()
    if ns.Diag and debugprofilestop then
      ns.Diag.Time("sniperRefresh", debugprofilestop() - started)
    end
  end
end

ns.Events.On("SniperChanged", function(fromPage)
  if fromPage == false and C_Timer and C_Timer.NewTimer then
    if not refreshTimer and frame and frame:IsVisible() then
      refreshTimer = C_Timer.NewTimer(PAGE_REFRESH_DELAY, RefreshNow)
    end
    return
  end
  RefreshNow()
end)

-- An item the list asked for came from the server: its row gets its name, and in the List panel its
-- icon if the game's files did not have it. Many come together: one redraw, a moment later.
local itemRedraw = false
local function OnItemCame()
  if itemRedraw or not (frame and frame:IsVisible() and C_Timer and C_Timer.After) then
    return
  end
  itemRedraw = true
  C_Timer.After(0.1, function()
    itemRedraw = false
    if frame and frame:IsVisible() then
      frame.List:Refresh()
      if frame.Targets:IsShown() then
        frame.Targets.List:Refresh()
      end
    end
  end)
end
ns.Events.OnGame("GET_ITEM_INFO_RECEIVED", OnItemCame)
ns.Events.OnGame("ITEM_DATA_LOAD_RESULT", OnItemCame)

-- The old auction house reads a getAll answer over a few frames: the status line counts along.
ns.Events.On("FullReadProgress", function()
  if frame and frame:IsVisible() and ns.Sniper.IsRunning() then
    UpdateRunButton()
  end
end)

ns.Events.On("ListsChanged", function()
  if frame then
    UpdateTargetButton()
    RefreshTargets()
    if frame:IsVisible() and CurrentList() and not ns.Sniper.IsRunning() then
      Tab.Refresh() -- stopped: an item added, removed or with a new target shows now (running: the next round)
    end
  end
end)

ns.Events.On("BuyQuote", function(job)
  if frame and frame:IsVisible() and state.selected then
    frame.Buy.Info:SetText(string.format(L["CONFIRM_BUY_X"], job.quantity, F(job.total), F(job.unitPrice or 0))
      .. (job.priceJumped and ("\n|cffff4040" .. L["PRICE_WENT_UP"] .. "|r") or ""))
    frame.Buy.Button:SetText(L["CONFIRM_ENTER"])
    frame.Buy.Button:Enable()
  end
end)

ns.Events.On("Bought", function(job)
  if frame and frame:IsVisible() then
    local buying = state.buyingDeal
    state.buyingDeal = nil
    local deal = (buying and buying.itemID == job.itemID) and buying or state.selected
    state.selected = nil
    Tab.Refresh()
    -- After every purchase the item is searched again and the list updated: what is left shows
    -- (or the deal leaves the list).
    if deal and deal.itemID == job.itemID then
      deal.refreshList = true
      Tab.Select(deal)
    end
    if job.source ~= "sniper" then -- the purchase mode said it already ("Bought ... sniffing again")
      SetStatus(string.format(L["BOUGHT_X"], job.quantity, F(job.total or 0)), 0.2, 1, 0.2, 6)
    end
  end
end)

-- A purchase failed: the reason shows, and the deal's listings are read again (a deal that is
-- gone leaves the list; one still there can be bought again at once). The Sniper's own purchases
-- do it in the purchase mode (Trade/Purchase.lua), also while this tab is hidden.
ns.Events.On("BuyFailed", function(reason, detail)
  if frame and frame:IsVisible() and not ns.Purchase.IsActive() then
    local text = ns.Buy.FailText(reason, detail)
    local deal = state.selected
    if deal and reason ~= "error" then
      Tab.Select(deal)
    end
    SetStatus(text, 1, 0.3, 0.3)
    ShowBuyPanel()
  end
end)

-- The purchase mode tells where it is: its line, the deal's listings it searched, the row's tag.
local TONES = { info = { 1, 0.82, 0 }, ok = { 0.2, 1, 0.2 }, bad = { 1, 0.3, 0.3 } }
ns.Events.On("PurchaseChanged", function(text, tone, hold)
  if not frame then
    return
  end
  local deal, listings, at = ns.Purchase.Current()
  if deal and listings and state.selected and state.selected.key == deal.key and state.listings ~= listings then
    state.listings, state.listingsAt = listings, at
    state.buyQty = CheapUnits(listings, deal.maxPrice)
  end
  if text then
    local color = TONES[tone] or TONES.info
    SetStatus(text, color[1], color[2], color[3], hold, "purchase")
  end
  if frame:IsVisible() then
    frame.List:Refresh()
    ShowBuyPanel()
  end
end)

ns.Events.On("BuyWaiting", function()
  if frame and frame:IsVisible() then
    SetStatus(ns.Buy.FailText("waiting"), 1, 0.82, 0)
  end
end)

-- Alt+click an item in your bags while the Sniper tab is open: it goes in the watched list.
if hooksecurefunc and HandleModifiedItemClick then
  hooksecurefunc("HandleModifiedItemClick", function(link)
    if frame and frame:IsVisible() and IsAltKeyDown and IsAltKeyDown() then
      local itemID = ItemIDFromLink(link)
      if itemID then
        Tab.AddToList(itemID)
      end
    end
  end)
end

-- Shift+click an item (bags, chat, anywhere) while the search box has the cursor: add it.
if hooksecurefunc and ChatEdit_InsertLink then
  hooksecurefunc("ChatEdit_InsertLink", function(link)
    local add = frame and frame.Targets and frame.Targets.Add
    if add and add:HasFocus() then
      local itemID = ItemIDFromLink(link)
      if itemID then
        Tab.AddToList(itemID)
        add:SetText("")
      end
    end
  end)
end

