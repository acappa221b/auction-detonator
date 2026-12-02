-- Auction Detonator: the Auction Detonator mail window. With the "Auction Detonator UI" button the game's mailbox
-- window stays open but has no size and no look (the mail session lives with it), and this window
-- takes its place:
--   * Inbox: the letters on the left (kind, what it is, the value, the days left); a click opens the
--     letter on the right (UI/LetterView.lua). "Collect all" takes every letter of the filter.
--   * Send: our own form (to, your alts in their class color and the last names you mailed, subject,
--     text, items, gold or COD).
--     The items go in the game's own send mail, so a right-click on a bag item attaches it.
--   * Goblin Mail: your alts, the letters ready for them and the items that always go to each one
--     (UI/MailPanel.lua, inside this window). "Send to all alts" fills and sends each letter in
--     front of you: the letter of now on the right, and every letter of the run with how it went.
-- "WoW UI" brings the game's window back, with the Goblin Inbox next to it. The choice is kept
-- (Config mailUI).
local _, ns = ...

local MailWindow = {}
ns.MailWindow = MailWindow

local L = ns.L
local W = ns.Widgets
local F = ns.Util.FormatMoney

local TITLE = 40
MailWindow.WIDTH, MailWindow.HEIGHT = 860, 600
local LIST_WIDTH = 440
local SLOTS = 12

local frame
local ourButton -- "Auction Detonator UI" over the game's mailbox (the WoW layout)
local state = { view = "inbox", kind = "all", hidden = false, sending = nil }

-- The Gamepad UI (WoW: Forever): our window only when the controller can drive it (UI/Gamepad.lua:
-- a controller button reached our frames this session); else the game's window stays in sight,
-- where the controller works by itself.
local function GamepadBlocks()
  return ns.Compat.IsGamepadUI() and not (ns.Gamepad and ns.Gamepad.Works())
end

-- Feature Toggle: "mailUI" (the "WoW UI" button turns it off too), under the mail as a whole.
function MailWindow.IsOurs()
  -- Mastercraft compatibility mode: our window too (owner, 11/11/2026). Mastercraft's mail panel
  -- docks on the game's window: the WoW UI button shows it, and a chat line says so once.
  return ns.Features.IsOn("mailWindow") and not GamepadBlocks()
end

-- Feature Toggle off for the Goblin Mail: no tab and no shortcuts for it.
local function UpdateGoblinParts()
  local on = ns.Features.IsOn("goblinMail")
  local views = frame.Views
  if views.segments[3] then
    views.segments[3]:SetShown(on)
    views:SetWidth(views.segments[1]:GetWidth() * (on and 3 or 2) + 4)
  end
  frame.Send.SendAll:SetShown(on)
  frame.Send.Routes:SetShown(on)
end

function MailWindow.GetFrame()
  return frame
end

local function MailOpen()
  return MailFrame ~= nil and MailFrame:IsShown()
end

---------------------------------------------------------------- the game's window, invisible

-- Tells the game whether a letter is being written: a right-click on a bag item then goes into the
-- letter. Until 11/11/2026 the game's own tab function did this for us, but it also writes the
-- mail window's own fields, and those were marked as ours from then on. This call writes nothing
-- in Lua. We never switch the game's mail tabs.
local function TellSending(on)
  if SetSendMailShowing then
    pcall(SetSendMailShowing, on == true)
  end
end

local function HideBlizzard()
  if not MailFrame or state.hidden then
    return
  end
  state.hidden = true
  -- No look, no clicks, off the screen; its scale is never changed (UI/GameWindow.lua says why).
  ns.GameWindow.Hide(MailFrame)
end

-- The game's letter reader gets its look back (it was out of sight while our window was open).
local function RestoreLetter()
  if state.letterHidden and OpenMailFrame then
    OpenMailFrame:SetAlpha(1)
    OpenMailFrame:EnableMouse(true)
  end
  state.letterHidden = nil
end

local function ShowBlizzard()
  RestoreLetter()
  if not (MailFrame and state.hidden) then
    return
  end
  state.hidden = false
  TellSending(SendMailFrame ~= nil and SendMailFrame:IsShown() == true) -- what the game's window shows
  -- Its look, its clicks and its place back (the Goblin Inbox is anchored to it). Off the screen
  -- still, it goes to the top left, where the game keeps it.
  ns.GameWindow.Show(MailFrame)
end

---------------------------------------------------------------- inbox

local function Shown()
  local list = {}
  for _, letter in ipairs(ns.Mailbox.Letters()) do
    if state.kind == "all" or letter.kind == state.kind then
      list[#list + 1] = letter
    end
  end
  return list
end

local function SetInboxStatus(text, r, g, b)
  frame.Inbox.Status:SetText(text or "")
  frame.Inbox.Status:SetTextColor(r or 1, g or 0.82, b or 0)
end

function MailWindow.Refresh()
  if not (frame and frame:IsShown()) then
    return
  end
  local all = ns.Mailbox.Letters()
  local box = frame.Inbox
  for _, seg in ipairs(box.Filters.segments) do
    local _, count = ns.Mailbox.Totals(seg.value ~= "all" and seg.value or nil)
    seg.Text:SetText(string.format("%s (%d)", L[ns.LetterView.KIND[seg.value] and ns.LetterView.KIND[seg.value][1]
      or "INBOX_ALL"], count))
  end
  box.Filters:SetValue(state.kind)
  local list = Shown()
  box.List:SetData(list, true)
  box.Empty:SetShown(#list == 0)
  local gold, takeable = 0, 0
  for _, letter in ipairs(list) do
    gold = gold + letter.money
    if ns.MailCollect.Takeable(letter) then
      takeable = takeable + 1
    end
  end
  local total = math.max(#all, ns.Mailbox.Total and ns.Mailbox.Total() or 0)
  box.Total:SetText(string.format(L[total == 1 and "MAILWIN_TOTAL_ONE" or "MAILWIN_TOTAL"], total, F(gold)))
  local running = ns.MailCollect.IsRunning()
  box.Collect:SetText(running and L["INBOX_STOP"] or string.format(L["INBOX_COLLECT"], takeable))
  box.Collect:SetEnabled(running or takeable > 0)
  box.Summary:SetText(ns.MailCollect.SummaryText() or "")
  frame.Views.segments[1].Text:SetText(string.format("%s (%d)", L["MAILWIN_INBOX"], total))
  -- The open letter follows the mailbox (its index moves when others are taken).
  local open = box.Letter.letter
  if open then
    box.Letter:SetLetter(ns.InboxWindow.FindLetter(open))
  end
end

local function OpenLetter(letter)
  frame.Inbox.Letter:SetLetter(letter)
  if letter then
    letter.wasRead = true
  end
  frame.Inbox.List:Refresh()
end

local function BuildInbox(body)
  local box = CreateFrame("Frame", nil, body)
  box:SetAllPoints()
  local options = {}
  for _, kind in ipairs(ns.InboxWindow.KINDS) do
    local info = ns.LetterView.KIND[kind]
    options[#options + 1] = { value = kind, label = L[info and info[1] or "INBOX_ALL"] }
  end
  box.Filters = W.Segmented(box, 72, options, function(kind)
    state.kind = kind
    MailWindow.Refresh()
  end)
  box.Filters:SetPoint("TOPLEFT", 12, -10)
  for _, seg in ipairs(box.Filters.segments) do
    seg.Text:SetFontObject(W.FontFor("GameFontNormalSmall"))
  end

  local list = CreateFrame("Frame", nil, box)
  list:SetPoint("TOPLEFT", 12, -46)
  list:SetPoint("BOTTOMLEFT", 12, 56)
  list:SetWidth(LIST_WIDTH)
  list.Skin = W.Skin(list, { 0.086, 0.086, 0.086 }, W.COLORS.border, true)
  box.List = W.ScrollList(list, 50, 9, function(row)
    row.Selected = row:CreateTexture(nil, "BACKGROUND")
    row.Selected:SetAllPoints()
    row.Selected:SetColorTexture(1, 0.6, 0.12, 0.14)
    row.Selected:Hide()
    row.Kind = W.Text(row, "GameFontNormalSmall")
    row.Kind:SetPoint("TOPLEFT", 8, -8)
    row.Kind:SetWidth(84)
    row.Title = W.Text(row, "GameFontHighlight")
    row.Title:SetPoint("TOPLEFT", 96, -6)
    row.Title:SetPoint("RIGHT", -96, 0)
    row.Title:SetWordWrap(false)
    row.Sub = W.Text(row, "GameFontDisableSmall")
    row.Sub:SetPoint("TOPLEFT", row.Title, "BOTTOMLEFT", 0, -4)
    row.Sub:SetPoint("RIGHT", -96, 0)
    row.Sub:SetWordWrap(false)
    row.Value = W.Text(row, "GameFontHighlight", nil, "RIGHT")
    row.Value:SetPoint("TOPRIGHT", -8, -6)
    row.Days = W.Text(row, "GameFontHighlightSmall", nil, "RIGHT")
    row.Days:SetPoint("TOPRIGHT", row.Value, "BOTTOMRIGHT", 0, -4)
    row.Line = row:CreateTexture(nil, "BORDER")
    row.Line:SetPoint("BOTTOMLEFT")
    row.Line:SetPoint("BOTTOMRIGHT")
    row.Line:SetHeight(1)
    row.Line:SetColorTexture(0.133, 0.133, 0.133)
    -- A click opens the letter; Shift+click takes it, as in the game's mailbox.
    row:SetScript("OnClick", function(self)
      if not self.data then
        return
      end
      if IsShiftKeyDown and IsShiftKeyDown() then
        ns.InboxWindow.Take(self.data, SetInboxStatus)
      else
        OpenLetter(self.data)
      end
    end)
    row:SetScript("OnEnter", function(self)
      if self.data then
        GameTooltip:SetOwner(self, "ANCHOR_RIGHT")
        GameTooltip:SetText(self.data.subject or "", 1, 0.82, 0, 1, true)
        GameTooltip:AddLine(self.data.sender or "?", 0.8, 0.8, 0.8)
        GameTooltip:AddLine(self.data.cod > 0 and L["INBOX_COD_SKIP"] or L["INBOX_CLICK_TIP"], 0.6, 0.6, 0.6, true)
        GameTooltip:Show()
      end
    end)
    row:SetScript("OnLeave", function()
      GameTooltip:Hide()
    end)
  end, function(row, letter)
    row.Kind:SetText(ns.LetterView.KindText(letter.kind))
    local first = letter.items[1]
    local title = (letter.invoice and letter.invoice.item) or (first and first.name) or letter.subject or "?"
    local count = (letter.invoice and letter.invoice.count) or (first and first.count) or 1
    if count > 1 then
      title = title .. " x" .. count
    end
    row.Title:SetText((letter.wasRead and "" or "|cffffd100") .. title .. "|r")
    row.Sub:SetText(ns.LetterView.Summary(letter))
    row.Value:SetText(ns.LetterView.ValueText(letter))
    row.Days:SetText(ns.InboxWindow.DaysText(letter.daysLeft))
    local open = frame.Inbox.Letter.letter
    row.Selected:SetShown(open ~= nil and open.index == letter.index)
  end)
  box.List:SetPoint("TOPLEFT", 2, -2)
  box.List:SetPoint("BOTTOMRIGHT", -2, 2)
  box.List:SetScript("OnSizeChanged", function(self)
    self:FitRows()
  end)
  box.Empty = W.Text(list, "GameFontDisable", L["INBOX_EMPTY"], "CENTER")
  box.Empty:SetPoint("CENTER")

  local letterPanel = CreateFrame("Frame", nil, box)
  letterPanel:SetPoint("TOPLEFT", list, "TOPRIGHT", 12, 0)
  letterPanel:SetPoint("BOTTOMRIGHT", -12, 56)
  letterPanel.Skin = W.Skin(letterPanel, W.COLORS.panel, W.COLORS.border, true)
  box.Letter = ns.LetterView.Create(letterPanel, {
    onCollect = function(letter)
      ns.InboxWindow.Take(letter, function(text, r, g, b)
        box.Letter.Status:SetText(text or "")
        box.Letter.Status:SetTextColor(r or 1, g or 0.82, b or 0)
      end)
    end,
    onTakeItem = function(letter, item)
      ns.InboxWindow.TakeItem(letter, item, function(text, r, g, b)
        box.Letter.Status:SetText(text or "")
        box.Letter.Status:SetTextColor(r or 1, g or 0.82, b or 0)
      end)
    end,
    onReply = function(letter)
      MailWindow.ShowView("send")
      frame.Send.To:SetText(letter.sender or "")
      frame.Send.Subject:SetText((letter.subject or ""):find("^RE: ") and letter.subject or ("RE: " .. (letter.subject or "")))
      frame.Send.Body:SetFocus()
    end,
  })
  box.Letter:SetAllPoints()

  box.Total = W.Text(box, "GameFontHighlight")
  box.Total:SetPoint("BOTTOMLEFT", 14, 20)
  box.Collect = W.Button(box, "", 200, 32, function()
    if ns.MailCollect.IsRunning() then
      ns.MailCollect.Stop()
    else
      ns.MailCollect.Start(state.kind ~= "all" and state.kind or nil)
    end
    MailWindow.Refresh()
  end)
  box.Collect.style = "primary"
  box.Collect:SetPoint("BOTTOMRIGHT", -12, 12)
  W.Tooltip(box.Collect, L["INBOX_COLLECT_TITLE"], L["INBOX_COLLECT_TIP"])
  box.Status = W.Text(box, "GameFontNormalSmall", nil, "RIGHT")
  box.Status:SetPoint("RIGHT", box.Collect, "LEFT", -12, 0)
  box.Status:SetPoint("LEFT", box.Total, "RIGHT", 12, 0)
  -- What the last collection took: it stays until the mailbox closes.
  box.Summary = W.Text(box, "GameFontHighlightSmall")
  box.Summary:SetPoint("BOTTOMLEFT", 14, 38)
  box.Summary:SetPoint("RIGHT", box.Collect, "LEFT", -12, 0)
  box.Summary:SetJustifyH("LEFT")
  box.Summary:SetWordWrap(false)
  return box
end

---------------------------------------------------------------- send

local function SetSendStatus(text, r, g, b)
  frame.Send.Status:SetText(text or "")
  frame.Send.Status:SetTextColor(r or 1, g or 0.82, b or 0)
end

-- The items in the game's send mail, and the postage.
function MailWindow.RefreshSend()
  if not frame then
    return
  end
  local send = frame.Send
  for i, slot in ipairs(send.Slots) do
    local name, icon, count
    if GetSendMailItem then
      local _
      name, _, icon, count = GetSendMailItem(i)
    end
    slot.Icon:SetTexture(name and (icon or 134400) or nil)
    count = tonumber(ns.Compat.Plain(count))
    slot.Count:SetText(name and count and count > 1 and tostring(count) or "")
    slot.Empty:SetShown(not name)
  end
  local price = GetSendMailPrice and tonumber(ns.Compat.Plain(GetSendMailPrice())) or nil
  send.Postage:SetText(price and string.format(L["MAILWIN_POSTAGE"], F(price)) or "")
end

-- The first item attached (any slot): the game names a letter with items after it.
local function FirstAttachedName()
  if not GetSendMailItem then
    return nil
  end
  for i = 1, tonumber(ns.Compat.Plain(ATTACHMENTS_MAX_SEND)) or SLOTS do
    local name = ns.Compat.Plain(GetSendMailItem(i))
    if name and name ~= "" then
      return name
    end
  end
  return nil
end

-- Send and "Send to all alts": off while a letter goes out.
local function UpdateSendButtons()
  if not frame then
    return
  end
  local send = frame.Send
  local busy = state.sending ~= nil
  send.SendButton:SetEnabled(not busy and not ns.Mailer.IsBusy())
  local sent, total, waiting, auto = ns.Mailer.Progress()
  if ns.Mailer.IsBusy() then
    send.SendAll:SetText(string.format((waiting or auto) and L["MAIL_SENDING"] or L["MAIL_SEND_NEXT"], sent + 1, total))
    send.SendAll:SetEnabled(not (waiting or auto) and not busy)
  else
    local plan = ns.Routes.Plan()
    send.SendAll:SetText(string.format(L[#plan == 1 and "MAIL_SEND_ALL_ONE" or "MAIL_SEND_ALL"], #plan))
    send.SendAll:SetEnabled(#plan > 0 and not busy)
  end
end
MailWindow.UpdateSendButtons = UpdateSendButtons

-- MUST run from a click or the Enter key: sends the letter of the form.
function MailWindow.Send()
  local send = frame.Send
  if not SendMail or state.sending or ns.Mailer.IsBusy() then
    return false -- one letter at a time
  end
  local to = (send.To:GetText() or ""):gsub("^%s+", ""):gsub("%s+$", "")
  if to == "" then
    SetSendStatus(L["MAILWIN_NEED_TO"], 1, 0.3, 0.3)
    send.To:SetFocus()
    return false
  end
  local subject = send.Subject:GetText() or ""
  local firstItem = FirstAttachedName()
  if subject == "" then
    subject = firstItem or "" -- the game names a letter with items after the first one
  end
  if subject == "" then
    SetSendStatus(L["MAILWIN_NEED_SUBJECT"], 1, 0.3, 0.3)
    send.Subject:SetFocus()
    return false
  end
  local copper = send.Money:GetCopper()
  local cod = send.COD:GetChecked() and copper > 0
  if cod and not firstItem then
    SetSendStatus(L["MAILWIN_COD_NEEDS_ITEM"], 1, 0.3, 0.3)
    return false
  end
  if SetSendMailCOD then
    SetSendMailCOD(cod and copper or 0)
  end
  if SetSendMailMoney then
    if not SetSendMailMoney(cod and 0 or copper) and not cod and copper > 0 then
      SetSendStatus(L["MAILWIN_NO_GOLD"], 1, 0.3, 0.3)
      return false
    end
  end
  local ok = pcall(SendMail, to, subject, send.Body:GetText() or "")
  if not ok then
    SetSendStatus(L["MAIL_FAILED"], 1, 0.3, 0.3)
    return false
  end
  state.sending = to
  state.sendToken = (state.sendToken or 0) + 1
  local token = state.sendToken
  SetSendStatus(string.format(L["MAILWIN_SENDING"], to), 1, 0.82, 0)
  UpdateSendButtons()
  -- No answer at all: the form works again after a while.
  if C_Timer and C_Timer.After then
    C_Timer.After(15, function()
      if state.sending and state.sendToken == token then
        state.sending = nil
        SetSendStatus(L["MAIL_FAILED"], 1, 0.3, 0.3)
        UpdateSendButtons()
      end
    end)
  end
  return true
end

-- Writes the name of an alt in our form (the Goblin Mail panel's "write to").
function MailWindow.WriteTo(name)
  if not (frame and frame:IsShown()) then
    return false
  end
  MailWindow.ShowView("send")
  frame.Send.To:SetText(name or "")
  frame.Send.Subject:SetFocus()
  return true
end

local function Label(parent, text)
  local label = W.Text(parent, "GameFontNormalSmall", text)
  label:SetTextColor(0.56, 0.55, 0.53)
  return label
end

local function Box(parent, width)
  local box = CreateFrame("EditBox", nil, parent, "InputBoxTemplate")
  box:SetSize(width, 24)
  box:SetAutoFocus(false)
  box:SetScript("OnEscapePressed", box.ClearFocus)
  return box
end

-- Your other characters for "To": your alts, then the characters you added by hand
-- (Routes.Targets). { {name = mail name, label = name in the class color}, ... }
local function AltChoices()
  local me = ns.Account.Me and ns.Account.Me()
  local list = {}
  local targets = ns.Routes.Targets and ns.Routes.Targets() or ns.Account.All()
  for _, record in ipairs(targets) do
    if record ~= me and (not ns.Routes.CanMail or ns.Routes.CanMail(record)) then
      local name = ns.Account.MailName(record)
      if name then
        list[#list + 1] = { name = name, label = ns.Account.ClassColor(record) .. (record.name or name) .. "|r" }
      end
    end
  end
  return list
end
MailWindow.AltChoices = AltChoices

-- The list button shows the alt written in "To" (class color), or how many alts there are.
local function UpdateAltsButton(send)
  local typed = (send.To:GetText() or ""):lower()
  local label
  for _, choice in ipairs(send.altChoices or {}) do
    if typed ~= "" and choice.name:lower() == typed then
      label = choice.label
    end
  end
  send.AltsButton:SetText(label or string.format(L["MAILWIN_PICK_ALT"], #(send.altChoices or {})))
end

-- The last character you picked in the list and sent a letter to (kept for each character).
function MailWindow.LastPicked()
  local me = ns.Account.Me and ns.Account.Me()
  return me and type(me.mailTo) == "string" and me.mailTo or nil
end

-- Your other characters in a list (the button with the arrow, names in their class color): many
-- alts as buttons went out of the window (09/11/2026). The last one you sent to is written in "To".
local function FillAlts(send)
  send.altChoices = AltChoices()
  local any = #send.altChoices > 0 or #ns.Routes.Recent() > 0
  send.AltsButton:SetShown(any)
  send.AltsHint:SetShown(not any)
  local last = MailWindow.LastPicked()
  if last and (send.To:GetText() or "") == "" and not state.sending then
    for _, choice in ipairs(send.altChoices) do
      if choice.name == last then
        send.To:SetText(last)
        state.picked = last
      end
    end
  end
  UpdateAltsButton(send)
  UpdateSendButtons()
end

-- Opens the list; a pick writes the name in "To". Your alts, then the last names you mailed that
-- are not one of them (Routes.Recent).
function MailWindow.PickAlt(owner)
  local send = frame.Send
  local items, listed = {}, {}
  for _, choice in ipairs(send.altChoices or {}) do
    listed[choice.name:lower()] = true
    items[#items + 1] = { label = choice.label, onClick = function()
      send.To:SetText(choice.name)
      state.picked = choice.name
      UpdateAltsButton(send)
      send.Subject:SetFocus()
    end }
  end
  for _, name in ipairs(ns.Routes.Recent()) do
    if not listed[name:lower()] then
      listed[name:lower()] = true
      items[#items + 1] = { label = name .. "  |cff8c8c8c" .. L["MAILWIN_RECENT_TAG"] .. "|r", onClick = function()
        send.To:SetText(name)
        state.picked = nil
        UpdateAltsButton(send)
        send.Subject:SetFocus()
      end }
    end
  end
  return W.PopupMenu(owner or send.AltsButton, items)
end

-- A character was added or removed in the Goblin Mail: the list of the send form again.
function MailWindow.RefreshAlts()
  if frame and frame.Send and frame.Send.AltsButton then
    FillAlts(frame.Send)
  end
end

local function BuildSend(body)
  local send = CreateFrame("Frame", nil, body)
  send:SetAllPoints()
  local form = CreateFrame("Frame", nil, send)
  form:SetPoint("TOPLEFT", 12, -10)
  form:SetPoint("BOTTOMRIGHT", -300, 12)
  form.Skin = W.Skin(form, W.COLORS.panel, W.COLORS.border, true)

  local toLabel = Label(form, L["MAILWIN_TO"])
  toLabel:SetPoint("TOPLEFT", 16, -14)
  send.To = Box(form, 260)
  send.To:SetPoint("TOPLEFT", toLabel, "BOTTOMLEFT", 4, -4)
  send.To:SetScript("OnEnterPressed", function()
    MailWindow.Send()
  end)
  send.To:SetScript("OnTabPressed", function()
    send.Subject:SetFocus()
  end)
  send.AltsButton = W.FlatButton(form, "", 190, 24, function(self)
    MailWindow.PickAlt(self)
  end)
  send.AltsButton:SetPoint("LEFT", send.To, "RIGHT", 12, 0)
  W.DropdownArrow(send.AltsButton)
  W.Tooltip(send.AltsButton, L["MAILWIN_PICK_ALT_TIP"])
  send.AltsButton:Hide()
  send.To:HookScript("OnTextChanged", function()
    UpdateAltsButton(send)
  end)
  send.AltsHint = W.Text(form, "GameFontDisableSmall", L["MAILWIN_ALTS_HINT"])
  send.AltsHint:SetPoint("LEFT", send.To, "RIGHT", 12, 0)

  local subjectLabel = Label(form, L["MAILWIN_SUBJECT"])
  subjectLabel:SetPoint("TOPLEFT", toLabel, "BOTTOMLEFT", 0, -38)
  send.Subject = Box(form, 420)
  send.Subject:SetPoint("TOPLEFT", subjectLabel, "BOTTOMLEFT", 4, -4)
  send.Subject:SetMaxLetters(64)
  send.Subject:SetScript("OnEnterPressed", function()
    MailWindow.Send()
  end)
  send.Subject:SetScript("OnTabPressed", function()
    send.Body:SetFocus()
  end)

  local bodyLabel = Label(form, L["MAILWIN_TEXT"])
  bodyLabel:SetPoint("TOPLEFT", subjectLabel, "BOTTOMLEFT", 0, -38)
  local scroll = CreateFrame("ScrollFrame", nil, form)
  scroll:SetPoint("TOPLEFT", bodyLabel, "BOTTOMLEFT", 0, -6)
  scroll:SetPoint("RIGHT", -16, 0)
  scroll:SetHeight(120)
  scroll.Skin = W.Skin(scroll, W.COLORS.ground, W.COLORS.buttonBorder, true)
  send.Body = CreateFrame("EditBox", nil, scroll)
  send.Body:SetMultiLine(true)
  send.Body:SetAutoFocus(false)
  send.Body:SetFontObject(W.FontFor("GameFontHighlight"))
  send.Body:SetTextInsets(10, 10, 8, 8)
  send.Body:SetWidth(400)
  send.Body:SetHeight(110)
  send.Body:SetMaxLetters(500)
  send.Body:SetScript("OnEscapePressed", send.Body.ClearFocus)
  scroll:SetScrollChild(send.Body)
  scroll:SetScript("OnSizeChanged", function(_, width)
    send.Body:SetWidth(math.max(100, width or 400))
  end)
  scroll:SetScript("OnMouseDown", function()
    send.Body:SetFocus()
  end)
  send.Body:SetScript("OnCursorChanged", function(_, _, y, _, height)
    -- Keep the cursor in sight while typing a long letter.
    local top = scroll:GetVerticalScroll() or 0
    local visible = scroll:GetHeight() or 120
    y = -(y or 0)
    if y < top then
      scroll:SetVerticalScroll(y)
    elseif y + (height or 14) > top + visible then
      scroll:SetVerticalScroll(y + (height or 14) - visible)
    end
  end)

  local itemsLabel = Label(form, L["LETTER_ITEMS"])
  itemsLabel:SetPoint("TOPLEFT", scroll, "BOTTOMLEFT", 0, -14)
  local itemsHint = W.Text(form, "GameFontDisableSmall", L["MAILWIN_ITEMS_HINT"])
  itemsHint:SetPoint("LEFT", itemsLabel, "RIGHT", 10, 0)
  send.Slots = {}
  for i = 1, SLOTS do
    local slot = W.ItemButton(form, 34)
    if i == 1 then
      slot:SetPoint("TOPLEFT", itemsLabel, "BOTTOMLEFT", 0, -6)
    else
      slot:SetPoint("LEFT", send.Slots[i - 1], "RIGHT", 4, 0)
    end
    slot.Empty = slot:CreateTexture(nil, "BACKGROUND")
    slot.Empty:SetAllPoints()
    W.RoundTexture(slot.Empty)
    slot.Empty:SetVertexColor(0.08, 0.08, 0.08)
    slot.Border:SetVertexColor(0.3, 0.3, 0.3)
    -- A click with an item on the cursor attaches it; on an item, takes it back.
    -- Right-click on an item takes it back (as in the game's own window).
    slot:SetScript("OnClick", function(_, button)
      if ClickSendMailItemButton then
        ClickSendMailItemButton(i, button == "RightButton")
      end
      MailWindow.RefreshSend()
    end)
    slot:SetScript("OnReceiveDrag", function()
      if ClickSendMailItemButton then
        ClickSendMailItemButton(i)
      end
      MailWindow.RefreshSend()
    end)
    slot:SetScript("OnEnter", function(self)
      if GetSendMailItem and GetSendMailItem(i) and GameTooltip.SetSendMailItem then
        GameTooltip:SetOwner(self, "ANCHOR_RIGHT")
        GameTooltip:SetSendMailItem(i)
        GameTooltip:Show()
      end
    end)
    slot:SetScript("OnLeave", function()
      GameTooltip:Hide()
    end)
    send.Slots[i] = slot
  end

  local goldLabel = Label(form, L["MAILWIN_GOLD"])
  goldLabel:SetPoint("TOPLEFT", send.Slots[1], "BOTTOMLEFT", 0, -16)
  send.Money = W.MoneyInput(form)
  send.Money:SetPoint("TOPLEFT", goldLabel, "BOTTOMLEFT", -6, -4)
  send.COD = CreateFrame("CheckButton", nil, form, "UICheckButtonTemplate")
  send.COD:SetSize(24, 24)
  send.COD:SetPoint("LEFT", send.Money, "RIGHT", 12, 0)
  send.COD.Label = W.Text(form, "GameFontHighlight", L["MAILWIN_COD"])
  send.COD.Label:SetPoint("LEFT", send.COD, "RIGHT", 2, 0)
  W.Tooltip(send.COD, L["MAILWIN_COD"], L["MAILWIN_COD_TIP"])

  send.SendButton = W.Button(form, L["MAILWIN_SEND_BUTTON"], 170, 34, function()
    MailWindow.Send()
  end)
  send.SendButton.style = "primary"
  send.SendButton:SetPoint("BOTTOMRIGHT", -16, 14)
  send.Postage = W.Text(form, "GameFontHighlightSmall", "", "RIGHT")
  send.Postage:SetPoint("RIGHT", send.SendButton, "LEFT", -12, 0)
  send.Status = W.Text(form, "GameFontNormalSmall", "")
  send.Status:SetPoint("BOTTOMLEFT", 16, 24)
  send.Status:SetPoint("RIGHT", send.Postage, "LEFT", -12, 0)
  send.Status:SetJustifyH("LEFT")

  -- The Goblin's shortcuts: your alts and routes (the Goblin Mail panel), send to every alt.
  local side = CreateFrame("Frame", nil, send)
  side:SetPoint("TOPLEFT", form, "TOPRIGHT", 12, 0)
  side:SetPoint("BOTTOMRIGHT", -12, 12)
  side.Skin = W.Skin(side, W.COLORS.panel, W.COLORS.border, true)
  local sideTitle = W.Text(side, "GameFontNormalSmall", L["MAILWIN_SHORTCUTS"])
  sideTitle:SetPoint("TOPLEFT", 14, -14)
  sideTitle:SetTextColor(1, 0.7, 0.3)
  send.SendAll = W.Button(side, string.format(L["MAIL_SEND_ALL"], 0), 250, 32, function()
    if state.sending then
      return -- your own letter goes out first
    end
    if ns.Mailer.IsBusy() then
      ns.Mailer.SendNext()
    else
      ns.Mailer.Start(ns.Routes.Plan())
    end
    MailWindow.ShowView("goblin") -- each letter, filled and sent, in front of you
    UpdateSendButtons()
  end)
  send.SendAll:SetPoint("TOPLEFT", sideTitle, "BOTTOMLEFT", 0, -12)
  W.Tooltip(send.SendAll, L["MAIL_SEND_ALL_TITLE"], L["MAIL_SEND_ALL_TIP"])
  send.Routes = W.Button(side, L["MAILWIN_ROUTES"], 250, 32, function()
    MailWindow.ShowView("goblin")
  end)
  send.Routes:SetPoint("TOPLEFT", send.SendAll, "BOTTOMLEFT", 0, -8)
  W.Tooltip(send.Routes, L["MAILWIN_ROUTES"], L["MAILWIN_ROUTES_TIP"])
  local note = W.Text(side, "GameFontDisableSmall", L["MAILWIN_CLICK_NOTE"])
  note:SetPoint("BOTTOMLEFT", 14, 14)
  note:SetPoint("RIGHT", -14, 0)
  note:SetJustifyH("LEFT")
  note:SetWordWrap(true)
  return send
end

---------------------------------------------------------------- goblin mail (send to alts)

local READY_ICONS = {
  sending = "Interface\\RaidFrame\\ReadyCheck-Waiting",
  sent = "Interface\\RaidFrame\\ReadyCheck-Ready",
  failed = "Interface\\RaidFrame\\ReadyCheck-NotReady",
  skipped = "Interface\\RaidFrame\\ReadyCheck-NotReady",
  stopped = "Interface\\RaidFrame\\ReadyCheck-NotReady",
}

-- How a letter stands, in words and color.
function MailWindow.LetterStatusText(status)
  if status == "sending" then
    return "|cffffd100" .. L["GOBLIN_SENDING"] .. "|r"
  elseif status == "sent" then
    return "|cff40ff40" .. L["GOBLIN_SENT"] .. "|r"
  elseif status == "failed" then
    return "|cffff4040" .. L["GOBLIN_FAILED"] .. "|r"
  elseif status == "skipped" then
    return "|cffaaaaaa" .. L["GOBLIN_SKIPPED"] .. "|r"
  elseif status == "stopped" then
    return "|cffff9a20" .. L["GOBLIN_STOPPED"] .. "|r"
  end
  return "|cffaaaaaa" .. L["GOBLIN_WAITING"] .. "|r"
end

-- What a letter holds: what went in it, or else what is planned.
local function LetterItems(letter)
  if letter.attached then
    return letter.attached
  end
  local items = {}
  for itemID, count in pairs(letter.items or {}) do
    items[#items + 1] = { itemID = itemID, count = count }
  end
  table.sort(items, function(a, b)
    return a.itemID < b.itemID
  end)
  return items
end

-- The letter of now: who it goes to, the subject, the items and how it went.
local function ShowLetter(letter)
  local card = frame.Goblin.Card
  if not letter then
    card.To:SetText("-")
    card.Subject:SetText("-")
    for _, slot in ipairs(card.Items) do
      slot:Hide()
    end
    card.Icon:Hide()
    card.Status:SetText("|cffaaaaaa" .. L["GOBLIN_NO_LETTER"] .. "|r")
    return
  end
  card.letter = letter
  card.To:SetText(ns.Account.ClassColor(letter.to) .. (letter.to.name or "?") .. "|r")
  card.Subject:SetText(ns.Mailer.Subject(letter))
  local items = LetterItems(letter)
  for i, slot in ipairs(card.Items) do
    local item = items[i]
    if item then
      local basics = ns.Compat.GetItemBasics(item.itemID)
      slot.Icon:SetTexture(basics and basics.icon or ns.Compat.ItemIcon(item.itemID) or 134400)
      slot.Count:SetText((item.count or 1) > 1 and tostring(item.count) or "")
      slot.itemID = item.itemID
      slot:Show()
    else
      slot:Hide()
    end
  end
  card.Icon:SetTexture(READY_ICONS[letter.status] or "Interface\\RaidFrame\\ReadyCheck-Waiting")
  card.Icon:Show()
  card.Status:SetText(MailWindow.LetterStatusText(letter.status))
end

-- The letters of this run, each with its status; the letter of now on the card.
function MailWindow.RefreshGoblin()
  if not (frame and frame.Goblin:IsShown()) then
    return
  end
  local g = frame.Goblin
  local run = ns.Mailer.Run()
  g.Run:SetData(run, true)
  g.RunEmpty:SetShown(#run == 0)
  local sent, done = 0, 0
  for _, letter in ipairs(run) do
    if letter.status == "sent" then
      sent = sent + 1
    end
    if letter.status and letter.status ~= "sending" then
      done = done + 1
    end
  end
  g.RunTitle:SetText(#run > 0 and string.format(L["GOBLIN_RUN_X"], sent, #run) or L["GOBLIN_RUN"])
  local now = g.Card.letter
  local still = false
  for _, letter in ipairs(run) do
    if letter == now then
      still = true
    end
  end
  if not still then
    now = nil
    for _, letter in ipairs(run) do
      if letter.status == "sending" then
        now = letter
      end
    end
  end
  ShowLetter(now)
  if #run > 0 and done == #run and not ns.Mailer.IsBusy() then
    g.Card.Hint:SetText("|cff40ff40" .. string.format(L[#run == 1 and "GOBLIN_ALL_SENT_ONE" or "GOBLIN_ALL_SENT"], sent, #run) .. "|r")
  else
    g.Card.Hint:SetText(L["GOBLIN_CARD_HINT"])
  end
end

local function BuildGoblin(body)
  local g = CreateFrame("Frame", nil, body)
  g:SetAllPoints()
  -- Left: the Goblin Mail (alts, letters ready, the items that always go to each alt).
  g.Host = CreateFrame("Frame", nil, g)
  g.Host:SetPoint("TOPLEFT", 6, -6)
  g.Host:SetPoint("BOTTOMLEFT", 6, 6)
  g.Host:SetWidth(340)

  -- Right, on top: the letter of now, filled and sent in front of you.
  local card = CreateFrame("Frame", nil, g)
  card:SetPoint("TOPLEFT", g.Host, "TOPRIGHT", 10, -4)
  card:SetPoint("RIGHT", -12, 0)
  card:SetHeight(236)
  card.Skin = W.Skin(card, W.COLORS.panel, W.COLORS.border, true)
  card.Title = W.Text(card, "GameFontNormal", L["GOBLIN_LETTER_NOW"])
  card.Title:SetPoint("TOPLEFT", 16, -14)
  card.Title:SetTextColor(1, 0.7, 0.3)
  local toLabel = Label(card, L["MAILWIN_TO"])
  toLabel:SetPoint("TOPLEFT", 16, -44)
  card.To = W.Text(card, "GameFontHighlightLarge", "-")
  card.To:SetPoint("LEFT", toLabel, "LEFT", 70, 0)
  local subjectLabel = Label(card, L["MAILWIN_SUBJECT"])
  subjectLabel:SetPoint("TOPLEFT", toLabel, "BOTTOMLEFT", 0, -16)
  card.Subject = W.Text(card, "GameFontHighlight", "-")
  card.Subject:SetPoint("LEFT", subjectLabel, "LEFT", 70, 0)
  card.Subject:SetPoint("RIGHT", card, "RIGHT", -16, 0)
  card.Subject:SetWordWrap(false)
  local itemsLabel = Label(card, L["LETTER_ITEMS"])
  itemsLabel:SetPoint("TOPLEFT", subjectLabel, "BOTTOMLEFT", 0, -16)
  card.Items = {}
  for i = 1, SLOTS do
    local slot = W.ItemButton(card, 30)
    if i == 1 then
      slot:SetPoint("TOPLEFT", itemsLabel, "BOTTOMLEFT", 0, -6)
    else
      slot:SetPoint("LEFT", card.Items[i - 1], "RIGHT", 3, 0)
    end
    slot:SetScript("OnEnter", function(self)
      if self.itemID then
        GameTooltip:SetOwner(self, "ANCHOR_RIGHT")
        GameTooltip:SetItemByID(self.itemID)
        GameTooltip:Show()
      end
    end)
    slot:SetScript("OnLeave", function()
      GameTooltip:Hide()
    end)
    slot:Hide()
    card.Items[i] = slot
  end
  card.Icon = card:CreateTexture(nil, "ARTWORK")
  card.Icon:SetSize(24, 24)
  card.Icon:SetPoint("TOPLEFT", itemsLabel, "BOTTOMLEFT", 0, -50)
  card.Icon:Hide()
  card.Status = W.Text(card, "GameFontHighlightLarge", "")
  card.Status:SetPoint("LEFT", card.Icon, "RIGHT", 8, 0)
  card.Status:SetPoint("RIGHT", -16, 0)
  card.Status:SetJustifyH("LEFT")
  card.Status:SetWordWrap(true)
  card.Hint = W.Text(card, "GameFontDisableSmall", L["GOBLIN_CARD_HINT"])
  card.Hint:SetPoint("BOTTOMLEFT", 16, 12)
  card.Hint:SetPoint("RIGHT", -16, 0)
  card.Hint:SetJustifyH("LEFT")
  card.Hint:SetWordWrap(true)
  g.Card = card

  -- Right, below: every letter of this run and how it went.
  local runBox = CreateFrame("Frame", nil, g)
  runBox:SetPoint("TOPLEFT", card, "BOTTOMLEFT", 0, -10)
  runBox:SetPoint("BOTTOMRIGHT", -12, 12)
  runBox.Skin = W.Skin(runBox, W.COLORS.panel, W.COLORS.border, true)
  g.RunTitle = W.Text(runBox, "GameFontNormal", L["GOBLIN_RUN"])
  g.RunTitle:SetPoint("TOPLEFT", 16, -12)
  g.RunTitle:SetTextColor(1, 0.7, 0.3)
  g.Run = W.ScrollList(runBox, 22, 8, function(row)
    row.Icon = row:CreateTexture(nil, "ARTWORK")
    row.Icon:SetSize(16, 16)
    row.Icon:SetPoint("LEFT", 2, 0)
    row.Name = W.Text(row, "GameFontHighlightSmall")
    row.Name:SetPoint("LEFT", row.Icon, "RIGHT", 6, 0)
    row.Name:SetWidth(150)
    row.Name:SetWordWrap(false)
    row.Items = W.Text(row, "GameFontDisableSmall")
    row.Items:SetPoint("LEFT", row.Name, "RIGHT", 6, 0)
    row.Items:SetWidth(90)
    row.Status = W.Text(row, "GameFontHighlightSmall", nil, "RIGHT")
    row.Status:SetPoint("RIGHT", -4, 0)
    row:SetScript("OnClick", function(self)
      if self.data then
        ShowLetter(self.data)
      end
    end)
  end, function(row, letter)
    row.Icon:SetTexture(READY_ICONS[letter.status] or "Interface\\RaidFrame\\ReadyCheck-Waiting")
    row.Name:SetText(ns.Account.ClassColor(letter.to) .. (letter.to.name or "?") .. "|r")
    local units = 0
    for _, item in ipairs(LetterItems(letter)) do
      units = units + (item.count or 1)
    end
    if letter.money then
      row.Items:SetText(ns.Util.FormatMoneyShort(letter.money)) -- the gold for the bank: no item
    else
      row.Items:SetText(string.format(L[units == 1 and "GOBLIN_ITEMS_X_ONE" or "GOBLIN_ITEMS_X"], units))
    end
    row.Status:SetText(MailWindow.LetterStatusText(letter.status))
  end)
  g.Run:SetPoint("TOPLEFT", runBox, "TOPLEFT", 10, -34)
  g.Run:SetPoint("BOTTOMRIGHT", runBox, "BOTTOMRIGHT", -8, 8)
  g.Run:SetScript("OnSizeChanged", function(self)
    self:FitRows()
  end)
  g.RunEmpty = W.Text(runBox, "GameFontDisableSmall", L["GOBLIN_RUN_EMPTY"])
  g.RunEmpty:SetPoint("TOPLEFT", g.RunTitle, "BOTTOMLEFT", 0, -10)
  g.RunEmpty:SetPoint("RIGHT", runBox, "RIGHT", -16, 0)
  g.RunEmpty:SetJustifyH("LEFT")
  g.RunEmpty:SetWordWrap(true)
  return g
end

---------------------------------------------------------------- the window

function MailWindow.ShowView(view)
  state.view = view or state.view
  if state.view == "goblin" and not ns.Features.IsOn("goblinMail") then
    state.view = "inbox"
  end
  if not frame then
    return
  end
  UpdateGoblinParts()
  frame.Views:SetValue(state.view)
  local sending, goblin = state.view == "send", state.view == "goblin"
  frame.Inbox:SetShown(not sending and not goblin)
  frame.Send:SetShown(sending)
  frame.Goblin:SetShown(goblin)
  -- On Send (and the Goblin Mail, which sends), a right-click on a bag item goes into the letter.
  if state.hidden then
    TellSending(sending or (goblin and ns.Mailer.IsBusy()))
  end
  if state.hidden then
    MailWindow.ReleaseGameFocus() -- the game's Send tab may take the keyboard: it is invisible
  end
  if goblin then
    ns.MailPanel.Embed(frame.Goblin.Host)
    ns.MailPanel.Refresh()
    MailWindow.RefreshGoblin()
  elseif sending then
    FillAlts(frame.Send)
    MailWindow.RefreshSend()
  else
    MailWindow.Refresh()
  end
end

local function SavePosition()
  local point, _, relativePoint, x, y = frame:GetPoint(1)
  if point then
    ns.Config.Set("mailPos", { point = point, relativePoint = relativePoint, x = x, y = y })
  end
end

local function Place()
  frame:ClearAllPoints()
  local pos = ns.Config.Get("mailPos")
  if type(pos) == "table" and pos.point then
    frame:SetPoint(pos.point, UIParent, pos.relativePoint or pos.point, pos.x or 0, pos.y or 0)
  else
    frame:SetPoint("TOPLEFT", UIParent, "TOPLEFT", 16, -104)
  end
end

-- Our close button: we tell the game the mail is over and it hides its own window in its own
-- event. Never by hiding the game's window from our code: its OnHide closes every bag inside our
-- click, and the next item used from them is blocked (UI/Tabs.lua CloseAuctionHouse says more).
local function Close()
  if CloseMail then
    CloseMail()
  end
end

local function Build()
  if frame then
    return
  end
  local C = W.COLORS
  frame = CreateFrame("Frame", "AuctionDetonatorMailWindow", UIParent)
  -- The Gamepad UI: the controller drives our window. B ends the mail (as the game's B does); LB and
  -- RB go to the view before and after (Inbox, Send, Goblin Mail).
  ns.Gamepad.Register(frame, {
    back = Close,
    tabs = function(step)
      local views = { "inbox", "send" }
      if ns.Features.IsOn("goblinMail") then
        views[#views + 1] = "goblin"
      end
      for i, view in ipairs(views) do
        if view == state.view then
          MailWindow.ShowView(views[(i - 1 + step) % #views + 1])
          return
        end
      end
      MailWindow.ShowView("inbox")
    end,
  })
  MailWindow.frame = frame
  frame:SetSize(MailWindow.WIDTH, MailWindow.HEIGHT)
  frame:SetFrameStrata("HIGH")
  frame:SetToplevel(true)
  frame:EnableMouse(true)
  frame:SetMovable(true)
  frame:SetClampedToScreen(true)
  frame:Hide()
  W.Flat(frame, C.ground, C.border)

  local title = CreateFrame("Frame", nil, frame)
  title:SetPoint("TOPLEFT", 1, -1)
  title:SetPoint("TOPRIGHT", -1, -1)
  title:SetHeight(TITLE)
  W.Flat(title, C.bar, C.bar)
  title:EnableMouse(true)
  title:RegisterForDrag("LeftButton")
  title:SetScript("OnDragStart", function()
    frame:StartMoving()
  end)
  title:SetScript("OnDragStop", function()
    frame:StopMovingOrSizing()
    SavePosition()
  end)
  local logo = title:CreateTexture(nil, "ARTWORK")
  logo:SetSize(22, 22)
  logo:SetPoint("LEFT", 12, 0)
  logo:SetTexture("Interface\\Icons\\INV_Letter_15")
  logo:SetTexCoord(0.08, 0.92, 0.08, 0.92)
  local name = ns.Widgets.Readable(title:CreateFontString(nil, "OVERLAY", W.FontFor("GameFontHighlightLarge")))
  name:SetPoint("LEFT", logo, "RIGHT", 8, 0)
  name:SetText(L["MAILWIN_TITLE"])
  frame.Views = W.Segmented(title, 112, {
    { value = "inbox", label = L["MAILWIN_INBOX"] },
    { value = "send", label = L["MAILWIN_SEND"] },
    { value = "goblin", label = L["MAILWIN_GOBLIN"], tip = L["MAILWIN_GOBLIN_TIP"] },
  }, function(value)
    MailWindow.ShowView(value)
  end)
  frame.Views:SetPoint("LEFT", name, "RIGHT", 18, 0)

  frame.Close = W.FlatButton(title, "x", 28, 28, Close)
  frame.Close:SetPoint("RIGHT", -6, 0)
  W.Tooltip(frame.Close, CLOSE or "Close")
  frame.WowUI = W.FlatButton(title, L["UI_WOW_BUTTON"], 84, 28, function()
    MailWindow.UseOurs(false)
  end)
  frame.WowUI:SetPoint("RIGHT", frame.Close, "LEFT", -8, 0)
  W.Tooltip(frame.WowUI, L["UI_WOW_BUTTON"], L["MAILWIN_WOW_TIP"])
  frame.Money = ns.Widgets.Readable(title:CreateFontString(nil, "OVERLAY", W.FontFor("GameFontHighlight")))
  frame.Money:SetPoint("RIGHT", frame.WowUI, "LEFT", -16, 0)

  local body = CreateFrame("Frame", nil, frame)
  body:SetPoint("TOPLEFT", title, "BOTTOMLEFT", 0, 0)
  body:SetPoint("BOTTOMRIGHT", -1, 1)
  frame.Inbox = BuildInbox(body)
  frame.Send = BuildSend(body)
  frame.Goblin = BuildGoblin(body)
  frame.Goblin:Hide()
  W.ApplyFlatTheme(frame, true)
end

local function UpdateMoney()
  if frame and frame:IsShown() and GetMoney then
    frame.Money:SetText(F(GetMoney()))
  end
end

-- Our window in place of the game's (the mailbox must be open).
local function Enter()
  if not (ns.enabled and MailOpen()) then
    return
  end
  if frame and frame:IsShown() and state.hidden then
    return -- already in
  end
  Build()
  HideBlizzard()
  ns.InboxWindow.Close()
  ns.MailPanel.Close()
  if ourButton then
    ourButton:Hide()
  end
  frame:SetScale(ns.Config.Get("ahScale") or 1)
  Place()
  frame:Show()
  W.SetFlatFonts(W.FlatLook(), "mail") -- the WoW UI theme keeps the game's fonts
  UpdateMoney()
  ns.Mailbox.Refresh()
  MailWindow.ShowView(state.view)
  -- Mastercraft compatibility mode: its mail panel is on the game's window, out of sight now.
  if ns.Mastercraft.Active() and not ns.Config.Get("mcMailNoted") then
    ns.Config.Set("mcMailNoted", true)
    ns.Print(L["MC_MAIL_NOTE"])
  end
end

-- The game's window again, with the Goblin Inbox next to it.
local function Leave()
  if frame then
    frame:Hide()
  end
  ShowBlizzard()
  W.SetFlatFonts(false, "mail")
  if MailOpen() and ns.enabled then
    ns.InboxWindow.Show()
    ns.MailPanel.Show()
    MailWindow.ShowOurButton()
  end
end

-- "Auction Detonator UI" (on) or "WoW UI" (off). The choice is kept for the next mailbox.
function MailWindow.UseOurs(on)
  if on and GamepadBlocks() then
    ns.Util.GamepadNote(true)
    return
  end
  ns.Config.Set("mailUI", on == true)
  if on then
    Enter()
  else
    Leave()
  end
end

-- The orange "Auction Detonator UI" button, over the game's mailbox window.
function MailWindow.ShowOurButton()
  if not MailFrame then
    return
  end
  if GamepadBlocks() then
    -- The Gamepad UI before a controller button reached us: our window would hide the game's one,
    -- where the controller is.
    if ourButton then
      ourButton:Hide()
    end
    ns.Util.GamepadNote()
    return
  end
  if not ourButton then
    ourButton = W.FlatButton(UIParent, L["UI_OURS_BUTTON"], 170, 24, function()
      MailWindow.UseOurs(true)
    end, "primary")
    ourButton:SetFrameStrata("HIGH")
    W.Tooltip(ourButton, L["UI_OURS_BUTTON"], L["MAILWIN_OURS_TIP"])
    MailWindow.ourButton = ourButton
  end
  ourButton:ClearAllPoints()
  ourButton:SetPoint("BOTTOMRIGHT", MailFrame, "TOPRIGHT", 0, 4)
  ourButton:Show()
end

local function CloseAll()
  RestoreLetter()
  if frame then
    frame:Hide()
  end
  if ourButton then
    ourButton:Hide()
  end
  if state.hidden then
    ShowBlizzard()
  end
  W.SetFlatFonts(false, "mail")
  state.sending = nil
end

-- The game shows its mailbox window on MAIL_SHOW, or a moment later (the interaction manager):
-- when ours is the choice, the game's window goes invisible the moment it shows, never seen.
local function SafeEnter()
  local ok, err = xpcall(Enter, ns.Trace)
  if not ok then
    ns.ReportError(string.format(ns.L["SCREEN_FAILED"], "Goblin Mail"), err)
    if frame then
      frame:Hide()
    end
    ShowBlizzard()
  end
end

local function OnMailFrameShow()
  if ns.enabled and MailWindow.IsOurs() then
    HideBlizzard()
    if C_Timer and C_Timer.After then
      C_Timer.After(0, SafeEnter)
    else
      SafeEnter()
    end
  end
end

-- A letter the game opens in its own reader (OpenMailFrame) stays hidden while ours is open.
local function OnOpenMailShow(self)
  if frame and frame:IsShown() then
    -- Out of sight, never hidden by us (the game hides its own windows): no look, no clicks. It
    -- gets its look back when our window leaves (ShowBlizzard).
    self:SetAlpha(0)
    self:EnableMouse(false)
    state.letterHidden = true
  end
end

-- The game's mail form is invisible while ours is open, but its text boxes still take the keyboard
-- (after a letter, or when a tab switches): every key and every controller button then went into a
-- box nobody can see, and the game looked frozen (06/11/2026, with a gamepad). A hidden box never
-- keeps the focus.
local GAME_BOXES = { "SendMailNameEditBox", "SendMailSubjectEditBox", "SendMailBodyEditBox",
  "SendMailMoneyGold", "SendMailMoneySilver", "SendMailMoneyCopper" }
local boxesHooked = {}

function MailWindow.ReleaseGameFocus()
  for _, name in ipairs(GAME_BOXES) do
    local box = _G[name]
    if box and box.HasFocus and box.ClearFocus and box:HasFocus() then
      box:ClearFocus()
    end
  end
end

local function HookGameBoxes()
  for _, name in ipairs(GAME_BOXES) do
    local box = _G[name]
    if box and not boxesHooked[name] and box.HookScript and box.ClearFocus then
      boxesHooked[name] = true
      box:HookScript("OnEditFocusGained", function(self)
        if state.hidden then
          self:ClearFocus()
        end
      end)
    end
  end
end

local showHooked, openHooked = false, false
local function HookGameWindows()
  HookGameBoxes()
  if not showHooked and MailFrame and MailFrame.HookScript then
    showHooked = true
    MailFrame:HookScript("OnShow", OnMailFrameShow)
  end
  if not openHooked and OpenMailFrame and OpenMailFrame.HookScript then
    openHooked = true
    OpenMailFrame:HookScript("OnShow", OnOpenMailShow)
  end
end
MailWindow.HookGameWindows = HookGameWindows
ns.Events.OnGame("PLAYER_LOGIN", HookGameWindows)

ns.Events.OnGame("MAIL_SHOW", function()
  if not (ns.enabled and ns.Features.IsOn("mail")) then
    return -- Feature Toggle: another mail addon does the job
  end
  HookGameWindows()
  if MailWindow.IsOurs() then
    HideBlizzard() -- at once: the game's window must never flash
  end
  -- After the game shows its window (this same event).
  C_Timer.After(0, function()
    if not MailOpen() then
      return
    end
    if MailWindow.IsOurs() then
      SafeEnter()
    else
      MailWindow.ShowOurButton()
    end
  end)
end)
ns.Events.OnGame("MAIL_CLOSED", CloseAll)
ns.Events.OnGame("PLAYER_INTERACTION_MANAGER_FRAME_HIDE", function(_, kind)
  local types = Enum and Enum.PlayerInteractionType
  if types and types.MailInfo and ns.Compat.Plain(kind) == types.MailInfo then
    CloseAll()
  end
end)
local hooked = false
ns.Events.OnGame("MAIL_SHOW", function()
  if not hooked and MailFrame and MailFrame.HookScript then
    hooked = true
    MailFrame:HookScript("OnHide", CloseAll)
  end
end)

ns.Events.On("MailboxChanged", MailWindow.Refresh)
ns.Events.On("MailCollectStep", function(letters, gold)
  if frame and frame:IsShown() then
    SetInboxStatus(string.format(L[letters == 1 and "INBOX_COLLECTING_ONE" or "INBOX_COLLECTING"], letters, F(gold)), 0.2, 1, 0.2)
    MailWindow.Refresh()
  end
end)
ns.Events.On("MailCollectDone", function(letters, gold, reason)
  if frame and frame:IsShown() then
    SetInboxStatus(ns.InboxWindow.DoneText(letters, gold, reason))
    MailWindow.Refresh()
  end
end)

ns.Events.OnGame("MAIL_SEND_INFO_UPDATE", MailWindow.RefreshSend)
ns.Events.OnGame("MAIL_SEND_SUCCESS", function()
  -- The game's hidden form takes the keyboard after a letter (ours, or one of the Goblin Mail's):
  -- give it back.
  if state.hidden then
    MailWindow.ReleaseGameFocus()
  end
  if not (frame and state.sending) then
    return
  end
  local to = state.sending
  state.sending = nil
  local send = frame.Send
  -- Picked in the list and sent: the next letter starts with this name.
  local me = ns.Account.Me and ns.Account.Me()
  if me and state.picked and state.picked == to then
    me.mailTo = to
  end
  send.Subject:SetText("")
  send.Body:SetText("")
  send.Money:SetCopper(0)
  send.COD:SetChecked(false)
  SetSendStatus(string.format(L["MAILWIN_SENT"], to), 0.2, 1, 0.2)
  MailWindow.RefreshSend()
  UpdateSendButtons()
end)
ns.Events.OnGame("MAIL_FAILED", function()
  if frame and state.sending then
    state.sending = nil
    SetSendStatus(L["MAIL_FAILED"], 1, 0.3, 0.3)
    UpdateSendButtons()
  end
end)
ns.Events.On("MailerChanged", function()
  if frame and frame:IsShown() then
    UpdateSendButtons()
    MailWindow.RefreshGoblin()
  end
end)
ns.Events.On("MailerLetter", function(letter)
  if frame and frame:IsShown() and frame.Goblin:IsShown() then
    ShowLetter(letter)
    MailWindow.RefreshGoblin()
  end
end)
ns.Events.On("MailerDone", function()
  if frame and frame:IsShown() then
    MailWindow.RefreshGoblin()
  end
end)
ns.Events.On("MailerFailed", function()
  if frame and frame:IsShown() then
    MailWindow.RefreshGoblin()
  end
end)
ns.Events.OnGame("PLAYER_MONEY", UpdateMoney)
