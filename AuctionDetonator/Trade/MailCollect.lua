-- Auction Detonator: collect the mail. Two ways, and it never stops half way:
--   * Everything (no filter) and the game has its own "Open All" button (OpenAllMail): our button
--     presses the game's, the very same collecting as the game's mailbox (it works perfectly). Our
--     window keeps the game's mail window open but invisible, so its button runs under ours.
--   * A filter (sold, bought...), or no Open All in this game: our own pass, the way Open All does
--     it: one thing at a time (a letter's gold, then each attachment), from the first letter on, the
--     next one as soon as the server finished the last command (C_Mail.IsCommandPending).
-- Either way, when a pass ends or stalls and something is still there to take, it goes again by
-- itself, quietly (the player only sees "collecting" until it is really done). "Done" is checked a
-- few times first: the mailbox can show no letters for a moment while it updates. More than the
-- 50 letters the game shows at once: it asks the server for the next ones and goes on.
--   * An item the game refuses (a unique item you already have: MAIL_FAILED) stays in its letter,
--     and collecting goes on with everything else.
--   * COD letters are never taken (they cost gold): you open them yourself. GM letters neither.
--   * Bags full: the items wait, the gold of the other letters is still taken. The same when only
--     the bag slots you keep free are left (option mailKeepFree): then our own pass, never the
--     game's Open All (it fills every slot), and a line says why.
--   * What a collection took (gold, items, sold, expired, bought) stays in one line in the Goblin
--     Inbox while the mailbox is open (Collect.LastSummary).
--   * The ledger reads the letters before they go (Data/Ledger.lua, also on every mailbox update).
--   * Our pass waits for the last take to show in the mailbox before the next one: a take of
--     something already gone only gets a red error back. The game's Open All cannot be paced from
--     here, and on the Classic clients it gets those errors even with no addon, so while a
--     collection runs the two harmless ones stay off the screen (Quiet, below). Nothing is lost
--     when they come: what was not taken stays in its letter and the next pass takes it.
-- Our own code; it only presses the game's button or does what it does (Rule 1: nothing copied).
local _, ns = ...

local Collect = {}
ns.MailCollect = Collect

local L = ns.L
local Plain = ns.Compat.Plain
local F = ns.Util.FormatMoney

Collect.DELAY = 0.15        -- seconds between two takes (and between two looks at a busy server)
Collect.WAIT = 3            -- one letter by hand (Collect.Take): wait this long for the mailbox
Collect.REPEAT = 6          -- the same take this many times with nothing changing: left for this pass
Collect.SETTLE = 20         -- steps (about 3 s) a take may still show before it is tried again
Collect.EMPTY_CHECKS = 4    -- "nothing left" this many times in a row (0.5 s apart) before a pass ends
Collect.GAME_POLL = 0.5     -- how often the game's Open All is looked at
Collect.STALL = 8           -- seconds the game's Open All may run without a change: then ours goes on
Collect.RESUMES = 25        -- passes at most (a pass that took nothing ends it)
Collect.SERVER_WAIT = 6     -- seconds between two asks for the next letters (more than 50)
Collect.SERVER_TRIES = 12   -- asks at most (about 70 s: the server sends the next letters in a minute)
Collect.MAX_STEPS = 20000
Collect.QUIET_TAIL = 1      -- seconds the red errors stay hidden after the end (late server answers)

local state = { running = false }
local last = nil -- what the last collection took (Collect.LastSummary), until the mailbox closes

-- The red lines a collection can get back for something already taken: nothing to do about them.
-- Every other error (bags full, a unique item...) still shows.
local HARMLESS_ERRORS = { "ERR_ITEM_NOT_FOUND", "ERR_MAIL_DATABASE_ERROR" }

local quietOn, quietTicket = false, 0

local function IsHarmless(message)
  for _, name in ipairs(HARMLESS_ERRORS) do
    if _G[name] and _G[name] == message then
      return true
    end
  end
  return false
end

-- While collecting, the game's error frame does not get its event: we hand it every error but the
-- harmless ones. Only if it listens now (another addon may have turned it off for good).
local function QuietStart()
  quietTicket = quietTicket + 1
  if quietOn or not (UIErrorsFrame and UIErrorsFrame.IsEventRegistered) then
    return
  end
  local ok, listens = pcall(UIErrorsFrame.IsEventRegistered, UIErrorsFrame, "UI_ERROR_MESSAGE")
  if ok and listens and pcall(UIErrorsFrame.UnregisterEvent, UIErrorsFrame, "UI_ERROR_MESSAGE") then
    quietOn = true
  end
end

local function QuietEnd()
  quietTicket = quietTicket + 1
  local ticket = quietTicket
  local function Back()
    if quietOn and ticket == quietTicket then
      quietOn = false
      pcall(UIErrorsFrame.RegisterEvent, UIErrorsFrame, "UI_ERROR_MESSAGE")
    end
  end
  if C_Timer and C_Timer.After then
    C_Timer.After(Collect.QUIET_TAIL, Back)
  else
    Back()
  end
end

ns.Events.OnGame("UI_ERROR_MESSAGE", function(_, messageType, message)
  if not quietOn then
    return
  end
  if IsHarmless(Plain(message)) then
    ns.Debug("MailCollect: hid", Plain(message))
    return
  end
  local handler = UIErrorsFrame.GetScript and UIErrorsFrame:GetScript("OnEvent")
  if not (handler and pcall(handler, UIErrorsFrame, "UI_ERROR_MESSAGE", messageType, message)) then
    pcall(UIErrorsFrame.AddMessage, UIErrorsFrame, Plain(message), 1, 0.1, 0.1)
  end
end)

-- A mail command still on its way to the server: a take now is ignored by the game, or answered
-- with a red error.
local function CommandPending()
  return C_Mail ~= nil and C_Mail.IsCommandPending ~= nil and Plain(C_Mail.IsCommandPending()) == true
end

local function FreeSlots()
  local free = 0
  if not (C_Container and C_Container.GetContainerNumFreeSlots) then
    return 99
  end
  for _, bag in ipairs(ns.Bags.CarriedIDs()) do
    free = free + (Plain(C_Container.GetContainerNumFreeSlots(bag)) or 0)
  end
  return free
end
Collect.FreeSlots = FreeSlots

-- No room for an item: the bags are full, or only the slots you keep free are left.
local function NoRoom()
  return FreeSlots() < 1 + (state.keepFree or 0)
end

-- The letters that still hold something, by kind, and the item units in them (no COD letter).
local function Tally(letters)
  local t = { sold = 0, expired = 0, bought = 0, items = 0 }
  for _, letter in ipairs(letters) do
    if (letter.cod or 0) == 0 and ((letter.money or 0) > 0 or #letter.items > 0) then
      if t[letter.kind] then
        t[letter.kind] = t[letter.kind] + 1
      end
      for _, item in ipairs(letter.items) do
        t.items = t.items + (item.count or 1)
      end
    end
  end
  return t
end

-- What left the mailbox since the last look counts as taken (more letters from the server count
-- for nothing).
local function TallyTaken(letters)
  if not (state.running and state.before) then
    return
  end
  local now = Tally(letters)
  for field, count in pairs(now) do
    local was = state.before[field] or 0
    if count < was then
      state.taken[field] = (state.taken[field] or 0) + (was - count)
    end
  end
  state.before = now
end

-- A letter we can take: something in it, no COD, and the kind wanted (nil = any).
function Collect.Takeable(letter, kind)
  return letter.cod == 0 and (letter.money > 0 or #letter.items > 0) and (not kind or letter.kind == kind)
end

function Collect.IsRunning()
  return state.running
end

local Counts -- below

local function Finish(reason)
  if not state.running then
    return
  end
  Counts()
  state.running = false
  QuietEnd()
  local taken = state.taken or {}
  last = { gold = state.gold, items = taken.items or 0, sold = taken.sold or 0, expired = taken.expired or 0,
    bought = taken.bought or 0, letters = state.letters, reason = reason, keepFree = state.keepFree or 0 }
  if state.letters > 0 or reason then
    ns.Print(string.format(L[state.letters == 1 and "INBOX_COLLECTED_ONE" or "INBOX_COLLECTED"], state.letters, F(state.gold))
      .. (reason == "full" and ("  " .. L["INBOX_BAGS_FULL"]) or "")
      .. (reason == "free" and ("  " .. string.format(L["INBOX_KEPT_FREE"], state.keepFree or 0)) or ""))
  end
  ns.Events.Fire("MailCollectDone", state.letters, state.gold, reason)
end

-- The letter at letter.index is still this one, and still no COD (the list may be old: the
-- mailbox moves its letters when one goes).
local function StillThere(letter)
  if not GetInboxHeaderInfo then
    return true
  end
  local _, _, sender, subject, money, cod = GetInboxHeaderInfo(letter.index)
  return Plain(sender) == letter.sender and Plain(subject) == letter.subject
    and (tonumber(Plain(money)) or 0) == letter.money and (tonumber(Plain(cod)) or 0) == 0
end
Collect.StillThere = StillThere

-- After a take the mailbox moves its letters: no other take until it answers (or WAIT passes).
local takeWait

-- Takes one letter: its gold, then its items. Returns true when something was taken.
function Collect.Take(letter)
  if not letter or letter.cod > 0 then
    return false
  end
  local now = GetTime and GetTime() or 0
  if CommandPending() or (takeWait and now - takeWait < Collect.WAIT) then
    return false, "wait"
  end
  if not StillThere(letter) then
    return false, "moved"
  end
  if ns.Ledger and ns.Ledger.ReadMail then
    pcall(ns.Ledger.ReadMail, letter.index)
  end
  local took = false
  if #letter.items > 0 then
    if FreeSlots() < 1 then
      return false, "full"
    end
    if AutoLootMailItem then
      AutoLootMailItem(letter.index) -- the items and the gold
      took = true
    elseif TakeInboxItem then
      TakeInboxItem(letter.index, letter.items[1].slot)
      took = true
    end
  end
  if letter.money > 0 and TakeInboxMoney and not (took and AutoLootMailItem) then
    TakeInboxMoney(letter.index)
    took = true
  end
  if took then
    takeWait = now
  end
  return took
end

-- Takes one item of a letter, only that one (a click on its icon in the letter: you keep the rest in
-- the mailbox, 13/11/2026). item = { slot, itemID } from the letter. Returns true when it was taken,
-- else false and why ("wait", "moved", "full", "cod", "gone").
function Collect.TakeItem(letter, item)
  if not (letter and item and item.slot) then
    return false
  end
  if letter.cod > 0 then
    return false, "cod"
  end
  local now = GetTime and GetTime() or 0
  if state.running or CommandPending() or (takeWait and now - takeWait < Collect.WAIT) then
    return false, "wait"
  end
  if not StillThere(letter) then
    return false, "moved"
  end
  -- The slot still holds that item (a take before it may have changed the letter).
  if GetInboxItem then
    local _, itemID = GetInboxItem(letter.index, item.slot)
    if tonumber(Plain(itemID)) ~= item.itemID then
      return false, "gone"
    end
  end
  if FreeSlots() < 1 then
    return false, "full"
  end
  if not TakeInboxItem then
    return false
  end
  if ns.Ledger and ns.Ledger.ReadMail then
    pcall(ns.Ledger.ReadMail, letter.index)
  end
  TakeInboxItem(letter.index, item.slot)
  takeWait = now
  return true
end

local Step, Watch, AfterPass

-- delay seconds, then fn (only the newest wait counts).
local function Schedule(delay, fn)
  if not state.running then
    return
  end
  state.ticket = (state.ticket or 0) + 1
  local ticket = state.ticket
  fn = fn or Step
  if C_Timer and C_Timer.After then
    C_Timer.After(delay, function()
      if state.running and state.ticket == ticket then
        fn()
      end
    end)
  else
    fn()
  end
end

local function LetterKey(letter)
  return (letter.sender or "") .. "|" .. (letter.subject or "") .. "|" .. (letter.daysLeft or 0)
end

local function Money()
  return GetMoney and (tonumber(Plain(GetMoney())) or 0) or 0
end

-- What is still in the box: a pass that changed none of it took nothing.
local function Signature(letters)
  local count, gold, items = 0, 0, 0
  for _, letter in ipairs(letters) do
    count, gold, items = count + 1, gold + letter.money, items + #letter.items
  end
  return count .. ":" .. gold .. ":" .. items
end

-- How many letters still hold something. A letter just emptied can stay on the list for a moment
-- (the game takes it away a little later), and it is already collected.
local function Holding(letters)
  local count = 0
  for _, letter in ipairs(letters) do
    if letter.money > 0 or #letter.items > 0 then
      count = count + 1
    end
  end
  return count
end

-- Letters and gold collected so far, whoever took them (our pass counts as it goes; the game's
-- pass is counted from the money and the letters emptied).
function Counts()
  local letters = ns.Mailbox.Read()
  local gone = math.max(0, (state.startLetters or 0) + (state.arrived or 0) - Holding(letters))
  state.letters = math.max(state.letters, gone)
  state.gold = math.max(state.gold, Money() - (state.startMoney or 0))
  TallyTaken(letters)
end

-- What the last collection took: { gold, items, sold, expired, bought, letters, reason, keepFree },
-- or nil (none since the mailbox opened).
function Collect.LastSummary()
  return last
end

-- The same in one line for the Goblin Inbox, or nil.
function Collect.SummaryText()
  if not last then
    return nil
  end
  return string.format(L["INBOX_SUMMARY"], F(last.gold), last.items, last.sold, last.expired, last.bought)
end

-- The next thing to take: the first letter's gold, else its first attachment the game did not
-- refuse; then the next letter. nil: nothing left.
local function NextTarget(letters)
  for _, letter in ipairs(letters) do
    local key = LetterKey(letter)
    if letter.cod == 0 and not letter.isGM and not state.skip[key] and (not state.kind or letter.kind == state.kind) then
      if letter.money > 0 then
        return letter, nil
      end
      if not state.full then
        for _, item in ipairs(letter.items) do
          if not state.refused[item.itemID or 0] and not state.skip[key .. "#" .. tostring(item.slot)] then
            return letter, item
          end
        end
      end
    end
  end
  return nil
end

-- The game's own Open All button, when this game has it and its mail window is on the inbox.
function Collect.GameButton()
  local button = OpenAllMail
  if not (button and button.Click and button.IsEnabled) then
    return nil
  end
  if InboxFrame and InboxFrame.IsShown and not InboxFrame:IsShown() then
    return nil -- the game's button only works while its inbox shows
  end
  return button
end

local function StartGamePass()
  -- The game's button takes the first thing the moment it is pressed: never on top of a command
  -- still on its way.
  if CommandPending() then
    Schedule(Collect.DELAY, StartGamePass)
    return
  end
  if ns.Ledger and ns.Ledger.ScanInbox then
    pcall(ns.Ledger.ScanInbox)
  end
  state.watchSig, state.stillFor = nil, 0
  local button = Collect.GameButton()
  if button and button:IsEnabled() then
    button:Click()
  end
  Schedule(Collect.GAME_POLL, Watch)
end

local function StartOwnPass()
  state.mode, state.same, state.since, state.lastTake, state.lastSig, state.empty, state.skip = "own", 0, 0, nil, nil, 0, {}
  Schedule(Collect.DELAY, Step)
end

-- The game's Open All is running: wait for it to end (its button comes back), or take over when it
-- has changed nothing for STALL seconds.
function Watch()
  if not state.running then
    return
  end
  local letters = ns.Mailbox.Read()
  local sig = Signature(letters)
  if sig ~= state.watchSig then
    state.watchSig, state.stillFor = sig, 0
    Counts()
    ns.Events.Fire("MailCollectStep", state.letters, state.gold)
  else
    state.stillFor = state.stillFor + Collect.GAME_POLL
  end
  local button = OpenAllMail
  local busy = button and button.IsEnabled and not button:IsEnabled()
  if busy and state.stillFor < Collect.STALL then
    Schedule(Collect.GAME_POLL, Watch)
    return
  end
  if busy then
    if button.StopOpening then
      pcall(button.StopOpening, button)
    end
    state.gameStalled = true -- it stalled: our own pass goes on from here
  end
  AfterPass()
end

-- More letters on the server than the game shows (it shows 50 at a time)?
local function MoreOnServer()
  if not GetInboxNumItems then
    return false
  end
  local shown, total = GetInboxNumItems()
  shown, total = tonumber(Plain(shown)) or 0, tonumber(Plain(total))
  return total ~= nil and total > shown
end

-- A pass ended. Something still to take: go again, quietly (a pass that took nothing ends it). The
-- next letters on the server: ask for them and go on. Else it is done.
function AfterPass()
  if not state.running then
    return
  end
  Counts()
  if NoRoom() then
    state.full = true
  end
  local letters = ns.Mailbox.Read()
  local sig = Signature(letters)
  if NextTarget(letters) then
    state.noProgress = (sig == state.passSig) and (state.noProgress + 1) or 0
    state.passSig = sig
    if state.noProgress <= 1 and state.resumes < Collect.RESUMES then
      state.resumes = state.resumes + 1
      if state.mode == "game" and not state.gameStalled and state.noProgress == 0 and Collect.GameButton() then
        StartGamePass()
      else
        StartOwnPass()
      end
      return
    end
  elseif MoreOnServer() and state.serverTries < Collect.SERVER_TRIES then
    state.serverTries = state.serverTries + 1
    state.passSig = nil
    if CheckInbox and state.serverTries % 2 == 1 then
      pcall(CheckInbox)
    end
    Schedule(Collect.SERVER_WAIT, AfterPass)
    return
  end
  ns.Mailbox.Refresh()
  -- Room left, but only the slots you keep free: that is why the items wait.
  Finish(state.full and ((state.keepFree or 0) > 0 and Collect.FreeSlots() >= 1 and "free" or "full") or nil)
end

-- Our pass: one take (its gold, or one attachment) per step.
function Step()
  if not state.running then
    return
  end
  state.steps = state.steps + 1
  if state.steps > Collect.MAX_STEPS then
    Finish("stopped")
    return
  end
  if CommandPending() then
    Schedule(Collect.DELAY)
    return
  end
  local letters = ns.Mailbox.Read()
  local letter, item = NextTarget(letters)
  if not letter then
    -- Nothing to take: check again a few times (the mailbox can be empty for a moment while it updates).
    state.empty = state.empty + 1
    if state.empty < Collect.EMPTY_CHECKS then
      Schedule(0.5)
      return
    end
    state.empty = 0
    AfterPass()
    return
  end
  state.empty = 0
  if item and NoRoom() then
    state.full = true -- the items wait; the gold of the other letters is still taken
    Schedule(0)
    return
  end
  -- The last take does not show yet: a new take now could ask for something already gone (the
  -- server answers with a red error). Wait for the box to change, or about three seconds; only
  -- then the same take counts as a try. An item the game refused (MAIL_FAILED) needs no wait: it
  -- is out of the list and the next thing goes.
  local sig = Signature(letters)
  if sig == state.lastSig and not state.goNow and state.since < Collect.SETTLE then
    state.since = state.since + 1
    Schedule(Collect.DELAY)
    return
  end
  local key = LetterKey(letter)
  local takeKey = key .. (item and ("#" .. tostring(item.slot)) or "$")
  -- (Letters that look the same are not the same take: the box changed between them.)
  if sig == state.lastSig and state.lastTake == takeKey then
    state.same = state.same + 1
  else
    state.same = 0
  end
  state.lastTake, state.lastSig, state.since, state.goNow = takeKey, sig, 0, false
  if state.same >= Collect.REPEAT then
    state.skip[item and takeKey or key] = true -- left for this pass (the next pass tries it again)
    state.goNow = true -- the next thing has nothing to wait for
    Schedule(0)
    return
  end
  if not state.read[key] then
    state.read[key] = true
    state.letters = state.letters + 1
    if ns.Ledger and ns.Ledger.ReadMail then
      pcall(ns.Ledger.ReadMail, letter.index)
    end
  end
  if not item then
    if state.same == 0 then
      state.gold = state.gold + letter.money
    end
    TakeInboxMoney(letter.index)
  elseif TakeInboxItem then
    TakeInboxItem(letter.index, item.slot)
  elseif AutoLootMailItem then
    AutoLootMailItem(letter.index)
  end
  ns.Events.Fire("MailCollectStep", state.letters, state.gold)
  Schedule(Collect.DELAY)
end

-- Starts collecting. kind: "sold", "bought", "expired", "cancelled", "other" or nil (all).
function Collect.Start(kind)
  if state.running or not ns.enabled or not TakeInboxMoney then
    return false
  end
  local letters = ns.Mailbox.Read()
  state = { running = true, kind = kind, letters = 0, gold = 0, steps = 0, same = 0, since = 0, empty = 0,
    refused = {}, skip = {}, read = {}, resumes = 0, noProgress = 0, serverTries = 0,
    startMoney = Money(), startLetters = Holding(letters), arrived = 0, lastCount = Holding(letters),
    keepFree = math.max(0, math.floor(tonumber(ns.Config.Get("mailKeepFree")) or 0)),
    before = Tally(letters), taken = {} }
  QuietStart()
  ns.Events.Fire("MailCollectStep", 0, 0)
  -- The game's Open All fills every bag slot: with slots to keep free, our own pass.
  if not kind and state.keepFree == 0 and Collect.GameButton() then
    state.mode = "game"
    StartGamePass()
  else
    state.mode = "own"
    Step()
  end
  return state.running or state.letters > 0
end

function Collect.Stop()
  -- The game's Open All we pressed stops too: it would go on taking under "stopped".
  local button = OpenAllMail
  if state.running and state.mode == "game" and button and button.StopOpening and button.IsEnabled
    and not button:IsEnabled() then
    pcall(button.StopOpening, button)
  end
  Finish("stopped")
end

ns.Events.OnGame("MAIL_INBOX_UPDATE", function()
  takeWait = nil
  if state.running then
    -- More letters than before the update (the next ones from the server): they count as arrived.
    local letters = ns.Mailbox.Read()
    TallyTaken(letters)
    local now = Holding(letters)
    if state.lastCount and now > state.lastCount then
      state.arrived = (state.arrived or 0) + (now - state.lastCount)
    end
    state.lastCount = now
  end
end)

-- The game refused an item (a unique one you already have, no room): it stays in its letter, and
-- collecting goes on with the rest. With no item named it is the server's hiccup (the same error
-- on a take of something gone), not this item: the take is simply tried again, and letters with
-- the same item are never left behind because of it.
ns.Events.OnGame("MAIL_FAILED", function(_, itemID)
  if not state.running then
    return
  end
  local refused = tonumber(Plain(itemID))
  if refused then
    state.refused[refused] = true
    state.goNow = true
  end
end)

ns.Events.OnGame("MAIL_CLOSED", function()
  if state.running then
    Finish("closed")
  end
  last = nil -- the summary is for this visit
end)
