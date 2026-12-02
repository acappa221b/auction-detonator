-- AuctionDetonator: Goblin Gossip, the news feed of the whole account.
--
-- Live, for the character you play: sold, expired, won, outbid (the game's own messages).
-- From scans, for every character: "they swindled you" (undercut), price alerts.
-- From the auction snapshot of your alts: an alt's auction ended (sold or expired: check that
-- alt's mail). Alts are offline, so this is the most the game lets an addon know about them.
--
-- Entry: { t, kind, char = charKey, who = name, item = name, itemID, amount, text }
local _, ns = ...

local Activity = {}
ns.Activity = Activity

local L = ns.L
local Plain = ns.Compat.Plain
local F = ns.Util.FormatMoney

Activity.MAX = 300
Activity.KINDS = { "sold", "expired", "undercut", "alert", "bought", "outbid", "altEnded", "mailExpire", "cooldown",
  "posted", "cancelled" }
local DEDUPE_SECONDS = 2 * 3600

local function Store()
  return ns.Account.Store().activity
end

function Activity.Entries()
  return Store().entries
end

-- "WARNING: Altinha mailing expiring in 2 days": WARNING in red, the name in its class color.
local function MailExpireText(entry)
  local record = ns.Account.Get(entry.char)
  local name = (record and ns.Account.ClassColor(record) or "|cffffffff") .. (entry.who or "?") .. "|r"
  local days = math.floor(entry.amount or 0)
  local text
  if days < 1 then
    text = string.format(L["ACT_MAILEXPIRE_SOON"], name)
  elseif days == 1 then
    text = string.format(L["ACT_MAILEXPIRE_ONE"], name)
  else
    text = string.format(L["ACT_MAILEXPIRE"], name, days)
  end
  return "|cffff2020" .. L["ACT_WARNING"] .. "|r " .. text
end

local function Describe(entry)
  local key = "ACT_" .. string.upper(entry.kind)
  local item = entry.item or "?"
  if entry.kind == "mailExpire" then
    return MailExpireText(entry)
  elseif entry.kind == "undercut" then
    return string.format(L[key], item, F(entry.mine or 0), F(entry.amount or 0))
  elseif entry.kind == "alert" then
    return string.format(L[entry.above and "ACT_ALERT_OVER" or key], item, F(entry.amount or 0), F(entry.target or 0))
  elseif entry.amount and entry.amount > 0 then
    return string.format(L[key .. "_GOLD"], item, F(entry.amount))
  end
  return string.format(L[key], item)
end
Activity.Describe = Describe

local function Duplicate(entry)
  local entries = Store().entries
  for i = #entries, math.max(1, #entries - 40), -1 do
    local e = entries[i]
    if entry.t - e.t > DEDUPE_SECONDS then
      break
    end
    if e.kind == entry.kind and e.item == entry.item and e.char == entry.char and (e.key or "") == (entry.key or "") then
      return true
    end
  end
  return false
end

-- data = { item, itemID, amount, char, who, key (to dedupe), mine, target }
function Activity.Add(kind, data)
  if not ns.enabled then
    return nil
  end
  local me = ns.Account.Me()
  local entry = {
    t = data.t or time(),
    kind = kind,
    char = data.char or me.key,
    who = data.who or me.name,
    item = data.item,
    itemID = data.itemID,
    amount = data.amount,
    mine = data.mine,
    target = data.target,
    above = data.above, -- an "at or over" price alert
    key = data.key,
  }
  if Duplicate(entry) then
    return nil
  end
  entry.u = ns.Companion.NewID(entry.t)
  local entries = Store().entries
  entries[#entries + 1] = entry
  ns.Companion.Track("activity", entry, entry.char)
  while #entries > Activity.MAX do
    table.remove(entries, 1)
  end
  local cutoff = time() - ns.Util.KEEP_DAYS * 86400
  while entries[1] and (entries[1].t or 0) < cutoff do
    table.remove(entries, 1)
  end
  local notify = ns.Config.Get("notify")
  if notify[kind] then
    if ns.Config.Get("notifyChat") then
      local who = (entry.char ~= me.key and kind ~= "mailExpire") and ("[" .. (entry.who or "?") .. "] ") or ""
      ns.Print(who .. Describe(entry))
    end
    if ns.Config.Get("notifySound") and PlaySound then
      local sound = (kind == "sold" or kind == "alert") and (SOUNDKIT and SOUNDKIT.AUCTION_WINDOW_OPEN)
        or (SOUNDKIT and SOUNDKIT.IG_QUEST_LOG_OPEN)
      if sound then
        PlaySound(sound)
      end
    end
  end
  ns.Events.Fire("ActivityAdded", entry)
  return entry
end

---------------------------------------------------------------- live game messages

local function Pattern(globalFormat)
  if type(globalFormat) ~= "string" then
    return nil
  end
  local escaped = globalFormat:gsub("([%(%)%.%%%+%-%*%?%[%]%^%$])", "%%%1")
  return "^" .. escaped:gsub("%%%%s", "(.+)") .. "$"
end

local SYSTEM_MESSAGES = {
  { global = "ERR_AUCTION_SOLD_S", kind = "sold" },
  { global = "ERR_AUCTION_EXPIRED_S", kind = "expired" },
  { global = "ERR_AUCTION_WON_S", kind = "bought" },
  { global = "ERR_AUCTION_OUTBID_S", kind = "outbid" },
  { global = "ERR_AUCTION_REMOVED_S", kind = "cancelled" },
}

function Activity.ReadSystemMessage(text)
  text = Plain(text)
  if type(text) ~= "string" then
    return nil
  end
  for _, message in ipairs(SYSTEM_MESSAGES) do
    local pattern = Pattern(_G[message.global])
    local item = pattern and text:match(pattern)
    if item then
      return Activity.Add(message.kind, { item = item })
    end
  end
  return nil
end

ns.Events.OnGame("CHAT_MSG_SYSTEM", function(_, text)
  Activity.ReadSystemMessage(text)
end)

---------------------------------------------------------------- auction snapshots (you and your alts)

-- Saves what this character has on the auction house right now.
function Activity.SaveOwned(list)
  local me = ns.Account.Me()
  local now = time()
  local auctions = {}
  for _, auction in ipairs(list) do
    auctions[#auctions + 1] = {
      id = auction.auctionID,
      itemID = auction.itemID,
      item = auction.link and auction.link:match("%[(.-)%]") or ns.Search.NameOf(auction.itemID),
      qty = auction.quantity,
      price = auction.unitPrice,
      ends = now + (auction.timeLeftSeconds or 0),
    }
  end
  me.owned = { auctions = auctions, saved = now }
end

-- A new post goes into the snapshot right away.
function Activity.AddOwned(itemID, name, qty, unitPrice, hours)
  local me = ns.Account.Me()
  local auctions = me.owned.auctions
  auctions[#auctions + 1] = {
    itemID = itemID, item = name, qty = qty, price = unitPrice, ends = time() + hours * 3600,
  }
end

-- After a scan: is anything of yours or your alts cheaper elsewhere now? Did an alt's auction end?
function Activity.CheckSnapshots()
  local now = time()
  for _, record in ipairs(ns.Account.All()) do
    local isMe = record.key == ns.Account.MyKey()
    for _, auction in ipairs(record.owned.auctions) do
      if not auction.ended and auction.ends and auction.ends < now then
        auction.ended = true
        if not isMe then
          Activity.Add("altEnded", { item = auction.item, itemID = auction.itemID, char = record.key,
            who = record.name, key = tostring(auction.id or auction.ends) })
        end
      elseif not auction.ended and not auction.swindled and auction.itemID and auction.price then
        local latest, seenAt = ns.DB.GetLatest(auction.itemID)
        if latest and seenAt and now - seenAt < 900 and latest < auction.price then
          auction.swindled = true
          Activity.Add("undercut", { item = auction.item, itemID = auction.itemID, char = record.key,
            who = record.name, mine = auction.price, amount = latest, key = tostring(auction.id or auction.ends) })
        end
      end
    end
  end
end

local ownedRefreshed = false

ns.Events.On("ScanFinished", function(success)
  if not success then
    return
  end
  if ns.ahOpen and not ownedRefreshed then
    ownedRefreshed = true
    ns.Owned.Query(function(list)
      Activity.SaveOwned(list)
      Activity.CheckSnapshots()
    end)
  else
    Activity.CheckSnapshots()
  end
end)

ns.Events.OnGame("AUCTION_HOUSE_CLOSED", function()
  ownedRefreshed = false
end)

ns.Events.On("Enabled", function()
  Activity.CheckSnapshots()
end)

ns.Events.On("Posted", function(job)
  local entry = job.entry
  Activity.AddOwned(entry.itemID, entry.name, job.quantity, job.unitPrice, ns.Duration.Hours(job.duration))
  Activity.Add("posted", { item = entry.name, itemID = entry.itemID, amount = job.unitPrice * job.quantity,
    key = tostring(time()) })
end)
