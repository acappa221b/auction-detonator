-- Auction Detonator: one letter, opened. Who sent it, the subject, the auction house's invoice in
-- plain words (sold for, the fee, what you receive; or what you paid and what it is worth now), the
-- items, the text, and Collect. Used by the Goblin Inbox (next to the game's mailbox) and by the
-- Auction Detonator mail window.
local _, ns = ...

local LetterView = {}
ns.LetterView = LetterView

local L = ns.L
local W = ns.Widgets
local F = ns.Util.FormatMoney

local MAX_ITEMS = 12

-- Kind of letter: its word and color.
LetterView.KIND = {
  sold = { "INBOX_SOLD", { 0.43, 0.89, 0.56 } },
  bought = { "INBOX_BOUGHT", { 0.61, 0.78, 1 } },
  expired = { "INBOX_EXPIRED", { 0.66, 0.65, 0.63 } },
  cancelled = { "INBOX_CANCELLED", { 0.66, 0.65, 0.63 } },
  other = { "INBOX_OTHER", { 0.84, 0.66, 1 } },
}

function LetterView.KindText(kind)
  local info = LetterView.KIND[kind] or LetterView.KIND.other
  local color = info[2]
  return string.format("|cff%02x%02x%02x%s|r", color[1] * 255, color[2] * 255, color[3] * 255,
    string.upper(L[info[1]]))
end

-- One line under the letter's name in a list: what it is about, in plain words.
function LetterView.Summary(letter)
  local invoice = letter.invoice
  if invoice and invoice.kind == "sold" then
    return string.format(L["LETTER_SOLD_LINE"], F(invoice.price), F(invoice.fee))
  elseif invoice and invoice.kind == "bought" then
    return string.format(L["LETTER_PAID_LINE"], F(invoice.price))
  elseif letter.kind == "expired" then
    return L["LETTER_EXPIRED_LINE"]
  elseif letter.kind == "cancelled" then
    return L["LETTER_CANCELLED_LINE"]
  end
  return (letter.sender or "?") .. (letter.subject and letter.subject ~= "" and (" · " .. letter.subject) or "")
end

-- The value of a letter: what comes in (green), what you paid (orange), or nothing.
function LetterView.ValueText(letter)
  if letter.cod and letter.cod > 0 then
    return "|cffff4040" .. L["INBOX_COD"] .. " " .. F(letter.cod) .. "|r"
  elseif letter.money and letter.money > 0 then
    return "|cff6ee38f+" .. F(letter.money) .. "|r"
  elseif letter.invoice and letter.invoice.kind == "bought" then
    return "|cffff9c7a" .. F(letter.invoice.price) .. "|r"
  end
  return "|cff8f8c86-|r"
end

-- A small card: a title and a value.
local function Card(parent)
  local card = CreateFrame("Frame", nil, parent)
  card:SetHeight(50)
  card.Skin = W.Skin(card, { 0.078, 0.078, 0.078 }, W.COLORS.border, true)
  card.Title = W.Text(card, "GameFontNormalSmall", "")
  card.Title:SetPoint("TOPLEFT", 10, -8)
  card.Title:SetTextColor(0.56, 0.55, 0.53)
  card.Value = W.Text(card, "GameFontHighlightLarge", "")
  card.Value:SetPoint("TOPLEFT", card.Title, "BOTTOMLEFT", 0, -4)
  card.Value:SetPoint("RIGHT", -6, 0)
  card.Value:SetWordWrap(false)
  function card:Set(title, value, good)
    self.Title:SetText(title)
    self.Value:SetText(value)
    if good == true then
      self.Skin:SetColors({ 0.078, 0.125, 0.06 }, { 0.18, 0.3, 0.14 })
    elseif good == false then
      self.Skin:SetColors({ 0.16, 0.07, 0.06 }, { 0.35, 0.16, 0.12 })
    else
      self.Skin:SetColors({ 0.078, 0.078, 0.078 }, W.COLORS.border)
    end
    self:Show()
  end
  return card
end

-- opts: { onBack = fn (a "< Back" button), onReply = fn(letter), onCollect = fn(letter),
--         onTakeItem = fn(letter, item) (a click on an item's icon) }
function LetterView.Create(parent, opts)
  opts = opts or {}
  local view = CreateFrame("Frame", nil, parent)

  view.Kind = W.Text(view, "GameFontNormalSmall", "")
  view.Kind:SetPoint("TOPLEFT", 14, -14)
  view.From = W.Text(view, "GameFontDisableSmall", "")
  view.From:SetPoint("LEFT", view.Kind, "RIGHT", 10, 0)
  if opts.onBack then
    view.Back = W.Button(view, "<  " .. L["BACK"], 96, 22, opts.onBack)
    view.Back:SetPoint("TOPRIGHT", -10, -8)
  end
  view.Subject = W.Text(view, "GameFontNormalLarge", "")
  view.Subject:SetPoint("TOPLEFT", view.Kind, "BOTTOMLEFT", 0, -10)
  view.Subject:SetPoint("RIGHT", -14, 0)
  view.Subject:SetTextColor(1, 1, 1)
  view.Subject:SetJustifyH("LEFT")
  view.Subject:SetWordWrap(true)

  -- The invoice: three cards side by side.
  view.Cards = {}
  for i = 1, 3 do
    local card = Card(view)
    card:SetPoint("TOP", view.Subject, "BOTTOM", 0, -12)
    view.Cards[i] = card
  end
  view:SetScript("OnSizeChanged", function(self, width)
    local each = math.floor(((width or 400) - 28 - 16) / 3)
    for i, card in ipairs(self.Cards) do
      card:ClearAllPoints()
      card:SetPoint("TOPLEFT", self.Subject, "BOTTOMLEFT", (i - 1) * (each + 8), -12)
      card:SetWidth(each)
    end
  end)

  -- The deposit back of a sale, on its own line: it does not fit in a card.
  view.CardsNote = W.Text(view, "GameFontNormalSmall", "")
  view.CardsNote:SetPoint("TOPLEFT", view.Cards[1], "BOTTOMLEFT", 0, -6)
  view.CardsNote:SetPoint("RIGHT", -14, 0)
  view.CardsNote:SetTextColor(0.67, 0.67, 0.67)
  view.CardsNote:Hide()

  -- The items.
  view.ItemsLabel = W.Text(view, "GameFontNormalSmall", L["LETTER_ITEMS"])
  view.ItemsLabel:SetTextColor(0.56, 0.55, 0.53)
  view.Items = {}
  for i = 1, MAX_ITEMS do
    local button = W.ItemButton(view, 32)
    if i == 1 then
      button:SetPoint("TOPLEFT", view.ItemsLabel, "BOTTOMLEFT", 0, -6)
    else
      button:SetPoint("LEFT", view.Items[i - 1], "RIGHT", 4, 0)
    end
    button:SetScript("OnEnter", function(self)
      if self.index and self.slot then
        GameTooltip:SetOwner(self, "ANCHOR_RIGHT")
        if GameTooltip.SetInboxItem then
          GameTooltip:SetInboxItem(self.index, self.slot)
        elseif self.link then
          GameTooltip:SetHyperlink(self.link)
        end
        if opts.onTakeItem and view.letter and view.letter.cod == 0 then
          GameTooltip:AddLine(" ")
          GameTooltip:AddLine(L["LETTER_TAKE_ITEM_TIP"], 0.2, 1, 0.2)
        end
        GameTooltip:Show()
      end
    end)
    -- A click takes only this item (13/11/2026: before, only Collect took the whole letter).
    button:SetScript("OnClick", function(self, mouse)
      if mouse ~= "LeftButton" or not (self.item and view.letter and opts.onTakeItem) then
        return
      end
      opts.onTakeItem(view.letter, self.item)
    end)
    button:SetScript("OnLeave", function()
      GameTooltip:Hide()
    end)
    view.Items[i] = button
  end

  -- The text, with a scroll when it is long.
  view.TextLabel = W.Text(view, "GameFontNormalSmall", L["LETTER_TEXT"])
  view.TextLabel:SetTextColor(0.56, 0.55, 0.53)
  local scroll = CreateFrame("ScrollFrame", nil, view)
  scroll:SetPoint("TOPLEFT", view.TextLabel, "BOTTOMLEFT", 0, -6)
  scroll:SetPoint("RIGHT", -14, 0)
  scroll:SetPoint("BOTTOM", 0, 52)
  scroll.Skin = W.Skin(scroll, { 0.078, 0.078, 0.078 }, W.COLORS.border, true)
  local holder = CreateFrame("Frame", nil, scroll)
  holder:SetSize(300, 20)
  scroll:SetScrollChild(holder)
  view.Body = W.Text(holder, "GameFontHighlight", "")
  view.Body:SetPoint("TOPLEFT", 10, -8)
  view.Body:SetJustifyH("LEFT")
  view.Body:SetJustifyV("TOP")
  view.Body:SetWordWrap(true)
  scroll:EnableMouseWheel(true)
  scroll:SetScript("OnMouseWheel", function(self, delta)
    local top = math.max(0, (view.Body:GetStringHeight() or 0) + 16 - (self:GetHeight() or 0))
    self:SetVerticalScroll(math.max(0, math.min(top, (self:GetVerticalScroll() or 0) - delta * 20)))
  end)
  scroll:SetScript("OnSizeChanged", function(_, width)
    holder:SetWidth(width or 300)
    view.Body:SetWidth(math.max(50, (width or 300) - 20))
  end)
  view.Scroll = scroll

  -- Collect and Reply.
  view.Collect = W.Button(view, L["LETTER_COLLECT"], 150, 30, function()
    if view.letter and opts.onCollect then
      opts.onCollect(view.letter)
    end
  end)
  view.Collect.style = "primary"
  view.Collect:SetPoint("BOTTOMLEFT", 14, 12)
  view.Reply = W.Button(view, L["LETTER_REPLY"], 110, 30, function()
    if view.letter and opts.onReply then
      opts.onReply(view.letter)
    end
  end)
  view.Reply:SetPoint("BOTTOMRIGHT", -14, 12)
  view.Status = W.Text(view, "GameFontNormalSmall", "")
  view.Status:SetPoint("LEFT", view.Collect, "RIGHT", 10, 0)
  view.Status:SetPoint("RIGHT", view.Reply, "LEFT", -10, 0)
  view.Status:SetJustifyH("LEFT")

  view.Nothing = W.Text(view, "GameFontDisable", L["LETTER_PICK"], "CENTER")
  view.Nothing:SetPoint("CENTER")

  local function SetShownAll(on)
    for _, region in ipairs({ view.Kind, view.From, view.Subject, view.ItemsLabel, view.TextLabel, view.Scroll,
      view.Collect, view.Reply, view.Status }) do
      region:SetShown(on)
    end
    view.Nothing:SetShown(not on)
  end

  -- Shows a letter (nil: "pick a letter").
  function view:SetLetter(letter)
    local previous = self.letter
    self.letter = letter
    if not letter then
      for _, card in ipairs(self.Cards) do
        card:Hide()
      end
      for _, button in ipairs(self.Items) do
        button:Hide()
      end
      self.CardsNote:Hide()
      SetShownAll(false)
      return
    end
    SetShownAll(true)
    self.Kind:SetText(LetterView.KindText(letter.kind))
    self.From:SetText(string.format(L["LETTER_FROM"], letter.sender or "?") .. " · " .. ns.InboxWindow.DaysText(letter.daysLeft))
    self.Subject:SetText(letter.subject or "")
    -- The invoice, in plain words.
    for _, card in ipairs(self.Cards) do
      card:Hide()
    end
    self.CardsNote:Hide()
    local invoice = letter.invoice
    if invoice and invoice.kind == "sold" then
      self.Cards[1]:Set(L["LETTER_SOLD_FOR"], F(invoice.price))
      self.Cards[2]:Set(L["LETTER_FEE"], F(invoice.fee))
      if invoice.deposit > 0 then
        self.CardsNote:SetText(string.format(L["LETTER_DEPOSIT_BACK"], F(invoice.deposit)))
        self.CardsNote:Show()
      end
      self.Cards[3]:Set(L["LETTER_YOU_RECEIVE"], F(letter.money), true)
    elseif invoice and invoice.kind == "bought" then
      self.Cards[1]:Set(L["LETTER_YOU_PAID"], F(invoice.price))
      local itemID = letter.items[1] and letter.items[1].itemID
      local market = itemID and ns.DB.GetMarketValue(itemID)
      if market then
        local worth = market * (invoice.count or 1)
        self.Cards[2]:Set(L["LETTER_WORTH_NOW"], F(worth))
        local gain = ns.Pricing.Net(worth) - invoice.price
        self.Cards[3]:Set(L["LETTER_IF_RESOLD"], (gain >= 0 and "+" or "-") .. F(math.abs(gain)), gain >= 0)
      end
    else
      if letter.money > 0 then
        self.Cards[1]:Set(L["INBOX_GOLD"], F(letter.money), true)
      end
      if letter.cod > 0 then
        self.Cards[letter.money > 0 and 2 or 1]:Set(L["INBOX_COD"], F(letter.cod), false)
      end
    end
    -- The items.
    local count = 0
    for i, button in ipairs(self.Items) do
      local item = letter.items[i]
      if item then
        count = count + 1
        button.Icon:SetTexture(item.icon or 134400)
        button.Count:SetText((item.count or 1) > 1 and tostring(item.count) or "")
        button.index, button.slot, button.link, button.item = letter.index, item.slot, item.link, item
        button:Show()
      else
        button:Hide()
      end
    end
    local above = self.CardsNote:IsShown() and self.CardsNote or (self.Cards[1]:IsShown() and self.Cards[1]) or self.Subject
    self.ItemsLabel:ClearAllPoints()
    self.ItemsLabel:SetPoint("TOPLEFT", above, "BOTTOMLEFT", 0, -14)
    self.ItemsLabel:SetShown(count > 0)
    self.TextLabel:ClearAllPoints()
    if count > 0 then
      self.TextLabel:SetPoint("TOPLEFT", self.Items[1], "BOTTOMLEFT", 0, -14)
    else
      self.TextLabel:SetPoint("TOPLEFT", above, "BOTTOMLEFT", 0, -14)
    end
    -- The text (auction house letters have none). Read once per letter: reading it talks to the
    -- server, and a refresh while collecting made the game ignore the next take.
    local textKey = (letter.sender or "") .. "|" .. (letter.subject or "") .. "|" .. tostring(letter.daysLeft)
    if self.textKey ~= textKey and not ns.MailCollect.IsRunning() then
      self.textKey = textKey
      self.text = ns.Mailbox.Text(letter.index)
      self.Scroll:SetVerticalScroll(0)
    end
    local text = self.textKey == textKey and self.text or ""
    self.Body:SetText(text ~= "" and text or ("|cff8f8c86" .. L["LETTER_NO_TEXT"] .. "|r"))
    -- Collect: never a COD letter (pay it in the game's mailbox).
    self.Collect:SetEnabled(ns.MailCollect.Takeable(letter) and true or false)
    -- The same letter again (the mailbox changed): what the status says stays.
    local same = previous and previous.sender == letter.sender and previous.subject == letter.subject
    if letter.cod > 0 then
      self.Status:SetText("|cffff4040" .. L["INBOX_COD_SKIP"] .. "|r")
    elseif not same then
      self.Status:SetText("")
    end
    self.Reply:SetShown(opts.onReply ~= nil and letter.kind == "other" and letter.sender ~= nil and not letter.isGM)
  end

  view:SetLetter(nil)
  return view
end
