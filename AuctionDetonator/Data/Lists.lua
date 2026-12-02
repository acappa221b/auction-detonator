-- AuctionDetonator: shopping lists. A list is a name and items with a wanted quantity.
-- The Companion edits lists too (Data/Companion.lua): each list keeps when it changed (u) and
-- deleted lists are remembered for a while (AUCTIONDETONATOR_LISTS.deleted), so the newest wins.
-- Export format (short, easy to paste in Discord): APL1:<name>:<itemID>*<qty>,<itemID>*<qty>
local _, ns = ...

local Lists = {}
ns.Lists = Lists

local EXPORT_PREFIX = "APL1"
Lists.MAX_LISTS = 200 -- what comes from outside (an import, the Companion) never grows past these
Lists.MAX_ITEMS = 500

local function Store()
  return AUCTIONDETONATOR_LISTS.lists
end

-- Every change keeps its time: the Companion and the addon both edit lists, the newest wins.
local function Touch(name)
  local list = Store()[name]
  if list then
    list.u = time()
  end
end

function Lists.Names()
  local names = {}
  for name in pairs(Store()) do
    if type(name) == "string" and name:find("%S") then -- never an empty name (an old or broken copy)
      names[#names + 1] = name
    end
  end
  table.sort(names)
  return names
end

function Lists.Get(name)
  return Store()[name]
end

-- A name we keep: some text, no ":" (the export format) and no control bytes (they would break
-- the export, the chat and the saved file).
function Lists.ValidName(name)
  return type(name) == "string" and name:find("%S") ~= nil and not name:find(":", 1, true)
    and not name:find("[%z\1-\31\127]")
end

function Lists.Create(name)
  name = type(name) == "string" and name:gsub("^%s+", ""):gsub("%s+$", "") or nil
  if not Lists.ValidName(name) then
    return false
  end
  local store = Store()
  store[name] = store[name] or { items = {} }
  Touch(name)
  ns.Events.Fire("ListsChanged", name)
  return true
end

-- A deleted list is remembered (name -> when) so the Companion deletes its copy too.
local function Forget(name)
  AUCTIONDETONATOR_LISTS.deleted = type(AUCTIONDETONATOR_LISTS.deleted) == "table" and AUCTIONDETONATOR_LISTS.deleted or {}
  AUCTIONDETONATOR_LISTS.deleted[name] = time()
end

-- The Sniper watches a list by its name: it follows a rename, and stops on a delete.
local function FollowSniper(oldName, newName)
  if ns.Config and ns.Config.Get("sniperList") == oldName then
    ns.Config.Set("sniperList", newName or false)
  end
end

function Lists.Delete(name)
  if Store()[name] then
    Forget(name)
  end
  Store()[name] = nil
  FollowSniper(name, nil)
  ns.Events.Fire("ListsChanged")
end

-- Returns true, or false and why ("LIST_EXISTS": another list has that name; "LIST_NAME_BAD").
function Lists.Rename(oldName, newName)
  local store = Store()
  newName = newName and newName:gsub("^%s+", ""):gsub("%s+$", "")
  if not store[oldName] then
    return false
  end
  if newName ~= oldName and store[newName] then
    return false, "LIST_EXISTS" -- never over another list (its items would be lost)
  end
  local list = store[oldName]
  if not Lists.Create(newName) then
    return false, "LIST_NAME_BAD"
  end
  store[newName] = list
  if newName ~= oldName then
    store[oldName] = nil
    Forget(oldName)
    FollowSniper(oldName, newName)
    ns.Events.Fire("ListRenamed", oldName, newName)
  end
  Touch(newName)
  ns.Events.Fire("ListsChanged", newName)
  return true
end

-- Adds quantity to an item (creating the list when needed).
function Lists.Add(name, itemID, quantity)
  itemID = tonumber(itemID)
  if not itemID then
    return false
  end
  if not Store()[name] and not Lists.Create(name) then
    return false
  end
  local items = Store()[name].items
  for _, entry in ipairs(items) do
    if entry.id == itemID then
      entry.qty = (entry.qty or 0) + (quantity or 1)
      Touch(name)
      ns.Events.Fire("ListsChanged", name)
      return true
    end
  end
  items[#items + 1] = { id = itemID, qty = quantity or 1 }
  Touch(name)
  ns.Events.Fire("ListsChanged", name)
  return true
end

function Lists.SetQuantity(name, itemID, quantity)
  local list = Store()[name]
  if not list then
    return
  end
  for i, entry in ipairs(list.items) do
    if entry.id == itemID then
      if quantity and quantity > 0 then
        entry.qty = quantity
      else
        table.remove(list.items, i)
      end
      break
    end
  end
  Touch(name)
  ns.Events.Fire("ListsChanged", name)
end

-- The Sniper's target price for an item of the list (nil or 0 removes it).
function Lists.SetTarget(name, itemID, price)
  local list = Store()[name]
  if not list then
    return false
  end
  for _, entry in ipairs(list.items) do
    if entry.id == itemID then
      entry.target = price and price > 0 and price or nil
      Touch(name)
      ns.Events.Fire("ListsChanged", name)
      return true
    end
  end
  return false
end

function Lists.Remove(name, itemID)
  Lists.SetQuantity(name, itemID, 0)
end

-- True when the list has the item.
function Lists.Has(name, itemID)
  local list = Store()[name]
  for _, entry in ipairs(list and list.items or {}) do
    if entry.id == itemID then
      return true
    end
  end
  return false
end

---------------------------------------------------------------- rules of "Post my bags" for a list
-- A list can carry the same rules as one item (floor, ceiling, keep N, post at most N, what to do
-- under the floor): they count for every item of the list that has no rules of its own
-- (Trade/PostScan.lua). Saved on the list (list.rules), so a rename keeps them. An old list has none.

function Lists.Rules(name)
  local list = Store()[name]
  return list and type(list.rules) == "table" and list.rules or {}
end

-- value nil (or 0, or "") removes the rule. Returns false when there is no such list.
function Lists.SetRule(name, field, value)
  local list = Store()[name]
  if not list then
    return false
  end
  if value == 0 or value == "" then
    value = nil
  end
  local rules = type(list.rules) == "table" and list.rules or {}
  rules[field] = value
  list.rules = next(rules) and rules or nil
  ns.Events.Fire("ListRulesChanged", name)
  return true
end

function Lists.Export(name)
  local list = Store()[name]
  if not list then
    return nil
  end
  local parts = {}
  for _, entry in ipairs(list.items) do
    parts[#parts + 1] = entry.id .. "*" .. (entry.qty or 1)
  end
  return EXPORT_PREFIX .. ":" .. name .. ":" .. table.concat(parts, ",")
end

-- The name an imported list gets: the one it came with, or "<name> (2)" when that one is taken.
-- Returns nil when there is no room for one more list or the name cannot be kept.
local function NewImportName(name)
  if Store()[name] then
    name = name .. " (2)"
  end
  if (not Store()[name] and #Lists.Names() >= Lists.MAX_LISTS) or not Lists.Create(name) then
    return nil
  end
  return name
end

-- Adds { {itemID, qty} } to a list, never past MAX_ITEMS entries.
local function AddAll(name, entries)
  for _, entry in ipairs(entries) do
    if #Store()[name].items >= Lists.MAX_ITEMS then
      break
    end
    Lists.Add(name, entry[1], math.min(entry[2], 1000000))
  end
end

-- A list exported by Auctionator (written from what its export text looks like, nothing else):
--   <list name>^<term>^<term>...
-- Each term starts with the item's name ("in quotes" for an exact search), then fields after ";".
-- A whole term has TERM_FIELDS fields and the quantity is the last one (`"Linen Cloth";;0;0;0;0;0;0;
-- 0;0;;#;;20`); a shorter or longer term, or no number there: one (the other fields are prices and
-- levels, never a quantity). At most IMPORT_MAX_QTY. We keep items by their name only: a name our
-- catalog does not know is left out and counted.
-- Returns name, nil, skipped; or nil, error key, skipped.
Lists.TERM_FIELDS = 14
Lists.IMPORT_MAX_QTY = 10000

local function ImportByName(text)
  local parts = {}
  for part in (text .. "^"):gmatch("([^%^]*)%^") do
    parts[#parts + 1] = part
  end
  local name = (parts[1] or ""):gsub(":", "-"):gsub("[%z\1-\31\127]", ""):gsub("^%s+", ""):gsub("%s+$", "")
  if #parts < 2 or not Lists.ValidName(name) then
    return nil, "IMPORT_BAD"
  end
  local entries, skipped = {}, 0
  for i = 2, #parts do
    local fields = {}
    for field in (parts[i] .. ";"):gmatch("([^;]*);") do
      fields[#fields + 1] = field
    end
    local itemName = (fields[1] or ""):gsub("^%s+", ""):gsub("%s+$", "")
    itemName = itemName:match('^"(.*)"$') or itemName
    if itemName ~= "" then
      local qty = 1
      if #fields == Lists.TERM_FIELDS then
        local number = tonumber(fields[#fields]:match("^%s*(%d+)%s*$") or "")
        qty = number and number > 0 and math.min(number, Lists.IMPORT_MAX_QTY) or 1
      end
      local itemID = ns.Search and ns.Search.IDByName(itemName)
      if itemID then
        entries[#entries + 1] = { itemID, qty }
      else
        skipped = skipped + 1
      end
    end
  end
  if #entries == 0 then
    return nil, skipped > 0 and "LIST_IMPORT_NONE" or "IMPORT_BAD", skipped
  end
  name = NewImportName(name)
  if not name then
    return nil, "IMPORT_BAD", skipped
  end
  AddAll(name, entries)
  return name, nil, skipped
end

-- Returns the list name, nil and how many items were left out (0); or nil and an error key.
-- Takes our own text (APL1:...) and a list exported by Auctionator.
function Lists.Import(text)
  if type(text) ~= "string" then
    return nil, "IMPORT_BAD"
  end
  text = text:gsub("^%s+", ""):gsub("%s+$", "")
  local prefix, name, body = text:match("^(%w+):([^:]+):(.*)$")
  if prefix ~= EXPORT_PREFIX or not name then
    if prefix ~= EXPORT_PREFIX and text:find("^", 1, true) then
      return ImportByName(text)
    end
    return nil, "IMPORT_BAD"
  end
  name = NewImportName(name)
  if not name then
    return nil, "IMPORT_BAD"
  end
  local entries = {}
  for itemID, qty in body:gmatch("(%d+)%*(%d+)") do
    qty = tonumber(qty)
    if qty and qty > 0 then
      entries[#entries + 1] = { tonumber(itemID), qty }
    end
  end
  AddAll(name, entries)
  return name, nil, 0
end
