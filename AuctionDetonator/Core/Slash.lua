-- AuctionDetonator: /adeto slash command.
local _, ns = ...

local L = ns.L
local F = ns.Util.FormatMoney

-- The commands of a feature the player can turn off (Core/Features.lua).
local FEATURE_OF = {
  sell = "sell", recycle = "sell", buy = "buy", sniper = "buy", alerts = "alerts",
  professions = "professions", prof = "professions", opportunities = "opps", opps = "opps",
  vault = "vault", farm = "farm", workshop = "workshop", ws = "workshop", de = "workshop", inventory = "inventory", inv = "inventory",
}

local function RulesetLabel(ruleset)
  local key = "RULESET_" .. string.upper(ruleset)
  return L[key]
end

local function PrintStatus()
  local interfaceVersion, buildNumber = ns.Compat.GetBuild()
  ns.Print(L["STATUS_HEADER"])
  ns.Print(L["STATUS_VERSION"], ns.Compat.GetVersion())
  ns.Print(L["STATUS_BUILD"], tostring(buildNumber), tostring(interfaceVersion))
  ns.Print(L["STATUS_PROJECT"], "CurseForge 1746659")
  ns.Print(L["STATUS_RULESET"], RulesetLabel(ns.Compat.GetRuleset()))
  ns.Print(L["STATUS_MARKET"], ns.Compat.GetMarketKey())
  ns.Print(ns.enabled and L["STATUS_ENABLED"] or L["STATUS_DISABLED"])
end

local commands = {}

commands.version = function()
  ns.Print(L["STATUS_VERSION"], ns.Compat.GetVersion())
end

commands.debug = function()
  local newValue = not ns.Config.Get("debug")
  ns.Config.Set("debug", newValue)
  ns.Print(newValue and L["DEBUG_ON"] or L["DEBUG_OFF"])
end

commands.errors = function()
  if #ns.errors == 0 then
    ns.Print(L["ERRORS_NONE"])
    return
  end
  for _, e in ipairs(ns.errors) do
    ns.Print("|cffff6060%s|r", e.where)
    for line in e.text:gmatch("[^\n]+") do
      print(line)
    end
  end
end

commands.diag = function()
  if not ns.Config.Get("debug") then
    commands.help() -- a team tool: /adeto debug first
    return
  end
  ns.Diag.Run()
end

commands.scan = function()
  ns.Market.StartSummary(true)
end

commands.recycle = function()
  ns.Tabs.Show("sell")
  if ns.SellTab.frame and not ns.SellTab.frame.Recycle:IsShown() then
    ns.SellTab.ToggleRecycle()
  end
end

commands.wowui = function()
  ns.Tabs.UseOurUI(false)
  if ns.MailWindow and ns.MailWindow.UseOurs then
    ns.MailWindow.UseOurs(false)
  end
  ns.Print(L["WOWUI_BACK"])
end

commands.window = function()
  ns.Tabs.SetWindowMode(ns.Config.Get("windowMode") ~= "window")
end

commands.db = function()
  local market, key = ns.GetMarketDB()
  local lastScan = market.lastScan and market.lastScan > 0
    and ns.Util.FormatAge(time() - market.lastScan) or L["AGE_UNKNOWN"]
  ns.Print(L["DB_STATUS"], ns.DB.CountItems(), key, lastScan)
end

commands.ledger = function()
  local s = ns.Ledger.Summary(7)
  ns.Print(L["LEDGER_TITLE"])
  ns.Print("%s %s | %s %s | %s %s", L["LEDGER_INCOME"], F(s.income), L["LEDGER_SPENT"], F(s.spent),
    L["LEDGER_LOST"], F(s.lost))
  for _, row in ipairs(ns.Ledger.TopItems(5, 30)) do
    ns.Print("  %s: %s", row.name, F(row.gold))
  end
end

commands.export = function()
  ns.Dialogs.ExportPrices()
end

commands.import = function()
  ns.Dialogs.ImportPrices()
end

commands.sync = function()
  ns.Sync.Send()
end

commands.config = function()
  ns.Options.Open()
end

commands.features = function()
  ns.Options.OpenFeatures()
end
commands.toggle = commands.features

commands.sell = function()
  ns.Tabs.Show("sell")
end

commands.buy = function()
  ns.Tabs.Show("buy")
end

commands.sniper = function()
  ns.Tabs.Show("sniper")
end

commands.professions = function()
  ns.Tabs.Show("professions")
end
commands.prof = commands.professions

commands.opportunities = function()
  ns.Tabs.Show("opps")
end
commands.opps = commands.opportunities

commands.alerts = function()
  ns.Tabs.Show("alerts")
end

commands.vault = function()
  ns.Vault.Toggle()
end

commands.gossip = function()
  ns.ActivityWindow.Toggle()
end

commands.workshop = function()
  ns.WorkshopWindow.Toggle()
end
commands.ws = commands.workshop
commands.de = commands.workshop

commands.inventory = function()
  ns.InventoryWindow.Toggle()
end
commands.inv = commands.inventory

commands.farm = function()
  ns.FarmWindow.Toggle() -- the Gold Farm Tracker
end

commands.manual = function()
  ns.Manual.Show(1)
end

commands.help = function()
  ns.Print(L["HELP"])
end

SLASH_AUCTIONDETONATOR1 = "/adeto"
SLASH_AUCTIONDETONATOR2 = "/auctiondetonator"
-- /adeto alert <item name> <price>   e.g. /adeto alert Black Lotus 40g
local function AlertCommand(rest)
  local name, priceText = rest:match("^(.-)%s+([%dgsc ]+)$")
  local price = ns.Alerts.ParseMoney(priceText)
  if not name or name == "" or not price then
    ns.Print(L["ALERT_USAGE"])
    return
  end
  local linkID = tonumber(name:match("item:(%d+)"))
  local itemID = linkID
  if not itemID then
    local best = ns.Search.FindInCatalog(name, 1, 300)[1]
    itemID = best and best.itemID
  end
  if not itemID then
    ns.Print(L["ALERT_UNKNOWN_ITEM"], name)
    return
  end
  ns.Alerts.Set(itemID, price)
  ns.Print(L["ALERT_SAVED"], ns.Search.NameOf(itemID) or name, F(price))
end

-- /adeto snipe <item name or link> [target price]   e.g. /adeto snipe Black Lotus 40g
local function SnipeCommand(rest)
  local name, priceText = rest:match("^(.-)%s+([%dgsc ]+)$")
  local price = priceText and ns.Alerts.ParseMoney(priceText)
  if not price then
    name = rest
  end
  name = string.trim(name or "")
  if name == "" then
    ns.Print(L["SNIPE_USAGE"])
    return
  end
  local itemID = tonumber(name:match("item:(%d+)"))
  if not itemID then
    local best = ns.Search.FindInCatalog(name, 1, 300)[1]
    itemID = best and best.itemID
  end
  if not itemID then
    ns.Print(L["SNIPER_LIST_UNKNOWN"], name)
    return
  end
  local list = ns.Config.Get("sniperList")
  if not (list and ns.Lists.Get(list)) then
    list = ns.SniperTab.DEFAULT_LIST
    ns.Lists.Create(list)
    ns.Config.Set("sniperList", list)
  end
  ns.Lists.Add(list, itemID, 1)
  if price then
    ns.Lists.SetTarget(list, itemID, price)
  end
  ns.Print(L["SNIPER_LIST_ADDED"], ns.Search.NameOf(itemID) or name, list)
end

-- /adeto forget <character>   a character you deleted in the game leaves the addon's lists
local function ForgetCommand(rest)
  local name = string.trim(rest or "")
  if name == "" then
    ns.Print(L["FORGET_USAGE"])
    return
  end
  local me = ns.Account.Me()
  local mine = string.lower(me.name or "")
  if string.lower(name) == mine or string.lower(name) == mine .. "-" .. string.lower(me.realm or "") then
    ns.Print(L["FORGET_SELF"])
    return
  end
  local found = ns.Account.FindByName(name)
  if #found == 0 then
    ns.Print(L["FORGET_NONE"], name)
  elseif #found > 1 then
    local names = {}
    for _, record in ipairs(found) do
      names[#names + 1] = (record.name or "?") .. "-" .. (record.realm or "?")
    end
    ns.Print(L["FORGET_MANY"], table.concat(names, ", "))
  else
    ns.Account.Forget(found[1].key)
    ns.Print(L["FORGET_DONE"], found[1].name or name)
  end
end

SlashCmdList["AUCTIONDETONATOR"] = function(input)
  local raw = string.trim(input or "")
  local first, rest = raw:match("^(%S+)%s*(.*)$")
  if first and string.lower(first) == "forget" then
    ForgetCommand(rest or "")
    return
  end
  if first and string.lower(first) == "alert" then
    AlertCommand(rest or "")
    return
  end
  if first and string.lower(first) == "perf" then
    ns.Perf.Command(rest or "") -- the performance log (Core/Perf.lua)
    return
  end
  if first and string.lower(first) == "snipe" then
    SnipeCommand(rest or "")
    return
  end
  local command = string.lower(raw)
  if command == "" then
    PrintStatus()
    return
  end
  local handler = commands[command]
  local feature = FEATURE_OF[command]
  if handler and feature and not ns.Features.IsOn(feature) then
    -- Feature Toggle: turned off by the player; the chat says where to turn it back on.
    ns.Features.SayOff(feature)
  elseif handler then
    handler()
  else
    commands.help()
  end
end
