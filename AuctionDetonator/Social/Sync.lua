-- AuctionDetonator: guild price sync. /adeto sync sends the prices YOU scanned in the last 6 hours
-- to guild members who use the addon. Receivers merge them (newest value wins).
-- Message: S|<marketKey>|<id>,<price>,<seenAt>,<qty>;<id>,...   (max 255 bytes)
-- What comes in is someone else's data: the option guildSync turns it off, each sender has a
-- limit of messages per minute, and DB.Merge checks every row (it never becomes a buying limit:
-- Trade/ShoppingRun.lua).
--
-- Guild crafters (onda 3, 12/11/2026), only on demand: the Recipes view asks "who in my guild can
-- make it?" and members with the addon and the option on (Feature Toggle guildCrafters) answer.
--   Q|<recipe spell ID>                    one small question, never more than one every ASK_INTERVAL
--   A|<recipe spell ID>|<Name>,<Name>,...  the answer: the names of the characters of the account
--                                          (this faction and realm) that know it; only when one does
-- Nothing goes out at login or on a timer, nothing goes to the chat, and nothing is answered in
-- combat. Incoming answers are taken only for a question of ours a moment ago, every name is checked
-- (letters only: no color or texture code), and they are used for nothing but showing names. They
-- are kept 7 days per guild (AUCTIONDETONATOR_ACCOUNT.guildCrafters). Every message counts for the
-- same per-sender limit (Sync.Allow), and our own messages keep the 1.2 s pace.
local _, ns = ...

local Sync = {}
ns.Sync = Sync

local Plain = ns.Compat.Plain
local L = ns.L

Sync.PREFIX = "ADETO"
Sync.MAX_ITEMS = 400
Sync.SEND_INTERVAL = 1.2
Sync.MAX_AGE = 6 * 3600
Sync.RATE_MAX = 60     -- messages one sender may send per RATE_WINDOW (a full sync is about 50 a minute)
Sync.RATE_WINDOW = 60
local MAX_MESSAGE = 250

-- Guild crafters.
Sync.ASK_INTERVAL = 5          -- seconds between two questions of ours
Sync.ANSWER_MAX = 6            -- answers we send per RATE_WINDOW, whoever asks
Sync.ANSWER_WAIT = 120         -- seconds an answer to our question is taken
Sync.CRAFTERS_TTL = 7 * 86400  -- how long an answer is kept
Sync.MAX_NAMES = 10            -- names in one answer
Sync.MAX_SENDERS = 20          -- answers kept for one recipe
Sync.MAX_RECIPES = 500         -- recipes kept for one guild
local MAX_SPELL = 9999999
local OUTBOX_MAX = 4

local sending = false
local lastOut -- GetTime() of our last message on the channel (prices, questions, answers)

local function Now()
  return (GetTime and GetTime()) or time()
end

local function SendNow(message)
  lastOut = Now()
  C_ChatInfo.SendAddonMessage(Sync.PREFIX, message, "GUILD")
end

local function Register()
  if C_ChatInfo and C_ChatInfo.RegisterAddonMessagePrefix then
    C_ChatInfo.RegisterAddonMessagePrefix(Sync.PREFIX)
  end
end

-- Builds the messages to send. Exposed for tests.
function Sync.BuildMessages()
  local key = ns.Compat.GetMarketKey()
  local rows = {}
  ns.DB.ForEachRecent(Sync.MAX_AGE, function(itemID, record)
    if not record.i and #rows < Sync.MAX_ITEMS then
      rows[#rows + 1] = string.format("%d,%d,%d,%d", itemID, record.m, record.t, record.q or 0)
    end
  end)
  local header = "S|" .. key .. "|"
  local messages, current = {}, header
  for _, row in ipairs(rows) do
    local candidate = (current == header) and (current .. row) or (current .. ";" .. row)
    if #candidate > MAX_MESSAGE then
      messages[#messages + 1] = current
      current = header .. row
    else
      current = candidate
    end
  end
  if current ~= header then
    messages[#messages + 1] = current
  end
  return messages, #rows
end

-- Each sender's window: { start, count } (the messages since start).
local rate = {}

-- True when a message of this sender may be read now (and counts it). Exposed for tests.
function Sync.Allow(sender, now)
  now = now or (GetTime and GetTime()) or time()
  -- Forget senders that went quiet (the table never grows for good).
  for name, other in pairs(rate) do
    if now - other.start >= Sync.RATE_WINDOW then
      rate[name] = nil
    end
  end
  local entry = rate[sender]
  if not entry then
    entry = { start = now, count = 0 }
    rate[sender] = entry
  end
  entry.count = entry.count + 1
  return entry.count <= Sync.RATE_MAX
end

function Sync.Enabled()
  return ns.Config.Get("guildSync") ~= false
end

-- Returns how many prices were merged.
function Sync.Receive(text)
  if not Sync.Enabled() or type(text) ~= "string" then
    return 0
  end
  local key, body = text:match("^S|([^|]+)|(.+)$")
  if not key or key ~= ns.Compat.GetMarketKey() then
    return 0
  end
  local merged = 0
  for id, price, seenAt, qty in body:gmatch("(%d+),(%d+),(%d+),(%d+)") do
    if ns.DB.Merge(id, price, seenAt, qty, nil, "guild") then
      merged = merged + 1
    end
  end
  return merged
end

function Sync.Send()
  if sending then
    ns.Print(L["SYNC_BUSY"])
    return false
  end
  if not (IsInGuild and IsInGuild()) then
    ns.Print(L["SYNC_NO_GUILD"])
    return false
  end
  if not (C_ChatInfo and C_ChatInfo.SendAddonMessage) then
    return false
  end
  local messages, count = Sync.BuildMessages()
  if count == 0 then
    ns.Print(L["SYNC_NOTHING"])
    return false
  end
  sending = true
  ns.Print(L["SYNC_START"], count)
  local index = 0
  local function SendNext()
    index = index + 1
    local message = messages[index]
    if not message then
      sending = false
      ns.Print(L["SYNC_DONE"], count)
      return
    end
    SendNow(message)
    C_Timer.After(Sync.SEND_INTERVAL, SendNext)
  end
  SendNext()
  return true
end

---------------------------------------------------------------- guild crafters

function Sync.CraftersOn()
  return ns.Features.IsOn("guildCrafters")
end

-- Our questions and answers go out one every SEND_INTERVAL, after a price sync's own messages, and
-- never in combat (one waiting its turn then goes out after the fight).
local outbox, pumping = {}, false

local function Pump()
  if sending or (InCombatLockdown and InCombatLockdown()) then
    C_Timer.After(Sync.SEND_INTERVAL, Pump)
    return
  end
  local message = table.remove(outbox, 1)
  if not message then
    pumping = false
    return
  end
  SendNow(message)
  if outbox[1] then
    C_Timer.After(Sync.SEND_INTERVAL, Pump)
  else
    pumping = false
  end
end

local function Out(message)
  if not (C_ChatInfo and C_ChatInfo.SendAddonMessage and C_Timer and C_Timer.After) or #outbox >= OUTBOX_MAX then
    return false
  end
  outbox[#outbox + 1] = message
  if not pumping then
    pumping = true
    local wait = lastOut and (Sync.SEND_INTERVAL - (Now() - lastOut)) or 0
    if wait > 0 or sending then
      C_Timer.After(math.max(wait, 0), Pump)
    else
      Pump()
    end
  end
  return true
end

-- A recipe spell ID as text: digits only, 1 to MAX_SPELL.
local function SpellOf(text)
  if type(text) ~= "string" or #text > 7 or not text:find("^%d+$") then
    return nil
  end
  local id = tonumber(text)
  return id and id >= 1 and id <= MAX_SPELL and id or nil
end

-- Every byte past ASCII is part of a well formed UTF-8 letter: 2 to 4 bytes, no overlong form, no
-- surrogate, nothing past U+10FFFF and no control (U+0080 to U+009F).
local function GoodUTF8(text)
  local i, size = 1, #text
  while i <= size do
    local first = text:byte(i)
    local length = first < 0x80 and 1 or (first >= 0xC2 and first <= 0xDF) and 2
      or (first >= 0xE0 and first <= 0xEF) and 3 or (first >= 0xF0 and first <= 0xF4) and 4 or nil
    if not length or i + length - 1 > size then
      return false
    end
    for k = 1, length - 1 do
      local byte = text:byte(i + k)
      if byte < 0x80 or byte > 0xBF then
        return false
      end
    end
    local second = text:byte(i + 1) or 0
    if (first == 0xC2 and second <= 0x9F) or (first == 0xE0 and second < 0xA0) or (first == 0xED and second > 0x9F)
      or (first == 0xF0 and second < 0x90) or (first == 0xF4 and second > 0x8F) then
      return false
    end
    i = i + length
  end
  return true
end

-- A character's name as the game makes it: letters only (UTF-8 too), 2 to 48 bytes. Never a "|"
-- (a color or a texture code), a digit, a space, a separator or bytes that are not UTF-8.
local function ValidName(name)
  return type(name) == "string" and #name >= 2 and #name <= 48 and not name:find("[^%a\128-\255]")
    and GoodUTF8(name)
end
Sync.ValidName = ValidName

-- Drops the stamps older than age (the small tables of this session never grow for good).
local function Forget(stamps, age, now)
  for key, at in pairs(stamps) do
    if now - at > age then
      stamps[key] = nil
    end
  end
end

-- Keeps the max newest entries of a table (stamp(entry) = when).
local function Trim(entries, max, stamp)
  local count = 0
  for _ in pairs(entries) do
    count = count + 1
  end
  while count > max do
    local oldestKey, oldest
    for key, entry in pairs(entries) do
      local at = stamp(entry) or 0
      if not oldest or at < oldest then
        oldestKey, oldest = key, at
      end
    end
    entries[oldestKey] = nil
    count = count - 1
  end
end

-- The answers of this guild: AUCTIONDETONATOR_ACCOUNT.guildCrafters["<guild>@<realm>"][spellID]
-- [sender] = { t = time(), n = { names } }.
local function Cache()
  local store = ns.Account.Store()
  store.guildCrafters = type(store.guildCrafters) == "table" and store.guildCrafters or {}
  local guild = GetGuildInfo and Plain((GetGuildInfo("player")))
  local realm = GetNormalizedRealmName and Plain(GetNormalizedRealmName())
  local key = tostring(guild or "?") .. "@" .. tostring(realm or "?")
  local cache = store.guildCrafters[key]
  if type(cache) ~= "table" then
    cache = {}
    store.guildCrafters[key] = cache
  end
  return cache
end

-- What guild members answered about a recipe, the fresh answers only (older ones are dropped), the
-- newest first: { { names = { ... }, at = time(), from = the sender's name (no realm; "?" when it is
-- not a name) } }. The names are what that sender said: shown with it, never as facts.
function Sync.Crafters(spellID, now)
  now = now or time()
  local cache = Cache()
  local entry = cache[spellID]
  local list = {}
  if type(entry) ~= "table" then
    return list
  end
  for sender, answer in pairs(entry) do
    if type(answer) == "table" and type(answer.t) == "number" and type(answer.n) == "table"
      and now - answer.t <= Sync.CRAFTERS_TTL then
      local from = type(sender) == "string" and sender:match("^([^%-]+)")
      list[#list + 1] = { names = answer.n, at = answer.t, from = ValidName(from) and from or "?" }
    else
      entry[sender] = nil
    end
  end
  if next(entry) == nil then
    cache[spellID] = nil
  end
  table.sort(list, function(a, b)
    if a.at ~= b.at then
      return a.at > b.at
    end
    return tostring(a.names[1]) < tostring(b.names[1])
  end)
  return list
end

-- The recipes with a fresh answer: { [spellID] = true } (the Guild filter of the Recipes view).
function Sync.CraftersKnown(now)
  local known = {}
  for spellID in pairs(Cache()) do
    if #Sync.Crafters(spellID, now) > 0 then
      known[spellID] = true
    end
  end
  return known
end

-- The characters of this account that know a recipe and can craft for this guild: this one, and the
-- alts of the same faction on the same realm whose profession window showed it learned.
function Sync.MyCrafters(spellID)
  local me = ns.Account.Me()
  local names, seen = {}, {}
  local function Add(record)
    if ValidName(record.name) and not seen[record.name] and #names < Sync.MAX_NAMES then
      seen[record.name] = true
      names[#names + 1] = record.name
    end
  end
  local mine = me.recipes and me.recipes[spellID]
  if (mine and mine.learned ~= false) or ns.Crafting.Knows(spellID) then
    Add(me)
  end
  for _, record in ipairs(ns.Account.All()) do
    local recipe = record.key ~= me.key and record.recipes and record.recipes[spellID]
    if recipe and recipe.learned ~= false and record.faction == me.faction
      and (record.realm == nil or record.realm == me.realm) then
      Add(record)
    end
  end
  return names
end

local lastAsk
local asked = {}      -- spellID -> GetTime() of our question (its answers are taken a moment after)
local answeredAt = {} -- spellID -> GetTime() we answered it (one answer is enough for the guild)
local answers = { start = 0, count = 0 }

-- On a click only: asks the guild who can make a recipe. Returns true, or false and why ("off",
-- "guild", "bad", "wait" with the seconds left, "busy").
function Sync.AskCrafters(spellID)
  if not Sync.CraftersOn() then
    return false, "off"
  end
  if not (IsInGuild and IsInGuild()) then
    return false, "guild"
  end
  spellID = SpellOf(tostring(spellID or ""))
  if not spellID then
    return false, "bad"
  end
  local now = Now()
  if lastAsk and now - lastAsk < Sync.ASK_INTERVAL then
    return false, "wait", math.max(1, math.ceil(lastAsk + Sync.ASK_INTERVAL - now))
  end
  if not Out("Q|" .. spellID) then
    return false, "busy"
  end
  lastAsk = now
  Forget(asked, Sync.ANSWER_WAIT, now)
  asked[spellID] = now
  return true
end

-- A question: our characters that know it, when one does; a few answers a minute at most.
local function Answer(spellID)
  if InCombatLockdown and InCombatLockdown() then
    return false
  end
  local now = Now()
  if answeredAt[spellID] and now - answeredAt[spellID] < Sync.ASK_INTERVAL then
    return false
  end
  if now - answers.start >= Sync.RATE_WINDOW then
    answers.start, answers.count = now, 0
  end
  if answers.count >= Sync.ANSWER_MAX then
    return false
  end
  local names = Sync.MyCrafters(spellID)
  if #names == 0 then
    return false
  end
  local message = "A|" .. spellID .. "|" .. table.concat(names, ",")
  while #message > MAX_MESSAGE and #names > 1 do
    names[#names] = nil
    message = "A|" .. spellID .. "|" .. table.concat(names, ",")
  end
  if not Out(message) then
    return false
  end
  Forget(answeredAt, Sync.RATE_WINDOW, now)
  answeredAt[spellID] = now
  answers.count = answers.count + 1
  return true
end

-- An answer to a question of ours a moment ago: the names that are names, kept with their time.
local function Take(spellID, sender, body)
  local at = asked[spellID]
  if not at or Now() - at > Sync.ANSWER_WAIT then
    return false
  end
  local names, seen = {}, {}
  for name in body:gmatch("[^,]+") do
    if ValidName(name) and not seen[name] and #names < Sync.MAX_NAMES then
      seen[name] = true
      names[#names + 1] = name
    end
  end
  if #names == 0 then
    return false
  end
  local cache = Cache()
  local entry = type(cache[spellID]) == "table" and cache[spellID] or {}
  cache[spellID] = entry
  entry[sender] = { t = time(), n = names }
  Trim(entry, Sync.MAX_SENDERS, function(answer)
    return answer.t
  end)
  Trim(cache, Sync.MAX_RECIPES, function(other)
    local newest = 0
    for _, answer in pairs(other) do
      newest = math.max(newest, tonumber(answer.t) or 0)
    end
    return newest
  end)
  ns.Events.Fire("GuildCrafters", spellID)
  return true
end

-- A question or an answer of a guild member (past the per-sender limit). Returns "answered",
-- "taken" or nil. Exposed for tests.
function Sync.ReceiveCrafters(text, sender)
  if not Sync.CraftersOn() or type(text) ~= "string" or type(sender) ~= "string" or #text > MAX_MESSAGE then
    return nil
  end
  local question = text:match("^Q|(%d+)$")
  if question then
    local spellID = SpellOf(question)
    return spellID and Answer(spellID) and "answered" or nil
  end
  local id, body = text:match("^A|(%d+)|([^|]+)$")
  local spellID = id and SpellOf(id)
  if spellID and Take(spellID, sender, body) then
    return "taken"
  end
  return nil
end

local received = 0
local reportTimer

ns.Events.OnGame("CHAT_MSG_ADDON", function(_, prefix, text, channel, sender)
  prefix, text, channel, sender = Plain(prefix), Plain(text), Plain(channel), Plain(sender)
  if prefix ~= Sync.PREFIX or channel ~= "GUILD" or not text or not sender then
    return
  end
  local me = Plain(UnitName("player"))
  if me and (sender == me or sender:match("^([^-]+)") == me) then
    return
  end
  local kind = text:sub(1, 2)
  if kind == "Q|" or kind == "A|" then
    if Sync.CraftersOn() and Sync.Allow(sender) then
      Sync.ReceiveCrafters(text, sender)
    end
    return
  end
  if not Sync.Enabled() or not Sync.Allow(sender) then
    return
  end
  received = received + Sync.Receive(text)
  if not reportTimer and C_Timer then
    reportTimer = C_Timer.NewTimer(5, function()
      reportTimer = nil
      if received > 0 then
        ns.Debug("Sync: merged", received, "prices from", sender)
      end
      received = 0
    end)
  end
end)

ns.Events.On("Enabled", Register)
