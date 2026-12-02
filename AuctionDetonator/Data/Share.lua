-- AuctionDetonator: share prices. Everyone on your faction and ruleset uses the SAME market,
-- so one player's scan is good for everybody. Export a compressed string, import and merge it.
--
-- Plain format before compression:  APD1|<marketKey>|<exportTime>\n<id>,<price>,<seenAt>,<qty>\n...
local _, ns = ...

local Share = {}
ns.Share = Share

local HEADER = "APD1"
local EXPORT_MAX_AGE = 7 * 86400

local function GetDeflate()
  return LibStub and LibStub("LibDeflate", true)
end

function Share.Serialize(marketKey)
  local market, key = ns.GetMarketDB(marketKey)
  local lines = { HEADER .. "|" .. key .. "|" .. time() }
  local count = 0
  local cutoff = time() - EXPORT_MAX_AGE
  for itemID, record in pairs(market.items or {}) do
    -- Only your own scans: a price someone else sent (record.i) is never passed on as yours.
    if record.m and record.t and record.t >= cutoff and not record.i then
      lines[#lines + 1] = string.format("%d,%d,%d,%d", itemID, record.m, record.t, record.q or 0)
      count = count + 1
    end
  end
  return table.concat(lines, "\n"), count
end

-- The markets an import may write to: yours (this realm and ruleset, both factions), or one you
-- scanned yourself before. Never a market the string makes up.
function Share.KnownMarket(key)
  if key == ns.Compat.GetMarketKey() or key == ns.Compat.GetOtherFactionMarketKey() then
    return true
  end
  local market = AUCTIONDETONATOR_DB and AUCTIONDETONATOR_DB.markets and AUCTIONDETONATOR_DB.markets[key]
  return type(market) == "table" and (tonumber(market.lastScan) or 0) > 0
end

-- Merges a plain (decompressed) payload. Returns count, marketKey or nil, errorKey.
function Share.Merge(plain)
  if type(plain) ~= "string" then
    return nil, "IMPORT_BAD"
  end
  local header, key = plain:match("^(%w+)|([^|\n]+)|%d+")
  if header ~= HEADER or not key or not Share.KnownMarket(key) then
    return nil, "IMPORT_BAD"
  end
  local count = 0
  for id, price, seenAt, qty in plain:gmatch("\n(%d+),(%d+),(%d+),(%d+)") do
    if ns.DB.Merge(id, price, seenAt, qty, key, "share") then
      count = count + 1
    end
  end
  ns.Events.Fire("PricesImported", count, key)
  return count, key
end

function Share.Export(marketKey)
  local plain, count = Share.Serialize(marketKey)
  local deflate = GetDeflate()
  if not deflate then
    return plain, count
  end
  local compressed = deflate:CompressDeflate(plain, { level = 9 })
  return "!" .. deflate:EncodeForPrint(compressed), count
end

function Share.Import(text)
  if type(text) ~= "string" then
    return nil, "IMPORT_BAD"
  end
  text = text:gsub("^%s+", ""):gsub("%s+$", "")
  if text:sub(1, 1) == "!" then
    local deflate = GetDeflate()
    if not deflate then
      return nil, "IMPORT_BAD"
    end
    local decoded = deflate:DecodeForPrint(text:sub(2))
    local plain = decoded and deflate:DecompressDeflate(decoded)
    if not plain then
      return nil, "IMPORT_BAD"
    end
    return Share.Merge(plain)
  end
  return Share.Merge(text)
end
