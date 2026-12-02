-- Auction Detonator: the Goblin Workshop (Crafting/Workshop.lua). Since 13/11/2026 it is the
-- "Workshop" tab of the crafting window (UI/CraftPanel.lua: one window for the level route and the
-- Workshop, Furi3nt's idea); `frame` here is that tab's page. Top: what the button does
-- (craft the list, disenchant, or both). The list: each recipe you sent with "+" (ready / to craft;
-- click: how many to have; x: take it out), then each item of your bags you can disenchant (click:
-- tick or untick it; right-click: never show it again). Under the list: the materials still to buy
-- (Buy materials, with the auction house open) and Clear all. Bottom: one big button that does the
-- next step, one click each.
-- Open it with /adeto workshop, from the minimap menu, the Professions tab, or the Workshop tab of
-- the window next to a profession.
--
-- 13/11/2026 (Furi3nt's idea, the owner's decision): the Workshop is the one place for the crafts
-- you send with "+". Before, the same list also showed in a Queue view of the Professions tab and
-- in a Queue tab of the craft panel; both are gone, and what only they had (take a recipe out, how
-- many to have, buy the materials, clear, "Only when it pays") is here. So is what the Queue view
-- got on 12/11/2026: each recipe's Rules (the least one craft must pay, the most at a
-- time; "below min" when held by them), the boxes Add intermediates and Use what my alts have (the
-- Level up's setting), "for X, on <alt>" on an intermediate, and what the alts have of a material.
local _, ns = ...

local Win = {}
ns.WorkshopWindow = Win

local L = ns.L
local W = ns.Widgets
local F = ns.Util.FormatMoney
local Plain = ns.Compat.Plain

local frame
local ROW = 24
local RULES_ICON = "Interface\\Buttons\\UI-OptionsButton" -- the game's small gear
local RULES_SIZE = 16

local function SetStatus(text, r, g, b)
  frame.Status:SetText(text or "")
  frame.Status:SetTextColor(r or 1, g or 0.82, b or 0)
end

local function ItemIcon(itemID)
  local basics = itemID and ns.Compat.GetItemBasics(itemID)
  return basics and basics.icon or ns.Compat.ItemIcon(itemID) or 134400
end

-- The crafts of the list: the ones to craft now (Workshop.CraftSteps, what the button does), then
-- the recipes with nothing to craft (idle: you have enough, or held: it does not pay), so every
-- recipe you sent stays in sight and can be changed or taken out.
-- Each row also says what its queue line says: what an intermediate is made for (forNames), the alt
-- that makes it (on), and its own rules (minProfit, maxRun).
function Win.CraftRows()
  local rows, crafting, lines = {}, {}, ns.CraftQueue.Lines()
  local byID = {}
  for _, line in ipairs(lines) do
    byID[line.recipeID] = line
  end
  local function WithLine(row)
    local line = byID[row.recipeID]
    if line then
      row.forNames, row.on, row.minProfit, row.maxRun = line.forNames, line.on, line.minProfit, line.maxRun
    end
    return row
  end
  for _, step in ipairs(ns.Workshop.CraftSteps()) do
    crafting[step.recipeID] = true
    rows[#rows + 1] = WithLine(step)
  end
  for _, line in ipairs(lines) do
    if not crafting[line.recipeID] then
      rows[#rows + 1] = WithLine({ kind = "craft", idle = true, held = line.held, recipeID = line.recipeID,
        name = line.name, profession = line.profession, output = line.output, count = 0, ready = 0, known = true,
        reagents = line.reagents })
    end
  end
  return rows
end

-- " (alts 46)": what the alts have of a material (it comes by mail; taken off the list only with
-- the box Use what my alts have). "" when they have none.
function Win.AltsNote(onAlts)
  if (onAlts or 0) <= 0 then
    return ""
  end
  return " |cff9d9d9d(" .. string.format(L["QUEUE_ALTS_SHORT"], onAlts) .. ")|r"
end

-- The materials the crafts still need, one text line each: "Linen Cloth x12 (alts 46)".
function Win.MaterialLines()
  local ah, vendor = ns.CraftQueue.ShoppingLines(ns.CraftQueue.Lines())
  local out = {}
  for _, list in ipairs({ ah, vendor }) do
    for _, line in ipairs(list) do
      out[#out + 1] = (ns.Search.NameOf(line.itemID) or ("item:" .. line.itemID)) .. " x" .. line.qty
        .. (line.total and ("  " .. F(line.total)) or "") .. Win.AltsNote(line.onAlts)
    end
  end
  return out
end

-- The rules of a line in words: "Only when one craft pays at least 1g. At most 5 crafts at a time."
function Win.RulesText(line)
  local parts = {}
  if line.minProfit then
    parts[#parts + 1] = string.format(L["QUEUE_RULE_MIN"], F(line.minProfit))
  end
  if line.maxRun then
    parts[#parts + 1] = string.format(L["QUEUE_RULE_MAX"], line.maxRun)
  end
  return #parts > 0 and table.concat(parts, " ") or L["QUEUE_RULES_NONE"]
end

-- The Rules button of a craft row: the minimum profit of one craft (gold; empty: the box Only when
-- it pays), then the most crafts at a time (empty: no limit).
function Win.AskRules(line)
  if not (line and line.recipeID) then
    return
  end
  local recipeID = line.recipeID
  ns.Dialogs.AskMoney(string.format(L["QUEUE_MIN_PROFIT_PROMPT"], line.name or "?"), line.minProfit, function(copper)
    -- The minimum is saved now: a Cancel on the next question keeps it (and the old most at a time).
    local entry = ns.CraftQueue.Get(recipeID)
    ns.CraftQueue.SetRules(recipeID, copper, entry and entry.maxRun)
    local ask = ns.Dialogs.Choice(string.format(L["QUEUE_MAX_RUN_PROMPT"], line.name or "?"), true, OKAY, CANCEL,
      function(text)
        ns.CraftQueue.SetRules(recipeID, copper, tonumber(text))
      end)
    ask.Box:SetText(line.maxRun and tostring(line.maxRun) or "")
    ask.Box:HighlightText()
  end, true)
end

-- The shopping run of the Workshop's materials (Trade/ShoppingRun.lua): its own, never another screen's.
local RUN_OWNER = "queue"

-- The line under the list and the Buy button: what the crafts still need from the auction house.
function Win.UpdateBuy()
  if not frame then
    return
  end
  local ah, vendor = ns.CraftQueue.ShoppingLines(ns.CraftQueue.Lines())
  local cost = 0
  for _, line in ipairs(ah) do
    cost = cost + (line.total or 0)
  end
  frame.Clear:SetEnabled(#ns.CraftQueue.Lines() > 0)
  local done, total, spent = ns.ShoppingRun.Progress(RUN_OWNER)
  if ns.ShoppingRun.IsActive(RUN_OWNER) then
    frame.Buy:SetText(L["WORK_BUY_NEXT"])
    frame.Buy:SetEnabled(ns.ahOpen == true)
    frame.Mats:SetText(string.format(L[total == 1 and "PROF_RUN_PROGRESS_ONE" or "PROF_RUN_PROGRESS"], done, total, F(spent)))
    return
  end
  frame.Buy:SetText(L["WORK_BUY"])
  frame.Buy:SetEnabled(#ah > 0 and ns.ahOpen == true)
  local notes = {}
  if #ah > 0 then
    notes[#notes + 1] = string.format(L[#ah == 1 and "QUEUE_BUY_AH_ONE" or "QUEUE_BUY_AH"], #ah, F(cost))
    if not ns.ahOpen then
      notes[#notes + 1] = L["WORK_BUY_CLOSED"]
    end
  end
  if #vendor > 0 then
    notes[#notes + 1] = string.format(L[#vendor == 1 and "PROF_VENDOR_ITEMS_ONE" or "PROF_VENDOR_ITEMS"], #vendor)
  end
  frame.Mats:SetText(table.concat(notes, "  "))
end

-- MUST run from a click: buys the next line of what the crafts need (the auction house open).
function Win.BuyKey()
  if not (frame and ns.ahOpen) then
    return
  end
  if not ns.ShoppingRun.IsActive(RUN_OWNER) then
    local ah = ns.CraftQueue.ShoppingLines(ns.CraftQueue.Lines())
    local lines = {}
    for _, line in ipairs(ah) do
      if line.unit then
        lines[#lines + 1] = line
      end
    end
    if #lines == 0 then
      return
    end
    ns.ShoppingRun.Start(lines, nil, RUN_OWNER)
  end
  ns.ShoppingRun.Next()
  Win.UpdateBuy()
end

-- "Clear all": asks first. On yes, the purchase of the materials stops (its lines came from the old
-- list) and every recipe leaves the Workshop.
function Win.AskClear()
  local count = #ns.CraftQueue.Lines()
  if count == 0 then
    return nil
  end
  ns.Dialogs.Confirm(string.format(L["QUEUE_CLEAR_ALL_CONFIRM"], count), function()
    ns.ShoppingRun.Stop(RUN_OWNER)
    ns.CraftQueue.Clear()
    Win.Refresh()
  end)
  return true
end

-- A click on a craft row: how many you want to have (the whole account counts).
function Win.AskTarget(step)
  if not (step and step.recipeID) then
    return
  end
  ns.Dialogs.Ask(string.format(L["QUEUE_TARGET_PROMPT"], step.name or "?"), function(text)
    ns.CraftQueue.SetTarget(step.recipeID, tonumber(text))
  end)
end

-- The list: the crafts first, then the disenchants (each part only when it is turned on). The
-- crafts go under a title per profession, the disenchants under their own (Furi3nt's idea,
-- 13/11/2026): { kind = "header", name }. The order of the crafts is the button's own.
function Win.Rows()
  local rows = {}
  if ns.Workshop.DoCraft() then
    local byProfession, order = {}, {}
    for _, step in ipairs(Win.CraftRows()) do
      local profession = step.profession or "?"
      if not byProfession[profession] then
        byProfession[profession] = {}
        order[#order + 1] = profession
      end
      table.insert(byProfession[profession], step)
    end
    for _, profession in ipairs(order) do
      rows[#rows + 1] = { kind = "header", name = profession }
      for _, step in ipairs(byProfession[profession]) do
        rows[#rows + 1] = step
      end
    end
  end
  if ns.Workshop.DoDisenchant() then
    local steps = ns.Workshop.DisenchantSteps()
    if #steps > 0 then
      rows[#rows + 1] = { kind = "header", name = L["WORK_DO_DE"] }
    end
    for _, step in ipairs(steps) do
      rows[#rows + 1] = step
    end
  end
  return rows
end

function Win.Refresh()
  if not (frame and frame:IsShown()) then
    return
  end
  local rows = Win.Rows()
  frame.List:SetData(rows, true)
  frame.Empty:SetShown(#rows == 0)
  local crafts, items, value = 0, 0, 0
  for _, row in ipairs(rows) do
    if row.kind == "craft" and row.known then
      crafts = crafts + row.count
    elseif row.kind == "disenchant" and row.picked then
      items = items + 1
      value = value + (row.candidate.deValue and ns.Pricing.Net(row.candidate.deValue) or 0)
    end
  end
  frame.Summary:SetText(string.format(L["WORK_SUMMARY"],
    string.format(L[crafts == 1 and "WORK_CRAFTS_ONE" or "WORK_CRAFTS_X"], crafts),
    string.format(L[items == 1 and "WORK_DISENCHANTS_ONE" or "WORK_DISENCHANTS_X"], items), F(value)))
  frame.NotKnown:SetShown(ns.Workshop.DoDisenchant() and not ns.Destroy.Known())
  frame.OnlyProfit:SetChecked(ns.CraftQueue.OnlyProfit())
  frame.Intermediates:SetChecked(ns.CraftQueue.OpenIntermediates())
  frame.UseAlts:SetChecked(ns.Config.Get("craftUseAlts") == true)
  Win.UpdateBuy()
  -- Tick all, Untick all: each one works only when it has something to do.
  local all = ns.Workshop.AllPicked()
  frame.PickAll:SetShown(all ~= nil)
  frame.PickNone:SetShown(all ~= nil)
  frame.PickAll:SetEnabled(all == false)
  frame.PickNone:SetEnabled(items > 0)
  if ns.Compat.InCombat() then
    frame.Combat:Show()
    return
  end
  frame.Combat:Hide()
  ns.Workshop.AttachButton(frame.ButtonHost)
end

-- A recipe nobody of the account knows (the level route queues the ones you will learn on the
-- way): that it is not learned, and where to learn it (the game's table and the trainers and vendors
-- you saw: UI/RecipeBook.lua Source).
function Win.LearnLines(step)
  local lines = { L["RCARD_NOT_KNOWN"] }
  local source = ns.RecipeBook and ns.RecipeBook.Source and ns.RecipeBook.Source(step.recipeID) or {}
  if source.kind == "trainer" then
    -- Who and where (Engine/Leveling.lua Teacher): the trainer that showed it, or what is known.
    for _, line in ipairs(ns.Leveling.LearnLines(step.recipeID)) do
      lines[#lines + 1] = line
    end
  elseif source.kind == "pattern" then
    lines[2] = string.format(L["RCARD_LEARN_PATTERN"], source.shop and source.shop.name or "?",
      ns.Util.FormatMoney(source.price or 0))
  elseif source.kind == "item" then
    lines[2] = L["RCARD_LEARN_ITEM"]
  end
  return lines
end

local function CraftTooltip(owner, step)
  GameTooltip:SetOwner(owner, "ANCHOR_RIGHT")
  if step.output then
    GameTooltip:SetItemByID(step.output)
  else
    GameTooltip:SetText(step.name or "?", 1, 0.82, 0)
  end
  GameTooltip:AddLine(" ")
  GameTooltip:AddLine(string.format(L["CRAFTP_TT_RECIPE"], step.name or "?"), 1, 0.82, 0)
  for _, reagent in ipairs(step.reagents or {}) do
    local have = (C_Item and C_Item.GetItemCount and Plain(C_Item.GetItemCount(reagent[1])))
      or (GetItemCount and Plain(GetItemCount(reagent[1]))) or 0
    local need = reagent[2] * step.count
    -- Missing here and an alt has it: "(alts 46)" (mail it over).
    local alts = have < need and Win.AltsNote(ns.Inventory.OnAlts(reagent[1])) or ""
    GameTooltip:AddDoubleLine(string.format("|T%s:14:14|t %s x%d", tostring(ItemIcon(reagent[1])),
      ns.Search.NameOf(reagent[1]) or ("item:" .. reagent[1]), reagent[2]) .. alts,
      (have >= need and "|cff40ff40" or "|cffff6060") .. have .. "|r / " .. need, 1, 1, 1, 1, 1, 1)
  end
  if step.minProfit or step.maxRun then
    GameTooltip:AddLine(Win.RulesText(step), 1, 0.82, 0, true)
  end
  if not step.known and step.on then
    GameTooltip:AddLine(L["WORK_NOT_YOURS"], 1, 0.5, 0.2, true)
  elseif not step.known then
    for _, line in ipairs(Win.LearnLines(step)) do
      GameTooltip:AddLine(line, 1, 0.5, 0.2, true)
    end
  elseif step.held == "profit" then
    GameTooltip:AddLine(L["QUEUE_ONLY_PROFIT_TIP"], 1, 0.5, 0.2, true)
  elseif step.ready < step.count then
    GameTooltip:AddLine(L["WORK_MISSING_TIP"], 1, 0.5, 0.2, true)
  end
  GameTooltip:AddLine(L["WORK_ROW_TIP"], 0.6, 0.6, 0.6, true)
  GameTooltip:Show()
end

local SHORT = { de = "VERDICT_SHORT_DE", ah = "VERDICT_SHORT_AH", vendor = "VERDICT_SHORT_VENDOR" }

local function DisenchantTooltip(owner, candidate)
  GameTooltip:SetOwner(owner, "ANCHOR_RIGHT")
  if candidate.link then
    GameTooltip:SetHyperlink(candidate.link)
  else
    GameTooltip:SetItemByID(candidate.itemID)
  end
  GameTooltip:AddLine(" ")
  local function Money(value)
    return value and value > 0 and F(value) or "|cff666666-|r"
  end
  GameTooltip:AddDoubleLine(L["WORK_DE_VALUE"], Money(candidate.deValue and ns.Pricing.Net(candidate.deValue)),
    1, 0.82, 0, 1, 1, 1)
  GameTooltip:AddDoubleLine(L["WORK_AH_VALUE"], Money(candidate.ahValue), 1, 0.82, 0, 1, 1, 1)
  GameTooltip:AddDoubleLine(L["WORK_VENDOR_VALUE"], Money(candidate.vendor), 1, 0.82, 0, 1, 1, 1)
  -- The verdict's words (the item tooltip says the same): kept for the queue, or about the same.
  if candidate.keep and candidate.keepFor then
    GameTooltip:AddLine(string.format(L["VERDICT_KEEP"], candidate.keepFor.need or 0), 1, 0.5, 0.2, true)
  elseif candidate.tie and candidate.tieWith then
    GameTooltip:AddLine(string.format(L["VERDICT_TIE"], L[SHORT[candidate.better] or "VERDICT_SHORT_DE"],
      L[SHORT[candidate.tieWith] or "VERDICT_SHORT_DE"]), 1, 0.82, 0, true)
  end
  GameTooltip:AddLine(L["WORK_DE_ROW_TIP"], 0.6, 0.6, 0.6, true)
  GameTooltip:Show()
end

local BETTER = { de = "WORK_BETTER_DE", ah = "WORK_BETTER_AH", vendor = "WORK_BETTER_VENDOR", keep = "WORK_BETTER_KEEP" }

local function Build()
  -- The page of the Workshop tab: the window, its title bar, its place and Esc are the crafting
  -- window's (UI/CraftPanel.lua). In combat the secure button already let go of it: it still moves.
  frame = ns.CraftPanel.WorkshopPage()

  -- What the button does: craft the queue, disenchant, or both.
  frame.DoCraft = W.Checkbox(frame, L["WORK_DO_CRAFT"], ns.Workshop.DoCraft, ns.Workshop.SetDoCraft)
  frame.DoCraft:SetPoint("TOPLEFT", 10, -28)
  W.Tooltip(frame.DoCraft, L["WORK_DO_CRAFT"], L["WORK_DO_CRAFT_TIP"])
  frame.DoDisenchant = W.Checkbox(frame, L["WORK_DO_DE"], ns.Workshop.DoDisenchant, ns.Workshop.SetDoDisenchant)
  frame.DoDisenchant:SetPoint("LEFT", frame.DoCraft, "RIGHT", 150, 0)
  W.Tooltip(frame.DoDisenchant, L["WORK_DO_DE"], L["WORK_DO_DE_TIP"])
  -- Crafts that lose gold wait (the list's own option).
  frame.OnlyProfit = W.Checkbox(frame, L["QUEUE_ONLY_PROFIT"], ns.CraftQueue.OnlyProfit, ns.CraftQueue.SetOnlyProfit)
  frame.OnlyProfit:SetPoint("TOPLEFT", 10, -50)
  W.Tooltip(frame.OnlyProfit, L["QUEUE_ONLY_PROFIT"], L["QUEUE_ONLY_PROFIT_TIP"])
  -- Next to it: what the account makes cheaper than it buys comes in with the recipe.
  frame.Intermediates = W.Checkbox(frame, L["QUEUE_INTERMEDIATES"], ns.CraftQueue.OpenIntermediates,
    ns.CraftQueue.SetOpenIntermediates)
  frame.Intermediates:SetPoint("TOPLEFT", frame.DoDisenchant, "TOPLEFT", 0, -22)
  frame.Intermediates.Label:SetFontObject(W.FontFor("GameFontHighlightSmall"))
  W.Tooltip(frame.Intermediates, L["QUEUE_INTERMEDIATES"], L["QUEUE_INTERMEDIATES_TIP"])
  -- Under them, the same setting as the Level up's box: take off what the alts have (it comes by mail).
  frame.UseAlts = W.Checkbox(frame, L["PROF_USE_ALTS"], function()
    return ns.Config.Get("craftUseAlts") == true
  end, function(value)
    ns.Config.Set("craftUseAlts", value)
    Win.Refresh()
  end)
  frame.UseAlts:SetPoint("TOPLEFT", 10, -72)
  W.Tooltip(frame.UseAlts, L["PROF_USE_ALTS"], L["PROF_USE_ALTS_TIP"])
  frame.Summary = W.Text(frame, "GameFontNormal")
  frame.Summary:SetPoint("TOPLEFT", 14, -100)
  frame.Summary:SetWidth(352)
  frame.Summary:SetWordWrap(true)
  frame.NotKnown = W.Text(frame, "GameFontRedSmall", L["WORK_NO_DISENCHANT"])
  frame.NotKnown:SetPoint("TOPLEFT", frame.Summary, "BOTTOMLEFT", 0, -2)
  frame.NotKnown:SetWidth(352)

  -- Bottom up: status, hint, the button; the list takes the rest.
  frame.Status = W.Text(frame, "GameFontNormalSmall")
  frame.Status:SetPoint("BOTTOMLEFT", 14, 10)
  frame.Status:SetWidth(352)
  W.OneLine(frame.Status) -- two lines ran over the hint
  frame.ButtonHost = CreateFrame("Frame", nil, frame)
  frame.ButtonHost:SetSize(300, 32)
  frame.ButtonHost:SetPoint("BOTTOM", 0, 50)
  frame.Hint = W.Text(frame, "GameFontDisableSmall", L["WORK_HINT"], "CENTER")
  frame.Hint:SetPoint("TOP", frame.ButtonHost, "BOTTOM", 0, -4)
  frame.Hint:SetWidth(352)
  frame.Hint:SetWordWrap(true)
  -- Over the button: the mouse wheel (it presses the button). Over that, under the list: Tick all
  -- and Untick all, two buttons (11/11/2026; one small link did both before, and few saw it).
  frame.Wheel = W.Checkbox(frame, L["WORK_WHEEL"], ns.Workshop.Wheel, ns.Workshop.SetWheel)
  frame.Wheel:SetPoint("BOTTOMLEFT", frame.ButtonHost, "TOPLEFT", -30, 4)
  W.Tooltip(frame.Wheel, L["WORK_WHEEL"], L["WORK_WHEEL_TIP"])
  frame.PickNone = W.Button(frame, L["WORK_PICK_NONE"], 90, 22, function()
    ns.Workshop.PickAll(false)
  end)
  frame.PickNone:SetPoint("BOTTOMRIGHT", frame.ButtonHost, "TOPRIGHT", 30, 32)
  frame.PickAll = W.Button(frame, L["WORK_PICK_ALL"], 90, 22, function()
    ns.Workshop.PickAll(true)
  end)
  frame.PickAll:SetPoint("RIGHT", frame.PickNone, "LEFT", -6, 0)
  -- Over those: what the crafts still need from the auction house, Buy materials (one click per
  -- line, with the auction house open) and Clear all (far from Buy: never one for the other).
  frame.Buy = W.Button(frame, L["WORK_BUY"], 170, 22, Win.BuyKey)
  frame.Buy.style = "primary"
  frame.Buy:SetPoint("BOTTOMLEFT", frame.ButtonHost, "TOPLEFT", -30, 58)
  W.Tooltip(frame.Buy, L["WORK_BUY"], L["WORK_BUY_TIP"])
  frame.Clear = W.Button(frame, L["QUEUE_CLEAR_ALL"], 100, 22, function()
    Win.AskClear()
  end)
  frame.Clear:SetPoint("BOTTOMRIGHT", frame.ButtonHost, "TOPRIGHT", 30, 58)
  W.Tooltip(frame.Clear, L["QUEUE_CLEAR_ALL"], L["QUEUE_CLEAR_ALL_TIP"])
  frame.Mats = W.Text(frame, "GameFontHighlightSmall")
  frame.Mats:SetPoint("BOTTOMLEFT", frame.ButtonHost, "TOPLEFT", -26, 86)
  frame.Mats:SetWidth(352)
  W.OneLine(frame.Mats)
  -- The mouse over that line: each material, and what the alts have of it.
  frame.MatsHover = CreateFrame("Frame", nil, frame)
  frame.MatsHover:SetAllPoints(frame.Mats)
  frame.MatsHover:EnableMouse(true)
  W.Tooltip(frame.MatsHover, L["QUEUE_MATERIALS"], function()
    local lines = Win.MaterialLines()
    return #lines > 0 and table.concat(lines, "\n") or nil
  end)
  frame.Combat = W.Text(frame, "GameFontRedSmall", L["WORK_COMBAT"], "CENTER")
  frame.Combat:SetPoint("CENTER", frame.ButtonHost, "CENTER")
  frame.Combat:Hide()

  frame.List = W.ScrollList(frame, ROW, 14, function(row)
    row.Check = row:CreateTexture(nil, "OVERLAY")
    row.Check:SetSize(16, 16)
    row.Check:SetPoint("LEFT", 0, 0)
    row.Check:SetTexture("Interface\\Buttons\\UI-CheckBox-Check")
    row.Icon = row:CreateTexture(nil, "ARTWORK")
    row.Icon:SetSize(20, 20)
    row.Icon:SetPoint("LEFT", 18, 0)
    row.Name = W.ItemText(row, "GameFontHighlightSmall")
    row.Name:SetPoint("LEFT", row.Icon, "RIGHT", 4, 0)
    row.Name:SetWidth(190)
    row.Name:SetWordWrap(false)
    row.Info = W.Text(row, "GameFontHighlightSmall", nil, "RIGHT")
    row.Info:SetPoint("RIGHT", -4, 0)
    row.Info:SetWidth(110)
    -- A craft: "x" takes the recipe out of the Workshop.
    row.Remove = W.Button(row, "x", 18, 18, function(self)
      local step = self:GetParent().data
      if step and step.kind == "craft" and step.recipeID then
        ns.CraftQueue.Remove(step.recipeID)
      end
    end)
    row.Remove:SetPoint("RIGHT", -2, 0)
    -- A craft: its rules (the least one craft must pay, the most crafts at a time). A small gear,
    -- no text: the word "Rules" made the button wider than its place and it covered the count
    -- (13/11/2026). Gold when the recipe has rules of its own; the words are in its tooltip.
    row.Rules = CreateFrame("Button", nil, row)
    row.Rules:SetSize(RULES_SIZE, RULES_SIZE)
    row.Rules.Icon = row.Rules:CreateTexture(nil, "ARTWORK")
    row.Rules.Icon:SetAllPoints()
    row.Rules.Icon:SetTexture(RULES_ICON)
    row.Rules:SetHighlightTexture("Interface\\Buttons\\ButtonHilight-Square", "ADD")
    row.Rules:SetScript("OnClick", function(self)
      local step = self:GetParent().data
      if step and step.kind == "craft" then
        Win.AskRules(step)
      end
    end)
    row.Rules:SetPoint("RIGHT", row.Remove, "LEFT", -4, 0)
    W.Tooltip(row.Rules, L["QUEUE_RULES"], function()
      local step = row.data
      return L["QUEUE_RULES_TIP"] .. (step and step.kind == "craft" and ("\n\n" .. Win.RulesText(step)) or "")
    end)
    row:SetScript("OnClick", function(self, mouse)
      local step = self.data
      if step and step.kind == "header" then
        return
      end
      if step and step.kind == "craft" then
        if mouse ~= "RightButton" then
          Win.AskTarget(step)
        end
        return
      end
      if not step or step.kind ~= "disenchant" then
        return
      end
      if mouse == "RightButton" then
        ns.Destroy.Ignore(step.candidate.itemID)
      else
        ns.Workshop.TogglePick(step.candidate)
      end
    end)
    row:SetScript("OnEnter", function(self)
      local step = self.data
      if step and step.kind == "craft" then
        CraftTooltip(self, step)
      elseif step and step.kind == "disenchant" then
        DisenchantTooltip(self, step.candidate)
      end
    end)
    row:SetScript("OnLeave", function()
      GameTooltip:Hide()
    end)
  end, function(row, step)
    local craft = step.kind == "craft"
    row.Remove:SetShown(craft)
    row.Rules:SetShown(craft)
    row.Info:ClearAllPoints()
    local header = step.kind == "header"
    -- A craft: the count ends left of the gear, whatever the widths of the gear and the "x".
    if craft then
      row.Info:SetPoint("RIGHT", row.Rules, "LEFT", -6, 0)
    else
      row.Info:SetPoint("RIGHT", -4, 0)
    end
    row.Info:SetWidth(craft and 92 or 110) -- "nessun profitto", "pas de profit" fit
    row.Icon:SetShown(not header)
    row.Name:ClearAllPoints()
    row.Name:SetPoint("LEFT", header and row or row.Icon, header and "LEFT" or "RIGHT", 4, 0)
    row.Name:SetWidth(header and 300 or craft and 160 or 190)
    if header then
      -- A title: the profession of the crafts under it, or "Disenchant".
      row.Check:Hide()
      row.Name:SetText("|cffffcc33" .. (step.name or "?") .. "|r")
      row.Info:SetText("")
    elseif craft then
      row.Check:Hide()
      row.Icon:SetTexture(ItemIcon(step.output))
      row.Icon:SetDesaturated(not step.known or step.idle == true)
      -- Its profession is the title above; after the name: what an intermediate is made for, and
      -- the alt that makes it.
      local notes = {}
      if step.forNames then
        notes[#notes + 1] = string.format(L["QUEUE_FOR"], step.forNames)
      end
      if step.on then
        notes[#notes + 1] = string.format(L["QUEUE_ON"], step.on)
      end
      row.Name:SetText((step.known and "" or "|cff888888") .. (step.name or "?")
        .. (#notes > 0 and ("  |cffaaaaaa" .. table.concat(notes, ", ") .. "|r") or ""))
      -- A recipe with rules of its own: the gear in gold (the words in its tooltip); else grey.
      if step.minProfit or step.maxRun then
        row.Rules.Icon:SetVertexColor(1, 0.82, 0, 1)
      else
        row.Rules.Icon:SetVertexColor(0.6, 0.6, 0.6, 1)
      end
      if not step.known then
        -- An alt knows it ("alt", its name after the recipe's), or nobody does yet ("learn").
        row.Info:SetText("|cff888888" .. L[step.on and "WORK_ALT" or "WORK_LEARN"] .. "|r")
      elseif step.held == "minimum" then
        row.Info:SetText("|cff888888" .. L["QUEUE_HELD_MIN"] .. "|r") -- it pays less than its rule
      elseif step.held then
        row.Info:SetText("|cff888888" .. L["QUEUE_HELD"] .. "|r") -- it does not pay: it waits
      elseif step.idle then
        row.Info:SetText("|cff40ff40OK|r") -- you have as many as you want
      else
        row.Info:SetText((step.ready > 0 and "|cff40ff40" or "|cffff6060") .. step.ready .. "|r / " .. step.count)
      end
    else
      local c = step.candidate
      row.Check:Show()
      row.Check:SetAlpha(step.picked and 1 or 0.15)
      row.Icon:SetTexture(c.icon or 134400)
      row.Icon:SetDesaturated(not step.picked)
      row.Name:SetText(c.name .. (c.count > 1 and (" x" .. c.count) or ""))
      -- What pays the most, by the verdict: kept for the queue in orange, disenchant in green.
      local better = c.keep and "keep" or c.better
      row.Info:SetText(((c.deValue and F(ns.Pricing.Net(c.deValue))) or "-") .. "  "
        .. (better == "de" and "|cff40ff40" or better == "keep" and "|cffff8020" or "|cffffd100")
        .. L[BETTER[better] or "WORK_BETTER_DE"] .. "|r")
    end
  end)
  frame.List:SetPoint("TOPLEFT", frame.NotKnown, "BOTTOMLEFT", -2, -6)
  frame.List:SetPoint("BOTTOMRIGHT", frame.ButtonHost, "TOPRIGHT", 30, 106)
  frame.List:SetScript("OnSizeChanged", function(list)
    list:FitRows()
  end)
  frame.Empty = W.Text(frame, "GameFontDisable", L["WORK_EMPTY"], "CENTER")
  frame.Empty:SetPoint("CENTER", frame.List, "CENTER")
  frame.Empty:SetWidth(320)
  frame.Empty:SetWordWrap(true)

  frame:SetScript("OnShow", Win.Refresh)
  frame:SetScript("OnHide", function()
    ns.Workshop.HideButton()
  end)
end

-- Fills the Workshop's page the first time it is needed.
function Win.Ensure()
  if not frame then
    Build()
  end
  return frame
end

-- Opens the crafting window on the Workshop tab, with or without a profession window. It stays
-- open until you close it.
function Win.Show()
  if not ns.enabled then
    return
  end
  if not ns.Features.IsOn("workshop") then
    ns.Features.SayOff("workshop")
    return
  end
  Win.Ensure()
  ns.CraftPanel.Open("workshop", true)
end

-- In sight: the window is open on the Workshop tab.
function Win.IsOpen()
  local window = ns.CraftPanel.GetFrame()
  return frame ~= nil and window ~= nil and window:IsShown() and ns.CraftPanel.Tab() == "workshop"
end

function Win.Hide()
  if Win.IsOpen() then
    ns.CraftPanel.Hide()
  end
end

function Win.Toggle()
  if Win.IsOpen() then
    Win.Hide()
  else
    Win.Show()
  end
end

function Win.GetFrame()
  return frame
end

-- Bags, casts and the queue change while you work: the list follows (at most five times a second).
local pending = false
local function RefreshSoon()
  if not (frame and frame:IsShown()) or pending then
    return
  end
  pending = true
  if C_Timer and C_Timer.After then
    C_Timer.After(0.2, function()
      pending = false
      Win.Refresh()
    end)
  else
    pending = false
    Win.Refresh()
  end
end

ns.Events.On("WorkshopChanged", RefreshSoon)
ns.Events.On("CraftQueueChanged", RefreshSoon)
ns.Events.On("DestroyChanged", RefreshSoon)
ns.Events.On("DisenchantLogged", RefreshSoon)
ns.Events.On("ShoppingRunChanged", RefreshSoon)
ns.Events.OnGame("AUCTION_HOUSE_SHOW", RefreshSoon) -- Buy materials works with the auction house open
ns.Events.OnGame("AUCTION_HOUSE_CLOSED", RefreshSoon)
-- Every answer of a purchase of the Workshop's materials says what happened.
ns.Events.On("Bought", function(job)
  if frame and frame:IsShown() and ns.ShoppingRun.Owner() == RUN_OWNER then
    SetStatus(string.format(L["BOUGHT_X"], job.bought or job.quantity or 1, F(job.total or 0)), 0.2, 1, 0.2)
  end
end)
ns.Events.On("BuyFailed", function(reason, detail)
  if frame and frame:IsShown() and ns.ShoppingRun.Owner() == RUN_OWNER then
    SetStatus(ns.Buy.FailText(reason, detail), 1, 0.3, 0.3)
  end
end)
ns.Events.On("WorkshopStatus", function(text)
  if frame and frame:IsShown() then
    SetStatus(text)
  end
end)
ns.Events.OnGame("TRADE_SKILL_SHOW", RefreshSoon)
ns.Events.OnGame("TRADE_SKILL_LIST_UPDATE", RefreshSoon)
-- In combat the secure button is gone: say so; after the fight it comes back.
ns.Events.OnGame("PLAYER_REGEN_DISABLED", function()
  if frame and frame:IsShown() then
    frame.Combat:Show()
  end
end)
-- The Workshop turned off in the Feature Toggle: its tab leaves the window (UI/CraftPanel.lua).
