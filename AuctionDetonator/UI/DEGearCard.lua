-- AuctionDetonator: the "Gear to disenchant" card of the Professions screen (Level up). Leveling
-- Enchanting eats dust and essences: green gear on sale can give them cheaper than buying them. For
-- the cart line you click (a dust, an essence, a shard), the card shows the gear of the last scan
-- your skill can disenchant that gives it for less, and what one unit costs that way
-- (Data/Disenchant.lua, Dis.GearFor). A click opens the item's page in Buy: you buy it yourself.
local _, ns = ...

local Card = {}
ns.DEGearCard = Card

local L = ns.L
local W = ns.Widgets

Card.ROWS = 3

local function OpenItem(itemID)
  if not (ns.Tabs and ns.BuyHub and ns.BuyTab and ns.BuyTab.OpenItem) then
    return
  end
  ns.Tabs.Show("buy")
  ns.BuyHub.ShowView("search")
  ns.BuyTab.OpenItem(ns.Compat.MakeItemKey(itemID), itemID, "search")
end

local function Row(card, i)
  local C = W.COLORS
  local row = CreateFrame("Button", nil, card)
  row:SetHeight(20)
  row:SetPoint("TOPLEFT", 10, -30 - (i - 1) * 22)
  row:SetPoint("RIGHT", -10, 0)
  local hover = row:CreateTexture(nil, "HIGHLIGHT")
  hover:SetAllPoints()
  hover:SetColorTexture(C.rowHover[1], C.rowHover[2], C.rowHover[3], C.rowHover[4])
  row.Icon = row:CreateTexture(nil, "ARTWORK")
  row.Icon:SetSize(18, 18)
  row.Icon:SetPoint("LEFT", 0, 0)
  row.Each = W.Text(row, "GameFontHighlightSmall", "", "RIGHT")
  row.Each:SetPoint("RIGHT", 0, 0)
  row.Each:SetTextColor(C.profit[1], C.profit[2], C.profit[3])
  row.Name = W.ItemText(row, "GameFontHighlightSmall")
  row.Name:SetPoint("LEFT", row.Icon, "RIGHT", 6, 0)
  row.Name:SetPoint("RIGHT", row.Each, "LEFT", -6, 0)
  row.Name:SetJustifyH("LEFT")
  row.Name:SetWordWrap(false)
  row:SetScript("OnClick", function(self)
    if self.data then
      OpenItem(self.data.itemID)
    end
  end)
  row:SetScript("OnEnter", function(self)
    local g = self.data
    if not g then
      return
    end
    GameTooltip:SetOwner(self, "ANCHOR_LEFT")
    W.SetItemTooltip(GameTooltip, g.itemID)
    GameTooltip:AddLine(" ")
    GameTooltip:AddLine(string.format(L["DEGEAR_ROW_TIP"], ns.Util.FormatMoney(g.price), g.units,
      card.materialName or "?", ns.Util.FormatMoney(g.perUnit)), 1, 1, 1, true)
    GameTooltip:Show()
  end)
  row:SetScript("OnLeave", function()
    GameTooltip:Hide()
  end)
  row:Hide()
  return row
end

-- The card, filling parent (the slot the Level up view keeps for it).
function Card.Create(parent)
  local C = W.COLORS
  local card = CreateFrame("Frame", nil, parent)
  card:SetAllPoints()
  W.Skin(card, C.raised, C.border, true)
  card.Title = W.Caption(card, L["DEGEAR_TITLE"])
  card.Title:SetPoint("TOPLEFT", 10, -9)
  card.Note = W.Text(card, "GameFontHighlightSmall", "", "RIGHT")
  card.Note:SetPoint("TOPRIGHT", -10, -8)
  card.Note:SetPoint("LEFT", card.Title, "RIGHT", 8, 0)
  card.Note:SetWordWrap(false)
  card.Note:SetTextColor(C.muted[1], C.muted[2], C.muted[3])
  card.Empty = W.Text(card, "GameFontHighlightSmall", "")
  card.Empty:SetPoint("TOPLEFT", 10, -30)
  card.Empty:SetPoint("RIGHT", -10, 0)
  card.Empty:SetJustifyH("LEFT")
  card.Empty:SetWordWrap(true)
  card.Empty:SetTextColor(C.muted[1], C.muted[2], C.muted[3])
  card.rows = {}
  for i = 1, Card.ROWS do
    card.rows[i] = Row(card, i)
  end
  local hover = CreateFrame("Frame", nil, card)
  hover:SetAllPoints(card.Title)
  hover:EnableMouse(true)
  W.Tooltip(hover, L["DEGEAR_TITLE"], L["DEGEAR_TIP"])
  Card.frame = card
  return card
end

-- What the card shows for a cart line (nil: none clicked) at this Enchanting skill. Not an
-- Enchanting material: it says to click one.
function Card.Update(card, line, skill)
  if not card then
    return
  end
  for _, row in ipairs(card.rows) do
    row:Hide()
    row.data = nil
  end
  local itemID = line and line.itemID
  if not (itemID and ns.Disenchant and ns.Disenchant.IsMaterial(itemID)) then
    card.materialName = nil
    card.Note:SetText("")
    card.Empty:SetText(L["DEGEAR_PICK"])
    card.Empty:Show()
    return
  end
  card.materialName = ns.Search.NameOf(itemID) or ("item:" .. itemID)
  card.Note:SetText(card.materialName)
  local gear = ns.Disenchant.GearFor(itemID, skill, Card.ROWS, line.unit)
  card.Empty:SetShown(#gear == 0)
  card.Empty:SetText(#gear == 0 and L["DEGEAR_NONE"] or "")
  for i, g in ipairs(gear) do
    local row = card.rows[i]
    local look = ns.Compat.GetItemBasics(g.itemID)
    row.Icon:SetTexture((look and look.icon) or ns.Compat.ItemIcon(g.itemID) or 134400)
    row.Name:SetText((look and look.name) or ns.Search.NameOf(g.itemID) or ("item:" .. g.itemID))
    row.Name:SetTextColor(W.QualityColor(look and look.quality))
    row.Each:SetText(string.format(L["DEGEAR_EACH"], ns.Util.FormatMoneyShort(g.perUnit)))
    row.data = g
    row:Show()
  end
end
