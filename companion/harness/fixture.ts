/**
 * Demo data for the UI harness (and for screenshots): an addon file like the game writes, with
 * four characters, 150 days of auction sales and purchases, the money book, the money per day,
 * prices with history, scans, disenchants, inventories and auctions. The same seed always gives
 * the same file, so two runs of the harness look the same.
 *
 * Item names and ids are game data (WoW: Forever / 1.12). Characters and players are made up.
 */

const DAY = 86_400;

/** Small seeded random numbers (mulberry32). */
function random(seed: number): () => number {
  let a = seed >>> 0;
  return () => {
    a = (a + 0x6d2b79f5) >>> 0;
    let t = a;
    t = Math.imul(t ^ (t >>> 15), t | 1);
    t ^= t + Math.imul(t ^ (t >>> 7), t | 61);
    return ((t ^ (t >>> 14)) >>> 0) / 4_294_967_296;
  };
}

/** [id, name, typical unit price in copper, usual stack]. */
export const ITEMS: Array<[number, string, number, number]> = [
  [14047, "Runecloth", 1_450, 20],
  [4338, "Mageweave Cloth", 820, 20],
  [4306, "Silk Cloth", 610, 20],
  [2592, "Wool Cloth", 260, 20],
  [2589, "Linen Cloth", 120, 20],
  [14256, "Felcloth", 21_000, 1],
  [10620, "Thorium Ore", 2_300, 20],
  [3858, "Mithril Ore", 1_900, 20],
  [2772, "Iron Ore", 900, 20],
  [2771, "Tin Ore", 700, 20],
  [2770, "Copper Ore", 300, 20],
  [11370, "Dark Iron Ore", 9_500, 20],
  [12360, "Arcanite Bar", 380_000, 1],
  [12655, "Enchanted Thorium Bar", 26_000, 1],
  [4304, "Thick Leather", 1_150, 20],
  [8170, "Rugged Leather", 2_100, 20],
  [13463, "Dreamfoil", 2_600, 20],
  [13465, "Mountain Silversage", 3_400, 20],
  [13466, "Plaguebloom", 3_100, 20],
  [13467, "Icecap", 4_200, 20],
  [13468, "Black Lotus", 640_000, 1],
  [8846, "Gromsblood", 2_200, 20],
  [8831, "Purple Lotus", 1_800, 20],
  [8836, "Arthas' Tears", 1_700, 20],
  [3356, "Kingsblood", 900, 20],
  [3821, "Goldthorn", 1_100, 20],
  [2447, "Peacebloom", 60, 20],
  [765, "Silverleaf", 55, 20],
  [16204, "Illusion Dust", 6_500, 10],
  [11176, "Dream Dust", 3_200, 10],
  [11137, "Vision Dust", 1_900, 10],
  [11083, "Soul Dust", 900, 10],
  [10940, "Strange Dust", 350, 10],
  [16203, "Greater Eternal Essence", 72_000, 10],
  [14344, "Large Brilliant Shard", 115_000, 10],
  [14343, "Small Brilliant Shard", 38_000, 10],
  [7068, "Elemental Fire", 4_800, 10],
  [7076, "Essence of Earth", 21_000, 10],
  [12808, "Essence of Undeath", 18_000, 10],
  [12811, "Righteous Orb", 165_000, 10],
  [13446, "Major Healing Potion", 6_200, 5],
  [13510, "Flask of the Titans", 520_000, 1],
  [13452, "Elixir of the Mongoose", 31_000, 5],
  [13457, "Greater Fire Protection Potion", 24_000, 5],
  [2320, "Coarse Thread", 10, 1],
  [2321, "Fine Thread", 100, 1],
  [4291, "Silk Thread", 500, 1],
  [14341, "Rune Thread", 5_000, 1],
  [12804, "Powerful Mojo", 9_200, 10],
  [12364, "Huge Emerald", 210_000, 1],
];

interface Char {
  key: string;
  name: string;
  surname: string;
  class: string;
  /** What this character does: share of sales, purchases, loot. */
  role: "seller" | "farmer" | "crafter" | "bank";
}

export const CHARACTERS: Char[] = [
  { key: "Player-4401-0A1B2C3D", name: "Thalindra", surname: "Vespermoon", class: "MAGE", role: "seller" },
  { key: "Player-4401-0A1B2C4E", name: "Grumvik", surname: "Coppergear", class: "WARRIOR", role: "farmer" },
  { key: "Player-4401-0A1B2C5F", name: "Seraphine", surname: "Duskwhisper", class: "PRIEST", role: "crafter" },
  { key: "Player-4401-0A1B2C6A", name: "Borrin", surname: "Ledgerstone", class: "PALADIN", role: "bank" },
];

const BUYERS = ["Kaelthos", "Mirelle", "Dravok", "Ysolde", "Fennick", "Orrin", "Talvessa", "Brugg", "Lysandra", "Quill"];
export const MARKET = "US:pvp:Alliance";

function lua(value: unknown, indent = ""): string {
  if (value === null || value === undefined) return "nil";
  if (typeof value === "number") return Number.isInteger(value) ? String(value) : value.toFixed(4);
  if (typeof value === "boolean") return value ? "true" : "false";
  if (typeof value === "string") return JSON.stringify(value);
  const next = `${indent}\t`;
  if (Array.isArray(value)) {
    if (value.length === 0) return "{}";
    return `{\n${value.map((v) => `${next}${lua(v, next)},`).join("\n")}\n${indent}}`;
  }
  const entries = Object.entries(value as Record<string, unknown>).filter(([, v]) => v !== undefined && v !== null);
  if (entries.length === 0) return "{}";
  return `{\n${entries.map(([k, v]) => `${next}[${/^\d+$/.test(k) ? k : JSON.stringify(k)}] = ${lua(v, next)},`).join("\n")}\n${indent}}`;
}

export interface FixtureOptions {
  /** Unix seconds of "now" (the newest data is just before it). */
  now: number;
  days?: number;
  seed?: number;
}

/** The addon file (SavedVariables) as the game writes it. */
export function buildAddonFile(options: FixtureOptions): string {
  const rnd = random(options.seed ?? 1846);
  const now = options.now;
  const days = options.days ?? 150;
  const today = Math.floor(now / DAY);
  const pick = <T>(list: T[]): T => list[Math.floor(rnd() * list.length)];
  const between = (a: number, b: number): number => a + Math.floor(rnd() * (b - a + 1));
  let counter = 0;
  const id = (t: number): string => `${t.toString(16)}${(counter++ % 65536).toString(16).padStart(4, "0")}${between(0, 0xffffff).toString(16).padStart(6, "0")}`;
  const item = (): [number, string, number, number] => pick(ITEMS.slice(0, 40));
  const vary = (price: number, day: number): number => {
    // A slow wave (weekly) plus noise: prices that look alive.
    const wave = 1 + 0.12 * Math.sin((day / 7) * Math.PI * 2) + 0.06 * Math.sin(day / 3.1);
    return Math.max(1, Math.round(price * wave * (0.9 + rnd() * 0.2)));
  };

  const chars: Record<string, Record<string, unknown>> = {};
  for (const c of CHARACTERS) {
    chars[c.key] = {
      name: c.name, surname: c.surname, class: c.class, faction: "Alliance", ruleset: "pvp", realm: "Nightslayer",
      lastSeen: now - between(60, 4 * DAY),
      ledger: { entries: [], seen: {} }, money: { entries: [] }, finance: { days: {}, money: between(800_000, 9_000_000) },
      owned: { auctions: [], saved: now - between(600, 3 * DAY) },
      inventory: { bags: {}, bank: {}, bagsAt: now - between(60, 2 * DAY), bankAt: now - between(3 * DAY, 20 * DAY) },
      mail: { at: now - between(3600, 5 * DAY), soonest: now + between(2, 25) * DAY, count: between(0, 14), gold: between(0, 400_000) },
    };
  }
  const ledgerOf = (c: Char): Array<Record<string, unknown>> => (chars[c.key].ledger as { entries: Array<Record<string, unknown>> }).entries;
  const moneyOf = (c: Char): Array<Record<string, unknown>> => (chars[c.key].money as { entries: Array<Record<string, unknown>> }).entries;
  const dayOf = (c: Char, day: number): Record<string, number> => {
    const store = (chars[c.key].finance as { days: Record<string, Record<string, number>> }).days;
    store[day] ??= {};
    return store[day];
  };
  const add = (box: Record<string, number>, kind: string, amount: number): void => {
    box[kind] = (box[kind] ?? 0) + amount;
  };

  const activity: Array<Record<string, unknown>> = [];
  const disenchants: Array<Record<string, unknown>> = [];

  for (let d = days; d >= 0; d--) {
    const day = today - d;
    const start = day * DAY;
    const weekend = [0, 6].includes(new Date(start * 1000).getUTCDay());
    // Activity grows over time: the player gets better at it.
    const growth = 0.55 + 0.45 * ((days - d) / days);
    for (const c of CHARACTERS) {
      const box = dayOf(c, day);
      const at = (): number => start + between(8 * 3600, 23 * 3600);
      if (c.role === "seller" || c.role === "crafter") {
        const sales = Math.round((c.role === "seller" ? between(3, 11) : between(1, 5)) * growth * (weekend ? 1.4 : 1));
        for (let i = 0; i < sales; i++) {
          const [itemId, name, price, stack] = item();
          const q = stack === 1 ? 1 : pick([stack, stack, stack / 2, 5]);
          const gross = vary(price, day) * q;
          const net = Math.round(gross * 0.95);
          const t = Math.min(now - 60, at());
          ledgerOf(c).push({ t, k: "sold", n: name, q, g: net, d: Math.round(gross * 0.01), p: pick(BUYERS), u: id(t) });
          add(box, "ahIn", net);
          if (rnd() < 0.15) activity.push({ t, kind: "sold", char: c.key, who: c.name, item: name, itemID: itemId, amount: net, u: id(t) });
        }
        const posts = between(2, 8);
        for (let i = 0; i < posts; i++) {
          const [itemId, name, price, stack] = item();
          const q = stack === 1 ? 1 : stack;
          const t = Math.min(now - 60, at());
          const deposit = Math.max(15, Math.round(price * q * 0.015));
          ledgerOf(c).push({ t, k: "posted", n: name, id: itemId, q, g: 0, d: deposit, u: id(t) });
          if (rnd() < 0.18) {
            const kind = rnd() < 0.8 ? "expired" : "cancelled";
            const te = Math.min(now - 30, t + between(2, 24) * 3600);
            ledgerOf(c).push({ t: te, k: kind, n: name, id: itemId, q, g: 0, d: rnd() < 0.9 ? deposit : 0, u: id(te) });
          }
        }
      }
      if (c.role === "seller" || c.role === "crafter") {
        const buys = between(0, c.role === "crafter" ? 5 : 3);
        for (let i = 0; i < buys; i++) {
          const [, name, price, stack] = item();
          const q = stack === 1 ? 1 : stack;
          const paid = Math.round(vary(price, day) * q * 0.85);
          const t = Math.min(now - 60, at());
          ledgerOf(c).push({ t, k: "bought", n: name, q, g: paid, d: 0, u: id(t) });
          add(box, "ahOut", paid);
        }
      }
      if (c.role === "farmer") {
        add(box, "loot", Math.round(between(15_000, 70_000) * growth));
        add(box, "questIn", rnd() < 0.5 ? between(4_000, 30_000) : 0);
        add(box, "vendorIn", between(5_000, 45_000));
      }
      // NPCs: thread and vials for the crafter, repairs for everyone now and then.
      if (c.role === "crafter" && rnd() < 0.6) {
        const [tid, tname, tprice] = pick(ITEMS.filter(([i]) => [2320, 2321, 4291, 14341].includes(i)));
        const q = between(5, 40);
        const t = Math.min(now - 60, at());
        moneyOf(c).push({ t, k: "npcBuy", sub: "item", id: tid, n: tname, q, o: tprice * q, p: "Gina MacGregor", u: id(t) });
        add(box, "vendorOut", tprice * q);
      }
      if (rnd() < (c.role === "farmer" ? 0.45 : 0.12)) {
        const cost = between(2_000, 24_000);
        const t = Math.min(now - 60, at());
        moneyOf(c).push({ t, k: "npcBuy", sub: "repair", o: cost, p: "Brakus", u: id(t) });
        add(box, "vendorOut", cost + (rnd() < 0.3 ? between(100, 3_000) : 0));
      }
      if (rnd() < 0.02) {
        const cost = between(5_000, 60_000);
        const t = Math.min(now - 60, at());
        moneyOf(c).push({ t, k: "npcBuy", sub: "training", n: pick(["Artisan Tailoring", "Expert Enchanting", "Frostbolt (Rank 9)", "Heroic Strike (Rank 8)"]), o: cost, p: "Trainer", u: id(t) });
        add(box, "otherOut", cost);
      }
      if (c.role === "farmer" && d === 64) {
        const t = start + 15 * 3600;
        moneyOf(c).push({ t, k: "npcBuy", sub: "mount", id: 5656, n: "Brown Ram", q: 1, o: 800_000, p: "Veron Amberstill", u: id(t) });
        add(box, "vendorOut", 800_000);
      }
      if (rnd() < 0.05) {
        const [tid, tname, tprice, stack] = item();
        const t = Math.min(now - 60, at());
        const gold = Math.round(tprice * stack * 1.05);
        moneyOf(c).push({ t, k: "trade", p: pick(BUYERS), g: gold, o: 0, gi: [{ id: tid, q: stack, n: tname }], ri: [], u: id(t) });
        add(box, "otherIn", gold);
      }
    }
    // Every few days the farmer mails his gold to the bank alt.
    if (d % 4 === 0) {
      const farmer = CHARACTERS[1];
      const bank = CHARACTERS[3];
      const gold = between(150_000, 600_000);
      const t = Math.min(now - 120, start + 20 * 3600);
      moneyOf(farmer).push({ t, k: "mailSent", p: `${bank.name} ${bank.surname}`, alt: bank.key, o: gold, d: 30, items: [], u: id(t) });
      add(dayOf(farmer, day), "mailOut", gold + 30);
      moneyOf(bank).push({ t: t + 3_600, k: "mailTaken", p: `${farmer.name} ${farmer.surname}`, alt: farmer.key, g: gold, ri: [], u: id(t + 3_600) });
      add(dayOf(bank, Math.floor((t + 3_600) / DAY)), "mailIn", gold);
    }
    if (d % 5 === 0) {
      const crafter = CHARACTERS[2];
      const [mid, mname] = pick(ITEMS.filter(([i]) => [16204, 11176, 16203, 14344].includes(i)));
      const t = Math.min(now - 90, start + 13 * 3600);
      const bought = rnd() < 0.55;
      // Entries saved before the addon kept the origin have none: UNKNOWN.
      const old = d > 120;
      const qty = between(1, 4);
      const sold = d > 9 ? between(0, qty) : 0;
      const price = ITEMS.find(([i]) => i === mid)?.[2] ?? 5_000;
      disenchants.push({
        t, char: crafter.key, itemID: between(10_000, 18_000), name: pick(["Runecloth Cloak", "Truesilver Champion", "Mithril Spurs", "Thorium Belt", "Glimmering Mithril Insignia"]),
        paid: !old && bought ? between(20_000, 140_000) : 0, source: old ? undefined : bought ? "AH" : "FOUND",
        mats: [{ itemID: mid, name: mname, qty, sold, soldGold: Math.round(sold * price * 0.95) }], u: id(t),
      });
    }
  }

  // Prices: the newest scan, 21 days of hourly samples (the hourly charts, docs/PLANO-GRAFICO-HORARIO.md:
  // cheaper in the small hours, dearer in the evening, a little dearer the day after the reset) and 30
  // days of history, for every item.
  const items: Record<string, unknown> = {};
  for (const [itemId, , price, stack] of ITEMS) {
    const h: number[] = [];
    for (let k = 21 * 24; k >= 1; k--) {
      const t = now - k * 3600 + between(0, 600);
      const hour = new Date(t * 1000).getUTCHours();
      const weekday = new Date(t * 1000).getUTCDay();
      const daily = hour >= 7 && hour < 10 ? 0.9 : hour >= 22 || hour < 1 ? 1.1 : 1;
      const reset = weekday === 2 && hour >= 15 ? 1.06 : weekday === 3 && hour < 15 ? 1.04 : 1;
      const units = Math.round(stack * 40 * (1 - hour / 32) * (hour >= 18 ? 0.8 : 1)) + between(0, stack);
      h.push(t, Math.max(1, Math.round(vary(price, today - k / 24) * daily * reset)), Math.max(1, units));
    }
    const dayRows: Record<string, number[]> = {};
    const sold: Record<string, number[]> = {};
    for (let k = 30; k >= 0; k--) {
      const p = vary(price, today - k);
      const scans = between(2, 9);
      dayRows[today - k] = [Math.round(p * 0.93), Math.round(p * 1.12), between(stack * 5, stack * 90), p * scans, scans];
      const units = between(0, stack * 8);
      if (units > 0) sold[today - k] = [units, Math.round(p * 0.97) * units, Math.round(p * 0.9), Math.round(p * 1.08)];
    }
    items[itemId] = { m: h[h.length - 2], t: h[h.length - 3], q: h[h.length - 1], h, d: dayRows, s: sold };
  }

  const scans: Array<Record<string, unknown>> = [];
  for (let k = 120; k >= 1; k--) {
    const t = now - k * 9 * 3600 + between(0, 1800);
    const full = rnd() < 0.3;
    scans.push({ u: id(t), t, e: t + (full ? between(60, 240) : between(2, 20)), m: MARKET, f: "forever", n: full ? between(1800, 4200) : between(1, 30), k: full ? "summary" : "search", ok: rnd() > 0.04 });
  }

  // Inventories and auctions (Phase 4 and 5 screens).
  for (const c of CHARACTERS) {
    const record = chars[c.key];
    const inv = record.inventory as { bags: Record<string, number>; bank: Record<string, number> };
    for (let i = 0; i < between(8, 18); i++) {
      const [itemId, , , stack] = pick(ITEMS);
      inv.bags[itemId] = (inv.bags[itemId] ?? 0) + between(1, stack * 2);
    }
    for (let i = 0; i < between(6, 30); i++) {
      const [itemId, , , stack] = pick(ITEMS);
      inv.bank[itemId] = (inv.bank[itemId] ?? 0) + between(1, stack * 4);
    }
    // Some letters still hold items; one gear piece in the bags is soulbound (it never counts).
    const mail = record.mail as { items?: Record<string, number> };
    mail.items = {};
    for (let i = 0; i < between(0, 4); i++) {
      const [itemId, , , stack] = pick(ITEMS);
      mail.items[itemId] = (mail.items[itemId] ?? 0) + between(1, stack);
    }
    const gear = Object.keys(inv.bags).find((itemId) => ITEMS.some(([id, , , stack]) => String(id) === itemId && stack === 1));
    if (gear) (inv as { bagsBound?: Record<string, number> }).bagsBound = { [gear]: 1 };
    if (c.role === "seller" || c.role === "crafter") {
      const auctions = (record.owned as { auctions: Array<Record<string, unknown>> }).auctions;
      for (let i = 0; i < between(6, 16); i++) {
        const [itemId, name, price, stack] = pick(ITEMS);
        auctions.push({ id: between(100_000, 999_999), itemID: itemId, item: name, qty: stack === 1 ? 1 : stack,
          price: vary(price, today), ends: now + between(-6, 46) * 3600 });
      }
    }
  }

  // Professions: Seraphine is the alchemist and tailor, Thalindra the enchanter, Grumvik mines.
  const recipe = (o: number, n: string, p: string, r: Array<[number, number]>, qn = 1, qx = qn) =>
    ({ o, n, p, qn, qx, r: r.map(([id, q]) => [id, q]), learned: true });
  const professions: Record<string, { levels: Array<[string, number, number, number]>; recipes: Record<number, unknown>; cooldowns?: Record<number, unknown> }> = {
    [CHARACTERS[2].key]: {
      levels: [["Alchemy", 171, 300, 300], ["Tailoring", 197, 285, 300]],
      recipes: {
        17187: recipe(12360, "Transmute: Arcanite", "Alchemy", [[12363, 1], [12359, 1]]),
        17635: recipe(13510, "Flask of the Titans", "Alchemy", [[13468, 1], [8846, 30], [13423, 10]]),
        17556: recipe(13446, "Major Healing Potion", "Alchemy", [[13464, 2], [13465, 1], [8925, 1]]),
        17571: recipe(13452, "Elixir of the Mongoose", "Alchemy", [[13465, 2], [8846, 2], [8925, 1]]),
        17574: recipe(13457, "Greater Fire Protection Potion", "Alchemy", [[7068, 1], [13463, 1], [8925, 1]]),
        18560: recipe(14342, "Mooncloth", "Tailoring", [[14256, 2]]),
        18401: recipe(14048, "Bolt of Runecloth", "Tailoring", [[14047, 5]]),
      },
      cooldowns: {
        17187: { name: "Transmute: Arcanite", profession: "Alchemy", readyAt: now + 7 * 3600 },
        18560: { name: "Mooncloth", profession: "Tailoring", readyAt: 0 },
      },
    },
    [CHARACTERS[0].key]: {
      levels: [["Enchanting", 333, 290, 300], ["Herbalism", 182, 300, 300]],
      recipes: {
        20051: recipe(12655, "Enchanted Thorium Bar", "Enchanting", [[12359, 1], [11176, 3]]),
        17181: recipe(12810, "Enchanted Leather", "Enchanting", [[8170, 1], [16202, 1]]),
      },
    },
    [CHARACTERS[1].key]: { levels: [["Mining", 186, 300, 300], ["Skinning", 393, 260, 300]], recipes: {
      16153: recipe(12359, "Smelt Thorium", "Mining", [[10620, 1]]),
      22967: recipe(17771, "Smelt Elementium", "Mining", [[18562, 1], [12360, 10], [17010, 1], [18567, 3]]),
    } },
  };
  for (const [key, prof] of Object.entries(professions)) {
    chars[key].professions = prof.levels.map(([name, id, rank, max]) => ({ name, id, rank, max }));
    chars[key].recipes = prof.recipes;
    if (prof.cooldowns) chars[key].cooldowns = prof.cooldowns;
  }

  const account = {
    version: 1,
    chars,
    activity: { entries: activity.sort((a, b) => (a.t as number) - (b.t as number)).slice(-300) },
    disenchant: { entries: disenchants, lots: {} },
    accountBank: { items: { 14047: 240, 13468: 3, 12360: 6 }, at: now - 9 * DAY },
    guilds: { "Goblin Commerce Guild": { tabs: { 1: { 14047: 400, 4338: 220 }, 2: { 13446: 60 } }, at: now - 5 * DAY } },
    companion: { id: "demo0001box", seq: 0, outbox: [], lost: 0 },
    // The realm's clock and the next weekly reset (Tuesday 15:00 UTC), as the game tells the addon.
    realms: { Nightslayer: { offset: -10800, reset: Math.ceil((now - 5 * DAY - 15 * 3600) / (7 * DAY)) * 7 * DAY + 5 * DAY + 15 * 3600, region: "us", seen: now } },
    craftQueue: { onlyProfit: true, recipes: {
      17556: { name: "Major Healing Potion", profession: "Alchemy", output: 13446, yield: 1, target: 40, reagents: [[13464, 2], [13465, 1], [8925, 1]] },
      17571: { name: "Elixir of the Mongoose", profession: "Alchemy", output: 13452, yield: 1, target: 20, reagents: [[13465, 2], [8846, 2], [8925, 1]] },
    } },
  };
  const names: Record<string, string> = {};
  for (const [itemId, name] of ITEMS) names[itemId] = name;
  for (const [id, name] of [[12363, "Arcane Crystal"], [12359, "Thorium Bar"], [13423, "Stonescale Oil"], [13464, "Golden Sansam"],
    [8925, "Crystal Vial"], [14342, "Mooncloth"], [14048, "Bolt of Runecloth"], [12810, "Enchanted Leather"], [16202, "Lesser Eternal Essence"],
    [17771, "Elementium Bar"], [18562, "Elementium Ore"], [17010, "Fiery Core"], [18567, "Elemental Flux"]] as Array<[number, string]>) names[id] = name;
  // Materials only vendors sell (or that the AH never had): their vendor price.
  const vendorBuy = { 8925: 2_000, 2320: 10, 2321: 100, 4291: 500, 14341: 5_000, 18567: 150_000 };
  // A few crafted materials on the auction house too.
  for (const [id, price] of [[12363, 21_000], [12359, 2_600], [13423, 3_100], [13464, 2_900], [14342, 48_000], [14048, 9_800], [16202, 4_400]] as Array<[number, number]>) {
    const t = now - between(600, 7200);
    items[id] = { m: price, t, q: between(5, 80), h: [t, price, between(5, 80)] };
  }
  const db = { markets: { [MARKET]: { items } }, scans, names: { locale: "enUS", map: names }, vendorBuy };
  const config = { communityShare: false };
  return `AUCTIONDETONATOR_DB = ${lua(db)}\nAUCTIONDETONATOR_ACCOUNT = ${lua(account)}\nAUCTIONDETONATOR_CONFIG = ${lua(config)}\n`;
}
