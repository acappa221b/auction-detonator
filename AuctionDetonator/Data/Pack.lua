-- AuctionDetonator: the days and lists of a price record as short TEXT (12/11/2026).
--
-- The game writes one line of the saved file for every number, and keeps a table in memory for
-- every row. A price record kept one small table per day (d, s) and its scans of the last 48 hours
-- (h): with a scan every day, the file of one market grew by about 100,000 lines a day, on its way
-- to millions of lines (and hundreds of MB of memory) in 30 days.
--
-- Now those fields are text, in memory and in the saved file: one line per field, whatever the
-- number of days. Data/DB.lua reads and writes them through the functions here.
--
--   d, s (days)        { [20768] = { 100, 120, 5, 220, 2 } }   ->  "20768:100,120,5,220,2;20769:..."
--   h, o, e (lists)    { t, price, units, t, price, units }    ->  "t,price,units,t,price,units"
--   The days are in order, oldest first: the row of today is the last one, read and written
--   without touching the others. An empty place in a row (s has some) stays empty: "3,900,,,,,1".
--
-- An older save has tables: every reader takes both, and a table becomes text the first time it is
-- touched (the rest a few records at a time, DB.PackOld).
-- The Companion and the phone read both forms (packages/shared/src/packed.ts).
local _, ns = ...

local Pack = {}
ns.Pack = Pack

Pack.DAY_FIELDS = { "d", "s" }
Pack.LIST_FIELDS = { "h", "o", "e" }

local concat, sort = table.concat, table.sort
local byte = string.byte
local tostring, tonumber, type, pairs, ipairs = tostring, tonumber, type, pairs, ipairs

-- The numbers of a list as text, in order; a place with no number stays empty. nil: no number at all.
local function ListText(list)
  local top = 0
  for index in pairs(list) do
    if type(index) == "number" and index > top then
      top = index
    end
  end
  if top == 0 then
    return nil
  end
  local parts = {}
  for i = 1, top do
    local value = list[i]
    parts[i] = type(value) == "number" and tostring(value) or ""
  end
  return concat(parts, ",")
end

local function TextList(text)
  local list, index = {}, 0
  for field in (text .. ","):gmatch("([^,]*),") do
    index = index + 1
    list[index] = tonumber(field) -- an empty place: nil
  end
  return list
end

-- A flat list of numbers ("h", "o", "e") as text, or nil when it is empty. Text stays as it is.
function Pack.List(list)
  if type(list) ~= "table" then
    return type(list) == "string" and list ~= "" and list or nil
  end
  return ListText(list)
end

-- The list of a text (a new table each time), a table as it is, nil for nothing.
function Pack.UnList(text)
  if type(text) ~= "string" then
    return type(text) == "table" and text or nil
  end
  if text == "" then
    return {}
  end
  return TextList(text)
end

-- A table of days ("d", "s") as text: the days in order, oldest first. "" when there is none.
function Pack.Days(days)
  if type(days) ~= "table" then
    return type(days) == "string" and days or ""
  end
  local keys, count = {}, 0
  for day, row in pairs(days) do
    if type(day) == "number" and type(row) == "table" then
      count = count + 1
      keys[count] = day
    end
  end
  if count == 0 then
    return ""
  end
  sort(keys)
  local parts = {}
  for i = 1, count do
    local day = keys[i]
    parts[i] = tostring(day) .. ":" .. (ListText(days[day]) or "")
  end
  return concat(parts, ";")
end

-- Every day of a text: { [day] = { numbers } } (a new table each time). A table comes back as it is.
function Pack.UnDays(text)
  if type(text) ~= "string" then
    return type(text) == "table" and text or {}
  end
  local days = {}
  for day, row in text:gmatch("(%-?%d+):([^;]*)") do
    days[tonumber(day)] = TextList(row)
  end
  return days
end

-- Where the last row of a days text starts.
local function LastStart(text)
  for i = #text, 1, -1 do
    if byte(text, i) == 59 then -- ";"
      return i + 1
    end
  end
  return 1
end

-- Where the numbers of one day start in a days text, or nil when the day is not there.
local function FindDay(text, day)
  local key = tostring(day) .. ":"
  if text:sub(1, #key) == key then
    return #key + 1
  end
  local _, stop = text:find(";" .. key, 1, true)
  return stop and stop + 1 or nil
end

function Pack.HasDay(text, day)
  return type(text) == "string" and text ~= "" and FindDay(text, day) ~= nil
end

-- The row of one day (a new table), or nil. The last day (today) is read without a search.
function Pack.GetDay(text, day)
  if type(text) ~= "string" or text == "" then
    return nil
  end
  local at = LastStart(text)
  local last, numbers = text:match("^(%-?%d+):(.*)$", at)
  last = tonumber(last)
  if last == day then
    return TextList(numbers)
  end
  if last and day > last then
    return nil -- the days are in order: nothing after the last one
  end
  local from = FindDay(text, day)
  if not from then
    return nil
  end
  local stop = text:find(";", from, true)
  return TextList(text:sub(from, (stop or #text + 1) - 1))
end

-- The text with the row of one day set (row = nil: that day goes). The last day and a new day
-- after it change only the end of the text; an older day writes the whole text again.
function Pack.SetDay(text, day, row)
  if type(text) ~= "string" then
    text = Pack.Days(text)
  end
  if row ~= nil then
    local rowText = tostring(day) .. ":" .. (ListText(row) or "")
    if text == "" then
      return rowText
    end
    local at = LastStart(text)
    local last = tonumber(text:match("^(%-?%d+):", at))
    if last == day then
      return at > 1 and (text:sub(1, at - 1) .. rowText) or rowText
    end
    if last and day > last then
      return text .. ";" .. rowText
    end
  end
  local days = Pack.UnDays(text)
  days[day] = row
  return Pack.Days(days)
end

-- The days of a text from `cutoff` on (the older ones go). The days are in order, so only the
-- start of the text is looked at.
function Pack.PruneDays(text, cutoff)
  if type(text) ~= "string" or text == "" then
    return text
  end
  local at = 1
  while true do
    local day = tonumber(text:match("^(%-?%d+):", at))
    if not day or day >= cutoff then
      break
    end
    local stop = text:find(";", at, true)
    if not stop then
      return ""
    end
    at = stop + 1
  end
  return at == 1 and text or text:sub(at)
end

-- True when a record still has a table where text goes (an older save).
function Pack.IsOld(record)
  if type(record) ~= "table" then
    return false
  end
  return type(record.d) ~= "string" or type(record.s) == "table" or type(record.h) == "table"
    or type(record.o) == "table" or type(record.e) == "table"
end

-- A record with every such field as text. Returns true when it changed anything.
function Pack.Record(record)
  if type(record) ~= "table" then
    return false
  end
  local changed = false
  if type(record.d) ~= "string" then
    record.d = Pack.Days(record.d)
    changed = true
  end
  if type(record.s) == "table" then
    local sold = Pack.Days(record.s)
    record.s = sold ~= "" and sold or nil
    changed = true
  end
  for _, field in ipairs(Pack.LIST_FIELDS) do
    if type(record[field]) == "table" then
      record[field] = Pack.List(record[field])
      changed = true
    end
  end
  return changed
end
