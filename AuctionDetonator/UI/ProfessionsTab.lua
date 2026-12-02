-- AuctionDetonator: the Professions tab. Pick a profession, the skill you want and how much gold
-- you want to spend, and get the cheapest route: "from 73 to 91: 40 crafts, the cart costs 4g 80s".
-- What you already have in your bags and bank is used first and costs nothing.
-- The cart lists what to buy (price per unit, total, how many are on sale). Click a line to see
-- its listings. Each Enter buys the next line (it confirms by itself when the price fits).
local _, ns = ...

local Tab = {}
ns.ProfessionsTab = Tab

local L = ns.L
local W = ns.Widgets
local F = ns.Util.FormatMoney

local frame
local state = { profession = nil, plan = nil, selectedLine = nil, listings = nil, mode = "level" }

-- The top card (31/10/2026 design): its height, and where the four views start under it. Two rows
-- since 13/11/2026 (Furi3nt): the views switch on top, the controls of the view under it (on one
-- row, "Price: market value" covered "Level up").
local TOP_HEIGHT = 118
local VIEW_TOP = TOP_HEIGHT + 8
-- A price older than this is an estimate (the same hour as the market health on the left).
local STALE_AGE = 3600
Tab.STALE_AGE = STALE_AGE -- the Profit view colors an older price too
local DASH = "\226\128\148"

-- Each cart line's state as a chip with a word (never the color alone). waiting: no chip.
local STATUS = {
  buying = { "...", "info" }, bought = { "OK", "ok" }, failed = { "PROF_STATUS_FAILED", "bad" },
}

---------------------------------------------------------------- the look of the four views
-- Shared by Level up, Profit and Cooldowns (ProfitCrafts.lua and
-- CooldownsView.lua use them too): rounded panels with a title, a raised strip for the columns'
-- titles, the picked row with a thin orange outline, and a grey word for what is not known.
local Look = {}
Tab.Look = Look

-- A rounded panel with its title (and a note on the right). Content starts W.PANEL_TOP down.
function Look.Panel(parent, title, note)
  local C = W.COLORS
  local panel = CreateFrame("Frame", nil, parent)
  W.Skin(panel, C.panel, C.border, true)
  W.PanelTitle(panel, title, note)
  return panel
end

-- The columns' titles on a raised strip, y from the panel's top. The frame returned holds the
-- titles (W.Caption on it); it lines up with a list placed at x = 8 with its rows 12 px short of
-- the right (the scroll bar), so W.AutoColumns puts the titles right over their cells.
function Look.Header(panel, y)
  local C = W.COLORS
  local strip = panel:CreateTexture(nil, "BACKGROUND", nil, -5)
  strip:SetPoint("TOPLEFT", 6, y)
  strip:SetPoint("TOPRIGHT", -6, y)
  strip:SetHeight(22)
  strip:SetColorTexture(C.raised[1], C.raised[2], C.raised[3], 1)
  local header = CreateFrame("Frame", nil, panel)
  header:SetPoint("TOPLEFT", 8, y - 3)
  header:SetPoint("TOPRIGHT", panel, "TOPRIGHT", -18, y - 3)
  header:SetHeight(16)
  return header
end

-- The picked row: a soft orange fill and a thin orange outline (as in the Sniper). Returns
-- SetPicked(on).
function Look.Selection(row)
  local C = W.COLORS
  local sel = C.rowSelected
  local fill = row:CreateTexture(nil, "BACKGROUND")
  fill:SetAllPoints()
  fill:SetColorTexture(sel[1], sel[2], sel[3], sel[4])
  local marks = { fill }
  for _, edge in ipairs({ { "TOPLEFT", "TOPRIGHT", "h" }, { "BOTTOMLEFT", "BOTTOMRIGHT", "h" },
    { "TOPLEFT", "BOTTOMLEFT", "v" }, { "TOPRIGHT", "BOTTOMRIGHT", "v" } }) do
    local line = row:CreateTexture(nil, "OVERLAY")
    line:SetPoint(edge[1])
    line:SetPoint(edge[2])
    if edge[3] == "v" then
      line:SetWidth(1)
    else
      line:SetHeight(1)
    end
    line:SetColorTexture(C.accent[1], C.accent[2], C.accent[3], 0.85)
    marks[#marks + 1] = line
  end
  local function SetPicked(on)
    for _, mark in ipairs(marks) do
      mark:SetShown(on == true)
    end
  end
  SetPicked(false)
  return SetPicked
end

-- A text in one of the palette's colors.
function Look.Color(color, text)
  return W.Hex(color) .. text .. "|r"
end

-- What is not known: a grey em dash (narrow columns) or a grey "Unknown". Never a 0.
function Look.Dash()
  return Look.Color(W.COLORS.muted, DASH)
end

function Look.Unknown()
  return Look.Color(W.COLORS.muted, L["PROF_UNKNOWN"])
end

-- Money in gold color, or "Unknown".
function Look.Money(copper)
  if not copper then
    return Look.Unknown()
  end
  return Look.Color(W.COLORS.coin, F(copper))
end

-- A gain in green with "+", a loss in red with "-", or "Unknown".
function Look.Gain(copper)
  if not copper then
    return Look.Unknown()
  end
  local C = W.COLORS
  return copper >= 0 and Look.Color(C.profit, "+" .. F(copper)) or Look.Color(C.negative, "-" .. F(-copper))
end

-- A view's status: one line under it (the whole text on the mouse).
function Look.StatusLine(view)
  local text = W.Text(view, "GameFontNormalSmall")
  text:SetPoint("TOPLEFT", view, "BOTTOMLEFT", 6, -3)
  text:SetPoint("TOPRIGHT", view, "BOTTOMRIGHT", -6, -3)
  W.OneLine(text)
  return text
end

---------------------------------------------------------------- Level up

local function SetStatus(text, r, g, b)
  frame.Status:SetText(text or "")
  frame.Status:SetTextColor(r or 1, g or 0.82, b or 0)
end

local function CurrentProfession()
  for _, profession in ipairs(ns.Leveling.Professions()) do
    if profession.name == state.profession then
      return profession
    end
  end
  return nil
end

-- A price of the auction house older than an hour (and not read live since): an estimate.
local function IsStale(line)
  if line.where ~= "ah" or line.live then
    return false
  end
  return (ns.DB.GetAge(line.itemID) or math.huge) > STALE_AGE
end

-- The notes of the Next actions panel, one under the other; the empty ones take no room, so
-- the listings card gets it.
local function LayoutNotes()
  local r = frame.Run
  local previous, gap = r.ToWorkshop, 8
  for _, note in ipairs({ r.Progress, r.Vendor, r.Unpriced }) do
    local on = (note:GetText() or "") ~= ""
    note:SetShown(on)
    note:ClearAllPoints() -- a hidden note keeps no place (nor its tooltip's hover)
    if on then
      note:SetPoint("TOPLEFT", previous, "BOTTOMLEFT", 0, -gap)
      note:SetPoint("RIGHT", r, "RIGHT", -12, 0)
      previous, gap = note, 3
    end
  end
  frame.Listings:SetPoint("TOPLEFT", previous, "BOTTOMLEFT", -2, -10)
end

-- The shopping run of this screen (Trade/ShoppingRun.lua): it never goes on with another screen's.
local RUN_OWNER = "level"

local function UpdateRun()
  local done, total, spent, failed = ns.ShoppingRun.Progress(RUN_OWNER)
  local r = frame.Run
  if ns.ShoppingRun.IsActive(RUN_OWNER) then
    r.Progress:SetText(string.format(L[total == 1 and "PROF_RUN_PROGRESS_ONE" or "PROF_RUN_PROGRESS"], done, total, F(spent)) ..
      (failed > 0 and ("  |cffff4040" .. string.format(L["PROF_RUN_FAILED"], failed) .. "|r") or ""))
    r.Buy:SetText(L["PROF_BUY_NEXT"])
  elseif total > 0 then
    r.Progress:SetText(string.format(L[done - failed == 1 and "PROF_RUN_DONE_ONE" or "PROF_RUN_DONE"], done - failed, F(spent)))
    r.Buy:SetText(L["PROF_BUY_LIST"])
  else
    r.Progress:SetText("")
    r.Buy:SetText(L["PROF_BUY_LIST"])
  end
  LayoutNotes()
  frame.Shopping:Refresh()
end

local function AhLines(plan)
  local lines = {}
  for _, line in ipairs(plan.buy) do
    if line.where == "ah" then
      lines[#lines + 1] = line
    end
  end
  return lines
end

-- The material cost chip: "Est. material cost" (amber) while a price is old or missing, the plain
-- cost once every price is fresh. After Live prices: the cart's cost now.
local function UpdateCost()
  local plan = state.plan
  if not plan then
    return
  end
  local estimate = #plan.unpriced > 0
  for _, line in ipairs(plan.buy) do
    estimate = estimate or not line.unit or IsStale(line)
  end
  local money = F(state.liveTotal or plan.spent) .. ((#plan.unpriced > 0) and " + ?" or "")
  if estimate then
    frame.Cost:Set(string.format(L["PROF_COST_ESTIMATE"], money), "warn")
  else
    frame.Cost:Set(string.format(L["PROF_COST"], money), "accent")
  end
end

-- No route to show: the plan's panel says why (instead of empty lists).
local function ShowPlanEmpty(title, body)
  frame.PlanBody:SetShown(title == nil)
  frame.PlanEmpty:SetShown(title ~= nil)
  if title then
    frame.PlanEmpty:Set(title, body)
  end
end

-- The Gear to disenchant card (UI/DEGearCard.lua): Enchanting only, for the clicked cart line.
-- Another profession: no card, and the listings take its room.
local function UpdateGear()
  local r = frame and frame.Run
  if not (r and r.Gear and frame.Listings) then
    return
  end
  local profession = CurrentProfession()
  local enchanting = profession ~= nil and profession.id == 333
  r.GearSlot:SetShown(enchanting)
  frame.Listings:SetPoint("BOTTOMRIGHT", enchanting and r.GearSlot or r, enchanting and "TOPRIGHT" or "BOTTOMRIGHT",
    -10, enchanting and 4 or 10)
  if enchanting then
    ns.DEGearCard.Update(r.Gear, state.selectedLine, profession.rank)
  end
end

-- The whole route as rows of the recipe list: each step "73-91" with the recipe and how many
-- ("x18", after the name), and the trainer steps as title rows.
function Tab.RouteRows(plan)
  local rows = {}
  for _, row in ipairs(ns.Leveling.RouteRows(plan)) do
    if row.kind == "rank" then
      rows[#rows + 1] = { header = true, text = W.Hex(W.COLORS.warning)
        .. string.format(L["PROF_RANK_STEP"], row.at, row.cap, row.level) .. (row.cost and (", " .. F(row.cost)) or "")
        .. "|r" }
    else
      rows[#rows + 1] = { id = row.id, name = row.name, output = row.output, reagents = row.reagents, learn = row.learn,
        pattern = row.pattern, routeCount = row.qty, count = row.qty,
        rangeText = tostring(row.from or "?") .. "-" .. tostring(row.to or "?"), countText = "" }
    end
  end
  return rows
end

-- The target skill: what you typed or picked (it can pass the rank of now, 75, 150, 225: the route
-- then goes through the trainer), else the profession's cap of now. The number the screen puts in
-- the box by itself (state.autoTarget) is no choice of yours: it follows the cap.
function Tab.TargetFor(profession)
  local text = frame and frame.Target:GetText() or ""
  local mine = state.profession == nil or profession.name == nil or profession.name == state.profession
  local target = mine and text ~= state.autoTarget and tonumber(text) or nil
  if not target or target <= (profession.rank or 0) or target > ns.Leveling.TopCap() then
    target = profession.max or ns.Leveling.TopCap()
  end
  return target
end

local function ShowPlan()
  if frame and frame.Run and frame.Run.Gear then
    UpdateGear() -- a new plan: no line clicked yet
  end
  local plan = state.plan
  local s = frame.Summary
  local r = frame.Run
  if not plan then
    -- No profession yet: say so in the plan's panel (up top it ran under the mode switch).
    s:SetText("")
    if #ns.Leveling.Professions() == 0 then
      ShowPlanEmpty(L["PROF_EMPTY_NONE"], L["PROF_NONE"])
    else
      ShowPlanEmpty(L["PROF_EMPTY_PICK"], L["PROF_PICK"])
    end
    frame.Crafts:SetData({})
    frame.Shopping:SetData({})
    r.Vendor:SetText("")
    r.Unpriced:SetText("")
    r.Buy:Disable()
    r.ToWorkshop:Disable()
    LayoutNotes()
    return
  end
  if plan.recipes == 0 then
    s:SetText("")
    ShowPlanEmpty(L["PROF_EMPTY_RECIPES"], L["PROF_NO_RECIPES"])
  elseif plan.to <= plan.from then
    s:SetText("")
    ShowPlanEmpty(L["PROF_EMPTY_ROUTE"], L["PROF_NO_ROUTE"])
  else
    ShowPlanEmpty(nil)
    -- "SKILL 73-91", "40 crafts" and the cost of the cart (an estimate while prices are old).
    s:SetText(string.upper(string.format(L["PROF_AT_SKILL"], plan.from, plan.to)))
    frame.Crafted:SetText(string.format(L["PROF_PLAN_CRAFTS"], plan.crafted))
    UpdateCost()
  end
  -- The small print: what comes from your bags, and what to learn first.
  local notes = {}
  if #plan.owned > 0 then
    local units = 0
    for _, line in ipairs(plan.owned) do
      units = units + line.qty
    end
    -- What waits in the mailbox (bought at the auction house, or not collected) has its own line.
    local inMail = math.min(units, plan.inMail or 0)
    local fromAlts = math.min(units - inMail, plan.fromAlts or 0) -- "Use what my alts have"
    local here = units - inMail - fromAlts
    if here > 0 then
      notes[#notes + 1] = string.format(L[here == 1 and "PROF_FROM_BAGS_ONE" or "PROF_FROM_BAGS"], here)
    end
    if inMail > 0 then
      notes[#notes + 1] = W.Hex(W.COLORS.warning) .. string.format(L["PROF_FROM_MAIL"], inMail) .. "|r"
    end
    if fromAlts > 0 then
      notes[#notes + 1] = W.Hex(W.COLORS.warning) .. string.format(L["PROF_FROM_ALTS"], fromAlts) .. "|r"
    end
  end
  local learn = 0
  for _, craft in ipairs(plan.crafts) do
    if craft.learn then
      learn = learn + 1
    end
  end
  if learn > 0 then
    notes[#notes + 1] = string.format(L["PROF_LEARN_X"], learn)
  end
  if (plan.earned or 0) > 0 then
    notes[#notes + 1] = string.format(L["PROF_EARN"], F(plan.earned))
  end
  if (plan.limited or 0) > 0 then
    notes[#notes + 1] = string.format(L["PROF_COOLDOWNS_ONCE"], plan.limited)
  end
  -- The trainer on the way: each rank the route needs ("at 75: learn up to 150, level 10, 10s").
  for _, rank in ipairs(plan.ranks or {}) do
    notes[#notes + 1] = W.Hex(W.COLORS.warning) .. string.format(L["PROF_RANK_STEP"], rank.at, rank.cap, rank.level)
      .. (rank.cost and (", " .. F(rank.cost)) or "") .. "|r"
  end
  if plan.stuckLevel then
    notes[#notes + 1] = W.Hex(W.COLORS.warning) .. string.format(L["PROF_STUCK_LEVEL"], plan.to, plan.stuckLevel) .. "|r"
  elseif plan.stuck and plan.recipes > 0 and plan.to > plan.from then
    notes[#notes + 1] = W.Hex(W.COLORS.warning) .. string.format(L["PROF_STUCK"], plan.to) .. "|r"
  end
  if (plan.trainerCost or 0) > 0 then
    notes[#notes + 1] = string.format(L["PROF_TRAINER_COST"], F(plan.trainerCost))
  end
  frame.Notes:SetText(table.concat(notes, "   "))
  -- The recipes that give points now, by color (orange, yellow, green), cheapest first; a recipe
  -- of the route says how many it crafts (CraftPanel.LevelRows, the same list as the Craft route).
  -- Or the whole route, step by step, with the trainer steps (Full route).
  frame.Crafts:SetData(state.routeView and Tab.RouteRows(plan) or ns.CraftPanel.LevelRows(CurrentProfession(), plan))
  frame.Shopping:SetData(plan.buy)
  local vendorCount = 0
  for _, line in ipairs(plan.buy) do
    if line.where == "vendor" then
      vendorCount = vendorCount + 1
    end
  end
  r.Vendor:SetText(vendorCount > 0
    and string.format(L[vendorCount == 1 and "PROF_VENDOR_ITEMS_ONE" or "PROF_VENDOR_ITEMS"], vendorCount) or "")
  r.Unpriced:SetText(#plan.unpriced > 0
    and string.format(L[#plan.unpriced == 1 and "PROF_UNPRICED_ONE" or "PROF_UNPRICED"], #plan.unpriced) or "")
  r.Buy:SetEnabled(#AhLines(plan) > 0)
  r.ToWorkshop:SetEnabled(#(plan.crafts or {}) > 0)
  UpdateRun()
end

local function Calculate()
  local profession = CurrentProfession()
  if not profession then
    state.plan = nil
    ShowPlan()
    return
  end
  -- The cap went up (Journeyman learned): the number the screen put in the box follows it.
  if state.autoTarget and frame.Target:GetText() == state.autoTarget
    and state.autoTarget ~= tostring(profession.max or "") then
    state.autoTarget = tostring(profession.max or "")
    frame.Target:SetText(state.autoTarget)
  end
  local target = Tab.TargetFor(profession)
  state.plan = ns.Leveling.Plan({
    profession = profession.name,
    skillLine = profession.id,
    child = profession.child,
    skill = profession.rank or 1,
    max = target,
    cap = profession.max,
    sell = ns.Config.Get("profSellCrafts") == true,
  })
  state.selectedLine, state.listings, state.liveTotal = nil, nil, nil
  ns.ShoppingRun.Stop(RUN_OWNER) -- this screen's own run only
  ShowPlan()
end

-- MUST run from a click or the Enter key.
function Tab.BuyKey()
  if not state.plan then
    return
  end
  if not ns.ShoppingRun.IsActive(RUN_OWNER) then
    local done, total = ns.ShoppingRun.Progress(RUN_OWNER)
    if total > 0 and done >= total then
      return -- this list is bought; calculate again for a new one
    end
    local lines = AhLines(state.plan)
    if #lines == 0 then
      return
    end
    ns.ShoppingRun.Start(lines, nil, RUN_OWNER)
  end
  ns.ShoppingRun.Next()
  -- What happens now, after the key press. On TBC and Classic Era the price can come inside Next:
  -- its "Enter to confirm" (BuyQuote) stays. Before, "Buying..." was written also while the item was
  -- still searched, and the screen looked stuck.
  local job = ns.Buy.GetPending()
  if job and job.confirmed then
    SetStatus(L["BUYING"])
  elseif job and not job.total then
    SetStatus(L["SEARCHING"]) -- the item's listings first, then the price
  end
  UpdateRun()
end

-- One button with the profession; a click opens the list (each profession once, by name).
local function PickProfession(name)
  state.profession = name
  frame.Picker:SetText(name)
  local profession = CurrentProfession()
  state.autoTarget = tostring(profession and profession.max or "")
  frame.Target:SetText(state.autoTarget)
  Tab.UpdateSkill()
  Calculate()
  if state.mode == "profit" then
    ns.ProfitCrafts.Refresh(profession)
  elseif state.mode == "recipes" then
    ns.RecipeBook.Refresh(profession)
  end
end

-- The live price of every cart line: one search for all of them (up to 100 items).
local function CheckPrices()
  local plan = state.plan
  if not (plan and ns.ahOpen) then
    return
  end
  local ids = {}
  for _, line in ipairs(plan.buy) do
    if line.where == "ah" then
      ids[#ids + 1] = line.itemID
    end
  end
  if #ids == 0 then
    return
  end
  SetStatus(L["SEARCHING"])
  ns.Market.SearchItems(ids, function(rows)
    if state.plan ~= plan or not rows then
      return
    end
    local live = {}
    for _, row in ipairs(rows) do
      live[row.itemID] = row
    end
    local total = 0
    for _, line in ipairs(plan.buy) do
      local row = live[line.itemID]
      if line.where == "ah" then
        if row then
          line.jumped = line.unit and row.minPrice > line.unit * ns.ShoppingRun.TOLERANCE
          line.unit, line.onSale = row.minPrice, row.totalQuantity
          line.total = line.unit * line.qty
          line.live = true -- a price of now: no longer an estimate
        else
          line.onSale = 0
        end
      end
      total = total + (line.total or 0)
    end
    SetStatus(string.format(L["PROF_PRICES_CHECKED"], F(total)), 0.2, 1, 0.2)
    state.liveTotal = total
    UpdateCost()
    frame.Shopping:Refresh()
  end)
end
Tab.CheckPrices = CheckPrices

-- The listings of one cart line, in the side panel.
local function ShowListings(line)
  state.selectedLine, state.listings = line, nil
  UpdateGear()
  local p = frame.Listings
  p.Title:SetText(string.format(L["PROF_LISTINGS_OF"], ns.Search.NameOf(line.itemID) or ("item:" .. line.itemID)))
  p.List:SetData({})
  frame.Shopping:Refresh()
  if not ns.ahOpen then
    p.Empty:SetText(L["SCAN_NEED_AH"])
    return
  end
  p.Empty:SetText(L["SEARCHING"])
  ns.ItemSearch.Search(ns.Compat.MakeItemKey(line.itemID), nil, function(listings)
    if state.selectedLine ~= line then
      return
    end
    state.listings = listings or {}
    p.List:SetData(state.listings)
    p.Empty:SetText(#state.listings == 0 and L["PROF_NONE_ON_SALE"] or "")
  end)
end
Tab.ShowListings = ShowListings

local function ItemTooltip(owner, itemID, spellID)
  GameTooltip:SetOwner(owner, "ANCHOR_RIGHT")
  if itemID then
    GameTooltip:SetItemByID(itemID)
  elseif spellID and GameTooltip.SetSpellByID then
    GameTooltip:SetSpellByID(spellID)
  end
  GameTooltip:Show()
end

local function ItemIcon(itemID)
  local basics = itemID and ns.Compat.GetItemBasics(itemID)
  return basics and basics.icon or ns.Compat.ItemIcon(itemID) or 134400
end
Tab.ItemIcon = ItemIcon
---------------------------------------------------------------- the top card

-- The skill bar: where you are of the profession's maximum, and a mark at the target.
local function UpdateBar()
  local bar = frame.Progress
  local profession = CurrentProfession()
  local width = bar:GetWidth() or 0
  if not profession or width <= 0 then
    bar.Fill:Hide()
    bar.Mark:Hide()
    return
  end
  local maxSkill = math.max(1, profession.max or 300)
  local rank = math.min(maxSkill, profession.rank or 0)
  bar.Fill:SetShown(rank > 0)
  bar.Fill:SetWidth(math.max(1, width * rank / maxSkill))
  local target = tonumber(frame.Target:GetText())
  local marked = state.mode == "level" and target and target > rank and target < maxSkill
  bar.Mark:SetShown(marked == true)
  if marked then
    bar.Mark:ClearAllPoints()
    bar.Mark:SetPoint("CENTER", bar, "LEFT", width * target / maxSkill, 0)
  end
end

-- What the top card shows: the profession (Level up, Recipes), the target skill and the bar
-- (Level up), who and which profession (Profit: ProfitCrafts.lua puts them here), how cooldowns
-- are learned (Cooldowns). The mode switch is always on the right.
local function UpdateTopBar()
  local mode = state.mode
  local any = #ns.Leveling.Professions() > 0
  local usesProfession = mode == "level" or mode == "recipes"
  local picked = CurrentProfession() ~= nil
  frame.NoProfessions:SetShown(false) -- the Level up panel says it (ShowPlan)
  frame.Picker:SetShown(any and usesProfession)
  frame.PickerCaption:SetShown(any and usesProfession)
  frame.Skill:SetShown(any and usesProfession and picked)
  frame.Target:SetShown(any and mode == "level")
  -- The trainer ranks of the target are Level up only: shown in Profit, its "v" sat between the
  -- profession and Refresh (13/11/2026, Furi3nt).
  frame.TargetMenu:SetShown(any and mode == "level")
  frame.TargetCaption:SetShown(any and mode == "level")
  frame.Progress:SetShown(any and usesProfession and picked)
  if mode == "cooldowns" then
    frame.TopNote:SetText(L["CD_HINT"])
  elseif usesProfession and not any then
    frame.TopNote:SetText(L["PROF_NONE"])
  else
    frame.TopNote:SetText("")
  end
  frame.TopNote:SetShown((frame.TopNote:GetText() or "") ~= "")
  UpdateBar()
end

local function RefreshProfessions()
  local professions = ns.Leveling.Professions()
  if #professions > 0 and (not state.profession or not CurrentProfession()) then
    state.profession = professions[1].name
  end
  if #professions > 0 then
    frame.Picker:SetText(state.profession)
  end
  UpdateTopBar()
end

local function ProfessionMenu(owner)
  local items = {}
  for _, profession in ipairs(ns.Leveling.Professions()) do
    items[#items + 1] = {
      label = string.format("%s  (%d/%d)", profession.name, profession.rank or 0, profession.max or 0),
      onClick = function()
        PickProfession(profession.name)
      end,
    }
  end
  W.PopupMenu(owner, items)
end
Tab.ProfessionMenu = ProfessionMenu
Tab.PickProfession = PickProfession

-- The target skill you typed and "sell what you craft" (the craft panel follows the same route).
-- The first value (a budget) is nil: the route is the cheapest way to the target.
function Tab.GetRouteSettings(profession)
  local target = profession and Tab.TargetFor(profession) or ns.Leveling.TopCap()
  return nil, target, ns.Config.Get("profSellCrafts") == true
end

-- The sub-tabs on top: "level" (the cheapest route to a skill), "profit" (what to craft and sell
-- now), "cooldowns" (every alt), "recipes" (every recipe of the profession: where to learn it, who
-- knows it, UI/RecipeBook.lua). The crafts you send with "+" show in the Goblin Workshop (its
-- button on top of every view): the Queue view went away on 13/11/2026.
Tab.MODES = { "level", "profit", "cooldowns", "recipes" }

-- A view the Feature Toggle turned off (the recipe book) is not on the switch.
local function ModeOn(mode)
  return mode ~= "recipes" or ns.Features.IsOn("recipeBook")
end

local function ShowMode()
  local views = { level = frame.Level, profit = frame.Profit, cooldowns = frame.Cooldowns, recipes = frame.Recipes }
  for mode, view in pairs(views) do
    view:SetShown(mode == state.mode)
  end
  frame.Status:SetShown(state.mode == "level") -- the other views have their own line
  frame.Mode:SetValue(state.mode)
  ns.Shell.SetPage("professions_" .. state.mode)
  UpdateTopBar()
  local profession = CurrentProfession()
  if state.mode == "profit" then
    ns.ProfitCrafts.Refresh(profession)
  elseif state.mode == "cooldowns" then
    ns.CooldownsView.Refresh()
  elseif state.mode == "recipes" then
    ns.RecipeBook.Refresh(profession)
  end
end

function Tab.SetMode(mode)
  state.mode = "level"
  for _, known in ipairs(Tab.MODES) do
    if known == mode and ModeOn(mode) then
      state.mode = mode
    end
  end
  if frame then
    ShowMode()
  end
end

function Tab.GetMode()
  return state.mode
end

function Tab.UpdateSkill()
  local profession = CurrentProfession()
  frame.Skill:Set(profession and string.format(L["PROF_SKILL"], profession.rank or 0, profession.max or 0) or "", "info")
  UpdateTopBar()
end

-- The top card: profession, skill, target skill and the skill bar on the left, the mode switch
-- on the right (Profit puts who and which profession where the profession is).
local function BuildTopBar()
  local C = W.COLORS
  local bar = CreateFrame("Frame", nil, frame)
  ns.Tabs.AnchorTopLeft(bar, 0, 0) -- beside the portrait in the Blizzard window
  bar:SetPoint("TOPRIGHT", frame, "TOPRIGHT", 0, 0)
  bar:SetHeight(TOP_HEIGHT)
  W.Skin(bar, C.panel, C.border, true)
  frame.TopBar = bar

  frame.NoProfessions = W.Text(bar, "GameFontDisable", L["PROF_NONE"])
  frame.NoProfessions:SetPoint("LEFT", 12, 0)
  frame.NoProfessions:Hide()

  frame.Picker = W.Button(bar, "", 150, 24, function(self)
    ProfessionMenu(self)
  end)
  frame.Picker:SetPoint("LEFT", bar, "TOPLEFT", 12, -66)
  W.DropdownArrow(frame.Picker)
  W.Tooltip(frame.Picker, L["PROF_PICK_TIP"])
  frame.PickerCaption = W.Caption(bar, L["CD_COL_PROFESSION"])
  frame.PickerCaption:SetPoint("BOTTOMLEFT", frame.Picker, "TOPLEFT", 2, 6)

  -- "Skill 73 / 150" (a specialization, like Gnomish Engineer, in its tooltip).
  frame.Skill = W.Chip(bar, "", "info", 24)
  frame.Skill:SetPoint("LEFT", frame.Picker, "RIGHT", 10, 0)
  frame.Skill:EnableMouse(true)
  W.Tooltip(frame.Skill, function()
    return frame.Skill.Text:GetText() or ""
  end, function()
    local profession = CurrentProfession()
    return profession and profession.childName or nil
  end)

  frame.Target = CreateFrame("EditBox", nil, bar, "InputBoxTemplate")
  frame.Target:SetSize(44, 22)
  frame.Target:SetPoint("LEFT", frame.Skill, "RIGHT", 22, 0)
  frame.Target:SetNumeric(true)
  frame.Target:SetMaxLetters(3)
  frame.Target:SetAutoFocus(false)
  frame.Target:SetJustifyH("CENTER")
  frame.Target:SetScript("OnEnterPressed", function(self)
    self:ClearFocus()
    Calculate()
  end)
  frame.Target:HookScript("OnTextChanged", function(_, userInput)
    if userInput then
      state.autoTarget = nil -- your number now, even the same as the cap
    end
    UpdateBar() -- the mark follows what you type; the route waits for Enter or the button
  end)
  W.Tooltip(frame.Target, L["PROF_TARGET"], L["PROF_TARGET_TIP"])
  -- The caps of the trainer's ranks in one click (75, 150, 225, 300; 375 in TBC Anniversary).
  frame.TargetMenu = W.Button(bar, "v", 20, 22, function(self)
    local items = {}
    for _, rank in ipairs(ns.Leveling.Ranks()) do
      items[#items + 1] = { label = tostring(rank.cap), onClick = function()
        state.autoTarget = nil -- a choice of yours
        frame.Target:SetText(tostring(rank.cap))
        Calculate()
      end }
    end
    W.PopupMenu(self, items)
  end)
  frame.TargetMenu:SetPoint("LEFT", frame.Target, "RIGHT", 2, 0)
  W.Tooltip(frame.TargetMenu, L["PROF_TARGET_RANKS"], L["PROF_TARGET_RANKS_TIP"])
  frame.TargetCaption = W.Caption(bar, L["PROF_TARGET_SKILL"])
  frame.TargetCaption:SetPoint("BOTTOMLEFT", frame.Target, "TOPLEFT", -3, 6)

  -- Four views: Level up (the cheapest route), Profit (what to craft and sell), Cooldowns and
  -- Recipes. The small switch: in German and French the big one left no room for the rest of the card.
  -- Each segment as wide as its own word (fit): "Abklingzeiten" made them all as wide, and the switch
  -- ran over the Profit view's buttons on the left.
  frame.Mode = W.Segmented(bar, 56, {
    { value = "level", label = L["PROF_MODE_LEVEL"] },
    { value = "profit", label = L["PROF_MODE_PROFIT"] },
    { value = "cooldowns", label = L["PROF_MODE_COOLDOWNS"], tip = L["PROF_MODE_COOLDOWNS_TIP"] },
    { value = "recipes", label = L["PROF_MODE_RECIPES"], tip = L["PROF_MODE_RECIPES_TIP"] },
  }, function(value)
    Tab.SetMode(value)
  end, true, true)
  frame.Mode:SetPoint("RIGHT", bar, "TOPRIGHT", -12, -20) -- the top row: the views (the page title says which)
  -- The Goblin Workshop (it crafts the queue) from every view, at the bottom right of the card.
  frame.Workshop = W.Button(bar, L["WORK_OPEN_BUTTON"], 96, 18, function()
    ns.WorkshopWindow.Show()
  end)
  frame.Workshop:SetPoint("TOPRIGHT", bar, "TOPRIGHT", -12, -91)
  W.Tooltip(frame.Workshop, L["WORK_OPEN_BUTTON"], L["WORK_OPEN_TIP"])

  -- A line of text instead of the profession (Cooldowns: how the addon learns them).
  frame.TopNote = W.Text(bar, "GameFontHighlightSmall")
  frame.TopNote:SetPoint("LEFT", bar, "TOPLEFT", 14, -66)
  frame.TopNote:SetPoint("RIGHT", bar, "RIGHT", -14, 0)
  frame.TopNote:SetTextColor(C.muted[1], C.muted[2], C.muted[3])
  W.OneLine(frame.TopNote)

  -- The skill bar along the bottom of the card.
  local progress = CreateFrame("Frame", nil, bar)
  progress:SetPoint("TOPLEFT", 12, -101)
  progress:SetPoint("TOPRIGHT", -114, -101)
  progress:SetHeight(6)
  local track = progress:CreateTexture(nil, "BACKGROUND")
  track:SetAllPoints()
  track:SetColorTexture(C.ground[1], C.ground[2], C.ground[3], 1)
  progress.Fill = progress:CreateTexture(nil, "ARTWORK")
  progress.Fill:SetPoint("TOPLEFT")
  progress.Fill:SetPoint("BOTTOMLEFT")
  progress.Fill:SetWidth(1)
  progress.Fill:SetColorTexture(C.accent[1], C.accent[2], C.accent[3], 1)
  progress.Mark = progress:CreateTexture(nil, "OVERLAY")
  progress.Mark:SetSize(2, 12)
  progress.Mark:SetColorTexture(C.text[1], C.text[2], C.text[3], 0.9)
  progress.Mark:Hide()
  progress:EnableMouse(true)
  progress:SetScript("OnSizeChanged", function()
    UpdateBar()
  end)
  W.Tooltip(progress, function()
    return frame.Skill.Text:GetText() or ""
  end, function()
    local profession = CurrentProfession()
    if not profession then
      return nil
    end
    local _, target = Tab.GetRouteSettings(profession)
    return string.format(L["PROF_BAR_TIP"], profession.rank or 0, target, profession.max or 0)
  end)
  frame.Progress = progress
end
---------------------------------------------------------------- the Level up view

-- "Crafting plan": the route in numbers, what to craft in order and the cart.
local function BuildPlan(main)
  local C = W.COLORS
  -- Off: the cheapest leveling. On: what the route crafts is sold, so crafts that pay come first.
  frame.SellCrafts = W.Checkbox(main, L["PROF_SELL_CRAFTS"], function()
    return ns.Config.Get("profSellCrafts") == true
  end, function(value)
    ns.Config.Set("profSellCrafts", value)
    Calculate()
  end)
  frame.SellCrafts.Label:SetFontObject(W.FontFor("GameFontHighlightSmall"))
  frame.SellCrafts.Label:ClearAllPoints()
  frame.SellCrafts.Label:SetPoint("RIGHT", main, "TOPRIGHT", -14, -17)
  frame.SellCrafts:SetPoint("RIGHT", frame.SellCrafts.Label, "LEFT", -2, 0)
  W.Tooltip(frame.SellCrafts, L["PROF_SELL_CRAFTS"], L["PROF_SELL_CRAFTS_TIP"])
  -- Off (the default): what the alts have shows on each line, and is still bought here. On: it is
  -- taken off (you mail it over before you craft). The Goblin Workshop has the same box (one setting).
  frame.UseAlts = W.Checkbox(main, L["PROF_USE_ALTS"], function()
    return ns.Config.Get("craftUseAlts") == true
  end, function(value)
    ns.Config.Set("craftUseAlts", value)
    Calculate()
  end)
  frame.UseAlts.Label:SetFontObject(W.FontFor("GameFontHighlightSmall"))
  frame.UseAlts.Label:ClearAllPoints()
  frame.UseAlts.Label:SetPoint("RIGHT", frame.SellCrafts, "LEFT", -14, 0)
  frame.UseAlts:SetPoint("RIGHT", frame.UseAlts.Label, "LEFT", -2, 0)
  W.Tooltip(frame.UseAlts, L["PROF_USE_ALTS"], L["PROF_USE_ALTS_TIP"])

  local body = CreateFrame("Frame", nil, main)
  body:SetAllPoints()
  frame.PlanBody = body
  frame.PlanEmpty = W.EmptyState(main, 380)
  frame.PlanEmpty:SetPoint("CENTER", main, "CENTER", 0, -10)
  frame.PlanEmpty:Hide()

  -- The route in numbers: the skills, the crafts (big) and the cost of the cart (a chip).
  frame.Summary = W.Caption(body, "")
  frame.Summary:SetPoint("TOPLEFT", 14, -44)
  frame.Crafted = ns.Widgets.Readable(body:CreateFontString(nil, "OVERLAY", W.SizedFont("GameFontHighlightLarge", 20, true)))
  frame.Crafted:SetPoint("TOPLEFT", frame.Summary, "BOTTOMLEFT", 0, -5)
  frame.Crafted:SetTextColor(C.text[1], C.text[2], C.text[3])
  frame.Cost = W.Chip(body, "", "accent", 24)
  frame.Cost:SetPoint("TOPRIGHT", -14, -56)
  frame.Notes = W.Text(body, "GameFontHighlightSmall")
  frame.Notes:SetPoint("TOPLEFT", 14, -88)
  frame.Notes:SetPoint("RIGHT", body, "RIGHT", -14, 0)
  frame.Notes:SetTextColor(C.muted[1], C.muted[2], C.muted[3])
  W.OneLine(frame.Notes)

  -- What gives points now, by color: a title row per color (the game's arrow), then each recipe:
  -- icon (hover: the item), name (and how many the route crafts), where it turns yellow, green
  -- and grey, the cost of one craft, and "+" (to the queue).
  local craftsLabel = W.Caption(body, L["CRAFTP_LEVEL_LIST"])
  craftsLabel:SetPoint("TOPLEFT", 14, -110)
  frame.CraftsLabel = craftsLabel
  -- By color (what gives points now) or the whole route, step by step (with the trainer steps).
  frame.RouteView = W.Segmented(body, 86, {
    { value = "color", label = L["PROF_VIEW_COLOR"] },
    { value = "route", label = L["PROF_VIEW_ROUTE"], tip = L["PROF_VIEW_ROUTE_TIP"] },
  }, function(value)
    state.routeView = value == "route"
    frame.CraftsLabel:SetText(state.routeView and L["PROF_ROUTE_LIST"] or L["CRAFTP_LEVEL_LIST"])
    ShowPlan()
  end, true)
  frame.RouteView:SetPoint("TOPRIGHT", body, "TOPRIGHT", -14, -104)
  frame.RouteView:SetValue("color")
  -- (The route goes to the Workshop with the button under Buy, in the Next actions panel: SendRoute.)
  frame.Crafts = W.ScrollList(body, 24, 5, function(row)
    row.Icon = row:CreateTexture(nil, "ARTWORK")
    row.Icon:SetSize(20, 20)
    row.Icon:SetPoint("LEFT", 4, 0)
    row.Add = W.Button(row, "+", 22, 20, function(self)
      local craft = self:GetParent().data
      local profession = CurrentProfession()
      -- Asks how many (the route's number is written already); then the line says it went.
      ns.CraftPanel.AddToQueue(craft, profession and profession.name, function(crafts)
        SetStatus(string.format(L["CRAFTP_ADDED_QUEUE"], crafts, craft.name), 0.3, 1, 0.3)
      end)
    end)
    row.Add:SetPoint("RIGHT", -4, 0)
    W.Tooltip(row.Add, L["CRAFTP_ADD_QUEUE"], L["CRAFTP_ADD_QUEUE_TIP"])
    -- The cost and the color levels end left of "+", whatever its width (it covered them).
    row.Count = W.Text(row, "GameFontHighlight", nil, "RIGHT")
    row.Count:SetPoint("RIGHT", row.Add, "LEFT", -10, 0)
    row.Count:SetTextColor(C.coin[1], C.coin[2], C.coin[3])
    row.Range = W.Text(row, "GameFontHighlightSmall", nil, "RIGHT")
    row.Range:SetPoint("RIGHT", row.Add, "LEFT", -96, 0)
    row.Header = W.Text(row, "GameFontNormal")
    row.Header:SetPoint("LEFT", 6, 0)
    row.Range:SetTextColor(C.muted[1], C.muted[2], C.muted[3])
    row.Name = W.ItemText(row, "GameFontHighlightSmall")
    row.Name:SetPoint("LEFT", row.Icon, "RIGHT", 6, 0)
    row.Name:SetPoint("RIGHT", row.Range, "LEFT", -10, 0)
    row.Name:SetJustifyH("LEFT")
    row.Name:SetWordWrap(false)
    row:SetScript("OnEnter", function(self)
      if self.data and not self.data.header then
        ItemTooltip(self, self.data.output, self.data.id)
      end
    end)
    row:SetScript("OnLeave", function()
      GameTooltip:Hide()
    end)
  end, function(row, craft)
    local header = craft.header == true
    row.Header:SetShown(header)
    row.Header:SetText(header and craft.text or "")
    for _, part in ipairs({ row.Icon, row.Name, row.Range, row.Count, row.Add }) do
      part:SetShown(not header)
    end
    if header then
      return
    end
    local icon = craft.output and ItemIcon(craft.output)
    if not craft.output and C_Spell and C_Spell.GetSpellTexture then
      icon = ns.Compat.Plain(C_Spell.GetSpellTexture(craft.id))
    end
    row.Icon:SetTexture(icon or 134400)
    local note = ""
    if craft.pattern then
      note = "  " .. Look.Color(C.muted, string.format(L["PROF_BUY_PATTERN"], craft.pattern.shop.name or "?"))
    elseif craft.learn then
      note = "  " .. Look.Color(C.muted, ns.Leveling.LearnNote(craft.id, craft.yellow))
    end
    -- How many the cheapest route crafts of it, after the name.
    local route = craft.routeCount and ("  " .. Look.Color(C.muted, "x" .. craft.routeCount)) or ""
    row.Name:SetText(craft.name .. route .. note)
    row.Range:SetText(craft.rangeText or ns.CraftPanel.ColorLevels(craft) or "")
    row.Count:SetText(craft.countText or (craft.cost and ns.Util.FormatMoneyShort(craft.cost)) or Look.Color(C.muted, "?"))
  end)
  frame.Crafts:SetPoint("TOPLEFT", body, "TOPLEFT", 8, -126)
  frame.Crafts:SetPoint("BOTTOMRIGHT", body, "TOPRIGHT", -6, -246)
  frame.Crafts:HookScript("OnSizeChanged", function(self)
    self:FitRows()
  end)

  -- The cart: what to buy, with the price of one, the total and how many are on sale; where (a
  -- chip: AH or NPC) and how its purchase went (a chip with a word).
  local buyLabel = W.Caption(body, L["PROF_SHOPPING"])
  buyLabel:SetPoint("TOPLEFT", 14, -254)
  buyLabel:SetPoint("RIGHT", body, "RIGHT", -14, 0)
  buyLabel:SetJustifyH("LEFT")
  buyLabel:SetWordWrap(false)
  local header = Look.Header(body, -270)
  for _, title in ipairs({ L["COL_ITEM"], L["PROF_COL_BUY"], L["PROF_COL_UNIT"], L["PROF_COL_TOTAL"], L["COL_AVAILABLE"] }) do
    W.Caption(header, title):SetPoint("LEFT", 0, 0)
  end
  frame.Shopping = W.ScrollList(body, 24, 6, function(row)
    row.SetPicked = Look.Selection(row)
    row.Icon = row:CreateTexture(nil, "ARTWORK")
    row.Icon:SetSize(20, 20)
    row.Icon:SetPoint("LEFT", 2, 0)
    row.Name = W.ItemText(row, "GameFontHighlightSmall")
    row.Name:SetPoint("LEFT", row.Icon, "RIGHT", 6, 0)
    row.Name:SetWidth(166)
    row.Qty = W.Text(row, "GameFontHighlightSmall")
    row.Qty:SetPoint("LEFT", 190, 0)
    row.Unit = W.Text(row, "GameFontHighlightSmall")
    row.Unit:SetPoint("LEFT", 250, 0)
    row.Total = W.Text(row, "GameFontHighlightSmall")
    row.Total:SetPoint("LEFT", 320, 0)
    row.OnSale = W.Text(row, "GameFontHighlightSmall")
    row.OnSale:SetPoint("LEFT", 400, 0)
    row.Where = W.Chip(row, "", "info", 18)
    row.Where.minWidth = 38
    row.Where:SetPoint("RIGHT", -56, 0)
    row.Status = W.Chip(row, "", "info", 18)
    row.Status.minWidth = 46
    row.Status:SetPoint("RIGHT", -2, 0)
    row:SetScript("OnClick", function(self)
      local line = self.data
      if not line then
        return
      end
      if line.where == "vendor" then
        -- A vendor item: the map pin goes to the closest vendor that sells it.
        local best = line.pattern or ns.Vendors.ShopsFor(line.itemID)[1]
        local shop = best and best.shop
        if shop and ns.Vendors.PinOnMap(shop) then
          SetStatus(string.format(L["OPP_PINNED"], shop.name or "?", ns.Vendors.PlaceName(shop)), 0.2, 1, 0.2)
        elseif shop then
          SetStatus(string.format(L["OPP_GO_TO"], shop.name or "?", ns.Vendors.PlaceName(shop)))
        end
        return
      end
      ShowListings(line)
    end)
    row:SetScript("OnEnter", function(self)
      if not self.data then
        return
      end
      ItemTooltip(self, self.data.itemID)
      -- How old the price is (an hour or more: the cost above says "estimate").
      local age = self.data.where == "ah" and not self.data.live and ns.DB.GetAge(self.data.itemID)
      if age then
        local muted = W.COLORS.muted
        GameTooltip:AddLine(string.format(L["PROF_PRICE_AGE"], ns.Util.FormatAge(age)), muted[1], muted[2], muted[3])
        GameTooltip:Show()
      end
    end)
    row:SetScript("OnLeave", function()
      GameTooltip:Hide()
    end)
  end, function(row, line)
    row.Icon:SetTexture(ItemIcon(line.itemID))
    -- What your alts have of it, after the name ("alts: 46 (Altinha)").
    local alts = ns.Inventory.AltsNote(line.itemID)
    row.Name:SetText((ns.Search.NameOf(line.itemID) or ("item:" .. line.itemID)) .. (alts ~= "" and ("  " .. alts) or ""))
    row.Qty:SetText("x" .. line.qty .. ((line.have or 0) > 0 and ("  " .. Look.Color(C.muted, "+" .. line.have)) or ""))
    -- An old price is an estimate (amber); one that jumped since the plan is amber too.
    if line.unit then
      local stale = IsStale(line)
      row.Unit:SetText(((stale or line.jumped) and W.Hex(C.warning) or W.Hex(C.coin))
        .. F(line.unit) .. "|r")
      row.Total:SetText(Look.Money(line.total or 0))
    else
      row.Unit:SetText(Look.Dash()) -- no price known: never a 0
      row.Total:SetText(Look.Dash())
    end
    local onSale = line.onSale or (line.where == "ah" and (ns.DB.GetRecord(line.itemID) or {}).q) or nil
    row.OnSale:SetText(onSale and tostring(onSale) or Look.Dash())
    if line.where == "vendor" then
      row.Where:Set(L["TAG_VENDOR"], "neutral")
    else
      row.Where:Set(L["TAG_AH"], "info")
    end
    -- Part of a line bought: "12/20" (the rest goes with the next Enter).
    local status = STATUS[line.status or "waiting"]
    if line.status == "partial" then
      row.Status:Set((line.got or 0) .. "/" .. line.qty, "warn")
      row.Status:Show()
    elseif status then
      row.Status:Set(status[1] == "PROF_STATUS_FAILED" and L[status[1]] or status[1], status[2])
      row.Status:Show()
    else
      row.Status:Hide()
    end
    row.SetPicked(state.selectedLine == line)
  end)
  frame.Shopping:SetPoint("TOPLEFT", body, "TOPLEFT", 8, -294)
  frame.Shopping:SetPoint("BOTTOMRIGHT", body, "BOTTOMRIGHT", -6, 8)
  frame.Shopping:HookScript("OnSizeChanged", function(self)
    self:FitRows()
  end)
  W.AutoColumns(frame.Shopping, header, { "Name", "Qty", "Unit", "Total", "OnSale" },
    { offset = 28, right = 104, gap = 8 })
  W.SortColumns(frame.Shopping, header, { "Name", "Qty", "Unit", "Total", "OnSale" }, {
    id = "shopping",
    values = {
      Name = function(line)
        return W.SortText(ns.Search.NameOf(line.itemID))
      end,
      Qty = function(line)
        return line.qty
      end,
      Unit = function(line)
        return line.unit
      end,
      Total = function(line)
        return line.unit and (line.total or 0) or nil
      end,
      OnSale = function(line)
        return line.onSale or (line.where == "ah" and (ns.DB.GetRecord(line.itemID) or {}).q) or nil
      end,
    },
    desc = { Qty = true, Total = true, OnSale = true },
  })
end

-- The route on the screen goes to the Goblin Workshop, every recipe with its crafts. Returns how many.
function Tab.SendRoute()
  local profession = CurrentProfession()
  local sent = state.plan and ns.CraftPanel.SendRoute(state.plan, profession and profession.name) or 0
  SetStatus(string.format(L["PROF_ROUTE_SENT"], sent), 0.3, 1, 0.3)
  if sent > 0 and ns.WorkshopWindow and ns.Features.IsOn("workshop") then
    ns.WorkshopWindow.Show()
  end
  return sent
end

-- "Next actions": find the route, sniff, live prices, Buy (Enter), the notes, the listings of
-- the cart line you click, and a free slot at the bottom (Run.GearSlot).
local function BuildActions(r)
  local C = W.COLORS
  r.Calc = W.Button(r, L["PROF_CALCULATE"], 240, 26, Calculate)
  r.Calc:SetPoint("TOPLEFT", 12, -42)
  W.Tooltip(r.Calc, L["PROF_CALCULATE"], L["PROF_CALCULATE_TIP"])
  -- One above the other: side by side the two ran past the panel in German and French.
  r.Sniff = W.Button(r, L["PROF_SNIFF"], 240, 22, function()
    ns.Market.StartSummary(true)
  end)
  r.Sniff:SetPoint("TOPLEFT", r.Calc, "BOTTOMLEFT", 0, -5)
  W.Tooltip(r.Sniff, L["PROF_SNIFF"], L[ns.Compat.IsLegacyAH() and "PROF_SNIFF_TIP_WAIT" or "PROF_SNIFF_TIP"])
  r.Check = W.Button(r, L["PROF_CHECK_PRICES"], 240, 22, CheckPrices)
  r.Check:SetPoint("TOPLEFT", r.Sniff, "BOTTOMLEFT", 0, -5)
  W.Tooltip(r.Check, L["PROF_CHECK_PRICES"], L["PROF_CHECK_PRICES_TIP"])

  r.Buy = W.Button(r, L["PROF_BUY_LIST"], 240, 34, Tab.BuyKey)
  r.Buy.style = "primary" -- the action of this screen: orange (grey while there is nothing to buy)
  r.Buy:SetPoint("TOPLEFT", r.Check, "BOTTOMLEFT", 0, -10)
  W.Tooltip(r.Buy, L["PROF_BUY_LIST"], L[ns.Compat.IsLegacyAH() and "PROF_HINT_PAGES" or "PROF_HINT"])
  -- The whole route to the Goblin Workshop, in one click and with no questions (CraftPanel.SendRoute);
  -- the Workshop opens with it. Right under Buy: find the route, buy its materials, send it to craft.
  -- (It was a button over the list, only in the "Full route" view, that asked "how many?" per recipe.)
  r.ToWorkshop = W.Button(r, L["PROF_ROUTE_TO_QUEUE"], 240, 24, Tab.SendRoute)
  r.ToWorkshop:SetPoint("TOPLEFT", r.Buy, "BOTTOMLEFT", 0, -6)
  W.Tooltip(r.ToWorkshop, L["PROF_ROUTE_TO_QUEUE"], L["PROF_ROUTE_TO_QUEUE_TIP"])
  frame.RouteToQueue = r.ToWorkshop
  r.Progress = W.Text(r, "GameFontHighlightSmall")
  W.OneLine(r.Progress)
  r.Vendor = W.Text(r, "GameFontHighlightSmall")
  r.Vendor:SetTextColor(C.info[1], C.info[2], C.info[3])
  W.OneLine(r.Vendor)
  r.Unpriced = W.Text(r, "GameFontHighlightSmall")
  r.Unpriced:SetTextColor(C.warning[1], C.warning[2], C.warning[3])
  W.OneLine(r.Unpriced)

  -- Kept free for another card (the lead's "Gear to disenchant"): the panel's width, 110 high.
  r.GearSlot = CreateFrame("Frame", nil, r)
  r.GearSlot:SetPoint("BOTTOMLEFT", 0, 0)
  r.GearSlot:SetPoint("BOTTOMRIGHT", 0, 0)
  r.GearSlot:SetHeight(110)
  local gearHolder = CreateFrame("Frame", nil, r.GearSlot)
  gearHolder:SetPoint("TOPLEFT", 8, 0)
  gearHolder:SetPoint("BOTTOMRIGHT", -10, 10)
  r.Gear = ns.DEGearCard.Create(gearHolder)
  frame.Run = r

  -- The listings of the cart line you click: a card in the room between the notes and the free
  -- slot (LayoutNotes moves its top).
  local listings = CreateFrame("Frame", nil, r)
  listings:SetPoint("TOPLEFT", r.Buy, "BOTTOMLEFT", -2, -10)
  listings:SetPoint("BOTTOMRIGHT", r.GearSlot, "TOPRIGHT", -10, 4)
  W.Skin(listings, C.raised, C.border, true)
  listings.Title = W.Text(listings, "GameFontNormalSmall", L["PROF_LISTINGS_HINT"])
  listings.Title:SetPoint("TOPLEFT", 10, -8)
  listings.Title:SetPoint("RIGHT", -10, 0)
  listings.Title:SetJustifyH("LEFT")
  listings.Title:SetWordWrap(false)
  listings.Title:SetTextColor(C.text[1], C.text[2], C.text[3])
  local listingsLine = W.Divider(listings)
  listingsLine:SetPoint("TOPLEFT", listings.Title, "BOTTOMLEFT", -4, -4)
  listingsLine:SetPoint("RIGHT", -6, 0)
  listings.List = W.ScrollList(listings, 18, 8, function(row)
    row.Price = W.Text(row, "GameFontHighlightSmall")
    row.Price:SetPoint("LEFT", 2, 0)
    row.Qty = W.Text(row, "GameFontHighlightSmall", nil, "RIGHT")
    row.Qty:SetPoint("RIGHT", -4, 0)
  end, function(row, listing)
    row.Price:SetText(Look.Money(listing.unitPrice or 0))
    row.Qty:SetText("x" .. tostring(listing.quantity or 1) .. (listing.mine and ("  " .. L["YOU"]) or ""))
  end)
  listings.List:SetPoint("TOPLEFT", listings.Title, "BOTTOMLEFT", -2, -8)
  listings.List:SetPoint("BOTTOMRIGHT", -6, 6)
  listings.List:HookScript("OnSizeChanged", function(self)
    self:FitRows()
  end)
  listings.Empty = W.Text(listings, "GameFontHighlightSmall", "")
  listings.Empty:SetPoint("TOPLEFT", listings.Title, "BOTTOMLEFT", 0, -10)
  listings.Empty:SetPoint("RIGHT", -10, 0)
  listings.Empty:SetJustifyH("LEFT")
  listings.Empty:SetTextColor(C.muted[1], C.muted[2], C.muted[3])
  frame.Listings = listings
end

-- Feature Toggle: the recipe book can be turned off apart from the tab (its segment goes away).
local function ApplyRecipesFeature()
  local on = ns.Features.IsOn("recipeBook")
  local segments = frame.Mode.segments
  local last = #segments -- Recipes, the last segment
  segments[last]:SetShown(on)
  local width = 4
  for i, segment in ipairs(segments) do
    if i < last or on then
      width = width + (segment:GetWidth() or 0)
    end
  end
  frame.Mode:SetWidth(width)
  if not on and state.mode == "recipes" then
    state.mode = "level"
    ShowMode()
  end
end

function Tab.Create(parent)
  frame = CreateFrame("Frame", nil, parent)
  Tab.frame = frame

  BuildTopBar()

  -- The four views under the top card; the status line under them.
  local level = CreateFrame("Frame", nil, frame)
  level:SetPoint("TOPLEFT", 0, -VIEW_TOP)
  level:SetPoint("BOTTOMRIGHT", 0, 20)
  frame.Level = level
  frame.Profit = ns.ProfitCrafts.Create(frame)
  frame.Cooldowns = ns.CooldownsView.Create(frame)
  frame.Recipes = ns.RecipeBook.Create(frame)
  for _, view in ipairs({ frame.Profit, frame.Cooldowns, frame.Recipes }) do
    view:SetPoint("TOPLEFT", 0, -VIEW_TOP)
    view:SetPoint("BOTTOMRIGHT", 0, 20)
    view:Hide()
  end

  local side = Look.Panel(level, L["PROF_NEXT_ACTIONS"])
  side:SetPoint("TOPRIGHT", 0, 0)
  side:SetPoint("BOTTOMRIGHT", 0, 0)
  side:SetWidth(264)
  local main = Look.Panel(level, L["PROF_PLAN_TITLE"])
  main:SetPoint("TOPLEFT", 0, 0)
  main:SetPoint("BOTTOMRIGHT", side, "BOTTOMLEFT", -8, 0)
  BuildPlan(main)
  BuildActions(side)

  -- The status: one line across the bottom, cut with "..." when long (the whole text on the mouse).
  frame.Status = W.Text(frame, "GameFontNormalSmall")
  frame.Status:SetPoint("BOTTOMLEFT", 6, 3)
  frame.Status:SetPoint("BOTTOMRIGHT", -6, 3)
  W.OneLine(frame.Status)
  LayoutNotes()

  W.ScreenKeys(frame, function(_, key)
    -- A box has the cursor (target skill, quantity, recipe search): Enter is the box's own.
    local typing = (frame.Target.HasFocus and frame.Target:HasFocus()) or ns.ProfitCrafts.IsTyping()
      or ns.RecipeBook.IsTyping()
    if key ~= "ENTER" or typing or state.mode == "recipes" then
      return false -- the recipe book buys nothing
    elseif state.mode == "profit" then
      ns.ProfitCrafts.BuyKey()
      return true
    elseif state.plan and #state.plan.buy > 0 then
      Tab.BuyKey()
      return true
    end
  end)

  ApplyRecipesFeature()
  frame:SetScript("OnShow", function()
    ShowMode()
    RefreshProfessions()
    local profession = CurrentProfession()
    if profession and (frame.Target:GetText() or "") == "" then
      state.autoTarget = tostring(profession.max or "")
      frame.Target:SetText(state.autoTarget)
    end
    Tab.UpdateSkill()
    if not ns.ShoppingRun.IsActive(RUN_OWNER) then
      Calculate()
    end
  end)
  return frame
end

ns.Events.On("ProfessionsChanged", function()
  if frame and frame:IsVisible() then
    RefreshProfessions()
    ShowPlan()
  end
end)

ns.Events.On("ShoppingRunChanged", function()
  if frame and frame:IsVisible() then
    UpdateRun()
  end
end)

ns.Events.On("FeatureChanged", function(id)
  if id == "recipeBook" and frame then
    ApplyRecipesFeature()
  end
end)

ns.Events.On("BuyQuote", function(job)
  if frame and frame:IsVisible() and not job.autoConfirming then
    SetStatus(string.format(L["PROF_CONFIRM"], job.quantity, F(job.total or 0)), 1, 0.82, 0)
  end
end)

-- Every answer says what happened (before, the status kept "Buying..." after a failure).
ns.Events.On("Bought", function(job)
  if frame and frame:IsVisible() and state.mode == "level" and ns.ShoppingRun.Owner() == RUN_OWNER then
    SetStatus(string.format(L["BOUGHT_X"], job.bought or job.quantity or 1, F(job.total or 0)), 0.2, 1, 0.2)
  end
end)

ns.Events.On("BuyFailed", function(reason, detail)
  if frame and frame:IsVisible() and state.mode == "level" then
    local text = ns.Buy.FailText(reason, detail)
    if ns.ShoppingRun.WillRetry() then
      text = string.format(L["PROF_RUN_RETRY"], text) -- the same line goes with the next Enter
    end
    SetStatus(text, 1, 0.25, 0.25)
  end
end)

ns.Events.On("ScanFinished", function()
  if frame and frame:IsVisible() and not ns.ShoppingRun.IsActive(RUN_OWNER) then
    Calculate()
  end
end)