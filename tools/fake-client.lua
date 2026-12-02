-- Fake WoW client: loads the addon like the game would and drives every feature.
-- Usage: luajit tools/fake-client.lua AuctionDetonator [enUS|ptBR]
-- It is not the real game. It proves our own logic runs end to end without Lua errors.
local root = arg[1] or "AuctionDetonator"
local addonName = "AuctionDetonator"
local quiet = os.getenv("APEDO_QUIET") == "1"

local realPrint = print
local chat = {}
print = function(...)
  local parts = {}
  for i = 1, select("#", ...) do parts[i] = tostring((select(i, ...))) end
  local line = table.concat(parts, " ")
  chat[#chat + 1] = line
  if not quiet then realPrint(line) end
end
local function ChatHas(text)
  for i = #chat, 1, -1 do
    if chat[i]:find(text, 1, true) then return true end
  end
  return false
end

---------------------------------------------------------------- deferred work
local pending = {}
local function defer(fn) pending[#pending + 1] = fn end
local function RunPending()
  local guard = 0
  while #pending > 0 do
    guard = guard + 1
    assert(guard < 10000, "deferred loop never ends")
    local fn = table.remove(pending, 1)
    if BENCH then BENCH.Chunk(fn) else fn() end -- the load test times each step (one frame each in the game)
  end
end
-- Runs only the next n deferred steps (to act in the middle of a long job).
function RunSome(n)
  for _ = 1, n do
    if #pending == 0 then return end
    table.remove(pending, 1)()
  end
end

---------------------------------------------------------------- universal frame mock
local eventFrames = {}
local Mock

local function NewMock(kind, parent)
  local m = { _kind = kind, _shown = true, _text = "", _scripts = {}, _parent = parent, events = {} }
  return setmetatable(m, Mock)
end

local methods = {}
local updateFrames = {} -- frames with an OnUpdate script (RunUpdates)
function methods:SetScript(name, fn)
  self._scripts[name] = fn
  if name == "OnUpdate" and fn then updateFrames[self] = true end
end
-- A few frames go by: every shown frame's OnUpdate runs (the old auction house's queue of queries).
function RunUpdates(frames)
  for _ = 1, frames or 20 do
    for f in pairs(updateFrames) do
      local fn = f._scripts.OnUpdate
      if fn and f._shown then fn(f, 0.02) end
    end
    RunPending()
  end
end
function methods:GetScript(name) return self._scripts[name] end
function methods:HookScript(name, fn)
  local old = self._scripts[name]
  self._scripts[name] = function(...) if old then old(...) end fn(...) end
end
function methods:Fire(name, ...) local fn = self._scripts[name] if fn then return fn(self, ...) end end
function methods:Show() if not self._shown then self._shown = true self:Fire("OnShow") end end
function methods:Hide() if self._shown then self._shown = false self:Fire("OnHide") end end
function methods:SetShown(v) if v then self:Show() else self:Hide() end end
function methods:IsShown() return self._shown end
function methods:IsVisible()
  local f = self
  while f do
    if not f._shown then return false end
    f = f._parent
  end
  return true
end
function methods:SetText(t) self._text = t == nil and "" or tostring(t) end
function methods:GetText() return self._text end
-- Keyboard focus (edit boxes) and the keys of a frame.
function methods:SetFocus() self._focus = true self:Fire("OnEditFocusGained") end
function methods:ClearFocus() if self._focus then self._focus = false self:Fire("OnEditFocusLost") end end
function methods:HasFocus() return self._focus == true end
function methods:EnableKeyboard(on) self._keyboard = on and true or false end
function methods:IsKeyboardEnabled() return self._keyboard == true end
function methods:SetPropagateKeyboardInput(on) self._propagate = on and true or false end
-- A frame's place on the screen (left, bottom, width, height): only frames a test gives a _rect.
function methods:GetScaledRect()
  local r = self._rect
  if r then return r[1], r[2], r[3], r[4] end
end
function methods:EnableGamePadButton(on) self._gamepad = on and true or false end
function methods:GetPropagateKeyboardInput() return self._propagate == true end
function methods:SetNumber(n) self._text = tostring(n) end
function methods:GetNumber() return tonumber(self._text) or 0 end
-- Textures and texts of a frame, in the order they were made (GetRegions: the column titles).
-- (No new local here: the main chunk is at Lua's limit of 200 locals.)
function methods:AddRegion(kind)
  local region = NewMock(kind, self)
  self._regions = self._regions or {}
  self._regions[#self._regions + 1] = region
  return region
end
function methods:CreateTexture() return self:AddRegion("Texture") end
function methods:CreateLine() return NewMock("Line", self) end
function methods:CreateFontString() return self:AddRegion("FontString") end
function methods:GetRegions() return unpack(self._regions or {}) end
-- A coin icon: as wide as 2 letters. The color codes take no room, as in the game.
function methods:GetStringWidth()
  return #((self._text or ""):gsub("|T.-|t", "xx"):gsub("|c%x%x%x%x%x%x%x%x", ""):gsub("|r", "")) * 6
end
function methods:GetStringHeight() return math.ceil(#(self._text or "") * 6 / math.max(self._w or 1000, 1)) * 14 end
function methods:GetWidth() return self._w or 100 end
function methods:GetHeight() return self._h or 20 end
-- The size given by the addon (the real game also takes it from two anchors; this mock does not).
function methods:SetSize(w, h) self._w, self._h = w, h end
function methods:SetWidth(w) self._w = w end
function methods:SetHeight(h) self._h = h end
function methods:SetChecked(v) self._checked = v end
function methods:GetChecked() return self._checked end
function methods:SetMinMaxValues(a, b) self._min, self._max = a, b end
function methods:GetMinMaxValues() return self._min or 0, self._max or 0 end
function methods:SetValue(v) self._value = v self:Fire("OnValueChanged", v) end
function methods:GetValue() return self._value or 0 end
function methods:RegisterEvent(e) self.events[e] = true end
function methods:UnregisterEvent(e) self.events[e] = nil end
function methods:SetEnabled(v) self._enabled = v end
function methods:IsEnabled() return self._enabled ~= false end
function methods:GetParent() return self._parent end
-- The frames made inside a frame (W.ApplyFlatTheme walks them), in the order they were made.
local function Adopt(parent, child)
  if parent then
    parent._children = parent._children or {}
    parent._children[#parent._children + 1] = child
  end
end
function methods:SetParent(p)
  local old = self._parent and self._parent._children
  for i = #(old or {}), 1, -1 do
    if old[i] == self then table.remove(old, i) end
  end
  self._parent = p
  Adopt(p, self)
end
function methods:GetChildren() return unpack(self._children or {}) end
function methods:GetObjectType() return self._kind end
function methods:SetTextColor(r, g, b, a) self._color = { r, g, b, a } end
function methods:GetTextColor() return unpack(self._color or { 1, 1, 1, 1 }) end
function methods:SetVertexColor(r, g, b, a) self._vertex = { r, g, b, a or 1 } end
function methods:GetVertexColor() return unpack(self._vertex or { 1, 1, 1, 1 }) end
function methods:Click(button)
  if self._kind == "CheckButton" then self._checked = not self._checked end -- the game flips it first
  self:Fire("OnClick", button or "LeftButton")
end
function methods:GetID() return self._id or 0 end
function methods:SetAlpha(a) self._alpha = a end
function methods:GetAlpha() return self._alpha or 1 end
function methods:SetScale(v) self._scale = v end
function methods:GetScale() return self._scale or 1 end
function methods:EnableMouse(v) self._noMouse = not v end
function methods:IsMouseEnabled() return not self._noMouse end
function methods:GetFrameLevel() return self._level or 1 end
function methods:SetFrameLevel(level) self._level = level end
function methods:SetID(id) self._id = id end
function methods:SetAttribute(key, value) self._attrs = self._attrs or {} self._attrs[key] = value end
function methods:GetAttribute(key) return self._attrs and self._attrs[key] end
do
-- Anchors, checked like the game: a region cannot anchor to itself or to a region that
-- already depends on it ("Cannot anchor to a region dependent on it").
local function DependsOn(region, target, seen)
  if region == target then return true end
  seen = seen or {}
  if seen[region] then return false end
  seen[region] = true
  for _, other in pairs(region._anchors or {}) do
    if DependsOn(other, target, seen) then return true end
  end
  return false
end
local function Anchor(self, point, relative, relPoint, x, y)
  if type(relative) == "number" then
    relative, relPoint, x, y = nil, point, relative, relPoint
  end
  if type(relative) == "string" then relative = _G[relative] end
  if type(relative) ~= "table" then relative = self._parent end
  if relative == nil then return end
  if DependsOn(relative, self) then
    error("Action[SetPoint] failed because[Cannot anchor to a region dependent on it]: " .. tostring(point), 3)
  end
  self._anchors = self._anchors or {}
  self._points = self._points or {}
  if not self._anchors[point] then self._points[#self._points + 1] = point end
  self._anchors[point] = relative
  self._pointInfo = self._pointInfo or {}
  self._pointInfo[point] = { point, relative, relPoint or point, x or 0, y or 0 }
end
function methods:SetPoint(...) local point = ... Anchor(self, point or "CENTER", select(2, ...)) end
function methods:SetAllPoints(relative) Anchor(self, "ALL", relative) end
function methods:ClearAllPoints() self._anchors, self._points, self._pointInfo = nil, nil, nil end
function methods:GetNumPoints() return self._points and #self._points or 0 end
function methods:GetPoint(i)
  local point = self._points and self._points[i or 1]
  if point then return unpack(self._pointInfo[point]) end
end
end

-- Widget methods the addon calls (found by reading its files). Any of them that is not
-- implemented above just does nothing. Unknown fields stay nil, like in the game.
local widgetMethods = {}
do
  local tocFile = assert(io.open(root .. "/" .. addonName .. ".toc"))
  for line in tocFile:lines() do
    line = line:gsub(string.char(13), "")
    if line ~= "" and not line:match("^##") and not line:match("^Libs") then
      local src = assert(io.open(root .. "/" .. line:gsub("\\", "/"))):read("*a")
      for name in src:gmatch(":(%u%w+)%(") do widgetMethods[name] = true end
    end
  end
  tocFile:close()
end
local noop = function() return nil end

Mock = {
  __index = function(_, key)
    local fn = methods[key]
    if fn then return fn end
    if widgetMethods[key] then return noop end
    return nil
  end,
}

function CreateFrame(kind, name, parent, template)
  local f = NewMock(kind, parent)
  Adopt(parent, f)
  f._template = template
  if template == "AuctionHouseFrameDisplayModeTabTemplate" and parent and parent.Tabs then
    parent.Tabs[#parent.Tabs + 1] = f -- parentArray="Tabs"
  end
  if kind == "Slider" then f._min, f._max = 0, 0 end
  eventFrames[#eventFrames + 1] = f
  if name then _G[name] = f end
  return f
end

local function FireGameEvent(event, ...)
  for _, f in ipairs(eventFrames) do
    if f.events[event] and f._scripts.OnEvent then f._scripts.OnEvent(f, event, ...) end
  end
end

---------------------------------------------------------------- WoW globals
-- The addon is made for WoW: Forever only: the fake client is WoW: Forever.
function GetNormalizedRealmName() return "pvp" end
-- APEDO_GAME=tbc: the client is TBC Anniversary (its TOC, interface 20506, the old auction house).
local TBC = os.getenv("APEDO_GAME") == "tbc"
-- APEDO_GAME=era: the client is Classic Era 1.15.9 (its _Vanilla TOC, the old auction house, the 1.12 world).
ERA = os.getenv("APEDO_GAME") == "era" -- a global: the main chunk is at its 200 locals
function GetBuildInfo()
  if TBC then return "2.5.6", "70577", "Oct 20 2026", 20506 end
  if ERA then return "1.15.9", "70576", "Oct 20 2026", 11509 end
  return "1.60.1", "70338", "Oct 12 2026", 16001
end
function GetLocale() return arg[2] or "enUS" end
function GetCurrentRegionName() return "US" end
function GetCurrentRegion() return 1 end
function UnitFactionGroup() return "Horde", "Horde" end
local playerName, playerGUID = "Tester", "Player-1-0001"
npcUnit = nil -- { name, guid } while a vendor is open
function UnitName(unit)
  if unit == "npc" then return npcUnit and npcUnit.name end
  return playerName
end
function UnitGUID(unit)
  if unit == "npc" then return npcUnit and npcUnit.guid end
  return playerGUID
end
-- The map: one spot per test (mapID, x, y), world position = map position x 1000 yards.
fakeMap = { mapID = 1454, x = 0.5, y = 0.5, zone = "Orgrimmar", subzone = "The Drag" }
local function Vec(x, y) return { GetXY = function() return x, y end } end
C_Map = {
  GetBestMapForUnit = function() return fakeMap.mapID end,
  GetPlayerMapPosition = function() return Vec(fakeMap.x, fakeMap.y) end,
  GetWorldPosFromMapPos = function(_, pos) local x, y = pos:GetXY() return 1, Vec(x * 1000, y * 1000) end,
  CanSetUserWaypointOnMap = function() return true end,
  SetUserWaypoint = function(point) fakeMap.pin = point end,
}
function CreateVector2D(x, y) return Vec(x, y) end
C_Map.GetMapInfo = function(mapID) return mapID == 1454 and { name = "Orgrimmar" } or nil end
UiMapPoint = { CreateFromCoordinates = function(mapID, x, y) return { mapID = mapID, x = x, y = y } end }
function GetRealZoneText() return fakeMap.zone end
function GetSubZoneText() return fakeMap.subzone end
function UnitClass() return "Mage", "MAGE" end
RAID_CLASS_COLORS = { MAGE = { colorStr = "ff3fc7eb" } }
local money = 1000000
function GetMoney() return money end
local function SetMoney(value)
  money = value
end
SOUNDKIT = { AUCTION_WINDOW_OPEN = 5274, IG_QUEST_LOG_OPEN = 875, IG_MAINMENU_OPEN = 850 }
local sounds = 0
function PlaySound() sounds = sounds + 1 end
ERR_AUCTION_SOLD_S = "A buyer has been found for your auction of %s."
ERR_AUCTION_EXPIRED_S = "Your auction of %s has expired."
ERR_AUCTION_WON_S = "You won an auction for %s"
ERR_AUCTION_OUTBID_S = "You have been outbid on %s."
ERR_AUCTION_REMOVED_S = "Your auction of %s has been cancelled."
function GetCursorPosition() return 100, 100 end
TRADE_SKILLS = "Professions"
SECONDARY_SKILLS = "Secondary Skills"
local skillLines = {
  { skillID = 0, name = "Professions", isHeader = true },
  { skillID = 197, name = "Tailoring", isHeader = false, rank = 150, maxRank = 300 },
  { skillID = 0, name = "Weapon Skills", isHeader = true },
  { skillID = 43, name = "Swords", isHeader = false, rank = 60, maxRank = 60 },
}
C_SkillInfo = {
  GetNumSkillLines = function() return #skillLines end,
  GetSkillLineInfo = function(i) return skillLines[i] end,
}
local guildBank = { [1] = { [1] = { 2589, 12 }, [2] = { 2770, 8 } }, [2] = { [5] = { 2589, 8 } } }
function GetGuildInfo() return "Goblins SA" end
function GetNumGuildBankTabs() return 2 end
local guildTabsLoaded = {}
function QueryGuildBankTab(tab)
  guildTabsLoaded[tab] = true
  defer(function() FireGameEvent("GUILDBANKBAGSLOTS_CHANGED") end)
end
function GetGuildBankItemLink(tab, slot)
  local item = guildTabsLoaded[tab] and guildBank[tab] and guildBank[tab][slot]
  return item and ("|Hitem:" .. item[1] .. "::|h[x]|h") or nil
end
function GetGuildBankItemInfo(tab, slot)
  local item = guildBank[tab] and guildBank[tab][slot]
  return 134400, item and item[2] or 0
end
-- mail
local attachments, cursorItem, sentMail, mailBlockNext = {}, nil, {}, false
function ClearSendMail() attachments = {} end
function ClickSendMailItemButton(i)
  if cursorItem then attachments[i] = cursorItem cursorItem = nil end
end
function GetSendMailItem(i)
  local a = attachments[i]
  if not a then return nil end
  return "Item", a.itemID, 1, a.count, 1
end
function SendMail(recipient)
  if mailBlockNext then
    mailBlockNext = false
    error("ADDON_ACTION_BLOCKED")
  end
  if mailFailNext then
    mailFailNext = false
    defer(function() FireGameEvent("MAIL_FAILED") end)
    return
  end
  local items = {}
  for i, a in pairs(attachments) do items[i] = a end
  sentMail[#sentMail + 1] = { to = recipient, items = items, money = fakeMail and fakeMail.sendMoney }
  defer(function()
    attachments = {}
    FireGameEvent("MAIL_SEND_SUCCESS")
  end)
end
function MailFrameTab_OnClick() end -- the game's own; our addon never calls it (TaintGuard)
sendMailShowing = false
function SetSendMailShowing(on)
  assert(type(on) == "boolean", "SetSendMailShowing wants true or false")
  sendMailShowing = on
end
MailFrame = CreateFrame("Frame", "MailFrame")
function GetCursorInfo()
  if cursorItem then return "item", cursorItem.itemID end
end
function ClearCursor() cursorItem = nil end
function IsShiftKeyDown() return false end
altDown = false
function IsAltKeyDown() return altDown end
function HandleModifiedItemClick() end
function ChatEdit_InsertLink() return false end
function InCombatLockdown() return false end
function IsInGuild() return true end
GetTime = os.clock
local clock = os.time()
-- time(table) turns a date into seconds, as in the game (the PC's time zone: Engine/Hourly.lua PcOffset).
time = function(t) if t then return os.time(t) end return clock end
date = os.date
WOW_PROJECT_ID = 18
WOW_PROJECT_CAMELOT = 18
WOW_PROJECT_MISTS_CLASSIC = 19
OKAY, CANCEL, CLOSE, YES, NO = "Okay", "Cancel", "Close", "Yes", "No"
AUCTION_EXPIRED_MAIL_SUBJECT = "Auction expired: %s"
AUCTION_REMOVED_MAIL_SUBJECT = "Auction cancelled: %s"
NUM_TOTAL_EQUIPPED_BAG_SLOTS = 5
Enum = {
  GameRule = { HardcoreRuleset = 1, PvPRuleset = 2, RPRuleset = 3 },
  TooltipDataType = { Item = 0 },
  ItemCommodityStatus = { Unknown = 0, Item = 1, Commodity = 2 },
  AuctionStatus = { Active = 0, Sold = 1 },
  AuctionHouseSortOrder = { Price = 0, Name = 1 },
  AuctionHouseFilter = { PoorQuality = 6, CommonQuality = 7, UncommonQuality = 8, RareQuality = 9,
    EpicQuality = 10, LegendaryQuality = 11 },
  ItemClass = { Consumable = 0, Container = 1, Weapon = 2, Armor = 4, Reagent = 5, Projectile = 6,
    Tradegoods = 7, Recipe = 9, Quiver = 11, Miscellaneous = 15 },
  CraftingReagentType = { Basic = 1, Modifying = 2 },
}
-- The real bag lists: WoW: Forever has bank tabs.
do
  local index = { Backpack = 0, Bag_1 = 1, Bag_2 = 2, Bag_3 = 3, Bag_4 = 4, ReagentBag = 5 }
  local function Range(prefix, first, count)
    for i = 1, count do index[prefix .. i] = first + i - 1 end
  end
  Range("CharacterBankTab_", 6, 9)
  Range("AccountBankTab_", 15, 9)
  Enum.BagIndex = index
end
C_GameRules = { IsGameRuleActive = function(rule) return rule == 2 end }
local otherAddons, disabledAddons, reloads = {}, {}, 0
-- StuckAddons: turned on in the addon list, but the game did not load it (made for another version of
-- the game, a missing part, an error). OnDemandAddons: it loads only when asked. Globals: the main chunk
-- is at its 200 locals.
StuckAddons, OnDemandAddons = {}, {}
C_AddOns = {
  GetAddOnMetadata = function() return "@project-version@" end,
  IsAddOnLoaded = function(name) return otherAddons[name] == true end,
  GetAddOnEnableState = function(name) return (otherAddons[name] == true or StuckAddons[name] == true) and 2 or 0 end,
  IsAddOnLoadOnDemand = function(name) return OnDemandAddons[name] == true end,
  DisableAddOn = function(name) disabledAddons[#disabledAddons + 1] = name end,
}
function ReloadUI() reloads = reloads + 1 end
string.trim = function(s) return (s:gsub("^%s+", ""):gsub("%s+$", "")) end
strmatch, strfind, strsub, strlen = string.match, string.find, string.sub, string.len
strlower, strupper, strbyte, strchar = string.lower, string.upper, string.byte, string.char
tinsert, tremove = table.insert, table.remove
wipe = function(t) for k in pairs(t) do t[k] = nil end return t end
geterrorhandler = function() return print end
SlashCmdList = {}
UISpecialFrames = {}
StaticPopupDialogs = {}
local lastPopup
function StaticPopup_Show(name, text, _, data) lastPopup = { name = name, text = text, data = data } end
UIParent = NewMock("Frame")
GameTooltip = NewMock("GameTooltip")
function hooksecurefunc(t, name, fn)
  if type(t) == "string" then
    t, name, fn = _G, t, name
  end
  local old = t[name]
  t[name] = function(...) local r = old(...) fn(...) return r end
end
local function TabByIndex(frame, i) return frame.Tabs and frame.Tabs[i] or _G[(frame._name or "") .. "Tab" .. i] end
function PanelTemplates_SetNumTabs(frame, n)
  frame.numTabs = n
  if frame.Tabs then
    for i = 2, n do TabByIndex(frame, i):SetPoint("TOPLEFT", TabByIndex(frame, i - 1), "TOPRIGHT", 3, 0) end
  end
end
function PanelTemplates_UpdateTabs(frame)
  if not frame.selectedTab then return end
  for i = 1, frame.numTabs do TabByIndex(frame, i)._selected = (i == frame.selectedTab) end
end
function PanelTemplates_SetTab(frame, id)
  frame.selectedTab = id
  PanelTemplates_UpdateTabs(frame)
end

C_Timer = {
  After = function(_, fn) defer(fn) end,
  NewTimer = function(_, fn)
    local timer = { fn = fn, Cancel = function(self) self.cancelled = true end }
    fakeTimers[#fakeTimers + 1] = timer
    return timer
  end,
  -- A ticker fires each time FireTimers runs, until it is cancelled.
  NewTicker = function(_, fn)
    local ticker = { Cancel = function(self) self.cancelled = true end }
    ticker.fn = function()
      fn()
      if not ticker.cancelled then fakeTimers[#fakeTimers + 1] = ticker end
    end
    fakeTimers[#fakeTimers + 1] = ticker
    return ticker
  end,
}
fakeTimers = {}
-- Fires every timer still waiting (a timeout).
function FireTimers()
  local list = fakeTimers
  fakeTimers = {}
  for _, timer in ipairs(list) do
    if not timer.cancelled then timer.fn() end
  end
end

---------------------------------------------------------------- items
-- id = { name, vendor sell price, stack size, class }
local ITEMS = {
  [2589] = { "Linen Cloth", 13, 20, 7 },
  [11084] = { "Large Glimmering Shard", 0, 20, 7 },
  [2592] = { "Wool Cloth", 33, 20, 7 },
  [2770] = { "Copper Ore", 5, 20, 7 },
  [2996] = { "Bolt of Linen Cloth", 40, 20, 7 },
  [2320] = { "Coarse Thread", 2, 20, 7 },
  [7000] = { "Shiny Sword", 2000, 1, 2 },
  [8000] = { "Junk Fang", 500, 20, 15 },
  [2840] = { "Copper Bar", 10, 20, 7 },
  [12589] = { "Copper Rod", 30, 1, 7 },
  [2845] = { "Copper Axe", 100, 1, 2 },
  [4371] = { "Rough Copper Bomb", 20, 20, 0 },
  [2318] = { "Light Leather", 15, 20, 7 },
  [30000] = { "Zzflip Test Herb", 10, 20, 7 },
  [2309] = { "Handstitched Leather Boots", 60, 1, 4 },
}
C_Item = {
  GetItemID = function(location) return location and (location.fakeItemID or (location.GetItemID and location:GetItemID())) end,
  GetItemInfo = function(id)
    local i = ITEMS[tonumber(id)]
    if not i then return nil end
    return i[1], "|Hitem:" .. id .. "|h[" .. i[1] .. "]|h", 2, 20, 1, "Type", "Sub", i[3], "", 134000 + id, i[2], i[4]
  end,
  RequestLoadItemDataByID = function() end,
  GetItemQualityColor = function() return 1, 1, 1 end,
  GetItemClassInfo = function(id) return "Class" .. id end,
  -- The game's own files know every item: here, the ones above in full, and any other id below
  -- 1000000 with its id only (the scan's 20001..21200, the ids the tests send). 1000000 and up
  -- is an item the game does not have.
  GetItemInfoInstant = function(id)
    id = tonumber(id)
    local i = id and ITEMS[id]
    if not i then
      if id and id >= 1 and id < 1000000 and id == math.floor(id) then return id end
      return nil
    end
    return id, "Type", "Sub", "", 1, i[4], 0
  end,
}

---------------------------------------------------------------- bags: bag 0
local bags = {
  [0] = {
    [1] = { itemID = 2589, stackCount = 20 },
    [2] = { itemID = 2589, stackCount = 15 },
    [3] = { itemID = 2770, stackCount = 10 },
    [4] = { itemID = 7000, stackCount = 1 },
    [5] = { itemID = 8000, stackCount = 3 },
  },
}
C_Container = {
  GetContainerNumFreeSlots = function(bag) return bag == 0 and fakeMail.freeSlots or 0 end,
  PickupContainerItem = function(bag, slot)
    local s = bags[bag] and bags[bag][slot]
    cursorItem = s and { itemID = s.itemID, count = s.stackCount } or nil
  end,
  GetContainerNumSlots = function(bag) return bags[bag] and 16 or 0 end,
  GetContainerItemInfo = function(bag, slot)
    local s = bags[bag] and bags[bag][slot]
    if not s then return nil end
    return { itemID = s.itemID, stackCount = s.stackCount, iconFileID = 1, quality = 1,
      hyperlink = "|Hitem:" .. s.itemID .. "|h[" .. ITEMS[s.itemID][1] .. "]|h", isBound = false,
      hasNoValue = s.hasNoValue, isLocked = s.isLocked }
  end,
}
ItemLocation = { CreateFromBagAndSlot = function(_, bag, slot) return { bag = bag, slot = slot } end }

---------------------------------------------------------------- auction house
local market = {}
for i = 1, 1200 do
  market[i] = { itemKey = { itemID = 20000 + i, itemLevel = 0, itemSuffix = 0 }, totalQuantity = i * 3, minPrice = 100 + i }
end
market[#market + 1] = { itemKey = { itemID = 2589, itemLevel = 0, itemSuffix = 0 }, totalQuantity = 500, minPrice = 120 }
market[#market + 1] = { itemKey = { itemID = 8000, itemLevel = 0, itemSuffix = 0 }, totalQuantity = 3, minPrice = 50 }
market[#market + 1] = { itemKey = { itemID = 7000, itemLevel = 25, itemSuffix = 0 }, totalQuantity = 2, minPrice = 9000 }
for _, id in ipairs({ 2770, 2840, 12589, 2845, 4371, 2318, 2309 }) do
  market[#market + 1] = { itemKey = { itemID = id, itemLevel = 0, itemSuffix = 0 }, totalQuantity = 7, minPrice = 40 + id % 50 }
end

-- commodity listings per item: { unitPrice, quantity, mine }
-- APEDO_BENCH=1: the load test (tools/perf-bench.lua) instead of the tests. A global: the main
-- chunk is at its 200 locals.
BENCH = os.getenv("APEDO_BENCH") == "1" and dofile((arg[0]:gsub("[^/\\]*$", "")) .. "perf-bench.lua") or nil
if BENCH then BENCH.GrowMarket(market, ITEMS) end

local listings = {
  [2589] = { { 120, 40, false }, { 125, 200, false }, { 140, 30, true } },
  [2770] = { { 30, 100, false } },
}
local owned = {
  { auctionID = 501, itemKey = { itemID = 2589, itemLevel = 0, itemSuffix = 0 }, quantity = 30, buyoutAmount = 140 },
  { auctionID = 502, itemKey = { itemID = 2770, itemLevel = 0, itemSuffix = 0 }, quantity = 5, buyoutAmount = 25 },
}

local browseRows, pageEnd = market, 0
local calls = { post = {}, cancel = {}, start = {}, confirm = {}, bid = {}, browse = 0, bidsPlaced = {} }
local blockConfirmNext = false -- the game blocks the next confirm without a key press
local dropNext = false

-- WoW: Forever takes whole silver only. The mock takes copper unless a test says no.
fakeAH = { copper = true }
C_AuctionHouse = {
  IsThrottledMessageSystemReady = function() return true end,
  SupportsCopperValues = function() return fakeAH.copper end,
  SendBrowseQuery = function(query)
    calls.browse = calls.browse + 1
    if dropNext then
      dropNext = false
      defer(function() FireGameEvent("AUCTION_HOUSE_THROTTLED_MESSAGE_DROPPED") end)
      return
    end
    calls.lastQuery = query
    local classID = query.itemClassFilters and query.itemClassFilters[1] and query.itemClassFilters[1].classID
    if query.searchString ~= "" or classID then
      browseRows = {}
      for _, row in ipairs(market) do
        local i = ITEMS[row.itemKey.itemID]
        local textOk = query.searchString == "" or (i and i[1]:lower():find(query.searchString:lower(), 1, true))
        local classOk = not classID or (i and i[4] == classID)
        if i and textOk and classOk then browseRows[#browseRows + 1] = row end
      end
    else
      browseRows = market
    end
    pageEnd = math.min(500, #browseRows)
    defer(function() FireGameEvent("AUCTION_HOUSE_BROWSE_RESULTS_UPDATED") end)
  end,
  SearchForItemKeys = function(keys)
    browseRows = {}
    for _, key in ipairs(keys) do
      for _, row in ipairs(market) do
        if row.itemKey.itemID == key.itemID then browseRows[#browseRows + 1] = row end
      end
    end
    pageEnd = #browseRows
    defer(function() FireGameEvent("AUCTION_HOUSE_BROWSE_RESULTS_UPDATED") end)
  end,
  RequestMoreBrowseResults = function()
    local from = pageEnd
    pageEnd = math.min(pageEnd + 500, #browseRows)
    local added = {}
    for i = from + 1, pageEnd do added[#added + 1] = browseRows[i] end
    defer(function() FireGameEvent("AUCTION_HOUSE_BROWSE_RESULTS_ADDED", added) end)
  end,
  GetBrowseResults = function()
    local rows = {}
    for i = 1, pageEnd do rows[i] = browseRows[i] end
    return rows
  end,
  HasFullBrowseResults = function() return pageEnd >= #browseRows end,
  MakeItemKey = function(itemID, itemLevel, itemSuffix, battlePetSpeciesID)
    return { itemID = itemID, itemLevel = itemLevel or 0, itemSuffix = itemSuffix or 0,
      battlePetSpeciesID = battlePetSpeciesID or 0 }
  end,
  GetItemKeyFromItem = function(loc)
    local s = bags[loc.bag][loc.slot]
    return { itemID = s.itemID, itemLevel = 25, itemSuffix = 0 }
  end,
  GetItemKeyInfo = function(key)
    local i = ITEMS[key.itemID]
    if not i then return nil end
    return { itemID = key.itemID, itemName = i[1], iconFileID = 1, quality = 1, isCommodity = i[3] > 1 }
  end,
  GetItemCommodityStatus = function(loc)
    local s = bags[loc.bag][loc.slot]
    return ITEMS[s.itemID][3] > 1 and 2 or 1
  end,
  IsSellItemValid = function() return true end,
  CalculateCommodityDeposit = function(_, duration, qty) return duration * qty * 2 end,
  CalculateItemDeposit = function(_, duration) return duration * 300 end,
  SendSearchQuery = function(itemKey)
    local id = itemKey.itemID
    if ITEMS[id] and ITEMS[id][3] > 1 then
      defer(function() FireGameEvent("COMMODITY_SEARCH_RESULTS_UPDATED", id) end)
    else
      defer(function() FireGameEvent("ITEM_SEARCH_RESULTS_UPDATED", itemKey) end)
    end
  end,
  GetNumCommoditySearchResults = function(id) return #(listings[id] or {}) end,
  GetCommoditySearchResultInfo = function(id, i)
    local r = listings[id][i]
    return { itemID = id, unitPrice = r[1], quantity = r[2], containsOwnerItem = r[3], numOwnerItems = r[3] and r[2] or 0,
      auctionID = id * 100 + i, timeLeftSeconds = 3600 }
  end,
  GetNumItemSearchResults = function() return 2 end,
  GetItemSearchResultInfo = function(itemKey, i)
    return { itemKey = itemKey, quantity = 1, buyoutAmount = i == 1 and 9000 or 9900, containsOwnerItem = false,
      auctionID = 7000 + i, itemLink = "|Hitem:7000|h[Shiny Sword]|h", minBid = i == 2 and 5000 or nil,
      bidAmount = i == 2 and 4900 or nil }
  end,
  QueryBids = function()
    defer(function() FireGameEvent("BIDS_UPDATED") end)
  end,
  GetNumBids = function() return #calls.bidsPlaced end,
  GetBidInfo = function(i)
    local b = calls.bidsPlaced[i]
    return b and { auctionID = b.auctionID, itemKey = { itemID = 7000, itemLevel = 0, itemSuffix = 0 }, bidAmount = b.amount,
      minBid = b.amount + 100, buyoutAmount = 9900, bidder = "Player-1-0001" }
  end,
  PostCommodity = function(loc, duration, qty, unitPrice)
    calls.post[#calls.post + 1] = { loc = loc, duration = duration, qty = qty, unitPrice = unitPrice, commodity = true }
    defer(function() FireGameEvent("AUCTION_HOUSE_AUCTION_CREATED", 900 + #calls.post) end)
    return false
  end,
  PostItem = function(loc, duration, qty, bid, buyout)
    calls.post[#calls.post + 1] = { loc = loc, duration = duration, qty = qty, bid = bid, buyout = buyout }
    if fakeAH.postSilent then
      fakeAH.postSilent = nil
      return false
    end
    if fakeAH.postError then
      local message = fakeAH.postError
      fakeAH.postError = nil
      defer(function() FireGameEvent("UI_ERROR_MESSAGE", 1, message) end)
      return false
    end
    -- One "auction created" per auction (3 wands: 3 of them).
    for _ = 1, qty or 1 do
      defer(function() FireGameEvent("AUCTION_HOUSE_AUCTION_CREATED", 900 + #calls.post) end)
    end
    return false
  end,
  GetAvailablePostCount = function() return fakeAH.available or 1 end,
  QueryOwnedAuctions = function() defer(function() FireGameEvent("OWNED_AUCTIONS_UPDATED") end) end,
  GetNumOwnedAuctions = function() return #owned end,
  GetOwnedAuctionInfo = function(i)
    local o = owned[i]
    return { auctionID = o.auctionID, itemKey = o.itemKey, quantity = o.quantity, buyoutAmount = o.buyoutAmount,
      status = o.status or 0, timeLeftSeconds = 3600, bidAmount = 0, itemLink = "|Hitem:" .. o.itemKey.itemID .. "|h[x]|h" }
  end,
  GetCancelCost = function() return 0 end,
  CancelAuction = function(id)
    calls.cancel[#calls.cancel + 1] = id
    defer(function() FireGameEvent("AUCTION_CANCELED", id) end)
  end,
  StartCommoditiesPurchase = function(itemID, qty)
    calls.start[#calls.start + 1] = { itemID = itemID, qty = qty }
    defer(function() FireGameEvent("COMMODITY_PRICE_UPDATED", 121, 121 * qty) end)
  end,
  ConfirmCommoditiesPurchase = function(itemID, qty)
    if blockConfirmNext then
      blockConfirmNext = false
      FireGameEvent("ADDON_ACTION_BLOCKED", "AuctionDetonator", "C_AuctionHouse.ConfirmCommoditiesPurchase()")
      return
    end
    calls.confirm[#calls.confirm + 1] = { itemID = itemID, qty = qty }
    defer(function() FireGameEvent("COMMODITY_PURCHASE_SUCCEEDED") end)
  end,
  CancelCommoditiesPurchase = function() end,
  PlaceBid = function(auctionID, amount)
    calls.bid[#calls.bid + 1] = { auctionID = auctionID, amount = amount }
    if auctionID == 7002 and amount < 9900 then
      calls.bidsPlaced[#calls.bidsPlaced + 1] = { auctionID = auctionID, amount = amount }
      defer(function() FireGameEvent("BID_ADDED", auctionID) end)
      return
    end
    defer(function() FireGameEvent("AUCTION_HOUSE_PURCHASE_COMPLETED", auctionID) end)
  end,
}

-- The Blizzard auction house frame, as far as Tabs.lua needs it.
AuctionHouseFrameDisplayMode = { Buy = { "BrowseResultsFrame" }, Auctions = { "AuctionsFrame" } }
AuctionHouseFrame = NewMock("Frame")
AuctionHouseFrame.BrowseResultsFrame = NewMock("Frame", AuctionHouseFrame)
AuctionHouseFrame.AuctionsFrame = NewMock("Frame", AuctionHouseFrame)
AuctionHouseFrame.MoneyFrameBorder = NewMock("Frame", AuctionHouseFrame)
AuctionHouseFrame.Tabs = { NewMock("Button", AuctionHouseFrame), NewMock("Button", AuctionHouseFrame),
  NewMock("Button", AuctionHouseFrame) }
AuctionHouseFrame.BuyTab, AuctionHouseFrame.SellTab, AuctionHouseFrame.AuctionsTab = unpack(AuctionHouseFrame.Tabs)
AuctionHouseFrame.BuyTab:SetPoint("BOTTOMLEFT", 20, -28)
AuctionHouseFrame.SellTab:SetPoint("LEFT", AuctionHouseFrame.BuyTab, "RIGHT", -15, 0)
AuctionHouseFrame.AuctionsTab:SetPoint("LEFT", AuctionHouseFrame.SellTab, "RIGHT", -15, 0)
AuctionHouseFrame.BuyTab.displayMode = AuctionHouseFrameDisplayMode.Buy
AuctionHouseFrame.AuctionsTab.displayMode = AuctionHouseFrameDisplayMode.Auctions
AuctionHouseFrame.CloseButton = NewMock("Button", AuctionHouseFrame)
SendMailNameEditBox = NewMock("EditBox")
Minimap = NewMock("Frame")
function Minimap:GetCenter() return 50, 50 end
function Minimap:GetEffectiveScale() return 1 end
PanelTemplates_SetNumTabs(AuctionHouseFrame, 3) -- Blizzard's OnLoad
AuctionHouseFrame.tabsForDisplayMode = { [AuctionHouseFrameDisplayMode.Buy] = 1, [AuctionHouseFrameDisplayMode.Auctions] = 3 }
-- The game's own screen switch. Only the game calls it (GameSetDisplayMode, a click on a game tab,
-- an item clicked in the bags): a call from the addon, or one of the addon's modes, would leave a
-- tainted value in displayMode, and the game then blocks using a bag item (10/11/2026).
gameSwitching = 0
function AuctionHouseFrame:SetDisplayMode(mode)
  assert(gameSwitching > 0, "the addon must never call the game's SetDisplayMode (it taints the game)")
  for name, frames in pairs(AuctionHouseFrameDisplayMode) do
    assert(frames ~= mode or not name:find("^AuctionDetonator"), "the game never gets one of our modes: " .. name)
  end
  if self.displayMode == mode then
    return -- the game does nothing when its mode does not change
  end
  self.displayMode = mode
  local tab = self.tabsForDisplayMode[mode]
  if tab then PanelTemplates_SetTab(self, tab) end
  local frames = {}
  for _, m in pairs(AuctionHouseFrameDisplayMode) do
    for _, key in ipairs(m) do frames[key] = frames[key] or (m == mode) end
  end
  for key, show in pairs(frames) do if not show then self[key]:Hide() end end
  for _, key in ipairs(mode) do self[key]:Show() end
  self:UpdateTitle()
end
function AuctionHouseFrame:GetDisplayMode() return self.displayMode end
function GameSetDisplayMode(mode)
  gameSwitching = gameSwitching + 1
  AuctionHouseFrame:SetDisplayMode(mode)
  gameSwitching = gameSwitching - 1
end
AuctionHouseFrameDisplayMode.ItemSell = { "ItemSellFrame" }
AuctionHouseFrame.ItemSellFrame = NewMock("Frame", AuctionHouseFrame)
function AuctionHouseFrame:SetPostItem(location)
  self.postItem = location
  gameSwitching = gameSwitching + 1
  self:SetDisplayMode(AuctionHouseFrameDisplayMode.ItemSell)
  gameSwitching = gameSwitching - 1
end
function AuctionHouseFrame:ClearPostItem() self.postItem = nil end
-- The addon says the visit is over (its close button): the game hides its own window in its own
-- event. (The addon never hides the game's window itself: that closed the bags inside its click.)
function C_AuctionHouse.CloseAuctionHouse()
  calls.closeAH = (calls.closeAH or 0) + 1
  if AuctionHouseFrame:IsShown() then
    AuctionHouseFrame:Hide()
  end
  FireGameEvent("AUCTION_HOUSE_CLOSED")
end
function AuctionHouseFrame:UpdateTitle() self._title = "Buy" end
function AuctionHouseFrame:SetTitle(t) self._title = t end

---------------------------------------------------------------- categories (like AuctionCategories)
local leather = { name = "Leather", filters = { { classID = 4, subClassID = 2 } } }
leather.subCategories = { { name = "Feet", filters = { { classID = 4, subClassID = 2, inventoryType = 8 } } } }
local armor = { name = "Armor", filters = { { classID = 4 } },
  subCategories = { { name = "Cloth", filters = { { classID = 4, subClassID = 1 } } }, leather } }
AuctionCategories = {
  { name = "Weapons", filters = { { classID = 2 } } },
  armor,
  { name = "Trade Goods", filters = { { classID = 7 } } },
  { name = "WoW Token", flags = { WOW_TOKEN_FLAG = true } },
}

---------------------------------------------------------------- loot
fakeLoot = {}
lootedSlots = {}
function LootSlot(slot) lootedSlots[#lootedSlots + 1] = slot end
overrideBindings = {}
function SetOverrideBindingClick(_, _, key, name) overrideBindings[key] = name end
function ClearOverrideBindings() overrideBindings = {} end
function GetNumLootItems() return #fakeLoot end
function GetLootSlotLink(slot) return fakeLoot[slot] and fakeLoot[slot].link end
function GetLootSlotInfo(slot)
  local l = fakeLoot[slot]
  if not l then return nil end
  return 134400, l.name, l.qty, nil, 2
end

---------------------------------------------------------------- mail
local inbox = {}
fakeMail = { freeSlots = 10, taken = 0 }
function GetInboxNumItems() return #inbox end
function GetInboxHeaderInfo(i)
  local m = inbox[i]
  local count = m.items and #m.items or 1
  return nil, nil, m.sender or "Horde Auction House", m.subject, m.money or 0, m.cod or 0, m.daysLeft or 30, count,
    m.read or false, false, true, false, false, m.qty, m.link
end
function GetInboxItem(i, slot)
  local m = inbox[i]
  local item = m and m.items and m.items[slot]
  if not item then return nil end
  return ITEMS[item.itemID] and ITEMS[item.itemID][1] or "?", item.itemID, 134400, item.count or 1, 2, true
end
function GetInboxItemLink(i, slot)
  local m = inbox[i]
  local item = m and m.items and m.items[slot]
  return item and ("|Hitem:" .. item.itemID .. "|h[x]|h") or nil
end
-- Taking a letter: its gold goes to you, the letter goes away, the mailbox updates.
local function TakeLetter(i)
  local m = inbox[i]
  if not m then return end
  money = money + (m.money or 0)
  fakeMail.taken = fakeMail.taken + 1
  table.remove(inbox, i)
  defer(function() FireGameEvent("MAIL_INBOX_UPDATE") end)
end
function TakeInboxMoney(i)
  local m = inbox[i]
  if m and m.items and #m.items > 0 then
    money = money + (m.money or 0)
    m.money = 0
    defer(function() FireGameEvent("MAIL_INBOX_UPDATE") end)
  elseif m and m.items then
    TakeLetter(i)
  end
end
function AutoLootMailItem(i) TakeLetter(i) end
-- One attachment. A unique item you already have is refused (MAIL_FAILED with its item id); a letter
-- with nothing left (no gold, no items) goes away, as in the game.
fakeMail.haveUnique = {}
fakeMail.itemTakes = 0
function TakeInboxItem(i, slot)
  local m = inbox[i]
  local item = m and m.items and m.items[slot]
  if not item then return end
  if item.unique and fakeMail.haveUnique[item.itemID] then
    defer(function() FireGameEvent("MAIL_FAILED", item.itemID) end)
    return
  end
  if item.unique then fakeMail.haveUnique[item.itemID] = true end
  fakeMail.itemTakes = fakeMail.itemTakes + 1
  table.remove(m.items, slot)
  for s, rest in ipairs(m.items) do rest.slot = s end
  if #m.items == 0 and (m.money or 0) == 0 then
    TakeLetter(i)
  else
    defer(function() FireGameEvent("MAIL_INBOX_UPDATE") end)
  end
end
function GetInboxInvoiceInfo(i)
  local m = inbox[i]
  if not (m and m.invoice) then return nil end
  return m.invoice, m.item, "Buyer", m.bid or 0, m.buyout, m.deposit or 0, m.cut or 0, 0, 0, 0, m.count or 1
end


---------------------------------------------------------------- chat, crafting, merchant, settings
local sentAddon = {}
C_ChatInfo = {
  RegisterAddonMessagePrefix = function() end,
  SendAddonMessage = function(prefix, msg, channel) sentAddon[#sentAddon + 1] = { prefix, msg, channel } end,
}
local registry = {}
EventRegistry = {
  RegisterCallback = function(_, name, fn, owner) registry[name] = function(...) fn(owner, ...) end end,
}
local tradeSkillOpen = nil -- { name, skill, max } while a profession window is open
local fakeRecipes = {
  [2963] = { learned = true, maxTrivialLevel = 50, relativeDifficulty = 3, numSkillUps = 1 },
  [99001] = { learned = true, maxTrivialLevel = 200, relativeDifficulty = 0, numSkillUps = 1 },
}
C_TradeSkillUI = {
  -- childZero: WoW: Forever's child line says 0/0, the profession itself has the level.
  GetChildProfessionInfo = function()
    if not tradeSkillOpen then return nil end
    if tradeSkillOpen.childZero then
      return { professionName = tradeSkillOpen[1], skillLevel = 0, maxSkillLevel = 0, professionID = 2540 }
    end
    return { professionName = tradeSkillOpen[1], skillLevel = tradeSkillOpen[2], maxSkillLevel = tradeSkillOpen[3] }
  end,
  GetBaseProfessionInfo = function()
    if not tradeSkillOpen then return nil end
    if tradeSkillOpen.childZero then
      return { professionName = tradeSkillOpen[1], skillLevel = tradeSkillOpen[2], maxSkillLevel = tradeSkillOpen[3] }
    end
    return { professionName = tradeSkillOpen[1] }
  end,
  GetAllRecipeIDs = function() return { 2963, 99001 } end,
  GetRecipeInfo = function(recipeID) return fakeRecipes[recipeID] end,
  GetRecipeSchematic = function(recipeID)
    if recipeID == 99001 then
      return { recipeID = 99001, name = "Wool Bolt Test", outputItemID = 2997, quantityMin = 1, quantityMax = 1,
        reagentSlotSchematics = {
          { reagentType = 1, quantityRequired = 3, reagents = { { itemID = 2592 } } },
          { reagentType = 1, quantityRequired = 1, reagents = { { itemID = 2320 } } },
        } }
    end
    if recipeID ~= 2963 then return nil end
    return { recipeID = 2963, name = "Bolt of Linen Cloth", outputItemID = 2996, quantityMin = 1, quantityMax = 1,
      reagentSlotSchematics = {
        { reagentType = 1, quantityRequired = 2, reagents = { { itemID = 2589 } } },
        { reagentType = 2, quantityRequired = 1, reagents = { { itemID = 2320 } } },
      } }
  end,
}
ProfessionsFrame = { CraftingPage = { SchematicForm = NewMock("Frame") } }
-- The open vendor: { {itemID, price (for the bundle), stack, limited} }.
merchantItems = { { 2320, 10, 1 } }
function GetMerchantNumItems() return #merchantItems end
function GetMerchantItemID(i) return merchantItems[i] and merchantItems[i][1] end
C_MerchantFrame = { GetItemInfo = function(i)
  local m = merchantItems[i]
  return m and { price = m[2], stackCount = m[3] or 1, numAvailable = m[4] and 5 or -1 }
end }
local settingsCategory
local settingsSubcategory, settingsOpened
Settings = {
  RegisterCanvasLayoutCategory = function(panel, name)
    settingsCategory = { panel = panel, name = name, GetID = function() return 99 end }
    return settingsCategory
  end,
  RegisterCanvasLayoutSubcategory = function(parent, panel, name)
    settingsSubcategory = { parent = parent, panel = panel, name = name, GetID = function() return 100 end }
    return settingsSubcategory
  end,
  RegisterAddOnCategory = function(cat) Settings.addOnCategoryForTests = cat end,
  OpenToCategory = function(id) settingsOpened = id end,
}

local tooltipCallback
TooltipDataProcessor = { AddTooltipPostCall = function(_, fn) tooltipCallback = fn end }

local WINDOW_MODE = os.getenv("APEDO_WINDOW") == "1"
if WINDOW_MODE then
  AUCTIONDETONATOR_CONFIG = { windowMode = "window" }
end
-- APEDO_THEME=wow|dark|light: the whole run with that theme (UI/Theme.lua), to see nothing breaks.
if (os.getenv("APEDO_THEME") or "") ~= "" then
  AUCTIONDETONATOR_CONFIG = AUCTIONDETONATOR_CONFIG or {}
  AUCTIONDETONATOR_CONFIG.theme = os.getenv("APEDO_THEME")
end

---------------------------------------------------------------- load the addon
local ns = {}
if TBC or ERA then
  WOW_PROJECT_ID, WOW_PROJECT_CAMELOT = TBC and 5 or 2, nil
  QueryAuctionItems = function() end
  CanSendAuctionQuery = function() return true, true end
  C_TradeSkillUI = nil -- the old profession windows (GetTradeSkillInfo, GetCraftInfo)
  GetNumTradeSkills = function() return 0 end
end
-- The taint guard (10/11/2026): calls of ours that leave our mark on the game's own code, so that
-- the game later blocks a basic action ("AuctionDetonator has been blocked from an action only
-- available to the Blizzard UI": using the Hearthstone from the bags). None of them may come back.
TAINTING = {
  { ":SetDisplayMode%(", "the game's auction house switch: its mode becomes tainted (bag items blocked)" },
  { "ChatFrame_OpenChat", "writes the game's chat box state (typed /cast, /use, /target blocked)" },
  { "ChatFrameUtil%.OpenChat", "writes the game's chat box state (typed /cast, /use, /target blocked)" },
  { "ChatEdit_ActivateChat", "writes the game's chat box state" },
  { "OpenAllBags", "writes the game's bag state (bag items blocked)" },
  { "MailFrameTab_OnClick", "the game's mail tab switch: it writes the mail window's own fields" },
  { "ToggleAllBags", "writes the game's bag state (bag items blocked)" },
  { "CloseAllBags", "writes the game's bag state (bag items blocked)" },
  { "OpenBackpack", "writes the game's bag state (bag items blocked)" },
  { "ToggleBackpack", "writes the game's bag state (bag items blocked)" },
  -- Dialogs.lua keeps one: the reload question (WoW: Forever reloads only from the game's popup).
  { "StaticPopup_Show", "our mark on the game's popup window (buying a bank slot did nothing)", "UI/Dialogs.lua" },
  { "UIPanelWindows%[", "the game's panel layout table" },
  -- 14/11/2026: a game window with "no size" (a scale of 0.001). A UI addon that draws lines one
  -- screen pixel thick measured it like that: wide bands all over the window back on "WoW UI".
  { "SetScale%(0%.0", "a game window with no size (UI addons measure it wrong): UI/GameWindow.lua hides it" },
  -- 12/11/2026: the game's panel manager (the code behind ShowUIPanel), and a button of ours as a
  -- child of the vendor window (with the Gamepad UI the game walks the children of its windows).
  { "UpdateUIPanelPositions", "the game's panel manager, run from our code" },
  { "Button%(MerchantFrame", "a button of ours as a child of the game's vendor window" },
  { "UseItemByName", "only the game may use an item" },
  { "CastSpellByName", "only the game may cast" },
  { "RunMacroText", "only the game may run a macro" },
  -- 11/11/2026: a game window hidden or shown by our code closes or opens the bags inside our code
  -- (the next item used from them was blocked), and the Gamepad UI ran its own controller code there.
  { "HideUIPanel%(", "hides a game window from our code (the bags close marked as ours)" },
  { "ShowUIPanel%(", "shows a game window from our code (the bags open marked as ours)" },
  -- Our tabs inside the game's auction house wrote into its tables; the game read them and opened
  -- the bags marked as ours. Nothing of ours goes in there.
  { "tabsForDisplayMode", "the game's auction house tab table" },
  { "AuctionHouseFrameDisplayMode", "the game's auction house display modes" },
  { "PanelTemplates_Set", "the game's tab rows (it writes the window's own fields)" },
  { ":ClearPostItem%(", "the game's own Sell screen state" },
  { "AuctionHouseFrameDisplayModeTabTemplate", "a tab of ours in the game's tab row" },
  -- The game's Esc list and the game's menus: only through the two helpers that leave them alone
  -- with the Gamepad UI (W.CloseOnEscape, W.PopupMenu).
  { "UISpecialFrames", "the game's Esc list (with the Gamepad UI the game walks it in its controller code)", "UI/Widgets.lua" },
  { "MenuUtil", "the game's menus (with the Gamepad UI they take the controller inside our click)", "UI/Widgets.lua" },
  -- The Workshop keeps one: on TBC and Classic Era its secure button opens a profession with /cast.
  { "macrotext", "a secure macro button: the game turned it down for /reload", "Crafting/Workshop.lua" },
}
function TaintGuard(path, relative)
  if relative:find("^Libs/") or relative:find("^Locales/") then
    return
  end
  local number = 0
  for sourceLine in io.lines(path) do
    number = number + 1
    local code = sourceLine:gsub("%-%-.*$", "") -- comments may name them
    for _, rule in ipairs(TAINTING) do
      assert(rule[3] == relative or not code:find(rule[1]), relative .. ":" .. number .. ": " .. rule[1] .. " taints the game: " .. rule[2])
    end
  end
end

if BENCH then BENCH.BeforeLoad() end
local toc = assert(io.open(root .. "/" .. addonName .. ((TBC and "_TBC") or (ERA and "_Vanilla") or "") .. ".toc"))
local loaded = 0
for line in toc:lines() do
  line = line:gsub("\r", "")
  if line ~= "" and not line:match("^##") then
    local path = root .. "/" .. line:gsub("\\", "/")
    if BENCH then
      BENCH.LoadFile(path, addonName, ns)
    else
      TaintGuard(path, (path:sub(#root + 2)))
      assert(loadfile(path))(addonName, ns)
    end
    loaded = loaded + 1
  end
end
toc:close()
print("loaded " .. loaded .. " files")
-- What a test buys at the auction house waits in the mailbox and counts as owned by the shopping
-- lists (Data/Mailbox.lua, Mailbox.Incoming). The tests written before that (12/11/2026) buy and
-- then ask for fresh lists: for them a purchase is collected at once. TEST_INCOMING = true keeps it.
TEST_INCOMING = false
if ns.Events and ns.Events.On then
  ns.Events.On("IncomingChanged", function()
    if not TEST_INCOMING and ns.Account and ns.Account.Me then
      ns.Account.Me().bought = nil
    end
  end)
end
-- Our own question window (UI/Dialogs.lua), when it is up.
function Asked()
  local ask = ns.Dialogs.askFrame
  return ask and ask:IsShown() and ask or nil
end
function AnswerYes(text)
  local ask = Asked()
  if text then
    ask.Box:SetText(text)
  end
  ask.Accept:Click()
end

-- Before each step: no change to a record's sales may be left out of its text (Data/DB.lua, Sold).
local function step(name)
  if ns.DB and ns.DB.SoldOutOfSync then
    local record, text, rows = ns.DB.SoldOutOfSync()
    assert(not record, "a change to the sold days was not written back: " .. tostring(text) .. " ~= " .. tostring(rows))
  end
  print("---- " .. name)
end
-- A sold history for the tests: `units` sold at `price` on each of the last `days` days. The market
-- value is what SOLD, so the tests that need one build it like this.
function SoldHistory(itemID, price, days, units, marketKey)
  for i = 1, days do
    ns.DB.AddSale(itemID, price, units or 5, time() - i * 86400, marketKey)
  end
end
local F = function(c) return ns.Util.FormatMoney(c) end

if BENCH then
  BENCH.Run({ ns = ns, Fire = FireGameEvent, RunPending = RunPending, FireTimers = FireTimers, RunUpdates = RunUpdates,
    Tooltip = function() return tooltipCallback end })
  os.exit(0)
end
FireGameEvent("ADDON_LOADED", addonName)
FireGameEvent("PLAYER_LOGIN")
-- TBC and Classic Era: the Professions screen with the old profession windows (Crafting/TradeSkillLegacy.lua):
-- the trade skill window (Tailoring) and the craft window (Enchanting), the game's own recipe table, our
-- panel next to the window, crafting, the Level up route and Profit. A global: the main chunk is at its
-- 200 locals.
-- TBC and Classic Era: disenchanting from the CMaNGOS database (Data/DisenchantEra.lua,
-- DisenchantTBC.lua): each item's own materials; a new realm with no sales seen yet prices the
-- materials by what is on sale now. A global: the main chunk is at its 200 locals.
function ClassicDisenchant(game)
  local Dis, data = ns.Disenchant, ns.DisenchantData
  assert(data and Dis.Supported(), game .. ": disenchanting is on")
  local gid, ids = next(data.items)
  local item = ids[1]
  local mats, skill = Dis.Materials(item)
  assert(mats and #mats >= 1 and mats[1][1] == data.groups[gid][1] and (skill or game == "Era"),
    game .. ": an item's own materials (TBC: and the skill it needs)")
  assert(Dis.Materials(6948) == nil, game .. ": a Hearthstone cannot be disenchanted")
  local value, complete = Dis.Value(item)
  assert(value == 0 and not complete, game .. ": no prices yet, no value")
  local savedNow = ns.AH.MarketNow
  ns.AH.MarketNow = function() return { median = 100, count = 9 } end
  value, complete = Dis.Value(item)
  assert(value > 0 and complete, game .. ": priced by what is on sale now: " .. tostring(value))
  ns.AH.MarketNow = savedNow
  -- No sales yet, no read of now: the cheapest listing with enough on sale, but only your own read
  -- (a price someone else sent is no value).
  local mat = mats[1][1]
  assert(ns.DB.Merge(mat, 50000, time(), 20), game .. ": a guild price comes in")
  assert(Dis.MaterialPrice(mat) == nil, game .. ": an imported listing is no material price")
  ns.DB.SetSeen(mat, 300, 10, time())
  assert(Dis.MaterialPrice(mat) == 300, game .. ": your own listing is: " .. tostring(Dis.MaterialPrice(mat)))
  ns.DB.GetItems()[mat] = nil
end

-- Profit by character and the Goblin Workshop: the queue and the disenchants in one list, one
-- button, one click per step. A global: the main chunk is at its 200 locals. Runs with Disenchant known.
function GoblinWorkshop(me, Q)
  local WS, P = ns.Workshop, ns.ProfitCrafts
  WS._Reset()
  Q.Clear()
  -- Profit: an alt that knows another recipe. "All characters" lists both; you alone, only yours.
  local chars = AUCTIONDETONATOR_ACCOUNT.chars
  chars["Player-1-0777"] = { name = "Crafty", class = "WARRIOR",
    professions = { { id = 164, name = "Blacksmithing", rank = 100, max = 150 } },
    recipes = { [2662] = { p = "Blacksmithing", o = 2852, n = "Copper Chain Pants", qn = 1, learned = true,
      r = { { 2840, 4 } } } },
    inventory = { bags = { [2840] = 4 } } }
  local function Find(rows, id)
    for _, row in ipairs(rows) do if row.id == id then return row end end
  end
  local all = P.Rows(nil, "all")
  local pants, bolt = Find(all, 2662), Find(all, 2963)
  assert(pants and bolt and not pants.mine and pants.crafters[1].name == "Crafty", "all characters: the alt's pants too")
  assert(P.Crafter(pants).name == "Crafty" and P.CrafterNames(pants):find("Crafty", 1, true), "who makes them")
  local mine = P.Rows(nil, me.key)
  assert(Find(mine, 2963) and not Find(mine, 2662), "you alone: only your recipes")
  assert(Find(P.Rows(nil, "Player-1-0777"), 2662) and not Find(P.Rows(nil, "Player-1-0777"), 2963), "the alt alone")
  local smith = P.Rows({ name = "Blacksmithing" }, "all")
  assert(Find(smith, 2662) and not Find(smith, 2963), "one profession")
  local ah = P.Lines(pants.recipe, 1, P.Crafter(pants))
  assert(#ah == 0, "the alt has the copper bars: nothing to buy")
  -- The screen: who at the top (where the profession picker is), the alt's pants in the list.
  ns.Tabs.Show("professions")
  ns.ProfessionsTab.SetMode("profit")
  local pf = ns.ProfessionsTab.frame
  assert(not pf.Picker:IsShown() and P.panel.Who:IsShown(), "Profit picks who, not the profession")
  P.SetFilter("all")
  assert(Find(P.panel.List.data, 2662) and P.panel.Who:GetText():find(ns.L["PROFIT_WHO_ALL"], 1, true), "all characters")
  P.SetFilter(me.key, false)
  assert(not Find(P.panel.List.data, 2662), "back to you")
  ns.ProfessionsTab.SetMode("level")
  assert(pf.Picker:IsShown(), "the profession picker is back")
  chars["Player-1-0777"] = nil

  -- "+" on Profit: 3 more bolts than the account has. The queue buys what it needs at the AH.
  local savedBags, savedBank = me.inventory.bags, me.inventory.bank
  me.inventory.bags, me.inventory.bank = {}, {}
  P.AddToQueue(bolt, 3)
  local entry = Q.Get(2963)
  assert(entry and entry.target == Q.Owned(2996) + 3 and entry.profession == "Tailoring", "3 bolts in the queue")
  P.AddToQueue(bolt, 2)
  assert(Q.Get(2963).target == entry.target + 2, "2 more on top")
  local line = Q.Lines()[1]
  local toBuy = Q.ShoppingLines(Q.Lines())
  -- The account bank and the mailbox are yours too (Inventory.Split): they come off the list.
  local shared = (ns.Inventory.Split(2589))
  local function LinenToBuy()
    local first = Q.ShoppingLines(Q.Lines())[1]
    return first and first.itemID == 2589 and first.qty or 0
  end
  assert(LinenToBuy() == math.max(0, line.crafts * 2 - shared), "the linen of the whole queue")
  me.inventory.bags = { [2589] = 4 }
  assert(LinenToBuy() == math.max(0, line.crafts * 2 - shared - 4), "minus what you have")
  me.inventory.bags, me.inventory.bank = savedBags, savedBank
  Q.SetTarget(2963, Q.Owned(2996) + 3)

  -- The Workshop: the bolts, then the axe to disenchant. One secure button.
  local savedCount = C_Item.GetItemCount
  C_Item.GetItemCount = function(id)
    local n = 0
    for _, bag in pairs(bags) do for _, s in pairs(bag) do if s.itemID == id then n = n + s.stackCount end end end
    return n
  end
  local savedSlots = { bags[0][12], bags[0][13] }
  bags[0][12] = { itemID = 2589, stackCount = 20 } -- linen: enough for every bolt
  bags[0][13] = { itemID = 2845, stackCount = 1 } -- a Copper Axe to disenchant
  ns.WorkshopWindow.Show()
  local win = ns.WorkshopWindow.GetFrame()
  local button = WS.GetButton()
  assert(win:IsShown() and button and button:IsShown(), "the window and its button")
  local steps = WS.CraftSteps()
  assert(steps[1] and steps[1].recipeID == 2963 and steps[1].known and steps[1].ready == steps[1].count,
    "the bolts are ready")
  -- No profession window: the button opens Tailoring first (a macro: the spell opens it).
  local action = WS.Next()
  assert(action.kind == "open" and action.spell == "Tailoring", "open Tailoring first")
  button:Fire("PreClick")
  assert(button:GetAttribute("type") == "macro" and button:GetAttribute("macrotext") == "/cast Tailoring", "the macro")
  button:Fire("PostClick")
  -- The window is open: one click crafts every bolt.
  local crafted
  C_TradeSkillUI.CraftRecipe = function(id, n) crafted = { id = id, n = n } end
  tradeSkillOpen = { "Tailoring", 46, 75 }
  FireGameEvent("TRADE_SKILL_SHOW")
  RunPending()
  action = WS.Next()
  assert(action.kind == "craft" and action.n == steps[1].count, "craft them all")
  assert(WS.Label(action) == string.format(ns.L["CRAFTP_CRAFT_NEXT"], "Bolt of Linen Cloth", action.n), "its label")
  button:Fire("PreClick")
  assert(button:GetAttribute("type") == nil, "a craft is no secure action")
  button:Fire("PostClick")
  assert(crafted and crafted.id == 2963 and crafted.n == action.n, "crafted in the click")
  assert(WS.Next().kind == "wait", "the next click waits while it crafts")
  for _ = 1, action.n do
    FireGameEvent("UNIT_SPELLCAST_SUCCEEDED", "player", "cast", 2963)
  end
  -- Crafting off: the axe. Disenchant, then the item in its bag slot (never a plain "use").
  WS.SetDoCraft(false)
  local axe
  for _, step in ipairs(WS.DisenchantSteps()) do
    if step.candidate.itemID == 2845 and step.candidate.slot == 13 then axe = step end
  end
  assert(axe, "the axe is on the list")
  WS.PickAll(false) -- every green item of the bags is ticked from the start: only the axe for this test
  WS.TogglePick(axe.candidate)
  action = WS.Next()
  assert(action and action.kind == "disenchant" and action.step.candidate.slot == 13, "disenchant the axe")
  button:Fire("PreClick")
  assert(button:GetAttribute("type") == "spell" and button:GetAttribute("spell") == "Disenchant"
    and button:GetAttribute("target-bag") == 0 and button:GetAttribute("target-slot") == 13, "the spell on the slot")
  button:Fire("PostClick")
  assert(WS.Next().kind == "wait", "waits for the cast")
  lootedSlots = {}
  fakeLoot = { { link = "|Hitem:10940|h[Strange Dust]|h", name = "Strange Dust", qty = 2 },
    { link = "|Hitem:10938|h[Lesser Magic Essence]|h", name = "Lesser Magic Essence", qty = 1 } }
  FireGameEvent("LOOT_OPENED")
  fakeLoot = {}
  assert(#lootedSlots == 2, "the Workshop's disenchant: its materials go to the bags by themselves")
  assert(WS.Next().kind == "wait", "waits while the loot window is open")
  FireGameEvent("LOOT_CLOSED")
  assert(WS.Next().kind == "disenchant", "then the next one")
  -- Untick it: nothing to do.
  WS.TogglePick(axe.candidate)
  assert(WS.Next() == nil and WS.Label(nil) == ns.L["WORK_NOTHING"], "nothing ticked")
  -- Ticked by default (11/11/2026): every green or lower item, bound or not, also when the auction
  -- house pays more. Blue and better items wait for a tick.
  assert(WS.DefaultPick({ quality = 2, better = "ah", bound = true }) and WS.DefaultPick({ quality = 1, better = "vendor" })
    and WS.DefaultPick({ better = "de" }), "green and lower: ticked from the start")
  assert(not WS.DefaultPick({ quality = 3, better = "de" }) and not WS.DefaultPick({ quality = 4, better = "de" }),
    "blue and better: never ticked by themselves")
  -- Two buttons under the list: Tick all and Untick all. Each works only when it has something to do.
  WS.PickAll(false)
  RunPending()
  assert(win.PickAll:IsShown() and win.PickNone:IsShown(), "both buttons show with a list")
  assert(win.PickAll:GetText() == ns.L["WORK_PICK_ALL"] and win.PickNone:GetText() == ns.L["WORK_PICK_NONE"], "their names")
  assert(win.PickAll:IsEnabled() and not win.PickNone:IsEnabled(), "nothing ticked: only Tick all works")
  win.PickAll:Click()
  RunPending()
  assert(WS.AllPicked() == true and WS.Next().kind == "disenchant", "tick all")
  assert(not win.PickAll:IsEnabled() and win.PickNone:IsEnabled(), "all ticked: only Untick all works")
  win.PickNone:Click()
  RunPending()
  assert(WS.AllPicked() == false and WS.Next() == nil, "untick all")
  -- Disenchant with wheel: while the window is open each turn of the wheel presses a hidden button
  -- that does the same step. A turn that comes as a press and a release does one step.
  assert(win.Wheel:GetChecked() and WS.WheelOn() and overrideBindings.MOUSEWHEELUP == "AuctionDetonatorWorkshopWheel"
    and overrideBindings.MOUSEWHEELDOWN == "AuctionDetonatorWorkshopWheel", "the wheel is the Workshop's")
  WS.PickAll(true)
  local wheel = _G.AuctionDetonatorWorkshopWheel
  wheel:Fire("PreClick")
  assert(wheel:GetAttribute("type") == "spell" and wheel:GetAttribute("spell") == "Disenchant"
    and wheel:GetAttribute("target-bag") == 0, "a turn of the wheel: the spell on the item")
  wheel:Fire("PostClick")
  wheel:Fire("PreClick")
  assert(wheel:GetAttribute("type") == nil, "the release of the same turn waits for the cast")
  wheel:Fire("PostClick")
  WS.SetWheel(false)
  assert(not WS.WheelOn() and next(overrideBindings) == nil, "the box off: the wheel is the camera's")
  WS.SetWheel(true)
  assert(WS.WheelOn() and overrideBindings.MOUSEWHEELUP, "on again")
  WS.PickAll(false)
  button:Fire("PreClick")
  assert(button:GetAttribute("type") == nil, "the button does nothing")
  -- In combat the button goes away.
  FireGameEvent("PLAYER_REGEN_DISABLED")
  assert(not button:IsShown(), "no secure button in combat")
  assert(not WS.WheelOn() and next(overrideBindings) == nil, "nor the wheel")
  FireGameEvent("PLAYER_REGEN_ENABLED")
  RunPending()
  WS.SetDoCraft(true)
  ns.WorkshopWindow.Hide()
  assert(not button:IsShown(), "the button goes with the window")
  assert(not WS.WheelOn() and next(overrideBindings) == nil, "and the wheel too")
  FireGameEvent("TRADE_SKILL_CLOSE")
  tradeSkillOpen = nil
  C_TradeSkillUI.CraftRecipe = nil
  C_Item.GetItemCount = savedCount
  bags[0][12], bags[0][13] = savedSlots[1], savedSlots[2]
  Q.Clear()
  WS._Reset()
end

function ClassicProfessions(game)
  local hasScreen = false
  for _, screen in ipairs(ns.Tabs.SCREENS) do
    hasScreen = hasScreen or screen.id == "professions"
  end
  assert(hasScreen, game .. ": the Professions screen")
  assert(ns.SkillRanges and ns.SkillRanges.full and ns.SkillRanges.recipes[2963] and ns.SkillRanges.recipes[7418],
    game .. ": the game's own recipe table")
  assert(ns.TSAPI() == ns.TradeSkillLegacy, game .. ": the old profession window answers")
  -- Tailoring 40/75: a header and two recipes; the old API has no recipe link here, so a recipe is
  -- found by the item it makes.
  local made = {}
  local trade = {
    { "Tailoring", "header" },
    { "Bolt of Linen Cloth", "trivial", 2996, { { 2589, 2 } } },
    { "Brown Linen Pants", "optimal", 4343, { { 2996, 2 }, { 2320, 1 } } },
  }
  GetTradeSkillLine = function() return "Tailoring", 40, 75 end
  GetNumTradeSkills = function() return #trade end
  GetTradeSkillInfo = function(i) local t = trade[i]; return t[1], t[2], 5 end
  GetTradeSkillItemLink = function(i) local t = trade[i]; return t[3] and ("|Hitem:" .. t[3] .. ":0|h[x]|h") or nil end
  GetTradeSkillNumMade = function() return 1, 1 end
  GetTradeSkillNumReagents = function(i) return #(trade[i][4] or {}) end
  GetTradeSkillReagentInfo = function(i, r) return "r", 1, trade[i][4][r][2], 99 end
  GetTradeSkillReagentItemLink = function(i, r) return "|Hitem:" .. trade[i][4][r][1] .. ":0|h[r]|h" end
  DoTradeSkill = function(i, n) made[#made + 1] = { i = i, n = n } end
  TradeSkillFrame = CreateFrame("Frame", "TradeSkillFrame", UIParent)
  TradeSkillFrame:Show()
  local me = ns.Account.Me()
  me.professions = { { id = 197, name = "Tailoring", rank = 40, max = 75 } }
  FireGameEvent("TRADE_SKILL_SHOW")
  RunPending()
  local ids = ns.TSAPI().GetAllRecipeIDs()
  assert(#ids == 2 and ids[1] == 2963 and ids[2] == 3914, game .. ": two recipes, by the item they make: " .. #ids)
  local open = ns.Crafting.OpenProfession()
  assert(open and open.name == "Tailoring" and open.skill == 40 and open.max == 75 and open.child == 197,
    game .. ": the open profession")
  local bolt = ns.Crafting.GetRecipe(2963)
  assert(bolt and bolt.o == 2996 and bolt.r[1][1] == 2589 and bolt.r[1][2] == 2 and bolt.p == "Tailoring"
    and bolt.learned, game .. ": the bolt recipe, read from the window")
  local pants = ns.Crafting.GetRecipe(3914)
  assert(pants and #pants.r == 2 and pants.grey == ns.SkillRanges.recipes[3914][3], game .. ": the pants, grey from the table")
  local panel = ns.CraftPanel.GetFrame()
  assert(panel and panel:IsShown(), game .. ": our panel next to the profession window")
  ns.TSAPI().CraftRecipe(3914, 3)
  assert(made[1] and made[1].i == 3 and made[1].n == 3, game .. ": crafting is DoTradeSkill(index, count)")
  -- Level up: the cheapest route from the game's table, with the prices of this market.
  for itemID, price in pairs({ [2589] = 10, [2996] = 40, [2320] = 10 }) do
    ns.DB.SetSeen(itemID, price, 50, time())
  end
  local plan = ns.Leveling.Plan({ profession = "Tailoring", skillLine = 197, skill = 40, max = 75 })
  assert(plan and plan.to > 40 and #plan.crafts > 0, game .. ": a Level up route: " .. tostring(plan and plan.to))
  -- Profit: every recipe you can make, with its cost.
  local rows = ns.ProfitCrafts.Rows({ name = "Tailoring", id = 197, rank = 40 })
  local seen = false
  for _, row in ipairs(rows) do
    seen = seen or (row.id == 3914 and (row.cost or 0) > 0)
  end
  assert(seen, game .. ": Profit lists the pants with their cost")
  -- The recipe book (Recipes view): this game's own table, and what the old window showed (known).
  local book = ns.RecipeBook.Rows({ name = "Tailoring", id = 197, rank = 40 })
  local bookBolt, bookPants
  for _, row in ipairs(book) do
    if row.id == 2963 then bookBolt = row elseif row.id == 3914 then bookPants = row end
  end
  assert(#book > 100 and bookBolt and bookBolt.known and bookPants and bookPants.known and bookPants.need,
    game .. ": the recipe book: " .. #book)
  -- The Goblin Workshop crafts the queue through the old window too (DoTradeSkill).
  local P, WS, Q = ns.ProfitCrafts, ns.Workshop, ns.CraftQueue
  local pantsRow
  for _, row in ipairs(P.Rows(nil, "all")) do if row.id == 3914 then pantsRow = row end end
  assert(pantsRow and pantsRow.mine, game .. ": Profit, all characters: the pants")
  P.AddToQueue(pantsRow, 2)
  -- The bolts cost less made (2 linen, 20c) than bought (40c): they come with the pants. Taken out
  -- by hand here, so the Workshop's next step is the pants.
  local boltLine
  for _, line in ipairs(Q.Lines()) do if line.recipeID == 2963 then boltLine = line end end
  assert(boltLine and boltLine.intermediate and boltLine.forNames == "Brown Linen Pants", game .. ": the bolts for the pants")
  Q.Remove(2963)
  local savedCount = C_Item.GetItemCount
  C_Item.GetItemCount = function() return 99 end
  ns.WorkshopWindow.Show()
  -- The summary: one craft and one item to disenchant, in the singular.
  local win = ns.WorkshopWindow.GetFrame()
  local savedRows = ns.WorkshopWindow.Rows
  ns.WorkshopWindow.Rows = function()
    return { { kind = "craft", known = true, count = 1 }, { kind = "disenchant", picked = true, candidate = { deValue = 0 } } }
  end
  win.List.SetData = function() end
  ns.WorkshopWindow.Refresh()
  assert(win.Summary:GetText() == string.format(ns.L["WORK_SUMMARY"], string.format(ns.L["WORK_CRAFTS_ONE"], 1),
    string.format(ns.L["WORK_DISENCHANTS_ONE"], 1), ns.Util.FormatMoney(0)), game .. ": " .. win.Summary:GetText())
  win.List.SetData = nil
  ns.WorkshopWindow.Rows = savedRows
  ns.WorkshopWindow.Refresh()
  local action = WS.Next()
  assert(action and action.kind == "craft" and action.step.recipeID == 3914 and action.n == 2, game .. ": craft the pants")
  local button = WS.GetButton()
  button:Fire("PreClick")
  button:Fire("PostClick")
  assert(made[2] and made[2].i == 3 and made[2].n == 2, game .. ": the Workshop crafts with DoTradeSkill")
  -- A ready cooldown of this character: the Cooldowns view's Craft makes one through the old window.
  local savedCooldowns = me.cooldowns
  me.cooldowns = { [3914] = { name = "Brown Linen Pants", profession = "Tailoring", readyAt = 0, told = true } }
  local cdRow
  for _, row in ipairs(ns.Cooldowns.All()) do if row.recipeID == 3914 then cdRow = row end end
  WS._Reset()
  assert(ns.Cooldowns.Action(cdRow) == "craft" and ns.Cooldowns.CraftOne(cdRow), game .. ": a cooldown's Craft")
  assert(made[3] and made[3].i == 3 and made[3].n == 1, game .. ": one craft, with DoTradeSkill")
  me.cooldowns = savedCooldowns
  ns.WorkshopWindow.Hide()
  C_Item.GetItemCount = savedCount
  Q.Clear()
  WS._Reset()
  FireGameEvent("TRADE_SKILL_CLOSE")
  RunPending()
  assert(not panel:IsShown(), game .. ": the panel closes with the window")
  -- Enchanting: the craft window. A recipe link says the spell (enchant:7418).
  local crafted = {}
  GetCraftDisplaySkillLine = function() return "Enchanting", 80, 150 end
  GetNumCrafts = function() return 1 end
  GetCraftInfo = function() return "Enchant Bracer - Minor Health", nil, "medium", 3 end
  GetCraftItemLink = function() return "|cffffffff|Henchant:7418|h[Enchant Bracer - Minor Health]|h|r" end
  GetCraftNumReagents = function() return 1 end
  GetCraftReagentInfo = function() return "Strange Dust", 1, 1, 9 end
  GetCraftReagentItemLink = function() return "|Hitem:10940:0|h[Strange Dust]|h" end
  DoCraft = function(i) crafted[#crafted + 1] = i end
  CraftFrame = CreateFrame("Frame", "CraftFrame", UIParent)
  CraftFrame:Show()
  FireGameEvent("CRAFT_SHOW")
  RunPending()
  local ench = ns.Crafting.GetRecipe(7418)
  assert(ench and ench.p == "Enchanting" and ench.r[1][1] == 10940 and not ench.o, game .. ": an enchant, read from the craft window")
  assert(panel:IsShown(), game .. ": our panel next to the Enchanting window too")
  ns.TSAPI().CraftRecipe(7418, 1)
  assert(crafted[1] == 1, game .. ": an enchant is DoCraft(index)")
  FireGameEvent("CRAFT_CLOSE")
  RunPending()
  assert(not panel:IsShown() and #ns.TSAPI().GetAllRecipeIDs() == 0, game .. ": closed")
  TradeSkillFrame, CraftFrame = nil, nil
end

-- What a row of the Goblin Lists window shows, what the Sniper shows stopped on a list, and Ending
-- bids as coming soon: the same in the three games.
function SharedListChecks(game)
  local L = ns.L
  -- Every plural has its singular, with the same numbers to fill in.
  for plural, single in pairs({ MAILWIN_TOTAL = "MAILWIN_TOTAL_ONE", MAIL_SEND_ALL = "MAIL_SEND_ALL_ONE",
    MAIL_DONE = "MAIL_DONE_ONE", INBOX_SHOWING = "INBOX_SHOWING_ONE", INBOX_COLLECTING = "INBOX_COLLECTING_ONE",
    INBOX_COLLECTED = "INBOX_COLLECTED_ONE", GOBLIN_ALL_SENT = "GOBLIN_ALL_SENT_ONE", GOBLIN_ITEMS_X = "GOBLIN_ITEMS_X_ONE",
    WORK_CRAFTS_X = "WORK_CRAFTS_ONE", WORK_DISENCHANTS_X = "WORK_DISENCHANTS_ONE",
    PROF_FROM_BAGS = "PROF_FROM_BAGS_ONE", PROF_RUN_PROGRESS = "PROF_RUN_PROGRESS_ONE", PROF_RUN_DONE = "PROF_RUN_DONE_ONE",
    PROF_VENDOR_ITEMS = "PROF_VENDOR_ITEMS_ONE", PROF_UNPRICED = "PROF_UNPRICED_ONE", QUEUE_BUY_AH = "QUEUE_BUY_AH_ONE" }) do
    assert(select(2, L[plural]:gsub("%%[ds]", "")) == select(2, L[single]:gsub("%%[ds]", "")), single .. ": other numbers")
  end
  -- The tooltips of the shopping buttons name no game, here or there.
  for _, key in ipairs({ "PROF_HINT", "PROF_HINT_PAGES", "PROF_SNIFF_TIP", "PROF_SNIFF_TIP_WAIT" }) do
    assert(not L[key]:find("TBC", 1, true) and not L[key]:find("Classic", 1, true) and not L[key]:find("\231\187\143\229\133\184", 1, true),
      key .. " names a game")
  end
  assert(GetLocale() ~= "enUS" or (not L["INBOX_COLLECTED_ONE"]:find("letters", 1, true)
    and not L["WORK_DISENCHANTS_ONE"]:find("items", 1, true)), "the singular says it in the singular")
  local wasList = ns.Config.Get("sniperList")
  if ns.Sniper.IsRunning() then ns.Sniper.Stop() end
  ns.Tabs.Show("buy")
  ns.BuyHub.ShowView("search")

  -- An item the game has not loaded: its icon from the game's files at once, or when the item comes.
  ns.Lists.Create("Shared Test")
  ns.ListsWindow.Show("Shared Test")
  local lw = ns.ListsWindow.frame
  local row = lw.Items.rows[1]
  local icon, draws = nil, 0
  row.Icon.SetTexture = function(_, value) icon, draws = value, draws + 1 end
  local savedInfo, savedInstant, cached, asked = C_Item.GetItemInfo, C_Item.GetItemInfoInstant, false, 0
  local savedLoad = C_Item.RequestLoadItemDataByID
  C_Item.GetItemInfo = function(id)
    if id == 2592 and not cached then return nil end
    return savedInfo(id)
  end
  C_Item.RequestLoadItemDataByID = function() asked = asked + 1 end
  C_Item.GetItemInfoInstant = function(id) return id, "Type", "Sub", "", 777 end
  ns.Lists.Add("Shared Test", 2592, 1)
  assert(icon == 777 and asked > 0, game .. ": not loaded yet: the icon from the game's files, not a red ?")
  assert(ns.ProfessionsTab.ItemIcon(2592) == 777, game .. ": the Professions tab too")
  for _, name in ipairs({ "AuctionsTab", "CraftPanel", "MailWindow", "ProfessionsTab", "ProfitCrafts",
    "RecycleView", "VendorPanel", "WorkshopWindow" }) do
    local file = assert(io.open(root .. "/UI/" .. name .. ".lua"))
    local source = file:read("*a")
    file:close()
    assert(not source:find("basics and basics.icon or 134400", 1, true), name .. ": a red ? with the icon at hand")
  end
  C_Item.GetItemInfoInstant = function() return nil end
  lw.Items:Refresh()
  assert(icon == 134400, game .. ": no icon anywhere yet: the ? for now")
  FireGameEvent("GET_ITEM_INFO_RECEIVED", 2589, true)
  RunPending()
  assert(icon == 134400, game .. ": another item came: this row is not drawn again")
  draws = 0
  FireGameEvent("ITEM_DATA_LOAD_RESULT", 2592, false)
  RunPending()
  assert(draws == 0, game .. ": the game has no such item: no redraw, no asking again forever")
  lw.Items:Refresh()
  cached = true
  FireGameEvent("GET_ITEM_INFO_RECEIVED", 2592, true)
  RunPending()
  assert(icon == 134000 + 2592, game .. ": the item came: its icon, with no click: " .. tostring(icon))
  row.Icon.SetTexture = nil

  -- The same item in the Sniper's List panel.
  cached = false
  ns.Config.Set("sniperList", "Shared Test")
  ns.BuyHub.ShowView("offers")
  ns.SniperTab.ShowSideView("list")
  local panelRow = ns.SniperTab.frame.Targets.List.rows[1]
  panelRow.Icon.SetTexture = function(_, value) icon = value end
  ns.SniperTab.frame.Targets.List:Refresh()
  assert(icon == 134400, game .. ": the List panel: the ? for now")
  cached = true
  FireGameEvent("GET_ITEM_INFO_RECEIVED", 2592, true)
  RunPending()
  assert(icon == 134000 + 2592, game .. ": the List panel: the icon came too: " .. tostring(icon))
  panelRow.Icon.SetTexture = nil
  ns.SniperTab.ShowSideView("buy")
  ns.BuyHub.ShowView("search")
  ns.Config.Set("sniperList", wasList)
  C_Item.GetItemInfo, C_Item.GetItemInfoInstant, C_Item.RequestLoadItemDataByID = savedInfo, savedInstant, savedLoad

  -- The target button and the x: side by side, in every language and with a big price.
  local anchors = {}
  for i = 1, row.Target:GetNumPoints() do
    local point, relative = row.Target:GetPoint(i)
    anchors[point] = relative
  end
  assert(anchors.LEFT == row.Qty and anchors.RIGHT == row.Remove, game .. ": the button lies between the quantity and the x")
  -- Where the row ends: the right pane starts at 224 and ends 10 from the window's edge, the list keeps
  -- 14 of it and a row 12 of the list.
  local rowWidth = lw:GetWidth() - 224 - 10 - 14 - 12
  local room = (rowWidth - 2 - row.Remove:GetWidth() - 4) - (206 + row.Qty:GetWidth() + 10)
  assert(room >= 140, game .. ": room for the button: " .. room)
  local function Fits(text)
    local plain = text:gsub("|c%x%x%x%x%x%x%x%x", ""):gsub("|r", ""):gsub("|T.-|t", "xx")
    return #plain * 6 <= room - 8 -- 6 px per byte (the mock's font), wider than the game's for 8 languages
  end
  assert(row.Target:GetText() == L["SNIPER_LIST_SET_TARGET"] and Fits(row.Target:GetText()), game .. ": set target fits")
  ns.Lists.SetTarget("Shared Test", 2592, 123456789)
  assert(row.Target:GetText() == ns.Util.FormatMoney(123456789) and Fits(row.Target:GetText()), game .. ": a big price fits")
  assert(row.Target.minWidth == nil, game .. ": a long text never makes the button grow under the x")
  lw:Hide()

  -- Stopped on a list: only that list. The whole market's deals are for no list.
  local now = time()
  ns.DB.SetSeen(2845, 5, 1, now) -- a Copper Axe at 5c: a vendor pays 1s
  ns.DB.SetSeen(2592, 500, 7, now)
  ns.Config.Set("sniperList", false)
  ns.Sniper.ForgetLastScanDeals()
  local function Has(deals, itemID)
    for _, deal in ipairs(deals) do
      if deal.itemID == itemID then return deal end
    end
  end
  assert(Has(ns.SniperTab.Deals(), 2845), game .. ": the whole market shows the axe")
  ns.Config.Set("sniperList", "Shared Test")
  local deals = ns.SniperTab.Deals()
  assert(#deals == 1 and deals[1].itemID == 2592 and deals[1].target and deals[1].price == 500,
    game .. ": stopped on a list: only its item, under its target also with no profit: " .. #deals)
  assert(deals[1].target == 123456789, game .. ": with its target")
  ns.Lists.Remove("Shared Test", 2592)
  assert(#ns.SniperTab.Deals() == 0, game .. ": out of the list, off the screen")
  ns.Config.Set("sniperList", wasList)
  ns.Lists.Delete("Shared Test")
  ns.DB.MarkGone(2845)
  ns.Sniper.ForgetLastScanDeals()

  -- Ending bids works (12/11/2026, the coming soon lock is gone): the tab shows the view, its Read
  -- button, filters and list. Showing it or a slash command reads nothing; only the Read click does.
  local hub = ns.BuyHub.frame
  assert(hub.Views.segments[3].value == "bids" and hub.Views.segments[3].Text:GetText() == L["HUB_BIDS"], game .. ": the tab stays")
  assert(ns.EndingBidsView.COMING_SOON == nil and hub.SoonTag == nil and hub.BidsSoon == nil and ns.EndingBidsView.CreateSoon == nil,
    game .. ": no coming soon left")
  local reads, savedStart, savedPrepare = 0, ns.Replicate.Start, ns.Replicate.PrepareBid
  ns.Replicate.Start = function() reads = reads + 1 return false end
  ns.Replicate.PrepareBid = function() reads = reads + 1 end
  hub.Views.segments[3]:Click()
  local eb = ns.EndingBidsView.frame
  assert(ns.BuyHub.View() == "bids" and eb:IsShown(), game .. ": a click shows the view")
  assert(not ns.SniperTab.frame:IsShown() and not ns.BuyTab.frame:IsShown(), game .. ": and nothing else")
  assert(eb.ReadButton:IsShown() and eb.Band:IsShown() and eb.ProfitOnly:IsShown() and eb.List:IsShown(),
    game .. ": its Read button, its filters and its list")
  assert(eb.Empty:IsShown() and (eb.Empty.Title:GetText() == L["ENDBIDS_EMPTY_NEVER"]
    or eb.Empty.Title:GetText() == L["ENDBIDS_EMPTY_NO_API"]), game .. ": never read, the empty card says so")
  local shell = _G.AuctionDetonatorShell
  assert(not shell or shell.PageSub:GetText() == L["PAGE_BUY_BIDS_SUB"], game .. ": the line under the title")
  for _, command in ipairs({ "bids", "endingbids", "ending", "replicate", "read" }) do
    SlashCmdList["AUCTIONDETONATOR"](command)
  end
  RunPending()
  assert(reads == 0 and not ns.Replicate.IsReading(), game .. ": no read and no bid from showing it or a slash command")
  assert(not ns.Buy.GetPending(), game .. ": no bid waits either")
  if eb.ReadButton:IsEnabled() then
    eb.ReadButton:Click()
    assert(reads == 1, game .. ": the Read click asks for the copy")
  end
  ns.Replicate.Start, ns.Replicate.PrepareBid = savedStart, savedPrepare
  assert(ns.BuyHub.SavedView() == "bids", game .. ": the next time the screen opens on it again")
  ns.BuyHub.ShowView("offers")
  -- Guild crafters on TBC and Classic Era too (WoW: Forever has its own block, later): a question of
  -- the guild is answered, and a question of ours goes out.
  if game ~= "Forever" then
    local savedTime, t = GetTime, 7000000
    GetTime = function() return t end
    local me = ns.Account.Me()
    local savedRecipe = me.recipes[2963]
    me.recipes[2963] = { p = "Tailoring", learned = true }
    local before = #sentAddon
    FireGameEvent("CHAT_MSG_ADDON", "ADETO", "Q|2963", "GUILD", "Asker-pvp")
    RunPending()
    assert(#sentAddon == before + 1 and sentAddon[#sentAddon][2] == "A|2963|" .. me.name, game .. ": a guild question is answered")
    t = t + 60
    assert(ns.Sync.AskCrafters(2963), game .. ": a question of ours")
    RunPending()
    assert(#sentAddon == before + 2 and sentAddon[#sentAddon][2] == "Q|2963", game .. ": goes out on the guild channel")
    me.recipes[2963] = savedRecipe
    GetTime = savedTime
  end
  ns.Tabs.Show("buy")
end

-- The old auction house tells no deposit before a post: it is worked out from the vendor price,
-- shown clean, with no "~" (09/11/2026). An item with no vendor price says so in words.
-- Feature Toggle on the old auction house (TBC, Classic Era): the sub-page, and a screen turned off
-- is never in our window (a fresh copy of UI/Tabs.lua reads the choice, as a /reload does).
function ClassicFeatureToggle(game)
  local F = ns.Features
  assert(settingsSubcategory and settingsSubcategory.name == ns.L["FEAT_TITLE"], game .. ": the Feature Toggle sub-page")
  local function FreshTabs()
    local function Stub()
      local m = {}
      function m.Create(parent) m.frame = CreateFrame("Frame", nil, parent) end
      return m
    end
    local copy = setmetatable({
      Events = { On = function() end, OnGame = function() end },
      SellTab = Stub(), BuyHub = Stub(), AuctionsTab = Stub(), AlertsTab = Stub(), ProfessionsTab = Stub(),
      OpportunitiesTab = Stub(),
    }, { __index = ns })
    assert(loadfile(root .. "/UI/Tabs.lua"))(addonName, copy)
    copy.Tabs.Integrate()
    return copy
  end
  F.Set("sell", false)
  F.Set("buy", false)
  local copy = FreshTabs()
  assert(copy.Tabs.GetMode() == "shell" and copy.Tabs.SCREENS[1].id == "auctions", game .. ": Sell and Buy left out")
  assert(copy.SellTab.frame == nil and copy.AuctionsTab.frame, game .. ": a screen off is never built")
  for _, id in ipairs(F.SCREENS) do
    F.Set(id, false)
  end
  copy = FreshTabs()
  assert(copy.Tabs.GetMode() == "none", game .. ": no screen, the game's window only")
  copy.Tabs.Show("sell")
  F.AllOn()
  assert(F.ScreensOn() == #F.SCREENS, game .. ": all on again")
end

function ClassicDeposits(game, percents)
  local L, Post = ns.L, ns.Post
  local savedVendor = ns.Compat.GetVendorPrice
  ns.Compat.GetVendorPrice = function(id) return id == 14047 and 400 or nil end
  local rune = { itemID = 14047, name = "Runecloth", isCommodity = true, count = 140,
    locations = { { bag = 0, slot = 1, count = 20 } } }
  local each = Post.Deposits(rune, 140)
  for index = 1, 3 do
    assert(each[index] == 56000 * percents[index] / 100, game .. ": deposit " .. index .. " is " .. tostring(each[index]))
  end
  assert(each.estimated, game .. ": worked out by us")
  local text = Post.DepositsText(each, 2)
  assert(not text:find("~", 1, true) and text:find(ns.Duration.Hours(2) .. "h", 1, true) and not text:find("?", 1, true),
    game .. ": " .. text)
  -- A neutral auction house asks 5 times that.
  local savedMap = C_Map
  C_Map = { GetBestMapForUnit = function() return 1446 end } -- Tanaris
  assert(Post.Deposit(rune, 1, 140) == 56000 * percents[1] * 5 / 100, game .. ": neutral, 5 times")
  C_Map = savedMap
  -- No vendor price: nothing to work it out from.
  local none = { itemID = 99999, name = "No Vendor", isCommodity = true, count = 5, locations = {} }
  local unknown = Post.Deposits(none, 5)
  assert(not unknown[1] and not unknown[2] and not unknown[3] and not unknown.estimated, game .. ": unknown")
  assert(Post.DepositsText(unknown, 1) == L["DEPOSIT_UNKNOWN"], game .. ": says so in words")
  ns.Compat.GetVendorPrice = savedVendor
end

-- The Goblin Inventory on TBC and Classic Era: no account bank there, so no pill for it; the bags
-- and the mailbox as everywhere, and the Vault's Ledger view.
function ClassicInventory(game)
  local me = ns.Account.Me()
  local savedMail = me.mail
  me.mail = { at = time(), count = 1, items = { [2589] = 4 } }
  SlashCmdList["AUCTIONDETONATOR"]("inventory")
  local w = ns.InventoryWindow.GetFrame()
  assert(w and w:IsShown(), game .. ": /adeto inventory")
  for _, seg in ipairs(w.Places.segments) do
    assert(seg.value ~= "account" or ns.Inventory.HasAccountBank(), game .. ": no account bank pill")
    if seg.value == "mail" then seg:Click() end
  end
  assert(w.List.data[1] and w.List.data[1].itemID == 2589 and w.List.data[1].count == 4, game .. ": the mailbox")
  SlashCmdList["AUCTIONDETONATOR"]("inventory")
  assert(not w:IsShown(), game .. ": closed")
  me.mail = savedMail
  ns.Vault.Show()
  local v = ns.Vault.GetFrame()
  v.View.segments[4]:Click()
  assert(v.Ledger:IsShown(), game .. ": the ledger view")
  v.View.segments[1]:Click()
  v:Hide()
end

-- Repairs on TBC and Classic Era: the same calls; Classic Era has no guild bank.
function ClassicRepair(game)
  local saved = { RepairAllItems, CanMerchantRepair, GetRepairAllCost, CanGuildBankRepair }
  local cost, calls = 800, {}
  function RepairAllItems(guild) calls[#calls + 1] = guild and "guild" or "own" cost = 0 end
  function CanMerchantRepair() return true end
  function GetRepairAllCost() return cost, cost > 0 end
  if ERA then CanGuildBankRepair = nil else function CanGuildBankRepair() return false end end
  ns.Config.Set("autoRepair", true)
  ns.Config.Set("repairGuildFirst", true)
  FireGameEvent("MERCHANT_SHOW")
  RunPending()
  assert(#calls == 1 and calls[1] == "own", game .. ": repaired with your gold (no guild bank to pay)")
  assert(ChatHas(string.format(ns.L["REPAIR_DONE"], ns.Util.FormatMoney(800))), game .. ": the cost in the chat")
  FireGameEvent("MERCHANT_CLOSED")
  ns.Config.Set("autoRepair", false)
  ns.Config.Set("repairGuildFirst", false)
  RepairAllItems, CanMerchantRepair, GetRepairAllCost, CanGuildBankRepair = saved[1], saved[2], saved[3], saved[4]
end

if TBC then
  -- TBC Anniversary: on, with the old auction house, a market per realm, 12/24/48 hours, our own
  -- Auction Detonator window over the old one (no AuctionHouseFrame), and the Professions screen.
  assert(ns.enabled and ns.Compat.GetFlavor() == "tbc" and ns.Compat.IsSupported(), "TBC: on")
  assert(ns.AH == ns.AHLegacy, "TBC: the old auction house")
  assert(ns.Compat.GetMarketKey() == "US:tbc:pvp:Horde", "TBC market: " .. ns.Compat.GetMarketKey())
  assert(ns.Compat.DURATION_HOURS[1] == 12 and ns.Compat.DURATION_HOURS[3] == 48, "TBC: 12/24/48 hours")
  ClassicProfessions("TBC")
  ClassicDisenchant("TBC")
  ClassicDeposits("TBC", { 15, 30, 60 })
  -- As the game took it: 140 Runecloth (vendor 4s) for 24 hours, 1g 68s (the owner's prints, 01/11/2026).
  do
    local savedVendor = ns.Compat.GetVendorPrice
    ns.Compat.GetVendorPrice = function() return 400 end
    assert(ns.Compat.EstimateDeposit(14047, 2, 140) == 16800, "TBC: what the game charged")
    ns.Compat.GetVendorPrice = savedVendor
  end
  AuctionHouseFrame = nil
  AuctionFrame = CreateFrame("Frame", "AuctionFrame", UIParent) -- the old auction house window
  AuctionFrame:Show()
  FireGameEvent("AUCTION_HOUSE_SHOW")
  RunPending()
  local shell = _G.AuctionDetonatorShell
  -- Only our window, also with the docked window saved before (/adeto window, a blocked action):
  -- the game's window never shows next to it.
  assert(ns.Tabs.GetMode() == "shell", "TBC: always our window")
  do
    assert(ns.ahOpen and shell and shell:IsShown() and ns.Tabs.IsOurUI(), "TBC: our Auction Detonator window, as in Forever")
    assert(AuctionFrame:GetAlpha() == 0 and not _G.AuctionDetonatorWindow, "TBC: the old window hides under it")
    ns.Tabs.Show("buy")
    assert(ns.Tabs.CurrentScreen() == "buy", "TBC: Buy")
    SharedListChecks("TBC")
    ns.Tabs.UseOurUI(false)
    assert(not shell:IsShown() and AuctionFrame:GetAlpha() == 1 and ns.Tabs.OurUIButton, "TBC: WoW UI, with our button")
    ns.Tabs.Show("sell")
    assert(shell:IsShown() and ns.Tabs.CurrentScreen() == "sell", "TBC: back in our window")
    -- Sell opens with nothing picked; a pick shows a deposit, never a "?".
    local sf = ns.SellTab.frame
    assert(not sf.Details:IsShown() and sf.Empty:IsShown() and sf.Empty.Title:GetText() == ns.L["SELL_PICK_TITLE"],
      "TBC: nothing picked")
    ns.SellTab.Select(1)
    assert(sf.Details:IsShown() and not sf.Empty:IsShown(), "TBC: a pick shows the details")
    assert(not sf.Details.Deposit:GetText():find("?", 1, true), "TBC: " .. sf.Details.Deposit:GetText())
    ns.Tabs.Show("professions") -- falls back to the first screen
    FireGameEvent("AUCTION_HOUSE_CLOSED")
    RunPending()
    assert(not shell:IsShown() and AuctionFrame:GetAlpha() == 1, "TBC: closed, the game's window as it was")
    -- A block blamed on us does not switch to the docked window.
    FireGameEvent("ADDON_ACTION_BLOCKED", "AuctionDetonator", "PlaceAuctionBid()")
    assert(ns.Config.Get("windowMode") ~= "window" or WINDOW_MODE, "TBC: a block keeps our window")
    -- /adeto window: our window again, never the docked one.
    AuctionFrame:Show()
    FireGameEvent("AUCTION_HOUSE_SHOW")
    RunPending()
    ns.Tabs.UseOurUI(false)
    SlashCmdList["AUCTIONDETONATOR"]("window")
    assert(shell:IsShown() and ns.Tabs.IsOurUI() and ns.Config.Get("windowMode") == "tabs", "TBC: /adeto window")
    assert(not _G.AuctionDetonatorWindow and AuctionFrame:GetAlpha() == 0, "TBC: no docked window")
    FireGameEvent("AUCTION_HOUSE_CLOSED")
    RunPending()
  end
  ClassicFeatureToggle("TBC")
  ClassicInventory("TBC")
  ClassicRepair("TBC")
  AuctionFrame = nil
  print("ALL OK (TBC, " .. loaded .. " files)")
  os.exit(0)
end
if ERA then
  -- Classic Era (and its Hardcore and Season of Discovery realms): on, with the old auction house, a
  -- market per realm, 2/8/24 hours, the 1.12 vendor and disenchant tables, its own window, the
  -- Professions screen, and a word for a Self-Found character.
  assert(ns.enabled and ns.Compat.GetFlavor() == "era" and ns.Compat.IsSupported(), "Era: on")
  assert(not ns.Compat.IsTBC() and not ns.Compat.IsForever(), "Era is neither TBC nor Forever")
  assert(ns.AH == ns.AHLegacy, "Era: the old auction house")
  assert(ns.Compat.GetMarketKey() == "US:era:pvp:Horde", "Era market: " .. ns.Compat.GetMarketKey())
  assert(ns.Compat.GetOtherFactionMarketKey() == "US:era:pvp:Alliance", "Era: the other faction")
  assert(ns.Compat.DURATION_HOURS[1] == 2 and ns.Compat.DURATION_HOURS[3] == 24, "Era: 2/8/24 hours")
  assert(ns.VendorData and ns.Disenchant and ns.Disenchant.Supported(), "Era: the 1.12 tables are on")
  ClassicProfessions("Era")
  ClassicDisenchant("Era")
  ClassicDeposits("Era", { 5, 20, 60 })
  assert(not ChatHas(ns.L["SELF_FOUND"]), "a normal character: no Self-Found word")
  C_PlayerInfo = C_PlayerInfo or {}
  C_PlayerInfo.IsSelfFoundActive = function() return true end
  FireGameEvent("PLAYER_LOGIN")
  assert(ns.Compat.IsSelfFound() and ChatHas(ns.L["SELF_FOUND"]), "Self-Found: the addon says why there is no AH")
  C_PlayerInfo.IsSelfFoundActive = function() return false end
  AuctionHouseFrame = nil
  AuctionFrame = CreateFrame("Frame", "AuctionFrame", UIParent) -- the old auction house window
  AuctionFrame:Show()
  FireGameEvent("AUCTION_HOUSE_SHOW")
  RunPending()
  local shell = _G.AuctionDetonatorShell
  -- Only our window, also with the docked window saved before (/adeto window, a blocked action):
  -- the game's window never shows next to it.
  assert(ns.Tabs.GetMode() == "shell", "Era: always our window")
  do
    assert(ns.ahOpen and shell and shell:IsShown() and ns.Tabs.IsOurUI(), "Era: our Auction Detonator window, as in Forever")
    assert(AuctionFrame:GetAlpha() == 0 and not _G.AuctionDetonatorWindow, "Era: the old window hides under it")
    ns.Tabs.Show("buy")
    assert(ns.Tabs.CurrentScreen() == "buy", "Era: Buy")
    SharedListChecks("Era")
    ns.Tabs.UseOurUI(false)
    assert(not shell:IsShown() and AuctionFrame:GetAlpha() == 1 and ns.Tabs.OurUIButton, "Era: WoW UI, with our button")
    ns.Tabs.Show("sell")
    assert(shell:IsShown() and ns.Tabs.CurrentScreen() == "sell", "Era: back in our window")
    -- Sell opens with nothing picked; a pick shows a deposit, never a "?".
    local sf = ns.SellTab.frame
    assert(not sf.Details:IsShown() and sf.Empty:IsShown() and sf.Empty.Title:GetText() == ns.L["SELL_PICK_TITLE"],
      "Era: nothing picked")
    ns.SellTab.Select(1)
    assert(sf.Details:IsShown() and not sf.Empty:IsShown(), "Era: a pick shows the details")
    assert(not sf.Details.Deposit:GetText():find("?", 1, true), "Era: " .. sf.Details.Deposit:GetText())
    ns.Tabs.Show("buy")
    ns.Tabs.Show("alerts")
    assert(ns.AlertsTab.frame:IsVisible() and not ns.BuyHub.frame:IsVisible(), "Era: Alerts alone, no Buy under it")
    ns.BuyHub.frame:Show() -- something shows Buy while Alerts is picked: it hides again
    assert(not ns.BuyHub.frame:IsShown(), "Era: one screen at a time")
    ns.Tabs.Show("professions") -- falls back to the first screen
    FireGameEvent("AUCTION_HOUSE_CLOSED")
    RunPending()
    assert(not shell:IsShown() and AuctionFrame:GetAlpha() == 1, "Era: closed, the game's window as it was")
    -- A block blamed on us does not switch to the docked window.
    FireGameEvent("ADDON_ACTION_BLOCKED", "AuctionDetonator", "PlaceAuctionBid()")
    assert(ns.Config.Get("windowMode") ~= "window" or WINDOW_MODE, "Era: a block keeps our window")
    -- /adeto window: our window again, never the docked one.
    AuctionFrame:Show()
    FireGameEvent("AUCTION_HOUSE_SHOW")
    RunPending()
    ns.Tabs.UseOurUI(false)
    SlashCmdList["AUCTIONDETONATOR"]("window")
    assert(shell:IsShown() and ns.Tabs.IsOurUI() and ns.Config.Get("windowMode") == "tabs", "Era: /adeto window")
    assert(not _G.AuctionDetonatorWindow and AuctionFrame:GetAlpha() == 0, "Era: no docked window")
    FireGameEvent("AUCTION_HOUSE_CLOSED")
    RunPending()
  end
  ClassicFeatureToggle("Era")
  ClassicInventory("Era")
  ClassicRepair("Era")
  AuctionFrame = nil
  print("ALL OK (Era, " .. loaded .. " files)")
  os.exit(0)
end
assert(AuctionDetonator == ns and ns.enabled, "addon should be enabled on Forever")
MARKET = "US:pvp:Horde"
OTHER_MARKET = "US:pvp:Alliance"
assert(ns.Compat.GetMarketKey() == MARKET, "market key wrong: " .. ns.Compat.GetMarketKey())
assert(ns.Compat.GetFlavor() == "forever" and ns.Compat.DURATION_HOURS[3] == 24, "Forever: 2/8/24 hours")
assert(AUCTIONDETONATOR_CONFIG.priceMode == nil and AUCTIONDETONATOR_CONFIG.openOnSell == true, "no price modes")
assert(settingsCategory and settingsCategory.name == "Auction Detonator", "options page not registered")
-- 0.10.1: our windows (auction house and mailbox) are the default, also for saved options of before.
assert(AUCTIONDETONATOR_CONFIG.ourUI == true and AUCTIONDETONATOR_CONFIG.mailUI == true
  and AUCTIONDETONATOR_CONFIG.uiDefaults == 1, "our windows are the default")
do
  local saved = AUCTIONDETONATOR_CONFIG
  local old = { ourUI = false, mailUI = false, openOnSell = true }
  ns.Config.Init(old)
  assert(old.ourUI == true and old.mailUI == true and old.uiDefaults == 1, "old options: our windows once")
  old.ourUI = false
  ns.Config.Init(old)
  assert(old.ourUI == false, "WoW UI picked after that: kept")
  ns.Config.Init(saved)
end
-- The tests below start in the game's windows and turn ours on where they test them.
AUCTIONDETONATOR_CONFIG.ourUI, AUCTIONDETONATOR_CONFIG.mailUI = false, false

step("/adeto")
SlashCmdList["AUCTIONDETONATOR"]("")
assert(ChatHas(string.format(ns.L["STATUS_MARKET"], MARKET)), "status shows the market")
SlashCmdList["AUCTIONDETONATOR"]("debug")
assert(AUCTIONDETONATOR_CONFIG.debug == true)
SlashCmdList["AUCTIONDETONATOR"]("bogus")
assert(ns.Market.StartSummary(true) == false, "scan must refuse when the AH is closed")

---------------------------------------------------------------- engine unit tests
ns.Compat.priceStepForTests = 1 -- most tests below use copper prices; whole silver is tested on its own
-- WoW: Forever posts AT the cheapest price (05/11/2026); the tests below were written for 1c under:
-- they keep it, and "pricing: WoW: Forever matches the cheapest" tests the real rule.
assert(ns.Compat.MatchesCheapest() == ns.Compat.IsForever(), "Forever matches, the old auction house undercuts")
ns.Compat.matchCheapestForTests = false
step("pricing: WoW: Forever matches the cheapest")
do
  local P = ns.Pricing
  ns.Compat.matchCheapestForTests = true
  local m = P.Suggest({ mode = "normal", listings = { { unitPrice = 500, quantity = 3 } }, vendor = 10 })
  assert(m.unitPrice == 500, "the same price as the cheapest, got " .. tostring(m.unitPrice))
  m = P.Suggest({ mode = "fast", listings = { { unitPrice = 100, quantity = 1 } }, median = 1000 })
  assert(m.unitPrice == 100, "fast: the same price too")
  m = P.Suggest({ mode = "normal", listings = { { unitPrice = 8999, quantity = 1 } }, step = 100 })
  assert(m.unitPrice == 8900, "whole silver: never over the cheapest, got " .. tostring(m.unitPrice))
  m = P.Suggest({ mode = "normal", listings = { { unitPrice = 100, quantity = 5, mine = true, mineQuantity = 5 },
    { unitPrice = 120, quantity = 10 } } })
  assert(m.unitPrice == 120, "yours skipped: the next seller's price")
  -- Recycle: the same price as yours is not an undercut; a raise goes to the next seller's price.
  local savedValue = ns.DB.ReliableValue
  ns.DB.ReliableValue = function() return 2000, nil, true end
  local auction = { unitPrice = 1000, quantity = 1, itemID = 2589, isCommodity = true }
  assert(ns.Recycle.Classify(auction, { { unitPrice = 1000, quantity = 3 } }) == "ok", "the same price: OK")
  assert(ns.Recycle.Classify(auction, { { unitPrice = 999, quantity = 3 } }) == "undercut", "under yours: undercut")
  local status = ns.Recycle.Classify(auction, { { unitPrice = 1500, quantity = 3 } })
  assert(status == "raise" and auction.raiseTo == 1500, "raise to the next seller: " .. tostring(auction.raiseTo))
  ns.DB.ReliableValue = savedValue
  -- Ahead of yours: the units other sellers ask less for, and in how many listings. The same price
  -- and a higher one are not ahead; your own units and a bid-only listing never count.
  do
    local listings = {
      { unitPrice = 700, quantity = 5 },
      { unitPrice = 800, quantity = 10, mine = true, mineQuantity = 4 },
      { unitPrice = 900, quantity = 3, bidOnly = true },
      { unitPrice = 950, quantity = 2, mine = true, mineQuantity = 2 },
      { unitPrice = 1000, quantity = 7 },
      { unitPrice = 1200, quantity = 9 },
    }
    local units, rows = P.Ahead(listings, 1000)
    assert(units == 11 and rows == 2, "5 + 6 units of others under 1000, in 2 listings: " .. tostring(units) .. "/" .. tostring(rows))
    units, rows = P.Ahead(listings, 700)
    assert(units == 0 and rows == 0, "the cheapest: nobody ahead")
    assert(P.Ahead(nil, 1000) == nil and P.Ahead(listings, 0) == nil, "nothing to compare: unknown")
    local mine = { unitPrice = 1000, quantity = 1, itemID = 2589, isCommodity = true }
    assert(ns.Recycle.Classify(mine, listings) == "undercut" and mine.ahead == 11 and mine.aheadListings == 2,
      "an undercut auction knows how many are ahead")
    ns.Recycle.Classify(mine, { { unitPrice = 1000, quantity = 3 } })
    assert(mine.ahead == 0, "the same price: nobody ahead")
    assert(ns.Recycle.Classify(mine, nil) == "unknown" and mine.ahead == nil, "no listings read: unknown")
    local bidOnly = { unitPrice = 0, quantity = 1, itemID = 2589 }
    ns.Recycle.Classify(bidOnly, listings)
    assert(bidOnly.ahead == nil, "no buyout price: nothing to compare")
    -- Kerpeth's auctions (15/11/2026): the game lists the rows in the order they sell, and the rows
    -- above "You" at your price sell first. 2g 50s: 4 ahead (was 0); 2g 91s 99c: 28 (was 24).
    local kerpeth = ns.ItemSearch.SortListings({
      { unitPrice = 29199, quantity = 45 },
      { unitPrice = 25000, quantity = 4 },
      { unitPrice = 25000, quantity = 1, mine = true, mineQuantity = 1, auctionID = 11 },
      { unitPrice = 25000, quantity = 14 },
      { unitPrice = 27500, quantity = 6 },
      { unitPrice = 29199, quantity = 4 },
      { unitPrice = 29199, quantity = 1, mine = true, mineQuantity = 1, auctionID = 22 },
    })
    -- Sorted by price, and at one price in the order the game gave (the 45 came first in the read,
    -- so they stay above the 4 at 2g 91s 99c here; Kerpeth's game listed them last).
    assert(kerpeth[1].quantity == 4 and kerpeth[2].mine and kerpeth[3].quantity == 14, "the game's order at 2g 50s")
    kerpeth = ns.ItemSearch.SortListings({
      { unitPrice = 25000, quantity = 4 },
      { unitPrice = 25000, quantity = 1, mine = true, mineQuantity = 1, auctionID = 11 },
      { unitPrice = 25000, quantity = 14 },
      { unitPrice = 27500, quantity = 6 },
      { unitPrice = 29199, quantity = 4 },
      { unitPrice = 29199, quantity = 1, mine = true, mineQuantity = 1, auctionID = 22 },
      { unitPrice = 29199, quantity = 45 },
    })
    units, rows = P.Ahead(kerpeth, 25000, 11)
    assert(units == 4 and rows == 1, "2g 50s: the 4 listed above yours: " .. units)
    units = P.Ahead(kerpeth, 29199, 22)
    assert(units == 28, "2g 91s 99c: 4 + 14 + 6 cheaper and 4 at your price above yours: " .. units)
    assert(P.Ahead(kerpeth, 29199) == 28, "no auction ID: your first row at that price")
    local k = { unitPrice = 25000, quantity = 1, itemID = 2589, isCommodity = true, auctionID = 11 }
    ns.Recycle.Classify(k, kerpeth)
    assert(k.ahead == 4, "My Auctions says 4 for the 2g 50s one")
    -- A new auction goes behind the ones already at its price.
    assert(P.UnitsAhead(kerpeth, 25000) == 18, "a new post at 2g 50s: the 4 and the 14 are ahead")
  end
  -- The old auction house (TBC, Classic Era): 1c under.
  ns.Compat.matchCheapestForTests = false
  assert(P.Suggest({ mode = "normal", listings = { { unitPrice = 500, quantity = 3 } } }).unitPrice == 499, "old AH: 1c under")
end
-- A new game: every sale seen on one day (05/11/2026: the Sniper showed nothing). One day counts when
-- the Sell screen trusts it, it sells now, and never over the last hours of scans.
do
  local DB, O = ns.DB, ns.Opportunities
  local saved = { DB.GetMarketValue, DB.ReliableValue, DB.SoldLast24h, DB.GetSamples, DB.HasVariants }
  local days, reliable, sold24, samples = 1, true, 4, { { price = 900 }, { price = 950 }, { price = 1000 } }
  DB.GetMarketValue = function() return 1200, days end
  DB.ReliableValue = function() return 1200, days, reliable end
  DB.SoldLast24h = function() return sold24 end
  DB.GetSamples = function() return samples end
  DB.HasVariants = function() return false end
  local value, young = O.MarketFor(7777, 0)
  assert(value == 950 and young, "one day: never over the middle of the recent scans, got " .. tostring(value))
  days = 2
  assert(O.MarketFor(7777, 0) == 1200, "two days: the sold value")
  days, reliable = 1, false
  assert(O.MarketFor(7777, 0) == nil, "one day the Sell screen does not trust (one sale, maybe a troll): none")
  reliable, sold24 = true, 0
  assert(O.MarketFor(7777, 0) == nil, "nothing left the auction house in 24 hours: none")
  sold24, samples = 4, { { price = 900 } }
  assert(O.MarketFor(7777, 0) == nil, "too few scans to know today's price: none")
  DB.GetMarketValue, DB.ReliableValue, DB.SoldLast24h, DB.GetSamples, DB.HasVariants =
    saved[1], saved[2], saved[3], saved[4], saved[5]
end
step("pricing engine")
local P = ns.Pricing
assert(P.VendorFloor(95) == 100, "vendor floor must cover the 5% cut")
assert(P.VendorFloor(nil) == 1)
local L1 = { { unitPrice = 100, quantity = 5, mine = true, mineQuantity = 5 }, { unitPrice = 120, quantity = 10 } }
local cheapest, mineFirst = P.CheapestOther(L1)
assert(cheapest == 120 and mineFirst == true, "own cheapest listing must be skipped")
assert(P.UnitsAhead(L1, 130) == 10)
local s = P.Suggest({ mode = "fast", listings = { { unitPrice = 500, quantity = 3 } }, vendor = 10 })
assert(s.unitPrice == 499 and not s.floorHit)
s = P.Suggest({ mode = "fast", listings = { { unitPrice = 50, quantity = 3 } }, vendor = 100 })
assert(s.unitPrice == 49 and s.belowVendor and s.sellToVendor, "1c under the cheapest; the vendor only warns")
-- "The market is under the vendor price" is about what is on sale (26/11/2026, Jamil's Plans:
-- Frostguard: 47g 88s 88c the cheapest on sale, a 2g vendor, and the red line said a vendor pays
-- more). It sold for about 2g, so every listing counted as a troll, and the 2g of the history was
-- compared with the vendor. On sale over the vendor: the market is not under it; far over what it
-- sells for is the other warning.
s = P.Suggest({ mode = "normal", vendor = 20000, market = 22068, reliable = true, median = 20000,
  listings = { { unitPrice = 478888, quantity = 4 }, { unitPrice = 488888, quantity = 2 }, { unitPrice = 2508888, quantity = 1 } } })
assert(s.listed == 478888 and s.trollSkipped and s.farAbove, "47g on sale, sold for 2g: far above")
assert(not s.sellToVendor, "47g on sale and a 2g vendor: the market is not under the vendor price")
-- Nothing on sale: what the scans saw is all there is, and it is under what a vendor pays after the cut.
s = P.Suggest({ mode = "normal", vendor = 20000, market = 20068, reliable = true, median = 20000, listings = {} })
assert(s.sellToVendor, "nothing on sale and it sold for 2g: a 2g vendor pays more")
-- On sale under the vendor floor, the history over it: the market on sale is under the vendor.
s = P.Suggest({ mode = "normal", vendor = 20000, market = 30000, reliable = true, median = 30000,
  listings = { { unitPrice = 19000, quantity = 30 } } })
assert(s.listed == 19000 and s.sellToVendor, "1g 90s on sale and a 2g vendor: a vendor pays more")
-- A bait is not the market: one unit at 1c under a 5g listing, and a vendor that pays 1s.
s = P.Suggest({ mode = "normal", vendor = 100, market = 50000, reliable = true, median = 50000,
  listings = { { unitPrice = 1, quantity = 1 }, { unitPrice = 50000, quantity = 8 } } })
assert(s.listed == 1 and s.baitSkipped and not s.sellToVendor, "a 1c bait under a 5g market: the market is not under the vendor")
s = P.Suggest({ mode = "normal", listings = { { unitPrice = 100, quantity = 1 } }, median = 1000 })
assert(s.unitPrice == 99, "normal mode follows the cheapest too")
s = P.Suggest({ mode = "fast", listings = { { unitPrice = 100, quantity = 1 } }, median = 1000 })
assert(s.unitPrice == 99, "fast mode chases the dump")
s = P.Suggest({ mode = "profit", listings = { { unitPrice = 800, quantity = 1 } }, median = 1000 })
assert(s.unitPrice == 1000, "profit mode lists at the median")
s = P.Suggest({ mode = "normal", vendor = 20 })
assert(s.unitPrice == 60 and s.source == "vendor", "no data: 3x vendor")
s = P.Suggest({ mode = "normal" })
assert(s.unitPrice == nil, "no data at all: no price")
assert(P.Net(1000) == 950)
-- Safety guard: a 1 copper bait is ignored; never under half of the market value.
s = P.Suggest({ mode = "fast", listings = { { unitPrice = 1, quantity = 2 }, { unitPrice = 190, quantity = 10 } }, market = 200 })
assert(s.unitPrice == 189 and s.baitSkipped and s.guard == 100, "the bait must be ignored, got " .. tostring(s.unitPrice))
s = P.Suggest({ mode = "fast", listings = { { unitPrice = 1, quantity = 2 } }, latest = 1, market = 200 })
assert(s.unitPrice == 199 and s.baitSkipped, "only baits: list just under the market value")
s = P.Suggest({ mode = "fast", listings = { { unitPrice = 80, quantity = 2 } }, market = 200, median = 70 })
assert(s.unitPrice >= 100 and s.guard == 100, "a price from the history: never under the guard")
-- Many units at a low price are the real price, never a bait.
s = P.Suggest({ mode = "fast", listings = { { unitPrice = 80, quantity = 5 } }, market = 200 })
assert(s.unitPrice == 79 and not s.baitSkipped, "5 units at 80c: 79c")
-- The three items of 18/10/2026. Iron Ore: 78 at 6s 90c, the market value was 23s 12c (a spike).
s = P.Suggest({ mode = "normal", market = 2312, median = 589, vendor = 150,
  listings = { { unitPrice = 690, quantity = 78 }, { unitPrice = 699, quantity = 83 }, { unitPrice = 799, quantity = 1 } } })
assert(s.unitPrice == 689, "Iron Ore: 6s 89c, got " .. tostring(s.unitPrice))
-- Lesser Moonstone: 244 at 6s, a vendor pays 6s: 5s 99c, with the vendor warning.
s = P.Suggest({ mode = "normal", market = 599, median = 599, vendor = 600,
  listings = { { unitPrice = 600, quantity = 244 }, { unitPrice = 700, quantity = 1 } } })
assert(s.unitPrice == 599 and s.belowVendor and s.sellToVendor, "Lesser Moonstone: 5s 99c, got " .. tostring(s.unitPrice))
-- Shredder Operating Manual - Page 7: 10 auctions at 4s on a 9s market: 3s 99c.
s = P.Suggest({ mode = "normal", market = 900, median = 900, vendor = 62,
  listings = { { unitPrice = 400, quantity = 10 }, { unitPrice = 600, quantity = 1 }, { unitPrice = 900, quantity = 1 } } })
assert(s.unitPrice == 399, "Shredder page: 3s 99c, got " .. tostring(s.unitPrice))
-- The market value is what SOLD: units that left between two scans sold at the cheapest price.
do
  local id, t = 2771, time() - 86400
  ns.DB.GetItems()[id] = nil
  -- Every hour 5 units sell at 6s; then the cheap ones are gone and only dear ones stay, unsold.
  for i = 0, 6 do ns.DB.SetSeen(id, 600, 50 - i * 5, t + i * 3600) end
  for i = 7, 10 do ns.DB.SetSeen(id, 4622, 3, t + i * 3600) end
  local value, days = ns.DB.GetMarketValue(id)
  assert(value == 600 and days >= 1, "only dear listings left: the market value stays 6s, got " .. tostring(value))
  local sold, units = ns.DB.GetSold(id)
  assert(sold == 600 and units == 47, "47 units sold at 6s (50 on sale, 3 dear ones left), got " .. tostring(units))
  local chartUnits = 0
  for _, row in ipairs(ns.DB.GetHistoryRows(id, 7)) do
    if row then
      assert(row.avg == 600, "the chart shows the sold price")
      chartUnits = chartUnits + row.qty
    end
  end
  assert(chartUnits == 47, "the chart shows what sold")
  ns.DB.GetItems()[id] = nil
  -- A mount listed at 30x its price that nobody buys is no market value.
  local mount = 2772
  ns.DB.GetItems()[mount] = nil
  for i = 0, 5 do ns.DB.SetSeen(mount, 3000000, 1, t + i * 3600) end
  assert(ns.DB.GetMarketValue(mount) == nil, "a listed price nobody pays is not the market value")
  -- Your own sale (from the mail) is a sale for sure.
  assert(ns.DB.AddSale(mount, 100000, 1, t))
  assert(ns.DB.GetMarketValue(mount) == 100000, "your own sale sets the value")
  -- The only listing vanishing (sold or expired: unknown) is not counted.
  ns.DB.GetItems()[mount] = nil
  ns.DB.SetSeen(mount, 3000000, 2, t)
  ns.DB.SetSeen(mount, 3000000, 0, t + 3600)
  ns.DB.SetSeen(mount, 3000000, 0, t + 7200)
  assert(ns.DB.GetMarketValue(mount) == nil, "nothing left on sale: no sale counted")
  ns.DB.GetItems()[mount] = nil
end
assert(P.Guard(nil, 200) == 100 and P.Guard(nil, nil) == nil)
-- Whole silver (WoW: Forever): 5s 78c is beaten by 5s, never by 5s 77c.
s = P.Suggest({ mode = "fast", listings = { { unitPrice = 578, quantity = 3 } }, step = 100 })
assert(s.unitPrice == 500, "silver step: 5s 78c -> 5s, got " .. tostring(s.unitPrice))
s = P.Suggest({ mode = "fast", listings = { { unitPrice = 600, quantity = 3 } }, step = 100 })
assert(s.unitPrice == 500, "silver step: 6s -> 5s")
s = P.Suggest({ mode = "fast", listings = { { unitPrice = 50, quantity = 3 } }, vendor = 100, step = 100 })
assert(s.unitPrice == 50 and s.belowVendor, "silver step under 1s: the cheapest itself, the vendor only warns")
s = P.Suggest({ mode = "fast", listings = { { unitPrice = 40, quantity = 3 } }, step = 100 })
assert(s.unitPrice == 40, "silver step: never 1s over a 40c listing (Basic Campfire Kit)")
s = P.Suggest({ mode = "fast", latest = 40, step = 100 })
assert(s.unitPrice == 100, "silver step, no listing now: 1 silver at least")
assert(ns.Compat.RoundPrice(578, false, 100) == 500 and ns.Compat.RoundPrice(578, true, 100) == 600)
-- Leaded Vial: 129 at 74c, 120 at 76c, market 89c, vendor 10c. 74c is no bait: 1c under it (73c).
do
  local vials = { { unitPrice = 74, quantity = 129, isCommodity = true }, { unitPrice = 76, quantity = 120, isCommodity = true } }
  s = P.Suggest({ mode = "normal", listings = vials, market = 89, median = 89, vendor = 10, step = 1 })
  assert(s.unitPrice == 73 and not s.baitSkipped and not s.guardHit, "1c under the cheapest, got " .. tostring(s.unitPrice))
  s = P.Suggest({ mode = "normal", listings = vials, market = 89, median = 89, vendor = 10, step = 100 })
  assert(not s.baitSkipped, "whole silver: still no bait")
end
-- Trusted prices (31/10/2026). Star Wood (TBC): one seller had 21 at 700g (a vendor sells it for
-- 45s), then 1 at 700g 1c. The 20 gone were a cancel and a relist, never 20 sold at 700g; the
-- Sell screen said "700g, just under the cheapest, chance High". A function: the main chunk is at
-- its 200 locals.
;(function()
  local items, wood, t = ns.DB.GetItems(), 11291, time() - 5 * 3600
  AUCTIONDETONATOR_DB.vendorBuy = AUCTIONDETONATOR_DB.vendorBuy or {} -- the vendors you opened
  local savedData, savedBuy, savedLegacy = ns.VendorData, AUCTIONDETONATOR_DB.vendorBuy[wood], ns.AH.legacy
  local troll = { { unitPrice = 7000001, quantity = 1 } }
  local function Scans()
    items[wood] = nil
    ns.DB.SetSeen(wood, 7000000, 21, t)
    ns.DB.SetSeen(wood, 7000001, 1, t + 1800)
    ns.DB.SetSeen(wood, 7000001, 1, t + 3600)
  end
  -- The Sell screen's price and chance for the wood (UI/SellTab.lua asks the same).
  local function Priced()
    local value, _, reliable = ns.DB.ReliableValue(wood)
    local s = P.Suggest({ mode = "normal", listings = troll, latest = ns.DB.GetLatest(wood),
      median = ns.DB.GetMedian7d(wood), market = value, reliable = reliable, vendorBuy = ns.DB.VendorBuy(wood) })
    local _, chance = ns.Duration.Choose({ mode = "normal", unitsAhead = P.UnitsAhead(troll, s.unitPrice or 0),
      totalUnits = 1, daysSeen = 1, price = s.unitPrice, reference = value, reliable = reliable,
      perDay = ns.DB.SalesPerDay(wood) })
    return s, chance, value, reliable
  end
  -- No vendor known (TBC before you visit one): the drop may be a sale, but one sale proves nothing.
  ns.VendorData, AUCTIONDETONATOR_DB.vendorBuy[wood] = nil, nil
  assert(ns.DB.VendorBuy(wood) == nil, "no vendor known")
  Scans()
  local s, chance, value, reliable = Priced()
  assert(value and not reliable, "one drop of a lone seller: no trusted value")
  assert(s.unitPrice == nil and s.unreliable, "one seller, no real sales: no price, got " .. tostring(s.unitPrice))
  assert(chance == "low", "a value that proves nothing: chance Low, got " .. tostring(chance))
  local sold, _, unconfirmed = ns.DB.GetLastSold(wood)
  assert(sold == 7000000 and unconfirmed, "the last sale says it is unconfirmed")
  -- A vendor sells it for 45s, always in stock: nobody pays 700g, no sale, at most the vendor's price.
  AUCTIONDETONATOR_DB.vendorBuy[wood] = 4500
  Scans()
  assert(ns.DB.GetMarketValue(wood) == nil and ns.DB.GetLastSold(wood) == nil, "700g for 45s wood: no sale")
  s, chance, value = Priced()
  assert(value == nil, "no market value")
  assert(s.unitPrice and s.unitPrice > 0 and s.unitPrice <= 4500 and s.trollSkipped and s.source == "vendorBuy",
    "at most the vendor's price, got " .. tostring(s.unitPrice))
  assert(chance ~= "high", "never High, got " .. tostring(chance))
  -- The 1.12 vendor list knows it too (WoW: Forever, Classic Era): the same.
  AUCTIONDETONATOR_DB.vendorBuy[wood] = nil
  ns.VendorData = savedData
  if ns.VendorData then
    assert(ns.DB.VendorBuy(wood) == 4500, "the vendor list: 45s")
    Scans()
    assert(ns.DB.GetMarketValue(wood) == nil, "the vendor list: no sale either")
  end
  -- TBC, Classic Era: the auction of 21 seen gone (bought or cancelled).
  ns.AH.legacy = true
  AUCTIONDETONATOR_DB.vendorBuy[wood] = 4500
  items[wood] = nil
  ns.DB.SetSeen(wood, 7000000, 21, t)
  assert(not ns.DB.AddAuctionSale(wood, 0, 7000000, 21, t + 1800) and ns.DB.GetMarketValue(wood) == nil,
    "TBC: the 700g auction gone is no sale")
  ns.VendorData, AUCTIONDETONATOR_DB.vendorBuy[wood] = nil, nil
  assert(ns.DB.AddAuctionSale(wood, 0, 7000000, 21, t + 1800), "TBC, no vendor known: it may be a sale")
  s, chance = Priced()
  assert(s.unitPrice == nil and s.unreliable and chance == "low", "TBC: but no price from it")
  ns.AH.legacy = savedLegacy
  -- Your own sale (the mail) is never filtered out, even at 700g; the trusted value stays near the vendor's.
  ns.VendorData, AUCTIONDETONATOR_DB.vendorBuy[wood] = savedData, 4500
  items[wood] = nil
  assert(ns.DB.AddSale(wood, 7000000, 1, t))
  sold, _, unconfirmed = ns.DB.GetLastSold(wood)
  assert(ns.DB.GetMarketValue(wood) == 7000000 and sold == 7000000 and not unconfirmed, "a sale of yours always counts")
  value, _, reliable = ns.DB.ReliableValue(wood)
  assert(value == 5400 and reliable, "trusted, never over 1.2x the vendor's price, got " .. tostring(value))
  items[wood] = nil

  -- A real 1g market, sold on 3 days, and a lone 700g listing now: about 1g, the troll skipped.
  local id = 9301
  items[id] = nil
  for day = 3, 1, -1 do
    for i = 0, 3 do
      ns.DB.SetSeen(id, 10000, 40 - i * 5, time() - day * 86400 + i * 1800)
    end
  end
  value, _, reliable = ns.DB.ReliableValue(id)
  assert(value == 10000 and reliable, "sold on 3 days: trusted, got " .. tostring(value))
  s = P.Suggest({ mode = "normal", listings = { { unitPrice = 7000000, quantity = 21 } }, latest = ns.DB.GetLatest(id),
    median = ns.DB.GetMedian7d(id), market = value, reliable = reliable })
  assert(s.unitPrice and s.unitPrice >= 9000 and s.unitPrice < 10000 and s.trollSkipped,
    "about 1g, never 700g, got " .. tostring(s.unitPrice))
  items[id] = nil

  -- A cancel and a repost: 13 at 96.91g, then 4 at 70g, on a 20g market. The 9 were no sale at 96.91g.
  id = 9302
  items[id] = nil
  local at = time() - 6 * 3600
  for i = 0, 5 do ns.DB.SetSeen(id, 200000, 30, at + i * 1800) end
  ns.DB.SetSeen(id, 969100, 13, at + 6 * 1800)
  ns.DB.SetSeen(id, 700000, 4, at + 7 * 1800)
  ns.DB.SetSeen(id, 700000, 4, at + 8 * 1800)
  local _, units = ns.DB.GetSold(id)
  assert(ns.DB.GetMarketValue(id) == 200000 and units == 17,
    "only the 17 cheap ones sold, at 20g, got " .. tostring(ns.DB.GetMarketValue(id)) .. " " .. tostring(units))
  items[id] = nil

  -- 1 unit of a 6,316 pile gone while a 164g spike was the cheapest (2.22g usual): no sale.
  id = 9303
  items[id] = nil
  for i = 0, 4 do ns.DB.SetSeen(id, 22200, 6316, at + i * 1800) end
  ns.DB.SetSeen(id, 1640000, 6316, at + 5 * 1800)
  ns.DB.SetSeen(id, 1640000, 6316, at + 6 * 1800)
  ns.DB.SetSeen(id, 1640000, 6315, at + 7 * 1800)
  ns.DB.SetSeen(id, 1640000, 6315, at + 8 * 1800)
  assert(ns.DB.GetMarketValue(id) == nil, "a sliver of a big pile at a spike: no sale, got " .. tostring(ns.DB.GetMarketValue(id)))
  items[id] = nil

  -- Saved data of before: once, the doubtful days go (no sales count then: lowest == highest is one).
  local today = ns.DB.DayIndex(time())
  id = 9304
  items[id] = { d = {}, s = {
    [today - 1] = { 20, 200000, 10000, 10000 },
    [today - 2] = { 10, 100000, 9000, 11000 },
    [today - 3] = { 21, 147000000, 7000000, 7000000 }, -- one "sale" of 21 at 700g: a troll's cancel
  } }
  AUCTIONDETONATOR_DB.vendorBuy[wood] = 4500
  items[wood] = { d = {}, s = {
    [today - 1] = { 5, 100000, 20000, 25000 },               -- 2g each for 45s wood: no sale
    [today - 2] = { 1, 7000000, 7000000, 7000000, 1, 7000000 }, -- yours (the mail): stays
  } }
  ns.GetMarketDB().trustedFix = nil
  assert(ns.DB.FixDoubtfulSales() == 2, "two poisoned days go")
  assert(ns.DB.SoldRows(items[id])[today - 3] == nil and ns.DB.SoldRows(items[id])[today - 1] and ns.DB.SoldRows(items[id])[today - 2], "the troll's day only")
  assert(ns.DB.SoldRows(items[wood])[today - 1] == nil and ns.DB.SoldRows(items[wood])[today - 2], "over 2x the vendor's price; your sale stays")
  assert(ns.DB.FixDoubtfulSales() == 0, "once")
  items[id], items[wood] = nil, nil
  ns.VendorData, AUCTIONDETONATOR_DB.vendorBuy[wood] = savedData, savedBuy
end)()
do
  ns.Compat.priceStepForTests = nil
  local savedCopper = AUCTIONDETONATOR_DB.copper
  AUCTIONDETONATOR_DB.copper = nil
  -- WoW: Forever takes copper (its listings show 74c, 6s 90c), whatever SupportsCopperValues says:
  -- 19s is beaten by 18s 99c, for commodities and for gear.
  fakeAH.copper = false
  assert(ns.Compat.PriceStep(true) == 1 and ns.Compat.PriceStep(false) == 1 and ns.Compat.PriceStep() == 1,
    "Forever: copper steps")
  s = P.Suggest({ mode = "normal", listings = { { unitPrice = 1900, quantity = 3 } } })
  assert(s.unitPrice == 1899, "19s -> 18s 99c, got " .. tostring(s.unitPrice))
  -- A copper post of gear got no answer: whole silver for gear, for a few days. Commodities keep copper.
  ns.Compat.LearnCopper(false, false)
  assert(ns.Compat.PriceStep(false) == 100 and ns.Compat.PriceStep(true) == 1, "gear: whole silver now")
  ns.Compat.LearnCopper(false, true)
  assert(ns.Compat.PriceStep(false) == 1, "a listing with copper seen again: copper again (no answer can be lag)")
  -- Whole silver and the cheapest under 1s: its own price (85c), never 1s over it.
  ns.Compat.LearnCopper(false, false)
  s = P.Suggest({ mode = "normal", commodity = false, listings = { { unitPrice = 85, quantity = 5 } } })
  assert(ns.Compat.PriceStep(false) == 100 and s.unitPrice == 85, "85c on sale: 85c, got " .. tostring(s.unitPrice))
  -- Where a post starts: the cheapest as it is (a bait too), far from the market value only warned.
  s = P.Suggest({ mode = "normal", market = 200, listings = { { unitPrice = 30, quantity = 2 },
    { unitPrice = 200, quantity = 100 } } })
  assert(s.cheapest == (ns.Compat.MatchesCheapest() and 30 or 29) and s.farBelow and not s.farAbove and s.unitPrice ~= 30, "the 30c bait: the start, warned")
  s = P.Suggest({ mode = "normal", market = 200, listings = { { unitPrice = 210, quantity = 5 } } })
  assert(s.cheapest == (ns.Compat.MatchesCheapest() and 210 or 209) and not s.farBelow and not s.farAbove, "near the market value: no warning")
  AUCTIONDETONATOR_DB.copper = savedCopper
  fakeAH.copper = true
end
ns.Compat.priceStepForTests = 1 -- the older tests below use copper prices

step("duration")
local D = ns.Duration
do
  -- A sure sale: units sell every day at the price you ask.
  local function Sure(mode)
    return D.Choose({ mode = mode, unitsAhead = 0, daysSeen = 5, price = 100, reference = 100, perDay = 10 })
  end
  assert(select(1, Sure("normal")) == 2 and select(2, Sure("normal")) == "high")
  assert(select(1, Sure("fast")) == 1)
  assert(select(1, Sure("profit")) == 3)
  -- The listings alone never say "High": nothing proves the item sells (Star Wood: alone at 700g).
  assert(select(2, D.Choose({ mode = "normal", unitsAhead = 0, daysSeen = 5 })) == "medium", "listings only: Medium at most")
  -- WoW: Forever takes at least 1s for each auction: when 24h costs the same as 8h, take 24h.
  local function Sure2(mode, deposits)
    return D.Choose({ mode = mode, unitsAhead = 0, daysSeen = 5, price = 100, reference = 100, perDay = 10,
      deposits = deposits })
  end
  assert(Sure2("normal", { 100, 100, 100 }) == 3, "the same deposit: the longest")
  assert(Sure2("normal", { 100, 100, 300 }) == 2, "24h costs more: 8h stays")
  assert(Sure2("normal", { 100, 200, 200 }) == 3, "24h costs the same as 8h: 24h")
  assert(Sure2("fast", { 100, 100, 100 }) == 1, "Fast keeps the short post")
  assert(Sure2("normal", {}) == 2, "deposits not known: as before")
end
assert(select(2, D.Choose({ mode = "normal", unitsAhead = 500, totalUnits = 600, daysSeen = 1 })) == "low")
-- The chance follows your price against what the item really sells for, and the pace of sales
-- (it said "Medium" at any price when nothing else was on sale).
do
  local function Chance(ctx)
    ctx.mode = "normal"
    return select(2, D.Choose(ctx))
  end
  assert(Chance({ unitsAhead = 0, daysSeen = 1, price = 6000, reference = 6000, perDay = 3 }) == "high", "at the sold price, alone")
  assert(Chance({ unitsAhead = 0, daysSeen = 1, price = 6000, reference = 6000 }) == "medium", "pace unknown: Medium at most")
  assert(Chance({ unitsAhead = 0, price = 6000, reference = 6000, perDay = 3, reliable = false }) == "low",
    "a value that proves nothing (one sale, maybe a troll's cancel): Low")
  assert(Chance({ unitsAhead = 0, daysSeen = 1, price = 20000, reference = 6000 }) == "low", "far over the sold price")
  assert(Chance({ unitsAhead = 0, daysSeen = 1, price = 7000, reference = 6000 }) == "medium", "a bit over it")
  assert(Chance({ unitsAhead = 40, price = 5000, reference = 6000, perDay = 10 }) == "low", "4 days of cheaper units ahead")
  assert(Chance({ unitsAhead = 5, price = 5000, reference = 6000, perDay = 10 }) == "high", "half a day ahead")
  assert(Chance({ unitsAhead = 0, price = 5000, reference = 6000, perDay = 0 }) == "medium", "nothing sells lately")
  assert(Chance({ unitsAhead = 0, daysSeen = 1 }) == "medium", "no sold price: the listings only")
end
assert(ns.Score == nil, "the Gold Nose score is gone (19/10/2026)")

---------------------------------------------------------------- open the AH: tabs + auto scan

step("open the auction house")
-- A screen that breaks half way must not take the other tabs down (Forever beta: only one tab showed).
realAlertsCreate = ns.AlertsTab.Create
ns.AlertsTab.Create = function(parent)
  realAlertsCreate(parent)
  error("test: the alerts screen breaks at the end")
end
chatBefore = #chat
FireGameEvent("AUCTION_HOUSE_SHOW")
RunPending()
ns.AlertsTab.Create = realAlertsCreate
assert(#ns.errors == 1 and ns.errors[1].text:find("alerts screen breaks", 1, true), "the error is kept for /adeto errors")
do
  local said = false
  for i = chatBefore + 1, #chat do
    if chat[i]:find("alerts screen breaks", 1, true) and chat[i]:find("/adeto errors", 1, true) then said = true end
  end
  assert(said, "the chat says what failed")
end
ns.errors[1] = nil
local sellFrame = ns.SellTab.frame
assert(sellFrame and ns.BuyTab.frame, "screens not built")
-- The auction house portrait covers the top left corner: in tabs mode the first row starts after it.
assert(ns.Tabs.LeftInset() == (ns.Tabs.GetMode() == "tabs" and ns.Tabs.PORTRAIT_INSET or 0), "portrait inset")
if WINDOW_MODE then
  assert(ns.Tabs.GetMode() == "window", "plan B window expected")
  assert(#AuctionHouseFrame.Tabs == 3, "window mode must not touch the Blizzard tabs")
  assert(AuctionDetonatorWindow and AuctionDetonatorWindow:IsShown(), "the docked window must open with the AH")
else
  -- WoW: Forever (11/11/2026): our own window only, as in TBC and Classic Era. Nothing of ours lives
  -- in the game's window and nothing is written into its tables: the game read them when the auction
  -- house opened, then opened the bags marked as ours, and blocked the next item used from them.
  assert(ns.Tabs.GetMode() == "shell", "our own window only")
  assert(#AuctionHouseFrame.Tabs == 3, "the game's tab row is the game's: " .. #AuctionHouseFrame.Tabs)
  assert(AuctionHouseFrame.AuctionDetonatorSellFrame == nil, "no screen of ours inside the game's window")
  for name in pairs(AuctionHouseFrameDisplayMode) do
    assert(not tostring(name):find("^AuctionDetonator"), "no display mode of ours in the game's table: " .. tostring(name))
  end
  assert(not AuctionHouseFrame.BuyTab.adetoHidden and not AuctionHouseFrame.SellTab.adetoHidden, "the game's own tabs are untouched")
  for _, child in ipairs({ AuctionHouseFrame:GetChildren() }) do
    assert(child ~= sellFrame and child ~= ns.BuyTab.frame and child ~= ns.Tabs.OurUIButton,
      "nothing of ours is a child of the game's window")
  end
  -- "WoW UI" was picked (this test's saved choice): the game's window as the game made it, and one
  -- button of ours next to it (a frame of its own) to come back.
  assert(AUCTIONDETONATOR_CONFIG.ourUI == false and not ns.Tabs.IsOurUI(), "the game's window is the one in sight")
  assert(AuctionHouseFrame:GetAlpha() ~= 0 and AuctionHouseFrame:IsMouseEnabled(), "untouched")
  assert(not sellFrame:IsShown(), "no screen of ours shows over it")
  assert(ns.Tabs.OurUIButton and ns.Tabs.OurUIButton:IsShown() and ns.Tabs.OurUIButton:GetParent() == UIParent,
    "the come-back button, a frame of its own")
  ns.Tabs.OurUIButton:Click()
  -- Our window is the one in sight; the game's is open, out of sight.
  local shell = ns.Shell.GetFrame()
  assert(shell and shell:IsShown() and ns.Tabs.IsOurUI() and AUCTIONDETONATOR_CONFIG.ourUI == true, "our window opens")
  assert(AuctionHouseFrame:IsShown() and AuctionHouseFrame:GetAlpha() == 0 and not AuctionHouseFrame:IsMouseEnabled(),
    "the game's window: open, unseen, no clicks")
  assert(not (ns.Tabs.OurUIButton and ns.Tabs.OurUIButton:IsShown()), "no come-back button while ours is in sight")
  assert(ns.Tabs.CurrentScreen() == "sell" and sellFrame:IsShown(), "must open on Sell")
  -- A bag item right-clicked: the game's own Sell screen takes it (its code); ours picks the same item.
  ns.Tabs.Show("professions")
  assert(ns.Tabs.CurrentScreen() == "professions" and not sellFrame:IsShown(), "another screen of ours")
  AuctionHouseFrame:SetPostItem({ fakeItemID = 2589 })
  RunPending()
  assert(ns.Tabs.CurrentScreen() == "sell" and ns.SellTab.frame.Details.Name:GetText() == "Linen Cloth",
    "the clicked item opens in our Sell screen")
  assert(AuctionHouseFrame.postItem ~= nil, "the game's window keeps what it did: we only looked")
  -- Ready to collect (10/11/2026): a sold line gives what the whole sale brings; counted once.
  if not ns.Compat.IsLegacyAH() then
    local unit = ns.DB.GetLatest(2589) or 100
    local key = { itemID = 2589 }
    local before = ns.AuctionsTotal.Compute().sold
    owned[#owned + 1] = { auctionID = 7701, itemKey = key, quantity = 20, buyoutAmount = unit * 20, status = 1 }
    local whole = ns.AuctionsTotal.Compute().sold - before
    assert(whole == ns.Pricing.Net(unit * 20), "a sold stack of 20 counts once: " .. whole .. " vs " .. unit * 20)
    owned[#owned] = { auctionID = 7702, itemKey = key, quantity = 20, buyoutAmount = unit, status = 1 }
    local perUnit = ns.AuctionsTotal.Compute().sold - before
    assert(perUnit == ns.Pricing.Net(unit * 20), "a sold line priced per unit: times 20")
    owned[#owned] = nil
  end
end
assert(sellFrame:IsShown(), "sell frame must be shown")
assert(ns.DB.CountItems() >= 1203, "auto scan must fill the DB, got " .. ns.DB.CountItems())
assert(ns.DB.GetLatest(2589) == 120)

---------------------------------------------------------------- sell
step("sell tab: select, price, post with Enter")
local d = sellFrame.Details
-- Sell opens with nothing picked: only a click picks (above, the one in the bags).
if WINDOW_MODE then
  assert(not d:IsShown() and sellFrame.Empty:IsShown(), "nothing picked until you click")
end
ns.SellTab.Select(1)
RunPending()
assert(d:IsShown(), "details must be shown")
assert(d.Name:GetText() ~= "", "an item must be selected")
-- Most valuable first: the sword (90s, seen when it was selected) then the cloth (35 x 120c).
local order = ns.Bags.SortedForSelling(false)
assert(order[1].itemID == 7000 and order[2].itemID == 2589, "order must be by value, got " .. order[1].name)
ns.SellTab.Select(2)
RunPending()
local firstName = d.Name:GetText()
assert(firstName == "Linen Cloth", "selected item should be Linen Cloth, got " .. firstName)
assert(d.Price:GetCopper() == 119, "normal mode: 1c under the cheapest other (120), got " .. d.Price:GetCopper())
assert(d.Quantity:GetText() == "35", "quantity must default to the whole pile")
-- The chance to sell follows the price you type.
d.Price:SetCopper(119 * 10)
d.Price.boxes[1]:Fire("OnTextChanged", true)
assert(d.Chance:GetText():find(ns.L["CHANCE_LOW"], 1, true), "10x the price: low chance, got " .. d.Chance:GetText())
d.Price:SetCopper(119)
d.Price.boxes[1]:Fire("OnTextChanged", true)
assert(not d.Chance:GetText():find(ns.L["CHANCE_LOW"], 1, true), "back at the suggested price: " .. d.Chance:GetText())
-- The 31/10/2026 design (three panels) has room for every part of the post: no simple view, no
-- Details / Lock switch any more. The market panel keeps the cheapest listing, the last sale and our
-- suggestion apart; the chart only shows with sales seen (none for Linen yet).
assert(d.DetailsButton == nil and d.Lock == nil, "no simple / details switch")
assert(d.Price:IsShown() and d.Total:IsShown() and d.Chance:IsShown() and d.Deposit:IsShown(), "the post: all in sight")
assert(d.Listings == nil, "what is on sale lives in the chart (Selling ATM), not in a list of its own")
assert(d.Cheapest.Value:GetText() == ns.Util.FormatMoney(120), "the cheapest listing: " .. d.Cheapest.Value:GetText())
-- Our suggestion is the market value (what really sold): none for Linen yet, a dash that says so.
assert(d.Suggested.Value:GetText() == "\226\128\148" and d.Reason:GetText() == ns.L["SELL_SUGGESTED_NONE"],
  "no sales seen: no suggestion")
assert(d.Total:GetText() == ns.Util.FormatMoney(ns.Pricing.Net(119 * 35)), "what you get after the cut")
assert(sellFrame.KPIItems.Value:GetText() == tostring(#ns.Bags.SortedForSelling(false)), "items to sell: the bags")
-- The chart starts on what is on sale (no history needed) and keeps its own view: a click on a price
-- takes it. The history views with no sale seen: the card, never a flat chart.
do
  local savedStyle = AUCTIONDETONATOR_CONFIG.chartStyle
  assert(d.Chart.ownStyle == "selling" and d.Chart:IsShown() and not d.NoHistory:IsShown(), "what is on sale first")
  assert(d.LastSold.Value:GetText() == "\226\128\148", "an unknown last sale is a dash, never 0")
  d.Chart.StyleButtons.classic:Click()
  assert(d.Chart.ownStyle == "classic" and AUCTIONDETONATOR_CONFIG.chartStyle == savedStyle, "its own view only")
  ns.SellTab.Select(2)
  RunPending()
  assert(not d.Chart:IsShown() and d.NoHistory:IsShown(), "no history: the card, not the chart")
  d.NoHistory.Button:Click()
  assert(d.Chart.ownStyle == "selling" and d.Chart:IsShown() and not d.NoHistory:IsShown(),
    "what is on sale needs no history")
  -- A click on a price of what is on sale: that price is yours.
  assert(d.Chart.levels and d.Chart.levels[1], "the prices on sale")
  d.Chart.onPick(d.Chart.levels[1].price + 5)
  assert(d.Price:GetCopper() == d.Chart.levels[1].price + 5 and d.Strategy:GetValue() == "manual", "picked in the chart")
  local savedRows = ns.DB.GetHistoryRows
  ns.DB.GetHistoryRows = function() return { false, { day = 1, low = 100, high = 120, avg = 110, qty = 3 } } end
  ns.SellTab.Select(1)
  assert(d.Chart:IsShown() and not d.NoHistory:IsShown() and d.Chart.Styles, "sales seen: the chart")
  ns.DB.GetHistoryRows = savedRows
end
ns.SellTab.Select(2)
RunPending()
-- Pricing: the cheapest on sale, our suggestion (the market value) or yours. Typing makes it yours.
d.Price:SetCopper(150)
d.Price.boxes[3]:Fire("OnTextChanged", true)
assert(d.Strategy:GetValue() == "manual", "a typed price is yours")
d.Suggested:Click()
assert(d.Price:GetCopper() == 150 and d.Strategy:GetValue() == "manual", "no market value: no suggestion to take")
d.Strategy.segments[1]:Click()
assert(d.Price:GetCopper() == 119 and d.Strategy:GetValue() == "cheapest", "the cheapest again")
sellFrame:Fire("OnKeyDown", "ENTER")
RunPending()
local post = calls.post[1]
assert(post and post.commodity and post.unitPrice == 119 and post.qty == 35, "Enter must post the commodity")
assert(post.duration == 3 or post.duration == 2, "duration index must be 2 or 3")
local last = ns.Account.Me().ledger.entries[#ns.Account.Me().ledger.entries]
assert(last.k == "posted" and last.n == "Linen Cloth" and last.q == 35, "post must be in the ledger")

step("sell: price modes and the vendor guard")
bags[0][1], bags[0][2] = nil, nil -- the cloth is gone after posting
FireGameEvent("BAG_UPDATE_DELAYED")
RunPending()
assert(d.Name:GetText() ~= "Linen Cloth", "next item must be selected after posting")
-- Junk Fang: listed at 50c, vendor pays 500c -> 1c under the cheapest, and the sell-to-vendor warning.
local fangIndex
for i, e in ipairs(ns.Bags.SortedForSelling(false)) do if e.itemID == 8000 then fangIndex = i end end
ns.SellTab.Select(fangIndex)
RunPending()
assert(d.Price:GetCopper() == 49, "fang: 1c under the cheapest, got " .. d.Price:GetCopper())
assert(d.Warning:GetText() ~= "", "market-under-vendor warning expected")
d.Price:SetCopper(10)
d.Price.boxes[3]:Fire("OnTextChanged", true)
local before = #calls.post
d.PostButton:Click()
assert(#calls.post == before, "a below-vendor price needs a second press")
d.PostButton:Click()
RunPending()
assert(#calls.post == before + 1, "second press posts anyway")
-- Modes
assert(not sellFrame.ModeSwitch, "no Fast / Normal / Profit buttons")
-- Duration: your pick stays for every item, and shows as the picked button; Auto: the smart choice.
d.DurationButtons[1]:Click()
assert(ns.Config.Get("postDuration") == 1 and d.DurationButtons[1].isSelected, "the pick is kept and shows")
ns.SellTab.Select(1)
RunPending()
assert(d.DurationButtons[1].isSelected and not d.DurationButtons[3].isSelected, "it stays on the next item")
d.AutoDuration:Click()
assert(ns.Config.Get("postDuration") == 0 and d.AutoDuration.isSelected, "Auto is back")

step("sell: gear posts as an item")
local swordIndex
for i, e in ipairs(ns.Bags.SortedForSelling(false)) do if e.itemID == 7000 then swordIndex = i end end
ns.SellTab.Select(swordIndex)
RunPending()
assert(d.Price:GetCopper() == 8999, "sword: 1c under 9000, got " .. d.Price:GetCopper())
ns.SellTab.DoPost()
RunPending()
local itemPost = calls.post[#calls.post]
assert(itemPost.buyout == 8999 and itemPost.qty == 1 and itemPost.bid == nil, "gear must use PostItem")
-- Whole silver for gear (a copper post got no answer): the suggestion is in whole silver, a typed
-- price goes out as typed.
do
  fakeAH.copper = false
  ns.Compat.priceStepForTests = nil
  local savedFail = AUCTIONDETONATOR_DB.copper
  AUCTIONDETONATOR_DB.copper = nil
  ns.Compat.LearnCopper(false, false)
  ns.SellTab.Select(swordIndex)
  RunPending()
  assert(d.Price:GetCopper() == 8900, "silver: 89s 99c is not taken, 89s is, got " .. d.Price:GetCopper())
  d.Price:SetCopper(8950)
  d.Price.boxes[3]:Fire("OnTextChanged", true)
  ns.SellTab.DoPost()
  RunPending()
  assert(calls.post[#calls.post].buyout == 8950, "what you type is what you post: 89s 50c")
  AUCTIONDETONATOR_DB.copper = savedFail
  -- Copper seen for gear: 89s 50c goes out as it is. No answer at all: whole silver from now on.
  local savedCopper = AUCTIONDETONATOR_DB.copper
  AUCTIONDETONATOR_DB.copper = nil
  ns.Compat.LearnCopper(false, true)
  ns.SellTab.Select(swordIndex)
  RunPending()
  assert(d.Price:GetCopper() == 8999, "copper works: 1c under 90s, got " .. d.Price:GetCopper())
  d.Price:SetCopper(8950)
  d.Price.boxes[3]:Fire("OnTextChanged", true)
  fakeAH.postSilent = true
  ns.SellTab.DoPost()
  RunPending()
  assert(calls.post[#calls.post].buyout == 8950, "copper goes out")
  FireTimers()
  RunPending()
  assert(not ns.Post.IsBusy() and ns.Compat.PriceStep(false) == 100, "no answer: whole silver for gear now")
  AUCTIONDETONATOR_DB.copper = savedCopper
  fakeAH.copper = true
  ns.Compat.priceStepForTests = 1
end

-- Gear with 3 copies (3 wands): one click posts 3 auctions, each at the price of one.
do
  local entry
  for _, e in ipairs(ns.Bags.SortedForSelling(false)) do if e.itemID == 7000 then entry = e end end
  fakeAH.available = 3
  assert(ns.Post.MaxQuantity(entry) == 3, "the game says 3 can be posted")
  local posted
  local function OnPosted(job) posted = job end
  ns.Events.On("Posted", OnPosted)
  assert(ns.Post.Do(entry, 8900, 1, 3))
  local last = calls.post[#calls.post]
  assert(last.qty == 3 and last.buyout == 8900, "quantity 3, buyout of ONE item, got " .. tostring(last.buyout))
  RunPending()
  assert(posted and posted.quantity == 3 and not ns.Post.IsBusy(), "done after the 3 auctions")
  ns.Events.Off("Posted", OnPosted)
  fakeAH.available = nil
  -- The server's red error ("Internal auction error"): the post fails at once, with its words.
  ERR_AUCTION_DATABASE_ERROR = "Internal auction error"
  local failed
  local function OnFailed(reason, _, detail) failed = { reason = reason, detail = detail } end
  ns.Events.On("PostFailed", OnFailed)
  fakeAH.postError = ERR_AUCTION_DATABASE_ERROR
  assert(ns.Post.Do(entry, 8900, 1, 1))
  RunPending()
  assert(failed and failed.reason == "server" and failed.detail == "Internal auction error" and not ns.Post.IsBusy(),
    "the red error ends the post now")
  -- A red line the addon does not know (WoW: Forever's own words), right after the post: it is the answer.
  failed = nil
  fakeAH.postError = "The auction house is busy"
  assert(ns.Post.Do(entry, 8900, 1, 1))
  RunPending()
  assert(failed and failed.reason == "server" and failed.detail == "The auction house is busy", "its words, at once")
  -- The server created it anyway a moment later: it is posted after all.
  local late
  local function OnLate(job) late = job end
  ns.Events.On("Posted", OnLate)
  FireGameEvent("AUCTION_HOUSE_AUCTION_CREATED", 999)
  assert(late and late.unitPrice == 8900, "the late auction counts as posted")
  ns.Events.Off("Posted", OnLate)
  ns.Events.Off("PostFailed", OnFailed)
end
-- Items the game cannot disenchant (crafted wands): no disenchant value, no DE deal.
assert(ns.NoDisenchant and ns.NoDisenchant[11288], "Greater Magic Wand is on the list")
assert(ns.Disenchant.Materials(11288) == nil and ns.Disenchant.Value(11288) == nil, "no disenchant for it")

-- Gear to disenchant (leveling Enchanting): gear on sale that gives the dust cheaper than the dust
-- itself, its other materials counted for what they sell for; never gear above your skill.
do
  local Dis = ns.Disenchant
  local realMaterials, realPrice = Dis.Materials, Dis.MaterialPrice
  Dis.Materials = function(id)
    if id == 900001 then return { { 10940, 0.8, 1, 2 }, { 10938, 0.2, 1, 2 } }, 1 end -- 1.2 dust, 0.3 essence
    if id == 900002 then return { { 10940, 1, 2, 2 } }, 1 end -- 2 dust
    if id == 900003 then return { { 10940, 1, 1, 1 } }, 100 end -- needs skill 100
    return nil
  end
  Dis.MaterialPrice = function(id) return (id == 10940 and 100) or (id == 10938 and 200) or nil end
  ns.DB.SetSeen(900001, 150, 1, time()) -- 150 - 0.3 x 200 = 90 for 1.2 dust: 75 a dust
  ns.DB.SetSeen(900002, 260, 2, time()) -- 130 a dust: dearer than the dust (100)
  ns.DB.SetSeen(900003, 10, 1, time())  -- cheap, but skill 5 cannot disenchant it
  local gear, dustPrice = Dis.GearFor(10940, 5, 5)
  assert(dustPrice == 100 and #gear == 1 and gear[1].itemID == 900001 and gear[1].perUnit == 75
    and math.abs(gear[1].units - 1.2) < 0.001, "gear to disenchant: " .. #gear .. " " .. tostring(gear[1] and gear[1].perUnit))
  assert(#Dis.GearFor(10940, 100, 5) == 2, "skill 100: that one too")
  assert(Dis.IsMaterial(10940) and not Dis.IsMaterial(2589), "dust is a material, linen is not")
  Dis.Materials, Dis.MaterialPrice = realMaterials, realPrice
  for _, id in ipairs({ 900001, 900002, 900003 }) do
    ns.DB.GetRecord(id).t = 0 -- out of the last scan again
  end
end

-- Item listings: one row = a group of identical auctions; buyoutAmount is the price of ONE.
-- (Shredder Operating Manual pages: 11 auctions at 1s each are 1s each, never 9c.)
if not ns.AH.legacy then
  local realNum, realInfo = ns.AH.GetNumItemSearchResults, ns.AH.GetItemSearchResultInfo
  ns.AH.GetNumItemSearchResults = function() return 2 end
  ns.AH.GetItemSearchResultInfo = function(key, i)
    return { itemKey = key, quantity = i == 1 and 11 or 20, buyoutAmount = i == 1 and 100 or 200, auctionID = 500 + i }
  end
  local rows = ns.ItemSearch.ReadItem(ns.Compat.MakeItemKey(16645))
  ns.AH.GetNumItemSearchResults, ns.AH.GetItemSearchResultInfo = realNum, realInfo
  assert(rows[1].unitPrice == 100 and rows[1].quantity == 11 and rows[1].buyout == 100, "1s each, 11 of them, got "
    .. tostring(rows[1].unitPrice))
  assert(rows[2].unitPrice == 200, "2s each")
  assert(ns.Pricing.CheapestOther(rows) == 100, "the cheapest other is 1s")
end
-- Prices with copper cannot exist on WoW: Forever: the wrong ones saved before are removed.
do
  local realMarkets = AUCTIONDETONATOR_DB.markets
  AUCTIONDETONATOR_DB.markets = { test = { items = {
    [55551] = { m = 9, t = time(), q = 11, d = { [1] = { 9, 9, 11 } } },
    [55552] = { m = 100, t = time(), q = 11, d = { [1] = { 100, 100, 11 } }, h = { time(), 100, 11, time(), 9, 11 } },
  } } }
  ns.DB.RemoveImpossiblePrices(100)
  local items = AUCTIONDETONATOR_DB.markets.test.items
  assert(items[55551] == nil and items[55552].m == 100 and #ns.DB.ListOf(items[55552], "h") == 3, "9c is gone, 1s stays")
  AUCTIONDETONATOR_DB.markets = realMarkets
end

-- No vendor price ("No sell price") but sells on the AH: shards in the reagent bag still show.
do
  bags[5] = { [1] = { itemID = 11084, stackCount = 4, hasNoValue = true } }
  local found = false
  for _, e in ipairs(ns.Bags.SortedForSelling(false)) do if e.itemID == 11084 and e.count == 4 then found = true end end
  bags[5] = nil
  assert(found, "Large Glimmering Shard (no vendor price, reagent bag) is on the Sell list")
end

step("sell: shelves")
ns.Shelves.Set(2770, "never")
local hiddenOre = true
for _, e in ipairs(ns.Bags.SortedForSelling(false)) do if e.itemID == 2770 then hiddenOre = false end end
assert(hiddenOre, "never-sell items must be hidden")
ns.Shelves.Set(2770, "always")
assert(ns.Bags.SortedForSelling(false)[1].itemID == 2770, "always-sell items must come first")
ns.Shelves.Set(2770, nil)

---------------------------------------------------------------- recycle
step("recycle: check and cancel with Enter")
assert(sellFrame.MyAuctions == nil, "no My auctions button in Sell: Auctions has its own tab")
ns.SellTab.ToggleRecycle()
assert(sellFrame.Recycle:IsShown(), "recycle view must open")
RunPending()
local auctions = ns.Recycle.GetAuctions()
assert(#auctions == 2, "two owned auctions expected")
local byID = {}
for _, a in ipairs(auctions) do byID[a.auctionID] = a end
assert(byID[501].status == "undercut" and byID[501].lowestOther == 120, "cloth at 140 is undercut by 120")
assert(byID[502].status == "ok", "ore at 25 is the cheapest")
sellFrame:Fire("OnKeyDown", "ENTER")
RunPending()
assert(calls.cancel[1] == 501, "Enter must cancel the undercut auction")
assert(ns.Recycle.IsReturning(2589), "cancelled item must be marked as returning")
assert(#ns.Recycle.GetAuctions() == 1)
-- Sold too cheap: nobody under you and room above. Post again higher, never over the market.
do
  local cheap = { unitPrice = 100, quantity = 2, itemID = 999990, isCommodity = true }
  local status = ns.Recycle.Classify(cheap, { { unitPrice = 200, quantity = 5, mine = false } })
  assert(status == "raise" and cheap.raiseTo == 199 and cheap.raiseGain > 0, "post again just under the next seller")
  status = ns.Recycle.Classify(cheap, { { unitPrice = 110, quantity = 5, mine = false } })
  assert(status == "ok" and not cheap.raiseTo, "a small gap: keep it")
  status = ns.Recycle.Classify(cheap, {})
  assert(status == "ok", "nobody else and no market value: keep it")
  -- Never "raise" an auction with a bid, or one with no buyout (a bid only auction).
  local withBid = { unitPrice = 100, quantity = 2, itemID = 999990, isCommodity = true, hasBid = true }
  status = ns.Recycle.Classify(withBid, { { unitPrice = 200, quantity = 5, mine = false } })
  assert(status == "ok" and not withBid.raiseTo, "an auction with a bid is never cancelled to go higher")
  local bidOnly = { unitPrice = 0, quantity = 1, itemID = 999990, isCommodity = false }
  status = ns.Recycle.Classify(bidOnly, { { unitPrice = 200, quantity = 5, mine = false } })
  assert(status == "ok" and not bidOnly.raiseTo, "a bid only auction is never cancelled")
  -- The two deposits count: a big deposit eats the gain.
  ns.Ledger.Add("posted", "Raise Test", 999991, 2, 200, 400)
  local costly = { unitPrice = 100, quantity = 2, itemID = 999991, isCommodity = true }
  status = ns.Recycle.Classify(costly, { { unitPrice = 200, quantity = 5, mine = false } })
  assert(status == "ok" and not costly.raiseTo, "the deposits eat the gain: keep it")
  -- Enter never cancels a "raise" auction: only its own button does.
  local before = #calls.cancel
  local list = ns.Recycle.GetAuctions()
  local saved = {}
  for i, a in ipairs(list) do saved[i] = a.status; a.status = "ok" end
  list[1].status, list[1].raiseTo, list[1].raiseGain = "raise", 500, 300
  ns.Events.Fire("RecycleChanged")
  sellFrame:Fire("OnKeyDown", "ENTER")
  assert(#calls.cancel == before, "Enter must not cancel an auction only to post it higher")
  assert(sellFrame.Recycle.RaiseButton:IsEnabled(), "the post higher button is on")
  for i, a in ipairs(list) do a.status = saved[i] end
  ns.Events.Fire("RecycleChanged")
end
sellFrame.Recycle.BackButton:Click()
assert(not sellFrame.Recycle:IsShown() and sellFrame.Inset:IsShown())

---------------------------------------------------------------- buy
step("buy tab: search, commodity purchase with one confirm")
ns.API.v1.Search("linen")
RunPending()
local buyFrame = ns.BuyTab.frame
assert(buyFrame:IsShown() and not sellFrame:IsShown(), "buy tab must be shown")
assert(#buyFrame.Results.data >= 1 and buyFrame.Results.data[1].itemID == 2589, "search must find Linen Cloth")
buyFrame.Results.rows[1]:Fire("OnClick", "LeftButton")
RunPending()
assert(buyFrame.Detail:IsShown(), "detail must open")
local bd = buyFrame.Detail
bd.Quantity:SetText("50")
bd.BuyButton:Click()
RunPending()
assert(calls.start[1] and calls.start[1].qty == 50, "Buy must start the commodity purchase")
assert(bd.ConfirmBar:IsShown(), "the confirm bar must show the real price")
bd.ConfirmBar.Confirm:Click()
RunPending()
assert(calls.confirm[1] and calls.confirm[1].qty == 50, "Confirm must confirm the purchase")

step("buy: single item with one confirm")
ns.BuyTab.ShowAndSearch("sword")
RunPending()
buyFrame.Results.rows[1]:Fire("OnClick", "LeftButton")
RunPending()
-- The item page's icon has the listing's link: a random bonus shows its stats in its tooltip.
assert(bd.Icon.link == "|Hitem:7000|h[Shiny Sword]|h", "the icon has the listing's link")
bd.Listings.rows[1].Buy:Click()
RunPending()
assert(bd.ConfirmBar:IsShown())
bd.ConfirmBar.Confirm:Click()
RunPending()
assert(calls.bid[1] and calls.bid[1].auctionID == 7001 and calls.bid[1].amount == 9000, "PlaceBid with the buyout")
-- The game takes a purchase and never answers: never "Buying..." forever. Another Buy says "a
-- moment"; after ANSWER_SECONDS the page says why, searches again, and Buy works again.
do
  local realBid, realSearch = ns.AH.PlaceBid, ns.AH.SendSearchQuery
  local searches = 0
  ns.AH.PlaceBid = function() end
  ns.AH.SendSearchQuery = function(...) searches = searches + 1 return realSearch(...) end
  bd.Listings.rows[1].Buy:Click()
  RunPending()
  bd.ConfirmBar.Confirm:Click()
  RunPending()
  assert(buyFrame.Status:GetText() == ns.L["BUYING"] and ns.Buy.IsWaiting(), "sent: Buying...")
  bd.Listings.rows[1].Buy:Click()
  assert(buyFrame.Status:GetText() == ns.L["BUY_STILL_WAITING"], "another Buy: a moment, not silence")
  FireTimers()
  RunPending()
  assert(not ns.Buy.IsWaiting() and searches >= 1, "no answer: over, and the item is searched again")
  assert(buyFrame.Status:GetText():find(ns.L["BUY_FAILED_TIMEOUT"], 1, true), "the page says why: "
    .. tostring(buyFrame.Status:GetText()))
  -- Still on sale at that price: it is ready again, the next key press buys it (05/11/2026).
  local pendingAgain = ns.Buy.GetPending()
  assert(pendingAgain and not pendingAgain.confirmed and pendingAgain.auctionID == 7001 and bd.ConfirmBar:IsShown(),
    "the same price is ready again for the next key press")
  assert(buyFrame.Status:GetText():find(string.format(ns.L["BUY_NEXT_READY"], ns.Util.FormatMoney(9000)), 1, true),
    "and it says so: " .. tostring(buyFrame.Status:GetText()))
  ns.AH.PlaceBid, ns.AH.SendSearchQuery = realBid, realSearch
  bd.Listings.rows[1].Buy:Click()
  RunPending()
  assert(bd.ConfirmBar:IsShown(), "and Buy works again")
  bd.ConfirmBar.Cancel:Click()
end
-- A purchase owns the auction house until its answer (05/11/2026): nothing else goes out next to it,
-- the game's queue makes it wait longer, and "someone was faster" readies the next one at that price.
do
  local realBid = ns.AH.PlaceBid
  ns.AH.PlaceBid = function() end
  bd.Listings.rows[1].Buy:Click()
  RunPending()
  bd.ConfirmBar.Confirm:Click()
  RunPending()
  assert(ns.Buy.IsWaiting() and ns.Throttle.IsHeld(), "sent: the queue is held")
  local sent = false
  ns.Throttle.Enqueue(function(job) sent = true ns.Throttle.Done(job) end, "test search")
  RunPending()
  assert(not sent, "a search waits while the purchase waits for its answer")
  FireGameEvent("AUCTION_HOUSE_THROTTLED_MESSAGE_QUEUED")
  assert(ns.Buy.GetPending().queued and buyFrame.Status:GetText() == ns.L["BUY_QUEUED"], "in the game's queue: said")
  FireGameEvent("AUCTION_HOUSE_THROTTLED_MESSAGE_SENT")
  assert(not ns.Buy.GetPending().queued, "out of the game's queue")
  -- Someone was faster ("Item not found"): the page searches again and the next one is ready.
  local savedNotFound = ERR_ITEM_NOT_FOUND
  ERR_ITEM_NOT_FOUND = "Item not found."
  FireGameEvent("UI_ERROR_MESSAGE", 0, ERR_ITEM_NOT_FOUND)
  ERR_ITEM_NOT_FOUND = savedNotFound
  RunPending()
  assert(not ns.Throttle.IsHeld() and sent, "the answer came: the queue goes on")
  local ready = ns.Buy.GetPending()
  assert(ready and not ready.confirmed and bd.ConfirmBar:IsShown(), "the next one at that price is ready")
  assert(buyFrame.Status:GetText():find(ns.L["BUY_FAILED_GONE"], 1, true), "the reason stays in sight")
  ns.AH.PlaceBid = realBid
  bd.ConfirmBar.Confirm:Click()
  RunPending()
  assert(calls.bid[#calls.bid].auctionID == 7001, "your next key press buys it")
  FireGameEvent("AUCTION_HOUSE_PURCHASE_COMPLETED", 7001)
  RunPending()
  assert(not ns.Buy.GetPending() and not ns.Throttle.IsHeld(), "bought: the queue goes on")
end

step("lists: create, export, import, buy next")
assert(ns.Lists.Create("Mats"))
ns.Lists.Add("Mats", 2589, 20)
ns.Lists.Add("Mats", 2770, 5)
local exported = ns.Lists.Export("Mats")
assert(exported == "APL1:Mats:2589*20,2770*5", "export format: " .. tostring(exported))
local importedName = ns.Lists.Import(exported)
assert(importedName == "Mats (2)" and #ns.Lists.Get("Mats (2)").items == 2)
assert(ns.Lists.Import("garbage") == nil)
-- A list exported by Auctionator: the name, then the terms after "^"; each term is the item's name
-- (in quotes for an exact search), then fields after ";", the quantity in the last one.
;(function()
  ns.Search.Remember(2589, "Linen Cloth")
  ns.Search.Remember(2320, "Coarse Thread")
  ns.Search.Remember(2592, "Wool Cloth")
  local sample = 'Cloth run^"Linen Cloth";;0;0;0;0;0;0;0;0;;#;;20^"Coarse Thread";;0;0;0;0;0;0;0;0;;#;;5'
  local name, err, skipped = ns.Lists.Import(sample)
  assert(name == "Cloth run" and err == nil and skipped == 0, "Auctionator's text: " .. tostring(name)
    .. " " .. tostring(err) .. " " .. tostring(skipped))
  local items = ns.Lists.Get("Cloth run").items
  assert(#items == 2 and items[1].id == 2589 and items[1].qty == 20 and items[2].id == 2320 and items[2].qty == 5,
    "Linen Cloth x20 and Coarse Thread x5")
  assert(ns.Lists.Import(sample) == "Cloth run (2)", "the same name again: a second list, as with our format")
  -- A name the search does not know is left out and counted; no quantity: one; no quotes: a search.
  name, err, skipped = ns.Lists.Import('  Odd: list^"Linen Cloth";;0;0;0;0;0;0;0;0;;#;;^"No Such Thing";;0;0;0;0;0;0;0;0;;#;;3^Wool Cloth\r\n')
  items = name and ns.Lists.Get(name).items
  assert(name == "Odd- list" and skipped == 1 and #items == 2 and items[1].qty == 1 and items[2].id == 2592
    and items[2].qty == 1, "one left out, no quantity is one: " .. tostring(name) .. " " .. tostring(skipped))
  -- The quantity is read only in its own place (the last field of a whole term): another number (a
  -- price, a level) in a short term is not a quantity; a huge one is cut to 10000.
  name = ns.Lists.Import('Fields^"Linen Cloth";;0;0;0;0;0;0;0;4000^"Coarse Thread";;7^"Wool Cloth";;0;0;0;0;0;0;0;0;;#;;99999999')
  items = name and ns.Lists.Get(name).items
  assert(name == "Fields" and #items == 3 and items[1].qty == 1 and items[2].qty == 1 and items[3].qty == 10000,
    "short terms: one; a huge quantity: 10000: " .. tostring(items and items[1].qty) .. " "
    .. tostring(items and items[2].qty) .. " " .. tostring(items and items[3].qty))
  ns.Lists.Delete("Fields")
  name, err, skipped = ns.Lists.Import('Nothing^"No Such Thing";;3^"Nor This"')
  assert(name == nil and err == "LIST_IMPORT_NONE" and skipped == 2 and not ns.Lists.Get("Nothing"),
    "nothing known: no empty list")
  assert(ns.L["LIST_IMPORT_NONE"] and ns.L["LIST_IMPORT_SKIPPED"]:find("%d", 1, true), "the two texts")
  assert(ns.Lists.Import("APL1:Old:2589*20") == "Old", "our own format still works")
  assert(ns.Lists.Import("^") == nil and ns.Lists.Import("Only a name") == nil, "no terms: nothing")
  for _, n in ipairs({ "Cloth run", "Cloth run (2)", "Odd- list", "Old" }) do ns.Lists.Delete(n) end
end)()
-- Inventory.Counts runs per tooltip and per queue line: it counts one item's auctions without
-- building a table of every auction of every character (same numbers; ended auctions left out).
;(function()
  local store = ns.Account.Store()
  local auctions = {}
  for i = 1, 400 do auctions[i] = { itemID = 990000 + i, qty = 2 } end
  auctions[401] = { itemID = 2589, qty = 3 }
  auctions[402] = { itemID = 2589, qty = 4, ended = true }
  auctions[403] = { itemID = 2589 }
  store.chars["Test-Seller"] = { key = "Test-Seller", name = "Seller", owned = { auctions = auctions } }
  local function SellerRow(itemID)
    for _, row in ipairs(ns.Inventory.Counts(itemID).chars) do
      if row.record.name == "Seller" then return row end
    end
  end
  local row = SellerRow(2589)
  assert(row and row.auction == 3 and row.total == 3 and row.bags == 0 and row.mail == 0, "3 linen on the auction house")
  assert(SellerRow(990007).auction == 2 and not SellerRow(990999), "another item; one nobody sells")
  collectgarbage("collect")
  collectgarbage("stop")
  local start = collectgarbage("count")
  for _ = 1, 50 do ns.Inventory.Counts(2589) end
  local grown = collectgarbage("count") - start
  collectgarbage("restart")
  assert(grown < 400, "no table of every auction per call: " .. math.floor(grown) .. " KB")
  store.chars["Test-Seller"] = nil
end)()

---------------------------------------------------------------- ledger
step("ledger: mail")
inbox = {
  { subject = "Auction successful: Linen Cloth", invoice = "seller", item = "Linen Cloth", buyout = 4165, cut = 208, deposit = 70, count = 35, money = 4027 },
  { subject = "Auction won: Wool Cloth", invoice = "buyer", item = "Wool Cloth", buyout = 600, count = 5 },
  { subject = "Auction expired: Junk Fang" },
}
FireGameEvent("MAIL_INBOX_UPDATE")
FireGameEvent("MAIL_INBOX_UPDATE") -- the same mail twice must count once
local sum = ns.Ledger.Summary(7)
assert(sum.income == 4165 - 208 and sum.sold == 1, "sold income wrong: " .. sum.income)
assert(sum.spent == 600 and sum.bought == 1)
assert(sum.expired == 1)
assert(ns.Ledger.TopItems(5)[1].name == "Linen Cloth")
SlashCmdList["AUCTIONDETONATOR"]("ledger")
-- The owner's Herb Pouches (05/11/2026): several sales at one price are several sales. Letters are
-- told apart by when they came; the same letter read again, or two letters of the same second
-- counted against the inbox, never count twice.
do
  local before = ns.Ledger.Summary(7)
  local function Pouch(daysLeft)
    return { subject = "Auction successful: Herb Pouch", invoice = "seller", item = "Herb Pouch", buyout = 2100,
      cut = 105, deposit = 100, count = 1, money = 2095, daysLeft = daysLeft }
  end
  inbox = { Pouch(29.99), Pouch(29.98), Pouch(29.97) } -- three sales, a few minutes apart
  FireGameEvent("MAIL_INBOX_UPDATE")
  FireGameEvent("MAIL_INBOX_UPDATE") -- read again: nothing more
  local after = ns.Ledger.Summary(7)
  assert(after.sold - before.sold == 3 and after.income - before.income == 3 * 1995,
    "three pouches sold at one price: three sales, got " .. (after.sold - before.sold))
  -- Two more letters of the same second (one buyer took two): two sales, once each.
  inbox = { Pouch(29.5), Pouch(29.5) }
  FireGameEvent("MAIL_INBOX_UPDATE")
  FireGameEvent("MAIL_INBOX_UPDATE")
  assert(ns.Ledger.Summary(7).sold - before.sold == 5, "two letters of the same second: two sales")
  -- One of them taken out: the other one was counted already.
  table.remove(inbox, 1)
  FireGameEvent("MAIL_INBOX_UPDATE")
  assert(ns.Ledger.Summary(7).sold - before.sold == 5, "a letter taken out: the other is not counted again")
  -- A cancelled pouch loses the deposit of one auction, not of the whole post of 5.
  ns.Ledger.Add("posted", "Herb Pouch", 22250, 5, 0, 500)
  inbox = { { subject = string.format(AUCTION_REMOVED_MAIL_SUBJECT, "Herb Pouch"), qty = 1,
    link = "|Hitem:22250::|h[Herb Pouch]|h", daysLeft = 29.4 } }
  FireGameEvent("MAIL_INBOX_UPDATE")
  local entries = ns.Account.Me().ledger.entries
  local cancel = entries[#entries]
  assert(cancel.k == "cancelled" and cancel.d == 100, "one auction's deposit lost: " .. tostring(cancel.d))
  -- A stack's letter has the count in its name: found by its item, its share of the post.
  assert(ns.Ledger.LastDeposit("Rough Stone (13)", 22250, 2) == 200, "by item: 2 of 5 auctions")
  -- A letter counted by an older version (one time per key) still counts once.
  local seen = ns.Account.Me().ledger.seen
  seen["S|Old Thing|500|1"] = time()
  assert(ns.Ledger.SeenBefore("S|Old Thing|500|1", time(), 1) == true, "an old save: still counted once")
  -- The game does not count a letter's days left down while the letters are not read from the server
  -- again (the mailbox left open): the same letter read 8 seconds or 5 minutes later says the same
  -- days left. It is the same letter, counted once (12/11/2026: 159 of the owner's sales were counted
  -- twice, 19g of income that never was).
  do
    local sold = ns.Ledger.Summary(7).sold
    local started = clock
    inbox = { Pouch(28.7) }
    FireGameEvent("MAIL_INBOX_UPDATE")
    clock = started + 8
    FireGameEvent("MAIL_INBOX_UPDATE")
    clock = started + 308
    FireGameEvent("MAIL_INBOX_UPDATE")
    assert(ns.Ledger.Summary(7).sold - sold == 1,
      "the same letter read again later, same days left: one sale, got " .. (ns.Ledger.Summary(7).sold - sold))
    -- The letters read from the server again: the days left went down by those seconds. Still that letter.
    inbox[1].daysLeft = 28.7 - 308 / 86400
    FireGameEvent("MAIL_INBOX_UPDATE")
    assert(ns.Ledger.Summary(7).sold - sold == 1, "read from the server again: still one sale")
    -- Another pouch that really sold 5 minutes later is another sale.
    inbox[2] = Pouch(28.7)
    FireGameEvent("MAIL_INBOX_UPDATE")
    assert(ns.Ledger.Summary(7).sold - sold == 2, "a pouch sold 5 minutes later: a second sale")
    clock = started
  end
  inbox = {}
end

---------------------------------------------------------------- share and sync
step("share: export and import")
local text, count = ns.Share.Export()
assert(text:sub(1, 1) == "!" and count >= 1203, "export must be compressed")
local plain = ns.Share.Serialize()
assert(plain:find("^APD1|" .. MARKET .. "|"))
-- Import into another market (the other faction; another realm group in Retail).
local otherPlain = plain:gsub(MARKET, OTHER_MARKET, 1)
local mergedCount, key = ns.Share.Merge(otherPlain)
assert(mergedCount >= 1203 and key == OTHER_MARKET)
local deflate = LibStub("LibDeflate")
local roundTrip = deflate:DecompressDeflate(deflate:DecodeForPrint(text:sub(2)))
assert(roundTrip == plain, "compression must round-trip")
assert(ns.Share.Import("!notvalid") == nil)

step("guild sync")
local messages = ns.Sync.BuildMessages()
assert(#messages > 1, "many prices need many messages")
for _, m in ipairs(messages) do assert(#m <= 250, "message too long: " .. #m) end
local fresh = "S|" .. MARKET .. "|99999,777," .. time() .. ",4"
assert(ns.Sync.Receive(fresh) == 1)
local p, _, _, imported = ns.DB.GetLatest(99999)
assert(p == 777 and imported, "synced price must be marked as shared")
assert(ns.Sync.Receive("S|EU:pvp:Horde|1,1,1,1") == 0, "other market must be ignored")
assert(ns.Sync.Send())
RunPending()
assert(#sentAddon == #messages, "every message must be sent")
FireGameEvent("CHAT_MSG_ADDON", "ADETO", "S|" .. MARKET .. "|88888,555," .. time() .. ",1", "GUILD", "Friend")
assert(ns.DB.GetLatest(88888) == 555)
FireGameEvent("CHAT_MSG_ADDON", "ADETO", "S|" .. MARKET .. "|77777,555," .. time() .. ",1", "GUILD", "Tester")
assert(ns.DB.GetLatest(77777) == nil, "own messages must be ignored")
do
  -- Someone else's prices are checked (DB.Merge): no future, no row older than the history, no
  -- price, itemID or quantity no auction has, and your own scan of the last hour stays.
  local now = time()
  local function Msg(row) return "S|" .. MARKET .. "|" .. row end
  assert(ns.Sync.Receive(Msg("66601,500," .. (now + 100000) .. ",1")) == 0, "a time far in the future is refused")
  assert(ns.Sync.Receive(Msg("66602,500," .. (now - 40 * 86400) .. ",1")) == 0, "a row older than the history is refused")
  assert(ns.Sync.Receive(Msg("66603,99999999999," .. now .. ",1")) == 0, "a price no auction has is refused")
  assert(ns.Sync.Receive(Msg("0,500," .. now .. ",1")) == 0 and ns.Sync.Receive(Msg("66604,500," .. now .. ",5000000")) == 0
    and ns.Sync.Receive(Msg("99999999,500," .. now .. ",1")) == 0, "a bad itemID or quantity is refused")
  assert(ns.Sync.Receive(Msg("66605,500," .. (now + 200) .. ",1")) == 1, "a little clock difference is fine")
  local _, at = ns.DB.GetLatest(66605)
  assert(at <= time(), "a time a little ahead counts as now, never later")
  ns.DB.SetSeen(66606, 500, 10, now - 60)
  assert(ns.Sync.Receive(Msg("66606,1," .. now .. ",1")) == 1)
  local mine, _, _, imp = ns.DB.GetLatest(66606)
  assert(mine == 500 and not imp, "your own scan of the last hour stays the price")
  local unit, where, imp2 = ns.Leveling.UnitPrice(66605)
  assert(unit == 500 and where == "ah" and imp2, "UnitPrice says the price came from someone else")
  -- A limit per sender: a flood is not read.
  for _ = 1, ns.Sync.RATE_MAX do assert(ns.Sync.Allow("Flooder", 1000)) end
  assert(not ns.Sync.Allow("Flooder", 1000), "over the limit: refused")
  assert(ns.Sync.Allow("Flooder", 1000 + ns.Sync.RATE_WINDOW), "a minute later: read again")
  for _ = 1, ns.Sync.RATE_MAX do ns.Sync.Allow("Spammer") end
  FireGameEvent("CHAT_MSG_ADDON", "ADETO", Msg("66607,555," .. now .. ",1"), "GUILD", "Spammer")
  assert(ns.DB.GetLatest(66607) == nil, "a sender over the limit is not read")
  -- The option: guild prices off.
  assert(ns.Config.Get("guildSync") == true, "guild prices are on by default")
  ns.Config.Set("guildSync", false)
  FireGameEvent("CHAT_MSG_ADDON", "ADETO", Msg("66608,555," .. now .. ",1"), "GUILD", "Friend2")
  assert(ns.Sync.Receive(Msg("66608,555," .. now .. ",1")) == 0 and ns.DB.GetLatest(66608) == nil, "off: nothing comes in")
  ns.Config.Set("guildSync", true)
  -- Someone else's rows cannot fill the database: a new record only for an item the game knows,
  -- only so many per session and in all, kept 7 days while no scan of yours sees the item.
  local DB = ns.DB
  DB.ResetImportBudget()
  assert(ns.Sync.Receive(Msg("5000000,500," .. now .. ",1")) == 0 and DB.GetLatest(5000000) == nil,
    "an item the game does not have is refused")
  DB.SetSeen(5000001, 900, 3, now - 2 * 3600)
  assert(ns.Sync.Receive(Msg("5000001,800," .. now .. ",1")) == 1 and DB.GetLatest(5000001) == 800,
    "a record you already have is updated, known to the game or not")
  DB.GetItems()[5000001] = nil
  local ownCount, importedBefore = DB.CountItems(), DB.CountImported()
  assert(ns.Sync.Receive(Msg("66610,500," .. now .. ",1")) == 1 and DB.GetItems()[66610].x,
    "a new record from the guild is marked as someone else's")
  assert(DB.CountItems() == ownCount and DB.CountImported() == importedBefore + 1,
    "someone else's record is not one of the items you scanned")
  local perSession = DB.IMPORT_NEW_PER_SESSION
  DB.ResetImportBudget()
  DB.IMPORT_NEW_PER_SESSION = 3
  assert(ns.Sync.Receive(Msg("66611,500," .. now .. ",1;66612,500," .. now .. ",1;66613,500," .. now
    .. ",1;66614,500," .. now .. ",1;66615,500," .. now .. ",1")) == 3, "only so many new records per session")
  assert(DB.GetLatest(66614) == nil and ns.Sync.Receive(Msg("66611,700," .. now .. ",1")) == 1,
    "over the limit: a new item is ignored, a known one is still updated")
  assert(DB.Merge(66616, 500, now, 1, nil, "companion"), "the Companion's prices are not limited per session")
  DB.IMPORT_NEW_PER_SESSION = perSession
  local maxRecords = DB.IMPORT_MAX_RECORDS
  DB.IMPORT_MAX_RECORDS = DB.CountImported(nil, "companion") + 1
  assert(DB.Merge(66617, 500, now, 1, nil, "companion") and not DB.Merge(66618, 500, now, 1, nil, "companion"),
    "a market holds only so many records from the Companion")
  DB.IMPORT_MAX_RECORDS = DB.CountImported(nil, "guild")
  assert(not DB.Merge(66619, 500, now, 1), "a market holds only so many records from the guild")
  DB.IMPORT_MAX_RECORDS = maxRecords
  assert(not DB.Merge(66620, 500, now - 8 * 86400, 1), "a new record older than 7 days is not made")
  DB.SetSeen(66612, 400, 2, now)
  assert(not DB.GetItems()[66612].x and DB.CountImported() == importedBefore + 5,
    "your own scan makes the record yours")
  local items, oldDay = DB.GetItems(), DB.DayIndex(now) - 8
  -- Each source has its own room: the guild at its limit never blocks the Companion nor a shared string.
  DB.ResetImportBudget()
  assert(items[66610].x == "g" and items[66616].x == "c", "an imported record says who sent it")
  DB.IMPORT_MAX_RECORDS = DB.CountImported(nil, "guild")
  assert(DB.CountImported(nil, "companion") < DB.IMPORT_MAX_RECORDS and DB.CountImported(nil, "share") == 0)
  assert(ns.Sync.Receive(Msg("66621,500," .. now .. ",1")) == 0 and items[66621] == nil,
    "the guild at its limit makes nothing new")
  assert(DB.Merge(66622, 500, now, 1, nil, "companion") and items[66622].x == "c",
    "the guild at its limit never blocks a community price")
  assert(ns.Share.Merge("APD1|" .. ns.Compat.GetMarketKey() .. "|1\n66623,500," .. now .. ",1") == 1 and items[66623].x == "s",
    "nor a shared string")
  -- A community price on a record only the guild sent: the price now is the community's, the record
  -- stays the guild's (the community's prices are never saved, the guild's are).
  local guildHeld, communityHeld = DB.CountImported(nil, "guild"), DB.CountImported(nil, "companion")
  assert(DB.Merge(66613, 450, now, 1, nil, "companion") and items[66613].x == "g" and items[66613].is == "c"
    and DB.CountImported(nil, "guild") == guildHeld and DB.CountImported(nil, "companion") == communityHeld,
    "the community price goes on a guild record, which stays the guild's")
  -- A guild price with the newest time never keeps the community price out (anyone in the guild
  -- picks the time): the community import replaces it, through the same path the data addon uses.
  items[66613].x, items[66613].is, items[66613].t = "g", "g", now - 3600 -- held by the guild again
  assert(ns.Sync.Receive(Msg("66613,99999," .. now .. ",1")) == 1 and items[66613].m == 99999 and items[66613].is == "g",
    "the guild sets a price with the current time")
  assert(DB.Merge(66613, 450, now - 600, 1, nil, "companion") and items[66613].m == 450 and items[66613].is == "c",
    "the community price replaces the guild's newer one")
  assert(ns.Sync.Receive(Msg("66613,99999," .. now .. ",1")) == 1 and items[66613].m == 450,
    "and the guild cannot take it back with a newer time")
  DB.IMPORT_MAX_RECORDS = maxRecords
  -- Separate budgets per session: the guild's spent, a shared string still makes its own.
  DB.ResetImportBudget()
  DB.IMPORT_NEW_PER_SESSION = 1
  assert(ns.Sync.Receive(Msg("66624,500," .. now .. ",1;66625,500," .. now .. ",1")) == 1, "one new from the guild")
  assert(ns.Share.Merge("APD1|" .. ns.Compat.GetMarketKey() .. "|1\n66626,500," .. now .. ",1") == 1 and items[66626].x == "s",
    "the guild's session budget is not the shared string's")
  -- A resend never makes a guild record live longer than 7 days from its first import.
  items[66611].f = now - 6 * 86400
  assert(ns.Sync.Receive(Msg("66611,650," .. now .. ",1")) == 1 and items[66611].f == now - 6 * 86400,
    "a resend keeps the first import time")
  items[66611].f = now - 8 * 86400
  assert(ns.Sync.Receive(Msg("66611,650," .. now .. ",1")) == 0 and items[66611] == nil,
    "past 7 days a resend does not bring it back (a new record, and the session budget is spent)")
  items[66624].f = now - 8 * 86400
  DB.Prune()
  assert(items[66624] == nil, "Prune drops a guild record 7 days after its first import, fresh rows or not")
  DB.IMPORT_NEW_PER_SESSION = perSession
  items[66630] = { d = { [oldDay] = { 500, 500, 1, 500, 1 } }, m = 500, t = now - 8 * 86400, i = true, x = true }
  items[66631] = { d = { [oldDay] = { 500, 500, 1, 500, 1 } }, m = 500, t = now - 8 * 86400 }
  items[66632] = { d = { [DB.DayIndex(now)] = { 500, 500, 1, 500, 1 } }, m = 500, t = now, i = true, x = true }
  DB.Prune()
  assert(items[66630] == nil and items[66631] ~= nil, "someone else's record goes after 7 days, yours stays 30")
  assert(items[66632] and type(items[66632].f) == "number" and items[66632].f >= now,
    "an older save's record gets its first import time at Prune")
  for _, id in ipairs({ 66610, 66611, 66612, 66613, 66616, 66617, 66622, 66623, 66625, 66626, 66631, 66632 }) do
    items[id] = nil
  end
  DB.ResetImportBudget()
  -- Sharing: someone else's prices are never exported as yours; an import writes only to a known market.
  assert(not ns.Share.Serialize():find("\n99999,", 1, true), "an imported price is not exported")
  assert(ns.Share.Merge("APD1|EU:made:up|1\n1,1," .. now .. ",1") == nil, "a made-up market is refused")
  -- Lists: no control bytes in a name.
  assert(not ns.Lists.Create("Bad\1Name") and not ns.Lists.Create("Tab\tInside"), "control bytes in a list name")
  assert(ns.Lists.Import("APL1:Bad\2Name:2589*1") == nil, "an imported list name with control bytes")
end

---------------------------------------------------------------- crafting and radar
step("crafting")
FireGameEvent("MERCHANT_SHOW")
assert(ns.Crafting.ReagentPrice(2320) == 10, "vendor reagent price must be remembered")
ns.DB.SetSeen(2996, 600, 10)
registry["ProfessionsRecipeListMixin.Event.OnRecipeSelected"]({ recipeID = 2963 })
local recipe = ns.Crafting.GetRecipe(2963)
assert(recipe and recipe.o == 2996 and #recipe.r == 1, "only basic reagents count")
local eval = ns.Crafting.Evaluate(recipe)
assert(eval.cost == 240 and eval.value == 570 and eval.profit == 330, "craft math wrong")
local listName = ns.Crafting.BuildList(2963, 3)
assert(ns.Lists.Get(listName).items[1].qty == 6, "3 crafts need 6 linen")

step("radar")
ns.DB.SetSeen(8000, 50, 3) -- under the vendor price of 500
-- Flip: give 30000 a 7 day history at 1000, then a fresh listing at 300.
local day = 86400
for i = 1, 6 do ns.DB.SetSeen(30000, 1000, 5, time() - i * day) end
SoldHistory(30000, 1000, 6)
ns.DB.SetSeen(30000, 300, 1)
do
  local O = ns.Opportunities
  local vendorDeals = O.FindVendor()
  assert(vendorDeals[1] and vendorDeals[1].itemID == 8000 and vendorDeals[1].profits.vendor == 450, "a VENDOR deal")
  local foundFlip = false
  for _, o in ipairs(O.FindFlips()) do if o.itemID == 30000 then foundFlip = true end end
  assert(foundFlip, "an AH deal (far under its market value)")
  -- DE: the materials sell for more than the item costs. One item can be all three types.
  local realValue, realSupported = ns.Disenchant.Value, ns.Disenchant.Supported
  ns.Disenchant.Supported = function() return true end
  ns.Disenchant.Value = function(itemID) if itemID == 8000 then return 2000, true end return nil end
  local profits, best = O.Evaluate(8000, 50)
  assert(profits.vendor == 450 and profits.de and best == "de", "VENDOR and DE at once, DE pays more")
  assert(O.TagText(profits):find(ns.L["TAG_DE"], 1, true) and O.TagText(profits):find(ns.L["TAG_VENDOR"], 1, true))
  buyFrame.ShowSide("kaboom")
  local kaboom = buyFrame.Results.data
  assert(#kaboom >= 2, "KABOOM lists the deals, got " .. #kaboom)
  for i, row in ipairs(kaboom) do
    if i > 1 then assert(kaboom[i - 1].profit >= row.profit, "KABOOM must be sorted by profit") end
  end
  -- The type switches: only VENDOR.
  local panel = buyFrame.KaboomPanel
  panel.Kinds.ah:Click()
  panel.Kinds.de:Click()
  for _, row in ipairs(buyFrame.Results.data) do
    assert(row.profits.vendor and row.kind == "vendor", "only VENDOR deals with only VENDOR on")
  end
  assert(panel.Kinds.de.Count:GetText() ~= "0", "the DE count still shows")
  panel.Kinds.ah:Click()
  panel.Kinds.de:Click()
  ns.Disenchant.Value, ns.Disenchant.Supported = realValue, realSupported
  -- Gone: a whole scan that did not see the item takes it out of KABOOM (a ghost deal you cannot
  -- buy); seeing it again brings it back. A search that finds nothing on sale does the same.
  local function InKaboom(id)
    for _, o in ipairs(O.Ranked()) do if o.itemID == id then return true end end
    return false
  end
  assert(InKaboom(8000), "the VENDOR deal is in KABOOM")
  ns.DB.MarkGoneSince(time() + 1)
  assert(not InKaboom(8000) and not InKaboom(30000), "a whole scan without the items takes them out of KABOOM")
  ns.DB.SetSeen(8000, 50, 3)
  assert(InKaboom(8000), "seen again: back in KABOOM")
  ns.DB.MarkGone(8000)
  assert(not InKaboom(8000), "a search with nothing on sale takes it out of KABOOM")
  ns.DB.ForEachRecent(86400, function(_, record) record.g = nil end)
  assert(InKaboom(8000) and InKaboom(30000), "the marks cleared for the next tests")
  -- A random bonus ("Scouting Cloak of the Owl"): one row per bonus, searched with its own item key.
  -- (The plain item has no listing: its row showed and could never be bought.)
  ns.DB.SetVariantSeen(8000, 77, 50, 3, nil, nil, nil, 20)
  local bonusRow
  for _, o in ipairs(O.Ranked()) do if o.itemID == 8000 then bonusRow = o end end
  assert(bonusRow and bonusRow.suffix == 77 and bonusRow.level == 20, "the bonus is the row")
  buyFrame.ShowSide("kaboom")
  local kaboomRow
  for _, r in ipairs(buyFrame.Results.data) do if r.itemID == 8000 then kaboomRow = r end end
  assert(kaboomRow and kaboomRow.itemKey.itemSuffix == 77 and kaboomRow.itemKey.itemLevel == 20,
    "KABOOM searches the bonus")
  ns.DB.MarkGoneSince(time() + 1)
  assert(not InKaboom(8000), "a whole scan without the bonus takes it out too")
  ns.GetMarketDB().variants[8000] = nil
  ns.DB.ForEachRecent(86400, function(_, record) record.g = nil end)
  assert(InKaboom(8000), "back to the plain item for the next tests")
  buyFrame.ShowSide("kaboom")
end
assert(buyFrame.ResultsHeader.Tag:GetText() ~= "", "the type column must show")

step("0.8: sales speed, junk, net worth, shopping route, Profit mode, duration")
do
  -- Sales speed: 100 on sale 6 hours ago, 70 three hours ago, 40 now: 60 gone in 6 hours = 240 a day.
  local now = time()
  ns.DB.SetSeen(99901, 500, 100, now - 6 * 3600)
  ns.DB.SetSeen(99901, 510, 70, now - 3 * 3600)
  ns.DB.SetSeen(99901, 505, 40, now)
  local perDay, gone24 = ns.DB.SalesPerDay(99901)
  assert(perDay and math.floor(perDay + 0.5) == 240 and gone24 == 60, "sales per day from the scans")
  local suggestion = ns.DB.SuggestedQuantity(99901)
  assert(suggestion == 80, "post about a third of a day of sales, got " .. tostring(suggestion))
  assert(ns.Util.SalesText(99901):find("240", 1, true), "the sales text")
  assert(#ns.DB.GetSamples(99901, 24) == 3, "three scans in the last 24 hours (for the 24 h chart)")
  assert(ns.DB.SalesPerDay(99902) == nil, "no scans, no guess")

  -- Your own units are no one else's sale: a cancel between two scans takes its drop out.
  ns.DB.SetSeen(99903, 500, 100, now - 6 * 3600)
  ns.DB.SetSeen(99903, 500, 70, now - 3 * 3600)
  ns.DB.SetSeen(99903, 500, 40, now)
  ns.DB.AddOwnRemoval(99903, 20, now - 4 * 3600) -- you cancelled 20 between the first two scans
  local ownPerDay, own24 = ns.DB.SalesPerDay(99903)
  assert(own24 == 40 and math.floor(ownPerDay + 0.5) == 160, "60 left, 20 were yours: 40 " .. tostring(own24))
  -- A drop already counted as sold (a scan came after): your expiry takes it out of that day.
  ns.DB.SetSeen(99904, 300, 50, now - 9 * 3600)
  ns.DB.SetSeen(99904, 300, 30, now - 6 * 3600)
  ns.DB.SetSeen(99904, 300, 25, now - 3 * 3600)
  ns.DB.SetSeen(99904, 300, 25, now)
  local function SoldUnits(id)
    local units = 0
    for _, row in pairs(ns.DB.SoldRows(ns.DB.GetRecord(id))) do units = units + row[1] end
    return units
  end
  assert(SoldUnits(99904) == 25, "20 + 5 seen leaving: " .. SoldUnits(99904))
  ns.DB.AddOwnRemoval(99904, 15, now - 7 * 3600) -- 15 of the 20 were your expired auction
  assert(SoldUnits(99904) == 10, "your 15 are out of the sales: " .. SoldUnits(99904))
  -- Your own sale from the mail replaces the scans' drop: counted once, at its real price, and
  -- twice in the price of its day.
  ns.DB.SetSeen(99905, 1000, 10, now - 6 * 3600)
  ns.DB.SetSeen(99905, 1000, 6, now - 3 * 3600)
  ns.DB.SetSeen(99905, 1000, 6, now)
  assert(SoldUnits(99905) == 4, "4 seen leaving at 10s")
  ns.DB.AddSale(99905, 1300, 4, now - 4 * 3600)
  local row = ns.DB.SoldRows(ns.DB.GetRecord(99905))[ns.DB.DayIndex(now - 4 * 3600)]
  assert(row and row[1] == 4 and row[5] == 4 and row[6] == 5200, "4 sold, all confirmed at 13s, not 8")
  assert(ns.DB.GetMarketValue(99905) == 1300, "the price of a confirmed sale: " .. tostring(ns.DB.GetMarketValue(99905)))

  -- Junk: a grey item in the bags sells by itself when a vendor opens.
  local realInfo, realSlots, realUse = C_Container.GetContainerItemInfo, C_Container.GetContainerNumSlots,
    C_Container.UseContainerItem
  local used = {}
  C_Container.GetContainerNumSlots = function(bag) return bag == 0 and 1 or 0 end
  C_Container.GetContainerItemInfo = function(bag, slot)
    if bag == 0 and slot == 1 and not used[1] then return { itemID = 8000, quality = 0, stackCount = 2 } end
    return nil
  end
  C_Container.UseContainerItem = function(bag, slot) used[slot] = true end
  ns.Junk.testing = true
  FireGameEvent("MERCHANT_SHOW")
  RunPending()
  ns.Junk.testing = nil
  C_Container.GetContainerItemInfo, C_Container.GetContainerNumSlots, C_Container.UseContainerItem =
    realInfo, realSlots, realUse
  assert(used[1], "the grey item was sold")
  assert(ChatHas("junk"), "the chat says how much it made")

  -- Bound items (soulbound) are counted for crafting, but kept apart and worth nothing.
  do
    local realInfo2 = C_Container.GetContainerItemInfo
    local realSlots2 = C_Container.GetContainerNumSlots
    C_Container.GetContainerNumSlots = function(bag) return bag == 0 and 2 or 0 end
    C_Container.GetContainerItemInfo = function(bag, slot)
      if bag ~= 0 then return nil end
      if slot == 1 then return { itemID = 2589, stackCount = 20, isBound = false } end
      if slot == 2 then return { itemID = 2589, stackCount = 5, isBound = true } end
    end
    ns.Inventory.ScanBags()
    local inv = ns.Account.Me().inventory
    assert(inv.bags[2589] == 25 and inv.bagsBound[2589] == 5, "25 counted, 5 of them bound")
    assert(ns.Inventory.Sellable(inv.bags[2589], inv.bagsBound, 2589) == 20, "20 can be sold")
    local value = ns.DB.GetLatest(2589) or ns.Compat.GetVendorPrice(2589) or 0
    local before = ns.Worth.Of(ns.Account.Me()).items
    inv.bagsBound = {}
    assert(value == 0 or ns.Worth.Of(ns.Account.Me()).items == before + 5 * value, "the bound 5 are worth nothing")
    C_Container.GetContainerItemInfo, C_Container.GetContainerNumSlots = realInfo2, realSlots2
    ns.Inventory.ScanBags()
  end

  -- Net worth: gold, items and auctions, and today's snapshot for the Vault.
  local worth = ns.Worth.Now()
  assert(worth.total >= worth.gold and worth.total == worth.gold + worth.items + worth.auctions, "net worth adds up")
  ns.Worth.Snapshot()
  local series = ns.Worth.Series(nil, 7)
  assert(series.hasData and series.total[7] > 0, "the Vault draws the net worth by day")

  -- Shopping route: two vendors, the closest first; at the stop one click buys.
  local here = { mapID = 1454, x = 0.5, y = 0.5, continent = 1, wx = 500, wy = 500 }
  local near = { name = "Near", mapID = 1454, x = 0.52, y = 0.5, continent = 1, wx = 520, wy = 500 }
  local far = { name = "Far", mapID = 1454, x = 0.9, y = 0.5, continent = 1, wx = 900, wy = 500 }
  local realHere = ns.Vendors.Here
  ns.Vendors.Here = function() return here end
  local stops = ns.VendorRoute.Build({
    { itemID = 3466, buy = 2000, shop = far, npcID = 2 },
    { itemID = 2320, buy = 10, shop = near, npcID = 1 },
  })
  ns.Vendors.Here = realHere
  assert(#stops == 2 and stops[1].shop.name == "Near", "the closest vendor first")
  local bought = {}
  function BuyMerchantItem(index, qty) bought[#bought + 1] = { index = index, qty = qty } end
  ns.VendorRoute.Start({ { itemID = 2320, buy = 10, shop = near, npcID = 1 } })
  local savedItems = merchantItems
  merchantItems = { { 2320, 10, 1 } }
  assert(ns.VendorRoute.BuyHere() == 1 and #bought >= 1 and bought[1].index == 1, "one click buys the stop's items")
  merchantItems = savedItems
  assert(not ns.VendorRoute.Current(), "the route ends after the last stop")

  -- The Goblin Vendor: buy back everything; sell what a vendor pays more for, after a list you agree to.
  do
    local back = 2
    function GetNumBuybackItems() return back end
    function BuybackItem() back = back - 1 end
    merchantItems = { { 2320, 10, 1 } }
    FireGameEvent("MERCHANT_SHOW")
    RunPending()
    local vp = ns.VendorPanel.GetFrame()
    assert(vp and vp:IsShown(), "the Goblin Vendor opens with the vendor")
    vp.Buyback:Click()
    assert(back == 0, "everything bought back")
    assert(vp.Restock == nil and ns.VendorPlus.Restock == nil, "no restock anymore")
    -- A Junk Fang: 50c on the auction house, 5s at a vendor: the vendor pays more.
    ns.DB.SetSeen(8000, 50, 3, time())
    local realInfo, realSlots, realUse = C_Container.GetContainerItemInfo, C_Container.GetContainerNumSlots,
      C_Container.UseContainerItem
    local sold = {}
    C_Container.GetContainerNumSlots = function(bag) return bag == 0 and 2 or 0 end
    C_Container.GetContainerItemInfo = function(bag, slot)
      if bag == 0 and slot == 1 and not sold[1] then return { itemID = 8000, quality = 1, stackCount = 3 } end
      if bag == 0 and slot == 2 then return { itemID = 8000, quality = 1, stackCount = 1, isBound = true } end
      return nil
    end
    C_Container.UseContainerItem = function(_, slot) sold[slot] = true end
    local better = ns.VendorPlus.VendorBetter()
    assert(#better == 1 and better[1].slot == 1 and better[1].value == 1500, "the free fangs, never the bound one")
    -- The list: one row per item, per unit: what the NPC pays, the AH price, sold a day.
    ns.DB.AddSale(8000, 50, 7, time() - 3600)
    local rows = ns.VendorPlus.VendorBetterItems()
    assert(#rows == 1 and rows[1].itemID == 8000 and rows[1].count == 3 and rows[1].npc == 500
      and rows[1].ahPrice == 50 and math.abs(rows[1].perDay - 7 / 14) < 0.001 and not rows[1].keep,
      "Junk Fang x3: NPC 5s, AH 50c, 0.5 a day")
    vp.List:SetData(rows, true)
    ns.VendorPanel.Refresh()
    assert(vp.Better:IsEnabled(), "the button sells the checked items")
    -- Unchecked: you keep it; nothing to sell, the button waits.
    ns.VendorPlus.SetKeep(8000, true)
    assert(#ns.VendorPlus.ToSell() == 0 and not vp.Better:IsEnabled(), "kept: nothing to sell")
    assert(ns.VendorPlus.SellVendorBetter() == 0, "the button sells nothing kept")
    ns.VendorPlus.SetKeep(8000, false)
    assert(#ns.VendorPlus.ToSell() == 1 and vp.Better:IsEnabled(), "checked again")
    ns.Junk.testing = true
    assert(ns.VendorPlus.SellVendorBetter() == 1)
    RunPending()
    ns.Junk.testing = nil
    assert(sold[1] and not sold[2], "sold to the vendor")
    C_Container.GetContainerItemInfo, C_Container.GetContainerNumSlots, C_Container.UseContainerItem =
      realInfo, realSlots, realUse

    -- Buy here, sell on the auction house: Coarse Thread at 10c here, 1s on the auction house.
    -- Sold before: it comes first; with only a listing, it shows too (no sale seen yet). A bundle of 5
    -- counts per unit; an item that pays too little, or sold for tokens, never shows.
    merchantItems = { { 2320, 10, 1 }, { 2321, 500, 5 }, { 2324, 25, 1 } }
    ns.DB.SetSeen(2320, 100, 20, time())
    ns.DB.AddSale(2320, 100, 10, time() - 3600)
    ns.DB.SetSeen(2321, 300, 4, time()) -- 100c each here, 300c there, no sale seen
    ns.DB.SetSeen(2324, 26, 9, time()) -- 25c here, 26c there: the cut eats it
    local resale = ns.VendorPlus.ResaleHere()
    assert(#resale == 2 and resale[1].itemID == 2320 and resale[1].proven and resale[1].buy == 10
      and resale[1].sell == 99 and resale[1].profit == ns.Pricing.Net(99) - 10,
      "thread first, sold before: " .. #resale)
    assert(resale[2].itemID == 2321 and not resale[2].proven and resale[2].bundle == 5 and resale[2].buy == 100,
      "the bundle, per unit, no sale seen yet")
    ns.VendorPanel.Refresh()
    assert(vp.Resale and not vp.ResaleEmpty:IsShown(), "the resale list shows")
    -- How many are on sale and sell a day, and the rest on hover.
    assert(resale[1].onSale == 20 and resale[2].onSale == 4, "units on sale at the last scan")
    local facts = ns.VendorPlus.ItemFacts(2320)
    assert(facts.cheapest == 100 and facts.onSale == 20 and facts.perDay > 0 and facts.npc, "what is known of the thread")
    local first = vp.Resale.rows[1]
    assert(first.OnSale:GetText() == "20", "the On sale column: " .. tostring(first.OnSale:GetText()))
    first:GetScript("OnEnter")(first)
    first:GetScript("OnLeave")(first)
    bought = {}
    assert(ns.VendorPlus.BuyResale(resale[1]) == 1 and bought[1].index == 1, "one click buys one")
    function GetMerchantItemMaxStack() return 20 end
    local savedMoney = GetMoney
    GetMoney = function() return 150 end
    assert(ns.VendorPlus.BuyResale(resale[1], true) == 15 and bought[2].qty == 15, "a stack, no more than you can pay")
    GetMoney = savedMoney
    assert(ns.VendorPlus.BuyResale(resale[2], true) == 1, "a bundle: one purchase")

    merchantItems = savedItems
    FireGameEvent("MERCHANT_CLOSED")
    assert(not vp:IsShown(), "closes with the vendor")
  end

  -- Profit mode: every recipe you can make, with the cost, the price it last SOLD for, how many are
  -- on sale and the profit in %. A recipe without a sale shows "?" (never hidden).
  local tailoring = { name = "Tailoring", id = 197, rank = 150 }
  ns.Crafting.GetRecipe(2963).p = "Tailoring" -- the bolt recipe, read from the profession window
  ns.DB.AddSale(2996, 4000, 3, time() - 2 * 86400)
  ns.DB.AddSale(2996, 3000, 2, time() - 3600) -- the last day that sold: 30s each
  local rows, guess = ns.ProfitCrafts.Rows(tailoring)
  local bolt
  for _, row in ipairs(rows) do if row.id == 2963 then bolt = row end end
  -- The price to sell at: the market value (what sold); without one, the auction house now.
  local sellAt = ns.DB.GetMarketValue(2996) or ns.DB.GetLatest(2996) or 3000
  assert(not guess and bolt and bolt.cost > 0 and bolt.lastSold == 3000 and bolt.sell == sellAt, "bolts: " .. #rows)
  assert(bolt.ahNow == ns.DB.GetLatest(2996), "the AH price now")
  assert(bolt.profit == math.floor(ns.Verdict.AuctionNet(2996, sellAt, 1) - bolt.cost) and bolt.percent,
    "profit at the market value, after the cut (and the deposit when it sells slowly)")
  assert(bolt.mine and bolt.crafters[1] == ns.Account.Me() and ns.ProfitCrafts.Crafter(bolt) == nil, "you make it")
  assert(bolt.onSale == (ns.DB.GetRecord(2996) or {}).q, "how many are on sale")
  assert(ns.DB.GetLastSold(2996) == 3000 and ns.DB.GetLastSold(999999) == nil, "last sold price")
  local most = ns.ProfitCrafts.MaxCrafts(bolt.recipe)
  assert(most >= 1, "the market has linen for some bolts")
  local lines = ns.ProfitCrafts.Lines(bolt.recipe, 3)
  assert(lines[1] and lines[1].itemID == 2589 and lines[1].need == 6, "linen to buy for 3 bolts")
  -- A craft that makes 2 to 4 (WoW: Forever's Heavy Dynamite makes 3): the cost of one item is the
  -- materials over 3, the average rounded down; 2 to 3 counts as 2.
  local boltRecipe = ns.Crafting.GetRecipe(2963)
  local savedQn, savedQx = boltRecipe.qn, boltRecipe.qx
  local function BoltRow()
    for _, row in ipairs(ns.ProfitCrafts.Rows(tailoring)) do if row.id == 2963 then return row end end
  end
  boltRecipe.qn, boltRecipe.qx = 2, 4
  assert(BoltRow().cost == math.floor(bolt.cost / 3 + 0.5), "2 to 4 a craft: a third, got " .. BoltRow().cost)
  assert(ns.ProfitCrafts.Lines(boltRecipe, 3)[1].need == 2, "3 items: one craft of linen")
  boltRecipe.qn, boltRecipe.qx = 2, 3
  assert(BoltRow().cost == math.floor(bolt.cost / 2 + 0.5), "2 to 3: counted as 2")
  boltRecipe.qn, boltRecipe.qx = savedQn, savedQx
  -- How many to make, then the shopping list of the Buy tab.
  local listName, ah = ns.ProfitCrafts.MakeList(bolt, 3)
  local list = ns.Lists.Get(listName)
  assert(list and #ah >= 1 and ah[1].itemID == 2589, "a shopping list for 3 bolts: " .. tostring(listName))
  -- Vendor materials: their vendors go on the map, with the quantity this recipe needs.
  local realShops = ns.Vendors.ShopsFor
  local shop = { name = "Thread Seller", zone = "Orgrimmar", mapID = 1454, x = 0.5, y = 0.5 }
  ns.Vendors.ShopsFor = function(itemID) return itemID == 2320 and { { shop = shop, npcID = 77, price = 10 } } or {} end
  local realPrice = ns.Leveling.UnitPrice
  ns.Leveling.UnitPrice = function(itemID) if itemID == 2320 then return 10, "vendor" end return realPrice(itemID) end
  local thread = { id = 99002, recipe = { r = { { 2320, 4 } }, o = 2997, qn = 1 } }
  local route, unknown = ns.ProfitCrafts.MarkVendors({ recipe = thread.recipe }, 5)
  assert(#route == 1 and route[1].npcID == 77 and route[1].items[1].qty == 20 and #unknown == 0, "the vendor is on the map")
  ns.Vendors.ShopsFor, ns.Leveling.UnitPrice = realShops, realPrice
  ns.VendorRoute.Stop()
  -- Before the profession window was ever opened: what your skill allows, marked as a guess.
  local cooking = { name = "Cooking", id = 185, rank = 300 }
  local guessed, isGuess = ns.ProfitCrafts.Rows(cooking)
  assert(isGuess and #guessed > 0, "recipes your skill allows: " .. #guessed)
end
step("opportunities: vendor items for the auction house")
do
  -- Two vendors sell Strong Flux; the AH pays 45s. The cheap one is closer to the AH.
  ns.DB.SetSeen(3466, 4500, 20)
  local savedItems = merchantItems
  fakeMap.x = 0.6 -- 100 yards from the auction house we opened at 0.5
  npcUnit = { name = "Saru Steelfury", guid = "Creature-0-1-2-3-3356-000001" }
  merchantItems = { { 3466, 2000, 1 }, { 2901, 81, 1 } }
  FireGameEvent("MERCHANT_SHOW")
  fakeMap.x, fakeMap.subzone = 0.9, "Valley of Spirits"
  npcUnit = { name = "Far Vendor", guid = "Creature-0-1-2-3-9999-000002" }
  merchantItems = { { 3466, 2500, 1 } }
  FireGameEvent("MERCHANT_SHOW")
  npcUnit, merchantItems, fakeMap.x, fakeMap.subzone = nil, savedItems, 0.5, "The Drag"
  assert(ns.Vendors.NpcID("Creature-0-1-2-3-3356-000001") == 3356, "the NPC ID from its GUID")
  local mine, items, listed = ns.Vendors.Counts()
  assert(mine == 2 and items >= 2, "two vendors opened, and their items known")
  assert(listed > 500, "the 1.12 vendor list comes with the addon, got " .. listed)
  local flux
  ns.Vendors.ResetIndex()
  -- Never seen selling: not listed (NPC To AH shows only what really sold).
  assert(ns.Opportunities.Resale(3466) == nil, "a listing alone, never sold: no row")
  -- It sold for 50s, ten days ago: listed, posted under the cheaper listing of now (45s).
  for i = 10, 12 do ns.DB.AddSale(3466, 5000, 2, time() - i * 86400) end
  local started = os.clock()
  local resale = ns.Opportunities.VendorResale()
  assert(os.clock() - started < 0.5, "the vendor list must stay fast")
  for _, row in ipairs(resale) do if row.itemID == 3466 then flux = row end end
  assert(flux and flux.buy == 2000 and flux.shop.name == "Saru Steelfury", "the cheapest vendor wins")
  assert(flux.confirmed and flux.distance and flux.distance <= 100.5, "a vendor you opened, 100 yards or less from an AH")
  assert(flux.percent > 1 and flux.profit == ns.Pricing.Net(ns.Compat.RoundPrice(4499)) - 2000, "profit in %")
  assert(ns.Vendors.PlaceName(flux.shop) == "Orgrimmar - The Drag", "city and district")
  assert(AUCTIONDETONATOR_DB.vendorBuy[3466] == 2000, "the vendor price is kept for crafting too")
  assert(flux.proven and flux.sold == 6 and math.abs(flux.perDay - 6 / 14) < 1e-9, "6 sold in 14 days")
  -- An AH price seen days ago, and nothing sold: no row (the profit could be long gone).
  do
    local record = ns.DB.GetRecord(3466)
    local savedT, savedSold = record.t, record.s
    record.t, record.s = time() - 3 * 86400, nil
    assert(ns.Opportunities.Resale(3466) == nil, "an old listing price alone is no deal")
    record.s = savedSold
    local old = ns.Opportunities.Resale(3466)
    assert(old and old.sell == ns.Compat.RoundPrice(4999), "an old listing: what sold is the basis")
    record.t = savedT
    assert(ns.Opportunities.Resale(3466).sell == ns.Compat.RoundPrice(4499), "fresh again: under the listing")
  end
  -- The tooltip (at the vendor or in the bags): NPC price and shop, AH resale, profit, GREAT DEAL.
  do
    local npc, resale
    for _, line in ipairs(ns.Tooltip.BuildLines(3466, 1, true)) do
      if line[1] == ns.L["TT_NPC_BUY"] then npc = line[2] end
      if line[1] == ns.L["TT_RESALE"] then resale = line[2] end
    end
    assert(npc and npc:find("Saru Steelfury", 1, true), "the cheapest vendor in the tooltip")
    assert(resale and resale:find(ns.Util.FormatMoney(flux.profit), 1, true) and resale:find("%", 1, true),
      "profit and % in the tooltip")
    assert(resale:find(ns.L["TT_GREAT_DEAL"], 1, true), "GREAT DEAL when buying from the NPC pays")
  end
  SlashCmdList["AUCTIONDETONATOR"]("opps")
  local ot = ns.OpportunitiesTab.frame
  assert(ot and ot:IsShown() and ot.ProvenOnly == nil, "NPC To AH: only what sells, always (no box)")
  for _, row in ipairs(ot.List.data) do assert(row.proven, "only items seen selling") end
  -- The tab: best percent first (no profit or % column); NPC price, on sale, AH price, sold/day, cities.
  assert(ot.List.data[1], "the NPC To AH tab lists the flux")
  for i, row in ipairs(ot.List.data) do
    local shown = ot.List.rows[i]
    if row.itemID == 3466 and shown then
      assert(shown.Profit == nil and shown.Percent == nil, "no profit, no %")
      assert(shown.Sell:GetText() == ns.Util.FormatMoney(row.sell) and shown.PerDay:GetText():find("<1", 1, true),
        "AH price, <1 a day (and the word for low sales after it since the 31/10/2026 redesign)")
      assert(shown.Where == nil, "no cities column (05/11/2026): the city is on the card")
    end
  end
  assert(ns.OpportunitiesTab.PerDayText(0) == "0" and ns.OpportunitiesTab.PerDayText(0.4) == "<1"
    and ns.OpportunitiesTab.PerDayText(12.4) == "12", "sold a day")
  local cities = ns.Vendors.CitiesFor(3466)
  assert(cities[1] == "Orgrimmar", "the cheapest vendor's city first, each city once")
  for i = 2, #cities do assert(cities[i] ~= cities[1], "each city once") end
  -- It sold for less than the listing: the profit uses what really sold.
  do
    SoldHistory(3466, 3000, 3, 2)
    local sold
    for _, row in ipairs(ns.Opportunities.VendorResale()) do if row.itemID == 3466 then sold = row end end
    assert(sold.proven and sold.sold > 0 and sold.soldPrice == 3000, "seen selling: proven")
    assert(sold.profit < flux.profit, "the sold price, lower than the listing, is the basis")
  end
  for i = 2, #ot.List.data do assert(ot.List.data[i - 1].percent >= ot.List.data[i].percent, "sorted by %") end
  -- A click only picks the line (05/11/2026): the map changes only with "Show on the map".
  ns.MapPins.Clear()
  fakeMap.pin = nil
  ot.List.rows[1]:Fire("OnClick")
  local first = ot.List.data[1]
  assert(#ns.MapPins.Current() == 0 and not fakeMap.pin, "a click on a line puts no pin")
  assert(ot.selected == first and ot.Card.Body:IsShown(), "the card shows the line picked")
  local choice, choices = ns.OpportunitiesTab.PickedChoice(first)
  assert(choice and #choices >= 1, "the cities where it is sold")
  local shownCity = #choices > 1 and ot.Card.CityPick:GetText() or ot.Card.City.Text and ot.Card.City.Text:GetText()
  assert(shownCity == nil or shownCity == choice.city, "the card names the city picked: " .. tostring(shownCity))
  assert(ot.Card.Lines[1].Value:GetText() == choice.entry.shop.name, "the vendor of that city")
  -- Show on the map: one pin (and the game's waypoint) on that city's vendor.
  ot.Card.MapButton:Click()
  local pinned = ns.MapPins.Current()
  assert(#pinned == 1 and fakeMap.pin and pinned[1].mapID == choice.entry.shop.mapID, "one pin, on the vendor picked")
  assert(ot.Status:GetText():find(choice.entry.shop.name, 1, true), "the status names the vendor")
  -- Sold in several cities: the menu picks another one, and the card follows it.
  do
    local many
    for _, row in ipairs(ot.List.data) do
      if #ns.OpportunitiesTab.CityChoices(row.itemID) > 1 then many = row break end
    end
    if many then
      ns.OpportunitiesTab.Pick(many)
      local list = ns.OpportunitiesTab.CityChoices(many.itemID)
      assert(ot.Card.CityPick:IsShown() and not ot.Card.City:IsShown(), "several cities: a menu")
      ot.Card.CityPick:Click()
      local popup = ot.Card.CityPick.popup
      assert(popup and popup.buttons[2], "the menu lists the cities")
      popup.buttons[2]:Click()
      assert(ot.Card.CityPick:GetText() == list[2].city and ot.Card.Lines[1].Value:GetText() == list[2].entry.shop.name,
        "another city picked: its vendor")
      ot.Card.MapButton:Click()
      assert(ns.MapPins.Current()[1].mapID == list[2].entry.shop.mapID, "the pin on that city's vendor")
    end
  end
  -- Only vendors in this city.
  ot.HereOnly:Click()
  for _, row in ipairs(ot.List.data) do
    local ok = false
    for _, e in ipairs(ns.Vendors.ShopsFor(row.itemID)) do if e.shop.mapID == fakeMap.mapID then ok = true end end
    assert(ok and row.shop.mapID == fakeMap.mapID, "only vendors in Orgrimmar")
  end
  ot.HereOnly:Click()
  -- A route: one numbered pin per stop, all of them on the map at once.
  ns.VendorRoute.Start({ ot.List.data[1], ot.List.data[2], ot.List.data[3] })
  local _, _, stops = ns.VendorRoute.Current()
  assert(#ns.MapPins.Current() == stops and stops >= 1, "one pin per stop")
  ns.VendorRoute.Next()
  assert(#ns.MapPins.Current() == math.max(stops - 1, 0), "the pins of the stops left")
  ns.VendorRoute.Stop()
  assert(#ns.MapPins.Current() == 0, "no pins after the route")
  ot.MinPercent:Click() ot.MinPercent:Click() ot.MinPercent:Click() ot.MinPercent:Click() -- 100% or more
  for _, row in ipairs(ot.List.data) do assert(row.percent >= 1, "the minimum % filters") end
  ot.MinPercent:Click()
end

---------------------------------------------------------------- tooltip, API, misc
step("tooltip")
-- The checks below read the price lines from the top: the verdict line (on top when it is on) has its
-- own test (Engine/Verdict.lua, further down).
ns.Config.Set("tooltipVerdict", false)
local function FakeTooltip()
  local t = { lines = {} }
  function t:AddDoubleLine(left, right) self.lines[#self.lines + 1] = left .. " | " .. right end
  function t:Show() end
  function t:GetOwner() return nil end
  return t
end
local tip = FakeTooltip()
tooltipCallback(tip, { id = 2589 })
for _, line in ipairs(tip.lines) do print("  " .. line) end
assert(#tip.lines >= 2 and tip.lines[2]:find(ns.L["TT_VENDOR"], 1, true), "AH and Vendor first, got " .. #tip.lines)
for _, line in ipairs(tip.lines) do
  assert(not line:find("Gold Nose", 1, true), "no Gold Nose line any more (it read like a sales count)")
end
assert(tip.lines[1]:find(ns.L["TT_AH"], 1, true) and not tip.lines[1]:find("ago", 1, true), "AH: one item's price, no age")
-- Over a stack of 20 in the bags: unit prices, then the value of the stack.
do
  local stackTip = FakeTooltip()
  function stackTip:GetOwner() return { GetBagID = function() return 0 end, GetID = function() return 7 end } end
  local realInfo = C_Container.GetContainerItemInfo
  C_Container.GetContainerItemInfo = function(bag, slot)
    if bag == 0 and slot == 7 then return { stackCount = 20, itemID = 2589 } end
    return realInfo(bag, slot)
  end
  tooltipCallback(stackTip, { id = 2589 })
  C_Container.GetContainerItemInfo = realInfo
  local unit = ns.DB.GetLatest(2589)
  local all = table.concat(stackTip.lines, " ;; ")
  assert(all:find(ns.L["TT_AH"] .. " | " .. ns.Util.FormatMoney(unit), 1, true), "AH line: the unit price")
  local soldUnit = ns.DB.GetSold(2589) or ns.Compat.GetVendorPrice(2589)
  assert(all:find(string.format(ns.L["TT_STACK"], 20) .. " | " .. ns.Util.FormatMoney(soldUnit * 20), 1, true),
    "stack value line: what it sold for x 20: " .. all)
  assert(all:find(ns.L["TT_MARKET_SOLD"], 1, true), "the sold price line")
end
-- One option for the price lines, one for the inventory lines.
ns.Config.Set("tooltipPrices", false)
ns.Config.Set("tooltipInventory", false)
tip = FakeTooltip()
tooltipCallback(tip, { id = 2589 })
assert(#tip.lines == 0)
ns.Config.Set("tooltipPrices", true)
ns.Config.Set("tooltipInventory", true)
assert(AUCTIONDETONATOR_CONFIG.tooltipScore == nil, "the old option must be gone")

---------------------------------------------------------------- search, filters, chart
step("search: best match first")
ns.BuyTab.ShowAndSearch("Copper Ore")
RunPending()
-- The search's own order (best match first) is the list's source; what shows starts from the cheapest.
assert(buyFrame.Results.source[1].itemID == 2770, "Copper Ore must be first")
ns.BuyTab.ShowAndSearch("copper")
RunPending()
local copper = buyFrame.Results.source
assert(#copper == 5, "five copper items expected, got " .. #copper)
for i = 1, 4 do
  assert(copper[i].sortName:find("^Copper"), "names that start with the text come first: " .. copper[i].sortName)
end
assert(copper[5].sortName == "Rough Copper Bomb", "a word in the middle comes after")

step("search: sorted by a column title")
do
  local results = buyFrame.Results
  local function Shown(field)
    local values = {}
    for i, row in ipairs(results.data) do
      values[i] = row[field]
    end
    return values
  end
  local function Ordered(values, desc)
    for i = 2, #values do
      local a, b = values[i - 1], values[i]
      if b ~= nil and (a == nil or (desc and a < b) or (not desc and a > b)) then
        return false
      end
    end
    return true
  end
  local function SortButton(text)
    for _, child in ipairs({ buyFrame.ResultsHeader:GetChildren() }) do
      if child.title and child.title:GetText() == string.upper(text) then
        return child
      end
    end
  end
  assert(#results.data == 5, "the five copper items must show")
  assert(Ordered(Shown("minPrice")), "a search must start from the cheapest")
  local qty = SortButton(ns.L["COL_AVAILABLE"])
  assert(qty, "the Available title must sort the list")
  qty:Fire("OnClick", "LeftButton")
  assert(Ordered(Shown("totalQuantity"), true), "Available: the most first")
  assert(qty.Arrow:IsShown(), "the arrow must show on the sorted column")
  assert(not SortButton(ns.L["COL_PRICE"]).Arrow:IsShown(), "only the sorted column has the arrow")
  qty:Fire("OnClick", "LeftButton")
  assert(Ordered(Shown("totalQuantity")), "a second click turns the order around")
  -- A row's place in the search stays its place in the source (what selecting and buying use).
  local first = results.rows[1]
  assert(results.source[first.dataIndex] == first.data, "dataIndex must point into the search's own order")
  -- The choice is kept: the next search comes sorted the same way.
  ns.BuyTab.ShowAndSearch("copper")
  RunPending()
  assert(Ordered(Shown("totalQuantity")), "the next search keeps the sorted column")
  SortButton(ns.L["COL_ITEM"]):Fire("OnClick", "LeftButton")
  local names = {}
  for i, row in ipairs(results.data) do
    names[i] = string.lower(row.sortName)
  end
  assert(Ordered(names), "Item: A to Z")
  ns.Config.Set("sortBy", {})
  ns.BuyTab.ShowAndSearch("copper")
  RunPending()
  assert(Ordered(Shown("minPrice")), "with no choice kept, the cheapest first again")
end

step("search: typo finds the item")
ns.BuyTab.ShowAndSearch("Cooper Ore")
RunPending()
assert(buyFrame.Results.source[1] and buyFrame.Results.source[1].itemID == 2770, "a typo must still find Copper Ore")
local statusText = buyFrame.Status:GetText()
assert(statusText == string.format(ns.L["RESULTS_X_FUZZY"], #buyFrame.Results.data),
  "the status must say close names were added: " .. statusText)

step("filters: category tree, quality, level")
buyFrame.FilterButton:Click()
local fp = buyFrame.Filters
assert(fp:IsShown(), "filter panel must open")
local function RowNamed(name)
  for _, row in ipairs(fp.List.data) do
    if row.category and row.category.name == name then return row end
  end
end
assert(not RowNamed("WoW Token"), "the token category must be hidden")
-- A short panel: the category list shows only the rows that fit, nothing goes over the buttons.
do
  local getHeight = fp.List.GetHeight
  fp.List.GetHeight = function() return 5 * 18 end
  fp.List:FitRows()
  assert(fp.List.numRows == 5 and not fp.List.rows[6]:IsShown(), "5 rows fit, the 6th hides")
  fp.List.GetHeight = function() return 13 * 18 end
  fp.List:FitRows()
  assert(fp.List.numRows == 13, "all rows again")
  fp.List.GetHeight = getHeight
end
fp.List.rows[3]:Fire("OnClick") -- Armor (row 1 is "All categories")
assert(RowNamed("Leather"), "Armor must expand")
local leatherIndex
for i, row in ipairs(fp.List.data) do if row.category and row.category.name == "Leather" then leatherIndex = i end end
fp.List.rows[leatherIndex]:Fire("OnClick")
assert(fp.selectedPath == "Armor > Leather", "path: " .. tostring(fp.selectedPath))
fp.Quality:Click()
fp.MinLevel:SetText("10")
fp.MaxLevel:SetText("60")
fp.MinLevel:Fire("OnTextChanged", true)
assert(buyFrame.FilterButton:GetText():find("3"), "three filters on: " .. buyFrame.FilterButton:GetText())
ns.BuyTab.ShowAndSearch("")
RunPending()
local q = calls.lastQuery
assert(q.itemClassFilters[1].classID == 4 and q.itemClassFilters[1].subClassID == 2, "category filter must be sent")
assert(q.minLevel == 10 and q.maxLevel == 60, "level range must be sent")
local hasCommon = false
for _, f in ipairs(q.filters) do if f == Enum.AuctionHouseFilter.CommonQuality then hasCommon = true end end
assert(hasCommon, "quality filter must be sent")
assert(buyFrame.Results.data[1] and buyFrame.Results.data[1].itemID == 2309, "only armor must come back")
ns.FilterPanel.Reset(fp)
assert(buyFrame.FilterButton:GetText() == ns.L["FILTERS"])

step("price chart: 7, 14 and 30 days")
for i = 1, 20 do ns.DB.AddSale(2589, 100 + i, 5, time() - i * 86400) end -- the chart draws what SOLD
ns.BuyTab.ShowAndSearch("Linen Cloth")
RunPending()
buyFrame.Results.rows[1]:Fire("OnClick", "LeftButton")
RunPending()
local chart = buyFrame.Detail.Chart
chart.RangeButtons[7]:Click()
assert(chart.points == 7, "7 days of data expected, got " .. tostring(chart.points))
chart.RangeButtons[14]:Click()
assert(chart.points == 14 and AUCTIONDETONATOR_CONFIG.chartDays == 14)
chart.RangeButtons[30]:Click()
assert(chart.points == 21, "20 old days + today, got " .. tostring(chart.points))
assert(sellFrame.Details.Chart, "the Sell tab has the chart too")
-- The dashed line is the average of the period (every unit sold counts once); the left column shows
-- the highest, the average and the lowest.
local pts = ns.PriceChart.Points(2589, 30)
assert(chart.middle == ns.PriceChart.Average(pts) and chart.high > chart.low, "the dashed line is the average")
assert(chart.MidLabel:GetText() == ns.Util.FormatMoney(chart.middle), "the average on the left, on its line")
assert(chart.MaxLabel:GetText() == ns.Util.FormatMoney(chart.high) or chart.MaxLabel:GetText() == "",
  "the highest on the left (unless it would sit on the average)")
assert(chart.MinLabel:GetText() == ns.Util.FormatMoney(chart.low) or chart.MinLabel:GetText() == "",
  "the lowest on the left (unless it would sit on the average)")
chart.RangeButtons[7]:Click()
-- Add to list: a menu with your lists and "New list..." (it needed a list picked in the Lists
-- panel first, else a red "Pick a list first").
do
  local bd = buyFrame.Detail
  bd.AddToList:Click()
  local popup = bd.AddToList.popup
  local names = ns.Lists.Names()
  assert(popup and popup:IsShown() and popup.buttons[#names + 1]:GetText() == ns.L["SNIPER_LIST_NEW"],
    "the lists, then New list")
  popup.buttons[#names + 1]:Click()
  AnswerYes("From Menu")
  local made = ns.Lists.Get("From Menu")
  assert(made and made.items[1] and made.items[1].id == 2589, "New list... makes the list with the item")
  assert(buyFrame.ListsPanel.Picker:GetValue() == "From Menu", "the Lists panel shows it")
  ns.Lists.Delete("From Menu")
end
-- The item page: no list column titles over it, and its facts in labelled columns.
assert(not buyFrame.ResultsHeader:IsShown(), "no list titles over the item page")
assert(buyFrame.Detail.Info7d:GetText() ~= "" and buyFrame.Detail.InfoNow:GetText() ~= ""
  and buyFrame.Detail.InfoNow:GetText() ~= "...", "labelled facts: 7 days, on sale now")
-- One mouse area for the whole chart: the tooltip goes to the point nearest the cursor, so two
-- sales a minute apart (60s and 1s, one over the other) both show (one area per point overlapped).
do
  assert(#chart.hitPoints == chart.points, "every point can be hovered")
  for _, point in ipairs(chart.hitPoints) do
    assert(ns.PriceChart.NearestPoint(chart, point.x, point.y) == point, "each point is the nearest to itself")
  end
  local saved = chart.hitPoints
  local high, low = { x = 400, y = 90 }, { x = 401, y = 5 }
  chart.hitPoints = { high, low }
  assert(ns.PriceChart.NearestPoint(chart, 401, 8) == low, "the low point next to the high one")
  assert(ns.PriceChart.NearestPoint(chart, 400, 85) == high, "and the high one")
  chart.hitPoints = saved
  local realCursor = GetCursorPosition
  GetCursorPosition = function() return 150, 60 end
  chart.GetLeft, chart.GetBottom, chart.GetEffectiveScale = function() return 0 end, function() return 0 end,
    function() return 1 end
  chart.Hover:Fire("OnEnter") -- the mouse over a faded example point: no Lua error
  chart.Hover:Fire("OnLeave")
  GetCursorPosition = realCursor
end

-- The search syntax of the Buy tab: name/x40/2s/i20-30/uncommon/10-25/usable/exact.
do
  local SS = ns.SearchSyntax
  local p = SS.Parse("Linen Cloth/x40/2s/i20-30/uncommon/10-25/usable/exact")
  assert(p.name == "Linen Cloth" and p.maxQty == 40 and p.maxPrice == 200 and p.minIlvl == 20 and p.maxIlvl == 30
    and p.quality == 2 and p.minLevel == 10 and p.maxLevel == 25 and p.usable and p.exact and p.parts == 7, "every part")
  assert(SS.ParseMoney("2g50s3c") == 25003 and SS.ParseMoney("abc") == nil and SS.ParseMoney("12") == nil, "prices")
  assert(#SS.FilterRows({ maxPrice = 150 }, { { minPrice = 100 }, { minPrice = 200 } }) == 1, "the price part")
  local q = SS.ApplyToQuery(SS.Parse("sword/rare/usable"), { filters = {} })
  assert(q.text == "sword" and #q.filters >= 2, "quality and usable go to the game's search")
  -- Linen at 1s 20c: "/1s" finds nothing, "/2s" finds it. The search is remembered; a star saves it.
  ns.BuyTab.ShowAndSearch("Linen Cloth/1s")
  RunPending()
  local found = false
  for _, row in ipairs(buyFrame.Results.data or {}) do if row.itemID == 2589 then found = true end end
  assert(not found, "over 1s: no linen")
  ns.BuyTab.ShowAndSearch("Linen Cloth/2s")
  RunPending()
  found = false
  for _, row in ipairs(buyFrame.Results.data or {}) do if row.itemID == 2589 then found = true end end
  assert(found, "up to 2s: the linen")
  assert(SS.Recent()[1] == "Linen Cloth/2s", "the recent searches")
  buyFrame.Star:Click()
  assert(SS.IsFavorite("Linen Cloth/2s"), "a favorite")
  buyFrame.Star:Click()
  assert(not SS.IsFavorite("Linen Cloth/2s"), "and not anymore")
  buyFrame.SearchBox:SetText("")
end

-- Saved searches with a name, next to the recent and favorite ones: save, pick, rename, delete.
;(function()
  local SS, L = ns.SearchSyntax, ns.L
  ns.Account.Store().buySearches.saved = nil -- an old save: recent and favorites only
  assert(#SS.Saved() == 0, "no saved searches yet")
  buyFrame.SearchBox:SetText("Linen Cloth/2s")
  buyFrame.SavedButton:Click()
  local panel = buyFrame.SavedPanel
  assert(panel:IsShown() and panel.Empty:IsShown(), "the saved searches, empty")
  panel.SaveButton:Click()
  assert(Asked(), "a name is asked")
  AnswerYes("Cheap linen")
  assert(#SS.Saved() == 1 and SS.Saved()[1].name == "Cheap linen" and SS.Saved()[1].text == "Linen Cloth/2s", "saved")
  assert(panel.List.data[1] and panel.List.rows[1].Name:GetText():find("Cheap linen", 1, true)
    and not panel.Empty:IsShown(), "in the short list")
  -- Saving the same name again (any case) changes its search; no name or no search: nothing saved.
  assert(SS.Save("cheap LINEN", "Linen Cloth/3s") and #SS.Saved() == 1 and SS.Saved()[1].text == "Linen Cloth/3s")
  assert(not SS.Save("  ", "Linen Cloth") and not SS.Save("Empty", " ") and #SS.Saved() == 1, "bad ones refused")
  assert(SS.Save("Ore", "Copper Ore") and SS.Saved()[2].name == "Ore", "sorted by name")
  -- A capital W is a letter like any other; control bytes (all of them, and DEL) are refused.
  assert(SS.Save("Wool Cloth", "Wool Cloth") and SS.Saved()[3].name == "Wool Cloth", "a name with a W")
  assert(SS.RenameSaved("Wool Cloth", "Weapons") and SS.Saved()[3].name == "Weapons", "renamed to a W name")
  for _, bad in ipairs({ "a\0b", "a\1b", "a\25b", "a\26b", "a\31b", "a\127b" }) do
    assert(not SS.Save(bad, "Copper Ore") and not SS.RenameSaved("Weapons", bad), "a control byte refused")
  end
  SS.DeleteSaved("Weapons")
  assert(#SS.Saved() == 2, "only the two again")
  -- Pick one: the box gets its search and it runs.
  buyFrame.SearchBox:SetText("")
  panel.List.rows[1]:Fire("OnClick")
  RunPending()
  assert(buyFrame.SearchBox:GetText() == "Linen Cloth/3s" and not panel:IsShown(), "picked: the search runs")
  local found = false
  for _, row in ipairs(buyFrame.Results.data or {}) do if row.itemID == 2589 then found = true end end
  assert(found, "the linen, found by the saved search")
  -- Rename (never over another name), delete.
  buyFrame.SavedButton:Click()
  panel.List.rows[1].Rename:Click()
  assert(Asked().Box:GetText() == "Cheap linen", "the old name in the box")
  AnswerYes("Ore")
  assert(SS.Saved()[1].name == "Cheap linen", "a name that is taken: not renamed")
  local ok, why = SS.RenameSaved("Cheap linen", "Ore")
  assert(not ok and why == "SEARCH_SAVED_EXISTS", "and why")
  panel.List.rows[1].Rename:Click()
  AnswerYes("Linen deal")
  assert(SS.Saved()[1].name == "Linen deal" and SS.Saved()[1].text == "Linen Cloth/3s", "renamed")
  panel.List.rows[1].Delete:Click()
  AnswerYes()
  assert(#SS.Saved() == 1 and SS.Saved()[1].name == "Ore", "deleted")
  SS.DeleteSaved("Ore")
  assert(#SS.Saved() == 0)
  panel:Hide()
  assert(L["SEARCH_SAVED"] and L["SEARCH_SAVE_THIS"], "texts")
  buyFrame.SearchBox:SetText("")
end)()

step("market: a search waits for the scan page, then the scan resumes")
local gotSword
assert(ns.Market.StartSummary(true))
ns.Market.Search({ text = "sword" }, function(results) gotSword = results end)
RunPending()
assert(gotSword and #gotSword == 1 and gotSword[1].itemID == 7000, "the search must get its own answer")
assert(not ns.Market.IsSummaryRunning(), "the scan must resume and finish")
assert(ChatHas((ns.L["SCAN_DONE"]:match("^[^%%]*"))), "the scan reports when done")

step("lists: the ... menu")
buyFrame.ShowSide("lists")
local panel = buyFrame.ListsPanel
panel.More:Click()
assert(panel.More.popup and panel.More.popup:IsShown(), "the menu must open")
panel.More.popup.buttons[1]:Click()
assert(Asked() and Asked().Box:IsShown() and not lastPopup, "our own window asks for the name")
AnswerYes("Goblin Mats")
assert(ns.Lists.Get("Goblin Mats"), "New list from the menu")
-- The Goblin Lists window: every list with buttons in sight, items by name, quantity, target.
panel.Manage:Click()
local lw = ns.ListsWindow.frame
assert(lw and lw:IsShown(), "Manage lists opens the window")
ns.ListsWindow.Show("Goblin Mats")
assert(ns.ListsWindow.Selected() == "Goblin Mats" and lw.ListName:GetText() == "Goblin Mats", "the list picked")
lw.AddBox:SetText("linen clth")
lw.AddButton:Click()
local gm = ns.Lists.Get("Goblin Mats")
assert(gm.items[1] and gm.items[1].id == 2589, "a typo still adds Linen Cloth")
assert(#lw.Items.data == 1, "the item shows on the right")
local itemRow = lw.Items.rows[1]
itemRow.Qty:SetText("20")
itemRow.Qty:Fire("OnEnterPressed")
assert(gm.items[1].qty == 20, "the quantity box saves")
-- Typed in one list, then another list picked: the quantity still goes to the first one.
itemRow.Qty.HasFocus = function() return true end -- typing: the box keeps its text
itemRow.Qty:Fire("OnEditFocusGained")
itemRow.Qty:SetText("25")
ns.Lists.Create("Other List")
ns.ListsWindow.Show("Other List")
itemRow.Qty.HasFocus = nil
itemRow.Qty:Fire("OnEditFocusLost")
assert(gm.items[1].qty == 25 and #ns.Lists.Get("Other List").items == 0, "the quantity goes to the list it was typed for")
-- Renaming over another list never deletes it; the Sniper follows a renamed list.
ns.Lists.Add("Other List", 2770, 1)
local renamed, why = ns.Lists.Rename("Other List", "Goblin Mats")
assert(not renamed and why == "LIST_EXISTS" and ns.Lists.Get("Goblin Mats").items[1].id == 2589, "no rename over a list")
ns.Config.Set("sniperList", "Other List")
assert(ns.Lists.Rename("Other List", "Other List 2") and ns.Config.Get("sniperList") == "Other List 2", "Sniper follows")
ns.Lists.Delete("Other List 2")
assert(ns.Config.Get("sniperList") == false, "a deleted list: the Sniper watches the whole market")
ns.ListsWindow.Show("Goblin Mats")
itemRow.Target:Click()
ns.Dialogs.moneyFrame.Money:SetCopper(150)
ns.Dialogs.moneyFrame.Accept:Click()
assert(gm.items[1].target == 150, "the target price")
lw.Rename:Click()
AnswerYes("Goblin Cloth")
assert(ns.Lists.Get("Goblin Cloth") and not ns.Lists.Get("Goblin Mats") and ns.ListsWindow.Selected() == "Goblin Cloth",
  "rename")
lw.UseSniper:Click()
assert(ns.SniperTab.CurrentList() == "Goblin Cloth", "Watch in Sniper")
ns.SniperTab.SetList(false)
ns.SniperTab.ShowSideView("buy")
ns.Tabs.Show("buy")
itemRow.Remove:Click()
assert(#ns.Lists.Get("Goblin Cloth").items == 0 and #lw.Items.data == 0, "x removes the item")
lw.Delete:Click()
AnswerYes()
assert(not ns.Lists.Get("Goblin Cloth"), "delete")
-- The Import button takes Auctionator's text too, and says how many items stayed out.
;(function()
  local realShow, paste = ns.Dialogs.ShowText, nil
  ns.Dialogs.ShowText = function(_, _, _, _, callback) paste = callback end
  lw.Import:Click()
  ns.Dialogs.ShowText = realShow
  paste('Window run^"Linen Cloth";;0;0;0;0;0;0;0;0;;#;;20^"No Such Thing";;1')
  assert(ns.ListsWindow.Selected() == "Window run" and ns.Lists.Get("Window run").items[1].qty == 20
    and lw.Status:GetText() == string.format(ns.L["LIST_IMPORT_SKIPPED"], 1), "one item stayed out: the window says so")
  ns.Lists.Delete("Window run")
end)()
lw:Hide()

step("plan B: a blocked action switches to the window")
if not WINDOW_MODE then
  -- Our screens are never inside the game's window (11/11/2026): no other window helps, no switch.
  FireGameEvent("ADDON_ACTION_BLOCKED", "SomeOtherAddon", "CastSpell")
  assert(AUCTIONDETONATOR_CONFIG.windowMode == "tabs", "other addons must not switch us")
  FireGameEvent("ADDON_ACTION_BLOCKED", "AuctionDetonator", "PlaceBid")
  assert(AUCTIONDETONATOR_CONFIG.windowMode == "tabs", "a block blamed on us switches nothing")
  SlashCmdList["AUCTIONDETONATOR"]("window")
  assert(AUCTIONDETONATOR_CONFIG.windowMode == "window", "/adeto window asks for the docked window")
  SlashCmdList["AUCTIONDETONATOR"]("window")
  assert(AUCTIONDETONATOR_CONFIG.windowMode == "tabs", "/adeto window toggles back")
end

---------------------------------------------------------------- account, money, vault
local L = ns.L
local today = ns.DB.DayIndex(time())

step("account: every character in one place")
local me = ns.Account.Me()
assert(me.name == "Tester" and me.class == "MAGE" and AUCTIONDETONATOR_ACCOUNT.chars[me.key] == me)

step("finance: where the gold comes from")
FireGameEvent("MERCHANT_SHOW")
SetMoney(money + 1200) FireGameEvent("PLAYER_MONEY")
SetMoney(money - 300) FireGameEvent("PLAYER_MONEY")
FireGameEvent("MERCHANT_CLOSED")
assert(ns.ahOpen)
SetMoney(money - 5000) FireGameEvent("PLAYER_MONEY")
FireGameEvent("CHAT_MSG_MONEY", "You loot 5 Silver")
SetMoney(money + 500) FireGameEvent("PLAYER_MONEY")
FireGameEvent("MAIL_SHOW")
inbox = { { subject = "Auction successful: Copper Ore", invoice = "seller", item = "Copper Ore", buyout = 4000, count = 10, money = 4000 } }
TakeInboxMoney(1)
SetMoney(money + 4000) FireGameEvent("PLAYER_MONEY")
FireGameEvent("MAIL_CLOSED")
local bucket = me.finance.days[today]
assert(bucket.vendorIn == 1200 and bucket.vendorOut == 300, "vendor money wrong")
assert(bucket.ahOut == 5000 and bucket.ahIn == 4000, "auction money wrong")
assert(bucket.loot == 500, "loot money wrong")
local series = ns.Finance.Series(nil, 7)
assert(series.net[7] == 1200 - 300 - 5000 + 500 + 4000, "net per day wrong: " .. series.net[7])
assert(ns.Finance.Stats(nil, 7).net == 400)

step("vault: characters, views and growth")
AUCTIONDETONATOR_ACCOUNT.chars["Player-1-0002"] = {
  name = "Altinha", class = "MAGE",
  finance = { days = { [today] = { ahIn = 10000 }, [today - 40] = { ahIn = 2000 } } },
  owned = { auctions = {
    { itemID = 2770, item = "Copper Ore", qty = 5, price = 500, ends = time() + 3600, id = 900001 },
    { itemID = 2589, item = "Linen Cloth", qty = 20, price = 150, ends = time() - 10, id = 900002 },
  } },
}
ns.Vault.Show()
local vault = ns.Vault.GetFrame()
assert(vault:IsShown() and #vault.Chars.data == 3, "all + two characters expected")
assert(#vault.Chart.data.series == 5 and not vault.Chart.isSample, "five money lines, real data")
vault.Chars.rows[1].Check:SetChecked(false)
local altRow
for i, row in ipairs(vault.Chars.data) do
  if row.record and row.record.name == "Altinha" then altRow = i end
end
vault.Chars.rows[altRow].Check:SetChecked(true)
vault.Chars.rows[altRow].Check:Fire("OnClick")
assert(vault.Stats.Net:GetText():find("1|r" .. ns.Util.GOLD_ICON, 1, true), "only the alt: 1g net, got " .. vault.Stats.Net:GetText())
assert(vault.Stats.Growth:GetText():find("400%", 1, true), "10000 vs 2000 before: +400%, got " .. vault.Stats.Growth:GetText())
vault.View.segments[2]:Click()
assert(#vault.Chart.data.series == 2, "net view: two lines")
vault.View.segments[1]:Click()
vault.Chars.rows[1].Check:Fire("OnClick")
assert(ns.Demo.Finance(30).hasData, "example data for empty vaults")

step("vault: the ledger view (bought and sold again, expenses by day, best buyers)")
;(function()
  local L = ns.L
  local Q = ns.LedgerQuery
  local alt = ns.Account.Get("Player-1-0002")
  local now = time()
  local savedEntries, savedDays = alt.ledger.entries, alt.finance.days
  alt.ledger.entries = {
    { t = now - 3600, k = "bought", n = "Thorium Bar", id = 12359, q = 20, g = 20000 },
    { t = now - 1800, k = "sold", n = "Thorium Bar", id = 12359, q = 10, g = 15000, p = "Bigbuyer" },
    { t = now - 1700, k = "sold", n = "Thorium Bar", id = 12359, q = 5, g = 7500, p = "Smallbuyer" },
    { t = now - 1600, k = "expired", n = "Thorium Bar", id = 12359, q = 5, d = 60 },
    { t = now - 1500, k = "bought", n = "Silk Cloth", id = 4306, q = 10, g = 3000 },
    { t = now - 1400, k = "sold", n = "Silk Cloth", id = 4306, q = 10, g = 2000, p = "Bigbuyer" },
  }
  alt.finance.days = { [today] = { ahIn = 10000, ahOut = 23000, vendorOut = 300, mailOut = 60 } }
  -- LedgerQuery takes a list of characters too (the Vault picks one, a few or all).
  local resale = Q.Resale(30, { "Player-1-0002" })
  assert(#resale == 2 and resale[1].name == "Thorium Bar" and resale[1].profit == 7500, "the alt's resale")
  assert(#Q.Resale(30, { "nobody" }) == 0, "a list with nobody in it: nothing")
  local buyers = Q.TopBuyers("Thorium Bar", 3, 30, { "Player-1-0002" })
  assert(buyers[1].name == "Bigbuyer" and buyers[1].qty == 10 and buyers[2].name == "Smallbuyer", "the best buyers")
  assert(#Q.TopBuyers("Thorium Bar", 3, 30, { "nobody" }) == 0, "buyers of the characters picked only")

  ns.Vault.Show()
  local v = ns.Vault.GetFrame()
  assert(#v.View.segments == 4 and v.View.segments[4].Text:GetText() == L["VAULT_VIEW_LEDGER"], "a 4th view")
  v.View.segments[4]:Click()
  local led = v.Ledger
  assert(led:IsShown() and not v.Chart:IsShown() and not v.StatsFrame:IsShown(), "the ledger takes the chart's place")
  -- Only the alt (the Vault's own character filter).
  v.Chars.rows[1].Check:SetChecked(false)
  local altRow
  for i, row in ipairs(v.Chars.data) do
    if row.record and row.record.key == "Player-1-0002" then altRow = i end
  end
  v.Chars.rows[altRow].Check:SetChecked(true)
  v.Chars.rows[altRow].Check:Fire("OnClick")
  assert(not led.Sample:IsShown(), "real data: no example")
  assert(#led.Resale.data == 2 and led.Resale.data[1].name == "Thorium Bar", "two items bought and sold again")
  local first = led.Resale.rows[1]
  assert(first.Name:GetText():find("Thorium Bar", 1, true) and first.Rate:GetText() == "67%", "2 sales, 1 expired: 67%")
  assert(first.Profit:GetText():find("|cff40ff40+", 1, true), "a profit in green")
  assert(led.Resale.rows[2].Profit:GetText():find("|cffff4040-", 1, true), "a loss in red")
  assert(led.Buyers:GetText():find("Bigbuyer", 1, true) and led.Buyers:GetText():find("Smallbuyer", 1, true),
    "the first item's best buyers: " .. tostring(led.Buyers:GetText()))
  led.Resale.rows[2]:Fire("OnClick", "LeftButton")
  assert(led.Buyers:GetText():find("Silk Cloth", 1, true) and not led.Buyers:GetText():find("Smallbuyer", 1, true),
    "a click on an item: its buyers")
  assert(#led.Expenses.data == 1 and led.Expenses.data[1].total == 23360, "one day of expenses")
  assert(led.Expenses.rows[1].Char:GetText():find("Altinha", 1, true), "whose expenses")
  -- Sorting by a column title, as in every other list.
  local function SortButton(header, text)
    for _, child in ipairs({ header:GetChildren() }) do
      if child.title and child.title:GetText() == string.upper(text) then return child end
    end
  end
  local profitButton = SortButton(led.ResaleHeader, L["COL_PROFIT"])
  assert(profitButton, "the Profit title sorts")
  profitButton:Fire("OnClick", "LeftButton")
  assert(led.Resale.data[1].profit >= led.Resale.data[2].profit, "the best profit first")
  profitButton:Fire("OnClick", "LeftButton")
  assert(led.Resale.data[1].name == "Silk Cloth", "and turned around")
  assert(SortButton(led.ExpensesHeader, L["LEDGER_COL_TOTAL"]), "the expenses sort too")
  ns.Config.Set("sortBy", {})
  -- The period of the Vault: 7 days hides an older sale.
  alt.ledger.entries[5].t, alt.ledger.entries[6].t = now - 10 * 86400, now - 10 * 86400
  v.Range.segments[1]:Click()
  assert(#led.Resale.data == 1 and led.Resale.data[1].name == "Thorium Bar", "7 days: the older resale is out")
  v.Range.segments[3]:Click()
  -- A character with nothing: the empty state says why.
  ns.Account.Store().chars["Player-1-0003"] = { name = "Emptyalt", class = "WARRIOR" }
  v:Hide() v:Show()
  for i, row in ipairs(v.Chars.data) do
    if row.record and row.record.key == "Player-1-0003" then altRow = i end
  end
  v.Chars.rows[1].Check:Fire("OnClick") -- all again
  v.Chars.rows[altRow].Check:SetChecked(true)
  v.Chars.rows[altRow].Check:Fire("OnClick")
  assert(#led.Resale.data == 0 and #led.Expenses.data == 0 and led.Empty:IsShown(), "nothing for this one: the empty state")
  assert(led.Empty.Title:GetText() == L["LEDGER_EMPTY_TITLE"], "it explains")
  v.Chars.rows[1].Check:Fire("OnClick")
  ns.Account.Store().chars["Player-1-0003"] = nil
  -- No ledger in the whole account: the example, with its banner.
  local saved = {}
  for _, record in ipairs(ns.Account.All()) do
    saved[record] = { record.ledger.entries, record.finance.days }
    record.ledger.entries, record.finance.days = {}, {}
  end
  v.View.segments[4]:Click()
  assert(led.Sample:IsShown() and #led.Resale.data > 0 and #led.Expenses.data > 0 and not led.Empty:IsShown(),
    "an empty account: the example ledger")
  assert(led.Buyers:GetText() ~= "", "the example has buyers")
  for record, parts in pairs(saved) do
    record.ledger.entries, record.finance.days = parts[1], parts[2]
  end
  -- Feature Toggle: the ledger view can be turned off apart from the Vault.
  ns.Features.Set("vaultLedger", false)
  assert(not v.View.segments[4]:IsShown() and not led:IsShown() and v.Chart:IsShown(), "off: back to the chart")
  ns.Features.Set("vaultLedger", true)
  assert(v.View.segments[4]:IsShown(), "on again")
  v.View.segments[1]:Click()
  alt.ledger.entries, alt.finance.days = savedEntries, savedDays
end)()

step("charts: every chart fills its screen, draws again for a new size, and has our look")
do
  local function AnchoredRight(region)
    for i = 1, region:GetNumPoints() do
      local point = region:GetPoint(i)
      if point == "RIGHT" or point == "TOPRIGHT" or point == "BOTTOMRIGHT" then return true end
    end
    return false
  end
  local all = {
    { "Sell", sellFrame.Details.Chart }, { "Buy item page", buyFrame.Detail.Chart },
    { "Alerts", ns.AlertsTab.frame.Editor.Chart }, { "Vault", ns.Vault.GetFrame().Chart },
  }
  for _, entry in ipairs(all) do
    local name, c = entry[1], entry[2]
    assert(c and AnchoredRight(c), name .. ": the chart fills the width of its screen")
    assert(c.Skin and c:GetScript("OnSizeChanged"), name .. ": our look, and it draws again for a new size")
  end
  -- The price chart in a wider screen: the last point moves to the new right edge.
  chart.IsVisible = function() return true end -- as on the screen
  chart:SetItem(2589)
  local before = chart.hitPoints[#chart.hitPoints].x
  local w = chart:GetWidth()
  chart:SetWidth(w + 200)
  chart:Fire("OnSizeChanged", w + 200, chart:GetHeight())
  assert(chart.hitPoints[#chart.hitPoints].x > before + 150, "drawn again for the new width")
  chart:SetWidth(w)
  chart:Fire("OnSizeChanged", w, chart:GetHeight())
  -- No room yet (before the screen gives it a size): nothing drawn, no error.
  chart:SetWidth(10)
  chart:Fire("OnSizeChanged", 10, chart:GetHeight())
  assert(#chart.hitPoints == 0, "no room: nothing drawn")
  chart:SetWidth(w)
  chart:Fire("OnSizeChanged", w, chart:GetHeight())
  chart.IsVisible = nil
  -- The price next to the title never runs into the range pills.
  local right = false
  for i = 1, chart.NowLabel:GetNumPoints() do
    local point, relative = chart.NowLabel:GetPoint(i)
    if point == "RIGHT" and relative == chart.RangeButtons[1] then right = true end
  end
  assert(right, "the price stops before the range pills")
  -- The picked range is an orange pill.
  chart.RangeButtons[7]:Click()
  assert(AUCTIONDETONATOR_CONFIG.chartDays == 7, "7 days picked")
end

step("charts: Classic, Candle and Selling ATM (the pills under the chart)")
do
  local L = ns.L
  local function Texts(c)
    local all = {}
    for _, pool in pairs(c.pools) do
      for i = 1, pool.used do
        local t = pool[i].GetText and pool[i]:GetText()
        if t then all[#all + 1] = t end
      end
    end
    return table.concat(all, " | ")
  end
  chart.IsVisible = function() return true end
  chart:SetItem(2589)
  assert(chart.StyleButtons.classic and chart.StyleButtons.candle and chart.StyleButtons.selling, "three pills")
  assert(chart.StyleButtons.classic.Text:GetText() == L["CHART_STYLE_CLASSIC"]
    and chart.StyleButtons.selling.Text:GetText() == L["CHART_STYLE_SELLING"], "Classic, Candle, Selling ATM")
  -- Classic: smooth lines, the legend says which color is which zone, and the average.
  chart.StyleButtons.classic:Click()
  assert(AUCTIONDETONATOR_CONFIG.chartStyle == "classic" and #chart.hitPoints > 1, "Classic draws the days")
  assert(chart.pools.line and chart.pools.line.used > 0, "smooth lines (the soft line texture)")
  local legend = Texts(chart)
  assert(legend:find(L["CHART_LEGEND_OVER"], 1, true) and legend:find(L["CHART_LEGEND_UNDER"], 1, true)
    and legend:find(L["CHART_LEGEND_AVG"], 1, true), "orange over the average, blue under it, dashed average: " .. legend)
  -- Candle: up and down blocks, the same dashed average.
  chart.StyleButtons.candle:Click()
  assert(AUCTIONDETONATOR_CONFIG.chartStyle == "candle" and #chart.hitPoints > 1, "Candle draws the days")
  assert(not (chart.pools.line and chart.pools.line.used > 0), "Candle has blocks, not a line")
  legend = Texts(chart)
  assert(legend:find(L["CHART_LEGEND_UP"], 1, true) and legend:find(L["CHART_LEGEND_DOWN"], 1, true)
    and legend:find(L["CHART_LEGEND_AVG"], 1, true), "went up, went down, average: " .. legend)
  assert(chart.MidLabel:GetText() == ns.Util.FormatMoney(chart.middle), "the average line in Candle too")
  -- Selling ATM: what is on sale at the last search, one bar per price; no day pills.
  chart:SetListings({ { unitPrice = 120, quantity = 2, mine = true }, { unitPrice = 100, quantity = 5 },
    { unitPrice = 100, quantity = 3 } })
  chart.StyleButtons.selling:Click()
  assert(AUCTIONDETONATOR_CONFIG.chartStyle == "selling", "Selling ATM picked")
  assert(#chart.levels == 2 and chart.levels[1].price == 100 and chart.levels[1].units == 8
    and chart.levels[2].mine, "one bar per price, cheapest first, yours marked")
  assert(chart.Title:GetText() == L["CHART_SELLING_TITLE"] and chart.NowLabel:GetText() == string.format(
    L["CHART_SELLING_UNITS"], 10), "On sale now, 10 units")
  for _, button in pairs(chart.RangeButtons) do assert(not button:IsShown(), "no 24h/7d/14d/30d: it is now") end
  assert(Texts(chart):find(L["CHART_LEGEND_YOU"], 1, true), "yours in the legend")
  -- A price with gold, silver and copper is wider than the price column: the column grows with it,
  -- and no price leaves the chart on the left (26/11/2026, Jamil: 47g 88s 88c ran over the border).
  do
    local F = ns.Util.FormatMoney
    local function PricesInside(prices, what)
      local seen = 0
      for _, pool in pairs(chart.pools) do
        for i = 1, pool.used do
          local region = pool[i]
          local text = region.GetText and region:GetText()
          if text and prices[text] then
            local point, _, _, x = region:GetPoint(1)
            assert(point == "RIGHT", "a price ends at the price column")
            assert(x - region:GetStringWidth() >= 0, what .. ": the price leaves the chart by " .. (region:GetStringWidth() - x))
            seen = seen + 1
          end
        end
      end
      return seen
    end
    chart:SetListings({ { unitPrice = 478888, quantity = 4 }, { unitPrice = 488888, quantity = 2 }, { unitPrice = 2508888, quantity = 1 } })
    assert(PricesInside({ [F(478888)] = true, [F(488888)] = true, [F(2508888)] = true }, "47g 88s 88c") == 3, "the three prices, whole")
    assert(chart.hitPoints[1].x > chart.padLeft and chart.padLeft > 62, "the bars start after the wider price column")
    for _, point in ipairs(chart.hitPoints) do
      local barEnd = chart.padLeft + 2 * (point.x - chart.padLeft)
      assert(barEnd <= chart:GetWidth() - 8 - 54 + 0.01, "the bar and its units still fit: " .. barEnd)
    end
    -- Small prices keep the usual column.
    chart:SetListings({ { unitPrice = 120, quantity = 2 }, { unitPrice = 100, quantity = 5 } })
    assert(chart.padLeft == 62 and PricesInside({ [F(120)] = true, [F(100)] = true }, "1s 20c") == 2, "small prices: the usual column")
    -- A chart too narrow for the whole price: two units, never over the border.
    local savedWidth = chart:GetWidth()
    chart:SetWidth(150)
    chart:SetListings({ { unitPrice = 1234567888, quantity = 4 } })
    assert(PricesInside({ [ns.Util.FormatMoneyShort(1234567888)] = true }, "123456g") == 1, "too narrow: the short price, inside")
    chart:SetWidth(savedWidth)
    chart:SetListings({ { unitPrice = 120, quantity = 2, mine = true }, { unitPrice = 100, quantity = 5 } })
  end
  chart:SetListings(nil)
  assert(chart.Empty:GetText() == L["CHART_SELLING_WAIT"], "not searched yet: says how")
  -- Back to Classic for the other tests; the range pills come back.
  chart.StyleButtons.classic:Click()
  for days, button in pairs(chart.RangeButtons) do
    -- 7d·h only for an item with the market's hourly prices (this one has none).
    assert(button:IsShown() == (days ~= ns.PriceChart.WEEK), "the range pills again")
  end
  chart.IsVisible = nil
end

step("charts: no history says so; the example only on the ?")
chart:SetItem(99998)
assert(not chart.isSample and chart.points == 0, "no history: no fake chart")
assert(chart.Empty:GetText() ~= "" and chart.Help:IsShown(), "a clear message and the ? button")
chart.Help:Click()
assert(chart.isSample and chart.Empty:GetText() == ns.L["CHART_EXAMPLE_TAG"], "the ? shows the example, marked")
assert(chart.Help.Text:GetText() == ns.L["CHART_EXAMPLE_HIDE"], "OK hides it again")
chart.Help:Click()
assert(not chart.isSample, "the example goes away")
chart.Help:Click()
chart:SetItem(99997)
assert(not chart.isSample, "a new item starts without the example")

---------------------------------------------------------------- gossip and alerts
step("gossip: live news")
local entry = ns.Activity.ReadSystemMessage("A buyer has been found for your auction of Copper Ore.")
assert(entry and entry.kind == "sold" and entry.item == "Copper Ore")
local gossipFrame = ns.ActivityWindow.GetFrame()
assert(gossipFrame and gossipFrame:IsShown(), "the gossip window is on by default")
assert(gossipFrame.Latest:GetText():find("Copper Ore", 1, true))

step("gossip: alerts and alts after a scan")
assert(ns.Alerts.Set(2770, 100))
SlashCmdList["AUCTIONDETONATOR"]("alert Copper Bar 2g")
assert(ns.Alerts.Get(2840) and ns.Alerts.Get(2840).price == 20000, "slash alert must save 2g")
local soundsBefore = sounds
assert(ns.Market.StartSummary(true))
RunPending()
local kinds2 = {}
for _, e in ipairs(ns.Activity.Entries()) do kinds2[e.kind .. ":" .. (e.who or "")] = e end
assert(kinds2["alert:Tester"] and kinds2["alert:Tester"].itemID == 2770, "price alert must fire after the scan")
assert(kinds2["undercut:Altinha"], "the alt's copper (5s) is swindled by the market price")
assert(kinds2["altEnded:Altinha"], "the alt's ended auction must be reported")
assert(sounds > soundsBefore, "a sound must play")
gossipFrame.Expand:Click()
assert(#gossipFrame.Feed.data > 0, "the feed lists the news")
gossipFrame.View.segments[2]:Click()
assert(#gossipFrame.Alerts.data == 2, "two alerts listed")
gossipFrame.Alerts.rows[1]:Fire("OnClick", "RightButton")
assert(#ns.Alerts.List() == 1, "right-click removes an alert")
gossipFrame.View.segments[1]:Click()

---------------------------------------------------------------- sniper
step("sniper: deals and one-key buying")
-- The tooltip of a deal shows its random bonus with its stats ("Grunt Axe of Healing", +5 Strength).
-- Only a real link shows the stats: a listing's, or one saved from an earlier listing of that bonus.
-- Without one, the item key gives the right name. (A link built from the item key's suffix showed
-- the plain item in the game: the numbers differ.)
do
  local got = {}
  local tip = {
    SetItemByID = function(_, id) got.byID = id end,
    SetItemKey = function(_, id, level, suffix) got.key = { id, level, suffix } end,
    SetHyperlink = function(_, link) got.link = link end,
  }
  ns.Widgets.SetItemTooltip(tip, 7000, { itemID = 7000, itemLevel = 25, itemSuffix = 4321 })
  assert(got.key and got.key[3] == 4321 and not got.link, "no saved link: the item key (the right name)")
  ns.DB.SetVariantSeen(7000, 4321, 9000, 1)
  ns.DB.SetVariantLink(7000, 4321, "|Hitem:7000::::::77:9|h[Sword of the Owl]|h")
  got = {}
  ns.Widgets.SetItemTooltip(tip, 7000, { itemID = 7000, itemLevel = 25, itemSuffix = 4321 })
  assert(got.link == "|Hitem:7000::::::77:9|h[Sword of the Owl]|h", "the saved link of that bonus")
  got = {}
  ns.Widgets.SetItemTooltip(tip, 2589, { itemID = 2589, itemLevel = 0, itemSuffix = 0 })
  assert(got.byID == 2589 and not got.link, "no bonus: the plain item")
  ns.Widgets.SetItemTooltip(tip, 7000, { itemID = 7000, itemSuffix = 4321 }, "|Hitem:7000::::::1234:9|h[x]|h")
  assert(got.link == "|Hitem:7000::::::1234:9|h[x]|h", "a listing's link wins")
  ns.GetMarketDB().variants[7000] = nil
end
for i = 1, 7 do
  ns.DB.SetSeen(2770, 200, 50, time() - i * 86400)
  ns.DB.SetSeen(7000, 20000, 2, time() - i * 86400)
end
SoldHistory(2770, 200, 7) -- the normal price is what sold
SoldHistory(7000, 20000, 7, 1)
ns.Tabs.Show("sniper")
local sn = ns.SniperTab.frame
assert(ns.Tabs.CurrentScreen() == "buy" and ns.BuyHub.View() == "offers", "the Sniper is Buy's Offers view")
assert(sn:IsShown(), "sniper tab must show")
sn.SearchBox:SetText("copper")
sn.RunButton:Click()
assert(ns.Sniper.IsRunning())
RunPending()
-- A search on another screen pauses the Sniper for a moment (it took the round away without a word).
do
  local answered
  ns.Market.Search({ text = "linen" }, function(rows) answered = rows end)
  assert(ns.Sniper.IsRunning() and ns.Sniper.IsPaused(), "the Sniper waits for the search")
  assert(sn.Status:GetText():find("%d"), "the Sniper says it is paused: " .. tostring(sn.Status:GetText()))
  RunPending()
  assert(answered, "the search gets its answer")
  ns.Sniper.RoundNow()
  RunPending()
  assert(ns.Sniper.IsRunning() and not ns.Sniper.IsPaused(), "and the Sniper goes on")
end
local copperDeal
for _, deal in ipairs(ns.Sniper.GetDeals()) do
  if deal.itemID == 2770 then copperDeal = deal end
end
assert(copperDeal and copperDeal.baseline == 200 and copperDeal.kind == "flip", "copper at 60 vs normal 200 is a deal")
-- The Sniper shows how many are on sale, and a flooded market is no flip.
assert(copperDeal.onSale and copperDeal.onSale > 0, "the deal knows how many are on sale")
do
  local shown = false
  for _, r in ipairs(sn.List.rows) do
    if r.data == copperDeal and r.OnSale:GetText():find(tostring(copperDeal.onSale), 1, true) then shown = true end
  end
  assert(shown, "the On sale column shows it")
  local flooded = ns.Sniper.Evaluate({ itemID = 2770, itemKey = ns.Compat.MakeItemKey(2770), minPrice = 60,
    totalQuantity = 100000 })
  assert(not flooded or flooded.kind ~= "flip", "100 000 on sale would take months to sell: no flip")
  assert(ns.Sniper.DaysToSell(2770, 10) and ns.Sniper.DaysToSell(99998, 10) == nil, "days to sell need sales")
end
ns.SniperTab.Select(copperDeal)
RunPending()
local starts, confirms = #calls.start, #calls.confirm
local bookBefore = ns.SniperBook.Stats().spent
sn:Fire("OnKeyDown", "ENTER")
RunPending()
assert(#calls.start == starts + 1 and calls.start[#calls.start].itemID == 2770, "Enter asks the stack price")
assert(#calls.confirm == confirms + 1, "a fair stack price confirms by itself")
local snipedQty = calls.start[#calls.start].qty
assert(ns.SniperBook.Stats().spent == bookBefore + 121 * snipedQty, "the sniper report keeps the purchase")
-- Sniper report: sell 10 of them by mail for 40c each -> profit is 10 x (40 - 121).
FireGameEvent("MAIL_SHOW")
inbox = { { subject = "Auction successful: Copper Ore", invoice = "seller", item = "Copper Ore", buyout = 400, count = 10, money = 400 } }
FireGameEvent("MAIL_INBOX_UPDATE")
FireGameEvent("MAIL_CLOSED")
local book = ns.SniperBook.Stats()
assert(book.units == 10 and book.profit == 400 - 1210, "sniper profit = sold - paid, got " .. tostring(book.profit))
assert(book.stock == snipedQty - 10, "the rest is still in stock")
-- Jackpot: Copper Bar for 1 copper, worth 50s. It shows first and Enter buys all of them.
for i = 1, 7 do ns.DB.SetSeen(2840, 5000, 20, time() - i * 86400) end
SoldHistory(2840, 5000, 7)
local barRow
for _, row in ipairs(market) do if row.itemKey.itemID == 2840 then barRow = row end end
local barPrice = barRow.minPrice
barRow.minPrice = 1
listings[2840] = { { 1, 20, false } }
sn.RunButton:Click("RightButton")
RunPending()
local deals = ns.Sniper.GetDeals()
assert(deals[1] and deals[1].itemID == 2840 and deals[1].jackpot, "the jackpot must be first")
assert(#ns.Sniper.GetDeals(0.7) <= #ns.Sniper.GetDeals(0.05), "a bigger margin gives a shorter list")
local found70 = false
for _, deal in ipairs(ns.Sniper.GetDeals(0.7)) do found70 = found70 or deal.jackpot end
assert(found70, "jackpots show at every margin")
sn.Margin.segments[#sn.Margin.segments]:Click()
assert(AUCTIONDETONATOR_CONFIG.sniperMinDiscount == ns.Sniper.MARGINS[#ns.Sniper.MARGINS], "margin saved")
ns.SniperTab.Select(deals[1])
RunPending()
assert(sn.Buy.Button:GetText() == L["SNIPER_BUY_MAX"], "jackpot button buys the max")
sn:Fire("OnKeyDown", "ENTER")
RunPending()
assert(calls.start[#calls.start].itemID == 2840 and calls.start[#calls.start].qty == 20, "all 20 in one purchase")
-- "Buy up to": a smaller number buys only that many.
ns.SniperTab.Select(deals[1])
RunPending()
assert(sn.Buy.Limit:GetText() ~= "", "the limit starts with a smart number")
sn.Buy.Limit:SetText("5")
sn.Buy.Limit:Fire("OnEnterPressed")
sn:Fire("OnKeyDown", "ENTER")
RunPending()
assert(calls.start[#calls.start].qty == 5, "the limit caps the purchase, got " .. tostring(calls.start[#calls.start].qty))
-- An item the game had not loaded waits for it (WaitForItem). It arrives after its auction is gone:
-- the row of an older round is no deal (it came back to the list until the round ended).
if not ns.Compat.IsLegacyAH() then
  local realKnows, known = ns.Compat.KnowsVendorPrice, false
  ns.Compat.KnowsVendorPrice = function(id)
    if id == 2840 then
      return known
    end
    return realKnows(id)
  end
  local function BarDeal()
    for _, deal in ipairs(ns.Sniper.GetDeals(0.05)) do
      if deal.itemID == 2840 then
        return deal
      end
    end
  end
  sn.RunButton:Click("RightButton")
  RunPending()
  assert(BarDeal(), "the bar at 1 copper is a deal, and waits for its item")
  FireGameEvent("ITEM_DATA_LOAD_RESULT", 2840, true)
  assert(BarDeal(), "the item came during its own round: judged again, still a deal")
  local at
  for i, row in ipairs(market) do if row == barRow then at = i end end
  table.remove(market, at)
  sn.RunButton:Click("RightButton")
  RunPending()
  assert(not BarDeal(), "gone from the market: out of the list")
  known = true
  FireGameEvent("ITEM_DATA_LOAD_RESULT", 2840, true)
  assert(not BarDeal(), "the item came after its auction was gone: the old row is no deal")
  table.insert(market, at, barRow)
  ns.Compat.KnowsVendorPrice = realKnows
end
barRow.minPrice = barPrice
listings[2840] = nil
sn.Margin.segments[4]:Click()
sn.SearchBox:SetText("sword")
sn.RunButton:Click() -- stop
sn.RunButton:Click() -- start with the new name
RunPending()
local swordDeal
for _, deal in ipairs(ns.Sniper.GetDeals()) do
  if deal.itemID == 7000 then swordDeal = deal end
end
assert(swordDeal, "sword at 90s vs normal 2g is a deal")
ns.SniperTab.Select(swordDeal)
RunPending()
-- Once its listings came, the deal knows the cheapest listing's link: the tooltip shows the exact
-- bonus (+5 Strength), not the group of the item key ("may vary in stats").
assert(swordDeal.link == "|Hitem:7000|h[Shiny Sword]|h", "the deal keeps the listing link")
do
  local shown
  local realSet = ns.Widgets.SetItemTooltip
  ns.Widgets.SetItemTooltip = function(_, _, _, link) shown = link end
  local row
  for _, r in ipairs(sn.List.rows) do if r.data == swordDeal then row = r end end
  assert(row, "the sword row")
  row:Fire("OnEnter")
  ns.Widgets.SetItemTooltip = realSet
  row:Fire("OnLeave")
  assert(shown == swordDeal.link, "the row tooltip uses the listing link")
end
-- A random bonus has its own prices ("of the Champion" is not "of the Falcon"): a search of the
-- bonus saves on its variant, never on the plain item, and the price key reads it back.
do
  local DB = ns.DB
  assert(DB.PriceKey(7000, 0) == 7000 and DB.PriceKey(7000, 1234) == "7000:1234", "price keys")
  local plainBefore = DB.GetLatest(7000)
  ns.ItemSearch.Search(ns.Compat.MakeItemKey(7000, 25, 1234), false, function() end)
  RunPending()
  assert(DB.GetLatest("7000:1234") == 9000, "the bonus has its own price: " .. tostring(DB.GetLatest("7000:1234")))
  assert(DB.GetLatest(7000) == plainBefore, "the plain item keeps its price")
  assert(DB.GetVariantLink(7000, 1234) == "|Hitem:7000|h[Shiny Sword]|h", "a listing's link is saved for the bonus")
  assert(ns.ItemSearch.BonusLink(ns.Compat.MakeItemKey(7000, 25, 1234)) == DB.GetVariantLink(7000, 1234),
    "the saved link, no new search")
  assert(DB.PriceKeyFromLink(7000, "|cff1eff00|Hitem:7000::::::1234:5:27:::::|h[Sword of the Owl]|h|r") == "7000:1234",
    "the link's bonus")
  assert(DB.PriceKeyFromLink(7000, "|Hitem:7000::::::999:5:27|h[x]|h") == 7000, "an unknown bonus: the plain item")
  assert(DB.PriceKeyFromLink(7000, "|Hitem:7000|h[x]|h") == 7000, "no bonus")
  local lines = ns.Tooltip.BuildLines(7000, 1, true, false, "7000:1234")
  assert(lines[1] and lines[1][2] == ns.Util.FormatMoney(9000), "the tooltip shows the bonus price")
end
local bids = #calls.bid
sn:Fire("OnKeyDown", "ENTER")
RunPending()
assert(#calls.bid == bids + 1 and calls.bid[#calls.bid].amount == 9000, "one Enter buys a single item")
-- The Type column, and fast buy: a popup first, then one right-click buys; off when you leave.
assert(swordDeal.profits and ns.Opportunities.TagText(swordDeal.profits) ~= "", "the deal has its type")
do
  sn.FastBuy:Click()
  assert(not ns.SniperTab.IsFastBuy() and Asked() and not Asked().Box:IsShown(), "fast buy asks first")
  AnswerYes()
  assert(ns.SniperTab.IsFastBuy() and sn.FastBuy:GetChecked(), "on after you agree")
  ns.SniperTab.Select(swordDeal)
  RunPending()
  local before = #calls.bid
  assert(ns.SniperTab.FastBuy(swordDeal), "a right-click with fast buy on buys")
  RunPending()
  assert(#calls.bid == before + 1, "one right-click, one purchase")
  -- Fast buy and Sound sit in the Quick buy panel (31/10/2026 design), under its buttons.
  assert(sn.FastBuy:GetParent() == sn.Buy and sn.Sound:GetParent() == sn.Buy, "fast buy and Sound in Quick buy")
  -- Bought: the item is searched again and the list updated.
  local AH = ns.AH
  local realSend = AH.SendSearchQuery
  local searched = 0
  AH.SendSearchQuery = function(...) searched = searched + 1 return realSend(...) end
  ns.SniperTab.Select(swordDeal)
  RunPending()
  searched = 0
  local changed = 0
  ns.Events.On("SniperChanged", function() changed = changed + 1 end)
  assert(ns.SniperTab.FastBuy(swordDeal))
  RunPending()
  assert(searched >= 1 and changed >= 1, "after a purchase: searched again, the list updated")
  -- Only the price on the list: the 90g listing is gone (someone was faster); the next one costs
  -- 99g. One right-click buys nothing, never the dearer one.
  local realNum, realInfo = AH.GetNumItemSearchResults, AH.GetItemSearchResultInfo
  AH.GetNumItemSearchResults = function() return 1 end
  AH.GetItemSearchResultInfo = function(itemKey, i)
    local info = realInfo(itemKey, 2)
    info.minBid, info.bidAmount = nil, nil
    return info
  end
  ns.SniperTab.Select(swordDeal)
  RunPending()
  local bidsBefore = #calls.bid
  assert(ns.SniperTab.FastBuy(swordDeal))
  RunPending()
  assert(#calls.bid == bidsBefore, "the 99g one is not bought")
  assert(sn.Status:GetText():find(ns.Util.FormatMoney(swordDeal.price), 1, true), "it says nothing is left at that price")
  AH.GetNumItemSearchResults, AH.GetItemSearchResultInfo, AH.SendSearchQuery = realNum, realInfo, realSend
  -- Two quick right-clicks are two purchases, never the item page.
  local row = sn.List.rows[1]
  ns.BuyHub.ShowView("offers")
  row:Fire("OnDoubleClick", "RightButton")
  assert(ns.BuyHub.View() == "offers", "a right double-click stays on the Sniper")
  -- A right-click before the listings came: asked first in line; then it says one right-click buys.
  ns.SniperTab.Select(nil)
  local other = sn.List.data[1]
  if other then
    ns.SniperTab.FastBuy(other)
    assert(sn.Status:GetText() == ns.L["SNIPER_FAST_WAIT"], "getting the listings first")
    RunPending()
    assert(sn.Status:GetText():find(ns.Util.FormatMoney(other.price), 1, true) or not ns.SniperTab.Deals()[1],
      "ready: one right-click buys: " .. tostring(sn.Status:GetText()))
  end
  -- The item page (Buy's Search view) keeps it: one click on Buy buys there too, no confirm bar.
  ns.SniperTab.OpenItemPage(swordDeal)
  RunPending()
  assert(ns.SniperTab.IsFastBuy(), "the item page keeps fast buy on")
  local page = ns.BuyTab.frame.Detail
  local n = #calls.bid
  page.Listings.rows[1].Buy:Click()
  assert(#calls.bid == n + 1 and not page.ConfirmBar:IsShown(), "one click on Buy buys at once, no confirm")
  RunPending()
  ns.BuyHub.ShowView("offers")
  -- Saved: leaving Buy / Invest and closing the auction house keep it on; only the box turns it off.
  ns.BuyHub.frame:Hide()
  ns.BuyHub.frame:Show()
  assert(ns.SniperTab.IsFastBuy() and AUCTIONDETONATOR_CONFIG.fastBuy == true, "fast buy stays on (saved)")
  sn.FastBuy:Click()
  assert(not ns.SniperTab.IsFastBuy() and not sn.FastBuy:GetChecked(), "the box turns it off")
  -- Fast buy off: the item page asks first again (the confirm bar).
  ns.SniperTab.OpenItemPage(swordDeal)
  RunPending()
  n = #calls.bid
  page.Listings.rows[1].Buy:Click()
  assert(#calls.bid == n and page.ConfirmBar:IsShown(), "without fast buy: the confirm bar first")
  page.ConfirmBar.Cancel:Click()
  ns.BuyHub.ShowView("offers")
end
-- Invest's "Scan AH" while the Sniper runs: it stops the Sniper first, and an empty search box goes back
-- to the whole market.
assert(ns.Sniper.IsRunning())
ns.BuyTab.frame.SearchBox:SetText("")
ns.BuyTab.ScanAH()
RunPending()
assert(not ns.Sniper.IsRunning(), "Scan AH stops the Sniper")

step("sniper: purchase mode (the Sniper pauses while you buy)")
;(function()
local Sniper, Purchase, Tab, AH = ns.Sniper, ns.Purchase, ns.SniperTab, ns.AH
local F = ns.Util.FormatMoney
local snf = Tab.frame
local name = "Shiny Sword"
-- The bonus tests above gave the sword a variant: the plain sword has no normal price then.
local savedVariants = ns.GetMarketDB().variants[7000]
ns.GetMarketDB().variants[7000] = nil
ns.Tabs.Show("sniper")
Tab.SetFastBuy(false)
snf.SearchBox:SetText("")
snf.RunButton:Click() -- start: the whole market
RunPending()
local function Sword()
  for _, deal in ipairs(Sniper.GetAllDeals()) do
    if deal.itemID == 7000 then return deal end
  end
end
local function Pick()
  local deal = assert(Sword(), "the sword is a deal")
  Tab.Select(deal)
  RunPending()
  return deal
end
local savedFresh = Purchase.FRESH
-- The queue: a late Done of a job it gave up on never ends the job after it (two went out at once).
do
  assert(not ns.Throttle.IsBusy(), "the queue is idle")
  local ran = {}
  local first = ns.Throttle.Enqueue(function() ran[1] = true end, "a")
  local second = ns.Throttle.Enqueue(function() ran[2] = true end, "b")
  ns.Throttle.Done(first)
  assert(ran[2], "the next job goes")
  local third = ns.Throttle.Enqueue(function() ran[3] = true end, "c")
  ns.Throttle.Done(first) -- late, again
  assert(not ran[3], "a late Done of an old job does not release the one in flight")
  ns.Throttle.Done(second)
  assert(ran[3], "its own Done does")
  ns.Throttle.Done(third)
end
-- The Buy button buys (it gave itself as the price cap: a Lua error, nothing bought).
local sword = Pick()
local bids = #calls.bid
snf.Buy.Button:Click()
RunPending()
assert(#calls.bid == bids + 1 and calls.bid[#calls.bid].auctionID == 7001, "the Buy button buys")
assert(not Purchase.IsActive() and Sniper.SuspendedBy() == nil, "bought: the purchase is over")
assert(snf.Status:GetText() == string.format(L["PURCHASE_BOUGHT"], 1, name, F(9000)) .. " " .. L["PURCHASE_SNIFFING"],
  "bought, sniffing again: " .. tostring(snf.Status:GetText()))
-- Enter: the Sniper pauses at once (the round in flight is dropped, its next pages never asked), the
-- item is searched (its listings were old), and nothing else asks the auction house until the end.
sword = Pick()
Purchase.FRESH = -1 -- the listings are old
local realMore = AH.RequestMoreBrowseResults
local pages = 0
AH.RequestMoreBrowseResults = function(...) pages = pages + 1 return realMore(...) end
Sniper.RoundNow() -- a round in flight
local browses, round = calls.browse, Sniper.GetRound()
snf:Fire("OnKeyDown", "ENTER")
assert(Sniper.SuspendedBy() == "purchase" and Purchase.StepOf(sword) == "search", "paused to buy: searching")
assert(snf.Status:GetText() == string.format(L["PURCHASE_SEARCHING"], name), "it says so: " .. snf.Status:GetText())
local fill, barText = Tab.Progress()
assert(fill == 0 and barText == L["SNIPER_BAR_BUYING"], "the bar says it too: " .. tostring(barText))
RunPending()
assert(Purchase.StepOf(sword) == "ready", "on sale at its price: ready")
assert(snf.Status:GetText() == string.format(L["PURCHASE_READY"], name, F(sword.maxPrice)), "Enter buys: " .. snf.Status:GetText())
Sniper.RoundNow()
RunPending()
assert(calls.browse == browses and pages == 0 and Sniper.GetRound() == round, "no round, no page while you buy")
bids = #calls.bid
snf:Fire("OnKeyDown", "ENTER")
assert(#calls.bid == bids + 1, "the next Enter buys")
RunPending()
AH.RequestMoreBrowseResults = realMore
assert(not Purchase.IsActive() and calls.browse == browses + 1 and Sniper.GetRound() == round + 1,
  "then the Sniper sniffs again: " .. (calls.browse - browses) .. " " .. (Sniper.GetRound() - round))
Purchase.FRESH = savedFresh
-- It did not go through ("Item not found" in red, the only answer WoW: Forever gives then): searched
-- again. Still on sale at that price (another auction): ready, and the next Enter buys that one. The
-- Sniper waits all along.
sword = Pick()
local realBid, realInfo, realNum = AH.PlaceBid, AH.GetItemSearchResultInfo, AH.GetNumItemSearchResults
local savedNotFound = ERR_ITEM_NOT_FOUND
ERR_ITEM_NOT_FOUND = "Item not found."
AH.PlaceBid = function(auctionID, amount)
  calls.bid[#calls.bid + 1] = { auctionID = auctionID, amount = amount }
  defer(function() FireGameEvent("UI_ERROR_MESSAGE", 1, ERR_ITEM_NOT_FOUND) end)
end
bids = #calls.bid
snf:Fire("OnKeyDown", "ENTER")
assert(#calls.bid == bids + 1 and Purchase.StepOf(sword) == "buying", "sent at once (fresh listings)")
assert(snf.Status:GetText() == string.format(L["PURCHASE_BUYING"], name), "buying: " .. snf.Status:GetText())
AH.PlaceBid = realBid
AH.GetItemSearchResultInfo = function(itemKey, i)
  local info = realInfo(itemKey, i)
  info.auctionID = info.auctionID + 100 -- the same price, another auction
  return info
end
RunSome(1) -- the error
assert(Purchase.StepOf(sword) == "verify" and snf.Status:GetText() == string.format(L["PURCHASE_CHECKING"], name),
  "did not go through: checking: " .. snf.Status:GetText())
RunPending()
assert(Purchase.StepOf(sword) == "ready" and Sniper.SuspendedBy() == "purchase", "still on sale: ready, still paused")
assert(snf.Status:GetText() == string.format(L["PURCHASE_AGAIN"], name, F(9000)), "Enter again: " .. snf.Status:GetText())
snf:Fire("OnKeyDown", "ENTER")
assert(calls.bid[#calls.bid].auctionID == 7101, "the next Enter buys the new auction")
RunPending()
assert(not Purchase.IsActive(), "bought")
ERR_ITEM_NOT_FOUND = savedNotFound
-- A stack whose real price went up (someone bought the cheap ones): never bought at that price;
-- searched again, and the cheap ones still there wait for the next Enter.
do
  local copper
  for _, deal in ipairs(Sniper.GetAllDeals()) do
    if deal.itemID == 2770 then copper = deal end
  end
  assert(copper, "the copper ore is a deal")
  Tab.Select(copper)
  RunPending()
  local realStart = AH.StartCommoditiesPurchase
  AH.StartCommoditiesPurchase = function(itemID, qty)
    calls.start[#calls.start + 1] = { itemID = itemID, qty = qty }
    defer(function() FireGameEvent("COMMODITY_PRICE_UPDATED", 5000, 5000 * qty) end)
  end
  local confirms = #calls.confirm
  snf:Fire("OnKeyDown", "ENTER")
  AH.StartCommoditiesPurchase = realStart
  RunPending()
  assert(#calls.confirm == confirms and Purchase.StepOf(copper) == "ready", "the dearer price is not bought: checked, ready")
  snf:Fire("OnKeyDown", "ENTER")
  RunPending()
  assert(#calls.confirm == confirms + 1 and not Purchase.IsActive(), "the next Enter buys at the price")
end
-- 13/11/2026 (the owner's video): never more than your gold pays for; one right-click buys a stack
-- before its listings came; an error while its price is asked ends it at once; a check after a
-- failure that gets no answer says so and ends (it stayed on "checking").
do
  local copper
  for _, deal in ipairs(Sniper.GetAllDeals()) do
    if deal.itemID == 2770 then copper = deal end
  end
  assert(copper, "the copper ore is a deal")
  local realStart, realMoney, realSearch = AH.StartCommoditiesPurchase, GetMoney, ns.ItemSearch.Search
  local asked = {}
  AH.StartCommoditiesPurchase = function(itemID, qty)
    asked[#asked + 1] = qty
    calls.start[#calls.start + 1] = { itemID = itemID, qty = qty } -- no price comes back
  end
  local said = {}
  ns.Events.On("PurchaseChanged", function(text) if text then said[#said + 1] = text end end)
  Tab.Select(copper)
  RunPending()
  -- Gold for 3 at the deal's price: 3 at most, whatever "Buy up to" says.
  GetMoney = function() return copper.maxPrice * 3 + 1 end
  snf:Fire("OnKeyDown", "ENTER")
  assert(asked[1] and asked[1] >= 1 and asked[1] <= 3, "never more than your gold pays for: " .. tostring(asked[1]))
  Purchase.Cancel()
  ns.Buy.Cancel()
  -- No gold for one: nothing goes to the game, and it says so.
  GetMoney = function() return 0 end
  Tab.Select(copper)
  RunPending()
  said = {}
  snf:Fire("OnKeyDown", "ENTER")
  assert(#asked == 1 and not Purchase.IsActive(), "no gold: nothing sent, the purchase is over")
  local noGold = said[#said] or ""
  assert(noGold:find(L["PURCHASE_NO_GOLD"]:match("^%%s(.-)%%s"), 1, true), "it says not enough gold: " .. noGold)
  GetMoney = realMoney
  -- One right-click buys a stack, also before its listings came.
  Tab.SetFastBuy(true)
  Tab.Select(nil)
  assert(ns.Purchase.CanStartBlind(copper), "a stack, on the modern auction house")
  assert(Tab.FastBuy(copper))
  assert(#asked == 2 and Purchase.StepOf(copper) == "buying", "one right-click: it goes out in the click")
  -- An error while its price is asked: over at once and checked (it waited 20 s for a price). The
  -- check gets no answer: it says so and ends; the Sniper sniffs again.
  local waited
  ns.ItemSearch.Search = function(key, _, callback, opts)
    if opts and opts.slot == "purchase" then
      waited = opts.timeout -- the purchase's check (the Sniper's own searches come after it)
    end
    callback(nil, key)
  end
  said = {}
  FireGameEvent("AUCTION_HOUSE_SHOW_ERROR", 1)
  assert(waited == Purchase.VERIFY_WAIT, "checked at once, with a short wait: " .. tostring(waited))
  assert(not Purchase.IsActive() and Sniper.SuspendedBy() == nil, "no answer: over, never stuck on checking")
  local last = said[#said] or ""
  assert(last:find(L["PURCHASE_NO_ANSWER"]:match("^%%s(.-)$"):sub(1, 20), 1, true), "it says no answer: " .. last)
  ns.ItemSearch.Search, AH.StartCommoditiesPurchase = realSearch, realStart
  Tab.SetFastBuy(false)
  RunPending()
end
-- Fast buy on: the mouse over another deal while it checks changes nothing (its search took the
-- purchase's place in the queue).
Tab.SetFastBuy(true)
sword = Pick()
AH.PlaceBid = function(auctionID, amount)
  calls.bid[#calls.bid + 1] = { auctionID = auctionID, amount = amount }
  defer(function() FireGameEvent("AUCTION_HOUSE_SHOW_ERROR", 1) end)
end
snf:Fire("OnKeyDown", "ENTER")
AH.PlaceBid = realBid
RunSome(1)
assert(Purchase.StepOf(sword) ~= "verify", "an error: it first waits a moment for \"You won\"")
do -- the wait is over (only that timer): no notice, no gold gone, it did not go through
  local graceTimer = ns.Buy.GetPending().timer
  graceTimer.cancelled = true
  graceTimer.fn()
end
assert(Purchase.StepOf(sword) == "verify", "checking")
local realSend = AH.SendSearchQuery
local searched = 0
AH.SendSearchQuery = function(...) searched = searched + 1 return realSend(...) end
local other
for _, row in ipairs(snf.List.rows) do
  if row.data and row.data.key ~= sword.key then other = row end
end
assert(other, "another deal in the list")
other:Fire("OnEnter")
RunPending()
other:Fire("OnLeave")
assert(searched == 0 and Purchase.StepOf(sword) == "ready" and snf.Buy.Name:GetText() == name,
  "the hover searched nothing, the purchase goes on: " .. searched)
snf:Fire("OnKeyDown", "ESCAPE")
assert(not Purchase.IsActive() and Sniper.SuspendedBy() == nil, "Esc ends it, the Sniper sniffs again")
RunPending()
Tab.SetFastBuy(false)
AH.SendSearchQuery = realSend
-- Gone: none left at its price. Off the list, the line says so, the Sniper sniffs again, and the next
-- round (an answer older than the search: the sword still at 90g) does not bring it back.
sword = Pick()
AH.GetNumItemSearchResults = function() return 1 end
AH.GetItemSearchResultInfo = function(itemKey)
  local info = realInfo(itemKey, 1)
  info.buyoutAmount = 99000
  return info
end
Purchase.FRESH = -1
snf:Fire("OnKeyDown", "ENTER")
RunPending()
assert(not Sword(), "gone: off the list")
assert(snf.Status:GetText() == string.format(L["PURCHASE_GONE"], name) .. " " .. L["PURCHASE_SNIFFING"],
  "it says so: " .. snf.Status:GetText())
assert(not Purchase.IsActive() and Sniper.SuspendedBy() == nil, "the Sniper sniffs again")
Sniper.RoundNow()
RunPending()
assert(not Sword(), "the next round does not bring it back")
Purchase.FRESH = savedFresh
AH.GetNumItemSearchResults, AH.GetItemSearchResultInfo = realNum, realInfo
ns.ItemSearch.Search(sword.itemKey, false, function() end) -- on sale again at 90g
RunPending()
Sniper.RoundNow()
RunPending()
assert(Sword(), "found again by a search: a deal again")
-- Ready and no key press: the purchase ends by itself and the Sniper sniffs again.
sword = Pick()
Purchase.FRESH = -1
snf:Fire("OnKeyDown", "ENTER")
RunPending()
assert(Purchase.StepOf(sword) == "ready", "ready")
browses = calls.browse
FireTimers()
assert(not Purchase.IsActive() and Sniper.SuspendedBy() == nil, "no key press: it ends")
RunPending()
assert(calls.browse > browses, "and a round goes")
-- The bar (WoW: Forever): a whole round saves the market's size; then the round in flight says how far,
-- and between rounds what the last one read and when the next goes.
local total = ns.GetMarketDB().lastFullCount
assert(total and total > 1000, "the market's size: " .. tostring(total))
local p = Sniper.GetProgress()
fill, barText = Tab.Progress()
assert(fill == 1 and barText:find(string.format(L["SNIPER_BAR_ROUND_DONE"], p.round, p.lastCount, 0, 1):sub(1, 12), 1, true)
  and barText:find(tostring(p.lastCount), 1, true), "between rounds: " .. tostring(barText))
Sniper.RoundNow()
RunSome(1) -- the first page
p = Sniper.GetProgress()
fill, barText = Tab.Progress()
local elapsed = math.floor(GetTime() - p.roundStartedAt)
assert(p.busy and p.pages == 1 and math.abs(fill - p.reading / total) < 1e-9
  and barText == string.format(L["SNIPER_BAR_ROUND_PERCENT"], p.round + 1, math.floor(fill * 100), p.reading, total, 1, elapsed),
  "reading: " .. tostring(barText))
ns.GetMarketDB().lastFullCount = nil
fill, barText = Tab.Progress()
assert(fill == 0 and barText == string.format(L["SNIPER_BAR_ROUND_ROWS"], p.round + 1, p.reading, 1, elapsed),
  "the size not known yet: " .. tostring(barText))
RunPending()
assert(ns.GetMarketDB().lastFullCount == total, "saved again at the end of the round")
-- No answer at all (the Sniper stopped): after WATCHDOG seconds the purchase ends by itself.
snf.RunButton:Click()
RunPending()
AH.SendSearchQuery = function() end
Purchase.Press(sword, { name = name })
assert(Purchase.StepOf(sword) == "search", "searching")
FireTimers()
AH.SendSearchQuery = realSend
assert(not Purchase.IsActive() and snf.Status:GetText() == L["PURCHASE_TIMEOUT"], "it ends: " .. snf.Status:GetText())
RunPending()
FireTimers()
RunPending()
ns.GetMarketDB().variants[7000] = savedVariants
end)()

---------------------------------------------------------------- sniper list and repost
step("sniper: list mode, exact items and target prices")
ns.Tabs.Show("sniper")
local sl = ns.SniperTab.frame
if ns.Sniper.IsRunning() then sl.RunButton:Click() end
sl.SearchBox:SetText("")
assert(sl.TargetButton:GetText() == L["SNIPER_TARGET_MARKET"], "the Sniper starts on the whole market")
-- No list yet: adding an item (with a typo) creates the "Sniper" list and watches it.
sl.SideView.segments[2]:Click()
assert(sl.Targets:IsShown() and not sl.Buy:IsShown(), "the List panel shows")
do
sl.Targets.Add:SetText("Cooper Ore")
sl.Targets.Add:Fire("OnEnterPressed")
RunPending()
assert(sl.Targets.mode == "search" and sl.Targets.Back:IsShown(), "Enter searches: results with + Add")
local copperRow
for i, r in ipairs(sl.Targets.results) do if r.itemID == 2770 then copperRow = i end end
assert(copperRow, "a typo still finds Copper Ore")
sl.Targets.List.rows[copperRow].Target:Click()
assert(ns.SniperTab.CurrentList() == "Sniper" and ns.Lists.Get("Sniper").items[1].id == 2770, "+ Add puts it in the list")
assert(not sl.Targets.List.rows[copperRow].Target:IsEnabled(), "the row says it is in the list")
sl.Targets.Back:Click()
assert(sl.Targets.mode == "list", "back to the list")
-- Alt+click in the bags adds; Shift+click a link into the box adds.
altDown = true
HandleModifiedItemClick("|cffffffff|Hitem:2592::::::::60:::::|h[Wool Cloth]|h|r")
altDown = false
local hasWool = false
for _, e in ipairs(ns.Lists.Get("Sniper").items) do if e.id == 2592 then hasWool = true end end
assert(hasWool, "Alt+click from the bags adds the item")
ns.Lists.Remove("Sniper", 2592)
end
assert(sl.TargetButton:GetText():find("Sniper", 1, true) and not sl.FilterButton:IsEnabled(), "watching the list")
SlashCmdList["AUCTIONDETONATOR"]("snipe Shiny Sword 95s")
SlashCmdList["AUCTIONDETONATOR"]("snipe Linen Cloth 1s 50c")
local sniperList = {}
for _, entry in ipairs(ns.Lists.Get("Sniper").items) do sniperList[entry.id] = entry end
assert(sniperList[7000] and sniperList[7000].target == 9500, "the slash command adds with a target price")
assert(sniperList[2589] and sniperList[2589].target == 150)
assert(#sl.Targets.List.data == 3, "three items in the List panel")
sl.RunButton:Click()
RunPending()
assert(ns.Sniper.GetList() == "Sniper", "the Sniper watches the list")
local byItem = {}
for _, deal in ipairs(ns.Sniper.GetDeals()) do byItem[deal.itemID] = deal end
for id in pairs(byItem) do assert(id == 2589 or id == 2770 or id == 7000, "only items of the list, got " .. id) end
assert(byItem[2589] and byItem[2589].kind == "target" and byItem[2589].target == 150,
  "linen at 1s 20c is under its 1s 50c target: always a deal")
assert(byItem[2770] and byItem[7000] and byItem[7000].target == 9500, "copper and the sword are deals too")
assert(ns.Sniper.PriceNow(2589) == 120 and ns.Sniper.MaxPrice(byItem[2589]) == 150, "buy up to the target")
assert(sl.Targets.List.rows[1].Now:GetText() ~= "", "the List panel shows the price now")
-- A new target while it runs: the next round uses it.
ns.Lists.SetTarget("Sniper", 2589, 100)
sl.RunButton:Click("RightButton")
RunPending()
byItem = {}
for _, deal in ipairs(ns.Sniper.GetDeals()) do byItem[deal.itemID] = deal end
assert(not byItem[2589], "linen at 1s 20c is over the new 1s target: no deal (your price decides, never the margin)")
assert(ns.Sniper.PriceNow(2589) == 120, "the List panel still says its price now")
assert(byItem[2770], "copper has no target: the margin decides, as on the whole market")
-- 12/11/2026 (a player's video): the market's answer for many items at once can be old. Under your
-- target, a search of the item says if the price is real before it is a deal.
do
  local linenRow
  for _, row in ipairs(market) do if row.itemKey.itemID == 2589 then linenRow = row end end
  local AH = ns.AH
  local realSend, searched = AH.SendSearchQuery, 0
  AH.SendSearchQuery = function(key, ...) if key.itemID == 2589 then searched = searched + 1 end return realSend(key, ...) end
  -- The check alone: no search of its own each round, no answer of a moment ago (tested below).
  local S = ns.Sniper
  local probes, first, trust = S.PROBE_PER_ROUND, S.PROBE_FIRST, S.TRUST
  S.PROBE_PER_ROUND, S.PROBE_FIRST, S.TRUST = 0, 0, 0
  linenRow.minPrice = 90 -- an old answer: the auctions say 1s 20c (and 1s 40c, yours)
  sl.RunButton:Click("RightButton")
  RunPending()
  byItem = {}
  for _, deal in ipairs(ns.Sniper.GetDeals()) do byItem[deal.itemID] = deal end
  assert(searched == 1 and not byItem[2589], "90c is not on sale: no deal, got " .. searched .. " searches")
  assert(ns.Sniper.PriceNow(2589) == 120, "the price now is the real one, not the old answer")
  sl.RunButton:Click("RightButton")
  RunPending()
  byItem = {}
  for _, deal in ipairs(ns.Sniper.GetDeals()) do byItem[deal.itemID] = deal end
  assert(searched == 1 and not byItem[2589] and ns.Sniper.PriceNow(2589) == 120,
    "the same old answer again: no new search, no deal, the price does not jump")
  -- Now it is real: 95c on sale.
  linenRow.minPrice = 95
  listings[2589][1][1] = 95
  sl.RunButton:Click("RightButton")
  RunPending()
  byItem = {}
  for _, deal in ipairs(ns.Sniper.GetDeals()) do byItem[deal.itemID] = deal end
  assert(searched == 2 and byItem[2589] and byItem[2589].target == 100 and byItem[2589].price == 95,
    "95c is real and under the 1s target: a deal")
  assert(ns.Sniper.MaxPrice(byItem[2589], 0.05) == 100, "you pay your target at most, never the margin's price")
  linenRow.minPrice, listings[2589][1][1] = 120, 120

  -- 14/11/2026 (a player's pictures: "now 90c" in green on the List panel, an empty deals list).
  -- The search of the item is slow: the deal shows at once, marked "checking", with no sound; the
  -- List panel says its price is being checked (not green). The answer makes it a deal, or takes it out.
  local function Linen()
    for _, deal in ipairs(ns.Sniper.GetDeals()) do
      if deal.itemID == 2589 then return deal end
    end
  end
  local function LinenRow()
    ns.SniperTab.Refresh()
    for i, entry in ipairs(sl.Targets.List.data) do
      if entry.id == 2589 then return sl.Targets.List.rows[i] end
    end
  end
  local realSound, rang = PlaySound, 0
  PlaySound = function() rang = rang + 1 end
  local t, savedTime = GetTime(), GetTime -- the test's own clock (at most one sound a second)
  GetTime = function() return t end
  local hold = {}
  AH.SendSearchQuery = function(key, ...)
    if key.itemID == 2589 then
      searched = searched + 1
      hold[#hold + 1] = { key, ... }
      return
    end
    return realSend(key, ...)
  end
  local function Answer()
    local held = table.remove(hold, 1)
    realSend(unpack(held))
    RunPending()
  end
  sl.RunButton:Click("RightButton") -- 1s 20c again: the 95c deal leaves
  RunPending()
  assert(not Linen(), "over the target again: no deal")
  linenRow.minPrice, listings[2589][1][1] = 80, 80 -- really on sale at 80c
  searched, rang = 0, 0
  t = t + 2
  sl.RunButton:Click("RightButton")
  RunPending()
  local linen = Linen()
  assert(searched == 1 and #hold == 1, "its search is on its way")
  assert(linen and linen.checking and linen.price == 80 and linen.target == 100, "on the list at once, marked")
  assert(rang == 0, "no sound for a price not checked yet")
  local now, unsure = ns.Sniper.PriceNow(2589)
  assert(now == 80 and unsure == true, "the price now waits for its check")
  local text = LinenRow().Now:GetText()
  assert(text:find(L["PURCHASE_TAG_VERIFY"], 1, true) and not text:find("|cff40ff40", 1, true),
    "the List panel says checking, not green: " .. text)
  local shown
  for i, deal in ipairs(sl.List.data) do if deal.itemID == 2589 then shown = sl.List.rows[i] end end
  assert(shown and shown.Name:GetText():find("[" .. L["PURCHASE_TAG_VERIFY"] .. "]", 1, true), "the deal's row says checking")
  -- No answer (the search's own timeout): the deal stays, marked, and the next round asks again.
  hold = {}
  FireTimers()
  RunPending()
  sl.RunButton:Click("RightButton")
  RunPending()
  assert(searched >= 2 and #hold == 1 and Linen() and Linen().checking and rang == 0, "asked again, still marked")
  Answer()
  linen = Linen()
  assert(linen and not linen.checking and linen.price == 80, "the search says it is real: a deal")
  assert(rang == 1, "and it rings now")
  now, unsure = ns.Sniper.PriceNow(2589)
  assert(now == 80 and not unsure and LinenRow().Now:GetText():find("|cff40ff40", 1, true), "green now")
  -- The search is the truth for a moment: an old answer of the market (1s 20c) does not take the deal out.
  S.TRUST = trust
  linenRow.minPrice = 120
  sl.RunButton:Click("RightButton")
  RunPending()
  assert(Linen() and Linen().price == 80 and ns.Sniper.PriceNow(2589) == 80, "an old answer: the deal stays")
  linenRow.minPrice = 80
  S.TRUST = 0
  -- A price the market says and no auction has: shown marked, then out (never a deal, never a sound).
  linenRow.minPrice = 70
  searched, rang = 0, 0
  sl.RunButton:Click("RightButton")
  RunPending()
  assert(Linen() and Linen().price == 80 and not Linen().checking, "the deal on the list stays as it is while 70c is checked")
  Answer()
  assert(Linen() and Linen().price == 80, "70c is not on sale: the real 80c is the deal")
  listings[2589][1][1] = 120 -- the 80c one was bought
  linenRow.minPrice = 75
  sl.RunButton:Click("RightButton")
  RunPending()
  Answer()
  assert(not Linen() and rang == 0 and ns.Sniper.PriceNow(2589) == 120, "75c is not on sale: out, no sound, the real price")
  -- The same false price again, after the checked one got old: checked without a word, never shown first.
  local keep = S.CHECK_KEEP
  S.CHECK_KEEP = 0
  sl.RunButton:Click("RightButton")
  RunPending()
  now, unsure = ns.Sniper.PriceNow(2589)
  assert(#hold == 1 and not Linen() and now == 120 and not unsure, "a price found false before: asked again, not shown")
  S.CHECK_KEEP = keep
  Answer()
  assert(#hold == 0 and not Linen(), "still not on sale")
  -- The auction house closes with a check on its way: its answer never comes. Open again, the item
  -- is checked again (it stayed "being checked" until a /reload, and its deal never showed).
  linenRow.minPrice, listings[2589][1][1] = 85, 85
  sl.RunButton:Click("RightButton")
  RunPending()
  assert(#hold == 1 and Linen() and Linen().checking, "85c: shown, its search on its way")
  FireGameEvent("AUCTION_HOUSE_CLOSED")
  RunPending()
  assert(not ns.Sniper.IsRunning() and not Linen(), "closed: stopped, and the unchecked deal is not left on the list")
  hold = {}
  FireGameEvent("AUCTION_HOUSE_SHOW")
  RunPending()
  ns.Tabs.Show("sniper")
  if not ns.Sniper.IsRunning() then sl.RunButton:Click() end
  RunPending()
  assert(ns.Sniper.GetList() == "Sniper" and #hold >= 1, "running again: the item is searched again")
  while #hold > 0 do Answer() end
  assert(Linen() and not Linen().checking and Linen().price == 85, "and its deal shows")
  AH.SendSearchQuery = realSend
  -- Every round a few items of the list get a search of their own, in turn: the real auctions, also
  -- when the market's answer is old. The market says 1s 20c; an auction at 60c is on sale.
  S.PROBE_PER_ROUND, S.PROBE_FIRST, S.TRUST = probes, first, trust
  local probed = {}
  AH.SendSearchQuery = function(key, ...) probed[key.itemID] = (probed[key.itemID] or 0) + 1 return realSend(key, ...) end
  linenRow.minPrice, listings[2589][1][1] = 120, 60
  FireTimers() -- nothing waits from the rounds before
  RunPending()
  probed, rang = {}, 0
  t = t + 100 -- the answers of before are old
  sl.RunButton:Click("RightButton")
  RunPending()
  assert((probed[2589] or 0) >= 1, "the linen got a search of its own")
  linen = Linen()
  assert(linen and linen.price == 60 and not linen.checking and rang == 1, "the 60c auction is a deal, and rings")
  assert(ns.Sniper.PriceNow(2589) == 60, "the List panel says the real price")
  -- The deal on the list is searched again each round: bought by someone else, it leaves at once.
  listings[2589][1][1] = 120
  t = t + 3
  probed = {}
  sl.RunButton:Click("RightButton")
  RunPending()
  assert((probed[2589] or 0) >= 1 and not Linen() and ns.Sniper.PriceNow(2589) == 120, "bought by someone else: out in the next round")
  -- No list (the whole market, a name): no search of its own.
  GetTime = savedTime
  PlaySound = realSound
  AH.SendSearchQuery = realSend
  ns.Lists.SetTarget("Sniper", 2589, 150)
  sl.RunButton:Click("RightButton")
  RunPending()
end
-- The search box filters the deals shown as you type; the Sniper still watches every item of the list.
sl.SearchBox:SetText("copper")
local filtered = ns.SniperTab.Deals()
assert(#filtered == 1 and filtered[1].itemID == 2770, "the search box filters the list shown")
assert(#ns.Sniper.GetDeals() >= 3 and ns.Sniper.IsRunning(), "the Sniper still watches the whole list")
sl.SearchBox:SetText("zzz")
assert(#ns.SniperTab.Deals() == 0, "no deal with that name")
ns.SniperTab.Refresh()
assert(sl.Empty:IsShown(), "the empty list says the box filters it")
sl.SearchBox:SetText("")
-- Stop: the list stays on the screen. It filled up with the whole market's deals, items not in the list.
do
  local running = {}
  for _, deal in ipairs(ns.SniperTab.Deals()) do running[deal.itemID] = deal end
  ns.DB.SetSeen(2845, 10, 1, time()) -- the market has a deal outside the list: a vendor pays 1s for this 10c axe
  sl.RunButton:Click()
  RunPending()
  assert(not ns.Sniper.IsRunning(), "stopped")
  assert(sl.Status:GetText() == L["SNIPER_STOPPED"], "it says so")
  local stopped, count = {}, 0
  for _, deal in ipairs(ns.SniperTab.Deals()) do stopped[deal.itemID], count = deal, count + 1 end
  for id, deal in pairs(running) do
    assert(stopped[id] and stopped[id].price == deal.price, "Stop keeps the list's item " .. id)
  end
  for id in pairs(stopped) do assert(running[id], "Stop brings in an item not in the list: " .. id) end
  ns.SniperTab.Refresh()
  assert(#sl.List.data == count and sl.Status:GetText() == string.format(L["SNIPER_LIST_STOPPED"], "Sniper", count),
    "the screen and the line say the same")
  -- The test would prove nothing if the market had nothing else to show.
  local other = false
  ns.Sniper.ForgetLastScanDeals()
  for _, deal in ipairs(ns.Sniper.LastScanDeals(0)) do
    if deal.itemID == 2845 then other = true end
  end
  assert(other and not stopped[2845], "the axe is a deal of the market, not of the list")
  -- As the last round left it: its NEW tag and its link stay.
  assert(stopped[2770] == running[2770], "the same deal, not a copy from the price database")
  -- A new target while stopped shows at once; a price lower than it says target.
  ns.Lists.SetTarget("Sniper", 2589, 150)
  RunPending()
  local linen
  for _, deal in ipairs(sl.List.data) do if deal.itemID == 2589 then linen = deal end end
  assert(linen and linen.target == 150 and linen.price == 120, "stopped: the new target shows now")
  ns.Lists.SetTarget("Sniper", 2589, 100)
  RunPending()
  linen = nil
  for _, deal in ipairs(sl.List.data) do if deal.itemID == 2589 then linen = deal end end
  assert(not linen, "stopped: over the new target, off the list at once")
  ns.Lists.SetTarget("Sniper", 2589, 150)
  RunPending()
  -- What the last round did not find on sale stays out, though the price database still has it.
  sl.RunButton:Click()
  RunPending()
  assert(ns.Sniper.IsRunning() and ns.Sniper.PriceNow(2770), "running again")
  local savedSearch = ns.Market.SearchItems
  ns.Market.SearchItems = function(_, done) defer(function() done({}) end) end
  sl.RunButton:Click("RightButton")
  RunPending()
  ns.Market.SearchItems = savedSearch
  assert(ns.Sniper.PriceNow(2770) == false, "a round: copper not on sale")
  sl.RunButton:Click()
  RunPending()
  assert(#ns.SniperTab.Deals() == 0, "stopped: what the last round did not find stays out")
  assert(sl.Empty:IsShown() and sl.Empty.Title:GetText() == L["SNIPER_EMPTY_LIST"]
    and sl.Empty.Body:GetText() == string.format(L["SNIPER_EMPTY_LIST_BODY"], "Sniper"), "and the card says what to do")
  sl.RunButton:Click() -- a round that finds them again
  RunPending()
  sl.RunButton:Click()
  RunPending()
  assert(#ns.SniperTab.Deals() == count, "found again: the list is back")
  -- Another target while stopped: the screen follows.
  ns.SniperTab.SetList(false)
  RunPending()
  ns.Sniper.ForgetLastScanDeals()
  local whole = 0
  for _, deal in ipairs(ns.SniperTab.Deals()) do
    if deal.fromScan then whole = whole + 1 end
  end
  assert(whole > 0, "the whole market: the last scan's deals again")
  ns.DB.MarkGone(2845)
  ns.Sniper.ForgetLastScanDeals()
  ns.SniperTab.SetList("Sniper")
  RunPending()
  -- The list's own deals again, by the last prices read (copper, with no target, by the margin).
  local listed = {}
  for _, entry in ipairs(ns.Lists.Get("Sniper").items) do listed[entry.id] = true end
  assert(#sl.List.data > 0 and #sl.List.data == #ns.Sniper.ListDeals("Sniper"), "the list again")
  for _, deal in ipairs(sl.List.data) do assert(listed[deal.itemID], "only the list's items: " .. deal.itemID) end
end
-- Clicking a deal opens the Buy panel; Enter only buys from there.
sl.List.rows[1]:Fire("OnClick", "LeftButton")
assert(sl.Buy:IsShown(), "a deal opens the Buy panel")
-- x removes an item; back to the whole market from the Watch menu.
sl.SideView.segments[2]:Click()
local before3 = #ns.Lists.Get("Sniper").items
sl.Targets.List.rows[1].Remove:Click()
assert(#ns.Lists.Get("Sniper").items == before3 - 1, "x removes the item")
sl.TargetButton:Click()
sl.TargetButton.popup.buttons[1]:Click()
assert(ns.SniperTab.CurrentList() == nil and sl.FilterButton:IsEnabled(), "back to the whole market")
-- Empty list: a clear message, no round.
ns.Lists.Create("Vazia")
ns.SniperTab.SetList("Vazia")
sl.RunButton:Click()
assert(not ns.Sniper.IsRunning() and sl.Status:GetText() == L["SNIPER_LIST_EMPTY"], "an empty list does not start")
ns.SniperTab.SetList(false)
ns.Lists.Delete("Vazia")

step("alerts from a list: target price, else 10% under the usual price")
do
  ns.Lists.Create("Alertas")
  ns.Lists.Add("Alertas", 2770, 1)
  ns.Lists.SetTarget("Alertas", 2770, 150)
  ns.Lists.Add("Alertas", 2840, 1)
  ns.Lists.Add("Alertas", 999991, 1) -- never seen: no price, no alert
  local market = ns.DB.GetMarketValue(2840)
  local set = ns.AlertsTab.AlertsFromList("Alertas")
  assert(set == (market and 2 or 1), "one alert per item with a price, got " .. set)
  assert(ns.Alerts.Get(2770).price == 150, "the target price")
  assert(not market or ns.Alerts.Get(2840).price <= market, "10% under the usual price")
  assert(not ns.Alerts.Get(999991), "no price: no alert")
  ns.Alerts.Remove(2770)
  ns.Alerts.Remove(2840)
  ns.Lists.Delete("Alertas")
end

step("offers: the last scan's deals when the Sniper is stopped, and the type chips")
do
  if ns.Sniper.IsRunning() then ns.Sniper.Stop() end
  ns.SniperTab.SetList(false)
  ns.Tabs.Show("sniper")
  local snf = ns.SniperTab.frame
  RunPending() -- back on the whole market its best deal was picked and searched: the fake market has none
  ns.DB.SetSeen(2845, 10, 1, time()) -- a deal of the last scan: a vendor pays 1s for this 10c axe
  ns.Sniper.ForgetLastScanDeals()
  local deals = ns.SniperTab.Deals()
  local fromScan = false
  for _, deal in ipairs(deals) do if deal.fromScan then fromScan = true end end
  assert(fromScan, "stopped: the deals of the last scan (" .. #deals .. ")")
  ns.SniperTab.Refresh()
  assert(snf.Status:GetText():find("%d"), "the status says they come from the last scan: " .. snf.Status:GetText())
  -- Only VENDOR: every deal shown pays at a vendor.
  snf.Kinds.ah:Click()
  snf.Kinds.de:Click()
  assert(AUCTIONDETONATOR_CONFIG.offerAH == false and AUCTIONDETONATOR_CONFIG.offerDE == false, "the chips are saved")
  for _, deal in ipairs(ns.SniperTab.Deals()) do
    assert(deal.profits.vendor or deal.target, "only VENDOR deals with only VENDOR on")
  end
  assert(snf.Kinds.de:GetText():find("%d"), "each type button says how many deals it has: " .. tostring(snf.Kinds.de:GetText()))
  -- The columns fit their text: none runs into the next (a 186g 30s 82c worth did).
  do
    for _, r in ipairs(snf.List.rows) do r:SetWidth(520) end -- the fake client has no layout (the table is 520 wide now)
    snf.List.FitColumns()
    local row = snf.List.rows[1]
    local order = { "Price", "Normal", "Edge", "Sold", "OnSale", "Type" } -- the Off column again (31/10/2026), no Profit
    for i = 1, #order - 1 do
      local a, b = row[order[i]], row[order[i + 1]]
      assert(select(4, a:GetPoint(1)) + a:GetWidth() <= select(4, b:GetPoint(1)), order[i] .. " runs into " .. order[i + 1])
    end
    local short = function(copper) -- the coin icons, read as the letters
      return (ns.Util.FormatMoneyShort(copper):gsub("|c%x%x%x%x%x%x%x%x", ""):gsub("|r", "")
        :gsub("|T[^|]*GoldIcon[^|]*|t", "g"):gsub("|T[^|]*SilverIcon[^|]*|t", "s"):gsub("|T[^|]*CopperIcon[^|]*|t", "c"))
    end
    assert(short(1863082):find("186g") and not short(1863082):find("s"), "from 100g: gold only")
    assert(short(13082):find("1g") and short(13082):find("30s") and not short(13082):find("82c"), "1g 30s")
    assert(short(3950):find("39s") and short(3950):find("50c"), "39s 50c")
  end
  snf.Kinds.ah:Click()
  snf.Kinds.de:Click()
  assert(#ns.SniperTab.Deals() == #deals, "all types again")
  -- The margin goes by the types that are on (11/11/2026): an item 55% under its auction price but
  -- 9% under its dust, with only DE on and a 30% margin, showed as "9% off" and would not go away.
  do
    local realEvaluate = ns.Sniper.Evaluate
    local savedMargin = ns.Config.Get("sniperMinDiscount")
    ns.Sniper.Evaluate = function(row)
      if row.itemID ~= 2845 then
        return nil
      end
      return { kind = "flip", itemID = 2845, itemKey = row.itemKey, key = "2845:0:0", price = 3600, qty = 1,
        baseline = 8000, reference = 8000, profit = 4000, discount = 0.55, jackpot = false,
        profits = { ah = 4000, de = 163 }, worths = { ah = 8000, de = 3961 } }
    end
    ns.Sniper.ForgetLastScanDeals()
    local function Shown()
      local list, counts = ns.SniperTab.Deals()
      return list[1], counts, #list
    end
    ns.Config.Set("sniperMinDiscount", 0.3)
    local deal, counts, n = Shown()
    assert(n == 1 and ns.SniperTab.DiscountOf(deal) == 55, "all types on: 55% under its auction price")
    assert(deal.maxPrice == 5600, "buy up to the auction price less the margin, got " .. tostring(deal.maxPrice))
    assert(counts.ah == 1 and counts.de == 0, "at 30% it is an AH deal only")
    ns.Config.Set("offerAH", false)
    ns.Config.Set("offerVendor", false)
    deal, counts, n = Shown()
    assert(n == 0, "only DE on, 9% under its dust, margin 30%: no deal on the screen")
    assert(counts.ah == 1 and counts.de == 0, "the AH button still says it has one")
    ns.Config.Set("sniperMinDiscount", 0.05)
    deal, counts, n = Shown()
    assert(n == 1 and ns.SniperTab.DiscountOf(deal) == 9 and counts.de == 1, "margin 5%: the DE deal, 9% off")
    assert(select(2, ns.SniperTab.WorthOf(deal)) == "de" and deal.viewProfit == 163, "worth and profit: the dust")
    assert(deal.maxPrice == 3762, "only DE on: never more than the dust less the margin, got " .. tostring(deal.maxPrice))
    assert(ns.Sniper.MaxPrice(deal, 0.3, ns.Sniper.ALL_KINDS) == 5600, "asked for every type: the auction price")
    -- A jackpot by its auction price is no jackpot with AH off: the dust's margin decides.
    deal.jackpot, deal.jackpotKind = true, "ah"
    ns.Config.Set("sniperMinDiscount", 0.3)
    assert(select(3, Shown()) == 0, "AH off: its jackpot does not show by itself")
    ns.Config.Set("offerAH", true)
    assert(select(3, Shown()) == 1, "AH on: the jackpot shows")
    ns.Config.Set("offerVendor", true)
    ns.Config.Set("sniperMinDiscount", savedMargin)
    ns.Sniper.Evaluate = realEvaluate
    ns.Sniper.ForgetLastScanDeals()
    assert(#ns.SniperTab.Deals() == #deals, "the last scan's deals again")
  end
  -- A deal's item page (chart, listings, bids), and Back comes back to the offers.
  ns.SniperTab.OpenItemPage(deals[1])
  RunPending()
  assert(ns.BuyHub.View() == "search" and ns.BuyTab.frame.Detail:IsShown(), "the item page opens")
  ns.BuyTab.frame.Detail.Back:Click()
  assert(ns.BuyHub.View() == "offers" and ns.SniperTab.frame:IsShown(), "Back: the offers again")
  assert(snf.Buy.ItemPage and snf.FastBuy, "Item page button; Fast buy in the buy panel")
end

step("auctionator together: a kind question")
assert(not ns.Coexist.ShouldAsk(), "nothing to ask when Auctionator is off")
otherAddons.Auctionator = true
assert(ns.Coexist.ShouldAsk(), "Auctionator on: ask")
FireGameEvent("AUCTION_HOUSE_SHOW")
local cx = ns.Coexist.GetFrame()
assert(cx and cx:IsShown(), "the question shows")
assert(cx.Body:GetText() == L["COEXIST_BODY"])
cx.LaterButton:Click()
assert(not cx:IsShown() and not ns.Coexist.ShouldAsk(), "not now: not again this session")
cx.OffButton:Click()
assert(disabledAddons[1] == "Auctionator" and reloads == 1, "the button turns Auctionator off and reloads")
cx.NeverButton:Click()
assert(AUCTIONDETONATOR_CONFIG.askAuctionator == false, "never ask again is saved")
otherAddons.Auctionator = nil
-- TradeSkillMaster: the two cannot run together. With Auctionator on too: one question, then the other.
AUCTIONDETONATOR_CONFIG.askAuctionator = true
otherAddons.Auctionator, otherAddons.TradeSkillMaster = true, true
local asked = ns.Coexist.ShouldAsk()
assert(asked and asked.name == "TradeSkillMaster", "Auctionator was asked this session: TradeSkillMaster now")
FireGameEvent("AUCTION_HOUSE_SHOW")
assert(cx:IsShown() and cx.Body:GetText() == L["COEXIST_TSM_BODY"] and cx.OffButton:GetText() == L["COEXIST_TSM_TURN_OFF"],
  "the TradeSkillMaster question")
cx.OffButton:Click()
assert(disabledAddons[#disabledAddons - 1] == "TradeSkillMaster" and disabledAddons[#disabledAddons] == "TradeSkillMaster_AppHelper"
  and reloads == 2, "the button turns TradeSkillMaster (and its helper) off and reloads")
cx.NeverButton:Click()
assert(AUCTIONDETONATOR_CONFIG.askTSM == false and not cx:IsShown(), "never ask again, for TradeSkillMaster")
assert(ns.Features.Find("coexistTSM").key == "askTSM", "a Feature Toggle box for it")
AUCTIONDETONATOR_CONFIG.askAuctionator = false
otherAddons.TradeSkillMaster = nil
ns.Tabs.Show("sniper")

step("sell: no Sales Cart; the item menu, the money boxes and the deposits")
ns.Tabs.Show("sell")
bags[0][6] = { itemID = 2589, stackCount = 20 }
FireGameEvent("BAG_UPDATE_DELAYED")
assert(ns.Cart == nil and ns.CartView == nil, "the Sales Cart is gone")
assert(sellFrame.Cart == nil and sellFrame.CartButton == nil, "no Sales Cart view or button")
assert(ns.SellTab.ShowCart == nil and ns.SellTab.AddToCart == nil, "nothing left of its wiring")
do
  local savedOut = ns.Print
  local helped = false
  ns.Print = function() helped = true end
  SlashCmdList["AUCTIONDETONATOR"]("cart")
  ns.Print = savedOut
  assert(helped, "/adeto cart is an unknown command now: it answers with the help")
end
local copperCell
for _, row in ipairs(sellFrame.Grid.rows) do
  for _, cell in ipairs(row.cells) do
    if cell.entry and cell.entry.itemID == 2770 then copperCell = cell end
  end
end
assert(copperCell, "copper must be in the grid")
-- The right-click menu only has the shelves now.
copperCell:Fire("OnClick", "RightButton")
assert(copperCell.popup.buttons[1]:GetText() == ns.L["SHELF_ALWAYS"], "the menu starts with the shelves")
copperCell.popup.buttons[3]:Click() -- no shelf: changes nothing
assert(ns.Shelves.Get(2770) == nil)
local linenEntry
for _, e in ipairs(ns.Bags.SortedForSelling(false)) do if e.itemID == 2589 then linenEntry = e end end
-- A click on an item opens its details.
copperCell:Fire("OnClick", "LeftButton")
RunPending()
assert(sellFrame.Details:IsShown() and not sellFrame.Empty:IsShown(), "details or the empty text, never both")
-- A price is asked with one box for gold, silver and copper, filled with the price now.
do
  local mf
  local got = "none"
  ns.Dialogs.AskMoney("?", 10500, function(price) got = price end)
  mf = ns.Dialogs.moneyFrame
  assert(mf and mf:IsShown() and mf.Money:GetCopper() == 10500, "g, s, c boxes with the price now")
  mf.Money:SetCopper(10600)
  mf.Accept:Click()
  assert(not mf:IsShown() and got == 10600, "OK closes it")
  -- Empty: OK waits for a price, unless empty is allowed ("no target" gives nil).
  got = "none"
  ns.Dialogs.AskMoney("?", nil, function(price) got = price end)
  mf.Accept:Click()
  assert(mf:IsShown() and got == "none", "no price yet: OK waits")
  mf.Cancel:Click()
  ns.Dialogs.AskMoney("?", 500, function(price) got = price end, true)
  for _, box in ipairs(mf.Money.boxes) do box:SetText("") end
  mf.Accept:Click()
  assert(got == nil and not mf:IsShown(), "empty allowed: nil")
end
-- The Sell page shows the deposit of each duration.
do
  ns.SellTab.Select(1)
  assert(sellFrame.Details:IsShown(), "the details are on the Sell page")
  local text = sellFrame.Details.Deposit:GetText()
  for index = 1, 3 do
    assert(text:find(ns.Duration.Hours(index) .. "h", 1, true), "deposits: " .. text)
  end
end
do
  local each = ns.Post.Deposits(linenEntry, 100)
  assert(each[1] and each[2] and each[3] and each[1] < each[3], "a longer post costs more")
  assert(ns.Post.DepositsText(each, 2):find("|cffffd100" .. ns.Duration.Hours(2) .. "h", 1, true),
    "the picked duration is gold")
  -- WoW: Forever: never under 1s an auction (the game said 10c, 20c, 30c for 5 units).
  local small = ns.Post.Deposits(linenEntry, 5)
  assert(small[1] == 100 and small[2] == 100 and small[3] == 100 and not small.estimated, "at least 1s")
  -- Gear: each copy is an auction (4 bags: 4 deposits); the fake game says 300c each duration step.
  local bag = { itemID = linenEntry.itemID, name = "Herb Pouch", isCommodity = false, count = 4, -- the bag slot of the cloth, read as gear
    locations = linenEntry.locations }
  assert(ns.Post.AuctionCount(bag, 4) == 4 and ns.Post.AuctionCount(linenEntry, 150) == 1, "auctions counted")
  assert(ns.Post.Deposit(bag, 1, 4) == 400, "4 bags: at least 4s, not " .. tostring(ns.Post.Deposit(bag, 1, 4)))
  assert(ns.Post.Deposit(bag, 3, 4) == 900, "over the floor: the game's number")
  assert(sellFrame.Details.Deposit:GetText(), "shown")
end

step("sell: post my bags")
do
  assert(sellFrame.PostScanButton, "the Post my bags button")
  -- The main action of the tab: orange (primary, like Buy materials), taller, with a bag; same words.
  do
    local post = sellFrame.PostScanButton
    assert(post.style == "primary" and post:GetHeight() >= 34 and post.Icon and post:GetText() == L["POSTSCAN_BUTTON"],
      "Post my bags: primary, taller, a bag, its words")
  end
  sellFrame.PostScanButton:Click()
  RunPending()
  local ps = sellFrame.PostScan
  assert(ps:IsShown() and not sellFrame.Inset:IsShown() and not sellFrame.Details:IsShown(),
    "Post my bags takes the place of the grid")
  local rows = ns.PostScan.Rows()
  assert(#rows >= 2, "every item of the bags: " .. #rows)
  local linen
  for i, row in ipairs(rows) do
    assert(row.status ~= "pricing", "every row priced: " .. row.name)
    assert(row.status ~= "ready" or row.reason, "a reason for each: " .. row.name)
    if row.itemID == 2589 then linen = i end
  end
  assert(linen, "linen in the list")
  local lr = rows[linen]
  assert(lr.price and lr.price > 0 and lr.qty == lr.count, "a price and the whole pile: " .. tostring(lr.price))
  assert(ps.List.rows[1].Reason:GetText() ~= "", "the Why column")
  assert(ps.Panel.Now:GetText():find("%d"), "the item of now: " .. tostring(ps.Panel.Now:GetText()))
  -- Your floor over the price: not posted; "post at the floor": posted at the floor.
  local price = lr.price
  ns.PostScan.SetRule(lr.priceKey, "floor", price + 100)
  assert(lr.reason == "floorSkip" and not lr.checked, "under your floor: not posted")
  ns.PostScan.SetRule(lr.priceKey, "below", "floor")
  assert(lr.reason == "floorPost" and lr.price == price + 100 and lr.checked, "posting at your floor")
  ns.PostScan.SetRule(lr.priceKey, "floor", nil)
  ns.PostScan.SetRule(lr.priceKey, "below", nil)
  assert(lr.price == price and lr.reason ~= "floorPost", "no floor: the price again")
  -- Your ceiling under the price.
  ns.PostScan.SetRule(lr.priceKey, "ceiling", price - 1)
  assert(lr.reason == "ceiling" and lr.price == price - 1, "over your ceiling: at the ceiling")
  ns.PostScan.SetRule(lr.priceKey, "ceiling", nil)
  -- Keep all: nothing to post. Post at most 3.
  ns.PostScan.SetRule(lr.priceKey, "keep", lr.count)
  assert(lr.reason == "keep" and lr.qty == 0 and not lr.checked, "keeping them all")
  ns.PostScan.SetRule(lr.priceKey, "keep", nil)
  ns.PostScan.SetRule(lr.priceKey, "max", 3)
  assert(lr.qty == 3 and lr.checked, "at most 3")
  assert(AUCTIONDETONATOR_LISTS.postRules[tostring(lr.priceKey)].max == 3, "the rule is saved")
  -- Rules are numbers; a ceiling under the floor loses (the floor wins).
  ns.PostScan.SetRule(lr.priceKey, "floor", price + 100)
  ns.PostScan.SetRule(lr.priceKey, "below", "floor")
  ns.PostScan.SetRule(lr.priceKey, "ceiling", price + 50)
  assert(lr.price == price + 100 and lr.reason == "floorPost", "the floor wins over a lower ceiling")
  ns.PostScan.SetRule(lr.priceKey, "floor", nil)
  ns.PostScan.SetRule(lr.priceKey, "below", nil)
  ns.PostScan.SetRule(lr.priceKey, "ceiling", nil)
  AUCTIONDETONATOR_LISTS.postRules["777:0"] = { floor = "abc", keep = -2, below = "x", junk = 1 }
  ns.PostScan.CleanRules()
  assert(AUCTIONDETONATOR_LISTS.postRules["777:0"] == nil, "bad rules are dropped")
  -- The rules boxes change the item they show, even when the next row to post moves.
  ns.PostScan.SetFocus(linen)
  ps.Panel.Max:SetText("3")
  ps.Panel.Max:Fire("OnTextChanged", true)
  assert(AUCTIONDETONATOR_LISTS.postRules[tostring(lr.priceKey)].max == 3, "the box saves the shown item's rule")
  -- Only linen marked; Enter posts it (3 of them), and the row says Posted.
  ns.PostScan.SetAllChecked(false)
  assert(not ns.PostScan.Current(), "nothing marked: nothing to post")
  ns.PostScan.SetChecked(linen, true)
  -- A clicked row that is not marked: Enter posts nothing (never another row than the one you see).
  local other = linen == 1 and 2 or 1
  ns.PostScan.SetFocus(other)
  assert(not ns.PostScan.Current(), "the clicked row is not marked: nothing posts")
  ns.PostScan.SetFocus(linen)
  local posts = #calls.post
  sellFrame:Fire("OnKeyDown", "ENTER")
  RunPending()
  if #calls.post == posts then -- a price under the safety guard asks for a second press
    sellFrame:Fire("OnKeyDown", "ENTER")
    RunPending()
  end
  assert(#calls.post == posts + 1 and calls.post[#calls.post].qty == 3, "Enter posts the marked item, at most 3")
  assert(lr.status == "posted", "the row says posted: " .. tostring(lr.status))
  FireGameEvent("BAG_UPDATE_DELAYED")
  RunPending()
  assert(ps:IsShown() and not sellFrame.Details:IsShown() and not sellFrame.Count:IsShown(),
    "after a post the item details never show on top of Post my bags")
  local done = ns.PostScan.Counts()
  assert(done == 1 and ps.Progress:GetText():find("1"), "the progress counts it")
  -- The cards and the progress bar count the same rows; the posted row says so in a word.
  local _, marked2 = ns.PostScan.Counts()
  assert(ps.KPIToPost.Value:GetText() == tostring(marked2 - done)
    and ps.Progress:GetText() == string.format(ns.L["POSTSCAN_PROGRESS"], done, marked2), "counters agree")
  assert(ns.PostScanView.StateOf(lr) == ns.L["POSTSCAN_S_POSTED"], "the row's chip: Posted")
  ns.PostScan.SetRule(lr.priceKey, "max", nil)
  assert(AUCTIONDETONATOR_LISTS.postRules[tostring(lr.priceKey)] == nil, "no rules left: nothing saved")
  ps.BackButton:Click()
  assert(not ps:IsShown() and sellFrame.Inset:IsShown(), "Back: selling item by item")
end

step("sell: post my bags from a list, with rules per list")
;(function()
  local PS, L = ns.PostScan, ns.L
  assert(ns.Lists.Create("Bag mats") and ns.Lists.Add("Bag mats", 2589, 1), "a list with linen")
  assert(ns.Lists.Create("Bag ores") and ns.Lists.Add("Bag ores", 2770, 1) and ns.Lists.Add("Bag ores", 2589, 1))
  -- An old save: a list without rules has none, and the bags are the source.
  assert(next(ns.Lists.Rules("Bag mats")) == nil and ns.Lists.Get("Bag mats").rules == nil, "no rules yet")
  sellFrame.PostScanButton:Click()
  RunPending()
  local ps = sellFrame.PostScan
  assert(PS.Source() == nil and ps.Source:GetText():find(L["POSTSCAN_SOURCE_BAGS"], 1, true), "My bags first")
  local all = #PS.Rows()
  -- Locking an item (20/11/2026, Jamil: "every item of the bags shows there, and some I will never
  -- sell"): a right click on its row, "Never sell this item". It leaves the list, no scan brings it
  -- back, and the Locked button over the list unlocks it.
  do
    local function Linen()
      local found, at, count = nil, nil, 0
      for i, row in ipairs(PS.Rows()) do
        if row.itemID == 2589 then
          found, at, count = found or row, at or i, count + 1
        end
      end
      return found, at, count
    end
    local function Widget(data)
      for _, row in ipairs(ps.List.rows) do
        if row:IsShown() and row.data == data then return row end
      end
    end
    local linen, _, stacks = Linen()
    assert(linen and stacks >= 1 and not ns.Shelves.IsNever(2589), "linen is in the list, not locked")
    assert(not ps.Locked:IsShown() and #PS.Locked() == 0, "nothing locked: no Locked button")
    -- The row you look at keeps the focus when another item is locked.
    local other
    for i, row in ipairs(PS.Rows()) do
      if row.itemID ~= 2589 and not other then other = row PS.SetFocus(i) end
    end
    assert(other and PS.Focused() == other, "another row is picked")
    -- The tooltip of a row says how.
    local lines = {}
    local addLine = GameTooltip.AddLine
    GameTooltip.AddLine = function(_, text) lines[#lines + 1] = text end
    Widget(linen):Fire("OnEnter")
    GameTooltip.AddLine = addLine
    assert(table.concat(lines, "\n"):find(L["POSTSCAN_LOCK_HINT"], 1, true), "the row's tooltip: right-click to lock")
    local widget = Widget(linen)
    widget:Click("RightButton")
    assert(PS.Focused() == other, "a right click does not pick the row")
    local menu = widget.popup
    assert(menu and menu:IsShown() and menu.buttons[1]:GetText() == L["POSTSCAN_LOCK"], "the right click: never sell this item")
    menu.buttons[1]:Click()
    assert(ns.Shelves.IsNever(2589) and ns.Shelves.Get(2589) == "never", "locked: the Sell tab's Never sell shelf")
    assert(Linen() == nil and #PS.Rows() == all - stacks, "its rows left the list")
    assert(PS.Focused() == other, "the row you were looking at is still the picked one")
    assert(ps.Status:GetText() == string.format(L["POSTSCAN_LOCKED_ITEM"], linen.name), "it says so: " .. tostring(ps.Status:GetText()))
    local locked = PS.Locked()
    assert(#locked == 1 and locked[1].itemID == 2589 and locked[1].count > 0 and locked[1].name == linen.name,
      "the locked items in the bags: linen")
    assert(ps.Locked:IsShown() and ps.Locked:GetText() == string.format(L["POSTSCAN_LOCKED"], 1), "the button: Locked: 1")
    -- A new scan does not bring it back.
    ps.RescanButton:Click()
    RunPending()
    assert(Linen() == nil and #PS.Rows() == all - stacks and ps.Locked:IsShown(), "scanned again: still out")
    -- From a list that has it: out too; from a list without it: not among its locked items.
    PS.SetSource("Bag mats")
    PS.Start()
    RunPending()
    assert(Linen() == nil and #PS.Locked() == 1, "from a list with linen: locked there too")
    assert(ns.Lists.Create("No linen") and ns.Lists.Add("No linen", 2770, 1))
    PS.SetSource("No linen")
    assert(#PS.Locked() == 0, "a list without linen has no locked item of its own")
    ns.Lists.Delete("No linen")
    PS.SetSource(nil)
    PS.Start()
    RunPending()
    -- A row being posted is never taken out.
    local busy = PS.Rows()[1]
    local savedStatus = busy.status
    busy.status = "posting"
    assert(PS.Lock(1) == false and not ns.Shelves.IsNever(busy.itemID) and PS.Rows()[1] == busy, "a row being posted stays")
    assert(ns.PostScanView.RowMenu({ data = busy, dataIndex = 1 }) == nil, "and has no menu")
    busy.status = savedStatus
    assert(PS.Lock(9999) == false and PS.Unlock(2770) == false, "no such row, an item that is not locked: nothing")
    -- Unlocked from the Locked button: back in the list, to be priced.
    ps.Locked:Click()
    local unlock = ps.Locked.popup
    assert(unlock and unlock.buttons[1]:GetText() == string.format(L["POSTSCAN_UNLOCK"], linen.name), "the Locked menu: unlock linen")
    unlock.buttons[1]:Click()
    assert(not ns.Shelves.IsNever(2589) and ns.Shelves.Get(2589) == nil, "unlocked")
    local back, _, backStacks = Linen()
    assert(back and backStacks == stacks and #PS.Rows() == all, "its rows are back")
    assert(ps.Status:GetText() == string.format(L["POSTSCAN_UNLOCKED_ITEM"], linen.name), "it says so")
    RunPending()
    assert(Linen().status ~= "missing" and not ps.Locked:IsShown() and #PS.Locked() == 0, "priced again, and nothing locked")
    PS.SetFocus(nil)
    ps.Status:SetText("")
  end
  -- Shift + left click on an item of ours while you type in the chat: its link goes into the message
  -- (25/11/2026, Jamil: "I cannot link an item of the auction house in the chat with shift + left
  -- click"). Every list row and every item button of the addon does it (UI/Widgets.lua, ChatLinkClick).
  do
    local W = ns.Widgets
    local realShift, realActive, realInsert, realModified = IsShiftKeyDown, ChatEdit_GetActiveWindow, ChatEdit_InsertLink, IsModifiedClick
    local shift, chatOpen, sent = false, false, {}
    IsShiftKeyDown = function() return shift end
    IsModifiedClick = nil
    ChatEdit_GetActiveWindow = function() return chatOpen and {} or nil end
    ChatEdit_InsertLink = function(link) sent[#sent + 1] = link return true end
    local target, widget
    for _, row in ipairs(ps.List.rows) do
      if row:IsShown() and row.data and row.data.itemID == 2589 then target, widget = row.data, row end
    end
    assert(widget, "the linen row")
    local link = ns.Compat.GetItemBasics(2589).link
    assert(type(link) == "string" and link:find("|Hitem:2589", 1, true) and W.LinkOf(widget) == link, "the row's item as a link")
    PS.SetFocus(nil)
    -- Shift held, the chat box open: the link goes in, and the row's own click (pick it) does not run.
    shift, chatOpen = true, true
    widget:Click()
    assert(#sent == 1 and sent[1] == link and PS.FocusIndex() == nil, "Shift+click with the chat open: linked, not picked")
    -- The right button is the row's menu, never a link.
    assert(W.ChatLinkClick(widget, "RightButton") == false and #sent == 1, "the right button: no link")
    -- No chat box open: the click is the row's own (some rows use Shift for something else).
    chatOpen = false
    widget:Click()
    assert(#sent == 1 and PS.FocusIndex() == widget.dataIndex, "no chat box open: the row's own click")
    PS.SetFocus(nil)
    -- No Shift: the row's own click, with the chat open or not.
    shift, chatOpen = false, true
    widget:Click()
    assert(#sent == 1 and PS.FocusIndex() == widget.dataIndex, "no Shift: the row's own click")
    PS.SetFocus(nil)
    -- The game's own "chat link" click setting wins over the Shift key when the game has it.
    shift = false
    IsModifiedClick = function(action) return action == "CHATLINK" end
    widget:Click()
    assert(#sent == 2 and sent[2] == link, "the game's CHATLINK click")
    IsModifiedClick = nil
    shift = true
    -- The chat did not take it (ChatEdit_InsertLink says no): the row's own click runs.
    ChatEdit_InsertLink = function() return false end
    widget:Click()
    assert(PS.FocusIndex() == widget.dataIndex, "the chat did not take the link: the row's own click")
    PS.SetFocus(nil)
    ChatEdit_InsertLink = function(l) sent[#sent + 1] = l return true end
    -- A listing's own link (an exact bonus), a saved bonus link, an item made by a recipe; a row with no item.
    local bonus = "|cff1eff00|Hitem:7000::::::1234:9|h[Sword of the Owl]|h|r"
    assert(W.LinkOf({ data = { itemID = 7000, link = bonus } }) == bonus, "a listing's link first")
    assert(W.LinkOf({ data = { output = 2589 } }) == link and W.LinkOf({ data = { itemKey = { itemID = 2589, itemSuffix = 0 } } }) == link,
      "the item a recipe makes; an item key")
    assert(W.LinkOf({ data = { name = "no item here" } }) == nil and W.LinkOf({ data = { link = "https://x" } }) == nil
      and W.LinkOf({}) == nil and W.LinkOf(nil) == nil, "a row without an item: no link")
    assert(W.ChatLinkClick({ data = { name = "no item here" } }, "LeftButton") == false, "and its click is its own")
    -- An item button (the bags of the Sell tab, the item cards): the same.
    local button = W.ItemButton(UIParent, 32)
    local clicked = 0
    button:SetScript("OnClick", function() clicked = clicked + 1 end)
    button:SetItem(2589, nil, 134400, 1, 5)
    local before = #sent
    button:Click()
    assert(#sent == before + 1 and sent[#sent] == link and clicked == 0, "an item button: linked")
    shift = false
    button:Click()
    assert(#sent == before + 1 and clicked == 1, "no Shift: the button's own click")
    local bare = W.ItemButton(UIParent, 32)
    bare:SetItem(2589, nil, 134400, 1, 1)
    shift = true
    bare:Click()
    assert(#sent == before + 2, "an item button with no click of its own links too")
    button:Hide()
    bare:Hide()
    IsShiftKeyDown, ChatEdit_GetActiveWindow, ChatEdit_InsertLink, IsModifiedClick = realShift, realActive, realInsert, realModified
  end
  -- The picker: My bags, then each list. A list queues only its items that are in the bags.
  ps.Source:Click()
  local menu = ps.Source.popup
  assert(menu and menu.buttons[1]:GetText() == L["POSTSCAN_SOURCE_BAGS"], "the menu starts with My bags")
  local picked
  for _, button in ipairs(menu.buttons) do
    if button:IsShown() and button:GetText() == "Bag mats" then picked = button end
  end
  assert(picked, "the lists are in the menu")
  picked:Click()
  RunPending()
  assert(PS.Source() == "Bag mats" and ps.Source:GetText():find("Bag mats", 1, true), "posting from the list")
  local rows = PS.Rows()
  assert(#rows == 1 and rows[1].itemID == 2589 and all > 1, "only the list's items: " .. #rows .. " of " .. all)
  local lr = rows[1]
  assert(lr.ruleFrom == nil, "no rule at all")
  -- The list's rules count for its items; the item's own rules win over them.
  ns.Lists.SetRule("Bag mats", "max", 2)
  assert(lr.qty == 2 and lr.ruleFrom == "Bag mats", "the list's rule: at most 2")
  assert(ns.Lists.Get("Bag mats").rules.max == 2, "saved on the list")
  assert(ns.PostScanView.LongReason(lr):find("Bag mats", 1, true), "the reason says which rule applied")
  PS.SetRule(lr.priceKey, "max", 5)
  assert(lr.qty == 5 and lr.ruleFrom == "item", "the item's rule wins")
  assert(ns.PostScanView.LongReason(lr):find(L["POSTSCAN_RULE_ITEM"], 1, true), "and the reason says so")
  PS.SetRule(lr.priceKey, "max", nil)
  assert(lr.qty == 2 and lr.ruleFrom == "Bag mats", "back to the list's rule")
  -- The list's rules change: a row you unticked stays unticked; a row with rules of its own keeps
  -- your tick (the list does not decide it).
  assert(rows[1] == lr)
  PS.SetChecked(1, false)
  ns.Lists.SetRule("Bag mats", "max", 3)
  assert(lr.qty == 3 and lr.userChecked == false and lr.checked == false, "unticked stays unticked")
  PS.SetRule(lr.priceKey, "max", 5)
  PS.SetChecked(1, true)
  ns.Lists.SetRule("Bag mats", "max", 2)
  assert(lr.ruleFrom == "item" and lr.userChecked == true and lr.checked == true, "its own rules: your tick stays")
  PS.SetRule(lr.priceKey, "max", nil)
  assert(lr.qty == 2 and lr.ruleFrom == "Bag mats" and lr.userChecked == nil, "the list's rule again")
  -- In two lists: the list you post from first, then the first list (by name) that has a rule.
  ns.Lists.SetRule("Bag ores", "max", 4)
  local rules, from = PS.RulesFor({ itemID = 2589, priceKey = lr.priceKey })
  assert(from == "Bag mats" and rules.max == 2, "posting from Bag mats: its rule")
  PS.SetSource(nil)
  rules, from = PS.RulesFor({ itemID = 2589, priceKey = lr.priceKey })
  assert(from == "Bag mats" and rules.max == 2, "from the bags: the first list by name with a rule")
  PS.SetSource("Bag ores")
  rules, from = PS.RulesFor({ itemID = 2589, priceKey = lr.priceKey })
  assert(from == "Bag ores" and rules.max == 4, "posting from Bag ores: its rule")
  ns.Lists.SetRule("Bag ores", "max", nil)
  assert(ns.Lists.Get("Bag ores").rules == nil, "no rules left: nothing saved on the list")
  rules, from = PS.RulesFor({ itemID = 2589, priceKey = lr.priceKey })
  assert(from == "Bag mats", "Bag ores has none: the next list with a rule")
  -- The panel edits the list's rules when you pick "The list".
  PS.SetSource("Bag mats")
  PS.Start()
  RunPending()
  PS.SetFocus(1)
  local p = ps.Panel
  assert(p.Scope:IsShown(), "posting from a list: item or list rules")
  p.Scope.segments[2]:Click()
  assert(p.Max:GetText() == "2", "the list's rules in the boxes")
  p.Max:SetText("3")
  p.Max:Fire("OnTextChanged", true)
  assert(ns.Lists.Get("Bag mats").rules.max == 3 and PS.GetRules(lr.priceKey).max == nil, "the box saved the list")
  p.Scope.segments[1]:Click()
  assert(p.Max:GetText() == "", "the item's own rules (none)")
  -- A rename keeps the rules and the source; a Companion copy keeps the rules; bad rules go.
  assert(ns.Lists.Rename("Bag mats", "Bag cloth"))
  assert(ns.Lists.Get("Bag cloth").rules.max == 3 and PS.Source() == "Bag cloth", "renamed: rules and source follow")
  ns.Lists.Get("Bag cloth").rules.floor = "abc"
  ns.Lists.Get("Bag cloth").rules.junk = 1
  PS.CleanRules()
  assert(ns.Lists.Get("Bag cloth").rules.floor == nil and ns.Lists.Get("Bag cloth").rules.junk == nil
    and ns.Lists.Get("Bag cloth").rules.max == 3, "bad list rules are dropped")
  -- A list deleted while it is the source: back to the bags.
  ns.Lists.Delete("Bag cloth")
  ns.Lists.Delete("Bag ores")
  PS.Start()
  RunPending()
  assert(PS.Source() == nil and #PS.Rows() == all, "the list is gone: My bags again")
  ps.BackButton:Click()
end)()

step("sell: post my bags, a preview that posts nothing and the result card")
;(function()
  local PS, L, F = ns.PostScan, ns.L, ns.Util.FormatMoney
  sellFrame.PostScanButton:Click()
  RunPending()
  local ps = sellFrame.PostScan
  assert(not PS.IsPreview() and not ps.Preview:GetChecked(), "posting, not a preview, by default")
  -- The preview: every price and reason, clearly marked; Enter and the button post nothing.
  ps.Preview:Click()
  assert(PS.IsPreview() and ps.Activity:IsShown() and ps.Activity.Text:GetText() == L["POSTSCAN_PREVIEW_CHIP"],
    "the preview says so")
  for _, row in ipairs(PS.Rows()) do
    assert(row.status ~= "pricing" and (row.status ~= "ready" or row.reason), "priced, with a reason: " .. row.name)
  end
  assert(not PS.Current() and not ps.PostButton:IsEnabled(), "nothing to post in a preview")
  local posts = #calls.post
  for _ = 1, 3 do
    sellFrame:Fire("OnKeyDown", "ENTER")
    RunPending()
  end
  assert(#calls.post == posts and not PS.PostNext(), "a preview never posts")
  assert(ps.Status:GetText():find(L["POSTSCAN_PREVIEW_ENTER"], 1, true), "Enter says it is a preview")
  local sum = PS.Summary()
  assert(sum.ready > 0 and sum.readyValue > 0 and sum.posted == 0 and sum.postedValue == 0, "what it would post")
  local card = ps.Panel.Summary
  assert(card:IsShown() and ps.Panel.Now:GetText() == L["POSTSCAN_PREVIEW_TITLE"], "the result card, as a preview")
  assert(card.Body:GetText():find(string.format(L["POSTSCAN_SUM_WOULD"], sum.ready, F(sum.readyValue)), 1, true),
    "it says what would post: " .. card.Body:GetText())
  -- A row clicked shows its rules; the card is back with nothing picked.
  PS.SetFocus(1)
  assert(not card:IsShown() and ps.Panel.Floor:IsShown(), "a row's rules")
  ps.List.rows[1]:Fire("OnClick")
  assert(card:IsShown(), "clicked again: the card")
  -- Back to posting: one marked row posts, one is skipped, the rest is left out.
  ps.Preview:Click()
  assert(not PS.IsPreview() and PS.Current(), "posting again")
  local rows = PS.Rows()
  local linen, other
  for i, row in ipairs(rows) do
    if row.itemID == 2589 and row.price then linen = i elseif not other then other = i end
  end
  assert(linen and other, "two rows")
  PS.SetAllChecked(false)
  PS.SetChecked(linen, true)
  PS.SetFocus(other)
  assert(PS.Skip() and rows[other].status == "skipped")
  PS.SetFocus(linen)
  sellFrame:Fire("OnKeyDown", "ENTER")
  RunPending()
  if #calls.post == posts then -- under the safety guard: a second press
    sellFrame:Fire("OnKeyDown", "ENTER")
    RunPending()
  end
  assert(#calls.post == posts + 1 and rows[linen].status == "posted", "one posted")
  -- Stop: the result card (the list stays; nothing posts until a new scan).
  ps.StopButton:Click()
  assert(ps:IsShown() and PS.IsStopped() and not PS.Current() and not ps.PostButton:IsEnabled(), "stopped")
  sum = PS.Summary()
  local value = rows[linen].price * calls.post[#calls.post].qty
  assert(sum.posted == 1 and sum.postedValue == value, "posted and its value: " .. tostring(sum.postedValue))
  assert(sum.ready == 0 and sum.skipped == #rows - 1 and sum.reasons.skipped == 1, "the others skipped, by reason")
  local text = card.Body:GetText()
  assert(card:IsShown() and ps.Panel.Now:GetText() == L["POSTSCAN_RESULT_TITLE"], "the result card")
  assert(text:find(string.format(L["POSTSCAN_SUM_POSTED"], 1, F(value)), 1, true)
    and text:find(L["POSTSCAN_S_SKIPPED"], 1, true), "posted, its value, and the reasons: " .. text)
  sellFrame:Fire("OnKeyDown", "ENTER")
  RunPending()
  assert(#calls.post == posts + 1, "stopped: Enter posts nothing")
  -- Stop again: back to the Sell page (as before).
  ps.StopButton:Click()
  assert(not ps:IsShown() and #PS.Rows() == 0, "and back")
end)()

step("repost: expired items open Post my bags")
inbox = { { subject = "Auction expired: Junk Fang", qty = 3, link = "|Hitem:8000::|h[Junk Fang]|h", daysLeft = 29 } }
FireGameEvent("MAIL_INBOX_UPDATE")
assert(#ns.Ledger.GetReposts() == 1 and ns.Ledger.GetReposts()[1].itemID == 8000)
sellFrame:Hide()
sellFrame:Show()
assert(sellFrame.RepostButton:IsShown(), "the repost button must show")
sellFrame.RepostButton:Click()
RunPending()
assert(sellFrame.PostScan:IsShown() and not sellFrame.RepostButton:IsShown(), "it opens Post my bags")
assert(#ns.Ledger.GetReposts() == 0, "the reminder is done")
do
  local found = false
  for _, row in ipairs(ns.PostScan.Rows()) do
    if row.itemID == 8000 then found = true end
  end
  assert(found, "what came back is in the list, ready to post")
end
sellFrame.PostScan.BackButton:Click()
assert(not sellFrame.PostScan:IsShown(), "Back: the Sell page")

---------------------------------------------------------------- inventory of every character
step("inventory: bags, bank, account bank, guild bank, alts")
assert(me.inventory.bags[2589] == 20, "bags counted")
local charBank, accountBank = ns.Bags.BankIDs()
assert(charBank[1] and accountBank[1], "this game's bank containers")
bags[charBank[1]] = { [1] = { itemID = 2589, stackCount = 80 } }
bags[accountBank[1]] = { [1] = { itemID = 2589, stackCount = 7 } }
FireGameEvent("BANKFRAME_OPENED")
assert(me.inventory.bank[2589] == 80, "bank tab counted")
FireGameEvent("BANKFRAME_CLOSED")
FireGameEvent("GUILDBANKFRAME_OPENED")
RunPending()
FireGameEvent("GUILDBANKFRAME_CLOSED")
AUCTIONDETONATOR_ACCOUNT.chars["Player-1-0002"].inventory = { bags = { [2589] = 46 } }
local counts = ns.Inventory.Counts(2589)
assert(counts.account == 7 and counts.guilds[1] and counts.guilds[1].count == 20, "account and guild banks")
local onSale = 0
for _, row in ipairs(counts.chars) do onSale = onSale + row.auction end
assert(onSale > 0, "what is on sale counts too")
assert(counts.total == 20 + 80 + 46 + 7 + 20 + onSale, "total over everything: " .. counts.total)
local tip2 = FakeTooltip()
tooltipCallback(tip2, { id = 2589 })
local text = table.concat(tip2.lines, "\n")
assert(text:find("Altinha", 1, true) and text:find("<Goblins SA>", 1, true), "the tooltip lists alts and the guild")
ns.Config.Set("trackGuildBank", false)
assert(#ns.Inventory.Counts(2589).guilds == 0, "guild bank can be turned off")
ns.Config.Set("trackGuildBank", true)
ns.Config.Set("tooltipPrices", false)
tip2 = FakeTooltip()
tooltipCallback(tip2, { id = 2589 })
assert(#tip2.lines > 0 and not table.concat(tip2.lines):find(ns.L["TT_VENDOR"], 1, true), "inventory lines alone")
ns.Config.Set("tooltipPrices", true)
-- What this character can craft with, and what the alts have apart (Inventory.Split).
do
  local mail = ns.Mailbox.Incoming(2589) or 0
  local mine, alts, guild, unseen = ns.Inventory.Split(2589, true)
  assert(mine == 20 + 80 + 7 + mail, "bags, bank, account bank and mailbox are mine: " .. mine)
  assert(alts[1] and alts[1].name == "Altinha" and alts[1].count == 46 and alts[1].bankSeen == false, "the alt apart")
  assert(guild == 20 and unseen >= 1, "the guild apart; an alt whose bank was never seen")
  local note = ns.Inventory.AltsNote(2589)
  assert(note:find("46", 1, true) and note:find("Altinha", 1, true), "alts: 46 (Altinha), got " .. note)
  assert(ns.Inventory.AltsNote(99999999) == "", "nobody has it: no note")
  -- The queue's shopping list shows the alts' units and takes them off only with the option (D1).
  local qlines = { { crafts = 1, reagents = { { 2589, 300 } } } }
  local function Cloth()
    local ah, vendor = ns.CraftQueue.ShoppingLines(qlines)
    return ah[1] or vendor[1]
  end
  local cloth = Cloth()
  assert(cloth.qty == 300 - mine and cloth.onAlts == 46 and cloth.altNames[1] == "Altinha", "alts shown, not taken off")
  ns.Config.Set("craftUseAlts", true)
  assert(Cloth().qty == 300 - mine - 46, "with the option, the alts' units count")
  ns.Config.Set("craftUseAlts", false)
  -- What another line of the queue makes is crafted, not bought: 100 cloth made by a line.
  local withMaker = { qlines[1], { crafts = 50, output = 2589, yield = 2, reagents = { { 2592, 1 } } } }
  local ah2, vendor2 = ns.CraftQueue.ShoppingLines(withMaker)
  local clothLine
  for _, line in ipairs(ah2) do if line.itemID == 2589 then clothLine = line end end
  for _, line in ipairs(vendor2) do if line.itemID == 2589 then clothLine = line end end
  assert(clothLine and clothLine.qty == 300 - mine - 100, "the cloth the queue makes is not bought")
end

step("inventory: the mailbox of every character counts in the tooltip, never twice for crafting")
;(function()
  local L = ns.L
  local alt = ns.Account.Get("Player-1-0002")
  local savedAltMail, savedMyMail, savedBought = alt.mail, me.mail, me.bought
  alt.mail, me.mail, me.bought = nil, nil, nil
  local before = ns.Inventory.Counts(2589).total
  local mineBefore = (ns.Inventory.Split(2589))
  -- What the mailbox read keeps: the COD letter is not yours until you pay (Data/Mailbox.lua).
  ns.Mailbox.Save({
    { daysLeft = 3, money = 0, cod = 500, items = { { itemID = 2589, count = 50 } } },
    { daysLeft = 3, money = 0, cod = 0, items = { { itemID = 2589, count = 3 } } },
  })
  alt.mail = { at = time(), count = 1, items = { [2589] = 12 } }
  local counts = ns.Inventory.Counts(2589)
  assert(counts.total == before + 3 + 12, "the mail of both characters, COD left out: " .. counts.total)
  local altRow
  for _, row in ipairs(counts.chars) do
    if row.record == alt then altRow = row end
  end
  assert(altRow and altRow.mail == 12 and altRow.total == altRow.bags + altRow.bank + altRow.auction + 12, "its own part")
  local tip = FakeTooltip()
  tooltipCallback(tip, { id = 2589 })
  local text = table.concat(tip.lines, "\n")
  assert(text:find(string.format(L["INV_MAIL"], 12), 1, true), "the alt's line says mail 12")
  assert(text:find(string.format(L["INV_MAIL"], 3), 1, true), "and mine says mail 3")
  -- Crafting: this character's mailbox once (Mailbox.Incoming), the alts' bags and bank as before.
  local mine, alts = ns.Inventory.Split(2589)
  assert(mine == mineBefore + 3, "the mail counted once for crafting: " .. mine .. " vs " .. mineBefore)
  for _, row in ipairs(alts) do
    if row.record == alt then assert(row.count == 46, "the alt's mail is not counted in Split") end
  end
  alt.mail, me.mail, me.bought = savedAltMail, savedMyMail, savedBought
end)()

step("inventory window: a character, a place, and one search over the whole account")
;(function()
  local L = ns.L
  local store = ns.Account.Store()
  local alt = ns.Account.Get("Player-1-0002")
  local savedAltMail, savedMyMail, savedBought = alt.mail, me.mail, me.bought
  me.mail = { at = time(), count = 1, items = { [2589] = 3 } }
  alt.mail = { at = time(), count = 1, items = { [2589] = 12, [2770] = 4 } }
  me.bought = nil
  -- Another region's character never shows; one of the other faction shows in its own group.
  store.chars["Player-9-0001"] = { name = "Faraway", class = "PRIEST", faction = me.faction, ruleset = me.ruleset,
    market = "XX:" .. me.ruleset .. ":" .. me.faction, inventory = { bags = { [2589] = 999 } } }
  local otherFaction = me.faction == "Horde" and "Alliance" or "Horde"
  store.chars["Player-1-0004"] = { name = "Otherside", class = "PALADIN", faction = otherFaction, ruleset = me.ruleset,
    inventory = { bags = { [2589] = 2 } } }
  local guard = ns.Bags and ns.Bags.CarriedIDs and C_Container.GetContainerNumSlots
  local reads = 0
  C_Container.GetContainerNumSlots = function(...) reads = reads + 1 return guard(...) end

  SlashCmdList["AUCTIONDETONATOR"]("inventory")
  local w = ns.InventoryWindow.GetFrame()
  assert(w and w:IsShown(), "/adeto inventory opens the window")
  assert(reads == 0, "it reads what was saved: never a bag")
  local names, headers = {}, 0
  for _, row in ipairs(w.Chars.data) do
    if row.header then headers = headers + 1 elseif row.record then names[row.record.name] = true end
  end
  assert(names.Tester and names.Altinha and names.Otherside and not names.Faraway, "this region's characters only")
  assert(headers == 2, "grouped by ruleset and faction: two groups")
  assert(w.selected == me, "it starts on the character you play")
  local function Row(itemID)
    for _, row in ipairs(w.List.data) do
      if row.itemID == itemID then return row end
    end
  end
  local function Place(value)
    for _, seg in ipairs(w.Places.segments) do
      if seg.value == value then seg:Click() return true end
    end
  end
  -- Bags, bank, account bank, mail, auctions.
  assert(w.Places:GetValue() == "bags" and Row(2589) and Row(2589).count == 20, "my bags: 20 linen")
  assert(Row(2589).value == ns.Worth.ItemValue(2589) * 20, "valued as the net worth values it")
  Place("bank")
  assert(Row(2589) and Row(2589).count == 80, "my bank: 80")
  assert(Place("account") == ns.Inventory.HasAccountBank(), "the account bank pill only where there is one")
  if ns.Inventory.HasAccountBank() then
    assert(Row(2589) and Row(2589).count == 7, "the account bank: 7")
  end
  Place("mail")
  assert(Row(2589) and Row(2589).count == 3 and #w.List.data == 1, "my mail: 3")
  -- A bound item is worth nothing.
  me.inventory.bagsBound = me.inventory.bagsBound or {}
  local savedBound = me.inventory.bagsBound[2589]
  me.inventory.bagsBound[2589] = 20
  Place("bags")
  assert(Row(2589).value == 0, "bound: worth 0")
  me.inventory.bagsBound[2589] = savedBound
  -- Another character: its mail and its auctions.
  for i, row in ipairs(w.Chars.data) do
    if row.record == alt then w.Chars.rows[i]:Fire("OnClick", "LeftButton") end
  end
  assert(w.selected == alt, "Altinha picked")
  Place("mail")
  assert(Row(2589).count == 12 and Row(2770).count == 4, "Altinha's mail")
  Place("auctions")
  assert(Row(2770) and Row(2770).count == 5 and not Row(2589), "Altinha's auctions (the ended one is out)")
  -- Nothing seen in a place: the empty state says why.
  Place("bank")
  assert(#w.List.data == 0 and w.Empty:IsShown(), "Altinha never opened her bank: the empty state")
  -- One search over the whole account: every place that has it.
  w.Search:SetText("linen")
  w.Search:Fire("OnTextChanged", true)
  local where, total = {}, 0
  for _, row in ipairs(w.List.data) do
    assert(row.itemID == 2589, "only linen")
    where[#where + 1] = row.where
    total = total + row.count
  end
  local joined = table.concat(where, "\n")
  assert(joined:find("Altinha", 1, true) and joined:find(L["INV_ACCOUNT_BANK"], 1, true)
    and joined:find("Otherside", 1, true) and not joined:find("Faraway", 1, true), "where each unit is: " .. joined)
  -- The tooltip's count of every place, without the guild bank and the other region's character.
  local counts = ns.Inventory.Counts(2589)
  local expected = counts.total - 999
  for _, guild in ipairs(counts.guilds) do expected = expected - guild.count end
  assert(total == expected, "every unit of the account: " .. total .. " vs " .. expected)
  assert(not w.Empty:IsShown(), "found: no empty state")
  w.Search:SetText("no such thing at all")
  w.Search:Fire("OnTextChanged", true)
  assert(#w.List.data == 0 and w.Empty:IsShown(), "nothing found: it says so")
  w.Search:SetText("")
  w.Search:Fire("OnTextChanged", true)
  assert(#w.List.data == 0 and w.Places:GetValue() == "bank", "an empty search: back to the place")
  -- Sorting by a column title.
  Place("bags")
  local qtyButton
  for _, child in ipairs({ w.Header:GetChildren() }) do
    if child.title and child.title:GetText() == string.upper(L["COL_QTY"]) then qtyButton = child end
  end
  assert(qtyButton, "the Qty title sorts")
  ns.Config.Set("sortBy", {})
  -- The menu of the minimap button has it; the Feature Toggle turns it off.
  SlashCmdList["AUCTIONDETONATOR"]("inventory")
  assert(not w:IsShown(), "/adeto inventory again closes it")
  ns.Features.Set("inventory", false)
  SlashCmdList["AUCTIONDETONATOR"]("inventory")
  assert(not w:IsShown() and ChatHas(string.format(L["FEAT_OFF"], L["INVWIN_TITLE"])), "off: the chat says so")
  ns.Features.Set("inventory", true)
  assert(L["HELP"]:find("inventory", 1, true), "the help lists it")
  -- Easy to find (13/11/2026): the first entry of the minimap menu, a bag on the top bar of the
  -- Auction Detonator window, and a key of the game's Key Bindings. All three follow the Feature Toggle.
  do
    local realMenu, shown = ns.Widgets.PopupMenu, nil
    ns.Widgets.PopupMenu = function(_, items) shown = items end
    local mini = ns.Chrome.GetMinimapButton()
    -- A right click opens the Gold Farm Tracker (17/11/2026); Shift + right click, the menu.
    local realShift = IsShiftKeyDown
    IsShiftKeyDown = function() return true end
    mini:Click("RightButton")
    IsShiftKeyDown = realShift
    assert(shown and shown[1].label == L["INVWIN_TITLE"], "the minimap menu: the inventory first")
    shown[1].onClick()
    assert(w:IsShown(), "the menu opens it")
    w:Hide()
    ns.Features.Set("inventory", false)
    shown = nil
    IsShiftKeyDown = function() return true end
    mini:Click("RightButton")
    IsShiftKeyDown = realShift
    for _, item in ipairs(shown) do assert(item.label ~= L["INVWIN_TITLE"], "off: not on the menu") end
    ns.Features.Set("inventory", true)
    ns.Widgets.PopupMenu = realMenu
    local shell = ns.Shell.GetFrame()
    if not shell then
      ns.Tabs.Show("sell")
      shell = ns.Shell.GetFrame()
    end
    -- The docked window (APEDO_WINDOW, plan B) has no top bar of ours.
    assert(shell or os.getenv("APEDO_WINDOW") == "1", "the Auction Detonator window is built")
    if shell then
      local bag = shell.Bag
      assert(bag and bag:IsShown() and bag.Icon and (bag:GetText() or "") == "", "the bag on the top bar: an icon")
      local _, anchor = bag:GetPoint(1)
      assert(anchor == shell.MoneyBox, "next to your gold")
      assert(bag.tipTitle == L["INVWIN_TITLE"] and bag.tipBody == L["INVWIN_BUTTON_TIP"], "with its tooltip")
      bag:Click()
      assert(w:IsShown(), "the bag opens it")
      bag:Click()
      assert(not w:IsShown(), "and closes it")
      ns.Features.Set("inventory", false)
      assert(not bag:IsShown(), "off: no bag")
      ns.Features.Set("inventory", true)
      assert(bag:IsShown(), "on: the bag again")
    end
    -- Bindings.xml: the game loads it from the addon's folder by itself, so no TOC lists it (a TOC
    -- line would load it as a frame file). Its key only calls our own toggle: nothing secure.
    local file = assert(io.open(root .. "/Bindings.xml", "rb"), "Bindings.xml in the addon's folder")
    local xml = file:read("*a")
    file:close()
    for _, toc in ipairs({ "AuctionDetonator", "AuctionDetonator_TBC", "AuctionDetonator_Vanilla" }) do
      local t = assert(io.open(root .. "/" .. toc .. ".toc", "rb"))
      assert(not t:read("*a"):lower():find("bindings.xml", 1, true), toc .. ".toc does not list Bindings.xml")
      t:close()
    end
    local name, header = xml:match('<Binding name="([%w_]+)" header="([%w_]+)"')
    assert(name == "AUCTIONDETONATOR_INVENTORY" and header == "AUCTIONDETONATOR", "one binding, under our header")
    assert(_G["BINDING_NAME_" .. name] == L["INVWIN_TITLE"] and _G["BINDING_HEADER_" .. header] == "Auction Detonator",
      "the names the Key Bindings screen shows")
    local body = xml:match("<Binding name=[^>]*>(.-)</Binding>")
    assert(body and not body:lower():find("secure", 1, true) and not body:lower():find("click", 1, true)
      and not body:find("/", 1, true), "only our toggle: " .. tostring(body))
    local run = assert(loadstring(body))
    run()
    assert(w:IsShown(), "the key opens it")
    run()
    assert(not w:IsShown(), "the key closes it")
  end

  C_Container.GetContainerNumSlots = guard
  store.chars["Player-9-0001"], store.chars["Player-1-0004"] = nil, nil
  alt.mail, me.mail, me.bought = savedAltMail, savedMyMail, savedBought
end)()

---------------------------------------------------------------- alerts tab
step("alerts tab: search, pick a market value, save")
ns.Tabs.Show("alerts")
local at = ns.AlertsTab.frame
assert(at:IsShown())
at.SearchBox:SetText("copper ore")
at.SearchBox:Fire("OnEnterPressed")
RunPending()
assert(at.Results.data[1] and at.Results.data[1].itemID == 2770, "Copper Ore first")
at.Results.rows[1]:Fire("OnClick")
local editor = at.Editor
assert(editor.Suggestions[1]:IsShown() and editor.Suggestions[3].price, "market values offered")
editor.Suggestions[3]:Click()
local chosen = editor.Price:GetCopper()
editor.Save:Click()
assert(ns.Alerts.Get(2770).price == chosen, "alert saved at the chosen value")
local alertCount = #at.Alerts.data
assert(alertCount >= 1)
assert(select(2, at.Alerts.rows[1].Status:GetPoint(1)) == at.Alerts.rows[1].Remove
  and select(3, at.Alerts.rows[1].Status:GetPoint(1)) == "LEFT", "the status chip ends where the x begins")
at.Alerts.rows[1].Remove:Click()
assert(#at.Alerts.data == alertCount - 1, "x removes the alert")

step("alerts: at or over a price, to sell at a good moment")
;(function()
  local A, L, F = ns.Alerts, ns.L, ns.Util.FormatMoney
  AUCTIONDETONATOR_LISTS.alertsOver = nil -- an old save: only "at or under" alerts
  assert(A.Get(2770, true) == nil and #A.List() >= 0, "an old save loads")
  local before = #A.List()
  assert(A.Set(2770, 100) and A.Set(2770, 400, true), "under 1s and over 4s for the same item")
  assert(A.Get(2770).price == 100 and A.Get(2770, true).price == 400 and #A.List() == before + 2, "both kept")
  -- The cheapest at 5s: the over alert tells you, in its own words; the under one stays quiet.
  local realLatest = ns.DB.GetLatest
  local now = time()
  ns.DB.GetLatest = function(id)
    if id == 2770 then return 500, now end
    return realLatest(id)
  end
  A.Check()
  local hit
  for _, e in ipairs(ns.Activity.Entries()) do
    if e.kind == "alert" and e.itemID == 2770 and e.key and e.key:find(tostring(now), 1, true) then hit = e end
  end
  assert(hit and hit.above and hit.target == 400, "the over alert fired")
  assert(ns.Activity.Describe(hit) == string.format(L["ACT_ALERT_OVER"], hit.item, F(500), F(400)),
    "its own wording: " .. ns.Activity.Describe(hit))
  assert(A.Get(2770).last == 0, "the under alert did not fire")
  -- Under the over target: it waits.
  ns.DB.GetLatest = function(id)
    if id == 2770 then return 300, now + 5 end
    return realLatest(id)
  end
  local last = A.Get(2770, true).last
  A.Check()
  assert(A.Get(2770, true).last == last, "under 4s: the over alert waits")
  -- The Alerts screen: the over row says ">=" and stands by the over side.
  ns.Tabs.Show("alerts")
  local at = ns.AlertsTab.frame
  local overRow
  for i, data in ipairs(at.Alerts.data) do
    if data.itemID == 2770 and data.above then overRow = i end
  end
  assert(overRow, "the over alert is listed")
  local text = at.Alerts.rows[overRow].Target:GetText()
  assert(text:find(">=", 1, true) or text:find("\226\137\165", 1, true), "at or over: " .. text)
  assert(ns.AlertsTab.StatusOf({ itemID = 2770, price = 400, now = 500, above = true }) ~= L["ALERT_ST_WATCHING"]
    and ns.AlertsTab.StatusOf({ itemID = 2770, price = 400, now = 300, above = true }) == L["ALERT_ST_WATCHING"],
    "the status follows the over side")
  -- The form: the row opens with "at or over" picked; a new one is made on that side.
  at.Alerts.rows[overRow]:Fire("OnClick")
  local e = at.Editor
  assert(e.Direction:GetValue() == "over" and e.Price:GetCopper() == 400, "the over alert in the form")
  ns.AlertsTab.Select(2840)
  e.Direction.segments[2]:Click()
  e.Price:SetCopper(5000)
  e.Save:Click()
  assert(A.Get(2840, true) and A.Get(2840, true).price == 5000, "saved at or over")
  -- The Gossip list says ">", and x removes only that side.
  ns.ActivityWindow.Expand()
  local gossip = ns.ActivityWindow.GetFrame()
  gossip.View.segments[2]:Click()
  local shown = false
  for i, data in ipairs(gossip.Alerts.data) do
    if data.itemID == 2840 and data.above then
      shown = gossip.Alerts.rows[i].Price:GetText():find(">", 1, true) ~= nil
    end
  end
  assert(shown, "the Gossip list says over")
  gossip.View.segments[1]:Click()
  A.Remove(2840, true)
  A.Remove(2770, true)
  assert(A.Get(2770) and not A.Get(2770, true), "x takes out one side only")
  A.Remove(2770)
  ns.DB.GetLatest = realLatest
end)()

---------------------------------------------------------------- goblin mail
step("goblin mail: alts, learning, routes, send to all")
local alt = AUCTIONDETONATOR_ACCOUNT.chars["Player-1-0002"]
alt.professions = { { name = "Tailoring", icon = "Interface\\Icons\\Trade_Tailoring", rank = 200, max = 300 } }
alt.finance.money = 123456
FireGameEvent("SKILL_LINES_CHANGED")
assert(me.professions and me.professions[1].name == "Tailoring" and #me.professions == 1, "only professions are kept")
FireGameEvent("MAIL_SHOW")
local mp = ns.MailPanel.GetFrame()
assert(mp:IsShown() and #mp.Alts.data == 1 and mp.Alts.data[1].record.name == "Altinha", "the alt is listed")
assert(mp.Alts.rows[1].Icons[1]:IsShown(), "profession icon shown")
assert(select(2, mp.Alts.rows[1].Send:GetPoint(1)) == mp.Alts.rows[1].More
  and select(2, mp.Alts.rows[1].Icons[1]:GetPoint(1)) == mp.Alts.rows[1].More,
  "the Send button and the icons never run under the ... button, however wide it grows")
mp.Alts.rows[1]:Fire("OnClick")
assert(SendMailNameEditBox:GetText() == "Altinha", "click writes to the alt")
-- You mail Linen Cloth by hand once: it is learned.
C_Container.PickupContainerItem(0, 6)
ClickSendMailItemButton(1)
SendMail("Altinha", "linen", "")
RunPending()
assert(ns.Routes.Get(2589) and ns.Routes.Get(2589).to == "Player-1-0002", "the route is learned")
-- A fixed route from the '...' editor.
mp.Alts.rows[1].More:Click()
assert(mp.Editor:IsShown())
mp.Editor.Box:SetText("Copper Bar")
mp.Editor.Add:Click()
assert(ns.Routes.Get(2840) and ns.Routes.Get(2840).explicit, "fixed route added")
assert(#mp.Editor.List.items == 2 and mp.Editor.List.items[1].explicit, "fixed routes first")
-- The bag in the editor: right-click an item adds it, right-click it in the list removes it.
do
  local e = mp.Editor
  local first = e.Bag.items[1]
  assert(first and e.Bag.cells[1]:IsShown(), "the bag shows your items")
  e.Bag.cells[1]:Fire("OnClick", "RightButton")
  assert(ns.Routes.Get(first.itemID) and ns.Routes.Get(first.itemID).explicit, "right-click in the bag adds")
  local inList
  for i, item in ipairs(e.List.items) do if item.itemID == first.itemID then inList = i end end
  assert(inList, "the item shows in the list")
  for _, item in ipairs(e.Bag.items) do assert(item.itemID ~= first.itemID, "and leaves the bag grid") end
  e.List.cells[inList]:Fire("OnClick", "RightButton")
  assert(not ns.Routes.Get(first.itemID), "right-click in the list removes")
  -- An item held on the cursor and dropped on the list goes in too.
  C_Container.PickupContainerItem(0, 6)
  local held = select(2, GetCursorInfo())
  e.List:Fire("OnReceiveDrag")
  assert(held and ns.Routes.Get(held) and ns.Routes.Get(held).explicit and not GetCursorInfo(), "drop on the list adds")
end
-- The alt is the enchanter: everything that can be disenchanted goes to it (bound items stay).
do
  local e = mp.Editor
  bags[0][9] = { itemID = 2845, stackCount = 1 } -- Copper Axe, a green weapon
  FireGameEvent("BAG_UPDATE_DELAYED")
  e.Disenchant:Click()
  assert(ns.Routes.Disenchanter() == mp.Alts.data[1].record.key, "the alt is the enchanter")
  local toAlt = false
  for _, line in ipairs(ns.Routes.PlanLines()) do
    if line.itemID == 2845 and line.to.key == mp.Alts.data[1].record.key then toAlt = true end
    assert(line.itemID ~= 2589 or line.to, "cloth keeps its own route")
  end
  assert(toAlt, "the Copper Axe goes to the enchanter")
  e.Disenchant:Click()
  assert(ns.Routes.Disenchanter() == nil, "and off again")
  bags[0][9] = nil
  FireGameEvent("BAG_UPDATE_DELAYED")
end
mp.Editor.Back:Click()
-- Suggestions: the linen in the bags waits for the alt.
assert(#mp.Suggestions.data == 1 and mp.Suggestions.data[1].itemID == 2589, "linen is ready to send")
mp.Suggestions.rows[1].Skip:Click()
assert(#ns.Routes.Plan() == 0, "skipped for this visit")
FireGameEvent("MAIL_SHOW")
assert(#ns.Routes.Plan() == 1, "back on the next visit")
-- Send to all, with the first letter blocked: the button turns into "send next".
local sentBefore = #sentMail
mailBlockNext = true
mp.SendAll:Click()
assert(#sentMail == sentBefore and mp.SendAll:IsEnabled(), "blocked: one click per letter now")
mp.SendAll:Click()
RunPending()
assert(#sentMail == sentBefore + 1 and sentMail[#sentMail].to == "Altinha", "the letter went to the alt")
assert(sentMail[#sentMail].items[1].itemID == 2589, "with the linen attached")
assert(SendMailNameEditBox:GetText() == "Altinha", "the letter shows the name")
-- WoW: Forever: name + surname, joined by the game's separator. A failed letter frees the button.
do
  Constants = { CharacterNameSeparatorConsts = { CHARACTERNAME_SURNAME_SEPARATOR = " " } }
  local alt = ns.Account.Get(mp.Alts.data[1].record.key)
  local name, known = ns.Account.MailName(alt)
  assert(name == "Altinha" and known == false, "surname unknown: the plain name, and a warning")
  alt.surname = "Duddle"
  assert(ns.Account.MailName(alt) == "Altinha Duddle", "the full name with the surname")
  FireGameEvent("MAIL_SHOW")
  local before = #sentMail
  mailFailNext = true
  mp.SendAll:Click()
  RunPending()
  assert(not ns.Mailer.IsBusy() and mp.SendAll:IsEnabled() or #ns.Routes.Plan() == 0, "a failed letter never blocks")
  assert(mp.Status:GetText():find("Altinha", 1, true) or #sentMail > before, "the status says who")
  alt.surname = nil
  Constants = nil
end
-- The alt's own "Send" button: every letter for that alt, no name to type.
do
  FireGameEvent("MAIL_SHOW")
  local before = #sentMail
  local row = mp.Alts.rows[1]
  if row.Send:IsShown() then
    row.Send:Click()
    RunPending()
    assert(#sentMail > before and sentMail[#sentMail].to == "Altinha", "the alt button sends its letters")
  end
end
assert(not ns.Mailer.IsBusy(), "done")
-- A character of another WoW account, added by hand: listed, written to, mailed, then removed.
do
  FireGameEvent("MAIL_SHOW")
  mp.AddChar:Click()
  assert(Asked() and Asked().Box:IsShown(), "+ Character asks for a name")
  AnswerYes("  Bankalt  ")
  assert(#mp.Alts.data == 2, "the added character is listed")
  local row, altRow
  for i, d in ipairs(mp.Alts.data) do
    if d.record.manual then row = mp.Alts.rows[i] else altRow = mp.Alts.rows[i] end
  end
  assert(row and row.data.record.name == "Bankalt" and row.Remove:IsShown(), "with its name and the x")
  assert(row.Gold:GetText():find(ns.L["MAIL_MANUAL_CHAR"], 1, true), "added by you, no gold")
  assert(altRow and not altRow.Remove:IsShown(), "an alt has no x")
  assert(mp.Status:GetText():find("Bankalt", 1, true), "the status says it is on the list")
  assert(select(2, ns.Account.AddContact("bankalt")) == "exists", "only once")
  assert(select(2, ns.Account.AddContact("Altinha")) == "mine", "never one of your own characters")
  assert(select(2, ns.Account.AddContact("   ")) == "empty", "a name is needed")
  assert(select(2, ns.Account.AddContact('Bad"name')) == "long", "no quotes in a name")
  for _, record in ipairs(ns.Account.All()) do assert(not record.manual, "Account.All has no added character") end
  row:Fire("OnClick")
  assert(SendMailNameEditBox:GetText() == "Bankalt", "a click writes its name")
  Constants = { CharacterNameSeparatorConsts = { CHARACTERNAME_SURNAME_SEPARATOR = " " } }
  local name, known = ns.Account.MailName(row.data.record)
  assert(name == "Bankalt" and known == true, "the name as you typed it, also in WoW: Forever")
  Constants = nil
  -- An item fixed to it: the plan mails it there.
  local key = row.data.record.key
  ns.Routes.SetExplicit(2589, key)
  local toIt = false
  for _, letter in ipairs(ns.Routes.Plan()) do
    if letter.to.key == key then toIt = true end
  end
  assert(toIt, "the linen goes to the added character")
  assert(ns.Routes.FindByName("bankalt") and ns.Routes.FindByName("bankalt").key == key, "found by name")
  -- Mailing it by hand teaches a route too.
  ns.Routes.Remove(2589)
  C_Container.PickupContainerItem(0, 6)
  ClickSendMailItemButton(1)
  SendMail("Bankalt", "linen", "")
  RunPending()
  assert(ns.Routes.Get(2589) and ns.Routes.Get(2589).to == key, "learned from a letter")
  -- The x takes it off the list, with its routes.
  row.Remove:Click()
  assert(Asked() and not Asked().Box:IsShown(), "the x asks first")
  AnswerYes()
  assert(#mp.Alts.data == 1 and not mp.Alts.data[1].record.manual, "off the list")
  assert(not ns.Routes.Get(2589), "its routes are forgotten")
  assert(#ns.Account.Contacts() == 0, "nothing kept")
  ns.Routes.Learn(2589, mp.Alts.data[1].record.key)
end
-- The gold limit: what this character has over its amount goes to the bank, in the last letter.
do
  SetSendMailMoney = SetSendMailMoney or function(c) fakeMail.sendMoney = c return c <= money end
  SetSendMailCOD = SetSendMailCOD or function(c) fakeMail.sendCOD = c end
  local L, R = ns.L, ns.Routes
  local savedMoney = money
  FireGameEvent("MAIL_SHOW")
  SetMoney(1000000)
  ns.MailPanel.Refresh()
  local altKey = mp.Alts.data[1].record.key
  local myKey = ns.Account.MyKey()
  local base, stacks = R.Plan(), 0
  for _, letter in ipairs(base) do
    assert(not letter.money, "no gold letter without a limit")
    stacks = stacks + #letter.stacks
  end
  assert(#base >= 1 and stacks >= 1, "the linen waits for the alt")
  assert(R.Bank() == nil and select(2, R.GoldKeep(myKey)) == false, "no bank and no limit at first")
  assert(not mp.GoldOn:GetChecked() and mp.Bank:GetText() == L["MAIL_GOLD_PICK_BANK"], "the panel says so")
  assert(ns.Util.PlainMoney(1234567) == "123g 45s 67c" and ns.Util.PlainMoney(10000) == "1g"
    and ns.Util.PlainMoney(0) == "0c", "money as plain text, for a subject")
  -- The tick with no bank: a note, and nothing goes.
  mp.GoldOn:Click()
  assert(select(2, R.GoldKeep(myKey)) == true and mp.Status:GetText() == L["MAIL_GOLD_NEED_BANK"], "pick the bank first")
  assert(#R.Plan() == #base, "no bank: no gold letter")
  -- The bank's menu: the character you play, the alt, no bank.
  mp.Bank:Click()
  local menu = mp.Bank.popup
  assert(menu and menu:IsShown() and menu.buttons[2]:GetText():find("Altinha", 1, true)
    and menu.buttons[3]:GetText() == L["MAIL_GOLD_NO_BANK"], "the menu lists you, the alt and no bank")
  menu.buttons[2]:Click()
  assert(R.Bank() and R.Bank().key == altKey, "the alt is the bank")
  assert(mp.Bank:GetText():find("Altinha", 1, true)
    and mp.Alts.rows[1].Name:GetText():find(L["MAIL_GOLD_BANK_TAG"], 1, true), "its name on the button, a tag on its row")
  -- Keep 40g: typed in the boxes, saved as you type.
  mp.GoldKeep.boxes[1]:SetText("40")
  mp.GoldKeep.boxes[1]:Fire("OnTextChanged", true)
  assert(R.GoldKeep(myKey) == 400000 and select(2, R.GoldKeep(myKey)) == true, "40g, on")
  local amount, on = R.GoldKeep("Player-9-9999")
  assert(amount == 400000 and on == false, "a new character starts with the last amount, off")
  -- The plan: the gold letter is the last one; the letters before it pay their postage first.
  local plan = R.Plan()
  local gold = plan[#plan]
  local expected = 1000000 - 400000 - stacks * 30 - 30
  assert(#plan == #base + 1 and gold.money == expected and gold.to.key == altKey and #gold.stacks == 0,
    "one more letter: the gold over the limit, less the postage")
  assert(ns.Mailer.Subject(gold) == string.format(L["MAIL_SUBJECT"], ns.Util.PlainMoney(expected)), "the amount in the subject")
  local lines = R.PlanLines(plan)
  assert(lines[1].money == expected and lines[1].itemID == nil and lines[2].itemID, "the gold is the first line")
  assert(mp.Suggestions.data[1].money == expected
    and mp.Suggestions.rows[1].Text:GetText():find(L["MAIL_GOLD_EXCESS"], 1, true), "and it shows in Ready to send")
  assert(mp.Alts.rows[1].Send:IsShown() and mp.Alts.rows[1].Waiting:GetText():find("+", 1, true), "the bank's row says gold waits")
  assert(mp.SendAll:GetText() == string.format(L["MAIL_SEND_ALL"], #plan), "the button counts the gold letter")
  -- "x" on the gold line: not this time. The next mailbox visit brings it back.
  mp.Suggestions.rows[1].Skip:Click()
  assert(#R.Plan() == #base, "skipped for this visit")
  FireGameEvent("MAIL_SHOW")
  assert(#R.Plan() == #base + 1, "back on the next visit")
  -- Send to all: the items first (the game takes their postage), then the gold, counted again.
  local watching = true
  ns.Events.On("MailerLetter", function(letter, status)
    if watching and status == "sent" and not letter.money then
      SetMoney(money - 30 * #letter.attached)
    end
  end)
  local before = #sentMail
  mp.SendAll:Click()
  RunPending()
  assert(#sentMail == before + #plan, "every letter went")
  for i = before + 1, #sentMail - 1 do
    assert(sentMail[i].money == 0 and next(sentMail[i].items), "gold never rides on a letter of items")
  end
  local last = sentMail[#sentMail]
  assert(last.to == "Altinha" and last.money == expected and next(last.items) == nil, "the gold letter: no item, the amount")
  assert(money - last.money - 30 == 400000, "the character ends with its limit")
  SetMoney(400000) -- the game took the gold and the postage
  ns.MailPanel.Refresh()
  assert(#R.Plan() == #base, "at the limit: nothing more to send")
  -- A letter that would cost more than it carries is not sent.
  R.Skip(2589) -- only the gold from here on
  SetMoney(400000 + 60)
  assert(#R.Plan() == 0, "30c over the limit after postage: not worth a letter")
  SetMoney(400000 + 61)
  assert(#R.Plan() == 1 and R.Plan()[1].money == 31, "31c: it goes")
  -- Only gold waits for the bank: its row has "Send gold". Blocked once: the next click sends.
  SetMoney(500000)
  ns.MailPanel.Refresh()
  local row = mp.Alts.rows[1]
  assert(row.Send:IsShown() and row.Send:GetText() == L["MAIL_GOLD_SEND_ALT"], "Send gold")
  before = #sentMail
  mailBlockNext = true
  row.Send:Click()
  assert(#sentMail == before and fakeMail.sendMoney == 0, "blocked: no gold stays on the game's letter")
  mp.SendAll:Click()
  RunPending()
  assert(#sentMail == before + 1 and sentMail[#sentMail].money == 500000 - 400000 - 30, "the next click sends it")
  -- A gold letter that fails leaves no gold on the game's letter.
  mailFailNext = true
  row.Send:Click()
  RunPending()
  assert(not ns.Mailer.IsBusy() and fakeMail.sendMoney == 0, "failed: the amount is cleared")
  -- The gold went down since the plan: the letter is skipped, never a wrong amount.
  local stale = R.Plan()
  assert(#stale == 1 and stale[1].money == 99970)
  SetMoney(400000)
  before = #sentMail
  ns.Mailer.Start(stale)
  RunPending()
  assert(#sentMail == before and stale[1].status == "skipped", "nothing over the limit any more: skipped")
  SetMoney(500000)
  -- The limit off: nothing goes. On again for the next checks.
  mp.GoldOn:Click()
  assert(select(2, R.GoldKeep(myKey)) == false and R.GoldKeep(myKey) == 400000 and #R.Plan() == 0, "off: the amount stays, no letter")
  mp.GoldOn:Click()
  assert(#R.Plan() == 1, "on again")
  -- The character you play is the bank: it keeps the gold, it has no limit.
  mp.Bank:Click()
  mp.Bank.popup.buttons[1]:Click()
  assert(R.Bank().key == myKey and #R.Plan() == 0, "you are the bank: nothing to send")
  assert(mp.GoldIsBank:IsShown() and not mp.GoldKeep:IsShown() and not mp.GoldOn:GetChecked(), "the panel says it")
  -- No bank again; a bank that left the list (a character you added and removed) is no bank.
  mp.Bank:Click()
  mp.Bank.popup.buttons[3]:Click()
  assert(R.Bank() == nil and mp.Bank:GetText() == L["MAIL_GOLD_PICK_BANK"] and mp.GoldKeep:IsShown(), "no bank")
  local contact = ns.Account.AddContact("Goldbank")
  R.SetBank(contact.key)
  assert(R.Bank() and R.Bank().key == contact.key and #R.Plan() == 1 and R.Plan()[1].to.name == "Goldbank",
    "a character you added can be the bank")
  ns.Account.RemoveContact(contact.key)
  assert(R.Bank() == nil and #R.Plan() == 0, "removed: no bank, no gold letter")
  -- As it was.
  watching = false
  AUCTIONDETONATOR_ACCOUNT.gold = nil
  SetMoney(savedMoney)
  FireGameEvent("MAIL_SHOW")
  ns.MailPanel.Refresh()
  assert(#R.Plan() == #base and not mp.GoldOn:GetChecked(), "the limit is gone")
end
ns.Config.Set("mailSuggestions", false)
ns.MailPanel.Refresh()
assert(mp.SuggestionsOff:IsShown(), "suggestions can be turned off")
ns.Config.Set("mailSuggestions", true)
FireGameEvent("MAIL_CLOSED")
assert(not mp:IsShown())
-- An alt's mail expires in 2 days: the Goblin Gossip warns once, the name in its class color.
do
  local altRecord = ns.Account.Get(mp.Alts.data[1].record.key)
  altRecord.class = "MAGE"
  altRecord.mail = { at = time(), soonest = time() + 2 * 86400 + 600, count = 3, gold = 0 }
  assert(ns.Mailbox.CheckExpiring() == 1, "one warning")
  local entries = ns.Activity.Entries()
  local text = ns.Activity.Describe(entries[#entries])
  assert(text:find("|cffff2020" .. ns.L["ACT_WARNING"] .. "|r", 1, true), "WARNING in red: " .. text)
  assert(text:find(string.format(ns.L["ACT_MAILEXPIRE"], "|cff3fc7ebAltinha|r", 2), 1, true),
    "the alt in its class color, 2 days: " .. text)
  assert(ns.Mailbox.CheckExpiring() == 0, "only once for the same letter")
  ns.Config.Set("mailExpireDays", 1)
  altRecord.mail = { at = time(), soonest = time() + 2 * 86400 + 900, count = 3, gold = 0 }
  assert(ns.Mailbox.CheckExpiring() == 0, "2 days left, warning set to 1 day: no warning")
  ns.Config.Set("mailExpireDays", 3)
  altRecord.mail = nil
end
-- The Goblin Inbox: every letter with its items, gold and days left; the gold adds up; Collect takes
-- them one after the other (never a COD letter); a filter collects only the sold ones.
do
  inbox = {
    { sender = "Horde Auction House", subject = "Auction successful: Copper Ore", invoice = "seller", item = "Copper Ore",
      buyout = 4000, count = 10, money = 3800, items = {}, daysLeft = 29 },
    { sender = "Horde Auction House", subject = "Auction expired: Linen Cloth", items = { { itemID = 2589, count = 20 } },
      daysLeft = 4 },
    { sender = "Altinha", subject = "loot", money = 500, items = { { itemID = 2770, count = 10 }, { itemID = 2592, count = 5 } },
      daysLeft = 0.5 },
    { sender = "Shady Seller", subject = "cheap ore", cod = 9000, items = { { itemID = 2770, count = 20 } }, daysLeft = 3 },
  }
  FireGameEvent("MAIL_SHOW")
  MailFrame:Show()
  RunPending()
  local ib = ns.InboxWindow.GetFrame()
  assert(ib and ib:IsShown(), "the Goblin Inbox opens with the mailbox")
  assert(mp:IsShown(), "the Goblin Mail panel stays a window of its own")
  assert(#ib.List.data == 4, "every letter, got " .. #ib.List.data)
  local letters = ns.Mailbox.Letters()
  assert(letters[1].kind == "sold" and letters[2].kind == "expired" and letters[3].kind == "other", "the kinds")
  assert(#letters[3].items == 2 and letters[4].cod == 9000, "items and COD")
  local saved = ns.Account.Me().mail
  assert(saved.items[2589] == 20 and saved.items[2770] == 10 and saved.items[2592] == 5,
    "the mail's items are kept for the Companion (not the COD letter's 20 ore)")
  assert(ib.Total:GetText():find(ns.Util.FormatMoney(4300), 1, true), "the gold adds up: " .. ib.Total:GetText())
  assert(ib.List.rows[3].Days:GetText():find("|cffff4040", 1, true), "under 1 day: red")
  assert(ib.List.rows[2].Days:GetText():find("|cffffd100", 1, true), "5 days or less: yellow")
  assert(ib.List.rows[1].Days:GetText():find("|cff40ff40", 1, true), "more: green")
  assert(ib.List.rows[4].Gold:GetText():find("|cffff4040", 1, true), "COD in red")
  -- Only the sold letters.
  ib.Filters.segments[2]:Click()
  assert(#ib.List.data == 1 and ib.Total:GetText():find(ns.Util.FormatMoney(3800), 1, true), "the sold filter")
  local before = money
  ib.Collect:Click()
  RunPending()
  assert(money == before + 3800 and #inbox == 3, "the sale is collected")
  -- All the rest: everything but the COD letter.
  ib.Filters.segments[1]:Click()
  ib.Collect:Click()
  RunPending()
  assert(#inbox == 1 and inbox[1].cod == 9000, "only the COD letter stays")
  assert(money == before + 3800 + 500, "the gold of every letter")
  assert(ChatHas((ns.L["INBOX_COLLECTED"]:match("^[^%%]+"))), "the total in the chat")
  -- Full bags: a letter with items waits.
  inbox[2] = { sender = "Altinha", subject = "more", items = { { itemID = 2589, count = 1 } } }
  fakeMail.freeSlots = 0
  ib.Collect:Click()
  RunPending()
  assert(#inbox == 2 and ib.Status:GetText():find(ns.L["INBOX_BAGS_FULL"], 1, true), "bags full: it stops")
  fakeMail.freeSlots = 10
  inbox = {}
  FireGameEvent("MAIL_CLOSED")
  assert(not ib:IsShown(), "closes with the mailbox")
end
-- Collect all waits while a mail command is still on its way (taking then is ignored by the game:
-- collecting stopped after 2 or 3 letters).
do
  inbox = {
    { sender = "A", subject = "one", money = 100, items = {} },
    { sender = "B", subject = "two", money = 200, items = {} },
    { sender = "C", subject = "three", money = 300, items = {} },
  }
  local pending = 2
  C_Mail = { IsCommandPending = function() pending = pending - 1 return pending >= 0 end }
  local before = money
  ns.MailCollect.Start()
  RunPending()
  C_Mail = nil
  assert(money == before + 600 and #inbox == 0, "every letter collected after the waits: " .. #inbox .. " left")
  inbox = {}
end
-- Like the game's Open All: one thing at a time, every letter. Two letters with the same unique item:
-- the second one is refused (MAIL_FAILED) and stays, everything else is taken (it stopped there).
do
  inbox = {}
  for i = 1, 12 do
    inbox[#inbox + 1] = { sender = "Alt" .. i, subject = "items " .. i, money = i * 10,
      items = { { itemID = 2589, count = 5 }, { itemID = 2770, count = 2 } } }
  end
  inbox[3].items[3] = { itemID = 19019, count = 1, unique = true }
  inbox[7].items = { { itemID = 19019, count = 1, unique = true }, { itemID = 2589, count = 1 }, { itemID = 2770, count = 1 } }
  inbox[13] = { sender = "Gold", subject = "only gold", money = 777, items = {} }
  inbox[14] = { sender = "Cod", subject = "costs gold", cod = 500, items = { { itemID = 2589, count = 1 } } }
  fakeMail.haveUnique = {}
  fakeMail.itemTakes = 0
  local pending = 0
  C_Mail = { IsCommandPending = function() pending = (pending + 1) % 3 return pending == 1 end }
  local before = money
  ns.MailCollect.Start()
  RunPending()
  C_Mail = nil
  assert(not ns.MailCollect.IsRunning(), "done")
  assert(#inbox == 2, "only the refused unique and the COD letter stay: " .. #inbox .. " left")
  local left = {}
  for _, m in ipairs(inbox) do left[m.subject] = m end
  assert(left["costs gold"] and left["items 7"] and #left["items 7"].items == 1 and left["items 7"].items[1].itemID == 19019,
    "the second unique stays in its letter, its other items were taken")
  assert(fakeMail.itemTakes == 10 * 2 + 3 + 2, "every other attachment taken: " .. fakeMail.itemTakes)
  local gold = 777
  for i = 1, 12 do gold = gold + i * 10 end
  assert(money == before + gold, "all the gold")
  inbox = {}
end
-- A server as slow as the real one: a take is answered late, the letter still shows for a while and
-- IsCommandPending can already say "done". A second take of the same thing gets the red error back
-- (15-mail/P06: "The item was not found." x3). Ours never asks twice; letters that look the same
-- are all taken in one go (they counted as the same take and were left for the next pass).
do
  local savedMoney, savedItem = TakeInboxMoney, TakeInboxItem
  local doubles, takes = 0, 0
  local showing -- the take on its way: the box does not change until it lands
  local function Land()
    local job = showing
    showing = nil
    if job then job() end
    FireGameEvent("MAIL_INBOX_UPDATE")
  end
  local function Slow(real, what)
    return function(i, slot)
      if showing then
        doubles = doubles + 1
        FireGameEvent("UI_ERROR_MESSAGE", 1, ERR_ITEM_NOT_FOUND)
        return
      end
      takes = takes + 1
      showing = function() real(i, slot) end
      local ticks = 0
      local function Wait()
        ticks = ticks + 1
        if ticks < 5 then defer(Wait) else Land() end
      end
      defer(Wait)
      return what
    end
  end
  TakeInboxMoney, TakeInboxItem = Slow(savedMoney, "money"), Slow(savedItem, "item")
  ERR_ITEM_NOT_FOUND = ERR_ITEM_NOT_FOUND or "The item was not found."
  inbox = {}
  for i = 1, 9 do
    inbox[i] = { sender = "Alliance Auction House", subject = "Auction won: Linen Cloth", daysLeft = 29,
      items = { { itemID = 2589, count = 20 } } }
  end
  ns.MailCollect.Start("other")
  RunPending()
  TakeInboxMoney, TakeInboxItem = savedMoney, savedItem
  assert(doubles == 0, "never a take on top of the last one: " .. doubles)
  assert(takes == 9 and #inbox == 0, "every look-alike letter, one take each: " .. takes .. " takes, " .. #inbox .. " left")
  inbox = {}
end
-- A MAIL_FAILED with no item named is the server's hiccup, not the item: the letters with that item
-- are still taken (they stayed in the box until the next collection).
do
  local savedItem = TakeInboxItem
  local hiccups = 1
  TakeInboxItem = function(i, slot)
    if hiccups > 0 then
      hiccups = hiccups - 1
      defer(function() FireGameEvent("MAIL_FAILED") end)
      return
    end
    savedItem(i, slot)
  end
  inbox = {
    { sender = "A", subject = "one", items = { { itemID = 2589, count = 1 } } },
    { sender = "B", subject = "two", items = { { itemID = 2589, count = 1 } } },
  }
  ns.MailCollect.Start("other")
  RunPending()
  TakeInboxItem = savedItem
  assert(#inbox == 0, "a hiccup leaves nothing behind: " .. #inbox .. " left")
end
-- The red errors a collection gets back stay off the screen while it runs, and only those: bags
-- full still shows. After it the game's error frame listens again, on every way out.
do
  local shown = {}
  local listens = true
  local errors = {
    IsEventRegistered = function() return listens end,
    UnregisterEvent = function() listens = false end,
    RegisterEvent = function() listens = true end,
    GetScript = function() return function(_, _, _, message) shown[#shown + 1] = message end end,
    AddMessage = function(_, message) shown[#shown + 1] = message end,
  }
  local savedErrors = UIErrorsFrame
  local savedNotFound, savedDatabase = ERR_ITEM_NOT_FOUND, ERR_MAIL_DATABASE_ERROR
  UIErrorsFrame = errors
  ERR_ITEM_NOT_FOUND, ERR_MAIL_DATABASE_ERROR = "The item was not found.", "Internal mail database error."
  local function Letter()
    return { { sender = "A", subject = "one", money = 100, items = {} } }
  end
  inbox = Letter()
  ns.MailCollect.Start("other")
  assert(not listens and ns.MailCollect.IsRunning(), "collecting: the frame gets the errors from us")
  FireGameEvent("UI_ERROR_MESSAGE", 1, ERR_ITEM_NOT_FOUND)
  FireGameEvent("UI_ERROR_MESSAGE", 1, ERR_MAIL_DATABASE_ERROR)
  assert(#shown == 0, "the harmless ones stay hidden")
  FireGameEvent("UI_ERROR_MESSAGE", 1, "Inventory is full.")
  assert(shown[1] == "Inventory is full.", "any other error still shows")
  RunPending()
  assert(not ns.MailCollect.IsRunning() and listens, "done: the frame listens again")
  FireGameEvent("UI_ERROR_MESSAGE", 1, ERR_ITEM_NOT_FOUND)
  assert(#shown == 1, "outside a collection we do not touch them")
  -- Stopped, and the mailbox closed in the middle.
  inbox = Letter()
  ns.MailCollect.Start("other")
  assert(not listens)
  ns.MailCollect.Stop()
  RunPending()
  assert(listens, "stopped: it listens again")
  inbox = Letter()
  ns.MailCollect.Start("other")
  FireGameEvent("MAIL_CLOSED")
  RunPending()
  assert(listens and not ns.MailCollect.IsRunning(), "closed: it listens again")
  -- Another addon had turned the errors off: they stay off, it is not ours to turn on.
  listens = false
  inbox = Letter()
  ns.MailCollect.Start("other")
  shown = {}
  FireGameEvent("UI_ERROR_MESSAGE", 1, "Inventory is full.")
  RunPending()
  assert(not listens and #shown == 0, "not ours: left alone")
  UIErrorsFrame = savedErrors
  ERR_ITEM_NOT_FOUND, ERR_MAIL_DATABASE_ERROR = savedNotFound, savedDatabase
  inbox = {}
end
-- The game's Open All: never pressed while a command is on its way (it takes at once), and our Stop
-- stops it too (it went on taking under "stopped").
do
  local savedGameButton = OpenAllMail
  local presses, stopped = 0, 0
  OpenAllMail = { enabled = true }
  function OpenAllMail:IsEnabled() return self.enabled end
  function OpenAllMail:StopOpening() stopped = stopped + 1 self.enabled = true end
  function OpenAllMail:Click()
    presses = presses + 1
    self.enabled = false
  end
  inbox = { { sender = "A", subject = "one", money = 100, items = {} } }
  local busy = true
  C_Mail = { IsCommandPending = function() return busy end }
  ns.MailCollect.Start()
  RunSome(3)
  assert(presses == 0, "a command on its way: not pressed yet")
  busy = false
  RunSome(3)
  assert(presses == 1, "the server answered: pressed")
  ns.MailCollect.Stop()
  assert(stopped == 1 and not ns.MailCollect.IsRunning(), "Stop stops the game's pass")
  RunPending()
  C_Mail = nil
  OpenAllMail = savedGameButton
  inbox = {}
end
-- The game's own Open All, pressed by our button: it takes a few letters and stops; ours presses it
-- again, quietly, until everything is taken. If it stalls, our own pass goes on.
do
  local function Letters(n)
    local list = {}
    for i = 1, n do
      list[i] = { sender = "Alt" .. i, subject = "gold " .. i, money = 100, items = { { itemID = 2589, count = 1 } } }
    end
    return list
  end
  inbox = Letters(12)
  local presses = 0
  local savedGameButton = OpenAllMail
  OpenAllMail = { enabled = true }
  function OpenAllMail:IsEnabled() return self.enabled end
  function OpenAllMail:Click()
    presses = presses + 1
    self.enabled = false
    local button = self
    local taken = 0
    local function Next()
      if taken < 5 and #inbox > 0 then
        taken = taken + 1
        AutoLootMailItem(1)
        defer(Next)
      else
        button.enabled = true -- the game's pass stops (as it does after a few letters)
      end
    end
    defer(Next)
  end
  local before = money
  ns.MailCollect.Start()
  RunPending()
  assert(#inbox == 0 and money == before + 1200, "everything taken: " .. #inbox .. " left")
  assert(presses == 3, "the game's button, pressed again quietly: " .. presses)
  assert(not ns.MailCollect.IsRunning(), "done")
  -- It stalls (its button never comes back): our own pass takes the rest.
  inbox = Letters(4)
  function OpenAllMail:Click() self.enabled = false end
  OpenAllMail.enabled = true
  ns.MailCollect.Start()
  RunPending()
  assert(#inbox == 0, "a stalled Open All: ours takes over: " .. #inbox .. " left")
  -- The game's pass ends with the last letter still on the list, already empty (the game takes it
  -- away a moment later): it was collected, and the message counts it. One letter: the singular.
  for _, n in ipairs({ 3, 1 }) do
    inbox = Letters(n)
    function OpenAllMail:Click()
      while #inbox > 1 do
        AutoLootMailItem(1)
      end
      money = money + inbox[1].money
      inbox[1].money, inbox[1].items = 0, {}
    end
    OpenAllMail.enabled = true
    ns.MailCollect.Start()
    RunPending()
    assert(not ns.MailCollect.IsRunning(), "done with the empty letter on the list")
    local said = string.format(ns.L[n == 1 and "INBOX_COLLECTED_ONE" or "INBOX_COLLECTED"], n, ns.Util.FormatMoney(n * 100))
    assert(ChatHas(said), "every letter counted: " .. said)
    inbox = {}
  end
  OpenAllMail = savedGameButton
  -- Our pass: the mailbox shows no letters for a moment while it updates; it does not stop there.
  inbox = Letters(6)
  local realNum = GetInboxNumItems
  local calls = 0
  GetInboxNumItems = function()
    calls = calls + 1
    if calls >= 8 and calls <= 10 then return 0 end
    return #inbox
  end
  ns.MailCollect.Start("other")
  RunPending()
  GetInboxNumItems = realNum
  assert(#inbox == 0, "a blink of an empty mailbox does not end it: " .. #inbox .. " left")
  -- More letters on the server than shown (the game shows 50 at a time): it asks for them and goes on.
  inbox = Letters(3)
  local waiting = Letters(3)
  local savedCheck = CheckInbox
  CheckInbox = function()
    for _, m in ipairs(waiting) do inbox[#inbox + 1] = m end
    waiting = {}
    defer(function() FireGameEvent("MAIL_INBOX_UPDATE") end)
  end
  GetInboxNumItems = function() return #inbox, #inbox + #waiting end
  before = money
  ns.MailCollect.Start()
  RunPending()
  GetInboxNumItems, CheckInbox = realNum, savedCheck
  assert(#inbox == 0 and money == before + 600, "the next letters from the server too: " .. #inbox .. " left")
  inbox = {}
end
-- Walk away from the mailbox: the game hides its mail window, and our panel closes with it.
FireGameEvent("MAIL_SHOW")
MailFrame:Show()
assert(mp:IsShown(), "open with the mailbox")
MailFrame:Hide()
assert(not mp:IsShown(), "closed when the mail window closes")

step("mail: open a letter; the Auction Detonator mail window (Inbox and Send)")
do
  local F = ns.Util.FormatMoney
  GetInboxText = GetInboxText or function(i) return inbox[i] and inbox[i].body or "" end
  SetSendMailMoney = SetSendMailMoney or function(c) fakeMail.sendMoney = c return c <= money end
  SetSendMailCOD = SetSendMailCOD or function(c) fakeMail.sendCOD = c end
  GetSendMailPrice = GetSendMailPrice or function() return 30 end
  inbox = {
    { sender = "Horde Auction House", subject = "Auction successful: Copper Ore", invoice = "seller", item = "Copper Ore",
      buyout = 4000, cut = 200, deposit = 60, count = 10, money = 3860, items = {}, daysLeft = 29 },
    { sender = "Horde Auction House", subject = "Auction won: Linen Cloth", invoice = "buyer", item = "Linen Cloth",
      buyout = 300, count = 20, items = { { itemID = 2589, count = 20 } }, daysLeft = 29 },
    { sender = "Altinha", subject = "herbs", body = "Here are the herbs you asked for.", money = 500, items = {},
      daysLeft = 10 },
  }
  ns.Config.Set("mailUI", false)
  FireGameEvent("MAIL_SHOW")
  MailFrame:Show()
  RunPending()
  -- The game's window: the Goblin Inbox next to it, and a click OPENS a letter (it took it before).
  local ib = ns.InboxWindow.GetFrame()
  assert(ib:IsShown() and ns.MailWindow.ourButton and ns.MailWindow.ourButton:IsShown(),
    "the game's window has the Auction Detonator UI button")
  ib.List.rows[1]:Click()
  assert(ib.Letter:IsShown() and not ib.Filters:IsShown() and #inbox == 3, "a click opens the letter, takes nothing")
  local cards = ib.Letter.Cards
  assert(cards[1].Value:GetText() == F(4000) and cards[2].Value:GetText() == F(200)
    and cards[3].Value:GetText() == F(3860), "sold for, the fee, what you receive")
  assert(ib.Letter.CardsNote:IsShown() and ib.Letter.CardsNote:GetText() == string.format(ns.L["LETTER_DEPOSIT_BACK"], F(60)),
    "the deposit back has its own line, whole")
  ib.Letter.Back:Click()
  assert(ib.Filters:IsShown() and not ib.Letter:IsShown(), "Back: the list")
  -- Auction Detonator UI: our window, the game's one invisible but open.
  -- Its scale is never changed (14/11/2026: at "no size" a UI addon measured its lines a thousand
  -- times too thick). It goes off the screen, and comes back where the game put it.
  local uiW, uiH = UIParent._w, UIParent._h
  UIParent:SetSize(1366, 768)
  MailFrame.GetLeft, MailFrame.GetTop = function() return 16 end, function() return 652 end
  MailFrame.IsClampedToScreen = function(self) return self._clamped == true end
  MailFrame.SetClampedToScreen = function(self, on) self._clamped = on end
  MailFrame:SetClampedToScreen(true)
  MailFrame:ClearAllPoints()
  MailFrame:SetPoint("TOPLEFT", UIParent, "TOPLEFT", 16, -116)
  MailFrame:SetScale(0.8)
  ns.MailWindow.ourButton:Click()
  local mw = ns.MailWindow.GetFrame()
  assert(mw and mw:IsShown() and MailFrame:GetAlpha() == 0 and not ib:IsShown(), "our mail window in place of the game's")
  do
    local _, _, _, x, y = MailFrame:GetPoint(1)
    assert(MailFrame:GetScale() == 0.8, "the game's mail window keeps its scale")
    assert(MailFrame:GetNumPoints() == 1 and x <= -10000 and y >= 10000, "it is off the screen")
    assert(not MailFrame:IsMouseEnabled() and MailFrame._clamped == false, "no clicks, and free to leave the screen")
    assert(ns.GameWindow.IsHidden(MailFrame), "out of sight")
  end
  assert(AUCTIONDETONATOR_CONFIG.mailUI == true, "the choice is kept")
  -- The game's form is invisible: its text box never keeps the keyboard (or a controller's buttons).
  SendMailNameEditBox:SetFocus()
  assert(not SendMailNameEditBox:HasFocus(), "the hidden To box lets the focus go at once")
  assert(#mw.Inbox.List.data == 3, "every letter")
  assert(mw.Inbox.List.rows[1].Sub:GetText():find(F(200), 1, true), "the list says sold for and the fee")
  mw.Inbox.List.rows[3]:Click()
  assert(mw.Inbox.Letter.Body:GetText():find("herbs", 1, true), "the letter's text")
  mw.Inbox.List.rows[2]:Click()
  assert(mw.Inbox.Letter.Cards[1].Value:GetText() == F(300), "you paid")
  assert(not mw.Inbox.Letter.CardsNote:IsShown(), "no deposit: no line")
  -- Collect from the open letter.
  mw.Inbox.List.rows[3]:Click()
  local before = money
  mw.Inbox.Letter.Collect:Click()
  RunPending()
  assert(money == before + 500 and #inbox == 2, "Collect takes the open letter")
  assert(mw.Inbox.Letter.letter == nil, "the letter is gone from the view")
  -- Shift+click takes a letter without opening it, as in the game's mailbox.
  local savedShift = IsShiftKeyDown
  IsShiftKeyDown = function() return true end
  before = money
  mw.Inbox.List.rows[1]:Click()
  RunPending()
  IsShiftKeyDown = savedShift
  assert(money == before + 3860 and #inbox == 1 and mw.Inbox.Letter.letter == nil, "Shift+click takes it")
  -- Send: a name, a subject, the text, gold.
  mw.Views.segments[2]:Click()
  assert(mw.Send:IsShown() and not mw.Inbox:IsShown(), "the Send form")
  local send = mw.Send
  send.To:SetText("Altinha")
  send.Subject:SetText("ore")
  send.Body:SetText("for the craft")
  send.Money:SetCopper(150)
  local sent = #sentMail
  send.SendButton:Click()
  RunPending()
  assert(#sentMail == sent + 1 and sentMail[#sentMail].to == "Altinha" and fakeMail.sendMoney == 150, "sent, with gold")
  assert(send.Subject:GetText() == "" and send.Status:GetText():find("Altinha", 1, true), "a clean form, and it says sent")
  send.To:SetText("")
  send.SendButton:Click()
  assert(#sentMail == sent + 1 and send.Status:GetText() == ns.L["MAILWIN_NEED_TO"], "no name: who gets it?")
  -- One letter at a time: a second press while it goes out sends nothing.
  send.To:SetText("Altinha")
  send.Subject:SetText("twice")
  send.SendButton:Click()
  send.SendButton:Click()
  RunPending()
  assert(#sentMail == sent + 2, "a double press sends one letter")
  -- COD with no item: the game would refuse it; we say why first.
  send.To:SetText("Altinha")
  send.Subject:SetText("cod")
  send.Money:SetCopper(100)
  send.COD:SetChecked(true)
  send.SendButton:Click()
  RunPending()
  assert(#sentMail == sent + 2 and send.Status:GetText():find(ns.L["MAILWIN_COD_NEEDS_ITEM"], 1, true), "COD needs an item")
  send.COD:SetChecked(false)
  send.Money:SetCopper(0)
  assert(send.SendAll:GetText():find("%d"), "Send to all alts says how many letters")
  -- Many alts went out of the window as buttons: now one list button with an arrow, the names in
  -- their class color, and the last one picked and sent to comes back (09/11/2026).
  assert(send.AltsButton:IsShown() and send.AltsButton.Arrow and not send.AltsHint:IsShown(), "the alts: one list button")
  send.To:SetText("")
  local choices = ns.MailWindow.AltChoices()
  assert(send.AltsButton:GetText() == string.format(ns.L["MAILWIN_PICK_ALT"], #choices), "the button says how many")
  local menu = ns.MailWindow.PickAlt()
  assert(#choices >= 1 and menu and menu.buttons[1]:IsShown() and menu.buttons[1]:GetText() == choices[1].label,
    "the list opens, names in the class color")
  assert(choices[1].label:find("^|c"), "the class color")
  menu.buttons[1]:Click()
  assert(send.To:GetText() == choices[1].name and send.AltsButton:GetText() == choices[1].label,
    "a pick writes the name; the button shows it in its color")
  send.Subject:SetText("picked")
  send.SendButton:Click()
  RunPending()
  assert(ns.MailWindow.LastPicked() == choices[1].name, "picked and sent: kept")
  send.To:SetText("")
  ns.MailWindow.ShowView("inbox")
  assert(sendMailShowing == false, "Inbox: a right-click on a bag item is not for a letter")
  ns.MailWindow.ShowView("send")
  assert(sendMailShowing == true, "Send: the game knows a letter is being written (bag items go into it)")
  assert(send.To:GetText() == choices[1].name, "the next letter starts with the last one")
  send.To:SetText("Someone Else")
  send.To:Fire("OnTextChanged") -- the game fires it on SetText too
  assert(send.AltsButton:GetText() == string.format(ns.L["MAILWIN_PICK_ALT"], #choices), "a typed name: the count again")
  send.To:SetText("")
  -- The Goblin Mail tab: alts, letters and routes inside our window (no window of its own), and each
  -- letter filled and sent in front of you.
  mw.Views.segments[3]:Click()
  local gob = mw.Goblin
  assert(gob:IsShown() and not mw.Send:IsShown() and not mw.Inbox:IsShown(), "the Goblin Mail tab")
  assert(ns.MailPanel.GetContent():GetParent() == gob.Host and not mp:IsShown(), "inside our window")
  assert(#mp.Alts.data >= 1 and mp.Alts.data[1].record.name == "Altinha", "the alts are listed in it")
  local plan = ns.Routes.Plan()
  assert(#plan >= 1, "a letter waits for the alt")
  assert(#plan > 1 or mp.SendAll:GetText() == string.format(ns.L["MAIL_SEND_ALL_ONE"], 1), "one letter: the singular")
  assert(gob.Card.Status:GetNumPoints() == 2 and gob.Card.Status:GetPoint(2) == "RIGHT",
    "the card's status has both edges: a long text wraps inside the card")
  local mailsBefore = #sentMail
  mp.SendAll:Click()
  assert(gob.Card.To:GetText():find("Altinha", 1, true), "the letter shows who it goes to")
  assert(gob.Card.Status:GetText():find(ns.L["GOBLIN_SENDING"], 1, true), "and that it is going out")
  assert(gob.Card.Items[1]:IsShown(), "with the items in it")
  RunPending()
  assert(#sentMail == mailsBefore + #plan, "every letter went")
  assert(gob.Card.Status:GetText():find(ns.L["GOBLIN_SENT"], 1, true), "the letter says sent")
  assert(#gob.Run.data == #plan and gob.Run.data[1].status == "sent", "this run: each letter with how it went")
  assert(gob.Card.Hint:GetText():find(string.format(ns.L[#plan == 1 and "GOBLIN_ALL_SENT_ONE" or "GOBLIN_ALL_SENT"],
    #plan, #plan), 1, true), "all sent")
  -- A run that stops (the mailbox closes) never stays on "Sending...".
  ns.Mailer.Start(ns.Routes.Plan())
  ns.Mailer.Stop()
  assert(ns.Mailer.Run()[1].status == "stopped", "a stopped letter says so")
  RunPending()
  ns.MailWindow.RefreshGoblin()
  assert(gob.Run.data[1].status == "stopped" and gob.Card.Status:GetText():find(ns.L["GOBLIN_STOPPED"], 1, true)
    or gob.Card.Status:GetText():find(ns.L["GOBLIN_NO_LETTER"], 1, true), "no letter stuck on Sending")
  -- "Alts and routes" on the Send form opens this tab.
  mw.Views.segments[2]:Click()
  send.Routes:Click()
  assert(gob:IsShown(), "Alts and routes: the Goblin Mail tab")
  mw.Views.segments[2]:Click()
  -- WoW UI: the game's window again, with the Goblin Inbox (and the Goblin Mail back in its own window).
  mw.WowUI:Click()
  assert(not mw:IsShown() and MailFrame:GetAlpha() == 1 and ib:IsShown(), "back to the game's window")
  do
    local point, _, _, x, y = MailFrame:GetPoint(1)
    assert(MailFrame:GetScale() == 0.8 and MailFrame:IsMouseEnabled() and MailFrame._clamped == true,
      "the game's mail window as it was: its scale, its clicks, kept on the screen")
    assert(MailFrame:GetNumPoints() == 1 and point == "TOPLEFT" and x == 16 and y == -116, "and where the game put it")
    MailFrame:SetScale(1)
    MailFrame.GetLeft, MailFrame.GetTop, MailFrame.IsClampedToScreen, MailFrame.SetClampedToScreen = nil, nil, nil, nil
    UIParent._w, UIParent._h = uiW, uiH
  end
  assert(ns.MailPanel.GetContent():GetParent() == mp and mp:IsShown(), "the Goblin Mail docked again")
  assert(AUCTIONDETONATOR_CONFIG.mailUI == false)
  -- The next mailbox with ours on: straight to our window; walking away closes it.
  ns.Config.Set("mailUI", true)
  FireGameEvent("MAIL_CLOSED")
  MailFrame:Hide()
  FireGameEvent("MAIL_SHOW")
  MailFrame:Show()
  assert(MailFrame:GetAlpha() == 0, "the game's window never shows, not even for a moment")
  RunPending()
  assert(mw:IsShown() and not ib:IsShown() and not mp:IsShown(), "ours at once, no Goblin Inbox")
  -- The game's own letter reader stays hidden while ours is open.
  OpenMailFrame = OpenMailFrame or CreateFrame("Frame", "OpenMailFrame")
  ns.MailWindow.HookGameWindows()
  OpenMailFrame:Hide()
  OpenMailFrame:Show()
  -- Out of sight, never hidden by us: hiding a game window from our code closes the bags inside
  -- our code (the next item used from them was blocked, 10/11/2026).
  assert(OpenMailFrame:IsShown() and OpenMailFrame:GetAlpha() == 0 and not OpenMailFrame:IsMouseEnabled(),
    "no game letter reader over ours: out of sight, no clicks")
  FireGameEvent("MAIL_CLOSED")
  MailFrame:Hide()
  assert(OpenMailFrame:GetAlpha() == 1 and OpenMailFrame:IsMouseEnabled(), "its look comes back when ours leaves")
  -- The game shows its window a moment after MAIL_SHOW: ours still takes its place.
  FireGameEvent("MAIL_SHOW")
  RunPending()
  assert(not mw:IsShown(), "no mailbox yet")
  MailFrame:Show()
  assert(MailFrame:GetAlpha() == 0, "hidden the moment it shows")
  RunPending()
  assert(mw:IsShown(), "ours, even when the game's window comes late")
  FireGameEvent("MAIL_CLOSED")
  MailFrame:Hide()
  assert(not mw:IsShown() and MailFrame:GetAlpha() == 1, "closed with the mailbox, the game's window as it was")
  ns.Config.Set("mailUI", false)
  -- An old list: the letter at that place is another one now (a COD one). Nothing is taken.
  FireGameEvent("MAIL_INBOX_UPDATE")
  inbox = {
    { sender = "Altinha", subject = "a", money = 100, items = {}, daysLeft = 5 },
    { sender = "COD Guy", subject = "pay me", cod = 500, items = { { itemID = 2589, count = 1 } }, daysLeft = 5 },
  }
  local stale = { index = 2, sender = "Altinha", subject = "a", money = 100, cod = 0, items = {} }
  local took, why = ns.MailCollect.Take(stale)
  assert(not took and why == "moved" and #inbox == 2, "a letter that moved is never taken by its old place")
  -- The open letter is found again, even when its time left went down a little.
  ns.Mailbox.Refresh()
  local found = ns.InboxWindow.FindLetter({ index = 2, sender = "Altinha", subject = "a", money = 100, cod = 0,
    items = {}, daysLeft = 5.04 })
  assert(found and found.index == 1, "the same letter, one place up")
  -- A click on one item of a letter takes only that item; the rest stays in the mailbox (13/11/2026:
  -- before, only Collect, the whole letter).
  ;(function()
    local savedTime = GetTime
    local t = 1000
    GetTime = function() return t end
    inbox = { { sender = "Altinha", subject = "mats", items = { { itemID = 2589, count = 20 },
      { itemID = 2592, count = 5 }, { itemID = 2770, count = 3 } }, daysLeft = 5 } }
    ns.Mailbox.Refresh()
    local letter = ns.Mailbox.Letters()[1]
    assert(letter and #letter.items == 3, "a letter with three items")
    local status
    local view = ns.LetterView.Create(UIParent, {
      onTakeItem = function(l, item)
        ns.InboxWindow.TakeItem(l, item, function(text) status = text end)
      end,
    })
    view:SetLetter(letter)
    assert(view.Items[2].item and view.Items[2].item.itemID == 2592, "the second icon is the Wool Cloth")
    local takes = fakeMail.itemTakes
    view.Items[2]:Click("RightButton")
    assert(fakeMail.itemTakes == takes, "a right click takes nothing")
    view.Items[2]:Click("LeftButton")
    assert(fakeMail.itemTakes == takes + 1 and #inbox == 1 and #inbox[1].items == 2, "only that item, the letter stays")
    assert(inbox[1].items[1].itemID == 2589 and inbox[1].items[2].itemID == 2770, "the other two are still in it")
    assert(status == string.format(L["INBOX_TOOK_ITEM"], "Wool Cloth x5"), "it says what came: " .. tostring(status))
    -- Right after a take the mailbox moves: no second take until it answers; then the next click works.
    local _, wait = ns.MailCollect.TakeItem(letter, { slot = 1, itemID = 2589, count = 20 })
    assert(wait == "wait", "a second take waits for the mailbox: " .. tostring(wait))
    RunPending()
    ns.Mailbox.Refresh()
    letter = ns.Mailbox.Letters()[1]
    view:SetLetter(letter)
    t = t + ns.MailCollect.WAIT + 1
    -- An item that is not in its slot any more (an old letter) is never taken.
    local old = { slot = 1, itemID = 2592, count = 5 }
    local took, why = ns.MailCollect.TakeItem(letter, old)
    assert(not took and why == "gone", "an item not in its slot is not taken: " .. tostring(why))
    -- No room in the bags: nothing.
    local free = fakeMail.freeSlots
    fakeMail.freeSlots = 0
    took, why = ns.MailCollect.TakeItem(letter, letter.items[1])
    assert(not took and why == "full", "bags full: nothing taken")
    fakeMail.freeSlots = free
    -- A COD letter: never by a click (pay it in the game's mailbox).
    inbox = { { sender = "COD Guy", subject = "pay me", cod = 500, items = { { itemID = 2589, count = 1 } }, daysLeft = 5 } }
    ns.Mailbox.Refresh()
    took, why = ns.MailCollect.TakeItem(ns.Mailbox.Letters()[1], ns.Mailbox.Letters()[1].items[1])
    assert(not took and why == "cod" and #inbox[1].items == 1, "a COD item is never taken by a click")
    GetTime = savedTime
    view:Hide()
  end)()
  inbox = {}
end

---------------------------------------------------------------- manual, minimap, addon menu
step("manual: opens on the first run and walks every chapter")
local mf = ns.Manual.GetFrame()
assert(mf and mf:IsShown(), "the manual opens by itself the first time")
assert(mf.Heading:GetText() == L["MANUAL_START_TITLE"])
for _ = 2, #ns.Manual.CHAPTERS do
  mf.Next:Click()
end
assert(mf.Heading:GetText() == L["MANUAL_FEATURES_TITLE"])
mf.Next:Click()
assert(not mf:IsShown() and AUCTIONDETONATOR_CONFIG.manualVersionSeen == ns.Manual.VERSION)
assert(ns.Manual.FirstNewChapter() == nil and AUCTIONDETONATOR_CONFIG.firstRunDone == true)
-- Every chapter opens with its own pictures, and only those are loaded.
for index, chapter in ipairs(ns.Manual.CHAPTERS) do
  ns.Manual.Show(index)
  assert(mf.Heading:GetText() == L["MANUAL_" .. chapter.id .. "_TITLE"], "chapter " .. chapter.id)
  assert(not mf.What:GetText():find("{", 1, true), "markup left in " .. chapter.id)
  local wanted = {}
  for _, name in ipairs(chapter.right or {}) do wanted[name] = true end
  for _, name in ipairs(chapter.below or {}) do wanted[name] = true end
  for _, pic in ipairs(mf.Pictures) do
    if pic:IsShown() then
      assert(wanted[pic.name], pic.name .. " does not belong to " .. chapter.id)
      wanted[pic.name] = nil
    else
      assert(pic.name == nil, "a hidden picture let its file go")
    end
  end
  assert(next(wanted) == nil, "a picture of " .. chapter.id .. " did not show")
  for i = 1, chapter.steps or 0 do
    local text = mf.Steps[i].Text:GetText()
    assert(text and not text:find("[{}]"), "markup left in step " .. i .. " of " .. chapter.id)
  end
end
-- How to use this screen opens the chapter of the screen and page you are on.
do
  local function opens(screen, id)
    ns.Manual.ShowFor(screen)
    assert(mf:IsShown() and mf.Heading:GetText() == L["MANUAL_" .. id .. "_TITLE"], tostring(screen) .. " opens " .. id)
  end
  opens("sniper", "SNIPER")
  opens("alerts", "ALERTS")
  opens("auctions", "AUCTIONS")
  opens("opps", "OPPS")
  local realView, realMode = ns.BuyHub.View, ns.ProfessionsTab.GetMode
  for view, id in pairs({ offers = "SNIPER", search = "SEARCH", lists = "LISTS", bids = "BIDS" }) do
    ns.BuyHub.View = function() return view end
    opens("buy", id)
  end
  ns.BuyHub.View = realView
  for mode, id in pairs({ level = "LEVEL", profit = "PROFIT", cooldowns = "COOLDOWNS", recipes = "RECIPES" }) do
    ns.ProfessionsTab.GetMode = function() return mode end
    opens("professions", id)
  end
  ns.ProfessionsTab.GetMode = realMode
  local sellFrame = ns.SellTab.frame
  ns.SellTab.frame = { PostScan = { IsShown = function() return true end }, Recycle = { IsShown = function() return false end } }
  opens("sell", "BAGS")
  ns.SellTab.frame = { PostScan = { IsShown = function() return false end }, Recycle = { IsShown = function() return true end } }
  opens("sell", "AUCTIONS")
  ns.SellTab.frame = { PostScan = { IsShown = function() return false end }, Recycle = { IsShown = function() return false end } }
  opens("sell", "SELL")
  ns.SellTab.frame = sellFrame
  ns.Manual.ShowFor(nil)
  assert(mf:IsShown(), "no screen: the manual still opens")
end
mf:Hide()
-- The pictures: real game textures, each used by a chapter, within the limits.
do
  local used, count, total = {}, 0, 0
  for _, chapter in ipairs(ns.Manual.CHAPTERS) do
    local widest = 0
    for _, name in ipairs(chapter.right or {}) do
      assert(ns.Manual.PICTURES[name], "no picture " .. name)
      used[name] = true
      widest = math.max(widest, ns.Manual.PICTURES[name].dw + 2)
    end
    local column = ns.Manual.CONTENT_WIDTH - (widest > 0 and (widest + 16) or 0)
    for _, name in ipairs(chapter.below or {}) do
      assert(ns.Manual.PICTURES[name], "no picture " .. name)
      used[name] = true
      assert(ns.Manual.PICTURES[name].dw + 2 <= column, name .. " does not fit its column in " .. chapter.id)
    end
  end
  local function powerOfTwo(n) return n > 0 and math.floor(math.log(n) / math.log(2) + 0.5) == math.log(n) / math.log(2) end
  for name, info in pairs(ns.Manual.PICTURES) do
    assert(used[name], name .. " is not in any chapter")
    count = count + 1
    assert(ns.Manual.PICTURE_PATH == "Interface\\AddOns\\AuctionDetonator\\Media\\Manual\\")
    local file = assert(io.open(root .. "/Media/Manual/" .. name .. ".tga", "rb"), name .. ".tga is missing")
    local data = file:read("*a")
    file:close()
    total = total + #data
    local b = { data:byte(1, 18) }
    assert(b[3] == 2, name .. ": uncompressed TGA")
    local width, height = b[13] + b[14] * 256, b[15] + b[16] * 256
    assert(width == info.tw and height == info.th, name .. ": the canvas of the table")
    assert(powerOfTwo(width) and powerOfTwo(height) and width <= 512 and height <= 512, name .. ": power of two")
    assert(b[17] == 24 or b[17] == 32, name .. ": 24 or 32 bits")
    assert(#data >= 18 + width * height * b[17] / 8, name .. ": all its pixels")
    assert(info.w <= info.tw and info.h <= info.th, name .. ": the crop fits the canvas")
  end
  assert(count >= 16 and count <= 24, "16 to 24 pictures, not " .. count)
  assert(total < 8 * 1024 * 1024, "the pictures stay under 8 MB")
end
-- The text: every string in the 8 locale files, button names that exist, nothing left over.
do
  local files = {}
  for _, locale in ipairs({ "enUS", "ptBR", "deDE", "esES", "frFR", "itIT", "ruRU", "zhCN" }) do
    local file = assert(io.open(root .. "/Locales/" .. locale .. ".lua", "rb"))
    files[locale] = file:read("*a")
    file:close()
  end
  local function value(locale, key)
    return files[locale]:match('L%["' .. key .. '"%] = "(.-)"\r?\n')
  end
  local function refs(text)
    local set = {}
    for key in text:gmatch("{([%w_]+)}") do set[key] = true end
    return set
  end
  local wanted = {}
  for _, key in ipairs({ "TITLE", "TAGLINE", "NEXT", "PREV", "DONE", "NEW", "SOON", "TIP_CAPTION" }) do
    wanted["MANUAL_" .. key] = true
  end
  for _, section in ipairs(ns.Manual.SECTIONS) do
    wanted["MANUAL_SEC_" .. section.id] = true
  end
  for _, chapter in ipairs(ns.Manual.CHAPTERS) do
    for _, key in ipairs(ns.Manual.StringKeys(chapter)) do wanted[key] = true end
  end
  for locale, content in pairs(files) do
    for key in pairs(wanted) do
      local text = assert(value(locale, key), locale .. " misses " .. key)
      assert(text ~= "", locale .. ": " .. key .. " is empty")
      assert(not text:find("Sales Cart", 1, true) and not text:find("Premium", 1, true), locale .. ": " .. key)
      local english = refs(value("enUS", key))
      for name in pairs(refs(text)) do
        assert(name:sub(1, 5) ~= "CART_", locale .. ": the Sales Cart is gone: " .. key)
        assert(english[name], locale .. ": " .. key .. " names a button the English text does not: " .. name)
        local shown = assert(value(locale, name), locale .. ": " .. key .. " names no string: " .. name)
        assert(not shown:find("%%[sd%.]"), locale .. ": " .. name .. " has a placeholder")
        english[name] = nil
      end
      assert(next(english) == nil, locale .. ": " .. key .. " lost the button " .. tostring(next(english)))
    end
    for key in content:gmatch('L%["(MANUAL_[%w_]+)"%]') do
      assert(wanted[key], locale .. ": a MANUAL string nobody uses: " .. key)
    end
    -- One line under the title: about what fits the page.
    for _, chapter in ipairs(ns.Manual.CHAPTERS) do
      local what = value(locale, "MANUAL_" .. chapter.id .. "_WHAT")
      local letters = select(2, what:gsub("[^\128-\191]", ""))
      assert(letters <= 100, locale .. ": too long for one line: " .. what)
    end
  end
end
-- One "?" only, in the corner next to the gear: it opens the chapter of the screen you are on.
if ns.Tabs.GetMode() == "tabs" then
  assert(ns.Tabs.CornerHelp and ns.Tabs.CornerHelp:GetText() == "?", "the corner ?")
  assert(ns.SniperTab.frame.HelpButton == nil, "no second ? on the screens")
  ns.Tabs.CornerHelp:Click()
  assert(mf:IsShown(), "the ? opens the manual")
  mf:Hide()
end

step("minimap button and the game's addon menu")
local mb = ns.Chrome.GetMinimapButton()
assert(mb and mb:IsShown())
local wasShown = vault:IsShown()
mb:Fire("OnClick", "LeftButton")
assert(vault:IsShown() ~= wasShown, "left click toggles the vault")
-- A right click: the Gold Farm Tracker (17/11/2026); Shift + right click: the menu.
mb:Fire("OnClick", "RightButton")
assert(ns.FarmWindow.GetFrame() and ns.FarmWindow.GetFrame():IsShown() and not mb.popup, "right click: the Gold Farm Tracker")
mb:Fire("OnClick", "RightButton")
assert(not ns.FarmWindow.GetFrame():IsShown(), "a second right click closes it")
do
  local realShift = IsShiftKeyDown
  IsShiftKeyDown = function() return true end
  mb:Fire("OnClick", "RightButton")
  IsShiftKeyDown = realShift
end
assert(mb.popup and #mb.popup.buttons == 8, "the menu has eight entries (the Gold Farm Tracker, the Goblin Workshop, the Goblin Inventory and Feature Toggle too)")
AuctionDetonator_OnCompartmentClick("AuctionDetonator", "LeftButton")
assert(vault:IsShown() == wasShown, "the addon menu toggles the vault too")
ns.Chrome.SetMinimapShown(false)
assert(not mb:IsShown() and AUCTIONDETONATOR_CONFIG.showMinimap == false)
ns.Chrome.SetMinimapShown(true)

step("bids: place a bid, see my bids")
do
  local sword
  ns.ItemSearch.Search(ns.Compat.MakeItemKey(7000, 25), false, function(l) sword = l end)
  RunPending()
  local second
  for _, l in ipairs(sword or {}) do if l.auctionID == 7002 then second = l end end
  assert(second and second.nextBid == 5000 and second.bid == 4900, "the listing knows its bids")
  local placed
  ns.Events.On("BidPlaced", function(job) placed = job end)
  assert(ns.Buy.PrepareBid(7000, 7002, 5000), "a bid can be prepared")
  ns.Buy.Confirm()
  RunPending()
  assert(placed and placed.total == 5000, "the bid is placed")
  local my
  ns.Owned.QueryBids(function(list) my = list end)
  RunPending()
  assert(my and my[1] and my[1].bid == 5000 and my[1].winning, "my bids: winning")
end

step("the Goblin Lists window, the Sniper stopped on a list, Ending bids shows its view")
SharedListChecks("Forever")

step("buy: ending bids (the full copy of the auction house)")
;(function()
  local bidsChapter
  for _, chapter in ipairs(ns.Manual.CHAPTERS) do
    if chapter.id == "BIDS" then bidsChapter = chapter end
  end
  assert(bidsChapter and not bidsChapter.soon and (bidsChapter.steps or 0) >= 3 and bidsChapter.since == ns.Manual.VERSION,
    "the manual tells how Ending bids works, marked new")
end)()
do
  assert(ns.Buy.FailText("unavailable") == ns.L["BUY_FAILED_GONE"] and ns.Buy.FailText("server") == ns.L["BUY_FAILED"],
    "a failed purchase says why")
  local api = ns.AH
  local me = UnitName("player")
  -- name, icon, count, quality, usable, level, levelType, minBid, minIncrement, buyout, bid, highBidder,
  -- bidder, owner, ownerFull, saleStatus, itemID, hasAllInfo; band: 0 short, 1 medium, 2 long
  local copy = {
    { "Shiny Sword", 1, 1, 3, true, 1, 0, 5000, 100, 9900, 4900, false, nil, "Someone", nil, 0, 7000, true, band = 0 },
    { "Linen Cloth", 1, 20, 1, true, 1, 0, 100, 5, nil, 0, false, nil, "Other", nil, 0, 2589, true, band = 1 },
    { "Linen Cloth", 1, 20, 1, true, 1, 0, 100, 5, nil, 0, false, nil, "Other", nil, 0, 2589, true, band = 2 },
    { "Linen Cloth", 1, 5, 1, true, 1, 0, 100, 5, nil, 0, false, nil, me, nil, 0, 2589, true, band = 0 },
    { "Copper Ore", 1, 10, 1, true, 1, 0, 0, 0, 500, 0, false, nil, "Other", nil, 0, 2770, true, band = 0 },
    -- The game gives GUIDs: someone else leads (you can still bid), you lead, or it is yours.
    { "Other Bid", 1, 1, 2, true, 1, 0, 300, 10, nil, 300, "Player-1-0000BEEF", "Rival", "Player-1-0000CAFE", nil,
      0, 4000, true, band = 1 },
    { "My Lead", 1, 1, 2, true, 1, 0, 300, 10, nil, 300, UnitGUID("player"), nil, "Player-1-0000CAFE", nil,
      0, 4001, true, band = 0 },
    { "My Lead By Name", 1, 1, 2, true, 1, 0, 300, 10, nil, 300, nil, me, "Player-1-0000CAFE", nil,
      0, 4002, true, band = 0 },
    { "Mine By GUID", 1, 1, 2, true, 1, 0, 300, 10, nil, 0, nil, nil, UnitGUID("player"), nil, 0, 4003, true, band = 0 },
  }
  local saved = {}
  for _, name in ipairs({ "ReplicateItems", "GetNumReplicateItems", "GetReplicateItemInfo", "GetReplicateItemTimeLeft",
    "GetReplicateItemLink" }) do saved[name] = api[name] end
  local asked = 0
  api.ReplicateItems = function()
    asked = asked + 1
    C_Timer.After(0, function() FireGameEvent("REPLICATE_ITEM_LIST_UPDATE") end)
  end
  api.GetNumReplicateItems = function() return #copy end
  api.GetReplicateItemInfo = function(i) return unpack(copy[i + 1], 1, 18) end
  api.GetReplicateItemTimeLeft = function(i) return copy[i + 1].band end
  api.GetReplicateItemLink = function(i) return "|Hitem:" .. copy[i + 1][17] .. "::|h[" .. copy[i + 1][1] .. "]|h" end
  ns.Tabs.Show("buy")
  ns.BuyHub.ShowView("bids")
  local eb = ns.EndingBidsView.frame
  assert(eb and eb:IsShown() and not ns.SniperTab.frame:IsShown() and not ns.BuyTab.frame:IsShown(),
    "Buy has a 4th view: Ending bids")
  assert(eb.Empty:IsShown(), "before reading: a hint to press Read")
  -- The empty card says why (never read) and the Read button is in it while the game allows a read.
  assert(eb.Empty.Title:GetText() == ns.L["ENDBIDS_EMPTY_NEVER"] and eb.Empty.Button:IsShown(), "never read: says so")
  AUCTIONDETONATOR_CONFIG.bidsProfitOnly = false
  AUCTIONDETONATOR_CONFIG.bidsBand = "all"
  eb.ReadButton:Click()
  RunPending()
  assert(asked == 1, "one click: one copy asked")
  local list = ns.Replicate.Auctions()
  assert(#list == 3, "short and medium ones with a bid, not yours, not the long one: " .. #list)
  assert(list[3].itemID == 4000, "someone else leads: you can still bid")
  assert(not eb.ReadButton:IsEnabled() and eb.Info:GetText():find("15"), "the next read waits 15 minutes")
  assert(list[1].band == "short" and list[1].itemID == 7000 and list[1].nextBid == 5000,
    "ends first: the sword (next bid 4900 + 100)")
  assert(list[2].band == "medium" and list[2].count == 20 and list[2].nextBid == 100, "linen, no bid yet: the minimum")
  assert(eb.Info:GetText():find("5"), "how many auctions the copy had: " .. tostring(eb.Info:GetText()))
  ns.Config.Set("bidsBand", "short")
  eb.Band:SetValue("short")
  ns.EndingBidsView.Update()
  assert(#eb.List.data == 1, "only < 30 min")
  -- Bid: the first click finds the auction (a search), the second places the bid.
  local row = eb.List.rows[1]
  row.Button:Click()
  RunPending()
  assert(list[1].bidState == "ready" and row.Button:GetText() == ns.L["ENDBIDS_CONFIRM"], "found: confirm it")
  local before = #calls.bidsPlaced
  row.Button:Click()
  RunPending()
  assert(#calls.bidsPlaced == before + 1 and calls.bidsPlaced[#calls.bidsPlaced].auctionID == 7002,
    "the bid goes on the real auction")
  assert(list[1].bidState == "placed", "the line says bid placed")
  -- A bid found but not confirmed: the Sniper key never confirms it, and leaving the view drops it.
  row.Button:Click() -- (the sword is placed; find the linen one)
  ns.Config.Set("bidsBand", "all")
  ns.EndingBidsView.Update()
  ns.Buy.Cancel()
  ns.Buy.PrepareBid(2589, 7777, 100, 20)
  ns.BuyHub.ShowView("offers")
  assert(ns.Buy.GetPending() == nil, "leaving Ending bids drops a bid not confirmed")
  ns.SniperTab.Select({ itemID = 2770, itemKey = ns.Compat.MakeItemKey(2770), maxPrice = 10000000, key = "test:bid" })
  RunPending()
  ns.Buy.PrepareBid(2589, 7777, 100, 20)
  local bids = #calls.bidsPlaced
  ns.SniperTab.BuyKey()
  local after = ns.Buy.GetPending()
  assert(#calls.bidsPlaced == bids and not (after and after.kind == "bid"), "the Sniper key never confirms a bid: it drops it")
  ns.Buy.Cancel()
  ns.BuyHub.ShowView("bids")
  -- The game says not now: no answer, the button tells to wait.
  local cooldown = ns.Replicate.COOLDOWN
  ns.Replicate.COOLDOWN = 0
  api.ReplicateItems = function() end
  eb.ReadButton:Click()
  RunPending(30)
  assert(not ns.Replicate.IsReading() and eb.Info:GetText():find(ns.L["ENDBIDS_NOT_NOW"], 1, true),
    "no answer: try again later")
  assert(eb.State.Text:GetText() == ns.L["ENDBIDS_STATE_REFUSED"], "the state next to the Read button says it too")
  for name, fn in pairs(saved) do api[name] = fn end
  ns.Replicate.COOLDOWN = cooldown
  AUCTIONDETONATOR_CONFIG.bidsProfitOnly = true
  ns.BuyHub.ShowView("bids")
  assert(eb:IsShown() and eb.List:IsShown(), "the view and its list again")
  ns.BuyHub.ShowView("offers")
end

step("Buy's Lists view: three panes (lists, items with target and market, the list's actions)")
do
  -- The 31/10/2026 design: Lists has its own panes; an item's page from it takes their place until Back.
  ns.Lists.Create("AAA Pane Test")
  ns.Lists.Add("AAA Pane Test", 2589, 20)
  ns.Lists.SetTarget("AAA Pane Test", 2589, 500)
  ns.Tabs.Show("buy")
  ns.BuyHub.ShowView("lists")
  local bt = ns.BuyTab.frame
  local view = bt.ListsView
  assert(view:IsShown() and not bt.Toolbar:IsShown() and not bt.Main:IsShown(), "Lists: three panes, no search bar")
  local cards = view.Lists.List
  assert(cards.data[1].name == "AAA Pane Test" and cards.data[1].count == 1, "a card per list, with its count")
  cards.rows[1]:Fire("OnClick", "LeftButton")
  RunPending()
  assert(bt.ListsPanel.Picker:GetValue() == "AAA Pane Test", "a card picks the list")
  local row = view.Items.List.rows[1]
  assert(#view.Items.List.data == 1 and row:IsShown(), "its items in the middle")
  assert(row.Market:GetText():find("20", 1, true) and row.State:GetText():find(ns.L["BUY_LIST_AT_TARGET"], 1, true),
    "the live price (1s 20c) is under the 5s target: " .. tostring(row.State:GetText()))
  assert(view.Settings.KTarget.Value:GetText() == "1 / 1" and view.Settings.KItems.Value:GetText() == "1", "the numbers")
  row:Fire("OnClick", "LeftButton")
  RunPending()
  assert(bt.Detail:IsShown() and not view:IsShown() and bt.Main:IsShown(), "a list item: its page")
  bt.Detail.Back:Click()
  assert(view:IsShown() and not bt.Detail:IsShown(), "Back: the three panes again")
  ns.BuyHub.ShowView("search")
  assert(bt.Toolbar:IsShown() and bt.Main:IsShown() and not view:IsShown(), "Search: the toolbar and the results")
  ns.Lists.Delete("AAA Pane Test")
  ns.BuyHub.ShowView("offers")
end

step("the Auction Detonator window over the auction house, and back (no /reload)")
if ns.Tabs.GetMode() == "shell" then
  ns.Tabs.Show("sell")
  assert(ns.Tabs.OurUIButton and ns.Tabs.OurUIButton:GetParent() == UIParent, "the Auction Detonator UI button: a frame of its own")
  -- The game's window as the game places it, at a scale of its own (the game's, or a UI addon's).
  ns.Tabs.UseOurUI(false)
  local ahf = AuctionHouseFrame
  local uiW, uiH = UIParent._w, UIParent._h
  UIParent:SetSize(1366, 768)
  ahf.GetLeft, ahf.GetTop = function() return 16 end, function() return 652 end
  ahf:ClearAllPoints()
  ahf:SetPoint("TOPLEFT", UIParent, "TOPLEFT", 16, -116)
  ahf:SetScale(0.9)
  ns.Tabs.OurUIButton:Click()
  local shell = ns.Shell.GetFrame()
  assert(shell and shell:IsShown() and ns.Tabs.IsOurUI() and AUCTIONDETONATOR_CONFIG.ourUI == true, "our window opens")
  -- The Blizzard window stays open with no look, off the screen: nothing of it can be clicked.
  -- Its scale is never changed (14/11/2026, a player's picture with a UI addon: at "no size" that
  -- addon measured its one-pixel lines a thousand times too thick, wide bands back on "WoW UI").
  assert(ahf:IsShown() and ahf:GetAlpha() == 0, "the Blizzard window has no look")
  assert(not ahf:IsMouseEnabled(), "and takes no clicks")
  assert(ahf:GetScale() == 0.9, "its scale is never changed")
  do
    local _, _, _, x, y = ahf:GetPoint(1)
    assert(ahf:GetNumPoints() == 1 and x <= -10000 and y >= 10000, "it is off the screen")
    -- The game places it again (another panel opens): off the screen still, the new place is kept.
    ahf:ClearAllPoints()
    ahf:SetPoint("TOPLEFT", UIParent, "TOPLEFT", 400, -116)
    _, _, _, x, y = ahf:GetPoint(1)
    assert(ahf:GetNumPoints() == 1 and x <= -10000 and y >= 10000, "placed again by the game: off the screen still")
    ns.Tabs.OurUIButton:Click() -- our window again while it is open: nothing is kept twice
    assert(ahf:GetNumPoints() == 1 and ns.GameWindow.IsHidden(ahf), "hidden once")
  end
  assert(shell.NavBar and shell.Title, "two bars: title (drag to move) and screens")
  -- The Sell screen's first card (31/10/2026: a band of numbers) starts at the left edge in our window.
assert(select(4, ns.SellTab.frame.LedgerButton:GetPoint(1)) == 0, "no room for the WoW portrait in our window")
  assert(ns.Widgets.IsFlatFonts(), "the clean font in our window")
  assert(ns.Tabs.CurrentScreen() == "sell" and ns.SellTab.frame:IsShown(), "on the screen you were on")
  shell.Nav.alerts:Click()
  assert(ns.Tabs.CurrentScreen() == "alerts" and ns.AlertsTab.frame:IsShown() and not ns.SellTab.frame:IsShown(),
    "the top bar opens a screen")
  assert(shell.Nav.alerts.selected and not shell.Nav.sell.selected, "the open screen is marked")
  assert(shell.Nav.sniper == nil, "no Sniper tab: it is Buy's Offers view")
  assert(shell.Nav.atp == nil, "no ATP tab")
  -- Our Auctions screen: every auction you have on sale, its time left and the total; pick one and
  -- cancel it with a click.
  assert(shell.Nav.auctions, "an Auctions tab in our window")
  owned[#owned + 1] = { auctionID = 777, itemKey = { itemID = 2770, itemLevel = 0, itemSuffix = 0 }, quantity = 4,
    buyoutAmount = 60 }
  shell.Nav.auctions:Click()
  RunPending()
  local at = ns.AuctionsTab.frame
  assert(ns.Tabs.CurrentScreen() == "auctions" and at:IsShown() and not ns.SellTab.frame:IsShown(), "the Auctions screen")
  local picked
  for i, a in ipairs(at.List.data) do if a.auctionID == 777 then picked = i end end
  assert(picked and at.List.data[picked].status == "unchecked", "the auction is listed (not checked yet)")
  assert(at.List.rows[picked].Time:GetText() == string.format(ns.L["AUCTIONS_HOURS"], 1), "its time left")
  assert(ns.AuctionsTab.TimeLeftText(600) == string.format(ns.L["AUCTIONS_MINUTES"], 10)
    and ns.AuctionsTab.TimeLeftText(nil) == "-", "minutes, and nothing when the game does not say")
  assert(at.Total:GetText():find("%d"), "what all of it brings: " .. tostring(at.Total:GetText()))
  assert(not at.CancelPicked:IsEnabled(), "nothing picked: nothing to cancel")
  at.List.rows[picked]:Click()
  assert(at.CancelPicked:IsEnabled(), "picked: the cancel button is on")
  local cancels = #calls.cancel
  at.CancelPicked:Click()
  assert(#calls.cancel == cancels + 1 and calls.cancel[#calls.cancel] == 777, "the picked auction is cancelled")
  RunPending()
  table.remove(owned)
  for _, a in ipairs(ns.Recycle.GetAuctions()) do assert(a.auctionID ~= 777, "gone from the list") end
  -- The Sell tab's Recycle panel still checks by itself after the Auctions screen only read them.
  ns.Tabs.Show("sell")
  if not sellFrame.Recycle:IsShown() then ns.SellTab.ToggleRecycle() end
  RunPending()
  assert(ns.Recycle.HasChecked(), "Recycle compares the auctions, not only reads them")
  sellFrame.Recycle.BackButton:Click()
  -- "WoW UI" from our Auctions screen: the game's window as the game made it, none of our screens
  -- over it, and the button to come back next to it.
  shell.Nav.auctions:Click()
  RunPending()
  shell.WowUI:Click()
  assert(not ns.AuctionsTab.frame:IsVisible() and ns.Tabs.CurrentScreen() == nil, "our screens wait, unseen, in our window")
  assert(AuctionHouseFrame:GetAlpha() == 1 and AuctionHouseFrame:IsMouseEnabled(), "the game's window is back")
  do
    local point, _, _, x, y = ahf:GetPoint(1)
    assert(ahf:GetScale() == 0.9, "at the scale it had")
    assert(ahf:GetNumPoints() == 1 and point == "TOPLEFT" and x == 400 and y == -116, "where the game put it last")
    ahf:SetScale(1)
    ahf.GetLeft = function() return -5000 end -- from here on its place is off the screen
  end
  assert(ns.Tabs.OurUIButton:IsShown(), "the come-back button shows next to it")
  ns.Tabs.OurUIButton:Click()
  assert(ns.Tabs.CurrentScreen() == "auctions", "and back in our window: our Auctions screen")
  assert(not ns.Tabs.OurUIButton:IsShown(), "no come-back button while ours is in sight")
  ns.Tabs.Show("sell")
  ns.Tabs.Show("sniper")
  assert(ns.Tabs.CurrentScreen() == "buy" and ns.BuyHub.View() == "offers" and ns.SniperTab.frame:IsShown(),
    "the Sniper opens as Buy's Offers")
  ns.BuyHub.frame.SearchView.segments[1]:Click()
  assert(ns.BuyHub.View() == "search" and ns.BuyTab.frame:IsShown() and not ns.SniperTab.frame:IsShown(), "Search")
  assert(ns.BuyHub.frame.Views.segments[1].value == "offers" and ns.BuyHub.frame.Views.segments[3].value == "bids"
    and not ns.BuyHub.frame.Views.segments[1].Pill:IsShown(), "Search apart; then Sniper, Lists, Ending bids")
  -- Shift+click an item (in the bags) while the search is open: its name goes in the search box.
  do
    local savedShift = IsShiftKeyDown
    IsShiftKeyDown = function() return true end
    HandleModifiedItemClick("|cffffffff|Hitem:2589::::::::|h[Linen Cloth]|h|r")
    IsShiftKeyDown = savedShift
    RunPending()
    assert(ns.BuyTab.frame.SearchBox:GetText() == "Linen Cloth", "Shift+click: the item's name in the search")
  end
  ns.Tabs.Show("buy")
  assert(ns.Tabs.CurrentScreen() == "buy" and ns.BuyTab.frame:IsShown(), "Tabs.Show works in our window")
  shell.WowUI:Click()
  assert(not shell:IsShown() and not ns.Tabs.IsOurUI() and AUCTIONDETONATOR_CONFIG.ourUI == false, "back to WoW UI")
  assert(AuctionHouseFrame:GetAlpha() == 1 and AuctionHouseFrame:GetScale() == 1, "the Blizzard window is back, its scale untouched")
  do
    -- A place off the screen is never given back: the top left, where the game keeps its windows.
    local point, _, _, x, y = ahf:GetPoint(1)
    assert(ahf:GetNumPoints() == 1 and point == "TOPLEFT" and x == 16 and y == -116, "off the screen: the top left")
    ahf.GetLeft, ahf.GetTop = nil, nil
    UIParent._w, UIParent._h = uiW, uiH
  end
  assert(AuctionHouseFrame:IsMouseEnabled(), "and takes clicks again")
  -- The game's window is the game's: none of our screens in it, its own size, its own fonts.
  assert(ns.Tabs.CurrentScreen() == nil and not ns.BuyTab.frame:IsVisible(), "no screen of ours in the game's window")
  assert(ns.BuyTab.frame:GetParent() ~= AuctionHouseFrame, "and none is its child")
  assert(not ns.Widgets.IsFlatFonts(), "the game's fonts in the game's window")
  -- A window of ours (Workshop, Vault...): the clean font while it shows, the game's font after.
  do
    local parts, savedCreate = {}, CreateFrame
    CreateFrame = function(...)
      local part = savedCreate(...)
      parts[#parts + 1] = part
      return part
    end
    local win = ns.Widgets.Window("AuctionDetonatorTestWindow", "Test")
    CreateFrame = savedCreate
    assert(not win:IsShown() and win.Title:GetText() == "Test", "a window starts hidden, with its title")
    for _, part in ipairs(parts) do part:Fire("OnShow") end
    assert(ns.Widgets.IsFlatFonts(), "the clean font while it shows")
    for _, part in ipairs(parts) do part:Fire("OnHide") end
    assert(not ns.Widgets.IsFlatFonts(), "the game's font after it closes")
  end
  -- The choice is kept: the next time the auction house opens, our window comes back by itself.
  AUCTIONDETONATOR_CONFIG.ourUI = true
  FireGameEvent("AUCTION_HOUSE_SHOW")
  RunPending()
  assert(shell:IsShown() and ns.Tabs.IsOurUI(), "our window again at the next opening")
  -- Closing the auction house from our window: everything back to normal until it opens again.
  FireGameEvent("AUCTION_HOUSE_CLOSED")
  assert(not shell:IsShown() and not ns.Tabs.IsOurUI(), "closed: our window off")
  assert(AuctionHouseFrame:GetAlpha() == 1 and AuctionHouseFrame:GetScale() == 1 and not ns.GameWindow.IsHidden(AuctionHouseFrame),
    "closed: the Blizzard window as it was")
  assert(AUCTIONDETONATOR_CONFIG.ourUI == true, "the choice is kept")
  FireGameEvent("AUCTION_HOUSE_SHOW")
  RunPending()
  assert(shell:IsShown() and ns.Tabs.IsOurUI(), "and our window is set up again")
  ns.Tabs.UseOurUI(false)
  assert(not shell:IsShown(), "off again for the next tests")
  -- An error while our window opens: the game's window comes back, and the choice is WoW UI.
  local build = ns.Shell.Build
  ns.Shell.Build = function() error("test: the window breaks") end
  ns.Tabs.UseOurUI(true)
  ns.Shell.Build = build
  assert(not ns.Tabs.IsOurUI(), "an error: the game's window, for this visit")
  assert(AUCTIONDETONATOR_CONFIG.ourUI == true, "the choice stays: the next auction house tries our window again")
  assert(AuctionHouseFrame:GetAlpha() == 1 and AuctionHouseFrame:GetScale() >= 0.5 and AuctionHouseFrame:IsMouseEnabled(),
    "an error: the Blizzard window works")
  assert(ns.Tabs.OurUIButton:IsShown(), "an error: the come-back button is there")
  ns.Widgets.SetFlatFonts(false, "ah") -- as when the auction house closes
  -- /adeto wowui: the game's windows back.
  ns.Tabs.UseOurUI(true)
  SlashCmdList.AUCTIONDETONATOR("wowui")
  assert(not ns.Tabs.IsOurUI() and AUCTIONDETONATOR_CONFIG.ourUI == false, "/adeto wowui: WoW UI")
  -- The clean font stays while one window still wants it.
  ns.Widgets.SetFlatFonts(true, "ah")
  ns.Widgets.SetFlatFonts(true, "mail")
  ns.Widgets.SetFlatFonts(false, "mail")
  assert(ns.Widgets.IsFlatFonts(), "the AH window still wants the clean font")
  ns.Widgets.SetFlatFonts(false, "ah")
  assert(not ns.Widgets.IsFlatFonts())
end

-- The flat look: the game's template parts are hidden on the way in and back on the way out.
do
  local button = CreateFrame("Button", nil, UIParent, "UIPanelButtonTemplate")
  button.GetObjectType = function() return "Button" end
  button.Left, button.Middle, button.Right = button:CreateTexture(), button:CreateTexture(), button:CreateTexture()
  local inset = CreateFrame("Frame", nil, UIParent, "InsetFrameTemplate")
  inset.NineSlice, inset.Bg = CreateFrame("Frame", nil, inset), inset:CreateTexture()
  ns.Widgets.ApplyFlatTheme(button, true)
  ns.Widgets.ApplyFlatTheme(inset, true)
  assert(button.Left:GetAlpha() == 0 and button.Right:GetAlpha() == 0 and inset.Bg:GetAlpha() == 0
    and inset.NineSlice:GetAlpha() == 0, "flat: the template parts are hidden")
  -- Picked in the flat look: the soft orange skin, no gold glow.
  ns.Widgets.SetSelected(button, true)
  assert(button.isSelected and not (button.SelectedGlow and button.SelectedGlow:IsShown()),
    "flat: picked without the glow")
  ns.Widgets.ApplyFlatTheme(button, false)
  ns.Widgets.ApplyFlatTheme(inset, false)
  assert(button.Left:GetAlpha() == 1 and inset.NineSlice:GetAlpha() == 1, "the game's look comes back")
  assert(button.SelectedGlow and button.SelectedGlow:IsShown(), "the game's look: picked with the glow")
  -- A box another addon changed with SetFont gives its own hidden font (no name). Set back on the box,
  -- the game crashed (STACK_OVERFLOW) when the auction house closed: the template's font comes back.
  local box = CreateFrame("EditBox", nil, UIParent, "InputBoxTemplate")
  box.GetObjectType = function() return "EditBox" end
  box.Left = box:CreateTexture()
  local hidden = { GetName = function() return nil end }
  local given = {}
  box.GetFontObject = function() return hidden end
  box.SetFontObject = function(_, font) given[#given + 1] = font end
  local savedChat = _G.ChatFontNormal
  _G.ChatFontNormal = _G.ChatFontNormal or { GetName = function() return "ChatFontNormal" end }
  ns.Widgets.ApplyFlatTheme(box, true)
  ns.Widgets.ApplyFlatTheme(box, false)
  assert(#given == 2 and given[2] ~= hidden and given[2] == ns.Widgets.FontFor("GameFontHighlight"),
    "a box's own hidden font is never set back on it: our own font, in both looks: " .. tostring(given[2]))
  local named = { GetName = function() return "SomeAddonFont" end }
  _G.SomeAddonFont = named
  assert(ns.Widgets.NamedFont(named, "ChatFontNormal") == named, "a named font comes back as it is")
  _G.SomeAddonFont, _G.ChatFontNormal = nil, savedChat
  -- A segmented control shows the orange pill only on the picked segment.
  local seg = ns.Widgets.Segmented(UIParent, 60, { { value = "a", label = "A" }, { value = "b", label = "B" } })
  seg:SetValue("b")
  assert(seg.segments[2].Pill:IsShown() and not seg.segments[1].Pill:IsShown(), "the pill on the picked segment")
  local flat = ns.Widgets.FlatButton(UIParent, "x", 80, 24, nil, "primary")
  assert(flat.Skin and flat.Label:GetText() == "x", "a flat button has its rounded skin")
  -- Every window of ours moves by its top and opens where you left it (05/11/2026).
  do
    local win = ns.Widgets.Window("AuctionDetonatorTestWindow", "Test")
    win:SetPoint("CENTER")
    win:Show()
    local bar = win.Title:GetParent()
    assert(bar:GetScript("OnDragStart") and bar:GetScript("OnDragStop"), "the title bar drags the window")
    win:ClearAllPoints()
    win:SetPoint("TOPLEFT", UIParent, "TOPLEFT", 120, -80) -- where the mouse left it
    bar:Fire("OnDragStop")
    local place = AUCTIONDETONATOR_CONFIG.windowPos.AuctionDetonatorTestWindow
    assert(place and place.point == "TOPLEFT" and place.x == 120 and place.y == -80, "the place is kept")
    win:Hide()
    win:ClearAllPoints()
    win:SetPoint("CENTER") -- the window's own code places it again
    win:Show()
    RunPending()
    local point, _, _, x, y = win:GetPoint(1)
    assert(point == "TOPLEFT" and x == 120 and y == -80, "it opens where you left it")
    -- Docked to another window (next to the vendor): never kept as a place on the screen.
    local dock = CreateFrame("Frame", nil, UIParent)
    win:ClearAllPoints()
    win:SetPoint("TOPLEFT", dock, "TOPRIGHT", 0, 0)
    win:Hide()
    assert(AUCTIONDETONATOR_CONFIG.windowPos.AuctionDetonatorTestWindow.x == 120, "a docked place is not kept")
    AUCTIONDETONATOR_CONFIG.windowPos.AuctionDetonatorTestWindow = nil
  end
  -- The game's look (the Blizzard window, 05/11/2026): our flat parts take the game's art.
  local screen = CreateFrame("Frame", nil, UIParent)
  local red = ns.Widgets.FlatButton(screen, "Post", 120, 24, nil, "primary")
  local card = CreateFrame("Frame", nil, screen)
  ns.Widgets.Flat(card, ns.Widgets.COLORS.panel, ns.Widgets.COLORS.border)
  ns.Widgets.ApplyFlatTheme(screen, false)
  assert(red.Skin.game and red.Skin.art and red.Skin.art.parts[2]:IsShown() and not red.Skin.bg:IsShown(),
    "game's look: the game's red button art, not our flat one")
  local r, g = red.Label:GetTextColor()
  assert(r == 1 and g == 0.82, "game's look: the game's gold button text")
  ns.Widgets.SetSelected(red, true)
  assert(red.Skin.art.picked:IsShown(), "game's look: a picked button glows")
  ns.Widgets.SetSelected(red, false)
  assert(not red.Skin.art.picked:IsShown(), "game's look: not picked, no glow")
  assert(card.FlatSkin.game, "game's look: a panel too")
  local _, _, _, alpha = card.FlatBg:GetVertexColor()
  assert(alpha and alpha < 1, "game's look: a see-through dark ground (the window shows): " .. tostring(alpha))
  local later = ns.Widgets.FlatButton(card, "Later", 80, 24)
  assert(later.Skin.game, "game's look: a part built later inside the screen takes it too")
  ns.Widgets.ApplyFlatTheme(screen, true)
  assert(not red.Skin.game and red.Skin.bg:IsShown() and not red.Skin.art.parts[2]:IsShown(),
    "our window: our flat look comes back")
  assert(not card.FlatSkin.game and not later.Skin.game, "our window: every part")
  local _, _, _, solid = card.FlatBg:GetVertexColor()
  assert(solid == 1, "our window: the panel is solid again")
end

-- The clean font (Inter) in our window; item names keep the game's font.
do
  local function FakeFont(path, size)
    local font = { path = path, size = size }
    function font:GetFont() return self.path, self.size, "" end
    function font:SetFont(file, height) self.path, self.size = file, height end
    function font:CopyFontObject(other) self.path, self.size = other:GetFont() end
    return font
  end
  local savedCreate = CreateFont
  CreateFont = function(name) local font = FakeFont() _G[name] = font return font end
  _G.ApedoTestFont, _G.ApedoTestFontLarge = FakeFont("Fonts\\FRIZQT__.TTF", 12), FakeFont("Fonts\\FRIZQT__.TTF", 16)
  local W = ns.Widgets
  local text, item, title = W.FontFor("ApedoTestFont"), W.ItemFontFor("ApedoTestFont"), W.FontFor("ApedoTestFontLarge")
  W.SetFlatFonts(true)
  local asian = GetLocale() == "zhCN" or GetLocale() == "zhTW" or GetLocale() == "koKR"
  assert(asian or (_G[text]:GetFont() == W.FLAT_FONT and _G[title]:GetFont() == W.FLAT_FONT_BOLD), "Inter in our window")
  assert(not asian or _G[text]:GetFont() == "Fonts\\FRIZQT__.TTF", "Chinese and Korean: their own font")
  assert(_G[item]:GetFont() == "Fonts\\FRIZQT__.TTF", "item names: the game's font")
  W.SetFlatFonts(false)
  assert(_G[text]:GetFont() == "Fonts\\FRIZQT__.TTF", "the game's font back")
  CreateFont = savedCreate
end

step("api")
local v1 = AuctionDetonator.API.v1
assert(v1.GetPrice(2589) == 120)
assert(v1.GetPrice("|cff|Hitem:2589::|h[x]|h|r") == 120)
assert(v1.GetVendorPrice(2589) == 13)
assert(v1.GetGoldScore == nil, "no Gold Nose in the API either")
assert(v1.AddToList("ApiList", 2589, 2) and v1.GetListNames()[1] ~= nil)

step("sell: the bait guard")
ns.Tabs.Show("sell")
bags[0][3] = { itemID = 2770, stackCount = 10 }
FireGameEvent("BAG_UPDATE_DELAYED")
RunPending()
local copperIndex
for i, e in ipairs(ns.Bags.SortedForSelling(false)) do if e.itemID == 2770 then copperIndex = i end end
local savedCopperBait = listings[2770]
listings[2770] = { { 30, 2, false }, { 200, 100, false } } -- 2 at 30c: a bait
ns.SellTab.Select(copperIndex)
RunPending()
-- The cheapest as it is (owner's decision, 08/11/2026): 30c, and a warning that it is far under
-- what it usually sells for.
assert(d.Price:GetCopper() == (ns.Compat.MatchesCheapest() and 30 or 29), "the cheapest on sale as it is, got " .. d.Price:GetCopper())
assert(d.Warning:GetText():find(string.format(ns.L["WARN_FAR_BELOW"], ""):sub(1, 20), 1, true),
  "far under the market value: a warning, got " .. d.Warning:GetText())
listings[2770] = savedCopperBait
d.Price:SetCopper(50)
d.Price.boxes[3]:Fire("OnTextChanged", true)
local p0 = #calls.post
d.PostButton:Click()
assert(#calls.post == p0, "under half of the market value: the first press only warns")
d.PostButton:Click()
RunPending()
assert(#calls.post == p0 + 1 and calls.post[#calls.post].unitPrice == 50, "the second press posts anyway")
-- A troll (31/10/2026): one seller asks 700g, no real sales. The cheapest as it is (700g), no
-- suggestion, and never "High". A vendor that sells it for 45s: a warning.
do
  local items = ns.DB.GetItems()
  local savedOre, savedList = items[2770], listings[2770]
  items[2770] = nil
  listings[2770] = { { 7000000, 21, false } }
  bags[0][3] = { itemID = 2770, stackCount = 10 }
  FireGameEvent("BAG_UPDATE_DELAYED")
  RunPending()
  assert(ns.SellTab.SelectItem(2770), "the ore is in the bags")
  RunPending()
  assert(d.Suggested.Value:GetText() == "\226\128\148" and d.Reason:GetText() == ns.L["SELL_SUGGESTED_NONE"],
    "one seller, no real sales: no suggestion, got " .. tostring(d.Suggested.Value:GetText()))
  assert(d.Price:GetCopper() == (ns.Compat.MatchesCheapest() and 7000000 or 6999999) and d.Cheapest.Value:GetText() == F(7000000), "the 700g listing as it is")
  assert(not d.Chance:GetText():find(ns.L["CHANCE_HIGH"], 1, true), "never High: " .. d.Chance:GetText())
  AUCTIONDETONATOR_DB.vendorBuy[2770] = 4500
  ns.SellTab.SelectItem(2770)
  RunPending()
  assert(d.Price:GetCopper() == (ns.Compat.MatchesCheapest() and 7000000 or 6999999) and d.Warning:GetText() == string.format(ns.L["WARN_FAR_ABOVE"], F(4500)),
    "a vendor sells it for 45s: a warning, got " .. d.Warning:GetText())
  assert(not d.Chance:GetText():find(ns.L["CHANCE_HIGH"], 1, true), "still never High: " .. d.Chance:GetText())
  -- One sale the scans saw: the last sale says "unconfirmed".
  AUCTIONDETONATOR_DB.vendorBuy[2770] = nil
  items[2770] = { d = {}, s = { [ns.DB.DayIndex(time()) - 1] = { 21, 147000000, 7000000, 7000000, nil, nil, 1 } } }
  ns.SellTab.SelectItem(2770)
  RunPending()
  assert(d.LastSold.When:GetText():find(ns.L["SELL_FACT_UNCONFIRMED"], 1, true), "one unconfirmed sale says so")
  -- Herb Pouch (08/11/2026): a vendor sells it for 9s, players paid 15s for days. Suggested is what
  -- really sold (15s), never cut to the vendor's price, and 15s on sale is no warning.
  items[2770] = nil
  SoldHistory(2770, 1500, 4, 10)
  AUCTIONDETONATOR_DB.vendorBuy[2770] = 900
  listings[2770] = { { 1500, 20, false } }
  ns.SellTab.SelectItem(2770)
  RunPending()
  assert(d.Suggested.Value:GetText() == F(1500), "what really sold, got " .. d.Suggested.Value:GetText())
  assert(d.Warning:GetText() == "", "real sales over the vendor's price: no warning, got " .. d.Warning:GetText())
  AUCTIONDETONATOR_DB.vendorBuy[2770] = nil
  items[2770], listings[2770] = savedOre, savedList
end

step("professions: cheapest route, one key per line")
-- The profession window updates: the addon learns your recipes and their colors.
tradeSkillOpen = { "Tailoring", 150, 300 }
FireGameEvent("TRADE_SKILL_LIST_UPDATE")
tradeSkillOpen = nil
assert(#ns.Crafting.RecipesFor("Tailoring") == 2, "both learned recipes are kept")
ns.SkillRanges = ns.SkillRanges or { build = "test", recipes = {} }
ns.SkillRanges.recipes[99001] = { 197, 160, 200 } -- yellow at 160, grey at 200
local wb = ns.Crafting.GetRecipe(99001)
assert(ns.Leveling.ExpectedUps(wb, 150, 99001) == 1, "orange: one point per craft")
assert(ns.Leveling.ExpectedUps(wb, 180, 99001) == 0.5, "yellow: the chance falls to grey")
assert(ns.Leveling.ExpectedUps(wb, 200, 99001) == 0, "grey: no point")
assert(ns.Leveling.ExpectedUps(ns.Crafting.GetRecipe(2963), 150, 2963) == 0, "linen bolt is grey at 150")
-- The chance of a point in one craft (on each color's title row, in the tooltip and on the card).
assert(ns.Leveling.Chance(wb, 150, 99001) == 1, "orange: always a point")
assert(ns.Leveling.Chance(wb, 180, 99001) == 0.5, "yellow to grey: the chance falls in a line")
assert(ns.Leveling.Chance(wb, 200, 99001) == 0, "grey: never")
assert(ns.Leveling.Chance({}, 150, 123456789) == 0, "no levels known: no chance shown as a point")
-- One display per place: the color's title row has the range of its recipes; a recipe's row has
-- only the color levels (v0.21.34 put the chance on the title; it is never shown twice).
assert(ns.CraftPanel.ChanceText({ { chance = 0.62 }, { chance = 1 } }) == "62-100%", "the title: the range of its recipes")
assert(ns.CraftPanel.ChanceText({}) == "", "no recipe: nothing")
assert(not ns.CraftPanel.ColorLevels({ yellow = 160, green = 180, grey = 200, chance = 0.62 }):find("%", 1, true),
  "a recipe's row: the color levels, no chance again")
-- The card of the recipe you click (UI/RecipeCard.lua): color, chance, what is missing, cost, profit.
do
  local card = ns.RecipeCard.Data(2963, 150)
  assert(card and card.recipeID == 2963 and card.mats[1].itemID == 2589 and card.mats[1].need == 2,
    "linen bolt: 2 cloth per craft")
  assert(card.color == "grey" and card.chance == 0 and card.learned == true, "grey at 150: no point, and known")
  local woolCard = ns.RecipeCard.Data(99001, 170) -- yellow 160, green 180, grey 200
  assert(woolCard.color == "yellow" and woolCard.chance == 0.75, "yellow at 170: 75%")
  assert(ns.RecipeCard.Data(123456789, 150) == nil, "unknown recipe: no card")
  ns.Events.Fire("CraftRecipePicked", 2963)
  assert(ns.RecipeCard.Picked() == 2963, "the click is remembered for the panel")
  local lines = ns.RecipeCard.Lines(card)
  assert(#lines >= 3 and lines[1]:find(ns.L["RCARD_GREY"], 1, true), "color line, materials line, cost line")
  assert(ns.RecipeCard.Lines(woolCard)[1]:find("75%", 1, true), "the chance in the color line")
end
-- Prices: wool on the auction house, thread at the vendor.
ns.DB.SetSeen(2592, 121, 500, time())
listings[2592] = { { 121, 500, false } }
AUCTIONDETONATOR_DB.vendorBuy = AUCTIONDETONATOR_DB.vendorBuy or {}
AUCTIONDETONATOR_DB.vendorBuy[2320] = 10
local plan = ns.Leveling.Plan({ profession = "Tailoring", skill = 150, max = 300, budget = 5000 })
assert(plan.from == 150 and plan.to > 160 and plan.spent <= 5000,
  "route " .. plan.from .. " -> " .. plan.to .. " for " .. plan.spent)
local woolLine, threadLine
for _, line in ipairs(plan.buy) do
  if line.itemID == 2592 then woolLine = line end
  if line.itemID == 2320 then threadLine = line end
end
assert(woolLine and woolLine.where == "ah" and woolLine.qty % 3 == 0, "wool from the auction house")
assert(threadLine and threadLine.where == "vendor", "thread is cheaper at the vendor")
assert(plan.crafts[1] and plan.crafts[1].id == 99001 and plan.crafts[1].count * 3 == woolLine.qty)
local bigger = ns.Leveling.Plan({ profession = "Tailoring", skill = 150, max = 300, budget = 50000 })
assert(bigger.to >= plan.to and bigger.to <= 200, "more gold goes further, never past grey")
assert(ns.Leveling.Plan({ profession = "Tailoring", skill = 150, max = 300, budget = 0 }).to == 150, "no gold, no route")
;(function()
  -- No budget: the cheapest way to the target; it says where it stops when no recipe goes further.
  local full = ns.Leveling.Plan({ profession = "Tailoring", skill = 150, max = 300 })
  assert(full.to >= bigger.to and full.stuck == (full.to < 300), "no budget: as far as recipes go")
  -- A recipe with a cooldown (a daily research): once in the whole route, never while on cooldown.
  local savedRanges = ns.SkillRanges
  ns.SkillRanges = { recipes = {}, cooldown = { [99001] = true } }
  assert(ns.Leveling.CraftLimit(99001) == 1 and ns.Leveling.CraftLimit(99002) == nil, "once per reset")
  local once = ns.Leveling.Plan({ profession = "Tailoring", skill = 150, max = 300 })
  for _, craft in ipairs(once.crafts) do
    assert(craft.id ~= 99001 or craft.count == 1, "a cooldown recipe is crafted once, got " .. craft.count)
  end
  assert(once.limited >= 1, "the route tells about the cooldown recipes")
  C_TradeSkillUI = C_TradeSkillUI or {}
  local savedCD = C_TradeSkillUI.GetRecipeCooldown
  C_TradeSkillUI.GetRecipeCooldown = function(id) if id == 99001 then return 3600, true, 0, 0 end return 0, false, 0, 0 end
  assert(ns.Leveling.CraftLimit(99001) == 0, "on cooldown now: not at all")
  for _, craft in ipairs(ns.Leveling.Plan({ profession = "Tailoring", skill = 150, max = 300 }).crafts) do
    assert(craft.id ~= 99001, "a recipe on cooldown is not in the route")
  end
  C_TradeSkillUI.GetRecipeCooldown = savedCD
  ns.SkillRanges = savedRanges
  -- Selling what you craft: an item that never sold gives nothing back.
  assert(ns.Leveling.ResaleCredit(99999001, 5, 0) == 0, "no sales seen: no credit")
  local sellPlan = ns.Leveling.Plan({ profession = "Tailoring", skill = 150, max = 300, sell = true })
  assert(sellPlan.sell and sellPlan.earned >= 0, "the sell route lists what to sell")
end)()
-- WoW: Forever: the route works before the profession window was ever opened. The game table
-- gives every trainer recipe (what it makes and needs); vendor reagents get the game's price.
do
  local realLatest = ns.DB.GetLatest
  ns.DB.GetLatest = function(itemID)
    if itemID == 2840 then return 60 end -- Copper Bar
    if itemID == 2835 then return 15 end -- Rough Stone
    return nil
  end
  local gameRoute = ns.Leveling.Plan({ profession = "Blacksmithing", skillLine = 164, skill = 1, max = 75, budget = 200000 })
  ns.DB.GetLatest = realLatest
  assert(gameRoute.recipes > 50 and gameRoute.to >= 50, "a blacksmith route from the game table: 1 -> " .. gameRoute.to)
  local stone = false
  for _, line in ipairs(gameRoute.buy) do
    if line.itemID == 2835 and line.where == "ah" then stone = true end
  end
  assert(stone, "rough stone from the auction house (sharpening and grinding stones)")
  for _, craft in ipairs(gameRoute.crafts) do
    assert(craft.name and craft.count > 0, "every craft has a name and a count")
  end
  -- Every reagent priced, 1 to 300: it must stay fast (the game freezes while it runs).
  ns.DB.GetLatest = function() return 100 end
  local started = os.clock()
  local long = ns.Leveling.Plan({ profession = "Blacksmithing", skillLine = 164, skill = 1, max = 300, budget = 10000000 })
  local took = os.clock() - started
  assert(long.to >= 250 and took < 1.5, "1 -> " .. long.to .. " in " .. string.format("%.2f", took) .. " s")
  -- Targets past the rank of now (75, 150, 225, 300): the route goes through the trainer.
  -- Its own function: the main chunk is at its 200 locals.
  ;(function()
  local ranks = ns.Leveling.Ranks()
  assert(ranks[1].cap == 75 and ranks[2].cap == 150 and ranks[2].level == 10 and ranks[4].cap == 300, "the ranks")
  local savedLevel = UnitLevel
  UnitLevel = function() return 60 end
  local through = ns.Leveling.Plan({ profession = "Blacksmithing", skillLine = 164, skill = 60, max = 150, cap = 75 })
  assert(through.to > 75 and through.ranks[1] and through.ranks[1].cap == 150 and through.ranks[1].level == 10,
    "a trainer step for Journeyman, and the route goes on: 60 -> " .. through.to)
  local rows = ns.Leveling.RouteRows(through)
  assert(rows[1].kind == "craft" and rows[1].from == 60 and rows[#rows].to == through.to, "the whole route in order")
  local sawRank, before = false, 0
  for _, row in ipairs(rows) do
    if row.kind == "rank" then sawRank = true assert(before >= 75 - 1, "the trainer step at the cap") end
    if row.kind == "craft" then before = row.to end
  end
  assert(sawRank, "the trainer step is one of the rows")
  UnitLevel = function() return 5 end
  local young = ns.Leveling.Plan({ profession = "Blacksmithing", skillLine = 164, skill = 60, max = 150, cap = 75 })
  assert(young.to <= 75 and young.stuckLevel == 10, "level 5: the route stops at 75, Journeyman needs level 10")
  UnitLevel = savedLevel
  assert(ns.Leveling.Plan({ profession = "Blacksmithing", skillLine = 164, skill = 60, max = 150 }).ranks[1] == nil,
    "no cap given: no trainer step (as before)")
  end)()
  ns.DB.GetLatest = realLatest
end
-- The craft panel next to the profession window (WoW: Forever, Tailoring 46/75, the child line 0/0):
-- the route always shows, each step with its icon, what it uses and up to which skill.
;(function()
  local me = ns.Account.Me()
  local savedProfessions, savedBags = me.professions, me.inventory.bags
  me.professions = { { id = 197, name = "Tailoring", rank = 46, max = 75 } }
  me.inventory.bags = { [2996] = 47, [2320] = 61 }
  tradeSkillOpen = { "Tailoring", 46, 75, childZero = true }
  -- The profession window on the screen (the panel sits beside it).
  local savedProfFrame = ProfessionsFrame
  ProfessionsFrame = CreateFrame("Frame", "ProfessionsFrameForTest", UIParent)
  ProfessionsFrame.CraftingPage = savedProfFrame.CraftingPage
  ProfessionsFrame:Show()
  local open = ns.Crafting.OpenProfession()
  assert(open.skill == 46 and open.max == 75, "the level of the profession, not the 0/0 child line")
  FireGameEvent("TRADE_SKILL_SHOW")
  RunPending()
  local cp = ns.CraftPanel.GetFrame()
  assert(cp and cp:IsShown(), "the craft panel opens with the profession")
  assert(cp.Summary:GetText():find("46", 1, true) and cp.Summary:GetText():find("75", 1, true),
    "a route from 46 to 75: " .. cp.Summary:GetText())
  -- The level list: three parts (orange, yellow, green), each from the cheapest craft; a title row
  -- with the game's arrow starts each part (09/11/2026).
  local data = cp.Steps.data
  assert(data[1] and data[1].header and data[1].color == "orange", "the orange part comes first")
  assert(data[1].text:find(ns.L["CRAFTP_LEVEL_ORANGE"], 1, true), "titled Orange Level Up")
  local order, lastColor, lastCost = { orange = 1, yellow = 2, green = 3 }, 0, nil
  local first
  for _, d in ipairs(data) do
    if d.header then
      assert(order[d.color] > lastColor, "orange, then yellow, then green")
      lastColor, lastCost = order[d.color], nil
    else
      assert(d.color and order[d.color] == lastColor, "a recipe under its color")
      assert(ns.Leveling.ColorAt({}, d.id, 46) == d.color, "the color at skill 46")
      if lastCost and d.cost then
        assert(d.cost >= lastCost, "cheapest first: " .. d.name)
      end
      lastCost = d.cost or lastCost
      if not first and d.routeCount and d.reagents and #d.reagents > 0 then first = d end
    end
  end
  assert(first and first.skillTo, "a recipe of the route knows how far the route crafts it")
  local row
  for i, d in ipairs(data) do if d == first then row = cp.Steps.rows[i] end end
  row = row or cp.Steps.rows[2]
  assert(cp.Steps.rows[1].Header:IsShown() and not cp.Steps.rows[1].Add:IsShown(), "a title row: no +")
  -- The color's title says what the number on the right of each row is (a player took it for the
  -- sale price, 13/11/2026); recipe rows never show it.
  assert(cp.Steps.rows[1].CostHead:IsShown() and cp.Steps.rows[1].CostHead:GetText() == ns.L["CRAFTP_COST_HEAD"],
    "cost per craft over the numbers")
  assert(not row.CostHead:IsShown(), "no cost title on a recipe row")
  do
    local _, _, _, headX = cp.Steps.rows[1].CostHead:GetPoint(1)
    assert(headX <= -(row.Add:GetWidth() + 6), "the cost title ends left of +, over the costs")
  end
  assert(row.Add:IsShown() and row.Uses:GetText():find("|T", 1, true), "+ and the materials as icons")
  -- The cost and the color levels end left of "+" (it covered them, 10/11/2026).
  do
    local _, _, _, untilX = row.Until:GetPoint(1)
    local _, _, _, countX = row.Count:GetPoint(1)
    local addWidth = row.Add:GetWidth()
    assert(untilX <= -(addWidth + 6) and countX <= -(addWidth + 6), "texts left of +: " .. untilX .. " " .. addWidth)
  end
  -- Where it turns yellow, green and grey, in place of "up to".
  assert(row.Until:GetText():find(tostring(first.green), 1, true)
    and row.Until:GetText():find(tostring(first.grey), 1, true), "the color levels: " .. row.Until:GetText())
  -- "+" asks how many (13/11/2026, Furi3nt's idea), with what the route crafts of it written
  -- already; OK sends that many to the Workshop, crafted even when it does not pay (the skill is
  -- the point); Cancel sends nothing.
  do
    assert(ns.CraftPanel.AddToQueue(first) and Asked() and Asked().Box:IsShown(), "+ asks how many")
    assert(Asked().Box:GetText() == tostring(first.routeCount), "the route's number is written already")
    Asked().Cancel:Click()
    assert(not ns.CraftQueue.Has(first.id), "Cancel: nothing sent")
    local told
    ns.CraftPanel.AddToQueue(first, nil, function(crafts) told = crafts end)
    AnswerYes("7")
    local sent = ns.CraftQueue.Get(first.id)
    assert(sent and sent.leveling and told == 7, "OK sends that many, and tells the screen that asked")
    assert(sent.target == ns.CraftQueue.Owned(first.output) + 7 * math.max(1, sent.yield or 1), "7 more to have")
  end
  -- With this recipe alone, how many crafts to the target skill: on every recipe of the list.
  do
    local Lv = ns.Leveling
    -- Orange (a point a craft) from 46 to 50: 4 crafts. Past its grey level: it cannot.
    local range = { Lv.Thresholds({}, first.id) }
    assert(Lv.CraftsToSkill({}, first.id, 46, 46) == 0, "already there: 0")
    assert(Lv.CraftsToSkill({}, first.id, 46, range[3] + 1) == nil, "it turns grey first: no number")
    local n = Lv.CraftsToSkill({}, first.id, 46, math.min(range[3], 75))
    assert(n and n >= math.min(range[3], 75) - 46, "at least a craft a point: " .. tostring(n))
    for _, d in ipairs(data) do
      if not d.header then
        assert(d.target ~= nil and (d.toTarget == nil or d.toTarget >= 0), "every recipe has its own number: " .. d.name)
      end
    end
    assert(first.target and ns.CraftPanel.ToTargetText(first) ~= nil or first.toTarget == 0, "and says it in words")
  end
  -- The quantity: untouched, the Craft button follows the route (its next step, the route's count);
  -- "1", a number, "Maximum" make that many of the picked recipe, never more than the bags allow.
  do
    local P = ns.CraftPanel
    assert(cp.One and cp.Amount and cp.Max, "1, a box and Maximum over the Craft button")
    local picked
    for _, d in ipairs(cp.Steps.data) do if not d.header and d.id == first.id then picked = d end end
    P.Pick(picked)
    P.SetAmount(nil)
    assert(P.Asked(picked) == math.max(1, picked.routeCount or 1), "untouched: what the route crafts")
    P.SetAmount("1")
    assert(P.Asked(picked) == 1 and cp.Amount:GetText() == "1", "1")
    P.SetAmount("12")
    assert(P.Asked(picked) == 12, "a number you typed")
    assert(P.Wanted(picked) <= 12 and P.Wanted(picked) <= P.Asked(picked), "never more than the bags allow")
    P.SetAmount("max")
    assert(P.Asked(picked) == P.Wanted(picked), "Maximum: all the bags allow")
    if P.Wanted(picked) > 0 then
      assert(cp.Craft:IsEnabled() and cp.Craft:GetText() == string.format(ns.L["CRAFTP_CRAFT_NEXT"], picked.name, P.Wanted(picked)),
        "the button says what a click makes")
    else
      assert(not cp.Craft:IsEnabled(), "nothing to make: the button is off")
    end
    P.SetAmount(nil)
  end
  local queued = ns.CraftQueue.Get(first.id)
  assert(queued and queued.leveling and ns.CraftQueue.Has(first.id), "+ puts it in the Workshop")
  local qline
  for _, l in ipairs(ns.CraftQueue.Lines("Tailoring")) do if l.recipeID == first.id then qline = l end end
  assert(qline and qline.leveling and qline.held == nil, "a leveling craft is never held for its profit")
  ns.CraftQueue.Remove(first.id)
  -- First time: beside the profession window, past its profession tabs (WoW: Forever).
  do
    local p1, rel1, rp1, x1 = cp:GetPoint(1)
    assert(p1 == "TOPLEFT" and rel1 ~= UIParent and rp1 == "TOPRIGHT"
      and x1 >= (ns.Compat.IsLegacyAH() and 4 or 50), "beside the window, past its tabs: " .. tostring(x1))
  end
  -- One place for every profession: dragged once, it stays when you switch professions.
  cp:ClearAllPoints()
  cp:SetPoint("CENTER", UIParent, "CENTER", 200, 50)
  cp:Fire("OnHide")
  FireGameEvent("TRADE_SKILL_SHOW") -- another profession, the panel still open
  local point, relative, _, x, y = cp:GetPoint(1)
  assert(point == "CENTER" and (relative == nil or relative == UIParent) and x == 200 and y == 50,
    "the place you dragged it to stays")
  ns.Config.Get("windowPos").AuctionDetonatorCraftPanel = nil
  -- Hover: the recipe, what it uses (with your bags), from which skill to which.
  local lines = {}
  local addLine, addDouble = GameTooltip.AddLine, GameTooltip.AddDoubleLine
  GameTooltip.AddLine = function(_, text) lines[#lines + 1] = text end
  GameTooltip.AddDoubleLine = function(_, left, right) lines[#lines + 1] = left .. " " .. right end
  row:Fire("OnEnter")
  GameTooltip.AddLine, GameTooltip.AddDoubleLine = addLine, addDouble
  local all = table.concat(lines, "\n")
  assert(all:find(string.format(ns.L["CRAFTP_TT_RECIPE"], first.name), 1, true), "the recipe name")
  assert(all:find(string.format(ns.L["CRAFTP_TT_SKILL"], first.count, first.skillFrom, first.skillTo), 1, true),
    "from which skill to which")
  assert(all:find(ns.L["CRAFTP_TT_COST"] .. " " .. (first.cost and ns.Util.FormatMoneyShort(first.cost) or "|cff888888?|r"),
    1, true), "the cost of one craft, named: " .. all)
  -- No materials at all: the route still shows.
  me.inventory.bags = {}
  ns.CraftPanel.Refresh()
  assert(#cp.Steps.data > 0, "the route shows before you buy anything")
  FireGameEvent("TRADE_SKILL_CLOSE")
  tradeSkillOpen = nil
  ProfessionsFrame:Hide()
  ProfessionsFrame = savedProfFrame
  me.professions, me.inventory.bags = savedProfessions, savedBags
end)()
-- The crafting queue (restock), the cooldowns of every alt, "What I Have", the disenchant book and
-- the ledger of the account: engines and screens.
;(function()
  local me = ns.Account.Me()
  local items = ns.DB.GetItems()
  local savedBolt, savedProfessions = items[2996], me.professions
  me.professions = { { id = 197, name = "Tailoring", rank = 46, max = 75 } }
  local Q = ns.CraftQueue
  Q.Clear()
  ns.DB.SetSeen(2996, 500, 10, time()) -- Bolt of Linen Cloth: 5s; it takes 2 Linen Cloth (1s 20c each)
  local info = Q.InfoFor(2963, "Tailoring", 197)
  assert(info and info.output == 2996 and info.reagents[1][1] == 2589, "the recipe as the queue keeps it")
  Q.Add(2963, info, 30)
  local line = Q.Lines("Tailoring")[1]
  assert(line and line.target == 30 and line.crafts == 30 - line.owned and line.pays, "craft until 30 bolts")
  local need = Q.Materials()
  assert(need[2589] == line.crafts * 2, "the materials of the queue")
  ns.DB.SetSeen(2996, 100, 10, time()) -- now a bolt sells for less than its cloth
  line = Q.Lines("Tailoring")[1]
  assert(line.held == "profit" and line.crafts == 0, "only when it pays")
  Q.SetOnlyProfit(false)
  assert(Q.Lines("Tailoring")[1].crafts > 0, "or always, when you say so")
  Q.SetOnlyProfit(true)
  items[2996] = nil
  ns.DB.SetSeen(2996, 500, 10, time())
  -- 13/11/2026 (Furi3nt's idea): the Goblin Workshop is the one place for the crafts you send with
  -- "+". The Professions tab has four sub-tabs (no Queue; Recipes is this branch's), the craft panel
  -- has no Queue tab.
  ns.Tabs.Show("professions")
  local pf = ns.ProfessionsTab.frame
  assert(#ns.ProfessionsTab.MODES == 4 and pf.Queue == nil and ns.ProfessionsTab.MODES[4] == "recipes",
    "four sub-tabs: Level up, Profit, Cooldowns, Recipes")
  ns.ProfessionsTab.SetMode("queue")
  assert(ns.ProfessionsTab.GetMode() == "level" and pf.Level:IsShown(), "the old Queue view opens Level up")
  assert(pf.Workshop and pf.Workshop:GetText() == ns.L["WORK_OPEN_BUTTON"], "the Workshop button on top")
  assert(ns.CraftQueueView == nil, "no Queue view")
  do
    local Win = ns.WorkshopWindow
    local savedAH, savedDo = ns.ahOpen, ns.Workshop.DoCraft()
    ns.Workshop.SetDoCraft(true)
    Win.Show()
    local win = Win.GetFrame()
    local boltTarget = Q.Get(2963).target
    -- A recipe of another profession, and one you have enough of: every recipe you sent is in sight.
    Q.Add(2657, { name = "Smelt Copper", profession = "Mining", output = 2840, yield = 1, reagents = { { 2770, 1 } } }, 10)
    Q.Add(99001, { name = "Wool Bolt Test", profession = "Tailoring", output = 2997, yield = 1, reagents = { { 2592, 3 } } }, 0)
    local function Row(id)
      for _, step in ipairs(Win.CraftRows()) do
        if step.recipeID == id then return step end
      end
    end
    assert(Row(2963) and Row(2657) and Row(99001), "every recipe you sent shows, of any profession")
    -- A title per profession, its recipes under it (13/11/2026, Furi3nt's idea).
    do
      local titles, under, current = {}, {}, nil
      for _, row in ipairs(Win.Rows()) do
        if row.kind == "header" then
          current = row.name
          titles[#titles + 1] = current
        elseif row.kind == "craft" then
          assert(current == row.profession, "a recipe under its profession's title: " .. tostring(row.name))
          under[current] = (under[current] or 0) + 1
        end
      end
      assert(under.Tailoring == 2 and under.Mining == 1, "Tailoring's two recipes together, Mining's one")
      local seen = {}
      for _, name in ipairs(titles) do
        assert(not seen[name], "one title per profession: " .. name)
        seen[name] = true
      end
    end
    assert(Row(99001).idle and Row(99001).count == 0 and not Row(2963).idle, "nothing to craft of it: it stays, idle")
    Win.Refresh()
    assert(win.Clear:IsEnabled() and win.OnlyProfit and win.Buy and win.Mats, "the list's controls are in the Workshop")
    -- A click on a craft: how many you want to have.
    Win.AskTarget(Row(2657))
    assert(Asked() and Asked().Box:IsShown(), "a click asks how many to have")
    AnswerYes("25")
    assert(Q.Get(2657).target == 25, "the new number")
    -- x takes one out.
    Q.Remove(99001)
    assert(not Row(99001), "x takes the recipe out")
    -- Buy materials: only with the auction house open; its run is the Workshop's own.
    ns.ahOpen = false
    Win.UpdateBuy()
    assert(not win.Buy:IsEnabled(), "the auction house closed: Buy waits")
    Win.BuyKey()
    assert(not ns.ShoppingRun.IsActive("queue"), "nothing bought with the auction house closed")
    ns.ahOpen = true
    Win.UpdateBuy()
    assert(win.Buy:IsEnabled() == (#(ns.CraftQueue.ShoppingLines(Q.Lines())) > 0), "open: Buy works when there is something to buy")
    -- Clear all asks first; No keeps the list; Yes empties it and stops the purchase.
    ns.ShoppingRun.Start({ { itemID = 2589, qty = 2, unit = 120 } }, nil, "queue")
    assert(ns.ShoppingRun.IsActive("queue"), "a purchase of the materials is on")
    assert(Win.AskClear() and Asked(), "Clear all asks first")
    Asked().Cancel:Click()
    assert(Q.Has(2963) and Q.Has(2657), "No keeps the list")
    Win.AskClear()
    AnswerYes()
    assert(#Q.Lines() == 0 and not ns.ShoppingRun.IsActive("queue"), "Yes: the Workshop is empty, the purchase stopped")
    assert(Win.AskClear() == nil and not Asked(), "nothing to clear: no question")
    Win.Refresh()
    assert(not win.Clear:IsEnabled(), "an empty list: Clear all is off")
    Q.Add(2963, info, boltTarget)
    ns.ahOpen = savedAH
    ns.Workshop.SetDoCraft(savedDo)
    Win.Hide()
  end
  -- The crafting window: the level route and the Workshop are two tabs of one window (13/11/2026,
  -- Furi3nt's idea). Its "+" sends to the Workshop.
  tradeSkillOpen = { "Tailoring", 46, 75 }
  FireGameEvent("TRADE_SKILL_SHOW")
  RunPending()
  local cp = ns.CraftPanel.GetFrame()
  assert(cp.Mode == nil and cp.Workshop == nil, "no Queue tab of the old kind, no Workshop button at the bottom")
  ns.CraftPanel.SetMode("queue") -- the old name does nothing
  do
    local P, Win = ns.CraftPanel, ns.WorkshopWindow
    local function Button()
      local b = ns.Workshop.GetButton()
      return b ~= nil and b:IsShown()
    end
    cp:Hide()
    P.SetTab("route", true)
    FireGameEvent("TRADE_SKILL_SHOW")
    RunPending()
    assert(cp:IsShown() and P.Tab() == "route" and cp.Tabs:IsShown() and cp.Tabs:GetValue() == "route",
      "with the profession window: the Level route tab")
    assert(cp.RoutePage:IsShown() and not cp.WorkPage:IsShown() and cp.Title:GetText() == ns.L["CRAFTP_TITLE"],
      "its page and its title")
    assert(not Button() and not Win.IsOpen(), "no Workshop button on the route tab")
    -- The Workshop tab: the same window, the Workshop's page and its secure button.
    cp.Tabs.segments[2]:Click()
    assert(P.Tab() == "workshop" and cp.WorkPage:IsShown() and not cp.RoutePage:IsShown(),
      "a click on the tab: the Workshop's page")
    assert(Win.GetFrame() == cp.WorkPage and Win.IsOpen() and cp.Title:GetText() == ns.L["WORK_TITLE"],
      "the Workshop is that page, with its title")
    assert(Button(), "and its button")
    -- The profession window closes: on the Workshop tab the window stays (its button opens the next one).
    FireGameEvent("TRADE_SKILL_CLOSE")
    assert(cp:IsShown() and Win.IsOpen() and Button(), "the Workshop tab stays without the profession window")
    FireGameEvent("TRADE_SKILL_SHOW")
    RunPending()
    assert(P.Tab() == "workshop" and Button(), "the profession opens again: the tab in sight stays")
    -- Back on the route: the button goes. The profession window closes: the window goes with it.
    cp.Tabs.segments[1]:Click()
    assert(P.Tab() == "route" and not Button() and not Win.IsOpen() and cp.RoutePage:IsShown(), "the route tab: no secure button")
    FireGameEvent("TRADE_SKILL_CLOSE")
    assert(not cp:IsShown(), "the route goes with the profession window")
    -- The profession window opens on the tab you picked last.
    FireGameEvent("TRADE_SKILL_SHOW")
    RunPending()
    cp.Tabs.segments[2]:Click()
    cp:Hide()
    assert(not Button() and not cp.WorkPage:IsShown(), "closed: the button goes with the window")
    FireGameEvent("TRADE_SKILL_SHOW")
    RunPending()
    assert(cp:IsShown() and P.Tab() == "workshop" and Button(), "it opens on the tab you used last")
    cp.Tabs.segments[1]:Click()
    FireGameEvent("TRADE_SKILL_CLOSE")
    assert(not cp:IsShown(), "closed with the profession")
    -- /adeto workshop: the same window on the Workshop tab, also with no profession window. You
    -- opened it: it stays on the route tab too. A place we chose is not kept as yours.
    local places = ns.Config.Get("windowPos")
    local savedPlace = type(places) == "table" and places.AuctionDetonatorCraftPanel or nil
    if type(places) == "table" then places.AuctionDetonatorCraftPanel = nil end
    Win.Show()
    assert(cp:IsShown() and Win.IsOpen() and Button(), "the Workshop opens the window on its tab")
    -- A profession window opens under it (the Workshop's button did it): the window does not move
    -- (the next click is on the same button) and the tab stays.
    do
      local point, relative, _, x, y = cp:GetPoint(1)
      local height = cp:GetHeight()
      FireGameEvent("TRADE_SKILL_SHOW")
      RunPending()
      local point2, relative2, _, x2, y2 = cp:GetPoint(1)
      assert(point == point2 and relative == relative2 and x == x2 and y == y2 and height == cp:GetHeight(),
        "an open window stays where it is when a profession opens")
      assert(P.Tab() == "workshop" and Button(), "and on its tab")
    end
    cp.Tabs.segments[1]:Click()
    FireGameEvent("TRADE_SKILL_CLOSE")
    assert(cp:IsShown() and P.Tab() == "route", "a window you opened yourself stays")
    Win.Toggle()
    assert(Win.IsOpen(), "the Workshop command on the route tab: the Workshop tab")
    Win.Toggle()
    assert(not cp:IsShown() and not Button(), "again: it closes")
    places = ns.Config.Get("windowPos")
    if not (ProfessionsFrame and ProfessionsFrame.IsShown and ProfessionsFrame:IsShown()) then
      assert(type(places) ~= "table" or places.AuctionDetonatorCraftPanel == nil, "the middle of the screen is not kept as your place")
    end
    if type(places) == "table" then places.AuctionDetonatorCraftPanel = savedPlace end
    -- A controller: LB / RB change the tab.
    Win.Show()
    P.SetTab("route", true)
    assert(P.Tab() == "route", "the route tab")
    -- As it was for the tests below: the route next to the profession window.
    cp:Hide()
    FireGameEvent("TRADE_SKILL_SHOW")
    RunPending()
    assert(cp:IsShown() and P.Tab() == "route", "the route again")
  end
  do
    local before = Q.Get(2963).target
    assert(ns.CraftPanel.AddToQueue({ id = 2963, name = "Bolt of Linen Cloth", output = 2996, routeCount = 3 }, "Tailoring")
      and Asked().Box:GetText() == "3", "+ in the craft panel asks how many, the route's 3 written")
    AnswerYes()
    assert(Q.Get(2963).target >= before + 3, "OK sends the recipe to the Workshop")
    Q.Get(2963).target = before
  end
  -- Cooldowns: Mooncloth, read from the window, ready in an hour; then ready: the Goblin Gossip says it.
  fakeRecipes[18560] = { learned = true, name = "Mooncloth", maxTrivialLevel = 250, relativeDifficulty = 0 }
  local allIDs = C_TradeSkillUI.GetAllRecipeIDs
  C_TradeSkillUI.GetAllRecipeIDs = function() return { 2963, 99001, 18560 } end
  C_TradeSkillUI.GetRecipeCooldown = function(id) return id == 18560 and 3600 or nil end
  ns.Cooldowns.ReadWindow()
  local cd
  for _, row in ipairs(ns.Cooldowns.All()) do if row.recipeID == 18560 then cd = row end end
  assert(cd and not cd.ready and cd.left > 3500 and cd.name == "Mooncloth", "Mooncloth in an hour")
  me.cooldowns[18560].readyAt = time() - 5
  assert(ns.Cooldowns.Check() == 1 and ns.Cooldowns.Check() == 0, "ready: told once")
  ns.ProfessionsTab.SetMode("cooldowns")
  assert(pf.Cooldowns:IsShown() and #pf.Cooldowns.List.data >= 1, "the Cooldowns sub-tab")
  assert(tonumber(pf.Cooldowns.Ready.Value:GetText()) >= 1 and not pf.Cooldowns.Empty:IsShown(),
    "Cooldowns: the ready count comes from what was read")
  ns.ProfessionsTab.SetMode("level")
  C_TradeSkillUI.GetAllRecipeIDs, C_TradeSkillUI.GetRecipeCooldown = allIDs, nil
  fakeRecipes[18560] = nil
  FireGameEvent("TRADE_SKILL_CLOSE")
  tradeSkillOpen = nil
  -- The ATP tab is gone (0.10.1): no screen, no module.
  assert(ns.ATPTab == nil and ns.WhatIHaveView == nil and ns.DisenchantView == nil and ns.LedgerView == nil,
    "no ATP tab")
  for _, screen in ipairs(ns.Tabs.SCREENS) do assert(screen.id ~= "atp", "no ATP screen") end
  Q.Clear()
  -- Disenchant: a Copper Axe bought for 7s 77c; the button casts on it; the loot goes in the book.
  local savedSpell, savedC_Spell = IsPlayerSpell, C_Spell
  IsPlayerSpell = function(id) return id == 13262 end
  C_Spell = setmetatable({ GetSpellName = function(id) return id == 13262 and "Disenchant" or nil end },
    { __index = savedC_Spell or {} })
  bags[0][9] = { itemID = 2845, stackCount = 1 }
  FireGameEvent("BAG_UPDATE_DELAYED")
  ns.Events.Fire("Bought", { itemID = 2845, quantity = 1, total = 777 })
  local axe
  for _, c in ipairs(ns.Destroy.Candidates()) do if c.itemID == 2845 then axe = c end end
  assert(axe and axe.bag == 0 and axe.slot == 9 and axe.deValue, "the axe can be disenchanted")
  -- Disenchanted by hand: the book still learns it (the spell, then the loot).
  FireGameEvent("UNIT_SPELLCAST_SENT", "player", "", "cast-0", 13262)
  bags[0][9] = nil -- the axe is gone
  fakeLoot = { { link = "|Hitem:10940|h[Strange Dust]|h", name = "Strange Dust", qty = 3 } }
  FireGameEvent("LOOT_OPENED")
  fakeLoot = {}
  local entry = ns.DisenchantLog.Entries()[1]
  assert(entry and entry.itemID == 2845 and entry.source == "AH" and entry.paid == 777, "bought on the AH: 7s 77c")
  assert(entry.mats[1] and entry.mats[1].itemID == 10940 and entry.mats[1].qty == 3, "3 Strange Dust")
  -- By hand, an axe you found: FOUND.
  bags[0][9] = { itemID = 2845, stackCount = 1 }
  FireGameEvent("UNIT_SPELLCAST_SENT", "player", "", "cast-1", 13262)
  bags[0][9] = nil
  fakeLoot = { { link = "|Hitem:10940|h[Strange Dust]|h", name = "Strange Dust", qty = 2 } }
  FireGameEvent("LOOT_OPENED")
  fakeLoot = {}
  local found = ns.DisenchantLog.Entries()[1]
  assert(found ~= entry and found.source == "FOUND" and found.paid == 0, "a found axe")
  -- The dust sells: the gold goes to the oldest disenchant first. Real profit = sold - paid.
  assert(ns.DisenchantLog.OnSold("Strange Dust", 4, 400) == 4, "4 dust matched")
  local n = ns.DisenchantLog.Numbers(entry)
  assert(n.sold == 300 and n.real == 300 - 777, "real profit of the bought axe: " .. n.real)
  assert(ns.DisenchantLog.Numbers(found).sold == 100, "the found one got the 4th dust")
  local dust = { { link = "|Hitem:10940|h[Strange Dust]|h", name = "Strange Dust", qty = 1 } }
  local function HandDisenchant(cast)
    FireGameEvent("UNIT_SPELLCAST_SENT", "player", "", cast, 13262)
  end
  -- A cast left from before (cancelled by moving: no "failed") never blocks the next one by hand.
  local realGetTime, t0 = GetTime, GetTime()
  GetTime = function() return t0 end
  bags[0][9] = { itemID = 2845, stackCount = 1 }
  HandDisenchant("cast-2")
  GetTime = function() return t0 + 60 end
  HandDisenchant("cast-3")
  bags[0][9] = nil
  fakeLoot = dust
  lootedSlots = {}
  FireGameEvent("LOOT_OPENED")
  fakeLoot = {}
  GetTime = realGetTime
  local later = ns.DisenchantLog.Entries()[1]
  assert(later ~= found and later.itemID == 2845, "a cast left from before does not lose the next disenchant")
  assert(#lootedSlots == 0, "by hand: the loot window stays yours")
  -- The item still in the bags when the loot window opens: the one the cast locked.
  bags[0][9] = { itemID = 2845, stackCount = 1, isLocked = true }
  HandDisenchant("cast-4")
  fakeLoot = dust
  FireGameEvent("LOOT_OPENED")
  fakeLoot = {}
  bags[0][9] = nil
  local locked = ns.DisenchantLog.Entries()[1]
  assert(locked ~= later and locked.itemID == 2845, "the locked item is the one disenchanted")
  -- Still there and not locked: the next bag update says which one left.
  bags[0][9] = { itemID = 2845, stackCount = 1 }
  HandDisenchant("cast-5")
  fakeLoot = dust
  FireGameEvent("LOOT_OPENED")
  fakeLoot = {}
  assert(ns.DisenchantLog.Entries()[1] == locked, "not known yet")
  bags[0][9] = nil
  FireGameEvent("BAG_UPDATE_DELAYED")
  local gone = ns.DisenchantLog.Entries()[1]
  assert(gone ~= locked and gone.itemID == 2845 and gone.mats[1].itemID == 10940, "the item that left the bags")
  GoblinWorkshop(me, Q)
  IsPlayerSpell, C_Spell = savedSpell, savedC_Spell
  FireGameEvent("BAG_UPDATE_DELAYED")
  -- The ledger of the account: resale with the sale rate, and the expenses.
  ns.Ledger.Add("bought", "Goblin Test Cloth", 2592, 10, 1000, 0, time() - 3600)
  ns.Ledger.Add("sold", "Goblin Test Cloth", 2592, 10, 2000, 50, time() - 1800, "Bubbledude")
  ns.Ledger.Add("expired", "Goblin Test Cloth", 2592, 10, 0, 50, time() - 900)
  local wool
  for _, row in ipairs(ns.LedgerQuery.Resale(30)) do if row.name == "Goblin Test Cloth" then wool = row end end
  assert(wool and wool.profit == 1000 and wool.rate == 0.5, "resale: +10s, half of the auctions sold")
  local history = ns.LedgerQuery.Item("Goblin Test Cloth")
  assert(history.sold == 10 and history.expiredSince == 1 and ns.LedgerQuery.TopBuyers("Goblin Test Cloth")[1].name == "Bubbledude",
    "the item history and its best buyer")
  ns.Finance.Add("mailOut", 30, time())
  local postage = false
  for _, row in ipairs(ns.LedgerQuery.Expenses(7)) do if row.mail >= 30 then postage = true end end
  assert(postage, "postage in the expenses")
  -- The tooltip: your history of the item, from the ledger of the account.
  local savedBasics = ns.Compat.GetItemBasics
  ns.Compat.GetItemBasics = function(id, ...)
    if id == 2592 then return { name = "Goblin Test Cloth", icon = 134400, quality = 1 } end
    return savedBasics(id, ...)
  end
  local lines = {}
  ns.Tooltip.HistoryLines(2592, lines)
  ns.Compat.GetItemBasics = savedBasics
  local text = ""
  for _, l in ipairs(lines) do text = text .. l[1] .. " " .. l[2] .. "\n" end
  assert(text:find(ns.L["TT_SOLD"], 1, true) and text:find(ns.L["TT_BOUGHT"], 1, true)
    and text:find(ns.L["TT_SALE_RATE"], 1, true) and text:find("50%", 1, true), "sold, bought, 50% sale rate: " .. text)
  -- Shift over a stack of 20: every price for the 20.
  local shiftLines = ns.Tooltip.BuildLines(2589, 20, true, true)
  assert(shiftLines[1][1] == string.format(ns.L["TT_AH_STACK"], 20)
    and shiftLines[1][2] == ns.Util.FormatMoney(ns.DB.GetLatest(2589) * 20), "Shift: the AH price of the stack")
  items[2996], me.professions = savedBolt, savedProfessions
end)()
-- The queue opens intermediates (12/11/2026): a recipe put in the queue brings the materials the
-- account makes for less than they cost to buy (bolts for a cloak, and the linen an alt makes for
-- the bolts), as many as it needs, two levels at most, no cooldown recipe, never a cycle. Taking the
-- recipe out takes them out too.
;(function()
  local me = ns.Account.Me()
  local store, items, Q, L = ns.Account.Store(), ns.DB.GetItems(), ns.CraftQueue, ns.L
  local saved = { recipes = {}, items = {}, bags = me.inventory.bags, bank = me.inventory.bank,
    professions = me.professions }
  for _, id in ipairs({ 2963, 99101, 99105, 18560, 99211, 99212 }) do saved.recipes[id] = me.recipes[id] end
  for _, id in ipairs({ 2589, 2996, 2320, 99102, 99104, 99201, 99202 }) do saved.items[id] = items[id] end
  me.professions = { { id = 197, name = "Tailoring", rank = 150, max = 225 } }
  me.inventory.bags, me.inventory.bank = { [2996] = 1 }, {}
  Q.Clear()
  -- The cloak takes 3 bolts and a thread; a bolt takes 2 linen; an alt makes linen from an ore;
  -- you make the ore (a third level: never); Mooncloth (a cooldown) would make the thread.
  me.recipes[99101] = { p = "Tailoring", n = "Test Cloak", learned = true, o = 99102, qn = 1, r = { { 2996, 3 }, { 2320, 1 } } }
  me.recipes[2963] = { p = "Tailoring", n = "Bolt of Linen Cloth", learned = true, o = 2996, qn = 1, r = { { 2589, 2 } } }
  me.recipes[99105] = { p = "Tailoring", n = "Test Ore", learned = true, o = 99104, qn = 1, r = { { 2320, 1 } } }
  me.recipes[18560] = { p = "Tailoring", n = "Mooncloth", learned = true, o = 2320, qn = 1, r = { { 2589, 1 } } }
  store.chars["Test-Linenalt"] = { name = "Linenalt", professions = { { id = 197, name = "Tailoring", rank = 300, max = 300 } },
    recipes = { [99103] = { p = "Tailoring", n = "Test Linen", learned = true, o = 2589, qn = 1, r = { { 99104, 1 } } } } }
  ns.Crafting.RecipesChanged()
  local now = time()
  for id, price in pairs({ [99102] = 5000, [2996] = 500, [2589] = 100, [2320] = 10, [99104] = 10 }) do
    items[id] = nil
    ns.DB.SetSeen(id, price, 10, now)
  end
  assert(Q.OpenIntermediates() == true, "intermediates: on by default")
  local function LineOf(id)
    for _, line in ipairs(Q.Lines()) do if line.recipeID == id then return line end end
  end
  Q.Add(99101, Q.InfoFor(99101, "Tailoring"), Q.Owned(99102) + 2)
  local cloak, bolt, linen = LineOf(99101), LineOf(2963), LineOf(99103)
  assert(cloak and cloak.crafts == 2, "two cloaks")
  assert(bolt and bolt.crafts == 6 - ns.Inventory.Split(2996) and bolt.forNames == "Test Cloak" and bolt.on == nil,
    "the bolts for the cloaks, net of what this character has: " .. tostring(bolt and bolt.crafts))
  assert(linen and linen.crafts == math.max(0, bolt.crafts * 2 - ns.Inventory.Split(2589)) and linen.on == "Linenalt"
    and linen.forNames == "Bolt of Linen Cloth", "the linen for the bolts, on the alt")
  assert(not Q.Has(99105), "two levels at most: the ore is bought")
  assert(not Q.Has(18560), "no cooldown recipe in the chain")
  local ah, vendor = Q.ShoppingLines(Q.Lines())
  for _, list in ipairs({ ah, vendor }) do
    for _, buy in ipairs(list) do assert(buy.itemID ~= 2996, "the bolts are made, not bought") end
  end
  -- The Goblin Workshop (the one place of the queue since v0.21.35) says what each one is for, and
  -- where it is made.
  local Win = ns.WorkshopWindow
  local savedDo = ns.Workshop.DoCraft()
  ns.Workshop.SetDoCraft(true)
  Win.Show()
  local win = Win.GetFrame()
  Win.Refresh()
  local saw = {}
  for i, step in ipairs(win.List.data) do
    local row = win.List.rows[i]
    if row and row:IsShown() and step.kind == "craft" then saw[step.recipeID] = row.Name:GetText() end
  end
  assert(saw[2963] and saw[2963]:find(string.format(L["QUEUE_FOR"], "Test Cloak"), 1, true), "for the cloak: " .. tostring(saw[2963]))
  assert(saw[99103] and saw[99103]:find(string.format(L["QUEUE_ON"], "Linenalt"), 1, true), "on the alt: " .. tostring(saw[99103]))
  -- "alt" only for a recipe an alt knows. A recipe nobody of the account knows (the level route queues
  -- the trainer recipes still to learn) says "learn", and its tooltip where (19/11/2026, Jamil: five
  -- Alchemy recipes of the route showed as "alt", "Another character knows this recipe", and no
  -- character of his knew them).
  do
    local LEARN = 2386 -- a Tailoring recipe of the game table, taught by a trainer
    assert(ns.SkillRanges.recipes[LEARN] and ns.SkillRanges.recipes[LEARN][7] == 0 and not me.recipes[LEARN]
      and #ns.Crafting.Knowers(LEARN) == 0, "a trainer recipe nobody knows")
    local info = Q.InfoFor(LEARN, "Tailoring")
    Q.Add(LEARN, info, Q.Owned(info.output) + 2)
    local line = LineOf(LEARN)
    assert(line and line.crafts == 2 and line.on == nil, "queued, and no alt makes it")
    assert(LineOf(99103).on == "Linenalt" and LineOf(2963).on == nil, "the alt's recipe: on the alt; yours: on nobody")
    Win.Refresh()
    local rows = {}
    for i, step in ipairs(win.List.data) do
      local row = win.List.rows[i]
      if row and row:IsShown() and step.kind == "craft" then rows[step.recipeID] = row end
    end
    assert(rows[LEARN] and rows[LEARN].Info:GetText():find(L["WORK_LEARN"], 1, true)
      and not rows[LEARN].Info:GetText():find(L["WORK_ALT"], 1, true), "nobody knows it: learn, not alt: " .. tostring(rows[LEARN] and rows[LEARN].Info:GetText()))
    assert(rows[99103] and rows[99103].Info:GetText():find(L["WORK_ALT"], 1, true), "an alt knows it: alt")
    assert(rows[2963] and not rows[2963].Info:GetText():find(L["WORK_LEARN"], 1, true)
      and not rows[2963].Info:GetText():find(L["WORK_ALT"], 1, true), "you know it: neither")
    local function Tip(row)
      local lines = {}
      local addLine, addDouble, setText = GameTooltip.AddLine, GameTooltip.AddDoubleLine, GameTooltip.SetText
      GameTooltip.AddLine = function(_, text) lines[#lines + 1] = text end
      GameTooltip.AddDoubleLine = function(_, text) lines[#lines + 1] = text end
      GameTooltip.SetText = function(_, text) lines[#lines + 1] = text end
      row:Fire("OnEnter")
      GameTooltip.AddLine, GameTooltip.AddDoubleLine, GameTooltip.SetText = addLine, addDouble, setText
      return table.concat(lines, "\n")
    end
    local at = ns.Leveling.LearnLevel(LEARN, ns.SkillRanges.recipes[LEARN][2])
    local tip = Tip(rows[LEARN])
    assert(tip:find(L["RCARD_NOT_KNOWN"], 1, true) and tip:find(string.format(L["RCARD_LEARN_TRAINER"], at), 1, true)
      and not tip:find(L["WORK_NOT_YOURS"], 1, true), "its tooltip: not learned, the trainer and the skill: " .. tip)
    -- A trainer showed it at another skill: that one.
    local levels = ns.Account.Store().trainerLevels
    local savedLevel = levels and levels[LEARN]
    ns.Account.Store().trainerLevels = levels or {}
    ns.Account.Store().trainerLevels[LEARN] = 37
    assert(Tip(rows[LEARN]):find(string.format(L["RCARD_LEARN_TRAINER"], 37), 1, true), "the skill the trainer showed")
    ns.Account.Store().trainerLevels[LEARN] = savedLevel
    tip = Tip(rows[99103])
    assert(tip:find(L["WORK_NOT_YOURS"], 1, true) and not tip:find(L["RCARD_NOT_KNOWN"], 1, true), "the alt's: another character knows it")
    -- A recipe taught by an item no vendor sells, and one the game table does not have.
    local lines = Win.LearnLines({ recipeID = 99999901 })
    assert(#lines == 1 and lines[1] == L["RCARD_NOT_KNOWN"], "not in the game table: only that it is not learned")
    -- Who teaches it and where, once a trainer you opened showed it.
    local account = ns.Account.Store()
    local savedTrainers, savedOf = account.trainers, account.trainerOf
    account.trainerLevels[LEARN] = 37
    account.trainers = { [4400] = { name = "Tailor Tess", zone = "Orgrimmar", subzone = "The Drag", faction = ns.Compat.GetFaction(), seen = 1 } }
    account.trainerOf = { [LEARN] = { [4400] = true } }
    tip = Tip(rows[LEARN])
    assert(tip:find(string.format(L["LEARN_FROM"], "Tailor Tess", "Orgrimmar - The Drag", 37), 1, true)
      and tip:find(L["RCARD_NOT_KNOWN"], 1, true), "its tooltip: who teaches it, where and at what skill: " .. tip)
    account.trainerLevels[LEARN], account.trainers, account.trainerOf = savedLevel, savedTrainers, savedOf
    Q.Remove(LEARN)
    Win.Refresh()

    -- The whole route to the Workshop, in one go (19/11/2026, Jamil: "import the whole route"): each
    -- recipe with the crafts the route makes of it, no question asked; sent again, nothing doubles.
    local Panel = ns.CraftPanel
    local asked = 0
    local realChoice = ns.Dialogs.Choice
    ns.Dialogs.Choice = function(...) asked = asked + 1 return realChoice(...) end
    local SECOND = 2385 -- another Tailoring recipe of the game table
    local second, vests = Q.InfoFor(SECOND, "Tailoring"), Q.InfoFor(LEARN, "Tailoring")
    assert(second and second.output and not Q.Has(SECOND) and not Q.Has(LEARN), "two recipes that are not in the Workshop")
    local plan = { crafts = {
      { id = SECOND, name = "Second", count = 4, order = 1, output = second.output },
      { id = LEARN, name = "Test Vest", count = 3, order = 2, output = vests.output },
      { id = SECOND, name = "Second", count = 2, order = 3, output = second.output }, -- the same recipe later in the route
      { id = 99105, name = "Test Ore", count = 0, order = 4, output = 99104 }, -- nothing to craft of it
    }, ranks = { { cap = 150, level = 10, at = 50, order = 2.5 } } }
    assert(Panel.SendRoute(plan, "Tailoring") == 2, "two recipes of the route sent")
    assert(asked == 0, "no question per recipe")
    local first, vest = Q.Get(SECOND), Q.Get(LEARN)
    assert(first and first.leveling and first.target == Q.Owned(second.output) + 6 * math.max(1, second.yield or 1),
      "both steps of the same recipe: " .. tostring(first and first.target))
    assert(vest and vest.leveling and vest.target == Q.Owned(vests.output) + 3 * math.max(1, vests.yield or 1)
      and vest.profession == "Tailoring", "the recipe still to learn goes too")
    assert(not Q.Has(99105), "a step with no crafts is not sent")
    assert(LineOf(SECOND).crafts == 6 and LineOf(LEARN).crafts == 3, "the Workshop crafts what the route crafts")
    assert(Panel.SendRoute(plan, "Tailoring") == 2 and Q.Get(SECOND).target == first.target and Q.Get(LEARN).target == vest.target,
      "sent again: nothing doubles")
    -- Another profession's route and a recipe you put there yourself stay as they are.
    Q.Add(99301, { name = "Other Route", profession = "Alchemy", output = 99302, yield = 1, reagents = { { 2589, 1 } }, leveling = true }, 5)
    Q.Add(99105, Q.InfoFor(99105, "Tailoring"), Q.Owned(99104) + 50)
    local shorter = { crafts = { { id = SECOND, name = "Second", count = 1, order = 1, output = second.output },
      { id = 99105, name = "Test Ore", count = 2, order = 2, output = 99104 } } }
    assert(Panel.SendRoute(shorter, "Tailoring") == 2, "a new route")
    assert(not Q.Has(LEARN), "the recipe of the old route that is not in the new one leaves")
    assert(Q.Get(SECOND).target == Q.Owned(second.output) + math.max(1, second.yield or 1), "a recipe of both: what the new route crafts")
    assert(Q.Get(99105).target == Q.Owned(99104) + 50 and not Q.Get(99105).leveling, "your own higher target stays yours")
    assert(Q.Has(99301) and Q.Get(99301).target == 5, "another profession's route is not touched")
    assert(Q.Has(99101) and Q.Has(2963), "nor what you put in the Workshop yourself, with what it brought")
    assert(Panel.SendRoute({ crafts = {} }, "Tailoring") == 0 and Q.Has(SECOND), "an empty route sends nothing and takes nothing out")
    assert(Panel.SendRoute(nil, "Tailoring") == 0, "no route: nothing")
    -- The button of the Level up screen: under Buy, in both views of the list.
    local pf = ns.ProfessionsTab.frame
    assert(pf.Run.ToWorkshop and pf.RouteToQueue == pf.Run.ToWorkshop and pf.Run.ToWorkshop:GetText() == L["PROF_ROUTE_TO_QUEUE"],
      "the button that sends the route to the Workshop")
    local _, anchor, side = pf.Run.ToWorkshop:GetPoint(1)
    assert(anchor == pf.Run.Buy and side == "BOTTOMLEFT", "right under Buy")
    ns.Dialogs.Choice = realChoice
    Q.Remove(99301)
    Q.Remove(99105)
    Q.Remove(SECOND)
    Win.Refresh()
  end
  -- Out with the cloak: out with what it brought.
  Q.Remove(99101)
  assert(not Q.Has(2963) and not Q.Has(99103), "the intermediates leave with their recipe")
  -- A line you put there yourself stays (with your own target); the cloak only raises it.
  Q.Add(2963, Q.InfoFor(2963, "Tailoring"), 5)
  Q.Add(99101, Q.InfoFor(99101, "Tailoring"), Q.Owned(99102) + 2)
  bolt = LineOf(2963)
  assert(bolt.target == 5 + 6 and bolt.forNames == "Test Cloak", "your bolts and the cloak's: " .. bolt.target)
  Q.Remove(99101)
  bolt = LineOf(2963)
  assert(bolt and bolt.target == 5 and bolt.forNames == nil, "your bolts stay, the cloak's are gone")
  assert(Q.Has(99103) and Q.Get(99103).feeds[2963], "the linen is for your bolts (they brought it)")
  -- The target you type on an intermediate is the whole line (the cloak's part stays the cloak's).
  Q.Add(99101, Q.InfoFor(99101, "Tailoring"), Q.Owned(99102) + 2)
  local typed = LineOf(99103).target + 3
  Q.SetTarget(99103, typed)
  assert(Q.Get(99103).target == 3 and not Q.Get(99103).auto, "3 linen of your own: " .. Q.Get(99103).target)
  assert(LineOf(99103).target == typed, "the line shows what you typed")
  Q.Clear()
  -- The box off (in the Workshop): only the recipe itself.
  win.Intermediates:Click()
  assert(Q.OpenIntermediates() == false, "the box turns it off")
  Q.Add(99101, Q.InfoFor(99101, "Tailoring"), Q.Owned(99102) + 2)
  assert(Q.Has(99101) and not Q.Has(2963), "off: no intermediates")
  win.Intermediates:Click()
  assert(Q.OpenIntermediates() == true, "on again")
  Win.Hide()
  ns.Workshop.SetDoCraft(savedDo)
  Q.Clear()
  -- Never a cycle: A is made from B, B (four at a time) from A; each is cheaper made than bought.
  me.recipes[99211] = { p = "Tailoring", n = "Test A", learned = true, o = 99201, qn = 1, r = { { 99202, 1 } } }
  me.recipes[99212] = { p = "Tailoring", n = "Test B", learned = true, o = 99202, qn = 4, r = { { 99201, 1 } } }
  ns.Crafting.RecipesChanged()
  for _, id in ipairs({ 99201, 99202 }) do
    items[id] = nil
    ns.DB.SetSeen(id, 1000, 10, now)
  end
  Q.Add(99211, Q.InfoFor(99211, "Tailoring"), Q.Owned(99201) + 2)
  assert(Q.Has(99212) and Q.Get(99212).feeds[99211] and not Q.Get(99211).feeds, "B for A, and A not for B")
  Q.Add(99212, Q.InfoFor(99212, "Tailoring"), 4)
  assert(not Q.Get(99211).feeds, "B put in by hand: A still is not made for it")
  assert(#Q.Lines() == 2, "the lines come out (no endless loop)")
  Q.Clear()
  -- Back as it was.
  store.chars["Test-Linenalt"] = nil
  for _, id in ipairs({ 2963, 99101, 99105, 18560, 99211, 99212 }) do me.recipes[id] = saved.recipes[id] end
  for _, id in ipairs({ 2589, 2996, 2320, 99102, 99104, 99201, 99202 }) do items[id] = saved.items[id] end
  ns.Crafting.RecipesChanged()
  me.inventory.bags, me.inventory.bank, me.professions = saved.bags, saved.bank, saved.professions
  ns.ProfessionsTab.SetMode("level")
end)()
-- The queue and its intermediates, counted once (review of 12/11/2026): the bolts an alt holds (or
-- that are on the auction house) are not here for the cloak, so they are made; the totals never
-- count a bolt twice (the cloak's cost already prices it); "+" on an intermediate makes it yours.
;(function()
  local me = ns.Account.Me()
  local store, items, Q = ns.Account.Store(), ns.DB.GetItems(), ns.CraftQueue
  local saved = { recipes = { [99101] = me.recipes[99101], [2963] = me.recipes[2963] }, items = {},
    bags = me.inventory.bags, bank = me.inventory.bank, professions = me.professions }
  for _, id in ipairs({ 2589, 2996, 2320, 99102 }) do saved.items[id] = items[id] end
  me.professions = { { id = 197, name = "Tailoring", rank = 150, max = 225 } }
  me.inventory.bags, me.inventory.bank = { [2996] = 1 }, {}
  Q.Clear()
  me.recipes[99101] = { p = "Tailoring", n = "Test Cloak", learned = true, o = 99102, qn = 1, r = { { 2996, 3 }, { 2320, 1 } } }
  me.recipes[2963] = { p = "Tailoring", n = "Bolt of Linen Cloth", learned = true, o = 2996, qn = 1, r = { { 2589, 2 } } }
  -- 20 bolts on an alt: the account has them, this character cannot craft with them now.
  store.chars["Test-Boltalt"] = { key = "Test-Boltalt", name = "Boltalt", inventory = { bags = { [2996] = 20 }, bank = {} } }
  ns.Crafting.RecipesChanged()
  for id, price in pairs({ [99102] = 5000, [2996] = 500, [2589] = 100, [2320] = 10 }) do
    items[id] = nil
    ns.DB.SetSeen(id, price, 10, time())
  end
  local function LineOf(id)
    for _, line in ipairs(Q.Lines()) do if line.recipeID == id then return line end end
  end
  local mine = ns.Inventory.Split(2996)
  assert(mine < 6 and Q.Owned(2996) >= mine + 20, "the bolts: a few here, 20 on the alt")
  Q.Add(99101, Q.InfoFor(99101, "Tailoring"), Q.Owned(99102) + 2)
  local cloak, bolt = LineOf(99101), LineOf(2963)
  assert(cloak.crafts == 2 and bolt and bolt.crafts == 6 - mine,
    "the cloak's bolts, net of what this character has: " .. tostring(bolt and bolt.crafts))
  local ah, vendor = Q.ShoppingLines(Q.Lines())
  for _, list in ipairs({ ah, vendor }) do
    for _, buy in ipairs(list) do assert(buy.itemID ~= 2996, "the bolts are made, not bought") end
  end
  local _, cost, profit = Q.Materials(Q.Lines())
  assert(cost == cloak.crafts * cloak.cost and profit == cloak.crafts * cloak.profit,
    "the totals: the cloaks only (their cost has the bolts): " .. cost .. " " .. profit)
  -- "+" on the bolts (an intermediate the queue added): a line of yours, with the default target.
  Q.Add(2963, Q.InfoFor(2963, "Tailoring"))
  assert(Q.Get(2963).target == Q.DEFAULT_TARGET and not Q.Get(2963).auto and Q.Get(2963).feeds[99101],
    "yours now, still for the cloak: " .. tostring(Q.Get(2963).target))
  -- Your own target counts the whole account; the cloak's part comes on top.
  Q.Add(2963, Q.InfoFor(2963, "Tailoring"), Q.Owned(2996) + 3)
  bolt = LineOf(2963)
  assert(bolt.crafts == 3 + 6, "3 of yours and the cloak's 6: " .. bolt.crafts)
  _, cost, profit = Q.Materials(Q.Lines())
  assert(cost == cloak.crafts * cloak.cost + 3 * bolt.cost and profit == cloak.crafts * cloak.profit + 3 * bolt.profit,
    "the totals: the cloaks and your 3 bolts: " .. cost .. " " .. profit)
  Q.Remove(99101)
  assert(Q.Has(2963) and LineOf(2963).crafts == 3, "the cloak gone: your bolts stay")
  Q.Clear()
  store.chars["Test-Boltalt"] = nil
  for _, id in ipairs({ 99101, 2963 }) do me.recipes[id] = saved.recipes[id] end
  for _, id in ipairs({ 2589, 2996, 2320, 99102 }) do items[id] = saved.items[id] end
  ns.Crafting.RecipesChanged()
  me.inventory.bags, me.inventory.bank, me.professions = saved.bags, saved.bank, saved.professions
end)()
-- Restock rules per recipe (12/11/2026): "only when it pays at least X" (empty: the Only when it pays
-- box) and "at most N crafts at a time", set on the queue's row. A leveling line ignores the minimum.
;(function()
  local me = ns.Account.Me()
  local items, Q, L = ns.DB.GetItems(), ns.CraftQueue, ns.L
  local savedBolt, savedItems = me.recipes[2963], { [2589] = items[2589], [2996] = items[2996] }
  local savedProfessions = me.professions
  me.professions = { { id = 197, name = "Tailoring", rank = 150, max = 225 } }
  me.recipes[2963] = { p = "Tailoring", n = "Bolt of Linen Cloth", learned = true, o = 2996, qn = 1, r = { { 2589, 2 } } }
  ns.Crafting.RecipesChanged()
  for id, price in pairs({ [2996] = 500, [2589] = 100 }) do
    items[id] = nil
    ns.DB.SetSeen(id, price, 10, time())
  end
  Q.Clear()
  Q.Add(2963, Q.InfoFor(2963, "Tailoring"), Q.Owned(2996) + 10)
  local function Bolt()
    for _, line in ipairs(Q.Lines()) do if line.recipeID == 2963 then return line end end
  end
  local profit = Bolt().profit
  assert(profit and profit > 0 and Bolt().crafts == 10 and not Bolt().held, "ten bolts, each pays " .. tostring(profit))
  Q.SetRules(2963, profit + 1, nil)
  assert(Bolt().held == "minimum" and Bolt().crafts == 0 and Bolt().minProfit == profit + 1, "under the minimum: held")
  Q.SetRules(2963, profit, nil)
  assert(not Bolt().held and Bolt().crafts == 10, "at the minimum: made")
  Q.SetRules(2963, nil, 4)
  assert(Bolt().crafts == 4 and Bolt().capped and Bolt().maxRun == 4 and not Bolt().minProfit, "at most 4 at a time")
  -- A leveling line ignores the minimum (the skill is the point), not the most at a time.
  Q.Get(2963).leveling = true
  Q.SetRules(2963, profit + 1, 3)
  assert(not Bolt().held and Bolt().crafts == 3, "leveling: no minimum, 3 at a time")
  Q.Get(2963).leveling = nil
  -- The rules stay when the recipe is added again.
  Q.Add(2963, Q.InfoFor(2963, "Tailoring"))
  assert(Q.Get(2963).minProfit == profit + 1 and Q.Get(2963).maxRun == 3, "kept on a new Add")
  Q.SetRules(2963, nil, nil)
  assert(not Q.Get(2963).minProfit and not Q.Get(2963).maxRun and Bolt().crafts == 10, "no rules: as before")
  -- On the screen (the Goblin Workshop, the one place of the queue since v0.21.35): the row's Rules
  -- button asks the minimum (gold), then the most at a time.
  local Win = ns.WorkshopWindow
  local savedDo = ns.Workshop.DoCraft()
  ns.Workshop.SetDoCraft(true)
  Win.Show()
  local win = Win.GetFrame()
  local function BoltRow()
    Win.Refresh()
    for i, step in ipairs(win.List.data) do if step.recipeID == 2963 then return win.List.rows[i] end end
  end
  local row = BoltRow()
  assert(row and row.Rules and row.Rules:IsShown(), "a Rules button on the row")
  row.Rules:Click()
  local mf = ns.Dialogs.moneyFrame
  assert(mf and mf:IsShown(), "it asks the minimum profit")
  mf.Money:SetCopper(250)
  mf.Accept:Click()
  assert(Asked() and Asked().Box:IsShown(), "then the most at a time")
  AnswerYes("6")
  assert(Q.Get(2963).minProfit == 250 and Q.Get(2963).maxRun == 6, "both rules set from the row")
  Q.SetRules(2963, profit + 1, 6)
  row = BoltRow()
  assert(row.Info:GetText():find(L["QUEUE_HELD_MIN"], 1, true), "held under the minimum: " .. row.Info:GetText())
  -- The Rules control is a small gear (13/11/2026: the word covered the count): no text, 16 px,
  -- left of the "x"; the count ends left of it. Gold with rules of its own, grey without.
  do
    assert((row.Rules:GetText() or "") == "" and row.Rules:GetWidth() == 16 and row.Rules:GetHeight() == 16,
      "the gear: no text, 16 px")
    local _, anchor, side, x = row.Rules:GetPoint(1)
    assert(anchor == row.Remove and side == "LEFT" and x < 0, "the gear is left of the x")
    _, anchor, side, x = row.Info:GetPoint(1)
    assert(anchor == row.Rules and side == "LEFT" and x < 0, "the count ends left of the gear")
    local r, g, b = row.Rules.Icon:GetVertexColor()
    assert(r == 1 and g > 0.8 and b == 0, "rules of its own: the gear in gold")
    -- Every word the count can say fits its place (6 px a letter in this client, more than the game).
    for _, key in ipairs({ "QUEUE_HELD_MIN", "QUEUE_HELD", "WORK_ALT", "WORK_LEARN" }) do
      local letters = #(L[key]:gsub("[\128-\191]", "")) -- letters, not bytes (Cyrillic, accents)
      assert(letters * 6 <= row.Info:GetWidth(), "the count's place fits " .. key .. ": " .. L[key])
    end
    -- The tooltip: what it does and the rules set now.
    local lines = {}
    local addLine, setText = GameTooltip.AddLine, GameTooltip.SetText
    GameTooltip.AddLine = function(_, text) lines[#lines + 1] = text end
    GameTooltip.SetText = function(_, text) lines[#lines + 1] = text end
    row.Rules:Fire("OnEnter")
    GameTooltip.AddLine, GameTooltip.SetText = addLine, setText
    local tip = table.concat(lines, "\n")
    assert(tip:find(L["QUEUE_RULES_TIP"], 1, true) and tip:find(string.format(L["QUEUE_RULE_MAX"], 6), 1, true),
      "the tooltip says what it does and the rules now: " .. tip)
  end
  -- A new minimum, then Cancel on the most at a time: the minimum is kept, the most at a time as it was.
  row.Rules:Click()
  mf.Money:SetCopper(400)
  mf.Accept:Click()
  Asked().Cancel:Click()
  assert(Q.Get(2963).minProfit == 400 and Q.Get(2963).maxRun == 6, "the minimum kept: " .. tostring(Q.Get(2963).minProfit))
  row = BoltRow()
  -- Empty answers: no rules.
  row.Rules:Click()
  for _, box in ipairs(mf.Money.boxes) do box:SetText("") end
  mf.Accept:Click()
  AnswerYes("")
  assert(not Q.Get(2963).minProfit and not Q.Get(2963).maxRun, "empty: no rules")
  do
    row = BoltRow()
    local r, g, b = row.Rules.Icon:GetVertexColor()
    assert(r == g and g == b and r < 1, "no rules: the gear in grey")
    local lines = {}
    local addLine = GameTooltip.AddLine
    GameTooltip.AddLine = function(_, text) lines[#lines + 1] = text end
    row.Rules:Fire("OnEnter")
    GameTooltip.AddLine = addLine
    assert(table.concat(lines, "\n"):find(L["QUEUE_RULES_NONE"], 1, true), "no rules: the tooltip says none")
  end
  -- The materials: what the alts have shows next to each one; the box Use what my alts have (the
  -- Level up's setting) takes it off the list.
  local store = ns.Account.Store()
  store.chars["Test-Clothalt"] = { key = "Test-Clothalt", name = "Clothalt", inventory = { bags = { [2589] = 46 }, bank = {} } }
  ns.Config.Set("craftUseAlts", false)
  Q.SetTarget(2963, Q.Owned(2996) + 200) -- 400 cloth: more than this character has
  Win.Refresh()
  local function ClothLine()
    for _, text in ipairs(Win.MaterialLines()) do
      if text:find(ns.Search.NameOf(2589) or "item:2589", 1, true) then return text end
    end
  end
  local onAlts = ns.Inventory.OnAlts(2589)
  assert(onAlts >= 46, "the alts have the cloth: " .. onAlts)
  local cloth = ClothLine()
  assert(cloth and cloth:find("(" .. string.format(L["QUEUE_ALTS_SHORT"], onAlts) .. ")", 1, true),
    "what the alts have: " .. tostring(cloth))
  local ah = Q.ShoppingLines(Q.Lines())
  local before = ah[1] and ah[1].qty or 0
  assert(not win.UseAlts:GetChecked(), "the box off by default")
  win.UseAlts:Click()
  assert(ns.Config.Get("craftUseAlts") == true and win.UseAlts:GetChecked(), "the box is the Level up's setting")
  ah = Q.ShoppingLines(Q.Lines())
  assert((ah[1] and ah[1].qty or 0) == math.max(0, before - onAlts), "the alts' cloth comes off the list")
  win.UseAlts:Click()
  assert(ns.Config.Get("craftUseAlts") == false, "off again")
  store.chars["Test-Clothalt"] = nil
  Win.Hide()
  ns.Workshop.SetDoCraft(savedDo)
  Q.Clear()
  me.recipes[2963], me.professions = savedBolt, savedProfessions
  for _, id in ipairs({ 2589, 2996 }) do items[id] = savedItems[id] end
  ns.Crafting.RecipesChanged()
  ns.ProfessionsTab.SetMode("level")
end)()
-- The Cooldowns view crafts (12/11/2026): a ready cooldown of this character has a Craft button
-- while its profession window is open ("Open Tailoring" while it is not), one craft per click; an
-- alt's has none. Each row shows what one craft is worth (after the cut), "?" without a price.
;(function()
  local me = ns.Account.Me()
  local store, items, CD, L = ns.Account.Store(), ns.DB.GetItems(), ns.Cooldowns, ns.L
  local savedCooldowns, savedRecipe, savedCraft = me.cooldowns, me.recipes[18560], C_TradeSkillUI.CraftRecipe
  local savedItems = { [14342] = items[14342], [14256] = items[14256] }
  me.cooldowns = { [18560] = { name = "Mooncloth", profession = "Tailoring", readyAt = 0, told = true } }
  me.recipes[18560] = { p = "Tailoring", n = "Mooncloth", learned = true, o = 14342, qn = 1, r = { { 14256, 2 } } }
  store.chars["Test-CdAlt"] = { name = "Cdalt", professions = { { id = 171, name = "Alchemy", rank = 300, max = 300 } },
    recipes = { [17187] = { p = "Alchemy", n = "Transmute: Arcanite", learned = true, o = 12360, qn = 1, r = { { 99301, 1 } } } },
    cooldowns = { [17187] = { name = "Transmute: Arcanite", profession = "Alchemy", readyAt = 0, told = true },
      [11479] = { name = "Transmute: Iron to Gold", profession = "Alchemy", readyAt = time() + 3600, told = true } } }
  ns.Crafting.RecipesChanged()
  for id, price in pairs({ [14342] = 50000, [14256] = 5000 }) do
    items[id] = nil
    ns.DB.SetSeen(id, price, 10, time())
  end
  -- What a craft is worth: the item it makes after the cut (the verdict's rule), minus the materials.
  local expected = ns.Verdict.AuctionNet(14342, ns.DB.GetMarketValue(14342) or ns.DB.GetLatest(14342), 1)
    - ns.Leveling.RecipeCost(me.recipes[18560])
  assert(CD.Value(18560, me) == expected, "Mooncloth's worth: " .. tostring(CD.Value(18560, me)))
  local alt = ns.Account.Get("Test-CdAlt")
  assert(CD.Value(17187, alt) == nil, "no price for the arcanite's material: unknown")
  local rows = {}
  for _, row in ipairs(CD.All()) do rows[row.recipeID] = row end
  -- The window closed: say to open it; an alt's cooldown and one cooling down: nothing to click.
  assert(CD.Action(rows[18560]) == "open" and CD.Action(rows[17187]) == nil and CD.Action(rows[11479]) == nil,
    "open first; never an alt's; never one cooling down")
  ns.Tabs.Show("professions")
  ns.ProfessionsTab.SetMode("cooldowns")
  local view = ns.ProfessionsTab.frame.Cooldowns
  local function RowOf(id)
    for i, data in ipairs(view.List.data) do if data.recipeID == id then return view.List.rows[i] end end
  end
  ns.CooldownsView.Refresh()
  local moon, arc = RowOf(18560), RowOf(17187)
  assert(moon and not moon.Craft:IsShown() and moon.Open:IsShown()
    and moon.Open:GetText():find(string.format(L["CD_OPEN"], "Tailoring"), 1, true), "Open Tailoring")
  assert(moon.Value:GetText():find(ns.Util.FormatMoney(expected), 1, true), "the worth on the row: " .. moon.Value:GetText())
  assert(arc and not arc.Craft:IsShown() and not arc.Open:IsShown() and arc.Value:GetText():find("?", 1, true),
    "the alt's: no button, worth unknown")
  -- The window open: one click, one craft (inside the click, as the Workshop crafts).
  local crafted = {}
  C_TradeSkillUI.CraftRecipe = function(id, n) crafted[#crafted + 1] = { id = id, n = n } end
  tradeSkillOpen = { "Tailoring", 46, 75 }
  FireGameEvent("TRADE_SKILL_SHOW")
  RunPending()
  moon = RowOf(18560)
  assert(CD.Action(rows[18560]) == "craft" and moon.Craft:IsShown() and not moon.Open:IsShown(), "a Craft button")
  moon.Craft:Click()
  assert(#crafted == 1 and crafted[1].id == 18560 and crafted[1].n == 1, "one Mooncloth, in the click")
  assert(CD.CraftOne(rows[17187]) == false and #crafted == 1, "never an alt's")
  -- Another profession open (never read here: the window would file the test recipes under it).
  tradeSkillOpen = { "Alchemy", 300, 300 }
  ns.CooldownsView.Refresh()
  assert(not RowOf(18560).Craft:IsShown() and CD.CraftOne(rows[18560]) == false and #crafted == 1, "only with its window")
  tradeSkillOpen = nil
  FireGameEvent("TRADE_SKILL_CLOSE")
  RunPending()
  assert(not RowOf(18560).Craft:IsShown() and RowOf(18560).Open:IsShown(), "closed: Open Tailoring again")
  ns.Workshop._Reset()
  C_TradeSkillUI.CraftRecipe = savedCraft
  store.chars["Test-CdAlt"] = nil
  me.cooldowns, me.recipes[18560] = savedCooldowns, savedRecipe
  for _, id in ipairs({ 14342, 14256 }) do items[id] = savedItems[id] end
  ns.Crafting.RecipesChanged()
  ns.ProfessionsTab.SetMode("level")
end)()
-- The Recipes view (the recipe book, the 5th view of the Professions tab): every recipe of the
-- profession (the game's table and what the window showed), where each one is learned, who of the
-- account knows it, the filters, the search by name or material, and the favorites of the account.
;(function()
  local me = ns.Account.Me()
  local L, RB = ns.L, ns.RecipeBook
  local store = ns.Account.Store()
  local savedProfessions, savedBolt, savedCosts = me.professions, me.recipes[2963], store.trainerCosts
  me.professions = { { id = 197, name = "Tailoring", rank = 46, max = 75 } }
  local tailoring = me.professions[1]
  me.recipes[2963] = { p = "Tailoring", n = "Bolt of Linen Cloth", learned = true, o = 2996, qn = 1, r = { { 2589, 2 } } }
  -- A recipe only the profession window showed (the game table does not have it), not learned yet.
  me.recipes[99002] = { p = "Tailoring", n = "Window Only Test", learned = false, grey = 90, o = 2997, qn = 1,
    r = { { 2592, 3 } } }
  -- An alt that knows the Red Linen Robe (a drop), read from its window.
  store.chars["Test-RecipeAlt"] = { name = "Robealt", professions = { { id = 197, name = "Tailoring", rank = 80, max = 150 } },
    recipes = { [2389] = { p = "Tailoring", n = "Red Linen Robe", learned = true } } }
  store.trainerCosts = {}
  -- Four views now (the Queue view went into the Goblin Workshop in v0.21.35): the Recipes one last.
  assert(#ns.ProfessionsTab.MODES == 4 and ns.ProfessionsTab.MODES[4] == "recipes", "four views, Recipes last")
  local rows = RB.Rows(tailoring)
  local byID, inTable = {}, 0
  for _, row in ipairs(rows) do byID[row.id] = row end
  for _, row in pairs(ns.SkillRanges.recipes) do if row[1] == 197 then inTable = inTable + 1 end end
  assert(#rows >= inTable + 1, "every Tailoring recipe of the game table, and the window's: " .. #rows .. "/" .. inTable)
  local bolt, robe, shirt, only = byID[2963], byID[2389], byID[3857], byID[99002]
  assert(bolt and bolt.known and bolt.source.kind == "auto", "the bolt: known, learned with the profession")
  assert(robe and not robe.known and robe.source.kind == "item", "the robe: taught by an item no vendor sells")
  assert(shirt and shirt.source.kind == "pattern" and shirt.source.shop.name == "Xizk Goodstitch",
    "the pattern of 3857 at its vendor")
  assert(only and only.name == "Window Only Test" and only.source.kind == "unknown" and not only.known,
    "the window's recipe, its source not known yet")
  -- Where each one is learned, as the list says it (never invented).
  assert(RB.SourceText(robe) == L["RBOOK_SRC_ITEM"], "a drop or a quest")
  assert(RB.SourceText(only) == L["RBOOK_SRC_UNKNOWN"], "source not known yet")
  assert(RB.SourceText(bolt) == L["RBOOK_SRC_AUTO"], "with the profession")
  assert(RB.SourceText(shirt) == string.format(L["RBOOK_SRC_PATTERN"], "Xizk Goodstitch", F(shirt.source.price)),
    "pattern at the vendor for its price: " .. RB.SourceText(shirt))
  local trainer
  for _, row in ipairs(rows) do
    if row.source.kind == "trainer" and not trainer then trainer = row end
  end
  assert(trainer and RB.SourceText(trainer) == string.format(L["RBOOK_SRC_TRAINER"], trainer.need), "trainer at N")
  store.trainerCosts[trainer.id] = 75
  for _, row in ipairs(RB.Rows(tailoring)) do
    if row.id == trainer.id then trainer = row end
  end
  assert(RB.SourceText(trainer) == string.format(L["RBOOK_SRC_TRAINER"], trainer.need) .. ", " .. F(75),
    "trainer at N, with the cost a trainer showed: " .. RB.SourceText(trainer))
  -- Who of the account knows it.
  assert(robe.who[1] == "Robealt" and #robe.who == 1, "the alt knows the robe")
  assert(bolt.who[1] == me.name, "you know the bolt")
  -- Filters: Known, Missing (not known; the skill allows it now, or a trainer or a vendor teaches it), Favorites.
  rows = RB.Rows(tailoring)
  local function Has(list, id)
    for _, row in ipairs(list) do if row.id == id then return true end end
    return false
  end
  local known = RB.Filter(rows, "known", "", 46)
  for _, row in ipairs(known) do assert(row.known, "Known: only what you know") end
  assert(Has(known, 2963) and not Has(known, 2389), "Known: the bolt, not the robe")
  local missing = RB.Filter(rows, "missing", "", 46)
  for _, row in ipairs(missing) do assert(not row.known, "Missing: nothing you know") end
  assert(Has(missing, 3857), "Missing: a pattern a vendor sells, even above your skill")
  assert(not Has(missing, 2389), "Missing: a drop above your skill is not")
  local low
  for _, row in ipairs(rows) do
    if not row.known and row.source.kind == "item" and row.need and row.need <= 46 then low = row end
  end
  assert(not low or Has(missing, low.id), "Missing: a drop the skill allows now")
  assert(#RB.Filter(rows, "all", "", 46) == #rows, "All: every one")
  -- Favorites: the account's (every character), one click puts or takes the star.
  assert(RB.ToggleFavorite(2389) == true and store.recipeFavorites[2389] == true, "a star on the robe")
  local favorites = RB.Filter(RB.Rows(tailoring), "favorites", "", 46)
  assert(#favorites == 1 and favorites[1].id == 2389, "Favorites: only the robe")
  assert(RB.ToggleFavorite(2389) == false and store.recipeFavorites[2389] == nil, "the star off again")
  -- The search: a recipe's name, or a material's.
  rows = RB.Rows(tailoring)
  local found = RB.Filter(rows, "all", "red linen", 46)
  assert(Has(found, 2389) and not Has(found, 2963), "by the recipe's name")
  found = RB.Filter(rows, "all", "coarse thread", 46)
  assert(Has(found, 2389) and not Has(found, 2963), "by a material's name (Coarse Thread)")
  -- The index of the game table is built once; the filters and the search never read the table again.
  local builds = RB.IndexBuilds()
  RB.Rows(tailoring)
  RB.Rows({ id = 164, name = "Blacksmithing", rank = 1 })
  assert(RB.IndexBuilds() == builds and builds == 1, "the table is indexed once: " .. builds)
  local realName, realShops = ns.Leveling.RecipeName, ns.Vendors.ShopsFor
  ns.Leveling.RecipeName = function() error("the search must not build the rows again") end
  ns.Vendors.ShopsFor = ns.Leveling.RecipeName
  for _, query in ipairs({ "r", "re", "red", "red l", "" }) do RB.Filter(rows, "missing", query, 46) end
  ns.Leveling.RecipeName, ns.Vendors.ShopsFor = realName, realShops
  -- The screen: the 5th view of the tab, on the small switch.
  ns.Tabs.Show("professions")
  local pf = ns.ProfessionsTab.frame
  assert(#pf.Mode.segments == 4 and pf.Mode.segments[4].value == "recipes", "the switch has the Recipes view")
  assert(pf.Mode:GetHeight() == 24, "the small switch (four views fit in German and French)")
  -- Each segment as wide as its own word: one long word ("Abklingzeiten") no longer widens them all.
  local sum = 4
  for _, segment in ipairs(pf.Mode.segments) do
    sum = sum + segment:GetWidth()
    assert(segment:GetWidth() == math.max(56, math.ceil(segment.Text:GetStringWidth()) + 14),
      "a segment as wide as its word: " .. segment.Text:GetText())
  end
  assert(pf.Mode:GetWidth() == sum, "the switch is as wide as its four segments")
  ns.ProfessionsTab.SetMode("recipes")
  local view = pf.Recipes
  assert(view:IsShown() and not pf.Level:IsShown() and pf.Picker:IsShown() and not pf.Target:IsShown(),
    "the Recipes view, with the profession picker")
  assert(#view.List.data == #RB.Rows(tailoring), "every recipe in the list")
  RB.SetFilter("known")
  for _, row in ipairs(view.List.data) do assert(row.known, "the Known filter on the screen") end
  RB.SetFilter("all")
  RB.SetSearch("red linen robe")
  assert(#view.List.data >= 1 and view.List.data[1].id == 2389, "the search on the screen")
  -- A click: the recipe card on the right, who knows it, and "+ Queue".
  RB.Select(view.List.data[1])
  local text = view.Detail.Text:GetText() or ""
  assert(view.Detail.Name:GetText() == robe.name, "the card's name")
  assert(text:find(L["RCARD_LEARN_ITEM"], 1, true) and text:find("Robealt", 1, true), "the card says where and who: " .. text)
  ns.CraftQueue.Remove(2389)
  view.Detail.Add:Click()
  assert(Asked() and Asked().Box:IsShown(), "+ Queue asks how many (like the craft window's +)")
  AnswerYes("2")
  assert(ns.CraftQueue.Has(2389), "+ Queue puts the robe in the queue")
  ns.CraftQueue.Remove(2389)
  -- The star of the card.
  view.Detail.Star:Click()
  assert(RB.IsFavorite(2389) == true and view.List.data[1].favorite, "the star of the card")
  view.Detail.Star:Click()
  assert(not RB.IsFavorite(2389), "and off")
  -- A pattern: the click puts a pin on its vendor.
  local pinned
  local realPin = ns.Vendors.PinOnMap
  ns.Vendors.PinOnMap = function(shop) pinned = shop return true end
  RB.SetSearch("")
  for _, row in ipairs(view.List.data) do if row.id == 3857 then RB.Select(row) end end
  ns.Vendors.PinOnMap = realPin
  assert(pinned and pinned.name == "Xizk Goodstitch", "the pattern's vendor on the map")
  -- Enter in this view is no purchase (the Level up cart stays as it is).
  assert(ns.RecipeBook.IsTyping() == false, "no box has the cursor")
  -- Feature Toggle: off, the view leaves the switch.
  ns.Features.Set("recipeBook", false)
  assert(not pf.Mode.segments[4]:IsShown() and ns.ProfessionsTab.GetMode() == "level", "off: back to Level up")
  ns.ProfessionsTab.SetMode("recipes")
  assert(ns.ProfessionsTab.GetMode() == "level", "off: the view does not open")
  ns.Features.Set("recipeBook", true)
  assert(pf.Mode.segments[4]:IsShown(), "on again")
  ns.ProfessionsTab.SetMode("level")
  store.chars["Test-RecipeAlt"], me.recipes[99002], me.recipes[2963] = nil, nil, savedBolt
  me.professions, store.trainerCosts = savedProfessions, savedCosts
end)()
-- Guild crafters (onda 3, 12/11/2026), on demand only: "Who in my guild can make it?" sends one small
-- question on the guild addon channel (Social/Sync.lua, prefix ADETO); members with the option on
-- answer with their characters of the same faction that know the recipe (by its spell ID); the
-- answers are kept 7 days and shown with how old they are. Nothing at login, on a timer or in the chat.
;(function()
  local L, S, RB = ns.L, ns.Sync, ns.RecipeBook
  local me = ns.Account.Me()
  local store = ns.Account.Store()
  local realGetTime, clock = GetTime, 5000000
  GetTime = function() return clock end
  for _, m in ipairs(sentAddon) do
    assert(not m[2]:find("^[QA]|"), "nothing about crafters went out before a question: " .. m[2])
  end
  assert(ns.Config.Get("guildCrafters") == true and ns.Features.IsOn("guildCrafters"), "guild crafters: on by default")
  local feature
  for _, f in ipairs(ns.Features.LIST) do if f.id == "guildCrafters" then feature = f end end
  assert(feature and feature.key == "guildCrafters" and L[feature.label] and L["FEAT_GUILDCRAFTERS_TIP"],
    "its Feature Toggle line")
  -- My characters that know a recipe: me and an alt of my faction and realm; not another faction or
  -- realm, not one that has not learned it.
  local savedBolt, savedProfessions = me.recipes[2963], me.professions
  me.recipes[2963] = { p = "Tailoring", n = "Bolt of Linen Cloth", learned = true, o = 2996, qn = 1, r = { { 2589, 2 } } }
  local other = me.faction == "Horde" and "Alliance" or "Horde"
  store.chars["Test-GuildAlt"] = { name = "Stitchalt", faction = me.faction, realm = me.realm,
    recipes = { [2963] = { p = "Tailoring", learned = true } } }
  store.chars["Test-GuildOther"] = { name = "Otherside", faction = other, realm = me.realm,
    recipes = { [2963] = { p = "Tailoring", learned = true } } }
  store.chars["Test-GuildFar"] = { name = "Farrealm", faction = me.faction, realm = "elsewhere",
    recipes = { [2963] = { p = "Tailoring", learned = true } } }
  store.chars["Test-GuildNot"] = { name = "Notyet", faction = me.faction, realm = me.realm,
    recipes = { [2963] = { p = "Tailoring", learned = false } } }
  local mine = table.concat(S.MyCrafters(2963), ",")
  assert(mine == me.name .. ",Stitchalt", "me and the alt of my faction and realm: " .. mine)
  -- A question from the guild: one answer on the guild channel, by spell ID, nothing in the chat.
  local chatBefore, sentBefore = #chat, #sentAddon
  FireGameEvent("CHAT_MSG_ADDON", "ADETO", "Q|2963", "GUILD", "Asker-pvp")
  RunPending()
  assert(#sentAddon == sentBefore + 1, "one answer")
  local answer = sentAddon[#sentAddon]
  assert(answer[1] == "ADETO" and answer[3] == "GUILD" and answer[2] == "A|2963|" .. me.name .. ",Stitchalt",
    "the answer: the recipe and the names: " .. answer[2])
  assert(#chat == chatBefore, "an answer writes nothing in the chat")
  -- The same question a moment later (someone else): the guild already has the answer.
  FireGameEvent("CHAT_MSG_ADDON", "ADETO", "Q|2963", "GUILD", "Asker2-pvp")
  RunPending()
  assert(#sentAddon == sentBefore + 1, "one answer for the same recipe in a few seconds")
  -- Nobody knows it: no answer. Bad questions: nothing, and no error.
  for _, text in ipairs({ "Q|2389", "Q|", "Q|abc", "Q|0", "Q|123456789012", "Q|2963|x", "Q 2963", "Q|-5", "Q|2963.5" }) do
    clock = clock + 10
    FireGameEvent("CHAT_MSG_ADDON", "ADETO", text, "GUILD", "Asker3-pvp")
  end
  FireGameEvent("CHAT_MSG_ADDON", "ADETO", "Q|2963", "WHISPER", "Whisperer-pvp")
  FireGameEvent("CHAT_MSG_ADDON", "OTHER", "Q|2963", "GUILD", "Stranger-pvp")
  RunPending()
  assert(#sentAddon == sentBefore + 1, "no answer for a recipe nobody knows, a bad question or another channel")
  -- A few answers a minute at most, whoever asks.
  clock = clock + 120
  local sent = #sentAddon
  for i = 1, S.ANSWER_MAX + 3 do
    clock = clock + S.ASK_INTERVAL + 0.1
    FireGameEvent("CHAT_MSG_ADDON", "ADETO", "Q|2963", "GUILD", "Many" .. i .. "-pvp")
  end
  RunPending()
  assert(#sentAddon == sent + S.ANSWER_MAX, "at most " .. S.ANSWER_MAX .. " answers a minute: " .. (#sentAddon - sent))
  for i = sent + 1, #sentAddon do assert(#sentAddon[i][2] <= 250, "an answer fits one message") end
  -- In combat: no answer (nothing is worked out in combat).
  clock = clock + 120
  sent = #sentAddon
  local realCombat = InCombatLockdown
  InCombatLockdown = function() return true end
  FireGameEvent("CHAT_MSG_ADDON", "ADETO", "Q|2963", "GUILD", "Fighter-pvp")
  InCombatLockdown = realCombat
  RunPending()
  assert(#sentAddon == sent, "in combat: no answer")
  -- Off: no answer and no question.
  ns.Features.Set("guildCrafters", false)
  FireGameEvent("CHAT_MSG_ADDON", "ADETO", "Q|2963", "GUILD", "Asker-pvp")
  RunPending()
  local ok, why = S.AskCrafters(2963)
  assert(#sentAddon == sent and not ok and why == "off", "off: no answer and no question")
  ns.Features.Set("guildCrafters", true)
  -- Not in a guild: no question.
  local realGuild = IsInGuild
  IsInGuild = function() return false end
  ok, why = S.AskCrafters(2963)
  IsInGuild = realGuild
  assert(not ok and why == "guild" and #sentAddon == sent, "not in a guild: no question")
  -- An answer that waits its turn behind our question is not sent in combat either; it goes out after.
  clock = clock + 120
  assert(S.AskCrafters(2389) == true and #sentAddon == sent + 1, "a question goes out now")
  FireGameEvent("CHAT_MSG_ADDON", "ADETO", "Q|2963", "GUILD", "Waiter-pvp")
  InCombatLockdown = function() return true end
  RunSome(4)
  assert(#sentAddon == sent + 1, "in combat: the waiting answer stays")
  InCombatLockdown = realCombat
  RunPending()
  assert(#sentAddon == sent + 2 and sentAddon[#sentAddon][2]:find("^A|2963|"), "out of combat: it goes out")
  sent = #sentAddon
  -- Asking: one small question, never more than one every few seconds.
  clock = clock + 120
  assert(S.AskCrafters(2389) == true, "a question")
  RunPending()
  assert(#sentAddon == sent + 1 and sentAddon[#sentAddon][2] == "Q|2389" and sentAddon[#sentAddon][3] == "GUILD",
    "one small question on the guild channel")
  local left
  ok, why, left = S.AskCrafters(2963)
  RunPending()
  assert(not ok and why == "wait" and left == S.ASK_INTERVAL and #sentAddon == sent + 1, "the next one waits a few seconds")
  -- The answers: kept with their time, names only. My own message is never one.
  FireGameEvent("CHAT_MSG_ADDON", "ADETO", "A|2389|Robemaker,Robealt", "GUILD", "Robemaker-pvp")
  FireGameEvent("CHAT_MSG_ADDON", "ADETO", "A|2389|" .. me.name, "GUILD", me.name)
  local list = S.Crafters(2389)
  assert(#list == 1 and table.concat(list[1].names, ",") == "Robemaker,Robealt" and math.abs(list[1].at - time()) <= 1,
    "the answer is kept with its time")
  -- Bad or unsafe answers are never kept (a color or a texture code, a space, digits, too long).
  for _, text in ipairs({ "A|2389|", "A|x|Bob", "A|2389|B|cffff0000ad", "A|2389|Bob 2", "A|2389|Bob|Tinterface",
    "A|2389|" .. string.rep("a", 60), "A|2389|1234", "A|2389|,,,", "A|2389", "A|0|Bob", "A|2389|Bob\nTwo" }) do
    FireGameEvent("CHAT_MSG_ADDON", "ADETO", text, "GUILD", "Bad-pvp")
  end
  assert(#S.Crafters(2389) == 1, "bad answers are not kept")
  -- Names in UTF-8 are fine; bytes that are not UTF-8 (a lone or missing part, an overlong form, a
  -- surrogate, a control) are not a name.
  assert(S.ValidName("J\195\169r\195\180me") and S.ValidName("\208\152\208\178\208\176\208\189"), "UTF-8 names")
  for _, name in ipairs({ "Bo\200b", "\255\254", "Bob\195", "\192\129ab", "\237\160\128ab", "Bo\194\133b",
    "\244\144\128\128ab" }) do
    assert(not S.ValidName(name), "not UTF-8: not a name")
    FireGameEvent("CHAT_MSG_ADDON", "ADETO", "A|2389|" .. name, "GUILD", "Bytes-pvp")
  end
  assert(#S.Crafters(2389) == 1, "answers that are not UTF-8 are not kept")
  -- An answer to nothing we asked is not kept.
  FireGameEvent("CHAT_MSG_ADDON", "ADETO", "A|3857|Liar", "GUILD", "Liar-pvp")
  assert(#S.Crafters(3857) == 0, "an answer to no question of ours is not kept")
  -- Too many names: only the first ones.
  FireGameEvent("CHAT_MSG_ADDON", "ADETO", "A|2389|Aa,Bb,Cc,Dd,Ee,Ff,Gg,Hh,Ii,Jj,Kk,Ll", "GUILD", "Lots-pvp")
  list = S.Crafters(2389)
  assert(#list == 2, "two members answered")
  for _, entry in ipairs(list) do assert(#entry.names <= S.MAX_NAMES, "at most " .. S.MAX_NAMES .. " names") end
  -- Off: answers are not taken either.
  ns.Features.Set("guildCrafters", false)
  FireGameEvent("CHAT_MSG_ADDON", "ADETO", "A|2389|Offguy", "GUILD", "Offguy-pvp")
  ns.Features.Set("guildCrafters", true)
  assert(#S.Crafters(2389) == 2, "off: no answer is taken")

  -- The Recipes view: a Guild filter, the card says who and how old, a button asks.
  me.professions = { { id = 197, name = "Tailoring", rank = 46, max = 75 } }
  ns.Tabs.Show("professions")
  ns.ProfessionsTab.SetMode("recipes")
  local pf = ns.ProfessionsTab.frame
  local view = pf.Recipes
  local guildSegment
  for _, segment in ipairs(view.Filter.segments) do if segment.value == "guild" then guildSegment = segment end end
  assert(guildSegment and guildSegment.Text:GetText() == L["RBOOK_FILTER_GUILD"], "a Guild filter")
  RB.SetFilter("guild")
  assert(#view.List.data == 1 and view.List.data[1].id == 2389, "Guild: what guild members told us")
  assert((view.List.rows[1].Who:GetText() or ""):find("Robemaker", 1, true), "the Who column: the guild's names")
  RB.Select(view.List.data[1])
  local text = view.Detail.Text:GetText() or ""
  assert(text:find("Robemaker, Robealt", 1, true) and text:find(L["AGE_NOW"], 1, true), "the card: who, and how old: " .. text)
  assert(text:find("Robemaker, Robealt (" .. string.format(L["RBOOK_GUILD_FROM"], "Robemaker", ""), 1, true)
    and text:find("Jj (" .. string.format(L["RBOOK_GUILD_FROM"], "Lots", ""), 1, true), "each answer says who sent it: " .. text)
  -- The button asks about the picked recipe; an answer that comes in shows on the card.
  clock = clock + 10
  sent = #sentAddon
  assert(view.Detail.Guild:IsShown(), "the button")
  view.Detail.Guild:Click()
  RunPending()
  assert(#sentAddon == sent + 1 and sentAddon[#sentAddon][2] == "Q|2389", "the button asks about the picked recipe")
  assert(view.Status:GetText() == string.format(L["RBOOK_GUILD_ASKED"], view.List.data[1].name), "it says so")
  view.Detail.Guild:Click()
  RunPending()
  assert(#sentAddon == sent + 1 and view.Status:GetText() == string.format(L["RBOOK_GUILD_WAIT"], S.ASK_INTERVAL),
    "a second click right away: wait")
  FireGameEvent("CHAT_MSG_ADDON", "ADETO", "A|2389|Latecomer", "GUILD", "Latecomer-pvp")
  assert((view.Detail.Text:GetText() or ""):find("Latecomer", 1, true), "a new answer shows on the card")
  -- Nobody answered: the card says so.
  RB.SetFilter("all")
  for _, row in ipairs(view.List.data) do if row.id == 2963 then RB.Select(row) end end
  assert((view.Detail.Text:GetText() or ""):find(L["RBOOK_GUILD_NONE"], 1, true), "no answer yet: the card says so")
  -- Off: no button, no guild line.
  ns.Features.Set("guildCrafters", false)
  RB.Select(view.List.data[1])
  assert(not view.Detail.Guild:IsShown() and not (view.Detail.Text:GetText() or ""):find(L["RBOOK_GUILD_NONE"], 1, true),
    "off: no button and no guild line")
  ns.Features.Set("guildCrafters", true)
  -- 7 days later the answers are gone; the Guild filter with nothing says what to do.
  assert(#S.Crafters(2389, time() + 8 * 86400) == 0, "after 7 days: gone")
  RB.SetFilter("guild")
  assert(#view.List.data == 0 and view.Empty:IsShown() and view.Empty.Body:GetText() == L["RBOOK_GUILD_EMPTY"],
    "the Guild filter with nothing: what to do")
  RB.SetFilter("all")
  ns.ProfessionsTab.SetMode("level")
  for _, key in ipairs({ "Test-GuildAlt", "Test-GuildOther", "Test-GuildFar", "Test-GuildNot" }) do store.chars[key] = nil end
  me.recipes[2963], me.professions = savedBolt, savedProfessions
  store.guildCrafters = nil
  GetTime = realGetTime
end)()
-- One verdict per item (Engine/Verdict.lua): what pays the most, by how much, and the tooltip line.
;(function()
  local V, DB, Compat, Dis = ns.Verdict, ns.DB, ns.Compat, ns.Disenchant
  local real = { market = DB.GetMarketValue, sold = DB.GetSold, vendor = Compat.GetVendorPrice,
    value = Dis.Value, can = Dis.CanSomeoneDisenchant, known = ns.Destroy.Known, mats = ns.CraftQueue.Materials,
    enchanter = ns.Routes.Disenchanter }
  ns.Config.Set("tooltipVerdict", true)
  local market = { [900001] = 10000, [900003] = 2200, [900005] = 8300, [900006] = 8300 }
  local vendor = { [900001] = 2000, [900002] = 500, [900003] = 2000, [900004] = 100, [900005] = 1800, [900006] = 1800 }
  DB.GetMarketValue = function(id) return market[id] end
  DB.GetSold = function(id) return market[id], market[id] and 70 or 0, 7 end
  Compat.GetVendorPrice = function(id) return vendor[id] end
  Dis.Value = function(id) if id == 900005 or id == 900006 then return 13300, true, {}, nil end return nil end
  Dis.CanSomeoneDisenchant = function(id) return id == 900006 end
  ns.Destroy.Known = function() return false end
  ns.Routes.Disenchanter = function() return "Player-1-0002" end -- Altinha
  ns.CraftQueue.Materials = function() return { [900004] = 12 }, 0, 0 end
  V.Forget()
  -- Sells well: 1g at the AH is 95s after the cut, the vendor pays 20s: AH by 75s.
  local v = V.For(900001, 1)
  assert(v.best == "ah" and v.second == "vendor" and v.gap == 7500 and not v.tie and not v.slow, "AH by 75s")
  assert(V.For(900001, 1, true).best == "vendor", "bound: never the auction house")
  assert(V.For(900002, 1).best == "vendor" and not V.For(900002, 1).optionsByKind.ah, "never sold: no auction price")
  assert(V.For(900003, 1).tie == true, "20s 90c against 20s: about the same")
  local keep = V.For(900004, 1)
  assert(keep.best == "keep" and keep.keepFor.need == 12, "the queue uses 12: keep")
  assert(not V.For(900005, 1).optionsByKind.de, "nobody can disenchant it: no disenchant")
  local de = V.For(900006, 1)
  assert(de.best == "de" and de.second == "ah" and de.alt and de.alt.name == "Altinha", "mail it to Altinha")
  assert(de.gap == ns.Pricing.Net(13300) - ns.Pricing.Net(8300), "by how much it beats the AH")
  assert(V.For(nil) == nil and V.For(99999999, 1) == nil, "nothing known: no verdict")
  -- Never over the cheapest on sale (16/11/2026: 24g market, 9g70 on sale, "Best: AH 22g91").
  local realLatest = DB.GetLatest
  local onSale = { [900001] = { 4000, 20 }, [900003] = { 1000, 2 } }
  DB.GetLatest = function(id) local s = onSale[id] return s and s[1], s and time(), s and s[2] end
  V.Forget()
  assert(V.For(900001, 1).value == ns.Pricing.Net(4000), "20 on sale at 40s: the AH pays 38s, not 95s")
  assert(V.For(900001, 1).gap == ns.Pricing.Net(4000) - 2000, "and beats the vendor by 18s")
  assert(V.For(900003, 1).optionsByKind.ah.value == ns.Pricing.Net(2200), "2 at under half the market: a bait")
  onSale[900003] = { 1500, 2 }
  V.Forget()
  assert(V.For(900003, 1).best == "vendor", "2 at 15s, over half the market: the real price, the vendor wins")
  DB.GetLatest = realLatest
  V.Forget()
  -- The tooltip: the verdict is the first line; Shift adds every option; nothing new in combat.
  local lines = ns.Tooltip.BuildLines(900001, 1, true)
  assert(lines[1][1]:find(ns.L["VERDICT_AH"], 1, true), "the first line says sell at the AH: " .. tostring(lines[1][1]))
  local shiftLines = ns.Tooltip.BuildLines(900006, 20, true, true)
  local options = 0
  for _, line in ipairs(shiftLines) do if line.verdictOption then options = options + 1 end end
  assert(options == 3, "Shift: three options, got " .. options)
  local realCombat = InCombatLockdown
  InCombatLockdown = function() return true end
  local fight = ns.Tooltip.BuildLines(900001, 1, true)
  assert(not (fight[1] and fight[1][1]:find(ns.L["VERDICT_AH"], 1, true)), "no verdict in combat")
  InCombatLockdown = realCombat
  ns.Config.Set("tooltipVerdict", false) -- and off for the checks after this one (they read the top lines)
  assert(not ns.Tooltip.BuildLines(900001, 1, true)[1][1]:find(ns.L["VERDICT_AH"], 1, true), "switched off")
  DB.GetMarketValue, DB.GetSold, Compat.GetVendorPrice = real.market, real.sold, real.vendor
  Dis.Value, Dis.CanSomeoneDisenchant, ns.Destroy.Known = real.value, real.can, real.known
  ns.CraftQueue.Materials, ns.Routes.Disenchanter = real.mats, real.enchanter
  V.Forget()
end)()
-- The tooltip's "Used in" (UI/Tooltip.lua, Crafting.UsedIn): the recipes that use an item and who of the
-- account knows each one, the craft cost of an item the account makes, and your average cost of what
-- you bought, with its break-even after the cut. Never in combat or in an instance.
;(function()
  local L, C, F = ns.L, ns.Crafting, ns.Util.FormatMoney
  local store, me = ns.Account.Store(), ns.Account.Me()
  local savedBasics = ns.Compat.GetItemBasics
  ns.Compat.GetItemBasics = function(id, ...)
    if id == 990102 then return { name = "Used In Test Bar", icon = 134400, quality = 1, vendor = 0, stack = 20 } end
    return savedBasics(id, ...)
  end
  assert(ns.Config.Get("tooltipUsedIn") == true and ns.Features.IsOn("tooltipUsedIn"), "on by default")
  assert(ns.Features.Find("tooltipUsedIn").group == "tooltip" and L[ns.Features.TipKey("tooltipUsedIn")],
    "a line of the Feature Toggle, with its tip")
  local function Lines(itemID, shift)
    local out = {}
    for _, line in ipairs(ns.Tooltip.BuildLines(itemID, 1, true, shift)) do
      if line.usedIn then out[#out + 1] = line end
    end
    return out
  end
  local function Recipes(lines)
    local count = 0
    for _, line in ipairs(lines) do if line.usedIn == "recipe" then count = count + 1 end end
    return count
  end
  local function Find(lines, left)
    for _, line in ipairs(lines) do
      if line[1] == left then return line end
    end
  end
  -- An alt knows a recipe the game table does not have: 2 of 990100 make one 990101.
  store.chars["Test-UsedInAlt"] = { name = "Altinha", recipes = {
    [99101] = { p = "Tailoring", n = "Used In Test Gloves", learned = true, o = 990101, qn = 1, r = { { 990100, 2 } } } } }
  C.RecipesChanged() -- as a profession window does when it adds a recipe
  local uses = C.UsedIn(990100)
  assert(#uses == 1 and uses[1].id == 99101 and uses[1].who[1].name == "Altinha", "the alt's recipe uses it")
  -- By default one line, "Used in: 1 recipe (1 you know)"; with Shift one recipe a row: its name on
  -- the left, who of the account knows it on the right.
  local lines = Lines(990100)
  assert(#lines == 1 and lines[1][1] == L["TT_USED_IN"] and lines[1][2] == string.format(L["TT_USED_IN_ONE"], 1, 1),
    "Used in: 1 recipe (1 you know): " .. tostring(lines[1] and lines[1][2]))
  lines = Lines(990100, true)
  assert(lines[2] and lines[2][1]:find("Used In Test Gloves", 1, true) and lines[2][2]:find("Altinha", 1, true)
    and not lines[2][2]:find("Used In Test Gloves", 1, true), "Shift: the recipe left, Altinha right: "
    .. tostring(lines[2] and (lines[2][1] .. " | " .. lines[2][2])))
  -- Linen Cloth: the game table's recipes too; the ones the account knows first (you know the bolt).
  local linen = C.UsedIn(2589)
  assert(#linen > 4 and linen[1].id == 2963 and linen[1].who[1] == me, "the bolt first, you know it: " .. #linen)
  for i = 2, #linen do
    assert(#linen[i - 1].who > 0 or #linen[i].who == 0, "known recipes before the others")
  end
  lines = Lines(2589)
  local knownLinen = 0
  for _, use in ipairs(linen) do if #use.who > 0 then knownLinen = knownLinen + 1 end end
  assert(Recipes(lines) == 1 and lines[1][2] == string.format(L["TT_USED_IN_X"], #linen, knownLinen),
    "one line by default: " .. tostring(lines[1] and lines[1][2]))
  local shiftLines = Lines(2589, true)
  local rows = math.min(#linen, 6)
  assert(Recipes(shiftLines) == 1 + rows + (#linen > 6 and 1 or 0), "Shift: up to 6 recipes, one a row: "
    .. Recipes(shiftLines))
  if #linen > 6 then
    assert(shiftLines[rows + 2][1]:find(string.format(L["TT_USED_IN_MORE"], #linen - 6), 1, true)
      and shiftLines[rows + 2][2] == "", "then how many more: " .. shiftLines[rows + 2][1])
  end
  -- Built once: a tooltip after that is a table read; a recipe a window adds builds it again.
  local game, builds = C.GameIndexBuilds(), C.AccountIndexBuilds()
  for _ = 1, 5 do Lines(2589) Lines(990100) end
  assert(C.GameIndexBuilds() == game and game == 1 and C.AccountIndexBuilds() == builds, "no new index per tooltip")
  local saved99001 = me.recipes[99001]
  me.recipes[99001] = nil
  ns.Crafting.CacheRecipe(99001)
  assert(me.recipes[99001], "the window's recipe is read again")
  Lines(990100)
  assert(C.AccountIndexBuilds() == builds + 1 and C.GameIndexBuilds() == game, "a new recipe: the account's index again")
  me.recipes[99001] = saved99001
  C.RecipesChanged()
  -- An item the account crafts: the craft cost of one, and who makes it.
  ns.DB.SetSeen(990100, 500, 10, time())
  local cost = Find(Lines(990101), L["TT_CRAFT_COST"])
  assert(cost and cost[2] == F(1000), "Craft cost: 10s, one value: " .. tostring(cost and cost[2]))
  local by = Find(Lines(990101, true), "  " .. L["TT_CRAFT_BY"])
  assert(by and by[2]:find("Altinha", 1, true) and not Find(Lines(990101), "  " .. L["TT_CRAFT_BY"]),
    "Shift: who makes it on its own row")
  -- An item you bought: your average cost, and the price that pays it back after the cut, a row each.
  ns.Ledger.Add("bought", "Used In Test Bar", 990102, 4, 4000, 0, time() - 600)
  local avg = Find(Lines(990102), L["TT_AVG_COST"])
  local even = Find(Lines(990102), L["TT_BREAK_EVEN"])
  assert(avg and avg[2] == F(1000) and even and even[2] == F(ns.Pricing.VendorFloor(1000)),
    "average 10s, then the break-even after the cut: " .. tostring(avg and avg[2]))
  -- Every cell of the block is one short line: no line break, the left under 40 letters, the right
  -- under 40 (the game's tooltip does not measure a two-line or very long cell: 13/11/2026).
  do
    local function Visible(text)
      text = tostring(text or ""):gsub("|c%x%x%x%x%x%x%x%x", ""):gsub("|r", ""):gsub("|T.-|t", "xx")
      return #(text:gsub("[\128-\191]", ""))
    end
    -- A recipe with a very long name: cut to 32 letters with "...".
    store.chars["Test-UsedInAlt"].recipes[99102] = { p = "Tailoring", learned = true, o = 990103, qn = 1,
      n = "Used In Test Extraordinarily Long Recipe Name Of The Gloves", r = { { 990100, 1 } } }
    C.RecipesChanged()
    local cut = ns.Tooltip.Cut(string.rep("a", 50), 32)
    assert(cut == string.rep("a", 29) .. "..." and ns.Tooltip.Cut("short", 32) == "short", "cut to 32: " .. cut)
    assert(Visible(ns.Tooltip.Cut(string.rep("\195\169", 40), 32)) == 32, "letters, not bytes")
    for _, id in ipairs({ 2589, 990100, 990101, 990102 }) do
      for _, shift in ipairs({ false, true }) do
        for _, line in ipairs(Lines(id, shift)) do
          for side = 1, 2 do
            local text = line[side] or ""
            assert(not text:find("[\r\n]"), "no line break in a cell: " .. text)
            assert(Visible(text) <= 40, "a short cell: " .. text .. " (" .. Visible(text) .. ")")
          end
        end
      end
    end
    local long
    for _, line in ipairs(Lines(990100, true)) do
      if line.recipe == 99102 then long = line end
    end
    assert(long and long[1]:find("...", 1, true) and Visible(long[1]) == 2 + 32, "the long name cut: "
      .. tostring(long and long[1]))
    store.chars["Test-UsedInAlt"].recipes[99102] = nil
    C.RecipesChanged()
  end
  -- The new lines come after the price lines (the old checks read those from the top).
  local all = ns.Tooltip.BuildLines(2589, 1, true)
  local firstUsed
  for i, line in ipairs(all) do if line.usedIn and not firstUsed then firstUsed = i end end
  assert(firstUsed and firstUsed > 1 and all[1][1] == L["TT_AH"], "after the price lines")
  -- Nothing in combat or in an instance.
  local realCombat, realInstance = InCombatLockdown, IsInInstance
  InCombatLockdown = function() return true end
  assert(#Lines(2589) == 0 and #Lines(990101) == 0 and #Lines(990102) == 0, "nothing in combat")
  InCombatLockdown = realCombat
  IsInInstance = function() return true, "party" end
  assert(#Lines(2589) == 0, "nothing in an instance")
  IsInInstance = realInstance
  -- Its own switch.
  ns.Features.Set("tooltipUsedIn", false)
  assert(#Lines(2589) == 0 and #Lines(990101) == 0 and #Lines(990102) == 0, "switched off")
  ns.Features.Set("tooltipUsedIn", true)
  assert(Recipes(Lines(2589)) == 1, "on again")
  ns.Compat.GetItemBasics = savedBasics
  store.chars["Test-UsedInAlt"] = nil
  C.RecipesChanged()
end)()
-- The Profit view (UI/ProfitCrafts.lua): it sells at the market value (what really sold) when there is
-- one, else at the cheapest listing, so one lonely listing no longer inflates the profit (the listing
-- stays in the row's tooltip, and an option sells at it); the deposit comes off when the item sells
-- slowly; the best exit of the item made (the verdict's rule), sold a day and the price's age (amber
-- when old) are columns, and every column sorts.
;(function()
  local P, V, DB, L, W = ns.ProfitCrafts, ns.Verdict, ns.DB, ns.L, ns.Widgets
  local me = ns.Account.Me()
  local tailoring = { name = "Tailoring", id = 197, rank = 150 }
  me.recipes[99201] = { p = "Tailoring", n = "Profit Test Cloak", learned = true, o = 990201, qn = 1, r = { { 990200, 1 } } }
  DB.SetSeen(990200, 1000, 50, time())
  DB.SetSeen(990201, 50000, 1, time() - 2 * 3600) -- one lonely listing at 5g, seen 2 hours ago
  DB.AddSale(990201, 3000, 2, time() - 2 * 86400)
  DB.AddSale(990201, 3000, 1, time() - 86400)
  V.Forget()
  local function Cloak()
    for _, row in ipairs(P.Rows(tailoring)) do if row.id == 99201 then return row end end
  end
  assert(ns.Config.Get("profitSellAt") == "market", "the market value by default")
  local market = DB.GetMarketValue(990201)
  assert(market and market < 50000, "it sold for less than the listing: " .. tostring(market))
  local cloak = Cloak()
  assert(cloak and cloak.cost == 1000 and cloak.sell == market and cloak.sellFrom == "market" and cloak.ahNow == 50000,
    "it sells at what sold, not at the lonely listing")
  local net, slow = V.AuctionNet(990201, market, 1)
  assert(slow and net < ns.Pricing.Net(market), "3 sold in a week: it sells slowly, the deposit comes off")
  assert(cloak.slow and cloak.profit == math.floor(net - 1000), "the profit after the cut and the deposit")
  assert(math.abs(cloak.perDay - 3 / 7) < 1e-9 and cloak.perDay == V.SoldPerDay(990201), "sold a day: the verdict's count")
  assert(cloak.exit == "ah", "the best exit: the auction house")
  assert(cloak.age >= 7200 and cloak.stale, "a price seen 2 hours ago is old")
  -- The option: sell at the cheapest listing.
  ns.Config.Set("profitSellAt", "listing")
  cloak = Cloak()
  assert(cloak.sell == 50000 and cloak.sellFrom == "listing", "at the cheapest listing")
  ns.Config.Set("profitSellAt", "market")
  -- A vendor pays more for it: the best exit says so.
  local realVendor = ns.Compat.GetVendorPrice
  ns.Compat.GetVendorPrice = function(id, ...) if id == 990201 then return 100000 end return realVendor(id, ...) end
  V.Forget()
  assert(Cloak().exit == "vendor", "the best exit: the vendor")
  ns.Compat.GetVendorPrice = realVendor
  V.Forget()
  -- Never sold: the cheapest listing.
  me.recipes[99202] = { p = "Tailoring", n = "Profit Test Hat", learned = true, o = 990202, qn = 1, r = { { 990200, 1 } } }
  DB.SetSeen(990202, 4000, 3, time())
  for _, row in ipairs(P.Rows(tailoring)) do
    if row.id == 99202 then
      assert(row.sell == 4000 and row.sellFrom == "listing" and not row.stale, "nothing sold: the listing, seen now")
    end
  end
  -- The screen: the new columns, and each one sorts.
  ns.Tabs.Show("professions")
  ns.ProfessionsTab.SetMode("profit")
  P.SetFilter(me.key, "Tailoring")
  local panel = P.panel
  local function Shown()
    for _, row in ipairs(panel.List.rows) do
      if row.data and row.data.id == 99201 and row:IsShown() then return row end
    end
  end
  local function SortButton(label)
    for _, child in ipairs({ panel.Header:GetChildren() }) do
      if child.title and child.title:GetText() == string.upper(label) then return child end
    end
  end
  assert(SortButton(L["PROFIT_COL_PRICE_EXIT"]) and SortButton(L["PROFIT_COL_COST"]), "the old columns still sort")
  for _, label in ipairs({ "PROFIT_COL_EXIT", "PROFIT_COL_PER_DAY" }) do
    local button = SortButton(L[label])
    assert(button, "a sortable column: " .. label)
    button:Fire("OnClick", "LeftButton")
    local values = {}
    for i, data in ipairs(panel.List.data) do
      if label == "PROFIT_COL_EXIT" then
        local _, shown = P.Shown(data) -- the exit the row shows (a recipe never sold: the AH by its listing)
        values[i] = shown and W.SortText(P.ExitText(shown)) or nil
      else
        values[i] = data.perDay
      end
    end
    for i = 2, #values do
      local x, y = values[i - 1], values[i]
      local desc = label == "PROFIT_COL_PER_DAY"
      assert(y == nil or (x ~= nil and (desc and x >= y or (not desc and x <= y))), "sorted by " .. label)
    end
  end
  ns.Config.Set("sortBy", {})
  P.Refresh()
  local row = Shown()
  assert(row, "the cloak shows (best profit % first)")
  assert(row.Exit:GetText() == L["VERDICT_SHORT_AH"]:gsub("^%l", string.upper), "the Best exit cell: " .. tostring(row.Exit:GetText()))
  assert(row.PerDay:GetText() == "0.4", "the Sold/day cell: " .. tostring(row.PerDay:GetText()))
  assert(row.Sell:GetText() == W.Hex(W.COLORS.warning) .. ns.Util.FormatMoneyShort(market) .. "|r",
    "seen 2 hours ago: the price in amber: " .. tostring(row.Sell:GetText()))
  row:GetScript("OnClick")(row)
  assert(panel.Detail.Values.ahNow:GetText():find(ns.Util.FormatAge(Cloak().age), 1, true), "the analysis says how old")
  -- The row's tooltip: the cheapest listing, the market value, and the deposit taken off.
  local lines = {}
  local addLine, addDouble = GameTooltip.AddLine, GameTooltip.AddDoubleLine
  GameTooltip.AddLine = function(_, text) lines[#lines + 1] = text end
  GameTooltip.AddDoubleLine = function(_, left, right) lines[#lines + 1] = left .. " " .. right end
  row:GetScript("OnEnter")(row)
  GameTooltip.AddLine, GameTooltip.AddDoubleLine = addLine, addDouble
  local text = table.concat(lines, "\n")
  assert(text:find(L["PROFIT_COL_AH"] .. " " .. ns.Util.FormatMoney(50000), 1, true), "the listing price: " .. text)
  assert(text:find(L["TT_MARKET_SOLD"] .. " " .. ns.Util.FormatMoney(market), 1, true), "the market value")
  assert(text:find(L["PROFIT_DEPOSIT_OFF"], 1, true), "the deposit comes off")
  assert(text:find(string.format(L["PROF_PRICE_AGE"], ns.Util.FormatAge(Cloak().age)), 1, true), "and how old the price is")
  -- A font that changes after the text fits the button again (13/11/2026, a player's picture: "All
  -- professions" ran under Refresh in the clean font).
  do
    local prof = panel.Prof
    local realFont = prof.GetFontString
    prof.GetFontString = function() return { GetStringWidth = function() return 130 end } end -- the clean font: wider
    local fits = 130 + 36
    prof:SetWidth(10) -- as the text was measured in a narrower font
    ns.Widgets.ApplyTextScale()
    assert(prof:GetWidth() == fits, "the profession button fits its text again: " .. tostring(prof:GetWidth()))
    prof:SetWidth(10)
    prof:Hide()
    prof:Show()
    assert(prof:GetWidth() == fits, "and when it shows")
    prof.GetFontString = realFont
    -- The "v" of the trainer ranks is Level up only: in Profit it sat between the profession and
    -- Refresh (13/11/2026, Furi3nt). The views switch on the top row, the filters under it.
    local top = ns.ProfessionsTab.frame
    assert(top.TargetMenu and not top.TargetMenu:IsShown(), "no stray trainer-rank button in Profit")
    local _, _, _, _, modeY = top.Mode:GetPoint(1)
    local _, _, _, _, whoY = panel.Who:GetPoint(1)
    assert(modeY > whoY, "the views over the filters: " .. tostring(modeY) .. " " .. tostring(whoY))
  end
  -- The ways to sell (13/11/2026, Furi3nt's idea): AH, Vendor and Disenchant over the table, and
  -- "Only what pays". Every way on: the best exit and its profit; some off: the best way that is on.
  do
    local exits, onlyGain = P.Exits()
    assert(exits.ah and exits.vendor and exits.de and not onlyGain, "every way on, every recipe")
    assert(panel.Exits.ah and panel.Exits.vendor and panel.Exits.de and panel.OnlyGain, "three buttons and a box over the table")
    assert(panel.Exits.ah.isSelected and panel.Exits.de.isSelected, "picked look: on")
    local realVendor = ns.Compat.GetVendorPrice
    ns.Compat.GetVendorPrice = function(id, ...) if id == 990201 then return 100000 end return realVendor(id, ...) end
    V.Forget()
    local cloak2 = Cloak()
    local profit, exit = P.Shown(cloak2)
    assert(exit == "vendor" and profit == 100000 - 1000, "every way on: the vendor pays most, and the profit is the vendor's")
    assert(cloak2.exitProfit.ah == cloak2.profit, "the auction house profit is still there")
    -- The price column follows the way of the profit (27/11/2026, a player: with Vendor it showed the
    -- auction house price next to a vendor profit), and its title says whose price it is.
    assert(P.ShownPrice(cloak2) == 100000 and P.PriceTitle() == L["PROFIT_COL_PRICE_EXIT"], "every way on: the best exit's price")
    P.SetExit("ah", false)
    P.SetExit("de", false)
    P.ShowRows()
    assert(P.PriceTitle() == L["PROFIT_COL_PRICE_NPC"] and panel.PriceTitle:GetText() == string.upper(L["PROFIT_COL_PRICE_NPC"]), "Vendor only: NPC price")
    assert(P.ShownPrice(cloak2) == 100000 and cloak2.exitProfit.vendor == 100000 - cloak2.cost, "the NPC price and the NPC profit agree")
    P.SetExit("ah", true)
    P.SetExit("vendor", false)
    P.ShowRows()
    assert(P.PriceTitle() == L["PROFIT_COL_PRICE_AH"] and P.ShownPrice(cloak2) == cloak2.sell, "AH only: AH price now")
    P.SetExit("vendor", true)
    P.SetExit("de", true)
    P.ShowRows()
    assert(panel.PriceTitle:GetText() == string.upper(L["PROFIT_COL_PRICE_EXIT"]), "every way on again")
    assert(P.SetExit("vendor", false) and not P.Exits().vendor, "the vendor off")
    profit, exit = P.Shown(cloak2)
    assert(exit == "ah" and profit == cloak2.profit, "then the auction house: " .. tostring(exit))
    P.SetExit("ah", false)
    assert(P.Exits().de and not P.SetExit("de", false) and P.Exits().de, "the last way stays on")
    local visible = P.Visible({ cloak2 })
    assert(#visible == 0, "only disenchanting: the cloak cannot be disenchanted, it leaves the list")
    P.ShowRows()
    assert(panel.Empty:IsShown(), "and the empty state says why")
    P.SetExit("ah", true)
    P.SetExit("vendor", true)
    -- Only what pays: a recipe that loses gold leaves the list.
    me.recipes[99203] = { p = "Tailoring", n = "Profit Test Loss", learned = true, o = 990203, qn = 1, r = { { 990200, 1 } } }
    DB.SetSeen(990203, 500, 5, time())
    V.Forget()
    local loss
    for _, r in ipairs(P.Rows(tailoring)) do if r.id == 99203 then loss = r end end
    assert(loss and (P.Shown(loss)) < 0, "it loses gold")
    assert(#P.Visible({ loss, cloak2 }) == 2, "both show")
    P.SetOnlyGain(true)
    local only = P.Visible({ loss, cloak2 })
    assert(#only == 1 and only[1] == cloak2, "Only what pays: the cloak only")
    P.SetOnlyGain(false)
    me.recipes[99203] = nil
    ns.Compat.GetVendorPrice = realVendor
    V.Forget()
    -- The name in the game's language now (an old record keeps the name of another language).
    local realSpell = C_Spell
    C_Spell = setmetatable({ GetSpellName = function(id) return id == 99201 and "Capa de Teste" or nil end },
      { __index = realSpell or {} })
    assert(Cloak().name == "Capa de Teste", "the game's own name of the recipe")
    C_Spell = realSpell
    assert(Cloak().name == "Profit Test Cloak", "no name from the game: the saved one")
    P.Refresh()
  end
  -- The switch at the top: the cheapest listing.
  panel.SellAt:Fire("OnClick", "LeftButton")
  assert(ns.Config.Get("profitSellAt") == "listing", "the switch sells at the listing")
  panel.SellAt:Fire("OnClick", "LeftButton")
  assert(ns.Config.Get("profitSellAt") == "market", "and back")
  ns.ProfessionsTab.SetMode("level")
  me.recipes[99201], me.recipes[99202] = nil, nil
  V.Forget()
end)()
-- The Goblin Workshop and the Vendor Goblin judge with the same verdict as the tooltip.
;(function()
  local V, DB, Compat, Dis = ns.Verdict, ns.DB, ns.Compat, ns.Disenchant
  local real = { market = DB.GetMarketValue, sold = DB.GetSold, latest = DB.GetLatest, vendor = Compat.GetVendorPrice,
    value = Dis.Value, can = Dis.CanSomeoneDisenchant, mats = Dis.Materials, known = ns.Destroy.Known,
    queue = ns.CraftQueue.Materials, slots = C_Container.GetContainerNumSlots, info = C_Container.GetContainerItemInfo }
  -- 21: AH 1g (95s net) over DE 30s; 22: the same, bound; 23: the queue uses it; 24: AH and DE the same.
  -- 31: the vendor pays more; 32: the last listing is cheap, but it sells for 1g; 33: the queue uses it;
  -- 34: disenchanting pays more than the vendor.
  local market = { [900021] = 10000, [900022] = 10000, [900023] = 10000, [900024] = 3000, [900032] = 10000 }
  local latest = { [900031] = 100, [900032] = 100, [900033] = 100, [900034] = 100 }
  local vendor = { [900021] = 2000, [900022] = 2000, [900023] = 2000, [900024] = 100, [900031] = 500,
    [900032] = 500, [900033] = 500, [900034] = 500 }
  local de = { [900021] = 3000, [900022] = 3000, [900023] = 3000, [900024] = 3000, [900034] = 5000 }
  local bag = { { 900021, 2 }, { 900022, 2, true }, { 900023, 2 }, { 900024, 2 }, { 900031, 1 }, { 900032, 1 },
    { 900033, 1 }, { 900034, 1 } }
  DB.GetMarketValue = function(id) return market[id] end
  DB.GetSold = function(id) return market[id], market[id] and 70 or 0, 7 end
  DB.GetLatest = function(id) return latest[id] or market[id], time(), latest[id] and 1 or 5 end -- 900032: a bait
  Compat.GetVendorPrice = function(id) return vendor[id] end
  Dis.Value = function(id) return de[id], true, {}, nil end
  Dis.CanSomeoneDisenchant = function(id) return de[id] ~= nil end
  local realMats = real.mats
  Dis.Materials = function(id) if id >= 900021 and id <= 900024 then return { { 10940, 1 } } end return realMats(id) end
  ns.Destroy.Known = function() return true end
  ns.CraftQueue.Materials = function() return { [900023] = 4, [900033] = 2 }, 0, 0 end
  C_Container.GetContainerNumSlots = function(b) return b == 0 and #bag or 0 end
  C_Container.GetContainerItemInfo = function(b, slot)
    local e = b == 0 and bag[slot]
    return e and { itemID = e[1], quality = e[2], stackCount = 1, isBound = e[3] or false } or nil
  end
  V.Forget()
  local byID = {}
  for _, c in ipairs(ns.Destroy.Candidates()) do byID[c.itemID] = c end
  local ah, bound, keep, tie = byID[900021], byID[900022], byID[900023], byID[900024]
  assert(ah and ah.better == "ah" and ah.ahValue == ns.Pricing.Net(10000) and ah.deValue == 3000
    and ah.vendor == 2000, "the verdict says AH, with the same numbers")
  assert(bound and bound.better == "de" and bound.ahValue == nil, "bound: never the auction house")
  assert(keep and keep.keep and keep.keepFor.need == 4 and keep.better == "ah", "the queue uses it: kept, AH after")
  assert(tie and tie.tie and (tie.better == "ah" or tie.better == "de"), "about the same: still a side")
  assert(ns.Workshop.IsPicked(ah) and ns.Workshop.IsPicked(bound), "a green is still ticked by default")
  assert(not ns.Workshop.IsPicked(keep) and not ns.Workshop.IsPicked(tie), "kept or a tie: not ticked by default")
  ns.WorkshopWindow.Show()
  local wf, keepText = ns.WorkshopWindow.GetFrame(), nil
  for i, step in ipairs(wf.List.data or {}) do
    if step.candidate and step.candidate.itemID == 900023 and wf.List.rows[i] then keepText = wf.List.rows[i].Info:GetText() end
  end
  assert(keepText and keepText:find(ns.L["WORK_BETTER_KEEP"], 1, true), "the Workshop row says keep: " .. tostring(keepText))
  ns.WorkshopWindow.Hide()
  -- The Vendor Goblin: only what the verdict sells to a vendor.
  local sell = {}
  for _, slot in ipairs(ns.VendorPlus.VendorBetter()) do sell[slot.itemID] = true end
  assert(sell[900031] and not sell[900032] and not sell[900033] and not sell[900034],
    "the vendor list follows the verdict (not the AH, not kept, not disenchanted)")
  DB.GetMarketValue, DB.GetSold, DB.GetLatest, Compat.GetVendorPrice = real.market, real.sold, real.latest, real.vendor
  Dis.Value, Dis.CanSomeoneDisenchant, Dis.Materials, ns.Destroy.Known = real.value, real.can, real.mats, real.known
  ns.CraftQueue.Materials = real.queue
  C_Container.GetContainerNumSlots, C_Container.GetContainerItemInfo = real.slots, real.info
  V.Forget()
end)()
-- GREAT DEAL: three separate marks, each when buying at the AH price pays that way.
do
  local T = ns.Tooltip
  local realValue, realSupported = ns.Disenchant.Value, ns.Disenchant.Supported
  ns.Disenchant.Supported = function() return true end
  ns.Disenchant.Value = function(itemID) if itemID == 8000 then return 2000, true end return nil end
  local m = T.GreatDeals(8000, 50)
  assert(m.vendor and m.de, "under the vendor price and under the dust value: two marks")
  m = T.GreatDeals(8000, 5000)
  assert(not m.vendor and not m.de and not m.ah, "too expensive: no mark")
  assert(next(T.GreatDeals(8000, nil)) == nil, "no AH price: nothing to buy, no mark")
  ns.Disenchant.Value, ns.Disenchant.Supported = realValue, realSupported
end
-- Forever lists each profession twice (the profession and its own line): one entry, with the level.
do
  local merged = ns.Routes.MergeProfessions({
    { id = 164, name = "Blacksmithing", icon = "anvil", rank = 0, max = 0 },
    { id = 164, name = "Blacksmithing", icon = "gear", rank = 139, max = 150 },
    { id = 186, name = "Mining", icon = "pick", rank = 126, max = 150 },
    { id = 186, name = "Mining", icon = "gear", rank = 0, max = 0 },
  })
  assert(#merged == 2 and merged[1].name == "Blacksmithing" and merged[1].rank == 139 and merged[1].max == 150
    and merged[2].rank == 126, "two professions, with their levels")
  local real = C_SkillInfo
  if real then
    local lines = {
      { skillID = 0, name = "Professions", isHeader = true },
      { skillID = 164, name = "Blacksmithing", isHeader = false, rank = 0, maxRank = 0, parentSkillLineID = 0 },
      { skillID = 2938, name = "Blacksmithing", isHeader = false, rank = 139, maxRank = 150, parentSkillLineID = 164 },
      { skillID = 186, name = "Mining", isHeader = false, rank = 126, maxRank = 150, parentSkillLineID = 0 },
      { skillID = 2946, name = "Mining", isHeader = false, rank = 0, maxRank = 0, parentSkillLineID = 186 },
    }
    C_SkillInfo = { GetNumSkillLines = function() return #lines end, GetSkillLineInfo = function(i) return lines[i] end }
    local saved = ns.Account.Me().professions
    ns.Routes.ReadProfessions()
    local mine = ns.Account.Me().professions
    assert(#mine == 2 and mine[1].id == 164 and mine[1].rank == 139 and mine[2].id == 186 and mine[2].rank == 126,
      "the skill list gives each profession once, with its level")
    -- Right after login the game can say 0/0, or hide the lines (header collapsed): the levels stay.
    lines = {
      { skillID = 0, name = "Professions", isHeader = true },
      { skillID = 164, name = "Blacksmithing", isHeader = false, rank = 0, maxRank = 0, parentSkillLineID = 0 },
      { skillID = 186, name = "Mining", isHeader = false, rank = 0, maxRank = 0, parentSkillLineID = 0 },
    }
    ns.Routes.ReadProfessions()
    mine = ns.Account.Me().professions
    assert(#mine == 2 and mine[1].rank == 139 and mine[1].max == 150 and mine[2].rank == 126,
      "a 0/0 read never replaces a known level")
    lines = { { skillID = 0, name = "Professions", isHeader = true, isCollapsed = true } }
    ns.Routes.ReadProfessions()
    assert(#ns.Account.Me().professions == 2, "a collapsed header drops nothing")
    C_SkillInfo = real
    ns.Account.Me().professions = saved
    ns.Events.Fire("ProfessionsChanged") -- as the game does when the skills change again
  end
end
-- TBC Anniversary: GetProfessions exists but gives nothing; the old skill list has the professions
-- (they were never read: an empty Professions tab, even after learning Enchanting).
do
  local savedInfo, savedProfs, savedInfoFn = C_SkillInfo, GetProfessions, GetProfessionInfo
  local savedLines, savedLine = GetNumSkillLines, GetSkillLineInfo
  local saved = ns.Account.Me().professions
  local oldLines = { { "Professions", true, true }, { "Enchanting", false, nil, 1, nil, nil, 75 },
    { "Secondary Skills", true, true }, { "Fishing", false, nil, 1, nil, nil, 75 },
    { "Weapon Skills", true, true }, { "Swords", false, nil, 120, nil, nil, 300 } }
  C_SkillInfo = nil
  GetProfessions = function() end
  GetProfessionInfo = function() end
  GetNumSkillLines = function() return #oldLines end
  GetSkillLineInfo = function(i)
    local l = oldLines[i]
    return l[1], l[2], l[3], l[4], l[5], l[6], l[7]
  end
  ns.Account.Me().professions = {}
  ns.Routes.ReadProfessions()
  local names = {}
  for _, p in ipairs(ns.Account.Me().professions or {}) do
    names[p.name] = p
  end
  C_SkillInfo, GetProfessions, GetProfessionInfo = savedInfo, savedProfs, savedInfoFn
  GetNumSkillLines, GetSkillLineInfo = savedLines, savedLine
  ns.Account.Me().professions = saved
  ns.Events.Fire("ProfessionsChanged")
  assert(names.Enchanting and names.Enchanting.rank == 1 and names.Enchanting.max == 75 and not names.Swords,
    "TBC: Enchanting read from the old skill list")
end

-- The tab: the cheapest route to the target (no budget), then Enter buys the list.
SlashCmdList["AUCTIONDETONATOR"]("professions")
local pt = ns.ProfessionsTab.frame
assert(pt and pt:IsShown(), "the professions tab must show")
assert(pt.Budget == nil and pt.SellCrafts, "no budget box: a 'sell what you craft' box")
pt.Run.Calc:Click()
-- The Gear to disenchant card sits in the Level up's free slot; a line that is no Enchanting
-- material asks for one.
assert(pt.Run.Gear and pt.Run.Gear.Empty, "the gear card is there")
ns.DEGearCard.Update(pt.Run.Gear, { itemID = 2589, qty = 1 }, 1)
assert(pt.Run.Gear.Empty:GetText() ~= "" and pt.Run.Gear.Note:GetText() == "", "a linen line: pick a dust line")
ns.DEGearCard.Update(pt.Run.Gear, { itemID = 10940, qty = 5, unit = 1 }, 300)
assert(pt.Run.Gear.Note:GetText() ~= "", "a dust line names the material")
local routeText = pt.Summary:GetText()
assert(routeText:find("150", 1, true), "route text: " .. routeText)
assert(pt.Run.Buy:IsEnabled(), "the buy button is ready")
for _, line in ipairs(pt.Shopping.data) do
  if line.itemID == 2592 then woolLine = line end
end
local starts2, confirms2 = #calls.start, #calls.confirm
pt:Fire("OnKeyDown", "ENTER")
RunPending()
assert(#calls.start == starts2 + 1 and calls.start[#calls.start].itemID == 2592 and calls.start[#calls.start].qty == woolLine.qty,
  "Enter buys the wool line")
assert(#calls.confirm == confirms2 + 1, "the price fits the plan: it confirms by itself")
local doneLines, totalLines = ns.ShoppingRun.Progress()
assert(doneLines == 1 and totalLines == 1 and not ns.ShoppingRun.IsActive(), "the list is bought")
pt:Fire("OnKeyDown", "ENTER")
RunPending()
assert(#calls.start == starts2 + 1, "a bought list is never bought twice")
do
  -- A price someone else sent (guild sync, a shared string) is never a buying limit: the quote
  -- waits for a key press, and it is no "price went up" baseline.
  local c0 = #calls.confirm
  ns.ShoppingRun.Start({ { itemID = 2592, qty = 2, unit = 100000, imported = true } })
  ns.ShoppingRun.Next()
  RunPending()
  local job = ns.Buy.GetPending()
  assert(#calls.confirm == c0 and job and job.total and not job.confirmed and not job.priceJumped,
    "an imported plan price never confirms by itself")
  ns.ShoppingRun.Next() -- the key press
  RunPending()
  assert(#calls.confirm == c0 + 1, "a key press confirms it")
  ns.ShoppingRun.Stop()
  -- The line looks like yours, but the latest price now came from someone else.
  local record = ns.DB.GetRecord(2592)
  record.i = true
  ns.ShoppingRun.Start({ { itemID = 2592, qty = 2, unit = 1000 } })
  ns.ShoppingRun.Next()
  RunPending()
  assert(#calls.confirm == c0 + 1, "an imported latest price never confirms by itself")
  ns.ShoppingRun.Stop()
  record.i = nil
  confirms2 = confirms2 + 1 -- the key press above bought once
end
-- The game blocks the confirm without a key press: the next Enter confirms.
pt.Run.Calc:Click()
blockConfirmNext = true
pt:Fire("OnKeyDown", "ENTER")
RunPending()
assert(ns.Buy.IsAutoConfirmBlocked(), "a blocked confirm must be seen")
assert(ns.Tabs.GetMode() == (WINDOW_MODE and "window" or "shell"), "a blocked confirm must not switch to plan B")
assert(#calls.confirm == confirms2 + 1, "nothing confirmed yet")
pt:Fire("OnKeyDown", "ENTER")
RunPending()
assert(#calls.confirm == confirms2 + 2, "Enter confirms when the game wants a key")
assert(not ns.ShoppingRun.IsActive(), "the list is done")
-- Too expensive now: the plan says 100, the market wants 121.
ns.DB.SetSeen(2592, 100, 500, time())
pt.Run.Calc:Click()
local confirms3 = #calls.confirm
pt:Fire("OnKeyDown", "ENTER")
RunPending()
assert(#calls.confirm == confirms3, "over the plan: wait for a key, never pay more by itself")
ns.ShoppingRun.Stop()
-- Up to a skill: 150 -> 155 only buys what those 5 points need.
pt.Target:SetText("155")
assert(ns.ProfessionsTab.TargetFor({ rank = 150, max = 300 }) == 155, "a typed target counts")
assert(ns.ProfessionsTab.TargetFor({ rank = 160, max = 225 }) == 225, "under the skill of now: the cap of now")
pt.Run.Calc:Click()
assert(pt.Summary:GetText():find("150", 1, true) and pt.Summary:GetText():find("155", 1, true),
  "the route stops at the target skill: " .. pt.Summary:GetText())
do -- the recipes by color (09/11/2026): a title row first, a route recipe knows its skills, "+" to the queue
  local firstRoute, headers = nil, 0
  for _, d in ipairs(pt.Crafts.data) do
    if d.header then headers = headers + 1 elseif d.routeCount and not firstRoute then firstRoute = d end
  end
  assert(pt.Crafts.data[1].header and headers >= 1, "the list starts with a color title")
  assert(#pt.Shopping.data > 0 and firstRoute and firstRoute.skillFrom == 150, "the cart and the skill of each craft")
  local plusRow
  for i, d in ipairs(pt.Crafts.data) do if d == firstRoute then plusRow = pt.Crafts.rows[i] end end
  if plusRow then
    assert(plusRow.Add:IsShown() and plusRow.Range:GetText() ~= "", "+ and the color levels on the row")
    plusRow.Add:Click()
    assert(Asked() and Asked().Box:GetText() == tostring(firstRoute.routeCount), "+ asks how many, the route's number written")
    AnswerYes()
    assert(ns.CraftQueue.Has(firstRoute.id) and ns.CraftQueue.Get(firstRoute.id).leveling, "OK sends it to the Workshop")
    assert(pt.Status:GetText() == string.format(ns.L["CRAFTP_ADDED_QUEUE"], firstRoute.routeCount, firstRoute.name),
      "and the line says it went")
    ns.CraftQueue.Remove(firstRoute.id)
  end
end
pt.Shopping.rows[1]:Fire("OnClick")
RunPending()
assert(pt.Listings.Title:GetText():find(ns.Search.NameOf(pt.Shopping.data[1].itemID) or "?", 1, true),
  "a click on a cart line shows its listings")
-- The 31/10/2026 layout: a free 110 px slot under Next actions (another card goes there), a line
-- bought in part says how much on its chip, and Enter in the target box never buys.
do -- in a block: the main chunk is at its 200 locals
  assert(pt.Run.GearSlot and pt.Run.GearSlot:GetHeight() == 110, "a free slot under Next actions")
  local partLine = pt.Shopping.data[1]
  partLine.status, partLine.got = "partial", 1
  pt.Shopping:Refresh()
  assert(pt.Shopping.rows[1].Status.Text:GetText() == "1/" .. partLine.qty, "a part bought: got/qty")
  partLine.status, partLine.got = nil, nil
  pt.Target.HasFocus = function() return true end
  local startsTyping = #calls.start
  pt:Fire("OnKeyDown", "ENTER")
  RunPending()
  assert(#calls.start == startsTyping and not ns.ShoppingRun.IsActive(), "Enter in the target box never buys")
  pt.Target.HasFocus = nil
end
pt.Target:SetText("")
listings[2592] = nil

step("0.9.7: money boxes, example chart, bonus guard, Alerts help")
;(function()
  -- Prices typed the way the game writes them: letters never become digits (40g 50s was 4050g).
  local m = ns.Widgets.MoneyInput(UIParent)
  local g, s = m.boxes[1], m.boxes[2]
  g:SetText("40g")
  g:Fire("OnTextChanged", true)
  assert(g:GetText() == "40", "the g leaves the gold box, got " .. g:GetText())
  s:SetText("50s")
  s:Fire("OnTextChanged", true)
  assert(m:GetCopper() == 405000, "40g then 50s: 40g 50s, got " .. m:GetCopper())
  m:SetCopper(0)
  g:SetText("40g 50s 20c")
  g:Fire("OnTextChanged", true)
  assert(m:GetCopper() == 405020, "a whole price in the gold box fills every box, got " .. m:GetCopper())
  g:SetText("12abc")
  g:Fire("OnTextChanged", true)
  assert(g:GetText() == "12", "other letters are dropped")
  assert(ns.Widgets.ParseMoneyText("1g 5s") == 10500 and ns.Widgets.ParseMoneyText("12") == nil)
  -- The example chart (no history yet): hovering it shows nothing and never errors.
  local chart = ns.PriceChart.Create(UIParent, 300, 120)
  chart:SetItem(777011)
  chart.Help:Click() -- the "?" shows the faded example
  assert(chart.isSample, "an item with no sales shows the example on the ?")
  local realCursor = GetCursorPosition
  GetCursorPosition = function() return 150, 60 end
  chart.GetLeft, chart.GetBottom, chart.GetEffectiveScale = function() return 0 end, function() return 0 end,
    function() return 1 end
  chart.Hover:Fire("OnEnter") -- the mouse over a faded example point: no Lua error
  chart.Hover:Fire("OnLeave")
  GetCursorPosition = realCursor
  -- A bonus never priced is still guarded by the plain item's value (a typo needs a second press).
  ns.DB.GetItems()[777010] = nil
  SoldHistory(777010, 100000, 5)
  assert(ns.Pricing.Guard(777010) == 50000, "half of the market value")
  assert(ns.Pricing.Guard("777010:1234") == 25000, "a new bonus: a quarter of the plain item's value")
  -- The "?" of the Alerts screen opens the Alerts chapter.
  assert(ns.Manual.SCREEN_CHAPTERS.alerts == "ALERTS")
  local found = false
  for _, chapter in ipairs(ns.Manual.CHAPTERS) do
    if chapter.id == "ALERTS" then found = true end
  end
  assert(found and ns.L["MANUAL_ALERTS_TITLE"] ~= "MANUAL_ALERTS_TITLE", "the Alerts chapter and its text")
end)()

step("first run, options, slash")
SlashCmdList["AUCTIONDETONATOR"]("config")
SlashCmdList["AUCTIONDETONATOR"]("db")
SlashCmdList["AUCTIONDETONATOR"]("sell")
RunPending()
assert(sellFrame:IsShown())

step("prune and close")
AUCTIONDETONATOR_DB.markets[MARKET].items[1] = { m = 1, t = 0, q = 1, d = { [1] = { 1, 1, 1 } } }
ns.DB.Prune()
assert(ns.DB.GetLatest(1) == nil, "old item must be pruned")
FireGameEvent("AUCTION_HOUSE_CLOSED")
assert(not ns.Throttle.IsBusy())

step("the addon keeps 30 days of the account (the Companion keeps the rest)")
;(function()
  assert(ns.Util.KEEP_DAYS == 30, "30 days")
  local now = time()
  local old, recent = now - 40 * 86400, now - 2 * 86400
  local oldDay, recentDay = ns.DB.DayIndex(old), ns.DB.DayIndex(recent)
  local alt
  for _, record in ipairs(ns.Account.All()) do
    if record ~= ns.Account.Me() then alt = record end
  end
  assert(alt, "an alt to test with")
  -- An alt's ledger is pruned too (not only the character you play).
  alt.ledger = alt.ledger or { entries = {}, seen = {} }
  alt.ledger.entries = { { t = old, k = "sold", n = "Old", q = 1, g = 1 }, { t = recent, k = "sold", n = "New", q = 1, g = 1 } }
  alt.ledger.seen = { oldMail = old, newMail = recent }
  alt.finance.days[oldDay] = { loot = 1 }
  alt.finance.days[recentDay] = { loot = 1 }
  alt.worth = { [oldDay] = { 1, 0, 0 }, [recentDay] = { 2, 0, 0 } }
  alt.sniper = { lots = { Old = { { itemID = 1, qty = 1, unit = 1, t = old } } }, days = { [oldDay] = { spent = 5, profit = 9 },
    [recentDay] = { spent = 1, profit = 2, revenue = 3, cost = 1, units = 1 } }, spent = 999, revenue = 999 }
  ns.Ledger.Prune()
  ns.Finance.Prune()
  ns.Worth.Prune()
  ns.SniperBook.Prune()
  assert(#alt.ledger.entries == 1 and alt.ledger.entries[1].n == "New", "the alt's ledger: 30 days")
  assert(alt.ledger.seen.oldMail == nil and alt.ledger.seen.newMail, "letters counted: 30 days (+1)")
  assert(alt.finance.days[oldDay] == nil and alt.finance.days[recentDay], "the Vault: 30 days")
  assert(alt.worth[oldDay] == nil and alt.worth[recentDay], "net worth: 30 days")
  assert(alt.sniper.days[oldDay] == nil and alt.sniper.lots.Old == nil and alt.sniper.spent == nil,
    "the Sniper's book: 30 days, no lifetime totals")
  local stats = ns.SniperBook.Stats({ alt.key })
  assert(stats.spent == 1 and stats.revenue == 3 and stats.profit == 2, "its totals: the 30 days")
  -- The disenchant book and the gossip.
  local entries = ns.DisenchantLog.Entries()
  table.insert(entries, 1, { t = old, itemID = 1, name = "Old", mats = {}, paid = 0, source = "FOUND" })
  ns.DisenchantLog.Prune()
  for _, e in ipairs(ns.DisenchantLog.Entries()) do assert(e.t >= now - 30 * 86400, "disenchants: 30 days") end
  local news = ns.Activity.Entries()
  table.insert(news, 1, { t = old, kind = "sold" })
  ns.Activity.Add("sold", { item = "Linen Cloth", amount = 1 })
  for _, e in ipairs(ns.Activity.Entries()) do assert((e.t or 0) >= now - 30 * 86400, "gossip: 30 days") end
end)()

step("Auction invoices of commodities: the price is in the bid")
;(function()
  local entries = ns.Account.Me().ledger.entries
  local function Last() return entries[#entries] end
  -- WoW: Forever: a commodity sale says bid = price, buyout = 0 (the addon saved minus the cut).
  inbox = { { subject = "Auction successful: Invoice Ore", invoice = "seller", item = "Invoice Ore", bid = 4560, buyout = 0,
    cut = 228, deposit = 720, count = 8, money = 4332 + 720 } }
  ns.Ledger.ScanInbox()
  assert(Last().k == "sold" and Last().g == 4332 and Last().d == 720, "commodity sale: 4560 - 5% cut = " .. tostring(Last().g))
  -- No price at all on the invoice: the cut tells it (5%).
  inbox = { { subject = "Auction successful: Invoice Herb", invoice = "seller", item = "Invoice Herb", bid = 0, buyout = 0,
    cut = 50, count = 2, money = 950 } }
  ns.Ledger.ScanInbox()
  assert(Last().g == 950, "the price from the cut: " .. tostring(Last().g))
  -- A commodity purchase: buyout says the quantity, the bid the price.
  inbox = { { subject = "Auction won: Invoice Potion", invoice = "buyer", item = "Invoice Potion", bid = 2000, buyout = 10, count = 10 } }
  ns.Ledger.ScanInbox()
  assert(Last().k == "bought" and Last().g == 2000, "commodity purchase: " .. tostring(Last().g))
  -- An item: both say the price.
  inbox = { { subject = "Auction won: Invoice Sword", invoice = "buyer", item = "Invoice Sword", bid = 9000, buyout = 9000, count = 1 } }
  ns.Ledger.ScanInbox()
  assert(Last().g == 9000, "item purchase")
  inbox = {}
end)()

step("Companion link: ids, outbox, confirm, scan log, community prices, share option")
;(function()
  assert(ns.Config.Get("communityShare") == false and ns.Companion.Mode() == "unset", "nothing is shared until the player picks")
  assert(AUCTIONDETONATOR_DATA == nil and not ns.Companion.IsLinked(), "no Companion yet")
  -- A1: every new entry has its own id, without the Companion too.
  ns.Ledger.Add("sold", "Companion Test Cloth", 777002, 1, 500, 0, time())
  local ledger = ns.Account.Me().ledger.entries
  assert(type(ledger[#ledger].u) == "string" and #ledger[#ledger].u >= 10, "a new ledger entry has an id")
  local news = ns.Activity.Add("posted", { item = "Companion Test Cloth", key = "companion-1" })
  assert(news and news.u and news.u ~= ledger[#ledger].u, "a new Gossip entry has its own id")
  local de = ns.DisenchantLog.Record(777006, nil, { { itemID = 10940, qty = 1 } }, time())
  assert(de and de.u and de.u ~= news.u, "a new disenchant entry has an id")
  local ids = {}
  for _ = 1, 3000 do
    local id = ns.Companion.NewID(1000)
    assert(not ids[id], "ids never repeat")
    ids[id] = true
  end
  assert(AUCTIONDETONATOR_ACCOUNT.companion == nil, "no Companion: no outbox, nothing more is saved")
  -- A3: every scan and search is in the scan log.
  local scans = AUCTIONDETONATOR_DB.scans
  assert(type(scans) == "table" and #scans > 0, "the scans are logged")
  local last = scans[#scans]
  assert(last.u and last.m == MARKET and (last.k == "summary" or last.k == "search") and last.e >= last.t,
    "a scan has an id, a market, a kind and its times")

  -- With the data addon (the Companion is installed).
  ns.DB.SetSeen(777003, 100, 1, time())
  AUCTIONDETONATOR_DATA = { version = 1, generatedAt = time(), ack = {}, markets = { [MARKET] = { t = time(), items = {
    [777003] = { 1, time() - 86400, 5 },     -- older than our own price: ignored
    [777004] = { 4321, time() - 60, 7, 3 },  -- a price we never saw
    [777005] = { 1, time() + 86400, 1 },     -- from the future: refused
    bad = "x",
  } }, [7] = "broken" } }
  assert(ns.Companion.IsLinked())
  -- A2: the outbox keeps new entries until the Companion confirms them.
  ns.Ledger.Add("bought", "Companion Test Cloth", 777002, 1, 400, 0, time())
  local c = AUCTIONDETONATOR_ACCOUNT.companion
  assert(c and c.id and c.seq == 1 and #c.outbox == 1 and c.outbox[1].k == "ledger" and c.outbox[1].e.u,
    "linked: the outbox keeps the entry")
  ns.Activity.Add("posted", { item = "Companion Test Cloth", key = "companion-2" })
  assert(#c.outbox == 2 and c.outbox[2].k == "activity", "the Gossip goes to the outbox too")
  local savedMax = ns.Companion.OUTBOX_MAX
  ns.Companion.OUTBOX_MAX = 3
  ns.Companion.LogScan("search", time() - 2, time(), 4, true)
  ns.Companion.LogScan("search", time() - 2, time(), 4, true)
  ns.Companion.OUTBOX_MAX = savedMax
  assert(#c.outbox == 3 and c.lost == 1 and c.outbox[1].s == 2, "a full outbox drops the oldest and counts it")
  AUCTIONDETONATOR_DATA.ack["someone else"] = 99
  assert(ns.Companion.ApplyAck() == 0, "another account's confirmation changes nothing")
  AUCTIONDETONATOR_DATA.ack[c.id] = 3
  assert(ns.Companion.ApplyAck() == 2 and #c.outbox == 1 and c.outbox[1].s == 4, "confirmed entries are forgotten")
  -- A8: community prices come in only in the shared mode, marked as imported; our own newer price wins.
  local count
  assert(not ns.Companion.Import(), "no answer yet: no community price comes in")
  ns.Config.Set("dataMode", "shared")
  assert(ns.Companion.Import(function(n) count = n end), "a new data addon is read")
  RunPending()
  assert(count == 1, "one community price is new: " .. tostring(count))
  local price, _, quantity, imported = ns.DB.GetLatest(777004)
  assert(price == 4321 and quantity == 7 and imported, "the community price is marked as imported")
  assert(ns.DB.GetLatest(777003) == 100, "our own newer price wins")
  assert(ns.DB.GetLatest(777005) == nil, "a price from the future is refused")
  assert(not ns.Companion.Import(), "the same data addon is read once")
  -- A market the Companion adds later is read, even when its prices are older than the others.
  AUCTIONDETONATOR_DATA.markets["US:pvp:Alliance"] = { t = time() - 600, items = { [777007] = { 900, time() - 600, 2 } } }
  count = nil
  assert(ns.Companion.Import(function(n) count = n end), "a market added later is read")
  RunPending()
  assert(count == 1 and ns.DB.GetLatest(777007, "US:pvp:Alliance") == 900, "its price came in")
  assert(not ns.Companion.Import(), "and only once")
  AUCTIONDETONATOR_DATA.markets["US:pvp:Alliance"] = nil
  -- Each character knows its market (the Companion fetches it before the first scan).
  assert(ns.Account.Me().market == MARKET, "the character's market: " .. tostring(ns.Account.Me().market))
  -- The region comes from the game's number; a name the server does not know becomes "R<n>".
  do
    local savedRegion, savedName = GetCurrentRegion, GetCurrentRegionName
    GetCurrentRegion = function() return 3 end
    assert(ns.Compat.GetRegion() == "EU", "region 3 is EU")
    GetCurrentRegion = function() return 72 end
    GetCurrentRegionName = function() return "kr" end
    assert(ns.Compat.GetRegion() == "KR", "an unknown number with a known name")
    GetCurrentRegionName = function() return "Test Region" end
    assert(ns.Compat.GetRegion() == "R72", "an unknown name: R<n>")
    GetCurrentRegion, GetCurrentRegionName = savedRegion, savedName
    assert(ns.Compat.GetRegion() == "US")
  end
  -- A neutral auction house (Gadgetzan) has its own market; away from it, the faction's.
  do
    local savedMap, savedOpen = C_Map, ns.ahOpen
    C_Map = { GetBestMapForUnit = function() return 1446 end }
    ns.ahOpen = true
    assert(ns.Compat.GetMarketKey():match(":Neutral$"), "at the neutral auction house: " .. ns.Compat.GetMarketKey())
    assert(ns.Compat.GetMarketKey("Horde") == "US:pvp:Horde", "a faction asked for by name stays")
    ns.ahOpen = false
    assert(ns.Compat.GetMarketKey() == MARKET, "away from the auction house: the faction's market")
    C_Map, ns.ahOpen = savedMap, savedOpen
  end
  -- A9: at a scan, until the player answers: shared or 100% local? Escape is no answer.
  ns.Config.Set("dataMode", "unset")
  ns.Companion.modeAskedNow = nil
  lastPopup = nil
  ns.Events.Fire("ScanStarted")
  local modeAsk = Asked()
  assert(modeAsk and not lastPopup, "the first scan asks, in our own window")
  assert(modeAsk.Prompt:GetText() == L["DATA_MODE_ASK"] and not modeAsk.Box:IsShown(), "with the question")
  assert(modeAsk.Accept:GetText() == L["DATA_MODE_SHARED"] and modeAsk.Cancel:GetText() == L["DATA_MODE_LOCAL"],
    "two buttons")
  modeAsk:Hide()
  assert(ns.Companion.Mode() == "unset", "Escape is no answer")
  assert(not ns.Companion.AskMode() and not Asked(), "once a session while there is no answer")
  ns.Companion.modeAskedNow = nil
  assert(ns.Companion.AskMode() and Asked(), "asked again next session")
  AnswerYes()
  assert(ns.Companion.Mode() == "shared" and ns.Config.Get("communityShare") and ns.Companion.ShareEnabled(),
    "Share: shared mode (and communityShare for older Companions)")
  ns.Companion.modeAskedNow = nil
  assert(not ns.Companion.AskMode(), "answered: never asked again")
  -- 100% local: the community prices leave, your own scans stay, nothing new comes in.
  assert(ns.DB.GetLatest(777004) == 4321 and ns.DB.GetLatest(777003) == 100, "before: a community price and one of ours")
  ns.Config.Set("dataMode", "unset")
  ns.Companion.modeAskedNow = nil
  assert(ns.Companion.AskMode() and Asked(), "asked")
  Asked().Cancel:Click()
  assert(ns.Companion.Mode() == "local" and not ns.Config.Get("communityShare") and not ns.Companion.ShareEnabled(), "100% local")
  assert(ns.DB.GetLatest(777004) == nil, "the community price is gone")
  assert(ns.DB.GetLatest(777003) == 100, "our own price stays")
  assert(AUCTIONDETONATOR_ACCOUNT.companion.importedMarkets == nil, "the markets will be read again if you share")
  assert(not ns.Companion.Import(), "local: no community price comes in")
  ns.Companion.staleSaid = nil
  assert(not ns.Companion.SayIfStale(), "local: nothing to say about community prices")
  ns.Companion.modeAskedNow = nil
  assert(not ns.Companion.AskMode(), "local is an answer too")
  -- Back to shared (the options page): the prices of the data addon come in again.
  ns.Companion.SetMode("shared")
  RunPending()
  assert(ns.DB.GetLatest(777004) == 4321, "shared again: the community price is back")
  assert(not ns.Companion.SetMode("cloud"), "an unknown mode is refused")
  -- The community prices are never saved (saved, the file grew to millions of lines and the game
  -- crashed at a /reload): they go at logout and come again from the data addon at the next login.
  do
    local own = ns.DB.GetRecord(777003)
    local function DaysText()
      local parts = {}
      for day, row in pairs(ns.DB.DayRows(own)) do
        parts[#parts + 1] = day .. "=" .. table.concat(row, ",")
      end
      table.sort(parts)
      return table.concat(parts, ";")
    end
    local before = DaysText()
    assert(ns.DB.Merge(777003, 90, time(), 3, nil, "companion"), "a community price for an item of yours")
    assert(DaysText() == before, "it adds nothing to your own days (it would come again at every login)")
    FireGameEvent("PLAYER_LOGOUT")
    assert(ns.DB.GetLatest(777004) == nil, "logout: the community price is not saved")
    assert(ns.DB.GetRecord(777003) and ns.DB.GetRecord(777003).d, "logout: your own record stays")
    assert(AUCTIONDETONATOR_ACCOUNT.companion.importedMarkets == nil, "logout: the markets are read again at the next login")
    assert(ns.Companion.Import(), "the next login reads the data addon again")
    RunPending()
    assert(ns.DB.GetLatest(777004) == 4321, "and the community price is back")
  end
  -- The old "yes" (communityShare) becomes the shared mode once; an old "no" is asked again.
  do
    local saved = {}
    ns.Config.Init(saved)
    assert(saved.dataMode == "unset", "a new player: unset")
    local old = { communityShare = true, shareAsked = true }
    ns.Config.Init(old)
    assert(old.dataMode == "shared" and old.shareAsked == nil, "an old yes: shared")
    local no = { communityShare = false, shareAsked = true }
    ns.Config.Init(no)
    assert(no.dataMode == "unset", "an old no: asked again")
    ns.Config.Init(AUCTIONDETONATOR_CONFIG)
  end
  -- At the auction house, once a session: how old the community prices are.
  ns.Companion.staleSaid = nil
  AUCTIONDETONATOR_DATA.markets[MARKET].t = time() - 600
  assert(not ns.Companion.SayIfStale(), "10 minutes old: nothing to say")
  AUCTIONDETONATOR_DATA.markets[MARKET].t = time() - 3 * 3600
  assert(ns.Companion.SayIfStale(), "3 hours old: says so")
  assert(not ns.Companion.SayIfStale(), "once a session")
  ns.Companion.staleSaid = nil
  local savedMarkets = AUCTIONDETONATOR_DATA.markets
  AUCTIONDETONATOR_DATA.markets = {}
  assert(ns.Companion.SayIfStale(), "no prices for this market: says so")
  AUCTIONDETONATOR_DATA.markets = savedMarkets
  ns.Companion.staleSaid = nil
  -- The market's own auction house (10/11/2026): the Companion follows it, so the data addon has
  -- its prices (src = "house") and the price of every item in each of the last 720 hours.
  do
    local function Join(list)
      return table.concat(list, ",")
    end
    assert(Join(ns.Companion.DecodeSlots("*2,2s*3,,2x", 7)) == "0,0,100,100,100,0,105", "the slots text: runs, empty hours, base 36")
    assert(Join(ns.Companion.DecodeSlots("", 3)) == "0,0,0" and Join(ns.Companion.DecodeSlots(nil, 2)) == "0,0", "no text: empty hours")
    assert(Join(ns.Companion.DecodeSlots("7", 3)) == "7,0,0", "a short text: the rest is empty")
    assert(Join(ns.Companion.DecodeSlots("7*9", 3)) == "7,7,7", "never more than the slots")
    assert(Join(ns.Companion.DecodeSlots("!!,x y,5", 3)) == "0,0,5", "a broken token is an empty hour")

    local now = time()
    local hour = math.floor(now / 3600) * 3600
    -- 671 empty hours, 80 copper two days ago, 45 empty hours, then 100, 110 and 120 in the last 3 hours.
    local text = "*in,28,*19,2s,32,3c"
    assert(ns.Companion.MarketHistory(777100) == nil and ns.Companion.MarketPoints(777100, 30) == nil, "no history yet")
    AUCTIONDETONATOR_DATA.history = { [MARKET] = { t0 = hour - 719 * 3600, step = 3600, n = 720, items = { [777100] = text, [777102] = "" } },
      broken = "x" }
    local series = ns.Companion.MarketHistory(777100)
    assert(series and series.n == 720 and series.values[720] == 120 and series.values[719] == 110 and series.values[718] == 100,
      "the last three hours of the item")
    assert(series.values[672] == 80 and series.values[671] == 0 and series.values[673] == 0, "and two days ago")
    assert(ns.Companion.MarketHistory(777100) == series, "decoded once")
    assert(ns.Companion.MarketHistory(777101) == nil and ns.Companion.MarketHistory(777102) == nil, "an item without history")
    assert(ns.Companion.MarketHistory("777100:14304") == nil, "a random bonus has no history")
    assert(ns.Companion.MarketHistory(777100, "US:other:Horde") == nil, "another market has none")

    -- 24 hours: one point per hour that has a price.
    local day = ns.Companion.MarketPoints(777100, 1)
    assert(#day == 3 and day[3].mid == 120 and day[2].mid == 110 and day[1].mid == 100, "the last 24 hours, by the hour")
    assert(day[3].slot == 23 and day[1].slot == 21 and day[3].time == hour and day[3].row.market, "each hour at its place")
    -- 30 days: one point per day, with the day's lowest and highest.
    local month, isMarket = ns.PriceChart.Points(777100, 30)
    assert(isMarket == true and #month >= 2, "the chart takes the market's history")
    local today = ns.DB.DayIndex(now)
    assert(month[1].day == today - 2 and month[1].low == 80 and month[1].high == 80 and month[1].slot == 27, "two days ago: 80")
    local last = month[#month]
    assert(last.day == today and last.high == 120 and last.low >= 100 and last.mid >= last.low and last.mid <= 120 and last.row.market,
      "today: the lowest, the highest and the mean of its hours")
    local week = ns.Companion.MarketPoints(777100, 7)
    assert(week[1].day == today - 2 and week[1].slot == 4, "7 days: the same days at their place")
    -- The "7 days" next to the chart is the chart's own dashed line (never another number).
    local average = ns.PriceChart.MarketAverage(777100, 7)
    assert(average and average == ns.PriceChart.Scale(ns.PriceChart.Points(777100, 7)).average and average >= 80 and average <= 120,
      "the 7 days average of the market, as the chart draws it")
    assert(ns.PriceChart.MarketAverage(777100) == average, "7 days by default")
    assert(ns.PriceChart.MarketAverage(777101, 7) == nil and ns.PriceChart.MarketAverage("777100:14304", 7) == nil,
      "no history (or a random bonus): no market average, the old value stays")
    -- An item without history: what sold in your own scans, as before.
    local own, ownIsMarket = ns.PriceChart.Points(2589, 30)
    assert(type(own) == "table" and not ownIsMarket, "no history: the old chart")
    -- 100% local: no history at all.
    local savedMode = AUCTIONDETONATOR_CONFIG.dataMode
    ns.Config.Set("dataMode", "local")
    assert(ns.Companion.MarketHistory(777100) == nil and ns.Companion.MarketPoints(777100, 30) == nil, "100% local: nothing from the Companion")
    ns.Config.Set("dataMode", savedMode)

    -- The house's prices: the market's prices are its own auction house's list.
    assert(not ns.Companion.HasHouse(), "community prices: not the house's")
    AUCTIONDETONATOR_DATA.markets[MARKET].src = "house"
    assert(ns.Companion.HasHouse() and not ns.Companion.HasHouse("US:other:Horde"), "the house's prices, for this market only")
    -- Prices older than two and a half hours: a newer list waits for a /reload.
    ns.Companion.staleSaid = nil
    AUCTIONDETONATOR_DATA.markets[MARKET].t = time() - 100 * 60
    assert(not ns.Companion.SayIfStale(), "100 minutes old: nothing newer may be waiting")
    AUCTIONDETONATOR_DATA.markets[MARKET].t = time() - 3 * 3600
    assert(ns.Companion.SayIfStale(), "3 hours old: says so")
    AUCTIONDETONATOR_DATA.markets[MARKET].t = time()
    AUCTIONDETONATOR_DATA.markets[MARKET].src = nil
    AUCTIONDETONATOR_DATA.history = nil
    ns.Companion.staleSaid = nil
  end
  -- A10: lists made in the Companion come in; a list changed here later stays as it is here.
  ns.Lists.Create("Farm")
  AUCTIONDETONATOR_LISTS.lists["Farm"].u = time() + 100 -- edited in the game after the app
  ns.Lists.Create("Velha")
  AUCTIONDETONATOR_LISTS.lists["Velha"].u = time() - 10
  AUCTIONDETONATOR_DATA.lists = {
    ["Do App"] = { u = time(), items = { { 2589, 20, 150 }, { 2770, 5 }, { "x" } } },
    ["Farm"] = { u = time(), items = { { 1, 1 } } },
    ["Bad:Name"] = { u = time(), items = {} },
  }
  AUCTIONDETONATOR_DATA.deletedLists = { ["Velha"] = time() }
  assert(ns.Companion.ImportLists() == 2, "one list comes in, one deleted list goes away")
  local fromApp = ns.Lists.Get("Do App")
  assert(fromApp and fromApp.app and #fromApp.items == 2 and fromApp.items[1].target == 150 and fromApp.items[2].qty == 5,
    "the app's list, with quantities and target prices")
  assert(#ns.Lists.Get("Farm").items == 0, "our newer list stays")
  assert(ns.Lists.Get("Velha") == nil and ns.Lists.Get("Bad:Name") == nil, "deleted in the app; bad names refused")
  assert(ns.Companion.ImportLists() == 0, "nothing new the second time")
  ns.Lists.Delete("Farm")
  assert(AUCTIONDETONATOR_LISTS.deleted["Farm"], "a deleted list is remembered for the app")
  ns.Lists.Delete("Do App")
  do
    -- Caps: no control bytes in a name, a target of 0 or less is none, at most MAX_ITEMS items
    -- and MAX_LISTS lists.
    local many = {}
    for i = 1, ns.Lists.MAX_ITEMS + 50 do many[i] = { 1000 + i, 1, i == 1 and -5 or nil } end
    AUCTIONDETONATOR_DATA.deletedLists = nil
    AUCTIONDETONATOR_DATA.lists = { ["Big"] = { u = time(), items = many },
      ["Ctl\1Name"] = { u = time(), items = { { 2589, 1 } } } }
    assert(ns.Companion.ImportLists() == 1, "the list with a control byte is refused")
    local big = ns.Lists.Get("Big")
    assert(#big.items == ns.Lists.MAX_ITEMS and big.items[1].target == nil, "items capped, a negative target is none")
    local flood = {}
    for i = 1, ns.Lists.MAX_LISTS + 10 do flood["Flood " .. i] = { u = time(), items = {} } end
    AUCTIONDETONATOR_DATA.lists = flood
    ns.Companion.ImportLists()
    local total = 0
    for _ in pairs(AUCTIONDETONATOR_LISTS.lists) do total = total + 1 end
    assert(total == ns.Lists.MAX_LISTS, "lists capped: " .. total)
    for name in pairs(flood) do AUCTIONDETONATOR_LISTS.lists[name] = nil end
    AUCTIONDETONATOR_LISTS.lists["Big"] = nil
    AUCTIONDETONATOR_DATA.lists = nil
  end
  -- After a scan, closing the auction house asks nothing and reloads nothing (11/11/2026): the
  -- Companion brings the house's prices of every hour, and your scans reach it at the next logout.
  local reloadsBefore = reloads
  do
    assert(ns.Companion.OnAuctionHouseClosed == nil and ns.Companion.OnAuctionHouseHide == nil
      and AUCTIONDETONATOR_CONFIG.companionReload == nil and ns.Config.Get("companionReload") == nil,
      "the question, the reload by itself and their setting are gone")
    local wasOpen = ns.ahOpen
    lastPopup = nil
    ns.Companion.LogScan("summary", time() - 5, time(), 10, true)
    local realKeyDown = IsKeyDown
    IsKeyDown = function(key) return key == "ESCAPE" end
    FireGameEvent("AUCTION_HOUSE_CLOSED")
    IsKeyDown = realKeyDown
    RunPending()
    assert(not lastPopup and not Asked() and reloads == reloadsBefore, "a scan, then the auction house closes: no question, no reload")
    if wasOpen then
      FireGameEvent("AUCTION_HOUSE_SHOW")
      RunPending()
    end
  end
  -- The reload question (Dialogs.ConfirmReload). WoW: Forever reloads only from the game's own
  -- popup (our window's Yes was blocked, 10/11/2026): the reload question, and only it, asks there.
  -- Enter answers Yes. The chat box is never touched.
  do
    local chatText
    local realOpenChat = ChatFrame_OpenChat
    ChatFrame_OpenChat = function(text) chatText = text end
    local popup = StaticPopupDialogs["AUCTIONDETONATOR_RELOAD"]
    local function AskReload()
      return ns.Dialogs.ConfirmReload("Reload now?")
    end
    local function Line(key)
      return string.format(ns.L[key], "/reload")
    end
    ns.Dialogs.ForgetReloadForTests()
    lastPopup = nil
    assert(AskReload() and not Asked(), "asks for a /reload, not in our window")
    assert(lastPopup and lastPopup.name == "AUCTIONDETONATOR_RELOAD", "the reload question is the game's popup")
    assert(lastPopup.text:find(ns.L["RELOAD_ENTER_HINT"], 1, true) and popup.enterClicksFirstButton,
      "Enter answers Yes, and it says so")
    -- Yes: the reload is asked inside the click (or Enter) on the game's button.
    popup.OnAccept(nil, lastPopup.data)
    assert(reloads == reloadsBefore + 1, "Yes reloads")
    -- No: a chat line says /reload fixes the mark; a game action blocked later says it once more.
    lastPopup = nil
    RunPending() -- (the reload above, in the fake client, leaves us here: turned down)
    assert(ns.Config.Get("reloadBlocked").popup == true and chatText == nil, "turned down: remembered, the chat box never touched")
    ns.Dialogs.ForgetReloadForTests()
    lastPopup = nil
    AskReload()
    popup.OnCancel()
    assert(ChatHas(Line("RELOAD_LATER")), "No: the chat says /reload fixes it")
    FireGameEvent("ADDON_ACTION_FORBIDDEN", "AuctionDetonator", "PurchaseSlot()")
    assert(ChatHas(Line("RELOAD_FIXES_BLOCK")), "a game action blocked after No: /reload fixes it")
    local said = #chat
    FireGameEvent("ADDON_ACTION_FORBIDDEN", "AuctionDetonator", "UseContainerItem()")
    assert(#chat == said, "said once")
    -- A reload from a button of ours the game turned down: the game's popup asks instead.
    ns.Dialogs.ForgetReloadForTests()
    lastPopup = nil
    assert(ns.Dialogs.Reload("click") and reloads == reloadsBefore + 2, "a click of ours tries the reload")
    local errorsBefore = #ns.errors
    FireGameEvent("ADDON_ACTION_BLOCKED", "AuctionDetonator", "reload()")
    local kept = AUCTIONDETONATOR_DB.blocked[#AUCTIONDETONATOR_DB.blocked]
    assert(ns.Config.Get("reloadBlocked").click == true, "the game said no (\"reload()\", lower case): remembered at once")
    assert(kept.f == "reload()" and kept.k == "click" and #ns.errors == errorsBefore + 1, "the blocked call is kept by name")
    table.remove(ns.errors)
    assert(lastPopup and lastPopup.text:find(ns.L["RELOAD_ASK"], 1, true), "then the game's popup asks for it")
    lastPopup = nil
    assert(not ns.Dialogs.Reload("click") and lastPopup and reloads == reloadsBefore + 2,
      "a way turned down before: straight to the game's popup, no new try")
    RunPending()
    FireGameEvent("ADDON_ACTION_BLOCKED", "SomeOtherAddon", "Foo()")
    assert(AUCTIONDETONATOR_DB.blocked[#AUCTIONDETONATOR_DB.blocked] == kept, "another addon's blocked call is not ours")
    AUCTIONDETONATOR_DB.blocked = nil
    -- The Gamepad UI never gets the game's popup (it froze the controller): our window asks.
    ns.Dialogs.ForgetReloadForTests()
    local realGamepad = ns.Compat.IsGamepadUI
    ns.Compat.IsGamepadUI = function() return true end
    lastPopup = nil
    assert(AskReload() and Asked() and not lastPopup, "Gamepad UI: our own window asks")
    assert(Asked().enterYes and Asked().Prompt:GetText():find(ns.L["RELOAD_ENTER_HINT"], 1, true), "Enter answers Yes there too")
    Asked():Fire("OnKeyDown", "ENTER")
    assert(reloads == reloadsBefore + 3 and not Asked(), "Enter reloads")
    RunPending() -- still here: turned down
    assert(ns.Config.Get("reloadBlocked").key == true and not lastPopup and chatText == nil
      and ChatHas(Line("RELOAD_PRESS_ENTER")), "turned down there: a chat line says to type /reload")
    ns.Compat.IsGamepadUI = realGamepad
    -- Enter answers only a reload question, never another one.
    local answered = false
    ns.Dialogs.Confirm("Another question?", function() answered = true end)
    Asked():Fire("OnKeyDown", "ENTER")
    assert(Asked() and not answered, "Enter does not answer another question")
    Asked():Hide()
    lastPopup = nil
    ns.Dialogs.ForgetReloadForTests()
    ChatFrame_OpenChat = realOpenChat
  end
  AUCTIONDETONATOR_DATA.version = 99
  assert(not ns.Companion.IsLinked(), "a data addon from another version is ignored")
  AUCTIONDETONATOR_DATA = nil
  -- The account from the cloud copy (a new PC, 09/11/2026): at login the addon adds what it does not
  -- have, never replaces what this PC has, once per file version.
  do
    local me = ns.Account.Me()
    local store = ns.Account.Store()
    local savedMode = AUCTIONDETONATOR_CONFIG.dataMode
    local myName, myLedger = me.name, me.ledger
    local hadLedger = #(me.ledger.entries or {}) > 0
    local savedCompanion = store.companion
    AUCTIONDETONATOR_CONFIG.dataMode = "unset"
    local function Restore(file, stamp, chars)
      return { file = file, stamp = stamp, data = {
        AUCTIONDETONATOR_ACCOUNT = { chars = chars, contacts = { ["manual:friend"] = { name = "Friend" } },
          companion = { id = "the-other-pc", outbox = {} } },
        AUCTIONDETONATOR_DB = { markets = { ["US:test:restore"] = { items = { [999001] = { m = 5, t = 1 } } } } },
        AUCTIONDETONATOR_LISTS = { lists = { ["From the cloud"] = { items = {} } } },
        AUCTIONDETONATOR_CONFIG = { dataMode = "shared", undercut = 7 },
      } }
    end
    AUCTIONDETONATOR_DATA = { version = 1, generatedAt = 0, ack = {}, markets = {}, restore = {
      Restore("_forever_--aaaa.lua.gz", 1000, {
        [me.key] = { name = "OldName", ledger = { entries = { { k = "cloud-1" } }, seen = { ["cloud-1"] = 1 } } },
        ["Player-9-CLOUDALT"] = { name = "Cloudalt", class = "MAGE", faction = me.faction, ruleset = me.ruleset },
      }),
    } }
    local files, chars, items = ns.Companion.ApplyRestore()
    assert(files == 1 and chars == 1 and items == 1, "one file: one new alt, one price: " .. files .. " " .. chars .. " " .. items)
    assert(store.chars["Player-9-CLOUDALT"] and store.chars["Player-9-CLOUDALT"].name == "Cloudalt", "the alt is here now")
    assert(me.name == myName, "what this PC has stays (the name)")
    if hadLedger then
      assert(me.ledger == myLedger, "a ledger this PC has stays")
    else
      assert(me.ledger.entries[1].k == "cloud-1", "an empty ledger takes the cloud's")
    end
    assert(store.contacts["manual:friend"], "the alts added by hand come too")
    assert(store.companion == savedCompanion and (not store.companion or store.companion.id ~= "the-other-pc"),
      "the Companion's outbox id stays this PC's")
    assert(AUCTIONDETONATOR_DB.markets["US:test:restore"].items[999001].m == 5, "the prices of the other PC")
    assert(AUCTIONDETONATOR_LISTS.lists["From the cloud"], "the lists")
    assert(AUCTIONDETONATOR_CONFIG.dataMode == "shared", "the choice of the other PC, when this PC never asked")
    assert(store.restoredFrom["_forever_--aaaa.lua.gz"] == 1000, "read: the Companion stops sending it")
    assert(select(1, ns.Companion.ApplyRestore()) == 0, "once per file version")
    -- Another WoW account's file (none of its characters here, this PC knows more than one): read, not added.
    AUCTIONDETONATOR_DATA.restore[2] = Restore("_forever_--bbbb.lua.gz", 2000,
      { ["Player-9-STRANGER"] = { name = "Stranger" } })
    assert(select(1, ns.Companion.ApplyRestore()) == 0 and not store.chars["Player-9-STRANGER"],
      "another account's file is not mixed in")
    assert(store.restoredFrom["_forever_--bbbb.lua.gz"] == 2000, "but it is marked read")
    -- 100% local: nothing from the cloud.
    AUCTIONDETONATOR_CONFIG.dataMode = "local"
    AUCTIONDETONATOR_DATA.restore[3] = Restore("_forever_--cccc.lua.gz", 3000, { [me.key] = { name = "X" } })
    assert(select(1, ns.Companion.ApplyRestore()) == 0 and store.restoredFrom["_forever_--cccc.lua.gz"] == nil,
      "100% local: the cloud copy is left alone")
    -- 13/11/2026: a character deleted in the game and forgotten never comes back from the cloud copy.
    AUCTIONDETONATOR_CONFIG.dataMode = "shared"
    store.chars["Player-9-CLOUDALT"].lastSeen = time() - 100
    SlashCmdList["AUCTIONDETONATOR"]("forget cloudalt")
    assert(not store.chars["Player-9-CLOUDALT"] and store.forgotten["Player-9-CLOUDALT"],
      "/adeto forget: out of the lists, remembered as forgotten")
    SlashCmdList["AUCTIONDETONATOR"]("forget " .. me.name)
    assert(store.chars[me.key] and not store.forgotten[me.key], "never the character you play")
    AUCTIONDETONATOR_DATA.restore = { Restore("_forever_--dddd.lua.gz", 4000, { [me.key] = { name = "X" },
      ["Player-9-CLOUDALT"] = { name = "Cloudalt", lastSeen = time() - 100 } }) }
    ns.Companion.ApplyRestore()
    assert(not store.chars["Player-9-CLOUDALT"], "the cloud copy does not bring it back")
    AUCTIONDETONATOR_DATA.restore = { Restore("_forever_--eeee.lua.gz", 5000, { [me.key] = { name = "X" },
      ["Player-9-CLOUDALT"] = { name = "Cloudalt", lastSeen = time() + 100 } }) }
    ns.Companion.ApplyRestore()
    assert(store.chars["Player-9-CLOUDALT"], "played after it was forgotten (another PC): it comes back")
    -- Removed in the Companion (D.forget): forgotten here too; never the one you play.
    store.chars["Player-9-CLOUDALT"].lastSeen = time() - 100
    AUCTIONDETONATOR_DATA.forget = { ["Player-9-CLOUDALT"] = time() }
    assert(ns.Companion.ApplyForget() == 1 and not store.chars["Player-9-CLOUDALT"], "removed in the Companion: forgotten")
    AUCTIONDETONATOR_DATA.forget = { [me.key] = time() }
    assert(ns.Companion.ApplyForget() == 0 and store.chars[me.key], "the Companion never removes the one you play")
    AUCTIONDETONATOR_DATA.forget = nil
    -- Forgotten on another PC: the mark comes with its copy.
    store.chars["Player-9-OTHERALT"] = { name = "Otheralt", lastSeen = time() - 500 }
    local marked = Restore("_forever_--ffff.lua.gz", 6000, { [me.key] = { name = "X" } })
    marked.data.AUCTIONDETONATOR_ACCOUNT.forgotten = { ["Player-9-OTHERALT"] = time() - 10 }
    AUCTIONDETONATOR_DATA.restore = { marked }
    ns.Companion.ApplyRestore()
    assert(not store.chars["Player-9-OTHERALT"], "forgotten on another PC: forgotten here")
    store.forgotten = nil
    -- Clean up.
    store.chars["Player-9-CLOUDALT"], store.contacts["manual:friend"] = nil, nil
    AUCTIONDETONATOR_DB.markets["US:test:restore"], AUCTIONDETONATOR_LISTS.lists["From the cloud"] = nil, nil
    store.restoredFrom = nil
    AUCTIONDETONATOR_CONFIG.dataMode, AUCTIONDETONATOR_CONFIG.undercut = savedMode, nil
    me.ledger = myLedger
    ns.Config.Init(AUCTIONDETONATOR_CONFIG)
  end
  AUCTIONDETONATOR_DATA = nil
  -- A trainer recipe is offered only from the level a trainer teaches it at (the game table does not
  -- say it): the Fish Attractor showed at 145, taught at 150 (10/11/2026). Yellow until a trainer says.
  if ns.SkillRanges and ns.SkillRanges.recipes then
    local Lv = ns.Leveling
    local recipeID = next(ns.SkillRanges.recipes)
    local realName = Lv.RecipeName
    Lv.RecipeName = function(id) if id == recipeID then return "Test Attractor" end return realName(id) end
    Lv.ForgetNamesForTests()
    local store = ns.Account.Store()
    local saved = store.trainerLevels
    store.trainerLevels = {}
    assert(Lv.LearnLevel(recipeID, 150) == 150, "no trainer seen: from yellow, never 10 before")
    local realNum, realInfo, realReq = GetNumTrainerServices, GetTrainerServiceInfo, GetTrainerServiceSkillReq
    GetNumTrainerServices = function() return 2 end
    GetTrainerServiceInfo = function(i) return i == 1 and "Test Attractor" or "Expert Engineering" end
    GetTrainerServiceSkillReq = function(i) if i == 1 then return "Engineering", 140, true end return "Engineering", 125, true end
    -- What the trainer asks: the recipe's cost, and the rank's (Expert opens 225) for a profession you have.
    local realCost, realProfessions = GetTrainerServiceCost, Lv.Professions
    GetTrainerServiceCost = function(i) return i == 1 and 900 or 5000 end
    Lv.Professions = function() return { { name = "Engineering", id = 202, rank = 125, max = 150 } } end
    FireGameEvent("TRAINER_SHOW")
    assert(Lv.LearnLevel(recipeID, 150) == 140, "the trainer said 140: " .. tostring(Lv.LearnLevel(recipeID, 150)))
    assert(Lv.TrainerCost(recipeID) == 900, "the recipe costs 9s at the trainer")
    assert(Lv.RankCost("Engineering", 225) == 5000 and Lv.RankCost("Tailoring", 225) == nil, "Expert Engineering: 50s")
    -- Who teaches it, and where (19/11/2026, Jamil: "it says the trainer. But which trainer?"). No NPC
    -- was open above: the skill is known, the trainer is not.
    do
      local L = ns.L
      local line = ns.SkillRanges.recipes[recipeID][1]
      local savedTrainers, savedOf, savedNpc = store.trainers, store.trainerOf, npcUnit
      local savedMap = { mapID = fakeMap.mapID, x = fakeMap.x, y = fakeMap.y, zone = fakeMap.zone, subzone = fakeMap.subzone }
      store.trainers, store.trainerOf = nil, nil
      local teacher = Lv.Teacher(recipeID, 150)
      assert(teacher.kind == "trainer" and teacher.at == 140, "a trainer showed it, nobody knows which: " .. tostring(teacher.kind))
      local lines = Lv.LearnLines(recipeID, 150)
      assert(#lines == 2 and lines[1] == string.format(L["RCARD_LEARN_TRAINER"], 140) and lines[2] == L["LEARN_OPEN_ONCE"],
        "the skill, and: open the trainer once more")
      assert(Lv.LearnNote(recipeID, 150) == L["PROF_LEARN_TRAINER"], "in a list: learn at the trainer")
      -- The trainer is open again: who it is and where it stands are remembered.
      npcUnit = { name = "Test Trainer", guid = "Creature-0-1-2-3-4321-0000000001" }
      fakeMap.mapID, fakeMap.x, fakeMap.y, fakeMap.zone, fakeMap.subzone = 1454, 0.4, 0.6, "Orgrimmar", "The Drag"
      FireGameEvent("TRAINER_SHOW")
      local record = store.trainers and store.trainers[4321]
      assert(record and record.name == "Test Trainer" and record.zone == "Orgrimmar" and record.subzone == "The Drag"
        and record.mapID == 1454 and record.x == 0.4 and record.faction == ns.Compat.GetFaction() and record.seen == time(),
        "the trainer is remembered: who and where")
      assert(store.trainerOf[recipeID] and store.trainerOf[recipeID][4321] == true, "and that it showed this recipe")
      teacher = Lv.Teacher(recipeID, 150)
      assert(teacher.kind == "seen" and teacher.name == "Test Trainer" and teacher.place == "Orgrimmar - The Drag"
        and teacher.at == 140 and teacher.mapID == 1454, "who teaches it, where, at what skill")
      lines = Lv.LearnLines(recipeID, 150)
      assert(#lines == 1 and lines[1] == string.format(L["LEARN_FROM"], "Test Trainer", "Orgrimmar - The Drag", 140),
        "in words: " .. tostring(lines[1]))
      assert(Lv.LearnNote(recipeID, 150) == string.format(L["PROF_LEARN_FROM"], "Test Trainer"), "in a list: learn from Test Trainer")
      -- Two trainers showed it: the one seen last. A trainer of the other faction is not yours.
      npcUnit = { name = "Newer Trainer", guid = "Creature-0-1-2-3-4322-0000000001" }
      fakeMap.zone, fakeMap.subzone = "Thunder Bluff", nil
      local realTime = time
      time = function() return realTime() + 60 end
      FireGameEvent("TRAINER_SHOW")
      time = realTime
      teacher = Lv.Teacher(recipeID, 150)
      assert(teacher.name == "Newer Trainer" and teacher.place == "Thunder Bluff", "the trainer seen last: " .. tostring(teacher.name))
      store.trainers[4322].faction = ns.Compat.GetFaction() == "Horde" and "Alliance" or "Horde"
      assert(Lv.Teacher(recipeID, 150).name == "Test Trainer", "the other faction's trainer is not yours")
      store.trainers[4321].faction = store.trainers[4322].faction
      assert(Lv.Teacher(recipeID, 150).kind == "trainer", "only trainers of the other faction: the skill alone")
      store.trainers[4321].faction = ns.Compat.GetFaction()
      -- A recipe of the same profession that no trainer you opened showed: not "the trainer".
      local other, elsewhere
      for id, row in pairs(ns.SkillRanges.recipes) do
        if id ~= recipeID and row[7] == 0 and not Lv.TEACHERS[id] then
          if row[1] == line and not other then other = id end
          if row[1] ~= line and not elsewhere then elsewhere = id end
        end
      end
      assert(other and elsewhere, "the test has a recipe of the same profession and one of another")
      assert(Lv.Teacher(other).kind == "unseen", "a trainer of its profession was opened, and none showed it")
      lines = Lv.LearnLines(other)
      assert(#lines == 1 and lines[1] == L["LEARN_UNSEEN"] and Lv.LearnNote(other) == L["PROF_LEARN_ELSEWHERE"],
        "not at your trainer: a higher trainer, another one or a quest")
      -- No trainer of its profession opened yet: the skill it turns yellow at, as before.
      teacher = Lv.Teacher(elsewhere)
      assert(teacher.kind == "estimate" and teacher.at == Lv.LearnLevel(elsewhere, ns.SkillRanges.recipes[elsewhere][2]),
        "no trainer of that profession seen: an estimate")
      assert(Lv.LearnLines(elsewhere)[1] == string.format(L["RCARD_LEARN_TRAINER"], teacher.at) and #Lv.LearnLines(elsewhere) == 1
        and Lv.LearnNote(elsewhere) == L["PROF_LEARN_TRAINER"], "said as before")
      -- Taught outside the trainers (player guides, not confirmed): who, where, by your faction.
      local special = 1244645
      local mine = Lv.TEACHERS[special][ns.Compat.GetFaction()]
      teacher = Lv.Teacher(special)
      assert(teacher.kind == "guide" and teacher.name == mine.name and teacher.quest == true and teacher.mapID == mine.mapID
        and type(teacher.place) == "string" and teacher.place ~= "", "the hidden trainer of your faction: " .. tostring(teacher.name))
      lines = Lv.LearnLines(special)
      assert(#lines == 2 and lines[1] == string.format(L["LEARN_GUIDE"], mine.name, teacher.place) .. " " .. L["LEARN_GUIDE_QUEST"]
        and lines[2] == L["LEARN_GUIDE_NOTE"], "who, where, the quest chain, and that it is not confirmed")
      assert(Lv.LearnNote(special) == string.format(L["PROF_LEARN_FROM"], mine.name), "in a list: learn from that NPC")
      assert(Lv.TEACHERS[special].Alliance.name == "Odd Child" and Lv.TEACHERS[special].Horde.name == "Apothecary Renferrel",
        "each faction has its own")
      -- A trainer that showed it wins over the guide.
      store.trainerLevels[special] = 85
      store.trainerOf[special] = { [4321] = true }
      teacher = Lv.Teacher(special)
      assert(teacher.kind == "seen" and teacher.name == "Test Trainer" and teacher.at == 85, "what you saw wins")
      store.trainerLevels[special] = nil
      store.trainers, store.trainerOf, npcUnit = savedTrainers, savedOf, savedNpc
      fakeMap.mapID, fakeMap.x, fakeMap.y, fakeMap.zone, fakeMap.subzone = savedMap.mapID, savedMap.x, savedMap.y, savedMap.zone, savedMap.subzone
    end
    GetTrainerServiceCost, Lv.Professions = realCost, realProfessions
    GetNumTrainerServices, GetTrainerServiceInfo, GetTrainerServiceSkillReq = realNum, realInfo, realReq
    Lv.RecipeName = realName
    Lv.ForgetNamesForTests()
    store.trainerLevels = saved
  end
  -- Mastercraft compatibility mode (10/11/2026): asked once with Mastercraft on, then the two addons
  -- share the screen and the work.
  do
    local MC = ns.Mastercraft
    local savedAngle = ns.Config.Get("minimapAngle")
    MC.loadedForTests = true
    MastercraftDB = { settings = { minimapAngle = 200, autoScan = true } }
    local tracked
    SlashCmdList.MASTERCRAFT = function(msg) tracked = msg end
    ns.Config.Set("minimapAngle", 200)
    ns.Config.Set("mastercraftCompat", false)
    ns.Config.Set("askMastercraft", true)
    assert(MC.ShouldAsk() and not MC.Active(), "Mastercraft on, never answered: ask")
    assert(MC.Ask() and Asked(), "the question")
    AnswerYes()
    assert(MC.Active() and ns.Config.Get("mastercraftCompat") == true, "Turn it on")
    assert(not MC.ShouldAsk(), "asked once")
    -- Minimap: away from Mastercraft's button.
    assert(MC.MinimapAngle(200) == 235 and ns.Config.Get("minimapAngle") == 235, "35 degrees apart")
    assert(MC.MinimapAngle(90) == 90, "already apart: stays")
    -- Mail: our own window, as without Mastercraft (11/11/2026); vendor: Mastercraft sells the junk;
    -- AH: its own scan on open.
    assert(ns.MailWindow.IsOurs() == (ns.Features.IsOn("mailWindow") and not ns.Compat.IsGamepadUI()),
      "Mastercraft mode: our mail window too")
    local savedMailUI = ns.Config.Get("mailUI")
    ns.Config.Set("mailUI", true)
    ns.Config.Set("mcMailNoted", false)
    if ns.MailWindow.IsOurs() and MailFrame and ns.Features.IsOn("mail") then
      FireGameEvent("MAIL_SHOW")
      MailFrame:Show()
      RunPending()
      local ours = ns.MailWindow.GetFrame()
      assert(ours and ours:IsShown(), "Mastercraft mode: the mailbox opens in our window")
      assert(ns.Config.Get("mcMailNoted") == true, "told once where Mastercraft's mail panel is")
      ns.MailWindow.UseOurs(false)
      assert(not ours:IsShown() and MailFrame:GetAlpha() == 1, "WoW UI: the game's mail window, for Mastercraft's panel")
      ns.MailWindow.UseOurs(true)
      assert(ours:IsShown(), "and back to ours, with Mastercraft on")
      MailFrame:Hide()
      FireGameEvent("MAIL_CLOSED")
    end
    ns.Config.Set("mailUI", savedMailUI)
    assert(MC.SellsJunk() and MC.ScansOnOpen(), "junk once, one full scan")
    MastercraftDB.settings.autoJunk, MastercraftDB.settings.autoScan = false, false
    assert(not MC.SellsJunk() and not MC.ScansOnOpen(), "its own switches off: ours work")
    -- Profession window: our Craft route docks to the right of Mastercraft's mini guide.
    MastercraftMiniGuide = CreateFrame("Frame", "MastercraftMiniGuide", UIParent)
    MastercraftMiniGuide:Show()
    assert(MC.DockedGuide() == MastercraftMiniGuide, "the guide is docked")
    local panel = ns.CraftPanel.GetFrame()
    if panel then
      ns.CraftPanel.Dock(nil)
      local _, relative = panel:GetPoint(1)
      assert(relative == MastercraftMiniGuide, "the Craft route next to the mini guide")
      MastercraftDB.settings.miniDetached = true
      ns.CraftPanel.Dock(nil)
      local _, away = panel:GetPoint(1)
      assert(away ~= MastercraftMiniGuide, "a guide you moved away: our usual place")
      MastercraftDB.settings.miniDetached = nil
    end
    -- A link: a material goes to Mastercraft's tracker.
    assert(MC.Track(2589, 12) and tracked and tracked:find("^track 12 "), "into Mastercraft's tracker: " .. tostring(tracked))
    -- Our prices for Mastercraft (it reads only Auctionator's API): a bridge while Auctionator is off.
    local hadAuctionator = otherAddons.Auctionator
    otherAddons.Auctionator = nil
    assert(MC.UpdateBridge() and Auctionator and Auctionator.adetoBridge, "the bridge is up")
    local api = Auctionator.API.v1
    local price, seenAt = ns.DB.GetLatest(2589)
    assert(price and api.GetAuctionPriceByItemID("Mastercraft", 2589) == price, "our price of Linen Cloth")
    assert(api.GetAuctionPriceByItemLink("Mastercraft", "|Hitem:2589::|h[x]|h") == price, "by link")
    assert(api.GetAuctionAgeByItemID("Mastercraft", 2589) == math.max(0, math.floor((time() - seenAt) / 86400)), "its age in days")
    assert(api.GetAuctionPriceByItemID("Mastercraft", 999999) == nil, "unknown: nil")
    local updates = 0
    api.RegisterForDBUpdate("Mastercraft", function() updates = updates + 1 end)
    ns.Events.Fire("ScanFinished", true, 10)
    assert(updates == 1, "told after our scan")
    api.CreateShoppingList("Mastercraft", "Mastercraft",
      { api.ConvertToSearchString("Mastercraft", { searchString = "Linen Cloth", isExact = true, quantity = 7 }) })
    local list = ns.Lists.Get("Mastercraft")
    assert(list and list.items[1] and list.items[1].id == 2589 and list.items[1].qty == 7, "the shopping list, with how many")
    ns.Lists.Delete("Mastercraft")
    -- The real Auctionator on: never a bridge.
    MC.SetOn(false)
    assert(Auctionator and Auctionator.adetoBridge, "mode off: the bridge stays (every addon reads it)")
    MC.SetOn(true)
    otherAddons.Auctionator = true
    MC.SetOn(false)
    MC.SetOn(true)
    assert(Auctionator == nil, "Auctionator on: no bridge")
    otherAddons.Auctionator = hadAuctionator
    MC.UpdateBridge()
    -- Off again: everything as before.
    MC.SetOn(false)
    assert(not MC.Active() and ns.MailWindow.IsOurs() == ns.Features.IsOn("mailWindow") and not ns.Compat.IsGamepadUI(),
      "off: our mail window again")
    MastercraftMiniGuide:Hide()
    MastercraftMiniGuide, MastercraftDB, SlashCmdList.MASTERCRAFT = nil, nil, nil
    MC.loadedForTests = nil
    MC.UpdateBridge()
    if otherAddons.Auctionator then
      assert(Auctionator == nil, "the real Auctionator on: no bridge")
    else
      assert(Auctionator and Auctionator.adetoBridge, "no Mastercraft: the bridge stays for the other addons")
    end
    -- Every addon that reads Auctionator's or TSM's API gets our prices (API/PriceBridge.lua).
    ;(function()
      local B = ns.PriceBridge
      local hadA, hadT = otherAddons.Auctionator, otherAddons.TradeSkillMaster
      otherAddons.Auctionator, otherAddons.TradeSkillMaster = nil, nil
      B.Update()
      assert(B.IsUp("Auctionator") and B.IsUp("TSM_API"), "both bridges up, Mastercraft or not")
      local linen = ns.DB.GetLatest(2589)
      local api = Auctionator.API.v1
      assert(api.GetAuctionPriceByItemID("SkillUp", 2589) == linen and api.GetAuctionAgeByItemLink("x", "|Hitem:2589::|h") ~= nil,
        "price and age, by ID and by link")
      assert(api.IsAuctionDataExactByItemID("x", 2589) == true and api.GetAuctionPriceByItemID("x", 999999) == nil, "nil, never 0")
      assert(TSM_API.ToItemString("|Hitem:2589::|h[Linen Cloth]|h") == "i:2589" and TSM_API.ToItemString("junk") == nil, "item strings")
      local market = TSM_API.GetCustomPriceValue("dbmarket", "i:2589")
      assert(market and market > 0, "dbmarket")
      assert(TSM_API.GetCustomPriceValue("DBMarket", "i:2589:-17") == market, "any case, extra fields ignored")
      assert(TSM_API.GetCustomPriceValue("first(DBRecent, DBMinBuyout, DBMarket)", "i:2589") == linen, "first()")
      assert(TSM_API.GetCustomPriceValue("min(dbmarket, 1c)", "i:2589") == 1, "min() and money units")
      assert(TSM_API.GetCustomPriceValue("50% dbminbuyout", "i:2589") == math.floor(linen / 2), "a share")
      assert(TSM_API.GetCustomPriceValue("dbminbuyout * 2 + 1g", "i:2589") == linen * 2 + 10000, "+ and *")
      assert(TSM_API.GetCustomPriceValue("10g 5s 3c", "i:2589") == 100503 and TSM_API.GetCustomPriceValue("10g5s3c", "i:2589") == 100503,
        "money in several units")
      assert(TSM_API.GetCustomPriceValue("1g50", "i:2589") == 10050, "the rest in copper")
      assert(TSM_API.GetCustomPriceValue("dbminbuyout * 50%", "i:2589") == math.floor(linen / 2), "a share at the end")
      assert(TSM_API.GetCustomPriceValue("dbminbuyout * 0", "i:2589") == nil, "never 0")
      assert(TSM_API.IsCustomPriceValid("10g 5s 3c"), "money is a valid price text")
      assert(api.GetAuctionPriceByItemID("x", {}) == nil and TSM_API.ToItemString(nil) == nil, "a wrong argument: nil, no error")
      local p, alts = TSM_API.GetPlayerTotals("i:2589")
      assert(type(p) == "number" and type(alts) == "number" and TSM_API.GetGroupItems("x", true, {}) and TSM_API.GetActiveProfile(),
        "the other public names answer without an error")
      local none, err = TSM_API.GetCustomPriceValue("nonsense(", "i:2589")
      assert(none == nil and err, "a bad text: nil and why")
      assert(TSM_API.GetCustomPriceValue("dbmarket", "i:999999") == nil, "no data: nil")
      assert(TSM_API.IsCustomPriceValid("first(dbmarket, vendorsell)") and not TSM_API.IsCustomPriceValid("foo"), "valid or not")
      local keys = TSM_API.GetPriceSourceKeys({})
      assert(#keys >= 10, "the sources we answer")
      assert(#TSM_API.GetGroupPaths({}) == 0 and TSM_API.GetGroupPathByItem("i:2589") == nil, "no groups, no error")
      -- The real one on: our table goes; a table we did not make is never replaced.
      otherAddons.TradeSkillMaster = true
      B.Update()
      assert(TSM_API == nil and B.IsUp("Auctionator"), "TSM on: no TSM bridge")
      otherAddons.TradeSkillMaster = nil
      TSM_API = { real = true }
      B.Update()
      assert(TSM_API.real and not TSM_API.adetoBridge, "never over another table")
      TSM_API = nil
      ns.Features.Set("priceBridge", false)
      B.Update()
      assert(Auctionator == nil and TSM_API == nil, "switched off in the Feature Toggle")
      ns.Features.Set("priceBridge", true)
      otherAddons.Auctionator, otherAddons.TradeSkillMaster = hadA, hadT
      B.Update()
    end)()
    -- OneForAll (its Skill-Up, its Profit and its disenchant value in the tooltip) has no prices of its own:
    -- it reads Auctionator's API, in its own way. The table is looked up again at each call, every call
    -- goes through pcall with "OneForAll" first, a price counts only as a number over 0, and it looks for
    -- two inner tables of Auctionator's (SavedState, Locales) that we do not make. The same questions
    -- here, with Auctionator off (17/11/2026: seen in Jamil's game, its "last scan" time came from us).
    ;(function()
      local B = ns.PriceBridge
      local hadA = otherAddons.Auctionator
      otherAddons.Auctionator = nil
      B.Update()
      local CALLER, LIST = "OneForAll", "OneForAll Skill-Up"
      local function Api()
        local api = type(Auctionator) == "table" and Auctionator.API and Auctionator.API.v1
        return type(api) == "table" and api or nil
      end
      local function Safe(fn, ...)
        if type(fn) ~= "function" then
          return nil
        end
        local ok, value = pcall(fn, ...)
        if ok then
          return value
        end
      end
      local function Price(itemID)
        local api = Api()
        local price = api and Safe(api.GetAuctionPriceByItemID, CALLER, itemID)
        return type(price) == "number" and price > 0 and price or nil
      end
      assert(Api() and type(Api().GetAuctionPriceByItemID) == "function", "OneForAll finds an auction price source")
      local linen, seenAt = ns.DB.GetLatest(2589)
      assert(linen and Price(2589) == linen, "OneForAll: our price of Linen Cloth")
      assert(Price(999999) == nil and Price(nil) == nil, "OneForAll: an item we never saw has no price, and no error")
      local age = Safe(Api().GetAuctionAgeByItemID, CALLER, 2589)
      assert(type(age) == "number" and age == math.max(0, math.floor((time() - seenAt) / 86400)), "OneForAll: the age in days")
      -- "Last scan": with no saved state of Auctionator's, the time it shows is the one of our news.
      assert(Auctionator.SavedState == nil and Auctionator.Locales == nil, "none of Auctionator's inner tables")
      local told = 0
      assert(type(Api().RegisterForDBUpdate) == "function" and pcall(Api().RegisterForDBUpdate, CALLER, function()
        told = told + 1
      end), "OneForAll asks for the news of the prices")
      ns.Events.Fire("ScanFinished", true, 10)
      assert(told == 1, "OneForAll is told after our scan")
      ns.Events.Fire("CommunityImported", 5)
      assert(told == 2, "and after the community prices come in")
      -- "Send to Auctionator": the materials to buy become one of our Goblin Lists. A name we do not
      -- know (an item never seen at the auction house) is left out: we have no item for it.
      local function Send(wants)
        local api = Api()
        assert(api and api.CreateShoppingList and api.ConvertToSearchString, "OneForAll: the shopping list can be sent")
        local terms = {}
        for _, want in ipairs(wants) do
          local term = Safe(api.ConvertToSearchString, CALLER, { searchString = want[1], isExact = true, quantity = want[2] })
          if term then
            terms[#terms + 1] = term
          end
        end
        assert(#terms == #wants, "every material becomes a search term")
        return #terms > 0 and pcall(api.CreateShoppingList, CALLER, LIST, terms) or false
      end
      assert(ns.Search.IDByName("Wool Cloth") == 2592, "the test knows Wool Cloth by name")
      assert(Send({ { "Linen Cloth", 7 }, { "Wool Cloth", 3 }, { "An Item Nobody Ever Saw", 2 } }), "OneForAll: the list is sent")
      local list = ns.Lists.Get(LIST)
      assert(list and #list.items == 2, "OneForAll: the two items we know, the unknown name left out")
      local wanted = {}
      for _, item in ipairs(list.items) do
        wanted[item.id] = item.qty
      end
      assert(wanted[2589] == 7 and wanted[2592] == 3, "OneForAll: each with how many")
      assert(Send({ { "Linen Cloth", 4 } }), "sent again")
      list = ns.Lists.Get(LIST)
      assert(list and #list.items == 1 and list.items[1].id == 2589 and list.items[1].qty == 4, "OneForAll: the list of now, not added to the last one")
      ns.Lists.Delete(LIST)
      -- The real Auctionator turned on: ours goes, and OneForAll reads the real one.
      otherAddons.Auctionator = true
      B.Update()
      assert(Api() == nil and Price(2589) == nil, "the real Auctionator on: OneForAll does not get our table")
      otherAddons.Auctionator = hadA
      B.Update()
    end)()
    -- Auctionator turned on in the addon list, but the game did not load it (made for another version of
    -- the game, a missing part, an error at load): nobody answers for it, so we do. 18/11/2026, a friend
    -- of Jamil's: ours at v0.21.48, Auctionator ticked, and OneForAll said "Auctionator is not installed".
    ;(function()
      local B = ns.PriceBridge
      local hadA, hadT = otherAddons.Auctionator, otherAddons.TradeSkillMaster
      otherAddons.Auctionator, otherAddons.TradeSkillMaster = nil, nil
      StuckAddons.Auctionator = true
      -- The login is not over: it may still load after us, so we wait.
      B.afterLogin = false
      B.Update()
      assert(Auctionator == nil and B.IsUp("TSM_API"), "turned on, the login not over: no bridge yet")
      -- The login is over and it is not here: ours goes up, and it answers.
      B.OnLogin()
      assert(Auctionator and Auctionator.adetoBridge, "turned on but never loaded: our bridge")
      assert(Auctionator.API.v1.GetAuctionPriceByItemID("OneForAll", 2589) == ns.DB.GetLatest(2589), "and it has our price")
      -- An addon that loads on demand can still come: we stay out of its way.
      OnDemandAddons.Auctionator = true
      B.Update()
      assert(Auctionator == nil, "it loads on demand: no bridge")
      OnDemandAddons.Auctionator = nil
      B.Update()
      assert(B.IsUp("Auctionator"), "up again")
      -- The real one is here: never a bridge.
      otherAddons.Auctionator = true
      B.Update()
      assert(Auctionator == nil, "the real one loaded: ours goes")
      otherAddons.Auctionator = nil
      -- A table we did not make stays, loaded or not.
      Auctionator = { real = true }
      B.Update()
      assert(Auctionator.real and not Auctionator.adetoBridge, "never over another table")
      Auctionator = nil
      -- The same for TradeSkillMaster.
      StuckAddons.TradeSkillMaster = true
      B.Update()
      assert(B.IsUp("Auctionator") and B.IsUp("TSM_API"), "TradeSkillMaster turned on but never loaded: our bridge too")
      -- Switched off in the Feature Toggle: nothing goes up, whatever the other addons do.
      ns.Features.Set("priceBridge", false)
      B.Update()
      assert(Auctionator == nil and TSM_API == nil, "switched off: no bridge")
      ns.Features.Set("priceBridge", true)
      StuckAddons.Auctionator, StuckAddons.TradeSkillMaster = nil, nil
      otherAddons.Auctionator, otherAddons.TradeSkillMaster = hadA, hadT
      B.Update()
      assert(B.afterLogin == true, "the tests go on after the login")
    end)()
    assert(not MC.ShouldAsk(), "no Mastercraft: no question")
    ns.Config.Set("minimapAngle", savedAngle)
    ns.Config.Set("askMastercraft", true)
  end
  -- A9: the option is on the settings page: on = shared, off = 100% local.
  local box = settingsCategory.panel.CommunityShare
  box:SetChecked(true)
  box:GetScript("OnClick")(box)
  assert(ns.Companion.Mode() == "shared", "the box on: shared")
  box:SetChecked(false)
  box:GetScript("OnClick")(box)
  assert(ns.Companion.Mode() == "local", "the box off: 100% local")
  box:GetScript("OnShow")(box)
  assert(not box:GetChecked(), "the box shows the mode")
  ns.Config.Set("dataMode", "unset")
  ns.Config.Set("communityShare", false)
end)()

step("Money book: trades, NPC purchases, repairs, training, letters between your alts")
;(function()
  local chars = ns.Account.Store().chars
  chars["Player-1-0099"] = { name = "Moneyalt", class = "MAGE" }
  local entries = ns.Money.Entries()
  local before = #entries
  local function Last() return entries[#entries] end
  ns.Money.ClearPending()

  -- A5: a trade. The window closes before the "Trade complete" message: what it showed counts.
  ERR_TRADE_COMPLETE = "Trade complete."
  local tradeGold, myGold = 25000, 0
  function GetTargetTradeMoney() return tradeGold end
  function GetPlayerTradeMoney() return myGold end
  function GetTradePlayerItemInfo(slot) if slot == 1 then return "Wool Cloth", 0, 20 end end
  function GetTradePlayerItemLink(slot) if slot == 1 then return "|Hitem:2592::|h[Wool Cloth]|h" end end
  function GetTradeTargetItemInfo() return nil end
  function GetTradeTargetItemLink() return nil end
  npcUnit = { name = "Buyerguy", guid = "Player-2-0001" }
  FireGameEvent("TRADE_SHOW")
  FireGameEvent("TRADE_MONEY_CHANGED")
  FireGameEvent("TRADE_ACCEPT_UPDATE", 1, 1)
  FireGameEvent("TRADE_CLOSED")
  tradeGold = 0 -- the closed window says nothing any more
  FireGameEvent("TRADE_MONEY_CHANGED")
  FireGameEvent("UI_INFO_MESSAGE", 0, "Trade complete.")
  local t = Last()
  assert(#entries == before + 1 and t.k == "trade" and t.g == 25000 and t.o == 0 and t.p == "Buyerguy"
    and #t.gi == 1 and t.gi[1].id == 2592 and t.gi[1].q == 20 and not t.alt and t.u, "a trade is kept")
  -- A cancelled trade (no "complete") keeps nothing.
  FireGameEvent("TRADE_SHOW")
  FireGameEvent("TRADE_CLOSED")
  FireGameEvent("UI_INFO_MESSAGE", 0, "Trade cancelled.")
  assert(#entries == before + 1, "a cancelled trade is not kept")
  npcUnit = nil

  -- A6: an NPC purchase counts when the gold leaves; a purchase that never paid is forgotten.
  if not BuyMerchantItem then function BuyMerchantItem() end end
  if not RepairAllItems then function RepairAllItems() end end
  if not BuyTrainerService then function BuyTrainerService() end end
  function GetTrainerServiceInfo() return "Expert Tailoring" end
  function GetTrainerServiceCost() return 5000 end
  ns.Money.HookAll()
  local savedItems = merchantItems
  merchantItems = { { 2320, 10, 1 } }
  BuyMerchantItem(1, 5)
  SetMoney(GetMoney() - 50) FireGameEvent("PLAYER_MONEY")
  local n = Last()
  assert(n.k == "npcBuy" and n.sub == "item" and n.id == 2320 and n.q == 5 and n.o == 50, "an NPC purchase")
  merchantItems = savedItems
  RepairAllItems(false)
  SetMoney(GetMoney() - 1234) FireGameEvent("PLAYER_MONEY")
  assert(Last().sub == "repair" and Last().o == 1234, "a repair costs what left your gold")
  local count = #entries
  RepairAllItems(true)
  SetMoney(GetMoney() - 77) FireGameEvent("PLAYER_MONEY")
  assert(#entries == count, "the guild paid the repair: not yours")
  BuyTrainerService(3)
  SetMoney(GetMoney() - 5000) FireGameEvent("PLAYER_MONEY")
  assert(Last().sub == "training" and Last().o == 5000 and Last().n == "Expert Tailoring", "training")

  -- A7: a letter to your alt is a transfer; a letter from your alt too.
  function GetSendMailMoney() return 70000 end
  function GetSendMailPrice() return 30 end
  function GetSendMailCOD() return 0 end
  SendMail("Moneyalt", "gold", "")
  RunPending()
  local m = Last()
  assert(m.k == "mailSent" and m.o == 70000 and m.d == 30 and m.alt == "Player-1-0099", "a letter to your alt")
  function GetSendMailMoney() return 0 end
  count = #entries
  mailFailNext = true
  SendMail("Stranger", "x", "")
  RunPending()
  assert(#entries == count, "a letter that failed is not kept")
  inbox = { { sender = "Moneyalt", subject = "for you", money = 3000, items = { { itemID = 2589, count = 4 } } } }
  ns.Mailbox.Refresh()
  AutoLootMailItem(1)
  RunPending()
  local r = Last()
  assert(r.k == "mailTaken" and r.g == 3000 and r.alt == "Player-1-0099" and #r.ri == 1 and r.ri[1].q == 4,
    "a letter from your alt")
  -- Auction mail is the ledger's, never the money book's.
  count = #entries
  inbox = { { subject = "Auction successful: Wool Cloth", invoice = "seller", item = "Wool Cloth", buyout = 900, money = 900 } }
  ns.Mailbox.Refresh()
  TakeInboxMoney(1)
  RunPending()
  assert(#entries == count, "auction mail stays in the ledger")
  inbox = {}
  ns.Mailbox.Refresh()
  chars["Player-1-0099"] = nil
end)()

step("One queue: a newer pick replaces the waiting one and goes first; fast buy of a stack never pays more")
;(function()
  local T = ns.Throttle
  local AH = ns.AH
  local realReady = AH.IsThrottledMessageSystemReady
  T.Clear()
  AH.IsThrottledMessageSystemReady = function() return false end
  local ran, replaced = {}, 0
  local function Job(name) return function() ran[#ran + 1] = name T.Done() end end
  T.Enqueue(Job("scan"), "scan")
  T.Enqueue(Job("pick A"), "search", { slot = "pick", onReplaced = function() replaced = replaced + 1 end })
  T.Enqueue(Job("pick B"), "search", { slot = "pick", front = true })
  assert(T.QueueLength() == 2 and replaced == 1, "the newer pick replaced the waiting one")
  AH.IsThrottledMessageSystemReady = realReady
  FireGameEvent("AUCTION_HOUSE_THROTTLED_SYSTEM_READY")
  RunPending()
  assert(table.concat(ran, ",") == "pick B,scan", "the pick goes first: " .. table.concat(ran, ","))
  -- Fast buy of a stack: a real total over the price on the list cancels it (someone was faster).
  local failed
  ns.Events.On("BuyFailed", function(reason) failed = reason end)
  ns.Buy.Cancel()
  assert(ns.Buy.StartCommodity(2589, 10, 1, { autoConfirm = true, maxTotal = 10, strict = true }))
  RunPending()
  assert(failed == "price_up" and not ns.Buy.GetPending(), "the price went up: not bought, nothing waits")
  assert(ns.Buy.FailText("price_up") == ns.L["BUY_FAILED_PRICE_UP"], "it says so")
end)()

step("The item page always shows the listings: answers in parts, the wrong kind, and a search again")
;(function()
  local AH = ns.AH
  local realNum, realFull, realMore, realSend = AH.GetNumItemSearchResults, AH.HasFullItemSearchResults,
    AH.RequestMoreItemSearchResults, AH.SendSearchQuery
  -- 1. The first answer comes with no rows and "more is coming": the search waits, asks for more,
  --    and the next answer brings the rows (before, the page showed nothing on sale).
  local answers, asked = 0, 0
  AH.GetNumItemSearchResults = function() return answers >= 2 and 2 or 0 end
  AH.HasFullItemSearchResults = function() return answers >= 2 end
  AH.RequestMoreItemSearchResults = function(key)
    asked = asked + 1
    defer(function() answers = answers + 1 FireGameEvent("ITEM_SEARCH_RESULTS_UPDATED", key) end)
  end
  AH.SendSearchQuery = function(key)
    defer(function() answers = answers + 1 FireGameEvent("ITEM_SEARCH_RESULTS_UPDATED", key) end)
  end
  local got
  ns.ItemSearch.Search(ns.Compat.MakeItemKey(7000), false, function(l) got = l end)
  RunPending()
  assert(got and #got == 2 and asked == 1, "an empty first part waits for the rest: " .. tostring(got and #got))
  -- 2. Guessed as a stack, it is a single item: the item answer still counts.
  AH.GetNumItemSearchResults, AH.HasFullItemSearchResults = realNum, realFull
  got = nil
  ns.ItemSearch.Search(ns.Compat.MakeItemKey(7000), true, function(l) got = l end)
  RunPending()
  assert(got and #got == 2, "the other kind of answer still counts")
  AH.RequestMoreItemSearchResults, AH.SendSearchQuery = realMore, realSend
  -- 3. The item page: an empty answer for an item on sale searches again by itself.
  local empty = 1
  AH.GetNumItemSearchResults = function() if empty > 0 then empty = empty - 1 return 0 end return 2 end
  ns.DB.SetSeen(7000, 9000, 200, time())
  ns.Tabs.Show("buy")
  ns.BuyHub.ShowView("search")
  ns.BuyTab.OpenItem(ns.Compat.MakeItemKey(7000), 7000)
  RunPending()
  local page = ns.BuyTab.frame.Detail
  assert(#page.Listings.data == 0 and ns.BuyTab.frame.Status:GetText():find("2", 1, true), "searching again (2 of 3)")
  FireTimers()
  RunPending()
  assert(#page.Listings.data == 2, "the listings came on the second search: " .. #page.Listings.data)
  -- An item nobody sells now (not on sale for the addon): no second search, "gone" at once.
  AH.GetNumItemSearchResults = function() return 0 end
  ns.DB.MarkGone(7000)
  ns.BuyTab.OpenItem(ns.Compat.MakeItemKey(7000), 7000)
  RunPending()
  assert(not ns.BuyTab.frame.Status:GetText():find("3", 1, true) and #page.Listings.data == 0, "really gone: no retry")
  AH.GetNumItemSearchResults = realNum
  ns.DB.SetSeen(7000, 9000, 2, time())
  ns.BuyHub.ShowView("offers")
end)()

step("A purchase never stays stuck: no answer, dropped, won notice, blocked, another Buy")
;(function()
  local Buy = ns.Buy
  Buy.Cancel()
  local seen = {}
  local listen = true
  for _, name in ipairs({ "BuyFailed", "BuyWaiting", "Bought", "BuyQuote", "BidPlaced" }) do
    ns.Events.On(name, function(reason)
      if listen then seen[#seen + 1] = name .. ":" .. tostring(type(reason) == "table" and (reason.kind or "") or reason) end
    end)
  end
  local function Saw(text)
    for _, s in ipairs(seen) do if s == text then return true end end
    return false
  end
  -- The game takes the purchase and never answers.
  local realBid = ns.AH.PlaceBid
  local sent = 0
  ns.AH.PlaceBid = function() sent = sent + 1 end
  assert(Buy.PrepareItem(2589, 9101, 500) and Buy.Confirm() and Buy.IsWaiting(), "sent, waiting for the answer")
  -- Another Buy meanwhile: refused with "a moment", never in silence; no second purchase is sent.
  assert(not Buy.PrepareItem(2589, 9102, 500) and Saw("BuyWaiting:item"), "a moment, the last one still waits")
  assert(sent == 1, "only one purchase sent")
  -- No answer in time: over, the screens are told (and search again), and Buy works again.
  FireTimers()
  assert(not Buy.GetPending() and Saw("BuyFailed:timeout"), "no answer: timeout, nothing stuck")
  assert(Buy.FailText("timeout") == ns.L["BUY_FAILED_TIMEOUT"], "it says so")
  assert(Buy.PrepareItem(2589, 9102, 500) and Buy.Confirm(), "and the next Buy goes out")
  -- The busy auction house dropped our message.
  FireGameEvent("AUCTION_HOUSE_THROTTLED_MESSAGE_DROPPED")
  assert(not Buy.GetPending() and Saw("BuyFailed:dropped"), "dropped: over, press Buy again")
  -- Some purchases only get the "You won an auction" notice.
  local savedNotice = Enum.AuctionHouseNotification
  Enum.AuctionHouseNotification = savedNotice or { BidPlaced = 0, AuctionRemoved = 1, AuctionWon = 2 }
  assert(Buy.PrepareItem(2589, 9103, 500) and Buy.Confirm())
  FireGameEvent("AUCTION_HOUSE_SHOW_FORMATTED_NOTIFICATION", Enum.AuctionHouseNotification.AuctionWon, "won", 9999)
  assert(Buy.IsWaiting(), "another auction's notice: not ours")
  FireGameEvent("AUCTION_HOUSE_SHOW_FORMATTED_NOTIFICATION", Enum.AuctionHouseNotification.AuctionWon, "won", 9103)
  assert(not Buy.GetPending() and Saw("Bought:item"), "won: bought")
  assert(Buy.PrepareItem(2589, 9104, 500) and Buy.Confirm())
  FireGameEvent("AUCTION_HOUSE_SHOW_NOTIFICATION", Enum.AuctionHouseNotification.AuctionWon)
  assert(not Buy.GetPending(), "the notice without an id ends the one in flight")
  -- 12/11/2026 (a player's screenshot): "Internal auction error", then "You won an auction". It went
  -- through: the error waits a moment for the notice, or for the gold to go out.
  seen = {}
  assert(Buy.PrepareItem(2589, 9110, 500) and Buy.Confirm())
  FireGameEvent("AUCTION_HOUSE_SHOW_ERROR", 7)
  assert(Buy.IsWaiting() and not Saw("BuyFailed:server"), "an error: a moment for the notice")
  FireGameEvent("AUCTION_HOUSE_SHOW_FORMATTED_NOTIFICATION", Enum.AuctionHouseNotification.AuctionWon, "won", 9110)
  assert(not Buy.GetPending() and Saw("Bought:item") and not Saw("BuyFailed:server"), "won after the error: bought")
  seen = {}
  local gold = GetMoney()
  assert(Buy.PrepareItem(2589, 9111, 500) and Buy.Confirm())
  FireGameEvent("AUCTION_HOUSE_SHOW_ERROR", 7)
  SetMoney(gold - 499)
  FireGameEvent("PLAYER_MONEY")
  assert(Buy.IsWaiting(), "other gold went out: not this purchase")
  SetMoney(gold - 500)
  FireGameEvent("PLAYER_MONEY")
  assert(not Buy.GetPending() and Saw("Bought:item") and not Saw("BuyFailed:server"), "its gold went out: bought")
  SetMoney(gold)
  seen = {}
  assert(Buy.PrepareItem(2589, 9112, 500) and Buy.Confirm())
  FireGameEvent("AUCTION_HOUSE_SHOW_ERROR", 7)
  FireTimers()
  assert(not Buy.GetPending() and Saw("BuyFailed:server") and not Saw("Bought:item"), "nothing came: it did not work")
  Enum.AuctionHouseNotification = savedNotice
  -- The game blocked the confirm: the quote shows again, nothing waits.
  seen = {}
  assert(Buy.PrepareItem(2589, 9105, 500) and Buy.Confirm())
  FireGameEvent("ADDON_ACTION_BLOCKED", "AuctionDetonator", "C_AuctionHouse.PlaceBid()")
  local job = Buy.GetPending()
  assert(job and not job.confirmed and not Buy.IsWaiting() and Saw("BuyQuote:item"), "blocked: confirm again")
  FireTimers()
  assert(Buy.GetPending() == job, "a quote is not timed out")
  -- A quote you did not confirm gives way to a new Buy (you picked another listing).
  assert(Buy.PrepareItem(2589, 9106, 700) and Buy.GetPending().auctionID == 9106, "the new listing wins")
  ns.AH.PlaceBid = realBid
  -- The real answer still works: bought, and nothing left.
  assert(Buy.Confirm())
  RunPending()
  assert(not Buy.GetPending(), "bought: nothing pending")
  listen = false
  Buy.Cancel()
end)()

step("Offers columns, sold prices only, tab order, NPC To AH and the recipes a character knows")
;(function()
  -- Tabs: Buy / Invest, Sell, Auctions, Alerts, Professions, NPC To AH (both windows).
  local ids = {}
  for _, screen in ipairs(ns.Tabs.SCREENS) do ids[#ids + 1] = screen.id end
  assert(table.concat(ids, ",") == "buy,sell,auctions,alerts,professions,opps,hourflip", "tab order: " .. table.concat(ids, ","))
  assert(ns.L["TAB_OPPS"] == "NPC To AH" and ns.L["TAG_VENDOR"] == "NPC", "NPC To AH, and NPC for VENDOR")
  local shell = ns.Shell.GetFrame()
  if shell then
    assert(select(2, shell.Nav.sell:GetPoint(1)) == shell.Nav.buy, "our window: Sell right after Buy / Invest")
    assert(select(2, shell.Nav.alerts:GetPoint(1)) == shell.Nav.auctions, "Alerts after Auctions")
    assert(select(2, shell.Nav.opps:GetPoint(1)) == shell.Nav.professions, "NPC To AH last")
  end

  -- Offers: Item, Price, Worth, Off (how much under its worth), Sold/24h, On sale, Type. No Profit
  -- column (worth is an estimate, never a sure profit), no [$$$].
  local sn = ns.SniperTab.frame
  local row = sn.List.rows[1]
  assert(row and row.Edge and row.Profit == nil and row.Sold and row.Type, "an Off column, no Profit; Sold/24h")
  local C = ns.SniperTab.COLUMNS
  assert(C.price < C.worth and C.worth < C.edge and C.edge < C.sold and C.sold < C.onSale and C.onSale < C.type,
    "the column order")
  local deal = { itemID = 2770, key = "test", price = 1, reference = 200, baseline = 200, kind = "flip", profit = 150,
    discount = 0.99, jackpot = true, profits = { ah = 150, vendor = 60, de = 80 }, maxPrice = 10, onSale = 3 }
  sn.List:SetData({ deal }, true)
  local name, kinds = row.Name:GetText(), row.Type:GetText()
  assert(not name:find("$$$", 1, true), "no [$$$] in front of a cheap one: " .. name)
  assert(kinds:find("NPC", 1, true) and kinds:find("|r  ", 1, true), "AH  NPC  DE, apart and in color: " .. kinds)
  ns.SniperTab.Refresh()

  -- NPC To AH: the columns fit their text too, in the new order, none over the next.
  do
    local ot = ns.OpportunitiesTab.frame
    for _, r in ipairs(ot.List.rows) do r:SetWidth(780) end -- the fake client has no layout
    ot.List.FitColumns()
    local orow = ot.List.rows[1]
    -- 31/10/2026 redesign: NPC price and AH price side by side, then On sale and Sold/day.
    local order = { "Buy", "Sell", "OnSale", "PerDay" } -- no cities column since 05/11/2026
    for i = 1, #order - 1 do
      local a, b = orow[order[i]], orow[order[i + 1]]
      assert(select(4, a:GetPoint(1)) + a:GetWidth() <= select(4, b:GetPoint(1)), order[i] .. " runs into " .. order[i + 1])
    end
  end

  -- Worth follows the types switched on: only NPC on shows what an NPC pays (even when the dust
  -- pays more); NPC and DE on shows the more profitable of the two.
  do
    local saved = { ns.Config.Get("offerAH"), ns.Config.Get("offerVendor"), ns.Config.Get("offerDE") }
    local realValue = ns.Disenchant.Value
    ns.Disenchant.Value = function() return 4000, true end
    local vendor = ns.Compat.GetVendorPrice(2589, true)
    assert(vendor and vendor > 0, "linen has a vendor price")
    local deal = { itemID = 2589, kind = "de", reference = 4000, baseline = 300, profits = { vendor = 5, de = 900 } }
    ns.Config.Set("offerAH", false) ns.Config.Set("offerVendor", true) ns.Config.Set("offerDE", false)
    local value, kind = ns.SniperTab.WorthOf(deal)
    assert(value == vendor and kind == "vendor", "only NPC on: what an NPC pays, got " .. tostring(value))
    ns.Config.Set("offerDE", true)
    value, kind = ns.SniperTab.WorthOf(deal)
    -- A DE deal is worth what the materials pay after the AH cut (13/11/2026).
    assert(value == ns.Pricing.Net(4000) and kind == "de", "NPC and DE on: the more profitable (DE), after the cut")
    -- The owner's Hillman's Shoulders: 10s 43c of materials, 8s 75c on sale. Worth 9s 91c, 12% off
    -- (it said 16% before the cut).
    ns.Disenchant.Value = function() return 1043, true end
    local hill = { itemID = 2589, kind = "de", price = 875, profits = { de = 116 } }
    assert(ns.SniperTab.WorthOf(hill) == 990 or ns.SniperTab.WorthOf(hill) == 991, "10s 43c is 9s 91c after the cut")
    assert(ns.SniperTab.DiscountOf(hill) == 12, "12% off, not 16%: " .. ns.SniperTab.DiscountOf(hill))
    ns.Disenchant.Value = function() return 4000, true end
    deal.profits = { vendor = 950, de = 900 }
    assert(select(2, ns.SniperTab.WorthOf(deal)) == "vendor", "NPC pays more: NPC")
    ns.Config.Set("offerAH", saved[1]) ns.Config.Set("offerVendor", saved[2]) ns.Config.Set("offerDE", saved[3])
    ns.Disenchant.Value = realValue
  end
  -- Auctions: the cheapest listing of someone else, next to your price (were you undercut?).
  do
    local A = ns.AuctionsTab
    local short = ns.Util.FormatMoneyShort
    assert(A.LowestText({ itemID = 2589, unitPrice = 500, lowestOther = 400 }) == ns.Widgets.Hex(ns.Widgets.COLORS.negative) .. short(400) .. "|r",
      "someone sells under you: red")
    assert(A.LowestText({ itemID = 2589, unitPrice = 500, lowestOther = 600 }):find(ns.Widgets.Hex(ns.Widgets.COLORS.profit), 1, true), "yours is the cheapest: green")
    assert(A.LowestText({ itemID = 2589, unitPrice = 500, status = "ok" }):find(short(500), 1, true), "checked, nobody cheaper")
    ns.DB.SetSeen(2589, 450, 20, time())
    assert(A.LowestText({ itemID = 2589, unitPrice = 500 }) == ns.Widgets.Hex(ns.Widgets.COLORS.warning) .. short(450) .. "|r",
      "the last scan: amber, no ~ (old data is amber in the 31/10/2026 palette)")
    assert(A.LowestText({ itemID = 999999, unitPrice = 500 }) == ns.Widgets.Hex(ns.Widgets.COLORS.muted) .. "\226\128\148|r",
      "unknown: a dash")
    local row = A.frame and A.frame.List.rows[1]
    assert(row == nil or row.Lowest, "a Cheapest column in each row")
    -- Ahead: how many units sell before yours. Red with a number, a green 0, a dash when not checked.
    local hex, colors = ns.Widgets.Hex, ns.Widgets.COLORS
    assert(A.AheadText({ unitPrice = 500, status = "undercut", ahead = 37 }) == hex(colors.negative) .. "37|r", "37 ahead: red")
    assert(A.AheadText({ unitPrice = 500, status = "ok", ahead = 0 }) == hex(colors.profit) .. "0|r", "nobody ahead: a green 0")
    assert(A.AheadText({ unitPrice = 500, status = "unchecked" }) == hex(colors.muted) .. "\226\128\148|r", "not checked: a dash")
    assert(A.AheadText({ unitPrice = 500, status = "checking", ahead = 3 }) == hex(colors.muted) .. "\226\128\148|r",
      "being checked: the old number never shows")
    assert(row == nil or row.Ahead, "an Ahead column in each row")
    if A.frame then
      local list = A.frame.List
      local saved = list.source
      list:SetData({ { auctionID = 9001, itemID = 2589, quantity = 2, unitPrice = 500, status = "undercut",
        lowestOther = 400, ahead = 37, aheadListings = 3 } })
      assert(list.rows[1].Ahead:GetText() == hex(colors.negative) .. "37|r", "the row shows how many are ahead")
      list:SetData(saved or {})
    end
  end

  -- Fast buy is saved: closing the auction house keeps it on.
  ns.SniperTab.SetFastBuy(true)
  FireGameEvent("AUCTION_HOUSE_CLOSED")
  assert(ns.SniperTab.IsFastBuy(), "closing the auction house keeps fast buy on")
  ns.SniperTab.SetFastBuy(false)

  -- Sold/24h: the units that left between the scans of the last day; "-" with too few scans.
  -- Scans up to 6 hours apart (in a longer gap, cancels and relists look like sales).
  local items = ns.DB.GetItems()
  local savedA, savedB = items[9100], items[9101]
  items[9100], items[9101] = nil, nil
  ns.DB.SetSeen(9100, 100, 10, time() - 11 * 3600)
  ns.DB.SetSeen(9100, 100, 6, time() - 6 * 3600)
  ns.DB.SetSeen(9100, 100, 4, time() - 3600)
  ns.DB.SetSeen(9101, 100, 4, time() - 3600)
  assert(ns.DB.SoldLast24h(9100) == 6 and ns.DB.SoldLast24h(9101) == nil, "sold in 24 h: 6, and unknown")
  -- "Sold nothing" needs hours of watching: two scans an hour apart do not say an item does not sell.
  items[9101] = nil
  ns.DB.SetSeen(9101, 100, 4, time() - 7 * 3600)
  ns.DB.SetSeen(9101, 100, 4, time() - 6 * 3600)
  assert(ns.DB.SoldLast24h(9101) == nil, "an hour of watching: unknown, not 0")
  ns.DB.SetSeen(9101, 100, 4, time() - 3600)
  assert(ns.DB.SoldLast24h(9101) == 0, "six hours of watching and nothing left: 0")
  items[9100], items[9101] = savedA, savedB

  -- Disenchant worth: what the dust really SOLD for. A 99g bait listing alone is no price.
  local Dis = ns.Disenchant
  local savedDust = items[10940]
  items[10940] = nil
  ns.DB.SetSeen(10940, 990000, 1, time())
  assert(Dis.MaterialPrice(10940) == nil, "a bait listing, never sold: no price")
  for i = 1, 3 do ns.DB.AddSale(10940, 5000, 10, time() - i * 86400) end
  assert(Dis.MaterialPrice(10940) == 5000, "what it sold for, not the 99g listing")
  ns.DB.SetSeen(10940, 4000, 20, time())
  assert(Dis.MaterialPrice(10940) == 4000, "a cheaper listing now: that one")
  items[10940] = savedDust

  -- The crafting queue: the recipes this character knows, also without the profession window.
  local me = ns.Account.Me()
  local savedProfessions = me.professions
  me.professions = { { id = 197, name = "Tailoring", rank = 46, max = 75, child = 555 } }
  local profession = me.professions[1]
  me.recipes[99901] = { p = "Tailoring", c = 197, learned = true, o = 2996, n = "Test Bolt", r = { { 2589, 2 } }, qn = 1 }
  local pick
  for id, r in pairs(ns.SkillRanges.recipes) do
    if r[1] == 197 and (r[5] or 0) > 0 and r[8] and #r[8] > 0 and not me.recipes[id] and (not pick or id < pick) then
      pick = id
    end
  end
  assert(pick, "a tailoring recipe in the game's table")
  local savedSpell = IsPlayerSpell
  IsPlayerSpell = function(id) return id == pick end
  local found = {}
  for _, entry in ipairs(ns.Crafting.KnownRecipes(profession)) do found[entry.id] = entry end
  assert(found[99901], "a recipe of another line id of the same profession is still yours")
  assert(found[pick] and found[pick].recipe.r[1], "a learned recipe from the game's table, window never opened")
  assert(#ns.Crafting.RecipesFor("Tailoring", 555) < #ns.Crafting.KnownRecipes(profession), "more than before")
  local info = ns.CraftQueue.InfoFor(pick, "Tailoring", 197)
  assert(info and info.reagents[1] and info.output, "the queue takes it")
  IsPlayerSpell = savedSpell
  me.recipes[99901], me.professions = nil, savedProfessions
end)()

step("/adeto diag: says the game and asks for the auction house")
do
ns.Config.Set("debug", true) -- a team tool: only with /adeto debug
ns.ahOpen = false
SlashCmdList["AUCTIONDETONATOR"]("diag")
assert(ChatHas("diag: game forever") and ChatHas("open the auction house"), "diag tells the game and waits for the AH")
assert(AUCTIONDETONATOR_DB.diag[#AUCTIONDETONATOR_DB.diag].game.flavor == "forever", "diag keeps its run")
ns.ahOpen = true
SlashCmdList["AUCTIONDETONATOR"]("diag")
RunPending()
local diagRun = AUCTIONDETONATOR_DB.diag[#AUCTIONDETONATOR_DB.diag]
assert(#diagRun.steps == 2 and diagRun.steps[1].raw > 0 and diagRun.steps[1].kept > 0, "diag asks the AH twice")
assert(diagRun.steps[2].filters > 0 and ChatHas("diag: done"), "the second search sends the quality filters")
ns.Config.Set("debug", false)
end

step("Price variants: a random bonus and battle pets keep their own prices")
;(function()
local C = ns.Compat
assert(C.KeyVariant({ itemID = 2309, itemLevel = 600, itemSuffix = 77 }) == 77, "a random bonus")
assert(C.KeyVariant({ itemID = 2589, itemLevel = 13, itemSuffix = 0 }) == 0, "a trade good has no variant")
assert(C.KnowsVendorPrice(2589), "an item in the game's cache: its vendor price is known")
-- Battle pets: every pet is the same Pet Cage, told apart by its species.
local pet = { itemID = 82800, itemLevel = 25, itemSuffix = 0, battlePetSpeciesID = 1890 }
local petVariant = C.KeyVariant(pet)
assert(petVariant == -(C.PET_VARIANT + 1890), "a pet's variant is its species")
local petKey = C.VariantItemKey(82800, petVariant, 25)
assert(petKey.battlePetSpeciesID == 1890 and petKey.itemLevel == 25, "and its item key again")
assert(C.LinkVariant(82800, "|Hbattlepet:1890:25:3:1400:300:280:0|h[Pet]|h") == petVariant, "a pet link")
assert(not C.SameItemKey(petKey, C.VariantItemKey(82800, -(C.PET_VARIANT + 7), 25)), "two species differ")
assert(ns.Leveling.LineOf(197, 2915) == 197, "WoW: Forever keeps the profession line")
end)()

step("TBC: the old auction house answers through ns.AH (Scan/AHLegacy.lua)")
;(function()
local names = { "QueryAuctionItems", "CanSendAuctionQuery", "GetNumAuctionItems", "GetAuctionItemInfo",
  "GetAuctionItemLink", "GetAuctionItemTimeLeft", "PlaceAuctionBid", "PostAuction", "ClickAuctionSellItemButton",
  "GetAuctionSellItemInfo", "CancelAuction", "GetOwnerAuctionItems", "ERR_AUCTION_STARTED", "ERR_AUCTION_WON_S",
  "ERR_AUCTION_REMOVED", "ERR_AUCTION_BID_PLACED", "SortAuctionClearSort", "SortAuctionSetSort" }
local saved = { AH = ns.AH, ahOpen = ns.ahOpen }
for _, n in ipairs(names) do
  saved[n] = _G[n]
end
-- The market: { itemID, count, stack buyout, seller, suffix }
local market = {
  { 2589, 20, 2000, "Bob" }, -- Linen Cloth, 100c each
  { 2589, 10, 900, "Ann" },  -- 90c each
  { 2592, 20, 6000, "Bob" },
  { 2309, 1, 50000, "Ann" },
}
for i = 1, 120 do
  market[#market + 1] = { 2770, 5, 500 + i, "Zed" } -- Copper Ore: 3 pages, 101c each at best
end
local list, owner = {}, {}
local queries, canAll = 0, true
local bids, posts, sellSlot = {}, {}, false
ERR_AUCTION_WON_S = "You won an auction for %s"
ERR_AUCTION_STARTED = "Auction created."
ERR_AUCTION_REMOVED = "Auction cancelled."
ERR_AUCTION_BID_PLACED = "Bid accepted."
-- The sort the game applies to the next query: none (the order auctions were made) or price per unit.
local sortBy = nil
SortAuctionClearSort = function() sortBy = nil end
SortAuctionSetSort = function(_, column) sortBy = column end
QueryAuctionItems = function(text, _, _, page, _, _, getAll, exact)
  queries = queries + 1
  local found = {}
  for _, a in ipairs(market) do
    local name = ITEMS[a[1]][1] .. (a[6] or "") -- a[5], a[6]: a random bonus, its number and its name
    if text == "" or (exact and name == text) or (not exact and name:lower():find(text:lower(), 1, true)) then
      found[#found + 1] = a
    end
  end
  if sortBy == "unitprice" then
    table.sort(found, function(x, y) return x[3] / x[2] < y[3] / y[2] end)
  end
  list = {}
  if getAll then
    list, canAll = found, false
  else
    for i = page * 50 + 1, math.min(#found, page * 50 + 50) do
      list[#list + 1] = found[i]
    end
  end
  list.total = #found
  defer(function() FireGameEvent("AUCTION_ITEM_LIST_UPDATE") end)
end
CanSendAuctionQuery = function() return true, canAll end
local function Of(which)
  return which == "owner" and owner or list
end
GetNumAuctionItems = function(which)
  local l = Of(which)
  return #l, l.total or #l
end
GetAuctionItemInfo = function(which, i)
  local a = Of(which)[i]
  if not a then return nil end
  -- PAGE_LOADING: the sellers have not come yet (the game sends them a moment later).
  local loading = PAGE_LOADING and which == "list"
  return ITEMS[a[1]][1], 1, a[2], 2, true, 1, nil, a[3], 1, a[3], 0, nil, nil, not loading and a[4] or nil, a[4], 0,
    a[1], not loading
end
GetAuctionItemLink = function(which, i)
  local a = Of(which)[i]
  return a and ("|Hitem:" .. a[1] .. ":0:0:0:0:0:" .. (a[5] or 0) .. "|h[x]|h") or nil
end
GetAuctionItemTimeLeft = function() return 4 end
PlaceAuctionBid = function(which, i, amount)
  bids[#bids + 1] = { which = which, index = i, amount = amount, itemID = list[i] and list[i][1] }
  -- As the game does: "Bid accepted." for a buyout too, then "You won an auction for x".
  defer(function() FireGameEvent("CHAT_MSG_SYSTEM", ERR_AUCTION_BID_PLACED) end)
  defer(function() FireGameEvent("CHAT_MSG_SYSTEM", ERR_AUCTION_WON_S:format("x")) end)
end
-- The sell slot holds an item ID (false: empty). A click with an item on the cursor puts it there;
-- with an empty cursor it takes the item out. SELL_SLOT_BROKEN: the slot takes nothing.
ClickAuctionSellItemButton = function(button, mouse)
  SELL_CLICK = { button = button, mouse = mouse }
  if cursorItem and not SELL_SLOT_BROKEN then
    sellSlot, cursorItem = cursorItem.itemID, nil
  elseif not cursorItem and sellSlot then
    cursorItem, sellSlot = { itemID = sellSlot }, false
  end
end
GetAuctionSellItemInfo = function()
  if sellSlot then return "item", 1, 1, 1, true, 1, 1, 1, 1, sellSlot end
end
PostAuction = function(...)
  posts[#posts + 1] = { ... }
  sellSlot = false
  for _ = 1, select(5, ...) or 1 do
    defer(function() FireGameEvent("CHAT_MSG_SYSTEM", ERR_AUCTION_STARTED) end)
  end
  return true
end
CancelAuction = function(i)
  table.remove(owner, i)
  defer(function() FireGameEvent("CHAT_MSG_SYSTEM", ERR_AUCTION_REMOVED) end)
end
GetOwnerAuctionItems = function() defer(function() FireGameEvent("AUCTION_OWNED_LIST_UPDATE") end) end

local A = ns.AHLegacy
ns.AH, ns.ahOpen = A, true
ns.Throttle.Clear()
RunPending()

-- A search reads every page; an item on several pages is one row (cheapest price, all units).
local found
ns.Market.Search({ text = "Copper Ore", allPages = true }, function(rows) found = rows end)
RunPending()
assert(found and #found == 1, "one row for Copper Ore: " .. tostring(found and #found))
assert(found[1].itemID == 2770 and found[1].minPrice == 101 and found[1].totalQuantity == 600,
  "the cheapest per unit, every unit: " .. tostring(found[1].minPrice) .. " " .. tostring(found[1].totalQuantity))
assert(queries == 3, "three pages: " .. queries)

-- One item: a stackable item answers as a commodity, per unit, each stack apart. The game sorts it by
-- price per unit: the cheapest stacks in one query.
local listings
local beforeItem = queries
ns.ItemSearch.Search(ns.Compat.MakeItemKey(2589), true, function(l) listings = l end)
RunPending()
assert(listings and #listings == 2 and listings[1].unitPrice == 90 and listings[1].quantity == 10
  and listings[1].stackBuyout == 900, "linen: two stacks, the cheapest first, each with its stack price")
assert(queries == beforeItem + 1 and sortBy == "unitprice", "one query, sorted by price per unit")
assert(ns.AH.GetItemCommodityStatus({ bag = 0, slot = 99 }) ~= nil, "a status even for an empty slot")

-- Buying 10 linen: the 10 stack of the page the game has now, bought whole.
local bought
local function OnBought(job) bought = job end
ns.Events.On("Bought", OnBought)
assert(ns.Buy.StartCommodity(2589, 10, 90), "a quote")
RunPending()
local quoteJob = ns.Buy.GetPending()
assert(quoteJob and quoteJob.total == 900 and quoteJob.quantity == 10, "the quote: 900 for 10")
assert(ns.Buy.Confirm(), "confirmed")
assert(#bids == 1 and bids[1].index == 1 and bids[1].amount == 900 and bids[1].itemID == 2589, "the 90c stack")
RunPending()
assert(bought and bought.quantity == 10, "bought")
-- One stack by its own Buy button: that stack, whole, at its stack price.
bought = nil
ns.ItemSearch.Search(ns.Compat.MakeItemKey(2589), true, function(l) listings = l end)
RunPending()
local stack = listings[#listings]
assert(ns.Buy.PrepareItem(2589, stack.auctionID, stack.stackBuyout, nil, stack.quantity), "a stack's quote")
local stackJob = ns.Buy.GetPending()
assert(stackJob.quantity == 20 and stackJob.total == 2000 and stackJob.unitPrice == 100, "20 for 2000, 100 each")
assert(ns.Buy.Confirm(), "confirmed")
assert(bids[#bids].amount == 2000 and bids[#bids].index == 2, "the whole stack of 20")
RunPending()
assert(bought and bought.quantity == 20, "the stack bought")
ns.Events.Off("Bought", OnBought)

-- Gear: one auction is one item (its buyout, not per unit).
local gear
ns.ItemSearch.Search(ns.Compat.MakeItemKey(2309), false, function(l) gear = l end)
RunPending()
assert(gear and #gear == 1 and gear[1].buyout == 50000 and not gear[1].isCommodity, "the boots: one auction")

-- "Buy all of them" (the Sniper): the price comes and the purchase confirms itself, all in the
-- click. The old auction house takes a bid only from a click or key press: a frame later it
-- blocked it, and every such purchase "did not work".
do
  local inClick, outside = false, 0
  local realBid = PlaceAuctionBid
  PlaceAuctionBid = function(...)
    if not inClick then
      outside = outside + 1
    end
    return realBid(...)
  end
  local linenRows
  ns.ItemSearch.Search(ns.Compat.MakeItemKey(2589), true, function(l) linenRows = l end)
  RunPending()
  local bidsBefore = #bids
  inClick = true
  ns.Buy.StartCommodity(2589, 10, 90, { autoConfirm = true, maxTotal = 100000, source = "sniper" })
  local job = ns.Buy.GetPending()
  if job and not job.confirmed then
    ns.Buy.Confirm() -- an earlier test blocked the automatic confirm: Enter, in the same click here
  end
  inClick = false
  RunPending()
  PlaceAuctionBid = realBid
  assert(linenRows and #bids > bidsBefore and outside == 0,
    "the bids go out in the click: " .. (#bids - bidsBefore) .. " bids, " .. outside .. " outside")
  ns.AH.ReleaseList()
end

-- The Professions cart: Enter on a line whose item was never searched. Its search goes first, then
-- the price asks for Enter; the next Enter buys. Before, the answer came inside the call, before the
-- line was marked busy, and the line stayed on "Buying..." for good.
do
  ns.AH.ReleaseList()
  ns.Buy.Cancel()
  local bidsBefore = #bids
  ns.ShoppingRun.Start({ { itemID = 2318, qty = 5, unit = 50, where = "ah" }, { itemID = 2592, qty = 20, unit = 300, where = "ah" } })
  ns.ShoppingRun.Next() -- Light Leather: none on sale
  RunPending()
  local done = ns.ShoppingRun.Progress()
  assert(done == 1 and ns.ShoppingRun.Current().itemID == 2592, "nothing on sale: that line fails, the run goes on")
  ns.ShoppingRun.Next() -- wool: its page first
  RunPending()
  local job = ns.Buy.GetPending()
  assert(job and job.total == 6000 and job.quantity == 20 and not job.confirmed,
    "the price after the search waits for Enter: " .. tostring(job and job.total))
  assert(#bids == bidsBefore, "no bid outside a key press")
  ns.ShoppingRun.Next() -- Enter: confirm
  assert(#bids == bidsBefore + 1 and bids[#bids].itemID == 2592, "Enter buys the wool")
  RunPending()
  local doneNow, total, spent = ns.ShoppingRun.Progress()
  assert(doneNow == 2 and total == 2 and spent == 6000 and not ns.ShoppingRun.IsActive(), "the run is done: " .. doneNow)
  -- A blocked bid (the game wants a key for each): nothing is lost, the next Enter sends it.
  ns.ItemSearch.Search(ns.Compat.MakeItemKey(2589), true, function() end)
  RunPending()
  ns.Buy.StartCommodity(2589, 10, 90)
  local realBid = PlaceAuctionBid
  PlaceAuctionBid = function()
    FireGameEvent("ADDON_ACTION_BLOCKED", "AuctionDetonator", "PlaceAuctionBid()")
  end
  ns.Buy.Confirm()
  PlaceAuctionBid = realBid
  local again = ns.Buy.GetPending()
  assert(again and again.total == 900 and not again.confirmed, "blocked: the quote stays")
  local before = #bids
  assert(ns.Buy.Confirm() and #bids == before + 1, "the next key press sends it")
  RunPending()
  ns.AH.ReleaseList()
end

-- The game has another page now (the copper ore's): a cart line must search its item first.
local function AwayPage()
  ns.Buy.Cancel()
  ns.AH.ReleaseList()
  ns.ItemSearch.Search(ns.Compat.MakeItemKey(2770), true, function() end)
  RunUpdates()
  ns.AH.ReleaseList()
end

-- The cart's search is never thrown away: a click on another line (its listings) while the
-- purchase searched took its place, the price never came, and Enter did nothing for good.
do
  AwayPage()
  local bidsBefore = #bids
  ns.ShoppingRun.Start({ { itemID = 2592, qty = 20, unit = 300, where = "ah" } })
  ns.ShoppingRun.Next() -- wool: its search
  local other
  ns.ItemSearch.Search(ns.Compat.MakeItemKey(2589), true, function(l) other = l or false end)
  RunUpdates()
  local job = ns.Buy.GetPending()
  assert(job and job.itemID == 2592 and job.total == 6000 and not job.confirmed,
    "the cart's price came: " .. tostring(job and job.total))
  assert(other == nil, "the other search waits while you buy")
  ns.ShoppingRun.Next() -- Enter: confirm
  assert(#bids == bidsBefore + 1 and bids[#bids].itemID == 2592, "Enter buys the wool")
  RunUpdates()
  local _, _, _, failed = ns.ShoppingRun.Progress()
  assert(not ns.ShoppingRun.IsActive() and failed == 0, "bought, nothing failed")
  assert(other and #other > 0, "then the other search goes")
  ns.AH.ReleaseList()
end

-- The page changed before the confirm (another search): Enter searches the item again and asks
-- once more, the line does not fail.
do
  AwayPage()
  local bidsBefore = #bids
  ns.ShoppingRun.Start({ { itemID = 2592, qty = 20, unit = 300, where = "ah" } })
  ns.ShoppingRun.Next()
  RunUpdates()
  assert(ns.Buy.GetPending() and ns.Buy.GetPending().total == 6000, "the price")
  assert(ns.Buy.GetPending().quantity == 20 and #bids == bidsBefore, "it waits for Enter")
  ns.AH.ReleaseList() -- the hold is over: another search replaces the page
  ns.ItemSearch.Search(ns.Compat.MakeItemKey(2770), true, function() end)
  RunUpdates()
  ns.ShoppingRun.Next() -- Enter: the wool is not on the page now
  assert(#bids == bidsBefore, "no bid on another page")
  RunUpdates()
  local job = ns.Buy.GetPending()
  assert(job and job.total == 6000 and not job.confirmed and ns.ShoppingRun.IsActive(),
    "searched again: Enter once more: " .. tostring(job and job.total) .. " " .. tostring(job and job.confirmed))
  ns.ShoppingRun.Next()
  assert(#bids == bidsBefore + 1 and bids[#bids].itemID == 2592, "now it buys")
  RunUpdates()
  local _, _, _, failed = ns.ShoppingRun.Progress()
  assert(not ns.ShoppingRun.IsActive() and failed == 0, "bought, nothing failed")
  ns.AH.ReleaseList()
end

-- No price in time (the search waited behind a read of the market): the purchase ends, the same
-- line goes with the next Enter (3 tries), and the screen says so.
do
  AwayPage()
  ns.ShoppingRun.Start({ { itemID = 2592, qty = 20, unit = 300, where = "ah" } })
  local realCan = CanSendAuctionQuery
  CanSendAuctionQuery = function() return false, false end
  ns.ShoppingRun.Next()
  local asking = ns.Buy.GetPending()
  assert(asking and not asking.total, "searching: " .. tostring(asking and asking.total) .. " " .. tostring(ns.ShoppingRun.Current() and ns.ShoppingRun.Current().status))
  FireTimers()
  CanSendAuctionQuery = realCan
  assert(not ns.Buy.GetPending() and ns.ShoppingRun.IsActive() and ns.ShoppingRun.Current().itemID == 2592
    and ns.ShoppingRun.WillRetry(), "no price: the line stays for the next Enter")
  RunUpdates()
  assert(not ns.Buy.GetPending(), "the old search gives no price later")
  ns.ShoppingRun.Next()
  RunUpdates()
  assert(ns.Buy.GetPending() and ns.Buy.GetPending().total == 6000, "the next Enter asks again")
  ns.ShoppingRun.Stop()
  ns.AH.ReleaseList()
end

-- Buying needs the item's page in the game's hands: after its search the page is held, and the
-- Sniper waits instead of reading the market over it (before, no purchase worked while it ran).
ns.ItemSearch.Search(ns.Compat.MakeItemKey(2589), true, function(l) listings = l end)
RunPending()
assert(ns.AH.IsHolding(), "the linen page is held to buy from")
local beforeHold = queries
ns.Sniper.Start({})
RunPending()
assert(ns.Sniper.GetProgress().holding and queries == beforeHold, "the Sniper waits while you buy")
ns.Sniper.Stop()
-- A look at the newest auctions asked while the page is held: answered at once with nothing new,
-- so it never stands in front of your next search (it blocked it for 30 seconds: "Searching...").
local newestAnswered = false
local function OnNewest() newestAnswered = true end
ns.Events.OnGame("AUCTION_HOUSE_BROWSE_RESULTS_UPDATED", OnNewest)
ns.AH.SendNewestQuery()
RunPending()
ns.Events.OffGame("AUCTION_HOUSE_BROWSE_RESULTS_UPDATED", OnNewest)
assert(newestAnswered and queries == beforeHold and ns.AH.NewestCount() == 0, "held page: no look now, nothing new")
-- The market scan making room keeps the other jobs in the queue (an item's search was dropped there
-- without a word, and its screen said "Searching..." for good).
local itemRan = false
ns.Throttle.Enqueue(function() end, "summary", { market = true })
ns.Throttle.Enqueue(function() itemRan = true; ns.Throttle.Done() end, "item")
ns.Throttle.Clear()
RunPending()
assert(itemRan and not ns.Throttle.IsBusy(), "the item's search still goes")
-- The page changed anyway (another search): the purchase says so, not "someone bought it".
local failText
local function OnFailed(reason, detail) failText = ns.Buy.FailText(reason, detail) end
ns.Events.On("BuyFailed", OnFailed)
ns.Market.Search({ text = "Copper Ore" }, function() end)
RunPending()
local linen = listings[1]
assert(ns.Buy.PrepareItem(2589, linen.auctionID, linen.stackBuyout, nil, linen.quantity) and ns.Buy.Confirm(), "a try")
RunPending()
ns.Events.Off("BuyFailed", OnFailed)
assert(failText == ns.L["BUY_FAILED_MOVED"], "another page: search again, click again: " .. tostring(failText))
ns.AH.ReleaseList()

-- The whole market at once ("getAll"), when the game allows it. It is read a little each frame (here
-- 100 auctions, the least), and nothing else may ask the game meanwhile; then handed out a few items
-- a frame (here 2), each item once with all its auctions.
local before = queries
ns.GetMarketDB().lastScan = nil
local savedBudget, savedDeliver = ns.AHLegacy.READ_BUDGET, ns.AHLegacy.DELIVER
ns.AHLegacy.READ_BUDGET, ns.AHLegacy.DELIVER = -1, 2
local slices = 0
local function OnSlice() slices = slices + 1 end
ns.Events.OnGame("AUCTION_HOUSE_BROWSE_RESULTS_ADDED", OnSlice)
assert(ns.Market.StartSummary(true, true), "the summary scan starts")
local readNow, readOf
for _ = 1, 20 do
  RunSome(1)
  readNow, readOf = ns.AHLegacy.ReadAllProgress()
  if readNow then
    break
  end
end
assert(readNow == 100 and readOf == #market, "read in steps: " .. tostring(readNow) .. " of " .. tostring(readOf))
local queriesWhileReading = queries
ns.AH.SendSearchQuery(ns.Compat.MakeItemKey(2589))
assert(queries == queriesWhileReading, "no other query while the getAll answer is read")
RunPending()
ns.Events.OffGame("AUCTION_HOUSE_BROWSE_RESULTS_ADDED", OnSlice)
ns.AHLegacy.READ_BUDGET, ns.AHLegacy.DELIVER = savedBudget, savedDeliver
assert(slices == 1, "4 items, 2 a frame: the first answer and one more: " .. slices)
assert(queries > before + 1 and not canAll, "one getAll query, then the held search: " .. (queries - before))
assert(ns.DB.GetLatest(2770) == 101 and ns.DB.GetLatest(2592) == 300, "prices from getAll")
assert(ns.GetMarketDB().lastScan, "the scan finished")
ns.AH.ReleaseList() -- the held search's page: no purchase now

-- getAll was just used: the next scan never reads the market 50 auctions a page (800 pages on a big
-- server). It waits for the game, says so, and starts by itself when the game allows the getAll.
ns.Market.CancelFullWait()
before = queries
ns.GetMarketDB().lastScan = nil
assert(not ns.Market.StartSummary(true) and ns.Market.IsWaitingForFullScan(), "the scan waits for the getAll")
RunPending()
assert(queries == before and ChatHas(ns.L["SCAN_FULL_WAIT"]:sub(1, 20)), "no page read while it waits; it says so")
local wait = ns.AH.FullScanWait()
assert(wait > 0 and wait <= ns.AHLegacy.FULL_EVERY, "about 15 minutes: " .. wait)
FireTimers()
assert(queries == before and ns.Market.IsWaitingForFullScan(), "still not allowed: it keeps waiting")
canAll = true
FireTimers()
RunPending()
assert(queries == before + 1 and ns.GetMarketDB().lastScan, "allowed again: the getAll scan ran by itself")
assert(ns.Market.IsWaitingForFullScan(), "and the next one waits for the game again (every 15 minutes, AH open)")
ns.Market.CancelFullWait()

-- A list (SearchForItemKeys): one exact search per item, a row each.
local listed
ns.Market.SearchItems({ 2589, 2770 }, function(rows) listed = rows end)
RunPending()
assert(listed and #listed == 2, "a list: a row per item: " .. tostring(listed and #listed))
local byID = {}
for _, row in ipairs(listed) do
  byID[row.itemID] = row
end
assert(byID[2589].minPrice == 90 and byID[2589].totalQuantity == 30 and byID[2770].totalQuantity == 250,
  "the list rows: cheapest, the cheapest page of each")

-- A random bonus on the old auction house: half of them are negative numbers ("of the Eagle" is -6).
-- The key that finds it again keeps the number: without it the item was searched by its bare name,
-- found nothing, and said "no longer on sale" with the goggles still there.
do
  assert(ns.Compat.VariantItemKey(7000, -6).itemSuffix == -6, "a negative bonus keeps its number")
  table.insert(market, { 7000, 1, 1500, "Bob", -6, " of the Eagle" })
  table.insert(market, { 7000, 1, 1600, "Ann", 77, " of the Owl" })
  local function Found(itemKey)
    local got
    ns.ItemSearch.Search(itemKey, nil, function(listings) got = listings end)
    RunPending()
    return got
  end
  local eagle = Found(ns.Compat.VariantItemKey(7000, -6))
  assert(eagle and #eagle == 1 and eagle[1].unitPrice == 1500, "that bonus is found: " .. tostring(eagle and #eagle))
  -- A whole read can lose the bonus (no link yet): the item without it is still on sale, under another name.
  local bare = Found(ns.Compat.MakeItemKey(7000))
  assert(bare and #bare == 2, "gear with no bonus known: every bonus is found: " .. tostring(bare and #bare))
  table.remove(market)
  table.remove(market)
  ns.AH.ReleaseList()
end

-- The getAll read above is the market of now: per item, what it is worth on sale (the average of
-- its cheapest units, 15% to 30% of them).
local nowOre = ns.AH.MarketNow(2770, 0)
assert(nowOre and nowOre.count == 120 and nowOre.median == 104,
  "Copper Ore now: " .. tostring(nowOre and nowOre.count) .. " " .. tostring(nowOre and nowOre.median))
-- Troll auctions do not make the worth: one stack of 5 at 1g and six of 1 at 700g each is worth 1g
-- (the middle auction said 700g). One cheap unit among many normal ones keeps the normal worth.
assert(ns.AHLegacy.NowValue({ 10000, 7000000, 7000000, 7000000, 7000000, 7000000, 7000000 },
  { 5, 1, 1, 1, 1, 1, 1 }) == 10000, "trolls at 700g: worth 1g")
assert(ns.AHLegacy.NowValue({ 10, 10000 }, { 1, 100 }) > 9800, "one bait at 10c: worth stays about 1g")
-- Saved with the market: after a /reload the Sniper still knows what things are worth.
assert(ns.GetMarketDB().now and ns.GetMarketDB().now.items["2770:0"], "the market of now is saved")
-- A disenchant deal only when one of your characters can disenchant it.
do
  local me = ns.Account.Me()
  local savedProfessions = me.professions
  me.professions = {}
  assert(not ns.Disenchant.CanSomeoneDisenchant(2309), "no enchanter: no disenchant deal")
  me.professions = { { id = 333, name = "Enchanting", rank = 375, max = 375 } }
  assert(ns.Disenchant.CanSomeoneDisenchant(2309), "an enchanter with skill: a disenchant deal")
  -- WoW: Forever asks for no skill: an enchanter at 1 disenchants it too. (Classic Era and TBC: each
  -- item's own skill, from the CMaNGOS database.)
  me.professions = { { id = 333, name = "Enchanting", rank = 1, max = 75 } }
  assert(ns.DisenchantData or ns.Disenchant.CanSomeoneDisenchant(2309), "Forever: any enchanter")
  me.professions = savedProfessions
end
assert(ns.AH.MarketNowInfo().items == 4, "the market of now: 4 items")
-- Sales auction by auction: an auction of others gone between two whole reads, that could not have
-- run out of time meanwhile. Short time left: it may have expired, no sale.
do
  local before = { ["2770:5:500"] = { 3, 1, 0 }, ["2770:5:600"] = { 1, 1, 0 }, ["2589:20:2000"] = { 4, 2, 0 } }
  local now = { ["2589:20:2000"] = { 4, 1, 0 } }
  local sold = {}
  for _, sale in ipairs(ns.AHLegacy.SalesBetween(before, now, 15 * 60)) do
    sold[sale.itemID .. ":" .. sale.unit] = sale.units
  end
  assert(sold["2770:100"] == 5 and sold["2770:120"] == nil and sold["2589:100"] == 20,
    "15 min apart: the long and very long ones sold, the short one may have expired")
  sold = {}
  for _, sale in ipairs(ns.AHLegacy.SalesBetween(before, now, 3 * 3600)) do
    sold[sale.itemID] = sale.units
  end
  assert(sold[2770] == nil and sold[2589] == 20, "3 h apart: only the very long one is sure")
  -- The sales count for the Sold/24h column and the market value; units that only went down do not.
  local soldBefore = ns.DB.SoldLast24h(2770) or 0
  assert(ns.DB.AddAuctionSale(2770, 0, 100, 5, time()), "a sale seen auction by auction")
  ns.DB.MarkAuctionSales(time() - 3600)
  assert(ns.DB.SoldLast24h(2770) == soldBefore + 5, "Sold/24h counts it: " .. tostring(ns.DB.SoldLast24h(2770)))
  -- "Sold nothing" needs hours of watching: right after the second whole read every item has 0 sold,
  -- and the Sniper took them all for items that do not sell (hundreds of deals gone).
  do
    local market = ns.GetMarketDB()
    local savedWatch = market.salesWatch
    market.salesWatch = nil
    local unsold = 9102
    assert(ns.DB.SoldLast24h(unsold) == nil, "no watching yet: unknown, not 0")
    ns.DB.MarkAuctionSales(time() - 3600, 15 * 60)
    assert(ns.DB.SoldLast24h(unsold) == nil, "15 minutes of watching: unknown, not 0")
    ns.DB.MarkAuctionSales(time() - 1800, 10 * 3600)
    assert(ns.DB.SoldLast24h(unsold) == nil, "a long gap between reads is no watching")
    assert(ns.DB.SoldLast24h(2770) == soldBefore + 5, "a sale seen always counts")
    for i = 6, 1, -1 do
      ns.DB.MarkAuctionSales(time() - i * 3600, 3600)
    end
    assert(ns.DB.SoldLast24h(unsold) == 0, "hours of watching and no sale: 0")
    market.salesWatch = { time() - 30 * 3600, 3600 * 7 }
    assert(ns.DB.SoldLast24h(unsold) == nil, "watching of more than a day ago does not count")
    market.salesWatch = savedWatch
  end
  local record = ns.DB.GetRecord(2770)
  local h = record.h
  local salesBefore = 0
  for _, row in pairs(ns.DB.SoldRows(record)) do salesBefore = salesBefore + row[1] end
  ns.DB.AddSample(record, time() + 1200, 100, 1)
  ns.DB.AddSample(record, time() + 2400, 100, 1)
  ns.DB.AddSample(record, time() + 3600, 100, 1)
  local salesAfter = 0
  for _, row in pairs(ns.DB.SoldRows(record)) do salesAfter = salesAfter + row[1] end
  assert(salesAfter == salesBefore, "units that went down between scans are no sale on the old auction house")
  record.h = h
end

-- Started while a getAll read is on its way (the scan when the auction house opens): the Sniper
-- waits for it instead of throwing it away. Then, with getAll used, each round looks only at the
-- newest auctions (the last pages), fast.
canAll = true
ns.GetMarketDB().lastScan = nil
assert(ns.Market.StartSummary(true, true) and ns.AH.IsReadingAll(), "a getAll read on its way")
ns.Sniper.Start({})
assert(ns.Sniper.GetProgress().waitingScan and ns.Market.IsSummaryRunning(), "the Sniper waits, the read goes on")
RunPending()
assert(not ns.Market.IsSummaryRunning() and not canAll, "the read finished")
local progress = ns.Sniper.GetProgress()
assert(progress.round == 1 and progress.lastKind == "newest" and progress.lastNew == 0 and not progress.busy,
  "round 1: the newest auctions, none new: " .. tostring(progress.lastKind) .. " " .. tostring(progress.lastNew))
-- The bar under the list: the newest auctions, filling up to the next whole read (15 minutes).
do
  local fill, text = ns.SniperTab.Progress()
  assert(fill and fill >= 0 and fill < 1 and text and text:find("1", 1, true),
    "the bar: round 1, filling up to the next whole read: " .. tostring(fill) .. " " .. tostring(text))
end
-- A new auction far under the price of now: a deal at once, with no price history needed.
market[#market + 1] = { 2770, 5, 100, "Cat" } -- 20c each, the others 101c to 124c
local marketPages, countingQuery = 0, QueryAuctionItems
QueryAuctionItems = function(text, ...)
  if text == "" then
    marketPages = marketPages + 1 -- not the item search the screen makes for a deal
  end
  return countingQuery(text, ...)
end
ns.Sniper.RoundNow()
RunPending()
QueryAuctionItems = countingQuery
progress = ns.Sniper.GetProgress()
assert(progress.lastNew == 1 and progress.totalNew == 1, "one new auction: " .. tostring(progress.lastNew))
assert(marketPages == 2, "the newest auctions: two pages, not the whole market: " .. marketPages)
local oreDeal
for _, deal in ipairs(ns.Sniper.GetDeals(0.3)) do
  if deal.itemID == 2770 then
    oreDeal = deal
  end
end
assert(oreDeal and oreDeal.price == 20, "the cheap Copper Ore is a deal")
-- Someone bought the cheap ones and listed them again high: the market of now is a wall at 15g, but
-- it sold at 40s (one day of sales). A 4g one is no "75% off" deal: never worth more than what sold.
do
  local savedNow, savedValue, savedSold = ns.AH.MarketNow, ns.DB.GetMarketValue, ns.DB.SoldLast24h
  ns.AH.MarketNow = function() return { median = 157367, count = 20 } end
  ns.DB.SoldLast24h = function() return 12 end
  local row = { itemID = 1529, itemKey = ns.Compat.MakeItemKey(1529), minPrice = 39969, totalQuantity = 48 }
  ns.DB.GetMarketValue = function() return nil, 0 end
  local wall = ns.Sniper.Evaluate(row)
  assert(wall and wall.kind == "flip" and wall.baseline == 157367, "no sales known: the market of now")
  ns.DB.GetMarketValue = function() return 4081, 1 end
  local sold = ns.Sniper.Evaluate(row)
  assert(not sold or sold.kind ~= "flip", "sold at 40s: a Jade at 4g is no deal")
  row.minPrice = 1500
  sold = ns.Sniper.Evaluate(row)
  assert(sold and sold.kind == "flip" and sold.baseline == 4081, "at 15s it is, against what sold")
  ns.AH.MarketNow, ns.DB.GetMarketValue, ns.DB.SoldLast24h = savedNow, savedValue, savedSold
end
-- The newest auctions are not all of an item's auctions: never saved as its price or units (a troll
-- auction of 700g became the item's price, and the units not seen looked sold).
local _, _, oreUnits = ns.DB.GetLatest(2770)
assert(oreUnits and oreUnits >= 600, "the ore's units are still the whole read's: " .. tostring(oreUnits))
ns.AH.ReleaseList() -- the deal's page, searched to buy from: not buying now
-- An answer the game loses: the round starts again by itself.
local realQuery = QueryAuctionItems
QueryAuctionItems = function() queries = queries + 1 end
ns.Sniper.RoundNow()
RunPending()
assert(ns.Sniper.GetProgress().busy and not ns.Sniper.CheckStall(), "waiting for an answer, not stalled yet")
QueryAuctionItems = realQuery
local savedStall = ns.Sniper.STALL
ns.Sniper.STALL = -1
assert(ns.Sniper.CheckStall(), "no answer for too long: a new round")
ns.Sniper.STALL = savedStall
FireTimers()
RunPending()
progress = ns.Sniper.GetProgress()
assert(progress.round >= 3, "the new round answered: " .. tostring(progress.round))
-- getAll allowed again: a round reads the whole market, and it is the market of now again.
canAll = true
ns.Sniper.RoundNow()
RunPending()
progress = ns.Sniper.GetProgress()
assert(progress.lastKind == "full" and progress.lastCount == 4 and not canAll, "a whole read: " .. tostring(progress.lastKind))
assert(ns.AH.MarketNow(2770, 0).count == 121, "the new auction is in the market of now")
ns.Sniper.Stop()
RunPending()
table.remove(market)
-- Stopped: the deals of the last whole read, but only while it is recent (20 minutes). After a relog
-- an older read showed deals long gone.
local realEvaluate = ns.Sniper.Evaluate
ns.Sniper.Evaluate = function(row) -- every item a deal, to count them
  return { kind = "flip", itemID = row.itemID, itemKey = row.itemKey, key = "test:" .. row.itemID, price = row.minPrice,
    qty = row.totalQuantity, onSale = row.totalQuantity, baseline = row.minPrice * 2, reference = row.minPrice * 2,
    profit = row.minPrice, discount = 0.5, profits = { ah = row.minPrice } }
end
do
  ns.Sniper.ForgetLastScanDeals()
  local fresh = #ns.Sniper.LastScanDeals(0)
  local realTime = time
  time = function() return realTime() + 21 * 60 end
  ns.Sniper.ForgetLastScanDeals()
  local old = #ns.Sniper.LastScanDeals(0)
  time = realTime
  ns.Sniper.ForgetLastScanDeals()
  assert(fresh > 0 and old == 0, "a read 21 minutes old shows no deals: " .. fresh .. " then " .. old)
end
-- The best deal is picked by itself: when it is no longer on sale, no "too late" (you never tried).
do
  local deal = ns.Sniper.LastScanDeals(0)[1]
  local realSearch, realSuppress = ns.ItemSearch.Search, ns.Sniper.Suppress
  ns.ItemSearch.Search = function(_, _, done) done({}) end
  ns.Sniper.Suppress = function() end -- the tests below still want this item on the list
  ns.SniperTab.Select(deal)
  ns.ItemSearch.Search, ns.Sniper.Suppress = realSearch, realSuppress
  local status = ns.SniperTab.frame.Status:GetText()
  local tail = ns.L["SNIPER_NOT_ON_SALE"]:gsub("^%%s", "")
  assert(status ~= ns.L["SNIPER_GONE"] and status:sub(-#tail) == tail,
    "not on sale, not too late: " .. tostring(status))
  ns.SniperTab.Select(nil)
end
ns.Sniper.Evaluate = realEvaluate
ns.Sniper.ForgetLastScanDeals()

-- A whole read shows its deals while it is read (a little each frame), not all at once at its end:
-- here the scan when the auction house opens, which the Sniper waits for.
canAll = true
ns.GetMarketDB().lastScan = nil
table.insert(market, 5, { 2770, 5, 100, "Cat" }) -- 20c each, early in the answer
local savedReadBudget, savedSupply = ns.AHLegacy.READ_BUDGET, ns.Sniper.SUPPLY_DAYS
ns.AHLegacy.READ_BUDGET = -1 -- 100 auctions a frame
ns.Sniper.SUPPLY_DAYS = math.huge -- Forever's tests above sold little ore: no "too many on sale" here
assert(ns.Market.StartSummary(true, true), "a getAll read on its way")
ns.Sniper.Start({})
local function OreDeal()
  for _, deal in ipairs(ns.Sniper.GetDeals(0.3)) do
    if deal.itemID == 2770 then
      return deal
    end
  end
end
local dealWhileReading
for _ = 1, 20 do
  RunSome(1)
  if ns.AHLegacy.ReadAllProgress() then
    local fill, text = ns.SniperTab.Progress()
    assert(fill and fill < 1 and text and text:find("%", 1, true), "the bar while the read goes: " .. tostring(text))
  end
  if ns.AHLegacy.ReadAllProgress() and OreDeal() then
    dealWhileReading = true
    break
  end
end
assert(dealWhileReading, "the cheap Copper Ore shows while the read goes on")
RunPending()
ns.AHLegacy.READ_BUDGET = savedReadBudget
assert(not ns.AH.IsReadingAll() and OreDeal() and OreDeal().price == 20, "and it stays after the read")
ns.Sniper.Stop()
RunPending()
-- Stop shows the last scan's deals; Start again shows them too, at once (before, Start emptied the
-- list and Stop filled it with "a lot more").
local function HasOre(list)
  for _, deal in ipairs(list) do
    if deal.itemID == 2770 then
      return true
    end
  end
end
assert(HasOre(ns.Sniper.LastScanDeals(0.3)), "stopped: the last scan's ore deal")
ns.Sniper.Start({})
assert(HasOre(ns.Sniper.GetAllDeals(0.3)) or not ns.Compat.IsLegacyAH(),
  "sniffing again: the last scan's deals show at once (TBC, Era; WoW: Forever reads it all each round)")
ns.Sniper.Stop()
RunPending()
ns.Sniper.SUPPLY_DAYS = savedSupply
table.remove(market, 5)
ns.AH.ReleaseList()

-- Up to v0.16.6 the scans' history of TBC and Classic Era was built from parts of the auctions: it
-- goes once (samples, sales the scans saw, prices a day); your own sales from the mail stay.
do
  local db = ns.GetMarketDB()
  db.historyFix = nil
  db.items[99001] = { m = 500, q = 3, d = { [1] = { 1, 2, 3, 4, 5 } }, h = { 1, 2, 3 },
    s = { [1] = { 10, 100000, 1, 70000 }, [2] = { 4, 4000, 1000, 1000, 2, 2000 } } }
  assert(ns.DB.FixLegacyHistory(), "the fix runs once")
  local r = db.items[99001]
  assert(not r.h and r.d == "" and not ns.DB.SoldRows(r)[1] and ns.DB.SoldRows(r)[2][1] == 2 and ns.DB.SoldRows(r)[2][2] == 2000 and r.m == 500,
    "scan history gone, the mail's sales and the last price stay")
  assert(not ns.DB.FixLegacyHistory(), "and never again")
  db.items[99001] = nil
end

-- A search while the scan's getAll is on its way (the scan when the auction house opens, a big auction
-- house: its answer is late). The search goes at once: the getAll is dropped (the scan waits for the
-- next one), and its late answer is never taken for the search's page. The Sniper never cuts in.
do
  canAll = true
  ns.GetMarketDB().lastScan = nil
  local realQuery, held = QueryAuctionItems, nil
  QueryAuctionItems = function(...)
    realQuery(...)
    if not held then
      held = table.remove(pending) -- the getAll answer has not come yet
    end
  end
  assert(ns.Market.StartSummary(true, true) and ns.AH.IsReadingAll() and held, "a late getAll on its way")
  ns.Sniper.Start({})
  local got = { "none", "none" }
  ns.Market.Search({ text = "Linen" }, function(r) got[1] = r end)
  assert(not ns.Market.IsSearchWaitingForScan() and not ns.AH.IsReadingAll(), "the search does not wait")
  ns.Market.Search({ text = "Wool" }, function(r) got[2] = r end)
  assert(got[1] == nil, "a newer search takes its place")
  assert(not ns.Sniper.CheckStall(), "the Sniper's stall check waits")
  QueryAuctionItems = realQuery
  RunPending()
  assert(type(got[2]) == "table" and #got[2] == 1 and got[2][1].itemID == 2592,
    "the search answered at once: " .. tostring(type(got[2]) == "table" and #got[2] or got[2]))
  assert(not ns.Market.IsSummaryRunning(), "the scan waits for the next getAll")
  got[2] = "none"
  QueryAuctionItems = function(...)
    realQuery(...)
    table.remove(pending) -- its page has not come yet
  end
  ns.Market.Search({ text = "Wool" }, function(r) got[2] = r end)
  RunPending()
  QueryAuctionItems = realQuery
  local page = list
  list = { total = #market } -- the dropped getAll's answer comes now, while the search waits for its page
  for i, a in ipairs(market) do
    list[i] = a
  end
  held()
  RunPending()
  assert(got[2] == "none", "the late getAll answer is not the search's page")
  list = page
  FireGameEvent("AUCTION_ITEM_LIST_UPDATE") -- then its page comes
  RunPending()
  assert(type(got[2]) == "table" and #got[2] == 1 and got[2][1].itemID == 2592, "the search's own page")
  ns.Market.CancelFullWait()
  ns.Sniper.Stop()
  RunPending()
  ns.AH.ReleaseList()
end

-- The getAll answer is already here and being read (a second or two): a search goes right after it,
-- and the prices of the whole market are kept.
do
  canAll = true
  ns.GetMarketDB().lastScan = nil
  local savedBudget = ns.AHLegacy.READ_BUDGET
  ns.AHLegacy.READ_BUDGET = -1 -- 100 auctions a frame
  assert(ns.Market.StartSummary(true, true), "a getAll on its way")
  RunSome(1)
  assert(ns.AHLegacy.ReadAllProgress(), "its answer is being read")
  local got = "none"
  ns.Market.Search({ text = "Wool" }, function(r) got = r end)
  assert(ns.Market.IsSearchWaitingForScan(), "the search goes right after the read")
  RunPending()
  ns.AHLegacy.READ_BUDGET = savedBudget
  assert(ns.GetMarketDB().lastScan and type(got) == "table" and #got == 1, "read kept, and the search answered")
  ns.Market.CancelFullWait()
  ns.AH.ReleaseList()
end

-- A search that took a getAll's place frees the list as soon as the getAll answer comes (before, the
-- search waited up to two minutes).
do
  canAll = true
  local realQuery, held = QueryAuctionItems, nil
  QueryAuctionItems = function(...)
    realQuery(...)
    if not held then
      held = table.remove(pending)
    end
  end
  A.SendBrowseQuery({ searchString = "", sorts = {}, filters = {}, itemClassFilters = {} })
  assert(A.IsReadingAll() and held, "a getAll on its way")
  local answered = 0
  local function OnAnswer() answered = answered + 1 end
  ns.Events.OnGame("AUCTION_HOUSE_BROWSE_RESULTS_UPDATED", OnAnswer)
  A.SendBrowseQuery({ searchString = "Wool", sorts = {}, filters = {}, itemClassFilters = {} })
  RunPending()
  assert(answered == 0, "the search waits while the getAll answer is on its way")
  QueryAuctionItems = realQuery
  held()
  RunPending()
  assert(answered == 1 and not A.IsReadingAll(), "the getAll answer came: the search went at once")
  ns.Events.OffGame("AUCTION_HOUSE_BROWSE_RESULTS_UPDATED", OnAnswer)
  A.ReleaseList()
end

-- A page is read once it is whole: the sellers come a moment after the rest (else "is it mine?"
-- and the buying checks go wrong). After PAGE_WAIT seconds it is read as it is.
do
  local savedAfter, held = C_Timer.After, nil
  C_Timer.After = function(delay, fn)
    if delay == A.PAGE_WAIT then held = fn else savedAfter(delay, fn) end
  end
  local answered = 0
  local function OnAnswer() answered = answered + 1 end
  ns.Events.OnGame("COMMODITY_SEARCH_RESULTS_UPDATED", OnAnswer)
  PAGE_LOADING = true
  A.SendSearchQuery(A.MakeItemKey(2592))
  RunPending()
  assert(answered == 0 and held, "no sellers yet: the page waits")
  PAGE_LOADING = nil
  FireGameEvent("AUCTION_ITEM_LIST_UPDATE")
  RunPending()
  assert(answered == 1, "read once the sellers came")
  PAGE_LOADING = true
  A.SendSearchQuery(A.MakeItemKey(2592))
  RunPending()
  held()
  RunPending()
  assert(answered == 2, "a seller that never comes: read anyway after the wait")
  PAGE_LOADING = nil
  C_Timer.After = savedAfter
  ns.Events.OffGame("COMMODITY_SEARCH_RESULTS_UPDATED", OnAnswer)
  A.ReleaseList()
end

-- A getAll: the game's own window does not get the list event while it is read (it would draw
-- every auction again), and gets it back after.
do
  local blizzard = CreateFrame("Frame")
  blizzard:RegisterEvent("AUCTION_ITEM_LIST_UPDATE")
  local registered = true
  blizzard.UnregisterEvent = function() registered = false end
  blizzard.RegisterEvent = function() registered = true end
  local savedFrames = GetFramesRegisteredForEvent
  local mutedDuring
  GetFramesRegisteredForEvent = function() return blizzard, ns.Events.frame end
  canAll = true
  local function OnRead() mutedDuring = not registered end
  ns.Events.OnGame("REPLICATE_ITEM_LIST_UPDATE", OnRead)
  A.ReplicateItems()
  assert(not registered, "muted from the getAll on")
  RunPending()
  assert(registered and mutedDuring == false, "back when the copy is ready")
  ns.Events.OffGame("REPLICATE_ITEM_LIST_UPDATE", OnRead)
  GetFramesRegisteredForEvent = savedFrames
end

-- The Sniper's purchase mode on the old auction house: from the key press to the end of the purchase
-- only its own queries go. Before, the page to buy from was held 30 s from the pick on, and a list or
-- filtered round, another screen's search or a getAll took the game's list ("the page changed").
do
  local P = ns.Purchase
  ns.Buy.Cancel()
  ns.AH.ReleaseList()
  local linen = { itemID = 2589, itemKey = ns.Compat.MakeItemKey(2589), key = "2589:0:0", price = 90, maxPrice = 95 }
  -- A filtered round in flight: dropped at the key press, its next page never asked.
  ns.Sniper.Start({ text = "Copper Ore" })
  assert(ns.Sniper.GetProgress().busy, "a filtered round in flight")
  local before = queries
  P.Press(linen, { name = "Linen Cloth", limit = 10 }) -- no listings yet: searched first
  RunUpdates()
  assert(P.StepOf(linen) == "ready" and queries == before + 1, "only the item's search went: " .. (queries - before))
  -- A list's search (one exact search per item) waits while you buy: the page to buy from stays.
  local other
  ns.Market.SearchItems({ 2770, 2592 }, function(r) other = r or false end)
  RunUpdates()
  assert(other == nil and queries == before + 1, "the other search waits")
  local bidsBefore = #bids
  P.Press(linen, { name = "Linen Cloth", limit = 10 }) -- Enter
  assert(#bids == bidsBefore + 1 and bids[#bids].itemID == 2589 and bids[#bids].amount == 900,
    "the next Enter buys from the item's page: " .. tostring(bids[#bids].itemID))
  RunUpdates()
  assert(not P.IsActive() and not ns.AH.IsLocked(), "bought: the auction house is free")
  RunUpdates()
  assert(type(other) == "table" and #other == 2, "then the list's search goes")
  ns.Sniper.Stop()
  RunUpdates()
  -- A stack of 10 and a limit of 5: stacks are bought whole, so the 10 go in the key press (it asked
  -- for a second Enter, or said "the price went up").
  local found
  ns.ItemSearch.Search(ns.Compat.MakeItemKey(2589), true, function(l) found = l end)
  RunUpdates()
  bidsBefore = #bids
  P.Press(linen, { name = "Linen Cloth", listings = found, listingsAt = GetTime(), limit = 5 })
  assert(#bids == bidsBefore + 1 and bids[#bids].amount == 900, "the whole stack of 10, in the key press")
  RunUpdates()
  assert(not P.IsActive(), "bought")
  -- A getAll of the scan on its way (the Sniper waits for it): the key press drops it, the item's
  -- search goes at once, and the bid goes (before, the search waited up to two minutes behind it).
  canAll = true
  ns.GetMarketDB().lastScan = nil
  local realQuery, held = QueryAuctionItems, nil
  QueryAuctionItems = function(...)
    realQuery(...)
    if not held then
      held = table.remove(pending) -- its answer has not come
    end
  end
  assert(ns.Market.StartSummary(true, true) and ns.AH.IsReadingAll() and held, "a getAll on its way")
  QueryAuctionItems = realQuery
  ns.Sniper.Start({})
  assert(ns.Sniper.GetProgress().waitingScan, "the Sniper waits for it")
  P.Press(linen, { name = "Linen Cloth", limit = 10 })
  RunUpdates()
  assert(P.StepOf(linen) == "ready", "the getAll was dropped: the item's search answered")
  bidsBefore = #bids
  P.Press(linen, { name = "Linen Cloth", limit = 10 })
  assert(#bids == bidsBefore + 1 and bids[#bids].itemID == 2589, "and the bid goes")
  RunUpdates()
  held() -- the dropped getAll's answer, late: nobody takes it
  RunUpdates()
  assert(not P.IsActive() and not ns.Market.IsSummaryRunning(), "the scan waits for the next getAll")
  ns.Sniper.Stop()
  ns.Market.CancelFullWait()
  RunUpdates()
  -- Gone: the last scan's deal (TBC, Era show them while sniffing) leaves the list too, and stays off.
  local realEvaluate = ns.Sniper.Evaluate
  ns.Sniper.Evaluate = function(row) -- every item a deal
    return { kind = "flip", itemID = row.itemID, itemKey = row.itemKey, key = "test:" .. row.itemID, price = row.minPrice,
      qty = row.totalQuantity, onSale = row.totalQuantity, baseline = row.minPrice * 2, reference = row.minPrice * 2,
      profit = row.minPrice, discount = 0.5, profits = { ah = row.minPrice } }
  end
  ns.Sniper.ForgetLastScanDeals()
  ns.Sniper.Start({})
  local function Linen()
    for _, deal in ipairs(ns.Sniper.GetAllDeals(0)) do
      if deal.itemID == 2589 then
        return deal
      end
    end
  end
  local scanDeal = Linen()
  assert(scanDeal and scanDeal.fromScan, "the last scan's linen deal shows while sniffing")
  local prices = {}
  for i, a in ipairs(market) do
    if a[1] == 2589 then
      prices[i], a[3] = a[3], a[2] * 1000 -- 10s each now: none left at its price
    end
  end
  P.Press(scanDeal, { name = "Linen Cloth" })
  RunUpdates()
  assert(not P.IsActive() and not Linen(), "gone: off the list, the last scan's too")
  assert(ns.SniperTab.frame.Status:GetText():find(string.format(ns.L["PURCHASE_GONE"], "Linen Cloth"), 1, true),
    "it says so: " .. ns.SniperTab.frame.Status:GetText())
  for i, price in pairs(prices) do
    market[i][3] = price
  end
  -- A deal seen live, picked and no longer on sale: the last scan's copy leaves the list with it (it
  -- said "taken off the list" and the row stayed, until the next whole read).
  do
    local fakeEvaluate = ns.Sniper.Evaluate
    ns.Sniper.Evaluate = function(row)
      local deal = fakeEvaluate(row)
      deal.key = string.format("%d:0:0", row.itemID)
      return deal
    end
    ns.Sniper.ForgetLastScanDeals()
    local function Ore()
      for _, deal in ipairs(ns.Sniper.GetAllDeals(0)) do
        if deal.itemID == 2770 then
          return deal
        end
      end
    end
    assert(Ore() and Ore().fromScan, "the last scan's ore deal shows while sniffing")
    local rows = { { itemKey = ns.Compat.MakeItemKey(2770), minPrice = Ore().price, totalQuantity = 5 } }
    ns.Events.Fire("WholeReadRows", rows)
    local live = Ore()
    assert(live and not live.fromScan, "the live deal takes its place")
    local realSearch = ns.ItemSearch.Search
    ns.ItemSearch.Search = function(_, _, done) done({}) end
    ns.SniperTab.Select(live)
    ns.ItemSearch.Search = realSearch
    assert(not Ore(), "not on sale: off the list, the last scan's copy too")
    ns.Events.Fire("WholeReadRows", rows)
    assert(not Ore(), "and an older answer does not bring it back")
    ns.SniperTab.Select(nil)
    ns.DB.GetRecord(2770).g = nil
    ns.Sniper.Evaluate = fakeEvaluate
  end
  ns.Sniper.Stop()
  RunUpdates()
  ns.Sniper.Evaluate = realEvaluate
  ns.Sniper.ForgetLastScanDeals()
  ns.ItemSearch.Search(ns.Compat.MakeItemKey(2589), true, function() end) -- the price database: linen again
  RunUpdates()
  ns.AH.ReleaseList()
end

-- Posting: the item goes to the sell slot; the old API takes prices per stack.
local created = false
local function OnCreated() created = true end
ns.Events.OnGame("AUCTION_HOUSE_AUCTION_CREATED", OnCreated)
bags[0] = bags[0] or {}
local savedSlot = bags[0][1]
bags[0][1] = { itemID = 2589, stackCount = 20 }
local needsConfirm = ns.AH.PostCommodity({ bag = 0, slot = 1 }, 2, 5, 120)
RunPending()
assert(not needsConfirm and #posts == 1, "posted")
assert(posts[1][1] == 600 and posts[1][2] == 600 and posts[1][3] == 2 and posts[1][4] == 5 and posts[1][5] == 1,
  "one stack of 5 at 600")
assert(created, "the chat line 'Auction created.' counts as created")
assert(SELL_CLICK and SELL_CLICK.mouse == "LeftButton", "the sell slot is clicked as the game's own button does")
ns.Events.OffGame("AUCTION_HOUSE_AUCTION_CREATED", OnCreated)
-- Stacks: 3 stacks of 5 in one post.
assert(not ns.AH.PostCommodity({ bag = 0, slot = 1 }, 2, 5, 120, 3), "posted in stacks")
RunPending()
assert(posts[2][4] == 5 and posts[2][5] == 3 and posts[2][1] == 600, "3 stacks of 5, priced per stack")
-- The Sell tab's post: a stack size and how many stacks (never more than the game stacks).
local savedMaxStack = ns.AH.MaxStack
ns.AH.MaxStack = function() return 20 end
bags[0][1] = { itemID = 2589, stackCount = 45 }
local cloth = { itemID = 2589, name = "Linen Cloth", isCommodity = true, count = 45,
  locations = { { bag = 0, slot = 1, count = 45 } } }
assert(ns.Post.HasStacks(cloth) and ns.Post.MaxQuantity(cloth) == 20 and ns.Post.MaxStacks(cloth, 20) == 2
  and ns.Post.MaxStacks(cloth, 10) == 4, "stacks of 20 at most, as many as you have")
local postedJob
local function OnPosted(job) postedJob = job end
ns.Events.On("Posted", OnPosted)
assert(ns.Post.Do(cloth, 100, 2, 10, 4), "4 stacks of 10")
RunPending()
local last = posts[#posts]
assert(last[4] == 10 and last[5] == 4 and last[1] == 1000, "the game gets 4 stacks of 10 at 10s each")
assert(postedJob and postedJob.quantity == 40, "the ledger counts 40 units: " .. tostring(postedJob and postedJob.quantity))
postedJob = nil
assert(ns.Post.Do(cloth, 100, 2, 45), "a total becomes whole stacks")
RunPending()
last = posts[#posts]
assert(last[4] == 20 and last[5] == 2 and postedJob and postedJob.quantity == 40, "45 = 2 stacks of 20")
-- The sell slot takes nothing: the reason, not just "did not work"; the item goes back to the bags.
SELL_SLOT_BROKEN = true
local ok, why = ns.Post.Do(cloth, 100, 2, 10, 1)
SELL_SLOT_BROKEN = nil
assert(not ok and why == ns.L["POST_FAILED_SLOT"] and not sellSlot, "why it failed: " .. tostring(why))
-- As the old auction house wants it (30/10/2026): the post goes out already confirmed (its answer is
-- not trusted), the slot is emptied first, and no query goes out until the game answers.
assert(posts[#posts][6] == true, "PostAuction goes out confirmed")
sellSlot = 2592 -- another item left in the slot
assert(not ns.AH.PostCommodity({ bag = 0, slot = 1 }, 2, 5, 120), "no confirmation asked")
assert(posts[#posts] and sellSlot == false, "the other item went back, ours was posted")
assert(ns.AH.IsBusy(), "a post waits for its answer: no query meanwhile")
RunPending()
assert(not ns.AH.IsBusy(), "'Auction created.' ends the wait")
ns.Events.Off("Posted", OnPosted)
ns.AH.MaxStack = savedMaxStack
bags[0][1] = savedSlot

-- Your auctions, per unit; cancelling one.
owner = { { 2589, 20, 2400, playerName } }
local mine
ns.Owned.Query(function(l) mine = l end)
RunPending()
assert(mine and #mine == 1 and mine[1].unitPrice == 120 and mine[1].quantity == 20, "yours: 20 at 120c each")
local cancelled
local function OnCancel(_, id) cancelled = id end
ns.Events.OnGame("AUCTION_CANCELED", OnCancel)
ns.AH.CancelAuction(mine[1].auctionID)
RunPending()
assert(cancelled == mine[1].auctionID and #owner == 0, "cancelled")
-- Two auctions: the same ones keep their IDs from read to read, and the second is found again
-- after the first cancel moved the list up. A cancel with a bid costs part of the bid.
owner = { { 2589, 20, 2400, playerName }, { 2592, 20, 6000, playerName } }
local first, again
ns.Owned.Query(function(l) first = l end)
RunPending()
ns.Owned.Query(function(l) again = l end)
RunPending()
assert(first[2].auctionID == again[2].auctionID, "the same auction, the same ID")
ns.AH.CancelAuction(again[1].auctionID)
RunPending()
assert(#owner == 1 and owner[1][1] == 2592, "the first one went")
cancelled = nil
ns.AH.CancelAuction(again[2].auctionID) -- it was 2nd, it is 1st now
RunPending()
assert(cancelled == again[2].auctionID and #owner == 0, "found again where it is now, and cancelled")
assert(ns.AH.GetCancelCost(again[2].auctionID) == 0, "no bid, no cost")
ns.Events.OffGame("AUCTION_CANCELED", OnCancel)

-- The full copy (Ending bids) uses getAll too: "not now" when the game says no.
local replicated = false
local function OnReplicate() replicated = true end
ns.Events.OnGame("REPLICATE_ITEM_LIST_UPDATE", OnReplicate)
ns.AH.ReplicateItems()
RunPending()
assert(not replicated, "getAll used a minute ago: no copy")
canAll = true
ns.AH.ReplicateItems()
RunPending()
assert(replicated and ns.AH.GetNumReplicateItems() == #market and select(17, ns.AH.GetReplicateItemInfo(0)) == 2589,
  "the copy, from index 0")
ns.Events.OffGame("REPLICATE_ITEM_LIST_UPDATE", OnReplicate)

ns.Throttle.Clear()
for _, n in ipairs(names) do
  _G[n] = saved[n]
end
ns.AH, ns.ahOpen = saved.AH, saved.ahOpen
end)()

step("Sell: nothing picked on opening, a click switches, and a post says so")
;(function()
local L = ns.L
local savedOpen, savedBags = ns.ahOpen, bags[0]
ns.ahOpen = true
ns.Tabs.Show("sell")
RunPending()
-- Fixed values (other steps moved the prices): the order is by value.
local savedValue = ns.Bags.Value
local VALUES = { [2589] = 120, [2770] = 50, [7000] = 500, [8000] = 50 }
ns.Bags.Value = function(entry) return entry.count * (VALUES[entry.itemID] or 1) end
local savedShelf, savedReturning = {}, ns.Recycle.IsReturning
ns.Recycle.IsReturning = function() return false end
for id in pairs(VALUES) do
  savedShelf[id] = ns.Shelves.Get(id) or false
  ns.Shelves.Set(id, nil)
end
bags[0] = {
  [1] = { itemID = 2589, stackCount = 100 },
  [2] = { itemID = 2770, stackCount = 10 },
  [3] = { itemID = 7000, stackCount = 1 },
  [4] = { itemID = 8000, stackCount = 3 },
}
FireGameEvent("BAG_UPDATE_DELAYED")
RunPending()
local sf, dd = ns.SellTab.frame, ns.SellTab.frame.Details
local function Cell(index)
  local row = sf.Grid.rows[1]
  return row.cells[index]
end
-- Left and back: nothing picked, the card says what to do, Enter posts nothing.
sf:Hide()
sf:Show()
RunPending()
assert(sf:IsVisible(), "Sell is on the screen")
assert(not dd:IsShown() and sf.Empty:IsShown() and sf.Empty.Title:GetText() == L["SELL_PICK_TITLE"], "nothing picked")
for _, cell in ipairs(sf.Grid.rows[1].cells) do
  assert(not cell.Selected:IsShown(), "no icon is marked")
end
local postsBefore = #calls.post
sf:Fire("OnKeyDown", "ENTER")
RunPending()
assert(#calls.post == postsBefore, "nothing picked: Enter posts nothing")
-- A scan or a bag change picks nothing on its own.
FireGameEvent("BAG_UPDATE_DELAYED")
ns.Events.Fire("ScanFinished")
RunPending()
assert(not dd:IsShown(), "still nothing picked")
-- A click picks; another click switches; the bags changing does not take you back.
local order = ns.Bags.SortedForSelling(false)
assert(order[1].itemID == 2589, "the big pile first, got " .. order[1].name)
Cell(1):Fire("OnClick", "LeftButton")
RunPending()
assert(dd:IsShown() and dd.Name:GetText() == order[1].name and not sf.Empty:IsShown(), "the click picks")
Cell(3):Fire("OnClick", "LeftButton")
RunPending()
assert(dd.Name:GetText() == order[3].name and Cell(3).Selected:IsShown() and not Cell(1).Selected:IsShown(),
  "another click switches")
FireGameEvent("BAG_UPDATE_DELAYED")
RunPending()
assert(dd.Name:GetText() == order[3].name, "and stays")
-- An answer that comes after the bags were read again still counts (it stayed on "searching").
Cell(1):Fire("OnClick", "LeftButton")
FireGameEvent("BAG_UPDATE_DELAYED")
RunPending()
assert(dd.Intel.Note:GetText() == L["SELL_SOURCE_LIVE"] and dd.Status:GetText() == "", "the search answered")

-- The whole pile goes out: while its stacks go, its value falls and it slides down the list. The
-- next item is the one that followed it when you clicked, not the one at its last place.
local nextName = order[2].name
dd.Price:SetCopper(500)
dd.Price.boxes[3]:Fire("OnTextChanged", true)
ns.SellTab.DoPost()
assert(not sf.Posted:IsShown(), "no word yet: it is still going out")
bags[0][1] = { itemID = 2589, stackCount = 1 }
FireGameEvent("BAG_UPDATE_DELAYED")
assert(ns.Bags.SortedForSelling(false)[1].itemID ~= 2589, "the rest of the pile slid down")
assert(dd.Name:GetText() == "Linen Cloth", "still the same item while it goes out")
RunPending()
local words = string.format(L["POSTED_X"], "Linen Cloth", 100)
assert(sf.Posted:IsShown() and sf.Posted.Text:GetText() == words, "it says so: " .. tostring(sf.Posted.Text:GetText()))
bags[0][1] = nil
FireGameEvent("BAG_UPDATE_DELAYED")
RunPending()
assert(dd.Name:GetText() == nextName, "the next item: " .. dd.Name:GetText() .. ", expected " .. nextName)
-- The next item's search does not write over it, and its own status line is clean.
assert(sf.Posted:IsShown() and sf.Posted.Text:GetText() == words and dd.Status:GetText() == "", "the words stay")
-- In the Goblin Gossip too.
local entries, gossip = ns.Activity.Entries(), nil
for i = #entries, 1, -1 do
  if entries[i].kind == "posted" and entries[i].item == "Linen Cloth" then
    gossip = entries[i]
    break
  end
end
assert(gossip, "the post is in the Goblin Gossip")
-- It leaves after a few seconds.
FireTimers()
RunPending()
assert(not sf.Posted:IsShown(), "gone after its seconds")

-- A click on another item while the post goes out wins: no jump when it arrives.
local fang, sword
for i, e in ipairs(ns.Bags.SortedForSelling(false)) do
  if e.itemID == 8000 then fang = i end
  if e.itemID == 7000 then sword = i end
end
ns.SellTab.Select(fang)
RunPending()
dd.Price:SetCopper(5000)
dd.Price.boxes[3]:Fire("OnTextChanged", true)
ns.SellTab.DoPost()
ns.SellTab.Select(sword)
RunPending()
FireGameEvent("BAG_UPDATE_DELAYED")
RunPending()
assert(dd.Name:GetText() == "Shiny Sword", "the item you clicked stays: " .. dd.Name:GetText())
assert(sf.Posted:IsShown(), "and the post is still said")
-- Some of the pile left: the same item stays picked, read again.
bags[0][1] = { itemID = 2589, stackCount = 30 }
FireGameEvent("BAG_UPDATE_DELAYED")
RunPending()
assert(ns.SellTab.SelectItem(2589), "the cloth is back")
RunPending()
dd.Quantity:SetText("10")
dd.Price:SetCopper(500)
dd.Price.boxes[3]:Fire("OnTextChanged", true)
ns.SellTab.DoPost()
bags[0][1].stackCount = 20
RunPending()
FireGameEvent("BAG_UPDATE_DELAYED")
RunPending()
assert(dd.Name:GetText() == "Linen Cloth" and dd.Quantity:GetText() == "20", "the rest, read again: " .. dd.Quantity:GetText())
-- A view on top takes the words away.
assert(sf.Posted:IsShown(), "said")
ns.SellTab.ToggleRecycle()
assert(not sf.Posted:IsShown(), "not over the Recycle view")
ns.SellTab.ToggleRecycle()

-- The deposit: the game's number when it tells it; if not, worked out (no "~": a clean read); no vendor price, in words.
do
  local cloth = { itemID = 2589, name = "Linen Cloth", isCommodity = true, count = 10,
    locations = { { bag = 0, slot = 1, count = 10 } } }
  local told = ns.Post.Deposits(cloth, 100)
  assert(told[1] == 200 and not told.estimated and not ns.Post.DepositsText(told, 1):find("~", 1, true), "the game's number")
  local savedApi, savedVendor = ns.AH.CalculateCommodityDeposit, ns.Compat.GetVendorPrice
  ns.AH.CalculateCommodityDeposit = function() return nil end
  ns.Compat.GetVendorPrice = function() return 100 end
  local worked = ns.Post.Deposits(cloth, 100)
  assert(worked[1] == 500 and worked[2] == 2000 and worked[3] == 6000 and worked.estimated, "2h 5%, 8h 20%, 24h 60%")
  assert(not ns.Post.DepositsText(worked, 1):find("~", 1, true), "worked out, shown clean")
  worked = ns.Post.Deposits(cloth, 10)
  assert(worked[1] == 100 and worked[2] == 200, "under 1s: 1s (WoW: Forever)")
  ns.Compat.GetVendorPrice = function() return nil end
  -- No vendor price: the least deposit is still known (1s an auction).
  local least = ns.Post.Deposits(cloth, 10)
  assert(least[1] == 100 and least[3] == 100 and least.estimated, "no vendor price: at least 1s")
  assert(not ns.Post.DepositsText(least, 1):find("~", 1, true), "shown clean")
  ns.AH.CalculateCommodityDeposit, ns.Compat.GetVendorPrice = savedApi, savedVendor
end
ns.Throttle.Clear()
ns.Bags.Value, ns.Recycle.IsReturning = savedValue, savedReturning
for id, shelf in pairs(savedShelf) do
  ns.Shelves.Set(id, shelf or nil)
end
bags[0] = savedBags
FireGameEvent("BAG_UPDATE_DELAYED")
RunPending()
ns.ahOpen = savedOpen
end)()

step("Charts: 24 hours by the hour, few points are dots, one odd sale never sets the scale")
;(function()
local L, F, PC = ns.L, ns.Util.FormatMoney, ns.PriceChart
local savedEvents, savedRows = ns.DB.GetSoldEvents, ns.DB.GetHistoryRows
local savedDays, savedStyle = AUCTIONDETONATOR_CONFIG.chartDays, AUCTIONDETONATOR_CONFIG.chartStyle
local now = time()
local events = {}
ns.DB.GetSoldEvents = function() return events end
local chart = PC.Create(UIParent, 300, 170)
ns.Config.Set("chartDays", 1)
ns.Config.Set("chartStyle", "classic")
local function Lines()
  return chart.pools.line and chart.pools.line.used or 0
end
local function InPlot()
  for _, point in ipairs(chart.hitPoints) do
    assert(point.y >= 18 and point.y <= chart:GetHeight() - 26, "on the plot: " .. point.y)
    assert(point.x >= 62 and point.x <= chart:GetWidth() - 8, "on the plot: " .. point.x)
  end
end
-- The owner's print (Runecloth): several sales in one scan at 5s 86c and one at 11s 25c.
events = {
  { t = now - 3000, price = 586, qty = 20 }, { t = now - 3000, price = 1125, qty = 1 },
  { t = now - 3000, price = 586, qty = 10 }, { t = now - 100, price = 590, qty = 5 },
  { t = now - 4000, price = 700, qty = 2 },
}
local pts = PC.Points(14047, 1)
assert(#pts == 2, "one point per hour, got " .. #pts)
assert(pts[1].mid == 700 and pts[2].low == 586 and pts[2].high == 1125 and pts[2].qty == 36, "the hour: lowest, highest, units")
assert(pts[2].mid == math.floor((586 * 30 + 1125 + 590 * 5) / 36 + 0.5), "its average counts every unit")
assert(pts[1].share < pts[2].share and pts[2].share < 1, "oldest first, inside the 24 hours")
chart:SetItem(14047)
assert(#chart.hitPoints == 2 and Lines() == 0, "few points: dots, no crooked line")
assert(chart.Note:GetText():find(string.format(L["CHART_FEW_24H"], 2), 1, true), "and says so: " .. chart.Note:GetText())
assert(chart.Note:GetText():find(string.format(L["CHART_OFF_SCALE"], F(1125)), 1, true), "the odd sale is named")
assert(chart.high == 700 and chart.low == 586, "the scale is the real sales: " .. chart.high)
InPlot()
-- Candle: the same hours; the wick stays on the plot.
PC.SetStyle("candle")
chart:SetItem(14047)
assert(#chart.hitPoints == 2 and Lines() == 0, "candle: blocks")
InPlot()
PC.SetStyle("classic")
-- Six hours in a row and one sale at 100 times the price: it sits on the edge, joined to nothing,
-- out of the average; the rest keep their shape.
events = {}
for ago = 6, 2, -1 do
  events[#events + 1] = { t = now - ago * 3600 - 60, price = 500 + ago * 10, qty = 10 }
end
events[#events + 1] = { t = now - 1 * 3600 - 60, price = 50000, qty = 1 }
chart:SetItem(14047)
assert(#chart.hitPoints == 6 and Lines() == 4, "five joined hours, the odd one alone: " .. Lines())
assert(chart.high == 560 and chart.low == 520 and chart.middle == 540, "scale and average without it: " .. chart.high)
assert(chart.Note:GetText():find(F(50000), 1, true), "named in the note")
assert(chart.hitPoints[1].y > 40, "the rest is not flattened against the bottom")
InPlot()
PC.SetStyle("candle")
chart:SetItem(14047)
InPlot()
PC.SetStyle("classic")
-- A line never crosses hours with no sales.
events = {}
for _, ago in ipairs({ 20, 19, 18, 2 }) do
  events[#events + 1] = { t = now - ago * 3600 - 60, price = 500, qty = 5 }
end
chart:SetItem(14047)
assert(#chart.hitPoints == 4 and Lines() == 2, "no line over the gap: " .. Lines())
-- A market that really moved is no odd sale: half the units at each price keep the whole range.
local both = { { mid = 100, low = 100, high = 100, qty = 10 }, { mid = 1000, low = 1000, high = 1000, qty = 10 } }
local scale = PC.Scale(both)
assert(scale.low == 100 and scale.high == 1000 and not both[1].far and not both[2].far and not scale.offHigh, "it moved")
-- A wide day inside the range stays: only the far end leaves the scale.
scale = PC.Scale({ { mid = 100, low = 80, high = 140, qty = 5 }, { mid = 110, low = 100, high = 900, qty = 5 } })
assert(scale.low == 80 and scale.high == 140 and scale.offHigh == 900 and not scale.offLow, "the far end only")
-- One sale: a dot.
events = { { t = now - 60, price = 500, qty = 1 } }
chart:SetItem(14047)
assert(#chart.hitPoints == 1 and Lines() == 0 and chart.Note:GetText():find(string.format(L["CHART_FEW_24H"], 1), 1, true), "one dot")
InPlot()
-- The tooltip of an hour: no error, with its average.
do
  local realCursor = GetCursorPosition
  GetCursorPosition = function() return 150, 60 end
  chart.GetLeft, chart.GetBottom, chart.GetEffectiveScale = function() return 0 end, function() return 0 end,
    function() return 1 end
  assert(chart.hitPoints[1].row.avg == 500, "an hour has its average")
  chart.Hover:Fire("OnEnter")
  chart.Hover:Fire("OnLeave")
  GetCursorPosition = realCursor
end
-- Days too: two days in thirty are two dots, with the words; next to each other they are joined
-- only with enough of them.
ns.Config.Set("chartDays", 30)
ns.DB.GetHistoryRows = function()
  local rows = {}
  for i = 1, 30 do
    rows[i] = (i >= 29) and { day = i, low = 100, high = 120, avg = 110, qty = 3 } or false
  end
  return rows
end
chart:SetItem(14047)
assert(#chart.hitPoints == 2 and Lines() == 0, "two dots")
assert(chart.Note:GetText() == string.format(L["CHART_FEW_DAYS"], 2, 30), "the words: " .. chart.Note:GetText())
-- Enough sales: no note, and the plot has all its height.
ns.Config.Set("chartDays", 7)
ns.DB.GetHistoryRows = function()
  local rows = {}
  for i = 1, 7 do
    rows[i] = { day = i, low = 100 + i, high = 120 + i, avg = 110 + i, qty = 3 }
  end
  return rows
end
chart:SetItem(14047)
assert(#chart.hitPoints == 7 and Lines() == 6 and chart.Note:GetText() == "", "a full week: joined, no note")
-- A narrow chart keeps the first and last day on their own row, over the legend; a wide one beside it.
assert(chart.FirstDay:IsShown() and chart.LastDay:IsShown() and chart.padBottom == 30, "narrow: both ends of the axis")
assert(select(5, chart.FirstDay:GetPoint(1)) == 17, "on their own row")
chart:SetWidth(900)
PC.Draw(chart)
assert(chart.padBottom == 18 and select(5, chart.FirstDay:GetPoint(1)) == 3, "wide: next to the legend")
InPlot()
-- Prices with gold, silver and copper: the price column grows, the plot starts after it, and the
-- highest, the lowest and the average stay inside the chart (26/11/2026).
chart:SetWidth(300)
ns.DB.GetHistoryRows = function()
  local rows = {}
  for i = 1, 7 do
    rows[i] = { day = i, low = 478888 + i * 10101, high = 2508888 + i * 10101, avg = 1288888 + i * 10101, qty = 3 }
  end
  return rows
end
chart:SetItem(14047)
assert(#chart.hitPoints == 7 and chart.padLeft > 62, "a wider price column: " .. tostring(chart.padLeft))
for _, label in ipairs({ chart.MaxLabel, chart.MinLabel, chart.MidLabel }) do
  if (label:GetText() or "") ~= "" then
    local point, _, _, x = label:GetPoint(1)
    assert(point == "RIGHT" and x - label:GetStringWidth() >= 0, "the price column stays inside the chart: " .. label:GetText())
  end
end
assert(chart.MaxLabel:GetText() ~= "" or chart.MinLabel:GetText() ~= "", "the column has its prices")
for _, point in ipairs(chart.hitPoints) do
  assert(point.x >= chart.padLeft and point.x <= chart:GetWidth() - 8, "on the plot, after the price column: " .. point.x)
end
assert(select(4, chart.FirstDay:GetPoint(1)) == chart.padLeft and select(4, chart.Note:GetPoint(1)) == chart.padLeft,
  "the first day and the note start with the plot")
ns.DB.GetSoldEvents, ns.DB.GetHistoryRows = savedEvents, savedRows
ns.Config.Set("chartDays", savedDays)
ns.Config.Set("chartStyle", savedStyle)
chart:Hide()
end)()

step("The settings page: long texts wrap inside their column, and the page scrolls only if it does not fit")
;(function()
local panel = settingsCategory.panel
local content = panel.Content
assert(panel.Scroll and content and panel.ScrollBar, "the page lives in a scroll frame")
panel:GetScript("OnShow")(panel) -- the mock has no positions: only the lines are measured
local row = panel.CommunityShare:GetParent()
local label = panel.CommunityShare.Label
assert(label:GetWidth() < row:GetWidth(), "the text stays inside its line")
assert(row:GetHeight() >= 22, "a line is never too short for its box")
label:SetWidth(40)
panel.Fit()
assert(row:GetHeight() > 24, "a text that wraps makes its line taller")
label:SetWidth(row:GetWidth() - 28)
local savedTop, savedBottom = methods.GetTop, methods.GetBottom
methods.GetTop, methods.GetBottom = function() return 1000 end, function() return 300 end
panel.Scroll:SetHeight(500)
panel.Fit()
assert(content:GetHeight() == 708, "the page is as tall as what is on it")
assert(select(2, panel.ScrollBar:GetMinMaxValues()) == 208 and panel.ScrollBar:IsShown(), "too tall: the bar shows")
panel.Scroll:SetHeight(800)
panel.Fit()
assert(select(2, panel.ScrollBar:GetMinMaxValues()) == 0 and not panel.ScrollBar:IsShown(), "it fits: no bar")
methods.GetTop, methods.GetBottom = savedTop, savedBottom
end)()

step("Feature Toggle: the sub-page, each feature off, and the auction house screens")
;(function()
local F = ns.Features
assert(settingsSubcategory and settingsSubcategory.parent == settingsCategory
  and settingsSubcategory.name == L["FEAT_TITLE"], "the Feature Toggle sub-page under ours")
local page = settingsSubcategory.panel
page:GetScript("OnShow")(page)
for _, feature in ipairs(F.LIST) do
  assert(page["Check_" .. feature.id], "a box for " .. feature.id)
  assert(L[feature.label] and L[F.TipKey(feature.id)], "a name and a tip for " .. feature.id)
  assert(feature.key or F.IsOn(feature.id), "on by default: " .. feature.id) -- (an old option keeps its choice)
end
assert(not page.NoScreens:IsShown() and not page.Reload:IsShown(), "nothing to warn yet")
SlashCmdList["AUCTIONDETONATOR"]("features")
assert(settingsOpened == 100, "/adeto features opens the sub-page")
assert(Settings.addOnCategoryForTests == settingsCategory, "our page is in the AddOns tab")
do
  -- An error in the Feature Toggle page never keeps our page out of the AddOns tab (10/11/2026:
  -- Options opened on the game's pages, with no AddOns tab).
  local realBuild, realCategory, realSub = ns.FeatureToggle.Build, settingsCategory, settingsSubcategory
  local errorsBefore = #ns.errors
  ns.FeatureToggle.Build = function() error("test: the Feature Toggle page breaks") end
  ns.Options.SetCategoriesForTests(nil, nil)
  Settings.addOnCategoryForTests, settingsSubcategory = nil, nil
  ns.Options.Register()
  assert(Settings.addOnCategoryForTests and Settings.addOnCategoryForTests == settingsCategory, "the page still reaches the AddOns tab")
  assert(settingsSubcategory == nil and #ns.errors == errorsBefore + 1, "the error shows in /adeto errors")
  settingsOpened = nil
  ns.Options.Open()
  assert(settingsOpened == 99, "the settings open on our page")
  ns.Options.OpenFeatures() -- no sub-page: the small window of ours
  -- Back as it was.
  ns.FeatureToggle.Build = realBuild
  local window = _G.AuctionDetonatorFeatureToggle
  if window and window.Hide then window:Hide() end
  ns.Options.SetCategoriesForTests(realCategory, realSub)
  settingsCategory, settingsSubcategory = realCategory, realSub
  table.remove(ns.errors) -- the test's own error
end

-- The old options are the same: a choice made before stays.
F.Set("inbox", false)
assert(AUCTIONDETONATOR_CONFIG.showInbox == false, "the inbox box is the old option")
F.Set("inbox", true)

-- Mail: off means nothing of ours at the mailbox (another mail addon does the job).
ns.InboxWindow.Close()
ns.MailPanel.Close()
ns.Config.Set("mailUI", true)
page.Check_mail:SetChecked(false)
page.Check_mail:GetScript("OnClick")(page.Check_mail)
assert(not F.IsOn("mail") and not F.IsOn("goblinMail") and not F.IsOn("inbox") and not ns.MailWindow.IsOurs(),
  "the mail and everything under it")
assert(F.Get("goblinMail") and AUCTIONDETONATOR_CONFIG.mailUI, "the boxes under it keep their own choice")
assert(not page.Check_goblinMail:IsEnabled() and not page.Check_inbox:IsEnabled(), "the boxes under it go grey")
ns.InboxWindow.Show()
ns.MailPanel.Show()
local inboxFrame, panelFrame = ns.InboxWindow.GetFrame(), ns.MailPanel.GetFrame()
assert(not (inboxFrame and inboxFrame:IsShown()) and not (panelFrame and panelFrame:IsShown()), "no mail window of ours")
F.Set("mail", true)
assert(page.Check_goblinMail:IsEnabled() and ns.MailWindow.IsOurs(), "back on")
F.Set("goblinMail", false)
ns.MailWindow.ShowView("goblin")
local mailFrame = ns.MailWindow.GetFrame()
if mailFrame then
  assert(not mailFrame.Goblin:IsShown() and not mailFrame.Views.segments[3]:IsShown(), "no Goblin Mail tab")
  assert(not mailFrame.Send.SendAll:IsShown(), "and no shortcut to it")
end
F.Set("goblinMail", true)
ns.MailWindow.ShowView("inbox")

-- The panels next to a vendor and a profession window.
F.Set("vendorPanel", false)
FireGameEvent("MERCHANT_SHOW")
local vendorFrame = ns.VendorPanel.GetFrame()
assert(not (vendorFrame and vendorFrame:IsShown()), "no Goblin Vendor")
F.Set("vendorPanel", true)
FireGameEvent("MERCHANT_CLOSED")
F.Set("craftPanel", false)
FireGameEvent("TRADE_SKILL_SHOW")
local craftFrame = ns.CraftPanel.GetFrame()
assert(not (craftFrame and craftFrame:IsShown()), "no craft panel")
F.Set("craftPanel", true)

-- One window, two tabs (the level route, the Workshop): a tab turned off is not there.
do
  F.Set("craftPanel", false)
  ns.WorkshopWindow.Show()
  local uni = ns.CraftPanel.GetFrame()
  assert(uni:IsShown() and ns.CraftPanel.Tab() == "workshop" and not uni.Tabs:IsShown(), "the Workshop alone: no tab strip")
  assert(not ns.CraftPanel.SetTab("route") and ns.CraftPanel.Tab() == "workshop", "the route is off: no such tab")
  F.Set("craftPanel", true)
  assert(uni:IsShown() and uni.Tabs:IsShown(), "turned on again: the tabs are back")
  F.Set("workshop", false)
  assert(not ns.WorkshopWindow.IsOpen() and not (ns.Workshop.GetButton() and ns.Workshop.GetButton():IsShown()),
    "the Workshop turned off: its tab and its button go")
  assert(not uni.Tabs:IsShown() or not uni:IsShown(), "and no tab strip for one tab")
  uni:Hide()
  F.Set("workshop", true)
end

-- The Workshop and the Vault: the chat says where to turn them on, the menu leaves them out.
F.Set("workshop", false)
ns.WorkshopWindow.Show()
local workFrame = ns.WorkshopWindow.GetFrame()
assert(not (workFrame and workFrame:IsShown()), "no Workshop")
assert(ChatHas(string.format(L["FEAT_OFF"], L["WORK_MENU"])), "the chat says it is off")
F.Set("vault", false)
assert(not vault:IsShown(), "the open Vault closes")
ns.Vault.Toggle()
assert(not vault:IsShown(), "no Vault")
local mb2 = ns.Chrome.GetMinimapButton()
do
  local realShift = IsShiftKeyDown
  IsShiftKeyDown = function() return true end -- Shift + right click: the menu (a right click: the Gold Farm Tracker)
  mb2:Fire("OnClick", "RightButton")
  IsShiftKeyDown = realShift
end
local shownButtons = 0
for _, button in ipairs(mb2.popup.buttons) do
  shownButtons = shownButtons + (button:IsShown() and 1 or 0)
end
assert(shownButtons == 6, "the menu without the Vault and the Workshop")
settingsOpened = nil
mb2:Fire("OnClick", "LeftButton")
assert(settingsOpened == 99 and not vault:IsShown(), "a left click opens the settings")
F.Set("workshop", true)
F.Set("vault", true)

-- A screen of the auction house: a command says it is off, and the button for the /reload shows.
F.Set("sell", false)
SlashCmdList["AUCTIONDETONATOR"]("sell")
assert(ChatHas(string.format(L["FEAT_OFF"], L["TAB_SELL"])), "/adeto sell: off")
page.Refresh()
assert(page.Reload:IsShown(), "a screen changes after a /reload: the button shows")

-- The screens are read when the auction house is built: a fresh copy of UI/Tabs.lua shows it.
local function Stub()
  local m = {}
  function m.Create(parent) m.frame = CreateFrame("Frame", nil, parent) end
  return m
end
local function FreshTabs()
  local copy = setmetatable({
    Events = { On = function() end, OnGame = function() end },
    SellTab = Stub(), BuyHub = Stub(), AuctionsTab = Stub(), AlertsTab = Stub(), ProfessionsTab = Stub(),
    OpportunitiesTab = Stub(), HourFlipTab = Stub(),
  }, { __index = ns })
  assert(loadfile(root .. "/UI/Tabs.lua"))(addonName, copy)
  copy.Tabs.Integrate()
  return copy
end
F.Set("alerts", false)
local copy = FreshTabs()
local ids = {}
for _, screen in ipairs(copy.Tabs.SCREENS) do
  ids[#ids + 1] = screen.id
end
assert(table.concat(ids, ",") == "buy,auctions,professions,opps,hourflip", "only the screens that are on: " .. table.concat(ids, ","))
assert(copy.SellTab.frame == nil and copy.AlertsTab.frame == nil and copy.BuyHub.frame, "a screen off is never built")
copy.Tabs.Show("sell") -- the first screen instead, no error
for _, id in ipairs(F.SCREENS) do
  F.Set(id, false)
end
page.Refresh()
assert(F.ScreensOn() == 0 and page.NoScreens:IsShown(), "no screen: the page says the game's window stays")
copy = FreshTabs()
assert(copy.Tabs.GetMode() == "none" and #copy.Tabs.SCREENS == 0, "nothing of ours at the auction house")
copy.Tabs.Show("sell")
copy.Tabs.UseOurUI(true)

-- Turn everything on.
page.AllOn:Click()
for _, feature in ipairs(F.LIST) do
  assert(F.IsOn(feature.id) or feature.spends, "on again: " .. feature.id)
  assert(not (feature.spends and F.Get(feature.id)), "never what spends gold by itself: " .. feature.id)
end
page.Refresh()
assert(not page.NoScreens:IsShown(), "the warning goes")

-- A game without sub-pages: the same page in a small window of ours.
local window = ns.FeatureToggle.ShowWindow()
assert(window:IsShown() and page:GetParent() == window, "plan B: our window")
window:Hide()
end)()

step("Gamepad UI (WoW: Forever), before a controller button reached us: the game's windows stay in sight")
do
  -- The game says which interface is on.
  local savedStyles, savedTypes = C_InputInterfaceStyle, Enum.InputDeviceInterfaceType
  Enum.InputDeviceInterfaceType = { Mkb = 0, Gamepad = 1 }
  C_InputInterfaceStyle = { GetCurrentStyle = function() return 1 end }
  assert(ns.Compat.IsGamepadUI(), "the Gamepad UI is seen")
  C_InputInterfaceStyle = { GetCurrentStyle = function() return 0 end }
  assert(not ns.Compat.IsGamepadUI(), "keyboard and mouse")
  C_InputInterfaceStyle, Enum.InputDeviceInterfaceType = savedStyles, savedTypes
  assert(not ns.Compat.IsGamepadUI(), "no such API (TBC, Classic Era): never")

  ns.Compat.gamepadUIForTests = true
  local said = {}
  local realPrint = ns.Print
  ns.Print = function(text) said[#said + 1] = text end
  AUCTIONDETONATOR_CONFIG.mailUI = true
  assert(not ns.MailWindow.IsOurs(), "the mail is the game's window")
  FireGameEvent("MAIL_SHOW")
  MailFrame:Show()
  RunPending()
  local mw = ns.MailWindow.GetFrame()
  assert(MailFrame:GetAlpha() ~= 0 and not (mw and mw:IsShown()), "the game's mailbox stays in sight")
  assert(not (ns.MailWindow.ourButton and ns.MailWindow.ourButton:IsShown()), "no Auction Detonator UI button")
  assert(said[1] == ns.L["GAMEPAD_GAME_WINDOWS"], "the chat says why")
  ns.MailWindow.UseOurs(true)
  assert(MailFrame:GetAlpha() ~= 0 and not (mw and mw:IsShown()), "a click never hides the game's window")
  local before = AUCTIONDETONATOR_CONFIG.ourUI
  ns.Tabs.UseOurUI(true)
  assert(AUCTIONDETONATOR_CONFIG.ourUI == before, "the auction house keeps the game's window too")
  FireGameEvent("MAIL_CLOSED")
  MailFrame:Hide()
  ns.Print = realPrint

  -- Questions: our own window, never the game's popup; the box waits for a click.
  lastPopup = nil
  local got
  ns.Dialogs.Ask("Name?", function(text) got = text end)
  local ask = ns.Dialogs.askFrame
  assert(not lastPopup and ask and ask:IsShown(), "our own question window")
  assert(ask.Box:IsShown() and not ask.Box:HasFocus(), "the box never takes the keyboard by itself")
  ask.Box:SetText("Bankalt")
  ask.Accept:Click()
  assert(got == "Bankalt" and not ask:IsShown(), "OK gives the name")
  local yes = false
  ns.Dialogs.Confirm("Sure?", function() yes = true end)
  assert(ask:IsShown() and not ask.Box:IsShown(), "a yes/no question has no box")
  ask.Cancel:Click()
  assert(not yes and not ask:IsShown(), "No: nothing happens")
  ns.Dialogs.Confirm("Sure?", function() yes = true end)
  ask.Accept:Click()
  assert(yes, "Yes")
  assert(not lastPopup, "the game's popup never showed")
  ns.Compat.gamepadUIForTests = nil
end

step("Gamepad UI: the controller drives our own windows, and nothing of ours touches a game window")
;(function() -- its own function: the main chunk is at Lua's limit of 200 locals
  local G = ns.Gamepad
  -- Where the D-pad goes: the nearest button on that side; one in the same row (or column) wins
  -- over a nearer one that is off to the side.
  local function P(x, y, w, h)
    return { x = x + w / 2, y = y + h / 2, left = x, right = x + w, bottom = y, top = y + h }
  end
  local a, b, c, d = P(0, 100, 50, 20), P(100, 100, 50, 20), P(0, 50, 50, 20), P(100, 40, 50, 20)
  local e = P(60, 130, 50, 20) -- up and to the right of a: nearer than b, but not in a's row
  local places = { a, b, c, d, e }
  assert(G.Pick(a, places, "right") == b, "right: the one in the same row, not the nearer one above")
  assert(G.Pick(a, places, "down") == c and G.Pick(b, places, "down") == d, "down: the one below")
  assert(G.Pick(c, places, "right") == d, "right: rows that overlap are the same row")
  assert(G.Pick(d, places, "up") == b and G.Pick(a, places, "up") == e, "up")
  assert(G.Pick(a, places, "left") == nil and G.Pick(c, places, "down") == nil, "nothing on that side: stay")

  ns.Compat.gamepadUIForTests = true
  G.ResetForTests()
  G.Build()
  local catcher = G.GetCatcher()
  assert(catcher and catcher:GetPropagateKeyboardInput(), "our frame reads the controller, and passes every button on")
  assert(not G.Works(), "no controller button reached us yet")

  -- A window of ours with two rows of buttons, a text box and a list that scrolls.
  local win = ns.Widgets.Window("AuctionDetonatorPadTest", "Pad")
  win._rect = { 0, 0, 400, 300 }
  local clicks = {}
  local function Button(name, x, y)
    local button = CreateFrame("Button", nil, win)
    button._rect = { x, y, 80, 20 }
    button:SetScript("OnClick", function(_, mouseButton) clicks[#clicks + 1] = name .. ":" .. tostring(mouseButton) end)
    button:SetScript("OnEnter", function() clicks[#clicks + 1] = name .. ":enter" end)
    return button
  end
  local one, two, three = Button("one", 10, 200), Button("two", 110, 200), Button("three", 10, 150)
  local off = Button("off", 210, 200)
  off:SetEnabled(false)
  local box = CreateFrame("EditBox", nil, win)
  box._rect = { 110, 150, 80, 20 }
  local list = CreateFrame("ScrollFrame", nil, win)
  list._rect = { 10, 10, 200, 100 }
  local wheel = {}
  list:SetScript("OnMouseWheel", function(_, delta) wheel[#wheel + 1] = delta end)
  local row, below = CreateFrame("Button", nil, list), CreateFrame("Button", nil, list)
  row._rect, below._rect = { 10, 80, 200, 20 }, { 10, -40, 200, 20 } -- the second one is scrolled out of sight
  local seenPlaces = {}
  for _, item in ipairs(G.Collect(win)) do seenPlaces[item.frame] = true end
  assert(seenPlaces[one] and seenPlaces[box] and seenPlaces[row], "buttons, text boxes and the rows in sight")
  assert(not seenPlaces[off] and not seenPlaces[below], "never a button that is off, or a row scrolled out of sight")

  win:Show()
  assert(G.Owner() == win and G.Focus() == one, "a window of ours takes the controller: the top left button first")
  clicks = {}
  assert(G.Press("PADDRIGHT") and G.Focus() == two and G.Works(), "D-pad right")
  assert(not catcher:GetPropagateKeyboardInput(), "a button we used stops here")
  assert(clicks[1] == "two:enter", "the button under the highlight shows its tooltip")
  G.Press("PADDRIGHT")
  assert(G.Focus() == two, "nothing further right (the next one is off): stay")
  G.Press("PADDDOWN")
  assert(G.Focus() == box, "down: the text box under it")
  G.Press("PAD1")
  assert(box:HasFocus(), "A on a text box: it takes the keyboard")
  G.Press("PAD2")
  assert(not box:HasFocus() and win:IsShown(), "B leaves the text box first")
  G.Press("PADDLEFT")
  assert(G.Focus() == three, "left")
  clicks = {}
  G.Press("PAD1")
  G.Press("PAD3")
  assert(clicks[1] == "three:LeftButton" and clicks[2] == "three:RightButton", "A clicks, X is the other click")
  G.Press("PADDDOWN")
  assert(G.Focus() == row, "down into the list")
  G.Press("PADRTRIGGER")
  G.Press("PADLTRIGGER")
  assert(#wheel == 6 and wheel[1] == -1 and wheel[4] == 1, "RT scrolls the list down, LT up")
  assert(not G.Press("PADSYSTEM") and catcher:GetPropagateKeyboardInput(), "any other button goes on to the game")
  assert(not G.Press("PADRSHOULDER"), "no screens in this window: LB and RB are the game's")
  local stepped = 0
  G.Register(win, { tabs = function(step) stepped = stepped + step end })
  G.Press("PADRSHOULDER")
  G.Press("PADRSHOULDER")
  G.Press("PADLSHOULDER")
  assert(stepped == 1, "LB and RB: the screen before and after")

  -- A menu of ours (never the game's menu with the Gamepad UI): the controller stays in it; B closes it.
  local gameMenus = 0
  local savedMenu = MenuUtil
  MenuUtil = { CreateContextMenu = function() gameMenus = gameMenus + 1 end }
  local picked
  local menu = ns.Widgets.PopupMenu(one, { { label = "First", onClick = function() picked = 1 end },
    { label = "Second", onClick = function() picked = 2 end } })
  MenuUtil = savedMenu
  assert(gameMenus == 0 and menu and menu:IsShown() and menu.adetoMenu, "our own menu, inside our window")
  menu._rect = { 10, 100, 120, 60 }
  menu.buttons[1]._rect, menu.buttons[2]._rect = { 14, 136, 112, 20 }, { 14, 114, 112, 20 }
  G.Press("PADDDOWN")
  assert(G.Focus() == menu.buttons[1] or G.Focus() == menu.buttons[2], "the highlight goes into the menu")
  G.Press("PADDUP")
  G.Press("PADDUP")
  assert(G.Focus() == menu.buttons[1], "and stays in it")
  G.Press("PADDDOWN")
  G.Press("PAD2")
  assert(not menu:IsShown() and win:IsShown() and picked == nil, "B closes the menu, not the window")
  ns.Widgets.PopupMenu(one, { { label = "First", onClick = function() picked = 1 end } })
  menu.buttons[1]._rect = { 14, 136, 112, 20 }
  G.Press("PADDUP")
  G.Press("PAD1")
  assert(picked == 1 and not menu:IsShown(), "A picks a line of the menu")

  -- A side panel (next to a game window) waits: R3 gives it the controller, R3 again gives it back.
  local side = ns.Widgets.Window("AuctionDetonatorPadSide", "Side")
  G.Register(side, { side = true })
  side._rect = { 500, 0, 200, 300 }
  local sideButton = CreateFrame("Button", nil, side)
  sideButton._rect = { 510, 200, 80, 20 }
  side:Show()
  assert(G.Owner() == win, "a side panel never takes the controller by itself")
  assert(G.Press("PADRSTICK") and G.Owner() == side and G.Focus() == sideButton, "R3: the next window of ours")
  -- A question asked from the side panel ("+" in the crafting window): it takes the controller, and
  -- when it closes the controller is back in the panel, on the same button (13/11/2026, Furi3nt).
  do
    local ask = ns.Dialogs.Choice("How many?", true, OKAY, CANCEL, function() end)
    assert(G.Owner() == ask, "the question takes the controller")
    ask.Cancel:Click()
    assert(not ask:IsShown() and G.Owner() == side and G.Focus() == sideButton,
      "the question closed: the controller is back in the side panel, on the same button")
    -- The game had the controller: a question gives it back to the game (or the newest window), as before.
    G.Release()
    ask = ns.Dialogs.Choice("How many?", true, OKAY, CANCEL, function() end)
    ask.Cancel:Click()
    assert(G.Owner() ~= side, "never to a side panel that did not have it")
    G.Take(side)
    assert(G.Owner() == side, "the side panel again")
  end
  G.Press("PAD2")
  assert(G.Owner() == nil and side:IsShown(), "B in a side panel: the controller goes back to the game, the panel stays")
  assert(not G.Press("PADDDOWN") and catcher:GetPropagateKeyboardInput(), "the game has the controller: every button is its own")
  assert(G.Press("PADRSTICK") and G.Owner() ~= nil, "R3 from the game: a window of ours again")
  side:Hide()
  G.Take(win)
  -- B at the top closes the window; the controller is the game's again.
  G.Press("PAD2")
  assert(not win:IsShown() and G.Owner() ~= win, "B closes our window")
  while G.Owner() do
    G.Owner():Hide() -- windows the tests before left open: each one had the controller in turn
  end
  assert(not G.Press("PADDDOWN"), "no window of ours has the controller: the D-pad is the game's")

  -- A fight: our frame is off, every button is the game's.
  win:Show()
  FireGameEvent("PLAYER_REGEN_DISABLED")
  assert(not catcher:IsShown() and G.Owner() == nil, "in a fight the controller is the game's alone")
  FireGameEvent("PLAYER_REGEN_ENABLED")
  assert(catcher:IsShown() and G.Owner() == win, "after the fight our window has it again")
  win:Hide()

  -- Esc: our windows go in the game's list only with keyboard and mouse.
  local before = #UISpecialFrames
  ns.Widgets.CloseOnEscape("AuctionDetonatorPadTest")
  assert(#UISpecialFrames == before, "Gamepad UI: nothing added to the game's Esc list")
  ns.Compat.gamepadUIForTests = false
  ns.Widgets.CloseOnEscape("AuctionDetonatorPadTest")
  assert(#UISpecialFrames == before + 1, "keyboard and mouse: Esc closes it")
  UISpecialFrames[#UISpecialFrames] = nil
  ns.Compat.gamepadUIForTests = true

  -- The auction house: our own window, with the controller in it. B ends the visit through the game.
  -- (Plan B, our window docked next to the game's: a side panel, the controller comes on R3.)
  if ns.Tabs.GetMode() == "shell" then
  AUCTIONDETONATOR_CONFIG.ourUI = true
  AuctionHouseFrame:Show()
  FireGameEvent("AUCTION_HOUSE_SHOW")
  RunPending()
  local shell = ns.Shell.GetFrame()
  assert(ns.Tabs.IsOurUI() and shell:IsShown() and G.Owner() == shell, "our window, and the controller is in it")
  for _, child in ipairs({ AuctionHouseFrame:GetChildren() }) do
    assert(child ~= ns.SellTab.frame and child ~= ns.Tabs.OurUIButton, "nothing of ours is a child of the game's window")
  end
  local screenBefore = ns.Tabs.CurrentScreen()
  G.Press("PADRSHOULDER")
  assert(ns.Tabs.CurrentScreen() ~= screenBefore, "RB: the next screen")
  G.Press("PADLSHOULDER")
  assert(ns.Tabs.CurrentScreen() == screenBefore, "LB: back")
  local closes = calls.closeAH or 0
  G.Press("PAD2")
  assert((calls.closeAH or 0) == closes + 1 and not shell:IsShown() and not ns.Tabs.IsOurUI(),
    "B ends the visit: the game closes its own window (we never hide it)")
  assert(G.Owner() == nil, "and the controller is the game's again")
  end

  -- No controller button reached us (a new session): the game's own windows stay, and the chat says why.
  G.ResetForTests()
  local said = {}
  local realPrint = ns.Print
  ns.Print = function(text) said[#said + 1] = text end
  ns.Util.GamepadNote(true)
  AuctionHouseFrame:Show()
  FireGameEvent("AUCTION_HOUSE_SHOW")
  RunPending()
  assert(not ns.Tabs.IsOurUI() and AuctionHouseFrame:GetAlpha() ~= 0, "the game's auction house stays in sight")
  assert(said[1] == ns.L["GAMEPAD_GAME_WINDOWS"], "the chat says why")
  -- The world map: nothing of ours on it.
  said = {}
  local shown = ns.MapPins.Show({ { mapID = 1, x = 0.5, y = 0.5, label = "Vendor" } })
  assert(shown == 1 and said[1] == ns.L["GAMEPAD_MAP"], "the map is left alone, and the chat says so")
  ns.MapPins.Clear()
  ns.Print = realPrint
  C_AuctionHouse.CloseAuctionHouse()
  ns.Compat.gamepadUIForTests = nil
  G.ResetForTests()
end)()

step("Screens with keys: Enter is theirs, every other key and every key in combat goes on to the game")
do
  local f = CreateFrame("Frame")
  local used = false
  ns.Widgets.ScreenKeys(f, function(_, key)
    if key == "ENTER" then
      used = true
      return true
    end
  end)
  assert(f:IsKeyboardEnabled() and f:GetPropagateKeyboardInput(), "keys on, passed on to the game")
  f:Fire("OnKeyDown", "ENTER")
  assert(used and not f:GetPropagateKeyboardInput(), "Enter is kept")
  RunPending()
  assert(f:GetPropagateKeyboardInput(), "the next key goes on to the game at once")
  f:Fire("OnKeyDown", "PAD1")
  assert(f:GetPropagateKeyboardInput(), "a controller button goes on")
  local realCombat = InCombatLockdown
  InCombatLockdown = function() return true end
  FireGameEvent("PLAYER_REGEN_DISABLED")
  assert(not f:IsKeyboardEnabled(), "in combat the screen takes no key")
  used = false
  f:Fire("OnKeyDown", "ENTER")
  assert(not used, "nothing happens in combat")
  InCombatLockdown = realCombat
  FireGameEvent("PLAYER_REGEN_ENABLED")
  assert(f:IsKeyboardEnabled() and f:GetPropagateKeyboardInput(), "back after combat")
end

step("Launch fixes: what the launch audit found")
;(function()
  -- Names in Russian and Chinese are searched; a name that has not arrived yet stays on the list.
  assert(ns.Search.Normalize("Железная руда") ~= "", "Russian names survive")
  assert(ns.Search.Normalize("铜矿石") ~= "", "Chinese names survive")
  assert(ns.Search.Normalize("Linen Cloth") == "linen cloth" and ns.Search.Normalize("Lord\226\128\153s") == "lord s", "punctuation")
  assert(ns.Search.Score("руда", "Железная руда") > 0, "a word of a Russian name")
  local rows = { { n = "item:2589" }, { n = "Copper Ore" }, { n = "Linen Cloth" } }
  local ranked = ns.Search.Rank("linen", rows, function(r) return r.n end)
  assert(#ranked == 2 and ranked[1].n == "Linen Cloth" and ranked[2].n == "item:2589", "no name yet: it stays, last")

  -- No sales yet: a bait never sets the price, and a real market still does.
  local P = ns.Pricing.Suggest
  local bait = P({ mode = "normal", reliable = false, vendor = 100, listings = {
    { unitPrice = 1, quantity = 1 }, { unitPrice = 500000, quantity = 1 } } })
  assert(bait.unreliable and not bait.unitPrice, "1c next to 50g: you type the price")
  local real = P({ mode = "normal", reliable = false, vendor = 100, listings = {
    { unitPrice = 900, quantity = 1 }, { unitPrice = 1000, quantity = 1 } } })
  assert(real.unitPrice == 899, "two close prices: just under the cheapest")
  local many = P({ mode = "normal", reliable = false, vendor = 100, listings = {
    { unitPrice = 100, quantity = 20 }, { unitPrice = 1000, quantity = 1 } } })
  assert(many.unitPrice == 99, "many units at a low price are the real price")

  -- A new market has no scan: no "20761 days ago".
  assert(ns.GetMarketDB("US:launch:test").lastScan == nil, "no scan yet")
  AUCTIONDETONATOR_DB.markets["US:launch:test"] = nil

  -- A blocked automatic confirm, however the game names it, never moves the addon to Plan B.
  local mode = ns.Config.Get("windowMode")
  FireGameEvent("ADDON_ACTION_BLOCKED", addonName, "C_AuctionHouse.ConfirmCommoditiesPurchase()")
  FireGameEvent("ADDON_ACTION_BLOCKED", addonName, nil)
  assert(ns.Config.Get("windowMode") == mode, "no Plan B for a confirm")

  -- A lost answer ends in a give-up, and the queue goes on.
  local gaveUp = false
  ns.Throttle.Enqueue(function() end, "lost", { timeout = 1, onGiveUp = function() gaveUp = true end })
  assert(ns.Throttle.IsBusy(), "waits for the answer")
  FireTimers()
  assert(gaveUp and not ns.Throttle.IsBusy(), "given up, and free")

  -- No money for the deposit: said at once, nothing sent.
  FireGameEvent("AUCTION_HOUSE_SHOW")
  RunPending()
  local entry = ns.Bags.SortedForSelling(true)[1]
  assert(entry, "something to post")
  local had, posts = GetMoney(), #calls.post
  SetMoney(0)
  local ok, why = ns.Post.Do(entry, 1000, 3, 1)
  SetMoney(had)
  assert(not ok and why and #calls.post == posts and not ns.Post.IsBusy(), "no deposit, no post")
  FireGameEvent("AUCTION_HOUSE_CLOSED")
  RunPending()
end)()

step("12/11/2026 audit: shopping runs per screen, bought units in the mailbox, vendors by faction, small fixes")
;(function()
  local Run = ns.ShoppingRun
  FireGameEvent("AUCTION_HOUSE_SHOW")
  RunPending()
  ns.Buy.Cancel()
  Run.Stop()

  -- One run, with an owner: a screen sees and stops only its own.
  Run.Start({ { itemID = 2592, qty = 2, unit = 1 } }, nil, "screen A")
  assert(Run.IsActive() and Run.IsActive("screen A") and not Run.IsActive("screen B"), "the run belongs to screen A")
  local done, total = Run.Progress("screen B")
  assert(done == 0 and total == 0 and select(2, Run.Progress("screen A")) == 1, "another screen sees no run")
  Run.Stop("screen B")
  assert(Run.IsActive("screen A") and Run.Owner() == "screen A", "another screen never stops it")
  Run.Stop("screen A")
  assert(not Run.IsActive() and Run.Owner() == nil, "its own screen stops it")

  if not (TBC or ERA) then
    -- A quote over the line's limit: the key press that comes at once is not a yes; a later one is.
    local realGetTime = GetTime
    local now = 5000
    GetTime = function() return now end
    Run.Start({ { itemID = 2592, qty = 2, unit = 1 } }, nil, "screen A") -- the plan says 1 copper each
    local c0 = #calls.confirm
    Run.Next()
    RunPending()
    local job = ns.Buy.GetPending()
    assert(job and job.total and job.maxTotal and job.total > job.maxTotal and not job.confirmed and #calls.confirm == c0,
      "over the limit: the quote waits for a key")
    assert(Run.Next() == false and #calls.confirm == c0, "the next key at once pays nothing")
    now = now + Run.OVER_WAIT + 0.1
    Run.Next()
    assert(#calls.confirm == c0 + 1, "a key after a moment confirms it")
    RunPending()
    ns.Buy.Cancel()
    Run.Stop()

    -- A quote another screen asked for is never paid by the run's key.
    assert(ns.Buy.StartCommodity(2589, 1, nil, nil), "a quote of the Buy screen")
    RunPending()
    local other = ns.Buy.GetPending()
    assert(other and other.itemID == 2589 and other.total and not other.confirmed, "it waits for its own confirm")
    Run.Start({ { itemID = 2592, qty = 2, unit = 1 } }, nil, "screen A")
    local c1, s1 = #calls.confirm, #calls.start
    Run.Next()
    assert(#calls.confirm == c1, "the run's key never confirms another screen's quote")
    assert(#calls.start == s1 + 1 and calls.start[#calls.start].itemID == 2592, "it asks for its own line")
    RunPending()

    -- The quote the line waited for is dropped: the line is free for the next key.
    local pending = ns.Buy.GetPending()
    assert(pending and pending.itemID == 2592, "the wool quote is up")
    ns.Buy.Cancel()
    assert(Run.IsActive("screen A") and Run.Current().status == "waiting", "a dropped quote frees the line")
    local s2 = #calls.start
    Run.Next()
    assert(#calls.start == s2 + 1, "the next key asks again")
    RunPending()
    ns.Buy.Cancel()
    Run.Stop()
    GetTime = realGetTime
  end

  -- What you buy waits in the mailbox: the lists count it as yours.
  TEST_INCOMING = true
  local me = ns.Account.Me()
  local savedMail, savedBought = me.mail, me.bought
  me.mail, me.bought = nil, nil
  assert(ns.Mailbox.Incoming(2589) == 0 and next(ns.Mailbox.Incoming()) == nil, "nothing on its way")
  local recipe = ns.Crafting.GetRecipe(2963)
  local function LinenToBuy()
    for _, line in ipairs(ns.ProfitCrafts.Lines(recipe, 300)) do
      if line.itemID == 2589 then
        return line.qty
      end
    end
    return 0
  end
  local before = recipe and recipe.r and LinenToBuy() or nil
  ns.Events.Fire("Bought", { kind = "commodity", itemID = 2589, quantity = 6 })
  assert(ns.Mailbox.Incoming(2589) == 6 and ns.Mailbox.Incoming()[2589] == 6, "6 linen bought: on their way")
  ns.Events.Fire("Bought", { kind = "commodity", itemID = 2589, quantity = 10, bought = 4 })
  assert(ns.Mailbox.Incoming(2589) == 10, "the units that really came count")
  if before and before >= 10 then
    assert(LinenToBuy() == before - 10, "the list made again asks for 10 less: " .. LinenToBuy() .. " / " .. before)
  end
  me.mail = { at = time(), items = { [2589] = 3 } }
  assert(ns.Mailbox.Incoming(2589) == 13, "with what the mailbox already had")
  me.mail = nil
  local profession = ns.Leveling.Professions()[1]
  if profession then
    local plan = ns.Leveling.Plan({ profession = profession.name, skillLine = profession.id, child = profession.child,
      skill = profession.rank or 1, max = profession.max or 300 })
    assert(type(plan.inMail) == "number" and plan.inMail >= 0, "the route says what waits in the mailbox")
    local panel = ns.Leveling.Plan({ profession = profession.name, skillLine = profession.id, child = profession.child,
      skill = profession.rank or 1, max = profession.max or 300, bagsOnly = true })
    assert(panel.inMail == 0, "the craft panel counts the bags only")
  end
  -- Too old (the mail kept it 30 days at most): it no longer counts.
  me.bought.at = time() - ns.Mailbox.BOUGHT_KEEP - 1
  assert(ns.Mailbox.Incoming(2589) == 0, "an old purchase is forgotten")
  ns.Mailbox.AddBought(2589, 5)
  assert(ns.Mailbox.Incoming(2589) == 5, "a new purchase starts the count again")
  -- A look at the whole mailbox: the purchases are letters now (or were collected).
  local savedInbox = inbox
  ns.Mailbox.Refresh()
  assert(me.bought and ns.Mailbox.Incoming(2589) >= 5, "away from the mailbox nothing is forgotten")
  FireGameEvent("MAIL_SHOW")
  inbox = {}
  ns.Mailbox.Refresh()
  assert(me.bought == nil and ns.Mailbox.Incoming(2589) == 0, "the mailbox was read whole: the count starts again")
  FireGameEvent("MAIL_CLOSED")
  RunPending()
  inbox = savedInbox
  me.mail, me.bought = savedMail, savedBought
  TEST_INCOMING = false

  -- A vendor of the other faction is no vendor for you.
  local data = ns.VendorData
  if data then
    local sides = {}
    for _, row in pairs(data.shops) do
      for _, id in ipairs(row[7]) do
        if id > 0 then
          sides[id] = sides[id] or {}
          sides[id][row[5] or ""] = true
        end
      end
    end
    local seen = AUCTIONDETONATOR_DB.vendorBuy or {}
    local hordeOnly, both
    for id, set in pairs(sides) do
      if data.price[id] and not seen[id] then
        if set.H and not set.A and not set[""] then
          hordeOnly = hordeOnly or id
        elseif set[""] then
          both = both or id
        end
      end
    end
    assert(hordeOnly and both, "the list has a Horde-only item and one for both")
    local realFaction = UnitFactionGroup
    UnitFactionGroup = function() return "Alliance", "Alliance" end
    assert(ns.Vendors.BuyPrice(hordeOnly) == nil, "Alliance: a Horde vendor's item has no vendor price")
    assert(ns.Vendors.BuyPrice(both) == data.price[both], "an item of both sides keeps its price")
    UnitFactionGroup = function() return "Horde", "Horde" end
    assert(ns.Vendors.BuyPrice(hordeOnly) == data.price[hordeOnly], "Horde: the vendor price counts")
    UnitFactionGroup = realFaction
    assert(ns.Vendors.BuyPrice(hordeOnly) == data.price[hordeOnly], "back on the Horde")
  end

  -- A letter to an alt whose surname is still unknown (WoW: Forever) does not go: nothing attached.
  do
    local savedConstants = Constants
    Constants = { CharacterNameSeparatorConsts = { CHARACTERNAME_SURNAME_SEPARATOR = " " } }
    FireGameEvent("MAIL_SHOW")
    local before = #sentMail
    local stranger = { name = "Nosurname", key = "Player-1-7777" }
    local letter = { to = stranger, stacks = { { bag = 0, slot = 1, itemID = 2589, count = 20 } }, items = {} }
    ns.Mailer.Start({ letter })
    RunPending()
    assert(#sentMail == before and letter.status == "skipped" and not ns.Mailer.IsBusy(),
      "surname unknown: the letter is skipped: " .. tostring(letter.status))
    assert(not (letter.attached and letter.attached[1]), "and nothing was put on the game's letter")
    FireGameEvent("MAIL_CLOSED")
    RunPending()
    Constants = savedConstants
  end

  -- The Workshop: a tick belongs to the item, not to its place in the bags.
  local link = "|Hitem:4444::::::77|h[Test Blade of the Bear]|h"
  local here = { bag = 0, slot = 3, itemID = 4444, link = link, quality = 2 }
  local moved = { bag = 2, slot = 9, itemID = 4444, link = link, quality = 2 }
  assert(ns.Workshop.IsPicked(here) and ns.Workshop.IsPicked(moved), "a green is ticked by default")
  ns.Workshop.TogglePick(here)
  assert(not ns.Workshop.IsPicked(here) and not ns.Workshop.IsPicked(moved), "unticked: also after the bags are sorted")
  ns.Workshop.TogglePick(moved)
  assert(ns.Workshop.IsPicked(here), "ticked again")

  -- The "Never sell" shelf: a grey on it is no junk, and the vendor list leaves it out.
  local realInfo, realSlots = C_Container.GetContainerItemInfo, C_Container.GetContainerNumSlots
  C_Container.GetContainerNumSlots = function(bag) return bag == 0 and 1 or 0 end
  C_Container.GetContainerItemInfo = function(bag, slot)
    if bag == 0 and slot == 1 then return { itemID = 8000, quality = 0, stackCount = 2 } end
    return nil
  end
  local shelf = ns.Shelves.Get(8000)
  ns.Shelves.Set(8000, nil)
  assert(#ns.Junk.Find() == 1, "a grey a vendor buys is junk")
  ns.Shelves.Set(8000, "never")
  assert(#ns.Junk.Find() == 0, "on the Never sell shelf: it stays")
  ns.Shelves.Set(8000, shelf)
  C_Container.GetContainerItemInfo, C_Container.GetContainerNumSlots = realInfo, realSlots

  -- A sale at the neutral auction house (it keeps 15%): its real price, in the neutral market.
  if not (TBC or ERA) then
    local neutral = ns.Compat.GetMarketKey("Neutral")
    local savedInbox2 = inbox
    local _, unitsBefore = ns.DB.GetSold(2770, 1, neutral)
    local _, mineBefore = ns.DB.GetSold(2770, 1)
    inbox = { { subject = "Auction successful: Copper Ore", invoice = "seller", item = "Copper Ore", buyout = 77700, cut = 11655,
      count = 7, money = 66045 } }
    local mail = ns.Ledger.ParseMail(1, time())
    assert(mail and mail.kind == "sold" and mail.neutral and mail.gross == 77700, "15% kept: the neutral house, the price as it is")
    assert(ns.Ledger.ReadMail(1, time()) == "sold")
    local price, units = ns.DB.GetSold(2770, 1, neutral)
    local _, mineNow = ns.DB.GetSold(2770, 1)
    assert(units == unitsBefore + 7 and price and mineNow == mineBefore, "the sale went to the neutral market only")
    inbox = { { subject = "Auction successful: Copper Ore", invoice = "seller", item = "Copper Ore", buyout = 88800, cut = 4440,
      count = 3, money = 84360 } }
    local faction = ns.Ledger.ParseMail(1, time())
    assert(faction and not faction.neutral and faction.gross == 88800, "5% kept: the faction's house")
    inbox = savedInbox2
  end

  -- Auctions: the house's market price never stands in the Lowest column.
  local savedData = AUCTIONDETONATOR_DATA
  local savedMode = ns.Config.Get("dataMode")
  local market = ns.Compat.GetMarketKey()
  ns.DB.GetItems()[31999] = { d = {}, m = 5500, t = time() - 60, q = 9, i = true, is = "c", x = "c", f = time() }
  AUCTIONDETONATOR_DATA = { version = 1, generatedAt = time(), ack = {}, markets = { [market] = { t = time(), items = {} } } }
  local auction = { itemID = 31999, unitPrice = 6000, status = "unchecked" }
  assert(ns.AuctionsTab.Lowest(auction) == 5500, "a community price is a lowest price seen")
  AUCTIONDETONATOR_DATA.markets[market].src = "house"
  assert(ns.AuctionsTab.Lowest(auction) == nil, "the house's market price is not the lowest")
  ns.DB.GetItems()[31999] = nil
  AUCTIONDETONATOR_DATA = savedData
  ns.Config.Set("dataMode", savedMode)

  if not (TBC or ERA) then
    -- A search that replaces one still waiting in the queue: the old request never goes out.
    local realReady = ns.AH.IsThrottledMessageSystemReady
    ns.AH.IsThrottledMessageSystemReady = function() return false end
    local toldA, gotB = false, false
    local browsed = calls.browse
    ns.Market.Search({ text = "sword" }, function(results) toldA = results == nil end)
    ns.Market.Search({ text = "Linen" }, function(results) gotB = results end)
    assert(toldA, "the replaced search is told at once")
    ns.AH.IsThrottledMessageSystemReady = realReady
    FireGameEvent("AUCTION_HOUSE_THROTTLED_SYSTEM_READY")
    RunPending()
    assert(calls.browse == browsed + 1, "one request went out, not two: " .. (calls.browse - browsed))
    assert(type(gotB) == "table" and #gotB > 0, "the new search has its answer")
    for _, row in ipairs(gotB) do
      assert(row.itemID ~= 7000, "never the rows of the search before")
    end

    -- The owned query: a late update of your auctions ends no other request's turn.
    local T = ns.Throttle
    local got
    ns.Owned.Query(function(list) got = list end)
    RunPending()
    assert(type(got) == "table", "your auctions came")
    -- No answer this time: the queue gives up on it, and the query is over.
    local realQuery = ns.AH.QueryOwnedAuctions
    ns.AH.QueryOwnedAuctions = function() end
    got = nil
    ns.Owned.Query(function(list) got = list end)
    RunPending()
    FireTimers() -- the queue's own timeout
    RunPending()
    ns.AH.QueryOwnedAuctions = realQuery
    assert(got == nil and not T.IsBusy(), "the queue gave up on the answer")
    local turn
    T.Enqueue(function(job) turn = job end, "other")
    assert(turn, "another request has the queue's turn")
    FireGameEvent("OWNED_AUCTIONS_UPDATED") -- a post or a cancel updates your auctions
    assert(T.IsBusy(), "the other request keeps its turn")
    T.Done(turn)

    -- A cancel the game dropped: the row is as it was after a moment.
    local dropped = { auctionID = 987654, itemID = 2589, status = "undercut" }
    local realCancel = ns.AH.CancelAuction
    ns.AH.CancelAuction = function() end
    assert(ns.Recycle.CancelAuction(dropped) and dropped.status == "cancelling", "the cancel went out")
    RunPending()
    assert(dropped.status == "undercut", "no answer: the row can be cancelled again")
    ns.AH.CancelAuction = realCancel
  end

  FireGameEvent("AUCTION_HOUSE_CLOSED")
  RunPending()
end)()

step("price records: the days and lists are text, in memory and in the saved file (12/11/2026)")
;(function()
  local Pack = ns.Pack
  -- The text of a table of days, and back.
  local days = { [20768] = { 100, 120, 5, 220, 2 }, [20766] = { 9, 9, 1 }, [20767] = { 3, 900, 300, 300, nil, nil, 1 } }
  local text = Pack.Days(days)
  assert(text == "20766:9,9,1;20767:3,900,300,300,,,1;20768:100,120,5,220,2", "the days in order: " .. text)
  local back = Pack.UnDays(text)
  assert(back[20768][5] == 2 and back[20766][3] == 1 and back[20766][4] == nil and back[20767][7] == 1 and back[20767][5] == nil,
    "every number comes back, an empty place stays empty")
  assert(Pack.Days({}) == "" and next(Pack.UnDays("")) == nil and Pack.Days(nil) == "" and Pack.Days(text) == text, "nothing is \"\"")
  -- One day: the last one without a search, an older one with one.
  assert(Pack.GetDay(text, 20768)[2] == 120 and Pack.GetDay(text, 20766)[1] == 9 and Pack.GetDay(text, 20767)[7] == 1, "one day")
  assert(Pack.GetDay(text, 20769) == nil and Pack.GetDay(text, 20765) == nil and Pack.GetDay(text, 2076) == nil
    and Pack.GetDay("", 1) == nil, "a day that is not there")
  assert(Pack.HasDay(text, 20766) and Pack.HasDay(text, 20768) and not Pack.HasDay(text, 768) and not Pack.HasDay(text, 2076)
    and not Pack.HasDay("", 1), "a day is there or not")
  assert(Pack.SetDay(text, 20768, { 1, 2 }) == "20766:9,9,1;20767:3,900,300,300,,,1;20768:1,2", "today: only the end changes")
  assert(Pack.SetDay(text, 20770, { 7 }) == text .. ";20770:7", "a new day goes at the end")
  assert(Pack.SetDay("", 5, { 1, 1 }) == "5:1,1" and Pack.SetDay("5:1,1", 5, { 2 }) == "5:2", "the first day")
  assert(Pack.SetDay(text, 20766, { 4, 4 }) == "20766:4,4;20767:3,900,300,300,,,1;20768:100,120,5,220,2", "an older day")
  assert(Pack.SetDay(text, 20760, { 8 }) == "20760:8;" .. text, "a day before the first keeps the order")
  assert(Pack.SetDay(text, 20767, nil) == "20766:9,9,1;20768:100,120,5,220,2" and Pack.SetDay("5:1", 5, nil) == "", "a day goes")
  assert(Pack.PruneDays(text, 20767) == "20767:3,900,300,300,,,1;20768:100,120,5,220,2" and Pack.PruneDays(text, 20760) == text
    and Pack.PruneDays(text, 20769) == "" and Pack.PruneDays("", 5) == "", "the old days go from the start")
  -- Lists.
  assert(Pack.List({ 10, 20, 30 }) == "10,20,30" and Pack.List({}) == nil and Pack.List(nil) == nil and Pack.List("1,2") == "1,2",
    "a list as text")
  local list = Pack.UnList("10,20,30")
  assert(#list == 3 and list[2] == 20 and Pack.UnList(nil) == nil and #Pack.UnList("") == 0, "and back")
  assert(Pack.UnList("1e+14,5")[1] == 1e14, "a big number is read back")

  -- The price database works on text: a scan, a sale, the days seen.
  local market = "test:pack:" .. tostring(TBC or ERA or "forever")
  local now = time()
  local today = ns.DB.DayIndex(now)
  assert(ns.DB.SetSeen(991001, 500, 40, now - 86400, market))
  assert(ns.DB.SetSeen(991001, 400, 30, now - 7200, market))
  assert(ns.DB.SetSeen(991001, 400, 22, now - 3600, market))
  local record = ns.DB.GetRecord(991001, market)
  assert(type(record.d) == "string" and type(record.h) == "string", "the days and the scans are text: " .. tostring(record.d))
  local rows = ns.DB.DayRows(record)
  assert(rows[today - 1] or rows[today], "the days are there")
  local sum = 0
  for _, row in pairs(rows) do
    sum = sum + row[5]
  end
  assert(sum == 3 and #ns.DB.ListOf(record, "h") == 9, "three scans: three in the days, three samples")
  assert(ns.DB.AddSale(991001, 450, 3, now - 1800, market) and type(record.s) == "string", "a sale: text too")
  local sold = ns.DB.SoldRows(record)[ns.DB.DayIndex(now - 1800)]
  assert(sold and sold[5] == 3 and sold[6] == 1350, "the confirmed sale is in the text: " .. record.s)
  assert(ns.DB.GetSold(991001, 2, market), "the sold value reads it")

  -- An older save (tables): read as it is, and text once touched or once the pass ran.
  local items = ns.DB.GetItems(market)
  items[991002] = { m = 900, t = now - 600, q = 4, d = { [today] = { 900, 900, 4, 900, 1 }, [today - 2] = { 800, 800, 9, 800, 1 } },
    s = { [today - 1] = { 2, 1800, 900, 900, nil, nil, 1 } }, h = { now - 4000, 900, 6, now - 600, 900, 4 }, o = { now - 100, 1 } }
  items[991003] = { m = 100, t = now - 600, q = 1, d = { [today] = { 100, 100, 1, 100, 1 } } }
  assert(Pack.IsOld(items[991002]) and Pack.IsOld(items[991003]) and not Pack.IsOld(record), "an older save is known")
  assert(ns.DB.GetSold(991002, 3, market) == 900, "an old record is read as it is")
  assert(type(items[991002].s) == "string", "its sold days are text once read")
  local samples = ns.DB.GetSamples(991002, 24, market)
  assert(#samples == 2 and samples[2].qty == 4, "its scans are read")
  assert(ns.DB.SetSeen(991002, 850, 3, now, market) and type(items[991002].d) == "string" and type(items[991002].h) == "string",
    "a scan makes its days and scans text")
  local row = ns.DB.DayRows(items[991002])[today]
  assert(row[1] == 850 and row[2] == 900 and row[5] == 2 and ns.DB.DayRows(items[991002])[today - 2][1] == 800,
    "the day of today got the scan, the older day stays")
  assert(ns.DB.PackAll() >= 1 and not Pack.IsOld(items[991003]) and not Pack.IsOld(items[991002]), "the pass makes the rest text")
  assert(items[991003].d == today .. ":100,100,1,100,1" and items[991002].o == (now - 100) .. ",1", "as text: " .. items[991003].d)
  assert(ns.DB.PackAll() == 0, "nothing left to do")
  -- The pass a few records at a time (after the login).
  items[991004] = { m = 100, t = now, q = 1, d = { [today] = { 100, 100, 1, 100, 1 } }, h = { now, 100, 1 } }
  assert(ns.DB.PackOld() == 1, "one old record waits")
  RunPending()
  FireTimers()
  RunPending()
  assert(not Pack.IsOld(items[991004]) and items[991004].h == now .. ",100,1", "done a moment later")

  -- The days older than 30 go without unpacking (only the start of the text is read).
  items[991005] = { m = 1, t = now, q = 1, d = (today - 40) .. ":5,5,1,5,1;" .. today .. ":6,6,1,6,1",
    s = (today - 45) .. ":1,5,5,5,,,1" }
  ns.DB.Prune()
  assert(items[991005].d == today .. ":6,6,1,6,1" and items[991005].s == nil, "pruned as text: " .. tostring(items[991005].d))

  -- The whole market, as the game saves it: no table of days or samples is left anywhere.
  for _, saved in pairs(items) do
    assert(type(saved.d) == "string" and type(saved.s) ~= "table" and type(saved.h) ~= "table" and type(saved.o) ~= "table",
      "a saved record has text only")
  end
  AUCTIONDETONATOR_DB.markets[market] = nil
end)()

step("12/11/2026: the postage without the letter's gold, trainer gold in its box, no purchase that never was, the Sniper's sound")
;(function()
  local chars = ns.Account.Store().chars
  local hadAlt = chars["Player-1-0099"]
  chars["Player-1-0099"] = chars["Player-1-0099"] or { name = "Moneyalt", class = "MAGE" }
  local entries = ns.Money.Entries()
  local function Last() return entries[#entries] end
  local me = ns.Account.Me()
  local today = ns.DB.DayIndex(time())
  local function Box(kind) return (me.finance.days[today] or {})[kind] or 0 end
  local saved = { GetSendMailMoney, GetSendMailPrice, GetSendMailCOD, GetSendMailItem, GetTrainerServiceInfo, GetTrainerServiceCost }
  ns.Money.ClearPending()
  SetMoney(500000) FireGameEvent("PLAYER_MONEY")

  -- WoW: Forever: the game's price of a letter is the postage PLUS the gold in it. The postage alone is kept.
  function GetSendMailCOD() return 0 end
  function GetSendMailItem() return nil end
  function GetSendMailMoney() return 24116 end
  function GetSendMailPrice() return 24116 + 30 end
  SendMail("Moneyalt", "gold", "")
  RunPending()
  assert(Last().k == "mailSent" and Last().o == 24116 and Last().d == 30, "a gold letter: 30c of postage, got " .. tostring(Last().d))
  -- With items: 30c each.
  function GetSendMailItem(slot) if slot <= 7 then return "Linen Cloth", 2589, nil, 20 end end
  function GetSendMailMoney() return 3000 end
  function GetSendMailPrice() return 3000 + 7 * 30 end
  SendMail("Moneyalt", "cloth", "")
  RunPending()
  assert(Last().o == 3000 and Last().d == 210 and #Last().items == 7, "7 items and gold: 2s10c of postage, got " .. tostring(Last().d))
  -- A game that gives the postage alone: as it is.
  function GetSendMailPrice() return 7 * 30 end
  SendMail("Moneyalt", "cloth", "")
  RunPending()
  assert(Last().d == 210, "the postage alone stays")
  function GetSendMailMoney() return 0 end
  function GetSendMailPrice() return 60 end
  function GetSendMailItem(slot) if slot <= 2 then return "Linen Cloth", 2589, nil, 20 end end
  SendMail("Moneyalt", "cloth", "")
  RunPending()
  assert(Last().o == 0 and Last().d == 60, "no gold: the postage")
  function GetSendMailItem() return nil end

  -- A trainer paid while the mailbox still counts as open (its "closed" never came): the gold is the
  -- trainer's, never the mail's.
  if not BuyTrainerService then function BuyTrainerService() end end
  function GetTrainerServiceInfo() return "Expert Tailoring" end
  function GetTrainerServiceCost() return 5000 end
  ns.Money.HookAll()
  FireGameEvent("MERCHANT_CLOSED")
  FireGameEvent("AUCTION_HOUSE_CLOSED")
  RunPending()
  FireGameEvent("MAIL_SHOW")
  RunPending()
  ns.Money.ClearPending()
  local mailOut, otherOut = Box("mailOut"), Box("otherOut")
  BuyTrainerService(3) -- no TRAINER_SHOW seen: the hook alone says what the gold is for
  SetMoney(GetMoney() - 5000) FireGameEvent("PLAYER_MONEY")
  assert(Last().sub == "training" and Last().o == 5000, "the training is kept")
  assert(Box("otherOut") == otherOut + 5000 and Box("mailOut") == mailOut, "its gold is in the trainer's box, not the mail's")
  -- The trainer's window opens: the mailbox is closed, whatever the game said.
  FireGameEvent("TRAINER_SHOW")
  SetMoney(GetMoney() - 70) FireGameEvent("PLAYER_MONEY")
  assert(Box("otherOut") == otherOut + 5070 and Box("mailOut") == mailOut, "at the trainer: never the mail's box")
  FireGameEvent("TRAINER_CLOSED")
  FireGameEvent("MAIL_CLOSED")
  RunPending()

  -- A purchase that did not happen (no gold for it) is not confirmed by the next gold that leaves.
  ns.Money.ClearPending()
  local count = #entries
  function GetTrainerServiceCost() return 8000 end
  BuyTrainerService(4) -- refused by the game: no gold leaves
  SetMoney(GetMoney() - 9300) FireGameEvent("PLAYER_MONEY") -- something else, a moment later
  assert(#entries == count, "gold that is not its price confirms no purchase")
  -- Two real purchases in a row: each by its own gold.
  ns.Money.ClearPending()
  function GetTrainerServiceCost() return 8000 end
  BuyTrainerService(4)
  function GetTrainerServiceCost() return 1200 end
  BuyTrainerService(5)
  SetMoney(GetMoney() - 1200) FireGameEvent("PLAYER_MONEY")
  assert(#entries == count + 1 and Last().o == 1200, "the gold of the second purchase confirms the second")
  SetMoney(GetMoney() - 8000) FireGameEvent("PLAYER_MONEY")
  assert(#entries == count + 2 and Last().o == 8000, "and the first by its own gold")
  -- Both in one drop of gold.
  function GetTrainerServiceCost() return 300 end
  BuyTrainerService(6)
  function GetTrainerServiceCost() return 500 end
  BuyTrainerService(7)
  SetMoney(GetMoney() - 800) FireGameEvent("PLAYER_MONEY")
  assert(#entries == count + 4, "two purchases paid at once are both kept")
  ns.Money.ClearPending()
  GetSendMailMoney, GetSendMailPrice, GetSendMailCOD, GetSendMailItem, GetTrainerServiceInfo, GetTrainerServiceCost =
    saved[1], saved[2], saved[3], saved[4], saved[5], saved[6]
  if not hadAlt then
    chars["Player-1-0099"] = nil
  end

  -- The Sniper's sound: only for a deal you would see (the types that are on, your margin).
  if not (TBC or ERA) then
    FireGameEvent("AUCTION_HOUSE_SHOW")
    RunPending()
    local cfg = { "offerAH", "offerVendor", "offerDE", "sniperSound", "sniperMinDiscount", "sniperAllKinds" }
    local was = {}
    for _, key in ipairs(cfg) do was[key] = ns.Config.Get(key) end
    local realEvaluate, realGetTime = ns.Sniper.Evaluate, GetTime
    local clock = realGetTime() + 1000
    GetTime = function() return clock end
    ns.Config.Set("sniperSound", true)
    ns.Config.Set("sniperMinDiscount", 0.3)
    ns.Sniper.Start({})
    RunPending()
    assert(ns.Sniper.IsRunning(), "the Sniper runs")
    ns.Sniper.Evaluate = function(row)
      if row.itemID == 991101 or row.itemID == 991103 then -- pays at the auction house only
        return { kind = "flip", itemID = row.itemID, itemKey = row.itemKey, key = row.itemID .. ":0:0", price = 3600, qty = 1,
          baseline = 8000, reference = 8000, profit = 4000, discount = 0.55, jackpot = false,
          profits = { ah = 4000 }, worths = { ah = 8000 } }
      elseif row.itemID == 991102 then -- pays at an NPC
        return { kind = "vendor", itemID = row.itemID, itemKey = row.itemKey, key = row.itemID .. ":0:0", price = 3600, qty = 1,
          baseline = 9000, reference = 9000, profit = 5400, discount = 0.6, jackpot = false,
          profits = { vendor = 5400 }, worths = { vendor = 9000 } }
      end
      return nil
    end
    local function Row(itemID)
      return { { itemKey = { itemID = itemID, itemLevel = 0, itemSuffix = 0 }, minPrice = 3600, totalQuantity = 1 } }
    end
    ns.Config.Set("offerAH", false)
    ns.Config.Set("offerDE", false)
    ns.Config.Set("offerVendor", true)
    clock = clock + 5
    local before = sounds
    ns.Events.Fire("WholeReadRows", Row(991101))
    assert(sounds == before, "only NPC on: a new auction house deal rings nothing")
    clock = clock + 5
    ns.Events.Fire("WholeReadRows", Row(991102))
    assert(sounds == before + 1, "a new NPC deal rings")
    ns.Config.Set("offerAH", true)
    clock = clock + 5
    ns.Events.Fire("WholeReadRows", Row(991103))
    assert(sounds == before + 2, "AH on: a new auction house deal rings")
    ns.Config.Set("sniperMinDiscount", 0.7)
    clock = clock + 5
    ns.Events.Fire("WholeReadRows", { { itemKey = { itemID = 991101, itemLevel = 1, itemSuffix = 0 }, minPrice = 3600, totalQuantity = 1 } })
    assert(sounds == before + 2, "under your margin: nothing rings")
    -- An item with no profit in a type that is on rings nothing; at or under your target it rings,
    -- also with no profit.
    ns.Config.Set("sniperMinDiscount", 0.3)
    ns.Sniper.Evaluate = function(row)
      local deal = { kind = "watch", watch = true, itemID = row.itemID, itemKey = row.itemKey, key = row.itemID .. ":0:0",
        price = 3600, qty = 1, baseline = 3600, reference = 3600, profit = 0, discount = 0, jackpot = false, profits = {} }
      if row.itemID == 991105 then
        deal.kind, deal.target = "target", 4000
      end
      return deal
    end
    clock = clock + 5
    ns.Events.Fire("WholeReadRows", Row(991104))
    assert(sounds == before + 2, "an item of your list that is only on sale rings nothing")
    clock = clock + 5
    ns.Events.Fire("WholeReadRows", Row(991105))
    assert(sounds == before + 3, "at or under your target: it rings")
    -- 12/11/2026 (Burzum's report): only the types that are on are judged, unless "All types" is on.
    ns.Sniper.Evaluate = realEvaluate
    local reads, realMarket = 0, ns.DB.GetMarketValue
    ns.DB.GetMarketValue = function(...) reads = reads + 1 return realMarket(...) end
    local linenRow = { itemKey = { itemID = 2589, itemLevel = 0, itemSuffix = 0 }, itemID = 2589, minPrice = 120,
      totalQuantity = 5 }
    ns.Config.Set("sniperAllKinds", false)
    ns.Config.Set("offerAH", false)
    ns.Config.Set("offerDE", false)
    ns.Config.Set("offerVendor", true)
    ns.Sniper.Evaluate(linenRow)
    assert(reads == 0, "only NPC on: the price history is not read")
    ns.Config.Set("sniperAllKinds", true)
    ns.Sniper.Evaluate(linenRow)
    assert(reads == 1, "All types: the AH type is judged too, the history read once: " .. reads)
    ns.Config.Set("sniperAllKinds", false)
    ns.Config.Set("offerAH", true)
    ns.Sniper.Evaluate(linenRow)
    assert(reads == 2, "AH on: the history read once per row: " .. reads)
    ns.DB.GetMarketValue = realMarket
    -- The type buttons: a type that is off has no count, unless every type is judged.
    if ns.SniperTab.frame and not ns.SniperTab.CurrentList() then
      local chip = ns.SniperTab.frame.Kinds.de
      ns.SniperTab.Refresh()
      assert(chip:GetText() == chip.label, "DE off: no count on its button")
      ns.Config.Set("sniperAllKinds", true)
      ns.SniperTab.Refresh()
      assert(chip:GetText() ~= chip.label, "All types: DE counted too")
      ns.Config.Set("sniperAllKinds", false)
    end
    -- A row that comes again unchanged is not judged again; a new price, a type switched on or time is.
    local judgedRows = 0
    ns.Sniper.Evaluate = function(row) judgedRows = judgedRows + 1 return realEvaluate(row) end
    local function Again(price)
      ns.Events.Fire("WholeReadRows", { { itemKey = { itemID = 991120, itemLevel = 0, itemSuffix = 0 }, minPrice = price,
        totalQuantity = 3 } })
    end
    Again(500)
    Again(500)
    assert(judgedRows == 1, "the same row again: not judged again, got " .. judgedRows)
    Again(450)
    assert(judgedRows == 2, "a new price: judged")
    ns.Config.Set("offerDE", true)
    Again(450)
    assert(judgedRows == 3, "a type switched on: judged again")
    clock = clock + ns.Sniper.JUDGE_KEEP + 1
    Again(450)
    assert(judgedRows == 4, "after a while: judged again (its history moves)")
    ns.Sniper.Evaluate = realEvaluate
    -- 12/11/2026 (Furi3nt): the last scan's list is kept (WoW: Forever read the whole market again on
    -- every click: 7-8 s frozen), and a big market is read in slices, never at once.
    ns.Sniper.Stop()
    ns.Config.Set("offerAH", true)
    ns.Config.Set("offerVendor", true)
    ns.Config.Set("offerDE", true)
    ns.Sniper.ForgetLastScanDeals()
    local lastReads = 0
    ns.Sniper.Evaluate = function(row) lastReads = lastReads + 1 return realEvaluate(row) end
    local first = #ns.Sniper.LastScanDeals(0)
    local afterFirst = lastReads
    assert(afterFirst > 0, "the last scan is read")
    ns.Sniper.LastScanDeals(0.5)
    ns.Events.Fire("SniperChanged")
    assert(#ns.Sniper.LastScanDeals(0) == first and lastReads == afterFirst,
      "another margin, a refresh: the list kept, not read again")
    ns.Config.Set("offerDE", false)
    ns.Sniper.LastScanDeals(0)
    assert(lastReads == afterFirst, "a type switched off: not read again")
    local judgedNoDE = lastReads
    ns.Config.Set("offerDE", true)
    ns.Sniper.LastScanDeals(0)
    assert(lastReads > judgedNoDE, "a type switched on that was not judged: read again")
    -- In slices: the list comes over several frames, the screen is told when it is ready.
    local sync, slice = ns.Sniper.LAST_SCAN_SYNC, ns.Sniper.LAST_SCAN_SLICE_ITEMS
    ns.Sniper.LAST_SCAN_SYNC, ns.Sniper.LAST_SCAN_SLICE_ITEMS = 0, 1 -- one item a frame
    local ready = 0
    local function OnReady(why) if why == "lastScan" then ready = ready + 1 end end
    ns.Events.On("SniperChanged", OnReady)
    RunPending() -- nothing left from before in the frames to come
    ns.Sniper.ForgetLastScanDeals()
    assert(#ns.Sniper.LastScanDeals(0) == 0 and ns.Sniper.LastScanProgress(), "a big market: read in slices, nothing yet")
    RunSome(1)
    local done, total = ns.Sniper.LastScanProgress()
    assert(done and total > 1 and done < total and ready == 0, "one slice a frame")
    -- New prices in the middle: that read never gives its list.
    ns.Sniper.ForgetLastScanDeals()
    RunPending()
    assert(ready == 0 and not ns.Sniper.LastScanProgress(), "a forgotten read gives nothing")
    ns.Sniper.LastScanDeals(0)
    RunPending()
    local sliced = #ns.Sniper.LastScanDeals(0)
    assert(ready == 1 and not ns.Sniper.LastScanProgress() and sliced > 0, "read to the end: the screen told once")
    ns.Sniper.LAST_SCAN_SYNC = sync
    ns.Sniper.ForgetLastScanDeals()
    assert(#ns.Sniper.LastScanDeals(0) == sliced, "in slices or at once: the same list")
    ns.Events.Off("SniperChanged", OnReady)
    ns.Sniper.LAST_SCAN_SYNC, ns.Sniper.LAST_SCAN_SLICE_ITEMS = sync, slice
    ns.Sniper.Stop()
    ns.Sniper.Evaluate, GetTime = realEvaluate, realGetTime
    for _, key in ipairs(cfg) do ns.Config.Set(key, was[key]) end
    ns.Sniper.ForgetLastScanDeals()
    FireGameEvent("AUCTION_HOUSE_CLOSED")
    RunPending()
  end
end)()

step("Mail rules per item: keep N with me, at most M a visit, fill the alt up to N, only full stacks")
;(function()
  local R = ns.Routes
  local altKey = "Player-1-0002"
  local alt = ns.Account.Get(altKey)
  local savedBag, savedInv, savedMail, savedRoute = bags[0], alt.inventory, alt.mail, R.Get(2592)
  local savedSurname = alt.surname
  alt.surname = nil
  local savedKeep = { R.GoldKeep(ns.Account.MyKey()) }
  R.SetGoldKeep(ns.Account.MyKey(), nil, false) -- no gold letter in the way
  bags[0] = { [1] = { itemID = 2592, stackCount = 20 }, [2] = { itemID = 2592, stackCount = 20 },
    [3] = { itemID = 2592, stackCount = 20 }, [4] = { itemID = 2592, stackCount = 7 } }
  alt.inventory = { bags = { [2592] = 10 }, bank = { [2592] = 5 }, bagsAt = time() }
  alt.mail = { at = time() - 10, items = { [2592] = 5 } }
  FireGameEvent("MAIL_SHOW")
  R.SetExplicit(2592, altKey)
  local function Wool(plan)
    local n = 0
    for _, letter in ipairs(plan or R.Plan()) do n = n + (letter.items[2592] or 0) end
    return n
  end
  assert(Wool() == 67 and R.Rule(2592) == nil, "no rule: every stack goes")
  assert(R.SetRule(2592, { keep = 30 }) and R.Rule(2592).keep == 30, "a rule on the route")
  assert(Wool() == 27, "keep 30: whole stacks that fit (20 + 7), a stack is never split: " .. Wool())
  R.SetRule(2592, { max = 25 })
  assert(Wool() == 20 and R.Rule(2592).keep == nil, "at most 25: one stack of 20")
  R.SetRule(2592, { full = true })
  assert(Wool() == 60, "only full stacks: the 7 stays")
  R.SetRule(2592, { full = true, max = 45 })
  assert(Wool() == 40, "full stacks, at most 45")
  -- Fill the alt up to 50: it has 10 in its bags, 5 in its bank and 5 in its mailbox.
  R.SetRule(2592, { fill = 50 })
  assert(Wool() == 27, "the alt has 20: 30 more at most (20 + 7)")
  R.SetRule(2592, { fill = 15 })
  assert(Wool() == 0 and #R.Plan() == 0, "the alt has enough: no letter")
  -- Never seen the alt's bags: sent as asked, and the line says so.
  alt.inventory = nil
  local lines = R.PlanLines()
  assert(Wool() == 67 and lines[1] and lines[1].unknown, "unknown count: sent as asked, marked")
  alt.inventory = { bags = { [2592] = 10 }, bank = { [2592] = 5 }, bagsAt = time() }
  assert(not R.PlanLines()[1] or not R.PlanLines()[1].unknown, "known again")
  -- Rules stay with the route, and a fixed route again keeps them.
  R.SetRule(2592, { fill = 50, max = 25 })
  R.SetExplicit(2592, altKey)
  assert(R.Rule(2592) and R.Rule(2592).fill == 50 and R.Rule(2592).max == 25, "the rule survives")
  -- Sending: what went counts for this visit (at most) and for the alt (fill) until its next mailbox look.
  local before = #sentMail
  assert(Wool() == 20, "at most 25: one stack")
  ns.Mailer.Start(R.Plan())
  RunPending()
  assert(#sentMail == before + 1 and sentMail[#sentMail].to == "Altinha", "the letter went")
  assert(R.SentSince(altKey, 2592) == 20, "what you sent is on its way to the alt")
  assert(Wool() == 0, "at most 25 a visit: 5 left, no stack fits")
  FireGameEvent("MAIL_SHOW")
  assert(Wool() == 7, "a new visit: the alt has 40 now (20 sent), fill to 50 lets 7 go: " .. Wool())
  alt.mail = { at = time() + 5, items = { [2592] = 25 } } -- the alt read its mail (the 20 and the 5)
  assert(R.SentSince(altKey, 2592) == 0, "read by the alt: counted in its mailbox now")
  assert(Wool() == 7, "40 again, from its own mailbox")
  -- A rule with nothing in it is no rule.
  R.SetRule(2592, { keep = 0, max = "", fill = nil })
  assert(R.Rule(2592) == nil and Wool() == 67, "an empty rule: gone")
  -- The editor: a left-click on an item of the list opens its rules; Save keeps them.
  ns.MailPanel.Show()
  local mp = ns.MailPanel.GetFrame()
  local row
  for i, data in ipairs(mp.Alts.data) do
    if data.record.key == altKey then row = mp.Alts.rows[i] end
  end
  assert(row, "the alt is listed")
  row.More:Click()
  local e = mp.Editor
  local cell
  for i, item in ipairs(e.List.items) do
    if item.itemID == 2592 then cell = e.List.cells[i] end
  end
  assert(cell, "the wool is in the alt's list")
  cell:Fire("OnClick", "LeftButton")
  assert(e.Rule:IsShown() and not e.Bag:IsShown(), "the rules take the place of the bag")
  assert(e.Rule.Title:GetText():find("Wool Cloth", 1, true), "the rules of the wool")
  e.Rule.Keep:SetText("10")
  e.Rule.Max:SetText("40")
  e.Rule.Fill:SetText("")
  e.Rule.Full:SetChecked(true)
  e.Rule.Save:Click()
  local rule = R.Rule(2592)
  assert(rule and rule.keep == 10 and rule.max == 40 and rule.fill == nil and rule.full, "saved from the editor")
  assert(not e.Rule:IsShown() and e.Bag:IsShown(), "back to the bag")
  local tagged = false
  for _, item in ipairs(e.List.items) do
    if item.itemID == 2592 and item.tag and item.tag ~= "" then tagged = true end
  end
  assert(tagged, "an item with rules is marked in the list")
  cell:Fire("OnClick", "LeftButton")
  assert(e.Rule.Keep:GetText() == "10" and e.Rule.Max:GetText() == "40" and e.Rule.Full:GetChecked(), "the boxes show the rule")
  e.Rule.Clear:Click()
  assert(R.Rule(2592) == nil and not e.Rule:IsShown(), "No rules clears them")
  e.Back:Click()
  ns.MailPanel.Close()
  FireGameEvent("MAIL_CLOSED")
  -- Back as it was.
  if savedRoute then R.SetExplicit(2592, savedRoute.to) else R.Remove(2592) end
  bags[0], alt.inventory, alt.mail, alt.surname = savedBag, savedInv, savedMail, savedSurname
  R.SetGoldKeep(ns.Account.MyKey(), savedKeep[1], savedKeep[2])
  RunPending()
end)()

step("Collecting the mail: keep bag slots free, the summary line stays, recent recipients in Send")
;(function()
  local L, C = ns.L, ns.MailCollect
  local savedGameButton = OpenAllMail
  OpenAllMail = nil
  FireGameEvent("MAIL_SHOW")
  MailFrame:Show()
  RunPending()
  -- What a collection took, in one line that stays in the Goblin Inbox.
  inbox = {
    { sender = "Horde Auction House", subject = "Auction successful: Copper Ore", invoice = "seller", item = "Copper Ore",
      buyout = 1050, cut = 50, count = 5, money = 1000, items = {} },
    { sender = "Horde Auction House", subject = "Auction successful: Linen Cloth", invoice = "seller", item = "Linen Cloth",
      buyout = 525, cut = 25, count = 5, money = 500, items = {} },
    { sender = "Horde Auction House", subject = "Auction expired: Linen Cloth", items = { { itemID = 2589, count = 5 } } },
    { sender = "Horde Auction House", subject = "Auction won: Wool Cloth", invoice = "buyer", item = "Wool Cloth",
      buyout = 600, count = 3, items = { { itemID = 2592, count = 3 } } },
    { sender = "Altinha", subject = "gold", money = 200, items = {} },
    { sender = "Cod", subject = "costs gold", cod = 500, items = { { itemID = 2589, count = 1 } } },
  }
  FireGameEvent("MAIL_INBOX_UPDATE")
  RunPending()
  assert(C.LastSummary() == nil, "nothing collected yet: no summary")
  local before = money
  C.Start()
  RunPending()
  assert(not C.IsRunning() and #inbox == 1 and money == before + 1700, "everything but the COD letter")
  local sum = C.LastSummary()
  assert(sum and sum.gold == 1700 and sum.items == 8 and sum.sold == 2 and sum.expired == 1 and sum.bought == 1,
    "the summary: gold, items, sold, expired, bought")
  local text = C.SummaryText()
  assert(text == string.format(L["INBOX_SUMMARY"], ns.Util.FormatMoney(1700), 8, 2, 1, 1), "in one line: " .. tostring(text))
  local mw = ns.MailWindow.GetFrame()
  local box = (mw and mw:IsShown()) and mw.Inbox or ns.InboxWindow.GetFrame()
  assert(box and (mw and mw:IsShown() or box:IsShown()), "a Goblin Inbox is open")
  assert(box.Summary:GetText() == text and box.Summary:IsShown(), "the Goblin Inbox shows it")
  FireGameEvent("MAIL_INBOX_UPDATE")
  RunPending()
  ns.Events.Fire("MailboxChanged")
  assert(box.Summary:GetText() == text, "it stays while the mailbox is open")
  -- The other inbox window shows it too.
  ns.InboxWindow.Refresh()
  FireGameEvent("MAIL_CLOSED")
  MailFrame:Hide()
  FireGameEvent("MAIL_SHOW")
  MailFrame:Show()
  RunPending()
  assert(C.LastSummary() == nil and (box.Summary:GetText() or "") == "", "a new visit starts clean")

  -- Keep 2 bag slots free: the items wait in their letters, the gold is still taken, a line says why.
  ns.Config.Set("mailKeepFree", 2)
  fakeMail.freeSlots = 2
  local pressed = false
  OpenAllMail = { enabled = true, IsEnabled = function(self) return self.enabled end, Click = function() pressed = true end }
  inbox = {
    { sender = "A", subject = "gold", money = 300, items = {} },
    { sender = "B", subject = "cloth", items = { { itemID = 2589, count = 1 } } },
    { sender = "C", subject = "ore and gold", money = 100, items = { { itemID = 2770, count = 1 } } },
  }
  FireGameEvent("MAIL_INBOX_UPDATE")
  RunPending()
  before = money
  C.Start()
  RunPending()
  assert(not pressed, "the game's Open All cannot keep slots free: our own pass")
  assert(money == before + 400 and #inbox == 2, "the gold of every letter, no item")
  assert(#inbox[1].items == 1 and #inbox[2].items == 1 and (inbox[2].money or 0) == 0, "the items wait")
  local why = string.format(L["INBOX_KEPT_FREE"], 2)
  assert(ChatHas(why), "the chat says why")
  assert(box.Status:GetText() == why, "and the Goblin Inbox too")
  assert(C.LastSummary().gold == 400 and C.LastSummary().items == 0, "the summary of what was taken")
  -- More room: the items come.
  fakeMail.freeSlots = 5
  C.Start()
  RunPending()
  assert(#inbox == 0 and not pressed, "3 free with 2 kept: the items are taken")
  ns.Config.Set("mailKeepFree", 0)
  fakeMail.freeSlots = 10
  OpenAllMail = savedGameButton
  -- The option on the settings page.
  local panel = settingsCategory.panel
  assert(panel.MailKeepFree, "the box on the settings page")
  panel.MailKeepFree:SetText("4")
  panel.MailKeepFree:GetScript("OnEnterPressed")(panel.MailKeepFree)
  assert(ns.Config.Get("mailKeepFree") == 4, "typed in: saved")
  panel.MailKeepFree:SetText("99")
  panel.MailKeepFree:GetScript("OnEnterPressed")(panel.MailKeepFree)
  assert(ns.Config.Get("mailKeepFree") == 4 and panel.MailKeepFree:GetText() == "4", "too many: refused")
  ns.Config.Set("mailKeepFree", 0)

  -- Recent recipients: the last 5 you mailed (a letter that went), newest first, each once.
  local R = ns.Routes
  local me = ns.Account.Me()
  local savedRecent = me.mailRecent
  me.mailRecent = nil
  for _, name in ipairs({ "One", "Two", "Three", "Four", "Five", "Six" }) do
    SendMail(name, "hi", "")
    RunPending()
  end
  local recent = R.Recent()
  assert(#recent == 5 and recent[1] == "Six" and recent[5] == "Two", "the last 5, newest first")
  SendMail("four", "again", "")
  RunPending()
  recent = R.Recent()
  assert(#recent == 5 and recent[1] == "four" and recent[2] == "Six", "once each, the newest on top")
  mailFailNext = true
  SendMail("Nobody", "fails", "")
  RunPending()
  assert(R.Recent()[1] == "four", "a letter that did not go is not remembered")
  -- In the Send tab's list, after your alts.
  if ns.MailWindow.IsOurs() then
    local mw = ns.MailWindow.GetFrame()
    ns.MailWindow.RefreshAlts()
    ns.MailWindow.ShowView("send")
    local menu = ns.MailWindow.PickAlt(mw.Send.AltsButton)
    local labels = {}
    for i, button in ipairs(menu.buttons) do
      if button:IsShown() then labels[#labels + 1] = button:GetText() end
      if button:GetText():find("Six", 1, true) then
        button:Click()
      end
      assert(i < 30)
    end
    assert(labels[1]:find("Altinha", 1, true), "your alts first")
    local found = 0
    for _, label in ipairs(labels) do
      if label:find(L["MAILWIN_RECENT_TAG"], 1, true) then found = found + 1 end
    end
    assert(found == 5, "then the 5 recent names: " .. table.concat(labels, ","))
    assert(mw.Send.To:GetText() == "Six", "a pick writes the name")
    SendMail("Altinha", "to my alt", "")
    RunPending()
    menu = ns.MailWindow.PickAlt(mw.Send.AltsButton)
    local alts = 0
    for _, button in ipairs(menu.buttons) do
      if button:IsShown() and button:GetText():find("Altinha", 1, true) then alts = alts + 1 end
    end
    assert(alts == 1, "an alt is never listed twice")
    mw.Send.To:SetText("")
  end
  me.mailRecent = savedRecent
  inbox = {}
  FireGameEvent("MAIL_CLOSED")
  MailFrame:Hide()
  RunPending()
end)()

step("Repairs at a vendor: off by default, by itself when turned on, guild money first as a choice, the cost once")
;(function()
  local L, F = ns.L, ns.Util.FormatMoney
  local saved = { RepairAllItems, CanMerchantRepair, GetRepairAllCost, CanGuildBankRepair, GetGuildBankWithdrawMoney }
  local cost, here, guildCan, guildPays, withdraw = 2500, true, false, true, -1
  local calls = {}
  local inner = RepairAllItems or function() end -- with the Money book's hook on it
  function RepairAllItems(guild)
    calls[#calls + 1] = guild and "guild" or "own"
    if guild and not guildPays then
      return inner(guild) -- the guild bank could not pay: nothing changes
    end
    local paid = cost
    cost = 0
    inner(guild)
    if not guild then
      SetMoney(GetMoney() - paid)
      FireGameEvent("PLAYER_MONEY")
    end
  end
  function CanMerchantRepair() return here end
  function GetRepairAllCost() return cost, cost > 0 end
  function CanGuildBankRepair() return guildCan end
  function GetGuildBankWithdrawMoney() return withdraw end
  ns.Money.HookAll()
  ns.Money.ClearPending() -- the gold of now is where the book starts
  local entries = ns.Money.Entries()
  local function Repairs()
    local n, last = 0, nil
    for _, entry in ipairs(entries) do
      if entry.sub == "repair" then n, last = n + 1, entry end
    end
    return n, last
  end
  local F_ = ns.Features
  assert(ns.Config.Get("autoRepair") == false and ns.Config.Get("repairGuildFirst") == false, "both off by default")
  assert(F_.Find("autoRepair") and not F_.Get("autoRepair") and F_.Find("repairGuild"), "Feature Toggle lines")
  local before = GetMoney()
  FireGameEvent("MERCHANT_SHOW")
  RunPending()
  assert(#calls == 0 and GetMoney() == before, "off: nothing repairs by itself")
  -- The Goblin Vendor's button: one click repairs, the Money book keeps it once.
  local vp = ns.VendorPanel.GetFrame()
  assert(vp:IsShown() and vp.Repair:IsShown() and vp.Repair:GetText():find(F(2500), 1, true), "the button with the cost")
  local n0 = Repairs()
  vp.Repair:Click()
  RunPending()
  local n1, last = Repairs()
  assert(#calls == 1 and calls[1] == "own" and GetMoney() == before - 2500, "repaired with your gold")
  assert(n1 == n0 + 1 and last.o == 2500, "the expense, once")
  assert(ChatHas(string.format(L["REPAIR_DONE"], F(2500))), "the chat says what it cost")
  assert(not vp.Repair:IsShown(), "nothing left to repair: no button")
  FireGameEvent("MERCHANT_CLOSED")
  -- On: by itself when the vendor opens.
  F_.Set("autoRepair", true)
  assert(ns.Config.Get("autoRepair") == true, "turned on")
  cost = 1000
  FireGameEvent("MERCHANT_SHOW")
  RunPending()
  assert(#calls == 2 and calls[2] == "own" and Repairs() == n1 + 1, "repaired as the vendor opened")
  FireGameEvent("MERCHANT_CLOSED")
  -- A vendor that cannot repair: nothing.
  here, cost = false, 900
  FireGameEvent("MERCHANT_SHOW")
  RunPending()
  assert(#calls == 2 and not vp.Repair:IsShown(), "this vendor cannot repair")
  FireGameEvent("MERCHANT_CLOSED")
  here = true
  -- Guild money first: the guild bank pays, your gold stays.
  F_.Set("repairGuild", true)
  guildCan, cost = true, 700
  local money = GetMoney()
  local n2 = Repairs()
  FireGameEvent("MERCHANT_SHOW")
  RunPending()
  assert(calls[3] == "guild" and #calls == 3 and GetMoney() == money and Repairs() == n2, "the guild paid: not your expense")
  assert(ChatHas(string.format(L["REPAIR_DONE_GUILD"], F(700))), "the chat says the guild paid")
  FireGameEvent("MERCHANT_CLOSED")
  -- Over what you may take from the guild bank today: your gold.
  cost, withdraw = 700, 100
  FireGameEvent("MERCHANT_SHOW")
  RunPending()
  assert(calls[4] == "own" and #calls == 4, "over the guild limit: your gold")
  FireGameEvent("MERCHANT_CLOSED")
  -- The guild bank could not pay after all: your gold right after.
  cost, withdraw, guildPays = 600, -1, false
  FireGameEvent("MERCHANT_SHOW")
  RunPending()
  assert(calls[5] == "guild" and calls[6] == "own" and #calls == 6 and cost == 0, "the guild did not pay: you do")
  FireGameEvent("MERCHANT_CLOSED")
  guildPays = true
  -- Not enough gold: nothing, and a line says so.
  F_.Set("repairGuild", false)
  local savedMoney = GetMoney()
  SetMoney(50)
  cost = 600
  FireGameEvent("MERCHANT_SHOW")
  RunPending()
  assert(#calls == 6 and ChatHas(string.format(L["REPAIR_NO_MONEY"], F(600))), "not enough gold: no repair")
  FireGameEvent("MERCHANT_CLOSED")
  SetMoney(savedMoney)
  ns.Money.ClearPending()
  -- "All on" never turns on what spends gold by itself.
  F_.Set("autoRepair", false)
  F_.AllOn()
  assert(not F_.Get("autoRepair") and not F_.Get("repairGuild"), "All on leaves the repairs as they were")
  ns.Config.Set("autoRepair", false)
  ns.Config.Set("repairGuildFirst", false)
  RepairAllItems, CanMerchantRepair, GetRepairAllCost, CanGuildBankRepair, GetGuildBankWithdrawMoney =
    saved[1], saved[2], saved[3], saved[4], saved[5]
end)()

step("leveling: known recipes whose own line is not the open window's (Leatherworking, 13/11/2026)")
;(function()
  if TBC or ERA then
    return
  end
  local me = ns.Account.Me()
  local savedProfessions, savedRecipes, savedSpell = me.professions, me.recipes, IsPlayerSpell
  local prof = { id = 165, name = "Leatherworking", rank = 40, max = 75, child = 2880 }
  me.professions = { prof }
  me.recipes = {}
  -- Read from the window: the game gives these recipes another line id than the open window's.
  for _, id in ipairs({ 2152, 2149 }) do
    local recipe = ns.Crafting.GameRecipe(id)
    recipe.p, recipe.c, recipe.learned, recipe.n = "Leatherworking", 9999, true, "recipe " .. id
    me.recipes[id] = recipe
  end
  local function Listed(groups, id)
    for _, color in ipairs(ns.Leveling.COLORS) do
      for _, entry in ipairs(groups[color]) do
        if entry.id == id then return entry end
      end
    end
  end
  local groups = ns.Leveling.ByColor({ profession = prof.name, skillLine = prof.id, child = prof.child, skill = 40 })
  local kit, boots = Listed(groups, 2152), Listed(groups, 2149)
  assert(kit and not kit.learn and boots and not boots.learn, "the recipes you know are listed by color, nothing to learn")
  assert(#ns.CraftPanel.LevelRows(prof, nil) > 0, "the level list is not empty")
  local plan = ns.Leveling.Plan({ profession = prof.name, skillLine = prof.id, child = prof.child, skill = 40, max = 75 })
  for _, craft in ipairs(plan.crafts) do
    if craft.id == 2152 or craft.id == 2149 then
      assert(not craft.learn, "the route never says to learn a recipe you know: " .. craft.id)
    end
  end
  -- Learned, the window never read: the game says the character knows it.
  me.recipes = {}
  IsPlayerSpell = function(id) return id == 2152 end
  groups = ns.Leveling.ByColor({ profession = prof.name, skillLine = prof.id, child = prof.child, skill = 40 })
  kit = Listed(groups, 2152)
  assert(kit and not kit.learn, "a learned recipe counts before the window is opened")
  IsPlayerSpell = savedSpell
  -- The fault of v0.21.33: WoW: Forever lists the recipes of every profession in any profession
  -- window, and each one got the open window's name. A recipe is of a profession by its own skill
  -- line (the game table), never by that name: another profession's recipes stay out.
  local firstAid = { id = 129, name = "First Aid", rank = 100, max = 150 }
  me.professions = { prof, firstAid }
  local bandageID
  for id, row in pairs(ns.SkillRanges.recipes) do
    if row[1] == 129 and row[8] and #row[8] > 0 and (not bandageID or id < bandageID) then bandageID = id end
  end
  assert(bandageID, "a First Aid recipe in the game table")
  local function Saved(id, name, line)
    local recipe = ns.Crafting.GameRecipe(id)
    recipe.p, recipe.c, recipe.learned, recipe.n = name, line, true, "recipe " .. id
    return recipe
  end
  -- As an older version saved them: each with the name of the window that was open.
  me.recipes = { [2152] = Saved(2152, "First Aid", 165), [bandageID] = Saved(bandageID, "Leatherworking", 129) }
  local function Has(list, id)
    for _, entry in ipairs(list) do
      if entry.id == id then return true end
    end
    return false
  end
  local leather = ns.Crafting.RecipesFor("Leatherworking", prof.child, prof.id)
  assert(Has(leather, 2152) and not Has(leather, bandageID), "Leatherworking: its own recipe, never the bandage")
  local aid = ns.Crafting.RecipesFor("First Aid", nil, 129)
  assert(Has(aid, bandageID) and not Has(aid, 2152), "First Aid: the bandage, never the armor kit")
  groups = ns.Leveling.ByColor({ profession = prof.name, skillLine = prof.id, child = prof.child, skill = 40 })
  assert(Listed(groups, 2152) and not Listed(groups, bandageID), "the level list has no recipe of another profession")
  local queue = ns.Crafting.KnownRecipes(prof)
  assert(Has(queue, 2152) and not Has(queue, bandageID), "the queue's recipes too")
  -- The window read again: each recipe gets the name of its own profession.
  local savedAll = C_TradeSkillUI.GetAllRecipeIDs
  C_TradeSkillUI.GetAllRecipeIDs = function() return { 2152, bandageID } end
  fakeRecipes[2152] = { learned = true, maxTrivialLevel = 60, relativeDifficulty = 1, numSkillUps = 1 }
  fakeRecipes[bandageID] = { learned = true, maxTrivialLevel = 200, relativeDifficulty = 1, numSkillUps = 1 }
  tradeSkillOpen = { "Leatherworking", 40, 75 }
  FireGameEvent("TRADE_SKILL_LIST_UPDATE")
  tradeSkillOpen = nil
  assert(me.recipes[2152].p == "Leatherworking" and me.recipes[bandageID].p == "First Aid",
    "the window gives each recipe its own profession's name: " .. tostring(me.recipes[2152].p) .. ", " .. tostring(me.recipes[bandageID].p))
  C_TradeSkillUI.GetAllRecipeIDs = savedAll
  fakeRecipes[2152], fakeRecipes[bandageID] = nil, nil
  -- The chance of a point, next to each color; and the Legacy perk Working Overtime, on top.
  me.professions = { prof }
  me.recipes = { [2152] = Saved(2152, "Leatherworking", 165), [2149] = Saved(2149, "Leatherworking", 165) }
  groups = ns.Leveling.ByColor({ profession = prof.name, skillLine = prof.id, child = prof.child, skill = 40 })
  kit, boots = Listed(groups, 2152), Listed(groups, 2149)
  -- The kit: yellow at 30, grey at 60: at 40, 20 of 30 levels left. The boots turn yellow at 40: still 100%.
  assert(math.abs(kit.chance - 20 / 30) < 0.001 and boots.chance == 1, "the chance falls from yellow to grey")
  local savedTraits, savedCSpell = C_Traits, C_Spell
  C_Traits = nil
  ns.Leveling.ForgetBonusForTests()
  assert(ns.Leveling.SkillUpBonus() == 0, "no Legacy trees: no bonus")
  local rows = ns.CraftPanel.LevelRows(prof, nil)
  assert(rows[1].header and rows[1].color == "yellow" and rows[1].text:find("67-100%", 1, true),
    "the color's title says the chance of its recipes: " .. rows[1].text)
  -- The Professions tree: Bountiful Harvest (rank 1: 20%) and Working Overtime (rank 2: 8%).
  local perks = {
    [1] = { spell = 501, name = "Bountiful Harvest", rank = 1, text = "You are 20% more likely to discover Scarce materials." },
    [2] = { spell = 502, name = "Working Overtime", rank = 2, text = "Increases your chance to gain a skill increase by 8%." },
  }
  C_Traits = {
    GetConfigIDByTreeID = function(tree) return tree == 1187 and 77 or nil end,
    GetTreeNodes = function() return { 1, 2 } end,
    GetNodeInfo = function(_, node)
      return { ID = node, maxRanks = 5, currentRank = perks[node].rank, entryIDs = { node * 10 } }
    end,
    GetEntryInfo = function(_, entry) return { definitionID = entry * 10 } end,
    GetDefinitionInfo = function(definition) return { spellID = perks[definition / 100].spell } end,
  }
  C_Spell = {
    GetSpellName = function(spell) return spell == 501 and perks[1].name or perks[2].name end,
    GetSpellDescription = function(spell) return spell == 501 and perks[1].text or perks[2].text end,
  }
  ns.Leveling.ForgetBonusForTests()
  local bonus, perkName = ns.Leveling.SkillUpBonus()
  assert(bonus == 8 and perkName == "Working Overtime", "two ranks of Working Overtime: +8%, got " .. tostring(bonus))
  rows = ns.CraftPanel.LevelRows(prof, nil)
  assert(rows[1].header and rows[1].bonus == 8 and rows[1].text:find("Working Overtime  +8%", 1, true)
    and rows[2].color == "yellow", "the perk's bonus on top of the list, apart from the chance")
  -- Another language: found by the number of its description (4% a rank), never Bountiful Harvest's 20%.
  perks[2].name, perks[2].text, perks[2].rank = "Horas Extras", "Aumenta em 20% a chance de ganhar um ponto.", 5
  perks[1].name, perks[1].rank, perks[1].text = "Colheita Farta", 1, "20% mais chance de achar materiais escassos."
  ns.Leveling.ForgetBonusForTests()
  bonus, perkName = ns.Leveling.SkillUpBonus()
  assert(bonus == 20 and perkName == "Horas Extras", "found by its numbers in any language: " .. tostring(bonus) .. " " .. tostring(perkName))
  -- No rank: nothing on top.
  perks[2].rank, perks[2].text = 0, "Aumenta em 4% a chance de ganhar um ponto."
  ns.Leveling.ForgetBonusForTests()
  assert(ns.Leveling.SkillUpBonus() == 0 and ns.CraftPanel.LevelRows(prof, nil)[1].color == "yellow", "no rank: no bonus row")
  C_Traits, C_Spell = savedTraits, savedCSpell
  ns.Leveling.ForgetBonusForTests()
  me.professions, me.recipes = savedProfessions, savedRecipes
end)()

step("themes: Classic, WoW UI, Dark and Light for our windows; Blizzard AH shows the game's window (13/11/2026)")
;(function()
  local T, W = ns.Theme, ns.Widgets
  local THEME_RUN = os.getenv("APEDO_THEME")
  local started = T.Current()
  assert(started == (THEME_RUN and THEME_RUN ~= "" and THEME_RUN or "classic"), "the saved theme is the one in use: " .. started)
  T.Apply("classic")
  local ground = { W.COLORS.ground[1], W.COLORS.ground[2], W.COLORS.ground[3] }
  local groundTable, textTable = W.COLORS.ground, W.COLORS.text
  assert(T.Saved() == (THEME_RUN and THEME_RUN ~= "" and THEME_RUN or "classic") and W.FlatLook(), "classic: the clean look")
  -- The header: Theme, then Blizzard AH, then close.
  local shell = ns.Shell.GetFrame()
  if shell then
    assert(shell.WowUI:GetText() == L["UI_BLIZZ_AH"], "the button for the game's window says Blizzard AH")
    assert(shell.Theme and shell.Theme:GetText() == L["THEME_BUTTON"] and shell.Theme.Arrow, "a Theme menu next to it")
    local _, nextTo = shell.Theme:GetPoint(1)
    assert(nextTo == shell.WowUI, "Theme sits next to Blizzard AH")
    local realMenu, shown = W.PopupMenu, nil
    W.PopupMenu = function(_, items) shown = items end
    shell.Theme:Click()
    W.PopupMenu = realMenu
    assert(shown and #shown == 4, "four themes")
    local ids = {}
    for i, item in ipairs(shown) do ids[i] = item.id end
    assert(table.concat(ids, ",") == "classic,wow,dark,light", "Classic, WoW UI, Dark, Light: " .. table.concat(ids, ","))
    assert(shown[1].label == string.format(L["THEME_CURRENT"], L["THEME_CLASSIC"]) or T.Saved() ~= "classic",
      "the one in use is marked")
  end
  -- Picking one: kept, and the reload question (the new look shows after it).
  local savedTheme = ns.Config.Get("theme")
  ns.Config.Set("theme", "classic")
  lastPopup = nil
  local realAsk = ns.Dialogs.askFrame
  assert(T.Pick("dark") and ns.Config.Get("theme") == "dark", "a theme picked is kept")
  local askedHere = (lastPopup and lastPopup.text and lastPopup.text:find(string.format(L["THEME_RELOAD"], L["THEME_DARK"]), 1, true))
    or (ns.Dialogs.askFrame and ns.Dialogs.askFrame:IsShown())
  assert(askedHere, "it asks for the reload")
  if ns.Dialogs.askFrame and ns.Dialogs.askFrame:IsShown() and ns.Dialogs.askFrame ~= realAsk then
    ns.Dialogs.askFrame:Hide()
  elseif ns.Dialogs.askFrame and ns.Dialogs.askFrame:IsShown() then
    ns.Dialogs.askFrame:Hide()
  end
  lastPopup = nil
  assert(not T.Pick("dark") and lastPopup == nil, "the same theme again: nothing")
  assert(not T.Pick("neon"), "no such theme")
  assert(T.Current() == "classic", "in use until the reload: still the old one")

  -- Dark: the same color tables, other colors.
  T.Apply("dark")
  assert(W.COLORS.ground == groundTable and W.COLORS.text == textTable, "every part keeps its color table")
  assert(W.COLORS.ground[1] ~= ground[1] and W.FlatLook(), "dark: other colors, the clean look")
  assert(select(1, T.Ink(1, 1, 1)) == 1, "dark: texts as they are")

  -- Light: a light ground, dark texts; a light text color becomes a dark one of the same hue.
  T.Apply("light")
  assert(T.Luminance(W.COLORS.ground[1], W.COLORS.ground[2], W.COLORS.ground[3]) > 0.7, "light: a light ground")
  assert(T.Luminance(W.COLORS.text[1], W.COLORS.text[2], W.COLORS.text[3]) < 0.1, "and a dark text")
  local r, g, b = T.Ink(1, 1, 1)
  assert(T.Luminance(r, g, b) <= 0.17, "white reads on it")
  r, g, b = T.Ink(0.118, 1, 0) -- an uncommon item's green
  assert(T.Luminance(r, g, b) <= 0.17 and g > r and g > b, "the green stays green, darker")
  r, g, b = T.Ink(W.COLORS.text[1], W.COLORS.text[2], W.COLORS.text[3])
  assert(r == W.COLORS.text[1] and b == W.COLORS.text[3], "a dark text stays as it is")
  local link = "|cff1eff00|Hitem:2589::::::::1:::::|h[Linen Cloth]|h|r"
  local inked = T.InkText(link)
  assert(inked ~= link and inked:find("|Hitem:2589::::::::1:::::|h[Linen Cloth]|h|r", 1, true), "a link keeps its link: " .. inked)
  assert(T.InkText("no colors") == "no colors", "a text with no color code: the same")
  -- A text of ours: its colors, its codes and its font follow.
  local box = CreateFrame("Frame", nil, UIParent)
  local text = W.Text(box, "GameFontHighlight", "|cffffffffwhite|r")
  assert(text:GetText() ~= "|cffffffffwhite|r" and text:GetText():find("white", 1, true), "its color codes are inked")
  text:SetTextColor(1, 0.82, 0)
  r, g, b = text:GetTextColor()
  assert(T.Luminance(r, g, b) <= 0.17 and r > b, "the game's gold becomes a dark gold")
  -- Back to classic: the colors are the addon's own again.
  T.Apply("classic")
  assert(W.COLORS.ground[1] == ground[1] and W.COLORS.ground[3] == ground[3], "classic again")
  assert(select(1, T.Ink(1, 1, 1)) == 1, "classic: texts as they are")

  -- WoW UI: the game's art and fonts on our windows (a window shown now takes the game's look).
  T.Apply("wow")
  assert(T.IsGame() and not W.FlatLook(), "WoW UI: the game's look")
  local function ShowWindow(frame)
    frame:Show()
    for _, child in ipairs({ frame:GetChildren() }) do
      if child:GetScript("OnShow") then child:Fire("OnShow") end -- the game shows its children with it
    end
  end
  local win = W.Window("AuctionDetonatorThemeTest", "Theme")
  local button = W.FlatButton(win, "Go", 80, 22)
  ShowWindow(win)
  assert(win.adetoGameLook == true, "a window of ours shows the game's look")
  assert(button.Skin and button.Skin.game == true, "its buttons are the game's red buttons")
  win:Hide()
  T.Apply("classic")
  local win2 = W.Window("AuctionDetonatorThemeTest2", "Theme")
  ShowWindow(win2)
  assert(win2.adetoGameLook == false and not win2.adetoGameArt, "classic: our flat look, no game frame")
  win2:Hide()
  -- As the run started.
  ns.Config.Set("theme", savedTheme)
  T.Apply(started)
end)()

step("the performance log (/adeto perf): off by default, on it times our events and marks the moments")
;(function()
  local P = ns.Perf
  assert(P and not P.on and AUCTIONDETONATOR_PERF == nil, "off by default: nothing is saved")
  -- The game's clock in ms (only here: other tests run without it, as slices by count).
  debugprofilestop = function() return os.clock() * 1000 end
  SlashCmdList["AUCTIONDETONATOR"]("perf")
  assert(ChatHas(ns.L["PERF_STATUS_OFF"]), "/adeto perf says it is off")
  SlashCmdList["AUCTIONDETONATOR"]("perf on")
  local log = AUCTIONDETONATOR_PERF
  assert(P.on and log and log.on and ChatHas(ns.L["PERF_STARTED"]), "on: a log is saved")
  FireGameEvent("AUCTION_HOUSE_SHOW")
  RunPending()
  ns.Events.Fire("ScanFinished", true, 10)
  local tip = FakeTooltip()
  tooltipCallback(tip, { id = 2589 })
  FireGameEvent("AUCTION_HOUSE_CLOSED")
  RunPending()
  assert(log.events.AUCTION_HOUSE_SHOW and log.events.AUCTION_HOUSE_SHOW.n >= 1, "our game event handlers are timed")
  assert(log.events.ScanFinished and log.events.Tooltip, "our own events and the tooltip too")
  local names = {}
  for _, mark in ipairs(log.marks) do names[mark.name] = true end
  assert(names["perf on"] and names["ah open"] and names["ah closed"] and names.ScanFinished, "the moments are marked")
  RunUpdates(60) -- 1.2 seconds of frames
  assert(log.frames.all >= 60 and #log.samples >= 1 and log.samples[1].ourMs, "one sample a second")
  P.Report()
  assert(ChatHas("ScanFinished"), "the report lists the heaviest events")
  SlashCmdList["AUCTIONDETONATOR"]("perf off")
  assert(not P.on and AUCTIONDETONATOR_PERF == log and log.on == false, "off: it stops, the log stays saved")
  local before = log.events.AUCTION_HOUSE_SHOW.n
  FireGameEvent("AUCTION_HOUSE_SHOW")
  RunPending()
  FireGameEvent("AUCTION_HOUSE_CLOSED")
  RunPending()
  assert(log.events.AUCTION_HOUSE_SHOW.n == before, "off: nothing more is timed")
  -- The next login: a log left on goes on (with this login's load time), one left off is dropped.
  local function NextLogin(saved)
    AUCTIONDETONATOR_PERF = saved
    local copy = setmetatable({}, { __index = ns })
    assert(loadfile(root .. "/Core/Perf.lua"))(addonName, copy)
    copy.Perf.frame:Fire("OnEvent", "ADDON_LOADED", addonName)
    return copy.Perf
  end
  assert(not NextLogin(log).on and AUCTIONDETONATOR_PERF == nil, "a log left off is dropped at login")
  local again = NextLogin({ on = true, version = 1 })
  assert(again.on and #AUCTIONDETONATOR_PERF.loads == 1 and AUCTIONDETONATOR_PERF.marks[1].name == "loaded", "a log left on goes on")
  again.Disable()
  AUCTIONDETONATOR_PERF = nil
  debugprofilestop = nil
end)()

step("performance: a scan page is saved a slice a frame, and closing the auction house stops it")
;(function()
  debugprofilestop = function() return os.clock() * 1000 end
  local savedMs = ns.Market.SLICE_MS
  ns.Market.SLICE_MS = -1 -- every look at the clock ends the slice: 25 rows a frame
  FireGameEvent("AUCTION_HOUSE_SHOW")
  RunPending()
  local savedAfter, deferred = C_Timer.After, 0
  C_Timer.After = function(delay, fn)
    deferred = deferred + 1
    return savedAfter(delay, fn)
  end
  assert(ns.Market.StartSummary(true, true), "the scan starts")
  RunPending()
  assert(not ns.Market.IsSummaryRunning() and not ns.Market.IsSavingPage(), "the scan ends")
  assert(deferred >= 40, "the pages were saved in many small slices (" .. deferred .. ")")
  assert(ns.GetMarketDB().lastFullCount and ns.GetMarketDB().lastFullCount >= 1200, "every item was counted")
  -- Closing the auction house in the middle of a page: the slices stop.
  assert(ns.Market.StartSummary(true, true))
  for _ = 1, 200 do
    if ns.Market.IsSavingPage() then break end
    RunSome(1)
  end
  assert(ns.Market.IsSavingPage(), "a page is being saved")
  FireGameEvent("AUCTION_HOUSE_CLOSED")
  RunPending()
  assert(not ns.Market.IsSummaryRunning() and not ns.Market.IsSavingPage(), "closed: the scan and its slices stop")
  C_Timer.After = savedAfter
  ns.Market.SLICE_MS = savedMs
  debugprofilestop = nil
  -- The screens were built after login, before the first auction house (Tabs.Prebuild).
  assert(ns.SellTab.frame and ns.Tabs.Prebuild, "the screens are built")
end)()

step("the Gold Farm Tracker: sessions start and end by themselves (5 minutes without loot), the history, pause, end, reset")
;(function()
  local Farm, View = ns.FarmTracker, ns.FarmWindow
  -- The game's loot lines, in its own words (the English ones when the game has none).
  local link = "|cffffffff|Hitem:2589::::::::60:::::|h[Linen Cloth]|h|r"
  assert(Farm.ParseLoot("You receive loot: " .. link .. "x7.") == 2589, "a stack")
  assert(select(2, Farm.ParseLoot("You receive loot: " .. link .. "x7.")) == 7, "its units")
  assert(select(2, Farm.ParseLoot("You receive loot: " .. link .. ".")) == 1, "one")
  assert(Farm.ParseLoot("Someone receives loot: " .. link .. ".") == nil, "another player's loot does not count")
  -- The old record (start / pause / reset by hand) becomes the new one: its session goes to the history.
  local me = ns.Account.Me()
  local t0 = time()
  me.farm = { state = "running", elapsed = 3600, money = 100, items = { [2589] = 2 }, started = t0 - 7200 }
  local farm = Farm.Record()
  assert(farm.v == 2 and #farm.history == 1 and farm.history[1].money == 100, "the old session: in the history")
  assert(farm.history[1].e - farm.history[1].s == 3600 and farm.history[1].items[1].id == 2589, "its time and items")
  farm.history, farm.cur, farm.paused = {}, nil, nil
  assert(Farm.State() == "waiting" and not Farm.IsRunning(), "nothing looted: waiting")
  -- Loot worth nothing starts nothing.
  local realValue = Farm.Value
  Farm.Value = function(itemID)
    if itemID == 8000 then
      return { value = 0, ah = 0, vendor = 0 }
    end
    return realValue(itemID)
  end
  Farm.AddItem(8000, 1, t0)
  assert(Farm.Current(t0) == nil, "worth nothing: no session")
  -- The first loot worth gold starts a session; this one started an hour ago.
  FireGameEvent("CHAT_MSG_LOOT", "You receive loot: " .. link .. "x10.")
  local cur = Farm.Current()
  assert(cur and Farm.IsRunning(), "the first loot: a session")
  assert(cur.zones["Orgrimmar"], "where it was")
  cur.s = time() - 3600
  Farm.AddMoney(5000)
  -- Loot worth nothing in a session: counted, but it does not keep the session going.
  local lastGain = cur.l
  cur.l = lastGain - 30
  Farm.AddItem(8000, 2)
  assert(cur.items[8000] == 2 and cur.l == lastGain - 30, "worth nothing: counted, the clock of the last gain stays")
  cur.l = lastGain
  Farm.Value = realValue
  local linen = Farm.Value(2589)
  assert(linen.value == math.max(linen.ah, linen.vendor) and linen.value > 0, "the linen: the best of the two")
  local s = Farm.Summary()
  assert(s.live and s.money == 5000 and s.total == s.items + 5000, "the total")
  assert(math.abs(s.perHour - s.total) <= s.total * 0.01 + 1, "an hour of farming: gold an hour = the total")
  -- 5 minutes without a gain: the session ends at its last gain (those 5 minutes do not count).
  assert(Farm.Current(cur.l + Farm.IDLE - 1), "4:59 without loot: it goes on")
  local finish = cur.l
  assert(Farm.Current(finish + Farm.IDLE) == nil, "5 minutes without loot: it ended")
  farm = Farm.Record()
  local entry = farm.history[1]
  assert(#farm.history == 1 and entry.e == finish and entry.s == cur.s and entry.money == 5000, "in the history")
  assert(entry.zone == "Orgrimmar" and entry.value > 0 and entry.units == 12, "where, the items, the units")
  -- A short one (a quest turned in) does not go to the history.
  Farm.AddMoney(100, t0)
  assert(Farm.Current(t0), "the quest gold: a session")
  Farm.Check(t0 + Farm.IDLE + 1)
  assert(#farm.history == 1, "under a minute: not kept")
  -- End: the session goes to the history now.
  Farm.AddItem(2589, 3)
  Farm.Current().s = time() - 600
  Farm.End()
  assert(Farm.Current() == nil and #farm.history == 2 and math.abs(farm.history[1].e - time()) <= 1, "End: kept, ended now")
  local totalsBefore = Farm.Totals(7).seconds
  -- Pause (21/11/2026, Jamil: "the idea of the stopwatch is that I can pause and go on, so I know the
  -- exact time I am really farming"; Pause used to end the session): the stopwatch stops, the session
  -- waits, nothing counts; Resume goes on with the same session from where it stopped.
  do
    Farm.AddItem(2589, 1)
    local going = Farm.Current()
    going.s = time() - 300
    Farm.Pause()
    assert(Farm.State() == "paused" and #farm.history == 2 and Farm.Current() == going and going.p == time(),
      "Pause: the session waits (it is not ended)")
    local sum = Farm.Summary()
    assert(Farm.Elapsed() == 300 and sum.live and sum.state == "paused" and sum.elapsed == 300, "the stopwatch stopped at 5:00")
    FireGameEvent("CHAT_MSG_LOOT", "You receive loot: " .. link .. "x5.")
    Farm.AddMoney(900)
    assert(going.items[2589] == 1 and going.money == 0, "paused: nothing counts")
    Farm.Pause()
    assert(going.p == time(), "Pause again: nothing more")
    -- 20 minutes later: still paused at 5:00 (the 5 minutes without loot never end a paused session).
    local realTime = time
    time = function() return realTime() + 1200 end
    assert(Farm.Current() == going and Farm.Elapsed() == 300 and Farm.Summary().elapsed == 300
      and Farm.Totals(7).seconds == totalsBefore + 300, "20 minutes paused: still 5:00")
    Farm.Resume()
    assert(Farm.State() == "running" and Farm.Current() == going and going.p == nil and Farm.Elapsed() == 300,
      "Resume: the same session goes on from 5:00")
    time = function() return realTime() + 1260 end
    assert(Farm.Elapsed() == 360 and Farm.Summary().elapsed == 360, "a minute later: 6:00")
    Farm.AddItem(2589, 2)
    assert(going.items[2589] == 3, "and the loot counts again")
    -- The 5 minutes without loot go on from where they stopped too.
    time = function() return realTime() + 1260 + Farm.IDLE - 1 end
    assert(Farm.Current() == going, "4:59 after the loot: it goes on")
    time = function() return realTime() + 1260 end
    -- Ended while paused: it ended where the stopwatch stopped, not now.
    Farm.Pause()
    time = function() return realTime() + 5000 end
    Farm.End()
    assert(Farm.Current() == nil and #farm.history == 3 and farm.history[1].e - farm.history[1].s == 360,
      "ended while paused: 6:00 of farming, got " .. tostring(farm.history[1] and (farm.history[1].e - farm.history[1].s)))
    assert(Farm.State() == "paused", "still paused: nothing counts until Resume")
    -- A session forgotten on pause is over where it stopped (6 hours).
    time = realTime
    Farm.Resume()
    Farm.AddItem(2589, 1)
    local left = Farm.Current()
    left.s = time() - 120
    Farm.Pause()
    time = function() return realTime() + Farm.PAUSE_MAX - 1 end
    assert(Farm.Current() == left, "paused for almost 6 hours: it still waits")
    time = function() return realTime() + Farm.PAUSE_MAX + 1 end
    assert(Farm.Current() == nil and #farm.history == 4 and farm.history[1].e - farm.history[1].s == 120,
      "paused for over 6 hours: over, with its 2 minutes")
    table.remove(farm.history, 1)
    time = realTime
    Farm.Resume()
    assert(Farm.State() == "waiting", "Resume with no session: waiting for loot")
  end
  -- Totals: the sessions of the history (and the one going on).
  local totals = Farm.Totals(7)
  assert(totals.sessions == 3 and totals.seconds >= 4400 and totals.total > 0, "the totals")
  -- The window: the session (here the last one), the history, the buttons.
  View.Show("session")
  local f = View.GetFrame()
  RunPending()
  assert(f:IsShown() and f.State.Text:GetText() == L["FARM_STATE_WAITING"], "waiting")
  assert(f.List.data and #f.List.data == 1 and f.List.data[1].icon, "the last session's items, with icons")
  assert(f.Where:GetText():find("Orgrimmar", 1, true), "which session it is")
  -- No session going on: End is off. The page shows the last session, with its time on the stopwatch
  -- (21/11/2026, Jamil: "it does not reset when I click Reset. And there is no stopwatch": the clock
  -- showed only with a session going on, and Reset was off there, the last session's numbers on screen).
  assert(not f.End:IsEnabled() and f.Reset:IsEnabled(), "no session going on: End is off, Reset clears the page")
  do
    local shown = Farm.Summary()
    assert(not shown.live and shown.elapsed > 0 and f.Time:GetText() == View.Clock(shown.elapsed),
      "the stopwatch: how long the last session took, got " .. tostring(f.Time:GetText()))
    local kept = #farm.history
    f.Reset:Click()
    assert(not Asked(), "nothing is lost: no question")
    RunPending()
    local zero = Farm.Summary()
    assert(farm.blank == true and zero.total == 0 and zero.money == 0 and zero.items == 0 and zero.elapsed == 0
      and zero.start == nil and #zero.rows == 0 and zero.state == "waiting", "Reset: the page is at zero")
    assert(#farm.history == kept, "the history keeps the last session")
    assert(f.Time:GetText() == "0:00" and f.Total.Value:GetText() == ns.Util.FormatMoney(0) and #f.List.data == 0,
      "zeros on the page, the stopwatch at 0:00: " .. tostring(f.Time:GetText()) .. " " .. tostring(f.Total.Value:GetText()))
    assert(f.Where:GetText():find(L["FARM_WHERE_WAITING"], 1, true), "and when the clock starts: " .. tostring(f.Where:GetText()))
    assert(not f.Reset:IsEnabled(), "nothing left to clear: Reset is off")
    Farm.Reset()
    assert(farm.blank == true and #farm.history == kept, "Reset again: nothing more")
    -- The next loot starts a session: the page is that session's, and the clock runs.
    FireGameEvent("CHAT_MSG_LOOT", "You receive loot: " .. link .. "x2.")
    RunPending()
    assert(farm.blank == nil and Farm.Summary().live and f.Reset:IsEnabled() and f.End:IsEnabled(), "a new session: live again")
    Farm.Current().s = time() - 75
    View.Refresh()
    assert(f.Time:GetText() == "1:15", "the stopwatch of the session going on: " .. tostring(f.Time:GetText()))
    -- Pause from the window: the stopwatch stays at 1:15, the session is still on the page; Resume goes on.
    f.Toggle:Click()
    RunPending()
    assert(Farm.IsPaused() and Farm.Current() and f.State.Text:GetText() == L["FARM_STATE_PAUSED"]
      and f.Time:GetText() == "1:15" and f.Toggle:GetText() == L["FARM_RESUME"] and f.End:IsEnabled() and #f.List.data == 1,
      "paused: the stopwatch stopped, the session still shows")
    f.Toggle:Click()
    RunPending()
    assert(not Farm.IsPaused() and f.State.Text:GetText() == L["FARM_STATE_RUNNING"] and f.Time:GetText() == "1:15",
      "resumed: it goes on from 1:15")
    -- It ends: the page shows it as the last session (a session is never hidden by an older Reset).
    Farm.End()
    RunPending()
    assert(#farm.history == kept + 1 and not Farm.Summary().live and Farm.Summary().start == farm.history[1].s
      and f.Time:GetText() == View.Clock(Farm.Summary().elapsed), "ended: shown as the last session")
    table.remove(farm.history, 1)
    View.Refresh()
  end
  View.Show("history")
  RunPending()
  assert(f.HistoryPane:IsShown() and not f.SessionPane:IsShown(), "the History page")
  assert(f.HistoryList.data and #f.HistoryList.data == 3 and f.HistoryList.data[1].start == farm.history[1].s, "every session, the newest first")
  assert(f.HistoryCount:GetText():find("3", 1, true), "the totals of the week")
  f.Toggle:Click()
  RunPending()
  assert(Farm.IsPaused() and f.Toggle:GetText() == L["FARM_RESUME"], "Pause from the window")
  f.Toggle:Click()
  RunPending()
  assert(not Farm.IsPaused() and f.Toggle:GetText() == L["FARM_PAUSE"], "Resume from the window")
  -- Reset: asked first, then the session going on is thrown away (never in the history).
  FireGameEvent("CHAT_MSG_LOOT", "You receive loot: " .. link .. "x2.")
  View.Show("session")
  RunPending()
  assert(f.State.Text:GetText() == L["FARM_STATE_RUNNING"] and f.End:IsEnabled(), "a session going on")
  f.Reset:Click()
  assert(Asked(), "reset asks first")
  AnswerYes()
  assert(Farm.Current() == nil and #farm.history == 3, "reset: thrown away")
  RunPending()
  assert(Farm.Summary().total == 0 and f.Time:GetText() == "0:00" and #f.List.data == 0 and not f.Reset:IsEnabled(),
    "and the page is at zero, not at the session before")
  f.Fold:Click()
  assert(f.compact and not f.Body:IsShown() and AUCTIONDETONATOR_CONFIG.farmCompact == true, "folded: the top only")
  f.Fold:Click()
  assert(not f.compact and f.Body:IsShown(), "unfolded")
  -- The login: a session left more than 5 minutes ago ended at its last gain; a newer one goes on.
  Farm.AddItem(2589, 1)
  Farm.Current().s, Farm.Current().l = time() - 1000, time() - 400
  ns.Events.Fire("Enabled")
  RunPending()
  assert(Farm.Current() == nil and #farm.history == 4 and math.abs(farm.history[1].e - (time() - 400)) <= 1, "login: the old session ended")
  Farm.AddItem(2589, 1)
  Farm.Current().l = time() - 10
  ns.Events.Fire("Enabled")
  RunPending()
  assert(Farm.Current(), "login: a fresh session goes on")
  Farm.Reset()
  -- The history keeps the last 100 sessions.
  for i = 1, Farm.KEEP + 5 do
    farm.history[#farm.history + 1] = { s = t0 - i * 7200, e = t0 - i * 7200 + 600, money = 1, value = 0, units = 0, items = {} }
  end
  Farm.AddItem(2589, 1)
  Farm.Current().s = time() - 120
  Farm.End()
  assert(#farm.history == Farm.KEEP, "the last 100 only")
  farm.history = {}
  -- A valuable drop: a notice at the top of the screen (and a sound).
  local alerted
  ns.Events.On("FarmValuableLoot", function(id, n, v)
    alerted = { id = id, n = n, v = v }
  end)
  AUCTIONDETONATOR_CONFIG.farmAlert = 1
  FireGameEvent("CHAT_MSG_LOOT", "You receive loot: " .. link .. "x2.")
  assert(alerted and alerted.id == 2589 and alerted.n == 2 and alerted.v == linen.value * 2, "a valuable drop")
  assert(View.Toast():IsShown() and View.Toast().Value:GetText() ~= "", "the notice shows")
  View.Toast():Click()
  assert(not View.Toast():IsShown() and f:IsShown(), "a click on it opens the tracker")
  alerted = nil
  AUCTIONDETONATOR_CONFIG.farmAlert = 0
  FireGameEvent("CHAT_MSG_LOOT", "You receive loot: " .. link .. "x2.")
  assert(alerted == nil, "the alert off: no notice")
  AUCTIONDETONATOR_CONFIG.farmAlert = nil
  -- A dungeon: the world session waits, the dungeon gets its own, and the world session comes back.
  Farm.Reset()
  farm.history = {}
  ns.Account.Store().instances = nil
  local realInstance, realInfo, realDead = IsInInstance, GetInstanceInfo, UnitIsDeadOrGhost
  local inside = false
  IsInInstance = function()
    if inside then
      return true, "party"
    end
    return false, "none"
  end
  GetInstanceInfo = function()
    return inside and "The Deadmines" or "Kalimdor", inside and "party" or "none"
  end
  FireGameEvent("PLAYER_ENTERING_WORLD")
  Farm.AddItem(2589, 4)
  local world = Farm.Current()
  world.s = time() - 600
  local worldStart = world.s
  inside = true
  FireGameEvent("PLAYER_ENTERING_WORLD")
  assert(Farm.Current() == nil and Farm.Record().parked == world, "into a dungeon: the world session waits")
  assert(Farm.Instances().count == 1, "a new dungeon counts")
  Farm.AddMoney(3000)
  local run = Farm.Current()
  assert(run and run.dungeon == "The Deadmines", "the dungeon's own session")
  run.s = time() - 900
  -- Released in the dungeon and running back: still the same run.
  UnitIsDeadOrGhost = function() return true end
  inside = false
  FireGameEvent("PLAYER_ENTERING_WORLD")
  assert(Farm.Current() == run and Farm.Record().place == "The Deadmines", "a ghost outside: the same run")
  UnitIsDeadOrGhost = function() return false end
  FireGameEvent("PLAYER_ENTERING_WORLD")
  assert(farm.history[1].zone == "The Deadmines" and farm.history[1].dungeon and farm.history[1].inside, "the run in the history")
  assert(Farm.Current() == world and Farm.Record().parked == nil and world.s >= worldStart, "out: the world session goes on")
  -- The same dungeon again does not count; after a reset it does.
  inside = true
  FireGameEvent("PLAYER_ENTERING_WORLD")
  assert(Farm.Instances().count == 1, "the same dungeon again: not counted")
  inside = false
  FireGameEvent("PLAYER_ENTERING_WORLD")
  FireGameEvent("CHAT_MSG_SYSTEM", "The Deadmines has been reset.")
  inside = true
  FireGameEvent("PLAYER_ENTERING_WORLD")
  assert(Farm.Instances().count == 2, "after a reset: a new dungeon")
  inside = false
  FireGameEvent("PLAYER_ENTERING_WORLD")
  -- The limit: 5 an hour, and when the next one is allowed.
  local log = ns.Account.Store().instances
  for i = 1, 3 do
    log.entries[#log.entries + 1] = { t = time() - 100 + i, name = "Dungeon " .. i, char = "other" }
  end
  local inst = Farm.Instances()
  assert(inst.count == 5 and inst.nextFree and inst.nextFree > time(), "at the limit: the time of the next one")
  log.entries[1].t = time() - 3601
  assert(Farm.Instances().count == 4, "an hour later it does not count")
  View.Show("session")
  RunPending()
  assert(f.Inst:IsShown() and f.Inst.Text:GetText():find("4/5", 1, true), "the count on the window")
  IsInInstance, GetInstanceInfo, UnitIsDeadOrGhost = realInstance, realInfo, realDead
  -- Zones: the history summed by zone, the best gold an hour first.
  Farm.End()
  local zones = Farm.Zones()
  assert(#zones == 2 and zones[1].perHour >= zones[2].perHour, "two zones, the best first")
  View.Show("zones")
  RunPending()
  assert(f.ZonesPane:IsShown() and #f.ZoneList.data == 2, "the Zones page")
  ns.Account.Store().instances = nil
  farm.history = {}
  -- /adeto farm and the Feature Toggle (off: nothing counts).
  f:Hide()
  assert(AUCTIONDETONATOR_CONFIG.farmShown == false, "closed: it stays closed after a /reload")
  SlashCmdList["AUCTIONDETONATOR"]("farm")
  assert(f:IsShown() and AUCTIONDETONATOR_CONFIG.farmShown == true, "/adeto farm opens it")
  ns.Features.Set("farm", false)
  assert(not f:IsShown(), "turned off: it closes")
  FireGameEvent("CHAT_MSG_LOOT", "You receive loot: " .. link .. "x2.")
  assert(Farm.Current() == nil, "turned off: nothing counts")
  ns.Features.Set("farm", true)
  Farm.Reset()
  -- The tooltip: a small icon to the left of each disenchant material.
  assert(ns.Tooltip.Icon(2589):find("^|T"), "an item icon")
  assert(ns.Tooltip.Icon(nil) == "", "no item, no icon")
end)()

step("hourly patterns: the same numbers as the Companion's engine, the realm's clock and reset")
;(function()
  local Hourly, Realm = ns.Hourly, ns.Realm
  assert(Hourly and Realm, "the engine and the realm clock are loaded")
  -- The shared cases: written by packages/shared/test/hourly.test.ts, read here. Same input, same output.
  local json = dofile("tools/json.lua")
  local file = json.readFile("packages/shared/test/fixtures/hourly-cases.json")
  local function close(a, b, what)
    if a == json.null or b == json.null or a == nil or b == nil then
      local an = a == nil or a == json.null or a ~= a
      local bn = b == nil or b == json.null or b ~= b
      assert(an and bn, what .. ": " .. tostring(a) .. " vs " .. tostring(b))
      return
    end
    assert(math.abs(a - b) <= 1e-9 * math.max(1, math.abs(b)), what .. ": " .. tostring(a) .. " vs " .. tostring(b))
  end
  assert(#file.cases >= 4, "the cases file has the cases")
  for _, case in ipairs(file.cases) do
    local points = {}
    for i, p in ipairs(case.points) do
      points[i] = { t = p[1], v = p[2] }
    end
    local anchor = case.anchor ~= json.null and case.anchor or nil
    local got = Hourly.Pattern(points, { offset = function() return case.offset end, reset = Hourly.RESETS[case.reset], resetAnchor = anchor })
    local want = case.expect
    local name = case.name
    assert(got.readings == want.readings, name .. ": readings " .. got.readings .. " vs " .. want.readings)
    assert(got.weekReadings == want.weekReadings, name .. ": week readings " .. got.weekReadings .. " vs " .. want.weekReadings)
    assert(got.weeks == want.weeks, name .. ": weeks")
    assert(got.gate == want.gate, name .. ": gate " .. got.gate .. " vs " .. want.gate)
    close(got.spread, want.spread, name .. ": spread")
    assert(got.resetUp == want.resetUp, name .. ": resets up")
    for h = 1, 24 do
      local s, w = got.hours[h], want.hours[h]
      assert(s.n == w[1], name .. ": hour " .. h .. " n")
      close(s.median, w[2], name .. ": hour " .. h .. " median")
      close(s.q10, w[3], name .. ": q10")
      close(s.q25, w[4], name .. ": q25")
      close(s.q75, w[5], name .. ": q75")
      close(s.q90, w[6], name .. ": q90")
    end
    for d = 1, 7 do
      assert(got.weekdays[d].n == want.weekdays[d][1], name .. ": weekday n")
      close(got.weekdays[d].median, want.weekdays[d][2], name .. ": weekday median")
      for h = 1, 24 do
        local c, w = got.grid[d][h], want.grid[d][h]
        assert(c.n == w[1] and (c.thin and 1 or 0) == w[3], name .. ": cell n")
        close(c.value, w[2], name .. ": cell " .. d .. "," .. h)
      end
    end
    for _, key in ipairs({ "cheapest", "dearest" }) do
      local g, w = got[key], want[key]
      if w == json.null then
        assert(g == nil, name .. ": no " .. key)
      else
        assert(g.start == w[1] and g.weeksAgree == w[3] and g.weeksTotal == w[4], name .. ": " .. key)
        close(g.dev, w[2], name .. ": " .. key .. " dev")
      end
    end
    assert(#got.resets == #want.resets, name .. ": resets " .. #got.resets .. " vs " .. #want.resets)
    for i, r in ipairs(got.resets) do
      local w = want.resets[i]
      assert(r.t == w[1], name .. ": reset time")
      close(r.change, w[2], name .. ": reset change")
      close(r.usual, w[3], name .. ": reset usual")
      close(r.effect, w[4], name .. ": reset effect")
    end
  end
  -- The helpers.
  assert(Hourly.Median({ 3, 1, 2 }) == 2 and Hourly.Median({ 4, 1, 3, 2 }) == 2.5, "median")
  local h, w = Hourly.LocalSlot(1796092200, -10800) -- Tue 01/12/2026 02:30 UTC
  assert(h == 23 and w == 1, "Monday 23h in UTC-3")
  assert(Hourly.ResetBefore(1796205600, Hourly.RESETS.us) == 1796137200, "the last US reset (Tue 15:00 UTC)")
  local series = { t0 = 1796090400, step = 3600, n = 4, values = { 0, 120, 0, 130 } }
  local pts = Hourly.FromSeries(series)
  assert(#pts == 2 and pts[1].t == 1796094000 and pts[2].v == 130, "the Companion's hours as points")
  assert(Realm.DaysFromCivil(1970, 1, 1) == 0 and Realm.DaysFromCivil(2026, 12, 1) == 20788, "days from a date")
  -- Summer time of a US and an EU realm: the same moments as the TypeScript test.
  local H = 3600
  local pst = -8 * H
  assert(Hourly.DstShift("us", 1782907200, pst) == H, "US July: summer time") -- 2026-07-01 12:00 UTC
  assert(Hourly.DstShift("us", 1796126400, pst) == 0, "US December: none") -- 2026-12-01 12:00 UTC
  assert(Hourly.DstShift("us", 1772963940, pst) == 0, "US 08/03 01:59 PST") -- 2026-03-08 09:59 UTC
  assert(Hourly.DstShift("us", 1772964000, pst) == H, "US 08/03 02:00 PST") -- 2026-03-08 10:00 UTC
  assert(Hourly.DstShift("us", 1793523540, pst) == H, "US 01/11 01:59 PDT") -- 2026-11-01 08:59 UTC
  assert(Hourly.DstShift("us", 1793523600, pst) == 0, "US 01/11 02:00 PDT") -- 2026-11-01 09:00 UTC
  assert(Hourly.DstShift("eu", 1774745940, H) == 0, "EU 29/03 00:59 UTC") -- 2026-03-29 00:59 UTC
  assert(Hourly.DstShift("eu", 1774746000, H) == H, "EU 29/03 01:00 UTC")
  assert(Hourly.DstShift("eu", 1792890000, H) == 0, "EU 25/10 01:00 UTC")
  assert(Hourly.DstShift("us", 1782907200, 10 * H) == 0, "an Oceanic realm: none")
  assert(Hourly.DstShift("kr", 1782907200, 9 * H) == 0, "Korea: none")
  -- The realm's clock and reset, read from the game.
  local savedDT, savedServer, savedRealm = rawget(_G, "C_DateAndTime"), rawget(_G, "GetServerTime"), GetRealmName
  local now = 1796205600 -- Wed 02/12/2026 10:00 UTC
  GetServerTime = function() return now end
  GetRealmName = function() return "Test Realm" end
  C_DateAndTime = {
    GetCurrentCalendarTime = function() return { year = 2026, month = 12, monthDay = 2, hour = 2, minute = 0 } end, -- UTC-8
    GetSecondsUntilWeeklyReset = function() return 6 * 86400 + 5 * 3600 + 7 end, -- next Tue 15:00 UTC
  }
  local record = Realm.Read()
  assert(record.offset == -8 * 3600, "the realm's clock: UTC-8")
  assert(record.reset == 1796742000, "the next reset, to the minute")
  assert(AUCTIONDETONATOR_ACCOUNT.realms["Test Realm"] == record, "kept for the Companion")
  local opts = Realm.EngineOptions()
  assert(opts.resetAnchor == record.reset and opts.reset == (Hourly.RESETS[Realm.Region()] or Hourly.RESETS.us), "the engine uses the real reset")
  assert(Realm.Offset(now) == Hourly.PcOffset(now), "the PC's clock by default")
  AUCTIONDETONATOR_CONFIG.hourlyClock = "realm"
  assert(Realm.Offset(now) == -8 * 3600, "the realm's clock as an option")
  record.region = "us"
  assert(Realm.Offset(1782907200) == -7 * 3600, "read in December, a July hour is in summer time")
  assert(Realm.Offset(now) == -8 * 3600, "and a December one is not")
  -- A clock that answers zeros early in the login is no answer.
  C_DateAndTime.GetCurrentCalendarTime = function() return { year = 0, month = 0, monthDay = 0, hour = 0, minute = 0 } end
  assert(Realm.ReadOffset(now) == nil, "zeros: no offset")
  C_DateAndTime.GetCurrentCalendarTime = function() return { year = 2026, month = 12, monthDay = 4, hour = 2, minute = 0 } end
  assert(Realm.ReadOffset(now) == nil, "two days off: no offset")
  AUCTIONDETONATOR_CONFIG.hourlyClock = nil
  -- A game without those calls keeps nothing and breaks nothing.
  C_DateAndTime = {}
  GetRealmName = function() return "Other Realm" end
  local bare = Realm.Read()
  assert(bare.offset == nil and bare.reset == nil and Realm.EngineOptions().resetAnchor == nil, "no calls: nothing kept")
  C_DateAndTime, GetServerTime, GetRealmName = savedDT, savedServer, savedRealm
  AUCTIONDETONATOR_ACCOUNT.realms = nil
end)()

step("hourly charts in the game: Hours, the week's map, 7d·h, the reset, the Buy cards, the tooltip, vs hour")
;(function()
  local L, PC, IH = ns.L, ns.PriceChart, ns.ItemHours
  local saved = {
    data = AUCTIONDETONATOR_DATA, mode = AUCTIONDETONATOR_CONFIG.dataMode,
    share = AUCTIONDETONATOR_CONFIG.communityShare, days = AUCTIONDETONATOR_CONFIG.chartDays,
    style = AUCTIONDETONATOR_CONFIG.chartStyle, view = AUCTIONDETONATOR_CONFIG.chartHoursView,
  }
  ns.Companion.SetMode("shared")
  local function B36(n)
    local digits, out = "0123456789abcdefghijklmnopqrstuvwxyz", ""
    while n > 0 do
      local r = n % 36
      out = digits:sub(r + 1, r + 1) .. out
      n = math.floor(n / 36)
    end
    return out
  end
  -- 30 days of an item that is 12% cheaper at 04-07h and 9% dearer at 19-22h (on the chart's clock),
  -- and 12% dearer the day after each weekly reset.
  local ITEM = 888001
  local hour0 = math.floor(time() / 3600) * 3600 - 719 * 3600
  local options = ns.Realm.EngineOptions()
  local tokens = {}
  for i = 0, 719 do
    local t = hour0 + i * 3600
    local h = ns.Hourly.LocalSlot(t, ns.Realm.Offset(t))
    local v = 10000 + (math.floor(i / 24) % 3) * 30
    if h >= 4 and h <= 6 then
      v = v * 0.88
    elseif h >= 19 and h <= 21 then
      v = v * 1.09
    end
    if t - ns.Hourly.ResetBefore(t, options.reset, options.resetAnchor) < 24 * 3600 then
      v = v * 1.12
    end
    tokens[#tokens + 1] = B36(math.floor(v))
  end
  AUCTIONDETONATOR_DATA = { version = ns.Companion.DATA_VERSION, markets = {} } -- what the Companion writes
  AUCTIONDETONATOR_DATA.history = { [ns.Compat.GetMarketKey()] = { t0 = hour0, step = 3600, n = 720,
    items = { [ITEM] = table.concat(tokens, ",") } } }
  IH.Forget()

  -- The pattern, worked out once (the shared engine).
  local entry = IH.Of(ITEM)
  assert(entry and entry.pattern.weeks >= 2, "weeks of hours")
  assert(IH.Steady(entry), "a steady pattern: " .. entry.pattern.gate)
  local cheap, dear = entry.pattern.cheapest, entry.pattern.dearest
  assert(cheap.start == 4 and dear.start == 19, "cheapest 04-07h, dearest 19-22h: " .. cheap.start .. ", " .. dear.start)
  assert(IH.Of(ITEM) == entry, "worked out once")
  assert(IH.Range(4) == "04\226\128\14707h" and IH.PctText(math.log(0.91)) == "\226\136\1469%"
    and IH.PctText(math.log(1.06)) == "+6%" and IH.Tone(math.log(1.01)) == "usual", "the words")
  local effect, agree, total = IH.SteadyReset(entry)
  assert(effect and effect > 0.05 and agree == total and total >= 3, "the reset raises the price every week")
  assert(IH.Of(888002) == nil and IH.Peek(888002) == nil, "an item without hours: nothing")
  -- Another clock: worked out again.
  AUCTIONDETONATOR_CONFIG.hourlyClock = "pc"
  ns.Config.Set("hourlyClock", "pc")
  assert(IH.Of(ITEM) ~= entry, "another clock: worked out again")
  entry = IH.Of(ITEM)
  -- A list asks with Peek: a few items a frame, then "ItemHoursReady".
  IH.Forget()
  local ready = false
  ns.Events.On("ItemHoursReady", function()
    ready = true
  end)
  local got, pending = IH.Peek(ITEM)
  assert(got == nil and pending == true, "not ready yet: being worked out")
  RunUpdates(5)
  assert(ready and IH.Peek(ITEM) ~= nil, "ready a frame later, and said so")
  entry = IH.Of(ITEM)

  local function Texts(c)
    local all = {}
    for _, pool in pairs(c.pools) do
      for i = 1, pool.used do
        local t = pool[i].GetText and pool[i]:GetText()
        if t and t ~= "" then
          all[#all + 1] = t
        end
      end
    end
    return table.concat(all, " | ")
  end
  local chart = PC.Create(UIParent, 600, 136)
  chart.IsVisible = function() return true end
  chart.allowMap = true
  chart.Styles:SetWidth(800) -- the mock counts every byte of "–" and "·" as a letter: wider than the game
  PC.AddKpis(chart)
  ns.Config.Set("chartStyle", "classic")
  ns.Config.Set("chartDays", 7)
  chart:SetItem(ITEM)

  -- A8: on the 7 days, the reset's dashes and what it does.
  assert(chart.RangeButtons[PC.WEEK]:IsShown() and chart.RangeButtons[PC.WEEK].Text:GetText() == L["RANGE_WEEK_HOURS"],
    "7d·h for an item with hours")
  local resetText = string.format(L["CHART_RESET_X"], IH.PctText(entry.resetEffect), entry.pattern.resetUp, entry.resetTotal)
  assert(Texts(chart):find(resetText, 1, true), "the reset in the legend: " .. Texts(chart))
  -- A9: the two cards next to the view pills.
  assert(chart.Kpis.Buy:IsShown() and chart.Kpis.Post:IsShown(), "the two cards")
  assert(chart.Kpis.Buy.Text:GetText():find(string.format(L["HOURS_KPI_BUY"], IH.Range(4), IH.PctText(cheap.dev)), 1, true),
    "Buy ~04-07h")
  assert(chart.Kpis.Post.Text:GetText():find(string.format(L["HOURS_KPI_POST"], IH.Range(19), IH.PctText(dear.dev)), 1, true),
    "Post ~19-22h")
  assert(chart.Kpis.Buy.tipText:find(cheap.weeksAgree .. "", 1, true), "the tip says in how many weeks")
  chart.Styles:SetWidth(330)
  PC.UpdateKpis(chart)
  assert(not chart.Kpis.Post:IsShown(), "little room: the Post card gives way, never over the pills")
  chart.Styles:SetWidth(200)
  PC.UpdateKpis(chart)
  assert(not chart.Kpis.Buy:IsShown() and not chart.Kpis.Post:IsShown(), "no room: no card")
  chart.Styles:SetWidth(800)

  -- A1 + A2: 7d·h, a week hour by hour, the days and the reset; the arrows and Shift + wheel.
  chart.RangeButtons[PC.WEEK]:Click()
  assert(AUCTIONDETONATOR_CONFIG.chartDays == PC.WEEK, "7d·h picked")
  assert(#chart.hitPoints >= 160 and #chart.hitPoints <= 169, "an hour a point: " .. #chart.hitPoints)
  assert(chart.Pager.Prev:IsShown() and chart.Pager.Next:IsShown() and not chart.Pager.Next:IsEnabled()
    and chart.Pager.Prev:IsEnabled(), "this week: back yes, forward no")
  assert(chart.legendLeft and chart.legendLeft > chart.padLeft, "the legend after the arrows")
  assert(Texts(chart):find(L["CHART_LEGEND_RESET"], 1, true) or Texts(chart):find(resetText, 1, true), "the reset in the week")
  assert(Texts(chart):find(IH.DayName(1), 1, true) and Texts(chart):find(IH.DayName(5), 1, true), "the days under the week")
  local firstWeek = chart.NowLabel:GetText()
  chart.Pager.Prev:Click()
  assert(chart.weekBack == 1 and chart.NowLabel:GetText() ~= firstWeek and chart.Pager.Next:IsEnabled(), "the week before")
  IsShiftKeyDown = function() return true end
  chart.Hover:Fire("OnMouseWheel", -1)
  assert(chart.weekBack == 0, "Shift + wheel down: the week after")
  IsShiftKeyDown = function() return false end
  chart.Hover:Fire("OnMouseWheel", 1)
  assert(chart.weekBack == 0, "the wheel alone does nothing")
  for _ = 1, 10 do
    chart.Pager.Prev:Click()
  end
  assert(chart.weekBack == chart.weekMost and chart.weekMost >= 3 and not chart.Pager.Prev:IsEnabled(), "never past the oldest hour")
  local point = chart.hitPoints[#chart.hitPoints]
  assert(point.lines and point.lines[2][1] == ns.Util.FormatMoney(entry.points[#entry.points - chart.weekBack * 168].v)
    or point.lines, "each hour's tooltip says its price")
  chart.weekBack = 0

  -- A3: the Hours view, 24 bars (the day), with the cheapest and dearest windows in words.
  ns.Config.Set("chartHoursView", "day")
  chart.StyleButtons.hours:Click()
  assert(AUCTIONDETONATOR_CONFIG.chartStyle == "hours" and chart.Title:GetText() == L["CHART_TITLE_HOURS"], "Hours picked")
  for _, button in pairs(chart.RangeButtons) do
    assert(not button:IsShown(), "no range pills in Hours")
  end
  assert(chart.HourPills.Day:IsShown() and chart.HourPills.Map:IsShown(), "a wide chart: 24h and 7x24")
  assert(#chart.hitPoints == 24, "24 bars")
  assert(chart.NowLabel:GetText():find(IH.Range(4), 1, true) and chart.NowLabel:GetText():find(IH.Range(19), 1, true),
    "cheapest and dearest in words")
  assert(chart.hitPoints[5].lines[2][1] == string.format(L["HOURS_TIP_DAY"], IH.PctText(entry.pattern.hours[5].median)),
    "04h: against the day's price")
  local blue = ns.Widgets.COLORS.cheaper
  assert(chart.hitPoints[5].lines[2][2] == blue[1], "04h is blue")
  assert(Texts(chart):find(L["CHART_LEGEND_CHEAPER"], 1, true) and Texts(chart):find(L["CHART_LEGEND_DEARER"], 1, true),
    "the legend says which colour is which")
  -- A4: the week's map, a row per day starting at the reset's day.
  chart.HourPills.Map:Click()
  assert(AUCTIONDETONATOR_CONFIG.chartHoursView == "map" and #chart.hitPoints == 7 * 24, "the 7 x 24 map")
  local _, resetDay = IH.Slot(entry.pattern.resets[#entry.pattern.resets].t)
  assert(chart.hitPoints[1].lines[1][1]:find(IH.DayName(resetDay), 1, true), "the first row is the reset's day")
  assert(Texts(chart):find(L["CHART_LEGEND_RESET_DAY"], 1, true), "and the legend says so")
  -- Phase 6: the map from the house's 13 weeks (the Companion sends it once it has more weeks than the
  -- game's 30 days). Sunday 03:00 UTC is 10% cheaper in 13 weeks; Sunday 05:00 UTC has no value.
  do
    local market = ns.Compat.GetMarketKey()
    local cells, counts = {}, {}
    for c = 0, 167 do
      cells[c + 1] = c == 3 and "L" or (c == 5 and "." or "V")
      counts[c + 1] = c == 5 and "0" or "d"
    end
    AUCTIONDETONATOR_DATA.grid = { [market] = { t = time(), weeks = 13,
      items = { [ITEM] = table.concat(cells) .. table.concat(counts) } } }
    IH.Forget()
    local long = IH.Of(ITEM)
    assert(long.longWeeks == 13, "the map from 13 weeks")
    local shift = math.floor(ns.Realm.Offset(time()) / 3600 + 0.5)
    local function Cell(grid, utc)
      local i = (utc + shift) % 168
      return grid[math.floor(i / 24) + 1][i % 24 + 1]
    end
    local c3 = Cell(long.pattern.grid, 3)
    assert(c3.n == 13 and not c3.thin and math.abs(c3.raw + 0.10) < 1e-9, "Sunday 03h UTC, moved to the chart's clock")
    assert(Cell(long.pattern.grid, 5).n == Cell(entry.pattern.grid, 5).n
      and math.abs(Cell(long.pattern.grid, 5).value - Cell(entry.pattern.grid, 5).value) < 1e-9, "a cell without a value keeps the 30 days'")
    assert(Cell(long.pattern.grid, 4).n == 13 and math.abs(Cell(long.pattern.grid, 4).raw) < 1e-9, "the usual hours: 0")
    PC.Draw(chart)
    assert(chart.Title:GetText() == string.format(L["HOURS_MAP_WEEKS"], 13), "the title says 13 weeks")
    local weeksLine = false
    for _, hit in ipairs(chart.hitPoints) do
      if hit.lines[3] and hit.lines[3][1] == string.format(L["HOURS_TIP_WEEKS"], 13) then
        weeksLine = true
      end
    end
    assert(weeksLine, "the square's tooltip says the weeks")
    assert(ns.Companion.LongGrid(888002) == nil, "an item without a grid: nothing")
    AUCTIONDETONATOR_DATA.grid[market].weeks = 1
    IH.Forget()
    assert(IH.Of(ITEM).longWeeks == nil, "fewer weeks than the 30 days: the 30 days' map")
    AUCTIONDETONATOR_DATA.grid[market].items[ITEM] = "bad"
    assert(ns.Companion.LongGrid(ITEM) == nil, "a broken text: nothing")
    AUCTIONDETONATOR_DATA.grid = nil
    IH.Forget()
    entry = IH.Of(ITEM)
    PC.Draw(chart)
    assert(chart.Title:GetText() == L["CHART_TITLE_HOURS"], "no grid: the 30 days")
  end
  -- A narrow chart (the Sell column): the 24 bars, no map pills.
  chart:SetWidth(300)
  PC.Draw(chart)
  assert(#chart.hitPoints == 24 and not chart.HourPills.Map:IsShown(), "narrow: the bars")
  chart:SetWidth(600)
  -- An item with no hours: a plain sentence, no Companion talk.
  chart:SetItem(888002)
  assert(chart.Empty:GetText() == L["HOURS_NONE"] and not L["HOURS_NONE"]:find("Companion"), "no hours: says so")
  assert(not chart.Kpis.Buy:IsShown(), "no cards without a pattern")
  -- No pattern yet: the gate's words over the bars, no cards.
  for key, text in pairs({ HOURS_GATE_WEEKS = "few-weeks", HOURS_GATE_SMALL = "small", HOURS_GATE_MIXED = "inconsistent" }) do
    assert(IH.GateText({ pattern = { gate = text } }) == L[key], "the gate in words: " .. text)
  end
  chart:SetItem(ITEM)
  ns.Config.Set("chartStyle", "classic")
  ns.Config.Set("chartDays", 30)
  PC.Draw(chart)
  assert(Texts(chart):find(resetText, 1, true), "the reset on the 30 days too")

  -- A6: two lines in the item tooltip, with their own switch.
  local lines = ns.Tooltip.BuildLines(ITEM, 1, true, false, ITEM)
  local function Has(left)
    for _, line in ipairs(lines) do
      if line[1] == left then
        return line[2]
      end
    end
  end
  assert(Has(L["TT_HOURS_CHEAPEST"]) and Has(L["TT_HOURS_CHEAPEST"]):find(IH.Range(4), 1, true), "cheapest at 04-07h")
  assert(Has(L["TT_HOURS_RESET"]) == string.format(L["TT_HOURS_RESET_X"], IH.PctText(effect), agree, total), "after the reset")
  ns.Config.Set("tooltipHourly", false)
  lines = ns.Tooltip.BuildLines(ITEM, 1, true, false, ITEM)
  assert(not Has(L["TT_HOURS_CHEAPEST"]) and not Has(L["TT_HOURS_RESET"]), "switched off: no hour lines")
  ns.Config.Set("tooltipHourly", true)
  lines = ns.Tooltip.BuildLines(888002, 1, true, false, 888002)
  assert(not Has(L["TT_HOURS_CHEAPEST"]), "no hours, no lines")
  local feature
  for _, f in ipairs(ns.Features.LIST) do
    if f.id == "tooltipHourly" then
      feature = f
    end
  end
  assert(feature and feature.key == "tooltipHourly" and L[feature.label] and L["FEAT_TOOLTIPHOURLY_TIP"], "in the Feature Toggle")

  -- A7: the Buy list's "vs hour": worked out a few items a frame ("..." until then), then the price now
  -- against the usual price of this hour, in its colour.
  local results = buyFrame.Results
  IH.Forget()
  results:SetData({ { itemID = ITEM, itemKey = { itemID = ITEM, itemLevel = 0, itemSuffix = 0 }, minPrice = 10000,
    totalQuantity = 3 } })
  assert(results.rows[1].Hour:GetText():find("...", 1, true), "being worked out: ...")
  RunUpdates(5)
  results:Refresh() -- the screen is hidden here: shown, "ItemHoursReady" refreshes it
  entry = IH.Of(ITEM)
  local dev = entry.now.dev
  local cell = results.rows[1].Hour:GetText()
  if IH.Tone(dev) == "usual" then
    assert(cell:find(L["HOURS_USUAL_SHORT"], 1, true), "the usual price now: " .. cell)
  else
    assert(cell:find(IH.PctText(dev), 1, true), "the price now against this hour: " .. cell)
  end
  results:SetData({ { itemID = 888002, itemKey = { itemID = 888002, itemLevel = 0, itemSuffix = 0 }, minPrice = 10000,
    totalQuantity = 3 } })
  assert(results.rows[1].Hour:GetText():find("\226\128\148", 1, true), "no hours: a dash")
  results:SetData({})

  -- Phase 5: the Opportunities tab. The Companion picks the items (D.flips: item, units gone a day);
  -- the hours, prices and profit are worked out here, on the game's clock.
  local market = ns.Compat.GetMarketKey()
  AUCTIONDETONATOR_DATA.flips = { [market] = { t = time() - 7200, items = { { ITEM, 30 }, { 888002, 10 }, { 0, 5 },
    { 888003, 0 } } } }
  local flips = ns.Companion.Flips()
  assert(flips and #flips.items == 2 and flips.items[1].itemID == ITEM and flips.items[1].perDay == 30,
    "the list of the data addon, broken rows left out")
  local HF = ns.HourFlipTab
  if not HF.frame then
    HF.Create(UIParent)
  end
  HF.frame.IsVisible = function() return true end
  IH.Forget()
  HF.Refresh()
  assert(HF.frame.Status:GetText() == string.format(L["HFLIP_WORKING"], 1), "being worked out: said so")
  RunUpdates(5) -- "ItemHoursReady" refreshes the list
  assert(#HF.frame.rows == 1, "only the item with a steady pattern")
  local row = HF.frame.rows[1]
  local f = row.flip
  local deposit = ns.Compat.EstimateDeposit(ITEM, 1, 1) or 0
  assert(f.buyStart == 4 and f.sellStart == 19 and f.agree >= 2 and f.agree <= f.total, "the cheap and dear hours")
  assert(f.buy < f.sell and f.profit == math.floor(f.sell * (1 - ns.Compat.AH_CUT) - deposit - f.buy) and f.profit > 0,
    "the profit after the cut and the deposit")
  assert(f.spread > 0.15 and f.spread < 0.35, "the swing: " .. f.spread)
  local listRow = HF.frame.List.rows[1]
  assert(listRow.Buy:GetText():find(IH.Range(4), 1, true) and listRow.Sell:GetText():find(IH.Range(19), 1, true),
    "the hours in the row")
  assert(listRow.PerDay:GetText() == "30" and listRow.Weeks:GetText() == f.agree .. "/" .. f.total, "gone a day and weeks")
  assert(HF.frame.Status:GetText() == string.format(L["HFLIP_STATUS"], ns.Util.FormatAge(7200)), "how old the list is")
  assert(not HF.frame.Empty:IsShown(), "a list: no empty box")
  -- A click opens the item in Buy.
  local opened
  local realOpen = ns.BuyTab.OpenItem
  ns.BuyTab.OpenItem = function(_, itemID)
    opened = itemID
  end
  listRow:Click()
  ns.BuyTab.OpenItem = realOpen
  assert(opened == ITEM, "a click opens the item in Buy")
  -- The neutral auction house keeps more.
  local realKey = ns.Compat.GetMarketKey
  ns.Compat.GetMarketKey = function() return "US:normal:Neutral" end
  assert(HF.Cut() == ns.Compat.AH_CUT_NEUTRAL, "the neutral cut")
  ns.Compat.GetMarketKey = realKey
  assert(HF.Cut() == ns.Compat.AH_CUT, "the faction cut")
  -- Nothing steady: said so. No list at all (or 100% local): said so, with no names of apps.
  AUCTIONDETONATOR_DATA.flips[market].items = { { 888002, 10 } }
  HF.Refresh()
  assert(HF.frame.Empty:IsShown() and HF.frame.Empty.Title:GetText() == L["HFLIP_EMPTY_STEADY_TITLE"], "nothing steady")
  AUCTIONDETONATOR_DATA.flips = nil
  HF.Refresh()
  assert(HF.frame.Empty:IsShown() and HF.frame.Empty.Title:GetText() == L["HFLIP_EMPTY_NONE_TITLE"]
    and HF.frame.Status:GetText() == "", "no list")
  assert(not L["HFLIP_EMPTY_NONE"]:find("Companion", 1, true), "the empty text names no app")
  AUCTIONDETONATOR_DATA.flips = { [market] = { t = time(), items = { { ITEM, 30 } } } }
  ns.Companion.SetMode("local")
  assert(ns.Companion.Flips() == nil, "100% local: no list")
  ns.Companion.SetMode("shared")
  local hourflip
  for _, feat in ipairs(ns.Features.LIST) do
    if feat.id == "hourflip" then
      hourflip = feat
    end
  end
  assert(hourflip and hourflip.reload and L[hourflip.label] == L["TAB_HOURFLIP"] and L["FEAT_HOURFLIP_TIP"]
    and L["PAGE_HOURFLIP"] and L["PAGE_HOURFLIP_SUB"], "in the Feature Toggle, with its page title")

  ns.Config.Set("chartDays", saved.days)
  ns.Config.Set("chartStyle", saved.style)
  AUCTIONDETONATOR_CONFIG.chartHoursView = saved.view
  AUCTIONDETONATOR_CONFIG.dataMode, AUCTIONDETONATOR_CONFIG.communityShare = saved.mode, saved.share
  AUCTIONDETONATOR_DATA = saved.data
  IH.Forget()
end)()

step("Any other game (not Forever, TBC or Classic Era), or no auction house, keeps the addon off")
local savedProject = WOW_PROJECT_ID
-- Another project on this build (TBC and Classic Era are known by their own builds): Retail, Classic Era,
-- TBC, MoP, something new.
for _, other in ipairs({ 1, 2, 5, 19, 999 }) do
  WOW_PROJECT_ID = other
  assert(ns.Compat.GetFlavor() == "unknown" and not ns.Compat.IsSupported(), "another game: off (" .. other .. ")")
  ns.enabled = true
  FireGameEvent("PLAYER_LOGIN")
  assert(ns.enabled == false and ChatHas(ns.L["NOT_FOREVER"]), "it stays off and says why")
end
WOW_PROJECT_ID = savedProject
assert(ns.Compat.IsSupported(), "back on WoW: Forever")
local savedAH = ns.AH
ns.AH = nil
ns.enabled = false
FireGameEvent("PLAYER_LOGIN")
assert(ns.enabled == false, "a game without an auction house API: the addon stays off")
ns.AH = savedAH

realPrint("ALL OK (" .. loaded .. " files)")
