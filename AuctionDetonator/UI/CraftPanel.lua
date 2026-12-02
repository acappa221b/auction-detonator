-- Auction Detonator: the crafting window, docked next to the profession window (like the Goblin Mail
-- next to the mailbox). One window, two tabs (13/11/2026, Furi3nt's idea, the owner's decision: the
-- craft route and the Goblin Workshop were two windows side by side):
--   * "Level route" (this file): the route of the Professions tab;
--   * "Workshop" (UI/WorkshopWindow.lua fills that page): the crafts you sent with "+" and the
--     disenchants, with the one secure button.
-- It opens with the profession window (on the tab you used last) and with /adeto workshop, the
-- minimap menu and the Professions tab (on the Workshop tab, with or without a profession window).
-- On the Workshop tab it stays open when the profession window closes: the Workshop's button opens
-- the next profession by itself. A tab whose feature is turned off is not there.
--
-- The Level route tab shows the route of the Professions tab (same budget and target skill),
-- step by step: each recipe with its icon, what it uses, how many to craft and up to which skill,
-- and what your bags allow now. Hover a step: the recipe, its materials and its skill levels.
--   * A material you do not have that a vendor sells: click it, the map pin goes to the closest vendor.
--   * "Craft next": crafts the next step that your bags allow, as many as they allow, in one click.
--     Click again for the next step: the route moves on by itself and uses all your materials.
local _, ns = ...

local Panel = {}
ns.CraftPanel = Panel

local L = ns.L
local W = ns.Widgets
local F = ns.Util.FormatMoney
local Plain = ns.Compat.Plain

local frame
-- amount: how many the Craft button makes of the picked recipe: nil (what the route crafts of it,
-- or 1), "max" (all your bags allow) or a number you typed. picked: you clicked a recipe (else the
-- route's next step is the picked one).
-- tab: the page in sight ("route" or "workshop"). lastTab: the one you picked last (the profession
-- window opens on it). pinned: you opened the window yourself for the Workshop (it does not close
-- with the profession window). autoPlaced: we put it in the middle (no profession window, no place
-- of yours): that place is not kept.
local state = { plan = nil, profession = nil, selected = nil, amount = nil, picked = false,
  tab = "route", lastTab = "route", pinned = false, autoPlaced = false }
local WIDTH, HEIGHT = 380, 612 -- as wide and as tall as the Workshop window was (its boxes take two rows)
local TABS_HEIGHT = 30 -- the tab strip under the title bar
local STEP_HEIGHT = 38
local MAT_ROWS = 5
local PLACE_KEY = "AuctionDetonatorCraftPanel" -- the place you dragged it to (W.Movable), one for all professions
local SIDE_TABS = 46 -- the WoW: Forever profession window's tabs column on its right
local SIDE_TAB_MAX = 80 -- wider parts on the right are not tabs

local function SetStatus(text, r, g, b)
  frame.Status:SetText(text or "")
  frame.Status:SetTextColor(r or 1, g or 0.82, b or 0)
end

-- Units of an item in your bags right now.
local function InBags(itemID)
  if C_Item and C_Item.GetItemCount then
    return Plain(C_Item.GetItemCount(itemID)) or 0
  end
  if GetItemCount then
    return Plain(GetItemCount(itemID)) or 0
  end
  return 0
end

local function KnownProfession(name)
  for _, profession in ipairs(ns.Leveling.Professions()) do
    if profession.name == name then
      return profession
    end
  end
  return nil
end

-- The route for the open profession window.
local function Compute()
  local open = ns.Crafting.OpenProfession()
  if not open then
    return nil
  end
  local known = KnownProfession(open.name) or {}
  -- A level from the window only when it has one (never 0/0 over the known level).
  local fromWindow = (open.max or 0) > 0
  local profession = { name = open.name, id = known.id, child = open.child or known.child,
    rank = fromWindow and open.skill or known.rank or 1,
    max = fromWindow and open.max or known.max or 300 }
  local budget, target, sell = nil, profession.max, false
  if ns.ProfessionsTab.GetRouteSettings then
    budget, target, sell = ns.ProfessionsTab.GetRouteSettings(profession)
  end
  state.profession = profession
  -- The whole route (bags and bank count, the rest is bought), like the Professions tab: it shows
  -- even before you have the materials.
  -- Another profession: the route's own choice again (its next step, its count).
  if state.professionName ~= profession.name then
    state.professionName, state.amount, state.picked = profession.name, nil, false
  end
  return ns.Leveling.Plan({ profession = profession.name, skillLine = profession.id, child = profession.child,
    skill = profession.rank, max = target, budget = budget, sell = sell, cap = profession.max })
end

local function Reagents(craft)
  local recipe = ns.Crafting.GetRecipe(craft.id)
  return (recipe and recipe.r and #recipe.r > 0 and recipe.r) or craft.reagents or {}
end

local function ItemIcon(itemID)
  local basics = itemID and ns.Compat.GetItemBasics(itemID)
  return basics and basics.icon or ns.Compat.ItemIcon(itemID) or 134400,
    basics and basics.name or ns.Search.NameOf(itemID) or ("item:" .. tostring(itemID))
end

-- "|T..|t 1  |T..|t 2": what one craft uses, as small icons.
local function ReagentIcons(craft)
  local parts = {}
  for _, reagent in ipairs(Reagents(craft)) do
    parts[#parts + 1] = string.format("|T%s:14:14|t %d", tostring((ItemIcon(reagent[1]))), reagent[2])
  end
  return table.concat(parts, "  ")
end

-- The recipe on the tooltip: what it makes, what it uses (with your bags), its skill levels.
local function RecipeTooltip(owner, craft)
  GameTooltip:SetOwner(owner, "ANCHOR_RIGHT")
  if craft.output then
    GameTooltip:SetItemByID(craft.output)
  elseif GameTooltip.SetSpellByID then
    GameTooltip:SetSpellByID(craft.id)
  else
    GameTooltip:SetText(craft.name, 1, 0.82, 0)
  end
  GameTooltip:AddLine(" ")
  GameTooltip:AddLine(string.format(L["CRAFTP_TT_RECIPE"], craft.name), 1, 0.82, 0)
  for _, reagent in ipairs(Reagents(craft)) do
    local icon, name = ItemIcon(reagent[1])
    local need, have = reagent[2] * craft.count, InBags(reagent[1])
    GameTooltip:AddDoubleLine(string.format("|T%s:14:14|t %s x%d", tostring(icon), name, reagent[2]),
      (have >= need and "|cff40ff40" or "|cffff6060") .. have .. "|r / " .. need, 1, 1, 1, 1, 1, 1)
  end
  -- What one craft costs (the number on the right of a level row): the materials at the auction
  -- house price, not what the item sells for (a player took it for the sale price, 13/11/2026).
  if craft.color ~= nil or type(craft.cost) == "number" then
    GameTooltip:AddDoubleLine(L["CRAFTP_TT_COST"],
      type(craft.cost) == "number" and ns.Util.FormatMoneyShort(craft.cost) or "|cff888888?|r", 1, 0.82, 0, 1, 1, 1)
  end
  local alone = Panel.ToTargetText(craft)
  if alone then
    GameTooltip:AddLine(alone, 0.2, 1, 0.2, true)
  end
  if craft.skillFrom then
    GameTooltip:AddLine(string.format(L["CRAFTP_TT_SKILL"], craft.count, craft.skillFrom,
      craft.skillTo or craft.skillFrom), 0.2, 1, 0.2, true)
  end
  if craft.yellow and craft.grey then
    GameTooltip:AddLine(string.format(L["CRAFTP_TT_COLORS"], craft.yellow, craft.green or craft.yellow, craft.grey),
      0.8, 0.8, 0.8, true)
  end
  if type(craft.chance) == "number" then
    GameTooltip:AddLine(string.format(L["CRAFTP_TT_CHANCE"], math.floor(craft.chance * 100 + 0.5)), 1, 1, 1, true)
  end
  if craft.learn and not ns.Crafting.GetRecipe(craft.id) then
    if craft.pattern then
      GameTooltip:AddLine(L["PROF_LEARN_TRAINER"], 1, 0.5, 0.2)
    else
      -- Who teaches it and where (Engine/Leveling.lua Teacher).
      for _, line in ipairs(ns.Leveling.LearnLines(craft.id, craft.yellow)) do
        GameTooltip:AddLine(line, 1, 0.5, 0.2, true)
      end
    end
  end
  GameTooltip:Show()
end
Panel.RecipeTooltip = RecipeTooltip

-- "With this recipe alone to skill 75: about 12 crafts", or that it turns grey first; nil when the
-- recipe has no target (not a row of the level list).
function Panel.ToTargetText(craft)
  if not (craft and craft.target) then
    return nil
  end
  if craft.toTarget then
    return craft.toTarget > 0 and string.format(L["CRAFTP_TO_TARGET"], craft.target, craft.toTarget) or nil
  end
  return string.format(L["CRAFTP_TO_TARGET_NO"], craft.target)
end

-- The reagents of a step, with what you have and what is missing. number: for this many crafts
-- (else the step's own count).
local function Materials(craft, number)
  local out = {}
  for _, reagent in ipairs(Reagents(craft)) do
    local need = reagent[2] * (number or craft.count)
    local have = InBags(reagent[1])
    local vendor = ns.Vendors and ns.Vendors.ShopsFor(reagent[1])[1]
    out[#out + 1] = { itemID = reagent[1], per = reagent[2], need = need, have = have, vendor = vendor }
  end
  return out
end

-- How many crafts of a step your bags allow now.
local function CanMake(craft)
  local most = craft.count
  for _, mat in ipairs(Materials(craft)) do
    most = math.min(most, math.floor(mat.have / math.max(mat.per, 1)))
  end
  return math.max(0, most)
end

-- How many crafts of a recipe your bags allow, whatever the route asks.
local function BagsAllow(craft)
  local most
  for _, reagent in ipairs(Reagents(craft)) do
    local can = math.floor(InBags(reagent[1]) / math.max(reagent[2], 1))
    most = most and math.min(most, can) or can
  end
  return math.max(0, most or 0)
end

-- How many you ask of the picked recipe: the number you typed, all the bags allow ("Maximum"), or
-- what the route crafts of it (1 for a recipe the route does not use).
function Panel.Asked(craft)
  if not craft then
    return 0
  end
  if state.amount == "max" then
    return BagsAllow(craft)
  end
  local typed = tonumber(state.amount)
  if typed then
    return math.max(1, math.floor(typed))
  end
  return math.max(1, craft.routeCount or 1)
end

-- What a click on Craft makes now: what you ask, never more than your bags allow; 0 for a recipe
-- you still have to learn.
function Panel.Wanted(craft)
  if not craft or (craft.learn and not ns.Crafting.GetRecipe(craft.id)) then
    return 0
  end
  return math.min(Panel.Asked(craft), BagsAllow(craft))
end

local function NextStep()
  for _, craft in ipairs(state.plan and state.plan.crafts or {}) do
    if not craft.learn or ns.Crafting.GetRecipe(craft.id) then
      local n = CanMake(craft)
      if n > 0 then
        return craft, n
      end
    end
  end
  return nil, 0
end

-- The level list (Level route mode): every recipe that gives points now, in three parts (orange,
-- yellow, green, as the profession window colors them), each from the cheapest craft to the most
-- expensive. A part starts with a title row: the game's arrow and "Orange Level Up". The route
-- (the Craft button, "up to") is still the cheapest way up: a row in it says how far it goes.
local COLOR_LOOK = {
  orange = { atlas = "Professions-Icon-Skill-High", hex = "ff8040", key = "CRAFTP_LEVEL_ORANGE" },
  yellow = { atlas = "Professions-Icon-Skill-Medium", hex = "ffff00", key = "CRAFTP_LEVEL_YELLOW" },
  green = { atlas = "Professions-Icon-Skill-Low", hex = "40bf40", key = "CRAFTP_LEVEL_GREEN" },
}

-- The chance of a skill point of a color's recipes, for its title row: "100%", or "62-88%" when
-- they differ (each recipe has its own: it falls from yellow to grey).
function Panel.ChanceText(list)
  local low, high
  for _, entry in ipairs(list) do
    local percent = math.floor((entry.chance or 0) * 100 + 0.5)
    low = low and math.min(low, percent) or percent
    high = high and math.max(high, percent) or percent
  end
  if not low then
    return ""
  end
  return low == high and (low .. "%") or (low .. "-" .. high .. "%")
end

-- The game's arrow for a color, as text; ">>" in its color where the game has no such icon.
function Panel.ColorMark(color)
  local look = COLOR_LOOK[color]
  local atlas = look and C_Texture and C_Texture.GetAtlasInfo and C_Texture.GetAtlasInfo(look.atlas)
  if atlas then
    return "|A:" .. look.atlas .. ":16:16|a"
  end
  return look and ("|cff" .. look.hex .. ">>|r") or ""
end

-- "[>>] 100  [>] 112  125": the skill where the recipe turns yellow, green and grey (no more
-- points), each after the game's arrow of that color. nil when the levels are not known.
function Panel.ColorLevels(craft)
  if not (craft and craft.yellow and craft.green and craft.grey) then
    return nil
  end
  local function Mark(color)
    return (Panel.ColorMark(color):gsub(":16:16|a", ":12:12|a"))
  end
  return Mark("yellow") .. "|cffffff00" .. craft.yellow .. "|r  " .. Mark("green") .. "|cff40bf40" .. craft.green
    .. "|r  |cff9d9d9d" .. craft.grey .. "|r"
end

-- The rows of the level list for a profession ({ name, id, child, rank }): title rows and recipes.
-- plan: the route, so a recipe in it says how far the route crafts it. Also used by the Professions tab.
function Panel.LevelRows(profession, plan)
  if not profession then
    return {}
  end
  local inRoute = {}
  for _, craft in ipairs(plan and plan.crafts or {}) do
    inRoute[craft.id] = craft
  end
  local groups = ns.Leveling.ByColor({ profession = profession.name, skillLine = profession.id,
    child = profession.child, skill = profession.rank })
  local rows = {}
  -- WoW: Forever's Legacy perk Working Overtime: its bonus to the chance of a point, on top, apart
  -- from each color's own chance (the game does not say how the two combine).
  local bonus, bonusName = ns.Leveling.SkillUpBonus()
  if (bonus or 0) > 0 and (#groups.orange + #groups.yellow + #groups.green) > 0 then
    rows[#rows + 1] = { header = true, bonus = bonus,
      text = "|cff40ff40" .. (bonusName or ns.Leveling.OVERTIME_NAME) .. "  +" .. bonus .. "%|r" }
  end
  for _, color in ipairs(ns.Leveling.COLORS) do
    local list = groups[color]
    if #list > 0 then
      local look = COLOR_LOOK[color]
      rows[#rows + 1] = { header = true, color = color, chance = Panel.ChanceText(list),
        text = Panel.ColorMark(color) .. " |cff" .. look.hex .. L[look.key] .. "|r  |cffb0b0b0"
          .. Panel.ChanceText(list) .. "|r" }
      for _, entry in ipairs(list) do
        local route = inRoute[entry.id]
        entry.count = route and route.count or 1
        entry.routeCount = route and route.count
        entry.skillFrom, entry.skillTo = route and route.skillFrom, route and route.skillTo
        -- With this recipe alone, how many crafts to the skill the route aims at (Furi3nt's idea).
        entry.target = plan and plan.max or profession.max
        entry.toTarget = entry.target and ns.Leveling.CraftsToSkill(entry, entry.id, profession.rank, entry.target)
        rows[#rows + 1] = entry
      end
    end
  end
  return rows
end

local function LevelList(plan)
  return Panel.LevelRows(state.profession, plan)
end

-- Sends `crafts` crafts of a recipe to the Goblin Workshop (the one place for the crafts you send:
-- there you change how many, take one out, buy the materials and craft). It is crafted even when
-- it does not pay. Returns the Workshop's entry.
function Panel.SendToWorkshop(craft, professionName, crafts)
  if not (craft and craft.id) then
    return nil
  end
  local profession = professionName or (state.profession and state.profession.name)
  local info = ns.CraftQueue.InfoFor(craft.id, profession) or { name = craft.name, profession = profession,
    output = craft.output, yield = craft.yield or 1, reagents = craft.reagents or {} }
  info.profession = info.profession or profession
  info.leveling = true
  crafts = math.max(1, math.floor(tonumber(crafts) or 1))
  local old = ns.CraftQueue.Get(craft.id)
  local base = math.max(ns.CraftQueue.Owned(craft.output), old and old.target or 0)
  local entry = ns.CraftQueue.Add(craft.id, info, base + crafts * math.max(1, info.yield or 1))
  if frame and frame:IsShown() then
    SetStatus(string.format(L["CRAFTP_ADDED_QUEUE"], crafts, craft.name), 0.3, 1, 0.3)
  end
  return entry
end

-- The whole route to the Workshop, at once and with no questions: every recipe of the route with the
-- crafts the route makes of it (19/11/2026, Jamil: "I need to import the whole route"; the button
-- there was hidden outside the "Full route" view and asked "how many?" once per recipe).
-- Sending it again does not double it: a recipe of a route is set to what this route crafts, and the
-- recipes of the route sent before (same profession) that are not in this one leave. A recipe you
-- put there yourself keeps its own target when that is higher. Returns how many recipes were sent.
function Panel.SendRoute(plan, professionName)
  local Q = ns.CraftQueue
  local crafts, order = {}, {}
  for _, row in ipairs(ns.Leveling.RouteRows(plan)) do
    if row.kind == "craft" and row.id and (row.qty or 0) > 0 then
      if not crafts[row.id] then
        crafts[row.id] = { row = row, qty = 0 }
        order[#order + 1] = row.id
      end
      crafts[row.id].qty = crafts[row.id].qty + row.qty
    end
  end
  if #order == 0 then
    return 0
  end
  for recipeID, entry in pairs(Q.All()) do
    if entry.leveling and not crafts[recipeID] and (not professionName or entry.profession == professionName) then
      Q.Remove(recipeID)
    end
  end
  for _, recipeID in ipairs(order) do
    local row, qty = crafts[recipeID].row, crafts[recipeID].qty
    local info = Q.InfoFor(recipeID, professionName) or { name = row.name, profession = professionName,
      output = row.output, yield = 1, reagents = row.reagents or {} }
    info.profession = info.profession or professionName
    local old = Q.Get(recipeID)
    local target = Q.Owned(info.output) + qty * math.max(1, info.yield or 1)
    if old and not old.leveling and (old.target or 0) > target then
      target = old.target -- yours, and higher: it stays
    else
      info.leveling = true
    end
    Q.Add(recipeID, info, target)
  end
  return #order
end

-- "+": asks how many to craft (Furi3nt's idea, 13/11/2026), with a number written already: what the
-- route crafts of it, else what this recipe alone needs to the target skill, else the usual number.
-- OK sends that many to the Workshop; onAdded(crafts) tells the screen that asked. Returns the question.
function Panel.AddToQueue(craft, professionName, onAdded)
  if not (craft and craft.id) then
    return nil
  end
  local suggested = craft.routeCount or (craft.toTarget and craft.toTarget > 0 and craft.toTarget) or ns.CraftQueue.DEFAULT_TARGET
  local ask = ns.Dialogs.Choice(string.format(L["WORK_HOW_MANY"], craft.name or "?"), true, OKAY, CANCEL, function(text)
    local crafts = math.floor(tonumber(text) or 0)
    if crafts < 1 then
      return
    end
    if Panel.SendToWorkshop(craft, professionName, crafts) and onAdded then
      onAdded(crafts)
    end
  end)
  ask.Box:SetText(tostring(suggested))
  ask.Box:HighlightText()
  return ask
end

-- Kept for callers of the old name (the Queue tab of 0.21.34 and before): it does nothing.
function Panel.SetMode()
  state.selected = nil
  if frame then
    Panel.Refresh()
  end
end

---------------------------------------------------------------- the two tabs
local TAB_FEATURE = { route = "craftPanel", workshop = "workshop" }
local TAB_ORDER = { "route", "workshop" }

local function TabIsOn(tab)
  return TAB_FEATURE[tab] ~= nil and ns.Features.IsOn(TAB_FEATURE[tab])
end

-- The tabs the player has turned on (Feature Toggle), in order.
function Panel.TabsOn()
  local list = {}
  for _, tab in ipairs(TAB_ORDER) do
    if TabIsOn(tab) then
      list[#list + 1] = tab
    end
  end
  return list
end

function Panel.Tab()
  return state.tab
end

-- The tab strip shows only with both tabs on; with one, its page starts right under the title.
local function Layout()
  local both = #Panel.TabsOn() > 1
  frame.Tabs:SetShown(both)
  for _, page in ipairs({ frame.RoutePage, frame.WorkPage }) do
    page:ClearAllPoints()
    page:SetPoint("TOPLEFT", 0, both and -TABS_HEIGHT or 0)
    page:SetPoint("BOTTOMRIGHT", 0, 0)
  end
end

-- Shows a tab's page (the other one hides; the Workshop's secure button goes with its page).
-- byPlayer: a click on the tab: the profession window opens on it next time.
function Panel.SetTab(tab, byPlayer)
  if not frame or not TabIsOn(tab) then
    return false
  end
  state.tab = tab
  if byPlayer then
    state.lastTab = tab
  end
  Layout()
  frame.Tabs:SetValue(tab)
  frame.Title:SetText(L[tab == "workshop" and "WORK_TITLE" or "CRAFTP_TITLE"])
  if tab == "workshop" then
    frame.RoutePage:Hide()
    ns.WorkshopWindow.Ensure() -- fills the page the first time
    frame.WorkPage:Show()
    ns.WorkshopWindow.Refresh()
  else
    frame.WorkPage:Hide()
    frame.RoutePage:Show()
    Panel.Refresh()
  end
  return true
end

-- The page of the Workshop tab (UI/WorkshopWindow.lua builds its content in it).
function Panel.WorkshopPage()
  if not frame then
    Panel.Build()
  end
  return frame.WorkPage
end

function Panel.Refresh()
  if not (frame and frame:IsShown() and state.tab == "route") then
    return
  end
  -- The clicked recipe's card first; the summary goes under it (or takes its place).
  frame.Summary:ClearAllPoints()
  if ns.RecipeCard.Refresh() then
    frame.Summary:SetPoint("TOPLEFT", frame.Card, "BOTTOMLEFT", 0, -8)
  else
    frame.Summary:SetPoint("TOPLEFT", 12, -30)
  end
  state.plan = Compute()
  local plan = state.plan
  if not plan then
    frame.Summary:SetText(L["CRAFTP_NO_WINDOW"])
    frame.Steps:SetData({})
    frame.Mats:SetData({})
    frame.Craft:Disable()
    return
  end
  local rows = LevelList(plan)
  frame.StepsLabel:SetText(L["CRAFTP_LEVEL_LIST"])
  if plan.to > plan.from then
    frame.Summary:SetText(string.format(L["CRAFTP_LEVEL_SUMMARY"], plan.from, plan.to, plan.crafted))
  elseif #rows > 0 then
    frame.Summary:SetText(string.format(L["CRAFTP_LEVEL_SKILL"], plan.from))
  else
    frame.Summary:SetText(L["CRAFTP_NO_ROUTE"])
  end
  frame.Steps:SetData(rows, true)
  -- The picked recipe: the one you clicked while it is still in the list; else the route's next
  -- step your bags allow (the Craft button follows the route by itself, as before); else the first.
  local nextCraft = NextStep()
  local still, first, routeNext
  for _, craft in ipairs(rows) do
    if not craft.header then
      first = first or craft
      if state.selected and craft.id == state.selected.id then
        still = craft
      end
      if nextCraft and craft.id == nextCraft.id then
        routeNext = craft
      end
    end
  end
  if state.picked and not still then
    state.picked = false -- the recipe you clicked left the list
  end
  Panel.Select((state.picked and still) or routeNext or still or first)
end

-- The Craft button and the quantity box follow the picked recipe and the quantity you asked.
function Panel.UpdateCraft()
  if not frame then
    return
  end
  local craft = state.selected
  local count = Panel.Wanted(craft)
  frame.Craft:SetEnabled(count > 0)
  frame.Craft:SetText(count > 0 and string.format(L["CRAFTP_CRAFT_NEXT"], craft.name, count) or L["CRAFTP_CRAFT"])
  for _, control in ipairs({ frame.One, frame.Max, frame.Amount }) do
    control:SetShown(craft ~= nil)
  end
  -- Never while you type in it: the number would change under your fingers.
  if craft and not (frame.Amount.HasFocus and frame.Amount:HasFocus()) then
    frame.Amount:SetText(tostring(Panel.Asked(craft)))
  end
end

function Panel.Select(craft)
  state.selected = craft
  frame.Steps:Refresh()
  if not craft then
    frame.MatsTitle:SetText("")
    frame.Mats:SetData({})
    Panel.UpdateCraft()
    return
  end
  local asked = Panel.Asked(craft)
  local alone = Panel.ToTargetText(craft)
  frame.MatsTitle:SetText((alone and (alone .. "\n") or "") .. string.format(L["CRAFTP_MATS_FOR"], craft.name, asked))
  frame.Mats:SetData(Materials(craft, asked))
  Panel.UpdateCraft()
end

-- A click on a recipe of the list: it is the picked one until it leaves the list.
function Panel.Pick(craft)
  state.picked = craft ~= nil
  Panel.Select(craft)
end

-- The quantity: "1", a number you typed, "max" (all your bags allow), or nil (the route's own).
function Panel.SetAmount(amount)
  state.amount = amount
  if frame and state.selected then
    Panel.Select(state.selected)
  end
end

-- MUST run from a click: crafts the picked recipe, as many as you asked and your bags allow.
function Panel.CraftNext()
  local craft = state.selected
  local n = Panel.Wanted(craft)
  if not craft or n < 1 then
    SetStatus(L["CRAFTP_NO_MATS"], 1, 0.3, 0.3)
    return false
  end
  local ok = false
  if ns.TSAPI() and ns.TSAPI().CraftRecipe then
    ok = pcall(ns.TSAPI().CraftRecipe, craft.id, n)
  end
  if ok then
    SetStatus(string.format(L["CRAFTP_CRAFTING"], n, craft.name), 0.2, 1, 0.2)
  else
    SetStatus(L["CRAFTP_FAILED"], 1, 0.3, 0.3)
  end
  return ok
end

-- LB / RB of a controller: the other tab.
local function StepTab(step)
  local tabs = Panel.TabsOn()
  for i, tab in ipairs(tabs) do
    if tab == state.tab and tabs[i + step] then
      Panel.SetTab(tabs[i + step], true)
      return
    end
  end
end

local function Build()
  frame = W.Window("AuctionDetonatorCraftPanel", L["CRAFTP_TITLE"])
  -- Next to the profession window the controller comes on R3 (Panel.Open says which it is).
  ns.Gamepad.Register(frame, { side = true, tabs = StepTab })
  frame:SetSize(WIDTH, HEIGHT)
  frame:SetFrameStrata("HIGH")
  frame:SetToplevel(true)
  frame:EnableMouse(true)
  frame:Hide()
  W.CloseOnEscape("AuctionDetonatorCraftPanel") -- Esc closes it (with the profession window)

  -- The two tabs, and a page for each. The Workshop's page is filled by UI/WorkshopWindow.lua.
  frame.Tabs = W.Segmented(frame, (WIDTH - 28) / 2, {
    { value = "route", label = L["CRAFTP_MODE_ROUTE"] },
    { value = "workshop", label = L["WORK_OPEN_BUTTON"], tip = L["WORK_OPEN_TIP"] },
  }, function(tab)
    Panel.SetTab(tab, true)
  end)
  frame.Tabs:SetPoint("TOPLEFT", 12, -28)
  frame.RoutePage = CreateFrame("Frame", nil, frame)
  frame.WorkPage = CreateFrame("Frame", nil, frame)
  frame.WorkPage:Hide()
  Layout()
  local page = frame.RoutePage
  -- A place we chose (the middle of the screen, no profession window) is not yours: it is not kept,
  -- so the window still docks to the profession window next time. A drag makes it yours.
  local bar = frame.Title:GetParent()
  if bar and bar.HookScript then
    bar:HookScript("OnDragStop", function()
      state.autoPlaced = false
    end)
  end
  frame:HookScript("OnHide", function()
    state.pinned = false
    frame.WorkPage:Hide() -- the secure button goes with its page
    if state.autoPlaced then
      state.autoPlaced = false
      local places = ns.Config.Get("windowPos")
      if type(places) == "table" then
        places[PLACE_KEY] = nil
      end
    end
  end)

  -- The Level route page.
  -- On top, the card of the recipe you clicked in the game's window (UI/RecipeCard.lua).
  frame.Card = ns.RecipeCard.Build(page, WIDTH - 24)
  frame.Card:SetPoint("TOPLEFT", 12, -30)
  frame.Summary = W.Text(page, "GameFontNormal")
  frame.Summary:SetPoint("TOPLEFT", 12, -30)
  frame.Summary:SetWidth(WIDTH - 24)
  frame.Summary:SetWordWrap(true)

  local stepsLabel = W.Text(page, "GameFontNormalSmall", L["CRAFTP_STEPS"])
  stepsLabel:SetPoint("TOPLEFT", frame.Summary, "BOTTOMLEFT", 0, -8)
  frame.StepsLabel = stepsLabel
  -- Each step: the recipe icon, its name, ready / total; under it what one craft uses and up to
  -- which skill you craft it.
  frame.Steps = W.ScrollList(page, STEP_HEIGHT, 16, function(row)
    row.Selected = row:CreateTexture(nil, "BACKGROUND")
    row.Selected:SetAllPoints()
    row.Selected:SetColorTexture(0.85, 0.6, 0.05, 0.3)
    row.Icon = row:CreateTexture(nil, "ARTWORK")
    row.Icon:SetSize(30, 30)
    row.Icon:SetPoint("LEFT", 0, 0)
    row.Name = W.ItemText(row, "GameFontHighlightSmall")
    row.Name:SetPoint("TOPLEFT", row.Icon, "TOPRIGHT", 6, -2)
    row.Name:SetWidth(236)
    row.Name:SetWordWrap(false)
    -- "+" (level list): the recipe goes to the Workshop tab.
    row.Add = W.Button(row, "+", 22, 22, function(self)
      local craft = self:GetParent().data
      Panel.AddToQueue(craft)
    end)
    row.Add:SetPoint("RIGHT", -2, 0)
    W.Tooltip(row.Add, L["CRAFTP_ADD_QUEUE"], L["CRAFTP_ADD_QUEUE_TIP"])
    row.Count = W.Text(row, "GameFontHighlightSmall", nil, "RIGHT")
    row.Count:SetPoint("TOPRIGHT", -4, -3)
    row.Uses = W.Text(row, "GameFontHighlightSmall")
    row.Uses:SetPoint("BOTTOMLEFT", row.Icon, "BOTTOMRIGHT", 6, 2)
    row.Uses:SetWidth(196)
    row.Until = W.Text(row, "GameFontNormalSmall", nil, "RIGHT")
    row.Until:SetPoint("BOTTOMRIGHT", -4, 3)
    -- A title row of the level list: the arrow and "Orange Level Up".
    row.Header = W.Text(row, "GameFontNormal")
    row.Header:SetPoint("LEFT", 2, -4)
    -- On a color's title row, over the numbers below it: "cost per craft".
    row.CostHead = W.Text(row, "GameFontDisableSmall", nil, "RIGHT")
    row.CostHead:SetWordWrap(false)
    row:SetScript("OnClick", function(self)
      if self.data and not self.data.header then
        Panel.Pick(self.data)
      end
    end)
    row:SetScript("OnEnter", function(self)
      if self.data and not self.data.header then
        RecipeTooltip(self, self.data)
      end
    end)
    row:SetScript("OnLeave", function()
      GameTooltip:Hide()
    end)
  end, function(row, craft)
    local header = craft.header == true
    local level = craft.color ~= nil and not header -- a recipe of the level list
    row.Header:SetShown(header)
    row.Header:SetText(header and craft.text or "")
    for _, part in ipairs({ row.Icon, row.Name, row.Count, row.Uses, row.Until }) do
      part:SetShown(not header)
    end
    row.Add:SetShown(level)
    row.Selected:SetShown(not header and state.selected ~= nil and state.selected.id == craft.id)
    local colorTitle = header and craft.color ~= nil
    row.CostHead:SetShown(colorTitle)
    if header then
      if colorTitle then
        -- Right-aligned with the costs below, left of where their "+" sits.
        row.CostHead:ClearAllPoints()
        row.CostHead:SetPoint("RIGHT", row, "RIGHT", -((row.Add:GetWidth() or 22) + 10), -4)
        row.CostHead:SetText(L["CRAFTP_COST_HEAD"])
      end
      return
    end
    -- Room for "+" on the right of a level row: the texts end left of it, whatever its width (the
    -- button's look can make it wider than asked: it covered the color levels, 10/11/2026).
    local gap = level and ((row.Add:GetWidth() or 22) + 10) or 4
    row.Count:ClearAllPoints()
    row.Count:SetPoint("TOPRIGHT", -gap, -3)
    row.Until:ClearAllPoints()
    row.Until:SetPoint("BOTTOMRIGHT", -gap, 3)
    local basics = craft.output and ns.Compat.GetItemBasics(craft.output)
    local icon = basics and basics.icon
    if not icon and C_Spell and C_Spell.GetSpellTexture then
      icon = Plain(C_Spell.GetSpellTexture(craft.id))
    end
    row.Icon:SetTexture(icon or 134400)
    row.Name:SetText(craft.name .. (craft.learn and not ns.Crafting.GetRecipe(craft.id)
      and ("  |cffaaaaaa" .. (craft.pattern and L["PROF_LEARN_TRAINER"] or ns.Leveling.LearnNote(craft.id, craft.yellow)) .. "|r") or ""))
    if level then
      -- The cost of one craft (the list goes from the cheapest).
      row.Count:SetText(craft.cost and ns.Util.FormatMoneyShort(craft.cost) or "|cff888888?|r")
    else
      local ready = CanMake(craft)
      row.Count:SetText((ready > 0 and "|cff40ff40" or "|cff888888") .. ready .. "|r / " .. craft.count)
    end
    row.Uses:SetText(ReagentIcons(craft))
    row.Uses:SetWidth(level and 152 or 236)
    -- Where the colors change (the skill it turns yellow, green, grey), in place of "up to". The
    -- chance of a point is on the color's title row (and in the tooltip), never twice.
    row.Until:SetText(Panel.ColorLevels(craft)
      or (craft.skillTo and string.format(L["CRAFTP_UNTIL"], craft.skillTo)) or "")
  end)
  frame.Steps:SetPoint("TOPLEFT", stepsLabel, "BOTTOMLEFT", 0, -4)
  frame.Steps:SetPoint("RIGHT", frame, "RIGHT", -12, 0)

  -- From the bottom up: the craft button, the materials of the picked step; the steps take the rest.
  frame.Mats = W.ScrollList(page, 20, MAT_ROWS, function(row)
    row.Icon = row:CreateTexture(nil, "ARTWORK")
    row.Icon:SetSize(16, 16)
    row.Icon:SetPoint("LEFT", 0, 0)
    row.Name = W.ItemText(row, "GameFontHighlightSmall")
    row.Name:SetPoint("LEFT", row.Icon, "RIGHT", 4, 0)
    row.Name:SetWidth(210)
    row.Have = W.Text(row, "GameFontHighlightSmall", nil, "RIGHT")
    row.Have:SetPoint("RIGHT", -4, 0)
    row:SetScript("OnClick", function(self)
      local mat = self.data
      if not mat then
        return
      end
      -- Shift-click with Mastercraft on: the material goes to Mastercraft's tracker (what is missing).
      if IsShiftKeyDown and IsShiftKeyDown() and ns.Mastercraft.IsLoaded() then
        local missing = math.max(1, mat.need - mat.have)
        if ns.Mastercraft.Track(mat.itemID, missing) then
          SetStatus(string.format(L["CRAFTP_MC_TRACKED"], missing), 0.3, 1, 0.3)
        end
        return
      end
      if mat.vendor and ns.Vendors.PinOnMap(mat.vendor.shop) then
        SetStatus(string.format(L["OPP_PINNED"], mat.vendor.shop.name or "?", ns.Vendors.PlaceName(mat.vendor.shop)),
          0.2, 1, 0.2)
      elseif mat.vendor then
        SetStatus(string.format(L["OPP_GO_TO"], mat.vendor.shop.name or "?", ns.Vendors.PlaceName(mat.vendor.shop)))
      else
        SetStatus(L["CRAFTP_BUY_AH"])
      end
    end)
    row:SetScript("OnEnter", function(self)
      if self.data then
        GameTooltip:SetOwner(self, "ANCHOR_RIGHT")
        GameTooltip:SetItemByID(self.data.itemID)
        if self.data.vendor then
          GameTooltip:AddLine(string.format(L["CRAFTP_VENDOR_TIP"], self.data.vendor.shop.name or "?",
            ns.Vendors.PlaceName(self.data.vendor.shop), F(self.data.vendor.price)), 0.2, 0.8, 1, true)
        end
        if ns.Mastercraft.IsLoaded() then
          GameTooltip:AddLine(L["CRAFTP_MC_TRACK_TIP"], 0.6, 0.8, 1, true)
        end
        GameTooltip:Show()
      end
    end)
    row:SetScript("OnLeave", function()
      GameTooltip:Hide()
    end)
  end, function(row, mat)
    local basics = ns.Compat.GetItemBasics(mat.itemID)
    row.Icon:SetTexture(basics and basics.icon or ns.Compat.ItemIcon(mat.itemID) or 134400)
    local where = mat.have < mat.need and (mat.vendor and ("  |cff66ccff" .. L["CRAFTP_AT_VENDOR"] .. "|r")
      or ("  |cffaaaaaa" .. L["PROF_AT_AH"] .. "|r")) or ""
    -- Missing here and an alt has it: "alts: 46 (Altinha)" (mail it over).
    local alts = mat.have < mat.need and ns.Inventory.AltsNote(mat.itemID) or ""
    row.Name:SetText((basics and basics.name or ns.Search.NameOf(mat.itemID) or ("item:" .. mat.itemID)) .. where
      .. (alts ~= "" and ("  " .. alts) or ""))
    row.Have:SetText((mat.have >= mat.need and "|cff40ff40" or "|cffff6060") .. mat.have .. "|r / " .. mat.need)
  end)
  frame.Craft = W.Button(page, L["CRAFTP_CRAFT"], WIDTH - 24, 30, Panel.CraftNext)
  frame.Craft.style = "primary"
  frame.Craft:SetPoint("BOTTOMLEFT", 12, 30)
  W.Tooltip(frame.Craft, L["CRAFTP_CRAFT"], L["CRAFTP_CRAFT_TIP"])
  -- No button for the Workshop down here any more (Furi3nt's idea): it is the tab on top.
  frame.Status = W.Text(page, "GameFontNormalSmall")
  frame.Status:SetPoint("BOTTOMLEFT", 14, 12)
  frame.Status:SetWidth(WIDTH - 28)
  W.OneLine(frame.Status)
  -- How many the Craft button makes of the picked recipe (Furi3nt's idea, 13/11/2026): "1", a
  -- number you type, or "Maximum" (all your bags allow). Untouched, it is what the route crafts.
  frame.One = W.Button(page, "1", 44, 24, function()
    Panel.SetAmount("1")
  end)
  frame.One:SetPoint("BOTTOMLEFT", frame.Craft, "TOPLEFT", 0, 6)
  W.Tooltip(frame.One, L["CRAFTP_AMOUNT"], L["CRAFTP_AMOUNT_TIP"])
  frame.Amount = CreateFrame("EditBox", nil, page, "InputBoxTemplate")
  frame.Amount:SetSize(64, 22)
  frame.Amount:SetPoint("LEFT", frame.One, "RIGHT", 14, 0)
  frame.Amount:SetAutoFocus(false)
  frame.Amount:SetNumeric(true)
  frame.Amount:SetMaxLetters(4)
  frame.Amount:SetScript("OnTextChanged", function(self, userInput)
    if userInput then
      local typed = tonumber(self:GetText())
      Panel.SetAmount(typed and typed >= 1 and tostring(math.floor(typed)) or nil)
    end
  end)
  frame.Amount:SetScript("OnEnterPressed", function(self)
    self:ClearFocus()
  end)
  frame.Amount:SetScript("OnEscapePressed", function(self)
    self:ClearFocus()
  end)
  W.Tooltip(frame.Amount, L["CRAFTP_AMOUNT"], L["CRAFTP_AMOUNT_TIP"])
  frame.Max = W.Button(page, L["CRAFTP_AMOUNT_MAX"], 96, 24, function()
    Panel.SetAmount("max")
  end)
  frame.Max:SetPoint("LEFT", frame.Amount, "RIGHT", 10, 0)
  W.Tooltip(frame.Max, L["CRAFTP_AMOUNT_MAX"], L["CRAFTP_AMOUNT_TIP"])
  frame.Mats:SetPoint("BOTTOMLEFT", frame.Craft, "TOPLEFT", 0, 38)
  frame.Mats:SetPoint("RIGHT", frame, "RIGHT", -12, 0)
  frame.Mats:SetHeight(MAT_ROWS * 20)
  frame.MatsTitle = W.Text(page, "GameFontNormalSmall", "")
  frame.MatsTitle:SetPoint("BOTTOMLEFT", frame.Mats, "TOPLEFT", 0, 4)
  frame.MatsTitle:SetWidth(WIDTH - 24)
  frame.Steps:SetPoint("BOTTOMLEFT", frame.MatsTitle, "TOPLEFT", 0, 8)
  frame.Steps:SetScript("OnSizeChanged", function(list)
    list:FitRows()
  end)
end
Panel.Build = Build

local function Host()
  -- CraftFrame: the old Enchanting window (TBC, Classic Era).
  for _, host in ipairs({ ProfessionsFrame or false, TradeSkillFrame or false, CraftFrame or false }) do
    if host and host.IsShown and host:IsShown() then
      return host
    end
  end
  return nil
end

-- Opens the window on a tab. pinned: the player asked for it (the Workshop): it stays when the
-- profession window closes. Returns true when it is open on that tab.
function Panel.Open(tab, pinned)
  if not (ns.enabled and TabIsOn(tab)) then
    return false
  end
  if not frame then
    Build()
  end
  -- Already open: it stays where it is and as tall as it is. The Workshop's button opens the next
  -- profession by itself, one click after the other: the window must never move under the mouse.
  if not frame:IsShown() then
    local host = Host()
    -- One place for every profession: where you dragged it stays. No place of yours: next to the
    -- profession window, or in the middle when there is none.
    if not W.RestorePlace(frame, PLACE_KEY) then
      Panel.Dock(host)
      state.autoPlaced = host == nil and not ns.Mastercraft.DockedGuide()
    end
    -- Mastercraft's mini guide opens a moment after the profession window: then we move next to it.
    if host and ns.Mastercraft.Active() and C_Timer and C_Timer.After then
      C_Timer.After(0.4, Panel.FollowGuide)
    end
    -- As tall as the profession window (more steps fit), never too short for the Workshop's page.
    local height = host and host.GetHeight and host:GetHeight()
    frame:SetHeight(math.max(HEIGHT, height and height > 300 and height or 0))
    -- A controller: next to the profession window it comes on R3; alone, the window takes it.
    ns.Gamepad.Register(frame, { side = host ~= nil, tabs = StepTab })
  end
  state.pinned = state.pinned or pinned == true
  frame:Show()
  return Panel.SetTab(tab)
end

-- The profession window opened: the window comes with it, on the tab you used last. Already open
-- (the Workshop's button opened this profession): the tab in sight stays.
function Panel.Show()
  if not ns.enabled then
    return
  end
  if frame and frame:IsShown() then
    Panel.Open(state.tab)
    return
  end
  if not ns.Features.IsOn("craftPanel") then
    return -- the Workshop alone never opens by itself
  end
  Panel.Open(TabIsOn(state.lastTab) and state.lastTab or "route")
end

-- The profession window closed: the route goes with it. Not the Workshop tab (its button opens the
-- next profession by itself), and not a window you opened yourself.
function Panel.OnProfessionClosed()
  if not (frame and frame:IsShown()) then
    return
  end
  if state.tab == "route" and not state.pinned then
    Panel.Hide()
  else
    Panel.Refresh()
  end
end

-- The place next to the profession window (no place of yours): past its profession tabs on the
-- right (they were covered), or, with the Mastercraft compatibility mode, to the right of
-- Mastercraft's mini guide when it is docked there too (both sat on the same spot, 10/11/2026).
function Panel.Dock(host)
  frame:ClearAllPoints()
  local guide = ns.Mastercraft.DockedGuide()
  if guide then
    frame:SetPoint("TOPLEFT", guide, "TOPRIGHT", 4, 0)
  elseif host then
    frame:SetPoint("TOPLEFT", host, "TOPRIGHT", 4 + Panel.SideTabsWidth(host), 0)
  else
    frame:SetPoint("CENTER", UIParent, "CENTER", 260, 0)
  end
end

-- Mastercraft's mini guide opened or closed: our panel moves with it (not when you placed ours).
function Panel.FollowGuide()
  if not (frame and frame:IsShown() and ns.Mastercraft.Active()) then
    return
  end
  ns.Mastercraft.WatchGuide(Panel.FollowGuide)
  local place = ns.Config.Get("windowPos")
  if type(place) == "table" and place[PLACE_KEY] then
    return
  end
  -- Nothing to dock to (the Workshop tab, open with no profession window): it stays where it is.
  if not Host() and not ns.Mastercraft.DockedGuide() then
    return
  end
  Panel.Dock(Host())
end

-- How far the profession window's own tabs stick out on its right (the WoW: Forever window has a
-- column of profession tabs there). Read from the window's parts; at least SIDE_TABS in WoW: Forever.
function Panel.SideTabsWidth(host)
  local right = host.GetRight and host:GetRight()
  local most = 0
  local function Look(parent, depth)
    for _, child in ipairs({ parent:GetChildren() }) do
      if child.IsShown and child:IsShown() and child.GetRight then
        local childRight, width = child:GetRight(), child.GetWidth and child:GetWidth() or 0
        if childRight and width > 0 and width <= SIDE_TAB_MAX and childRight > right then
          most = math.max(most, childRight - right)
        end
        if depth < 2 and child.GetChildren then
          Look(child, depth + 1)
        end
      end
    end
  end
  if right and host.GetChildren then
    Look(host, 1)
  end
  if not ns.Compat.IsLegacyAH() then
    most = math.max(most, SIDE_TABS)
  end
  return math.min(math.ceil(most), SIDE_TAB_MAX)
end

function Panel.Hide()
  if frame then
    frame:Hide()
  end
end

function Panel.GetFrame()
  return frame
end

-- Bags and skill change while you craft: the route follows (at most twice a second).
local pending = false
local function RefreshSoon()
  if not (frame and frame:IsShown() and state.tab == "route") or pending then
    return
  end
  pending = true
  if C_Timer and C_Timer.After then
    C_Timer.After(0.5, function()
      pending = false
      Panel.Refresh()
    end)
  else
    pending = false
    Panel.Refresh()
  end
end

Panel.RefreshSoon = RefreshSoon

ns.Events.OnGame("TRADE_SKILL_SHOW", Panel.Show)
ns.Events.OnGame("TRADE_SKILL_CLOSE", Panel.OnProfessionClosed)
ns.Events.OnGame("TRADE_SKILL_LIST_UPDATE", RefreshSoon)
ns.Events.OnGame("TRADE_SKILL_UPDATE", RefreshSoon)
ns.Events.OnGame("BAG_UPDATE_DELAYED", RefreshSoon)
ns.Events.OnGame("SKILL_LINES_CHANGED", RefreshSoon)
ns.Events.On("CraftQueueChanged", RefreshSoon)
-- A tab turned off in the Feature Toggle leaves the window; the other one stays when it is yours
-- to see (the Workshop you opened; the route with a profession window open). Turned on: it is back.
ns.Events.On("FeatureChanged", function(id, on)
  if not (frame and frame:IsShown()) or (id ~= "craftPanel" and id ~= "workshop") then
    return
  end
  if on then
    Layout()
    return
  end
  local gone = id == "craftPanel" and "route" or "workshop"
  if state.tab ~= gone then
    Layout()
    return
  end
  local other = gone == "route" and "workshop" or "route"
  if TabIsOn(other) and ((other == "workshop" and state.pinned) or (other == "route" and Host() ~= nil)) then
    Panel.SetTab(other)
  else
    Panel.Hide()
  end
end)
