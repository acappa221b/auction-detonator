-- AuctionDetonator: living with Mastercraft (a profession addon for WoW: Forever, by Shadowblade).
-- Players had to turn one of the two off (10/11/2026). With both on, the "Mastercraft compatibility
-- mode" (asked once, then in /adeto config) makes them share the screen and the work:
--   * profession window: our Craft route docks to the right of Mastercraft's mini guide (both sat
--     on the right of the profession window, one over the other);
--   * minimap: our button moves away from Mastercraft's (both start at the same spot);
--   * mailbox: our own mail window, as without Mastercraft (owner, 11/11/2026; the game's window
--     stayed until then). Mastercraft's "send materials to an alt" panel docks on the game's mail
--     window: our WoW UI button shows it, and a chat line says so once;
--   * vendor: when Mastercraft sells the junk, we do not sell it a second time;
--   * auction house: when Mastercraft scans by itself on opening, we do not start a second full scan
--     at the same time; a search from Mastercraft's tracker opens in our Buy screen;
--   * a link: Shift-click a material in our Craft route and it goes to Mastercraft's tracker.
-- Mastercraft has no public API: we only read its saved settings (MastercraftDB.settings, inside
-- pcall: its format is its own) and call its slash command "/mc track". We never change its settings.
local _, ns = ...

local MC = {}
ns.Mastercraft = MC

local IsOurBridgeUp -- below: our prices answer for Auctionator's API

local L = ns.L

MC.NAME = "Mastercraft"
MC.MINIMAP_GAP = 35 -- degrees between the two minimap buttons (31 px buttons on an 80 px ring)

function MC.IsLoaded()
  if MC.loadedForTests ~= nil then
    return MC.loadedForTests
  end
  if C_AddOns and C_AddOns.IsAddOnLoaded then
    return ns.Compat.Plain(C_AddOns.IsAddOnLoaded(MC.NAME)) == true
  end
  return false
end

-- The compatibility mode works: Mastercraft is on and the player turned the mode on.
function MC.Active()
  return MC.IsLoaded() and ns.Config.Get("mastercraftCompat") == true
end

-- One of Mastercraft's own settings (nil when unknown).
function MC.Setting(key)
  local ok, value = pcall(function()
    local db = rawget(_G, "MastercraftDB")
    local settings = type(db) == "table" and db.settings
    if type(settings) == "table" then
      return settings[key]
    end
    return nil
  end)
  if ok then
    return value -- false stays false (a switch turned off)
  end
  return nil
end

-- A setting that is on unless Mastercraft says it is off (its defaults: junk selling on).
local function SettingOn(key, default)
  local value = MC.Setting(key)
  if value == nil then
    return default
  end
  return value == true
end

-- Mastercraft sells the grey items at a vendor by itself.
function MC.SellsJunk()
  return MC.Active() and SettingOn("autoJunk", true)
end

-- Mastercraft starts its own full scan when the auction house opens.
function MC.ScansOnOpen()
  return MC.Active() and SettingOn("autoScan", false)
end

---------------------------------------------------------------- the profession window

-- Mastercraft's mini guide, when it is on the screen and docked to the profession window (dragged
-- away by the player, it is out of the way).
function MC.DockedGuide()
  if not MC.Active() then
    return nil
  end
  local guide = rawget(_G, "MastercraftMiniGuide")
  if not (guide and guide.IsShown and guide:IsShown()) or MC.Setting("miniDetached") == true then
    return nil
  end
  return guide
end

-- Our Craft route follows the mini guide: it opens a moment after the profession window, and the
-- player can close or open it any time.
local hookedGuide
function MC.WatchGuide(onChange)
  local guide = rawget(_G, "MastercraftMiniGuide")
  if guide and guide ~= hookedGuide and guide.HookScript then
    hookedGuide = guide
    guide:HookScript("OnShow", function()
      onChange()
    end)
    guide:HookScript("OnHide", function()
      onChange()
    end)
  end
end

---------------------------------------------------------------- the minimap

-- Our angle, away from Mastercraft's button when both sit on the same spot. Returns the angle to use.
function MC.MinimapAngle(ours)
  if not MC.Active() then
    return ours
  end
  local theirs = tonumber(MC.Setting("minimapAngle")) or 200
  local apart = math.abs(((ours - theirs) + 180) % 360 - 180)
  if apart >= MC.MINIMAP_GAP - 5 then
    return ours
  end
  local moved = (theirs + MC.MINIMAP_GAP) % 360
  ns.Config.Set("minimapAngle", moved)
  return moved
end

---------------------------------------------------------------- a link: Mastercraft's tracker

-- Puts an item in Mastercraft's tracker ("Copper Ore 12 / 20"). Returns true when it went.
function MC.Track(itemID, quantity)
  local slash = SlashCmdList and SlashCmdList.MASTERCRAFT
  if not (MC.IsLoaded() and slash and itemID) then
    return false
  end
  local link = ns.Compat.GetItemLink and ns.Compat.GetItemLink(itemID)
  if not link and C_Item and C_Item.GetItemInfo then
    link = select(2, C_Item.GetItemInfo(itemID))
  end
  local item = ns.Compat.Plain(link) or ("item:" .. itemID)
  local ok = pcall(slash, string.format("track %d %s", math.max(1, math.floor(quantity or 1)), item))
  return ok
end

---------------------------------------------------------------- the auction house

-- Mastercraft's tracker searches an item with the game's Buy screen, which our tabs replace: the
-- search opens in our Buy screen instead.
local hookedSearch
local function HookSearch()
  local bar = AuctionHouseFrame and AuctionHouseFrame.SearchBar
  if hookedSearch or not (bar and bar.StartSearch and hooksecurefunc) then
    return
  end
  hookedSearch = true
  hooksecurefunc(bar, "StartSearch", function(self)
    if not (MC.Active() and ns.Tabs and ns.Tabs.IsOurUI() and ns.BuyTab and ns.BuyTab.ShowAndSearch) then
      return
    end
    local text = self.GetSearchText and ns.Compat.Plain(self:GetSearchText())
    if type(text) == "string" and text ~= "" and C_Timer then
      C_Timer.After(0.1, function()
        if ns.ahOpen then
          ns.BuyTab.ShowAndSearch(text)
        end
      end)
    end
  end)
end
MC.HookSearch = HookSearch

---------------------------------------------------------------- our prices for Mastercraft

-- Mastercraft reads auction house prices only from Auctionator's public API. Our price bridge
-- (API/PriceBridge.lua) answers it, for Mastercraft and every other addon, while Auctionator is off.
-- Mastercraft is on, or turned on and still loading (it loads after us: "A" before "M").
function MC.WillLoad()
  if MC.loadedForTests ~= nil then
    return MC.loadedForTests
  end
  return ns.PriceBridge.EnableState(MC.NAME)
end

MC.PriceAPI = ns.PriceBridge.Auctionator

function IsOurBridgeUp()
  return ns.PriceBridge.IsUp("Auctionator")
end
MC.BridgeUp = IsOurBridgeUp

function MC.UpdateBridge()
  ns.PriceBridge.Update()
  return IsOurBridgeUp()
end

---------------------------------------------------------------- asking once

-- Mastercraft is on and the player never answered: ask, a few seconds after login.
function MC.ShouldAsk()
  return ns.enabled and MC.IsLoaded() and ns.Config.Get("askMastercraft") and not ns.Config.Get("mastercraftCompat")
end

function MC.SetOn(on)
  ns.Config.Set("mastercraftCompat", on == true)
  ns.Events.Fire("MastercraftCompatChanged", on == true)
  if on then
    ns.Print(L["MC_ON"])
    if IsOurBridgeUp and IsOurBridgeUp() then
      ns.Print(L["MC_PRICES"])
    end
  end
end

function MC.Ask()
  if not MC.ShouldAsk() then
    return false
  end
  ns.Dialogs.Choice(L["MC_ASK"], false, L["MC_TURN_ON"], L["MC_NEVER"], function()
    MC.SetOn(true)
  end, function()
    ns.Config.Set("askMastercraft", false) -- still in /adeto config
  end)
  return true
end

ns.Events.On("Enabled", function()
  if C_Timer and C_Timer.After then
    C_Timer.After(6, MC.Ask) -- after the Auctionator / TradeSkillMaster question (4 s)
  end
end)

ns.Events.OnGame("AUCTION_HOUSE_SHOW", function()
  HookSearch()
end)

-- The mode turned on or off: the minimap button moves away (or stays where it is).
ns.Events.On("MastercraftCompatChanged", function()
  if ns.Chrome and ns.Chrome.MatchNeighbours then
    ns.Chrome.MatchNeighbours()
  end
end)
