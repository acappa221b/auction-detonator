-- Auction Detonator: the card of the recipe you click in the profession window. It sits at the top of
-- the Craft route panel (UI/CraftPanel.lua), next to the game's window: nothing of ours goes inside
-- the game's window. What it says, top to bottom:
--   the color now and the chance of a point ("Yellow, 62% chance of a point");
--   what is missing for one craft, and where it comes from (auction house, vendor, your alts);
--   the cost of one craft and the profit after the auction house cut (or "does not sell");
--   for a recipe you do not know: where to learn it (trainer at a skill, a pattern at a vendor);
--   "+ Queue": the recipe goes in the crafting queue.
-- WoW: Forever tells the click (Crafting.lua fires "CraftRecipePicked"); on TBC and Classic Era the
-- old window's selection is followed by Crafting/TradeSkillLegacy.lua, which fires the same event.
local _, ns = ...

local Card = {}
ns.RecipeCard = Card

local L = ns.L
local W = ns.Widgets
local Plain = ns.Compat.Plain

local COLOR_HEX = { orange = "ff8040", yellow = "ffff00", green = "40bf40", grey = "9d9d9d" }
local COLOR_KEY = { orange = "RCARD_ORANGE", yellow = "RCARD_YELLOW", green = "RCARD_GREEN" }
local SOURCE_TRAINER, SOURCE_ITEM = 0, 2

local picked = nil -- the recipe clicked last (cleared when the profession window closes)
local card -- the frame, inside the Craft route panel

-- Units of an item in your bags right now (crafting takes from the bags).
local function InBags(itemID)
  if C_Item and C_Item.GetItemCount then
    return Plain(C_Item.GetItemCount(itemID)) or 0
  end
  if GetItemCount then
    return Plain(GetItemCount(itemID)) or 0
  end
  return 0
end

-- The recipe as the leveling engine reads it: the one the window showed, else the game's table.
local function RecipeOf(recipeID)
  local known = ns.Crafting.GetRecipe(recipeID)
  if known and known.r and #known.r > 0 then
    return known
  end
  local info = ns.CraftQueue.InfoFor(recipeID)
  if not (info and info.reagents and #info.reagents > 0) then
    return nil
  end
  return { r = info.reagents, o = info.output, qn = info.yield or 1, n = info.name }
end

-- Where to learn a recipe you do not know: { kind = "trainer", at = skill } or
-- { kind = "pattern", vendor = name, price = copper } or { kind = "item" } (a drop or a quest).
local function LearnInfo(recipeID, yellow)
  local row = ns.SkillRanges and ns.SkillRanges.recipes[recipeID]
  local source = row and row[7]
  if source == SOURCE_TRAINER then
    return { kind = "trainer", at = ns.Leveling.LearnLevel(recipeID, yellow or 0),
      lines = ns.Leveling.LearnLines(recipeID, yellow) }
  elseif source == SOURCE_ITEM and row[9] then
    local shop = ns.Vendors and ns.Vendors.ShopsFor(row[9])[1]
    if shop then
      return { kind = "pattern", vendor = shop.shop and shop.shop.name or "?", price = shop.price }
    end
    return { kind = "item" }
  end
  return nil
end

-- Everything the card shows, for a recipe at a skill. nil when the recipe is not known at all.
-- { recipeID, name, output, yield, color ("orange" | "yellow" | "green" | "grey" | nil), chance (0-1),
--   mats = { { itemID, need, have, missing, unit, where, onAlts } }, cost, sell, profit,
--   learned, learn = LearnInfo }
function Card.Data(recipeID, skill)
  local recipe = recipeID and RecipeOf(recipeID)
  if not recipe then
    return nil
  end
  skill = skill or 1
  local yellow = ns.Leveling.Thresholds(recipe, recipeID)
  local color = ns.Leveling.ColorAt(recipe, recipeID, skill)
  if not color and yellow then
    color = "grey"
  end
  local mats = {}
  for _, reagent in ipairs(recipe.r) do
    local itemID, need = reagent[1], reagent[2]
    local have = InBags(itemID)
    local unit, where = ns.Leveling.UnitPrice(itemID)
    local onAlts = ns.Inventory.OnAlts(itemID)
    mats[#mats + 1] = { itemID = itemID, need = need, have = have, missing = math.max(0, need - have), unit = unit,
      where = where or "ah", onAlts = onAlts }
  end
  local cost = ns.Leveling.RecipeCost(recipe)
  local yield = recipe.qn or 1
  local sell = recipe.o and (ns.DB.GetMarketValue(recipe.o) or ns.DB.GetLatest(recipe.o)) or nil
  local profit = cost and sell and math.floor(ns.Pricing.Net(sell) * yield - cost) or nil
  local known = ns.Crafting.GetRecipe(recipeID)
  local learned = (known ~= nil and known.learned ~= false) or ns.Crafting.Knows(recipeID)
  return { recipeID = recipeID, name = recipe.n or ns.Leveling.RecipeName(recipeID), output = recipe.o, yield = yield,
    color = color, chance = ns.Leveling.Chance(recipe, skill, recipeID), mats = mats, cost = cost, sell = sell,
    profit = profit, learned = learned, learn = not learned and LearnInfo(recipeID, yellow) or nil,
    reagents = recipe.r }
end

local function Money(copper)
  return ns.Util.FormatMoneyShort(copper)
end

-- The card's text lines (color and chance; what is missing; cost and profit; where to learn).
function Card.Lines(data)
  local lines = {}
  if data.color == "grey" then
    lines[#lines + 1] = "|cff" .. COLOR_HEX.grey .. L["RCARD_GREY"] .. "|r"
  elseif data.color then
    lines[#lines + 1] = "|cff" .. COLOR_HEX[data.color] .. L[COLOR_KEY[data.color]] .. "|r  "
      .. string.format(L["RCARD_CHANCE"], math.floor(data.chance * 100 + 0.5))
  else
    lines[#lines + 1] = "|cff" .. COLOR_HEX.grey .. L["RCARD_NO_LEVELS"] .. "|r"
  end
  local missing = {}
  for _, mat in ipairs(data.mats) do
    if mat.missing > 0 then
      local place = mat.where == "vendor" and L["TAG_VENDOR"] or L["TAG_AH"]
      local price = mat.unit and (" " .. Money(mat.unit)) or ""
      local alts = (mat.onAlts or 0) > 0 and (" |cff9d9d9d" .. string.format(L["QUEUE_ALTS_SHORT"], mat.onAlts) .. "|r")
        or ""
      missing[#missing + 1] = string.format("%d %s |cffaaaaaa(%s%s)|r%s", mat.missing,
        ns.Search.NameOf(mat.itemID) or ("item:" .. mat.itemID), place, price, alts)
    end
  end
  lines[#lines + 1] = #missing == 0 and ("|cff40ff40" .. L["RCARD_HAVE_ALL"] .. "|r")
    or (L["RCARD_MISSING"] .. " " .. table.concat(missing, ", "))
  local costText = data.cost and string.format(L["RCARD_COST"], Money(data.cost)) or L["RCARD_COST_UNKNOWN"]
  local profitText
  if data.profit then
    profitText = string.format(L["RCARD_PROFIT"], (data.profit < 0 and "|cffff6060-" or "|cff40ff40")
      .. Money(math.abs(data.profit)) .. "|r")
  elseif data.output then
    profitText = "|cff9d9d9d" .. L["RCARD_NO_SALE"] .. "|r"
  end
  lines[#lines + 1] = costText .. (profitText and ("   " .. profitText) or "")
  local learn = data.learn
  if learn and learn.kind == "trainer" then
    for _, line in ipairs(learn.lines or { string.format(L["RCARD_LEARN_TRAINER"], learn.at or 1) }) do
      lines[#lines + 1] = "|cffff8040" .. line .. "|r"
    end
  elseif learn and learn.kind == "pattern" then
    lines[#lines + 1] = "|cffff8040" .. string.format(L["RCARD_LEARN_PATTERN"], learn.vendor, Money(learn.price or 0))
      .. "|r"
  elseif learn then
    lines[#lines + 1] = "|cffff8040" .. L["RCARD_LEARN_ITEM"] .. "|r"
  elseif not data.learned then
    lines[#lines + 1] = "|cffff8040" .. L["RCARD_NOT_KNOWN"] .. "|r"
  end
  return lines
end

function Card.Picked()
  return picked
end

---------------------------------------------------------------- the frame

local function Skill()
  local open = ns.Crafting.OpenProfession()
  return open and (open.skill or 1) or 1
end

-- Builds the card on the Level route page of the craft window, on top. Returns the frame.
function Card.Build(parent, width)
  width = width or 316
  card = CreateFrame("Frame", nil, parent)
  card:SetSize(width, 40)
  W.Skin(card, W.COLORS.raised, W.COLORS.border, true)
  card.Icon = card:CreateTexture(nil, "ARTWORK")
  card.Icon:SetSize(22, 22)
  card.Icon:SetPoint("TOPLEFT", 8, -8)
  card.Name = W.ItemText(card, "GameFontNormal")
  card.Name:SetPoint("LEFT", card.Icon, "RIGHT", 6, 0)
  card.Name:SetPoint("RIGHT", card, "RIGHT", -64, 0)
  card.Name:SetJustifyH("LEFT")
  card.Name:SetWordWrap(false)
  card.Add = W.Button(card, L["RCARD_ADD"], 56, 20, function()
    local data = card.data
    if data and ns.CraftPanel.AddToQueue then
      ns.CraftPanel.AddToQueue({ id = data.recipeID, name = data.name, output = data.output, yield = data.yield,
        reagents = data.reagents })
    end
  end)
  card.Add:SetPoint("TOPRIGHT", -6, -8)
  W.Tooltip(card.Add, L["CRAFTP_ADD_QUEUE"], L["CRAFTP_ADD_QUEUE_TIP"])
  card.Text = W.Text(card, "GameFontHighlightSmall")
  card.Text:SetPoint("TOPLEFT", card.Icon, "BOTTOMLEFT", 0, -6)
  card.Text:SetWidth(width - 16)
  card.Text:SetJustifyH("LEFT")
  card.Text:SetWordWrap(true)
  if card.Text.SetSpacing then
    card.Text:SetSpacing(3)
  end
  card:Hide()
  return card
end

-- Shows the picked recipe (or hides the card when there is none). Returns true when shown.
function Card.Refresh()
  if not card then
    return false
  end
  local data = ns.Features.IsOn("recipeCard") and picked and Card.Data(picked, Skill()) or nil
  card.data = data
  if not data then
    card:Hide()
    return false
  end
  local basics = data.output and ns.Compat.GetItemBasics(data.output)
  local icon = basics and basics.icon
  if not icon and C_Spell and C_Spell.GetSpellTexture then
    icon = Plain(C_Spell.GetSpellTexture(data.recipeID))
  end
  card.Icon:SetTexture(icon or 134400)
  card.Name:SetText(data.name or "?")
  card.Text:SetText(table.concat(Card.Lines(data), "\n"))
  card:SetHeight(8 + 22 + 6 + math.ceil(card.Text:GetStringHeight() or 48) + 10)
  card:Show()
  return true
end

-- After the click, never inside it (the route behind the panel is long work).
ns.Events.On("CraftRecipePicked", function(recipeID)
  picked = recipeID
  local soon = ns.CraftPanel.RefreshSoon or ns.CraftPanel.Refresh
  if soon then
    soon()
  end
end)
local function Forget()
  picked = nil
end
ns.Events.OnGame("TRADE_SKILL_CLOSE", Forget)
ns.Events.OnGame("CRAFT_CLOSE", Forget)
