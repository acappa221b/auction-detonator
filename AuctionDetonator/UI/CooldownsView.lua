-- Auction Detonator: the Cooldowns view of the Professions tab. Every profession cooldown of the
-- account (Mooncloth, transmutes...): which character, which recipe, ready now or in how long,
-- and when. The addon learns them when you open a profession window on each character; it never
-- guesses one. On top: how many are ready, how many cool down, and on how many characters.
-- Each row says what one craft is worth (after the cut; "?" without a price). A ready cooldown of
-- this character has a Craft button while its profession window is open (one craft per click, as
-- the Goblin Workshop crafts); with the window closed the row says to open it.
local _, ns = ...

local View = {}
ns.CooldownsView = View

local L = ns.L
local W = ns.Widgets

local panel

function View.Refresh()
  if not panel then
    return
  end
  local C = W.COLORS
  local Look = ns.ProfessionsTab.Look
  local list = ns.Cooldowns.All()
  panel.List:SetData(list, true)
  panel.Empty:SetShown(#list == 0)
  local ready, chars, seen = 0, 0, {}
  for _, row in ipairs(list) do
    if row.ready then
      ready = ready + 1
    end
    if not seen[row.record] then
      seen[row.record] = true
      chars = chars + 1
    end
  end
  panel.Summary:SetText(string.format(L["CD_SUMMARY"], ready, #list))
  -- Only what the addon has read: nothing known yet is a dash, not a 0.
  if #list == 0 then
    panel.Ready:SetValue(Look.Dash())
    panel.Cooling:SetValue(Look.Dash())
    panel.Chars:SetValue(Look.Dash())
  else
    panel.Ready:SetValue(tostring(ready), ready > 0 and C.profit or nil)
    panel.Cooling:SetValue(tostring(#list - ready), #list - ready > 0 and C.warning or nil)
    panel.Chars:SetValue(tostring(chars))
  end
end

function View.Create(parent)
  panel = CreateFrame("Frame", nil, parent)
  local C = W.COLORS
  local Look = ns.ProfessionsTab.Look

  -- The numbers: ready now, cooling down, characters with a known cooldown.
  panel.Ready = W.KPI(panel, L["CD_KPI_READY"], 190, 56)
  panel.Ready:SetPoint("TOPLEFT", 0, 0)
  panel.Cooling = W.KPI(panel, L["CD_KPI_COOLING"], 190, 56)
  panel.Cooling:SetPoint("LEFT", panel.Ready, "RIGHT", 8, 0)
  panel.Chars = W.KPI(panel, L["CD_KPI_CHARS"], 190, 56)
  panel.Chars:SetPoint("LEFT", panel.Cooling, "RIGHT", 8, 0)
  panel.Chars:EnableMouse(true)
  W.Tooltip(panel.Chars, L["CD_KPI_CHARS"], L["CD_KPI_CHARS_TIP"])
  -- The time left again (a cooldown read an hour ago is an hour shorter now).
  panel.Refresh = W.Button(panel, L["BIDS_REFRESH"], 110, 26, View.Refresh)
  panel.Refresh:SetPoint("RIGHT", panel, "TOPRIGHT", 0, -28)
  W.Tooltip(panel.Refresh, L["BIDS_REFRESH"], L["CD_REFRESH_TIP"])

  local inset = Look.Panel(panel, L["CD_TITLE"], "")
  inset:SetPoint("TOPLEFT", 0, -64)
  inset:SetPoint("BOTTOMRIGHT", 0, 0)
  panel.Summary = inset.Note
  local COL = { profession = 150, recipe = 270, value = 450, status = 550, at = 640 }
  local header = Look.Header(inset, -40)
  for _, col in ipairs({ { L["CD_COL_CHAR"], 0 }, { L["CD_COL_PROFESSION"], COL.profession },
    { L["CD_COL_RECIPE"], COL.recipe }, { L["CD_COL_VALUE"], COL.value }, { L["CD_COL_STATUS"], COL.status },
    { L["CD_COL_READY_AT"], COL.at } }) do
    W.Caption(header, col[1]):SetPoint("LEFT", col[2], 0)
  end
  panel.List = W.ScrollList(inset, 26, 14, function(row)
    row.Char = W.Text(row, "GameFontHighlight")
    row.Char:SetPoint("LEFT", 0, 0)
    row.Char:SetWidth(COL.profession - 10)
    row.Char:SetJustifyH("LEFT")
    row.Char:SetWordWrap(false)
    row.Profession = W.Text(row, "GameFontHighlightSmall")
    row.Profession:SetPoint("LEFT", COL.profession, 0)
    row.Profession:SetWidth(COL.recipe - COL.profession - 10)
    row.Profession:SetJustifyH("LEFT")
    row.Profession:SetWordWrap(false)
    row.Profession:SetTextColor(C.muted[1], C.muted[2], C.muted[3])
    row.Recipe = W.Text(row, "GameFontHighlight")
    row.Recipe:SetPoint("LEFT", COL.recipe, 0)
    row.Recipe:SetWidth(COL.value - COL.recipe - 10)
    row.Recipe:SetJustifyH("LEFT")
    row.Recipe:SetWordWrap(false)
    row.Value = W.Text(row, "GameFontHighlightSmall")
    row.Value:SetPoint("LEFT", COL.value, 0)
    row.Value:SetWidth(COL.status - COL.value - 10)
    row.Value:SetJustifyH("LEFT")
    row.Value:SetWordWrap(false)
    -- Ready (green) or "in 3h 20m" (amber): a chip with the words.
    row.Status = W.Chip(row, "", "ok", 18)
    row.Status:SetPoint("LEFT", COL.status, 0)
    row.At = W.Text(row, "GameFontHighlightSmall")
    row.At:SetPoint("LEFT", COL.at, 0)
    -- A ready cooldown of yours: Craft (its window open) or the words to open it.
    row.Craft = W.Button(row, L["CD_CRAFT"], 80, 20, function(self)
      local data = self:GetParent().data
      if data then
        ns.Cooldowns.CraftOne(data)
      end
    end)
    row.Craft.style = "primary"
    row.Craft:SetPoint("RIGHT", -4, 0)
    W.Tooltip(row.Craft, L["CD_CRAFT"], L["CD_CRAFT_TIP"])
    row.Open = W.Text(row, "GameFontHighlightSmall", nil, "RIGHT")
    row.Open:SetPoint("RIGHT", -4, 0)
    row.Open:SetWidth(110)
    row.Open:SetWordWrap(false)
    row.Open:SetTextColor(C.muted[1], C.muted[2], C.muted[3])
  end, function(row, data)
    row.Char:SetText(ns.Account.ClassColor(data.record) .. (data.record.name or "?") .. "|r")
    row.Profession:SetText(data.profession or "")
    row.Recipe:SetText(data.name or "?")
    local value = ns.Cooldowns.Value(data.recipeID, data.record)
    row.Value:SetText(value and Look.Gain(value) or Look.Color(C.muted, "?"))
    local action = ns.Cooldowns.Action(data)
    row.Craft:SetShown(action == "craft")
    row.Open:SetShown(action == "open")
    row.Open:SetText(action == "open" and string.format(L["CD_OPEN"], data.profession or "?") or "")
    if data.ready then
      row.Status:Set(L["CD_READY"], "ok")
      row.At:SetText(Look.Dash())
    else
      row.Status:Set(string.format(L["CD_IN"], ns.Cooldowns.LeftText(data.left)), "warn")
      row.At:SetText(date("%a %H:%M", data.readyAt))
    end
  end)
  panel.List:SetPoint("TOPLEFT", inset, "TOPLEFT", 8, -64)
  panel.List:SetPoint("BOTTOMRIGHT", inset, "BOTTOMRIGHT", -6, 8)
  panel.List:SetScript("OnSizeChanged", function(list)
    list:FitRows()
  end)
  -- Nothing known yet: how the addon learns them (it never guesses one).
  panel.Empty = W.EmptyState(inset, 420)
  panel.Empty:SetPoint("CENTER", inset, "CENTER", 0, -10)
  panel.Empty:Set(L["CD_EMPTY_TITLE"], L["CD_EMPTY"] .. "\n" .. L["CD_HINT"])
  panel.Empty:Hide()
  panel:SetScript("OnShow", View.Refresh)
  return panel
end

local function RefreshShown()
  if panel and panel:IsVisible() then
    View.Refresh()
  end
end
ns.Events.On("CooldownsChanged", RefreshShown)
-- A profession window opened or closed: the Craft buttons follow.
ns.Events.OnGame("TRADE_SKILL_SHOW", RefreshShown)
ns.Events.OnGame("TRADE_SKILL_CLOSE", RefreshShown)