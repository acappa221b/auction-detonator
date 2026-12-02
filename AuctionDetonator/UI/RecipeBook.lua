-- Auction Detonator: the Recipes view of the Professions tab (the recipe book). Every recipe of the
-- picked profession: the game's own table (Data/SkillRanges.lua, the one of this game) and the ones a
-- profession window of the account showed. Each row: icon, name, the skill it asks (in the color of
-- now, red while the skill is under it), where it is learned (a trainer at a skill, with the cost a
-- trainer showed; a pattern a vendor sells, with a map pin on click; an item no vendor we know sells,
-- a drop or a quest; else "source not known yet": never a guess), who of the account knows it, and a
-- favorite star (saved for the whole account, every character sees it).
-- Filters: All, Known, Missing (not known, and the skill allows it now or a trainer or a vendor teaches
-- it), Favorites, Guild (what guild members answered, the last 7 days). The search box finds a recipe
-- by its name or by the name of a material.
-- A click shows the recipe card (UI/RecipeCard.lua) on the right, with "+ Queue" and "Ask my guild"
-- (Social/Sync.lua: one question on the guild addon channel, only on that click; the answers show on
-- the card with how old they are). Feature Toggle guildCrafters turns the asking and the answering off.
-- Speed: the game table (about 2,500 recipes) is indexed by skill line once; a profession's rows are
-- built when the view shows or the profession changes; the filters and the search only walk them.
local _, ns = ...

local Book = {}
ns.RecipeBook = Book

local L = ns.L
local W = ns.Widgets
local F = ns.Util.FormatMoney

local SOURCE_TRAINER, SOURCE_AUTO, SOURCE_ITEM = 0, 1, 2
local COLOR_HEX = { orange = "ff8040", yellow = "ffff00", green = "40bf40", grey = "9d9d9d" }
Book.FILTERS = { "all", "known", "missing", "favorites", "guild" }

local panel
local state = { profession = nil, rows = {}, filter = "all", search = "", selected = nil }

local function SetStatus(text, r, g, b)
  if panel then
    panel.Status:SetText(text or "")
    panel.Status:SetTextColor(r or 1, g or 0.82, b or 0)
  end
end

---------------------------------------------------------------- favorites (the whole account)

-- AUCTIONDETONATOR_ACCOUNT.recipeFavorites[recipeID] = true: the same stars on every character.
local function Favorites()
  local store = ns.Account.Store()
  store.recipeFavorites = type(store.recipeFavorites) == "table" and store.recipeFavorites or {}
  return store.recipeFavorites
end

function Book.IsFavorite(recipeID)
  return Favorites()[recipeID] == true
end

-- Puts the star on a recipe, or takes it off. Returns true when the recipe is a favorite now.
function Book.ToggleFavorite(recipeID)
  local favorites = Favorites()
  favorites[recipeID] = (not favorites[recipeID]) or nil
  local on = favorites[recipeID] == true
  for _, row in ipairs(state.rows) do
    if row.id == recipeID then
      row.favorite = on
    end
  end
  return on
end

---------------------------------------------------------------- the game table, by skill line

-- skillLine -> { recipeID, ... }: the game table indexed once (Crafting.GameIndex, the same pass that
-- indexes the materials for the tooltip's "Used in").
local function LineIndex()
  return (ns.Crafting.GameIndex())
end

-- How many times the index was built (the tests: once).
function Book.IndexBuilds()
  return ns.Crafting.GameIndexBuilds()
end

---------------------------------------------------------------- one recipe

-- Where a recipe is learned, from the game's own table (source 0 trainer, 1 with the profession, 2 an
-- item) and the vendors we know: { kind = "trainer", at, cost } | { kind = "auto" } |
-- { kind = "pattern", itemID, shop, price } | { kind = "item", itemID } | { kind = "unknown" }.
function Book.Source(recipeID, yellow)
  local row = ns.SkillRanges and ns.SkillRanges.recipes[recipeID]
  local source = row and row[7]
  if source == SOURCE_TRAINER then
    return { kind = "trainer", at = ns.Leveling.LearnLevel(recipeID, yellow or row[2]),
      cost = ns.Leveling.TrainerCost(recipeID) }
  elseif source == SOURCE_AUTO then
    return { kind = "auto" }
  elseif source == SOURCE_ITEM then
    local best = row[9] and ns.Vendors and ns.Vendors.ShopsFor(row[9])[1]
    if best and best.shop then
      return { kind = "pattern", itemID = row[9], shop = best.shop, price = best.price }
    end
    return { kind = "item", itemID = row[9] }
  end
  return { kind = "unknown" }
end

-- The Source column: "Trainer at 50, 45s", "Pattern: Xizk Goodstitch, 50s", "Taught by an item (a
-- drop or a quest)", "Source not known yet".
function Book.SourceText(row)
  local source = row.source or {}
  if source.kind == "trainer" then
    local text = string.format(L["RBOOK_SRC_TRAINER"], source.at or row.need or 1)
    return source.cost and (text .. ", " .. F(source.cost)) or text
  elseif source.kind == "auto" then
    return L["RBOOK_SRC_AUTO"]
  elseif source.kind == "pattern" then
    return string.format(L["RBOOK_SRC_PATTERN"], source.shop.name or "?", F(source.price or 0))
  elseif source.kind == "item" then
    return L["RBOOK_SRC_ITEM"]
  end
  return L["RBOOK_SRC_UNKNOWN"]
end

-- What the search looks in: the recipe's name and its materials' names, in lower case. partial: a
-- material's name had not come from the game yet (asked again when you search).
local function SearchText(name, reagents)
  local parts, partial = { string.lower(name or "") }, false
  for _, reagent in ipairs(reagents or {}) do
    local reagentName = ns.Search.NameOf(reagent[1])
    if reagentName then
      parts[#parts + 1] = string.lower(reagentName)
    else
      partial = true
    end
  end
  return table.concat(parts, "\n"), partial
end

-- Every recipe of a profession ({ name, id = skill line, child, rank }), the lowest skill first:
-- { id, name, output, reagents, yield, yellow, grey, need (the skill it asks), color (at your skill),
--   source = Book.Source, known (this character), who = { names }, whoText, favorite, find }
function Book.Rows(profession)
  local rows = {}
  if not (profession and profession.name) then
    return rows
  end
  local me = ns.Account.Me()
  local myKey = me.key
  local records = ns.Account.All()
  local line = ns.Leveling.LineOf(profession.id, profession.child)
  local ids, seen, shown = {}, {}, {}
  for _, recipeID in ipairs(line and LineIndex()[line] or {}) do
    ids[#ids + 1] = recipeID
    seen[recipeID] = true
  end
  -- What a profession window of the account showed (the game table can miss a newer recipe); yours
  -- first, for its materials and levels.
  for _, record in ipairs(records) do
    for recipeID, recipe in pairs(record.recipes or {}) do
      -- Of this profession by its own skill line (Crafting.IsOf): WoW: Forever lists every
      -- profession's recipes in any profession window, and older saves gave them its name.
      if ns.Crafting.IsOf(recipeID, recipe, profession.name, profession.id, profession.child) then
        if record.key == myKey or not shown[recipeID] then
          shown[recipeID] = recipe
        end
        if not seen[recipeID] then
          seen[recipeID] = true
          ids[#ids + 1] = recipeID
        end
      end
    end
  end
  local skill = profession.rank or 1
  local favorites = Favorites()
  local myRecipes = me.recipes or {}
  for _, recipeID in ipairs(ids) do
    local window = shown[recipeID]
    local recipe = (window and window.r and #window.r > 0) and window or ns.Crafting.GameRecipe(recipeID) or window or {}
    local yellow, _, grey = ns.Leveling.Thresholds(window or recipe, recipeID)
    local source = Book.Source(recipeID, yellow)
    local need
    if source.kind == "trainer" then
      need = source.at
    elseif source.kind == "auto" then
      need = 1
    elseif yellow then
      need = ns.Leveling.LearnLevel(recipeID, yellow)
    end
    local mine = myRecipes[recipeID]
    local known = (mine ~= nil and mine.learned ~= false) or ns.Crafting.Knows(recipeID)
    local name = (window and window.n) or ns.Leveling.RecipeName(recipeID)
    -- Who knows it: you first, then each alt whose window showed it learned.
    local who, colored = {}, {}
    if known then
      who[1], colored[1] = me.name or "?", ns.Account.ClassColor(me) .. (me.name or "?") .. "|r"
    end
    for _, record in ipairs(records) do
      local theirs = record.key ~= myKey and record.recipes and record.recipes[recipeID]
      if theirs and theirs.learned ~= false then
        who[#who + 1] = record.name or "?"
        colored[#colored + 1] = ns.Account.ClassColor(record) .. (record.name or "?") .. "|r"
      end
    end
    local color = ns.Leveling.ColorAt(window or recipe, recipeID, skill) or (yellow and "grey") or nil
    local find, partial = SearchText(name, recipe.r)
    rows[#rows + 1] = { id = recipeID, name = name, output = recipe.o, reagents = recipe.r, yield = recipe.qn or 1,
      yellow = yellow, grey = grey, need = need, color = color, source = source, known = known == true, who = who,
      whoText = table.concat(colored, ", "), favorite = favorites[recipeID] == true, find = find, partial = partial }
  end
  table.sort(rows, function(a, b)
    if (a.need or math.huge) ~= (b.need or math.huge) then
      return (a.need or math.huge) < (b.need or math.huge)
    end
    if a.name ~= b.name then
      return (a.name or "") < (b.name or "")
    end
    return a.id < b.id
  end)
  return rows
end

---------------------------------------------------------------- the guild's answers

-- The names guild members gave for a recipe, the newest answer first: "Bob, Bobalt, Carl".
local function GuildNames(recipeID)
  local names, seen = {}, {}
  for _, answer in ipairs(ns.Sync.Crafters(recipeID)) do
    for _, name in ipairs(answer.names) do
      if not seen[name] then
        seen[name] = true
        names[#names + 1] = name
      end
    end
  end
  return table.concat(names, ", ")
end

-- The card's guild line: each answer with who sent it and how old it is,
-- "Bob, Bobalt (from Bob, 2 h ago); Carl (from Carl, 1 d ago)".
local function GuildText(recipeID)
  local parts, now = {}, time()
  for _, answer in ipairs(ns.Sync.Crafters(recipeID, now)) do
    parts[#parts + 1] = table.concat(answer.names, ", ") .. " ("
      .. string.format(L["RBOOK_GUILD_FROM"], answer.from or "?", ns.Util.FormatAge(now - answer.at)) .. ")"
  end
  return parts[1] and table.concat(parts, "; ") or nil
end

---------------------------------------------------------------- filters and search (on the built rows)

local function Matches(row, query)
  if query == "" then
    return true
  end
  if row.partial then
    row.find, row.partial = SearchText(row.name, row.reagents) -- only rows whose materials had no name
  end
  return string.find(row.find or "", query, 1, true) ~= nil
end

-- The rows a filter keeps ("all", "known", "missing", "favorites", "guild") that match the search (a
-- recipe's name or a material's). Missing: not known, and the skill allows it now, or a trainer or a
-- vendor teaches it (you can go and get it). Guild: a guild member answered who makes it.
function Book.Filter(rows, filter, search, skill)
  local query = string.lower(search or ""):gsub("^%s+", ""):gsub("%s+$", "")
  skill = skill or 1
  local out = {}
  local guild = filter == "guild" and ns.Sync.CraftersKnown() or nil
  for _, row in ipairs(rows) do
    local keep
    if filter == "known" then
      keep = row.known
    elseif filter == "missing" then
      local kind = row.source and row.source.kind
      keep = not row.known and ((row.need ~= nil and row.need <= skill) or kind == "trainer" or kind == "pattern")
    elseif filter == "favorites" then
      keep = row.favorite
    elseif guild then
      keep = guild[row.id] == true
    else
      keep = true
    end
    if keep and Matches(row, query) then
      out[#out + 1] = row
    end
  end
  return out
end

---------------------------------------------------------------- the screen

local function Skill()
  return state.profession and state.profession.rank or 1
end

local function Icon(row)
  local basics = row.output and ns.Compat.GetItemBasics(row.output)
  local icon = basics and basics.icon or (row.output and ns.Compat.ItemIcon(row.output))
  if not icon and C_Spell and C_Spell.GetSpellTexture then
    icon = ns.Compat.Plain(C_Spell.GetSpellTexture(row.id))
  end
  return icon or 134400
end

-- The skill a recipe asks, in its color at your skill; red (and the words in the tooltip) while your
-- skill is under it.
local function SkillText(row)
  if not row.need then
    return ns.ProfessionsTab.Look.Dash()
  end
  if Skill() < row.need then
    return W.Hex(W.COLORS.negative) .. row.need .. "|r"
  end
  return "|cff" .. (COLOR_HEX[row.color] or "ffffff") .. row.need .. "|r"
end

local function StarText(on)
  return on and "|cffffd100*|r" or "|cff6f6f6f*|r"
end

-- The recipe card on the right: the same lines as the card next to the profession window, where to
-- learn it and who knows it.
local function ShowDetail(row)
  local d = panel.Detail
  state.selected = row
  d.Body:SetShown(row ~= nil)
  d.Hint:SetShown(row == nil)
  if not row then
    d.data = nil
    return
  end
  local C = W.COLORS
  d.data = { recipeID = row.id, name = row.name, output = row.output, yield = row.yield, reagents = row.reagents }
  d.Icon:SetTexture(Icon(row))
  d.Name:SetText(row.name or "?")
  d.Star:SetText(StarText(row.favorite))
  local card = ns.RecipeCard.Data(row.id, Skill())
  local lines = card and ns.RecipeCard.Lines(card) or { W.Hex(C.muted) .. L["RBOOK_NO_DETAIL"] .. "|r" }
  if row.need and Skill() < row.need then
    table.insert(lines, 1, W.Hex(C.negative) .. string.format(L["RBOOK_NEED_SKILL"], row.need, Skill()) .. "|r")
  end
  if not (card and card.learn) then
    lines[#lines + 1] = L["RBOOK_COL_SOURCE"] .. ": " .. Book.SourceText(row)
  elseif row.source.kind == "trainer" and row.source.cost then
    lines[#lines + 1] = Book.SourceText(row) -- the cost a trainer showed (the card says only the skill)
  end
  lines[#lines + 1] = string.format(L["RBOOK_KNOWN_BY"],
    row.whoText ~= "" and row.whoText or (W.Hex(C.muted) .. L["RBOOK_NOBODY"] .. "|r"))
  local guildOn = ns.Sync.CraftersOn()
  if guildOn then
    lines[#lines + 1] = string.format(L["RBOOK_GUILD_LINE"],
      GuildText(row.id) or (W.Hex(C.muted) .. L["RBOOK_GUILD_NONE"] .. "|r"))
  end
  d.Guild:SetShown(guildOn)
  d.Text:SetText(table.concat(lines, "\n"))
  d.Add:SetEnabled(row.reagents ~= nil and #row.reagents > 0)
  d.Map:SetShown(row.source.kind == "pattern")
end

local function Apply()
  if not panel then
    return
  end
  local shown = Book.Filter(state.rows, state.filter, state.search, Skill())
  panel.List:SetData(shown, true)
  panel.Main.Note:SetText(string.format(L[#shown == 1 and "RBOOK_COUNT_ONE" or "RBOOK_COUNT"], #shown))
  local none = #shown == 0
  panel.Empty:SetShown(none)
  if none then
    if not state.profession then
      panel.Empty:Set(L["PROF_EMPTY_PICK"], L["PROF_PICK"])
    elseif state.filter == "guild" then
      panel.Empty:Set(L["RBOOK_EMPTY_TITLE"], L["RBOOK_GUILD_EMPTY"])
    else
      panel.Empty:Set(L["RBOOK_EMPTY_TITLE"], L["RBOOK_EMPTY"])
    end
  end
  local keep
  for _, row in ipairs(shown) do
    if state.selected and row.id == state.selected.id then
      keep = row
    end
  end
  ShowDetail(keep or shown[1])
  panel.List:Refresh()
end

-- The rows again (the view shows, another profession, a window read): the filters only walk them.
function Book.Refresh(profession)
  state.profession = profession or state.profession
  if not panel then
    return
  end
  state.rows = Book.Rows(state.profession)
  Apply()
end

function Book.SetFilter(filter)
  state.filter = "all"
  for _, known in ipairs(Book.FILTERS) do
    if known == filter then
      state.filter = filter
    end
  end
  if panel then
    panel.Filter:SetValue(state.filter)
    Apply()
  end
end

function Book.SetSearch(text)
  state.search = text or ""
  if panel and (panel.Search:GetText() or "") ~= state.search then
    panel.Search:SetText(state.search)
  end
  Apply()
end

-- A click on a recipe: its card on the right; a pattern also puts its vendor on the map.
function Book.Select(row)
  if not panel then
    return
  end
  ShowDetail(row)
  panel.List:Refresh()
  local shop = row and row.source and row.source.kind == "pattern" and row.source.shop
  if shop and ns.Vendors.PinOnMap(shop) then
    SetStatus(string.format(L["OPP_PINNED"], shop.name or "?", ns.Vendors.PlaceName(shop)), 0.2, 1, 0.2)
  elseif shop then
    SetStatus(string.format(L["OPP_GO_TO"], shop.name or "?", ns.Vendors.PlaceName(shop)))
  else
    SetStatus("")
  end
end

-- "Ask my guild" (a click): one question about the picked recipe; the answers show on its card.
local function AskGuild()
  local row = state.selected
  if not row then
    return
  end
  local ok, why, left = ns.Sync.AskCrafters(row.id)
  if ok then
    SetStatus(string.format(L["RBOOK_GUILD_ASKED"], row.name or "?"), 0.3, 1, 0.3)
  elseif why == "wait" or why == "busy" then
    SetStatus(string.format(L["RBOOK_GUILD_WAIT"], left or ns.Sync.ASK_INTERVAL))
  elseif why == "guild" then
    SetStatus(L["RBOOK_GUILD_NO_GUILD"], 1, 0.5, 0.3)
  elseif why == "off" then
    SetStatus(string.format(L["FEAT_OFF"], L["FEAT_GUILDCRAFTERS"]), 1, 0.5, 0.3)
  end
end
Book.AskGuild = AskGuild

local function Star(row)
  if not row then
    return
  end
  Book.ToggleFavorite(row.id)
  if state.filter == "favorites" then
    Apply()
  else
    panel.List:Refresh()
    if state.selected and state.selected.id == row.id then
      panel.Detail.Star:SetText(StarText(row.favorite))
    end
  end
end

-- The search box has the cursor: Enter is the box's own.
function Book.IsTyping()
  local box = panel and panel.Search
  return box ~= nil and box.HasFocus ~= nil and box:HasFocus() == true
end

local function RowTooltip(owner, row)
  GameTooltip:SetOwner(owner, "ANCHOR_RIGHT")
  if row.output then
    GameTooltip:SetItemByID(row.output)
  elseif GameTooltip.SetSpellByID then
    GameTooltip:SetSpellByID(row.id)
  end
  local muted = W.COLORS.muted
  GameTooltip:AddLine(Book.SourceText(row), muted[1], muted[2], muted[3])
  if row.need and Skill() < row.need then
    GameTooltip:AddLine(string.format(L["RBOOK_NEED_SKILL"], row.need, Skill()), 1, 0.4, 0.4)
  end
  local guild = ns.Sync.CraftersOn() and GuildText(row.id)
  if guild then
    GameTooltip:AddLine(string.format(L["RBOOK_GUILD_LINE"], guild), 1, 1, 1, true)
  end
  GameTooltip:Show()
end

-- The list: filters and search on top, the columns, the rows.
local function BuildList(main, Look)
  local C = W.COLORS
  local filters = {
    { value = "all", label = L["RBOOK_FILTER_ALL"] },
    { value = "known", label = L["RBOOK_FILTER_KNOWN"], tip = L["RBOOK_FILTER_KNOWN_TIP"] },
    { value = "missing", label = L["RBOOK_FILTER_MISSING"], tip = L["RBOOK_FILTER_MISSING_TIP"] },
    { value = "favorites", label = L["RBOOK_FILTER_FAVORITES"], tip = L["RBOOK_FILTER_FAVORITES_TIP"] },
  }
  if ns.Sync.CraftersOn() then
    filters[#filters + 1] = { value = "guild", label = L["RBOOK_FILTER_GUILD"], tip = L["RBOOK_FILTER_GUILD_TIP"] }
  end
  panel.Filter = W.Segmented(main, 70, filters, Book.SetFilter, true)
  panel.Filter:SetPoint("TOPLEFT", 12, -36)
  panel.Filter:SetValue(state.filter)
  local box = CreateFrame("EditBox", nil, main, "SearchBoxTemplate")
  box:SetHeight(24)
  box:SetPoint("LEFT", panel.Filter, "RIGHT", 16, 0)
  box:SetPoint("RIGHT", main, "RIGHT", -12, 0)
  box:SetAutoFocus(false)
  box:HookScript("OnTextChanged", function(self)
    local text = self:GetText() or ""
    if text ~= state.search then
      state.search = text
      Apply()
    end
  end)
  box:SetScript("OnEnterPressed", function(self)
    self:ClearFocus()
  end)
  W.Tooltip(box, L["SEARCH"], L["RBOOK_SEARCH_TIP"])
  panel.Search = box

  local header = Look.Header(main, -68)
  for _, title in ipairs({ L["PROFIT_COL_RECIPE"], L["RBOOK_COL_SKILL"], L["RBOOK_COL_SOURCE"], L["RBOOK_COL_WHO"] }) do
    W.Caption(header, title):SetPoint("LEFT", 0, 0)
  end
  panel.List = W.ScrollList(main, 24, 12, function(row)
    row.SetPicked = Look.Selection(row)
    row.Icon = row:CreateTexture(nil, "ARTWORK")
    row.Icon:SetSize(20, 20)
    row.Icon:SetPoint("LEFT", 2, 0)
    row.Name = W.ItemText(row, "GameFontHighlightSmall")
    row.Name:SetPoint("LEFT", row.Icon, "RIGHT", 6, 0)
    row.Name:SetWidth(150)
    row.Name:SetWordWrap(false)
    row.Skill = W.Text(row, "GameFontHighlightSmall")
    row.Skill:SetPoint("LEFT", 200, 0)
    row.Source = W.Text(row, "GameFontHighlightSmall")
    row.Source:SetPoint("LEFT", 250, 0)
    row.Source:SetWordWrap(false)
    row.Who = W.Text(row, "GameFontHighlightSmall")
    row.Who:SetPoint("LEFT", 400, 0)
    row.Who:SetWordWrap(false)
    -- The star: a favorite of the account (gold), or not (grey); the words in its tooltip.
    row.Star = W.Button(row, "*", 22, 20, function(self)
      Star(self:GetParent().data)
    end)
    row.Star:SetPoint("RIGHT", -2, 0)
    W.Tooltip(row.Star, L["SEARCH_FAVORITE"], L["RBOOK_FAV_TIP"])
    row:SetScript("OnClick", function(self)
      if self.data then
        Book.Select(self.data)
      end
    end)
    row:SetScript("OnEnter", function(self)
      if self.data then
        RowTooltip(self, self.data)
      end
    end)
    row:SetScript("OnLeave", function()
      GameTooltip:Hide()
    end)
  end, function(row, data)
    row.Icon:SetTexture(Icon(data))
    local basics = data.output and ns.Compat.GetItemBasics(data.output)
    row.Name:SetText(data.name or "?")
    row.Name:SetTextColor(W.QualityColor(basics and basics.quality))
    row.Skill:SetText(SkillText(data))
    local kind = data.source and data.source.kind
    local plain = kind == "unknown" or kind == "item"
    row.Source:SetText(plain and (W.Hex(C.muted) .. Book.SourceText(data) .. "|r") or Book.SourceText(data))
    -- The Guild filter: the names guild members gave; else who of the account knows it.
    local who = state.filter == "guild" and GuildNames(data.id) or data.whoText
    row.Who:SetText(who ~= "" and who or Look.Dash())
    row.Star:SetText(StarText(data.favorite))
    row.SetPicked(state.selected ~= nil and state.selected.id == data.id)
  end)
  panel.List:SetPoint("TOPLEFT", main, "TOPLEFT", 8, -92)
  panel.List:SetPoint("BOTTOMRIGHT", main, "BOTTOMRIGHT", -6, 8)
  panel.List:HookScript("OnSizeChanged", function(self)
    self:FitRows()
  end)
  W.AutoColumns(panel.List, header, { "Name", "Skill", "Source", "Who" },
    { offset = 28, right = 30, gap = 10, max = { Skill = 44, Source = 170, Who = 120 } })
  panel.Empty = W.EmptyState(main, 380)
  panel.Empty:SetPoint("CENTER", main, "CENTER", 0, -20)
  panel.Empty:Hide()
end

-- The card of the picked recipe: icon, name, the star, the card's lines, "+ Queue" and the map.
local function BuildDetail(side)
  local C = W.COLORS
  local d = CreateFrame("Frame", nil, side)
  d:SetAllPoints()
  d.Hint = W.Text(d, "GameFontHighlightSmall", L["RBOOK_PICK"], "CENTER")
  d.Hint:SetPoint("TOPLEFT", 16, -60)
  d.Hint:SetPoint("RIGHT", -16, 0)
  d.Hint:SetTextColor(C.muted[1], C.muted[2], C.muted[3])
  local body = CreateFrame("Frame", nil, d)
  body:SetAllPoints()
  d.Body = body
  d.Icon = body:CreateTexture(nil, "ARTWORK")
  d.Icon:SetSize(36, 36)
  d.Icon:SetPoint("TOPLEFT", 12, -40)
  d.Star = W.Button(body, "*", 24, 22, function()
    Star(state.selected)
  end)
  d.Star:SetPoint("TOPRIGHT", -12, -44)
  W.Tooltip(d.Star, L["SEARCH_FAVORITE"], L["RBOOK_FAV_TIP"])
  d.Name = W.ItemText(body, "GameFontHighlight")
  d.Name:SetPoint("LEFT", d.Icon, "RIGHT", 10, 0)
  d.Name:SetPoint("RIGHT", d.Star, "LEFT", -8, 0)
  d.Name:SetJustifyH("LEFT")
  d.Name:SetWordWrap(false)
  d.Text = W.Text(body, "GameFontHighlightSmall")
  d.Text:SetPoint("TOPLEFT", d.Icon, "BOTTOMLEFT", 2, -10)
  d.Text:SetPoint("RIGHT", -14, 0)
  d.Text:SetJustifyH("LEFT")
  d.Text:SetWordWrap(true)
  if d.Text.SetSpacing then
    d.Text:SetSpacing(3)
  end
  d.Add = W.Button(body, L["RCARD_ADD"], 110, 26, function()
    local data = d.data
    if not data then
      return
    end
    -- It asks how many (the craft window's "+"); OK sends them to the Workshop and says so here.
    ns.CraftPanel.AddToQueue({ id = data.recipeID, name = data.name, output = data.output,
      yield = data.yield, reagents = data.reagents }, state.profession and state.profession.name, function(crafts)
      SetStatus(string.format(L["CRAFTP_ADDED_QUEUE"], crafts, data.name or "?"), 0.3, 1, 0.3)
    end)
  end)
  d.Add.style = "primary"
  d.Add:SetPoint("BOTTOMLEFT", 12, 12)
  W.Tooltip(d.Add, L["CRAFTP_ADD_QUEUE"], L["CRAFTP_ADD_QUEUE_TIP"])
  d.Map = W.Button(body, L["OPP_CARD_MAP"], 122, 26, function()
    if state.selected then
      Book.Select(state.selected)
    end
  end)
  d.Map:SetPoint("LEFT", d.Add, "RIGHT", 8, 0)
  d.Map:Hide()
  d.Guild = W.Button(body, L["RBOOK_GUILD_ASK"], 240, 26, AskGuild)
  d.Guild:SetPoint("BOTTOMLEFT", d.Add, "TOPLEFT", 0, 6)
  W.Tooltip(d.Guild, L["RBOOK_GUILD_ASK_TITLE"], L["RBOOK_GUILD_ASK_TIP"])
  body:Hide()
  panel.Detail = d
end

function Book.Create(parent)
  panel = CreateFrame("Frame", nil, parent)
  Book.panel = panel
  local Look = ns.ProfessionsTab.Look
  local side = Look.Panel(panel, L["PROFIT_COL_RECIPE"])
  side:SetPoint("TOPRIGHT", 0, 0)
  side:SetPoint("BOTTOMRIGHT", 0, 0)
  side:SetWidth(268)
  local main = Look.Panel(panel, L["RBOOK_TITLE"], "")
  main:SetPoint("TOPLEFT", 0, 0)
  main:SetPoint("BOTTOMRIGHT", side, "BOTTOMLEFT", -8, 0)
  panel.Main = main
  BuildList(main, Look)
  BuildDetail(side)
  panel.Status = Look.StatusLine(panel)
  return panel
end

-- An answer of the guild came in: the Guild filter and the open card show it.
ns.Events.On("GuildCrafters", function(recipeID)
  if not (panel and panel:IsVisible()) then
    return
  end
  if state.filter == "guild" then
    Apply()
  elseif state.selected and state.selected.id == recipeID then
    ShowDetail(state.selected)
  end
end)
