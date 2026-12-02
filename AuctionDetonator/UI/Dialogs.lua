-- AuctionDetonator: two small windows. One asks for a line of text. One shows or takes a big text.
local ADDON_NAME, ns = ...

local Dialogs = {}
ns.Dialogs = Dialogs

local L = ns.L

-- Every question is our own small window, never the game's popup (StaticPopup_Show). A popup an
-- addon opened leaves its mark on the game's popup window, and the game's own questions in that
-- window then fail: buying a bank slot did nothing with the addon on (08/11/2026). The one exception
-- is the reload question ("reloading the interface" below): WoW: Forever reloads only from there,
-- and the reload clears the mark. In the Gamepad UI
-- the game's popup also took the controller (06/11/2026); there the box never takes the keyboard by
-- itself (click it to type).
local askFrame

local function CreateAskFrame()
  local frame = ns.Widgets.Window("AuctionDetonatorAskFrame")
  frame:SetSize(360, 140)
  frame:SetPoint("CENTER", 0, 120)
  frame:SetFrameStrata("DIALOG")
  frame:EnableMouse(true)
  frame:Hide()
  ns.Widgets.CloseOnEscape("AuctionDetonatorAskFrame")

  frame.Prompt = ns.Widgets.Readable(frame:CreateFontString(nil, "OVERLAY", "GameFontHighlight"))
  frame.Prompt:SetPoint("TOPLEFT", 14, -32)
  frame.Prompt:SetPoint("RIGHT", -14, 0)
  frame.Prompt:SetJustifyH("LEFT")
  frame.Prompt:SetWordWrap(true)

  -- kind: "click" or "key" (how the answer came: a reload needs to know).
  local function Answer(yes, kind)
    local onYes, onNo, box = frame.onYes, frame.onNo, frame.Box
    local text = box:IsShown() and box:GetText() or nil
    frame.onYes, frame.onNo = nil, nil
    frame:Hide()
    if yes and onYes then
      onYes(text, kind or "click")
    elseif not yes and onNo then
      onNo()
    end
  end

  local box = CreateFrame("EditBox", nil, frame, "InputBoxTemplate")
  box:SetAutoFocus(false)
  box:SetSize(320, 24)
  box:SetPoint("BOTTOMLEFT", 20, 44)
  box:SetMaxLetters(60)
  box:SetScript("OnEnterPressed", function()
    Answer(true, "key")
  end)
  box:SetScript("OnEscapePressed", box.ClearFocus)
  frame.Box = box

  frame.Accept = CreateFrame("Button", nil, frame, "UIPanelButtonTemplate")
  frame.Accept.style = "primary"
  frame.Accept:SetSize(120, 22)
  frame.Accept:SetPoint("BOTTOMRIGHT", -12, 12)
  frame.Accept:SetScript("OnClick", function()
    Answer(true, "click")
  end)
  frame.Cancel = CreateFrame("Button", nil, frame, "UIPanelButtonTemplate")
  frame.Cancel:SetSize(120, 22)
  frame.Cancel:SetPoint("RIGHT", frame.Accept, "LEFT", -8, 0)
  frame.Cancel:SetScript("OnClick", function()
    Answer(false)
  end)
  -- A hook, never SetScript: that threw away what the window itself does when it closes (its place,
  -- and the controller going back to the window that asked: it stayed on this closed question,
  -- Furi3nt's report, 13/11/2026).
  frame:HookScript("OnHide", function()
    box:ClearFocus()
  end)
  -- Enter answers Yes, as on the game's own popups (the other keys go on to the game).
  ns.Widgets.ScreenKeys(frame, function(self, key)
    if (key == "ENTER" or key == "NUMPADENTER") and self.onYes and self.enterYes then
      Answer(true, "key")
      return true
    end
    return false
  end)
  return frame
end

-- Our own question: prompt, an optional text box, two answers. onYes(text) or onNo().
function Dialogs.Choice(prompt, withBox, yesText, noText, onYes, onNo)
  askFrame = askFrame or CreateAskFrame()
  Dialogs.askFrame = askFrame
  askFrame.Prompt:SetText(prompt or "")
  askFrame.Box:SetText("")
  askFrame.Box:SetShown(withBox == true)
  -- Tall enough for the whole question (the data question is long).
  local textHeight = askFrame.Prompt.GetStringHeight and askFrame.Prompt:GetStringHeight() or 0
  askFrame:SetHeight(math.max(withBox and 140 or 110, 32 + (textHeight or 0) + (withBox and 74 or 46)))
  askFrame.Accept:SetText(yesText or OKAY)
  askFrame.Cancel:SetText(noText or CANCEL)
  askFrame.onYes, askFrame.onNo = onYes, onNo
  askFrame.enterYes = false -- Enter answers only the questions that say so (never a choice like Share)
  askFrame:Show()
  if withBox and not ns.Compat.IsGamepadUI() then
    askFrame.Box:SetFocus() -- keyboard and mouse: type at once (the Gamepad UI waits for a click)
  end
  return askFrame
end

function Dialogs.Ask(prompt, callback)
  Dialogs.Choice(prompt, true, OKAY, CANCEL, callback)
end

function Dialogs.Confirm(prompt, callback)
  Dialogs.Choice(prompt, false, YES, NO, function()
    callback()
  end)
end

---------------------------------------------------------------- reloading the interface
-- C_UI.Reload needs the player's own key or click, and WoW: Forever turns down a reload asked from
-- a window of ours: the game blocked "reload()" from a click on our Yes (10/11/2026), and a secure
-- button with a "/reload" macro too. Its own popup window works: there Yes (or Enter) reloads, as
-- up to v0.21.7. So the reload, and only the reload, asks in the game's popup:
--   * Dialogs.ConfirmReload asks there at once; a reload of ours the game turns down (Dialogs.Reload,
--     from a button of ours) asks there too;
--   * a popup an addon opened keeps our mark until the next reload (the game's next questions, like
--     buying a bank slot, can then fail). Yes reloads, which clears it. After No a chat line says
--     that /reload fixes it, and if the game blocks something later it says so again, once;
--   * the Gamepad UI never gets the game's popup (it froze the controller, 06/11/2026): our window
--     asks there, and a chat line says to type /reload when the game turns it down;
--   * /reload typed in the chat always works. We never write it in the chat box for you: the game's
--     functions that open the chat box leave our mark on it (a /cast or /use typed later failed).
-- A way the game turned down is remembered (reloadBlocked): next time the working way comes at
-- once. Every action of ours the game blocks is also kept by name (/adeto errors, and the last ones
-- in the saved file).

local function ReloadCommand()
  local slash = rawget(_G, "SLASH_RELOAD1")
  return type(slash) == "string" and slash:sub(1, 1) == "/" and slash or "/reload"
end

-- Says how to reload by hand: /reload typed in the chat is the game's own command, always allowed.
function Dialogs.TypeReload()
  ns.Print(L["RELOAD_PRESS_ENTER"], ReloadCommand())
  return true
end

local pending -- the reload we asked for and still wait on: { kind }
local popupMark -- the game's popup was opened by us this session (the reload itself clears it)

local function BlockedWays()
  local blocked = ns.Config.Get("reloadBlocked")
  if type(blocked) ~= "table" then
    blocked = {}
    ns.Config.Set("reloadBlocked", blocked)
  end
  return blocked
end

local function GameReload()
  return (C_UI and C_UI.Reload) or rawget(_G, "ReloadUI")
end

-- Asks the game to reload now; a moment later, still here: it was turned down.
local function Ask(kind)
  local reload = GameReload()
  if not reload then
    return false
  end
  local mine = { kind = kind }
  pending = mine
  reload()
  if C_Timer and C_Timer.After then
    C_Timer.After(1, function()
      if pending == mine then
        Dialogs.TurnedDown()
      end
    end)
  end
  return true
end

-- The game's popup can ask: not in the Gamepad UI, and not when it was turned down before.
local function PopupWorks()
  return type(rawget(_G, "StaticPopup_Show")) == "function" and type(StaticPopupDialogs) == "table"
    and not ns.Compat.IsGamepadUI() and not BlockedWays().popup
end

-- The only question of ours in the game's popup (see above). Never assign StaticPopupDialogs itself:
-- only our own key in it.
if type(StaticPopupDialogs) == "table" then
  StaticPopupDialogs["AUCTIONDETONATOR_RELOAD"] = {
    text = "%s",
    button1 = YES,
    button2 = NO,
    timeout = 0,
    whileDead = true,
    hideOnEscape = true,
    enterClicksFirstButton = true,
    OnAccept = function(_, data)
      if data and data.onYes then
        data.onYes()
      end
      Ask("popup")
    end,
    OnCancel = function()
      ns.Print(L["RELOAD_LATER"], ReloadCommand())
    end,
  }
end

local function ShowPopup(prompt, onYes)
  popupMark = true
  StaticPopup_Show("AUCTIONDETONATOR_RELOAD", (prompt or "") .. "\n\n" .. L["RELOAD_ENTER_HINT"], nil,
    { onYes = onYes })
  return true
end

-- The game turned our reload down: it said so (ADDON_ACTION_BLOCKED), or we are still here a moment
-- after asking. Next: the game's popup, or the chat line.
function Dialogs.TurnedDown()
  if not pending then
    return
  end
  local kind = pending.kind
  pending = nil
  BlockedWays()[kind] = true
  if PopupWorks() then
    ShowPopup(L["RELOAD_ASK"])
  else
    Dialogs.TypeReload()
  end
end

-- MUST run in the key or click that asked for it. kind: "key" (Enter on a question of ours) or
-- "click" (a button of ours).
-- Returns true when the reload was asked from the game. A way turned down before goes straight to
-- the game's popup (or the chat line).
function Dialogs.Reload(kind)
  kind = kind or "click"
  if BlockedWays()[kind] or not GameReload() then
    if PopupWorks() then
      ShowPopup(L["RELOAD_ASK"])
    else
      Dialogs.TypeReload()
    end
    return false
  end
  return Ask(kind)
end

-- Asks, and Yes (a click, or Enter) reloads. onYes runs just before the reload. In the game's popup
-- when it can ask, else in our window.
function Dialogs.ConfirmReload(prompt, onYes)
  if PopupWorks() then
    return ShowPopup(prompt, onYes)
  end
  local frame = Dialogs.Choice((prompt or "") .. "\n\n" .. L["RELOAD_ENTER_HINT"], false, YES, NO, function(_, kind)
    if onYes then
      onYes()
    end
    Dialogs.Reload(kind == "key" and "key" or "click")
  end)
  frame.enterYes = true
  return frame
end

-- The game blocked an action of ours: kept by name. After our reload question in the game's popup
-- (No, no reload yet), a blocked action of the game's own is most likely that mark: say once that
-- /reload fixes it.
Dialogs.BLOCKED_KEPT = 20
local toldMark
local function OnBlocked(_, addon, functionName)
  if addon ~= ADDON_NAME then
    return
  end
  functionName = tostring(functionName)
  if #ns.errors < 30 then
    ns.errors[#ns.errors + 1] = { where = "blocked by the game", text = functionName .. (pending and (" (" .. pending.kind .. ")") or "") }
  end
  local db = AUCTIONDETONATOR_DB
  if type(db) == "table" then
    db.blocked = type(db.blocked) == "table" and db.blocked or {}
    -- g: the Gamepad UI was on; w: our auction house window was the one in sight.
    table.insert(db.blocked, { t = time(), f = functionName, k = pending and pending.kind or nil,
      g = ns.Compat.IsGamepadUI() or nil, w = (ns.Tabs and ns.Tabs.IsOurUI and ns.Tabs.IsOurUI()) or nil })
    while #db.blocked > Dialogs.BLOCKED_KEPT do
      table.remove(db.blocked, 1)
    end
  end
  -- The game names the call as it was written: "reload()" (10/11/2026), so in any case.
  if pending and functionName:lower():find("reload", 1, true) then
    Dialogs.TurnedDown()
  elseif popupMark and not toldMark then
    toldMark = true
    ns.Print(L["RELOAD_FIXES_BLOCK"], ReloadCommand())
  end
end
ns.Events.OnGame("ADDON_ACTION_BLOCKED", OnBlocked)
ns.Events.OnGame("ADDON_ACTION_FORBIDDEN", OnBlocked)

function Dialogs.ForgetReloadForTests()
  pending, popupMark, toldMark = nil, nil, nil
  ns.Config.Set("reloadBlocked", {})
end

-- Asks for a price with one box for gold, silver and copper (typing "1g 20s" by hand was easy to
-- get wrong). callback(copper) on OK or Enter; an empty price gives nil when allowEmpty is set
-- (e.g. "no target"), else OK waits for a price.
local moneyFrame

local function CreateMoneyFrame()
  local frame = ns.Widgets.Window("AuctionDetonatorMoneyFrame")
  frame:SetSize(340, 132)
  frame:SetPoint("CENTER", 0, 120)
  frame:SetFrameStrata("DIALOG")
  frame:EnableMouse(true)
  frame:Hide()
  ns.Widgets.CloseOnEscape("AuctionDetonatorMoneyFrame")

  frame.Prompt = ns.Widgets.Readable(frame:CreateFontString(nil, "OVERLAY", "GameFontHighlight"))
  frame.Prompt:SetPoint("TOPLEFT", 14, -32)
  frame.Prompt:SetPoint("RIGHT", -14, 0)
  frame.Prompt:SetJustifyH("LEFT")
  frame.Prompt:SetWordWrap(true)

  local function Accept()
    local copper = frame.Money:GetCopper()
    if copper <= 0 and not frame.allowEmpty then
      return
    end
    local callback = frame.callback
    frame:Hide()
    if callback then
      callback(copper > 0 and copper or nil)
    end
  end
  frame.Money = ns.Widgets.MoneyInput(frame, nil, Accept)
  frame.Money:SetPoint("BOTTOMLEFT", 10, 42)

  frame.Accept = CreateFrame("Button", nil, frame, "UIPanelButtonTemplate")
  frame.Accept.style = "primary"
  frame.Accept:SetSize(100, 22)
  frame.Accept:SetPoint("BOTTOMRIGHT", -12, 12)
  frame.Accept:SetText(OKAY)
  frame.Accept:SetScript("OnClick", Accept)
  frame.Cancel = CreateFrame("Button", nil, frame, "UIPanelButtonTemplate")
  frame.Cancel:SetSize(100, 22)
  frame.Cancel:SetPoint("RIGHT", frame.Accept, "LEFT", -8, 0)
  frame.Cancel:SetText(CANCEL)
  frame.Cancel:SetScript("OnClick", function()
    frame:Hide()
  end)
  frame:HookScript("OnHide", function()
    frame.Money:ClearFocusAll()
  end)
  return frame
end

function Dialogs.AskMoney(prompt, copper, callback, allowEmpty)
  moneyFrame = moneyFrame or CreateMoneyFrame()
  Dialogs.moneyFrame = moneyFrame
  moneyFrame.Prompt:SetText(prompt)
  moneyFrame.callback, moneyFrame.allowEmpty = callback, allowEmpty
  if copper and copper > 0 then
    moneyFrame.Money:SetCopper(copper)
  else
    for _, box in ipairs(moneyFrame.Money.boxes) do
      box:SetText("")
    end
  end
  moneyFrame:Show()
  local first = moneyFrame.Money.boxes[1]
  first:SetFocus()
  first:HighlightText()
end

local textFrame

local function CreateTextFrame()
  local frame = ns.Widgets.Window("AuctionDetonatorTextFrame")
  frame:SetSize(520, 320)
  frame:SetPoint("CENTER")
  frame:SetFrameStrata("DIALOG")
  frame:SetMovable(true)
  frame:EnableMouse(true)
  frame:RegisterForDrag("LeftButton")
  frame:SetScript("OnDragStart", frame.StartMoving)
  frame:SetScript("OnDragStop", frame.StopMovingOrSizing)
  ns.Widgets.CloseOnEscape("AuctionDetonatorTextFrame")

  frame.Hint = ns.Widgets.Readable(frame:CreateFontString(nil, "OVERLAY", "GameFontNormalSmall"))
  frame.Hint:SetPoint("TOPLEFT", 14, -30)
  frame.Hint:SetPoint("RIGHT", -14, 0)
  frame.Hint:SetJustifyH("LEFT")

  local scroll = CreateFrame("ScrollFrame", nil, frame, "UIPanelScrollFrameTemplate")
  scroll:SetPoint("TOPLEFT", 12, -50)
  scroll:SetPoint("BOTTOMRIGHT", -32, 42)

  local edit = CreateFrame("EditBox", nil, scroll)
  edit:SetMultiLine(true)
  edit:SetAutoFocus(false)
  edit:SetFontObject("ChatFontNormal")
  edit:SetWidth(460)
  edit:SetMaxLetters(0)
  edit:SetScript("OnEscapePressed", function()
    frame:Hide()
  end)
  scroll:SetScrollChild(edit)
  frame.Edit = edit

  frame.Accept = CreateFrame("Button", nil, frame, "UIPanelButtonTemplate")
  frame.Accept.style = "primary"
  frame.Accept:SetSize(120, 22)
  frame.Accept:SetPoint("BOTTOMRIGHT", -12, 12)
  frame.Accept:SetScript("OnClick", function()
    local callback = frame.callback
    frame:Hide()
    if callback then
      callback(edit:GetText())
    end
  end)

  frame.Close = CreateFrame("Button", nil, frame, "UIPanelButtonTemplate")
  frame.Close:SetSize(100, 22)
  frame.Close:SetPoint("RIGHT", frame.Accept, "LEFT", -8, 0)
  frame.Close:SetText(CLOSE)
  frame.Close:SetScript("OnClick", function()
    frame:Hide()
  end)
  return frame
end

-- Shows text to copy (callback nil) or an empty box to paste into (callback set).
function Dialogs.ShowText(title, hint, text, acceptLabel, callback)
  textFrame = textFrame or CreateTextFrame()
  textFrame.Title:SetText(title)
  textFrame.Hint:SetText(hint or "")
  textFrame.callback = callback
  textFrame.Edit:SetText(text or "")
  if callback then
    textFrame.Accept:SetText(acceptLabel or OKAY)
    textFrame.Accept:Show()
  else
    textFrame.Accept:Hide()
  end
  textFrame:Show()
  textFrame.Edit:SetFocus()
  if text and text ~= "" then
    textFrame.Edit:HighlightText()
  end
end

function Dialogs.ExportPrices()
  local text, count = ns.Share.Export()
  Dialogs.ShowText(L["SHARE_EXPORT_TITLE"], string.format(L["SHARE_EXPORT_HINT"], count), text)
end

function Dialogs.ImportPrices()
  Dialogs.ShowText(L["SHARE_IMPORT_TITLE"], L["SHARE_IMPORT_HINT"], "", L["IMPORT"], function(text)
    local count, keyOrError = ns.Share.Import(text)
    if count then
      ns.Print(L["SHARE_IMPORTED"], count, keyOrError)
    else
      ns.Print(L[keyOrError or "IMPORT_BAD"])
    end
  end)
end
