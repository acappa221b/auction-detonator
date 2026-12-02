-- AuctionDetonator: the Goblin Lists window. One place to manage every shopping list, with the
-- buttons in sight (making a list took a hidden "..." menu, and each screen had its own way).
-- Left: your lists (new, rename, delete, export, import). Right: the items of the list picked
-- (add by name, quantity, target price, remove), and where to use it (Buy / Invest, Sniper).
-- The quick ways stay too: "Add to list" on an item, the Sniper's Watch menu.
local _, ns = ...

local View = {}
ns.ListsWindow = View

local L = ns.L
local W = ns.Widgets
local F = ns.Util.FormatMoney

local frame
local selected -- the name of the list on the right
local waiting = {} -- itemID -> true: items a row asked the game for (their icon and name come later)

local function SetStatus(text, r, g, b)
  if frame then
    frame.Status:SetText(text or "")
    frame.Status:SetTextColor(r or 1, g or 0.82, b or 0)
  end
end

local function Refresh()
  if not (frame and frame:IsShown()) then
    return
  end
  local names = ns.Lists.Names()
  if selected and not ns.Lists.Get(selected) then
    selected = nil
  end
  selected = selected or names[1]
  frame.Lists:SetData(names, true)
  local list = selected and ns.Lists.Get(selected)
  frame.ListName:SetText(selected or L["NO_LISTS"])
  frame.Items:SetData(list and list.items or {}, true)
  frame.Empty:SetShown(list == nil)
  local has = list ~= nil
  for _, control in ipairs({ frame.Rename, frame.Delete, frame.Export, frame.AddBox, frame.AddButton,
    frame.UseBuy, frame.UseSniper }) do
    control:SetEnabled(has)
  end
end
View.Refresh = Refresh

local function Select(name)
  selected = name
  SetStatus("")
  Refresh()
end

-- The item typed in the box: the best match of the names the addon knows.
local function AddTyped()
  local text = frame.AddBox:GetText() or ""
  if not selected or text:gsub("%s", "") == "" then
    return
  end
  local best = ns.Search.FindInCatalog(text, 1, 300)[1]
  if not best then
    SetStatus(string.format(L["SNIPER_LIST_UNKNOWN"], text), 1, 0.3, 0.3)
    return
  end
  ns.Lists.Add(selected, best.itemID, 1)
  frame.AddBox:SetText("")
  SetStatus(string.format(L["SNIPER_LIST_ADDED"], best.name, selected), 0.2, 1, 0.2)
end

local function ListButtons()
  frame.New = W.Button(frame, L["LIST_NEW"], 56, 22, function()
    ns.Dialogs.Ask(L["LIST_NEW_PROMPT"], function(text)
      local name = (text or ""):gsub("^%s+", ""):gsub("%s+$", "")
      if ns.Lists.Get(name) then
        Select(name)
        SetStatus(L["LIST_EXISTS"], 1, 0.82, 0)
      elseif ns.Lists.Create(name) then
        Select(name)
      else
        SetStatus(L["LIST_NAME_BAD"], 1, 0.3, 0.3)
      end
    end)
  end)
  frame.New:SetPoint("TOPLEFT", frame.LeftInset, "BOTTOMLEFT", 0, -6)
  frame.Rename = W.Button(frame, L["LIST_RENAME"], 66, 22, function()
    local old = selected
    ns.Dialogs.Ask(string.format(L["LIST_RENAME_PROMPT"], old), function(text)
      local name = (text or ""):gsub("^%s+", ""):gsub("%s+$", "")
      local ok, why = ns.Lists.Rename(old, name)
      if ok then
        Select(name)
      else
        SetStatus(L[why or "LIST_NAME_BAD"], 1, 0.3, 0.3)
      end
    end)
  end)
  frame.Rename:SetPoint("LEFT", frame.New, "RIGHT", 2, 0)
  frame.Delete = W.Button(frame, L["LIST_DELETE"], 56, 22, function()
    local name = selected
    ns.Dialogs.Confirm(string.format(L["LIST_DELETE_PROMPT"], name), function()
      ns.Lists.Delete(name)
      Select(nil)
    end)
  end)
  frame.Delete:SetPoint("LEFT", frame.Rename, "RIGHT", 2, 0)
  frame.Export = W.Button(frame, L["EXPORT"], 88, 22, function()
    local text = selected and ns.Lists.Export(selected)
    if text then
      ns.Dialogs.ShowText(L["LIST_EXPORT_TITLE"], L["LIST_EXPORT_HINT"], text)
    end
  end)
  frame.Export:SetPoint("TOPLEFT", frame.New, "BOTTOMLEFT", 0, -4)
  frame.Import = W.Button(frame, L["IMPORT"], 92, 22, function()
    ns.Dialogs.ShowText(L["LIST_IMPORT_TITLE"], L["LIST_IMPORT_HINT"], "", L["IMPORT"], function(text)
      local name, err, skipped = ns.Lists.Import(text)
      if name then
        Select(name)
        if (skipped or 0) > 0 then -- an Auctionator list: names we do not know yet stayed out
          SetStatus(string.format(L["LIST_IMPORT_SKIPPED"], skipped), 1, 0.5, 0.2)
        end
      else
        SetStatus(L[err] or tostring(err), 1, 0.3, 0.3)
      end
    end)
  end)
  frame.Import:SetPoint("LEFT", frame.Export, "RIGHT", 2, 0)
end

local function ItemRow(row)
  row.Icon = row:CreateTexture(nil, "ARTWORK")
  row.Icon:SetSize(20, 20)
  row.Icon:SetPoint("LEFT", 0, 0)
  row.Name = W.ItemText(row, "GameFontHighlight")
  row.Name:SetPoint("LEFT", row.Icon, "RIGHT", 4, 0)
  row.Name:SetWidth(170)
  row.Name:SetWordWrap(false)
  row.Qty = CreateFrame("EditBox", nil, row, "InputBoxTemplate")
  row.Qty:SetSize(40, 18)
  row.Qty:SetPoint("LEFT", 206, 0)
  row.Qty:SetAutoFocus(false)
  row.Qty:SetNumeric(true)
  -- The quantity goes to the list and item you typed it for, even if you pick another list first.
  row.Qty:SetScript("OnEditFocusGained", function(self)
    local data = self:GetParent().data
    self.listName, self.itemID = selected, data and data.id
  end)
  local function SaveQty(self)
    local listName, itemID = self.listName, self.itemID
    self.listName, self.itemID = nil, nil
    if not listName then -- no focus event (Enter right away): the list and row on screen
      local data = self:GetParent().data
      listName, itemID = selected, data and data.id
    end
    local qty = tonumber(self:GetText())
    local list = listName and ns.Lists.Get(listName)
    if not (list and itemID and qty and qty > 0) then
      return
    end
    for _, entry in ipairs(list.items) do
      if entry.id == itemID and entry.qty ~= qty then
        ns.Lists.SetQuantity(listName, itemID, qty)
      end
    end
  end
  row.Qty:SetScript("OnEnterPressed", function(self)
    SaveQty(self)
    self:ClearFocus()
  end)
  row.Qty:SetScript("OnEditFocusLost", SaveQty)
  row.Qty:SetScript("OnEscapePressed", function(self)
    self:ClearFocus()
  end)
  W.Tooltip(row.Qty, L["COL_QTY"], L["LISTS_QTY_TIP"])
  row.Target = W.Button(row, "", 110, 18, function(self)
    local data = self:GetParent().data
    if not data then
      return
    end
    local name = ns.Search.NameOf(data.id) or ("item:" .. data.id)
    ns.Dialogs.AskMoney(string.format(L["SNIPER_LIST_TARGET_PROMPT"], name), data.target, function(price)
      ns.Lists.SetTarget(selected, data.id, price)
    end, true)
  end)
  W.Tooltip(row.Target, L["SNIPER_LIST_SET_TARGET"], L["SNIPER_LIST_TARGET_TIP"])
  row.Remove = W.Button(row, "x", 22, 18, function(self)
    local data = self:GetParent().data
    if data then
      ns.Lists.Remove(selected, data.id)
    end
  end)
  row.Remove:SetPoint("RIGHT", -2, 0)
  -- The target button fills the room between the quantity and the x, and keeps that width: a long
  -- word or price ends in "..." (it grew with its text and ran under the x).
  row.Target:SetPoint("LEFT", row.Qty, "RIGHT", 10, 0)
  row.Target:SetPoint("RIGHT", row.Remove, "LEFT", -4, 0)
  row.Target.minWidth = nil
  local label = row.Target:GetFontString()
  if label then
    label:ClearAllPoints()
    label:SetPoint("LEFT", 4, 0)
    label:SetPoint("RIGHT", -4, 0)
    label:SetWordWrap(false)
  end
end

local function Build()
  frame = W.Window("AuctionDetonatorLists", L["LISTS_WINDOW_TITLE"])
  View.frame = frame
  frame:SetSize(690, 430) -- room for the target price and the x, side by side
  frame:SetPoint("CENTER")
  frame:SetFrameStrata("HIGH")
  frame:SetToplevel(true)
  frame:EnableMouse(true)
  frame:SetMovable(true)
  frame:RegisterForDrag("LeftButton")
  frame:SetScript("OnDragStart", frame.StartMoving)
  frame:SetScript("OnDragStop", frame.StopMovingOrSizing)
  frame:Hide()
  W.CloseOnEscape("AuctionDetonatorLists")


  -- Left: the lists.
  local left = W.Inset(frame)
  left:SetPoint("TOPLEFT", 10, -30)
  left:SetSize(200, 12 * 22 + 12)
  frame.Lists = W.ScrollList(left, 22, 12, function(row)
    row.Name = W.Text(row, "GameFontHighlight")
    row.Name:SetPoint("LEFT", 4, 0)
    row.Name:SetWidth(130)
    row.Name:SetWordWrap(false)
    row.Count = W.Text(row, "GameFontDisableSmall", nil, "RIGHT")
    row.Count:SetPoint("RIGHT", -2, 0)
    row.Selected = row:CreateTexture(nil, "BACKGROUND")
    row.Selected:SetAllPoints()
    row.Selected:SetColorTexture(1, 0.6, 0.05, 0.25)
    row:SetScript("OnClick", function(self)
      if self.data then
        Select(self.data)
      end
    end)
  end, function(row, name)
    local list = ns.Lists.Get(name)
    row.Name:SetText(name)
    row.Count:SetText(string.format(L["LISTS_ITEMS_X"], list and #list.items or 0))
    row.Selected:SetShown(name == selected)
  end)
  frame.Lists:SetPoint("TOPLEFT", 6, -6)
  frame.Lists:SetPoint("BOTTOMRIGHT", -4, 6)
  frame.LeftInset = left
  ListButtons()

  -- Right: the items of the list picked.
  frame.ListName = W.Text(frame, "GameFontNormalLarge")
  frame.ListName:SetPoint("TOPLEFT", left, "TOPRIGHT", 14, -2)
  frame.ListName:SetPoint("RIGHT", frame, "RIGHT", -14, 0)
  frame.ListName:SetWordWrap(false)

  frame.AddBox = CreateFrame("EditBox", nil, frame, "InputBoxTemplate")
  frame.AddBox:SetSize(220, 20)
  frame.AddBox:SetPoint("TOPLEFT", frame.ListName, "BOTTOMLEFT", 6, -10)
  frame.AddBox:SetAutoFocus(false)
  frame.AddBox:SetScript("OnEnterPressed", function(self)
    AddTyped()
    self:ClearFocus()
  end)
  frame.AddBox:SetScript("OnEscapePressed", function(self)
    self:ClearFocus()
  end)
  W.Tooltip(frame.AddBox, L["SNIPER_LIST_ADD"], L["LISTS_ADD_TIP"])
  frame.AddButton = W.Button(frame, L["SNIPER_LIST_ADD_BUTTON"], 70, 22, AddTyped)
  frame.AddButton:SetPoint("LEFT", frame.AddBox, "RIGHT", 6, 0)

  local right = W.Inset(frame)
  right:SetPoint("TOPLEFT", frame.AddBox, "BOTTOMLEFT", -6, -26)
  right:SetPoint("BOTTOMRIGHT", -10, 64)
  local header = CreateFrame("Frame", nil, right)
  header:SetPoint("TOPLEFT", 8, 18)
  header:SetSize(360, 16)
  W.Text(header, "GameFontNormalSmall", L["COL_ITEM"]):SetPoint("LEFT", 0, 0)
  W.Text(header, "GameFontNormalSmall", L["COL_QTY"]):SetPoint("LEFT", 206, 0)
  W.Text(header, "GameFontNormalSmall", L["LISTS_COL_TARGET"]):SetPoint("LEFT", 256, 0)
  frame.Items = W.ScrollList(right, 24, 9, ItemRow, function(row, data)
    -- An item not loaded yet: its icon from the game's files (a red "?" only if they do not have it),
    -- and the row draws again when the item comes (OnItemCame).
    local basics = ns.Compat.GetItemBasics(data.id)
    if not basics then
      waiting[data.id] = true
    end
    row.Icon:SetTexture(basics and basics.icon or ns.Compat.ItemIcon(data.id) or 134400)
    row.Name:SetText(ns.Search.NameOf(data.id) or (basics and basics.name) or ("item:" .. data.id))
    if not row.Qty:HasFocus() then
      row.Qty:SetText(tostring(data.qty or 1))
    end
    row.Target:SetText(data.target and F(data.target) or L["SNIPER_LIST_SET_TARGET"])
  end)
  frame.Items:SetPoint("TOPLEFT", 8, -6)
  frame.Items:SetPoint("BOTTOMRIGHT", -6, 6)
  frame.Empty = W.Text(right, "GameFontDisable", L["LISTS_EMPTY"], "CENTER")
  frame.Empty:SetPoint("CENTER")

  -- Where to use the list.
  frame.UseBuy = W.Button(frame, L["LISTS_USE_BUY"], 150, 24, function()
    local name = selected
    if ns.BuyTab.UseList then
      ns.BuyTab.UseList(name)
    end
    ns.Tabs.Show("buy")
  end)
  frame.UseBuy:SetPoint("BOTTOMLEFT", right, "BOTTOMLEFT", 0, -30)
  W.Tooltip(frame.UseBuy, L["LISTS_USE_BUY"], L["LISTS_USE_BUY_TIP"])
  frame.UseSniper = W.Button(frame, L["LISTS_USE_SNIPER"], 150, 24, function()
    ns.SniperTab.SetList(selected)
    ns.Tabs.Show("sniper")
  end)
  frame.UseSniper:SetPoint("LEFT", frame.UseBuy, "RIGHT", 6, 0)
  -- Buy turned off in Feature Toggle (it comes back after a /reload): nowhere to use the list here.
  frame.UseBuy:SetShown(ns.Features.IsOn("buy"))
  frame.UseSniper:SetShown(ns.Features.IsOn("buy"))
  W.Tooltip(frame.UseSniper, L["LISTS_USE_SNIPER"], L["LISTS_USE_SNIPER_TIP"])

  frame.Status = W.Text(frame, "GameFontNormalSmall")
  frame.Status:SetPoint("BOTTOMLEFT", 14, 12)
  frame.Status:SetPoint("RIGHT", frame, "RIGHT", -14, 0)

  frame:HookScript("OnShow", Refresh)
end

-- Opens the window, on a list when given.
function View.Show(name)
  if not frame then
    Build()
  end
  if name then
    selected = name
  end
  frame:Show()
  Refresh()
end

function View.Toggle()
  if frame and frame:IsShown() then
    frame:Hide()
  else
    View.Show()
  end
end

function View.Selected()
  return selected
end

ns.Events.On("ListsChanged", function()
  Refresh()
end)

-- An item a row asked for came from the server. Many come together: one redraw, a moment later.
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
    if frame and frame:IsShown() then
      frame.Items:Refresh()
    end
  end)
end
ns.Events.OnGame("GET_ITEM_INFO_RECEIVED", OnItemCame)
ns.Events.OnGame("ITEM_DATA_LOAD_RESULT", OnItemCame)
