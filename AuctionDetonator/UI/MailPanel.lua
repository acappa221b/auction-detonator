-- AuctionDetonator: the Goblin Mail, docked next to the mailbox.
--   * Your alts (same faction and ruleset): name, gold, profession icons, how much is waiting for them.
--     Click a name: the send tab opens with that name filled in.
--   * Suggestions: what in your bags usually goes to which alt. "Send to all" mails everything.
--   * "..." on an alt: the items that always go to that alt (fixed by you, or learned).
--     Your bags show there too: right-click an item to add it, right-click it in the list to remove.
--     Left-click an item of the list: its rules (keep N with me, at most M a visit, fill the alt up
--     to N, only full stacks), Data/Routes.lua.
--   * Gold limit: "Send excess gold to [the bank]" and "Keep with me: g s c". What this character
--     has over the amount goes to the bank in one more letter. Each character has its own amount.
local _, ns = ...

local Panel = {}
ns.MailPanel = Panel

local L = ns.L
local W = ns.Widgets
local F = ns.Util.FormatMoney

local frame
local content -- everything of the Goblin Mail: in its own window, or inside the Auction Detonator mail window
local editing = nil -- the alt whose route list is open
local ruleItem = nil -- the item whose rules are open in the editor

local function SetStatus(text, r, g, b)
  frame.Status:SetText(text or "")
  frame.Status:SetTextColor(r or 1, g or 0.82, b or 0)
end

-- What waits for a character in the plan: how many items, and the gold (nil: none).
local function WaitingFor(plan, key)
  local count, gold = 0, nil
  for _, letter in ipairs(plan) do
    if letter.to.key == key then
      for _, n in pairs(letter.items) do
        count = count + n
      end
      gold = letter.money or gold
    end
  end
  return count, gold
end

-- The gold limit of the character you play: the tick, the bank's name and the amount.
local function RefreshGold()
  local me = ns.Account.Me()
  local keep, on = ns.Routes.GoldKeep(me.key)
  local bank = ns.Routes.Bank()
  local isBank = bank ~= nil and bank.key == me.key
  frame.Bank:SetText(bank and (ns.Account.ClassColor(bank) .. bank.name .. "|r") or L["MAIL_GOLD_PICK_BANK"])
  frame.GoldOn:SetChecked(on and not isBank)
  frame.GoldOn:SetEnabled(not isBank)
  frame.GoldIsBank:SetShown(isBank)
  frame.KeepLabel:SetShown(not isBank)
  frame.GoldKeep:SetShown(not isBank)
  -- Never while you type in it: the boxes would jump under your fingers.
  local typing = false
  for _, box in ipairs(frame.GoldKeep.boxes) do
    typing = typing or (box.HasFocus and box:HasFocus()) == true
  end
  if not typing then
    frame.GoldKeep:SetCopper(keep)
  end
end

function Panel.WriteTo(record)
  local name = ns.Account.MailName(record)
  -- Our mailbox window is open: the name goes in our form (the game's form is hidden).
  if ns.MailWindow and ns.MailWindow.WriteTo and ns.MailWindow.WriteTo(name) then
    SetStatus(string.format(L["MAIL_WRITING_TO"], name))
    return
  end
  -- The game's own mail window. We never switch its tabs (11/11/2026: the game's tab function
  -- writes the mail window's own fields, and they would be marked as ours): the name waits in
  -- the To box, and the status line says which tab has it.
  if SendMailNameEditBox then
    SendMailNameEditBox:SetText(name)
  end
  local sendTab = SendMailFrame and SendMailFrame:IsShown()
  SetStatus(string.format(L[sendTab and "MAIL_WRITING_TO" or "MAIL_WRITING_TO_TAB"], name))
end

local function UpdateSendButton(plan)
  local sent, total, waiting, auto = ns.Mailer.Progress()
  local b = frame.SendAll
  if ns.Mailer.IsBusy() then
    if waiting or auto then
      b:SetText(string.format(L["MAIL_SENDING"], sent + 1, total))
      b:Disable()
    else
      b:SetText(string.format(L["MAIL_SEND_NEXT"], sent + 1, total))
      b:Enable()
    end
  else
    b:SetText(string.format(L[#plan == 1 and "MAIL_SEND_ALL_ONE" or "MAIL_SEND_ALL"], #plan))
    b:SetEnabled(#plan > 0)
  end
end

local function Refresh()
  if not content or not content:IsVisible() then
    return
  end
  local plan = ns.Routes.Plan()
  frame.plan = plan
  local rows = {}
  local bank = ns.Routes.Bank()
  for _, record in ipairs(ns.Routes.Targets()) do
    local waiting, gold = WaitingFor(plan, record.key)
    rows[#rows + 1] = { record = record, waiting = waiting, gold = gold,
      bank = bank ~= nil and bank.key == record.key }
  end
  frame.Alts:SetData(rows, true)
  frame.NoAlts:SetShown(#rows == 0)

  local suggestions = ns.Config.Get("mailSuggestions")
  frame.Suggestions:SetShown(suggestions)
  frame.SuggestionsOff:SetShown(not suggestions)
  if suggestions then
    frame.Suggestions:SetData(ns.Routes.PlanLines(plan), true)
  end
  UpdateSendButton(plan)
  RefreshGold()

  if editing then
    local e = frame.Editor
    e.Title:SetText(string.format(L["MAIL_ROUTES_FOR"], editing.name))
    local routes = ns.Routes.ForChar(editing.key)
    local inList = {}
    for _, route in ipairs(routes) do
      inList[route.itemID] = true
      route.tag = route.rule and "*" or nil -- an item with rules
    end
    e.List:SetItems(routes)
    e.Empty:SetShown(#routes == 0)
    -- The bag: each item once, the ones already in the list left out.
    local bag, seen = {}, {}
    for _, entry in ipairs(ns.Bags.Scan()) do
      if not seen[entry.itemID] and not inList[entry.itemID] then
        seen[entry.itemID] = true
        bag[#bag + 1] = { itemID = entry.itemID, icon = entry.icon, count = 0, name = entry.name }
      end
      if not inList[entry.itemID] then
        for _, item in ipairs(bag) do
          if item.itemID == entry.itemID then
            item.count = item.count + entry.count
          end
        end
      end
    end
    e.Bag:SetItems(bag)
  end
end
Panel.Refresh = Refresh

-- The bank: the character that keeps the gold. A menu with the character you play, your alts
-- and the characters you added, and "no bank".
function Panel.PickBank(owner)
  local items = {}
  local function Add(record)
    items[#items + 1] = { label = ns.Account.ClassColor(record) .. record.name .. "|r", onClick = function()
      ns.Routes.SetBank(record.key)
      SetStatus(string.format(L["MAIL_GOLD_BANK_SET"], record.name), 0.2, 1, 0.2)
      Refresh()
    end }
  end
  Add(ns.Account.Me())
  for _, record in ipairs(ns.Routes.Targets()) do
    Add(record)
  end
  items[#items + 1] = { label = L["MAIL_GOLD_NO_BANK"], onClick = function()
    ns.Routes.SetBank(nil)
    SetStatus("")
    Refresh()
  end }
  return W.PopupMenu(owner, items)
end

-- Asks for the name of a character to add by hand (another WoW account), then adds it.
local ADD_FAIL = { empty = "MAIL_ADD_CHAR_EMPTY", long = "MAIL_ADD_CHAR_BAD", mine = "MAIL_ADD_CHAR_MINE",
  exists = "MAIL_ADD_CHAR_EXISTS" }

function Panel.AddCharacter(name)
  local record, why = ns.Account.AddContact(name)
  if frame then
    if record then
      SetStatus(string.format(L["MAIL_ADDED_CHAR"], record.name), 0.2, 1, 0.2)
    else
      SetStatus(L[ADD_FAIL[why] or "MAIL_ADD_CHAR_BAD"], 1, 0.3, 0.3)
    end
  end
  Refresh()
  if ns.MailWindow and ns.MailWindow.RefreshAlts then
    ns.MailWindow.RefreshAlts()
  end
  return record, why
end

function Panel.AskForCharacter()
  ns.Dialogs.Ask(L["MAIL_ADD_CHAR_ASK"], Panel.AddCharacter)
end

---------------------------------------------------------------- the rules of an item

-- "keep 10, at most 40, fill to 100, full stacks" (nil: no rule).
function Panel.RuleText(rule)
  if not rule then
    return nil
  end
  local parts = {}
  if rule.keep then
    parts[#parts + 1] = string.format(L["MAIL_RULE_KEEP_X"], rule.keep)
  end
  if rule.max then
    parts[#parts + 1] = string.format(L["MAIL_RULE_MAX_X"], rule.max)
  end
  if rule.fill then
    parts[#parts + 1] = string.format(L["MAIL_RULE_FILL_X"], rule.fill)
  end
  if rule.full then
    parts[#parts + 1] = L["MAIL_RULE_FULL_X"]
  end
  return table.concat(parts, ", ")
end

local function CloseRule()
  ruleItem = nil
  local e = frame.Editor
  e.Rule:Hide()
  e.Bag:Show()
  e.BagLabel:Show()
end

local function OpenRule(itemID)
  local e = frame.Editor
  if not (editing and itemID and ns.Routes.Get(itemID)) then
    return
  end
  ruleItem = itemID
  local r = e.Rule
  local rule = ns.Routes.Rule(itemID) or {}
  r.Title:SetText(string.format(L["MAIL_RULE_TITLE"], ns.Search.NameOf(itemID) or ("item:" .. itemID)))
  r.FillLabel:SetText(string.format(L["MAIL_RULE_FILL"], editing.name))
  r.Keep:SetText(rule.keep and tostring(rule.keep) or "")
  r.Max:SetText(rule.max and tostring(rule.max) or "")
  r.Fill:SetText(rule.fill and tostring(rule.fill) or "")
  r.Full:SetChecked(rule.full == true)
  e.Bag:Hide()
  e.BagLabel:Hide()
  r:Show()
end
Panel.OpenRule = OpenRule

local function SaveRule()
  local r = frame.Editor.Rule
  local itemID = ruleItem
  if not itemID then
    return
  end
  ns.Routes.SetRule(itemID, { keep = tonumber(r.Keep:GetText()), max = tonumber(r.Max:GetText()),
    fill = tonumber(r.Fill:GetText()), full = r.Full:GetChecked() and true or false })
  for _, box in ipairs({ r.Keep, r.Max, r.Fill }) do
    box:ClearFocus()
  end
  SetStatus(string.format(L["MAIL_RULE_SAVED"], ns.Search.NameOf(itemID) or ("item:" .. itemID)), 0.2, 1, 0.2)
  CloseRule()
  Refresh()
end

local function ClearRule()
  if ruleItem then
    ns.Routes.SetRule(ruleItem, nil)
  end
  CloseRule()
  Refresh()
end

local function OpenEditor(record)
  editing = record
  if frame.Editor.Rule then
    CloseRule()
  end
  frame.Editor:SetShown(record ~= nil)
  frame.Main:SetShown(record == nil)
  Refresh()
end

-- Adds an item to the open alt's list. true when it went in.
local function AddItem(itemID)
  if not (editing and itemID) then
    return false
  end
  ns.Routes.SetExplicit(itemID, editing.key)
  SetStatus(string.format(L["MAIL_ROUTE_ADDED"], ns.Search.NameOf(itemID) or ("item:" .. itemID), editing.name),
    0.2, 1, 0.2)
  Refresh()
  return true
end
Panel.AddItem = AddItem

-- The item held on the mouse cursor (the game gives its ID, or its link).
local function CursorItemID()
  if not GetCursorInfo then
    return nil
  end
  local kind, a, b = GetCursorInfo()
  if kind ~= "item" then
    return nil
  end
  local itemID = tonumber(a)
  if not itemID and type(b) == "string" then
    itemID = tonumber(b:match("item:(%d+)"))
  end
  return itemID
end

local function AddFromCursor()
  local itemID = CursorItemID()
  if AddItem(itemID) and ClearCursor then
    ClearCursor()
  end
end
Panel.AddFromCursor = AddFromCursor

local function AddFromText(text)
  if not editing or type(text) ~= "string" or text == "" then
    return
  end
  local itemID = tonumber(text:match("item:(%d+)"))
  if not itemID then
    local best = ns.Search.FindInCatalog(text, 1, 300)[1]
    itemID = best and best.itemID
  end
  if itemID then
    AddItem(itemID)
    frame.Editor.Box:SetText("")
  else
    SetStatus(string.format(L["ALERT_UNKNOWN_ITEM"], text), 1, 0.3, 0.3)
  end
end

---------------------------------------------------------------- building

-- A grid of item icons. items = { {itemID, icon, count, name, tag} }. The mouse wheel scrolls.
-- onRightClick(item) runs on a right-click, onLeftClick(item) on a left-click; an item dropped on
-- the grid goes to onDrop().
local function IconGrid(parent, columns, rows, size, onRightClick, tip, onDrop, onLeftClick)
  local grid = CreateFrame("Frame", nil, parent)
  grid:SetSize(columns * (size + 3), rows * (size + 3))
  grid.items, grid.offset, grid.cells = {}, 0, {}
  local function Show()
    for i, cell in ipairs(grid.cells) do
      local item = grid.items[grid.offset * columns + i]
      cell.item = item
      if item then
        cell.Icon:SetTexture(item.icon or (ns.Compat.GetItemBasics(item.itemID) or {}).icon or 134400)
        cell.Count:SetText(item.count and item.count > 1 and tostring(item.count) or "")
        cell.Mark:SetText(item.tag or "")
        cell:Show()
      else
        cell:Hide()
      end
    end
  end
  for i = 1, columns * rows do
    local cell = W.ItemButton(grid, size)
    local col, row = (i - 1) % columns, math.floor((i - 1) / columns)
    cell:SetPoint("TOPLEFT", col * (size + 3), -row * (size + 3))
    cell:SetScript("OnClick", function(self, mouse)
      if CursorItemID() and onDrop then
        onDrop()
      elseif mouse == "RightButton" and self.item then
        onRightClick(self.item)
      elseif self.item and onLeftClick then
        onLeftClick(self.item)
      end
    end)
    cell:SetScript("OnReceiveDrag", onDrop)
    cell:SetScript("OnEnter", function(self)
      if self.item then
        GameTooltip:SetOwner(self, "ANCHOR_RIGHT")
        GameTooltip:SetItemByID(self.item.itemID)
        GameTooltip:AddLine(tip(self.item), 0.2, 0.8, 1, true)
        GameTooltip:Show()
      end
    end)
    cell:SetScript("OnLeave", function()
      GameTooltip:Hide()
    end)
    grid.cells[i] = cell
  end
  grid:EnableMouse(true)
  grid:SetScript("OnReceiveDrag", onDrop)
  grid:SetScript("OnMouseUp", function()
    if CursorItemID() and onDrop then
      onDrop()
    end
  end)
  grid:EnableMouseWheel(true)
  grid:SetScript("OnMouseWheel", function(_, delta)
    local maxOffset = math.max(0, math.ceil(#grid.items / columns) - rows)
    grid.offset = math.max(0, math.min(maxOffset, grid.offset - delta))
    Show()
  end)
  function grid:SetItems(items)
    self.items = items or {}
    local maxOffset = math.max(0, math.ceil(#self.items / columns) - rows)
    self.offset = math.min(self.offset, maxOffset)
    Show()
  end
  return grid
end

local function BuildAltRow(row)
  row.Name = W.Text(row, "GameFontNormal")
  row.Name:SetPoint("TOPLEFT", 4, -3)
  row.Gold = W.Text(row, "GameFontHighlightSmall")
  row.Gold:SetPoint("TOPLEFT", row.Name, "BOTTOMLEFT", 0, -2)
  row.Waiting = W.Text(row, "GameFontNormalSmall")
  row.Waiting:SetPoint("LEFT", row.Gold, "RIGHT", 10, 0)
  -- The button grows to fit its text (W.Button), so what lies next to it hangs from its left edge.
  row.More = W.Button(row, "...", 24, 20, function(self)
    OpenEditor(self:GetParent().data.record)
  end)
  row.More:SetPoint("RIGHT", -2, 0)
  row.Icons = {}
  for i = 1, 4 do
    local icon = CreateFrame("Frame", nil, row)
    icon:SetSize(18, 18)
    icon:SetPoint("TOPRIGHT", row.More, "TOPLEFT", -4 - (i - 1) * 20, 8)
    icon.Texture = icon:CreateTexture(nil, "ARTWORK")
    icon.Texture:SetAllPoints()
    icon:EnableMouse(true)
    icon:SetScript("OnEnter", function(self)
      if self.profession then
        GameTooltip:SetOwner(self, "ANCHOR_RIGHT")
        GameTooltip:SetText(self.profession.name, 1, 1, 1)
        if self.profession.rank then
          GameTooltip:AddLine(string.format("%d / %d", self.profession.rank, self.profession.max or 0), 0.8, 0.8, 0.8)
        end
        GameTooltip:Show()
      end
    end)
    icon:SetScript("OnLeave", function()
      GameTooltip:Hide()
    end)
    row.Icons[i] = icon
  end
  -- "Send 3": every letter for this alt, name and items filled in, sent one after the other.
  row.Send = W.Button(row, "", 70, 18, function(self)
    local data = self:GetParent().data
    if data and not ns.Mailer.IsBusy() then
      local letters = {}
      for _, letter in ipairs(frame.plan or ns.Routes.Plan()) do
        if letter.to.key == data.record.key then
          letters[#letters + 1] = letter -- the gold for the bank too: it is the last letter
        end
      end
      ns.Mailer.Start(letters)
      Refresh()
    end
  end)
  row.Send:SetPoint("BOTTOMRIGHT", row.More, "BOTTOMLEFT", -4, -8)
  W.Tooltip(row.Send, L["MAIL_SEND_ALT_TIP"])
  -- A character you added by hand: "x" takes it off the list (after a question).
  row.Remove = W.Button(row, "x", 22, 18, function(self)
    local data = self:GetParent().data
    local record = data and data.record
    if record and record.manual then
      ns.Dialogs.Confirm(string.format(L["MAIL_REMOVE_CHAR_ASK"], record.name), function()
        ns.Account.RemoveContact(record.key)
        SetStatus(string.format(L["MAIL_REMOVED_CHAR"], record.name))
        Refresh()
      end)
    end
  end)
  row.Remove:SetPoint("TOPRIGHT", row.More, "TOPLEFT", -4, 8)
  W.Tooltip(row.Remove, L["MAIL_REMOVE_CHAR_TIP"])
  W.Tooltip(row.More, L["MAIL_ROUTES_TIP"])
  row:SetScript("OnClick", function(self)
    if self.data then
      Panel.WriteTo(self.data.record)
    end
  end)
end

local function UpdateAltRow(row, data)
  local record = data.record
  row.Name:SetText(ns.Account.ClassColor(record) .. record.name .. "|r"
    .. (data.bank and ("  |cffff9a20" .. L["MAIL_GOLD_BANK_TAG"] .. "|r") or ""))
  local money = record.finance and record.finance.money
  row.Gold:SetText(record.manual and ("|cff9d9d9d" .. L["MAIL_MANUAL_CHAR"] .. "|r") or (money and F(money) or "?"))
  row.Remove:SetShown(record.manual == true)
  local _, known = ns.Account.MailName(record)
  row.Waiting:SetText((data.waiting > 0 and string.format(L["MAIL_WAITING_X"], data.waiting) or "")
    .. (data.gold and ((data.waiting > 0 and "  " or "") .. "+" .. ns.Util.FormatMoneyShort(data.gold)) or "")
    .. (known == false and ("  |cffff9a20" .. L["MAIL_NEED_LOGIN"] .. "|r") or ""))
  row.Send:SetText(data.waiting > 0 and string.format(L["MAIL_SEND_ALT"], data.waiting) or L["MAIL_GOLD_SEND_ALT"])
  row.Send:SetShown(data.waiting > 0 or data.gold ~= nil)
  row.Send:SetEnabled(not ns.Mailer.IsBusy())
  -- Merged: a record saved by an older version may list a profession twice.
  local professions = ns.Routes.MergeProfessions(record.professions or {})
  for i, icon in ipairs(row.Icons) do
    local profession = professions[i]
    icon.profession = profession
    if profession then
      icon.Texture:SetTexture(profession.icon)
      icon:Show()
    else
      icon:Hide()
    end
  end
end

local function BuildEditor(parent)
  local e = CreateFrame("Frame", nil, parent)
  e:SetPoint("TOPLEFT", 10, -30)
  e:SetPoint("BOTTOMRIGHT", -10, 64)
  e:Hide()
  e.Title = W.Text(e, "GameFontNormal")
  e.Title:SetPoint("TOPLEFT", 0, 0)
  e.Back = W.Button(e, L["BACK"], 70, 20, function()
    OpenEditor(nil)
  end)
  e.Back:SetPoint("TOPRIGHT", 0, 2)
  local hint = W.Text(e, "GameFontDisableSmall", L["MAIL_ROUTES_HINT"])
  hint:SetPoint("TOPLEFT", e.Title, "BOTTOMLEFT", 0, -6)
  hint:SetPoint("RIGHT", e, "RIGHT", 0, 0)
  hint:SetWordWrap(true)

  e.Box = CreateFrame("EditBox", nil, e, "InputBoxTemplate")
  e.Box:SetSize(170, 20)
  e.Box:SetPoint("TOPLEFT", hint, "BOTTOMLEFT", 6, -8)
  e.Box:SetAutoFocus(false)
  e.Box:SetScript("OnEnterPressed", function(self)
    AddFromText(self:GetText())
    self:ClearFocus()
  end)
  e.Add = W.Button(e, L["MAIL_ROUTE_ADD"], 90, 22, function()
    AddFromText(e.Box:GetText())
  end)
  e.Add:SetPoint("LEFT", e.Box, "RIGHT", 6, 0)
  e.Cursor = W.Button(e, L["MAIL_ROUTE_CURSOR"], 270, 22, AddFromCursor)
  e.Cursor:SetPoint("TOPLEFT", e.Box, "BOTTOMLEFT", -6, -6)
  -- This alt is the enchanter: everything that can be disenchanted goes to it.
  e.Disenchant = W.Checkbox(e, L["MAIL_DISENCHANT"], function()
    return editing ~= nil and ns.Routes.Disenchanter() == editing.key
  end, function(value)
    if editing then
      ns.Routes.SetDisenchanter(editing.key, value)
      Refresh()
    end
  end)
  e.Disenchant:SetPoint("TOPLEFT", e.Cursor, "BOTTOMLEFT", -2, -2)
  W.Tooltip(e.Disenchant, L["MAIL_DISENCHANT"], L["MAIL_DISENCHANT_TIP"])

  -- The list: icons, saved for good. Right-click removes. An item dropped here goes in.
  local listLabel = W.Text(e, "GameFontNormal", L["MAIL_ROUTE_LIST"])
  listLabel:SetPoint("TOPLEFT", e.Disenchant, "BOTTOMLEFT", 2, -6)
  e.List = IconGrid(e, 9, 3, 30, function(item)
    if ruleItem == item.itemID then
      CloseRule()
    end
    ns.Routes.Remove(item.itemID)
    Refresh()
  end, function(item)
    local rule = Panel.RuleText(item.rule)
    return (item.explicit and L["MAIL_ROUTE_FIXED"] or string.format(L["MAIL_ROUTE_LEARNED"], item.count or 0))
      .. "  " .. L["MAIL_ROUTE_REMOVE_TIP"] .. "  " .. L["MAIL_RULE_CLICK_TIP"]
      .. (rule and ("\n" .. rule) or "")
  end, AddFromCursor, function(item)
    OpenRule(item.itemID)
  end)
  e.List:SetPoint("TOPLEFT", listLabel, "BOTTOMLEFT", 0, -4)
  e.Empty = W.Text(e, "GameFontDisableSmall", L["MAIL_ROUTE_EMPTY"])
  e.Empty:SetPoint("TOPLEFT", e.List, "TOPLEFT", 4, -8)
  e.Empty:SetWidth(270)
  e.Empty:SetWordWrap(true)

  -- Your bags. Right-click adds.
  local bagLabel = W.Text(e, "GameFontNormal", L["MAIL_ROUTE_BAG"])
  bagLabel:SetPoint("TOPLEFT", e.List, "BOTTOMLEFT", 0, -10)
  e.Bag = IconGrid(e, 9, 4, 30, function(item)
    AddItem(item.itemID)
  end, function()
    return L["MAIL_ROUTE_ADD_TIP"]
  end, AddFromCursor)
  e.Bag:SetPoint("TOPLEFT", bagLabel, "BOTTOMLEFT", 0, -4)
  e.BagLabel = bagLabel

  -- The rules of one item (a left-click in the list): they take the place of the bag.
  local r = CreateFrame("Frame", nil, e)
  r:SetPoint("TOPLEFT", bagLabel, "TOPLEFT", 0, 0)
  r:SetPoint("BOTTOMRIGHT", e, "BOTTOMRIGHT", 0, 0)
  r:Hide()
  r.Title = W.Text(r, "GameFontNormal")
  r.Title:SetPoint("TOPLEFT", 0, 0)
  r.Title:SetPoint("RIGHT", r, "RIGHT", 0, 0)
  r.Title:SetJustifyH("LEFT")
  r.Title:SetWordWrap(false)
  local function NumberRow(label, anchor)
    local text = W.Text(r, "GameFontHighlightSmall", label)
    text:SetPoint("TOPLEFT", anchor, "BOTTOMLEFT", 0, -8)
    text:SetWidth(220)
    text:SetJustifyH("LEFT")
    text:SetWordWrap(false)
    local box = CreateFrame("EditBox", nil, r, "InputBoxTemplate")
    box:SetSize(60, 20)
    box:SetPoint("LEFT", text, "RIGHT", 10, 0)
    box:SetAutoFocus(false)
    box:SetNumeric(true)
    box:SetMaxLetters(5)
    box:SetScript("OnEnterPressed", SaveRule)
    box:SetScript("OnEscapePressed", box.ClearFocus)
    return text, box
  end
  local keepLabel
  keepLabel, r.Keep = NumberRow(L["MAIL_RULE_KEEP"], r.Title)
  local maxLabel
  maxLabel, r.Max = NumberRow(L["MAIL_RULE_MAX"], keepLabel)
  r.FillLabel, r.Fill = NumberRow(L["MAIL_RULE_FILL"], maxLabel)
  r.Full = W.Checkbox(r, L["MAIL_RULE_FULL"], function()
    return ruleItem ~= nil and (ns.Routes.Rule(ruleItem) or {}).full == true
  end, function() end)
  r.Full:SetPoint("TOPLEFT", r.FillLabel, "BOTTOMLEFT", -4, -4)
  r.Full.Label:SetWidth(270)
  r.Full.Label:SetWordWrap(true)
  r.Full.Label:SetJustifyH("LEFT")
  local ruleHint = W.Text(r, "GameFontDisableSmall", L["MAIL_RULE_HINT"])
  ruleHint:SetPoint("TOPLEFT", r.Full, "BOTTOMLEFT", 4, -6)
  ruleHint:SetPoint("RIGHT", r, "RIGHT", 0, 0)
  ruleHint:SetJustifyH("LEFT")
  ruleHint:SetWordWrap(true)
  r.Save = W.Button(r, L["MAIL_RULE_SAVE"], 100, 22, SaveRule)
  r.Save:SetPoint("TOPLEFT", ruleHint, "BOTTOMLEFT", 0, -8)
  r.Clear = W.Button(r, L["MAIL_RULE_CLEAR"], 100, 22, ClearRule)
  r.Clear:SetPoint("LEFT", r.Save, "RIGHT", 6, 0)
  r.Cancel = W.Button(r, L["BACK"], 70, 22, CloseRule)
  r.Cancel:SetPoint("LEFT", r.Clear, "RIGHT", 6, 0)
  e.Rule = r
  return e
end

local function Build()
  frame = W.Window("AuctionDetonatorMailPanel", L["MAIL_TITLE"])
  ns.Gamepad.Register(frame, { side = true }) -- next to the game's mailbox: the controller comes on R3
  frame:SetSize(330, 540)
  frame:SetFrameStrata("HIGH")
  frame:EnableMouse(true)
  frame:Hide()
  ns.Chrome.AddCornerButtons(frame, frame.CloseButton)

  content = CreateFrame("Frame", nil, frame)
  content:SetAllPoints(frame)
  frame.Content = content
  local main = CreateFrame("Frame", nil, content)
  main:SetPoint("TOPLEFT", 10, -30)
  main:SetPoint("BOTTOMRIGHT", -10, 64)
  frame.Main = main

  local altsLabel = W.Text(main, "GameFontNormal", L["MAIL_ALTS"])
  altsLabel:SetPoint("TOPLEFT", 0, 0)
  -- "+ Character": a character the addon cannot see (another WoW account), by name.
  frame.AddChar = W.Button(main, L["MAIL_ADD_CHAR"], 90, 20, function()
    Panel.AskForCharacter()
  end)
  frame.AddChar:SetPoint("TOPRIGHT", main, "TOPRIGHT", 0, 3)
  W.Tooltip(frame.AddChar, L["MAIL_ADD_CHAR"], L["MAIL_ADD_CHAR_TIP"])
  frame.Alts = W.ScrollList(main, 38, 5, BuildAltRow, UpdateAltRow)
  frame.Alts:SetPoint("TOPLEFT", altsLabel, "BOTTOMLEFT", 0, -4)
  frame.Alts:SetPoint("RIGHT", main, "RIGHT", 0, 0)
  frame.Alts:SetHeight(5 * 38)
  frame.NoAlts = W.Text(main, "GameFontDisableSmall", L["MAIL_NO_ALTS"])
  frame.NoAlts:SetPoint("TOPLEFT", altsLabel, "BOTTOMLEFT", 0, -10)
  frame.NoAlts:SetWidth(300)
  frame.NoAlts:SetWordWrap(true)

  local suggestLabel = W.Text(main, "GameFontNormal", L["MAIL_SUGGESTIONS"])
  suggestLabel:SetPoint("TOPLEFT", frame.Alts, "BOTTOMLEFT", 0, -10)
  frame.Suggestions = W.ScrollList(main, 20, 8, function(row)
    row.Text = W.Text(row, "GameFontHighlightSmall")
    row.Text:SetPoint("LEFT", 2, 0)
    row.Text:SetPoint("RIGHT", row, "RIGHT", -26, 0)
    row.Skip = W.Button(row, "x", 22, 18, function(self)
      local line = self:GetParent().data
      ns.Routes.Skip(line.money and "gold" or line.itemID)
    end)
    row.Skip:SetPoint("RIGHT", -2, 0)
    W.Tooltip(row.Skip, L["MAIL_SKIP_TIP"])
  end, function(row, line)
    if line.money then
      -- The gold over this character's limit, for the bank.
      row.Text:SetText(string.format("%s %s  ->  %s%s|r", L["MAIL_GOLD_EXCESS"], F(line.money),
        ns.Account.ClassColor(line.to), line.to.name))
      return
    end
    local name = ns.Search.NameOf(line.itemID) or ("item:" .. line.itemID)
    row.Text:SetText(string.format("%s x%d  ->  %s%s|r", name, line.count, ns.Account.ClassColor(line.to), line.to.name)
      .. (line.unknown and ("  |cffff9a20" .. L["MAIL_RULE_UNKNOWN"] .. "|r") or ""))
  end)
  frame.Suggestions:SetPoint("TOPLEFT", suggestLabel, "BOTTOMLEFT", 0, -4)
  frame.Suggestions:SetPoint("BOTTOMRIGHT", main, "BOTTOMRIGHT", 0, 78)
  -- Only the rows that fit: the gold limit sits under the list.
  frame.Suggestions:SetScript("OnSizeChanged", function(self)
    self:FitRows()
  end)
  frame.SuggestionsOff = W.Text(main, "GameFontDisableSmall", L["MAIL_SUGGESTIONS_OFF"])
  frame.SuggestionsOff:SetPoint("TOPLEFT", suggestLabel, "BOTTOMLEFT", 0, -8)

  frame.Suggest = W.Checkbox(main, L["OPT_MAIL_SUGGESTIONS"], function()
    return ns.Config.Get("mailSuggestions")
  end, function(value)
    ns.Config.Set("mailSuggestions", value)
    Refresh()
  end)
  frame.Suggest:SetPoint("BOTTOMLEFT", -4, 0)

  -- The gold limit of the character you play. Line 1: the tick and the bank. Line 2: the amount.
  frame.Bank = W.Button(main, L["MAIL_GOLD_PICK_BANK"], 100, 20, function(self)
    Panel.PickBank(self)
  end)
  frame.Bank:SetPoint("BOTTOMRIGHT", main, "BOTTOMRIGHT", 0, 52)
  W.Tooltip(frame.Bank, L["MAIL_GOLD_BANK_TITLE"], L["MAIL_GOLD_BANK_TIP"])
  frame.GoldOn = W.Checkbox(main, L["MAIL_GOLD_SEND"], function()
    local _, on = ns.Routes.GoldKeep(ns.Account.MyKey())
    return on
  end, function(value)
    ns.Routes.SetGoldKeep(ns.Account.MyKey(), frame.GoldKeep:GetCopper(), value)
    if value and not ns.Routes.Bank() then
      SetStatus(L["MAIL_GOLD_NEED_BANK"], 1, 0.3, 0.3)
    end
    Refresh()
  end)
  frame.GoldOn:SetPoint("BOTTOMLEFT", -4, 50)
  frame.GoldOn.Label:SetPoint("RIGHT", frame.Bank, "LEFT", -4, 0)
  frame.GoldOn.Label:SetJustifyH("LEFT")
  frame.GoldOn.Label:SetWordWrap(false)
  W.Tooltip(frame.GoldOn, L["MAIL_GOLD_SEND_TITLE"], L["MAIL_GOLD_SEND_TIP"])
  frame.GoldKeep = W.MoneyInput(main, function(copper)
    ns.Routes.SetGoldKeep(ns.Account.MyKey(), copper)
  end)
  frame.GoldKeep:SetPoint("BOTTOMRIGHT", main, "BOTTOMRIGHT", 0, 26)
  frame.KeepLabel = W.Text(main, "GameFontHighlightSmall", L["MAIL_GOLD_KEEP"])
  frame.KeepLabel:SetPoint("LEFT", main, "BOTTOMLEFT", 2, 37)
  frame.KeepLabel:SetPoint("RIGHT", frame.GoldKeep, "LEFT", -4, 0)
  frame.KeepLabel:SetJustifyH("LEFT")
  frame.KeepLabel:SetWordWrap(false)
  -- The character you play is the bank: it keeps the gold, it has no limit.
  frame.GoldIsBank = W.Text(main, "GameFontDisableSmall", L["MAIL_GOLD_IS_BANK"])
  frame.GoldIsBank:SetPoint("LEFT", main, "BOTTOMLEFT", 2, 37)
  frame.GoldIsBank:SetPoint("RIGHT", main, "RIGHT", 0, 0)
  frame.GoldIsBank:SetJustifyH("LEFT")
  frame.GoldIsBank:SetWordWrap(false)
  frame.GoldIsBank:Hide()

  frame.Editor = BuildEditor(content)

  frame.SendAll = W.Button(content, "", 310, 30, function()
    if ns.Mailer.IsBusy() then
      ns.Mailer.SendNext()
    else
      ns.Mailer.Start(frame.plan or ns.Routes.Plan())
    end
    Refresh()
  end)
  frame.SendAll:SetPoint("BOTTOMLEFT", 10, 10)
  W.Tooltip(frame.SendAll, L["MAIL_SEND_ALL_TITLE"], L["MAIL_SEND_ALL_TIP"])
  frame.Status = W.Text(content, "GameFontNormalSmall")
  frame.Status:SetPoint("BOTTOMLEFT", frame.SendAll, "TOPLEFT", 2, 4)
  frame.Status:SetPoint("RIGHT", content, "RIGHT", -10, 0)
  frame.Status:SetWordWrap(true)

  frame:SetScript("OnShow", function()
    OpenEditor(nil)
  end)
end

-- Next to the Auction Detonator mail window or the Goblin Inbox when one is open, else next to the mailbox.
function Panel.Dock()
  if not frame then
    return
  end
  local inbox = ns.InboxWindow and ns.InboxWindow.GetFrame()
  local ours = ns.MailWindow and ns.MailWindow.GetFrame()
  frame:ClearAllPoints()
  if ours and ours:IsShown() then
    frame:SetPoint("TOPLEFT", ours, "TOPRIGHT", 4, 0)
  elseif inbox and inbox:IsShown() then
    frame:SetPoint("TOPLEFT", inbox, "TOPRIGHT", 4, 0)
  elseif MailFrame then
    frame:SetPoint("TOPLEFT", MailFrame, "TOPRIGHT", 4, 0)
  else
    frame:SetPoint("CENTER")
  end
end

-- The content back in its own window (the WoW mailbox layout).
local function Unembed()
  if content and content:GetParent() ~= frame then
    content:SetParent(frame)
    content:ClearAllPoints()
    content:SetAllPoints(frame)
    W.ApplyFlatTheme(content, true)
  end
  Panel.embedded = false
end

function Panel.Show()
  if not ns.Features.IsOn("goblinMail") then
    return
  end
  if not frame then
    Build()
  end
  Unembed()
  Panel.Dock()
  frame:Show()
  Refresh()
end

-- Inside the Auction Detonator mail window (its Goblin Mail tab): the same alts, letters and routes,
-- no window of its own.
function Panel.Embed(host)
  if not frame then
    Build()
  end
  frame:Hide()
  content:SetParent(host)
  content:ClearAllPoints()
  content:SetPoint("TOPLEFT", host, "TOPLEFT", 0, 20) -- its parts start 30 below the top (a title bar)
  content:SetPoint("BOTTOMRIGHT", host, "BOTTOMRIGHT", 0, 0)
  content:Show()
  W.ApplyFlatTheme(content, true)
  Panel.embedded = true
  OpenEditor(nil)
end

function Panel.GetContent()
  return content
end

function Panel.GetFrame()
  return frame
end

ns.Events.OnGame("MAIL_SHOW", function()
  -- With the Auction Detonator mail window it opens from its "Alts and routes" button.
  if ns.enabled and not (ns.MailWindow and ns.MailWindow.IsOurs()) then
    Panel.Show()
  end
end)

-- The panel lives only while the mailbox is open. Walking away closes the mailbox: depending on
-- the game version that comes as MAIL_CLOSED, as an "interaction ended" event, or only as the
-- mail window hiding. All three close the panel.
local function Close()
  if frame then
    frame:Hide()
  end
end
Panel.Close = Close

ns.Events.OnGame("MAIL_CLOSED", Close)
ns.Events.OnGame("PLAYER_INTERACTION_MANAGER_FRAME_HIDE", function(_, kind)
  local types = Enum and Enum.PlayerInteractionType
  if types and types.MailInfo and ns.Compat.Plain(kind) == types.MailInfo then
    Close()
  end
end)

local hooked = false
ns.Events.OnGame("MAIL_SHOW", function()
  if not hooked and MailFrame and MailFrame.HookScript then
    hooked = true
    MailFrame:HookScript("OnHide", Close)
  end
end)

ns.Events.OnGame("BAG_UPDATE_DELAYED", Refresh)
ns.Events.OnGame("PLAYER_MONEY", Refresh) -- the gold over the limit changes with your gold
ns.Events.On("RoutesChanged", Refresh)
ns.Events.OnGame("BAG_UPDATE_DELAYED", function()
  if editing then
    Refresh()
  end
end)
ns.Events.On("MailerChanged", Refresh)
ns.Events.On("MailerFailed", function(record)
  if frame then
    SetStatus(string.format(L["MAIL_FAILED"], record and record.name or "?"), 1, 0.3, 0.3)
    Refresh()
  end
end)
ns.Events.On("MailerDone", function(sent)
  if frame then
    SetStatus(string.format(L[sent == 1 and "MAIL_DONE_ONE" or "MAIL_DONE"], sent), 0.2, 1, 0.2)
    Refresh()
  end
end)
