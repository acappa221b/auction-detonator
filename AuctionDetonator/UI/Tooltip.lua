-- AuctionDetonator: price lines in item tooltips (bags, bank, mail, chat links, anywhere):
-- auction price, vendor price, disenchant value (for enchanters) and who has it.
local _, ns = ...

local Tooltip = {}
ns.Tooltip = Tooltip

local L = ns.L
local Plain = ns.Compat.Plain

local LABEL_R, LABEL_G, LABEL_B = 0.2, 0.8, 1.0

local function GetItemIDFromTooltip(tooltip, data)
  local itemID = data and Plain(data.id)
  if itemID then
    return tonumber(itemID)
  end
  if tooltip.GetItem then
    local _, link = tooltip:GetItem()
    link = Plain(link)
    if type(link) == "string" then
      return tonumber(link:match("item:(%d+)"))
    end
  end
  return nil
end

-- Over a bag slot: how many items the stack has (for the "Stack value" line).
local function GetStackCount(tooltip)
  local owner = tooltip.GetOwner and tooltip:GetOwner()
  if not (owner and owner.GetID) then
    return 1
  end
  local bag
  if owner.GetBagID then
    bag = owner:GetBagID()
  elseif owner.GetName and (owner:GetName() or ""):find("^ContainerFrame%d+Item")
    and owner.GetParent and owner:GetParent() and owner:GetParent().GetID then
    bag = owner:GetParent():GetID() -- the old bag frames: the slot's parent is the bag
  end
  if type(bag) ~= "number" or not (C_Container and C_Container.GetContainerItemInfo) then
    return 1
  end
  local ok, info = pcall(C_Container.GetContainerItemInfo, bag, owner:GetID())
  if ok and type(info) == "table" then
    local count = tonumber(Plain(info.stackCount))
    if count and count > 1 then
      return count
    end
  end
  return 1
end

-- withPrices: AH (one item), vendor (one item), stack value and disenchant lines.
-- The inventory lines follow their own option.
-- Disenchant, for every item that can be disenchanted (enchanter or not): the average value
-- of what comes out, then one line per material: chance, name, average amount, price of one.
-- An enchanter whose skill is too low sees "needs 150".
-- A small icon of an item, to the left of its name in our lines (17/11/2026, the owner's request):
-- the materials of a disenchant show what they are at a glance. "" when the game has no icon.
function Tooltip.Icon(itemID)
  local icon = itemID and ns.Compat.ItemIcon(itemID)
  if not icon then
    return ""
  end
  return "|T" .. tostring(icon) .. ":0|t "
end

local function DisenchantLines(itemID, lines)
  local Dis = ns.Disenchant
  if not (Dis and ns.Config.Get("tooltipDisenchant") and Dis.Supported()) then
    return
  end
  local value, complete, mats, skill = Dis.Value(itemID)
  if not value then
    return
  end
  -- After the auction house cut: you sell the materials there (the Sniper and the Workshop say the
  -- same number, 13/11/2026). The lines below keep the price of one unit.
  local right = (value > 0 and ns.Util.FormatMoney(ns.Pricing.Net(value)) or "?") .. (complete and "" or " *")
  local rank = Dis.EnchantingRank()
  if rank and skill and rank < skill then
    right = right .. "  |cff888888" .. string.format(L["TT_DE_NEEDS"], skill) .. "|r"
  end
  lines[#lines + 1] = { L["WORK_DE_VALUE"], right }
  local deLine = lines[#lines]
  for _, mat in ipairs(mats) do
    local info = ns.Compat.GetItemBasics(mat[1])
    local average = (mat[3] + mat[4]) / 2
    local amount = (average == math.floor(average)) and tostring(average) or string.format("%.1f", average)
    local price = ns.DB.GetLatest(mat[1])
    lines[#lines + 1] = {
      string.format("  %d%% %s%s", math.floor(mat[2] * 100 + 0.5), Tooltip.Icon(mat[1]), info and info.name or ("item:" .. mat[1])),
      amount .. " x " .. (price and ns.Util.FormatMoney(price) or "?"),
    }
  end
  return deLine
end

-- GREAT DEAL: buying one at the auction house price pays, in three separate ways (each line can
-- have its own mark): AH (it sells for much more later), Vendor (an NPC pays more), Disenchant
-- (the materials sell for more). Same rules as the KABOOM list (Engine/Opportunities.lua).
function Tooltip.GreatDeals(itemID, latest)
  if not latest then
    return {}
  end
  return (ns.Opportunities.Evaluate(itemID, latest))
end

local function MarkDeal(line)
  if line then
    line[2] = line[2] .. "  |cff20ff20" .. L["TT_GREAT_DEAL"] .. "|r"
  end
end

-- Buy from an NPC, post on the auction house: the cheapest vendor, the AH price after the cut,
-- the profit and its %, and GREAT DEAL by the same rule as the Opportunities tab.
local function ResaleLines(itemID, lines)
  local row = ns.Vendors and ns.Opportunities.Resale and ns.Opportunities.Resale(itemID)
  if not (row and row.profit > 0) then
    return
  end
  local F = ns.Util.FormatMoney
  local where = (row.shop.name or "?") .. " - " .. ns.Vendors.PlaceName(row.shop)
  if row.limited then
    where = where .. ", " .. L["OPP_LIMITED"]
  end
  lines[#lines + 1] = { L["TT_NPC_BUY"], F(row.buy) .. "  |cff888888" .. where .. "|r" }
  lines[#lines + 1] = { L["TT_RESALE"], string.format(L["TT_RESALE_PROFIT"], F(row.sell), F(row.profit),
    math.floor(row.percent * 100 + 0.5)) }
  if row.deal then
    MarkDeal(lines[#lines])
  end
end
Tooltip.ResaleLines = ResaleLines

-- Your own history of an item, from the ledger of the whole account: sold (how many, average,
-- when last), bought, and the sale rate (sold auctions / sold + expired), with the auctions that
-- expired since the last sale.
local function HistoryLines(itemID, lines)
  if not (ns.Config.Get("tooltipHistory") and ns.LedgerQuery) then
    return
  end
  local basics = ns.Compat.GetItemBasics(itemID)
  local history = basics and basics.name and ns.LedgerQuery.Item(basics.name)
  if not history then
    return
  end
  local F = ns.Util.FormatMoney
  if history.sold > 0 then
    lines[#lines + 1] = { L["TT_SOLD"], string.format(L["TT_SOLD_X"], history.sold, F(math.floor(history.avgSell)),
      ns.LedgerQuery.Ago(history.lastSold)) }
  end
  if history.bought > 0 then
    lines[#lines + 1] = { L["TT_BOUGHT"], string.format(L["TT_BOUGHT_X"], history.bought, F(math.floor(history.avgBuy))) }
  end
  if history.rate then
    local color = history.rate >= 0.6 and "|cff40ff40" or (history.rate >= 0.3 and "|cffffd100" or "|cffff6060")
    local right = color .. math.floor(history.rate * 100 + 0.5) .. "%|r"
    if history.expiredSince > 0 then
      right = right .. "  |cffaaaaaa" .. string.format(L["TT_EXPIRED_SINCE"], history.expiredSince) .. "|r"
    end
    lines[#lines + 1] = { L["TT_SALE_RATE"], right }
  end
end
Tooltip.HistoryLines = HistoryLines

-- The hours (A6, docs/PLANO-GRAFICO-HORARIO.md): at most 2 lines, each only when it repeats week after
-- week: the cheapest hours of the day and what the weekly reset usually does (Data/ItemHours.lua).
-- Its own switch (tooltipHourly). A random bonus has no hourly prices.
local function HourLines(itemID, priceKey, lines)
  local IH = ns.ItemHours
  if not (IH and ns.Config.Get("tooltipHourly")) or Tooltip.Busy() or priceKey ~= itemID then
    return
  end
  local entry = IH.Of(itemID)
  if IH.Steady(entry) then
    local cheap = entry.pattern.cheapest
    lines[#lines + 1] = { L["TT_HOURS_CHEAPEST"], ns.Widgets.Hex(ns.Widgets.COLORS.cheaper)
      .. IH.Range(cheap.start, cheap.hours) .. " (" .. IH.PctText(cheap.dev) .. ")|r" }
  end
  local effect, agree, total = IH.SteadyReset(entry)
  if effect then
    lines[#lines + 1] = { L["TT_HOURS_RESET"], string.format(L["TT_HOURS_RESET_X"], IH.PctText(effect), agree, total) }
  end
end
Tooltip.HourLines = HourLines

-- shift: Shift is held, every price is for the whole stack under the mouse.
-- priceKey: the prices of the item's random bonus ("of the Champion", DB.PriceKey), else itemID.
-- The verdict (Engine/Verdict.lua) as the first line: "Best: disenchant  +45s over AH   1g 20s".
-- Shift adds every option with its value for the stack. Nothing is worked out in combat or in an
-- instance: the game's tooltip code runs there with secret values (Mastercraft's report, 10/11/2026).
local SHORT = { ah = "VERDICT_SHORT_AH", vendor = "VERDICT_SHORT_VENDOR", de = "VERDICT_SHORT_DE" }
local LONG = { ah = "VERDICT_AH", vendor = "VERDICT_VENDOR", de = "VERDICT_DE" }

local function Busy()
  if InCombatLockdown and InCombatLockdown() then
    return true
  end
  return IsInInstance ~= nil and ns.Compat.Plain((IsInInstance())) == true
end
Tooltip.Busy = Busy

local function VerdictLines(itemID, count, shift, bound, lines)
  if not (ns.Verdict and ns.Config.Get("tooltipVerdict")) or Busy() then
    return
  end
  local v = ns.Verdict.For(itemID, count, bound)
  if not v then
    return
  end
  local money = ns.Util.FormatMoney
  if v.best == "keep" then
    lines[#lines + 1] = { "|cff79b8ff" .. string.format(L["VERDICT_KEEP"], v.keepFor.need) .. "|r", "" }
  elseif v.tie then
    lines[#lines + 1] = { "|cffffff40" .. string.format(L["VERDICT_TIE"], L[SHORT[v.best]], L[SHORT[v.second]])
      .. "|r |cff9d9d9d(+" .. money(v.gap) .. ")|r", money(v.value) }
  else
    local what = (v.best == "de" and v.alt) and string.format(L["VERDICT_DE_ALT"], v.alt.name or "?") or L[LONG[v.best]]
    local left = "|cff40ff40" .. string.format(L["VERDICT_BEST"], what) .. "|r"
    if v.gap and v.second then
      left = left .. " |cff9d9d9d" .. string.format(L["VERDICT_OVER"], money(v.gap), L[SHORT[v.second]]) .. "|r"
    end
    if v.slow then
      left = left .. " |cff9d9d9d" .. L["VERDICT_SLOW"] .. "|r"
    end
    lines[#lines + 1] = { left, money(v.value) }
  end
  if shift then
    for i, option in ipairs(v.options) do
      lines[#lines + 1] = { "  " .. i .. ". " .. L[SHORT[option.kind]], money(option.value * count), verdictOption = true }
    end
  end
end

-- The recipes that use an item (Crafting.UsedIn: an index built once, then a table read). By default
-- ONE line: "Used in: 12 recipes (3 you know)", where "you" is the account. With Shift, one recipe a
-- row (at most USED_IN_SHIFT): its name on the left (cut to NAME_MOST letters), who of the account
-- knows it on the right (the first one, or nothing), then "+N more". An item the account crafts:
-- the cost of one by its cheapest recipe (every material bought, Leveling.RecipeCost); with Shift,
-- who makes it on the next row. An item you bought: your average cost (the ledger of the account),
-- then the price that pays it back after the cut, each on its own row. One value a cell and never a
-- line break: a long or two-line cell is not measured by the game's tooltip, the names were drawn
-- over each other and the text ran out of the box (13/11/2026). Its own switch (tooltipUsedIn);
-- nothing of it in combat or in an instance. Each line is marked usedIn = "recipe", "craft" or "avg".
local USED_IN_SHIFT, NAME_MOST = 6, 32
local GREY = "|cffaaaaaa"

-- A text cut to `most` letters (UTF-8: a letter can be several bytes), "..." at the end when cut.
local function Cut(text, most)
  text = tostring(text or "?"):gsub("[\r\n]+", " ")
  local letters, cutAt = 0, nil
  for start in text:gmatch("()[%z\1-\127\194-\244][\128-\191]*") do
    letters = letters + 1
    if letters == most - 3 then
      cutAt = start
    end
    if letters > most then
      local _, stop = text:find("^[%z\1-\127\194-\244][\128-\191]*", cutAt)
      return text:sub(1, stop) .. "..."
    end
  end
  return text
end
Tooltip.Cut = Cut

-- The first of the account who knows it, in the class color, or "".
local function FirstName(records)
  local record = records and records[1]
  if not record then
    return ""
  end
  return ns.Account.ClassColor(record) .. Cut(record.name or "?", 16) .. "|r"
end

local function UsedInLines(itemID, shift, lines)
  local C = ns.Crafting
  if not (ns.Config.Get("tooltipUsedIn") and C and C.UsedIn) or Busy() then
    return
  end
  local F = ns.Util.FormatMoney
  local uses = C.UsedIn(itemID)
  if #uses > 0 then
    local known = 0
    for _, use in ipairs(uses) do
      if #use.who > 0 then
        known = known + 1
      end
    end
    lines[#lines + 1] = { L["TT_USED_IN"], string.format(L[#uses == 1 and "TT_USED_IN_ONE" or "TT_USED_IN_X"],
      #uses, known), usedIn = "recipe" }
    if shift then
      local most = math.min(#uses, USED_IN_SHIFT)
      for i = 1, most do
        local use = uses[i]
        local name = Cut(C.RecipeName(use.id), NAME_MOST)
        lines[#lines + 1] = { "  " .. (#use.who > 0 and name or (GREY .. name .. "|r")), FirstName(use.who),
          usedIn = "recipe", recipe = use.id }
      end
      if #uses > most then
        lines[#lines + 1] = { "  " .. GREY .. string.format(L["TT_USED_IN_MORE"], #uses - most) .. "|r", "",
          usedIn = "recipe" }
      end
    end
  end
  local best, maker
  for _, made in ipairs(C.MadeBy(itemID)) do
    local cost = ns.Leveling.RecipeCost(made.recipe)
    local each = cost and cost / C.Made(made.recipe)
    if each and (not best or each < best) then
      best, maker = each, made
    end
  end
  if best then
    lines[#lines + 1] = { L["TT_CRAFT_COST"], F(math.floor(best + 0.5)), usedIn = "craft" }
    local knowers = C.Knowers(maker.id)
    if shift and #knowers > 0 then
      lines[#lines + 1] = { "  " .. L["TT_CRAFT_BY"], FirstName(knowers)
        .. (#knowers > 1 and (" " .. GREY .. "+" .. (#knowers - 1) .. "|r") or ""), usedIn = "craft" }
    end
  end
  local basics = ns.LedgerQuery and ns.Compat.GetItemBasics(itemID)
  local history = basics and basics.name and ns.LedgerQuery.Item(basics.name)
  if history and history.avgBuy then
    local average = math.floor(history.avgBuy)
    lines[#lines + 1] = { L["TT_AVG_COST"], F(average), usedIn = "avg" }
    lines[#lines + 1] = { L["TT_BREAK_EVEN"], F(ns.Pricing.VendorFloor(average)), usedIn = "avg" }
  end
end
Tooltip.UsedInLines = UsedInLines

function Tooltip.BuildLines(itemID, count, withPrices, shift, priceKey, bound)
  priceKey = priceKey or itemID
  count = count or 1
  local stack = shift and count > 1
  local lines = {}
  if not withPrices then
    if ns.Config.Get("tooltipInventory") and ns.Inventory then
      return ns.Inventory.TooltipLines(itemID)
    end
    return lines
  end
  VerdictLines(itemID, count, shift, bound, lines)
  -- Always the price of ONE item. Then the value of the whole stack under the mouse.
  local latest = ns.DB.GetLatest(priceKey)
  local ahLine, vendorLine
  if latest then
    lines[#lines + 1] = stack and { string.format(L["TT_AH_STACK"], count), ns.Util.FormatMoney(latest * count) }
      or { L["TT_AH"], ns.Util.FormatMoney(latest) }
    ahLine = lines[#lines]
  end

  local vendor = ns.Compat.GetVendorPrice(itemID, true)
  if vendor then
    lines[#lines + 1] = stack and { string.format(L["TT_VENDOR_STACK"], count), ns.Util.FormatMoney(vendor * count) }
      or { L["TT_VENDOR"], ns.Util.FormatMoney(vendor) }
    vendorLine = lines[#lines]
  end

  -- What it really sold for (never just a listed price): the market value.
  local sold, soldUnits = ns.DB.GetSold(priceKey)
  if sold then
    lines[#lines + 1] = { L["TT_MARKET_SOLD"], string.format(L["TT_MARKET_SOLD_UNITS"],
      ns.Util.FormatMoney(stack and sold * count or sold), soldUnits) }
  elseif latest then
    lines[#lines + 1] = { L["TT_MARKET_SOLD"], "|cffaaaaaa" .. L["TT_MARKET_SOLD_NONE"] .. "|r" }
  end

  local salesText = latest and ns.Util.SalesText(priceKey)
  if salesText then
    lines[#lines + 1] = { L["TT_SALES"], salesText }
  end
  HourLines(itemID, priceKey, lines)

  -- The value of the stack: what it sells for, else what a vendor pays.
  local unit = sold or vendor
  if count > 1 and unit and not stack then
    lines[#lines + 1] = { string.format(L["TT_STACK"], count), ns.Util.FormatMoney(unit * count) }
  end

  ResaleLines(itemID, lines)
  local deLine = DisenchantLines(itemID, lines)
  local marks = Tooltip.GreatDeals(itemID, latest)
  if marks.ah then
    MarkDeal(ahLine)
  end
  if marks.vendor then
    MarkDeal(vendorLine)
  end
  if marks.de then
    MarkDeal(deLine)
  end

  HistoryLines(itemID, lines)
  UsedInLines(itemID, shift, lines)
  if ns.Config.Get("tooltipInventory") and ns.Inventory then
    for _, line in ipairs(ns.Inventory.TooltipLines(itemID)) do
      lines[#lines + 1] = line
    end
  end
  return lines
end

-- A tooltip gets our lines once per item it shows (two hooks may both fire).
-- Only for tooltips whose "cleared" script we watch, so the mark always goes away.
local done = setmetatable({}, { __mode = "k" })
local watched = setmetatable({}, { __mode = "k" })

-- A soulbound (or account-bound) item: the tooltip says so in its first lines.
local BOUND_TEXTS = { "ITEM_SOULBOUND", "ITEM_ACCOUNTBOUND", "ITEM_BNETACCOUNTBOUND" }
function Tooltip.IsBound(tooltip)
  local name = tooltip and tooltip.GetName and tooltip:GetName()
  local lines = tooltip and tooltip.NumLines and ns.Compat.Plain(tooltip:NumLines()) or 0
  if not name then
    return false
  end
  for i = 2, math.min(lines, 6) do
    local line = _G[name .. "TextLeft" .. i]
    local text = line and line.GetText and ns.Compat.Plain(line:GetText())
    if text then
      for _, key in ipairs(BOUND_TEXTS) do
        if _G[key] and text == _G[key] then
          return true
        end
      end
    end
  end
  return false
end

local function OnItemTooltip(tooltip, data)
  if not ns.enabled or not (ns.Config.Get("tooltipPrices") or ns.Config.Get("tooltipInventory")) then
    return
  end
  if not (tooltip and tooltip.AddDoubleLine) then
    return
  end
  local itemID = GetItemIDFromTooltip(tooltip, data)
  if not itemID then
    return
  end
  -- The link tells the random bonus: its own prices, not the mix of every bonus.
  local link = tooltip.GetItem and select(2, tooltip:GetItem())
  local priceKey = ns.DB.PriceKeyFromLink(itemID, link)
  if watched[tooltip] and done[tooltip] == priceKey then
    return
  end
  done[tooltip] = priceKey
  local shift = IsShiftKeyDown and IsShiftKeyDown() and true or false
  local lines = Tooltip.BuildLines(itemID, GetStackCount(tooltip), ns.Config.Get("tooltipPrices"), shift, priceKey,
    not Busy() and Tooltip.IsBound(tooltip))
  for i = 1, #lines do
    tooltip:AddDoubleLine(lines[i][1], lines[i][2], LABEL_R, LABEL_G, LABEL_B, 1, 1, 1)
  end
  if #lines > 0 and tooltip.Show then
    tooltip:Show()
  end
end

-- The performance log (Core/Perf.lua) times every tooltip of ours.
local BuildItemTooltip = OnItemTooltip
OnItemTooltip = function(tooltip, data)
  local started = ns.Perf.Start()
  BuildItemTooltip(tooltip, data)
  ns.Perf.Stop("Tooltip", started)
end

if TooltipDataProcessor and TooltipDataProcessor.AddTooltipPostCall and Enum and Enum.TooltipDataType then
  TooltipDataProcessor.AddTooltipPostCall(Enum.TooltipDataType.Item, OnItemTooltip)
end

-- Some tooltips may still only call the old "item is set" script.
local function HookOld(tooltip)
  if not (tooltip and tooltip.HookScript and tooltip.HasScript) then
    return
  end
  if tooltip:HasScript("OnTooltipCleared") then
    watched[tooltip] = true
    tooltip:HookScript("OnTooltipCleared", function(self)
      done[self] = nil
    end)
  end
  if tooltip:HasScript("OnTooltipSetItem") then
    tooltip:HookScript("OnTooltipSetItem", function(self)
      OnItemTooltip(self, nil)
    end)
  end
end
for _, name in ipairs({ "GameTooltip", "ItemRefTooltip", "ShoppingTooltip1", "ShoppingTooltip2" }) do
  HookOld(_G[name])
end
