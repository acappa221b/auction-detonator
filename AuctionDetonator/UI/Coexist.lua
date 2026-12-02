-- AuctionDetonator: two goblins at the same counter. When Auctionator or TradeSkillMaster is also
-- turned on, both addons change the auction house window at the same time (scans, tabs, the Enter
-- key) and one can get in the way of the other; TradeSkillMaster also takes over the mailbox and the
-- vendor, so the two cannot run together. We ask, nicely, to turn the other one off. Never by
-- ourselves: the player clicks the button. "Not now" asks again next login; "Don't ask again" never
-- asks (for that addon). With both on, one question, then the other.
local _, ns = ...

local Coexist = {}
ns.Coexist = Coexist

local L = ns.L
local W = ns.Widgets

-- name: the addon's folder. option: "Don't ask again" (also a Feature Toggle box). keys: the texts
-- (TITLE, BODY, NOTE, TURN_OFF). also: its helpers, turned off with it.
Coexist.OTHERS = {
  { name = "Auctionator", option = "askAuctionator", keys = "COEXIST_" },
  { name = "TradeSkillMaster", option = "askTSM", keys = "COEXIST_TSM_",
    also = { "TradeSkillMaster_AppHelper" } },
}
Coexist.OTHER = Coexist.OTHERS[1].name

local frame
local current = Coexist.OTHERS[1] -- the addon the window asks about
local asked = {}                   -- name -> asked this session

local function IsOn(name)
  if C_AddOns and C_AddOns.IsAddOnLoaded then
    return ns.Compat.Plain(C_AddOns.IsAddOnLoaded(name)) == true
  end
  return false
end

-- The first addon to ask about now (or nil).
function Coexist.ShouldAsk()
  if not ns.enabled then
    return nil
  end
  for _, other in ipairs(Coexist.OTHERS) do
    if ns.Config.Get(other.option) and not asked[other.name] and IsOn(other.name) then
      return other
    end
  end
  return nil
end

-- Turns the other addon off for every character (it goes away on the next /reload).
function Coexist.TurnOff()
  if current and C_AddOns and C_AddOns.DisableAddOn then
    C_AddOns.DisableAddOn(current.name)
    for _, helper in ipairs(current.also or {}) do
      pcall(C_AddOns.DisableAddOn, helper) -- not installed: nothing to do
    end
  end
end

-- MUST run from a click: turns the other addon off and reloads the interface (when the game turns
-- the reload down, the game's own popup asks for it: UI/Dialogs.lua).
function Coexist.TurnOffAndReload()
  Coexist.TurnOff()
  ns.Dialogs.Reload("click")
end

local MaybeAsk

-- The texts of the addon asked about.
local function Fill()
  frame.Title:SetText(L[current.keys .. "TITLE"])
  frame.Body:SetText(L[current.keys .. "BODY"])
  frame.Note:SetText(L[current.keys .. "NOTE"])
  frame.OffButton:SetText(L[current.keys .. "TURN_OFF"])
end

local function Build()
  frame = W.Window("AuctionDetonatorCoexist")
  frame:SetSize(430, 320) -- room for the longer TradeSkillMaster text
  frame:SetPoint("CENTER", 0, 120)
  frame:SetFrameStrata("DIALOG")
  frame:SetToplevel(true)
  frame:EnableMouse(true)
  frame:SetMovable(true)
  frame:RegisterForDrag("LeftButton")
  frame:SetScript("OnDragStart", frame.StartMoving)
  frame:SetScript("OnDragStop", frame.StopMovingOrSizing)
  frame:Hide()

  local icon = frame:CreateTexture(nil, "ARTWORK")
  icon:SetSize(48, 48)
  icon:SetPoint("TOPLEFT", 18, -36)
  icon:SetTexture("Interface\\Icons\\INV_Misc_Coin_01")
  frame.Icon = icon

  local title = W.Text(frame, "GameFontNormalLarge", L["COEXIST_TITLE"])
  title:SetPoint("TOPLEFT", icon, "TOPRIGHT", 12, -2)
  title:SetPoint("RIGHT", -18, 0)
  title:SetTextColor(1, 0.6, 0.05)
  frame.Title = title

  local body = W.Text(frame, "GameFontHighlight", L["COEXIST_BODY"])
  body:SetPoint("TOPLEFT", title, "BOTTOMLEFT", 0, -8)
  body:SetPoint("RIGHT", -18, 0)
  body:SetWordWrap(true)
  frame.Body = body

  local note = W.Text(frame, "GameFontDisableSmall", L["COEXIST_NOTE"])
  note:SetPoint("TOPLEFT", body, "BOTTOMLEFT", 0, -8)
  note:SetPoint("RIGHT", -18, 0)
  note:SetWordWrap(true)
  frame.Note = note

  frame.OffButton = W.Button(frame, L["COEXIST_TURN_OFF"], 390, 28, Coexist.TurnOffAndReload)
  frame.OffButton.style = "primary"
  frame.OffButton:SetPoint("BOTTOM", 0, 44)

  frame.LaterButton = W.Button(frame, L["COEXIST_LATER"], 190, 24, function()
    frame:Hide()
    MaybeAsk() -- the other addon, when both are on
  end)
  frame.LaterButton:SetPoint("BOTTOMLEFT", 20, 14)

  frame.NeverButton = W.Button(frame, L["COEXIST_NEVER"], 190, 24, function()
    ns.Config.Set(current.option, false)
    frame:Hide()
    MaybeAsk()
  end)
  frame.NeverButton:SetPoint("BOTTOMRIGHT", -20, 14)
end

function Coexist.Show(other)
  if not frame then
    Build()
  end
  current = other or Coexist.ShouldAsk() or current
  asked[current.name] = true
  Fill()
  frame:Show()
end

function Coexist.GetFrame()
  return frame
end

-- A few seconds after login, so the window does not get lost in the loading screen.
-- If the auction house opens first, ask there.
function MaybeAsk()
  if frame and frame:IsShown() then
    return -- one question at a time
  end
  local other = Coexist.ShouldAsk()
  if other then
    Coexist.Show(other)
  end
end

ns.Events.On("Enabled", function()
  if C_Timer and C_Timer.After then
    C_Timer.After(4, MaybeAsk)
  end
end)

ns.Events.OnGame("AUCTION_HOUSE_SHOW", MaybeAsk)
