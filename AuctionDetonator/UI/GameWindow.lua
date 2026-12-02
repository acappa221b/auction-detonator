-- AuctionDetonator: a window of the game, out of sight while ours takes its place.
--
-- The game's auction house and mail windows must stay open (closing one ends the visit), and our
-- code never hides a game window (rule 10). So the window stays shown, with no look, no clicks,
-- and far off the screen.
--
-- Until 14/11/2026 it had "no size" instead: a scale of 0.001. Everything in the window is then a
-- thousand times smaller for any code that measures it. A UI addon that draws lines one screen
-- pixel thick measured the window while ours was open and made its lines a thousand times too
-- thick: back on "WoW UI" the game's window was full of wide bands (a player's picture, with
-- Ellesmere UI). The scale of a game window is never changed now.
local _, ns = ...

local GameWindow = {}
ns.GameWindow = GameWindow

-- What we keep of each window. Never a field on the game's own frame.
local known = setmetatable({}, { __mode = "k" })

GameWindow.FAR = 20000 -- how far off the screen (up and to the left)

-- Where the window is anchored now.
local function Points(frame)
  local list = {}
  local count = frame.GetNumPoints and frame:GetNumPoints() or 0
  for i = 1, count do
    local ok, point, relative, relativePoint, x, y = pcall(frame.GetPoint, frame, i)
    if ok and point then
      list[#list + 1] = { n = 5, point, relative, relativePoint, x, y }
    end
  end
  return list
end

local function Park(frame, info)
  info.moving = true
  frame:ClearAllPoints()
  frame:SetPoint("TOPLEFT", UIParent, "TOPLEFT", -GameWindow.FAR, GameWindow.FAR)
  info.moving = false
end

-- The game places its window again (another panel opens or closes), or another addon moves it:
-- we keep the place it was given, for later, and the window goes back off the screen.
local function Guard(frame, info)
  if info.hooked or not hooksecurefunc then
    return
  end
  info.hooked = true
  hooksecurefunc(frame, "ClearAllPoints", function()
    if info.parked and not info.moving then
      info.points = {}
    end
  end)
  hooksecurefunc(frame, "SetPoint", function(_, ...)
    if info.parked and not info.moving then
      info.points[#info.points + 1] = { n = select("#", ...), ... }
      Park(frame, info)
    end
  end)
end

-- True when the window cannot be seen (or reached) where it is.
local function OffScreen(frame)
  local left, top = frame.GetLeft and frame:GetLeft(), frame.GetTop and frame:GetTop()
  if not (left and top) then
    return true
  end
  local ratio = 1
  if frame.GetEffectiveScale and UIParent.GetEffectiveScale then
    local own, screen = frame:GetEffectiveScale(), UIParent:GetEffectiveScale()
    if own and screen and screen > 0 then
      ratio = own / screen
    end
  end
  left, top = left * ratio, top * ratio
  local width, height = UIParent:GetWidth() or 0, UIParent:GetHeight() or 0
  return left < -20 or left > width - 40 or top < 40 or top > height + 20
end

function GameWindow.IsHidden(frame)
  local info = frame and known[frame]
  return info ~= nil and info.parked == true
end

-- Out of sight: no look, no clicks, off the screen. Its scale, its size and its parts stay as
-- they are.
function GameWindow.Hide(frame)
  if not frame then
    return
  end
  local info = known[frame] or {}
  known[frame] = info
  if info.parked then
    return
  end
  local alpha = frame.GetAlpha and frame:GetAlpha() or 1
  info.alpha = alpha > 0 and alpha or 1 -- never given back invisible
  info.mouse = not frame.IsMouseEnabled or frame:IsMouseEnabled() ~= false
  info.clamped = frame.IsClampedToScreen ~= nil and frame:IsClampedToScreen() == true
  info.points = Points(frame)
  info.parked = true
  frame:SetAlpha(0)
  frame:EnableMouse(false)
  if info.clamped and frame.SetClampedToScreen then
    frame:SetClampedToScreen(false) -- a window kept on the screen could not leave it
  end
  Guard(frame, info)
  Park(frame, info)
end

-- Back as the game made it: its look, its clicks, and the place the game (or another addon) gave
-- it last. With no place to give back, or one off the screen: the top left, where the game keeps
-- its windows. (The game's own panel manager is never called from here: it is the code behind
-- ShowUIPanel, rule 10.)
function GameWindow.Show(frame)
  local info = frame and known[frame]
  if not (info and info.parked) then
    return
  end
  info.parked = false
  frame:ClearAllPoints()
  for _, point in ipairs(info.points or {}) do
    pcall(frame.SetPoint, frame, unpack(point, 1, point.n))
  end
  if info.clamped and frame.SetClampedToScreen then
    frame:SetClampedToScreen(true)
  end
  frame:SetAlpha(info.alpha or 1)
  frame:EnableMouse(info.mouse ~= false)
  if OffScreen(frame) then
    frame:ClearAllPoints()
    frame:SetPoint("TOPLEFT", UIParent, "TOPLEFT", 16, -116)
  end
end
