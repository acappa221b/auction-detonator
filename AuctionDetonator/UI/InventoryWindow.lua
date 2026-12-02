-- AuctionDetonator: the Goblin Inventory window. What every character of this region keeps, read
-- from what the addon saved (Data/Inventory.lua): pick a character (grouped by ruleset and faction,
-- as the mail allows) and a place (bags, bank, account bank, mailbox, auctions), or search the whole
-- account by name and see where each unit is. Never opens a bag, the bank or the mailbox, and never
-- touches the game's frames: it only reads.
local _, ns = ...

local View = {}
ns.InventoryWindow = View

local L = ns.L
local W = ns.Widgets
local F = ns.Util.FormatMoney

local PLACE_LABEL = {
  bags = "INVWIN_PLACE_BAGS",
  bank = "INVWIN_PLACE_BANK",
  account = "INV_ACCOUNT_BANK",
  mail = "INVWIN_PLACE_MAIL",
  auctions = "TAB_AUCTIONS",
}
local KEYS = { "Name", "Qty", "Value", "Where" }

local frame
local place = "bags"
local waiting = {} -- itemID -> true: rows that wait for the item's name and icon

local function PlaceLabel(id)
  return L[PLACE_LABEL[id]] or id
end

-- The region of a character: the first part of its market key ("US:normal:Horde"); nil when unknown.
local function RegionOf(record)
  local market = type(record.market) == "string" and record.market or nil
  return market and market:match("^([^:]+)") or nil
end

-- A character with no ruleset or faction saved (an old record) goes with yours, as in Routes.CanMail.
local function GroupOf(record, me)
  return record.ruleset or me.ruleset or "normal", record.faction or me.faction or "?"
end

local function GroupLabel(ruleset, faction)
  local rule = L["RULESET_" .. string.upper(ruleset)]
  local factionName = _G["FACTION_" .. string.upper(faction)]
  if type(factionName) ~= "string" then
    factionName = faction
  end
  return string.format(L["INVWIN_GROUP"], type(rule) == "string" and rule or ruleset, factionName)
end

-- The characters of this region: yours first (your ruleset and faction), then the other groups.
local function Characters()
  local me = ns.Account.Me()
  local region = ns.Compat.GetRegion()
  local groups, order = {}, {}
  for _, record in ipairs(ns.Account.All()) do
    local theirs = RegionOf(record)
    if not theirs or theirs == region then
      local ruleset, faction = GroupOf(record, me)
      local key = ruleset .. ":" .. faction
      if not groups[key] then
        groups[key] = { ruleset = ruleset, faction = faction, mine = ruleset == (me.ruleset or "normal")
          and faction == me.faction, records = {} }
        order[#order + 1] = groups[key]
      end
      local list = groups[key].records
      list[#list + 1] = record
    end
  end
  table.sort(order, function(a, b)
    if a.mine ~= b.mine then
      return a.mine
    end
    if a.ruleset ~= b.ruleset then
      return a.ruleset < b.ruleset
    end
    return a.faction < b.faction
  end)
  local rows, records = {}, {}
  for _, group in ipairs(order) do
    rows[#rows + 1] = { header = GroupLabel(group.ruleset, group.faction) }
    for _, record in ipairs(group.records) do
      rows[#rows + 1] = { record = record }
      records[#records + 1] = record
    end
  end
  return rows, records
end

local function NameOf(itemID)
  local basics = ns.Compat.GetItemBasics(itemID)
  if not basics then
    waiting[itemID] = true
  end
  return ns.Search.NameOf(itemID) or (basics and basics.name) or ("item:" .. itemID), basics
end

-- A row of the list: one item in one place. Its value is what the net worth counts (Data/Worth.lua):
-- the auction house price or the vendor's, and nothing for the bound units.
local function MakeRow(itemID, count, bound, where)
  local name, basics = NameOf(itemID)
  local sellable = math.max(0, count - (bound or 0))
  return { itemID = itemID, name = name, count = count, bound = bound or 0, where = where,
    value = ns.Worth.ItemValue(itemID) * sellable,
    icon = basics and basics.icon or ns.Compat.ItemIcon(itemID) or 134400 }
end

local function SetEmpty(title, body)
  frame.Empty:SetShown(title ~= nil)
  if title then
    frame.Empty:Set(title, body)
  end
end

local function Refresh()
  if not (frame and frame:IsShown()) then
    return
  end
  local charRows, records = Characters()
  local me = ns.Account.Me()
  local found = false
  for _, record in ipairs(records) do
    if record == frame.selected then
      found = true
    end
  end
  if not found then
    frame.selected = me
  end
  frame.Chars:SetData(charRows, true)

  local text = frame.Search:GetText() or ""
  local searching = text:gsub("%s", "") ~= ""
  local rows = {}
  if searching then
    for _, hit in ipairs(ns.Inventory.Find(text, records)) do
      local where = hit.record and string.format(L["INVWIN_WHERE"], hit.record.name or "?", PlaceLabel(hit.place))
        or PlaceLabel("account")
      rows[#rows + 1] = MakeRow(hit.itemID, hit.count, hit.bound, where)
    end
  else
    for itemID, item in pairs(ns.Inventory.Place(frame.selected, place)) do
      rows[#rows + 1] = MakeRow(itemID, item.count, item.bound)
    end
    table.sort(rows, function(a, b)
      if a.value ~= b.value then
        return a.value > b.value
      end
      return a.name < b.name
    end)
  end
  frame.WhereTitle:SetText(searching and string.upper(L["INVWIN_COL_WHERE"]) or "")
  frame.List:SetData(rows)

  local total = 0
  for _, row in ipairs(rows) do
    total = total + row.value
  end
  frame.Total:SetText(string.format(L["INVWIN_TOTAL"], #rows, F(total)))

  local who = frame.selected and frame.selected.name or "?"
  if #rows > 0 then
    SetEmpty(nil)
  elseif searching then
    SetEmpty(L["INVWIN_NOT_FOUND_TITLE"], string.format(L["INVWIN_NOT_FOUND_BODY"], text))
  elseif not ns.Inventory.PlaceSeen(frame.selected, place) then
    SetEmpty(L["INVWIN_UNSEEN_TITLE"], string.format(L["INVWIN_UNSEEN_BODY"], who))
  else
    SetEmpty(L["INVWIN_EMPTY_TITLE"], string.format(L["INVWIN_EMPTY_BODY"], who))
  end
end
View.Refresh = Refresh

local function BuildCharacters()
  local C = W.COLORS
  local label = W.Text(frame, "GameFontNormal", L["VAULT_CHARS"])
  label:SetPoint("TOPLEFT", 14, -34)
  frame.Chars = W.ScrollList(frame, 20, 19, function(row)
    row.Name = W.Text(row, "GameFontHighlightSmall")
    row.Name:SetPoint("LEFT", 6, 0)
    row.Name:SetPoint("RIGHT", -2, 0)
    row.Name:SetWordWrap(false)
    row.Selected = row:CreateTexture(nil, "BACKGROUND")
    row.Selected:SetAllPoints()
    row.Selected:SetColorTexture(C.accent[1], C.accent[2], C.accent[3], 0.2)
    row:SetScript("OnClick", function(self)
      local data = self.data
      if data and data.record then
        frame.selected = data.record
        frame.Search:SetText("")
        Refresh()
      end
    end)
  end, function(row, data)
    if data.header then
      row.Name:SetText(string.upper(data.header))
      row.Name:SetTextColor(C.muted[1], C.muted[2], C.muted[3])
      row.Selected:Hide()
      row:EnableMouse(false)
    else
      local record = data.record
      row.Name:SetText("  " .. ns.Account.ClassColor(record) .. (record.name or "?") .. "|r")
      row.Name:SetTextColor(1, 1, 1)
      row.Selected:SetShown(record == frame.selected)
      row:EnableMouse(true)
    end
  end)
  frame.Chars:SetPoint("TOPLEFT", label, "BOTTOMLEFT", 0, -6)
  frame.Chars:SetSize(180, 19 * 20)
end

local function BuildList()
  local C = W.COLORS
  frame.Search = CreateFrame("EditBox", nil, frame, "InputBoxTemplate")
  frame.Search:SetSize(280, 20)
  frame.Search:SetPoint("TOPLEFT", 222, -34)
  frame.Search:SetAutoFocus(false)
  frame.Search:SetScript("OnTextChanged", function(_, userInput)
    if userInput then
      Refresh()
    end
  end)
  frame.Search:SetScript("OnEnterPressed", function(self)
    self:ClearFocus()
  end)
  frame.Search:SetScript("OnEscapePressed", function(self)
    self:ClearFocus()
  end)
  W.Tooltip(frame.Search, L["INVWIN_SEARCH"], L["INVWIN_SEARCH_TIP"])
  local hint = W.Text(frame, "GameFontDisableSmall", L["INVWIN_SEARCH"])
  hint:SetPoint("LEFT", frame.Search, "RIGHT", 8, 0)

  local options = {}
  for _, id in ipairs(ns.Inventory.PLACES) do
    if id ~= "account" or ns.Inventory.HasAccountBank() then
      options[#options + 1] = { value = id, label = PlaceLabel(id) }
    end
  end
  frame.Places = W.Segmented(frame, 90, options, function(value)
    place = value
    frame.Search:SetText("")
    Refresh()
  end, true)
  frame.Places:SetPoint("TOPLEFT", 216, -62)

  local header = CreateFrame("Frame", nil, frame)
  header:SetPoint("TOPLEFT", 216, -98)
  header:SetPoint("RIGHT", frame, "RIGHT", -28, 0)
  header:SetHeight(16)
  W.Caption(header, L["COL_ITEM"]):SetPoint("LEFT", 0, 0)
  W.Caption(header, L["COL_QTY"]):SetPoint("LEFT", 0, 0)
  W.Caption(header, L["INVWIN_COL_VALUE"]):SetPoint("LEFT", 0, 0)
  frame.WhereTitle = W.Caption(header, L["INVWIN_COL_WHERE"])
  frame.WhereTitle:SetPoint("LEFT", 0, 0)
  frame.Header = header

  frame.List = W.ScrollList(frame, 22, 15, function(row)
    row.Icon = row:CreateTexture(nil, "ARTWORK")
    row.Icon:SetSize(18, 18)
    row.Icon:SetPoint("LEFT", 2, 0)
    row.Name = W.ItemText(row, "GameFontHighlightSmall")
    row.Name:SetPoint("LEFT", 26, 0)
    row.Qty = W.Text(row, "GameFontHighlightSmall", nil, "RIGHT")
    row.Value = W.Text(row, "GameFontHighlightSmall", nil, "RIGHT")
    row.Where = W.Text(row, "GameFontHighlightSmall")
    for _, cell in ipairs({ row.Qty, row.Value, row.Where }) do
      cell:SetPoint("LEFT", 0, 0)
    end
    -- The game's tooltip of the item: with our lines, it says how many each character has.
    row:SetScript("OnEnter", function(self)
      if self.data then
        GameTooltip:SetOwner(self, "ANCHOR_RIGHT")
        GameTooltip:SetItemByID(self.data.itemID)
        GameTooltip:Show()
      end
    end)
    row:SetScript("OnLeave", function()
      GameTooltip:Hide()
    end)
  end, function(row, data)
    row.Icon:SetTexture(data.icon)
    row.Name:SetText(data.name)
    row.Qty:SetText(tostring(data.count))
    row.Value:SetText(data.value > 0 and F(data.value) or (W.Hex(C.muted) .. "0|r"))
    row.Where:SetText(data.where or "")
  end)
  frame.List:SetPoint("TOPLEFT", header, "BOTTOMLEFT", 0, -4)
  frame.List:SetPoint("RIGHT", frame, "RIGHT", -16, 0)
  frame.List:SetHeight(15 * 22)
  W.AutoColumns(frame.List, header, KEYS, { offset = 26, max = { Where = 220 } })
  W.SortColumns(frame.List, header, KEYS, {
    id = "inventory",
    values = {
      Name = function(data) return W.SortText(data.name) end,
      Qty = function(data) return data.count end,
      Value = function(data) return data.value end,
      Where = function(data) return W.SortText(data.where) end,
    },
    desc = { Qty = true, Value = true },
  })

  frame.Empty = W.EmptyState(frame, 400)
  frame.Empty:SetPoint("CENTER", frame.List, "CENTER", 0, 10)
  frame.Empty:SetFrameLevel(frame:GetFrameLevel() + 10)
  frame.Empty:Hide()

  frame.Total = W.Text(frame, "GameFontNormalSmall")
  frame.Total:SetPoint("BOTTOMLEFT", 216, 14)
  frame.Total:SetPoint("RIGHT", frame, "RIGHT", -16, 0)
end

local function Build()
  frame = W.Window("AuctionDetonatorInventory", L["INVWIN_TITLE"])
  View.frame = frame
  frame:SetSize(780, 480)
  frame:SetPoint("CENTER")
  frame:SetFrameStrata("HIGH")
  frame:SetToplevel(true)
  frame:EnableMouse(true)
  frame:SetMovable(true)
  frame:Hide()
  W.CloseOnEscape("AuctionDetonatorInventory")
  BuildCharacters()
  BuildList()
  frame:SetScript("OnShow", function()
    frame.Places:SetValue(place)
    Refresh()
  end)
end

function View.Show()
  if not ns.Features.IsOn("inventory") then
    ns.Features.SayOff("inventory")
    return
  end
  if not frame then
    Build()
  end
  frame:Show()
end

function View.Toggle()
  if frame and frame:IsShown() then
    frame:Hide()
  else
    View.Show()
  end
end

function View.GetFrame()
  return frame
end

-- The key of the game's Key Bindings (Bindings.xml, under AddOns > Auction Detonator): it only opens
-- or closes this window of ours, nothing secure. With the inventory turned off it says so.
function View.FromKey()
  if not ns.enabled then
    return
  end
  View.Toggle()
end
-- The names the Key Bindings screen shows (the game reads them from these globals, by the binding's
-- name in Bindings.xml).
_G.BINDING_HEADER_AUCTIONDETONATOR = "Auction Detonator"
_G.BINDING_NAME_AUCTIONDETONATOR_INVENTORY = L["INVWIN_TITLE"]

ns.Events.On("FeatureChanged", function(id, on)
  if id == "inventory" and not on and frame then
    frame:Hide()
  end
end)
ns.Events.On("MailboxChanged", function()
  Refresh()
end)

-- The bags changed while the window is open: draw again a moment later (never in combat).
local redraw = false
ns.Events.OnGame("BAG_UPDATE_DELAYED", function()
  if redraw or not (frame and frame:IsShown() and C_Timer and C_Timer.After) then
    return
  end
  redraw = true
  C_Timer.After(0.3, function()
    redraw = false
    if not (InCombatLockdown and InCombatLockdown()) then
      Refresh()
    end
  end)
end)

-- An item a row asked for came from the server: one redraw, a moment later.
local itemRedraw = false
local function OnItemCame(_, itemID, success)
  if not waiting[itemID] then
    return
  end
  waiting[itemID] = nil
  if success == false or itemRedraw or not (frame and frame:IsShown() and C_Timer and C_Timer.After) then
    return
  end
  itemRedraw = true
  C_Timer.After(0.1, function()
    itemRedraw = false
    Refresh()
  end)
end
ns.Events.OnGame("GET_ITEM_INFO_RECEIVED", OnItemCame)
ns.Events.OnGame("ITEM_DATA_LOAD_RESULT", OnItemCame)
