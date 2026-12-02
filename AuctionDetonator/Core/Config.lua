-- AuctionDetonator: the few options we have, with smart defaults.
local _, ns = ...

local Config = {}
ns.Config = Config

-- Goal: 8 options or less. Add one only when a default cannot do the job.
Config.Defaults = {
  openOnSell = true,         -- open the auction house on our Sell tab
  tooltipPrices = true,      -- show AH price and vendor price in tooltips
  autoScanOnOpen = true,     -- run the summary scan when the AH opens
  enterToPost = true,        -- Enter posts and selects the next item
  tooltipInventory = true,   -- show how many each character has, in item tooltips
  tooltipHistory = true,     -- your sales and purchases of the item, and its sale rate (whole account)
  tooltipVerdict = true,     -- the first line: what pays the most for the item, and by how much
  tooltipDisenchant = true,  -- enchanters: what an item gives when disenchanted, and its value
  tooltipHourly = true,      -- the cheapest hours and what the weekly reset does (Data/ItemHours.lua), at most 2 lines
  tooltipUsedIn = true,      -- the recipes that use the item (who knows them), its craft cost, your average cost
  trackGuildBank = true,     -- count the guild bank too
  craftUseAlts = false,      -- shopping lists of Professions: take off what the alts have (it comes by mail)
  mailSuggestions = true,    -- the mailbox suggests what to send to which alt
  showInbox = true,          -- the Goblin Inbox window next to the mailbox (every letter, collect all)
  mailKeepFree = 0,          -- collecting the mail: stop taking items when only this many bag slots are free
  showVendorPanel = true,    -- the Goblin Vendor next to a vendor (buy back, sell, restock)
  autoSellJunk = true,       -- sell every grey item when a vendor opens
  autoRepair = false,        -- repair everything when a vendor that can repair opens (spends gold: off)
  repairGuildFirst = false,  -- repairs: the guild bank pays first when it can
  mailExpireDays = 3,        -- Goblin Gossip warns when a character's mail expires within these days
  postDuration = 0,          -- Sell: 0 = the smart choice, or the duration you picked last (1-3)
  sellDetailsLocked = false, -- Sell: always open the details (prices, chart, duration, listings)
  dataMode = "unset",        -- auction house prices: "shared" (the Companion sends and gets community prices) or "local"
  communityShare = false,    -- = (dataMode == "shared"), kept for older Companions that read only this
  guildSync = true,          -- take the prices guild members share (Social/Sync.lua)
  guildCrafters = true,      -- ask and answer "who in my guild can make it?" (Social/Sync.lua, the Recipes view)
  ahScale = 1,               -- size of the auction house window (and our screens in it)
  textScale = 1,             -- size of the text on our screens
  theme = "classic",         -- the look of our windows: classic, wow, dark, light (UI/Theme.lua; after a /reload)
  -- Hidden state (not on the options page).
  firstRunDone = false,      -- the 3-sentence welcome box was shown
  chartDays = 7,             -- price chart range: 1 (the last 24 hours), 7, 14 or 30
  chartStyle = "classic",    -- price chart view: "classic", "candle", "hours" or "selling" (Selling ATM)
  chartHoursView = "map",    -- the Hours view on a wide chart (the Buy page): "map" (7 x 24) or "day" (24 bars)
  windowMode = "tabs",       -- "tabs": our own window (the name is old), or "window" docked next to the AH (plan B)
  ourUI = true,              -- our own Auction Detonator window over the auction house (false: the WoW UI button)
  shellPos = false,          -- where you dragged the Auction Detonator window (false: where the AH window is)
  mailUI = true,             -- the Auction Detonator mail window in place of the game's (its "Auction Detonator UI" button)
  mailPos = false,           -- where you dragged the Auction Detonator mail window
  windowPos = false,         -- where you left each other window of ours, by its name (W.Movable)
  profSellCrafts = false,    -- Professions route: count what the crafted items sell for (else the cheapest leveling)
  profitSellAt = "market",   -- Profit view: sell at the market value (what sold), or "listing" (the cheapest listing)
  workshopCraft = true,      -- Goblin Workshop: the button crafts the queue
  workshopDisenchant = true, -- Goblin Workshop: the button disenchants the ticked items
  workshopWheel = true,      -- Goblin Workshop: while it is open, the mouse wheel presses its button
  sniperMinDiscount = 0.3,   -- Sniper view: deals at least this much under the market value
  sniperSound = true,
  fastBuy = false,           -- Sniper's fast buy: saved, on until you switch it off
  sniperDEMine = true,       -- Sniper: DE deals only for items one of your enchanters can disenchant
  sniperAllKinds = false,    -- Sniper: judge every type (AH, NPC, DE) of every item, also those off (slower)
  offerAH = true,            -- Offers (Sniper): show AH deals (buy, post again)
  offerVendor = true,        -- ... VENDOR deals (buy, sell to an NPC)
  offerDE = true,            -- ... DE deals (buy, disenchant)
  buyView = "offers",        -- the Buy screen's view: "offers" (the Sniper), "search", "lists" or "bids"
  bidsBand = "short",        -- Ending bids: "short" (< 30 min), "medium" (30 min to 2 h) or "all"
  bidsProfitOnly = true,     -- Ending bids: only the ones that pay
  bidsNoBuyout = false,      -- Ending bids: only the ones without a buyout
  sniperList = false,        -- Sniper target: false = the whole market, or the name of a shopping list
  askAuctionator = true,     -- ask (nicely) to turn Auctionator off when both are on
  askTSM = true,             -- the same for TradeSkillMaster (the two cannot run together)
  mastercraftCompat = false, -- with Mastercraft on: share the screen and the work (UI/Mastercraft.lua)
  askMastercraft = true,     -- ask once to turn that on when Mastercraft is on
  mcMailNoted = false,       -- told once: Mastercraft's mail panel is on the game's mail window (WoW UI)
  reloadBlocked = {},        -- ways of reloading the game turned down (UI/Dialogs.lua): key, click, close
  sortBy = {},               -- the column each list is sorted by (W.SortColumns): list -> { key, desc }
  features = {},             -- Feature Toggle (Core/Features.lua): id -> false when the player turned it off
  -- Goblin Gossip (the activity window): what shows, in chat and with a sound.
  notify = {
    sold = true, expired = true, undercut = true, alert = true, bought = true,
    outbid = true, altEnded = true, mailExpire = true, cooldown = true, posted = false, cancelled = false,
  },
  notifyChat = true,
  notifySound = true,
  showActivity = true,
  activityExpanded = false,
  activityPos = false,
  farmCompact = false,       -- the Gold Farm Tracker folded to its top part (UI/FarmWindow.lua)
  farmShown = false,         -- the Gold Farm Tracker was open: it comes back after a /reload
  farmAlert = 50000,         -- a drop worth this much (copper) or more: a notice and a sound; 0 = off
  hourlyClock = "pc",        -- the hourly charts: the PC's clock ("pc") or the realm's ("realm"), Data/Realm.lua
  showMinimap = true,
  minimapAngle = 200,
  manualVersionSeen = 0,
  uiDefaults = 0,            -- 1: our windows were made the default once (0.10.1)
  debug = false,
}

local store

local REMOVED = { "tooltipScore", "sniperThreshold", "priceMode", "shareAsked" }

function Config.Init(savedTable)
  store = savedTable
  -- 0.21.0: a "yes" to the old sharing question (communityShare) is the shared mode; the others are
  -- asked again at their next scan (the new question also covers getting the community prices).
  if store.dataMode == nil and store.communityShare == true then
    store.dataMode = "shared"
  end
  for _, key in ipairs(REMOVED) do
    store[key] = nil
  end
  for key, value in pairs(Config.Defaults) do
    if type(value) == "table" then
      store[key] = type(store[key]) == "table" and store[key] or {}
      for subKey, subValue in pairs(value) do
        if store[key][subKey] == nil then
          store[key][subKey] = subValue
        end
      end
    elseif store[key] == nil then
      store[key] = value
    end
  end
  -- 0.10.1: the Auction Detonator windows (auction house and mailbox) are the default for everyone, once.
  -- "WoW UI" still turns each one off, and that choice is kept.
  if (tonumber(store.uiDefaults) or 0) < 1 then
    store.ourUI, store.mailUI, store.uiDefaults = true, true, 1
  end
end

function Config.Get(key)
  if store and store[key] ~= nil then
    return store[key]
  end
  return Config.Defaults[key]
end

function Config.Set(key, value)
  if Config.Defaults[key] == nil then
    error("Auction Detonator: unknown option " .. tostring(key))
  end
  store[key] = value
  ns.Events.Fire("ConfigChanged", key, value)
end

function Config.Reset()
  for key in pairs(store) do
    store[key] = nil
  end
  Config.Init(store)
end
