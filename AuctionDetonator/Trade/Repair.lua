-- Auction Detonator: repairs at a vendor that can repair.
--   * By itself when the vendor opens (option autoRepair, off by default: it spends your gold), the
--     way the junk sale runs (Trade/Junk.lua). RepairAllItems is not a protected function: the
--     game's interface code (WoW: Forever, 12/11/2026) calls it from its button with no guard, and
--     addons call it from the vendor's open event. Should the game ever block it there, the automatic
--     repair stops for the session and a chat line points to the button.
--   * The Goblin Vendor has a Repair button too (UI/VendorPanel.lua): a click always works.
--   * Guild money first (option repairGuildFirst, off by default): the guild bank pays when it can
--     (what you may take from it today); when it did not pay after all, your gold right after.
--   * A chat line says what it cost. The Money book keeps the expense once: it hooks RepairAllItems
--     itself (Data/Money.lua), and a repair the guild paid is not yours.
local ADDON_NAME, ns = ...

local Repair = {}
ns.Repair = Repair

local L = ns.L
local Plain = ns.Compat.Plain
local F = ns.Util.FormatMoney

Repair.GUILD_CHECK = 1 -- seconds: then the guild bank's repair shows (or it did not pay)

-- What repairing everything costs at this vendor, or nil (it cannot repair, or nothing to repair).
function Repair.Cost()
  if not (RepairAllItems and CanMerchantRepair and GetRepairAllCost) or not Plain(CanMerchantRepair()) then
    return nil
  end
  local cost, can = GetRepairAllCost()
  cost = tonumber(Plain(cost)) or 0
  if not Plain(can) or cost <= 0 then
    return nil
  end
  return cost
end

-- The guild bank can pay this: you may repair with its gold, and today's limit is not under the cost
-- (-1, or no answer: no limit known).
local function GuildCanPay(cost)
  if not (CanGuildBankRepair and Plain(CanGuildBankRepair())) then
    return false
  end
  local left = GetGuildBankWithdrawMoney and tonumber(Plain(GetGuildBankWithdrawMoney()))
  if left and left >= 0 and left < cost then
    return false
  end
  return true
end

local blocked = false -- the game blocked a repair from the vendor's open event: only the button now

local function MerchantOpen()
  return not MerchantFrame or not MerchantFrame.IsShown or MerchantFrame:IsShown()
end

local function WithOwnGold(cost)
  local money = GetMoney and tonumber(Plain(GetMoney())) or 0
  if money < cost then
    ns.Print(L["REPAIR_NO_MONEY"], F(cost))
    return nil
  end
  RepairAllItems()
  ns.Print(L["REPAIR_DONE"], F(cost))
  ns.Events.Fire("Repaired", cost, false)
  return "own"
end

-- Repairs everything here. useGuild: the guild bank pays first when it can. Returns "own", "guild"
-- (checked a moment later), or nil (nothing to repair, or not enough gold).
function Repair.Run(useGuild)
  local cost = Repair.Cost()
  if not cost then
    return nil
  end
  if useGuild and GuildCanPay(cost) then
    RepairAllItems(true)
    local function Check()
      if not MerchantOpen() then
        return
      end
      local still = Repair.Cost()
      if still then
        WithOwnGold(still) -- the guild bank did not pay
      else
        ns.Print(L["REPAIR_DONE_GUILD"], F(cost))
        ns.Events.Fire("Repaired", cost, true)
      end
    end
    if C_Timer and C_Timer.After then
      C_Timer.After(Repair.GUILD_CHECK, Check)
    else
      Check()
    end
    return "guild"
  end
  return WithOwnGold(cost)
end

ns.Events.OnGame("MERCHANT_SHOW", function()
  if ns.enabled and ns.Config.Get("autoRepair") and not blocked then
    Repair.Run(ns.Config.Get("repairGuildFirst"))
  end
end)

local function OnBlocked(_, addonName, functionName)
  if not blocked and Plain(addonName) == ADDON_NAME
    and tostring(Plain(functionName) or ""):find("RepairAllItems", 1, true) then
    blocked = true
    ns.Print(L["REPAIR_BLOCKED"])
  end
end
ns.Events.OnGame("ADDON_ACTION_BLOCKED", OnBlocked)
ns.Events.OnGame("ADDON_ACTION_FORBIDDEN", OnBlocked)
