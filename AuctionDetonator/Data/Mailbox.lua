-- Auction Detonator: the mailbox. Reads every letter when the mailbox is open (who sent it, what is
-- in it, its gold or its COD price, how many days it has left and what kind it is), for the Goblin
-- Inbox window (UI/InboxWindow.lua). For every character it keeps when its first letter expires,
-- so the Goblin Gossip warns in time: "WARNING: <alt> mailing expiring in 2 days" (the days are an
-- option: mailExpireDays).
--
-- Letter: { index, sender, subject, money, cod, daysLeft, kind, wasRead, items = { {itemID, count, link, icon, name} },
--           invoice (sold and bought letters: Mailbox.Invoice) }
-- kind: "sold", "bought", "expired", "cancelled" or "other".
-- record.mail (account-wide, per character): { at, soonest, count, gold, warned, items = { [itemID] = count } }
-- items: what the letters hold (not the COD ones: those are not yours until you pay).
local _, ns = ...

local Mailbox = {}
ns.Mailbox = Mailbox

local Plain = ns.Compat.Plain

Mailbox.MAX_ATTACHMENTS = 16 -- ATTACHMENTS_MAX_RECEIVE of the game, when it is missing

local letters = {}

local function Matches(subject, global)
  local pattern = global and ns.Ledger.SubjectPattern(global)
  return pattern and subject and subject:match(pattern) ~= nil
end

local function KindOf(index, subject)
  if GetInboxInvoiceInfo then
    local invoiceType = Plain((GetInboxInvoiceInfo(index)))
    if invoiceType == "seller" or invoiceType == "seller_temp_invoice" then
      return "sold"
    elseif invoiceType == "buyer" then
      return "bought"
    end
  end
  if Matches(subject, AUCTION_EXPIRED_MAIL_SUBJECT) then
    return "expired"
  elseif Matches(subject, AUCTION_REMOVED_MAIL_SUBJECT) then
    return "cancelled"
  end
  return "other"
end

local function Attachments(index)
  local items = {}
  if not GetInboxItem then
    return items
  end
  for slot = 1, Plain(ATTACHMENTS_MAX_RECEIVE) or Mailbox.MAX_ATTACHMENTS do
    local name, itemID, icon, count = GetInboxItem(index, slot)
    itemID = tonumber(Plain(itemID))
    if itemID then
      items[#items + 1] = { slot = slot, itemID = itemID, name = Plain(name), icon = Plain(icon),
        count = tonumber(Plain(count)) or 1, link = GetInboxItemLink and Plain(GetInboxItemLink(index, slot)) }
    end
  end
  return items
end

-- The auction house's "invoice" of a letter, without touching anything (the Ledger keeps its own):
-- { kind = "sold" | "bought", item, player, price (what it sold for, or what you paid), fee (the
--   house's cut), deposit (back with a sale), count } or nil.
function Mailbox.Invoice(index)
  if not GetInboxInvoiceInfo then
    return nil
  end
  local invoiceType, itemName, playerName, bid, buyout, deposit, consignment, _, _, _, count = GetInboxInvoiceInfo(index)
  invoiceType = Plain(invoiceType)
  local kind = (invoiceType == "seller" or invoiceType == "seller_temp_invoice") and "sold"
    or (invoiceType == "buyer" and "bought") or nil
  if not kind then
    return nil
  end
  local price = ns.Ledger.InvoicePrice(bid, buyout)
  local fee = tonumber(Plain(consignment)) or 0
  -- As in the Ledger: a price under 10x the house's cut cannot be the price (a commodity's invoice).
  if kind == "sold" and fee > 0 and price < fee * 10 then
    price = math.floor(fee / ns.Ledger.AH_CUT + 0.5)
  end
  return { kind = kind, item = Plain(itemName), player = Plain(playerName), price = price, fee = fee,
    deposit = tonumber(Plain(deposit)) or 0, count = tonumber(Plain(count)) or 1 }
end

-- The text of a letter (opening it marks it as read, as in the game's mailbox).
function Mailbox.Text(index)
  if not GetInboxText then
    return ""
  end
  local text = Plain((GetInboxText(index)))
  return type(text) == "string" and text or ""
end

-- How many letters the mailbox holds, also the ones the game does not show yet (over 50).
function Mailbox.Total()
  if not GetInboxNumItems then
    return 0
  end
  local shown, total = GetInboxNumItems()
  return tonumber(Plain(total)) or tonumber(Plain(shown)) or 0
end

-- Every letter in the mailbox now (the game shows at most 50 at a time).
function Mailbox.Read()
  local list = {}
  if not (GetInboxNumItems and GetInboxHeaderInfo) then
    return list
  end
  for index = 1, tonumber(Plain((GetInboxNumItems()))) or 0 do
    local _, _, sender, subject, money, cod, daysLeft, itemCount, wasRead, _, _, _, isGM =
      GetInboxHeaderInfo(index)
    subject = Plain(subject)
    local letter = {
      index = index,
      sender = Plain(sender),
      subject = subject,
      money = tonumber(Plain(money)) or 0,
      cod = tonumber(Plain(cod)) or 0,
      daysLeft = tonumber(Plain(daysLeft)) or 30,
      wasRead = Plain(wasRead) == true,
      isGM = Plain(isGM) == true,
      kind = KindOf(index, subject),
    }
    letter.items = (tonumber(Plain(itemCount)) or 0) > 0 and Attachments(index) or {}
    if letter.kind == "sold" or letter.kind == "bought" then
      letter.invoice = Mailbox.Invoice(index)
    end
    list[#list + 1] = letter
  end
  return list
end

-- What the mailbox holds for this character, for the alt warnings (and the Vault).
function Mailbox.Save(list, now)
  now = now or time()
  local soonest, gold, items = nil, 0, {}
  for _, letter in ipairs(list) do
    local ends = now + math.floor(letter.daysLeft * 86400)
    soonest = soonest and math.min(soonest, ends) or ends
    gold = gold + letter.money
    if (letter.cod or 0) == 0 then
      for _, item in ipairs(letter.items or {}) do
        items[item.itemID] = (items[item.itemID] or 0) + (item.count or 1)
      end
    end
  end
  local me = ns.Account.Me()
  local old = me.mail or {}
  me.mail = { at = now, soonest = soonest, count = #list, gold = gold, items = items,
    warned = old.warned ~= nil and soonest ~= nil and math.abs(old.warned - soonest) < 3600 and old.warned or nil }
end

function Mailbox.Letters()
  return letters
end

local mailOpen = false -- the mailbox is open: the letters read now are the whole truth

function Mailbox.Refresh()
  letters = Mailbox.Read()
  Mailbox.Save(letters)
  -- The whole mailbox is in sight: what was bought is one of these letters now (or was collected).
  if mailOpen and Mailbox.Total() <= #letters then
    ns.Account.Me().bought = nil
  end
  ns.Events.Fire("MailboxChanged", letters)
  return letters
end

-- Gold in the letters, and gold of the letters of one kind (nil = all).
function Mailbox.Totals(kind)
  local gold, count, items = 0, 0, 0
  for _, letter in ipairs(letters) do
    if not kind or letter.kind == kind then
      gold = gold + letter.money
      count = count + 1
      items = items + #letter.items
    end
  end
  return gold, count, items
end

---------------------------------------------------------------- the alt warning

-- Days left before the first letter of a character expires, or nil when unknown or empty.
function Mailbox.DaysLeft(record, now)
  local mail = record and record.mail
  if not (mail and mail.soonest and (mail.count or 0) > 0) then
    return nil
  end
  return (mail.soonest - (now or time())) / 86400
end

-- Goblin Gossip: once per letter date, for every character whose mail expires within the days set.
function Mailbox.CheckExpiring(now)
  now = now or time()
  local limit = ns.Config.Get("mailExpireDays") or 3
  local warned = 0
  for _, record in ipairs(ns.Account.All()) do
    local left = Mailbox.DaysLeft(record, now)
    if left and left >= 0 and left <= limit and record.mail.warned ~= record.mail.soonest then
      record.mail.warned = record.mail.soonest
      ns.Activity.Add("mailExpire", { char = record.key, who = record.name, amount = left,
        key = tostring(record.mail.soonest), t = now })
      warned = warned + 1
    end
  end
  return warned
end

---------------------------------------------------------------- on its way (bought, not collected yet)
-- What you buy at the auction house goes to your mailbox, not to your bags. A shopping list made
-- again right after (the Level up route, the Queue, Profit crafts) only counted bags and bank, so it
-- asked for the same units again (12/11/2026). Now they count as yours:
--   record.mail.items  the items in the mailbox at the last look (Mailbox.Save), and
--   record.bought = { at = time, items = { [itemID] = units } }  bought since that look.
-- The next look at the whole mailbox shows those purchases as letters, so record.bought goes then.
Mailbox.BOUGHT_KEEP = 30 * 86400 -- a purchase waits in the mailbox 30 days at most

local function BoughtItems(record)
  local bought = record and record.bought
  if type(bought) == "table" and type(bought.items) == "table"
    and time() - (tonumber(bought.at) or 0) < Mailbox.BOUGHT_KEEP then
    return bought.items
  end
  return nil
end

-- Units of an item on their way to this character (in the mailbox, or just bought); with no item,
-- the whole table { [itemID] = units }.
function Mailbox.Incoming(itemID)
  local me = ns.Account.Me()
  local inMail = type(me.mail) == "table" and type(me.mail.items) == "table" and me.mail.items or nil
  local bought = BoughtItems(me)
  if itemID then
    return (tonumber(inMail and inMail[itemID]) or 0) + (tonumber(bought and bought[itemID]) or 0)
  end
  local out = {}
  for id, count in pairs(inMail or {}) do
    out[id] = tonumber(count) or 0
  end
  for id, count in pairs(bought or {}) do
    out[id] = (out[id] or 0) + (tonumber(count) or 0)
  end
  return out
end

-- A purchase went through (Trade/Buy.lua): its units wait in the mailbox from now.
function Mailbox.AddBought(itemID, units, now)
  itemID, units = tonumber(itemID), tonumber(units)
  if not itemID or not units or units <= 0 then
    return false
  end
  now = now or time()
  local me = ns.Account.Me()
  local bought = type(me.bought) == "table" and me.bought or {}
  if type(bought.items) ~= "table" or now - (tonumber(bought.at) or 0) >= Mailbox.BOUGHT_KEEP then
    bought.items = {}
  end
  bought.items[itemID] = (tonumber(bought.items[itemID]) or 0) + math.floor(units)
  bought.at = now
  me.bought = bought
  ns.Events.Fire("IncomingChanged", itemID)
  return true
end

ns.Events.On("Bought", function(job)
  if type(job) == "table" then
    Mailbox.AddBought(job.itemID, job.bought or job.quantity or 1)
  end
end)

ns.Events.OnGame("MAIL_SHOW", function()
  mailOpen = true
end)

---------------------------------------------------------------- events

local pending = false
ns.Events.OnGame("MAIL_INBOX_UPDATE", function()
  if not ns.enabled or pending then
    return
  end
  pending = true
  local function Run()
    pending = false
    Mailbox.Refresh()
  end
  if C_Timer and C_Timer.After then
    C_Timer.After(0.2, Run)
  else
    Run()
  end
end)

ns.Events.OnGame("MAIL_CLOSED", function()
  mailOpen = false
  if ns.enabled then
    Mailbox.CheckExpiring()
  end
end)

ns.Events.On("Enabled", function()
  Mailbox.CheckExpiring()
end)
