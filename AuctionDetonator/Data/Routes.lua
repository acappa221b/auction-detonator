-- AuctionDetonator: who gets what in the mail.
--   * Professions of every character (with icons), read from the skill list.
--   * Routes: item -> character. Learned from the mail you send (Linen Cloth to your tailor
--     twice? it goes there next time), or fixed by you ("always send Linen Cloth to Tailorzinha").
--   * A plan: what in your bags should go to which alt, ready for "Send to all".
--   * Rules per item route (route.rule): keep N with you, send at most M a mailbox visit, fill the
--     alt up to N, only full stacks. "Send to all" follows them (Routes.Plan).
local _, ns = ...

local Routes = {}
ns.Routes = Routes

local Plain = ns.Compat.Plain

Routes.MAX_ATTACHMENTS = 12

-- Skill line IDs -> icons. Unknown (new Forever) professions get a generic icon.
local PROFESSION_ICONS = {
  [171] = "Interface\\Icons\\Trade_Alchemy",
  [164] = "Interface\\Icons\\Trade_BlackSmithing",
  [333] = "Interface\\Icons\\Trade_Engraving",
  [202] = "Interface\\Icons\\Trade_Engineering",
  [182] = "Interface\\Icons\\Spell_Nature_NatureTouchGrow",
  [165] = "Interface\\Icons\\INV_Misc_ArmorKit_17",
  [186] = "Interface\\Icons\\Trade_Mining",
  [393] = "Interface\\Icons\\INV_Misc_Pelt_Wolf_01",
  [197] = "Interface\\Icons\\Trade_Tailoring",
  [185] = "Interface\\Icons\\INV_Misc_Food_15",
  [129] = "Interface\\Icons\\Spell_Holy_SealOfSacrifice",
  [356] = "Interface\\Icons\\Trade_Fishing",
  [755] = "Interface\\Icons\\INV_Misc_Gem_01",
}

-- The old skill list gives only the profession name. Its spell has the same (translated) name:
-- skill line ID -> profession spell.
local PROFESSION_SPELLS = {
  [171] = 2259, [164] = 2018, [333] = 7411, [202] = 4036, [182] = 2366, [165] = 2108, [186] = 2575,
  [393] = 8613, [197] = 3908, [185] = 2550, [129] = 3273, [356] = 7620, [755] = 25229,
}

local function SpellName(spellID)
  if C_Spell and C_Spell.GetSpellInfo then
    local info = C_Spell.GetSpellInfo(spellID)
    return info and Plain(info.name)
  end
  if GetSpellInfo then
    return Plain((GetSpellInfo(spellID)))
  end
  return nil
end

local skillIDByName = nil
local function SkillIDByName(name)
  -- Built again while it is empty (right after login the spells can have no name yet).
  if not skillIDByName or next(skillIDByName) == nil then
    skillIDByName = {}
    for id, spellID in pairs(PROFESSION_SPELLS) do
      local spell = SpellName(spellID)
      if spell then
        skillIDByName[spell] = id
      end
    end
  end
  return skillIDByName[name]
end
local GENERIC_ICON = "Interface\\Icons\\INV_Misc_Gear_01"

---------------------------------------------------------------- professions

local function HeaderIsProfessions(name)
  if not name then
    return false
  end
  name = name:gsub(":$", "")
  local primary = TRADE_SKILLS and TRADE_SKILLS:gsub(":$", "")
  local secondary = SECONDARY_SKILLS and SECONDARY_SKILLS:gsub(":$", "")
  return name == primary or name == secondary
end

-- One entry per profession: lines with the same skill line (or the same name) become one, with
-- the highest level any of them shows. Sorted by name.
function Routes.MergeProfessions(list)
  local merged, byKey = {}, {}
  for _, p in ipairs(list) do
    local key = p.id or p.name
    local same = byKey[key] or (p.name and byKey["name:" .. p.name])
    if same then
      same.rank = math.max(same.rank or 0, p.rank or 0)
      same.max = math.max(same.max or 0, p.max or 0)
      if same.icon == GENERIC_ICON and p.icon ~= GENERIC_ICON then
        same.icon, same.id = p.icon, p.id
      end
    else
      same = { id = p.id, name = p.name, icon = p.icon, rank = p.rank, max = p.max }
      merged[#merged + 1] = same
    end
    if key then
      byKey[key] = same
    end
    if p.name then
      byKey["name:" .. p.name] = same
    end
  end
  table.sort(merged, function(a, b)
    return (a.name or "") < (b.name or "")
  end)
  return merged
end

function Routes.ReadProfessions()
  if not ns.enabled then
    return
  end
  local list = {}
  local collapsed = false
  if C_SkillInfo and C_SkillInfo.GetNumSkillLines and C_SkillInfo.GetSkillLineInfo then
    local inProfessions = false
    for index = 1, Plain(C_SkillInfo.GetNumSkillLines()) or 0 do
      local info = C_SkillInfo.GetSkillLineInfo(index)
      if info then
        local name, id = Plain(info.name), Plain(info.skillID)
        -- WoW: Forever lists each profession twice: the profession (Mining, 186) and its own
        -- line under it (Mining, 2946, parent 186). One of them has the level, the other 0/0.
        local parent = Plain(info.parentSkillLineID)
        if parent and parent > 0 then
          id = parent
        end
        if Plain(info.isHeader) then
          inProfessions = HeaderIsProfessions(name)
          if inProfessions and Plain(info.isCollapsed) then
            collapsed = true -- the lines under it are hidden: this read is not complete
          end
        elseif name and (PROFESSION_ICONS[id] or inProfessions) then
          list[#list + 1] = { id = id, name = name, icon = PROFESSION_ICONS[id] or GENERIC_ICON,
            rank = Plain(info.rank), max = Plain(info.maxRank) }
        end
      end
    end
  end
  -- The newer list first (GetProfessions). TBC Anniversary has the function but it gives nothing:
  -- then the old skill list (before, its professions were never read: an empty Professions tab).
  if #list == 0 and not (C_SkillInfo and C_SkillInfo.GetNumSkillLines) and GetProfessions and GetProfessionInfo then
    for _, index in ipairs({ GetProfessions() }) do
      if index then
        local name, icon, rank, max, _, _, skillLine = GetProfessionInfo(index)
        local id = Plain(skillLine)
        if Plain(name) then
          list[#list + 1] = { id = id, name = Plain(name), icon = PROFESSION_ICONS[id] or Plain(icon) or GENERIC_ICON,
            rank = Plain(rank), max = Plain(max) }
        end
      end
    end
  end
  if #list == 0 and not (C_SkillInfo and C_SkillInfo.GetNumSkillLines) and GetNumSkillLines and GetSkillLineInfo then
    -- The old skill list (name, isHeader, isExpanded, rank, temp, modifier, max).
    local inProfessions = false
    for index = 1, Plain(GetNumSkillLines()) or 0 do
      local name, isHeader, _, rank, _, _, maxRank = GetSkillLineInfo(index)
      name = Plain(name)
      if Plain(isHeader) then
        inProfessions = HeaderIsProfessions(name)
      elseif name and (inProfessions or SkillIDByName(name)) then
        -- Under the professions header, or a known profession by its name (the header's name is
        -- not the same text on every client: Enchanting learned in TBC never showed).
        local id = SkillIDByName(name)
        list[#list + 1] = { id = id, name = name, icon = PROFESSION_ICONS[id] or GENERIC_ICON,
          rank = Plain(rank), max = Plain(maxRank) }
      end
    end
  end
  list = Routes.MergeProfessions(list)
  Routes.SaveProfessions(list, collapsed)
end

-- Saves what the skill list says, without losing what was known. Right after login (or with the
-- professions header collapsed) the game can give 0/0 for a profession, or no line at all:
--   * a profession read as 0/0 keeps its last known level;
--   * a read with the header collapsed only adds and updates, it never drops a profession.
function Routes.SaveProfessions(list, partial)
  local me = ns.Account.Me()
  local old = me.professions or {}
  local byKey = {}
  for _, p in ipairs(old) do
    if p.id then
      byKey[p.id] = p
    end
    if p.name then
      byKey["name:" .. p.name] = p
    end
  end
  for _, p in ipairs(list) do
    local known = (p.id and byKey[p.id]) or (p.name and byKey["name:" .. p.name])
    if known and (p.max or 0) == 0 and (known.max or 0) > 0 then
      p.rank, p.max = known.rank, known.max
    end
    if known then
      p.child, p.childName = p.child or known.child, p.childName or known.childName
    end
  end
  if partial then
    local seen = {}
    for _, p in ipairs(list) do
      seen[p.id or p.name] = true
    end
    for _, p in ipairs(old) do
      if not seen[p.id or p.name] then
        list[#list + 1] = p
      end
    end
    list = Routes.MergeProfessions(list)
  end
  if #list > 0 then
    me.professions = list
    ns.Events.Fire("ProfessionsChanged") -- a profession learned: the Professions tab shows it at once
  end
end

---------------------------------------------------------------- characters you can mail

-- Same faction and ruleset: the mail can reach them.
function Routes.CanMail(record)
  local me = ns.Account.Me()
  return record and record.key ~= me.key and record.name and record.name ~= "?"
    and (record.faction == nil or record.faction == me.faction)
    and (record.ruleset == nil or record.ruleset == me.ruleset)
end

function Routes.Targets()
  local list = {}
  for _, record in ipairs(ns.Account.All()) do
    if Routes.CanMail(record) then
      list[#list + 1] = record
    end
  end
  -- Then the characters you added by hand (another WoW account): same faction and ruleset.
  for _, record in ipairs(ns.Account.Contacts and ns.Account.Contacts() or {}) do
    if Routes.CanMail(record) then
      list[#list + 1] = record
    end
  end
  return list
end

function Routes.FindByName(name)
  if type(name) ~= "string" then
    return nil
  end
  local whole = name:lower()
  name = name:match("^([^%-]+)") or name
  name = name:lower()
  for _, record in ipairs(ns.Account.All()) do
    if record.name and record.name:lower() == name then
      return record
    end
  end
  for _, record in ipairs(ns.Account.Contacts and ns.Account.Contacts() or {}) do
    local own = record.name and record.name:lower()
    if own == whole or own == name then
      return record
    end
  end
  return nil
end

---------------------------------------------------------------- routes

local function Store()
  local store = ns.Account.Store()
  store.routes = store.routes or {}
  return store.routes
end

function Routes.Get(itemID)
  return Store()[itemID]
end

function Routes.Learn(itemID, charKey)
  local routes = Store()
  local route = routes[itemID]
  if route and route.explicit and route.to ~= charKey then
    return -- your fixed list wins
  end
  if route and route.to == charKey then
    route.count = (route.count or 0) + 1
  else
    routes[itemID] = { to = charKey, count = 1, explicit = route and route.explicit or false, rule = route and route.rule }
  end
  ns.Events.Fire("RoutesChanged")
end

function Routes.SetExplicit(itemID, charKey)
  itemID = tonumber(itemID)
  if not itemID then
    return false
  end
  local old = Store()[itemID]
  Store()[itemID] = { to = charKey, count = 0, explicit = true, rule = old and old.rule }
  ns.Events.Fire("RoutesChanged")
  return true
end

function Routes.Remove(itemID)
  Store()[itemID] = nil
  ns.Events.Fire("RoutesChanged")
end

-- Items that go to one character: { {itemID, name, explicit, count} } sorted by name.
function Routes.ForChar(charKey)
  local list = {}
  for itemID, route in pairs(Store()) do
    if route.to == charKey then
      list[#list + 1] = { itemID = itemID, name = ns.Search.NameOf(itemID) or ("item:" .. itemID),
        explicit = route.explicit, count = route.count or 0, rule = route.rule }
    end
  end
  table.sort(list, function(a, b)
    if a.explicit ~= b.explicit then
      return a.explicit
    end
    return a.name < b.name
  end)
  return list
end

-- The enchanter: every item that can be disenchanted (and is not bound) goes to this alt, unless
-- the item has its own route. One enchanter per account. Set in the Goblin Mail editor.
function Routes.SetDisenchanter(charKey, on)
  local store = ns.Account.Store()
  if on then
    store.disenchanter = charKey
  elseif store.disenchanter == charKey then
    store.disenchanter = nil
  end
  ns.Events.Fire("RoutesChanged")
end

function Routes.Disenchanter()
  return ns.Account.Store().disenchanter
end

local function ToDisenchant(itemID)
  local key = Routes.Disenchanter()
  if key and key ~= ns.Account.MyKey() and ns.Disenchant and ns.Disenchant.Materials(itemID) then
    return { to = key }
  end
  return nil
end

---------------------------------------------------------------- gold limit (the bank)
-- One character keeps the gold (the bank). Every other character can have a limit: "keep this
-- amount with you". At the mailbox, what it has over the limit goes to the bank in one letter,
-- with the other letters ("Send to all"). Nothing goes without your click.
--   store.gold = { bank = { ["<ruleset>:<faction>"] = charKey },  -- the mail never crosses these
--                  keep = { [charKey] = { amount = copper, on = true } },
--                  last = copper }  -- the last amount you typed: where a new character starts

Routes.POSTAGE = 30 -- copper: what the game takes for a letter, and for each stack in it

local function GoldStore()
  local store = ns.Account.Store()
  if type(store.gold) ~= "table" then
    store.gold = {}
  end
  local gold = store.gold
  if type(gold.bank) ~= "table" then
    gold.bank = {}
  end
  if type(gold.keep) ~= "table" then
    gold.keep = {}
  end
  return gold
end

-- The characters the one you play can mail: same ruleset and faction.
local function MailGroup()
  local me = ns.Account.Me()
  return tostring(me.ruleset or "?") .. ":" .. tostring(me.faction or "?")
end

-- The bank of this character's faction and ruleset: its record (an alt, a character you added by
-- hand, or the one you play), or nil.
function Routes.Bank()
  local key = GoldStore().bank[MailGroup()]
  local record = key and ns.Account.Get(key)
  if record and (key == ns.Account.MyKey() or Routes.CanMail(record)) then
    record.key = key
    return record
  end
  return nil
end

-- charKey nil: no bank.
function Routes.SetBank(charKey)
  GoldStore().bank[MailGroup()] = charKey
  ns.Events.Fire("RoutesChanged")
end

-- A character's limit: the amount to keep (copper), and true when the limit is on. A character
-- with no limit yet starts with the last amount you typed, off.
function Routes.GoldKeep(charKey)
  local gold = GoldStore()
  local keep = gold.keep[charKey]
  if type(keep) == "table" and type(keep.amount) == "number" then
    return keep.amount, keep.on == true
  end
  return type(gold.last) == "number" and gold.last or 0, false
end

-- amount nil: the amount stays. on nil: it stays as it is.
function Routes.SetGoldKeep(charKey, amount, on)
  if not charKey then
    return
  end
  local gold = GoldStore()
  local oldAmount, oldOn = Routes.GoldKeep(charKey)
  amount = tonumber(amount) or oldAmount
  amount = math.max(0, math.floor(amount))
  if on == nil then
    on = oldOn
  end
  gold.keep[charKey] = { amount = amount, on = on == true }
  gold.last = amount
  ns.Events.Fire("RoutesChanged")
end

-- The gold that goes to the bank now: what the character you play has over its limit, less the
-- postage (so it ends with the limit). spent: the postage of the letters that go first.
-- postage: this letter's own, when the game told it. Returns the amount and the bank's record, or
-- nil: no limit, no bank, you are the bank, or a letter that would cost more than it carries.
function Routes.ExcessGold(spent, postage)
  local me = ns.Account.Me()
  local keep, on = Routes.GoldKeep(me.key)
  if not on then
    return nil
  end
  local bank = Routes.Bank()
  if not bank or bank.key == me.key then
    return nil
  end
  local money = GetMoney and Plain(GetMoney())
  if type(money) ~= "number" then
    return nil
  end
  postage = math.max(tonumber(postage) or 0, Routes.POSTAGE)
  local amount = math.floor(money - keep - (tonumber(spent) or 0) - postage)
  if amount <= postage then
    return nil
  end
  return amount, bank
end

---------------------------------------------------------------- mail rules
-- route.rule = { keep = N (stays in your bags), max = M (at most this many a mailbox visit),
-- fill = N (the alt ends with N: its bags, bank and mailbox at its last look, plus what you mailed it
-- since), full = true (only full stacks: the postage is per stack) }. No field: no limit.
-- A stack is never split (that would move items through the cursor): the whole stacks that fit go.

local RULE_NUMBERS = { "keep", "max", "fill" }

function Routes.Rule(itemID)
  local route = Store()[itemID]
  return route and route.rule or nil
end

-- rule nil (or nothing in it): no rule. Only an item with a route has one.
function Routes.SetRule(itemID, rule)
  local route = Store()[tonumber(itemID)]
  if not route then
    return false
  end
  local clean, any = {}, false
  for _, field in ipairs(RULE_NUMBERS) do
    local n = tonumber(rule and rule[field])
    if n and n >= 1 then
      clean[field], any = math.floor(n), true
    end
  end
  if rule and rule.full then
    clean.full, any = true, true
  end
  route.rule = any and clean or nil
  ns.Events.Fire("RoutesChanged")
  return true
end

local visitSent = {} -- "<charKey>:<itemID>" -> units mailed in this mailbox visit

-- What you mailed: { [charKey] = { {id, n, t} } }, until that character looks at its mailbox.
local function SentStore()
  local store = ns.Account.Store()
  if type(store.mailSent) ~= "table" then
    store.mailSent = {}
  end
  return store.mailSent
end

-- A letter of ours went: it counts for this visit and for the alt.
function Routes.NoteSent(charKey, itemID, count)
  if not (charKey and itemID and count) then
    return
  end
  local key = charKey .. ":" .. itemID
  visitSent[key] = (visitSent[key] or 0) + count
  local all = SentStore()
  local list = type(all[charKey]) == "table" and all[charKey] or {}
  all[charKey] = list
  list[#list + 1] = { id = itemID, n = count, t = time() }
  while #list > 200 do
    table.remove(list, 1)
  end
end

-- Units of an item you mailed to a character since its last look at its mailbox (not in its counts).
function Routes.SentSince(charKey, itemID)
  local list = SentStore()[charKey]
  if type(list) ~= "table" then
    return 0
  end
  local record = ns.Account.Get(charKey)
  local seen = record and type(record.mail) == "table" and tonumber(record.mail.at) or 0
  local total = 0
  for i = #list, 1, -1 do
    local entry = list[i]
    if type(entry) ~= "table" or (tonumber(entry.t) or 0) < seen then
      table.remove(list, i) -- in its mailbox (or its bags) now
    elseif entry.id == itemID then
      total = total + (tonumber(entry.n) or 0)
    end
  end
  return total
end

-- What a character has of an item: bags, bank, mailbox (its last look) and what you mailed since.
-- nil: the addon never saw its bags (a character added by hand, or never logged in with the addon).
function Routes.AltHas(record, itemID)
  local inv = record and not record.manual and record.inventory
  if type(inv) ~= "table" or type(inv.bags) ~= "table" then
    return nil
  end
  local mail = type(record.mail) == "table" and type(record.mail.items) == "table" and record.mail.items or {}
  return (inv.bags[itemID] or 0) + (type(inv.bank) == "table" and inv.bank[itemID] or 0)
    + (tonumber(mail[itemID]) or 0) + Routes.SentSince(record.key, itemID)
end

-- The biggest stack of an item (nil: the game did not say).
local function StackSize(itemID)
  local size = C_Item and C_Item.GetItemMaxStackSizeByID and Plain(C_Item.GetItemMaxStackSizeByID(itemID))
  if not size then
    local basics = ns.Compat.GetItemBasics(itemID)
    size = basics and basics.stack
  end
  return tonumber(size)
end

-- The stacks of one item for one character, after its rule. Returns the stacks that go, and true
-- when the rule wanted the alt's count and the addon does not know it (sent as asked).
local function PickStacks(stacks, rule, itemID, record)
  if not rule then
    return stacks, false
  end
  local have = 0
  for _, stack in ipairs(stacks) do
    have = have + stack.count
  end
  local allowed = have - (rule.keep or 0)
  if rule.max then
    allowed = math.min(allowed, rule.max - (visitSent[record.key .. ":" .. itemID] or 0))
  end
  local unknown = false
  if rule.fill then
    local has = Routes.AltHas(record, itemID)
    if has then
      allowed = math.min(allowed, rule.fill - has)
    else
      unknown = true
    end
  end
  local full
  if rule.full then
    full = StackSize(itemID)
    if not full then
      full = 0
      for _, stack in ipairs(stacks) do
        full = math.max(full, stack.count) -- the biggest one you have
      end
    end
  end
  local list = {}
  for i, stack in ipairs(stacks) do
    if not full or stack.count >= full then
      list[#list + 1] = { stack = stack, order = i }
    end
  end
  -- The big stacks first (the fewest letters and postage), then back in bag order.
  table.sort(list, function(a, b)
    if a.stack.count ~= b.stack.count then
      return a.stack.count > b.stack.count
    end
    return a.order < b.order
  end)
  local picked, sum = {}, 0
  for _, entry in ipairs(list) do
    if sum + entry.stack.count <= allowed then
      picked[#picked + 1] = entry
      sum = sum + entry.stack.count
    end
  end
  table.sort(picked, function(a, b)
    return a.order < b.order
  end)
  for i, entry in ipairs(picked) do
    picked[i] = entry.stack
  end
  return picked, unknown
end

---------------------------------------------------------------- the plan

local skipped = {} -- items you said "not this time" in this mailbox visit ("gold": the gold letter)

function Routes.Skip(itemID)
  skipped[itemID] = true
  ns.Events.Fire("RoutesChanged")
end

-- A new mailbox visit: the skips and the "at most this many a visit" start again.
function Routes.ResetSkips()
  skipped = {}
  visitSent = {}
end

-- The gold letter, always the last one: the letters before it pay their postage first.
local function AddGold(letters)
  if skipped.gold then
    return letters
  end
  local stacks = 0
  for _, letter in ipairs(letters) do
    stacks = stacks + #letter.stacks
  end
  local amount, bank = Routes.ExcessGold(stacks * Routes.POSTAGE)
  if amount then
    letters[#letters + 1] = { to = bank, stacks = {}, items = {}, money = amount }
  end
  return letters
end

-- What to send: { { to = record, stacks = { {bag, slot, itemID, count} }, items = { [itemID] = count } } }
-- One entry per letter (12 stacks max). Bound items never go.
-- The last entry can be the gold over this character's limit, for the bank: no item, and
-- money = the amount (counted again when the letter goes: Trade/Mailer.lua).
-- letter.unknown[itemID] = true: its rule wanted the alt's count, unknown: sent as asked.
function Routes.Plan()
  local routes = Store()
  if not (C_Container and C_Container.GetContainerNumSlots) then
    return AddGold({})
  end
  -- Each item for each character, in bag order; then its rule picks the stacks that go.
  local groups, groupOrder = {}, {}
  for _, bag in ipairs(ns.Bags.CarriedIDs()) do
    for slot = 1, Plain(C_Container.GetContainerNumSlots(bag)) or 0 do
      local info = C_Container.GetContainerItemInfo(bag, slot)
      local itemID = info and Plain(info.itemID)
      local route = itemID and (routes[itemID] or ToDisenchant(itemID))
      if route and not skipped[itemID] and not Plain(info.isBound) then
        local record = ns.Account.Get(route.to)
        if Routes.CanMail(record) then
          local key = record.key .. ":" .. itemID
          local group = groups[key]
          if not group then
            group = { record = record, itemID = itemID, rule = routes[itemID] and routes[itemID].rule, stacks = {} }
            groups[key] = group
            groupOrder[#groupOrder + 1] = key
          end
          group.stacks[#group.stacks + 1] = { bag = bag, slot = slot, itemID = itemID, count = Plain(info.stackCount) or 1 }
        end
      end
    end
  end
  local byChar, order = {}, {}
  for _, key in ipairs(groupOrder) do
    local group = groups[key]
    local stacks, unknown = PickStacks(group.stacks, group.rule, group.itemID, group.record)
    if #stacks > 0 then
      local char = byChar[group.record.key]
      if not char then
        char = { record = group.record, stacks = {}, unknown = {} }
        byChar[group.record.key] = char
        order[#order + 1] = group.record.key
      end
      for _, stack in ipairs(stacks) do
        char.stacks[#char.stacks + 1] = stack
      end
      if unknown then
        char.unknown[group.itemID] = true
      end
    end
  end
  local letters = {}
  for _, key in ipairs(order) do
    local group = byChar[key]
    local letter
    for i, stack in ipairs(group.stacks) do
      if (i - 1) % Routes.MAX_ATTACHMENTS == 0 then
        letter = { to = group.record, stacks = {}, items = {}, unknown = group.unknown }
        letters[#letters + 1] = letter
      end
      letter.stacks[#letter.stacks + 1] = stack
      letter.items[stack.itemID] = (letter.items[stack.itemID] or 0) + stack.count
    end
  end
  return AddGold(letters)
end

-- Plan lines for the UI: { {itemID, count, to = record} } (one per item and alt). The gold for
-- the bank is the first line: { money = copper, to = record }, no itemID.
function Routes.PlanLines(plan)
  local lines, seen = {}, {}
  local gold
  for _, letter in ipairs(plan or Routes.Plan()) do
    if letter.money then
      gold = { money = letter.money, to = letter.to }
    end
    for itemID, count in pairs(letter.items) do
      local key = letter.to.key .. ":" .. itemID
      if seen[key] then
        seen[key].count = seen[key].count + count
      else
        local line = { itemID = itemID, count = count, to = letter.to,
          unknown = letter.unknown ~= nil and letter.unknown[itemID] == true }
        seen[key] = line
        lines[#lines + 1] = line
      end
    end
  end
  table.sort(lines, function(a, b)
    if a.to.name ~= b.to.name then
      return a.to.name < b.to.name
    end
    return a.itemID < b.itemID
  end)
  if gold then
    table.insert(lines, 1, gold)
  end
  return lines
end

---------------------------------------------------------------- recent recipients
-- The last names this character mailed (a letter that went), newest first, each once: the Send
-- tab's list shows them after your alts.

Routes.RECENT = 5
local pendingRecipient

function Routes.Recent()
  local me = ns.Account.Me()
  return type(me.mailRecent) == "table" and me.mailRecent or {}
end

function Routes.RememberRecipient(name)
  if type(name) ~= "string" then
    return
  end
  name = name:gsub("^%s+", ""):gsub("%s+$", "")
  if name == "" then
    return
  end
  local list, lower = { name }, name:lower()
  for _, old in ipairs(Routes.Recent()) do
    if type(old) == "string" and old:lower() ~= lower and #list < Routes.RECENT then
      list[#list + 1] = old
    end
  end
  ns.Account.Me().mailRecent = list
end

---------------------------------------------------------------- learning from your mail

local function OnSendMail(recipient)
  if not ns.enabled then
    return
  end
  pendingRecipient = Plain(recipient) -- remembered once the game says it went
  if not GetSendMailItem then
    return
  end
  local record = Routes.FindByName(Plain(recipient))
  if not Routes.CanMail(record) then
    return
  end
  for i = 1, Routes.MAX_ATTACHMENTS do
    local _, itemID = GetSendMailItem(i)
    itemID = tonumber(Plain(itemID))
    if itemID then
      Routes.Learn(itemID, record.key)
    end
  end
end

ns.Events.On("Enabled", function()
  Routes.ReadProfessions()
  -- Right after login the levels may not be there yet: read again a few seconds later.
  if C_Timer and C_Timer.After then
    C_Timer.After(8, Routes.ReadProfessions)
  end
  if hooksecurefunc and SendMail then
    hooksecurefunc("SendMail", OnSendMail)
  end
end)
ns.Events.OnGame("SKILL_LINES_CHANGED", Routes.ReadProfessions)
-- A letter of ours went: its items count for the rules (at most a visit, fill the alt up).
ns.Events.On("MailerLetter", function(letter, status)
  if status ~= "sent" or not (letter and letter.to and letter.attached) then
    return
  end
  for _, item in ipairs(letter.attached) do
    Routes.NoteSent(letter.to.key, item.itemID, item.count or 1)
  end
end)
ns.Events.OnGame("MAIL_SHOW", Routes.ResetSkips)
ns.Events.OnGame("MAIL_SEND_SUCCESS", function()
  if pendingRecipient then
    Routes.RememberRecipient(pendingRecipient)
    pendingRecipient = nil
  end
end)
ns.Events.OnGame("MAIL_FAILED", function()
  pendingRecipient = nil
end)
