-- AuctionDetonator: what every character of the account owns.
--   bags   : backpack, bags and reagent bag (saved every time they change)
--   bank   : the character bank tabs (saved when the bank is open)
--   account: the account bank tabs, shared by all characters (saved when open)
--   guild  : the guild bank, per guild (saved when open; can be turned off)
--   auction: what is on the auction house (from the auction snapshot)
--   mail   : what waits in each character's mailbox (record.mail.items, read by Data/Mailbox.lua; the
--            COD letters are left out there: not yours until you pay)
-- The tooltip of any item shows how many each character has.
-- Bound items (soulbound, or bind-on-equip already equipped) are counted too (crafting needs them),
-- and also kept apart (bagsBound, bankBound, accountBank.bound): they cannot be sold, so no value
-- counts them (Worth here, the Companion's inventory).
local _, ns = ...

local Inventory = {}
ns.Inventory = Inventory

local L = ns.L
local Plain = ns.Compat.Plain

local GUILD_SLOTS = 98

local bankOpen, guildBankOpen = false, false

local function Me()
  local me = ns.Account.Me()
  me.inventory = me.inventory or { bags = {}, bank = {} }
  me.inventory.bags = me.inventory.bags or {}
  me.inventory.bank = me.inventory.bank or {}
  return me
end

local function Store()
  local store = ns.Account.Store()
  store.accountBank = store.accountBank or {}
  store.guilds = store.guilds or {}
  return store
end

local function CountContainer(bag, into, bound)
  if not (C_Container and C_Container.GetContainerNumSlots) then
    return
  end
  local slots = Plain(C_Container.GetContainerNumSlots(bag)) or 0
  for slot = 1, slots do
    local info = C_Container.GetContainerItemInfo(bag, slot)
    local itemID = info and Plain(info.itemID)
    if itemID then
      local count = Plain(info.stackCount) or 1
      into[itemID] = (into[itemID] or 0) + count
      if bound and Plain(info.isBound) == true then
        bound[itemID] = (bound[itemID] or 0) + count
      end
    end
  end
end

-- How many of an item can be sold: the count minus the bound ones.
function Inventory.Sellable(count, bound, itemID)
  return math.max(0, (count or 0) - (bound and bound[itemID] or 0))
end

function Inventory.ScanBags()
  if not ns.enabled then
    return
  end
  local counts, bound = {}, {}
  for _, bag in ipairs(ns.Bags.CarriedIDs()) do
    CountContainer(bag, counts, bound)
  end
  local me = Me()
  me.inventory.bags = counts
  me.inventory.bagsBound = bound
  me.inventory.bagsAt = time()
end

function Inventory.ScanBank()
  if not (ns.enabled and bankOpen) then
    return
  end
  local mine, account, mineBound, accountBound = {}, {}, {}, {}
  local charBank, accountBank = ns.Bags.BankIDs()
  for _, bag in ipairs(charBank) do
    CountContainer(bag, mine, mineBound)
  end
  for _, bag in ipairs(accountBank) do
    CountContainer(bag, account, accountBound)
  end
  local me = Me()
  me.inventory.bank = mine
  me.inventory.bankBound = mineBound
  me.inventory.bankAt = time()
  if next(account) then
    Store().accountBank = { items = account, bound = accountBound, at = time() }
  end
end

local function GuildName()
  local name = GetGuildInfo and Plain(GetGuildInfo("player"))
  return name
end

local queried = {}

function Inventory.ScanGuildBank()
  if not (ns.enabled and guildBankOpen and ns.Config.Get("trackGuildBank")) then
    return
  end
  local guild = GuildName()
  if not guild or not GetNumGuildBankTabs then
    return
  end
  local record = Store().guilds[guild] or { tabs = {} }
  Store().guilds[guild] = record
  local tabs = Plain(GetNumGuildBankTabs()) or 0
  for tab = 1, tabs do
    local items, any = {}, false
    for slot = 1, GUILD_SLOTS do
      local link = Plain(GetGuildBankItemLink(tab, slot))
      local itemID = link and tonumber(link:match("item:(%d+)"))
      if itemID then
        local _, count = GetGuildBankItemInfo(tab, slot)
        items[itemID] = (items[itemID] or 0) + (tonumber(Plain(count)) or 1)
        any = true
      end
    end
    if any or queried[tab] then
      record.tabs[tab] = items
    end
  end
  record.at = time()
end

-- The game only sends the tab you look at: ask for every tab, one at a time.
local function QueryAllGuildTabs()
  if not (QueryGuildBankTab and GetNumGuildBankTabs and C_Timer) then
    return
  end
  local tabs = Plain(GetNumGuildBankTabs()) or 0
  for tab = 1, tabs do
    C_Timer.After(tab * 0.6, function()
      if guildBankOpen then
        queried[tab] = true
        QueryGuildBankTab(tab)
      end
    end)
  end
end

function Inventory.ForgetGuildBank()
  Store().guilds = {}
end

---------------------------------------------------------------- counts

-- What waits in a character's mailbox at its last look: { [itemID] = count } (nothing when never read).
local function MailItems(record)
  local mail = record and record.mail
  return type(mail) == "table" and type(mail.items) == "table" and mail.items or {}
end

-- What a character has on the auction house: { [itemID] = units } (the auction snapshot).
local function AuctionItems(record)
  local items = {}
  for _, auction in ipairs(record and record.owned and record.owned.auctions or {}) do
    if auction.itemID and not auction.ended then
      items[auction.itemID] = (items[auction.itemID] or 0) + (auction.qty or 0)
    end
  end
  return items
end

-- The units of one item a character has on the auction house (as AuctionItems, without its table:
-- this runs per tooltip and per queue line).
local function AuctionCount(record, itemID)
  local count = 0
  for _, auction in ipairs(record and record.owned and record.owned.auctions or {}) do
    if auction.itemID == itemID and not auction.ended then
      count = count + (auction.qty or 0)
    end
  end
  return count
end

-- { total, chars = { {record, bags, bank, auction, mail} }, account = n, guilds = { {name, count} } }
function Inventory.Counts(itemID)
  local result = { total = 0, chars = {}, guilds = {}, account = 0 }
  for _, record in ipairs(ns.Account.All()) do
    local inv = record.inventory or {}
    local bags = inv.bags and inv.bags[itemID] or 0
    local bank = inv.bank and inv.bank[itemID] or 0
    local auction = AuctionCount(record, itemID)
    local mail = tonumber(MailItems(record)[itemID]) or 0
    local sum = bags + bank + auction + mail
    if sum > 0 then
      result.chars[#result.chars + 1] = { record = record, bags = bags, bank = bank, auction = auction, mail = mail,
        total = sum }
      result.total = result.total + sum
    end
  end
  local account = Store().accountBank.items
  result.account = account and account[itemID] or 0
  result.total = result.total + result.account
  if ns.Config.Get("trackGuildBank") then
    for name, guild in pairs(Store().guilds) do
      local count = 0
      for _, tab in pairs(guild.tabs or {}) do
        count = count + (tab[itemID] or 0)
      end
      if count > 0 then
        result.guilds[#result.guilds + 1] = { name = name, count = count }
        result.total = result.total + count
      end
    end
  end
  table.sort(result.chars, function(a, b)
    return a.total > b.total
  end)
  return result
end

-- For crafting: what THIS character can use, and what the others have apart.
--   mine   : bags + bank of this character + the account bank + what waits in its mailbox (once:
--            Mailbox.Incoming, never the mail part of Inventory.Counts too)
--   alts   : { { record, key, name, count, bankSeen } } characters you can mail (same faction and
--            ruleset), bags + bank, most first; bankSeen = false when that alt never opened its bank
--   guild  : the guild banks (0 when trackGuildBank is off; only with wantGuild: it walks everything)
--   unseen : how many of those alts never opened their bank (their count may be short)
function Inventory.Split(itemID, wantGuild)
  local me = ns.Account.Me()
  local inv = me.inventory or {}
  local account = Store().accountBank.items
  local mail = ns.Mailbox and ns.Mailbox.Incoming and ns.Mailbox.Incoming(itemID) or 0
  local mine = ((inv.bags or {})[itemID] or 0) + ((inv.bank or {})[itemID] or 0)
    + (account and account[itemID] or 0) + (tonumber(mail) or 0)
  local alts, unseen = {}, 0
  for _, record in ipairs(ns.Account.All()) do
    if ns.Routes and ns.Routes.CanMail(record) then
      local other = record.inventory or {}
      local bankSeen = other.bankAt ~= nil or (other.bank ~= nil and next(other.bank) ~= nil)
      if not bankSeen then
        unseen = unseen + 1
      end
      local count = ((other.bags or {})[itemID] or 0) + ((other.bank or {})[itemID] or 0)
      if count > 0 then
        alts[#alts + 1] = { record = record, key = record.key, name = record.name, count = count, bankSeen = bankSeen }
      end
    end
  end
  table.sort(alts, function(a, b)
    return a.count > b.count
  end)
  local guild = 0
  if wantGuild and ns.Config.Get("trackGuildBank") then
    for _, row in ipairs(Inventory.Counts(itemID).guilds) do
      guild = guild + row.count
    end
  end
  return mine, alts, guild, unseen
end

-- The alts' units and the first two names, for a shopping line: total, { names }.
-- alts: from Inventory.Split when the caller has it already.
function Inventory.OnAlts(itemID, alts)
  if not alts then
    alts = select(2, Inventory.Split(itemID))
  end
  local total, names = 0, {}
  for i, alt in ipairs(alts) do
    total = total + alt.count
    if i <= 2 then
      names[#names + 1] = alt.name
    end
  end
  return total, names
end

-- "alts: 46 (Altinha)" in grey for a shopping line; "" when no alt has it.
function Inventory.AltsNote(itemID)
  local total, names = Inventory.OnAlts(itemID)
  if total <= 0 then
    return ""
  end
  return "|cff9d9d9d" .. string.format(L["INV_ON_ALTS"], total, table.concat(names, ", ")) .. "|r"
end

-- Tooltip lines: { {left, right}, ... }
function Inventory.TooltipLines(itemID, maxChars)
  maxChars = maxChars or 6
  local counts = Inventory.Counts(itemID)
  if counts.total == 0 then
    return {}
  end
  local lines = { { L["INV_TOTAL"], tostring(counts.total) } }
  for i, row in ipairs(counts.chars) do
    if i > maxChars then
      break
    end
    local parts = {}
    if row.bags > 0 then
      parts[#parts + 1] = string.format(L["INV_BAGS"], row.bags)
    end
    if row.bank > 0 then
      parts[#parts + 1] = string.format(L["INV_BANK"], row.bank)
    end
    if row.auction > 0 then
      parts[#parts + 1] = string.format(L["INV_AUCTION"], row.auction)
    end
    if row.mail > 0 then
      parts[#parts + 1] = string.format(L["INV_MAIL"], row.mail)
    end
    lines[#lines + 1] = { "  " .. ns.Account.ClassColor(row.record) .. (row.record.name or "?") .. "|r",
      table.concat(parts, ", ") }
  end
  if counts.account > 0 then
    lines[#lines + 1] = { "  " .. L["INV_ACCOUNT_BANK"], tostring(counts.account) }
  end
  for _, guild in ipairs(counts.guilds) do
    lines[#lines + 1] = { "  <" .. guild.name .. ">", tostring(guild.count) }
  end
  return lines
end

---------------------------------------------------------------- one place, and a search (the Goblin Inventory)
-- Only what was saved: nothing here opens a bag, the bank or the mailbox.

Inventory.PLACES = { "bags", "bank", "account", "mail", "auctions" }

-- The game has an account bank (WoW: Forever), or one was saved.
function Inventory.HasAccountBank()
  local _, account = ns.Bags.BankIDs()
  return #account > 0 or next(Store().accountBank.items or {}) ~= nil
end

-- What one place of a character holds: { [itemID] = { count, bound } }. The account bank is the same
-- for every character.
function Inventory.Place(record, place)
  local out = {}
  local function Add(items, bound)
    for itemID, count in pairs(items or {}) do
      count = tonumber(count) or 0
      if count > 0 then
        local row = out[itemID] or { count = 0, bound = 0 }
        row.count = row.count + count
        row.bound = row.bound + math.min(count, tonumber(bound and bound[itemID]) or 0)
        out[itemID] = row
      end
    end
  end
  local inv = record and record.inventory or {}
  if place == "bags" then
    Add(inv.bags, inv.bagsBound)
  elseif place == "bank" then
    Add(inv.bank, inv.bankBound)
  elseif place == "account" then
    local bank = Store().accountBank
    Add(bank.items, bank.bound)
  elseif place == "mail" then
    Add(MailItems(record))
  elseif place == "auctions" then
    Add(AuctionItems(record))
  end
  return out
end

-- The place was read at least once for this character (the bank, the account bank and the mailbox
-- are read only when open in the game).
function Inventory.PlaceSeen(record, place)
  local inv = record and record.inventory or {}
  if place == "bank" then
    return inv.bankAt ~= nil or next(inv.bank or {}) ~= nil
  elseif place == "account" then
    return Store().accountBank.at ~= nil or next(Store().accountBank.items or {}) ~= nil
  elseif place == "mail" then
    return type(record and record.mail) == "table"
  end
  return true
end

-- Every place of these characters (and the account bank) that holds an item whose name has `text`:
-- { { itemID, name, count, bound, record (nil: the account bank), place } }, one row per place.
function Inventory.Find(text, records)
  local needle = type(text) == "string" and string.lower((text:gsub("^%s+", ""):gsub("%s+$", ""))) or ""
  local out = {}
  if needle == "" then
    return out
  end
  local names = {}
  local function Match(itemID)
    if names[itemID] == nil then
      local name = ns.Search and ns.Search.NameOf(itemID)
      names[itemID] = type(name) == "string" and string.find(string.lower(name), needle, 1, true) ~= nil and name
        or false
    end
    return names[itemID]
  end
  local function Walk(record, place)
    for itemID, row in pairs(Inventory.Place(record, place)) do
      local name = Match(itemID)
      if name then
        out[#out + 1] = { itemID = itemID, name = name, count = row.count, bound = row.bound, record = record,
          place = place }
      end
    end
  end
  for _, record in ipairs(records or ns.Account.All()) do
    for _, place in ipairs(Inventory.PLACES) do
      if place ~= "account" then
        Walk(record, place)
      end
    end
  end
  Walk(nil, "account")
  table.sort(out, function(a, b)
    if a.name ~= b.name then
      return a.name < b.name
    end
    return a.count > b.count
  end)
  return out
end

---------------------------------------------------------------- events

ns.Events.OnGame("BAG_UPDATE_DELAYED", function()
  Inventory.ScanBags()
  Inventory.ScanBank()
end)
ns.Events.OnGame("BANKFRAME_OPENED", function()
  bankOpen = true
  Inventory.ScanBank()
end)
ns.Events.OnGame("BANKFRAME_CLOSED", function()
  bankOpen = false
end)
ns.Events.OnGame("PLAYERBANKSLOTS_CHANGED", function()
  Inventory.ScanBank()
end)
ns.Events.OnGame("GUILDBANKFRAME_OPENED", function()
  guildBankOpen = true
  queried = {}
  QueryAllGuildTabs()
end)
ns.Events.OnGame("GUILDBANKFRAME_CLOSED", function()
  guildBankOpen = false
end)
ns.Events.OnGame("GUILDBANKBAGSLOTS_CHANGED", function()
  Inventory.ScanGuildBank()
end)
ns.Events.On("Enabled", function()
  Inventory.ScanBags()
end)
