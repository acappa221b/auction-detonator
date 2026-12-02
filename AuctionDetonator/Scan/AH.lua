-- AuctionDetonator: ns.AH, the one door to the auction house.
--
-- WoW: Forever has the modern auction house, so ns.AH is simply C_AuctionHouse. TBC and Classic Era
-- have the old one: ns.AH is Scan/AHLegacy.lua, which answers the same calls. Every call to the auction house
-- goes through ns.AH (never C_AuctionHouse directly), so the fake client of the tests can stand in
-- for it. Without an API (another game) ns.AH is nil and the addon stays off (Compat.IsSupported).
local _, ns = ...

if ns.Compat.IsLegacyAH() then
  ns.AH = QueryAuctionItems and ns.AHLegacy or nil
elseif C_AuctionHouse and C_AuctionHouse.SendBrowseQuery then
  ns.AH = C_AuctionHouse
else
  ns.AH = nil
end
