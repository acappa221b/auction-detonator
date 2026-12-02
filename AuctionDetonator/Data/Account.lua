-- AuctionDetonator: data for every character of this WoW account, in one place.
-- The ledger, the money history, the auction snapshot and the repost list of each character
-- live here, so any character can see what happens on the alts.
--
-- AUCTIONDETONATOR_ACCOUNT = {
--   version = 1,
--   forgotten = { [charKey] = time }, -- characters you removed (Account.Forget)
--   chars = { [charKey] = { name, class, faction, ruleset, lastSeen,
--             ledger = { entries, seen }, recipes, returning,
--             owned = { auctions }, finance = { days, money }, repost = { ... } } },
--   activity = { entries = { ... } },
-- }
local _, ns = ...

local Account = {}
ns.Account = Account

local Plain = ns.Compat.Plain
local me

local function Store()
  AUCTIONDETONATOR_ACCOUNT = AUCTIONDETONATOR_ACCOUNT or {}
  local store = AUCTIONDETONATOR_ACCOUNT
  store.version = store.version or 1
  store.chars = store.chars or {}
  store.activity = store.activity or { entries = {} }
  return store
end
Account.Store = Store

local function CharKey()
  local guid = UnitGUID and Plain(UnitGUID("player"))
  if guid and guid ~= "" then
    return guid
  end
  return (Plain(UnitName("player")) or "?") .. "-" .. ns.Compat.GetRuleset()
end

local function Fill(record)
  record.ledger = record.ledger or {}
  record.ledger.entries = record.ledger.entries or {}
  record.ledger.seen = record.ledger.seen or {}
  record.recipes = record.recipes or {}
  record.returning = record.returning or {}
  record.owned = record.owned or { auctions = {} }
  record.owned.auctions = record.owned.auctions or {}
  record.finance = record.finance or { days = {} }
  record.finance.days = record.finance.days or {}
  record.repost = record.repost or {}
  return record
end

-- Moves the old per-character ledger (before version 0.3) into the account store.
local function MigrateOldLedger(record)
  local old = AUCTIONDETONATOR_LEDGER
  if type(old) ~= "table" or old.migrated then
    return
  end
  for _, entry in ipairs(old.entries or {}) do
    record.ledger.entries[#record.ledger.entries + 1] = entry
  end
  for key, when in pairs(old.seen or {}) do
    record.ledger.seen[key] = when
  end
  for recipeID, recipe in pairs(old.recipes or {}) do
    record.recipes[recipeID] = recipe
  end
  for itemID, when in pairs(old.returning or {}) do
    record.returning[itemID] = when
  end
  AUCTIONDETONATOR_LEDGER = { migrated = true }
end

-- The record of the character you are playing.
function Account.Me()
  if me then
    return me
  end
  local store = Store()
  local key = CharKey()
  -- Playing a character you forgot brings it back (it was not deleted after all).
  if type(store.forgotten) == "table" then
    store.forgotten[key] = nil
  end
  local record = Fill(store.chars[key] or {})
  store.chars[key] = record
  record.key = key
  local first, second = UnitName("player")
  record.name = Plain(first) or record.name or "?"
  record.realm = (GetNormalizedRealmName and Plain(GetNormalizedRealmName())) or record.realm
  -- WoW: Forever: characters have a surname, and UnitName gives it as the second value.
  if Account.SurnameSeparator() then
    local surname = Plain(second)
    if type(surname) == "string" and surname ~= "" then
      record.surname = surname
    end
  end
  local _, class = UnitClass("player")
  record.class = Plain(class) or record.class
  record.faction = ns.Compat.GetFaction()
  record.ruleset = ns.Compat.GetRuleset()
  -- The character's auction house market: the Companion fetches its community prices, even before
  -- the first scan.
  record.market = ns.Compat.GetMarketKey(record.faction)
  record.lastSeen = time()
  MigrateOldLedger(record)
  me = record
  return me
end

function Account.MyKey()
  return Account.Me().key
end

-- Every character: { {key, record}, ... } sorted by name.
function Account.All()
  local list = {}
  for key, record in pairs(Store().chars) do
    Fill(record)
    record.key = key
    list[#list + 1] = record
  end
  table.sort(list, function(a, b)
    return (a.name or "") < (b.name or "")
  end)
  return list
end

function Account.Get(key)
  local record = Store().chars[key]
  if record then
    return Fill(record)
  end
  return Account.GetContact(key)
end

---------------------------------------------------------------- characters you forget
-- A character deleted in the game stays in the addon until you forget it: /adeto forget <name>, or
-- "Remove" in the Companion (the data addon brings it, D.forget). forgotten[key] = when: the cloud
-- copy of another PC never brings it back (Data/Companion.lua). Logging in on it again brings it
-- back (Account.Me). 13/11/2026: a player deleted characters in the game, and the cloud copy put
-- them back in the addon's lists.

local function Forgotten()
  local store = Store()
  store.forgotten = type(store.forgotten) == "table" and store.forgotten or {}
  return store.forgotten
end
Account.Forgotten = Forgotten

-- Is this record of a forgotten character older than when it was forgotten (so it stays away)?
function Account.IsForgotten(key, record)
  local at = tonumber(Forgotten()[key])
  return at ~= nil and (tonumber(type(record) == "table" and record.lastSeen) or 0) <= at
end

-- Forgets a character (never the one you play). at: when (now when not given). Returns true when
-- the addon had it.
function Account.Forget(key, at)
  if type(key) ~= "string" or key == Account.MyKey() then
    return false
  end
  local store = Store()
  local record = store.chars[key]
  at = tonumber(at) or time()
  if record and (tonumber(record.lastSeen) or 0) > at then
    return false -- played after it was removed: it is no deleted character
  end
  local forgotten = Forgotten()
  forgotten[key] = math.max(tonumber(forgotten[key]) or 0, at)
  store.chars[key] = nil
  if record then
    ns.Events.Fire("CharacterForgotten", key)
  end
  return record ~= nil
end

-- Your other characters with this name ("Name" or "Name-Realm", any case).
function Account.FindByName(text)
  local wanted = string.lower(text or "")
  local found = {}
  for _, record in ipairs(Account.All()) do
    local name = string.lower(record.name or "")
    local full = name .. "-" .. string.lower(record.realm or "")
    if record.key ~= Account.MyKey() and (name == wanted or full == wanted) then
      found[#found + 1] = record
    end
  end
  return found
end

---------------------------------------------------------------- characters you add by hand
-- Characters of another WoW account (or anyone): the addon never logs in on them, so you add
-- the name yourself. They show in the Goblin Mail and in the mail form like your alts, with the
-- faction and ruleset of the character that added them. They are mail targets only: no gold,
-- bags or ledger (Account.All never lists them).
--   contacts = { ["manual:<name>"] = { name, faction, ruleset, manual = true, added } }

Account.CONTACT_MAX_LETTERS = 60

local function Contacts()
  local store = Store()
  store.contacts = store.contacts or {}
  return store.contacts
end

local function ContactKey(name)
  return "manual:" .. name:lower()
end

function Account.GetContact(key)
  local record = type(key) == "string" and Contacts()[key]
  if record then
    record.key = key
    record.manual = true
  end
  return record or nil
end

-- Every character you added, sorted by name.
function Account.Contacts()
  local list = {}
  for key in pairs(Contacts()) do
    list[#list + 1] = Account.GetContact(key)
  end
  table.sort(list, function(a, b)
    return (a.name or ""):lower() < (b.name or ""):lower()
  end)
  return list
end

-- Adds a character by name (the name as the mail's "To" box takes it). Returns the record, or
-- nil and why: "empty", "long", "mine" (one of your own characters), "exists".
function Account.AddContact(name)
  name = type(name) == "string" and name:gsub("^%s+", ""):gsub("%s+$", "") or ""
  name = name:gsub("%s%s+", " ")
  if name == "" or name == "?" then
    return nil, "empty"
  end
  if #name > Account.CONTACT_MAX_LETTERS or name:find("[%c\"\\|]") then
    return nil, "long"
  end
  local lower = name:lower()
  for _, record in ipairs(Account.All()) do
    local full = Account.MailName(record)
    if (record.name and record.name:lower() == lower) or (full and full:lower() == lower) then
      return nil, "mine"
    end
  end
  local key = ContactKey(name)
  if Contacts()[key] then
    return nil, "exists"
  end
  local mine = Account.Me()
  Contacts()[key] = { name = name, faction = mine.faction, ruleset = mine.ruleset, added = time and time() or 0 }
  return Account.GetContact(key)
end

-- Removes a character you added, and the items that always went to it.
function Account.RemoveContact(key)
  local contacts = Contacts()
  if not contacts[key] then
    return false
  end
  contacts[key] = nil
  local routes = Store().routes
  if type(routes) == "table" then
    for itemID, route in pairs(routes) do
      if type(route) == "table" and route.to == key then
        routes[itemID] = nil
      end
    end
  end
  return true
end

-- WoW: Forever names have a surname. The game joins name and surname with its own separator.
function Account.SurnameSeparator()
  local consts = Constants and Constants.CharacterNameSeparatorConsts
  local separator = consts and Plain(consts.CHARACTERNAME_SURNAME_SEPARATOR)
  return type(separator) == "string" and separator ~= "" and separator or nil
end

-- The name the mail needs. WoW: Forever: the full name (name + surname), as the game writes it.
-- Elsewhere: the name, plus "-Realm" when the alt lives on another realm.
-- Returns the name, and false when the surname is still unknown (log in on that alt once).
function Account.MailName(record)
  if not (record and record.name) then
    return nil
  end
  if record.manual then
    return record.name, true -- typed by you, as the mail takes it
  end
  local separator = Account.SurnameSeparator()
  if separator then
    if record.surname then
      return record.name .. separator .. record.surname, true
    end
    return record.name, false
  end
  local realm = record.realm
  local myRealm = Account.Me().realm
  if realm and realm ~= "" and realm ~= myRealm and not record.name:find("-", 1, true) then
    return record.name .. "-" .. realm, true
  end
  return record.name, true
end

function Account.ClassColor(record)
  local colors = RAID_CLASS_COLORS and record and record.class and RAID_CLASS_COLORS[record.class]
  if colors and colors.colorStr then
    return "|c" .. colors.colorStr
  end
  return "|cffffffff"
end

ns.Events.On("Enabled", function()
  Account.Me()
end)
