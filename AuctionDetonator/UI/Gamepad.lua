-- AuctionDetonator: the controller in our own windows (WoW: Forever's Gamepad UI), 11/11/2026.
--
-- With the Gamepad UI on, the game moves the controller through its own windows (its "smart
-- navigation"), and hooks every button it finds in them. A button of ours inside a game window got
-- those hooks too: when our code turned it on or off, or made a frame next to it, the game's own
-- gamepad code ran inside ours and its protected calls were blocked
-- ("AuctionDetonator tried to call the protected function SetPreferredGamepadInteractTarget()",
-- 13 times in a row for one player, then the controller stops). The cure is to stay out:
--   * nothing of ours is ever a child of a game window (the auction house lives in our own window,
--     UI/Tabs.lua; the mail too; the side panels are windows of their own);
--   * we never call the game's gamepad managers, never open its context menus, never touch its
--     panels (ShowUIPanel, HideUIPanel), never set a key binding, never add to UISpecialFrames;
--   * our windows read the controller through one frame of ours (this file), the way a frame reads
--     the keyboard: a button we use stops there, every other one goes on to the game.
--
-- The buttons, while a window of ours has the controller:
--   D-pad            the next button in that direction (by where the buttons are on the screen)
--   A   (PAD1)       click; a text box takes the keyboard
--   X   (PAD3)       the other click (right button)
--   B   (PAD2)       leave a text box; else close the window (a side panel: give the controller back)
--   LB / RB          the screen or view before / after (the windows that have tabs)
--   LT / RT          scroll the list under the highlight up / down
--   R3  (PADRSTICK)  the controller goes to the game's window, or to the next window of ours
-- In a fight the frame is off: every button is the game's (a frame may not change who gets the keys
-- in combat).
--
-- Gamepad.Works(): a controller button reached our frame this session. Only then do our windows
-- take the place of the game's ones in the Gamepad UI (UI/Tabs.lua, UI/MailWindow.lua); until then
-- the game's own windows stay, where the controller works by itself.
local _, ns = ...

local Gamepad = {}
ns.Gamepad = Gamepad

local L = ns.L
local W -- ns.Widgets, loaded before this file

Gamepad.KEYS = {
  up = "PADDUP", down = "PADDDOWN", left = "PADDLEFT", right = "PADDRIGHT",
  click = "PAD1", back = "PAD2", other = "PAD3",
  before = "PADLSHOULDER", after = "PADRSHOULDER",
  scrollUp = "PADLTRIGGER", scrollDown = "PADRTRIGGER",
  switch = "PADRSTICK",
}
local KEYS = Gamepad.KEYS
local DIRECTION = { [KEYS.up] = "up", [KEYS.down] = "down", [KEYS.left] = "left", [KEYS.right] = "right" }
local CLICKABLE = { Button = true, CheckButton = true, EditBox = true, Slider = true }
local SCROLL_STEPS = 3

local windows = {}    -- every window of ours that can take the controller: { frame = , opts = }
local owner           -- the window that has the controller (its entry), or nil: the game has it
local focus           -- the widget under the highlight
local seen = false    -- a controller button reached us
local catcher, highlight, hint

---------------------------------------------------------------- where things are on the screen

-- left, bottom, width, height in screen units, or nil for a frame with no place yet.
local function RectOf(frame)
  local left, bottom, width, height
  if frame.GetScaledRect then
    left, bottom, width, height = frame:GetScaledRect()
  elseif frame.GetRect then
    left, bottom, width, height = frame:GetRect()
    local scale = frame.GetEffectiveScale and frame:GetEffectiveScale() or 1
    if left and scale and scale ~= 1 then
      left, bottom, width, height = left * scale, bottom * scale, width * scale, height * scale
    end
  end
  if not left or not bottom or not width or not height or width <= 0 or height <= 0 then
    return nil
  end
  return left, bottom, width, height
end

local function Usable(frame)
  if not frame.IsShown or not frame:IsShown() then
    return false
  end
  if frame.adetoNoPad or not CLICKABLE[frame.GetObjectType and frame:GetObjectType() or ""] then
    return false
  end
  if frame.IsMouseEnabled and not frame:IsMouseEnabled() then
    return false
  end
  if frame.IsEnabled and frame:IsEnabled() == false then
    return false
  end
  return true
end

-- Every button, check box, text box and slider in sight inside `root`, each with its place:
-- { frame =, x =, y = (the middle), left =, right =, bottom =, top = }. A list that scrolls shows only
-- some of its rows: a row whose middle is outside the list's own box is not in sight.
local function Collect(root, out, clip)
  out = out or {}
  local kind = root.GetObjectType and root:GetObjectType() or ""
  if kind == "ScrollFrame" or root.adetoClips then
    local left, bottom, width, height = RectOf(root)
    if left then
      clip = { left = left, right = left + width, bottom = bottom, top = bottom + height }
    end
  end
  if root.GetChildren then
    for _, child in ipairs({ root:GetChildren() }) do
      if child.IsShown and child:IsShown() then
        if Usable(child) then
          local left, bottom, width, height = RectOf(child)
          if left then
            local x, y = left + width / 2, bottom + height / 2
            if not clip or (x >= clip.left and x <= clip.right and y >= clip.bottom and y <= clip.top) then
              out[#out + 1] = { frame = child, x = x, y = y, left = left, right = left + width, bottom = bottom,
                top = bottom + height }
            end
          end
        end
        Collect(child, out, clip)
      end
    end
  end
  return out
end
Gamepad.Collect = Collect

-- The place to go from `from` in a direction: the nearest one on that side, and one in the same row
-- (or column) wins over a nearer one that is off to the side. from, list items: { x, y, left, right,
-- bottom, top }. Returns the item, or nil when nothing is on that side.
function Gamepad.Pick(from, list, direction)
  local best, bestScore
  for _, item in ipairs(list) do
    if item ~= from and (item.frame == nil or item.frame ~= from.frame) then
      local dx, dy = item.x - from.x, item.y - from.y
      -- beyond: its middle is past our edge on that side (a button that only sits a little lower in
      -- the same row is not "below").
      local along, aside, inLine, beyond
      if direction == "right" or direction == "left" then
        along = direction == "right" and dx or -dx
        beyond = direction == "right" and (item.x - from.right) or (from.left - item.x)
        aside = math.abs(dy)
        inLine = item.bottom < from.top and item.top > from.bottom
      else
        along = direction == "up" and dy or -dy
        beyond = direction == "up" and (item.y - from.top) or (from.bottom - item.y)
        aside = math.abs(dx)
        inLine = item.left < from.right and item.right > from.left
      end
      if beyond > 0 then
        local score = along + aside * (inLine and 0.25 or 2)
        if not bestScore or score < bestScore then
          best, bestScore = item, score
        end
      end
    end
  end
  return best
end

-- The first place of a window: the top one, then the left one.
local function FirstOf(list)
  local first
  for _, item in ipairs(list) do
    if not first or item.top > first.top + 0.5 or (math.abs(item.top - first.top) <= 0.5 and item.left < first.left) then
      first = item
    end
  end
  return first
end

local function ItemOf(list, frame)
  for _, item in ipairs(list) do
    if item.frame == frame then
      return item
    end
  end
  return nil
end

-- The place nearest to a point (the highlight's last place, after a list scrolled).
local function NearestTo(list, x, y)
  local best, bestDistance
  for _, item in ipairs(list) do
    local distance = (item.x - x) ^ 2 + (item.y - y) ^ 2
    if not bestDistance or distance < bestDistance then
      best, bestDistance = item, distance
    end
  end
  return best
end

---------------------------------------------------------------- the highlight and the hint

local function RunScript(frame, name, ...)
  local script = frame.GetScript and frame:GetScript(name)
  if script then
    local ok, err = pcall(script, frame, ...)
    if not ok and ns.Debug then
      ns.Debug("Gamepad:", name, err)
    end
  end
end

local function BuildHighlight()
  if highlight then
    return highlight
  end
  highlight = CreateFrame("Frame", nil, UIParent)
  highlight:SetFrameStrata("TOOLTIP")
  highlight.adetoNoPad = true
  local color = (W and W.COLORS and W.COLORS.accent) or { 1, 0.55, 0.1 }
  local function Edge(point1, point2, width, height)
    local edge = highlight:CreateTexture(nil, "OVERLAY")
    edge:SetColorTexture(color[1], color[2], color[3], 1)
    edge:SetPoint(point1)
    edge:SetPoint(point2)
    if width then
      edge:SetWidth(width)
    else
      edge:SetHeight(height)
    end
    return edge
  end
  Edge("TOPLEFT", "TOPRIGHT", nil, 2)
  Edge("BOTTOMLEFT", "BOTTOMRIGHT", nil, 2)
  Edge("TOPLEFT", "BOTTOMLEFT", 2, nil)
  Edge("TOPRIGHT", "BOTTOMRIGHT", 2, nil)
  highlight:Hide()
  return highlight
end

local function BuildHint()
  if hint then
    return hint
  end
  hint = CreateFrame("Frame", nil, UIParent)
  hint:SetFrameStrata("TOOLTIP")
  hint:SetSize(10, 18)
  hint.adetoNoPad = true
  hint.Text = hint:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall") -- on black: never inked
  hint.Text:SetPoint("CENTER")
  hint.Back = hint:CreateTexture(nil, "BACKGROUND")
  hint.Back:SetAllPoints()
  hint.Back:SetColorTexture(0, 0, 0, 0.75)
  hint:Hide()
  return hint
end

-- The line under the window that has the controller (what each button does), or over the first
-- window of ours that waits for it (how to get it).
local function UpdateHint()
  if not Gamepad.IsOn() then
    return
  end
  BuildHint()
  local target, text
  if owner and owner.frame:IsShown() then
    target, text = owner.frame, L["GAMEPAD_HINT"]
  else
    for _, entry in ipairs(windows) do
      if entry.frame:IsShown() then
        target, text = entry.frame, L["GAMEPAD_SWITCH"]
        break
      end
    end
  end
  if not target or not seen then
    hint:Hide()
    return
  end
  hint.Text:SetText(text)
  hint:SetWidth((hint.Text:GetStringWidth() or 200) + 16)
  hint:ClearAllPoints()
  hint:SetPoint("TOP", target, "BOTTOM", 0, -2)
  hint:Show()
end

local function SetFocus(frame)
  if focus == frame then
    return
  end
  if focus then
    RunScript(focus, "OnLeave", false)
  end
  focus = frame
  BuildHighlight()
  if not frame then
    highlight:Hide()
    return
  end
  highlight:ClearAllPoints()
  highlight:SetPoint("TOPLEFT", frame, "TOPLEFT", -2, 2)
  highlight:SetPoint("BOTTOMRIGHT", frame, "BOTTOMRIGHT", 2, -2)
  highlight:Show()
  RunScript(frame, "OnEnter", false) -- its tooltip, its hover look
  if owner then
    owner.last = frame
  end
end

function Gamepad.Focus()
  return focus
end

---------------------------------------------------------------- who has the controller

function Gamepad.IsOn()
  return ns.Compat.IsGamepadUI()
end

-- A controller button reached our frame this session: our own windows can be driven with it.
function Gamepad.Works()
  return seen
end

function Gamepad.Owner()
  return owner and owner.frame or nil
end

local function EntryOf(frame)
  for _, entry in ipairs(windows) do
    if entry.frame == frame then
      return entry
    end
  end
  return nil
end

-- The widgets in sight of the window that has the controller. A menu of ours that is open (a popup
-- inside the window) takes all of it: the highlight stays in the menu.
local function Places()
  if not owner then
    return {}
  end
  local list = Collect(owner.frame)
  local inMenu = {}
  for _, item in ipairs(list) do
    local parent = item.frame:GetParent()
    while parent and parent ~= owner.frame do
      if parent.adetoMenu then
        inMenu[#inMenu + 1] = item
        break
      end
      parent = parent:GetParent()
    end
  end
  return #inMenu > 0 and inMenu or list
end

local function Refocus()
  local list = Places()
  local item = (focus and ItemOf(list, focus)) or (owner and owner.last and ItemOf(list, owner.last)) or FirstOf(list)
  SetFocus(item and item.frame or nil)
end

local function Give(entry)
  if owner == entry then
    return
  end
  SetFocus(nil)
  owner = entry
  if entry then
    Refocus()
  end
  UpdateHint()
end

-- Gives the controller to a window of ours (it must be registered and in sight).
function Gamepad.Take(frame)
  local entry = EntryOf(frame)
  if entry and Gamepad.IsOn() and frame:IsShown() then
    Give(entry)
    return true
  end
  return false
end

-- The controller goes back to the game.
function Gamepad.Release()
  Give(nil)
end

-- The window of ours in sight that takes the controller by itself (the newest one), or nil.
local function NextOwner(except)
  for i = #windows, 1, -1 do
    local entry = windows[i]
    if entry ~= except and not entry.opts.side and entry.frame:IsShown() then
      return entry
    end
  end
  return nil
end

-- A window of ours that the controller can drive. opts:
--   side  = true: a panel next to a game window (the vendor, the profession): it waits for R3
--   back  = function(): what B does at the top (default: hide the window; a side panel: Release)
--   tabs  = function(step): LB (-1) and RB (+1), for a window with screens
-- Safe to call again for the same frame (the options are replaced).
function Gamepad.Register(frame, opts)
  if not frame then
    return
  end
  local entry = EntryOf(frame)
  if entry then
    entry.opts = opts or entry.opts
    return
  end
  entry = { frame = frame, opts = opts or {} }
  windows[#windows + 1] = entry
  frame:HookScript("OnShow", function()
    if not Gamepad.IsOn() then
      return
    end
    -- The newest window is the last in the list: it is the one that takes the controller.
    for i, other in ipairs(windows) do
      if other == entry then
        table.remove(windows, i)
        break
      end
    end
    windows[#windows + 1] = entry
    if not entry.opts.side then
      -- It opens over the window that had the controller (a question asked from a side panel:
      -- "+" in the crafting window): when it closes, the controller goes back there, to the same
      -- button (Furi3nt's report, 13/11/2026: it went to the game, the panel had to be taken again).
      entry.before = owner ~= entry and owner or nil
      Give(entry)
    else
      UpdateHint()
    end
  end)
  frame:HookScript("OnHide", function()
    local before = entry.before
    entry.before = nil
    if owner == entry then
      if before and before.frame:IsShown() and (not before.frame.IsVisible or before.frame:IsVisible()) then
        Give(before)
      else
        Give(NextOwner(entry))
      end
    else
      UpdateHint()
    end
  end)
  if frame:IsShown() and Gamepad.IsOn() and not entry.opts.side then
    Give(entry)
  end
end

---------------------------------------------------------------- the buttons

local function Move(direction)
  local list = Places()
  local from = focus and ItemOf(list, focus)
  if not from then
    Refocus()
    return
  end
  -- A slider under the highlight: left and right change its value.
  if (direction == "left" or direction == "right") and focus.GetObjectType and focus:GetObjectType() == "Slider"
    and focus.GetValue and focus.SetValue then
    local step = (focus.GetValueStep and focus:GetValueStep()) or 1
    if not step or step <= 0 then
      step = 1
    end
    focus:SetValue(focus:GetValue() + (direction == "right" and step or -step))
    return
  end
  local target = Gamepad.Pick(from, list, direction)
  if target then
    SetFocus(target.frame)
  end
end

local function Click(mouseButton)
  if not focus then
    Refocus()
    return
  end
  local kind = focus.GetObjectType and focus:GetObjectType() or ""
  if kind == "EditBox" then
    if focus.SetFocus then
      focus:SetFocus()
    end
  elseif kind == "Button" or kind == "CheckButton" then
    if focus.Click then
      focus:Click(mouseButton)
    end
  end
  -- The click may have changed the window (another screen, a menu, a closed row).
  if owner then
    Refocus()
  end
end

local function Back()
  if focus and focus.HasFocus and focus:HasFocus() and focus.ClearFocus then
    focus:ClearFocus() -- a text box: leave it first
    return
  end
  if not owner then
    return
  end
  -- A menu of ours is open: B closes the menu, not the window.
  local parent = focus and focus:GetParent()
  while parent and parent ~= owner.frame do
    if parent.adetoMenu then
      parent:Hide()
      Refocus()
      return
    end
    parent = parent:GetParent()
  end
  local entry = owner
  if entry.opts.back then
    entry.opts.back()
  elseif entry.opts.side then
    Gamepad.Release()
  else
    entry.frame:Hide()
  end
end

-- The list to scroll: the nearest one around the highlight, else the first one in the window.
local function ScrollTarget()
  local frame = focus
  while frame and owner and frame ~= owner.frame:GetParent() do
    if frame.GetScript and frame:GetScript("OnMouseWheel") then
      return frame
    end
    frame = frame.GetParent and frame:GetParent() or nil
  end
  local function Find(root)
    for _, child in ipairs({ root:GetChildren() }) do
      if child.IsShown and child:IsShown() then
        if child.GetScript and child:GetScript("OnMouseWheel") then
          return child
        end
        local found = Find(child)
        if found then
          return found
        end
      end
    end
    return nil
  end
  return owner and Find(owner.frame) or nil
end

local function Scroll(delta)
  local target = ScrollTarget()
  if not target then
    return
  end
  local x, y
  if highlight and highlight:IsShown() and focus then
    local left, bottom, width, height = RectOf(focus)
    if left then
      x, y = left + width / 2, bottom + height / 2
    end
  end
  for _ = 1, SCROLL_STEPS do
    RunScript(target, "OnMouseWheel", delta)
  end
  -- The rows moved under the highlight: it stays where it was, on the row that is there now.
  local list = Places()
  if focus and not ItemOf(list, focus) then
    local item = x and NearestTo(list, x, y) or FirstOf(list)
    focus = nil
    SetFocus(item and item.frame or nil)
  end
end

-- R3: from the game to the first window of ours in sight, from a window of ours to the next one,
-- and from the last one back to the game.
local function Switch()
  local shown = {}
  for _, entry in ipairs(windows) do
    if entry.frame:IsShown() then
      shown[#shown + 1] = entry
    end
  end
  if #shown == 0 then
    return false
  end
  local index = 0
  for i, entry in ipairs(shown) do
    if entry == owner then
      index = i
    end
  end
  Give(shown[index + 1]) -- past the last one: nil, the game
  return true
end

-- One controller button. Returns true when it was ours (it stops here), false when the game gets it.
function Gamepad.Handle(button)
  if not Gamepad.IsOn() then
    return false
  end
  if owner and not owner.frame:IsShown() then
    Give(NextOwner(owner))
  end
  if button == KEYS.switch then
    return Switch()
  end
  if not owner then
    return false
  end
  if DIRECTION[button] then
    Move(DIRECTION[button])
  elseif button == KEYS.click then
    Click("LeftButton")
  elseif button == KEYS.other then
    Click("RightButton")
  elseif button == KEYS.back then
    Back()
  elseif button == KEYS.before or button == KEYS.after then
    if not owner.opts.tabs then
      return false
    end
    owner.opts.tabs(button == KEYS.after and 1 or -1)
    if owner then
      focus = nil
      Refocus()
    end
  elseif button == KEYS.scrollUp then
    Scroll(1)
  elseif button == KEYS.scrollDown then
    Scroll(-1)
  else
    return false
  end
  return true
end

-- What the game's frame calls for every controller button (and the tests, in its place).
function Gamepad.Press(button)
  local first = not seen
  seen = true
  local handled = Gamepad.Handle(button)
  if first then
    UpdateHint()
  end
  -- A button we used stops here; every other one goes on to the game. (Not in a fight: a frame may
  -- not change who gets the keys then, and ours is off anyway.)
  if catcher and catcher.SetPropagateKeyboardInput and not ns.Compat.InCombat() then
    catcher:SetPropagateKeyboardInput(not handled)
  end
  return handled
end

---------------------------------------------------------------- the frame that reads the controller

local function BuildCatcher()
  if catcher or not Gamepad.IsOn() then
    return
  end
  W = ns.Widgets
  catcher = CreateFrame("Frame", "AuctionDetonatorGamepad", UIParent)
  catcher.adetoNoPad = true
  catcher:SetSize(1, 1)
  catcher:SetPoint("TOPLEFT", UIParent, "TOPLEFT", 0, 0)
  if catcher.EnableGamePadButton then
    catcher:EnableGamePadButton(true)
  end
  if catcher.SetPropagateKeyboardInput and not ns.Compat.InCombat() then
    catcher:SetPropagateKeyboardInput(true) -- until a button is ours, every one is the game's
  end
  catcher:SetScript("OnGamePadButtonDown", function(_, button)
    Gamepad.Press(button)
  end)
  catcher:SetShown(not ns.Compat.InCombat())
end
Gamepad.Build = BuildCatcher

function Gamepad.GetCatcher()
  return catcher
end

ns.Events.On("Enabled", BuildCatcher)
-- A fight: the controller is the game's alone (and a frame may not change the keys in combat).
ns.Events.OnGame("PLAYER_REGEN_DISABLED", function()
  if catcher then
    catcher:Hide()
    Gamepad.Release()
  end
end)
ns.Events.OnGame("PLAYER_REGEN_ENABLED", function()
  if catcher then
    if catcher.SetPropagateKeyboardInput then
      catcher:SetPropagateKeyboardInput(true)
    end
    catcher:Show()
    Give(NextOwner(nil))
  end
end)

function Gamepad.ResetForTests()
  SetFocus(nil)
  owner, seen = nil, false
  if hint then
    hint:Hide()
  end
end
