-- AuctionDetonator: "Post my bags", the view (inside the Sell tab). The 31/10/2026 design: how many
-- are to post, still waiting for their price and skipped on top; on the left every item of the bags
-- in a queue with its price and its state (a word in a chip); on the right the item you picked and
-- its rules (never below, never above, hold back N, post at most N, what to do under the floor);
-- at the bottom the progress, Stop, Skip and Post (Enter).
local _, ns = ...

local View = {}
ns.PostScanView = View

local L = ns.L
local W = ns.Widgets
local F = ns.Util.FormatMoney

local frame
local PANEL_WIDTH = 264
local BAND = 56 -- the numbers on top
local FOOT = 56 -- the progress and the buttons at the bottom
local DASH = "\226\128\148"

-- A post that failed: its row goes back to "ready" (Trade/PostScan.lua) and posts again with the
-- next Enter; here it says "Error" (and why, on the mouse) until it posts or the list is new.
local failed = {}
local sending -- the row the last Enter sent

-- The color of each reason (and of the row states).
local GREEN, YELLOW, ORANGE, RED, GREY = { 0.43, 0.89, 0.56 }, { 1, 0.82, 0.4 }, { 1, 0.7, 0.3 },
  { 1, 0.45, 0.4 }, { 0.66, 0.65, 0.63 }
View.REASON_COLORS = {
  undercut = GREEN, normal = YELLOW, ceiling = YELLOW, bait = ORANGE, far = ORANGE, floorPost = ORANGE, vendor = RED,
  floorSkip = RED, nodata = RED, mine = GREY, keep = GREY,
}
local STATUS_COLORS = { posted = GREEN, posting = YELLOW, skipped = GREY, pricing = GREY, missing = GREY }

local function Hex(color)
  return string.format("|cff%02x%02x%02x", color[1] * 255, color[2] * 255, color[3] * 255)
end

-- The short word of a row: its state when it has one (posted, skipped...), else its reason.
local function ShortReason(row)
  if row.status ~= "ready" then
    return Hex(STATUS_COLORS[row.status] or GREY) .. L["POSTSCAN_S_" .. string.upper(row.status)] .. "|r"
  end
  return Hex(View.REASON_COLORS[row.reason] or GREY) .. L["POSTSCAN_R_" .. string.upper(row.reason)] .. "|r"
end
View.ShortReason = ShortReason

-- Which rules counted for a row: the item's own, a list's, or none ("").
local function RuleOrigin(row)
  if row.ruleFrom == "item" then
    return L["POSTSCAN_RULE_ITEM"]
  elseif row.ruleFrom then
    return string.format(L["POSTSCAN_RULE_LIST"], row.ruleFrom)
  end
  return ""
end

-- The long sentence of the item on the right (and which rules counted, when any did; bare: not that).
local function LongReason(row, bare)
  if row.status ~= "ready" then
    return ShortReason(row)
  end
  local rules = ns.PostScan.RulesFor(row)
  local text = L["POSTSCAN_W_" .. string.upper(row.reason)]
  if row.reason == "undercut" and ns.Compat.MatchesCheapest() then
    text = L["POSTSCAN_W_MATCH"] -- WoW: Forever: the same price as the cheapest
  end
  if row.reason == "undercut" then
    text = string.format(text, row.lowest and F(row.lowest) or "?")
  elseif row.reason == "far" then
    local market = ns.DB.ReliableValue(row.priceKey or row.itemID) or ns.DB.VendorBuy(row.itemID)
    text = string.format(text, row.lowest and F(row.lowest) or "?", market and F(market) or "?")
  elseif row.reason == "floorSkip" or row.reason == "floorPost" then
    text = string.format(text, F(rules.floor or 0))
  elseif row.reason == "ceiling" then
    text = string.format(text, F(rules.ceiling or 0))
  elseif row.reason == "keep" then
    text = string.format(text, rules.keep or 0)
  end
  local origin = bare and "" or RuleOrigin(row)
  return Hex(View.REASON_COLORS[row.reason] or GREY) .. text .. "|r" .. (origin ~= "" and (" " .. Hex(GREY) .. origin .. "|r") or "")
end
View.LongReason = LongReason

-- Reasons that leave a row out of the posts (a chip in amber or red says why).
local HELD = { floorSkip = "warn", vendor = "warn", far = "warn", mine = "neutral", keep = "neutral", nodata = "bad" }

-- The state of a row, as a word and a chip kind: awaiting market, ready, posting, posted, skipped,
-- error, not in the bags; a row left out says why (under floor, you're cheapest...).
local function StateOf(row)
  if row.status == "pricing" then
    return L["SELL_STATE_AWAITING"], "info"
  elseif row.status == "posting" then
    return L["POSTSCAN_S_POSTING"], "accent"
  elseif row.status == "posted" then
    return L["POSTSCAN_S_POSTED"], "ok"
  elseif row.status == "skipped" then
    return L["POSTSCAN_S_SKIPPED"], "neutral"
  elseif row.status == "missing" then
    return L["POSTSCAN_S_MISSING"], "bad"
  elseif failed[row.key] then
    return L["SELL_STATE_ERROR"], "bad"
  elseif row.checked and row.price and (row.qty or 0) > 0 then
    return L["SELL_STATE_READY"], "ok"
  elseif row.reason and HELD[row.reason] then
    return L["POSTSCAN_R_" .. string.upper(row.reason)], HELD[row.reason]
  end
  return L["SELL_STATE_UNMARKED"], "neutral"
end
View.StateOf = StateOf

---------------------------------------------------------------- the item on the right

local function NumberBox(parent, width, onChange)
  local box = CreateFrame("EditBox", nil, parent, "InputBoxTemplate")
  box:SetSize(width, 20)
  box:SetAutoFocus(false)
  box:SetNumeric(true)
  box:SetMaxLetters(5)
  box:SetScript("OnTextChanged", function(self, userInput)
    if userInput then
      onChange(tonumber(self:GetText()))
    end
  end)
  box:SetScript("OnEnterPressed", box.ClearFocus)
  box:SetScript("OnEscapePressed", box.ClearFocus)
  return box
end

-- A rounded panel with a title (the 31/10/2026 look).
local function Panel(parent, title, note)
  local panel = CreateFrame("Frame", nil, parent)
  W.Skin(panel, W.COLORS.panel, W.COLORS.border, true)
  W.PanelTitle(panel, title, note)
  return panel
end
local function BuildPanel(parent)
  local C = W.COLORS
  local p = Panel(parent, L["POSTSCAN_PANEL_ITEM"])
  p:SetWidth(PANEL_WIDTH)
  p.Now = p.Note -- "3 / 16": which item of the list

  p.Icon = W.ItemButton(p, 36)
  p.Icon:SetPoint("TOPLEFT", 12, -(W.PANEL_TOP + 8))
  p.Name = W.ItemText(p, "GameFontHighlight")
  p.Name:SetPoint("TOPLEFT", p.Icon, "TOPRIGHT", 10, -2)
  p.Name:SetPoint("RIGHT", -12, 0)
  p.Name:SetWordWrap(false)
  p.Sub = W.Text(p, "GameFontHighlightSmall", "")
  p.Sub:SetPoint("TOPLEFT", p.Name, "BOTTOMLEFT", 0, -4)
  p.Sub:SetPoint("RIGHT", -12, 0)
  p.Sub:SetWordWrap(false)
  p.Sub:SetTextColor(C.muted[1], C.muted[2], C.muted[3])

  -- The price card: price each, and why (or why not).
  local card = CreateFrame("Frame", nil, p)
  card:SetPoint("TOPLEFT", 10, -(W.PANEL_TOP + 52))
  card:SetPoint("RIGHT", -10, 0)
  card:SetHeight(80)
  card.Skin = W.Skin(card, C.raised, C.border, true)
  card.Title = W.Caption(card, L["POSTSCAN_PRICE_EACH"])
  card.Title:SetPoint("TOPLEFT", 10, -8)
  card.Price = ns.Widgets.Readable(card:CreateFontString(nil, "OVERLAY", W.SizedFont("GameFontHighlightLarge", 15, true)))
  card.Price:SetPoint("TOPLEFT", card.Title, "BOTTOMLEFT", 0, -4)
  card.Why = W.Text(card, "GameFontHighlightSmall", "")
  card.Why:SetPoint("TOPLEFT", card.Price, "BOTTOMLEFT", 0, -4)
  card.Why:SetPoint("RIGHT", -8, 0)
  card.Why:SetWordWrap(false)
  card.Rule = W.Text(card, "GameFontHighlightSmall", "")
  card.Rule:SetPoint("TOPLEFT", card.Why, "BOTTOMLEFT", 0, -3)
  card.Rule:SetPoint("RIGHT", -8, 0)
  card.Rule:SetWordWrap(false)
  card.Rule:SetTextColor(C.muted[1], C.muted[2], C.muted[3])
  card:EnableMouse(true)
  W.Tooltip(card, L["POSTSCAN_PRICE_EACH"], function()
    return card.Why:GetText()
  end)
  p.Card = card

  -- Your rules for this item (or, posting from a list, for the list): always the item or list the
  -- boxes were filled for (p.rulePriceKey, p.ruleList).
  local function Rule(field)
    return function(value)
      if p.ruleList then
        ns.Lists.SetRule(p.ruleList, field, value)
      elseif p.rulePriceKey ~= nil then
        ns.PostScan.SetRule(p.rulePriceKey, field, value)
      end
    end
  end
  -- Posting from a list: the boxes show this item's rules, or the list's (they count for every
  -- item of it without rules of its own).
  p.scope = "item"
  p.Scope = W.Segmented(p, 116, {
    { value = "item", label = L["POSTSCAN_SCOPE_ITEM"], tip = L["POSTSCAN_SCOPE_ITEM_TIP"] },
    { value = "list", label = L["POSTSCAN_SCOPE_LIST"], tip = L["POSTSCAN_SCOPE_LIST_TIP"] },
  }, function(value)
    p.scope = value
    p.rowKey = nil -- fill the boxes again
    View.Update()
  end, true)
  p.Scope:SetPoint("TOPLEFT", card, "BOTTOMLEFT", 0, -8)
  p.Scope:SetValue("item")
  p.FloorLabel = W.Caption(p, L["POSTSCAN_FLOOR"])
  p.FloorLabel:SetPoint("TOPLEFT", card, "BOTTOMLEFT", 2, -12)
  p.Floor = W.MoneyInput(p, Rule("floor"))
  p.Floor:SetPoint("TOPLEFT", p.FloorLabel, "BOTTOMLEFT", -6, -3)
  local floorHover = CreateFrame("Frame", nil, p)
  floorHover:SetAllPoints(p.FloorLabel)
  floorHover:EnableMouse(true)
  W.Tooltip(floorHover, L["POSTSCAN_FLOOR"], L["POSTSCAN_FLOOR_TIP"])
  p.CeilingLabel = W.Caption(p, L["POSTSCAN_CEILING"])
  p.CeilingLabel:SetPoint("TOPLEFT", p.FloorLabel, "BOTTOMLEFT", 0, -36)
  p.Ceiling = W.MoneyInput(p, Rule("ceiling"))
  p.Ceiling:SetPoint("TOPLEFT", p.CeilingLabel, "BOTTOMLEFT", -6, -3)
  p.KeepLabel = W.Caption(p, L["POSTSCAN_KEEP"])
  p.KeepLabel:SetPoint("TOPLEFT", p.CeilingLabel, "BOTTOMLEFT", 0, -36)
  p.Keep = NumberBox(p, 60, Rule("keep"))
  p.Keep:SetPoint("TOPLEFT", p.KeepLabel, "BOTTOMLEFT", 4, -4)
  p.MaxLabel = W.Caption(p, L["POSTSCAN_MAX"])
  p.MaxLabel:SetPoint("LEFT", p.KeepLabel, "LEFT", 124, 0)
  p.Max = NumberBox(p, 60, Rule("max"))
  p.Max:SetPoint("TOPLEFT", p.MaxLabel, "BOTTOMLEFT", 4, -4)
  for _, tip in ipairs({ { p.KeepLabel, "POSTSCAN_KEEP" }, { p.MaxLabel, "POSTSCAN_MAX" } }) do
    local hover = CreateFrame("Frame", nil, p)
    hover:SetAllPoints(tip[1])
    hover:EnableMouse(true)
    W.Tooltip(hover, L[tip[2]], L[tip[2] .. "_TIP"])
  end
  p.BelowLabel = W.Caption(p, L["POSTSCAN_BELOW"])
  p.BelowLabel:SetPoint("TOPLEFT", p.KeepLabel, "BOTTOMLEFT", 0, -36)
  p.Below = W.Segmented(p, 118, {
    { value = "skip", label = L["POSTSCAN_BELOW_SKIP"] },
    { value = "floor", label = L["POSTSCAN_BELOW_FLOOR"] },
  }, function(value)
    Rule("below")(value ~= "skip" and value or nil)
  end, true)
  p.Below:SetPoint("TOPLEFT", p.BelowLabel, "BOTTOMLEFT", -2, -5)
  p.Note = W.Text(p, "GameFontHighlightSmall", L["POSTSCAN_RULES_NOTE"])
  p.Note:SetPoint("TOPLEFT", p.Below, "BOTTOMLEFT", 2, -10)
  p.Note:SetPoint("RIGHT", -12, 0)
  p.Note:SetJustifyH("LEFT")
  p.Note:SetWordWrap(true)
  p.Note:SetTextColor(C.muted[1], C.muted[2], C.muted[3])

  -- The result of the list (or of the preview), when no item is picked: ready, posted and the value
  -- posted, skipped and why.
  local summary = CreateFrame("Frame", nil, p)
  summary:SetPoint("TOPLEFT", 12, -(W.PANEL_TOP + 8))
  summary:SetPoint("BOTTOMRIGHT", -12, 12)
  summary.Head = W.Text(summary, "GameFontHighlight", "")
  summary.Head:SetPoint("TOPLEFT", 0, 0)
  summary.Head:SetPoint("RIGHT", 0, 0)
  summary.Head:SetWordWrap(true)
  summary.Body = W.Text(summary, "GameFontHighlightSmall", "")
  summary.Body:SetPoint("TOPLEFT", summary.Head, "BOTTOMLEFT", 0, -10)
  summary.Body:SetPoint("RIGHT", 0, 0)
  summary.Body:SetWordWrap(true)
  if summary.Body.SetSpacing then
    summary.Body:SetSpacing(4)
  end
  summary:Hide()
  p.Summary = summary
  return p
end

-- The word of a "skipped" group of the result.
local function SkipWord(why)
  if why == "skipped" or why == "missing" then
    return L["POSTSCAN_S_" .. string.upper(why)]
  elseif why == "unmarked" then
    return L["SELL_STATE_UNMARKED"]
  end
  return Hex(View.REASON_COLORS[why] or GREY) .. L["POSTSCAN_R_" .. string.upper(why)] .. "|r"
end

local function FillSummary(p)
  local sum = ns.PostScan.Summary()
  local preview = ns.PostScan.IsPreview()
  local C = W.COLORS
  p.Now:SetText(preview and L["POSTSCAN_PREVIEW_TITLE"] or L["POSTSCAN_RESULT_TITLE"])
  if preview then
    p.Summary.Head:SetText(W.Hex(C.warning) .. L["POSTSCAN_PREVIEW_HEAD"] .. "|r")
  elseif ns.PostScan.IsStopped() then
    p.Summary.Head:SetText(L["POSTSCAN_STOPPED_HEAD"])
  elseif sum.awaiting > 0 then
    p.Summary.Head:SetText(string.format(L["POSTSCAN_LOOKING_UP"], sum.awaiting))
  else
    p.Summary.Head:SetText(L["POSTSCAN_NOTHING"])
  end
  local lines = {}
  if preview then
    lines[#lines + 1] = string.format(L["POSTSCAN_SUM_WOULD"], sum.ready, F(sum.readyValue))
  else
    lines[#lines + 1] = string.format(L["POSTSCAN_SUM_READY"], sum.ready, F(sum.readyValue))
    lines[#lines + 1] = W.Hex(C.profit) .. string.format(L["POSTSCAN_SUM_POSTED"], sum.posted, F(sum.postedValue)) .. "|r"
  end
  if sum.awaiting > 0 then
    lines[#lines + 1] = string.format(L["POSTSCAN_SUM_AWAITING"], sum.awaiting)
  end
  lines[#lines + 1] = string.format(L["POSTSCAN_SUM_SKIPPED"], sum.skipped)
  for _, group in ipairs(sum.byReason) do
    lines[#lines + 1] = "   " .. SkipWord(group.reason) .. ": " .. group.count
  end
  p.Summary.Body:SetText(table.concat(lines, "\n"))
end

-- True while you type in one of the rule boxes.
local function Typing(p)
  for _, box in ipairs({ p.Keep, p.Max }) do
    if box:HasFocus() then
      return true
    end
  end
  for _, money in ipairs({ p.Floor, p.Ceiling }) do
    for _, box in ipairs(money.boxes or {}) do
      if box:HasFocus() then
        return true
      end
    end
  end
  return false
end

local function FillRules(p, row)
  p.rulePriceKey = row.priceKey
  local from = ns.PostScan.Source()
  p.ruleList = p.scope == "list" and from or nil
  local rules = p.ruleList and ns.Lists.Rules(p.ruleList) or ns.PostScan.GetRules(row.priceKey)
  p.Floor:SetCopper(rules.floor or 0)
  p.Ceiling:SetCopper(rules.ceiling or 0)
  p.Keep:SetText(rules.keep and tostring(rules.keep) or "")
  p.Max:SetText(rules.max and tostring(rules.max) or "")
  p.Below:SetValue(rules.below or "skip")
end

local function UpdatePanel()
  local p = frame.Panel
  local row, index = ns.PostScan.Focused()
  local rows = ns.PostScan.Rows()
  for _, child in ipairs({ p.Icon, p.Card, p.FloorLabel, p.Floor, p.CeilingLabel, p.Ceiling, p.KeepLabel, p.Keep,
    p.MaxLabel, p.Max, p.BelowLabel, p.Below, p.Note }) do
    child:SetShown(row ~= nil)
  end
  -- The item or list switch, only when you post from a list (the boxes move under it).
  local from = ns.PostScan.Source()
  p.Scope:SetShown(row ~= nil and from ~= nil)
  if not from and p.scope ~= "item" then
    p.scope = "item"
    p.Scope:SetValue("item")
    p.rowKey = nil
  end
  p.FloorLabel:ClearAllPoints()
  if p.Scope:IsShown() then
    p.FloorLabel:SetPoint("TOPLEFT", p.Scope, "BOTTOMLEFT", 2, -10)
  else
    p.FloorLabel:SetPoint("TOPLEFT", p.Card, "BOTTOMLEFT", 2, -12)
  end
  p.Summary:SetShown(row == nil and #rows > 0)
  if not row then
    p.Now:SetText(#rows > 0 and L["POSTSCAN_NOTHING"] or "")
    if #rows > 0 then
      FillSummary(p)
    end
    p.Name:SetText("")
    p.Sub:SetText("")
    p.rowKey, p.rulePriceKey, p.ruleList = nil, nil, nil
    return
  end
  p.Now:SetText(string.format("%d / %d", index, #rows))
  p.Icon:SetItem(row.itemID, nil, row.icon, row.quality, row.count)
  p.Name:SetText(row.name)
  p.Name:SetTextColor(W.QualityColor(row.quality))
  local perDay = ns.DB.SalesPerDay(row.priceKey or row.itemID)
  p.Sub:SetText(string.format(L["POSTSCAN_IN_BAGS"], row.count or 0)
    .. (perDay and perDay > 0 and string.format(L["POSTSCAN_PER_DAY"], ns.Util.FormatCount and ns.Util.FormatCount(perDay)
      or tostring(math.floor(perDay + 0.5))) or ""))
  if row.price and row.status == "ready" and (row.qty or 0) > 0 then
    p.Card.Price:SetText(F(row.price) .. "  |cffaaaaaax" .. row.qty .. "|r")
  else
    p.Card.Price:SetText(row.price and F(row.price) or DASH)
  end
  -- The reason, and on its own line which rules counted.
  p.Card.Why:SetText(failed[row.key] and (W.Hex(W.COLORS.negative) .. failed[row.key] .. "|r") or LongReason(row, true))
  p.Card.Rule:SetText(row.status == "ready" and RuleOrigin(row) or "")
  -- The note under the rules: what the boxes change.
  if p.scope == "list" and from then
    p.Note:SetText(string.format(L["POSTSCAN_RULES_NOTE_LIST"], from))
  elseif row.ruleFrom and row.ruleFrom ~= "item" then
    p.Note:SetText(string.format(L["POSTSCAN_RULES_NOTE_USES"], row.ruleFrom))
  else
    p.Note:SetText(L["POSTSCAN_RULES_NOTE"])
  end
  -- The rules boxes follow the item, but never while you type in them.
  if p.rowKey ~= row.key and not Typing(p) then
    p.rowKey = row.key
    FillRules(p, row)
  end
end
---------------------------------------------------------------- the queue

local COL_ITEM, COL_QTY, COL_PRICE, COL_LOWEST = 22, 196, 240, 330
local STATE_WIDTH = 116 -- the chip of the state, on the right of each row

local function UpdateRow(row, data)
  row.Check:SetChecked(data.checked == true)
  row.Check:SetShown(data.status == "ready" or data.status == "pricing")
  row.Icon:SetTexture(data.icon or 134400)
  row.Name:SetText(data.name)
  row.Name:SetTextColor(W.QualityColor(data.quality))
  row.Qty:SetText(data.qty and tostring(data.qty) or tostring(data.count or ""))
  row.Price:SetText(data.price and F(data.price) or (W.Hex(W.COLORS.muted) .. DASH .. "|r"))
  row.Lowest:SetText(data.lowest and F(data.lowest) or (W.Hex(W.COLORS.muted) .. DASH .. "|r"))
  local word, kind = StateOf(data)
  row.State:Set(word, kind)
  -- The item you look at (it posts next): a soft orange fill and a thin orange outline.
  local focused = ns.PostScan.Focused()
  local picked = focused == data
  row.Current:SetShown(picked)
  for _, line in ipairs(row.Edges) do
    line:SetShown(picked)
  end
  row:SetAlpha((data.status == "posted" or data.status == "skipped") and 0.55 or 1)
end

local function CreateRow(row)
  local C = W.COLORS
  row.Current = row:CreateTexture(nil, "BACKGROUND")
  row.Current:SetAllPoints()
  row.Current:SetColorTexture(C.rowSelected[1], C.rowSelected[2], C.rowSelected[3], C.rowSelected[4])
  row.Current:Hide()
  row.Edges = {}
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
    line:Hide()
    row.Edges[#row.Edges + 1] = line
  end
  row.Check = CreateFrame("CheckButton", nil, row, "UICheckButtonTemplate")
  row.Check:SetSize(20, 20)
  row.Check:SetPoint("LEFT", -2, 0)
  row.Check:SetScript("OnClick", function(self)
    ns.PostScan.SetChecked(self:GetParent().dataIndex, self:GetChecked() and true or false)
  end)
  row.Icon = row:CreateTexture(nil, "ARTWORK")
  row.Icon:SetSize(20, 20)
  row.Icon:SetPoint("LEFT", COL_ITEM, 0)
  row.Name = W.ItemText(row, "GameFontHighlightSmall")
  row.Name:SetPoint("LEFT", row.Icon, "RIGHT", 6, 0)
  row.Name:SetWidth(COL_QTY - COL_ITEM - 30)
  row.Name:SetWordWrap(false)
  row.Qty = W.Text(row, "GameFontHighlightSmall")
  row.Qty:SetPoint("LEFT", COL_QTY, 0)
  row.Price = W.Text(row, "GameFontHighlightSmall")
  row.Price:SetPoint("LEFT", COL_PRICE, 0)
  row.Lowest = W.Text(row, "GameFontHighlightSmall")
  row.Lowest:SetPoint("LEFT", COL_LOWEST, 0)
  row.Lowest:SetAlpha(0.8)
  -- The state: a word in a chip, never the color alone.
  row.State = W.Chip(row, "", "neutral", 18)
  row.State:SetPoint("RIGHT", -4, 0)
  row.Reason = row.State.Text -- the state's word (what the tests and older code read)
  -- A click picks the item: it posts next, and its rules show on the right. A right click: never
  -- sell this item (View.RowMenu).
  row:RegisterForClicks("LeftButtonUp", "RightButtonUp")
  row:SetScript("OnClick", function(self, mouse)
    if mouse == "RightButton" then
      View.RowMenu(self)
      return
    end
    if self.dataIndex then
      -- The picked row again: nothing picked (the result card, or the next to post).
      ns.PostScan.SetFocus(ns.PostScan.FocusIndex() ~= self.dataIndex and self.dataIndex or nil)
    end
  end)
  row:SetScript("OnEnter", function(self)
    if self.data then
      GameTooltip:SetOwner(self, "ANCHOR_RIGHT")
      W.SetItemTooltip(GameTooltip, self.data.itemID, nil, nil)
      GameTooltip:AddLine(" ")
      GameTooltip:AddLine(LongReason(self.data), 1, 1, 1, true)
      if failed[self.data.key] then
        GameTooltip:AddLine(failed[self.data.key], 1, 0.45, 0.4, true)
      end
      GameTooltip:AddLine(L["POSTSCAN_LOCK_HINT"], 0.6, 0.6, 0.6, true)
      GameTooltip:Show()
    end
  end)
  row:SetScript("OnLeave", function()
    GameTooltip:Hide()
  end)
end
---------------------------------------------------------------- locked items

-- The right click on a row: lock the item (never sell it). It leaves the list now and no scan
-- brings it back; the "Locked" button over the list unlocks it.
function View.RowMenu(row)
  local data = row and row.data
  if not (data and row.dataIndex) or data.status == "posting" then
    return nil
  end
  local index, name = row.dataIndex, data.name or "?"
  return W.PopupMenu(row, { { label = L["POSTSCAN_LOCK"], onClick = function()
    if ns.PostScan.Lock(index) then
      frame.Panel.rowKey = nil
      frame.Status:SetText(string.format(L["POSTSCAN_LOCKED_ITEM"], name))
    end
  end } })
end

-- The "Locked: 3" button: the locked items in your bags, one per line; a click unlocks it.
function View.LockedMenu(owner)
  local items = {}
  for _, item in ipairs(ns.PostScan.Locked()) do
    items[#items + 1] = { label = string.format(L["POSTSCAN_UNLOCK"], item.name or ("item:" .. item.itemID)), onClick = function()
      if ns.PostScan.Unlock(item.itemID) then
        frame.Status:SetText(string.format(L["POSTSCAN_UNLOCKED_ITEM"], item.name or "?"))
      end
    end }
  end
  if #items == 0 then
    return nil
  end
  return W.PopupMenu(owner, items)
end

---------------------------------------------------------------- the whole view

-- What the queue is doing now, from what the code knows: a post waiting for the server, the
-- server's queue full (it asks to wait), prices still being looked up. Nothing: no chip.
local function UpdateActivity(pricing)
  local chip = frame.Activity
  local posting = ns.Post.IsBusy()
  for _, row in ipairs(ns.PostScan.Rows()) do
    posting = posting or row.status == "posting"
  end
  local throttled = ns.AH and ns.AH.IsThrottledMessageSystemReady
    and ns.Compat.Plain(ns.AH.IsThrottledMessageSystemReady()) == false
  local preview = ns.PostScan.IsPreview()
  if preview then
    chip:Set(L["POSTSCAN_PREVIEW_CHIP"], "warn") -- always in sight: nothing posts
  elseif posting then
    chip:Set(L["POSTSCAN_S_POSTING"], "accent")
  elseif pricing > 0 and throttled then
    chip:Set(L["POSTSCAN_THROTTLED"], "warn")
  elseif pricing > 0 then
    chip:Set(string.format(L["POSTSCAN_LOOKING_UP"], pricing), "info")
  end
  chip:SetShown(preview or posting or pricing > 0)
  -- The status line follows the chip, or the progress when there is none.
  frame.Status:SetPoint("LEFT", chip:IsShown() and chip or frame.Progress, "RIGHT", chip:IsShown() and 10 or 14, 0)
end

local function Update()
  if not frame then
    return
  end
  local C = W.COLORS
  local rows = ns.PostScan.Rows()
  local done, marked, skipped, pricing = ns.PostScan.Counts()
  -- The cards and the progress count the same rows (Trade/PostScan.lua Counts): they never disagree.
  frame.KPIToPost:SetValue(tostring(marked - done), marked - done > 0 and C.accent or nil)
  frame.KPIAwaiting:SetValue(tostring(pricing), pricing > 0 and C.info or nil)
  frame.KPISkipped:SetValue(tostring(skipped))
  frame.Queue.Note:SetText(#rows > 0 and string.format(L["POSTSCAN_QUEUE_NOTE"], #rows) or "")
  frame.Preview:SetChecked(ns.PostScan.IsPreview())
  frame.StopButton:SetText(ns.PostScan.IsStopped() and L["ALERT_RESULTS_CLOSE"] or L["POSTSCAN_STOP"])
  frame.Source:SetText(ns.PostScan.Source() or L["POSTSCAN_SOURCE_BAGS"])
  -- The locked items in the bags: the button shows only when there are some.
  local locked = #ns.PostScan.Locked()
  frame.Locked:SetText(string.format(L["POSTSCAN_LOCKED"], locked))
  frame.Locked:SetShown(locked > 0)
  frame.Queue.Note:SetPoint("LEFT", locked > 0 and frame.Locked or frame.Source, "RIGHT", 10, 0)
  frame.List:SetData(rows, true)
  frame.Empty:SetShown(#rows == 0)
  frame.MarkAll:SetChecked(frame.MarkAll.getter())
  UpdatePanel()
  -- Progress: posted of the marked ones.
  frame.Progress:SetText(string.format(L["POSTSCAN_PROGRESS"], done, marked))
  local width = frame.Bar:GetWidth() or 0
  frame.Bar.Fill:SetWidth(math.max(1, marked > 0 and width * done / marked or 1))
  frame.Bar.Fill:SetShown(done > 0)
  UpdateActivity(pricing)
  local current = ns.PostScan.Current()
  local focused = ns.PostScan.Focused()
  frame.PostButton:SetEnabled(current ~= nil)
  frame.SkipButton:SetEnabled(focused ~= nil and (focused.status == "ready" or focused.status == "pricing"))
  -- "All done" only when every marked row is posted and nothing is still on its way.
  if marked > 0 and done == marked and pricing == 0 then
    frame.Status:SetText(W.Hex(C.profit) .. string.format(L["POSTSCAN_DONE"], done) .. "|r")
  end
end
View.Update = Update

-- Queue from My bags (nil) or a list, and look up the prices again.
function View.UseSource(name)
  failed, sending = {}, nil
  frame.Panel.rowKey = nil
  ns.PostScan.SetSource(name)
  ns.PostScan.Start()
end

-- MUST run from a click or the Enter key.
function View.PostNext()
  if ns.PostScan.IsPreview() then
    frame.Status:SetText(W.Hex(W.COLORS.warning) .. L["POSTSCAN_PREVIEW_ENTER"] .. "|r") -- Enter posts nothing
    return
  end
  frame.Status:SetText("")
  local row = ns.PostScan.Current()
  if ns.PostScan.PostNext() then
    if row and row.status == "posting" then
      failed[row.key] = nil
      sending = row
    end
    Update()
  end
end

-- One number card of the band on top.
local function Card(parent, caption, previous)
  local card = W.KPI(parent, caption, 140, BAND)
  if previous then
    card:SetPoint("LEFT", previous, "RIGHT", 8, 0)
  else
    card:SetPoint("TOPLEFT", 0, 0)
  end
  return card
end
function View.Create(parent, onBack)
  local C = W.COLORS
  frame = CreateFrame("Frame", nil, parent)
  View.frame = frame

  -- On top: to post, waiting for a price, skipped; Scan again and Back on the right.
  local band = CreateFrame("Frame", nil, frame)
  band:SetPoint("TOPLEFT", 0, 0)
  band:SetPoint("TOPRIGHT", 0, 0)
  band:SetHeight(BAND)
  frame.KPIToPost = Card(band, L["POSTSCAN_KPI_TOPOST"])
  frame.KPIAwaiting = Card(band, L["POSTSCAN_KPI_AWAITING"], frame.KPIToPost)
  frame.KPISkipped = Card(band, L["POSTSCAN_KPI_SKIPPED"], frame.KPIAwaiting)
  frame.BackButton = W.Button(band, "<  " .. L["BACK"], 96, 30, function()
    if onBack then
      onBack()
    end
  end)
  frame.BackButton:SetPoint("RIGHT", 0, 0)
  frame.RescanButton = W.Button(band, L["POSTSCAN_RESCAN"], 120, 30, function()
    failed, sending = {}, nil
    ns.PostScan.Start()
  end)
  frame.RescanButton:SetPoint("RIGHT", frame.BackButton, "LEFT", -8, 0)
  W.Tooltip(frame.RescanButton, L["POSTSCAN_RESCAN"], L["POSTSCAN_RESCAN_TIP"])
  -- The preview: the prices and reasons of every item, and nothing posts.
  frame.Preview = W.Checkbox(band, L["POSTSCAN_PREVIEW"], function()
    return ns.PostScan.IsPreview()
  end, function(value)
    frame.Status:SetText("")
    ns.PostScan.SetPreview(value)
  end)
  frame.Preview:SetPoint("RIGHT", frame.RescanButton, "LEFT", -(math.ceil(frame.Preview.Label:GetStringWidth() or 60) + 14), 0)
  W.Tooltip(frame.Preview, L["POSTSCAN_PREVIEW"], L["POSTSCAN_PREVIEW_TIP"])

  -- At the bottom: the progress (posted of the marked ones), what is going on, Stop, Skip, Post.
  local foot = CreateFrame("Frame", nil, frame)
  foot:SetPoint("BOTTOMLEFT", 0, 0)
  foot:SetPoint("BOTTOMRIGHT", 0, 0)
  foot:SetHeight(FOOT)
  W.Skin(foot, C.panel, C.border, true)
  frame.Foot = foot
  frame.PostButton = W.Button(foot, L["POSTSCAN_POST"], 180, 36, function()
    View.PostNext()
  end)
  frame.PostButton.style = "primary"
  frame.PostButton:SetPoint("RIGHT", -10, 0)
  frame.SkipButton = W.Button(foot, L["POSTSCAN_SKIP"], 90, 30, function()
    frame.Status:SetText("")
    ns.PostScan.Skip()
  end)
  frame.SkipButton:SetPoint("RIGHT", frame.PostButton, "LEFT", -8, 0)
  -- Stop: nothing more posts and the result shows; pressed again (Close), back to the Sell page.
  frame.StopButton = W.Button(foot, L["POSTSCAN_STOP"], 80, 30, function()
    if ns.PostScan.IsStopped() or #ns.PostScan.Rows() == 0 then
      ns.PostScan.Clear()
      if onBack then
        onBack()
      end
    else
      frame.Status:SetText("")
      ns.PostScan.Stop()
    end
  end)
  frame.StopButton:SetPoint("RIGHT", frame.SkipButton, "LEFT", -8, 0)
  W.Tooltip(frame.StopButton, L["POSTSCAN_STOP"], L["POSTSCAN_STOP_RESULT_TIP"])
  local progressCaption = W.Caption(foot, L["POSTSCAN_PROGRESS_CAPTION"])
  progressCaption:SetPoint("TOPLEFT", 12, -12)
  frame.Progress = ns.Widgets.Readable(foot:CreateFontString(nil, "OVERLAY", W.SizedFont("GameFontHighlight", 12, true)))
  frame.Progress:SetPoint("LEFT", progressCaption, "RIGHT", 8, 0)
  frame.Activity = W.Chip(foot, "", "info", 18)
  frame.Activity:SetPoint("LEFT", frame.Progress, "RIGHT", 10, 0)
  frame.Activity:Hide()
  frame.Status = W.Text(foot, "GameFontHighlightSmall", "")
  frame.Status:SetPoint("LEFT", frame.Activity, "RIGHT", 10, 0)
  frame.Status:SetPoint("RIGHT", frame.StopButton, "LEFT", -12, 0)
  frame.Status:SetJustifyH("LEFT")
  W.OneLine(frame.Status)
  frame.Bar = CreateFrame("Frame", nil, foot)
  frame.Bar:SetHeight(8)
  frame.Bar:SetPoint("BOTTOMLEFT", 12, 12)
  frame.Bar:SetPoint("RIGHT", frame.StopButton, "LEFT", -16, 0)
  frame.Bar.Skin = W.Skin(frame.Bar, C.ground, C.border, true)
  frame.Bar.Fill = frame.Bar:CreateTexture(nil, "ARTWORK")
  frame.Bar.Fill:SetPoint("TOPLEFT")
  frame.Bar.Fill:SetPoint("BOTTOMLEFT")
  frame.Bar.Fill:SetWidth(1)
  W.RoundTexture(frame.Bar.Fill)
  frame.Bar.Fill:SetVertexColor(C.accent[1], C.accent[2], C.accent[3])

  -- The item on the right, the queue on the left.
  frame.Panel = BuildPanel(frame)
  frame.Panel:SetPoint("TOPRIGHT", 0, -(BAND + 8))
  frame.Panel:SetPoint("BOTTOMRIGHT", foot, "TOPRIGHT", 0, 8)
  local queue = Panel(frame, L["POSTSCAN_PANEL_QUEUE"])
  queue:SetPoint("TOPLEFT", 0, -(BAND + 8))
  queue:SetPoint("BOTTOMRIGHT", frame.Panel, "BOTTOMLEFT", -8, 0)
  frame.Queue = queue
  -- Mark all, on the right of the queue's title (the marks are the first column).
  local function AllMarked()
    for _, row in ipairs(ns.PostScan.Rows()) do
      if (row.status == "ready" or row.status == "pricing") and not row.checked then
        return false
      end
    end
    return #ns.PostScan.Rows() > 0
  end
  frame.MarkAll = W.Checkbox(queue, L["POSTSCAN_MARK_ALL"], AllMarked, function(value)
    ns.PostScan.SetAllChecked(value)
  end)
  frame.MarkAll.getter = AllMarked
  frame.MarkAll.Label:SetFontObject(W.FontFor("GameFontHighlightSmall"))
  frame.MarkAll:SetPoint("TOPRIGHT", -(math.ceil(frame.MarkAll.Label:GetStringWidth() or 60) + 14), -5)
  -- Where the items come from: My bags, or one of your lists (only its items in the bags).
  frame.Source = W.Button(queue, L["POSTSCAN_SOURCE_BAGS"], 150, 20, function(self)
    local items = { { label = L["POSTSCAN_SOURCE_BAGS"], onClick = function()
      View.UseSource(nil)
    end } }
    for _, name in ipairs(ns.Lists.Names()) do
      items[#items + 1] = { label = name, onClick = function()
        View.UseSource(name)
      end }
    end
    W.PopupMenu(self, items)
  end)
  frame.Source:SetPoint("LEFT", queue.Title, "RIGHT", 10, 0)
  frame.Source.minWidth = nil -- a long list name ends in "..." (the button keeps its width)
  W.DropdownArrow(frame.Source)
  local sourceLabel = frame.Source:GetFontString()
  if sourceLabel then
    sourceLabel:ClearAllPoints()
    sourceLabel:SetPoint("LEFT", 6, 0)
    sourceLabel:SetPoint("RIGHT", -20, 0)
    sourceLabel:SetWordWrap(false)
  end
  W.Tooltip(frame.Source, L["POSTSCAN_SOURCE"], L["POSTSCAN_SOURCE_TIP"])
  -- The items you locked (never sell) that are in your bags: a click on one unlocks it.
  frame.Locked = W.Button(queue, string.format(L["POSTSCAN_LOCKED"], 0), 104, 20, function(self)
    View.LockedMenu(self)
  end)
  frame.Locked:SetPoint("LEFT", frame.Source, "RIGHT", 8, 0)
  W.Tooltip(frame.Locked, L["POSTSCAN_LOCKED_TITLE"], L["POSTSCAN_LOCKED_TIP"])
  frame.Locked:Hide()
  queue.Note:ClearAllPoints()
  queue.Note:SetPoint("LEFT", frame.Source, "RIGHT", 10, 0)
  queue.Note:SetPoint("RIGHT", frame.MarkAll, "LEFT", -8, 0)

  -- The columns' header, on a raised strip.
  local headerBg = queue:CreateTexture(nil, "BACKGROUND", nil, -5)
  headerBg:SetPoint("TOPLEFT", 6, -(W.PANEL_TOP + 2))
  headerBg:SetPoint("TOPRIGHT", -6, -(W.PANEL_TOP + 2))
  headerBg:SetHeight(22)
  headerBg:SetColorTexture(C.raised[1], C.raised[2], C.raised[3], 1)
  local header = CreateFrame("Frame", nil, queue)
  header:SetPoint("TOPLEFT", 10, -(W.PANEL_TOP + 5))
  header:SetPoint("RIGHT", -(STATE_WIDTH + 22), 0)
  header:SetHeight(16)
  for _, col in ipairs({ { L["COL_ITEM"], COL_ITEM }, { L["COL_QTY"], COL_QTY }, { L["POSTSCAN_COL_PRICE"], COL_PRICE },
    { L["POSTSCAN_COL_LOWEST"], COL_LOWEST } }) do
    W.Caption(header, col[1]):SetPoint("LEFT", col[2], 0)
  end
  local stateTitle = W.Caption(queue, L["POSTSCAN_COL_STATE"])
  stateTitle:SetPoint("RIGHT", headerBg, "RIGHT", -24, 0)
  frame.List = W.ScrollList(queue, 26, 18, CreateRow, UpdateRow)
  frame.List:SetPoint("TOPLEFT", queue, "TOPLEFT", 10, -(W.PANEL_TOP + 28))
  frame.List:SetPoint("BOTTOMRIGHT", queue, "BOTTOMRIGHT", -6, 8)
  frame.List:SetScript("OnSizeChanged", function(self)
    self:FitRows()
  end)
  W.AutoColumns(frame.List, header, { "Name", "Qty", "Price", "Lowest" },
    { offset = COL_ITEM + 26, firstTitle = COL_ITEM, right = STATE_WIDTH + 8 })

  -- Nothing to post: why, and what to do.
  frame.Empty = W.EmptyState(queue, 360)
  frame.Empty:SetPoint("CENTER", queue, "CENTER", 0, 10)
  frame.Empty:Set(L["POSTSCAN_EMPTY"], L["POSTSCAN_EMPTY_BODY"], L["POSTSCAN_RESCAN"], function()
    failed, sending = {}, nil
    ns.PostScan.Start()
  end)
  frame.Empty:Hide()

  frame:SetScript("OnShow", function()
    failed, sending = {}, nil
    Update()
  end)
  return frame
end

ns.Events.On("PostScanChanged", function()
  if frame and frame:IsVisible() then
    Update()
  end
end)

-- The server is ready again: the "server busy" chip goes.
ns.Events.OnGame("AUCTION_HOUSE_THROTTLED_SYSTEM_READY", function()
  if frame and frame:IsVisible() then
    Update()
  end
end)

ns.Events.On("PostScanWarning", function(row, value, kind)
  if frame and frame:IsVisible() then
    local key = kind == "vendor" and "CART_BELOW_VENDOR" or "CART_BELOW_MARKET"
    frame.Status:SetText("|cffff4040" .. string.format(L[key], row.name, F(value)) .. "|r")
  end
end)

ns.Events.On("PostNeedsConfirm", function()
  if frame and frame:IsVisible() then
    frame.Status:SetText("|cffffd100" .. L["SERVER_ASKS_CONFIRM"] .. "|r")
  end
end)

ns.Events.On("Posted", function()
  if sending then
    failed[sending.key] = nil
    sending = nil
  end
end)

ns.Events.On("PostFailed", function(reason, _, detail)
  local text = ns.Post.FailText(reason, detail)
  if sending and reason ~= "cancelled" and reason ~= "closed" then
    failed[sending.key] = text -- the row says "Error" until it posts
  end
  sending = nil
  if frame and frame:IsVisible() and reason ~= "cancelled" and reason ~= "closed" then
    frame.Status:SetText("|cffff4040" .. text .. "|r")
    Update()
  end
end)