-- Auction Detonator: the look of our windows (13/11/2026, the owner's request). Four themes:
--   * classic: the addon's own look (the 31/10/2026 design), the default;
--   * wow:     the game's classic art on our windows (red buttons, carved insets, the game's fonts,
--              the dialog frame around each window): the same screens and functions;
--   * dark:    a warm dark look (soft black, terracotta for the main action);
--   * light:   soft, light colors that are easy on the eyes.
-- The Blizzard auction house window itself is never themed and never touched: "Blizzard AH" in
-- the header of our window shows it as the game made it (UI/Tabs.lua).
--
-- A theme is a set of colors (W.COLORS, changed in place: every part keeps the same color table).
-- It takes effect at the next /reload, before any window is built, so no screen ever shows half
-- of the old colors. Picking one asks for that reload.
-- Light theme: our texts are made readable on a light ground (Theme.Ink): a light text color (the
-- game's white and gold, the item quality colors) becomes a darker one of the same hue, on every
-- text of ours (W.Readable). Never on a text of the game (the tooltip stays the game's).
local _, ns = ...

local Theme = {}
ns.Theme = Theme

local W = ns.Widgets

Theme.LIST = { "classic", "wow", "dark", "light" }
Theme.LABEL = { classic = "THEME_CLASSIC", wow = "THEME_WOW", dark = "THEME_DARK", light = "THEME_LIGHT" }

local function RGB(hex, alpha)
  local r, g, b = hex:match("^(%x%x)(%x%x)(%x%x)$")
  return { tonumber(r, 16) / 255, tonumber(g, 16) / 255, tonumber(b, 16) / 255, alpha }
end

-- The addon's own colors, as Widgets.lua made them (copied before any theme changes them).
local CLASSIC = {}
for key, color in pairs(W.COLORS) do
  CLASSIC[key] = { color[1], color[2], color[3], color[4] }
end

-- Only the colors a theme changes; the rest stay as in classic.
local PALETTES = {
  classic = {},
  wow = {},
  dark = {
    ground = RGB("1f1e1c"), bar = RGB("262523"), sidebar = RGB("22211f"), panel = RGB("2a2926"),
    raised = RGB("31302d"), chip = RGB("31302d"), border = RGB("3d3b37"), button = RGB("31302d"),
    buttonHover = RGB("3a3935"), buttonBorder = RGB("46443f"), buttonBorderHover = RGB("5c5952"),
    disabledText = RGB("77736b"), rowSelected = RGB("d97757", 0.18),
    accent = RGB("d97757"), accentHover = RGB("e38b6d"), accentSoft = RGB("3d2b23"),
    accentSoftHover = RGB("4a3329"), accentText = RGB("1f1e1c"), pickedText = RGB("f2bca7"),
    text = RGB("f5f3ee"), muted = RGB("a8a399"), coin = RGB("e8c27a"), profit = RGB("6cc597"),
    negative = RGB("e8817f"), info = RGB("8fb5e3"), warning = RGB("e6a865"),
  },
  light = {
    ground = RGB("f3efe6"), bar = RGB("e9e3d7"), sidebar = RGB("ede8de"), panel = RGB("faf7f0"),
    raised = RGB("fffdf8"), chip = RGB("efe9de"), border = RGB("d6cebf"), button = RGB("fffdf8"),
    buttonHover = RGB("f3ede2"), buttonBorder = RGB("cfc6b5"), buttonBorderHover = RGB("b3a891"),
    disabledText = RGB("9a948a"), rowHover = { 0, 0, 0, 0.045 }, rowSelected = RGB("d97757", 0.16),
    rowStripe = { 0, 0, 0, 0.025 },
    accent = RGB("d97757"), accentHover = RGB("e38b6d"), accentSoft = RGB("f6dfd5"),
    accentSoftHover = RGB("f0cfc1"), accentText = RGB("1f1e1c"), pickedText = RGB("8f4126"),
    text = RGB("2b2a27"), muted = RGB("6a655b"), coin = RGB("8a6200"), profit = RGB("1d7a52"),
    negative = RGB("b63a3a"), info = RGB("2c68a3"), warning = RGB("975812"),
    cheaper = RGB("1f5fa8"), dearer = RGB("8f4508"), resetLine = RGB("6a44b8"),
  },
}

local current = "classic"

local function Known(id)
  return PALETTES[id] ~= nil
end

-- The theme in use now (what this session was built with).
function Theme.Current()
  return current
end

-- The theme picked in the options (it is in use from the next /reload).
function Theme.Saved()
  local id = ns.Config.Get("theme")
  return Known(id) and id or "classic"
end

-- The game's art on our windows.
function Theme.IsGame()
  return current == "wow"
end

-- Our clean look (flat parts, the clean font): every theme but the game's.
function Theme.IsFlat()
  return current ~= "wow"
end

-- Texts need a darker color (a light ground).
function Theme.IsLight()
  return current == "light"
end

---------------------------------------------------------------- readable text on a light ground
local function Linear(c)
  return c <= 0.03928 and c / 12.92 or ((c + 0.055) / 1.055) ^ 2.4
end

local function Luminance(r, g, b)
  return 0.2126 * Linear(r) + 0.7152 * Linear(g) + 0.0722 * Linear(b)
end
Theme.Luminance = Luminance

local function ToHSL(r, g, b)
  local high, low = math.max(r, g, b), math.min(r, g, b)
  local l = (high + low) / 2
  if high == low then
    return 0, 0, l
  end
  local d = high - low
  local s = l > 0.5 and d / (2 - high - low) or d / (high + low)
  local h
  if high == r then
    h = (g - b) / d + (g < b and 6 or 0)
  elseif high == g then
    h = (b - r) / d + 2
  else
    h = (r - g) / d + 4
  end
  return h / 6, s, l
end

local function Hue(p, q, t)
  if t < 0 then
    t = t + 1
  elseif t > 1 then
    t = t - 1
  end
  if t < 1 / 6 then
    return p + (q - p) * 6 * t
  elseif t < 1 / 2 then
    return q
  elseif t < 2 / 3 then
    return p + (q - p) * (2 / 3 - t) * 6
  end
  return p
end

local function FromHSL(h, s, l)
  if s == 0 then
    return l, l, l
  end
  local q = l < 0.5 and l * (1 + s) or l + s - l * s
  local p = 2 * l - q
  return Hue(p, q, h + 1 / 3), Hue(p, q, h), Hue(p, q, h - 1 / 3)
end

-- Dark enough to read on the light ground (about 4.5 to 1 against it).
local READ_LUMINANCE = 0.17
local inkCache = {}

-- A text color that reads on the light ground: the same one when it is dark enough, else a darker
-- one of the same hue (white and light greys become dark greys). Other themes: the same color.
function Theme.Ink(r, g, b)
  if current ~= "light" or type(r) ~= "number" or type(g) ~= "number" or type(b) ~= "number" then
    return r, g, b
  end
  if Luminance(r, g, b) <= READ_LUMINANCE then
    return r, g, b
  end
  local key = string.format("%.3f:%.3f:%.3f", r, g, b)
  local done = inkCache[key]
  if done then
    return done[1], done[2], done[3]
  end
  local h, s, l = ToHSL(r, g, b)
  local nr, ng, nb
  if s < 0.12 then
    -- A grey: the lighter it was, the darker it gets (white is the main text color).
    l = 0.16 + (1 - l) * 0.5
    nr, ng, nb = FromHSL(h, s, l)
  else
    nr, ng, nb = r, g, b
    while l > 0.12 and Luminance(nr, ng, nb) > READ_LUMINANCE do
      l = l - 0.02
      nr, ng, nb = FromHSL(h, s, l)
    end
  end
  inkCache[key] = { nr, ng, nb }
  return nr, ng, nb
end

local function HexOf(r, g, b)
  return string.format("%02x%02x%02x", math.floor(r * 255 + 0.5), math.floor(g * 255 + 0.5),
    math.floor(b * 255 + 0.5))
end

-- Every "|cAARRGGBB" color code of a text made readable (item links keep their link).
function Theme.InkText(text)
  if current ~= "light" or type(text) ~= "string" or not text:find("|c", 1, true) then
    return text
  end
  return (text:gsub("|c(%x%x)(%x%x)(%x%x)(%x%x)", function(alpha, rr, gg, bb)
    local r, g, b = Theme.Ink(tonumber(rr, 16) / 255, tonumber(gg, 16) / 255, tonumber(bb, 16) / 255)
    return "|c" .. alpha .. HexOf(r, g, b)
  end))
end

-- A text of ours that follows the theme: its colors and its color codes are made readable. Only
-- our own font strings (never a text of the game). Returns the font string.
function W.Readable(fs)
  if current ~= "light" or not fs or fs.adetoInk then
    return fs
  end
  fs.adetoInk = true
  local setText, setColor, setFormatted = fs.SetText, fs.SetTextColor, fs.SetFormattedText
  if setText then
    fs.SetText = function(self, text, ...)
      return setText(self, Theme.InkText(text), ...)
    end
  end
  if setColor then
    fs.SetTextColor = function(self, r, g, b, a)
      r, g, b = Theme.Ink(r, g, b)
      return setColor(self, r, g, b, a)
    end
  end
  if setFormatted and setText then
    fs.SetFormattedText = function(self, format, ...)
      return setText(self, Theme.InkText(string.format(format, ...)))
    end
  end
  -- The color it has now (a game font's white or gold), made readable too.
  if setColor and fs.GetTextColor then
    local r, g, b, a = fs:GetTextColor()
    if type(r) == "number" then
      fs:SetTextColor(r, g, b, a)
    end
  end
  return fs
end

---------------------------------------------------------------- the game's frame around a window
-- The WoW UI theme: the game's dialog frame (its border and its dark marble) behind a window of
-- ours. A frame of its own under the window's parts; nothing in the game is touched.
local GAME_BACKDROP = {
  bgFile = "Interface\\DialogFrame\\UI-DialogBox-Background-Dark",
  edgeFile = "Interface\\DialogFrame\\UI-DialogBox-Border",
  tile = true, tileSize = 32, edgeSize = 32,
  insets = { left = 11, right = 12, top = 12, bottom = 11 },
}

function Theme.GameArt(window)
  if current ~= "wow" or not window or window.adetoGameArt then
    return window and window.adetoGameArt or nil
  end
  local template = rawget(_G, "BackdropTemplateMixin") and "BackdropTemplate" or nil
  local ok, art = pcall(CreateFrame, "Frame", nil, window, template)
  if not ok or not art or not art.SetBackdrop then
    return nil
  end
  art:SetPoint("TOPLEFT", -6, 6)
  art:SetPoint("BOTTOMRIGHT", 6, -6)
  if art.SetFrameLevel and window.GetFrameLevel then
    art:SetFrameLevel(math.max(0, window:GetFrameLevel() - 1))
  end
  art:EnableMouse(false)
  pcall(art.SetBackdrop, art, GAME_BACKDROP)
  window.adetoGameArt = art
  return art
end

---------------------------------------------------------------- picking a theme
-- The colors of a theme, in the same tables (every part keeps its table). Fonts and the parts built
-- before follow. For the tests and for the start: in the game it runs once, when the options load.
function Theme.Apply(id)
  if not Known(id) then
    id = "classic"
  end
  current = id
  inkCache = {}
  local palette = PALETTES[id]
  for key, color in pairs(W.COLORS) do
    local value = palette[key] or CLASSIC[key]
    if value then
      color[1], color[2], color[3], color[4] = value[1], value[2], value[3], value[4]
    end
  end
  if W.ApplyTextScale then
    W.ApplyTextScale() -- the fonts: their colors and the clean font
  end
  if W.RepaintSkins then
    W.RepaintSkins()
  end
  return current
end

-- Picks a theme (the options, the header's Theme button): kept, and in use after a reload, which
-- it asks for (the reload needs your click). Returns true when it changed.
function Theme.Pick(id)
  if not Known(id) or id == Theme.Saved() then
    return false
  end
  ns.Config.Set("theme", id)
  ns.Events.Fire("ThemePicked", id)
  if id ~= current and ns.Dialogs and ns.Dialogs.ConfirmReload then
    ns.Dialogs.ConfirmReload(string.format(ns.L["THEME_RELOAD"], ns.L[Theme.LABEL[id]]))
  end
  return true
end

-- The menu of the header's Theme button: each theme, the one in use marked.
function Theme.MenuItems()
  local items = {}
  local saved = Theme.Saved()
  for _, id in ipairs(Theme.LIST) do
    local label = ns.L[Theme.LABEL[id]]
    if id == saved then
      label = string.format(ns.L["THEME_CURRENT"], label)
    end
    items[#items + 1] = { id = id, label = label, onClick = function()
      Theme.Pick(id)
    end }
  end
  return items
end

-- The options are read: the saved theme, before any window of ours is built.
ns.Events.On("AddonLoaded", function()
  Theme.Apply(Theme.Saved())
end)
