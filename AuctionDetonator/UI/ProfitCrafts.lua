-- Auction Detonator: the Profit mode of the Professions tab. Every recipe a character can make (the
-- ones it knows, read from its profession window; before it opens it, the ones its skill allows),
-- with: who can make it, the cost to make one (materials at the auction house or a vendor, the
-- cheaper), the price on the auction house now (else the price it last SOLD for) and the profit.
-- Best profit first. Pick a character (or all of them) and a profession (or all) at the top.
-- Pick a recipe, say how many to make: the shopping list shows what to buy and where; "Buy" buys
-- the auction house lines (one key per line, like the rest of the addon), "Mark vendors" puts
-- the vendors that sell the rest on your map (in walking order), and "+" (or "Add to Workshop")
-- puts the recipe in the crafting queue: the Goblin Workshop crafts several recipes in a row.
local _, ns = ...

local Profit = {}
ns.ProfitCrafts = Profit

local L = ns.L
local W = ns.Widgets
local F = ns.Util.FormatMoney

local panel
-- who: a character key, or "all" (nil: the character you play). profName: nil = every profession.
-- exits: the ways to sell the item made that count (Furi3nt's idea, 13/11/2026): the auction house,
-- a vendor, disenchanting. onlyGain: only the recipes that pay. Both for this session.
local state = { rows = {}, selected = nil, profession = nil, who = nil, profName = nil,
  exits = { ah = true, vendor = true, de = true }, onlyGain = false }
local EXITS = { "ah", "vendor", "de" }
local MATERIAL_LINES = 4 -- more lines: "+N more" (their cost is in the total)

local function SetStatus(text, r, g, b)
  panel.Status:SetText(text or "")
  panel.Status:SetTextColor(r or 1, g or 0.82, b or 0)
end

-- How many one craft makes (2 to 4: 3, rounded down; Crafting.Made).
local function Made(recipe)
  return ns.Crafting.Made(recipe)
end

-- "3", or "2-4" when it changes from craft to craft.
local function MadeText(recipe)
  local low, high = recipe.qn or 1, recipe.qx or recipe.qn or 1
  return low == high and tostring(low) or (low .. "-" .. high)
end

local function OwnedBy(record, itemID)
  local inv = record and record.inventory or {}
  return ((inv.bags or {})[itemID] or 0) + ((inv.bank or {})[itemID] or 0)
end

-- What you own of an item (bags and bank, this character), plus what the crafter has when the
-- crafter is an alt (you send it the rest).
local function Owned(itemID, crafter)
  local me = ns.Account.Me()
  -- With what waits in your mailbox: the units just bought at the auction house are yours.
  local have = OwnedBy(me, itemID) + (ns.Mailbox and ns.Mailbox.Incoming and ns.Mailbox.Incoming(itemID) or 0)
  if crafter and crafter.key ~= me.key then
    have = have + OwnedBy(crafter, itemID)
  end
  return have
end

-- One material: the price of one and where it is cheaper ("ah" or "vendor"), or nil.
local function MaterialPrice(itemID)
  return ns.Leveling.UnitPrice(itemID)
end
Profit.MaterialPrice = MaterialPrice

-- The characters to look at: who = nil (you), "all" (every character) or a character key.
local function Records(who)
  if who == "all" then
    return ns.Account.All()
  end
  if who then
    local record = ns.Account.Get(who)
    return record and { record } or {}
  end
  return { ns.Account.Me() }
end

-- The professions of a character to look at: the one asked (its own level), or every profession
-- it has that crafts (not the gathering ones).
local function ProfessionsOf(record, profession)
  if profession then
    if record.key == ns.Account.MyKey() then
      return { profession }
    end
    for _, own in ipairs(record.professions or {}) do
      if own.name == profession.name then
        return { own }
      end
    end
    return { { name = profession.name } }
  end
  local list, seen = {}, {}
  for _, own in ipairs(record.professions or {}) do
    if own.name and not seen[own.name] and not ns.Leveling.EXCLUDED[own.id or 0] then
      seen[own.name] = true
      list[#list + 1] = own
    end
  end
  return list
end
Profit.ProfessionsOf = ProfessionsOf

-- The recipes a character can make in a profession: the known ones; before its profession window
-- was ever opened, the trainer and starting recipes its skill allows (marked as a guess).
local function Sources(record, profession)
  local list = {}
  for recipeID, recipe in pairs(record.recipes or {}) do
    if recipe.learned ~= false and ns.Crafting.IsOf(recipeID, recipe, profession.name, profession.id, profession.child) then
      list[#list + 1] = { id = recipeID, recipe = recipe }
    end
  end
  if #list > 0 or not profession.id then
    return list, false
  end
  local skill = profession.rank or 1
  for _, entry in ipairs(ns.Leveling.GameRecipes(ns.Leveling.LineOf(profession.id, profession.child))) do
    local yellow = ns.Leveling.Thresholds(entry.recipe, entry.id)
    if not entry.pattern and yellow and ns.Leveling.LearnLevel(entry.id, yellow) <= skill then
      list[#list + 1] = entry
    end
  end
  return list, #list > 0
end

-- The price to sell at, and where it comes from: the market value ("market": what really sold, so one
-- lonely listing does not inflate the profit), else the cheapest listing now ("listing"), else the
-- last sale ("lastSold"). The option profitSellAt = "listing" takes the cheapest listing first.
local function SellPrice(market, ahNow, lastSold)
  if ns.Config.Get("profitSellAt") == "listing" and ahNow then
    return ahNow, "listing"
  elseif market then
    return market, "market"
  elseif ahNow then
    return ahNow, "listing"
  elseif lastSold then
    return lastSold, "lastSold"
  end
  return nil, nil
end

-- The best exit of one item made: "ah", "vendor" or "de" by the verdict's rule (Engine/Verdict.lua,
-- cached there), and every option with its value. While the queue needs the item, the best of the rest.
local function BestExit(itemID)
  local verdict = ns.Verdict.For(itemID, 1)
  if not verdict then
    return nil, {}
  end
  if verdict.best == "keep" then
    local first = verdict.options[1]
    return first and first.kind or nil, verdict.options
  end
  return verdict.best, verdict.options
end

-- The recipe's name in the game's language now (a record saved under another language kept its
-- old name, Furi3nt's report): the game's own spell name, else what was saved.
local function LiveName(recipeID, recipe)
  local name
  if C_Spell and C_Spell.GetSpellName then
    name = ns.Compat.Plain(C_Spell.GetSpellName(recipeID))
  elseif GetSpellInfo then
    name = ns.Compat.Plain(GetSpellInfo(recipeID))
  end
  if type(name) == "string" and name ~= "" then
    return name
  end
  return recipe.n or ns.Leveling.RecipeName(recipeID)
end
Profit.LiveName = LiveName

-- One recipe in numbers. cost/profit are nil when a material or the sold price is unknown.
local function Numbers(entry)
  local recipe = entry.recipe
  local made = Made(recipe)
  local total, unknown = 0, false
  for _, reagent in ipairs(recipe.r) do
    local price = MaterialPrice(reagent[1])
    if price then
      total = total + price * reagent[2]
    else
      unknown = true
    end
  end
  local cost = not unknown and math.floor(total / made + 0.5) or nil
  local lastSold, soldDay = ns.DB.GetLastSold(recipe.o)
  local record = ns.DB.GetRecord(recipe.o)
  local onSale = record and record.t and record.q or nil
  local ahNow = ns.DB.GetLatest(recipe.o)
  local market = ns.DB.GetMarketValue(recipe.o)
  market = market and market > 0 and market or nil
  local sell, sellFrom = SellPrice(market, ahNow, lastSold)
  -- After the cut, and the deposit when it sells slowly (the verdict's rule, Verdict.AuctionNet).
  local profit, percent, slow
  if cost and sell then
    local net
    net, slow = ns.Verdict.AuctionNet(recipe.o, sell, 1)
    profit = math.floor(net - cost)
    percent = profit / math.max(cost, 1)
  end
  local _, gone24 = ns.DB.SalesPerDay(recipe.o)
  local age = ahNow and ns.DB.GetAge(recipe.o) or nil
  local exit, options = BestExit(recipe.o)
  -- The profit of one item by each way to sell it: the auction house as above; a vendor and
  -- disenchanting by the verdict's values. nil: that way is not there, or the cost is not known.
  -- exitValue: what one item made brings at each way (the auction house before its cut, as the
  -- price column shows it; a vendor; disenchanting).
  local exitProfit, exitThere, exitValue = { ah = profit }, { ah = sell ~= nil }, { ah = sell }
  for _, option in ipairs(options or {}) do
    if option.kind == "vendor" or option.kind == "de" then
      exitThere[option.kind] = true
      exitValue[option.kind] = option.value
      exitProfit[option.kind] = cost and math.floor(option.value - cost) or nil
    end
  end
  return {
    id = entry.id, recipe = recipe, output = recipe.o,
    name = LiveName(entry.id, recipe), exitProfit = exitProfit, exitThere = exitThere, exitValue = exitValue,
    cost = cost, lastSold = lastSold, soldDay = soldDay, onSale = onSale, ahNow = ahNow, market = market,
    profit = profit, percent = percent, sold24 = gone24, slow = slow,
    sell = sell, sellFrom = sellFrom, suggest = ns.DB.SuggestedQuantity(recipe.o),
    exit = exit, exitOptions = options, perDay = ns.Verdict.SoldPerDay(recipe.o),
    age = age, stale = age ~= nil and age > (ns.ProfessionsTab.STALE_AGE or 3600),
  }
end

-- Every recipe that makes an item, with its numbers and who can make it (row.crafters: the
-- character records; row.mine: you can). Known profit first (best %), then the rest.
--   profession: one profession ({ name, id, child, rank }), or nil for every profession.
--   who: nil (you), "all" (every character of the account) or a character key.
-- The second value is true when some recipes are a guess (a profession window never opened).
function Profit.Rows(profession, who)
  local rows, byID, guessed = {}, {}, false
  if not profession and not who then
    return rows, false
  end
  local myKey = ns.Account.MyKey()
  for _, record in ipairs(Records(who)) do
    for _, own in ipairs(ProfessionsOf(record, profession)) do
      local sources, guess = Sources(record, own)
      for _, entry in ipairs(sources) do
        local recipe = entry.recipe
        if recipe.o and recipe.r and #recipe.r > 0 then
          local row = byID[entry.id]
          if not row then
            row = Numbers(entry)
            row.profession, row.crafters, row.guess = own.name, {}, guess
            byID[entry.id] = row
            rows[#rows + 1] = row
          elseif not guess then
            row.guess = false -- someone knows it for sure
          end
          row.crafters[#row.crafters + 1] = record
          row.mine = row.mine or record.key == myKey
          guessed = guessed or guess
        end
      end
    end
  end
  table.sort(rows, function(a, b)
    if (a.percent ~= nil) ~= (b.percent ~= nil) then
      return a.percent ~= nil
    end
    if a.percent and a.percent ~= b.percent then
      return a.percent > b.percent
    end
    return (a.name or "") < (b.name or "")
  end)
  return rows, guessed
end

-- How many crafts the materials allow: what you own plus what is on sale (vendor items: no limit).
function Profit.MaxCrafts(recipe, crafter)
  local most
  for _, reagent in ipairs(recipe.r or {}) do
    local itemID, per = reagent[1], reagent[2]
    local _, where = MaterialPrice(itemID)
    if where ~= "vendor" then
      local onSale = (ns.DB.GetRecord(itemID) or {}).q or 0
      local crafts = math.floor((Owned(itemID, crafter) + onSale) / math.max(per, 1))
      most = most and math.min(most, crafts) or crafts
    end
  end
  return most or math.huge
end

-- The shopping lines to make `units` items: { auction lines }, { vendor lines }, crafts.
-- A line: { itemID, qty (to buy), need (in total), have, unit, total, where, shop, npcID }.
-- crafter: the record of the character who crafts (what it has counts too); nil: you.
function Profit.Lines(recipe, units, crafter)
  local crafts = math.ceil(units / Made(recipe))
  local ah, vendor = {}, {}
  for _, reagent in ipairs(recipe.r or {}) do
    local itemID = reagent[1]
    local need = crafts * reagent[2]
    local have = Owned(itemID, crafter)
    local buy = need - have
    if buy > 0 then
      local price, where, imported = MaterialPrice(itemID)
      local line = { itemID = itemID, qty = buy, need = need, have = have, unit = price,
        total = price and price * buy or nil, where = where, imported = imported }
      if where == "vendor" then
        local best = ns.Vendors and ns.Vendors.ShopsFor(itemID)[1]
        if best then
          line.shop, line.npcID, line.unit = best.shop, best.npcID, best.price or price
          line.total = line.unit and line.unit * buy or nil
        end
        vendor[#vendor + 1] = line
      else
        ah[#ah + 1] = line
      end
    end
  end
  return ah, vendor, crafts
end

-- The list "Craft: <recipe>" of the Buy tab, with the auction house lines.
function Profit.MakeList(row, units)
  local ah = Profit.Lines(row.recipe, units, Profit.Crafter(row))
  local name = string.format(L["CRAFT_LIST_NAME"], row.name or tostring(row.id))
  ns.Lists.Delete(name)
  ns.Lists.Create(name)
  for _, line in ipairs(ah) do
    ns.Lists.Add(name, line.itemID, line.qty)
  end
  return name, ah
end

-- The vendors that sell the vendor lines: a walking route with map pins. Returns the stops, and
-- the names of the items no known vendor sells.
function Profit.MarkVendors(row, units)
  local _, vendor = Profit.Lines(row.recipe, units, Profit.Crafter(row))
  local stops, unknown = {}, {}
  for _, line in ipairs(vendor) do
    if line.shop and line.npcID then
      stops[#stops + 1] = { itemID = line.itemID, buy = line.unit or 0, shop = line.shop, npcID = line.npcID, qty = line.qty }
    else
      unknown[#unknown + 1] = ns.Search.NameOf(line.itemID) or ("item:" .. line.itemID)
    end
  end
  local route = #stops > 0 and ns.VendorRoute.Start(stops) or {}
  return route, unknown
end

-- The character who crafts a row: nil when you can (you); else the first one who knows it.
function Profit.Crafter(row)
  if not row or row.mine or not row.crafters then
    return nil
  end
  return row.crafters[1]
end

-- "Name, Name": who can make a row, in class colors (at most `most` names, then "+N").
function Profit.CrafterNames(row, most)
  local names = {}
  for i, record in ipairs(row.crafters or {}) do
    if most and i > most then
      names[#names + 1] = "+" .. (#row.crafters - most)
      break
    end
    names[#names + 1] = ns.Account.ClassColor(record) .. (record.name or "?") .. "|r"
  end
  return table.concat(names, ", ")
end

-- Puts a row in the crafting queue (Crafting/Queue.lua): make `units` more than the account has
-- now (on top of what the queue already asks). The Goblin Workshop crafts the queue.
function Profit.AddToQueue(row, units)
  units = math.max(1, math.floor(units or 1))
  local recipe = row.recipe
  local info = { name = row.name, profession = row.profession or recipe.p, output = row.output,
    yield = math.max(1, math.floor(Made(recipe))), reagents = recipe.r }
  local owned = ns.CraftQueue.Owned(row.output)
  local old = ns.CraftQueue.Get(row.id)
  local target = math.max(owned, old and old.target or 0) + units
  return ns.CraftQueue.Add(row.id, info, target)
end

---------------------------------------------------------------- the panel

local function Selected()
  return state.selected
end

local function Units()
  return math.max(0, math.floor(tonumber(panel.Detail.Quantity:GetText()) or 1))
end

-- The profit in percent of the cost, with its sign (never the color alone); a grey dash when
-- the cost or the price is not known.
local function Percent(row)
  local C = W.COLORS
  if not row.percent then
    return W.Hex(C.muted) .. "\226\128\148|r"
  end
  local pct = math.floor(row.percent * 100 + 0.5)
  return (pct >= 0 and (W.Hex(C.profit) .. "+") or W.Hex(C.negative)) .. pct .. "%|r"
end

-- Every way to sell is on (the default).
local function AllExits()
  return state.exits.ah and state.exits.vendor and state.exits.de
end

-- The profit and the exit the screen shows for a row. Every way on: the best exit (the verdict's,
-- the tooltip's) and the profit there. Some ways off: the best of the ways that are on.
function Profit.Shown(row)
  if not row then
    return nil, nil
  end
  local byExit = row.exitProfit or { ah = row.profit }
  if AllExits() and row.exit then
    return byExit[row.exit], row.exit
  end
  local best, kind
  for _, exit in ipairs(EXITS) do
    local value = state.exits[exit] and byExit[exit] or nil
    if value ~= nil and (best == nil or value > best) then
      best, kind = value, exit
    end
  end
  if not kind and not AllExits() then
    for _, exit in ipairs(EXITS) do
      if state.exits[exit] and row.exitThere and row.exitThere[exit] then
        return nil, exit -- that way is there, its cost is not known
      end
    end
  end
  return best, kind
end

-- The price column follows the ways to sell that are on (27/11/2026, a player's question: with
-- "Vendor" it showed the auction house price next to a vendor profit). One way on: its name says
-- whose price it is ("AH price now", "NPC price", "Disenchant value"); more: "Price at best exit",
-- the price of the way in the Best exit column.
function Profit.PriceTitle()
  local on, only = 0, nil
  for _, exit in ipairs(EXITS) do
    if state.exits[exit] then
      on, only = on + 1, exit
    end
  end
  if on == 1 and only == "vendor" then
    return L["PROFIT_COL_PRICE_NPC"], L["PROFIT_PRICE_NPC_TIP"]
  elseif on == 1 and only == "de" then
    return L["PROFIT_COL_PRICE_DE"], L["PROFIT_PRICE_DE_TIP"]
  elseif on == 1 then
    return L["PROFIT_COL_PRICE_AH"], L["PROFIT_SELL_TIP"]
  end
  return L["PROFIT_COL_PRICE_EXIT"], L["PROFIT_PRICE_EXIT_TIP"]
end

-- The price of one item made at the way the row shows (the same way as its profit), and that way.
function Profit.ShownPrice(row)
  local _, exit = Profit.Shown(row)
  if exit and row.exitValue then
    return row.exitValue[exit], exit
  end
  return row and row.sell, exit
end

-- The profit % of what the screen shows.
local function ShownPercent(row)
  local profit = Profit.Shown(row)
  return profit ~= nil and row.cost and profit / math.max(row.cost, 1) or nil
end

-- The rows in sight: some ways off, only the recipes whose item can go out one of the ways on;
-- "Only what pays", only a known profit over 0.
function Profit.Visible(rows)
  local out = {}
  for _, row in ipairs(rows or state.rows) do
    local profit, kind = Profit.Shown(row)
    local there = AllExits() or kind ~= nil
    if there and (not state.onlyGain or (profit ~= nil and profit > 0)) then
      out[#out + 1] = row
    end
  end
  return out
end

-- A way to sell on or off. The last one stays on (no way at all would show nothing).
function Profit.SetExit(kind, on)
  if state.exits[kind] == nil then
    return false
  end
  if not on then
    local others = 0
    for _, exit in ipairs(EXITS) do
      others = others + ((exit ~= kind and state.exits[exit]) and 1 or 0)
    end
    if others == 0 then
      return false
    end
  end
  state.exits[kind] = on == true
  if panel then
    Profit.ShowRows()
  end
  return true
end

function Profit.SetOnlyGain(on)
  state.onlyGain = on == true
  if panel then
    Profit.ShowRows()
  end
end

function Profit.Exits()
  return state.exits, state.onlyGain
end

-- "AH", "Vendor", "Disenchant": the verdict's short words, with a capital.
local EXIT_TEXT = { ah = "VERDICT_SHORT_AH", vendor = "VERDICT_SHORT_VENDOR", de = "VERDICT_SHORT_DE" }
local function ExitText(kind)
  local text = EXIT_TEXT[kind] and L[EXIT_TEXT[kind]] or tostring(kind)
  return (text:gsub("^%l", string.upper))
end
Profit.ExitText = ExitText

-- Money in a table cell: two units at most ("12g 45s"), the sign kept.
local function Short(copper)
  return ns.Util.FormatMoneyShort(copper)
end

-- Sold a day: "0", "0.4", "12".
local function PerDayText(perDay)
  if not perDay or perDay <= 0 then
    return W.Hex(W.COLORS.muted) .. "0|r"
  end
  return perDay >= 10 and tostring(math.floor(perDay + 0.5)) or string.format("%.1f", perDay)
end

-- The quantity against what the market has (capped, with a warning), and the shopping list.
local function CheckQuantity()
  local row = Selected()
  local d = panel.Detail
  if not row then
    return 0
  end
  local units = Units()
  local crafter = Profit.Crafter(row)
  local maxCrafts = Profit.MaxCrafts(row.recipe, crafter)
  local maxUnits = maxCrafts == math.huge and math.huge or math.floor(maxCrafts * Made(row.recipe))
  if units > maxUnits then
    d.Warning:SetText(string.format(L["PROFIT_NOT_ENOUGH"], units, maxUnits))
    units = math.max(0, maxUnits)
    d.Quantity:SetText(tostring(units))
  else
    d.Warning:SetText("")
  end
  d.Suggest:SetShown(d.Warning:GetText() == "") -- the warning takes the suggestion's line
  local ah, vendor = Profit.Lines(row.recipe, units, crafter)
  local cost, unknown = 0, false
  local lines = {}
  for _, line in ipairs(ah) do
    lines[#lines + 1] = line
  end
  for _, line in ipairs(vendor) do
    lines[#lines + 1] = line
  end
  local C = W.COLORS
  for i = 1, MATERIAL_LINES do
    local line, text = lines[i], d.Lines[i]
    if line then
      local name = ns.Search.NameOf(line.itemID) or ("item:" .. line.itemID)
      local where = W.Hex(C.muted) .. (line.where == "vendor" and L["TAG_VENDOR"] or L["TAG_AH"]) .. "|r"
      text.Left:SetText(string.format("%dx %s", line.qty, name))
      text.Right:SetText((line.total and (W.Hex(C.coin) .. F(line.total) .. "|r") or (W.Hex(C.muted) .. "?|r"))
        .. "  " .. where)
      text:Show()
    else
      text:Hide()
    end
    if line then
      if line.total then
        cost = cost + line.total
      else
        unknown = true
      end
    end
  end
  for i = MATERIAL_LINES + 1, #lines do
    if lines[i].total then
      cost = cost + lines[i].total
    else
      unknown = true
    end
  end
  d.More:SetText(#lines > MATERIAL_LINES and string.format(L["PROFIT_MORE_LINES"], #lines - MATERIAL_LINES) or "")
  d.NothingToBuy:SetShown(#lines == 0 and units > 0)
  d.Cost:SetText(string.format(L["PROFIT_TO_BUY"], F(cost) .. (unknown and " + ?" or "")))
  -- For how many crafts, and how many items they make: never read as the cost of one item.
  local crafts = units > 0 and math.ceil(units / Made(row.recipe)) or 0
  d.MaterialsTitle:SetText(string.format(L["PROFIT_MATERIALS_FOR"], crafts, crafts * Made(row.recipe)))
  d.Buy:SetEnabled(#ah > 0 and units > 0)
  d.Vendors:SetEnabled(#vendor > 0 and units > 0)
  d.Add:SetEnabled(units > 0)
  return units
end

local function ShowDetail(row)
  state.selected = row
  local d = panel.Detail
  panel.List:Refresh()
  if not row then
    d:Hide()
    return
  end
  d:Show()
  local C = W.COLORS
  local Look = ns.ProfessionsTab.Look
  local basics = ns.Compat.GetItemBasics(row.output)
  d.Icon:SetTexture(basics and basics.icon or ns.Compat.ItemIcon(row.output) or 134400)
  d.Name:SetText(row.name)
  d.Name:SetTextColor(W.QualityColor(basics and basics.quality))
  -- The numbers the addon has; what it does not have says so (never a 0).
  local v = d.Values
  -- The cost of one item; when a craft makes more, how many it makes.
  local made = MadeText(row.recipe)
  v.cost:SetText(Look.Money(row.cost) .. (made ~= "1" and (W.Hex(C.muted) .. "  "
    .. string.format(L["PROFIT_PER_CRAFT"], made) .. "|r") or ""))
  if row.ahNow or row.lastSold then
    v.ahNow:SetText(row.ahNow and (Look.Money(row.ahNow) .. (row.age and ("  " .. W.Hex(row.stale and C.warning
      or C.muted) .. ns.Util.FormatAge(row.age) .. "|r") or "")) or Look.Dash())
  else
    v.ahNow:SetText(W.Hex(C.warning) .. L["PROF_NOT_ENOUGH_DATA"] .. "|r")
  end
  v.lastSold:SetText(row.lastSold and Look.Money(row.lastSold) or Look.Dash())
  v.onSale:SetText(row.onSale and tostring(row.onSale) or Look.Dash())
  local shown, shownExit = Profit.Shown(row)
  v.profit:SetText(shown ~= nil and (Look.Gain(shown) .. "  " .. Percent({ percent = ShownPercent(row) })
    .. (shownExit and ("  " .. W.Hex(C.muted) .. ExitText(shownExit) .. "|r") or "")) or Look.Unknown())
  d.Crafters:SetText(string.format(L["PROFIT_CRAFTERS"], Profit.CrafterNames(row, 4)))
  d.Quantity:SetText(tostring(row.suggest or 1))
  d.Suggest:SetText(row.suggest and string.format(L["PROFIT_SUGGEST"], row.suggest) or L["PROFIT_NO_SALES"])
  CheckQuantity()
end

-- Who a shopping run of this screen belongs to: the recipe and the quantity.
function Profit.RunOwner(row, units)
  return "profit:" .. tostring(row and row.id) .. ":" .. tostring(units)
end

-- MUST run from a click or a key: buys the next auction house line of the list.
function Profit.BuyKey()
  local row = Selected()
  if not row then
    return
  end
  -- The run belongs to this recipe and this quantity: Enter on another recipe starts its own list
  -- (before, it bought the next line of the list made for the recipe before).
  local units = CheckQuantity()
  local owner = Profit.RunOwner(row, units)
  if not ns.ShoppingRun.IsActive(owner) then
    local name, ah = Profit.MakeList(row, units)
    if #ah == 0 then
      return
    end
    SetStatus(string.format(L["PROFIT_LIST_MADE"], name))
    ns.ShoppingRun.Start(ah, nil, owner)
  end
  if ns.ShoppingRun.Next() then
    SetStatus(L["BUYING"])
  end
end

-- The quantity box has the cursor: Enter is the box's own, never a purchase.
function Profit.IsTyping()
  local box = panel and panel.Detail and panel.Detail.Quantity
  return box ~= nil and box.HasFocus ~= nil and box:HasFocus() == true
end

local function MarkVendors()
  local row = Selected()
  if not row then
    return
  end
  local route, unknown = Profit.MarkVendors(row, CheckQuantity())
  if #route > 0 then
    SetStatus(string.format(L["PROFIT_VENDORS_MARKED"], #route), 0.3, 1, 0.3)
  end
  if #unknown > 0 then
    SetStatus(string.format(L["PROFIT_NO_VENDOR"], table.concat(unknown, ", ")), 1, 0.5, 0.3)
  end
end

-- "+" on a row, or "Add to Workshop": the recipe goes in the crafting queue.
local function AddToWorkshop(row, units)
  if not row then
    return
  end
  units = units or row.suggest or 1
  Profit.AddToQueue(row, units)
  SetStatus(string.format(L["PROFIT_ADDED"], units, row.name), 0.3, 1, 0.3)
end

local function RecipeTooltip(owner, row)
  GameTooltip:SetOwner(owner, "ANCHOR_RIGHT")
  GameTooltip:SetItemByID(row.output)
  GameTooltip:AddLine(" ")
  GameTooltip:AddLine(string.format(L["PROFIT_RECIPE"], row.name), 1, 0.82, 0)
  GameTooltip:AddLine(string.format(L["PROFIT_CRAFTERS"], Profit.CrafterNames(row)), 1, 1, 1, true)
  for _, reagent in ipairs(row.recipe.r) do
    local price, where = MaterialPrice(reagent[1])
    GameTooltip:AddDoubleLine(string.format("%s%dx %s", ns.Tooltip.Icon(reagent[1]), reagent[2],
      ns.Search.NameOf(reagent[1]) or ("item:" .. reagent[1])),
      (price and F(price * reagent[2]) or "?") .. (where == "vendor" and ("  |cffaaaaaa" .. L["PROF_AT_VENDOR"] .. "|r") or ""),
      1, 1, 1, 1, 1, 1)
  end
  -- Both prices, whatever the profit uses: the market value (what sold) and the cheapest listing now.
  if row.market then
    GameTooltip:AddDoubleLine(L["TT_MARKET_SOLD"], F(row.market), 0.7, 0.7, 0.7, 1, 1, 1)
  end
  if row.ahNow then
    GameTooltip:AddDoubleLine(L["PROFIT_COL_AH"], F(row.ahNow), 0.7, 0.7, 0.7, 1, 1, 1)
  end
  if row.lastSold then
    GameTooltip:AddDoubleLine(L["PROFIT_COL_LAST_SOLD"], F(row.lastSold), 0.7, 0.7, 0.7, 1, 1, 1)
  end
  if row.slow and row.profit then
    GameTooltip:AddLine(L["PROFIT_DEPOSIT_OFF"], 0.96, 0.68, 0.39, true)
  end
  -- The best exit, and every option with its value for one.
  if row.exit then
    local options = {}
    for _, option in ipairs(row.exitOptions or {}) do
      options[#options + 1] = ExitText(option.kind) .. " " .. F(option.value)
    end
    GameTooltip:AddDoubleLine(L["PROFIT_COL_EXIT"], ExitText(row.exit), 0.7, 0.7, 0.7, 1, 1, 1)
    if #options > 1 then
      GameTooltip:AddLine(table.concat(options, ", "), 0.6, 0.6, 0.6, true)
    end
  end
  if row.sold24 then
    GameTooltip:AddDoubleLine(L["PROFIT_COL_SOLD"], tostring(row.sold24), 0.7, 0.7, 0.7, 1, 1, 1)
  end
  -- How old the auction price is, and what the numbers assume.
  local age = row.ahNow and ns.DB.GetAge(row.output)
  if age then
    local amber = age > (ns.ProfessionsTab.STALE_AGE or 3600)
    GameTooltip:AddLine(string.format(L["PROF_PRICE_AGE"], ns.Util.FormatAge(age)), amber and 0.96 or 0.6,
      amber and 0.68 or 0.6, amber and 0.39 or 0.6)
  end
  GameTooltip:AddLine(L["PROFIT_ASSUMPTIONS"], 0.6, 0.6, 0.6, true)
  if row.guess then
    GameTooltip:AddLine(L["PROFIT_GUESS"], 0.6, 0.6, 0.6, true)
  end
  GameTooltip:Show()
end

---------------------------------------------------------------- who and which profession

-- The characters with something to craft: you first, then the rest by name.
function Profit.Characters()
  local me = ns.Account.Me()
  local list = { me }
  for _, record in ipairs(ns.Account.All()) do
    if record.key ~= me.key and (next(record.recipes or {}) or #ProfessionsOf(record) > 0) then
      list[#list + 1] = record
    end
  end
  return list
end

-- The professions of the characters picked (each name once), by name.
local function ProfessionNames()
  local names, seen = {}, {}
  local records = state.who == "all" and ns.Account.All()
    or { state.who and ns.Account.Get(state.who) or ns.Account.Me() }
  for _, record in ipairs(records) do
    for _, own in ipairs(ProfessionsOf(record)) do
      if not seen[own.name] then
        seen[own.name] = true
        names[#names + 1] = own.name
      end
    end
  end
  table.sort(names)
  return names
end

-- The profession to show: nil (all), or the picked one (yours: with your own level).
local function PickedProfession()
  if not state.profName then
    return nil
  end
  if not state.who or state.who == ns.Account.MyKey() then
    for _, own in ipairs(ns.Leveling.Professions()) do
      if own.name == state.profName then
        return own
      end
    end
  end
  return { name = state.profName }
end

local function UpdatePickers()
  local who = state.who and state.who ~= "all" and ns.Account.Get(state.who)
  local whoText = state.who == "all" and L["PROFIT_WHO_ALL"]
    or ((who and (ns.Account.ClassColor(who) .. (who.name or "?") .. "|r")) or ns.Account.Me().name or "?")
  panel.Who:SetText(whoText)
  panel.Prof:SetText(state.profName or L["PROFIT_PROF_ALL"])
end

-- Picks who and which profession (nil keeps what is there; "all" / false = every one).
function Profit.SetFilter(who, profName)
  if who ~= nil then
    state.who = who ~= ns.Account.MyKey() and who or nil
  end
  if profName ~= nil then
    state.profName = profName or nil
  end
  if panel then
    Profit.Refresh()
  end
end

function Profit.GetFilter()
  return state.who, state.profName
end

local function WhoMenu(owner)
  local items = { { label = L["PROFIT_WHO_ALL"], onClick = function()
    Profit.SetFilter("all")
  end } }
  for _, record in ipairs(Profit.Characters()) do
    items[#items + 1] = { label = ns.Account.ClassColor(record) .. (record.name or "?") .. "|r", onClick = function()
      Profit.SetFilter(record.key)
    end }
  end
  W.PopupMenu(owner, items)
end

local function ProfessionFilterMenu(owner)
  local items = { { label = L["PROFIT_PROF_ALL"], onClick = function()
    Profit.SetFilter(nil, false)
  end } }
  for _, name in ipairs(ProfessionNames()) do
    items[#items + 1] = { label = name, onClick = function()
      Profit.SetFilter(nil, name)
    end }
  end
  W.PopupMenu(owner, items)
end

function Profit.Refresh(profession)
  if not panel then
    return
  end
  state.profession = profession or state.profession
  -- A profession the picked character does not have: back to all of them.
  if state.profName then
    local has = false
    for _, name in ipairs(ProfessionNames()) do
      has = has or name == state.profName
    end
    state.profName = has and state.profName or nil
  end
  UpdatePickers()
  state.rows, state.guess = Profit.Rows(PickedProfession(), state.who or ns.Account.MyKey())
  Profit.ShowRows()
end

-- The list with the ways to sell and "Only what pays" (no new read of the recipes).
function Profit.ShowRows()
  if not panel then
    return
  end
  for _, exit in ipairs(EXITS) do
    local button = panel.Exits and panel.Exits[exit]
    if button then
      W.SetSelected(button, state.exits[exit] == true)
    end
  end
  if panel.PriceTitle then
    panel.PriceTitle:SetText(string.upper((Profit.PriceTitle()))) -- like every column title (W.Caption)
  end
  local rows = Profit.Visible()
  panel.List:SetData(rows, true)
  local filtered = #rows == 0 and #state.rows > 0
  panel.Empty:Set(L[filtered and "PROFIT_FILTER_EMPTY_TITLE" or "PROFIT_EMPTY_TITLE"],
    L[filtered and "PROFIT_FILTER_EMPTY" or "PROFIT_EMPTY"])
  panel.Empty:SetShown(#rows == 0)
  panel.Guess:SetShown(state.guess and #rows > 0)
  local keep
  for _, row in ipairs(rows) do
    if state.selected and row.id == state.selected.id then
      keep = row
    end
  end
  ShowDetail(keep or rows[1])
end

-- The filter bar: who and which profession, in the top card of the Professions tab (where the
-- profession picker of the other views is), and Refresh. A frame of its own over the card: it
-- hides with this view.
local function BuildFilters()
  local top = ns.ProfessionsTab.frame
  local bar = top and top.TopBar
  local filters = CreateFrame("Frame", nil, panel)
  if bar then
    filters:SetAllPoints(bar)
    filters:SetFrameLevel(bar:GetFrameLevel() + 2)
  else
    filters:SetPoint("BOTTOMLEFT", panel, "TOPLEFT", 0, 4)
    filters:SetPoint("BOTTOMRIGHT", panel, "TOPRIGHT", 0, 4)
    filters:SetHeight(60)
  end
  panel.Who = W.Button(filters, "", 150, 24, function(self)
    WhoMenu(self)
  end)
  panel.Who:SetPoint("LEFT", filters, "TOPLEFT", 12, -66)
  W.DropdownArrow(panel.Who)
  W.Tooltip(panel.Who, L["PROFIT_WHO_TIP"], nil, "ANCHOR_BOTTOM")
  W.Caption(filters, L["CD_COL_CHAR"]):SetPoint("BOTTOMLEFT", panel.Who, "TOPLEFT", 2, 6)
  panel.Prof = W.Button(filters, "", 140, 24, function(self)
    ProfessionFilterMenu(self)
  end)
  panel.Prof:SetPoint("LEFT", panel.Who, "RIGHT", 10, 0)
  W.DropdownArrow(panel.Prof)
  W.Tooltip(panel.Prof, L["PROFIT_PROF_TIP"], nil, "ANCHOR_BOTTOM")
  W.Caption(filters, L["CD_COL_PROFESSION"]):SetPoint("BOTTOMLEFT", panel.Prof, "TOPLEFT", 2, 6)
  -- The list again with the prices the addon has now (after a scan or a few purchases).
  panel.RefreshButton = W.Button(filters, L["BIDS_REFRESH"], 80, 24, function()
    Profit.Refresh()
  end)
  W.Tooltip(panel.RefreshButton, L["BIDS_REFRESH"], L["PROFIT_REFRESH_TIP"], "ANCHOR_BOTTOM")
  -- The sale price of the profit: the market value (the default) or the cheapest listing.
  panel.SellAt = W.CycleButton(filters, 180, { { value = "market", label = L["PROFIT_SELL_MARKET"] },
    { value = "listing", label = L["PROFIT_SELL_LISTING"] } }, function(value)
    ns.Config.Set("profitSellAt", value)
    Profit.Refresh()
  end)
  panel.SellAt:SetValue(ns.Config.Get("profitSellAt") == "listing" and "listing" or "market")

  -- Who, profession, Refresh and the sale price on one row (13/11/2026, Furi3nt). A longer text
  -- (a language, the text size) makes the buttons wider: when the row is too narrow, the sale price
  -- goes to a row of its own under it, never over another button.
  local function LayoutProfitFilters()
    local width = filters:GetWidth()
    if not width or width <= 0 then
      return
    end
    W.FitText(panel.Who)
    W.FitText(panel.Prof)
    W.FitText(panel.RefreshButton)
    W.FitText(panel.SellAt)
    panel.RefreshButton:ClearAllPoints()
    panel.RefreshButton:SetPoint("LEFT", panel.Prof, "RIGHT", 10, 0)
    local required = 12 + panel.Who:GetWidth() + 10 + panel.Prof:GetWidth()
      + 10 + panel.RefreshButton:GetWidth() + 10 + panel.SellAt:GetWidth() + 12
    panel.SellAt:ClearAllPoints()
    if required <= width then
      panel.SellAt:SetPoint("LEFT", panel.RefreshButton, "RIGHT", 10, 0)
    else
      -- The row under it (the Workshop button stays clear on the right).
      panel.SellAt:SetPoint("TOPLEFT", filters, "TOPLEFT", 12, -92)
    end
  end
  filters:HookScript("OnSizeChanged", LayoutProfitFilters)
  filters:HookScript("OnShow", LayoutProfitFilters)
  LayoutProfitFilters()
  W.Tooltip(panel.SellAt, L["PROFIT_COL_SELLS"], L["PROFIT_SELL_TIP"], "ANCHOR_BOTTOM")
end

-- "Recipe analysis": the picked recipe in numbers, how many to make, what to buy and the actions.
local function BuildDetail(side)
  local C = W.COLORS
  local d = CreateFrame("Frame", nil, side)
  d:SetAllPoints()
  d.Icon = d:CreateTexture(nil, "ARTWORK")
  d.Icon:SetSize(36, 36)
  d.Icon:SetPoint("TOPLEFT", 12, -40)
  d.Name = W.ItemText(d, "GameFontHighlight")
  d.Name:SetPoint("TOPLEFT", d.Icon, "TOPRIGHT", 10, -2)
  d.Name:SetPoint("RIGHT", -12, 0)
  d.Name:SetJustifyH("LEFT")
  d.Name:SetWordWrap(false)
  d.Crafters = W.Text(d, "GameFontHighlightSmall")
  d.Crafters:SetPoint("TOPLEFT", d.Name, "BOTTOMLEFT", 0, -5)
  d.Crafters:SetPoint("RIGHT", -12, 0)
  d.Crafters:SetTextColor(C.muted[1], C.muted[2], C.muted[3])
  W.OneLine(d.Crafters)

  -- Label on the left, value on the right: craft cost, the AH now, the last sale, on sale, profit.
  d.Values = {}
  for i, line in ipairs({ { "cost", L["PROFIT_CRAFT_COST"] }, { "ahNow", L["PROFIT_COL_AH"] },
    { "lastSold", L["PROFIT_COL_LAST_SOLD"] }, { "onSale", L["COL_AVAILABLE"] }, { "profit", L["QUEUE_COL_PROFIT"] } }) do
    local y = -82 - (i - 1) * 16
    local label = W.Text(d, "GameFontHighlightSmall", line[2])
    label:SetPoint("TOPLEFT", 14, y)
    label:SetTextColor(C.muted[1], C.muted[2], C.muted[3])
    local value = W.Text(d, "GameFontHighlightSmall", "", "RIGHT")
    value:SetPoint("TOPRIGHT", -14, y)
    value:SetPoint("LEFT", label, "RIGHT", 8, 0)
    value:SetWordWrap(false)
    d.Values[line[1]] = value
  end
  local line = W.Divider(d)
  line:SetPoint("TOPLEFT", 12, -168)
  line:SetPoint("TOPRIGHT", -12, -168)

  -- How many to make: - [n] +, the suggestion (or the warning) under it.
  local qtyLabel = W.Text(d, "GameFontHighlightSmall", L["PROFIT_HOW_MANY"])
  qtyLabel:SetPoint("LEFT", d, "TOPLEFT", 14, -184)
  local plus = W.Button(d, "+", 24, 22, function()
    d.Quantity:SetText(tostring(Units() + 1))
    CheckQuantity()
  end)
  plus:SetPoint("RIGHT", d, "TOPRIGHT", -12, -184)
  d.Quantity = CreateFrame("EditBox", nil, d, "InputBoxTemplate")
  d.Quantity:SetSize(48, 22)
  d.Quantity:SetPoint("RIGHT", plus, "LEFT", -6, 0)
  d.Quantity:SetNumeric(true)
  d.Quantity:SetAutoFocus(false)
  d.Quantity:SetJustifyH("CENTER")
  d.Quantity:SetScript("OnEnterPressed", function(self)
    self:ClearFocus()
    CheckQuantity()
  end)
  d.Quantity:SetScript("OnEditFocusLost", CheckQuantity)
  local minus = W.Button(d, "-", 24, 22, function()
    d.Quantity:SetText(tostring(math.max(1, Units() - 1)))
    CheckQuantity()
  end)
  minus:SetPoint("RIGHT", d.Quantity, "LEFT", -10, 0)
  -- One line, two texts: the suggestion, or (in its place) the warning; the whole one on the mouse.
  for _, key in ipairs({ "Suggest", "Warning" }) do
    local text = W.Text(d, "GameFontHighlightSmall")
    text:SetPoint("TOPLEFT", 14, -200)
    text:SetPoint("RIGHT", -14, 0)
    text:SetHeight(14)
    text:SetJustifyH("LEFT")
    text:SetWordWrap(false)
    d[key] = text
  end
  d.Suggest:SetTextColor(C.muted[1], C.muted[2], C.muted[3])
  d.Warning:SetTextColor(C.negative[1], C.negative[2], C.negative[3])
  local hint = CreateFrame("Frame", nil, d)
  hint:SetAllPoints(d.Suggest)
  hint:EnableMouse(true)
  W.Tooltip(hint, L["PROFIT_HOW_MANY"], function()
    local warning = d.Warning:GetText() or ""
    return warning ~= "" and warning or d.Suggest:GetText()
  end)

  -- What to buy for that many: each material, its cost and where (AH or NPC).
  local listTitle = W.Caption(d, L["PROFIT_MATERIALS"])
  listTitle:SetPoint("TOPLEFT", 14, -222)
  d.MaterialsTitle = listTitle
  d.Lines = {}
  for i = 1, MATERIAL_LINES do
    local row = CreateFrame("Frame", nil, d)
    row:SetHeight(15)
    row:SetPoint("TOPLEFT", 14, -236 - (i - 1) * 15)
    row:SetPoint("RIGHT", -14, 0)
    row.Right = W.Text(row, "GameFontHighlightSmall", nil, "RIGHT")
    row.Right:SetPoint("RIGHT", 0, 0)
    row.Left = W.Text(row, "GameFontHighlightSmall")
    row.Left:SetPoint("LEFT", 0, 0)
    row.Left:SetPoint("RIGHT", row.Right, "LEFT", -8, 0)
    row.Left:SetJustifyH("LEFT")
    row.Left:SetWordWrap(false)
    row:Hide()
    d.Lines[i] = row
  end
  d.More = W.Text(d, "GameFontHighlightSmall")
  d.More:SetPoint("TOPLEFT", 14, -236 - MATERIAL_LINES * 15)
  d.More:SetTextColor(C.muted[1], C.muted[2], C.muted[3])
  d.NothingToBuy = W.Text(d, "GameFontHighlightSmall", L["PROFIT_HAVE_ALL"])
  d.NothingToBuy:SetPoint("TOPLEFT", listTitle, "BOTTOMLEFT", 0, -6)
  d.NothingToBuy:SetTextColor(C.profit[1], C.profit[2], C.profit[3])
  d.Cost = W.Text(d, "GameFontHighlight")
  d.Cost:SetPoint("TOPLEFT", 14, -312)
  d.Cost:SetPoint("RIGHT", -14, 0)
  d.Cost:SetJustifyH("LEFT")
  d.Cost:SetWordWrap(false)

  -- The actions, from the bottom: Buy (Enter) in orange, then the map and the Workshop.
  d.Progress = W.Text(d, "GameFontHighlightSmall")
  d.Progress:SetPoint("BOTTOMLEFT", 14, 8)
  d.Progress:SetPoint("RIGHT", -14, 0)
  W.OneLine(d.Progress)
  d.Add = W.Button(d, L["PROFIT_ADD_WORKSHOP"], 244, 22, function()
    AddToWorkshop(Selected(), CheckQuantity())
  end)
  d.Add:SetPoint("BOTTOMLEFT", 12, 26)
  W.Tooltip(d.Add, L["PROFIT_ADD_WORKSHOP"], L["PROFIT_ADD_WORKSHOP_TIP"])
  d.Vendors = W.Button(d, L["PROFIT_MARK_VENDORS"], 244, 22, MarkVendors)
  d.Vendors:SetPoint("BOTTOMLEFT", d.Add, "TOPLEFT", 0, 4)
  W.Tooltip(d.Vendors, L["PROFIT_MARK_VENDORS"], L["PROFIT_MARK_VENDORS_TIP"])
  d.Buy = W.Button(d, L["PROFIT_BUY"], 244, 28, Profit.BuyKey)
  d.Buy.style = "primary" -- Enter does the same
  d.Buy:SetPoint("BOTTOMLEFT", d.Vendors, "TOPLEFT", 0, 6)
  W.Tooltip(d.Buy, L["PROFIT_BUY"], L[ns.Compat.IsLegacyAH() and "PROF_HINT_PAGES" or "PROF_HINT"])
  d:Hide()
  panel.Detail = d
end

function Profit.Create(parent)
  panel = CreateFrame("Frame", nil, parent)
  Profit.panel = panel
  local C = W.COLORS
  local Look = ns.ProfessionsTab.Look
  local side = Look.Panel(panel, L["PROFIT_ANALYSIS"])
  side:SetPoint("TOPRIGHT", 0, 0)
  side:SetPoint("BOTTOMRIGHT", 0, 0)
  side:SetWidth(268)
  local main = Look.Panel(panel, L["PROFIT_TABLE"], L["PROFIT_TABLE_NOTE"])
  main:SetPoint("TOPLEFT", 0, 0)
  main:SetPoint("BOTTOMRIGHT", side, "BOTTOMLEFT", -8, 0)
  BuildFilters()

  -- The recipes: cost to make one, what it sells for (grey: not the price picked at the top; amber:
  -- seen too long ago), profit and profit %, the best exit of the item made and sold a day. Money in
  -- two units at most (the analysis on the right has it whole): eight columns fit next to the name.
  -- Over the table: the ways to sell that count (Furi3nt's idea) and "Only what pays".
  local caption = W.Caption(main, L["PROFIT_EXITS"])
  caption:SetPoint("TOPLEFT", main, "TOPLEFT", 12, -46)
  panel.Exits = {}
  local previous = caption
  for _, exit in ipairs(EXITS) do
    local label = ExitText(exit)
    local button = W.Button(main, label, 60, 22, function()
      Profit.SetExit(exit, not state.exits[exit])
    end)
    button:SetWidth(math.max(44, math.ceil(button:GetFontString() and button:GetFontString():GetStringWidth() or 30) + 22))
    button:SetPoint("LEFT", previous, "RIGHT", previous == caption and 8 or 4, 0)
    W.Tooltip(button, label, L["PROFIT_EXITS_TIP"])
    panel.Exits[exit] = button
    previous = button
  end
  panel.OnlyGain = W.Checkbox(main, L["PROFIT_ONLY_GAIN"], function()
    return state.onlyGain
  end, Profit.SetOnlyGain)
  panel.OnlyGain:SetPoint("LEFT", previous, "RIGHT", 14, 0)
  W.Tooltip(panel.OnlyGain, L["PROFIT_ONLY_GAIN"], L["PROFIT_ONLY_GAIN_TIP"])

  local header = Look.Header(main, -72)
  panel.Header = header
  local priceTitle = function()
    return (Profit.PriceTitle())
  end
  local priceTip = function()
    return select(2, Profit.PriceTitle())
  end
  for _, col in ipairs({ { L["PROFIT_COL_RECIPE"] }, { L["PROFIT_COL_COST"] }, { L["PROFIT_COL_PRICE_EXIT"], priceTip, "price" },
    { L["QUEUE_COL_PROFIT"] }, { L["PROFIT_COL_PERCENT"] }, { L["PROFIT_COL_EXIT"], L["PROFIT_EXIT_TIP"] },
    { L["PROFIT_COL_PER_DAY"], L["PROFIT_PER_DAY_TIP"] } }) do
    local title = W.Caption(header, col[1])
    title:SetPoint("LEFT", 0, 0)
    if col[3] == "price" then
      panel.PriceTitle = title
    end
    if col[2] then
      local hover = CreateFrame("Frame", nil, header)
      hover:SetAllPoints(title)
      hover:EnableMouse(true)
      W.Tooltip(hover, col[3] == "price" and priceTitle or col[1], col[2])
    end
  end
  panel.List = W.ScrollList(main, 26, 13, function(row)
    row.SetPicked = Look.Selection(row)
    row.Icon = row:CreateTexture(nil, "ARTWORK")
    row.Icon:SetSize(20, 20)
    row.Icon:SetPoint("LEFT", 2, 0)
    row.Name = W.ItemText(row, "GameFontHighlightSmall")
    row.Name:SetPoint("LEFT", row.Icon, "RIGHT", 6, 0)
    row.Name:SetWidth(150)
    row.Name:SetWordWrap(false)
    row.Cost = W.Text(row, "GameFontHighlightSmall")
    row.Cost:SetPoint("LEFT", 200, 0)
    row.Sell = W.Text(row, "GameFontHighlightSmall")
    row.Sell:SetPoint("LEFT", 270, 0)
    row.Profit = W.Text(row, "GameFontHighlightSmall")
    row.Profit:SetPoint("LEFT", 340, 0)
    row.Percent = W.Text(row, "GameFontHighlightSmall")
    row.Percent:SetPoint("LEFT", 410, 0)
    for _, key in ipairs({ "Exit", "PerDay" }) do
      row[key] = W.Text(row, "GameFontHighlightSmall")
      row[key]:SetPoint("LEFT", 410, 0)
    end
    -- "+": in the crafting queue (the Goblin Workshop), the suggested quantity.
    row.Add = W.Button(row, "+", 22, 20, function(self)
      AddToWorkshop(self:GetParent().data)
    end)
    row.Add:SetPoint("RIGHT", -2, 0)
    W.Tooltip(row.Add, L["PROFIT_ADD_WORKSHOP"], L["PROFIT_ADD_WORKSHOP_TIP"])
    row:SetScript("OnClick", function(self)
      if self.data then
        ShowDetail(self.data)
      end
    end)
    row:SetScript("OnEnter", function(self)
      if self.data then
        RecipeTooltip(self, self.data)
      end
    end)
    row:SetScript("OnLeave", function()
      GameTooltip:Hide()
    end)
  end, function(row, data)
    local basics = ns.Compat.GetItemBasics(data.output)
    row.Icon:SetTexture(basics and basics.icon or ns.Compat.ItemIcon(data.output) or 134400)
    -- Only the name, like the game (no "~" for a recipe the skill allows but not yet read).
    row.Name:SetText(data.name)
    row.Name:SetTextColor(W.QualityColor(basics and basics.quality))
    row.Cost:SetText(data.cost and (W.Hex(C.coin) .. Short(data.cost) .. "|r") or Look.Unknown())
    -- The price picked at the top (market value or cheapest listing); grey when it is another one (no
    -- market value yet, or only the last sale); amber when the item was seen longer ago than the
    -- Professions screens trust (an estimate: the row's tooltip and the analysis say how old).
    -- The price of the way to sell the row shows (the same way as its profit): the auction house in
    -- coin colour (as above), a vendor in the game's vendor yellow, disenchanting in blue.
    local price, way = Profit.ShownPrice(data)
    local picked = ns.Config.Get("profitSellAt") == "listing" and "listing" or "market"
    local color = (way == "vendor" and C.coin) or (way == "de" and C.info)
      or (data.stale and C.warning) or (data.sellFrom == picked and C.coin) or C.muted
    row.Sell:SetText(price and (W.Hex(color) .. Short(price) .. "|r") or Look.Unknown())
    -- The profit at the exit shown (every way on: the best exit; else the best way that is on).
    local profit, exit = Profit.Shown(data)
    row.Profit:SetText(not profit and Look.Unknown() or (profit >= 0 and W.Hex(C.profit) .. "+"
      .. Short(profit) .. "|r") or (W.Hex(C.negative) .. Short(profit) .. "|r"))
    row.Percent:SetText(Percent({ percent = ShownPercent(data) }))
    row.Exit:SetText(exit and ExitText(exit) or Look.Dash())
    row.PerDay:SetText(PerDayText(data.perDay))
    row.SetPicked(state.selected ~= nil and state.selected.id == data.id)
  end)
  panel.List:SetPoint("TOPLEFT", main, "TOPLEFT", 8, -96)
  panel.List:SetPoint("BOTTOMRIGHT", main, "BOTTOMRIGHT", -6, 26)
  panel.List:HookScript("OnSizeChanged", function(self)
    self:FitRows()
  end)
  local columns = { "Name", "Cost", "Sell", "Profit", "Percent", "Exit", "PerDay" }
  W.AutoColumns(panel.List, header, columns,
    { offset = 28, right = 30, gap = 8, max = { Percent = 60, Exit = 72, PerDay = 60 } })
  W.SortColumns(panel.List, header, columns, {
    id = "profitCrafts",
    values = {
      Name = function(data)
        return W.SortText(data.name)
      end,
      Cost = function(data)
        return data.cost
      end,
      Sell = function(data)
        return data.sell
      end,
      Profit = function(data)
        return (Profit.Shown(data))
      end,
      Percent = function(data)
        return ShownPercent(data)
      end,
      Exit = function(data)
        local _, exit = Profit.Shown(data)
        return exit and W.SortText(ExitText(exit))
      end,
      PerDay = function(data)
        return data.perDay
      end,
    },
    desc = { Sell = true, Profit = true, Percent = true, PerDay = true },
  })
  panel.Empty = W.EmptyState(main, 380)
  panel.Empty:SetPoint("CENTER", main, "CENTER", 0, -10)
  panel.Empty:Set(L["PROFIT_EMPTY_TITLE"], L["PROFIT_EMPTY"])
  panel.Empty:Hide()
  panel.Guess = W.Text(main, "GameFontHighlightSmall", L["PROFIT_GUESS"])
  panel.Guess:SetPoint("BOTTOMLEFT", 14, 8)
  panel.Guess:SetPoint("RIGHT", -14, 0)
  panel.Guess:SetJustifyH("LEFT")
  panel.Guess:SetTextColor(C.muted[1], C.muted[2], C.muted[3])
  W.OneLine(panel.Guess)
  panel.Guess:Hide()

  BuildDetail(side)
  panel.Status = Look.StatusLine(panel)
  return panel
end

ns.Events.On("ShoppingRunChanged", function()
  if panel and panel:IsVisible() then
    -- Only the run of the recipe in sight (another screen's run says nothing here).
    local row = state.selected
    local done, total, spent = ns.ShoppingRun.Progress(row and Profit.RunOwner(row, Units()) or "profit:none")
    panel.Detail.Progress:SetText(total > 0
      and string.format(L[total == 1 and "PROF_RUN_PROGRESS_ONE" or "PROF_RUN_PROGRESS"], done, total, F(spent)) or "")
  end
end)

ns.Events.On("ScanFinished", function()
  if panel and panel:IsVisible() then
    Profit.Refresh()
  end
end)