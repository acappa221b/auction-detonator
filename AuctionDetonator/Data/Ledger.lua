-- AuctionDetonator: the ledger. Reads auction house mail and remembers what you earned and lost.
--
-- Entry: { t = time, k = kind, n = item name, id = itemID?, q = quantity, g = copper, d = deposit }
-- kinds: "sold" (g = net gold), "bought" (g = price paid), "expired", "cancelled", "posted"
local _, ns = ...

local Ledger = {}
ns.Ledger = Ledger

local function KeepSeconds()
  return ns.Util.KEEP_DAYS * 86400
end
-- Letters that say the same thing (item, price, count) and came this close (seconds) are told apart
-- by how many of them the inbox has (05/11/2026: 4 Herb Pouches sold at one price were 1 sale).
local SAME_TIME = 5
local AH_MAIL_DAYS = 30

local function Store()
  return ns.Account.Me().ledger
end

-- who: the other player (the buyer of a sale), when the mail says it.
function Ledger.Add(kind, name, itemID, quantity, gold, deposit, when, who)
  if not name or name == "" then
    return
  end
  local entries = Store().entries
  local entry = {
    t = when or time(),
    k = kind,
    n = name,
    id = itemID,
    q = quantity or 1,
    g = gold or 0,
    d = deposit or 0,
    p = who,
  }
  entry.u = ns.Companion.NewID(entry.t)
  entries[#entries + 1] = entry
  ns.Companion.Track("ledger", entry, ns.Account.MyKey())
  ns.Events.Fire("LedgerChanged")
end

-- The letters already counted: seen[key] = { { t = arrival, n = how many letters } }. A letter is
-- known by what it says and when it came, to the second (GetInboxHeaderInfo's days left). Two
-- letters that say the same thing and came at the same time are two letters: they count up to how
-- many the inbox has now (present), so reading the inbox again never counts one twice, and taking a
-- letter out never makes the next one look counted.
local function Slots(key)
  local seen = Store().seen
  local slots = seen[key]
  if type(slots) == "number" then
    slots = { { t = slots, n = 1 } } -- saved before 05/11/2026: one letter at that time
    seen[key] = slots
  elseif type(slots) ~= "table" then
    slots = {}
    seen[key] = slots
  end
  return slots
end

-- Returns true when this letter was already counted (and counts it when it was not).
local function SeenBefore(key, when, present)
  local slots = Slots(key)
  local slot
  for _, s in ipairs(slots) do
    if math.abs((s.t or 0) - when) <= SAME_TIME then
      slot = s
      break
    end
  end
  if not slot then
    slot = { t = when, n = 0 }
    slots[#slots + 1] = slot
  end
  if (slot.n or 0) >= math.max(present or 1, 1) then
    return true
  end
  slot.n = (slot.n or 0) + 1
  return false
end
Ledger.SeenBefore = SeenBefore

-- The deposit lost with one returned auction (expired or cancelled): the share of its post. The
-- post is found by itemID (a stack's letter says "Rough Stone (13)", not the item's name), else by
-- name. Gear posts one auction per copy, so a post of 5 pouches at 5s lost 1s per pouch, not 5s.
local function LastDeposit(name, itemID, quantity)
  local entries = Store().entries
  for i = #entries, 1, -1 do
    local e = entries[i]
    if e.k == "posted" and ((itemID and e.id == itemID) or (not itemID and e.n == name)) then
      local posted = math.max(e.q or 1, 1)
      local share = math.floor((e.d or 0) * math.min(quantity or posted, posted) / posted + 0.5)
      return share, e.id
    end
  end
  return 0, nil
end
Ledger.LastDeposit = LastDeposit

-- The deposit of one unit at your most recent post of this item (by itemID), or nil.
function Ledger.LastDepositEach(itemID)
  local entries = Store().entries
  for i = #entries, 1, -1 do
    local e = entries[i]
    if e.k == "posted" and e.id == itemID and (e.q or 0) > 0 then
      return (e.d or 0) / e.q
    end
  end
  return nil
end

local function SubjectPattern(globalFormat)
  if type(globalFormat) ~= "string" then
    return nil
  end
  local escaped = globalFormat:gsub("([%(%)%.%%%+%-%*%?%[%]%^%$])", "%%%1")
  return "^" .. escaped:gsub("%%%%s", "(.+)") .. "$"
end

Ledger.SubjectPattern = SubjectPattern

Ledger.AH_CUT = 0.05

-- The price on an auction invoice. WoW: Forever puts a commodity's price in the bid and 0 (or the
-- quantity) in the buyout, an item's in both: the bigger one is the price.
function Ledger.InvoicePrice(bid, buyout)
  local Plain = ns.Compat.Plain
  return math.max(tonumber(Plain(bid)) or 0, tonumber(Plain(buyout)) or 0)
end

-- What one letter says, with its arrival as this reading sees it (Ledger.ParseMail settles it).
local function Parse(index, now)
  local Plain = ns.Compat.Plain
  local _, _, _, subject, money, _, daysLeft, _, _, _, _, _, _, firstQuantity, firstLink = GetInboxHeaderInfo(index)
  subject, money, daysLeft = Plain(subject), Plain(money) or 0, tonumber(Plain(daysLeft)) or AH_MAIL_DAYS
  firstQuantity, firstLink = tonumber(Plain(firstQuantity)), Plain(firstLink)
  local mail = { received = now - math.floor((AH_MAIL_DAYS - daysLeft) * 86400), money = money,
    firstQuantity = firstQuantity, firstLink = firstLink, daysLeft = daysLeft }

  local invoiceType, itemName, playerName, bid, buyout, deposit, consignment, count
  if GetInboxInvoiceInfo then
    local moneyDelay, etaHour, etaMin -- luacheck: ignore
    invoiceType, itemName, playerName, bid, buyout, deposit, consignment, moneyDelay, etaHour, etaMin, count =
      GetInboxInvoiceInfo(index)
    invoiceType, itemName, playerName = Plain(invoiceType), Plain(itemName), Plain(playerName)
  end
  count = tonumber(Plain(count)) or 1
  mail.invoiceType, mail.itemName, mail.playerName, mail.count = invoiceType, itemName, playerName, count

  if invoiceType == "seller" or invoiceType == "seller_temp_invoice" then
    local gross = Ledger.InvoicePrice(bid, buyout)
    local cut = tonumber(Plain(consignment)) or 0
    -- The auction house keeps 5%: a price under 10x its cut cannot be the price (a commodity's
    -- invoice had 0 as the buyout). The cut tells the price then.
    -- The neutral auction house keeps 15% (Compat.AH_CUT_NEUTRAL): there the price is 6.7x the cut.
    -- That is a real price, and the sale belongs to the neutral market (before, it was "fixed" to
    -- 20x the cut, three times too much, and saved in the faction's market).
    if cut > 0 and gross < cut * 10 then
      if gross >= cut * 5 then
        mail.neutral = true
      else
        gross = math.floor(cut / Ledger.AH_CUT + 0.5)
      end
    end
    mail.kind, mail.gross, mail.cut, mail.deposit = "sold", gross, cut, tonumber(Plain(deposit)) or 0
    mail.key = "S|" .. tostring(itemName) .. "|" .. gross .. "|" .. count
    return mail
  elseif invoiceType == "buyer" then
    mail.kind, mail.paid = "bought", Ledger.InvoicePrice(bid, buyout)
    mail.key = "B|" .. tostring(itemName) .. "|" .. mail.paid .. "|" .. count
    return mail
  end
  if not subject then
    return nil
  end
  local expired = SubjectPattern(AUCTION_EXPIRED_MAIL_SUBJECT)
  local cancelled = SubjectPattern(AUCTION_REMOVED_MAIL_SUBJECT)
  local name = expired and subject:match(expired)
  local kind = "expired"
  if not name and cancelled then
    name = subject:match(cancelled)
    kind = "cancelled"
  end
  if not name then
    return nil
  end
  mail.kind, mail.name = kind, name
  mail.key = kind:sub(1, 1) .. "|" .. name .. "|" .. tostring(money)
  return mail
end

-- When each letter came, fixed the first time it is seen: arrivals[what it says and its days left].
-- A letter's arrival is "now minus its age", and its age comes from its days left. The game does
-- not count the days left down while the letters are not read from the server again (the mailbox
-- left open): the same letter read 8 seconds later says the same days left, so it looked 8 seconds
-- newer, a new letter, and was counted again (12/11/2026: 159 of the owner's sales twice, 19g of
-- income that never was). The same words with the same days left are the same reading of the same
-- letter: it keeps the arrival it had. Read from the server again, its days left changed and "now
-- minus its age" is right again. Kept for this session only.
local arrivals = {}

-- What one letter says: { kind, key, received, ... } (nil for a letter that is not the auction
-- house's). The key tells letters apart by what they say; received is when it came.
function Ledger.ParseMail(index, now)
  local mail = Parse(index, now or time())
  if mail then
    local id = mail.key .. "|" .. string.format("%.9f", mail.daysLeft)
    local known = arrivals[id]
    if known then
      mail.received = known
    else
      arrivals[id] = mail.received
    end
  end
  return mail
end

-- How many letters of the inbox say the same thing and came at the same time as this one.
local function Present(key, when, now, letters)
  if not letters then
    letters = {}
    local count = GetInboxNumItems and ns.Compat.Plain(GetInboxNumItems()) or 0
    for i = 1, count do
      local ok, mail = pcall(Ledger.ParseMail, i, now)
      letters[#letters + 1] = ok and mail or false
    end
  end
  local present = 0
  for _, mail in ipairs(letters) do
    if mail and mail.key == key and math.abs(mail.received - when) <= SAME_TIME then
      present = present + 1
    end
  end
  return math.max(present, 1)
end

-- Reads one mail. letters: the whole inbox read once (Ledger.ScanInbox), else it is read here.
-- Exposed for tests.
function Ledger.ReadMail(index, now, letters)
  now = now or time()
  local mail = Ledger.ParseMail(index, now)
  if not mail then
    return nil
  end
  local received, key = mail.received, mail.key
  local itemName, playerName, count = mail.itemName, mail.playerName, mail.count
  local invoiceType = mail.invoiceType
  local firstQuantity, firstLink = mail.firstQuantity, mail.firstLink

  if mail.kind == "sold" then
    local gross, cut, dep = mail.gross, mail.cut, mail.deposit
    if itemName and not SeenBefore(key, received, Present(key, received, now, letters)) then
      Ledger.Add("sold", itemName, nil, count, gross - cut, dep, received, playerName)
      -- A sale for sure: its real price goes into the market value.
      ns.DB.AddSale(ns.Search.IDByName(itemName), gross / math.max(count, 1), count, received,
        mail.neutral and ns.Compat.GetMarketKey("Neutral") or nil)
      ns.Activity.Add("sold", { item = itemName, amount = gross - cut, t = received })
      if ns.SniperBook and invoiceType == "seller" then
        ns.SniperBook.OnSold(itemName, count, gross - cut, received)
      end
      if ns.DisenchantLog and invoiceType == "seller" then
        ns.DisenchantLog.OnSold(itemName, count, gross - cut)
      end
    end
    return "sold"
  elseif mail.kind == "bought" then
    local paid = mail.paid
    if itemName and not SeenBefore(key, received, Present(key, received, now, letters)) then
      Ledger.Add("bought", itemName, nil, count, paid, 0, received)
      -- 1 copper or less each is never a market price (a broken invoice): not a sale.
      if paid > count then
        ns.DB.AddSale(ns.Search.IDByName(itemName), paid / math.max(count, 1), count, received)
      end
      ns.Activity.Add("bought", { item = itemName, amount = paid, t = received })
    end
    return "bought"
  end

  local name, kind = mail.name, mail.kind
  if name then
    if not SeenBefore(key, received, Present(key, received, now, letters)) then
      local linkID = firstLink and tonumber(firstLink:match("item:(%d+)"))
      local lost, itemID = LastDeposit(name, linkID, firstQuantity or 1)
      itemID = linkID or itemID
      Ledger.Add(kind, name, itemID, firstQuantity or 1, 0, lost, received)
      -- Your auction left the auction house, unsold: the scans' drop for it is no sale.
      ns.DB.AddOwnRemoval(itemID, firstQuantity or 1, received)
      ns.Activity.Add(kind, { item = name, itemID = itemID, t = received })
      if kind == "expired" then
        Ledger.AddRepost(itemID, name, firstQuantity or 1, received)
      end
      ns.Events.Fire("ItemReturned", name, itemID)
    end
    return kind
  end
  return nil
end

---------------------------------------------------------------- repost suggestions

local REPOST_DAYS = 3

-- An expired item came back: suggest posting it again, same quantity, at the best price.
function Ledger.AddRepost(itemID, name, quantity, when)
  local list = ns.Account.Me().repost
  for _, entry in ipairs(list) do
    if (itemID and entry.itemID == itemID) or entry.name == name then
      entry.qty = (entry.qty or 0) + (quantity or 1)
      entry.t = when or time()
      return
    end
  end
  list[#list + 1] = { itemID = itemID, name = name, qty = quantity or 1, t = when or time() }
end

function Ledger.GetReposts()
  local list = ns.Account.Me().repost
  local cutoff = time() - REPOST_DAYS * 86400
  for i = #list, 1, -1 do
    if (list[i].t or 0) < cutoff then
      table.remove(list, i)
    end
  end
  return list
end

function Ledger.ClearReposts()
  local list = ns.Account.Me().repost
  for i = #list, 1, -1 do
    list[i] = nil
  end
end

function Ledger.ScanInbox()
  if not GetInboxNumItems then
    return 0
  end
  local count = ns.Compat.Plain(GetInboxNumItems()) or 0
  local found = 0
  -- The inbox is read once: each letter then knows how many others say the same thing.
  local now = time()
  local letters = {}
  for index = 1, count do
    local ok, mail = pcall(Ledger.ParseMail, index, now)
    letters[index] = ok and mail or false
  end
  for index = 1, count do
    local ok, kind = pcall(Ledger.ReadMail, index, now, letters)
    if ok and kind then
      found = found + 1
    end
  end
  return found
end

-- Sums for the last `days` days.
function Ledger.Summary(days)
  local cutoff = time() - (days or 7) * 86400
  local s = { income = 0, spent = 0, lost = 0, sold = 0, bought = 0, expired = 0, posted = 0 }
  for _, e in ipairs(Store().entries) do
    if e.t >= cutoff then
      if e.k == "sold" then
        s.income = s.income + e.g
        s.sold = s.sold + 1
      elseif e.k == "bought" then
        s.spent = s.spent + e.g
        s.bought = s.bought + 1
      elseif e.k == "expired" or e.k == "cancelled" then
        s.lost = s.lost + (e.d or 0)
        s.expired = s.expired + 1
      elseif e.k == "posted" then
        s.posted = s.posted + 1
      end
    end
  end
  s.net = s.income - s.spent - s.lost
  return s
end

-- Items that earned the most in the last `days` days.
function Ledger.TopItems(limit, days)
  local cutoff = time() - (days or 30) * 86400
  local byName = {}
  for _, e in ipairs(Store().entries) do
    if e.k == "sold" and e.t >= cutoff then
      byName[e.n] = (byName[e.n] or 0) + e.g
    end
  end
  local list = {}
  for name, gold in pairs(byName) do
    list[#list + 1] = { name = name, gold = gold }
  end
  table.sort(list, function(a, b)
    return a.gold > b.gold
  end)
  for i = #list, (limit or 10) + 1, -1 do
    list[i] = nil
  end
  return list
end

-- Items you keep listing that never sell (3+ expired, 0 sold in 14 days).
function Ledger.DeadStock()
  local cutoff = time() - 14 * 86400
  local stats = {}
  for _, e in ipairs(Store().entries) do
    if e.t >= cutoff and (e.k == "sold" or e.k == "expired") then
      local s = stats[e.n] or { sold = 0, expired = 0, id = e.id }
      stats[e.n] = s
      s[e.k] = s[e.k] + 1
      s.id = s.id or e.id
    end
  end
  local list = {}
  for name, s in pairs(stats) do
    if s.expired >= 3 and s.sold == 0 then
      list[#list + 1] = { name = name, expired = s.expired, itemID = s.id }
    end
  end
  table.sort(list, function(a, b)
    return a.expired > b.expired
  end)
  return list
end

-- Keeps the last 30 days of every character's ledger. The letters already counted are kept one
-- day more: an auction letter lasts 30 days and must never count twice.
function Ledger.Prune()
  local cutoff = time() - KeepSeconds()
  local seenCutoff = cutoff - 86400
  for _, record in ipairs(ns.Account.All()) do
    local store = record.ledger
    if type(store) == "table" then
      local kept = {}
      for _, e in ipairs(store.entries or {}) do
        if (e.t or 0) >= cutoff then
          kept[#kept + 1] = e
        end
      end
      store.entries = kept
      for key, slots in pairs(store.seen or {}) do
        if type(slots) == "number" then
          if slots < seenCutoff then
            store.seen[key] = nil
          end
        elseif type(slots) == "table" then
          for i = #slots, 1, -1 do
            if (slots[i].t or 0) < seenCutoff then
              table.remove(slots, i)
            end
          end
          if #slots == 0 then
            store.seen[key] = nil
          end
        end
      end
    end
  end
end

ns.Events.On("Enabled", function()
  Ledger.Prune()
end)

ns.Events.OnGame("MAIL_INBOX_UPDATE", function()
  if ns.enabled then
    Ledger.ScanInbox()
  end
end)
