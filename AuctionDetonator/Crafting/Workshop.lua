-- Auction Detonator: the Goblin Workshop. One list of work, one button:
--   * craft: the crafting queue (Crafting/Queue.lua), every recipe you put there (the Profit "+" too),
--     as many as the queue asks and your bags allow;
--   * disenchant: the items in your bags that pay more as materials (Trade/Destroy.lua).
-- The button does the next step: it opens the right profession window, crafts all of one recipe,
-- or disenchants one item. The game wants a click for each of them (a spell cast on an item, or a
-- craft, only starts from a click or a key), so you click once per step: the button moves on by itself.
local _, ns = ...

local Workshop = {}
ns.Workshop = Workshop

local Plain = ns.Compat.Plain
local L = ns.L

local MINING, SMELTING = 186, 2656 -- Mining's window opens with the Smelting spell
Workshop.CRAFT_GAP = 6 -- seconds without a craft cast: the last craft is over
Workshop.CAST_GAP = 1.5 -- seconds after a disenchant click before the next one can go

-- picked: { [bag:slot:itemID] = true | false } what you changed on the disenchant list (this session).
local state = { picked = {}, crafting = nil, castAt = nil, lootOpen = false }

local function Now()
  return GetTime and GetTime() or 0
end

local function Changed()
  ns.Events.Fire("WorkshopChanged")
end

---------------------------------------------------------------- settings

function Workshop.DoCraft()
  return ns.Config.Get("workshopCraft") ~= false
end

function Workshop.DoDisenchant()
  return ns.Config.Get("workshopDisenchant") ~= false
end

function Workshop.SetDoCraft(value)
  ns.Config.Set("workshopCraft", value and true or false)
  Changed()
end

function Workshop.SetDoDisenchant(value)
  ns.Config.Set("workshopDisenchant", value and true or false)
  Changed()
end

function Workshop.Wheel()
  return ns.Config.Get("workshopWheel") ~= false
end

function Workshop.SetWheel(value)
  ns.Config.Set("workshopWheel", value and true or false)
  Workshop.UpdateWheel()
end

---------------------------------------------------------------- the crafts

-- Units of an item in your bags right now.
local function InBags(itemID)
  if C_Item and C_Item.GetItemCount then
    return Plain(C_Item.GetItemCount(itemID)) or 0
  end
  if GetItemCount then
    return Plain(GetItemCount(itemID)) or 0
  end
  return 0
end

-- Does this character know the recipe?
local function Knows(recipeID)
  local recipe = ns.Crafting.GetRecipe(recipeID)
  if recipe and recipe.learned ~= false and recipe.p then
    return true
  end
  return ns.Crafting.Knows(recipeID)
end

-- How many crafts your bags allow now (at most `most`).
local function Ready(reagents, most)
  for _, reagent in ipairs(reagents or {}) do
    most = math.min(most, math.floor(InBags(reagent[1]) / math.max(reagent[2], 1)))
  end
  return math.max(0, most)
end

-- The crafts of the queue: { kind = "craft", recipeID, name, profession, output, count, ready,
-- known, reagents }. Recipes another character knows stay on the list (known = false).
function Workshop.CraftSteps()
  local steps = {}
  for _, line in ipairs(ns.CraftQueue.Lines()) do
    if line.crafts > 0 then
      steps[#steps + 1] = { kind = "craft", recipeID = line.recipeID, name = line.name, profession = line.profession,
        output = line.output, count = line.crafts, ready = Ready(line.reagents, line.crafts),
        known = Knows(line.recipeID), reagents = line.reagents, profit = line.profit }
    end
  end
  return steps
end

---------------------------------------------------------------- the disenchants

-- The tick belongs to the item (its link: the same item after the bags are sorted), never to its
-- place in the bags: an item you unticked to keep moved to another slot, was ticked again by
-- default, and the next click disenchanted it (12/11/2026). Two items with the very same link
-- share the tick.
local function Key(candidate)
  return tostring(candidate.link or candidate.itemID)
end

-- Ticked by default (owner, 11/11/2026): every green (or lower) item, bound or not, also when the
-- auction house or a vendor pays more: you brought them to the Workshop to disenchant them, and
-- ticking them one by one was the complaint. Blue and better items wait for your tick (or for
-- "Tick all"): a turn of the wheel must never eat one by mistake, and nothing gives it back.
-- Neither is an item the verdict says to keep (the crafting queue uses it) or calls about the same
-- (Engine/Verdict.lua): those wait for your tick too.
function Workshop.DefaultPick(candidate)
  return (candidate.quality or 2) <= 2 and not candidate.keep and not candidate.tie
end

function Workshop.IsPicked(candidate)
  local picked = state.picked[Key(candidate)]
  if picked == nil then
    return Workshop.DefaultPick(candidate)
  end
  return picked
end

function Workshop.TogglePick(candidate)
  state.picked[Key(candidate)] = not Workshop.IsPicked(candidate)
  Changed()
end

-- Every item of the disenchant list ticked (true) or unticked (false).
function Workshop.PickAll(value)
  for _, candidate in ipairs(ns.Destroy.Candidates()) do
    state.picked[Key(candidate)] = value and true or false
  end
  Changed()
end

-- Are all of them ticked? (nil: the list is empty)
function Workshop.AllPicked()
  local any = false
  for _, candidate in ipairs(ns.Destroy.Candidates()) do
    any = true
    if not Workshop.IsPicked(candidate) then
      return false
    end
  end
  return any or nil
end

-- { kind = "disenchant", candidate, picked } for each item in your bags you can disenchant.
function Workshop.DisenchantSteps()
  local steps = {}
  for _, candidate in ipairs(ns.Destroy.Candidates()) do
    steps[#steps + 1] = { kind = "disenchant", candidate = candidate, picked = Workshop.IsPicked(candidate) }
  end
  return steps
end

---------------------------------------------------------------- the next step

local function Casting()
  for _, read in ipairs({ UnitCastingInfo or false, UnitChannelInfo or false }) do
    if read and Plain((read("player"))) then
      return true
    end
  end
  return CastingInfo ~= nil and Plain((CastingInfo())) ~= nil
end

local function ProfessionID(name)
  for _, profession in ipairs(ns.Account.Me().professions or {}) do
    if profession.name == name then
      return profession.id
    end
  end
  return nil
end

-- The spell that opens a profession window (by name; Mining opens with Smelting).
local function OpenSpell(professionName)
  if ProfessionID(professionName) == MINING then
    if C_Spell and C_Spell.GetSpellName then
      return Plain(C_Spell.GetSpellName(SMELTING)) or professionName
    end
    return GetSpellInfo and Plain((GetSpellInfo(SMELTING))) or professionName
  end
  return professionName
end
Workshop.OpenSpell = OpenSpell

-- The next thing the button does:
--   { kind = "wait" }: a cast or a loot window is still going;
--   { kind = "craft", step, n }: craft n of a recipe (its profession window is open);
--   { kind = "open", step, spell, skillLine }: open the profession window of the next craft;
--   { kind = "disenchant", step }: disenchant one item;
--   nil: nothing to do.
function Workshop.Next()
  if Casting() or state.lootOpen then
    return { kind = "wait" }
  end
  if state.crafting and Now() - state.crafting.at < Workshop.CRAFT_GAP then
    return { kind = "wait" }
  end
  state.crafting = nil
  if state.castAt and Now() - state.castAt < Workshop.CAST_GAP then
    return { kind = "wait" }
  end
  if Workshop.DoCraft() then
    local open = ns.Crafting.OpenProfession()
    local first
    for _, step in ipairs(Workshop.CraftSteps()) do
      if step.known and step.ready > 0 then
        if open and open.name == step.profession then
          return { kind = "craft", step = step, n = step.ready }
        end
        first = first or step
      end
    end
    if first then
      return { kind = "open", step = first, spell = OpenSpell(first.profession), skillLine = ProfessionID(first.profession) }
    end
  end
  if Workshop.DoDisenchant() and ns.Destroy.Known() then
    for _, step in ipairs(Workshop.DisenchantSteps()) do
      if step.picked and ns.Destroy.StillThere(step.candidate) then
        return { kind = "disenchant", step = step }
      end
    end
  end
  return nil
end

-- The text of the button for an action.
function Workshop.Label(action)
  if not action then
    return L["WORK_NOTHING"]
  elseif action.kind == "wait" then
    return L["WORK_WAIT"]
  elseif action.kind == "craft" then
    return string.format(L["CRAFTP_CRAFT_NEXT"], action.step.name or "?", action.n)
  elseif action.kind == "open" then
    return string.format(L["WORK_OPEN"], action.step.profession or "?")
  end
  return string.format(L["DESTROY_NEXT"], action.step.candidate.name or "?")
end

---------------------------------------------------------------- the secure button

local button
local armed -- what this click does (set just before the click, done just after it)

-- Forever (and any game with it): the profession window opens with a plain call.
local function CanOpenDirect()
  return C_TradeSkillUI ~= nil and C_TradeSkillUI.OpenTradeSkill ~= nil
end

local wheel -- the mouse wheel's button (Workshop.UpdateWheel): the same step as the main button

local function ClearAttributes(target)
  for _, name in ipairs({ "type", "spell", "target-bag", "target-slot", "macrotext" }) do
    target:SetAttribute(name, nil)
  end
end

-- Just before the click: the next step, and what the secure part of the button must do for it.
-- Disenchant: the spell, then the item in that bag slot (the game only puts the item under the
-- spell when the spell waits for one: never a plain "use", which would equip it).
function Workshop.PreClick(self)
  armed = nil
  local target = self or button
  if not target or ns.Compat.InCombat() then
    return
  end
  ClearAttributes(target)
  local action = Workshop.Next()
  if not action or action.kind == "wait" then
    return
  end
  if action.kind == "disenchant" then
    local candidate = action.step.candidate
    local spell = ns.Destroy.SpellName()
    if not spell then
      return
    end
    target:SetAttribute("type", "spell")
    target:SetAttribute("spell", spell)
    target:SetAttribute("target-bag", candidate.bag)
    target:SetAttribute("target-slot", candidate.slot)
  elseif action.kind == "open" and not CanOpenDirect() then
    target:SetAttribute("type", "macro")
    target:SetAttribute("macrotext", "/cast " .. action.spell)
  end
  armed = action
end

-- MUST run inside a click or a key (the button's PostClick, or a button of ours like the Cooldowns
-- view's Craft): crafts n of a recipe in the open profession window, and the button waits for it.
-- True when the game took it.
function Workshop.Craft(recipeID, n, name)
  local ok = ns.TSAPI() and ns.TSAPI().CraftRecipe and pcall(ns.TSAPI().CraftRecipe, recipeID, n)
  if ok then
    state.crafting = { recipeID = recipeID, left = n, at = Now() }
    ns.Events.Fire("WorkshopStatus", string.format(L["CRAFTP_CRAFTING"], n, name or "?"))
  else
    ns.Events.Fire("WorkshopStatus", L["CRAFTP_FAILED"])
  end
  return ok == true
end

-- Just after the click: crafts, opens the window, or writes the disenchant down for the book.
function Workshop.PostClick()
  local action = armed
  armed = nil
  if not action then
    Changed()
    return
  end
  if action.kind == "craft" then
    Workshop.Craft(action.step.recipeID, action.n, action.step.name)
  elseif action.kind == "open" then
    if CanOpenDirect() and action.skillLine then
      pcall(C_TradeSkillUI.OpenTradeSkill, action.skillLine)
    end
  elseif action.kind == "disenchant" then
    state.castAt = Now()
    ns.Destroy.NoteCast(action.step.candidate)
  end
  Changed()
end

-- One click, one action: the button listens to the press or the release, as the game's own
-- action buttons do (the "cast on key down" option).
local function ClickPhase()
  local down = GetCVarBool and GetCVarBool("ActionButtonUseKeyDown")
  return down and "LeftButtonDown" or "LeftButtonUp"
end

-- The button lives on UIParent (a secure frame), shown over a frame of ours (`host`).
function Workshop.AttachButton(host)
  if ns.Compat.InCombat() then
    return nil
  end
  if not button then
    button = CreateFrame("Button", "AuctionDetonatorWorkshopButton", UIParent,
      "SecureActionButtonTemplate, UIPanelButtonTemplate")
    button:SetSize(300, 32)
    button:SetFrameStrata("DIALOG")
    button.style = "primary"
    ns.Widgets.ApplyFlatTheme(button, true)
    button.Text = button.Text or (button.GetFontString and button:GetFontString())
    button:SetScript("PreClick", Workshop.PreClick)
    button:SetScript("PostClick", Workshop.PostClick)
  end
  button:RegisterForClicks(ClickPhase())
  button:ClearAllPoints()
  button:SetPoint("CENTER", host, "CENTER")
  button:Show()
  Workshop.UpdateButton()
  Workshop.UpdateWheel()
  return button
end

function Workshop.HideButton()
  if button and not ns.Compat.InCombat() then
    button:Hide()
  end
  Workshop.UpdateWheel()
end

-- "Disenchant with wheel": while the Workshop is open (its button shown), out of combat, each turn
-- of the mouse wheel clicks a hidden secure button that does the same step as the main one. The
-- game wants a click or key for each disenchant: a turn of the wheel is one. A turn may come as a
-- press and a release: the second finds the cast going on and does nothing. Closing the window or
-- a fight gives the wheel back to the camera.
local WHEEL_KEYS = { "MOUSEWHEELUP", "MOUSEWHEELDOWN" }

function Workshop.UpdateWheel()
  if ns.Compat.InCombat() or not (SetOverrideBindingClick and ClearOverrideBindings) then
    return
  end
  if ns.Compat.IsGamepadUI() then
    return -- the Gamepad UI keeps its own stack of key bindings: we set none (the button still works)
  end
  local on = Workshop.Wheel() and button ~= nil and button:IsShown()
  if on and not wheel then
    wheel = CreateFrame("Button", "AuctionDetonatorWorkshopWheel", UIParent, "SecureActionButtonTemplate")
    wheel:RegisterForClicks("AnyUp", "AnyDown")
    wheel:SetScript("PreClick", Workshop.PreClick)
    wheel:SetScript("PostClick", Workshop.PostClick)
  end
  if not wheel then
    return
  end
  ClearOverrideBindings(wheel)
  if on then
    for _, key in ipairs(WHEEL_KEYS) do
      SetOverrideBindingClick(wheel, true, key, "AuctionDetonatorWorkshopWheel")
    end
  end
  wheel.on = on
end

function Workshop.WheelOn()
  return wheel ~= nil and wheel.on == true
end

function Workshop.GetButton()
  return button
end

function Workshop.UpdateButton()
  if not (button and button:IsShown()) then
    return
  end
  local action = Workshop.Next()
  local text = Workshop.Label(action)
  if button.SetText then
    button:SetText(text)
  elseif button.Text then
    button.Text:SetText(text)
  end
end

---------------------------------------------------------------- events

local function PlayerCast(unit, spellID)
  return unit == "player" and state.crafting and Plain(spellID) == state.crafting.recipeID
end

ns.Events.OnGame("UNIT_SPELLCAST_START", function(_, unit, _, spellID)
  if PlayerCast(unit, spellID) then
    state.crafting.at = Now()
  end
end)

ns.Events.OnGame("UNIT_SPELLCAST_SUCCEEDED", function(_, unit, _, spellID)
  if PlayerCast(unit, spellID) then
    state.crafting.left = state.crafting.left - 1
    state.crafting.at = Now()
    if state.crafting.left <= 0 then
      state.crafting = nil
    end
    Changed()
  end
end)

local function Stopped(_, unit, _, spellID)
  if unit ~= "player" then
    return
  end
  if PlayerCast(unit, spellID) then
    state.crafting = nil
  end
  if Plain(spellID) == ns.Destroy.SPELL then
    state.castAt = nil
  end
  Changed()
end
ns.Events.OnGame("UNIT_SPELLCAST_INTERRUPTED", Stopped)
ns.Events.OnGame("UNIT_SPELLCAST_FAILED", Stopped)
ns.Events.OnGame("UNIT_SPELLCAST_STOP", function(_, unit)
  if unit == "player" then
    Changed()
  end
end)

ns.Events.OnGame("TRADE_SKILL_CLOSE", function()
  state.crafting = nil
  Changed()
end)

-- Loot left in an open loot window would be lost by the next disenchant: the button waits.
ns.Events.OnGame("LOOT_OPENED", function()
  state.lootOpen = true
  state.castAt = nil
  Changed()
end)
ns.Events.OnGame("LOOT_CLOSED", function()
  state.lootOpen = false
  Changed()
end)

ns.Events.OnGame("BAG_UPDATE_DELAYED", function()
  if ns.enabled and button and button:IsShown() then
    Changed()
  end
end)

-- Into combat: the secure button must go now (it cannot change while you fight). It also lets go
-- of our window, so the window can move while you fight.
ns.Events.OnGame("PLAYER_REGEN_DISABLED", function()
  if button then
    button:Hide()
    button:ClearAllPoints()
    button:SetPoint("CENTER", UIParent, "CENTER")
  end
  if wheel and ClearOverrideBindings then
    ClearOverrideBindings(wheel) -- the wheel is the camera's again in a fight
    wheel.on = false
  end
end)

-- Out of combat: the button comes back if the Workshop is open.
ns.Events.OnGame("PLAYER_REGEN_ENABLED", function()
  if ns.enabled then
    Changed()
  end
end)

-- Test hooks.
function Workshop._Reset()
  state.picked, state.crafting, state.castAt, state.lootOpen = {}, nil, nil, false
end
