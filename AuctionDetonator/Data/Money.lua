-- Auction Detonator: the money book. Gold that moves outside the auction house, for the Companion's
-- accounting (the addon itself only shows the totals of Finance):
--   trade     : a trade with another player (gold and items both ways)          (A5)
--   npcBuy    : bought from an NPC (sub = "item" or "mount"), repair, training    (A6)
--   mailSent  : a letter you sent (gold, items, postage, COD)                     (A7)
--   mailTaken : gold or items taken from a letter that is not an auction invoice (A7)
-- alt = the key of your own character on the other side: gold between your alts is a transfer,
-- never income or expense.
--
-- Entry: { u, t, k, g = copper in, o = copper out, p = other player, alt = charKey?,
--          id, n, q, sub, d = postage, cod, items = { {id, q, n} }, ri = items received }
-- NPC purchases count only when the gold really left (the next drop of your money); a trade only
-- when the game says it is complete; a letter only when the game says it was sent.
local _, ns = ...

local Money = {}
ns.Money = Money

local Plain = ns.Compat.Plain

Money.KEEP_DAYS = 30 -- like the rest of the addon (Util.KEEP_DAYS); the Companion keeps all
local CONFIRM_SECONDS = 5
Money.POSTAGE = 30 -- what the mail asks for each attachment, and for a letter with none
local TRADE_SLOTS = 6 -- slot 7 is "will not be traded"

local function Store(record)
  record = record or ns.Account.Me()
  record.money = type(record.money) == "table" and record.money or {}
  record.money.entries = record.money.entries or {}
  return record.money
end

local function Now()
  return GetTime and GetTime() or 0
end

local function Number(value)
  return tonumber(Plain(value))
end

function Money.Add(entry)
  entry.t = entry.t or time()
  entry.u = ns.Companion.NewID(entry.t)
  local entries = Store().entries
  entries[#entries + 1] = entry
  ns.Companion.Track("money", entry, ns.Account.MyKey())
  ns.Events.Fire("MoneyChanged", entry)
  return entry
end

function Money.Entries(record)
  return Store(record).entries
end

-- The key of your own character with this name ("Name", "Name-Realm", or WoW: Forever's name with
-- its surname), or nil.
function Money.AltKey(name)
  name = Plain(name)
  if type(name) ~= "string" or name == "" then
    return nil
  end
  local wanted = name:lower()
  local short = (wanted:match("^([^%-]+)") or wanted)
  for _, record in ipairs(ns.Account.All()) do
    if record.key ~= ns.Account.MyKey() and record.name then
      local full = ns.Account.MailName(record)
      if (full and full:lower() == wanted) or record.name:lower() == short then
        return record.key
      end
    end
  end
  return nil
end

---------------------------------------------------------------- confirmed by the gold leaving

-- { entry, cost or nil (= the whole next drop), untilTime }
local pending = {}
local lastMoney
local lastPaid -- the NPC purchase the last gold paid: { sub, amount, at }

local function Expect(entry, cost)
  pending[#pending + 1] = { entry = entry, cost = cost, untilTime = Now() + CONFIRM_SECONDS }
end

local function OnMoney()
  local money = Number(GetMoney and GetMoney())
  if not money then
    return
  end
  local delta = lastMoney and (money - lastMoney) or 0
  lastMoney = money
  if delta >= 0 or #pending == 0 then
    return
  end
  local left = -delta
  local now = Now()
  -- Which purchases this gold paid. A purchase that did not happen (no gold for it, a skill you
  -- cannot learn yet) still waits here for a few seconds: before (12/11/2026) the next gold that
  -- left, for anything, confirmed it, and the Companion counted a purchase that never was. Now the
  -- gold must be the price: one purchase of exactly this gold (the newest first), or all of them
  -- together, or a purchase with no known price (a repair), or one within a copper per unit.
  local live, sum, priced = {}, 0, true
  for _, wait in ipairs(pending) do
    if now <= wait.untilTime then -- later: the gold never left in time, it did not happen
      live[#live + 1] = wait
      if wait.cost then
        sum = sum + wait.cost
      else
        priced = false
      end
    end
  end
  local paid = {}
  for i = #live, 1, -1 do
    if live[i].cost == left then
      paid[live[i]] = left
      left = 0
      break
    end
  end
  if left > 0 and priced and sum == left then
    for _, wait in ipairs(live) do
      paid[wait] = wait.cost
    end
    left = 0
  end
  if left > 0 then
    for _, wait in ipairs(live) do
      if not paid[wait] and left > 0 then
        if wait.cost == nil then
          paid[wait] = left
          left = 0
        elseif math.abs(wait.cost - left) <= math.max(1, tonumber(wait.entry.q) or 1) then
          paid[wait] = left -- rounded by the game: the gold that left is the price
          left = 0
        end
      end
    end
  end
  local kept = {}
  for _, wait in ipairs(live) do
    if paid[wait] then
      wait.entry.o = paid[wait]
      if wait.entry.k == "npcBuy" then
        lastPaid = { sub = wait.entry.sub, amount = -delta, at = now }
      end
      Money.Add(wait.entry)
    else
      kept[#kept + 1] = wait
    end
  end
  pending = kept
end

-- The purchase this gold (copper that just left) is for, when a hook saw it: "training", "item",
-- "mount" or "repair". Data/Finance.lua files the gold by it, not by a window it only believes is
-- open. It works before and after OnMoney saw the same gold (both listen to the same event).
function Money.Expected(amount)
  local now = Now()
  if lastPaid and lastPaid.amount == amount and now - lastPaid.at <= 0.5 then
    return lastPaid.sub
  end
  for i = #pending, 1, -1 do
    local wait = pending[i]
    if now <= wait.untilTime and wait.entry.k == "npcBuy" and (wait.cost == amount or wait.cost == nil) then
      return wait.entry.sub
    end
  end
  return nil
end

Money.OnMoney = OnMoney

-- Forgets the purchases still waiting for their gold (tests, and a new session).
function Money.ClearPending()
  pending = {}
  lastPaid = nil
  lastMoney = Number(GetMoney and GetMoney())
end

---------------------------------------------------------------- NPCs (A6)

local function MerchantItem(index)
  if C_MerchantFrame and C_MerchantFrame.GetItemInfo then
    local info = C_MerchantFrame.GetItemInfo(index)
    if type(info) == "table" then
      return Plain(info.name), Number(info.price), Number(info.stackCount) or 1
    end
  end
  if GetMerchantItemInfo then
    local name, _, price, stack = GetMerchantItemInfo(index)
    return Plain(name), Number(price), Number(stack) or 1
  end
  return nil
end

local function IsMount(itemID)
  local journal = C_MountJournal
  return itemID and journal and journal.GetMountFromItem and Plain(journal.GetMountFromItem(itemID)) ~= nil
end

local function OnBuyMerchantItem(index, quantity)
  if not ns.enabled then
    return
  end
  local name, price, stack = MerchantItem(index)
  if not price or price <= 0 then
    return -- paid with tokens or honor: no gold
  end
  stack = math.max(stack or 1, 1)
  quantity = Number(quantity) or stack
  local itemID = GetMerchantItemID and Number(GetMerchantItemID(index))
  if not name and itemID then
    name = ns.Search.NameOf(itemID)
  end
  Expect({ k = "npcBuy", sub = IsMount(itemID) and "mount" or "item", id = itemID, n = name, q = quantity,
    p = Plain(UnitName and UnitName("npc")) }, math.floor(price * quantity / stack + 0.5))
end

local function OnRepairAllItems(guildBank)
  if not ns.enabled or Plain(guildBank) then
    return -- the guild pays
  end
  Expect({ k = "npcBuy", sub = "repair", p = Plain(UnitName and UnitName("npc")) }, nil)
end

local function OnBuyTrainerService(index)
  if not ns.enabled then
    return
  end
  local name = GetTrainerServiceInfo and Plain((GetTrainerServiceInfo(index)))
  local cost = GetTrainerServiceCost and Number((GetTrainerServiceCost(index)))
  if cost == 0 then
    return
  end
  Expect({ k = "npcBuy", sub = "training", n = name, p = Plain(UnitName and UnitName("npc")) }, cost)
end

---------------------------------------------------------------- trades (A5)

local trade -- the trade window that is open: { p, alt, g, o, gi, ri }

local function TradeItems(info, link)
  local items = {}
  if not (info and link) then
    return items
  end
  for slot = 1, TRADE_SLOTS do
    local name, _, count = info(slot)
    local itemLink = Plain(link(slot))
    local itemID = itemLink and tonumber(itemLink:match("item:(%d+)"))
    if itemID then
      items[#items + 1] = { id = itemID, q = Number(count) or 1, n = Plain(name) }
    end
  end
  return items
end

-- What both sides put in the window now (read again on every change, so the last look counts).
function Money.ReadTrade()
  if not (trade and trade.open) then
    return trade
  end
  trade.g = Number(GetTargetTradeMoney and GetTargetTradeMoney()) or 0
  trade.o = Number(GetPlayerTradeMoney and GetPlayerTradeMoney()) or 0
  trade.gi = TradeItems(GetTradePlayerItemInfo, GetTradePlayerItemLink)
  trade.ri = TradeItems(GetTradeTargetItemInfo, GetTradeTargetItemLink)
  return trade
end

local function OnTradeShow()
  if not ns.enabled then
    return
  end
  local partner = Plain(UnitName and UnitName("npc"))
  trade = { k = "trade", p = partner, alt = Money.AltKey(partner), open = true }
  Money.ReadTrade()
end

-- The window closes before (or after) the "Trade complete" message: keep what it showed last.
local function OnTradeClosed()
  if trade then
    trade.open = false
  end
end

local function OnTradeComplete()
  local done = trade
  trade = nil
  if done then
    done.open = nil
  end
  if not done or (done.g == 0 and done.o == 0 and #done.gi == 0 and #done.ri == 0) then
    return
  end
  Money.Add(done)
end

local function OnInfoMessage(_, ...)
  -- (messageType, message) on new clients, (message) on old ones.
  local a, b = ...
  local text = Plain(type(a) == "string" and a or b)
  if trade and text and ERR_TRADE_COMPLETE and text == ERR_TRADE_COMPLETE then
    OnTradeComplete()
  end
end

---------------------------------------------------------------- mail (A7)

local sending -- the letter being sent, until "sent" or "failed"

local function OnSendMail(recipient)
  if not ns.enabled then
    return
  end
  local items = {}
  if GetSendMailItem then
    for slot = 1, Plain(ATTACHMENTS_MAX_SEND) or 12 do
      local name, itemID, _, count = GetSendMailItem(slot)
      itemID = Number(itemID)
      if itemID then
        items[#items + 1] = { id = itemID, q = Number(count) or 1, n = Plain(name) }
      end
    end
  end
  recipient = Plain(recipient)
  sending = {
    k = "mailSent",
    p = recipient,
    alt = Money.AltKey(recipient),
    o = Number(GetSendMailMoney and GetSendMailMoney()) or 0,
    cod = Number(GetSendMailCOD and GetSendMailCOD()) or 0,
    d = GetSendMailPrice and Number(GetSendMailPrice()) or nil,
    items = items,
  }
  -- d is the postage alone. WoW: Forever's "price of this letter" is the postage PLUS the gold in
  -- it: saved as it was, gold sent to an alt showed in the Companion as a postage expense.
  local price, gold = sending.d, sending.o
  local usual = Money.POSTAGE * math.max(1, #items)
  if price and gold > 0 and price ~= usual then
    if price - gold == usual then
      sending.d = usual
    elseif price > gold then
      sending.d = price - gold
    end
  end
end

local function OnMailSent()
  local letter = sending
  sending = nil
  if letter then
    Money.Add(letter)
  end
end

-- The letter at this index, as the mailbox read it before you took it.
local function LetterAt(index)
  index = Number(index)
  for _, letter in ipairs(ns.Mailbox.Letters()) do
    if letter.index == index then
      return letter
    end
  end
  return nil
end

local function IsOutbid(subject)
  local pattern = AUCTION_OUTBID_MAIL_SUBJECT and ns.Ledger.SubjectPattern(AUCTION_OUTBID_MAIL_SUBJECT)
  return pattern and subject and subject:match(pattern) ~= nil
end

-- what: "money" (TakeInboxMoney), "all" (AutoLootMailItem) or a slot (TakeInboxItem).
-- What was taken is cleared in the mailbox's copy of the letter, so taking it twice counts once.
local function OnTakeFromMail(index, what)
  if not ns.enabled then
    return
  end
  local letter = LetterAt(index)
  if not letter or letter.kind ~= "other" or letter.isGM then
    return -- auction mail is the ledger's
  end
  local gold = 0
  if what == "money" or what == "all" then
    gold = letter.money or 0
    letter.money = 0
  end
  local items, kept = {}, {}
  for _, item in ipairs(letter.items or {}) do
    if what == "all" or what == item.slot then
      items[#items + 1] = { id = item.itemID, q = item.count, n = item.name }
    else
      kept[#kept + 1] = item
    end
  end
  letter.items = kept
  local cod = #items > 0 and (letter.cod or 0) or 0
  if gold <= 0 and #items == 0 then
    return
  end
  local entry = { k = "mailTaken", p = letter.sender, alt = Money.AltKey(letter.sender), g = gold, ri = items,
    sub = IsOutbid(letter.subject) and "refund" or nil }
  if cod > 0 then
    letter.cod = 0
    entry.cod = cod
    Expect(entry, cod) -- a COD letter: the item comes when its price leaves your gold
    return
  end
  Money.Add(entry)
end

---------------------------------------------------------------- hooks and prune

local hooked = {}

local function Hook(name, fn)
  if hooked[name] or not (hooksecurefunc and type(_G[name]) == "function") then
    return
  end
  hooked[name] = true
  hooksecurefunc(name, fn)
end

function Money.HookAll()
  Hook("BuyMerchantItem", OnBuyMerchantItem)
  Hook("RepairAllItems", OnRepairAllItems)
  Hook("BuyTrainerService", OnBuyTrainerService)
  Hook("SendMail", OnSendMail)
  Hook("TakeInboxMoney", function(index) OnTakeFromMail(index, "money") end)
  Hook("AutoLootMailItem", function(index) OnTakeFromMail(index, "all") end)
  Hook("TakeInboxItem", function(index, slot) OnTakeFromMail(index, Number(slot)) end)
end

function Money.Prune()
  local cutoff = time() - Money.KEEP_DAYS * 86400
  for _, record in ipairs(ns.Account.All()) do
    local store = Store(record)
    local kept = {}
    for _, entry in ipairs(store.entries) do
      if (entry.t or 0) >= cutoff then
        kept[#kept + 1] = entry
      end
    end
    store.entries = kept
  end
end

ns.Events.On("Enabled", function()
  Money.ClearPending()
  Money.HookAll()
  Money.Prune()
end)
-- Some functions only exist once their window opened.
ns.Events.OnGame("MERCHANT_SHOW", Money.HookAll)
ns.Events.OnGame("TRAINER_SHOW", Money.HookAll)
ns.Events.OnGame("MAIL_SHOW", Money.HookAll)
ns.Events.OnGame("PLAYER_MONEY", OnMoney)
ns.Events.OnGame("TRADE_SHOW", OnTradeShow)
ns.Events.OnGame("TRADE_MONEY_CHANGED", Money.ReadTrade)
ns.Events.OnGame("TRADE_PLAYER_ITEM_CHANGED", Money.ReadTrade)
ns.Events.OnGame("TRADE_TARGET_ITEM_CHANGED", Money.ReadTrade)
ns.Events.OnGame("TRADE_ACCEPT_UPDATE", Money.ReadTrade)
ns.Events.OnGame("TRADE_CLOSED", OnTradeClosed)
ns.Events.OnGame("UI_INFO_MESSAGE", OnInfoMessage)
ns.Events.OnGame("MAIL_SEND_SUCCESS", OnMailSent)
ns.Events.OnGame("MAIL_FAILED", function() sending = nil end)
