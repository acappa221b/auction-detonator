-- AuctionDetonator: "Ending bids", a view of the Buy screen. One click reads the full copy of the
-- auction house; the list shows the auctions that end soon and take a bid, with what winning is
-- worth. Bid: the first click finds the auction, the second places the bid (the game wants a click).
-- Nothing reads by itself: the copy is asked only by the Read click (rule 4: never the main scan).
local _, ns = ...

local View = {}
ns.EndingBidsView = View

local L = ns.L
local W = ns.Widgets
local F = ns.Util.FormatMoney

local frame
local readyAuction -- the auction whose bid waits for the confirm click

local COL_BID, COL_BUYOUT, COL_ENDS, COL_WORTH, COL_PROFIT = 236, 330, 424, 500, 590

-- The auctions the filters let through.
function View.Visible()
  local band = ns.Config.Get("bidsBand") or "short"
  local profitOnly = ns.Config.Get("bidsProfitOnly")
  local noBuyout = ns.Config.Get("bidsNoBuyout")
  local out = {}
  for _, auction in ipairs(ns.Replicate.Auctions()) do
    if (band == "all" or auction.band == band) and (not profitOnly or (auction.profit or 0) > 0)
      and (not noBuyout or not auction.buyout) then
      out[#out + 1] = auction
    end
  end
  return out
end

local function SetStatus(text, r, g, b)
  if not frame then
    return
  end
  frame.Status:SetText(text or "")
  frame.Status:SetTextColor(r or 1, g or 0.82, b or 0)
end

-- A bid found but not confirmed is dropped: no other key (Sniper, Buy) can ever confirm it.
local function DropReadyBid()
  local pending = ns.Buy.GetPending()
  if pending and pending.kind == "bid" and not pending.confirmed then
    ns.Buy.Cancel()
  end
  if readyAuction and (readyAuction.bidState == "ready" or readyAuction.bidState == "finding") then
    readyAuction.bidState = nil
  end
  readyAuction = nil
end

local function InfoText()
  if ns.Replicate.IsReading() then
    return L["ENDBIDS_READING"]
  end
  local lastRead, total, failedAt = ns.Replicate.Info()
  if failedAt then -- a copy read after it clears it
    return "|cffff8040" .. L["ENDBIDS_NOT_NOW"] .. "|r"
  end
  if lastRead then
    return string.format(L["ENDBIDS_READ_AGO"], ns.Util.FormatAge(time() - lastRead), total)
  end
  return L["ENDBIDS_NEVER_READ"]
end

local function Update()
  if not frame then
    return
  end
  local C = W.COLORS
  local supported = ns.Replicate.IsSupported()
  local reading = ns.Replicate.IsReading()
  local lastRead, _, failedAt = ns.Replicate.Info()
  local wait = ns.Replicate.CooldownLeft()
  frame.Info:SetText(InfoText() .. (wait > 0 and not reading
    and ("  |cffaaaaaa" .. string.format(L["ENDBIDS_WAIT"], math.ceil(wait / 60)) .. "|r") or ""))
  frame.ReadButton:SetEnabled(supported and not reading and wait == 0)
  -- What the read can do now, in a word next to its button: never a promise the game may not keep.
  if not supported then
    frame.State:Set(L["ENDBIDS_STATE_NO_API"], "bad")
  elseif reading then
    frame.State:Set(L["ENDBIDS_STATE_READING"], "info")
  elseif wait > 0 then
    frame.State:Set(string.format(L["ENDBIDS_STATE_WAIT"], math.ceil(wait / 60)), "warn")
  elseif failedAt then
    frame.State:Set(L["ENDBIDS_STATE_REFUSED"], "warn")
  else
    frame.State:Set(L["ENDBIDS_STATE_READY"], "ok")
  end
  -- The filters as they are saved (another place can change them).
  local band = ns.Config.Get("bidsBand") or "short"
  local profitOnly, noBuyout = ns.Config.Get("bidsProfitOnly") == true, ns.Config.Get("bidsNoBuyout") == true
  frame.Band:SetValue(band)
  W.SetSelected(frame.ProfitOnly, profitOnly)
  W.SetSelected(frame.NoBuyout, noBuyout)

  local auctions = View.Visible()
  frame.List:SetData(auctions, true)
  frame.Main:SetTitle(L["ENDBIDS_PANEL"], lastRead and string.format(L["ENDBIDS_NOTE"], #auctions,
    ns.Util.FormatAge(time() - lastRead)) or "")
  -- Nothing to show: why (no full copy in this game, reading now, read but nothing matches, the
  -- game said not now, never read) and what you can do, if anything.
  local empty = frame.Empty
  frame.Empty:SetShown(#auctions == 0)
  if #auctions > 0 then
    return
  end
  local canRead = supported and not reading and wait == 0
  if not supported then
    empty:Set(L["ENDBIDS_EMPTY_NO_API"], L["ENDBIDS_NO_API"])
  elseif reading then
    empty:Set(L["ENDBIDS_READING"], L["ENDBIDS_EMPTY_READING_BODY"])
  elseif lastRead then
    local narrowed = band ~= "all" or profitOnly or noBuyout
    empty:Set(L["ENDBIDS_EMPTY_NONE"], L["ENDBIDS_NONE"], narrowed and L["ENDBIDS_SHOW_ALL"] or nil, View.ShowAll)
  elseif failedAt then
    local body = L["ENDBIDS_NOT_NOW"]
    if wait > 0 then
      body = body .. "\n" .. string.format(L["ENDBIDS_WAIT"], math.ceil(wait / 60))
    end
    empty:Set(L["ENDBIDS_EMPTY_REFUSED"], body, canRead and L["ENDBIDS_READ"] or nil, View.Read)
  else
    empty:Set(L["ENDBIDS_EMPTY_NEVER"], L["ENDBIDS_PRESS_READ"], canRead and L["ENDBIDS_READ"] or nil, View.Read)
  end
  -- The card's own text color: a game limit is amber, the rest grey.
  local tone = (failedAt and not lastRead) and C.warning or C.muted
  empty.Body:SetTextColor(tone[1], tone[2], tone[3])
end
View.Update = Update

-- One click: asks the game for the full copy (it answers when it allows it).
function View.Read()
  if ns.Replicate.Start() then
    SetStatus("")
  end
  Update()
end

-- Every auction that ends soon: both time bands, with or without profit or buyout.
function View.ShowAll()
  ns.Config.Set("bidsBand", "all")
  ns.Config.Set("bidsProfitOnly", false)
  ns.Config.Set("bidsNoBuyout", false)
  Update()
end
-- MUST run from a click: the first click finds the auction, the second one bids.
function View.Bid(auction)
  if not auction then
    return
  end
  if readyAuction == auction and auction.bidState == "ready" then
    auction.bidState = "placing"
    if not ns.Buy.Confirm() then
      auction.bidState = nil
      readyAuction = nil
      SetStatus(L["BUY_FAILED"], 1, 0.3, 0.3)
    end
    frame.List:Refresh()
    return
  end
  -- Another auction was waiting for its confirm: that one is off.
  if readyAuction and readyAuction ~= auction then
    readyAuction.bidState = nil
  end
  ns.Buy.Cancel()
  readyAuction = auction
  auction.bidState = "finding"
  SetStatus(string.format(L["ENDBIDS_FINDING"], auction.name or "?"))
  frame.List:Refresh()
  ns.Replicate.PrepareBid(auction, function(ok)
    if not frame or readyAuction ~= auction then
      -- An old answer (another auction was picked, or the view closed): its bid is dropped.
      local pending = ns.Buy.GetPending()
      if ok and pending and pending.kind == "bid" and not pending.confirmed and pending.itemID == auction.itemID then
        ns.Buy.Cancel()
      end
      if auction.bidState == "finding" then
        auction.bidState = nil
      end
      return
    end
    if ok then
      auction.bidState = "ready"
      SetStatus(string.format(L["ENDBIDS_CONFIRM_X"], F(auction.nextBid), auction.name or "?"), 1, 0.82, 0)
    else
      auction.bidState = "gone"
      readyAuction = nil
      SetStatus(L["ENDBIDS_GONE"], 1, 0.5, 0.3)
    end
    frame.List:Refresh()
  end)
end

local function ButtonText(auction)
  local s = auction.bidState
  if s == "finding" then
    return "..."
  elseif s == "ready" then
    return L["ENDBIDS_CONFIRM"]
  elseif s == "placing" then
    return "..."
  elseif s == "placed" then
    return L["ENDBIDS_PLACED_SHORT"]
  elseif s == "gone" then
    return L["ENDBIDS_GONE_SHORT"]
  end
  return L["BID"]
end

local function Muted(text)
  return W.Hex(W.COLORS.muted) .. text .. "|r"
end

local function CreateRow(row)
  row.Icon = row:CreateTexture(nil, "ARTWORK")
  row.Icon:SetSize(20, 20)
  row.Icon:SetPoint("LEFT", 2, 0)
  row.Name = W.ItemText(row, "GameFontHighlightSmall")
  row.Name:SetPoint("LEFT", row.Icon, "RIGHT", 6, 0)
  row.Name:SetWidth(COL_BID - 30)
  row.Name:SetWordWrap(false)
  row.Bid = W.Text(row, "GameFontHighlightSmall")
  row.Bid:SetPoint("LEFT", COL_BID, 0)
  row.Buyout = W.Text(row, "GameFontHighlightSmall")
  row.Buyout:SetPoint("LEFT", COL_BUYOUT, 0)
  row.Ends = W.Text(row, "GameFontHighlightSmall")
  row.Ends:SetPoint("LEFT", COL_ENDS, 0)
  row.Worth = W.Text(row, "GameFontHighlightSmall")
  row.Worth:SetPoint("LEFT", COL_WORTH, 0)
  row.Profit = W.Text(row, "GameFontHighlightSmall")
  row.Profit:SetPoint("LEFT", COL_PROFIT, 0)
  row.Button = W.Button(row, L["BID"], 84, 20, function(self)
    View.Bid(self:GetParent().data)
  end)
  row.Button:SetPoint("RIGHT", -2, 0)
  row:SetScript("OnEnter", function(self)
    if self.data then
      GameTooltip:SetOwner(self, "ANCHOR_RIGHT")
      if self.data.link then
        GameTooltip:SetHyperlink(self.data.link)
      else
        W.SetItemTooltip(GameTooltip, self.data.itemID)
      end
      GameTooltip:Show()
    end
  end)
  row:SetScript("OnLeave", function()
    GameTooltip:Hide()
  end)
  -- Double-click: the item's page (chart, every listing), Back comes here again.
  row:SetScript("OnDoubleClick", function(self)
    if self.data and ns.BuyHub then
      ns.BuyHub.ShowView("search")
      ns.BuyTab.OpenItem(ns.Replicate.KeyFor(self.data), self.data.itemID, "bids")
    end
  end)
end

local function UpdateRow(row, auction)
  local C = W.COLORS
  row.Icon:SetTexture(auction.icon or 134400)
  local name = auction.name or ns.Search.NameOf(auction.itemID) or ("item:" .. auction.itemID)
  row.Name:SetText(name .. (auction.count > 1 and (" |cffaaaaaax" .. auction.count .. "|r") or ""))
  row.Name:SetTextColor(W.QualityColor(auction.quality))
  row.Bid:SetText(F(auction.nextBid))
  row.Buyout:SetText(auction.buyout and Muted(F(auction.buyout)) or Muted("\226\128\148"))
  -- The time band in words, amber when it ends within 30 minutes.
  if auction.band == "short" then
    row.Ends:SetText(W.Hex(C.warning) .. L["ENDBIDS_SHORT"] .. "|r")
  else
    row.Ends:SetText(L["ENDBIDS_MEDIUM"])
  end
  local npc = auction.kind == "vendor" and Muted(" NPC") or ""
  row.Worth:SetText(auction.worth and (ns.Util.FormatMoneyShort(auction.worth) .. npc) or Muted("\226\128\148"))
  -- Profit if won: with its sign (a word, not only the color); a dash when the worth is unknown.
  if auction.profit then
    local color = auction.profit > 0 and (W.Hex(C.profit) .. "+") or (W.Hex(C.negative) .. "-")
    row.Profit:SetText(color .. ns.Util.FormatMoneyShort(math.abs(auction.profit)) .. "|r")
  else
    row.Profit:SetText(Muted("\226\128\148"))
  end
  row.Button:SetText(ButtonText(auction))
  row.Button:SetEnabled(auction.bidState ~= "finding" and auction.bidState ~= "placing" and auction.bidState ~= "placed")
end

function View.Create(parent)
  frame = CreateFrame("Frame", nil, parent)
  View.frame = frame
  local C = W.COLORS

  -- The toolbar (31/10/2026 design): on the left the full read and what it can do now (reading, the
  -- game's wait) in one place; on the right the filters.
  local bar = CreateFrame("Frame", nil, frame)
  bar:SetPoint("TOPLEFT", 0, 0)
  bar:SetPoint("TOPRIGHT", 0, 0)
  bar:SetHeight(66)
  W.Skin(bar, C.panel, C.border, true)
  frame.Toolbar = bar
  W.Caption(bar, L["ENDBIDS_CAPTION_READ"]):SetPoint("TOPLEFT", 12, -10)
  frame.ReadButton = W.Button(bar, L["ENDBIDS_READ"], 170, 32, View.Read)
  frame.ReadButton.style = "primary"
  frame.ReadButton:SetPoint("LEFT", bar, "TOPLEFT", 12, -42)
  W.Tooltip(frame.ReadButton, L["ENDBIDS_READ"], L["ENDBIDS_READ_TIP"])
  frame.State = W.Chip(bar, "", "neutral", 20)
  frame.State:SetPoint("TOPLEFT", frame.ReadButton, "TOPRIGHT", 10, 1)
  frame.State:EnableMouse(true)
  W.Tooltip(frame.State, L["ENDBIDS_CAPTION_READ"], L["ENDBIDS_HINT"])

  -- Filters: when it ends, only with profit, only without buyout. A filter is a chip: orange when on.
  local function Toggle(key)
    return function(self)
      local on = ns.Config.Get(key) ~= true
      ns.Config.Set(key, on)
      W.SetSelected(self, on)
      Update()
    end
  end
  frame.NoBuyout = W.Button(bar, L["ENDBIDS_CHIP_NO_BUYOUT"], 72, 26, Toggle("bidsNoBuyout"))
  frame.NoBuyout:SetPoint("RIGHT", bar, "TOPRIGHT", -12, -42)
  W.Tooltip(frame.NoBuyout, L["ENDBIDS_NO_BUYOUT"], L["ENDBIDS_NO_BUYOUT_TIP"])
  frame.ProfitOnly = W.Button(bar, L["ENDBIDS_CHIP_PROFIT"], 72, 26, Toggle("bidsProfitOnly"))
  frame.ProfitOnly:SetPoint("RIGHT", frame.NoBuyout, "LEFT", -6, 0)
  W.Tooltip(frame.ProfitOnly, L["ENDBIDS_PROFIT_ONLY"], L["ENDBIDS_PROFIT_ONLY_TIP"])
  W.Caption(bar, L["ENDBIDS_CAPTION_SHOW"]):SetPoint("BOTTOMLEFT", frame.ProfitOnly, "TOPLEFT", 2, 7)
  frame.Band = W.Segmented(bar, 56, {
    { value = "short", label = L["ENDBIDS_SHORT"] },
    { value = "medium", label = L["ENDBIDS_MEDIUM"] },
    { value = "all", label = L["ENDBIDS_BOTH"] },
  }, function(value)
    ns.Config.Set("bidsBand", value)
    Update()
  end, true)
  frame.Band:SetPoint("RIGHT", frame.ProfitOnly, "LEFT", -14, 0)
  frame.Band:SetValue(ns.Config.Get("bidsBand") or "short")
  frame.BandLabel = W.Caption(bar, (L["ENDBIDS_ENDS_IN"]:gsub("[:%s]+$", "")))
  frame.BandLabel:SetPoint("BOTTOMLEFT", frame.Band, "TOPLEFT", 2, 9)

  -- The read's details under its state: when, how many auctions, the next read (cut with "..."
  -- before the filters; the whole line on the mouse).
  frame.Info = W.OneLine(W.Text(bar, "GameFontHighlightSmall", ""), L["ENDBIDS_CAPTION_READ"])
  frame.Info:SetPoint("TOPLEFT", frame.State, "BOTTOMLEFT", 2, -5)
  frame.Info:SetPoint("RIGHT", frame.Band, "LEFT", -14, 0)
  frame.Info:SetJustifyH("LEFT")
  frame.Info:SetTextColor(C.muted[1], C.muted[2], C.muted[3])

  -- The auctions: a panel with its title (how many, how old the read is), a raised column header
  -- and 24 px rows.
  local main = CreateFrame("Frame", nil, frame)
  main:SetPoint("TOPLEFT", bar, "BOTTOMLEFT", 0, -8)
  main:SetPoint("BOTTOMRIGHT", 0, 20)
  W.Skin(main, C.panel, C.border, true)
  W.PanelTitle(main, L["ENDBIDS_PANEL"], "")
  frame.Main = main
  local strip = main:CreateTexture(nil, "BACKGROUND", nil, -5)
  strip:SetPoint("TOPLEFT", 6, -(W.PANEL_TOP + 4))
  strip:SetPoint("TOPRIGHT", -6, -(W.PANEL_TOP + 4))
  strip:SetHeight(22)
  strip:SetColorTexture(C.raised[1], C.raised[2], C.raised[3], 1)
  local header = CreateFrame("Frame", nil, main)
  header:SetPoint("TOPLEFT", 8, -(W.PANEL_TOP + 7))
  header:SetPoint("RIGHT", -20, 0)
  header:SetHeight(16)
  for _, col in ipairs({ { L["COL_ITEM"], 0 }, { L["ENDBIDS_COL_BID"], COL_BID }, { L["ENDBIDS_COL_BUYOUT"], COL_BUYOUT },
    { L["ENDBIDS_COL_ENDS"], COL_ENDS }, { L["ENDBIDS_COL_WORTH"], COL_WORTH }, { L["ENDBIDS_COL_PROFIT"], COL_PROFIT } }) do
    W.Caption(header, col[1]):SetPoint("LEFT", col[2], 0)
  end
  frame.List = W.ScrollList(main, 24, 16, CreateRow, UpdateRow)
  frame.List:SetPoint("TOPLEFT", 8, -(W.PANEL_TOP + 28))
  frame.List:SetPoint("BOTTOMRIGHT", -6, 8)
  frame.List:SetScript("OnSizeChanged", function(self)
    self:FitRows()
  end)
  W.AutoColumns(frame.List, header, { "Name", "Bid", "Buyout", "Ends", "Worth", "Profit" }, { right = 92, offset = 28 })
  W.SortColumns(frame.List, header, { "Name", "Bid", "Buyout", "Ends", "Worth", "Profit" }, {
    id = "endingBids",
    values = {
      Name = function(auction)
        return W.SortText(auction.name or ns.Search.NameOf(auction.itemID))
      end,
      Bid = function(auction)
        return auction.nextBid
      end,
      Buyout = function(auction)
        return auction.buyout
      end,
      Ends = function(auction)
        return auction.band == "short" and 1 or 2
      end,
      Worth = function(auction)
        return auction.worth
      end,
      Profit = function(auction)
        return auction.profit
      end,
    },
    desc = { Worth = true, Profit = true },
  })
  -- Nothing to show: why, and what to do (Update fills it).
  frame.Empty = W.EmptyState(main, 440)
  frame.Empty:SetPoint("CENTER", 0, -16)

  frame.Status = W.Text(frame, "GameFontHighlightSmall", "")
  frame.Status:SetPoint("BOTTOMLEFT", 4, 3)
  frame.Status:SetWordWrap(false)
  frame.Hint = W.Text(frame, "GameFontHighlightSmall", L["ENDBIDS_HINT"], "RIGHT")
  frame.Hint:SetPoint("BOTTOMRIGHT", -4, 3)
  frame.Hint:SetPoint("LEFT", frame.Status, "RIGHT", 12, 0)
  frame.Hint:SetWordWrap(false)
  frame.Hint:SetTextColor(C.muted[1], C.muted[2], C.muted[3])

  frame:SetScript("OnShow", Update)
  frame:SetScript("OnHide", DropReadyBid)
  return frame
end
ns.Events.On("ReplicateChanged", function()
  if frame and frame:IsVisible() then
    Update()
  end
end)

ns.Events.On("ReplicateDone", function()
  DropReadyBid()
  if frame and frame:IsVisible() then
    Update()
  end
end)

ns.Events.On("BidPlaced", function(job)
  if readyAuction and readyAuction.bidState == "placing" then
    readyAuction.bidState = "placed"
    readyAuction = nil
    if frame and frame:IsVisible() then
      SetStatus(string.format(L["BID_PLACED"], F(job.total or 0)), 0.2, 1, 0.2)
      frame.List:Refresh()
    end
  end
end)

-- A bid at or over the buyout buys it: the game says "bought", not "bid placed".
ns.Events.On("Bought", function(job)
  if job and job.kind == "bid" and readyAuction and readyAuction.bidState == "placing" then
    readyAuction.bidState = "placed"
    readyAuction = nil
    if frame and frame:IsVisible() then
      SetStatus(string.format(L["BID_PLACED"], F(job.total or 0)), 0.2, 1, 0.2)
      frame.List:Refresh()
    end
  end
end)

ns.Events.On("BuyFailed", function(reason, detail)
  if readyAuction then
    readyAuction.bidState = nil
    readyAuction = nil
    if frame and frame:IsVisible() then
      SetStatus(ns.Buy.FailText(reason, detail), 1, 0.3, 0.3)
      frame.List:Refresh()
    end
  end
end)
