-- Auction Detonator: the Goblin Inbox. A window next to the mailbox with every letter: what is in it
-- (icons), who sent it, its subject, how many days it has left and its gold (green) or COD price
-- (red). The gold of the letters shown adds up in the bottom right corner.
--   * Filters on top: all, sold, bought, expired, cancelled, other (each with its count).
--   * "Collect" takes every letter of the filter (Trade/MailCollect.lua); what it took stays in one
--     line over the button until the mailbox closes. A click on a letter opens
--     it (UI/LetterView.lua: the invoice in plain words, the items, the text, Collect). COD letters
--     are never taken: open them in the game's mailbox.
-- The Goblin Mail panel (sending to alts) stays a window of its own, next to this one.
local _, ns = ...

local Inbox = {}
ns.InboxWindow = Inbox

local L = ns.L
local W = ns.Widgets
local F = ns.Util.FormatMoney

local frame
local state = { kind = "all" }

Inbox.KINDS = { "all", "sold", "bought", "expired", "cancelled", "other" }
local KIND_LABEL = { all = "INBOX_ALL", sold = "INBOX_SOLD", bought = "INBOX_BOUGHT", expired = "INBOX_EXPIRED",
  cancelled = "INBOX_CANCELLED", other = "INBOX_OTHER" }
local MAX_ICONS = 6

local function Wanted()
  return state.kind ~= "all" and state.kind or nil
end

-- Green when more than 5 days are left, yellow up to 5, red under 1.
local function DaysText(days)
  local color = days < 1 and "|cffff4040" or (days <= 5 and "|cffffd100" or "|cff40ff40")
  if days < 1 then
    return color .. string.format(L["INBOX_HOURS"], math.max(0, math.floor(days * 24))) .. "|r"
  end
  return color .. string.format(L["INBOX_DAYS"], math.floor(days)) .. "|r"
end
Inbox.DaysText = DaysText

local function Shown()
  local list = {}
  for _, letter in ipairs(ns.Mailbox.Letters()) do
    if state.kind == "all" or letter.kind == state.kind then
      list[#list + 1] = letter
    end
  end
  return list
end

local function SetStatus(text, r, g, b)
  frame.Status:SetText(text or "")
  frame.Status:SetTextColor(r or 1, g or 0.82, b or 0)
end

function Inbox.Refresh()
  if not (frame and frame:IsShown()) then
    return
  end
  local all = ns.Mailbox.Letters()
  for _, kind in ipairs(Inbox.KINDS) do
    local _, count = ns.Mailbox.Totals(kind ~= "all" and kind or nil)
    for _, seg in ipairs(frame.Filters.segments) do
      if seg.value == kind then
        seg.Text:SetText(string.format("%s (%d)", L[KIND_LABEL[kind]], count))
      end
    end
  end
  frame.Filters:SetValue(state.kind)
  local list = Shown()
  frame.List:SetData(list, true)
  frame.Empty:SetShown(#list == 0)
  local gold, takeable = 0, 0
  for _, letter in ipairs(list) do
    gold = gold + letter.money
    if ns.MailCollect.Takeable(letter) then
      takeable = takeable + 1
    end
  end
  frame.Count:SetText(string.format(L[#all == 1 and "INBOX_SHOWING_ONE" or "INBOX_SHOWING"], #list, #all))
  frame.Total:SetText(string.format(L["INBOX_TOTAL"], F(gold)))
  local running = ns.MailCollect.IsRunning()
  frame.Collect:SetText(running and L["INBOX_STOP"] or string.format(L["INBOX_COLLECT"], takeable))
  frame.Collect:SetEnabled(running or takeable > 0)
  frame.Summary:SetText(ns.MailCollect.SummaryText() or "")
end

-- The line under a collection: why the items waited (bags full, or the slots you keep free), or
-- how many letters and how much gold. nil text: nothing to say.
function Inbox.DoneText(letters, gold, reason)
  if reason == "full" then
    return L["INBOX_BAGS_FULL"], 1, 0.3, 0.3
  elseif reason == "free" then
    local summary = ns.MailCollect.LastSummary()
    return string.format(L["INBOX_KEPT_FREE"], summary and summary.keepFree or 0), 1, 0.6, 0.2
  end
  return string.format(L[letters == 1 and "INBOX_COLLECTED_ONE" or "INBOX_COLLECTED"], letters, F(gold)), 0.2, 1, 0.2
end

function Inbox.SetKind(kind)
  state.kind = kind
  Inbox.Refresh()
end

-- The same letter after the mailbox changed (its index moves when others are taken).
-- Its time left goes down while you read: a small gap is the same letter. The best match is at
-- the old place or above it (taking a letter above moves the others up).
local function FirstItem(letter)
  local item = letter.items and letter.items[1]
  return item and (item.link or item.itemID) or nil
end

function Inbox.FindLetter(letter)
  if not letter then
    return nil
  end
  local best, bestGap
  for _, other in ipairs(ns.Mailbox.Letters()) do
    if other.sender == letter.sender and other.subject == letter.subject and other.money == letter.money
      and other.cod == letter.cod and #other.items == #letter.items and FirstItem(other) == FirstItem(letter)
      and math.abs((other.daysLeft or 0) - (letter.daysLeft or 0)) < 0.1 then
      local gap = (letter.index or 0) - (other.index or 0)
      if gap < 0 then
        gap = 1000 - gap -- below the old place: only when nothing fits at or above it
      end
      if not bestGap or gap < bestGap then
        best, bestGap = other, gap
      end
    end
  end
  if best then
    return best
  end
  return nil
end

-- Takes one letter (its items and gold). setStatus(text, r, g, b) tells how it went.
function Inbox.Take(letter, setStatus)
  if not letter or ns.MailCollect.IsRunning() then
    return false
  end
  if letter.cod > 0 then
    setStatus(L["INBOX_COD_SKIP"], 1, 0.3, 0.3)
    return false
  end
  local ok, reason = ns.MailCollect.Take(letter)
  if reason == "moved" then
    setStatus(L["INBOX_LETTER_MOVED"], 1, 0.82, 0)
    ns.Mailbox.Refresh()
  elseif reason == "full" then
    setStatus(L["INBOX_BAGS_FULL"], 1, 0.3, 0.3)
  elseif ok then
    setStatus(string.format(L["INBOX_TOOK"], letter.sender or "?"), 0.2, 1, 0.2)
  end
  return ok
end

-- One item of the letter (a click on its icon): only that one comes to the bags.
function Inbox.TakeItem(letter, item, setStatus)
  if not (letter and item) or ns.MailCollect.IsRunning() then
    return false
  end
  local ok, reason = ns.MailCollect.TakeItem(letter, item)
  if reason == "cod" then
    setStatus(L["INBOX_COD_SKIP"], 1, 0.3, 0.3)
  elseif reason == "moved" or reason == "gone" then
    setStatus(L["INBOX_LETTER_MOVED"], 1, 0.82, 0)
    ns.Mailbox.Refresh()
  elseif reason == "full" then
    setStatus(L["INBOX_BAGS_FULL"], 1, 0.3, 0.3)
  elseif ok then
    local name = item.name or (item.link and item.link:match("%[(.-)%]")) or "?"
    setStatus(string.format(L["INBOX_TOOK_ITEM"], name .. ((item.count or 1) > 1 and (" x" .. item.count) or "")),
      0.2, 1, 0.2)
  end
  return ok
end

-- The letter page: the letter takes the place of the list; Back shows the list again.
local listParts = {}
function Inbox.OpenLetter(letter)
  if not frame then
    return
  end
  for _, part in ipairs(listParts) do
    part:Hide()
  end
  frame.Letter:Show()
  frame.Letter:SetLetter(letter)
  if letter and not letter.wasRead then
    letter.wasRead = true
  end
end

function Inbox.CloseLetter()
  if not frame then
    return
  end
  frame.Letter:Hide()
  for _, part in ipairs(listParts) do
    part:Show()
  end
  Inbox.Refresh()
end

local function CollectClick()
  if ns.MailCollect.IsRunning() then
    ns.MailCollect.Stop()
  else
    ns.MailCollect.Start(Wanted())
  end
  Inbox.Refresh()
end

local function Build()
  frame = W.Window("AuctionDetonatorInbox", L["INBOX_TITLE"])
  frame:SetSize(470, 540)
  frame:SetFrameStrata("HIGH")
  frame:EnableMouse(true)
  frame:Hide()

  local options = {}
  for _, kind in ipairs(Inbox.KINDS) do
    options[#options + 1] = { value = kind, label = L[KIND_LABEL[kind]] }
  end
  frame.Filters = W.Segmented(frame, 74, options, Inbox.SetKind)
  frame.Filters:SetPoint("TOPLEFT", 12, -30)
  for _, seg in ipairs(frame.Filters.segments) do
    seg.Text:SetFontObject(W.FontFor("GameFontNormalSmall"))
  end

  local inset = W.Inset(frame)
  inset:SetPoint("TOPLEFT", 10, -60)
  inset:SetPoint("BOTTOMRIGHT", -10, 86)

  frame.List = W.ScrollList(inset, 38, 11, function(row)
    row.Icons = {}
    for i = 1, MAX_ICONS do
      local icon = row:CreateTexture(nil, "ARTWORK")
      icon:SetSize(16, 16)
      icon:SetPoint("BOTTOMLEFT", 2 + (i - 1) * 18, 3)
      row.Icons[i] = icon
    end
    row.More = W.Text(row, "GameFontHighlightSmall")
    row.More:SetPoint("BOTTOMLEFT", 2 + MAX_ICONS * 18, 5)
    row.Sender = W.Text(row, "GameFontHighlight")
    row.Sender:SetPoint("TOPLEFT", 2, -3)
    row.Sender:SetWidth(200)
    row.Subject = W.Text(row, "GameFontDisableSmall")
    row.Subject:SetPoint("LEFT", row.Sender, "RIGHT", 6, 0)
    row.Subject:SetPoint("RIGHT", row, "RIGHT", -120, 0)
    row.Days = W.Text(row, "GameFontHighlightSmall", nil, "RIGHT")
    row.Days:SetPoint("TOPRIGHT", -4, -4)
    row.Gold = W.Text(row, "GameFontHighlight", nil, "RIGHT")
    row.Gold:SetPoint("BOTTOMRIGHT", -4, 4)
    -- A click opens the letter; Shift+click takes it, as in the game's mailbox.
    row:SetScript("OnClick", function(self)
      if not self.data then
        return
      end
      if IsShiftKeyDown and IsShiftKeyDown() then
        Inbox.Take(self.data, SetStatus)
      else
        Inbox.OpenLetter(self.data)
      end
    end)
    row:SetScript("OnEnter", function(self)
      local letter = self.data
      if not letter then
        return
      end
      GameTooltip:SetOwner(self, "ANCHOR_RIGHT")
      GameTooltip:SetText(letter.subject or "", 1, 0.82, 0, 1, true)
      GameTooltip:AddLine(letter.sender or "?", 0.8, 0.8, 0.8)
      for _, item in ipairs(letter.items) do
        GameTooltip:AddDoubleLine(string.format("|T%s:14:14|t %s", tostring(item.icon or 134400), item.name or "?"),
          "x" .. item.count, 1, 1, 1, 1, 1, 1)
      end
      if letter.money > 0 then
        GameTooltip:AddDoubleLine(L["INBOX_GOLD"], F(letter.money), 0.2, 1, 0.2, 1, 1, 1)
      end
      if letter.cod > 0 then
        GameTooltip:AddDoubleLine(L["INBOX_COD"], F(letter.cod), 1, 0.3, 0.3, 1, 1, 1)
      end
      GameTooltip:AddLine(letter.cod > 0 and L["INBOX_COD_SKIP"] or L["INBOX_CLICK_TIP"], 0.6, 0.6, 0.6, true)
      GameTooltip:Show()
    end)
    row:SetScript("OnLeave", function()
      GameTooltip:Hide()
    end)
  end, function(row, letter)
    for i, icon in ipairs(row.Icons) do
      local item = letter.items[i]
      icon:SetTexture(item and (item.icon or 134400) or nil)
      icon:SetShown(item ~= nil)
    end
    row.More:SetText(#letter.items > MAX_ICONS and ("+" .. (#letter.items - MAX_ICONS)) or "")
    row.Sender:SetText((letter.wasRead and "" or "|cffffd100") .. (letter.sender or "?") .. "|r")
    row.Subject:SetText(letter.subject or "")
    row.Days:SetText(DaysText(letter.daysLeft))
    if letter.cod > 0 then
      row.Gold:SetText("|cffff4040" .. L["INBOX_COD"] .. " " .. F(letter.cod) .. "|r")
    elseif letter.money > 0 then
      row.Gold:SetText("|cff40ff40+|r" .. F(letter.money))
    else
      row.Gold:SetText("")
    end
  end)
  frame.List:SetPoint("TOPLEFT", inset, "TOPLEFT", 6, -6)
  frame.List:SetPoint("BOTTOMRIGHT", inset, "BOTTOMRIGHT", -4, 6)
  frame.List:SetScript("OnSizeChanged", function(list)
    list:FitRows()
  end)
  frame.Empty = W.Text(inset, "GameFontDisable", L["INBOX_EMPTY"], "CENTER")
  frame.Empty:SetPoint("CENTER")

  frame.Collect = W.Button(frame, "", 220, 30, CollectClick)
  frame.Collect.style = "primary"
  frame.Collect:SetPoint("BOTTOMLEFT", 12, 30)
  W.Tooltip(frame.Collect, L["INBOX_COLLECT_TITLE"], L["INBOX_COLLECT_TIP"])
  frame.Count = W.Text(frame, "GameFontHighlightSmall")
  frame.Count:SetPoint("BOTTOMLEFT", 14, 12)
  -- The gold of the letters shown, in the bottom right corner.
  frame.Total = W.Text(frame, "GameFontHighlightLarge", nil, "RIGHT")
  frame.Total:SetPoint("BOTTOMRIGHT", -14, 36)
  frame.Status = W.Text(frame, "GameFontNormalSmall", nil, "RIGHT")
  frame.Status:SetPoint("BOTTOMRIGHT", -14, 12)
  frame.Status:SetPoint("LEFT", frame.Count, "RIGHT", 10, 0)
  -- What the last collection took: it stays until the mailbox closes.
  frame.Summary = W.Text(frame, "GameFontHighlightSmall")
  frame.Summary:SetPoint("BOTTOMLEFT", 14, 68)
  frame.Summary:SetPoint("RIGHT", frame, "RIGHT", -14, 0)
  frame.Summary:SetJustifyH("LEFT")
  frame.Summary:SetWordWrap(false)

  -- The letter page (hidden until a letter is clicked).
  frame.Letter = ns.LetterView.Create(frame, {
    onBack = Inbox.CloseLetter,
    onCollect = function(letter)
      Inbox.Take(letter, function(text, r, g, b)
        frame.Letter.Status:SetText(text or "")
        frame.Letter.Status:SetTextColor(r or 1, g or 0.82, b or 0)
      end)
    end,
    onTakeItem = function(letter, item)
      Inbox.TakeItem(letter, item, function(text, r, g, b)
        frame.Letter.Status:SetText(text or "")
        frame.Letter.Status:SetTextColor(r or 1, g or 0.82, b or 0)
      end)
    end,
  })
  frame.Letter:SetPoint("TOPLEFT", 6, -26)
  frame.Letter:SetPoint("BOTTOMRIGHT", -6, 6)
  frame.Letter:Hide()
  listParts = { frame.Filters, inset, frame.Collect, frame.Count, frame.Total, frame.Status, frame.Summary }
end

function Inbox.GetFrame()
  return frame
end

function Inbox.Show()
  if not (ns.enabled and ns.Features.IsOn("inbox")) then
    return
  end
  -- The Auction Detonator mail window has its own inbox.
  if ns.MailWindow and ns.MailWindow.IsOurs() then
    return
  end
  if not frame then
    Build()
  end
  frame:ClearAllPoints()
  if MailFrame then
    frame:SetPoint("TOPLEFT", MailFrame, "TOPRIGHT", 4, 0)
  else
    frame:SetPoint("CENTER")
  end
  frame:Show()
  if frame.Letter:IsShown() then
    Inbox.CloseLetter()
  end
  ns.Mailbox.Refresh()
  Inbox.Refresh()
  if ns.MailPanel and ns.MailPanel.Dock then
    ns.MailPanel.Dock()
  end
end

function Inbox.Close()
  if frame then
    frame:Hide()
  end
  if ns.MailCollect.IsRunning() then
    ns.MailCollect.Stop()
  end
end

ns.Events.OnGame("MAIL_SHOW", function()
  if ns.enabled then
    Inbox.Show()
  end
end)
ns.Events.OnGame("MAIL_CLOSED", Inbox.Close)
ns.Events.OnGame("PLAYER_INTERACTION_MANAGER_FRAME_HIDE", function(_, kind)
  local types = Enum and Enum.PlayerInteractionType
  if types and types.MailInfo and ns.Compat.Plain(kind) == types.MailInfo then
    Inbox.Close()
  end
end)
local hooked = false
ns.Events.OnGame("MAIL_SHOW", function()
  if not hooked and MailFrame and MailFrame.HookScript then
    hooked = true
    MailFrame:HookScript("OnHide", Inbox.Close)
  end
end)

ns.Events.On("MailboxChanged", function()
  Inbox.Refresh()
  -- The open letter follows the mailbox: the same letter again, or the list when it is gone.
  if frame and frame:IsShown() and frame.Letter:IsShown() then
    local letter = Inbox.FindLetter(frame.Letter.letter)
    if letter then
      frame.Letter:SetLetter(letter)
    else
      Inbox.CloseLetter()
    end
  end
end)
ns.Events.On("MailCollectStep", function(letters, gold)
  if frame and frame:IsShown() then
    SetStatus(string.format(L[letters == 1 and "INBOX_COLLECTING_ONE" or "INBOX_COLLECTING"], letters, F(gold)), 0.2, 1, 0.2)
    Inbox.Refresh()
  end
end)
ns.Events.On("MailCollectDone", function(letters, gold, reason)
  if frame and frame:IsShown() then
    SetStatus(Inbox.DoneText(letters, gold, reason))
    Inbox.Refresh()
  end
end)
