-- AuctionDetonator: Feature Toggle. The player picks what the addon shows: a screen of the auction
-- house, our mail windows, the panels next to a vendor or a profession window, the tooltip lines...
-- Someone who likes another mail addon better turns ours off and uses that one.
-- Only what shows is turned off: the scans, the bags, the mail reading and the ledger keep their
-- data (the tooltips, the Companion and the phone stay right). The page is UI/FeatureToggle.lua.
local _, ns = ...

local Features = {}
ns.Features = Features

-- label: the name (a text the addon already had, where there was one); the tip is FEAT_<ID>_TIP.
-- key: an option of Core/Config.lua that was there before (the old choice is kept), or nil for
-- Config "features"[id]. reload: works after a /reload. parent: off when the parent is off.
-- set: how the change is made right away (else the option is just saved).
-- spends: it spends gold by itself; "All on" leaves it as it is (off by default).
Features.GROUPS = { "ah", "mail", "vendor", "crafting", "tooltip", "other" }

Features.LIST = {
  { id = "ahWindow", label = "FEAT_AHWINDOW", group = "ah", key = "ourUI", set = function(value)
    ns.Tabs.UseOurUI(value)
  end },
  { id = "buy", label = "TAB_BUY", group = "ah", reload = true },
  { id = "sell", label = "TAB_SELL", group = "ah", reload = true },
  { id = "auctions", label = "TAB_AUCTIONS", group = "ah", reload = true },
  { id = "alerts", label = "TAB_ALERTS", group = "ah", reload = true },
  { id = "professions", label = "TAB_PROFESSIONS", group = "ah", reload = true },
  { id = "recipeBook", label = "FEAT_RECIPEBOOK", group = "ah", parent = "professions" },
  { id = "opps", label = "TAB_OPPS", group = "ah", reload = true },
  { id = "hourflip", label = "TAB_HOURFLIP", group = "ah", reload = true },
  { id = "mail", label = "FEAT_MAIL", group = "mail" },
  { id = "mailWindow", label = "FEAT_MAILWINDOW", group = "mail", key = "mailUI", parent = "mail" },
  { id = "goblinMail", label = "MAILWIN_GOBLIN", group = "mail", parent = "mail" },
  { id = "mailSuggestions", label = "OPT_MAIL_SUGGESTIONS", group = "mail", key = "mailSuggestions", parent = "goblinMail" },
  { id = "inbox", label = "OPT_SHOW_INBOX", group = "mail", key = "showInbox", parent = "mail" },
  { id = "vendorPanel", label = "OPT_SHOW_VENDOR", group = "vendor", key = "showVendorPanel" },
  { id = "autoJunk", label = "OPT_AUTO_JUNK", group = "vendor", key = "autoSellJunk" },
  { id = "autoRepair", label = "FEAT_AUTOREPAIR", group = "vendor", key = "autoRepair", spends = true },
  { id = "repairGuild", label = "FEAT_REPAIRGUILD", group = "vendor", key = "repairGuildFirst", spends = true },
  { id = "craftPanel", label = "FEAT_CRAFTPANEL", group = "crafting" },
  { id = "recipeCard", label = "FEAT_RECIPECARD", group = "crafting", parent = "craftPanel" },
  { id = "workshop", label = "WORK_MENU", group = "crafting" },
  { id = "guildCrafters", label = "FEAT_GUILDCRAFTERS", group = "crafting", key = "guildCrafters" },
  { id = "tooltipPrices", label = "OPT_TOOLTIP_PRICES", group = "tooltip", key = "tooltipPrices" },
  { id = "tooltipVerdict", label = "OPT_TOOLTIP_VERDICT", group = "tooltip", key = "tooltipVerdict" },
  { id = "priceBridge", label = "FEAT_PRICEBRIDGE", group = "tooltip" },
  { id = "tooltipDisenchant", label = "OPT_TOOLTIP_DE", group = "tooltip", key = "tooltipDisenchant" },
  { id = "tooltipInventory", label = "OPT_TOOLTIP_INVENTORY", group = "tooltip", key = "tooltipInventory" },
  { id = "tooltipHistory", label = "OPT_TOOLTIP_HISTORY", group = "tooltip", key = "tooltipHistory" },
  { id = "tooltipUsedIn", label = "OPT_TOOLTIP_USEDIN", group = "tooltip", key = "tooltipUsedIn" },
  { id = "tooltipHourly", label = "OPT_TOOLTIP_HOURLY", group = "tooltip", key = "tooltipHourly" },
  { id = "gossip", label = "OPT_GOSSIP_WINDOW", group = "other", key = "showActivity", set = function(value)
    ns.ActivityWindow.SetShown(value)
  end },
  { id = "minimap", label = "OPT_MINIMAP", group = "other", key = "showMinimap", set = function(value)
    ns.Chrome.SetMinimapShown(value)
  end },
  { id = "vault", label = "VAULT_TITLE", group = "other" },
  { id = "vaultLedger", label = "VAULT_VIEW_LEDGER", group = "other", parent = "vault" },
  { id = "inventory", label = "INVWIN_TITLE", group = "other" },
  { id = "farm", label = "FARM_TITLE", group = "other" },
  { id = "coexist", label = "FEAT_COEXIST", group = "other", key = "askAuctionator" },
  { id = "coexistTSM", label = "FEAT_COEXISTTSM", group = "other", key = "askTSM" },
}

-- The screens of the auction house (UI/Tabs.lua reads them once, when it builds).
Features.SCREENS = { "buy", "sell", "auctions", "alerts", "professions", "opps", "hourflip" }

local byID = {}
for _, feature in ipairs(Features.LIST) do
  byID[feature.id] = feature
end

local reloadNeeded = false

function Features.Get(id)
  local feature = byID[id]
  if not feature then
    return true
  end
  if feature.key then
    return ns.Config.Get(feature.key) == true
  end
  local saved = ns.Config.Get("features")
  return type(saved) ~= "table" or saved[id] ~= false
end

-- On, and every feature it depends on is on too.
function Features.IsOn(id)
  local feature = byID[id]
  if not Features.Get(id) then
    return false
  end
  if feature and feature.parent then
    return Features.IsOn(feature.parent)
  end
  return true
end

function Features.Set(id, value)
  local feature = byID[id]
  if not feature then
    return
  end
  value = value == true
  if Features.Get(id) == value then
    return
  end
  if feature.set then
    feature.set(value)
  elseif feature.key then
    ns.Config.Set(feature.key, value)
  else
    ns.Config.Get("features")[id] = value
    ns.Events.Fire("ConfigChanged", "features")
  end
  if feature.reload then
    reloadNeeded = true
  end
  ns.Events.Fire("FeatureChanged", id, value)
end

function Features.AllOn()
  for _, feature in ipairs(Features.LIST) do
    if not feature.spends then
      Features.Set(feature.id, true)
    end
  end
end

-- How many screens of the auction house are on (none: the game's window only).
function Features.ScreensOn()
  local count = 0
  for _, id in ipairs(Features.SCREENS) do
    if Features.IsOn(id) then
      count = count + 1
    end
  end
  return count
end

-- A screen was turned on or off: it shows (or goes) after a /reload.
function Features.ReloadNeeded()
  return reloadNeeded
end

-- MUST run from a click. When the game turns the reload down, the game's own popup asks for it
-- (UI/Dialogs.lua).
function Features.Reload()
  ns.Dialogs.Reload("click")
end

function Features.Find(id)
  return byID[id]
end

function Features.Label(id)
  local feature = byID[id]
  return feature and ns.L[feature.label] or id
end

function Features.TipKey(id)
  return "FEAT_" .. string.upper(id) .. "_TIP"
end

-- Something turned off was asked for (a command, a button): the chat says where to turn it on.
function Features.SayOff(id)
  ns.Print(string.format(ns.L["FEAT_OFF"], Features.Label(id)))
end
