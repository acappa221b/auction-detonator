-- AuctionDetonator: addon entry point. One global only: AuctionDetonator.
local ADDON_NAME, ns = ...

ns.ADDON_NAME = ADDON_NAME
ns.DB_VERSION = 1
ns.enabled = false

AuctionDetonator = ns -- luacheck: globals AuctionDetonator

local L = ns.L

function ns.Print(text, ...)
  if select("#", ...) > 0 then
    text = string.format(text, ...)
  end
  print("|cff33ccff[Auction Detonator]|r " .. tostring(text))
end

function ns.Debug(...)
  if not (ns.Config and ns.Config.Get("debug")) then
    return
  end
  local parts = {}
  for i = 1, select("#", ...) do
    parts[i] = tostring((select(i, ...)))
  end
  print("|cff888888[Auction Detonator debug]|r " .. table.concat(parts, " "))
end

-- Errors: the game hides Lua errors by default, so a broken part of the addon would fail in
-- silence. Each new error shows once in the chat; /adeto errors shows the full text.
ns.errors = {}
local seenErrors = {}

function ns.Trace(err)
  local stack = debugstack and debugstack(2, 10, 0) or ""
  return tostring(err) .. "\n" .. stack
end

function ns.ReportError(where, err)
  local text = tostring(err)
  local firstLine = text:match("^[^\n]*") or text
  if #ns.errors < 30 then
    ns.errors[#ns.errors + 1] = { where = tostring(where), text = text }
  end
  if not seenErrors[firstLine] then
    seenErrors[firstLine] = true
    ns.Print(L["ERROR_SHOWN"], tostring(where), firstLine)
  end
end

local function InitSavedVariables()
  AUCTIONDETONATOR_CONFIG = AUCTIONDETONATOR_CONFIG or {}
  AUCTIONDETONATOR_DB = AUCTIONDETONATOR_DB or { version = ns.DB_VERSION, markets = {} }
  AUCTIONDETONATOR_LISTS = AUCTIONDETONATOR_LISTS or { version = ns.DB_VERSION, lists = {} }

  AUCTIONDETONATOR_DB.markets = AUCTIONDETONATOR_DB.markets or {}
  AUCTIONDETONATOR_LISTS.lists = AUCTIONDETONATOR_LISTS.lists or {}
  AUCTIONDETONATOR_LISTS.shelves = AUCTIONDETONATOR_LISTS.shelves or { always = {}, never = {} }
  AUCTIONDETONATOR_LISTS.alerts = AUCTIONDETONATOR_LISTS.alerts or {}
  ns.Account.Store() -- AUCTIONDETONATOR_ACCOUNT: every character of the account

  ns.Config.Init(AUCTIONDETONATOR_CONFIG)
end

-- Returns the price table for a market (default: the current one, region:ruleset:faction).
function ns.GetMarketDB(key)
  key = key or ns.Compat.GetMarketKey()
  local markets = AUCTIONDETONATOR_DB.markets
  markets[key] = markets[key] or { items = {} }
  if markets[key].lastScan == 0 then
    markets[key].lastScan = nil
  end
  return markets[key], key
end

ns.Events.OnGame("ADDON_LOADED", function(_, name)
  if name ~= ADDON_NAME then
    return
  end
  InitSavedVariables()
  ns.Events.Fire("AddonLoaded")
end)

ns.Events.OnGame("PLAYER_LOGIN", function()
  if not ns.Compat.IsSupported() then
    ns.enabled = false
    ns.Print(L["NOT_FOREVER"])
    return
  end
  ns.enabled = true
  ns.Events.Fire("Enabled")
  ns.Debug("Enabled. Market:", ns.Compat.GetMarketKey())
  if ns.Compat.IsSelfFound() then
    ns.Print(L["SELF_FOUND"])
  end
end)
