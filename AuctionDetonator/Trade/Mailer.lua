-- AuctionDetonator: sends the letters of a plan, one after the other.
-- The first letter goes out from your click. The next ones follow by themselves after each
-- "mail sent". If the game ever blocks that, the button turns into "Send next" and each
-- click sends one letter.
-- Each letter keeps how it went (letter.status: nil waiting, "sending", "sent", "failed",
-- "skipped") and what went in it (letter.attached): the Goblin Mail shows it as it happens
-- (event "MailerLetter").
-- A letter with letter.money and no item is the gold over the character's limit, for the bank
-- (Data/Routes.lua). Its amount is counted again when it goes: the letters before it paid postage.
local ADDON_NAME, ns = ...

local Mailer = {}
ns.Mailer = Mailer

local L = ns.L
local Plain = ns.Compat.Plain
local NEXT_DELAY = 1.0 -- a moment between letters: you see each one go
local ANSWER_WAIT = 12 -- seconds: no "sent" and no "failed" by then means it failed

local state = { letters = {}, index = 0, waiting = false, auto = true, sent = 0, run = {} }

local function Changed()
  ns.Events.Fire("MailerChanged")
end

local function Mark(letter, status)
  if letter then
    letter.status = status
    ns.Events.Fire("MailerLetter", letter, status)
  end
end

-- No gold and no COD on the game's letter. Before every letter of ours (gold never rides on a
-- letter of items), and after a gold letter that did not go (it never waits for your next letter).
local function ClearMoney()
  if SetSendMailCOD then
    SetSendMailCOD(0)
  end
  if SetSendMailMoney then
    SetSendMailMoney(0)
  end
end

-- A letter did not go: stop the whole run (the button is free again) and say to whom.
local function Fail()
  local letter = state.letters[state.index]
  if letter and letter.money then
    ClearMoney()
  end
  Mark(letter, "failed")
  state.letters, state.index, state.waiting, state.auto = {}, 0, false, true
  ns.Events.Fire("MailerFailed", letter and letter.to)
  Changed()
end

local function StillThere(stack)
  local info = C_Container.GetContainerItemInfo(stack.bag, stack.slot)
  return info and Plain(info.itemID) == stack.itemID
end

local function Subject(letter)
  if letter.money then
    return string.format(L["MAIL_SUBJECT"], ns.Util.PlainMoney(letter.money)) -- the amount can change
  end
  if letter.subject then
    return letter.subject
  end
  local names, known = {}, true
  for itemID in pairs(letter.items) do
    local name = ns.Search.NameOf(itemID)
    known = known and name ~= nil
    names[#names + 1] = name or "?"
    if #names >= 3 then
      break
    end
  end
  local subject = string.format(L["MAIL_SUBJECT"], table.concat(names, ", "))
  if known then
    letter.subject = subject
  end
  return subject
end
Mailer.Subject = Subject

local function SendCurrent()
  local letter = state.letters[state.index]
  if not letter then
    state.letters, state.index = {}, 0
    ns.Events.Fire("MailerDone", state.sent)
    Changed()
    return false
  end
  -- The letter goes out from any tab of the game's mail window. We never switch its tabs
  -- (11/11/2026): the game's tab function writes the mail window's own fields.
  if ClearSendMail then
    ClearSendMail()
  end
  ClearMoney()
  -- WoW: Forever: the full name (name and surname). With the surname still unknown the first name
  -- alone could be another player: the letter (items, gold) does not go. Log in on that alt once.
  local recipient, known = ns.Account.MailName(letter.to)
  if not recipient or known == false then
    Mark(letter, "skipped")
    state.index = state.index + 1
    return SendCurrent()
  end
  local attached = 0
  letter.attached = {}
  if letter.money then
    -- The gold over the limit, counted now. The game says what this letter costs.
    local postage = GetSendMailPrice and tonumber(Plain(GetSendMailPrice())) or nil
    local amount = ns.Routes.ExcessGold(0, postage)
    if not amount or not SetSendMailMoney or SetSendMailMoney(amount) == false then
      ClearMoney()
      Mark(letter, "skipped") -- nothing over the limit any more (or the game refused the amount)
      state.index = state.index + 1
      return SendCurrent()
    end
    letter.money = amount
  else
    for _, stack in ipairs(letter.stacks) do
      if StillThere(stack) then
        attached = attached + 1
        C_Container.PickupContainerItem(stack.bag, stack.slot)
        ClickSendMailItemButton(attached)
        letter.attached[attached] = { itemID = stack.itemID, count = stack.count or 1 }
      end
    end
    if attached == 0 then
      Mark(letter, "skipped") -- the items left the bags since the plan
      state.index = state.index + 1
      return SendCurrent()
    end
  end
  if SendMailNameEditBox then
    SendMailNameEditBox:SetText(recipient) -- you see who it goes to
  end
  local ok = pcall(SendMail, recipient, Subject(letter), "")
  -- The game's form may keep the keyboard (and the controller) after it: never for a letter of ours.
  if ns.MailWindow and ns.MailWindow.ReleaseGameFocus then
    ns.MailWindow.ReleaseGameFocus()
  end
  if not ok then
    if letter.money then
      ClearMoney() -- it is set again with your next click
    end
    state.auto = false
    Changed()
    return false
  end
  state.waiting = true
  Mark(letter, "sending")
  state.letterID = (state.letterID or 0) + 1
  local letterID = state.letterID
  if C_Timer and C_Timer.After then
    -- Never stuck on "Sending...": no answer from the game in time is a failure.
    C_Timer.After(ANSWER_WAIT, function()
      if state.waiting and state.letterID == letterID then
        Fail()
      end
    end)
  end
  Changed()
  return true
end

-- MUST start from a click: sends the first letter of a new plan.
function Mailer.Start(letters)
  if state.waiting or not letters or #letters == 0 then
    return false
  end
  state.letters, state.index, state.sent, state.run = letters, 1, 0, letters
  for _, letter in ipairs(letters) do
    letter.status, letter.attached = nil, nil
  end
  return SendCurrent()
end

-- The letters of the last run (or the one going now), each with its status.
function Mailer.Run()
  return state.run
end

-- From a click, when the letters do not continue by themselves.
function Mailer.SendNext()
  if state.waiting or state.index == 0 then
    return false
  end
  return SendCurrent()
end

function Mailer.Progress()
  return state.sent, #state.letters, state.waiting, state.auto
end

function Mailer.IsBusy()
  return state.index > 0
end

function Mailer.Stop()
  for _, letter in ipairs(state.letters) do
    if letter.money and letter.status == "sending" then
      ClearMoney()
    end
    if letter.status == nil or letter.status == "sending" then
      Mark(letter, "stopped")
    end
  end
  state.letters, state.index, state.waiting = {}, 0, false
  Changed()
end

-- The game said no (a wrong name, no money for the postage...): stop, and show the button again.
ns.Events.OnGame("MAIL_FAILED", function()
  if not state.waiting then
    return
  end
  Fail()
end)

ns.Events.OnGame("MAIL_SEND_SUCCESS", function()
  if not state.waiting then
    return
  end
  state.waiting = false
  Mark(state.letters[state.index], "sent")
  state.sent = state.sent + 1
  state.index = state.index + 1
  Changed()
  if state.auto and C_Timer then
    C_Timer.After(NEXT_DELAY, function()
      if state.index > 0 and not state.waiting then
        SendCurrent()
      end
    end)
  elseif not state.letters[state.index] then
    SendCurrent() -- nothing left: finish
  end
end)

ns.Events.OnGame("MAIL_FAILED", function()
  if state.waiting then
    state.waiting = false
    Mailer.Stop()
    ns.Print(L["MAIL_FAILED"])
  end
end)

ns.Events.OnGame("MAIL_CLOSED", function()
  if state.index > 0 then
    Mailer.Stop()
  end
end)

local function OnBlocked(_, addonName)
  if Plain(addonName) == ADDON_NAME and state.index > 0 then
    state.auto = false
    state.waiting = false
    local letter = state.letters[state.index]
    if letter and letter.money then
      ClearMoney() -- it is set again with your next click
    end
    if letter and letter.status == "sending" then
      Mark(letter, nil) -- not sent: it goes with the next click
    end
    Changed()
  end
end
ns.Events.OnGame("ADDON_ACTION_BLOCKED", OnBlocked)
ns.Events.OnGame("ADDON_ACTION_FORBIDDEN", OnBlocked)
